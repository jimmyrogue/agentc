import Foundation
import Synchronization

struct AgentQuotaWindow: Codable, Sendable, Equatable, Identifiable {
  let id: String
  let label: String
  let remainingPercent: Double
  let resetsAt: Date?
}

enum AgentQuotaStatus: String, Codable, Sendable, Equatable {
  case ok
  case notSignedIn
  case tokenExpired
  case rateLimited
  case error
}

struct AgentQuotaSnapshot: Codable, Sendable, Equatable {
  let agentId: String
  let status: AgentQuotaStatus
  let planLabel: String?
  let windows: [AgentQuotaWindow]
  let source: String?
  let detail: String?
  let fetchedAt: Date
}

enum AgentQuotaFormatter {
  static func formatResetCountdown(
    until date: Date,
    now: Date = Date(),
    isChinese: Bool,
    compact: Bool = false
  ) -> String {
    let interval = date.timeIntervalSince(now)
    if interval <= 0 {
      return isChinese ? "即将刷新" : "Resetting"
    }
    let totalMinutes = max(1, Int(ceil(interval / 60.0)))
    let days = totalMinutes / (24 * 60)
    let hours = (totalMinutes % (24 * 60)) / 60
    let minutes = totalMinutes % 60

    if days > 0 {
      if hours > 0 {
        if compact {
          return isChinese ? "\(days)天\(hours)时" : "\(days)d\(hours)h"
        }
        return isChinese ? "\(days)天\(hours)小时" : "\(days)d \(hours)h"
      }
      return isChinese ? "\(days)天" : "\(days)d"
    }
    if hours > 0 {
      if minutes > 0 {
        if compact {
          return isChinese ? "\(hours)时\(minutes)分" : "\(hours)h\(minutes)m"
        }
        return isChinese ? "\(hours)小时\(minutes)分" : "\(hours)h \(minutes)m"
      }
      return isChinese ? (compact ? "\(hours)时" : "\(hours)小时") : "\(hours)h"
    }
    return isChinese ? "\(minutes)分" : "\(minutes)m"
  }

  static func formatWindowLabel(seconds: Int?) -> String {
    guard let seconds, seconds > 0 else { return "Quota" }
    if seconds >= 86400 * 6 {
      let days = max(1, Int((Double(seconds) / 86400.0).rounded()))
      return "\(days)d"
    }
    if seconds >= 3600 {
      let hours = max(1, Int((Double(seconds) / 3600.0).rounded()))
      return "\(hours)h"
    }
    let mins = max(1, seconds / 60)
    return "\(mins)m"
  }

  static func formatWindowLabel(minutes: Int?) -> String {
    guard let minutes, minutes > 0 else { return "Quota" }
    return formatWindowLabel(seconds: minutes * 60)
  }
}

enum AgentQuotaService {
  static let supportedQuotaAgentIds = ["claude", "codex", "agy"]
  private static let cacheTTLSeconds: TimeInterval = 60

  private struct CacheKey: Hashable, Sendable {
    let profileHomePath: String
  }

  private struct CacheEntry: Sendable {
    let fetchedAt: Date
    let snapshots: [String: AgentQuotaSnapshot]
  }

  private static let cache = Mutex<[CacheKey: CacheEntry]>([:])

  static func invalidateCache(for profileHome: URL? = nil) {
    cache.withLock { store in
      if let profileHome {
        store.removeValue(forKey: CacheKey(profileHomePath: profileHome.path))
      } else {
        store.removeAll()
      }
    }
  }

  static func fetchQuotas(
    profileHome: URL,
    force: Bool = false
  ) async -> [String: AgentQuotaSnapshot] {
    let key = CacheKey(profileHomePath: profileHome.path)
    let now = Date()
    let cachedEntry = cache.withLock { $0[key] }
    if !force, let cachedEntry, now.timeIntervalSince(cachedEntry.fetchedAt) < cacheTTLSeconds {
      return cachedEntry.snapshots
    }

    let previous = cachedEntry?.snapshots ?? [:]
    let fetched = await withTaskGroup(of: (String, AgentQuotaSnapshot).self) { group in
      group.addTask {
        let snap = await fetchClaudeQuota(profileHome: profileHome, previous: previous["claude"])
        return ("claude", snap)
      }
      group.addTask {
        let snap = await fetchCodexQuota(profileHome: profileHome, previous: previous["codex"])
        return ("codex", snap)
      }
      group.addTask {
        let snap = await fetchAntigravityQuota(profileHome: profileHome, previous: previous["agy"])
        return ("agy", snap)
      }
      var result: [String: AgentQuotaSnapshot] = [:]
      for await (id, snap) in group {
        result[id] = snap
      }
      return result
    }

    cache.withLock { store in
      store[key] = CacheEntry(fetchedAt: Date(), snapshots: fetched)
    }
    return fetched
  }

  // MARK: - HTTP Session

  private static func makeSession() -> URLSession {
    let config = URLSessionConfiguration.ephemeral
    config.timeoutIntervalForRequest = 8
    config.timeoutIntervalForResource = 12
    return URLSession(configuration: config)
  }

  // MARK: - Claude Code

  private static func fetchClaudeQuota(
    profileHome: URL,
    previous: AgentQuotaSnapshot?
  ) async -> AgentQuotaSnapshot {
    let now = Date()
    let credURL = profileHome.appendingPathComponent(".claude/.credentials.json")
    guard let data = try? Data(contentsOf: credURL),
      let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
      let oauth = root["claudeAiOauth"] as? [String: Any],
      let token = oauth["accessToken"] as? String,
      !token.isEmpty
    else {
      return AgentQuotaSnapshot(
        agentId: "claude",
        status: .notSignedIn,
        planLabel: nil,
        windows: [],
        source: nil,
        detail: nil,
        fetchedAt: now
      )
    }

    let planLabel = formatClaudePlanLabel(
      subscriptionType: oauth["subscriptionType"] as? String,
      rateLimitTier: oauth["rateLimitTier"] as? String
    )

    if let expiresAtMs = doubleValue(oauth["expiresAt"]),
      expiresAtMs > 0,
      Date(timeIntervalSince1970: expiresAtMs / 1000.0) < now.addingTimeInterval(-30)
    {
      return AgentQuotaSnapshot(
        agentId: "claude",
        status: .tokenExpired,
        planLabel: planLabel,
        windows: [],
        source: nil,
        detail: "Claude OAuth token expired",
        fetchedAt: now
      )
    }

    guard let url = URL(string: "https://api.anthropic.com/api/oauth/usage") else {
      return AgentQuotaSnapshot(
        agentId: "claude",
        status: .error,
        planLabel: planLabel,
        windows: [],
        source: nil,
        detail: "Invalid URL",
        fetchedAt: now
      )
    }

    var req = URLRequest(url: url)
    req.httpMethod = "GET"
    req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
    req.setValue("oauth-2025-04-20", forHTTPHeaderField: "anthropic-beta")
    req.setValue("claude-code/2.1.0", forHTTPHeaderField: "User-Agent")

    let session = makeSession()
    defer { session.invalidateAndCancel() }

    do {
      let (respData, resp) = try await session.data(for: req)
      let statusCode = (resp as? HTTPURLResponse)?.statusCode ?? 0
      if statusCode == 401 || statusCode == 403 {
        return AgentQuotaSnapshot(
          agentId: "claude",
          status: .tokenExpired,
          planLabel: planLabel,
          windows: [],
          source: "api",
          detail: "HTTP \(statusCode)",
          fetchedAt: now
        )
      }
      if statusCode == 429 {
        if let previous, previous.status == .ok, !previous.windows.isEmpty {
          return previous
        }
        return AgentQuotaSnapshot(
          agentId: "claude",
          status: .rateLimited,
          planLabel: planLabel,
          windows: [],
          source: "api",
          detail: "HTTP 429",
          fetchedAt: now
        )
      }
      guard statusCode == 200 else {
        return AgentQuotaSnapshot(
          agentId: "claude",
          status: .error,
          planLabel: planLabel,
          windows: [],
          source: "api",
          detail: "HTTP \(statusCode)",
          fetchedAt: now
        )
      }
      return parseClaudeUsageResponse(data: respData, planLabel: planLabel, now: now)
    } catch {
      if let previous, previous.status == .ok, !previous.windows.isEmpty {
        return previous
      }
      return AgentQuotaSnapshot(
        agentId: "claude",
        status: .error,
        planLabel: planLabel,
        windows: [],
        source: "api",
        detail: error.localizedDescription,
        fetchedAt: now
      )
    }
  }

  static func parseClaudeUsageResponse(
    data: Data,
    planLabel: String? = nil,
    now: Date = Date()
  ) -> AgentQuotaSnapshot {
    guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
      return AgentQuotaSnapshot(
        agentId: "claude",
        status: .error,
        planLabel: planLabel,
        windows: [],
        source: "api",
        detail: "Invalid JSON",
        fetchedAt: now
      )
    }

    var windows: [AgentQuotaWindow] = []
    if let fiveHour = obj["five_hour"] as? [String: Any],
      let util = doubleValue(fiveHour["utilization_precise"] ?? fiveHour["utilization"])
    {
      let remaining = clampPercent(100.0 - util)
      let resetsAt = parseISO8601Date(fiveHour["resets_at"] as? String)
      windows.append(
        AgentQuotaWindow(id: "5h", label: "5h", remainingPercent: remaining, resetsAt: resetsAt)
      )
    }
    if let sevenDay = obj["seven_day"] as? [String: Any],
      let util = doubleValue(sevenDay["utilization_precise"] ?? sevenDay["utilization"])
    {
      let remaining = clampPercent(100.0 - util)
      let resetsAt = parseISO8601Date(sevenDay["resets_at"] as? String)
      windows.append(
        AgentQuotaWindow(id: "7d", label: "7d", remainingPercent: remaining, resetsAt: resetsAt)
      )
    }

    if windows.isEmpty {
      return AgentQuotaSnapshot(
        agentId: "claude",
        status: .error,
        planLabel: planLabel,
        windows: [],
        source: "api",
        detail: "No quota windows in response",
        fetchedAt: now
      )
    }

    return AgentQuotaSnapshot(
      agentId: "claude",
      status: .ok,
      planLabel: planLabel,
      windows: windows,
      source: "api",
      detail: nil,
      fetchedAt: now
    )
  }

  private static func formatClaudePlanLabel(subscriptionType: String?, rateLimitTier: String?) -> String? {
    if let tier = rateLimitTier?.lowercased() {
      if tier.contains("max_20x") { return "Max 20x" }
      if tier.contains("max_5x") { return "Max 5x" }
      if tier.contains("max") { return "Max" }
    }
    if let sub = subscriptionType?.trimmingCharacters(in: .whitespacesAndNewlines), !sub.isEmpty {
      return sub.prefix(1).uppercased() + sub.dropFirst()
    }
    return nil
  }

  // MARK: - Codex

  private static func fetchCodexQuota(
    profileHome: URL,
    previous: AgentQuotaSnapshot?
  ) async -> AgentQuotaSnapshot {
    let now = Date()
    let authURL = profileHome.appendingPathComponent(".codex/auth.json")
    var accessToken: String?
    var accountId: String?

    if let data = try? Data(contentsOf: authURL),
      let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    {
      if let tokens = root["tokens"] as? [String: Any] {
        accessToken = tokens["access_token"] as? String
        accountId = (tokens["account_id"] as? String) ?? (tokens["chatgpt_account_id"] as? String)
      }
      if accessToken == nil {
        accessToken = root["access_token"] as? String
      }
      if accountId == nil {
        accountId = (root["chatgpt_account_id"] as? String) ?? (root["account_id"] as? String)
      }
    }

    if let token = accessToken, !token.isEmpty,
      let url = URL(string: "https://chatgpt.com/backend-api/wham/usage")
    {
      var req = URLRequest(url: url)
      req.httpMethod = "GET"
      req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
      if let accountId, !accountId.isEmpty {
        req.setValue(accountId, forHTTPHeaderField: "ChatGPT-Account-Id")
      }
      req.setValue("codex-cli/1.0", forHTTPHeaderField: "User-Agent")

      let session = makeSession()
      defer { session.invalidateAndCancel() }

      do {
        let (respData, resp) = try await session.data(for: req)
        let statusCode = (resp as? HTTPURLResponse)?.statusCode ?? 0
        if statusCode == 200 {
          let parsed = parseCodexUsageResponse(data: respData, now: now)
          if parsed.status == .ok {
            return parsed
          }
        } else if statusCode == 401 || statusCode == 403 {
          if let local = parseLatestCodexLocalRateLimits(profileHome: profileHome, now: now) {
            return local
          }
          return AgentQuotaSnapshot(
            agentId: "codex",
            status: .tokenExpired,
            planLabel: nil,
            windows: [],
            source: "api",
            detail: "HTTP \(statusCode)",
            fetchedAt: now
          )
        } else if statusCode == 429, let previous, previous.status == .ok {
          return previous
        }
      } catch {
        // Fall through to local JSONL fallback
      }
    }

    if let local = parseLatestCodexLocalRateLimits(profileHome: profileHome, now: now) {
      return local
    }

    if let previous, previous.status == .ok, !previous.windows.isEmpty {
      return previous
    }

    let hasAuth = accessToken != nil && !(accessToken?.isEmpty ?? true)
    return AgentQuotaSnapshot(
      agentId: "codex",
      status: hasAuth ? .error : .notSignedIn,
      planLabel: nil,
      windows: [],
      source: nil,
      detail: hasAuth ? "Unable to fetch Codex usage" : nil,
      fetchedAt: now
    )
  }

  static func parseCodexUsageResponse(
    data: Data,
    now: Date = Date()
  ) -> AgentQuotaSnapshot {
    guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
      return AgentQuotaSnapshot(
        agentId: "codex",
        status: .error,
        planLabel: nil,
        windows: [],
        source: "api",
        detail: "Invalid JSON",
        fetchedAt: now
      )
    }

    let planRaw = (obj["plan_type"] as? String) ?? ((obj["subscription"] as? [String: Any])?["plan_type"] as? String)
    let planLabel = planRaw.flatMap { raw -> String? in
      let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !trimmed.isEmpty else { return nil }
      return trimmed.prefix(1).uppercased() + trimmed.dropFirst()
    }

    var windows: [AgentQuotaWindow] = []
    if let rateLimit = obj["rate_limit"] as? [String: Any] {
      if let primary = rateLimit["primary_window"] as? [String: Any],
        let used = doubleValue(primary["used_percent"])
      {
        let label = AgentQuotaFormatter.formatWindowLabel(
          seconds: intValue(primary["limit_window_seconds"]) ?? 18000
        )
        let resetsAt = parseCodexResetDate(window: primary, now: now)
        windows.append(
          AgentQuotaWindow(
            id: "primary",
            label: label,
            remainingPercent: clampPercent(100.0 - used),
            resetsAt: resetsAt
          )
        )
      }
      if let secondary = rateLimit["secondary_window"] as? [String: Any],
        let used = doubleValue(secondary["used_percent"])
      {
        let label = AgentQuotaFormatter.formatWindowLabel(
          seconds: intValue(secondary["limit_window_seconds"]) ?? 604800
        )
        let resetsAt = parseCodexResetDate(window: secondary, now: now)
        windows.append(
          AgentQuotaWindow(
            id: "secondary",
            label: label,
            remainingPercent: clampPercent(100.0 - used),
            resetsAt: resetsAt
          )
        )
      }
    }

    if windows.isEmpty {
      return AgentQuotaSnapshot(
        agentId: "codex",
        status: .error,
        planLabel: planLabel,
        windows: [],
        source: "api",
        detail: "No rate_limit windows",
        fetchedAt: now
      )
    }

    return AgentQuotaSnapshot(
      agentId: "codex",
      status: .ok,
      planLabel: planLabel,
      windows: windows,
      source: "api",
      detail: nil,
      fetchedAt: now
    )
  }

  static func parseLatestCodexLocalRateLimits(
    profileHome: URL,
    now: Date = Date()
  ) -> AgentQuotaSnapshot? {
    let sessionsDir = profileHome.appendingPathComponent(".codex/sessions", isDirectory: true)
    let fm = FileManager.default
    guard fm.fileExists(atPath: sessionsDir.path) else { return nil }

    guard let enumerator = fm.enumerator(
      at: sessionsDir,
      includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey],
      options: [.skipsHiddenFiles]
    ) else { return nil }

    var candidates: [(url: URL, mtime: Date)] = []
    for case let url as URL in enumerator {
      guard url.pathExtension.lowercased() == "jsonl" else { continue }
      let vals = try? url.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey])
      guard vals?.isRegularFile == true else { continue }
      candidates.append((url, vals?.contentModificationDate ?? .distantPast))
    }
    candidates.sort { $0.mtime > $1.mtime }

    for item in candidates.prefix(5) {
      if let snap = parseCodexLocalJSONL(fileURL: item.url, now: now) {
        return snap
      }
    }
    return nil
  }

  static func parseCodexLocalJSONL(fileURL: URL, now: Date = Date()) -> AgentQuotaSnapshot? {
    guard let handle = try? FileHandle(forReadingFrom: fileURL) else { return nil }
    defer { try? handle.close() }
    let fileSize = (try? handle.seekToEnd()) ?? 0
    let maxRead: UInt64 = 512 * 1024
    if fileSize > maxRead {
      try? handle.seek(toOffset: fileSize - maxRead)
    } else {
      try? handle.seek(toOffset: 0)
    }
    guard let data = try? handle.readToEnd(),
      let text = String(data: data, encoding: .utf8)
    else { return nil }

    let lines = text.split(separator: "\n", omittingEmptySubsequences: true)
    for line in lines.reversed() {
      guard line.contains("rate_limits"),
        let lineData = line.data(using: .utf8),
        let obj = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any],
        let payload = obj["payload"] as? [String: Any],
        let rl = payload["rate_limits"] as? [String: Any]
      else { continue }

      var windows: [AgentQuotaWindow] = []
      if let primary = rl["primary"] as? [String: Any],
        let used = doubleValue(primary["used_percent"])
      {
        let label = AgentQuotaFormatter.formatWindowLabel(
          minutes: intValue(primary["window_minutes"]) ?? 300
        )
        let resetsAt = parseCodexResetDate(window: primary, now: now)
        windows.append(
          AgentQuotaWindow(
            id: "primary",
            label: label,
            remainingPercent: clampPercent(100.0 - used),
            resetsAt: resetsAt
          )
        )
      }
      if let secondary = rl["secondary"] as? [String: Any],
        let used = doubleValue(secondary["used_percent"])
      {
        let label = AgentQuotaFormatter.formatWindowLabel(
          minutes: intValue(secondary["window_minutes"]) ?? 10080
        )
        let resetsAt = parseCodexResetDate(window: secondary, now: now)
        windows.append(
          AgentQuotaWindow(
            id: "secondary",
            label: label,
            remainingPercent: clampPercent(100.0 - used),
            resetsAt: resetsAt
          )
        )
      }
      if !windows.isEmpty {
        return AgentQuotaSnapshot(
          agentId: "codex",
          status: .ok,
          planLabel: nil,
          windows: windows,
          source: "local",
          detail: nil,
          fetchedAt: now
        )
      }
    }
    return nil
  }

  private static func parseCodexResetDate(window: [String: Any], now: Date) -> Date? {
    if let ts = doubleValue(window["reset_at"] ?? window["resets_at"]), ts > 0 {
      return Date(timeIntervalSince1970: ts)
    }
    if let rawStr = (window["reset_at"] as? String) ?? (window["resets_at"] as? String),
      let parsed = parseISO8601Date(rawStr)
    {
      return parsed
    }
    if let afterSec = doubleValue(window["reset_after_seconds"]), afterSec > 0 {
      return now.addingTimeInterval(afterSec)
    }
    return nil
  }

  // MARK: - Antigravity (agy)

  private static func fetchAntigravityQuota(
    profileHome: URL,
    previous: AgentQuotaSnapshot?
  ) async -> AgentQuotaSnapshot {
    let now = Date()
    let tokenURL = profileHome.appendingPathComponent(".gemini/antigravity-cli/antigravity-oauth-token")
    guard let data = try? Data(contentsOf: tokenURL),
      let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
      let tokenObj = root["token"] as? [String: Any],
      let accessToken = tokenObj["access_token"] as? String,
      !accessToken.isEmpty
    else {
      return AgentQuotaSnapshot(
        agentId: "agy",
        status: .notSignedIn,
        planLabel: nil,
        windows: [],
        source: nil,
        detail: nil,
        fetchedAt: now
      )
    }

    let planLabel = (root["auth_method"] as? String).flatMap { method -> String? in
      let lower = method.lowercased()
      if lower == "consumer" { return nil }
      return method.prefix(1).uppercased() + method.dropFirst()
    }

    if let expiryStr = tokenObj["expiry"] as? String,
      let expiryDate = parseISO8601Date(expiryStr),
      expiryDate < now.addingTimeInterval(-30)
    {
      return AgentQuotaSnapshot(
        agentId: "agy",
        status: .tokenExpired,
        planLabel: planLabel,
        windows: [],
        source: nil,
        detail: "OAuth token expired",
        fetchedAt: now
      )
    }

    let endpoints = [
      "https://daily-cloudcode-pa.googleapis.com/v1internal:fetchAvailableModels",
      "https://cloudcode-pa.googleapis.com/v1internal:fetchAvailableModels",
    ]

    let session = makeSession()
    defer { session.invalidateAndCancel() }

    var lastStatus = 0
    var lastError: String?

    for endpoint in endpoints {
      guard let url = URL(string: endpoint) else { continue }
      var req = URLRequest(url: url)
      req.httpMethod = "POST"
      req.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
      req.setValue("application/json", forHTTPHeaderField: "Content-Type")
      req.setValue("antigravity", forHTTPHeaderField: "User-Agent")
      req.httpBody = Data("{}".utf8)

      do {
        let (respData, resp) = try await session.data(for: req)
        let statusCode = (resp as? HTTPURLResponse)?.statusCode ?? 0
        lastStatus = statusCode
        if statusCode == 401 || statusCode == 403 {
          return AgentQuotaSnapshot(
            agentId: "agy",
            status: .tokenExpired,
            planLabel: planLabel,
            windows: [],
            source: "api",
            detail: "HTTP \(statusCode)",
            fetchedAt: now
          )
        }
        if statusCode == 429 {
          if let previous, previous.status == .ok, !previous.windows.isEmpty {
            return previous
          }
          return AgentQuotaSnapshot(
            agentId: "agy",
            status: .rateLimited,
            planLabel: planLabel,
            windows: [],
            source: "api",
            detail: "HTTP 429",
            fetchedAt: now
          )
        }
        if statusCode == 200 {
          let parsed = parseAntigravityModelsResponse(data: respData, planLabel: planLabel, now: now)
          if parsed.status == .ok {
            return parsed
          }
        }
      } catch {
        lastError = error.localizedDescription
      }
    }

    if let previous, previous.status == .ok, !previous.windows.isEmpty {
      return previous
    }

    return AgentQuotaSnapshot(
      agentId: "agy",
      status: .error,
      planLabel: planLabel,
      windows: [],
      source: "api",
      detail: lastError ?? (lastStatus > 0 ? "HTTP \(lastStatus)" : "Request failed"),
      fetchedAt: now
    )
  }

  static func parseAntigravityModelsResponse(
    data: Data,
    planLabel: String? = nil,
    now: Date = Date()
  ) -> AgentQuotaSnapshot {
    guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
      return AgentQuotaSnapshot(
        agentId: "agy",
        status: .error,
        planLabel: planLabel,
        windows: [],
        source: "api",
        detail: "Invalid JSON",
        fetchedAt: now
      )
    }

    guard let models = obj["models"] as? [String: [String: Any]] else {
      return AgentQuotaSnapshot(
        agentId: "agy",
        status: .error,
        planLabel: planLabel,
        windows: [],
        source: "api",
        detail: "No models in response",
        fetchedAt: now
      )
    }

    struct PoolAcc {
      let id: String
      let label: String
      var minRemaining: Double
      var earliestReset: Date?
    }

    var pools: [String: PoolAcc] = [:]
    for (modelKey, modelObj) in models {
      guard let quotaInfo = modelObj["quotaInfo"] as? [String: Any],
        let fraction = doubleValue(quotaInfo["remainingFraction"])
      else { continue }

      let remaining = clampPercent(fraction * 100.0)
      let resetDate = parseISO8601Date(quotaInfo["resetTime"] as? String)
      let displayName = (modelObj["displayName"] as? String) ?? modelKey
      let lower = (modelKey + " " + displayName).lowercased()

      let poolId: String
      let poolLabel: String
      if lower.contains("claude") {
        poolId = "claude"
        poolLabel = "Claude"
      } else if lower.contains("flash") {
        poolId = "flash"
        poolLabel = "Flash"
      } else if lower.contains("pro") || lower.contains("gemini") {
        poolId = "gemini"
        poolLabel = "Gemini"
      } else {
        poolId = "other"
        poolLabel = "Quota"
      }

      if var existing = pools[poolId] {
        existing.minRemaining = min(existing.minRemaining, remaining)
        if let resetDate {
          if let cur = existing.earliestReset {
            existing.earliestReset = min(cur, resetDate)
          } else {
            existing.earliestReset = resetDate
          }
        }
        pools[poolId] = existing
      } else {
        pools[poolId] = PoolAcc(
          id: poolId,
          label: poolLabel,
          minRemaining: remaining,
          earliestReset: resetDate
        )
      }
    }

    let priority = ["gemini": 0, "claude": 1, "flash": 2, "other": 3]
    let sortedPools = pools.values.sorted { lhs, rhs in
      let lp = priority[lhs.id] ?? 9
      let rp = priority[rhs.id] ?? 9
      if lp != rp { return lp < rp }
      return lhs.minRemaining < rhs.minRemaining
    }

    let windows: [AgentQuotaWindow]
    if sortedPools.count == 1, let only = sortedPools.first {
      let label: String
      if let reset = only.earliestReset, reset.timeIntervalSince(now) > 86400 {
        label = "7d"
      } else {
        label = "5h"
      }
      windows = [
        AgentQuotaWindow(
          id: only.id,
          label: label,
          remainingPercent: only.minRemaining,
          resetsAt: only.earliestReset
        )
      ]
    } else {
      windows = sortedPools.prefix(2).map { pool in
        AgentQuotaWindow(
          id: pool.id,
          label: pool.label,
          remainingPercent: pool.minRemaining,
          resetsAt: pool.earliestReset
        )
      }
    }

    if windows.isEmpty {
      return AgentQuotaSnapshot(
        agentId: "agy",
        status: .error,
        planLabel: planLabel,
        windows: [],
        source: "api",
        detail: "No quotaInfo available",
        fetchedAt: now
      )
    }

    return AgentQuotaSnapshot(
      agentId: "agy",
      status: .ok,
      planLabel: planLabel,
      windows: windows,
      source: "api",
      detail: nil,
      fetchedAt: now
    )
  }

  // MARK: - Helpers

  private static func clampPercent(_ value: Double) -> Double {
    max(0.0, min(100.0, value))
  }

  private static func doubleValue(_ raw: Any?) -> Double? {
    if let d = raw as? Double { return d }
    if let i = raw as? Int { return Double(i) }
    if let i = raw as? Int64 { return Double(i) }
    if let s = raw as? String { return Double(s) }
    return nil
  }

  private static func intValue(_ raw: Any?) -> Int? {
    if let i = raw as? Int { return i }
    if let i = raw as? Int64 { return Int(i) }
    if let d = raw as? Double { return Int(d) }
    if let s = raw as? String { return Int(s) }
    return nil
  }

  static func parseISO8601Date(_ raw: String?) -> Date? {
    guard let raw, !raw.isEmpty else { return nil }
    let frac = ISO8601DateFormatter()
    frac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    if let date = frac.date(from: raw) {
      return date
    }
    let basic = ISO8601DateFormatter()
    basic.formatOptions = [.withInternetDateTime]
    if let date = basic.date(from: raw) {
      return date
    }
    // Handle nanosecond precision timestamps (e.g. Go's 9 fractional digits like .311264001-05:00)
    if let dotIdx = raw.firstIndex(of: ".") {
      let afterDot = raw.index(after: dotIdx)
      if let tzIdx = raw[afterDot...].firstIndex(where: { $0 == "Z" || $0 == "+" || $0 == "-" }) {
        let fracDigits = raw[afterDot..<tzIdx]
        if fracDigits.count > 3 {
          let truncated = String(raw[..<afterDot]) + String(fracDigits.prefix(3)) + String(raw[tzIdx...])
          if let date = frac.date(from: truncated) {
            return date
          }
        }
      }
    }
    return nil
  }
}
