import AgentIsolation
import Foundation

// MARK: - VM Runtime Domain Types

struct VMProcessMetrics: Sendable, Equatable {
  let cpuPercent: Double
  let memoryMB: Double
}

enum VMStaleReason: String, Sendable, Equatable {
  case appBinaryUpdated
  case bootstrapUpdated
  case proxyConfigUpdated
}

struct VMInstanceSnapshot: Identifiable, Sendable, Equatable {
  var id: String { sessionId }

  let sessionId: String
  let pid: Int32
  let status: String  // "running" | "exited" | "error"
  let mode: String  // "run" | "sh"
  let workspacePath: String
  let workspaceName: String
  let profile: String
  let primaryAgent: String
  let configurations: [String]
  let image: String
  let runtime: String
  let startedAt: Date
  let endedAt: Date?
  let durationSeconds: Int
  let exitCode: Int32?
  let errorMessage: String?

  // Live host process stats (populated for running VMs)
  let cpuPercent: Double?
  let memoryMB: Double?

  // Guest identity & exit context
  let guestHostname: String
  let guestIP: String
  let exitCountryCode: String?
  let exitIP: String?
  let usesDoH443: Bool

  // Non-nil when binary, bootstrap, or proxy config changed after this VM booted
  let staleReason: VMStaleReason?

  var isRunning: Bool { status == "running" }
}

struct VMRuntimeSnapshot: Sendable, Equatable {
  let running: [VMInstanceSnapshot]
  let recent: [VMInstanceSnapshot]
  let totalMemoryMB: Double
  let staleRunningCount: Int
  let runtimeName: String
  let refreshedAt: Date
}

// MARK: - Pure Snapshot Builder & Process Metrics Sampler

enum VMRuntimeSnapshotBuilder {
  static func build(
    records: [TelemetrySessionRecord],
    aliveCheck: (TelemetrySessionRecord) -> Bool,
    metricsByPID: [Int32: VMProcessMetrics],
    proxyConfig: VMProxyConfig,
    identitiesByProfile: [String: ProfileIdentity],
    appBinaryModifiedAt: Date?,
    bootstrapModifiedAt: Date?,
    proxyConfigModifiedAt: Date?,
    runtimeName: String,
    now: Date = Date(),
    recentLimit: Int = 5
  ) -> VMRuntimeSnapshot {
    var running: [VMInstanceSnapshot] = []
    var recent: [VMInstanceSnapshot] = []

    let globalProxyActive = proxyConfig.enabled && !proxyConfig.nodes.isEmpty

    for rec in records {
      let isAlive = rec.endedAt == nil && aliveCheck(rec)
      let status: String
      if isAlive {
        status = "running"
      } else if (rec.exitCode ?? 0) != 0 || (rec.errorMessage?.isEmpty == false) {
        status = "error"
      } else {
        status = "exited"
      }

      let endTime = rec.endedAt ?? (isAlive ? now : rec.startedAt)
      let duration = max(0, Int(endTime.timeIntervalSince(rec.startedAt)))

      let profileName = rec.profile.isEmpty ? "default" : rec.profile
      let identity = identitiesByProfile[profileName]
      let guestHostname = identity?.defaultHostname ?? "devbox"
      let guestIP = identity.map { RoutingTopologyBuilder.formatIPv4($0.guestIP) } ?? "--"
      let geo = (globalProxyActive && identity != nil) ? proxyConfig.cachedGeo(for: identity!) : nil

      let staleReason: VMStaleReason?
      if isAlive {
        staleReason = detectStaleReason(
          startedAt: rec.startedAt,
          appBinaryModifiedAt: appBinaryModifiedAt,
          bootstrapModifiedAt: bootstrapModifiedAt,
          proxyConfigModifiedAt: proxyConfigModifiedAt
        )
      } else {
        staleReason = nil
      }

      let metrics = isAlive ? metricsByPID[rec.pid] : nil

      let item = VMInstanceSnapshot(
        sessionId: rec.sessionId,
        pid: rec.pid,
        status: status,
        mode: rec.mode,
        workspacePath: rec.workspacePath,
        workspaceName: rec.workspaceName,
        profile: profileName,
        primaryAgent: rec.primaryAgent,
        configurations: rec.configurations,
        image: rec.image,
        runtime: rec.runtime,
        startedAt: rec.startedAt,
        endedAt: rec.endedAt,
        durationSeconds: duration,
        exitCode: rec.exitCode,
        errorMessage: rec.errorMessage,
        cpuPercent: metrics?.cpuPercent,
        memoryMB: metrics?.memoryMB,
        guestHostname: guestHostname,
        guestIP: guestIP,
        exitCountryCode: geo?.countryCode?.uppercased(),
        exitIP: geo?.exitIP,
        usesDoH443: globalProxyActive,
        staleReason: staleReason
      )

      if isAlive {
        running.append(item)
      } else if !isInternalEphemeralWorkspace(rec.workspaceName) {
        recent.append(item)
      }
    }

    running.sort { $0.startedAt > $1.startedAt }
    recent.sort { ($0.endedAt ?? $0.startedAt) > ($1.endedAt ?? $1.startedAt) }

    // Deduplicate exited sessions by (workspacePath, primaryAgent, profile) so repeated runs
    // of the same workspace do not flood the recent list.
    var seenRecentKeys: Set<String> = []
    recent = recent.filter { item in
      let key = "\(item.workspacePath)|\(item.primaryAgent)|\(item.profile)"
      return seenRecentKeys.insert(key).inserted
    }
    if recent.count > recentLimit {
      recent = Array(recent.prefix(recentLimit))
    }

    let totalMemoryMB = running.reduce(0.0) { $0 + ($1.memoryMB ?? 0) }
    let staleRunningCount = running.filter { $0.staleReason != nil }.count

    return VMRuntimeSnapshot(
      running: running,
      recent: recent,
      totalMemoryMB: totalMemoryMB,
      staleRunningCount: staleRunningCount,
      runtimeName: runtimeName,
      refreshedAt: now
    )
  }

  static func isInternalEphemeralWorkspace(_ workspaceName: String) -> Bool {
    workspaceName.hasPrefix("agentc-probe-") || workspaceName.hasPrefix("agentc-update-")
  }

  static func detectStaleReason(
    startedAt: Date,
    appBinaryModifiedAt: Date?,
    bootstrapModifiedAt: Date?,
    proxyConfigModifiedAt: Date?,
    graceSeconds: TimeInterval = 2.0
  ) -> VMStaleReason? {
    let cutoff = startedAt.addingTimeInterval(graceSeconds)
    if let appMod = appBinaryModifiedAt, appMod > cutoff {
      return .appBinaryUpdated
    }
    if let bootMod = bootstrapModifiedAt, bootMod > cutoff {
      return .bootstrapUpdated
    }
    if let proxyMod = proxyConfigModifiedAt, proxyMod > cutoff {
      return .proxyConfigUpdated
    }
    return nil
  }

  /// Parses `ps -o pid=,pcpu=,rss=` output (RSS is in KiB on macOS/BSD).
  static func parsePSMetricsOutput(_ output: String) -> [Int32: VMProcessMetrics] {
    var result: [Int32: VMProcessMetrics] = [:]
    for rawLine in output.split(whereSeparator: \.isNewline) {
      let parts = rawLine.split(whereSeparator: \.isWhitespace)
      guard parts.count >= 3,
        let pid = Int32(parts[0]),
        let cpu = Double(parts[1]),
        let rssKB = Double(parts[2])
      else { continue }
      result[pid] = VMProcessMetrics(
        cpuPercent: max(0, cpu),
        memoryMB: max(0, rssKB / 1024.0)
      )
    }
    return result
  }

  /// Samples CPU% and RSS (MB) for a list of live PIDs in one lightweight `ps` call.
  static func sampleProcessMetrics(pids: [Int32]) -> [Int32: VMProcessMetrics] {
    let uniquePIDs = Array(Set(pids.filter { $0 > 1 })).sorted()
    guard !uniquePIDs.isEmpty else { return [:] }

    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/bin/ps")
    process.arguments = [
      "-o", "pid=,pcpu=,rss=",
      "-p", uniquePIDs.map(String.init).joined(separator: ","),
    ]
    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = FileHandle.nullDevice

    do {
      try process.run()
      let data = pipe.fileHandleForReading.readDataToEndOfFile()
      process.waitUntilExit()
      guard let text = String(data: data, encoding: .utf8) else { return [:] }
      return parsePSMetricsOutput(text)
    } catch {
      return [:]
    }
  }
}
