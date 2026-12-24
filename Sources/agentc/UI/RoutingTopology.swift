import AgentIsolation
import Foundation

// MARK: - Path NAT Domain Types

enum PathNATCategory: String, Sendable, Equatable {
  case workspace
  case profileHome
  case additionalMount
  case xcodePlugins
  case hostHomeFallback
  case homebrewFallback
  case macTemp
  case hostname
}

enum PathNATMode: String, Sendable, Equatable {
  case bidirectionalMountRW
  case neutralMountRO
  case bidirectionalTextNAT
  case oneWayRedaction
}

struct PathNATRuleDescriptor: Identifiable, Sendable, Equatable {
  let id: String
  let category: PathNATCategory
  let titleZh: String
  let titleEn: String
  let hostPattern: String
  let guestPattern: String
  let mode: PathNATMode
}

enum PathNATRouterBuilder {
  static func buildHostBridgeRouter(
    workspace: URL,
    profileHomeDir: URL,
    mountPathScheme: MountPathScheme,
    additionalHostMounts: [URL],
    hostBinaries: [HostBinaryMapping],
    aliasHostname: String,
    hostHomeDir: URL = MigrationCheck.homeDir,
    hostnamesToRedact: [String] = MCPProxyServer.detectHostnames()
  ) -> (router: PathNATRouter, entries: [PathNATRuleDescriptor]) {
    let containerWsPath = AgentIsolationPathUtils.containerMountPath(
      for: workspace, scheme: mountPathScheme)
    let canonicalWorkspace = workspace.resolvingSymlinksInPath()
    let canonicalProfileHome = profileHomeDir.resolvingSymlinksInPath()

    var routes: [PathNATRouter.PathRoute] = [
      .init(hostPrefix: workspace.path, guestPrefix: containerWsPath),
      .init(hostPrefix: canonicalWorkspace.path, guestPrefix: containerWsPath),
      .init(hostPrefix: profileHomeDir.path, guestPrefix: "/home/agent"),
      .init(hostPrefix: canonicalProfileHome.path, guestPrefix: "/home/agent"),
    ]

    var entries: [PathNATRuleDescriptor] = [
      .init(
        id: "workspace",
        category: .workspace,
        titleZh: "工作区目录",
        titleEn: "Workspace",
        hostPattern: normalizeDisplayPrefix(workspace.path),
        guestPattern: normalizeDisplayPrefix(containerWsPath),
        mode: .bidirectionalMountRW
      ),
      .init(
        id: "profile-home",
        category: .profileHome,
        titleZh: "账号主目录",
        titleEn: "Profile Home",
        hostPattern: normalizeDisplayPrefix(profileHomeDir.path),
        guestPattern: "/home/agent",
        mode: .bidirectionalMountRW
      ),
    ]

    for (index, hostMount) in additionalHostMounts.enumerated() {
      let containerPath = AgentIsolationPathUtils.containerMountPath(
        for: hostMount, scheme: mountPathScheme)
      routes.append(.init(hostPrefix: hostMount.path, guestPrefix: containerPath))
      routes.append(
        .init(hostPrefix: hostMount.resolvingSymlinksInPath().path, guestPrefix: containerPath)
      )
      let label = hostMount.lastPathComponent.isEmpty ? hostMount.path : hostMount.lastPathComponent
      entries.append(
        .init(
          id: "additional-mount-\(index)",
          category: .additionalMount,
          titleZh: "附加挂载 · \(label)",
          titleEn: "Extra Mount · \(label)",
          hostPattern: normalizeDisplayPrefix(hostMount.path),
          guestPattern: normalizeDisplayPrefix(containerPath),
          mode: .bidirectionalMountRW
        )
      )
    }

    for (index, roMount) in HostBridgeBroker.implicitReadOnlyMounts(
      for: hostBinaries, homeDirectory: hostHomeDir
    ).enumerated() {
      routes.append(.init(hostPrefix: roMount.hostPath, guestPrefix: roMount.containerPath))
      entries.append(
        .init(
          id: index == 0 ? "xcode-plugins" : "xcode-plugins-\(index)",
          category: .xcodePlugins,
          titleZh: "Xcode 插件",
          titleEn: "Xcode Plugins",
          hostPattern: normalizeDisplayPrefix(roMount.hostPath),
          guestPattern: normalizeDisplayPrefix(roMount.containerPath),
          mode: .neutralMountRO
        )
      )
    }

    let router = PathNATRouter(
      configuration: .init(
        routes: routes,
        hostHomePrefix: hostHomeDir.path,
        guestHomeFallbackPrefix: "/var/local/host-home",
        hostHomeBidirectional: true,
        homebrewGuestPrefix: "/var/local/host-brew",
        homebrewBidirectional: true,
        redactMacOSTempFolders: true,
        hostnamesToRedact: hostnamesToRedact,
        aliasHostname: aliasHostname
      )
    )

    let normalizedHostHome = normalizeDisplayPrefix(hostHomeDir.path)
    if !normalizedHostHome.isEmpty && normalizedHostHome != "/" {
      entries.append(
        .init(
          id: "host-home-fallback",
          category: .hostHomeFallback,
          titleZh: "未挂载宿主目录",
          titleEn: "Host Home Fallback",
          hostPattern: normalizedHostHome,
          guestPattern: "/var/local/host-home",
          mode: .bidirectionalTextNAT
        )
      )
    }

    entries.append(
      .init(
        id: "homebrew-fallback",
        category: .homebrewFallback,
        titleZh: "Homebrew 前缀",
        titleEn: "Homebrew Prefix",
        hostPattern: "/opt/homebrew",
        guestPattern: "/var/local/host-brew",
        mode: .bidirectionalTextNAT
      )
    )

    entries.append(
      .init(
        id: "macos-temp",
        category: .macTemp,
        titleZh: "macOS 临时目录",
        titleEn: "macOS Temp Folders",
        hostPattern: "/var/folders/.../T",
        guestPattern: "/tmp",
        mode: .oneWayRedaction
      )
    )

    if !router.configuration.hostnamesToRedact.isEmpty {
      entries.append(
        .init(
          id: "hostnames",
          category: .hostname,
          titleZh: "宿主机名脱敏",
          titleEn: "Hostname Redaction",
          hostPattern: router.configuration.hostnamesToRedact.joined(separator: ", "),
          guestPattern: aliasHostname,
          mode: .oneWayRedaction
        )
      )
    }

    return (router, entries)
  }

  private static func normalizeDisplayPrefix(_ path: String) -> String {
    var result = path
    while result.count > 1 && result.hasSuffix("/") {
      result.removeLast()
    }
    return result
  }
}

// MARK: - Path NAT Simulation Types

enum PathNATSimulationDirection: String, CaseIterable, Identifiable, Sendable, Equatable {
  case hostToGuest
  case guestToHost

  var id: String { rawValue }
}

struct PathNATSimulationResult: Sendable, Equatable {
  let direction: PathNATSimulationDirection
  let input: String
  let pathOutput: String
  let textOutput: String
  let changed: Bool
  let matchedRuleIDs: [String]
}

// MARK: - Network Routing Domain Types

enum NetworkRouteHealth: String, Sendable, Equatable {
  case healthy
  case blockedDirectNAT
  case regionMismatch
  case unsupportedRegion
  case unverified
  case directUnbound
}

/// Who resolves names for a sandbox.
enum NetworkRouteDNS: Sendable, Equatable {
  case doh
  /// DoH because the exit blocks plain DNS.
  case dohExitBlocksPort53
  case socks5
  case blocked
  case host
}

struct NetworkProfileRouteSnapshot: Identifiable, Sendable, Equatable {
  var id: String { profileName }
  let profileName: String
  let isActiveProfile: Bool
  let proxyEnabled: Bool
  let customSocks5: String?
  let primaryNodeName: String?
  let landingNodeLabel: String?
  let usesDoH443: Bool
  let dns: NetworkRouteDNS
  let exitIP: String?
  let exitCountryCode: String?
  let exitCity: String?
  let exitTimezone: String?
  let boundCountryCode: String?
  let guestHostname: String
  let guestIP: String
  let health: NetworkRouteHealth
  let quotaProxied: Bool
  let oauthHardened: Bool
  let runningSessions: Int
  let loggedInAgents: [String]
}

struct RoutingSnapshot: Sendable, Equatable {
  let workspacePath: String
  let workspaceName: String
  let activeProfileName: String
  let mountPathScheme: MountPathScheme
  let hasAbsoluteWorktreePointer: Bool
  let hostBridgeEnabled: Bool
  let socks5Active: Bool
  let globalProxyEnabled: Bool
  let networkRoutes: [NetworkProfileRouteSnapshot]
  let pathEntries: [PathNATRuleDescriptor]
  let pathRouter: PathNATRouter
}

// MARK: - Topology Builders

enum RoutingTopologyBuilder {
  static func buildNetworkRoutes(
    proxyConfig: VMProxyConfig,
    customSocks5: String?,
    activeProfileName: String,
    profiles: [(name: String, identity: ProfileIdentity, loggedInAgents: [String], runningSessions: Int)]
  ) -> [NetworkProfileRouteSnapshot] {
    let trimmedCustomSocks = customSocks5?.trimmingCharacters(in: .whitespacesAndNewlines)
    let normalizedCustomSocks = (trimmedCustomSocks?.isEmpty == false) ? redactProxyURL(trimmedCustomSocks!) : nil
    let hasCustomSocks = normalizedCustomSocks != nil
    let globalProxyActive = proxyConfig.enabled && !proxyConfig.nodes.isEmpty

    return profiles.map { item in
      let resolved = proxyConfig.resolved(for: item.identity)
      let geo = globalProxyActive ? proxyConfig.cachedGeo(for: item.identity) : nil

      let boundCC = item.identity.boundCountryCode?
        .trimmingCharacters(in: .whitespacesAndNewlines)
        .uppercased()
      let effectiveBoundCC = (boundCC?.isEmpty == false) ? boundCC : nil

      let exitCCRaw = geo?.countryCode?
        .trimmingCharacters(in: .whitespacesAndNewlines)
        .uppercased()
      let effectiveExitCC = (exitCCRaw?.isEmpty == false) ? exitCCRaw : nil

      let primaryNodeName: String?
      if globalProxyActive {
        primaryNodeName = resolved.selectedNode ?? resolved.nodes.first?.name
      } else {
        primaryNodeName = nil
      }

      let landingNodeLabel: String?
      if globalProxyActive,
        let rawLanding = resolved.landingProxy?.trimmingCharacters(in: .whitespacesAndNewlines),
        !rawLanding.isEmpty
      {
        landingNodeLabel = formatEndpointLabel(rawLanding)
      } else {
        landingNodeLabel = nil
      }

      let proxyActive = globalProxyActive || hasCustomSocks
      let usesDoH443 = !hasCustomSocks && globalProxyActive
      let quotaProxied = globalProxyActive
      let oauthHardened = globalProxyActive

      let health: NetworkRouteHealth
      if !proxyActive {
        health = effectiveBoundCC != nil ? .blockedDirectNAT : .directUnbound
      } else if let exitCC = effectiveExitCC, ProxySidecar.unsupportedRegionCodes.contains(exitCC) {
        health = .unsupportedRegion
      } else if let bound = effectiveBoundCC, let exitCC = effectiveExitCC, bound != exitCC {
        health = .regionMismatch
      } else if effectiveExitCC == nil {
        health = .unverified
      } else {
        health = .healthy
      }

      let dns: NetworkRouteDNS
      if usesDoH443 {
        dns = geo?.landingBlocksDNS53 == true ? .dohExitBlocksPort53 : .doh
      } else if hasCustomSocks {
        dns = .socks5
      } else if health == .blockedDirectNAT {
        dns = .blocked
      } else {
        dns = .host
      }

      let exitTimezone: String?
      if let tz = geo?.timezone, !tz.isEmpty {
        exitTimezone = tz
      } else if let boundTZ = item.identity.boundTimezone, !boundTZ.isEmpty {
        exitTimezone = boundTZ
      } else {
        exitTimezone = nil
      }

      return NetworkProfileRouteSnapshot(
        profileName: item.name,
        isActiveProfile: item.name == activeProfileName,
        proxyEnabled: proxyActive,
        customSocks5: normalizedCustomSocks,
        primaryNodeName: primaryNodeName,
        landingNodeLabel: landingNodeLabel,
        usesDoH443: usesDoH443,
        dns: dns,
        exitIP: geo?.exitIP,
        exitCountryCode: effectiveExitCC,
        exitCity: geo?.city,
        exitTimezone: exitTimezone,
        boundCountryCode: effectiveBoundCC,
        guestHostname: item.identity.defaultHostname,
        guestIP: formatIPv4(item.identity.guestIP),
        health: health,
        quotaProxied: quotaProxied,
        oauthHardened: oauthHardened,
        runningSessions: item.runningSessions,
        loggedInAgents: item.loggedInAgents
      )
    }
  }

  static func simulatePathNAT(
    router: PathNATRouter,
    entries: [PathNATRuleDescriptor],
    input: String,
    direction: PathNATSimulationDirection
  ) -> PathNATSimulationResult {
    let pathOutput: String
    let textOutput: String
    switch direction {
    case .hostToGuest:
      pathOutput = router.translateHostPath(input)
      textOutput = router.sanitizeHostToGuestText(input)
    case .guestToHost:
      pathOutput = router.translateGuestPath(input)
      textOutput = router.restoreGuestToHostText(input)
    }

    let changed = (pathOutput != input) || (textOutput != input)
    guard changed else {
      return PathNATSimulationResult(
        direction: direction,
        input: input,
        pathOutput: pathOutput,
        textOutput: textOutput,
        changed: false,
        matchedRuleIDs: []
      )
    }

    var matched: [String] = []
    for entry in entries {
      switch entry.category {
      case .workspace, .profileHome, .additionalMount, .xcodePlugins,
        .hostHomeFallback, .homebrewFallback:
        if didPathRuleMatch(
          entry: entry,
          direction: direction,
          input: input,
          pathOutput: pathOutput,
          textOutput: textOutput
        ) {
          matched.append(entry.id)
        }

      case .macTemp:
        if direction == .hostToGuest,
          didMacTempMatch(input: input, pathOutput: pathOutput, textOutput: textOutput)
        {
          matched.append(entry.id)
        }

      case .hostname:
        if direction == .hostToGuest,
          didHostnameMatch(
            hostnames: router.configuration.hostnamesToRedact,
            aliasHostname: router.configuration.aliasHostname,
            input: input,
            textOutput: textOutput
          )
        {
          matched.append(entry.id)
        }
      }
    }

    return PathNATSimulationResult(
      direction: direction,
      input: input,
      pathOutput: pathOutput,
      textOutput: textOutput,
      changed: true,
      matchedRuleIDs: matched
    )
  }

  static func resolveAdditionalMountURLs(
    rawMounts: [String],
    workspaceURL: URL,
    homeDir: URL = MigrationCheck.homeDir
  ) -> [URL] {
    rawMounts.compactMap { raw -> URL? in
      let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !trimmed.isEmpty else { return nil }
      let expanded: String
      if trimmed == "~" {
        expanded = homeDir.path
      } else if trimmed.hasPrefix("~/") {
        expanded = homeDir.appendingPathComponent(String(trimmed.dropFirst(2))).path
      } else {
        expanded = trimmed
      }
      let combined = expanded.hasPrefix("/") ? expanded : workspaceURL.appendingPathComponent(expanded).path
      var parts: [Substring] = []
      for part in combined.split(separator: "/", omittingEmptySubsequences: true) {
        if part == "." { continue }
        if part == ".." {
          if !parts.isEmpty { parts.removeLast() }
        } else {
          parts.append(part)
        }
      }
      let normalized = parts.isEmpty ? "/" : "/" + parts.joined(separator: "/")
      return URL(fileURLWithPath: normalized)
    }
  }

  static func formatIPv4(_ ip: UInt32) -> String {
    "\((ip >> 24) & 0xff).\((ip >> 16) & 0xff).\((ip >> 8) & 0xff).\(ip & 0xff)"
  }

  static func formatEndpointLabel(_ raw: String) -> String {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    if let comps = URLComponents(string: trimmed.contains("://") ? trimmed : "socks5://\(trimmed)"),
      let host = comps.host, !host.isEmpty
    {
      if let port = comps.port {
        return "\(host):\(port)"
      }
      return host
    }
    return redactProxyURL(trimmed)
  }

  static func redactProxyURL(_ raw: String) -> String {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard var comps = URLComponents(string: trimmed) else {
      if let atIndex = trimmed.lastIndex(of: "@") {
        return String(trimmed[trimmed.index(after: atIndex)...])
      }
      return trimmed
    }
    if comps.user != nil || comps.password != nil {
      comps.user = nil
      comps.password = nil
    }
    return comps.string ?? trimmed
  }

  // MARK: - Simulation Rule Attribution Helpers

  private static func didPathRuleMatch(
    entry: PathNATRuleDescriptor,
    direction: PathNATSimulationDirection,
    input: String,
    pathOutput: String,
    textOutput: String
  ) -> Bool {
    guard entry.hostPattern != entry.guestPattern else { return false }
    let fromPrefix = direction == .hostToGuest ? entry.hostPattern : entry.guestPattern
    let toPrefix = direction == .hostToGuest ? entry.guestPattern : entry.hostPattern
    guard !fromPrefix.isEmpty, !toPrefix.isEmpty else { return false }

    let caseInsensitiveSource = (direction == .hostToGuest)
    let fromPresent =
      containsVariant(in: input, prefix: fromPrefix, caseInsensitive: caseInsensitiveSource)
      || (direction == .hostToGuest
        && containsVariant(
          in: input, prefix: "/private" + fromPrefix, caseInsensitive: true))
    guard fromPresent else { return false }

    let inputToCount = countVariantOccurrences(in: input, prefix: toPrefix, caseInsensitive: false)
    let pathToCount = countVariantOccurrences(in: pathOutput, prefix: toPrefix, caseInsensitive: false)
    let textToCount = countVariantOccurrences(in: textOutput, prefix: toPrefix, caseInsensitive: false)
    return pathToCount > inputToCount || textToCount > inputToCount
  }

  private static func didMacTempMatch(input: String, pathOutput: String, textOutput: String) -> Bool {
    let markers = ["/var/folders/", "/private/tmp", #"\/var\/folders\/"#, #"\/private\/tmp"#]
    let lowerInput = input.lowercased()
    let hasMarker = markers.contains { lowerInput.contains($0) }
    guard hasMarker else { return false }
    let inTmp = countVariantOccurrences(in: input, prefix: "/tmp", caseInsensitive: false)
    let outPathTmp = countVariantOccurrences(in: pathOutput, prefix: "/tmp", caseInsensitive: false)
    let outTextTmp = countVariantOccurrences(in: textOutput, prefix: "/tmp", caseInsensitive: false)
    return outPathTmp > inTmp || outTextTmp > inTmp
  }

  private static func didHostnameMatch(
    hostnames: [String],
    aliasHostname: String,
    input: String,
    textOutput: String
  ) -> Bool {
    guard !hostnames.isEmpty, !aliasHostname.isEmpty else { return false }
    let lowerIn = input.lowercased()
    let lowerOut = textOutput.lowercased()
    for host in hostnames {
      let needle = host.lowercased()
      guard !needle.isEmpty else { continue }
      let inCount = countOccurrences(of: needle, in: lowerIn)
      if inCount > 0 && countOccurrences(of: needle, in: lowerOut) < inCount {
        return true
      }
    }
    return false
  }

  private static func containsVariant(in text: String, prefix: String, caseInsensitive: Bool) -> Bool {
    let escaped = prefix.replacingOccurrences(of: "/", with: #"\/"#)
    if caseInsensitive {
      let hay = text.lowercased()
      return hay.contains(prefix.lowercased()) || hay.contains(escaped.lowercased())
    }
    return text.contains(prefix) || text.contains(escaped)
  }

  private static func countVariantOccurrences(in text: String, prefix: String, caseInsensitive: Bool) -> Int {
    let escaped = prefix.replacingOccurrences(of: "/", with: #"\/"#)
    if caseInsensitive {
      let hay = text.lowercased()
      return countOccurrences(of: prefix.lowercased(), in: hay)
        + countOccurrences(of: escaped.lowercased(), in: hay)
    }
    return countOccurrences(of: prefix, in: text) + countOccurrences(of: escaped, in: text)
  }

  private static func countOccurrences(of needle: String, in haystack: String) -> Int {
    guard !needle.isEmpty else { return 0 }
    var count = 0
    var start = haystack.startIndex
    while start < haystack.endIndex,
      let range = haystack.range(of: needle, range: start..<haystack.endIndex)
    {
      count += 1
      start = range.upperBound
    }
    return count
  }
}
