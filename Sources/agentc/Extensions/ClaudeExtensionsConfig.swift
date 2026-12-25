import Foundation
#if os(macOS)
  import Darwin
  #if canImport(UserNotifications)
    @preconcurrency import UserNotifications
  #endif
#endif

// MARK: - Persisted Configuration (`~/.agentc/claude-extensions.json`)

struct PrivacyRedactionConfig: Codable, Sendable, Equatable {
  var enabled: Bool
  var maskSecrets: Bool
  var maskPersonalData: Bool
  var maskedWords: [String]

  init(
    enabled: Bool = false,
    maskSecrets: Bool = true,
    maskPersonalData: Bool = true,
    maskedWords: [String] = []
  ) {
    self.enabled = enabled
    self.maskSecrets = maskSecrets
    self.maskPersonalData = maskPersonalData
    self.maskedWords = maskedWords
  }

  func normalized() -> PrivacyRedactionConfig {
    var copy = self
    var seen: Set<String> = []
    copy.maskedWords = maskedWords
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { !$0.isEmpty && seen.insert($0).inserted }
    return copy
  }
}

struct StatusLineConfig: Codable, Sendable, Equatable {
  var enabled: Bool
  var showModel: Bool
  var showGit: Bool
  var showContext: Bool
  var showRateLimits: Bool
  var showCost: Bool
  var showRegion: Bool

  init(
    enabled: Bool = false,
    showModel: Bool = true,
    showGit: Bool = true,
    showContext: Bool = true,
    showRateLimits: Bool = true,
    showCost: Bool = true,
    showRegion: Bool = true
  ) {
    self.enabled = enabled
    self.showModel = showModel
    self.showGit = showGit
    self.showContext = showContext
    self.showRateLimits = showRateLimits
    self.showCost = showCost
    self.showRegion = showRegion
  }
}

struct ClaudeNotificationConfig: Codable, Sendable, Equatable {
  var enabled: Bool
  var notifyOnTurnComplete: Bool
  var minDurationSeconds: Int
  var notifyOnQuestion: Bool
  var playSound: Bool

  init(
    enabled: Bool = false,
    notifyOnTurnComplete: Bool = true,
    minDurationSeconds: Int = 15,
    notifyOnQuestion: Bool = true,
    playSound: Bool = true
  ) {
    self.enabled = enabled
    self.notifyOnTurnComplete = notifyOnTurnComplete
    self.minDurationSeconds = minDurationSeconds
    self.notifyOnQuestion = notifyOnQuestion
    self.playSound = playSound
  }

  func normalized() -> ClaudeNotificationConfig {
    var copy = self
    copy.minDurationSeconds = min(max(minDurationSeconds, 0), 600)
    return copy
  }
}

struct ClaudeExtensionsConfig: Codable, Sendable, Equatable {
  var privacy: PrivacyRedactionConfig
  var statusLine: StatusLineConfig
  var notifications: ClaudeNotificationConfig
  var updatedAt: String?

  init(
    privacy: PrivacyRedactionConfig = PrivacyRedactionConfig(),
    statusLine: StatusLineConfig = StatusLineConfig(),
    notifications: ClaudeNotificationConfig = ClaudeNotificationConfig(),
    updatedAt: String? = nil
  ) {
    self.privacy = privacy
    self.statusLine = statusLine
    self.notifications = notifications
    self.updatedAt = updatedAt
  }

  private enum CodingKeys: String, CodingKey {
    case privacy, statusLine, notifications, updatedAt
  }

  init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    privacy = try c.decodeIfPresent(PrivacyRedactionConfig.self, forKey: .privacy) ?? PrivacyRedactionConfig()
    statusLine = try c.decodeIfPresent(StatusLineConfig.self, forKey: .statusLine) ?? StatusLineConfig()
    notifications = try c.decodeIfPresent(ClaudeNotificationConfig.self, forKey: .notifications) ?? ClaudeNotificationConfig()
    updatedAt = try c.decodeIfPresent(String.self, forKey: .updatedAt)
  }

  func normalized() -> ClaudeExtensionsConfig {
    var copy = self
    copy.privacy = privacy.normalized()
    copy.notifications = notifications.normalized()
    return copy
  }
}

enum ClaudeExtensionsStore {
  static var defaultConfigURL: URL {
    MigrationCheck.homeDir.appendingPathComponent(".agentc/claude-extensions.json")
  }

  static func load(from url: URL = defaultConfigURL) -> ClaudeExtensionsConfig {
    guard let data = try? Data(contentsOf: url),
      let decoded = try? JSONDecoder().decode(ClaudeExtensionsConfig.self, from: data)
    else {
      return ClaudeExtensionsConfig()
    }
    return decoded.normalized()
  }

  static func save(_ config: ClaudeExtensionsConfig, to url: URL = defaultConfigURL) throws {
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

// MARK: - Reversible Privacy Redactor (Magpie-inspired)

struct PrivacyRedactionResult: Codable, Sendable, Equatable {
  let text: String
  /// Map from placeholder token (e.g. `__REDACTED_SECRET_1__`) -> original sensitive string.
  let replacements: [String: String]
  let count: Int
}

/// Reversible local privacy redactor that replaces secrets, personal data, and custom
/// masked words with stable placeholders before prompts leave the machine.
enum PrivacyRedactor {
  private static let existingPlaceholderPattern = #"__REDACTED_(?:SECRET|PII|WORD)_\d+__"#

  private static let secretPatterns: [(pattern: String, group: Int)] = [
    // PEM private key blocks
    (#"-----BEGIN [A-Z0-9 ]*PRIVATE KEY-----[\s\S]+?-----END [A-Z0-9 ]*PRIVATE KEY-----"#, 0),
    // Common vendor API keys & tokens
    (#"\bsk-(?:ant-|proj-|or-v1-|live-|test-)?[A-Za-z0-9_-]{20,}\b"#, 0),
    (#"\b(?:ghp|gho|ghu|ghs|ghr)_[A-Za-z0-9]{20,}\b"#, 0),
    (#"\bgithub_pat_[A-Za-z0-9_]{22,}\b"#, 0),
    (#"\bAKIA[0-9A-Z]{16}\b"#, 0),
    (#"\bAIza[0-9A-Za-z\-_]{35}\b"#, 0),
    (#"\bxox[baprs]-[0-9A-Za-z-]{10,}\b"#, 0),
    // JWTs
    (#"\beyJ[A-Za-z0-9_-]{10,}\.eyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\b"#, 0),
    // URL embedded credentials (capture password group only so scheme/host stay readable)
    (#"\b(?:https?|postgres(?:ql)?|mysql|redis|mongodb(?:\+srv)?|socks5?)://[^:\s/@]+:([^@\s/]{4,})@"#, 1),
    // Explicit Bearer tokens
    (#"(?i)\bBearer[ \t]+([A-Za-z0-9._\-]{20,})"#, 1),
    // Key-value assignments like api_key=..., password: "..."
    (#"(?i)\b(?:api[_-]?key|access[_-]?token|auth[_-]?token|client[_-]?secret|secret[_-]?key|private[_-]?key|password|passwd)[ \t]*[:=][ \t]*["']?([^\s"']{8,})["']?"#, 1),
  ]

  private static let piiPatterns: [(pattern: String, validator: (@Sendable (String) -> Bool)?)] = [
    // Email addresses
    (#"\b[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}\b"#, nil),
    // Mainland China mobile numbers
    (#"(?<!\d)(?:\+?86[- ]?)?1[3-9]\d{9}(?!\d)"#, nil),
    // Mainland China 18-digit resident ID
    (#"(?<!\d)[1-9]\d{5}(?:19|20)\d{2}(?:0[1-9]|1[0-2])(?:0[1-9]|[12]\d|3[01])\d{3}[\dXx](?!\d)"#, nil),
    // Payment card numbers (16-19 digits, optional spaces/hyphens, Luhn-checked)
    (#"(?<!\d)(?:\d[ -]?){15,18}\d(?!\d)"#, { candidate in
      let digits = candidate.filter(\.isNumber)
      guard (16...19).contains(digits.count) else { return false }
      return luhnCheck(digits)
    }),
  ]

  static func redact(
    _ input: String,
    config rawConfig: PrivacyRedactionConfig,
    existingMap: [String: String] = [:]
  ) -> PrivacyRedactionResult {
    let config = rawConfig.normalized()
    guard config.enabled, !input.isEmpty else {
      return PrivacyRedactionResult(text: input, replacements: [:], count: 0)
    }

    var reverseMap: [String: String] = [:]
    var replacements: [String: String] = [:]
    var nextCounters: [String: Int] = ["SECRET": 1, "PII": 1, "WORD": 1]

    for (token, original) in existingMap {
      reverseMap[original] = token
      if let num = extractPlaceholderIndex(token) {
        nextCounters[num.kind] = max(nextCounters[num.kind] ?? 1, num.index + 1)
      }
    }

    func tokenFor(_ original: String, kind: String) -> String {
      if let existing = reverseMap[original] {
        replacements[existing] = original
        return existing
      }
      let idx = nextCounters[kind] ?? 1
      nextCounters[kind] = idx + 1
      let token = "__REDACTED_\(kind)_\(idx)__"
      reverseMap[original] = token
      replacements[token] = original
      return token
    }

    var output = input
    var totalMatches = 0

    func applyRegex(_ pattern: String, group: Int, kind: String, validator: (@Sendable (String) -> Bool)? = nil) {
      guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else { return }
      let ns = output as NSString
      let matches = regex.matches(in: output, range: NSRange(location: 0, length: ns.length))
      guard !matches.isEmpty else { return }

      var mutable = output as NSString
      for match in matches.reversed() {
        guard group < match.numberOfRanges else { continue }
        let range = match.range(at: group)
        guard range.location != NSNotFound, range.length > 0 else { continue }
        let matched = mutable.substring(with: range)
        if matched.contains("__REDACTED_") { continue }
        if let validator, !validator(matched) { continue }
        let placeholder = tokenFor(matched, kind: kind)
        mutable = mutable.replacingCharacters(in: range, with: placeholder) as NSString
        totalMatches += 1
      }
      output = mutable as String
    }

    // 1. Secrets first (longest/highest priority)
    if config.maskSecrets {
      for spec in secretPatterns {
        applyRegex(spec.pattern, group: spec.group, kind: "SECRET")
      }
    }

    // 2. Personal data (PII)
    if config.maskPersonalData {
      for spec in piiPatterns {
        applyRegex(spec.pattern, group: 0, kind: "PII", validator: spec.validator)
      }
    }

    // 3. Custom masked words (longest first to avoid partial shadowing)
    let words = config.maskedWords.sorted { $0.count > $1.count }
    for word in words where !word.isEmpty {
      let escaped = NSRegularExpression.escapedPattern(for: word)
      applyRegex(escaped, group: 0, kind: "WORD")
    }

    return PrivacyRedactionResult(
      text: output,
      replacements: replacements,
      count: totalMatches
    )
  }

  /// Restores placeholders back to original strings (used for display / unit testing).
  static func restore(_ input: String, replacements: [String: String]) -> String {
    guard !replacements.isEmpty, input.contains("__REDACTED_") else { return input }
    var out = input
    for (token, original) in replacements {
      out = out.replacingOccurrences(of: token, with: original)
    }
    return out
  }

  private static func extractPlaceholderIndex(_ token: String) -> (kind: String, index: Int)? {
    guard token.hasPrefix("__REDACTED_"), token.hasSuffix("__") else { return nil }
    let inner = token.dropFirst("__REDACTED_".count).dropLast(2)
    guard let sep = inner.lastIndex(of: "_") else { return nil }
    let kind = String(inner[..<sep])
    guard let idx = Int(inner[inner.index(after: sep)...]) else { return nil }
    return (kind, idx)
  }

  private static func luhnCheck(_ digits: String) -> Bool {
    var sum = 0
    var alternate = false
    for ch in digits.reversed() {
      guard let d = ch.wholeNumberValue else { return false }
      var n = d
      if alternate {
        n *= 2
        if n > 9 { n -= 9 }
      }
      sum += n
      alternate.toggle()
    }
    return sum % 10 == 0
  }
}

// MARK: - Claude Status Line Injector & Stager

enum ClaudeStatusLineManager {
  static let containerDirPath = "/usr/local/share/agentc-statusline"
  static let containerCommand = "bun /usr/local/share/agentc-statusline/statusline.mjs"

  static func resolveScriptDirectory() -> URL? {
    let fm = FileManager.default
    var candidates: [URL] = []

    #if os(macOS)
      if let resURL = Bundle.main.resourceURL {
        candidates.append(resURL.appendingPathComponent("Plugins/statusline"))
      }
    #endif

    if let resolvedExe = ExecutableLocation.url {
      candidates.append(
        resolvedExe
          .deletingLastPathComponent()
          .deletingLastPathComponent()
          .appendingPathComponent("Resources/Plugins/statusline")
      )
      var dir = resolvedExe.deletingLastPathComponent()
      for _ in 0..<6 {
        candidates.append(dir.appendingPathComponent("Sources/agentc/Resources/Plugins/statusline"))
        let parent = dir.deletingLastPathComponent()
        if parent.path == dir.path { break }
        dir = parent
      }
    }

    let cwd = URL(fileURLWithPath: fm.currentDirectoryPath)
    candidates.append(cwd.appendingPathComponent("Sources/agentc/Resources/Plugins/statusline"))

    for candidate in candidates {
      if fm.fileExists(atPath: candidate.appendingPathComponent("statusline.mjs").path) {
        return candidate.standardizedFileURL
      }
    }
    return nil
  }

  /// Stages the statusline script and per-session config (including exit country region)
  /// into a read-only mount directory.
  static func stageSessionStatusLine(
    from sourceDir: URL,
    to destinationDir: URL,
    config: StatusLineConfig,
    regionCode: String?
  ) throws {
    let fm = FileManager.default
    if fm.fileExists(atPath: destinationDir.path) {
      try fm.removeItem(at: destinationDir)
    }
    try fm.copyItem(at: sourceDir, to: destinationDir)
    try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: destinationDir.path)

    let runtimePayload: [String: Any] = [
      "showModel": config.showModel,
      "showGit": config.showGit,
      "showContext": config.showContext,
      "showRateLimits": config.showRateLimits,
      "showCost": config.showCost,
      "showRegion": config.showRegion,
      "regionCode": (regionCode ?? "").uppercased(),
    ]
    var data = try JSONSerialization.data(
      withJSONObject: runtimePayload,
      options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    )
    data.append(0x0A)
    let cfgURL = destinationDir.appendingPathComponent("config.json")
    try data.write(to: cfgURL, options: .atomic)
    try? fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: cfgURL.path)
  }

  /// Idempotently syncs `statusLine` in `<profileHomeDir>/.claude/settings.json`.
  /// When disabled, only removes entries previously managed by agentc — never overwrites
  /// a user's own custom `statusLine`.
  static func syncSettings(
    profileHomeDir: URL,
    enabled: Bool,
    command: String = containerCommand
  ) throws {
    let fm = FileManager.default
    let claudeDir = profileHomeDir.appendingPathComponent(".claude", isDirectory: true)
    let settingsURL = claudeDir.appendingPathComponent("settings.json")
    let fileExists = fm.fileExists(atPath: settingsURL.path)

    if !enabled && !fileExists {
      return
    }

    var root: [String: Any]
    if fileExists {
      let data = try Data(contentsOf: settingsURL)
      if data.isEmpty {
        root = [:]
      } else {
        guard let parsed = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
          return
        }
        root = parsed
      }
    } else {
      root = [:]
    }

    let currentStatusLine = root["statusLine"] as? [String: Any]
    let currentCmd = currentStatusLine?["command"] as? String ?? ""
    let isManagedByAgentc =
      currentCmd.contains(containerDirPath)
      || (currentCmd.contains(".agentc/") && currentCmd.contains("statusline.mjs"))

    var changed = false
    if enabled {
      let alreadyDesired =
        (currentStatusLine?["type"] as? String) == "command"
        && currentCmd == command
      if !alreadyDesired {
        // Backup user's previous custom statusLine command so disabling can restore it.
        if !currentCmd.isEmpty && !isManagedByAgentc && root["agentcPreviousStatusLine"] == nil {
          root["agentcPreviousStatusLine"] = currentStatusLine
        }
        root["statusLine"] = [
          "type": "command",
          "command": command,
        ]
        changed = true
      }
    } else if isManagedByAgentc {
      if let previous = root.removeValue(forKey: "agentcPreviousStatusLine") {
        root["statusLine"] = previous
      } else {
        root.removeValue(forKey: "statusLine")
      }
      changed = true
    }

    guard changed else { return }

    try fm.createDirectory(at: claudeDir, withIntermediateDirectories: true)
    var serialized = try JSONSerialization.data(
      withJSONObject: root,
      options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    )
    serialized.append(0x0A)
    try serialized.write(to: settingsURL, options: .atomic)
    try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: settingsURL.path)
  }
}

// MARK: - macOS Host Notification Helper

enum ClaudeHostNotifier {
  static let distributedNotificationName = Notification.Name("sb.lao.agentc.hostNotification")

  #if os(macOS) && canImport(UserNotifications)
    @MainActor
    private final class NotificationCenterHost: NSObject, UNUserNotificationCenterDelegate {
      static let shared = NotificationCenterHost()
      private(set) var isStarted = false
      private var observer: NSObjectProtocol?

      func start() {
        guard !isStarted else { return }
        guard Bundle.main.bundleURL.pathExtension == "app" else { return }
        isStarted = true

        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.requestAuthorization(options: [.alert, .sound]) { _, _ in }

        observer = DistributedNotificationCenter.default().addObserver(
          forName: ClaudeHostNotifier.distributedNotificationName,
          object: nil,
          queue: .main
        ) { [weak self] note in
          let info = note.userInfo ?? [:]
          let title = (info["title"] as? String) ?? "Claude"
          let subtitle = (info["subtitle"] as? String) ?? ""
          let body = (info["body"] as? String) ?? ""
          let playSound = (info["playSound"] as? Bool) ?? true
          Task { @MainActor in
            self?.deliverLocally(title: title, subtitle: subtitle, body: body, playSound: playSound)
          }
        }
      }

      func deliverLocally(title: String, subtitle: String, body: String, playSound: Bool) {
        guard Bundle.main.bundleURL.pathExtension == "app" else {
          ClaudeHostNotifier.sendViaAppleScript(
            title: title,
            subtitle: subtitle,
            body: body,
            playSound: playSound
          )
          return
        }
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
          guard granted else { return }
          let content = UNMutableNotificationContent()
          content.title = title
          if !subtitle.isEmpty {
            content.subtitle = subtitle
          }
          content.body = body
          if playSound {
            content.sound = .default
          }
          let request = UNNotificationRequest(
            identifier: "agentc-ext-\(UUID().uuidString)",
            content: content,
            trigger: nil
          )
          center.add(request)
        }
      }

      nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
      ) {
        completionHandler([.banner, .list, .sound])
      }
    }

    @MainActor
    static func startGUIHost() {
      NotificationCenterHost.shared.start()
    }
  #endif

  /// Sends a native macOS notification displaying agentc.app's real AppIcon logo.
  /// - In the GUI app process: posts directly via `UNUserNotificationCenter`.
  /// - In a CLI `agentc run` process: relays to the running `agentc.app` GUI host via
  ///   `DistributedNotificationCenter` so macOS renders agentc's own icon and identity.
  /// - Falls back to `osascript` only when no bundled GUI host is available.
  static func send(
    title: String,
    subtitle: String = "",
    body: String,
    playSound: Bool
  ) {
    #if os(macOS)
      #if canImport(UserNotifications)
        if Bundle.main.bundleURL.pathExtension == "app" && isRunningAsGUIHost() {
          Task { @MainActor in
            NotificationCenterHost.shared.deliverLocally(
              title: title,
              subtitle: subtitle,
              body: body,
              playSound: playSound
            )
          }
          return
        }

        if isSeparateGUIHostAlive() {
          DistributedNotificationCenter.default().postNotificationName(
            distributedNotificationName,
            object: nil,
            userInfo: [
              "title": title,
              "subtitle": subtitle,
              "body": body,
              "playSound": playSound,
            ],
            deliverImmediately: true
          )
          return
        }
      #endif

      sendViaAppleScript(title: title, subtitle: subtitle, body: body, playSound: playSound)
    #endif
  }

  #if os(macOS)
    private static func isRunningAsGUIHost() -> Bool {
      let pidURL = MigrationCheck.homeDir.appendingPathComponent(".agentc/ui.pid")
      guard let raw = try? String(contentsOf: pidURL, encoding: .utf8),
        let uiPid = Int32(raw.trimmingCharacters(in: .whitespacesAndNewlines))
      else {
        return false
      }
      return uiPid == getpid()
    }

    private static func isSeparateGUIHostAlive() -> Bool {
      let pidURL = MigrationCheck.homeDir.appendingPathComponent(".agentc/ui.pid")
      guard let raw = try? String(contentsOf: pidURL, encoding: .utf8),
        let uiPid = Int32(raw.trimmingCharacters(in: .whitespacesAndNewlines)),
        uiPid > 1,
        uiPid != getpid()
      else {
        return false
      }
      return kill(uiPid, 0) == 0
    }

    fileprivate static func sendViaAppleScript(
      title: String,
      subtitle: String,
      body: String,
      playSound: Bool
    ) {
      let safeTitle = escapeAppleScript(title)
      let safeSubtitle = escapeAppleScript(subtitle)
      let safeBody = escapeAppleScript(body)
      let subtitleClause = safeSubtitle.isEmpty ? "" : #" subtitle "\#(safeSubtitle)""#
      let soundClause = playSound ? #" sound name "Glass""# : ""
      let script =
        #"display notification "\#(safeBody)" with title "\#(safeTitle)"\#(subtitleClause)\#(soundClause)"#
      let proc = Process()
      proc.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
      proc.arguments = ["-e", script]
      proc.standardOutput = FileHandle.nullDevice
      proc.standardError = FileHandle.nullDevice
      try? proc.run()
    }

    private static func escapeAppleScript(_ raw: String) -> String {
      raw
        .replacingOccurrences(of: "\\", with: "\\\\")
        .replacingOccurrences(of: "\"", with: "\\\"")
        .replacingOccurrences(of: "\n", with: " ")
        .replacingOccurrences(of: "\r", with: " ")
    }
  #endif
}
