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
  let agent: String
  let category: String
  let tool: String
  let summary: String
  let detail: String?
  let note: String?
  let cwd: String?
  let workspace: String?
  let ok: Bool
  let errorPreview: String?
}

private enum ActionJSONValue: Decodable, Sendable {
  case string(String)
  case int(Int)
  case double(Double)
  case bool(Bool)
  case array([ActionJSONValue])
  case object([String: ActionJSONValue])
  case null

  init(from decoder: Decoder) throws {
    let c = try decoder.singleValueContainer()
    if c.decodeNil() {
      self = .null
    } else if let b = try? c.decode(Bool.self) {
      self = .bool(b)
    } else if let i = try? c.decode(Int.self) {
      self = .int(i)
    } else if let d = try? c.decode(Double.self) {
      self = .double(d)
    } else if let s = try? c.decode(String.self) {
      self = .string(s)
    } else if let arr = try? c.decode([ActionJSONValue].self) {
      self = .array(arr)
    } else if let obj = try? c.decode([String: ActionJSONValue].self) {
      self = .object(obj)
    } else {
      self = .null
    }
  }

  var stringValue: String? {
    if case .string(let s) = self { return s }
    return nil
  }

  var intValue: Int? {
    switch self {
    case .int(let i): return i
    case .double(let d): return Int(d)
    case .string(let s): return Int(s)
    default: return nil
    }
  }

  var stringArrayValue: [String]? {
    guard case .array(let items) = self else { return nil }
    let strs = items.compactMap(\.stringValue)
    return strs.count == items.count ? strs : nil
  }

  var objectValue: [String: ActionJSONValue]? {
    if case .object(let d) = self { return d }
    return nil
  }

  func compactString() -> String {
    switch self {
    case .string(let s):
      return s
    case .int(let i):
      return String(i)
    case .double(let d):
      return String(d)
    case .bool(let b):
      return b ? "true" : "false"
    case .null:
      return "null"
    case .array(let items):
      if let strs = stringArrayValue {
        return strs.prefix(6).joined(separator: ", ") + (strs.count > 6 ? " …" : "")
      }
      return "[" + items.prefix(6).map { $0.compactString() }.joined(separator: ", ") + "]"
    case .object(let dict):
      let pairs = dict.keys.sorted().prefix(6).compactMap { k -> String? in
        guard let v = dict[k] else { return nil }
        return "\(k):\(v.compactString())"
      }
      return "{" + pairs.joined(separator: ", ") + "}"
    }
  }
}

private struct ClaudeActionBlockDTO: Decodable {
  let type: String?
  let id: String?
  let name: String?
  let input: [String: ActionJSONValue]?
  let tool_use_id: String?
  let is_error: Bool?
  let content: ActionJSONValue?
}

private enum ClaudeActionContentDTO: Decodable {
  case blocks([ClaudeActionBlockDTO])
  case other

  init(from decoder: Decoder) throws {
    let c = try decoder.singleValueContainer()
    if let arr = try? c.decode([ClaudeActionBlockDTO].self) {
      self = .blocks(arr)
    } else {
      self = .other
    }
  }
}

private struct ClaudeActionMessageDTO: Decodable {
  let content: ClaudeActionContentDTO?
}

private struct ClaudeActionLineDTO: Decodable {
  let timestamp: String?
  let cwd: String?
  let type: String?
  let message: ClaudeActionMessageDTO?
}

private struct CodexActionPayloadDTO: Decodable {
  let cwd: String?
  let type: String?
  let name: String?
  let call_id: String?
  let arguments: ActionJSONValue?
  let input: ActionJSONValue?
  let output: String?
}

private struct CodexActionLineDTO: Decodable {
  let timestamp: String?
  let type: String?
  let payload: CodexActionPayloadDTO?
}

private struct AntigravityActionCallDTO: Decodable {
  let name: String?
  let args: [String: ActionJSONValue]?
}

private struct AntigravityActionLineDTO: Decodable {
  let created_at: String?
  let type: String?
  let content: String?
  let tool_calls: [AntigravityActionCallDTO]?
}

private struct CopilotActionDataDTO: Decodable {
  let cwd: String?
  let toolName: String?
  let name: String?
  let arguments: [String: ActionJSONValue]?
  let input: [String: ActionJSONValue]?
}

private struct CopilotActionLineDTO: Decodable {
  let timestamp: String?
  let created_at: String?
  let type: String?
  let cwd: String?
  let toolName: String?
  let name: String?
  let arguments: [String: ActionJSONValue]?
  let input: [String: ActionJSONValue]?
  let data: CopilotActionDataDTO?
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
    var inode: UInt64
    var fileSize: UInt64
    var modifiedAtNs: Int64
    var byteOffset: UInt64
    var sessionCwd: String?
    var seq: Int
    var seenCallIds: Set<String> = []
    var callIdToActionId: [String: String]
    var actions: [RawAgentAction]
  }

  private static let actionFileCache = Mutex<[String: IncrementalActionFileState]>([:])

  static func invalidateActionFileCache() {
    actionFileCache.withLock { $0.removeAll() }
  }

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

    let decoder = JSONDecoder()
    var allRaw: [RawAgentAction] = []
    let sources: [([URL], ActionSourceKind)] = [
      (claudeFiles, .claude),
      (codexFiles, .codex),
      (agyFiles, .antigravity),
      (copilotFiles, .copilot),
    ]

    for (files, kind) in sources {
      for file in files {
        let items = syncFileActions(file: file, kind: kind, decoder: decoder)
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
        timestamp: FastISO8601.formatBasic(raw.date),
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

  private static func syncFileActions(
    file: URL,
    kind: ActionSourceKind,
    decoder: JSONDecoder
  ) -> [RawAgentAction] {
    let key = file.path
    guard let info = fileStatInfo(at: key) else { return [] }

    if let cached = actionFileCache.withLock({ $0[key] }),
      cached.inode == info.inode && cached.fileSize == info.size && cached.modifiedAtNs == info.mtimeNs
    {
      return cached.actions
    }

    let existing = actionFileCache.withLock { $0[key] }
    var state: IncrementalActionFileState
    let readStartOffset: UInt64
    let dropFirstPartialLine: Bool

    if let existing,
      existing.inode == info.inode,
      info.size >= existing.byteOffset,
      (info.size - existing.byteOffset) <= UInt64(maxActionIncrementalReadBytes)
    {
      state = existing
      readStartOffset = existing.byteOffset
      dropFirstPartialLine = false
    } else {
      let start = info.size > UInt64(maxActionTailBytesPerFile)
        ? info.size - UInt64(maxActionTailBytesPerFile)
        : 0
      state = IncrementalActionFileState(
        inode: info.inode,
        fileSize: info.size,
        modifiedAtNs: info.mtimeNs,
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
      state.fileSize = info.size
      state.modifiedAtNs = info.mtimeNs
      storeActionFileState(key: key, state: state)
      return state.actions
    }

    let endIdx: Data.Index
    if chunk.last == 0x0A || chunkEndsWithCompleteJSONObject(chunk) {
      endIdx = chunk.endIndex
    } else if let lastNewline = chunk.lastIndex(of: 0x0A) {
      endIdx = chunk.index(after: lastNewline)
    } else {
      state.fileSize = info.size
      state.modifiedAtNs = info.mtimeNs
      storeActionFileState(key: key, state: state)
      return state.actions
    }

    let consumedBytes = chunk.distance(from: chunk.startIndex, to: endIdx)
    var cursor = chunk.startIndex
    if dropFirstPartialLine {
      if let firstNL = chunk[cursor..<endIdx].firstIndex(of: 0x0A), chunk.index(after: firstNL) < endIdx {
        cursor = chunk.index(after: firstNL)
      } else {
        state.byteOffset = readStartOffset + UInt64(consumedBytes)
        state.fileSize = info.size
        state.modifiedAtNs = info.mtimeNs
        storeActionFileState(key: key, state: state)
        return state.actions
      }
    }

    let fallbackDate = Date(timeIntervalSince1970: info.mtimeSec)
    let fileKeyPrefix = stableShortHash(key)
    let fallbackWorkspace = fallbackWorkspaceName(for: file, kind: kind)

    while cursor < endIdx {
      let lineEnd = chunk[cursor..<endIdx].firstIndex(of: 0x0A) ?? endIdx
      if lineEnd > cursor {
        let lineSlice = chunk[cursor..<lineEnd]
        switch kind {
        case .claude:
          ingestClaudeActionLine(
            lineData: lineSlice,
            filePrefix: fileKeyPrefix,
            fallbackDate: fallbackDate,
            fallbackWorkspace: fallbackWorkspace,
            decoder: decoder,
            state: &state
          )
        case .codex:
          ingestCodexActionLine(
            lineData: lineSlice,
            filePrefix: fileKeyPrefix,
            fallbackDate: fallbackDate,
            fallbackWorkspace: fallbackWorkspace,
            decoder: decoder,
            state: &state
          )
        case .antigravity:
          ingestAntigravityActionLine(
            lineData: lineSlice,
            filePrefix: fileKeyPrefix,
            fallbackDate: fallbackDate,
            fallbackWorkspace: fallbackWorkspace,
            decoder: decoder,
            state: &state
          )
        case .copilot:
          ingestCopilotActionLine(
            lineData: lineSlice,
            filePrefix: fileKeyPrefix,
            fallbackDate: fallbackDate,
            fallbackWorkspace: fallbackWorkspace,
            decoder: decoder,
            state: &state
          )
        }
      }
      cursor = lineEnd < endIdx ? chunk.index(after: lineEnd) : endIdx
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
    state.fileSize = info.size
    state.modifiedAtNs = info.mtimeNs
    storeActionFileState(key: key, state: state)
    return state.actions
  }

  private static func storeActionFileState(key: String, state: IncrementalActionFileState) {
    actionFileCache.withLock { cache in
      if cache.count > 160 {
        let sortedKeys = cache.sorted { $0.value.modifiedAtNs < $1.value.modifiedAtNs }.map(\.key)
        for oldKey in sortedKeys.prefix(40) {
          cache.removeValue(forKey: oldKey)
        }
      }
      cache[key] = state
    }
  }

  private static func ingestClaudeActionLine(
    lineData: Data.SubSequence,
    filePrefix: String,
    fallbackDate: Date,
    fallbackWorkspace: String?,
    decoder: JSONDecoder,
    state: inout IncrementalActionFileState
  ) {
    guard let dto = try? decoder.decode(ClaudeActionLineDTO.self, from: Data(lineData)) else {
      return
    }
    if let cwd = dto.cwd, !cwd.isEmpty {
      state.sessionCwd = cwd
    }
    if let lineType = dto.type, lineType != "assistant" && lineType != "user" {
      return
    }
    guard case .blocks(let content) = dto.message?.content else { return }
    let ts = FastISO8601.parse(dto.timestamp) ?? fallbackDate
    let cwd = dto.cwd ?? state.sessionCwd
    let wsLabel = cwd.map(cleanWorkspaceLabel) ?? fallbackWorkspace

    for block in content {
      guard let blockType = block.type else { continue }
      if blockType == "tool_use", let name = block.name, !name.isEmpty {
        let callId = block.id
        if let callId, !callId.isEmpty, !state.seenCallIds.insert(callId).inserted {
          continue
        }
        let input = block.input ?? [:]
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
        block.is_error == true,
        let toolUseId = block.tool_use_id,
        let actionId = state.callIdToActionId[toolUseId],
        let idx = state.actions.lastIndex(where: { $0.id == actionId })
      {
        state.actions[idx].ok = false
        state.actions[idx].errorPreview = extractActionErrorPreview(block.content)
      }
    }
  }

  private static func extractClaudeTool(
    name: String,
    input: [String: ActionJSONValue]
  ) -> (category: String, tool: String, summary: String, detail: String?, note: String?) {
    if name == "Bash" {
      let cmd = input["command"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
      let desc = input["description"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)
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
      let fp = input["file_path"]?.stringValue ?? input["path"]?.stringValue ?? ""
      if fp.contains("/skills/") && fp.contains("SKILL.md") {
        let parts = fp.split(separator: "/")
        let skillName = parts.firstIndex(of: "skills")
          .flatMap { parts.indices.contains($0 + 1) ? String(parts[$0 + 1]) : nil } ?? "skill"
        return ("skill", "Skill", skillName, clampChars(fp, maxChars: maxActionDetailChars), "SKILL.md")
      }
      var rangeHint: String? = nil
      if let offset = input["offset"]?.intValue {
        if let limit = input["limit"]?.intValue {
          rangeHint = "L\(offset)-\(offset + max(0, limit - 1))"
        } else {
          rangeHint = "L\(offset)+"
        }
      }
      let short = fp.isEmpty ? "Read" : shortenActionPath(fp)
      let summary = rangeHint.map { "\(short) (\($0))" } ?? short
      return (
        "file",
        "Read",
        singleLinePreview(summary, maxChars: maxActionSummaryChars),
        fp.isEmpty ? nil : clampChars(fp, maxChars: maxActionDetailChars),
        nil
      )
    }

    if name == "Edit" || name == "MultiEdit" || name == "Write" || name == "NotebookEdit" {
      let fp = input["file_path"]?.stringValue
        ?? input["notebook_path"]?.stringValue
        ?? input["path"]?.stringValue
        ?? ""
      let short = fp.isEmpty ? name : shortenActionPath(fp)
      var detailParts: [String] = []
      if !fp.isEmpty { detailParts.append(fp) }
      if let oldStr = input["old_string"]?.stringValue, let newStr = input["new_string"]?.stringValue {
        let oldLines = oldStr.split(separator: "\n", omittingEmptySubsequences: false).count
        let newLines = newStr.split(separator: "\n", omittingEmptySubsequences: false).count
        detailParts.append("-\(oldLines) / +\(newLines) lines")
      } else if let content = input["content"]?.stringValue {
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
      let pattern = input["pattern"]?.stringValue ?? ""
      let path = input["path"]?.stringValue ?? ""
      let glob = input["glob"]?.stringValue ?? ""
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
      let target = input["url"]?.stringValue ?? input["query"]?.stringValue ?? name
      let prompt = input["prompt"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)
      return (
        "web",
        name,
        singleLinePreview(target, maxChars: maxActionSummaryChars),
        clampChars(target, maxChars: maxActionDetailChars),
        prompt.flatMap { $0.isEmpty ? nil : singleLinePreview($0, maxChars: maxActionNoteChars) }
      )
    }

    if name == "Agent" || name == "Task" {
      let desc = input["description"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)
      let subType = input["subagent_type"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)
      let prompt = input["prompt"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)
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
      let skillName = input["skill"]?.stringValue ?? name
      let args = input["args"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)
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
    lineData: Data.SubSequence,
    filePrefix: String,
    fallbackDate: Date,
    fallbackWorkspace: String?,
    decoder: JSONDecoder,
    state: inout IncrementalActionFileState
  ) {
    guard let dto = try? decoder.decode(CodexActionLineDTO.self, from: Data(lineData)) else {
      return
    }
    let ts = FastISO8601.parse(dto.timestamp) ?? fallbackDate
    let topType = dto.type ?? ""
    guard let payload = dto.payload else { return }

    if topType == "session_meta", let cwd = payload.cwd, !cwd.isEmpty {
      state.sessionCwd = cwd
      return
    }
    guard topType == "response_item" else { return }
    let itemType = payload.type ?? ""
    let wsLabel = state.sessionCwd.map(cleanWorkspaceLabel) ?? fallbackWorkspace

    if (itemType == "function_call" || itemType == "custom_tool_call"),
      let name = payload.name, !name.isEmpty
    {
      let callId = payload.call_id
      if let callId, !callId.isEmpty, !state.seenCallIds.insert(callId).inserted {
        return
      }
      let rawArgsStr = payload.arguments?.stringValue ?? payload.input?.stringValue
      let argsDict: [String: ActionJSONValue] = {
        if let d = payload.arguments?.objectValue { return d }
        if let s = rawArgsStr,
          let d = try? decoder.decode([String: ActionJSONValue].self, from: Data(s.utf8))
        {
          return d
        }
        return [:]
      }()

      let extracted = extractCodexTool(name: name, args: argsDict, rawInput: rawArgsStr)
      let cwd = argsDict["workdir"]?.stringValue ?? argsDict["cwd"]?.stringValue ?? state.sessionCwd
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
      let callId = payload.call_id,
      let actionId = state.callIdToActionId[callId],
      let idx = state.actions.lastIndex(where: { $0.id == actionId }),
      let output = payload.output
    {
      if let err = detectCodexFailure(output, decoder: decoder) {
        state.actions[idx].ok = false
        state.actions[idx].errorPreview = err
      }
    }
  }

  private static func extractCodexTool(
    name: String,
    args: [String: ActionJSONValue],
    rawInput: String?
  ) -> (category: String, tool: String, summary: String, detail: String?, note: String?) {
    let lower = name.lowercased()
    if lower == "exec_command" || lower == "shell_command" || lower == "shell" || lower == "local_shell" {
      let cmd: String = {
        if let s = args["cmd"]?.stringValue, !s.isEmpty { return s }
        if let s = args["command"]?.stringValue, !s.isEmpty { return s }
        if let arr = args["command"]?.stringArrayValue, !arr.isEmpty { return arr.joined(separator: " ") }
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
      let patchText = args["patch"]?.stringValue ?? args["input"]?.stringValue ?? rawInput ?? ""
      var files: [String] = []
      for line in patchText.split(separator: "\n") {
        for prefix in ["*** Update File: ", "*** Add File: ", "*** Delete File: "] {
          if line.hasPrefix(prefix) {
            files.append(shortenActionPath(String(line.dropFirst(prefix.count))))
          }
        }
      }
      let summary = files.isEmpty
        ? "apply_patch"
        : files.prefix(3).joined(separator: ", ") + (files.count > 3 ? " (+\(files.count - 3))" : "")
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

  private struct CodexExitEnvelopeDTO: Decodable {
    struct Meta: Decodable { let exit_code: Int? }
    let metadata: Meta?
    let output: String?
  }

  private static func detectCodexFailure(_ output: String, decoder: JSONDecoder) -> String? {
    if let range = output.range(of: "Process exited with code ") {
      let rest = output[range.upperBound...]
      let digits = rest.prefix { $0.isNumber || $0 == "-" }
      if let code = Int(digits), code != 0 {
        return singleLinePreview("Exit \(code) · \(output)", maxChars: maxActionErrorChars)
      }
    }
    if output.contains("\"exit_code\":"),
      let env = try? decoder.decode(CodexExitEnvelopeDTO.self, from: Data(output.utf8)),
      let code = env.metadata?.exit_code, code != 0
    {
      let body = env.output ?? ""
      return singleLinePreview("Exit \(code) · \(body)", maxChars: maxActionErrorChars)
    }
    return nil
  }

  private static func ingestAntigravityActionLine(
    lineData: Data.SubSequence,
    filePrefix: String,
    fallbackDate: Date,
    fallbackWorkspace: String?,
    decoder: JSONDecoder,
    state: inout IncrementalActionFileState
  ) {
    guard let dto = try? decoder.decode(AntigravityActionLineDTO.self, from: Data(lineData)) else {
      return
    }
    if state.sessionCwd == nil, let content = dto.content,
      let range = content.range(of: "/workspace/")
    {
      let tail = content[range.lowerBound...]
      let end = tail.firstIndex(where: { $0.isWhitespace || $0 == "\"" || $0 == "'" || $0 == "<" }) ?? tail.endIndex
      state.sessionCwd = String(tail[..<end])
    }

    guard dto.type == "PLANNER_RESPONSE", let calls = dto.tool_calls else { return }

    let ts = FastISO8601.parse(dto.created_at) ?? fallbackDate
    let wsLabel = state.sessionCwd.map(cleanWorkspaceLabel) ?? fallbackWorkspace

    for call in calls {
      guard let name = call.name, !name.isEmpty else { continue }
      let args = call.args ?? [:]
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
    args: [String: ActionJSONValue]
  ) -> (category: String, tool: String, summary: String, detail: String?, note: String?) {
    if name == "run_command" {
      let cmd = args["CommandLine"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? name
      let summaryNote = args["toolSummary"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)
      return (
        "shell",
        "run_command",
        singleLinePreview(cmd, maxChars: maxActionSummaryChars),
        clampChars(cmd, maxChars: maxActionDetailChars),
        summaryNote
      )
    }
    if name == "read_file" || name == "write_file" || name == "edit_file" {
      let path = args["Path"]?.stringValue ?? ""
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
      let q = args["query"]?.stringValue ?? name
      return ("web", name, singleLinePreview(q, maxChars: maxActionSummaryChars), clampChars(q, maxChars: maxActionDetailChars), nil)
    }
    if name == "invoke_subagent" {
      let role = args["Role"]?.stringValue ?? args["TypeName"]?.stringValue ?? name
      let prompt = args["Prompt"]?.stringValue
      return (
        "agent",
        name,
        singleLinePreview(role, maxChars: maxActionSummaryChars),
        prompt.map { clampChars($0, maxChars: 1024) },
        args["TypeName"]?.stringValue
      )
    }
    if name.hasPrefix("mcp_") || name == "call_mcp_tool" {
      let display: String
      let server: String
      if name == "call_mcp_tool",
        let s = args["ServerName"]?.stringValue,
        let t = args["ToolName"]?.stringValue
      {
        server = s
        display = "\(s) · \(t)"
      } else {
        let f = formatMCPActionName(name)
        server = f.server
        display = f.display
      }
      return (
        "mcp",
        server,
        singleLinePreview(display, maxChars: maxActionSummaryChars),
        compactDictPreview(args, maxChars: 1024),
        args["toolSummary"]?.stringValue
      )
    }
    let category = inferGenericToolCategory(name)
    let headline = compactGenericHeadline(tool: name, input: args)
    return (category, name, singleLinePreview(headline, maxChars: maxActionSummaryChars), compactDictPreview(args, maxChars: 1024), nil)
  }

  private static func ingestCopilotActionLine(
    lineData: Data.SubSequence,
    filePrefix: String,
    fallbackDate: Date,
    fallbackWorkspace: String?,
    decoder: JSONDecoder,
    state: inout IncrementalActionFileState
  ) {
    guard let dto = try? decoder.decode(CopilotActionLineDTO.self, from: Data(lineData)) else {
      return
    }
    if state.sessionCwd == nil, let cwd = dto.data?.cwd ?? dto.cwd, !cwd.isEmpty {
      state.sessionCwd = cwd
    }
    let eventType = (dto.type ?? "").lowercased()
    guard eventType.contains("tool")
      && (eventType.contains("call") || eventType.contains("start") || eventType.contains("execution")),
      let name = (dto.data?.toolName ?? dto.data?.name ?? dto.toolName ?? dto.name),
      !name.isEmpty
    else { return }

    let ts = FastISO8601.parse(dto.timestamp ?? dto.created_at) ?? fallbackDate
    let wsLabel = state.sessionCwd.map(cleanWorkspaceLabel) ?? fallbackWorkspace
    let args = dto.data?.arguments ?? dto.data?.input ?? dto.arguments ?? dto.input ?? [:]
    let category = inferGenericToolCategory(name)
    let cmdOrHeadline: String = {
      if category == "shell",
        let cmd = args["command"]?.stringValue ?? args["cmd"]?.stringValue,
        !cmd.isEmpty
      {
        return cmd
      }
      return compactGenericHeadline(tool: name, input: args)
    }()
    let detail: String? = {
      if category == "shell",
        let cmd = args["command"]?.stringValue ?? args["cmd"]?.stringValue,
        !cmd.isEmpty
      {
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
    scanRecentJSONLFilesFast(
      rootPath: root.path,
      sinceSec: since?.timeIntervalSince1970,
      limit: limit,
      fileNameFilter: fileNameFilter
    ).map { URL(fileURLWithPath: $0.path) }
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

  private static func compactGenericHeadline(tool: String, input: [String: ActionJSONValue]) -> String {
    for key in ["command", "cmd", "file_path", "path", "Path", "pattern", "query", "url", "description", "toolSummary"] {
      if let val = input[key]?.stringValue {
        let trimmed = val.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
          return key.lowercased().contains("path") ? shortenActionPath(trimmed) : trimmed
        }
      }
    }
    return tool
  }

  private static func compactDictPreview(_ dict: [String: ActionJSONValue], maxChars: Int) -> String? {
    guard !dict.isEmpty else { return nil }
    var lines: [String] = []
    for key in dict.keys.sorted().prefix(8) {
      guard let val = dict[key] else { continue }
      let rendered = singleLinePreview(val.compactString(), maxChars: 240)
      lines.append("\(key): \(rendered)")
    }
    guard !lines.isEmpty else { return nil }
    return clampChars(lines.joined(separator: "\n"), maxChars: maxChars)
  }

  private static func extractActionErrorPreview(_ value: ActionJSONValue?) -> String? {
    guard let value else { return nil }
    switch value {
    case .string(let s):
      let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
      return trimmed.isEmpty ? nil : singleLinePreview(trimmed, maxChars: maxActionErrorChars)
    case .array(let arr):
      for item in arr {
        if let text = item.objectValue?["text"]?.stringValue {
          let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
          if !trimmed.isEmpty {
            return singleLinePreview(trimmed, maxChars: maxActionErrorChars)
          }
        }
      }
      return nil
    default:
      return nil
    }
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
