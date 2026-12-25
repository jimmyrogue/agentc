import AgentIsolation
import Foundation
import HostBridge
import Synchronization

#if canImport(FoundationNetworking)
  import FoundationNetworking
#endif

#if canImport(Darwin)
  import Darwin
#elseif canImport(Glibc)
  import Glibc
#elseif canImport(Musl)
  import Musl
#endif

// MARK: - Wire Protocol (Container Plugin <-> Host TranslatorGateway)

struct TranslatorBridgeRequest: Codable, Sendable {
  let action: String?
  let systemPrompt: String?
  let text: String?
  let maxTokens: Int?
  let timeoutMs: Int?
  let stage: String?
  let existingMap: [String: String]?
  let title: String?
  let body: String?
  let kind: String?
  let durationSeconds: Int?
}

struct TranslatorBridgeResponse: Codable, Sendable, Equatable {
  let ok: Bool
  let text: String?
  let model: String?
  let latencyMs: Int?
  let errorKind: String?
  let status: Int?
  let message: String?
  let partialText: String?
  let replacements: [String: String]?
  let redactedCount: Int?

  static func success(
    text: String,
    model: String,
    latencyMs: Int,
    replacements: [String: String]? = nil,
    redactedCount: Int? = nil
  ) -> TranslatorBridgeResponse {
    .init(
      ok: true,
      text: text,
      model: model,
      latencyMs: latencyMs,
      errorKind: nil,
      status: nil,
      message: nil,
      partialText: nil,
      replacements: replacements,
      redactedCount: redactedCount
    )
  }

  static func failure(
    kind: String,
    message: String,
    status: Int? = nil,
    partialText: String? = nil,
    latencyMs: Int? = nil
  ) -> TranslatorBridgeResponse {
    .init(
      ok: false,
      text: nil,
      model: nil,
      latencyMs: latencyMs,
      errorKind: kind,
      status: status,
      message: message,
      partialText: partialText,
      replacements: nil,
      redactedCount: nil
    )
  }
}

struct TranslatorConnectivityResult: Codable, Sendable, Equatable {
  let ok: Bool
  let latencyMs: Int
  let model: String?
  let sampleTranslation: String?
  let error: String?
}

// MARK: - Host-Side OpenAI-Compatible Translation Gateway

/// Executes translation requests directly on the macOS host so:
/// 1) Translation API keys never enter isolated containers.
/// 2) Translation traffic bypasses the VM's overseas SOCKS5 proxy, keeping low latency
///    for domestic APIs (GLM / DashScope / DeepSeek) and local gateways (Ollama / Magpie).
/// 3) Updates made in agentc.app take effect immediately without restarting running VMs.
final class TranslatorGateway: Sendable {
  static let containerExecutablePath = "/usr/local/bin/agentc-translator"
  private static let maxRequestBytes = 1024 * 1024

  private let configURL: URL
  private let extensionsConfigURL: URL
  private let activityStore: ClaudeExtensionActivityStore
  private let sessionId: String?
  private let workspacePath: String?
  private let profile: String?
  private let translationEnabledOverride: Bool?
  private let urlSession: URLSession

  init(
    configURL: URL = TranslatorStore.defaultConfigURL,
    extensionsConfigURL: URL = ClaudeExtensionsStore.defaultConfigURL,
    activityStore: ClaudeExtensionActivityStore = .shared,
    sessionId: String? = nil,
    workspacePath: String? = nil,
    profile: String? = nil,
    translationEnabledOverride: Bool? = nil,
    urlSession: URLSession? = nil
  ) {
    self.configURL = configURL
    self.extensionsConfigURL = extensionsConfigURL
    self.activityStore = activityStore
    self.sessionId = sessionId
    self.workspacePath = workspacePath
    self.profile = profile
    self.translationEnabledOverride = translationEnabledOverride
    if let urlSession {
      self.urlSession = urlSession
    } else {
      let cfg = URLSessionConfiguration.ephemeral
      cfg.timeoutIntervalForRequest = 300
      cfg.timeoutIntervalForResource = 300
      self.urlSession = URLSession(configuration: cfg)
    }
  }

  func handlePayload(_ payload: Data) async -> TranslatorBridgeResponse {
    let decoder = JSONDecoder()
    guard let req = try? decoder.decode(TranslatorBridgeRequest.self, from: payload) else {
      return .failure(kind: "api-request", message: "Invalid translator request JSON.")
    }

    let action = req.action ?? "translate"
    switch action {
    case "translate":
      let config = TranslatorStore.load(from: configURL)
      let effectiveEnabled = translationEnabledOverride ?? config.enabled
      guard effectiveEnabled else {
        return .failure(
          kind: "disabled",
          message: "Translation is disabled for this session."
        )
      }
      let systemPrompt = req.systemPrompt ?? ""
      let text = req.text ?? ""
      let maxTokens = min(max(req.maxTokens ?? 1024, 64), 8192)
      let stage = req.stage ?? "translate"

      let result = await performTranslation(
        config: config,
        systemPrompt: systemPrompt,
        text: text,
        maxTokens: maxTokens,
        timeoutMs: req.timeoutMs
      )
      recordTelemetry(stage: stage, config: config, result: result)
      let wsName = workspacePath.map { URL(fileURLWithPath: $0).lastPathComponent }
      let isInput = stage.lowercased().contains("input") || stage.lowercased().contains("prompt")
      let lat = result.latencyMs
      let outLen = result.text?.count ?? 0
      activityStore.record(
        ClaudeExtensionActivityRecord(
          kind: isInput ? .translateInput : .translateOutput,
          ok: result.ok,
          workspaceName: wsName,
          profile: profile,
          model: result.model ?? config.model,
          latencyMs: lat,
          inputChars: text.count,
          outputChars: outLen,
          summary: result.ok
            ? "\(result.model ?? config.model) · \(text.count)→\(outLen) chars"
            : "\(config.model) · \(result.errorKind ?? "error")",
          errorMessage: result.ok ? nil : result.message
        )
      )
      return result

    case "redact":
      let startedAt = Date()
      let extCfg = ClaudeExtensionsStore.load(from: extensionsConfigURL)
      let result = PrivacyRedactor.redact(
        req.text ?? "",
        config: extCfg.privacy,
        existingMap: req.existingMap ?? [:]
      )
      let latencyMs = max(0, Int(Date().timeIntervalSince(startedAt) * 1000))
      if result.count > 0 {
        let wsName = workspacePath.map { URL(fileURLWithPath: $0).lastPathComponent }
        var categories: [String] = []
        for token in result.replacements.keys {
          if token.hasPrefix("__REDACTED_SECRET_") {
            categories.append("SECRET")
          } else if token.hasPrefix("__REDACTED_PII_") {
            categories.append("PII")
          } else if token.hasPrefix("__REDACTED_WORD_") {
            categories.append("WORD")
          }
        }
        let uniqueCats = Array(Set(categories)).sorted()
        activityStore.record(
          ClaudeExtensionActivityRecord(
            kind: .privacyRedact,
            ok: true,
            workspaceName: wsName,
            profile: profile,
            latencyMs: latencyMs,
            redactedCount: result.count,
            redactedCategories: categories,
            summary: "\(result.count) masked (\(uniqueCats.joined(separator: ", ")))"
          )
        )
      }
      return .success(
        text: result.text,
        model: "privacy-redactor",
        latencyMs: latencyMs,
        replacements: result.replacements,
        redactedCount: result.count
      )

    case "notify":
      let extCfg = ClaudeExtensionsStore.load(from: extensionsConfigURL).notifications
      guard extCfg.enabled else {
        return .success(text: "disabled", model: "notifier", latencyMs: 0)
      }
      let kind = req.kind ?? "turn-complete"
      if kind == "turn-complete" {
        guard extCfg.notifyOnTurnComplete else {
          return .success(text: "skipped", model: "notifier", latencyMs: 0)
        }
        let elapsed = req.durationSeconds ?? 0
        guard elapsed >= extCfg.minDurationSeconds else {
          return .success(text: "below-threshold", model: "notifier", latencyMs: 0)
        }
      } else if kind == "question" {
        guard extCfg.notifyOnQuestion else {
          return .success(text: "skipped", model: "notifier", latencyMs: 0)
        }
      }
      let wsName = workspacePath.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "Claude Code"
      let elapsed = req.durationSeconds ?? 0
      let defaultTitle = kind == "question" ? "Claude 等待确认" : "Claude 任务已完成"
      let title = req.title?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
        ? req.title!
        : defaultTitle
      let subtitle =
        (kind == "turn-complete" && elapsed > 0)
        ? "\(wsName) · 耗时 \(elapsed)s"
        : wsName
      let body = req.body?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
        ? req.body!
        : (kind == "question" ? "请返回终端查看选项并确认下一步操作。" : "本轮对话已结束，可返回终端查看结果。")
      ClaudeHostNotifier.send(
        title: title,
        subtitle: subtitle,
        body: body,
        playSound: extCfg.playSound
      )
      activityStore.record(
        ClaudeExtensionActivityRecord(
          kind: .notification,
          ok: true,
          workspaceName: wsName,
          profile: profile,
          summary: kind == "question" ? "AskUserQuestion · \(body)" : body
        )
      )
      return .success(text: "sent", model: "notifier", latencyMs: 0)

    default:
      return .failure(kind: "api-request", message: "Unsupported translator action: \(action)")
    }
  }

  /// Sends a short Chinese -> English probe to verify endpoint, model, and API key.
  static func testConnection(
    config: TranslatorConfig,
    urlSession: URLSession? = nil
  ) async -> TranslatorConnectivityResult {
    let gateway = TranslatorGateway(urlSession: urlSession)
    let res = await gateway.performTranslation(
      config: config.normalized(),
      systemPrompt:
        "You are a precise technical translator. Translate the user's text into concise, natural English. Return only the translation.",
      text: "请检查登录模块的错误处理逻辑。",
      maxTokens: 128
    )
    if res.ok {
      return TranslatorConnectivityResult(
        ok: true,
        latencyMs: res.latencyMs ?? 0,
        model: res.model ?? config.model,
        sampleTranslation: res.text,
        error: nil
      )
    } else {
      return TranslatorConnectivityResult(
        ok: false,
        latencyMs: res.latencyMs ?? 0,
        model: config.model,
        sampleTranslation: nil,
        error: res.message ?? "Translation request failed."
      )
    }
  }

  enum RequestBuildResult {
    case success(URLRequest)
    case failure(TranslatorBridgeResponse)
  }

  /// Builds the OpenAI-compatible `chat/completions` URLRequest. Exposed internally for unit tests.
  static func buildURLRequest(
    config rawConfig: TranslatorConfig,
    systemPrompt: String,
    text: String,
    maxTokens: Int,
    timeoutSecondsOverride: TimeInterval? = nil
  ) -> RequestBuildResult {
    let config = rawConfig.normalized()
    guard let url = URL(string: config.apiUrl),
      let scheme = url.scheme?.lowercased(),
      scheme == "http" || scheme == "https",
      let host = url.host, !host.isEmpty,
      url.user == nil, url.password == nil
    else {
      return .failure(
        .failure(
          kind: "api-url",
          message: "Invalid translation API URL. Use a complete HTTP or HTTPS chat/completions URL."
        ))
    }

    guard !config.model.isEmpty else {
      return .failure(
        .failure(
          kind: "configuration",
          message: "Translation model ID is empty. Configure it in agentc Translator settings."
        ))
    }

    if !config.isLoopbackEndpoint && config.apiKey.isEmpty {
      return .failure(
        .failure(
          kind: "credentials",
          message: "Translation API key is missing. Configure it in agentc Translator settings."
        ))
    }

    var body: [String: Any] = [
      "model": config.model,
      "messages": [
        ["role": "system", "content": systemPrompt],
        ["role": "user", "content": text],
      ],
      "max_tokens": maxTokens,
      "stream": false,
    ]
    if config.reasoningEffort != "default" {
      body["reasoning_effort"] = config.reasoningEffort
    }

    guard let bodyData = try? JSONSerialization.data(withJSONObject: body) else {
      return .failure(
        .failure(kind: "api-request", message: "Failed to encode translation request JSON."))
    }

    let effectiveTimeout =
      timeoutSecondsOverride.map { min(TimeInterval(config.timeoutSeconds), max(1.0, $0)) }
      ?? TimeInterval(config.timeoutSeconds)
    var request = URLRequest(url: url)
    request.httpMethod = "POST"
    request.timeoutInterval = effectiveTimeout
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    if !config.apiKey.isEmpty {
      request.setValue("Bearer \(config.apiKey)", forHTTPHeaderField: "Authorization")
    }
    request.httpBody = bodyData
    return .success(request)
  }

  /// Parses an OpenAI-compatible `chat/completions` response. Exposed internally for unit tests.
  static func parseChatCompletionResponse(
    data: Data,
    statusCode: Int,
    fallbackModel: String,
    latencyMs: Int
  ) -> TranslatorBridgeResponse {
    guard (200..<300).contains(statusCode) else {
      let detail = extractErrorMessage(from: data) ?? "HTTP \(statusCode)"
      return .failure(
        kind: "api-http",
        message: "HTTP \(statusCode): \(detail)",
        status: statusCode,
        latencyMs: latencyMs
      )
    }

    guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
      let choices = json["choices"] as? [[String: Any]],
      let first = choices.first
    else {
      return .failure(
        kind: "api-response",
        message: "Invalid OpenAI chat/completions response payload.",
        latencyMs: latencyMs
      )
    }

    let messageObj = first["message"] as? [String: Any]
    let content = extractMessageText(messageObj?["content"])
    let finishReason = first["finish_reason"] as? String
    let resolvedModel = (json["model"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)

    if finishReason == "length" {
      return .failure(
        kind: "api-length",
        message: "Translation response was truncated (finish_reason=length).",
        partialText: content,
        latencyMs: latencyMs
      )
    }

    guard let content, !content.isEmpty else {
      return .failure(
        kind: "api-response",
        message: "Translation API returned empty content.",
        latencyMs: latencyMs
      )
    }

    return .success(
      text: content,
      model: (resolvedModel?.isEmpty == false ? resolvedModel! : fallbackModel),
      latencyMs: latencyMs
    )
  }

  private static func extractMessageText(_ raw: Any?) -> String? {
    if let s = raw as? String {
      let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
      return trimmed.isEmpty ? nil : trimmed
    }
    if let parts = raw as? [[String: Any]] {
      let joined = parts.compactMap { part -> String? in
        guard (part["type"] as? String) == "text" || part["type"] == nil else { return nil }
        return part["text"] as? String
      }.joined()
      let trimmed = joined.trimmingCharacters(in: .whitespacesAndNewlines)
      return trimmed.isEmpty ? nil : trimmed
    }
    return nil
  }

  private static func extractErrorMessage(from data: Data) -> String? {
    if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
      if let err = json["error"] as? [String: Any], let msg = err["message"] as? String,
        !msg.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      {
        return String(msg.trimmingCharacters(in: .whitespacesAndNewlines).prefix(220))
      }
      if let msg = json["message"] as? String,
        !msg.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      {
        return String(msg.trimmingCharacters(in: .whitespacesAndNewlines).prefix(220))
      }
    }
    let raw = String(decoding: data.prefix(240), as: UTF8.self)
      .trimmingCharacters(in: .whitespacesAndNewlines)
    return raw.isEmpty ? nil : raw
  }

  func performTranslation(
    config rawConfig: TranslatorConfig,
    systemPrompt: String,
    text: String,
    maxTokens: Int,
    timeoutMs: Int? = nil
  ) async -> TranslatorBridgeResponse {
    let startedAt = Date()
    let config = rawConfig.normalized()
    let timeoutOverride: TimeInterval? = timeoutMs.flatMap { ms in
      guard ms > 0 else { return nil }
      return max(1.0, Double(ms) / 1000.0)
    }
    let effectiveTimeoutSeconds = Int(
      ceil(
        timeoutOverride.map { min(TimeInterval(config.timeoutSeconds), $0) }
          ?? TimeInterval(config.timeoutSeconds)
      )
    )
    let requestResult = Self.buildURLRequest(
      config: config,
      systemPrompt: systemPrompt,
      text: text,
      maxTokens: maxTokens,
      timeoutSecondsOverride: timeoutOverride
    )
    let request: URLRequest
    switch requestResult {
    case .success(let req):
      request = req
    case .failure(let err):
      return err
    }

    do {
      let (data, response) = try await urlSession.data(for: request)
      let latencyMs = max(0, Int(Date().timeIntervalSince(startedAt) * 1000))
      guard let http = response as? HTTPURLResponse else {
        return .failure(
          kind: "api-request",
          message: "Non-HTTP response from translation endpoint.",
          latencyMs: latencyMs
        )
      }
      return Self.parseChatCompletionResponse(
        data: data,
        statusCode: http.statusCode,
        fallbackModel: config.model,
        latencyMs: latencyMs
      )
    } catch is CancellationError {
      let latencyMs = max(0, Int(Date().timeIntervalSince(startedAt) * 1000))
      return .failure(kind: "cancelled", message: "Translation cancelled.", latencyMs: latencyMs)
    } catch let urlErr as URLError {
      let latencyMs = max(0, Int(Date().timeIntervalSince(startedAt) * 1000))
      if urlErr.code == .cancelled {
        return .failure(kind: "cancelled", message: "Translation cancelled.", latencyMs: latencyMs)
      }
      if urlErr.code == .timedOut {
        return .failure(
          kind: "timeout",
          message: "Translation request timed out after \(effectiveTimeoutSeconds)s.",
          latencyMs: latencyMs
        )
      }
      return .failure(
        kind: "api-request",
        message: urlErr.localizedDescription,
        latencyMs: latencyMs
      )
    } catch {
      let latencyMs = max(0, Int(Date().timeIntervalSince(startedAt) * 1000))
      return .failure(
        kind: "api-request",
        message: error.localizedDescription,
        latencyMs: latencyMs
      )
    }
  }

  private func recordTelemetry(
    stage: String,
    config: TranslatorConfig,
    result: TranslatorBridgeResponse
  ) {
    guard sessionId != nil || workspacePath != nil else { return }
    let host = URL(string: config.apiUrl)?.host
    let latencyLabel = result.latencyMs.map { "\($0)ms" } ?? "-"
    let detail =
      result.ok
      ? "\(config.model) · \(latencyLabel)"
      : "\(config.model) · \(result.errorKind ?? "error") · \(latencyLabel)"
    TelemetryStore.shared.recordEvent(
      TelemetryEvent(
        sessionId: sessionId,
        workspacePath: workspacePath,
        kind: result.ok ? .network : .error,
        title: "Translator · \(stage)",
        detail: detail,
        host: host,
        method: "POST",
        durationMs: result.latencyMs,
        ok: result.ok,
        errorMessage: result.ok ? nil : result.message
      )
    )
  }

  static var maxPayloadBytes: Int { maxRequestBytes }
}

// MARK: - HostBridge Transport for Translator

/// Serves one single-shot JSON stdin -> JSON stdout translation request over HostBridge.
/// Runs on HostBridgeBroker's dedicated blocking IO worker thread.
enum TranslatorBridgeTransport {
  private final class AsyncResultBox<Value: Sendable>: Sendable {
    private let state = Mutex<(done: Bool, value: Value?)>((false, nil))

    func complete(_ value: Value) {
      state.withLock { $0 = (true, value) }
    }

    func snapshot() -> (done: Bool, value: Value?) {
      state.withLock { $0 }
    }
  }

  static func serve(
    connection: BridgeConnection,
    gateway: TranslatorGateway,
    isStopped: @escaping @Sendable () -> Bool
  ) throws {
    var stdinBuffer = Data()
    var stdinCredit = false
    var stdinEnded = false
    var terminatedBySignal = false
    var signalName: String? = nil

    func grantStdinCredit() throws {
      guard !stdinCredit, !stdinEnded else { return }
      try connection.enqueue(.init(.stdinReady))
      stdinCredit = true
    }

    func flushOutput(waitUntilEmpty: Bool) throws {
      while !connection.output.isEmpty && !isStopped() {
        var fds = [pollfd(fd: connection.fd, events: Int16(POLLOUT), revents: 0)]
        try BridgePOSIX.poll(&fds, milliseconds: 50)
        if fds[0].revents & Int16(POLLOUT) != 0 {
          try connection.flush()
        } else if fds[0].revents & Int16(POLLERR | POLLHUP | POLLNVAL) != 0 {
          throw BridgeError("Host bridge disconnected while writing translator output")
        }
        if !waitUntilEmpty && connection.output.count < 64 * 1024 {
          break
        }
      }
    }

    func sendStdout(_ data: Data) throws {
      guard !data.isEmpty else { return }
      var offset = data.startIndex
      while offset < data.endIndex {
        let end =
          data.index(offset, offsetBy: BridgeFrame.chunkSize, limitedBy: data.endIndex)
          ?? data.endIndex
        try connection.enqueue(.init(.stdout, Data(data[offset..<end])))
        offset = end
        if connection.output.count >= 64 * 1024 {
          try flushOutput(waitUntilEmpty: false)
        }
      }
      try flushOutput(waitUntilEmpty: true)
    }

    // 1. Read the complete request payload from stdin until stdinEOF.
    try grantStdinCredit()
    try flushOutput(waitUntilEmpty: true)

    while !stdinEnded && !isStopped() && !terminatedBySignal {
      var fds = [
        pollfd(
          fd: connection.fd,
          events: Int16(POLLIN) | (connection.output.isEmpty ? 0 : Int16(POLLOUT)),
          revents: 0)
      ]
      try BridgePOSIX.poll(&fds, milliseconds: 50)
      if fds[0].revents & Int16(POLLOUT) != 0 {
        try connection.flush()
      }
      if fds[0].revents & Int16(POLLIN | POLLHUP | POLLERR) != 0 {
        let frames = try connection.receive()
        for frame in frames {
          switch frame.kind {
          case .stdin:
            guard stdinCredit, !stdinEnded else {
              throw BridgeError("Host bridge stdin credit exceeded")
            }
            stdinCredit = false
            guard stdinBuffer.count + frame.data.count <= TranslatorGateway.maxPayloadBytes else {
              throw BridgeError("Translator request payload exceeds limit")
            }
            stdinBuffer.append(frame.data)
            try grantStdinCredit()
          case .stdinEOF:
            stdinCredit = false
            stdinEnded = true
          case .signal:
            let name = String(decoding: frame.data, as: UTF8.self)
            if name == "INT" || name == "TERM" || name == "HUP" || name == "QUIT" {
              terminatedBySignal = true
              signalName = name
            }
          default:
            throw BridgeError("Unexpected host bridge frame in translator transport")
          }
        }
      }
    }

    if terminatedBySignal || isStopped() {
      let term = BridgeTermination(code: 130, signal: signalName ?? "TERM")
      try? connection.enqueue(.init(.exit, JSONEncoder().encode(term)))
      try? flushOutput(waitUntilEmpty: true)
      return
    }

    // 2. Execute host-side translation asynchronously while polling for guest cancellation signals.
    let box = AsyncResultBox<TranslatorBridgeResponse>()
    let payload = stdinBuffer
    let task = Task {
      let response = await gateway.handlePayload(payload)
      box.complete(response)
    }

    while !isStopped() && !terminatedBySignal {
      let snap = box.snapshot()
      if snap.done, let response = snap.value {
        let encoded = try JSONEncoder().encode(response)
        try sendStdout(encoded)
        let term = BridgeTermination(code: 0, signal: nil)
        try connection.enqueue(.init(.exit, JSONEncoder().encode(term)))
        try flushOutput(waitUntilEmpty: true)
        return
      }
      var fds = [pollfd(fd: connection.fd, events: Int16(POLLIN), revents: 0)]
      try BridgePOSIX.poll(&fds, milliseconds: 50)
      if fds[0].revents & Int16(POLLIN | POLLHUP | POLLERR) != 0 {
        do {
          let frames = try connection.receive()
          for frame in frames {
            if frame.kind == .signal {
              let name = String(decoding: frame.data, as: UTF8.self)
              if name == "INT" || name == "TERM" || name == "HUP" || name == "QUIT" {
                terminatedBySignal = true
                signalName = name
                task.cancel()
              }
            }
          }
        } catch {
          task.cancel()
          throw error
        }
      }
    }

    task.cancel()
    let term = BridgeTermination(code: 130, signal: signalName ?? "TERM")
    try? connection.enqueue(.init(.exit, JSONEncoder().encode(term)))
    try? flushOutput(waitUntilEmpty: true)
  }
}
