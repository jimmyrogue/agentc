import ArgumentParser
import Dispatch
import Subprocess
import Synchronization

#if canImport(Darwin)
  import Darwin
#elseif canImport(Glibc)
  import Glibc
#elseif canImport(Musl)
  import Musl
#endif

#if canImport(FoundationEssentials)
  import FoundationEssentials
#else
  import Foundation
#endif

struct UICommand: AsyncParsableCommand, LoggedCommand {
  @OptionGroup var logging: LoggingOptions

  static let configuration = CommandConfiguration(
    commandName: "ui",
    abstract: "Open the lightweight local web UI",
    discussion: """
      Starts a localhost-only HTTP server with an embedded web interface for \
      inspecting agentc state and editing project settings.

      On macOS, opens a native window by default. Pass --browser to open in \
      your default web browser, or --no-open to only print the local URL.
      """
  )

  @Option(name: .long, help: "Local port to bind (default: 0 for an ephemeral port).")
  var port: UInt16 = 0

  @Flag(name: .long, help: "Open the UI in the default web browser instead of a native window.")
  var browser: Bool = false

  @Flag(name: .long, help: "Print the local URL without opening a window or browser.")
  var noOpen: Bool = false

  @Option(name: .shortAndLong, help: "Workspace directory for project settings.")
  var workspace: String?

  @Option(
    name: .customLong("profiles-dir"),
    help: "Profiles storage directory (default: ~/.agentc/profiles)."
  )
  var profilesDir: String?

  @Option(
    name: .long,
    help: "Path to the local configurations directory (default: ~/.agentc/configurations)."
  )
  var configurationsDir: String?

  @Option(name: .shortAndLong, help: "Container runtime.")
  var runtime: RuntimeChoice?

  @Option(name: .long, help: "Docker Engine API endpoint (socket path or tcp://host:port).")
  var dockerEndpoint: String?

  @Option(
    name: .customLong("storage-path"),
    help: "Container runtime storage path (primarily useful for testing)."
  )
  var storagePath: String?

  #if os(macOS) && canImport(AppKit) && canImport(SwiftUI)
    var usesNativeWindow: Bool {
      !noOpen && !browser
    }

    func runNativeWindowOnMainThread() throws {
      let service = makeService(
        isNativeWindow: true,
        pickWorkspaceFolder: { await UIWindow.pickFolder() },
        pickProxyFile: { await UIWindow.pickYAMLFile() }
      )
      MainActor.assumeIsolated {
        UIWindow.runNative(service: service)
      }
    }
  #endif

  private func makeService(
    isNativeWindow: Bool = false,
    pickWorkspaceFolder: (@Sendable () async -> URL?)? = nil,
    pickProxyFile: (@Sendable () async -> URL?)? = nil
  ) -> UIService {
    let workspaceURL: URL
    if let workspace, !workspace.isEmpty {
      workspaceURL = URL(fileURLWithPath: workspace).standardizedFileURL
    } else {
      let cwd = FileManager.default.currentDirectoryPath
      if cwd == "/" || cwd.isEmpty {
        workspaceURL = Self.resolveDefaultAppWorkspace()
      } else {
        workspaceURL = URL(fileURLWithPath: cwd).standardizedFileURL
      }
    }

    let config = UIServiceConfig(
      workspace: workspaceURL,
      profilesDir: ProfilesCommand.resolveStorageDirectory(explicit: profilesDir),
      configurationsDir: ConfigurationsManager.resolveDirectory(explicit: configurationsDir),
      runtime: runtime,
      dockerEndpoint: dockerEndpoint,
      storagePath: storagePath,
      isNativeWindow: isNativeWindow,
      pickWorkspaceFolder: pickWorkspaceFolder,
      pickProxyFile: pickProxyFile
    )
    return UIService(config: config)
  }

  private func startServer(
    isNativeWindow: Bool = false,
    pickWorkspaceFolder: (@Sendable () async -> URL?)? = nil,
    pickProxyFile: (@Sendable () async -> URL?)? = nil
  ) throws -> (server: UIServer, service: UIService) {
    let service = makeService(
      isNativeWindow: isNativeWindow,
      pickWorkspaceFolder: pickWorkspaceFolder,
      pickProxyFile: pickProxyFile
    )
    let server = try UIServer.start(port: port, service: service)
    return (server, service)
  }

  private static func resolveDefaultAppWorkspace() -> URL {
    let stateFile = MigrationCheck.homeDir.appendingPathComponent(".agentc/ui-state.json")
    if let data = try? Data(contentsOf: stateFile),
      let persisted = try? JSONDecoder().decode(UIPersistedState.self, from: data)
    {
      let fm = FileManager.default
      for candidate in persisted.recentWorkspaces {
        var isDir: ObjCBool = false
        if fm.fileExists(atPath: candidate, isDirectory: &isDir), isDir.boolValue {
          return URL(fileURLWithPath: candidate).standardizedFileURL
        }
      }
    }
    return MigrationCheck.homeDir
  }

  mutating func run() async throws {
    let (server, _) = try startServer()
    defer { server.stop() }

    if noOpen {
      print(server.url)
      fflush(stdout)
      await waitForShutdownSignal()
      return
    }

    print(server.url)
    fflush(stdout)
    await openInBrowser(server.url)
    await waitForShutdownSignal()
  }

  private func openInBrowser(_ url: String) async {
    #if os(macOS)
      _ = try? await Subprocess.run(
        .path("/usr/bin/open"),
        arguments: [url],
        output: .discarded,
        error: .discarded
      )
    #else
      _ = try? await Subprocess.run(
        .path("/usr/bin/env"),
        arguments: ["xdg-open", url],
        output: .discarded,
        error: .discarded
      )
    #endif
  }

  private func waitForShutdownSignal() async {
    await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
      let queue = DispatchQueue(label: "agentc.ui.signal")
      signal(SIGINT, SIG_IGN)
      signal(SIGTERM, SIG_IGN)

      let sigInt = DispatchSource.makeSignalSource(signal: SIGINT, queue: queue)
      let sigTerm = DispatchSource.makeSignalSource(signal: SIGTERM, queue: queue)
      let resumed = Mutex(false)

      let handler: @Sendable () -> Void = {
        let shouldResume = resumed.withLock { state -> Bool in
          if state { return false }
          state = true
          return true
        }
        guard shouldResume else { return }
        sigInt.cancel()
        sigTerm.cancel()
        continuation.resume()
      }

      sigInt.setEventHandler(handler: handler)
      sigTerm.setEventHandler(handler: handler)
      sigInt.resume()
      sigTerm.resume()
    }
  }
}
