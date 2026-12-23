import Foundation
import Testing

@testable import agentc

@Suite("Built-in Claude Extensions (Privacy, StatusLine, Notifications)")
struct ClaudeExtensionsTests {
  @Test func storePersistsWithRestrictedPermissionsAndDeduplicatesWords() throws {
    let tmpDir = URL(fileURLWithPath: NSTemporaryDirectory())
      .appendingPathComponent("agentc-ext-store-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tmpDir) }

    let url = tmpDir.appendingPathComponent("claude-extensions.json")
    let raw = ClaudeExtensionsConfig(
      privacy: PrivacyRedactionConfig(
        enabled: true,
        maskSecrets: true,
        maskPersonalData: false,
        maskedWords: ["  AcmeCorp  ", "", "internal.acme.local", "AcmeCorp"]
      ),
      statusLine: StatusLineConfig(
        enabled: true,
        showModel: true,
        showGit: true,
        showContext: true,
        showRateLimits: false,
        showCost: true,
        showRegion: true
      ),
      notifications: ClaudeNotificationConfig(
        enabled: true,
        notifyOnTurnComplete: true,
        minDurationSeconds: 9999,
        notifyOnQuestion: true,
        playSound: false
      )
    )
    try ClaudeExtensionsStore.save(raw, to: url)

    let loaded = ClaudeExtensionsStore.load(from: url)
    #expect(loaded.privacy.enabled == true)
    #expect(loaded.privacy.maskPersonalData == false)
    #expect(loaded.privacy.maskedWords == ["AcmeCorp", "internal.acme.local"])
    #expect(loaded.statusLine.enabled == true)
    #expect(loaded.statusLine.showRateLimits == false)
    #expect(loaded.notifications.minDurationSeconds == 600)
    #expect(loaded.notifications.playSound == false)
    #expect(loaded.updatedAt != nil)

    let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
    let perms = (attrs[.posixPermissions] as? NSNumber)?.intValue
    #expect(perms == 0o600)
  }

  @Test func privacyRedactorMasksSecretsPIIAndCustomWordsReversibly() {
    let config = PrivacyRedactionConfig(
      enabled: true,
      maskSecrets: true,
      maskPersonalData: true,
      maskedWords: ["ColdFlame", "internal.coldflame.io"]
    )

    let apiKey = "sk-proj-9f8e7d6c5b4a32109876543210abcdef"
    let githubToken = "ghp_1234567890abcdef1234567890abcdef"
    let jwt = "eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0NTY3ODkwIn0.abc123def456ghi789"
    let email = "alice.dev@example.com"
    let phone = "13812345678"
    let validCard = "4532 0151 1283 0366"
    let invalidCard = "4532 0151 1283 0367"

    let input = """
      Company ColdFlame uses https://admin:s3cr3tPass@internal.coldflame.io with key \(apiKey),
      token \(githubToken), jwt \(jwt), email \(email), phone \(phone),
      card \(validCard), noncard \(invalidCard).
      """

    let result = PrivacyRedactor.redact(input, config: config)
    #expect(result.count >= 8)
    #expect(!result.text.contains(apiKey))
    #expect(!result.text.contains(githubToken))
    #expect(!result.text.contains(jwt))
    #expect(!result.text.contains("s3cr3tPass"))
    #expect(!result.text.contains(email))
    #expect(!result.text.contains(phone))
    #expect(!result.text.contains(validCard))
    #expect(!result.text.contains("ColdFlame"))
    #expect(!result.text.contains("internal.coldflame.io"))
    // Non-Luhn 16-digit number should NOT be redacted as a payment card.
    #expect(result.text.contains(invalidCard))
    // URL scheme and username stay readable.
    #expect(result.text.contains("https://admin:"))

    let restored = PrivacyRedactor.restore(result.text, replacements: result.replacements)
    #expect(restored == input)
  }

  @Test func privacyRedactorReusesStablePlaceholdersAcrossTurns() {
    let config = PrivacyRedactionConfig(
      enabled: true,
      maskSecrets: true,
      maskPersonalData: true,
      maskedWords: ["SecretProj"]
    )
    let first = PrivacyRedactor.redact("Check SecretProj with alice@example.com", config: config)
    let second = PrivacyRedactor.redact(
      "Deploy SecretProj for bob@example.com and alice@example.com",
      config: config,
      existingMap: first.replacements
    )

    let firstWordToken = first.replacements.first { $0.value == "SecretProj" }?.key
    let secondWordToken = second.replacements.first { $0.value == "SecretProj" }?.key
    #expect(firstWordToken != nil)
    #expect(firstWordToken == secondWordToken)

    let aliceFirst = first.replacements.first { $0.value == "alice@example.com" }?.key
    let aliceSecond = second.replacements.first { $0.value == "alice@example.com" }?.key
    let bobSecond = second.replacements.first { $0.value == "bob@example.com" }?.key
    #expect(aliceFirst == aliceSecond)
    #expect(bobSecond != nil && bobSecond != aliceSecond)
  }

  @Test func statusLineManagerSyncsIdempotentlyAndRestoresPreviousCustomConfig() throws {
    let tmpHome = URL(fileURLWithPath: NSTemporaryDirectory())
      .appendingPathComponent("agentc-statusline-home-\(UUID().uuidString)")
    let claudeDir = tmpHome.appendingPathComponent(".claude", isDirectory: true)
    try FileManager.default.createDirectory(at: claudeDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tmpHome) }

    let settingsURL = claudeDir.appendingPathComponent("settings.json")
    let initial: [String: Any] = [
      "model": "opus",
      "statusLine": [
        "type": "command",
        "command": "~/.claude/my-custom-statusline.sh",
      ],
    ]
    let initialData = try JSONSerialization.data(withJSONObject: initial, options: [.prettyPrinted])
    try initialData.write(to: settingsURL)

    // Enable managed statusLine -> backs up previous custom statusLine and writes agentc command
    try ClaudeStatusLineManager.syncSettings(profileHomeDir: tmpHome, enabled: true)
    let enabledObj = try #require(
      try JSONSerialization.jsonObject(with: Data(contentsOf: settingsURL)) as? [String: Any]
    )
    #expect(enabledObj["model"] as? String == "opus")
    #expect((enabledObj["statusLine"] as? [String: Any])?["command"] as? String == ClaudeStatusLineManager.containerCommand)
    #expect((enabledObj["agentcPreviousStatusLine"] as? [String: Any])?["command"] as? String == "~/.claude/my-custom-statusline.sh")

    // Idempotent second call keeps backup intact
    try ClaudeStatusLineManager.syncSettings(profileHomeDir: tmpHome, enabled: true)
    let enabledAgain = try #require(
      try JSONSerialization.jsonObject(with: Data(contentsOf: settingsURL)) as? [String: Any]
    )
    #expect((enabledAgain["agentcPreviousStatusLine"] as? [String: Any])?["command"] as? String == "~/.claude/my-custom-statusline.sh")

    // Disable -> restores user's original custom statusLine and cleans backup key
    try ClaudeStatusLineManager.syncSettings(profileHomeDir: tmpHome, enabled: false)
    let restoredObj = try #require(
      try JSONSerialization.jsonObject(with: Data(contentsOf: settingsURL)) as? [String: Any]
    )
    #expect((restoredObj["statusLine"] as? [String: Any])?["command"] as? String == "~/.claude/my-custom-statusline.sh")
    #expect(restoredObj["agentcPreviousStatusLine"] == nil)
    #expect(restoredObj["model"] as? String == "opus")
  }

  @Test func statusLineManagerStagesConfigAndGatewayHandlesRedactAction() async throws {
    let tmpDir = URL(fileURLWithPath: NSTemporaryDirectory())
      .appendingPathComponent("agentc-sl-stage-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tmpDir) }

    let sourceDir = try #require(ClaudeStatusLineManager.resolveScriptDirectory())
    let stagedDir = tmpDir.appendingPathComponent("staged")
    let slConfig = StatusLineConfig(enabled: true, showCost: false, showRegion: true)
    try ClaudeStatusLineManager.stageSessionStatusLine(
      from: sourceDir,
      to: stagedDir,
      config: slConfig,
      regionCode: "us"
    )
    #expect(FileManager.default.fileExists(atPath: stagedDir.appendingPathComponent("statusline.mjs").path))
    let cfgData = try Data(contentsOf: stagedDir.appendingPathComponent("config.json"))
    let cfgObj = try #require(try JSONSerialization.jsonObject(with: cfgData) as? [String: Any])
    #expect(cfgObj["showCost"] as? Bool == false)
    #expect(cfgObj["regionCode"] as? String == "US")

    // Verify TranslatorGateway redact action uses persisted extensions config
    let extURL = tmpDir.appendingPathComponent("claude-extensions.json")
    try ClaudeExtensionsStore.save(
      ClaudeExtensionsConfig(
        privacy: PrivacyRedactionConfig(
          enabled: true,
          maskSecrets: true,
          maskPersonalData: true,
          maskedWords: ["TopSecretCodename"]
        )
      ),
      to: extURL
    )
    let activityURL = tmpDir.appendingPathComponent("activity.jsonl")
    let activityStore = ClaudeExtensionActivityStore(fileURL: activityURL)
    let gateway = TranslatorGateway(
      extensionsConfigURL: extURL,
      activityStore: activityStore,
      workspacePath: "/tmp/demo-app"
    )
    let reqData = try JSONSerialization.data(
      withJSONObject: [
        "action": "redact",
        "text": "Fix TopSecretCodename for user@example.com",
      ]
    )
    let resp = await gateway.handlePayload(reqData)
    #expect(resp.ok == true)
    #expect(resp.redactedCount == 2)
    let redactedText = try #require(resp.text)
    let replacements = try #require(resp.replacements)
    #expect(!redactedText.contains("TopSecretCodename"))
    #expect(!redactedText.contains("user@example.com"))
    #expect(
      PrivacyRedactor.restore(redactedText, replacements: replacements)
        == "Fix TopSecretCodename for user@example.com"
    )

    // Verify activity store recorded redaction without leaking raw sensitive values
    activityStore.record(
      ClaudeExtensionActivityRecord(
        kind: .translateInput,
        ok: true,
        workspaceName: "demo-app",
        model: "glm-5.3-flash",
        latencyMs: 240,
        inputChars: 20,
        outputChars: 42,
        summary: "glm-5.3-flash · 20→42 chars"
      )
    )
    activityStore.record(
      ClaudeExtensionActivityRecord(
        kind: .notification,
        ok: true,
        workspaceName: "demo-app",
        summary: "本轮任务已完成 (32s)"
      )
    )
    let snap = activityStore.snapshot(window: "24h")
    #expect(snap.totalTranslations == 1)
    #expect(snap.inputTranslations == 1)
    #expect(snap.avgTranslationLatencyMs == 240)
    #expect(snap.totalRedactionEvents == 1)
    #expect(snap.totalRedactedItems == 2)
    #expect(snap.piiHits == 1)
    #expect(snap.wordHits == 1)
    #expect(snap.totalNotifications == 1)
    #expect(snap.hourlyBuckets.count == 24)
    #expect(snap.records.count == 3)
    let rawLog = try String(contentsOf: activityURL, encoding: .utf8)
    #expect(!rawLog.contains("TopSecretCodename"))
    #expect(!rawLog.contains("user@example.com"))
  }
}
