import AgentIsolation
import ArgumentParser
import Dispatch
import Foundation
import Synchronization

#if canImport(CryptoKit)
  import CryptoKit
#endif

#if canImport(Darwin)
  import Darwin
#elseif canImport(Glibc)
  import Glibc
#elseif canImport(Musl)
  import Musl
#endif

/// Runs an agent natively on the macOS host (zero VM disk overhead, full access to APFS,
/// Xcode, simulators, physical devices, and local MCP) while keeping network identity,
/// overseas exit routing, profile config isolation, and kernel-level outbound fencing intact.
enum LocalSessionRunner {
  struct LocalError: Error, LocalizedError, CustomStringConvertible {
    let message: String
    init(_ message: String) { self.message = message }
    var description: String { message }
    var errorDescription: String? { message }
  }

  /// Resolves the active execution mode: CLI `--local` / `--vm` → project settings → `.vm`.
  static func resolveExecutionMode(
    options: SharedOptions,
    projectSettings: ProjectSettings?
  ) throws -> ExecutionMode {
    if options.local && options.vm {
      throw ValidationError("Cannot combine --local and --vm; choose one execution mode.")
    }
    if options.local { return .local }
    if options.vm { return .vm }
    return projectSettings?.agent?.executionMode ?? .vm
  }

  /// Resolves the Seatbelt network fence mode: CLI `--local-network` → project settings → `.proxyOnly`.
  static func resolveFenceMode(
    options: SharedOptions,
    projectSettings: ProjectSettings?,
    proxyActive: Bool
  ) -> LocalNetworkFenceMode {
    if let explicit = options.localNetwork {
      return explicit
    }
    if let configured = projectSettings?.agent?.localNetworkFence {
      return configured
    }
    return proxyActive ? .proxyOnly : .off
  }

  /// Resolves the Seatbelt privacy hardening mode: CLI `--local-privacy` → project settings → `.standard`.
  static func resolvePrivacyMode(
    options: SharedOptions,
    projectSettings: ProjectSettings?
  ) -> LocalPrivacyMode {
    options.localPrivacy ?? projectSettings?.agent?.localPrivacy ?? .standard
  }

  /// Builds the Seatbelt privacy policy for a local CLI session.
  ///
  /// In `.standard` mode, returns `nil` (network fence only).
  /// In `.hardened` mode, keeps host Keychain accessible only when no isolated per-profile
  /// keychain exists at `<profileHomeDir>/Library/Keychains/login.keychain-db`, so existing
  /// `ProfileCredentialSync` Keychain entries keep working seamlessly.
  /// In `.paranoid` mode, host Keychain is always blocked.
  static func buildPrivacyPolicy(
    mode: LocalPrivacyMode,
    profileDir: URL,
    profileHomeDir: URL,
    workspace: URL,
    realHomePath: String = MigrationCheck.homeDir.path
  ) -> SeatbeltNetworkFence.PrivacyPolicy? {
    guard mode != .standard else { return nil }
    let perProfileKeychainPath = ProfileKeychainStore.keychainURL(profileHomeDir: profileHomeDir).path
    let legacyProfileKeychainPath = profileHomeDir
      .appendingPathComponent("Library/Keychains/login.keychain-db").path
    let hasPerProfileKeychain =
      FileManager.default.fileExists(atPath: perProfileKeychainPath)
      || FileManager.default.fileExists(atPath: legacyProfileKeychainPath)
    let allowHostKeychain = (mode == .hardened) && !hasPerProfileKeychain
    return SeatbeltNetworkFence.PrivacyPolicy(
      level: mode,
      realHomePath: realHomePath,
      activeProfileDir: profileDir.path,
      workspacePath: workspace.path,
      desktopMode: false,
      allowSSH: false,
      allowHostKeychain: allowHostKeychain,
      allowLaunchServices: false
    )
  }

  static func run(
    options: SharedOptions,
    configurationsPositional: String?,
    arguments: [String],
    entrypoint: [String]? = nil
  ) async throws -> Int32 {
    try MigrationCheck.checkIfNeeded(suppress: options.suppressMigrationFromClaudec)

    let locatedSettings = try options.loadLocatedProjectSettings()
    let projectSettings = locatedSettings?.settings
    let sessionId = UUID().uuidString
    let (workspace, workingSubdirectory) = options.resolveWorkspaceAndSubdirectory(
      located: locatedSettings)
    let workingDirectory: URL
    if let sub = workingSubdirectory, !sub.isEmpty {
      workingDirectory = workspace.appendingPathComponent(sub, isDirectory: true)
    } else {
      workingDirectory = workspace
    }

    let (profileName, profileDir) = try options.resolveProfile(projectSettings: projectSettings)
    let profileHomeDir = profileDir.appendingPathComponent("home", isDirectory: true)
    try FileManager.default.createDirectory(at: profileHomeDir, withIntermediateDirectories: true)
    try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: profileHomeDir.path)
    var profileIdentity = ProfileIdentityStore.loadOrCreate(in: profileDir)

    let configNames = options.resolveConfigurations(
      positional: configurationsPositional, profileDir: profileDir,
      projectSettings: projectSettings)
    let knownAgents: Set<String> = ["claude", "codex", "copilot", "agy"]
    let primaryAgent =
      entrypoint != nil
      ? "shell"
      : (configNames.last(where: { knownAgents.contains($0) }) ?? configNames.last ?? "claude")

    // 1. Resolve proxy exit (same priority as VM mode: explicit --socks5-proxy > built-in ProxySidecar > project socks5Proxy).
    var socks5Proxy: SOCKS5Proxy?
    var proxySidecar: ProxySidecar?
    var httpBridge: LocalHTTPProxyBridge?
    var httpProxyURL: String?
    var httpProxyPort: UInt16?
    var allProxyURL: String?

    let vmProxyConfig = VMProxyStore.load().resolved(for: profileIdentity)
    if options.socks5Proxy == nil, vmProxyConfig.enabled, !vmProxyConfig.nodes.isEmpty {
      let sidecar = try await ProxySidecar.start(
        config: vmProxyConfig,
        logLevel: "warning",
        sessionId: sessionId,
        workspacePath: workspace.path,
        streamErrorsToTelemetry: true
      )
      proxySidecar = sidecar
      socks5Proxy = sidecar.socks5Proxy
      // Front mihomo with LocalHTTPProxyBridge so every outbound CONNECT/HTTP request
      // is reported in real time to Monitor → LiveFlow with sub-millisecond loopback cost.
      let bridge = try LocalHTTPProxyBridge.start(
        upstream: sidecar.socks5Proxy,
        telemetry: .init(
          sessionId: sessionId,
          workspacePath: workspace.path,
          profile: profileName,
          agent: primaryAgent,
          routeLabel: sidecar.routeLabel
        )
      )
      httpBridge = bridge
      httpProxyPort = bridge.port
      httpProxyURL = bridge.proxyURL
      allProxyURL = bridge.proxyURL
      logger.info(
        "Local mode proxy ready on \(bridge.proxyURL) → '\(sidecar.selectedNodeName)' (LiveFlow enabled)"
      )
    } else if let extProxy = try resolveExternalSOCKS5Proxy(
      options: options, projectSettings: projectSettings)
    {
      socks5Proxy = extProxy
      let bridge = try LocalHTTPProxyBridge.start(
        upstream: extProxy,
        telemetry: .init(
          sessionId: sessionId,
          workspacePath: workspace.path,
          profile: profileName,
          agent: primaryAgent,
          routeLabel: "\(extProxy.host):\(extProxy.port)"
        )
      )
      httpBridge = bridge
      httpProxyPort = bridge.port
      httpProxyURL = bridge.proxyURL
      allProxyURL = bridge.proxyURL
      logger.info(
        "Local mode HTTP→SOCKS5 bridge ready on \(bridge.proxyURL) → \(extProxy.host):\(extProxy.port)"
      )
    }
    defer {
      httpBridge?.stop()
      proxySidecar?.stop()
    }

    // 2. Enforce region guard & auto-sync timezone from exit IP (identical safety guarantees to VM mode).
    let strictRegionGuard = projectSettings?.agent?.strictRegionGuard == true
    var autoSyncedTimezone: String?
    var resolvedExitCountry: String?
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
        resolvedExitCountry = geo.countryCode?.uppercased()
        if options.timezone == nil, vmProxyConfig.autoSyncTimezone,
          let validTZ = try? OverseasPersona.validateTimezone(geo.timezone)
        {
          autoSyncedTimezone = validTZ
          logger.info("Local mode synced TZ='\(validTZ)' for route '\(routeDesc)'")
        }
        if strictRegionGuard {
          if let cc = resolvedExitCountry, ProxySidecar.unsupportedRegionCodes.contains(cc) {
            throw ValidationError(
              "Strict region guard blocked launch: proxy exit region '\(cc)' is unsupported."
            )
          }
          if let bound = profileIdentity.boundCountryCode?.uppercased(), !bound.isEmpty,
            let cc = resolvedExitCountry, !cc.isEmpty, bound != cc
          {
            throw ValidationError(
              "Strict region guard blocked launch: profile '\(profileName)' is bound to \(bound) but proxy exits in \(cc)."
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
        if let prevCountry, let curCountry = geo.countryCode?.uppercased(),
          !prevCountry.isEmpty, prevCountry != curCountry
        {
          logger.warning(
            "Profile '\(profileName)' exit region changed from \(prevCountry) to \(curCountry) (\(geo.exitIP ?? "-"))"
          )
        }
      } else if strictRegionGuard {
        throw ValidationError(
          "Strict region guard blocked launch: unable to verify proxy exit region."
        )
      }
    } else if strictRegionGuard {
      throw ValidationError("Strict region guard blocked launch: no proxy is active.")
    } else if let bound = profileIdentity.boundCountryCode?.uppercased(), !bound.isEmpty {
      throw ValidationError(
        "Blocked direct host network launch: profile '\(profileName)' is bound to \(bound). Enable proxy or reset profile identity before launching."
      )
    }

    // 3. Auto-install native macOS Claude CLI into ~/.agentc/bin/claude on first local launch
    //    if missing (keeps any ~/.local/bin/claude leak-guard stub untouched), then resolve command.
    if entrypoint == nil, primaryAgent.lowercased() == "claude",
      resolveHostBinary(named: "claude") == nil
    {
      logger.info("Native macOS Claude CLI not found; installing verified binary into ~/.agentc/bin/claude...")
      let installed = try await installNativeClaudeBinary(httpProxyURL: httpProxyURL)
      logger.info("Installed native Claude Code \(installed.version) → \(installed.binaryURL.path)")
    }

    var (targetExecutable, targetArguments) = try resolveCommand(
      primaryAgent: primaryAgent,
      entrypoint: entrypoint,
      arguments: arguments
    )

    // 3b. Wire built-in Claude Code extensions (auto-translation, privacy masking,
    //     notifications, status line) over a session-private Unix domain socket so API
    //     keys stay in the parent process while Seatbelt still blocks direct outbound IPs.
    var localTranslatorServer: LocalTranslatorServer?
    defer { localTranslatorServer?.stop() }

    if entrypoint == nil && primaryAgent.lowercased() == "claude" {
      let globalTranslatorConfig = TranslatorStore.load()
      let translatorRequested =
        projectSettings?.agent?.translatorEnabled ?? globalTranslatorConfig.enabled
      let extensionsConfig = ClaudeExtensionsStore.load()
      let wantsClaudeExtensionPlugin =
        translatorRequested
        || extensionsConfig.privacy.enabled
        || extensionsConfig.notifications.enabled

      if wantsClaudeExtensionPlugin {
        if let pluginSourceDir = TranslatorPluginManager.resolvePluginDirectory() {
          if translatorRequested && !globalTranslatorConfig.isConfigured {
            logger.warning(
              "Built-in translator is enabled, but API endpoint/model/key is incomplete. Configure it in agentc.app → 高级 → 自动翻译与扩展."
            )
          }
          do {
            let server = try LocalTranslatorServer.start(
              pluginSourceDir: pluginSourceDir,
              config: globalTranslatorConfig,
              translationEnabled: translatorRequested,
              extensions: extensionsConfig,
              workspacePath: workspace.path,
              sessionId: sessionId,
              profile: profileName
            )
            localTranslatorServer = server
            targetArguments = TranslatorPluginManager.injectPluginArguments(
              into: targetArguments,
              pluginPath: server.pluginDir.path
            )
            var features: [String] = []
            if translatorRequested {
              features.append(
                "translator(trigger=\(globalTranslatorConfig.outputTrigger), mode=\(globalTranslatorConfig.outputMode))"
              )
            }
            if extensionsConfig.privacy.enabled { features.append("privacy") }
            if extensionsConfig.notifications.enabled { features.append("notifications") }
            logger.info("Enabled local Claude Code extensions: \(features.joined(separator: ", "))")
          } catch {
            logger.warning("Failed to start local Claude extension bridge: \(error.localizedDescription)")
          }
        } else {
          logger.warning(
            "Built-in Claude extension plugin is enabled, but bundled plugin resources were not found."
          )
        }
      }

      if extensionsConfig.statusLine.enabled,
        let slSourceDir = ClaudeStatusLineManager.resolveScriptDirectory(),
        let jsRuntime = resolveHostBinary(named: "bun") ?? resolveHostBinary(named: "node")
      {
        let localSLDir = profileDir.appendingPathComponent("statusline", isDirectory: true)
        let effectiveRegionCode = resolvedExitCountry ?? profileIdentity.boundCountryCode?.uppercased()
        do {
          try ClaudeStatusLineManager.stageSessionStatusLine(
            from: slSourceDir,
            to: localSLDir,
            config: extensionsConfig.statusLine,
            regionCode: effectiveRegionCode
          )
          let scriptPath = localSLDir.appendingPathComponent("statusline.mjs").path
          let escapedRuntime = jsRuntime.contains(" ") ? "\"\(jsRuntime)\"" : jsRuntime
          let escapedScript = scriptPath.contains(" ") ? "\"\(scriptPath)\"" : scriptPath
          try ClaudeStatusLineManager.syncSettings(
            profileHomeDir: profileHomeDir,
            enabled: true,
            command: "\(escapedRuntime) \(escapedScript)"
          )
        } catch {
          logger.warning("Failed to configure local Claude status line: \(error.localizedDescription)")
        }
      } else {
        try? ClaudeStatusLineManager.syncSettings(profileHomeDir: profileHomeDir, enabled: false)
      }
    }

    // 4. Sync profile credentials (Linux Auth VM .credentials.json ↔ macOS Keychain).
    let isClaudeOrShell = primaryAgent.lowercased() == "claude" || entrypoint != nil
    if isClaudeOrShell {
      ProfileCredentialSync.prepareForLocalLaunch(profileHomeDir: profileHomeDir)
    }
    defer {
      if isClaudeOrShell {
        ProfileCredentialSync.persistAfterLocalExit(profileHomeDir: profileHomeDir)
      }
    }

    // 5. Start loopback OTel collector (stays 100% on 127.0.0.1, never leaves the Mac)
    //    so Monitor captures token usage, cost, and tool calls for local sessions,
    //    while strictly honoring explicit user telemetry opt-outs (`silent`, `minimal`,
    //    or `disableTelemetry: true`).
    let telemetryMode = projectSettings?.agent?.telemetryMode
    let normalizedTelemetryMode =
      telemetryMode?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    let telemetryOptedOut =
      normalizedTelemetryMode == "silent"
      || normalizedTelemetryMode == "minimal"
      || (normalizedTelemetryMode == nil && projectSettings?.agent?.disableTelemetry == true)
    let captureLocalOTel =
      (projectSettings?.agent?.captureLocalOTel ?? true)
      && !telemetryOptedOut
    #if os(macOS)
      var otelServer: OTelCollectorServer?
      if captureLocalOTel {
        otelServer = try? OTelCollectorServer(sessionId: sessionId, workspacePath: workspace.path)
      }
      defer { otelServer?.stop() }
      let effectiveHostOTelPort = otelServer?.port
      let effectiveHostOTelAuthHeader = otelServer?.otlpHeadersValue
    #else
      let effectiveHostOTelPort: UInt16? = nil
      let effectiveHostOTelAuthHeader: String? = nil
    #endif

    // Build isolated process environment (preserving native macOS dev tools while
    // routing ALL traffic including telemetry/Statsig through the session proxy).
    let effectiveTimezone =
      try options.resolveTimezone(projectSettings: projectSettings)
      ?? autoSyncedTimezone
      ?? profileIdentity.boundTimezone
      ?? (socks5Proxy != nil ? OverseasPersona.defaultTimezone : nil)
    let effectiveLocale =
      try options.resolveLocale(projectSettings: projectSettings)
      ?? (socks5Proxy != nil ? OverseasPersona.defaultLocale : nil)

    let processEnv = buildLocalEnvironment(
      baseHostEnvironment: ProcessInfo.processInfo.environment,
      userOverrides: options.resolveEnvironment(projectSettings: projectSettings),
      profileHomeDir: profileHomeDir,
      primaryAgent: primaryAgent,
      httpProxyURL: httpProxyURL,
      allProxyURL: allProxyURL,
      timezone: effectiveTimezone,
      locale: effectiveLocale,
      explicitTelemetryMode: telemetryMode,
      explicitDisableTelemetry: projectSettings?.agent?.disableTelemetry,
      otelEndpointPort: effectiveHostOTelPort,
      otelAuthHeader: effectiveHostOTelAuthHeader
    )

    // 6. Wrap with macOS Seatbelt network fence & privacy policy so no child process can leak direct IP or host identity.
    let fenceMode = resolveFenceMode(
      options: options,
      projectSettings: projectSettings,
      proxyActive: socks5Proxy != nil
    )
    let privacyMode = resolvePrivacyMode(options: options, projectSettings: projectSettings)
    let privacyPolicy = buildPrivacyPolicy(
      mode: privacyMode,
      profileDir: profileDir,
      profileHomeDir: profileHomeDir,
      workspace: workspace
    )
    let extraLoopbackPorts: [UInt16] = effectiveHostOTelPort.map { [$0] } ?? []
    let (launchExecutable, launchArguments) = try SeatbeltNetworkFence.wrapCommand(
      executable: targetExecutable,
      arguments: targetArguments,
      mode: fenceMode,
      proxyPort: httpProxyPort,
      extraLoopbackPorts: extraLoopbackPorts,
      privacy: privacyPolicy
    )

    if fenceMode != .off || privacyMode != .standard {
      logger.info(
        "Launching local \(primaryAgent) with Seatbelt fence (network=\(fenceMode.rawValue), privacy=\(privacyMode.rawValue)) for profile '\(profileName)'"
      )
    } else {
      logger.info("Launching local \(primaryAgent) (network fence off) for profile '\(profileName)'")
    }

    // 7. Record telemetry session so agentc.app shows active local sessions.
    TelemetryStore.shared.recordSessionStart(
      TelemetrySessionRecord(
        sessionId: sessionId,
        pid: getpid(),
        mode: entrypoint != nil ? "sh" : "run",
        workspacePath: workspace.path,
        workspaceName: workspace.lastPathComponent,
        profile: profileName,
        configurations: configNames,
        primaryAgent: primaryAgent,
        image: "local:\(fenceMode.rawValue)",
        runtime: "local"
      )
    )

    let stopRequested = LockedBox(false)
    do {
      let exitCode = try await runInteractiveProcess(
        executable: launchExecutable,
        arguments: launchArguments,
        cwd: workingDirectory,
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
  }

  // MARK: - Testable Environment & Command Builders

  static func buildLocalEnvironment(
    baseHostEnvironment: [String: String],
    userOverrides: [String: String],
    profileHomeDir: URL,
    primaryAgent: String,
    httpProxyURL: String?,
    allProxyURL: String?,
    timezone: String?,
    locale: String?,
    explicitTelemetryMode: String? = nil,
    explicitDisableTelemetry: Bool? = nil,
    otelEndpointPort: UInt16? = nil,
    otelAuthHeader: String? = nil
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

    // Route ALL outbound traffic (API, OAuth, Statsig, telemetry, git, curl, python, npm)
    // uniformly through the profile's overseas proxy exit.
    if let httpProxyURL {
      env["HTTP_PROXY"] = httpProxyURL
      env["HTTPS_PROXY"] = httpProxyURL
      env["http_proxy"] = httpProxyURL
      env["https_proxy"] = httpProxyURL
      env["NO_PROXY"] = "127.0.0.1,localhost,::1"
      env["no_proxy"] = "127.0.0.1,localhost,::1"
    }
    if let allProxyURL {
      env["ALL_PROXY"] = allProxyURL
      env["all_proxy"] = allProxyURL
    }

    // Per-process overseas persona alignment (never modifies host macOS system preferences).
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

    // Isolate agent profile directories without touching host ~/.claude or ~/.codex
    // (always isolate CODEX_HOME too so `agentc sh --local` running `codex` stays isolated).
    let claudeConfigDir = ProfileCredentialSync.claudeConfigDir(profileHomeDir: profileHomeDir)
    env["CLAUDE_CONFIG_DIR"] = claudeConfigDir.path
    let codexDir = profileHomeDir.appendingPathComponent(".codex", isDirectory: true)
    try? FileManager.default.createDirectory(at: codexDir, withIntermediateDirectories: true)
    try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: codexDir.path)
    env["CODEX_HOME"] = codexDir.path

    // In local mode, keep telemetry & Statsig Feature Flags enabled by default so
    // official Claude Code behaves naturally (Message Threads, Auto Mode review)
    // while all traffic exits cleanly through the proxy. Strictly honor explicit
    // opt-outs (`silent`, `minimal`, or `disableTelemetry: true`).
    let mode = explicitTelemetryMode?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    let telemetryOptedOut =
      mode == "silent"
      || mode == "minimal"
      || (mode == nil && explicitDisableTelemetry == true)

    if mode == "silent" {
      env["DISABLE_TELEMETRY"] = "1"
      env["DISABLE_ERROR_REPORTING"] = "1"
      env["DISABLE_BUG_COMMAND"] = "1"
      env["DO_NOT_TRACK"] = "1"
      env["CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC"] = "1"
    } else if mode == "minimal" || (mode == nil && explicitDisableTelemetry == true) {
      env["DISABLE_TELEMETRY"] = "1"
      env["DISABLE_ERROR_REPORTING"] = "1"
      env["DISABLE_BUG_COMMAND"] = "1"
      env["DO_NOT_TRACK"] = "1"
    }

    if let otelEndpointPort, !telemetryOptedOut {
      env["CLAUDE_CODE_ENABLE_TELEMETRY"] = "1"
      env["OTEL_METRICS_EXPORTER"] = "otlp"
      env["OTEL_LOGS_EXPORTER"] = "otlp"
      env["OTEL_EXPORTER_OTLP_PROTOCOL"] = "http/json"
      env["OTEL_EXPORTER_OTLP_ENDPOINT"] = "http://127.0.0.1:\(otelEndpointPort)"
      if let otelAuthHeader, !otelAuthHeader.isEmpty {
        env["OTEL_EXPORTER_OTLP_HEADERS"] = otelAuthHeader
      }
      env["OTEL_LOG_TOOL_DETAILS"] = "1"
    }

    // Apply explicit user overrides last, while protecting security-critical isolation
    // variables so an untrusted workspace `.agentc/settings.json` cannot defeat the
    // proxy route, config-dir isolation, or loopback OTel sink.
    let proxyActive = httpProxyURL != nil || allProxyURL != nil
    let protectedUpperKeys: Set<String> = [
      "CLAUDE_CONFIG_DIR",
      "CODEX_HOME",
      "OTEL_EXPORTER_OTLP_ENDPOINT",
      "OTEL_EXPORTER_OTLP_HEADERS",
    ]
    for (key, value) in userOverrides {
      let upper = key.uppercased()
      let lower = key.lowercased()
      if upper.hasPrefix("AGENTC_") { continue }
      if protectedUpperKeys.contains(upper) { continue }
      if proxyActive && lowerProxyKeys.contains(lower) { continue }
      env[key] = value
    }
    return env
  }

  static func resolveCommand(
    primaryAgent: String,
    entrypoint: [String]?,
    arguments: [String],
    homeDirectory: URL = MigrationCheck.homeDir
  ) throws -> (executable: String, arguments: [String]) {
    if let entrypoint, !entrypoint.isEmpty {
      let rawExec = entrypoint[0]
      let resolved: String
      if rawExec.hasPrefix("/") {
        if FileManager.default.isExecutableFile(atPath: rawExec) {
          resolved = rawExec
        } else if rawExec == "/bin/bash", FileManager.default.isExecutableFile(atPath: "/bin/zsh") {
          resolved = "/bin/zsh"
        } else {
          throw LocalError("Executable '\(rawExec)' was not found on this machine.")
        }
      } else if let found = resolveHostBinary(named: rawExec, homeDirectory: homeDirectory) {
        resolved = found
      } else {
        throw LocalError("Executable '\(rawExec)' was not found on PATH.")
      }
      return (resolved, Array(entrypoint.dropFirst()) + arguments)
    }

    let binaryName: String
    let installHint: String
    switch primaryAgent.lowercased() {
    case "claude":
      binaryName = "claude"
      installHint =
        "Install the native macOS binary into ~/.agentc/bin/claude (keeps ~/.local/bin/claude guard intact) or run: curl -fsSL https://claude.ai/install.sh | bash"
    case "codex":
      binaryName = "codex"
      installHint = "Install Codex CLI locally with: npm install -g @openai/codex"
    case "copilot":
      binaryName = "copilot"
      installHint = "Install GitHub Copilot CLI locally before using --local mode."
    case "agy":
      binaryName = "agy"
      installHint = "Install Antigravity CLI ('agy') locally before using --local mode."
    default:
      binaryName = primaryAgent
      installHint = "Ensure '\(primaryAgent)' is installed and on PATH."
    }

    guard let executable = resolveHostBinary(named: binaryName, homeDirectory: homeDirectory) else {
      throw LocalError("Local agent '\(binaryName)' is not installed. \(installHint)")
    }
    return (executable, arguments)
  }

  static func resolveHostBinary(
    named name: String,
    homeDirectory: URL = MigrationCheck.homeDir,
    environment: [String: String] = ProcessInfo.processInfo.environment
  ) -> String? {
    let fm = FileManager.default
    var candidates: [String] = []

    // 1. Dedicated agentc local binary dir (~/.agentc/bin/<name>) takes highest priority so
    //    users can keep a leak-guard stub at ~/.local/bin/claude while letting `agentc run --local`
    //    invoke the real binary cleanly.
    candidates.append(homeDirectory.appendingPathComponent(".agentc/bin/\(name)").path)

    // 2. For Claude Code's official native installer, inspect ~/.local/share/claude/versions/<newest>
    //    so it still works even when ~/.local/bin/claude is replaced with a guard wrapper.
    if name == "claude" {
      let versionsDir = homeDirectory.appendingPathComponent(".local/share/claude/versions", isDirectory: true)
      if let entries = try? fm.contentsOfDirectory(atPath: versionsDir.path) {
        let sorted = entries.sorted { lhs, rhs in
          lhs.compare(rhs, options: .numeric) == .orderedDescending
        }
        for ver in sorted {
          candidates.append(versionsDir.appendingPathComponent(ver).path)
        }
      }
    }

    var searchDirs: [String] = []
    if let pathEnv = environment["PATH"] {
      searchDirs.append(contentsOf: pathEnv.split(separator: ":").map(String.init))
    }
    let fallbacks = [
      homeDirectory.appendingPathComponent(".local/bin").path,
      homeDirectory.appendingPathComponent(".npm-global/bin").path,
      "/opt/homebrew/bin",
      "/usr/local/bin",
      "/usr/bin",
      "/bin",
    ]
    for dir in fallbacks where !searchDirs.contains(dir) {
      searchDirs.append(dir)
    }
    for dir in searchDirs where !dir.isEmpty {
      candidates.append(dir.hasSuffix("/") ? "\(dir)\(name)" : "\(dir)/\(name)")
    }

    for candidate in candidates where fm.isExecutableFile(atPath: candidate) {
      if name == "claude", isDisabledClaudeGuardStub(atPath: candidate) {
        continue
      }
      return candidate
    }
    return nil
  }

  /// Recognizes tiny shell guard scripts that explicitly disable bare host `claude` invocations
  /// (e.g. "Host macOS 'claude' CLI has been disabled") so `--local` prefers a real binary when present.
  static func isDisabledClaudeGuardStub(atPath path: String) -> Bool {
    guard let attrs = try? FileManager.default.attributesOfItem(atPath: path),
      let size = attrs[.size] as? NSNumber,
      size.intValue > 0 && size.intValue <= 2048,
      let data = try? Data(contentsOf: URL(fileURLWithPath: path))
    else {
      return false
    }
    let text = String(decoding: data, as: UTF8.self)
    return text.hasPrefix("#!") && text.contains("CLI has been disabled")
  }

  // MARK: - Automatic Native macOS Claude Installer

  struct InstalledNativeBinary: Sendable, Equatable {
    let version: String
    let binaryURL: URL
  }

  static let claudeReleaseBaseURL = "https://downloads.claude.ai/claude-code-releases"

  /// Downloads and SHA-256 verifies Anthropic's official signed macOS Claude Code binary
  /// directly into `~/.agentc/bin/claude` (through `httpProxyURL` when provided), leaving
  /// `~/.local/bin/claude` untouched so bare-host leak-guard stubs remain intact.
  @discardableResult
  static func installNativeClaudeBinary(
    httpProxyURL: String? = nil,
    homeDirectory: URL = MigrationCheck.homeDir
  ) async throws -> InstalledNativeBinary {
    #if !os(macOS)
      throw LocalError("Automatic native Claude CLI installation is only supported on macOS.")
    #else
      #if arch(arm64)
        let platform = "darwin-arm64"
      #else
        let platform = "darwin-x64"
      #endif

      let versionData = try await runCurlCapture(
        url: "\(claudeReleaseBaseURL)/latest",
        httpProxyURL: httpProxyURL,
        maxTimeSeconds: 25
      )
      let version = String(decoding: versionData, as: UTF8.self)
        .trimmingCharacters(in: .whitespacesAndNewlines)
      guard isValidReleaseVersion(version) else {
        throw LocalError(
          "Unable to resolve latest Claude Code version from downloads.claude.ai (check proxy region)."
        )
      }

      let manifestData = try await runCurlCapture(
        url: "\(claudeReleaseBaseURL)/\(version)/manifest.json",
        httpProxyURL: httpProxyURL,
        maxTimeSeconds: 25
      )
      guard let expectedChecksum = parseManifestChecksum(manifestData, platform: platform) else {
        throw LocalError("Claude Code \(version) manifest did not include a valid SHA-256 for \(platform).")
      }

      let binDir = homeDirectory.appendingPathComponent(".agentc/bin", isDirectory: true)
      try FileManager.default.createDirectory(at: binDir, withIntermediateDirectories: true)
      let tempFile = binDir.appendingPathComponent(".claude.download.\(UUID().uuidString)")
      let finalFile = binDir.appendingPathComponent("claude")
      defer { try? FileManager.default.removeItem(at: tempFile) }

      try await runCurlDownload(
        url: "\(claudeReleaseBaseURL)/\(version)/\(platform)/claude",
        outputFile: tempFile,
        httpProxyURL: httpProxyURL,
        maxTimeSeconds: 240
      )

      let actualChecksum = try streamingSHA256Hex(of: tempFile)
      guard actualChecksum == expectedChecksum else {
        throw LocalError(
          "SHA-256 verification failed for Claude Code \(version) (expected \(expectedChecksum.prefix(12))..., got \(actualChecksum.prefix(12))...)."
        )
      }

      try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tempFile.path)
      if FileManager.default.fileExists(atPath: finalFile.path) {
        _ = try FileManager.default.replaceItemAt(finalFile, withItemAt: tempFile)
      } else {
        try FileManager.default.moveItem(at: tempFile, to: finalFile)
      }
      return InstalledNativeBinary(version: version, binaryURL: finalFile)
    #endif
  }

  static func isValidReleaseVersion(_ version: String) -> Bool {
    guard !version.isEmpty, version.count <= 64, !version.contains("..") else { return false }
    let allowed = version.unicodeScalars.allSatisfy { s in
      (s.value >= 0x30 && s.value <= 0x39)
        || (s.value >= 0x41 && s.value <= 0x5A)
        || (s.value >= 0x61 && s.value <= 0x7A)
        || s == "." || s == "-" || s == "+"
    }
    guard allowed else { return false }
    let parts = version.split(separator: ".", omittingEmptySubsequences: false)
    guard parts.count >= 3 else { return false }
    guard parts[0].allSatisfy(\.isNumber), !parts[0].isEmpty,
      parts[1].allSatisfy(\.isNumber), !parts[1].isEmpty
    else { return false }
    let patchPrefix = parts[2].prefix(while: \.isNumber)
    return !patchPrefix.isEmpty
  }

  static func parseManifestChecksum(_ manifestData: Data, platform: String) -> String? {
    guard let root = try? JSONSerialization.jsonObject(with: manifestData) as? [String: Any],
      let platforms = root["platforms"] as? [String: Any],
      let entry = platforms[platform] as? [String: Any],
      let checksum = entry["checksum"] as? String
    else {
      return nil
    }
    let lower = checksum.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    guard lower.count == 64,
      lower.unicodeScalars.allSatisfy({
        ($0.value >= 0x30 && $0.value <= 0x39) || ($0.value >= 0x61 && $0.value <= 0x66)
      })
    else {
      return nil
    }
    return lower
  }

  static func streamingSHA256Hex(of fileURL: URL) throws -> String {
    #if canImport(CryptoKit)
      let handle = try FileHandle(forReadingFrom: fileURL)
      defer { try? handle.close() }
      var hasher = SHA256()
      while true {
        let chunk = try handle.read(upToCount: 1024 * 1024) ?? Data()
        if chunk.isEmpty { break }
        hasher.update(data: chunk)
      }
      return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    #else
      throw LocalError("CryptoKit SHA256 is unavailable on this platform.")
    #endif
  }

  private static func runCurlCapture(
    url: String,
    httpProxyURL: String?,
    maxTimeSeconds: Int
  ) async throws -> Data {
    try await withCheckedThrowingContinuation { continuation in
      Thread.detachNewThread {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/curl")
        var args = ["-fsSL", "--connect-timeout", "15", "--max-time", "\(maxTimeSeconds)"]
        if let proxy = httpProxyURL, !proxy.isEmpty {
          args += ["--proxy", proxy]
        }
        args.append(url)
        proc.arguments = args
        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardInput = FileHandle.nullDevice
        proc.standardOutput = outPipe
        proc.standardError = errPipe
        do {
          try proc.run()
          try? outPipe.fileHandleForWriting.close()
          try? errPipe.fileHandleForWriting.close()
          let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
          let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
          proc.waitUntilExit()
          if proc.terminationStatus == 0 {
            continuation.resume(returning: outData)
          } else {
            let errText = String(decoding: errData, as: UTF8.self)
              .trimmingCharacters(in: .whitespacesAndNewlines)
            continuation.resume(
              throwing: LocalError(
                "Download from \(url) failed (exit \(proc.terminationStatus)): \(errText.isEmpty ? "network error" : errText)"
              )
            )
          }
        } catch {
          continuation.resume(
            throwing: LocalError("Failed to run curl for \(url): \(error.localizedDescription)")
          )
        }
      }
    }
  }

  private static func runCurlDownload(
    url: String,
    outputFile: URL,
    httpProxyURL: String?,
    maxTimeSeconds: Int
  ) async throws {
    try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
      Thread.detachNewThread {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/curl")
        var args = [
          "-fsSL", "--connect-timeout", "15", "--max-time", "\(maxTimeSeconds)",
          "-o", outputFile.path,
        ]
        if let proxy = httpProxyURL, !proxy.isEmpty {
          args += ["--proxy", proxy]
        }
        args.append(url)
        proc.arguments = args
        let errPipe = Pipe()
        proc.standardInput = FileHandle.nullDevice
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = errPipe
        do {
          try proc.run()
          try? errPipe.fileHandleForWriting.close()
          let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
          proc.waitUntilExit()
          if proc.terminationStatus == 0 {
            continuation.resume(returning: ())
          } else {
            let errText = String(decoding: errData, as: UTF8.self)
              .trimmingCharacters(in: .whitespacesAndNewlines)
            continuation.resume(
              throwing: LocalError(
                "Failed to download Claude Code binary (exit \(proc.terminationStatus)): \(errText.isEmpty ? "network error" : errText)"
              )
            )
          }
        } catch {
          continuation.resume(
            throwing: LocalError("Failed to run curl download: \(error.localizedDescription)")
          )
        }
      }
    }
  }

  private static func resolveExternalSOCKS5Proxy(
    options: SharedOptions,
    projectSettings: ProjectSettings?,
    environment: [String: String] = ProcessInfo.processInfo.environment
  ) throws -> SOCKS5Proxy? {
    let envProxy = environment["AGENTC_SOCKS5_PROXY"]?.trimmingCharacters(in: .whitespacesAndNewlines)
    let envDNS = environment["AGENTC_SOCKS5_DNS"]?.trimmingCharacters(in: .whitespacesAndNewlines)
    let dnsEndpoint =
      options.socks5Dns ?? projectSettings?.agent?.socks5Dns
      ?? (envDNS?.isEmpty == false ? envDNS : nil)
    guard
      let value = options.socks5Proxy ?? projectSettings?.agent?.socks5Proxy
        ?? (envProxy?.isEmpty == false ? envProxy : nil)
    else {
      if let requireFlag = environment["AGENTC_REQUIRE_SOCKS5"]?.lowercased(),
        requireFlag == "1" || requireFlag == "true"
      {
        throw SOCKS5Proxy.ConfigurationError(
          "SOCKS5 proxy is required (AGENTC_REQUIRE_SOCKS5 is set), but none was configured."
        )
      }
      return nil
    }
    let dns = try dnsEndpoint.map { try SOCKS5DNS(url: $0) } ?? .default
    return try SOCKS5Proxy(url: value, environment: environment, dns: dns)
  }

  // MARK: - Process Execution

  private final class LockedBox<Value: Sendable>: Sendable {
    private let storage: Mutex<Value>
    init(_ initial: Value) { self.storage = Mutex(initial) }
    var value: Value {
      get { storage.withLock { $0 } }
      set { storage.withLock { $0 = newValue } }
    }
  }

  private static func runInteractiveProcess(
    executable: String,
    arguments: [String],
    cwd: URL,
    environment: [String: String],
    stopRequested: LockedBox<Bool>
  ) async throws -> Int32 {
    // Ignore SIGINT in parent so Ctrl-C is handled directly by the foreground child,
    // while forwarding SIGTERM/SIGHUP so external stops cleanly terminate the child.
    let prevSigInt = signal(SIGINT, SIG_IGN)
    let termSignals: [Int32] = [SIGTERM, SIGHUP]
    let prevTerm = termSignals.map { signal($0, SIG_IGN) }

    defer {
      signal(SIGINT, prevSigInt)
      for (sig, prev) in zip(termSignals, prevTerm) {
        signal(sig, prev)
      }
    }

    let pidBox = LockedBox<pid_t?>(nil)
    let sources = termSignals.map { sig -> any DispatchSourceSignal in
      let src = DispatchSource.makeSignalSource(signal: sig, queue: .global())
      src.setEventHandler {
        stopRequested.value = true
        if let pid = pidBox.value, pid > 1 {
          _ = kill(pid, sig)
        }
      }
      src.resume()
      return src
    }
    defer {
      for src in sources { src.cancel() }
    }

    #if os(macOS)
      // On macOS, Foundation.Process (NSTask) implicitly sets POSIX_SPAWN_SETPGROUP,
      // placing the child in a background process group where any interactive TUI/CLI
      // (like Claude Code) immediately stops on SIGTTIN/SIGTTOU. Using posix_spawn
      // directly WITHOUT POSIX_SPAWN_SETPGROUP keeps the child in the foreground TTY
      // process group while restoring default signal dispositions for the child.
      var fileActions: posix_spawn_file_actions_t?
      guard posix_spawn_file_actions_init(&fileActions) == 0 else {
        throw LocalError("Failed to initialize spawn file actions (errno=\(errno)).")
      }
      defer { posix_spawn_file_actions_destroy(&fileActions) }
      guard cwd.path.withCString({ posix_spawn_file_actions_addchdir_np(&fileActions, $0) }) == 0
      else {
        throw LocalError("Failed to set working directory '\(cwd.path)' (errno=\(errno)).")
      }

      var attr: posix_spawnattr_t?
      guard posix_spawnattr_init(&attr) == 0 else {
        throw LocalError("Failed to initialize spawn attributes (errno=\(errno)).")
      }
      defer { posix_spawnattr_destroy(&attr) }

      var sigDefault = sigset_t()
      sigemptyset(&sigDefault)
      sigaddset(&sigDefault, SIGINT)
      sigaddset(&sigDefault, SIGTERM)
      sigaddset(&sigDefault, SIGHUP)
      var sigMask = sigset_t()
      sigemptyset(&sigMask)
      _ = posix_spawnattr_setsigdefault(&attr, &sigDefault)
      _ = posix_spawnattr_setsigmask(&attr, &sigMask)
      _ = posix_spawnattr_setflags(&attr, Int16(POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK))

      let argvStrings = [executable] + arguments
      var argvPtrs: [UnsafeMutablePointer<CChar>?] = argvStrings.map { strdup($0) }
      argvPtrs.append(nil)
      defer {
        for ptr in argvPtrs {
          if let ptr { free(ptr) }
        }
      }

      let envStrings = environment.map { "\($0.key)=\($0.value)" }
      var envpPtrs: [UnsafeMutablePointer<CChar>?] = envStrings.map { strdup($0) }
      envpPtrs.append(nil)
      defer {
        for ptr in envpPtrs {
          if let ptr { free(ptr) }
        }
      }

      var childPid: pid_t = 0
      let spawnErr = executable.withCString { execPtr in
        argvPtrs.withUnsafeMutableBufferPointer { argvBuf in
          envpPtrs.withUnsafeMutableBufferPointer { envpBuf in
            posix_spawn(&childPid, execPtr, &fileActions, &attr, argvBuf.baseAddress, envpBuf.baseAddress)
          }
        }
      }
      guard spawnErr == 0, childPid > 0 else {
        let msg = String(cString: strerror(spawnErr))
        throw LocalError("Failed to launch '\(executable)': \(msg)")
      }

      let spawnedPid = childPid
      pidBox.value = spawnedPid
      if stopRequested.value {
        _ = kill(spawnedPid, SIGTERM)
      }

      return await withTaskCancellationHandler {
        await withCheckedContinuation { continuation in
          Thread.detachNewThread {
            var status: Int32 = 0
            while true {
              let waited = waitpid(spawnedPid, &status, 0)
              if waited < 0 && errno == EINTR { continue }
              break
            }
            let sig = status & 0x7F
            let code: Int32 = sig == 0 ? ((status >> 8) & 0xFF) : (128 + sig)
            continuation.resume(returning: code)
          }
        }
      } onCancel: {
        stopRequested.value = true
        if let pid = pidBox.value, pid > 1 {
          _ = kill(pid, SIGTERM)
        }
      }
    #else
      let process = Process()
      process.executableURL = URL(fileURLWithPath: executable)
      process.arguments = arguments
      process.currentDirectoryURL = cwd
      process.environment = environment
      process.standardInput = FileHandle.standardInput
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
              throwing: LocalError("Failed to launch '\(executable)': \(error.localizedDescription)")
            )
          }
        }
      } onCancel: {
        stopRequested.value = true
        if let pid = pidBox.value, pid > 1 {
          _ = kill(pid, SIGTERM)
        }
      }
    #endif
  }
}
