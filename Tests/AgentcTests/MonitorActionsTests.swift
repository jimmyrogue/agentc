import AgentIsolation
import Foundation
import Testing
#if os(macOS) && canImport(AppKit) && canImport(SwiftUI)
  import AppKit
  import SwiftUI
#endif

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

  @Test("Deduplicates Claude api-request-blob echoed tool_use IDs and keeps domain/OTel UI IDs strictly unique")
  func deduplicatesBlobEchoesAndPreservesUniqueMonitorRowIDs() async throws {
    UITelemetry.invalidateSnapshotCache()

    let root = FileManager.default.temporaryDirectory
      .appendingPathComponent("agentc-monitor-ids-\(UUID().uuidString.prefix(8))", isDirectory: true)
    let profilesDir = root.appendingPathComponent("profiles", isDirectory: true)
    let claudeProj = profilesDir
      .appendingPathComponent("default/home/.claude/projects/-workspace-app-1234", isDirectory: true)
    let telemetryDir = root.appendingPathComponent("telemetry", isDirectory: true)
    try FileManager.default.createDirectory(at: claudeProj, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: telemetryDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }

    let claudeFile = claudeProj.appendingPathComponent("s1.jsonl")
    let nowISO = FastISO8601.formatBasic(Date())
    let transcript = """
    {"timestamp":"\(nowISO)","type":"assistant","cwd":"/workspace/app-1234","message":{"id":"msg_1","model":"claude-sonnet-4-5","content":[{"type":"tool_use","id":"toolu_dup1","name":"Bash","input":{"command":"pytest"}}]}}
    {"timestamp":"\(nowISO)","type":"api-request-blob","message":{"role":"assistant","content":[{"type":"tool_use","id":"toolu_dup1","name":"Bash","input":{"command":"pytest"}}]}}
    {"timestamp":"\(nowISO)","type":"user","cwd":"/workspace/app-1234","message":{"content":[{"type":"tool_result","tool_use_id":"toolu_dup1","is_error":true,"content":"Exit code 1: failed"}]}}
    {"timestamp":"\(nowISO)","type":"api-request-blob","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"toolu_dup1","is_error":true,"content":"Exit code 1: failed"}]}}
    """ + "\n"
    try Data(transcript.utf8).write(to: claudeFile)

    let store = TelemetryStore(baseDirectory: telemetryDir)
    for host in ["api.anthropic.com", "files.pythonhosted.org", "pypi.org", "registry.npmjs.org"] {
      store.recordEvent(
        TelemetryEvent(
          workspacePath: "/workspace/app-1234",
          kind: .dns,
          title: host,
          detail: "DMIT-Hy2 → 🇺🇸 落地-ISP",
          host: host,
          port: 53,
          ok: true
        )
      )
      store.recordEvent(
        TelemetryEvent(
          workspacePath: "/workspace/app-1234",
          kind: .network,
          title: "\(host):443",
          detail: "DMIT-Hy2 → 🇺🇸 落地-ISP",
          host: host,
          port: 443,
          method: "TCP",
          bytes: 4096,
          ok: true
        )
      )
    }

    let identicalOTelLine = #"{"ts":"\#(nowISO)","path":"/v1/metrics","payload":{"resourceMetrics":[]}}"#
    try Data((identicalOTelLine + "\n" + identicalOTelLine + "\n").utf8)
      .write(to: telemetryDir.appendingPathComponent("otel-raw.jsonl"))

    let snapshot = UITelemetry.buildSnapshot(
      profilesDir: profilesDir,
      store: store,
      window: "24h",
      workspaceFilter: nil
    )

    // 4 hosts * 2 kinds (dns + network:443) = 8 distinct domain rows with 8 distinct IDs
    #expect(snapshot.domains.count == 8)
    let domainIDs = Set(snapshot.domains.map(\.id))
    #expect(domainIDs.count == 8)

    // api-request-blob echoed tool_use / tool_result must not duplicate actions or tool counts
    #expect(snapshot.actions.count == 1)
    #expect(snapshot.actions.first?.ok == false)
    #expect(snapshot.totals.toolCalls == 1)
    #expect(snapshot.totals.errorCount == 1)

    // Identical OTel lines share content hash id for mark storage, but have unique SwiftUI uiIDs
    #expect(snapshot.otelRecords.count == 2)
    #expect(snapshot.otelRecords[0].id == snapshot.otelRecords[1].id)
    #expect(Set(snapshot.otelRecords.map(\.uiID)).count == 2)

    #if os(macOS) && canImport(AppKit) && canImport(SwiftUI)
      await MainActor.run {
        let config = UIServiceConfig(
          workspace: root.appendingPathComponent("ws", isDirectory: true),
          hasExplicitWorkspace: false,
          profilesDir: profilesDir,
          configurationsDir: root.appendingPathComponent("configs", isDirectory: true),
          runtime: .docker,
          dockerEndpoint: nil,
          storagePath: nil,
          uiStateFile: root.appendingPathComponent("ui-state.json"),
          telemetryStore: store,
          proxyConfigFile: root.appendingPathComponent("proxy.json")
        )
        let model = NativeAppModel(service: UIService(config: config))
        model.monitorData = snapshot
        model.monitorTab = .usage

        let hosting = NSHostingView(rootView: NativeMonitorView(model: model))
        hosting.frame = NSRect(x: 0, y: 0, width: 820, height: 1100)
        hosting.layoutSubtreeIfNeeded()
        #expect(hosting.bounds.width == 820)
        if let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) {
          hosting.cacheDisplay(in: hosting.bounds, to: rep)
          let png = rep.representation(using: .png, properties: [:])
          #expect((png?.count ?? 0) > 2048)
        }
      }
    #endif
  }
}
