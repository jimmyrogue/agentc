import AgentIsolation
import Foundation
import Testing

@testable import agentc

#if canImport(Darwin)
  import Darwin
#endif

@Suite("Tier 1 Local Privacy Hardening, Desktop Runner & Live Isolation Verifier")
struct Tier1IsolationTests {

  // MARK: - SeatbeltNetworkFence Privacy Policies

  @Test("SeatbeltNetworkFence generates hardened and paranoid SBPL without denying kern.hostname")
  func hardenedAndParanoidSBPLGeneration() throws {
    let hardenedPolicy = SeatbeltNetworkFence.PrivacyPolicy(
      level: .hardened,
      realHomePath: "/Users/alice",
      activeProfileDir: "/Users/alice/.agentc/profiles/work-us",
      workspacePath: "/Users/alice/dev/repo",
      desktopMode: false,
      allowSSH: false,
      allowHostKeychain: false,
      allowLaunchServices: false
    )
    let hardened = try #require(
      try SeatbeltNetworkFence.profile(
        mode: .proxyOnly,
        proxyPort: 18080,
        privacy: hardenedPolicy
      )
    )

    // Empirical safety rule: NEVER deny kern.hostname (crashes Node.js v26 & Chromium).
    #expect(!hardened.contains("kern.hostname"))

    // Empirical ordering rule: mDNSResponder denials MUST precede `(deny network-outbound (remote ip))`.
    let mdnsIdx = try #require(
      hardened.range(of: "(deny network-outbound (literal \"/private/var/run/mDNSResponder\"))")?.lowerBound
    )
    let remoteIPIdx = try #require(
      hardened.range(of: "(deny network-outbound (remote ip))")?.lowerBound
    )
    #expect(mdnsIdx < remoteIPIdx)

    // Hardware fingerprint rules.
    #expect(hardened.contains("(deny iokit-get-properties (iokit-registry-entry-class \"IOPlatformExpertDevice\"))"))
    #expect(hardened.contains("IOPlatformUUID"))
    #expect(hardened.contains("(deny nvram-get)"))
    #expect(hardened.contains("(deny syscall-unix (syscall-number SYS_gethostuuid))"))
    #expect(hardened.contains("(deny sysctl-read (sysctl-name \"hw.model\" \"hw.uuid\" \"kern.uuid\") (sysctl-name-prefix \"net.routetable\"))"))
    #expect(hardened.contains("(deny file-read* (subpath \"/Library/Preferences/SystemConfiguration\"))"))
    #expect(hardened.contains("(deny mach-lookup (global-name-prefix \"com.apple.SystemConfiguration.\"))"))

    // Sensitive FS & Keychain vaulting + activeProfileDir allowlist placed AFTER profiles deny.
    #expect(hardened.contains("(deny file-read* file-write* (subpath \"/Users/alice/.ssh\"))"))
    #expect(hardened.contains("(deny file-read* file-write* (subpath \"/Users/alice/.aws\"))"))
    #expect(hardened.contains("(deny file-read* file-write* (subpath \"/Users/alice/.gnupg\"))"))
    #expect(hardened.contains("(deny file-read* file-write* (subpath \"/Users/alice/.kube\"))"))
    #expect(hardened.contains("(deny file-read* file-write* (literal \"/Users/alice/.netrc\"))"))
    #expect(hardened.contains("(deny file-read* file-write* (subpath \"/Users/alice/Library/LaunchAgents\"))"))
    #expect(hardened.contains("(deny file-read* file-write* (literal \"/Users/alice/.agentc/translator.json\"))"))
    #expect(hardened.contains("(deny file-read* file-write* (literal \"/Users/alice/.agentc/vm-proxy.json\"))"))
    #expect(hardened.contains("(deny file-read* file-write* (subpath \"/Users/alice/Library/Keychains\"))"))
    #expect(hardened.contains("com.apple.secd"))

    let profilesDenyIdx = try #require(
      hardened.range(of: "(deny file-read* file-write* (subpath \"/Users/alice/.agentc/profiles\"))")?.lowerBound
    )
    let activeAllowIdx = try #require(
      hardened.range(of: "(allow file-read* file-write* (subpath \"/Users/alice/.agentc/profiles/work-us\"))")?.lowerBound
    )
    #expect(profilesDenyIdx < activeAllowIdx)

    // Mach IPC & LaunchServices blocking.
    #expect(hardened.contains("com.apple.nsurlsessiond"))
    #expect(hardened.contains("(deny distributed-notification-post)"))
    #expect(hardened.contains("(deny job-creation)"))
    #expect(hardened.contains("(deny lsopen)"))
    #expect(hardened.contains("com.apple.coreservices.launchservicesd"))

    // Desktop mode blocks Squirrel/ShipIt while keeping WindowServer open in paranoid mode.
    var desktopParanoidPolicy = hardenedPolicy
    desktopParanoidPolicy.level = .paranoid
    desktopParanoidPolicy.desktopMode = true
    let desktopParanoid = try #require(
      try SeatbeltNetworkFence.profile(
        mode: .proxyOnly,
        proxyPort: 18080,
        privacy: desktopParanoidPolicy
      )
    )
    #expect(desktopParanoid.contains("/Squirrel\\.framework/"))
    #expect(desktopParanoid.contains("\\.ShipIt"))
    #expect(desktopParanoid.contains("(deny iokit-open)"))
    #expect(desktopParanoid.contains("com.apple.pasteboard.1"))
    #expect(desktopParanoid.contains("(deny process-info* (target others))"))
    #expect(desktopParanoid.contains("(deny file-write*)"))
    #expect(desktopParanoid.contains("(allow file-write* (subpath \"/Users/alice/dev/repo\"))"))
    #expect(desktopParanoid.contains("(allow file-write* (subpath \"/private/tmp\"))"))
    #expect(!desktopParanoid.contains("com.apple.windowserver.active"))
    #expect(!desktopParanoid.contains("DerivedData"))

    // Non-desktop paranoid blocks WindowServer and allows DerivedData.
    var cliParanoidPolicy = hardenedPolicy
    cliParanoidPolicy.level = .paranoid
    cliParanoidPolicy.desktopMode = false
    let cliParanoid = try #require(
      try SeatbeltNetworkFence.profile(
        mode: .proxyOnly,
        proxyPort: 18080,
        privacy: cliParanoidPolicy
      )
    )
    #expect(cliParanoid.contains("com.apple.windowserver.active"))
    #expect(cliParanoid.contains("/Users/alice/Library/Developer/Xcode/DerivedData"))

    // Escaping quotes in paths produces valid SBPL string literals.
    let quotedPolicy = SeatbeltNetworkFence.PrivacyPolicy(
      level: .hardened,
      realHomePath: "/Users/al\"ice",
      activeProfileDir: "/Users/al\"ice/.agentc/profiles/p1"
    )
    let quotedProfile = try #require(
      try SeatbeltNetworkFence.profile(mode: .strict, proxyPort: nil, privacy: quotedPolicy)
    )
    #expect(quotedProfile.contains("/Users/al\\\"ice/.ssh"))
  }

  // MARK: - LocalHTTPProxyBridge Domain Denylist

  @Test("LocalHTTPProxyBridge.isBlockedDomain matches exact domains and subdomain suffixes")
  func proxyBridgeBlockedDomainMatching() {
    let blocked: Set<String> = ["sentry.io", "downloads.claude.ai", ".telemetry.example.com."]

    #expect(LocalHTTPProxyBridge.isBlockedDomain("sentry.io", blockedDomains: blocked))
    #expect(LocalHTTPProxyBridge.isBlockedDomain("SENTRY.IO.", blockedDomains: blocked))
    #expect(LocalHTTPProxyBridge.isBlockedDomain("o123.ingest.sentry.io", blockedDomains: blocked))
    #expect(LocalHTTPProxyBridge.isBlockedDomain("downloads.claude.ai", blockedDomains: blocked))
    #expect(LocalHTTPProxyBridge.isBlockedDomain("sub.telemetry.example.com", blockedDomains: blocked))

    // Non-matching or partial suffix tricks MUST NOT match.
    #expect(!LocalHTTPProxyBridge.isBlockedDomain("notsentry.io", blockedDomains: blocked))
    #expect(!LocalHTTPProxyBridge.isBlockedDomain("api.anthropic.com", blockedDomains: blocked))
    #expect(!LocalHTTPProxyBridge.isBlockedDomain("claude.ai", blockedDomains: blocked))
    #expect(!LocalHTTPProxyBridge.isBlockedDomain("sentry.io", blockedDomains: []))
  }

  @Test("LocalHTTPProxyBridge rejects blocked domains with 403 Forbidden live")
  func proxyBridgeLiveBlockedDomainRejection() throws {
    let upstream = try SOCKS5Proxy(url: "socks5://127.0.0.1:1")
    let bridge = try LocalHTTPProxyBridge.start(
      upstream: upstream,
      blockedDomains: ["sentry.io"]
    )
    defer { bridge.stop() }

    let fd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
    try #require(fd >= 0)
    defer { _ = Darwin.close(fd) }
    var addr = sockaddr_in()
    #if canImport(Darwin)
      addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    #endif
    addr.sin_family = sa_family_t(AF_INET)
    addr.sin_port = bridge.port.bigEndian
    addr.sin_addr = in_addr(s_addr: UInt32(0x7f00_0001).bigEndian)
    try #require(
      withUnsafePointer(to: &addr) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
          Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
        }
      } == 0
    )

    let req = Array("CONNECT o123.ingest.sentry.io:443 HTTP/1.1\r\nHost: o123.ingest.sentry.io:443\r\n\r\n".utf8)
    _ = req.withUnsafeBytes { Darwin.send(fd, $0.baseAddress, $0.count, 0) }
    var buf = [UInt8](repeating: 0, count: 256)
    let n = buf.withUnsafeMutableBytes { Darwin.read(fd, $0.baseAddress, $0.count) }
    let resp = String(decoding: buf.prefix(max(0, n)), as: UTF8.self)
    #expect(resp.contains("403 Forbidden"))
  }

  // MARK: - LocalSessionRunner Privacy Policy Resolution

  @Test("LocalSessionRunner resolves privacy mode and per-profile Keychain policy")
  func sessionRunnerPrivacyPolicyResolution() throws {
    let defaultOpts = try SharedOptions.parse(["--local"])
    let hardenedOpts = try SharedOptions.parse(["--local", "--local-privacy", "hardened"])
    let projectHardened = ProjectSettings(agent: .init(localPrivacy: .hardened))

    #expect(LocalSessionRunner.resolvePrivacyMode(options: defaultOpts, projectSettings: nil) == .standard)
    #expect(LocalSessionRunner.resolvePrivacyMode(options: defaultOpts, projectSettings: projectHardened) == .hardened)
    #expect(LocalSessionRunner.resolvePrivacyMode(options: hardenedOpts, projectSettings: nil) == .hardened)

    let tmp = FileManager.default.temporaryDirectory
      .appendingPathComponent("agentc-tier1-kc-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: tmp) }
    let profileDir = tmp.appendingPathComponent("profile", isDirectory: true)
    let profileHome = profileDir.appendingPathComponent("home", isDirectory: true)
    let workspace = tmp.appendingPathComponent("ws", isDirectory: true)
    try FileManager.default.createDirectory(at: profileHome, withIntermediateDirectories: true)

    // Standard returns nil policy.
    #expect(
      LocalSessionRunner.buildPrivacyPolicy(
        mode: .standard, profileDir: profileDir, profileHomeDir: profileHome, workspace: workspace
      ) == nil
    )

    // Hardened without per-profile keychain allows host Keychain for ProfileCredentialSync.
    let hardenedNoLocalKC = try #require(
      LocalSessionRunner.buildPrivacyPolicy(
        mode: .hardened, profileDir: profileDir, profileHomeDir: profileHome, workspace: workspace
      )
    )
    #expect(hardenedNoLocalKC.allowHostKeychain == true)

    // Once per-profile login.keychain-db exists, hardened blocks host Keychain.
    let kcDir = profileHome.appendingPathComponent("Library/Keychains", isDirectory: true)
    try FileManager.default.createDirectory(at: kcDir, withIntermediateDirectories: true)
    try Data("db".utf8).write(to: kcDir.appendingPathComponent("login.keychain-db"))

    let hardenedWithLocalKC = try #require(
      LocalSessionRunner.buildPrivacyPolicy(
        mode: .hardened, profileDir: profileDir, profileHomeDir: profileHome, workspace: workspace
      )
    )
    #expect(hardenedWithLocalKC.allowHostKeychain == false)

    // Paranoid always blocks host Keychain.
    let paranoidPolicy = try #require(
      LocalSessionRunner.buildPrivacyPolicy(
        mode: .paranoid, profileDir: profileDir, profileHomeDir: profileHome, workspace: workspace
      )
    )
    #expect(paranoidPolicy.allowHostKeychain == false)
  }

  // MARK: - LocalDesktopRunner Launch Arguments & Environment

  @Test("LocalDesktopRunner builds hardened Electron/Chromium launch arguments and environment")
  func desktopRunnerArgsAndEnvironment() throws {
    let userDataDir = URL(fileURLWithPath: "/Users/alice/.agentc/profiles/us/claude-desktop")
    let profileHome = URL(fileURLWithPath: "/Users/alice/.agentc/profiles/us/home")

    // Default HOME-isolated launch omits `--user-data-dir` (avoiding non-default data dir telemetry)
    // and passes AppleLanguages/AppleLocale for native NSLocale alignment.
    let defaultHomeArgs = LocalDesktopRunner.buildLaunchArguments(
      proxyPort: 19443,
      userDataDir: nil,
      locale: "en_US.UTF-8",
      preserveAppSandbox: false,
      mockKeychain: false
    )
    #expect(!defaultHomeArgs.contains(where: { $0.hasPrefix("--user-data-dir=") }))
    #expect(defaultHomeArgs.contains("-AppleLanguages"))
    #expect(defaultHomeArgs.contains("(en-US)"))
    #expect(defaultHomeArgs.contains("-AppleLocale"))
    #expect(defaultHomeArgs.contains("en_US"))

    let args = LocalDesktopRunner.buildLaunchArguments(
      proxyPort: 19443,
      userDataDir: userDataDir,
      locale: "en_US.UTF-8",
      preserveAppSandbox: false,
      mockKeychain: false,
      extraArguments: ["--disable-gpu"]
    )
    #expect(args.contains("--proxy-server=http://127.0.0.1:19443"))
    #expect(args.contains("--proxy-bypass-list=<-loopback>"))
    #expect(args.contains("--host-resolver-rules=MAP * ~NOTFOUND , EXCLUDE 127.0.0.1"))
    #expect(args.contains("--user-data-dir=/Users/alice/.agentc/profiles/us/claude-desktop"))
    #expect(args.contains("--disable-quic"))
    #expect(args.contains("--force-webrtc-ip-handling-policy=disable_non_proxied_udp"))
    #expect(args.contains("--lang=en-US"))
    #expect(args.contains("--no-sandbox"))
    #expect(!args.contains("--use-mock-keychain"))
    #expect(args.last == "--disable-gpu")

    // Verify GlobalPreferences plist seeding for macOS NSLocale alignment.
    let tmpHome = FileManager.default.temporaryDirectory
      .appendingPathComponent("agentc-desktop-prefs-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: tmpHome) }
    let plistURL = try #require(
      LocalDesktopRunner.seedGlobalPreferences(in: tmpHome, locale: "en_US.UTF-8")
    )
    let plistData = try Data(contentsOf: plistURL)
    let parsed = try #require(
      try PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any]
    )
    #expect((parsed["AppleLanguages"] as? [String]) == ["en-US"])
    #expect((parsed["AppleLocale"] as? String) == "en_US")

    let sandboxedMockArgs = LocalDesktopRunner.buildLaunchArguments(
      proxyPort: 19443,
      userDataDir: userDataDir,
      locale: "ja_JP.UTF-8",
      preserveAppSandbox: true,
      mockKeychain: true
    )
    #expect(!sandboxedMockArgs.contains("--no-sandbox"))
    #expect(sandboxedMockArgs.contains("--use-mock-keychain"))
    #expect(sandboxedMockArgs.contains("--lang=ja-JP"))

    let env = LocalDesktopRunner.buildDesktopEnvironment(
      baseHostEnvironment: [
        "PATH": "/usr/bin:/bin",
        "HTTP_PROXY": "http://127.0.0.1:7890",
        "__CF_USER_TEXT_ENCODING": "0x1F5:0x19:0x34",
        "XPC_SERVICE_NAME": "com.apple.Terminal",
        "AGENTC_INTERNAL": "strip-me",
        "HOME": "/Users/alice",
      ],
      profileHomeDir: profileHome,
      httpProxyURL: "http://127.0.0.1:19443",
      timezone: "America/Los_Angeles",
      locale: "en_US.UTF-8",
      mockKeychain: false
    )
    #expect(env["AUTO_UPDATE_DISABLED"] == "1")
    #expect(env["HOME"] == profileHome.path)
    #expect(env["HTTP_PROXY"] == "http://127.0.0.1:19443")
    #expect(env["HTTPS_PROXY"] == "http://127.0.0.1:19443")
    #expect(env["ALL_PROXY"] == "http://127.0.0.1:19443")
    #expect(env["NO_PROXY"] == "127.0.0.1,localhost,::1")
    #expect(env["TZ"] == "America/Los_Angeles")
    #expect(env["LANG"] == "en_US.UTF-8")
    #expect(env["LC_ALL"] == "en_US.UTF-8")
    #expect(env["__CF_USER_TEXT_ENCODING"] == nil)
    #expect(env["XPC_SERVICE_NAME"] == nil)
    #expect(env["AGENTC_INTERNAL"] == nil)
  }

  // MARK: - Live macOS IsolationVerifier

  #if os(macOS)
    @Test("IsolationVerifier passes all 9 live kernel and proxy probes under hardened privacy")
    func liveIsolationVerifierHardenedPasses() async throws {
      let report = try await IsolationVerifier.run(privacy: .hardened)
      #expect(report.privacyMode == .hardened)
      #expect(report.probes.count == 9)

      let expectedIDs: Set<String> = [
        "ext_v4_tcp",
        "ext_v6_tcp",
        "ext_udp",
        "mdns_dns",
        "unlisted_loopback",
        "proxy_ssrf_403",
        "hardened_hw_uuid",
        "hardened_fs_vault",
        "hardened_attest_vpn",
      ]
      #expect(Set(report.probes.map(\.id)) == expectedIDs)

      for probe in report.probes {
        #expect(probe.passed, "Probe \(probe.id) failed: \(probe.detail)")
      }
      #expect(report.allPassed, "Verification report failed:\n\(report.formattedSummary())")
    }
  #endif
}
