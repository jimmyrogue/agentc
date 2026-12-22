import AgentIsolation
import Foundation

// MARK: - Live Flow Channel Filter

enum LiveFlowChannelFilter: String, CaseIterable, Identifiable, Sendable, Hashable {
  case all
  case networkAndDNS
  case mcp
  case hostBridge

  var id: String { rawValue }

  func matches(_ channel: LiveFlowChannel) -> Bool {
    switch self {
    case .all:
      return true
    case .networkAndDNS:
      return channel == .network || channel == .dns
    case .mcp:
      return channel == .mcp
    case .hostBridge:
      return channel == .hostBridge
    }
  }
}

// MARK: - Aggregated Flow Record & Steps

struct LiveFlowStep: Sendable, Equatable, Identifiable {
  let id: String
  let phase: LiveFlowPhase
  let timestamp: Date
  let note: String
  let bytesUp: Int64
  let bytesDown: Int64
}

struct LiveFlowRecord: Sendable, Equatable, Identifiable {
  let id: String
  let sessionId: String?
  let workspacePath: String?
  let workspaceName: String
  let profile: String
  let agent: String
  let channel: LiveFlowChannel
  var phase: LiveFlowPhase
  var title: String
  var subtitle: String?
  var targetKey: String
  var targetLabel: String
  var hops: [LiveFlowHop]
  var bytesUp: Int64
  var bytesDown: Int64
  var ttftMs: Int?
  var durationMs: Int?
  var pathRewritesIn: Int
  var pathRewritesOut: Int
  var cacheHit: Bool
  var statusCode: Int?
  var errorMessage: String?
  var detail: String?
  var hostExec: LiveFlowHostExecInfo?
  var mcpCall: LiveFlowMCPCallInfo? = nil
  let startedAt: Date
  var firstResponseAt: Date?
  var endedAt: Date?
  var lastUpdatedAt: Date
  var steps: [LiveFlowStep]

  var sourceKey: String {
    if let sid = sessionId, !sid.isEmpty {
      return "src:\(sid)"
    }
    return "src:\(workspaceName):\(profile)"
  }

  var sourceLabel: String {
    workspaceName.isEmpty ? "VM" : workspaceName
  }

  var isActive: Bool { phase.isActive }
  var isFailedOrBlocked: Bool { phase == .failed || phase == .blocked }
  var totalRewrites: Int { pathRewritesIn + pathRewritesOut }

  var mcpPackDisplay: String? {
    guard let pack = mcpCall?.pack.trimmingCharacters(in: .whitespacesAndNewlines), !pack.isEmpty else {
      return nil
    }
    return pack.uppercased()
  }

  var mcpToolDisplay: String {
    if let tool = mcpCall?.toolName.trimmingCharacters(in: .whitespacesAndNewlines), !tool.isEmpty {
      return tool
    }
    return title
  }

  /// Non-empty display command line for hostBridge flows, safely handling legacy events
  /// whose `detail` may be empty or contain only arguments.
  var hostDisplayCommand: String {
    if let formatted = hostExec?.formattedCommandLine,
      !formatted.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    {
      return formatted
    }
    if let rawDetail = detail?.trimmingCharacters(in: .whitespacesAndNewlines),
      !rawDetail.isEmpty
    {
      if rawDetail == title || rawDetail.hasPrefix(title + " ") || rawDetail.hasPrefix("Awaiting approval") {
        return rawDetail
      }
      return "\(title) \(rawDetail)"
    }
    return title
  }
}

// MARK: - Stage Nodes & Snapshot

struct LiveFlowSourceNode: Sendable, Equatable, Identifiable {
  let id: String
  let label: String
  let subtitle: String
  let accentIndex: Int
  let activeCount: Int
  let totalCount: Int
  let lastReturnAt: Date?
  let isRunningVM: Bool
}

struct LiveFlowTargetNode: Sendable, Equatable, Identifiable {
  let id: String
  let label: String
  let channel: LiveFlowChannel
  let subtitle: String
  let activeCount: Int
  let totalCount: Int
  let bytesUp: Int64
  let bytesDown: Int64
  let lastLatencyMs: Int?
  let cacheHits: Int
  let rewrites: Int
  let lastError: String?
  let lastErrorAt: Date?
  let lastActivityAt: Date
}

struct LiveFlowStageSnapshot: Sendable, Equatable {
  let sources: [LiveFlowSourceNode]
  let targets: [LiveFlowTargetNode]
  let records: [LiveFlowRecord]
  let focusedRecord: LiveFlowRecord?
  let animatingRecords: [LiveFlowRecord]
  let totalRequests: Int
  let activeCount: Int
  let natAndCacheCount: Int
  let issueCount: Int
  let caption: String
  let generatedAt: Date
}

// MARK: - Privacy Masking

enum LiveFlowPrivacyMask {
  static func maskDomain(_ raw: String) -> String {
    guard !raw.isEmpty else { return raw }
    if raw.hasPrefix("127.0.0.1") || raw == "localhost" || raw == "DNS Cache" || raw == "DoH 443" {
      return raw
    }
    let parts = raw.split(separator: ":")
    let host = String(parts[0])
    let portSuffix = parts.count > 1 ? ":\(parts[1])" : ""
    let labels = host.split(separator: ".")
    if labels.count >= 2 {
      let first = labels[0]
      let head = first.prefix(2)
      let tld = labels.last!
      return "\(head)***.\(tld)\(portSuffix)"
    }
    return "\(host.prefix(2))***\(portSuffix)"
  }

  private static let ipv4Regex: NSRegularExpression? = try? NSRegularExpression(
    pattern: #"\b\d{1,3}(\.\d{1,3}){3}\b"#
  )
  private static let userHomeRegex: NSRegularExpression? = try? NSRegularExpression(
    pattern: #"/Users/[^/\s\"']+"#
  )

  static func maskText(_ text: String) -> String {
    guard text.contains(".") || text.contains("/Users/") else { return text }
    var out = text
    if let regex = ipv4Regex {
      let range = NSRange(out.startIndex..<out.endIndex, in: out)
      out = regex.stringByReplacingMatches(in: out, range: range, withTemplate: "•••.•••.•••.•••")
    }
    if out.contains("/Users/"), let regex = userHomeRegex {
      let range = NSRange(out.startIndex..<out.endIndex, in: out)
      out = regex.stringByReplacingMatches(in: out, range: range, withTemplate: "/Users/•••")
    }
    return out
  }

  static func displayTitle(for record: LiveFlowRecord, masked: Bool) -> String {
    guard masked else { return record.title }
    switch record.channel {
    case .network, .dns:
      return maskDomain(record.title)
    case .mcp, .hostBridge:
      return maskText(record.title)
    }
  }

  static func displayTargetLabel(for label: String, channel: LiveFlowChannel, masked: Bool) -> String {
    guard masked else { return label }
    switch channel {
    case .network, .dns:
      return maskDomain(label)
    case .mcp, .hostBridge:
      return maskText(label)
    }
  }
}

// MARK: - Time-Compressed Replay Engine (Magpie GAP algorithm)

struct LiveFlowReplayItem: Sendable, Equatable {
  let record: LiveFlowRecord
  let index: Int
  let virtualStart: TimeInterval
  let virtualFirstResponse: TimeInterval?
  let virtualEnd: TimeInterval
}

struct LiveFlowReplayPlan: Sendable, Equatable {
  static let maxGapSeconds: TimeInterval = 1.6
  static let minRecordSpanSeconds: TimeInterval = 0.65

  let items: [LiveFlowReplayItem]
  let totalVirtualDuration: TimeInterval
  let realStart: Date

  static func build(from records: [LiveFlowRecord]) -> LiveFlowReplayPlan? {
    let completed = records
      .filter { !$0.isActive }
      .sorted { $0.startedAt < $1.startedAt }
    guard !completed.isEmpty else { return nil }

    let baseReal = completed[0].startedAt
    var rawTimes: [TimeInterval] = []
    for rec in completed {
      let s = rec.startedAt.timeIntervalSince(baseReal)
      let e = max(
        s + minRecordSpanSeconds,
        (rec.endedAt ?? rec.lastUpdatedAt).timeIntervalSince(baseReal)
      )
      rawTimes.append(s)
      rawTimes.append(e)
      if let fr = rec.firstResponseAt {
        let f = fr.timeIntervalSince(baseReal)
        if f > s && f < e { rawTimes.append(f) }
      }
    }

    let sortedTimes = Array(Set(rawTimes)).sorted()
    var virtualTimes: [TimeInterval] = []
    virtualTimes.reserveCapacity(sortedTimes.count)
    var acc: TimeInterval = 0
    for (idx, t) in sortedTimes.enumerated() {
      if idx > 0 {
        acc += min(t - sortedTimes[idx - 1], maxGapSeconds)
      }
      virtualTimes.append(acc)
    }

    func mapVirtual(_ realOffset: TimeInterval) -> TimeInterval {
      if let idx = sortedTimes.firstIndex(of: realOffset) {
        return virtualTimes[idx]
      }
      return acc
    }

    var items: [LiveFlowReplayItem] = []
    items.reserveCapacity(completed.count)
    for (idx, rec) in completed.enumerated() {
      let s = rec.startedAt.timeIntervalSince(baseReal)
      let e = max(
        s + minRecordSpanSeconds,
        (rec.endedAt ?? rec.lastUpdatedAt).timeIntervalSince(baseReal)
      )
      let vs = mapVirtual(s)
      let ve = max(vs + minRecordSpanSeconds, mapVirtual(e))
      let vfr: TimeInterval? = rec.firstResponseAt.map { fr in
        let f = fr.timeIntervalSince(baseReal)
        return (f > s && f < e) ? mapVirtual(f) : (vs + (ve - vs) * 0.45)
      }
      items.append(
        LiveFlowReplayItem(
          record: rec,
          index: idx + 1,
          virtualStart: vs,
          virtualFirstResponse: vfr,
          virtualEnd: ve
        )
      )
    }

    let total = items.map(\.virtualEnd).max() ?? 1.0
    return LiveFlowReplayPlan(items: items, totalVirtualDuration: total + 1.2, realStart: baseReal)
  }

  /// Synthesizes the state of all records visible at virtual time `v`.
  func ghostRecords(at v: TimeInterval, now: Date) -> [LiveFlowRecord] {
    var out: [LiveFlowRecord] = []
    for item in items where item.virtualStart <= v {
      var rec = item.record
      let startedAgo = max(0, v - item.virtualStart)
      if v >= item.virtualEnd {
        // Completed at this point in replay; anchor endedAt relative to `now` so return particle plays!
        let endedAgo = v - item.virtualEnd
        rec.endedAt = now.addingTimeInterval(-endedAgo)
        rec.lastUpdatedAt = rec.endedAt ?? now
      } else if let vfr = item.virtualFirstResponse, v >= vfr {
        rec.phase = .responding
        rec.endedAt = nil
        rec.lastUpdatedAt = now
        let progress = max(0, min(1, (v - vfr) / max(0.05, item.virtualEnd - vfr)))
        rec.bytesDown = Int64(Double(rec.bytesDown) * progress)
      } else {
        rec.phase = .forwarding
        rec.endedAt = nil
        rec.lastUpdatedAt = now
        let progress = max(0, min(1, startedAgo / max(0.05, (item.virtualFirstResponse ?? item.virtualEnd) - item.virtualStart)))
        rec.bytesDown = 0
        rec.bytesUp = Int64(Double(rec.bytesUp) * progress)
      }
      out.append(rec)
    }
    return out.reversed()
  }
}

// MARK: - In-Memory Live Flow Store

/// Pure-memory ring buffer storing recent live flows and synthesizing Magpie-style
/// stage snapshots without touching disk.
struct LiveFlowStore: Sendable {
  static let defaultMaxRecords = 120
  static let maxAloftParticles = 8
  static let maxStageTargets = 6
  static let returnAnimationWindow: TimeInterval = 1.45

  let maxRecords: Int
  private var recordsByID: [String: LiveFlowRecord] = [:]
  private var order: [String] = []  // oldest -> newest
  private var targetSlotOrder: [String] = []  // stable vertical slot order to prevent jumping
  private(set) var totalIngestedCount: Int = 0
  private(set) var lastFocusedID: String? = nil

  init(maxRecords: Int = Self.defaultMaxRecords) {
    self.maxRecords = max(10, maxRecords)
  }

  var recordCount: Int { order.count }

  mutating func clear() {
    recordsByID.removeAll()
    order.removeAll()
    targetSlotOrder.removeAll()
    totalIngestedCount = 0
    lastFocusedID = nil
  }

  /// Auto-retires stale active flows (e.g. if a VM crashed with SIGKILL before emitting `.done`).
  mutating func expireStaleActiveFlows(now: Date = Date(), staleAfter: TimeInterval = 420) {
    for id in order {
      guard var rec = recordsByID[id], rec.isActive else { continue }
      if now.timeIntervalSince(rec.lastUpdatedAt) > staleAfter {
        rec.phase = .done
        rec.endedAt = rec.lastUpdatedAt
        recordsByID[id] = rec
      }
    }
  }

  mutating func ingest(_ event: LiveFlowEvent, knownSessions: [String: (workspace: String, profile: String, agent: String)] = [:]) {
    let sessionMeta = event.sessionId.flatMap { knownSessions[$0] }
    let resolvedWS =
      (event.workspaceName?.isEmpty == false ? event.workspaceName : nil)
      ?? event.workspacePath.map { URL(fileURLWithPath: $0).lastPathComponent }
      ?? sessionMeta?.workspace
      ?? "agentc"
    let resolvedProfile =
      (event.profile?.isEmpty == false ? event.profile : nil)
      ?? sessionMeta?.profile
      ?? "default"
    let resolvedAgent =
      (event.agent?.isEmpty == false ? event.agent : nil)
      ?? sessionMeta?.agent
      ?? "claude"

    let stepNote = Self.stepDescription(for: event)
    let step = LiveFlowStep(
      id: "\(event.id)-\(event.phase.rawValue)-\(Int(event.timestamp.timeIntervalSince1970 * 1000))",
      phase: event.phase,
      timestamp: event.timestamp,
      note: stepNote,
      bytesUp: event.bytesUp,
      bytesDown: event.bytesDown
    )

    if var existing = recordsByID[event.id] {
      // Never regress a terminal flow back to an active phase if packets arrive slightly out of order.
      if existing.phase.isTerminal && event.phase.isActive {
        return
      }
      let phaseChanged = existing.phase != event.phase
      existing.phase = event.phase
      if !event.title.isEmpty { existing.title = event.title }
      if let sub = event.subtitle, !sub.isEmpty { existing.subtitle = sub }
      if !event.targetKey.isEmpty { existing.targetKey = event.targetKey }
      if !event.targetLabel.isEmpty { existing.targetLabel = event.targetLabel }
      if !event.hops.isEmpty { existing.hops = event.hops }
      existing.bytesUp = max(existing.bytesUp, event.bytesUp)
      existing.bytesDown = max(existing.bytesDown, event.bytesDown)
      if let ttft = event.ttftMs { existing.ttftMs = existing.ttftMs ?? ttft }
      if let dur = event.durationMs { existing.durationMs = dur }
      existing.pathRewritesIn = max(existing.pathRewritesIn, event.pathRewritesIn)
      existing.pathRewritesOut = max(existing.pathRewritesOut, event.pathRewritesOut)
      existing.cacheHit = existing.cacheHit || event.cacheHit
      if let status = event.statusCode { existing.statusCode = status }
      if let err = event.errorMessage, !err.isEmpty { existing.errorMessage = err }
      if let detail = event.detail, !detail.isEmpty { existing.detail = detail }
      if let incoming = event.hostExec {
        if let prev = existing.hostExec {
          existing.hostExec = LiveFlowHostExecInfo(
            command: incoming.command.isEmpty ? prev.command : incoming.command,
            arguments: incoming.arguments.isEmpty ? prev.arguments : incoming.arguments,
            argumentsTruncated: incoming.arguments.isEmpty
              ? prev.argumentsTruncated : incoming.argumentsTruncated,
            cwd: incoming.cwd ?? prev.cwd,
            hostPath: incoming.hostPath ?? prev.hostPath,
            authorization: incoming.authorization ?? prev.authorization,
            reason: incoming.reason ?? prev.reason,
            pathRewrites: incoming.pathRewrites.isEmpty ? prev.pathRewrites : incoming.pathRewrites
          )
        } else {
          existing.hostExec = incoming
        }
      }
      if let incomingMCP = event.mcpCall {
        if let prev = existing.mcpCall {
          existing.mcpCall = LiveFlowMCPCallInfo(
            traceId: incomingMCP.traceId.isEmpty ? prev.traceId : incomingMCP.traceId,
            pack: incomingMCP.pack.isEmpty ? prev.pack : incomingMCP.pack,
            toolName: incomingMCP.toolName.isEmpty ? prev.toolName : incomingMCP.toolName,
            readOnly: incomingMCP.readOnly || prev.readOnly,
            argumentsPreview: incomingMCP.argumentsPreview ?? prev.argumentsPreview,
            approval: incomingMCP.approval ?? prev.approval,
            resultPreview: incomingMCP.resultPreview ?? prev.resultPreview
          )
        } else {
          existing.mcpCall = incomingMCP
        }
      }
      if event.phase == .responding && existing.firstResponseAt == nil {
        existing.firstResponseAt = event.timestamp
      }
      if event.phase.isTerminal {
        existing.endedAt = event.timestamp
        if existing.durationMs == nil {
          existing.durationMs = max(0, Int(event.timestamp.timeIntervalSince(existing.startedAt) * 1000))
        }
      }
      existing.lastUpdatedAt = event.timestamp
      if phaseChanged || existing.steps.isEmpty {
        existing.steps.append(step)
      } else if let lastIdx = existing.steps.indices.last {
        existing.steps[lastIdx] = step
      }
      recordsByID[event.id] = existing
    } else {
      totalIngestedCount += 1
      let record = LiveFlowRecord(
        id: event.id,
        sessionId: event.sessionId,
        workspacePath: event.workspacePath,
        workspaceName: resolvedWS,
        profile: resolvedProfile,
        agent: resolvedAgent,
        channel: event.channel,
        phase: event.phase,
        title: event.title,
        subtitle: event.subtitle,
        targetKey: event.targetKey,
        targetLabel: event.targetLabel,
        hops: event.hops,
        bytesUp: event.bytesUp,
        bytesDown: event.bytesDown,
        ttftMs: event.ttftMs,
        durationMs: event.durationMs,
        pathRewritesIn: event.pathRewritesIn,
        pathRewritesOut: event.pathRewritesOut,
        cacheHit: event.cacheHit,
        statusCode: event.statusCode,
        errorMessage: event.errorMessage,
        detail: event.detail,
        hostExec: event.hostExec,
        mcpCall: event.mcpCall,
        startedAt: event.timestamp,
        firstResponseAt: event.phase == .responding ? event.timestamp : nil,
        endedAt: event.phase.isTerminal ? event.timestamp : nil,
        lastUpdatedAt: event.timestamp,
        steps: [step]
      )
      recordsByID[event.id] = record
      order.append(event.id)
      if order.count > maxRecords {
        let dropCount = order.count - maxRecords
        for droppedID in order.prefix(dropCount) {
          recordsByID.removeValue(forKey: droppedID)
        }
        order.removeFirst(dropCount)
      }
    }
  }

  /// Builds a Magpie-style stage snapshot for the current live or replayed records.
  mutating func buildSnapshot(
    channelFilter: LiveFlowChannelFilter = .all,
    workspaceFilter: String = "",
    pinnedID: String? = nil,
    runningVMs: [VMInstanceSnapshot] = [],
    overrideRecords: [LiveFlowRecord]? = nil,
    now: Date = Date()
  ) -> LiveFlowStageSnapshot {
    let baseRecords: [LiveFlowRecord]
    if let overrideRecords {
      baseRecords = overrideRecords
    } else {
      baseRecords = order.reversed().compactMap { recordsByID[$0] }
    }

    let filtered = baseRecords.filter { rec in
      guard channelFilter.matches(rec.channel) else { return false }
      if !workspaceFilter.isEmpty, let ws = rec.workspacePath, !ws.isEmpty, ws != workspaceFilter {
        return false
      }
      return true
    }

    // 1. Focused record with Magpie-style `told()` stability (no jitter across concurrent calls)
    let focused: LiveFlowRecord?
    if let pinnedID, let match = filtered.first(where: { $0.id == pinnedID }) {
      focused = match
    } else if let prevID = lastFocusedID,
      let prev = filtered.first(where: { $0.id == prevID }),
      prev.isActive
    {
      focused = prev
    } else {
      focused = filtered.first(where: { $0.isActive }) ?? filtered.first
    }
    if overrideRecords == nil {
      lastFocusedID = focused?.id
    }

    // 2. Source nodes (left column): include running VMs + any sources in filtered records
    var sourceMap: [String: (label: String, subtitle: String, active: Int, total: Int, lastReturn: Date?, running: Bool)] = [:]
    var sourceOrder: [String] = []
    for vm in runningVMs {
      if !workspaceFilter.isEmpty && vm.workspacePath != workspaceFilter { continue }
      let key = "src:\(vm.sessionId)"
      sourceMap[key] = (
        label: vm.workspaceName,
        subtitle: "\(vm.primaryAgent) · \(vm.profile)",
        active: 0,
        total: 0,
        lastReturn: nil,
        running: true
      )
      sourceOrder.append(key)
    }
    for rec in filtered {
      let key = rec.sourceKey
      if var existing = sourceMap[key] {
        existing.total += 1
        if rec.isActive { existing.active += 1 }
        if let ended = rec.endedAt, existing.lastReturn == nil || ended > existing.lastReturn! {
          existing.lastReturn = ended
        }
        sourceMap[key] = existing
      } else {
        sourceMap[key] = (
          label: rec.sourceLabel,
          subtitle: "\(rec.agent) · \(rec.profile)",
          active: rec.isActive ? 1 : 0,
          total: 1,
          lastReturn: rec.endedAt,
          running: false
        )
        sourceOrder.append(key)
      }
    }
    let sources: [LiveFlowSourceNode] = sourceOrder.prefix(6).enumerated().compactMap { idx, key in
      guard let s = sourceMap[key] else { return nil }
      return LiveFlowSourceNode(
        id: key,
        label: s.label,
        subtitle: s.subtitle,
        accentIndex: idx,
        activeCount: s.active,
        totalCount: s.total,
        lastReturnAt: s.lastReturn,
        isRunningVM: s.running
      )
    }

    // 3. Target nodes (right column): aggregate by targetKey, sort active first then most recent, cap to 8
    struct TargetAgg {
      var label: String
      var channel: LiveFlowChannel
      var subtitle: String
      var active: Int
      var total: Int
      var bytesUp: Int64
      var bytesDown: Int64
      var lastLatencyMs: Int?
      var cacheHits: Int
      var rewrites: Int
      var lastError: String?
      var lastErrorAt: Date?
      var lastActivity: Date
    }
    var targetMap: [String: TargetAgg] = [:]
    for rec in filtered {
      if var agg = targetMap[rec.targetKey] {
        agg.total += 1
        if rec.isActive { agg.active += 1 }
        agg.bytesUp += rec.bytesUp
        agg.bytesDown += rec.bytesDown
        if rec.cacheHit { agg.cacheHits += 1 }
        agg.rewrites += rec.totalRewrites
        if rec.lastUpdatedAt > agg.lastActivity {
          agg.lastActivity = rec.lastUpdatedAt
          if let sub = rec.subtitle, !sub.isEmpty { agg.subtitle = sub }
          if let ms = rec.durationMs ?? rec.ttftMs { agg.lastLatencyMs = ms }
        }
        if rec.isFailedOrBlocked, let err = rec.errorMessage {
          if agg.lastErrorAt == nil || rec.lastUpdatedAt > agg.lastErrorAt! {
            agg.lastError = err
            agg.lastErrorAt = rec.lastUpdatedAt
          }
        }
        targetMap[rec.targetKey] = agg
      } else {
        targetMap[rec.targetKey] = TargetAgg(
          label: rec.targetLabel,
          channel: rec.channel,
          subtitle: rec.subtitle ?? rec.detail ?? "",
          active: rec.isActive ? 1 : 0,
          total: 1,
          bytesUp: rec.bytesUp,
          bytesDown: rec.bytesDown,
          lastLatencyMs: rec.durationMs ?? rec.ttftMs,
          cacheHits: rec.cacheHit ? 1 : 0,
          rewrites: rec.totalRewrites,
          lastError: rec.isFailedOrBlocked ? rec.errorMessage : nil,
          lastErrorAt: rec.isFailedOrBlocked ? rec.lastUpdatedAt : nil,
          lastActivity: rec.lastUpdatedAt
        )
      }
    }

    var nodesByKey: [String: LiveFlowTargetNode] = [:]
    for (key, agg) in targetMap {
      nodesByKey[key] = LiveFlowTargetNode(
        id: key,
        label: agg.label,
        channel: agg.channel,
        subtitle: agg.subtitle,
        activeCount: agg.active,
        totalCount: agg.total,
        bytesUp: agg.bytesUp,
        bytesDown: agg.bytesDown,
        lastLatencyMs: agg.lastLatencyMs,
        cacheHits: agg.cacheHits,
        rewrites: agg.rewrites,
        lastError: agg.lastError,
        lastErrorAt: agg.lastErrorAt,
        lastActivityAt: agg.lastActivity
      )
    }

    // Determine the top-N relevant targets (active first, then most recent, always keeping focused)
    let rankedKeys = nodesByKey.values
      .sorted { lhs, rhs in
        if (lhs.activeCount > 0) != (rhs.activeCount > 0) {
          return lhs.activeCount > 0
        }
        return lhs.lastActivityAt > rhs.lastActivityAt
      }
      .map(\.id)

    let cap = Self.maxStageTargets
    var desiredKeys = Array(rankedKeys.prefix(cap))
    if let focused, nodesByKey[focused.targetKey] != nil, !desiredKeys.contains(focused.targetKey) {
      if desiredKeys.count >= cap {
        desiredKeys[cap - 1] = focused.targetKey
      } else {
        desiredKeys.append(focused.targetKey)
      }
    }

    // Preserve existing vertical slot positions so wires & particles never jump vertically
    let desiredSet = Set(desiredKeys)
    var stableSlots = targetSlotOrder.filter { desiredSet.contains($0) }
    for key in desiredKeys where !stableSlots.contains(key) {
      stableSlots.append(key)
    }
    if overrideRecords == nil {
      targetSlotOrder = stableSlots
    }
    let targets: [LiveFlowTargetNode] = stableSlots.compactMap { nodesByKey[$0] }

    // 4. Animating records (active OR completed within returnAnimationWindow), capped to ALOFT = 8
    let animating = filtered.filter { rec in
      if rec.isActive { return true }
      if let ended = rec.endedAt, now.timeIntervalSince(ended) <= Self.returnAnimationWindow {
        return true
      }
      return false
    }.prefix(Self.maxAloftParticles)

    let activeCount = filtered.filter(\.isActive).count
    let natAndCacheCount = filtered.reduce(0) { $0 + $1.totalRewrites + ($1.cacheHit ? 1 : 0) }
    let issueCount = filtered.filter(\.isFailedOrBlocked).count

    let caption = Self.buildCaption(for: focused)

    return LiveFlowStageSnapshot(
      sources: sources,
      targets: targets,
      records: filtered,
      focusedRecord: focused,
      animatingRecords: Array(animating),
      totalRequests: filtered.count,
      activeCount: activeCount,
      natAndCacheCount: natAndCacheCount,
      issueCount: issueCount,
      caption: caption,
      generatedAt: now
    )
  }

  private static func stepDescription(for event: LiveFlowEvent) -> String {
    switch event.phase {
    case .started:
      return event.detail ?? "Entered gateway"
    case .forwarding:
      return event.subtitle ?? "Forwarding to \(event.targetLabel)"
    case .responding:
      if let ttft = event.ttftMs {
        return "First byte in \(ttft)ms"
      }
      return "Streaming response"
    case .blocked:
      return event.errorMessage ?? "Blocked by policy"
    case .failed:
      return event.errorMessage ?? "Failed"
    case .done:
      if event.cacheHit {
        return "Served from in-memory DNS cache (0ms)"
      }
      if let dur = event.durationMs {
        return "Completed in \(dur)ms"
      }
      return "Completed"
    }
  }

  private static func buildCaption(for record: LiveFlowRecord?) -> String {
    guard let r = record else {
      return ""
    }
    var parts: [String] = [r.title]
    if let sub = r.subtitle, !sub.isEmpty {
      parts.append(sub)
    }
    switch r.phase {
    case .started:
      parts.append(r.detail ?? "starting")
    case .forwarding:
      parts.append("outbound")
    case .responding:
      if let ttft = r.ttftMs {
        parts.append("TTFT \(ttft)ms")
      }
      if r.bytesUp > 0 || r.bytesDown > 0 {
        parts.append("↑\(formatBytesCompact(r.bytesUp)) ↓\(formatBytesCompact(r.bytesDown))")
      }
    case .done:
      if r.cacheHit {
        parts.append("0ms cache hit")
      } else if let ms = r.durationMs {
        parts.append("\(ms)ms")
      }
      if r.bytesUp > 0 || r.bytesDown > 0 {
        parts.append("↑\(formatBytesCompact(r.bytesUp)) ↓\(formatBytesCompact(r.bytesDown))")
      }
    case .blocked, .failed:
      parts.append(r.errorMessage ?? r.phase.rawValue)
    }
    return parts.joined(separator: " · ")
  }

  static func formatBytesCompact(_ bytes: Int64) -> String {
    if bytes < 1024 { return "\(bytes)B" }
    let kb = Double(bytes) / 1024.0
    if kb < 1024 { return String(format: "%.1fKB", kb) }
    return String(format: "%.1fMB", kb / 1024.0)
  }
}
