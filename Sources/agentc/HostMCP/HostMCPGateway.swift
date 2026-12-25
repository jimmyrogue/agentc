import AgentIsolation
import Dispatch
import Foundation
import Synchronization

#if canImport(Darwin)
  import Darwin
#elseif canImport(Glibc)
  import Glibc
#elseif canImport(Musl)
  import Musl
#endif

// MARK: - Domain Types

struct HostMCPToolAnnotation: Codable, Sendable, Equatable {
  let readOnlyHint: Bool
  let destructiveHint: Bool
  let idempotentHint: Bool
  let openWorldHint: Bool

  init(
    readOnlyHint: Bool,
    destructiveHint: Bool = false,
    idempotentHint: Bool = false,
    openWorldHint: Bool = false
  ) {
    self.readOnlyHint = readOnlyHint
    self.destructiveHint = destructiveHint
    self.idempotentHint = idempotentHint
    self.openWorldHint = openWorldHint
  }

  var jsonValue: JSONValue {
    .object([
      "readOnlyHint": .bool(readOnlyHint),
      "destructiveHint": .bool(destructiveHint),
      "idempotentHint": .bool(idempotentHint),
      "openWorldHint": .bool(openWorldHint),
    ])
  }
}

enum HostMCPToolContent: Sendable {
  case text(String)
  case image(base64: String, mimeType: String, rawPNGData: Data)
}

struct HostMCPToolResult: Sendable {
  let content: [HostMCPToolContent]
  let isError: Bool
  let summary: String?

  init(content: [HostMCPToolContent], isError: Bool = false, summary: String? = nil) {
    self.content = content
    self.isError = isError
    self.summary = summary
  }

  static func text(_ value: String, isError: Bool = false, summary: String? = nil)
    -> HostMCPToolResult
  {
    HostMCPToolResult(content: [.text(value)], isError: isError, summary: summary)
  }

  static func error(_ message: String) -> HostMCPToolResult {
    HostMCPToolResult(content: [.text(message)], isError: true, summary: message)
  }
}

struct HostMCPToolDefinition: Sendable {
  let packName: String
  let packDisplayName: String
  let name: String
  let description: String
  let inputSchema: JSONValue
  let annotations: HostMCPToolAnnotation
  let handler: @Sendable (HostMCPToolContext, [String: JSONValue]) async throws -> HostMCPToolResult

  init(
    packName: String,
    packDisplayName: String,
    name: String,
    description: String,
    inputSchema: JSONValue,
    annotations: HostMCPToolAnnotation,
    handler:
      @escaping @Sendable (HostMCPToolContext, [String: JSONValue]) async throws
      -> HostMCPToolResult
  ) {
    self.packName = packName
    self.packDisplayName = packDisplayName
    self.name = name
    self.description = description
    self.inputSchema = inputSchema
    self.annotations = annotations
    self.handler = handler
  }

  init(
    pack: HostMCPPack,
    name: String,
    description: String,
    inputSchema: JSONValue,
    annotations: HostMCPToolAnnotation,
    handler:
      @escaping @Sendable (HostMCPToolContext, [String: JSONValue]) async throws
      -> HostMCPToolResult
  ) {
    self.init(
      packName: pack.rawValue,
      packDisplayName: pack.displayName,
      name: name,
      description: description,
      inputSchema: inputSchema,
      annotations: annotations,
      handler: handler
    )
  }
}

enum HostMCPToolError: Error, LocalizedError, Sendable {
  case invalidArgument(String)
  case pathOutOfWorkspace(String)
  case toolUnavailable(String)
  case processFailed(command: String, exitCode: Int32, stderr: String)
  case timedOut(command: String, seconds: Int)
  case executionFailed(String)

  var errorDescription: String? {
    switch self {
    case .invalidArgument(let msg): return "Invalid argument: \(msg)"
    case .pathOutOfWorkspace(let msg): return "Path rejected: \(msg)"
    case .toolUnavailable(let msg): return "Tool unavailable: \(msg)"
    case .processFailed(let cmd, let code, let stderr):
      let detail = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
      return detail.isEmpty
        ? "Command '\(cmd)' failed with exit code \(code)."
        : "Command '\(cmd)' failed (exit \(code)): \(detail)"
    case .timedOut(let cmd, let seconds):
      return "Command '\(cmd)' timed out after \(seconds)s."
    case .executionFailed(let msg): return msg
    }
  }
}

struct HostMCPApprovalContext: Sendable {
  let workspacePath: String
  let workspaceName: String
  let pack: HostMCPPack?
  let packName: String
  let packDisplayName: String
  let toolName: String
  let arguments: [String: JSONValue]
  let summary: String
  let destructive: Bool
}

struct HostProcessOutput: Sendable {
  let exitCode: Int32
  let stdout: Data
  let stderr: Data
  let timedOut: Bool
  let truncated: Bool

  var stdoutText: String { String(decoding: stdout, as: UTF8.self) }
  var stderrText: String { String(decoding: stderr, as: UTF8.self) }

  var combinedText: String {
    if stderr.isEmpty { return stdoutText }
    if stdout.isEmpty { return stderrText }
    return stdoutText + (stdoutText.hasSuffix("\n") ? "" : "\n") + stderrText
  }
}

// MARK: - Tool Execution Context & Boundary Helpers

struct HostMCPToolContext: Sendable {
  let workspacePath: String
  let hostEnvironment: [String: String]
  let pathRouter: PathNATRouter?
  /// Asks the user a yes/no question and waits for the answer.
  var askUser: @Sendable (String) -> Bool = { _ in false }

  private static let forbiddenShellScalars: Set<UnicodeScalar> = Set(
    ";|&$`<>(){}[]\\'\"*?!#~%^".unicodeScalars
  )

  /// Resolves a workspace-relative path (or PathNAT-restored path inside workspace)
  /// strictly inside the canonical workspace root. Rejects `..` traversal, NUL bytes,
  /// and symlinks pointing outside the workspace.
  func resolveWorkspaceRelativePath(_ raw: String, mustExist: Bool = false) throws -> String {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else {
      throw HostMCPToolError.invalidArgument("Path must not be empty.")
    }
    guard !trimmed.contains("\0") else {
      throw HostMCPToolError.pathOutOfWorkspace("Path contains NUL byte.")
    }
    let restored = pathRouter?.restoreGuestArgument(trimmed) ?? trimmed
    guard !restored.contains("\0") else {
      throw HostMCPToolError.pathOutOfWorkspace("Path contains NUL byte.")
    }

    let rawSegments = restored.split(separator: "/", omittingEmptySubsequences: false)
    if rawSegments.contains(where: { $0 == ".." }) {
      throw HostMCPToolError.pathOutOfWorkspace("Parent directory traversal '..' is not allowed.")
    }

    let canonicalRoot = URL(fileURLWithPath: workspacePath)
      .resolvingSymlinksInPath()
      .standardizedFileURL.path

    let candidateURL: URL
    if restored.hasPrefix("/") {
      candidateURL = URL(fileURLWithPath: restored)
    } else {
      candidateURL = URL(fileURLWithPath: canonicalRoot).appendingPathComponent(restored)
    }

    // Resolve symlinks on the deepest existing ancestor so non-existent targets
    // cannot sneak past symlink checks either.
    let resolvedPath = Self.resolvePathWithExistingAncestor(candidateURL)
    guard resolvedPath == canonicalRoot || resolvedPath.hasPrefix(canonicalRoot + "/") else {
      throw HostMCPToolError.pathOutOfWorkspace(
        "Path escapes workspace boundary."
      )
    }

    if mustExist, !FileManager.default.fileExists(atPath: resolvedPath) {
      throw HostMCPToolError.invalidArgument("File or directory does not exist inside workspace.")
    }
    return resolvedPath
  }

  private static func resolvePathWithExistingAncestor(_ url: URL) -> String {
    let fm = FileManager.default
    var current = url.standardizedFileURL
    var trailingComponents: [String] = []
    while !fm.fileExists(atPath: current.path) {
      let parent = current.deletingLastPathComponent()
      if parent.path == current.path { break }
      trailingComponents.append(current.lastPathComponent)
      current = parent
    }
    var resolved = current.resolvingSymlinksInPath().standardizedFileURL
    for component in trailingComponents.reversed() {
      resolved.appendPathComponent(component)
    }
    return resolved.standardizedFileURL.path
  }

  /// Strictly validates an identifier token (remote name, branch name, device ID, bundle ID).
  /// Rejects empty strings, leading `-`, whitespace, NUL, and shell metacharacters.
  func validateIdentifierToken(
    _ value: String,
    allowSlash: Bool = false,
    allowDot: Bool = true
  ) throws -> String {
    guard !value.isEmpty else {
      throw HostMCPToolError.invalidArgument("Identifier must not be empty.")
    }
    guard !value.hasPrefix("-") else {
      throw HostMCPToolError.invalidArgument("Identifier must not start with '-'.")
    }
    guard value != ".", value != "..", !value.contains("..") else {
      throw HostMCPToolError.invalidArgument("Identifier must not contain '..'.")
    }
    for scalar in value.unicodeScalars {
      if scalar.value == 0 || scalar.value < 0x20 || scalar.value == 0x7F {
        throw HostMCPToolError.invalidArgument("Identifier contains control characters.")
      }
      if CharacterSet.whitespacesAndNewlines.contains(scalar) {
        throw HostMCPToolError.invalidArgument("Identifier must not contain whitespace.")
      }
      if Self.forbiddenShellScalars.contains(scalar) {
        throw HostMCPToolError.invalidArgument("Identifier contains disallowed characters.")
      }
      if scalar == "/", !allowSlash {
        throw HostMCPToolError.invalidArgument("Identifier must not contain '/'.")
      }
      if scalar == ".", !allowDot {
        throw HostMCPToolError.invalidArgument("Identifier must not contain '.'.")
      }
    }
    return value
  }

  /// Validates an option value that may legitimately contain spaces or `=`/`,`
  /// (such as Xcode scheme names or `xcodebuild -destination` specs) while still
  /// rejecting leading `-`, control characters, NUL bytes, and shell metacharacters.
  func validateSafeOptionValue(_ value: String, field: String) throws -> String {
    let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else {
      throw HostMCPToolError.invalidArgument("'\(field)' must not be empty.")
    }
    guard !trimmed.hasPrefix("-") else {
      throw HostMCPToolError.invalidArgument("'\(field)' must not start with '-'.")
    }
    for scalar in trimmed.unicodeScalars {
      if scalar.value == 0 || scalar.value < 0x20 || scalar.value == 0x7F {
        throw HostMCPToolError.invalidArgument("'\(field)' contains control characters.")
      }
      if scalar == ";" || scalar == "|" || scalar == "&" || scalar == "$" || scalar == "`"
        || scalar == "<" || scalar == ">" || scalar == "\\"
      {
        throw HostMCPToolError.invalidArgument("'\(field)' contains disallowed characters.")
      }
    }
    return trimmed
  }

  func resolveExecutable(_ name: String) -> String? {
    HostCommandResolver.resolve(name)
  }

  /// Executes a host binary directly via `Foundation.Process` (never `/bin/sh -c`),
  /// safely draining stdout and stderr concurrently to avoid pipe deadlocks and
  /// enforcing a strict wall-clock timeout. Cancelling the tool call stops the process like the
  /// timeout does, and the output then says `timedOut`. Cleanup steps pass false for
  /// `stopsWhenCancelled` so that they still run.
  func runHostProcess(
    executable: String,
    arguments: [String],
    cwd: String? = nil,
    timeoutSeconds: TimeInterval = 60,
    maxOutputBytes: Int = 512 * 1024,
    extraEnvironment: [String: String] = [:],
    stopsWhenCancelled: Bool = true
  ) throws -> HostProcessOutput {
    guard HostCommandResolver.isExecutableRegularFile(executable) else {
      throw HostMCPToolError.toolUnavailable("Executable not found: \(executable)")
    }
    guard !arguments.contains(where: { $0.contains("\0") }) else {
      throw HostMCPToolError.invalidArgument("Process arguments must not contain NUL bytes.")
    }

    if stopsWhenCancelled, Task.isCancelled {
      return HostProcessOutput(
        exitCode: -1, stdout: Data(), stderr: Data(), timedOut: true, truncated: false)
    }

    let effectiveCwd = cwd ?? workspacePath
    let process = Process()
    process.executableURL = URL(fileURLWithPath: executable)
    process.arguments = arguments
    process.currentDirectoryURL = URL(fileURLWithPath: effectiveCwd)
    var env = hostEnvironment
    for (key, value) in extraEnvironment {
      env[key] = value
    }
    process.environment = env
    process.standardInput = FileHandle.nullDevice

    let stdoutPipe = Pipe()
    let stderrPipe = Pipe()
    process.standardOutput = stdoutPipe
    process.standardError = stderrPipe

    final class BoundedBuffer: Sendable {
      private let limit: Int
      private let state = Mutex<(data: Data, truncated: Bool)>((Data(), false))

      init(limit: Int) { self.limit = max(0, limit) }

      func append(_ chunk: Data) {
        guard !chunk.isEmpty else { return }
        state.withLock { st in
          if st.data.count >= limit {
            st.truncated = true
            return
          }
          let remaining = limit - st.data.count
          if chunk.count <= remaining {
            st.data.append(chunk)
          } else {
            st.data.append(chunk.prefix(remaining))
            st.truncated = true
          }
        }
      }

      func result() -> (data: Data, truncated: Bool) {
        state.withLock { $0 }
      }
    }

    let stdoutBuf = BoundedBuffer(limit: maxOutputBytes)
    let stderrBuf = BoundedBuffer(limit: maxOutputBytes)
    let terminationSemaphore = DispatchSemaphore(value: 0)
    process.terminationHandler = { _ in
      terminationSemaphore.signal()
    }

    do {
      try process.run()
    } catch {
      try? stdoutPipe.fileHandleForReading.close()
      try? stdoutPipe.fileHandleForWriting.close()
      try? stderrPipe.fileHandleForReading.close()
      try? stderrPipe.fileHandleForWriting.close()
      throw HostMCPToolError.executionFailed(
        "Failed to launch '\(URL(fileURLWithPath: executable).lastPathComponent)': \(error.localizedDescription)"
      )
    }

    try? stdoutPipe.fileHandleForWriting.close()
    try? stderrPipe.fileHandleForWriting.close()

    let childPID = process.processIdentifier
    let stdoutFD = stdoutPipe.fileHandleForReading.fileDescriptor
    let stderrFD = stderrPipe.fileHandleForReading.fileDescriptor
    let drainGroup = DispatchGroup()

    func startDrain(fd: Int32, into buffer: BoundedBuffer, label: String) {
      drainGroup.enter()
      DispatchQueue(label: label).async {
        defer { drainGroup.leave() }
        var rawBuf = [UInt8](repeating: 0, count: 16384)
        while true {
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
            buffer.append(Data(rawBuf.prefix(n)))
          } else if n == 0 {
            break
          } else {
            if errno == EINTR { continue }
            break
          }
        }
      }
    }

    startDrain(fd: stdoutFD, into: stdoutBuf, label: "agentc.host-mcp.stdout")
    startDrain(fd: stderrFD, into: stderrBuf, label: "agentc.host-mcp.stderr")

    let deadline = DispatchTime.now() + .milliseconds(max(100, Int(timeoutSeconds * 1000)))
    var timedOut = false
    while terminationSemaphore.wait(timeout: min(deadline, .now() + .milliseconds(100)))
      == .timedOut
    {
      guard DispatchTime.now() >= deadline || (stopsWhenCancelled && Task.isCancelled) else {
        continue
      }
      timedOut = true
      Self.terminate(process, pid: childPID, exited: terminationSemaphore)
      break
    }

    _ = drainGroup.wait(timeout: .now() + .seconds(3))
    try? stdoutPipe.fileHandleForReading.close()
    try? stderrPipe.fileHandleForReading.close()
    let out = stdoutBuf.result()
    let err = stderrBuf.result()
    return HostProcessOutput(
      exitCode: timedOut ? -1 : process.terminationStatus,
      stdout: out.data,
      stderr: err.data,
      timedOut: timedOut,
      truncated: out.truncated || err.truncated
    )
  }

  /// Asks the process to exit, and kills it if it hasn't within two seconds. Git, for example,
  /// needs a moment to remove its lock files.
  private static func terminate(_ process: Process, pid: pid_t, exited: DispatchSemaphore) {
    guard pid > 1 else { return }
    let childPgid = getpgid(pid)
    let canKillGroup = childPgid > 1 && childPgid == pid && childPgid != getpgrp()
    if canKillGroup {
      _ = kill(-childPgid, SIGTERM)
    } else {
      process.terminate()
    }
    if exited.wait(timeout: .now() + .seconds(2)) == .success { return }
    _ = kill(canKillGroup ? -childPgid : pid, SIGKILL)
    _ = exited.wait(timeout: .now() + .seconds(2))
  }
}

// MARK: - Host MCP Gateway

final class HostMCPGateway: Sendable {
  static let serverName = "devtools"
  static let serverVersion = "1.0.0"
  static let defaultProtocolVersion = "2024-11-05"

  let settings: HostMCPSettings
  let workspace: String
  let workspaceName: String
  let sessionId: String
  let profile: String?
  let agent: String?
  let hostEnvironment: [String: String]
  let pathRouter: PathNATRouter?
  let traceStore: HostMCPTraceStore
  let telemetryStore: TelemetryStore?
  let emitLiveFlowEvents: Bool

  private let approvalHandler: (@Sendable (HostMCPApprovalContext) -> HostBridgeApprovalDecision)?
  private let toolsByName: [String: HostMCPToolDefinition]
  private let orderedTools: [HostMCPToolDefinition]
  private let allowedCommandsSet: Set<String>
  private let xcodeJobManager: XcodeJobManager
  private let externalManager: HostMCPExternalServerManager

  private struct ApprovalTarget: Sendable {
    let cacheKey: String
    let requestCommand: String
    let displayLabel: String
    let forceInteractivePrompt: Bool
    let persistExecutableOnAlways: String?
    let toolAsksItself: Bool
  }

  private struct ApprovalState {
    var sessionApprovedTools: Set<String> = []
    var alwaysApprovedTools: Set<String> = []
    var dynamicAllowedExecutables: Set<String> = []
  }
  private let approvalState = Mutex(ApprovalState())

  init(
    settings: HostMCPSettings,
    workspace: String,
    sessionId: String,
    profile: String? = nil,
    agent: String? = nil,
    hostEnvironment: [String: String] = ProcessInfo.processInfo.environment,
    pathRouter: PathNATRouter? = nil,
    traceStore: HostMCPTraceStore = .shared,
    telemetryStore: TelemetryStore? = .shared,
    emitLiveFlowEvents: Bool = true,
    approvalHandler: (@Sendable (HostMCPApprovalContext) -> HostBridgeApprovalDecision)? = nil
  ) {
    self.settings = settings
    self.workspace = workspace
    self.workspaceName = URL(fileURLWithPath: workspace).lastPathComponent
    self.sessionId = sessionId
    self.profile = profile
    self.agent = agent
    self.hostEnvironment = hostEnvironment
    self.pathRouter = pathRouter
    self.traceStore = traceStore
    self.telemetryStore = telemetryStore
    self.emitLiveFlowEvents = emitLiveFlowEvents
    self.approvalHandler = approvalHandler

    let jobManager = XcodeJobManager()
    self.xcodeJobManager = jobManager

    let enabledPacks = Set(settings.effectivePacks)
    var registered: [HostMCPToolDefinition] = []
    if enabledPacks.contains(.git) {
      registered.append(contentsOf: GitCapabilityPack.tools())
    }
    if enabledPacks.contains(.xcode) {
      registered.append(contentsOf: XcodeCapabilityPack.tools(jobManager: jobManager))
    }
    if enabledPacks.contains(.device) {
      registered.append(contentsOf: DeviceCapabilityPack.tools())
    }
    if enabledPacks.contains(.browser) {
      registered.append(contentsOf: BrowserCapabilityPack.tools())
    }
    let effectiveAllowedCommands = settings.effectiveAllowedCommands
    self.allowedCommandsSet = Set(effectiveAllowedCommands)
    if settings.effectiveAllowRunCommand {
      let existingNames = Set(registered.map(\.name))
      let commandTools = CommandCapabilityPack.tools(
        allowedCommands: effectiveAllowedCommands,
        allowUnlisted: settings.effectiveAllowUnlistedCommands
      )
      .filter { !existingNames.contains($0.name) }
      registered.append(contentsOf: commandTools)
    }
    let customTools = HostMCPCustomTools.tools(
      from: settings.effectiveCustomTools,
      reservedNames: Set(registered.map(\.name))
    )
    registered.append(contentsOf: customTools)
    self.orderedTools = registered
    var map: [String: HostMCPToolDefinition] = [:]
    map.reserveCapacity(registered.count)
    for tool in registered {
      map[tool.name] = tool
    }
    self.toolsByName = map
    self.externalManager = HostMCPExternalServerManager(
      servers: settings.effectiveExternalServers,
      workspace: workspace,
      hostEnvironment: hostEnvironment
    )
  }

  var registeredToolNames: [String] {
    orderedTools.map(\.name)
  }

  func cancelBackgroundJobs() {
    xcodeJobManager.cancelAll()
    externalManager.shutdown()
  }

  // MARK: - JSON-RPC Dispatch

  func handlePayload(
    _ payload: Data,
    client: MCPClient? = nil,
    isCancelled: @escaping @Sendable () -> Bool = { false }
  ) async -> JSONRPCResponse? {
    let request: JSONRPCRequest
    do {
      request = try JSONDecoder().decode(JSONRPCRequest.self, from: payload)
    } catch {
      return .failure(
        id: .null,
        code: JSONRPCError.parseError,
        message: "Invalid JSON-RPC payload: \(error.localizedDescription)"
      )
    }
    return await handleRequest(request, client: client, isCancelled: isCancelled)
  }

  func handleRequest(
    _ request: JSONRPCRequest,
    client: MCPClient? = nil,
    isCancelled: @escaping @Sendable () -> Bool = { false }
  ) async -> JSONRPCResponse? {
    guard request.jsonrpc == "2.0" else {
      guard let id = request.id else { return nil }
      return .failure(
        id: id, code: JSONRPCError.invalidRequest, message: "Only JSON-RPC 2.0 is supported.")
    }

    // Notifications (id == nil) produce no response per JSON-RPC 2.0.
    guard let id = request.id else {
      return nil
    }

    switch request.method {
    case "initialize":
      client?.initialized(request.params)
      let clientVersion =
        request.params?.objectValue?["protocolVersion"]?.stringValue
        ?? Self.defaultProtocolVersion
      var initResult: [String: JSONValue] = [
        "protocolVersion": .string(clientVersion),
        "capabilities": [
          "tools": [:]
        ],
        "serverInfo": [
          "name": .string(Self.serverName),
          "version": .string(Self.serverVersion),
        ],
      ]
      if let instructions = buildInitializeInstructions() {
        initResult["instructions"] = .string(instructions)
      }
      return .success(id: id, result: .object(initResult))

    case "ping":
      return .success(id: id, result: [:])

    case "tools/list":
      let externalTools = await externalManager.discoverTools()
        .filter { toolsByName[$0.name] == nil }
      let allTools = orderedTools + externalTools
      let list: [JSONValue] = allTools.map { tool in
        [
          "name": .string(tool.name),
          "description": .string(tool.description),
          "inputSchema": tool.inputSchema,
          "annotations": tool.annotations.jsonValue,
        ]
      }
      return .success(id: id, result: ["tools": .array(list)])

    case "tools/call":
      return await handleToolCall(
        id: id, params: request.params, client: client, isCancelled: isCancelled)

    default:
      return .failure(
        id: id,
        code: JSONRPCError.methodNotFound,
        message: "Method not found: \(request.method)"
      )
    }
  }

  // MARK: - Tool Call Pipeline

  private func handleToolCall(
    id: JSONRPCID,
    params: JSONValue?,
    client: MCPClient?,
    isCancelled: @escaping @Sendable () -> Bool
  ) async -> JSONRPCResponse {
    guard let paramsObj = params?.objectValue,
      let toolName = paramsObj["name"]?.stringValue,
      !toolName.isEmpty
    else {
      return .failure(
        id: id,
        code: JSONRPCError.invalidParams,
        message: "Missing required 'name' parameter for tools/call."
      )
    }

    let resolvedTool: HostMCPToolDefinition?
    if let staticTool = toolsByName[toolName] {
      resolvedTool = staticTool
    } else {
      resolvedTool = await externalManager.resolveTool(named: toolName)
    }
    guard let tool = resolvedTool else {
      return .failure(
        id: id,
        code: JSONRPCError.invalidParams,
        message: "Unknown tool: \(toolName)"
      )
    }

    let rawArguments: [String: JSONValue]
    if let argVal = paramsObj["arguments"] {
      guard let dict = argVal.objectValue else {
        return .failure(
          id: id,
          code: JSONRPCError.invalidParams,
          message: "'arguments' must be a JSON object."
        )
      }
      rawArguments = dict
    } else {
      rawArguments = [:]
    }

    let callId = "mcp-\(UUID().uuidString.prefix(12))"
    let startedAt = Date()
    let rawArgsJSON = JSONValue.object(rawArguments).compactJSONString

    // 1. Restore container paths inside string arguments via PathNATRouter.
    var rewritesIn: [LiveFlowPathRewrite] = []
    let restoredArguments: [String: JSONValue]
    if let pathRouter {
      restoredArguments = restorePathsInObject(
        rawArguments, router: pathRouter, rewrites: &rewritesIn)
    } else {
      restoredArguments = rawArguments
    }

    // 1b. Pre-validate CLI invocations before approval so forbidden shells or
    //     disallowed unlisted executables fail immediately without triggering a prompt.
    let approvalTarget: ApprovalTarget
    if tool.name == CommandCapabilityPack.toolName {
      do {
        let currentAllowed = approvalState.withLock {
          allowedCommandsSet.union($0.dynamicAllowedExecutables)
        }
        let invocation = try CommandCapabilityPack.parseAndValidateInvocation(
          arguments: restoredArguments,
          allowedSet: currentAllowed,
          allowUnlisted: settings.effectiveAllowUnlistedCommands
        )
        let scope = HostMCPCommandPolicy.approvalScope(
          executable: invocation.executable,
          arguments: invocation.args
        )
        let unlistedNote = invocation.isUnlisted ? " (new command)" : ""
        approvalTarget = ApprovalTarget(
          cacheKey: "\(tool.name):\(scope)",
          requestCommand: "mcp:\(CommandCapabilityPack.packName)/\(scope)",
          displayLabel: "[\(tool.packDisplayName)] \(scope)\(unlistedNote)",
          forceInteractivePrompt: invocation.isUnlisted,
          persistExecutableOnAlways: invocation.isUnlisted ? invocation.executable : nil,
          toolAsksItself: !invocation.isUnlisted
            && GitCapabilityPack.asksUserItself(
              tool: tool, executable: invocation.executable, arguments: invocation.args)
        )
      } catch {
        let errorMessage = error.localizedDescription
        let finishedAt = Date()
        let durationMs = max(0, Int(finishedAt.timeIntervalSince(startedAt) * 1000))
        let record = HostMCPTraceRecord(
          id: callId,
          sessionId: sessionId,
          workspacePath: workspace,
          workspaceName: workspaceName,
          profile: profile,
          agent: agent,
          pack: tool.packName,
          toolName: tool.name,
          readOnly: tool.annotations.readOnlyHint,
          argumentsJSON: rawArgsJSON,
          pathRewritesIn: rewritesIn,
          pathRewritesOut: 0,
          approval: .deny,
          status: .denied,
          startedAt: startedAt,
          finishedAt: finishedAt,
          durationMs: durationMs,
          resultPreview: errorMessage,
          resultBytes: errorMessage.utf8.count,
          errorMessage: errorMessage
        )
        traceStore.record(record)
        recordTelemetry(
          tool: tool, durationMs: durationMs, bytes: errorMessage.utf8.count, ok: false,
          errorMessage: errorMessage)
        emitLiveFlow(
          callId: callId,
          tool: tool,
          phase: .blocked,
          argsPreview: rawArgsJSON,
          approval: .deny,
          rewritesIn: rewritesIn.count,
          rewritesOut: 0,
          bytesUp: Int64(rawArgsJSON.utf8.count),
          bytesDown: Int64(errorMessage.utf8.count),
          durationMs: durationMs,
          resultPreview: errorMessage,
          errorMessage: errorMessage
        )
        return .success(id: id, result: encodeToolResult(.error(errorMessage)))
      }
    } else {
      approvalTarget = ApprovalTarget(
        cacheKey: tool.name,
        requestCommand: "mcp:\(tool.packName)/\(tool.name)",
        displayLabel: "[\(tool.packDisplayName)] \(tool.name)",
        forceInteractivePrompt: false,
        persistExecutableOnAlways: nil,
        toolAsksItself: GitCapabilityPack.asksUserItself(tool: tool, executable: nil, arguments: [])
      )
    }

    // 2. Evaluate approval policy.
    let approvalOutcome = evaluateApproval(
      tool: tool,
      arguments: rawArguments,
      target: approvalTarget,
      isCancelled: isCancelled
    )

    if approvalOutcome == .deny {
      let denyMessage = "Tool '\(tool.name)' was denied by approval policy."
      let finishedAt = Date()
      let durationMs = max(0, Int(finishedAt.timeIntervalSince(startedAt) * 1000))
      let record = HostMCPTraceRecord(
        id: callId,
        sessionId: sessionId,
        workspacePath: workspace,
        workspaceName: workspaceName,
        profile: profile,
        agent: agent,
        pack: tool.packName,
        toolName: tool.name,
        readOnly: tool.annotations.readOnlyHint,
        argumentsJSON: rawArgsJSON,
        pathRewritesIn: rewritesIn,
        pathRewritesOut: 0,
        approval: .deny,
        status: .denied,
        startedAt: startedAt,
        finishedAt: finishedAt,
        durationMs: durationMs,
        resultPreview: denyMessage,
        resultBytes: denyMessage.utf8.count,
        errorMessage: denyMessage
      )
      traceStore.record(record)
      recordTelemetry(
        tool: tool, durationMs: durationMs, bytes: denyMessage.utf8.count, ok: false,
        errorMessage: denyMessage)
      emitLiveFlow(
        callId: callId,
        tool: tool,
        phase: .blocked,
        argsPreview: rawArgsJSON,
        approval: .deny,
        rewritesIn: rewritesIn.count,
        rewritesOut: 0,
        bytesUp: Int64(rawArgsJSON.utf8.count),
        bytesDown: Int64(denyMessage.utf8.count),
        durationMs: durationMs,
        resultPreview: denyMessage,
        errorMessage: denyMessage
      )
      return .success(id: id, result: encodeToolResult(.error(denyMessage)))
    }

    // 3. Record initial running trace & emit forwarding LiveFlow event.
    let runningRecord = HostMCPTraceRecord(
      id: callId,
      sessionId: sessionId,
      workspacePath: workspace,
      workspaceName: workspaceName,
      profile: profile,
      agent: agent,
      pack: tool.packName,
      toolName: tool.name,
      readOnly: tool.annotations.readOnlyHint,
      argumentsJSON: rawArgsJSON,
      pathRewritesIn: rewritesIn,
      pathRewritesOut: 0,
      approval: approvalOutcome,
      status: .running,
      startedAt: startedAt
    )
    traceStore.record(runningRecord)
    emitLiveFlow(
      callId: callId,
      tool: tool,
      phase: .forwarding,
      argsPreview: rawArgsJSON,
      approval: approvalOutcome,
      rewritesIn: rewritesIn.count,
      rewritesOut: 0,
      bytesUp: Int64(rawArgsJSON.utf8.count),
      bytesDown: 0,
      durationMs: nil,
      resultPreview: nil,
      errorMessage: nil
    )

    // 4. Execute tool handler.
    let context = HostMCPToolContext(
      workspacePath: workspace,
      hostEnvironment: hostEnvironment,
      pathRouter: pathRouter,
      askUser: { [self] in
        askUser(
          $0, tool: tool, target: approvalTarget, arguments: rawArguments, client: client,
          isCancelled: isCancelled)
      }
    )
    let rawResult: HostMCPToolResult
    do {
      rawResult = try await tool.handler(context, restoredArguments)
    } catch {
      rawResult = .error(
        isCancelled()
          ? ToolTurns.cancelled.localizedDescription : error.localizedDescription)
    }

    // 5. Sanitize text output through PathNATRouter.
    var rewritesOut = 0
    var sanitizedContent: [HostMCPToolContent] = []
    var combinedTextParts: [String] = []
    var firstImage: (data: Data, mimeType: String)? = nil
    var totalResultBytes = 0

    for item in rawResult.content {
      switch item {
      case .text(let rawText):
        let sanitized: String
        if let pathRouter {
          sanitized = pathRouter.sanitizeHostToGuestText(rawText)
          if sanitized != rawText {
            rewritesOut += 1
          }
        } else {
          sanitized = rawText
        }
        sanitizedContent.append(.text(sanitized))
        combinedTextParts.append(sanitized)
        totalResultBytes += sanitized.utf8.count
      case .image(let base64, let mimeType, let rawPNGData):
        sanitizedContent.append(.image(base64: base64, mimeType: mimeType, rawPNGData: rawPNGData))
        if firstImage == nil {
          firstImage = (rawPNGData, mimeType)
        }
        totalResultBytes += rawPNGData.count
      }
    }

    let sanitizedSummary: String? = rawResult.summary.map { s in
      pathRouter?.sanitizeHostToGuestText(s) ?? s
    }
    let sanitizedResult = HostMCPToolResult(
      content: sanitizedContent,
      isError: rawResult.isError,
      summary: sanitizedSummary
    )

    let fullText = combinedTextParts.joined(separator: "\n")
    var fullBlobPath: String? = nil
    var resultMimeType: String? = nil
    if let img = firstImage {
      let ext = img.mimeType.lowercased().contains("jpeg") ? "jpg" : "png"
      fullBlobPath = traceStore.saveBinaryBlob(
        callId: callId, data: img.data, fileExtension: ext)
      resultMimeType = img.mimeType
    } else if fullText.utf8.count > HostMCPTraceRecord.maxPreviewBytes {
      fullBlobPath = traceStore.saveTextBlob(callId: callId, text: fullText)
      resultMimeType = "text/plain"
    } else if !fullText.isEmpty {
      resultMimeType = "text/plain"
    }

    let previewText: String? = {
      if sanitizedResult.isError, !fullText.isEmpty {
        return fullText
      }
      if let summary = sanitizedSummary, !summary.isEmpty {
        return summary
      }
      if !fullText.isEmpty {
        return fullText
      }
      if let img = firstImage {
        return "Image (\(img.mimeType), \(img.data.count) bytes)"
      }
      return nil
    }()

    let finishedAt = Date()
    let durationMs = max(0, Int(finishedAt.timeIntervalSince(startedAt) * 1000))
    let status: HostMCPCallStatus = sanitizedResult.isError ? .error : .ok
    let errorMessage: String? =
      sanitizedResult.isError
      ? (sanitizedSummary?.isEmpty == false
        ? sanitizedSummary : (previewText ?? "Tool execution failed"))
      : nil

    let terminalRecord = HostMCPTraceRecord(
      id: callId,
      sessionId: sessionId,
      workspacePath: workspace,
      workspaceName: workspaceName,
      profile: profile,
      agent: agent,
      pack: tool.packName,
      toolName: tool.name,
      readOnly: tool.annotations.readOnlyHint,
      argumentsJSON: rawArgsJSON,
      pathRewritesIn: rewritesIn,
      pathRewritesOut: rewritesOut,
      approval: approvalOutcome,
      status: status,
      startedAt: startedAt,
      finishedAt: finishedAt,
      durationMs: durationMs,
      resultPreview: previewText,
      resultBytes: totalResultBytes,
      fullResultBlobPath: fullBlobPath,
      resultMimeType: resultMimeType,
      errorMessage: errorMessage
    )
    traceStore.record(terminalRecord)
    recordTelemetry(
      tool: tool, durationMs: durationMs, bytes: totalResultBytes, ok: !sanitizedResult.isError,
      errorMessage: errorMessage)
    emitLiveFlow(
      callId: callId,
      tool: tool,
      phase: sanitizedResult.isError ? .failed : .done,
      argsPreview: rawArgsJSON,
      approval: approvalOutcome,
      rewritesIn: rewritesIn.count,
      rewritesOut: rewritesOut,
      bytesUp: Int64(rawArgsJSON.utf8.count),
      bytesDown: Int64(totalResultBytes),
      durationMs: durationMs,
      resultPreview: previewText,
      errorMessage: errorMessage
    )

    return .success(id: id, result: encodeToolResult(sanitizedResult))
  }

  // MARK: - Questions from tools

  /// Asks in the agent's own program, or in the app when it can't show questions. The answer
  /// is only for this one action and is never remembered.
  private func askUser(
    _ question: String, tool: HostMCPToolDefinition, target: ApprovalTarget,
    arguments: [String: JSONValue], client: MCPClient?, isCancelled: @escaping @Sendable () -> Bool
  ) -> Bool {
    let request = HostBridgeApprovalRequest(
      id: UUID().uuidString, workspacePath: workspace, workspaceName: workspaceName,
      command: target.requestCommand, hostPath: Self.serverName, arguments: [], reason: question,
      createdAt: Date().timeIntervalSince1970, pid: getpid())
    let decision: HostBridgeApprovalDecision
    switch client?.ask(question, isCancelled: isCancelled) ?? .unavailable {
    case .yes: decision = .once
    case .no: decision = .deny
    case .unavailable:
      if let approvalHandler {
        return approvalHandler(
          HostMCPApprovalContext(
            workspacePath: workspace, workspaceName: workspaceName,
            pack: HostMCPPack(rawValue: tool.packName), packName: tool.packName,
            packDisplayName: tool.packDisplayName, toolName: tool.name, arguments: arguments,
            summary: question, destructive: true)) != .deny
      }
      decision = HostBridgeApprovalStore.requestApproval(request, isCancelled: isCancelled)
    }
    HostBridgeApprovalStore.recordHistory(request: request, decision: decision)
    return decision != .deny
  }

  // MARK: - Approval Evaluation

  private func evaluateApproval(
    tool: HostMCPToolDefinition,
    arguments: [String: JSONValue],
    target: ApprovalTarget,
    isCancelled: @escaping @Sendable () -> Bool
  ) -> HostMCPApprovalOutcome {
    if tool.annotations.readOnlyHint && settings.effectiveAutoApproveReadOnly {
      return .autoReadOnly
    }

    if target.toolAsksItself {
      let policy = settings.writeApprovalPolicy?.trimmingCharacters(in: .whitespacesAndNewlines)
      return policy?.lowercased() == "deny" ? .deny : .policyAllow
    }

    if let remembered = rememberedApproval(target) { return remembered }

    if let rawPolicy = settings.writeApprovalPolicy?
      .trimmingCharacters(in: .whitespacesAndNewlines)
      .lowercased(),
      !rawPolicy.isEmpty,
      rawPolicy != "ask"
    {
      switch rawPolicy {
      case "deny":
        return .deny
      case "once":
        if !target.forceInteractivePrompt {
          return .policyAllow
        }
      case "session":
        if !target.forceInteractivePrompt {
          approvalState.withLock { _ = $0.sessionApprovedTools.insert(target.cacheKey) }
          return .session
        }
      case "always":
        if !target.forceInteractivePrompt {
          approvalState.withLock {
            _ = $0.alwaysApprovedTools.insert(target.cacheKey)
            _ = $0.sessionApprovedTools.insert(target.cacheKey)
          }
          return .always
        }
      default:
        break
      }
    }

    let isForcePush =
      tool.name == "git_push" && (arguments["forceWithLease"]?.boolValue == true)
    let destructive = tool.annotations.destructiveHint || isForcePush
    let summary = buildApprovalSummary(
      tool: tool, target: target, arguments: arguments, isForcePush: isForcePush)
    let ctx = HostMCPApprovalContext(
      workspacePath: workspace,
      workspaceName: workspaceName,
      pack: HostMCPPack(rawValue: tool.packName),
      packName: tool.packName,
      packDisplayName: tool.packDisplayName,
      toolName: tool.name,
      arguments: arguments,
      summary: summary,
      destructive: destructive
    )

    // One prompt at a time. The answer to the previous one may cover this call too.
    return
      (try? ToolTurns.take("approval:\(sessionId)", isCancelled: isCancelled) {
        rememberedApproval(target)
          ?? requestApproval(target: target, context: ctx, isCancelled: isCancelled)
      }) ?? .deny
  }

  private func rememberedApproval(_ target: ApprovalTarget) -> HostMCPApprovalOutcome? {
    approvalState.withLock { st in
      if st.alwaysApprovedTools.contains(target.cacheKey) { return .always }
      if st.sessionApprovedTools.contains(target.cacheKey) { return .session }
      return nil
    }
  }

  private func requestApproval(
    target: ApprovalTarget,
    context ctx: HostMCPApprovalContext,
    isCancelled: @escaping @Sendable () -> Bool
  ) -> HostMCPApprovalOutcome {
    let decision: HostBridgeApprovalDecision
    if let approvalHandler {
      decision = approvalHandler(ctx)
    } else {
      let argList = ctx.arguments.keys.sorted().map { key in
        let val = ctx.arguments[key]?.compactJSONString ?? "null"
        return "\(key)=\(LiveFlowHostExecInfo.truncateUTF8(val, maxBytes: 120))"
      }
      let req = HostBridgeApprovalRequest(
        id: UUID().uuidString,
        workspacePath: workspace,
        workspaceName: workspaceName,
        command: target.requestCommand,
        hostPath: Self.serverName,
        arguments: argList,
        reason: ctx.summary,
        createdAt: Date().timeIntervalSince1970,
        pid: getpid()
      )
      decision = HostBridgeApprovalStore.requestApproval(req, isCancelled: isCancelled)
      HostBridgeApprovalStore.recordHistory(request: req, decision: decision)
    }

    switch decision {
    case .deny:
      return .deny
    case .once:
      return .once
    case .session:
      approvalState.withLock { _ = $0.sessionApprovedTools.insert(target.cacheKey) }
      return .session
    case .always:
      approvalState.withLock {
        _ = $0.alwaysApprovedTools.insert(target.cacheKey)
        _ = $0.sessionApprovedTools.insert(target.cacheKey)
        if let exec = target.persistExecutableOnAlways {
          _ = $0.dynamicAllowedExecutables.insert(exec)
        }
      }
      if let exec = target.persistExecutableOnAlways {
        try? HostBridgeApprovalStore.persistAllowedMCPCommand(
          workspacePath: workspace, executable: exec)
      }
      return .always
    }
  }

  private func buildApprovalSummary(
    tool: HostMCPToolDefinition,
    target: ApprovalTarget,
    arguments: [String: JSONValue],
    isForcePush: Bool
  ) -> String {
    var parts: [String] = [target.displayLabel]
    if isForcePush {
      parts.append("(uses --force-with-lease)")
    } else if tool.annotations.destructiveHint {
      parts.append("(destructive)")
    }
    let preview = JSONValue.object(arguments).compactJSONString
    if preview != "{}" {
      parts.append(LiveFlowHostExecInfo.truncateUTF8(preview, maxBytes: 240))
    }
    return parts.joined(separator: " ")
  }

  // MARK: - PathNAT Argument Restoration

  private func restorePathsInObject(
    _ dict: [String: JSONValue],
    router: PathNATRouter,
    rewrites: inout [LiveFlowPathRewrite]
  ) -> [String: JSONValue] {
    var result: [String: JSONValue] = [:]
    result.reserveCapacity(dict.count)
    for (key, value) in dict {
      result[key] = restorePathsInValue(value, router: router, rewrites: &rewrites)
    }
    return result
  }

  private func restorePathsInValue(
    _ value: JSONValue,
    router: PathNATRouter,
    rewrites: inout [LiveFlowPathRewrite]
  ) -> JSONValue {
    switch value {
    case .string(let raw):
      let restored = router.restoreGuestArgument(raw)
      if restored != raw && rewrites.count < LiveFlowHostExecInfo.maxPathRewrites {
        rewrites.append(
          LiveFlowPathRewrite(
            from: LiveFlowHostExecInfo.truncateUTF8(
              raw, maxBytes: LiveFlowHostExecInfo.maxSingleFieldBytes),
            to: LiveFlowHostExecInfo.truncateUTF8(
              restored, maxBytes: LiveFlowHostExecInfo.maxSingleFieldBytes)
          ))
      }
      return .string(restored)
    case .array(let items):
      return .array(items.map { restorePathsInValue($0, router: router, rewrites: &rewrites) })
    case .object(let dict):
      return .object(restorePathsInObject(dict, router: router, rewrites: &rewrites))
    case .null, .bool, .int, .double:
      return value
    }
  }

  // MARK: - Encoding & Telemetry Helpers

  private func encodeToolResult(_ result: HostMCPToolResult) -> JSONValue {
    let encodedContent: [JSONValue] = result.content.map { item in
      switch item {
      case .text(let text):
        return [
          "type": "text",
          "text": .string(text),
        ]
      case .image(let base64, let mimeType, _):
        return [
          "type": "image",
          "data": .string(base64),
          "mimeType": .string(mimeType),
        ]
      }
    }
    return [
      "content": .array(encodedContent),
      "isError": .bool(result.isError),
    ]
  }

  private func buildInitializeInstructions() -> String? {
    var hints: [String] = []
    let activeExternal = settings.effectiveExternalServers.filter(\.effectiveEnabled)
    let hasXcodeIDE = activeExternal.contains { server in
      server.name.lowercased() == "xcode_ide"
        || (server.arguments?.contains("mcpbridge") == true)
    }
    if hasXcodeIDE {
      hints.append(
        "For Xcode projects, builds, previews, console logs, and live LLDB debugging, prefer 'xcode_ide__*' tools (XcodeListWorkspaces, XcodeListRunDestinations, BuildProject, RunProject, InvokeDebuggerCommand, GetConsoleOutput) over raw xcrun/lldb via run_command. InvokeDebuggerCommand requires an active debug session: launch with xcode_ide__RunProject (attachDebugger: true) instead of device_launch when debugging hangs or crashes."
      )
    }
    if settings.effectivePacks.contains(.device) {
      hints.append(
        "For physical device listing, installs, launches, logs, and screenshots, prefer 'device_*' tools over raw devicectl/adb/hdc commands."
      )
    }
    let hasChromeDevTools = activeExternal.contains { server in
      server.name.lowercased().contains("chrome")
    }
    if hasChromeDevTools {
      hints.append(
        "For live web page inspection, console/network checks, and browser automation, prefer 'chrome_devtools__*' tools."
      )
    }
    return hints.isEmpty ? nil : hints.joined(separator: " ")
  }

  private func recordTelemetry(
    tool: HostMCPToolDefinition,
    durationMs: Int,
    bytes: Int,
    ok: Bool,
    errorMessage: String?
  ) {
    telemetryStore?.recordEvent(
      TelemetryEvent(
        sessionId: sessionId,
        workspacePath: workspace,
        kind: .mcp,
        title: "Host MCP · \(tool.name)",
        detail: "\(tool.packDisplayName) (\(workspaceName))",
        host: Self.serverName,
        method: "tools/call",
        toolName: tool.name,
        durationMs: durationMs,
        bytes: bytes,
        ok: ok,
        errorMessage: errorMessage
      )
    )
  }

  private func emitLiveFlow(
    callId: String,
    tool: HostMCPToolDefinition,
    phase: LiveFlowPhase,
    argsPreview: String,
    approval: HostMCPApprovalOutcome,
    rewritesIn: Int,
    rewritesOut: Int,
    bytesUp: Int64,
    bytesDown: Int64,
    durationMs: Int?,
    resultPreview: String?,
    errorMessage: String?
  ) {
    guard emitLiveFlowEvents else { return }
    let targetKey = "host-mcp:\(tool.packName)"
    var subParts: [String] = ["Host MCP · \(tool.packDisplayName)"]
    if pathRouter != nil {
      subParts.append("PathNAT ↑\(rewritesIn) ↓\(rewritesOut)")
    }
    LiveFlowClient.shared.emit(
      LiveFlowEvent(
        id: callId,
        sessionId: sessionId,
        workspacePath: workspace,
        workspaceName: workspaceName,
        profile: profile,
        agent: agent,
        channel: .mcp,
        phase: phase,
        title: tool.name,
        subtitle: subParts.joined(separator: " · "),
        targetKey: targetKey,
        targetLabel: "Host MCP (\(tool.packDisplayName))",
        hops: [
          .init(
            id: "host-mcp-pathnat",
            label: pathRouter != nil ? "Host MCP + PathNAT" : "Host MCP",
            role: "transit"),
          .init(
            id: targetKey,
            label: "macOS \(tool.packDisplayName)",
            role: "host"),
        ],
        bytesUp: bytesUp,
        bytesDown: bytesDown,
        durationMs: phase.isTerminal ? durationMs : nil,
        pathRewritesIn: rewritesIn,
        pathRewritesOut: rewritesOut,
        errorMessage: errorMessage,
        detail: LiveFlowHostExecInfo.truncateUTF8(
          argsPreview, maxBytes: LiveFlowHostExecInfo.maxDetailPreviewChars),
        mcpCall: LiveFlowMCPCallInfo(
          traceId: callId,
          pack: tool.packName,
          toolName: tool.name,
          readOnly: tool.annotations.readOnlyHint,
          argumentsPreview: argsPreview,
          approval: approval.rawValue,
          resultPreview: resultPreview
        )
      )
    )
  }
}
