import Foundation
@testable import SOCKSNetwork
import Testing

@Suite("Stateless DHCPv4 Responder")
struct DHCPv4Tests {

  // MARK: - Test Packet Helpers

  private static func buildDHCPv4RequestFrame(
    clientMAC: [UInt8],
    dstMAC: [UInt8] = [0xff, 0xff, 0xff, 0xff, 0xff, 0xff],
    srcIP: UInt32 = 0x0000_0000,
    dstIP: UInt32 = 0xffff_ffff,
    srcPort: UInt16 = 68,
    dstPort: UInt16 = 67,
    bootpOp: UInt8 = 1,
    xid: UInt32 = 0xdead_beef,
    flags: UInt16 = 0x8000,
    magicCookie: UInt32 = 0x6382_5363,
    messageType: UInt8? = 1,
    requestedIP: UInt32? = nil,
    zeroUDPChecksum: Bool = false
  ) -> [UInt8] {
    var bootp = [UInt8](repeating: 0, count: 240)
    bootp[0] = bootpOp
    bootp[1] = 1  // Ethernet
    bootp[2] = 6  // MAC len
    Packet.put32(xid, &bootp, 4)
    Packet.put16(flags, &bootp, 10)
    bootp.replaceSubrange(28..<34, with: clientMAC)
    Packet.put32(magicCookie, &bootp, 236)

    var options: [UInt8] = []
    if let messageType {
      options.append(contentsOf: [53, 1, messageType])
    }
    if let requestedIP {
      options.append(contentsOf: [
        50, 4,
        UInt8(truncatingIfNeeded: requestedIP >> 24),
        UInt8(truncatingIfNeeded: requestedIP >> 16),
        UInt8(truncatingIfNeeded: requestedIP >> 8),
        UInt8(truncatingIfNeeded: requestedIP),
      ])
    }
    options.append(255)
    let payload = bootp + options

    var frame = dstMAC + clientMAC + [0x08, 0x00]
    frame += [UInt8](repeating: 0, count: 28)
    frame[14] = 0x45
    Packet.put16(UInt16(20 + 8 + payload.count), &frame, 16)
    frame[22] = 64
    frame[23] = 17
    Packet.put32(srcIP, &frame, 26)
    Packet.put32(dstIP, &frame, 30)
    Packet.put16(Packet.checksum(frame[14..<34]), &frame, 24)
    Packet.put16(srcPort, &frame, 34)
    Packet.put16(dstPort, &frame, 36)
    Packet.put16(UInt16(8 + payload.count), &frame, 38)
    frame += payload
    if !zeroUDPChecksum {
      let sum = Packet.transportChecksum(frame)
      Packet.put16(sum == 0 ? 0xffff : sum, &frame, 40)
    }
    return frame
  }

  private static func parseOptions(from frame: [UInt8]) -> (options: [UInt8: [UInt8]], sawEnd: Bool) {
    var result: [UInt8: [UInt8]] = [:]
    var sawEnd = false
    var idx = 282
    while idx < frame.count {
      let code = frame[idx]
      idx += 1
      if code == 0 { continue }
      if code == 255 {
        sawEnd = true
        break
      }
      guard idx < frame.count else { break }
      let len = Int(frame[idx])
      idx += 1
      guard idx + len <= frame.count else { break }
      result[code] = Array(frame[idx..<(idx + len)])
      idx += len
    }
    return (result, sawEnd)
  }

  private static func ipv4Bytes(_ ip: UInt32) -> [UInt8] {
    [
      UInt8(truncatingIfNeeded: ip >> 24),
      UInt8(truncatingIfNeeded: ip >> 16),
      UInt8(truncatingIfNeeded: ip >> 8),
      UInt8(truncatingIfNeeded: ip),
    ]
  }

  // MARK: - Tests

  @Test("DISCOVER with broadcast flag produces valid broadcast OFFER")
  func discoverBroadcastToOffer() throws {
    let identity = SOCKSNetworkIdentity.random()
    let xid: UInt32 = 0x1234_5678
    let discoverFrame = Self.buildDHCPv4RequestFrame(
      clientMAC: identity.guestMAC,
      srcIP: 0x0000_0000,
      dstIP: 0xffff_ffff,
      xid: xid,
      flags: 0x8000,
      messageType: 1
    )

    let request = try #require(Packet.parseDHCPv4Request(discoverFrame))
    #expect(request.transactionID == xid)
    #expect(request.flags == 0x8000)
    #expect(request.clientMAC == identity.guestMAC)
    #expect(request.messageType == 1)
    #expect(request.requestedIP == nil)

    let reply = try #require(Packet.buildDHCPv4Response(request: request, identity: identity))
    // Ethernet header
    #expect(Array(reply[0..<6]) == [0xff, 0xff, 0xff, 0xff, 0xff, 0xff])
    #expect(Array(reply[6..<12]) == identity.gatewayMAC)
    #expect(Packet.u16(reply, 12) == 0x0800)

    // IPv4 header
    #expect(reply[14] == 0x45)
    #expect(reply[23] == 17)
    #expect(Packet.checksum(reply[14..<34]) == 0)
    #expect(Packet.u32(reply, 26) == identity.gatewayIP)
    #expect(Packet.u32(reply, 30) == 0xffff_ffff)
    #expect(Int(Packet.u16(reply, 16)) == reply.count - 14)

    // UDP header
    #expect(Packet.u16(reply, 34) == 67)
    #expect(Packet.u16(reply, 36) == 68)
    #expect(Int(Packet.u16(reply, 38)) == reply.count - 34)
    #expect(Packet.transportChecksum(reply) == 0)

    // BOOTP payload
    #expect(reply[42] == 2)  // BOOTREPLY
    #expect(Packet.u32(reply, 46) == xid)
    #expect(Packet.u16(reply, 52) == 0x8000)
    #expect(Packet.u32(reply, 58) == identity.guestIP)  // yiaddr
    #expect(Packet.u32(reply, 62) == identity.gatewayIP)  // siaddr
    #expect(Array(reply[70..<76]) == identity.guestMAC)  // chaddr
    #expect(Packet.u32(reply, 278) == 0x6382_5363)

    // DHCP options
    let (opts, sawEnd) = Self.parseOptions(from: reply)
    #expect(sawEnd)
    #expect(opts[53] == [2])  // OFFER
    #expect(opts[54] == Self.ipv4Bytes(identity.gatewayIP))
    #expect(opts[51] == Self.ipv4Bytes(86400))
    #expect(opts[1] == [255, 255, 255, 0])
    #expect(opts[3] == Self.ipv4Bytes(identity.gatewayIP))
    #expect(opts[6] == Self.ipv4Bytes(identity.gatewayIP))
  }

  @Test("DISCOVER without broadcast flag targets client MAC with broadcast IPv4")
  func discoverUnicastMACOffer() throws {
    let identity = SOCKSNetworkIdentity.legacyDefault
    let frame = Self.buildDHCPv4RequestFrame(
      clientMAC: identity.guestMAC,
      flags: 0x0000,
      messageType: 1,
      zeroUDPChecksum: true
    )

    let request = try #require(Packet.parseDHCPv4Request(frame))
    let reply = try #require(Packet.buildDHCPv4Response(request: request, identity: identity))
    #expect(Array(reply[0..<6]) == identity.guestMAC)
    #expect(Packet.u32(reply, 30) == 0xffff_ffff)
    #expect(Packet.checksum(reply[14..<34]) == 0)
    #expect(Packet.transportChecksum(reply) == 0)
    let (opts, _) = Self.parseOptions(from: reply)
    #expect(opts[53] == [2])
  }

  @Test("REQUEST produces valid unicast ACK and parses Requested IP option 50")
  func requestToUnicastAck() throws {
    let identity = SOCKSNetworkIdentity.random()
    let xid: UInt32 = 0xabcd_0099
    let requestFrame = Self.buildDHCPv4RequestFrame(
      clientMAC: identity.guestMAC,
      dstMAC: identity.gatewayMAC,
      srcIP: identity.guestIP,
      dstIP: identity.gatewayIP,
      xid: xid,
      flags: 0x0000,
      messageType: 3,
      requestedIP: identity.guestIP
    )

    let request = try #require(Packet.parseDHCPv4Request(requestFrame))
    #expect(request.transactionID == xid)
    #expect(request.messageType == 3)
    #expect(request.requestedIP == identity.guestIP)

    let reply = try #require(
      Packet.buildDHCPv4Response(request: request, identity: identity, leaseSeconds: 3600))
    #expect(Array(reply[0..<6]) == identity.guestMAC)
    #expect(Array(reply[6..<12]) == identity.gatewayMAC)
    #expect(Packet.u32(reply, 26) == identity.gatewayIP)
    #expect(Packet.u32(reply, 30) == identity.guestIP)
    #expect(Packet.checksum(reply[14..<34]) == 0)
    #expect(Packet.u16(reply, 34) == 67)
    #expect(Packet.u16(reply, 36) == 68)
    #expect(Packet.transportChecksum(reply) == 0)
    #expect(Packet.u32(reply, 58) == identity.guestIP)
    #expect(Packet.u32(reply, 62) == identity.gatewayIP)

    let (opts, sawEnd) = Self.parseOptions(from: reply)
    #expect(sawEnd)
    #expect(opts[53] == [5])  // ACK
    #expect(opts[54] == Self.ipv4Bytes(identity.gatewayIP))
    #expect(opts[51] == Self.ipv4Bytes(3600))
    #expect(opts[1] == [255, 255, 255, 0])
    #expect(opts[3] == Self.ipv4Bytes(identity.gatewayIP))
    #expect(opts[6] == Self.ipv4Bytes(identity.gatewayIP))
  }

  @Test("REQUEST with broadcast flag replies to broadcast MAC and IPv4")
  func requestWithBroadcastFlagRepliesBroadcast() throws {
    let identity = SOCKSNetworkIdentity.random()
    let frame = Self.buildDHCPv4RequestFrame(
      clientMAC: identity.guestMAC,
      flags: 0x8000,
      messageType: 3,
      requestedIP: identity.guestIP
    )
    let request = try #require(Packet.parseDHCPv4Request(frame))
    let reply = try #require(Packet.buildDHCPv4Response(request: request, identity: identity))
    #expect(Array(reply[0..<6]) == [0xff, 0xff, 0xff, 0xff, 0xff, 0xff])
    #expect(Packet.u32(reply, 30) == 0xffff_ffff)
    let (opts, _) = Self.parseOptions(from: reply)
    #expect(opts[53] == [5])
  }

  @Test("Non-DHCP broadcasts and invalid DHCP frames are rejected and stay blocked by Packet.inbound")
  func rejectsNonDHCPAndMalformedFrames() {
    let identity = SOCKSNetworkIdentity.legacyDefault

    // 1. Non-DHCP broadcast UDP (NetBIOS port 137)
    let netbios = Self.buildDHCPv4RequestFrame(
      clientMAC: identity.guestMAC,
      srcPort: 137,
      dstPort: 137,
      messageType: 1
    )
    #expect(Packet.parseDHCPv4Request(netbios) == nil)
    #expect(Packet.inbound(netbios, identity: identity) == nil)

    // 2. mDNS multicast UDP (224.0.0.251:5353)
    let mdns = Self.buildDHCPv4RequestFrame(
      clientMAC: identity.guestMAC,
      srcIP: identity.guestIP,
      dstIP: 0xe000_00fb,
      srcPort: 5353,
      dstPort: 5353,
      messageType: 1
    )
    #expect(Packet.parseDHCPv4Request(mdns) == nil)
    #expect(Packet.inbound(mdns, identity: identity) == nil)

    // 3. Wrong magic cookie
    let badCookie = Self.buildDHCPv4RequestFrame(
      clientMAC: identity.guestMAC,
      magicCookie: 0x1122_3344,
      messageType: 1
    )
    #expect(Packet.parseDHCPv4Request(badCookie) == nil)

    // 4. BOOTP reply (op=2) instead of request (op=1)
    let replyOp = Self.buildDHCPv4RequestFrame(
      clientMAC: identity.guestMAC,
      bootpOp: 2,
      messageType: 1
    )
    #expect(Packet.parseDHCPv4Request(replyOp) == nil)

    // 5. Unsupported DHCP message types (DECLINE=4, RELEASE=7, INFORM=8)
    for msgType: UInt8 in [2, 4, 5, 6, 7, 8] {
      let frame = Self.buildDHCPv4RequestFrame(
        clientMAC: identity.guestMAC,
        messageType: msgType
      )
      #expect(Packet.parseDHCPv4Request(frame) == nil)
      let synthetic = Packet.DHCPv4Request(
        transactionID: 1,
        flags: 0,
        clientMAC: identity.guestMAC,
        messageType: msgType,
        requestedIP: nil
      )
      #expect(Packet.buildDHCPv4Response(request: synthetic, identity: identity) == nil)
    }

    // 6. Corrupt IPv4 header checksum
    var badIPChecksum = Self.buildDHCPv4RequestFrame(clientMAC: identity.guestMAC, messageType: 1)
    badIPChecksum[24] ^= 0xff
    #expect(Packet.parseDHCPv4Request(badIPChecksum) == nil)

    // 7. Missing option 53
    let missingType = Self.buildDHCPv4RequestFrame(clientMAC: identity.guestMAC, messageType: nil)
    #expect(Packet.parseDHCPv4Request(missingType) == nil)
  }
}
