import AgentIsolation
import Foundation
import Testing
@testable import agentc

@Suite("Persona and Proxy Routing Hardening")
struct PersonaAndProxyRoutingTests {

  @Test("randomHostname emits Linux-only workstation prefixes across 100 samples")
  func randomHostnameIsLinuxOnly() {
    let forbiddenPrefixes: Set<String> = ["mbp", "macbook", "air", "mini", "studio"]
    for _ in 0..<100 {
      for candidate in [ProfileIdentity.randomHostname(), ProxySidecar.randomHostname()] {
        let parts = candidate.split(separator: "-")
        #expect(parts.count == 2)
        let prefix = String(parts[0]).lowercased()
        let suffix = String(parts[1])
        #expect(!forbiddenPrefixes.contains(prefix))
        #expect(suffix.count == 4)
        #expect(UInt16(suffix, radix: 16) != nil)
      }
    }
  }

  @Test("VMProxyConfig.resolved(for:) applies per-profile node and landing overrides")
  func vmProxyConfigResolvedForIdentity() {
    let nodeA = VMProxyNode(name: "US-West", type: "vless", server: "1.1.1.1", port: 443, rawConfigJSON: "{}")
    let nodeB = VMProxyNode(name: "JP-Tokyo", type: "ss", server: "2.2.2.2", port: 8388, rawConfigJSON: "{}")
    let geoUS = RouteGeoSnapshot(
      exitIP: "1.2.3.4", country: "United States", countryCode: "US", city: "Los Angeles",
      timezone: "America/Los_Angeles", updatedAt: "2026-12-18T00:00:00Z"
    )
    let geoJP = RouteGeoSnapshot(
      exitIP: "5.6.7.8", country: "Japan", countryCode: "JP", city: "Tokyo",
      timezone: "Asia/Tokyo", updatedAt: "2026-12-18T00:00:00Z"
    )

    let base = VMProxyConfig(
      enabled: true,
      sourceInput: "",
      selectedNode: "US-West",
      landingProxy: "socks5://9.9.9.9:1080",
      nodes: [nodeA, nodeB],
      routeGeoCache: [
        "US-West->socks5://9.9.9.9:1080": geoUS,
        "JP-Tokyo->": geoJP,
      ]
    )

    // Nil identity preserves global route
    let unchanged = base.resolved(for: nil)
    #expect(unchanged.selectedNode == "US-West")
    #expect(unchanged.landingProxy == "socks5://9.9.9.9:1080")
    #expect(base.cachedGeo(for: nil) == geoUS)

    // Per-profile preferred node + "__none__" clears landing proxy
    var id = ProfileIdentity.generate()
    id.preferredProxyNode = "JP-Tokyo"
    id.preferredLandingProxy = "__none__"
    let resolvedJP = base.resolved(for: id)
    #expect(resolvedJP.selectedNode == "JP-Tokyo")
    #expect(resolvedJP.landingProxy == nil)
    #expect(resolvedJP.activeRouteKey == "JP-Tokyo->")
    #expect(base.cachedGeo(for: id) == geoJP)

    // Unknown preferred node is ignored, explicit landing still applies
    var idUnknown = ProfileIdentity.generate()
    idUnknown.preferredProxyNode = "NonExistent-Node"
    idUnknown.preferredLandingProxy = "socks5://8.8.8.8:1080"
    let resolvedUnknown = base.resolved(for: idUnknown)
    #expect(resolvedUnknown.selectedNode == "US-West")
    #expect(resolvedUnknown.landingProxy == "socks5://8.8.8.8:1080")
  }

  @Test("ProxySidecar.buildMihomoConfig builds DoH landing DNS block and DIRECT loopback rule")
  func buildMihomoConfigDoHAndFallback() throws {
    let proxies: [[String: Any]] = [
      ["name": "__agentc_exit__", "type": "vless"],
      ["name": "__agentc_landing__", "type": "socks5", "dialer-proxy": "__agentc_exit__"],
    ]

    let dohCfg = ProxySidecar.buildMihomoConfig(
      socksPort: 10800,
      dnsPort: 15353,
      proxies: proxies,
      primaryName: "__agentc_exit__",
      finalExitName: "__agentc_landing__",
      logLevel: "warning",
      useDoH: true,
      usePrimaryDNSFallback: false
    )

    #expect(dohCfg["socks-port"] as? Int == 10800)
    #expect(dohCfg["bind-address"] as? String == "127.0.0.1")
    #expect(dohCfg["ipv6"] as? Bool == false)

    let dns = dohCfg["dns"] as? [String: Any]
    #expect(dns?["enable"] as? Bool == true)
    #expect(dns?["listen"] as? String == "127.0.0.1:15353")
    #expect(dns?["ipv6"] as? Bool == false)
    #expect(dns?["enhanced-mode"] as? String == "normal")
    #expect(dns?["cache-algorithm"] as? String == "arc")
    #expect(
      dns?["proxy-server-nameserver"] as? [String] == ["system"]
    )
    #expect(
      dns?["direct-nameserver"] as? [String] == ["system"]
    )
    #expect(
      dns?["nameserver"] as? [String] == [
        "https://1.1.1.1/dns-query#__agentc_landing__",
        "https://8.8.8.8/dns-query#__agentc_landing__",
      ]
    )
    #expect(
      dohCfg["rules"] as? [String] == [
        "AND,((IP-CIDR,127.0.0.1/32,no-resolve),(DST-PORT,15353)),DIRECT",
        "DOMAIN-SUFFIX,stripe.com,__agentc_exit__",
        "DOMAIN-SUFFIX,stripe.network,__agentc_exit__",
        "DOMAIN-SUFFIX,stripecdn.com,__agentc_exit__",
        "MATCH,__agentc_landing__",
      ]
    )
    #expect(
      (dns?["nameserver-policy"] as? [String: String])?["+.stripe.com"]
        == "https://1.1.1.1/dns-query#__agentc_exit__"
    )
    let serialized = try ProxySidecar.serializeMihomoConfig(dohCfg)
    let serializedText = String(decoding: serialized, as: UTF8.self)
    #expect(!serializedText.contains("\\/"))
    #expect(serializedText.contains("https://1.1.1.1/dns-query#__agentc_landing__"))
    #expect(serializedText.contains("127.0.0.1/32"))

    // Non-DoH fallback mode when landing blocks port 53
    let fallbackCfg = ProxySidecar.buildMihomoConfig(
      socksPort: 10800,
      dnsPort: nil,
      proxies: proxies,
      primaryName: "__agentc_exit__",
      finalExitName: "__agentc_landing__",
      logLevel: "silent",
      useDoH: false,
      usePrimaryDNSFallback: true
    )
    #expect(fallbackCfg["dns"] == nil)
    #expect(
      fallbackCfg["rules"] as? [String] == [
        "DST-PORT,53,__agentc_exit__",
        "DOMAIN-SUFFIX,stripe.com,__agentc_exit__",
        "DOMAIN-SUFFIX,stripe.network,__agentc_exit__",
        "DOMAIN-SUFFIX,stripecdn.com,__agentc_exit__",
        "MATCH,__agentc_landing__",
      ]
    )
  }

  @Test("ProxySidecar.buildCurlProxyConfig escapes backslashes, quotes, and strips newlines")
  func buildCurlProxyConfigEscaping() {
    let data = ProxySidecar.buildCurlProxyConfig(
      username: #"corp\alice"#,
      password: "pa\"ss\\w\nor\rd"
    )
    let text = String(decoding: data, as: UTF8.self)
    #expect(text == "proxy-user = \"corp\\\\alice:pa\\\"ss\\\\word\"\n")
  }

  @Test("UIService.buildOAuthBrowserLaunchSpec launches browser executable directly with TZ and leak-hardening flags")
  func buildOAuthBrowserLaunchSpecHardening() {
    let dataDir = URL(fileURLWithPath: "/tmp/oauth-test-profile")
    let direct = UIService.buildOAuthBrowserLaunchSpec(
      appPath: "/Applications/Google Chrome.app",
      executablePath: "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
      socks5Port: 23456,
      browserDataDir: dataDir,
      timezone: "America/New_York",
      locale: "en_US.UTF-8",
      baseEnvironment: ["PATH": "/usr/bin"]
    )

    #expect(direct.executablePath == "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome")
    #expect(direct.arguments == [
      "--proxy-server=socks5://127.0.0.1:23456",
      "--host-resolver-rules=MAP * ~NOTFOUND , EXCLUDE 127.0.0.1",
      "--force-webrtc-ip-handling-policy=disable_non_proxied_udp",
      "--lang=en-US",
      "--accept-lang=en-US,en",
      "--user-data-dir=/tmp/oauth-test-profile",
      "--no-first-run",
      "https://claude.ai",
    ])
    #expect(direct.environment["TZ"] == "America/New_York")
    #expect(direct.environment["LANG"] == "en_US.UTF-8")
    #expect(direct.environment["LC_ALL"] == "en_US.UTF-8")
    #expect(direct.environment["LANGUAGE"] == "en_US:en")
    #expect(direct.environment["PATH"] == "/usr/bin")

    let tmpPrefsRoot = FileManager.default.temporaryDirectory
      .appendingPathComponent("agentc-oauth-prefs-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: tmpPrefsRoot) }
    let defaultDir = tmpPrefsRoot.appendingPathComponent("Default", isDirectory: true)
    try? FileManager.default.createDirectory(at: defaultDir, withIntermediateDirectories: true)
    try? Data(#"{"intl":{"selected_languages":"zh-CN,zh"}}"#.utf8)
      .write(to: defaultDir.appendingPathComponent("Preferences"))
    UIService.seedOAuthBrowserEnglishPreferences(in: tmpPrefsRoot)
    let seededData = try? Data(contentsOf: defaultDir.appendingPathComponent("Preferences"))
    let seededObj = (seededData.flatMap { try? JSONSerialization.jsonObject(with: $0) }) as? [String: Any]
    let seededIntl = seededObj?["intl"] as? [String: Any]
    #expect(seededIntl?["selected_languages"] as? String == "en-US,en")
    #expect(seededIntl?["accept_languages"] as? String == "en-US,en")

    let fallback = UIService.buildOAuthBrowserLaunchSpec(
      appPath: "/Applications/Google Chrome.app",
      executablePath: nil,
      socks5Port: 23456,
      browserDataDir: dataDir,
      timezone: "Asia/Tokyo",
      locale: "en_US.UTF-8",
      baseEnvironment: [:]
    )
    #expect(fallback.executablePath == "/usr/bin/open")
    #expect(fallback.arguments.prefix(3) == ["-na", "/Applications/Google Chrome.app", "--args"])
    #expect(fallback.arguments.contains("--host-resolver-rules=MAP * ~NOTFOUND , EXCLUDE 127.0.0.1"))
    #expect(fallback.environment["TZ"] == "Asia/Tokyo")
  }

  @Test("GitWorktreeResolver.hasAbsoluteHostGitPointer distinguishes absolute vs relative .git pointers")
  func detectsAbsoluteWorktreeGitPointer() throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(
      "agentc-wt-detect-\(UUID().uuidString)", isDirectory: true)
    try fm.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }

    // 1. No .git -> false
    let emptyDir = root.appendingPathComponent("empty", isDirectory: true)
    try fm.createDirectory(at: emptyDir, withIntermediateDirectories: true)
    #expect(!GitWorktreeResolver.hasAbsoluteHostGitPointer(at: emptyDir))

    // 2. Regular .git directory -> false
    let normalRepo = root.appendingPathComponent("normal", isDirectory: true)
    try fm.createDirectory(
      at: normalRepo.appendingPathComponent(".git", isDirectory: true),
      withIntermediateDirectories: true
    )
    #expect(!GitWorktreeResolver.hasAbsoluteHostGitPointer(at: normalRepo))

    // 3. Relative .git worktree file -> false
    let relativeWT = root.appendingPathComponent("rel-wt", isDirectory: true)
    try fm.createDirectory(at: relativeWT, withIntermediateDirectories: true)
    try "gitdir: ../normal/.git/worktrees/rel-wt\n".write(
      to: relativeWT.appendingPathComponent(".git"),
      atomically: true,
      encoding: .utf8
    )
    #expect(!GitWorktreeResolver.hasAbsoluteHostGitPointer(at: relativeWT))

    // 4. Absolute .git worktree file -> true
    let absoluteWT = root.appendingPathComponent("abs-wt", isDirectory: true)
    try fm.createDirectory(at: absoluteWT, withIntermediateDirectories: true)
    try "gitdir: /Users/alice/code/normal/.git/worktrees/abs-wt\n".write(
      to: absoluteWT.appendingPathComponent(".git"),
      atomically: true,
      encoding: .utf8
    )
    #expect(GitWorktreeResolver.hasAbsoluteHostGitPointer(at: absoluteWT))
  }

  #if os(macOS)
    @Test("ProxySidecar identifies only agentc-proxy mihomo arguments and reads current process argv")
    func orphanedMihomoArgumentMatching() {
      #expect(
        ProxySidecar.isOrphanedAgentcMihomoArguments([
          "/Applications/agentc.app/Contents/Resources/mihomo",
          "-d", "/var/folders/xx/T/agentc-proxy-61F9B301-6A13-4EF3-93F1-EA209913FB69",
          "-f", "/var/folders/xx/T/agentc-proxy-61F9B301-6A13-4EF3-93F1-EA209913FB69/config.yaml",
        ])
      )
      #expect(
        !ProxySidecar.isOrphanedAgentcMihomoArguments([
          "/Applications/Clash Party.app/Contents/Resources/sidecar/mihomo",
          "-d", "/Users/alice/Library/Application Support/mihomo-party/work",
        ])
      )
      let selfArgs = ProxySidecar.processArguments(for: getpid())
      #expect(selfArgs != nil && !(selfArgs ?? []).isEmpty)
    }
  #endif
}
