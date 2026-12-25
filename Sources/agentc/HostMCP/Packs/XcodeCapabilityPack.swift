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

// MARK: - Thread-Safe Async Xcode Build/Test Job Manager

final class XcodeJobManager: Sendable {
  private static let maxStoredLines = 4000
  private static let maxStoredJobs = 32

  private struct JobEntry {
    let id: String
    let action: String
    let scheme: String
    let derivedDataKey: String
    var status: String  // "running" | "succeeded" | "failed" | "cancelled"
    let startedAt: Date
    var finishedAt: Date?
    var exitCode: Int32?
    var pid: pid_t?
    var lines: [String]
    var partialLine: String
    let completionGroup: DispatchGroup
  }

  private let jobs = Mutex<[String: JobEntry]>([:])

  deinit {
    cancelAll()
  }

  func prepareForSynchronousBuild(derivedDataKey: String) throws {
    try ensureDerivedDataAvailable(derivedDataKey: derivedDataKey)
  }

  func startJob(
    executable: String,
    arguments: [String],
    cwd: String,
    environment: [String: String],
    scheme: String,
    action: String,
    derivedDataKey: String
  ) throws -> String {
    guard HostCommandResolver.isExecutableRegularFile(executable) else {
      throw HostMCPToolError.toolUnavailable("Executable not found: \(executable)")
    }
    try ensureDerivedDataAvailable(derivedDataKey: derivedDataKey)

    let jobId = "xcode-\(UUID().uuidString.prefix(10))"
    let completionGroup = DispatchGroup()
    completionGroup.enter()
    let entry = JobEntry(
      id: jobId,
      action: action,
      scheme: scheme,
      derivedDataKey: derivedDataKey,
      status: "running",
      startedAt: Date(),
      finishedAt: nil,
      exitCode: nil,
      pid: nil,
      lines: [],
      partialLine: "",
      completionGroup: completionGroup
    )

    jobs.withLock { store in
      store[jobId] = entry
      if store.count > Self.maxStoredJobs {
        let finishedOldest = store.values
          .filter { $0.status != "running" }
          .sorted { $0.startedAt < $1.startedAt }
        for old in finishedOldest.prefix(store.count - Self.maxStoredJobs) {
          store.removeValue(forKey: old.id)
        }
      }
    }

    final class LaunchErrorBox: Sendable {
      private let state = Mutex<String?>(nil)
      func set(_ message: String) { state.withLock { $0 = message } }
      func get() -> String? { state.withLock { $0 } }
    }

    let startSignal = DispatchSemaphore(value: 0)
    let launchError = LaunchErrorBox()

    DispatchQueue(label: "agentc.xcode-job.\(jobId)").async { [self] in
      defer { completionGroup.leave() }
      let process = Process()
      process.executableURL = URL(fileURLWithPath: executable)
      process.arguments = arguments
      process.currentDirectoryURL = URL(fileURLWithPath: cwd)
      process.environment = environment
      process.standardInput = FileHandle.nullDevice

      let pipe = Pipe()
      process.standardOutput = pipe
      process.standardError = pipe

      do {
        try process.run()
      } catch {
        launchError.set(error.localizedDescription)
        jobs.withLock { store in
          if var job = store[jobId] {
            job.status = "failed"
            job.finishedAt = Date()
            job.exitCode = -1
            job.lines.append("Launch error: \(error.localizedDescription)")
            store[jobId] = job
          }
        }
        startSignal.signal()
        return
      }

      try? pipe.fileHandleForWriting.close()
      let childPID = process.processIdentifier
      jobs.withLock { store in
        store[jobId]?.pid = childPID
      }
      startSignal.signal()

      let reader = pipe.fileHandleForReading
      while true {
        let chunk = reader.availableData
        if chunk.isEmpty { break }
        let text = String(decoding: chunk, as: UTF8.self)
        appendOutput(jobId: jobId, text: text)
      }
      try? reader.close()
      process.waitUntilExit()
      let code = process.terminationStatus

      jobs.withLock { store in
        guard var job = store[jobId] else { return }
        if !job.partialLine.isEmpty {
          job.lines.append(job.partialLine)
          job.partialLine = ""
        }
        if job.lines.count > Self.maxStoredLines {
          job.lines.removeFirst(job.lines.count - Self.maxStoredLines)
        }
        job.finishedAt = Date()
        job.exitCode = code
        job.pid = nil
        if job.status != "cancelled" {
          job.status = (code == 0) ? "succeeded" : "failed"
        }
        store[jobId] = job
      }
    }

    startSignal.wait()
    if let errMsg = launchError.get() {
      throw HostMCPToolError.executionFailed("Failed to start xcodebuild job: \(errMsg)")
    }
    return jobId
  }

  func status(jobId: String, cancel: Bool, tailLines: Int) throws -> JSONValue {
    let clampedTail = min(max(tailLines, 1), 1000)
    var pidToKill: pid_t? = nil
    var groupToWait: DispatchGroup? = nil

    var snapshot: JobEntry = try jobs.withLock { store in
      guard var job = store[jobId] else {
        throw HostMCPToolError.invalidArgument("Unknown Xcode job_id: \(jobId)")
      }
      if cancel && job.status == "running" {
        job.status = "cancelled"
        pidToKill = job.pid
        groupToWait = job.completionGroup
        store[jobId] = job
      }
      return job
    }

    if let pid = pidToKill, pid > 1 {
      Self.terminateAndWait(pid: pid, completionGroup: groupToWait)
      if let updated = jobs.withLock({ $0[jobId] }) {
        snapshot = updated
      }
    }

    let durationMs = max(
      0, Int((snapshot.finishedAt ?? Date()).timeIntervalSince(snapshot.startedAt) * 1000))
    let tail = snapshot.lines.suffix(clampedTail).joined(separator: "\n")

    var payload: [String: JSONValue] = [
      "job_id": .string(snapshot.id),
      "action": .string(snapshot.action),
      "scheme": .string(snapshot.scheme),
      "status": .string(snapshot.status),
      "exit_code": snapshot.exitCode.map { JSONValue.int(Int($0)) } ?? .null,
      "duration_ms": .int(durationMs),
      "total_lines": .int(snapshot.lines.count),
      "tail": .string(tail),
    ]
    if snapshot.status == "failed" {
      let extractedErrors = Self.extractErrorLines(from: snapshot.lines)
      if !extractedErrors.isEmpty {
        payload["errors"] = .array(extractedErrors.map(JSONValue.string))
      }
    }
    return .object(payload)
  }

  static func extractErrorLines(from lines: [String], maxCount: Int = 12) -> [String] {
    var result: [String] = []
    var seen: Set<String> = []
    for raw in lines {
      let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !trimmed.isEmpty else { continue }
      let lower = trimmed.lowercased()
      let isMatch =
        lower.contains("error:")
        || lower.contains("fatal error")
        || lower.contains("operation not permitted")
        || lower.contains("database is locked")
        || lower.contains("you don't have permission")
        || lower.contains("you don’t have permission")
      if isMatch && seen.insert(trimmed).inserted {
        result.append(trimmed)
        if result.count >= maxCount {
          break
        }
      }
    }
    return result
  }

  private func ensureDerivedDataAvailable(derivedDataKey: String) throws {
    let pending = jobs.withLock { store -> (active: String?, windingDown: [DispatchGroup]) in
      var activeId: String? = nil
      var groups: [DispatchGroup] = []
      for job in store.values where job.derivedDataKey == derivedDataKey {
        if job.status == "running" {
          activeId = job.id
          break
        }
        if job.status == "cancelled" && job.finishedAt == nil {
          groups.append(job.completionGroup)
        }
      }
      return (activeId, groups)
    }

    if let activeId = pending.active {
      throw HostMCPToolError.executionFailed(
        "Another xcodebuild job (\(activeId)) is already running for this derived_data_path. Poll or cancel it with xcode_job_status first."
      )
    }

    for group in pending.windingDown {
      _ = group.wait(timeout: .now() + .seconds(3))
    }
  }

  private static func terminateAndWait(pid: pid_t, completionGroup: DispatchGroup?) {
    guard pid > 1 else { return }
    let selfPgid = getpgrp()
    let childPgid = getpgid(pid)
    let canKillGroup = childPgid > 1 && childPgid == pid && childPgid != selfPgid

    if canKillGroup {
      _ = kill(-childPgid, SIGTERM)
    } else {
      _ = kill(pid, SIGTERM)
    }

    if let completionGroup {
      if completionGroup.wait(timeout: .now() + .milliseconds(1500)) == .success {
        return
      }
    } else {
      for _ in 0..<30 {
        if kill(pid, 0) != 0 { return }
        usleep(50_000)
      }
    }

    if kill(pid, 0) == 0 {
      if canKillGroup {
        _ = kill(-childPgid, SIGKILL)
      } else {
        _ = kill(pid, SIGKILL)
      }
    }

    if let completionGroup {
      _ = completionGroup.wait(timeout: .now() + .milliseconds(1500))
    } else {
      for _ in 0..<20 {
        if kill(pid, 0) != 0 { return }
        usleep(50_000)
      }
    }
  }

  func cancelAll() {
    let pids: [pid_t] = jobs.withLock { store in
      var active: [pid_t] = []
      for key in store.keys {
        if var job = store[key], job.status == "running" {
          job.status = "cancelled"
          if let pid = job.pid, pid > 1 { active.append(pid) }
          job.pid = nil
          store[key] = job
        }
      }
      return active
    }
    for pid in pids {
      _ = kill(pid, SIGTERM)
    }
    if !pids.isEmpty {
      usleep(150_000)
      for pid in pids where kill(pid, 0) == 0 {
        _ = kill(pid, SIGKILL)
      }
    }
  }

  private func appendOutput(jobId: String, text: String) {
    jobs.withLock { store in
      guard var job = store[jobId] else { return }
      let combined = job.partialLine + text
      var parts = combined.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
      if combined.hasSuffix("\n") {
        job.partialLine = ""
        if parts.last == "" { parts.removeLast() }
      } else {
        job.partialLine = parts.popLast() ?? ""
      }
      job.lines.append(contentsOf: parts)
      if job.lines.count > Self.maxStoredLines {
        job.lines.removeFirst(job.lines.count - Self.maxStoredLines)
      }
      store[jobId] = job
    }
  }
}

// MARK: - Xcode & Simctl Capability Pack

enum XcodeCapabilityPack {
  static func tools(jobManager: XcodeJobManager) -> [HostMCPToolDefinition] {
    [
      xcodeListSchemesTool(),
      xcodeBuildTool(jobManager: jobManager),
      xcodeTestTool(jobManager: jobManager),
      xcodeJobStatusTool(jobManager: jobManager),
      simctlListDevicesTool(),
      simctlBootTool(),
      simctlInstallLaunchTool(),
      simctlScreenshotTool(),
    ]
  }

  private static func xcodebuildExecutable(_ ctx: HostMCPToolContext) throws -> String {
    guard let path = ctx.resolveExecutable("xcodebuild") else {
      throw HostMCPToolError.toolUnavailable(
        "'xcodebuild' is not installed or Xcode command line tools are not selected."
      )
    }
    return path
  }

  private static func xcrunExecutable(_ ctx: HostMCPToolContext) throws -> String {
    guard let path = ctx.resolveExecutable("xcrun") else {
      throw HostMCPToolError.toolUnavailable("'xcrun' was not found.")
    }
    return path
  }

  private static func appendBuildSettingsArgs(
    _ args: [String: JSONValue],
    ctx: HostMCPToolContext,
    into out: inout [String]
  ) throws {
    guard let rawSettings = args["build_settings"], rawSettings != .null else { return }
    guard let dict = rawSettings.objectValue else {
      throw HostMCPToolError.invalidArgument("'build_settings' must be a JSON object of string values.")
    }
    for key in dict.keys.sorted() {
      guard isValidBuildSettingKey(key) else {
        throw HostMCPToolError.invalidArgument(
          "Invalid build setting key '\(key)'. Keys must be uppercase letters, digits, and underscores (e.g. ENABLE_ON_DEMAND_RESOURCES)."
        )
      }
      guard let rawVal = dict[key]?.stringValue else {
        throw HostMCPToolError.invalidArgument("Build setting '\(key)' value must be a string.")
      }
      let safeVal = try validateBuildSettingValue(rawVal, field: "build_settings.\(key)")
      out.append("\(key)=\(safeVal)")
    }
  }

  /// Validates an Xcode build setting value passed directly as `KEY=VALUE` via argv (no shell).
  /// Allows empty strings (to clear a setting), compiler flags starting with `-` (e.g. `-DDEBUG`),
  /// and safe Xcode macro expansions like `$(inherited)` or `$(BUILD_DIR)/CAS`, while still
  /// rejecting control characters, NUL bytes, backticks, redirects, and shell command separators.
  static func validateBuildSettingValue(_ value: String, field: String) throws -> String {
    let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
    for scalar in trimmed.unicodeScalars {
      if scalar.value == 0 || scalar.value < 0x20 || scalar.value == 0x7F {
        throw HostMCPToolError.invalidArgument("'\(field)' contains control characters.")
      }
      if scalar == ";" || scalar == "|" || scalar == "&" || scalar == "`"
        || scalar == "<" || scalar == ">"
      {
        throw HostMCPToolError.invalidArgument("'\(field)' contains disallowed characters.")
      }
    }
    // Only permit `$` as standard Xcode build-setting macro syntax: `$(VAR_NAME)` or `${VAR_NAME}`.
    var idx = trimmed.startIndex
    while idx < trimmed.endIndex {
      if trimmed[idx] == "$" {
        let nextIdx = trimmed.index(after: idx)
        guard nextIdx < trimmed.endIndex,
          trimmed[nextIdx] == "(" || trimmed[nextIdx] == "{"
        else {
          throw HostMCPToolError.invalidArgument("'\(field)' contains disallowed characters.")
        }
        let closeChar: Character = trimmed[nextIdx] == "(" ? ")" : "}"
        let bodyStart = trimmed.index(after: nextIdx)
        guard let closeIdx = trimmed[bodyStart...].firstIndex(of: closeChar),
          closeIdx > bodyStart
        else {
          throw HostMCPToolError.invalidArgument("'\(field)' contains disallowed characters.")
        }
        let macroName = trimmed[bodyStart..<closeIdx]
        let validMacro = macroName.unicodeScalars.allSatisfy { s in
          (s.value >= 0x41 && s.value <= 0x5A)
            || (s.value >= 0x61 && s.value <= 0x7A)
            || (s.value >= 0x30 && s.value <= 0x39)
            || s == "_" || s == ":" || s == "-" || s == "."
        }
        guard validMacro else {
          throw HostMCPToolError.invalidArgument("'\(field)' contains disallowed characters.")
        }
        idx = trimmed.index(after: closeIdx)
      } else {
        idx = trimmed.index(after: idx)
      }
    }
    return trimmed
  }

  private static func isValidBuildSettingKey(_ key: String) -> Bool {
    guard let first = key.unicodeScalars.first,
      first.value >= 0x41 && first.value <= 0x5A,
      key.count <= 96
    else { return false }
    return key.unicodeScalars.allSatisfy { s in
      (s.value >= 0x41 && s.value <= 0x5A)
        || (s.value >= 0x30 && s.value <= 0x39)
        || s == "_"
    }
  }

  private static func appendProjectOrWorkspaceArgs(
    _ args: [String: JSONValue],
    ctx: HostMCPToolContext,
    into out: inout [String]
  ) throws {
    if let rawWorkspace = args["workspace"]?.stringValue, !rawWorkspace.isEmpty {
      let resolved = try ctx.resolveWorkspaceRelativePath(rawWorkspace, mustExist: true)
      guard resolved.hasSuffix(".xcworkspace") else {
        throw HostMCPToolError.invalidArgument("'workspace' must point to a .xcworkspace bundle.")
      }
      out.append(contentsOf: ["-workspace", resolved])
    } else if let rawProject = args["project"]?.stringValue, !rawProject.isEmpty {
      let resolved = try ctx.resolveWorkspaceRelativePath(rawProject, mustExist: true)
      guard resolved.hasSuffix(".xcodeproj") else {
        throw HostMCPToolError.invalidArgument("'project' must point to a .xcodeproj bundle.")
      }
      out.append(contentsOf: ["-project", resolved])
    }
  }

  private static let discoverySkippedDirectoryNames: Set<String> = [
    ".git", ".build", ".swiftpm", ".claude", "DerivedData", "node_modules", "Pods", "Carthage",
    "build", "dist", "vendor",
  ]

  private static let discoveryBundleExtensions: Set<String> = [
    "xcworkspace", "xcodeproj", "xcframework", "app", "bundle", "framework", "playground",
  ]

  enum XcodeContainerDiscovery: Equatable {
    case useRoot
    case workspace(relativePath: String, resolvedPath: String)
    case project(relativePath: String, resolvedPath: String)
    case ambiguous(candidates: [String])
    case none
  }

  /// Breadth-first discovery (depth 0 -> 1 -> 2) of Xcode containers in a workspace so
  /// monorepos with e.g. `MyApp_iOS/MyApp.xcodeproj` work when `xcode_list_schemes` is
  /// called without explicit `workspace`/`project` arguments.
  static func discoverDefaultXcodeContainer(
    in workspacePath: String,
    maxDepth: Int = 2
  ) -> XcodeContainerDiscovery {
    let fm = FileManager.default
    let rootURL = URL(fileURLWithPath: workspacePath).resolvingSymlinksInPath().standardizedFileURL

    func listChildren(of dir: URL) -> [URL] {
      (try? fm.contentsOfDirectory(
        at: dir,
        includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
        options: [.skipsHiddenFiles]
      ))?.sorted { $0.lastPathComponent < $1.lastPathComponent } ?? []
    }

    // Depth 0: if workspace root already holds an Xcode container or Swift package, let
    // xcodebuild run at root without overriding.
    let rootEntries = listChildren(of: rootURL)
    if rootEntries.contains(where: { entry in
      let name = entry.lastPathComponent
      return name.hasSuffix(".xcworkspace") || name.hasSuffix(".xcodeproj") || name == "Package.swift"
    }) {
      return .useRoot
    }

    var frontier: [(url: URL, relPrefix: String)] = rootEntries.compactMap { entry in
      let vals = try? entry.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
      guard vals?.isDirectory == true, vals?.isSymbolicLink != true else { return nil }
      let name = entry.lastPathComponent
      guard !name.hasPrefix("."),
        !discoverySkippedDirectoryNames.contains(name),
        !discoveryBundleExtensions.contains(entry.pathExtension)
      else { return nil }
      return (entry, name)
    }

    for depth in 1...max(1, maxDepth) {
      var workspaces: [(rel: String, full: String)] = []
      var projects: [(rel: String, full: String)] = []
      var nextFrontier: [(url: URL, relPrefix: String)] = []

      for item in frontier {
        let children = listChildren(of: item.url)
        for child in children {
          let name = child.lastPathComponent
          let rel = "\(item.relPrefix)/\(name)"
          if name.hasSuffix(".xcworkspace") {
            workspaces.append((rel, rootURL.appendingPathComponent(rel).path))
            continue
          }
          if name.hasSuffix(".xcodeproj") {
            projects.append((rel, rootURL.appendingPathComponent(rel).path))
            continue
          }
          if depth < maxDepth {
            let vals = try? child.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            if vals?.isDirectory == true, vals?.isSymbolicLink != true,
              !name.hasPrefix("."),
              !discoverySkippedDirectoryNames.contains(name),
              !discoveryBundleExtensions.contains(child.pathExtension)
            {
              nextFrontier.append((child, rel))
            }
          }
        }
      }

      if workspaces.count == 1 {
        return .workspace(relativePath: workspaces[0].rel, resolvedPath: workspaces[0].full)
      }
      if workspaces.count > 1 {
        return .ambiguous(candidates: workspaces.map(\.rel))
      }
      if projects.count == 1 {
        return .project(relativePath: projects[0].rel, resolvedPath: projects[0].full)
      }
      if projects.count > 1 {
        return .ambiguous(candidates: projects.map(\.rel))
      }
      frontier = nextFrontier
      if frontier.isEmpty { break }
    }

    return .none
  }

  // MARK: - xcode_list_schemes

  private static func xcodeListSchemesTool() -> HostMCPToolDefinition {
    HostMCPToolDefinition(
      pack: .xcode,
      name: "xcode_list_schemes",
      description: "List available Xcode schemes and targets in the workspace using xcodebuild.",
      inputSchema: [
        "type": "object",
        "properties": [
          "workspace": [
            "type": "string",
            "description": "Optional workspace-relative path to a .xcworkspace.",
          ],
          "project": [
            "type": "string",
            "description": "Optional workspace-relative path to a .xcodeproj.",
          ],
        ],
        "additionalProperties": false,
      ],
      annotations: HostMCPToolAnnotation(
        readOnlyHint: true, destructiveHint: false, idempotentHint: true, openWorldHint: false),
      handler: { ctx, args in
        let xcodebuild = try xcodebuildExecutable(ctx)
        var cmdArgs = ["-list", "-json"]
        let explicitTarget =
          !(args["workspace"]?.stringValue ?? "").isEmpty
          || !(args["project"]?.stringValue ?? "").isEmpty
        var summarySuffix = ""
        if explicitTarget {
          try appendProjectOrWorkspaceArgs(args, ctx: ctx, into: &cmdArgs)
        } else {
          switch discoverDefaultXcodeContainer(in: ctx.workspacePath) {
          case .useRoot, .none:
            break
          case .workspace(let rel, let resolved):
            cmdArgs.append(contentsOf: ["-workspace", resolved])
            summarySuffix = " (\(rel))"
          case .project(let rel, let resolved):
            cmdArgs.append(contentsOf: ["-project", resolved])
            summarySuffix = " (\(rel))"
          case .ambiguous(let candidates):
            throw HostMCPToolError.invalidArgument(
              "Multiple Xcode projects/workspaces found; pass 'workspace' or 'project' explicitly: \(candidates.joined(separator: ", "))"
            )
          }
        }

        let out = try ctx.runHostProcess(
          executable: xcodebuild, arguments: cmdArgs, timeoutSeconds: 45)
        if out.timedOut {
          throw HostMCPToolError.timedOut(command: "xcodebuild -list", seconds: 45)
        }
        guard out.exitCode == 0 else {
          throw HostMCPToolError.processFailed(
            command: "xcodebuild -list", exitCode: out.exitCode, stderr: out.combinedText)
        }
        return .text(out.stdoutText, summary: "Listed Xcode schemes\(summarySuffix)")
      }
    )
  }

  // MARK: - xcode_build

  private static func xcodeBuildTool(jobManager: XcodeJobManager) -> HostMCPToolDefinition {
    HostMCPToolDefinition(
      pack: .xcode,
      name: "xcode_build",
      description:
        "Build an Xcode scheme. Set async: true for long builds and poll with xcode_job_status.",
      inputSchema: [
        "type": "object",
        "properties": [
          "scheme": ["type": "string", "description": "Xcode scheme name to build."],
          "configuration": [
            "type": "string",
            "description": "Build configuration (e.g. 'Debug' or 'Release').",
          ],
          "destination": [
            "type": "string",
            "description": "Optional xcodebuild -destination specifier.",
          ],
          "workspace": [
            "type": "string",
            "description": "Optional workspace-relative .xcworkspace path.",
          ],
          "project": [
            "type": "string",
            "description": "Optional workspace-relative .xcodeproj path.",
          ],
          "derived_data_path": [
            "type": "string",
            "description": "Optional workspace-relative -derivedDataPath (e.g. '.build/xcode-dd') so built artifacts remain inside the workspace.",
          ],
          "build_settings": [
            "type": "object",
            "additionalProperties": ["type": "string"],
            "description": "Optional Xcode build setting overrides (e.g. {\"ENABLE_ON_DEMAND_RESOURCES\": \"NO\"}).",
          ],
          "async": [
            "type": "boolean",
            "description": "Run asynchronously and return a job_id (default: false).",
          ],
        ],
        "required": ["scheme"],
        "additionalProperties": false,
      ],
      annotations: HostMCPToolAnnotation(
        readOnlyHint: false, destructiveHint: false, idempotentHint: false, openWorldHint: false),
      handler: { ctx, args in
        guard let rawScheme = args["scheme"]?.stringValue else {
          throw HostMCPToolError.invalidArgument("'scheme' is required.")
        }
        let scheme = try ctx.validateSafeOptionValue(rawScheme, field: "scheme")
        guard !scheme.contains("=") else {
          throw HostMCPToolError.invalidArgument("'scheme' must not contain '='.")
        }

        var cmdArgs: [String] = []
        try appendProjectOrWorkspaceArgs(args, ctx: ctx, into: &cmdArgs)
        cmdArgs.append(contentsOf: ["-scheme", scheme])

        if let rawConfig = args["configuration"]?.stringValue, !rawConfig.isEmpty {
          let config = try ctx.validateIdentifierToken(rawConfig, allowSlash: false, allowDot: false)
          guard !config.contains("=") else {
            throw HostMCPToolError.invalidArgument("'configuration' must not contain '='.")
          }
          cmdArgs.append(contentsOf: ["-configuration", config])
        }
        if let rawDest = args["destination"]?.stringValue, !rawDest.isEmpty {
          let dest = try ctx.validateSafeOptionValue(rawDest, field: "destination")
          cmdArgs.append(contentsOf: ["-destination", dest])
        }
        var derivedDataKey = "workspace:\(ctx.workspacePath)"
        if let rawDerivedData = args["derived_data_path"]?.stringValue, !rawDerivedData.isEmpty {
          let resolvedDD = try ctx.resolveWorkspaceRelativePath(rawDerivedData, mustExist: false)
          derivedDataKey = resolvedDD
          cmdArgs.append(contentsOf: ["-derivedDataPath", resolvedDD])
        }
        try appendBuildSettingsArgs(args, ctx: ctx, into: &cmdArgs)
        cmdArgs.append("build")

        let xcodebuild = try xcodebuildExecutable(ctx)
        // xcodebuild fails when another one uses the same derived data.
        let turn = "xcodebuild:\(ctx.workspacePath):\(derivedDataKey)"
        if args["async"]?.boolValue == true {
          let jobId = try ToolTurns.take(turn) {
            try jobManager.startJob(
              executable: xcodebuild,
              arguments: cmdArgs,
              cwd: ctx.workspacePath,
              environment: ctx.hostEnvironment,
              scheme: scheme,
              action: "build",
              derivedDataKey: derivedDataKey
            )
          }
          let payload: JSONValue = [
            "job_id": .string(jobId),
            "status": "running",
            "action": "build",
            "scheme": .string(scheme),
          ]
          return .text(payload.prettyJSONString, summary: "Started async xcode_build \(jobId)")
        }

        let out = try ToolTurns.take(turn) {
          try jobManager.prepareForSynchronousBuild(derivedDataKey: derivedDataKey)
          return try ctx.runHostProcess(
            executable: xcodebuild, arguments: cmdArgs, timeoutSeconds: 300,
            maxOutputBytes: 1024 * 1024)
        }
        if out.timedOut {
          throw HostMCPToolError.timedOut(command: "xcodebuild build", seconds: 300)
        }
        let ok = out.exitCode == 0
        return HostMCPToolResult(
          content: [.text(out.combinedText)],
          isError: !ok,
          summary: ok ? "xcode_build '\(scheme)' succeeded" : "xcode_build '\(scheme)' failed (exit \(out.exitCode))"
        )
      }
    )
  }

  // MARK: - xcode_test

  private static func xcodeTestTool(jobManager: XcodeJobManager) -> HostMCPToolDefinition {
    HostMCPToolDefinition(
      pack: .xcode,
      name: "xcode_test",
      description:
        "Run Xcode tests for a scheme. Set async: true for long test suites and poll with xcode_job_status.",
      inputSchema: [
        "type": "object",
        "properties": [
          "scheme": ["type": "string", "description": "Xcode scheme name to test."],
          "destination": [
            "type": "string",
            "description": "Optional xcodebuild -destination specifier.",
          ],
          "onlyTesting": [
            "type": "array",
            "items": ["type": "string"],
            "description": "Optional list of test identifiers (Target/Suite/testMethod).",
          ],
          "workspace": [
            "type": "string",
            "description": "Optional workspace-relative .xcworkspace path.",
          ],
          "project": [
            "type": "string",
            "description": "Optional workspace-relative .xcodeproj path.",
          ],
          "derived_data_path": [
            "type": "string",
            "description": "Optional workspace-relative -derivedDataPath so test/build outputs stay inside the workspace.",
          ],
          "build_settings": [
            "type": "object",
            "additionalProperties": ["type": "string"],
            "description": "Optional Xcode build setting overrides (e.g. {\"ENABLE_ON_DEMAND_RESOURCES\": \"NO\"}).",
          ],
          "async": [
            "type": "boolean",
            "description": "Run asynchronously and return a job_id (default: false).",
          ],
        ],
        "required": ["scheme"],
        "additionalProperties": false,
      ],
      annotations: HostMCPToolAnnotation(
        readOnlyHint: false, destructiveHint: false, idempotentHint: false, openWorldHint: false),
      handler: { ctx, args in
        guard let rawScheme = args["scheme"]?.stringValue else {
          throw HostMCPToolError.invalidArgument("'scheme' is required.")
        }
        let scheme = try ctx.validateSafeOptionValue(rawScheme, field: "scheme")
        guard !scheme.contains("=") else {
          throw HostMCPToolError.invalidArgument("'scheme' must not contain '='.")
        }

        var cmdArgs: [String] = []
        try appendProjectOrWorkspaceArgs(args, ctx: ctx, into: &cmdArgs)
        cmdArgs.append(contentsOf: ["-scheme", scheme])

        if let rawDest = args["destination"]?.stringValue, !rawDest.isEmpty {
          let dest = try ctx.validateSafeOptionValue(rawDest, field: "destination")
          cmdArgs.append(contentsOf: ["-destination", dest])
        }
        var derivedDataKey = "workspace:\(ctx.workspacePath)"
        if let rawDerivedData = args["derived_data_path"]?.stringValue, !rawDerivedData.isEmpty {
          let resolvedDD = try ctx.resolveWorkspaceRelativePath(rawDerivedData, mustExist: false)
          derivedDataKey = resolvedDD
          cmdArgs.append(contentsOf: ["-derivedDataPath", resolvedDD])
        }
        if let rawOnly = args["onlyTesting"] {
          guard let list = rawOnly.stringArrayValue else {
            throw HostMCPToolError.invalidArgument("'onlyTesting' must be an array of strings.")
          }
          for item in list {
            let valid = try ctx.validateIdentifierToken(item, allowSlash: true, allowDot: true)
            cmdArgs.append("-only-testing:\(valid)")
          }
        }
        try appendBuildSettingsArgs(args, ctx: ctx, into: &cmdArgs)
        cmdArgs.append("test")

        let xcodebuild = try xcodebuildExecutable(ctx)
        // xcodebuild fails when another one uses the same derived data.
        let turn = "xcodebuild:\(ctx.workspacePath):\(derivedDataKey)"
        if args["async"]?.boolValue == true {
          let jobId = try ToolTurns.take(turn) {
            try jobManager.startJob(
              executable: xcodebuild,
              arguments: cmdArgs,
              cwd: ctx.workspacePath,
              environment: ctx.hostEnvironment,
              scheme: scheme,
              action: "test",
              derivedDataKey: derivedDataKey
            )
          }
          let payload: JSONValue = [
            "job_id": .string(jobId),
            "status": "running",
            "action": "test",
            "scheme": .string(scheme),
          ]
          return .text(payload.prettyJSONString, summary: "Started async xcode_test \(jobId)")
        }

        let out = try ToolTurns.take(turn) {
          try jobManager.prepareForSynchronousBuild(derivedDataKey: derivedDataKey)
          return try ctx.runHostProcess(
            executable: xcodebuild, arguments: cmdArgs, timeoutSeconds: 300,
            maxOutputBytes: 1024 * 1024)
        }
        if out.timedOut {
          throw HostMCPToolError.timedOut(command: "xcodebuild test", seconds: 300)
        }
        let ok = out.exitCode == 0
        return HostMCPToolResult(
          content: [.text(out.combinedText)],
          isError: !ok,
          summary: ok ? "xcode_test '\(scheme)' passed" : "xcode_test '\(scheme)' failed (exit \(out.exitCode))"
        )
      }
    )
  }

  // MARK: - xcode_job_status

  private static func xcodeJobStatusTool(jobManager: XcodeJobManager) -> HostMCPToolDefinition {
    HostMCPToolDefinition(
      pack: .xcode,
      name: "xcode_job_status",
      description: "Check status and recent log tail of an async xcode_build/xcode_test job, or cancel it.",
      inputSchema: [
        "type": "object",
        "properties": [
          "job_id": ["type": "string", "description": "Job identifier returned by async build/test."],
          "cancel": ["type": "boolean", "description": "Set true to cancel a running job."],
          "tail_lines": [
            "type": "integer",
            "description": "Number of recent log lines to return (default: 120).",
          ],
        ],
        "required": ["job_id"],
        "additionalProperties": false,
      ],
      annotations: HostMCPToolAnnotation(
        readOnlyHint: true, destructiveHint: false, idempotentHint: true, openWorldHint: false),
      handler: { ctx, args in
        guard let rawId = args["job_id"]?.stringValue else {
          throw HostMCPToolError.invalidArgument("'job_id' is required.")
        }
        let jobId = try ctx.validateIdentifierToken(rawId, allowSlash: false, allowDot: false)
        let cancel = args["cancel"]?.boolValue ?? false
        let tailLines = args["tail_lines"]?.intValue ?? 120
        let status = try jobManager.status(jobId: jobId, cancel: cancel, tailLines: tailLines)
        let stateLabel = status.objectValue?["status"]?.stringValue ?? "unknown"
        return .text(status.prettyJSONString, summary: "Xcode job \(jobId) (\(stateLabel))")
      }
    )
  }

  // MARK: - simctl_list_devices

  private static func simctlListDevicesTool() -> HostMCPToolDefinition {
    HostMCPToolDefinition(
      pack: .xcode,
      name: "simctl_list_devices",
      description: "List available iOS/watchOS/tvOS/visionOS simulators via xcrun simctl.",
      inputSchema: [
        "type": "object",
        "properties": [:],
        "additionalProperties": false,
      ],
      annotations: HostMCPToolAnnotation(
        readOnlyHint: true, destructiveHint: false, idempotentHint: true, openWorldHint: false),
      handler: { ctx, _ in
        let xcrun = try xcrunExecutable(ctx)
        let out = try ctx.runHostProcess(
          executable: xcrun,
          arguments: ["simctl", "list", "devices", "available", "--json"],
          timeoutSeconds: 30)
        if out.timedOut {
          throw HostMCPToolError.timedOut(command: "xcrun simctl list", seconds: 30)
        }
        guard out.exitCode == 0 else {
          throw HostMCPToolError.processFailed(
            command: "xcrun simctl list", exitCode: out.exitCode, stderr: out.combinedText)
        }

        guard
          let parsed = try? JSONDecoder().decode(JSONValue.self, from: out.stdout),
          let devicesByRuntime = parsed.objectValue?["devices"]?.objectValue
        else {
          return .text(out.stdoutText, summary: "Listed simulators")
        }

        var summarized: [JSONValue] = []
        for runtimeKey in devicesByRuntime.keys.sorted() {
          let shortRuntime = runtimeKey.replacingOccurrences(
            of: "com.apple.CoreSimulator.SimRuntime.", with: "")
          for dev in devicesByRuntime[runtimeKey]?.arrayValue ?? [] {
            guard let obj = dev.objectValue else { continue }
            let name = obj["name"]?.stringValue ?? "Unknown"
            let udid = obj["udid"]?.stringValue ?? ""
            let state = obj["state"]?.stringValue ?? "Unknown"
            summarized.append([
              "name": .string(name),
              "udid": .string(udid),
              "state": .string(state),
              "runtime": .string(shortRuntime),
            ])
          }
        }
        let payload: JSONValue = [
          "count": .int(summarized.count),
          "devices": .array(summarized),
        ]
        return .text(payload.prettyJSONString, summary: "Found \(summarized.count) available simulators")
      }
    )
  }

  // MARK: - simctl_boot

  private static func simctlBootTool() -> HostMCPToolDefinition {
    HostMCPToolDefinition(
      pack: .xcode,
      name: "simctl_boot",
      description: "Boot an Apple Simulator by UDID.",
      inputSchema: [
        "type": "object",
        "properties": [
          "udid": ["type": "string", "description": "Simulator UDID or 'booted'."]
        ],
        "required": ["udid"],
        "additionalProperties": false,
      ],
      annotations: HostMCPToolAnnotation(
        readOnlyHint: false, destructiveHint: false, idempotentHint: true, openWorldHint: false),
      handler: { ctx, args in
        guard let rawUDID = args["udid"]?.stringValue else {
          throw HostMCPToolError.invalidArgument("'udid' is required.")
        }
        let udid = try ctx.validateIdentifierToken(rawUDID, allowSlash: false, allowDot: false)
        let xcrun = try xcrunExecutable(ctx)
        let out = try ctx.runHostProcess(
          executable: xcrun, arguments: ["simctl", "boot", udid], timeoutSeconds: 60)
        if out.timedOut {
          throw HostMCPToolError.timedOut(command: "xcrun simctl boot", seconds: 60)
        }
        if out.exitCode != 0 {
          let combined = out.combinedText
          if combined.localizedCaseInsensitiveContains("current state: Booted") {
            return .text("Simulator \(udid) is already booted.", summary: "Simulator already booted")
          }
          throw HostMCPToolError.processFailed(
            command: "xcrun simctl boot", exitCode: out.exitCode, stderr: combined)
        }
        return .text("Booted simulator \(udid).", summary: "Booted simulator \(udid)")
      }
    )
  }

  // MARK: - simctl_install_launch

  private static func simctlInstallLaunchTool() -> HostMCPToolDefinition {
    HostMCPToolDefinition(
      pack: .xcode,
      name: "simctl_install_launch",
      description:
        "Install a workspace-local .app bundle onto a simulator and/or launch an app by bundle_id.",
      inputSchema: [
        "type": "object",
        "properties": [
          "udid": ["type": "string", "description": "Simulator UDID or 'booted'."],
          "app_path": [
            "type": "string",
            "description": "Optional workspace-relative path to a built .app bundle.",
          ],
          "bundle_id": [
            "type": "string",
            "description": "Optional app bundle identifier to launch.",
          ],
        ],
        "required": ["udid"],
        "additionalProperties": false,
      ],
      annotations: HostMCPToolAnnotation(
        readOnlyHint: false, destructiveHint: false, idempotentHint: false, openWorldHint: false),
      handler: { ctx, args in
        guard let rawUDID = args["udid"]?.stringValue else {
          throw HostMCPToolError.invalidArgument("'udid' is required.")
        }
        let udid = try ctx.validateIdentifierToken(rawUDID, allowSlash: false, allowDot: false)
        let rawAppPath = args["app_path"]?.stringValue
        let rawBundleId = args["bundle_id"]?.stringValue
        guard (rawAppPath?.isEmpty == false) || (rawBundleId?.isEmpty == false) else {
          throw HostMCPToolError.invalidArgument(
            "Provide at least one of 'app_path' or 'bundle_id'.")
        }

        let xcrun = try xcrunExecutable(ctx)
        var logs: [String] = []

        if let rawAppPath, !rawAppPath.isEmpty {
          let resolved = try ctx.resolveWorkspaceRelativePath(rawAppPath, mustExist: true)
          guard resolved.hasSuffix(".app") else {
            throw HostMCPToolError.invalidArgument("'app_path' must point to a .app bundle.")
          }
          let installOut = try ctx.runHostProcess(
            executable: xcrun, arguments: ["simctl", "install", udid, resolved], timeoutSeconds: 90)
          if installOut.timedOut {
            throw HostMCPToolError.timedOut(command: "xcrun simctl install", seconds: 90)
          }
          guard installOut.exitCode == 0 else {
            throw HostMCPToolError.processFailed(
              command: "xcrun simctl install", exitCode: installOut.exitCode,
              stderr: installOut.combinedText)
          }
          logs.append("Installed \(resolved) onto \(udid).")
        }

        if let rawBundleId, !rawBundleId.isEmpty {
          let bundleId = try ctx.validateIdentifierToken(
            rawBundleId, allowSlash: false, allowDot: true)
          let launchOut = try ctx.runHostProcess(
            executable: xcrun, arguments: ["simctl", "launch", udid, bundleId], timeoutSeconds: 45)
          if launchOut.timedOut {
            throw HostMCPToolError.timedOut(command: "xcrun simctl launch", seconds: 45)
          }
          guard launchOut.exitCode == 0 else {
            throw HostMCPToolError.processFailed(
              command: "xcrun simctl launch", exitCode: launchOut.exitCode,
              stderr: launchOut.combinedText)
          }
          let detail = launchOut.combinedText.trimmingCharacters(in: .whitespacesAndNewlines)
          logs.append(detail.isEmpty ? "Launched \(bundleId) on \(udid)." : detail)
        }

        return .text(logs.joined(separator: "\n"), summary: "Simulator install/launch succeeded")
      }
    )
  }

  // MARK: - simctl_screenshot

  private static func simctlScreenshotTool() -> HostMCPToolDefinition {
    HostMCPToolDefinition(
      pack: .xcode,
      name: "simctl_screenshot",
      description: "Capture a PNG screenshot from a booted Apple Simulator.",
      inputSchema: [
        "type": "object",
        "properties": [
          "udid": [
            "type": "string",
            "description": "Simulator UDID (default: 'booted').",
          ]
        ],
        "additionalProperties": false,
      ],
      annotations: HostMCPToolAnnotation(
        readOnlyHint: true, destructiveHint: false, idempotentHint: true, openWorldHint: false),
      handler: { ctx, args in
        let rawUDID = args["udid"]?.stringValue ?? "booted"
        let udid = try ctx.validateIdentifierToken(rawUDID, allowSlash: false, allowDot: false)
        let xcrun = try xcrunExecutable(ctx)

        let tmpFile = FileManager.default.temporaryDirectory
          .appendingPathComponent("simshot-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: tmpFile) }

        let out = try ctx.runHostProcess(
          executable: xcrun,
          arguments: ["simctl", "io", udid, "screenshot", tmpFile.path],
          timeoutSeconds: 30)
        if out.timedOut {
          throw HostMCPToolError.timedOut(command: "xcrun simctl io screenshot", seconds: 30)
        }
        guard out.exitCode == 0 else {
          throw HostMCPToolError.processFailed(
            command: "xcrun simctl io screenshot", exitCode: out.exitCode,
            stderr: out.combinedText)
        }
        guard let pngData = try? Data(contentsOf: tmpFile), !pngData.isEmpty else {
          throw HostMCPToolError.executionFailed("Screenshot file was empty or unreadable.")
        }
        return HostMCPToolResult(
          content: [
            .image(
              base64: pngData.base64EncodedString(),
              mimeType: "image/png",
              rawPNGData: pngData
            ),
            .text("Captured simulator screenshot for \(udid) (\(pngData.count) bytes)."),
          ],
          isError: false,
          summary: "Simulator screenshot (\(pngData.count) bytes)"
        )
      }
    )
  }
}
