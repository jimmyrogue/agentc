import AgentIsolation
import Synchronization

#if canImport(FoundationEssentials)
  import FoundationEssentials
#else
  import Foundation
#endif

struct MonitorTotals: Codable, Sendable, Equatable {
  let runningSessions: Int
  let totalSessions: Int
  let inputTokens: Int
  let outputTokens: Int
  let cacheReadTokens: Int
  let cacheWriteTokens: Int
  let totalTokens: Int
  let estimatedCostUSD: Double
  let toolCalls: Int
  let skillCalls: Int
  let mcpCalls: Int
  let networkRequests: Int
  let errorCount: Int
  let recentHourRequests: Int
  let telemetryHits: Int
}

struct MonitorSessionItem: Codable, Sendable, Equatable {
  let sessionId: String
  let status: String
  let mode: String
  let workspacePath: String
  let workspaceName: String
  let profile: String
  let primaryAgent: String
  let image: String
  let runtime: String
  let startedAt: String
  let endedAt: String?
  let durationSeconds: Int
  let exitCode: Int32?
  let errorMessage: String?
}

struct MonitorCounterItem: Codable, Sendable, Equatable {
  let name: String
  let count: Int
  let errorCount: Int
  let lastUsedAt: String?
  let subtitle: String?
}

struct MonitorDomainItem: Codable, Sendable, Equatable {
  let host: String
  let port: Int?
  let kind: String
  let route: String?
  let count: Int
  let errorCount: Int
  let totalBytes: Int
  let lastSeenAt: String?
}

struct MonitorErrorItem: Codable, Sendable, Equatable {
  let timestamp: String
  let source: String
  let workspace: String?
  let title: String
  let detail: String?
}

struct MonitorFeedItem: Codable, Sendable, Equatable {
  let timestamp: String
  let kind: String
  let title: String
  let detail: String?
  let workspace: String?
  let ok: Bool
}

struct MonitorOTelMark: Codable, Sendable, Equatable {
  let tag: String
  let note: String?
  let updatedAt: String
}

struct MonitorOTelItem: Codable, Sendable, Equatable, Identifiable {
  let id: String
  let timestamp: String
  let sessionId: String?
  let workspace: String?
  let path: String
  let signalKind: String
  let eventName: String
  let summary: String
  let isError: Bool
  let rawJSON: String
  let markTag: String?
  let markNote: String?
}

struct MonitorModelHealth: Codable, Sendable, Equatable {
  let assistantTurns: Int
  let thinkingTurns: Int
  let medianThinkingChars: Int
  let cacheHitRatio: Double
  let rateLimitErrors: Int
  let models: [MonitorCounterItem]
}

struct MonitorHourlyBucket: Codable, Sendable, Equatable {
  let hour: Int
  let tokens: Int
  let costUSD: Double
  let requests: Int
  let networkRequests: Int
  let networkBytes: Int
  let skillCalls: Int
  let mcpCalls: Int
}

struct MonitorResponse: Codable, Sendable, Equatable {
  let window: String
  let workspaceFilter: String?
  let telemetryDir: String
  let totals: MonitorTotals
  let modelHealth: MonitorModelHealth
  let hourlyUsage: [MonitorHourlyBucket]
  let sessions: [MonitorSessionItem]
  let skills: [MonitorCounterItem]
  let mcpTools: [MonitorCounterItem]
  let tools: [MonitorCounterItem]
  let domains: [MonitorDomainItem]
  let errors: [MonitorErrorItem]
  let events: [MonitorFeedItem]
  let actions: [MonitorActionItem]
  let otelRecords: [MonitorOTelItem]
}

enum UITelemetry {
  private static let maxLogFilesPerAgent = 40
  private static let maxTailBytesPerFile = 16 * 1024 * 1024

  private struct SnapshotCacheKey: Hashable, Sendable {
    let telemetryDir: String
    let profilesDir: String
    let window: String
    let workspaceFilter: String?
  }

  private struct SnapshotCacheEntry: Sendable {
    let fingerprint: String
    let response: MonitorResponse
  }

  private static let snapshotCache = Mutex<[SnapshotCacheKey: SnapshotCacheEntry]>([:])

  static func invalidateSnapshotCache() {
    snapshotCache.withLock { $0.removeAll() }
    invalidateActionFileCache()
  }

  private struct CounterAcc {
    var count: Int = 0
    var errorCount: Int = 0
    var lastUsed: Date?
    var subtitle: String?
  }

  private struct DomainAcc {
    var port: Int?
    var kind: String
    var route: String?
    var count: Int = 0
    var errorCount: Int = 0
    var totalBytes: Int = 0
    var lastSeen: Date?
  }

  private struct RawError {
    let date: Date
    let source: String
    let workspace: String?
    let title: String
    let detail: String?
  }

  private struct RawFeed {
    let date: Date
    let kind: String
    let title: String
    let detail: String?
    let workspace: String?
    let ok: Bool
  }

  static func runningWorkspacePaths(store: TelemetryStore) -> [String] {
    var seen = Set<String>()
    var paths: [String] = []
    for session in store.loadSessions() {
      guard session.endedAt == nil, TelemetryStore.isProcessAlive(pid: session.pid) else {
        continue
      }
      if seen.insert(session.workspacePath).inserted {
        paths.append(session.workspacePath)
      }
    }
    return paths
  }

  static func buildSnapshot(
    profilesDir: URL,
    store: TelemetryStore,
    window: String?,
    workspaceFilter: String?
  ) -> MonitorResponse {
    let normalizedWindow: String
    let windowSince: Date?
    let now = Date()
    switch window?.lowercased() {
    case "7d":
      normalizedWindow = "7d"
      windowSince = now.addingTimeInterval(-7 * 86400)
    case "all":
      normalizedWindow = "all"
      windowSince = nil
    default:
      normalizedWindow = "24h"
      windowSince = now.addingTimeInterval(-86400)
    }
    let clearedSince = store.clearedAt()
    let sinceDate: Date?
    switch (windowSince, clearedSince) {
    case (let w?, let c?):
      sinceDate = max(w, c)
    case (let w?, nil):
      sinceDate = w
    case (nil, let c?):
      sinceDate = c
    case (nil, nil):
      sinceDate = nil
    }

    let trimmedFilter = workspaceFilter?.trimmingCharacters(in: .whitespacesAndNewlines)
    let activeFilter = (trimmedFilter?.isEmpty == false) ? trimmedFilter : nil
    let filterName = activeFilter.map { URL(fileURLWithPath: $0).lastPathComponent.lowercased() }

    let profileHomes = discoverProfileHomes(profilesDir: profilesDir)
    var claudeFiles: [URL] = []
    var codexFiles: [URL] = []
    var agyFiles: [URL] = []
    var copilotFiles: [URL] = []
    var fpParts: [String] = [
      normalizedWindow == "all" ? "all" : "b\(Int(now.timeIntervalSince1970 / 60))",
      clearedSince.map { "c\(Int($0.timeIntervalSince1970))" } ?? "c0",
    ]
    appendDirectoryFingerprint(store.baseDirectory, into: &fpParts)
    for home in profileHomes {
      let cFiles = recentJSONLFiles(in: home.appendingPathComponent(".claude/projects", isDirectory: true), since: sinceDate, limit: maxLogFilesPerAgent, fingerprint: &fpParts)
      claudeFiles.append(contentsOf: cFiles)
      let xFiles = recentJSONLFiles(in: home.appendingPathComponent(".codex/sessions", isDirectory: true), since: sinceDate, limit: maxLogFilesPerAgent, fingerprint: &fpParts)
      codexFiles.append(contentsOf: xFiles)
      let aFiles = recentJSONLFiles(in: home.appendingPathComponent(".gemini/antigravity-cli/brain", isDirectory: true), since: sinceDate, limit: maxLogFilesPerAgent, fileNameFilter: "transcript.jsonl", fingerprint: &fpParts)
      agyFiles.append(contentsOf: aFiles)
      let pFiles = recentJSONLFiles(in: home.appendingPathComponent(".copilot/session-state", isDirectory: true), since: sinceDate, limit: maxLogFilesPerAgent, fingerprint: &fpParts)
      copilotFiles.append(contentsOf: pFiles)
    }

    let cacheKey = SnapshotCacheKey(
      telemetryDir: store.baseDirectory.path,
      profilesDir: profilesDir.path,
      window: normalizedWindow,
      workspaceFilter: activeFilter
    )
    let fingerprint = fpParts.joined(separator: "|")
    if let cached = snapshotCache.withLock({ $0[cacheKey] }),
      cached.fingerprint == fingerprint
    {
      if cached.response.totals.runningSessions == 0 {
        return cached.response
      }
      let isoCheck = ISO8601DateFormatter()
      isoCheck.formatOptions = [.withInternetDateTime]
      let updatedSessions = cached.response.sessions.map { item -> MonitorSessionItem in
        guard item.status == "running", let started = isoCheck.date(from: item.startedAt) else {
          return item
        }
        return MonitorSessionItem(
          sessionId: item.sessionId,
          status: item.status,
          mode: item.mode,
          workspacePath: item.workspacePath,
          workspaceName: item.workspaceName,
          profile: item.profile,
          primaryAgent: item.primaryAgent,
          image: item.image,
          runtime: item.runtime,
          startedAt: item.startedAt,
          endedAt: item.endedAt,
          durationSeconds: max(0, Int(now.timeIntervalSince(started))),
          exitCode: item.exitCode,
          errorMessage: item.errorMessage
        )
      }
      return MonitorResponse(
        window: cached.response.window,
        workspaceFilter: cached.response.workspaceFilter,
        telemetryDir: cached.response.telemetryDir,
        totals: cached.response.totals,
        modelHealth: cached.response.modelHealth,
        hourlyUsage: cached.response.hourlyUsage,
        sessions: updatedSessions,
        skills: cached.response.skills,
        mcpTools: cached.response.mcpTools,
        tools: cached.response.tools,
        domains: cached.response.domains,
        errors: cached.response.errors,
        events: cached.response.events,
        actions: cached.response.actions,
        otelRecords: cached.response.otelRecords
      )
    }

    let isoFormatter = ISO8601DateFormatter()
    isoFormatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    let isoBasicFormatter = ISO8601DateFormatter()
    isoBasicFormatter.formatOptions = [.withInternetDateTime]

    func formatDate(_ date: Date) -> String {
      isoBasicFormatter.string(from: date)
    }

    func parseDate(_ raw: String?) -> Date? {
      guard let raw, !raw.isEmpty else { return nil }
      return isoFormatter.date(from: raw) ?? isoBasicFormatter.date(from: raw)
    }

    func matchesWorkspace(_ path: String?) -> Bool {
      guard let activeFilter else { return true }
      guard let path, !path.isEmpty else { return false }
      if path == activeFilter || path.hasPrefix(activeFilter + "/") {
        return true
      }
      if let filterName {
        let last = URL(fileURLWithPath: path).lastPathComponent.lowercased()
        if last == filterName || last.hasPrefix(filterName + "-") {
          return true
        }
      }
      return false
    }

    var inputTokens = 0
    var outputTokens = 0
    var cacheReadTokens = 0
    var cacheWriteTokens = 0
    var estimatedCostUSD = 0.0
    var toolCalls = 0
    var skillCalls = 0
    var mcpCalls = 0
    var networkRequests = 0
    var recentHourRequests = 0
    var telemetryHits = 0
    var hourlyNetRequests = Array(repeating: 0, count: 24)
    var hourlyNetBytes = Array(repeating: 0, count: 24)
    var hourlySkillCalls = Array(repeating: 0, count: 24)
    var hourlyMCPCalls = Array(repeating: 0, count: 24)
    let calendar = Calendar.current
    let recordHourlyExt: (Date, Bool) -> Void = { date, isSkill in
      let h = calendar.component(.hour, from: date)
      guard (0..<24).contains(h) else { return }
      if isSkill {
        hourlySkillCalls[h] += 1
      } else {
        hourlyMCPCalls[h] += 1
      }
    }
    let oneHourAgo = now.addingTimeInterval(-3600)

    var skillMap: [String: CounterAcc] = [:]
    var mcpMap: [String: CounterAcc] = [:]
    var toolMap: [String: CounterAcc] = [:]
    var domainMap: [String: DomainAcc] = [:]
    var rawErrors: [RawError] = []
    var rawFeed: [RawFeed] = []

    // 1. VM Sessions from TelemetryStore
    var sessionItems: [MonitorSessionItem] = []
    var runningCount = 0
    for rec in store.loadSessions() {
      if !matchesWorkspace(rec.workspacePath) { continue }
      let isAlive = rec.endedAt == nil && TelemetryStore.isProcessAlive(pid: rec.pid)
      if let sinceDate, !isAlive, (rec.endedAt ?? rec.startedAt) < sinceDate {
        continue
      }
      let status: String
      if isAlive {
        status = "running"
        runningCount += 1
      } else if (rec.exitCode ?? 0) != 0 || rec.errorMessage != nil {
        status = "error"
      } else {
        status = "exited"
      }
      let endTime = rec.endedAt ?? (isAlive ? now : rec.startedAt)
      let duration = max(0, Int(endTime.timeIntervalSince(rec.startedAt)))
      sessionItems.append(
        MonitorSessionItem(
          sessionId: rec.sessionId,
          status: status,
          mode: rec.mode,
          workspacePath: rec.workspacePath,
          workspaceName: rec.workspaceName,
          profile: rec.profile,
          primaryAgent: rec.primaryAgent,
          image: rec.image,
          runtime: rec.runtime,
          startedAt: formatDate(rec.startedAt),
          endedAt: rec.endedAt.map(formatDate),
          durationSeconds: duration,
          exitCode: rec.exitCode,
          errorMessage: rec.errorMessage
        )
      )
      if status == "error", let errMsg = rec.errorMessage, !errMsg.isEmpty {
        rawErrors.append(
          RawError(
            date: rec.endedAt ?? rec.startedAt,
            source: "VM",
            workspace: rec.workspaceName,
            title: "\(rec.primaryAgent) exited (\(rec.exitCode ?? 1))",
            detail: errMsg
          )
        )
      }
    }

    // 2. Host telemetry events (MCP proxy + SOCKS network/DNS + session events)
    for event in store.loadEvents(since: sinceDate, limit: 600) {
      if activeFilter != nil, let ws = event.workspacePath, !ws.isEmpty, !matchesWorkspace(ws) {
        continue
      }
      let wsName = event.workspacePath.map { URL(fileURLWithPath: $0).lastPathComponent }
      switch event.kind {
      case .mcp:
        mcpCalls += 1
        recordHourlyExt(event.timestamp, false)
        let key = event.toolName ?? event.method ?? event.title
        var acc = mcpMap[key] ?? CounterAcc()
        acc.count += 1
        if !event.ok { acc.errorCount += 1 }
        if acc.lastUsed == nil || event.timestamp > acc.lastUsed! { acc.lastUsed = event.timestamp }
        if let ms = event.durationMs {
          acc.subtitle = "\(ms)ms · proxy"
        } else {
          acc.subtitle = "proxy"
        }
        mcpMap[key] = acc
        rawFeed.append(
          RawFeed(
            date: event.timestamp,
            kind: "mcp",
            title: key,
            detail: event.errorMessage ?? event.durationMs.map { "\($0)ms" } ?? event.detail,
            workspace: wsName,
            ok: event.ok
          )
        )
        if !event.ok {
          rawErrors.append(
            RawError(
              date: event.timestamp,
              source: "MCP",
              workspace: wsName,
              title: key,
              detail: event.errorMessage ?? event.detail
            )
          )
        }

      case .dns, .network:
        networkRequests += 1
        if event.timestamp >= oneHourAgo { recentHourRequests += 1 }
        let netHour = calendar.component(.hour, from: event.timestamp)
        if (0..<24).contains(netHour) {
          hourlyNetRequests[netHour] += 1
          if let bytes = event.bytes, bytes > 0 { hourlyNetBytes[netHour] += bytes }
        }
        if event.method == "TELEMETRY" || (event.detail?.contains("[TELEMETRY]") == true) {
          telemetryHits += 1
        }
        let host = event.host ?? event.title
        let mapKey = event.kind == .dns ? "dns:\(host)" : "tcp:\(host):\(event.port ?? 0)"
        var acc = domainMap[mapKey] ?? DomainAcc(port: event.port, kind: event.kind.rawValue, route: event.detail)
        acc.count += 1
        if let bytes = event.bytes, bytes > 0 { acc.totalBytes += bytes }
        if let d = event.detail, !d.isEmpty { acc.route = d }
        if !event.ok { acc.errorCount += 1 }
        if acc.lastSeen == nil || event.timestamp > acc.lastSeen! { acc.lastSeen = event.timestamp }
        domainMap[mapKey] = acc
        if !event.ok {
          rawErrors.append(
            RawError(
              date: event.timestamp,
              source: event.kind == .dns ? "DNS" : "Network",
              workspace: wsName,
              title: host,
              detail: event.errorMessage
            )
          )
          rawFeed.append(
            RawFeed(
              date: event.timestamp,
              kind: "network",
              title: host,
              detail: event.errorMessage,
              workspace: wsName,
              ok: false
            )
          )
        } else if event.kind == .dns {
          rawFeed.append(
            RawFeed(
              date: event.timestamp,
              kind: "dns",
              title: host,
              detail: event.detail.map { "DNS → \($0)" } ?? "DNS",
              workspace: wsName,
              ok: true
            )
          )
        } else {
          let target = event.port.map { "\(host):\($0)" } ?? host
          let proto = event.method ?? "TCP"
          rawFeed.append(
            RawFeed(
              date: event.timestamp,
              kind: "network",
              title: target,
              detail: event.detail.map { "\(proto) → \($0)" } ?? proto,
              workspace: wsName,
              ok: true
            )
          )
        }

      case .session:
        rawFeed.append(
          RawFeed(
            date: event.timestamp,
            kind: "session",
            title: event.title,
            detail: event.detail,
            workspace: wsName,
            ok: event.ok
          )
        )

      case .error:
        let errDetail = event.errorMessage ?? event.detail ?? ""
        if isBenignMonitorNoise(errDetail) {
          continue
        }
        rawErrors.append(
          RawError(
            date: event.timestamp,
            source: "VM",
            workspace: wsName,
            title: event.title,
            detail: event.errorMessage ?? event.detail
          )
        )
        rawFeed.append(
          RawFeed(
            date: event.timestamp,
            kind: "error",
            title: event.title,
            detail: event.errorMessage ?? event.detail,
            workspace: wsName,
            ok: false
          )
        )
      }
    }

    // 3. Profile JSONL logs (Claude Code + Codex + Antigravity + Copilot)
    var modelMap: [String: CounterAcc] = [:]
    var assistantTurns = 0
    var thinkingTurns = 0
    var thinkingLengths: [Int] = []
    var rateLimitErrors = 0
    var hourlyTokens = Array(repeating: 0, count: 24)
    var hourlyCost = Array(repeating: 0.0, count: 24)
    var hourlyRequests = Array(repeating: 0, count: 24)
    let recordHourly: (Date, Int, Double) -> Void = { date, tokens, cost in
      let h = calendar.component(.hour, from: date)
      guard (0..<24).contains(h) else { return }
      hourlyTokens[h] += tokens
      hourlyCost[h] += cost
      hourlyRequests[h] += 1
    }

    for file in claudeFiles {
      parseClaudeJSONL(
        file: file,
        sinceDate: sinceDate,
        matchesWorkspace: matchesWorkspace,
        parseDate: parseDate,
        inputTokens: &inputTokens,
        outputTokens: &outputTokens,
        cacheReadTokens: &cacheReadTokens,
        cacheWriteTokens: &cacheWriteTokens,
        estimatedCostUSD: &estimatedCostUSD,
        toolCalls: &toolCalls,
        skillCalls: &skillCalls,
        mcpCalls: &mcpCalls,
        skillMap: &skillMap,
        mcpMap: &mcpMap,
        toolMap: &toolMap,
        modelMap: &modelMap,
        assistantTurns: &assistantTurns,
        thinkingTurns: &thinkingTurns,
        thinkingLengths: &thinkingLengths,
        rateLimitErrors: &rateLimitErrors,
        rawErrors: &rawErrors,
        rawFeed: &rawFeed,
        recordHourly: recordHourly,
        recordHourlyExt: recordHourlyExt
      )
    }

    for file in codexFiles {
      parseCodexJSONL(
        file: file,
        sinceDate: sinceDate,
        matchesWorkspace: matchesWorkspace,
        parseDate: parseDate,
        inputTokens: &inputTokens,
        outputTokens: &outputTokens,
        cacheReadTokens: &cacheReadTokens,
        estimatedCostUSD: &estimatedCostUSD,
        toolCalls: &toolCalls,
        skillCalls: &skillCalls,
        mcpCalls: &mcpCalls,
        skillMap: &skillMap,
        mcpMap: &mcpMap,
        toolMap: &toolMap,
        rawErrors: &rawErrors,
        rawFeed: &rawFeed,
        recordHourly: recordHourly,
        recordHourlyExt: recordHourlyExt
      )
    }

    for file in agyFiles {
      parseAntigravityJSONL(
        file: file,
        sinceDate: sinceDate,
        matchesWorkspace: matchesWorkspace,
        parseDate: parseDate,
        inputTokens: &inputTokens,
        outputTokens: &outputTokens,
        cacheReadTokens: &cacheReadTokens,
        estimatedCostUSD: &estimatedCostUSD,
        toolCalls: &toolCalls,
        skillCalls: &skillCalls,
        mcpCalls: &mcpCalls,
        skillMap: &skillMap,
        mcpMap: &mcpMap,
        toolMap: &toolMap,
        rawErrors: &rawErrors,
        rawFeed: &rawFeed,
        recordHourly: recordHourly,
        recordHourlyExt: recordHourlyExt
      )
    }

    for file in copilotFiles {
      parseCopilotJSONL(
        file: file,
        sinceDate: sinceDate,
        matchesWorkspace: matchesWorkspace,
        parseDate: parseDate,
        inputTokens: &inputTokens,
        outputTokens: &outputTokens,
        cacheReadTokens: &cacheReadTokens,
        estimatedCostUSD: &estimatedCostUSD,
        toolCalls: &toolCalls,
        mcpCalls: &mcpCalls,
        mcpMap: &mcpMap,
        toolMap: &toolMap,
        rawErrors: &rawErrors,
        rawFeed: &rawFeed,
        recordHourly: recordHourly,
        recordHourlyExt: recordHourlyExt
      )
    }

    let skills = skillMap.map { key, acc in
      MonitorCounterItem(
        name: key,
        count: acc.count,
        errorCount: acc.errorCount,
        lastUsedAt: acc.lastUsed.map(formatDate),
        subtitle: acc.subtitle
      )
    }.sorted { $0.count != $1.count ? $0.count > $1.count : $0.name < $1.name }

    let mcpTools = mcpMap.map { key, acc in
      MonitorCounterItem(
        name: key,
        count: acc.count,
        errorCount: acc.errorCount,
        lastUsedAt: acc.lastUsed.map(formatDate),
        subtitle: acc.subtitle
      )
    }.sorted { $0.count != $1.count ? $0.count > $1.count : $0.name < $1.name }

    let tools = toolMap.map { key, acc in
      MonitorCounterItem(
        name: key,
        count: acc.count,
        errorCount: acc.errorCount,
        lastUsedAt: acc.lastUsed.map(formatDate),
        subtitle: acc.subtitle
      )
    }.sorted { $0.count != $1.count ? $0.count > $1.count : $0.name < $1.name }

    let domains = domainMap.sorted { lhs, rhs in
      let lDate = lhs.value.lastSeen ?? .distantPast
      let rDate = rhs.value.lastSeen ?? .distantPast
      if lDate != rDate { return lDate > rDate }
      return lhs.value.count != rhs.value.count ? lhs.value.count > rhs.value.count : lhs.key < rhs.key
    }.map { key, acc -> MonitorDomainItem in
      let stripped = String(key.dropFirst(4))
      let rawHost: String
      if key.hasPrefix("dns:") {
        rawHost = stripped
      } else if let colon = stripped.firstIndex(of: ":") {
        rawHost = String(stripped[..<colon])
      } else {
        rawHost = stripped
      }
      return MonitorDomainItem(
        host: rawHost,
        port: acc.port,
        kind: acc.kind,
        route: acc.route,
        count: acc.count,
        errorCount: acc.errorCount,
        totalBytes: acc.totalBytes,
        lastSeenAt: acc.lastSeen.map(formatDate)
      )
    }

    let sortedErrors = rawErrors.sorted { $0.date > $1.date }.prefix(80).map { err in
      MonitorErrorItem(
        timestamp: formatDate(err.date),
        source: err.source,
        workspace: err.workspace,
        title: err.title,
        detail: err.detail
      )
    }

    let sortedFeed = rawFeed.sorted { $0.date > $1.date }.prefix(200).map { item in
      MonitorFeedItem(
        timestamp: formatDate(item.date),
        kind: item.kind,
        title: item.title,
        detail: item.detail,
        workspace: item.workspace,
        ok: item.ok
      )
    }

    let totalTokens = inputTokens + outputTokens + cacheReadTokens + cacheWriteTokens
    let totals = MonitorTotals(
      runningSessions: runningCount,
      totalSessions: sessionItems.count,
      inputTokens: inputTokens,
      outputTokens: outputTokens,
      cacheReadTokens: cacheReadTokens,
      cacheWriteTokens: cacheWriteTokens,
      totalTokens: totalTokens,
      estimatedCostUSD: (estimatedCostUSD * 10000).rounded() / 10000,
      toolCalls: toolCalls,
      skillCalls: skillCalls,
      mcpCalls: mcpCalls,
      networkRequests: networkRequests,
      errorCount: rawErrors.count,
      recentHourRequests: recentHourRequests,
      telemetryHits: telemetryHits
    )

    let otelRecords = loadOTelRecords(
      telemetryDir: store.baseDirectory,
      sinceDate: sinceDate,
      matchesWorkspace: matchesWorkspace,
      parseDate: parseDate
    )

    let sortedThinking = thinkingLengths.sorted()
    let medianThinking = sortedThinking.isEmpty ? 0 : sortedThinking[sortedThinking.count / 2]
    let totalPromptInput = inputTokens + cacheReadTokens + cacheWriteTokens
    let cacheHitRatio = totalPromptInput > 0 ? Double(cacheReadTokens) / Double(totalPromptInput) : 0
    let sortedModels = modelMap.map { key, acc in
      MonitorCounterItem(
        name: key,
        count: acc.count,
        errorCount: acc.errorCount,
        lastUsedAt: acc.lastUsed.map(formatDate),
        subtitle: acc.subtitle
      )
    }.sorted { $0.count > $1.count }
    let modelHealth = MonitorModelHealth(
      assistantTurns: assistantTurns,
      thinkingTurns: thinkingTurns,
      medianThinkingChars: medianThinking,
      cacheHitRatio: (cacheHitRatio * 1000).rounded() / 1000,
      rateLimitErrors: rateLimitErrors,
      models: Array(sortedModels.prefix(8))
    )

    let hourlyUsage = (0..<24).map { h in
      MonitorHourlyBucket(
        hour: h,
        tokens: hourlyTokens[h],
        costUSD: (hourlyCost[h] * 10000).rounded() / 10000,
        requests: hourlyRequests[h],
        networkRequests: hourlyNetRequests[h],
        networkBytes: hourlyNetBytes[h],
        skillCalls: hourlySkillCalls[h],
        mcpCalls: hourlyMCPCalls[h]
      )
    }

    let actions = collectActionsFromFiles(
      claudeFiles: claudeFiles,
      codexFiles: codexFiles,
      agyFiles: agyFiles,
      copilotFiles: copilotFiles,
      sinceDate: sinceDate,
      workspaceFilter: activeFilter,
      limit: 250
    )

    let response = MonitorResponse(
      window: normalizedWindow,
      workspaceFilter: activeFilter,
      telemetryDir: store.baseDirectory.path,
      totals: totals,
      modelHealth: modelHealth,
      hourlyUsage: hourlyUsage,
      sessions: Array(sessionItems.prefix(40)),
      skills: Array(skills.prefix(30)),
      mcpTools: Array(mcpTools.prefix(40)),
      tools: Array(tools.prefix(25)),
      domains: Array(domains.prefix(50)),
      errors: Array(sortedErrors),
      events: Array(sortedFeed),
      actions: actions,
      otelRecords: otelRecords
    )
    snapshotCache.withLock { cache in
      if cache.count >= 8 { cache.removeAll() }
      cache[cacheKey] = SnapshotCacheEntry(fingerprint: fingerprint, response: response)
    }
    return response
  }

  private static func discoverProfileHomes(profilesDir: URL) -> [URL] {
    let fm = FileManager.default
    guard
      let entries = try? fm.contentsOfDirectory(
        at: profilesDir,
        includingPropertiesForKeys: [.isDirectoryKey],
        options: [.skipsHiddenFiles]
      )
    else { return [] }

    var homes: [URL] = []
    for entry in entries {
      let home = entry.appendingPathComponent("home", isDirectory: true)
      var isDir: ObjCBool = false
      if fm.fileExists(atPath: home.path, isDirectory: &isDir), isDir.boolValue {
        homes.append(home)
      }
    }
    return homes
  }

  private static func appendDirectoryFingerprint(_ dir: URL, into parts: inout [String]) {
    let fm = FileManager.default
    guard
      let entries = try? fm.contentsOfDirectory(
        at: dir,
        includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey],
        options: [.skipsHiddenFiles]
      )
    else { return }
    for url in entries.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
      guard let vals = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey]),
        vals.isRegularFile == true
      else { continue }
      let mtime = Int((vals.contentModificationDate ?? .distantPast).timeIntervalSince1970 * 1000)
      let size = vals.fileSize ?? 0
      parts.append("t:\(url.lastPathComponent):\(size):\(mtime)")
    }
  }

  private static func recentJSONLFiles(
    in root: URL,
    since: Date?,
    limit: Int,
    fileNameFilter: String? = nil,
    fingerprint: inout [String]
  ) -> [URL] {
    let fm = FileManager.default
    var isDir: ObjCBool = false
    guard fm.fileExists(atPath: root.path, isDirectory: &isDir), isDir.boolValue else {
      return []
    }
    guard
      let enumerator = fm.enumerator(
        at: root,
        includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey],
        options: [.skipsPackageDescendants]
      )
    else { return [] }

    var files: [(url: URL, mtime: Date, size: Int)] = []
    for case let url as URL in enumerator {
      guard url.pathExtension == "jsonl" else { continue }
      if let fileNameFilter, url.lastPathComponent != fileNameFilter { continue }
      let vals = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey])
      guard vals?.isRegularFile == true else { continue }
      let mtime = vals?.contentModificationDate ?? .distantPast
      if let since, mtime < since { continue }
      files.append((url, mtime, vals?.fileSize ?? 0))
    }
    let selected = files.sorted { $0.mtime > $1.mtime }.prefix(limit)
    for item in selected {
      let ms = Int(item.mtime.timeIntervalSince1970 * 1000)
      fingerprint.append("\(item.url.lastPathComponent):\(item.size):\(ms)")
    }
    return selected.map(\.url)
  }

  private static func readTailLines(from file: URL) -> [Substring] {
    guard let handle = try? FileHandle(forReadingFrom: file) else { return [] }
    defer { try? handle.close() }
    let fileSize = (try? handle.seekToEnd()) ?? 0
    let offset = fileSize > UInt64(maxTailBytesPerFile)
      ? fileSize - UInt64(maxTailBytesPerFile)
      : 0
    _ = try? handle.seek(toOffset: offset)
    guard let data = try? handle.readToEnd(), !data.isEmpty else { return [] }
    let slice: Data.SubSequence
    if offset > 0 {
      guard let firstNewline = data.firstIndex(of: 0x0A) else { return [] }
      slice = data[data.index(after: firstNewline)...]
    } else {
      slice = data[...]
    }
    let text = String(decoding: slice, as: UTF8.self)
    return text.split(separator: "\n", omittingEmptySubsequences: true)
  }

  private static func parseClaudeJSONL(
    file: URL,
    sinceDate: Date?,
    matchesWorkspace: (String?) -> Bool,
    parseDate: (String?) -> Date?,
    inputTokens: inout Int,
    outputTokens: inout Int,
    cacheReadTokens: inout Int,
    cacheWriteTokens: inout Int,
    estimatedCostUSD: inout Double,
    toolCalls: inout Int,
    skillCalls: inout Int,
    mcpCalls: inout Int,
    skillMap: inout [String: CounterAcc],
    mcpMap: inout [String: CounterAcc],
    toolMap: inout [String: CounterAcc],
    modelMap: inout [String: CounterAcc],
    assistantTurns: inout Int,
    thinkingTurns: inout Int,
    thinkingLengths: inout [Int],
    rateLimitErrors: inout Int,
    rawErrors: inout [RawError],
    rawFeed: inout [RawFeed],
    recordHourly: (Date, Int, Double) -> Void,
    recordHourlyExt: (Date, Bool) -> Void
  ) {
    let fallbackDate =
      (try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
      ?? Date()
    let fallbackWorkspace = file.deletingLastPathComponent().lastPathComponent
    var seenMessageIds = Set<String>()

    for line in readTailLines(from: file) {
      guard let data = line.data(using: .utf8),
        let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
      else { continue }

      let ts = parseDate(obj["timestamp"] as? String) ?? fallbackDate
      if let sinceDate, ts < sinceDate { continue }

      let cwd = obj["cwd"] as? String
      if let cwd, !matchesWorkspace(cwd) { continue }
      let wsLabel = cwd.map { URL(fileURLWithPath: $0).lastPathComponent } ?? fallbackWorkspace

      if let type = obj["type"] as? String, type == "error" {
        let msg = extractErrorText(obj["error"] ?? obj["message"]) ?? "Claude session error"
        let lowerMsg = msg.lowercased()
        if lowerMsg.contains("429") || lowerMsg.contains("529") || lowerMsg.contains("overloaded") || lowerMsg.contains("rate_limit") {
          rateLimitErrors += 1
        }
        rawErrors.append(
          RawError(date: ts, source: "Claude", workspace: wsLabel, title: "API / Session Error", detail: msg)
        )
        rawFeed.append(
          RawFeed(date: ts, kind: "error", title: "Claude error", detail: msg, workspace: wsLabel, ok: false)
        )
        continue
      }

      guard let message = obj["message"] as? [String: Any] else { continue }
      let model = (message["model"] as? String) ?? "claude-sonnet"

      // Detect user-invoked slash skills (<command-name>/skill-name</command-name>)
      if let contentStr = message["content"] as? String,
        let startRange = contentStr.range(of: "<command-name>"),
        let endRange = contentStr.range(of: "</command-name>", range: startRange.upperBound..<contentStr.endIndex)
      {
        var cmdName = String(contentStr[startRange.upperBound..<endRange.lowerBound])
          .trimmingCharacters(in: .whitespacesAndNewlines)
        if cmdName.hasPrefix("/") { cmdName.removeFirst() }
        let builtinCommands: Set<String> = [
          "clear", "help", "compact", "exit", "quit", "doctor", "theme", "statusline",
          "plugin", "reload-plugins", "config", "model", "cost", "login", "logout",
          "mcp", "memory", "permissions", "resume", "review", "vim", "init", "bug", "rename",
        ]
        if !cmdName.isEmpty, !builtinCommands.contains(cmdName.lowercased()) {
          skillCalls += 1
          recordHourlyExt(ts, true)
          var acc = skillMap[cmdName] ?? CounterAcc()
          acc.count += 1
          if acc.lastUsed == nil || ts > acc.lastUsed! { acc.lastUsed = ts }
          acc.subtitle = "Slash"
          skillMap[cmdName] = acc
          rawFeed.append(
            RawFeed(date: ts, kind: "skill", title: "/\(cmdName)", detail: "Skill", workspace: wsLabel, ok: true)
          )
        }
      }

      if let usage = message["usage"] as? [String: Any] {
        let msgId = message["id"] as? String
        if msgId == nil || seenMessageIds.insert(msgId!).inserted {
          assistantTurns += 1
          var mAcc = modelMap[model] ?? CounterAcc()
          mAcc.count += 1
          if mAcc.lastUsed == nil || ts > mAcc.lastUsed! { mAcc.lastUsed = ts }
          modelMap[model] = mAcc

          let inp = intValue(usage["input_tokens"])
          let out = intValue(usage["output_tokens"])
          let cRead = intValue(usage["cache_read_input_tokens"])
          let cWrite = intValue(usage["cache_creation_input_tokens"])
          inputTokens += inp
          outputTokens += out
          cacheReadTokens += cRead
          cacheWriteTokens += cWrite
          let cost = estimateCost(
            model: model, input: inp, output: out, cacheRead: cRead, cacheWrite: cWrite
          )
          estimatedCostUSD += cost
          recordHourly(ts, inp + out + cRead + cWrite, cost)
        }
      }

      guard let content = message["content"] as? [[String: Any]] else { continue }
      var turnThinkingChars = 0
      for block in content {
        let blockType = block["type"] as? String
        if blockType == "thinking", let text = block["thinking"] as? String {
          turnThinkingChars += text.count
        }
        if blockType == "tool_use", let name = block["name"] as? String {
          toolCalls += 1
          let inputObj = block["input"] as? [String: Any]
          if name == "Skill", let skillName = inputObj?["skill"] as? String, !skillName.isEmpty {
            skillCalls += 1
            recordHourlyExt(ts, true)
            var acc = skillMap[skillName] ?? CounterAcc()
            acc.count += 1
            if acc.lastUsed == nil || ts > acc.lastUsed! { acc.lastUsed = ts }
            acc.subtitle = "Claude Code"
            skillMap[skillName] = acc
            rawFeed.append(
              RawFeed(date: ts, kind: "skill", title: skillName, detail: "Skill", workspace: wsLabel, ok: true)
            )
          } else if name == "Read",
            let fp = (inputObj?["file_path"] as? String) ?? (inputObj?["path"] as? String),
            fp.contains("/skills/") && fp.contains("SKILL.md")
          {
            let parts = fp.split(separator: "/")
            let skillName = (parts.firstIndex(of: "skills").flatMap { parts.indices.contains($0 + 1) ? String(parts[$0 + 1]) : nil }) ?? "skill"
            skillCalls += 1
            recordHourlyExt(ts, true)
            var acc = skillMap[skillName] ?? CounterAcc()
            acc.count += 1
            if acc.lastUsed == nil || ts > acc.lastUsed! { acc.lastUsed = ts }
            acc.subtitle = "SKILL.md"
            skillMap[skillName] = acc
            rawFeed.append(
              RawFeed(date: ts, kind: "skill", title: skillName, detail: "Skill", workspace: wsLabel, ok: true)
            )
          } else if name.hasPrefix("mcp__") {
            mcpCalls += 1
            recordHourlyExt(ts, false)
            let formatted = formatMCPToolName(name)
            var acc = mcpMap[formatted.display] ?? CounterAcc()
            acc.count += 1
            if acc.lastUsed == nil || ts > acc.lastUsed! { acc.lastUsed = ts }
            acc.subtitle = formatted.server
            mcpMap[formatted.display] = acc
            rawFeed.append(
              RawFeed(
                date: ts,
                kind: "mcp",
                title: formatted.display,
                detail: formatted.server,
                workspace: wsLabel,
                ok: true
              )
            )
          } else {
            var acc = toolMap[name] ?? CounterAcc()
            acc.count += 1
            if acc.lastUsed == nil || ts > acc.lastUsed! { acc.lastUsed = ts }
            toolMap[name] = acc
          }
        } else if blockType == "tool_result", (block["is_error"] as? Bool) == true {
          let errText = extractErrorText(block["content"]) ?? "Tool execution failed"
          if !isBenignMonitorNoise(errText) {
            rawErrors.append(
              RawError(date: ts, source: "Claude", workspace: wsLabel, title: "Tool Error", detail: errText)
            )
            rawFeed.append(
              RawFeed(date: ts, kind: "error", title: "Tool error", detail: errText, workspace: wsLabel, ok: false)
            )
          }
        }
      }
      if turnThinkingChars > 0 {
        thinkingTurns += 1
        thinkingLengths.append(turnThinkingChars)
      }
    }
  }

  private static func parseCodexJSONL(
    file: URL,
    sinceDate: Date?,
    matchesWorkspace: (String?) -> Bool,
    parseDate: (String?) -> Date?,
    inputTokens: inout Int,
    outputTokens: inout Int,
    cacheReadTokens: inout Int,
    estimatedCostUSD: inout Double,
    toolCalls: inout Int,
    skillCalls: inout Int,
    mcpCalls: inout Int,
    skillMap: inout [String: CounterAcc],
    mcpMap: inout [String: CounterAcc],
    toolMap: inout [String: CounterAcc],
    rawErrors: inout [RawError],
    rawFeed: inout [RawFeed],
    recordHourly: (Date, Int, Double) -> Void,
    recordHourlyExt: (Date, Bool) -> Void
  ) {
    let fallbackDate =
      (try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
      ?? Date()
    var sessionCwd: String?
    var currentModel = "gpt-5"

    for line in readTailLines(from: file) {
      guard let data = line.data(using: .utf8),
        let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
      else { continue }

      let ts = parseDate(obj["timestamp"] as? String) ?? fallbackDate
      if let sinceDate, ts < sinceDate { continue }

      let topType = obj["type"] as? String ?? ""
      let payload = obj["payload"] as? [String: Any] ?? obj

      if topType == "session_meta", let cwd = payload["cwd"] as? String {
        sessionCwd = cwd
        if let m = payload["model"] as? String, !m.isEmpty { currentModel = m }
        continue
      }
      if let sessionCwd, !matchesWorkspace(sessionCwd) { continue }
      let wsLabel = sessionCwd.map { URL(fileURLWithPath: $0).lastPathComponent }

      if topType == "turn_context", let m = payload["model"] as? String, !m.isEmpty {
        currentModel = m
      }

      if topType == "event_msg" {
        let evtType = payload["type"] as? String ?? ""
        if evtType == "token_count",
          let info = payload["info"] as? [String: Any],
          let lastUsage = info["last_token_usage"] as? [String: Any]
        {
          let inp = intValue(lastUsage["input_tokens"])
          let out = intValue(lastUsage["output_tokens"])
          let cached = intValue(lastUsage["cached_input_tokens"])
          inputTokens += inp
          outputTokens += out
          cacheReadTokens += cached
          let cost = estimateCost(
            model: currentModel, input: inp, output: out, cacheRead: cached, cacheWrite: 0
          )
          estimatedCostUSD += cost
          recordHourly(ts, inp + out + cached, cost)
        } else if evtType == "error" || evtType == "turn_aborted" {
          let detail = extractErrorText(payload["message"] ?? payload["reason"]) ?? evtType
          rawErrors.append(
            RawError(date: ts, source: "Codex", workspace: wsLabel, title: evtType, detail: detail)
          )
          rawFeed.append(
            RawFeed(date: ts, kind: "error", title: "Codex \(evtType)", detail: detail, workspace: wsLabel, ok: false)
          )
        }
      } else if topType == "response_item" {
        let itemType = payload["type"] as? String ?? ""
        if (itemType == "function_call" || itemType == "custom_tool_call"),
          let name = payload["name"] as? String
        {
          toolCalls += 1
          if name.hasPrefix("mcp__") {
            mcpCalls += 1
            recordHourlyExt(ts, false)
            let formatted = formatMCPToolName(name)
            var acc = mcpMap[formatted.display] ?? CounterAcc()
            acc.count += 1
            if acc.lastUsed == nil || ts > acc.lastUsed! { acc.lastUsed = ts }
            acc.subtitle = formatted.server
            mcpMap[formatted.display] = acc
            rawFeed.append(
              RawFeed(date: ts, kind: "mcp", title: formatted.display, detail: formatted.server, workspace: wsLabel, ok: true)
            )
          } else {
            var acc = toolMap[name] ?? CounterAcc()
            acc.count += 1
            if acc.lastUsed == nil || ts > acc.lastUsed! { acc.lastUsed = ts }
            toolMap[name] = acc
          }
        }
      }
    }
  }

  private static func parseAntigravityJSONL(
    file: URL,
    sinceDate: Date?,
    matchesWorkspace: (String?) -> Bool,
    parseDate: (String?) -> Date?,
    inputTokens: inout Int,
    outputTokens: inout Int,
    cacheReadTokens: inout Int,
    estimatedCostUSD: inout Double,
    toolCalls: inout Int,
    skillCalls: inout Int,
    mcpCalls: inout Int,
    skillMap: inout [String: CounterAcc],
    mcpMap: inout [String: CounterAcc],
    toolMap: inout [String: CounterAcc],
    rawErrors: inout [RawError],
    rawFeed: inout [RawFeed],
    recordHourly: (Date, Int, Double) -> Void,
    recordHourlyExt: (Date, Bool) -> Void
  ) {
    let lines = readTailLines(from: file)
    var sessionCwd: String? = nil

    for line in lines {
      guard let data = line.data(using: .utf8),
        let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
      else { continue }

      // Try to extract workspace path from USER_INPUT metadata or tool args if present
      if sessionCwd == nil, let content = obj["content"] as? String {
        if let range = content.range(of: "/workspace/") {
          let tail = content[range.lowerBound...]
          let end = tail.firstIndex(where: { $0.isWhitespace || $0 == "\"" || $0 == "'" || $0 == "<" }) ?? tail.endIndex
          sessionCwd = String(tail[..<end])
        }
      }
      if !matchesWorkspace(sessionCwd) { continue }

      let ts = parseDate(obj["created_at"] as? String) ?? Date()
      if let sinceDate, ts < sinceDate { continue }
      let wsLabel = sessionCwd.map { URL(fileURLWithPath: $0).lastPathComponent }
      let stepType = (obj["type"] as? String) ?? ""
      let status = (obj["status"] as? String) ?? ""

      if stepType == "PLANNER_RESPONSE" {
        let model = (obj["model"] as? String) ?? "gemini"
        let inTok = intValue(obj["input_tokens"])
        let outTok = intValue(obj["output_tokens"])
        let cacheRead = intValue(obj["cache_read_tokens"])
        if inTok > 0 || outTok > 0 || cacheRead > 0 {
          inputTokens += inTok
          outputTokens += outTok
          cacheReadTokens += cacheRead
          let cost = estimateCost(
            model: model, input: inTok, output: outTok, cacheRead: cacheRead, cacheWrite: 0
          )
          estimatedCostUSD += cost
          recordHourly(ts, inTok + outTok + cacheRead, cost)
        }

        if let calls = obj["tool_calls"] as? [[String: Any]] {
          for call in calls {
            guard let name = call["name"] as? String, !name.isEmpty else { continue }
            toolCalls += 1
            let args = call["args"] as? [String: Any]

            if name == "read_file", let rawPath = args?["Path"] as? String,
              rawPath.contains("/skills/") && rawPath.contains("SKILL.md")
            {
              let cleaned = rawPath.trimmingCharacters(in: CharacterSet(charactersIn: "\"' "))
              let parts = cleaned.split(separator: "/")
              let skillName: String
              if let idx = parts.firstIndex(of: "skills"), parts.indices.contains(idx + 1) {
                skillName = String(parts[idx + 1])
              } else {
                skillName = "skill"
              }
              skillCalls += 1
              recordHourlyExt(ts, true)
              var acc = skillMap[skillName] ?? CounterAcc(subtitle: "Antigravity")
              acc.count += 1
              if acc.lastUsed == nil || ts > acc.lastUsed! { acc.lastUsed = ts }
              skillMap[skillName] = acc
              rawFeed.append(
                RawFeed(date: ts, kind: "skill", title: skillName, detail: "Antigravity", workspace: wsLabel, ok: true)
              )
            } else if name.hasPrefix("mcp_") || name == "call_mcp_tool" {
              mcpCalls += 1
              recordHourlyExt(ts, false)
              let formatted: (server: String, display: String)
              if name == "call_mcp_tool",
                let server = (args?["ServerName"] as? String)?.trimmingCharacters(in: CharacterSet(charactersIn: "\"' ")),
                let tool = (args?["ToolName"] as? String)?.trimmingCharacters(in: CharacterSet(charactersIn: "\"' "))
              {
                formatted = (server, "\(server) · \(tool)")
              } else {
                formatted = formatMCPToolName(name)
              }
              var acc = mcpMap[formatted.display] ?? CounterAcc(subtitle: formatted.server)
              acc.count += 1
              if acc.lastUsed == nil || ts > acc.lastUsed! { acc.lastUsed = ts }
              mcpMap[formatted.display] = acc
              rawFeed.append(
                RawFeed(date: ts, kind: "mcp", title: formatted.display, detail: formatted.server, workspace: wsLabel, ok: true)
              )
            } else {
              var acc = toolMap[name] ?? CounterAcc()
              acc.count += 1
              if acc.lastUsed == nil || ts > acc.lastUsed! { acc.lastUsed = ts }
              toolMap[name] = acc
            }
          }
        }
      }

      if status == "ERROR" || status == "FAILED" || stepType == "ERROR" {
        let snippet = extractErrorText(obj["error"] ?? obj["content"]) ?? "Antigravity step failed"
        rawErrors.append(
          RawError(date: ts, source: "Antigravity", workspace: wsLabel, title: stepType, detail: snippet)
        )
        rawFeed.append(
          RawFeed(date: ts, kind: "error", title: "Antigravity · \(stepType)", detail: snippet, workspace: wsLabel, ok: false)
        )
      } else if stepType == "GENERIC", let content = obj["content"] as? String,
        content.contains("Command failed") || content.contains("Exit code:")
      {
        if let snippet = truncateSnippet(content) {
          rawErrors.append(
            RawError(date: ts, source: "Antigravity", workspace: wsLabel, title: "Tool Error", detail: snippet)
          )
          rawFeed.append(
            RawFeed(date: ts, kind: "error", title: "Antigravity · Tool", detail: snippet, workspace: wsLabel, ok: false)
          )
        }
      }
    }
  }

  private static func parseCopilotJSONL(
    file: URL,
    sinceDate: Date?,
    matchesWorkspace: (String?) -> Bool,
    parseDate: (String?) -> Date?,
    inputTokens: inout Int,
    outputTokens: inout Int,
    cacheReadTokens: inout Int,
    estimatedCostUSD: inout Double,
    toolCalls: inout Int,
    mcpCalls: inout Int,
    mcpMap: inout [String: CounterAcc],
    toolMap: inout [String: CounterAcc],
    rawErrors: inout [RawError],
    rawFeed: inout [RawFeed],
    recordHourly: (Date, Int, Double) -> Void,
    recordHourlyExt: (Date, Bool) -> Void
  ) {
    let lines = readTailLines(from: file)
    var sessionCwd: String? = nil

    for line in lines {
      guard let data = line.data(using: .utf8),
        let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
      else { continue }

      let payload = (obj["data"] as? [String: Any]) ?? obj
      if sessionCwd == nil, let cwd = (payload["cwd"] as? String) ?? (obj["cwd"] as? String) {
        sessionCwd = cwd
      }
      if !matchesWorkspace(sessionCwd) { continue }

      let ts = parseDate((obj["timestamp"] as? String) ?? (obj["created_at"] as? String)) ?? Date()
      if let sinceDate, ts < sinceDate { continue }
      let wsLabel = sessionCwd.map { URL(fileURLWithPath: $0).lastPathComponent }
      let eventType = ((obj["type"] as? String) ?? "").lowercased()

      if let usage = payload["usage"] as? [String: Any] {
        let inTok = intValue(usage["input_tokens"] ?? usage["prompt_tokens"])
        let outTok = intValue(usage["output_tokens"] ?? usage["completion_tokens"])
        let cacheRead = intValue(usage["cache_read_input_tokens"] ?? usage["cached_tokens"])
        if inTok > 0 || outTok > 0 {
          inputTokens += inTok
          outputTokens += outTok
          cacheReadTokens += cacheRead
          let model = (payload["model"] as? String) ?? "copilot"
          let cost = estimateCost(
            model: model, input: inTok, output: outTok, cacheRead: cacheRead, cacheWrite: 0
          )
          estimatedCostUSD += cost
          recordHourly(ts, inTok + outTok + cacheRead, cost)
        }
      }

      if eventType.contains("tool") && (eventType.contains("call") || eventType.contains("start") || eventType.contains("execution")),
        let name = (payload["toolName"] as? String) ?? (payload["name"] as? String), !name.isEmpty
      {
        toolCalls += 1
        if name.hasPrefix("mcp__") || name.hasPrefix("mcp_") {
          mcpCalls += 1
          recordHourlyExt(ts, false)
          let formatted = formatMCPToolName(name)
          var acc = mcpMap[formatted.display] ?? CounterAcc(subtitle: formatted.server)
          acc.count += 1
          if acc.lastUsed == nil || ts > acc.lastUsed! { acc.lastUsed = ts }
          mcpMap[formatted.display] = acc
          rawFeed.append(
            RawFeed(date: ts, kind: "mcp", title: formatted.display, detail: formatted.server, workspace: wsLabel, ok: true)
          )
        } else {
          var acc = toolMap[name] ?? CounterAcc()
          acc.count += 1
          if acc.lastUsed == nil || ts > acc.lastUsed! { acc.lastUsed = ts }
          toolMap[name] = acc
        }
      }

      if eventType.contains("error") || (payload["error"] != nil) {
        let snippet = extractErrorText(payload["error"] ?? payload["message"]) ?? "Copilot error"
        rawErrors.append(
          RawError(date: ts, source: "Copilot", workspace: wsLabel, title: eventType.isEmpty ? "Error" : eventType, detail: snippet)
        )
        rawFeed.append(
          RawFeed(date: ts, kind: "error", title: "Copilot", detail: snippet, workspace: wsLabel, ok: false)
        )
      }
    }
  }

  private static func formatMCPToolName(_ raw: String) -> (server: String, display: String) {
    if raw.hasPrefix("mcp__") {
      let trimmed = String(raw.dropFirst(5))
      if let sep = trimmed.range(of: "__") {
        let server = String(trimmed[..<sep.lowerBound])
        let tool = String(trimmed[sep.upperBound...])
        return (server, "\(server) · \(tool)")
      }
      return ("mcp", trimmed)
    }
    if raw.hasPrefix("mcp_") {
      let trimmed = String(raw.dropFirst(4))
      if let sep = trimmed.range(of: "_") {
        let server = String(trimmed[..<sep.lowerBound])
        let tool = String(trimmed[sep.upperBound...])
        return (server, "\(server) · \(tool)")
      }
      return ("mcp", trimmed)
    }
    return ("mcp", raw)
  }

  private static func intValue(_ raw: Any?) -> Int {
    if let n = raw as? Int { return n }
    if let n = raw as? Int64 { return Int(n) }
    if let n = raw as? Double { return Int(n) }
    return 0
  }

  private static func extractErrorText(_ raw: Any?) -> String? {
    if let str = raw as? String {
      return truncateSnippet(str)
    }
    if let arr = raw as? [[String: Any]] {
      let joined = arr.compactMap { $0["text"] as? String }.joined(separator: " ")
      return truncateSnippet(joined)
    }
    if let dict = raw as? [String: Any] {
      if let msg = dict["message"] as? String { return truncateSnippet(msg) }
      if let err = dict["error"] as? String { return truncateSnippet(err) }
    }
    return nil
  }

  private static func truncateSnippet(_ text: String) -> String? {
    let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
      .replacingOccurrences(of: "\n", with: " ")
    guard !cleaned.isEmpty else { return nil }
    if cleaned.count <= 180 { return cleaned }
    return String(cleaned.prefix(177)) + "..."
  }

  private static func estimateCost(
    model: String,
    input: Int,
    output: Int,
    cacheRead: Int,
    cacheWrite: Int
  ) -> Double {
    let lower = model.lowercased()
    let (inRate, outRate, cacheReadRate, cacheWriteRate): (Double, Double, Double, Double)
    if lower.contains("opus") {
      (inRate, outRate, cacheReadRate, cacheWriteRate) = (15.0, 75.0, 1.5, 18.75)
    } else if lower.contains("haiku") {
      (inRate, outRate, cacheReadRate, cacheWriteRate) = (0.8, 4.0, 0.08, 1.0)
    } else if lower.contains("sonnet") || lower.contains("claude") {
      (inRate, outRate, cacheReadRate, cacheWriteRate) = (3.0, 15.0, 0.3, 3.75)
    } else if lower.contains("gpt-5") || lower.contains("o3") || lower.contains("codex") {
      (inRate, outRate, cacheReadRate, cacheWriteRate) = (2.0, 8.0, 0.5, 2.0)
    } else if lower.contains("gemini") {
      (inRate, outRate, cacheReadRate, cacheWriteRate) = (1.25, 10.0, 0.31, 1.25)
    } else {
      (inRate, outRate, cacheReadRate, cacheWriteRate) = (2.5, 10.0, 0.25, 2.5)
    }
    return (Double(input) * inRate
      + Double(output) * outRate
      + Double(cacheRead) * cacheReadRate
      + Double(cacheWrite) * cacheWriteRate) / 1_000_000.0
  }

  // MARK: - Local OTel Log Inspection & Persistent Marks

  static func otelMarksURL(in telemetryDir: URL) -> URL {
    telemetryDir.appendingPathComponent("otel-marks.json")
  }

  static func loadOTelMarks(in telemetryDir: URL) -> [String: MonitorOTelMark] {
    let url = otelMarksURL(in: telemetryDir)
    guard let data = try? Data(contentsOf: url),
      let decoded = try? JSONDecoder().decode([String: MonitorOTelMark].self, from: data)
    else {
      return [:]
    }
    return decoded
  }

  static func saveOTelMark(in telemetryDir: URL, id: String, tag: String?, note: String?) {
    var marks = loadOTelMarks(in: telemetryDir)
    let cleanTag = tag?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let cleanNote = note?.trimmingCharacters(in: .whitespacesAndNewlines)
    if cleanTag.isEmpty && (cleanNote?.isEmpty ?? true) {
      marks.removeValue(forKey: id)
    } else {
      let existing = marks[id]
      let resolvedTag = cleanTag.isEmpty ? (existing?.tag ?? "investigate") : cleanTag
      let resolvedNote: String?
      if note != nil {
        resolvedNote = cleanNote?.isEmpty == true ? nil : cleanNote
      } else {
        resolvedNote = existing?.note
      }
      marks[id] = MonitorOTelMark(
        tag: resolvedTag,
        note: resolvedNote,
        updatedAt: ISO8601DateFormatter().string(from: Date())
      )
    }
    try? FileManager.default.createDirectory(at: telemetryDir, withIntermediateDirectories: true)
    let url = otelMarksURL(in: telemetryDir)
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    if var data = try? encoder.encode(marks) {
      data.append(0x0A)
      try? data.write(to: url, options: .atomic)
      try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
    invalidateSnapshotCache()
  }

  static func clearOTelRawLogs(in telemetryDir: URL) {
    let fm = FileManager.default
    try? fm.removeItem(at: telemetryDir.appendingPathComponent("otel-raw.jsonl"))
    try? fm.removeItem(at: telemetryDir.appendingPathComponent("otel-raw.jsonl.old"))
    invalidateSnapshotCache()
  }

  private static func loadOTelRecords(
    telemetryDir: URL,
    sinceDate: Date?,
    matchesWorkspace: (String?) -> Bool,
    parseDate: (String?) -> Date?
  ) -> [MonitorOTelItem] {
    let rawURL = telemetryDir.appendingPathComponent("otel-raw.jsonl")
    guard FileManager.default.fileExists(atPath: rawURL.path) else {
      return []
    }
    let lines = readTailLines(from: rawURL)
    let marks = loadOTelMarks(in: telemetryDir)
    var results: [(Date, MonitorOTelItem)] = []

    for lineSub in lines {
      let line = String(lineSub)
      guard let lineData = line.data(using: .utf8),
        let obj = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any]
      else { continue }

      let ts = obj["ts"] as? String ?? ""
      let date = parseDate(ts) ?? Date.distantPast
      if let sinceDate, date < sinceDate { continue }

      let wsPath = obj["workspacePath"] as? String
      if !matchesWorkspace(wsPath) { continue }
      let wsName = wsPath.flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0).lastPathComponent }
      let sessionId = obj["sessionId"] as? String
      let path = obj["path"] as? String ?? "/v1/logs"
      let signalKind = inferOTelSignalKind(path: path, payload: obj["payload"])
      let extracted = summarizeOTelPayload(signalKind: signalKind, payload: obj["payload"], raw: obj["raw"] as? String)

      let prettyJSON: String
      if let payload = obj["payload"],
        let pData = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys]),
        let pStr = String(data: pData, encoding: .utf8)
      {
        prettyJSON = pStr.count > 12000 ? String(pStr.prefix(12000)) + "\n... (truncated)" : pStr
      } else {
        prettyJSON = line.count > 12000 ? String(line.prefix(12000)) : line
      }

      let id = fnv1a64Hex(lineData)
      let mark = marks[id]
      let item = MonitorOTelItem(
        id: id,
        timestamp: ts,
        sessionId: sessionId,
        workspace: wsName,
        path: path,
        signalKind: signalKind,
        eventName: extracted.eventName,
        summary: extracted.summary,
        isError: extracted.isError,
        rawJSON: prettyJSON,
        markTag: mark?.tag,
        markNote: mark?.note
      )
      results.append((date, item))
    }

    return results
      .sorted { $0.0 > $1.0 }
      .prefix(200)
      .map(\.1)
  }

  private static func inferOTelSignalKind(path: String, payload: Any?) -> String {
    let lower = path.lowercased()
    if lower.contains("metric") { return "metrics" }
    if lower.contains("trace") { return "traces" }
    if lower.contains("log") { return "logs" }
    if let dict = payload as? [String: Any] {
      if dict["resourceMetrics"] != nil { return "metrics" }
      if dict["resourceSpans"] != nil { return "traces" }
    }
    return "logs"
  }

  private static func summarizeOTelPayload(
    signalKind: String,
    payload: Any?,
    raw: String?
  ) -> (eventName: String, summary: String, isError: Bool) {
    guard let dict = payload as? [String: Any] else {
      let snippet = truncateSnippet(raw ?? "") ?? "raw payload"
      return ("otel.\(signalKind)", snippet, false)
    }

    if let resourceLogs = dict["resourceLogs"] as? [[String: Any]] {
      var names: [String] = []
      var details: [String] = []
      var isError = false
      for rl in resourceLogs {
        for sl in (rl["scopeLogs"] as? [[String: Any]]) ?? [] {
          for rec in (sl["logRecords"] as? [[String: Any]]) ?? [] {
            let bodyVal = (rec["body"] as? [String: Any])?["stringValue"] as? String ?? ""
            var attrs: [String: String] = [:]
            for attr in (rec["attributes"] as? [[String: Any]]) ?? [] {
              guard let k = attr["key"] as? String,
                let vObj = attr["value"] as? [String: Any]
              else { continue }
              if let s = vObj["stringValue"] as? String {
                attrs[k] = s
              } else if let n = vObj["intValue"] {
                attrs[k] = "\(n)"
              } else if let d = vObj["doubleValue"] {
                attrs[k] = "\(d)"
              } else if let b = vObj["boolValue"] as? Bool {
                attrs[k] = b ? "true" : "false"
              }
            }
            let evName = attrs["event.name"] ?? (bodyVal.isEmpty ? "log_record" : bodyVal)
            if !names.contains(evName) { names.append(evName) }
            if evName.lowercased().contains("error") || attrs["success"] == "false" {
              isError = true
            }
            let interestingKeys = ["model", "tool_name", "status_code", "error", "duration_ms", "cost_usd", "input_tokens", "output_tokens"]
            var pairs: [String] = []
            for k in interestingKeys {
              if let v = attrs[k], !v.isEmpty {
                pairs.append("\(k)=\(v)")
              }
            }
            if pairs.isEmpty, !bodyVal.isEmpty, bodyVal != evName {
              pairs.append(bodyVal)
            }
            if !pairs.isEmpty {
              details.append(pairs.joined(separator: " · "))
            }
          }
        }
      }
      let primary = names.first ?? "otel.logs"
      let title = names.count > 1 ? "\(primary) (+\(names.count - 1))" : primary
      let summary = truncateSnippet(details.joined(separator: " | ")) ?? "OTLP log batch"
      return (title, summary, isError)
    }

    if let resourceMetrics = dict["resourceMetrics"] as? [[String: Any]] {
      var metricNames: [String] = []
      for rm in resourceMetrics {
        for sm in (rm["scopeMetrics"] as? [[String: Any]]) ?? [] {
          for m in (sm["metrics"] as? [[String: Any]]) ?? [] {
            if let name = m["name"] as? String, !metricNames.contains(name) {
              metricNames.append(name)
            }
          }
        }
      }
      let primary = metricNames.first ?? "otel.metrics"
      let title = metricNames.count > 1 ? "\(primary) (+\(metricNames.count - 1))" : primary
      let summary = metricNames.isEmpty ? "OTLP metrics batch" : metricNames.joined(separator: ", ")
      return (title, truncateSnippet(summary) ?? summary, false)
    }

    if let resourceSpans = dict["resourceSpans"] as? [[String: Any]] {
      var spanNames: [String] = []
      var isError = false
      for rs in resourceSpans {
        for ss in (rs["scopeSpans"] as? [[String: Any]]) ?? [] {
          for sp in (ss["spans"] as? [[String: Any]]) ?? [] {
            if let name = sp["name"] as? String, !spanNames.contains(name) {
              spanNames.append(name)
            }
            if let status = sp["status"] as? [String: Any], (status["code"] as? Int) == 2 {
              isError = true
            }
          }
        }
      }
      let primary = spanNames.first ?? "otel.traces"
      let title = spanNames.count > 1 ? "\(primary) (+\(spanNames.count - 1))" : primary
      let summary = spanNames.isEmpty ? "OTLP trace spans" : spanNames.joined(separator: ", ")
      return (title, truncateSnippet(summary) ?? summary, isError)
    }

    return ("otel.\(signalKind)", "OTLP JSON payload", false)
  }

  private static func isBenignMonitorNoise(_ text: String) -> Bool {
    let lower = text.lowercased()
    return lower.contains("mihomo shutting down")
      || lower.contains("pretooluse:")
      || lower.contains("hook error: context-mode")
      || lower.contains("over the one-read limit")
      || lower.contains("<tool_use_error>blocked:")
      || lower.contains("[tool call interrupted:")
  }

  private static func fnv1a64Hex(_ data: Data) -> String {
    var hash: UInt64 = 14_695_981_039_346_656_037
    for byte in data {
      hash ^= UInt64(byte)
      hash &*= 1_099_511_628_211
    }
    return String(format: "%016llx", hash)
  }
}
