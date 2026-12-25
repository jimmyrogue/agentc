import AgentIsolation
import Dispatch
import Foundation
import Logging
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

// MARK: - External MCP Server Manager

/// Lazily connects to configured upstream stdio and HTTP MCP servers, exposes
/// their tools under sanitized `<namespace>__<tool>` names, and enforces
/// allow/deny filters and lifecycle cleanup.
final class HostMCPExternalServerManager: Sendable {
  private static let discoveryTimeoutSeconds: TimeInterval = 15
  private static let toolCallTimeoutSeconds: TimeInterval = 180
  private static let failedDiscoveryRetryCooldown: TimeInterval = 30
  fileprivate static let maxDiscoveryPages = 10

  private enum Client: Sendable {
    case stdio(StdioMCPClient)
    case http(HTTPMCPClient)

    func listTools(timeoutSeconds: TimeInterval) async throws -> [JSONValue] {
      switch self {
      case .stdio(let client):
        return try await client.listTools(timeoutSeconds: timeoutSeconds)
      case .http(let client):
        return try await client.listTools(timeoutSeconds: timeoutSeconds)
      }
    }

    func callTool(
      name: String,
      arguments: [String: JSONValue],
      timeoutSeconds: TimeInterval
    ) async throws -> HostMCPToolResult {
      switch self {
      case .stdio(let client):
        return try await client.callTool(
          name: name, arguments: arguments, timeoutSeconds: timeoutSeconds)
      case .http(let client):
        return try await client.callTool(
          name: name, arguments: arguments, timeoutSeconds: timeoutSeconds)
      }
    }

    func shutdown() {
      switch self {
      case .stdio(let client):
        client.shutdown()
      case .http(let client):
        client.shutdown()
      }
    }
  }

  private struct ConfiguredServer: Sendable {
    let server: HostMCPExternalServer
    let packName: String
    let namespace: String
    let client: Client
    let allowedTools: Set<String>
    let deniedTools: Set<String>
  }

  private actor DiscoveryCache {
    private var succeededByIndex: [Int: [HostMCPToolDefinition]] = [:]
    private var failedRetryAfter: [Int: Date] = [:]
    private var orderedTools: [HostMCPToolDefinition] = []
    private var toolsByName: [String: HostMCPToolDefinition] = [:]

    func discoverIfNeeded(
      entries: [ConfiguredServer]
    ) async -> [HostMCPToolDefinition] {
      guard !entries.isEmpty else { return [] }
      let now = Date()
      let pendingIndices = entries.indices.filter { idx in
        if succeededByIndex[idx] != nil { return false }
        if let retryAfter = failedRetryAfter[idx], now < retryAfter { return false }
        return true
      }
      if pendingIndices.isEmpty {
        return orderedTools
      }
      let fetched = await Self.discoverSubset(entries: entries, indices: pendingIndices)
      let completedAt = Date()
      for (idx, outcome) in fetched {
        switch outcome {
        case .success(let tools):
          succeededByIndex[idx] = tools
          failedRetryAfter.removeValue(forKey: idx)
        case .failure:
          failedRetryAfter[idx] = completedAt.addingTimeInterval(
            HostMCPExternalServerManager.failedDiscoveryRetryCooldown
          )
        }
      }
      rebuildMergedCache(entryCount: entries.count)
      return orderedTools
    }

    func resolveTool(
      named fullName: String,
      entries: [ConfiguredServer]
    ) async -> HostMCPToolDefinition? {
      if let cached = toolsByName[fullName] {
        return cached
      }
      _ = await discoverIfNeeded(entries: entries)
      return toolsByName[fullName]
    }

    private func rebuildMergedCache(entryCount: Int) {
      var merged: [HostMCPToolDefinition] = []
      var seenNames: Set<String> = []
      for idx in 0..<entryCount {
        guard let tools = succeededByIndex[idx] else { continue }
        for tool in tools where seenNames.insert(tool.name).inserted {
          merged.append(tool)
        }
      }
      orderedTools = merged
      var map: [String: HostMCPToolDefinition] = [:]
      map.reserveCapacity(merged.count)
      for tool in merged {
        map[tool.name] = tool
      }
      toolsByName = map
    }

    private enum ServerDiscoveryOutcome: Sendable {
      case success([HostMCPToolDefinition])
      case failure
    }

    private static func discoverSubset(
      entries: [ConfiguredServer],
      indices: [Int]
    ) async -> [(Int, ServerDiscoveryOutcome)] {
      await withTaskGroup(
        of: (Int, ServerDiscoveryOutcome).self,
        returning: [(Int, ServerDiscoveryOutcome)].self
      ) { group in
        for index in indices {
          let entry = entries[index]
          group.addTask {
            do {
              let rawTools = try await entry.client.listTools(
                timeoutSeconds: HostMCPExternalServerManager.discoveryTimeoutSeconds)
              let built = HostMCPExternalServerManager.buildToolDefinitions(
                from: rawTools,
                entry: entry
              )
              if built.isEmpty {
                return (index, .failure)
              }
              return (index, .success(built))
            } catch {
              logger.warning(
                "External MCP server '\(entry.packName)' discovery failed: \(error.localizedDescription)"
              )
              return (index, .failure)
            }
          }
        }
        var collected: [(Int, ServerDiscoveryOutcome)] = []
        collected.reserveCapacity(indices.count)
        for await item in group {
          collected.append(item)
        }
        return collected
      }
    }
  }

  private let entries: [ConfiguredServer]
  private let cache = DiscoveryCache()

  init(
    servers: [HostMCPExternalServer],
    workspace: String,
    hostEnvironment: [String: String]
  ) {
    var seenNamespaces: Set<String> = []
    var configured: [ConfiguredServer] = []
    configured.reserveCapacity(servers.count)

    for server in servers where server.effectiveEnabled {
      guard let baseNamespace = Self.sanitizeNamespace(server.name) else {
        logger.warning("Skipping external MCP server with invalid name '\(server.name)'.")
        continue
      }
      let namespace = Self.uniqueNamespace(base: baseNamespace, seen: &seenNamespaces)
      let trimmedName = server.name.trimmingCharacters(in: .whitespacesAndNewlines)
      let packName = trimmedName.isEmpty ? namespace : trimmedName

      let allowed = Set(
        (server.allowedTools ?? [])
          .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
          .filter { !$0.isEmpty }
      )
      let denied = Set(
        (server.deniedTools ?? [])
          .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
          .filter { !$0.isEmpty }
      )

      switch server.transport {
      case .stdio:
        let cmd = server.command?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !cmd.isEmpty, !cmd.contains("\0") else {
          logger.warning("Skipping stdio external MCP server '\(packName)': missing command.")
          continue
        }
        let client = StdioMCPClient(
          server: server,
          namespace: namespace,
          workspace: workspace,
          hostEnvironment: hostEnvironment
        )
        configured.append(
          ConfiguredServer(
            server: server,
            packName: packName,
            namespace: namespace,
            client: .stdio(client),
            allowedTools: allowed,
            deniedTools: denied
          )
        )

      case .http:
        let rawURL = server.url?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        do {
          let validURL = try BrowserCapabilityPack.validateHTTPURL(rawURL)
          let client = HTTPMCPClient(
            url: validURL,
            headers: server.headers ?? [:],
            namespace: namespace
          )
          configured.append(
            ConfiguredServer(
              server: server,
              packName: packName,
              namespace: namespace,
              client: .http(client),
              allowedTools: allowed,
              deniedTools: denied
            )
          )
        } catch {
          logger.warning(
            "Skipping HTTP external MCP server '\(packName)': \(error.localizedDescription)")
        }
      }
    }

    self.entries = configured
  }

  deinit {
    shutdown()
  }

  func discoverTools() async -> [HostMCPToolDefinition] {
    guard !entries.isEmpty else { return [] }
    return await cache.discoverIfNeeded(entries: entries)
  }

  func resolveTool(named fullName: String) async -> HostMCPToolDefinition? {
    guard !entries.isEmpty else { return nil }
    return await cache.resolveTool(named: fullName, entries: entries)
  }

  func shutdown() {
    for entry in entries {
      entry.client.shutdown()
    }
  }

  // MARK: - Helpers

  static func sanitizeNamespace(_ raw: String) -> String? {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return nil }
    var out = ""
    out.reserveCapacity(trimmed.count)
    for ch in trimmed {
      if ch.isASCII && (ch.isLetter || ch.isNumber || ch == "_") {
        out.append(ch)
      } else if ch == "-" || ch == "." || ch == " " {
        out.append("_")
      }
    }
    let cleaned = out.trimmingCharacters(in: CharacterSet(charactersIn: "_"))
    return cleaned.isEmpty ? nil : cleaned
  }

  private static func uniqueNamespace(base: String, seen: inout Set<String>) -> String {
    if seen.insert(base).inserted {
      return base
    }
    var suffix = 2
    while true {
      let candidate = "\(base)_\(suffix)"
      if seen.insert(candidate).inserted {
        return candidate
      }
      suffix += 1
    }
  }

  private static func buildToolDefinitions(
    from rawTools: [JSONValue],
    entry: ConfiguredServer
  ) -> [HostMCPToolDefinition] {
    var result: [HostMCPToolDefinition] = []
    result.reserveCapacity(rawTools.count)

    for raw in rawTools {
      guard let obj = raw.objectValue,
        let upstreamName = obj["name"]?.stringValue?.trimmingCharacters(
          in: .whitespacesAndNewlines),
        !upstreamName.isEmpty
      else { continue }

      if !entry.allowedTools.isEmpty && !entry.allowedTools.contains(upstreamName) {
        continue
      }
      if entry.deniedTools.contains(upstreamName) {
        continue
      }

      let rawDesc = obj["description"]?.stringValue?.trimmingCharacters(
        in: .whitespacesAndNewlines)
      let description =
        (rawDesc?.isEmpty == false) ? rawDesc! : "External tool \(upstreamName)"

      let inputSchema: JSONValue
      if let schemaObj = obj["inputSchema"], schemaObj.objectValue != nil {
        inputSchema = schemaObj
      } else {
        inputSchema = ["type": "object", "properties": [:]]
      }

      let annObj = obj["annotations"]?.objectValue
      let upstreamReadOnly = annObj?["readOnlyHint"]?.boolValue ?? false
      let effectiveReadOnly =
        (entry.server.requireApprovalForAll == true) ? false : upstreamReadOnly
      let destructive = annObj?["destructiveHint"]?.boolValue ?? false
      let idempotent = annObj?["idempotentHint"]?.boolValue ?? false
      let openWorld = annObj?["openWorldHint"]?.boolValue ?? true

      let fullName = "\(entry.namespace)__\(upstreamName)"
      let client = entry.client

      result.append(
        HostMCPToolDefinition(
          packName: entry.packName,
          packDisplayName: entry.packName,
          name: fullName,
          description: description,
          inputSchema: inputSchema,
          annotations: HostMCPToolAnnotation(
            readOnlyHint: effectiveReadOnly,
            destructiveHint: destructive,
            idempotentHint: idempotent,
            openWorldHint: openWorld
          ),
          handler: { _, args in
            try await client.callTool(
              name: upstreamName,
              arguments: args,
              timeoutSeconds: HostMCPExternalServerManager.toolCallTimeoutSeconds
            )
          }
        )
      )
    }

    return result
  }

  static func parseUpstreamToolResult(_ result: JSONValue?) -> HostMCPToolResult {
    guard let obj = result?.objectValue else {
      return .text("")
    }
    let isError = obj["isError"]?.boolValue ?? false
    var items: [HostMCPToolContent] = []

    if let contentArray = obj["content"]?.arrayValue {
      items.reserveCapacity(contentArray.count)
      for rawItem in contentArray {
        guard let itemObj = rawItem.objectValue else { continue }
        let kind = itemObj["type"]?.stringValue ?? ""
        switch kind {
        case "text":
          if let text = itemObj["text"]?.stringValue {
            items.append(.text(text))
          }
        case "image":
          if let base64 = itemObj["data"]?.stringValue {
            let mimeType = itemObj["mimeType"]?.stringValue ?? "image/png"
            if let decoded = Data(base64Encoded: base64, options: .ignoreUnknownCharacters),
              !decoded.isEmpty
            {
              items.append(.image(base64: base64, mimeType: mimeType, rawPNGData: decoded))
            } else {
              items.append(.text("[image \(mimeType)]"))
            }
          }
        default:
          if let text = itemObj["text"]?.stringValue {
            items.append(.text(text))
          } else if let resourceText = itemObj["resource"]?.objectValue?["text"]?.stringValue {
            items.append(.text(resourceText))
          } else {
            items.append(.text(rawItem.compactJSONString))
          }
        }
      }
    }

    if items.isEmpty {
      items.append(.text(isError ? "Upstream tool call failed." : ""))
    }
    return HostMCPToolResult(content: items, isError: isError)
  }

  fileprivate static let initializeParams: JSONValue = [
    "protocolVersion": .string(HostMCPGateway.defaultProtocolVersion),
    "capabilities": [:],
    "clientInfo": [
      "name": .string(HostMCPGateway.serverName),
      "version": .string(HostMCPGateway.serverVersion),
    ],
  ]
}

// MARK: - Stdio Upstream MCP Client

private actor StdioMCPClient {
  private final class ChildLifecycle: Sendable {
    private struct State {
      var runningPID: pid_t?
      var exitedPIDs: Set<pid_t> = []
      var shutDown: Bool = false
      var stderrTail: Data = Data()
    }

    private static let maxStderrBytes = 2048
    private let state = Mutex(State())

    var isShutDown: Bool {
      state.withLock { $0.shutDown }
    }

    func appendStderr(_ chunk: Data) {
      guard !chunk.isEmpty else { return }
      state.withLock { st in
        st.stderrTail.append(chunk)
        if st.stderrTail.count > Self.maxStderrBytes {
          st.stderrTail = Data(st.stderrTail.suffix(Self.maxStderrBytes))
        }
      }
    }

    func clearStderr() {
      state.withLock { $0.stderrTail.removeAll(keepingCapacity: false) }
    }

    func recentStderrSummary() -> String {
      let data = state.withLock { $0.stderrTail }
      return String(decoding: data, as: UTF8.self)
        .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func setRunning(pid: pid_t) {
      state.withLock { st in
        if st.exitedPIDs.contains(pid) {
          st.runningPID = nil
        } else {
          st.runningPID = pid
        }
      }
    }

    func markExited(pid: pid_t) {
      state.withLock { st in
        st.exitedPIDs.insert(pid)
        if st.runningPID == pid {
          st.runningPID = nil
        }
      }
    }

    func isPIDExited(_ pid: pid_t) -> Bool {
      state.withLock { $0.exitedPIDs.contains(pid) }
    }

    func markShutDownAndTakeRunningPID() -> pid_t? {
      state.withLock { st in
        st.shutDown = true
        let pid = st.runningPID
        st.runningPID = nil
        return pid
      }
    }

    func takeRunningPIDForReset() -> pid_t? {
      state.withLock { st in
        let pid = st.runningPID
        st.runningPID = nil
        return pid
      }
    }
  }

  private let server: HostMCPExternalServer
  private let namespace: String
  private let workspace: String
  private let hostEnvironment: [String: String]
  private let ioQueue: DispatchQueue
  private let lifecycle = ChildLifecycle()

  private var process: Process?
  private var stdinPipe: Pipe?
  private var stdoutPipe: Pipe?
  private var stderrPipe: Pipe?
  private var framing = MCPMessageFraming()
  private var initialized = false
  private var nextRequestID = 1

  private var isTurnActive = false
  private var turnWaiters: [CheckedContinuation<Void, Never>] = []

  init(
    server: HostMCPExternalServer,
    namespace: String,
    workspace: String,
    hostEnvironment: [String: String]
  ) {
    self.server = server
    self.namespace = namespace
    self.workspace = workspace
    self.hostEnvironment = hostEnvironment
    self.ioQueue = DispatchQueue(label: "agentc.host-mcp.stdio.\(namespace)")
  }

  deinit {
    shutdown()
  }

  nonisolated func shutdown() {
    guard let pid = lifecycle.markShutDownAndTakeRunningPID() else { return }
    Self.terminateChildProcess(pid: pid, lifecycle: lifecycle)
  }

  func listTools(timeoutSeconds: TimeInterval) async throws -> [JSONValue] {
    await acquireTurn()
    defer { releaseTurn() }

    try await ensureInitialized(timeoutSeconds: timeoutSeconds)

    var allTools: [JSONValue] = []
    var cursor: String? = nil
    for _ in 0..<HostMCPExternalServerManager.maxDiscoveryPages {
      let params: JSONValue =
        if let cursor {
          ["cursor": .string(cursor)]
        } else {
          [:]
        }
      let response = try await sendRequestLocked(
        method: "tools/list",
        params: params,
        timeoutSeconds: timeoutSeconds
      )
      if let err = response.error {
        throw HostMCPToolError.executionFailed(
          "Upstream '\(namespace)' tools/list failed: \(err.message)")
      }
      if let page = response.result?.objectValue?["tools"]?.arrayValue {
        allTools.append(contentsOf: page)
      }
      if let next = response.result?.objectValue?["nextCursor"]?.stringValue, !next.isEmpty {
        cursor = next
      } else {
        break
      }
    }
    return allTools
  }

  func callTool(
    name: String,
    arguments: [String: JSONValue],
    timeoutSeconds: TimeInterval
  ) async throws -> HostMCPToolResult {
    await acquireTurn()
    defer { releaseTurn() }
    // The call may have been cancelled while it waited for its turn.
    try Task.checkCancellation()

    try await ensureInitialized(timeoutSeconds: timeoutSeconds)
    try Task.checkCancellation()

    let response = try await sendRequestLocked(
      method: "tools/call",
      params: [
        "name": .string(name),
        "arguments": .object(arguments),
      ],
      timeoutSeconds: timeoutSeconds,
      stopsWhenCancelled: true
    )
    if let err = response.error {
      return .error(err.message)
    }
    return HostMCPExternalServerManager.parseUpstreamToolResult(response.result)
  }

  // MARK: - Turn Serialization

  private func acquireTurn() async {
    if !isTurnActive {
      isTurnActive = true
      return
    }
    await withCheckedContinuation { continuation in
      turnWaiters.append(continuation)
    }
  }

  private func releaseTurn() {
    if !turnWaiters.isEmpty {
      let next = turnWaiters.removeFirst()
      next.resume()
    } else {
      isTurnActive = false
    }
  }

  // MARK: - Process Lifecycle & JSON-RPC Transport

  private func ensureInitialized(timeoutSeconds: TimeInterval) async throws {
    if lifecycle.isShutDown {
      throw HostMCPToolError.executionFailed("Upstream '\(namespace)' has been shut down.")
    }

    if let existing = process, !existing.isRunning {
      resetProcessLocked()
    }

    if process == nil {
      try startProcessLocked()
    }

    if !initialized {
      let initResp = try await sendRequestLocked(
        method: "initialize",
        params: HostMCPExternalServerManager.initializeParams,
        timeoutSeconds: timeoutSeconds
      )
      if let err = initResp.error {
        resetProcessLocked()
        throw HostMCPToolError.executionFailed(
          "Upstream '\(namespace)' initialize failed: \(err.message)")
      }
      try await sendNotificationLocked(method: "notifications/initialized", params: nil)
      initialized = true
    }
  }

  private func startProcessLocked() throws {
    guard let rawCommand = server.command?.trimmingCharacters(in: .whitespacesAndNewlines),
      !rawCommand.isEmpty
    else {
      throw HostMCPToolError.toolUnavailable("Upstream '\(namespace)' has no command configured.")
    }
    guard let executable = HostCommandResolver.resolve(rawCommand) else {
      throw HostMCPToolError.toolUnavailable("'\(rawCommand)' is not installed.")
    }
    let args = server.arguments ?? []
    guard !args.contains(where: { $0.contains("\0") }) else {
      throw HostMCPToolError.invalidArgument("Upstream arguments must not contain NUL bytes.")
    }

    let proc = Process()
    proc.executableURL = URL(fileURLWithPath: executable)
    proc.arguments = args
    proc.currentDirectoryURL = URL(fileURLWithPath: workspace)

    var env = hostEnvironment
    if let overrides = server.environment {
      for (key, value) in overrides {
        env[key] = value
      }
    }
    // Work around Xcode 27.3 mcpbridge's multi-connection routing bug: unpinned `xcrun mcpbridge`
    // pre-calls `XcodeListWorkspaces` on XcodeService even when invoking `XcodeOpenWorkspace`,
    // failing before the approval gate is reached. Pin `MCP_XCODE_PID` automatically if unset.
    if args.contains("mcpbridge"),
      (env["MCP_XCODE_PID"]?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true),
      let pinnedPID = HostMCPPermissionChecker.resolveRunningXcodeServiceOrAppPID()
    {
      env["MCP_XCODE_PID"] = "\(pinnedPID)"
    }
    proc.environment = env

    let inPipe = Pipe()
    let outPipe = Pipe()
    let errPipe = Pipe()
    proc.standardInput = inPipe
    proc.standardOutput = outPipe
    proc.standardError = errPipe

    let lc = lifecycle
    proc.terminationHandler = { finished in
      lc.markExited(pid: finished.processIdentifier)
    }

    do {
      try proc.run()
    } catch {
      try? inPipe.fileHandleForReading.close()
      try? inPipe.fileHandleForWriting.close()
      try? outPipe.fileHandleForReading.close()
      try? outPipe.fileHandleForWriting.close()
      try? errPipe.fileHandleForReading.close()
      try? errPipe.fileHandleForWriting.close()
      throw HostMCPToolError.executionFailed(
        "Failed to launch '\(rawCommand)': \(error.localizedDescription)")
    }

    // Close child-side ends in parent so EOF propagates cleanly.
    try? inPipe.fileHandleForReading.close()
    try? outPipe.fileHandleForWriting.close()
    try? errPipe.fileHandleForWriting.close()

    #if canImport(Darwin)
      _ = fcntl(inPipe.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
    #endif

    let childPID = proc.processIdentifier
    lifecycle.setRunning(pid: childPID)
    if lifecycle.isShutDown {
      Self.terminateChildProcess(pid: childPID, lifecycle: lifecycle)
      try? inPipe.fileHandleForWriting.close()
      try? outPipe.fileHandleForReading.close()
      try? errPipe.fileHandleForReading.close()
      throw HostMCPToolError.executionFailed("Upstream '\(namespace)' was shut down.")
    }

    // Drain stderr asynchronously so chatty upstream servers cannot stall on a full pipe buffer,
    // keeping a small bounded tail for diagnostics if the process exits unexpectedly.
    lifecycle.clearStderr()
    let errFD = errPipe.fileHandleForReading.fileDescriptor
    let stderrLifecycle = lifecycle
    DispatchQueue(label: "agentc.host-mcp.stdio-err.\(namespace)").async {
      var buf = [UInt8](repeating: 0, count: 4096)
      while true {
        let n = buf.withUnsafeMutableBytes { ptr in
          #if canImport(Darwin)
            Darwin.read(errFD, ptr.baseAddress, ptr.count)
          #elseif canImport(Glibc)
            Glibc.read(errFD, ptr.baseAddress, ptr.count)
          #else
            Musl.read(errFD, ptr.baseAddress, ptr.count)
          #endif
        }
        if n > 0 {
          stderrLifecycle.appendStderr(Data(buf.prefix(n)))
          continue
        }
        if n < 0 && errno == EINTR {
          continue
        }
        break
      }
    }

    self.process = proc
    self.stdinPipe = inPipe
    self.stdoutPipe = outPipe
    self.stderrPipe = errPipe
    self.framing = MCPMessageFraming()
    self.initialized = false
  }

  private func resetProcessLocked() {
    if let pid = lifecycle.takeRunningPIDForReset() {
      Self.terminateChildProcess(pid: pid, lifecycle: lifecycle)
    }
    try? stdinPipe?.fileHandleForWriting.close()
    try? stdoutPipe?.fileHandleForReading.close()
    try? stderrPipe?.fileHandleForReading.close()
    process = nil
    stdinPipe = nil
    stdoutPipe = nil
    stderrPipe = nil
    framing = MCPMessageFraming()
    initialized = false
  }

  private func sendNotificationLocked(method: String, params: JSONValue?) async throws {
    guard let stdinPipe else {
      throw HostMCPToolError.executionFailed("Upstream '\(namespace)' is not connected.")
    }
    let request = JSONRPCRequest(jsonrpc: "2.0", id: nil, method: method, params: params)
    let payload = try Self.encodeNewlineJSON(request)
    let writeFD = stdinPipe.fileHandleForWriting.fileDescriptor
    let queue = ioQueue

    do {
      try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
        queue.async {
          do {
            try Self.writeAll(fd: writeFD, data: payload)
            continuation.resume()
          } catch {
            continuation.resume(throwing: error)
          }
        }
      }
    } catch {
      resetProcessLocked()
      throw error
    }
  }

  private func sendRequestLocked(
    method: String,
    params: JSONValue?,
    timeoutSeconds: TimeInterval,
    stopsWhenCancelled: Bool = false
  ) async throws -> JSONRPCResponse {
    guard let stdinPipe, let stdoutPipe else {
      throw HostMCPToolError.executionFailed("Upstream '\(namespace)' is not connected.")
    }

    let requestNumber = nextRequestID
    let reqID = JSONRPCID.int(requestNumber)
    nextRequestID += 1

    let request = JSONRPCRequest(jsonrpc: "2.0", id: reqID, method: method, params: params)
    let payload = try Self.encodeNewlineJSON(request)
    let writeFD = stdinPipe.fileHandleForWriting.fileDescriptor
    let readFD = stdoutPipe.fileHandleForReading.fileDescriptor
    let initialFraming = framing
    let queue = ioQueue
    let lc = lifecycle
    let serverName = namespace

    let cancelled = CancelFlag()
    let received: (response: JSONRPCResponse?, framing: MCPMessageFraming)
    do {
      received = try await withTaskCancellationHandler {
        try await withCheckedThrowingContinuation {
          (continuation: CheckedContinuation<(JSONRPCResponse?, MCPMessageFraming), Error>) in
          queue.async {
            do {
              try Self.writeAll(fd: writeFD, data: payload)
              var localFraming = initialFraming
              let resp = try Self.readResponse(
                fd: readFD,
                expectedID: reqID,
                framing: &localFraming,
                timeoutSeconds: timeoutSeconds,
                lifecycle: lc,
                serverName: serverName,
                isCancelled: { stopsWhenCancelled && cancelled.isSet }
              )
              continuation.resume(returning: (resp, localFraming))
            } catch {
              continuation.resume(throwing: error)
            }
          }
        }
      } onCancel: {
        cancelled.set()
      }
    } catch {
      resetProcessLocked()
      throw error
    }
    framing = received.framing
    if let response = received.response { return response }
    // Keep the server running: it may hold a browser or another session. If it still answers
    // this request, the next one skips that because the id is different.
    try await sendNotificationLocked(
      method: "notifications/cancelled", params: ["requestId": .int(requestNumber)])
    throw CancellationError()
  }

  private final class CancelFlag: Sendable {
    private let state = Mutex(false)
    var isSet: Bool { state.withLock { $0 } }
    func set() { state.withLock { $0 = true } }
  }

  private static func encodeNewlineJSON(_ request: JSONRPCRequest) throws -> Data {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    var data = try encoder.encode(request)
    data.append(0x0A)
    return data
  }

  private static func writeAll(fd: Int32, data: Data) throws {
    try data.withUnsafeBytes { rawBuf in
      guard let base = rawBuf.baseAddress else { return }
      var written = 0
      while written < rawBuf.count {
        let ptr = base.advanced(by: written)
        let remaining = rawBuf.count - written
        #if canImport(Darwin)
          let n = Darwin.write(fd, ptr, remaining)
        #elseif canImport(Glibc)
          let n = Glibc.write(fd, ptr, remaining)
        #else
          let n = Musl.write(fd, ptr, remaining)
        #endif
        if n > 0 {
          written += n
        } else if n < 0 && errno == EINTR {
          continue
        } else {
          let code = errno
          throw HostMCPToolError.executionFailed(
            "Failed writing to upstream process (errno \(code)).")
        }
      }
    }
  }

  /// Returns nil when `isCancelled` says so before the response arrives.
  private static func readResponse(
    fd: Int32,
    expectedID: JSONRPCID,
    framing: inout MCPMessageFraming,
    timeoutSeconds: TimeInterval,
    lifecycle: ChildLifecycle,
    serverName: String,
    isCancelled: () -> Bool
  ) throws -> JSONRPCResponse? {
    let decoder = JSONDecoder()
    let deadline = Date().addingTimeInterval(timeoutSeconds)
    var rawBuf = [UInt8](repeating: 0, count: 16384)

    func matchResponse(in messages: [MCPFramedMessage]) -> JSONRPCResponse? {
      for msg in messages {
        if let resp = try? decoder.decode(JSONRPCResponse.self, from: msg.payload),
          resp.id == expectedID,
          resp.result != nil || resp.error != nil
        {
          return resp
        }
      }
      return nil
    }

    if let alreadyBuffered = matchResponse(in: try framing.drainMessages()) {
      return alreadyBuffered
    }

    while true {
      if lifecycle.isShutDown {
        throw HostMCPToolError.executionFailed("Upstream '\(serverName)' was shut down.")
      }
      if isCancelled() { return nil }
      let remainingSec = deadline.timeIntervalSinceNow
      if remainingSec <= 0 {
        throw HostMCPToolError.timedOut(
          command: serverName, seconds: max(1, Int(timeoutSeconds.rounded())))
      }

      let pollMs = Int32(min(100, max(10, Int(remainingSec * 1000))))
      var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
      #if canImport(Darwin)
        let rc = Darwin.poll(&pfd, 1, pollMs)
      #elseif canImport(Glibc)
        let rc = Glibc.poll(&pfd, 1, pollMs)
      #else
        let rc = Musl.poll(&pfd, 1, pollMs)
      #endif

      if rc == 0 {
        continue
      }
      if rc < 0 {
        if errno == EINTR { continue }
        throw HostMCPToolError.executionFailed(
          "Upstream '\(serverName)' poll error (errno \(errno)).")
      }

      if pfd.revents & Int16(POLLIN | POLLHUP | POLLERR) != 0 {
        let n = rawBuf.withUnsafeMutableBytes { ptr in
          #if canImport(Darwin)
            Darwin.read(fd, ptr.baseAddress, ptr.count)
          #elseif canImport(Glibc)
            Glibc.read(fd, ptr.baseAddress, ptr.count)
          #else
            Musl.read(fd, ptr.baseAddress, ptr.count)
          #endif
        }
        if n > 0 {
          try framing.append(Data(rawBuf.prefix(n)))
          if let found = matchResponse(in: try framing.drainMessages()) {
            return found
          }
        } else if n == 0 {
          if let found = matchResponse(in: try framing.drainOnEOF()) {
            return found
          }
          let stderrDetail = lifecycle.recentStderrSummary()
          if !stderrDetail.isEmpty {
            throw HostMCPToolError.executionFailed(
              "Upstream '\(serverName)' closed connection before responding: \(stderrDetail)")
          }
          throw HostMCPToolError.executionFailed(
            "Upstream '\(serverName)' closed connection before responding.")
        } else {
          if errno == EINTR { continue }
          throw HostMCPToolError.executionFailed(
            "Upstream '\(serverName)' read error (errno \(errno)).")
        }
      }
    }
  }

  private static func terminateChildProcess(pid: pid_t, lifecycle: ChildLifecycle) {
    guard pid > 1 else { return }
    let selfPgid = getpgrp()
    let childPgid = getpgid(pid)
    let canKillGroup = childPgid > 1 && childPgid == pid && childPgid != selfPgid

    if canKillGroup {
      _ = kill(-childPgid, SIGTERM)
    } else {
      _ = kill(pid, SIGTERM)
    }

    for _ in 0..<25 {
      if lifecycle.isPIDExited(pid) || kill(pid, 0) != 0 {
        return
      }
      usleep(10_000)
    }

    if canKillGroup {
      _ = kill(-childPgid, SIGKILL)
    } else {
      _ = kill(pid, SIGKILL)
    }

    for _ in 0..<15 {
      if lifecycle.isPIDExited(pid) || kill(pid, 0) != 0 {
        return
      }
      usleep(10_000)
    }
  }
}

// MARK: - HTTP Upstream MCP Client

private actor HTTPMCPClient {
  private let url: URL
  private let customHeaders: [String: String]
  private let namespace: String
  private let session: URLSession

  private var sessionID: String?
  private var initialized = false
  private var nextRequestID = 1

  private var isTurnActive = false
  private var turnWaiters: [CheckedContinuation<Void, Never>] = []

  init(url: URL, headers: [String: String], namespace: String) {
    self.url = url
    self.customHeaders = headers
    self.namespace = namespace

    let config = URLSessionConfiguration.ephemeral
    config.httpCookieAcceptPolicy = .never
    config.httpShouldSetCookies = false
    config.timeoutIntervalForRequest = 30
    config.timeoutIntervalForResource = 60
    self.session = URLSession(configuration: config)
  }

  deinit {
    session.invalidateAndCancel()
  }

  nonisolated func shutdown() {
    session.invalidateAndCancel()
  }

  func listTools(timeoutSeconds: TimeInterval) async throws -> [JSONValue] {
    await acquireTurn()
    defer { releaseTurn() }

    try await ensureInitialized(timeoutSeconds: timeoutSeconds)

    var allTools: [JSONValue] = []
    var cursor: String? = nil
    for _ in 0..<HostMCPExternalServerManager.maxDiscoveryPages {
      let params: JSONValue =
        if let cursor {
          ["cursor": .string(cursor)]
        } else {
          [:]
        }
      let response = try await sendRequestLocked(
        method: "tools/list",
        params: params,
        timeoutSeconds: timeoutSeconds
      )
      if let err = response.error {
        throw HostMCPToolError.executionFailed(
          "Upstream '\(namespace)' tools/list failed: \(err.message)")
      }
      if let page = response.result?.objectValue?["tools"]?.arrayValue {
        allTools.append(contentsOf: page)
      }
      if let next = response.result?.objectValue?["nextCursor"]?.stringValue, !next.isEmpty {
        cursor = next
      } else {
        break
      }
    }
    return allTools
  }

  func callTool(
    name: String,
    arguments: [String: JSONValue],
    timeoutSeconds: TimeInterval
  ) async throws -> HostMCPToolResult {
    await acquireTurn()
    defer { releaseTurn() }
    // The call may have been cancelled while it waited for its turn.
    try Task.checkCancellation()

    try await ensureInitialized(timeoutSeconds: timeoutSeconds)
    try Task.checkCancellation()

    let response = try await sendRequestLocked(
      method: "tools/call",
      params: [
        "name": .string(name),
        "arguments": .object(arguments),
      ],
      timeoutSeconds: timeoutSeconds
    )
    if let err = response.error {
      return .error(err.message)
    }
    return HostMCPExternalServerManager.parseUpstreamToolResult(response.result)
  }

  // MARK: - Turn Serialization

  private func acquireTurn() async {
    if !isTurnActive {
      isTurnActive = true
      return
    }
    await withCheckedContinuation { continuation in
      turnWaiters.append(continuation)
    }
  }

  private func releaseTurn() {
    if !turnWaiters.isEmpty {
      let next = turnWaiters.removeFirst()
      next.resume()
    } else {
      isTurnActive = false
    }
  }

  // MARK: - HTTP JSON-RPC + SSE Transport

  private func ensureInitialized(timeoutSeconds: TimeInterval) async throws {
    guard !initialized else { return }

    let initResp = try await sendRequestLocked(
      method: "initialize",
      params: HostMCPExternalServerManager.initializeParams,
      timeoutSeconds: timeoutSeconds
    )
    if let err = initResp.error {
      throw HostMCPToolError.executionFailed(
        "Upstream '\(namespace)' initialize failed: \(err.message)")
    }
    try await sendNotificationLocked(
      method: "notifications/initialized",
      params: nil,
      timeoutSeconds: timeoutSeconds
    )
    initialized = true
  }

  private func sendNotificationLocked(
    method: String,
    params: JSONValue?,
    timeoutSeconds: TimeInterval
  ) async throws {
    let payload = JSONRPCRequest(jsonrpc: "2.0", id: nil, method: method, params: params)
    let request = try buildURLRequest(for: payload, timeoutSeconds: timeoutSeconds)
    let (data, response) = try await session.data(for: request)
    guard let http = response as? HTTPURLResponse else {
      throw HostMCPToolError.executionFailed(
        "Upstream '\(namespace)' returned a non-HTTP response.")
    }
    if let newSessionID = http.value(forHTTPHeaderField: "Mcp-Session-Id"),
      !newSessionID.isEmpty
    {
      sessionID = newSessionID
    }
    guard (200...299).contains(http.statusCode) else {
      let snippet = String(decoding: data.prefix(256), as: UTF8.self)
      throw HostMCPToolError.executionFailed(
        "Upstream '\(namespace)' returned HTTP \(http.statusCode): \(snippet)")
    }
  }

  private func sendRequestLocked(
    method: String,
    params: JSONValue?,
    timeoutSeconds: TimeInterval
  ) async throws -> JSONRPCResponse {
    let reqID = JSONRPCID.int(nextRequestID)
    nextRequestID += 1

    let payload = JSONRPCRequest(jsonrpc: "2.0", id: reqID, method: method, params: params)
    let request = try buildURLRequest(for: payload, timeoutSeconds: timeoutSeconds)
    let (data, response) = try await session.data(for: request)
    guard let http = response as? HTTPURLResponse else {
      throw HostMCPToolError.executionFailed(
        "Upstream '\(namespace)' returned a non-HTTP response.")
    }
    if let newSessionID = http.value(forHTTPHeaderField: "Mcp-Session-Id"),
      !newSessionID.isEmpty
    {
      sessionID = newSessionID
    }
    guard (200...299).contains(http.statusCode) else {
      let snippet = String(decoding: data.prefix(256), as: UTF8.self)
      throw HostMCPToolError.executionFailed(
        "Upstream '\(namespace)' returned HTTP \(http.statusCode): \(snippet)")
    }

    let contentType = (http.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
    return try Self.parseHTTPResponseBody(
      data: data,
      contentType: contentType,
      expectedID: reqID,
      serverName: namespace
    )
  }

  private func buildURLRequest(
    for payload: JSONRPCRequest,
    timeoutSeconds: TimeInterval
  ) throws -> URLRequest {
    var request = URLRequest(url: url)
    request.httpMethod = "POST"
    request.timeoutInterval = timeoutSeconds
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
    for (rawKey, rawVal) in customHeaders {
      let key = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !key.isEmpty,
        !key.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F }),
        !rawVal.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F })
      else { continue }
      request.setValue(rawVal, forHTTPHeaderField: key)
    }
    if let sessionID {
      request.setValue(sessionID, forHTTPHeaderField: "Mcp-Session-Id")
    }

    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    request.httpBody = try encoder.encode(payload)
    return request
  }

  private static func parseHTTPResponseBody(
    data: Data,
    contentType: String,
    expectedID: JSONRPCID,
    serverName: String
  ) throws -> JSONRPCResponse {
    let decoder = JSONDecoder()

    if contentType.contains("text/event-stream") || looksLikeSSE(data) {
      if let sseResp = parseSSEResponse(data: data, expectedID: expectedID, decoder: decoder) {
        return sseResp
      }
      throw HostMCPToolError.executionFailed(
        "Upstream '\(serverName)' SSE stream did not contain a JSON-RPC response.")
    }

    if let single = try? decoder.decode(JSONRPCResponse.self, from: data) {
      return single
    }
    if let batch = try? decoder.decode([JSONRPCResponse].self, from: data),
      let matched = batch.first(where: { $0.id == expectedID }) ?? batch.first
    {
      return matched
    }
    if let sseResp = parseSSEResponse(data: data, expectedID: expectedID, decoder: decoder) {
      return sseResp
    }
    throw HostMCPToolError.executionFailed(
      "Upstream '\(serverName)' returned an unreadable JSON-RPC response.")
  }

  private static func looksLikeSSE(_ data: Data) -> Bool {
    let prefix = String(decoding: data.prefix(32), as: UTF8.self)
      .trimmingCharacters(in: .whitespacesAndNewlines)
    return prefix.hasPrefix("data:") || prefix.hasPrefix("event:") || prefix.hasPrefix(":")
  }

  private static func parseSSEResponse(
    data: Data,
    expectedID: JSONRPCID,
    decoder: JSONDecoder
  ) -> JSONRPCResponse? {
    let normalized = String(decoding: data, as: UTF8.self)
      .replacingOccurrences(of: "\r\n", with: "\n")
      .replacingOccurrences(of: "\r", with: "\n")
    let rawEvents = normalized.components(separatedBy: "\n\n")

    var fallback: JSONRPCResponse?
    for block in rawEvents {
      var dataLines: [String] = []
      for line in block.split(separator: "\n", omittingEmptySubsequences: false) {
        guard line.hasPrefix("data:") else { continue }
        var payload = line.dropFirst(5)
        if payload.first == " " {
          payload = payload.dropFirst()
        }
        dataLines.append(String(payload))
      }
      guard !dataLines.isEmpty else { continue }
      let joined = dataLines.joined(separator: "\n")
      guard let jsonData = joined.data(using: .utf8) else { continue }
      if let resp = try? decoder.decode(JSONRPCResponse.self, from: jsonData) {
        if resp.id == expectedID {
          return resp
        }
        if fallback == nil {
          fallback = resp
        }
      }
    }
    return fallback
  }
}
