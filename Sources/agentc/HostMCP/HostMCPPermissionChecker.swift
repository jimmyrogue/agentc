import AgentIsolation
import Foundation

#if canImport(Darwin)
  import Darwin
#elseif canImport(Glibc)
  import Glibc
#elseif canImport(Musl)
  import Musl
#endif
#if canImport(AppKit)
  import AppKit
#endif
#if canImport(Security)
  import Security
#endif

// MARK: - Host Permission & Readiness Diagnostics

enum HostPermissionStatus: String, Sendable, Equatable {
  case ok
  case warning
  case error
}

enum HostProtectedFolder: String, Sendable, Equatable {
  case desktop = "Desktop"
  case documents = "Documents"
  case downloads = "Downloads"

  var localizedZhName: String {
    switch self {
    case .desktop: return "桌面文件夹"
    case .documents: return "文稿文件夹"
    case .downloads: return "下载文件夹"
    }
  }

  var localizedEnName: String {
    switch self {
    case .desktop: return "Desktop Folder"
    case .documents: return "Documents Folder"
    case .downloads: return "Downloads Folder"
    }
  }
}

struct HostCodeSignatureInfo: Sendable, Equatable {
  let signingIdentifier: String?
  let teamIdentifier: String?
  let isAdHoc: Bool
}

struct HostPermissionCheckItem: Sendable, Equatable, Identifiable {
  enum Action: Sendable, Equatable {
    case openSystemSettings(urlString: String, labelZh: String, labelEn: String)
    case copyCommand(command: String, labelZh: String, labelEn: String)
    case requestFolderAccess(path: String, labelZh: String, labelEn: String)
    case requestXcodeApproval(workspacePath: String, labelZh: String, labelEn: String)
  }

  let id: String
  let status: HostPermissionStatus
  let titleZh: String
  let titleEn: String
  let detailZh: String
  let detailEn: String
  let actions: [Action]
}

struct HostMCPPermissionReport: Sendable, Equatable {
  let workspacePath: String
  let protectedFolder: HostProtectedFolder?
  let hasFullDiskAccess: Bool
  let signature: HostCodeSignatureInfo
  let items: [HostPermissionCheckItem]
  let checkedAt: Date

  var hasIssues: Bool {
    items.contains { $0.status != .ok }
  }

  var hasErrors: Bool {
    items.contains { $0.status == .error }
  }
}

struct XcodeMCPServerStatusSnapshot: Sendable, Equatable {
  struct PermittedAgent: Sendable, Equatable {
    let signingIdentifier: String?
    let teamIdentifier: String?
  }

  struct PendingRequest: Sendable, Equatable {
    let id: String
    let description: String?
  }

  let running: Bool
  let permissionEnabled: Bool
  let unsafeAlwaysAllowAllAgents: Bool
  let permittedAgents: [PermittedAgent]
  let permittedFolders: [String]
  let pendingRequests: [PendingRequest]
}

struct XcodeApprovalAttemptResult: Sendable, Equatable {
  enum Outcome: Sendable, Equatable {
    case approved
    case pending(requestId: String, command: String)
    case triggered
    case failed(String)
  }

  let outcome: Outcome
  let targetPath: String?
}

enum HostMCPPermissionChecker {
  static let filesAndFoldersSettingsURL =
    "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders"
  static let fullDiskAccessSettingsURL =
    "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles"

  // MARK: - Full Report

  static func inspect(
    workspacePath: String,
    settings: HostMCPSettings,
    includeXcodeServerProbe: Bool = true
  ) -> HostMCPPermissionReport {
    let homeDir = FileManager.default.homeDirectoryForCurrentUser.path
    let protectedFolder = detectProtectedFolder(workspacePath: workspacePath, homeDirectory: homeDir)
    let hasFDA = probeFullDiskAccess(homeDirectory: homeDir)
    let signature = currentProcessSignature()

    var items: [HostPermissionCheckItem] = []

    // 1. Protected folder TCC check (Desktop / Documents / Downloads)
    items.append(
      evaluateProtectedFolder(
        workspacePath: workspacePath,
        homeDirectory: homeDir,
        protectedFolder: protectedFolder,
        hasFullDiskAccess: hasFDA,
        xcodeEnabled: settings.effectivePacks.contains(.xcode)
      )
    )

    // 2. Code signature & Xcode IDE MCP authorization
    let xcodeIDEEnabled = settings.effectiveExternalServers.contains { server in
      server.name == "xcode_ide"
        || (server.arguments?.contains("mcpbridge") == true)
    }
    if xcodeIDEEnabled {
      let xcodeStatus = includeXcodeServerProbe ? queryXcodeMCPServerStatus() : nil
      items.append(
        evaluateXcodeMCPAuthorization(
          workspacePath: workspacePath,
          signature: signature,
          serverStatus: xcodeStatus
        )
      )
    }

    // 3. Physical iOS device toolchain check (only when Device pack is enabled)
    if settings.effectivePacks.contains(.device) {
      items.append(evaluateDeviceToolchain())
    }

    return HostMCPPermissionReport(
      workspacePath: workspacePath,
      protectedFolder: protectedFolder,
      hasFullDiskAccess: hasFDA,
      signature: signature,
      items: items,
      checkedAt: Date()
    )
  }

  // MARK: - Protected Folder Detection & Probe

  static func detectProtectedFolder(
    workspacePath: String,
    homeDirectory: String = FileManager.default.homeDirectoryForCurrentUser.path
  ) -> HostProtectedFolder? {
    let trimmed = workspacePath.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return nil }
    let canonicalWorkspace = URL(fileURLWithPath: trimmed)
      .resolvingSymlinksInPath()
      .standardizedFileURL.path
    let canonicalHome = URL(fileURLWithPath: homeDirectory)
      .resolvingSymlinksInPath()
      .standardizedFileURL.path

    for folder in [HostProtectedFolder.desktop, .documents, .downloads] {
      let prefix = "\(canonicalHome)/\(folder.rawValue)"
      if canonicalWorkspace == prefix || canonicalWorkspace.hasPrefix(prefix + "/") {
        return folder
      }
    }
    return nil
  }

  /// Checks whether the current process can open and list `path` without hitting TCC EPERM/EACCES.
  static func canReadDirectory(_ path: String) -> (readable: Bool, errnoCode: Int32) {
    #if canImport(Darwin)
      guard let dir = opendir(path) else {
        return (false, errno)
      }
      closedir(dir)
      return (true, 0)
    #else
      return (FileManager.default.isReadableFile(atPath: path), 0)
    #endif
  }

  /// Triggers a harmless directory listing so macOS prompts for TCC folder consent when undetermined.
  @discardableResult
  static func requestFolderAccess(path: String) -> Bool {
    _ = try? FileManager.default.contentsOfDirectory(atPath: path)
    return canReadDirectory(path).readable
  }

  /// Non-destructive heuristic for macOS Full Disk Access: tests read-only open of
  /// system TCC-protected paths (`/Library/Application Support/com.apple.TCC/TCC.db` first).
  static func probeFullDiskAccess(
    homeDirectory: String = FileManager.default.homeDirectoryForCurrentUser.path
  ) -> Bool {
    #if canImport(Darwin)
      let candidates = [
        "/Library/Application Support/com.apple.TCC/TCC.db",
        "\(homeDirectory)/Library/Safari/Bookmarks.plist",
        "\(homeDirectory)/Library/Application Support/com.apple.TCC/TCC.db",
      ]
      for path in candidates {
        let fd = Darwin.open(path, O_RDONLY)
        if fd >= 0 {
          Darwin.close(fd)
          return true
        }
      }
      return false
    #else
      return true
    #endif
  }

  private static func evaluateProtectedFolder(
    workspacePath: String,
    homeDirectory: String,
    protectedFolder: HostProtectedFolder?,
    hasFullDiskAccess: Bool,
    xcodeEnabled: Bool
  ) -> HostPermissionCheckItem {
    guard let folder = protectedFolder else {
      return HostPermissionCheckItem(
        id: "tcc-folder",
        status: .ok,
        titleZh: "目录访问权限",
        titleEn: "Folder Access",
        detailZh: "当前项目不在桌面/文稿/下载等系统受保护目录中，无需额外授权。",
        detailEn: "Workspace is outside macOS protected folders (Desktop/Documents/Downloads).",
        actions: []
      )
    }

    let folderRoot = URL(fileURLWithPath: homeDirectory)
      .appendingPathComponent(folder.rawValue).path
    let folderProbe = canReadDirectory(folderRoot)
    let wsProbe = canReadDirectory(workspacePath)

    if !folderProbe.readable || !wsProbe.readable {
      let probeTarget = !wsProbe.readable ? workspacePath : folderRoot
      return HostPermissionCheckItem(
        id: "tcc-folder",
        status: .error,
        titleZh: "无法访问\(folder.localizedZhName)",
        titleEn: "No access to the \(folder.localizedEnName)",
        detailZh:
          "请允许 agentc 和你的终端访问，否则文件读取和 Xcode 构建会失败。",
        detailEn:
          "Allow agentc and your terminal, or file access and Xcode builds will fail.",
        actions: [
          .requestFolderAccess(
            path: probeTarget,
            labelZh: "请求授权",
            labelEn: "Request Access"
          ),
          .openSystemSettings(
            urlString: filesAndFoldersSettingsURL,
            labelZh: "文件与文件夹",
            labelEn: "Files & Folders"
          ),
          .openSystemSettings(
            urlString: fullDiskAccessSettingsURL,
            labelZh: "完全磁盘访问",
            labelEn: "Full Disk Access"
          ),
        ]
      )
    }

    if xcodeEnabled && !hasFullDiskAccess {
      return HostPermissionCheckItem(
        id: "tcc-folder",
        status: .warning,
        titleZh: "建议开启完全磁盘访问",
        titleEn: "Full Disk Access recommended",
        detailZh:
          "项目在 ~/\(folder.rawValue)，缺少此权限时 Xcode 构建可能失败。请为 agentc 和你的终端开启。",
        detailEn:
          "Xcode builds in ~/\(folder.rawValue) may fail without it. Turn it on for agentc and your terminal.",
        actions: [
          .openSystemSettings(
            urlString: fullDiskAccessSettingsURL,
            labelZh: "完全磁盘访问",
            labelEn: "Full Disk Access"
          ),
          .openSystemSettings(
            urlString: filesAndFoldersSettingsURL,
            labelZh: "文件与文件夹",
            labelEn: "Files & Folders"
          ),
        ]
      )
    }

    return HostPermissionCheckItem(
      id: "tcc-folder",
      status: .ok,
      titleZh: "「\(folder.localizedZhName)」权限正常",
      titleEn: "\(folder.localizedEnName) Access OK",
      detailZh: hasFullDiskAccess
        ? "agentc 已具备完全磁盘访问权限，可稳定读取 ~/\(folder.rawValue) 并运行 Xcode 构建。"
        : "agentc 已可读取 ~/\(folder.rawValue) 下的项目文件。",
      detailEn: hasFullDiskAccess
        ? "agentc has Full Disk Access for ~/\(folder.rawValue) and Xcode subprocess builds."
        : "agentc can read workspace files under ~/\(folder.rawValue).",
      actions: []
    )
  }

  // MARK: - Code Signature & Xcode MCP Server Authorization

  static func currentProcessSignature() -> HostCodeSignatureInfo {
    #if canImport(Security)
      var code: SecCode?
      guard SecCodeCopySelf(SecCSFlags(), &code) == errSecSuccess, let selfCode = code else {
        return HostCodeSignatureInfo(signingIdentifier: nil, teamIdentifier: nil, isAdHoc: true)
      }
      var staticCode: SecStaticCode?
      guard
        SecCodeCopyStaticCode(selfCode, SecCSFlags(), &staticCode) == errSecSuccess,
        let sCode = staticCode
      else {
        return HostCodeSignatureInfo(signingIdentifier: nil, teamIdentifier: nil, isAdHoc: true)
      }
      var infoCF: CFDictionary?
      let status = SecCodeCopySigningInformation(
        sCode,
        SecCSFlags(rawValue: kSecCSSigningInformation),
        &infoCF
      )
      guard status == errSecSuccess, let info = infoCF as? [String: Any] else {
        return HostCodeSignatureInfo(signingIdentifier: nil, teamIdentifier: nil, isAdHoc: true)
      }
      let identifier = info[kSecCodeInfoIdentifier as String] as? String
      let teamID = info[kSecCodeInfoTeamIdentifier as String] as? String
      let flags = (info[kSecCodeInfoFlags as String] as? UInt32) ?? 0
      let adhocFlag = (flags & 0x0002) != 0
      let isAdHoc = adhocFlag || (teamID == nil || teamID?.isEmpty == true)
      return HostCodeSignatureInfo(
        signingIdentifier: identifier,
        teamIdentifier: teamID,
        isAdHoc: isAdHoc
      )
    #else
      return HostCodeSignatureInfo(signingIdentifier: nil, teamIdentifier: nil, isAdHoc: true)
    #endif
  }

  static func queryXcodeMCPServerStatus(timeoutSeconds: TimeInterval = 3.0)
    -> XcodeMCPServerStatusSnapshot?
  {
    guard let xcrun = HostCommandResolver.resolve("xcrun") else { return nil }
    let proc = Process()
    proc.executableURL = URL(fileURLWithPath: xcrun)
    proc.arguments = ["mcp-server", "status", "--format", "json"]
    proc.standardInput = FileHandle.nullDevice
    let outPipe = Pipe()
    let errPipe = Pipe()
    proc.standardOutput = outPipe
    proc.standardError = errPipe

    let sem = DispatchSemaphore(value: 0)
    proc.terminationHandler = { _ in sem.signal() }
    do {
      try proc.run()
    } catch {
      return nil
    }
    try? outPipe.fileHandleForWriting.close()
    try? errPipe.fileHandleForWriting.close()

    if sem.wait(timeout: .now() + .milliseconds(Int(timeoutSeconds * 1000))) == .timedOut {
      proc.terminate()
      try? outPipe.fileHandleForReading.close()
      try? errPipe.fileHandleForReading.close()
      return nil
    }
    let data = outPipe.fileHandleForReading.readDataToEndOfFile()
    try? outPipe.fileHandleForReading.close()
    try? errPipe.fileHandleForReading.close()
    guard proc.terminationStatus == 0, !data.isEmpty else { return nil }
    return parseXcodeMCPStatusJSON(data)
  }

  static func parseXcodeMCPStatusJSON(_ data: Data) -> XcodeMCPServerStatusSnapshot? {
    guard let root = try? JSONDecoder().decode(JSONValue.self, from: data),
      let obj = root.objectValue
    else {
      return nil
    }
    let running = obj["running"]?.boolValue ?? false
    let permObj = obj["permission"]?.objectValue
    let permEnabled = permObj?["enabled"]?.boolValue ?? false
    let unsafeAll = permObj?["unsafeAlwaysAllowAllAgents"]?.boolValue ?? false

    var agents: [XcodeMCPServerStatusSnapshot.PermittedAgent] = []
    for item in permObj?["permittedAgents"]?.arrayValue ?? [] {
      let signed = item.objectValue?["trust"]?.objectValue?["signed"]?.objectValue
      agents.append(
        .init(
          signingIdentifier: signed?["signingIdentifier"]?.stringValue,
          teamIdentifier: signed?["teamIdentifier"]?.stringValue
        )
      )
    }

    var folders: [String] = []
    for item in permObj?["permittedFolders"]?.arrayValue ?? [] {
      if let rootPath = item.objectValue?["subtreeRoot"]?.stringValue, !rootPath.isEmpty {
        folders.append(rootPath)
      }
    }

    var pending: [XcodeMCPServerStatusSnapshot.PendingRequest] = []
    for key in ["pendingRequests", "pendingAgentRequests", "pendingFolderRequests"] {
      for item in permObj?[key]?.arrayValue ?? [] {
        if let id = item.objectValue?["id"]?.stringValue, !id.isEmpty {
          let desc =
            item.objectValue?["description"]?.stringValue
            ?? item.objectValue?["subtreeRoot"]?.stringValue
          pending.append(.init(id: id, description: desc))
        }
      }
    }

    return XcodeMCPServerStatusSnapshot(
      running: running,
      permissionEnabled: permEnabled,
      unsafeAlwaysAllowAllAgents: unsafeAll,
      permittedAgents: agents,
      permittedFolders: folders,
      pendingRequests: pending
    )
  }

  static func evaluateXcodeMCPAuthorization(
    workspacePath: String,
    signature: HostCodeSignatureInfo,
    serverStatus: XcodeMCPServerStatusSnapshot?
  ) -> HostPermissionCheckItem {
    if signature.isAdHoc {
      return HostPermissionCheckItem(
        id: "xcode-mcp-auth",
        status: .error,
        titleZh: "Xcode IDE 需要正式签名",
        titleEn: "Xcode IDE needs a signed app",
        detailZh:
          "请用开发者证书重新安装：./build-app.sh --sign \"Developer ID ...\" --install",
        detailEn:
          "Reinstall with a developer certificate: ./build-app.sh --sign \"Developer ID ...\" --install",
        actions: []
      )
    }

    guard let status = serverStatus else {
      return HostPermissionCheckItem(
        id: "xcode-mcp-auth",
        status: .warning,
        titleZh: "无法读取 Xcode MCP 状态",
        titleEn: "Can't read Xcode MCP status",
        detailZh: "请确认 Xcode 版本支持 MCP。",
        detailEn: "Check that your Xcode version supports MCP.",
        actions: [
          .copyCommand(
            command: "xcrun mcp-server status",
            labelZh: "复制命令",
            labelEn: "Copy Command"
          )
        ]
      )
    }

    if status.unsafeAlwaysAllowAllAgents {
      return HostPermissionCheckItem(
        id: "xcode-mcp-auth",
        status: .ok,
        titleZh: "Xcode IDE 扩展已授权",
        titleEn: "Xcode IDE MCP Authorized",
        detailZh: "Xcode MCP 服务器已开启全放行模式。",
        detailEn: "Xcode MCP server allows all local agents.",
        actions: []
      )
    }

    let agentApproved = status.permittedAgents.contains { agent in
      agent.signingIdentifier == signature.signingIdentifier
        && agent.teamIdentifier == signature.teamIdentifier
    }

    if !agentApproved {
      var actions: [HostPermissionCheckItem.Action] = [
        .requestXcodeApproval(
          workspacePath: workspacePath,
          labelZh: "请求批准",
          labelEn: "Request Approval"
        )
      ]
      if let firstPending = status.pendingRequests.first {
        actions.append(
          .copyCommand(
            command: "sudo xcrun mcp-server approve \(firstPending.id) --always",
            labelZh: "复制命令",
            labelEn: "Copy Command"
          )
        )
      } else {
        actions.append(
          .copyCommand(
            command: "xcrun mcp-server status",
            labelZh: "复制命令",
            labelEn: "Copy Command"
          )
        )
      }
      let teamText = signature.teamIdentifier ?? "unknown"
      let idText = signature.signingIdentifier ?? "agentc"
      return HostPermissionCheckItem(
        id: "xcode-mcp-auth",
        status: .warning,
        titleZh: "Xcode 尚未批准 agentc",
        titleEn: "Xcode hasn't approved agentc",
        detailZh:
          "请求批准后，在 Xcode 弹窗中确认（\(idText) / \(teamText)）。",
        detailEn:
          "Request approval, then confirm in Xcode (\(idText) / \(teamText)).",
        actions: actions
      )
    }

    let normWorkspace = URL(fileURLWithPath: workspacePath)
      .resolvingSymlinksInPath()
      .standardizedFileURL.path
    let folderApproved = status.permittedFolders.contains { rawFolder in
      let normFolder = URL(fileURLWithPath: rawFolder)
        .resolvingSymlinksInPath()
        .standardizedFileURL.path
      return normWorkspace == normFolder
        || normWorkspace.hasPrefix(normFolder + "/")
        || normFolder.hasPrefix(normWorkspace + "/")
    }

    if !folderApproved {
      return HostPermissionCheckItem(
        id: "xcode-mcp-auth",
        status: .warning,
        titleZh: "Xcode 尚未允许此项目",
        titleEn: "Xcode hasn't allowed this project",
        detailZh: "在终端运行复制的命令即可。",
        detailEn: "Run the copied command in Terminal.",
        actions: [
          .copyCommand(
            command: "sudo xcrun mcp-server allow-folder \"\(normWorkspace)\" --always",
            labelZh: "复制命令",
            labelEn: "Copy Command"
          )
        ]
      )
    }

    return HostPermissionCheckItem(
      id: "xcode-mcp-auth",
      status: .ok,
      titleZh: "Xcode IDE 扩展已就绪",
      titleEn: "Xcode IDE MCP Ready",
      detailZh: "agentc 正式签名与当前项目目录均已获得 Xcode MCP 批准。",
      detailEn: "Both agentc's code signature and this workspace folder are approved by Xcode MCP.",
      actions: []
    )
  }

  // MARK: - Trigger Xcode MCP Approval Directly From Signed App

  static func findXcodeWorkspaceOrProject(in workspacePath: String) -> String? {
    let fm = FileManager.default
    let rootURL = URL(fileURLWithPath: workspacePath)
      .resolvingSymlinksInPath()
      .standardizedFileURL
    let skippedDirs: Set<String> = [
      ".git", ".build", "DerivedData", "Pods", "node_modules", ".claude", ".swiftpm", "Carthage",
    ]

    var workspaces: [(depth: Int, path: String)] = []
    var projects: [(depth: Int, path: String)] = []

    func scan(dir: URL, depth: Int) {
      guard depth <= 2,
        let entries = try? fm.contentsOfDirectory(
          at: dir,
          includingPropertiesForKeys: [.isDirectoryKey],
          options: [.skipsHiddenFiles]
        )
      else { return }

      for item in entries.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
        let name = item.lastPathComponent
        if skippedDirs.contains(name) { continue }
        let ext = item.pathExtension.lowercased()
        if ext == "xcworkspace" {
          if name != "project.xcworkspace" {
            workspaces.append((depth, item.resolvingSymlinksInPath().standardizedFileURL.path))
          }
          continue
        }
        if ext == "xcodeproj" {
          projects.append((depth, item.resolvingSymlinksInPath().standardizedFileURL.path))
          continue
        }
        let isDir = (try? item.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
        if isDir && depth < 2 {
          scan(dir: item, depth: depth + 1)
        }
      }
    }

    scan(dir: rootURL, depth: 0)
    if let bestWorkspace = workspaces.sorted(by: {
      ($0.depth, $0.path) < ($1.depth, $1.path)
    }).first {
      return bestWorkspace.path
    }
    if let bestProject = projects.sorted(by: {
      ($0.depth, $0.path) < ($1.depth, $1.path)
    }).first {
      return bestProject.path
    }
    return nil
  }

  /// Launches `xcrun mcpbridge` directly from the current signed `agentc` process and calls
  /// `XcodeOpenWorkspace` to trigger Xcode's agent approval dialog or headless pending request.
  static func requestXcodeMCPApproval(
    workspacePath: String,
    timeoutSeconds: TimeInterval = 20
  ) -> XcodeApprovalAttemptResult {
    guard let xcrun = HostCommandResolver.resolve("xcrun") else {
      return XcodeApprovalAttemptResult(
        outcome: .failed("未找到 xcrun，请先安装 Xcode 命令行工具。"),
        targetPath: nil
      )
    }

    let targetPath = findXcodeWorkspaceOrProject(in: workspacePath) ?? workspacePath
    let proc = Process()
    proc.executableURL = URL(fileURLWithPath: xcrun)
    proc.arguments = ["mcpbridge"]
    proc.currentDirectoryURL = URL(fileURLWithPath: workspacePath)

    // Work around Xcode 27.3 mcpbridge's multi-connection routing bug: unpinned `XcodeOpenWorkspace`
    // pre-calls `XcodeListWorkspaces` on XcodeService, which fails for unapproved agents before the
    // approval gate is ever reached. Pinning `MCP_XCODE_PID` routes `XcodeOpenWorkspace` directly.
    var env = ProcessInfo.processInfo.environment
    if let pinnedPID = resolveRunningXcodeServiceOrAppPID() {
      env["MCP_XCODE_PID"] = "\(pinnedPID)"
    }
    proc.environment = env

    let inPipe = Pipe()
    let outPipe = Pipe()
    let errPipe = Pipe()
    proc.standardInput = inPipe
    proc.standardOutput = outPipe
    proc.standardError = errPipe

    do {
      try proc.run()
    } catch {
      return XcodeApprovalAttemptResult(
        outcome: .failed("启动 xcrun mcpbridge 失败：\(error.localizedDescription)"),
        targetPath: targetPath
      )
    }
    try? inPipe.fileHandleForReading.close()
    try? outPipe.fileHandleForWriting.close()
    try? errPipe.fileHandleForWriting.close()

    defer {
      if proc.isRunning {
        proc.terminate()
        usleep(100_000)
        if proc.isRunning {
          _ = kill(proc.processIdentifier, SIGKILL)
        }
      }
      try? inPipe.fileHandleForWriting.close()
      try? outPipe.fileHandleForReading.close()
      try? errPipe.fileHandleForReading.close()
    }

    // Drain stderr so mcpbridge never blocks on stderr pipe.
    let errFD = errPipe.fileHandleForReading.fileDescriptor
    DispatchQueue.global(qos: .utility).async {
      var buf = [UInt8](repeating: 0, count: 2048)
      while read(errFD, &buf, buf.count) > 0 {}
    }

    let writeFD = inPipe.fileHandleForWriting.fileDescriptor
    let readFD = outPipe.fileHandleForReading.fileDescriptor
    var framing = MCPMessageFraming()

    func sendJSON(_ obj: JSONRPCRequest) -> Bool {
      let encoder = JSONEncoder()
      encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
      guard var data = try? encoder.encode(obj) else { return false }
      data.append(0x0A)
      return data.withUnsafeBytes { ptr in
        guard let base = ptr.baseAddress else { return false }
        var written = 0
        while written < ptr.count {
          let n = write(writeFD, base.advanced(by: written), ptr.count - written)
          if n > 0 {
            written += n
          } else if n < 0 && errno == EINTR {
            continue
          } else {
            return false
          }
        }
        return true
      }
    }

    func waitResponse(expectedID: JSONRPCID, seconds: TimeInterval) -> JSONRPCResponse? {
      let decoder = JSONDecoder()
      let deadline = Date().addingTimeInterval(seconds)
      var rawBuf = [UInt8](repeating: 0, count: 8192)
      while true {
        if let msgs = try? framing.drainMessages() {
          for msg in msgs {
            if let resp = try? decoder.decode(JSONRPCResponse.self, from: msg.payload),
              resp.id == expectedID,
              resp.result != nil || resp.error != nil
            {
              return resp
            }
          }
        }
        let rem = deadline.timeIntervalSinceNow
        if rem <= 0 { return nil }
        var pfd = pollfd(fd: readFD, events: Int16(POLLIN), revents: 0)
        let rc = poll(&pfd, 1, Int32(min(150, max(10, Int(rem * 1000)))))
        if rc <= 0 { continue }
        let n = rawBuf.withUnsafeMutableBytes { read(readFD, $0.baseAddress, $0.count) }
        if n > 0 {
          try? framing.append(Data(rawBuf.prefix(n)))
        } else if n == 0 {
          return nil
        }
      }
    }

    let initReq = JSONRPCRequest(
      jsonrpc: "2.0",
      id: .int(1),
      method: "initialize",
      params: [
        "protocolVersion": .string(HostMCPGateway.defaultProtocolVersion),
        "capabilities": [:],
        "clientInfo": [
          "name": "agentc",
          "version": .string(HostMCPGateway.serverVersion),
        ],
      ]
    )
    guard sendJSON(initReq), waitResponse(expectedID: .int(1), seconds: 6) != nil else {
      return XcodeApprovalAttemptResult(
        outcome: .failed("与 xcrun mcpbridge 初始化握手超时。"),
        targetPath: targetPath
      )
    }

    _ = sendJSON(JSONRPCRequest(jsonrpc: "2.0", id: nil, method: "notifications/initialized", params: nil))

    let openReq = JSONRPCRequest(
      jsonrpc: "2.0",
      id: .int(2),
      method: "tools/call",
      params: [
        "name": "XcodeOpenWorkspace",
        "arguments": ["path": .string(targetPath)],
      ]
    )
    guard sendJSON(openReq) else {
      return XcodeApprovalAttemptResult(
        outcome: .failed("发送 XcodeOpenWorkspace 请求失败。"),
        targetPath: targetPath
      )
    }

    let callResp = waitResponse(expectedID: .int(2), seconds: timeoutSeconds)

    // Re-query Xcode MCP server status to check whether approval succeeded or queued a pending ID.
    let sig = currentProcessSignature()
    if let status = queryXcodeMCPServerStatus() {
      let nowApproved = status.unsafeAlwaysAllowAllAgents
        || status.permittedAgents.contains {
          $0.signingIdentifier == sig.signingIdentifier && $0.teamIdentifier == sig.teamIdentifier
        }
      if nowApproved {
        return XcodeApprovalAttemptResult(outcome: .approved, targetPath: targetPath)
      }
      if let pending = status.pendingRequests.first {
        return XcodeApprovalAttemptResult(
          outcome: .pending(
            requestId: pending.id,
            command: "sudo xcrun mcp-server approve \(pending.id) --always"
          ),
          targetPath: targetPath
        )
      }
    }

    if let resp = callResp {
      if let err = resp.error {
        return XcodeApprovalAttemptResult(outcome: .failed(err.message), targetPath: targetPath)
      }
      let parsed = HostMCPExternalServerManager.parseUpstreamToolResult(resp.result)
      if !parsed.isError {
        return XcodeApprovalAttemptResult(outcome: .approved, targetPath: targetPath)
      }
      let msg = parsed.content.compactMap { item -> String? in
        if case .text(let t) = item { return t }
        return nil
      }.joined(separator: " ")
      return XcodeApprovalAttemptResult(
        outcome: .failed(msg.isEmpty ? "Xcode 未批准当前请求。" : msg),
        targetPath: targetPath
      )
    }

    return XcodeApprovalAttemptResult(outcome: .triggered, targetPath: targetPath)
  }

  static func resolveRunningXcodeServiceOrAppPID() -> pid_t? {
    #if canImport(AppKit)
      for bundleID in ["com.apple.dt.mcp-server", "com.apple.dt.Xcode"] {
        if let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
          .first(where: { !$0.isTerminated && $0.processIdentifier > 0 })
        {
          return app.processIdentifier
        }
      }
    #endif
    return nil
  }

  // MARK: - Device Toolchain Check

  private static func evaluateDeviceToolchain() -> HostPermissionCheckItem {
    let hasXcrun = HostCommandResolver.resolve("xcrun") != nil
    let hasSyslog = HostCommandResolver.resolve("idevicesyslog") != nil
    if hasXcrun && hasSyslog {
      return HostPermissionCheckItem(
        id: "device-tools",
        status: .ok,
        titleZh: "iOS 真机工具链完整",
        titleEn: "iOS Device Tooling Ready",
        detailZh: "已检测到 xcrun devicectl 与 idevicesyslog，真机安装、截图与日志均可用。",
        detailEn: "xcrun devicectl and idevicesyslog are installed for installs, screenshots, and logs.",
        actions: []
      )
    }
    if hasXcrun && !hasSyslog {
      return HostPermissionCheckItem(
        id: "device-tools",
        status: .warning,
        titleZh: "缺少 iOS 真机日志工具",
        titleEn: "iOS device log tool is missing",
        detailZh:
          "需要 libimobiledevice。安装和截图不受影响。",
        detailEn:
          "Needs libimobiledevice. Installs and screenshots still work.",
        actions: [
          .copyCommand(
            command: "brew install libimobiledevice",
            labelZh: "复制安装命令",
            labelEn: "Copy Install Command"
          )
        ]
      )
    }
    return HostPermissionCheckItem(
      id: "device-tools",
      status: .warning,
      titleZh: "未找到 Xcode 命令行工具",
      titleEn: "Xcode command line tools not found",
      detailZh: "iOS 真机和模拟器暂不可用。",
      detailEn: "iOS devices and simulators are unavailable.",
      actions: []
    )
  }
}
