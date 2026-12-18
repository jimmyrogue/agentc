#if os(macOS)
  /// Bounded, TTL-respecting in-memory cache of DNS responses that have already
  /// been resolved through the configured proxy DNS server.
  ///
  /// Owned exclusively by ``PacketEngine``'s actor isolation, so no locks are
  /// required. Never consults the host resolver: entries are populated solely
  /// from wire responses returned by the proxy's DNS upstream.
  struct DNSResponseCache: Sendable {
    struct Key: Hashable, Sendable {
      let name: String
      let qtype: UInt16
      let qclass: UInt16
    }

    private struct Entry: Sendable {
      let answer: [UInt8]
      let expiresAt: ContinuousClock.Instant
      var lastAccess: ContinuousClock.Instant
    }

    static let defaultMaxEntries = 256
    static let minAnswerTTLSeconds = 5
    static let maxAnswerTTLSeconds = 300
    static let defaultNoDataTTLSeconds = 30
    static let maxNoDataTTLSeconds = 60

    let maxEntries: Int
    private var entries: [Key: Entry] = [:]

    init(maxEntries: Int = Self.defaultMaxEntries) {
      self.maxEntries = max(1, maxEntries)
    }

    var count: Int { entries.count }

    /// Extracts the normalized `(qname, qtype, qclass)` key from a validated DNS query.
    static func questionKey(from query: Packet.DNSQuery) -> Key? {
      let msg = query.message
      guard query.questionEnd >= 17, query.questionEnd <= msg.count else { return nil }
      let nameEnd = query.questionEnd - 5
      guard nameEnd >= 12 else { return nil }

      var offset = 12
      var labels: [String] = []
      while offset < nameEnd {
        let len = Int(msg[offset])
        if len == 0 { break }
        offset += 1
        guard offset + len <= nameEnd else { return nil }
        guard let label = String(bytes: msg[offset..<(offset + len)], encoding: .utf8),
          !label.isEmpty
        else { return nil }
        labels.append(label.lowercased())
        offset += len
      }
      guard !labels.isEmpty else { return nil }
      let qtype = Packet.u16(msg, query.questionEnd - 4)
      let qclass = Packet.u16(msg, query.questionEnd - 2)
      return Key(name: labels.joined(separator: "."), qtype: qtype, qclass: qclass)
    }

    /// Computes a safe bounded cache TTL (in seconds) from a DNS wire response.
    /// Returns `nil` when the response must not be cached (errors, truncated,
    /// malformed, or explicit zero TTL).
    static func cacheTTLSeconds(from answer: [UInt8]) -> Int? {
      guard answer.count >= 12, answer.count <= 1472 else { return nil }
      // QR must be 1 (response) and TC must be 0 (not truncated).
      guard (answer[2] & 0x80) != 0, (answer[2] & 0x02) == 0 else { return nil }
      // Only cache NOERROR (RCODE == 0).
      guard (answer[3] & 0x0F) == 0 else { return nil }

      let qdCount = Int(Packet.u16(answer, 4))
      let anCount = Int(Packet.u16(answer, 6))
      let nsCount = Int(Packet.u16(answer, 8))

      var idx = 12
      func skipName() -> Bool {
        var hops = 0
        while idx < answer.count && hops < 128 {
          hops += 1
          let len = Int(answer[idx])
          if len == 0 {
            idx += 1
            return true
          }
          if (len & 0xC0) == 0xC0 {
            guard idx + 2 <= answer.count else { return false }
            idx += 2
            return true
          }
          if (len & 0xC0) != 0 {
            return false
          }
          idx += 1 + len
        }
        return false
      }

      for _ in 0..<qdCount {
        guard skipName(), idx + 4 <= answer.count else { return nil }
        idx += 4
      }

      if anCount > 0 {
        var minTTL: UInt32?
        for _ in 0..<anCount {
          guard skipName(), idx + 10 <= answer.count else { return nil }
          let rtype = Packet.u16(answer, idx)
          let ttl =
            (UInt32(answer[idx + 4]) << 24)
            | (UInt32(answer[idx + 5]) << 16)
            | (UInt32(answer[idx + 6]) << 8)
            | UInt32(answer[idx + 7])
          let rdlen = Int(Packet.u16(answer, idx + 8))
          idx += 10
          guard idx + rdlen <= answer.count else { return nil }
          idx += rdlen
          if rtype != 41 {  // ignore OPT pseudo-RR
            minTTL = minTTL.map { min($0, ttl) } ?? ttl
          }
        }
        guard let ttl = minTTL, ttl > 0 else { return nil }
        let clamped = min(UInt32(maxAnswerTTLSeconds), max(UInt32(minAnswerTTLSeconds), ttl))
        return Int(clamped)
      }

      // NOERROR with zero answers (e.g. AAAA NODATA when IPv6 is disabled).
      var negativeTTL: UInt32?
      for _ in 0..<nsCount {
        guard skipName(), idx + 10 <= answer.count else { break }
        let rtype = Packet.u16(answer, idx)
        let ttl =
          (UInt32(answer[idx + 4]) << 24)
          | (UInt32(answer[idx + 5]) << 16)
          | (UInt32(answer[idx + 6]) << 8)
          | UInt32(answer[idx + 7])
        let rdlen = Int(Packet.u16(answer, idx + 8))
        idx += 10
        guard idx + rdlen <= answer.count else { break }
        if rtype == 6, ttl > 0 {  // SOA
          negativeTTL = negativeTTL.map { min($0, ttl) } ?? ttl
        }
        idx += rdlen
      }
      if let ttl = negativeTTL {
        let clamped = min(UInt32(maxNoDataTTLSeconds), max(UInt32(minAnswerTTLSeconds), ttl))
        return Int(clamped)
      }
      return defaultNoDataTTLSeconds
    }

    /// Returns a cached DNS response with its 2-byte transaction ID rewritten
    /// to match `query`, or `nil` on cache miss / expiration.
    mutating func lookup(_ query: Packet.DNSQuery, now: ContinuousClock.Instant) -> [UInt8]? {
      guard let key = Self.questionKey(from: query),
        var entry = entries[key]
      else { return nil }
      if entry.expiresAt <= now {
        entries.removeValue(forKey: key)
        return nil
      }
      entry.lastAccess = now
      entries[key] = entry
      var reply = entry.answer
      guard reply.count >= 2 else { return nil }
      reply[0] = query.message[0]
      reply[1] = query.message[1]
      return reply
    }

    mutating func store(
      query: Packet.DNSQuery,
      answer: [UInt8],
      now: ContinuousClock.Instant
    ) {
      guard let key = Self.questionKey(from: query),
        let ttlSeconds = Self.cacheTTLSeconds(from: answer)
      else { return }

      if entries[key] == nil, entries.count >= maxEntries {
        pruneExpired(now: now)
        if entries.count >= maxEntries,
          let oldestKey = entries.min(by: { $0.value.lastAccess < $1.value.lastAccess })?.key
        {
          entries.removeValue(forKey: oldestKey)
        }
      }

      entries[key] = Entry(
        answer: answer,
        expiresAt: now.advanced(by: .seconds(ttlSeconds)),
        lastAccess: now
      )
    }

    mutating func pruneExpired(now: ContinuousClock.Instant) {
      entries = entries.filter { $0.value.expiresAt > now }
    }
  }
#endif
