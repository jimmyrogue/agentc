import AgentIsolation
import Foundation
import Synchronization
import Testing
@testable import agentc

@Suite("Live Flow Streaming, Store, Privacy Mask, and Replay")
struct LiveFlowTests {

  @Test("LiveFlowServer and LiveFlowClient stream NDJSON events over Unix Domain Socket")
  func unixDomainSocketRoundTrip() async throws {
    let sockPath = FileManager.default.temporaryDirectory
      .appendingPathComponent("agentc-live-test-\(UUID().uuidString.prefix(8)).sock").path
    defer { _ = unlink(sockPath) }

    let received = Mutex<[LiveFlowEvent]>([])
    let server = LiveFlowServer(socketPath: sockPath) { event in
      received.withLock { $0.append(event) }
    }
    try server.start()
    defer { server.stop() }

    let client = LiveFlowClient(socketPath: sockPath, reconnectCooldown: .milliseconds(50))
    defer { client.closeConnection() }

    let e1 = LiveFlowEvent(
      id: "net-1",
      sessionId: "sess-1",
      workspaceName: "demo",
      channel: .network,
      phase: .forwarding,
      title: "api.anthropic.com:443",
      subtitle: "TLS · DMIT-Hy2 → 🇺🇸 落地-ISP",
      targetKey: "net:api.anthropic.com",
      targetLabel: "api.anthropic.com",
      hops: [
        .init(id: "transit:DMIT-Hy2", label: "DMIT-Hy2", role: "transit"),
        .init(id: "landing:🇺🇸 落地-ISP", label: "🇺🇸 落地-ISP", role: "landing"),
        .init(id: "net:api.anthropic.com", label: "api.anthropic.com:443", role: "target"),
      ],
      bytesUp: 1200
    )
    let e2 = LiveFlowEvent(
      id: "net-1",
      sessionId: "sess-1",
      workspaceName: "demo",
      channel: .network,
      phase: .done,
      title: "api.anthropic.com:443",
      targetKey: "net:api.anthropic.com",
      targetLabel: "api.anthropic.com",
      bytesUp: 1200,
      bytesDown: 8400,
      ttftMs: 210,
      durationMs: 450
    )

    client.emit(e1)
    client.emit(e2)

    let deadline = Date().addingTimeInterval(2.0)
    while Date() < deadline {
      if received.withLock({ $0.count }) >= 2 { break }
      try? await Task.sleep(for: .milliseconds(25))
    }

    let items = received.withLock { $0 }
    #expect(items.count == 2)
    #expect(items[0].id == "net-1")
    #expect(items[0].phase == .forwarding)
    #expect(items[1].phase == .done)
    #expect(items[1].bytesDown == 8400)
    #expect(items[1].ttftMs == 210)
  }

  @Test("LiveFlowClient backs off silently without throwing when GUI socket is absent")
  func clientBacksOffWhenServerAbsent() {
    let missingPath = FileManager.default.temporaryDirectory
      .appendingPathComponent("agentc-absent-\(UUID().uuidString.prefix(8)).sock").path
    let client = LiveFlowClient(socketPath: missingPath, reconnectCooldown: .seconds(5))
    let event = LiveFlowEvent(
      id: "dns-1",
      channel: .dns,
      phase: .done,
      title: "example.com",
      targetKey: "dns:cache",
      targetLabel: "DNS Cache",
      cacheHit: true
    )
    // Repeated emits must never block or crash when socket does not exist.
    for _ in 0..<20 {
      client.emit(event)
    }
    client.closeConnection()
  }

  @Test("LiveFlowStore merges phases, tracks told() focus stability, and counts NAT/cache/issues")
  func storeMergesLifecycleAndBuildsSnapshot() {
    var store = LiveFlowStore(maxRecords: 20)
    let t0 = Date(timeIntervalSince1970: 1_700_000_000)

    // Flow 1: Network request forwarding -> responding -> done
    store.ingest(
      LiveFlowEvent(
        id: "net-a",
        timestamp: t0,
        sessionId: "s1",
        workspaceName: "app",
        channel: .network,
        phase: .forwarding,
        title: "api.anthropic.com:443",
        targetKey: "net:api.anthropic.com",
        targetLabel: "api.anthropic.com",
        bytesUp: 512
      )
    )
    let snap1 = store.buildSnapshot(now: t0.addingTimeInterval(0.1))
    #expect(snap1.activeCount == 1)
    #expect(snap1.focusedRecord?.id == "net-a")
    #expect(snap1.animatingRecords.count == 1)

    // Flow 2 starts while Flow 1 is still active: told() stability keeps focus on Flow 1!
    store.ingest(
      LiveFlowEvent(
        id: "mcp-b",
        timestamp: t0.addingTimeInterval(0.2),
        sessionId: "s1",
        workspaceName: "app",
        channel: .mcp,
        phase: .forwarding,
        title: "BuildProject",
        targetKey: "mcp:127.0.0.1:3425",
        targetLabel: "MCP 127.0.0.1:3425",
        pathRewritesIn: 2
      )
    )
    let snap2 = store.buildSnapshot(now: t0.addingTimeInterval(0.3))
    #expect(snap2.activeCount == 2)
    #expect(snap2.focusedRecord?.id == "net-a")

    // Flow 1 completes, Flow 3 is DNS cache hit, Flow 4 is HostBridge blocked
    store.ingest(
      LiveFlowEvent(
        id: "net-a",
        timestamp: t0.addingTimeInterval(0.5),
        sessionId: "s1",
        workspaceName: "app",
        channel: .network,
        phase: .done,
        title: "api.anthropic.com:443",
        targetKey: "net:api.anthropic.com",
        targetLabel: "api.anthropic.com",
        bytesUp: 512,
        bytesDown: 4096,
        ttftMs: 180,
        durationMs: 500
      )
    )
    store.ingest(
      LiveFlowEvent(
        id: "dns-c",
        timestamp: t0.addingTimeInterval(0.6),
        sessionId: "s1",
        workspaceName: "app",
        channel: .dns,
        phase: .done,
        title: "api.anthropic.com",
        targetKey: "dns:cache",
        targetLabel: "DNS Cache",
        durationMs: 0,
        cacheHit: true
      )
    )
    store.ingest(
      LiveFlowEvent(
        id: "hb-d",
        timestamp: t0.addingTimeInterval(0.7),
        sessionId: "s1",
        workspaceName: "app",
        channel: .hostBridge,
        phase: .blocked,
        title: "rm",
        targetKey: "hb:rm",
        targetLabel: "host: rm",
        errorMessage: "Denied by user"
      )
    )

    // After return animation window expires for finished flows, only active mcp-b animates
    let snap3 = store.buildSnapshot(now: t0.addingTimeInterval(5.0))
    #expect(snap3.totalRequests == 4)
    #expect(snap3.activeCount == 1)
    #expect(snap3.natAndCacheCount == 3)  // 2 PathNAT in + 1 DNS cache hit
    #expect(snap3.issueCount == 1)  // hb-d blocked
    #expect(snap3.animatingRecords.map(\.id) == ["mcp-b"])

    // Pinning overrides focus
    let snapPinned = store.buildSnapshot(pinnedID: "hb-d", now: t0.addingTimeInterval(5.0))
    #expect(snapPinned.focusedRecord?.id == "hb-d")
  }

  @Test("LiveFlowPrivacyMask redacts domains, IPv4 addresses, and host home paths")
  func privacyMaskRedactsSensitiveText() {
    #expect(LiveFlowPrivacyMask.maskDomain("api.anthropic.com:443") == "ap***.com:443")
    #expect(LiveFlowPrivacyMask.maskDomain("DNS Cache") == "DNS Cache")
    #expect(LiveFlowPrivacyMask.maskDomain("DoH 443") == "DoH 443")
    #expect(
      LiveFlowPrivacyMask.maskText("Connected 161.77.142.178 from /Users/alice/work")
        == "Connected •••.•••.•••.••• from /Users/•••/work"
    )
  }

  @Test("LiveFlowReplayPlan compresses quiet gaps and synthesizes ghost phases")
  func replayPlanCompressesQuietGaps() throws {
    let t0 = Date(timeIntervalSince1970: 1_700_000_000)
    var store = LiveFlowStore()
    store.ingest(
      LiveFlowEvent(
        id: "r1", timestamp: t0, channel: .network, phase: .forwarding,
        title: "a.example:443", targetKey: "net:a", targetLabel: "a.example"))
    store.ingest(
      LiveFlowEvent(
        id: "r1", timestamp: t0.addingTimeInterval(0.4), channel: .network, phase: .responding,
        title: "a.example:443", targetKey: "net:a", targetLabel: "a.example", bytesDown: 1000))
    store.ingest(
      LiveFlowEvent(
        id: "r1", timestamp: t0.addingTimeInterval(1.0), channel: .network, phase: .done,
        title: "a.example:443", targetKey: "net:a", targetLabel: "a.example", bytesDown: 2000))
    // Second request 120 seconds later -> gap must be compressed to <= 1.6s!
    store.ingest(
      LiveFlowEvent(
        id: "r2", timestamp: t0.addingTimeInterval(120.0), channel: .dns, phase: .done,
        title: "b.example", targetKey: "dns:cache", targetLabel: "DNS Cache", cacheHit: true))

    let snap = store.buildSnapshot(now: t0.addingTimeInterval(130))
    let plan = try #require(LiveFlowReplayPlan.build(from: snap.records))
    #expect(plan.items.count == 2)
    #expect(plan.totalVirtualDuration < 10.0)

    let earlyGhosts = plan.ghostRecords(at: 0.1, now: t0)
    #expect(earlyGhosts.count == 1)
    #expect(earlyGhosts[0].phase == .forwarding)

    let lateGhosts = plan.ghostRecords(at: plan.totalVirtualDuration, now: t0)
    #expect(lateGhosts.count == 2)
    #expect(lateGhosts.allSatisfy { !$0.isActive })
  }

  @Test("LiveFlowHostExecInfo clamps arguments safely and quotes shell command lines")
  func hostExecClampingAndFormatting() {
    let clampedCount = LiveFlowHostExecInfo.clampedArguments(
      (0..<10).map { "arg\($0)" },
      maxCount: 4,
      maxTotalBytes: 1024
    )
    #expect(clampedCount.arguments == ["arg0", "arg1", "arg2", "arg3"])
    #expect(clampedCount.truncated)

    let clampedUTF8 = LiveFlowHostExecInfo.clampedArguments(
      ["ok", "你好世界"],
      maxCount: 10,
      maxTotalBytes: 8  // "ok"(2) + 2 chinese chars (6) = 8 bytes
    )
    #expect(clampedUTF8.arguments == ["ok", "你好"])
    #expect(clampedUTF8.truncated)

    let info = LiveFlowHostExecInfo(
      command: "xcrun",
      arguments: ["simctl", "launch", "booted", "my app", "it's", ""],
      argumentsTruncated: false
    )
    #expect(info.formattedArguments == "simctl launch booted 'my app' 'it'\\''s' ''")
    #expect(info.formattedCommandLine == "xcrun simctl launch booted 'my app' 'it'\\''s' ''")

    let truncatedInfo = LiveFlowHostExecInfo(
      command: "git",
      arguments: ["status", "-s"],
      argumentsTruncated: true
    )
    #expect(truncatedInfo.formattedCommandLine == "git status -s …")
  }

  @Test("LiveFlowStore merges hostExec metadata across phases without regressing fields")
  func storeMergesHostExecAcrossPhases() {
    var store = LiveFlowStore()
    let t0 = Date(timeIntervalSince1970: 1_700_000_000)

    store.ingest(
      LiveFlowEvent(
        id: "hb-1",
        timestamp: t0,
        sessionId: "s1",
        workspaceName: "demo",
        channel: .hostBridge,
        phase: .started,
        title: "xcrun",
        targetKey: "hb:xcrun",
        targetLabel: "host: xcrun",
        hostExec: LiveFlowHostExecInfo(
          command: "xcrun",
          arguments: ["simctl", "list", "/workspace/app"],
          cwd: "ios",
          hostPath: "/usr/bin/xcrun",
          reason: "Inspect simulators"
        )
      )
    )

    store.ingest(
      LiveFlowEvent(
        id: "hb-1",
        timestamp: t0.addingTimeInterval(0.3),
        sessionId: "s1",
        workspaceName: "demo",
        channel: .hostBridge,
        phase: .done,
        title: "xcrun",
        targetKey: "hb:xcrun",
        targetLabel: "host: xcrun",
        pathRewritesIn: 1,
        statusCode: 0,
        hostExec: LiveFlowHostExecInfo(
          command: "xcrun",
          arguments: ["simctl", "list", "/workspace/app"],
          authorization: "once",
          pathRewrites: [
            LiveFlowPathRewrite(from: "/workspace/app", to: "/Users/alice/app")
          ]
        )
      )
    )

    let snap = store.buildSnapshot(now: t0.addingTimeInterval(1.0))
    let rec = snap.records.first
    #expect(rec?.hostExec?.command == "xcrun")
    #expect(rec?.hostExec?.cwd == "ios")
    #expect(rec?.hostExec?.hostPath == "/usr/bin/xcrun")
    #expect(rec?.hostExec?.reason == "Inspect simulators")
    #expect(rec?.hostExec?.authorization == "once")
    #expect(rec?.hostExec?.pathRewrites.count == 1)
    #expect(rec?.hostExec?.pathRewrites.first?.to == "/Users/alice/app")
    #expect(rec?.hostDisplayCommand == "xcrun simctl list /workspace/app")

    // Legacy event with empty detail string must fall back to title, never blank
    store.ingest(
      LiveFlowEvent(
        id: "hb-legacy-empty",
        timestamp: t0.addingTimeInterval(0.4),
        channel: .hostBridge,
        phase: .done,
        title: "cat",
        targetKey: "hb:cat",
        targetLabel: "host: cat",
        detail: ""
      )
    )
    store.ingest(
      LiveFlowEvent(
        id: "hb-legacy-args",
        timestamp: t0.addingTimeInterval(0.5),
        channel: .hostBridge,
        phase: .done,
        title: "xcrun",
        targetKey: "hb:xcrun",
        targetLabel: "host: xcrun",
        detail: "simctl list"
      )
    )
    let snapLegacy = store.buildSnapshot(now: t0.addingTimeInterval(1.0))
    #expect(snapLegacy.records.first(where: { $0.id == "hb-legacy-empty" })?.hostDisplayCommand == "cat")
    #expect(snapLegacy.records.first(where: { $0.id == "hb-legacy-args" })?.hostDisplayCommand == "xcrun simctl list")
  }
}
