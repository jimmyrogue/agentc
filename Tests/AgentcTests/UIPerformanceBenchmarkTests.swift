import AgentIsolation
import Foundation
import Testing

@testable import agentc

@Suite("UI & Telemetry Performance Benchmarks", .serialized)
struct UIPerformanceBenchmarkTests {

  private static func ms(_ d: Duration) -> Double {
    Double(d.components.seconds) * 1000.0 + Double(d.components.attoseconds) / 1e15
  }

  private static func stats(_ samples: [Double]) -> (median: Double, min: Double, max: Double) {
    let s = samples.sorted()
    guard !s.isEmpty else { return (0, 0, 0) }
    return (s[s.count / 2], s.first!, s.last!)
  }

  @Test("Measures cold & incremental UITelemetry snapshot, VM process metrics, and profile inspection")
  func benchmarkCoreUIPipelines() throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory
      .appendingPathComponent("agentc-ui-bench-\(UUID().uuidString.prefix(8))", isDirectory: true)
    let workspaceDir = root.appendingPathComponent("demo-project", isDirectory: true)
    let profilesDir = root.appendingPathComponent("profiles", isDirectory: true)
    let configsDir = root.appendingPathComponent("configs", isDirectory: true)
    let telemetryDir = root.appendingPathComponent("telemetry", isDirectory: true)
    let claudeDir = profilesDir.appendingPathComponent("default/home/.claude/projects/demo-project", isDirectory: true)
    let npmCacheDir = profilesDir.appendingPathComponent("default/home/.npm/_cacache", isDirectory: true)

    for dir in [workspaceDir, profilesDir, configsDir, telemetryDir, claudeDir, npmCacheDir] {
      try fm.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    defer { try? fm.removeItem(at: root) }

    let claudeCreds = profilesDir.appendingPathComponent("default/home/.claude/.credentials.json")
    try Data(#"{"claudeAiOauth":{"accessToken":"tok"}}"#.utf8).write(to: claudeCreds)
    let tinyBlob = Data("cached-pkg-meta".utf8)
    for bucket in 0..<25 {
      let sub = npmCacheDir.appendingPathComponent("b\(bucket)", isDirectory: true)
      try fm.createDirectory(at: sub, withIntermediateDirectories: true)
      for item in 0..<100 {
        try tinyBlob.write(to: sub.appendingPathComponent("f\(item).json"))
      }
    }

    let nowISO = ISO8601DateFormatter().string(from: Date())
    var sessionFiles: [URL] = []
    for fIdx in 0..<40 {
      var lines: [String] = []
      lines.reserveCapacity(200)
      for lIdx in 0..<200 {
        let msgId = "msg_\(fIdx)_\(lIdx)"
        lines.append(
          #"{"timestamp":"\#(nowISO)","cwd":"\#(workspaceDir.path)","type":"assistant","message":{"id":"\#(msgId)","model":"claude-sonnet-4-6","usage":{"input_tokens":140,"output_tokens":55,"cache_read_input_tokens":420,"cache_creation_input_tokens":20},"content":[{"type":"tool_use","id":"tu_\#(fIdx)_\#(lIdx)","name":"Read","input":{"file_path":"/workspace/demo-project/Sources/File\#(lIdx).swift"}}]}}"#
        )
      }
      let fileURL = claudeDir.appendingPathComponent("session-\(fIdx).jsonl")
      try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: fileURL)
      sessionFiles.append(fileURL)
    }

    var otelLines: [String] = []
    for idx in 0..<50 {
      otelLines.append(
        #"{"path":"/v1/logs","payload":{"resourceLogs":[{"scopeLogs":[{"logRecords":[{"attributes":[{"key":"event.name","value":{"stringValue":"claude_code.api_request"}},{"key":"seq","value":{"stringValue":"\#(idx)"}}],"body":{"stringValue":"claude_code.api_request"}}]}]}]},"sessionId":"s1","ts":"\#(nowISO)","workspacePath":"\#(workspaceDir.path)"}"#
      )
    }
    try Data((otelLines.joined(separator: "\n") + "\n").utf8)
      .write(to: telemetryDir.appendingPathComponent("otel-raw.jsonl"))

    let store = TelemetryStore(baseDirectory: telemetryDir)
    let clock = ContinuousClock()

    var coldSamples: [Double] = []
    for _ in 0..<5 {
      UITelemetry.invalidateSnapshotCache()
      var snap: MonitorResponse?
      let d = clock.measure {
        snap = UITelemetry.buildSnapshot(
          profilesDir: profilesDir,
          store: store,
          window: "24h",
          workspaceFilter: nil
        )
      }
      let unwrapped = try #require(snap)
      #expect(unwrapped.totals.toolCalls == 8000)
      #expect(unwrapped.otelRecords.count == 50)
      coldSamples.append(Self.ms(d))
    }

    let activeFile = sessionFiles[0]
    let appendHandle = try FileHandle(forWritingTo: activeFile)
    defer { try? appendHandle.close() }
    try appendHandle.seekToEnd()

    var incrementalSamples: [Double] = []
    for tick in 1...7 {
      var deltaLines: [String] = []
      for j in 0..<10 {
        let msgId = "live_\(tick)_\(j)"
        deltaLines.append(
          #"{"timestamp":"\#(nowISO)","cwd":"\#(workspaceDir.path)","type":"assistant","message":{"id":"\#(msgId)","model":"claude-sonnet-4-6","usage":{"input_tokens":100,"output_tokens":40,"cache_read_input_tokens":300,"cache_creation_input_tokens":0},"content":[{"type":"tool_use","id":"ltu_\#(tick)_\#(j)","name":"Bash","input":{"command":"swift test --filter Run\#(tick)"}}]}}"#
        )
      }
      try appendHandle.write(contentsOf: Data((deltaLines.joined(separator: "\n") + "\n").utf8))

      var snap: MonitorResponse?
      let d = clock.measure {
        snap = UITelemetry.buildSnapshot(
          profilesDir: profilesDir,
          store: store,
          window: "24h",
          workspaceFilter: nil
        )
      }
      let unwrapped = try #require(snap)
      #expect(unwrapped.totals.toolCalls == 8000 + tick * 10)
      incrementalSamples.append(Self.ms(d))
    }

    let selfPID = getpid()
    var vmMetricSamples: [Double] = []
    for _ in 0..<9 {
      var metrics: [Int32: VMProcessMetrics] = [:]
      let d = clock.measure {
        metrics = VMRuntimeSnapshotBuilder.sampleProcessMetrics(pids: [selfPID])
      }
      #expect((metrics[selfPID]?.memoryMB ?? 0) > 1.0)
      vmMetricSamples.append(Self.ms(d))
    }

    let uiService = UIService(
      config: UIServiceConfig(
        workspace: workspaceDir,
        hasExplicitWorkspace: true,
        profilesDir: profilesDir,
        configurationsDir: configsDir,
        runtime: .docker,
        dockerEndpoint: nil,
        storagePath: nil,
        uiStateFile: root.appendingPathComponent("ui-state.json"),
        telemetryStore: store,
        proxyConfigFile: root.appendingPathComponent("proxy.json")
      )
    )
    var profileSamples: [Double] = []
    for _ in 0..<7 {
      var listed: ProfilesResponse?
      let d = clock.measure {
        listed = try? uiService.listProfiles()
      }
      let unwrapped = try #require(listed)
      #expect(unwrapped.profiles.count == 1)
      #expect(unwrapped.profiles.first?.loggedInAgents.contains("Claude") == true)
      profileSamples.append(Self.ms(d))
    }

    let coldStat = Self.stats(coldSamples)
    let incStat = Self.stats(incrementalSamples)
    let vmStat = Self.stats(vmMetricSamples)
    let profStat = Self.stats(profileSamples)

    print(
      String(
        format:
          """
          [UI-PERF-BENCH]
            telemetry_cold_8k_lines_ms: median=%.3f range=[%.3f..%.3f] n=%d
            telemetry_incremental_append10_ms: median=%.3f range=[%.3f..%.3f] n=%d
            vm_process_metrics_sample_ms: median=%.3f range=[%.3f..%.3f] n=%d
            profile_list_2500_files_ms: median=%.3f range=[%.3f..%.3f] n=%d
          """,
        coldStat.median, coldStat.min, coldStat.max, coldSamples.count,
        incStat.median, incStat.min, incStat.max, incrementalSamples.count,
        vmStat.median, vmStat.min, vmStat.max, vmMetricSamples.count,
        profStat.median, profStat.min, profStat.max, profileSamples.count
      )
    )
  }
}
