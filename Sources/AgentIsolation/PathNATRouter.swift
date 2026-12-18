#if canImport(FoundationEssentials)
  import FoundationEssentials
#else
  import Foundation
#endif

/// High-performance bidirectional path and host-identity NAT router.
///
/// Control plane compiles explicit mount routes, home/homebrew fallbacks,
/// macOS temp-folder redaction, and hostname aliases once into immutable,
/// lock-free data-plane structures:
/// 1. Segment-aware compressed radix tries for longest-prefix-match (LPM) path translation.
/// 2. Single-pass flattened UTF-8 Aho-Corasick DFA automata with exact Leftmost-Longest
///    resolution and boundary guards for text and chunked stream rewriting.
public struct PathNATRouter: Sendable, Equatable {
  public struct PathRoute: Sendable, Equatable {
    public let hostPrefix: String
    public let guestPrefix: String
    public let bidirectional: Bool

    public init(hostPrefix: String, guestPrefix: String, bidirectional: Bool = true) {
      self.hostPrefix = PathNATRouter.normalizePrefix(hostPrefix)
      self.guestPrefix = PathNATRouter.normalizePrefix(guestPrefix)
      self.bidirectional = bidirectional
    }
  }

  public struct Configuration: Sendable, Equatable {
    public var routes: [PathRoute]
    public var hostHomePrefix: String?
    public var guestHomeFallbackPrefix: String
    public var hostHomeBidirectional: Bool
    public var homebrewGuestPrefix: String?
    public var homebrewBidirectional: Bool
    public var redactMacOSTempFolders: Bool
    public var hostnamesToRedact: [String]
    public var aliasHostname: String

    public init(
      routes: [PathRoute] = [],
      hostHomePrefix: String? = nil,
      guestHomeFallbackPrefix: String = "/var/local/host-home",
      hostHomeBidirectional: Bool = true,
      homebrewGuestPrefix: String? = "/var/local/host-brew",
      homebrewBidirectional: Bool = true,
      redactMacOSTempFolders: Bool = true,
      hostnamesToRedact: [String] = [],
      aliasHostname: String = GuestHostname.defaultValue
    ) {
      self.routes = routes
      if let rawHome = hostHomePrefix {
        let normalized = PathNATRouter.normalizePrefix(rawHome)
        self.hostHomePrefix = normalized.isEmpty ? nil : normalized
      } else {
        self.hostHomePrefix = nil
      }
      self.guestHomeFallbackPrefix = PathNATRouter.normalizePrefix(guestHomeFallbackPrefix)
      self.hostHomeBidirectional = hostHomeBidirectional
      if let rawBrew = homebrewGuestPrefix {
        let normalized = PathNATRouter.normalizePrefix(rawBrew)
        self.homebrewGuestPrefix = normalized.isEmpty ? nil : normalized
      } else {
        self.homebrewGuestPrefix = nil
      }
      self.homebrewBidirectional = homebrewBidirectional
      self.redactMacOSTempFolders = redactMacOSTempFolders

      var seenHosts = Set<String>()
      self.hostnamesToRedact = hostnamesToRedact
        .map(PathNATRouter.trimWhitespace)
        .filter { !$0.isEmpty }
        .filter { seenHosts.insert(PathNATRouter.asciiLowercased($0)).inserted }
        .sorted { $0.count > $1.count }

      self.aliasHostname = aliasHostname
    }
  }

  public let configuration: Configuration

  private let hostToGuestTrie: SegmentRadixTrie
  private let guestToHostTrie: SegmentRadixTrie
  private let forwardAutomaton: AhoCorasickAutomaton
  private let reverseAutomaton: AhoCorasickAutomaton

  public init(configuration: Configuration) {
    self.configuration = configuration

    var forwardRoutes: [(from: String, to: String)] = []
    var reverseRoutes: [(from: String, to: String)] = []
    var claimedForwardHosts = Set<String>()
    var claimedReverseGuests = Set<String>()

    func addForwardRoute(_ host: String, _ guest: String) {
      guard Self.isUsablePrefix(host), Self.isUsablePrefix(guest) else { return }
      let key = Self.asciiLowercased(host)
      guard claimedForwardHosts.insert(key).inserted else { return }
      forwardRoutes.append((from: host, to: guest))
    }

    func addForwardPrivateAliases(_ host: String, _ guest: String) {
      guard Self.isUsablePrefix(host), Self.isUsablePrefix(guest) else { return }
      if host.hasPrefix("/"), !host.hasPrefix("/private/") && host != "/private" {
        addForwardRoute("/private" + host, guest)
      } else if host.hasPrefix("/private/tmp/") || host == "/private/tmp"
        || host.hasPrefix("/private/var/") || host == "/private/var"
        || host.hasPrefix("/private/etc/") || host == "/private/etc"
      {
        addForwardRoute(String(host.dropFirst("/private".count)), guest)
      }
    }

    func addReverseRoute(_ guest: String, _ host: String) {
      guard Self.isUsablePrefix(guest), Self.isUsablePrefix(host) else { return }
      guard claimedReverseGuests.insert(guest).inserted else { return }
      reverseRoutes.append((from: guest, to: host))
    }

    // 1. Explicit routes take highest priority in both directions.
    let validExplicit = configuration.routes.filter {
      Self.isUsablePrefix($0.hostPrefix) && Self.isUsablePrefix($0.guestPrefix)
    }
    for route in validExplicit {
      addForwardRoute(route.hostPrefix, route.guestPrefix)
      if route.bidirectional {
        addReverseRoute(route.guestPrefix, route.hostPrefix)
      }
    }
    for route in validExplicit {
      addForwardPrivateAliases(route.hostPrefix, route.guestPrefix)
    }

    // 2. Unmounted host home fallback (bidirectional only when enabled and non-colliding).
    if let hostHome = configuration.hostHomePrefix,
      Self.isUsablePrefix(hostHome),
      Self.isUsablePrefix(configuration.guestHomeFallbackPrefix)
    {
      addForwardRoute(hostHome, configuration.guestHomeFallbackPrefix)
      addForwardPrivateAliases(hostHome, configuration.guestHomeFallbackPrefix)
      if configuration.hostHomeBidirectional {
        addReverseRoute(configuration.guestHomeFallbackPrefix, hostHome)
      }
    }

    // 3. Homebrew fallback (bidirectional only when enabled and non-colliding).
    if let brewGuest = configuration.homebrewGuestPrefix, Self.isUsablePrefix(brewGuest) {
      addForwardRoute("/opt/homebrew", brewGuest)
      addForwardPrivateAliases("/opt/homebrew", brewGuest)
      if configuration.homebrewBidirectional {
        addReverseRoute(brewGuest, "/opt/homebrew")
      }
    }

    // 4. macOS /private/tmp normalization (one-way forward).
    if configuration.redactMacOSTempFolders {
      addForwardRoute("/private/tmp", "/tmp")
    }

    // Build Data Plane 1: Segment-aware compressed radix tries.
    var h2gTrie = SegmentRadixTrie(caseInsensitive: true)
    for route in forwardRoutes {
      h2gTrie.insert(prefix: route.from, replacement: route.to)
    }
    self.hostToGuestTrie = h2gTrie

    var g2hTrie = SegmentRadixTrie(caseInsensitive: false)
    for route in reverseRoutes {
      g2hTrie.insert(prefix: route.from, replacement: route.to)
    }
    self.guestToHostTrie = g2hTrie

    // Build Data Plane 2: Single-pass flattened UTF-8 Aho-Corasick automata.
    var forwardPatterns: [AhoCorasickAutomaton.PatternSpec] = []
    for route in forwardRoutes {
      Self.appendPathVariants(
        from: route.from, to: route.to, into: &forwardPatterns)
    }
    if configuration.redactMacOSTempFolders {
      Self.appendMacOSTempFolderPatterns(into: &forwardPatterns)
    }
    for hostname in configuration.hostnamesToRedact {
      forwardPatterns.append(
        .init(
          pattern: Array(hostname.utf8),
          replacement: Array(configuration.aliasHostname.utf8),
          kind: .hostname
        ))
    }
    self.forwardAutomaton = AhoCorasickAutomaton(specs: forwardPatterns)

    var reversePatterns: [AhoCorasickAutomaton.PatternSpec] = []
    for route in reverseRoutes {
      Self.appendPathVariants(
        from: route.from, to: route.to, into: &reversePatterns)
    }
    self.reverseAutomaton = AhoCorasickAutomaton(specs: reversePatterns)
  }

  public static func == (lhs: PathNATRouter, rhs: PathNATRouter) -> Bool {
    lhs.configuration == rhs.configuration
  }

  // MARK: - Data Plane 1 (Radix Trie LPM)

  /// Translates a standalone host path to its guest path using segment-aware LPM.
  public func translateHostPath(_ path: String) -> String {
    guard path.hasPrefix("/") else { return path }
    let trieMatch = hostToGuestTrie.longestPrefixMatch(path)
    if configuration.redactMacOSTempFolders,
      let tempEndIndex = Self.matchStandaloneMacOSTempFolder(path)
    {
      if let trieMatch, trieMatch.endIndex >= tempEndIndex {
        return trieMatch.replacement + String(path[trieMatch.endIndex...])
      }
      return "/tmp" + String(path[tempEndIndex...])
    }
    if let trieMatch {
      return trieMatch.replacement + String(path[trieMatch.endIndex...])
    }
    return path
  }

  /// Translates a standalone guest path back to its host path using segment-aware LPM.
  public func translateGuestPath(_ path: String) -> String {
    guard path.hasPrefix("/") else { return path }
    guard let match = guestToHostTrie.longestPrefixMatch(path) else { return path }
    return match.replacement + String(path[match.endIndex...])
  }

  /// Restores guest paths embedded in CLI arguments: standalone paths, `file://` URIs,
  /// `key=value` flags, or compound/structured arguments containing guest prefixes.
  public func restoreGuestArgument(_ arg: String) -> String {
    guard !arg.isEmpty else { return arg }
    if arg.hasPrefix("/") {
      return arg.contains(":") ? restoreGuestToHostText(arg) : translateGuestPath(arg)
    }
    if arg.hasPrefix("file:///") {
      let pathPart = String(arg.dropFirst("file://".count))
      let translated = translateGuestPath(pathPart)
      if translated != pathPart {
        return "file://" + translated
      }
      return restoreGuestToHostText(arg)
    }
    if arg.hasPrefix("file://localhost/") {
      let pathPart = String(arg.dropFirst("file://localhost".count))
      let translated = translateGuestPath(pathPart)
      if translated != pathPart {
        return "file://localhost" + translated
      }
      return restoreGuestToHostText(arg)
    }
    if let eqIndex = arg.firstIndex(of: "=") {
      let keyAndEq = arg[...eqIndex]
      let value = String(arg[arg.index(after: eqIndex)...])
      let restoredValue = restoreGuestArgument(value)
      if restoredValue != value {
        return String(keyAndEq) + restoredValue
      }
    }
    return restoreGuestToHostText(arg)
  }

  // MARK: - Data Plane 2 (Single-Pass UTF-8 Aho-Corasick)

  /// Rewrites host paths, macOS temp folders, and hostnames in text sent from host to guest.
  public func sanitizeHostToGuestText(_ text: String) -> String {
    guard !text.isEmpty, !forwardAutomaton.isEmpty else { return text }
    let bytes = Array(text.utf8)
    guard let rewritten = forwardAutomaton.rewriteAll(bytes, previousByte: nil) else {
      return text
    }
    return String(decoding: rewritten, as: UTF8.self)
  }

  /// Restores guest paths back to host paths in text sent from guest to host.
  public func restoreGuestToHostText(_ text: String) -> String {
    guard !text.isEmpty, !reverseAutomaton.isEmpty else { return text }
    let bytes = Array(text.utf8)
    guard let rewritten = reverseAutomaton.rewriteAll(bytes, previousByte: nil) else {
      return text
    }
    return String(decoding: rewritten, as: UTF8.self)
  }

  // MARK: - Internal Streaming Hooks

  fileprivate func automaton(for direction: PathNATStreamFilter.Direction) -> AhoCorasickAutomaton {
    switch direction {
    case .hostToGuest: forwardAutomaton
    case .guestToHost: reverseAutomaton
    }
  }

  fileprivate func tailReserveBytes(for direction: PathNATStreamFilter.Direction) -> Int {
    let automaton = automaton(for: direction)
    guard !automaton.isEmpty else { return 0 }
    let patternReserve = automaton.maxPatternBytes + 2
    if direction == .hostToGuest && configuration.redactMacOSTempFolders {
      return max(patternReserve, AhoCorasickAutomaton.maxMacOSTempFolderMatchBytes + 2)
    }
    return patternReserve
  }

  // MARK: - Normalization & Pattern Expansion

  static func normalizePrefix(_ path: String) -> String {
    var result = path
    while result.count > 1 && result.hasSuffix("/") {
      result.removeLast()
    }
    return result
  }

  private static func isUsablePrefix(_ path: String) -> Bool {
    !path.isEmpty && path != "/" && !path.contains("\0")
  }

  private static func trimWhitespace(_ string: String) -> String {
    var start = string.startIndex
    var end = string.endIndex
    while start < end && string[start].isWhitespace {
      start = string.index(after: start)
    }
    while end > start {
      let prev = string.index(before: end)
      guard string[prev].isWhitespace else { break }
      end = prev
    }
    return String(string[start..<end])
  }

  private static func asciiLowercased(_ string: String) -> String {
    var bytes = Array(string.utf8)
    var changed = false
    for i in bytes.indices {
      let b = bytes[i]
      if b >= 0x41 && b <= 0x5A {
        bytes[i] = b | 0x20
        changed = true
      }
    }
    return changed ? String(decoding: bytes, as: UTF8.self) : string
  }

  private static func appendPathVariants(
    from: String,
    to: String,
    into out: inout [AhoCorasickAutomaton.PatternSpec]
  ) {
    out.append(
      .init(
        pattern: Array(from.utf8),
        replacement: Array(to.utf8),
        kind: .path(.raw)
      ))
    let variants: [(AhoCorasickAutomaton.EncodingVariant, String)] = [
      (.jsonEscaped, "\\/"),
      (.unicodeEscaped, "\\u002f"),
      (.urlEncoded, "%2F"),
    ]
    for (variant, sep) in variants {
      let encodedFrom = from.replacing("/", with: sep)
      if encodedFrom != from {
        let encodedTo = to.replacing("/", with: sep)
        out.append(
          .init(
            pattern: Array(encodedFrom.utf8),
            replacement: Array(encodedTo.utf8),
            kind: .path(variant)
          ))
      }
    }
  }

  private static func appendMacOSTempFolderPatterns(
    into out: inout [AhoCorasickAutomaton.PatternSpec]
  ) {
    let entries: [(String, String, AhoCorasickAutomaton.EncodingVariant)] = [
      ("/private/var/folders/", "/tmp", .raw),
      ("/var/folders/", "/tmp", .raw),
      ("\\/private\\/var\\/folders\\/", "\\/tmp", .jsonEscaped),
      ("\\/var\\/folders\\/", "\\/tmp", .jsonEscaped),
      ("\\u002fprivate\\u002fvar\\u002ffolders\\u002f", "\\u002ftmp", .unicodeEscaped),
      ("\\u002fvar\\u002ffolders\\u002f", "\\u002ftmp", .unicodeEscaped),
      ("%2Fprivate%2Fvar%2Ffolders%2F", "%2Ftmp", .urlEncoded),
      ("%2Fvar%2Ffolders%2F", "%2Ftmp", .urlEncoded),
    ]
    for (prefix, replacement, variant) in entries {
      out.append(
        .init(
          pattern: Array(prefix.utf8),
          replacement: Array(replacement.utf8),
          kind: .macOSTempFolderPrefix(variant)
        ))
    }
  }

  private static func matchStandaloneMacOSTempFolder(_ path: String) -> String.Index? {
    let bytes = Array(path.utf8)
    let prefixes = [
      Array("/private/var/folders/".utf8),
      Array("/var/folders/".utf8),
    ]
    for prefix in prefixes {
      guard bytes.count > prefix.count else { continue }
      var matches = true
      for i in 0..<prefix.count {
        if AhoCorasickAutomaton.foldASCII(bytes[i]) != prefix[i] {
          matches = false
          break
        }
      }
      guard matches else { continue }
      if let endOffset = AhoCorasickAutomaton.matchMacOSTempFolderSuffix(
        in: bytes, from: prefix.count, variant: .raw),
        endOffset == bytes.count || bytes[endOffset] == UInt8(ascii: "/")
      {
        return path.utf8.index(path.utf8.startIndex, offsetBy: endOffset)
      }
    }
    return nil
  }
}

// MARK: - Streaming Chunk Rewriter

/// Chunked UTF-8 stream filter wrapping a ``PathNATRouter`` with an overlap tail buffer
/// and automatic raw binary passthrough.
///
/// Owned by a single stream reader (e.g. one pipe in `HostBridgeProcess.relay`).
public final class PathNATStreamFilter {
  public enum Direction: Sendable {
    case hostToGuest
    case guestToHost
  }

  private let automaton: AhoCorasickAutomaton
  private let tailReserve: Int
  private var pending: [UInt8] = []
  private var previousByte: UInt8? = nil
  private var binaryPassthrough = false

  public init(router: PathNATRouter, direction: Direction) {
    self.automaton = router.automaton(for: direction)
    self.tailReserve = router.tailReserveBytes(for: direction)
  }

  /// Processes an incoming chunk of bytes and returns all bytes safe to emit immediately.
  public func process(_ chunk: Data) -> Data {
    guard !chunk.isEmpty else { return Data() }
    if binaryPassthrough {
      return chunk
    }
    if automaton.isEmpty {
      return chunk
    }

    // Fast binary check on incoming chunk for NUL bytes.
    if chunk.contains(0x00) {
      return enterBinaryPassthrough(appending: chunk)
    }

    pending.append(contentsOf: chunk)

    let (validEnd, isInvalid) = Self.validateUTF8Prefix(pending)
    if isInvalid {
      return enterBinaryPassthrough(appending: nil)
    }
    guard validEnd > 0 else {
      return Data()
    }

    // Newline-bounded fast path: no pattern spans `\n`, so everything through the last `\n`
    // can be flushed immediately with zero holdback latency.
    let newlineSearchStart = max(0, validEnd - tailReserve)
    if let lastNL = Self.lastNewlineIndex(in: pending, range: newlineSearchStart..<validEnd) {
      let flushEnd = lastNL + 1
      let slice = Array(pending[0..<flushEnd])
      let emitted = automaton.rewriteAll(slice, previousByte: previousByte) ?? slice
      previousByte = 0x0A
      pending.removeFirst(flushEnd)
      return Data(emitted)
    }

    // No newline near the end: if we have not exceeded the overlap tail reserve, keep buffering.
    if validEnd <= tailReserve {
      return Data()
    }

    // Long single line without `\n`: scan full valid prefix and emit everything guaranteed
    // independent of future bytes (exact Leftmost-Longest prefix flush).
    let safeStartLimit = validEnd - tailReserve
    let validSlice = validEnd == pending.count ? pending : Array(pending[0..<validEnd])
    let (emitted, consumed) = automaton.rewriteSafePrefix(
      validSlice,
      safeStartLimit: safeStartLimit,
      previousByte: previousByte
    )
    if consumed > 0 {
      previousByte = pending[consumed - 1]
      pending.removeFirst(consumed)
    }
    return Data(emitted)
  }

  /// Flushes any remaining buffered tail bytes at stream EOF.
  public func finish() -> Data {
    guard !pending.isEmpty else { return Data() }
    if binaryPassthrough || automaton.isEmpty {
      let raw = Data(pending)
      pending.removeAll(keepingCapacity: false)
      return raw
    }
    let (validEnd, isInvalid) = Self.validateUTF8Prefix(pending)
    if isInvalid || validEnd != pending.count {
      binaryPassthrough = true
      let raw = Data(pending)
      pending.removeAll(keepingCapacity: false)
      return raw
    }
    let rewritten = automaton.rewriteAll(pending, previousByte: previousByte) ?? pending
    previousByte = pending.last
    pending.removeAll(keepingCapacity: false)
    return Data(rewritten)
  }

  private func enterBinaryPassthrough(appending chunk: Data?) -> Data {
    binaryPassthrough = true
    var out = Data()
    out.reserveCapacity(pending.count + (chunk?.count ?? 0))
    if !pending.isEmpty {
      out.append(contentsOf: pending)
      pending.removeAll(keepingCapacity: false)
    }
    if let chunk {
      out.append(chunk)
    }
    return out
  }

  private static func lastNewlineIndex(in bytes: [UInt8], range: Range<Int>) -> Int? {
    guard !range.isEmpty else { return nil }
    var i = range.upperBound - 1
    while i >= range.lowerBound {
      if bytes[i] == 0x0A { return i }
      i -= 1
    }
    return nil
  }

  /// RFC 3629 UTF-8 validation that distinguishes hard invalid bytes (including NUL)
  /// from an incomplete 1–3 byte multi-byte sequence split at the end of a chunk.
  private static func validateUTF8Prefix(_ bytes: [UInt8]) -> (validEnd: Int, isInvalid: Bool) {
    let count = bytes.count
    var i = 0
    while i < count {
      let b0 = bytes[i]
      if b0 == 0x00 {
        return (0, true)
      }
      if b0 < 0x80 {
        i += 1
      } else if b0 >= 0xC2 && b0 <= 0xDF {
        if i + 1 >= count { return (i, false) }
        if (bytes[i + 1] & 0xC0) != 0x80 { return (0, true) }
        i += 2
      } else if b0 >= 0xE0 && b0 <= 0xEF {
        if i + 1 >= count { return (i, false) }
        let b1 = bytes[i + 1]
        if b0 == 0xE0 {
          if b1 < 0xA0 || b1 > 0xBF { return (0, true) }
        } else if b0 == 0xED {
          if b1 < 0x80 || b1 > 0x9F { return (0, true) }
        } else if (b1 & 0xC0) != 0x80 {
          return (0, true)
        }
        if i + 2 >= count { return (i, false) }
        if (bytes[i + 2] & 0xC0) != 0x80 { return (0, true) }
        i += 3
      } else if b0 >= 0xF0 && b0 <= 0xF4 {
        if i + 1 >= count { return (i, false) }
        let b1 = bytes[i + 1]
        if b0 == 0xF0 {
          if b1 < 0x90 || b1 > 0xBF { return (0, true) }
        } else if b0 == 0xF4 {
          if b1 < 0x80 || b1 > 0x8F { return (0, true) }
        } else if (b1 & 0xC0) != 0x80 {
          return (0, true)
        }
        if i + 2 >= count { return (i, false) }
        if (bytes[i + 2] & 0xC0) != 0x80 { return (0, true) }
        if i + 3 >= count { return (i, false) }
        if (bytes[i + 3] & 0xC0) != 0x80 { return (0, true) }
        i += 4
      } else {
        return (0, true)
      }
    }
    return (count, false)
  }
}

// MARK: - Data Plane 1: Segment-Aware Compressed Radix Trie

fileprivate struct SegmentRadixTrie: Sendable {
  private struct Node: Sendable {
    var edge: [String]
    var replacement: String?
    var children: [String: Int]
  }

  private let caseInsensitive: Bool
  private var nodes: [Node]

  init(caseInsensitive: Bool) {
    self.caseInsensitive = caseInsensitive
    self.nodes = [Node(edge: [], replacement: nil, children: [:])]
  }

  mutating func insert(prefix: String, replacement: String) {
    let rawSegments = prefix.split(separator: "/", omittingEmptySubsequences: true)
    guard !rawSegments.isEmpty else { return }
    let segments = rawSegments.map { normalizeKey(String($0)) }

    var curr = 0
    var segIdx = 0
    while segIdx < segments.count {
      let first = segments[segIdx]
      guard let childIdx = nodes[curr].children[first] else {
        let leafIdx = nodes.count
        nodes.append(
          Node(edge: Array(segments[segIdx...]), replacement: replacement, children: [:]))
        nodes[curr].children[first] = leafIdx
        return
      }

      let childEdge = nodes[childIdx].edge
      var common = 0
      while common < childEdge.count && segIdx + common < segments.count
        && childEdge[common] == segments[segIdx + common]
      {
        common += 1
      }

      if common == childEdge.count {
        curr = childIdx
        segIdx += common
      } else {
        let splitIdx = nodes.count
        var splitNode = Node(
          edge: Array(childEdge[..<common]), replacement: nil, children: [:])
        let remainingChildEdge = Array(childEdge[common...])
        nodes[childIdx].edge = remainingChildEdge
        splitNode.children[remainingChildEdge[0]] = childIdx
        nodes.append(splitNode)
        nodes[curr].children[first] = splitIdx

        if segIdx + common == segments.count {
          nodes[splitIdx].replacement = replacement
          return
        } else {
          let leafIdx = nodes.count
          let remainingNew = Array(segments[(segIdx + common)...])
          nodes.append(Node(edge: remainingNew, replacement: replacement, children: [:]))
          nodes[splitIdx].children[remainingNew[0]] = leafIdx
          return
        }
      }
    }

    if nodes[curr].replacement == nil {
      nodes[curr].replacement = replacement
    }
  }

  func longestPrefixMatch(_ path: String) -> (replacement: String, endIndex: String.Index)? {
    let utf8 = path.utf8
    guard let firstByte = utf8.first, firstByte == UInt8(ascii: "/") else { return nil }

    var curr = 0
    var edgeOffset = 0
    var best: (replacement: String, endIndex: String.Index)? = nil

    var idx = utf8.index(after: utf8.startIndex)
    while idx < utf8.endIndex {
      let segStart = idx
      while idx < utf8.endIndex && utf8[idx] != UInt8(ascii: "/") {
        idx = utf8.index(after: idx)
      }
      let segEnd = idx
      if segStart == segEnd {
        break
      }
      let segment = String(path[segStart..<segEnd])
      let key = normalizeKey(segment)

      if edgeOffset == nodes[curr].edge.count {
        guard let nextNode = nodes[curr].children[key] else { break }
        curr = nextNode
        edgeOffset = 1
      } else {
        guard nodes[curr].edge[edgeOffset] == key else { break }
        edgeOffset += 1
      }

      if edgeOffset == nodes[curr].edge.count, let replacement = nodes[curr].replacement {
        best = (replacement: replacement, endIndex: segEnd)
      }

      if idx < utf8.endIndex {
        idx = utf8.index(after: idx)
      }
    }

    return best
  }

  @inline(__always)
  private func normalizeKey(_ segment: String) -> String {
    guard caseInsensitive else { return segment }
    var bytes = Array(segment.utf8)
    var changed = false
    for i in bytes.indices {
      let b = bytes[i]
      if b >= 0x41 && b <= 0x5A {
        bytes[i] = b | 0x20
        changed = true
      }
    }
    return changed ? String(decoding: bytes, as: UTF8.self) : segment
  }
}

// MARK: - Data Plane 2: Flattened UTF-8 Aho-Corasick DFA (Leftmost-Longest)

fileprivate struct AhoCorasickAutomaton: Sendable {
  enum EncodingVariant: Sendable {
    case raw
    case jsonEscaped
    case unicodeEscaped
    case urlEncoded
  }

  enum PatternKind: Sendable {
    case path(EncodingVariant)
    case hostname
    case macOSTempFolderPrefix(EncodingVariant)
  }

  struct PatternSpec: Sendable {
    let pattern: [UInt8]
    let replacement: [UInt8]
    let kind: PatternKind
  }

  private struct CompiledPattern: Sendable {
    let length: Int
    let replacement: [UInt8]
    let kind: PatternKind
  }

  private struct CandidateMatch {
    let start: Int
    let end: Int
    let patternIndex: Int
  }

  /// Max bytes of a macOS temp folder match (e.g. `\u002fprivate\u002fvar\u002ffolders\u002f<24>\u002f<64>\u002fT`).
  static let maxMacOSTempFolderMatchBytes = 152
  private static let maxTempSeg1Bytes = 24
  private static let maxTempSeg2Bytes = 64

  let isEmpty: Bool
  let maxPatternBytes: Int

  private let byteClasses: [UInt8]
  private let stride: Int
  private let transitions: [Int32]
  private let output: [Int32]
  private let dictLink: [Int32]
  private let firstOutputState: [Int32]
  private let patterns: [CompiledPattern]

  init(specs: [PatternSpec]) {
    // Deduplicate by folded pattern bytes (first specification wins).
    var uniqueSpecs: [(folded: [UInt8], spec: PatternSpec)] = []
    var seen = Set<[UInt8]>()
    for spec in specs where !spec.pattern.isEmpty {
      let folded = spec.pattern.map(Self.foldASCII)
      if seen.insert(folded).inserted {
        uniqueSpecs.append((folded: folded, spec: spec))
      }
    }

    guard !uniqueSpecs.isEmpty else {
      self.isEmpty = true
      self.maxPatternBytes = 0
      self.byteClasses = []
      self.stride = 0
      self.transitions = []
      self.output = []
      self.dictLink = []
      self.firstOutputState = []
      self.patterns = []
      return
    }

    // Build byte-equivalence class map so DFA width equals distinct pattern bytes + 1.
    var classes = [UInt8](repeating: 0, count: 256)
    var nextClass: UInt8 = 1
    for entry in uniqueSpecs {
      for b in entry.folded {
        if classes[Int(b)] == 0 {
          classes[Int(b)] = nextClass
          nextClass &+= 1
        }
      }
    }
    // Mirror ASCII lowercase classes onto uppercase bytes so scan needs zero case-folding branches.
    for upper in 0x41...0x5A {
      classes[upper] = classes[upper | 0x20]
    }
    let stride = Int(nextClass)

    // Phase 1: Build trie with flat transition table.
    var transitions = [Int32](repeating: -1, count: stride)
    var output: [Int32] = [-1]
    var compiledPatterns: [CompiledPattern] = []
    compiledPatterns.reserveCapacity(uniqueSpecs.count)
    var maxLen = 0

    for (index, entry) in uniqueSpecs.enumerated() {
      var state = 0
      for b in entry.folded {
        let cls = Int(classes[Int(b)])
        let edgeIdx = state * stride + cls
        let next = transitions[edgeIdx]
        if next == -1 {
          let newState = Int32(output.count)
          transitions[edgeIdx] = newState
          transitions.append(contentsOf: repeatElement(-1, count: stride))
          output.append(-1)
          state = Int(newState)
        } else {
          state = Int(next)
        }
      }
      output[state] = Int32(index)
      let len = entry.folded.count
      if len > maxLen { maxLen = len }
      compiledPatterns.append(
        CompiledPattern(
          length: len,
          replacement: entry.spec.replacement,
          kind: entry.spec.kind
        ))
    }

    // Phase 2: BFS failure links + DFA transition completion + compressed dictionary links.
    let nodeCount = output.count
    var fail = [Int32](repeating: 0, count: nodeCount)
    var dictLink = [Int32](repeating: -1, count: nodeCount)
    var queue: [Int] = []
    queue.reserveCapacity(nodeCount)

    for cls in 0..<stride {
      let edgeIdx = cls
      let child = transitions[edgeIdx]
      if child == -1 {
        transitions[edgeIdx] = 0
      } else {
        fail[Int(child)] = 0
        queue.append(Int(child))
      }
    }

    var head = 0
    while head < queue.count {
      let u = queue[head]
      head += 1
      let f = Int(fail[u])
      dictLink[u] = output[f] >= 0 ? Int32(f) : dictLink[f]

      let uBase = u * stride
      let fBase = f * stride
      for cls in 0..<stride {
        let v = transitions[uBase + cls]
        if v != -1 {
          fail[Int(v)] = transitions[fBase + cls]
          queue.append(Int(v))
        } else {
          transitions[uBase + cls] = transitions[fBase + cls]
        }
      }
    }

    var firstOutput = [Int32](repeating: -1, count: nodeCount)
    for u in 0..<nodeCount {
      firstOutput[u] = output[u] >= 0 ? Int32(u) : dictLink[u]
    }

    self.isEmpty = false
    self.maxPatternBytes = maxLen
    self.byteClasses = classes
    self.stride = stride
    self.transitions = transitions
    self.output = output
    self.dictLink = dictLink
    self.firstOutputState = firstOutput
    self.patterns = compiledPatterns
  }

  /// Rewrites all matches in `bytes`. Returns `nil` if zero replacements were made.
  func rewriteAll(_ bytes: [UInt8], previousByte: UInt8?) -> [UInt8]? {
    guard !isEmpty, !bytes.isEmpty else { return nil }
    let matches = findCandidateMatches(in: bytes, previousByte: previousByte)
    guard !matches.isEmpty else { return nil }

    let sorted = sortLeftmostLongest(matches)
    var out: [UInt8] = []
    out.reserveCapacity(bytes.count)
    var cursor = 0
    for match in sorted {
      if match.start < cursor { continue }
      if match.start > cursor {
        out.append(contentsOf: bytes[cursor..<match.start])
      }
      out.append(contentsOf: patterns[match.patternIndex].replacement)
      cursor = match.end
    }
    if cursor < bytes.count {
      out.append(contentsOf: bytes[cursor..<bytes.count])
    }
    return out
  }

  /// Streaming prefix rewriter: emits all bytes guaranteed to be independent of future input
  /// (every selected Leftmost-Longest match starting strictly before `safeStartLimit`, plus
  /// all unmatched bytes up to `safeStartLimit` aligned to a UTF-8 codepoint boundary).
  func rewriteSafePrefix(
    _ bytes: [UInt8],
    safeStartLimit: Int,
    previousByte: UInt8?
  ) -> (emitted: [UInt8], consumed: Int) {
    guard safeStartLimit > 0 else { return ([], 0) }
    let alignedLimit = utf8BoundaryAtOrBefore(bytes, index: safeStartLimit)
    guard alignedLimit > 0 else { return ([], 0) }

    let matches = findCandidateMatches(in: bytes, previousByte: previousByte)
    if matches.isEmpty {
      return (Array(bytes[0..<alignedLimit]), alignedLimit)
    }

    let sorted = sortLeftmostLongest(matches)
    var out: [UInt8] = []
    out.reserveCapacity(alignedLimit)
    var cursor = 0
    for match in sorted {
      if match.start < cursor { continue }
      if match.start >= alignedLimit { break }
      if match.start > cursor {
        out.append(contentsOf: bytes[cursor..<match.start])
      }
      out.append(contentsOf: patterns[match.patternIndex].replacement)
      cursor = match.end
    }

    if cursor < alignedLimit {
      out.append(contentsOf: bytes[cursor..<alignedLimit])
      return (out, alignedLimit)
    }
    return (out, cursor)
  }

  private func findCandidateMatches(in bytes: [UInt8], previousByte: UInt8?) -> [CandidateMatch] {
    var matches: [CandidateMatch] = []
    var state = 0
    let count = bytes.count

    for pos in 0..<count {
      let cls = Int(byteClasses[Int(bytes[pos])])
      state = Int(transitions[state * stride + cls])
      var outState = firstOutputState[state]
      while outState >= 0 {
        let patIdx = Int(output[Int(outState)])
        let pat = patterns[patIdx]
        let start = pos + 1 - pat.length
        let end = pos + 1
        switch pat.kind {
        case .path(let variant):
          if Self.isPathRightBoundary(bytes, at: end, variant: variant) {
            matches.append(CandidateMatch(start: start, end: end, patternIndex: patIdx))
          }
        case .hostname:
          let leftOK: Bool
          if start > 0 {
            leftOK = !Self.isHostnameWordByte(bytes[start - 1])
          } else if let prev = previousByte {
            leftOK = !Self.isHostnameWordByte(prev)
          } else {
            leftOK = true
          }
          let rightOK = end >= count || !Self.isHostnameWordByte(bytes[end])
          if leftOK && rightOK {
            matches.append(CandidateMatch(start: start, end: end, patternIndex: patIdx))
          }
        case .macOSTempFolderPrefix(let variant):
          if let tempEnd = Self.matchMacOSTempFolderSuffix(in: bytes, from: end, variant: variant) {
            matches.append(CandidateMatch(start: start, end: tempEnd, patternIndex: patIdx))
          }
        }
        outState = dictLink[Int(outState)]
      }
    }
    return matches
  }

  private func sortLeftmostLongest(_ matches: [CandidateMatch]) -> [CandidateMatch] {
    guard matches.count > 1 else { return matches }
    return matches.sorted { lhs, rhs in
      if lhs.start != rhs.start { return lhs.start < rhs.start }
      if lhs.end != rhs.end { return lhs.end > rhs.end }
      return lhs.patternIndex < rhs.patternIndex
    }
  }

  private func utf8BoundaryAtOrBefore(_ bytes: [UInt8], index: Int) -> Int {
    var i = min(index, bytes.count)
    while i > 0 && i < bytes.count && (bytes[i] & 0xC0) == 0x80 {
      i -= 1
    }
    return i
  }

  @inline(__always)
  static func foldASCII(_ byte: UInt8) -> UInt8 {
    (byte >= 0x41 && byte <= 0x5A) ? (byte | 0x20) : byte
  }

  @inline(__always)
  static func isHostnameWordByte(_ byte: UInt8) -> Bool {
    (byte >= 0x30 && byte <= 0x39)
      || (byte >= 0x41 && byte <= 0x5A)
      || (byte >= 0x61 && byte <= 0x7A)
      || byte == 0x5F
      || byte == 0x2D
  }

  @inline(__always)
  static func isPathRightBoundary(
    _ bytes: [UInt8], at index: Int, variant: EncodingVariant
  ) -> Bool {
    if index >= bytes.count { return true }
    let b = bytes[index]
    switch variant {
    case .raw:
      if b == UInt8(ascii: "/") { return true }
    case .jsonEscaped, .unicodeEscaped:
      if b == UInt8(ascii: "\\") { return true }
    case .urlEncoded:
      if b == UInt8(ascii: "%") || b == UInt8(ascii: "/") { return true }
    }
    if isCommonPathDelimiter(b) { return true }
    if b == UInt8(ascii: ".") {
      let next = index + 1
      if next >= bytes.count { return true }
      let nb = bytes[next]
      return isCommonPathDelimiter(nb) || nb == UInt8(ascii: "/")
    }
    return false
  }

  @inline(__always)
  private static func isCommonPathDelimiter(_ b: UInt8) -> Bool {
    switch b {
    case 0x09, 0x0A, 0x0B, 0x0C, 0x0D, 0x1B, 0x20,
      UInt8(ascii: "\""), UInt8(ascii: "'"), UInt8(ascii: "`"),
      UInt8(ascii: ","), UInt8(ascii: "}"), UInt8(ascii: "]"),
      UInt8(ascii: ")"), UInt8(ascii: ">"), UInt8(ascii: ":"),
      UInt8(ascii: ";"), UInt8(ascii: "?"), UInt8(ascii: "#"),
      UInt8(ascii: "&"), UInt8(ascii: "|"), UInt8(ascii: "="),
      UInt8(ascii: "\\"):
      return true
    default:
      return false
    }
  }

  /// Matches `<seg1><sep><seg2><sep>T` starting immediately after `.../var/folders/<sep>`.
  static func matchMacOSTempFolderSuffix(
    in bytes: [UInt8], from cursor: Int, variant: EncodingVariant
  ) -> Int? {
    guard
      let afterSep1 = findTempSegmentSeparator(
        in: bytes, from: cursor, maxSegmentLen: maxTempSeg1Bytes, variant: variant),
      let afterSep2 = findTempSegmentSeparator(
        in: bytes, from: afterSep1, maxSegmentLen: maxTempSeg2Bytes, variant: variant),
      afterSep2 < bytes.count,
      bytes[afterSep2] == UInt8(ascii: "T") || bytes[afterSep2] == UInt8(ascii: "t")
    else {
      return nil
    }
    let afterT = afterSep2 + 1
    guard isPathRightBoundary(bytes, at: afterT, variant: variant) else { return nil }
    return afterT
  }

  private static func findTempSegmentSeparator(
    in bytes: [UInt8], from start: Int, maxSegmentLen: Int, variant: EncodingVariant
  ) -> Int? {
    let sep = separatorBytes(for: variant)
    let sepLen = sep.count
    let limit = min(bytes.count, start + maxSegmentLen + 1)
    var i = start
    while i < limit {
      if i + sepLen <= bytes.count && matchesSeparator(bytes, at: i, sep: sep) {
        return i > start ? (i + sepLen) : nil
      }
      let b = bytes[i]
      if b <= 0x20 || b == UInt8(ascii: "\"") || b == UInt8(ascii: "'")
        || b == UInt8(ascii: ",") || b == UInt8(ascii: "}") || b == UInt8(ascii: "]")
        || b == UInt8(ascii: ")") || b == UInt8(ascii: "/")
      {
        return nil
      }
      i += 1
    }
    return nil
  }

  private static func separatorBytes(for variant: EncodingVariant) -> [UInt8] {
    switch variant {
    case .raw: [UInt8(ascii: "/")]
    case .jsonEscaped: [UInt8(ascii: "\\"), UInt8(ascii: "/")]
    case .unicodeEscaped: [0x5C, 0x75, 0x30, 0x30, 0x32, 0x66] // \u002f
    case .urlEncoded: [0x25, 0x32, 0x66] // %2f
    }
  }

  @inline(__always)
  private static func matchesSeparator(_ bytes: [UInt8], at index: Int, sep: [UInt8]) -> Bool {
    for j in 0..<sep.count {
      if foldASCII(bytes[index + j]) != sep[j] {
        return false
      }
    }
    return true
  }
}
