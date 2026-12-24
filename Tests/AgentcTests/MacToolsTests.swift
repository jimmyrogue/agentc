import AgentIsolation
import Foundation
import HostBridge
import Testing

@testable import agentc

#if canImport(Darwin)
  import Darwin
#elseif canImport(Glibc)
  import Glibc
#else
  import Musl
#endif

/// These use a stand-in for the installed helper that marks its commands with AS_ACCOUNT, so
/// they check that tools go through it. `devtools-account.sh check` tests the real account.
@Suite("Mac tools")
struct MacToolsTests {
  @Test func projectsCannotEnableToolsForEachOther() throws {
    let folder = try temporaryLogDirectory()
    defer { try? FileManager.default.removeItem(at: folder) }
    let store = MacToolsStore(file: folder.appendingPathComponent("home/mac-tools.json"))
    let one = folder.appendingPathComponent("one")
    let two = folder.appendingPathComponent("two")
    #expect(try store.tools(for: one).isEmpty)
    try store.set(["xcrun", "pod", "xcrun"], for: one)
    #expect(try store.tools(for: one) == ["pod", "xcrun"])
    #expect(try store.tools(for: two).isEmpty)
    try store.set([], for: one)
    #expect(try store.tools(for: one).isEmpty)
    // A damaged file must not look like "nothing enabled" and then be overwritten.
    try Data("{".utf8).write(to: store.file)
    #expect(throws: (any Error).self) { try store.set(["pod"], for: one) }
  }

  @Test func resolvesOnlyProgramsOutsideTheHomeFolder() throws {
    #expect(try MacTool.resolve("env").hostPath.hasSuffix("/bin/env"))
    #expect(try MacTool.resolve("env").containerPath == "/usr/local/bin/mac-env")
    #expect(MacTool(name: "xcodebuild", hostPath: "/x").containerPath == "/usr/local/bin/xcodebuild")
    for name in ["", "-n", "..", "a/b", "/bin/sh", "a b", "a;b", "no-such-program-here"] {
      #expect(throws: BridgeError.self) { try MacTool.resolve(name) }
    }
    #expect(throws: BridgeError.self) {
      try MacTool.resolve("env", home: URL(fileURLWithPath: "/usr"))
    }
  }

  @Test func findsItsOwnFileWithoutTheTypedName() throws {
    let url = try #require(ExecutableLocation.url)
    #expect(url.path.hasPrefix("/") && url == url.resolvingSymlinksInPath())
    #expect(FileManager.default.isExecutableFile(atPath: url.path))
  }

  @Test func runsThroughTheAccountWithACleanEnvironment() async throws {
    let output = try await blockingIO {
      try withBroker(tool: "/bin/sh") { broker, folder in
        try FileManager.default.createDirectory(
          at: folder.appendingPathComponent("sub dir"), withIntermediateDirectories: true)
        return try run(
          broker, folder,
          arguments: ["-c", "pwd; env; printf '[%s]' \"$@\"", "sh", "a b", "$(id)", "-n"],
          environment: ["SDKROOT": "two words"], cwd: "sub dir")
      }
    }
    #expect(output.contains("/sub dir\n"))
    #expect(output.contains("AS_ACCOUNT=1\n"))
    #expect(output.contains("SDKROOT=two words\n"))
    #expect(output.hasSuffix("[a b][$(id)][-n]"))
    #expect(!output.contains("\nHOME=") && !output.contains("\nUSER="))
  }

  @Test func hostExecCannotRunAToolAsTheUser() async throws {
    let output = try await blockingIO {
      try withBroker(tool: "/bin/sh", allowRequests: true) { broker, folder in
        try run(
          broker, folder, arguments: ["-c", "echo ${AS_ACCOUNT-user}"], requestedCommand: "tool")
      }
    }
    #expect(output == "1\n")
  }

  @Test func replacesAMappingThatWouldRunAsTheUser() async throws {
    let old = HostBinaryMapping(containerPath: "/usr/local/bin/tool", hostCommand: "/bin/echo")
    let output = try await blockingIO {
      try withBroker(tool: "/bin/sh", mappings: [old]) { broker, folder in
        #expect(broker.manifest.entries.filter { $0.path == old.containerPath }.count == 1)
        return try run(broker, folder, arguments: ["-c", "echo ${AS_ACCOUNT-user}"])
      }
    }
    #expect(output == "1\n")
  }

  @Test func stoppingAlsoStopsProcessesInOtherGroups() async throws {
    try await blockingIO {
      try withBroker(tool: "/bin/sh") { broker, folder in
        let peer = BridgeConnection(
          fd: try BridgePOSIX.socket(path: broker.attachment.socket, listening: false))
        // `set -m` puts the background job in a process group of its own.
        let launch = BridgeLaunch(
          token: broker.manifest.token, mapping: broker.manifest.entries[0].id,
          arguments: ["-c", "set -m; sleep 60 & echo $! >pid; wait"], environment: [:])
        try peer.enqueue(.init(.launch, JSONEncoder().encode(launch)))
        while !peer.output.isEmpty { try peer.flush() }
        let file = folder.appendingPathComponent("pid")
        var child: pid_t?
        for _ in 0..<100 where child == nil {
          usleep(50_000)
          child = (try? String(contentsOf: file, encoding: .utf8)).flatMap {
            pid_t($0.trimmingCharacters(in: .whitespacesAndNewlines))
          }
        }
        let pid = try #require(child)
        #expect(kill(pid, 0) == 0)
        try peer.enqueue(.init(.signal, Data("TERM".utf8)))
        while !peer.output.isEmpty { try peer.flush() }
        var gone = false
        for _ in 0..<100 where !gone {
          usleep(50_000)
          gone = kill(pid, 0) != 0
        }
        #expect(gone)
        if !gone { kill(pid, SIGKILL) }
      }
    }
  }
}

private func withBroker<Result>(
  tool: String, mappings: [HostBinaryMapping] = [], allowRequests: Bool = false,
  _ body: (HostBridgeBroker, URL) throws -> Result
) throws -> Result {
  let folder = try temporaryLogDirectory()
  defer { try? FileManager.default.removeItem(at: folder) }
  let broker = try HostBridgeBroker(
    mappings: mappings, macTools: [MacTool(name: "tool", hostPath: tool)],
    account: RestrictedAccount(launcher: [
      "/bin/sh", "-c", #"cd "$1" && shift && exec /usr/bin/env -i AS_ACCOUNT=1 PATH=/usr/bin:/bin "$@""#,
      "sh",
    ]),
    workspace: folder.path, allowRequests: allowRequests)
  defer { broker.stop() }
  return try body(broker, folder)
}

private func run(
  _ broker: HostBridgeBroker, _ folder: URL, arguments: [String],
  environment: [String: String] = [:], cwd: String? = nil, requestedCommand: String? = nil
) throws -> String {
  let file = folder.appendingPathComponent("out")
  let stdin = open("/dev/null", O_RDONLY)
  let stdout = open(file.path, O_WRONLY | O_CREAT | O_TRUNC, 0o600)
  defer {
    close(stdin)
    close(stdout)
  }
  let result = try GuestBridge.relay(
    socketPath: broker.attachment.socket,
    launch: .init(
      token: broker.manifest.token,
      mapping: requestedCommand == nil
        ? broker.manifest.entries[0].id : BridgeLaunch.requestMapping,
      arguments: arguments, environment: environment, relativeCwd: cwd,
      requestedCommand: requestedCommand),
    stdinFD: stdin, stdoutFD: stdout, stderrFD: stdout, forwardSignals: false)
  #expect(result.code == 0)
  return try String(contentsOf: file, encoding: .utf8)
}
