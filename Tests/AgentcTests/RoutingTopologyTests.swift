import AgentIsolation
import Foundation
import Testing
@testable import agentc

@Suite("Routing Topology & Path NAT Builder")
struct RoutingTopologyTests {

  @Test("PathNATRouterBuilder builds workspace, home, brew, hostname, and conditional Xcode plugin routes")
  func buildHostBridgeRouterWithAndWithoutXcrun() throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(
      "agentc-routing-nat-\(UUID().uuidString)", isDirectory: true)
    let fakeHome = root.appendingPathComponent("Users/alice", isDirectory: true)
    let workspace = fakeHome.appendingPathComponent("code/my-app", isDirectory: true)
    let profileHome = fakeHome.appendingPathComponent(".agentc/profiles/us-work/home", isDirectory: true)
    let extraMount = fakeHome.appendingPathComponent("shared-assets", isDirectory: true)
    for dir in [fakeHome, workspace, profileHome, extraMount] {
      try fm.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    defer { try? fm.removeItem(at: root) }

    let withoutXcrun = PathNATRouterBuilder.buildHostBridgeRouter(
      workspace: workspace,
      profileHomeDir: profileHome,
      mountPathScheme: .workspace,
      additionalHostMounts: [extraMount],
      hostBinaries: [
        HostBinaryMapping(containerPath: "/usr/local/bin/host-git", hostCommand: "/usr/bin/git")
      ],
      aliasHostname: "devbox-4a1f",
      hostHomeDir: fakeHome,
      hostnamesToRedact: ["Alice-MacBook-Pro.local", "Alice-MacBook-Pro"]
    )

    #expect(!withoutXcrun.entries.contains(where: { $0.category == .xcodePlugins }))
    #expect(withoutXcrun.entries.contains(where: { $0.category == .workspace }))
    #expect(withoutXcrun.entries.contains(where: { $0.category == .profileHome }))
    #expect(withoutXcrun.entries.contains(where: { $0.category == .additionalMount }))
    #expect(withoutXcrun.entries.contains(where: { $0.category == .hostHomeFallback }))
    #expect(withoutXcrun.entries.contains(where: { $0.category == .homebrewFallback }))
    #expect(withoutXcrun.entries.contains(where: { $0.category == .macTemp }))
    #expect(withoutXcrun.entries.contains(where: { $0.category == .hostname }))

    let expectedWsGuest = AgentIsolationPathUtils.containerMountPath(
      for: workspace, scheme: .workspace)
    #expect(
      withoutXcrun.router.translateHostPath("\(workspace.path)/Sources/Main.swift")
        == "\(expectedWsGuest)/Sources/Main.swift"
    )
    #expect(
      withoutXcrun.router.translateHostPath("\(profileHome.path)/.claude/config.json")
        == "/home/agent/.claude/config.json"
    )
    #expect(
      withoutXcrun.router.translateHostPath("\(fakeHome.path)/Downloads/spec.pdf")
        == "/var/local/host-home/Downloads/spec.pdf"
    )
    #expect(
      withoutXcrun.router.translateHostPath("/opt/homebrew/bin/rg")
        == "/var/local/host-brew/bin/rg"
    )
    #expect(
      withoutXcrun.router.sanitizeHostToGuestText("host=Alice-MacBook-Pro.local")
        == "host=devbox-4a1f"
    )

    let withXcrun = PathNATRouterBuilder.buildHostBridgeRouter(
      workspace: workspace,
      profileHomeDir: profileHome,
      mountPathScheme: .workspace,
      additionalHostMounts: [],
      hostBinaries: [
        HostBinaryMapping(containerPath: "/usr/local/bin/xcrun", hostCommand: "/usr/bin/xcrun")
      ],
      aliasHostname: "devbox-4a1f",
      hostHomeDir: fakeHome,
      hostnamesToRedact: ["Alice-MacBook-Pro.local"]
    )

    #if os(macOS)
      let xcodeEntry = withXcrun.entries.first(where: { $0.category == .xcodePlugins })
      #expect(xcodeEntry != nil)
      #expect(xcodeEntry?.guestPattern == "/usr/local/share/xcode-plugins")
      #expect(xcodeEntry?.mode == .neutralMountRO)

      let pluginHostPath =
        fakeHome
        .appendingPathComponent("Library/Developer/Xcode/CodingAssistant/ExportedPlugins/claude/plugin.json")
        .standardizedFileURL.path
      #expect(
        withXcrun.router.translateHostPath(pluginHostPath)
          == "/usr/local/share/xcode-plugins/claude/plugin.json"
      )
    #endif
  }

  @Test("RoutingTopologyBuilder.simulatePathNAT performs SNAT/DNAT round-trip and attributes exact matched rules")
  func simulatePathNATRoundTripAndAttribution() throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(
      "agentc-routing-sim-\(UUID().uuidString)", isDirectory: true)
    let fakeHome = root.appendingPathComponent("Users/bob", isDirectory: true)
    let workspace = fakeHome.appendingPathComponent("projects/demo", isDirectory: true)
    let profileHome = fakeHome.appendingPathComponent(".agentc/profiles/default/home", isDirectory: true)
    for dir in [fakeHome, workspace, profileHome] {
      try fm.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    defer { try? fm.removeItem(at: root) }

    let built = PathNATRouterBuilder.buildHostBridgeRouter(
      workspace: workspace,
      profileHomeDir: profileHome,
      mountPathScheme: .workspace,
      additionalHostMounts: [],
      hostBinaries: [
        HostBinaryMapping(containerPath: "/usr/local/bin/xcrun", hostCommand: "/usr/bin/xcrun")
      ],
      aliasHostname: "workstation-9c2e",
      hostHomeDir: fakeHome,
      hostnamesToRedact: ["Bob-Studio.local"]
    )

    let wsInput = "\(workspace.path)/Sources/App.swift"
    let forwardWS = RoutingTopologyBuilder.simulatePathNAT(
      router: built.router,
      entries: built.entries,
      input: wsInput,
      direction: .hostToGuest
    )
    #expect(forwardWS.changed)
    #expect(forwardWS.pathOutput.hasPrefix("/workspace/demo-"))
    #expect(forwardWS.pathOutput == forwardWS.textOutput)
    #expect(forwardWS.matchedRuleIDs.contains("workspace"))
    // LPM guarantees workspace match does NOT falsely attribute host-home-fallback
    #expect(!forwardWS.matchedRuleIDs.contains("host-home-fallback"))

    let reverseWS = RoutingTopologyBuilder.simulatePathNAT(
      router: built.router,
      entries: built.entries,
      input: forwardWS.pathOutput,
      direction: .guestToHost
    )
    #expect(reverseWS.changed)
    #expect(reverseWS.pathOutput == wsInput)
    #expect(reverseWS.matchedRuleIDs.contains("workspace"))

    // Multi-rule JSON snippet: hostname + workspace + macOS temp folder
    let jsonInput =
      #"{"host":"Bob-Studio.local","cwd":"\#(workspace.path)","tmp":"/var/folders/ab/cdef0123456789/T/out.log"}"#
    let forwardJSON = RoutingTopologyBuilder.simulatePathNAT(
      router: built.router,
      entries: built.entries,
      input: jsonInput,
      direction: .hostToGuest
    )
    #expect(forwardJSON.changed)
    #expect(forwardJSON.textOutput.contains("workstation-9c2e"))
    #expect(!forwardJSON.textOutput.contains("Bob-Studio.local"))
    #expect(forwardJSON.textOutput.contains("/tmp/out.log"))
    #expect(forwardJSON.matchedRuleIDs.contains("workspace"))
    #expect(forwardJSON.matchedRuleIDs.contains("hostnames"))

    // On its own: the rule is recognized by added /tmp paths, and on Linux the workspace above
    // is itself in /tmp.
    let forwardTemp = RoutingTopologyBuilder.simulatePathNAT(
      router: built.router,
      entries: built.entries,
      input: "/var/folders/ab/cdef0123456789/T/out.log",
      direction: .hostToGuest
    )
    #expect(forwardTemp.textOutput == "/tmp/out.log")
    #expect(forwardTemp.matchedRuleIDs == ["macos-temp"])

    // Homebrew bidirectional round-trip
    let brewForward = RoutingTopologyBuilder.simulatePathNAT(
      router: built.router,
      entries: built.entries,
      input: "/opt/homebrew/bin/rg --version",
      direction: .hostToGuest
    )
    #expect(brewForward.changed)
    #expect(brewForward.textOutput == "/var/local/host-brew/bin/rg --version")
    #expect(brewForward.matchedRuleIDs == ["homebrew-fallback"])

    let brewReverse = RoutingTopologyBuilder.simulatePathNAT(
      router: built.router,
      entries: built.entries,
      input: brewForward.textOutput,
      direction: .guestToHost
    )
    #expect(brewReverse.changed)
    #expect(brewReverse.textOutput == "/opt/homebrew/bin/rg --version")
    #expect(brewReverse.matchedRuleIDs == ["homebrew-fallback"])

    // Unrelated plain text passes through unchanged
    let noop = RoutingTopologyBuilder.simulatePathNAT(
      router: built.router,
      entries: built.entries,
      input: "hello world",
      direction: .hostToGuest
    )
    #expect(!noop.changed)
    #expect(noop.matchedRuleIDs.isEmpty)
  }

  @Test("RoutingTopologyBuilder.buildNetworkRoutes classifies healthy, chained, blocked, mismatch, unsupported, and per-profile overrides")
  func buildNetworkRoutesClassificationAndOverrides() {
    let nodeUS = VMProxyNode(name: "US-West", type: "vless", server: "1.1.1.1", port: 443, rawConfigJSON: "{}")
    let nodeJP = VMProxyNode(name: "JP-Tokyo", type: "ss", server: "2.2.2.2", port: 8388, rawConfigJSON: "{}")
    let nodeHK = VMProxyNode(name: "HK-Edge", type: "trojan", server: "3.3.3.3", port: 443, rawConfigJSON: "{}")
    let nodeSG = VMProxyNode(name: "SG-Unprobed", type: "vless", server: "4.4.4.4", port: 443, rawConfigJSON: "{}")

    let geoUS = RouteGeoSnapshot(
      exitIP: "198.51.100.20", country: "United States", countryCode: "US", city: "Los Angeles",
      timezone: "America/Los_Angeles", updatedAt: "2026-12-18T00:00:00Z"
    )
    let geoJP = RouteGeoSnapshot(
      exitIP: "203.0.113.40", country: "Japan", countryCode: "JP", city: "Tokyo",
      timezone: "Asia/Tokyo", updatedAt: "2026-12-18T00:00:00Z"
    )
    let geoHK = RouteGeoSnapshot(
      exitIP: "192.0.2.88", country: "Hong Kong", countryCode: "HK", city: "Hong Kong",
      timezone: "Asia/Hong_Kong", updatedAt: "2026-12-18T00:00:00Z"
    )

    let enabledProxy = VMProxyConfig(
      enabled: true,
      sourceInput: "",
      selectedNode: "US-West",
      landingProxy: "socks5://alice:secret@198.51.100.10:1080",
      nodes: [nodeUS, nodeJP, nodeHK, nodeSG],
      routeGeoCache: [
        "US-West->socks5://alice:secret@198.51.100.10:1080": geoUS,
        "JP-Tokyo->": geoJP,
        "HK-Edge->": geoHK,
      ]
    )

    // 1. Healthy chained DoH 443 profile (inherits global US-West -> landing)
    var idUS = ProfileIdentity.generate()
    idUS.boundCountryCode = "US"

    // 2. Per-profile override -> JP-Tokyo with "__none__" landing, bound to US => regionMismatch
    var idMismatch = ProfileIdentity.generate()
    idMismatch.boundCountryCode = "US"
    idMismatch.preferredProxyNode = "JP-Tokyo"
    idMismatch.preferredLandingProxy = "__none__"

    // 3. Per-profile override -> HK-Edge => unsupportedRegion
    var idHK = ProfileIdentity.generate()
    idHK.preferredProxyNode = "HK-Edge"
    idHK.preferredLandingProxy = "__none__"

    // 4. Per-profile override -> SG-Unprobed (no geo cache) => unverified
    var idUnverified = ProfileIdentity.generate()
    idUnverified.preferredProxyNode = "SG-Unprobed"
    idUnverified.preferredLandingProxy = "__none__"

    let routes = RoutingTopologyBuilder.buildNetworkRoutes(
      proxyConfig: enabledProxy,
      customSocks5: nil,
      activeProfileName: "us-main",
      profiles: [
        ("us-main", idUS, ["claude", "codex"], 2),
        ("jp-override", idMismatch, ["claude"], 0),
        ("hk-risky", idHK, [], 0),
        ("sg-new", idUnverified, [], 0),
      ]
    )

    #expect(routes.count == 4)

    let rUS = routes[0]
    #expect(rUS.isActiveProfile)
    #expect(rUS.health == .healthy)
    #expect(rUS.usesDoH443)
    #expect(rUS.quotaProxied)
    #expect(rUS.oauthHardened)
    #expect(rUS.primaryNodeName == "US-West")
    #expect(rUS.landingNodeLabel == "198.51.100.10:1080")
    #expect(rUS.exitIP == "198.51.100.20")
    #expect(rUS.exitCountryCode == "US")
    #expect(rUS.exitTimezone == "America/Los_Angeles")
    #expect(rUS.runningSessions == 2)
    #expect(rUS.loggedInAgents == ["claude", "codex"])

    let rMismatch = routes[1]
    #expect(rMismatch.health == .regionMismatch)
    #expect(rMismatch.primaryNodeName == "JP-Tokyo")
    #expect(rMismatch.landingNodeLabel == nil)
    #expect(rMismatch.exitCountryCode == "JP")
    #expect(rMismatch.boundCountryCode == "US")

    let rHK = routes[2]
    #expect(rHK.health == .unsupportedRegion)
    #expect(rHK.exitCountryCode == "HK")

    let rUnverified = routes[3]
    #expect(rUnverified.health == .unverified)
    #expect(rUnverified.exitCountryCode == nil)

    // 5. Proxy disabled: bound profile => blockedDirectNAT, unbound profile => directUnbound
    let disabledProxy = VMProxyConfig(enabled: false, nodes: [nodeUS])
    var idUnbound = ProfileIdentity.generate()
    idUnbound.boundCountryCode = nil

    let disabledRoutes = RoutingTopologyBuilder.buildNetworkRoutes(
      proxyConfig: disabledProxy,
      customSocks5: nil,
      activeProfileName: "us-main",
      profiles: [
        ("us-main", idUS, ["claude"], 0),
        ("local-dev", idUnbound, [], 0),
      ]
    )

    #expect(disabledRoutes[0].health == .blockedDirectNAT)
    #expect(!disabledRoutes[0].usesDoH443)
    #expect(!disabledRoutes[0].quotaProxied)
    #expect(disabledRoutes[1].health == .directUnbound)
  }
}
