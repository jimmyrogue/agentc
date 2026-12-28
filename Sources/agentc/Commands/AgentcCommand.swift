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
    let rawArgs = Array(CommandLine.arguments.dropFirst())
    if rawArgs.count == 2, rawArgs[0] == LocalTranslatorServer.bridgeFlag {
      let status = LocalTranslatorServer.runBridgeClient(socketPath: rawArgs[1])
      #if canImport(Darwin)
        Darwin.exit(status)
      #elseif canImport(Glibc)
        Glibc.exit(status)
      #elseif canImport(Musl)
        Musl.exit(status)
      #endif
    }

    if rawArgs.count == 3, rawArgs[0] == LocalOAuthBrokerServer.browserShimFlag {
      let status = LocalOAuthBrokerServer.runBrowserShimClient(
        socketPath: rawArgs[1],
        targetURL: rawArgs[2]
      )
      #if canImport(Darwin)
        Darwin.exit(status)
      #elseif canImport(Glibc)
        Glibc.exit(status)
      #elseif canImport(Musl)
        Musl.exit(status)
      #endif
    }

    #if os(macOS) && canImport(AppKit) && canImport(SwiftUI) && canImport(WebKit) && canImport(Network)
      if rawArgs.first == InAppOAuthWebView.standaloneFlag {
        let status = InAppOAuthWebView.runStandaloneOAuthCLI(arguments: Array(rawArgs.dropFirst()))
        Darwin.exit(status)
      }
    #endif

    if rawArgs == ["--third-party-notices"] {
      print(ThirdPartyNotices.text)
      return
    }

    #if os(macOS) && canImport(AppKit) && canImport(SwiftUI)
      // Run the native AppKit/SwiftUI app on the raw main thread before dispatchMain().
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

      #if arch(arm64) && canImport(Virtualization)
        if let vmStartCommand = try? parseAsRoot() as? MacOSVMCommand.Start {
          do {
            try AgentcLogging.bootstrap(options: vmStartCommand.logging)
            try vmStartCommand.runOnMainThread()
            return
          } catch {
            exit(withError: error)
          }
        }
      #endif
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
      AuthCommand.self,
      DesktopCommand.self,
      VerifyIsolationCommand.self,
      MacOSVMCommand.self,
      ACPCommand.self,
      ShellCommand.self,
      InitCommand.self,
      ImagesCommand.self,
      ProfilesCommand.self,
      ConfigsCommand.self,
      ToolsCommand.self,
      UICommand.self,
      UpdateCommand.self,
      VersionCommand.self,
      MigrateFromClaudecCommand.self,
    ],
    defaultSubcommand: RunCommand.self
  )
}
