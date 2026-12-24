import AgentIsolation
import Foundation
import HostBridge

/// A Mac program that a project's agent can call as an ordinary command.
struct MacTool: Equatable, Sendable {
  let name: String
  let hostPath: String

  /// Names the sandbox needs for itself keep their own program there.
  var containerPath: String {
    HostCommandResolver.isReservedInContainer(name)
      ? "/usr/local/bin/mac-\(name)" : "/usr/local/bin/\(name)"
  }

  /// Build settings an agent may reasonably change per call. The restricted account is the
  /// security boundary, so this list is about usefulness, not trust.
  static let forwardedEnvironment = [
    "CI", "DEVECO_SDK_HOME", "DEVELOPER_DIR", "NSUnbufferedIO", "SDKROOT", "TOOLCHAINS",
  ]

  /// Finds a program the restricted account can run, so never one in the user's home folder.
  static func resolve(_ name: String, home: URL = MigrationCheck.homeDir) throws -> MacTool {
    guard !name.isEmpty, !name.hasPrefix("-"), !name.hasPrefix("."),
      name.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "-_.+".contains($0)) })
    else { throw BridgeError("Not a program name: \(name)") }
    guard
      let path = HostCommandResolver.resolve(
        name, environment: ["PATH": "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"],
        home: "/var/empty")
    else {
      throw BridgeError(
        "\(name) was not found. Programs inside your home folder can't be used: "
          + "the restricted account has no access to it.")
    }
    let target = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
    guard !target.hasPrefix(home.resolvingSymlinksInPath().path + "/") else {
      throw BridgeError("\(name) is inside your home folder, where the restricted account has no access.")
    }
    return MacTool(name: name, hostPath: path)
  }
}

/// Which tools the user enabled for which project. Kept in the user's own folder, not in the
/// project, so that a project can't enable tools for itself.
struct MacToolsStore {
  var file = MigrationCheck.homeDir.appendingPathComponent(".agentc/mac-tools.json")

  private struct Contents: Codable { var projects: [String: [String]] = [:] }

  static func key(_ project: URL) -> String { project.resolvingSymlinksInPath().path }

  private func load() throws -> Contents {
    guard FileManager.default.fileExists(atPath: file.path) else { return Contents() }
    return try JSONDecoder().decode(Contents.self, from: Data(contentsOf: file))
  }

  func tools(for project: URL) throws -> [String] {
    try load().projects[Self.key(project)] ?? []
  }

  func set(_ tools: [String], for project: URL) throws {
    var contents = try load()
    contents.projects[Self.key(project)] = tools.isEmpty ? nil : Array(Set(tools)).sorted()
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    try FileManager.default.createDirectory(
      at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try encoder.encode(contents).write(to: file, options: .atomic)
  }
}

/// Runs programs as the restricted "devtools" account, set up by `devtools-account.sh`.
struct RestrictedAccount: Sendable {
  static let helper = "/Library/PrivilegedHelperTools/devtools-run"
  static let standard = RestrictedAccount(launcher: ["/usr/bin/sudo", "-n", helper])

  /// Takes a folder, a command and its arguments.
  let launcher: [String]

  static var isInstalled: Bool { FileManager.default.isExecutableFile(atPath: helper) }

  func commandLine(
    _ command: String, _ arguments: [String], environment: [String: String], cwd: String
  ) -> [String] {
    launcher + [cwd, "/usr/bin/env"]
      + environment.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }
      + [command] + arguments
  }

  /// The user can't signal another account's processes, so the account signals its own.
  func signal(_ number: Int32, launchedBy pid: pid_t) {
    let targets = Self.running(launchedBy: pid)
    guard !targets.isEmpty else { return }
    _ = Self.output(of: launcher + ["/", "/bin/kill", "-\(number)"] + targets.map(String.init))
  }

  /// Processes started by `pid`, directly or not, plus any left in its process group.
  private static func running(launchedBy pid: pid_t) -> [pid_t] {
    let table = output(of: ["/bin/ps", "-axo", "pid=,ppid=,pgid=,stat="])
    let rows = table.split(separator: "\n").compactMap { line -> (pid_t, pid_t, pid_t)? in
      let fields = line.split(separator: " ")
      guard fields.count >= 4, !fields[3].hasPrefix("Z"), let id = pid_t(fields[0]),
        let parent = pid_t(fields[1]), let group = pid_t(fields[2])
      else { return nil }
      return (id, parent, group)
    }
    var found = Set(rows.filter { $0.0 == pid || $0.2 == pid }.map(\.0))
    found.insert(pid)
    var grew = true
    while grew {
      let next = rows.filter { found.contains($0.1) && !found.contains($0.0) }.map(\.0)
      grew = !next.isEmpty
      found.formUnion(next)
    }
    return rows.map(\.0).filter { found.contains($0) }
  }

  private static func output(of commandLine: [String]) -> String {
    let process = Process()
    let pipe = Pipe()
    process.executableURL = URL(fileURLWithPath: commandLine[0])
    process.arguments = Array(commandLine.dropFirst())
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = pipe
    process.standardError = FileHandle.nullDevice
    guard (try? process.run()) != nil else { return "" }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return String(decoding: data, as: UTF8.self)
  }
}
