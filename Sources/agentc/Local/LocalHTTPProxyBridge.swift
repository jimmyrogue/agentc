import AgentIsolation
import Foundation
import Logging
import NIOCore
import NIOPosix

#if canImport(Darwin)
  import Darwin
#elseif canImport(Glibc)
  import Glibc
#elseif canImport(Musl)
  import Musl
#endif

/// Loopback HTTP/HTTPS forward proxy that tunnels all requests through an upstream
/// SOCKS5 proxy using remote DNS resolution (`ATYP=DOMAINNAME`).
///
/// Used in local execution mode when the user configures an external `--socks5-proxy`
/// instead of the built-in `mihomo` `ProxySidecar` (which natively exposes `mixed-port`).
/// Claude Code's Bun runtime only accepts `http://` proxies, so this bridge converts
/// `HTTP CONNECT` and plain HTTP requests into authenticated SOCKS5 tunnels without
/// ever resolving target hostnames on the host Mac.
final class LocalHTTPProxyBridge: Sendable {
  struct BridgeError: Error, LocalizedError, CustomStringConvertible {
    let message: String
    init(_ message: String) { self.message = message }
    var description: String { message }
    var errorDescription: String? { message }
  }

  struct TelemetryContext: Sendable {
    let sessionId: String
    let workspacePath: String
    let profile: String
    let agent: String
    let routeLabel: String

    var workspaceName: String {
      URL(fileURLWithPath: workspacePath).lastPathComponent
    }
  }

  let port: UInt16
  var proxyURL: String { "http://127.0.0.1:\(port)" }

  private let group: MultiThreadedEventLoopGroup
  private let channel: any Channel

  private init(port: UInt16, group: MultiThreadedEventLoopGroup, channel: any Channel) {
    self.port = port
    self.group = group
    self.channel = channel
  }

  static func start(
    upstream: SOCKS5Proxy,
    listenPort: UInt16 = 0,
    connectTimeout: TimeAmount = .seconds(10),
    telemetry: TelemetryContext? = nil,
    allowPrivateTargets: Bool = false,
    blockedDomains: Set<String> = []
  ) throws -> LocalHTTPProxyBridge {
    let group = MultiThreadedEventLoopGroup(numberOfThreads: 2)
    do {
      let bootstrap = ServerBootstrap(group: group)
        .serverChannelOption(.backlog, value: 128)
        .serverChannelOption(.socketOption(.so_reuseaddr), value: 1)
        .childChannelInitializer { channel in
          channel.pipeline.addHandler(
            LocalHTTPFrontendHandler(
              upstream: upstream,
              connectTimeout: connectTimeout,
              telemetry: telemetry,
              allowPrivateTargets: allowPrivateTargets,
              blockedDomains: blockedDomains
            )
          )
        }
        .childChannelOption(.socketOption(.so_reuseaddr), value: 1)
        .childChannelOption(.allowRemoteHalfClosure, value: true)

      let channel = try bootstrap.bind(host: "127.0.0.1", port: Int(listenPort)).wait()
      guard let boundPort = channel.localAddress?.port, boundPort > 0, boundPort <= 65535 else {
        try? channel.close().wait()
        group.shutdownGracefully { _ in }
        throw BridgeError("Failed to determine bound loopback port for local HTTP proxy bridge.")
      }
      return LocalHTTPProxyBridge(port: UInt16(boundPort), group: group, channel: channel)
    } catch {
      group.shutdownGracefully { _ in }
      throw error
    }
  }

  func stop() {
    try? channel.close().wait()
    if MultiThreadedEventLoopGroup.currentEventLoop == nil {
      try? group.syncShutdownGracefully()
    } else {
      group.shutdownGracefully { _ in }
    }
  }

  // MARK: - Request Head Parsing (Testable Helpers)

  enum ParsedRequest: Equatable, Sendable {
    case connect(host: String, port: UInt16)
    case http(host: String, port: UInt16, rewrittenHead: String)
  }

  static func parseRequestHead(_ rawHead: String) -> ParsedRequest? {
    let normalized = rawHead.replacingOccurrences(of: "\r\n", with: "\n")
    let lines = normalized.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    guard let requestLine = lines.first, !requestLine.isEmpty else { return nil }
    let parts = requestLine.split(separator: " ", omittingEmptySubsequences: true)
    guard parts.count >= 3 else { return nil }
    let method = String(parts[0]).uppercased()
    let target = String(parts[1])
    let version = String(parts[2])
    guard version.hasPrefix("HTTP/1."),
      !method.isEmpty,
      method.unicodeScalars.allSatisfy({ $0.value >= 0x41 && $0.value <= 0x5A })
    else { return nil }

    if method == "CONNECT" {
      guard let (host, port) = parseAuthority(target, defaultPort: 443) else { return nil }
      return .connect(host: host, port: port)
    }

    // Plain HTTP proxy request: target is usually absolute-form `http://host[:port]/path?q`.
    let host: String
    let port: UInt16
    let originPath: String
    if let url = URLComponents(string: target),
      let scheme = url.scheme?.lowercased(),
      scheme == "http",
      let urlHost = url.host, !urlHost.isEmpty
    {
      host = stripIPv6Brackets(urlHost)
      let rawPort = url.port ?? 80
      guard (1...65535).contains(rawPort) else { return nil }
      port = UInt16(rawPort)
      var path = url.percentEncodedPath
      if path.isEmpty { path = "/" }
      if let query = url.percentEncodedQuery {
        path += "?\(query)"
      }
      originPath = path
    } else if target.hasPrefix("/") {
      // Fallback to Host header when a client sends origin-form directly.
      guard let hostHeader = extractHeader(named: "host", from: lines.dropFirst()),
        let parsed = parseAuthority(hostHeader, defaultPort: 80)
      else { return nil }
      host = parsed.host
      port = parsed.port
      originPath = target
    } else {
      return nil
    }

    guard isValidTargetHost(host),
      !originPath.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F })
    else { return nil }

    var outLines: [String] = ["\(method) \(originPath) HTTP/1.1"]
    var sawHost = false
    for rawLine in lines.dropFirst() {
      guard !rawLine.isEmpty else { continue }
      guard let colon = rawLine.firstIndex(of: ":") else { continue }
      let name = rawLine[..<colon].trimmingCharacters(in: .whitespaces)
      let lower = name.lowercased()
      if lower == "proxy-connection" || lower == "proxy-authorization" || lower == "connection" {
        continue
      }
      if lower == "host" { sawHost = true }
      outLines.append(rawLine)
    }
    if !sawHost {
      let hostVal = port == 80 ? formatHostHeader(host) : "\(formatHostHeader(host)):\(port)"
      outLines.append("Host: \(hostVal)")
    }
    outLines.append("Connection: close")
    return .http(host: host, port: port, rewrittenHead: outLines.joined(separator: "\r\n") + "\r\n\r\n")
  }

  static func parseAuthority(_ raw: String, defaultPort: UInt16) -> (host: String, port: UInt16)? {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty, !trimmed.contains("\0") else { return nil }

    if trimmed.hasPrefix("[") {
      guard let closeBracket = trimmed.firstIndex(of: "]") else { return nil }
      let host = String(trimmed[trimmed.index(after: trimmed.startIndex)..<closeBracket])
      guard isValidTargetHost(host) else { return nil }
      let rest = trimmed[trimmed.index(after: closeBracket)...]
      if rest.isEmpty {
        return (host, defaultPort)
      }
      guard rest.hasPrefix(":"), let port = UInt16(rest.dropFirst()), port > 0 else { return nil }
      return (host, port)
    }

    if let colon = trimmed.lastIndex(of: ":"), !trimmed[..<colon].contains(":") {
      let host = String(trimmed[..<colon])
      let portStr = String(trimmed[trimmed.index(after: colon)...])
      guard isValidTargetHost(host), let port = UInt16(portStr), port > 0 else { return nil }
      return (host, port)
    }

    guard isValidTargetHost(trimmed) else { return nil }
    return (trimmed, defaultPort)
  }

  static func encodeSOCKS5ConnectRequest(host: String, port: UInt16) -> [UInt8]? {
    let portHi = UInt8(port >> 8)
    let portLo = UInt8(port & 0xff)

    var ipv4 = in_addr()
    if host.withCString({ inet_pton(AF_INET, $0, &ipv4) }) == 1 {
      var addrBytes = [UInt8](repeating: 0, count: 4)
      withUnsafeBytes(of: &ipv4) { raw in
        for i in 0..<4 { addrBytes[i] = raw[i] }
      }
      return [0x05, 0x01, 0x00, 0x01] + addrBytes + [portHi, portLo]
    }

    var ipv6 = in6_addr()
    if host.withCString({ inet_pton(AF_INET6, $0, &ipv6) }) == 1 {
      var addrBytes = [UInt8](repeating: 0, count: 16)
      withUnsafeBytes(of: &ipv6) { raw in
        for i in 0..<16 { addrBytes[i] = raw[i] }
      }
      return [0x05, 0x01, 0x00, 0x04] + addrBytes + [portHi, portLo]
    }

    // Remote DNS resolution via ATYP=0x03 (DOMAINNAME) prevents host-side DNS leaks.
    let domainBytes = Array(host.utf8)
    guard (1...255).contains(domainBytes.count) else { return nil }
    return [0x05, 0x01, 0x00, 0x03, UInt8(domainBytes.count)] + domainBytes + [portHi, portLo]
  }

  /// Matches `rawHost` against a domain denylist (case-insensitive, trailing-dot stripped,
  /// exact domain or subdomain suffix match — e.g. `"sentry.io"` matches `"o123.ingest.sentry.io"`).
  static func isBlockedDomain(_ rawHost: String, blockedDomains: Set<String>) -> Bool {
    guard !blockedDomains.isEmpty else { return false }
    var host = stripIPv6Brackets(rawHost)
      .trimmingCharacters(in: .whitespacesAndNewlines)
      .lowercased()
    while host.hasSuffix(".") {
      host.removeLast()
    }
    guard !host.isEmpty else { return false }

    for rawRule in blockedDomains {
      var rule = rawRule.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
      while rule.hasPrefix(".") { rule.removeFirst() }
      while rule.hasSuffix(".") { rule.removeLast() }
      guard !rule.isEmpty else { continue }
      if host == rule || host.hasSuffix(".\(rule)") {
        return true
      }
    }
    return false
  }

  /// Blocks loopback, link-local, RFC1918/ULA private LAN, CGNAT, fake-IP, multicast,
  /// and local mDNS hostnames so fenced processes cannot SSRF host loopback/LAN services
  /// through an external SOCKS5 proxy.
  static func isBlockedTargetHost(_ rawHost: String) -> Bool {
    let cleaned = stripIPv6Brackets(rawHost)
      .trimmingCharacters(in: .whitespacesAndNewlines)
      .lowercased()
    let trimmed = cleaned.hasSuffix(".") ? String(cleaned.dropLast()) : cleaned
    if trimmed.isEmpty { return true }
    if trimmed == "localhost" || trimmed.hasSuffix(".localhost")
      || trimmed == "ip6-localhost" || trimmed == "ip6-loopback"
      || trimmed.hasSuffix(".local")
    {
      return true
    }

    var ipv4 = in_addr()
    if trimmed.withCString({ inet_pton(AF_INET, $0, &ipv4) }) == 1 {
      return isBlockedIPv4(UInt32(bigEndian: ipv4.s_addr))
    }

    // Strip optional IPv6 zone index (e.g. fe80::1%en0) before parsing.
    let v6Candidate = trimmed.split(separator: "%", maxSplits: 1).first.map(String.init) ?? trimmed
    var ipv6 = in6_addr()
    if v6Candidate.withCString({ inet_pton(AF_INET6, $0, &ipv6) }) == 1 {
      var bytes = [UInt8](repeating: 0, count: 16)
      withUnsafeBytes(of: &ipv6) { raw in
        for i in 0..<16 { bytes[i] = raw[i] }
      }
      return isBlockedIPv6(bytes)
    }

    return false
  }

  private static func isBlockedIPv4(_ addr: UInt32) -> Bool {
    let b0 = (addr >> 24) & 0xff
    let b1 = (addr >> 16) & 0xff
    if b0 == 0 { return true }                              // 0.0.0.0/8 unspecified
    if b0 == 10 { return true }                             // 10.0.0.0/8 RFC 1918
    if b0 == 100 && (b1 & 0xc0) == 64 { return true }       // 100.64.0.0/10 CGNAT / Tailscale
    if b0 == 127 { return true }                            // 127.0.0.0/8 loopback
    if b0 == 169 && b1 == 254 { return true }               // 169.254.0.0/16 link-local / metadata
    if b0 == 172 && (b1 & 0xf0) == 16 { return true }       // 172.16.0.0/12 RFC 1918
    if b0 == 192 && b1 == 168 { return true }               // 192.168.0.0/16 RFC 1918
    if b0 == 198 && (b1 == 18 || b1 == 19) { return true }  // 198.18.0.0/15 benchmarking / Clash fake-IP
    if b0 >= 224 { return true }                            // 224.0.0.0/4 multicast + 240/4 reserved
    return false
  }

  private static func isBlockedIPv6(_ bytes: [UInt8]) -> Bool {
    guard bytes.count == 16 else { return true }
    // :: (unspecified) and ::1 (loopback)
    if bytes[0..<15].allSatisfy({ $0 == 0 }) && (bytes[15] == 0 || bytes[15] == 1) {
      return true
    }
    // IPv4-mapped IPv6 ::ffff:0:0/96
    if bytes[0..<10].allSatisfy({ $0 == 0 }) && bytes[10] == 0xff && bytes[11] == 0xff {
      let v4 =
        (UInt32(bytes[12]) << 24) | (UInt32(bytes[13]) << 16) | (UInt32(bytes[14]) << 8)
        | UInt32(bytes[15])
      return isBlockedIPv4(v4)
    }
    if (bytes[0] & 0xfe) == 0xfc { return true }            // fc00::/7 ULA private
    if bytes[0] == 0xfe && (bytes[1] & 0xc0) == 0x80 { return true }  // fe80::/10 link-local
    if bytes[0] == 0xff { return true }                     // ff00::/8 multicast
    return false
  }

  private static func stripIPv6Brackets(_ host: String) -> String {
    if host.hasPrefix("["), host.hasSuffix("]") {
      return String(host.dropFirst().dropLast())
    }
    return host
  }

  private static func formatHostHeader(_ host: String) -> String {
    host.contains(":") && !host.hasPrefix("[") ? "[\(host)]" : host
  }

  private static func isValidTargetHost(_ host: String) -> Bool {
    guard !host.isEmpty, host.utf8.count <= 255 else { return false }
    return !host.unicodeScalars.contains { scalar in
      scalar.value <= 0x20 || scalar.value == 0x7F
    }
  }

  private static func extractHeader(named target: String, from lines: ArraySlice<String>) -> String? {
    for line in lines {
      guard let colon = line.firstIndex(of: ":") else { continue }
      let name = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
      if name == target {
        return line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
      }
    }
    return nil
  }
}

// MARK: - NIO Handlers (Single-EventLoop Scoped)

private final class LocalHTTPFrontendHandler: ChannelInboundHandler, @unchecked Sendable {
  typealias InboundIn = ByteBuffer
  typealias OutboundOut = ByteBuffer

  private static let maxHeaderBytes = 64 * 1024
  private static let maxPendingBytes = 4 * 1024 * 1024

  private enum State {
    case readingHead
    case connecting
    case relaying(any Channel)
    case closed
  }

  private let upstream: SOCKS5Proxy
  private let connectTimeout: TimeAmount
  private let telemetry: LocalHTTPProxyBridge.TelemetryContext?
  private let allowPrivateTargets: Bool
  private let blockedDomains: Set<String>
  private var state: State = .readingHead
  private var headBuffer = ByteBuffer()
  private var pendingToUpstream: [ByteBuffer] = []
  private var pendingBytes = 0
  private var clientInputClosed = false
  private var upstreamChannel: (any Channel)?

  private var flowID: String?
  private var flowHost: String?
  private var flowPort: UInt16 = 0
  private var flowIsConnect: Bool = true
  private var flowStartedAt: ContinuousClock.Instant?
  private var flowFirstDownAt: ContinuousClock.Instant?
  private var flowBytesUp: Int64 = 0
  private var flowBytesDown: Int64 = 0
  private var flowTerminalEmitted: Bool = false

  init(
    upstream: SOCKS5Proxy,
    connectTimeout: TimeAmount,
    telemetry: LocalHTTPProxyBridge.TelemetryContext? = nil,
    allowPrivateTargets: Bool = false,
    blockedDomains: Set<String> = []
  ) {
    self.upstream = upstream
    self.connectTimeout = connectTimeout
    self.telemetry = telemetry
    self.allowPrivateTargets = allowPrivateTargets
    self.blockedDomains = blockedDomains
  }

  func channelRead(context: ChannelHandlerContext, data: NIOAny) {
    var buf = unwrapInboundIn(data)
    switch state {
    case .readingHead:
      headBuffer.writeBuffer(&buf)
      if headBuffer.readableBytes > Self.maxHeaderBytes {
        sendErrorAndClose(context: context, status: "431 Request Header Fields Too Large")
        return
      }
      guard let headerEnd = findHeaderEnd(in: headBuffer) else { return }
      let headLen = headerEnd - headBuffer.readerIndex
      guard let rawHead = headBuffer.readString(length: headLen) else {
        sendErrorAndClose(context: context, status: "400 Bad Request")
        return
      }
      headBuffer.moveReaderIndex(forwardBy: 4)  // consume \r\n\r\n
      if headBuffer.readableBytes > 0 {
        let slice = headBuffer.slice()
        pendingBytes += slice.readableBytes
        pendingToUpstream.append(slice)
      }
      headBuffer.clear()

      guard let parsed = LocalHTTPProxyBridge.parseRequestHead(rawHead) else {
        sendErrorAndClose(context: context, status: "400 Bad Request")
        return
      }
      connectUpstream(context: context, parsed: parsed)

    case .connecting:
      if buf.readableBytes > 0 {
        pendingBytes += buf.readableBytes
        if pendingBytes > Self.maxPendingBytes {
          pendingToUpstream.removeAll(keepingCapacity: false)
          pendingBytes = 0
          upstreamChannel?.close(promise: nil)
          upstreamChannel = nil
          sendErrorAndClose(context: context, status: "413 Payload Too Large")
          return
        }
        pendingToUpstream.append(buf)
      }

    case .relaying(let peer):
      flowBytesUp += Int64(buf.readableBytes)
      peer.writeAndFlush(buf, promise: nil)

    case .closed:
      break
    }
  }

  func userInboundEventTriggered(context: ChannelHandlerContext, event: Any) {
    if let channelEvent = event as? ChannelEvent, channelEvent == .inputClosed {
      clientInputClosed = true
      if case .relaying(let peer) = state {
        peer.close(mode: .output, promise: nil)
      }
      return
    }
    context.fireUserInboundEventTriggered(event)
  }

  func channelInactive(context: ChannelHandlerContext) {
    emitFlowIfNeeded(phase: .done, errorMessage: nil)
    state = .closed
    pendingToUpstream.removeAll(keepingCapacity: false)
    pendingBytes = 0
    upstreamChannel?.close(promise: nil)
    upstreamChannel = nil
    context.fireChannelInactive()
  }

  func errorCaught(context: ChannelHandlerContext, error: any Error) {
    emitFlowIfNeeded(phase: .failed, errorMessage: error.localizedDescription)
    state = .closed
    upstreamChannel?.close(promise: nil)
    upstreamChannel = nil
    context.close(promise: nil)
  }

  private func emitFlowIfNeeded(phase: LiveFlowPhase, errorMessage: String?) {
    guard let telemetry, let flowID, let host = flowHost, let startedAt = flowStartedAt else {
      return
    }
    if phase.isTerminal {
      guard !flowTerminalEmitted else { return }
      flowTerminalEmitted = true
    } else if flowTerminalEmitted {
      return
    }
    let now = ContinuousClock.now
    let elapsed = startedAt.duration(to: now)
    let durationMs = max(
      0, Int(elapsed.components.seconds * 1000 + elapsed.components.attoseconds / 1_000_000_000_000_000))
    let ttftMs: Int? = flowFirstDownAt.map { first in
      let d = startedAt.duration(to: first)
      return max(0, Int(d.components.seconds * 1000 + d.components.attoseconds / 1_000_000_000_000_000))
    }
    let title = "\(host):\(flowPort)"
    let targetKey = "net:\(host)"
    let proto = flowIsConnect ? "TLS" : "HTTP"
    let hops: [LiveFlowHop] = [
      .init(id: "proxy:local", label: telemetry.routeLabel, role: "proxy"),
      .init(id: targetKey, label: title, role: "target"),
    ]
    LiveFlowClient.shared.emit(
      LiveFlowEvent(
        id: flowID,
        sessionId: telemetry.sessionId,
        workspacePath: telemetry.workspacePath,
        workspaceName: telemetry.workspaceName,
        profile: telemetry.profile,
        agent: telemetry.agent,
        channel: .network,
        phase: phase,
        title: title,
        subtitle: "\(proto) · \(telemetry.routeLabel)",
        targetKey: targetKey,
        targetLabel: host,
        hops: hops,
        bytesUp: flowBytesUp,
        bytesDown: flowBytesDown,
        ttftMs: ttftMs,
        durationMs: phase.isTerminal ? durationMs : nil,
        errorMessage: errorMessage,
        detail: telemetry.routeLabel
      )
    )
    if phase == .failed, let errorMessage, !errorMessage.isEmpty {
      TelemetryStore.shared.recordEvent(
        TelemetryEvent(
          sessionId: telemetry.sessionId,
          workspacePath: telemetry.workspacePath,
          kind: .error,
          title: "Proxy · \(title)",
          detail: telemetry.routeLabel,
          ok: false,
          errorMessage: errorMessage
        )
      )
    }
  }

  private func connectUpstream(
    context: ChannelHandlerContext,
    parsed: LocalHTTPProxyBridge.ParsedRequest
  ) {
    state = .connecting
    let clientChannel = context.channel
    let eventLoop = context.eventLoop

    let targetHost: String
    let targetPort: UInt16
    let isConnectTunnel: Bool
    let rewrittenHead: String?

    switch parsed {
    case .connect(let h, let p):
      targetHost = h
      targetPort = p
      isConnectTunnel = true
      rewrittenHead = nil
    case .http(let h, let p, let head):
      targetHost = h
      targetPort = p
      isConnectTunnel = false
      rewrittenHead = head
    }

    guard let socksRequest = LocalHTTPProxyBridge.encodeSOCKS5ConnectRequest(
      host: targetHost, port: targetPort)
    else {
      sendErrorAndClose(context: context, status: "400 Bad Request")
      return
    }

    if !allowPrivateTargets && LocalHTTPProxyBridge.isBlockedTargetHost(targetHost) {
      if telemetry != nil {
        flowID = "local-net-\(UUID().uuidString.prefix(12).lowercased())"
        flowHost = targetHost
        flowPort = targetPort
        flowIsConnect = isConnectTunnel
        flowStartedAt = ContinuousClock.now
        emitFlowIfNeeded(phase: .failed, errorMessage: "Blocked private or loopback target host")
      }
      sendErrorAndClose(context: context, status: "403 Forbidden")
      return
    }

    if LocalHTTPProxyBridge.isBlockedDomain(targetHost, blockedDomains: blockedDomains) {
      if telemetry != nil {
        flowID = "local-net-\(UUID().uuidString.prefix(12).lowercased())"
        flowHost = targetHost
        flowPort = targetPort
        flowIsConnect = isConnectTunnel
        flowStartedAt = ContinuousClock.now
        emitFlowIfNeeded(phase: .failed, errorMessage: "Blocked domain policy")
      }
      sendErrorAndClose(context: context, status: "403 Forbidden")
      return
    }

    if telemetry != nil {
      flowID = "local-net-\(UUID().uuidString.prefix(12).lowercased())"
      flowHost = targetHost
      flowPort = targetPort
      flowIsConnect = isConnectTunnel
      flowStartedAt = ContinuousClock.now
      flowBytesUp = Int64(pendingBytes)
      emitFlowIfNeeded(phase: .started, errorMessage: nil)
    }

    let backendHandler = LocalSOCKS5BackendHandler(
      upstream: upstream,
      connectRequestBytes: socksRequest,
      clientChannel: clientChannel,
      handshakeTimeout: connectTimeout,
      onEstablished: { [weak self] peerChannel in
        guard let self else {
          peerChannel.close(promise: nil)
          return
        }
        guard case .connecting = self.state else {
          peerChannel.close(promise: nil)
          return
        }
        self.state = .relaying(peerChannel)
        self.upstreamChannel = peerChannel
        self.emitFlowIfNeeded(phase: .forwarding, errorMessage: nil)

        if isConnectTunnel {
          var okBuf = clientChannel.allocator.buffer(capacity: 39)
          okBuf.writeString("HTTP/1.1 200 Connection Established\r\n\r\n")
          clientChannel.writeAndFlush(okBuf, promise: nil)
        } else if let rewrittenHead {
          var headBuf = peerChannel.allocator.buffer(capacity: rewrittenHead.utf8.count)
          headBuf.writeString(rewrittenHead)
          self.flowBytesUp += Int64(headBuf.readableBytes)
          peerChannel.write(headBuf, promise: nil)
        }

        if !self.pendingToUpstream.isEmpty {
          for chunk in self.pendingToUpstream {
            peerChannel.write(chunk, promise: nil)
          }
          self.pendingToUpstream.removeAll(keepingCapacity: false)
          self.pendingBytes = 0
          peerChannel.flush()
        } else if !isConnectTunnel {
          peerChannel.flush()
        }
        if self.clientInputClosed {
          peerChannel.close(mode: .output, promise: nil)
        }
      },
      onDownstreamBytes: { [weak self] count in
        guard let self, count > 0 else { return }
        if self.flowFirstDownAt == nil {
          self.flowFirstDownAt = ContinuousClock.now
        }
        self.flowBytesDown += Int64(count)
      },
      onFailed: { [weak self] reason in
        guard let self else { return }
        self.emitFlowIfNeeded(phase: .failed, errorMessage: reason)
        if case .connecting = self.state {
          self.state = .closed
          self.sendErrorOnChannel(clientChannel, status: "502 Bad Gateway")
        }
      }
    )

    let bootstrap = ClientBootstrap(group: eventLoop)
      .connectTimeout(connectTimeout)
      .channelOption(.socketOption(.so_reuseaddr), value: 1)
      .channelOption(.allowRemoteHalfClosure, value: true)
      .channelInitializer { channel in
        channel.pipeline.addHandler(backendHandler)
      }

    bootstrap.connect(host: upstream.host, port: Int(upstream.port)).whenComplete { [weak self] result in
      switch result {
      case .success(let channel):
        guard let self else {
          channel.close(promise: nil)
          return
        }
        if case .closed = self.state {
          channel.close(promise: nil)
          return
        }
        self.upstreamChannel = channel
      case .failure(let err):
        guard let self else { return }
        self.emitFlowIfNeeded(phase: .failed, errorMessage: err.localizedDescription)
        if case .connecting = self.state {
          self.state = .closed
          self.sendErrorOnChannel(clientChannel, status: "502 Bad Gateway")
        }
      }
    }
  }

  private func sendErrorAndClose(context: ChannelHandlerContext, status: String) {
    state = .closed
    sendErrorOnChannel(context.channel, status: status)
  }

  private func sendErrorOnChannel(_ channel: any Channel, status: String) {
    let body = "\(status)\n"
    let response =
      "HTTP/1.1 \(status)\r\nContent-Type: text/plain; charset=utf-8\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)"
    var buf = channel.allocator.buffer(capacity: response.utf8.count)
    buf.writeString(response)
    channel.writeAndFlush(buf).whenComplete { _ in
      channel.close(promise: nil)
    }
  }

  private func findHeaderEnd(in buffer: ByteBuffer) -> Int? {
    let start = buffer.readerIndex
    let end = buffer.writerIndex
    guard end - start >= 4 else { return nil }
    let bytes = buffer.readableBytesView
    var i = bytes.startIndex
    let limit = bytes.index(bytes.endIndex, offsetBy: -3)
    while i < limit {
      let i1 = bytes.index(after: i)
      let i2 = bytes.index(after: i1)
      let i3 = bytes.index(after: i2)
      if bytes[i] == 0x0D && bytes[i1] == 0x0A && bytes[i2] == 0x0D && bytes[i3] == 0x0A {
        return start + bytes.distance(from: bytes.startIndex, to: i)
      }
      i = i1
    }
    return nil
  }
}

private final class LocalSOCKS5BackendHandler: ChannelInboundHandler, @unchecked Sendable {
  typealias InboundIn = ByteBuffer
  typealias OutboundOut = ByteBuffer

  private enum Phase {
    case awaitingMethodSelection
    case awaitingUserPassAuth
    case awaitingConnectReply
    case relaying
    case failed
  }

  private let upstream: SOCKS5Proxy
  private let connectRequestBytes: [UInt8]
  private let clientChannel: any Channel
  private let handshakeTimeout: TimeAmount
  private let onEstablished: (any Channel) -> Void
  private let onDownstreamBytes: (Int) -> Void
  private let onFailed: (String) -> Void

  private var phase: Phase = .awaitingMethodSelection
  private var buffer = ByteBuffer()
  private var timeoutTask: Scheduled<Void>?

  init(
    upstream: SOCKS5Proxy,
    connectRequestBytes: [UInt8],
    clientChannel: any Channel,
    handshakeTimeout: TimeAmount,
    onEstablished: @escaping (any Channel) -> Void,
    onDownstreamBytes: @escaping (Int) -> Void = { _ in },
    onFailed: @escaping (String) -> Void
  ) {
    self.upstream = upstream
    self.connectRequestBytes = connectRequestBytes
    self.clientChannel = clientChannel
    self.handshakeTimeout = handshakeTimeout
    self.onEstablished = onEstablished
    self.onDownstreamBytes = onDownstreamBytes
    self.onFailed = onFailed
  }

  func channelActive(context: ChannelHandlerContext) {
    timeoutTask = context.eventLoop.scheduleTask(in: handshakeTimeout) { [weak self, channel = context.channel] in
      guard let self, self.phase != .relaying, self.phase != .failed else { return }
      self.fail(channel: channel, reason: "SOCKS5 handshake timed out")
    }
    let method: UInt8 = (upstream.username != nil && upstream.password != nil) ? 0x02 : 0x00
    var greeting = context.channel.allocator.buffer(capacity: 3)
    greeting.writeBytes([0x05, 0x01, method])
    context.writeAndFlush(wrapOutboundOut(greeting), promise: nil)
  }

  func channelRead(context: ChannelHandlerContext, data: NIOAny) {
    var chunk = unwrapInboundIn(data)
    if phase == .relaying {
      onDownstreamBytes(chunk.readableBytes)
      clientChannel.writeAndFlush(chunk, promise: nil)
      return
    }
    guard phase != .failed else { return }
    buffer.writeBuffer(&chunk)
    processHandshake(context: context)
  }

  func userInboundEventTriggered(context: ChannelHandlerContext, event: Any) {
    if let channelEvent = event as? ChannelEvent, channelEvent == .inputClosed {
      if phase == .relaying {
        clientChannel.close(mode: .output, promise: nil)
      }
      return
    }
    context.fireUserInboundEventTriggered(event)
  }

  func channelInactive(context: ChannelHandlerContext) {
    timeoutTask?.cancel()
    timeoutTask = nil
    if phase == .relaying {
      clientChannel.close(promise: nil)
    } else if phase != .failed {
      phase = .failed
      onFailed("SOCKS5 proxy closed connection during handshake")
    }
    context.fireChannelInactive()
  }

  func errorCaught(context: ChannelHandlerContext, error: any Error) {
    fail(channel: context.channel, reason: error.localizedDescription)
  }

  private func processHandshake(context: ChannelHandlerContext) {
    while true {
      switch phase {
      case .awaitingMethodSelection:
        guard buffer.readableBytes >= 2,
          let reply = buffer.readBytes(length: 2)
        else { return }
        let expectedMethod: UInt8 =
          (upstream.username != nil && upstream.password != nil) ? 0x02 : 0x00
        guard reply[0] == 0x05, reply[1] == expectedMethod else {
          fail(channel: context.channel, reason: "SOCKS5 method rejected")
          return
        }
        if expectedMethod == 0x02, let user = upstream.username, let pass = upstream.password {
          let userBytes = Array(user.utf8)
          let passBytes = Array(pass.utf8)
          guard (1...255).contains(userBytes.count), (1...255).contains(passBytes.count) else {
            fail(channel: context.channel, reason: "Invalid SOCKS5 credentials")
            return
          }
          var authBuf = context.channel.allocator.buffer(capacity: 3 + userBytes.count + passBytes.count)
          authBuf.writeBytes([0x01, UInt8(userBytes.count)] + userBytes + [UInt8(passBytes.count)] + passBytes)
          phase = .awaitingUserPassAuth
          context.writeAndFlush(wrapOutboundOut(authBuf), promise: nil)
        } else {
          sendConnectRequest(context: context)
        }

      case .awaitingUserPassAuth:
        guard buffer.readableBytes >= 2,
          let reply = buffer.readBytes(length: 2)
        else { return }
        guard reply[0] == 0x01, reply[1] == 0x00 else {
          fail(channel: context.channel, reason: "SOCKS5 authentication failed")
          return
        }
        sendConnectRequest(context: context)

      case .awaitingConnectReply:
        guard buffer.readableBytes >= 4 else { return }
        let start = buffer.readerIndex
        guard let ver = buffer.getInteger(at: start, as: UInt8.self),
          let rep = buffer.getInteger(at: start + 1, as: UInt8.self),
          let rsv = buffer.getInteger(at: start + 2, as: UInt8.self),
          let atyp = buffer.getInteger(at: start + 3, as: UInt8.self)
        else { return }
        guard ver == 0x05, rsv == 0x00 else {
          fail(channel: context.channel, reason: "Malformed SOCKS5 connect reply")
          return
        }
        let neededLen: Int
        switch atyp {
        case 0x01:
          neededLen = 4 + 4 + 2
        case 0x04:
          neededLen = 4 + 16 + 2
        case 0x03:
          guard buffer.readableBytes >= 5,
            let domLen = buffer.getInteger(at: start + 4, as: UInt8.self)
          else { return }
          neededLen = 4 + 1 + Int(domLen) + 2
        default:
          fail(channel: context.channel, reason: "Unsupported SOCKS5 reply ATYP")
          return
        }
        guard buffer.readableBytes >= neededLen else { return }
        buffer.moveReaderIndex(forwardBy: neededLen)
        guard rep == 0x00 else {
          fail(channel: context.channel, reason: "SOCKS5 connect rejected (REP=\(rep))")
          return
        }
        timeoutTask?.cancel()
        timeoutTask = nil
        phase = .relaying
        onEstablished(context.channel)
        if buffer.readableBytes > 0 {
          let trailing = buffer.slice()
          buffer.clear()
          onDownstreamBytes(trailing.readableBytes)
          clientChannel.writeAndFlush(trailing, promise: nil)
        }
        return

      case .relaying, .failed:
        return
      }
    }
  }

  private func sendConnectRequest(context: ChannelHandlerContext) {
    var reqBuf = context.channel.allocator.buffer(capacity: connectRequestBytes.count)
    reqBuf.writeBytes(connectRequestBytes)
    phase = .awaitingConnectReply
    context.writeAndFlush(wrapOutboundOut(reqBuf), promise: nil)
  }

  private func fail(channel: any Channel, reason: String) {
    guard phase != .failed else { return }
    timeoutTask?.cancel()
    timeoutTask = nil
    phase = .failed
    onFailed(reason)
    channel.close(promise: nil)
  }
}
