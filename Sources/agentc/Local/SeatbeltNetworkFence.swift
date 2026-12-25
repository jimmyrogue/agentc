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

  /// Generates a Seatbelt `(version 1)` profile string for the given mode and proxy port.
  /// Returns `nil` when `mode == .off`.
  static func profile(
    mode: LocalNetworkFenceMode,
    proxyPort: UInt16?,
    extraLoopbackPorts: [UInt16] = []
  ) throws -> String? {
    switch mode {
    case .off:
      return nil

    case .strict:
      return """
        (version 1)
        (allow default)
        ;; Block macOS system DNS daemon Unix socket so non-proxy lookups cannot leak host DNS,
        ;; while keeping other Unix sockets (Xcode, simctl, CoreDevice, LocalTranslatorServer) open.
        (deny network-outbound (literal "/private/var/run/mDNSResponder"))
        (deny network-outbound (literal "/var/run/mDNSResponder"))
        ;; Deny all direct outbound IPv4/IPv6 connections to prevent host IP leaks.
        (deny network-outbound (remote ip))
        ;; Permit loopback (session proxy, local dev servers, local MCP, OAuth callbacks).
        (allow network-outbound (remote ip "localhost:*"))
        """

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
      let portRules = allowedPorts.map { port in
        "(allow network-outbound (remote ip \"localhost:\(port)\"))"
      }.joined(separator: "\n")
      return """
        (version 1)
        (allow default)
        ;; Block macOS system DNS daemon Unix socket so non-proxy lookups cannot leak host DNS,
        ;; while keeping other Unix sockets (Xcode, simctl, CoreDevice, LocalTranslatorServer) open.
        (deny network-outbound (literal "/private/var/run/mDNSResponder"))
        (deny network-outbound (literal "/var/run/mDNSResponder"))
        ;; Deny all direct outbound IPv4/IPv6 connections (including other host proxies).
        (deny network-outbound (remote ip))
        ;; Permit only the session's dedicated loopback proxy port(s).
        \(portRules)
        """
    }
  }

  /// Wraps `(executable, arguments)` in `/usr/bin/sandbox-exec -p <profile> -- ...`
  /// when fencing is active on macOS.
  static func wrapCommand(
    executable: String,
    arguments: [String],
    mode: LocalNetworkFenceMode,
    proxyPort: UInt16?,
    extraLoopbackPorts: [UInt16] = [],
    sandboxExecPath: String = Self.sandboxExecPath
  ) throws -> (executable: String, arguments: [String]) {
    guard let profileText = try profile(
      mode: mode, proxyPort: proxyPort, extraLoopbackPorts: extraLoopbackPorts)
    else {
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
}
