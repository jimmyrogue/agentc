#if os(macOS)
  @testable import SOCKSNetwork
  import Testing

  @Suite("DNSResponseCache")
  struct DNSResponseCacheTests {
    private static func makeQuery(
      txid: UInt16,
      domain: String,
      qtype: UInt16 = 1,
      qclass: UInt16 = 1
    ) -> Packet.DNSQuery {
      var msg: [UInt8] = [
        UInt8((txid >> 8) & 0xFF), UInt8(txid & 0xFF),
        0x01, 0x00,  // standard query, RD=1
        0x00, 0x01,  // QDCOUNT=1
        0x00, 0x00,  // ANCOUNT=0
        0x00, 0x00,  // NSCOUNT=0
        0x00, 0x00,  // ARCOUNT=0
      ]
      for label in domain.split(separator: ".") {
        let bytes = Array(label.utf8)
        msg.append(UInt8(bytes.count))
        msg.append(contentsOf: bytes)
      }
      msg.append(0x00)
      msg.append(contentsOf: [UInt8((qtype >> 8) & 0xFF), UInt8(qtype & 0xFF)])
      msg.append(contentsOf: [UInt8((qclass >> 8) & 0xFF), UInt8(qclass & 0xFF)])
      return Packet.DNSQuery(port: 53000, message: msg)!
    }

    private static func makeAResponse(
      for query: Packet.DNSQuery,
      ip: [UInt8] = [160, 79, 104, 10],
      ttl: UInt32 = 60,
      rcode: UInt8 = 0,
      truncated: Bool = false
    ) -> [UInt8] {
      var resp = Array(query.message.prefix(query.questionEnd))
      resp[2] = 0x81 | (truncated ? 0x02 : 0x00)  // QR=1, RD=1, optional TC
      resp[3] = 0x80 | (rcode & 0x0F)  // RA=1, RCODE
      Packet.put16(rcode == 0 ? 1 : 0, &resp, 6)  // ANCOUNT
      if rcode == 0 {
        resp += [
          0xC0, 0x0C,  // pointer to question name
          0x00, 0x01,  // TYPE A
          0x00, 0x01,  // CLASS IN
          UInt8((ttl >> 24) & 0xFF),
          UInt8((ttl >> 16) & 0xFF),
          UInt8((ttl >> 8) & 0xFF),
          UInt8(ttl & 0xFF),
          0x00, 0x04,  // RDLENGTH=4
        ]
        resp += ip
      }
      return resp
    }

    private static func makeNoDataResponse(for query: Packet.DNSQuery) -> [UInt8] {
      var resp = Array(query.message.prefix(query.questionEnd))
      resp[2] = 0x81  // QR=1, RD=1
      resp[3] = 0x80  // RA=1, NOERROR
      Packet.put16(0, &resp, 6)  // ANCOUNT=0
      return resp
    }

    @Test("Caches NOERROR A responses, rewrites TXID, and normalizes domain casing")
    func cachesAndRewritesTransactionID() {
      var cache = DNSResponseCache()
      let clock = ContinuousClock()
      let t0 = clock.now

      let q1 = Self.makeQuery(txid: 0x1122, domain: "API.Anthropic.COM", qtype: 1)
      let a1 = Self.makeAResponse(for: q1, ttl: 120)
      cache.store(query: q1, answer: a1, now: t0)
      #expect(cache.count == 1)

      let q2 = Self.makeQuery(txid: 0xABCD, domain: "api.anthropic.com", qtype: 1)
      let hit = cache.lookup(q2, now: t0.advanced(by: .seconds(30)))
      #expect(hit != nil)
      #expect(hit?[0] == 0xAB)
      #expect(hit?[1] == 0xCD)
      #expect(Array(hit!.dropFirst(2)) == Array(a1.dropFirst(2)))
      // Different qtype does not collide
      let qAAAA = Self.makeQuery(txid: 0xCAFE, domain: "api.anthropic.com", qtype: 28)
      #expect(cache.lookup(qAAAA, now: t0.advanced(by: .seconds(30))) == nil)
    }

    @Test("Respects TTL expiration and clamps large TTLs")
    func respectsTTLAndClampsMaximum() {
      var cache = DNSResponseCache()
      let clock = ContinuousClock()
      let t0 = clock.now

      let q = Self.makeQuery(txid: 0x0001, domain: "example.com")
      let a = Self.makeAResponse(for: q, ttl: 86400)  // clamped to 300s
      #expect(DNSResponseCache.cacheTTLSeconds(from: a) == DNSResponseCache.maxAnswerTTLSeconds)
      cache.store(query: q, answer: a, now: t0)

      #expect(cache.lookup(q, now: t0.advanced(by: .seconds(299))) != nil)
      #expect(cache.lookup(q, now: t0.advanced(by: .seconds(301))) == nil)
      #expect(cache.count == 0)
    }

    @Test("Refuses to cache NXDOMAIN, truncated, and zero-TTL responses")
    func rejectsUncacheableResponses() {
      var cache = DNSResponseCache()
      let now = ContinuousClock().now
      let q = Self.makeQuery(txid: 0x0002, domain: "missing.invalid")

      let nxdomain = Self.makeAResponse(for: q, rcode: 3)
      let truncated = Self.makeAResponse(for: q, truncated: true)
      let zeroTTL = Self.makeAResponse(for: q, ttl: 0)

      #expect(DNSResponseCache.cacheTTLSeconds(from: nxdomain) == nil)
      #expect(DNSResponseCache.cacheTTLSeconds(from: truncated) == nil)
      #expect(DNSResponseCache.cacheTTLSeconds(from: zeroTTL) == nil)

      cache.store(query: q, answer: nxdomain, now: now)
      cache.store(query: q, answer: truncated, now: now)
      cache.store(query: q, answer: zeroTTL, now: now)
      #expect(cache.count == 0)
    }

    @Test("Caches NOERROR NODATA (e.g. AAAA when IPv6 disabled) for short bounded TTL")
    func cachesNoDataBriefly() {
      var cache = DNSResponseCache()
      let t0 = ContinuousClock().now
      let q = Self.makeQuery(txid: 0x0003, domain: "api.anthropic.com", qtype: 28)
      let nodata = Self.makeNoDataResponse(for: q)

      #expect(DNSResponseCache.cacheTTLSeconds(from: nodata) == DNSResponseCache.defaultNoDataTTLSeconds)
      cache.store(query: q, answer: nodata, now: t0)
      #expect(cache.lookup(q, now: t0.advanced(by: .seconds(10))) != nil)
      #expect(cache.lookup(q, now: t0.advanced(by: .seconds(31))) == nil)
    }

    @Test("Evicts least-recently-used entry when maxEntries is reached")
    func evictsLRUAtCapacity() {
      var cache = DNSResponseCache(maxEntries: 2)
      let t0 = ContinuousClock().now

      let q1 = Self.makeQuery(txid: 1, domain: "one.example")
      let q2 = Self.makeQuery(txid: 2, domain: "two.example")
      let q3 = Self.makeQuery(txid: 3, domain: "three.example")

      cache.store(query: q1, answer: Self.makeAResponse(for: q1, ttl: 60), now: t0)
      cache.store(query: q2, answer: Self.makeAResponse(for: q2, ttl: 60), now: t0.advanced(by: .seconds(1)))
      // Touch q1 so q2 becomes least recently used
      #expect(cache.lookup(q1, now: t0.advanced(by: .seconds(2))) != nil)
      cache.store(query: q3, answer: Self.makeAResponse(for: q3, ttl: 60), now: t0.advanced(by: .seconds(3)))

      #expect(cache.count == 2)
      #expect(cache.lookup(q1, now: t0.advanced(by: .seconds(4))) != nil)
      #expect(cache.lookup(q2, now: t0.advanced(by: .seconds(4))) == nil)
      #expect(cache.lookup(q3, now: t0.advanced(by: .seconds(4))) != nil)
    }
  }
#endif
