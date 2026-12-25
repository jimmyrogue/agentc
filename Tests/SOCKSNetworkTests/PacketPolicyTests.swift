#if os(macOS)
  @testable import SOCKSNetwork
  import Testing

  @Suite("Packet egress policy")
  struct PacketPolicyTests {
    private static func tcpSYN(destination: UInt32, port: UInt16) -> [UInt8] {
      var frame = Packet.gatewayMAC + Packet.guestMAC + [0x08, 0x00]
      frame += [UInt8](repeating: 0, count: 40)
      frame[14] = 0x45
      Packet.put16(40, &frame, 16)
      frame[22] = 64
      frame[23] = 6
      Packet.put32(Packet.guest, &frame, 26)
      Packet.put32(destination, &frame, 30)
      Packet.put16(Packet.checksum(frame[14..<34]), &frame, 24)
      Packet.put16(45000, &frame, 34)
      Packet.put16(port, &frame, 36)
      frame[46] = 0x50
      frame[47] = 0x02
      Packet.put16(65535, &frame, 48)
      Packet.put16(Packet.transportChecksum(frame), &frame, 50)
      return frame
    }

    private static func udpPacket(destination: UInt32, port: UInt16, payload: [UInt8] = [1, 2, 3])
      -> [UInt8]
    {
      var frame = Packet.gatewayMAC + Packet.guestMAC + [0x08, 0x00]
      frame += [UInt8](repeating: 0, count: 28)
      frame[14] = 0x45
      Packet.put16(UInt16(28 + payload.count), &frame, 16)
      frame[22] = 64
      frame[23] = 17
      Packet.put32(Packet.guest, &frame, 26)
      Packet.put32(destination, &frame, 30)
      Packet.put16(Packet.checksum(frame[14..<34]), &frame, 24)
      Packet.put16(45000, &frame, 34)
      Packet.put16(port, &frame, 36)
      Packet.put16(UInt16(8 + payload.count), &frame, 38)
      frame += payload
      let sum = Packet.transportChecksum(frame)
      Packet.put16(sum == 0 ? 0xffff : sum, &frame, 40)
      return frame
    }

    @Test("Blocks private, loopback, link-local, CGNAT, and unauthorized gateway destinations")
    func blocksNonRoutableDestinations() {
      let blocked: [UInt32] = [
        0x0001_0203,  // 0.1.2.3
        0x0a00_0001,  // 10.0.0.1
        Packet.guest,  // 10.87.0.2
        0x6440_0001,  // 100.64.0.1 (CGNAT)
        0x7f00_0001,  // 127.0.0.1
        0xa9fe_a9fe,  // 169.254.169.254
        0xac10_0001,  // 172.16.0.1
        0xc0a8_0101,  // 192.168.1.1
        0xe000_0001,  // 224.0.0.1
      ]
      for ip in blocked {
        #expect(!Packet.isGloballyRoutableIPv4(ip))
        #expect(Packet.inbound(Self.tcpSYN(destination: ip, port: 443)) == nil)
        #expect(Packet.inbound(Self.udpPacket(destination: ip, port: 443)) == nil)
      }
      // Gateway TCP on non-DNS, non-MCP ports must be dropped.
      #expect(Packet.inbound(Self.tcpSYN(destination: Packet.gateway, port: 8080)) == nil)
      #expect(
        Packet.inbound(
          Self.tcpSYN(destination: Packet.gateway, port: 8080), allowedGatewayTCPPort: 3426) == nil)
      // Gateway UDP on non-53 ports must be dropped.
      #expect(Packet.inbound(Self.udpPacket(destination: Packet.gateway, port: 123)) == nil)
    }

    @Test("Allows gateway DNS, configured gateway MCP port, and globally routable IPv4")
    func allowsLegitimateDestinations() {
      #expect(Packet.isGloballyRoutableIPv4(0x0101_0101))  // 1.1.1.1
      #expect(Packet.isGloballyRoutableIPv4(0xcb00_7107))  // 203.0.113.7
      #expect(Packet.inbound(Self.tcpSYN(destination: 0x0101_0101, port: 443)) != nil)
      #expect(Packet.inbound(Self.udpPacket(destination: 0x0101_0101, port: 443)) != nil)
      #expect(Packet.inbound(Self.tcpSYN(destination: Packet.gateway, port: 53)) != nil)
      #expect(
        Packet.inbound(
          Self.tcpSYN(destination: Packet.gateway, port: 3426), allowedGatewayTCPPort: 3426) != nil)
    }

    @Test("SOCKSNetworkIdentity.random produces valid, non-legacy DHCP-style subnets and MACs")
    func randomNetworkIdentityIsValidAndDynamic() {
      var seenIPs = Set<UInt32>()
      for _ in 0..<20 {
        let id = SOCKSNetworkIdentity.random()
        #expect(id.isValid)
        #expect(id != .legacyDefault)
        #expect(id.guestIP != SOCKSNetworkIdentity.legacyDefault.guestIP)
        #expect(id.guestMAC != SOCKSNetworkIdentity.legacyDefault.guestMAC)
        #expect((id.guestMAC[0] & 0x01) == 0)  // unicast
        #expect((id.guestMAC[0] & 0x02) == 0x02)  // locally administered
        seenIPs.insert(id.guestIP)
      }
      #expect(seenIPs.count > 1)
    }

    @Test("Packet.inbound enforces dynamic identity MAC and IP addresses")
    func inboundEnforcesCustomIdentity() {
      let id = SOCKSNetworkIdentity.random()
      var frame = id.gatewayMAC + id.guestMAC + [0x08, 0x00]
      frame += [UInt8](repeating: 0, count: 40)
      frame[14] = 0x45
      Packet.put16(40, &frame, 16)
      frame[22] = 64
      frame[23] = 6
      Packet.put32(id.guestIP, &frame, 26)
      Packet.put32(0x0101_0101, &frame, 30)
      Packet.put16(Packet.checksum(frame[14..<34]), &frame, 24)
      Packet.put16(45000, &frame, 34)
      Packet.put16(443, &frame, 36)
      frame[46] = 0x50
      frame[47] = 0x02
      Packet.put16(65535, &frame, 48)
      Packet.put16(Packet.transportChecksum(frame), &frame, 50)

      #expect(Packet.inbound(frame, identity: id) != nil)
      #expect(Packet.inbound(frame, identity: .legacyDefault) == nil)
    }

    @Test("Packet.inbound accepts gateway TCP replies strictly within hostForwardPortRange when enabled")
    func inboundHostForwardReplyRange() {
      let replyFrame = Self.tcpSYN(destination: Packet.gateway, port: 21005)
      // Blocked when host forwarding is off.
      #expect(Packet.inbound(replyFrame) == nil)
      // Blocked outside configured range.
      #expect(Packet.inbound(Self.tcpSYN(destination: Packet.gateway, port: 21099), hostForwardPortRange: 21000...21031) == nil)
      // Accepted inside configured range as .hostForwardReply.
      if case .hostForwardReply = Packet.inbound(replyFrame, hostForwardPortRange: 21000...21031) {
        // pass
      } else {
        Issue.record("Expected .hostForwardReply for gateway reply inside configured range")
      }
    }
  }
#endif
