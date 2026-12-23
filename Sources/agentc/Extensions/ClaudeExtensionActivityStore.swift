import Foundation
import Synchronization

enum ClaudeExtensionActivityKind: String, Codable, Sendable, CaseIterable {
  case translateInput = "translate-input"
  case translateOutput = "translate-output"
  case privacyRedact = "privacy-redact"
  case notification = "notification"
}

struct ClaudeExtensionActivityRecord: Codable, Sendable, Identifiable, Equatable {
  let id: String
  let timestamp: TimeInterval
  let kind: ClaudeExtensionActivityKind
  let ok: Bool
  let workspaceName: String?
  let profile: String?
  let model: String?
  let latencyMs: Int?
  let inputChars: Int?
  let outputChars: Int?
  let redactedCount: Int?
  let redactedCategories: [String]?
  let summary: String
  let errorMessage: String?

  init(
    id: String = UUID().uuidString,
    timestamp: TimeInterval = Date().timeIntervalSince1970,
    kind: ClaudeExtensionActivityKind,
    ok: Bool = true,
    workspaceName: String? = nil,
    profile: String? = nil,
    model: String? = nil,
    latencyMs: Int? = nil,
    inputChars: Int? = nil,
    outputChars: Int? = nil,
    redactedCount: Int? = nil,
    redactedCategories: [String]? = nil,
    summary: String,
    errorMessage: String? = nil
  ) {
    self.id = id
    self.timestamp = timestamp
    self.kind = kind
    self.ok = ok
    self.workspaceName = workspaceName
    self.profile = profile
    self.model = model
    self.latencyMs = latencyMs
    self.inputChars = inputChars
    self.outputChars = outputChars
    self.redactedCount = redactedCount
    self.redactedCategories = redactedCategories
    self.summary = summary
    self.errorMessage = errorMessage
  }
}

struct ClaudeExtensionHourlyBucket: Sendable, Equatable, Identifiable {
  let hour: Int
  let translations: Int
  let redactions: Int
  let notifications: Int
  let avgLatencyMs: Int

  var id: Int { hour }
  var total: Int { translations + redactions + notifications }
}

struct ClaudeExtensionStatsSnapshot: Sendable, Equatable {
  let window: String
  let totalTranslations: Int
  let inputTranslations: Int
  let outputTranslations: Int
  let translationErrors: Int
  let avgTranslationLatencyMs: Int
  let totalTranslatedChars: Int
  let totalRedactionEvents: Int
  let totalRedactedItems: Int
  let secretHits: Int
  let piiHits: Int
  let wordHits: Int
  let totalNotifications: Int
  let hourlyBuckets: [ClaudeExtensionHourlyBucket]
  let records: [ClaudeExtensionActivityRecord]
  let generatedAt: Date

  static let empty = ClaudeExtensionStatsSnapshot(
    window: "24h",
    totalTranslations: 0,
    inputTranslations: 0,
    outputTranslations: 0,
    translationErrors: 0,
    avgTranslationLatencyMs: 0,
    totalTranslatedChars: 0,
    totalRedactionEvents: 0,
    totalRedactedItems: 0,
    secretHits: 0,
    piiHits: 0,
    wordHits: 0,
    totalNotifications: 0,
    hourlyBuckets: (0..<24).map {
      ClaudeExtensionHourlyBucket(hour: $0, translations: 0, redactions: 0, notifications: 0, avgLatencyMs: 0)
    },
    records: [],
    generatedAt: Date()
  )
}

/// Lightweight local JSONL activity store for Claude Extensions (translation, privacy redaction,
/// desktop notifications). Stores metadata and counts only — never persists raw secrets or PII.
final class ClaudeExtensionActivityStore: Sendable {
  static let shared = ClaudeExtensionActivityStore()
  static let maxRetainedRecords = 2000

  let fileURL: URL
  private let lock = Mutex(())

  init(fileURL: URL = defaultFileURL) {
    self.fileURL = fileURL
  }

  static var defaultFileURL: URL {
    MigrationCheck.homeDir.appendingPathComponent(".agentc/claude-extension-activity.jsonl")
  }

  func record(_ entry: ClaudeExtensionActivityRecord) {
    lock.withLock { _ in
      let fm = FileManager.default
      let dir = fileURL.deletingLastPathComponent()
      try? fm.createDirectory(at: dir, withIntermediateDirectories: true)

      let encoder = JSONEncoder()
      guard var line = try? encoder.encode(entry) else { return }
      line.append(0x0A)

      if !fm.fileExists(atPath: fileURL.path) {
        try? line.write(to: fileURL, options: .atomic)
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
        return
      }

      if let handle = try? FileHandle(forWritingTo: fileURL) {
        defer { try? handle.close() }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: line)
      }

      // Periodically trim if the file grows too large (> 1 MB)
      if let attrs = try? fm.attributesOfItem(atPath: fileURL.path),
        let size = attrs[.size] as? NSNumber,
        size.intValue > 1_048_576
      {
        trimLocked()
      }
    }
  }

  func loadRecords(limit: Int = maxRetainedRecords) -> [ClaudeExtensionActivityRecord] {
    lock.withLock { _ in
      readAllLocked(limit: limit)
    }
  }

  func clear() {
    lock.withLock { _ in
      try? FileManager.default.removeItem(at: fileURL)
    }
  }

  func snapshot(
    window: String = "24h",
    now: Date = Date(),
    maxDisplayRecords: Int = 200
  ) -> ClaudeExtensionStatsSnapshot {
    let all = loadRecords()
    let cutoff: TimeInterval?
    switch window {
    case "24h":
      cutoff = now.timeIntervalSince1970 - 86_400
    case "7d":
      cutoff = now.timeIntervalSince1970 - 7 * 86_400
    default:
      cutoff = nil
    }

    let filtered = all.filter { rec in
      guard let cutoff else { return true }
      return rec.timestamp >= cutoff
    }

    var totalTranslations = 0
    var inputTranslations = 0
    var outputTranslations = 0
    var translationErrors = 0
    var latencySum = 0
    var latencyCount = 0
    var totalTranslatedChars = 0

    var totalRedactionEvents = 0
    var totalRedactedItems = 0
    var secretHits = 0
    var piiHits = 0
    var wordHits = 0

    var totalNotifications = 0

    var hourTrans = Array(repeating: 0, count: 24)
    var hourRedact = Array(repeating: 0, count: 24)
    var hourNotif = Array(repeating: 0, count: 24)
    var hourLatSum = Array(repeating: 0, count: 24)
    var hourLatCnt = Array(repeating: 0, count: 24)

    let calendar = Calendar.current

    for rec in filtered {
      let hour = min(max(calendar.component(.hour, from: Date(timeIntervalSince1970: rec.timestamp)), 0), 23)
      switch rec.kind {
      case .translateInput:
        totalTranslations += 1
        inputTranslations += 1
        hourTrans[hour] += 1
        if !rec.ok { translationErrors += 1 }
        if let ms = rec.latencyMs, ms >= 0 {
          latencySum += ms
          latencyCount += 1
          hourLatSum[hour] += ms
          hourLatCnt[hour] += 1
        }
        totalTranslatedChars += (rec.inputChars ?? 0) + (rec.outputChars ?? 0)

      case .translateOutput:
        totalTranslations += 1
        outputTranslations += 1
        hourTrans[hour] += 1
        if !rec.ok { translationErrors += 1 }
        if let ms = rec.latencyMs, ms >= 0 {
          latencySum += ms
          latencyCount += 1
          hourLatSum[hour] += ms
          hourLatCnt[hour] += 1
        }
        totalTranslatedChars += (rec.inputChars ?? 0) + (rec.outputChars ?? 0)

      case .privacyRedact:
        totalRedactionEvents += 1
        let hits = max(rec.redactedCount ?? 0, 0)
        totalRedactedItems += hits
        hourRedact[hour] += max(hits, 1)
        for cat in rec.redactedCategories ?? [] {
          switch cat.uppercased() {
          case "SECRET": secretHits += 1
          case "PII": piiHits += 1
          case "WORD": wordHits += 1
          default: break
          }
        }

      case .notification:
        totalNotifications += 1
        hourNotif[hour] += 1
      }
    }

    let buckets = (0..<24).map { h in
      ClaudeExtensionHourlyBucket(
        hour: h,
        translations: hourTrans[h],
        redactions: hourRedact[h],
        notifications: hourNotif[h],
        avgLatencyMs: hourLatCnt[h] > 0 ? Int((Double(hourLatSum[h]) / Double(hourLatCnt[h])).rounded()) : 0
      )
    }

    let newestFirst = Array(filtered.sorted { $0.timestamp > $1.timestamp }.prefix(maxDisplayRecords))

    return ClaudeExtensionStatsSnapshot(
      window: window,
      totalTranslations: totalTranslations,
      inputTranslations: inputTranslations,
      outputTranslations: outputTranslations,
      translationErrors: translationErrors,
      avgTranslationLatencyMs: latencyCount > 0 ? Int((Double(latencySum) / Double(latencyCount)).rounded()) : 0,
      totalTranslatedChars: totalTranslatedChars,
      totalRedactionEvents: totalRedactionEvents,
      totalRedactedItems: totalRedactedItems,
      secretHits: secretHits,
      piiHits: piiHits,
      wordHits: wordHits,
      totalNotifications: totalNotifications,
      hourlyBuckets: buckets,
      records: newestFirst,
      generatedAt: now
    )
  }

  private func readAllLocked(limit: Int) -> [ClaudeExtensionActivityRecord] {
    guard let data = try? Data(contentsOf: fileURL), !data.isEmpty else { return [] }
    guard let raw = String(data: data, encoding: .utf8) else { return [] }
    let decoder = JSONDecoder()
    var result: [ClaudeExtensionActivityRecord] = []
    for line in raw.split(separator: "\n", omittingEmptySubsequences: true) {
      if let item = try? decoder.decode(ClaudeExtensionActivityRecord.self, from: Data(line.utf8)) {
        result.append(item)
      }
    }
    if result.count > limit {
      return Array(result.suffix(limit))
    }
    return result
  }

  private func trimLocked() {
    let retained = readAllLocked(limit: Self.maxRetainedRecords)
    let encoder = JSONEncoder()
    var out = Data()
    for item in retained {
      if let line = try? encoder.encode(item) {
        out.append(line)
        out.append(0x0A)
      }
    }
    try? out.write(to: fileURL, options: .atomic)
    try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
  }
}
