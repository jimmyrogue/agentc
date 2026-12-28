import AgentIsolation
import ArgumentParser

#if canImport(FoundationEssentials)
  import FoundationEssentials
#else
  import Foundation
#endif

struct EnvironmentVariableOption: ExpressibleByArgument, Sendable, Equatable {
  let key: String
  let value: String

  init?(argument: String) {
    guard let separator = argument.firstIndex(of: "="), separator != argument.startIndex else {
      return nil
    }

    let key = String(argument[..<separator])
    let value = String(argument[argument.index(after: separator)...])
    guard !key.contains("\0"), !value.contains("\0") else {
      return nil
    }

    self.key = key
    self.value = value
  }
}

extension MountPathScheme: ExpressibleByArgument {}
extension ExecutionMode: ExpressibleByArgument {}
extension LocalNetworkFenceMode: ExpressibleByArgument {}
extension LocalPrivacyMode: ExpressibleByArgument {}

struct SharedOptions: ParsableArguments {
  @OptionGroup var logging: LoggingOptions

  @Option(
    name: .long,
    help: ArgumentHelp(
      "Append session stdin and stdout to a file with stdin: and stdout: prefixes.",
      valueName: "file"),
    completion: .file())
  var stdioLogFile: String?

  @Option(name: .shortAndLong, help: "Container runtime.")
  var runtime: RuntimeChoice?

  @Flag(
    name: .long,
    help:
      "Run the agent natively on macOS behind agentc's overseas proxy, isolated CLAUDE_CONFIG_DIR, and Seatbelt network fence (no VM)."
  )
  var local: Bool = false

  @Flag(
    name: .long,
    help: "Force isolated VM container mode (overrides project agent.executionMode = 'local')."
  )
  var vm: Bool = false

  @Option(
    name: .customLong("local-network"),
    help: "Outbound network fence in --local mode: proxy-only (default), strict, or off."
  )
  var localNetwork: LocalNetworkFenceMode?

  @Option(
    name: .customLong("local-privacy"),
    help: "Local mode privacy hardening: standard (default), hardened, or paranoid."
  )
  var localPrivacy: LocalPrivacyMode?

  @Option(name: .shortAndLong, help: "Profile name (stored at ~/.agentc/profiles/<name>/).")
  var profile: String?

  @Option(name: .long, help: "Custom profile directory path (overrides --profile).")
  var profileDir: String?

  static let defaultImage = "ghcr.io/jimmyrogue/agentc:latest"

  @Option(
    name: .shortAndLong,
    help: "Container image reference (default: ghcr.io/jimmyrogue/agentc:latest).")
  var image: String?

  @Option(
    name: .long,
    help: "Hostname inside the container (default: dev).")
  var hostname: String?

  @Flag(
    name: .long,
    inversion: .prefixedNo,
    help: "Pull latest image before running."
  )
  var updateImage: Bool = false

  @Flag(name: .long, help: "Keep old image after a successful update pull.")
  var keepOldImage: Bool = false

  @Option(name: .shortAndLong, help: "Host directory to mount as the workspace.")
  var workspace: String?

  @Option(
    name: .customLong("mount-path-scheme"),
    help: "Container destination scheme for host mounts (workspace or host)."
  )
  var mountPathScheme: MountPathScheme?

  @Option(
    name: .customLong("exclude"),
    help: "Comma-separated workspace sub-folders to mask with empty overlays.")
  var excludeFolders: String?

  @Option(name: .customLong("bootstrap"), help: "Path to a custom bootstrap/entrypoint script.")
  var bootstrapScript: String?

  @Flag(
    name: .customLong("respect-image-entrypoint"),
    help: "Use the container image's built-in entrypoint instead of the agentc bootstrap."
  )
  var respectImageEntrypoint: Bool = false

  @Option(
    name: .customLong("toolkit"),
    help: ArgumentHelp(
      "Directory holding an agentc Toolkit to mount, instead of the published one.",
      valueName: "path"))
  var toolkitPath: String?

  @Flag(
    name: .customLong("no-toolkit"),
    help: "Do not mount the agentc Toolkit; use only what the image provides."
  )
  var noToolkit: Bool = false

  @Option(
    name: .long,
    help: ArgumentHelp("Additional host directory to mount in the container.", valueName: "path")
  )
  var additionalMount: [String] = []

  @Option(
    name: .shortAndLong,
    help: ArgumentHelp(
      "Set a container environment variable. Repeat to set multiple variables.",
      valueName: "KEY=VALUE")
  )
  var env: [EnvironmentVariableOption] = []

  @Option(
    name: .long,
    help:
      "Force guest IPv4 TCP, UDP, and DNS through socks5://HOST:PORT (Apple runtime only)."
  )
  var socks5Proxy: String?

  @Option(
    name: .customLong("socks5-dns"),
    help: "Upstream DNS over TCP through SOCKS5 as IPv4:PORT (default: 1.1.1.1:53)."
  )
  var socks5Dns: String?

  @Option(
    name: .customLong("timezone"),
    help:
      "Guest IANA timezone (e.g. America/Los_Angeles). Defaults to America/Los_Angeles in SOCKS5 mode."
  )
  var timezone: String?

  @Option(
    name: .customLong("locale"),
    help: "Guest locale (e.g. en_US.UTF-8). Defaults to en_US.UTF-8 in SOCKS5 mode."
  )
  var locale: String?

  @Flag(name: .long, help: "Authorize configured host binaries to execute outside the container.")
  var allowHostBinaries: Bool = false

  @Flag(name: .long, help: "Declare that a custom --bootstrap implements agentc host-bridge-v1.")
  var bootstrapHostBridge: Bool = false

  @Option(
    name: [.short, .customLong("configurations")],
    help: "Comma-separated agent configuration names."
  )
  var configurationsFlag: String?

  @Option(name: .long, help: "Path to the local configurations directory.")
  var configurationsDir: String?

  @Option(name: .long, help: "Git repo URL for agent configurations.")
  var configurationsRepo: String?

  @Option(name: .long, help: "Seconds between configuration repo update checks.")
  var configurationsUpdateInterval: Int?

  @Option(name: .long, help: "Docker Engine API endpoint (socket path or tcp://host:port).")
  var dockerEndpoint: String?

  @Option(
    name: .long,
    help: ArgumentHelp(
      "Docker runtime to run the container with (e.g. kata, runsc, runc). "
        + "Defaults to the strongest isolation the daemon offers.",
      valueName: "name")
  )
  var dockerRuntime: String?

  @Option(
    name: .customLong("cpus"),
    help: "Number of CPUs to allocate to the container (default: 4).")
  var cpuCount: Int?

  @Option(
    name: .customLong("memory-mib"),
    help: "Container memory limit in MiB (default: 4096).")
  var memoryLimitMiB: Int?

  @Flag(
    name: .customLong("rootfs-cache"),
    inversion: .prefixedNo,
    help: ArgumentHelp(
      "Reuse an unpacked image rootfs across sessions via copy-on-write clones (enabled by default; pass --no-rootfs-cache to disable).",
      discussion: """
        A speed optimization for the Apple Containerization runtime; \
        Docker manages its own image storage and ignores it. Every session gets a \
        fresh, independent writable rootfs either way (cloned via APFS clonefile on macOS \
        and deleted on exit), with the shared cache bounded to the 2 most recently used images. \
        Pass --no-rootfs-cache to unpack directly into each session instead. \
        Never persisted in project settings.
        """)
  )
  var rootfsCache: Bool = true

  @Flag(
    name: .customLong("repair-profile-ownership"),
    help: ArgumentHelp(
      "Take exclusive access to the profile and repair its home ownership.",
      discussion: """
        Use after importing files into a profile, changing ownership by hand, or \
        restoring a profile in place — an ownership record cannot detect those. \
        Selected configuration preparation still runs; this does not bypass it. \
        Fails with an actionable error if another agentc session is using the \
        profile. One-shot, never persisted in project settings.

        On a runtime whose ownership fast path is not enabled, every start already \
        repairs ownership, so this changes nothing beyond taking the profile \
        exclusively for the duration. Apple Containerization's share has synthetic \
        ownership that cannot be repaired; there this flag takes exclusive access \
        and checks that the agent can use the home and managed directories.
        """)
  )
  var repairProfileOwnership: Bool = false

  @Flag(
    name: .customLong("profile-ownership-fast-path"),
    help: ArgumentHelp(
      "Enable the profile-ownership fast path on a runtime that has not declared it.",
      discussion: """
        Experimental. The fast path skips the per-start recursive ownership repair \
        and relies on a recorded ownership state, which is only sound once the \
        runtime's mount ownership mapping has been characterized. Use it to do \
        that characterization, not in day-to-day runs.
        """,
      visibility: .hidden)
  )
  var profileOwnershipFastPath: Bool = false

  @Flag(name: .long, help: "Skip the migration check for legacy ~/.claudec data.")
  var suppressMigrationFromClaudec: Bool = false

  var verbose: Bool { logging.verbose }

  @Option(name: .customLong("agentc-folder"), help: "Custom project settings folder path.")
  var agentcFolder: String?
}

// MARK: - Project Settings

extension SharedOptions {
  static func resolvePath(
    _ path: String,
    relativeTo base: URL,
    homeDirectory: URL = MigrationCheck.homeDir
  ) -> URL {
    let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
    let expanded: String
    if trimmed == "~" {
      expanded = homeDirectory.path
    } else if trimmed.hasPrefix("~/") {
      expanded = homeDirectory.appendingPathComponent(String(trimmed.dropFirst(2))).path
    } else {
      expanded = trimmed
    }
    let combined = expanded.hasPrefix("/") ? expanded : base.appendingPathComponent(expanded).path
    var components: [Substring] = []
    for component in combined.split(separator: "/", omittingEmptySubsequences: true) {
      switch component {
      case ".":
        continue
      case "..":
        if !components.isEmpty { components.removeLast() }
      default:
        components.append(component)
      }
    }
    let normalized = components.isEmpty ? "/" : "/" + components.joined(separator: "/")
    return URL(fileURLWithPath: normalized)
  }

  private static func canonicalPath(_ url: URL) -> String {
    let resolved = url.resolvingSymlinksInPath().standardizedFileURL.path
    #if os(macOS)
      for prefix in ["/tmp", "/var", "/etc"] {
        if resolved == prefix || resolved.hasPrefix(prefix + "/") {
          return "/private" + resolved
        }
      }
    #endif
    return resolved
  }

  private static func isUsableProjectRoot(_ projectRoot: URL, homeDirectory: URL) -> Bool {
    let canonicalRoot = canonicalPath(projectRoot)
    return canonicalRoot != "/" && canonicalRoot != canonicalPath(homeDirectory)
  }

  func loadLocatedProjectSettings(
    currentDirectory: URL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
  ) throws -> ProjectSettings.Located? {
    if let folder = agentcFolder, !folder.isEmpty {
      let folderURL = Self.resolvePath(folder, relativeTo: currentDirectory)
      guard let settings = try ProjectSettings.loadValidated(fromFolder: folderURL) else {
        return nil
      }
      return ProjectSettings.Located(
        settings: settings,
        projectRoot: folderURL.deletingLastPathComponent()
      )
    }
    let startDir: URL
    if let workspace, !workspace.isEmpty {
      startDir = Self.resolvePath(workspace, relativeTo: currentDirectory)
    } else {
      startDir = Self.resolvePath(currentDirectory.path, relativeTo: currentDirectory)
    }
    return try ProjectSettings.findLocatedValidated(from: startDir)
  }

  func loadProjectSettings(
    currentDirectory: URL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
  ) throws -> ProjectSettings? {
    try loadLocatedProjectSettings(currentDirectory: currentDirectory)?.settings
  }
}

// MARK: - Resolution helpers

extension SharedOptions {
  /// Resolve profile directory and name from options.
  func resolveProfile(projectSettings: ProjectSettings? = nil) throws -> (name: String, dir: URL) {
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
    let home = MigrationCheck.homeDir
    return (
      name,
      home.appending(path: ".agentc/profiles/\(name)")
    )
  }

  /// Resolve configurations directory.
  func resolveConfigurationsDir() -> URL {
    ConfigurationsManager.resolveDirectory(explicit: configurationsDir)
  }

  func resolveWorkspaceAndSubdirectory(
    located: ProjectSettings.Located? = nil,
    currentDirectory: URL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath),
    homeDirectory: URL = MigrationCheck.homeDir
  ) -> (workspace: URL, workingSubdirectory: String?) {
    if let ws = workspace, !ws.isEmpty {
      return (Self.resolvePath(ws, relativeTo: currentDirectory, homeDirectory: homeDirectory), nil)
    }
    if agentcFolder == nil || agentcFolder?.isEmpty == true,
      let projectRoot = located?.projectRoot,
      Self.isUsableProjectRoot(projectRoot, homeDirectory: homeDirectory)
    {
      let canonicalRoot = Self.canonicalPath(projectRoot)
      let canonicalCwd = Self.canonicalPath(currentDirectory)
      let prefix = canonicalRoot + "/"
      if canonicalCwd.hasPrefix(prefix) {
        let relativeSubpath = String(canonicalCwd.dropFirst(prefix.count))
        if !relativeSubpath.isEmpty {
          return (projectRoot, relativeSubpath)
        }
      }
    }
    return (currentDirectory, nil)
  }

  func resolveWorkspace(
    located: ProjectSettings.Located? = nil,
    currentDirectory: URL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath),
    homeDirectory: URL = MigrationCheck.homeDir
  ) -> URL {
    resolveWorkspaceAndSubdirectory(
      located: located,
      currentDirectory: currentDirectory,
      homeDirectory: homeDirectory
    ).workspace
  }

  /// Resolve host-backed mount destinations. CLI flag → project settings → workspace.
  func resolveMountPathScheme(projectSettings: ProjectSettings? = nil) -> MountPathScheme {
    mountPathScheme ?? projectSettings?.agent?.mountPathScheme ?? .workspace
  }

  /// Resolve excluded folders list.
  /// When both CLI and project settings specify excludes, both sets are merged.
  func resolveExcludeFolders(projectSettings: ProjectSettings? = nil) -> [String] {
    var result = [String]()
    if let raw = excludeFolders, !raw.isEmpty {
      result.append(contentsOf: raw.split(separator: ",").map(String.init))
    }
    if let extras = projectSettings?.agent?.excludes {
      result.append(contentsOf: extras)
    }
    return result
  }

  /// Resolve the ordered list of configuration names.
  ///
  /// Priority: explicit flag → project settings → profile settings.json → `["claude"]` default.
  func resolveConfigurations(
    positional: String?, profileDir: URL, projectSettings: ProjectSettings? = nil
  ) -> [String] {
    // 1. Explicit (flag or positional)
    if let explicit = configurationsFlag ?? positional, !explicit.isEmpty {
      return explicit.split(separator: ",").map { String($0).trimmingCharacters(in: .whitespaces) }
    }
    // 2. Project settings
    if let configs = projectSettings?.agent?.configurations, !configs.isEmpty {
      return configs
    }
    // 3. Profile settings.json
    let settingsURL = profileDir.appendingPathComponent("settings.json")
    if let data = try? Data(contentsOf: settingsURL),
      let settings = try? JSONDecoder().decode(ProfileSettings.self, from: data),
      let configs = settings.configurations, !configs.isEmpty
    {
      return configs
    }
    // 4. Default
    return ["claude"]
  }

  /// A bootstrap and what it is known to be able to do.
  struct ResolvedBootstrap {
    var mode: BootstrapMode
    var capabilities: BootstrapCapabilities
  }

  /// Resolve the bootstrap mode from CLI flags, project settings, and installed binary.
  ///
  /// Priority: CLI --respect-image-entrypoint → CLI --bootstrap → project settings → installed binary.
  ///
  /// Capabilities are automatically attached only to the bootstrap agentc installed itself,
  /// and only when its recorded digest still matches. A user-supplied `--bootstrap`
  /// script and an image's own entrypoint declare nothing. Host bridging additionally
  /// permits an explicit CLI assertion via --bootstrap-host-bridge.
  func resolveBootstrapMode(
    projectSettings: ProjectSettings? = nil,
    projectRoot: URL? = nil,
    currentDirectory: URL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath),
    homeDirectory: URL = MigrationCheck.homeDir
  ) async throws
    -> ResolvedBootstrap
  {
    if respectImageEntrypoint {
      return ResolvedBootstrap(mode: .imageDefault, capabilities: [])
    }
    if let path = bootstrapScript, !path.isEmpty {
      return ResolvedBootstrap(
        mode: .file(Self.resolvePath(path, relativeTo: currentDirectory, homeDirectory: homeDirectory)),
        capabilities: [])
    }
    if let agent = projectSettings?.agent {
      if agent.respectImageEntrypoint == true {
        return ResolvedBootstrap(mode: .imageDefault, capabilities: [])
      }
      if let path = agent.bootstrap, !path.isEmpty {
        let settingsBase: URL
        if let projectRoot, Self.isUsableProjectRoot(projectRoot, homeDirectory: homeDirectory) {
          settingsBase = projectRoot
        } else {
          settingsBase = currentDirectory
        }
        return ResolvedBootstrap(
          mode: .file(Self.resolvePath(path, relativeTo: settingsBase, homeDirectory: homeDirectory)),
          capabilities: [])
      }
    }
    let binary = try await BootstrapManager.resolveBootstrapBinary(verbose: verbose)
    return ResolvedBootstrap(
      mode: .file(binary), capabilities: BootstrapManager.capabilities(of: binary))
  }

  /// Resolve the agentc Toolkit directory to mount, or `nil` to mount none.
  ///
  /// Nothing is mounted when the image keeps its own entrypoint: without the
  /// bootstrap there is no one to put the toolkit on `PATH`.
  func resolveToolkitDir(bootstrapMode: BootstrapMode) async -> URL? {
    guard !noToolkit else { return nil }
    guard case .file = bootstrapMode else { return nil }
    return await ToolkitManager.resolveToolkit(override: toolkitPath, verbose: verbose)
  }

  /// Resolve image reference. CLI flag → project settings → default.
  func resolveImage(projectSettings: ProjectSettings? = nil) -> String {
    image ?? projectSettings?.agent?.image ?? Self.defaultImage
  }

  /// Resolve container hostname. CLI flag → project settings → default ("dev").
  func resolveHostname(projectSettings: ProjectSettings? = nil) throws -> String {
    guard let raw = hostname ?? projectSettings?.agent?.hostname else {
      return GuestHostname.defaultValue
    }
    return try GuestHostname.validate(raw)
  }

  /// Resolve the explicit Docker runtime. CLI flag → project settings → nil (auto-select).
  ///
  /// Returns the value verbatim — runtime names are administrator-defined aliases, and
  /// Docker can invoke containerd shims that never appear in its registered-runtime list,
  /// so there is nothing here we could meaningfully validate against.
  func resolveDockerRuntime(projectSettings: ProjectSettings? = nil) -> String? {
    let value = dockerRuntime ?? projectSettings?.docker?.runtime
    guard let trimmed = value?.trimmingCharacters(in: .whitespaces), !trimmed.isEmpty else {
      return nil
    }
    return trimmed
  }

  /// Resolve CPU count. CLI flag → project settings → 4.
  func resolveCpuCount(projectSettings: ProjectSettings? = nil) -> Int {
    cpuCount ?? projectSettings?.agent?.cpus ?? 4
  }

  /// Resolve memory limit. CLI flag → project settings → 4096.
  func resolveMemoryLimitMiB(projectSettings: ProjectSettings? = nil) -> Int {
    memoryLimitMiB ?? projectSettings?.agent?.memoryMiB ?? 4096
  }

  /// Resolve additional host mounts.
  /// When both CLI flags and project settings specify mounts, both sets are mounted.
  func resolveAdditionalMounts(
    projectSettings: ProjectSettings? = nil,
    projectRoot: URL? = nil,
    currentDirectory: URL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath),
    homeDirectory: URL = MigrationCheck.homeDir
  ) -> [URL] {
    var result = additionalMount
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { !$0.isEmpty }
      .map { Self.resolvePath($0, relativeTo: currentDirectory, homeDirectory: homeDirectory) }
    if let extras = projectSettings?.agent?.additionalMounts {
      let settingsBase: URL
      if let projectRoot, Self.isUsableProjectRoot(projectRoot, homeDirectory: homeDirectory) {
        settingsBase = projectRoot
      } else {
        settingsBase = currentDirectory
      }
      result.append(
        contentsOf: extras
          .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
          .filter { !$0.isEmpty }
          .map { Self.resolvePath($0, relativeTo: settingsBase, homeDirectory: homeDirectory) }
      )
    }
    return result
  }

  /// Resolve container environment variables.
  /// Project settings provide defaults; CLI values override matching keys.
  func resolveEnvironment(projectSettings: ProjectSettings? = nil) -> [String: String] {
    var result = projectSettings?.agent?.environment ?? [:]
    for variable in env {
      result[variable.key] = variable.value
    }
    return result
  }

  func resolveTimezone(projectSettings: ProjectSettings? = nil) throws -> String? {
    guard let raw = timezone ?? projectSettings?.agent?.timezone else { return nil }
    return try OverseasPersona.validateTimezone(raw)
  }

  func resolveLocale(projectSettings: ProjectSettings? = nil) throws -> String? {
    guard let raw = locale ?? projectSettings?.agent?.locale else { return nil }
    return try OverseasPersona.validateLocale(raw)
  }

  func resolveSOCKS5Proxy(
    projectSettings: ProjectSettings? = nil,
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
      if let requireFlag = environment["AGENTC_REQUIRE_SOCKS5"]?.lowercased(),
        requireFlag == "1" || requireFlag == "true"
      {
        throw SOCKS5Proxy.ConfigurationError(
          "SOCKS5 proxy is required (AGENTC_REQUIRE_SOCKS5 is set), but none was configured.")
      }
      guard dnsEndpoint == nil else {
        throw SOCKS5Proxy.ConfigurationError(
          "--socks5-dns / agent.socks5Dns requires a SOCKS5 proxy (--socks5-proxy / agent.socks5Proxy)."
        )
      }
      return nil
    }
    guard RuntimeChoice.resolve(explicit: runtime) == .appleContainer else {
      throw SOCKS5Proxy.ConfigurationError(
        "SOCKS5 enforcement requires the Apple Containerization runtime.")
    }
    let dns = try dnsEndpoint.map { try SOCKS5DNS(url: $0) } ?? .default
    return try SOCKS5Proxy(url: value, environment: environment, dns: dns)
  }

  /// Resolve entrypoint arguments.
  ///
  /// - `defaultArguments`: used when no CLI rest arguments are given; CLI overrides.
  /// - `additionalArguments`: always appended regardless.
  func resolveArguments(
    entrypointArguments: [String], projectSettings: ProjectSettings? = nil
  ) -> [String] {
    var args: [String]
    if entrypointArguments.isEmpty {
      args = projectSettings?.agent?.defaultArguments ?? []
    } else {
      args = entrypointArguments
    }
    if let additional = projectSettings?.agent?.additionalArguments {
      args.append(contentsOf: additional)
    }
    return args
  }
}

/// Settings from a profile's settings.json.
private struct ProfileSettings: Decodable {
  var configurations: [String]?
}
