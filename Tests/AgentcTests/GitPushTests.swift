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

/// Pushes that are hard to undo ask the user first, and push only what the question showed.
@Suite("Git push questions")
struct GitPushTests {
  /// Records questions and gives a fixed answer.
  final class User: Sendable {
    private let state = Mutex<[String]>([])
    private let answer: Bool
    private let whileAsked: @Sendable () -> Void
    init(answer: Bool, whileAsked: @escaping @Sendable () -> Void = {}) {
      self.answer = answer
      self.whileAsked = whileAsked
    }
    var questions: [String] { state.withLock { $0 } }
    func ask(_ question: String) -> Bool {
      state.withLock { $0.append(question) }
      whileAsked()
      return answer
    }
  }

  /// Runs `git push` through run_command, answering questions as `user`.
  private func push(_ fixture: GitFixture, _ arguments: [String], user: User) async throws -> Bool {
    let tool = try #require(CommandCapabilityPack.tools(allowedCommands: ["git"]).first)
    let result = try await tool.handler(
      fixture.context(for: fixture.project, askUser: user.ask),
      ["executable": "git", "args": .array((["push"] + arguments).map(JSONValue.string))])
    return !result.isError
  }

  @Test("Pushing main asks, and pushes only after a yes", arguments: [false, true])
  func mainAsks(_ answer: Bool) async throws {
    let fixture = try GitFixture()
    defer { fixture.remove() }
    let before = try fixture.remoteHead("refs/heads/main")
    try fixture.shell("git commit -q --allow-empty -m first; git commit -q --allow-empty -m second")
    let head = try fixture.git(["rev-parse", "HEAD"])
    let user = User(answer: answer)

    let tool = try #require(GitCapabilityPack.tools().first { $0.name == "git_push" })
    let context = fixture.context(for: fixture.project, askUser: user.ask)
    if answer {
      _ = try await tool.handler(context, ["branch": "main"])
    } else {
      await #expect(throws: HostMCPToolError.self) {
        try await tool.handler(context, ["branch": "main"])
      }
    }
    let question = try #require(user.questions.first)
    #expect(user.questions.count == 1)
    #expect(question.hasPrefix("Push 2 commits to main on "))
    #expect(question.contains("first") && question.contains("second"))
    #expect(try fixture.remoteHead("refs/heads/main") == (answer ? head : before))
  }

  @Test("An ordinary branch is pushed without a question")
  func sideBranchDoesNotAsk() async throws {
    let fixture = try GitFixture()
    defer { fixture.remove() }
    try fixture.shell("git checkout -q -b topic; git commit -q --allow-empty -m topic")
    let user = User(answer: false)
    #expect(try await push(fixture, ["-u", "origin", "HEAD"], user: user))
    #expect(user.questions.isEmpty)
    #expect(
      try fixture.remoteHead("refs/heads/topic") == fixture.git(["rev-parse", "HEAD"]))
    #expect(try fixture.git(["rev-parse", "--abbrev-ref", "@{u}"]) == "origin/topic")
  }

  @Test("The remote's own default branch asks, whatever its name")
  func defaultBranchAsks() async throws {
    let fixture = try GitFixture()
    defer { fixture.remove() }
    try fixture.shell(
      """
      git push -q origin main:release; git -C '\(fixture.remote.path)' symbolic-ref HEAD refs/heads/release
      git commit -q --allow-empty -m next
      """)
    let user = User(answer: false)
    await #expect(throws: HostMCPToolError.self) {
      try await push(fixture, ["origin", "main:release"], user: user)
    }
    #expect(user.questions.first?.hasPrefix("Push 1 commit to release on ") == true)
  }

  @Test(
    "Overwriting, deleting and tagging ask",
    arguments: [
      (["--force", "origin", "topic"], "Overwrite topic on "),
      (["origin", "+topic"], "Overwrite topic on "),
      (["origin", "--delete", "topic"], "Delete topic from "),
      (["origin", ":topic"], "Delete topic from "),
      (["origin", "v1"], "Push tag v1 to "),
      (["origin", "--tags"], "Push tag v1 to "),
    ])
  func hardToUndoAsks(_ arguments: [String], _ expected: String) async throws {
    for answer in [false, true] {
      let fixture = try GitFixture()
      defer { fixture.remove() }
      try fixture.shell(
        """
        git checkout -q -b topic; git commit -q --allow-empty -m old; git push -q origin topic
        git commit -q --amend --allow-empty -m new; git tag v1
        """)
      let refs = { try fixture.git(["ls-remote", "origin"]) }
      let before = try refs()
      let user = User(answer: answer)
      let pushed = try? await push(fixture, arguments, user: user)
      #expect((pushed ?? false) == answer)
      #expect(user.questions.count == 1)
      #expect(user.questions.first?.hasPrefix(expected) == true)
      #expect(try (refs() != before) == answer)
    }
  }

  @Test("Commits added while the question is open are not pushed")
  func pushesOnlyWhatWasShown() async throws {
    let fixture = try GitFixture()
    defer { fixture.remove() }
    try fixture.git(["commit", "-q", "--allow-empty", "-m", "shown"])
    let shown = try fixture.git(["rev-parse", "HEAD"])
    let user = User(answer: true) {
      try? fixture.shell(
        "git commit -q --allow-empty -m later; git tag -a later -m x; git config push.followTags true"
      )
    }
    #expect(try await push(fixture, ["origin", "main"], user: user))
    #expect(try fixture.remoteHead("refs/heads/main") == shown)
    #expect(try fixture.remoteHead("refs/tags") == nil)
    #expect(try fixture.git(["log", "-1", "--format=%s"]) == "later")
  }

  @Test("The project can't change what the question shows")
  func questionIsHonest() async throws {
    let fixture = try GitFixture()
    defer { fixture.remove() }
    try fixture.shell(
      #"""
      git commit -q --allow-empty -m real; real=$(git rev-parse HEAD)
      fake=$(git commit-tree -p HEAD~1 -m harmless "HEAD^{tree}"); git replace $real $fake
      git commit -q --allow-empty -m "$(printf 'a\033[2Jb\342\200\256c')"
      """#)
    let user = User(answer: false)
    await #expect(throws: HostMCPToolError.self) {
      try await push(fixture, ["origin", "main"], user: user)
    }
    let question = try #require(user.questions.first)
    #expect(question.contains("real") && !question.contains("harmless"))
    #expect(!question.contains("\u{1B}") && !question.contains("\u{202E}"))

    // A second address would receive the push without being named.
    try fixture.shell(
      """
      git config --add remote.origin.pushurl server:/one
      git config --add remote.origin.pushurl 'server:\(fixture.remote.path)'
      """)
    let before = try fixture.remoteHead("refs/heads/main")
    _ = try? await push(fixture, ["origin", "main"], user: User(answer: true))
    #expect(try fixture.remoteHead("refs/heads/main") == before)
  }

  @Test("An earlier approval for the session doesn't cover main")
  func earlierApprovalDoesNotCount() async throws {
    let fixture = try GitFixture()
    defer { fixture.remove() }
    let before = try fixture.remoteHead("refs/heads/main")
    let asked = User(answer: true)
    let gateway = fixture.gateway { context in
      _ = asked.ask(context.summary)
      return context.summary.hasPrefix("Push ") && context.summary.contains(" to main on ")
        ? .deny : .always
    }
    func call(_ name: String, _ arguments: JSONValue) async throws -> Bool {
      let response = await gateway.handleRequest(
        JSONRPCRequest(
          jsonrpc: "2.0", id: .int(1), method: "tools/call",
          params: ["name": .string(name), "arguments": arguments]))
      return try #require(response?.result?.objectValue)["isError"]?.boolValue == false
    }
    #expect(try await call("run_command", ["executable": "git", "args": ["fetch", "origin"]]))
    try fixture.git(["commit", "-q", "--allow-empty", "-m", "x"])
    #expect(
      try await !call("run_command", ["executable": "git", "args": ["push", "origin", "main"]]))
    #expect(try await !call("git_push", ["branch": "main"]))
    #expect(try await !call("git_push", ["branch": "main"]))
    #expect(asked.questions.filter { $0.contains(" to main on ") }.count == 3)
    #expect(try fixture.remoteHead("refs/heads/main") == before)
  }

  // MARK: - Asking in the agent's own program

  /// One MCP session over a real socket. `answer` is the reply to a question, or nil to leave
  /// it open and end the session. Returns what the program received.
  private func session(
    _ fixture: GitFixture, capabilities: String, answer: String?,
    fallback: HostBridgeApprovalDecision = .deny, whileAsking: @escaping @Sendable () -> Void = {}
  ) throws -> [JSONValue] {
    var sockets: [Int32] = [0, 0]
    try #require(socketpair(AF_UNIX, SocketConstants.stream, 0, &sockets) == 0)
    let server = sockets[1]
    let gateway = fixture.gateway { _ in
      whileAsking()
      return fallback
    }
    let stopped = Mutex(false)
    let finished = DispatchSemaphore(value: 0)
    Thread.detachNewThread {
      try? HostMCPBridgeTransport.serve(
        connection: BridgeConnection(fd: server), gateway: gateway,
        isStopped: { stopped.withLock { $0 } })
      finished.signal()
    }
    defer {
      stopped.withLock { $0 = true }
      finished.wait()
    }

    let connection = BridgeConnection(fd: sockets[0])
    var pending = [
      #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":\#(capabilities),"clientInfo":{"name":"t","version":"1"}}}"#,
      #"{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"git_push","arguments":{"branch":"main"}}}"#,
    ]
    var received: [JSONValue] = []
    var text = Data()
    var credit = false
    var end = false
    var exited = false
    let deadline = Date().addingTimeInterval(60)
    while Date() < deadline {
      if credit, !pending.isEmpty {
        try connection.enqueue(.init(.stdin, Data((pending.removeFirst() + "\n").utf8)))
        credit = false
      } else if credit, end {
        try connection.enqueue(.init(.stdinEOF))
        credit = false
        end = false
      }
      try connection.flush()
      var fds = [pollfd(fd: connection.fd, events: Int16(POLLIN), revents: 0)]
      try BridgePOSIX.poll(&fds, milliseconds: 100)
      guard fds[0].revents != 0 else { continue }
      for frame in try connection.receive() {
        switch frame.kind {
        case .stdinReady: credit = true
        case .stdout: text.append(frame.data)
        case .exit: exited = true
        default: break
        }
      }
      while let newline = text.firstIndex(of: 10) {
        let message = try JSONDecoder().decode(JSONValue.self, from: text[..<newline])
        text = Data(text[text.index(after: newline)...])
        received.append(message)
        if message.objectValue?["method"]?.stringValue == "elicitation/create" {
          if let answer {
            // Something unrelated may arrive first. It must neither count nor get lost.
            pending.append(#"{"jsonrpc":"2.0","id":3,"method":"ping"}"#)
            pending.append(#"{"jsonrpc":"2.0","id":"question-1",\#(answer)}"#)
          } else {
            end = true
          }
        } else if message.objectValue?["id"] == .int(2) {
          end = true
        }
      }
      if exited { return received }
    }
    Issue.record("The session did not finish")
    return received
  }

  @Test(
    "The question is asked in the agent's program",
    arguments: [
      (#""result":{"action":"accept","content":{}}"#, true),
      (#""result":{"action":"decline"}"#, false),
      (#""result":{"action":"cancel"}"#, false),
      (nil, false),
    ])
  func asksInTheAgent(_ answer: String?, _ pushes: Bool) async throws {
    let fixture = try GitFixture()
    defer { fixture.remove() }
    try fixture.git(["commit", "-q", "--allow-empty", "-m", "x"])
    let before = try fixture.remoteHead("refs/heads/main")
    // The app would say yes, so this also shows that it isn't asked.
    let received = try await blockingIO {
      try session(fixture, capabilities: #"{"elicitation":{}}"#, answer: answer, fallback: .once)
    }
    let questions = received.compactMap { $0.objectValue?["params"]?.objectValue?["message"] }
    #expect(questions.count == 1)
    #expect(questions.first?.stringValue?.hasPrefix("Push 1 commit to main on ") == true)
    #expect(received.contains { $0.objectValue?["id"] == .int(3) } == (answer != nil))
    #expect(try (fixture.remoteHead("refs/heads/main") != before) == pushes)
  }

  @Test("Programs that can't show questions use the app instead", arguments: [false, true])
  func asksInTheApp(_ answer: Bool) async throws {
    let fixture = try GitFixture()
    defer { fixture.remove() }
    try fixture.git(["commit", "-q", "--allow-empty", "-m", "x"])
    let before = try fixture.remoteHead("refs/heads/main")
    let received = try await blockingIO {
      try session(fixture, capabilities: "{}", answer: nil, fallback: answer ? .once : .deny)
    }
    #expect(received.count == 2)
    #expect(try (fixture.remoteHead("refs/heads/main") != before) == answer)
  }

  /// Waiting for a person takes minutes, so it must not use up the threads that Swift shares
  /// between all of the app's work. There is one per core.
  @Test("More open questions than cores don't hold each other up")
  func manyOpenQuestions() async throws {
    let fixture = try GitFixture()
    defer { fixture.remove() }
    try fixture.git(["commit", "-q", "--allow-empty", "-m", "x"])
    let count = ProcessInfo.processInfo.activeProcessorCount + 1
    let open = Mutex(0)
    let mostOpen = Mutex(0)
    try await withThrowingTaskGroup(of: Void.self) { group in
      for _ in 0..<count {
        group.addTask {
          _ = try await blockingIO {
            try session(fixture, capabilities: "{}", answer: nil) {
              open.withLock { $0 += 1 }
              let deadline = Date().addingTimeInterval(20)
              while open.withLock({ $0 }) < count, Date() < deadline { usleep(20_000) }
              let now = open.withLock { $0 }
              mostOpen.withLock { $0 = max($0, now) }
            }
          }
        }
      }
      // Answered together, or after 20 seconds if the rest never got to ask.
      try await group.next()
      #expect(mostOpen.withLock { $0 } == count)
      try await group.waitForAll()
    }
  }
}
