import AgentIsolation
import Foundation
import HostBridge
import Testing

#if canImport(FoundationNetworking)
  import FoundationNetworking
#endif

@testable import agentc

@Suite("Built-in Claude Code Translator")
struct TranslatorTests {
  @Test func defaultConfigUsesFinalDisplayOnlyPipeline() {
    let config = TranslatorConfig()
    #expect(config.enabled == false)
    #expect(config.inputLanguage == "cn")
    #expect(config.promptLanguage == "en")
    #expect(config.claudeLanguage == "same-as-prompt")
    #expect(config.outputLanguage == "cn")
    #expect(config.outputMode == "display-only")
    #expect(config.outputTrigger == "final")
    #expect(config.timeoutSeconds == 60)
  }

  @Test func storePersistsWithRestrictedPermissionsAndNormalizesValues() throws {
    let tmpDir = URL(fileURLWithPath: NSTemporaryDirectory())
      .appendingPathComponent("agentc-translator-store-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tmpDir) }

    let url = tmpDir.appendingPathComponent("translator.json")
    let raw = TranslatorConfig(
      enabled: true,
      providerId: "deepseek",
      apiUrl: "  https://api.deepseek.com/v1/chat/completions  ",
      model: " deepseek-chat ",
      apiKey: " sk-secret-123 ",
      reasoningEffort: "invalid-effort",
      timeoutSeconds: 999,
      inputLanguage: "invalid",
      promptLanguage: "en",
      claudeLanguage: "same-as-prompt",
      outputLanguage: "cn",
      outputMode: "display-only",
      outputTrigger: "final"
    )
    try TranslatorStore.save(raw, to: url)

    let loaded = TranslatorStore.load(from: url)
    #expect(loaded.enabled == true)
    #expect(loaded.apiUrl == "https://api.deepseek.com/v1/chat/completions")
    #expect(loaded.model == "deepseek-chat")
    #expect(loaded.apiKey == "sk-secret-123")
    #expect(loaded.reasoningEffort == "default")
    #expect(loaded.timeoutSeconds == 300)
    #expect(loaded.inputLanguage == "cn")
    #expect(loaded.updatedAt != nil)

    let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
    let perms = (attrs[.posixPermissions] as? NSNumber)?.intValue
    #expect(perms == 0o600)
  }

  @Test func buildURLRequestValidatesCredentialsAndReasoningEffort() throws {
    let missingKey = TranslatorConfig(
      apiUrl: "https://api.deepseek.com/v1/chat/completions",
      model: "deepseek-chat",
      apiKey: ""
    )
    switch TranslatorGateway.buildURLRequest(
      config: missingKey, systemPrompt: "sys", text: "你好", maxTokens: 512)
    {
    case .success:
      Issue.record("Expected missing API key error for remote endpoint")
    case .failure(let err):
      #expect(err.errorKind == "credentials")
    }

    // Loopback endpoints (e.g. Ollama / local gateway) may omit the API key.
    let loopback = TranslatorConfig(
      apiUrl: "http://127.0.0.1:11434/v1/chat/completions",
      model: "qwen2.5:7b",
      apiKey: "",
      reasoningEffort: "default"
    )
    switch TranslatorGateway.buildURLRequest(
      config: loopback, systemPrompt: "sys", text: "你好", maxTokens: 512)
    {
    case .failure(let err):
      Issue.record("Unexpected failure for loopback config: \(err)")
    case .success(let req):
      #expect(req.value(forHTTPHeaderField: "Authorization") == nil)
      let body = try JSONSerialization.jsonObject(with: try #require(req.httpBody)) as? [String: Any]
      #expect(body?["model"] as? String == "qwen2.5:7b")
      #expect(body?["reasoning_effort"] == nil)
      #expect(body?["stream"] as? Bool == false)
    }

    // Non-default reasoning effort is forwarded alongside Bearer auth.
    let glm = TranslatorConfig(
      apiUrl: "https://open.bigmodel.cn/api/coding/paas/v4/chat/completions",
      model: "glm-5.3-flash",
      apiKey: "sk-test-token",
      reasoningEffort: "low"
    )
    switch TranslatorGateway.buildURLRequest(
      config: glm, systemPrompt: "sys", text: "你好", maxTokens: 1024)
    {
    case .failure(let err):
      Issue.record("Unexpected failure: \(err)")
    case .success(let req):
      #expect(req.value(forHTTPHeaderField: "Authorization") == "Bearer sk-test-token")
      let body = try JSONSerialization.jsonObject(with: try #require(req.httpBody)) as? [String: Any]
      #expect(body?["reasoning_effort"] as? String == "low")
      #expect(body?["max_tokens"] as? Int == 1024)
    }
  }

  @Test func parseChatCompletionResponseHandlesSuccessAndErrors() {
    let okJSON = Data(
      """
      {"model":"glm-5.3-flash","choices":[{"finish_reason":"stop","message":{"content":"Check the login flow."}}]}
      """.utf8)
    let ok = TranslatorGateway.parseChatCompletionResponse(
      data: okJSON, statusCode: 200, fallbackModel: "fallback", latencyMs: 120)
    #expect(ok.ok == true)
    #expect(ok.text == "Check the login flow.")
    #expect(ok.model == "glm-5.3-flash")
    #expect(ok.latencyMs == 120)

    let lengthJSON = Data(
      """
      {"choices":[{"finish_reason":"length","message":{"content":"Partial output"}}]}
      """.utf8)
    let truncated = TranslatorGateway.parseChatCompletionResponse(
      data: lengthJSON, statusCode: 200, fallbackModel: "m", latencyMs: 50)
    #expect(truncated.ok == false)
    #expect(truncated.errorKind == "api-length")
    #expect(truncated.partialText == "Partial output")

    let httpErrJSON = Data("""
      {"error":{"message":"Invalid API key"}}
      """.utf8)
    let unauthorized = TranslatorGateway.parseChatCompletionResponse(
      data: httpErrJSON, statusCode: 401, fallbackModel: "m", latencyMs: 30)
    #expect(unauthorized.ok == false)
    #expect(unauthorized.errorKind == "api-http")
    #expect(unauthorized.status == 401)
    #expect(unauthorized.message?.contains("Invalid API key") == true)

    let empty = TranslatorGateway.parseChatCompletionResponse(
      data: Data("""
        {"choices":[{"finish_reason":"stop","message":{"content":"   "}}]}
        """.utf8),
      statusCode: 200, fallbackModel: "m", latencyMs: 10)
    #expect(empty.ok == false)
    #expect(empty.errorKind == "api-response")
  }

  @Test func pluginArgumentInjectionIsIdempotent() {
    let base = ["--model", "opus"]
    let injected = TranslatorPluginManager.injectPluginArguments(into: base)
    #expect(injected == ["--plugin-dir", TranslatorPluginManager.containerPluginPath, "--model", "opus"])

    let twice = TranslatorPluginManager.injectPluginArguments(into: injected)
    #expect(twice == injected)

    let equalsForm = ["--plugin-dir=\(TranslatorPluginManager.containerPluginPath)", "--continue"]
    #expect(TranslatorPluginManager.injectPluginArguments(into: equalsForm) == equalsForm)
  }

  @Test func stageSessionPluginWritesRuntimeConfigWithoutLeakingAPIKey() throws {
    let repoRoot = URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent()
      .deletingLastPathComponent()
      .deletingLastPathComponent()
    let sourcePlugin = repoRoot.appendingPathComponent(
      "Sources/agentc/Resources/Plugins/interaction-translator")
    #expect(FileManager.default.fileExists(atPath: sourcePlugin.path))

    let stageRoot = URL(fileURLWithPath: NSTemporaryDirectory())
      .appendingPathComponent("agentc-stage-plugin-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: stageRoot) }
    try FileManager.default.createDirectory(at: stageRoot, withIntermediateDirectories: true)

    let staged = stageRoot.appendingPathComponent("translator-plugin")
    let secretKey = "sk-super-secret-host-only-key-999"
    let cfg = TranslatorConfig(
      enabled: true,
      providerId: "deepseek",
      apiUrl: "https://api.deepseek.com/v1/chat/completions",
      model: "deepseek-chat",
      apiKey: secretKey,
      timeoutSeconds: 90,
      inputLanguage: "auto",
      promptLanguage: "en",
      claudeLanguage: "en",
      outputLanguage: "cn",
      outputMode: "display-only",
      outputTrigger: "final"
    )
    try TranslatorPluginManager.stageSessionPlugin(from: sourcePlugin, to: staged, config: cfg)

    let runtimeTS = try String(
      contentsOf: staged.appendingPathComponent("hooks/agentc-runtime-config.ts"), encoding: .utf8)
    #expect(runtimeTS.contains("\"output_trigger\" : \"final\""))
    #expect(runtimeTS.contains("\"input_language\" : \"auto\""))
    #expect(runtimeTS.contains("\"modelLabel\" : \"deepseek-chat\""))
    #expect(!runtimeTS.contains(secretKey))

    let manifest = try String(
      contentsOf: staged.appendingPathComponent(".claude-plugin/plugin.json"), encoding: .utf8)
    #expect(manifest.contains("\"agentc-translator\""))
    #expect(!manifest.contains(secretKey))
  }

  @Test func projectSettingsDecodesTranslatorOverride() throws {
    let json = Data("""
      {"agent":{"translatorEnabled":true}}
      """.utf8)
    let settings = try JSONDecoder().decode(ProjectSettings.self, from: json)
    #expect(settings.agent?.translatorEnabled == true)
  }

  @Test func hostBridgeBrokerRegistersTranslatorShimAndReadOnlyPluginMount() throws {
    let repoRoot = URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent()
      .deletingLastPathComponent()
      .deletingLastPathComponent()
    let sourcePlugin = repoRoot.appendingPathComponent(
      "Sources/agentc/Resources/Plugins/interaction-translator")
    let workspace = URL(fileURLWithPath: NSTemporaryDirectory())
      .appendingPathComponent("agentc-ws-translator-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: workspace) }

    let broker = try HostBridgeBroker(
      mappings: [],
      workspace: workspace.path,
      allowRequests: false,
      translatorConfig: TranslatorConfig(enabled: true, model: "glm-5.3-flash"),
      translatorPluginSourceDir: sourcePlugin
    )
    defer { broker.stop() }

    #expect(
      broker.manifest.entries.contains { $0.path == TranslatorGateway.containerExecutablePath })
    #expect(
      broker.attachment.readOnlyMounts.contains {
        $0.containerPath == TranslatorPluginManager.containerPluginPath
      })
  }

  @Test func buildURLRequestAppliesBoundedTimeoutOverrideAndPluginPropagatesStage() throws {
    let cfg = TranslatorConfig(
      enabled: true,
      apiUrl: "https://api.deepseek.com/v1/chat/completions",
      model: "deepseek-chat",
      apiKey: "sk-test",
      timeoutSeconds: 60
    )

    switch TranslatorGateway.buildURLRequest(
      config: cfg, systemPrompt: "sys", text: "hi", maxTokens: 128, timeoutSecondsOverride: 25)
    {
    case .success(let req):
      #expect(req.timeoutInterval == 25)
    case .failure(let err):
      Issue.record("Unexpected failure: \(err)")
    }

    // Override larger than configured ceiling is clamped to config.timeoutSeconds.
    switch TranslatorGateway.buildURLRequest(
      config: cfg, systemPrompt: "sys", text: "hi", maxTokens: 128, timeoutSecondsOverride: 180)
    {
    case .success(let req):
      #expect(req.timeoutInterval == 60)
    case .failure(let err):
      Issue.record("Unexpected failure: \(err)")
    }

    // Verify plugin bridge payload includes both `stage` and `timeoutMs`.
    let repoRoot = URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent()
      .deletingLastPathComponent()
      .deletingLastPathComponent()
    let hooksDir = repoRoot.appendingPathComponent(
      "Sources/agentc/Resources/Plugins/interaction-translator/hooks")
    let clientTS = try String(
      contentsOf: hooksDir.appendingPathComponent("translation-client.ts"), encoding: .utf8)
    let inputTS = try String(
      contentsOf: hooksDir.appendingPathComponent("input-translation.ts"), encoding: .utf8)
    let displayTS = try String(
      contentsOf: hooksDir.appendingPathComponent("display-translation.ts"), encoding: .utf8)
    let registerTS = try String(
      contentsOf: hooksDir.appendingPathComponent("register.ts"), encoding: .utf8)
    #expect(clientTS.contains("timeoutMs: Math.round(budgetMs)"))
    #expect(clientTS.contains("...(stage ? { stage } : {})"))
    #expect(clientTS.contains("const processTimeoutMs = budgetMs + 3000"))
    #expect(inputTS.contains(#"stage: "input""#))
    #expect(displayTS.contains(#"stage: "output""#))
    #expect(displayTS.contains(#"stage: "question""#))
    #expect(registerTS.contains(#"const BYPASS = /^\s*(?:[!#]\S*|\/[^/\s]*(?=\s|$))/i"#))
  }

  @Test func translatorGatewayClassifiesInputVsOutputActivityFromStage() async throws {
    let tmpDir = URL(fileURLWithPath: NSTemporaryDirectory())
      .appendingPathComponent("agentc-tr-stage-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tmpDir) }

    let cfgURL = tmpDir.appendingPathComponent("translator.json")
    try TranslatorStore.save(
      TranslatorConfig(
        enabled: true,
        apiUrl: "http://127.0.0.1:1/v1/chat/completions",
        model: "test-model",
        apiKey: "",
        timeoutSeconds: 10
      ),
      to: cfgURL
    )
    let activityURL = tmpDir.appendingPathComponent("activity.jsonl")
    let store = ClaudeExtensionActivityStore(fileURL: activityURL)
    let gateway = TranslatorGateway(
      configURL: cfgURL,
      activityStore: store,
      workspacePath: tmpDir.path
    )

    let inputPayload = try JSONSerialization.data(withJSONObject: [
      "action": "translate",
      "systemPrompt": "Translate to English",
      "text": "你好",
      "maxTokens": 128,
      "timeoutMs": 1500,
      "stage": "input",
    ])
    _ = await gateway.handlePayload(inputPayload)

    let outputPayload = try JSONSerialization.data(withJSONObject: [
      "action": "translate",
      "systemPrompt": "Translate to Chinese",
      "text": "Hello",
      "maxTokens": 128,
      "stage": "output",
    ])
    _ = await gateway.handlePayload(outputPayload)

    let records = store.loadRecords()
    #expect(records.count == 2)
    #expect(records[0].kind == .translateInput)
    #expect(records[1].kind == .translateOutput)
  }
}
