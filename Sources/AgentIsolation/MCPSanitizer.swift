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
    aliasHostname: String = GuestHostname.defaultValue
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
      result = replacePath(result, from: "/private" + hostHome, to: containerHomePrefix)
      result = replacePath(result, from: hostHome, to: containerHomePrefix)
    }

    result = Self.redactMacOSTempFolders(result)
    result = replacePath(result, from: "/private/tmp", to: "/tmp")
    result = replacePath(result, from: "/opt/homebrew", to: "/usr/local")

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
    var result = replaceCaseInsensitive(text, target: from, replacement: to)
    let variants: [(String, String)] = [
      ("\\/", "\\/"),
      ("\\u002f", "\\u002f"),
      ("%2F", "%2F"),
    ]
    for (fromSep, toSep) in variants {
      let encodedFrom = from.replacingOccurrences(of: "/", with: fromSep)
      if encodedFrom != from {
        let encodedTo = to.replacingOccurrences(of: "/", with: toSep)
        result = replaceCaseInsensitive(result, target: encodedFrom, replacement: encodedTo)
      }
    }
    return result
  }

  /// Replaces macOS per-user temp paths (`/private/var/folders/xx/<hash>/T` and
  /// `/var/folders/xx/<hash>/T`) with `/tmp` without relying on NSRegularExpression.
  private static func redactMacOSTempFolders(_ text: String) -> String {
    let prefixes: [(prefix: String, sep: String, replacement: String)] = [
      ("/private/var/folders/", "/", "/tmp"),
      ("/var/folders/", "/", "/tmp"),
      ("\\/private\\/var\\/folders\\/", "\\/", "\\/tmp"),
      ("\\/var\\/folders\\/", "\\/", "\\/tmp"),
    ]
    var result = text
    for entry in prefixes {
      result = replaceTempFolderPrefix(
        result, prefix: entry.prefix, sep: entry.sep, replacement: entry.replacement)
    }
    return result
  }

  private static func replaceTempFolderPrefix(
    _ text: String, prefix: String, sep: String, replacement: String
  ) -> String {
    var out = ""
    out.reserveCapacity(text.count)
    var searchStart = text.startIndex
    while let match = text.range(
      of: prefix, options: .caseInsensitive, range: searchStart..<text.endIndex)
    {
      // Expect two path segments followed by `<sep>T` (optionally followed by sep or delimiter).
      var cursor = match.upperBound
      var matchedEnd: String.Index? = nil
      if let sep1 = text.range(of: sep, range: cursor..<text.endIndex),
        sep1.lowerBound > cursor,
        !text[cursor..<sep1.lowerBound].contains(where: { $0.isWhitespace || $0 == "\"" || $0 == "'" })
      {
        cursor = sep1.upperBound
        if let sep2 = text.range(of: sep, range: cursor..<text.endIndex),
          sep2.lowerBound > cursor,
          !text[cursor..<sep2.lowerBound].contains(where: {
            $0.isWhitespace || $0 == "\"" || $0 == "'"
          })
        {
          let afterSep2 = sep2.upperBound
          if afterSep2 < text.endIndex && (text[afterSep2] == "T" || text[afterSep2] == "t") {
            let afterT = text.index(after: afterSep2)
            let boundaryOK =
              afterT == text.endIndex
              || text[afterT...].hasPrefix(sep)
              || text[afterT].isWhitespace
              || text[afterT] == "\""
              || text[afterT] == "'"
              || text[afterT] == ","
              || text[afterT] == "}"
              || text[afterT] == "]"
            if boundaryOK {
              matchedEnd = afterT
            }
          }
        }
      }
      if let matchedEnd {
        out.append(contentsOf: text[searchStart..<match.lowerBound])
        out.append(replacement)
        searchStart = matchedEnd
      } else {
        out.append(contentsOf: text[searchStart..<match.upperBound])
        searchStart = match.upperBound
      }
    }
    out.append(contentsOf: text[searchStart..<text.endIndex])
    return out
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
