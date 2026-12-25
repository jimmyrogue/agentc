import Foundation

/// Presets for common OpenAI-compatible translation providers.
struct TranslatorProviderPreset: Identifiable, Sendable, Equatable, Codable {
  let id: String
  let nameZh: String
  let nameEn: String
  let apiUrl: String
  let defaultModel: String
  let defaultReasoningEffort: String
  let requiresAPIKey: Bool

  static let all: [TranslatorProviderPreset] = [
    .init(
      id: "glm",
      nameZh: "智谱 GLM (Coding)",
      nameEn: "Zhipu GLM (Coding)",
      apiUrl: "https://open.bigmodel.cn/api/coding/paas/v4/chat/completions",
      defaultModel: "glm-5.3-flash",
      defaultReasoningEffort: "low",
      requiresAPIKey: true
    ),
    .init(
      id: "dashscope",
      nameZh: "阿里百炼 (通义千问)",
      nameEn: "Alibaba DashScope (Qwen)",
      apiUrl: "https://dashscope.aliyuncs.com/compatible-mode/v1/chat/completions",
      defaultModel: "qwen-plus",
      defaultReasoningEffort: "default",
      requiresAPIKey: true
    ),
    .init(
      id: "deepseek",
      nameZh: "DeepSeek",
      nameEn: "DeepSeek",
      apiUrl: "https://api.deepseek.com/v1/chat/completions",
      defaultModel: "deepseek-chat",
      defaultReasoningEffort: "default",
      requiresAPIKey: true
    ),
    .init(
      id: "openrouter",
      nameZh: "OpenRouter",
      nameEn: "OpenRouter",
      apiUrl: "https://openrouter.ai/api/v1/chat/completions",
      defaultModel: "google/gemini-2.5-flash",
      defaultReasoningEffort: "default",
      requiresAPIKey: true
    ),
    .init(
      id: "local",
      nameZh: "本机网关 (Ollama / Magpie)",
      nameEn: "Local Gateway (Ollama / Magpie)",
      apiUrl: "http://127.0.0.1:11434/v1/chat/completions",
      defaultModel: "qwen2.5:7b",
      defaultReasoningEffort: "default",
      requiresAPIKey: false
    ),
    .init(
      id: "custom",
      nameZh: "自定义 OpenAI 兼容接口",
      nameEn: "Custom OpenAI-Compatible API",
      apiUrl: "",
      defaultModel: "",
      defaultReasoningEffort: "default",
      requiresAPIKey: true
    ),
  ]

  static func preset(for id: String) -> TranslatorProviderPreset? {
    all.first { $0.id == id }
  }
}

/// Host-side persisted configuration for the built-in bidirectional Claude Code translator.
/// Stored at `~/.agentc/translator.json` (0600) so API keys never enter containers.
struct TranslatorConfig: Codable, Sendable, Equatable {
  static let supportedInputLanguages = ["cn", "auto", "en", "jp", "fr"]
  static let supportedPromptLanguages = ["en", "cn", "jp", "fr"]
  static let supportedClaudeLanguages = ["same-as-prompt", "en", "cn", "jp", "fr"]
  static let supportedOutputLanguages = ["cn", "en", "jp", "fr", "same-as-claude"]
  static let supportedOutputModes = ["display-only", "conversation"]
  static let supportedOutputTriggers = ["final", "auto", "manual"]
  static let supportedReasoningEfforts = ["default", "low", "medium", "high"]

  var enabled: Bool
  var providerId: String
  var apiUrl: String
  var model: String
  var apiKey: String
  var reasoningEffort: String
  var timeoutSeconds: Int

  var inputLanguage: String
  var promptLanguage: String
  var claudeLanguage: String
  var outputLanguage: String
  var outputMode: String
  var outputTrigger: String
  var updatedAt: String?

  init(
    enabled: Bool = false,
    providerId: String = "glm",
    apiUrl: String = "https://open.bigmodel.cn/api/coding/paas/v4/chat/completions",
    model: String = "glm-5.3-flash",
    apiKey: String = "",
    reasoningEffort: String = "low",
    timeoutSeconds: Int = 60,
    inputLanguage: String = "cn",
    promptLanguage: String = "en",
    claudeLanguage: String = "same-as-prompt",
    outputLanguage: String = "cn",
    outputMode: String = "display-only",
    outputTrigger: String = "final",
    updatedAt: String? = nil
  ) {
    self.enabled = enabled
    self.providerId = providerId
    self.apiUrl = apiUrl
    self.model = model
    self.apiKey = apiKey
    self.reasoningEffort = reasoningEffort
    self.timeoutSeconds = timeoutSeconds
    self.inputLanguage = inputLanguage
    self.promptLanguage = promptLanguage
    self.claudeLanguage = claudeLanguage
    self.outputLanguage = outputLanguage
    self.outputMode = outputMode
    self.outputTrigger = outputTrigger
    self.updatedAt = updatedAt
  }

  private enum CodingKeys: String, CodingKey {
    case enabled, providerId, apiUrl, model, apiKey, reasoningEffort, timeoutSeconds
    case inputLanguage, promptLanguage, claudeLanguage, outputLanguage
    case outputMode, outputTrigger, updatedAt
  }

  init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
    providerId = try c.decodeIfPresent(String.self, forKey: .providerId) ?? "glm"
    apiUrl =
      try c.decodeIfPresent(String.self, forKey: .apiUrl)
      ?? "https://open.bigmodel.cn/api/coding/paas/v4/chat/completions"
    model = try c.decodeIfPresent(String.self, forKey: .model) ?? "glm-5.3-flash"
    apiKey = try c.decodeIfPresent(String.self, forKey: .apiKey) ?? ""
    reasoningEffort = try c.decodeIfPresent(String.self, forKey: .reasoningEffort) ?? "low"
    timeoutSeconds = try c.decodeIfPresent(Int.self, forKey: .timeoutSeconds) ?? 60
    inputLanguage = try c.decodeIfPresent(String.self, forKey: .inputLanguage) ?? "cn"
    promptLanguage = try c.decodeIfPresent(String.self, forKey: .promptLanguage) ?? "en"
    claudeLanguage = try c.decodeIfPresent(String.self, forKey: .claudeLanguage) ?? "same-as-prompt"
    outputLanguage = try c.decodeIfPresent(String.self, forKey: .outputLanguage) ?? "cn"
    outputMode = try c.decodeIfPresent(String.self, forKey: .outputMode) ?? "display-only"
    outputTrigger = try c.decodeIfPresent(String.self, forKey: .outputTrigger) ?? "final"
    updatedAt = try c.decodeIfPresent(String.self, forKey: .updatedAt)
  }

  /// Returns a sanitized copy with trimmed strings and clamped/validated option values.
  func normalized() -> TranslatorConfig {
    var copy = self
    copy.providerId = providerId.trimmingCharacters(in: .whitespacesAndNewlines)
    if copy.providerId.isEmpty { copy.providerId = "custom" }
    copy.apiUrl = apiUrl.trimmingCharacters(in: .whitespacesAndNewlines)
    copy.model = model.trimmingCharacters(in: .whitespacesAndNewlines)
    copy.apiKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
    copy.reasoningEffort =
      Self.supportedReasoningEfforts.contains(reasoningEffort) ? reasoningEffort : "default"
    copy.timeoutSeconds = min(max(timeoutSeconds, 5), 300)
    copy.inputLanguage =
      Self.supportedInputLanguages.contains(inputLanguage) ? inputLanguage : "cn"
    copy.promptLanguage =
      Self.supportedPromptLanguages.contains(promptLanguage) ? promptLanguage : "en"
    copy.claudeLanguage =
      Self.supportedClaudeLanguages.contains(claudeLanguage) ? claudeLanguage : "same-as-prompt"
    copy.outputLanguage =
      Self.supportedOutputLanguages.contains(outputLanguage) ? outputLanguage : "cn"
    copy.outputMode =
      Self.supportedOutputModes.contains(outputMode) ? outputMode : "display-only"
    copy.outputTrigger =
      Self.supportedOutputTriggers.contains(outputTrigger) ? outputTrigger : "final"
    return copy
  }

  /// Whether the configured endpoint allows omitting an Authorization header (loopback URLs).
  var isLoopbackEndpoint: Bool {
    guard let url = URL(string: apiUrl.trimmingCharacters(in: .whitespacesAndNewlines)),
      let host = url.host?.lowercased()
    else { return false }
    return host == "127.0.0.1" || host == "localhost" || host == "::1"
  }

  /// Whether credentials and endpoint are sufficiently populated to perform requests.
  var isConfigured: Bool {
    guard let url = URL(string: apiUrl.trimmingCharacters(in: .whitespacesAndNewlines)),
      let scheme = url.scheme?.lowercased(),
      scheme == "http" || scheme == "https",
      let host = url.host, !host.isEmpty,
      !model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    else {
      return false
    }
    if !isLoopbackEndpoint && apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      return false
    }
    return true
  }

  /// Generates the TypeScript runtime configuration module written into the session's
  /// staged read-only plugin copy. API keys and custom masked words stay strictly on macOS.
  func runtimeConfigTypeScript(
    translationEnabled: Bool = true,
    extensions: ClaudeExtensionsConfig = ClaudeExtensionsConfig(),
    workspaceName: String = "",
    bridgePath: String = TranslatorGateway.containerExecutablePath
  ) -> String {
    let n = normalized()
    let ext = extensions.normalized()
    let modelLabel = n.model.isEmpty ? "Host Translator" : n.model
    let payload: [String: Any] = [
      "translationEnabled": translationEnabled,
      "privacyEnabled": ext.privacy.enabled,
      "notificationsEnabled": ext.notifications.enabled,
      "notifyOnTurnComplete": ext.notifications.notifyOnTurnComplete,
      "notifyMinDurationSeconds": ext.notifications.minDurationSeconds,
      "notifyOnQuestion": ext.notifications.notifyOnQuestion,
      "workspaceName": workspaceName,
      "backend": "host-bridge",
      "bridgePath": bridgePath,
      "modelLabel": modelLabel,
      "timeoutSeconds": n.timeoutSeconds,
      "input_language": n.inputLanguage,
      "language": n.promptLanguage,
      "claude_language": n.claudeLanguage,
      "output_language": n.outputLanguage,
      "output_mode": n.outputMode,
      "output_trigger": n.outputTrigger,
    ]
    let jsonData =
      (try? JSONSerialization.data(
        withJSONObject: payload, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]))
      ?? Data("{}".utf8)
    let json = String(decoding: jsonData, as: UTF8.self)
    return """
      // Auto-generated per-session by agentc. Non-sensitive settings only; keys & masked words stay on macOS.
      export interface AgentcTranslatorRuntimeConfig {
        translationEnabled?: boolean
        privacyEnabled?: boolean
        notificationsEnabled?: boolean
        notifyOnTurnComplete?: boolean
        notifyMinDurationSeconds?: number
        notifyOnQuestion?: boolean
        workspaceName?: string
        backend?: "host-bridge" | "api"
        bridgePath?: string
        modelLabel?: string
        timeoutSeconds?: number
        input_language?: "cn" | "auto" | "en" | "jp" | "fr"
        language?: "en" | "cn" | "jp" | "fr"
        claude_language?: "same-as-prompt" | "en" | "cn" | "jp" | "fr"
        output_language?: "cn" | "en" | "jp" | "fr" | "same-as-claude"
        output_mode?: "display-only" | "conversation"
        output_trigger?: "final" | "auto" | "manual"
      }

      export const AGENTC_RUNTIME_CONFIG: AgentcTranslatorRuntimeConfig = \(json)
      """
  }
}

enum TranslatorStore {
  static var defaultConfigURL: URL {
    MigrationCheck.homeDir.appendingPathComponent(".agentc/translator.json")
  }

  static func load(from url: URL = defaultConfigURL) -> TranslatorConfig {
    guard let data = try? Data(contentsOf: url),
      let decoded = try? JSONDecoder().decode(TranslatorConfig.self, from: data)
    else {
      return TranslatorConfig()
    }
    return decoded.normalized()
  }

  static func save(_ config: TranslatorConfig, to url: URL = defaultConfigURL) throws {
    let dir = url.deletingLastPathComponent()
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    var toSave = config.normalized()
    toSave.updatedAt = ISO8601DateFormatter().string(from: Date())
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    var data = try encoder.encode(toSave)
    data.append(0x0A)
    try data.write(to: url, options: .atomic)
    try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
  }
}

/// Locates the bundled Claude Code Mods translator plugin directory on the host.
enum TranslatorPluginManager {
  static let containerPluginPath = "/usr/local/share/agentc-translator"

  static func resolvePluginDirectory() -> URL? {
    let fm = FileManager.default
    var candidates: [URL] = []

    #if os(macOS)
      if let resURL = Bundle.main.resourceURL {
        candidates.append(resURL.appendingPathComponent("Plugins/interaction-translator"))
      }
    #endif

    if let resolvedExe = ExecutableLocation.url {
      candidates.append(
        resolvedExe
          .deletingLastPathComponent()
          .deletingLastPathComponent()
          .appendingPathComponent("Resources/Plugins/interaction-translator")
      )
      // Local swift build / swift run fallback: walk up from executable to find repo Sources/.
      var dir = resolvedExe.deletingLastPathComponent()
      for _ in 0..<6 {
        candidates.append(
          dir.appendingPathComponent("Sources/agentc/Resources/Plugins/interaction-translator")
        )
        let parent = dir.deletingLastPathComponent()
        if parent.path == dir.path { break }
        dir = parent
      }
    }

    let cwd = URL(fileURLWithPath: fm.currentDirectoryPath)
    candidates.append(
      cwd.appendingPathComponent("Sources/agentc/Resources/Plugins/interaction-translator")
    )
    candidates.append(
      MigrationCheck.homeDir.appendingPathComponent(".agentc/plugins/interaction-translator")
    )

    for candidate in candidates {
      let manifest = candidate.appendingPathComponent(".claude-plugin/plugin.json")
      let register = candidate.appendingPathComponent("hooks/register.ts")
      if fm.fileExists(atPath: manifest.path), fm.fileExists(atPath: register.path) {
        return candidate.standardizedFileURL
      }
    }
    return nil
  }

  /// Copies the bundled plugin directory to a session-private staging directory and writes
  /// the current non-sensitive runtime configuration (translation, privacy, notifications).
  static func stageSessionPlugin(
    from sourceDir: URL,
    to destinationDir: URL,
    config: TranslatorConfig,
    translationEnabled: Bool = true,
    extensions: ClaudeExtensionsConfig = ClaudeExtensionsConfig(),
    workspaceName: String = "",
    bridgePath: String = TranslatorGateway.containerExecutablePath
  ) throws {
    let fm = FileManager.default
    if fm.fileExists(atPath: destinationDir.path) {
      try fm.removeItem(at: destinationDir)
    }
    try fm.copyItem(at: sourceDir, to: destinationDir)
    try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: destinationDir.path)
    let runtimeConfigURL = destinationDir.appendingPathComponent("hooks/agentc-runtime-config.ts")
    try Data(
      config.runtimeConfigTypeScript(
        translationEnabled: translationEnabled,
        extensions: extensions,
        workspaceName: workspaceName,
        bridgePath: bridgePath
      ).utf8
    ).write(to: runtimeConfigURL, options: .atomic)
    try? fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: runtimeConfigURL.path)

    // Keep plugin.json userConfig defaults aligned with agentc settings as well.
    let manifestURL = destinationDir.appendingPathComponent(".claude-plugin/plugin.json")
    if let raw = try? Data(contentsOf: manifestURL),
      var root = (try? JSONSerialization.jsonObject(with: raw)) as? [String: Any],
      var userConfig = root["userConfig"] as? [String: Any]
    {
      let n = config.normalized()
      let overrides: [String: String] = [
        "backend": "host-bridge",
        "input_language": n.inputLanguage,
        "language": n.promptLanguage,
        "claude_language": n.claudeLanguage,
        "output_language": n.outputLanguage,
        "output_mode": n.outputMode,
        "output_trigger": n.outputTrigger,
      ]
      for (key, value) in overrides {
        if var field = userConfig[key] as? [String: Any] {
          field["default"] = value
          userConfig[key] = field
        }
      }
      root["userConfig"] = userConfig
      if var updated = try? JSONSerialization.data(
        withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
      {
        updated.append(0x0A)
        try? updated.write(to: manifestURL, options: .atomic)
        try? fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: manifestURL.path)
      }
    }
  }

  /// Prepends `--plugin-dir <containerPluginPath>` unless the caller already passed the same dir.
  static func injectPluginArguments(
    into arguments: [String],
    pluginPath: String = containerPluginPath
  ) -> [String] {
    var alreadyPresent = false
    for (idx, arg) in arguments.enumerated() {
      if arg == "--plugin-dir", idx + 1 < arguments.count, arguments[idx + 1] == pluginPath {
        alreadyPresent = true
        break
      }
      if arg == "--plugin-dir=\(pluginPath)" {
        alreadyPresent = true
        break
      }
    }
    guard !alreadyPresent else { return arguments }
    return ["--plugin-dir", pluginPath] + arguments
  }
}
