import Foundation
import Synchronization

#if canImport(Darwin)
  import Darwin
#elseif canImport(Glibc)
  import Glibc
#elseif canImport(Musl)
  import Musl
#endif

#if os(macOS)
  #if canImport(Security)
    import Security
  #endif
  #if canImport(Network)
    import Network
  #endif
  #if canImport(NetworkExtension)
    import NetworkExtension
  #endif
  #if canImport(SystemExtensions)
    import SystemExtensions
  #endif
#endif

/// Runtime capability report describing whether the current `agentc` binary can
/// activate and drive a macOS `NETransparentProxyProvider` System Extension
/// (Tier 3 local isolation) or must gracefully fall back to Hardened Seatbelt.
struct TransparentProxyCapability: Codable, Sendable, Equatable {
  let isDeveloperIDSigned: Bool
  let hasNetworkExtensionEntitlement: Bool
  let hasSystemExtensionInstallEntitlement: Bool
  let teamIdentifier: String?
  let extensionBundleInstalled: Bool

  init(
    isDeveloperIDSigned: Bool,
    hasNetworkExtensionEntitlement: Bool,
    hasSystemExtensionInstallEntitlement: Bool,
    teamIdentifier: String? = nil,
    extensionBundleInstalled: Bool
  ) {
    self.isDeveloperIDSigned = isDeveloperIDSigned
    self.hasNetworkExtensionEntitlement = hasNetworkExtensionEntitlement
    self.hasSystemExtensionInstallEntitlement = hasSystemExtensionInstallEntitlement
    self.teamIdentifier = teamIdentifier
    self.extensionBundleInstalled = extensionBundleInstalled
  }

  /// True only when every macOS signing, entitlement, and bundle prerequisite
  /// required to load a Transparent Proxy System Extension is satisfied.
  var isAvailable: Bool {
    #if os(macOS)
      isDeveloperIDSigned
        && hasNetworkExtensionEntitlement
        && hasSystemExtensionInstallEntitlement
        && extensionBundleInstalled
    #else
      false
    #endif
  }

  /// Human-readable explanation describing why Tier 3 Transparent Proxy cannot
  /// be activated and why `agentc` is falling back to Hardened Seatbelt.
  /// Returns `nil` when `isAvailable` is `true`.
  var fallbackReason: String? {
    #if !os(macOS)
      return "macOS NetworkExtension transparent proxy is only supported on macOS; falling back to Hardened Seatbelt."
    #else
      if isAvailable { return nil }
      if !isDeveloperIDSigned {
        return
          "Current binary is ad-hoc signed or unsigned (Developer ID Application signing is required for macOS System Extensions); falling back to Hardened Seatbelt."
      }
      var missing: [String] = []
      if !hasSystemExtensionInstallEntitlement {
        missing.append("missing '\(TransparentProxyCoordinator.systemExtensionInstallEntitlementKey)' entitlement")
      }
      if !hasNetworkExtensionEntitlement {
        missing.append(
          "missing '\(TransparentProxyCoordinator.networkExtensionEntitlementKey)' (\(TransparentProxyCoordinator.requiredNetworkExtensionValue)) entitlement"
        )
      }
      if !extensionBundleInstalled {
        missing.append("no .systemextension bundle found under Contents/Library/SystemExtensions/")
      }
      let details = missing.joined(separator: "; ")
      return "macOS Transparent Proxy System Extension unavailable (\(details)); falling back to Hardened Seatbelt."
    #endif
  }
}

/// Active local-session network route shared between the host `agentc` process
/// and the `NETransparentProxyProvider` System Extension via the App Group
/// registry file.
struct SessionRouteRegistration: Codable, Sendable, Equatable {
  let sessionId: String
  let rootPID: pid_t
  let socks5Host: String
  let socks5Port: UInt16
  let profileName: String
  let blockPrivateTargets: Bool
  let blockedDomains: [String]
  let registeredAt: Date

  init(
    sessionId: String,
    rootPID: pid_t,
    socks5Host: String,
    socks5Port: UInt16,
    profileName: String,
    blockPrivateTargets: Bool = true,
    blockedDomains: [String] = [],
    registeredAt: Date = Date()
  ) {
    self.sessionId = sessionId
    self.rootPID = rootPID
    self.socks5Host = socks5Host
    self.socks5Port = socks5Port
    self.profileName = profileName
    self.blockPrivateTargets = blockPrivateTargets
    self.blockedDomains = blockedDomains
    self.registeredAt = registeredAt
  }

  /// Returns `true` if `rawHost` matches any domain entry in `blockedDomains`
  /// (exact match or subdomain suffix match, case-insensitive).
  func isDomainBlocked(_ rawHost: String) -> Bool {
    guard !blockedDomains.isEmpty else { return false }
    let normalized = Self.normalizeHost(rawHost)
    guard !normalized.isEmpty else { return false }
    for rawDomain in blockedDomains {
      let domain = Self.normalizeHost(rawDomain)
      guard !domain.isEmpty else { continue }
      if normalized == domain || normalized.hasSuffix(".\(domain)") {
        return true
      }
    }
    return false
  }

  private static func normalizeHost(_ raw: String) -> String {
    var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    if trimmed.hasPrefix("[") && trimmed.hasSuffix("]") && trimmed.count >= 2 {
      trimmed = String(trimmed.dropFirst().dropLast())
    }
    if trimmed.hasPrefix(".") {
      trimmed = String(trimmed.drop(while: { $0 == "." }))
    }
    while trimmed.hasSuffix(".") {
      trimmed.removeLast()
    }
    return trimmed
  }
}

/// Thread-safe, optionally file-backed registry mapping active `agentc` session
/// root PIDs (and any descendant PID via bounded ancestor-chain resolution) to
/// their `SessionRouteRegistration`.
///
/// The host `agentc` CLI/app writes registrations atomically to the shared App
/// Group JSON file; the `NETransparentProxyProvider` System Extension reads and
/// caches that file on incoming flows so every child process (Electron/Chromium
/// Helper, Renderer, Network Service, MCP servers) inherits its session's proxy
/// route without Seatbelt nesting.
final class TransparentProxyRegistry: Sendable {
  /// Default maximum number of parent hops walked during PID ancestry lookup.
  static let defaultMaxAncestorDepth = 32

  private struct PersistedPayload: Codable {
    var version: Int = 1
    var routes: [SessionRouteRegistration]
  }

  private struct State: Sendable {
    var routesBySessionId: [String: SessionRouteRegistration] = [:]
    var routesByRootPID: [pid_t: SessionRouteRegistration] = [:]
    var lastDiskModificationDate: Date?
  }

  let storageURL: URL?
  private let state = Mutex(State())

  init(storageURL: URL? = nil) {
    self.storageURL = storageURL
    if storageURL != nil {
      try? reloadFromDisk()
    }
  }

  /// Registers or updates a session's transparent-proxy route and persists it
  /// atomically when `storageURL` is configured.
  func register(_ route: SessionRouteRegistration) throws {
    let snapshot: [SessionRouteRegistration] = state.withLock { s in
      if let previous = s.routesBySessionId[route.sessionId], previous.rootPID != route.rootPID {
        if s.routesByRootPID[previous.rootPID]?.sessionId == route.sessionId {
          s.routesByRootPID.removeValue(forKey: previous.rootPID)
        }
      }
      s.routesBySessionId[route.sessionId] = route
      s.routesByRootPID[route.rootPID] = route
      return Array(s.routesBySessionId.values)
    }
    try persistIfConfigured(snapshot)
  }

  /// Removes a session registration by `sessionId`.
  func unregister(sessionId: String) throws {
    let snapshot: [SessionRouteRegistration]? = state.withLock { s in
      guard let removed = s.routesBySessionId.removeValue(forKey: sessionId) else {
        return nil
      }
      if s.routesByRootPID[removed.rootPID]?.sessionId == sessionId {
        s.routesByRootPID.removeValue(forKey: removed.rootPID)
      }
      return Array(s.routesBySessionId.values)
    }
    if let snapshot {
      try persistIfConfigured(snapshot)
    }
  }

  /// Removes any session registration anchored at `rootPID`.
  func unregister(rootPID: pid_t) throws {
    let snapshot: [SessionRouteRegistration]? = state.withLock { s in
      guard let removed = s.routesByRootPID.removeValue(forKey: rootPID) else {
        return nil
      }
      s.routesBySessionId.removeValue(forKey: removed.sessionId)
      return Array(s.routesBySessionId.values)
    }
    if let snapshot {
      try persistIfConfigured(snapshot)
    }
  }

  /// Returns all currently registered session routes.
  func allRoutes() -> [SessionRouteRegistration] {
    refreshFromDiskIfModified()
    return state.withLock { Array($0.routesBySessionId.values) }
  }

  /// Returns the registered route for a specific `sessionId`, if any.
  func route(forSessionId sessionId: String) -> SessionRouteRegistration? {
    refreshFromDiskIfModified()
    return state.withLock { $0.routesBySessionId[sessionId] }
  }

  /// Reloads the registry state from `storageURL` if configured and present on disk.
  func reloadFromDisk() throws {
    guard let url = storageURL else { return }
    let fileManager = FileManager.default
    guard fileManager.fileExists(atPath: url.path) else {
      state.withLock { s in
        s.routesBySessionId.removeAll()
        s.routesByRootPID.removeAll()
        s.lastDiskModificationDate = nil
      }
      return
    }

    let data = try Data(contentsOf: url)
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    let payload = try decoder.decode(PersistedPayload.self, from: data)
    let mtime = (try? fileManager.attributesOfItem(atPath: url.path)[.modificationDate]) as? Date

    state.withLock { s in
      s.routesBySessionId.removeAll(keepingCapacity: true)
      s.routesByRootPID.removeAll(keepingCapacity: true)
      for route in payload.routes {
        s.routesBySessionId[route.sessionId] = route
        s.routesByRootPID[route.rootPID] = route
      }
      s.lastDiskModificationDate = mtime
    }
  }

  /// Resolves the `SessionRouteRegistration` owning `pid` by walking its parent
  /// process chain up to `maxDepth` hops with cycle protection.
  ///
  /// Returns `nil` for processes outside any registered `agentc` session so
  /// unrelated host applications pass through completely untouched.
  func resolveRoute(
    forPID pid: pid_t,
    parentLookup: (pid_t) -> pid_t? = TransparentProxyRegistry.defaultParentPID(of:),
    maxDepth: Int = TransparentProxyRegistry.defaultMaxAncestorDepth
  ) -> SessionRouteRegistration? {
    guard pid > 0, maxDepth > 0 else { return nil }
    refreshFromDiskIfModified()

    let routesByRootPID = state.withLock { $0.routesByRootPID }
    guard !routesByRootPID.isEmpty else { return nil }

    var current = pid
    var visited = Set<pid_t>()
    visited.reserveCapacity(min(maxDepth, 32))

    for _ in 0..<maxDepth {
      if !visited.insert(current).inserted {
        // Cycle detected in parent chain; abort cleanly.
        return nil
      }
      if let matched = routesByRootPID[current] {
        return matched
      }
      if current <= 1 {
        return nil
      }
      guard let parent = parentLookup(current), parent > 0 else {
        return nil
      }
      current = parent
    }
    return nil
  }

  /// Queries the operating system for the parent PID of `pid`.
  /// On macOS uses `proc_pidinfo(PROC_PIDTBSDINFO)` directly without spawning a subprocess.
  static func defaultParentPID(of pid: pid_t) -> pid_t? {
    guard pid > 1 else { return nil }
    #if canImport(Darwin)
      var bsd = proc_bsdinfo()
      let expectedSize = Int32(MemoryLayout<proc_bsdinfo>.stride)
      let actualSize = proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &bsd, expectedSize)
      guard actualSize == expectedSize else { return nil }
      let ppid = pid_t(bsd.pbi_ppid)
      guard ppid > 0, ppid != pid else { return nil }
      return ppid
    #elseif os(Linux)
      guard let statText = try? String(contentsOfFile: "/proc/\(pid)/stat", encoding: .utf8),
        let closeParen = statText.lastIndex(of: ")")
      else {
        return nil
      }
      let fields = statText[statText.index(after: closeParen)...]
        .split(separator: " ", omittingEmptySubsequences: true)
      // After "(comm)", field 0 is process state, field 1 is ppid.
      guard fields.count >= 2, let ppid = pid_t(fields[1]), ppid > 0, ppid != pid else {
        return nil
      }
      return ppid
    #else
      return nil
    #endif
  }

  private func refreshFromDiskIfModified() {
    guard let url = storageURL else { return }
    let fileManager = FileManager.default
    let currentMtime =
      (try? fileManager.attributesOfItem(atPath: url.path)[.modificationDate]) as? Date
    let needsReload = state.withLock { s in
      s.lastDiskModificationDate != currentMtime
    }
    if needsReload {
      try? reloadFromDisk()
    }
  }

  private func persistIfConfigured(_ routes: [SessionRouteRegistration]) throws {
    guard let url = storageURL else { return }
    let fileManager = FileManager.default
    let parentDir = url.deletingLastPathComponent()
    try fileManager.createDirectory(at: parentDir, withIntermediateDirectories: true)

    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    encoder.dateEncodingStrategy = .iso8601
    let payload = PersistedPayload(routes: routes.sorted { $0.sessionId < $1.sessionId })
    let data = try encoder.encode(payload)
    try data.write(to: url, options: [.atomic])

    let mtime = (try? fileManager.attributesOfItem(atPath: url.path)[.modificationDate]) as? Date
    state.withLock { s in
      s.lastDiskModificationDate = mtime
    }
  }
}

/// Coordinates macOS Tier 3 Transparent Proxy (`NETransparentProxyProvider`)
/// capability detection, network rule generation, registry storage location, and
/// automatic fallback selection to Hardened Seatbelt on ad-hoc signed builds.
enum TransparentProxyCoordinator {
  /// Local isolation backend selected for a macOS local session.
  enum IsolationBackend: String, Codable, Sendable, CaseIterable, Equatable {
    /// macOS Seatbelt (`sandbox-exec`) network + privacy fence. Works on ad-hoc builds.
    case seatbelt
    /// macOS `NETransparentProxyProvider` System Extension. Requires Developer ID
    /// signing + NetworkExtension entitlements; avoids Seatbelt nesting for Electron/GUI apps.
    case networkExtension = "network-extension"
  }

  static let networkExtensionEntitlementKey = "com.apple.developer.networking.networkextension"
  static let requiredNetworkExtensionValue = "app-proxy-provider-systemextension"
  static let systemExtensionInstallEntitlementKey = "com.apple.developer.system-extension.install"
  static let appGroupSuffix = "com.agentc.shared"
  static let registryFileName = "transparent-proxy-routes.json"

  /// Resolves the shared JSON registry path used to synchronize active session
  /// routes between `agentc` and the System Extension.
  ///
  /// When a valid App Group container is available (Developer ID signed builds
  /// with `com.apple.security.application-groups`), uses that container; otherwise
  /// falls back to `~/.agentc/run/transparent-proxy-routes.json`.
  static func defaultRegistryURL(teamIdentifier: String? = nil) -> URL {
    #if os(macOS)
      if let teamID = teamIdentifier, !teamID.isEmpty {
        let groupID = "\(teamID).\(appGroupSuffix)"
        if let containerURL = FileManager.default.containerURL(
          forSecurityApplicationGroupIdentifier: groupID
        ) {
          return containerURL.appendingPathComponent(registryFileName, isDirectory: false)
        }
      }
    #endif
    return FileManager.default.homeDirectoryForCurrentUser
      .appendingPathComponent(".agentc", isDirectory: true)
      .appendingPathComponent("run", isDirectory: true)
      .appendingPathComponent(registryFileName, isDirectory: false)
  }

  /// Inspects the running process's code signature, entitlements, and embedded
  /// System Extension bundle to determine whether Tier 3 Transparent Proxy can
  /// be enabled on this build.
  static func inspectCapability(
    bundleURL: URL = Bundle.main.bundleURL
  ) -> TransparentProxyCapability {
    let extensionBundleInstalled = hasEmbeddedSystemExtension(in: bundleURL)

    #if os(macOS) && canImport(Security)
      var dynamicCode: SecCode?
      guard SecCodeCopySelf(SecCSFlags(), &dynamicCode) == errSecSuccess,
        let selfCode = dynamicCode
      else {
        return TransparentProxyCapability(
          isDeveloperIDSigned: false,
          hasNetworkExtensionEntitlement: false,
          hasSystemExtensionInstallEntitlement: false,
          teamIdentifier: nil,
          extensionBundleInstalled: extensionBundleInstalled
        )
      }

      var staticCode: SecStaticCode?
      guard SecCodeCopyStaticCode(selfCode, SecCSFlags(), &staticCode) == errSecSuccess,
        let sCode = staticCode
      else {
        return TransparentProxyCapability(
          isDeveloperIDSigned: false,
          hasNetworkExtensionEntitlement: false,
          hasSystemExtensionInstallEntitlement: false,
          teamIdentifier: nil,
          extensionBundleInstalled: extensionBundleInstalled
        )
      }

      var infoCF: CFDictionary?
      let status = SecCodeCopySigningInformation(
        sCode,
        SecCSFlags(rawValue: kSecCSSigningInformation),
        &infoCF
      )
      guard status == errSecSuccess, let info = infoCF as? [String: Any] else {
        return TransparentProxyCapability(
          isDeveloperIDSigned: false,
          hasNetworkExtensionEntitlement: false,
          hasSystemExtensionInstallEntitlement: false,
          teamIdentifier: nil,
          extensionBundleInstalled: extensionBundleInstalled
        )
      }

      let signingFlags = (info[kSecCodeInfoFlags as String] as? UInt32) ?? 0
      // kSecCodeSignatureAdhoc = 0x0002
      let isAdHocFlag = (signingFlags & 0x0002) != 0
      let rawTeamID = info[kSecCodeInfoTeamIdentifier as String] as? String
      let teamID = rawTeamID.flatMap { $0.isEmpty ? nil : $0 }

      let certificates = (info[kSecCodeInfoCertificates as String] as? [SecCertificate]) ?? []
      let hasDeveloperIDCertificate = certificates.contains { certificate in
        guard let summary = SecCertificateCopySubjectSummary(certificate) as String? else {
          return false
        }
        return summary.hasPrefix("Developer ID Application:")
      }
      let isDeveloperIDSigned = !isAdHocFlag && teamID != nil && hasDeveloperIDCertificate

      let entitlements = info[kSecCodeInfoEntitlementsDict as String] as? [String: Any]
      let neValues = entitlements?[networkExtensionEntitlementKey] as? [String] ?? []
      let hasNetworkExtensionEntitlement = neValues.contains(requiredNetworkExtensionValue)
      let hasSystemExtensionInstallEntitlement =
        (entitlements?[systemExtensionInstallEntitlementKey] as? Bool) == true

      return TransparentProxyCapability(
        isDeveloperIDSigned: isDeveloperIDSigned,
        hasNetworkExtensionEntitlement: hasNetworkExtensionEntitlement,
        hasSystemExtensionInstallEntitlement: hasSystemExtensionInstallEntitlement,
        teamIdentifier: teamID,
        extensionBundleInstalled: extensionBundleInstalled
      )
    #else
      return TransparentProxyCapability(
        isDeveloperIDSigned: false,
        hasNetworkExtensionEntitlement: false,
        hasSystemExtensionInstallEntitlement: false,
        teamIdentifier: nil,
        extensionBundleInstalled: extensionBundleInstalled
      )
    #endif
  }

  /// Selects the appropriate local isolation backend given the runtime
  /// capability report and user preference.
  ///
  /// Returns `.networkExtension` only when `preferTransparentProxy` is `true`
  /// and `capability.isAvailable` is satisfied; otherwise falls back cleanly to
  /// `.seatbelt`.
  static func recommendedBackend(
    capability: TransparentProxyCapability,
    preferTransparentProxy: Bool
  ) -> IsolationBackend {
    (preferTransparentProxy && capability.isAvailable) ? .networkExtension : .seatbelt
  }

  /// Checks whether `bundleURL` contains at least one `.systemextension` bundle
  /// under `Contents/Library/SystemExtensions/`.
  static func hasEmbeddedSystemExtension(in bundleURL: URL) -> Bool {
    let sysExtDirectory = bundleURL
      .appendingPathComponent("Contents", isDirectory: true)
      .appendingPathComponent("Library", isDirectory: true)
      .appendingPathComponent("SystemExtensions", isDirectory: true)
    guard let entries = try? FileManager.default.contentsOfDirectory(
      at: sysExtDirectory,
      includingPropertiesForKeys: nil,
      options: [.skipsHiddenFiles]
    ) else {
      return false
    }
    return entries.contains { $0.pathExtension.lowercased() == "systemextension" }
  }

  #if os(macOS) && canImport(NetworkExtension)
    /// Builds `NENetworkRule` entries for `NETransparentProxyNetworkSettings`
    /// matching all outbound IPv4 (`0.0.0.0/0`) and IPv6 (`::/0`) TCP and UDP
    /// flows.
    ///
    /// Per Apple's `NENetworkRule` specification, wildcard addresses (`0.0.0.0`
    /// and `::`) automatically exclude loopback (`127.0.0.1` and `::1`). When
    /// `excludeLoopback` is `false`, explicit loopback rules are appended.
    static func buildTransparentProxyRules(excludeLoopback: Bool = true) -> [NENetworkRule] {
      let ipv4Any = NWEndpoint.hostPort(host: .ipv4(.any), port: .any)
      let ipv6Any = NWEndpoint.hostPort(host: .ipv6(.any), port: .any)

      var rules: [NENetworkRule] = [
        NENetworkRule(
          remoteNetworkEndpoint: ipv4Any,
          remotePrefix: 0,
          localNetworkEndpoint: nil,
          localPrefix: 0,
          protocol: .any,
          direction: .outbound
        ),
        NENetworkRule(
          remoteNetworkEndpoint: ipv6Any,
          remotePrefix: 0,
          localNetworkEndpoint: nil,
          localPrefix: 0,
          protocol: .any,
          direction: .outbound
        ),
      ]

      if !excludeLoopback {
        let ipv4LoopbackNetwork = IPv4Address("127.0.0.0") ?? .loopback
        let ipv4Loopback = NWEndpoint.hostPort(host: .ipv4(ipv4LoopbackNetwork), port: .any)
        let ipv6Loopback = NWEndpoint.hostPort(host: .ipv6(.loopback), port: .any)
        rules.append(
          NENetworkRule(
            remoteNetworkEndpoint: ipv4Loopback,
            remotePrefix: 8,
            localNetworkEndpoint: nil,
            localPrefix: 0,
            protocol: .any,
            direction: .outbound
          )
        )
        rules.append(
          NENetworkRule(
            remoteNetworkEndpoint: ipv6Loopback,
            remotePrefix: 128,
            localNetworkEndpoint: nil,
            localPrefix: 0,
            protocol: .any,
            direction: .outbound
          )
        )
      }

      return rules
    }

    /// Constructs a ready-to-apply `NETransparentProxyNetworkSettings` instance
    /// targeting all outbound non-loopback TCP and UDP flows.
    static func buildNetworkSettings(
      tunnelRemoteAddress: String = "127.0.0.1",
      excludeLoopback: Bool = true
    ) -> NETransparentProxyNetworkSettings {
      let settings = NETransparentProxyNetworkSettings(tunnelRemoteAddress: tunnelRemoteAddress)
      settings.includedNetworkRules = buildTransparentProxyRules(excludeLoopback: excludeLoopback)
      return settings
    }
  #endif
}
