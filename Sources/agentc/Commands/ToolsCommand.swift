import AgentIsolation
import ArgumentParser
import Foundation
import HostBridge

#if canImport(Darwin)
  import Darwin
#elseif canImport(Glibc)
  import Glibc
#else
  import Musl
#endif

struct ToolsCommand: AsyncParsableCommand, LoggedCommand {
  @OptionGroup var logging: LoggingOptions
  static let configuration = CommandConfiguration(
    commandName: "tools",
    abstract: "Choose which Mac programs a project's agent can use",
    discussion: """
      Enabled programs appear in the sandbox as ordinary commands. They run on this Mac as \
      "devtools", a restricted account that can only use the projects you enable.

      Examples:
        agentc tools setup                        # once per Mac, asks for your password
        agentc tools enable xcodebuild xcrun pod  # for the project in this folder
        agentc tools                              # what is enabled here
        agentc tools disable pod                  # one program
        agentc tools disable                      # all of them, and the folder access
      """,
    subcommands: [List.self, Enable.self, Disable.self, Setup.self, Remove.self],
    defaultSubcommand: List.self
  )

  struct ProjectOption: ParsableArguments {
    @Option(name: .shortAndLong, help: "Project folder (default: the one you are in).")
    var workspace: String?

    func resolve() throws -> URL {
      var arguments: [String] = []
      if let workspace { arguments = ["--workspace", workspace] }
      let options = try SharedOptions.parse(arguments)
      return options.resolveWorkspace(located: try options.loadLocatedProjectSettings())
        .resolvingSymlinksInPath()
    }
  }

  struct List: ParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Show this project's Mac programs")
    @OptionGroup var project: ProjectOption

    func run() throws {
      let folder = try project.resolve()
      let names = try MacToolsStore().tools(for: folder)
      print(names.isEmpty ? "No Mac programs are enabled for \(folder.path)." : folder.path)
      for name in names {
        do {
          let tool = try MacTool.resolve(name)
          let command = URL(fileURLWithPath: tool.containerPath).lastPathComponent
          print("  \(command)\(command == name ? "" : " (\(name) on this Mac)")")
        } catch { print("  \(name) — \(error)") }
      }
    }
  }

  struct Enable: ParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Enable Mac programs for a project")
    @Argument(help: "Program names, such as xcodebuild.") var names: [String]
    @OptionGroup var project: ProjectOption

    func run() throws {
      guard RestrictedAccount.isInstalled else {
        throw ValidationError("Run \"agentc tools setup\" first.")
      }
      let folder = try project.resolve()
      let tools = try names.map { try MacTool.resolve($0) }
      let store = MacToolsStore()
      let current = try store.tools(for: folder)
      if current.isEmpty {
        print("Giving the restricted account access to \(folder.path)...")
        try AccountScript.run("allow", folder.path)
      }
      try store.set(current + names, for: folder)
      for tool in tools {
        print("Enabled \(URL(fileURLWithPath: tool.containerPath).lastPathComponent)")
      }
      print("New sessions in this project can use them.")
    }
  }

  struct Disable: ParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Disable some or all of them")
    @Argument(help: "Program names (default: all).") var names: [String] = []
    @OptionGroup var project: ProjectOption

    func run() throws {
      let folder = try project.resolve()
      let store = MacToolsStore()
      let current = try store.tools(for: folder)
      for name in names where !current.contains(name) {
        throw ValidationError("\(name) is not enabled for \(folder.path).")
      }
      let left = names.isEmpty ? [] : current.filter { !names.contains($0) }
      if left.isEmpty, !current.isEmpty { try AccountScript.run("revoke", folder.path) }
      try store.set(left, for: folder)
      print(left.isEmpty ? "No Mac programs are enabled here now." : "Still enabled: \(left.joined(separator: ", "))")
      print("Sessions that are already running keep what they started with.")
    }
  }

  struct Setup: ParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Create the restricted account")
    func run() throws { try AccountScript.replaceProcess("setup") }
  }

  struct Remove: ParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Delete the restricted account")
    func run() throws { try AccountScript.replaceProcess("remove") }
  }
}

private enum AccountScript {
  static func path() throws -> String {
    let name = "devtools-account.sh"
    guard var folder = ExecutableLocation.url?.deletingLastPathComponent() else {
      throw BridgeError("agentc can't find its own files.")
    }
    var candidates = [
      folder.deletingLastPathComponent().appendingPathComponent("Resources/\(name)")
    ]
    for _ in 0..<6 {  // a local `swift build`
      candidates.append(folder.appendingPathComponent("scripts/\(name)"))
      folder.deleteLastPathComponent()
    }
    guard let found = candidates.first(where: { FileManager.default.fileExists(atPath: $0.path) })
    else { throw BridgeError("\(name) is missing from this installation.") }
    return found.path
  }

  static func run(_ arguments: String...) throws {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/bin/bash")
    process.arguments = [try path()] + arguments
    process.standardInput = FileHandle.nullDevice
    try process.run()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else {
      throw BridgeError("Changing the restricted account's access failed. No settings were saved.")
    }
  }

  /// `sudo` has to ask for the password in this terminal, so the script takes over completely.
  static func replaceProcess(_ argument: String) throws {
    var argv: [UnsafeMutablePointer<CChar>?] = ["/bin/bash", try path(), argument].map { strdup($0) }
    argv.append(nil)
    execv("/bin/bash", argv)
    throw BridgePOSIX.error("exec")
  }
}
