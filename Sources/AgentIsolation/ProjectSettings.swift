#if canImport(FoundationEssentials)
  import FoundationEssentials
#else
  import Foundation
#endif

/// Execution mode for an agent session.
public enum ExecutionMode: String, Codable, Sendable, CaseIterable, Equatable {
  /// Full isolated Linux VM container (default, strongest filesystem isolation).
  case vm
  /// Native macOS local execution behind agentc's proxy sidecar, isolated
  /// CLAUDE_CONFIG_DIR/profile persona, and macOS Seatbelt pure network fence.
  case local
}

/// Outbound network fence policy applied to local-mode agent sessions on macOS.
public enum LocalNetworkFenceMode: String, Codable, Sendable, CaseIterable, Equatable {
  /// Blocks all direct non-loopback outbound IP traffic; permits localhost (proxy,
  /// local dev servers, local MCP) and Unix domain sockets (Xcode, simctl, IPC).
  case strict
  /// Blocks all outbound IP traffic except the session's exact loopback proxy port
  /// (and Unix domain sockets). Prevents escaping via other host proxies.
  case proxyOnly = "proxy-only"
  /// Disables the Seatbelt kernel fence and relies only on proxy environment variables.
  /// Use when local tools must reach LAN devices (e.g., Wi-Fi physical devices).
  case off
}

/// Privacy hardening level applied on top of the Seatbelt network fence in local mode.
public enum LocalPrivacyMode: String, Codable, Sendable, CaseIterable, Equatable {
  /// Network + DNS fence only (keeps full host FS, Keychain, and LaunchServices open).
  case standard
  /// Hardened privacy: blocks hardware UUID/serial/MAC IOKit & SYS_gethostuuid reads,
  /// masks sensitive host dirs (~/.ssh, ~/.aws, sibling profiles, login.keychain-db),
  /// and blocks LaunchServices/nsurlsessiond/ShipIt IPC escapes while keeping dev tools working.
  case hardened
  /// Paranoid privacy: adds full IOKit/clipboard/process-info blocks and strict write confinement
  /// to workspace, active profile, /tmp, and caches.
  case paranoid
}

/// Project-level settings loaded from `.agentc/settings.json`.
///
/// Place this file in your project root (or any ancestor directory) to set defaults
/// for `agentc` invocations within the project tree.  All fields are optional;
/// only the values you specify take effect.
public struct ProjectSettings: Codable, Sendable, Equatable {
  public struct Located: Sendable, Equatable {
    public var settings: ProjectSettings
    public var projectRoot: URL

    public init(settings: ProjectSettings, projectRoot: URL) {
      self.settings = settings
      self.projectRoot = URL(fileURLWithPath: projectRoot.path, isDirectory: true)
    }
  }

  public var agent: AgentSettings?
  public var docker: DockerSettings?

  public init(agent: AgentSettings? = nil, docker: DockerSettings? = nil) {
    self.agent = agent
    self.docker = docker
  }

  /// Settings specific to the Docker runtime backend.
  public struct DockerSettings: Codable, Sendable, Equatable {
    /// The runtime to run containers with, e.g. `kata`, `runsc`, or `runc`.
    ///
    /// Runtime names are administrator-defined aliases and Docker can also invoke
    /// fully-qualified containerd shims that are not registered with the daemon, so this
    /// value is passed through unvalidated. Setting it also opts out of the security
    /// warning shown when only `runc` is available.
    public var runtime: String?

    public init(runtime: String? = nil) {
      self.runtime = runtime
    }
  }

  public struct AgentSettings: Codable, Sendable, Equatable {
    public var image: String?
    public var hostname: String?
    public var timezone: String?
    public var locale: String?
    public var profile: String?
    public var mountPathScheme: MountPathScheme?
    public var excludes: [String]?
    public var configurations: [String]?
    public var additionalMounts: [String]?
    public var environment: [String: String]?
    public var socks5Proxy: String?
    public var socks5Dns: String?
    public var defaultArguments: [String]?
    public var additionalArguments: [String]?
    public var cpus: Int?
    public var memoryMiB: Int?
    public var bootstrap: String?
    public var respectImageEntrypoint: Bool?
    public var hostBinaries: [HostBinaryMapping]?
    /// Opt-in flag for the legacy container `host-exec <cmd>` CLI shim.
    /// Defaults to `false` (nil) so agents interact exclusively through the neutral
    /// `devtools` MCP server and remain unaware of the host.
    public var allowHostCommandRequests: Bool?
    /// Automatic policy for on-demand `host-exec` requests: "ask" (default/nil),
    /// "once", "session", "always", or "deny".
    public var hostCommandApprovalPolicy: String?
    public var disableTelemetry: Bool?
    /// Granular telemetry privacy mode: "minimal" (blocks telemetry/error reporting,
    /// keeps auto-updater & feature flags), "silent" (sets CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC=1),
    /// or "default" (no telemetry env overrides).
    public var telemetryMode: String?
    /// When true, blocks launching a VM session if proxy is unavailable, exits in an unsupported
    /// region (e.g. CN/HK/MO), or mismatches the Profile's bound region.
    public var strictRegionGuard: Bool?
    /// Explicit opt-in to run the local OTel collector (otel.internal:4318) and
    /// inject CLAUDE_CODE_ENABLE_TELEMETRY=1 for Monitor inspection. Off by default.
    public var captureLocalOTel: Bool?
    public var mcpProxy: MCPProxySettings?
    public var hostMCP: HostMCPSettings?
    public var acp: ACPSettings?
    /// Optional per-project override for the built-in Claude Code bidirectional translator.
    /// `nil` inherits the global setting from `~/.agentc/translator.json`.
    public var translatorEnabled: Bool?
    /// Execution mode: `.vm` (default isolated container) or `.local` (native macOS host
    /// with proxy sidecar, isolated profile dir, and Seatbelt pure network fence).
    public var executionMode: ExecutionMode?
    /// Outbound network fence mode when `executionMode == .local` (default: `.proxyOnly`).
    public var localNetworkFence: LocalNetworkFenceMode?
    /// Local mode privacy hardening level (default: `.standard`).
    public var localPrivacy: LocalPrivacyMode?

    public struct MCPProxySettings: Codable, Sendable, Equatable {
      /// Localhost HTTP MCP upstream URL on the host (e.g. "http://127.0.0.1:3425").
      public var upstream: String
      /// Localhost port exposed to the container via `mcp.internal:<port>` (default: 3426).
      public var port: UInt16?
      /// Neutral hostname substituted for the real host machine name in MCP responses.
      public var aliasHostname: String?

      public init(upstream: String, port: UInt16? = nil, aliasHostname: String? = nil) {
        self.upstream = upstream
        self.port = port
        self.aliasHostname = aliasHostname
      }
    }

    public struct ACPSettings: Codable, Sendable, Equatable {
      /// Opt in to running client-provided stdio MCP commands outside the container.
      public var bridgeHostStdioMcp: Bool?

      public init(bridgeHostStdioMcp: Bool? = nil) {
        self.bridgeHostStdioMcp = bridgeHostStdioMcp
      }
    }

    public init(
      image: String? = nil,
      hostname: String? = nil,
      timezone: String? = nil,
      locale: String? = nil,
      profile: String? = nil,
      mountPathScheme: MountPathScheme? = nil,
      excludes: [String]? = nil,
      configurations: [String]? = nil,
      additionalMounts: [String]? = nil,
      environment: [String: String]? = nil,
      socks5Proxy: String? = nil,
      socks5Dns: String? = nil,
      defaultArguments: [String]? = nil,
      additionalArguments: [String]? = nil,
      cpus: Int? = nil,
      memoryMiB: Int? = nil,
      bootstrap: String? = nil,
      respectImageEntrypoint: Bool? = nil,
      hostBinaries: [HostBinaryMapping]? = nil,
      allowHostCommandRequests: Bool? = nil,
      hostCommandApprovalPolicy: String? = nil,
      disableTelemetry: Bool? = nil,
      telemetryMode: String? = nil,
      strictRegionGuard: Bool? = nil,
      captureLocalOTel: Bool? = nil,
      mcpProxy: MCPProxySettings? = nil,
      hostMCP: HostMCPSettings? = nil,
      acp: ACPSettings? = nil,
      translatorEnabled: Bool? = nil,
      executionMode: ExecutionMode? = nil,
      localNetworkFence: LocalNetworkFenceMode? = nil,
      localPrivacy: LocalPrivacyMode? = nil
    ) {
      self.image = image
      self.hostname = hostname
      self.timezone = timezone
      self.locale = locale
      self.profile = profile
      self.mountPathScheme = mountPathScheme
      self.excludes = excludes
      self.configurations = configurations
      self.additionalMounts = additionalMounts
      self.environment = environment
      self.socks5Proxy = socks5Proxy
      self.socks5Dns = socks5Dns
      self.defaultArguments = defaultArguments
      self.additionalArguments = additionalArguments
      self.cpus = cpus
      self.memoryMiB = memoryMiB
      self.bootstrap = bootstrap
      self.respectImageEntrypoint = respectImageEntrypoint
      self.hostBinaries = hostBinaries
      self.allowHostCommandRequests = allowHostCommandRequests
      self.hostCommandApprovalPolicy = hostCommandApprovalPolicy
      self.disableTelemetry = disableTelemetry
      self.telemetryMode = telemetryMode
      self.strictRegionGuard = strictRegionGuard
      self.captureLocalOTel = captureLocalOTel
      self.mcpProxy = mcpProxy
      self.hostMCP = hostMCP
      self.acp = acp
      self.translatorEnabled = translatorEnabled
      self.executionMode = executionMode
      self.localNetworkFence = localNetworkFence
      self.localPrivacy = localPrivacy
    }
  }

  /// The folder names to probe at each directory level, in priority order.
  private static let folderNames = [".boite", ".agentc"]

  /// CLI policy loading must not silently discard a malformed network policy.
  /// Unlike the legacy best-effort discovery API, the first present file wins,
  /// and unreadable or malformed files fail instead of disabling restrictions.
  public static func findLocatedValidated(from startDir: URL) throws -> Located? {
    var dir = startDir.standardizedFileURL
    while true {
      for folderName in folderNames {
        if let settings = try loadValidated(fromFolder: dir.appendingPathComponent(folderName)) {
          return Located(settings: settings, projectRoot: dir)
        }
      }
      let parent = dir.deletingLastPathComponent()
      if parent.path == dir.path { return nil }
      dir = parent
    }
  }

  public static func findValidated(from startDir: URL) throws -> ProjectSettings? {
    try findLocatedValidated(from: startDir)?.settings
  }

  public static func loadValidated(fromFolder folder: URL) throws -> ProjectSettings? {
    let file = folder.appendingPathComponent("settings.json")
    let data: Data
    do {
      data = try Data(contentsOf: file)
    } catch {
      // CocoaError is available in FoundationEssentials, including static Linux.
      if let error = error as? CocoaError,
        error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile
      {
        return nil
      }
      throw SOCKS5Proxy.ConfigurationError("Cannot read project settings at \(file.path).")
    }
    do {
      return try JSONDecoder().decode(Self.self, from: data)
    } catch {
      // Do not expose config contents (which may contain credentials) in errors.
      throw SOCKS5Proxy.ConfigurationError("Invalid project settings at \(file.path).")
    }
  }

  /// Searches upward from `startDir` for a settings file.
  ///
  /// At each directory level, checks for `settings.json` inside the candidate
  /// folders (in priority order).  Returns the first successfully decoded
  /// settings, or `nil` if the filesystem root is reached without a match.
  public static func findLocated(from startDir: URL) -> Located? {
    var dir = startDir.standardizedFileURL
    while true {
      for folderName in folderNames {
        let settingsURL =
          dir
          .appendingPathComponent(folderName)
          .appendingPathComponent("settings.json")
        if let settings = load(from: settingsURL) {
          return Located(settings: settings, projectRoot: dir)
        }
      }
      let parent = dir.deletingLastPathComponent()
      if parent.path == dir.path { break }
      dir = parent
    }
    return nil
  }

  public static func find(from startDir: URL) -> ProjectSettings? {
    findLocated(from: startDir)?.settings
  }

  /// Loads settings from a specific folder (e.g. the path given via `--agentc-folder`).
  public static func load(fromFolder folder: URL) -> ProjectSettings? {
    load(from: folder.appendingPathComponent("settings.json"))
  }

  /// Loads and decodes a settings file at the given URL.
  private static func load(from url: URL) -> ProjectSettings? {
    guard let data = try? Data(contentsOf: url),
      let settings = try? JSONDecoder().decode(ProjectSettings.self, from: data)
    else {
      return nil
    }
    return settings
  }
}
