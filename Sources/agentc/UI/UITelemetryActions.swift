import AgentIsolation
import Synchronization

#if canImport(Darwin)
  import Darwin
#elseif canImport(Glibc)
  import Glibc
#endif

#if canImport(FoundationEssentials)
  import FoundationEssentials
#else
  import Foundation
#endif

struct MonitorActionItem: Codable, Sendable, Equatable, Identifiable {
  let id: String
  let timestamp: String
  let agent: String        // "Claude" | "Codex" | "Antigravity" | "Copilot"
  let category: String     // "shell" | "file" | "search" | "mcp" | "skill" | "web" | "agent" | "tool"
  let tool: String         // e.g. "Bash", "Edit", "Read", "Grep", "exec_command", "run_command"
  let summary: String      // compact single-line primary text
  let detail: String?      // full command / args / path (clamped <= 4 KB)
  let note: String?        // optional description / hint
  let cwd: String?         // working directory if known
  let workspace: String?   // workspace display name
  let ok: Bool
  let errorPreview: String?
}

extension UITelemetry {
  private static let maxActionFilesPerAgent = 24
  private static let maxActionTailBytesPerFile = 2 * 1024 * 1024
  private static let maxActionIncrementalReadBytes = 4 * 1024 * 1024
  private static let maxActionsPerFile = 160
  private static let maxActionDetailChars = 4096
  private static let maxActionSummaryChars = 220
  private static let maxActionNoteChars = 220
  private static let maxActionErrorChars = 260

  enum ActionSourceKind: String, Sendable {
    case claude
    case codex
    case antigravity
    case copilot
  }

  struct RawAgentAction: Sendable {
    let id: String
    let date: Date
    let agent: String
    let category: String
    let tool: String
    let summary: String
    let detail: String?
    let note: String?
    let cwd: String?
    let workspacePath: String?
    let workspaceLabel: String?
    var ok: Bool
    var errorPreview: String?
  }

  private struct IncrementalActionFileState: Sendable {
    var fileSize: UInt64
    var modifiedAtMs: Int
    var byteOffset: UInt64
    var sessionCwd: String?
    var seq: Int
    var callIdToActionId: [String: String]
    var actions: [RawAgentAction]
  }

  private static let actionFileCache = Mutex<[String: IncrementalActionFileState]>([:])

  static func invalidateActionFileCache() {
    actionFileCache.withLock { $0.removeAll() }
  }

  /// Fast incremental action scan across all profile agent JSONL files.
  /// Unchanged files do zero disk reads; growing files seek directly to the last complete line offset.
  static func collectActionsIncremental(
    profilesDir: URL,
    store: TelemetryStore,
    window: String?,
    workspaceFilter: String?,
    limit: Int = 250
  ) -> [MonitorActionItem] {
    let now = Date()
    let windowSince: Date?
    switch window?.lowercased() {
    case "7d":
      windowSince = now.addingTimeInterval(-7 * 86400)
    case "all":
      windowSince = nil
    default:
      windowSince = now.addingTimeInterval(-86400)
    }
    let clearedSince = store.clearedAt()
    let sinceDate: Date?
    switch (windowSince, clearedSince) {
    case (let w?, let c?): sinceDate = max(w, c)
    case (let w?, nil): sinceDate = w
    case (nil, let c?): sinceDate = c
    case (nil, nil): sinceDate = nil
    }

    let trimmedFilter = workspaceFilter?.trimmingCharacters(in: .whitespacesAndNewlines)
    let activeFilter = (trimmedFilter?.isEmpty == false) ? trimmedFilter : nil

    let profileHomes = discoverProfileHomesForActions(profilesDir: profilesDir)
    var claudeFiles: [URL] = []
    var codexFiles: [URL] = []
    var agyFiles: [URL] = []
    var copilotFiles: [URL] = []
    for home in profileHomes {
      claudeFiles.append(
        contentsOf: recentActionJSONLFiles(
          in: home.appendingPathComponent(".claude/projects", isDirectory: true),
          since: sinceDate,
          limit: maxActionFilesPerAgent
        )
      )
      codexFiles.append(
        contentsOf: recentActionJSONLFiles(
          in: home.appendingPathComponent(".codex/sessions", isDirectory: true),
          since: sinceDate,
          limit: maxActionFilesPerAgent
        )
      )
      agyFiles.append(
        contentsOf: recentActionJSONLFiles(
          in: home.appendingPathComponent(".gemini/antigravity-cli/brain", isDirectory: true),
          since: sinceDate,
          limit: maxActionFilesPerAgent,
          fileNameFilter: "transcript.jsonl"
        )
      )
      copilotFiles.append(
        contentsOf: recentActionJSONLFiles(
          in: home.appendingPathComponent(".copilot/session-state", isDirectory: true),
          since: sinceDate,
          limit: maxActionFilesPerAgent
        )
      )
    }

    return collectActionsFromFiles(
      claudeFiles: claudeFiles,
      codexFiles: codexFiles,
      agyFiles: agyFiles,
      copilotFiles: copilotFiles,
      sinceDate: sinceDate,
      workspaceFilter: activeFilter,
      limit: limit
    )
  }

  static func collectActionsFromFiles(
    claudeFiles: [URL],
    codexFiles: [URL],
    agyFiles: [URL],
    copilotFiles: [URL],
    sinceDate: Date?,
    workspaceFilter: String?,
    limit: Int = 250
  ) -> [MonitorActionItem] {
    let isoFormatter = ISO8601DateFormatter()
    isoFormatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    let isoBasicFormatter = ISO8601DateFormatter()
    isoBasicFormatter.formatOptions = [.withInternetDateTime]

    func parseDate(_ raw: String?) -> Date? {
      guard let raw, !raw.isEmpty else { return nil }
      return isoFormatter.date(from: raw) ?? isoBasicFormatter.date(from: raw)
    }

    let filterName = workspaceFilter.map { URL(fileURLWithPath: $0).lastPathComponent.lowercased() }
    func matchesWorkspace(path: String?, label: String?) -> Bool {
      guard let workspaceFilter else { return true }
      if let path, !path.isEmpty {
        if path == workspaceFilter || path.hasPrefix(workspaceFilter + "/") {
          return true
        }
        if let filterName {
          let lowerPath = path.lowercased()
          let last = URL(fileURLWithPath: path).lastPathComponent.lowercased()
          if last == filterName
            || last.hasPrefix(filterName + "-")
            || lowerPath.contains("/\(filterName)/")
            || lowerPath.contains("/\(filterName)-")
          {
            return true
          }
        }
      }
      if let label, !label.isEmpty, let filterName {
        let lower = label.lowercased()
        if lower == filterName || lower.hasPrefix(filterName + "-") || lower.contains(filterName) {
          return true
        }
      }
      return false
    }

    var allRaw: [RawAgentAction] = []
    let sources: [([URL], ActionSourceKind)] = [
      (claudeFiles, .claude),
      (codexFiles, .codex),
      (agyFiles, .antigravity),
      (copilotFiles, .copilot),
    ]

    for (files, kind) in sources {
      for file in files {
        let items = syncFileActions(file: file, kind: kind, parseDate: parseDate)
        for item in items {
          if let sinceDate, item.date < sinceDate { continue }
          if !matchesWorkspace(path: item.workspacePath, label: item.workspaceLabel) { continue }
          allRaw.append(item)
        }
      }
    }

    allRaw.sort { lhs, rhs in
      if lhs.date != rhs.date { return lhs.date > rhs.date }
      return lhs.id > rhs.id
    }

    return allRaw.prefix(limit).map { raw in
      MonitorActionItem(
        id: raw.id,
        timestamp: isoBasicFormatter.string(from: raw.date),
        agent: raw.agent,
        category: raw.category,
        tool: raw.tool,
        summary: raw.summary,
        detail: raw.detail,
        note: raw.note,
        cwd: raw.cwd,
        workspace: raw.workspaceLabel,
        ok: raw.ok,
        errorPreview: raw.errorPreview
      )
    }
  }

  // MARK: - Incremental Byte-Offset Sync

  private static func syncFileActions(
    file: URL,
    kind: ActionSourceKind,
    parseDate: (String?) -> Date?
  ) -> [RawAgentAction] {
    var st = stat()
    guard stat(file.path, &st) == 0, st.st_size >= 0 else { return [] }

    let fileSize = UInt64(st.st_size)
    #if canImport(Darwin)
      let mtimeSec = Double(st.st_mtimespec.tv_sec) + Double(st.st_mtimespec.tv_nsec) / 1_000_000_000.0
    #else
      let mtimeSec = Double(st.st_mtim.tv_sec) + Double(st.st_mtim.tv_nsec) / 1_000_000_000.0
    #endif
    let fallbackDate = Date(timeIntervalSince1970: mtimeSec)
    let modifiedAtMs = Int(mtimeSec * 1000)
    let key = file.path

    if let cached = actionFileCache.withLock({ $0[key] }),
      cached.fileSize == fileSize && cached.modifiedAtMs == modifiedAtMs
    {
      return cached.actions
    }

    let existing = actionFileCache.withLock { $0[key] }
    var state: IncrementalActionFileState
    let readStartOffset: UInt64
    let dropFirstPartialLine: Bool

    if let existing,
      fileSize >= existing.byteOffset,
      (fileSize - existing.byteOffset) <= UInt64(maxActionIncrementalReadBytes)
    {
      // True incremental append read from previous complete-line byteOffset
      state = existing
      readStartOffset = existing.byteOffset
      dropFirstPartialLine = false
    } else {
      // Cold file or truncated/rotated file: read bounded tail
      let start = fileSize > UInt64(maxActionTailBytesPerFile)
        ? fileSize - UInt64(maxActionTailBytesPerFile)
        : 0
      state = IncrementalActionFileState(
        fileSize: fileSize,
        modifiedAtMs: modifiedAtMs,
        byteOffset: start,
        sessionCwd: nil,
        seq: 0,
        callIdToActionId: [:],
        actions: []
      )
      readStartOffset = start
      dropFirstPartialLine = start > 0
    }

    guard let handle = try? FileHandle(forReadingFrom: file) else {
      return state.actions
    }
    defer { try? handle.close() }

    _ = try? handle.seek(toOffset: readStartOffset)
    guard let chunk = try? handle.readToEnd(), !chunk.isEmpty else {
      state.fileSize = fileSize
      state.modifiedAtMs = modifiedAtMs
      storeActionFileState(key: key, state: state)
      return state.actions
    }

    // Only consume through the last newline so half-written lines at EOF stay for the next tick
    guard let lastNewline = chunk.lastIndex(of: 0x0A) else {
      state.fileSize = fileSize
      state.modifiedAtMs = modifiedAtMs
      storeActionFileState(key: key, state: state)
      return state.actions
    }

    let consumedBytes = chunk.distance(from: chunk.startIndex, to: lastNewline) + 1
    var slice: Data.SubSequence = chunk[chunk.startIndex...lastNewline]
    if dropFirstPartialLine {
      if let firstNL = slice.firstIndex(of: 0x0A), firstNL < lastNewline {
        slice = slice[slice.index(after: firstNL)...lastNewline]
      } else {
        state.byteOffset = readStartOffset + UInt64(consumedBytes)
        state.fileSize = fileSize
        state.modifiedAtMs = modifiedAtMs
        storeActionFileState(key: key, state: state)
        return state.actions
      }
    }

    let text = String(decoding: slice, as: UTF8.self)
    let fileKeyPrefix = stableShortHash(file.path)
    let fallbackWorkspace = fallbackWorkspaceName(for: file, kind: kind)

    for rawLine in text.split(separator: "\n", omittingEmptySubsequences: true) {
      guard let data = rawLine.data(using: .utf8),
        let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
      else { continue }

      switch kind {
      case .claude:
        ingestClaudeActionLine(
          obj: obj,
          filePrefix: fileKeyPrefix,
          fallbackDate: fallbackDate,
          fallbackWorkspace: fallbackWorkspace,
          parseDate: parseDate,
          state: &state
        )
      case .codex:
        ingestCodexActionLine(
          obj: obj,
          filePrefix: fileKeyPrefix,
          fallbackDate: fallbackDate,
          fallbackWorkspace: fallbackWorkspace,
          parseDate: parseDate,
          state: &state
        )
      case .antigravity:
        ingestAntigravityActionLine(
          obj: obj,
          filePrefix: fileKeyPrefix,
          fallbackDate: fallbackDate,
          fallbackWorkspace: fallbackWorkspace,
          parseDate: parseDate,
          state: &state
        )
      case .copilot:
        ingestCopilotActionLine(
          obj: obj,
          filePrefix: fileKeyPrefix,
          fallbackDate: fallbackDate,
          fallbackWorkspace: fallbackWorkspace,
          parseDate: parseDate,
          state: &state
        )
      }
    }

    if state.actions.count > maxActionsPerFile {
      let dropCount = state.actions.count - maxActionsPerFile
      let droppedIDs = Set(state.actions.prefix(dropCount).map(\.id))
      state.actions.removeFirst(dropCount)
      if !droppedIDs.isEmpty {
        state.callIdToActionId = state.callIdToActionId.filter { !droppedIDs.contains($0.value) }
      }
    }

    state.byteOffset = readStartOffset + UInt64(consumedBytes)
    state.fileSize = fileSize
    state.modifiedAtMs = modifiedAtMs
    storeActionFileState(key: key, state: state)
    return state.actions
  }

  private static func storeActionFileState(key: String, state: IncrementalActionFileState) {
    actionFileCache.withLock { cache in
      if cache.count > 160 {
        let sortedKeys = cache.sorted { $0.value.modifiedAtMs < $1.value.modifiedAtMs }.map(\.key)
        for oldKey in sortedKeys.prefix(40) {
          cache.removeValue(forKey: oldKey)
        }
      }
      cache[key] = state
    }
  }

  // MARK: - Per-Agent Action Extractors

  private static func ingestClaudeActionLine(
    obj: [String: Any],
    filePrefix: String,
    fallbackDate: Date,
    fallbackWorkspace: String?,
    parseDate: (String?) -> Date?,
    state: inout IncrementalActionFileState
  ) {
    if let cwd = obj["cwd"] as? String, !cwd.isEmpty {
      state.sessionCwd = cwd
    }
    let ts = parseDate(obj["timestamp"] as? String) ?? fallbackDate
    let cwd = (obj["cwd"] as? String) ?? state.sessionCwd
    let wsLabel = cwd.map(cleanWorkspaceLabel) ?? fallbackWorkspace

    guard let message = obj["message"] as? [String: Any],
      let content = message["content"] as? [[String: Any]]
    else { return }

    for block in content {
      guard let blockType = block["type"] as? String else { continue }
      if blockType == "tool_use", let name = block["name"] as? String, !name.isEmpty {
        let input = block["input"] as? [String: Any] ?? [:]
        let callId = block["id"] as? String
        let extracted = extractClaudeTool(name: name, input: input)
        state.seq += 1
        let actionId = "cl-\(filePrefix)-\(callId ?? String(state.seq))"
        let action = RawAgentAction(
          id: actionId,
          date: ts,
          agent: "Claude",
          category: extracted.category,
          tool: extracted.tool,
          summary: extracted.summary,
          detail: extracted.detail,
          note: extracted.note,
          cwd: cwd,
          workspacePath: cwd,
          workspaceLabel: wsLabel,
          ok: true,
          errorPreview: nil
        )
        state.actions.append(action)
        if let callId, !callId.isEmpty {
          state.callIdToActionId[callId] = actionId
        }
      } else if blockType == "tool_result",
        (block["is_error"] as? Bool) == true,
        let toolUseId = block["tool_use_id"] as? String,
        let actionId = state.callIdToActionId[toolUseId],
        let idx = state.actions.lastIndex(where: { $0.id == actionId })
      {
        state.actions[idx].ok = false
        state.actions[idx].errorPreview = extractActionErrorPreview(block["content"])
      }
    }
  }

  private static func extractClaudeTool(
    name: String,
    input: [String: Any]
  ) -> (category: String, tool: String, summary: String, detail: String?, note: String?) {
    if name == "Bash" {
      let cmd = (input["command"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
      let desc = (input["description"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
      let safeCmd = cmd.isEmpty ? "Bash" : cmd
      return (
        "shell",
        "Bash",
        singleLinePreview(safeCmd, maxChars: maxActionSummaryChars),
        clampChars(safeCmd, maxChars: maxActionDetailChars),
        desc.flatMap { $0.isEmpty ? nil : singleLinePreview($0, maxChars: maxActionNoteChars) }
      )
    }

    if name == "Read" {
      let fp = (input["file_path"] as? String) ?? (input["path"] as? String) ?? ""
      if fp.contains("/skills/") && fp.contains("SKILL.md") {
        let parts = fp.split(separator: "/")
        let skillName = parts.firstIndex(of: "skills")
          .flatMap { parts.indices.contains($0 + 1) ? String(parts[$0 + 1]) : nil } ?? "skill"
        return ("skill", "Skill", skillName, clampChars(fp, maxChars: maxActionDetailChars), "SKILL.md")
      }
      var rangeHint: String? = nil
      if let offset = input["offset"] as? Int {
        if let limit = input["limit"] as? Int {
          rangeHint = "L\(offset)-\(offset + max(0, limit - 1))"
        } else {
          rangeHint = "L\(offset)+"
        }
      }
      let short = fp.isEmpty ? "Read" : shortenActionPath(fp)
      let summary = rangeHint.map { "\(short) (\($0))" } ?? short
      return ("file", "Read", singleLinePreview(summary, maxChars: maxActionSummaryChars), fp.isEmpty ? nil : clampChars(fp, maxChars: maxActionDetailChars), nil)
    }

    if name == "Edit" || name == "MultiEdit" || name == "Write" || name == "NotebookEdit" {
      let fp = (input["file_path"] as? String) ?? (input["notebook_path"] as? String) ?? (input["path"] as? String) ?? ""
      let short = fp.isEmpty ? name : shortenActionPath(fp)
      var detailParts: [String] = []
      if !fp.isEmpty { detailParts.append(fp) }
      if let oldStr = input["old_string"] as? String, let newStr = input["new_string"] as? String {
        let oldLines = oldStr.split(separator: "\n", omittingEmptySubsequences: false).count
        let newLines = newStr.split(separator: "\n", omittingEmptySubsequences: false).count
        detailParts.append("-\(oldLines) / +\(newLines) lines")
      } else if let content = input["content"] as? String {
        let lines = content.split(separator: "\n", omittingEmptySubsequences: false).count
        detailParts.append("\(lines) lines (\(content.utf8.count) B)")
      }
      let note = detailParts.count > 1 ? detailParts[1] : nil
      return (
        "file",
        name,
        singleLinePreview(short, maxChars: maxActionSummaryChars),
        detailParts.isEmpty ? nil : clampChars(detailParts.joined(separator: "\n"), maxChars: maxActionDetailChars),
        note
      )
    }

    if name == "Grep" || name == "Glob" {
      let pattern = (input["pattern"] as? String) ?? ""
      let path = (input["path"] as? String) ?? ""
      let glob = (input["glob"] as? String) ?? ""
      var summary = pattern.isEmpty ? name : pattern
      if !path.isEmpty {
        summary += "  in \(shortenActionPath(path))"
      }
      var detailParts: [String] = []
      if !pattern.isEmpty { detailParts.append("pattern: \(pattern)") }
      if !path.isEmpty { detailParts.append("path: \(path)") }
      if !glob.isEmpty { detailParts.append("glob: \(glob)") }
      return (
        "search",
        name,
        singleLinePreview(summary, maxChars: maxActionSummaryChars),
        detailParts.isEmpty ? nil : clampChars(detailParts.joined(separator: "\n"), maxChars: maxActionDetailChars),
        nil
      )
    }

    if name == "WebFetch" || name == "WebSearch" {
      let target = (input["url"] as? String) ?? (input["query"] as? String) ?? name
      let prompt = (input["prompt"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
      return (
        "web",
        name,
        singleLinePreview(target, maxChars: maxActionSummaryChars),
        clampChars(target, maxChars: maxActionDetailChars),
        prompt.flatMap { $0.isEmpty ? nil : singleLinePreview($0, maxChars: maxActionNoteChars) }
      )
    }

    if name == "Agent" || name == "Task" {
      let desc = (input["description"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
      let subType = (input["subagent_type"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
      let prompt = (input["prompt"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
      let summary = (desc?.isEmpty == false ? desc! : nil) ?? subType ?? name
      return (
        "agent",
        name,
        singleLinePreview(summary, maxChars: maxActionSummaryChars),
        prompt.flatMap { $0.isEmpty ? nil : clampChars($0, maxChars: 1024) },
        subType
      )
    }

    if name == "Skill" {
      let skillName = (input["skill"] as? String) ?? name
      let args = (input["args"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
      return (
        "skill",
        "Skill",
        singleLinePreview(skillName, maxChars: maxActionSummaryChars),
        args.flatMap { $0.isEmpty ? nil : clampChars($0, maxChars: 1024) },
        nil
      )
    }

    if name.hasPrefix("mcp__") {
      let formatted = formatMCPActionName(name)
      let argsText = compactDictPreview(input, maxChars: 1024)
      return (
        "mcp",
        formatted.server,
        singleLinePreview(formatted.display, maxChars: maxActionSummaryChars),
        argsText,
        nil
      )
    }

    let headline = compactGenericHeadline(tool: name, input: input)
    let argsText = compactDictPreview(input, maxChars: 1024)
    return ("tool", name, singleLinePreview(headline, maxChars: maxActionSummaryChars), argsText, nil)
  }

  private static func ingestCodexActionLine(
    obj: [String: Any],
    filePrefix: String,
    fallbackDate: Date,
    fallbackWorkspace: String?,
    parseDate: (String?) -> Date?,
    state: inout IncrementalActionFileState
  ) {
    let ts = parseDate(obj["timestamp"] as? String) ?? fallbackDate
    let topType = obj["type"] as? String ?? ""
    let payload = obj["payload"] as? [String: Any] ?? obj

    if topType == "session_meta", let cwd = payload["cwd"] as? String, !cwd.isEmpty {
      state.sessionCwd = cwd
      return
    }
    guard topType == "response_item" else { return }
    let itemType = payload["type"] as? String ?? ""
    let wsLabel = state.sessionCwd.map(cleanWorkspaceLabel) ?? fallbackWorkspace

    if (itemType == "function_call" || itemType == "custom_tool_call"),
      let name = payload["name"] as? String, !name.isEmpty
    {
      let callId = payload["call_id"] as? String
      let rawArgsStr = (payload["arguments"] as? String) ?? (payload["input"] as? String)
      let argsDict: [String: Any] = {
        if let d = payload["arguments"] as? [String: Any] { return d }
        if let s = rawArgsStr, let data = s.data(using: .utf8),
          let d = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        {
          return d
        }
        return [:]
      }()

      let extracted = extractCodexTool(name: name, args: argsDict, rawInput: rawArgsStr)
      let cwd = (argsDict["workdir"] as? String) ?? (argsDict["cwd"] as? String) ?? state.sessionCwd
      state.seq += 1
      let actionId = "cx-\(filePrefix)-\(callId ?? String(state.seq))"
      state.actions.append(
        RawAgentAction(
          id: actionId,
          date: ts,
          agent: "Codex",
          category: extracted.category,
          tool: extracted.tool,
          summary: extracted.summary,
          detail: extracted.detail,
          note: extracted.note,
          cwd: cwd,
          workspacePath: state.sessionCwd,
          workspaceLabel: wsLabel,
          ok: true,
          errorPreview: nil
        )
      )
      if let callId, !callId.isEmpty {
        state.callIdToActionId[callId] = actionId
      }
    } else if (itemType == "function_call_output" || itemType == "custom_tool_call_output"),
      let callId = payload["call_id"] as? String,
      let actionId = state.callIdToActionId[callId],
      let idx = state.actions.lastIndex(where: { $0.id == actionId }),
      let output = payload["output"] as? String
    {
      if let err = detectCodexFailure(output) {
        state.actions[idx].ok = false
        state.actions[idx].errorPreview = err
      }
    }
  }

  private static func extractCodexTool(
    name: String,
    args: [String: Any],
    rawInput: String?
  ) -> (category: String, tool: String, summary: String, detail: String?, note: String?) {
    let lower = name.lowercased()
    if lower == "exec_command" || lower == "shell_command" || lower == "shell" || lower == "local_shell" {
      let cmd: String = {
        if let s = args["cmd"] as? String, !s.isEmpty { return s }
        if let s = args["command"] as? String, !s.isEmpty { return s }
        if let arr = args["command"] as? [String], !arr.isEmpty { return arr.joined(separator: " ") }
        return rawInput ?? name
      }()
      let trimmed = cmd.trimmingCharacters(in: .whitespacesAndNewlines)
      return (
        "shell",
        name,
        singleLinePreview(trimmed, maxChars: maxActionSummaryChars),
        clampChars(trimmed, maxChars: maxActionDetailChars),
        nil
      )
    }

    if lower == "apply_patch" {
      let patchText = (args["patch"] as? String) ?? (args["input"] as? String) ?? rawInput ?? ""
      var files: [String] = []
      for line in patchText.split(separator: "\n") {
        for prefix in ["*** Update File: ", "*** Add File: ", "*** Delete File: "] {
          if line.hasPrefix(prefix) {
            files.append(shortenActionPath(String(line.dropFirst(prefix.count))))
          }
        }
      }
      let summary = files.isEmpty ? "apply_patch" : files.prefix(3).joined(separator: ", ") + (files.count > 3 ? " (+\(files.count - 3))" : "")
      return (
        "file",
        "apply_patch",
        singleLinePreview(summary, maxChars: maxActionSummaryChars),
        patchText.isEmpty ? nil : clampChars(patchText, maxChars: 2048),
        files.count > 1 ? "\(files.count) files" : nil
      )
    }

    if name.hasPrefix("mcp__") {
      let formatted = formatMCPActionName(name)
      return (
        "mcp",
        formatted.server,
        singleLinePreview(formatted.display, maxChars: maxActionSummaryChars),
        compactDictPreview(args, maxChars: 1024) ?? rawInput.map { clampChars($0, maxChars: 1024) },
        nil
      )
    }

    let category = inferGenericToolCategory(name)
    let headline = compactGenericHeadline(tool: name, input: args)
    let detail = compactDictPreview(args, maxChars: 1024) ?? rawInput.map { clampChars($0, maxChars: 1024) }
    return (category, name, singleLinePreview(headline, maxChars: maxActionSummaryChars), detail, nil)
  }

  private static func detectCodexFailure(_ output: String) -> String? {
    if let range = output.range(of: "Process exited with code ") {
      let rest = output[range.upperBound...]
      let digits = rest.prefix { $0.isNumber || $0 == "-" }
      if let code = Int(digits), code != 0 {
        return singleLinePreview("Exit \(code) · \(output)", maxChars: maxActionErrorChars)
      }
    }
    if output.contains("\"exit_code\":") {
      if let data = output.data(using: .utf8),
        let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
        let meta = obj["metadata"] as? [String: Any],
        let code = meta["exit_code"] as? Int, code != 0
      {
        let body = (obj["output"] as? String) ?? ""
        return singleLinePreview("Exit \(code) · \(body)", maxChars: maxActionErrorChars)
      }
    }
    return nil
  }

  private static func ingestAntigravityActionLine(
    obj: [String: Any],
    filePrefix: String,
    fallbackDate: Date,
    fallbackWorkspace: String?,
    parseDate: (String?) -> Date?,
    state: inout IncrementalActionFileState
  ) {
    if state.sessionCwd == nil, let content = obj["content"] as? String,
      let range = content.range(of: "/workspace/")
    {
      let tail = content[range.lowerBound...]
      let end = tail.firstIndex(where: { $0.isWhitespace || $0 == "\"" || $0 == "'" || $0 == "<" }) ?? tail.endIndex
      state.sessionCwd = String(tail[..<end])
    }

    guard (obj["type"] as? String) == "PLANNER_RESPONSE",
      let calls = obj["tool_calls"] as? [[String: Any]]
    else { return }

    let ts = parseDate(obj["created_at"] as? String) ?? fallbackDate
    let wsLabel = state.sessionCwd.map(cleanWorkspaceLabel) ?? fallbackWorkspace

    for call in calls {
      guard let name = call["name"] as? String, !name.isEmpty else { continue }
      let args = call["args"] as? [String: Any] ?? [:]
      let extracted = extractAntigravityTool(name: name, args: args)
      state.seq += 1
      let actionId = "ag-\(filePrefix)-\(state.seq)"
      state.actions.append(
        RawAgentAction(
          id: actionId,
          date: ts,
          agent: "Antigravity",
          category: extracted.category,
          tool: extracted.tool,
          summary: extracted.summary,
          detail: extracted.detail,
          note: extracted.note,
          cwd: state.sessionCwd,
          workspacePath: state.sessionCwd,
          workspaceLabel: wsLabel,
          ok: true,
          errorPreview: nil
        )
      )
    }
  }

  private static func extractAntigravityTool(
    name: String,
    args: [String: Any]
  ) -> (category: String, tool: String, summary: String, detail: String?, note: String?) {
    if name == "run_command" {
      let cmd = (args["CommandLine"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? name
      let summaryNote = (args["toolSummary"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
      return (
        "shell",
        "run_command",
        singleLinePreview(cmd, maxChars: maxActionSummaryChars),
        clampChars(cmd, maxChars: maxActionDetailChars),
        summaryNote
      )
    }
    if name == "read_file" || name == "write_file" || name == "edit_file" {
      let path = (args["Path"] as? String) ?? ""
      if name == "read_file", path.contains("/skills/") && path.contains("SKILL.md") {
        let parts = path.split(separator: "/")
        let skillName = parts.firstIndex(of: "skills")
          .flatMap { parts.indices.contains($0 + 1) ? String(parts[$0 + 1]) : nil } ?? "skill"
        return ("skill", "Skill", skillName, clampChars(path, maxChars: maxActionDetailChars), "SKILL.md")
      }
      return (
        "file",
        name,
        singleLinePreview(path.isEmpty ? name : shortenActionPath(path), maxChars: maxActionSummaryChars),
        path.isEmpty ? nil : clampChars(path, maxChars: maxActionDetailChars),
        nil
      )
    }
    if name == "search_web" {
      let q = (args["query"] as? String) ?? name
      return ("web", name, singleLinePreview(q, maxChars: maxActionSummaryChars), clampChars(q, maxChars: maxActionDetailChars), nil)
    }
    if name == "invoke_subagent" {
      let role = (args["Role"] as? String) ?? (args["TypeName"] as? String) ?? name
      let prompt = args["Prompt"] as? String
      return ("agent", name, singleLinePreview(role, maxChars: maxActionSummaryChars), prompt.map { clampChars($0, maxChars: 1024) }, args["TypeName"] as? String)
    }
    if name.hasPrefix("mcp_") || name == "call_mcp_tool" {
      let display: String
      let server: String
      if name == "call_mcp_tool",
        let s = args["ServerName"] as? String,
        let t = args["ToolName"] as? String
      {
        server = s
        display = "\(s) · \(t)"
      } else {
        let f = formatMCPActionName(name)
        server = f.server
        display = f.display
      }
      return ("mcp", server, singleLinePreview(display, maxChars: maxActionSummaryChars), compactDictPreview(args, maxChars: 1024), args["toolSummary"] as? String)
    }
    let category = inferGenericToolCategory(name)
    let headline = compactGenericHeadline(tool: name, input: args)
    return (category, name, singleLinePreview(headline, maxChars: maxActionSummaryChars), compactDictPreview(args, maxChars: 1024), nil)
  }

  private static func ingestCopilotActionLine(
    obj: [String: Any],
    filePrefix: String,
    fallbackDate: Date,
    fallbackWorkspace: String?,
    parseDate: (String?) -> Date?,
    state: inout IncrementalActionFileState
  ) {
    let payload = (obj["data"] as? [String: Any]) ?? obj
    if state.sessionCwd == nil, let cwd = (payload["cwd"] as? String) ?? (obj["cwd"] as? String), !cwd.isEmpty {
      state.sessionCwd = cwd
    }
    let eventType = ((obj["type"] as? String) ?? "").lowercased()
    guard eventType.contains("tool") && (eventType.contains("call") || eventType.contains("start") || eventType.contains("execution")),
      let name = (payload["toolName"] as? String) ?? (payload["name"] as? String), !name.isEmpty
    else { return }

    let ts = parseDate((obj["timestamp"] as? String) ?? (obj["created_at"] as? String)) ?? fallbackDate
    let wsLabel = state.sessionCwd.map(cleanWorkspaceLabel) ?? fallbackWorkspace
    let args = (payload["arguments"] as? [String: Any]) ?? (payload["input"] as? [String: Any]) ?? [:]
    let category = inferGenericToolCategory(name)
    let cmdOrHeadline: String = {
      if category == "shell", let cmd = (args["command"] as? String) ?? (args["cmd"] as? String), !cmd.isEmpty {
        return cmd
      }
      return compactGenericHeadline(tool: name, input: args)
    }()
    let detail: String? = {
      if category == "shell", let cmd = (args["command"] as? String) ?? (args["cmd"] as? String), !cmd.isEmpty {
        return clampChars(cmd, maxChars: maxActionDetailChars)
      }
      return compactDictPreview(args, maxChars: 1024)
    }()

    state.seq += 1
    state.actions.append(
      RawAgentAction(
        id: "cp-\(filePrefix)-\(state.seq)",
        date: ts,
        agent: "Copilot",
        category: category,
        tool: name,
        summary: singleLinePreview(cmdOrHeadline, maxChars: maxActionSummaryChars),
        detail: detail,
        note: nil,
        cwd: state.sessionCwd,
        workspacePath: state.sessionCwd,
        workspaceLabel: wsLabel,
        ok: true,
        errorPreview: nil
      )
    )
  }

  // MARK: - Formatting & Discovery Helpers

  private static func discoverProfileHomesForActions(profilesDir: URL) -> [URL] {
    let fm = FileManager.default
    guard
      let entries = try? fm.contentsOfDirectory(
        at: profilesDir,
        includingPropertiesForKeys: [.isDirectoryKey],
        options: [.skipsHiddenFiles]
      )
    else { return [] }
    return entries.compactMap { entry in
      let home = entry.appendingPathComponent("home", isDirectory: true)
      var isDir: ObjCBool = false
      return (fm.fileExists(atPath: home.path, isDirectory: &isDir) && isDir.boolValue) ? home : nil
    }
  }

  private static func recentActionJSONLFiles(
    in root: URL,
    since: Date?,
    limit: Int,
    fileNameFilter: String? = nil
  ) -> [URL] {
    let fm = FileManager.default
    var isDir: ObjCBool = false
    guard fm.fileExists(atPath: root.path, isDirectory: &isDir), isDir.boolValue else { return [] }
    guard
      let enumerator = fm.enumerator(
        at: root,
        includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey],
        options: [.skipsPackageDescendants]
      )
    else { return [] }
    var files: [(url: URL, mtime: Date)] = []
    for case let url as URL in enumerator {
      guard url.pathExtension == "jsonl" else { continue }
      if let fileNameFilter, url.lastPathComponent != fileNameFilter { continue }
      let vals = try? url.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey])
      guard vals?.isRegularFile == true else { continue }
      let mtime = vals?.contentModificationDate ?? .distantPast
      if let since, mtime < since { continue }
      files.append((url, mtime))
    }
    return files.sorted { $0.mtime > $1.mtime }.prefix(limit).map(\.url)
  }

  private static func fallbackWorkspaceName(for file: URL, kind: ActionSourceKind) -> String? {
    guard kind == .claude else { return nil }
    var dir = file.deletingLastPathComponent()
    if dir.lastPathComponent == "subagents" {
      dir = dir.deletingLastPathComponent().deletingLastPathComponent()
    }
    let raw = dir.lastPathComponent
    guard !raw.isEmpty else { return nil }
    return cleanWorkspaceLabel(raw)
  }

  private static func cleanWorkspaceLabel(_ rawPath: String) -> String {
    var name: String
    if rawPath.hasPrefix("/workspace/") {
      let rest = rawPath.dropFirst("/workspace/".count)
      name = String(rest.split(separator: "/", maxSplits: 1).first ?? rest)
    } else {
      name = URL(fileURLWithPath: rawPath).lastPathComponent
    }
    if name.hasPrefix("-workspace-") {
      name = String(name.dropFirst("-workspace-".count))
    }
    // Strip trailing 10-hex hash suffix from hashed workspace mounts (e.g. Time_sentinel_monorepo-f52001293f)
    if let dash = name.lastIndex(of: "-") {
      let suffix = name[name.index(after: dash)...]
      if suffix.count == 10 && suffix.allSatisfy({ $0.isHexDigit }) {
        name = String(name[..<dash])
      }
    }
    return name
  }

  private static func shortenActionPath(_ raw: String) -> String {
    var s = raw
    if s.hasPrefix("/workspace/") {
      let rest = String(s.dropFirst("/workspace/".count))
      if let slash = rest.firstIndex(of: "/") {
        s = String(rest[rest.index(after: slash)...])
      } else {
        s = rest
      }
    }
    let parts = s.split(separator: "/")
    if parts.count > 3 {
      return "…/" + parts.suffix(3).joined(separator: "/")
    }
    return s
  }

  private static func inferGenericToolCategory(_ name: String) -> String {
    let lower = name.lowercased()
    if lower.contains("bash") || lower.contains("shell") || lower.contains("exec_command") || lower.contains("run_command") {
      return "shell"
    }
    if lower.hasPrefix("mcp__") || lower.hasPrefix("mcp_") {
      return "mcp"
    }
    if lower.contains("read") || lower.contains("write") || lower.contains("edit") || lower.contains("patch") || lower.contains("file") {
      return "file"
    }
    if lower.contains("grep") || lower.contains("glob") || lower.contains("search") || lower.contains("find") {
      return "search"
    }
    if lower.contains("web") || lower.contains("fetch") || lower.contains("browser") {
      return "web"
    }
    if lower.contains("agent") || lower.contains("subagent") {
      return "agent"
    }
    return "tool"
  }

  private static func formatMCPActionName(_ raw: String) -> (server: String, display: String) {
    if raw.hasPrefix("mcp__") {
      let rest = String(raw.dropFirst(5))
      if let range = rest.range(of: "__") {
        let server = String(rest[..<range.lowerBound])
        let tool = String(rest[range.upperBound...])
        return (server, "\(server) · \(tool)")
      }
      return ("MCP", rest)
    }
    if raw.hasPrefix("mcp_") {
      let rest = String(raw.dropFirst(4))
      if let sep = rest.firstIndex(of: "_") {
        let server = String(rest[..<sep])
        let tool = String(rest[rest.index(after: sep)...])
        return (server, "\(server) · \(tool)")
      }
      return ("MCP", rest)
    }
    return ("MCP", raw)
  }

  private static func compactGenericHeadline(tool: String, input: [String: Any]) -> String {
    for key in ["command", "cmd", "file_path", "path", "Path", "pattern", "query", "url", "description", "toolSummary"] {
      if let val = input[key] as? String {
        let trimmed = val.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
          return key.lowercased().contains("path") ? shortenActionPath(trimmed) : trimmed
        }
      }
    }
    return tool
  }

  private static func compactDictPreview(_ dict: [String: Any], maxChars: Int) -> String? {
    guard !dict.isEmpty else { return nil }
    var lines: [String] = []
    for key in dict.keys.sorted().prefix(8) {
      guard let val = dict[key] else { continue }
      let rendered: String
      if let s = val as? String {
        rendered = singleLinePreview(s, maxChars: 240)
      } else if let n = val as? NSNumber {
        rendered = n.stringValue
      } else if let arr = val as? [String] {
        rendered = arr.prefix(6).joined(separator: ", ") + (arr.count > 6 ? " …" : "")
      } else if JSONSerialization.isValidJSONObject(val),
        let data = try? JSONSerialization.data(withJSONObject: val),
        let str = String(data: data, encoding: .utf8)
      {
        rendered = singleLinePreview(str, maxChars: 240)
      } else {
        rendered = singleLinePreview(String(describing: val), maxChars: 160)
      }
      lines.append("\(key): \(rendered)")
    }
    guard !lines.isEmpty else { return nil }
    return clampChars(lines.joined(separator: "\n"), maxChars: maxChars)
  }

  private static func extractActionErrorPreview(_ value: Any?) -> String? {
    if let s = value as? String {
      let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
      return trimmed.isEmpty ? nil : singleLinePreview(trimmed, maxChars: maxActionErrorChars)
    }
    if let arr = value as? [[String: Any]] {
      for item in arr {
        if let text = item["text"] as? String {
          let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
          if !trimmed.isEmpty {
            return singleLinePreview(trimmed, maxChars: maxActionErrorChars)
          }
        }
      }
    }
    return nil
  }

  private static func singleLinePreview(_ raw: String, maxChars: Int) -> String {
    let collapsed = raw
      .replacingOccurrences(of: "\r\n", with: " ")
      .replacingOccurrences(of: "\n", with: " ")
      .replacingOccurrences(of: "\t", with: " ")
      .split(separator: " ", omittingEmptySubsequences: true)
      .joined(separator: " ")
    return clampChars(collapsed, maxChars: maxChars)
  }

  private static func clampChars(_ raw: String, maxChars: Int) -> String {
    guard raw.count > maxChars else { return raw }
    return String(raw.prefix(maxChars)) + "…"
  }

  private static func stableShortHash(_ value: String) -> String {
    var h: UInt64 = 14_695_981_039_346_656_037
    for b in value.utf8 {
      h ^= UInt64(b)
      h &*= 1_099_511_628_211
    }
    return String(h, radix: 16)
  }
}
