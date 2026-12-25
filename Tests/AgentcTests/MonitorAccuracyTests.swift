import AgentIsolation
import Foundation
import Testing

@testable import agentc

@Suite("Monitor totals match what happened")
struct MonitorAccuracyTests {

  // MARK: - Cost

  @Test(
    "Reads the model version from any style of Claude model name",
    arguments: [
      ("claude-opus-5-6", "opus", 5.6),
      ("claude-opus-5", "opus", 5.0),
      ("claude-opus-5-6[1m]", "opus", 5.6),
      ("claude-opus-4-20250514", "opus", 4.0),
      ("us.anthropic.claude-opus-4-5-20251101-v1:0", "opus", 4.5),
      ("claude-3-5-haiku-20241022", "haiku", 3.5),
      ("claude-3-opus-20240229", "opus", 3.0),
      ("claude-haiku-4-5@20251001", "haiku", 4.5),
    ])
  func modelVersion(name: String, family: String, expected: Double) throws {
    let version = try #require(ModelPricing.claudeVersion(in: name, family: family))
    #expect(abs(version - expected) < 0.0001)
  }

  @Test(
    "Uses each model's own price",
    arguments: [
      ("claude-fable-5-2", 8.0, 40.0, 0.2),
      ("claude-fable-5-1", 10, 50, 0.25),
      ("claude-fable-5", 10, 50, 1),
      ("claude-opus-5-6", 4, 20, 0.2),
      ("claude-opus-5-5", 4, 20, 0.2),
      ("claude-opus-5", 5, 25, 0.5),
      ("claude-opus-4-5-20251101", 5, 25, 0.5),
      ("claude-opus-4-1-20250805", 15, 75, 1.5),
      ("claude-sonnet-5-6", 2, 10, 0.1),
      ("claude-sonnet-5", 2, 10, 0.2),
      ("claude-sonnet-4-6", 3, 15, 0.3),
      ("claude-haiku-5-5", 0.1, 0.5, 0.01),
      ("claude-haiku-4-5", 1, 5, 0.1),
      ("claude-opus", 4, 20, 0.2),
      ("claude-opus-7", 4, 20, 0.2),
    ])
  func modelPrices(name: String, input: Double, output: Double, cacheRead: Double) {
    let rates = ModelPricing.rates(for: name)
    #expect(rates.input == input)
    #expect(rates.output == output)
    #expect(rates.cacheRead == cacheRead)
    #expect(rates.cacheWrite5m == input * 1.25)
    #expect(rates.cacheWrite1h == input * 2)
  }

  @Test("Haiku 5.5 costs more once the prompt passes 100,000 tokens")
  func longHaikuPrompt() {
    #expect(ModelPricing.rates(for: "claude-haiku-5-5", promptTokens: 100_000).input == 0.1)
    #expect(ModelPricing.rates(for: "claude-haiku-5-5", promptTokens: 100_001).input == 0.5)
  }

  @Test("Prices 5-minute and 1-hour cache writes separately")
  func cacheWriteDurations() throws {
    let env = try Env()
    defer { env.cleanup() }
    try env.writeTranscript([
      #"{"timestamp":"\#(env.iso(-60))","type":"assistant","cwd":"/workspace/app-12ab","message":{"id":"m1","model":"claude-opus-5-6","usage":{"input_tokens":0,"output_tokens":1000000,"cache_read_input_tokens":1000000,"cache_creation_input_tokens":3000000,"cache_creation":{"ephemeral_5m_input_tokens":1000000,"ephemeral_1h_input_tokens":2000000}},"content":[]}}"#
    ])
    // 20 output + 0.20 cache read + 5 for the 5-minute write + 2 x 8 for the 1-hour write
    #expect(abs(env.snapshot().totals.estimatedCostUSD - 41.2) < 0.001)
  }

  // MARK: - Stopped sessions

  @Test("A requested stop is not a failure, but an unexpected 137 still is")
  func stoppedSessions() throws {
    let env = try Env()
    defer { env.cleanup() }
    for id in ["stopped", "killed", "clean"] {
      env.store.recordSessionStart(env.session(id))
    }
    env.store.recordSessionEnd(sessionId: "stopped", exitCode: 137, stopRequested: true)
    env.store.recordSessionEnd(sessionId: "killed", exitCode: 137)
    env.store.recordSessionEnd(sessionId: "clean", exitCode: 0)

    let snapshot = env.snapshot()
    let status = Dictionary(uniqueKeysWithValues: snapshot.sessions.map { ($0.sessionId, $0.status) })
    #expect(status == ["stopped": "exited", "killed": "error", "clean": "exited"])
    #expect(snapshot.errors.map(\.title) == ["Session failed (137)"])
    #expect(snapshot.events.contains { $0.title == "Stopped claude" && $0.ok })
  }

  @Test("Session records from older versions still load")
  func oldSessionRecord() throws {
    let json = """
      {"sessionId":"old","pid":1,"mode":"run","workspacePath":"/w","workspaceName":"w","profile":"p",
       "configurations":[],"primaryAgent":"claude","image":"i","runtime":"r",
       "startedAt":"2026-12-24T02:00:00Z","endedAt":"2026-12-24T03:00:00Z","exitCode":137}
      """
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    let record = try decoder.decode(TelemetrySessionRecord.self, from: Data(json.utf8))
    #expect(record.stopRequested == nil)
    #expect(record.failed)
  }

  // MARK: - Events

  @Test("Frequent network events don't push older ones out of the period")
  func manyEvents() throws {
    let env = try Env()
    defer { env.cleanup() }
    env.store.recordEvent(env.mcpEvent("git_push", at: -20 * 3600))
    try env.appendRawEvents((0..<1500).map { env.dnsEvent(at: Double(-10 * 3600 + $0)) })

    let snapshot = env.snapshot()
    #expect(snapshot.totals.networkRequests == 1500)
    #expect(snapshot.totals.mcpCalls == 1)
  }

  @Test("Reads new events as they arrive, and starts over when the file is replaced or cleared")
  func incrementalEvents() throws {
    let env = try Env()
    defer { env.cleanup() }
    try env.appendRawEvents([env.dnsEvent(at: -30, host: "a"), env.dnsEvent(at: -20, host: "b")])
    #expect(env.store.loadEvents().map(\.title) == ["b", "a"])

    // Half a line, as if another process were still writing it.
    let line = try env.encode(env.dnsEvent(at: -10, host: "c"))
    try env.appendRaw(line.prefix(20))
    #expect(env.store.loadEvents().map(\.title) == ["b", "a"])
    try env.appendRaw(line.dropFirst(20))
    #expect(env.store.loadEvents().map(\.title) == ["c", "b", "a"])
    #expect(env.store.loadEvents(since: Date().addingTimeInterval(-25)).map(\.title) == ["c", "b"])

    // What trimming an oversized file does.
    try (env.encode(env.dnsEvent(at: -10, host: "c")) + env.encode(env.dnsEvent(at: -5, host: "d")))
      .write(to: env.store.eventsFileURL, options: .atomic)
    #expect(env.store.loadEvents().map(\.title) == ["d", "c"])

    env.store.clearLogs()
    #expect(env.store.loadEvents().isEmpty)
    env.store.recordEvent(env.dnsEvent(at: 0, host: "e"))
    #expect(env.store.loadEvents().map(\.title) == ["e"])
  }

  // MARK: - Tool errors

  @Test("Counts a failed result against the tool that was called, also when it arrives later")
  func toolErrors() throws {
    let env = try Env()
    defer { env.cleanup() }
    try env.writeTranscript([
      env.call("t1", "Bash", at: -60), env.call("t2", "Bash", at: -59),
      env.call("t3", "Read", at: -58), env.call("t4", "mcp__devtools__git_push", at: -57),
      env.result("t1", at: -56, error: "Exit code 1"), env.result("t2", at: -55),
    ])
    var snapshot = env.snapshot()
    #expect(env.errorCounts(snapshot.tools) == ["Bash": 1, "Read": 0])
    #expect(env.errorCounts(snapshot.mcpTools) == ["devtools · git_push": 0])

    try env.writeTranscript([
      env.result("t3", at: -54, error: "File not found"), env.result("t4", at: -53, error: "rejected"),
    ])
    snapshot = env.snapshot()
    #expect(env.errorCounts(snapshot.tools) == ["Bash": 1, "Read": 1])
    #expect(env.errorCounts(snapshot.mcpTools) == ["devtools · git_push": 1])
    #expect(snapshot.totals.errorCount == 3)
  }

  @Test("Counts failed Codex commands")
  func codexToolErrors() throws {
    let env = try Env()
    defer { env.cleanup() }
    try env.writeTranscript(
      [
        #"{"timestamp":"\#(env.iso(-60))","type":"session_meta","payload":{"cwd":"/workspace/app-12ab"}}"#,
        #"{"timestamp":"\#(env.iso(-59))","type":"response_item","payload":{"type":"function_call","call_id":"c1","name":"exec_command","arguments":"{}"}}"#,
        #"{"timestamp":"\#(env.iso(-58))","type":"response_item","payload":{"type":"function_call","call_id":"c2","name":"exec_command","arguments":"{}"}}"#,
        #"{"timestamp":"\#(env.iso(-57))","type":"response_item","payload":{"type":"function_call_output","call_id":"c1","output":"Process exited with code 0"}}"#,
        #"{"timestamp":"\#(env.iso(-56))","type":"response_item","payload":{"type":"function_call_output","call_id":"c2","output":"Process exited with code 2\nerror"}}"#,
      ], to: ".codex/sessions/s.jsonl")
    let tool = try #require(env.snapshot().tools.first)
    #expect(tool.count == 2)
    #expect(tool.errorCount == 1)
  }

  // MARK: - MCP calls

  @Test("Counts a call once when both the transcript and agentc recorded it")
  func mcpCallsCountedOnce() throws {
    let env = try Env()
    defer { env.cleanup() }
    try env.writeTranscript([
      env.call("t1", "mcp__devtools__run_command", at: -300), env.result("t1", at: -250),
      env.call("t2", "mcp__devtools__run_command", at: -200), env.result("t2", at: -190, error: "exit 1"),
      // Denied before it ran, so agentc never saw it.
      env.call("t3", "mcp__devtools__git_push", at: -100), env.result("t3", at: -99, error: "denied"),
    ])
    env.store.recordEvent(env.mcpEvent("run_command", at: -250))
    env.store.recordEvent(env.mcpEvent("run_command", at: -190, error: "swift test (exit 1)"))

    let snapshot = env.snapshot()
    #expect(snapshot.totals.mcpCalls == 3)
    #expect(snapshot.hourlyUsage.map(\.mcpCalls).reduce(0, +) == 3)
    #expect(
      env.errorCounts(snapshot.mcpTools) == ["devtools · run_command": 1, "devtools · git_push": 1])
    #expect(snapshot.totals.errorCount == 2)
    #expect(snapshot.events.filter { $0.kind == "mcp" }.count == 3)
  }

  @Test("Still counts calls that no transcript lists")
  func mcpCallsWithoutTranscript() throws {
    let env = try Env()
    defer { env.cleanup() }
    try env.writeTranscript([
      env.call("t1", "mcp__devtools__run_command", at: -300), env.result("t1", at: -290),
      env.call("t2", "mcp__devtools__run_command", at: -100, cwd: "/workspace/other-99ff"),
      env.result("t2", at: -90, cwd: "/workspace/other-99ff"),
    ])
    env.store.recordEvent(env.mcpEvent("run_command", at: -290))
    env.store.recordEvent(env.mcpEvent("run_command", at: -200))  // no call at that time
    env.store.recordEvent(env.mcpEvent("run_command", at: -90))  // another project's call
    env.store.recordEvent(env.mcpEvent("git_fetch", at: -80, error: "offline"))
    // A connection, not a tool call.
    env.store.recordEvent(
      TelemetryEvent(kind: .mcp, title: "mcp.internal:3426", detail: "Host MCP Bridge", method: "TCP"))

    let snapshot = env.snapshot()
    #expect(snapshot.totals.mcpCalls == 5)
    let counts = Dictionary(uniqueKeysWithValues: snapshot.mcpTools.map { ($0.name, $0.count) })
    #expect(counts == ["devtools · run_command": 2, "run_command": 2, "git_fetch": 1])
    #expect(snapshot.errors.map(\.title) == ["git_fetch"])
  }

  // MARK: - Error text

  @Test("Shows the real error instead of macOS duplicate class warnings")
  func duplicateClassWarnings() throws {
    func warning(_ name: String) -> String {
      "objc[64642]: Class \(name) is implemented in both /System/Library/A.framework/A (0x285ca5928) "
        + "and /Library/Developer/B.framework/B (0x10775f0a0). This may cause spurious casting failures "
        + "and mysterious crashes. One of the duplicates must be removed or renamed."
    }
    let noise = [warning("_TtC12One"), warning("_TtC12Two")]
    #expect(
      UITelemetry.removingDuplicateClassWarnings((noise + ["error: no such scheme"]).joined(separator: "\n"))
        == "error: no such scheme")
    #expect(
      UITelemetry.removingDuplicateClassWarnings((noise + ["error: a"]).joined(separator: " ")) == "error: a")
    #expect(UITelemetry.removingDuplicateClassWarnings("objc[1]: something else") == "objc[1]: something else")

    let env = try Env()
    defer { env.cleanup() }
    try env.writeTranscript([
      env.call("t1", "Bash", at: -60),
      env.result("t1", at: -59, error: noise.joined(separator: "\\n") + "\\nerror: no such scheme"),
    ])
    let snapshot = env.snapshot()
    #expect(snapshot.errors.first?.detail == "error: no such scheme")
    #expect(snapshot.actions.first?.errorPreview == "error: no such scheme")
  }
}

/// A telemetry folder and a profile with transcripts, all times relative to now.
private struct Env {
  let root: URL
  let store: TelemetryStore
  let now = Date()
  var profiles: URL { root.appendingPathComponent("profiles", isDirectory: true) }

  init() throws {
    root = FileManager.default.temporaryDirectory
      .appendingPathComponent("agentc-accuracy-\(UUID().uuidString.prefix(8))", isDirectory: true)
    store = TelemetryStore(baseDirectory: root.appendingPathComponent("telemetry", isDirectory: true))
    try FileManager.default.createDirectory(at: store.baseDirectory, withIntermediateDirectories: true)
  }

  func cleanup() { try? FileManager.default.removeItem(at: root) }

  func snapshot() -> MonitorResponse {
    UITelemetry.buildSnapshot(profilesDir: profiles, store: store, window: "24h", workspaceFilter: nil)
  }

  func iso(_ offset: TimeInterval) -> String { FastISO8601.formatBasic(now.addingTimeInterval(offset)) }

  func errorCounts(_ items: [MonitorCounterItem]) -> [String: Int] {
    Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.errorCount) })
  }

  /// Appends, like the agents do.
  func writeTranscript(_ lines: [String], to path: String = ".claude/projects/app/s.jsonl") throws {
    try append(
      Data((lines.joined(separator: "\n") + "\n").utf8),
      to: profiles.appendingPathComponent("default/home/" + path))
  }

  func call(_ id: String, _ name: String, at offset: TimeInterval, cwd: String = "/workspace/app-12ab")
    -> String
  {
    #"{"timestamp":"\#(iso(offset))","type":"assistant","cwd":"\#(cwd)","message":{"content":[{"type":"tool_use","id":"\#(id)","name":"\#(name)","input":{}}]}}"#
  }

  func result(
    _ id: String, at offset: TimeInterval, error: String? = nil, cwd: String = "/workspace/app-12ab"
  ) -> String {
    #"{"timestamp":"\#(iso(offset))","type":"user","cwd":"\#(cwd)","message":{"content":[{"type":"tool_result","tool_use_id":"\#(id)","is_error":\#(error != nil),"content":"\#(error ?? "ok")"}]}}"#
  }

  func session(_ id: String) -> TelemetrySessionRecord {
    TelemetrySessionRecord(
      sessionId: id, pid: 1, mode: "run", workspacePath: "/Users/me/app", workspaceName: "app",
      profile: "default", configurations: ["claude"], primaryAgent: "claude", image: "image",
      runtime: "apple-container")
  }

  func mcpEvent(_ tool: String, at offset: TimeInterval, error: String? = nil) -> TelemetryEvent {
    TelemetryEvent(
      timestamp: now.addingTimeInterval(offset), workspacePath: "/Users/me/app", kind: .mcp,
      title: "Host MCP · \(tool)", method: "tools/call", toolName: tool, durationMs: 10,
      ok: error == nil, errorMessage: error)
  }

  func dnsEvent(at offset: TimeInterval, host: String = "example.com") -> TelemetryEvent {
    TelemetryEvent(timestamp: now.addingTimeInterval(offset), kind: .dns, title: host, host: host, port: 53)
  }

  func encode(_ event: TelemetryEvent) throws -> Data {
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    return try encoder.encode(event) + Data("\n".utf8)
  }

  func appendRawEvents(_ events: [TelemetryEvent]) throws {
    try appendRaw(events.map(encode).reduce(Data(), +))
  }

  func appendRaw(_ data: Data) throws { try append(data, to: store.eventsFileURL) }

  private func append(_ data: Data, to file: URL) throws {
    let fm = FileManager.default
    try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    if !fm.fileExists(atPath: file.path) { fm.createFile(atPath: file.path, contents: nil) }
    let handle = try FileHandle(forWritingTo: file)
    defer { try? handle.close() }
    try handle.seekToEnd()
    try handle.write(contentsOf: data)
  }
}
