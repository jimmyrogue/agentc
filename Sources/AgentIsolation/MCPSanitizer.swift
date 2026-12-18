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

  private let router: PathNATRouter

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
    self.router = PathNATRouter(
      configuration: .init(
        routes: self.pathMappings.map {
          .init(hostPrefix: $0.hostPrefix, guestPrefix: $0.containerPrefix, bidirectional: true)
        },
        hostHomePrefix: self.hostHomePrefix,
        guestHomeFallbackPrefix: self.containerHomePrefix,
        hostHomeBidirectional: false,
        homebrewGuestPrefix: "/usr/local",
        homebrewBidirectional: false,
        redactMacOSTempFolders: true,
        hostnamesToRedact: self.hostnamesToRedact,
        aliasHostname: self.aliasHostname
      )
    )
  }

  /// Rewrites host paths, host home directory, and hostnames in an MCP response payload
  /// before sending it to the container.
  public func sanitizeResponseText(_ text: String) -> String {
    router.sanitizeHostToGuestText(text)
  }

  /// Restores container workspace paths back to host paths in an MCP request payload
  /// before forwarding it to the upstream host MCP server.
  public func restoreRequestText(_ text: String) -> String {
    router.restoreGuestToHostText(text)
  }
}
