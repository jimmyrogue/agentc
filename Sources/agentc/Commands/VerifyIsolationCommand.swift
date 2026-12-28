import AgentIsolation
import ArgumentParser
import Foundation

struct VerifyIsolationCommand: AsyncParsableCommand, LoggedCommand {
  @OptionGroup var logging: LoggingOptions

  static let configuration = CommandConfiguration(
    commandName: "verify-isolation",
    abstract: "Run live macOS Seatbelt and proxy SSRF probes to verify local isolation guarantees",
    discussion: """
      Executes live kernel-level Seatbelt (`sandbox-exec`) and loopback proxy probes \
      covering direct IPv4/IPv6 TCP, UDP, mDNSResponder DNS leaks, unlisted loopback ports, \
      proxy SSRF filtering, hardware UUID/serial hiding, and sensitive filesystem/Keychain \
      vaulting.

      Exits with status 0 when all probes pass, or 1 if any probe fails.

      Examples:
        agentc verify-isolation
        agentc verify-isolation --privacy paranoid
        agentc verify-isolation --privacy hardened --json
      """
  )

  @Option(
    name: .long,
    help: "Privacy hardening level to verify: standard, hardened (default), or paranoid."
  )
  var privacy: LocalPrivacyMode = .hardened

  @Flag(
    name: .long,
    help: "Output the full structured verification report as JSON."
  )
  var json: Bool = false

  mutating func run() async throws {
    let report = try await IsolationVerifier.run(privacy: privacy)
    if json {
      let encoder = JSONEncoder()
      encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
      let data = try encoder.encode(report)
      print(String(decoding: data, as: UTF8.self))
    } else {
      print(report.formattedSummary())
    }
    throw ExitCode(report.allPassed ? 0 : 1)
  }
}
