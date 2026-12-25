import AgentIsolation
import Foundation
import Synchronization

#if os(macOS)
  import Darwin
#endif

struct VMProcessMetrics: Sendable, Equatable {
  let cpuPercent: Double
  let memoryMB: Double
}

enum VMStaleReason: String, Sendable, Equatable {
  case workspaceProfileChanged
  case appBinaryUpdated
  case bootstrapUpdated
  case proxyConfigUpdated
}

enum VMInstanceStatus: String, Sendable, Equatable {
  case running
  case exited
  case error
}

enum VMInstanceMode: String, Sendable, Equatable {
  case run
  case sh
}

struct VMInstanceSnapshot: Identifiable, Sendable, Equatable {
  var id: String { sessionId }

  let sessionId: String
  let pid: Int32
  let status: VMInstanceStatus
  let mode: VMInstanceMode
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

  let cpuPercent: Double?
  let memoryMB: Double?

  let guestHostname: String
  let guestIP: String
  let exitCountryCode: String?
  let exitIP: String?
  let usesDoH443: Bool

  let staleReason: VMStaleReason?

  var isRunning: Bool { status == .running }

  var isLocalSession: Bool {
    runtime.lowercased() == "local" || image.hasPrefix("local:")
  }

  /// Raw fence mode suffix (`strict`, `proxy-only`, `off`) when `isLocalSession` is true.
  var localFenceModeRaw: String? {
    guard image.hasPrefix("local:") else { return nil }
    return String(image.dropFirst("local:".count))
  }
}

struct VMRuntimeSnapshot: Sendable, Equatable {
  let running: [VMInstanceSnapshot]
  let recent: [VMInstanceSnapshot]
  let totalMemoryMB: Double
  let staleRunningCount: Int
  let runtimeName: String
  let refreshedAt: Date

  var runningLocalSessions: [VMInstanceSnapshot] { running.filter(\.isLocalSession) }
  var runningVMs: [VMInstanceSnapshot] { running.filter { !$0.isLocalSession } }
  var staleLocalCount: Int { running.filter { $0.isLocalSession && $0.staleReason != nil }.count }
  var staleVMCount: Int { running.filter { !$0.isLocalSession && $0.staleReason != nil }.count }
}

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
    recentLimit: Int = 5,
    configuredProfilesByWorkspace: [String: String] = [:]
  ) -> VMRuntimeSnapshot {
    var running: [VMInstanceSnapshot] = []
    var recent: [VMInstanceSnapshot] = []

    let globalProxyActive = proxyConfig.enabled && !proxyConfig.nodes.isEmpty

    for rec in records {
      let isAlive = rec.endedAt == nil && aliveCheck(rec)
      let status: VMInstanceStatus
      if isAlive {
        status = .running
      } else if rec.failed {
        status = .error
      } else {
        status = .exited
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
        let stdWorkspacePath = rec.workspacePath.isEmpty
          ? ""
          : URL(fileURLWithPath: rec.workspacePath).standardizedFileURL.path
        let configuredProfile =
          configuredProfilesByWorkspace[stdWorkspacePath]
          ?? configuredProfilesByWorkspace[rec.workspacePath]
        if !isInternalEphemeralWorkspace(rec.workspaceName),
          let configured = configuredProfile,
          !configured.isEmpty,
          configured != profileName
        {
          staleReason = .workspaceProfileChanged
        } else {
          let isLocal = rec.runtime.lowercased() == "local" || rec.image.hasPrefix("local:")
          staleReason = detectStaleReason(
            startedAt: rec.startedAt,
            appBinaryModifiedAt: appBinaryModifiedAt,
            bootstrapModifiedAt: isLocal ? nil : bootstrapModifiedAt,
            proxyConfigModifiedAt: proxyConfigModifiedAt
          )
        }
      } else {
        staleReason = nil
      }

      let metrics = isAlive ? metricsByPID[rec.pid] : nil

      let item = VMInstanceSnapshot(
        sessionId: rec.sessionId,
        pid: rec.pid,
        status: status,
        mode: rec.mode == "sh" ? .sh : .run,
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
    workspaceName.hasPrefix("agentc-probe-")
      || workspaceName.hasPrefix("agentc-update-")
      || workspaceName.hasPrefix("agentc-log-")
      || workspaceName.hasPrefix("agentc-test-")
      || workspaceName.hasPrefix("agentc-login-")
      || workspaceName == "login-workspace"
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

  #if os(macOS)
    private struct CPUSample: Sendable {
      let wallTime: TimeInterval
      let totalNanoseconds: UInt64
    }

    private static let cpuSampleHistory = Mutex<[Int32: CPUSample]>([:])

    private static let machTimebaseNumerDenom: (numer: UInt64, denom: UInt64) = {
      var info = mach_timebase_info_data_t()
      mach_timebase_info(&info)
      return (UInt64(max(1, info.numer)), UInt64(max(1, info.denom)))
    }()
  #endif

  static func sampleProcessMetrics(pids: [Int32]) -> [Int32: VMProcessMetrics] {
    let uniquePIDs = Array(Set(pids.filter { $0 > 1 })).sorted()
    guard !uniquePIDs.isEmpty else { return [:] }

    #if os(macOS)
      var result: [Int32: VMProcessMetrics] = [:]
      result.reserveCapacity(uniquePIDs.count)
      let now = Date().timeIntervalSinceReferenceDate
      let tb = machTimebaseNumerDenom
      let taskInfoSize = Int32(MemoryLayout<proc_taskinfo>.stride)

      cpuSampleHistory.withLock { history in
        for pid in uniquePIDs {
          var info = proc_taskinfo()
          let bytes = proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &info, taskInfoSize)
          guard bytes == taskInfoSize else { continue }

          let rssMB = Double(info.pti_resident_size) / (1024.0 * 1024.0)
          let rawTicks = info.pti_total_user &+ info.pti_total_system
          let totalNs = (rawTicks / tb.denom) &* tb.numer + ((rawTicks % tb.denom) &* tb.numer) / tb.denom

          var cpuPct = 0.0
          if let prev = history[pid] {
            let wallDelta = now - prev.wallTime
            if wallDelta >= 0.05, totalNs >= prev.totalNanoseconds {
              let cpuDeltaSec = Double(totalNs - prev.totalNanoseconds) / 1_000_000_000.0
              cpuPct = min(1600.0, max(0.0, (cpuDeltaSec / wallDelta) * 100.0))
            }
          }
          history[pid] = CPUSample(wallTime: now, totalNanoseconds: totalNs)
          result[pid] = VMProcessMetrics(cpuPercent: cpuPct, memoryMB: max(0.0, rssMB))
        }
        if history.count > 64 {
          let active = Set(uniquePIDs)
          history = history.filter { active.contains($0.key) }
        }
      }
      return result
    #else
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
    #endif
  }
}
