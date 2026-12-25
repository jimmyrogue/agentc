import AgentIsolation
import Foundation
import HostBridge
import Synchronization
import Testing

@testable import agentc

#if canImport(Darwin)
  import Darwin
#elseif canImport(Glibc)
  import Glibc
#else
  import Musl
#endif

/// One slow tool call must not hold up the others, and a cancelled call must really stop.
@Suite("Host tool calls side by side")
struct HostMCPConcurrencyTests {

  // MARK: - Over a connection

  @Test("A quick call finishes while a long one runs, and the long one still gets its reply")
  func quickCallOvertakes() async throws {
    try await blockingIO {
      let session = try Session()
      defer { session.end() }
      try session.call(1, "sleep", ["2"])
      let started = Date()
      try session.call(2, "echo", ["quick"])
      #expect(try session.next()?.objectValue?["id"] == .int(2))
      #expect(Date().timeIntervalSince(started) < 1.5)
      #expect(try session.next()?.objectValue?["id"] == .int(1))
    }
  }

  @Test("Cancelling a call stops its command and sends no reply")
  func cancelStopsCommand() async throws {
    try await blockingIO {
      let session = try Session()
      defer { session.end() }
      let seconds = uniqueSeconds()
      try session.call(1, "sleep", [seconds])
      #expect(waitUntil { isRunning(seconds) })
      try session.cancel(1)
      #expect(waitUntil { !isRunning(seconds) })
      try session.send(#"{"jsonrpc":"2.0","id":2,"method":"ping"}"#)
      #expect(try session.next()?.objectValue?["id"] == .int(2))
      #expect(try session.isQuiet(for: 0.5))
      let trace = try #require(session.traces.first)
      #expect(trace.status == .error)
      #expect(trace.resultPreview == "The call was cancelled.")
    }
  }

  @Test("At the limit further calls wait, pings don't, and a cancelled waiting call never runs")
  func waitingCalls() async throws {
    try await blockingIO {
      let session = try Session()
      defer { session.end() }
      let limit = HostMCPBridgeTransport.maxRunningToolCalls
      let seconds = uniqueSeconds()
      for id in 1...limit { try session.call(id, "sleep", [seconds]) }
      #expect(waitUntil { runningCount(seconds) == limit })

      let never = session.directory.appendingPathComponent("never").path
      let later = session.directory.appendingPathComponent("later").path
      try session.call(100, "touch", [never])
      try session.call(101, "touch", [later])
      try session.cancel(100)
      try session.send(#"{"jsonrpc":"2.0","id":102,"method":"ping"}"#)
      #expect(try session.next()?.objectValue?["id"] == .int(102))
      #expect(!FileManager.default.fileExists(atPath: later))

      try session.cancel(1)
      #expect(try session.next()?.objectValue?["id"] == .int(101))
      #expect(FileManager.default.fileExists(atPath: later))
      #expect(!FileManager.default.fileExists(atPath: never))
    }
  }

  @Test("Commands stop when the session ends")
  func endStopsCommands() async throws {
    try await blockingIO {
      let session = try Session()
      let seconds = uniqueSeconds()
      try session.call(1, "sleep", [seconds])
      #expect(waitUntil { isRunning(seconds) })
      session.end()
      #expect(!isRunning(seconds))
    }
  }

  @Test("A command that ignores the request to exit is killed")
  func stubbornCommand() async throws {
    let root = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: root) }
    let seconds = uniqueSeconds()
    let run = Task(executorPreference: BlockingExecutor.shared) {
      try HostMCPToolContext(
        workspacePath: root.path, hostEnvironment: [:], pathRouter: nil, askUser: { _ in false }
      ).runHostProcess(executable: "/usr/bin/python3", arguments: ["-c", stubbornScript, seconds])
    }
    let marker = root.appendingPathComponent("started-\(seconds)").path
    let started = try await blockingIO {
      waitUntil { FileManager.default.fileExists(atPath: marker) }
    }
    #expect(started)
    run.cancel()
    #expect(try await run.value.timedOut)
    #expect(!isRunning(seconds))
  }

  @Test("Two calls that need approval ask one after the other, and one answer can cover both")
  func approvalsTakeTurns() async throws {
    let asked = Mutex(0)
    let open = Mutex((now: 0, most: 0))
    try await blockingIO {
      let session = try Session(policy: "ask") { _ in
        asked.withLock { $0 += 1 }
        open.withLock { $0 = ($0.now + 1, max($0.most, $0.now + 1)) }
        usleep(300_000)
        open.withLock { $0.now -= 1 }
        return .session
      }
      defer { session.end() }
      try session.call(1, "echo", ["same"])
      try session.call(2, "echo", ["same"])
      let replies = try [session.id(of: session.next()), session.id(of: session.next())]
      #expect(Set(replies) == [1, 2])
    }
    #expect(open.withLock { $0.most } == 1)
    #expect(asked.withLock { $0 } == 1)
  }

  // MARK: - Questions

  @Test("A second question waits for the first, and gives up when the program goes away")
  func questionsTakeTurns() async throws {
    let client = MCPClient()
    client.initialized(["capabilities": ["elicitation": [:]]])
    @Sendable func ask(_ question: String) -> Task<MCPClient.Answer, Error> {
      Task { try await blockingIO { client.ask(question) } }
    }
    @Sendable func nextQuestion() async throws -> String? {
      try await blockingIO {
        let found = Mutex<String?>(nil)
        _ = waitUntil {
          let id = client.takeOutgoing().first?.objectValue?["id"]?.stringValue
          found.withLock { $0 = id }
          return id != nil
        }
        return found.withLock { $0 }
      }
    }
    let first = ask("one")
    #expect(try await nextQuestion() == "question-1")
    let second = ask("two")
    try await Task.sleep(for: .milliseconds(200))
    #expect(client.takeOutgoing().isEmpty)
    #expect(client.receive(Data(#"{"id":"question-1","result":{"action":"accept"}}"#.utf8)))
    #expect(try await first.value == .yes)
    #expect(try await nextQuestion() == "question-2")
    let third = ask("three")
    try await Task.sleep(for: .milliseconds(200))
    client.disconnected()
    #expect(try await second.value == .no)
    #expect(try await third.value == .no)
    #expect(client.ask("four") == .unavailable)
  }

  // MARK: - Git

  @Test("Fetches at the same time in one project all succeed")
  func parallelFetches() async throws {
    let fixture = try GitFixture()
    defer { fixture.remove() }
    // Every fetch rewrites FETCH_HEAD, so without taking turns some would fail.
    try await withThrowingTaskGroup(of: String.self) { group in
      for _ in 0..<4 {
        // Where tool calls run in a session.
        group.addTask(executorPreference: BlockingExecutor.shared) {
          try await fixture.call("git_fetch")
        }
      }
      try await group.waitForAll()
    }
    #expect(fixture.exists(".git/FETCH_HEAD"))
  }

  @Test("A push cancelled before it starts pushes nothing and leaves the project usable")
  func cancelledPush() async throws {
    let fixture = try GitFixture()
    defer { fixture.remove() }
    let before = try fixture.remoteHead("refs/heads/main")
    try fixture.git(["commit", "-q", "--allow-empty", "-m", "x"])
    let asked = DispatchSemaphore(value: 0)
    let push = Task(executorPreference: BlockingExecutor.shared) {
      let tool = try #require(GitCapabilityPack.tools().first { $0.name == "git_push" })
      let context = fixture.context(for: fixture.project) { _ in
        asked.signal()
        while !Task.isCancelled { usleep(20_000) }
        // Even a yes that arrives too late must not push.
        return true
      }
      return try await tool.handler(context, ["branch": "main"])
    }
    #expect(try await blockingIO { asked.wait(timeout: .now() + 20) } == .success)
    push.cancel()
    await #expect(throws: HostMCPToolError.self) { try await push.value }
    #expect(try fixture.remoteHead("refs/heads/main") == before)
    _ = try await fixture.call("git_fetch")
    #expect(!fixture.exists(".git/index.lock"))
  }

  // MARK: - External servers

  @Test("Cancelling a call to another MCP server keeps that server running")
  func externalServerSurvives() async throws {
    let root = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: root) }
    let script = root.appendingPathComponent("server.py")
    try Data(
      """
      import json, os, sys, threading, time
      lock = threading.Lock()
      log = open(sys.argv[1], "a", buffering=1)
      def reply(id, result):
          with lock:
              print(json.dumps({"jsonrpc": "2.0", "id": id, "result": result}), flush=True)
      def text(value):
          return {"content": [{"type": "text", "text": value}]}
      for line in sys.stdin:
          m = json.loads(line)
          method = m.get("method")
          if method == "initialize":
              reply(m["id"], {"protocolVersion": "2024-11-05", "capabilities": {}, "serverInfo": {"name": "t", "version": "1"}})
          elif method == "tools/list":
              reply(m["id"], {"tools": [{"name": n, "inputSchema": {"type": "object"}, "annotations": {"readOnlyHint": True}} for n in ("slow", "pid")]})
          elif method == "notifications/cancelled":
              log.write("cancelled\\n")
          elif method == "tools/call" and m["params"]["name"] == "slow":
              log.write("slow\\n")
              threading.Timer(1.0, reply, (m["id"], text("too late"))).start()
          elif method == "tools/call":
              reply(m["id"], text(str(os.getpid())))
      """.utf8
    ).write(to: script)
    let log = root.appendingPathComponent("log").path
    let gateway = HostMCPGateway(
      settings: HostMCPSettings(
        enabled: true, packs: [], allowRunCommand: false,
        externalServers: [
          HostMCPExternalServer(
            name: "ext", transport: .stdio, command: "/usr/bin/python3",
            arguments: ["-u", script.path, log])
        ]),
      workspace: root.path, sessionId: "ext",
      traceStore: HostMCPTraceStore(baseDirectory: root.appendingPathComponent("traces")),
      telemetryStore: nil, emitLiveFlowEvents: false)
    defer { gateway.cancelBackgroundJobs() }

    @Sendable func call(_ name: String) async -> String? {
      let response = await gateway.handleRequest(
        JSONRPCRequest(
          jsonrpc: "2.0", id: .int(1), method: "tools/call",
          params: ["name": .string("ext__\(name)"), "arguments": [:]]))
      return response?.result?.objectValue?["content"]?.arrayValue?.first?.objectValue?["text"]?
        .stringValue
    }
    @Sendable func logged() -> String { (try? String(contentsOfFile: log, encoding: .utf8)) ?? "" }

    let pid = try #require(await call("pid"))
    #expect(pid_t(pid) != nil)
    let slow = Task { await call("slow") }
    _ = try await blockingIO { waitUntil { logged().contains("slow") } }
    slow.cancel()
    _ = await slow.value
    #expect(await call("pid") == pid)
    #expect(logged() == "slow\ncancelled\n")
    // The late reply to the cancelled call must not be taken for another one's.
    try await Task.sleep(for: .milliseconds(1100))
    #expect(await call("pid") == pid)
  }
}

// MARK: - Helpers

private let stubbornScript = """
  import signal, sys, time
  signal.signal(signal.SIGTERM, signal.SIG_IGN)
  open("started-" + sys.argv[1], "w").close()
  time.sleep(float(sys.argv[1]))
  """

/// A duration that no other process has among its arguments, to find the command again.
private func uniqueSeconds() -> String { "60.\(UInt32.random(in: 100_000_000...999_999_999))" }

private func runningCount(_ argument: String) -> Int {
  let process = Process()
  process.executableURL = URL(fileURLWithPath: "/bin/ps")
  process.arguments = ["-axww", "-o", "stat=,args="]
  let pipe = Pipe()
  process.standardOutput = pipe
  guard (try? process.run()) != nil else { return -1 }
  let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
  process.waitUntilExit()
  return output.split(separator: "\n")
    .filter { $0.contains(argument) && !$0.hasPrefix("Z") }.count
}

private func isRunning(_ argument: String) -> Bool { runningCount(argument) != 0 }

private func waitUntil(seconds: TimeInterval = 15, _ condition: () -> Bool) -> Bool {
  let deadline = Date().addingTimeInterval(seconds)
  while Date() < deadline {
    if condition() { return true }
    usleep(30_000)
  }
  return condition()
}

private func temporaryDirectory() throws -> URL {
  let url = FileManager.default.temporaryDirectory
    .appendingPathComponent("mcp-\(UUID().uuidString.prefix(8))", isDirectory: true)
  try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
  return url
}

/// An agent program connected to a gateway over a real socket.
private final class Session {
  let directory: URL
  private let connection: BridgeConnection
  private let stopped: Flag
  private let finished = DispatchSemaphore(value: 0)
  private let traceStore: HostMCPTraceStore
  private var pending: [String] = []
  private var received: [JSONValue] = []
  private var text = Data()
  private var credit = false
  private var ended = false

  private final class Flag: Sendable {
    private let state = Mutex(false)
    var isSet: Bool { state.withLock { $0 } }
    func set() { state.withLock { $0 = true } }
  }

  init(
    policy: String = "always",
    approval: (@Sendable (HostMCPApprovalContext) -> HostBridgeApprovalDecision)? = nil
  ) throws {
    directory = try temporaryDirectory()
    var sockets: [Int32] = [0, 0]
    try #require(socketpair(AF_UNIX, SocketConstants.stream, 0, &sockets) == 0)
    connection = BridgeConnection(fd: sockets[0])
    traceStore = HostMCPTraceStore(baseDirectory: directory.appendingPathComponent("traces"))
    let gateway = HostMCPGateway(
      settings: HostMCPSettings(
        enabled: true, packs: [], writeApprovalPolicy: policy, allowRunCommand: true,
        allowedCommands: ["sleep", "echo", "touch"]),
      workspace: directory.path, sessionId: directory.lastPathComponent, traceStore: traceStore,
      telemetryStore: nil, emitLiveFlowEvents: false, approvalHandler: approval)
    let flag = Flag()
    stopped = flag
    let done = finished
    let server = sockets[1]
    Thread.detachNewThread {
      try? HostMCPBridgeTransport.serve(
        connection: BridgeConnection(fd: server), gateway: gateway, isStopped: { flag.isSet })
      done.signal()
    }
  }

  var traces: [HostMCPTraceRecord] {
    traceStore.loadTraces(HostMCPTraceQuery(sessionId: directory.lastPathComponent))
  }

  /// Ends the session like closing the sandbox does.
  func end() {
    guard !ended else { return }
    ended = true
    stopped.set()
    finished.wait()
    try? FileManager.default.removeItem(at: directory)
  }

  func call(_ id: Int, _ executable: String, _ arguments: [String]) throws {
    let request: JSONValue = [
      "jsonrpc": "2.0", "id": .int(id), "method": "tools/call",
      "params": [
        "name": "run_command",
        "arguments": [
          "executable": .string(executable), "args": .array(arguments.map(JSONValue.string)),
        ],
      ],
    ]
    try send(request.compactJSONString)
  }

  func cancel(_ id: Int) throws {
    try send(
      #"{"jsonrpc":"2.0","method":"notifications/cancelled","params":{"requestId":\#(id)}}"#)
  }

  func send(_ message: String) throws {
    pending.append(message)
    let deadline = Date().addingTimeInterval(10)
    while !pending.isEmpty, Date() < deadline { try pump() }
    #expect(pending.isEmpty)
  }

  /// The next reply, or nil if none arrives in time.
  func next(within seconds: TimeInterval = 15) throws -> JSONValue? {
    let deadline = Date().addingTimeInterval(seconds)
    while received.isEmpty, Date() < deadline { try pump() }
    return received.isEmpty ? nil : received.removeFirst()
  }

  func id(of reply: JSONValue?) -> Int? { reply?.objectValue?["id"]?.intValue }

  func isQuiet(for seconds: TimeInterval) throws -> Bool {
    let deadline = Date().addingTimeInterval(seconds)
    while received.isEmpty, Date() < deadline { try pump() }
    return received.isEmpty
  }

  private func pump() throws {
    if credit, !pending.isEmpty {
      try connection.enqueue(.init(.stdin, Data((pending.removeFirst() + "\n").utf8)))
      credit = false
    }
    try connection.flush()
    var fds = [pollfd(fd: connection.fd, events: Int16(POLLIN), revents: 0)]
    try BridgePOSIX.poll(&fds, milliseconds: 20)
    guard fds[0].revents != 0 else { return }
    for frame in try connection.receive() {
      if frame.kind == .stdinReady { credit = true }
      if frame.kind == .stdout { text.append(frame.data) }
    }
    while let newline = text.firstIndex(of: 10) {
      received.append(try JSONDecoder().decode(JSONValue.self, from: text[..<newline]))
      text = Data(text[text.index(after: newline)...])
    }
  }
}
