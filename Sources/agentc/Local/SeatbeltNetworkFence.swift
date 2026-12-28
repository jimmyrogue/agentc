import AgentIsolation
import Foundation

/// Builds macOS Seatbelt (`sandbox-exec`) pure network-fence profiles for local execution mode.
///
/// The profile deliberately leaves filesystem access, Xcode, simulators, Keychain,
/// Chrome, and Mach/Unix IPC unrestricted so local development stays at full native speed,
/// while blocking all direct outbound IP connections at the kernel level so neither
/// Claude Code nor any child process (git, curl, python, MCP servers) can bypass
/// agentc's proxy exit and leak the host IP or DNS.
enum SeatbeltNetworkFence {
  static let sandboxExecPath = "/usr/bin/sandbox-exec"

  struct FenceError: Error, LocalizedError, CustomStringConvertible {
    let message: String
    init(_ message: String) { self.message = message }
    var description: String { message }
    var errorDescription: String? { message }
  }

  struct PrivacyPolicy: Sendable, Equatable {
    var level: LocalPrivacyMode
    var realHomePath: String
    var activeProfileDir: String?
    var workspacePath: String?
    var desktopMode: Bool
    var allowSSH: Bool
    var allowHostKeychain: Bool
    var allowLaunchServices: Bool

    init(
      level: LocalPrivacyMode = .standard,
      realHomePath: String = MigrationCheck.homeDir.path,
      activeProfileDir: String? = nil,
      workspacePath: String? = nil,
      desktopMode: Bool = false,
      allowSSH: Bool = false,
      allowHostKeychain: Bool = false,
      allowLaunchServices: Bool = false
    ) {
      self.level = level
      self.realHomePath = realHomePath
      self.activeProfileDir = activeProfileDir
      self.workspacePath = workspacePath
      self.desktopMode = desktopMode
      self.allowSSH = allowSSH
      self.allowHostKeychain = allowHostKeychain
      self.allowLaunchServices = allowLaunchServices
    }
  }

  /// Generates a Seatbelt `(version 1)` profile string for the given mode, proxy port,
  /// and optional privacy hardening policy.
  /// Returns `nil` when `mode == .off` and privacy hardening is inactive (`.standard` or `nil`).
  static func profile(
    mode: LocalNetworkFenceMode,
    proxyPort: UInt16?,
    extraLoopbackPorts: [UInt16] = [],
    privacy: PrivacyPolicy? = nil
  ) throws -> String? {
    let activePrivacy: PrivacyPolicy? = (privacy?.level == .standard) ? nil : privacy
    if mode == .off && activePrivacy == nil {
      return nil
    }

    var lines: [String] = [
      "(version 1)",
      "(allow default)",
    ]

    switch mode {
    case .off:
      break

    case .strict:
      lines.append(contentsOf: [
        ";; Block macOS system DNS daemon Unix socket so non-proxy lookups cannot leak host DNS,",
        ";; while keeping other Unix sockets (Xcode, simctl, CoreDevice, LocalTranslatorServer) open.",
        "(deny network-outbound (literal \"/private/var/run/mDNSResponder\"))",
        "(deny network-outbound (literal \"/var/run/mDNSResponder\"))",
        ";; Deny all direct outbound IPv4/IPv6 connections to prevent host IP leaks.",
        "(deny network-outbound (remote ip))",
        ";; Permit loopback (session proxy, local dev servers, local MCP, OAuth callbacks).",
        "(allow network-outbound (remote ip \"localhost:*\"))",
      ])

    case .proxyOnly:
      guard let proxyPort, proxyPort > 0 else {
        throw FenceError(
          "Local network fence mode 'proxy-only' requires an active proxy port."
        )
      }
      var allowedPorts: [UInt16] = [proxyPort]
      for port in extraLoopbackPorts where port > 0 && !allowedPorts.contains(port) {
        allowedPorts.append(port)
      }
      lines.append(contentsOf: [
        ";; Block macOS system DNS daemon Unix socket so non-proxy lookups cannot leak host DNS,",
        ";; while keeping other Unix sockets (Xcode, simctl, CoreDevice, LocalTranslatorServer) open.",
        "(deny network-outbound (literal \"/private/var/run/mDNSResponder\"))",
        "(deny network-outbound (literal \"/var/run/mDNSResponder\"))",
        ";; Deny all direct outbound IPv4/IPv6 connections (including other host proxies).",
        "(deny network-outbound (remote ip))",
        ";; Permit only the session's dedicated loopback proxy port(s).",
      ])
      for port in allowedPorts {
        lines.append("(allow network-outbound (remote ip \"localhost:\(port)\"))")
      }
    }

    if let activePrivacy {
      lines.append(contentsOf: privacyRules(for: activePrivacy))
    }

    return lines.joined(separator: "\n")
  }

  /// Wraps `(executable, arguments)` in `/usr/bin/sandbox-exec -p <profile> -- ...`
  /// when fencing or privacy hardening is active on macOS.
  static func wrapCommand(
    executable: String,
    arguments: [String],
    mode: LocalNetworkFenceMode,
    proxyPort: UInt16?,
    extraLoopbackPorts: [UInt16] = [],
    privacy: PrivacyPolicy? = nil,
    sandboxExecPath: String = Self.sandboxExecPath
  ) throws -> (executable: String, arguments: [String]) {
    guard let profileText = try profile(
      mode: mode,
      proxyPort: proxyPort,
      extraLoopbackPorts: extraLoopbackPorts,
      privacy: privacy
    ) else {
      return (executable, arguments)
    }
    #if os(macOS)
      guard FileManager.default.isExecutableFile(atPath: sandboxExecPath) else {
        throw FenceError(
          "macOS Seatbelt binary '\(sandboxExecPath)' is unavailable. Pass --local-network off to run without a kernel network fence, or use VM mode."
        )
      }
      return (
        executable: sandboxExecPath,
        arguments: ["-p", profileText, "--", executable] + arguments
      )
    #else
      throw FenceError(
        "Seatbelt network fencing is only supported on macOS. Pass --local-network off or use VM mode."
      )
    #endif
  }

  // MARK: - Privacy Hardening Rules

  private static func privacyRules(for policy: PrivacyPolicy) -> [String] {
    var rules: [String] = []
    let homeVariants = pathVariants(policy.realHomePath)

    // Hardened + Paranoid: Hardware fingerprint blocking.
    // NOTE: Never deny `kern.hostname` (crashes Node.js v26 with SIGABRT and Chromium with SIGTRAP).
    rules.append(contentsOf: [
      ";; Privacy hardening (\(policy.level.rawValue)): hardware fingerprint blocking",
      "(deny iokit-get-properties (iokit-registry-entry-class \"IOPlatformExpertDevice\"))",
      "(deny iokit-get-properties (iokit-property \"IOPlatformUUID\" \"IOPlatformSerialNumber\" \"IOMACAddress\" \"local-mac-address\" \"mac-address\" \"board-id\" \"serial-number\" \"model-number\" \"regulatory-model-number\" \"model-config\"))",
      "(deny nvram-get)",
      "(deny syscall-unix (syscall-number SYS_gethostuuid))",
      "(deny sysctl-read (sysctl-name \"hw.model\" \"hw.uuid\" \"kern.uuid\") (sysctl-name-prefix \"net.routetable\"))",
      "(deny file-read* (subpath \"/Library/Preferences/SystemConfiguration\"))",
      "(deny mach-lookup (global-name-prefix \"com.apple.SystemConfiguration.\"))",
    ])

    // Hardened + Paranoid: Sensitive filesystem & Keychain vaulting.
    rules.append(";; Privacy hardening: sensitive filesystem & Keychain vaulting")
    for home in homeVariants {
      let escapedHome = escapeSBPLString(home)
      if !policy.allowSSH {
        rules.append("(deny file-read* file-write* (subpath \"\(escapedHome)/.ssh\"))")
      }
      rules.append(contentsOf: [
        "(deny file-read* file-write* (subpath \"\(escapedHome)/.aws\"))",
        "(deny file-read* file-write* (subpath \"\(escapedHome)/.gnupg\"))",
        "(deny file-read* file-write* (subpath \"\(escapedHome)/.kube\"))",
        "(deny file-read* file-write* (literal \"\(escapedHome)/.netrc\"))",
        "(deny file-read* file-write* (subpath \"\(escapedHome)/Library/LaunchAgents\"))",
        "(deny file-read* file-write* (literal \"\(escapedHome)/.agentc/translator.json\"))",
        "(deny file-read* file-write* (literal \"\(escapedHome)/.agentc/vm-proxy.json\"))",
        "(deny file-read* file-write* (subpath \"\(escapedHome)/.agentc/profiles\"))",
      ])
      if !policy.allowHostKeychain {
        rules.append("(deny file-read* file-write* (subpath \"\(escapedHome)/Library/Keychains\"))")
      }
    }

    if let activeProfileDir = policy.activeProfileDir, !activeProfileDir.isEmpty {
      for variant in pathVariants(activeProfileDir) {
        rules.append(
          "(allow file-read* file-write* (subpath \"\(escapeSBPLString(variant))\"))"
        )
      }
    }

    if !policy.allowHostKeychain {
      rules.append(
        "(deny mach-lookup (global-name \"com.apple.secd\") (global-name \"com.apple.securityd.xpc\") (global-name \"com.apple.security.cloudkeychainproxy3\"))"
      )
    }

    // Hardened + Paranoid: Mach IPC & daemon escape blocking.
    rules.append(contentsOf: [
      ";; Privacy hardening: Mach IPC & daemon escape blocking",
      "(deny mach-lookup (global-name-prefix \"com.apple.nsurlsessiond\") (global-name \"com.apple.dnssd.service\") (global-name \"com.apple.ocspd\") (global-name \"com.apple.coreservices.uauseractivitypasteboardclient.xpc\") (global-name \"com.apple.xpc.loginitemregisterd\") (global-name \"com.apple.xpc.smd\") (global-name \"com.apple.ServiceManagement.daemons.modify\") (global-name \"com.apple.coreservices.appleevents\") (global-name \"com.apple.applescript\"))",
      ";; Privacy hardening: block Apple DeviceCheck / App Attest / Secure Enclave attestation & host VPN enumeration",
      "(deny mach-lookup (global-name \"com.apple.devicecheckd\") (global-name \"com.apple.appattestd\") (global-name \"com.apple.ctkd.token-client\") (global-name \"com.apple.CryptoTokenKit.setoken\") (global-name \"com.apple.nehelper\") (global-name \"com.apple.nesessionmanager\") (global-name \"com.apple.nesessionmanager.content-filter\"))",
      "(deny distributed-notification-post)",
      "(deny job-creation)",
    ])

    if !policy.allowLaunchServices {
      rules.append(contentsOf: [
        "(deny lsopen)",
        "(deny mach-lookup (global-name \"com.apple.coreservices.launchservicesd\") (global-name-prefix \"com.apple.lsd.\"))",
      ])
    }

    if policy.desktopMode {
      rules.append(contentsOf: [
        ";; Desktop mode: block Squirrel/ShipIt background auto-updaters while keeping WindowServer open",
        "(deny process-exec (regex #\"/Squirrel\\.framework/\"))",
        "(deny file-write* (regex #\"\\.ShipIt\"))",
      ])
    }

    if policy.level == .paranoid {
      rules.append(contentsOf: [
        ";; Paranoid hardening: full IOKit, clipboard, disk arbitration, process-info & write confinement",
        "(deny iokit-open)",
        "(deny iokit-get-properties)",
        "(deny mach-lookup (global-name \"com.apple.pasteboard.1\") (global-name \"com.apple.DiskArbitration.diskarbitrationd\") (global-name \"com.apple.diskmanagementd\"))",
      ])
      if !policy.desktopMode {
        rules.append("(deny mach-lookup (global-name \"com.apple.windowserver.active\"))")
      }
      rules.append(contentsOf: [
        "(deny process-info* (target others))",
        "(deny file-write*)",
      ])

      if let workspacePath = policy.workspacePath, !workspacePath.isEmpty {
        for variant in pathVariants(workspacePath) {
          rules.append("(allow file-write* (subpath \"\(escapeSBPLString(variant))\"))")
        }
      }
      if let activeProfileDir = policy.activeProfileDir, !activeProfileDir.isEmpty {
        for variant in pathVariants(activeProfileDir) {
          rules.append("(allow file-write* (subpath \"\(escapeSBPLString(variant))\"))")
        }
      }
      rules.append(contentsOf: [
        "(allow file-write* (subpath \"/private/tmp\"))",
        "(allow file-write* (subpath \"/private/var/folders\"))",
      ])
      for home in homeVariants {
        let escapedHome = escapeSBPLString(home)
        rules.append("(allow file-write* (subpath \"\(escapedHome)/Library/Caches\"))")
        if !policy.desktopMode {
          rules.append(
            "(allow file-write* (subpath \"\(escapedHome)/Library/Developer/Xcode/DerivedData\"))"
          )
        }
      }
      rules.append(contentsOf: [
        "(allow file-write* (literal \"/dev/null\") (literal \"/dev/zero\") (literal \"/dev/dtracehelper\") (literal \"/dev/tty\") (regex #\"^/dev/ttys[0-9]+$\") (regex #\"^/dev/fd/[0-9]+$\"))",
      ])
      if policy.desktopMode {
        rules.append("(deny file-write* (regex #\"\\.ShipIt\"))")
      }
    }

    return rules
  }

  private static func escapeSBPLString(_ value: String) -> String {
    value
      .replacingOccurrences(of: "\0", with: "")
      .replacingOccurrences(of: "\r", with: "")
      .replacingOccurrences(of: "\n", with: "")
      .replacingOccurrences(of: "\\", with: "\\\\")
      .replacingOccurrences(of: "\"", with: "\\\"")
  }

  /// Normalizes a path by removing trailing slashes and also includes the `/private/...`
  /// canonical macOS form for `/tmp`, `/var`, and `/etc` symlinks so Seatbelt vnode
  /// matching works both for standard paths and temporary directories.
  private static func pathVariants(_ rawPath: String) -> [String] {
    var trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
    while trimmed.count > 1 && trimmed.hasSuffix("/") {
      trimmed.removeLast()
    }
    guard !trimmed.isEmpty else { return [] }
    var variants: [String] = [trimmed]
    #if os(macOS)
      for prefix in ["/tmp", "/var", "/etc"] {
        if trimmed == prefix || trimmed.hasPrefix(prefix + "/") {
          let canonical = "/private" + trimmed
          if !variants.contains(canonical) {
            variants.append(canonical)
          }
          break
        }
      }
    #endif
    return variants
  }
}
