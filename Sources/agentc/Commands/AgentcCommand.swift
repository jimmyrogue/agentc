import ArgumentParser
import Dispatch

#if os(macOS)
  import Darwin
  import Foundation
  import SOCKSNetwork
#elseif canImport(Glibc)
  import Glibc
#elseif canImport(Musl)
  import Musl
#endif

@main
struct AgentcCommand: AsyncParsableCommand, LoggedCommand {
  @OptionGroup var logging: LoggingOptions

  @Flag(help: "Print bundled third-party license notices and exit.")
  var thirdPartyNotices = false

  static func main() {
    if Array(CommandLine.arguments.dropFirst()) == ["--third-party-notices"] {
      print(ThirdPartyNotices.text)
      return
    }

    #if os(macOS) && canImport(AppKit) && canImport(WebKit)
      // Run native AppKit/WKWebView windows on the raw main thread before dispatchMain(),
      // because calling NSApplication.run() inside a DispatchQueue.main block deadlocks
      // subsequent main-queue callbacks used by WebKit XPC.
      let rawArgs = Array(CommandLine.arguments.dropFirst())
      let isAppBundleLaunch =
        Bundle.main.bundleURL.pathExtension == "app"
        && (rawArgs.isEmpty || rawArgs.allSatisfy { $0.hasPrefix("-psn_") })
      if isAppBundleLaunch {
        do {
          let uiCommand = try UICommand.parse([])
          try AgentcLogging.bootstrap(options: uiCommand.logging)
          try uiCommand.runNativeWindowOnMainThread()
          return
        } catch {
          exit(withError: error)
        }
      }

      if let uiCommand = try? parseAsRoot() as? UICommand, uiCommand.usesNativeWindow {
        do {
          try AgentcLogging.bootstrap(options: uiCommand.logging)
          try uiCommand.runNativeWindowOnMainThread()
          return
        } catch {
          exit(withError: error)
        }
      }
    #endif

    Task {
      await runAsyncMain()
      #if canImport(Darwin)
        Darwin.exit(0)
      #elseif canImport(Glibc)
        Glibc.exit(0)
      #elseif canImport(Musl)
        Musl.exit(0)
      #endif
    }
    dispatchMain()
  }

  private static func runAsyncMain() async {
    #if os(macOS)
      if let status = await SOCKSNetworkHelper.runPrivateMode() {
        Darwin.exit(status)
      }
    #endif
    do {
      var command = try await asyncParseAsRoot()
      // ArgumentParser resolves shared option groups across the command tree,
      // so flags work before or after a subcommand without inspecting raw argv.
      if let logged = command as? any LoggedCommand {
        try AgentcLogging.bootstrap(options: logged.logging)
      }
      if var asyncCommand = command as? any AsyncParsableCommand {
        try await asyncCommand.run()
      } else {
        try command.run()
      }
    } catch {
      exit(withError: error)
    }
  }

  static let configuration = CommandConfiguration(
    commandName: "agentc",
    abstract: "Run AI coding agents in isolated containers",
    discussion: """
      agentc manages containerised agent sessions with persistent profiles \
      and per-project isolation. It supports multiple container runtimes \
      (Docker, Apple Containerization) and pluggable agent configurations.

      The simplest invocation is just `agentc run`. Use `agentc --help` for \
      full details on each subcommand.
      """,
    subcommands: [
      RunCommand.self,
      ACPCommand.self,
      ShellCommand.self,
      InitCommand.self,
      ImagesCommand.self,
      ProfilesCommand.self,
      ConfigsCommand.self,
      UICommand.self,
      VersionCommand.self,
      MigrateFromClaudecCommand.self,
    ],
    defaultSubcommand: RunCommand.self
  )
}
