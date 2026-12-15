import ArgumentParser
import Dispatch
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
    abstract: "Open the native macOS UI (or start the local JSON API server with --no-open)",
    discussion: """
      On macOS, opens the native SwiftUI window by default. Pass --no-open to \
      start the localhost-only JSON API server without opening a window.
      """
  )

  @Option(name: .long, help: "Local port to bind when running the headless API server (default: 0).")
  var port: UInt16 = 0

  @Flag(name: .long, help: "Start the local JSON API server and print its URL without opening a window.")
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
      !noOpen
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
    let hasExplicitWorkspace: Bool
    if let workspace, !workspace.isEmpty {
      workspaceURL = URL(fileURLWithPath: workspace).standardizedFileURL
      hasExplicitWorkspace = true
    } else {
      let cwd = FileManager.default.currentDirectoryPath
      if cwd == "/" || cwd.isEmpty {
        let resolved = Self.resolveDefaultAppWorkspace()
        workspaceURL = resolved.url
        hasExplicitWorkspace = resolved.explicit
      } else {
        workspaceURL = URL(fileURLWithPath: cwd).standardizedFileURL
        hasExplicitWorkspace = true
      }
    }

    let config = UIServiceConfig(
      workspace: workspaceURL,
      hasExplicitWorkspace: hasExplicitWorkspace,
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

  private static func resolveDefaultAppWorkspace() -> (url: URL, explicit: Bool) {
    let stateFile = MigrationCheck.homeDir.appendingPathComponent(".agentc/ui-state.json")
    if let data = try? Data(contentsOf: stateFile),
      let persisted = try? JSONDecoder().decode(UIPersistedState.self, from: data)
    {
      let fm = FileManager.default
      for candidate in persisted.recentWorkspaces {
        var isDir: ObjCBool = false
        if fm.fileExists(atPath: candidate, isDirectory: &isDir), isDir.boolValue {
          return (URL(fileURLWithPath: candidate).standardizedFileURL, true)
        }
      }
    }
    return (MigrationCheck.homeDir, false)
  }

  mutating func run() async throws {
    let (server, _) = try startServer()
    defer { server.stop() }

    print(server.url)
    fflush(stdout)
    await waitForShutdownSignal()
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
