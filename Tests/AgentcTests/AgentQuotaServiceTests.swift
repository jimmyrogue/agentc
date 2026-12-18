import Foundation
import Testing
@testable import agentc

@Suite("AgentQuotaService")
struct AgentQuotaServiceTests {

  @Test("Parses Claude 5h and 7d usage response into remaining percentages and reset timestamps")
  func parsesClaudeUsage() {
    let json = """
      {
        "five_hour": {
          "utilization": 33.0,
          "utilization_precise": 33.4,
          "resets_at": "2026-12-17T11:40:00+00:00"
        },
        "seven_day": {
          "utilization": 43.0,
          "utilization_precise": 42.2,
          "resets_at": "2026-12-21T03:00:00+00:00"
        }
      }
      """
    let snap = AgentQuotaService.parseClaudeUsageResponse(
      data: Data(json.utf8),
      planLabel: "Max 5x"
    )
    #expect(snap.status == .ok)
    #expect(snap.planLabel == "Max 5x")
    #expect(snap.windows.count == 2)

    #expect(snap.windows[0].label == "5h")
    #expect(abs(snap.windows[0].remainingPercent - 66.6) < 0.01)
    #expect(snap.windows[0].resetsAt != nil)

    #expect(snap.windows[1].label == "7d")
    #expect(abs(snap.windows[1].remainingPercent - 57.8) < 0.01)
    #expect(snap.windows[1].resetsAt != nil)
  }

  @Test("Parses Codex wham/usage response with primary 5h and secondary 7d windows")
  func parsesCodexUsage() {
    let json = """
      {
        "plan_type": "plus",
        "rate_limit": {
          "primary_window": {
            "used_percent": 25,
            "limit_window_seconds": 18000,
            "reset_at": 1797507600
          },
          "secondary_window": {
            "used_percent": 60.5,
            "limit_window_seconds": 604800,
            "reset_at": 1797939600
          }
        }
      }
      """
    let snap = AgentQuotaService.parseCodexUsageResponse(data: Data(json.utf8))
    #expect(snap.status == .ok)
    #expect(snap.planLabel == "Plus")
    #expect(snap.windows.count == 2)
    #expect(snap.windows[0].label == "5h")
    #expect(snap.windows[0].remainingPercent == 75.0)
    #expect(snap.windows[0].resetsAt == Date(timeIntervalSince1970: 1797507600))
    #expect(snap.windows[1].label == "7d")
    #expect(snap.windows[1].remainingPercent == 39.5)
  }

  @Test("Parses Codex local session JSONL rate_limits fallback")
  func parsesCodexLocalJSONL() throws {
    let tmp = FileManager.default.temporaryDirectory
      .appendingPathComponent("agentc-codex-quota-\(UUID().uuidString).jsonl")
    defer { try? FileManager.default.removeItem(at: tmp) }

    let content = """
      {"type":"event_msg","payload":{"type":"token_count","rate_limits":{"primary":{"used_percent":10,"window_minutes":300,"resets_at":1797500000}}}}
      {"type":"event_msg","payload":{"type":"token_count","rate_limits":{"primary":{"used_percent":40,"window_minutes":300,"resets_at":1797507600},"secondary":{"used_percent":15,"window_minutes":10080,"resets_at":1797939600}}}}
      """
    try content.write(to: tmp, atomically: true, encoding: .utf8)

    let snap = AgentQuotaService.parseCodexLocalJSONL(fileURL: tmp)
    #expect(snap != nil)
    #expect(snap?.status == .ok)
    #expect(snap?.source == "local")
    #expect(snap?.windows.count == 2)
    #expect(snap?.windows[0].label == "5h")
    #expect(snap?.windows[0].remainingPercent == 60.0)
    #expect(snap?.windows[1].label == "7d")
    #expect(snap?.windows[1].remainingPercent == 85.0)
  }

  @Test("Parses Antigravity fetchAvailableModels quotaInfo pools")
  func parsesAntigravityModels() {
    let json = """
      {
        "models": {
          "gemini-3-pro": {
            "displayName": "Gemini 3 Pro",
            "quotaInfo": {
              "remainingFraction": 0.82,
              "resetTime": "2026-12-17T14:00:00Z"
            }
          },
          "gemini-3-pro-high": {
            "displayName": "Gemini 3 Pro High",
            "quotaInfo": {
              "remainingFraction": 0.74,
              "resetTime": "2026-12-17T13:30:00Z"
            }
          },
          "claude-sonnet-4": {
            "displayName": "Claude Sonnet 4",
            "quotaInfo": {
              "remainingFraction": 0.50,
              "resetTime": "2026-12-17T15:00:00Z"
            }
          }
        }
      }
      """
    let snap = AgentQuotaService.parseAntigravityModelsResponse(data: Data(json.utf8))
    #expect(snap.status == .ok)
    #expect(snap.windows.count == 2)
    #expect(snap.windows[0].label == "Gemini")
    #expect(abs(snap.windows[0].remainingPercent - 74.0) < 0.01)
    #expect(snap.windows[1].label == "Claude")
    #expect(abs(snap.windows[1].remainingPercent - 50.0) < 0.01)
  }

  @Test("Formats countdowns and parses Go nanosecond ISO8601 timestamps")
  func formatsCountdownsAndNanoDates() {
    let now = Date(timeIntervalSince1970: 1_700_000_000)
    #expect(
      AgentQuotaFormatter.formatResetCountdown(
        until: now.addingTimeInterval(3 * 86400 + 5 * 3600),
        now: now,
        isChinese: true
      ) == "3天5小时"
    )
    #expect(
      AgentQuotaFormatter.formatResetCountdown(
        until: now.addingTimeInterval(2 * 3600 + 15 * 60),
        now: now,
        isChinese: false
      ) == "2h 15m"
    )
    #expect(
      AgentQuotaFormatter.formatResetCountdown(
        until: now.addingTimeInterval(-10),
        now: now,
        isChinese: true
      ) == "即将刷新"
    )

    let parsedNano = AgentQuotaService.parseISO8601Date("2026-12-11T23:44:33.311264001-05:00")
    #expect(parsedNano != nil)
  }

  @Test("Fails closed with proxyRequired when socks5Proxy is nil and tokens exist")
  func failsClosedWithoutProxy() async throws {
    let fm = FileManager.default
    let home = fm.temporaryDirectory.appendingPathComponent(
      "agentc-quota-noproxy-\(UUID().uuidString)", isDirectory: true)
    try fm.createDirectory(at: home, withIntermediateDirectories: true)
    defer {
      AgentQuotaService.invalidateCache(for: home)
      try? fm.removeItem(at: home)
    }

    // Claude unexpired credentials
    let claudeDir = home.appendingPathComponent(".claude", isDirectory: true)
    try fm.createDirectory(at: claudeDir, withIntermediateDirectories: true)
    let futureMs = Int64((Date().timeIntervalSince1970 + 3600) * 1000)
    let claudeJSON = """
      {
        "claudeAiOauth": {
          "accessToken": "test-claude-token",
          "expiresAt": \(futureMs),
          "subscriptionType": "max",
          "rateLimitTier": "default_claude_max_5x"
        }
      }
      """
    try claudeJSON.write(
      to: claudeDir.appendingPathComponent(".credentials.json"),
      atomically: true,
      encoding: .utf8
    )

    // Antigravity unexpired credentials
    let agyDir = home.appendingPathComponent(".gemini/antigravity-cli", isDirectory: true)
    try fm.createDirectory(at: agyDir, withIntermediateDirectories: true)
    let futureISO = ISO8601DateFormatter().string(from: Date().addingTimeInterval(3600))
    let agyJSON = """
      {
        "auth_method": "pro",
        "token": {
          "access_token": "test-agy-token",
          "expiry": "\(futureISO)"
        }
      }
      """
    try agyJSON.write(
      to: agyDir.appendingPathComponent("antigravity-oauth-token"),
      atomically: true,
      encoding: .utf8
    )

    // Codex auth without local JSONL sessions
    let codexDir = home.appendingPathComponent(".codex", isDirectory: true)
    try fm.createDirectory(at: codexDir, withIntermediateDirectories: true)
    let codexAuthJSON = """
      {
        "tokens": {
          "access_token": "test-codex-token"
        }
      }
      """
    try codexAuthJSON.write(
      to: codexDir.appendingPathComponent("auth.json"),
      atomically: true,
      encoding: .utf8
    )

    let quotas = await AgentQuotaService.fetchQuotas(
      profileHome: home,
      socks5Proxy: nil,
      force: true
    )

    #expect(quotas["claude"]?.status == .proxyRequired)
    #expect(quotas["claude"]?.planLabel == "Max 5x")
    #expect(quotas["claude"]?.detail == "Proxy required")

    #expect(quotas["agy"]?.status == .proxyRequired)
    #expect(quotas["agy"]?.planLabel == "Pro")
    #expect(quotas["agy"]?.detail == "Proxy required")

    #expect(quotas["codex"]?.status == .proxyRequired)
    #expect(quotas["codex"]?.detail == "Proxy required")
  }

  @Test("Returns offline local Codex JSONL rate limits when socks5Proxy is nil")
  func returnsCodexLocalRateLimitsWithoutProxy() async throws {
    let fm = FileManager.default
    let home = fm.temporaryDirectory.appendingPathComponent(
      "agentc-quota-codex-local-\(UUID().uuidString)", isDirectory: true)
    let sessionsDir = home.appendingPathComponent(".codex/sessions/2026", isDirectory: true)
    try fm.createDirectory(at: sessionsDir, withIntermediateDirectories: true)
    defer {
      AgentQuotaService.invalidateCache(for: home)
      try? fm.removeItem(at: home)
    }

    let codexAuth = #"{"tokens":{"access_token":"test-codex-token"}}"#
    try codexAuth.write(
      to: home.appendingPathComponent(".codex/auth.json"),
      atomically: true,
      encoding: .utf8
    )

    let jsonl = """
      {"type":"event_msg","payload":{"type":"token_count","rate_limits":{"primary":{"used_percent":20,"window_minutes":300,"resets_at":1797507600},"secondary":{"used_percent":35,"window_minutes":10080,"resets_at":1797939600}}}}
      """
    try jsonl.write(
      to: sessionsDir.appendingPathComponent("session-1.jsonl"),
      atomically: true,
      encoding: .utf8
    )

    let quotas = await AgentQuotaService.fetchQuotas(
      profileHome: home,
      socks5Proxy: nil,
      force: true
    )

    #expect(quotas["codex"]?.status == .ok)
    #expect(quotas["codex"]?.source == "local")
    #expect(quotas["codex"]?.windows.count == 2)
    #expect(quotas["codex"]?.windows[0].remainingPercent == 80.0)
    #expect(quotas["codex"]?.windows[1].remainingPercent == 65.0)
    #expect(quotas["claude"]?.status == .notSignedIn)
    #expect(quotas["agy"]?.status == .notSignedIn)
  }
}
