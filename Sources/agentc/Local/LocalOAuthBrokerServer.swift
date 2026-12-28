import Foundation
import Synchronization

#if os(macOS)
  import ApplicationServices
  import CoreServices
#endif

#if canImport(Darwin)
  import Darwin
#elseif canImport(Glibc)
  import Glibc
#elseif canImport(Musl)
  import Musl
#endif

/// Wire request sent from the `$BROWSER` shim inside a Seatbelt-fenced child process to
/// `LocalOAuthBrokerServer` in the parent `agentc` process.
struct OAuthBrokerRequest: Codable, Sendable, Equatable {
  let url: String
  let pid: Int32?

  init(url: String, pid: Int32? = nil) {
    self.url = url
    self.pid = pid
  }
}

/// Wire response returned by `LocalOAuthBrokerServer` to the `$BROWSER` shim client.
struct OAuthBrokerResponse: Codable, Sendable, Equatable {
  let ok: Bool
  let error: String?
  let callbackURL: String?

  static func success(callbackURL: String? = nil) -> OAuthBrokerResponse {
    OAuthBrokerResponse(ok: true, error: nil, callbackURL: callbackURL)
  }

  static func failure(_ message: String) -> OAuthBrokerResponse {
    OAuthBrokerResponse(ok: false, error: message, callbackURL: nil)
  }
}

/// Session-private Unix domain socket OAuth broker that allows a Seatbelt-fenced CLI or
/// Desktop process to request opening an allowlisted OAuth URL without `launchservicesd`
/// or host Safari exposure.
///
/// Mirrors `LocalTranslatorServer`'s POSIX `AF_UNIX` transport (`0700` dir, `0600` `o.sock`,
/// `SO_NOSIGPIPE`, 1 MB payload cap) and ships a `0700` `$BROWSER` shim script plus a
/// targeted macOS `GURL` (`kAEGetURL`) AppleEvent injector that delivers deep-link OAuth
/// callbacks directly to a specific PID via `typeKernelProcessID`.
final class LocalOAuthBrokerServer: Sendable {
  static let browserShimFlag = "--_local-oauth-open"
  private static let maxPayloadBytes = 1024 * 1024
  private static let maxSunPathBytes = 96

  struct BrokerError: Error, LocalizedError, CustomStringConvertible, Sendable {
    let message: String
    init(_ message: String) { self.message = message }
    var description: String { message }
    var errorDescription: String? { message }
  }

  /// Exact hosts allowed by default for OAuth sign-in flows.
  static let defaultExactAllowedHosts: Set<String> = [
    "claude.ai",
    "claude.com",
    "anthropic.com",
    "auth.openai.com",
    "chatgpt.com",
    "accounts.google.com",
    "github.com",
    "login.microsoftonline.com",
  ]

  /// Base domains whose subdomains (`*.domain`) are allowed by default.
  static let defaultWildcardBaseDomains: Set<String> = [
    "claude.ai",
    "claude.com",
    "anthropic.com",
  ]

  private struct State: Sendable {
    var listenFD: Int32
    var stopped: Bool = false
  }

  let socketURL: URL
  let stagingDir: URL
  let browserShimURL: URL
  let extraAllowedHosts: [String]

  private let state: Mutex<State>
  private let onOpenURL: @Sendable (URL) async -> OAuthBrokerResponse

  private init(
    listenFD: Int32,
    socketURL: URL,
    stagingDir: URL,
    browserShimURL: URL,
    extraAllowedHosts: [String],
    onOpenURL: @escaping @Sendable (URL) async -> OAuthBrokerResponse
  ) {
    self.state = Mutex(State(listenFD: listenFD))
    self.socketURL = socketURL
    self.stagingDir = stagingDir
    self.browserShimURL = browserShimURL
    self.extraAllowedHosts = extraAllowedHosts
    self.onOpenURL = onOpenURL
  }

  deinit {
    stop()
  }

  /// Validates that `raw` is a safe `https://` OAuth URL whose host is on the explicit
  /// allowlist (plus any caller-configured `extraAllowedHosts`).
  ///
  /// Rejects `http://`, `file://`, `javascript:`, embedded userinfo (`user@host`),
  /// whitespace/control characters, and arbitrary third-party hosts.
  static func isAllowedOAuthURL(_ raw: String, extraAllowedHosts: [String] = []) -> Bool {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty, trimmed == raw else { return false }
    guard !trimmed.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F }) else {
      return false
    }
    guard let components = URLComponents(string: trimmed) else { return false }
    guard let scheme = components.scheme?.lowercased(), scheme == "https" else { return false }
    guard components.user == nil, components.password == nil else { return false }
    guard let rawHost = components.host?.lowercased(), !rawHost.isEmpty else { return false }
    guard !rawHost.hasPrefix("."), !rawHost.hasSuffix(".") else { return false }

    if defaultExactAllowedHosts.contains(rawHost) {
      return true
    }
    for base in defaultWildcardBaseDomains {
      if rawHost.hasSuffix(".\(base)") && rawHost.count > base.count + 1 {
        return true
      }
    }

    for entry in extraAllowedHosts {
      let normalized = entry.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
      guard !normalized.isEmpty else { continue }
      if normalized.hasPrefix("*.") {
        let base = String(normalized.dropFirst(2))
        guard !base.isEmpty, !base.contains("*"), base.contains(".") else { continue }
        if rawHost.hasSuffix(".\(base)") && rawHost.count > base.count + 1 {
          return true
        }
      } else {
        guard !normalized.contains("*") else { continue }
        if rawHost == normalized {
          return true
        }
      }
    }

    return false
  }

  /// Starts a session-private OAuth broker listening on `<stagingDir>/o.sock` (`0600`)
  /// and writes an executable `0700` `$BROWSER` shim script at `<stagingDir>/browser-shim`.
  static func start(
    extraAllowedHosts: [String] = [],
    executablePath: String? = nil,
    homeDirectory: URL = MigrationCheck.homeDir,
    onOpenURL: @escaping @Sendable (URL) async -> OAuthBrokerResponse
  ) throws -> LocalOAuthBrokerServer {
    let fm = FileManager.default
    let shortId = String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(8))
      .lowercased()

    // Keep the Unix socket path well below macOS's 104-byte sun_path limit.
    let preferredBase = homeDirectory.appendingPathComponent(".agentc/run", isDirectory: true)
    let preferredStaging = preferredBase.appendingPathComponent(
      "oauth-\(shortId)", isDirectory: true)
    let preferredSocket = preferredStaging.appendingPathComponent("o.sock")

    let stagingDir: URL
    if preferredSocket.path.utf8.count <= maxSunPathBytes {
      try fm.createDirectory(at: preferredBase, withIntermediateDirectories: true)
      try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: preferredBase.path)
      stagingDir = preferredStaging
    } else {
      stagingDir = URL(fileURLWithPath: "/tmp", isDirectory: true)
        .appendingPathComponent("agtc-oauth-\(shortId)", isDirectory: true)
    }

    try fm.createDirectory(at: stagingDir, withIntermediateDirectories: true)
    try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: stagingDir.path)

    let socketURL = stagingDir.appendingPathComponent("o.sock")
    let browserShimURL = stagingDir.appendingPathComponent("browser-shim")

    let agentcExe =
      executablePath
      ?? ExecutableLocation.url?.path
      ?? ProcessInfo.processInfo.arguments.first
      ?? "/Applications/agentc.app/Contents/MacOS/agentc"

    let shimBody = """
      #!/bin/sh
      exec \(shellSingleQuote(agentcExe)) \(browserShimFlag) \(shellSingleQuote(socketURL.path)) "$1"
      """ + "\n"
    try Data(shimBody.utf8).write(to: browserShimURL, options: .atomic)
    try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: browserShimURL.path)

    let listenFD = try bindAndListenUnixSocket(at: socketURL.path)
    let server = LocalOAuthBrokerServer(
      listenFD: listenFD,
      socketURL: socketURL,
      stagingDir: stagingDir,
      browserShimURL: browserShimURL,
      extraAllowedHosts: extraAllowedHosts,
      onOpenURL: onOpenURL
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
      _ = Self.posixShutdown(fdToClose, Int32(SHUT_RDWR))
      _ = Self.posixClose(fdToClose)
    }
    try? FileManager.default.removeItem(at: socketURL)
    try? FileManager.default.removeItem(at: stagingDir)
  }

  private func startAcceptLoop() {
    Thread.detachNewThread { [weak self] in
      while let self {
        let listenFD = self.state.withLock { $0.stopped ? -1 : $0.listenFD }
        guard listenFD >= 0 else { break }

        let clientFD = Self.posixAccept(listenFD)
        if clientFD < 0 {
          if errno == EINTR { continue }
          let stopped = self.state.withLock { $0.stopped }
          if stopped { break }
          continue
        }

        let extraHosts = self.extraAllowedHosts
        let handler = self.onOpenURL
        Task.detached(priority: .userInitiated) {
          await Self.handleClientConnection(
            clientFD: clientFD,
            extraAllowedHosts: extraHosts,
            onOpenURL: handler
          )
        }
      }
    }
  }

  private static func handleClientConnection(
    clientFD: Int32,
    extraAllowedHosts: [String],
    onOpenURL: @Sendable (URL) async -> OAuthBrokerResponse
  ) async {
    defer { _ = posixClose(clientFD) }

    #if os(macOS)
      var noSigPipe: Int32 = 1
      _ = setsockopt(
        clientFD, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))
    #endif

    var tv = timeval(tv_sec: 15, tv_usec: 0)
    _ = setsockopt(clientFD, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

    let response: OAuthBrokerResponse
    if let payload = readAll(from: clientFD, limit: maxPayloadBytes) {
      if let request = try? JSONDecoder().decode(OAuthBrokerRequest.self, from: payload) {
        if isAllowedOAuthURL(request.url, extraAllowedHosts: extraAllowedHosts),
          let parsedURL = URL(string: request.url)
        {
          response = await onOpenURL(parsedURL)
        } else {
          response = .failure("Blocked disallowed OAuth URL.")
        }
      } else {
        response = .failure("Invalid OAuth broker request payload.")
      }
    } else {
      response = .failure("OAuth broker request exceeded 1 MB limit.")
    }

    var out =
      (try? JSONEncoder().encode(response))
      ?? Data("{\"ok\":false,\"error\":\"encode failed\"}".utf8)
    out.append(0x0A)
    _ = writeAll(out, to: clientFD)
  }

  // MARK: - Targeted Deep-Link (GURL / kAEGetURL) Injector

  /// Delivers a deep-link callback URL (e.g. `claude://...`) directly to a specific macOS
  /// process via `AESendMessage` addressed with `typeKernelProcessID`, bypassing macOS
  /// LaunchServices so the callback always reaches the intended caged PID.
  @discardableResult
  static func deliverDeepLinkURL(_ url: URL, toPID pid: pid_t) -> Bool {
    #if os(macOS)
      guard pid > 0 else { return false }
      let urlString = url.absoluteString
      guard !urlString.isEmpty else { return false }

      var targetPID = pid
      var targetDesc = AEDesc()
      let addrStatus = withUnsafeBytes(of: &targetPID) { raw in
        AECreateDesc(
          DescType(typeKernelProcessID),
          raw.baseAddress,
          MemoryLayout<pid_t>.size,
          &targetDesc
        )
      }
      guard addrStatus == noErr else { return false }
      defer { _ = AEDisposeDesc(&targetDesc) }

      var event = AppleEvent()
      let eventStatus = AECreateAppleEvent(
        AEEventClass(kInternetEventClass),
        AEEventID(kAEGetURL),
        &targetDesc,
        AEReturnID(kAutoGenerateReturnID),
        AETransactionID(kAnyTransactionID),
        &event
      )
      guard eventStatus == noErr else { return false }
      defer { _ = AEDisposeDesc(&event) }

      var urlDesc = AEDesc()
      let utf8Bytes = Array(urlString.utf8)
      let urlDescStatus = utf8Bytes.withUnsafeBytes { raw in
        AECreateDesc(
          DescType(typeUTF8Text),
          raw.baseAddress,
          utf8Bytes.count,
          &urlDesc
        )
      }
      guard urlDescStatus == noErr else { return false }
      defer { _ = AEDisposeDesc(&urlDesc) }

      let putStatus = AEPutParamDesc(&event, AEKeyword(keyDirectObject), &urlDesc)
      guard putStatus == noErr else { return false }

      let sendStatus = AESendMessage(
        &event,
        nil,
        AESendMode(kAENoReply),
        3000
      )
      return sendStatus == noErr
    #else
      return false
    #endif
  }

  // MARK: - Fast Synchronous Browser Shim Client

  /// Synchronous Unix domain socket client invoked by the `$BROWSER` shim script via
  /// `agentc --_local-oauth-open <socketPath> <targetURL>`.
  /// Returns `0` on success, `1` on validation or transport failure.
  static func runBrowserShimClient(socketPath: String, targetURL: String) -> Int32 {
    guard !targetURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
      emitStderr("agentc oauth broker: missing target URL\n")
      return 1
    }

    let request = OAuthBrokerRequest(url: targetURL, pid: Int32(getpid()))
    guard let requestData = try? JSONEncoder().encode(request) else {
      emitStderr("agentc oauth broker: failed to encode request\n")
      return 1
    }
    guard requestData.count <= maxPayloadBytes else {
      emitStderr("agentc oauth broker: request exceeded 1 MB limit\n")
      return 1
    }

    let fd = posixUnixStreamSocket()
    guard fd >= 0 else {
      emitStderr("agentc oauth broker: failed to create Unix socket (errno=\(errno))\n")
      return 1
    }
    defer { _ = posixClose(fd) }

    #if os(macOS)
      var noSigPipe: Int32 = 1
      _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))
    #endif

    var tv = timeval(tv_sec: 30, tv_usec: 0)
    _ = setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

    guard connectUnixSocket(fd: fd, path: socketPath) else {
      emitStderr("agentc oauth broker: unable to connect to socket \(socketPath)\n")
      return 1
    }

    guard writeAll(requestData, to: fd) else {
      emitStderr("agentc oauth broker: failed to write request\n")
      return 1
    }
    _ = posixShutdown(fd, Int32(SHUT_WR))

    guard let reply = readAll(from: fd, limit: maxPayloadBytes), !reply.isEmpty else {
      emitStderr("agentc oauth broker: empty response from server\n")
      return 1
    }

    guard let response = try? JSONDecoder().decode(OAuthBrokerResponse.self, from: reply) else {
      emitStderr("agentc oauth broker: malformed response from server\n")
      return 1
    }

    if response.ok {
      return 0
    }
    emitStderr("agentc oauth broker: \(response.error ?? "request rejected")\n")
    return 1
  }

  // MARK: - POSIX Helpers

  private static func bindAndListenUnixSocket(at path: String) throws -> Int32 {
    _ = posixUnlink(path)

    let fd = posixUnixStreamSocket()
    guard fd >= 0 else {
      throw BrokerError("Failed to create OAuth broker socket (errno=\(errno)).")
    }

    var addr = sockaddr_un()
    addr.sun_family = sa_family_t(AF_UNIX)
    let pathBytes = Array(path.utf8CString)
    let capacity = MemoryLayout.size(ofValue: addr.sun_path)
    guard pathBytes.count <= capacity else {
      _ = posixClose(fd)
      throw BrokerError("OAuth broker socket path is too long: \(path)")
    }
    withUnsafeMutableBytes(of: &addr.sun_path) { dst in
      pathBytes.withUnsafeBytes { src in
        dst.copyMemory(from: src)
      }
    }

    let addrLen = socklen_t(MemoryLayout<sockaddr_un>.size)
    let bound = withUnsafePointer(to: &addr) {
      $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
        posixBind(fd, $0, addrLen)
      }
    }
    guard bound == 0 else {
      let err = errno
      _ = posixClose(fd)
      throw BrokerError("Failed to bind OAuth broker socket (errno=\(err)).")
    }

    _ = posixChmod(path, 0o600)

    guard posixListen(fd, 16) == 0 else {
      let err = errno
      _ = posixClose(fd)
      _ = posixUnlink(path)
      throw BrokerError("Failed to listen on OAuth broker socket (errno=\(err)).")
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
        posixConnect(fd, $0, addrLen) == 0
      }
    }
  }

  private static func readAll(from fd: Int32, limit: Int) -> Data? {
    var result = Data()
    var buffer = [UInt8](repeating: 0, count: 16_384)
    while true {
      let n = buffer.withUnsafeMutableBytes { buf in
        posixRead(fd, buf.baseAddress, buf.count)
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
    data.withUnsafeBytes { raw in
      guard let base = raw.baseAddress else { return true }
      var written = 0
      while written < raw.count {
        let n = posixWrite(fd, base.advanced(by: written), raw.count - written)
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

  private static func emitStderr(_ message: String) {
    _ = writeAll(Data(message.utf8), to: STDERR_FILENO)
  }

  private static func shellSingleQuote(_ value: String) -> String {
    "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
  }

  private static func posixUnixStreamSocket() -> Int32 {
    #if canImport(Darwin)
      return Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
    #elseif canImport(Glibc)
      return Glibc.socket(AF_UNIX, Int32(SOCK_STREAM.rawValue), 0)
    #elseif canImport(Musl)
      return Musl.socket(AF_UNIX, SOCK_STREAM, 0)
    #else
      return -1
    #endif
  }

  private static func posixBind(_ fd: Int32, _ addr: UnsafePointer<sockaddr>, _ len: socklen_t)
    -> Int32
  {
    #if canImport(Darwin)
      return Darwin.bind(fd, addr, len)
    #elseif canImport(Glibc)
      return Glibc.bind(fd, addr, len)
    #elseif canImport(Musl)
      return Musl.bind(fd, addr, len)
    #else
      return -1
    #endif
  }

  private static func posixListen(_ fd: Int32, _ backlog: Int32) -> Int32 {
    #if canImport(Darwin)
      return Darwin.listen(fd, backlog)
    #elseif canImport(Glibc)
      return Glibc.listen(fd, backlog)
    #elseif canImport(Musl)
      return Musl.listen(fd, backlog)
    #else
      return -1
    #endif
  }

  private static func posixAccept(_ fd: Int32) -> Int32 {
    #if canImport(Darwin)
      return Darwin.accept(fd, nil, nil)
    #elseif canImport(Glibc)
      return Glibc.accept(fd, nil, nil)
    #elseif canImport(Musl)
      return Musl.accept(fd, nil, nil)
    #else
      return -1
    #endif
  }

  private static func posixConnect(_ fd: Int32, _ addr: UnsafePointer<sockaddr>, _ len: socklen_t)
    -> Int32
  {
    #if canImport(Darwin)
      return Darwin.connect(fd, addr, len)
    #elseif canImport(Glibc)
      return Glibc.connect(fd, addr, len)
    #elseif canImport(Musl)
      return Musl.connect(fd, addr, len)
    #else
      return -1
    #endif
  }

  private static func posixRead(_ fd: Int32, _ buf: UnsafeMutableRawPointer?, _ count: Int) -> Int {
    #if canImport(Darwin)
      return Darwin.read(fd, buf, count)
    #elseif canImport(Glibc)
      return Glibc.read(fd, buf, count)
    #elseif canImport(Musl)
      return Musl.read(fd, buf, count)
    #else
      return -1
    #endif
  }

  private static func posixWrite(_ fd: Int32, _ buf: UnsafeRawPointer?, _ count: Int) -> Int {
    #if canImport(Darwin)
      return Darwin.write(fd, buf, count)
    #elseif canImport(Glibc)
      return Glibc.write(fd, buf, count)
    #elseif canImport(Musl)
      return Musl.write(fd, buf, count)
    #else
      return -1
    #endif
  }

  private static func posixShutdown(_ fd: Int32, _ how: Int32) -> Int32 {
    #if canImport(Darwin)
      return Darwin.shutdown(fd, how)
    #elseif canImport(Glibc)
      return Glibc.shutdown(fd, how)
    #elseif canImport(Musl)
      return Musl.shutdown(fd, how)
    #else
      return -1
    #endif
  }

  private static func posixClose(_ fd: Int32) -> Int32 {
    #if canImport(Darwin)
      return Darwin.close(fd)
    #elseif canImport(Glibc)
      return Glibc.close(fd)
    #elseif canImport(Musl)
      return Musl.close(fd)
    #else
      return -1
    #endif
  }

  private static func posixUnlink(_ path: String) -> Int32 {
    #if canImport(Darwin)
      return Darwin.unlink(path)
    #elseif canImport(Glibc)
      return Glibc.unlink(path)
    #elseif canImport(Musl)
      return Musl.unlink(path)
    #else
      return -1
    #endif
  }

  private static func posixChmod(_ path: String, _ mode: mode_t) -> Int32 {
    #if canImport(Darwin)
      return Darwin.chmod(path, mode)
    #elseif canImport(Glibc)
      return Glibc.chmod(path, mode)
    #elseif canImport(Musl)
      return Musl.chmod(path, mode)
    #else
      return -1
    #endif
  }
}
