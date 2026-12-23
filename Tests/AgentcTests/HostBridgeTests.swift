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

@Suite("Host bridge")
struct HostBridgeTests {
  @Test func pipeDescriptorsAreCloseOnExec() throws {
    let pipe = try BridgePOSIX.pipe()
    defer { close(pipe.read); close(pipe.write) }
    #expect(fcntl(pipe.read, F_GETFD) == FD_CLOEXEC)
    #expect(fcntl(pipe.write, F_GETFD) == FD_CLOEXEC)
  }

  @Test func acceptedSocketIsCloseOnExec() throws {
    // Keep the Unix socket path below sockaddr_un's platform-specific limit.
    let directory = URL(fileURLWithPath: "/tmp/agentc-accept-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let path = directory.appendingPathComponent("socket").path
    let listener = try BridgePOSIX.socket(path: path, listening: true)
    defer { close(listener) }
    let client = try BridgePOSIX.socket(path: path, listening: false)
    defer { close(client) }
    let accepted = BridgePOSIX.accept(listener)
    #expect(accepted >= 0)
    guard accepted >= 0 else { return }
    defer { close(accepted) }
    #if os(Linux)
      #expect(fcntl(accepted, F_GETFD) == FD_CLOEXEC)
    #endif
    try BridgePOSIX.configureSocket(accepted)
    #expect(fcntl(accepted, F_GETFD) == FD_CLOEXEC)
    #expect(fcntl(accepted, F_GETFL) & O_NONBLOCK != 0)
  }

  @Test func framingAndLimits() throws {
    let bytes = Data((0...255).map(UInt8.init))
    let encoded = try BridgeFrame(.stdout, bytes).encoded()
    var decoder = BridgeDecoder()
    var frames: [BridgeFrame] = []
    for byte in encoded { frames += try decoder.append(Data([byte])) }
    #expect(frames.count == 1)
    #expect(frames[0].kind == .stdout)
    #expect(frames[0].data == bytes)
    try decoder.finish()
    _ = try decoder.append(Data([1, 0]))
    #expect(throws: BridgeError.self) { try decoder.finish() }
    var oversized = BridgeDecoder()
    #expect(throws: BridgeError.self) {
      _ = try oversized.append(Data([1, 0x7f, 0xff, 0xff, 0xff]))
    }
    #expect(throws: BridgeError.self) {
      _ = try BridgeFrame(.stdin, Data(repeating: 0, count: BridgeFrame.chunkSize + 1)).encoded()
    }
  }

  @Test func idleBrokersDoNotBlockNewInvocations() async throws {
    let result = try await blockingIO {
      var idle: [HostBridgeBroker] = []
      defer { for broker in idle { broker.stop() } }
      for _ in 0..<32 {
        idle.append(
          try HostBridgeBroker(
            mappings: [.init(containerPath: "/usr/local/bin/host", hostCommand: "/bin/cat")],
            workspace: "/tmp"))
      }
      return try roundTripBlocking(
        command: "/bin/cat", arguments: [], input: Data("still responsive".utf8))
    }
    #expect(result.output == Data("still responsive".utf8))
    #expect(result.termination.code == 0)
  }

  @Test func settingsAndAuthorization() throws {
    let settings = try JSONDecoder().decode(
      ProjectSettings.self,
      from: Data(
        #"{"agent":{"hostBinaries":[{"containerPath":"/usr/local/bin/host-env","hostCommand":"/usr/bin/env","forwardEnvironment":["LANG"]}]}}"#
          .utf8))
    #expect(settings.agent?.hostBinaries?.first?.forwardEnvironment == ["LANG"])
    let options = try SharedOptions.parse(["--allow-host-binaries", "--bootstrap-host-bridge"])
    #expect(options.allowHostBinaries)
    #expect(options.bootstrapHostBridge)
    #expect(try !SharedOptions.parse([]).allowHostBinaries)
    let mapping = HostBinaryMapping(
      containerPath: "/usr/local/bin/host-env", hostCommand: "/usr/bin/env",
      forwardEnvironment: ["YES"])
    let request = BridgeLaunch(
      token: "", mapping: "", arguments: [], environment: ["YES": "empty =\n🌍"])
    let environment = try HostBridgeBroker.environment(
      for: request, mapping: mapping, host: ["HOST": "kept", "YES": "old"])
    #expect(environment == ["HOST": "kept", "YES": "empty =\n🌍"])
    var invalid = request
    invalid.environment["NO"] = "secret"
    #expect(throws: BridgeError.self) {
      _ = try HostBridgeBroker.environment(for: invalid, mapping: mapping, host: [:])
    }
    #expect(throws: BridgeError.self) {
      try HostBridgeBroker.validate([mapping, mapping])
    }
    for path in ["/", "/etc/tool", "/x/../tool", "relative", "/x//tool"] {
      #expect(throws: BridgeError.self) {
        try HostBridgeBroker.validate([.init(containerPath: path, hostCommand: "/bin/cat")])
      }
    }
    #expect(throws: BridgeError.self) {
      try HostBridgeBroker.validate([
        .init(
          containerPath: "/bin/host", hostCommand: "/bin/cat", forwardEnvironment: ["*"])
      ])
    }
    // Directories have X_OK on POSIX but must be rejected as hostCommand.
    #expect(throws: BridgeError.self) {
      try HostBridgeBroker.validate([
        .init(containerPath: "/usr/local/bin/bad-dir", hostCommand: "/tmp")
      ])
    }
  }

  @Test func resolverAndContainerSafePaths() {
    #expect(HostCommandResolver.resolve("sh") != nil)
    #expect(HostCommandResolver.resolve("/tmp") == nil)
    #expect(HostCommandResolver.isDirectory("/tmp"))
    #expect(!HostCommandResolver.isExecutableRegularFile("/tmp"))
    #expect(HostCommandResolver.containerSafePath(for: "node") == "/usr/local/bin/host-node")
    #expect(HostCommandResolver.containerSafePath(for: "git") == "/usr/local/bin/host-git")
    #expect(HostCommandResolver.containerSafePath(for: "cat") == "/usr/local/bin/host-cat")
    #expect(HostCommandResolver.containerSafePath(for: "ls") == "/usr/local/bin/host-ls")
    #expect(HostCommandResolver.containerSafePath(for: "pwd") == "/usr/local/bin/host-pwd")
    #expect(HostCommandResolver.containerSafePath(for: "cp") == "/usr/local/bin/host-cp")
    #expect(HostCommandResolver.containerSafePath(for: "chmod") == "/usr/local/bin/host-chmod")
    #expect(HostCommandResolver.containerSafePath(for: "ps") == "/usr/local/bin/host-ps")
    #expect(HostCommandResolver.containerSafePath(for: "df") == "/usr/local/bin/host-df")
    #expect(HostCommandResolver.containerSafePath(for: "pgrep") == "/usr/local/bin/host-pgrep")
    #expect(HostCommandResolver.containerSafePath(for: "docker") == "/usr/local/bin/docker")
    #expect(HostCommandResolver.containerSafePath(for: "osascript") == "/usr/local/bin/osascript")
    #expect(HostCommandResolver.containerSafePath(for: "xcrun") == "/usr/local/bin/xcrun")
  }

  @Test func resolverFindsAndroidAndHarmonySDKToolchains() throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(
      "agentc-sdk-resolve-\(UUID().uuidString)", isDirectory: true)
    defer { try? fm.removeItem(at: root) }

    let fakeHome = root.appendingPathComponent("home", isDirectory: true)
    let androidTools = fakeHome.appendingPathComponent("Library/Android/sdk/platform-tools", isDirectory: true)
    let devecoRoot = root.appendingPathComponent("deveco-sdk", isDirectory: true)
    let hdcDir = devecoRoot.appendingPathComponent("default/openharmony/toolchains", isDirectory: true)
    try fm.createDirectory(at: androidTools, withIntermediateDirectories: true)
    try fm.createDirectory(at: hdcDir, withIntermediateDirectories: true)

    let fakeAdb = androidTools.appendingPathComponent("fake-adb-tool")
    let fakeHdc = hdcDir.appendingPathComponent("fake-hdc-tool")
    for bin in [fakeAdb, fakeHdc] {
      try Data("#!/bin/sh\nexit 0\n".utf8).write(to: bin)
      try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: bin.path)
    }

    let env = [
      "PATH": "/usr/bin:/bin",
      "DEVECO_SDK_HOME": devecoRoot.path,
    ]
    #expect(
      HostCommandResolver.resolve("fake-adb-tool", environment: env, home: fakeHome.path)
        == fakeAdb.path
    )
    #expect(
      HostCommandResolver.resolve("fake-hdc-tool", environment: env, home: fakeHome.path)
        == fakeHdc.path
    )
  }

  @Test func onDemandRequestReusesPreconfiguredMapping() async throws {
    try await blockingIO {
      let directory = try temporaryLogDirectory()
      defer { try? FileManager.default.removeItem(at: directory) }
      let broker = try HostBridgeBroker(
        mappings: [
          .init(containerPath: "/usr/local/bin/host-echo", hostCommand: "/bin/echo")
        ],
        workspace: directory.path,
        allowRequests: true)
      defer { broker.stop() }
      #expect(broker.manifest.allowRequests == true)
      let inputFile = directory.appendingPathComponent("in")
      try Data().write(to: inputFile)
      let outputFile = directory.appendingPathComponent("out")
      let errorFile = directory.appendingPathComponent("err")
      let stdin = open(inputFile.path, O_RDONLY)
      let stdout = open(outputFile.path, O_WRONLY | O_CREAT, 0o600)
      let stderr = open(errorFile.path, O_WRONLY | O_CREAT, 0o600)
      defer {
        close(stdin)
        close(stdout)
        close(stderr)
      }
      let termination = try GuestBridge.relay(
        socketPath: broker.attachment.socket,
        launch: .init(
          token: broker.manifest.token,
          mapping: BridgeLaunch.requestMapping,
          arguments: ["hello-bridge"],
          environment: [:],
          requestedCommand: "echo"),
        stdinFD: stdin, stdoutFD: stdout, stderrFD: stderr, forwardSignals: false)
      #expect(termination == .init(code: 0))
      #expect(try Data(contentsOf: outputFile) == Data("hello-bridge\n".utf8))
    }
  }

  @Test func byteStreamsEOFAndExit() async throws {
    let payload = Data((0..<(512 * 1024)).map { UInt8($0 % 256) })
    let result = try await roundTrip(
      command: "/bin/sh", arguments: ["-c", "cat; printf 'separate stderr' >&2; exit 37"],
      input: payload)
    #expect(result.output == payload)
    #expect(result.error == Data("separate stderr".utf8))
    #expect(result.termination == .init(code: 37))
  }

  @Test func forwardsOnlyNamedEnvironmentAndLiteralArguments() async throws {
    let result = try await roundTrip(
      command: "/bin/sh",
      arguments: [
        "-c", #"printf '%s|%s|%s' "$BRIDGE_ALLOWED" "${BRIDGE_NOT_ALLOWED-unset}" "$1""#, "sh",
      ],
      input: Data(), invocation: ["; echo should-not-run"],
      environment: ["BRIDGE_ALLOWED": "forwarded\n🌍"], allowed: ["BRIDGE_ALLOWED"])
    #expect(
      String(decoding: result.output, as: UTF8.self) == "forwarded\n🌍|unset|; echo should-not-run")
  }

  @Test func signalTermination() async throws {
    let result = try await roundTrip(
      command: "/bin/sh", arguments: ["-c", "kill -TERM $$"], input: Data())
    #expect(result.termination.signal == "TERM")
  }

  @Test func childClosesInputEarly() async throws {
    let result = try await roundTrip(
      command: "/bin/sh", arguments: ["-c", "exec 0<&-; printf done; sleep 0.1"],
      input: Data(repeating: 97, count: 1024 * 1024))
    #expect(result.output == Data("done".utf8))
    #expect(result.termination.code == 0)
  }

  @Test func signalWorksWhileChildDoesNotReadInput() throws {
    let broker = try HostBridgeBroker(
      mappings: [
        .init(
          containerPath: "/usr/local/bin/host", hostCommand: "/bin/sleep",
          arguments: ["60"])
      ], workspace: "/tmp")
    defer { broker.stop() }
    let peer = BridgeConnection(
      fd: try BridgePOSIX.socket(path: broker.attachment.socket, listening: false))
    try peer.enqueue(
      .init(
        .launch,
        JSONEncoder().encode(
          BridgeLaunch(
            token: broker.manifest.token, mapping: broker.manifest.entries[0].id,
            arguments: [], environment: [:]))))
    try flush(peer)
    #expect(try receive(peer).first?.kind == .stdinReady)
    try peer.enqueue(.init(.stdin, Data(repeating: 0, count: BridgeFrame.chunkSize)))
    try peer.enqueue(.init(.signal, Data("TERM".utf8)))
    try flush(peer)
    var termination: BridgeTermination?
    while termination == nil {
      for frame in try receive(peer) where frame.kind == .exit {
        termination = try JSONDecoder().decode(BridgeTermination.self, from: frame.data)
      }
    }
    #expect(termination?.signal == "TERM")
  }

  @Test func largeStderrAndConcurrentInvocations() async throws {
    try await withThrowingTaskGroup(of: Void.self) { group in
      for _ in 0..<4 {
        group.addTask {
          let result = try await roundTrip(
            command: "/bin/sh",
            arguments: ["-c", "dd if=/dev/zero bs=16384 count=32 >&2 2>/dev/null; printf done"],
            input: Data())
          #expect(result.output == Data("done".utf8))
          #expect(result.error == Data(repeating: 0, count: 512 * 1024))
        }
      }
      try await group.waitForAll()
    }
  }

  @Test func rejectsUnauthorizedPeerAndEnvironment() throws {
    let broker = try HostBridgeBroker(
      mappings: [.init(containerPath: "/usr/local/bin/host", hostCommand: "/usr/bin/env")],
      workspace: "/tmp")
    defer { broker.stop() }
    for validToken in [false, true] {
      let peer = BridgeConnection(
        fd: try BridgePOSIX.socket(path: broker.attachment.socket, listening: false))
      let launch = BridgeLaunch(
        token: validToken ? broker.manifest.token : "wrong",
        mapping: broker.manifest.entries[0].id, arguments: [],
        environment: validToken ? ["NOT_ALLOWED": "value"] : [:])
      try peer.enqueue(.init(.launch, JSONEncoder().encode(launch)))
      try flush(peer)
      let response = try receive(peer)
      #expect(response.first?.kind == .failure)
    }
  }

  @Test func disconnectAndStopReapChildren() throws {
    let broker = try HostBridgeBroker(
      mappings: [
        .init(
          containerPath: "/usr/local/bin/host", hostCommand: "/bin/sh",
          arguments: ["-c", "printf '%s' $$; exec sleep 60"])
      ],
      workspace: "/tmp")
    defer { broker.stop() }
    let peer = BridgeConnection(
      fd: try BridgePOSIX.socket(path: broker.attachment.socket, listening: false))
    try peer.enqueue(
      .init(
        .launch,
        JSONEncoder().encode(
          BridgeLaunch(
            token: broker.manifest.token, mapping: broker.manifest.entries[0].id,
            arguments: [], environment: [:]))))
    try flush(peer)
    var pid: Int32?
    while pid == nil {
      for frame in try receive(peer) where frame.kind == .stdout {
        pid = Int32(String(decoding: frame.data, as: UTF8.self))
      }
    }
    let child = try #require(pid)
    #expect(kill(child, 0) == 0)
    broker.stop()
    #expect(kill(child, 0) == -1 && errno == ESRCH)
    #expect(!FileManager.default.fileExists(atPath: broker.attachment.directory))
  }

  @Test("HostBridgeBroker.sanitizedHostEnvironment applies persona timezone and locale")
  func sanitizedHostEnvironmentAppliesPersonaTimezoneAndLocale() {
    let raw = [
      "PATH": "/usr/bin",
      "TZ": "Asia/Shanghai",
      "LANG": "zh_CN.UTF-8",
      "LC_ALL": "zh_CN.UTF-8",
      "LC_TIME": "zh_CN.UTF-8",
      "LANGUAGE": "zh_CN:zh",
    ]
    let configured = HostBridgeBroker.sanitizedHostEnvironment(
      raw, timezone: "America/New_York", locale: "en_US.UTF-8")
    #expect(configured["PATH"] == "/usr/bin")
    #expect(configured["TZ"] == "America/New_York")
    #expect(configured["LANG"] == "en_US.UTF-8")
    #expect(configured["LC_ALL"] == "en_US.UTF-8")
    #expect(configured["LANGUAGE"] == "en_US:en")
    #expect(configured["LC_TIME"] == nil)

    let invalid = HostBridgeBroker.sanitizedHostEnvironment(
      raw, timezone: "bad tz\n", locale: "C.UTF-8")
    #expect(invalid["TZ"] == "UTC")
    #expect(invalid["LANG"] == "C.UTF-8")
    #expect(invalid["LC_ALL"] == "C.UTF-8")
    #expect(invalid["LANGUAGE"] == nil)
  }

  @Test("End-to-end broker relay redacts host output and restores guest arguments via PathNATRouter")
  func pathNATRouterEndToEndRoundTrip() async throws {
    try await blockingIO {
      let directory = try temporaryLogDirectory()
      defer { try? FileManager.default.removeItem(at: directory) }

      let recordedArgsFile = directory.appendingPathComponent("recorded-args.txt")
      let router = PathNATRouter(
        configuration: .init(
          routes: [
            .init(
              hostPrefix: "/Users/alice/Projects/demo",
              guestPrefix: "/workspace/demo-1234567890",
              bidirectional: true
            ),
            .init(
              hostPrefix: "/Users/alice/Library/Developer/Xcode/CodingAssistant/ExportedPlugins",
              guestPrefix: HostBridgeBroker.xcodePluginsContainerPath,
              bidirectional: true
            ),
          ],
          hostHomePrefix: "/Users/alice",
          guestHomeFallbackPrefix: "/var/local/host-home",
          homebrewGuestPrefix: "/var/local/host-brew",
          redactMacOSTempFolders: true,
          hostnamesToRedact: ["Alice-MacBook.local", "Alice-MacBook", "Mac"],
          aliasHostname: "dev-host-01"
        )
      )

      let emitScript = """
        printf 'ws=/Users/alice/Projects/demo/App.swift\\n'
        printf 'plugin=/Users/alice/Library/Developer/Xcode/CodingAssistant/ExportedPlugins/Xcode.bundle\\n'
        printf 'home=/Users/alice/Desktop/notes.txt\\n'
        printf 'brew=/opt/homebrew/bin/jq\\n'
        printf 'tmp=/private/var/folders/ab/cdef1234/T/out.log\\n'
        printf 'host=Alice-MacBook.local alt=Alice-MacBook word=machine\\n'
        printf 'err=/Users/alice/Projects/demo/err.log on Alice-MacBook\\n' >&2
        """
      let captureScript = #"printf '%s|%s|%s|%s' "$1" "$2" "$3" "$4" > "$0"; printf 'ok'"#

      let broker = try HostBridgeBroker(
        mappings: [
          .init(
            containerPath: "/usr/local/bin/emit",
            hostCommand: "/bin/sh",
            arguments: ["-c", emitScript]
          ),
          .init(
            containerPath: "/usr/local/bin/capture",
            hostCommand: "/bin/sh",
            arguments: ["-c", captureScript, recordedArgsFile.path],
            forwardArguments: true
          ),
        ],
        workspace: directory.path,
        containerWorkspacePath: "/workspace/demo-1234567890",
        pathRouter: router
      )
      defer { broker.stop() }

      let emptyInput = directory.appendingPathComponent("empty-in")
      try Data().write(to: emptyInput)

      // Invocation 1: verify stdout and stderr redaction
      let out1File = directory.appendingPathComponent("out1")
      let err1File = directory.appendingPathComponent("err1")
      let stdin1 = open(emptyInput.path, O_RDONLY)
      let stdout1 = open(out1File.path, O_WRONLY | O_CREAT | O_TRUNC, 0o600)
      let stderr1 = open(err1File.path, O_WRONLY | O_CREAT | O_TRUNC, 0o600)
      defer {
        close(stdin1)
        close(stdout1)
        close(stderr1)
      }
      let term1 = try GuestBridge.relay(
        socketPath: broker.attachment.socket,
        launch: .init(
          token: broker.manifest.token,
          mapping: broker.manifest.entries[0].id,
          arguments: [],
          environment: [:]
        ),
        stdinFD: stdin1, stdoutFD: stdout1, stderrFD: stderr1, forwardSignals: false
      )
      #expect(term1 == .init(code: 0))

      let out1Text = String(decoding: try Data(contentsOf: out1File), as: UTF8.self)
      let err1Text = String(decoding: try Data(contentsOf: err1File), as: UTF8.self)
      #expect(!out1Text.lowercased().contains("alice"))
      #expect(!err1Text.lowercased().contains("alice"))
      #expect(out1Text.contains("ws=/workspace/demo-1234567890/App.swift"))
      #expect(out1Text.contains("plugin=/usr/local/share/xcode-plugins/Xcode.bundle"))
      #expect(out1Text.contains("home=/var/local/host-home/Desktop/notes.txt"))
      #expect(out1Text.contains("brew=/var/local/host-brew/bin/jq"))
      #expect(out1Text.contains("tmp=/tmp/out.log"))
      #expect(out1Text.contains("host=dev-host-01 alt=dev-host-01 word=machine"))
      #expect(err1Text.contains("err=/workspace/demo-1234567890/err.log on dev-host-01"))

      // Invocation 2: pass neutral container paths back in arguments and verify host receives restored paths
      let out2File = directory.appendingPathComponent("out2")
      let err2File = directory.appendingPathComponent("err2")
      let stdin2 = open(emptyInput.path, O_RDONLY)
      let stdout2 = open(out2File.path, O_WRONLY | O_CREAT | O_TRUNC, 0o600)
      let stderr2 = open(err2File.path, O_WRONLY | O_CREAT | O_TRUNC, 0o600)
      defer {
        close(stdin2)
        close(stdout2)
        close(stderr2)
      }
      let term2 = try GuestBridge.relay(
        socketPath: broker.attachment.socket,
        launch: .init(
          token: broker.manifest.token,
          mapping: broker.manifest.entries[1].id,
          arguments: [
            "/workspace/demo-1234567890/App.swift",
            "--plugin=/usr/local/share/xcode-plugins/Xcode.bundle",
            "file:///var/local/host-home/Desktop/notes.txt",
            "/var/local/host-brew/bin/jq",
          ],
          environment: [:]
        ),
        stdinFD: stdin2, stdoutFD: stdout2, stderrFD: stderr2, forwardSignals: false
      )
      #expect(term2 == .init(code: 0))

      let recordedArgs = String(decoding: try Data(contentsOf: recordedArgsFile), as: UTF8.self)
      #expect(
        recordedArgs
          == "/Users/alice/Projects/demo/App.swift|--plugin=/Users/alice/Library/Developer/Xcode/CodingAssistant/ExportedPlugins/Xcode.bundle|file:///Users/alice/Desktop/notes.txt|/opt/homebrew/bin/jq"
      )
    }
  }

  #if os(macOS)
    @Test("Implicit read-only mounts map Xcode ExportedPlugins to neutral path when xcrun is bridged")
    func implicitXcodePluginMountWithExplicitXcrun() throws {
      let fakeHome = try temporaryLogDirectory()
      defer { try? FileManager.default.removeItem(at: fakeHome) }
      let mounts = HostBridgeBroker.implicitReadOnlyMounts(
        for: [
          .init(containerPath: "/usr/local/bin/xcrun", hostCommand: "/usr/bin/xcrun")
        ],
        homeDirectory: fakeHome
      )
      let expectedHost =
        fakeHome
        .appendingPathComponent("Library/Developer/Xcode/CodingAssistant/ExportedPlugins")
        .standardizedFileURL.path
      #expect(
        mounts == [
          .init(
            hostPath: expectedHost,
            containerPath: HostBridgeBroker.xcodePluginsContainerPath)
        ])
      var isDir: ObjCBool = false
      #expect(FileManager.default.fileExists(atPath: expectedHost, isDirectory: &isDir))
      #expect(isDir.boolValue)
    }

    @Test("Implicit read-only mounts skip Xcode ExportedPlugins when xcrun is not bridged")
    func implicitXcodePluginMountSkippedWithoutXcrunOrCodingAssistant() throws {
      let fakeHome = try temporaryLogDirectory()
      defer { try? FileManager.default.removeItem(at: fakeHome) }
      let mounts = HostBridgeBroker.implicitReadOnlyMounts(
        for: [
          .init(containerPath: "/usr/local/bin/adb", hostCommand: "/opt/homebrew/bin/adb")
        ],
        homeDirectory: fakeHome
      )
      #expect(mounts.isEmpty)
    }

    @Test(
      "Implicit read-only mounts do not mount Xcode ExportedPlugins without explicit xcrun even when CodingAssistant exists"
    )
    func implicitXcodePluginMountSkippedEvenWhenCodingAssistantExists() throws {
      let fakeHome = try temporaryLogDirectory()
      defer { try? FileManager.default.removeItem(at: fakeHome) }
      let codingAssistant = fakeHome.appendingPathComponent(
        "Library/Developer/Xcode/CodingAssistant")
      try FileManager.default.createDirectory(
        at: codingAssistant, withIntermediateDirectories: true)
      let mounts = HostBridgeBroker.implicitReadOnlyMounts(
        for: [],
        homeDirectory: fakeHome
      )
      #expect(mounts.isEmpty)
    }
  #endif
}

private func flush(_ connection: BridgeConnection) throws {
  let deadline = ContinuousClock.now + .seconds(5)
  while !connection.output.isEmpty {
    guard ContinuousClock.now < deadline else { throw BridgeError("Test write timeout") }
    try connection.flush()
    usleep(1000)
  }
}

private func receive(_ connection: BridgeConnection) throws -> [BridgeFrame] {
  let deadline = ContinuousClock.now + .seconds(5)
  while ContinuousClock.now < deadline {
    let frames = try connection.receive()
    if !frames.isEmpty { return frames }
    usleep(1000)
  }
  throw BridgeError("Test read timeout")
}

private func roundTrip(
  command: String, arguments: [String], input: Data, invocation: [String] = [],
  environment: [String: String] = [:], allowed: [String] = []
) async throws -> (output: Data, error: Data, termination: BridgeTermination) {
  try await blockingIO {
    try roundTripBlocking(
      command: command, arguments: arguments, input: input, invocation: invocation,
      environment: environment, allowed: allowed)
  }
}

private func roundTripBlocking(
  command: String, arguments: [String], input: Data, invocation: [String] = [],
  environment: [String: String] = [:], allowed: [String] = []
) throws -> (output: Data, error: Data, termination: BridgeTermination) {
  let directory = try temporaryLogDirectory()
  defer { try? FileManager.default.removeItem(at: directory) }
  let broker = try HostBridgeBroker(
    mappings: [
      .init(
        containerPath: "/usr/local/bin/host", hostCommand: command,
        arguments: arguments, forwardEnvironment: allowed)
    ],
    workspace: directory.path)
  defer { broker.stop() }
  let inputFile = directory.appendingPathComponent("in")
  try input.write(to: inputFile)
  let outputFile = directory.appendingPathComponent("out")
  let errorFile = directory.appendingPathComponent("err")
  let stdin = open(inputFile.path, O_RDONLY)
  let stdout = open(outputFile.path, O_WRONLY | O_CREAT, 0o600)
  let stderr = open(errorFile.path, O_WRONLY | O_CREAT, 0o600)
  defer {
    close(stdin)
    close(stdout)
    close(stderr)
  }
  let termination = try GuestBridge.relay(
    socketPath: broker.attachment.socket,
    launch: .init(
      token: broker.manifest.token, mapping: broker.manifest.entries[0].id,
      arguments: invocation, environment: environment),
    stdinFD: stdin, stdoutFD: stdout, stderrFD: stderr, forwardSignals: false)
  return (try Data(contentsOf: outputFile), try Data(contentsOf: errorFile), termination)
}
