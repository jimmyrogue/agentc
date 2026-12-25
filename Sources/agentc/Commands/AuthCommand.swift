import AgentIsolation
import ArgumentParser
import Foundation

struct AuthCommand: AsyncParsableCommand, LoggedCommand {
  @OptionGroup var logging: LoggingOptions

  static let configuration = CommandConfiguration(
    commandName: "auth",
    abstract: "Sign in or register an agent account inside a minimal zero-code-mount VM",
    discussion: """
      Launches a lightweight, ephemeral Linux VM dedicated strictly to authentication \
      and account registration (zero workspace mounts, zero HostMCP/HostBridge, forced \
      zero-leak SOCKS5 egress bound to the profile's persistent identity).

      Once sign-in finishes, the VM is immediately destroyed and credentials are synced \
      for native macOS execution (`agentc run --local -p <profile>`).

      Examples:
        agentc auth -p work-us                        # sign in Claude inside minimal Auth VM
        agentc auth -p work-us --no-browser           # CLI-only OAuth flow (paste URL manually)
        agentc auth -p work-us --interactive          # open interactive agent session in Auth VM
        agentc auth -p fresh-us --isolated-browser    # boot isolated Chromium browser VM
      """
  )

  @Option(name: .shortAndLong, help: "Profile name (stored at ~/.agentc/profiles/<name>/).")
  var profile: String?

  @Option(name: .long, help: "Custom profile directory path (overrides --profile).")
  var profileDir: String?

  @Option(name: .shortAndLong, help: "Agent to authenticate: claude (default), codex, copilot, agy.")
  var agent: String = "claude"

  @Flag(
    name: .long,
    help: "Launch the agent interactively instead of running its non-interactive login subcommand."
  )
  var interactive: Bool = false

  @Flag(
    name: .long,
    inversion: .prefixedNo,
    help: "Open a companion proxy-bound browser sharing the exact same exit IP (default: enabled)."
  )
  var browser: Bool = true

  @Flag(
    name: .customLong("isolated-browser"),
    help: "Boot a fully isolated Chromium browser VM for registration and strict web verification."
  )
  var isolatedBrowser: Bool = false

  @Option(
    name: .customLong("browser-image"),
    help: "OCI image for --isolated-browser mode (default: \(AuthVMRunner.defaultIsolatedBrowserImage))."
  )
  var browserImage: String = AuthVMRunner.defaultIsolatedBrowserImage

  @Option(name: .long, help: "Initial URL to open in browser / --isolated-browser mode.")
  var url: String?

  @Option(name: .shortAndLong, help: "Container image reference override.")
  var image: String?

  @Option(name: .shortAndLong, help: "Container runtime.")
  var runtime: RuntimeChoice?

  @Option(name: .long, help: "Docker Engine API endpoint (socket path or tcp://host:port).")
  var dockerEndpoint: String?

  @Option(name: .long, help: "Docker runtime override (e.g. kata, runsc, runc).")
  var dockerRuntime: String?

  @Option(name: .long, help: "Explicit socks5://HOST:PORT proxy override.")
  var socks5Proxy: String?

  @Option(name: .customLong("socks5-dns"), help: "Upstream DNS over TCP through SOCKS5 as IPv4:PORT.")
  var socks5Dns: String?

  @Option(name: .customLong("timezone"), help: "IANA timezone override (e.g. America/Los_Angeles).")
  var timezone: String?

  @Option(name: .customLong("locale"), help: "Locale override (e.g. en_US.UTF-8).")
  var locale: String?

  @Option(name: .customLong("cpus"), help: "CPU count for the Auth VM (default: 2).")
  var cpuCount: Int?

  @Option(name: .customLong("memory-mib"), help: "Memory limit in MiB (default: 768; 1536 for isolated browser).")
  var memoryLimitMiB: Int?

  @Option(name: .long, help: "Path to the local configurations directory.")
  var configurationsDir: String?

  @Option(name: .long, help: "Git repo URL for agent configurations.")
  var configurationsRepo: String?

  @Option(name: .long, help: "Seconds between configuration repo update checks.")
  var configurationsUpdateInterval: Int?

  @Flag(name: .long, help: "Skip the migration check for legacy ~/.claudec data.")
  var suppressMigrationFromClaudec: Bool = false

  mutating func run() async throws {
    let request = AuthVMRunner.Request(
      profile: profile,
      profileDir: profileDir,
      agent: agent,
      interactive: interactive,
      withBrowser: browser,
      isolatedBrowser: isolatedBrowser,
      browserImage: browserImage,
      initialURL: url,
      image: image,
      runtime: runtime,
      dockerEndpoint: dockerEndpoint,
      dockerRuntime: dockerRuntime,
      socks5Proxy: socks5Proxy,
      socks5Dns: socks5Dns,
      timezone: timezone,
      locale: locale,
      cpuCount: cpuCount,
      memoryLimitMiB: memoryLimitMiB,
      configurationsDir: configurationsDir,
      configurationsRepo: configurationsRepo,
      configurationsUpdateInterval: configurationsUpdateInterval,
      verbose: logging.verbose,
      suppressMigrationFromClaudec: suppressMigrationFromClaudec
    )
    let exitCode = try await AuthVMRunner.run(request)
    throw ExitCode(exitCode)
  }
}
