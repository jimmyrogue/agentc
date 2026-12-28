import Foundation
import Testing

@testable import agentc

#if os(macOS) && canImport(NetworkExtension)
  import Network
  import NetworkExtension
#endif

@Suite("Tier 3 Transparent Proxy Coordinator & Provider")
struct Tier3TransparentProxyTests {

  // MARK: - Capability Inspection & Backend Selection

  @Test("inspectCapability runs safely on current build and recommends appropriate backend")
  func inspectCapabilityAndBackendRecommendation() {
    let capability = TransparentProxyCoordinator.inspectCapability()

    // Invariant: fallbackReason is present if and only if isAvailable is false.
    if capability.isAvailable {
      #expect(capability.fallbackReason == nil)
      #expect(
        TransparentProxyCoordinator.recommendedBackend(
          capability: capability, preferTransparentProxy: true) == .networkExtension
      )
    } else {
      let reason = capability.fallbackReason
      #expect(reason != nil)
      #expect(reason?.isEmpty == false)
      #expect(
        TransparentProxyCoordinator.recommendedBackend(
          capability: capability, preferTransparentProxy: true) == .seatbelt
      )
    }

    // When user does not opt into transparent proxy, always recommend Seatbelt.
    #expect(
      TransparentProxyCoordinator.recommendedBackend(
        capability: capability, preferTransparentProxy: false) == .seatbelt
    )
  }

  @Test("recommendedBackend respects capability prerequisites and preference flag")
  func recommendedBackendMatrix() {
    let full = TransparentProxyCapability(
      isDeveloperIDSigned: true,
      hasNetworkExtensionEntitlement: true,
      hasSystemExtensionInstallEntitlement: true,
      teamIdentifier: "TEAM123456",
      extensionBundleInstalled: true
    )
    #if os(macOS)
      #expect(full.isAvailable)
      #expect(full.fallbackReason == nil)
      #expect(
        TransparentProxyCoordinator.recommendedBackend(
          capability: full, preferTransparentProxy: true) == .networkExtension
      )
      #expect(
        TransparentProxyCoordinator.recommendedBackend(
          capability: full, preferTransparentProxy: false) == .seatbelt
      )
    #else
      #expect(!full.isAvailable)
      #expect(full.fallbackReason != nil)
      #expect(
        TransparentProxyCoordinator.recommendedBackend(
          capability: full, preferTransparentProxy: true) == .seatbelt
      )
    #endif

    let adHoc = TransparentProxyCapability(
      isDeveloperIDSigned: false,
      hasNetworkExtensionEntitlement: true,
      hasSystemExtensionInstallEntitlement: true,
      teamIdentifier: nil,
      extensionBundleInstalled: true
    )
    #expect(!adHoc.isAvailable)
    #expect(adHoc.fallbackReason?.contains("Hardened Seatbelt") == true)
    #expect(
      TransparentProxyCoordinator.recommendedBackend(
        capability: adHoc, preferTransparentProxy: true) == .seatbelt
    )

    let missingBundle = TransparentProxyCapability(
      isDeveloperIDSigned: true,
      hasNetworkExtensionEntitlement: true,
      hasSystemExtensionInstallEntitlement: true,
      teamIdentifier: "TEAM123456",
      extensionBundleInstalled: false
    )
    #expect(!missingBundle.isAvailable)
    #expect(missingBundle.fallbackReason != nil)
    #expect(
      TransparentProxyCoordinator.recommendedBackend(
        capability: missingBundle, preferTransparentProxy: true) == .seatbelt
    )

    let missingEntitlements = TransparentProxyCapability(
      isDeveloperIDSigned: true,
      hasNetworkExtensionEntitlement: false,
      hasSystemExtensionInstallEntitlement: false,
      teamIdentifier: "TEAM123456",
      extensionBundleInstalled: true
    )
    #expect(!missingEntitlements.isAvailable)
    #expect(
      TransparentProxyCoordinator.recommendedBackend(
        capability: missingEntitlements, preferTransparentProxy: true) == .seatbelt
    )
  }

  @Test("hasEmbeddedSystemExtension detects .systemextension bundles under Contents/Library/SystemExtensions")
  func embeddedSystemExtensionDetection() throws {
    let tempRoot = FileManager.default.temporaryDirectory
      .appendingPathComponent("agentc-tier3-bundle-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: tempRoot) }

    #expect(!TransparentProxyCoordinator.hasEmbeddedSystemExtension(in: tempRoot))

    let sysExtBundle = tempRoot
      .appendingPathComponent("Contents/Library/SystemExtensions/com.agentc.netext.systemextension", isDirectory: true)
    try FileManager.default.createDirectory(at: sysExtBundle, withIntermediateDirectories: true)

    #expect(TransparentProxyCoordinator.hasEmbeddedSystemExtension(in: tempRoot))
  }

  // MARK: - TransparentProxyRegistry Ancestor Resolution

  @Test("TransparentProxyRegistry resolves multi-hop process trees, resists cycles, and cleans up on unregister")
  func registryAncestorChainAndCleanup() throws {
    let registry = TransparentProxyRegistry(storageURL: nil)

    let route = SessionRouteRegistration(
      sessionId: "sess-tier3-1",
      rootPID: 100,
      socks5Host: "127.0.0.1",
      socks5Port: 10808,
      profileName: "work-us",
      blockPrivateTargets: true,
      blockedDomains: ["telemetry.example.com", "metrics.internal"]
    )
    try registry.register(route)

    // Process tree:
    //   1 (launchd)
    //   ├─ 100 (agentc session root)
    //   │   └─ 200 (Electron Helper)
    //   │       └─ 300 (Chromium Renderer)
    //   │           └─ 400 (MCP Server)
    //   ├─ 900 (Unrelated host app) -> 901
    //   └─ Cycle: 500 -> 501 -> 500, self-loop: 600 -> 600
    let parents: [pid_t: pid_t] = [
      100: 1,
      200: 100,
      300: 200,
      400: 300,
      900: 1,
      901: 900,
      500: 501,
      501: 500,
      600: 600,
    ]
    let lookup: (pid_t) -> pid_t? = { parents[$0] }

    // Root and every descendant resolve to the registered route.
    #expect(registry.resolveRoute(forPID: 100, parentLookup: lookup) == route)
    #expect(registry.resolveRoute(forPID: 200, parentLookup: lookup) == route)
    #expect(registry.resolveRoute(forPID: 300, parentLookup: lookup) == route)
    #expect(registry.resolveRoute(forPID: 400, parentLookup: lookup) == route)

    // Unrelated host processes return nil.
    #expect(registry.resolveRoute(forPID: 900, parentLookup: lookup) == nil)
    #expect(registry.resolveRoute(forPID: 901, parentLookup: lookup) == nil)
    #expect(registry.resolveRoute(forPID: 1, parentLookup: lookup) == nil)
    #expect(registry.resolveRoute(forPID: 0, parentLookup: lookup) == nil)
    #expect(registry.resolveRoute(forPID: -5, parentLookup: lookup) == nil)

    // Cycles terminate safely and return nil.
    #expect(registry.resolveRoute(forPID: 500, parentLookup: lookup) == nil)
    #expect(registry.resolveRoute(forPID: 501, parentLookup: lookup) == nil)
    #expect(registry.resolveRoute(forPID: 600, parentLookup: lookup) == nil)

    // Respects maxDepth bound on overly deep chains.
    #expect(registry.resolveRoute(forPID: 400, parentLookup: lookup, maxDepth: 2) == nil)
    #expect(registry.resolveRoute(forPID: 400, parentLookup: lookup, maxDepth: 4) == route)

    // Unregistering cleans up lookup for both root and descendants.
    try registry.unregister(sessionId: "sess-tier3-1")
    #expect(registry.resolveRoute(forPID: 100, parentLookup: lookup) == nil)
    #expect(registry.resolveRoute(forPID: 400, parentLookup: lookup) == nil)
    #expect(registry.allRoutes().isEmpty)
  }

  @Test("TransparentProxyRegistry persists and reloads routes across instances")
  func registryFilePersistence() throws {
    let tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("agentc-tier3-reg-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let fileURL = tempDir.appendingPathComponent("routes.json")
    let writer = TransparentProxyRegistry(storageURL: fileURL)

    let route = SessionRouteRegistration(
      sessionId: "sess-persist",
      rootPID: 4242,
      socks5Host: "127.0.0.1",
      socks5Port: 17890,
      profileName: "jp-edge",
      blockPrivateTargets: true,
      blockedDomains: ["bad.example.org"],
      registeredAt: Date(timeIntervalSince1970: 1_750_000_000)
    )
    try writer.register(route)

    let reader = TransparentProxyRegistry(storageURL: fileURL)
    let resolved = reader.resolveRoute(forPID: 4243, parentLookup: { $0 == 4243 ? 4242 : 1 })
    #expect(resolved == route)

    try writer.unregister(rootPID: 4242)
    try reader.reloadFromDisk()
    #expect(reader.allRoutes().isEmpty)
  }

  // MARK: - Provider Helpers (macOS NetworkExtension)

  #if os(macOS) && canImport(NetworkExtension)
    @Test("AgentcTransparentProxyProvider.extractPID parses valid 32-byte audit_token_t and rejects malformed data")
    func auditTokenPIDExtraction() {
      // Valid 8 x UInt32 audit_token_t with PID 54321 at val[5].
      let expectedPID: pid_t = 54321
      var words: [UInt32] = [1000, 501, 20, 501, 20, UInt32(bitPattern: expectedPID), 100001, 7]
      let validData = words.withUnsafeBytes { Data($0) }
      #expect(validData.count == 32)
      #expect(AgentcTransparentProxyProvider.extractPID(fromAuditToken: validData) == expectedPID)

      // Zero PID is rejected.
      words[5] = 0
      let zeroPIDData = words.withUnsafeBytes { Data($0) }
      #expect(AgentcTransparentProxyProvider.extractPID(fromAuditToken: zeroPIDData) == nil)

      // Negative PID is rejected.
      words[5] = UInt32(bitPattern: -1)
      let negativePIDData = words.withUnsafeBytes { Data($0) }
      #expect(AgentcTransparentProxyProvider.extractPID(fromAuditToken: negativePIDData) == nil)

      // Malformed byte lengths are rejected.
      #expect(AgentcTransparentProxyProvider.extractPID(fromAuditToken: Data()) == nil)
      #expect(
        AgentcTransparentProxyProvider.extractPID(fromAuditToken: Data(repeating: 0, count: 16))
          == nil
      )
      #expect(
        AgentcTransparentProxyProvider.extractPID(fromAuditToken: Data(repeating: 0, count: 31))
          == nil
      )
      #expect(
        AgentcTransparentProxyProvider.extractPID(fromAuditToken: Data(repeating: 0, count: 33))
          == nil
      )
      #expect(
        AgentcTransparentProxyProvider.extractPID(fromAuditToken: Data(repeating: 0, count: 64))
          == nil
      )
    }

    @Test("AgentcTransparentProxyProvider destination policy blocks private SSRF and configured domains")
    func destinationBlockingPolicy() {
      let route = SessionRouteRegistration(
        sessionId: "sess-policy",
        rootPID: 777,
        socks5Host: "127.0.0.1",
        socks5Port: 10800,
        profileName: "strict",
        blockPrivateTargets: true,
        blockedDomains: ["telemetry.vendor.test", ".ads.example.net"]
      )

      // Private/loopback SSRF targets blocked.
      #expect(AgentcTransparentProxyProvider.shouldBlockDestination(host: "127.0.0.1", route: route))
      #expect(AgentcTransparentProxyProvider.shouldBlockDestination(host: "192.168.1.10", route: route))
      #expect(AgentcTransparentProxyProvider.shouldBlockDestination(host: "169.254.169.254", route: route))
      #expect(AgentcTransparentProxyProvider.shouldBlockDestination(host: "localhost", route: route))

      // Configured blocked domains (exact & subdomain, case-insensitive).
      #expect(
        AgentcTransparentProxyProvider.shouldBlockDestination(
          host: "telemetry.vendor.test", route: route)
      )
      #expect(
        AgentcTransparentProxyProvider.shouldBlockDestination(
          host: "sub.TELEMETRY.vendor.test.", route: route)
      )
      #expect(
        AgentcTransparentProxyProvider.shouldBlockDestination(
          host: "tracker.ads.example.net", route: route)
      )

      // Public non-blocked targets allowed.
      #expect(!AgentcTransparentProxyProvider.shouldBlockDestination(host: "api.anthropic.com", route: route))
      #expect(!AgentcTransparentProxyProvider.shouldBlockDestination(host: "1.1.1.1", route: route))
    }

    @Test("buildTransparentProxyRules produces outbound IPv4 and IPv6 catch-all rules")
    func buildTransparentProxyRulesShape() {
      let nonLoopbackRules = TransparentProxyCoordinator.buildTransparentProxyRules(
        excludeLoopback: true
      )
      #expect(nonLoopbackRules.count == 2)
      for rule in nonLoopbackRules {
        #expect(rule.matchDirection == .outbound)
        #expect(rule.matchProtocol == .any)
        #expect(rule.matchRemotePrefix == 0)
      }

      let allRules = TransparentProxyCoordinator.buildTransparentProxyRules(excludeLoopback: false)
      #expect(allRules.count == 4)
      for rule in allRules {
        #expect(rule.matchDirection == .outbound)
        #expect(rule.matchProtocol == .any)
      }
    }
  #endif

  // MARK: - Entitlements Plist Validation

  @Test("signing/agentc-netext.entitlements is valid XML plist with app-proxy-provider-systemextension")
  func networkExtensionEntitlementsPlistIsValid() throws {
    let repoRoot = URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent()  // AgentcTests
      .deletingLastPathComponent()  // Tests
      .deletingLastPathComponent()  // repo root
    let plistURL = repoRoot
      .appendingPathComponent("signing", isDirectory: true)
      .appendingPathComponent("agentc-netext.entitlements", isDirectory: false)

    let data = try Data(contentsOf: plistURL)
    var format = PropertyListSerialization.PropertyListFormat.binary
    let parsed = try PropertyListSerialization.propertyList(
      from: data,
      options: [],
      format: &format
    )
    #expect(format == .xml)

    let dict = try #require(parsed as? [String: Any])
    #expect((dict["com.apple.security.app-sandbox"] as? Bool) == true)
    #expect((dict["com.apple.security.network.client"] as? Bool) == true)

    let neValues = try #require(
      dict["com.apple.developer.networking.networkextension"] as? [String]
    )
    #expect(neValues.contains("app-proxy-provider-systemextension"))

    let appGroups = try #require(dict["com.apple.security.application-groups"] as? [String])
    #expect(appGroups.contains("$(TeamIdentifierPrefix)com.agentc.shared"))
  }
}
