import Foundation
import Synchronization

#if canImport(Darwin)
  import Darwin
#elseif canImport(Glibc)
  import Glibc
#elseif canImport(Musl)
  import Musl
#endif

/// Session-private Unix domain socket server that bridges Claude Code's bundled
/// extension plugin (auto-translation, privacy masking, macOS notifications) from a
/// Seatbelt-fenced local Claude process back to `TranslatorGateway` in the parent
/// `agentc` process.
///
/// Because macOS Seatbelt permits `(allow network-outbound (remote unix-socket))`
/// even in `strict` and `proxy-only` modes, the child `claude` process stays
/// completely blocked from direct outbound IP traffic while translation API keys
/// and custom privacy wordlists never enter `claude`'s environment.
final class LocalTranslatorServer: Sendable {
  static let bridgeFlag = "--_local-translator-bridge"
  private static let maxPayloadBytes = 1024 * 1024
  private static let maxSunPathBytes = 96

  private struct State: Sendable {
    var listenFD: Int32
    var stopped: Bool = false
  }

  let socketURL: URL
  let stagingDir: URL
  let pluginDir: URL
  let bridgeScriptURL: URL

  private let state: Mutex<State>
  private let gateway: TranslatorGateway

  private init(
    listenFD: Int32,
    socketURL: URL,
    stagingDir: URL,
    pluginDir: URL,
    bridgeScriptURL: URL,
    gateway: TranslatorGateway
  ) {
    self.state = Mutex(State(listenFD: listenFD))
    self.socketURL = socketURL
    self.stagingDir = stagingDir
    self.pluginDir = pluginDir
    self.bridgeScriptURL = bridgeScriptURL
    self.gateway = gateway
  }

  deinit {
    stop()
  }

  static func start(
    pluginSourceDir: URL,
    config: TranslatorConfig,
    translationEnabled: Bool,
    extensions: ClaudeExtensionsConfig,
    workspacePath: String,
    sessionId: String,
    profile: String,
    executablePath: String? = nil,
    gateway: TranslatorGateway? = nil,
    homeDirectory: URL = MigrationCheck.homeDir
  ) throws -> LocalTranslatorServer {
    let fm = FileManager.default
    let shortId = String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(8)).lowercased()

    // Choose a short 0700 directory so the Unix socket path stays well below macOS's 104-byte sun_path limit.
    let preferredBase = homeDirectory.appendingPathComponent(".agentc/run", isDirectory: true)
    let preferredStaging = preferredBase.appendingPathComponent("ext-\(shortId)", isDirectory: true)
    let preferredSocket = preferredStaging.appendingPathComponent("t.sock")

    let stagingDir: URL
    if preferredSocket.path.utf8.count <= maxSunPathBytes {
      try fm.createDirectory(at: preferredBase, withIntermediateDirectories: true)
      try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: preferredBase.path)
      stagingDir = preferredStaging
    } else {
      stagingDir = URL(fileURLWithPath: "/tmp", isDirectory: true)
        .appendingPathComponent("agtc-ext-\(shortId)", isDirectory: true)
    }

    try fm.createDirectory(at: stagingDir, withIntermediateDirectories: true)
    try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: stagingDir.path)

    let socketURL = stagingDir.appendingPathComponent("t.sock")
    let pluginDir = stagingDir.appendingPathComponent("plugin", isDirectory: true)
    let bridgeScriptURL = stagingDir.appendingPathComponent("bridge")

    let agentcExe =
      executablePath
      ?? ExecutableLocation.url?.path
      ?? ProcessInfo.processInfo.arguments.first
      ?? "/Applications/agentc.app/Contents/MacOS/agentc"

    // Stage the plugin and write the tiny executable wrapper script that invokes agentc's fast Unix bridge client.
    let scriptBody = """
      #!/bin/sh
      exec \(shellSingleQuote(agentcExe)) \(bridgeFlag) \(shellSingleQuote(socketURL.path))
      """
    try Data(scriptBody.utf8).write(to: bridgeScriptURL, options: .atomic)
    try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: bridgeScriptURL.path)

    let workspaceName = URL(fileURLWithPath: workspacePath).lastPathComponent
    try TranslatorPluginManager.stageSessionPlugin(
      from: pluginSourceDir,
      to: pluginDir,
      config: config,
      translationEnabled: translationEnabled,
      extensions: extensions,
      workspaceName: workspaceName,
      bridgePath: bridgeScriptURL.path
    )

    let listenFD = try bindAndListenUnixSocket(at: socketURL.path)
    let resolvedGateway =
      gateway
      ?? TranslatorGateway(
        sessionId: sessionId,
        workspacePath: workspacePath,
        profile: profile,
        translationEnabledOverride: translationEnabled
      )

    let server = LocalTranslatorServer(
      listenFD: listenFD,
      socketURL: socketURL,
      stagingDir: stagingDir,
      pluginDir: pluginDir,
      bridgeScriptURL: bridgeScriptURL,
      gateway: resolvedGateway
    )
    server.startAcceptLoop()
    return server
  }

  func stop() {
    let fdToClose: Int32 = state.withLock { st in
      guard !st.stopped else { return -1 }
      st.stopped = true
      let fd = st.listenFD
      st.listenFD = -1
      return fd
    }
    if fdToClose >= 0 {
      _ = Darwin.shutdown(fdToClose, SHUT_RDWR)
      _ = Darwin.close(fdToClose)
    }
    try? FileManager.default.removeItem(at: socketURL)
    try? FileManager.default.removeItem(at: stagingDir)
  }

  private func startAcceptLoop() {
    Thread.detachNewThread { [weak self] in
      while let self {
        let listenFD = self.state.withLock { $0.stopped ? -1 : $0.listenFD }
        guard listenFD >= 0 else { break }

        let clientFD = Darwin.accept(listenFD, nil, nil)
        if clientFD < 0 {
          if errno == EINTR { continue }
          let stopped = self.state.withLock { $0.stopped }
          if stopped { break }
          continue
        }

        let gateway = self.gateway
        Task.detached(priority: .userInitiated) {
          await Self.handleClientConnection(clientFD: clientFD, gateway: gateway)
        }
      }
    }
  }

  private static func handleClientConnection(clientFD: Int32, gateway: TranslatorGateway) async {
    defer { _ = Darwin.close(clientFD) }

    // Prevent broken-pipe signals from terminating the parent process if a hook times out early.
    #if os(macOS)
      var noSigPipe: Int32 = 1
      _ = setsockopt(
        clientFD, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))
    #endif

    var tv = timeval(tv_sec: 15, tv_usec: 0)
    _ = setsockopt(clientFD, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

    let payload = readAll(from: clientFD, limit: maxPayloadBytes)
    let response: TranslatorBridgeResponse
    if let payload {
      response = await gateway.handlePayload(payload)
    } else {
      response = .failure(kind: "api-request", message: "Local translator request exceeded 1 MB limit.")
    }

    let encoder = JSONEncoder()
    var out = (try? encoder.encode(response)) ?? Data("{\"ok\":false,\"error\":\"encode failed\"}".utf8)
    out.append(0x0A)
    writeAll(out, to: clientFD)
  }

  // MARK: - Fast Synchronous Client (invoked by plugin hook subprocess)

  /// Runs inside the child process spawned by Claude Code's extension plugin.
  /// Copies stdin -> Unix socket -> stdout with zero Swift concurrency / CLI parser overhead.
  static func runBridgeClient(socketPath: String) -> Int32 {
    guard let requestData = readAll(from: STDIN_FILENO, limit: maxPayloadBytes) else {
      emitBridgeError("Request payload exceeded 1 MB.")
      return 0
    }

    let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
    guard fd >= 0 else {
      emitBridgeError("Failed to create Unix socket (errno=\(errno)).")
      return 0
    }
    defer { _ = Darwin.close(fd) }

    #if os(macOS)
      var noSigPipe: Int32 = 1
      _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))
    #endif

    guard connectUnixSocket(fd: fd, path: socketPath) else {
      emitBridgeError("Unable to connect to local translator socket.")
      return 0
    }

    guard writeAll(requestData, to: fd) else {
      emitBridgeError("Failed to write request to local translator socket.")
      return 0
    }
    _ = Darwin.shutdown(fd, SHUT_WR)

    if let reply = readAll(from: fd, limit: maxPayloadBytes * 4), !reply.isEmpty {
      _ = writeAll(reply, to: STDOUT_FILENO)
      return 0
    }

    emitBridgeError("Empty response from local translator server.")
    return 0
  }

  // MARK: - POSIX Helpers

  private static func bindAndListenUnixSocket(at path: String) throws -> Int32 {
    _ = Darwin.unlink(path)

    let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
    guard fd >= 0 else {
      throw LocalSessionRunner.LocalError("Failed to create local translator socket (errno=\(errno)).")
    }

    var addr = sockaddr_un()
    addr.sun_family = sa_family_t(AF_UNIX)
    let pathBytes = Array(path.utf8CString)
    let capacity = MemoryLayout.size(ofValue: addr.sun_path)
    guard pathBytes.count <= capacity else {
      _ = Darwin.close(fd)
      throw LocalSessionRunner.LocalError("Local translator socket path is too long: \(path)")
    }
    withUnsafeMutableBytes(of: &addr.sun_path) { dst in
      pathBytes.withUnsafeBytes { src in
        dst.copyMemory(from: src)
      }
    }

    let addrLen = socklen_t(MemoryLayout<sockaddr_un>.size)
    let bound = withUnsafePointer(to: &addr) {
      $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
        Darwin.bind(fd, $0, addrLen)
      }
    }
    guard bound == 0 else {
      let err = errno
      _ = Darwin.close(fd)
      throw LocalSessionRunner.LocalError("Failed to bind local translator socket (errno=\(err)).")
    }

    _ = Darwin.chmod(path, 0o600)

    guard Darwin.listen(fd, 16) == 0 else {
      let err = errno
      _ = Darwin.close(fd)
      _ = Darwin.unlink(path)
      throw LocalSessionRunner.LocalError("Failed to listen on local translator socket (errno=\(err)).")
    }
    return fd
  }

  private static func connectUnixSocket(fd: Int32, path: String) -> Bool {
    var addr = sockaddr_un()
    addr.sun_family = sa_family_t(AF_UNIX)
    let pathBytes = Array(path.utf8CString)
    let capacity = MemoryLayout.size(ofValue: addr.sun_path)
    guard pathBytes.count <= capacity else { return false }
    withUnsafeMutableBytes(of: &addr.sun_path) { dst in
      pathBytes.withUnsafeBytes { src in
        dst.copyMemory(from: src)
      }
    }
    let addrLen = socklen_t(MemoryLayout<sockaddr_un>.size)
    return withUnsafePointer(to: &addr) {
      $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
        Darwin.connect(fd, $0, addrLen) == 0
      }
    }
  }

  private static func readAll(from fd: Int32, limit: Int) -> Data? {
    var result = Data()
    var buffer = [UInt8](repeating: 0, count: 16_384)
    while true {
      let n = buffer.withUnsafeMutableBytes { buf in
        Darwin.read(fd, buf.baseAddress, buf.count)
      }
      if n > 0 {
        if result.count + n > limit { return nil }
        result.append(buffer, count: n)
      } else if n == 0 {
        return result
      } else if errno == EINTR {
        continue
      } else {
        return result
      }
    }
  }

  @discardableResult
  private static func writeAll(_ data: Data, to fd: Int32) -> Bool {
    return data.withUnsafeBytes { raw in
      guard let base = raw.baseAddress else { return true }
      var written = 0
      while written < raw.count {
        let n = Darwin.write(fd, base.advanced(by: written), raw.count - written)
        if n > 0 {
          written += n
        } else if n < 0 && errno == EINTR {
          continue
        } else {
          return false
        }
      }
      return true
    }
  }

  private static func emitBridgeError(_ message: String) {
    let payload = TranslatorBridgeResponse.failure(kind: "api-request", message: message)
    let encoder = JSONEncoder()
    var data = (try? encoder.encode(payload)) ?? Data("{\"ok\":false,\"error\":\"bridge error\"}".utf8)
    data.append(0x0A)
    _ = writeAll(data, to: STDOUT_FILENO)
  }

  private static func shellSingleQuote(_ value: String) -> String {
    "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
  }
}
