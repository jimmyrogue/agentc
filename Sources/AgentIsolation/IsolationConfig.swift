#if canImport(FoundationEssentials)
  import FoundationEssentials
#else
  import Foundation
#endif

/// Determines how the container entrypoint is configured.
public enum BootstrapMode: Sendable {
  /// Mount a file (binary or script) as the container entrypoint.
  /// The agentc-bootstrap binary is the default; users can also supply
  /// a custom binary or shell script via ``--bootstrap``.
  case file(URL)

  /// Respect the container image's built-in entrypoint; do not mount a bootstrap.
  case imageDefault

  /// A short, path-free label for diagnostics.
  ///
  /// The bootstrap path can name a user's directories, so only the mode itself is
  /// reported — diagnostics must never leak filesystem layout.
  public var diagnosticLabel: String {
    switch self {
    case .file: "file"
    case .imageDefault: "image-default"
    }
  }
}

/// Protocols the resolved bootstrap binary is known to speak.
///
/// A capability is carried alongside the artifact it describes — it is never
/// inferred from a filename, and never assumed for a bootstrap agentc did not
/// resolve itself. A bootstrap that declares nothing keeps its existing behavior
/// and is never made to wait for a message it cannot produce.
public struct BootstrapCapabilities: OptionSet, Sendable, Equatable {
  public let rawValue: Int

  public init(rawValue: Int) {
    self.rawValue = rawValue
  }

  /// Speaks the profile-ownership handshake: reports the guest identity it
  /// actually resolved and waits for the host to acknowledge before running any
  /// preparation script or workload.
  public static let profileOwnershipHandshake = BootstrapCapabilities(rawValue: 1 << 0)
  public static let hostBridge = BootstrapCapabilities(rawValue: 1 << 1)
}

/// Determines how host-backed mount destinations are represented in the container.
public enum MountPathScheme: String, Codable, Sendable {
  /// Mount host paths beneath `/workspace` using a stable, canonical-path identifier.
  case workspace

  /// Preserve the caller-visible absolute host path as the container destination.
  case host
}

public enum GuestHostname {
  public static let defaultValue = "dev"

  public struct ValidationError: Error, LocalizedError, CustomStringConvertible, Equatable {
    public let message: String

    public init(_ message: String) {
      self.message = message
    }

    public var description: String { message }
    public var errorDescription: String? { message }
  }

  public static func validate(_ raw: String) throws -> String {
    let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !value.isEmpty, value.utf8.count <= 253 else {
      throw ValidationError("Invalid hostname '\(raw)': must be 1 to 253 ASCII characters.")
    }
    guard !value.hasPrefix("."), !value.hasSuffix(".") else {
      throw ValidationError("Invalid hostname '\(raw)': cannot start or end with '.'.")
    }
    let labels = value.split(separator: ".", omittingEmptySubsequences: false)
    for label in labels {
      guard !label.isEmpty, label.utf8.count <= 63 else {
        throw ValidationError("Invalid hostname '\(raw)': each label must be 1 to 63 characters.")
      }
      guard let first = label.unicodeScalars.first, let last = label.unicodeScalars.last,
        isASCIIAlphanumeric(first), isASCIIAlphanumeric(last)
      else {
        throw ValidationError(
          "Invalid hostname '\(raw)': labels must start and end with an ASCII letter or digit.")
      }
      for scalar in label.unicodeScalars {
        guard isASCIIAlphanumeric(scalar) || scalar == "-" else {
          throw ValidationError(
            "Invalid hostname '\(raw)': only ASCII letters, digits, hyphens, and dots are allowed.")
        }
      }
    }
    return value
  }

  private static func isASCIIAlphanumeric(_ scalar: UnicodeScalar) -> Bool {
    (scalar >= "a" && scalar <= "z")
      || (scalar >= "A" && scalar <= "Z")
      || (scalar >= "0" && scalar <= "9")
  }
}

/// Realistic overseas workstation defaults (timezone, locale, terminal capabilities)
/// applied when SOCKS5 isolation or explicit persona settings are configured.
public enum OverseasPersona {
  public static let defaultTimezone = "America/Los_Angeles"
  public static let defaultLocale = "en_US.UTF-8"
  public static let defaultLanguage = "en_US:en"

  public struct ValidationError: Error, LocalizedError, CustomStringConvertible, Equatable {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var description: String { message }
    public var errorDescription: String? { message }
  }

  public static func validateTimezone(_ raw: String) throws -> String {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty, trimmed.utf8.count <= 64,
      !trimmed.hasPrefix("/"), !trimmed.hasSuffix("/"), !trimmed.contains("..")
    else {
      throw ValidationError(
        "Invalid timezone '\(raw)': expected an IANA name like America/Los_Angeles.")
    }
    let segments = trimmed.split(separator: "/", omittingEmptySubsequences: false)
    guard (1...3).contains(segments.count),
      segments.allSatisfy({ segment in
        !segment.isEmpty
          && segment.unicodeScalars.allSatisfy { scalar in
            let v = scalar.value
            return (v >= 0x30 && v <= 0x39)
              || (v >= 0x41 && v <= 0x5A)
              || (v >= 0x61 && v <= 0x7A)
              || v == 0x5F || v == 0x2D || v == 0x2B
          }
      })
    else {
      throw ValidationError(
        "Invalid timezone '\(raw)': expected an IANA name like America/Los_Angeles.")
    }
    return trimmed
  }

  public static func validateLocale(_ raw: String) throws -> String {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty, trimmed.utf8.count <= 64,
      trimmed.unicodeScalars.allSatisfy({ scalar in
        let v = scalar.value
        return (v >= 0x30 && v <= 0x39)
          || (v >= 0x41 && v <= 0x5A)
          || (v >= 0x61 && v <= 0x7A)
          || v == 0x5F || v == 0x2D || v == 0x2E || v == 0x40
      })
    else {
      throw ValidationError(
        "Invalid locale '\(raw)': expected a POSIX locale like en_US.UTF-8.")
    }
    return trimmed
  }

  public static func applyDefaults(
    to environment: [String: String],
    timezone: String?,
    locale: String?,
    socks5Active: Bool,
    disableTelemetry: Bool = false,
    telemetryMode: String? = nil
  ) -> [String: String] {
    let resolvedTelemetryMode: String
    if let explicit = telemetryMode?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
      ["minimal", "silent", "default"].contains(explicit)
    {
      resolvedTelemetryMode = explicit
    } else {
      resolvedTelemetryMode = disableTelemetry ? "minimal" : "default"
    }
    guard socks5Active || timezone != nil || locale != nil || resolvedTelemetryMode != "default" else {
      return environment
    }
    var result = environment
    if let effectiveTZ = timezone ?? (socks5Active ? defaultTimezone : nil), result["TZ"] == nil {
      result["TZ"] = effectiveTZ
    }
    if let effectiveLocale = locale ?? (socks5Active ? defaultLocale : nil) {
      if result["LANG"] == nil { result["LANG"] = effectiveLocale }
      if result["LC_ALL"] == nil { result["LC_ALL"] = effectiveLocale }
      if result["LC_CTYPE"] == nil { result["LC_CTYPE"] = effectiveLocale }
      if result["LANGUAGE"] == nil {
        let base = effectiveLocale.split(separator: ".").first.map(String.init) ?? "en_US"
        let short = base.split(separator: "_").first.map(String.init) ?? "en"
        result["LANGUAGE"] = base == short ? base : "\(base):\(short)"
      }
    }
    if result["TERM"] == nil { result["TERM"] = "xterm-256color" }
    if result["COLORTERM"] == nil { result["COLORTERM"] = "truecolor" }
    if resolvedTelemetryMode == "minimal" || resolvedTelemetryMode == "silent" {
      if result["DISABLE_TELEMETRY"] == nil { result["DISABLE_TELEMETRY"] = "1" }
      if result["DISABLE_ERROR_REPORTING"] == nil { result["DISABLE_ERROR_REPORTING"] = "1" }
      if result["DISABLE_BUG_COMMAND"] == nil { result["DISABLE_BUG_COMMAND"] = "1" }
      if result["DO_NOT_TRACK"] == nil { result["DO_NOT_TRACK"] = "1" }
    }
    if resolvedTelemetryMode == "silent" {
      if result["CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC"] == nil {
        result["CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC"] = "1"
      }
    }
    if socks5Active {
      // Strip loopback proxy env vars in enforced transparent SOCKS5 mode so
      // guest CLI tools never attempt to dial an unreachable host proxy port.
      let proxyKeys = ["HTTP_PROXY", "HTTPS_PROXY", "ALL_PROXY", "http_proxy", "https_proxy", "all_proxy"]
      for key in proxyKeys {
        if let val = result[key]?.lowercased(),
          val.contains("127.0.0.1") || val.contains("localhost") || val.contains("[::1]")
        {
          result.removeValue(forKey: key)
        }
      }
      // Strip macOS-specific host metadata env vars that can leak host OS or region encoding.
      let macHostLeakKeys = [
        "__CF_USER_TEXT_ENCODING",
        "Apple_PubSub_Socket_Render",
        "XPC_FLAGS",
        "XPC_SERVICE_NAME",
        "CFBundleIdentifier",
        "SECURITYSESSIONID",
        "LaunchInstanceID",
      ]
      for key in macHostLeakKeys {
        result.removeValue(forKey: key)
      }
    }
    return result
  }
}

/// Configuration for running an isolated agent container session.
public struct IsolationConfig: Sendable {
  /// Container image reference (e.g. "ghcr.io/jimmyrogue/agentc:latest").
  public var image: String

  /// Hostname assigned to the container (default: "dev").
  public var hostname: String

  /// Host directory to mount as /home/agent inside the container.
  public var profileHomeDir: URL

  /// Host workspace directory to mount inside the container.
  /// Its destination is controlled by ``mountPathScheme``.
  public var workspace: URL

  public var workingSubdirectory: String?

  /// Controls how destinations are chosen for the workspace and additional host mounts.
  public var mountPathScheme: MountPathScheme

  /// Subfolder names within the workspace to mask with empty read-only mounts.
  /// Strips leading/trailing slashes. Multiple values allowed.
  public var excludeFolders: [String]

  /// Host directory containing agent configurations (cloned repo).
  /// Mounted read-only at /agent-isolation/agents in the container.
  public var configurationsDir: URL

  /// Ordered list of configuration names to activate.
  ///
  /// Each configuration's `dependsOn` entries are expanded before the session
  /// starts, so dependencies are activated first; see ``AgentConfigurationResolver``.
  public var configurations: [String]

  /// Controls how the container entrypoint is set up.
  public var bootstrapMode: BootstrapMode

  /// Host directory holding the agentc Toolkit, mounted read-only at
  /// `/agent-isolation/toolkit`.
  ///
  /// The bootstrap appends its `bin` to the end of `PATH`, so these tools are
  /// only reached for names the image does not provide itself. `nil` mounts
  /// nothing and leaves the container with exactly what its image ships.
  public var toolkitDir: URL?

  /// Arguments forwarded to the container entrypoint.
  public var arguments: [String]

  /// User-defined environment variables passed to the container.
  /// The `AGENTC_*` namespace is reserved for internal bootstrap controls; names in it
  /// are dropped when the session starts.
  public var environment: [String: String]

  /// Whether to allocate a pseudo-TTY. Typically true when stdin is a terminal.
  public var allocateTTY: Bool

  /// Number of CPUs to allocate to the container.
  public var cpuCount: Int

  /// Memory limit for the container in mebibytes (MiB).
  public var memoryLimitMiB: Int

  /// Additional host directories to mount inside the container.
  /// Destinations follow ``mountPathScheme``.
  public var additionalHostMounts: [URL]

  /// When true, passes `AGENTC_VERBOSE=1` to the container so that the bootstrap
  /// prints extra information (e.g. prepare.sh progress).
  public var verbose: Bool

  /// When true, the session allocates a raw PTY whose bytes flow through
  /// ``AgentSession/rawOut`` and accept input via ``AgentSession/write(_:)``,
  /// with ``AgentSession/resize(cols:rows:)`` to adjust the terminal size.
  ///
  /// When false (the default), the session attaches to the current terminal
  /// or standard streams per ``allocateTTY``; in that mode ``AgentSession/rawOut``
  /// finishes immediately on ``AgentSession/start(entrypoint:timeout:)`` and
  /// ``AgentSession/write(_:)`` / ``AgentSession/resize(cols:rows:)`` throw.
  public var customPTY: Bool

  /// Explicit non-terminal streams for protocol proxies. Overrides terminal selection.
  public var ioOverride: ContainerConfiguration.IO?

  /// Explicitly authorized host bridge. Nil leaves the isolation boundary unchanged.
  public var hostBridge: HostBridgeAttachment?

  /// Enables relay use of the existing bootstrap mount. Supplies that mount when
  /// bootstrapMode is imageDefault, without overriding the image entrypoint.
  public var mcpRelayBootstrap: URL?
  public static let mcpRelayExecutable = "/entrypoint-bootstrap/bootstrap"

  /// Optional sink for startup phase measurements, mirroring
  /// ``ContainerRuntimeConfiguration/diagnostics``. `nil` (the default) records nothing.
  public var diagnostics: StartupDiagnostics?

  /// Optional observation of session stdin/stdout, without changing terminal mode.
  public var stdioObserver: StdioObserver?

  /// When true (the default) and the session is attached to the current terminal,
  /// host media files pasted via bracketed paste are copied into a session-private
  /// read-only mount (`/tmp/attachments`) and their paths rewritten for the container.
  public var stagePastedAttachments: Bool

  /// What the resolved bootstrap can take part in.
  ///
  /// Declared alongside the resolved artifact rather than guessed from its path:
  /// a custom `--bootstrap` script and an image's own entrypoint both declare
  /// nothing, and keep their existing behavior.
  public var bootstrapCapabilities: BootstrapCapabilities

  /// Persistent hardware & network identity scoped to the active Profile.
  public var profileIdentity: ProfileIdentity? = nil

  /// Force an exclusive profile-ownership repair for this session.
  ///
  /// A one-shot diagnostic control — never a persistent project setting. Selected
  /// configuration preparation still runs afterwards; this does not bypass it.
  public var repairProfileOwnership: Bool

  /// Treat the runtime's ownership mapping as characterized even when it does not
  /// claim to be, so the fast path can be validated on a new runtime.
  ///
  /// Experimental. Leave `false` unless you are the one doing the characterizing.
  public var profileOwnershipFastPathOptIn: Bool

  public init(
    image: String,
    hostname: String = GuestHostname.defaultValue,
    profileHomeDir: URL,
    workspace: URL,
    workingSubdirectory: String? = nil,
    mountPathScheme: MountPathScheme = .workspace,
    excludeFolders: [String] = [],
    configurationsDir: URL,
    configurations: [String] = ["claude"],
    bootstrapMode: BootstrapMode = .imageDefault,
    toolkitDir: URL? = nil,
    arguments: [String] = [],
    environment: [String: String] = [:],
    allocateTTY: Bool = false,
    cpuCount: Int = 4,
    memoryLimitMiB: Int = 4096,
    additionalHostMounts: [URL] = [],
    verbose: Bool = false,
    customPTY: Bool = false,
    diagnostics: StartupDiagnostics? = nil,
    stdioObserver: StdioObserver? = nil,
    stagePastedAttachments: Bool = true,
    bootstrapCapabilities: BootstrapCapabilities = [],
    repairProfileOwnership: Bool = false,
    profileOwnershipFastPathOptIn: Bool = false
  ) {
    self.image = image
    self.hostname = hostname
    self.profileHomeDir = profileHomeDir
    self.workspace = workspace
    self.workingSubdirectory = workingSubdirectory
    self.mountPathScheme = mountPathScheme
    self.excludeFolders = excludeFolders
    self.configurationsDir = configurationsDir
    self.configurations = configurations
    self.bootstrapMode = bootstrapMode
    self.toolkitDir = toolkitDir
    self.arguments = arguments
    self.environment = environment
    self.allocateTTY = allocateTTY
    self.cpuCount = cpuCount
    self.memoryLimitMiB = memoryLimitMiB
    self.additionalHostMounts = additionalHostMounts
    self.verbose = verbose
    self.customPTY = customPTY
    self.diagnostics = diagnostics
    self.stdioObserver = stdioObserver
    self.stagePastedAttachments = stagePastedAttachments
    self.bootstrapCapabilities = bootstrapCapabilities
    self.repairProfileOwnership = repairProfileOwnership
    self.profileOwnershipFastPathOptIn = profileOwnershipFastPathOptIn
  }
}
