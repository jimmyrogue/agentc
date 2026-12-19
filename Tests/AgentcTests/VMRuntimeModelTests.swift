import AgentIsolation
import Foundation
import Testing

@testable import agentc

@Suite("VM Runtime Snapshot & Stale Detection")
struct VMRuntimeModelTests {

  @Test("parsePSMetricsOutput parses BSD ps output into CPU% and RSS MB")
  func parsePSMetrics() {
    let raw = """
       1234   2.5  131072
       5678  14.0   65536
       badline
    """
    let metrics = VMRuntimeSnapshotBuilder.parsePSMetricsOutput(raw)
    #expect(metrics.count == 2)
    #expect(metrics[1234]?.cpuPercent == 2.5)
    #expect(metrics[1234]?.memoryMB == 128.0)
    #expect(metrics[5678]?.cpuPercent == 14.0)
    #expect(metrics[5678]?.memoryMB == 64.0)
  }

  @Test("detectStaleReason prioritizes app binary, bootstrap, and proxy config updates")
  func staleDetection() {
    let t0 = Date(timeIntervalSince1970: 1_700_000_000)

    // Within 2s grace window -> fresh
    #expect(
      VMRuntimeSnapshotBuilder.detectStaleReason(
        startedAt: t0,
        appBinaryModifiedAt: t0.addingTimeInterval(1.5),
        bootstrapModifiedAt: t0.addingTimeInterval(-10),
        proxyConfigModifiedAt: t0.addingTimeInterval(-5)
      ) == nil
    )

    // App updated after VM boot
    #expect(
      VMRuntimeSnapshotBuilder.detectStaleReason(
        startedAt: t0,
        appBinaryModifiedAt: t0.addingTimeInterval(30),
        bootstrapModifiedAt: t0.addingTimeInterval(60),
        proxyConfigModifiedAt: t0.addingTimeInterval(90)
      ) == .appBinaryUpdated
    )

    // Only bootstrap updated
    #expect(
      VMRuntimeSnapshotBuilder.detectStaleReason(
        startedAt: t0,
        appBinaryModifiedAt: t0.addingTimeInterval(-100),
        bootstrapModifiedAt: t0.addingTimeInterval(15),
        proxyConfigModifiedAt: nil
      ) == .bootstrapUpdated
    )

    // Only proxy config updated
    #expect(
      VMRuntimeSnapshotBuilder.detectStaleReason(
        startedAt: t0,
        appBinaryModifiedAt: t0.addingTimeInterval(-100),
        bootstrapModifiedAt: t0.addingTimeInterval(-50),
        proxyConfigModifiedAt: t0.addingTimeInterval(20)
      ) == .proxyConfigUpdated
    )
  }

  @Test("build separates running vs recent sessions and aggregates memory, identity, and stale counts")
  func buildSnapshot() {
    let now = Date(timeIntervalSince1970: 1_700_001_000)
    let olderBoot = now.addingTimeInterval(-600)
    let newerBoot = now.addingTimeInterval(-60)
    let exitedStart = now.addingTimeInterval(-1200)
    let exitedEnd = now.addingTimeInterval(-900)

    let records: [TelemetrySessionRecord] = [
      TelemetrySessionRecord(
        sessionId: "run-old",
        pid: 1001,
        mode: "run",
        workspacePath: "/tmp/ws-alpha",
        workspaceName: "ws-alpha",
        profile: "us-work",
        configurations: ["claude"],
        primaryAgent: "claude",
        image: "ubuntu:latest",
        runtime: "apple-container",
        startedAt: olderBoot
      ),
      TelemetrySessionRecord(
        sessionId: "run-new",
        pid: 1002,
        mode: "sh",
        workspacePath: "/tmp/ws-beta",
        workspaceName: "ws-beta",
        profile: "default",
        configurations: [],
        primaryAgent: "shell",
        image: "ubuntu:latest",
        runtime: "apple-container",
        startedAt: newerBoot
      ),
      TelemetrySessionRecord(
        sessionId: "exited-err",
        pid: 999,
        mode: "run",
        workspacePath: "/tmp/ws-gamma",
        workspaceName: "ws-gamma",
        profile: "default",
        configurations: ["codex"],
        primaryAgent: "codex",
        image: "ubuntu:latest",
        runtime: "apple-container",
        startedAt: exitedStart,
        endedAt: exitedEnd,
        exitCode: 1,
        errorMessage: "boom"
      ),
    ]

    var proxy = VMProxyConfig()
    proxy.enabled = true
    proxy.nodes = [VMProxyNode(name: "US-1", type: "ss", server: "1.2.3.4", port: 443, rawConfigJSON: "{}")]
    proxy.selectedNode = "US-1"
    proxy.routeGeoCache[proxy.activeRouteKey] = RouteGeoSnapshot(
      exitIP: "198.51.100.10",
      country: "United States",
      countryCode: "US",
      city: "San Jose",
      timezone: "America/Los_Angeles",
      updatedAt: "2026-12-18T00:00:00Z"
    )

    var usIdentity = ProfileIdentity.generate()
    usIdentity.boundCountryCode = "US"
    let defaultIdentity = ProfileIdentity.generate()

    let snapshot = VMRuntimeSnapshotBuilder.build(
      records: records,
      aliveCheck: { $0.pid == 1001 || $0.pid == 1002 },
      metricsByPID: [
        1001: VMProcessMetrics(cpuPercent: 3.2, memoryMB: 200.0),
        1002: VMProcessMetrics(cpuPercent: 0.4, memoryMB: 100.0),
      ],
      proxyConfig: proxy,
      identitiesByProfile: ["us-work": usIdentity, "default": defaultIdentity],
      appBinaryModifiedAt: now.addingTimeInterval(-300),  // newer than run-old, older than run-new
      bootstrapModifiedAt: nil,
      proxyConfigModifiedAt: nil,
      runtimeName: "apple-container",
      now: now
    )

    #expect(snapshot.running.count == 2)
    #expect(snapshot.running[0].sessionId == "run-new")
    #expect(snapshot.running[0].staleReason == nil)
    #expect(snapshot.running[0].guestHostname == defaultIdentity.defaultHostname)

    #expect(snapshot.running[1].sessionId == "run-old")
    #expect(snapshot.running[1].staleReason == .appBinaryUpdated)
    #expect(snapshot.running[1].exitCountryCode == "US")
    #expect(snapshot.running[1].exitIP == "198.51.100.10")
    #expect(snapshot.running[1].guestHostname == usIdentity.defaultHostname)

    #expect(snapshot.totalMemoryMB == 300.0)
    #expect(snapshot.staleRunningCount == 1)

    #expect(snapshot.recent.count == 1)
    #expect(snapshot.recent[0].sessionId == "exited-err")
    #expect(snapshot.recent[0].status == .error)
    #expect(snapshot.recent[0].durationSeconds == 300)
  }

  @Test("build filters internal probe/update sessions and deduplicates recent exited workspaces")
  func filtersAndDeduplicatesRecentSessions() {
    let now = Date(timeIntervalSince1970: 1_700_002_000)
    let records: [TelemetrySessionRecord] = [
      TelemetrySessionRecord(
        sessionId: "probe-1",
        pid: 10,
        mode: "sh",
        workspacePath: "/tmp/agentc-probe-ver-1234",
        workspaceName: "agentc-probe-ver-1234",
        profile: "default",
        configurations: [],
        primaryAgent: "shell",
        image: "ubuntu:latest",
        runtime: "apple-container",
        startedAt: now.addingTimeInterval(-30),
        endedAt: now.addingTimeInterval(-28),
        exitCode: 0
      ),
      TelemetrySessionRecord(
        sessionId: "update-1",
        pid: 11,
        mode: "sh",
        workspacePath: "/tmp/agentc-update-agent-5678",
        workspaceName: "agentc-update-agent-5678",
        profile: "default",
        configurations: [],
        primaryAgent: "shell",
        image: "ubuntu:latest",
        runtime: "apple-container",
        startedAt: now.addingTimeInterval(-40),
        endedAt: now.addingTimeInterval(-35),
        exitCode: 0
      ),
      TelemetrySessionRecord(
        sessionId: "cli-test-1",
        pid: 14,
        mode: "run",
        workspacePath: "/tmp/agentc-log-7F4209B6",
        workspaceName: "agentc-log-7F4209B6",
        profile: "profile",
        configurations: ["claude"],
        primaryAgent: "claude",
        image: "ubuntu:latest",
        runtime: "docker",
        startedAt: now.addingTimeInterval(-20),
        endedAt: now.addingTimeInterval(-20),
        exitCode: 1,
        errorMessage: "test error"
      ),
      TelemetrySessionRecord(
        sessionId: "ws-old",
        pid: 12,
        mode: "run",
        workspacePath: "/work/app",
        workspaceName: "app",
        profile: "default",
        configurations: ["claude"],
        primaryAgent: "claude",
        image: "ubuntu:latest",
        runtime: "apple-container",
        startedAt: now.addingTimeInterval(-600),
        endedAt: now.addingTimeInterval(-500),
        exitCode: 0
      ),
      TelemetrySessionRecord(
        sessionId: "ws-new",
        pid: 13,
        mode: "run",
        workspacePath: "/work/app",
        workspaceName: "app",
        profile: "default",
        configurations: ["claude"],
        primaryAgent: "claude",
        image: "ubuntu:latest",
        runtime: "apple-container",
        startedAt: now.addingTimeInterval(-200),
        endedAt: now.addingTimeInterval(-100),
        exitCode: 0
      ),
    ]

    let snapshot = VMRuntimeSnapshotBuilder.build(
      records: records,
      aliveCheck: { _ in false },
      metricsByPID: [:],
      proxyConfig: VMProxyConfig(),
      identitiesByProfile: [:],
      appBinaryModifiedAt: nil,
      bootstrapModifiedAt: nil,
      proxyConfigModifiedAt: nil,
      runtimeName: "apple-container",
      now: now
    )

    #expect(snapshot.recent.map(\.sessionId) == ["ws-new"])
  }

  @Test("ProxySidecar.isProcessNamed matches current process and rejects bogus PIDs")
  func processNameMatching() {
    let selfPID = getpid()
    let execName = URL(fileURLWithPath: CommandLine.arguments[0]).lastPathComponent
    #expect(ProxySidecar.isProcessNamed(selfPID, matching: String(execName.prefix(4))))
    #expect(!ProxySidecar.isProcessNamed(selfPID, matching: "definitely-not-this-binary-xyz"))
    #expect(!ProxySidecar.isProcessNamed(-1, matching: "agentc"))
    #expect(!ProxySidecar.isProcessNamed(999_999_999, matching: "agentc"))
  }
}
