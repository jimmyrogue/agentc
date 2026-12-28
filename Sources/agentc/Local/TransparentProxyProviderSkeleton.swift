#if os(macOS) && canImport(NetworkExtension)
  import Darwin
  import Foundation
  import Network
  import NetworkExtension
  import Synchronization

  /// macOS `NETransparentProxyProvider` implementation for Tier 3 zero-Seatbelt-nesting
  /// local isolation (Developer ID signed System Extension builds).
  ///
  /// How it works:
  /// 1. Every outbound TCP/UDP flow on macOS enters `handleNewFlow(_:)`.
  /// 2. The provider extracts the originating process's PID from
  ///    `flow.metaData.sourceAppAuditToken` (`audit_token_t.val[5]`) and walks its
  ///    ancestor process chain via `TransparentProxyRegistry`.
  /// 3. Flows belonging to ordinary host apps (not descended from any registered
  ///    `agentc` session) return `false` immediately so macOS handles them natively
  ///    with zero overhead or interference.
  /// 4. Matched TCP flows are checked against SSRF/private-target and domain block
  ///    policies, then tunneled over the session's registered SOCKS5 proxy using
  ///    RFC 1928 remote DNS (`ATYP=0x03`) so the host never leaks DNS queries.
  /// 5. Matched UDP flows (including QUIC/HTTP3) are explicitly refused so Chromium,
  ///    Electron, and native clients cleanly fall back to TCP/TLS through SOCKS5
  ///    with zero UDP leak.
  final class AgentcTransparentProxyProvider: NETransparentProxyProvider, @unchecked Sendable {
    private static let auditTokenElementCount = 8
    private static let auditTokenPIDIndex = 5
    private static let expectedAuditTokenByteCount =
      auditTokenElementCount * MemoryLayout<UInt32>.size

    let registry: TransparentProxyRegistry
    private let activeRelays = Mutex<[UUID: TCPFlowRelay]>([:])

    override init() {
      self.registry = TransparentProxyRegistry(
        storageURL: TransparentProxyCoordinator.defaultRegistryURL()
      )
      super.init()
    }

    init(registry: TransparentProxyRegistry) {
      self.registry = registry
      super.init()
    }

    // MARK: - NETransparentProxyProvider Lifecycle

    override func startProxy(
      options: [String: Any]? = nil,
      completionHandler: @escaping @Sendable ((any Error)?) -> Void
    ) {
      let settings = TransparentProxyCoordinator.buildNetworkSettings(excludeLoopback: true)
      setTunnelNetworkSettings(settings, completionHandler: completionHandler)
    }

    override func stopProxy(
      with reason: NEProviderStopReason,
      completionHandler: @escaping @Sendable () -> Void
    ) {
      let relays = activeRelays.withLock { map -> [TCPFlowRelay] in
        let values = Array(map.values)
        map.removeAll()
        return values
      }
      for relay in relays {
        relay.cancel()
      }
      completionHandler()
    }

    override func handleNewFlow(_ flow: NEAppProxyFlow) -> Bool {
      guard let auditTokenData = flow.metaData.sourceAppAuditToken,
        let sourcePID = Self.extractPID(fromAuditToken: auditTokenData),
        let route = registry.resolveRoute(forPID: sourcePID)
      else {
        // Non-agentc host process: return false so macOS routes directly untouched.
        return false
      }

      if let tcpFlow = flow as? NEAppProxyTCPFlow {
        return handleMatchedTCPFlow(tcpFlow, route: route)
      }

      if let udpFlow = flow as? NEAppProxyUDPFlow {
        return handleMatchedUDPFlow(udpFlow, route: route)
      }

      return false
    }

    // MARK: - Matched Flow Handling

    private func handleMatchedTCPFlow(
      _ flow: NEAppProxyTCPFlow,
      route: SessionRouteRegistration
    ) -> Bool {
      guard
        let destination = Self.extractHostAndPort(
          from: flow.remoteFlowEndpoint,
          preferredHostname: flow.remoteHostname
        )
      else {
        refuseFlow(flow, reason: "Unable to determine remote destination for TCP flow.")
        return true
      }

      if Self.shouldBlockDestination(host: destination.host, route: route) {
        refuseFlow(
          flow,
          reason: "Blocked destination '\(destination.host)' by session '\(route.sessionId)' policy."
        )
        return true
      }

      let relayID = UUID()
      let relay = TCPFlowRelay(
        id: relayID,
        flow: flow,
        targetHost: destination.host,
        targetPort: destination.port,
        route: route
      ) { [weak self] finishedID in
        _ = self?.activeRelays.withLock { $0.removeValue(forKey: finishedID) }
      }

      activeRelays.withLock { $0[relayID] = relay }
      relay.start()
      return true
    }

    /// Rejects direct external UDP/QUIC for matched `agentc` session processes so
    /// Electron/Chromium and other clients cleanly fall back to TCP/TLS through the
    /// session's SOCKS5 proxy without leaking UDP packets.
    ///
    /// Note: In `NETransparentProxyProvider`, returning `false` would allow the flow
    /// to bypass the proxy and go direct; claiming (`true`) and closing with
    /// `NEAppProxyFlowError.refused` enforces the block.
    private func handleMatchedUDPFlow(
      _ flow: NEAppProxyUDPFlow,
      route: SessionRouteRegistration
    ) -> Bool {
      refuseFlow(
        flow,
        reason:
          "Direct external UDP/QUIC disabled for agentc session '\(route.sessionId)' (profile '\(route.profileName)')."
      )
      return true
    }

    private func refuseFlow(_ flow: NEAppProxyFlow, reason: String) {
      let error = NSError(
        domain: NEAppProxyErrorDomain,
        code: NEAppProxyFlowError.Code.refused.rawValue,
        userInfo: [NSLocalizedDescriptionKey: reason]
      )
      flow.closeReadWithError(error)
      flow.closeWriteWithError(error)
    }

    // MARK: - Pure Testable Helpers

    /// Extracts the originating `pid_t` from a raw 32-byte macOS `audit_token_t`
    /// buffer (`val[5]` of the 8-`UInt32` Mach audit token struct, identical to
    /// `audit_token_to_pid`).
    ///
    /// Returns `nil` if `data` is not exactly 32 bytes or encodes a non-positive PID.
    static func extractPID(fromAuditToken data: Data) -> pid_t? {
      guard data.count == expectedAuditTokenByteCount else { return nil }
      let byteOffset = auditTokenPIDIndex * MemoryLayout<UInt32>.size
      let rawPID: UInt32 = data.withUnsafeBytes { buffer in
        buffer.loadUnaligned(fromByteOffset: byteOffset, as: UInt32.self)
      }
      let pid = pid_t(bitPattern: rawPID)
      return pid > 0 ? pid : nil
    }

    /// Evaluates whether a destination host must be refused under `route`'s
    /// private-target SSRF filter and domain blocklist.
    static func shouldBlockDestination(
      host: String,
      route: SessionRouteRegistration
    ) -> Bool {
      if route.blockPrivateTargets && LocalHTTPProxyBridge.isBlockedTargetHost(host) {
        return true
      }
      if route.isDomainBlocked(host) {
        return true
      }
      return false
    }

    /// Extracts `(host, port)` from an `NWEndpoint`, preferring `preferredHostname`
    /// (from `NEAppProxyFlow.remoteHostname`) when available so connect-by-name
    /// flows preserve the original domain for remote SOCKS5 DNS (`ATYP=0x03`).
    static func extractHostAndPort(
      from endpoint: NWEndpoint,
      preferredHostname: String? = nil
    ) -> (host: String, port: UInt16)? {
      guard case .hostPort(let host, let port) = endpoint else { return nil }
      let portValue = port.rawValue
      guard portValue > 0 else { return nil }

      if let preferred = preferredHostname?.trimmingCharacters(in: .whitespacesAndNewlines),
        !preferred.isEmpty
      {
        return (preferred, portValue)
      }

      switch host {
      case .name(let hostname, _):
        let trimmed = hostname.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return (trimmed, portValue)
      case .ipv4(let address):
        guard let formatted = formatIPv4(address.rawValue) else { return nil }
        return (formatted, portValue)
      case .ipv6(let address):
        guard let formatted = formatIPv6(address.rawValue) else { return nil }
        return (formatted, portValue)
      @unknown default:
        return nil
      }
    }

    private static func formatIPv4(_ rawBytes: Data) -> String? {
      guard rawBytes.count == 4 else { return nil }
      var addr = in_addr()
      rawBytes.withUnsafeBytes { src in
        withUnsafeMutableBytes(of: &addr) { dst in
          dst.copyMemory(from: src)
        }
      }
      var buf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
      guard inet_ntop(AF_INET, &addr, &buf, socklen_t(buf.count)) != nil else { return nil }
      return String(decoding: buf.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    private static func formatIPv6(_ rawBytes: Data) -> String? {
      guard rawBytes.count == 16 else { return nil }
      var addr = in6_addr()
      rawBytes.withUnsafeBytes { src in
        withUnsafeMutableBytes(of: &addr) { dst in
          dst.copyMemory(from: src)
        }
      }
      var buf = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
      guard inet_ntop(AF_INET6, &addr, &buf, socklen_t(buf.count)) != nil else { return nil }
      return String(decoding: buf.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }
  }

  // MARK: - Bidirectional SOCKS5 TCP Flow Relay

  /// Encapsulates a single intercepted `NEAppProxyTCPFlow` and its upstream
  /// `NWConnection` to the session's SOCKS5 proxy, serializing all state
  /// transitions on a dedicated serial `DispatchQueue`.
  ///
  /// `@unchecked Sendable` is sound because `NEAppProxyTCPFlow` is documented as
  /// thread-safe by Apple's `NetworkExtension` framework and all mutable relay
  /// state is accessed exclusively on `queue`.
  private final class TCPFlowRelay: @unchecked Sendable {
    private static let readChunkSize = 65_536
    private static let handshakeTimeoutSeconds: Double = 10.0

    private let id: UUID
    private let flow: NEAppProxyTCPFlow
    private let targetHost: String
    private let targetPort: UInt16
    private let route: SessionRouteRegistration
    private let onFinish: @Sendable (UUID) -> Void
    private let queue: DispatchQueue

    private var connection: NWConnection?
    private var handshakeTimeout: DispatchWorkItem?
    private var handshakeStarted = false
    private var flowReadEOF = false
    private var upstreamReadEOF = false
    private var isClosed = false

    init(
      id: UUID,
      flow: NEAppProxyTCPFlow,
      targetHost: String,
      targetPort: UInt16,
      route: SessionRouteRegistration,
      onFinish: @escaping @Sendable (UUID) -> Void
    ) {
      self.id = id
      self.flow = flow
      self.targetHost = targetHost
      self.targetPort = targetPort
      self.route = route
      self.onFinish = onFinish
      self.queue = DispatchQueue(label: "com.agentc.netext.relay.\(id.uuidString)")
    }

    func start() {
      queue.async { [weak self] in
        self?.dialUpstreamSOCKS5()
      }
    }

    func cancel() {
      queue.async { [weak self] in
        self?.finish(error: Self.makeFlowError(.aborted, "Transparent proxy stopped."))
      }
    }

    // MARK: - SOCKS5 Handshake (RFC 1928)

    private func dialUpstreamSOCKS5() {
      guard !isClosed else { return }
      guard let socksPort = NWEndpoint.Port(rawValue: route.socks5Port), route.socks5Port > 0 else {
        finish(error: Self.makeFlowError(.invalidArgument, "Invalid SOCKS5 proxy port."))
        return
      }

      let conn = NWConnection(
        host: NWEndpoint.Host(route.socks5Host),
        port: socksPort,
        using: .tcp
      )
      self.connection = conn

      let timeoutWork = DispatchWorkItem { [weak self] in
        self?.finish(
          error: Self.makeFlowError(.timedOut, "Timed out connecting to SOCKS5 proxy.")
        )
      }
      self.handshakeTimeout = timeoutWork
      queue.asyncAfter(deadline: .now() + Self.handshakeTimeoutSeconds, execute: timeoutWork)

      conn.stateUpdateHandler = { [weak self] state in
        guard let self else { return }
        switch state {
        case .ready:
          if !self.handshakeStarted {
            self.handshakeStarted = true
            self.sendSOCKS5Greeting()
          }
        case .failed(let error):
          self.finish(error: error)
        case .cancelled:
          self.finish(error: nil)
        default:
          break
        }
      }
      conn.start(queue: queue)
    }

    private func sendSOCKS5Greeting() {
      guard !isClosed, let connection else { return }
      // RFC 1928 greeting: VER=0x05, NMETHODS=1, METHODS=[0x00 (NO AUTH)]
      let greeting = Data([0x05, 0x01, 0x00])
      connection.send(
        content: greeting,
        completion: .contentProcessed { [weak self] error in
          guard let self else { return }
          if let error {
            self.finish(error: error)
            return
          }
          self.receiveExactly(2) { result in
            switch result {
            case .failure(let error):
              self.finish(error: error)
            case .success(let reply):
              guard reply.count == 2, reply[0] == 0x05, reply[1] == 0x00 else {
                self.finish(
                  error: Self.makeFlowError(.refused, "SOCKS5 proxy rejected authentication method.")
                )
                return
              }
              self.sendSOCKS5Connect()
            }
          }
        }
      )
    }

    private func sendSOCKS5Connect() {
      guard !isClosed, let connection else { return }
      guard
        let requestBytes = LocalHTTPProxyBridge.encodeSOCKS5ConnectRequest(
          host: targetHost,
          port: targetPort
        )
      else {
        finish(
          error: Self.makeFlowError(
            .invalidArgument,
            "Unable to encode SOCKS5 CONNECT target '\(targetHost):\(targetPort)'."
          )
        )
        return
      }

      connection.send(
        content: Data(requestBytes),
        completion: .contentProcessed { [weak self] error in
          guard let self else { return }
          if let error {
            self.finish(error: error)
            return
          }
          self.receiveSOCKS5ConnectReply()
        }
      )
    }

    private func receiveSOCKS5ConnectReply() {
      receiveExactly(4) { [weak self] result in
        guard let self else { return }
        switch result {
        case .failure(let error):
          self.finish(error: error)
        case .success(let header):
          guard header.count == 4, header[0] == 0x05, header[1] == 0x00 else {
            self.finish(
              error: Self.makeFlowError(
                .hostUnreachable,
                "SOCKS5 CONNECT failed with reply code \(header.count > 1 ? header[1] : 0xff)."
              )
            )
            return
          }
          let atyp = header[3]
          switch atyp {
          case 0x01:
            // IPv4 (4 bytes) + BND.PORT (2 bytes)
            self.drainReplyRemainder(byteCount: 6)
          case 0x04:
            // IPv6 (16 bytes) + BND.PORT (2 bytes)
            self.drainReplyRemainder(byteCount: 18)
          case 0x03:
            // Domain length (1 byte) + domain + BND.PORT (2 bytes)
            self.receiveExactly(1) { lenResult in
              switch lenResult {
              case .failure(let error):
                self.finish(error: error)
              case .success(let lenData):
                let domainLen = Int(lenData[0])
                self.drainReplyRemainder(byteCount: domainLen + 2)
              }
            }
          default:
            self.finish(
              error: Self.makeFlowError(.internal, "Unsupported SOCKS5 reply ATYP \(atyp).")
            )
          }
        }
      }
    }

    private func drainReplyRemainder(byteCount: Int) {
      receiveExactly(byteCount) { [weak self] result in
        guard let self else { return }
        switch result {
        case .failure(let error):
          self.finish(error: error)
        case .success:
          self.openFlowAndStartRelay()
        }
      }
    }

    private func receiveExactly(
      _ count: Int,
      accumulated: Data = Data(),
      completion: @escaping @Sendable (Result<Data, any Error>) -> Void
    ) {
      guard !isClosed, let connection else {
        completion(.failure(Self.makeFlowError(.aborted, "Relay closed during SOCKS5 handshake.")))
        return
      }
      let remaining = count - accumulated.count
      guard remaining > 0 else {
        completion(.success(accumulated))
        return
      }
      connection.receive(
        minimumIncompleteLength: 1,
        maximumLength: remaining
      ) { [weak self] content, _, isComplete, error in
        guard let self else { return }
        if let error {
          completion(.failure(error))
          return
        }
        var next = accumulated
        if let content, !content.isEmpty {
          next.append(content)
        }
        if next.count >= count {
          completion(.success(next))
          return
        }
        if isComplete {
          completion(
            .failure(Self.makeFlowError(.peerReset, "Unexpected EOF during SOCKS5 handshake."))
          )
          return
        }
        self.receiveExactly(count, accumulated: next, completion: completion)
      }
    }

    // MARK: - Bidirectional Relay

    private func openFlowAndStartRelay() {
      guard !isClosed else { return }
      handshakeTimeout?.cancel()
      handshakeTimeout = nil

      flow.open(withLocalFlowEndpoint: nil) { [weak self] error in
        guard let self else { return }
        self.queue.async {
          if let error {
            self.finish(error: error)
            return
          }
          guard !self.isClosed else { return }
          self.pumpFlowToUpstream()
          self.pumpUpstreamToFlow()
        }
      }
    }

    private func pumpFlowToUpstream() {
      guard !isClosed else { return }
      flow.readData { [weak self] data, error in
        guard let self else { return }
        self.queue.async { [weak self] in
          guard let self, !self.isClosed else { return }
          if let error {
            self.finish(error: error)
            return
          }
          guard let data, !data.isEmpty else {
            self.flowReadEOF = true
            self.connection?.send(
              content: nil,
              contentContext: .finalMessage,
              isComplete: true,
              completion: .contentProcessed { _ in }
            )
            if self.upstreamReadEOF {
              self.finish(error: nil)
            }
            return
          }
          self.connection?.send(
            content: data,
            completion: .contentProcessed { [weak self] sendError in
              guard let self else { return }
              if let sendError {
                self.finish(error: sendError)
                return
              }
              self.pumpFlowToUpstream()
            }
          )
        }
      }
    }

    private func pumpUpstreamToFlow() {
      guard !isClosed, let connection else { return }
      connection.receive(
        minimumIncompleteLength: 1,
        maximumLength: Self.readChunkSize
      ) { [weak self] data, _, isComplete, error in
        guard let self else { return }
        guard !self.isClosed else { return }
        if let error {
          self.finish(error: error)
          return
        }
        if let data, !data.isEmpty {
          self.flow.write(data) { [weak self] writeError in
            guard let self else { return }
            self.queue.async {
              guard !self.isClosed else { return }
              if let writeError {
                self.finish(error: writeError)
                return
              }
              if isComplete {
                self.handleUpstreamEOF()
              } else {
                self.pumpUpstreamToFlow()
              }
            }
          }
          return
        }
        if isComplete {
          self.handleUpstreamEOF()
        } else {
          self.pumpUpstreamToFlow()
        }
      }
    }

    private func handleUpstreamEOF() {
      upstreamReadEOF = true
      flow.closeWriteWithError(nil)
      if flowReadEOF {
        finish(error: nil)
      }
    }

    private func finish(error: (any Error)?) {
      guard !isClosed else { return }
      isClosed = true

      handshakeTimeout?.cancel()
      handshakeTimeout = nil

      let nsError = error as NSError?
      flow.closeReadWithError(nsError)
      flow.closeWriteWithError(nsError)

      connection?.stateUpdateHandler = nil
      connection?.cancel()
      connection = nil

      onFinish(id)
    }

    private static func makeFlowError(
      _ code: NEAppProxyFlowError.Code,
      _ message: String
    ) -> NSError {
      NSError(
        domain: NEAppProxyErrorDomain,
        code: code.rawValue,
        userInfo: [NSLocalizedDescriptionKey: message]
      )
    }
  }
#endif
