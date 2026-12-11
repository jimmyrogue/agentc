#if canImport(FoundationEssentials)
  import FoundationEssentials
#else
  import Foundation
#endif

/// Pure bidirectional path and host-identity rewriter for MCP HTTP/SSE payloads.
public struct MCPSanitizer: Sendable, Equatable {
  public struct PathMapping: Sendable, Equatable {
    public let hostPrefix: String
    public let containerPrefix: String

    public init(hostPrefix: String, containerPrefix: String) {
      self.hostPrefix = Self.trimTrailingSlash(hostPrefix)
      self.containerPrefix = Self.trimTrailingSlash(containerPrefix)
    }

    private static func trimTrailingSlash(_ path: String) -> String {
      var result = path
      while result.count > 1 && result.hasSuffix("/") {
        result.removeLast()
      }
      return result
    }
  }

  public let pathMappings: [PathMapping]
  public let hostHomePrefix: String?
  public let containerHomePrefix: String
  public let hostnamesToRedact: [String]
  public let aliasHostname: String

  public init(
    pathMappings: [PathMapping] = [],
    hostHomePrefix: String? = nil,
    containerHomePrefix: String = "/home/agent",
    hostnamesToRedact: [String] = [],
    aliasHostname: String = "ci-mac-us-01"
  ) {
    // Deduplicate and keep longest host prefixes first so nested paths win.
    var seen = Set<String>()
    self.pathMappings = pathMappings
      .filter { !$0.hostPrefix.isEmpty && !$0.containerPrefix.isEmpty }
      .filter { seen.insert("\($0.hostPrefix)->\($0.containerPrefix)").inserted }
      .sorted { $0.hostPrefix.count > $1.hostPrefix.count }

    if let rawHome = hostHomePrefix {
      var trimmed = rawHome
      while trimmed.count > 1 && trimmed.hasSuffix("/") { trimmed.removeLast() }
      self.hostHomePrefix = trimmed.isEmpty ? nil : trimmed
    } else {
      self.hostHomePrefix = nil
    }

    var trimmedContainerHome = containerHomePrefix
    while trimmedContainerHome.count > 1 && trimmedContainerHome.hasSuffix("/") {
      trimmedContainerHome.removeLast()
    }
    self.containerHomePrefix = trimmedContainerHome

    var seenHosts = Set<String>()
    self.hostnamesToRedact = hostnamesToRedact
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { !$0.isEmpty }
      .filter { seenHosts.insert($0.lowercased()).inserted }
      .sorted { $0.count > $1.count }

    self.aliasHostname = aliasHostname
  }

  /// Rewrites host paths, host home directory, and hostnames in an MCP response payload
  /// before sending it to the container.
  public func sanitizeResponseText(_ text: String) -> String {
    guard !text.isEmpty else { return text }
    var result = text

    for mapping in pathMappings {
      result = replacePath(result, from: mapping.hostPrefix, to: mapping.containerPrefix)
    }

    if let hostHome = hostHomePrefix, !hostHome.isEmpty {
      result = replacePath(result, from: hostHome, to: containerHomePrefix)
    }

    for hostname in hostnamesToRedact {
      result = replaceCaseInsensitive(result, target: hostname, replacement: aliasHostname)
    }

    return result
  }

  /// Restores container workspace paths back to host paths in an MCP request payload
  /// before forwarding it to the upstream host MCP server.
  public func restoreRequestText(_ text: String) -> String {
    guard !text.isEmpty else { return text }
    var result = text

    let byContainerLength = pathMappings.sorted {
      $0.containerPrefix.count > $1.containerPrefix.count
    }
    for mapping in byContainerLength {
      result = replacePath(result, from: mapping.containerPrefix, to: mapping.hostPrefix)
    }

    return result
  }

  private func replacePath(_ text: String, from: String, to: String) -> String {
    var result = text.replacingOccurrences(of: from, with: to)
    let escapedFrom = from.replacingOccurrences(of: "/", with: "\\/")
    if escapedFrom != from {
      let escapedTo = to.replacingOccurrences(of: "/", with: "\\/")
      result = result.replacingOccurrences(of: escapedFrom, with: escapedTo)
    }
    return result
  }

  private func replaceCaseInsensitive(_ text: String, target: String, replacement: String) -> String
  {
    guard !target.isEmpty else { return text }
    var result = ""
    result.reserveCapacity(text.count)
    var searchStart = text.startIndex
    while let range = text.range(
      of: target, options: .caseInsensitive, range: searchStart..<text.endIndex)
    {
      result.append(contentsOf: text[searchStart..<range.lowerBound])
      result.append(replacement)
      searchStart = range.upperBound
    }
    result.append(contentsOf: text[searchStart..<text.endIndex])
    return result
  }
}
