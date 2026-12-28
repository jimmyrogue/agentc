import AgentIsolation
import ArgumentParser
import Foundation

struct DesktopCommand: AsyncParsableCommand, LoggedCommand {
  @OptionGroup var logging: LoggingOptions

  static let configuration = CommandConfiguration(
    commandName: "desktop",
    abstract: "Launch Claude Desktop (or a custom macOS app) inside agentc's proxy and Seatbelt privacy fence",
    discussion: """
      Starts agentc's proxy sidecar and loopback HTTP→SOCKS5 bridge (with LiveFlow telemetry \
      and updater domain blocking), isolates Chromium/Electron user data and Keychain storage \
      per profile, and enforces a macOS Seatbelt network + hardened privacy fence.

      Examples:
        agentc desktop -p work-us
        agentc desktop -p work-us --local-privacy paranoid
        agentc desktop -p work-us --block-domain sentry.io --dry-run
        agentc desktop -p work-us --app /Applications/Claude.app --mock-keychain
      """
  )

  @Option(name: .shortAndLong, help: "Profile name (stored at ~/.agentc/profiles/<name>/).")
  var profile: String?

  @Option(name: .long, help: "Custom profile directory path (overrides --profile).")
  var profileDir: String?

  @Option(
    name: .long,
    help: "Path to the .app bundle or executable (default: /Applications/Claude.app/Contents/MacOS/Claude)."
  )
  var app: String?

  @Option(
    name: .customLong("local-network"),
    help: "Outbound network fence mode: proxy-only (default when proxy is active), strict, or off."
  )
  var localNetwork: LocalNetworkFenceMode?

  @Option(
    name: .customLong("local-privacy"),
    help: "Seatbelt privacy hardening level: standard, hardened (default), or paranoid."
  )
  var localPrivacy: LocalPrivacyMode?

  @Option(
    name: .customLong("socks5-proxy"),
    help: "Explicit upstream socks5://HOST:PORT proxy override."
  )
  var socks5Proxy: String?

  @Option(
    name: .customLong("socks5-dns"),
    help: "Upstream DNS over TCP through SOCKS5 as IPv4:PORT."
  )
  var socks5Dns: String?

  @Option(name: .customLong("timezone"), help: "IANA timezone override (e.g. America/Los_Angeles).")
  var timezone: String?

  @Option(name: .customLong("locale"), help: "Locale override (e.g. en_US.UTF-8).")
  var locale: String?

  @Flag(
    name: .customLong("preserve-app-sandbox"),
    help: "Omit Chromium's --no-sandbox flag and preserve the app's own sandbox."
  )
  var preserveAppSandbox: Bool = false

  @Flag(
    name: .customLong("mock-keychain"),
    help: "Pass --use-mock-keychain instead of using the profile's isolated Keychain DB."
  )
  var mockKeychain: Bool = false

  @Option(
    name: .customLong("block-domain"),
    help: "Additional domain (or subdomain suffix) to block at the proxy bridge. Repeatable."
  )
  var blockDomain: [String] = []

  @Flag(
    name: .customLong("dry-run"),
    help: "Print the resolved launch command, environment, and Seatbelt SBPL profile without launching."
  )
  var dryRun: Bool = false

  @Flag(name: .long, help: "Skip the migration check for legacy ~/.claudec data.")
  var suppressMigrationFromClaudec: Bool = false

  @Argument(parsing: .remaining, help: "Additional arguments forwarded to the desktop application.")
  var extraArguments: [String] = []

  mutating func run() async throws {
    let request = LocalDesktopRunner.Request(
      profile: profile,
      profileDir: profileDir,
      appPath: app,
      localNetwork: localNetwork,
      localPrivacy: localPrivacy,
      socks5Proxy: socks5Proxy,
      socks5Dns: socks5Dns,
      timezone: timezone,
      locale: locale,
      preserveAppSandbox: preserveAppSandbox,
      mockKeychain: mockKeychain,
      blockedDomains: blockDomain,
      dryRun: dryRun,
      suppressMigrationFromClaudec: suppressMigrationFromClaudec,
      extraArguments: extraArguments
    )
    let exitCode = try await LocalDesktopRunner.run(request)
    throw ExitCode(exitCode)
  }
}
