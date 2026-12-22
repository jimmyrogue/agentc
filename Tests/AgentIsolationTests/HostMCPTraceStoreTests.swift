import Foundation
import Testing

@testable import AgentIsolation

@Suite("HostMCPTraceStore")
struct HostMCPTraceStoreTests {
  private func makeTempStore() throws -> (HostMCPTraceStore, URL) {
    let dir = FileManager.default.temporaryDirectory
      .appendingPathComponent("agentc-host-mcp-trace-tests-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return (HostMCPTraceStore(baseDirectory: dir), dir)
  }

  @Test("Per-session append merges across sessions and supersedes running record by id")
  func mergeAndSupersede() throws {
    let (store, dir) = try makeTempStore()
    defer { try? FileManager.default.removeItem(at: dir) }

    let t0 = Date(timeIntervalSince1970: 1_700_000_000)
    let running = HostMCPTraceRecord(
      id: "call-1",
      sessionId: "sess-a",
      workspacePath: "/tmp/ws-alpha",
      workspaceName: "ws-alpha",
      pack: "git",
      toolName: "git_fetch",
      readOnly: true,
      argumentsJSON: "{\"remote\":\"origin\"}",
      approval: .autoReadOnly,
      status: .running,
      startedAt: t0
    )
    store.record(running)

    let blobPath = store.saveTextBlob(callId: "call-1", text: "From origin\n * branch main -> FETCH_HEAD")
    let done = HostMCPTraceRecord(
      id: "call-1",
      sessionId: "sess-a",
      workspacePath: "/tmp/ws-alpha",
      workspaceName: "ws-alpha",
      pack: "git",
      toolName: "git_fetch",
      readOnly: true,
      argumentsJSON: "{\"remote\":\"origin\"}",
      approval: .autoReadOnly,
      status: .ok,
      startedAt: t0,
      finishedAt: t0.addingTimeInterval(0.25),
      durationMs: 250,
      resultPreview: "From origin",
      resultBytes: 39,
      fullResultBlobPath: blobPath,
      resultMimeType: "text/plain"
    )
    store.record(done)

    let second = HostMCPTraceRecord(
      id: "call-2",
      sessionId: "sess-b",
      workspacePath: "/tmp/ws-beta",
      workspaceName: "ws-beta",
      pack: "xcode",
      toolName: "xcode_build",
      readOnly: false,
      argumentsJSON: "{\"scheme\":\"App\"}",
      approval: .deny,
      status: .denied,
      startedAt: t0.addingTimeInterval(5),
      finishedAt: t0.addingTimeInterval(5.1),
      durationMs: 100,
      errorMessage: "Denied by user"
    )
    store.record(second)

    let all = store.loadTraces()
    #expect(all.count == 2)
    #expect(all[0].id == "call-2")
    #expect(all[1].id == "call-1")
    #expect(all[1].status == .ok)
    #expect(all[1].durationMs == 250)
    #expect(store.readFullResultText(for: all[1]) == "From origin\n * branch main -> FETCH_HEAD")

    let onlyGit = store.loadTraces(.init(pack: "git"))
    #expect(onlyGit.map(\.id) == ["call-1"])

    let onlyDenied = store.loadTraces(.init(status: .denied))
    #expect(onlyDenied.map(\.id) == ["call-2"])

    let searchHit = store.loadTraces(.init(searchText: "App"))
    #expect(searchHit.map(\.id) == ["call-2"])

    // Workspace-scoped clear leaves the other workspace intact.
    store.clearTraces(workspacePath: "/tmp/ws-alpha")
    let afterClear = store.loadTraces()
    #expect(afterClear.map(\.id) == ["call-2"])
  }

  @Test("HostMCPSettings defaults to enabled with all four packs")
  func settingsDefaults() throws {
    let defaults = HostMCPSettings()
    #expect(defaults.effectiveEnabled == true)
    #expect(defaults.effectiveAutoApproveReadOnly == true)
    #expect(defaults.effectivePacks == [.git, .xcode, .device, .browser])

    let json = """
    {"agent":{"hostMCP":{"enabled":true,"packs":["git","browser"],"autoApproveReadOnly":false,"writeApprovalPolicy":"session"}}}
    """
    let decoded = try JSONDecoder().decode(ProjectSettings.self, from: Data(json.utf8))
    #expect(decoded.agent?.hostMCP?.effectivePacks == [.git, .browser])
    #expect(decoded.agent?.hostMCP?.effectiveAutoApproveReadOnly == false)
    #expect(decoded.agent?.hostMCP?.writeApprovalPolicy == "session")
  }

  @Test("Test harness isolates default telemetry directory and live-flow socket away from ~/.agentc")
  func testHarnessIsolatesDefaultTelemetry() {
    #expect(TelemetryStore.isRunningUnderTestHarness() == true)
    #expect(
      TelemetryStore.isRunningUnderTestHarness(
        environment: [:],
        arguments: ["/Applications/agentc.app/Contents/MacOS/agentc"],
        bundlePath: "/Applications/agentc.app"
      ) == false)

    let homeTelemetry = FileManager.default.homeDirectoryForCurrentUser
      .appendingPathComponent(".agentc/telemetry", isDirectory: true)
      .standardizedFileURL.path
    let resolvedDir = TelemetryStore.defaultTelemetryDirectory().standardizedFileURL.path
    #expect(resolvedDir != homeTelemetry)
    #expect(resolvedDir.hasPrefix("/tmp/agentc-test-telemetry-"))

    let socketPath = LiveFlowSocketConfig.defaultSocketPath()
    #expect(!socketPath.hasPrefix(homeTelemetry))
    #expect(socketPath.utf8.count < 100)
  }
}
