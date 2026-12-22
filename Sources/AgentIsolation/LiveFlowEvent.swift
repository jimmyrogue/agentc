import Foundation
import Synchronization

#if canImport(Darwin)
  import Darwin
#elseif canImport(Glibc)
  import Glibc
#elseif canImport(Musl)
  import Musl
#endif

// MARK: - Live Flow Event Protocol

public enum LiveFlowChannel: String, Codable, Sendable, CaseIterable, Hashable {
  case network
  case dns
  case mcp
  case hostBridge
}

public enum LiveFlowPhase: String, Codable, Sendable, Equatable, Hashable {
  case started
  case forwarding
  case responding
  case blocked
  case done
  case failed

  public var isActive: Bool {
    switch self {
    case .started, .forwarding, .responding:
      return true
    case .blocked, .done, .failed:
      return false
    }
  }

  public var isTerminal: Bool { !isActive }
}

public struct LiveFlowHop: Codable, Sendable, Equatable, Hashable {
  public let id: String
  public let label: String
  public let role: String  // "source" | "hub" | "transit" | "landing" | "cache" | "target" | "host"

  public init(id: String, label: String, role: String) {
    self.id = id
    self.label = label
    self.role = role
  }
}

public struct LiveFlowPathRewrite: Codable, Sendable, Equatable, Hashable {
  public let from: String
  public let to: String

  public init(from: String, to: String) {
    self.from = from
    self.to = to
  }
}

public struct LiveFlowHostExecInfo: Codable, Sendable, Equatable, Hashable {
  public static let maxArguments = 64
  public static let maxTotalArgumentBytes = 4096
  public static let maxSingleFieldBytes = 1024
  public static let maxPathRewrites = 8
  public static let maxDetailPreviewChars = 512

  public let command: String
  public let arguments: [String]
  public let argumentsTruncated: Bool
  public let cwd: String?
  public let hostPath: String?
  /// "configured" | "cached" | "once" | "session" | "always" | "deny"
  public let authorization: String?
  public let reason: String?
  public let pathRewrites: [LiveFlowPathRewrite]

  public init(
    command: String,
    arguments: [String] = [],
    argumentsTruncated: Bool = false,
    cwd: String? = nil,
    hostPath: String? = nil,
    authorization: String? = nil,
    reason: String? = nil,
    pathRewrites: [LiveFlowPathRewrite] = []
  ) {
    self.command = command
    self.arguments = arguments
    self.argumentsTruncated = argumentsTruncated
    self.cwd = cwd
    self.hostPath = hostPath
    self.authorization = authorization
    self.reason = reason
    self.pathRewrites = pathRewrites
  }

  /// Captures arguments safely within memory and socket framing budgets.
  public static func clampedArguments(
    _ rawArguments: [String],
    maxCount: Int = maxArguments,
    maxTotalBytes: Int = maxTotalArgumentBytes
  ) -> (arguments: [String], truncated: Bool) {
    var result: [String] = []
    var totalBytes = 0
    var truncated = false
    for arg in rawArguments {
      if result.count >= maxCount {
        truncated = true
        break
      }
      let remaining = maxTotalBytes - totalBytes
      if remaining <= 0 {
        truncated = true
        break
      }
      let argBytes = arg.utf8.count
      if argBytes <= remaining {
        result.append(arg)
        totalBytes += argBytes
      } else {
        result.append(truncateUTF8(arg, maxBytes: remaining))
        totalBytes = maxTotalBytes
        truncated = true
        break
      }
    }
    return (result, truncated)
  }

  public static func truncateUTF8(_ value: String, maxBytes: Int) -> String {
    guard maxBytes > 0 else { return "" }
    if value.utf8.count <= maxBytes { return value }
    var end = value.startIndex
    var count = 0
    for idx in value.indices {
      let charLen = String(value[idx]).utf8.count
      if count + charLen > maxBytes { break }
      count += charLen
      end = value.index(after: idx)
    }
    return String(value[..<end])
  }

  public static func shellQuote(_ arg: String) -> String {
    guard !arg.isEmpty else { return "''" }
    let safeChars = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_./:=+@,%"))
    if arg.unicodeScalars.allSatisfy({ safeChars.contains($0) }) {
      return arg
    }
    return "'" + arg.replacingOccurrences(of: "'", with: "'\\''") + "'"
  }

  /// Shell-escaped arguments string (without the command name).
  public var formattedArguments: String {
    guard !arguments.isEmpty else { return "" }
    let joined = arguments.map(Self.shellQuote).joined(separator: " ")
    return argumentsTruncated ? "\(joined) …" : joined
  }

  /// Full shell-escaped command line (`command arg1 arg2 ...`).
  public var formattedCommandLine: String {
    guard !arguments.isEmpty else { return Self.shellQuote(command) }
    return "\(Self.shellQuote(command)) \(formattedArguments)"
  }
}

public struct LiveFlowMCPCallInfo: Codable, Sendable, Equatable, Hashable {
  public let traceId: String
  public let pack: String
  public let toolName: String
  public let readOnly: Bool
  public let argumentsPreview: String?
  public let approval: String?
  public let resultPreview: String?

  public init(
    traceId: String,
    pack: String,
    toolName: String,
    readOnly: Bool = false,
    argumentsPreview: String? = nil,
    approval: String? = nil,
    resultPreview: String? = nil
  ) {
    self.traceId = traceId
    self.pack = pack
    self.toolName = toolName
    self.readOnly = readOnly
    self.argumentsPreview = argumentsPreview.map {
      LiveFlowHostExecInfo.truncateUTF8($0, maxBytes: LiveFlowHostExecInfo.maxDetailPreviewChars)
    }
    self.approval = approval
    self.resultPreview = resultPreview.map {
      LiveFlowHostExecInfo.truncateUTF8($0, maxBytes: LiveFlowHostExecInfo.maxDetailPreviewChars)
    }
  }
}

/// Real-time incremental update for a single request/connection traversing agentc's
/// isolation boundary (Network/SOCKS5, DNS/DoH, Host MCP Bridge, or HostBridge/PathNAT).
public struct LiveFlowEvent: Codable, Sendable, Equatable, Identifiable {
  public let id: String
  public let timestamp: Date
  public let sessionId: String?
  public let workspacePath: String?
  public let workspaceName: String?
  public let profile: String?
  public let agent: String?
  public let channel: LiveFlowChannel
  public let phase: LiveFlowPhase
  public let title: String
  public let subtitle: String?
  public let targetKey: String
  public let targetLabel: String
  public let hops: [LiveFlowHop]
  public let bytesUp: Int64
  public let bytesDown: Int64
  public let ttftMs: Int?
  public let durationMs: Int?
  public let pathRewritesIn: Int
  public let pathRewritesOut: Int
  public let cacheHit: Bool
  public let statusCode: Int?
  public let errorMessage: String?
  public let detail: String?
  public let hostExec: LiveFlowHostExecInfo?
  public let mcpCall: LiveFlowMCPCallInfo?

  public init(
    id: String,
    timestamp: Date = Date(),
    sessionId: String? = nil,
    workspacePath: String? = nil,
    workspaceName: String? = nil,
    profile: String? = nil,
    agent: String? = nil,
    channel: LiveFlowChannel,
    phase: LiveFlowPhase,
    title: String,
    subtitle: String? = nil,
    targetKey: String,
    targetLabel: String,
    hops: [LiveFlowHop] = [],
    bytesUp: Int64 = 0,
    bytesDown: Int64 = 0,
    ttftMs: Int? = nil,
    durationMs: Int? = nil,
    pathRewritesIn: Int = 0,
    pathRewritesOut: Int = 0,
    cacheHit: Bool = false,
    statusCode: Int? = nil,
    errorMessage: String? = nil,
    detail: String? = nil,
    hostExec: LiveFlowHostExecInfo? = nil,
    mcpCall: LiveFlowMCPCallInfo? = nil
  ) {
    self.id = id
    self.timestamp = timestamp
    self.sessionId = sessionId
    self.workspacePath = workspacePath
    self.workspaceName = workspaceName
    self.profile = profile
    self.agent = agent
    self.channel = channel
    self.phase = phase
    self.title = title
    self.subtitle = subtitle
    self.targetKey = targetKey
    self.targetLabel = targetLabel
    self.hops = hops
    self.bytesUp = bytesUp
    self.bytesDown = bytesDown
    self.ttftMs = ttftMs
    self.durationMs = durationMs
    self.pathRewritesIn = pathRewritesIn
    self.pathRewritesOut = pathRewritesOut
    self.cacheHit = cacheHit
    self.statusCode = statusCode
    self.errorMessage = errorMessage
    self.detail = detail
    self.hostExec = hostExec
    self.mcpCall = mcpCall
  }
}

// MARK: - Unix Domain Socket Path & Helpers

public enum LiveFlowSocketConfig {
  public static func defaultSocketPath() -> String {
    TelemetryStore.defaultTelemetryDirectory()
      .appendingPathComponent("live-flow.sock").path
  }

  static func makeUnixAddress(_ path: String) -> (addr: sockaddr_un, length: socklen_t)? {
    let utf8 = Array(path.utf8)
    var addr = sockaddr_un()
    let maxLen = MemoryLayout.size(ofValue: addr.sun_path) - 1
    guard !utf8.isEmpty, utf8.count <= maxLen else { return nil }
    #if canImport(Darwin)
      addr.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
    #endif
    addr.sun_family = sa_family_t(AF_UNIX)
    withUnsafeMutableBytes(of: &addr.sun_path) { buf in
      buf.copyBytes(from: utf8)
      buf[utf8.count] = 0
    }
    let length = socklen_t(MemoryLayout.offset(of: \sockaddr_un.sun_path)! + utf8.count + 1)
    return (addr, length)
  }

  static func configureNonBlocking(_ fd: Int32) {
    let flags = fcntl(fd, F_GETFL, 0)
    if flags >= 0 {
      _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)
    }
    #if canImport(Darwin)
      var noSigPipe: Int32 = 1
      _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))
    #endif
  }

  static func makeEncoder() -> JSONEncoder {
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    return encoder
  }

  static func makeDecoder() -> JSONDecoder {
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    return decoder
  }
}

// MARK: - Non-Blocking Unix Socket Client (VM / Proxy / Bridge Emitters)

/// Fire-and-forget NDJSON emitter over a local Unix Domain Socket (`live-flow.sock`).
///
/// Designed for zero impact on hot paths:
/// - When the GUI server is not listening, reconnect attempts back off for 2 seconds,
///   reducing `emit()` to a single monotonic clock check with zero syscalls or disk I/O.
/// - Writes are non-blocking and drop cleanly if the receiver falls behind.
public final class LiveFlowClient: Sendable {
  public static let shared = LiveFlowClient(socketPath: LiveFlowSocketConfig.defaultSocketPath())

  public let socketPath: String
  private let reconnectCooldown: Duration

  private struct State {
    var fd: Int32 = -1
    var nextReconnectAt: ContinuousClock.Instant? = nil
    var closed = false
  }

  private let state = Mutex(State())
  private let clock = ContinuousClock()

  public init(socketPath: String, reconnectCooldown: Duration = .seconds(2)) {
    self.socketPath = socketPath
    self.reconnectCooldown = reconnectCooldown
  }

  deinit {
    closeConnection()
  }

  public func closeConnection() {
    state.withLock { st in
      st.closed = true
      if st.fd >= 0 {
        close(st.fd)
        st.fd = -1
      }
    }
  }

  /// Emits one event to the live GUI receiver if listening. Never blocks or throws.
  public func emit(_ event: LiveFlowEvent) {
    let now = clock.now
    // Fast path: check if we already know the server is absent within cooldown.
    let shouldAttempt = state.withLock { st -> Bool in
      if st.closed { return false }
      if st.fd >= 0 { return true }
      if let next = st.nextReconnectAt, now < next { return false }
      return true
    }
    guard shouldAttempt else { return }

    guard var payload = try? LiveFlowSocketConfig.makeEncoder().encode(event) else { return }
    payload.append(0x0A)

    state.withLock { st in
      guard !st.closed else { return }
      if st.fd < 0 {
        if let next = st.nextReconnectAt, now < next { return }
        guard let connectedFD = Self.connectNonBlocking(path: socketPath) else {
          st.nextReconnectAt = now.advanced(by: reconnectCooldown)
          return
        }
        st.fd = connectedFD
        st.nextReconnectAt = nil
      }

      if !Self.writeNonBlocking(payload, to: st.fd) {
        close(st.fd)
        st.fd = -1
        // Try one immediate reconnect if an existing connection broke (e.g. GUI restarted).
        if let freshFD = Self.connectNonBlocking(path: socketPath) {
          st.fd = freshFD
          if !Self.writeNonBlocking(payload, to: freshFD) {
            close(freshFD)
            st.fd = -1
            st.nextReconnectAt = now.advanced(by: reconnectCooldown)
          }
        } else {
          st.nextReconnectAt = now.advanced(by: reconnectCooldown)
        }
      }
    }
  }

  private static func connectNonBlocking(path: String) -> Int32? {
    guard var target = LiveFlowSocketConfig.makeUnixAddress(path) else { return nil }
    #if canImport(Glibc)
      let fd = socket(AF_UNIX, Int32(SOCK_STREAM.rawValue), 0)
    #else
      let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    #endif
    guard fd >= 0 else { return nil }
    LiveFlowSocketConfig.configureNonBlocking(fd)

    let rc = withUnsafePointer(to: &target.addr) { ptr in
      ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
        connect(fd, sockPtr, target.length)
      }
    }
    if rc == 0 || errno == EINPROGRESS {
      return fd
    }
    close(fd)
    return nil
  }

  private static func writeNonBlocking(_ data: Data, to fd: Int32) -> Bool {
    data.withUnsafeBytes { buf in
      guard let base = buf.baseAddress else { return true }
      var written = 0
      while written < buf.count {
        #if canImport(Darwin)
          let n = send(fd, base.advanced(by: written), buf.count - written, 0)
        #else
          let n = send(fd, base.advanced(by: written), buf.count - written, Int32(MSG_NOSIGNAL))
        #endif
        if n > 0 {
          written += n
          continue
        }
        if n < 0 && errno == EINTR {
          continue
        }
        if n < 0 && (errno == EAGAIN || errno == EWOULDBLOCK) {
          // If nothing was written yet, drop this single telemetry update cleanly;
          // if a partial NDJSON line was written, close the connection so the
          // receiver never sees a corrupted line.
          return written == 0
        }
        return false
      }
      return true
    }
  }
}

// MARK: - Unix Domain Socket Server (GUI Receiver)

/// Lightweight pure-memory Unix Domain Socket NDJSON receiver hosted by `agentc.app`.
///
/// Accepts multiple concurrent `agentc` session processes on a single `poll()` loop
/// with zero disk persistence and immediate shutdown via a wakeup pipe.
public final class LiveFlowServer: Sendable {
  public let socketPath: String

  private struct State {
    var listenFD: Int32 = -1
    var wakeReadFD: Int32 = -1
    var wakeWriteFD: Int32 = -1
    var stopped = false
  }

  private let state = Mutex(State())
  private let onEvent: @Sendable (LiveFlowEvent) -> Void

  public init(
    socketPath: String = LiveFlowSocketConfig.defaultSocketPath(),
    onEvent: @escaping @Sendable (LiveFlowEvent) -> Void
  ) {
    self.socketPath = socketPath
    self.onEvent = onEvent
  }

  deinit {
    stop()
  }

  public func start() throws {
    let parent = URL(fileURLWithPath: socketPath).deletingLastPathComponent()
    try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
    _ = unlink(socketPath)

    guard var target = LiveFlowSocketConfig.makeUnixAddress(socketPath) else {
      throw NSError(
        domain: "LiveFlowServer", code: 1,
        userInfo: [NSLocalizedDescriptionKey: "Invalid live flow socket path: \(socketPath)"])
    }

    #if canImport(Glibc)
      let listenFD = socket(AF_UNIX, Int32(SOCK_STREAM.rawValue), 0)
    #else
      let listenFD = socket(AF_UNIX, SOCK_STREAM, 0)
    #endif
    guard listenFD >= 0 else {
      throw NSError(
        domain: "LiveFlowServer", code: Int(errno),
        userInfo: [NSLocalizedDescriptionKey: "Failed to create AF_UNIX socket (errno \(errno))"])
    }
    LiveFlowSocketConfig.configureNonBlocking(listenFD)

    let bindRC = withUnsafePointer(to: &target.addr) { ptr in
      ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
        bind(listenFD, sockPtr, target.length)
      }
    }
    guard bindRC == 0 else {
      let code = errno
      close(listenFD)
      throw NSError(
        domain: "LiveFlowServer", code: Int(code),
        userInfo: [NSLocalizedDescriptionKey: "Failed to bind live flow socket (errno \(code))"])
    }
    _ = chmod(socketPath, 0o600)

    guard listen(listenFD, 32) == 0 else {
      let code = errno
      close(listenFD)
      _ = unlink(socketPath)
      throw NSError(
        domain: "LiveFlowServer", code: Int(code),
        userInfo: [NSLocalizedDescriptionKey: "Failed to listen on live flow socket (errno \(code))"])
    }

    var pipeFDs: [Int32] = [-1, -1]
    guard pipe(&pipeFDs) == 0 else {
      let code = errno
      close(listenFD)
      _ = unlink(socketPath)
      throw NSError(
        domain: "LiveFlowServer", code: Int(code),
        userInfo: [NSLocalizedDescriptionKey: "Failed to create wakeup pipe (errno \(code))"])
    }
    let wakeReadFD = pipeFDs[0]
    let wakeWriteFD = pipeFDs[1]
    LiveFlowSocketConfig.configureNonBlocking(wakeReadFD)
    LiveFlowSocketConfig.configureNonBlocking(wakeWriteFD)

    state.withLock { st in
      st.listenFD = listenFD
      st.wakeReadFD = wakeReadFD
      st.wakeWriteFD = wakeWriteFD
      st.stopped = false
    }

    let thread = Thread { [weak self] in
      self?.runLoop(listenFD: listenFD, wakeReadFD: wakeReadFD)
    }
    thread.name = "agentc.live-flow-server"
    thread.qualityOfService = .utility
    thread.start()
  }

  public func stop() {
    let wakeFD: Int32 = state.withLock { st in
      if st.stopped { return -1 }
      st.stopped = true
      return st.wakeWriteFD
    }
    if wakeFD >= 0 {
      var b: UInt8 = 1
      _ = write(wakeFD, &b, 1)
    }
    state.withLock { st in
      if st.wakeWriteFD >= 0 {
        close(st.wakeWriteFD)
        st.wakeWriteFD = -1
      }
    }
    _ = unlink(socketPath)
  }

  private func runLoop(listenFD: Int32, wakeReadFD: Int32) {
    var clients: [Int32: Data] = [:]
    let decoder = LiveFlowSocketConfig.makeDecoder()
    var readBuf = [UInt8](repeating: 0, count: 16384)
    let maxLineBytes = 256 * 1024

    defer {
      for fd in clients.keys { close(fd) }
      close(listenFD)
      close(wakeReadFD)
      state.withLock { st in
        st.listenFD = -1
        st.wakeReadFD = -1
      }
    }

    while !state.withLock({ $0.stopped }) {
      var fds: [pollfd] = [
        pollfd(fd: wakeReadFD, events: Int16(POLLIN), revents: 0),
        pollfd(fd: listenFD, events: Int16(POLLIN), revents: 0),
      ]
      let clientFDs = Array(clients.keys)
      for fd in clientFDs {
        fds.append(pollfd(fd: fd, events: Int16(POLLIN), revents: 0))
      }

      let rc = fds.withUnsafeMutableBufferPointer { buf -> Int32 in
        guard let base = buf.baseAddress else { return 0 }
        #if canImport(Darwin)
          return Darwin.poll(base, nfds_t(buf.count), -1)
        #elseif canImport(Glibc)
          return Glibc.poll(base, nfds_t(buf.count), -1)
        #else
          return Musl.poll(base, nfds_t(buf.count), -1)
        #endif
      }
      if rc < 0 {
        if errno == EINTR { continue }
        break
      }

      if (fds[0].revents & Int16(POLLIN | POLLHUP | POLLERR)) != 0 {
        break
      }

      if (fds[1].revents & Int16(POLLIN)) != 0 {
        while clients.count < 64 {
          let cfd = accept(listenFD, nil, nil)
          if cfd < 0 { break }
          LiveFlowSocketConfig.configureNonBlocking(cfd)
          clients[cfd] = Data()
        }
      }

      for (idx, cfd) in clientFDs.enumerated() {
        let rev = fds[idx + 2].revents
        guard rev != 0 else { continue }
        var closedPeer = false
        while true {
          let n = readBuf.withUnsafeMutableBytes { buf in
            read(cfd, buf.baseAddress, buf.count)
          }
          if n > 0 {
            var acc = clients[cfd] ?? Data()
            acc.append(contentsOf: readBuf.prefix(n))
            while let nl = acc.firstIndex(of: 0x0A) {
              let line = acc[acc.startIndex..<nl]
              acc.removeSubrange(acc.startIndex...nl)
              if !line.isEmpty,
                let event = try? decoder.decode(LiveFlowEvent.self, from: Data(line))
              {
                onEvent(event)
              }
            }
            if acc.count > maxLineBytes {
              acc.removeAll(keepingCapacity: false)
            }
            clients[cfd] = acc
          } else if n == 0 {
            closedPeer = true
            break
          } else {
            if errno == EINTR { continue }
            if errno == EAGAIN || errno == EWOULDBLOCK { break }
            closedPeer = true
            break
          }
        }
        if closedPeer || (rev & Int16(POLLERR | POLLNVAL)) != 0 {
          close(cfd)
          clients.removeValue(forKey: cfd)
        }
      }
    }
  }
}
