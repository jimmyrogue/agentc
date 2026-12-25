import AgentIsolation
import ArgumentParser
import Dispatch
import Foundation
import Synchronization

#if os(macOS) && ContainerRuntimeAppleContainer
  import AgentIsolationAppleContainerRuntime
#endif
#if ContainerRuntimeDocker
  import AgentIsolationDockerRuntime
#endif

#if canImport(Darwin)
  import Darwin
#elseif canImport(Glibc)
  import Glibc
#elseif canImport(Musl)
  import Musl
#endif

/// Runs a minimal, ephemeral, zero-code-mount Linux VM dedicated strictly to
/// account registration, browser verification, and OAuth credential acquisition.
///
/// Key isolation properties compared to a full dev VM (`SessionRunner`):
/// - Zero workspace code mounts (mounts an empty ephemeral temp dir as `/workspace`).
/// - Zero HostMCP, zero HostBridge, zero `host-exec`, zero translator/statusline plugins.
/// - Minimal VM footprint (default 2 CPU / 768 MiB for CLI auth; 1536 MiB for isolated browser VM).
/// - Forced zero-leak lwIP → SOCKS5 → ProxySidecar egress bound to the Profile's persistent
///   `ProfileIdentity` (machine-id, hostname, MAC, IP, region guard, exit timezone).
/// - On exit, automatically syncs newly acquired credentials into macOS Keychain &
///   `<profileHomeDir>/.claude/.claude.json` so `agentc run --local` works immediately.
enum AuthVMRunner {
  // Direct ghcr.io ref avoids lscr.io's cross-host Bearer realm redirect, which
  // Apple ContainerizationOCI.RegistryClient rejects with error 1.
  static let defaultIsolatedBrowserImage = "ghcr.io/linuxserver/chromium:latest"

  struct Request: Sendable {
    var profile: String?
    var profileDir: String?
    var agent: String = "claude"
    var interactive: Bool = false
    var withBrowser: Bool = true
    var isolatedBrowser: Bool = false
    var browserImage: String = AuthVMRunner.defaultIsolatedBrowserImage
    var initialURL: String? = nil
    var image: String? = nil
    var runtime: RuntimeChoice? = nil
    var dockerEndpoint: String? = nil
    var dockerRuntime: String? = nil
    var socks5Proxy: String? = nil
    var socks5Dns: String? = nil
    var timezone: String? = nil
    var locale: String? = nil
    var cpuCount: Int? = nil
    var memoryLimitMiB: Int? = nil
    var configurationsDir: String? = nil
    var configurationsRepo: String? = nil
    var configurationsUpdateInterval: Int? = nil
    var verbose: Bool = false
    var suppressMigrationFromClaudec: Bool = false
  }

  /// Builds the exact command arguments forwarded to the agent inside the Auth VM.
  static func authArguments(agent: String, interactive: Bool) -> [String] {
    if interactive {
      return []
    }
    switch agent.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
    case "claude":
      return ["auth", "login"]
    case "codex":
      return ["login"]
    default:
      return []
    }
  }

  static func defaultAuthURL(for agent: String) -> String {
    switch agent.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
    case "codex":
      return "https://chatgpt.com"
    case "copilot":
      return "https://github.com/login"
    default:
      return "https://claude.ai"
    }
  }

  static func run(_ request: Request) async throws -> Int32 {
    try MigrationCheck.checkIfNeeded(suppress: request.suppressMigrationFromClaudec)

    let fm = FileManager.default
    let (profileName, profileDir) = try resolveProfile(
      profile: request.profile, profileDir: request.profileDir)
    let profileHomeDir = profileDir.appendingPathComponent("home", isDirectory: true)
    try fm.createDirectory(at: profileHomeDir, withIntermediateDirectories: true)
    var profileIdentity = ProfileIdentityStore.loadOrCreate(in: profileDir)
    let sessionId = UUID().uuidString

    // Pull any tokens refreshed on macOS into .credentials.json before VM starts.
    ProfileCredentialSync.persistAfterLocalExit(profileHomeDir: profileHomeDir)

    // 1. Start proxy sidecar or resolve explicit external SOCKS5 proxy.
    var socks5Proxy: SOCKS5Proxy?
    var proxySidecar: ProxySidecar?
    let vmProxyConfig = VMProxyStore.load().resolved(for: profileIdentity)
    if request.socks5Proxy == nil, vmProxyConfig.enabled, !vmProxyConfig.nodes.isEmpty {
      let sidecar = try await ProxySidecar.start(
        config: vmProxyConfig,
        logLevel: "warning",
        sessionId: sessionId,
        workspacePath: profileDir.path,
        streamErrorsToTelemetry: true
      )
      proxySidecar = sidecar
      socks5Proxy = sidecar.socks5Proxy
      logger.info(
        "Auth VM proxy ready on 127.0.0.1:\(sidecar.socks5Proxy.port) via '\(sidecar.selectedNodeName)'"
      )
    } else if let extProxy = try resolveExternalSOCKS5Proxy(request: request) {
      socks5Proxy = extProxy
    }
    socks5Proxy = socks5Proxy?.withTelemetry(sessionId: sessionId, workspacePath: profileDir.path)
    defer { proxySidecar?.stop() }

    let choice = RuntimeChoice.resolve(explicit: request.runtime)
    if request.isolatedBrowser {
      guard socks5Proxy != nil else {
        throw ValidationError(
          "--isolated-browser requires an active proxy (enable agentc Network Shield or pass --socks5-proxy) for zero-leak egress and loopback UI forwarding."
        )
      }
      guard choice == .appleContainer else {
        throw ValidationError(
          "--isolated-browser loopback forwarding currently requires the Apple Containerization runtime (--runtime apple-container)."
        )
      }
    }

    // 2. Enforce region guard & auto-sync timezone from exit IP.
    let hasBoundRegion = !(profileIdentity.boundCountryCode?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
    var autoSyncedTimezone: String?
    if let activeProxy = socks5Proxy {
      let geo: RouteGeoSnapshot?
      if let sidecar = proxySidecar {
        geo = await ProxySidecar.resolveCachedOrLiveGeo(
          sidecar: sidecar,
          config: vmProxyConfig,
          maxCacheAgeSeconds: 900
        )
      } else {
        geo = await ProxySidecar.probeGeoOverExternalSOCKS5(socks5Proxy: activeProxy)
      }
      if let geo {
        if let cc = geo.countryCode?.uppercased(), ProxySidecar.unsupportedRegionCodes.contains(cc) {
          throw ValidationError(
            "Auth VM blocked: proxy exit region '\(cc)' is unsupported. Switch to a supported overseas node first."
          )
        }
        if let bound = profileIdentity.boundCountryCode?.uppercased(), !bound.isEmpty,
          let cc = geo.countryCode?.uppercased(), !cc.isEmpty, bound != cc
        {
          throw ValidationError(
            "Auth VM blocked: profile '\(profileName)' is bound to \(bound) but proxy exits in \(cc)."
          )
        }
        if request.timezone == nil, vmProxyConfig.autoSyncTimezone,
          let validTZ = try? OverseasPersona.validateTimezone(geo.timezone)
        {
          autoSyncedTimezone = validTZ
        }
        let (_, updated) = ProfileIdentityStore.recordRoute(
          in: profileDir,
          countryCode: geo.countryCode,
          timezone: geo.timezone,
          exitIP: geo.exitIP
        )
        profileIdentity = updated
      } else if hasBoundRegion {
        throw ValidationError(
          "Auth VM blocked: profile '\(profileName)' is bound to \(profileIdentity.boundCountryCode ?? ""), and proxy exit region could not be verified."
        )
      }
    } else if let bound = profileIdentity.boundCountryCode?.uppercased(), !bound.isEmpty {
      throw ValidationError(
        "Auth VM blocked direct launch: profile '\(profileName)' is bound to \(bound). Enable a proxy before signing in."
      )
    }

    let resolvedTZ = try request.timezone.map { try OverseasPersona.validateTimezone($0) }
      ?? autoSyncedTimezone
      ?? profileIdentity.boundTimezone
      ?? (socks5Proxy != nil ? OverseasPersona.defaultTimezone : nil)
    let resolvedLocale = try request.locale.map { try OverseasPersona.validateLocale($0) }
      ?? (socks5Proxy != nil ? OverseasPersona.defaultLocale : nil)

    // 3. Create an empty ephemeral workspace so zero user code is ever exposed to the Auth VM.
    let ephemeralWorkspace = FileManager.default.temporaryDirectory
      .appendingPathComponent("agentc-auth-ws-\(UUID().uuidString)", isDirectory: true)
    try fm.createDirectory(at: ephemeralWorkspace, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: ephemeralWorkspace) }

    // 4. Optional companion browser on the EXACT same ProxySidecar exit IP (macOS).
    var companionBrowserProcess: Process?
    if request.withBrowser && !request.isolatedBrowser, let activeProxy = socks5Proxy {
      companionBrowserProcess = launchCompanionProxyBrowser(
        profileDir: profileDir,
        socks5Port: activeProxy.port,
        timezone: resolvedTZ ?? OverseasPersona.defaultTimezone,
        locale: resolvedLocale ?? OverseasPersona.defaultLocale,
        initialURL: request.initialURL ?? defaultAuthURL(for: request.agent)
      )
    }
    defer {
      // Keep user's companion browser open if they want, or let them close it naturally.
      _ = companionBrowserProcess
    }

    // 5. Build ultra-clean IsolationConfig (zero HostMCP, zero HostBridge, minimal CPU/RAM).
    let configurationsDir = ConfigurationsManager.resolveDirectory(explicit: request.configurationsDir)
    try await ConfigurationsManager.ensureRepo(
      at: configurationsDir,
      repoURL: request.configurationsRepo,
      updateInterval: request.configurationsUpdateInterval
    )

    let bootstrapBinary = try await BootstrapManager.resolveBootstrapBinary(verbose: request.verbose)
    let bootstrapCaps = BootstrapManager.capabilities(of: bootstrapBinary)
    let toolkitDir = await ToolkitManager.resolveToolkit(override: nil, verbose: request.verbose)

    let effectiveAgent = request.agent.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    let isIsolatedBrowser = request.isolatedBrowser
    let resolvedImage =
      isIsolatedBrowser
      ? request.browserImage
      : (request.image ?? SharedOptions.defaultImage)
    let resolvedCPUs = request.cpuCount ?? 2
    let resolvedMemoryMiB = request.memoryLimitMiB ?? (isIsolatedBrowser ? 1536 : 768)

    var baseEnv: [String: String] = [:]
    if isIsolatedBrowser {
      baseEnv["PUID"] = "1000"
      baseEnv["PGID"] = "1000"
      baseEnv["CHROME_CLI"] = request.initialURL ?? defaultAuthURL(for: effectiveAgent)
    }

    let guestEnv = OverseasPersona.applyDefaults(
      to: baseEnv,
      timezone: resolvedTZ,
      locale: resolvedLocale,
      socks5Active: socks5Proxy != nil,
      disableTelemetry: false,
      telemetryMode: "default"
    )

    let resolvedProfileHome: URL
    if isIsolatedBrowser {
      let browserHome = profileDir.appendingPathComponent("browser-vm-home", isDirectory: true)
      try fm.createDirectory(at: browserHome, withIntermediateDirectories: true)
      resolvedProfileHome = browserHome
    } else {
      resolvedProfileHome = profileHomeDir
    }

    let allocateTTY = !isIsolatedBrowser && isatty(STDIN_FILENO) == 1 && isatty(STDOUT_FILENO) == 1
    let cliArgs = isIsolatedBrowser ? [] : authArguments(agent: effectiveAgent, interactive: request.interactive)

    var isolationConfig = IsolationConfig(
      image: resolvedImage,
      hostname: profileIdentity.defaultHostname,
      profileHomeDir: resolvedProfileHome,
      workspace: ephemeralWorkspace,
      mountPathScheme: .workspace,
      excludeFolders: [],
      configurationsDir: configurationsDir,
      configurations: [effectiveAgent],
      bootstrapMode: isIsolatedBrowser ? .imageDefault : .file(bootstrapBinary),
      toolkitDir: isIsolatedBrowser ? nil : toolkitDir,
      arguments: cliArgs,
      environment: guestEnv,
      allocateTTY: allocateTTY,
      cpuCount: resolvedCPUs,
      memoryLimitMiB: resolvedMemoryMiB,
      additionalHostMounts: [],
      verbose: request.verbose,
      bootstrapCapabilities: isIsolatedBrowser ? [] : bootstrapCaps
    )
    isolationConfig.profileIdentity = profileIdentity
    isolationConfig.hostBridge = nil  // Strictly zero host bridge / HostMCP in Auth VM.
    isolationConfig.stagePastedAttachments = false

    let runtimeName = choice.rawValue
    TelemetryStore.shared.recordSessionStart(
      TelemetrySessionRecord(
        sessionId: sessionId,
        pid: getpid(),
        mode: isIsolatedBrowser ? "auth-browser" : "auth",
        workspacePath: profileDir.path,
        workspaceName: "auth:\(profileName)",
        profile: profileName,
        configurations: [effectiveAgent],
        primaryAgent: effectiveAgent,
        image: resolvedImage,
        runtime: runtimeName
      )
    )

    let storagePath =
      FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)
      .first!
      .appendingPathComponent("sb.lao.agentc")
      .path

    let browserForwardPort: UInt16? = isIsolatedBrowser ? allocateEphemeralLoopbackPort() : nil
    let guestBrowserPort: UInt16? = browserForwardPort != nil ? 3000 : nil
    let runtimeConfig = ContainerRuntimeConfiguration(
      storagePath: storagePath,
      endpoint: request.dockerEndpoint,
      ociRuntime: request.dockerRuntime,
      warningHandler: { msg in logger.warning("\(msg)") },
      rootfsCacheEnabled: true,
      socks5Proxy: socks5Proxy,
      hostForwardPort: browserForwardPort,
      guestInboundPort: guestBrowserPort
    )

    var browserOpenTask: Task<Void, Never>?
    if let uiPort = browserForwardPort {
      let uiURL = "http://127.0.0.1:\(uiPort)"
      logger.info("Isolated browser VM UI forwarding to \(uiURL) (100% VM egress via SOCKS5)")
      browserOpenTask = Task {
        await waitAndOpenBrowserUI(port: uiPort, urlString: uiURL)
      }
    }
    defer { browserOpenTask?.cancel() }

    let stopSignalReceived = Mutex(false)
    func stopRequested() -> Bool { stopSignalReceived.withLock { $0 } || Task.isCancelled }

    do {
      let exitCode: Int32
      let config = isolationConfig
      let task = Task {
        switch choice {
        case .docker:
          #if ContainerRuntimeDocker
            return try await executeAuthSession(
              runtime: DockerRuntime(config: runtimeConfig),
              config: config)
          #else
            throw AgentcError.runtimeNotAvailable("docker")
          #endif
        case .appleContainer:
          #if os(macOS) && ContainerRuntimeAppleContainer
            return try await executeAuthSession(
              runtime: AppleContainerRuntime(config: runtimeConfig),
              config: config)
          #else
            throw AgentcError.runtimeNotAvailable("apple-container")
          #endif
        }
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

      // Sync freshly obtained Linux VM credentials straight into macOS Keychain & local config dir.
      if !isIsolatedBrowser && effectiveAgent == "claude" {
        ProfileCredentialSync.prepareForLocalLaunch(profileHomeDir: profileHomeDir)
        if ProfileCredentialSync.hasClaudeCredentials(profileHomeDir: profileHomeDir) {
          logger.info(
            "Credentials synced for profile '\(profileName)'. Launch locally with: agentc run --local -p \(profileName)"
          )
        }
      }

      TelemetryStore.shared.recordSessionEnd(
        sessionId: sessionId,
        exitCode: exitCode,
        stopRequested: stopRequested()
      )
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

  private static func executeAuthSession<R: ContainerRuntime>(
    runtime: R,
    config: IsolationConfig
  ) async throws -> Int32 {
    do {
      let session = AgentSession(config: config, runtime: runtime)
      try await session.start()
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

  private static func resolveExternalSOCKS5Proxy(
    request: Request,
    environment: [String: String] = ProcessInfo.processInfo.environment
  ) throws -> SOCKS5Proxy? {
    let envProxy = environment["AGENTC_SOCKS5_PROXY"]?.trimmingCharacters(in: .whitespacesAndNewlines)
    let envDNS = environment["AGENTC_SOCKS5_DNS"]?.trimmingCharacters(in: .whitespacesAndNewlines)
    let dnsEndpoint = request.socks5Dns ?? (envDNS?.isEmpty == false ? envDNS : nil)
    guard let rawProxy = request.socks5Proxy ?? (envProxy?.isEmpty == false ? envProxy : nil) else {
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
    return try SOCKS5Proxy(url: rawProxy, environment: environment, dns: dns)
  }

  private static func resolveProfile(
    profile: String?,
    profileDir: String?
  ) throws -> (name: String, dir: URL) {
    if let dir = profileDir, !dir.isEmpty {
      let url = URL(fileURLWithPath: dir)
      return (url.lastPathComponent, url)
    }
    let name = (profile ?? "default").trimmingCharacters(in: .whitespacesAndNewlines)
    guard !name.isEmpty, name != ".", name != "..",
      !name.contains("/"), !name.contains("\\"), !name.contains("\0")
    else {
      throw ValidationError(
        "Invalid profile name '\(name)'. Profile names must not contain path separators or traversal segments."
      )
    }
    return (name, MigrationCheck.homeDir.appending(path: ".agentc/profiles/\(name)"))
  }

  private static func launchCompanionProxyBrowser(
    profileDir: URL,
    socks5Port: UInt16,
    timezone: String,
    locale: String,
    initialURL: String
  ) -> Process? {
    #if os(macOS)
      let fm = FileManager.default
      let candidates = [
        "/Applications/Google Chrome.app",
        "/Applications/Brave Browser.app",
        "/Applications/Arc.app",
        "/Applications/Microsoft Edge.app",
        "/Applications/Chromium.app",
      ]
      guard let appPath = candidates.first(where: { fm.fileExists(atPath: $0) }) else {
        return nil
      }
      let browserDataDir = profileDir.appendingPathComponent("oauth-browser", isDirectory: true)
      try? fm.createDirectory(at: browserDataDir, withIntermediateDirectories: true)
      UIService.seedOAuthBrowserEnglishPreferences(in: browserDataDir)
      let execPath = Bundle(path: appPath)?.executableURL?.path
      let spec = UIService.buildOAuthBrowserLaunchSpec(
        appPath: appPath,
        executablePath: execPath,
        socks5Port: socks5Port,
        browserDataDir: browserDataDir,
        timezone: timezone,
        locale: locale,
        initialURL: initialURL
      )
      let proc = Process()
      proc.executableURL = URL(fileURLWithPath: spec.executablePath)
      proc.arguments = spec.arguments
      proc.environment = spec.environment
      do {
        try proc.run()
        logger.info("Opened companion proxy-bound browser on socks5://127.0.0.1:\(socks5Port)")
        return proc
      } catch {
        logger.warning("Failed to open companion browser: \(error.localizedDescription)")
        return nil
      }
    #else
      return nil
    #endif
  }

  private static func allocateEphemeralLoopbackPort() -> UInt16? {
    #if canImport(Glibc)
      let fd = socket(AF_INET, Int32(SOCK_STREAM.rawValue), 0)
    #else
      let fd = socket(AF_INET, SOCK_STREAM, 0)
    #endif
    guard fd >= 0 else { return nil }
    defer { _ = close(fd) }
    var addr = sockaddr_in()
    addr.sin_family = sa_family_t(AF_INET)
    addr.sin_port = 0
    addr.sin_addr = in_addr(s_addr: UInt32(0x7f00_0001).bigEndian)
    let bound = withUnsafePointer(to: &addr) {
      $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
        bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
      }
    }
    guard bound == 0 else { return nil }
    var len = socklen_t(MemoryLayout<sockaddr_in>.size)
    let named = withUnsafeMutablePointer(to: &addr) {
      $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
        getsockname(fd, $0, &len)
      }
    }
    guard named == 0 else { return nil }
    return UInt16(bigEndian: addr.sin_port)
  }

  private static func waitAndOpenBrowserUI(port: UInt16, urlString: String) async {
    #if os(macOS)
      guard let url = URL(string: urlString) else { return }
      let deadline = ContinuousClock.now + .seconds(45)
      while !Task.isCancelled && ContinuousClock.now < deadline {
        var req = URLRequest(url: url)
        req.timeoutInterval = 1.5
        if let (_, resp) = try? await URLSession.shared.data(for: req),
          let http = resp as? HTTPURLResponse,
          (200...499).contains(http.statusCode)
        {
          let proc = Process()
          proc.executableURL = URL(fileURLWithPath: "/usr/bin/open")
          proc.arguments = [urlString]
          try? proc.run()
          return
        }
        try? await Task.sleep(for: .milliseconds(750))
      }
    #endif
  }
}
