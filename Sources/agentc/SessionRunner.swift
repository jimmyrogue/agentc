import AgentIsolation
import ArgumentParser
import Dispatch
import HostBridge
import Synchronization

#if canImport(Darwin)
  import Darwin
#elseif canImport(Glibc)
  import Glibc
#else
  import Musl
#endif

#if canImport(FoundationEssentials)
  import FoundationEssentials
#else
  import Foundation
#endif

#if os(macOS) && ContainerRuntimeAppleContainer
  import AgentIsolationAppleContainerRuntime
#endif
#if ContainerRuntimeDocker
  import AgentIsolationDockerRuntime
#endif

/// Shared logic for commands that resolve configuration, set up a container
/// runtime, and run an agent session.
enum SessionRunner {

  /// An explicit settings snapshot and protocol transport, independent of process cwd.
  struct Context: Sendable {
    var projectSettings: ProjectSettings?
    var io: ContainerConfiguration.IO
    var mcpRelayBootstrap: URL? = nil
    var hostMCPPort: UInt16? = nil
  }

  /// Resolve all configuration from `options`, set up the container runtime,
  /// and run an agent session.
  ///
  /// - Parameters:
  ///   - options: The shared CLI options.
  ///   - configurationsPositional: Optional positional override for configuration names.
  ///   - allocateTTY: Whether to attach a TTY to the container.
  ///   - arguments: Pre-resolved arguments forwarded to the entrypoint.
  ///   - entrypoint: Optional entrypoint override (e.g. for shell commands).
  static func run(
    options: SharedOptions,
    configurationsPositional: String?,
    allocateTTY: Bool,
    arguments: [String],
    entrypoint: [String]? = nil,
    context: Context? = nil
  ) async throws -> Int32 {
    let stdioLog = try options.stdioLogFile.map { try StdioLog(path: $0) }
    defer { stdioLog?.finish() }

    // Check for legacy claudec data before proceeding
    try MigrationCheck.checkIfNeeded(suppress: options.suppressMigrationFromClaudec)

    // Use the same stderr-only backend as CLI and dependency logs.
    let diagnostics: StartupDiagnostics? =
      options.verbose
      ? StartupDiagnostics(emit: { logger.debug("\(StartupDiagnostics.format($0))") })
      : nil

    let locatedSettings =
      try context == nil ? options.loadLocatedProjectSettings() : nil
    let projectSettings =
      context != nil ? context!.projectSettings : locatedSettings?.settings
    let hostBinaries = projectSettings?.agent?.hostBinaries ?? []
    let sessionId = UUID().uuidString
    let (workspace, workingSubdirectory) = options.resolveWorkspaceAndSubdirectory(
      located: locatedSettings)

    let (profileName, profileDir) = try options.resolveProfile(projectSettings: projectSettings)
    var profileIdentity = ProfileIdentityStore.loadOrCreate(in: profileDir)

    // Validate before downloads/setup. Host-execution bridges remain explicit
    // exceptions: their processes run on macOS, outside the guest network policy.
    // Priority: explicit CLI --socks5-proxy > built-in global proxy (with per-profile route override) > workspace socks5Proxy.
    var socks5Proxy: SOCKS5Proxy?
    var proxySidecar: ProxySidecar?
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
      logger.info(
        "Started built-in VM global proxy on 127.0.0.1:\(sidecar.socks5Proxy.port) via '\(sidecar.selectedNodeName)'"
      )
    } else {
      socks5Proxy = try options.resolveSOCKS5Proxy(projectSettings: projectSettings)
    }
    socks5Proxy = socks5Proxy?.withTelemetry(sessionId: sessionId, workspacePath: workspace.path)
    defer { proxySidecar?.stop() }
    if !hostBinaries.isEmpty {
      guard options.allowHostBinaries else {
        throw BridgeError(
          "This project declares host binaries. Review agent.hostBinaries, then use "
            + "--allow-host-binaries to authorize execution outside the container.")
      }
      try HostBridgeBroker.validate(hostBinaries)
    }

    let profileHomeDir = profileDir.appending(path: "home")
    // Pull any tokens refreshed in macOS Local Mode back into .credentials.json before VM boot.
    ProfileCredentialSync.persistAfterLocalExit(profileHomeDir: profileHomeDir)
    let configurationsDir = options.resolveConfigurationsDir()
    let configNames = options.resolveConfigurations(
      positional: configurationsPositional, profileDir: profileDir,
      projectSettings: projectSettings)
    var excludeFolders = options.resolveExcludeFolders(projectSettings: projectSettings)
    if socks5Proxy != nil {
      // Mask project policy folders in enforced-proxy mode so socks5Proxy / mcpProxy
      // settings cannot be read from inside the container workspace.
      for policyFolder in [".agentc", ".boite"] {
        let candidate = workspace.appendingPathComponent(policyFolder).path
        if FileManager.default.fileExists(atPath: candidate),
          !excludeFolders.contains(policyFolder)
        {
          excludeFolders.append(policyFolder)
        }
      }
    }

    // Ensure configurations repo
    try await diagnostics.span("cli.configurations_repo") { _ in
      try await ConfigurationsManager.ensureRepo(
        at: configurationsDir,
        repoURL: options.configurationsRepo,
        updateInterval: options.configurationsUpdateInterval
      )
    }

    let resolvedImage = options.resolveImage(projectSettings: projectSettings)
    let bootstrap = try await diagnostics.span("cli.bootstrap_resolve") { context in
      let resolved = try await options.resolveBootstrapMode(
        projectSettings: projectSettings,
        projectRoot: locatedSettings?.projectRoot)
      context?.set("mode", resolved.mode.diagnosticLabel)
      context?.set(
        "ownership_handshake",
        resolved.capabilities.contains(.profileOwnershipHandshake))
      return resolved
    }
    let toolkitDir = await diagnostics.span("cli.toolkit_resolve") { context in
      let dir = await options.resolveToolkitDir(bootstrapMode: bootstrap.mode)
      context?.set("mounted", dir != nil)
      return dir
    }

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
          logger.info("Auto-synced VM timezone to '\(validTZ)' for route '\(routeDesc)'")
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
      throw ValidationError(
        "Strict region guard blocked launch: no proxy is active."
      )
    } else if let bound = profileIdentity.boundCountryCode?.uppercased(), !bound.isEmpty {
      throw ValidationError(
        "Blocked direct host network launch: profile '\(profileName)' is bound to \(bound). Enable proxy or reset profile identity before launching."
      )
    }

    let explicitHostname =
      options.hostname ?? projectSettings?.agent?.hostname
    let resolvedHostname: String
    if let explicitHostname, !explicitHostname.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      resolvedHostname = try GuestHostname.validate(explicitHostname)
    } else if socks5Proxy != nil {
      resolvedHostname = profileIdentity.defaultHostname
    } else {
      resolvedHostname = try options.resolveHostname(projectSettings: projectSettings)
    }

    let telemetryMode = projectSettings?.agent?.telemetryMode
    let disableTelemetry = projectSettings?.agent?.disableTelemetry ?? (socks5Proxy != nil)
    let captureLocalOTel =
      projectSettings?.agent?.captureLocalOTel == true
      && telemetryMode != "silent"
      && socks5Proxy != nil

    #if os(macOS)
      var otelServer: OTelCollectorServer?
      if captureLocalOTel {
        otelServer = try? OTelCollectorServer(sessionId: sessionId, workspacePath: workspace.path)
      }
      defer { otelServer?.stop() }
      let effectiveHostOTelPort = otelServer?.port
    #else
      let effectiveHostOTelPort: UInt16? = nil
    #endif

    var guestEnv = OverseasPersona.applyDefaults(
      to: options.resolveEnvironment(projectSettings: projectSettings),
      timezone: try options.resolveTimezone(projectSettings: projectSettings) ?? autoSyncedTimezone,
      locale: try options.resolveLocale(projectSettings: projectSettings),
      socks5Active: socks5Proxy != nil,
      disableTelemetry: disableTelemetry,
      telemetryMode: telemetryMode
    )
    #if os(macOS)
      if let otelServer, guestEnv["OTEL_EXPORTER_OTLP_ENDPOINT"] == nil {
        guestEnv.removeValue(forKey: "DISABLE_TELEMETRY")
        guestEnv["CLAUDE_CODE_ENABLE_TELEMETRY"] = "1"
        guestEnv["OTEL_METRICS_EXPORTER"] = "otlp"
        guestEnv["OTEL_LOGS_EXPORTER"] = "otlp"
        guestEnv["OTEL_EXPORTER_OTLP_PROTOCOL"] = "http/json"
        guestEnv["OTEL_EXPORTER_OTLP_ENDPOINT"] = "http://\(OTelCollectorServer.guestHostname):\(OTelCollectorServer.guestPort)"
        guestEnv["OTEL_EXPORTER_OTLP_HEADERS"] = otelServer.otlpHeadersValue
        guestEnv["OTEL_LOG_TOOL_DETAILS"] = "1"
      }
    #endif

    var isolationConfig = IsolationConfig(
      image: resolvedImage,
      hostname: resolvedHostname,
      profileHomeDir: profileHomeDir,
      workspace: workspace,
      workingSubdirectory: workingSubdirectory,
      mountPathScheme: options.resolveMountPathScheme(projectSettings: projectSettings),
      excludeFolders: excludeFolders,
      configurationsDir: configurationsDir,
      configurations: configNames,
      bootstrapMode: bootstrap.mode,
      toolkitDir: toolkitDir,
      arguments: arguments,
      environment: guestEnv,
      allocateTTY: allocateTTY,
      cpuCount: options.resolveCpuCount(projectSettings: projectSettings),
      memoryLimitMiB: options.resolveMemoryLimitMiB(projectSettings: projectSettings),
      additionalHostMounts: options.resolveAdditionalMounts(
        projectSettings: projectSettings,
        projectRoot: locatedSettings?.projectRoot),
      verbose: options.verbose,
      diagnostics: diagnostics,
      stdioObserver: stdioLog?.observer,
      bootstrapCapabilities: bootstrap.capabilities,
      repairProfileOwnership: options.repairProfileOwnership,
      profileOwnershipFastPathOptIn: options.profileOwnershipFastPath
    )
    isolationConfig.profileIdentity = profileIdentity
    isolationConfig.ioOverride = context?.io
    isolationConfig.mcpRelayBootstrap = context?.mcpRelayBootstrap

    let knownAgents: Set<String> = ["claude", "codex", "copilot", "agy"]
    let primaryAgent =
      entrypoint != nil
      ? "shell"
      : (configNames.last(where: { knownAgents.contains($0) }) ?? configNames.last ?? "claude")

    let wantsOnDemandHostRequests =
      (projectSettings?.agent?.allowHostCommandRequests == true)
      && (projectSettings?.agent?.respectImageEntrypoint != true)
      && !options.respectImageEntrypoint
    let bootstrapSupportsHostBridge: Bool = {
      guard case .file = bootstrap.mode else { return false }
      return bootstrap.capabilities.contains(.hostBridge) || options.bootstrapHostBridge
    }()
    let allowHostRequests = wantsOnDemandHostRequests && bootstrapSupportsHostBridge
    let hostMCPSettings = projectSettings?.agent?.hostMCP ?? HostMCPSettings()
    let hostMCPEnabled =
      hostMCPSettings.effectiveEnabled
      && bootstrapSupportsHostBridge
      && (projectSettings?.agent?.respectImageEntrypoint != true)
      && !options.respectImageEntrypoint

    let globalTranslatorConfig = TranslatorStore.load()
    let translatorRequested =
      projectSettings?.agent?.translatorEnabled ?? globalTranslatorConfig.enabled
    let extensionsConfig = ClaudeExtensionsStore.load()
    let isClaudeEligible =
      entrypoint == nil
      && primaryAgent == "claude"
      && bootstrapSupportsHostBridge
      && projectSettings?.agent?.respectImageEntrypoint != true
      && !options.respectImageEntrypoint

    let wantsClaudeExtensionPlugin =
      translatorRequested
      || extensionsConfig.privacy.enabled
      || extensionsConfig.notifications.enabled

    let translatorPluginSourceDir: URL?
    let activeTranslatorConfig: TranslatorConfig?
    let activeExtensionPlugin: Bool
    if wantsClaudeExtensionPlugin, isClaudeEligible {
      if let pluginDir = TranslatorPluginManager.resolvePluginDirectory() {
        translatorPluginSourceDir = pluginDir
        activeTranslatorConfig = translatorRequested ? globalTranslatorConfig : nil
        activeExtensionPlugin = true
        if translatorRequested && !globalTranslatorConfig.isConfigured {
          logger.warning(
            "Built-in translator is enabled, but API endpoint/model/key is incomplete. Configure it in agentc.app → Claude Extensions."
          )
        }
      } else {
        translatorPluginSourceDir = nil
        activeTranslatorConfig = nil
        activeExtensionPlugin = false
        logger.warning(
          "Built-in Claude extension plugin is enabled, but bundled plugin resources were not found."
        )
      }
    } else {
      translatorPluginSourceDir = nil
      activeTranslatorConfig = nil
      activeExtensionPlugin = false
    }

    let statusLineSourceDir: URL?
    let activeStatusLineConfig: StatusLineConfig?
    if extensionsConfig.statusLine.enabled, isClaudeEligible {
      if let slDir = ClaudeStatusLineManager.resolveScriptDirectory() {
        statusLineSourceDir = slDir
        activeStatusLineConfig = extensionsConfig.statusLine
      } else {
        statusLineSourceDir = nil
        activeStatusLineConfig = nil
        logger.warning(
          "Built-in Claude status line is enabled, but bundled script resources were not found."
        )
      }
    } else {
      statusLineSourceDir = nil
      activeStatusLineConfig = nil
    }
    let effectiveRegionCode = resolvedExitCountry ?? profileIdentity.boundCountryCode?.uppercased()

    var macTools: [MacTool] = []
    for name in try MacToolsStore().tools(for: workspace) {
      guard RestrictedAccount.isInstalled else {
        logger.warning("Mac programs are off: run \"agentc tools setup\" to create their account.")
        break
      }
      do { macTools.append(try MacTool.resolve(name)) } catch {
        logger.warning("Mac program skipped: \(error)")
      }
    }

    var bridge: HostBridgeBroker?
    if !hostBinaries.isEmpty
      || !macTools.isEmpty
      || allowHostRequests
      || hostMCPEnabled
      || activeExtensionPlugin
      || activeStatusLineConfig != nil
    {
      guard bootstrapSupportsHostBridge else {
        throw BridgeError(
          "Host binaries require a host-bridge-v1 capable agentc-bootstrap. Update the installed "
            + "bootstrap, or use --bootstrap <new-binary> --bootstrap-host-bridge. "
            + "Image entrypoints are not supported.")
      }
      let containerWsPath = AgentIsolationPathUtils.containerMountPath(
        for: workspace, scheme: isolationConfig.mountPathScheme)
      let hostBridgeRouter: PathNATRouter?
      if socks5Proxy != nil || !macTools.isEmpty {
        hostBridgeRouter = PathNATRouterBuilder.buildHostBridgeRouter(
          workspace: workspace,
          profileHomeDir: profileHomeDir,
          mountPathScheme: isolationConfig.mountPathScheme,
          additionalHostMounts: isolationConfig.additionalHostMounts,
          hostBinaries: hostBinaries,
          aliasHostname: resolvedHostname
        ).router
      } else {
        hostBridgeRouter = nil
      }
      bridge = try HostBridgeBroker(
        mappings: hostBinaries,
        macTools: macTools,
        workspace: workspace.path,
        containerWorkspacePath: containerWsPath,
        allowRequests: allowHostRequests,
        personaTimezone: guestEnv["TZ"],
        personaLocale: guestEnv["LANG"],
        pathRouter: hostBridgeRouter,
        sessionId: sessionId,
        profile: profileName,
        hostMCPSettings: hostMCPEnabled ? hostMCPSettings : nil,
        translatorConfig: activeTranslatorConfig,
        translatorPluginSourceDir: translatorPluginSourceDir,
        translationEnabled: translatorRequested,
        extensionsConfig: extensionsConfig,
        statusLineConfig: activeStatusLineConfig,
        statusLineSourceDir: statusLineSourceDir,
        statusLineRegionCode: effectiveRegionCode,
        agentName: primaryAgent
      )
      isolationConfig.hostBridge = bridge?.attachment
    }
    if activeExtensionPlugin {
      isolationConfig.arguments = TranslatorPluginManager.injectPluginArguments(
        into: isolationConfig.arguments)
      var features: [String] = []
      if activeTranslatorConfig != nil {
        features.append(
          "translator(trigger=\(activeTranslatorConfig!.outputTrigger), mode=\(activeTranslatorConfig!.outputMode))"
        )
      }
      if extensionsConfig.privacy.enabled {
        features.append("privacy")
      }
      if extensionsConfig.notifications.enabled {
        features.append("notifications")
      }
      logger.info("Enabled built-in Claude Code extensions: \(features.joined(separator: ", "))")
    }
    defer { bridge?.stop() }

    try? ClaudeMCPInjector.sync(profileHomeDir: profileHomeDir, enabled: hostMCPEnabled)
    if entrypoint == nil && primaryAgent == "claude" {
      try? ClaudeStatusLineManager.syncSettings(
        profileHomeDir: profileHomeDir,
        enabled: activeStatusLineConfig != nil
      )
    }

    if hostMCPEnabled || !hostBinaries.isEmpty {
      let permReport = HostMCPPermissionChecker.inspect(
        workspacePath: workspace.path,
        settings: hostMCPSettings,
        includeXcodeServerProbe: false
      )
      for item in permReport.items where item.status == .error {
        logger.warning("Host permission check: \(item.titleEn) — \(item.detailEn)")
      }
    }

    if isolationConfig.mountPathScheme != .host,
      GitWorktreeResolver.hasAbsoluteHostGitPointer(at: workspace.resolvingSymlinksInPath())
    {
      logger.warning(
        "Workspace uses an absolute host .git worktree pointer; run 'git worktree repair --relative-paths' to avoid exposing host paths inside the container."
      )
    }

    let runtimeName = RuntimeChoice.resolve(explicit: options.runtime).rawValue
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
        image: resolvedImage,
        runtime: runtimeName
      )
    )

    var mcpProxy: MCPProxyServer?
    var effectiveGuestMCPPort: UInt16? = context?.hostMCPPort
    if context?.hostMCPPort == nil, let proxySettings = projectSettings?.agent?.mcpProxy {
      let upstream = try MCPProxyServer.Upstream.parse(proxySettings.upstream)
      let guestPort = proxySettings.port ?? 3426
      guard guestPort != 0 && guestPort != 53 else {
        throw MCPProxyServer.MCPProxyError(
          "Invalid mcpProxy.port \(guestPort): must be non-zero and not 53.")
      }
      let scheme = isolationConfig.mountPathScheme
      let wsContainerPath = AgentIsolationPathUtils.containerMountPath(
        for: workspace, scheme: scheme)
      let canonicalWorkspace = workspace.resolvingSymlinksInPath()

      var mappings: [MCPSanitizer.PathMapping] = [
        .init(hostPrefix: workspace.path, containerPrefix: wsContainerPath),
        .init(hostPrefix: canonicalWorkspace.path, containerPrefix: wsContainerPath),
      ]
      for hostMount in isolationConfig.additionalHostMounts {
        let canonical = hostMount.resolvingSymlinksInPath()
        let containerPath = AgentIsolationPathUtils.containerMountPath(
          for: hostMount, scheme: scheme)
        mappings.append(.init(hostPrefix: hostMount.path, containerPrefix: containerPath))
        mappings.append(.init(hostPrefix: canonical.path, containerPrefix: containerPath))
      }

      let sanitizer = MCPSanitizer(
        pathMappings: mappings,
        hostHomePrefix: MigrationCheck.homeDir.path,
        containerHomePrefix: "/home/agent",
        hostnamesToRedact: MCPProxyServer.detectHostnames(),
        aliasHostname: proxySettings.aliasHostname ?? isolationConfig.hostname
      )
      // Bind an ephemeral host port so concurrent agentc sessions never collide,
      // while each container still reaches `mcp.internal:<guestPort>`.
      mcpProxy = try MCPProxyServer.start(
        listenPort: 0,
        upstream: upstream,
        sanitizer: sanitizer,
        sessionId: sessionId,
        workspacePath: workspace.path,
        profile: profileName
      )
      effectiveGuestMCPPort = guestPort
    }
    defer { mcpProxy?.stop() }

    let effectiveHostMCPPort = context?.hostMCPPort ?? mcpProxy?.port

    let resolvedSocks5Proxy = socks5Proxy
    let stopSignalReceived = Mutex(false)
    // Stopping a session kills everything in the VM, so it always "fails" with 137.
    // Remember that we were asked to, and don't report it as the agent's failure.
    func stopRequested() -> Bool { stopSignalReceived.withLock { $0 } || Task.isCancelled }
    do {
      let exitCode: Int32
      if context == nil {
        // ACP already owns connection-wide signal handling. Ordinary run/sh need
        // a cancellation path too, otherwise SIGTERM would orphan host children
        // and leave stale running session records on disk.
        let snapshot = BridgeOptionsSnapshot(options: options)
        let config = isolationConfig
        let guestPort = effectiveGuestMCPPort
        let task = Task {
          try await dispatchToRuntime(
            options: snapshot.options, config: config, entrypoint: entrypoint,
            projectSettings: projectSettings, diagnostics: diagnostics,
            socks5Proxy: resolvedSocks5Proxy,
            hostMCPPort: effectiveHostMCPPort, guestMCPPort: guestPort,
            hostOTelPort: effectiveHostOTelPort)
        }
        let numbers = [SIGINT, SIGTERM, SIGHUP]
        let previous = numbers.map { signal($0, SIG_IGN) }
        let sources = numbers.map { number in
          let source = DispatchSource.makeSignalSource(signal: number, queue: .global())
          source.setEventHandler {
            stopSignalReceived.withLock { $0 = true }
            task.cancel()
          }
          source.resume()
          return source
        }
        defer {
          for source in sources { source.cancel() }
          for (number, handler) in zip(numbers, previous) { signal(number, handler) }
        }
        exitCode = try await withTaskCancellationHandler {
          try await task.value
        } onCancel: {
          task.cancel()
        }
      } else {
        exitCode = try await dispatchToRuntime(
          options: options, config: isolationConfig, entrypoint: entrypoint,
          projectSettings: projectSettings, diagnostics: diagnostics,
          socks5Proxy: resolvedSocks5Proxy,
          hostMCPPort: effectiveHostMCPPort, guestMCPPort: effectiveGuestMCPPort,
          hostOTelPort: effectiveHostOTelPort)
      }
      TelemetryStore.shared.recordSessionEnd(
        sessionId: sessionId, exitCode: exitCode, stopRequested: stopRequested())
      // Sync any tokens obtained or refreshed inside the VM into macOS Local Mode Keychain.
      if primaryAgent == "claude" || entrypoint != nil {
        ProfileCredentialSync.prepareForLocalLaunch(profileHomeDir: profileHomeDir)
      }
      return exitCode
    } catch {
      TelemetryStore.shared.recordSessionEnd(
        sessionId: sessionId,
        exitCode: 1,
        errorMessage: stopRequested() ? nil : error.localizedDescription,
        stopRequested: stopRequested()
      )
      throw error
    }
  }

  // ArgumentParser wrappers are not Sendable; this immutable snapshot is only
  // read by the one session task, like ACPLaunchSnapshot.
  private struct BridgeOptionsSnapshot: @unchecked Sendable {
    let options: SharedOptions
  }

  // MARK: - Runtime dispatch

  private static func dispatchToRuntime(
    options: SharedOptions,
    config: IsolationConfig,
    entrypoint: [String]?,
    projectSettings: ProjectSettings?,
    diagnostics: StartupDiagnostics?,
    socks5Proxy: SOCKS5Proxy?,
    hostMCPPort: UInt16?,
    guestMCPPort: UInt16? = nil,
    hostOTelPort: UInt16? = nil
  ) async throws -> Int32 {
    let storagePath =
      FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)
      .first!
      .appendingPathComponent("sb.lao.agentc")
      .path

    let runtimeConfig = ContainerRuntimeConfiguration(
      storagePath: storagePath,
      endpoint: options.dockerEndpoint,
      ociRuntime: options.resolveDockerRuntime(projectSettings: projectSettings),
      warningHandler: { message in
        logger.warning("\(message)")
      },
      diagnostics: diagnostics,
      rootfsCacheEnabled: options.rootfsCache,
      socks5Proxy: socks5Proxy,
      hostMCPPort: hostMCPPort,
      guestMCPPort: guestMCPPort,
      hostOTelPort: hostOTelPort)

    let choice = RuntimeChoice.resolve(explicit: options.runtime)
    return switch choice {
    case .docker:
      #if ContainerRuntimeDocker
        try await executeSession(
          runtime: DockerRuntime(config: runtimeConfig),
          config: config,
          options: options,
          entrypoint: entrypoint)
      #else
        throw AgentcError.runtimeNotAvailable("docker")
      #endif
    case .appleContainer:
      #if os(macOS) && ContainerRuntimeAppleContainer
        try await executeSession(
          runtime: AppleContainerRuntime(config: runtimeConfig),
          config: config,
          options: options,
          entrypoint: entrypoint)
      #else
        throw AgentcError.runtimeNotAvailable("apple-container")
      #endif
    }
  }

  private static func executeSession<R: ContainerRuntime>(
    runtime: R,
    config: IsolationConfig,
    options: SharedOptions,
    entrypoint: [String]?
  ) async throws -> Int32 {
    do {
      if options.updateImage {
        try await runtime.prepare()
        let oldImage = try? await runtime.inspectImage(ref: config.image)
        let newImage = try? await runtime.pullImage(ref: config.image)
        if let oldImage, let newImage, oldImage.digest != newImage.digest {
          if options.verbose {
            logger.debug("Loaded newer image for \(config.image)")
          }
          if !options.keepOldImage {
            try? await runtime.removeImage(digest: oldImage.digest)
          }
        }
      }
      let session = AgentSession(config: config, runtime: runtime)
      do {
        try await session.start(entrypoint: entrypoint)
      } catch let error as ProfileOwnershipError {
        // Already phrased for a user; wrap it so it prints as an agentc message
        // rather than a Foundation placeholder.
        throw AgentcError.profileOwnership(error.description)
      }
      let code = try await withTaskCancellationHandler {
        if Task.isCancelled { try? await session.stop() }
        return try await session.wait()
      } onCancel: {
        Task { try? await session.stop() }
      }
      try? await runtime.shutdown()
      return code
    } catch {
      try? await runtime.shutdown()
      throw error
    }
  }
}
