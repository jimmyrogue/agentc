#if os(macOS)
  import AgentIsolation
  import CSOCKSNetwork
  import Darwin
  import Foundation
  import Synchronization

  public enum SOCKSNetworkEngine {
    /// Runs exactly once in a private child process. Descriptors are borrowed,
    /// never closed. Any control byte or control EOF terminates the engine.
    public static func run(
      proxy: SOCKS5Proxy, packetFD: Int32, controlFD: Int32, hostMCPPort: UInt16?,
      guestMCPPort: UInt16? = nil, hostOTelPort: UInt16? = nil,
      hostForwardPort: UInt16? = nil, guestInboundPort: UInt16? = nil,
      identity: SOCKSNetworkIdentity = .legacyDefault
    ) async throws {
      let engine = PacketEngine(
        proxy: proxy, packetFD: packetFD,
        controlFD: controlFD, hostMCPPort: hostMCPPort, guestMCPPort: guestMCPPort,
        hostOTelPort: hostOTelPort,
        hostForwardPort: hostForwardPort,
        guestInboundPort: guestInboundPort,
        identity: identity)
      try await engine.run()
    }
  }

  private enum PacketEngineError: Error {
    case system(Int32)
    case alreadyInitialized
    case invalidHostMCPPort
    case stopped
    case invalidDNS
  }

  /// Every lwIP entry point (including timers and callbacks) executes on this
  /// actor. Network awaits are reentrant; no raw pointer crosses an await.
  private actor PacketEngine {
    private enum WaitReason {
      case upload, capacity, retry
    }

    private struct Waiter {
      let reason: WaitReason
      let continuation: CheckedContinuation<Void, Never>
    }

    private struct Flow {
      let tuple: Packet.Tuple
      let generation: UInt64
      let created: ContinuousClock.Instant
      var activity: ContinuousClock.Instant
      var firstDownAt: ContinuousClock.Instant?
      var lastLiveEmitAt: ContinuousClock.Instant?
      var retired: ContinuousClock.Instant?
      var started = false
      var connected = false
      var upstreamFinished = false
      var downstreamFinished = false
      var isHostMCP = false
      var isGatewayDNS = false
      var sniHost: String?
      var bytesUp: Int = 0
      var bytesDown: Int = 0
      var telemetryEmitted = false
      var connection: SOCKS5Connection?
      var tasks: [Task<Void, Never>] = []
      var uploadWaiter: Waiter?
      var downloadWaiter: Waiter?
    }

    private struct DNSJob {
      let created: ContinuousClock.Instant
      let task: Task<Void, Never>
      var connection: SOCKS5Connection?
    }

    private struct UDPFlow {
      let generation: UInt64
      let created: ContinuousClock.Instant
      var activity: ContinuousClock.Instant
      var association: SOCKS5UDPAssociation?
      // At most eight waiting datagrams plus one in-flight send per flow.
      var pending: [Data]
      var connecting: Task<Void, Never>?
      var sending: Task<Void, Never>?
      var receiving: Task<Void, Never>?
    }

    private enum HostReadOutcome: Sendable {
      case data(Data)
      case eof
      case retry
      case failed
    }

    /// Coordinates POSIX socket close across concurrent poll/read/send blocks
    /// so an active I/O call never races with FD reuse after `close()`.
    private final class ManagedSocketFD: Sendable {
      private struct State {
        var fd: Int32
        var activeOps: Int = 0
        var closed: Bool = false
      }

      private let state: Mutex<State>

      init(fd: Int32) {
        self.state = Mutex(State(fd: fd))
      }

      var isClosed: Bool {
        state.withLock { $0.closed }
      }

      func withFD<T>(_ body: (Int32) -> T) -> T? {
        let fd: Int32? = state.withLock { st in
          guard !st.closed, st.fd >= 0 else { return nil }
          st.activeOps += 1
          return st.fd
        }
        guard let fd else { return nil }
        defer {
          let fdToClose: Int32? = state.withLock { st in
            st.activeOps -= 1
            if st.closed && st.activeOps == 0 && st.fd >= 0 {
              let closing = st.fd
              st.fd = -1
              return closing
            }
            return nil
          }
          if let fdToClose {
            _ = Darwin.close(fdToClose)
          }
        }
        return body(fd)
      }

      func shutdownWrite() {
        let fd: Int32? = state.withLock { st in
          (!st.closed && st.fd >= 0) ? st.fd : nil
        }
        if let fd {
          _ = Darwin.shutdown(fd, SHUT_WR)
        }
      }

      func close() {
        let action: (shutdownFD: Int32?, closeFD: Int32?) = state.withLock { st in
          guard !st.closed else { return (nil, nil) }
          st.closed = true
          guard st.fd >= 0 else { return (nil, nil) }
          let current = st.fd
          if st.activeOps == 0 {
            st.fd = -1
            return (current, current)
          }
          return (current, nil)
        }
        if let shutdownFD = action.shutdownFD {
          _ = Darwin.shutdown(shutdownFD, SHUT_RDWR)
        }
        if let closeFD = action.closeFD {
          _ = Darwin.close(closeFD)
        }
      }

      deinit {
        let fdToClose: Int32? = state.withLock { st in
          guard st.fd >= 0 else { return nil }
          let closing = st.fd
          st.fd = -1
          st.closed = true
          return closing
        }
        if let fdToClose {
          _ = Darwin.close(fdToClose)
        }
      }
    }

    private struct InboundForwardFlow {
      let generation: UInt64
      let hostSocket: ManagedSocketFD
      let created: ContinuousClock.Instant
      var activity: ContinuousClock.Instant
      var retired: ContinuousClock.Instant?
      var connected = false
      var hostEOF = false
      var guestEOF = false
      var tasks: [Task<Void, Never>] = []
      var uploadWaiter: Waiter?
      var downloadWaiter: Waiter?
    }

    private static let inboundSlotBase: UInt32 = 128
    private static let inboundSlotCount: UInt32 = 32
    private static let inboundPortBase: UInt16 = 21000

    private let proxy: SOCKS5Proxy
    private let packetFD: Int32
    private let controlFD: Int32
    private let hostMCPPort: UInt16?
    private let guestMCPPort: UInt16?
    private let hostOTelPort: UInt16?
    private let hostForwardPort: UInt16?
    private let guestInboundPort: UInt16?
    private let identity: SOCKSNetworkIdentity
    private let output = LWIPOutput()
    private let clock = ContinuousClock()
    private var flows: [UInt32: Flow] = [:]
    private var inboundFlows: [UInt32: InboundForwardFlow] = [:]
    private var forwardListenerFD: Int32 = -1
    private var forwardAcceptSource: (any DispatchSourceRead)?
    private var tuples: [Packet.Tuple: UInt32] = [:]
    private var dns: [UInt64: DNSJob] = [:]
    private var dnsCache = DNSResponseCache()
    private var ipToDomain: [String: String] = [:]
    private var udpFlows: [Packet.Tuple: UDPFlow] = [:]
    private var udpUnavailableUntil: ContinuousClock.Instant?
    private var serial: UInt64 = 0
    private var stopped = false
    private var wakeups: PacketEngineWakeups?
    private var progress: UInt64 = 0

    init(
      proxy: SOCKS5Proxy, packetFD: Int32, controlFD: Int32, hostMCPPort: UInt16?,
      guestMCPPort: UInt16? = nil, hostOTelPort: UInt16? = nil,
      hostForwardPort: UInt16? = nil, guestInboundPort: UInt16? = nil,
      identity: SOCKSNetworkIdentity = .legacyDefault
    ) {
      self.proxy = proxy
      self.packetFD = packetFD
      self.controlFD = controlFD
      self.hostMCPPort = hostMCPPort
      self.guestMCPPort = guestMCPPort
      self.hostOTelPort = hostOTelPort
      self.hostForwardPort = hostForwardPort
      self.guestInboundPort = guestInboundPort
      self.identity = identity
    }

    func run() async throws {
      guard hostMCPPort != 0 && hostMCPPort != 53 else {
        throw PacketEngineError.invalidHostMCPPort
      }
      guard guestMCPPort != 0 && guestMCPPort != 53 else {
        throw PacketEngineError.invalidHostMCPPort
      }
      let packetFlags = fcntl(packetFD, F_GETFL)
      let controlFlags = fcntl(controlFD, F_GETFL)
      guard packetFlags >= 0, controlFlags >= 0 else { throw PacketEngineError.system(errno) }
      guard fcntl(packetFD, F_SETFL, packetFlags | O_NONBLOCK) == 0 else {
        throw PacketEngineError.system(errno)
      }
      defer { _ = fcntl(packetFD, F_SETFL, packetFlags) }
      guard fcntl(controlFD, F_SETFL, controlFlags | O_NONBLOCK) == 0 else {
        throw PacketEngineError.system(errno)
      }
      defer { _ = fcntl(controlFD, F_SETFL, controlFlags) }
      var one: Int32 = 1
      guard
        setsockopt(
          packetFD, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout.size(ofValue: one)))
          == 0,
        setsockopt(
          controlFD, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout.size(ofValue: one)))
          == 0
      else { throw PacketEngineError.system(errno) }
      guard output.initialize(identity: identity) else { throw PacketEngineError.alreadyInitialized }
      if let hostForwardPort, guestInboundPort != nil {
        try startHostForwardListener(port: hostForwardPort)
      }
      let wakeups = PacketEngineWakeups(packetFD: packetFD, controlFD: controlFD)
      self.wakeups = wakeups
      defer { self.wakeups = nil }
      do {
        wakeups.armReads()
        // One byte only, after the stack and both nonblocking channels are ready.
        var ready: UInt8 = 1
        guard Darwin.send(controlFD, &ready, 1, 0) == 1 else {
          throw PacketEngineError.system(errno)
        }
        try await withTaskCancellationHandler {
          try await eventLoop(wakeups)
        } onCancel: {
          // Finishing the mailbox wakes a quiet engine, even without any FD input.
          wakeups.stop()
        }
      } catch {
        await shutdown()
        throw error
      }
      await shutdown()
    }

    private func eventLoop(_ wakeups: PacketEngineWakeups) async throws {
      var buffer = [UInt8](repeating: 0, count: 1515)
      for await _ in wakeups.stream {
        guard !Task.isCancelled else { return }
        let events = wakeups.takeEvents()
        var control: UInt8 = 0
        let count = Darwin.recv(controlFD, &control, 1, 0)
        if count >= 0 { return }
        if errno != EAGAIN && errno != EWOULDBLOCK && errno != EINTR {
          throw PacketEngineError.system(errno)
        }
        // Work per turn is bounded so a saturated guest cannot starve control
        // EOF, cancellation, timers, or the proxy socket completion tasks.
        var inputProgress = false
        for _ in 0..<64 {
          let count = buffer.withUnsafeMutableBytes {
            Darwin.recv(packetFD, $0.baseAddress, $0.count, 0)
          }
          if count < 0 {
            if errno == EINTR { continue }
            if errno == EAGAIN || errno == EWOULDBLOCK { break }
            throw PacketEngineError.system(errno)
          }
          inputProgress = true
          if count <= 1514 { process(Array(buffer.prefix(count))) }
        }
        // Rearming level readiness reschedules a bounded turn if the input
        // budget was exhausted; neither descriptor is polled while idle.
        wakeups.armReads()
        if events.contains(.timer) { agentc_lwip_tick() }
        maintain()
        resumeWaiters(retry: inputProgress || events.contains(.timer))
        try flush()
        // next() can complete synchronously when the mailbox is already full.
        // Explicitly yield so sustained packet input cannot monopolize the actor.
        await Task.yield()
      }
    }

    private func process(_ bytes: [UInt8]) {
      // Intercept stateless DHCPv4 requests (0.0.0.0 -> 255.255.255.255 or gatewayIP,
      // UDP 68 -> 67) before Packet.inbound drops non-routable/broadcast frames.
      if bytes.count >= 282,
        Array(bytes[6..<12]) == identity.guestMAC,
        let dhcp = Packet.parseDHCPv4Request(bytes),
        dhcp.clientMAC == identity.guestMAC
      {
        if let reply = Packet.buildDHCPv4Response(request: dhcp, identity: identity) {
          output.append(reply)
          wakeups?.signal()
        }
        return
      }
      let allowedMCPPort = hostMCPPort != nil ? (guestMCPPort ?? hostMCPPort) : nil
      let allowedOTelPort: UInt16? = hostOTelPort != nil ? 4318 : nil
      let forwardPortRange: ClosedRange<UInt16>? =
        (hostForwardPort != nil && guestInboundPort != nil)
        ? Self.inboundPortBase...(Self.inboundPortBase + UInt16(Self.inboundSlotCount - 1))
        : nil
      guard
        let packet = Packet.inbound(
          bytes,
          allowedGatewayTCPPort: allowedMCPPort,
          extraGatewayTCPPort: allowedOTelPort,
          hostForwardPortRange: forwardPortRange,
          identity: identity)
      else {
        return
      }
      switch packet {
      case .arp(let frame):
        LWIPOutput.input(frame)
      case .hostForwardReply(let frame):
        LWIPOutput.input(frame)
      case .tcp(let frame, let tuple, let syn):
        var slot = tuples[tuple]
        if slot == nil && syn {
          guard let available = (UInt32(0)..<128).first(where: { flows[$0] == nil }),
            agentc_lwip_listen(available, localPort(available)) != 0
          else { return }
          serial &+= 1
          let now = clock.now
          flows[available] = Flow(tuple: tuple, generation: serial, created: now, activity: now)
          tuples[tuple] = available
          slot = available
        }
        guard let slot, flows[slot]?.retired == nil else { return }
        // Keep mappings through TIME_WAIT; never reopen the same translated
        // port while lwIP or the bounded output queue can still reference it.
        flows[slot]?.activity = clock.now
        LWIPOutput.input(
          Packet.translatedInbound(frame, localPort: localPort(slot), identity: identity))
      case .dns(let query):
        if let cachedAnswer = dnsCache.lookup(query, now: clock.now),
          let frame = query.response(cachedAnswer, identity: identity)
        {
          output.append(frame)
          wakeups?.signal()
          if let qname = TelemetryStore.parseDNSQuestionName(query.message) {
            let ips = TelemetryStore.parseDNSAnswerIPv4s(cachedAnswer)
            for ip in ips {
              ipToDomain[ip] = qname
            }
            emitDNSLiveFlow(
              id: "dns-hit-\(proxy.sessionId ?? "s")-\(serial &+ 1)",
              qname: qname,
              phase: .done,
              cacheHit: true,
              durationMs: 0,
              detail: ips.isEmpty ? "Cache Hit" : "Cache Hit · \(ips.joined(separator: ", "))",
              errorMessage: nil
            )
            serial &+= 1
          }
          return
        }
        guard dns.count < 64 else { return }
        serial &+= 1
        let id = serial
        let task = Task { await self.resolve(query, id: id) }
        dns[id] = DNSJob(created: clock.now, task: task)
      case .udp(let datagram):
        enqueue(datagram)
      }
    }

    private func localPort(_ slot: UInt32) -> UInt16 { UInt16(20000 + slot) }

    private func flush() throws {
      for _ in 0..<256 {
        guard let frame = output.next else {
          wakeups?.outputDrained()
          return
        }
        var translated = frame
        if frame.count >= 54 && Packet.u16(frame, 12) == 0x0800 && frame[23] == 6 {
          let port = Packet.u16(frame, 34)
          let inboundPortEnd = Self.inboundPortBase + UInt16(Self.inboundSlotCount)
          if port >= Self.inboundPortBase && port < inboundPortEnd {
            translated = frame
          } else {
            guard port >= 20000, port < 20128,
              let flow = flows[UInt32(port - 20000)],
              let packet = Packet.translatedOutbound(frame, tuple: flow.tuple, identity: identity)
            else {
              output.removeFirst()
              continue
            }
            translated = packet
          }
        }
        let sent = translated.withUnsafeBytes {
          Darwin.send(packetFD, $0.baseAddress, $0.count, 0)
        }
        if sent < 0 {
          // Darwin's connected AF_UNIX datagram socket can report ENOBUFS
          // rather than EAGAIN when the peer's receive queue is full.
          if errno == EAGAIN || errno == EWOULDBLOCK || errno == ENOBUFS || errno == EINTR {
            wakeups?.outputBlocked()
            return
          }
          throw PacketEngineError.system(errno)
        }
        guard sent == translated.count else { throw PacketEngineError.system(EIO) }
        output.removeFirst()
      }
      if output.next != nil {
        wakeups?.signal()
      } else {
        wakeups?.outputDrained()
      }
    }

    private func maintain() {
      let now = clock.now
      for slot in Array(flows.keys) {
        guard let flow = flows[slot] else { continue }
        let state = agentc_lwip_state(slot)
        if flow.retired != nil {
          // The PCB destructor already includes lwIP's TIME_WAIT lifetime.
          // Waiting a second 2MSL here would needlessly exhaust the slot pool.
          // Drain old queued packets before reusing a translated source port.
          if state == 0 && !output.containsTCP(sourcePort: localPort(slot)) {
            tuples.removeValue(forKey: flow.tuple)
            flows.removeValue(forKey: slot)
          }
          continue
        }
        if state == 0
          || (!flow.connected && flow.created.duration(to: now) > .seconds(20))
          || flow.activity.duration(to: now) > .seconds(3600)
        {
          retire(slot)
        } else if state == 2 && !flow.started {
          flows[slot]?.started = true
          let task = Task { await self.connect(slot: slot, generation: flow.generation) }
          flows[slot]?.tasks.append(task)
        }
      }
      for (id, job) in dns where job.created.duration(to: now) > .seconds(15) {
        job.task.cancel()
        if let connection = job.connection { Task { await connection.close() } }
        dns.removeValue(forKey: id)
      }
      for (tuple, flow) in udpFlows {
        if (flow.association == nil && flow.created.duration(to: now) > .seconds(20))
          || flow.activity.duration(to: now) > .seconds(60)
        {
          retireUDP(tuple)
        }
      }
      maintainInboundForwards(now: now)
    }

    private func active(_ slot: UInt32, _ generation: UInt64) -> Bool {
      let state = agentc_lwip_state(slot)
      return !stopped && flows[slot]?.generation == generation
        && flows[slot]?.retired == nil && (state == 2 || state == 4)
    }

    private func wait(
      _ slot: UInt32, _ generation: UInt64, for reason: WaitReason, since observed: UInt64
    ) async {
      guard active(slot, generation), !Task.isCancelled else { return }
      switch reason {
      case .upload:
        if agentc_lwip_readable(slot) > 0 || agentc_lwip_eof(slot) != 0 { return }
      case .capacity:
        if agentc_lwip_send_capacity(slot) >= 16384 { return }
      case .retry:
        if progress != observed { return }
      }
      // Condition check and registration both execute on this actor without an
      // intervening suspension. Retirement resumes both waiters before reuse.
      await withCheckedContinuation { continuation in
        let waiter = Waiter(reason: reason, continuation: continuation)
        if reason == .upload {
          precondition(flows[slot]?.uploadWaiter == nil)
          flows[slot]?.uploadWaiter = waiter
        } else {
          precondition(flows[slot]?.downloadWaiter == nil)
          flows[slot]?.downloadWaiter = waiter
        }
      }
    }

    private func resumeWaiters(retry: Bool) {
      if retry { progress &+= 1 }
      for slot in flows.keys {
        if let waiter = flows[slot]?.uploadWaiter,
          agentc_lwip_readable(slot) > 0 || agentc_lwip_eof(slot) != 0
        {
          flows[slot]?.uploadWaiter = nil
          waiter.continuation.resume()
        }
        if let waiter = flows[slot]?.downloadWaiter,
          (waiter.reason == .capacity && agentc_lwip_send_capacity(slot) >= 16384)
            || (waiter.reason == .retry && retry)
        {
          flows[slot]?.downloadWaiter = nil
          waiter.continuation.resume()
        }
      }
      for slot in inboundFlows.keys {
        if let waiter = inboundFlows[slot]?.uploadWaiter,
          agentc_lwip_readable(slot) > 0 || agentc_lwip_eof(slot) != 0
        {
          inboundFlows[slot]?.uploadWaiter = nil
          waiter.continuation.resume()
        }
        if let waiter = inboundFlows[slot]?.downloadWaiter,
          (waiter.reason == .capacity && agentc_lwip_send_capacity(slot) >= 16384)
            || (waiter.reason == .retry && retry)
        {
          inboundFlows[slot]?.downloadWaiter = nil
          waiter.continuation.resume()
        }
      }
    }

    private func connect(slot: UInt32, generation: UInt64) async {
      guard let flow = flows[slot], active(slot, generation) else { return }
      let isHostMCP =
        flow.tuple.destination == identity.gatewayIP
        && hostMCPPort != nil
        && flow.tuple.destinationPort == (guestMCPPort ?? hostMCPPort)
      let isHostOTel =
        flow.tuple.destination == identity.gatewayIP
        && hostOTelPort != nil
        && flow.tuple.destinationPort == 4318
      let isGatewayDNS =
        flow.tuple.destination == identity.gatewayIP && flow.tuple.destinationPort == 53
      let targetHost = flow.tuple.address
      let targetPort = Int(flow.tuple.destinationPort)
      do {
        let connection: SOCKS5Connection
        if isHostMCP, let hostMCPPort {
          connection = try await SOCKS5Connection.connectHostMCP(port: hostMCPPort)
        } else if isHostOTel, let hostOTelPort {
          connection = try await SOCKS5Connection.connectHostMCP(port: hostOTelPort)
        } else {
          // The gateway is a DNS service, not a literal upstream host. TCP
          // fallback after a truncated UDP answer uses the same fixed resolver.
          connection = try await SOCKS5Connection.connect(
            proxy: proxy, destination: isGatewayDNS ? proxy.dns.host : flow.tuple.address,
            port: isGatewayDNS ? proxy.dns.port : flow.tuple.destinationPort)
        }
        flows[slot]?.isHostMCP = isHostMCP || isHostOTel
        flows[slot]?.isGatewayDNS = isGatewayDNS
        if isHostMCP {
          TelemetryStore.shared.recordEvent(
            TelemetryEvent(
              sessionId: proxy.sessionId,
              workspacePath: proxy.workspacePath,
              kind: .mcp,
              title: "mcp.internal:\(targetPort)",
              detail: "Host MCP Bridge",
              host: "mcp.internal",
              port: targetPort,
              method: "TCP",
              ok: true
            )
          )
        }
        guard active(slot, generation), !Task.isCancelled else {
          await connection.close()
          return
        }
        flows[slot]?.connected = true
        flows[slot]?.connection = connection
        if !isHostMCP && !isHostOTel && !isGatewayDNS {
          emitNetworkLiveFlow(slot: slot, phase: .forwarding)
        }
        let up = Task { await self.upload(slot, generation, connection) }
        let down = Task { await self.download(slot, generation, connection) }
        flows[slot]?.tasks.append(contentsOf: [up, down])
      } catch {
        if isHostMCP {
          TelemetryStore.shared.recordEvent(
            TelemetryEvent(
              sessionId: proxy.sessionId,
              workspacePath: proxy.workspacePath,
              kind: .mcp,
              title: "mcp.internal:\(targetPort)",
              detail: "Host MCP Bridge",
              host: "mcp.internal",
              port: targetPort,
              method: "TCP",
              ok: false,
              errorMessage: "\(error)"
            )
          )
        } else if !isGatewayDNS {
          let resolvedHost = ipToDomain[targetHost] ?? targetHost
          let route = proxy.routeLabel ?? "\(proxy.host):\(proxy.port)"
          emitNetworkLiveFlow(slot: slot, phase: .failed, errorMessage: "\(error)")
          TelemetryStore.shared.recordEvent(
            TelemetryEvent(
              sessionId: proxy.sessionId,
              workspacePath: proxy.workspacePath,
              kind: .network,
              title: "\(resolvedHost):\(targetPort)",
              detail: route,
              host: resolvedHost,
              port: targetPort,
              method: "TCP",
              ok: false,
              errorMessage: "\(error)"
            )
          )
        }
        if active(slot, generation) { retire(slot) }
      }
    }

    private func upload(_ slot: UInt32, _ generation: UInt64, _ connection: SOCKS5Connection) async
    {
      do {
        while active(slot, generation) && !Task.isCancelled {
          let data = LWIPOutput.read(slot: slot)
          if !data.isEmpty {
            if flows[slot]?.bytesUp == 0, let sni = Self.extractTLSSNI(from: data) {
              flows[slot]?.sniHost = sni
              if let dst = flows[slot]?.tuple.address {
                ipToDomain[dst] = sni
              }
              if flows[slot]?.isHostMCP == false && flows[slot]?.isGatewayDNS == false {
                emitNetworkLiveFlow(slot: slot, phase: .forwarding)
              }
            }
            try await connection.send(data)
            guard active(slot, generation) else { return }
            flows[slot]?.bytesUp += data.count
            agentc_lwip_consume(slot, data.count)
            let now = clock.now
            flows[slot]?.activity = now
            emitThrottledNetworkProgress(slot: slot, now: now)
            // tcp_recved may generate a window update; freeing receive pbufs
            // also permits a previously ERR_MEM-blocked writer to retry.
            resumeWaiters(retry: true)
            wakeups?.signal()
          } else if agentc_lwip_eof(slot) != 0 {
            try await connection.finishSending()
            guard active(slot, generation) else { return }
            flows[slot]?.upstreamFinished = true
            finishIfComplete(slot)
            return
          } else {
            await wait(slot, generation, for: .upload, since: progress)
          }
        }
      } catch {
        if active(slot, generation) { retire(slot) }
      }
    }

    private func download(_ slot: UInt32, _ generation: UInt64, _ connection: SOCKS5Connection)
      async
    {
      do {
        while active(slot, generation) && !Task.isCancelled {
          // Never pull another proxy chunk until lwIP has acknowledged-window
          // space. At most one 16 KiB chunk is held outside its bounded sndbuf.
          guard agentc_lwip_send_capacity(slot) >= 16384 else {
            await wait(slot, generation, for: .capacity, since: progress)
            continue
          }
          guard let data = try await connection.receive(maximum: 16384) else {
            while active(slot, generation) && agentc_lwip_finish(slot) == 0 {
              await wait(slot, generation, for: .retry, since: progress)
            }
            guard active(slot, generation) else { return }
            wakeups?.signal()
            flows[slot]?.downstreamFinished = true
            finishIfComplete(slot)
            return
          }
          guard !data.isEmpty, data.count <= 16384 else { throw PacketEngineError.stopped }
          while active(slot, generation) && !LWIPOutput.write(slot: slot, data: data) {
            await wait(slot, generation, for: .retry, since: progress)
          }
          guard active(slot, generation) else { return }
          let now = clock.now
          let isFirstDown = flows[slot]?.firstDownAt == nil
          if isFirstDown {
            flows[slot]?.firstDownAt = now
          }
          flows[slot]?.bytesDown += data.count
          flows[slot]?.activity = now
          if isFirstDown {
            if flows[slot]?.isHostMCP == false && flows[slot]?.isGatewayDNS == false {
              flows[slot]?.lastLiveEmitAt = now
              emitNetworkLiveFlow(slot: slot, phase: .responding)
            }
          } else {
            emitThrottledNetworkProgress(slot: slot, now: now)
          }
          wakeups?.signal()
        }
      } catch {
        if active(slot, generation) { retire(slot) }
      }
    }

    private func emitFlowTelemetryIfNeeded(_ slot: UInt32) {
      guard let flow = flows[slot],
        flow.connected,
        !flow.telemetryEmitted,
        !flow.isHostMCP,
        !flow.isGatewayDNS
      else { return }
      flows[slot]?.telemetryEmitted = true
      emitNetworkLiveFlow(slot: slot, phase: .done)
      let targetHost = flow.tuple.address
      let targetPort = Int(flow.tuple.destinationPort)
      let resolvedHost = flow.sniHost ?? ipToDomain[targetHost] ?? targetHost
      let route = proxy.routeLabel ?? "\(proxy.host):\(proxy.port)"
      let totalBytes = flow.bytesUp + flow.bytesDown
      let elapsed = flow.created.duration(to: clock.now)
      let durationMs = Int(elapsed.components.seconds * 1000 + elapsed.components.attoseconds / 1_000_000_000_000_000)
      let baseDetail =
        totalBytes > 0
        ? "\(route) · ↑\(Self.formatCompactBytes(flow.bytesUp)) ↓\(Self.formatCompactBytes(flow.bytesDown))"
        : route
      let isTelemetry = Self.isTelemetryHost(resolvedHost)
      let detail = isTelemetry ? "[TELEMETRY] · \(baseDetail)" : baseDetail
      TelemetryStore.shared.recordEvent(
        TelemetryEvent(
          sessionId: proxy.sessionId,
          workspacePath: proxy.workspacePath,
          kind: .network,
          title: "\(resolvedHost):\(targetPort)",
          detail: detail,
          host: resolvedHost,
          port: targetPort,
          method: isTelemetry ? "TELEMETRY" : (flow.sniHost != nil ? "TLS" : "TCP"),
          durationMs: max(0, durationMs),
          bytes: totalBytes > 0 ? totalBytes : nil,
          ok: true
        )
      )
    }

    private func finishIfComplete(_ slot: UInt32) {
      guard let flow = flows[slot], flow.upstreamFinished, flow.downstreamFinished else { return }
      emitFlowTelemetryIfNeeded(slot)
      agentc_lwip_release(slot)
      wakeups?.signal()
      if let connection = flow.connection { Task { await connection.close() } }
      flows[slot]?.connection = nil
      // The ext-arg destruction callback, not close(), decides when lwIP no
      // longer owns this PCB. maintain() observes that callback through state().
    }

    private func retire(_ slot: UInt32) {
      guard let flow = flows[slot], flow.retired == nil else { return }
      emitFlowTelemetryIfNeeded(slot)
      for task in flow.tasks { task.cancel() }
      if let connection = flow.connection { Task { await connection.close() } }
      agentc_lwip_abort(slot)
      flow.uploadWaiter?.continuation.resume()
      flow.downloadWaiter?.continuation.resume()
      flows[slot]?.connection = nil
      flows[slot]?.tasks = []
      flows[slot]?.uploadWaiter = nil
      flows[slot]?.downloadWaiter = nil
      flows[slot]?.retired = clock.now
      wakeups?.signal()
    }

    private func enqueue(_ datagram: Packet.Datagram) {
      let tuple = datagram.tuple
      if udpFlows[tuple] == nil {
        guard udpUnavailableUntil.map({ clock.now >= $0 }) ?? true else { return }
        guard udpFlows.count < 128 else { return }
        serial &+= 1
        let generation = serial
        let now = clock.now
        udpFlows[tuple] = UDPFlow(
          generation: generation, created: now, activity: now,
          pending: [Data(datagram.payload)])
        udpFlows[tuple]?.connecting = Task { await self.connectUDP(tuple, generation) }
      } else if udpFlows[tuple]!.pending.count < 8 {
        udpFlows[tuple]?.pending.append(Data(datagram.payload))
        udpFlows[tuple]?.activity = clock.now
        startUDPSender(tuple)
      }
    }

    private func activeUDP(_ tuple: Packet.Tuple, _ generation: UInt64) -> Bool {
      !stopped && udpFlows[tuple]?.generation == generation
    }

    private func connectUDP(_ tuple: Packet.Tuple, _ generation: UInt64) async {
      let targetHost = tuple.address
      let targetPort = Int(tuple.destinationPort)
      let resolvedHost = ipToDomain[targetHost] ?? targetHost
      let route = proxy.routeLabel ?? "\(proxy.host):\(proxy.port)"
      do {
        let association = try await SOCKS5UDPAssociation.associate(
          proxy: proxy, destination: tuple.address, port: tuple.destinationPort)
        guard activeUDP(tuple, generation), !Task.isCancelled else {
          await association.close()
          return
        }
        TelemetryStore.shared.recordEvent(
          TelemetryEvent(
            sessionId: proxy.sessionId,
            workspacePath: proxy.workspacePath,
            kind: .network,
            title: "\(resolvedHost):\(targetPort) (UDP)",
            detail: route,
            host: resolvedHost,
            port: targetPort,
            method: "UDP",
            ok: true
          )
        )
        udpFlows[tuple]?.association = association
        udpFlows[tuple]?.connecting = nil
        udpFlows[tuple]?.receiving = Task {
          await self.receiveUDP(tuple, generation, association)
        }
        startUDPSender(tuple)
      } catch {
        guard activeUDP(tuple, generation) else { return }
        TelemetryStore.shared.recordEvent(
          TelemetryEvent(
            sessionId: proxy.sessionId,
            workspacePath: proxy.workspacePath,
            kind: .network,
            title: "\(resolvedHost):\(targetPort) (UDP)",
            detail: route,
            host: resolvedHost,
            port: targetPort,
            method: "UDP",
            ok: false,
            errorMessage: "\(error)"
          )
        )
        // TCP-only proxies commonly reject command3 with REP7. Avoid a new
        // authenticated TCP handshake for every guest datagram in that case.
        if let error = error as? SOCKS5Connection.TransportError,
          case .associateRejected(7) = error
        {
          udpUnavailableUntil = clock.now.advanced(by: .seconds(30))
        }
        retireUDP(tuple)
      }
    }

    private func startUDPSender(_ tuple: Packet.Tuple) {
      guard let flow = udpFlows[tuple], flow.sending == nil,
        !flow.pending.isEmpty, let association = flow.association
      else { return }
      udpFlows[tuple]?.sending = Task {
        await self.sendUDP(tuple, flow.generation, association)
      }
    }

    private func sendUDP(
      _ tuple: Packet.Tuple, _ generation: UInt64, _ association: SOCKS5UDPAssociation
    ) async {
      do {
        while activeUDP(tuple, generation) && !Task.isCancelled {
          guard !udpFlows[tuple]!.pending.isEmpty else {
            udpFlows[tuple]?.sending = nil
            return
          }
          let data = udpFlows[tuple]!.pending.removeFirst()
          try await association.send(data)
          guard activeUDP(tuple, generation) else { return }
          udpFlows[tuple]?.activity = clock.now
        }
      } catch {
        if activeUDP(tuple, generation) { retireUDP(tuple) }
      }
    }

    private func receiveUDP(
      _ tuple: Packet.Tuple, _ generation: UInt64, _ association: SOCKS5UDPAssociation
    ) async {
      do {
        while activeUDP(tuple, generation) && !Task.isCancelled {
          guard let data = try await association.receive() else {
            if activeUDP(tuple, generation) { retireUDP(tuple) }
            return
          }
          guard activeUDP(tuple, generation) else { return }
          let datagram = Packet.Datagram(tuple: tuple, payload: [])
          if let frame = datagram.response(Array(data), identity: identity) {
            output.append(frame)
            wakeups?.signal()
            udpFlows[tuple]?.activity = clock.now
          }
        }
      } catch {
        if activeUDP(tuple, generation) { retireUDP(tuple) }
      }
    }

    private func retireUDP(_ tuple: Packet.Tuple) {
      guard let flow = udpFlows.removeValue(forKey: tuple) else { return }
      flow.connecting?.cancel()
      flow.sending?.cancel()
      flow.receiving?.cancel()
      if let association = flow.association { Task { await association.close() } }
    }

    private func resolve(_ query: Packet.DNSQuery, id: UInt64) async {
      let started = clock.now
      let qname = TelemetryStore.parseDNSQuestionName(query.message)
      let flowID = "dns-\(proxy.sessionId ?? "s")-\(id)"
      if let qname {
        emitDNSLiveFlow(
          id: flowID,
          qname: qname,
          phase: .forwarding,
          cacheHit: false,
          durationMs: nil,
          detail: nil,
          errorMessage: nil
        )
      }
      var connection: SOCKS5Connection?
      do {
        let socket = try await SOCKS5Connection.connect(
          proxy: proxy, destination: proxy.dns.host, port: proxy.dns.port)
        connection = socket
        guard !stopped, dns[id] != nil, !Task.isCancelled else {
          await socket.close()
          return
        }
        dns[id]?.connection = socket
        var framed = [UInt8](repeating: 0, count: 2)
        Packet.put16(UInt16(query.message.count), &framed, 0)
        framed += query.message
        try await socket.send(Data(framed))
        let prefix = try await Self.readExactly(2, from: socket)
        let count = Int(Packet.u16(prefix, 0))
        guard count >= 12 else { throw PacketEngineError.invalidDNS }
        let answer = try await Self.readExactly(count, from: socket)
        let now = clock.now
        let elapsed = started.duration(to: now)
        let durationMs = max(
          0, Int(elapsed.components.seconds * 1000 + elapsed.components.attoseconds / 1_000_000_000_000_000))
        if !stopped, dns[id] != nil, !Task.isCancelled,
          let frame = query.response(answer, identity: identity)
        {
          dnsCache.store(query: query, answer: answer, now: now)
          output.append(frame)
          wakeups?.signal()
          if let qname {
            let ips = TelemetryStore.parseDNSAnswerIPv4s(answer)
            for ip in ips {
              ipToDomain[ip] = qname
            }
            emitDNSLiveFlow(
              id: flowID,
              qname: qname,
              phase: .done,
              cacheHit: false,
              durationMs: durationMs,
              detail: ips.isEmpty ? "NOERROR" : ips.joined(separator: ", "),
              errorMessage: nil
            )
            let route = proxy.routeLabel ?? "\(proxy.host):\(proxy.port)"
            TelemetryStore.shared.recordEvent(
              TelemetryEvent(
                sessionId: proxy.sessionId,
                workspacePath: proxy.workspacePath,
                kind: .dns,
                title: qname,
                detail: route,
                host: qname,
                port: 53,
                durationMs: durationMs,
                ok: true
              )
            )
          }
        }
      } catch {
        let elapsed = started.duration(to: clock.now)
        let durationMs = max(
          0, Int(elapsed.components.seconds * 1000 + elapsed.components.attoseconds / 1_000_000_000_000_000))
        if let qname {
          emitDNSLiveFlow(
            id: flowID,
            qname: qname,
            phase: .failed,
            cacheHit: false,
            durationMs: durationMs,
            detail: nil,
            errorMessage: "\(error)"
          )
          let route = proxy.routeLabel ?? "\(proxy.host):\(proxy.port)"
          TelemetryStore.shared.recordEvent(
            TelemetryEvent(
              sessionId: proxy.sessionId,
              workspacePath: proxy.workspacePath,
              kind: .dns,
              title: qname,
              detail: route,
              host: qname,
              port: 53,
              durationMs: durationMs,
              ok: false,
              errorMessage: "\(error)"
            )
          )
        }
        // Fail closed. The guest retries/times out; never consult a host resolver.
      }
      if let connection { await connection.close() }
      dns.removeValue(forKey: id)
    }

    private func routeHops(targetID: String, targetLabel: String) -> [LiveFlowHop] {
      let route = proxy.routeLabel ?? "\(proxy.host):\(proxy.port)"
      var hops: [LiveFlowHop] = []
      if route.contains(" → ") {
        let parts = route.components(separatedBy: " → ")
        if let first = parts.first, !first.isEmpty {
          hops.append(.init(id: "transit:\(first)", label: first, role: "transit"))
        }
        if parts.count > 1, !parts[1].isEmpty {
          hops.append(.init(id: "landing:\(parts[1])", label: parts[1], role: "landing"))
        }
      } else if !route.isEmpty {
        hops.append(.init(id: "transit:\(route)", label: route, role: "transit"))
      }
      hops.append(.init(id: targetID, label: targetLabel, role: "target"))
      return hops
    }

    private func emitThrottledNetworkProgress(slot: UInt32, now: ContinuousClock.Instant) {
      guard let flow = flows[slot],
        flow.connected,
        !flow.isHostMCP,
        !flow.isGatewayDNS
      else { return }
      if let last = flow.lastLiveEmitAt, last.duration(to: now) < .milliseconds(500) {
        return
      }
      flows[slot]?.lastLiveEmitAt = now
      emitNetworkLiveFlow(slot: slot, phase: flow.firstDownAt != nil ? .responding : .forwarding)
    }

    private func emitNetworkLiveFlow(
      slot: UInt32,
      phase: LiveFlowPhase,
      errorMessage: String? = nil
    ) {
      guard let flow = flows[slot] else { return }
      let targetHost = flow.tuple.address
      let targetPort = Int(flow.tuple.destinationPort)
      let resolvedHost = flow.sniHost ?? ipToDomain[targetHost] ?? targetHost
      let route = proxy.routeLabel ?? "\(proxy.host):\(proxy.port)"
      let now = clock.now
      let elapsed = flow.created.duration(to: now)
      let durationMs = max(
        0, Int(elapsed.components.seconds * 1000 + elapsed.components.attoseconds / 1_000_000_000_000_000))
      let ttftMs: Int? = flow.firstDownAt.map { first in
        let d = flow.created.duration(to: first)
        return max(0, Int(d.components.seconds * 1000 + d.components.attoseconds / 1_000_000_000_000_000))
      }
      let wsName = proxy.workspacePath.map { URL(fileURLWithPath: $0).lastPathComponent }
      let title = "\(resolvedHost):\(targetPort)"
      let targetKey = "net:\(resolvedHost)"
      let proto = flow.sniHost != nil ? "TLS" : "TCP"
      LiveFlowClient.shared.emit(
        LiveFlowEvent(
          id: "net-\(proxy.sessionId ?? "s")-\(slot)-\(flow.generation)",
          sessionId: proxy.sessionId,
          workspacePath: proxy.workspacePath,
          workspaceName: wsName,
          channel: .network,
          phase: phase,
          title: title,
          subtitle: "\(proto) · \(route)",
          targetKey: targetKey,
          targetLabel: resolvedHost,
          hops: routeHops(targetID: targetKey, targetLabel: title),
          bytesUp: Int64(flow.bytesUp),
          bytesDown: Int64(flow.bytesDown),
          ttftMs: ttftMs,
          durationMs: phase.isTerminal ? durationMs : nil,
          errorMessage: errorMessage,
          detail: route
        )
      )
    }

    private func emitDNSLiveFlow(
      id: String,
      qname: String,
      phase: LiveFlowPhase,
      cacheHit: Bool,
      durationMs: Int?,
      detail: String?,
      errorMessage: String?
    ) {
      let wsName = proxy.workspacePath.map { URL(fileURLWithPath: $0).lastPathComponent }
      let route = proxy.routeLabel ?? "\(proxy.host):\(proxy.port)"
      let isDoH = proxy.dns.host == "127.0.0.1"
      let targetKey = cacheHit ? "dns:cache" : (isDoH ? "dns:doh" : "dns:upstream")
      let targetLabel = cacheHit ? "DNS Cache" : (isDoH ? "DoH 443" : "\(proxy.dns.host):\(proxy.dns.port)")
      let hops: [LiveFlowHop] =
        cacheHit
        ? [.init(id: "dns:cache", label: "DNS Cache", role: "cache")]
        : routeHops(targetID: targetKey, targetLabel: targetLabel)
      LiveFlowClient.shared.emit(
        LiveFlowEvent(
          id: id,
          sessionId: proxy.sessionId,
          workspacePath: proxy.workspacePath,
          workspaceName: wsName,
          channel: .dns,
          phase: phase,
          title: qname,
          subtitle: cacheHit ? "In-Memory Cache" : "\(targetLabel) · \(route)",
          targetKey: targetKey,
          targetLabel: targetLabel,
          hops: hops,
          ttftMs: durationMs,
          durationMs: phase.isTerminal ? durationMs : nil,
          cacheHit: cacheHit,
          errorMessage: errorMessage,
          detail: detail ?? route
        )
      )
    }

    private nonisolated static func readExactly(_ count: Int, from socket: SOCKS5Connection)
      async throws -> [UInt8]
    {
      var bytes: [UInt8] = []
      bytes.reserveCapacity(count)
      while bytes.count < count {
        try Task.checkCancellation()
        guard let chunk = try await socket.receive(maximum: count - bytes.count),
          !chunk.isEmpty, chunk.count <= count - bytes.count
        else { throw PacketEngineError.invalidDNS }
        bytes.append(contentsOf: chunk)
      }
      return bytes
    }

    private nonisolated static func isTelemetryHost(_ host: String) -> Bool {
      let h = host.lowercased()
      let markers = [
        "datadoghq.com", "statsig.com", "statsigapi.net", "sentry.io",
        "growthbook.io", "segment.io", "segment.com", "amplitude.com",
        "mixpanel.com", "posthog.com", "telemetry.", "analytics.", "metrics.",
      ]
      return markers.contains { h.contains($0) }
    }

    private nonisolated static func formatCompactBytes(_ bytes: Int) -> String {
      if bytes >= 1_048_576 {
        return String(format: "%.1fMB", Double(bytes) / 1_048_576.0)
      }
      if bytes >= 1024 {
        return String(format: "%.1fKB", Double(bytes) / 1024.0)
      }
      return "\(bytes)B"
    }

    /// Parses the Server Name Indication (SNI) hostname from a TLS ClientHello record.
    private nonisolated static func extractTLSSNI(from data: Data) -> String? {
      let b = [UInt8](data)
      guard b.count >= 43, b[0] == 0x16, b[5] == 0x01 else { return nil }
      var offset = 43
      // Session ID
      guard offset < b.count else { return nil }
      let sessionIdLen = Int(b[offset])
      offset += 1 + sessionIdLen
      // Cipher suites
      guard offset + 2 <= b.count else { return nil }
      let cipherSuitesLen = Int(b[offset]) << 8 | Int(b[offset + 1])
      offset += 2 + cipherSuitesLen
      // Compression methods
      guard offset < b.count else { return nil }
      let compressionLen = Int(b[offset])
      offset += 1 + compressionLen
      // Extensions
      guard offset + 2 <= b.count else { return nil }
      let extTotalLen = Int(b[offset]) << 8 | Int(b[offset + 1])
      offset += 2
      let extEnd = min(b.count, offset + extTotalLen)
      while offset + 4 <= extEnd {
        let extType = Int(b[offset]) << 8 | Int(b[offset + 1])
        let extLen = Int(b[offset + 2]) << 8 | Int(b[offset + 3])
        offset += 4
        guard offset + extLen <= extEnd else { break }
        if extType == 0x0000, extLen >= 5 {
          let nameType = b[offset + 2]
          let nameLen = Int(b[offset + 3]) << 8 | Int(b[offset + 4])
          if nameType == 0x00, offset + 5 + nameLen <= extEnd, nameLen > 0, nameLen <= 253 {
            let name = String(decoding: b[(offset + 5)..<(offset + 5 + nameLen)], as: UTF8.self)
            if !name.isEmpty, name.allSatisfy({ $0.isASCII && !$0.isWhitespace }) {
              return name
            }
          }
          break
        }
        offset += extLen
      }
      return nil
    }

    private func shutdown() async {
      stopped = true
      stopHostForwardListener()
      for slot in Array(inboundFlows.keys) { retireInbound(slot) }
      for slot in Array(flows.keys) { retire(slot) }
      for tuple in Array(udpFlows.keys) { retireUDP(tuple) }
      for job in dns.values {
        job.task.cancel()
        if let connection = job.connection { Task { await connection.close() } }
      }
      dns.removeAll()
      // In particular, do not return to run's flag-restoring defers (or to the
      // descriptor owner) until Dispatch's cancellation handlers have completed.
      await wakeups?.stopAndWait()
    }

    // MARK: - Host-to-Guest Loopback Port Forwarding

    private func inboundLocalPort(_ slot: UInt32) -> UInt16 {
      Self.inboundPortBase + UInt16(slot - Self.inboundSlotBase)
    }

    private func startHostForwardListener(port: UInt16) throws {
      let fd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
      guard fd >= 0 else { throw PacketEngineError.system(errno) }
      var one: Int32 = 1
      _ = setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &one, socklen_t(MemoryLayout<Int32>.size))
      _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
      var addr = sockaddr_in()
      addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
      addr.sin_family = sa_family_t(AF_INET)
      addr.sin_port = port.bigEndian
      addr.sin_addr = in_addr(s_addr: UInt32(0x7f00_0001).bigEndian)
      let bound = withUnsafePointer(to: &addr) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
          Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
        }
      }
      guard bound == 0, Darwin.listen(fd, 32) == 0,
        fcntl(fd, F_SETFD, FD_CLOEXEC) == 0,
        fcntl(fd, F_SETFL, O_NONBLOCK) == 0
      else {
        let code = errno
        _ = Darwin.close(fd)
        throw PacketEngineError.system(code)
      }
      forwardListenerFD = fd
      let queue = DispatchQueue(label: "agentc.socks-network.forward-accept")
      let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
      source.setEventHandler { [weak self] in
        while true {
          let clientFD = Darwin.accept(fd, nil, nil)
          if clientFD < 0 {
            if errno == EINTR { continue }
            break
          }
          var noSig: Int32 = 1
          _ = setsockopt(
            clientFD, SOL_SOCKET, SO_NOSIGPIPE, &noSig, socklen_t(MemoryLayout<Int32>.size))
          _ = fcntl(clientFD, F_SETFD, FD_CLOEXEC)
          _ = fcntl(clientFD, F_SETFL, O_NONBLOCK)
          Task { await self?.acceptInbound(fd: clientFD) }
        }
      }
      source.setCancelHandler {
        _ = Darwin.close(fd)
      }
      forwardAcceptSource = source
      source.resume()
    }

    private func stopHostForwardListener() {
      forwardAcceptSource?.cancel()
      forwardAcceptSource = nil
      forwardListenerFD = -1
    }

    private func acceptInbound(fd: Int32) {
      guard !stopped, let guestInboundPort else {
        _ = Darwin.close(fd)
        return
      }
      let slotRange = Self.inboundSlotBase..<(Self.inboundSlotBase + Self.inboundSlotCount)
      guard let slot = slotRange.first(where: { inboundFlows[$0] == nil }),
        agentc_lwip_connect(slot, inboundLocalPort(slot), identity.guestIP, guestInboundPort) != 0
      else {
        _ = Darwin.close(fd)
        return
      }
      serial &+= 1
      let now = clock.now
      inboundFlows[slot] = InboundForwardFlow(
        generation: serial, hostSocket: ManagedSocketFD(fd: fd), created: now, activity: now)
      wakeups?.signal()
    }

    private func activeInbound(_ slot: UInt32, _ generation: UInt64) -> Bool {
      let state = agentc_lwip_state(slot)
      return !stopped && inboundFlows[slot]?.generation == generation
        && inboundFlows[slot]?.retired == nil && (state == 2 || state == 4)
    }

    private func waitInbound(
      _ slot: UInt32, _ generation: UInt64, for reason: WaitReason, since observed: UInt64
    ) async {
      guard activeInbound(slot, generation), !Task.isCancelled else { return }
      switch reason {
      case .upload:
        if agentc_lwip_readable(slot) > 0 || agentc_lwip_eof(slot) != 0 { return }
      case .capacity:
        if agentc_lwip_send_capacity(slot) >= 16384 { return }
      case .retry:
        if progress != observed { return }
      }
      await withCheckedContinuation { continuation in
        let waiter = Waiter(reason: reason, continuation: continuation)
        if reason == .upload {
          inboundFlows[slot]?.uploadWaiter = waiter
        } else {
          inboundFlows[slot]?.downloadWaiter = waiter
        }
      }
    }

    private func maintainInboundForwards(now: ContinuousClock.Instant) {
      for slot in Array(inboundFlows.keys) {
        guard let flow = inboundFlows[slot] else { continue }
        let state = agentc_lwip_state(slot)
        if flow.retired != nil {
          if state == 0 && !output.containsTCP(sourcePort: inboundLocalPort(slot)) {
            inboundFlows.removeValue(forKey: slot)
          }
          continue
        }
        if state == 0
          || (!flow.connected && flow.created.duration(to: now) > .seconds(10))
          || flow.activity.duration(to: now) > .seconds(3600)
        {
          retireInbound(slot)
        } else if state == 2 && !flow.connected {
          inboundFlows[slot]?.connected = true
          let gen = flow.generation
          let hostSocket = flow.hostSocket
          let h2g = Task {
            await self.pumpHostToGuest(slot: slot, generation: gen, hostSocket: hostSocket)
          }
          let g2h = Task {
            await self.pumpGuestToHost(slot: slot, generation: gen, hostSocket: hostSocket)
          }
          inboundFlows[slot]?.tasks = [h2g, g2h]
        }
      }
    }

    private func pumpHostToGuest(
      slot: UInt32, generation: UInt64, hostSocket: ManagedSocketFD
    ) async {
      let ioQueue = DispatchQueue(label: "agentc.socks-network.h2g.\(slot)")
      while activeInbound(slot, generation) && !Task.isCancelled && !hostSocket.isClosed {
        guard agentc_lwip_send_capacity(slot) >= 16384 else {
          await waitInbound(slot, generation, for: .capacity, since: progress)
          continue
        }
        let readResult: HostReadOutcome = await withCheckedContinuation { cont in
          ioQueue.async {
            let outcome: HostReadOutcome? = hostSocket.withFD { fd in
              var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
              let rc = Darwin.poll(&pfd, 1, 100)
              if rc == 0 {
                return .retry
              }
              if rc < 0 {
                return errno == EINTR ? .retry : .failed
              }
              if (pfd.revents & Int16(POLLNVAL)) != 0 {
                return .failed
              }
              var buf = [UInt8](repeating: 0, count: 16384)
              let n = buf.withUnsafeMutableBytes { Darwin.read(fd, $0.baseAddress, $0.count) }
              if n > 0 {
                return .data(Data(buf.prefix(n)))
              } else if n == 0 {
                return .eof
              } else if errno == EAGAIN || errno == EWOULDBLOCK || errno == EINTR {
                if (pfd.revents & Int16(POLLERR | POLLHUP)) != 0 {
                  return .eof
                }
                return .retry
              } else {
                return .failed
              }
            }
            cont.resume(returning: outcome ?? .failed)
          }
        }
        guard activeInbound(slot, generation) else { return }
        switch readResult {
        case .retry:
          continue
        case .eof:
          while activeInbound(slot, generation) && agentc_lwip_finish(slot) == 0 {
            await waitInbound(slot, generation, for: .retry, since: progress)
          }
          inboundFlows[slot]?.hostEOF = true
          finishInboundIfComplete(slot)
          wakeups?.signal()
          return
        case .data(let data):
          while activeInbound(slot, generation) && !LWIPOutput.write(slot: slot, data: data) {
            await waitInbound(slot, generation, for: .retry, since: progress)
          }
          inboundFlows[slot]?.activity = clock.now
          wakeups?.signal()
        case .failed:
          retireInbound(slot)
          return
        }
      }
    }

    private func pumpGuestToHost(
      slot: UInt32, generation: UInt64, hostSocket: ManagedSocketFD
    ) async {
      let ioQueue = DispatchQueue(label: "agentc.socks-network.g2h.\(slot)")
      while activeInbound(slot, generation) && !Task.isCancelled && !hostSocket.isClosed {
        let data = LWIPOutput.read(slot: slot)
        if !data.isEmpty {
          let ok: Bool = await withCheckedContinuation { cont in
            ioQueue.async {
              let sentAll: Bool? = hostSocket.withFD { fd in
                var offset = 0
                let bytes = [UInt8](data)
                while offset < bytes.count {
                  if hostSocket.isClosed { return false }
                  var pfd = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
                  let rc = Darwin.poll(&pfd, 1, 100)
                  if rc == 0 { continue }
                  if rc < 0 {
                    if errno == EINTR { continue }
                    return false
                  }
                  if (pfd.revents & Int16(POLLERR | POLLHUP | POLLNVAL)) != 0 {
                    return false
                  }
                  let n = bytes.withUnsafeBytes {
                    Darwin.send(fd, $0.baseAddress!.advanced(by: offset), bytes.count - offset, 0)
                  }
                  if n > 0 {
                    offset += n
                  } else if n < 0 && (errno == EINTR || errno == EAGAIN || errno == EWOULDBLOCK) {
                    continue
                  } else {
                    return false
                  }
                }
                return true
              }
              cont.resume(returning: sentAll ?? false)
            }
          }
          guard activeInbound(slot, generation) else { return }
          guard ok else {
            retireInbound(slot)
            return
          }
          agentc_lwip_consume(slot, data.count)
          inboundFlows[slot]?.activity = clock.now
          resumeWaiters(retry: true)
          wakeups?.signal()
        } else if agentc_lwip_eof(slot) != 0 {
          hostSocket.shutdownWrite()
          inboundFlows[slot]?.guestEOF = true
          finishInboundIfComplete(slot)
          return
        } else {
          await waitInbound(slot, generation, for: .upload, since: progress)
        }
      }
    }

    private func finishInboundIfComplete(_ slot: UInt32) {
      guard let flow = inboundFlows[slot], flow.hostEOF, flow.guestEOF else { return }
      flow.hostSocket.close()
      agentc_lwip_release(slot)
      inboundFlows[slot]?.retired = clock.now
      wakeups?.signal()
    }

    private func retireInbound(_ slot: UInt32) {
      guard let flow = inboundFlows[slot], flow.retired == nil else { return }
      for task in flow.tasks { task.cancel() }
      flow.hostSocket.close()
      agentc_lwip_abort(slot)
      flow.uploadWaiter?.continuation.resume()
      flow.downloadWaiter?.continuation.resume()
      inboundFlows[slot]?.tasks = []
      inboundFlows[slot]?.uploadWaiter = nil
      inboundFlows[slot]?.downloadWaiter = nil
      inboundFlows[slot]?.retired = clock.now
      wakeups?.signal()
    }
  }
#endif
