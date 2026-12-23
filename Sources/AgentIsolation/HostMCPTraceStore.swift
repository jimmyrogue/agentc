import Foundation
import Synchronization

#if canImport(Darwin)
  import Darwin
#elseif canImport(Glibc)
  import Glibc
#elseif canImport(Musl)
  import Musl
#endif

public enum HostMCPPack: String, Codable, Sendable, CaseIterable, Hashable {
  case git
  case xcode
  case device
  case browser

  public var displayName: String {
    switch self {
    case .git: return "Git"
    case .xcode: return "Xcode"
    case .device: return "Device"
    case .browser: return "Browser"
    }
  }
}

public struct HostMCPExternalServer: Codable, Sendable, Equatable, Identifiable {
  public enum Transport: String, Codable, Sendable, CaseIterable, Hashable {
    case stdio
    case http
  }

  public var name: String
  public var transport: Transport
  public var command: String?
  public var arguments: [String]?
  public var environment: [String: String]?
  public var url: String?
  public var headers: [String: String]?
  public var enabled: Bool?
  public var allowedTools: [String]?
  public var deniedTools: [String]?
  public var requireApprovalForAll: Bool?

  public var id: String { name }
  public var effectiveEnabled: Bool { enabled ?? true }

  public init(
    name: String,
    transport: Transport,
    command: String? = nil,
    arguments: [String]? = nil,
    environment: [String: String]? = nil,
    url: String? = nil,
    headers: [String: String]? = nil,
    enabled: Bool? = nil,
    allowedTools: [String]? = nil,
    deniedTools: [String]? = nil,
    requireApprovalForAll: Bool? = nil
  ) {
    self.name = name
    self.transport = transport
    self.command = command
    self.arguments = arguments
    self.environment = environment
    self.url = url
    self.headers = headers
    self.enabled = enabled
    self.allowedTools = allowedTools
    self.deniedTools = deniedTools
    self.requireApprovalForAll = requireApprovalForAll
  }
}

public struct HostMCPCustomToolParameter: Codable, Sendable, Equatable {
  public enum Kind: String, Codable, Sendable, CaseIterable, Hashable {
    case string
    case integer
    case boolean
    case stringArray = "string_array"
  }

  public var name: String
  public var type: Kind
  public var description: String?
  public var required: Bool?
  public var allowedValues: [String]?
  /// Optional CLI flag prefix (e.g. "--split"). When nil, value is appended positionally.
  public var flag: String?
  /// Boundary validation mode: "token" (default), "url", "workspace_path", "url_or_workspace_path", or "text".
  public var validation: String?

  public init(
    name: String,
    type: Kind = .string,
    description: String? = nil,
    required: Bool? = nil,
    allowedValues: [String]? = nil,
    flag: String? = nil,
    validation: String? = nil
  ) {
    self.name = name
    self.type = type
    self.description = description
    self.required = required
    self.allowedValues = allowedValues
    self.flag = flag
    self.validation = validation
  }
}

public struct HostMCPCustomTool: Codable, Sendable, Equatable, Identifiable {
  public var name: String
  public var group: String?
  public var description: String
  public var command: String
  public var fixedArguments: [String]?
  public var parameters: [HostMCPCustomToolParameter]?
  public var readOnly: Bool?
  public var destructive: Bool?
  public var timeoutSeconds: Int?
  public var enabled: Bool?

  public var id: String { name }
  public var effectiveEnabled: Bool { enabled ?? true }
  public var effectiveGroup: String {
    let trimmed = group?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    return trimmed.isEmpty ? "custom" : trimmed
  }

  public init(
    name: String,
    group: String? = nil,
    description: String,
    command: String,
    fixedArguments: [String]? = nil,
    parameters: [HostMCPCustomToolParameter]? = nil,
    readOnly: Bool? = nil,
    destructive: Bool? = nil,
    timeoutSeconds: Int? = nil,
    enabled: Bool? = nil
  ) {
    self.name = name
    self.group = group
    self.description = description
    self.command = command
    self.fixedArguments = fixedArguments
    self.parameters = parameters
    self.readOnly = readOnly
    self.destructive = destructive
    self.timeoutSeconds = timeoutSeconds
    self.enabled = enabled
  }
}

public enum HostMCPCommandPolicyError: Error, LocalizedError, Sendable, Equatable {
  case invalidName(String)
  case forbiddenExecutable(String)

  public var errorDescription: String? {
    switch self {
    case .invalidName(let msg): return msg
    case .forbiddenExecutable(let name):
      return "Executable '\(name)' is blocked by security policy (shells and general interpreters are not permitted)."
    }
  }
}

/// Pure policy definitions for the built-in shell-free `run_command` MCP tool.
public enum HostMCPCommandPolicy {
  public static let defaultAllowedCommands: [String] = [
    "xcrun",
    "xcodebuild",
    "adb",
    "hdc",
    "terminal-browser",
    "git",
    "gh",
    "plutil",
    "sips",
  ]

  /// Shells, general-purpose script interpreters, network transfer tools, and
  /// privilege/system mutation commands that can never be allowlisted for `run_command`.
  public static let forbiddenExecutables: Set<String> = [
    "sh", "bash", "zsh", "dash", "fish", "csh", "tcsh", "ksh",
    "env", "sudo", "su", "doas", "osascript", "expect", "xargs", "nohup",
    "python", "python3", "python2", "node", "nodejs", "deno", "bun",
    "ruby", "perl", "php", "lua", "awk", "gawk", "mawk", "sed",
    "launchctl", "ssh", "scp", "sftp", "rsync", "curl", "wget", "nc", "ncat", "socat",
    "open", "kill", "killall", "pkill", "rm", "rmdir", "dd", "diskutil",
    "dscl", "security", "defaults", "chmod", "chown", "chgrp", "crontab", "at",
  ]

  public static let suggestedExtraCommands: [String] = [
    "flutter", "pod", "xcodegen", "tuist", "idevicesyslog", "idevicescreenshot",
    "fastlane", "carthage", "mint", "swiftformat", "swiftlint",
  ]

  /// Normalizes and validates a bare executable name for `allowedCommands` or invocation.
  public static func validateExecutableName(_ raw: String) throws -> String {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else {
      throw HostMCPCommandPolicyError.invalidName("Executable name must not be empty.")
    }
    guard !trimmed.hasPrefix("-"), !trimmed.contains("/"), !trimmed.contains("\\"),
      !trimmed.contains("\0"), trimmed != ".", trimmed != ".."
    else {
      throw HostMCPCommandPolicyError.invalidName(
        "Executable must be a bare command name without paths or leading '-'."
      )
    }
    let validChars = trimmed.unicodeScalars.allSatisfy { scalar in
      (scalar.value >= 0x30 && scalar.value <= 0x39)
        || (scalar.value >= 0x41 && scalar.value <= 0x5A)
        || (scalar.value >= 0x61 && scalar.value <= 0x7A)
        || scalar == "-" || scalar == "_" || scalar == "."
    }
    guard validChars else {
      throw HostMCPCommandPolicyError.invalidName(
        "Executable name '\(trimmed)' contains unsupported characters."
      )
    }
    if forbiddenExecutables.contains(trimmed.lowercased()) {
      throw HostMCPCommandPolicyError.forbiddenExecutable(trimmed)
    }
    return trimmed
  }

  /// Computes a subcommand-scoped approval key (e.g. `xcrun devicectl`, `adb pull`, `git status`)
  /// so approving one subcommand does not unlock every subcommand of the same binary.
  public static func approvalScope(executable: String, arguments: [String]) -> String {
    guard let first = arguments.first, isPlainSubcommand(first) else {
      return executable
    }
    return "\(executable) \(first)"
  }

  private static func isPlainSubcommand(_ token: String) -> Bool {
    guard !token.isEmpty, token.count <= 32,
      let firstScalar = token.unicodeScalars.first,
      firstScalar.value >= 0x61 && firstScalar.value <= 0x7A
    else {
      return false
    }
    return token.unicodeScalars.allSatisfy { scalar in
      (scalar.value >= 0x61 && scalar.value <= 0x7A)
        || (scalar.value >= 0x30 && scalar.value <= 0x39)
        || scalar == "-" || scalar == "_"
    }
  }
}

public struct HostMCPSettings: Codable, Sendable, Equatable {
  /// Nil defaults to true (out-of-the-box enabled).
  public var enabled: Bool?
  /// Nil defaults to all 4 capability packs enabled.
  public var packs: [HostMCPPack]?
  /// Nil defaults to true (read-only host MCP calls run without interactive prompt).
  public var autoApproveReadOnly: Bool?
  /// Policy for mutating/write tools: nil/"ask", "once", "session", "always", or "deny".
  public var writeApprovalPolicy: String?
  /// Enable the built-in shell-free, allowlisted `run_command` tool (nil defaults to true).
  public var allowRunCommand: Bool?
  /// Allowlisted bare executable names for `run_command` (nil defaults to `HostMCPCommandPolicy.defaultAllowedCommands`).
  public var allowedCommands: [String]?
  /// When true (default), non-shell executables outside `allowedCommands` may still be
  /// requested via `run_command` and always trigger an interactive approval prompt
  /// ("Always Allow" automatically appends them to `allowedCommands`).
  /// When false, only executables in `allowedCommands` are accepted.
  public var allowUnlistedCommands: Bool?
  /// External stdio/HTTP MCP servers aggregated into the built-in devtools gateway.
  public var externalServers: [HostMCPExternalServer]?
  /// Declarative host CLI tools exposed as typed MCP tools with boundary validation.
  public var customTools: [HostMCPCustomTool]?

  public init(
    enabled: Bool? = nil,
    packs: [HostMCPPack]? = nil,
    autoApproveReadOnly: Bool? = nil,
    writeApprovalPolicy: String? = nil,
    allowRunCommand: Bool? = nil,
    allowedCommands: [String]? = nil,
    allowUnlistedCommands: Bool? = nil,
    externalServers: [HostMCPExternalServer]? = nil,
    customTools: [HostMCPCustomTool]? = nil
  ) {
    self.enabled = enabled
    self.packs = packs
    self.autoApproveReadOnly = autoApproveReadOnly
    self.writeApprovalPolicy = writeApprovalPolicy
    self.allowRunCommand = allowRunCommand
    self.allowedCommands = allowedCommands
    self.allowUnlistedCommands = allowUnlistedCommands
    self.externalServers = externalServers
    self.customTools = customTools
  }

  public var effectiveEnabled: Bool { enabled ?? true }
  public var effectivePacks: [HostMCPPack] { packs ?? HostMCPPack.allCases }
  public var effectiveAutoApproveReadOnly: Bool { autoApproveReadOnly ?? true }
  public var effectiveAllowRunCommand: Bool { allowRunCommand ?? true }
  public var effectiveAllowUnlistedCommands: Bool { allowUnlistedCommands ?? true }
  public var effectiveAllowedCommands: [String] {
    let raw = allowedCommands ?? HostMCPCommandPolicy.defaultAllowedCommands
    var seen: Set<String> = []
    var result: [String] = []
    for item in raw {
      if let valid = try? HostMCPCommandPolicy.validateExecutableName(item),
        seen.insert(valid).inserted
      {
        result.append(valid)
      }
    }
    return result
  }
  public var effectiveExternalServers: [HostMCPExternalServer] {
    (externalServers ?? []).filter(\.effectiveEnabled)
  }
  public var effectiveCustomTools: [HostMCPCustomTool] {
    (customTools ?? []).filter(\.effectiveEnabled)
  }
}

/// Curated extension presets that users can enable with one click in settings
/// without hand-authoring JSON schemas.
public enum HostMCPExtensionPresetCatalog {
  public static let terminalBrowserGroup = "terminal-browser"

  public static func terminalBrowserTools() -> [HostMCPCustomTool] {
    [
      HostMCPCustomTool(
        name: "terminal_browser_ls",
        group: terminalBrowserGroup,
        description: "List running terminal-browser instances and open tabs as JSON.",
        command: "terminal-browser",
        fixedArguments: ["ls", "--json"],
        parameters: [
          HostMCPCustomToolParameter(
            name: "all",
            type: .boolean,
            description: "List browsers across all terminal tabs.",
            required: false,
            flag: "--all"
          )
        ],
        readOnly: true,
        destructive: false,
        timeoutSeconds: 15
      ),
      HostMCPCustomTool(
        name: "terminal_browser_open",
        group: terminalBrowserGroup,
        description: "Open an HTTP/HTTPS URL or workspace-local HTML file in a terminal-browser split pane.",
        command: "terminal-browser",
        fixedArguments: ["open"],
        parameters: [
          HostMCPCustomToolParameter(
            name: "target",
            type: .string,
            description: "HTTP/HTTPS URL or workspace-relative HTML file path to open.",
            required: true,
            validation: "url_or_workspace_path"
          ),
          HostMCPCustomToolParameter(
            name: "split",
            type: .string,
            description: "Split direction beside the current terminal pane.",
            required: false,
            allowedValues: ["right", "down", "left", "up"],
            flag: "--split"
          ),
        ],
        readOnly: false,
        destructive: false,
        timeoutSeconds: 20
      ),
      HostMCPCustomTool(
        name: "terminal_browser_action",
        group: terminalBrowserGroup,
        description: "Run an interactive action (snapshot, click, fill, eval, webmcp, done) on an open terminal-browser tab.",
        command: "terminal-browser",
        fixedArguments: ["action"],
        parameters: [
          HostMCPCustomToolParameter(
            name: "tab",
            type: .string,
            description: "Optional tab id from terminal_browser_ls.",
            required: false,
            flag: "--tab",
            validation: "token"
          ),
          HostMCPCustomToolParameter(
            name: "browser",
            type: .string,
            description: "Optional browser key from terminal_browser_ls.",
            required: false,
            flag: "--browser",
            validation: "token"
          ),
          HostMCPCustomToolParameter(
            name: "command",
            type: .string,
            description: "Action subcommand to execute.",
            required: true,
            allowedValues: [
              "snapshot", "click", "fill", "type", "press", "scroll", "hover",
              "select", "eval", "wait", "back", "forward", "reload", "screenshot",
              "console", "network", "webmcp", "done",
            ],
            flag: "--",
            validation: "token"
          ),
          HostMCPCustomToolParameter(
            name: "args",
            type: .stringArray,
            description: "Additional arguments for the action subcommand (for example ['@e14'] or ['document.title']).",
            required: false,
            validation: "text"
          ),
        ],
        readOnly: false,
        destructive: false,
        timeoutSeconds: 45
      ),
      HostMCPCustomTool(
        name: "terminal_browser_done",
        group: terminalBrowserGroup,
        description: "Clear the active agent-control indicator on the current terminal-browser tab.",
        command: "terminal-browser",
        fixedArguments: ["action", "done"],
        parameters: [],
        readOnly: true,
        destructive: false,
        timeoutSeconds: 15
      ),
    ]
  }

  public static func chromeDevToolsServer() -> HostMCPExternalServer {
    HostMCPExternalServer(
      name: "chrome_devtools",
      transport: .stdio,
      command: "npx",
      arguments: ["-y", "chrome-devtools-mcp@latest"],
      enabled: true
    )
  }

  public static func xcodeIDEServer() -> HostMCPExternalServer {
    HostMCPExternalServer(
      name: "xcode_ide",
      transport: .stdio,
      command: "/usr/bin/xcrun",
      arguments: ["mcpbridge"],
      enabled: true
    )
  }
}

public enum HostMCPCallStatus: String, Codable, Sendable, CaseIterable, Hashable {
  case running
  case ok
  case error
  case denied
  case cancelled
}

public enum HostMCPApprovalOutcome: String, Codable, Sendable, CaseIterable, Hashable {
  case autoReadOnly = "auto_readonly"
  case policyAllow = "policy_allow"
  case once
  case session
  case always
  case deny
}

public struct HostMCPTraceRecord: Codable, Sendable, Equatable, Identifiable {
  public static let maxArgumentsBytes = 8 * 1024
  public static let maxPreviewBytes = 4 * 1024

  public let id: String
  public let sessionId: String
  public let workspacePath: String
  public let workspaceName: String
  public let profile: String?
  public let agent: String?
  public let pack: String
  public let toolName: String
  public let readOnly: Bool
  public let argumentsJSON: String
  public let pathRewritesIn: [LiveFlowPathRewrite]
  public let pathRewritesOut: Int
  public let approval: HostMCPApprovalOutcome
  public let status: HostMCPCallStatus
  public let startedAt: Date
  public let finishedAt: Date?
  public let durationMs: Int?
  public let resultPreview: String?
  public let resultBytes: Int
  public let fullResultBlobPath: String?
  public let resultMimeType: String?
  public let errorMessage: String?

  public init(
    id: String = UUID().uuidString,
    sessionId: String,
    workspacePath: String,
    workspaceName: String,
    profile: String? = nil,
    agent: String? = nil,
    pack: String,
    toolName: String,
    readOnly: Bool,
    argumentsJSON: String,
    pathRewritesIn: [LiveFlowPathRewrite] = [],
    pathRewritesOut: Int = 0,
    approval: HostMCPApprovalOutcome,
    status: HostMCPCallStatus,
    startedAt: Date = Date(),
    finishedAt: Date? = nil,
    durationMs: Int? = nil,
    resultPreview: String? = nil,
    resultBytes: Int = 0,
    fullResultBlobPath: String? = nil,
    resultMimeType: String? = nil,
    errorMessage: String? = nil
  ) {
    self.id = id
    self.sessionId = sessionId
    self.workspacePath = workspacePath
    self.workspaceName = workspaceName
    self.profile = profile
    self.agent = agent
    self.pack = pack
    self.toolName = toolName
    self.readOnly = readOnly
    self.argumentsJSON = LiveFlowHostExecInfo.truncateUTF8(
      argumentsJSON, maxBytes: Self.maxArgumentsBytes)
    self.pathRewritesIn = Array(pathRewritesIn.prefix(LiveFlowHostExecInfo.maxPathRewrites))
    self.pathRewritesOut = pathRewritesOut
    self.approval = approval
    self.status = status
    self.startedAt = startedAt
    self.finishedAt = finishedAt
    self.durationMs = durationMs
    self.resultPreview = resultPreview.map {
      LiveFlowHostExecInfo.truncateUTF8($0, maxBytes: Self.maxPreviewBytes)
    }
    self.resultBytes = resultBytes
    self.fullResultBlobPath = fullResultBlobPath
    self.resultMimeType = resultMimeType
    self.errorMessage = errorMessage
  }
}

public struct HostMCPTraceQuery: Sendable, Equatable {
  public var workspacePath: String?
  public var sessionId: String?
  public var pack: String?
  public var status: HostMCPCallStatus?
  public var searchText: String?
  public var since: Date?
  public var limit: Int

  public init(
    workspacePath: String? = nil,
    sessionId: String? = nil,
    pack: String? = nil,
    status: HostMCPCallStatus? = nil,
    searchText: String? = nil,
    since: Date? = nil,
    limit: Int = 200
  ) {
    self.workspacePath = workspacePath
    self.sessionId = sessionId
    self.pack = pack
    self.status = status
    self.searchText = searchText
    self.since = since
    self.limit = limit
  }
}

/// Append-only per-session JSONL trace store with separate immutable output blobs.
/// Each VM session writes to its own `sessions/<sessionId>.jsonl` file so concurrent
/// containers never contend on a shared trace file; readers merge across sessions.
public final class HostMCPTraceStore: Sendable {
  public static let shared = HostMCPTraceStore(
    baseDirectory: TelemetryStore.defaultTelemetryDirectory()
      .appendingPathComponent("host-mcp", isDirectory: true)
  )

  private static let maxSessionFiles = 80
  private static let maxBlobFiles = 400
  private static let maxSessionFileBytes = 2 * 1024 * 1024

  public let baseDirectory: URL
  public var sessionsDirectory: URL {
    baseDirectory.appendingPathComponent("sessions", isDirectory: true)
  }
  public var blobsDirectory: URL {
    baseDirectory.appendingPathComponent("blobs", isDirectory: true)
  }

  private let lock = Mutex(())

  public init(baseDirectory: URL) {
    self.baseDirectory = baseDirectory
  }

  public func saveTextBlob(callId: String, text: String) -> String? {
    saveBlob(callId: callId, data: Data(text.utf8), fileExtension: "txt")
  }

  public func saveBinaryBlob(callId: String, data: Data, fileExtension: String) -> String? {
    saveBlob(callId: callId, data: data, fileExtension: fileExtension)
  }

  private func saveBlob(callId: String, data: Data, fileExtension: String) -> String? {
    let safeId = Self.sanitizeFilenameComponent(callId)
    let safeExt = Self.sanitizeFilenameComponent(fileExtension)
    guard !safeId.isEmpty, !safeExt.isEmpty else { return nil }
    return lock.withLock { _ in
      ensureDirectories()
      let fileURL = blobsDirectory.appendingPathComponent("\(safeId).\(safeExt)")
      do {
        try data.write(to: fileURL, options: .atomic)
        pruneOldFilesLocked(in: blobsDirectory, maxCount: Self.maxBlobFiles)
        return fileURL.path
      } catch {
        return nil
      }
    }
  }

  public func record(_ record: HostMCPTraceRecord) {
    let safeSession = Self.sanitizeFilenameComponent(record.sessionId)
    let fileName = safeSession.isEmpty ? "default.jsonl" : "\(safeSession).jsonl"
    lock.withLock { _ in
      ensureDirectories()
      let fileURL = sessionsDirectory.appendingPathComponent(fileName)
      let encoder = makeEncoder()
      guard var data = try? encoder.encode(record) else { return }
      data.append(0x0A)

      let fd = open(fileURL.path, O_WRONLY | O_CREAT | O_APPEND, 0o600)
      if fd >= 0 {
        defer { close(fd) }
        data.withUnsafeBytes { buf in
          guard let base = buf.baseAddress else { return }
          var written = 0
          while written < buf.count {
            let n = write(fd, base.advanced(by: written), buf.count - written)
            if n <= 0 { break }
            written += n
          }
        }
      }
      trimFileIfOversizedLocked(fileURL)
      pruneOldFilesLocked(in: sessionsDirectory, maxCount: Self.maxSessionFiles)
    }
  }

  public func loadTraces(_ query: HostMCPTraceQuery = .init()) -> [HostMCPTraceRecord] {
    lock.withLock { _ in
      let fm = FileManager.default
      guard
        let files = try? fm.contentsOfDirectory(
          at: sessionsDirectory,
          includingPropertiesForKeys: [.contentModificationDateKey],
          options: [.skipsHiddenFiles]
        )
      else { return [] }

      let targetSessionFile: String? = query.sessionId.flatMap { sid in
        let safe = Self.sanitizeFilenameComponent(sid)
        return safe.isEmpty ? nil : "\(safe).jsonl"
      }

      let candidateFiles = files
        .filter { $0.pathExtension == "jsonl" }
        .filter { url in
          guard let targetSessionFile else { return true }
          return url.lastPathComponent == targetSessionFile
        }
        .sorted { lhs, rhs in
          let lDate =
            (try? lhs.resourceValues(forKeys: [.contentModificationDateKey])
              .contentModificationDate) ?? .distantPast
          let rDate =
            (try? rhs.resourceValues(forKeys: [.contentModificationDateKey])
              .contentModificationDate) ?? .distantPast
          return lDate > rDate
        }

      let decoder = makeDecoder()
      // Deduplicate by call id, preferring the later line (terminal update supersedes `running`).
      var latestById: [String: HostMCPTraceRecord] = [:]
      for url in candidateFiles {
        guard let data = try? Data(contentsOf: url), !data.isEmpty else { continue }
        let text = String(decoding: data, as: UTF8.self)
        for line in text.split(separator: "\n", omittingEmptySubsequences: true) {
          guard let lineData = line.data(using: .utf8),
            let rec = try? decoder.decode(HostMCPTraceRecord.self, from: lineData)
          else { continue }
          latestById[rec.id] = rec
        }
      }

      let normWorkspace = query.workspacePath.flatMap { ws -> String? in
        let trimmed = ws.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return URL(fileURLWithPath: trimmed).standardizedFileURL.path
      }
      let normPack = query.pack?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
      let needle = query.searchText?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

      var filtered: [HostMCPTraceRecord] = []
      for rec in latestById.values {
        if let since = query.since, rec.startedAt < since { continue }
        if let normWorkspace {
          let recWs = URL(fileURLWithPath: rec.workspacePath).standardizedFileURL.path
          if recWs != normWorkspace { continue }
        }
        if let sid = query.sessionId, !sid.isEmpty, rec.sessionId != sid { continue }
        if let normPack, !normPack.isEmpty, rec.pack.lowercased() != normPack { continue }
        if let status = query.status, rec.status != status { continue }
        if let needle, !needle.isEmpty {
          let haystack = [
            rec.toolName,
            rec.pack,
            rec.workspaceName,
            rec.argumentsJSON,
            rec.resultPreview ?? "",
            rec.errorMessage ?? "",
          ].joined(separator: "\n").lowercased()
          if !haystack.contains(needle) { continue }
        }
        filtered.append(rec)
      }

      filtered.sort { lhs, rhs in
        if lhs.startedAt != rhs.startedAt { return lhs.startedAt > rhs.startedAt }
        return lhs.id > rhs.id
      }
      if query.limit > 0 && filtered.count > query.limit {
        return Array(filtered.prefix(query.limit))
      }
      return filtered
    }
  }

  public func readFullResultText(for record: HostMCPTraceRecord) -> String? {
    if let path = record.fullResultBlobPath,
      !(record.resultMimeType?.hasPrefix("image/") ?? false),
      let data = try? Data(contentsOf: URL(fileURLWithPath: path))
    {
      return String(decoding: data, as: UTF8.self)
    }
    return record.resultPreview
  }

  public func clearTraces(workspacePath: String? = nil) {
    lock.withLock { _ in
      let fm = FileManager.default
      if let ws = workspacePath, !ws.isEmpty {
        let normWs = URL(fileURLWithPath: ws).standardizedFileURL.path
        guard let files = try? fm.contentsOfDirectory(at: sessionsDirectory, includingPropertiesForKeys: nil)
        else { return }
        let decoder = makeDecoder()
        let encoder = makeEncoder()
        for url in files where url.pathExtension == "jsonl" {
          guard let data = try? Data(contentsOf: url) else { continue }
          let lines = String(decoding: data, as: UTF8.self)
            .split(separator: "\n", omittingEmptySubsequences: true)
          var kept: [Data] = []
          for line in lines {
            guard let lineData = line.data(using: .utf8),
              let rec = try? decoder.decode(HostMCPTraceRecord.self, from: lineData)
            else { continue }
            let recWs = URL(fileURLWithPath: rec.workspacePath).standardizedFileURL.path
            if recWs == normWs {
              if let blob = rec.fullResultBlobPath {
                try? fm.removeItem(atPath: blob)
              }
            } else if let encoded = try? encoder.encode(rec) {
              kept.append(encoded)
            }
          }
          if kept.isEmpty {
            try? fm.removeItem(at: url)
          } else {
            var out = Data()
            for item in kept {
              out.append(item)
              out.append(0x0A)
            }
            try? out.write(to: url, options: .atomic)
          }
        }
      } else {
        try? fm.removeItem(at: sessionsDirectory)
        try? fm.removeItem(at: blobsDirectory)
      }
    }
  }

  private func ensureDirectories() {
    let fm = FileManager.default
    try? fm.createDirectory(at: sessionsDirectory, withIntermediateDirectories: true)
    try? fm.createDirectory(at: blobsDirectory, withIntermediateDirectories: true)
  }

  private func trimFileIfOversizedLocked(_ fileURL: URL) {
    let fm = FileManager.default
    guard let attrs = try? fm.attributesOfItem(atPath: fileURL.path),
      let size = attrs[.size] as? Int,
      size > Self.maxSessionFileBytes,
      let data = try? Data(contentsOf: fileURL)
    else { return }
    let keep = Self.maxSessionFileBytes / 2
    let start = max(0, data.count - keep)
    let tail = data[start...]
    if let nl = tail.firstIndex(of: 0x0A) {
      try? Data(tail[(nl + 1)...]).write(to: fileURL, options: .atomic)
    }
  }

  private func pruneOldFilesLocked(in dir: URL, maxCount: Int) {
    let fm = FileManager.default
    guard
      let files = try? fm.contentsOfDirectory(
        at: dir,
        includingPropertiesForKeys: [.contentModificationDateKey],
        options: [.skipsHiddenFiles]
      ),
      files.count > maxCount
    else { return }
    let sorted = files.sorted { lhs, rhs in
      let lDate =
        (try? lhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
        ?? .distantPast
      let rDate =
        (try? rhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
        ?? .distantPast
      return lDate > rDate
    }
    for old in sorted.dropFirst(maxCount) {
      try? fm.removeItem(at: old)
    }
  }

  static func sanitizeFilenameComponent(_ raw: String) -> String {
    String(
      raw.unicodeScalars.filter { scalar in
        CharacterSet.alphanumerics.contains(scalar) || scalar == "-" || scalar == "_"
      }.prefix(80))
  }

  private func makeEncoder() -> JSONEncoder {
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    return encoder
  }

  private func makeDecoder() -> JSONDecoder {
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    return decoder
  }
}
