import AgentIsolation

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

struct MonitorResponse: Codable, Sendable, Equatable {
  let window: String
  let workspaceFilter: String?
  let telemetryDir: String
  let totals: MonitorTotals
  let sessions: [MonitorSessionItem]
  let skills: [MonitorCounterItem]
  let mcpTools: [MonitorCounterItem]
  let tools: [MonitorCounterItem]
  let domains: [MonitorDomainItem]
  let errors: [MonitorErrorItem]
  let events: [MonitorFeedItem]
}

enum UITelemetry {
  private static let maxLogFilesPerAgent = 40
  private static let maxTailBytesPerFile = 4 * 1024 * 1024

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
      if let filterName, URL(fileURLWithPath: path).lastPathComponent.lowercased() == filterName {
        return true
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

    // 3. Profile JSONL logs (Claude Code + Codex)
    let profileHomes = discoverProfileHomes(profilesDir: profilesDir)
    for home in profileHomes {
      let claudeDir = home.appendingPathComponent(".claude/projects", isDirectory: true)
      for file in recentJSONLFiles(in: claudeDir, since: sinceDate, limit: maxLogFilesPerAgent) {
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
          rawErrors: &rawErrors,
          rawFeed: &rawFeed
        )
      }

      let codexDir = home.appendingPathComponent(".codex/sessions", isDirectory: true)
      for file in recentJSONLFiles(in: codexDir, since: sinceDate, limit: maxLogFilesPerAgent) {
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
          rawFeed: &rawFeed
        )
      }

      let agyBrainDir = home.appendingPathComponent(".gemini/antigravity-cli/brain", isDirectory: true)
      for file in recentJSONLFiles(in: agyBrainDir, since: sinceDate, limit: maxLogFilesPerAgent)
      where file.lastPathComponent == "transcript.jsonl" {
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
          rawFeed: &rawFeed
        )
      }

      let copilotDir = home.appendingPathComponent(".copilot/session-state", isDirectory: true)
      for file in recentJSONLFiles(in: copilotDir, since: sinceDate, limit: maxLogFilesPerAgent) {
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
          rawFeed: &rawFeed
        )
      }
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

    return MonitorResponse(
      window: normalizedWindow,
      workspaceFilter: activeFilter,
      telemetryDir: store.baseDirectory.path,
      totals: totals,
      sessions: Array(sessionItems.prefix(40)),
      skills: Array(skills.prefix(30)),
      mcpTools: Array(mcpTools.prefix(40)),
      tools: Array(tools.prefix(25)),
      domains: Array(domains.prefix(50)),
      errors: Array(sortedErrors),
      events: Array(sortedFeed)
    )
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

  private static func recentJSONLFiles(in root: URL, since: Date?, limit: Int) -> [URL] {
    let fm = FileManager.default
    var isDir: ObjCBool = false
    guard fm.fileExists(atPath: root.path, isDirectory: &isDir), isDir.boolValue else {
      return []
    }
    guard
      let enumerator = fm.enumerator(
        at: root,
        includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey],
        options: [.skipsPackageDescendants]
      )
    else { return [] }

    var files: [(url: URL, mtime: Date)] = []
    for case let url as URL in enumerator {
      guard url.pathExtension == "jsonl" else { continue }
      let vals = try? url.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey])
      guard vals?.isRegularFile == true else { continue }
      let mtime = vals?.contentModificationDate ?? .distantPast
      if let since, mtime < since { continue }
      files.append((url, mtime))
    }
    return files.sorted { $0.mtime > $1.mtime }.prefix(limit).map(\.url)
  }

  private static func readTailLines(from file: URL) -> [Substring] {
    guard let handle = try? FileHandle(forReadingFrom: file) else { return [] }
    defer { try? handle.close() }
    let fileSize = (try? handle.seekToEnd()) ?? 0
    let offset = fileSize > UInt64(maxTailBytesPerFile)
      ? fileSize - UInt64(maxTailBytesPerFile)
      : 0
    _ = try? handle.seek(toOffset: offset)
    guard let data = try? handle.readToEnd(),
      let text = String(data: data, encoding: .utf8)
    else { return [] }
    var lines = text.split(separator: "\n", omittingEmptySubsequences: true)
    if offset > 0 && !lines.isEmpty {
      lines.removeFirst()
    }
    return lines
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
    rawErrors: inout [RawError],
    rawFeed: inout [RawFeed]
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

      if let usage = message["usage"] as? [String: Any] {
        let msgId = message["id"] as? String
        if msgId == nil || seenMessageIds.insert(msgId!).inserted {
          let inp = intValue(usage["input_tokens"])
          let out = intValue(usage["output_tokens"])
          let cRead = intValue(usage["cache_read_input_tokens"])
          let cWrite = intValue(usage["cache_creation_input_tokens"])
          inputTokens += inp
          outputTokens += out
          cacheReadTokens += cRead
          cacheWriteTokens += cWrite
          estimatedCostUSD += estimateCost(
            model: model, input: inp, output: out, cacheRead: cRead, cacheWrite: cWrite
          )
        }
      }

      guard let content = message["content"] as? [[String: Any]] else { continue }
      for block in content {
        let blockType = block["type"] as? String
        if blockType == "tool_use", let name = block["name"] as? String {
          toolCalls += 1
          let inputObj = block["input"] as? [String: Any]
          if name == "Skill", let skillName = inputObj?["skill"] as? String, !skillName.isEmpty {
            skillCalls += 1
            var acc = skillMap[skillName] ?? CounterAcc()
            acc.count += 1
            if acc.lastUsed == nil || ts > acc.lastUsed! { acc.lastUsed = ts }
            acc.subtitle = "Claude Code"
            skillMap[skillName] = acc
            rawFeed.append(
              RawFeed(date: ts, kind: "skill", title: skillName, detail: "Skill", workspace: wsLabel, ok: true)
            )
          } else if name.hasPrefix("mcp__") {
            mcpCalls += 1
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
          rawErrors.append(
            RawError(date: ts, source: "Claude", workspace: wsLabel, title: "Tool Error", detail: errText)
          )
          rawFeed.append(
            RawFeed(date: ts, kind: "error", title: "Tool error", detail: errText, workspace: wsLabel, ok: false)
          )
        }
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
    rawFeed: inout [RawFeed]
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
          estimatedCostUSD += estimateCost(
            model: currentModel, input: inp, output: out, cacheRead: cached, cacheWrite: 0
          )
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
    rawFeed: inout [RawFeed]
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
          estimatedCostUSD += estimateCost(
            model: model, input: inTok, output: outTok, cacheRead: cacheRead, cacheWrite: 0
          )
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
              var acc = skillMap[skillName] ?? CounterAcc(subtitle: "Antigravity")
              acc.count += 1
              if acc.lastUsed == nil || ts > acc.lastUsed! { acc.lastUsed = ts }
              skillMap[skillName] = acc
              rawFeed.append(
                RawFeed(date: ts, kind: "skill", title: skillName, detail: "Antigravity", workspace: wsLabel, ok: true)
              )
            } else if name.hasPrefix("mcp_") || name == "call_mcp_tool" {
              mcpCalls += 1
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
    rawFeed: inout [RawFeed]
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
          estimatedCostUSD += estimateCost(
            model: model, input: inTok, output: outTok, cacheRead: cacheRead, cacheWrite: 0
          )
        }
      }

      if eventType.contains("tool") && (eventType.contains("call") || eventType.contains("start") || eventType.contains("execution")),
        let name = (payload["toolName"] as? String) ?? (payload["name"] as? String), !name.isEmpty
      {
        toolCalls += 1
        if name.hasPrefix("mcp__") || name.hasPrefix("mcp_") {
          mcpCalls += 1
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
}
