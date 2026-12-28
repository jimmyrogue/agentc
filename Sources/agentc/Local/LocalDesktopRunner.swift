import AgentIsolation
import ArgumentParser
import Dispatch
import Foundation
import Synchronization

#if canImport(Darwin)
  import Darwin
#elseif canImport(Glibc)
  import Glibc
#elseif canImport(Musl)
  import Musl
#endif

/// Launches a macOS desktop Electron/Chromium app (default: Claude Desktop) inside
/// agentc's proxy sidecar, HTTP→SOCKS5 bridge (with LiveFlow telemetry and updater
/// domain denylist), isolated profile storage, and macOS Seatbelt network + privacy fence.
enum LocalDesktopRunner {
  struct DesktopError: Error, LocalizedError, CustomStringConvertible {
    let message: String
    init(_ message: String) { self.message = message }
    var description: String { message }
    var errorDescription: String? { message }
  }

  struct Request: Sendable {
    var profile: String? = nil
    var profileDir: String? = nil
    var appPath: String? = nil
    var localNetwork: LocalNetworkFenceMode? = nil
    var localPrivacy: LocalPrivacyMode? = nil
    var socks5Proxy: String? = nil
    var socks5Dns: String? = nil
    var timezone: String? = nil
    var locale: String? = nil
    var preserveAppSandbox: Bool = false
    var mockKeychain: Bool = false
    var blockedDomains: [String] = []
    var dryRun: Bool = false
    var suppressMigrationFromClaudec: Bool = false
    var extraArguments: [String] = []
  }

  static let defaultAppPath = "/Applications/Claude.app/Contents/MacOS/Claude"

  /// Default updater feed domains blocked at the loopback HTTP proxy bridge so
  /// Squirrel/ShipIt or Electron auto-updaters cannot silently fetch updates outside policy.
  static let defaultBlockedDomains: Set<String> = [
    "downloads.claude.ai",
    "update.electronjs.org",
  ]

  static func run(_ request: Request) async throws -> Int32 {
    #if !os(macOS)
      throw DesktopError("`agentc desktop` is only supported on macOS.")
    #else
      try MigrationCheck.checkIfNeeded(suppress: request.suppressMigrationFromClaudec)

      let currentDir = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
      let locatedSettings = try ProjectSettings.findLocatedValidated(from: currentDir)
      let projectSettings = locatedSettings?.settings
      let sessionId = UUID().uuidString

      let (profileName, profileDir) = try resolveProfile(
        profile: request.profile,
        profileDir: request.profileDir,
        projectSettings: projectSettings
      )
      let profileHomeDir = profileDir.appendingPathComponent("home", isDirectory: true)
      let userDataDir = profileDir.appendingPathComponent("claude-desktop", isDirectory: true)
      let appExecutable = try resolveAppExecutable(
        explicit: request.appPath,
        requireExists: !request.dryRun
      )
      let blockedDomains = mergedBlockedDomains(request.blockedDomains)

      if !request.dryRun {
        let fm = FileManager.default
        try fm.createDirectory(at: profileHomeDir, withIntermediateDirectories: true)
        try? fm.setAttributes(
          [.posixPermissions: 0o700], ofItemAtPath: profileHomeDir.path)
        try fm.createDirectory(at: userDataDir, withIntermediateDirectories: true)
        try? fm.setAttributes(
          [.posixPermissions: 0o700], ofItemAtPath: userDataDir.path)
        if !request.mockKeychain {
          let keychainsDir = profileHomeDir.appendingPathComponent(
            "Library/Keychains", isDirectory: true)
          try fm.createDirectory(at: keychainsDir, withIntermediateDirectories: true)
          try? fm.setAttributes(
            [.posixPermissions: 0o700], ofItemAtPath: keychainsDir.path)
        }
      }

      var profileIdentity = ProfileIdentityStore.loadOrCreate(in: profileDir)
      let vmProxyConfig = VMProxyStore.load().resolved(for: profileIdentity)
      let privacyMode =
        request.localPrivacy ?? projectSettings?.agent?.localPrivacy ?? .hardened

      // Dry-run prints the resolved launch plan, environment, and SBPL profile without
      // starting ProxySidecar or launching the desktop application.
      if request.dryRun {
        let externalProxy = try resolveExternalSOCKS5Proxy(
          socks5Proxy: request.socks5Proxy,
          socks5Dns: request.socks5Dns,
          projectSettings: projectSettings
        )
        let proxyWillBeActive =
          externalProxy != nil || (vmProxyConfig.enabled && !vmProxyConfig.nodes.isEmpty)
        let fenceMode =
          request.localNetwork
          ?? projectSettings?.agent?.localNetworkFence
          ?? (proxyWillBeActive ? .proxyOnly : .off)
        let previewPort: UInt16? = proxyWillBeActive ? 18080 : nil
        let previewProxyURL: String? = previewPort.map { "http://127.0.0.1:\($0)" }
        let effectiveTimezone =
          try request.timezone.map(OverseasPersona.validateTimezone)
          ?? projectSettings?.agent?.timezone.flatMap { try? OverseasPersona.validateTimezone($0) }
          ?? profileIdentity.boundTimezone
          ?? (proxyWillBeActive ? OverseasPersona.defaultTimezone : nil)
        let effectiveLocale =
          try request.locale.map(OverseasPersona.validateLocale)
          ?? projectSettings?.agent?.locale.flatMap { try? OverseasPersona.validateLocale($0) }
          ?? (proxyWillBeActive ? OverseasPersona.defaultLocale : nil)

        let appArgs = buildLaunchArguments(
          proxyPort: previewPort,
          userDataDir: userDataDir,
          locale: effectiveLocale,
          preserveAppSandbox: request.preserveAppSandbox,
          mockKeychain: request.mockKeychain,
          extraArguments: request.extraArguments
        )
        let env = buildDesktopEnvironment(
          baseHostEnvironment: ProcessInfo.processInfo.environment,
          profileHomeDir: profileHomeDir,
          httpProxyURL: previewProxyURL,
          timezone: effectiveTimezone,
          locale: effectiveLocale,
          mockKeychain: request.mockKeychain
        )
        let privacyPolicy = buildPrivacyPolicy(
          level: privacyMode,
          profileDir: profileDir
        )
        let sbpl = try SeatbeltNetworkFence.profile(
          mode: fenceMode,
          proxyPort: previewPort,
          privacy: privacyPolicy
        )
        let proxyDesc: String
        if let ext = externalProxy {
          proxyDesc = "external socks5://\(ext.host):\(ext.port) (via loopback HTTP bridge)"
        } else if vmProxyConfig.enabled && !vmProxyConfig.nodes.isEmpty {
          proxyDesc = "built-in ProxySidecar (via loopback HTTP bridge)"
        } else {
          proxyDesc = "none (direct)"
        }
        printDryRunPlan(
          profileName: profileName,
          profileDir: profileDir,
          appExecutable: appExecutable,
          proxyDescription: proxyDesc,
          fenceMode: fenceMode,
          privacyMode: privacyMode,
          blockedDomains: blockedDomains,
          launchArguments: appArgs,
          environment: env,
          sbplProfile: sbpl
        )
        return 0
      }

      // 1. Resolve proxy exit and start loopback HTTP→SOCKS5 bridge with domain denylist & LiveFlow.
      var socks5Proxy: SOCKS5Proxy?
      var proxySidecar: ProxySidecar?
      var httpBridge: LocalHTTPProxyBridge?
      var httpProxyURL: String?
      var httpProxyPort: UInt16?

      if request.socks5Proxy == nil, vmProxyConfig.enabled, !vmProxyConfig.nodes.isEmpty {
        let sidecar = try await ProxySidecar.start(
          config: vmProxyConfig,
          logLevel: "warning",
          sessionId: sessionId,
          workspacePath: userDataDir.path,
          streamErrorsToTelemetry: true
        )
        proxySidecar = sidecar
        socks5Proxy = sidecar.socks5Proxy
        let bridge = try LocalHTTPProxyBridge.start(
          upstream: sidecar.socks5Proxy,
          telemetry: .init(
            sessionId: sessionId,
            workspacePath: userDataDir.path,
            profile: profileName,
            agent: "claude-desktop",
            routeLabel: sidecar.routeLabel
          ),
          blockedDomains: blockedDomains
        )
        httpBridge = bridge
        httpProxyPort = bridge.port
        httpProxyURL = bridge.proxyURL
        logger.info(
          "Desktop proxy ready on \(bridge.proxyURL) → '\(sidecar.selectedNodeName)' (LiveFlow enabled, \(blockedDomains.count) blocked domains)"
        )
      } else if let extProxy = try resolveExternalSOCKS5Proxy(
        socks5Proxy: request.socks5Proxy,
        socks5Dns: request.socks5Dns,
        projectSettings: projectSettings
      ) {
        socks5Proxy = extProxy
        let bridge = try LocalHTTPProxyBridge.start(
          upstream: extProxy,
          telemetry: .init(
            sessionId: sessionId,
            workspacePath: userDataDir.path,
            profile: profileName,
            agent: "claude-desktop",
            routeLabel: "\(extProxy.host):\(extProxy.port)"
          ),
          blockedDomains: blockedDomains
        )
        httpBridge = bridge
        httpProxyPort = bridge.port
        httpProxyURL = bridge.proxyURL
        logger.info(
          "Desktop HTTP→SOCKS5 bridge ready on \(bridge.proxyURL) → \(extProxy.host):\(extProxy.port)"
        )
      }
      defer {
        httpBridge?.stop()
        proxySidecar?.stop()
      }

      // 2. Enforce strict region guard & bound country code, and auto-sync timezone.
      let strictRegionGuard = projectSettings?.agent?.strictRegionGuard == true
      var autoSyncedTimezone: String?
      if socks5Proxy != nil {
        let geo: RouteGeoSnapshot?
        let routeDesc: String
        if let sidecar = proxySidecar {
          routeDesc = sidecar.routeLabel
          geo = await ProxySidecar.resolveCachedOrLiveGeo(
            sidecar: sidecar,
            config: vmProxyConfig,
            maxCacheAgeSeconds: strictRegionGuard ? 900 : 7 * 86400
          )
        } else if let extProxy = socks5Proxy {
          routeDesc = "\(extProxy.host):\(extProxy.port)"
          geo = await ProxySidecar.probeGeoOverExternalSOCKS5(socks5Proxy: extProxy)
        } else {
          routeDesc = ""
          geo = nil
        }

        if let geo {
          let exitCountry = geo.countryCode?.uppercased()
          if request.timezone == nil, vmProxyConfig.autoSyncTimezone,
            let validTZ = try? OverseasPersona.validateTimezone(geo.timezone)
          {
            autoSyncedTimezone = validTZ
            logger.info("Desktop mode synced TZ='\(validTZ)' for route '\(routeDesc)'")
          }
          if strictRegionGuard {
            if let cc = exitCountry, ProxySidecar.unsupportedRegionCodes.contains(cc) {
              throw ValidationError(
                "Strict region guard blocked desktop launch: proxy exit region '\(cc)' is unsupported."
              )
            }
            if let bound = profileIdentity.boundCountryCode?.uppercased(), !bound.isEmpty,
              let cc = exitCountry, !cc.isEmpty, bound != cc
            {
              throw ValidationError(
                "Strict region guard blocked desktop launch: profile '\(profileName)' is bound to \(bound) but proxy exits in \(cc)."
              )
            }
          }
          let (prevCountry, updatedIdentity) = ProfileIdentityStore.recordRoute(
            in: profileDir,
            countryCode: geo.countryCode,
            timezone: geo.timezone,
            exitIP: geo.exitIP
          )
          profileIdentity = updatedIdentity
          if let prevCountry, let curCountry = exitCountry,
            !prevCountry.isEmpty, prevCountry != curCountry
          {
            logger.warning(
              "Profile '\(profileName)' exit region changed from \(prevCountry) to \(curCountry) (\(geo.exitIP ?? "-"))"
            )
          }
        } else if strictRegionGuard {
          throw ValidationError(
            "Strict region guard blocked desktop launch: unable to verify proxy exit region."
          )
        }
      } else if strictRegionGuard {
        throw ValidationError("Strict region guard blocked desktop launch: no proxy is active.")
      } else if let bound = profileIdentity.boundCountryCode?.uppercased(), !bound.isEmpty {
        throw ValidationError(
          "Blocked direct host desktop launch: profile '\(profileName)' is bound to \(bound). Enable proxy or reset profile identity before launching."
        )
      }

      // 3. Build Chromium/Electron flags, environment, and Seatbelt desktop privacy fence.
      let effectiveTimezone =
        try request.timezone.map(OverseasPersona.validateTimezone)
        ?? projectSettings?.agent?.timezone.flatMap { try? OverseasPersona.validateTimezone($0) }
        ?? autoSyncedTimezone
        ?? profileIdentity.boundTimezone
        ?? (socks5Proxy != nil ? OverseasPersona.defaultTimezone : nil)
      let effectiveLocale =
        try request.locale.map(OverseasPersona.validateLocale)
        ?? projectSettings?.agent?.locale.flatMap { try? OverseasPersona.validateLocale($0) }
        ?? (socks5Proxy != nil ? OverseasPersona.defaultLocale : nil)

      // Seed macOS per-profile GlobalPreferences so native NSLocale/CFPreferences matches
      // the overseas persona instead of leaking the host's AppleLocale / AppleLanguages.
      seedGlobalPreferences(in: profileHomeDir, locale: effectiveLocale)

      // Because HOME is already isolated to profileHomeDir, omit `--user-data-dir` so
      // Electron uses its natural default `$HOME/Library/Application Support/Claude` path
      // without triggering non-default user-data-dir telemetry flags.
      let appArguments = buildLaunchArguments(
        proxyPort: httpProxyPort,
        userDataDir: nil,
        locale: effectiveLocale,
        preserveAppSandbox: request.preserveAppSandbox,
        mockKeychain: request.mockKeychain,
        extraArguments: request.extraArguments
      )
      let processEnv = buildDesktopEnvironment(
        baseHostEnvironment: ProcessInfo.processInfo.environment,
        profileHomeDir: profileHomeDir,
        httpProxyURL: httpProxyURL,
        timezone: effectiveTimezone,
        locale: effectiveLocale,
        mockKeychain: request.mockKeychain
      )

      let fenceMode =
        request.localNetwork
        ?? projectSettings?.agent?.localNetworkFence
        ?? (socks5Proxy != nil ? .proxyOnly : .off)
      let privacyPolicy = buildPrivacyPolicy(
        level: privacyMode,
        profileDir: profileDir
      )
      let (launchExecutable, launchArguments) = try SeatbeltNetworkFence.wrapCommand(
        executable: appExecutable.path,
        arguments: appArguments,
        mode: fenceMode,
        proxyPort: httpProxyPort,
        privacy: privacyPolicy
      )

      logger.info(
        "Launching \(appExecutable.lastPathComponent) with Seatbelt desktop fence (network=\(fenceMode.rawValue), privacy=\(privacyMode.rawValue)) for profile '\(profileName)'"
      )

      TelemetryStore.shared.recordSessionStart(
        TelemetrySessionRecord(
          sessionId: sessionId,
          pid: getpid(),
          mode: "desktop",
          workspacePath: userDataDir.path,
          workspaceName: appExecutable.lastPathComponent,
          profile: profileName,
          configurations: ["claude-desktop"],
          primaryAgent: "claude-desktop",
          image: "desktop:\(fenceMode.rawValue):\(privacyMode.rawValue)",
          runtime: "local-desktop"
        )
      )

      let stopRequested = LockedBox(false)
      do {
        let exitCode = try await runDesktopProcess(
          executable: launchExecutable,
          arguments: launchArguments,
          cwd: profileDir,
          environment: processEnv,
          stopRequested: stopRequested
        )
        TelemetryStore.shared.recordSessionEnd(
          sessionId: sessionId,
          exitCode: exitCode,
          stopRequested: stopRequested.value
        )
        return exitCode
      } catch {
        TelemetryStore.shared.recordSessionEnd(
          sessionId: sessionId,
          exitCode: 1,
          errorMessage: stopRequested.value ? nil : error.localizedDescription,
          stopRequested: stopRequested.value
        )
        throw error
      }
    #endif
  }

  // MARK: - Testable Builders

  static func mergedBlockedDomains(_ extra: [String]) -> Set<String> {
    var result = defaultBlockedDomains
    for item in extra {
      for part in item.split(separator: ",") {
        var cleaned = part.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        while cleaned.hasPrefix(".") { cleaned.removeFirst() }
        while cleaned.hasSuffix(".") { cleaned.removeLast() }
        if !cleaned.isEmpty {
          result.insert(cleaned)
        }
      }
    }
    return result
  }

  static func chromiumLanguage(from locale: String?) -> String {
    guard let raw = locale?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
      return "en-US"
    }
    let withoutEncoding = raw.split(separator: ".", maxSplits: 1).first.map(String.init) ?? raw
    let normalized = withoutEncoding.replacingOccurrences(of: "_", with: "-")
    return normalized.isEmpty ? "en-US" : normalized
  }

  static func appleLocaleIdentifier(from locale: String?) -> String {
    guard let raw = locale?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
      return "en_US"
    }
    let withoutEncoding = raw.split(separator: ".", maxSplits: 1).first.map(String.init) ?? raw
    let normalized = withoutEncoding.replacingOccurrences(of: "-", with: "_")
    return normalized.isEmpty ? "en_US" : normalized
  }

  /// Writes `<profileHomeDir>/Library/Preferences/.GlobalPreferences.plist` with overseas
  /// `AppleLanguages` and `AppleLocale` so macOS Foundation/AppKit `NSLocale.current` matches
  /// the session's proxy region instead of falling back to the host Mac's locale/country.
  @discardableResult
  static func seedGlobalPreferences(in profileHomeDir: URL, locale: String?) -> URL? {
    let prefsDir = profileHomeDir
      .appendingPathComponent("Library", isDirectory: true)
      .appendingPathComponent("Preferences", isDirectory: true)
    let fm = FileManager.default
    do {
      try fm.createDirectory(at: prefsDir, withIntermediateDirectories: true)
      try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: prefsDir.path)
      let plistURL = prefsDir.appendingPathComponent(".GlobalPreferences.plist")
      let lang = chromiumLanguage(from: locale)
      let appleLocale = appleLocaleIdentifier(from: locale)
      let dict: [String: Any] = [
        "AppleLanguages": [lang],
        "AppleLocale": appleLocale,
      ]
      let data = try PropertyListSerialization.data(
        fromPropertyList: dict, format: .binary, options: 0
      )
      ProfileCredentialSync.writePrivateFile(data, to: plistURL)
      return plistURL
    } catch {
      return nil
    }
  }

  static func buildLaunchArguments(
    proxyPort: UInt16?,
    userDataDir: URL? = nil,
    locale: String?,
    preserveAppSandbox: Bool = false,
    mockKeychain: Bool = false,
    extraArguments: [String] = []
  ) -> [String] {
    var args: [String] = []
    if let proxyPort, proxyPort > 0 {
      args.append("--proxy-server=http://127.0.0.1:\(proxyPort)")
      args.append("--proxy-bypass-list=<-loopback>")
      args.append("--host-resolver-rules=MAP * ~NOTFOUND , EXCLUDE 127.0.0.1")
    }
    if let userDataDir {
      args.append("--user-data-dir=\(userDataDir.path)")
    }
    args.append("--disable-quic")
    args.append("--force-webrtc-ip-handling-policy=disable_non_proxied_udp")
    let lang = chromiumLanguage(from: locale)
    let appleLocale = appleLocaleIdentifier(from: locale)
    args.append("--lang=\(lang)")
    // Override macOS NSUserDefaults/NSLocale language and country at launch so native modules
    // observe the overseas region rather than the host Mac's system country/language.
    args.append(contentsOf: ["-AppleLanguages", "(\(lang))", "-AppleLocale", appleLocale])
    if !preserveAppSandbox {
      args.append("--no-sandbox")
    }
    if mockKeychain {
      args.append("--use-mock-keychain")
    }
    args.append(contentsOf: extraArguments)
    return args
  }

  static func buildDesktopEnvironment(
    baseHostEnvironment: [String: String],
    profileHomeDir: URL,
    httpProxyURL: String?,
    timezone: String?,
    locale: String?,
    mockKeychain: Bool = false
  ) -> [String: String] {
    let lowerProxyKeys: Set<String> = [
      "http_proxy", "https_proxy", "all_proxy", "no_proxy",
      "ftp_proxy", "rsync_proxy", "npm_config_proxy", "npm_config_https_proxy",
      "pip_proxy", "goproxy",
    ]
    let strippedHostMetadataKeys: Set<String> = [
      "__CF_USER_TEXT_ENCODING",
      "Apple_PubSub_Socket_Render",
      "XPC_FLAGS",
      "XPC_SERVICE_NAME",
      "CFBundleIdentifier",
      "SECURITYSESSIONID",
      "LaunchInstanceID",
      "TERM_SESSION_ID",
    ]
    let strippedHostAuthKeys: Set<String> = [
      "CLAUDE_CONFIG_DIR",
      "CODEX_HOME",
      "ANTHROPIC_API_KEY",
      "ANTHROPIC_AUTH_TOKEN",
      "ANTHROPIC_BASE_URL",
      "CLAUDE_CODE_OAUTH_TOKEN",
    ]

    var env = baseHostEnvironment.filter { key, _ in
      let upper = key.uppercased()
      let lower = key.lowercased()
      if upper.hasPrefix("AGENTC_") { return false }
      if upper.hasPrefix("OTEL_") { return false }
      if lowerProxyKeys.contains(lower) { return false }
      if strippedHostMetadataKeys.contains(key) { return false }
      if strippedHostAuthKeys.contains(key) { return false }
      return true
    }

    env["AUTO_UPDATE_DISABLED"] = "1"

    // Isolate HOME so Electron stores preferences and its Keychain DB under
    // `<profileHomeDir>/Library/Keychains/login.keychain-db` instead of touching host Keychain.
    env["HOME"] = profileHomeDir.path
    _ = mockKeychain

    if let httpProxyURL, !httpProxyURL.isEmpty {
      env["HTTP_PROXY"] = httpProxyURL
      env["HTTPS_PROXY"] = httpProxyURL
      env["http_proxy"] = httpProxyURL
      env["https_proxy"] = httpProxyURL
      env["ALL_PROXY"] = httpProxyURL
      env["all_proxy"] = httpProxyURL
      env["NO_PROXY"] = "127.0.0.1,localhost,::1"
      env["no_proxy"] = "127.0.0.1,localhost,::1"
    }

    if let timezone, !timezone.isEmpty {
      env["TZ"] = timezone
    }
    if let locale, !locale.isEmpty {
      env["LANG"] = locale
      env["LC_ALL"] = locale
      env["LC_CTYPE"] = locale
      let base = locale.split(separator: ".").first.map(String.init) ?? "en_US"
      let short = base.split(separator: "_").first.map(String.init) ?? "en"
      env["LANGUAGE"] = base == short ? base : "\(base):\(short)"
    }

    return env
  }

  static func buildPrivacyPolicy(
    level: LocalPrivacyMode,
    profileDir: URL,
    realHomePath: String = MigrationCheck.homeDir.path
  ) -> SeatbeltNetworkFence.PrivacyPolicy? {
    guard level != .standard else { return nil }
    return SeatbeltNetworkFence.PrivacyPolicy(
      level: level,
      realHomePath: realHomePath,
      activeProfileDir: profileDir.path,
      workspacePath: nil,
      desktopMode: true,
      allowSSH: false,
      allowHostKeychain: false,
      allowLaunchServices: false
    )
  }

  static func resolveAppExecutable(
    explicit: String?,
    homeDirectory: URL = MigrationCheck.homeDir,
    requireExists: Bool = true
  ) throws -> URL {
    let fm = FileManager.default
    if let rawExplicit = explicit?.trimmingCharacters(in: .whitespacesAndNewlines),
      !rawExplicit.isEmpty
    {
      let expanded: String
      if rawExplicit == "~" {
        expanded = homeDirectory.path
      } else if rawExplicit.hasPrefix("~/") {
        expanded = homeDirectory.appendingPathComponent(String(rawExplicit.dropFirst(2))).path
      } else {
        expanded = rawExplicit
      }
      var candidate = URL(fileURLWithPath: expanded)
      if candidate.pathExtension.lowercased() == "app" {
        let infoPlistURL = candidate.appendingPathComponent("Contents/Info.plist")
        var binaryName = candidate.deletingPathExtension().lastPathComponent
        if let data = try? Data(contentsOf: infoPlistURL),
          let plist = try? PropertyListSerialization.propertyList(from: data, format: nil)
            as? [String: Any],
          let execName = plist["CFBundleExecutable"] as? String,
          !execName.isEmpty
        {
          binaryName = execName
        }
        candidate = candidate.appendingPathComponent("Contents/MacOS/\(binaryName)")
      }
      if requireExists && !fm.isExecutableFile(atPath: candidate.path) {
        throw DesktopError(
          "Desktop app executable not found or not executable at '\(candidate.path)'."
        )
      }
      return candidate
    }

    let defaultCandidates = [
      URL(fileURLWithPath: defaultAppPath),
      homeDirectory.appendingPathComponent("Applications/Claude.app/Contents/MacOS/Claude"),
    ]
    for candidate in defaultCandidates where fm.isExecutableFile(atPath: candidate.path) {
      return candidate
    }
    if !requireExists {
      return URL(fileURLWithPath: defaultAppPath)
    }
    throw DesktopError(
      "Claude Desktop was not found at \(defaultAppPath). Install Claude Desktop or pass --app <path>."
    )
  }

  // MARK: - Private Helpers

  private static func resolveProfile(
    profile: String?,
    profileDir: String?,
    projectSettings: ProjectSettings?
  ) throws -> (name: String, dir: URL) {
    if let dir = profileDir, !dir.isEmpty {
      let url = URL(fileURLWithPath: dir)
      return (url.lastPathComponent, url)
    }
    let name = (profile ?? projectSettings?.agent?.profile ?? "default")
      .trimmingCharacters(in: .whitespacesAndNewlines)
    guard !name.isEmpty, name != ".", name != "..",
      !name.contains("/"), !name.contains("\\"), !name.contains("\0")
    else {
      throw ValidationError(
        "Invalid profile name '\(name)'. Profile names must not contain path separators or traversal segments."
      )
    }
    return (name, MigrationCheck.homeDir.appending(path: ".agentc/profiles/\(name)"))
  }

  private static func resolveExternalSOCKS5Proxy(
    socks5Proxy: String?,
    socks5Dns: String?,
    projectSettings: ProjectSettings?,
    environment: [String: String] = ProcessInfo.processInfo.environment
  ) throws -> SOCKS5Proxy? {
    let envProxy = environment["AGENTC_SOCKS5_PROXY"]?.trimmingCharacters(in: .whitespacesAndNewlines)
    let envDNS = environment["AGENTC_SOCKS5_DNS"]?.trimmingCharacters(in: .whitespacesAndNewlines)
    let dnsEndpoint =
      socks5Dns ?? projectSettings?.agent?.socks5Dns
      ?? (envDNS?.isEmpty == false ? envDNS : nil)
    guard
      let value = socks5Proxy ?? projectSettings?.agent?.socks5Proxy
        ?? (envProxy?.isEmpty == false ? envProxy : nil)
    else {
      return nil
    }
    let dns = try dnsEndpoint.map { try SOCKS5DNS(url: $0) } ?? .default
    return try SOCKS5Proxy(url: value, environment: environment, dns: dns)
  }

  private static func printDryRunPlan(
    profileName: String,
    profileDir: URL,
    appExecutable: URL,
    proxyDescription: String,
    fenceMode: LocalNetworkFenceMode,
    privacyMode: LocalPrivacyMode,
    blockedDomains: Set<String>,
    launchArguments: [String],
    environment: [String: String],
    sbplProfile: String?
  ) {
    print("agentc desktop --dry-run")
    print("  Profile:         \(profileName) (\(profileDir.path))")
    print("  Executable:      \(appExecutable.path)")
    print("  Proxy:           \(proxyDescription)")
    print("  Network Fence:   \(fenceMode.rawValue)")
    print("  Privacy Mode:    \(privacyMode.rawValue) (desktopMode=true)")
    print("  Blocked Domains: \(blockedDomains.sorted().joined(separator: ", "))")
    print("  Arguments:")
    for arg in launchArguments {
      print("    \(arg)")
    }
    print("  Key Environment:")
    let interestingKeys = [
      "HOME", "HTTP_PROXY", "HTTPS_PROXY", "ALL_PROXY", "NO_PROXY",
      "AUTO_UPDATE_DISABLED", "TZ", "LANG", "LC_ALL",
    ]
    for key in interestingKeys {
      if let value = environment[key] {
        print("    \(key)=\(value)")
      }
    }
    if let sbplProfile {
      print("  Seatbelt Profile (SBPL):")
      for line in sbplProfile.split(separator: "\n", omittingEmptySubsequences: false) {
        print("    \(line)")
      }
    } else {
      print("  Seatbelt Profile (SBPL): <disabled>")
    }
  }

  private final class LockedBox<Value: Sendable>: Sendable {
    private let storage: Mutex<Value>
    init(_ initial: Value) { self.storage = Mutex(initial) }
    var value: Value {
      get { storage.withLock { $0 } }
      set { storage.withLock { $0 = newValue } }
    }
  }

  private static func runDesktopProcess(
    executable: String,
    arguments: [String],
    cwd: URL,
    environment: [String: String],
    stopRequested: LockedBox<Bool>
  ) async throws -> Int32 {
    let signals: [Int32] = [SIGINT, SIGTERM, SIGHUP]
    let prevHandlers = signals.map { signal($0, SIG_IGN) }
    defer {
      for (sig, prev) in zip(signals, prevHandlers) {
        signal(sig, prev)
      }
    }

    let pidBox = LockedBox<pid_t?>(nil)
    let sources = signals.map { sig -> any DispatchSourceSignal in
      let src = DispatchSource.makeSignalSource(signal: sig, queue: .global())
      src.setEventHandler {
        stopRequested.value = true
        if let pid = pidBox.value, pid > 1 {
          _ = kill(pid, SIGTERM)
        }
      }
      src.resume()
      return src
    }
    defer {
      for src in sources { src.cancel() }
    }

    let process = Process()
    process.executableURL = URL(fileURLWithPath: executable)
    process.arguments = arguments
    process.currentDirectoryURL = cwd
    process.environment = environment
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = FileHandle.standardOutput
    process.standardError = FileHandle.standardError

    return try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { continuation in
        process.terminationHandler = { finished in
          let code: Int32
          if finished.terminationReason == .uncaughtSignal {
            code = 128 + finished.terminationStatus
          } else {
            code = finished.terminationStatus
          }
          continuation.resume(returning: code)
        }
        do {
          try process.run()
          let pid = process.processIdentifier
          pidBox.value = pid
          if stopRequested.value && pid > 1 {
            _ = kill(pid, SIGTERM)
          }
        } catch {
          process.terminationHandler = nil
          continuation.resume(
            throwing: DesktopError("Failed to launch '\(executable)': \(error.localizedDescription)")
          )
        }
      }
    } onCancel: {
      stopRequested.value = true
      if let pid = pidBox.value, pid > 1 {
        _ = kill(pid, SIGTERM)
      }
    }
  }
}
