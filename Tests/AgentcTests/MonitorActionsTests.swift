import Foundation
import Testing

@testable import agentc

@Suite("Incremental Agent Action & Command Scanner")
struct MonitorActionsTests {

  @Test("Extracts Claude Bash, Read, Edit, Grep, MCP actions and incrementally appends + links errors")
  func claudeIncrementalExtractionAndErrorLinking() throws {
    UITelemetry.invalidateActionFileCache()

    let root = FileManager.default.temporaryDirectory
      .appendingPathComponent("agentc-actions-test-\(UUID().uuidString.prefix(8))", isDirectory: true)
    let projDir = root.appendingPathComponent("-workspace-Time_sentinel_monorepo-f52001293f", isDirectory: true)
    try FileManager.default.createDirectory(at: projDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }

    let file = projDir.appendingPathComponent("session-1.jsonl")
    let initialLines = """
    {"timestamp":"2026-12-19T02:00:01Z","cwd":"/workspace/Time_sentinel_monorepo-f52001293f/Time_sentinel_iOS","message":{"content":[{"type":"tool_use","id":"tu-1","name":"Bash","input":{"command":"cd /workspace/Time_sentinel_monorepo-f52001293f && grep -rln dismissRestReminder .","description":"Search rest reminder"}},{"type":"tool_use","id":"tu-2","name":"Read","input":{"file_path":"/workspace/Time_sentinel_monorepo-f52001293f/Features/FocusTimerView.swift","offset":10,"limit":40}},{"type":"tool_use","id":"tu-3","name":"Edit","input":{"file_path":"/workspace/Time_sentinel_monorepo-f52001293f/Features/FocusTimerView.swift","old_string":"a\\nb","new_string":"a\\nb\\nc"}},{"type":"tool_use","id":"tu-4","name":"Grep","input":{"pattern":"awaitingDecision","path":"/workspace/Time_sentinel_monorepo-f52001293f/Features"}},{"type":"tool_use","id":"tu-5","name":"mcp__xcode__BuildProject","input":{"tabIdentifier":"w1"}}]}}
    """ + "\n"
    try Data(initialLines.utf8).write(to: file)

    // Initial scan (with workspace filter matching hashed container mount)
    let firstPass = UITelemetry.collectActionsFromFiles(
      claudeFiles: [file],
      codexFiles: [],
      agyFiles: [],
      copilotFiles: [],
      sinceDate: nil,
      workspaceFilter: "/Users/jimmy/Desktop/HTX/Time_sentinel_monorepo"
    )
    #expect(firstPass.count == 5)

    let bash = try #require(firstPass.first(where: { $0.tool == "Bash" }))
    #expect(bash.category == "shell")
    #expect(bash.detail?.contains("grep -rln dismissRestReminder") == true)
    #expect(bash.note == "Search rest reminder")
    #expect(bash.workspace == "Time_sentinel_monorepo")
    #expect(bash.ok == true)

    let read = try #require(firstPass.first(where: { $0.tool == "Read" }))
    #expect(read.category == "file")
    #expect(read.summary.contains("FocusTimerView.swift (L10-49)"))

    let edit = try #require(firstPass.first(where: { $0.tool == "Edit" }))
    #expect(edit.note == "-2 / +3 lines")

    let grep = try #require(firstPass.first(where: { $0.tool == "Grep" }))
    #expect(grep.category == "search")
    #expect(grep.summary.contains("awaitingDecision"))

    let mcp = try #require(firstPass.first(where: { $0.category == "mcp" }))
    #expect(mcp.tool == "xcode")
    #expect(mcp.summary == "xcode · BuildProject")

    // Append a tool_result error for tu-1 AND a new Bash command; verify incremental read links tu-1!
    let appended = """
    {"timestamp":"2026-12-19T02:00:05Z","cwd":"/workspace/Time_sentinel_monorepo-f52001293f/Time_sentinel_iOS","message":{"content":[{"type":"tool_result","tool_use_id":"tu-1","is_error":true,"content":"Exit code 1: no matches"}]}}
    {"timestamp":"2026-12-19T02:00:08Z","cwd":"/workspace/Time_sentinel_monorepo-f52001293f/Time_sentinel_iOS","message":{"content":[{"type":"tool_use","id":"tu-6","name":"Bash","input":{"command":"swift test --filter LiveFlowTests"}}]}}
    """ + "\n"
    let handle = try FileHandle(forWritingTo: file)
    try handle.seekToEnd()
    try handle.write(contentsOf: Data(appended.utf8))
    try handle.close()

    let secondPass = UITelemetry.collectActionsFromFiles(
      claudeFiles: [file],
      codexFiles: [],
      agyFiles: [],
      copilotFiles: [],
      sinceDate: nil,
      workspaceFilter: "/Users/jimmy/Desktop/HTX/Time_sentinel_monorepo"
    )
    #expect(secondPass.count == 6)
    #expect(secondPass.first?.summary == "swift test --filter LiveFlowTests")

    let updatedBash = try #require(secondPass.first(where: { $0.id.hasSuffix("tu-1") }))
    #expect(updatedBash.ok == false)
    #expect(updatedBash.errorPreview?.contains("Exit code 1") == true)
  }

  @Test("Extracts Codex exec_command, apply_patch, and links non-zero exit output")
  func codexExtractionAndFailureDetection() throws {
    UITelemetry.invalidateActionFileCache()

    let root = FileManager.default.temporaryDirectory
      .appendingPathComponent("agentc-codex-actions-\(UUID().uuidString.prefix(8))", isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }

    let file = root.appendingPathComponent("codex-session.jsonl")
    let lines = """
    {"timestamp":"2026-12-19T02:10:00Z","type":"session_meta","payload":{"cwd":"/workspace/agentc"}}
    {"timestamp":"2026-12-19T02:10:01Z","type":"response_item","payload":{"type":"function_call","call_id":"call-1","name":"exec_command","arguments":"{\\"cmd\\":\\"swift build\\",\\"workdir\\":\\"/workspace/agentc\\"}"}}
    {"timestamp":"2026-12-19T02:10:03Z","type":"response_item","payload":{"type":"function_call_output","call_id":"call-1","output":"Process exited with code 1\\nerror: build failed"}}
    {"timestamp":"2026-12-19T02:10:04Z","type":"response_item","payload":{"type":"custom_tool_call","call_id":"call-2","name":"apply_patch","input":"*** Begin Patch\\n*** Update File: Sources/App.swift\\n*** End Patch"}}
    """ + "\n"
    try Data(lines.utf8).write(to: file)

    let items = UITelemetry.collectActionsFromFiles(
      claudeFiles: [],
      codexFiles: [file],
      agyFiles: [],
      copilotFiles: [],
      sinceDate: nil,
      workspaceFilter: nil
    )
    #expect(items.count == 2)

    let patch = try #require(items.first(where: { $0.tool == "apply_patch" }))
    #expect(patch.category == "file")
    #expect(patch.summary == "Sources/App.swift")
    #expect(patch.ok == true)

    let exec = try #require(items.first(where: { $0.tool == "exec_command" }))
    #expect(exec.category == "shell")
    #expect(exec.summary == "swift build")
    #expect(exec.ok == false)
    #expect(exec.errorPreview?.contains("Exit 1") == true)
  }
}
