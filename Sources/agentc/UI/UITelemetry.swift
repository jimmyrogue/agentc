import AgentIsolation
import Foundation
import Synchronization

#if canImport(Darwin)
  import Darwin
#elseif canImport(Glibc)
  import Glibc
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

struct MonitorDomainItem: Codable, Sendable, Equatable, Identifiable {
  let host: String
  let port: Int?
  let kind: String
  let route: String?
  let count: Int
  let errorCount: Int
  let totalBytes: Int
  let lastSeenAt: String?

  var id: String {
    kind == "dns" ? "dns:\(host)" : "\(kind):\(host):\(port ?? 0)"
  }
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

struct MonitorOTelHint: Codable, Sendable, Equatable {
  let key: String
  let value: String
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
  var sensitiveHints: [MonitorOTelHint] = []
  var rowID: String = ""

  var uiID: String {
    rowID.isEmpty ? id : rowID
  }

  private enum CodingKeys: String, CodingKey {
    case id, timestamp, sessionId, workspace, path, signalKind, eventName, summary
    case isError, rawJSON, markTag, markNote, sensitiveHints
  }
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

enum FastISO8601 {
  nonisolated(unsafe) private static let fallbackBasic: ISO8601DateFormatter = {
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime]
    return f
  }()

  nonisolated(unsafe) private static let fallbackFrac: ISO8601DateFormatter = {
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return f
  }()

  private static let fallbackLock = Mutex(())

  @inline(__always)
  static func daysFromCivil(year yRaw: Int, month m: Int, day d: Int) -> Int64 {
    let y = yRaw - (m <= 2 ? 1 : 0)
    let era = (y >= 0 ? y : y - 399) / 400
    let yoe = y - era * 400
    let doy = (153 * (m + (m > 2 ? -3 : 9)) + 2) / 5 + d - 1
    let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
    return Int64(era) * 146_097 + Int64(doe) - 719_468
  }

  @inline(__always)
  static func civilFromDays(_ zRaw: Int64) -> (year: Int, month: Int, day: Int) {
    let z = zRaw + 719_468
    let era = (z >= 0 ? z : z - 146_096) / 146_097
    let doe = Int(z - era * 146_097)
    let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146_096) / 365
    let y = Int(era) * 400 + yoe
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
    let mp = (5 * doy + 2) / 153
    let d = doy - (153 * mp + 2) / 5 + 1
    let m = mp + (mp < 10 ? 3 : -9)
    return (y + (m <= 2 ? 1 : 0), m, d)
  }

  @inline(__always)
  private static func digit(_ b: UInt8) -> Int? {
    guard b >= 0x30 && b <= 0x39 else { return nil }
    return Int(b - 0x30)
  }

  @inline(__always)
  private static func twoDigits(_ bytes: UnsafeBufferPointer<UInt8>, _ idx: Int) -> Int? {
    guard let a = digit(bytes[idx]), let b = digit(bytes[idx + 1]) else { return nil }
    return a * 10 + b
  }

  static func parse(_ raw: String?) -> Date? {
    guard var str = raw else { return nil }
    if let parsed = str.withUTF8({ parseUTF8($0) }) {
      return parsed
    }
    guard !str.isEmpty else { return nil }
    return fallbackLock.withLock { _ in
      fallbackFrac.date(from: str) ?? fallbackBasic.date(from: str)
    }
  }

  private static func parseUTF8(_ buf: UnsafeBufferPointer<UInt8>) -> Date? {
    var start = 0
    var end = buf.count
    while start < end && (buf[start] == 0x20 || buf[start] == 0x09) { start += 1 }
    while end > start && (buf[end - 1] == 0x20 || buf[end - 1] == 0x09 || buf[end - 1] == 0x0D) {
      end -= 1
    }
    let len = end - start
    guard len >= 19 else { return nil }

    guard
      let y0 = digit(buf[start]),
      let y1 = digit(buf[start + 1]),
      let y2 = digit(buf[start + 2]),
      let y3 = digit(buf[start + 3]),
      buf[start + 4] == 0x2D,
      let month = twoDigits(buf, start + 5),
      buf[start + 7] == 0x2D,
      let day = twoDigits(buf, start + 8),
      (buf[start + 10] == 0x54 || buf[start + 10] == 0x74 || buf[start + 10] == 0x20),
      let hour = twoDigits(buf, start + 11),
      buf[start + 13] == 0x3A,
      let minute = twoDigits(buf, start + 14),
      buf[start + 16] == 0x3A,
      let second = twoDigits(buf, start + 17)
    else { return nil }

    guard (1...12).contains(month), (1...31).contains(day),
      hour <= 23, minute <= 59, second <= 60
    else { return nil }

    let year = y0 * 1000 + y1 * 100 + y2 * 10 + y3
    var cursor = start + 19
    var fractionalSeconds = 0.0

    if cursor < end && (buf[cursor] == 0x2E || buf[cursor] == 0x2C) {
      cursor += 1
      var scale = 0.1
      var digitsRead = 0
      while cursor < end, let d = digit(buf[cursor]) {
        if digitsRead < 9 {
          fractionalSeconds += Double(d) * scale
          scale *= 0.1
        }
        digitsRead += 1
        cursor += 1
      }
      if digitsRead == 0 { return nil }
    }

    var tzOffsetSeconds = 0
    if cursor < end {
      let tzLead = buf[cursor]
      if tzLead == 0x5A || tzLead == 0x7A {
        cursor += 1
      } else if tzLead == 0x2B || tzLead == 0x2D {
        let sign = (tzLead == 0x2D) ? -1 : 1
        cursor += 1
        guard cursor + 2 <= end, let tzH = twoDigits(buf, cursor) else { return nil }
        cursor += 2
        var tzM = 0
        if cursor < end && buf[cursor] == 0x3A {
          cursor += 1
          guard cursor + 2 <= end, let m = twoDigits(buf, cursor) else { return nil }
          tzM = m
          cursor += 2
        } else if cursor + 2 <= end, let m = twoDigits(buf, cursor) {
          tzM = m
          cursor += 2
        }
        tzOffsetSeconds = sign * (tzH * 3600 + tzM * 60)
      } else {
        return nil
      }
    }
    guard cursor == end else { return nil }

    let days = daysFromCivil(year: year, month: month, day: day)
    let epochSeconds = days * 86_400 + Int64(hour * 3600 + minute * 60 + second - tzOffsetSeconds)
    return Date(timeIntervalSince1970: Double(epochSeconds) + fractionalSeconds)
  }

  static func formatBasic(_ date: Date) -> String {
    let totalSec = Int64(date.timeIntervalSince1970.rounded(.towardZero))
    var days = totalSec / 86_400
    var rem = Int(totalSec % 86_400)
    if rem < 0 {
      rem += 86_400
      days -= 1
    }
    let (year, month, day) = civilFromDays(days)
    let hour = rem / 3600
    let minute = (rem % 3600) / 60
    let second = rem % 60

    var bytes: [UInt8] = Array(repeating: 0x30, count: 20)
    let y = max(0, min(9999, year))
    bytes[0] = UInt8(0x30 + (y / 1000) % 10)
    bytes[1] = UInt8(0x30 + (y / 100) % 10)
    bytes[2] = UInt8(0x30 + (y / 10) % 10)
    bytes[3] = UInt8(0x30 + y % 10)
    bytes[4] = 0x2D
    bytes[5] = UInt8(0x30 + (month / 10) % 10)
    bytes[6] = UInt8(0x30 + month % 10)
    bytes[7] = 0x2D
    bytes[8] = UInt8(0x30 + (day / 10) % 10)
    bytes[9] = UInt8(0x30 + day % 10)
    bytes[10] = 0x54
    bytes[11] = UInt8(0x30 + (hour / 10) % 10)
    bytes[12] = UInt8(0x30 + hour % 10)
    bytes[13] = 0x3A
    bytes[14] = UInt8(0x30 + (minute / 10) % 10)
    bytes[15] = UInt8(0x30 + minute % 10)
    bytes[16] = 0x3A
    bytes[17] = UInt8(0x30 + (second / 10) % 10)
    bytes[18] = UInt8(0x30 + second % 10)
    bytes[19] = 0x5A
    return String(decoding: bytes, as: UTF8.self)
  }
}

private struct FlexibleInt: Decodable {
  let value: Int

  init(from decoder: Decoder) throws {
    let c = try decoder.singleValueContainer()
    if let i = try? c.decode(Int.self) {
      self.value = i
    } else if let d = try? c.decode(Double.self) {
      self.value = Int(d)
    } else if let s = try? c.decode(String.self), let i = Int(s) {
      self.value = i
    } else {
      self.value = 0
    }
  }
}

private struct FlexibleErrorText: Decodable {
  let text: String?

  private struct InnerBlock: Decodable {
    let text: String?
    let message: String?
    let error: String?
  }

  init(from decoder: Decoder) throws {
    let c = try decoder.singleValueContainer()
    if let s = try? c.decode(String.self) {
      self.text = s
      return
    }
    if let arr = try? c.decode([InnerBlock].self) {
      let joined = arr.compactMap(\.text).joined(separator: " ")
      self.text = joined.isEmpty ? nil : joined
      return
    }
    if let obj = try? c.decode(InnerBlock.self) {
      self.text = obj.message ?? obj.error ?? obj.text
      return
    }
    self.text = nil
  }
}

private struct ClaudeUsageDTO: Decodable {
  let input_tokens: FlexibleInt?
  let output_tokens: FlexibleInt?
  let cache_read_input_tokens: FlexibleInt?
  let cache_creation_input_tokens: FlexibleInt?
  let cache_creation: ClaudeCacheCreationDTO?
}

private struct ClaudeCacheCreationDTO: Decodable {
  let ephemeral_1h_input_tokens: FlexibleInt?
}

private struct ClaudeToolInputLiteDTO: Decodable {
  let skill: String?
  let file_path: String?
  let path: String?
}

private struct ClaudeBlockLiteDTO: Decodable {
  let type: String?
  let id: String?
  let thinking: String?
  let name: String?
  let input: ClaudeToolInputLiteDTO?
  let tool_use_id: String?
  let is_error: Bool?
  let content: FlexibleErrorText?
}

private enum ClaudeContentLiteDTO: Decodable {
  case string(String)
  case blocks([ClaudeBlockLiteDTO])
  case other

  init(from decoder: Decoder) throws {
    let c = try decoder.singleValueContainer()
    if let s = try? c.decode(String.self) {
      self = .string(s)
    } else if let arr = try? c.decode([ClaudeBlockLiteDTO].self) {
      self = .blocks(arr)
    } else {
      self = .other
    }
  }
}

private struct ClaudeMessageLiteDTO: Decodable {
  let id: String?
  let model: String?
  let usage: ClaudeUsageDTO?
  let content: ClaudeContentLiteDTO?
}

private struct ClaudeTranscriptLineDTO: Decodable {
  let timestamp: String?
  let cwd: String?
  let type: String?
  let error: FlexibleErrorText?
  let message: ClaudeMessageLiteDTO?
}

private struct CodexLastUsageDTO: Decodable {
  let input_tokens: FlexibleInt?
  let output_tokens: FlexibleInt?
  let cached_input_tokens: FlexibleInt?
}

private struct CodexInfoDTO: Decodable {
  let last_token_usage: CodexLastUsageDTO?
}

private struct CodexPayloadLiteDTO: Decodable {
  let cwd: String?
  let model: String?
  let type: String?
  let name: String?
  let call_id: String?
  let output: FlexibleErrorText?
  let message: FlexibleErrorText?
  let reason: FlexibleErrorText?
  let info: CodexInfoDTO?
}

private struct CodexTranscriptLineDTO: Decodable {
  let timestamp: String?
  let type: String?
  let payload: CodexPayloadLiteDTO?
}

private struct AntigravityToolArgsLiteDTO: Decodable {
  let Path: String?
  let ServerName: String?
  let ToolName: String?
}

private struct AntigravityToolCallLiteDTO: Decodable {
  let name: String?
  let args: AntigravityToolArgsLiteDTO?
}

private struct AntigravityTranscriptLineDTO: Decodable {
  let created_at: String?
  let type: String?
  let status: String?
  let model: String?
  let content: String?
  let error: FlexibleErrorText?
  let input_tokens: FlexibleInt?
  let output_tokens: FlexibleInt?
  let cache_read_tokens: FlexibleInt?
  let tool_calls: [AntigravityToolCallLiteDTO]?
}

private struct CopilotUsageLiteDTO: Decodable {
  let input_tokens: FlexibleInt?
  let prompt_tokens: FlexibleInt?
  let output_tokens: FlexibleInt?
  let completion_tokens: FlexibleInt?
  let cache_read_input_tokens: FlexibleInt?
  let cached_tokens: FlexibleInt?
}

private struct CopilotDataLiteDTO: Decodable {
  let cwd: String?
  let model: String?
  let usage: CopilotUsageLiteDTO?
  let toolName: String?
  let name: String?
  let error: FlexibleErrorText?
  let message: FlexibleErrorText?
}

private struct CopilotTranscriptLineDTO: Decodable {
  let timestamp: String?
  let created_at: String?
  let type: String?
  let cwd: String?
  let model: String?
  let usage: CopilotUsageLiteDTO?
  let toolName: String?
  let name: String?
  let error: FlexibleErrorText?
  let message: FlexibleErrorText?
  let data: CopilotDataLiteDTO?
}

enum UITelemetry {
  private static let maxLogFilesPerAgent = 40
  private static let maxTailBytesPerFile = 16 * 1024 * 1024
  private static let maxIncrementalAppendBytes = 8 * 1024 * 1024

  private struct SnapshotCacheKey: Hashable, Sendable {
    let telemetryDir: String
    let profilesDir: String
    let window: String
    let workspaceFilter: String?
  }

  private struct SnapshotCacheEntry: Sendable {
    let fingerprint: String
    let cachedAt: TimeInterval
    let response: MonitorResponse
  }

  private enum ToolSampleKind: Sendable {
    case skill
    case mcp
    case tool
  }

  private struct UsageSample: Sendable {
    let date: Date
    let cwd: String?
    let model: String
    let input: Int
    let output: Int
    let cacheRead: Int
    let cacheWrite: Int
    let costUSD: Double
  }

  private struct ThinkingSample: Sendable {
    let date: Date
    let cwd: String?
    let chars: Int
  }

  private struct ToolSample: Sendable {
    let date: Date
    let cwd: String?
    let wsLabel: String?
    let kind: ToolSampleKind
    let name: String
    let subtitle: String?
    let feedTitle: String?
    let feedDetail: String?
    var countsAsToolCall: Bool = true
    var finishedAt: Date?
    var failed: Bool = false
  }

  private struct ErrorSample: Sendable {
    let date: Date
    let cwd: String?
    let wsLabel: String?
    let source: String
    let title: String
    let detail: String?
    let feedTitle: String
    let isRateLimit: Bool
  }

  private struct IncrementalTelemetryFileState: Sendable {
    var inode: UInt64
    var fileSize: UInt64
    var modifiedAtNs: Int64
    var byteOffset: UInt64
    var sessionCwd: String?
    var currentModel: String
    var seenMessageIds: Set<String>
    /// Tool call id -> index in `tools`, to attach a result to its call.
    var toolIndexByCallId: [String: Int] = [:]
    var usages: [UsageSample]
    var thinkings: [ThinkingSample]
    var tools: [ToolSample]
    var errors: [ErrorSample]
  }

  private struct CachedOTelRecord: Sendable {
    let id: String
    let lineOffset: UInt64
    let date: Date
    let timestamp: String
    let sessionId: String?
    let workspacePath: String?
    let workspaceName: String?
    let path: String
    let signalKind: String
    let eventName: String
    let summary: String
    let isError: Bool
    let prettyJSON: String
    let sensitiveHints: [MonitorOTelHint]
  }

  private struct IncrementalOTelFileState: Sendable {
    var inode: UInt64
    var fileSize: UInt64
    var modifiedAtNs: Int64
    var byteOffset: UInt64
    var records: [CachedOTelRecord]
  }

  private static let snapshotCache = Mutex<[SnapshotCacheKey: SnapshotCacheEntry]>([:])
  private static let transcriptFileCache = Mutex<[String: IncrementalTelemetryFileState]>([:])
  private static let otelFileCache = Mutex<[String: IncrementalOTelFileState]>([:])

  static func invalidateSnapshotCache() {
    snapshotCache.withLock { $0.removeAll() }
    transcriptFileCache.withLock { $0.removeAll() }
    otelFileCache.withLock { $0.removeAll() }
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
    let nowRef = now.timeIntervalSinceReferenceDate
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
    case (let w?, let c?): sinceDate = max(w, c)
    case (let w?, nil): sinceDate = w
    case (nil, let c?): sinceDate = c
    case (nil, nil): sinceDate = nil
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
      clearedSince.map { "c\(Int($0.timeIntervalSince1970))" } ?? "c0"
    ]
    appendDirectoryFingerprint(store.baseDirectory, into: &fpParts)
    for home in profileHomes {
      claudeFiles.append(
        contentsOf: recentJSONLFiles(
          in: home.appendingPathComponent(".claude/projects", isDirectory: true),
          since: sinceDate,
          limit: maxLogFilesPerAgent,
          fingerprint: &fpParts
        )
      )
      codexFiles.append(
        contentsOf: recentJSONLFiles(
          in: home.appendingPathComponent(".codex/sessions", isDirectory: true),
          since: sinceDate,
          limit: maxLogFilesPerAgent,
          fingerprint: &fpParts
        )
      )
      agyFiles.append(
        contentsOf: recentJSONLFiles(
          in: home.appendingPathComponent(".gemini/antigravity-cli/brain", isDirectory: true),
          since: sinceDate,
          limit: maxLogFilesPerAgent,
          fileNameFilter: "transcript.jsonl",
          fingerprint: &fpParts
        )
      )
      copilotFiles.append(
        contentsOf: recentJSONLFiles(
          in: home.appendingPathComponent(".copilot/session-state", isDirectory: true),
          since: sinceDate,
          limit: maxLogFilesPerAgent,
          fingerprint: &fpParts
        )
      )
    }

    let cacheKey = SnapshotCacheKey(
      telemetryDir: store.baseDirectory.path,
      profilesDir: profilesDir.path,
      window: normalizedWindow,
      workspaceFilter: activeFilter
    )
    let fingerprint = fpParts.joined(separator: "|")
    if let cached = snapshotCache.withLock({ $0[cacheKey] }),
      cached.fingerprint == fingerprint,
      (normalizedWindow == "all" || (nowRef - cached.cachedAt) < 120.0)
    {
      if cached.response.totals.runningSessions == 0 {
        return cached.response
      }
      let updatedSessions = cached.response.sessions.map { item -> MonitorSessionItem in
        guard item.status == "running", let started = FastISO8601.parse(item.startedAt) else {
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

    let tzOffsetSec = TimeZone.current.secondsFromGMT(for: now)
    @inline(__always)
    func localHour(for date: Date) -> Int {
      let localSec = Int64(date.timeIntervalSince1970) + Int64(tzOffsetSec)
      var rem = Int(localSec % 86_400)
      if rem < 0 { rem += 86_400 }
      return rem / 3600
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
    let oneHourAgo = now.addingTimeInterval(-3600)

    var skillMap: [String: CounterAcc] = [:]
    var mcpMap: [String: CounterAcc] = [:]
    var toolMap: [String: CounterAcc] = [:]
    var domainMap: [String: DomainAcc] = [:]
    var rawErrors: [RawError] = []
    var rawFeed: [RawFeed] = []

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
      } else if rec.failed {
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
          startedAt: FastISO8601.formatBasic(rec.startedAt),
          endedAt: rec.endedAt.map(FastISO8601.formatBasic),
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

    // Counted once the transcripts are read, which list most of the same calls.
    var recordedMCPCalls: [TelemetryEvent] = []
    for event in store.loadEvents(since: sinceDate) {
      if activeFilter != nil, let ws = event.workspacePath, !ws.isEmpty, !matchesWorkspace(ws) {
        continue
      }
      let wsName = event.workspacePath.map { URL(fileURLWithPath: $0).lastPathComponent }
      switch event.kind {
      case .mcp:
        // Connections and protocol messages (`initialize`, `tools/list`) aren't tool calls.
        if event.toolName != nil {
          recordedMCPCalls.append(event)
          continue
        }
        let key = event.method ?? event.title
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
        let netHour = localHour(for: event.timestamp)
        hourlyNetRequests[netHour] += 1
        if let bytes = event.bytes, bytes > 0 { hourlyNetBytes[netHour] += bytes }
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
        if isBenignMonitorNoise(errDetail) { continue }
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

    var modelMap: [String: CounterAcc] = [:]
    var assistantTurns = 0
    var thinkingTurns = 0
    var thinkingLengths: [Int] = []
    var rateLimitErrors = 0
    var hourlyTokens = Array(repeating: 0, count: 24)
    var hourlyCost = Array(repeating: 0.0, count: 24)
    var hourlyRequests = Array(repeating: 0, count: 24)

    var transcriptMCPCalls: [ToolSample] = []

    func mergeFileState(_ state: IncrementalTelemetryFileState, trackAssistantModels: Bool) {
      for u in state.usages {
        if let sinceDate, u.date < sinceDate { continue }
        if let cwd = u.cwd, !matchesWorkspace(cwd) { continue }
        if activeFilter != nil && u.cwd == nil && !trackAssistantModels { continue }

        if trackAssistantModels {
          assistantTurns += 1
          var mAcc = modelMap[u.model] ?? CounterAcc()
          mAcc.count += 1
          if mAcc.lastUsed == nil || u.date > mAcc.lastUsed! { mAcc.lastUsed = u.date }
          modelMap[u.model] = mAcc
        }

        inputTokens += u.input
        outputTokens += u.output
        cacheReadTokens += u.cacheRead
        cacheWriteTokens += u.cacheWrite
        estimatedCostUSD += u.costUSD

        let h = localHour(for: u.date)
        hourlyTokens[h] += u.input + u.output + u.cacheRead + u.cacheWrite
        hourlyCost[h] += u.costUSD
        hourlyRequests[h] += 1
      }

      if trackAssistantModels {
        for th in state.thinkings {
          if let sinceDate, th.date < sinceDate { continue }
          if let cwd = th.cwd, !matchesWorkspace(cwd) { continue }
          thinkingTurns += 1
          thinkingLengths.append(th.chars)
        }
      }

      for t in state.tools {
        if let sinceDate, t.date < sinceDate { continue }
        if let cwd = t.cwd, !matchesWorkspace(cwd) { continue }
        if activeFilter != nil && t.cwd == nil && !trackAssistantModels { continue }

        switch t.kind {
        case .skill:
          if t.countsAsToolCall {
            toolCalls += 1
          }
          skillCalls += 1
          hourlySkillCalls[localHour(for: t.date)] += 1
          var acc = skillMap[t.name] ?? CounterAcc()
          acc.count += 1
          if t.failed { acc.errorCount += 1 }
          if acc.lastUsed == nil || t.date > acc.lastUsed! { acc.lastUsed = t.date }
          if let sub = t.subtitle { acc.subtitle = sub }
          skillMap[t.name] = acc
          if let fTitle = t.feedTitle {
            rawFeed.append(
              RawFeed(date: t.date, kind: "skill", title: fTitle, detail: t.feedDetail, workspace: t.wsLabel, ok: !t.failed)
            )
          }

        case .mcp:
          toolCalls += 1
          mcpCalls += 1
          hourlyMCPCalls[localHour(for: t.date)] += 1
          transcriptMCPCalls.append(t)
          var acc = mcpMap[t.name] ?? CounterAcc()
          acc.count += 1
          if t.failed { acc.errorCount += 1 }
          if acc.lastUsed == nil || t.date > acc.lastUsed! { acc.lastUsed = t.date }
          if let sub = t.subtitle { acc.subtitle = sub }
          mcpMap[t.name] = acc
          if let fTitle = t.feedTitle {
            rawFeed.append(
              RawFeed(date: t.date, kind: "mcp", title: fTitle, detail: t.feedDetail, workspace: t.wsLabel, ok: !t.failed)
            )
          }

        case .tool:
          toolCalls += 1
          var acc = toolMap[t.name] ?? CounterAcc()
          acc.count += 1
          if t.failed { acc.errorCount += 1 }
          if acc.lastUsed == nil || t.date > acc.lastUsed! { acc.lastUsed = t.date }
          toolMap[t.name] = acc
        }
      }

      for e in state.errors {
        if let sinceDate, e.date < sinceDate { continue }
        if let cwd = e.cwd, !matchesWorkspace(cwd) { continue }
        if activeFilter != nil && e.cwd == nil && !trackAssistantModels { continue }
        if e.isRateLimit { rateLimitErrors += 1 }
        rawErrors.append(
          RawError(date: e.date, source: e.source, workspace: e.wsLabel, title: e.title, detail: e.detail)
        )
        rawFeed.append(
          RawFeed(date: e.date, kind: "error", title: e.feedTitle, detail: e.detail, workspace: e.wsLabel, ok: false)
        )
      }
    }

    let decoder = JSONDecoder()
    for file in claudeFiles {
      let st = syncTranscriptTelemetry(file: file, kind: .claude, decoder: decoder)
      mergeFileState(st, trackAssistantModels: true)
    }
    for file in codexFiles {
      let st = syncTranscriptTelemetry(file: file, kind: .codex, decoder: decoder)
      mergeFileState(st, trackAssistantModels: false)
    }
    for file in agyFiles {
      let st = syncTranscriptTelemetry(file: file, kind: .antigravity, decoder: decoder)
      mergeFileState(st, trackAssistantModels: false)
    }
    for file in copilotFiles {
      let st = syncTranscriptTelemetry(file: file, kind: .copilot, decoder: decoder)
      mergeFileState(st, trackAssistantModels: false)
    }

    let transcriptMatches = matchMCPCalls(recordedMCPCalls, with: transcriptMCPCalls)
    for (event, call) in zip(recordedMCPCalls, transcriptMatches) {
      let key = call?.name ?? event.toolName ?? event.title
      var acc = mcpMap[key] ?? CounterAcc()
      if call == nil {
        mcpCalls += 1
        hourlyMCPCalls[localHour(for: event.timestamp)] += 1
        acc.count += 1
        if acc.lastUsed == nil || event.timestamp > acc.lastUsed! { acc.lastUsed = event.timestamp }
        acc.subtitle = event.durationMs.map { "\($0)ms · proxy" } ?? "proxy"
      }
      // The transcript already reported this failure.
      let isNewError = !event.ok && call?.failed != true
      if isNewError { acc.errorCount += 1 }
      mcpMap[key] = acc

      let wsName = event.workspacePath.map { URL(fileURLWithPath: $0).lastPathComponent }
      if call == nil {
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
      }
      if isNewError {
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
    }

    let skills = skillMap.map { key, acc in
      MonitorCounterItem(
        name: key,
        count: acc.count,
        errorCount: acc.errorCount,
        lastUsedAt: acc.lastUsed.map(FastISO8601.formatBasic),
        subtitle: acc.subtitle
      )
    }.sorted { $0.count != $1.count ? $0.count > $1.count : $0.name < $1.name }

    let mcpTools = mcpMap.map { key, acc in
      MonitorCounterItem(
        name: key,
        count: acc.count,
        errorCount: acc.errorCount,
        lastUsedAt: acc.lastUsed.map(FastISO8601.formatBasic),
        subtitle: acc.subtitle
      )
    }.sorted { $0.count != $1.count ? $0.count > $1.count : $0.name < $1.name }

    let tools = toolMap.map { key, acc in
      MonitorCounterItem(
        name: key,
        count: acc.count,
        errorCount: acc.errorCount,
        lastUsedAt: acc.lastUsed.map(FastISO8601.formatBasic),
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
        lastSeenAt: acc.lastSeen.map(FastISO8601.formatBasic)
      )
    }

    let sortedErrors = rawErrors.sorted { $0.date > $1.date }.prefix(80).map { err in
      MonitorErrorItem(
        timestamp: FastISO8601.formatBasic(err.date),
        source: err.source,
        workspace: err.workspace,
        title: err.title,
        detail: err.detail
      )
    }

    let sortedFeed = rawFeed.sorted { $0.date > $1.date }.prefix(200).map { item in
      MonitorFeedItem(
        timestamp: FastISO8601.formatBasic(item.date),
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

    let otelRecords = loadOTelRecordsIncremental(
      telemetryDir: store.baseDirectory,
      sinceDate: sinceDate,
      matchesWorkspace: matchesWorkspace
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
        lastUsedAt: acc.lastUsed.map(FastISO8601.formatBasic),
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
      cache[cacheKey] = SnapshotCacheEntry(
        fingerprint: fingerprint,
        cachedAt: nowRef,
        response: response
      )
    }
    return response
  }

  /// agentc records the MCP calls that pass through it, and agents list the same
  /// calls in their transcripts. For each recorded call, returns the transcript
  /// entry for it, or nil if there is none (an agent without a readable transcript).
  private static func matchMCPCalls(
    _ recorded: [TelemetryEvent], with transcript: [ToolSample]
  ) -> [ToolSample?] {
    // Recorded times are whole seconds, and the VM's clock can be slightly off.
    let slack: TimeInterval = 5
    // For a call without a result yet, or one that was interrupted.
    let unfinishedLimit: TimeInterval = 600

    var candidates: [String: [ToolSample]] = [:]
    for call in transcript {
      let tool = call.name.range(of: " · ").map { String(call.name[$0.upperBound...]) } ?? call.name
      candidates[tool, default: []].append(call)
    }

    var result: [ToolSample?] = Array(repeating: nil, count: recorded.count)
    for index in recorded.indices.sorted(by: { recorded[$0].timestamp < recorded[$1].timestamp }) {
      let event = recorded[index]
      guard let tool = event.toolName, let calls = candidates[tool] else { continue }
      var best: (index: Int, distance: TimeInterval)?
      for (i, call) in calls.enumerated() {
        let end = call.finishedAt ?? call.date.addingTimeInterval(unfinishedLimit)
        guard event.timestamp >= call.date.addingTimeInterval(-slack),
          event.timestamp <= end.addingTimeInterval(slack),
          mayBeSameWorkspace(hostPath: event.workspacePath, guestPath: call.cwd)
        else { continue }
        let distance = abs(event.timestamp.timeIntervalSince(call.finishedAt ?? call.date))
        if best == nil || distance < best!.distance { best = (i, distance) }
      }
      if let best {
        result[index] = calls[best.index]
        candidates[tool]!.remove(at: best.index)
      }
    }
    return result
  }

  /// False only when the guest folder clearly belongs to another project:
  /// `~/code/app` is mounted as `/workspace/app-<hash>`.
  private static func mayBeSameWorkspace(hostPath: String?, guestPath: String?) -> Bool {
    guard let hostPath, let guestPath, guestPath.hasPrefix("/workspace/"),
      let mount = guestPath.dropFirst("/workspace/".count).split(separator: "/").first
    else { return true }
    let name = URL(fileURLWithPath: hostPath).lastPathComponent
    return mount == name || mount.hasPrefix(name + "-")
  }

  @inline(__always)
  static func fileStatInfo(at path: String) -> (inode: UInt64, size: UInt64, mtimeSec: Double, mtimeNs: Int64)? {
    var st = stat()
    guard stat(path, &st) == 0, st.st_size >= 0 else { return nil }
    let inode = UInt64(st.st_ino)
    let size = UInt64(st.st_size)
    #if canImport(Darwin)
      let sec = st.st_mtimespec.tv_sec
      let nsec = st.st_mtimespec.tv_nsec
    #else
      let sec = st.st_mtim.tv_sec
      let nsec = st.st_mtim.tv_nsec
    #endif
    let mtimeSec = Double(sec) + Double(nsec) / 1_000_000_000.0
    let mtimeNs = Int64(sec) &* 1_000_000_000 &+ Int64(nsec)
    return (inode, size, mtimeSec, mtimeNs)
  }

  private static let claudeBuiltinSlashCommands: Set<String> = [
    "clear", "help", "compact", "exit", "quit", "doctor", "theme", "statusline",
    "plugin", "reload-plugins", "config", "model", "cost", "login", "logout",
    "mcp", "memory", "permissions", "resume", "review", "vim", "init", "bug", "rename",
  ]

  private static func syncTranscriptTelemetry(
    file: URL,
    kind: ActionSourceKind,
    decoder: JSONDecoder
  ) -> IncrementalTelemetryFileState {
    let key = file.path
    guard let info = fileStatInfo(at: key) else {
      return IncrementalTelemetryFileState(
        inode: 0, fileSize: 0, modifiedAtNs: 0, byteOffset: 0,
        sessionCwd: nil, currentModel: "gpt-5", seenMessageIds: [],
        usages: [], thinkings: [], tools: [], errors: []
      )
    }

    if let cached = transcriptFileCache.withLock({ $0[key] }),
      cached.inode == info.inode && cached.fileSize == info.size && cached.modifiedAtNs == info.mtimeNs
    {
      return cached
    }

    let existing = transcriptFileCache.withLock { $0[key] }
    var state: IncrementalTelemetryFileState
    let readStartOffset: UInt64
    let dropFirstPartialLine: Bool

    if let existing,
      existing.inode == info.inode,
      info.size >= existing.byteOffset,
      (info.size - existing.byteOffset) <= UInt64(maxIncrementalAppendBytes)
    {
      state = existing
      readStartOffset = existing.byteOffset
      dropFirstPartialLine = false
    } else {
      let start = info.size > UInt64(maxTailBytesPerFile)
        ? info.size - UInt64(maxTailBytesPerFile)
        : 0
      state = IncrementalTelemetryFileState(
        inode: info.inode,
        fileSize: info.size,
        modifiedAtNs: info.mtimeNs,
        byteOffset: start,
        sessionCwd: nil,
        currentModel: "gpt-5",
        seenMessageIds: [],
        usages: [],
        thinkings: [],
        tools: [],
        errors: []
      )
      readStartOffset = start
      dropFirstPartialLine = start > 0
    }

    guard let handle = try? FileHandle(forReadingFrom: file) else {
      return state
    }
    defer { try? handle.close() }

    _ = try? handle.seek(toOffset: readStartOffset)
    guard let chunk = try? handle.readToEnd(), !chunk.isEmpty else {
      state.fileSize = info.size
      state.modifiedAtNs = info.mtimeNs
      storeTranscriptState(key: key, state: state)
      return state
    }

    let effectiveEndIndex: Data.Index
    let nextByteOffset: UInt64
    if chunk.last == 0x0A {
      effectiveEndIndex = chunk.endIndex
      nextByteOffset = readStartOffset + UInt64(chunk.count)
    } else if chunkEndsWithCompleteJSONObject(chunk) {
      effectiveEndIndex = chunk.endIndex
      nextByteOffset = readStartOffset + UInt64(chunk.count)
    } else if let lastNL = chunk.lastIndex(of: 0x0A) {
      effectiveEndIndex = chunk.index(after: lastNL)
      nextByteOffset = readStartOffset + UInt64(chunk.distance(from: chunk.startIndex, to: effectiveEndIndex))
    } else {
      return state
    }

    var cursor = chunk.startIndex
    if dropFirstPartialLine {
      if let firstNL = chunk[cursor..<effectiveEndIndex].firstIndex(of: 0x0A) {
        cursor = chunk.index(after: firstNL)
      } else {
        cursor = effectiveEndIndex
      }
    }

    let fallbackDate = Date(timeIntervalSince1970: info.mtimeSec)
    let fallbackWorkspace = file.deletingLastPathComponent().lastPathComponent

    while cursor < effectiveEndIndex {
      let lineEnd = chunk[cursor..<effectiveEndIndex].firstIndex(of: 0x0A) ?? effectiveEndIndex
      if lineEnd > cursor {
        let lineData = chunk[cursor..<lineEnd]
        switch kind {
        case .claude:
          ingestClaudeTelemetryLine(
            lineData: lineData,
            fallbackDate: fallbackDate,
            fallbackWorkspace: fallbackWorkspace,
            decoder: decoder,
            state: &state
          )
        case .codex:
          ingestCodexTelemetryLine(
            lineData: lineData,
            fallbackDate: fallbackDate,
            decoder: decoder,
            state: &state
          )
        case .antigravity:
          ingestAntigravityTelemetryLine(
            lineData: lineData,
            fallbackDate: fallbackDate,
            decoder: decoder,
            state: &state
          )
        case .copilot:
          ingestCopilotTelemetryLine(
            lineData: lineData,
            fallbackDate: fallbackDate,
            decoder: decoder,
            state: &state
          )
        }
      }
      cursor = lineEnd < effectiveEndIndex ? chunk.index(after: lineEnd) : effectiveEndIndex
    }

    state.byteOffset = nextByteOffset
    state.fileSize = info.size
    state.modifiedAtNs = info.mtimeNs
    storeTranscriptState(key: key, state: state)
    return state
  }

  private static func storeTranscriptState(key: String, state: IncrementalTelemetryFileState) {
    transcriptFileCache.withLock { cache in
      if cache.count > 200 {
        let oldest = cache.sorted { $0.value.modifiedAtNs < $1.value.modifiedAtNs }.prefix(50).map(\.key)
        for k in oldest { cache.removeValue(forKey: k) }
      }
      cache[key] = state
    }
  }

  private static func ingestClaudeTelemetryLine(
    lineData: Data.SubSequence,
    fallbackDate: Date,
    fallbackWorkspace: String,
    decoder: JSONDecoder,
    state: inout IncrementalTelemetryFileState
  ) {
    guard let dto = try? decoder.decode(ClaudeTranscriptLineDTO.self, from: Data(lineData)) else {
      return
    }
    let ts = FastISO8601.parse(dto.timestamp) ?? fallbackDate
    if let cwd = dto.cwd, !cwd.isEmpty {
      state.sessionCwd = cwd
    }
    let effectiveCwd = dto.cwd ?? state.sessionCwd
    let wsLabel = effectiveCwd.map { URL(fileURLWithPath: $0).lastPathComponent } ?? fallbackWorkspace

    if dto.type == "error" {
      let msg = truncateSnippet(dto.error?.text ?? "") ?? "Claude session error"
      let lowerMsg = msg.lowercased()
      let isRL = lowerMsg.contains("429") || lowerMsg.contains("529")
        || lowerMsg.contains("overloaded") || lowerMsg.contains("rate_limit")
      state.errors.append(
        ErrorSample(
          date: ts,
          cwd: effectiveCwd,
          wsLabel: wsLabel,
          source: "Claude",
          title: "API / Session Error",
          detail: msg,
          feedTitle: "Claude error",
          isRateLimit: isRL
        )
      )
      return
    }

    if let lineType = dto.type, lineType != "assistant" && lineType != "user" {
      return
    }

    guard let message = dto.message else { return }
    let model = message.model ?? "claude-sonnet"

    if case .string(let contentStr) = message.content,
      let startRange = contentStr.range(of: "<command-name>"),
      let endRange = contentStr.range(
        of: "</command-name>",
        range: startRange.upperBound..<contentStr.endIndex
      )
    {
      var cmdName = String(contentStr[startRange.upperBound..<endRange.lowerBound])
        .trimmingCharacters(in: .whitespacesAndNewlines)
      if cmdName.hasPrefix("/") { cmdName.removeFirst() }
      if !cmdName.isEmpty, !claudeBuiltinSlashCommands.contains(cmdName.lowercased()) {
        state.tools.append(
          ToolSample(
            date: ts,
            cwd: effectiveCwd,
            wsLabel: wsLabel,
            kind: .skill,
            name: cmdName,
            subtitle: "Slash",
            feedTitle: "/\(cmdName)",
            feedDetail: "Skill",
            countsAsToolCall: false
          )
        )
      }
    }

    if let usage = message.usage {
      let msgId = message.id
      if msgId == nil || state.seenMessageIds.insert(msgId!).inserted {
        let inp = usage.input_tokens?.value ?? 0
        let out = usage.output_tokens?.value ?? 0
        let cRead = usage.cache_read_input_tokens?.value ?? 0
        let cWrite = usage.cache_creation_input_tokens?.value ?? 0
        let cost = estimateCost(
          model: model, input: inp, output: out, cacheRead: cRead, cacheWrite: cWrite,
          cacheWrite1h: usage.cache_creation?.ephemeral_1h_input_tokens?.value ?? 0
        )
        state.usages.append(
          UsageSample(
            date: ts,
            cwd: effectiveCwd,
            model: model,
            input: inp,
            output: out,
            cacheRead: cRead,
            cacheWrite: cWrite,
            costUSD: cost
          )
        )
      }
    }

    guard case .blocks(let content) = message.content else { return }
    var turnThinkingChars = 0
    for block in content {
      let blockType = block.type
      if blockType == "thinking", let text = block.thinking {
        turnThinkingChars += text.count
      } else if blockType == "tool_use", let name = block.name {
        if let toolId = block.id, !toolId.isEmpty {
          guard state.toolIndexByCallId[toolId] == nil else { continue }
          // Every branch below appends exactly one sample.
          state.toolIndexByCallId[toolId] = state.tools.count
        }
        if name == "Skill", let skillName = block.input?.skill, !skillName.isEmpty {
          state.tools.append(
            ToolSample(
              date: ts,
              cwd: effectiveCwd,
              wsLabel: wsLabel,
              kind: .skill,
              name: skillName,
              subtitle: "Claude Code",
              feedTitle: skillName,
              feedDetail: "Skill"
            )
          )
        } else if name == "Read",
          let fp = block.input?.file_path ?? block.input?.path,
          fp.contains("/skills/") && fp.contains("SKILL.md")
        {
          let parts = fp.split(separator: "/")
          let skillName = (parts.firstIndex(of: "skills").flatMap {
            parts.indices.contains($0 + 1) ? String(parts[$0 + 1]) : nil
          }) ?? "skill"
          state.tools.append(
            ToolSample(
              date: ts,
              cwd: effectiveCwd,
              wsLabel: wsLabel,
              kind: .skill,
              name: skillName,
              subtitle: "SKILL.md",
              feedTitle: skillName,
              feedDetail: "Skill"
            )
          )
        } else if name.hasPrefix("mcp__") {
          let formatted = formatMCPToolName(name)
          state.tools.append(
            ToolSample(
              date: ts,
              cwd: effectiveCwd,
              wsLabel: wsLabel,
              kind: .mcp,
              name: formatted.display,
              subtitle: formatted.server,
              feedTitle: formatted.display,
              feedDetail: formatted.server
            )
          )
        } else {
          state.tools.append(
            ToolSample(
              date: ts,
              cwd: effectiveCwd,
              wsLabel: wsLabel,
              kind: .tool,
              name: name,
              subtitle: nil,
              feedTitle: nil,
              feedDetail: nil
            )
          )
        }
      } else if blockType == "tool_result" {
        let toolIndex = block.tool_use_id.flatMap { state.toolIndexByCallId[$0] }
        if let toolIndex { state.tools[toolIndex].finishedAt = ts }
        guard block.is_error == true else { continue }
        let errText = truncateSnippet(block.content?.text ?? "") ?? "Tool execution failed"
        if !isBenignMonitorNoise(errText) {
          if let toolIndex { state.tools[toolIndex].failed = true }
          state.errors.append(
            ErrorSample(
              date: ts,
              cwd: effectiveCwd,
              wsLabel: wsLabel,
              source: "Claude",
              title: "Tool Error",
              detail: errText,
              feedTitle: "Tool error",
              isRateLimit: false
            )
          )
        }
      }
    }
    if turnThinkingChars > 0 {
      state.thinkings.append(ThinkingSample(date: ts, cwd: effectiveCwd, chars: turnThinkingChars))
    }
  }

  private static func ingestCodexTelemetryLine(
    lineData: Data.SubSequence,
    fallbackDate: Date,
    decoder: JSONDecoder,
    state: inout IncrementalTelemetryFileState
  ) {
    guard let dto = try? decoder.decode(CodexTranscriptLineDTO.self, from: Data(lineData)) else {
      return
    }
    let ts = FastISO8601.parse(dto.timestamp) ?? fallbackDate
    let topType = dto.type ?? ""
    guard let payload = dto.payload else { return }

    if topType == "session_meta", let cwd = payload.cwd {
      state.sessionCwd = cwd
      if let m = payload.model, !m.isEmpty { state.currentModel = m }
      return
    }
    if topType == "turn_context", let m = payload.model, !m.isEmpty {
      state.currentModel = m
      return
    }

    let wsLabel = state.sessionCwd.map { URL(fileURLWithPath: $0).lastPathComponent }
    if topType == "event_msg" {
      let evtType = payload.type ?? ""
      if evtType == "token_count", let lastUsage = payload.info?.last_token_usage {
        let inp = lastUsage.input_tokens?.value ?? 0
        let out = lastUsage.output_tokens?.value ?? 0
        let cached = lastUsage.cached_input_tokens?.value ?? 0
        let cost = estimateCost(
          model: state.currentModel, input: inp, output: out, cacheRead: cached, cacheWrite: 0
        )
        state.usages.append(
          UsageSample(
            date: ts,
            cwd: state.sessionCwd,
            model: state.currentModel,
            input: inp,
            output: out,
            cacheRead: cached,
            cacheWrite: 0,
            costUSD: cost
          )
        )
      } else if evtType == "error" || evtType == "turn_aborted" {
        let detail = truncateSnippet(payload.message?.text ?? payload.reason?.text ?? "") ?? evtType
        state.errors.append(
          ErrorSample(
            date: ts,
            cwd: state.sessionCwd,
            wsLabel: wsLabel,
            source: "Codex",
            title: evtType,
            detail: detail,
            feedTitle: "Codex \(evtType)",
            isRateLimit: false
          )
        )
      }
    } else if topType == "response_item" {
      let itemType = payload.type ?? ""
      if itemType == "function_call_output" || itemType == "custom_tool_call_output" {
        if let callId = payload.call_id, let toolIndex = state.toolIndexByCallId[callId] {
          state.tools[toolIndex].finishedAt = ts
          if let output = payload.output?.text, detectCodexFailure(output, decoder: decoder) != nil {
            state.tools[toolIndex].failed = true
          }
        }
      } else if (itemType == "function_call" || itemType == "custom_tool_call"), let name = payload.name {
        if let callId = payload.call_id, !callId.isEmpty {
          state.toolIndexByCallId[callId] = state.tools.count
        }
        if name.hasPrefix("mcp__") {
          let formatted = formatMCPToolName(name)
          state.tools.append(
            ToolSample(
              date: ts,
              cwd: state.sessionCwd,
              wsLabel: wsLabel,
              kind: .mcp,
              name: formatted.display,
              subtitle: formatted.server,
              feedTitle: formatted.display,
              feedDetail: formatted.server
            )
          )
        } else {
          state.tools.append(
            ToolSample(
              date: ts,
              cwd: state.sessionCwd,
              wsLabel: wsLabel,
              kind: .tool,
              name: name,
              subtitle: nil,
              feedTitle: nil,
              feedDetail: nil
            )
          )
        }
      }
    }
  }

  private static func ingestAntigravityTelemetryLine(
    lineData: Data.SubSequence,
    fallbackDate: Date,
    decoder: JSONDecoder,
    state: inout IncrementalTelemetryFileState
  ) {
    guard let dto = try? decoder.decode(AntigravityTranscriptLineDTO.self, from: Data(lineData)) else {
      return
    }
    if state.sessionCwd == nil, let content = dto.content,
      let range = content.range(of: "/workspace/")
    {
      let tail = content[range.lowerBound...]
      let end = tail.firstIndex(where: { $0.isWhitespace || $0 == "\"" || $0 == "'" || $0 == "<" }) ?? tail.endIndex
      state.sessionCwd = String(tail[..<end])
    }

    let ts = FastISO8601.parse(dto.created_at) ?? fallbackDate
    let wsLabel = state.sessionCwd.map { URL(fileURLWithPath: $0).lastPathComponent }
    let stepType = dto.type ?? ""
    let status = dto.status ?? ""

    if stepType == "PLANNER_RESPONSE" {
      let model = dto.model ?? "gemini"
      let inTok = dto.input_tokens?.value ?? 0
      let outTok = dto.output_tokens?.value ?? 0
      let cacheRead = dto.cache_read_tokens?.value ?? 0
      if inTok > 0 || outTok > 0 || cacheRead > 0 {
        let cost = estimateCost(
          model: model, input: inTok, output: outTok, cacheRead: cacheRead, cacheWrite: 0
        )
        state.usages.append(
          UsageSample(
            date: ts,
            cwd: state.sessionCwd,
            model: model,
            input: inTok,
            output: outTok,
            cacheRead: cacheRead,
            cacheWrite: 0,
            costUSD: cost
          )
        )
      }

      if let calls = dto.tool_calls {
        for call in calls {
          guard let name = call.name, !name.isEmpty else { continue }
          if name == "read_file", let rawPath = call.args?.Path,
            rawPath.contains("/skills/") && rawPath.contains("SKILL.md")
          {
            let cleaned = rawPath.trimmingCharacters(in: CharacterSet(charactersIn: "\"' "))
            let parts = cleaned.split(separator: "/")
            let skillName = (parts.firstIndex(of: "skills").flatMap {
              parts.indices.contains($0 + 1) ? String(parts[$0 + 1]) : nil
            }) ?? "skill"
            state.tools.append(
              ToolSample(
                date: ts,
                cwd: state.sessionCwd,
                wsLabel: wsLabel,
                kind: .skill,
                name: skillName,
                subtitle: "Antigravity",
                feedTitle: skillName,
                feedDetail: "Antigravity"
              )
            )
          } else if name.hasPrefix("mcp_") || name == "call_mcp_tool" {
            let formatted: (server: String, display: String)
            if name == "call_mcp_tool",
              let server = call.args?.ServerName?.trimmingCharacters(in: CharacterSet(charactersIn: "\"' ")),
              let tool = call.args?.ToolName?.trimmingCharacters(in: CharacterSet(charactersIn: "\"' "))
            {
              formatted = (server, "\(server) · \(tool)")
            } else {
              formatted = formatMCPToolName(name)
            }
            state.tools.append(
              ToolSample(
                date: ts,
                cwd: state.sessionCwd,
                wsLabel: wsLabel,
                kind: .mcp,
                name: formatted.display,
                subtitle: formatted.server,
                feedTitle: formatted.display,
                feedDetail: formatted.server
              )
            )
          } else {
            state.tools.append(
              ToolSample(
                date: ts,
                cwd: state.sessionCwd,
                wsLabel: wsLabel,
                kind: .tool,
                name: name,
                subtitle: nil,
                feedTitle: nil,
                feedDetail: nil
              )
            )
          }
        }
      }
    }

    if status == "ERROR" || status == "FAILED" || stepType == "ERROR" {
      let snippet = truncateSnippet(dto.error?.text ?? dto.content ?? "") ?? "Antigravity step failed"
      state.errors.append(
        ErrorSample(
          date: ts,
          cwd: state.sessionCwd,
          wsLabel: wsLabel,
          source: "Antigravity",
          title: stepType,
          detail: snippet,
          feedTitle: "Antigravity · \(stepType)",
          isRateLimit: false
        )
      )
    } else if stepType == "GENERIC", let content = dto.content,
      content.contains("Command failed") || content.contains("Exit code:"),
      let snippet = truncateSnippet(content)
    {
      state.errors.append(
        ErrorSample(
          date: ts,
          cwd: state.sessionCwd,
          wsLabel: wsLabel,
          source: "Antigravity",
          title: "Tool Error",
          detail: snippet,
          feedTitle: "Antigravity · Tool",
          isRateLimit: false
        )
      )
    }
  }

  private static func ingestCopilotTelemetryLine(
    lineData: Data.SubSequence,
    fallbackDate: Date,
    decoder: JSONDecoder,
    state: inout IncrementalTelemetryFileState
  ) {
    guard let dto = try? decoder.decode(CopilotTranscriptLineDTO.self, from: Data(lineData)) else {
      return
    }
    if state.sessionCwd == nil, let cwd = dto.data?.cwd ?? dto.cwd, !cwd.isEmpty {
      state.sessionCwd = cwd
    }
    let ts = FastISO8601.parse(dto.timestamp ?? dto.created_at) ?? fallbackDate
    let wsLabel = state.sessionCwd.map { URL(fileURLWithPath: $0).lastPathComponent }
    let eventType = (dto.type ?? "").lowercased()
    let usage = dto.data?.usage ?? dto.usage

    if let usage {
      let inTok = (usage.input_tokens ?? usage.prompt_tokens)?.value ?? 0
      let outTok = (usage.output_tokens ?? usage.completion_tokens)?.value ?? 0
      let cacheRead = (usage.cache_read_input_tokens ?? usage.cached_tokens)?.value ?? 0
      if inTok > 0 || outTok > 0 {
        let model = dto.data?.model ?? dto.model ?? "copilot"
        let cost = estimateCost(
          model: model, input: inTok, output: outTok, cacheRead: cacheRead, cacheWrite: 0
        )
        state.usages.append(
          UsageSample(
            date: ts,
            cwd: state.sessionCwd,
            model: model,
            input: inTok,
            output: outTok,
            cacheRead: cacheRead,
            cacheWrite: 0,
            costUSD: cost
          )
        )
      }
    }

    if eventType.contains("tool")
      && (eventType.contains("call") || eventType.contains("start") || eventType.contains("execution")),
      let name = (dto.data?.toolName ?? dto.data?.name ?? dto.toolName ?? dto.name),
      !name.isEmpty
    {
      if name.hasPrefix("mcp__") || name.hasPrefix("mcp_") {
        let formatted = formatMCPToolName(name)
        state.tools.append(
          ToolSample(
            date: ts,
            cwd: state.sessionCwd,
            wsLabel: wsLabel,
            kind: .mcp,
            name: formatted.display,
            subtitle: formatted.server,
            feedTitle: formatted.display,
            feedDetail: formatted.server
          )
        )
      } else {
        state.tools.append(
          ToolSample(
            date: ts,
            cwd: state.sessionCwd,
            wsLabel: wsLabel,
            kind: .tool,
            name: name,
            subtitle: nil,
            feedTitle: nil,
            feedDetail: nil
          )
        )
      }
    }

    let errObj = dto.data?.error ?? dto.error
    if eventType.contains("error") || errObj != nil {
      let msgObj = dto.data?.message ?? dto.message
      let snippet = truncateSnippet(errObj?.text ?? msgObj?.text ?? "") ?? "Copilot error"
      state.errors.append(
        ErrorSample(
          date: ts,
          cwd: state.sessionCwd,
          wsLabel: wsLabel,
          source: "Copilot",
          title: eventType.isEmpty ? "Error" : eventType,
          detail: snippet,
          feedTitle: "Copilot",
          isRateLimit: false
        )
      )
    }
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

  @inline(__always)
  static func chunkEndsWithCompleteJSONObject(_ chunk: Data) -> Bool {
    var idx = chunk.endIndex
    while idx > chunk.startIndex {
      idx = chunk.index(before: idx)
      let b = chunk[idx]
      if b == 0x20 || b == 0x09 || b == 0x0D || b == 0x0A {
        continue
      }
      return b == 0x7D
    }
    return false
  }

  static func scanRecentJSONLFilesFast(
    rootPath: String,
    sinceSec: Double?,
    limit: Int,
    fileNameFilter: String? = nil
  ) -> [(path: String, fileName: String, size: UInt64, mtimeSec: Double)] {
    var matches: [(path: String, fileName: String, size: UInt64, mtimeSec: Double)] = []

    func walk(_ dirPath: String, depth: Int) {
      guard depth <= 8, let dp = opendir(dirPath) else { return }
      defer { closedir(dp) }
      while let ep = readdir(dp) {
        let dType = ep.pointee.d_type
        let name: String = withUnsafePointer(to: ep.pointee.d_name) { ptr in
          ptr.withMemoryRebound(to: CChar.self, capacity: Int(NAME_MAX) + 1) {
            String(cString: $0)
          }
        }
        if name.isEmpty || name == "." || name == ".." { continue }
        let fullPath = dirPath + "/" + name
        if dType == DT_DIR {
          walk(fullPath, depth: depth + 1)
        } else if dType == DT_REG || dType == DT_UNKNOWN || dType == DT_LNK {
          let matchesName = fileNameFilter.map { name == $0 } ?? name.hasSuffix(".jsonl")
          guard matchesName else {
            if dType == DT_UNKNOWN {
              var st = stat()
              if stat(fullPath, &st) == 0 && (st.st_mode & S_IFMT) == S_IFDIR {
                walk(fullPath, depth: depth + 1)
              }
            }
            continue
          }
          guard let info = fileStatInfo(at: fullPath) else { continue }
          if let sinceSec, info.mtimeSec < sinceSec { continue }
          matches.append((fullPath, name, info.size, info.mtimeSec))
        }
      }
    }

    walk(rootPath, depth: 0)
    if matches.count > 1 {
      matches.sort { $0.mtimeSec > $1.mtimeSec }
    }
    if matches.count > limit {
      return Array(matches.prefix(limit))
    }
    return matches
  }

  private static func recentJSONLFiles(
    in root: URL,
    since: Date?,
    limit: Int,
    fileNameFilter: String? = nil,
    fingerprint: inout [String]
  ) -> [URL] {
    let selected = scanRecentJSONLFilesFast(
      rootPath: root.path,
      sinceSec: since?.timeIntervalSince1970,
      limit: limit,
      fileNameFilter: fileNameFilter
    )
    for item in selected {
      let ms = Int(item.mtimeSec * 1000)
      fingerprint.append("\(item.fileName):\(item.size):\(ms)")
    }
    return selected.map { URL(fileURLWithPath: $0.path) }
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

  /// Drops the warnings macOS prints when two frameworks contain the same class.
  /// They come before a tool's real output and would fill the whole preview.
  static func removingDuplicateClassWarnings(_ text: String) -> String {
    guard text.contains("objc[") else { return text }
    return text.replacingOccurrences(
      of: #"objc\[\d+\]: Class \S+ is implemented in both [\s\S]*?must be removed or renamed\.\s*"#,
      with: "",
      options: .regularExpression
    )
  }

  private static func truncateSnippet(_ text: String) -> String? {
    let cleaned = removingDuplicateClassWarnings(text).trimmingCharacters(in: .whitespacesAndNewlines)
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
    cacheWrite: Int,
    cacheWrite1h: Int = 0
  ) -> Double {
    let oneHour = min(max(0, cacheWrite1h), cacheWrite)
    return ModelPricing.rates(for: model, promptTokens: input + cacheRead + cacheWrite).cost(
      input: input, output: output, cacheRead: cacheRead,
      cacheWrite5m: cacheWrite - oneHour, cacheWrite1h: oneHour)
  }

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
        updatedAt: FastISO8601.formatBasic(Date())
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
    snapshotCache.withLock { $0.removeAll() }
  }

  static func clearOTelRawLogs(in telemetryDir: URL) {
    let fm = FileManager.default
    try? fm.removeItem(at: telemetryDir.appendingPathComponent("otel-raw.jsonl"))
    try? fm.removeItem(at: telemetryDir.appendingPathComponent("otel-raw.jsonl.old"))
    otelFileCache.withLock { $0.removeAll() }
    snapshotCache.withLock { $0.removeAll() }
  }

  private static let sensitiveOTelTokens = [
    "email", "organization", "org_id", "org.id", "account",
    "device", "machine", "hostname", "host.name", "client_ip",
    "ip_address", "locale", "timezone", "cwd", "working_dir",
    "mac_address", "serial", "user.id", "user_id",
  ]

  private static func extractSensitiveHints(from node: Any?) -> [MonitorOTelHint] {
    guard let node else { return [] }
    var hits: [MonitorOTelHint] = []
    var seen = Set<String>()

    func matchesSensitiveKey(_ key: String) -> Bool {
      let lower = key.lowercased()
      return sensitiveOTelTokens.contains { lower.contains($0) }
    }

    func record(_ key: String, _ value: String) {
      let clean = value.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !clean.isEmpty, hits.count < 12 else { return }
      let dedupe = "\(key)=\(clean)"
      if seen.insert(dedupe).inserted {
        let clamped = clean.count > 120 ? String(clean.prefix(117)) + "..." : clean
        hits.append(MonitorOTelHint(key: key, value: clamped))
      }
    }

    func walk(_ cur: Any, depth: Int) {
      guard depth < 10, hits.count < 12 else { return }
      if let dict = cur as? [String: Any] {
        if let attrKey = dict["key"] as? String,
          let valObj = dict["value"] as? [String: Any],
          matchesSensitiveKey(attrKey)
        {
          if let s = valObj["stringValue"] as? String {
            record(attrKey, s)
          } else if let n = valObj["intValue"] {
            record(attrKey, "\(n)")
          }
        }
        for (k, v) in dict {
          if matchesSensitiveKey(k) {
            if let s = v as? String {
              record(k, s)
            } else if let n = v as? NSNumber {
              record(k, n.stringValue)
            }
          }
          walk(v, depth: depth + 1)
        }
      } else if let arr = cur as? [Any] {
        for item in arr {
          walk(item, depth: depth + 1)
        }
      }
    }

    walk(node, depth: 0)
    return hits
  }

  private static func loadOTelRecordsIncremental(
    telemetryDir: URL,
    sinceDate: Date?,
    matchesWorkspace: (String?) -> Bool
  ) -> [MonitorOTelItem] {
    let rawURL = telemetryDir.appendingPathComponent("otel-raw.jsonl")
    let key = rawURL.path
    guard let info = fileStatInfo(at: key) else {
      return []
    }

    let state: IncrementalOTelFileState = {
      if let cached = otelFileCache.withLock({ $0[key] }),
        cached.inode == info.inode && cached.fileSize == info.size && cached.modifiedAtNs == info.mtimeNs
      {
        return cached
      }

      let existing = otelFileCache.withLock { $0[key] }
      var st: IncrementalOTelFileState
      let readStart: UInt64
      let dropPartial: Bool

      if let existing,
        existing.inode == info.inode,
        info.size >= existing.byteOffset,
        (info.size - existing.byteOffset) <= UInt64(maxIncrementalAppendBytes)
      {
        st = existing
        readStart = existing.byteOffset
        dropPartial = false
      } else {
        let start = info.size > UInt64(maxTailBytesPerFile)
          ? info.size - UInt64(maxTailBytesPerFile)
          : 0
        st = IncrementalOTelFileState(
          inode: info.inode, fileSize: info.size, modifiedAtNs: info.mtimeNs,
          byteOffset: start, records: []
        )
        readStart = start
        dropPartial = start > 0
      }

      guard let handle = try? FileHandle(forReadingFrom: rawURL) else { return st }
      defer { try? handle.close() }
      _ = try? handle.seek(toOffset: readStart)
      guard let chunk = try? handle.readToEnd(), !chunk.isEmpty else {
        st.fileSize = info.size
        st.modifiedAtNs = info.mtimeNs
        otelFileCache.withLock { $0[key] = st }
        return st
      }

      let endIdx: Data.Index
      let nextOffset: UInt64
      if chunk.last == 0x0A || chunkEndsWithCompleteJSONObject(chunk) {
        endIdx = chunk.endIndex
        nextOffset = readStart + UInt64(chunk.count)
      } else if let lastNL = chunk.lastIndex(of: 0x0A) {
        endIdx = chunk.index(after: lastNL)
        nextOffset = readStart + UInt64(chunk.distance(from: chunk.startIndex, to: endIdx))
      } else {
        return st
      }

      var cursor = chunk.startIndex
      if dropPartial {
        if let firstNL = chunk[cursor..<endIdx].firstIndex(of: 0x0A) {
          cursor = chunk.index(after: firstNL)
        } else {
          cursor = endIdx
        }
      }

      while cursor < endIdx {
        let recordOffset = readStart + UInt64(chunk.distance(from: chunk.startIndex, to: cursor))
        let lineEnd = chunk[cursor..<endIdx].firstIndex(of: 0x0A) ?? endIdx
        if lineEnd > cursor {
          let lineData = Data(chunk[cursor..<lineEnd])
          if let obj = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any] {
            let ts = obj["ts"] as? String ?? ""
            let date = FastISO8601.parse(ts) ?? Date.distantPast
            let wsPath = obj["workspacePath"] as? String
            let wsName = wsPath.flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0).lastPathComponent }
            let sessionId = obj["sessionId"] as? String
            let path = obj["path"] as? String ?? "/v1/logs"
            let payload = obj["payload"]
            let signalKind = inferOTelSignalKind(path: path, payload: payload)
            let extracted = summarizeOTelPayload(
              signalKind: signalKind, payload: payload, raw: obj["raw"] as? String
            )
            let hints = extractSensitiveHints(from: payload ?? obj)
            let prettyJSON: String
            if let payload,
              let pData = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys]),
              let pStr = String(data: pData, encoding: .utf8)
            {
              prettyJSON = pStr.count > 12000 ? String(pStr.prefix(12000)) + "\n... (truncated)" : pStr
            } else {
              let lineStr = String(decoding: lineData, as: UTF8.self)
              prettyJSON = lineStr.count > 12000 ? String(lineStr.prefix(12000)) : lineStr
            }
            st.records.append(
              CachedOTelRecord(
                id: fnv1a64Hex(lineData),
                lineOffset: recordOffset,
                date: date,
                timestamp: ts,
                sessionId: sessionId,
                workspacePath: wsPath,
                workspaceName: wsName,
                path: path,
                signalKind: signalKind,
                eventName: extracted.eventName,
                summary: extracted.summary,
                isError: extracted.isError,
                prettyJSON: prettyJSON,
                sensitiveHints: hints
              )
            )
          }
        }
        cursor = lineEnd < endIdx ? chunk.index(after: lineEnd) : endIdx
      }

      if st.records.count > 400 {
        st.records.removeFirst(st.records.count - 400)
      }
      st.byteOffset = nextOffset
      st.fileSize = info.size
      st.modifiedAtNs = info.mtimeNs
      otelFileCache.withLock { $0[key] = st }
      return st
    }()

    let marks = loadOTelMarks(in: telemetryDir)
    var filtered: [(Date, MonitorOTelItem)] = []
    for rec in state.records {
      if let sinceDate, rec.date < sinceDate { continue }
      if !matchesWorkspace(rec.workspacePath) { continue }
      let mark = marks[rec.id]
      filtered.append((
        rec.date,
        MonitorOTelItem(
          id: rec.id,
          timestamp: rec.timestamp,
          sessionId: rec.sessionId,
          workspace: rec.workspaceName,
          path: rec.path,
          signalKind: rec.signalKind,
          eventName: rec.eventName,
          summary: rec.summary,
          isError: rec.isError,
          rawJSON: rec.prettyJSON,
          markTag: mark?.tag,
          markNote: mark?.note,
          sensitiveHints: rec.sensitiveHints,
          rowID: "\(rec.id)@\(rec.lineOffset)"
        )
      ))
    }
    return filtered.sorted { $0.0 > $1.0 }.prefix(200).map(\.1)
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
            let interestingKeys = [
              "model", "tool_name", "status_code", "error",
              "duration_ms", "cost_usd", "input_tokens", "output_tokens",
            ]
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
