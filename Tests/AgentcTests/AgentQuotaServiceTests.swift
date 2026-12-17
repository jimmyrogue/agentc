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
}
