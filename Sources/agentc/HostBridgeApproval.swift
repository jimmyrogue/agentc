import AgentIsolation
import Foundation

#if canImport(Darwin)
  import Darwin
#elseif canImport(Glibc)
  import Glibc
#endif

/// Resolves a macOS host command name (e.g. "docker", "pnpm") or absolute path
/// to a verified executable regular file (rejecting directories).
enum HostCommandResolver {
  /// Core tools that commonly exist inside the Linux container and must not be
  /// shadowed at `/usr/local/bin/<cmd>` when persisted via "Always Allow".
  /// Standard Linux/POSIX tools, shells, and runtimes that must never be shadowed at
  /// `/usr/local/bin/<name>` inside the container (since `/usr/local/bin` precedes `/bin`
  /// in `PATH` and shadowing breaks container scripts like `cat`, `ls`, `pwd`, etc.).
  private static let containerReservedNames: Set<String> = [
    // Shells, runtimes, and common CLI tools present inside the container
    "sh", "bash", "zsh", "dash", "env", "git", "node", "npm", "npx", "pnpm", "yarn",
    "python", "python3", "pip", "pip3", "curl", "wget", "tar", "gzip", "gunzip",
    "zip", "unzip", "bzip2", "xz", "jq",
    // POSIX / coreutils file and text utilities
    "cat", "ls", "pwd", "cp", "mv", "rm", "mkdir", "rmdir", "touch", "ln",
    "chmod", "chown", "chgrp", "stat", "readlink", "realpath", "dirname", "basename",
    "mktemp", "find", "xargs", "grep", "egrep", "fgrep", "sed", "awk",
    "head", "tail", "cut", "tr", "sort", "uniq", "wc", "tee", "diff", "patch",
    "comm", "paste", "join", "split", "printf", "echo", "test", "true", "false",
    "yes", "seq", "expr", "date", "sleep", "timeout", "base64",
    "md5sum", "sha256sum", "shasum", "od", "hexdump", "xxd", "strings", "file",
    // Process and system inspection utilities
    "ps", "pgrep", "pkill", "kill", "killall", "top", "df", "du", "free",
    "uname", "id", "whoami", "hostname", "uptime", "which", "whereis", "nohup", "nice", "lsof",
  ]

  static func isExecutableRegularFile(_ path: String) -> Bool {
    guard path.hasPrefix("/"), !path.contains("\0") else { return false }
    var st = stat()
    guard stat(path, &st) == 0 else { return false }
    guard (st.st_mode & S_IFMT) == S_IFREG else { return false }
    return access(path, X_OK) == 0
  }

  static func isDirectory(_ path: String) -> Bool {
    var st = stat()
    guard stat(path, &st) == 0 else { return false }
    return (st.st_mode & S_IFMT) == S_IFDIR
  }

  static func isReservedInContainer(_ command: String) -> Bool {
    containerReservedNames.contains(command)
  }

  static func containerSafePath(for command: String) -> String {
    if containerReservedNames.contains(command) {
      return "/usr/local/bin/host-\(command)"
    }
    return "/usr/local/bin/\(command)"
  }

  static func defaultSearchDirectories(
    environment: [String: String] = ProcessInfo.processInfo.environment,
    home: String = FileManager.default.homeDirectoryForCurrentUser.path
  ) -> [String] {
    var searchDirs: [String] = []
    if let envPath = environment["PATH"] {
      searchDirs.append(contentsOf: envPath.split(separator: ":").map(String.init))
    }
    searchDirs.append(contentsOf: [
      "/opt/homebrew/bin",
      "/opt/homebrew/sbin",
      "/usr/local/bin",
      "/usr/bin",
      "/bin",
      "/Applications/OrbStack.app/Contents/MacOS/xbin",
      "/Applications/Docker.app/Contents/Resources/bin",
      "\(home)/.local/bin",
      "\(home)/.volta/bin",
      "\(home)/.asdf/shims",
      "\(home)/.cargo/bin",
    ])
    // Android SDK toolchains (adb, fastboot, emulator, sdkmanager)
    var androidRoots: [String] = []
    for key in ["ANDROID_HOME", "ANDROID_SDK_ROOT"] {
      if let raw = environment[key]?.trimmingCharacters(in: .whitespacesAndNewlines),
        !raw.isEmpty
      {
        androidRoots.append(raw)
      }
    }
    androidRoots.append("\(home)/Library/Android/sdk")
    for root in androidRoots {
      let cleanRoot = root.hasSuffix("/") ? String(root.dropLast()) : root
      searchDirs.append(contentsOf: [
        "\(cleanRoot)/platform-tools",
        "\(cleanRoot)/emulator",
        "\(cleanRoot)/cmdline-tools/latest/bin",
      ])
    }
    // HarmonyOS / OpenHarmony DevEco Studio toolchains (hdc, hvigorw, ohpm)
    for key in ["DEVECO_SDK_HOME", "OHOS_SDK_HOME"] {
      if let raw = environment[key]?.trimmingCharacters(in: .whitespacesAndNewlines),
        !raw.isEmpty
      {
        let cleanRoot = raw.hasSuffix("/") ? String(raw.dropLast()) : raw
        searchDirs.append("\(cleanRoot)/default/openharmony/toolchains")
        searchDirs.append("\(cleanRoot)/openharmony/toolchains")
        searchDirs.append("\(cleanRoot)/toolchains")
      }
    }
    searchDirs.append(contentsOf: [
      "/Applications/DevEco-Studio.app/Contents/sdk/default/openharmony/toolchains",
      "/Applications/DevEco-Studio.app/Contents/tools/hvigor/bin",
      "/Applications/DevEco-Studio.app/Contents/tools/ohpm/bin",
      "/Applications/DevEco-Studio.app/Contents/tools/node/bin",
    ])
    // Check nvm Node versions (latest first) so `node`/`pnpm`/`npm` resolve even
    // when launched from a GUI app whose PATH does not include nvm.
    let nvmVersionsDir = "\(home)/.nvm/versions/node"
    if let versions = try? FileManager.default.contentsOfDirectory(atPath: nvmVersionsDir) {
      for ver in versions.sorted().reversed() {
        searchDirs.append("\(nvmVersionsDir)/\(ver)/bin")
      }
    }
    return searchDirs
  }

  static func resolve(
    _ nameOrPath: String,
    environment: [String: String] = ProcessInfo.processInfo.environment,
    home: String = FileManager.default.homeDirectoryForCurrentUser.path
  ) -> String? {
    let trimmed = nameOrPath.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty, !trimmed.contains("\0") else { return nil }
    if trimmed.hasPrefix("/") {
      return isExecutableRegularFile(trimmed) ? trimmed : nil
    }
    guard !trimmed.contains("/") else { return nil }

    let searchDirs = defaultSearchDirectories(environment: environment, home: home)
    var seen: Set<String> = []
    for dir in searchDirs where !dir.isEmpty && seen.insert(dir).inserted {
      let candidate = dir.hasSuffix("/") ? "\(dir)\(trimmed)" : "\(dir)/\(trimmed)"
      if isExecutableRegularFile(candidate) {
        return candidate
      }
    }
    return nil
  }
}

enum HostBridgeApprovalDecision: String, Codable, Sendable {
  case once
  case session
  case always
  case deny
}

struct HostBridgeApprovalRequest: Codable, Sendable, Identifiable, Equatable {
  let id: String
  let workspacePath: String
  let workspaceName: String
  let command: String
  let hostPath: String
  let arguments: [String]
  let reason: String?
  let createdAt: TimeInterval
  let pid: Int32
}

struct HostBridgeApprovalResponse: Codable, Sendable {
  let id: String
  let decision: HostBridgeApprovalDecision
  let decidedAt: TimeInterval
}

struct HostBridgeApprovalHistoryEntry: Codable, Sendable, Identifiable, Equatable {
  let id: String
  let workspacePath: String
  let workspaceName: String
  let command: String
  let hostPath: String
  let arguments: [String]
  let reason: String?
  let decision: HostBridgeApprovalDecision
  let decidedAt: TimeInterval
}

/// File-backed IPC in `~/.agentc/bridge-approvals` allowing a CLI `HostBridgeBroker`
/// process to request interactive user approval from `agentc.app` (with an
/// `osascript` fallback when the GUI app is not running).
enum HostBridgeApprovalStore {
  static var directoryURL: URL {
    FileManager.default.homeDirectoryForCurrentUser
      .appendingPathComponent(".agentc", isDirectory: true)
      .appendingPathComponent("bridge-approvals", isDirectory: true)
  }

  private static var heartbeatURL: URL {
    directoryURL.appendingPathComponent(".ui-heartbeat")
  }

  private static var historyURL: URL {
    directoryURL.appendingPathComponent("history.json")
  }

  private static func ensureDirectory() throws {
    let dir = directoryURL
    if !FileManager.default.fileExists(atPath: dir.path) {
      try FileManager.default.createDirectory(
        at: dir, withIntermediateDirectories: true,
        attributes: [.posixPermissions: 0o700])
    }
  }

  static func touchUIHeartbeat() {
    let path = heartbeatURL.path
    #if canImport(Darwin)
      if utimensat(AT_FDCWD, path, nil, 0) == 0 {
        return
      }
    #endif
    do {
      try ensureDirectory()
      let data = Data("1\n".utf8)
      try data.write(to: heartbeatURL, options: .atomic)
    } catch {}
  }

  static func isUIActive(maxAgeSeconds: TimeInterval = 5.0) -> Bool {
    guard
      let attrs = try? FileManager.default.attributesOfItem(atPath: heartbeatURL.path),
      let modDate = attrs[.modificationDate] as? Date
    else { return false }
    return Date().timeIntervalSince(modDate) <= maxAgeSeconds
  }

  static func listPendingRequests() -> [HostBridgeApprovalRequest] {
    let dir = directoryURL
    guard let files = try? FileManager.default.contentsOfDirectory(atPath: dir.path) else {
      return []
    }
    let now = Date().timeIntervalSince1970
    let decoder = JSONDecoder()
    var results: [HostBridgeApprovalRequest] = []
    for name in files where name.hasSuffix(".request.json") {
      let reqURL = dir.appendingPathComponent(name)
      guard let data = try? Data(contentsOf: reqURL),
        let req = try? decoder.decode(HostBridgeApprovalRequest.self, from: data)
      else { continue }
      // Ignore stale requests older than 3 minutes or from dead processes.
      if now - req.createdAt > 180 || (req.pid > 1 && kill(req.pid, 0) != 0 && errno == ESRCH) {
        try? FileManager.default.removeItem(at: reqURL)
        continue
      }
      let respURL = dir.appendingPathComponent("\(req.id).response.json")
      if FileManager.default.fileExists(atPath: respURL.path) {
        continue
      }
      results.append(req)
    }
    return results.sorted { $0.createdAt < $1.createdAt }
  }

  static func recordHistory(
    request: HostBridgeApprovalRequest, decision: HostBridgeApprovalDecision
  ) {
    do {
      try ensureDirectory()
      var entries = loadHistory(workspacePath: nil)
      entries.removeAll { $0.id == request.id }
      entries.insert(
        HostBridgeApprovalHistoryEntry(
          id: request.id,
          workspacePath: request.workspacePath,
          workspaceName: request.workspaceName,
          command: request.command,
          hostPath: request.hostPath,
          arguments: request.arguments,
          reason: request.reason,
          decision: decision,
          decidedAt: Date().timeIntervalSince1970
        ),
        at: 0
      )
      if entries.count > 100 {
        entries = Array(entries.prefix(100))
      }
      let data = try JSONEncoder().encode(entries)
      try data.write(to: historyURL, options: .atomic)
    } catch {}
  }

  static func loadHistory(workspacePath: String? = nil) -> [HostBridgeApprovalHistoryEntry] {
    guard let data = try? Data(contentsOf: historyURL),
      let entries = try? JSONDecoder().decode([HostBridgeApprovalHistoryEntry].self, from: data)
    else { return [] }
    guard let ws = workspacePath, !ws.isEmpty else { return entries }
    let norm = URL(fileURLWithPath: ws).standardizedFileURL.path
    return entries.filter {
      URL(fileURLWithPath: $0.workspacePath).standardizedFileURL.path == norm
    }
  }

  static func clearHistory(workspacePath: String? = nil) {
    if let ws = workspacePath, !ws.isEmpty {
      let norm = URL(fileURLWithPath: ws).standardizedFileURL.path
      let remaining = loadHistory(workspacePath: nil).filter {
        URL(fileURLWithPath: $0.workspacePath).standardizedFileURL.path != norm
      }
      if let data = try? JSONEncoder().encode(remaining) {
        try? data.write(to: historyURL, options: .atomic)
      }
    } else {
      try? FileManager.default.removeItem(at: historyURL)
    }
  }

  static func submitResponse(
    request: HostBridgeApprovalRequest, decision: HostBridgeApprovalDecision
  ) throws {
    recordHistory(request: request, decision: decision)
    try submitResponse(id: request.id, decision: decision)
  }

  static func submitResponse(id: String, decision: HostBridgeApprovalDecision) throws {
    try ensureDirectory()
    let resp = HostBridgeApprovalResponse(
      id: id, decision: decision, decidedAt: Date().timeIntervalSince1970)
    let data = try JSONEncoder().encode(resp)
    let respURL = directoryURL.appendingPathComponent("\(id).response.json")
    try data.write(to: respURL, options: .atomic)
  }

  static func loadApprovalPolicy(workspacePath: String) -> HostBridgeApprovalDecision? {
    let fileURL = URL(fileURLWithPath: workspacePath)
      .appendingPathComponent(".agentc", isDirectory: true)
      .appendingPathComponent("settings.json")
    guard let data = try? Data(contentsOf: fileURL),
      let settings = try? JSONDecoder().decode(ProjectSettings.self, from: data),
      let raw = settings.agent?.hostCommandApprovalPolicy
    else { return nil }
    return HostBridgeApprovalDecision(rawValue: raw)
  }

  static func saveApprovalPolicy(workspacePath: String, policy: String?) throws {
    let dirURL = URL(fileURLWithPath: workspacePath)
      .appendingPathComponent(".agentc", isDirectory: true)
    let fileURL = dirURL.appendingPathComponent("settings.json")
    var settings: ProjectSettings
    if let data = try? Data(contentsOf: fileURL),
      let existing = try? JSONDecoder().decode(ProjectSettings.self, from: data)
    {
      settings = existing
    } else {
      settings = ProjectSettings()
    }
    var agent = settings.agent ?? ProjectSettings.AgentSettings()
    agent.hostCommandApprovalPolicy = (policy == nil || policy == "ask") ? nil : policy
    settings.agent = agent

    try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    let encoded = try encoder.encode(settings)
    try encoded.write(to: fileURL, options: .atomic)
  }

  #if os(macOS)
    static func sendSystemNotification(for request: HostBridgeApprovalRequest) {
      let argsPreview =
        request.arguments.isEmpty ? "" : " " + request.arguments.prefix(5).joined(separator: " ")
      let body = "\(request.command)\(argsPreview)（\(request.workspaceName)）"
        .replacingOccurrences(of: "\\", with: "\\\\")
        .replacingOccurrences(of: "\"", with: "\\\"")
      let script =
        "display notification \"\(body)\" with title \"agentc 本机命令申请\" sound name \"Glass\""
      let proc = Process()
      proc.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
      proc.arguments = ["-e", script]
      proc.standardOutput = FileHandle.nullDevice
      proc.standardError = FileHandle.nullDevice
      try? proc.run()
    }
  #endif

  /// Blocks the calling broker worker until the user approves/denies or timeout elapses.
  static func requestApproval(
    _ request: HostBridgeApprovalRequest,
    timeoutSeconds: TimeInterval = 120,
    isCancelled: () -> Bool
  ) -> HostBridgeApprovalDecision {
    do {
      try ensureDirectory()
    } catch {
      return .deny
    }

    let reqURL = directoryURL.appendingPathComponent("\(request.id).request.json")
    let respURL = directoryURL.appendingPathComponent("\(request.id).response.json")
    defer {
      try? FileManager.default.removeItem(at: reqURL)
      try? FileManager.default.removeItem(at: respURL)
    }

    #if os(macOS)
      sendSystemNotification(for: request)
    #endif

    if isUIActive() {
      guard let data = try? JSONEncoder().encode(request) else { return .deny }
      do {
        try data.write(to: reqURL, options: .atomic)
      } catch {
        return .deny
      }
      let deadline = Date().addingTimeInterval(timeoutSeconds)
      let decoder = JSONDecoder()
      while Date() < deadline && !isCancelled() {
        if let respData = try? Data(contentsOf: respURL),
          let resp = try? decoder.decode(HostBridgeApprovalResponse.self, from: respData)
        {
          return resp.decision
        }
        usleep(150_000)
      }
      return .deny
    }

    #if os(macOS)
      let decision = promptWithAppleScript(request)
      recordHistory(request: request, decision: decision)
      return decision
    #else
      return .deny
    #endif
  }

  #if os(macOS)
    private static func promptWithAppleScript(
      _ request: HostBridgeApprovalRequest
    ) -> HostBridgeApprovalDecision {
      let argsPreview =
        request.arguments.isEmpty ? "" : " " + request.arguments.prefix(6).joined(separator: " ")
      let reasonLine = request.reason.map { "\n原因：\($0)" } ?? ""
      let message =
        "沙箱「\(request.workspaceName)」中的 Agent 请求在 Mac 本机执行命令：\n\n"
        + "\(request.command)\(argsPreview)\n"
        + "本机路径：\(request.hostPath)\(reasonLine)"
      let escaped =
        message
        .replacingOccurrences(of: "\\", with: "\\\\")
        .replacingOccurrences(of: "\"", with: "\\\"")
      let script =
        "button returned of (display dialog \"\(escaped)\" "
        + "with title \"agentc 本机工具授权\" "
        + "buttons {\"拒绝\", \"本会话允许\", \"永久允许\"} "
        + "default button \"本会话允许\" cancel button \"拒绝\" giving up after 115)"

      let proc = Process()
      proc.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
      proc.arguments = ["-e", script]
      let out = Pipe()
      proc.standardOutput = out
      proc.standardError = FileHandle.nullDevice
      do {
        try proc.run()
        proc.waitUntilExit()
      } catch {
        return .deny
      }
      guard proc.terminationStatus == 0 else { return .deny }
      let text =
        String(
          decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self
        ).trimmingCharacters(in: .whitespacesAndNewlines)
      switch text {
      case "本会话允许": return .session
      case "永久允许": return .always
      default: return .deny
      }
    }
  #endif

  /// Persists an "Always Allow" host command into `<workspace>/.agentc/settings.json`.
  static func persistAlwaysMapping(
    workspacePath: String, command: String, hostPath: String
  ) throws {
    let dirURL = URL(fileURLWithPath: workspacePath)
      .appendingPathComponent(".agentc", isDirectory: true)
    let fileURL = dirURL.appendingPathComponent("settings.json")
    var settings: ProjectSettings
    if let data = try? Data(contentsOf: fileURL),
      let existing = try? JSONDecoder().decode(ProjectSettings.self, from: data)
    {
      settings = existing
    } else {
      settings = ProjectSettings()
    }
    var agent = settings.agent ?? ProjectSettings.AgentSettings()
    var list = agent.hostBinaries ?? []
    let containerPath = HostCommandResolver.containerSafePath(for: command)
    let mapping = HostBinaryMapping(
      containerPath: containerPath,
      hostCommand: hostPath,
      forwardArguments: true
    )
    list.removeAll { $0.containerPath == containerPath }
    list.append(mapping)
    agent.hostBinaries = list
    settings.agent = agent

    try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    let encoded = try encoder.encode(settings)
    try encoded.write(to: fileURL, options: .atomic)
  }

  /// Persists an "Always Allow" CLI executable into `<workspace>/.agentc/settings.json`
  /// under `agent.hostMCP.allowedCommands` so future sessions pre-approve it via `devtools` MCP.
  static func persistAllowedMCPCommand(workspacePath: String, executable: String) throws {
    let valid = try HostMCPCommandPolicy.validateExecutableName(executable)
    let dirURL = URL(fileURLWithPath: workspacePath)
      .appendingPathComponent(".agentc", isDirectory: true)
    let fileURL = dirURL.appendingPathComponent("settings.json")
    var settings: ProjectSettings
    if let data = try? Data(contentsOf: fileURL),
      let existing = try? JSONDecoder().decode(ProjectSettings.self, from: data)
    {
      settings = existing
    } else {
      settings = ProjectSettings()
    }
    var agent = settings.agent ?? ProjectSettings.AgentSettings()
    var mcp = agent.hostMCP ?? HostMCPSettings()
    var allowed = mcp.effectiveAllowedCommands
    guard !allowed.contains(valid) else { return }
    allowed.append(valid)
    mcp.allowedCommands = allowed
    agent.hostMCP = mcp
    settings.agent = agent

    try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    let encoded = try encoder.encode(settings)
    try encoded.write(to: fileURL, options: .atomic)
  }
}
