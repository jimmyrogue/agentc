import AgentIsolation
#if canImport(CFNetwork)
  import CFNetwork
#endif
import Foundation
import NIOHTTP1
import Subprocess
import Synchronization

#if os(macOS) && ContainerRuntimeAppleContainer
  import AgentIsolationAppleContainerRuntime
#endif

#if os(macOS) && canImport(ServiceManagement)
  import ServiceManagement
#endif

#if canImport(System)
  import System
#else
  import SystemPackage
#endif

#if canImport(FoundationNetworking)
  import FoundationNetworking
#endif

struct UIServiceConfig: Sendable {
  let workspace: URL
  let hasExplicitWorkspace: Bool
  let profilesDir: URL
  let configurationsDir: URL
  let runtime: RuntimeChoice?
  let dockerEndpoint: String?
  let storagePath: String?
  let uiStateFile: URL
  let telemetryStore: TelemetryStore
  let proxyConfigFile: URL
  let isNativeWindow: Bool
  let pickWorkspaceFolder: (@Sendable () async -> URL?)?
  let pickProxyFile: (@Sendable () async -> URL?)?

  init(
    workspace: URL,
    hasExplicitWorkspace: Bool = true,
    profilesDir: URL,
    configurationsDir: URL,
    runtime: RuntimeChoice?,
    dockerEndpoint: String?,
    storagePath: String?,
    uiStateFile: URL = MigrationCheck.homeDir.appendingPathComponent(".agentc/ui-state.json"),
    telemetryStore: TelemetryStore = .shared,
    proxyConfigFile: URL = VMProxyStore.defaultConfigURL,
    isNativeWindow: Bool = false,
    pickWorkspaceFolder: (@Sendable () async -> URL?)? = nil,
    pickProxyFile: (@Sendable () async -> URL?)? = nil
  ) {
    self.workspace = workspace
    self.hasExplicitWorkspace = hasExplicitWorkspace
    self.profilesDir = profilesDir
    self.configurationsDir = configurationsDir
    self.runtime = runtime
    self.dockerEndpoint = dockerEndpoint
    self.storagePath = storagePath
    self.uiStateFile = uiStateFile
    self.telemetryStore = telemetryStore
    self.proxyConfigFile = proxyConfigFile
    self.isNativeWindow = isNativeWindow
    self.pickWorkspaceFolder = pickWorkspaceFolder
    self.pickProxyFile = pickProxyFile
  }
}

struct WorkspaceAppearance: Codable, Sendable, Equatable {
  var displayName: String?
  var icon: String?
  var iconColor: String?
}

struct UIPersistedState: Codable, Sendable, Equatable {
  var recentWorkspaces: [String]
  var preferredTerminal: String?
  var workspaceAppearances: [String: WorkspaceAppearance]
  var onboardingCompleted: Bool

  init(
    recentWorkspaces: [String] = [],
    preferredTerminal: String? = nil,
    workspaceAppearances: [String: WorkspaceAppearance] = [:],
    onboardingCompleted: Bool = false
  ) {
    self.recentWorkspaces = recentWorkspaces
    self.preferredTerminal = preferredTerminal
    self.workspaceAppearances = workspaceAppearances
    self.onboardingCompleted = onboardingCompleted
  }

  init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    self.recentWorkspaces =
      try container.decodeIfPresent([String].self, forKey: .recentWorkspaces) ?? []
    self.preferredTerminal = try container.decodeIfPresent(
      String.self, forKey: .preferredTerminal)
    self.workspaceAppearances =
      try container.decodeIfPresent([String: WorkspaceAppearance].self, forKey: .workspaceAppearances) ?? [:]
    self.onboardingCompleted =
      try container.decodeIfPresent(Bool.self, forKey: .onboardingCompleted) ?? false
  }
}

enum UIRoute: Equatable, Sendable {
  case index
  case overview
  case listWorkspaces
  case selectWorkspace
  case removeWorkspace
  case pickWorkspace
  case listTerminals
  case selectTerminal
  case listProfiles
  case createProfile
  case deleteProfile(String)
  case getConfigs
  case updateConfigs
  case listImages
  case deleteImage
  case getProject(workspace: String?)
  case saveProject
  case launch
  case reveal
  case monitor(window: String?, workspace: String?)
  case clearMonitor
  case setupStatus
  case setupPrepare
  case getProxy
  case updateProxy
  case importProxy
  case pickProxyFile
  case testProxy

  enum RouteMatch: Equatable, Sendable {
    case matched(UIRoute)
    case methodNotAllowed
    case notFound
  }

  var requiresAuth: Bool {
    switch self {
    case .index:
      return false
    case .overview, .listWorkspaces, .selectWorkspace, .removeWorkspace, .pickWorkspace,
      .listTerminals, .selectTerminal,
      .listProfiles, .createProfile, .deleteProfile,
      .getConfigs, .updateConfigs,
      .listImages, .deleteImage,
      .getProject, .saveProject,
      .launch, .reveal, .monitor, .clearMonitor, .setupStatus, .setupPrepare,
      .getProxy, .updateProxy, .importProxy, .pickProxyFile, .testProxy:
      return true
    }
  }

  static func parse(method: HTTPMethod, uri: String) -> RouteMatch {
    let path: String
    let queryString: String?
    if let qIndex = uri.firstIndex(of: "?") {
      path = String(uri[..<qIndex])
      queryString = String(uri[uri.index(after: qIndex)...])
    } else {
      path = uri
      queryString = nil
    }

    switch path {
    case "/":
      return method == .GET ? .matched(.index) : .methodNotAllowed
    case "/api/overview":
      return method == .GET ? .matched(.overview) : .methodNotAllowed
    case "/api/workspaces":
      return method == .GET ? .matched(.listWorkspaces) : .methodNotAllowed
    case "/api/workspaces/select":
      return method == .POST ? .matched(.selectWorkspace) : .methodNotAllowed
    case "/api/workspaces/remove":
      return method == .POST ? .matched(.removeWorkspace) : .methodNotAllowed
    case "/api/workspaces/pick":
      return method == .POST ? .matched(.pickWorkspace) : .methodNotAllowed
    case "/api/terminals":
      return method == .GET ? .matched(.listTerminals) : .methodNotAllowed
    case "/api/terminals/select":
      return method == .POST ? .matched(.selectTerminal) : .methodNotAllowed
    case "/api/profiles":
      switch method {
      case .GET:
        return .matched(.listProfiles)
      case .POST:
        return .matched(.createProfile)
      default:
        return .methodNotAllowed
      }
    case "/api/configs":
      return method == .GET ? .matched(.getConfigs) : .methodNotAllowed
    case "/api/configs/update":
      return method == .POST ? .matched(.updateConfigs) : .methodNotAllowed
    case "/api/images":
      switch method {
      case .GET:
        return .matched(.listImages)
      case .DELETE:
        return .matched(.deleteImage)
      default:
        return .methodNotAllowed
      }
    case "/api/project":
      switch method {
      case .GET:
        let workspacePath =
          extractQueryParam(named: "path", from: queryString)
          ?? extractQueryParam(named: "workspace", from: queryString)
        return .matched(.getProject(workspace: workspacePath))
      case .PUT:
        return .matched(.saveProject)
      default:
        return .methodNotAllowed
      }
    case "/api/launch":
      return method == .POST ? .matched(.launch) : .methodNotAllowed
    case "/api/reveal":
      return method == .POST ? .matched(.reveal) : .methodNotAllowed
    case "/api/monitor":
      guard method == .GET else { return .methodNotAllowed }
      let window = extractQueryParam(named: "window", from: queryString)
      let workspace = extractQueryParam(named: "workspace", from: queryString)
      return .matched(.monitor(window: window, workspace: workspace))
    case "/api/monitor/clear":
      return method == .POST ? .matched(.clearMonitor) : .methodNotAllowed
    case "/api/setup":
      return method == .GET ? .matched(.setupStatus) : .methodNotAllowed
    case "/api/setup/prepare":
      return method == .POST ? .matched(.setupPrepare) : .methodNotAllowed
    case "/api/proxy":
      switch method {
      case .GET:
        return .matched(.getProxy)
      case .PUT:
        return .matched(.updateProxy)
      default:
        return .methodNotAllowed
      }
    case "/api/proxy/import":
      return method == .POST ? .matched(.importProxy) : .methodNotAllowed
    case "/api/proxy/pick-file":
      return method == .POST ? .matched(.pickProxyFile) : .methodNotAllowed
    case "/api/proxy/test":
      return method == .POST ? .matched(.testProxy) : .methodNotAllowed
    default:
      let profilesPrefix = "/api/profiles/"
      if path.hasPrefix(profilesPrefix) {
        let rawSegment = String(path.dropFirst(profilesPrefix.count))
        guard !rawSegment.isEmpty, !rawSegment.contains("/") else {
          return .notFound
        }
        guard let decoded = rawSegment.removingPercentEncoding, !decoded.isEmpty else {
          return .notFound
        }
        return method == .DELETE ? .matched(.deleteProfile(decoded)) : .methodNotAllowed
      }
      return .notFound
    }
  }

  private static func extractQueryParam(named name: String, from query: String?) -> String? {
    guard let query, !query.isEmpty else { return nil }
    var components = URLComponents()
    components.percentEncodedQuery = query
    guard let value = components.queryItems?.first(where: { $0.name == name })?.value,
      !value.isEmpty
    else {
      return nil
    }
    return value
  }
}

struct TerminalOption: Codable, Sendable, Equatable {
  let id: String
  let name: String
  let installed: Bool
  let recommended: Bool
}

struct SelectTerminalRequest: Codable, Sendable, Equatable {
  let id: String
}

struct TerminalsResponse: Codable, Sendable, Equatable {
  let terminals: [TerminalOption]
  let selectedTerminal: String
}

struct OverviewResponse: Codable, Sendable, Equatable {
  let version: String
  let gitSHA: String
  let runtime: String
  let workspacePath: String
  let profilesDir: String
  let configurationsDir: String
  let profileCount: Int
  let configurationCount: Int
  let imageCount: Int?
  let imageManagementSupported: Bool
  let hasProjectSettings: Bool
  let commandPreview: String
  let canPickFolder: Bool
  let canLaunchTerminal: Bool
  let canRevealInFinder: Bool
  let isNativeWindow: Bool
  let terminals: [TerminalOption]
  let selectedTerminal: String
}

struct WorkspaceSummary: Codable, Sendable, Equatable {
  let path: String
  let name: String
  let customName: String?
  let icon: String?
  let iconColor: String?
  let defaultAgent: String
  let envLayers: [String]
  let image: String?
  let profile: String
  let cpus: Int?
  let memoryMiB: Int?
  let issueCount: Int
}

struct WorkspacesResponse: Codable, Sendable, Equatable {
  let currentWorkspace: String
  let recentWorkspaces: [String]
  let workspaces: [WorkspaceSummary]
  let runningWorkspaces: [String]
  let canPickFolder: Bool
}

struct SelectWorkspaceRequest: Codable, Sendable, Equatable {
  let path: String
}

struct CreateProfileRequest: Codable, Sendable, Equatable {
  let name: String
}

struct LaunchRequest: Codable, Sendable, Equatable {
  let mode: String
  let configurations: String?
  let terminal: String?
  let workspacePath: String?

  init(
    mode: String,
    configurations: String? = nil,
    terminal: String? = nil,
    workspacePath: String? = nil
  ) {
    self.mode = mode
    self.configurations = configurations
    self.terminal = terminal
    self.workspacePath = workspacePath
  }
}

struct LaunchResponse: Codable, Sendable, Equatable {
  let launched: Bool
  let command: String
  let message: String
  let terminalId: String
  let copyOnly: Bool
}

struct RevealRequest: Codable, Sendable, Equatable {
  let path: String
}

struct RevealResponse: Codable, Sendable, Equatable {
  let revealed: Bool
  let path: String
}

struct SetupCheckItem: Codable, Sendable, Equatable {
  let id: String
  let installed: Bool
  let required: Bool
}

struct SetupStatusResponse: Codable, Sendable, Equatable {
  let ready: Bool
  let running: Bool
  let currentStep: String?
  let error: String?
  let items: [SetupCheckItem]
}

struct CLIInstallStatus: Codable, Sendable, Equatable {
  let installed: Bool
  let linkPath: String
  let targetPath: String
  let inShellPath: Bool
  let shellProfilePath: String
}

struct LaunchAtLoginStatus: Codable, Sendable, Equatable {
  let available: Bool
  let enabled: Bool
  let requiresApproval: Bool
}

struct VMProxyNodeSummary: Codable, Sendable, Equatable {
  let name: String
  let type: String
  let server: String
  let port: Int
}

struct VMProxyStatusResponse: Codable, Sendable, Equatable {
  let enabled: Bool
  let mihomoAvailable: Bool
  let sourceInput: String
  let selectedNode: String?
  let landingProxy: String?
  let nodes: [VMProxyNodeSummary]
  let updatedAt: String?
  let autoSyncTimezone: Bool
  let cachedRouteTimezone: String?
  let cachedRouteLocation: String?
  let cachedRouteCountryCode: String?
  var routeGeoCache: [String: RouteGeoSnapshot]?

  init(
    enabled: Bool,
    mihomoAvailable: Bool,
    sourceInput: String,
    selectedNode: String?,
    landingProxy: String?,
    nodes: [VMProxyNodeSummary],
    updatedAt: String?,
    autoSyncTimezone: Bool,
    cachedRouteTimezone: String?,
    cachedRouteLocation: String?,
    cachedRouteCountryCode: String?,
    routeGeoCache: [String: RouteGeoSnapshot]? = nil
  ) {
    self.enabled = enabled
    self.mihomoAvailable = mihomoAvailable
    self.sourceInput = sourceInput
    self.selectedNode = selectedNode
    self.landingProxy = landingProxy
    self.nodes = nodes
    self.updatedAt = updatedAt
    self.autoSyncTimezone = autoSyncTimezone
    self.cachedRouteTimezone = cachedRouteTimezone
    self.cachedRouteLocation = cachedRouteLocation
    self.cachedRouteCountryCode = cachedRouteCountryCode
    self.routeGeoCache = routeGeoCache
  }
}

struct ImportProxyRequest: Codable, Sendable, Equatable {
  let sourceInput: String
  let landingProxy: String?
}

struct UpdateProxyRequest: Codable, Sendable, Equatable {
  let enabled: Bool?
  let selectedNode: String?
  let landingProxy: String?
  let autoSyncTimezone: Bool?

  init(
    enabled: Bool? = nil,
    selectedNode: String? = nil,
    landingProxy: String? = nil,
    autoSyncTimezone: Bool? = nil
  ) {
    self.enabled = enabled
    self.selectedNode = selectedNode
    self.landingProxy = landingProxy
    self.autoSyncTimezone = autoSyncTimezone
  }
}

struct ConfigurationItem: Codable, Sendable, Equatable {
  let name: String
  let dependsOn: [String]
  let additionalMounts: [String]
  let hasEntrypoint: Bool
  let isInteractiveAgent: Bool
}

struct ProfileItem: Codable, Sendable, Equatable {
  let name: String
  let path: String
  let homeDirectory: String
  let homeDirectoryExists: Bool
  let sizeBytes: Int64
  let sizeFormatted: String
  let lastModified: String?
  let boundCountryCode: String?
  let boundTimezone: String?
  let lastExitIP: String?
  let preferredProxyNode: String?
  let preferredLandingProxy: String?
  let machineIdPrefix: String?
  let guestMAC: String?
  let defaultHostname: String?
  let loggedInAgents: [String]
  let installedAgents: [String]
  let agentDetails: [InstalledAgentInfo]
  let usedByWorkspaces: [String]
  let browserInitialized: Bool
}

struct InstalledAgentInfo: Codable, Sendable, Equatable, Identifiable {
  let id: String
  let installed: Bool
  let loggedIn: Bool
  let version: String?
  let updatedAt: String?
}

struct AgentUpdateResult: Codable, Sendable, Equatable {
  let agentId: String
  let succeeded: Bool
  let version: String?
  let error: String?
}

struct AgentUpdateResponse: Codable, Sendable, Equatable {
  let profileName: String
  let results: [AgentUpdateResult]
  let profiles: ProfilesResponse
}

struct ProfilesResponse: Codable, Sendable, Equatable {
  let storageDirectory: String
  let profiles: [ProfileItem]
}

struct ConfigRepoResponse: Codable, Sendable, Equatable {
  let directory: String
  let isCloned: Bool
  let repoURL: String
  let commitHash: String?
  let commitShortHash: String?
  let commitSubject: String?
  let committedAt: String?
  let lastUpdated: String?
  let freshness: String
  let freshnessDetail: String?
  let remoteCommit: String?
  let availableConfigurations: [String]
  let configurations: [ConfigurationItem]
  let updateMessage: String?
}

struct ImageItem: Codable, Sendable, Equatable {
  let name: String
  let tag: String
  let reference: String
  let storageUsage: UInt64
  let sizeFormatted: String
  let digest: String?
  let mediaType: String?
  let platforms: [String]
  let usedByWorkspaces: [String]
  let isSystemImage: Bool
}

struct ImagesResponse: Codable, Sendable, Equatable {
  let runtime: String
  let supported: Bool
  let message: String?
  let images: [ImageItem]
}

struct ProjectIssue: Codable, Sendable, Equatable {
  let kind: String
  let rawValue: String
  let resolvedPath: String
}

struct ProjectSettingsResponse: Codable, Sendable, Equatable {
  let workspacePath: String
  let settingsPath: String
  let exists: Bool
  let settings: ProjectSettings
  let rawJSON: String
  let commandPreview: String
  let availableConfigurations: [String]
  let availableProfiles: [String]
  let issues: [ProjectIssue]
}

struct SaveProjectSettingsRequest: Codable, Sendable, Equatable {
  let workspacePath: String?
  let settings: ProjectSettings
}

struct DeleteImageRequest: Codable, Sendable, Equatable {
  let reference: String
}

struct APIErrorResponse: Codable, Sendable, Equatable {
  let error: String
}

struct UIServiceError: Error, Sendable {
  let status: HTTPResponseStatus
  let message: String

  init(_ status: HTTPResponseStatus, _ message: String) {
    self.status = status
    self.message = message
  }
}

struct OAuthBrowserLaunchSpec: Equatable, Sendable {
  let executablePath: String
  let arguments: [String]
  let environment: [String: String]
}

private final class QuotaProxyPool: Sendable {
  private struct Entry: Sendable {
    let sidecar: ProxySidecar
    var lastUsed: Date
  }

  private let entries = Mutex<[String: Entry]>([:])
  private let idleTTLSeconds: TimeInterval = 300

  deinit {
    invalidateAll()
  }

  func acquire(for config: VMProxyConfig) async throws -> ProxySidecar {
    let key = config.activeRouteKey
    let now = Date()

    let (existing, evicted) = entries.withLock { store -> (ProxySidecar?, [ProxySidecar]) in
      var toStop: [ProxySidecar] = []
      var staleKeys: [String] = []
      for (k, entry) in store {
        if !entry.sidecar.isRunning || now.timeIntervalSince(entry.lastUsed) > idleTTLSeconds {
          staleKeys.append(k)
          toStop.append(entry.sidecar)
        }
      }
      for k in staleKeys {
        store.removeValue(forKey: k)
      }
      if var hit = store[key], hit.sidecar.isRunning {
        hit.lastUsed = now
        store[key] = hit
        return (hit.sidecar, toStop)
      }
      return (nil, toStop)
    }

    for dead in evicted {
      dead.stop()
    }
    if let existing {
      return existing
    }

    let fresh = try await ProxySidecar.start(config: config, logLevel: "silent")
    let (winner, loser) = entries.withLock { store -> (ProxySidecar, ProxySidecar?) in
      if var existingHit = store[key], existingHit.sidecar.isRunning {
        existingHit.lastUsed = Date()
        store[key] = existingHit
        return (existingHit.sidecar, fresh)
      }
      store[key] = Entry(sidecar: fresh, lastUsed: Date())
      return (fresh, nil)
    }
    loser?.stop()
    return winner
  }

  func invalidateAll() {
    let all = entries.withLock { store -> [ProxySidecar] in
      let vals = store.values.map(\.sidecar)
      store.removeAll()
      return vals
    }
    for sidecar in all {
      sidecar.stop()
    }
  }
}

final class UIService: Sendable {
  let config: UIServiceConfig
  private struct ActiveWorkspaceState: Sendable {
    var url: URL
    var explicit: Bool
  }

  private let activeWorkspace: Mutex<ActiveWorkspaceState>
  private let stateLock = Mutex<Void>(())
  private let setupState = Mutex(SetupProgressState())
  private let oauthSidecars = Mutex<[String: ProxySidecar]>([:])
  private let quotaProxyPool = QuotaProxyPool()

  deinit {
    stopOAuthSidecars()
  }

  func stopOAuthSidecars() {
    let active = oauthSidecars.withLock { dict -> [ProxySidecar] in
      let vals = Array(dict.values)
      dict.removeAll()
      return vals
    }
    for sidecar in active {
      sidecar.stop()
    }
    quotaProxyPool.invalidateAll()
  }

  private struct SetupProgressState: Sendable {
    var running: Bool = false
    var currentStep: String? = nil
    var error: String? = nil
  }

  private static let maxRecentWorkspaces = 8

  init(config: UIServiceConfig) {
    self.config = config
    self.activeWorkspace = Mutex(
      ActiveWorkspaceState(
        url: config.workspace.standardizedFileURL,
        explicit: config.hasExplicitWorkspace
      )
    )
  }

  func currentWorkspaceURL() -> URL {
    activeWorkspace.withLock { $0.url }
  }

  private func hasExplicitWorkspace() -> Bool {
    activeWorkspace.withLock { $0.explicit }
  }

  func overview() async -> OverviewResponse {
    let resolvedRuntime = RuntimeChoice.resolve(explicit: config.runtime)
    let profileCount = (try? ProfileManager(storageDirectory: config.profilesDir).list().count) ?? 0
    let configs = configurationItems()
    let imagesResp = await listImages()
    let projectResp = try? getProject(workspacePath: nil)
    let terminalsResp = listTerminals()

    #if os(macOS)
      let isMacOS = true
    #else
      let isMacOS = false
    #endif

    return OverviewResponse(
      version: BuildInfo.version,
      gitSHA: BuildInfo.gitSHA,
      runtime: resolvedRuntime.rawValue,
      workspacePath: currentWorkspaceURL().path,
      profilesDir: config.profilesDir.path,
      configurationsDir: config.configurationsDir.path,
      profileCount: profileCount,
      configurationCount: configs.count,
      imageCount: imagesResp.supported ? imagesResp.images.count : nil,
      imageManagementSupported: imagesResp.supported,
      hasProjectSettings: projectResp?.exists ?? false,
      commandPreview: projectResp?.commandPreview ?? "agentc run",
      canPickFolder: config.pickWorkspaceFolder != nil,
      canLaunchTerminal: isMacOS,
      canRevealInFinder: isMacOS,
      isNativeWindow: config.isNativeWindow,
      terminals: terminalsResp.terminals,
      selectedTerminal: terminalsResp.selectedTerminal
    )
  }

  func listWorkspaces() -> WorkspacesResponse {
    let wsState = activeWorkspace.withLock { $0 }
    let current = wsState.url.path
    let recents = stateLock.withLock { _ -> [String] in
      let persisted = loadPersistedState().recentWorkspaces
      if !wsState.explicit {
        return Self.normalizeRecentWorkspaces(leading: [], existing: persisted)
      }
      if persisted.contains(current) {
        return Self.normalizeRecentWorkspaces(leading: [], existing: persisted)
      }
      return Self.normalizeRecentWorkspaces(leading: [current], existing: persisted)
    }
    return WorkspacesResponse(
      currentWorkspace: wsState.explicit ? current : (recents.first ?? ""),
      recentWorkspaces: recents,
      workspaces: buildWorkspaceSummaries(paths: recents),
      runningWorkspaces: UITelemetry.runningWorkspacePaths(store: config.telemetryStore),
      canPickFolder: config.pickWorkspaceFolder != nil
    )
  }

  func selectWorkspace(path: String) throws -> WorkspacesResponse {
    let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else {
      throw UIServiceError(.badRequest, "Workspace path must not be empty.")
    }

    let expanded = Self.expandTilde(trimmed)
    let targetURL = URL(fileURLWithPath: expanded).standardizedFileURL
    var isDir: ObjCBool = false
    guard FileManager.default.fileExists(atPath: targetURL.path, isDirectory: &isDir),
      isDir.boolValue
    else {
      throw UIServiceError(.badRequest, "Workspace directory does not exist: \(targetURL.path)")
    }

    let previousState = activeWorkspace.withLock { current -> ActiveWorkspaceState in
      let old = current
      current = ActiveWorkspaceState(url: targetURL, explicit: true)
      return old
    }

    let recents = stateLock.withLock { _ -> [String] in
      var state = loadPersistedState()
      let leadingPrevious: [String] =
        (previousState.explicit && !state.recentWorkspaces.contains(previousState.url.path))
        ? [previousState.url.path] : []
      let existing = Self.normalizeRecentWorkspaces(
        leading: leadingPrevious,
        existing: state.recentWorkspaces
      )
      let merged: [String]
      if existing.contains(targetURL.path) {
        merged = existing
      } else {
        merged = Self.normalizeRecentWorkspaces(leading: [targetURL.path], existing: existing)
      }
      state.recentWorkspaces = merged
      savePersistedState(state)
      return merged
    }

    return WorkspacesResponse(
      currentWorkspace: targetURL.path,
      recentWorkspaces: recents,
      workspaces: buildWorkspaceSummaries(paths: recents),
      runningWorkspaces: UITelemetry.runningWorkspacePaths(store: config.telemetryStore),
      canPickFolder: config.pickWorkspaceFolder != nil
    )
  }

  /// Creates (or reuses) a lightweight sandbox folder at `~/agentc-playground` so new users
  /// can try running an agent immediately without pointing at a real repository.
  func createPlaygroundWorkspace() throws -> WorkspacesResponse {
    let fm = FileManager.default
    let playgroundURL = MigrationCheck.homeDir.appendingPathComponent("agentc-playground", isDirectory: true)
    try fm.createDirectory(at: playgroundURL, withIntermediateDirectories: true)
    let readmeURL = playgroundURL.appendingPathComponent("README.md")
    if !fm.fileExists(atPath: readmeURL.path) {
      let starter = """
        # agentc Playground

        This is an isolated sandbox folder created by agentc so you can try Claude Code, Codex,
        or a Linux shell safely without touching your other Mac files.
        """
      try? (starter + "\n").write(to: readmeURL, atomically: true, encoding: .utf8)
    }
    return try selectWorkspace(path: playgroundURL.path)
  }

  func removeWorkspace(path: String) throws -> WorkspacesResponse {
    let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else {
      throw UIServiceError(.badRequest, "Workspace path must not be empty.")
    }
    let targetPath = URL(fileURLWithPath: Self.expandTilde(trimmed)).standardizedFileURL.path

    let remaining = stateLock.withLock { _ -> [String] in
      var state = loadPersistedState()
      let wsState = activeWorkspace.withLock { $0 }
      let leading = wsState.explicit ? [wsState.url.path] : []
      let all = Self.normalizeRecentWorkspaces(leading: leading, existing: state.recentWorkspaces)
      let filtered = all.filter { $0 != targetPath }
      state.recentWorkspaces = filtered
      savePersistedState(state)
      return filtered
    }

    let nextCurrent: String
    if let first = remaining.first {
      activeWorkspace.withLock { current in
        if current.url.path == targetPath || !current.explicit {
          current = ActiveWorkspaceState(
            url: URL(fileURLWithPath: first).standardizedFileURL,
            explicit: true
          )
        }
      }
      nextCurrent = currentWorkspaceURL().path
    } else {
      activeWorkspace.withLock { current in
        current.explicit = false
      }
      nextCurrent = ""
    }

    let normalized = Self.normalizeRecentWorkspaces(
      leading: remaining.isEmpty ? [] : [nextCurrent],
      existing: remaining
    )
    return WorkspacesResponse(
      currentWorkspace: nextCurrent,
      recentWorkspaces: normalized,
      workspaces: buildWorkspaceSummaries(paths: normalized),
      runningWorkspaces: UITelemetry.runningWorkspacePaths(store: config.telemetryStore),
      canPickFolder: config.pickWorkspaceFolder != nil
    )
  }

  func updateWorkspaceAppearance(
    path: String,
    displayName: String?,
    icon: String?,
    iconColor: String?
  ) throws -> WorkspacesResponse {
    let trimmedPath = path.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmedPath.isEmpty else {
      throw UIServiceError(.badRequest, "Workspace path must not be empty.")
    }
    let targetPath = URL(fileURLWithPath: Self.expandTilde(trimmedPath)).standardizedFileURL.path
    let cleanName = displayName?.trimmingCharacters(in: .whitespacesAndNewlines)
    let cleanIcon = icon?.trimmingCharacters(in: .whitespacesAndNewlines)
    let cleanColor = iconColor?.trimmingCharacters(in: .whitespacesAndNewlines)

    let appearance = WorkspaceAppearance(
      displayName: (cleanName?.isEmpty == false) ? cleanName : nil,
      icon: (cleanIcon?.isEmpty == false) ? cleanIcon : nil,
      iconColor: (cleanColor?.isEmpty == false) ? cleanColor : nil
    )

    stateLock.withLock { _ in
      var state = loadPersistedState()
      if appearance.displayName == nil && appearance.icon == nil && appearance.iconColor == nil {
        state.workspaceAppearances.removeValue(forKey: targetPath)
      } else {
        state.workspaceAppearances[targetPath] = appearance
      }
      savePersistedState(state)
    }

    return listWorkspaces()
  }

  func monitor(window: String?, workspace: String?) -> MonitorResponse {
    UITelemetry.buildSnapshot(
      profilesDir: config.profilesDir,
      store: config.telemetryStore,
      window: window,
      workspaceFilter: workspace
    )
  }

  func monitorActions(window: String?, workspace: String?) -> [MonitorActionItem] {
    UITelemetry.collectActionsIncremental(
      profilesDir: config.profilesDir,
      store: config.telemetryStore,
      window: window,
      workspaceFilter: workspace
    )
  }

  func clearMonitorLogs() -> MonitorResponse {
    config.telemetryStore.clearLogs()
    UITelemetry.clearOTelRawLogs(in: config.telemetryStore.baseDirectory)
    return monitor(window: "24h", workspace: nil)
  }

  func setOTelMark(id: String, tag: String?, note: String?) {
    UITelemetry.saveOTelMark(
      in: config.telemetryStore.baseDirectory,
      id: id,
      tag: tag,
      note: note
    )
  }

  func getProxyStatus() -> VMProxyStatusResponse {
    let cfg = VMProxyStore.load(from: config.proxyConfigFile)
    return makeProxyStatusResponse(cfg)
  }

  func importProxy(request: ImportProxyRequest) async throws -> VMProxyStatusResponse {
    let nodes = try await VMProxyParser.importNodes(from: request.sourceInput)
    var cfg = VMProxyStore.load(from: config.proxyConfigFile)
    cfg.sourceInput = request.sourceInput.trimmingCharacters(in: .whitespacesAndNewlines)
    cfg.nodes = nodes
    if let existing = cfg.selectedNode, nodes.contains(where: { $0.name == existing }) {
      cfg.selectedNode = existing
    } else {
      cfg.selectedNode = nodes.first?.name
    }
    if let landing = request.landingProxy {
      let trimmed = landing.trimmingCharacters(in: .whitespacesAndNewlines)
      if !trimmed.isEmpty {
        if !nodes.contains(where: { $0.name == trimmed }) {
          do {
            _ = try VMProxyParser.parseLandingSocks5(trimmed)
          } catch {
            throw UIServiceError(.badRequest, "Invalid landing proxy: \(error.localizedDescription)")
          }
        }
        cfg.landingProxy = trimmed
      } else {
        cfg.landingProxy = nil
      }
    }
    cfg.enabled = true
    cfg.updatedAt = ISO8601DateFormatter().string(from: Date())
    try VMProxyStore.save(cfg, to: config.proxyConfigFile)
    quotaProxyPool.invalidateAll()
    AgentQuotaService.invalidateCache()
    return makeProxyStatusResponse(cfg)
  }

  func pickProxyYAMLFile() async throws -> VMProxyStatusResponse {
    guard let picker = config.pickProxyFile else {
      throw UIServiceError(
        .notImplemented, "Native file picker is only available in the macOS app window.")
    }
    guard let fileURL = await picker() else {
      return getProxyStatus()
    }
    return try await importProxy(
      request: ImportProxyRequest(sourceInput: fileURL.path, landingProxy: nil)
    )
  }

  func updateProxy(request: UpdateProxyRequest) throws -> VMProxyStatusResponse {
    var cfg = VMProxyStore.load(from: config.proxyConfigFile)
    if let enabled = request.enabled {
      cfg.enabled = enabled
    }
    if let selectedNode = request.selectedNode {
      let trimmed = selectedNode.trimmingCharacters(in: .whitespacesAndNewlines)
      if !trimmed.isEmpty {
        guard cfg.nodes.contains(where: { $0.name == trimmed }) else {
          throw UIServiceError(.badRequest, "Unknown proxy node '\(trimmed)'.")
        }
        cfg.selectedNode = trimmed
        if cfg.landingProxy == trimmed {
          cfg.landingProxy = nil
        }
      }
    }
    if let landing = request.landingProxy {
      let trimmed = landing.trimmingCharacters(in: .whitespacesAndNewlines)
      if trimmed.isEmpty {
        cfg.landingProxy = nil
      } else {
        if !cfg.nodes.contains(where: { $0.name == trimmed }) {
          do {
            _ = try VMProxyParser.parseLandingSocks5(trimmed)
          } catch {
            throw UIServiceError(.badRequest, "Invalid landing proxy: \(error.localizedDescription)")
          }
        }
        cfg.landingProxy = trimmed
      }
    }
    if let autoSync = request.autoSyncTimezone {
      cfg.autoSyncTimezone = autoSync
    }
    cfg.updatedAt = ISO8601DateFormatter().string(from: Date())
    try VMProxyStore.save(cfg, to: config.proxyConfigFile)
    quotaProxyPool.invalidateAll()
    AgentQuotaService.invalidateCache()
    return makeProxyStatusResponse(cfg)
  }

  func testProxyConnectivity() async -> ProxyConnectivityResult {
    let cfg = VMProxyStore.load(from: config.proxyConfigFile)
    return await ProxySidecar.testConnectivity(config: cfg)
  }

  func detectPersona(customSocks5: String? = nil) async -> PersonaDetectionResult {
    let cfg = VMProxyStore.load(from: config.proxyConfigFile)
    return await ProxySidecar.detectPersona(
      config: cfg,
      customSocks5: customSocks5,
      configURL: config.proxyConfigFile
    )
  }

  /// Sends SIGTERM (or SIGKILL when force=true) to live agentc VM session processes matching either a
  /// specific sessionId or workspacePath so SessionRunner tears down the
  /// container and proxy sidecar cleanly.
  func stopSessions(
    sessionId: String? = nil,
    workspacePath: String? = nil,
    force: Bool = false
  ) -> Int {
    let myPid = getpid()
    let normWorkspace = workspacePath.map {
      URL(fileURLWithPath: $0).standardizedFileURL.path
    }
    let sessions = config.telemetryStore.loadSessions()
    let signalToSend: Int32 = force ? SIGKILL : SIGTERM
    var stopped = 0
    for session in sessions {
      guard session.endedAt == nil,
        session.pid > 1,
        session.pid != myPid,
        TelemetryStore.isProcessAlive(pid: session.pid),
        ProxySidecar.isProcessNamed(session.pid, matching: "agentc")
      else { continue }
      if let sid = sessionId, session.sessionId != sid { continue }
      if let ws = normWorkspace,
        URL(fileURLWithPath: session.workspacePath).standardizedFileURL.path != ws
      {
        continue
      }
      if kill(session.pid, signalToSend) == 0 {
        stopped += 1
      }
    }
    return stopped
  }

  /// Returns a live snapshot of all running VM sessions (with CPU/RAM metrics, identity,
  /// proxy exit, and stale-binary detection) plus recent exited sessions.
  func listVMSnapshots() -> VMRuntimeSnapshot {
    let myPid = getpid()
    let records = config.telemetryStore.loadSessions()
    let proxyConfig = VMProxyStore.load(from: config.proxyConfigFile)

    let aliveCheck: (TelemetrySessionRecord) -> Bool = { rec in
      rec.endedAt == nil
        && rec.pid > 1
        && rec.pid != myPid
        && TelemetryStore.isProcessAlive(pid: rec.pid)
        && ProxySidecar.isProcessNamed(rec.pid, matching: "agentc")
    }

    let livePIDs = records.filter(aliveCheck).map(\.pid)
    let metricsByPID = VMRuntimeSnapshotBuilder.sampleProcessMetrics(pids: livePIDs)

    var identitiesByProfile: [String: ProfileIdentity] = [:]
    let profileNames = Set(records.map { $0.profile.isEmpty ? "default" : $0.profile })
    for name in profileNames {
      let dir = config.profilesDir.appendingPathComponent(name, isDirectory: true)
      var isDir: ObjCBool = false
      if FileManager.default.fileExists(atPath: dir.path, isDirectory: &isDir), isDir.boolValue {
        identitiesByProfile[name] = ProfileIdentityStore.loadOrCreate(in: dir)
      }
    }

    var configuredProfilesByWorkspace: [String: String] = [:]
    for rec in records where rec.endedAt == nil && !rec.workspacePath.isEmpty {
      let stdPath = URL(fileURLWithPath: rec.workspacePath).standardizedFileURL.path
      guard configuredProfilesByWorkspace[stdPath] == nil else { continue }
      let rawProf = (try? ProjectSettings.findLocatedValidated(from: URL(fileURLWithPath: stdPath))?.settings.agent?.profile)?
        .trimmingCharacters(in: .whitespacesAndNewlines)
      let normalized = (rawProf?.isEmpty == false) ? rawProf! : "default"
      configuredProfilesByWorkspace[stdPath] = normalized
    }

    let fm = FileManager.default
    func modDate(ofPath path: String?) -> Date? {
      guard let path, !path.isEmpty else { return nil }
      return (try? fm.attributesOfItem(atPath: path)[.modificationDate]) as? Date
    }

    let appExePath = Bundle.main.executablePath
      ?? CommandLine.arguments.first.map { URL(fileURLWithPath: $0).resolvingSymlinksInPath().path }
    let appMod = modDate(ofPath: appExePath)
    let bootMod = modDate(ofPath: BootstrapManager.activeBootstrapURL?.path)
    let proxyMod = modDate(ofPath: config.proxyConfigFile.path)
    let runtimeName = RuntimeChoice.resolve(explicit: config.runtime).rawValue

    return VMRuntimeSnapshotBuilder.build(
      records: records,
      aliveCheck: aliveCheck,
      metricsByPID: metricsByPID,
      proxyConfig: proxyConfig,
      identitiesByProfile: identitiesByProfile,
      appBinaryModifiedAt: appMod,
      bootstrapModifiedAt: bootMod,
      proxyConfigModifiedAt: proxyMod,
      runtimeName: runtimeName,
      configuredProfilesByWorkspace: configuredProfilesByWorkspace
    )
  }

  private func makeProxyStatusResponse(_ cfg: VMProxyConfig) -> VMProxyStatusResponse {
    let cached = cfg.routeGeoCache[cfg.activeRouteKey]
    let loc = cached.map {
      [$0.city, $0.country].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
    }
    let cachedTZ = (cached?.timezone.isEmpty == false) ? cached?.timezone : nil
    return VMProxyStatusResponse(
      enabled: cfg.enabled,
      mihomoAvailable: VMProxyStore.resolveMihomoBinary() != nil,
      sourceInput: cfg.sourceInput,
      selectedNode: cfg.selectedNode,
      landingProxy: cfg.landingProxy,
      nodes: cfg.nodes.map {
        VMProxyNodeSummary(name: $0.name, type: $0.type, server: $0.server, port: $0.port)
      },
      updatedAt: cfg.updatedAt,
      autoSyncTimezone: cfg.autoSyncTimezone,
      cachedRouteTimezone: cachedTZ,
      cachedRouteLocation: (loc?.isEmpty == false) ? loc : nil,
      cachedRouteCountryCode: cached?.countryCode,
      routeGeoCache: cfg.routeGeoCache
    )
  }

  func getProfileIdentity(profileName: String?) -> ProfileIdentity {
    let name = (profileName?.isEmpty == false) ? profileName! : "default"
    let dir = config.profilesDir.appendingPathComponent(name, isDirectory: true)
    var isDir: ObjCBool = false
    if FileManager.default.fileExists(atPath: dir.path, isDirectory: &isDir), isDir.boolValue {
      return ProfileIdentityStore.loadOrCreate(in: dir)
    }
    return ProfileIdentityStore.load(in: dir) ?? ProfileIdentity.generate()
  }

  func resetProfileIdentity(profileName: String?) -> ProfileIdentity {
    let name = (profileName?.isEmpty == false) ? profileName! : "default"
    let dir = config.profilesDir.appendingPathComponent(name, isDirectory: true)
    return ProfileIdentityStore.reset(in: dir)
  }

  private func effectiveRuntimeStoragePath() -> String {
    if let explicit = config.storagePath, !explicit.isEmpty {
      return explicit
    }
    return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)
      .first!
      .appendingPathComponent("sb.lao.agentc")
      .path
  }

  func getSetupStatus() async -> SetupStatusResponse {
    let fm = FileManager.default
    let bootstrapInstalled = BootstrapManager.isBootstrapInstalled
    let presetsInstalled = fm.fileExists(
      atPath: config.configurationsDir.appendingPathComponent(".git").path
    )

    var items: [SetupCheckItem] = [
      SetupCheckItem(id: "bootstrap", installed: bootstrapInstalled, required: true),
      SetupCheckItem(id: "presets", installed: presetsInstalled, required: true),
    ]

    let resolvedRuntime = RuntimeChoice.resolve(explicit: config.runtime)
    #if os(macOS) && ContainerRuntimeAppleContainer
      if resolvedRuntime == .appleContainer {
        let storagePath = effectiveRuntimeStoragePath()
        let kernelInstalled = AppleContainerRuntime.isKernelInstalled(storagePath: storagePath)
        items.append(SetupCheckItem(id: "kernel", installed: kernelInstalled, required: true))

        let imgs = await listImages()
        let hasUserImage = imgs.images.contains { !$0.name.lowercased().contains("vminit") }
        items.append(SetupCheckItem(id: "image", installed: hasUserImage, required: false))
      }
    #endif

    let progress = setupState.withLock { $0 }
    let ready = items.allSatisfy { $0.installed }
    return SetupStatusResponse(
      ready: ready,
      running: progress.running,
      currentStep: progress.currentStep,
      error: progress.error,
      items: items
    )
  }

  func startSetupPrepare() async -> SetupStatusResponse {
    let shouldStart = setupState.withLock { state -> Bool in
      if state.running { return false }
      state.running = true
      state.currentStep = "bootstrap"
      state.error = nil
      return true
    }

    if shouldStart {
      Task.detached(priority: .userInitiated) { [self] in
        await self.runSetupPrepareTask()
      }
    }

    return await getSetupStatus()
  }

  private func runSetupPrepareTask() async {
    let fm = FileManager.default
    do {
      if !BootstrapManager.isBootstrapInstalled {
        setupState.withLock { $0.currentStep = "bootstrap" }
        _ = try await BootstrapManager.resolveBootstrapBinary()
      }

      if !fm.fileExists(atPath: config.configurationsDir.appendingPathComponent(".git").path) {
        setupState.withLock { $0.currentStep = "presets" }
        try await ConfigurationsManager.ensureRepo(
          at: config.configurationsDir,
          repoURL: ConfigurationsManager.defaultRepo,
          updateInterval: 0
        )
      }

      #if os(macOS) && ContainerRuntimeAppleContainer
        if RuntimeChoice.resolve(explicit: config.runtime) == .appleContainer {
          let storagePath = effectiveRuntimeStoragePath()
          let runtimeConfig = ContainerRuntimeConfiguration(
            storagePath: storagePath,
            endpoint: config.dockerEndpoint,
            ociRuntime: nil,
            warningHandler: { _ in },
            diagnostics: nil,
            rootfsCacheEnabled: false
          )
          let runtime = AppleContainerRuntime(config: runtimeConfig)
          defer { Task { try? await runtime.shutdown() } }

          if !AppleContainerRuntime.isKernelInstalled(storagePath: storagePath) {
            setupState.withLock { $0.currentStep = "kernel" }
            try await runtime.prepare()
          }

          let imgs = await listImages()
          let hasUserImage = imgs.images.contains { !$0.name.lowercased().contains("vminit") }
          if !hasUserImage {
            setupState.withLock { $0.currentStep = "image" }
            try await runtime.prepare()
            _ = try await runtime.pullImage(ref: SharedOptions.defaultImage)
          }
        }
      #endif

      setupState.withLock {
        $0.running = false
        $0.currentStep = nil
        $0.error = nil
      }
    } catch {
      setupState.withLock {
        $0.running = false
        $0.currentStep = nil
        $0.error = error.localizedDescription
      }
    }
  }

  // MARK: - Onboarding, CLI Link & System Integration

  func isOnboardingCompleted() -> Bool {
    stateLock.withLock { _ in loadPersistedState().onboardingCompleted }
  }

  func completeOnboarding() {
    stateLock.withLock { _ in
      var state = loadPersistedState()
      guard !state.onboardingCompleted else { return }
      state.onboardingCompleted = true
      savePersistedState(state)
    }
  }

  func detectLocalProxyConfigs() -> [DetectedProxySource] {
    VMProxyStore.detectLocalProxyConfigs()
  }

  private static var cliLinkDir: URL {
    MigrationCheck.homeDir.appendingPathComponent(".local/bin", isDirectory: true)
  }

  private static var cliLinkURL: URL {
    cliLinkDir.appendingPathComponent("agentc")
  }

  private static func preferredShellProfileURL() -> URL {
    let shell = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
    let home = MigrationCheck.homeDir
    if shell.hasSuffix("/fish") {
      return home.appendingPathComponent(".config/fish/config.fish")
    }
    if shell.hasSuffix("/bash") {
      let bashProfile = home.appendingPathComponent(".bash_profile")
      if FileManager.default.fileExists(atPath: bashProfile.path) {
        return bashProfile
      }
      return home.appendingPathComponent(".bashrc")
    }
    return home.appendingPathComponent(".zshrc")
  }

  private static func isLocalBinInShellPath(profileURL: URL) -> Bool {
    let localBin = cliLinkDir.path
    if let envPath = ProcessInfo.processInfo.environment["PATH"] {
      let parts = envPath.split(separator: ":").map(String.init)
      if parts.contains(localBin) || parts.contains("$HOME/.local/bin") || parts.contains("~/.local/bin") {
        return true
      }
    }
    if let profileText = try? String(contentsOf: profileURL, encoding: .utf8) {
      if profileText.contains(".local/bin") {
        return true
      }
    }
    return false
  }

  func getCLIInstallStatus() -> CLIInstallStatus {
    let fm = FileManager.default
    let linkURL = Self.cliLinkURL
    let targetPath = Self.resolveAgentcExecutablePath()
    let profileURL = Self.preferredShellProfileURL()

    var installed = false
    if let dest = try? fm.destinationOfSymbolicLink(atPath: linkURL.path) {
      let resolvedDest = URL(fileURLWithPath: dest).standardizedFileURL.path
      installed = fm.isExecutableFile(atPath: resolvedDest)
    } else if fm.isExecutableFile(atPath: linkURL.path) {
      installed = true
    }

    return CLIInstallStatus(
      installed: installed,
      linkPath: linkURL.path,
      targetPath: targetPath,
      inShellPath: Self.isLocalBinInShellPath(profileURL: profileURL),
      shellProfilePath: profileURL.path
    )
  }

  @discardableResult
  func ensureCLILinked() -> CLIInstallStatus {
    let fm = FileManager.default
    let linkDir = Self.cliLinkDir
    let linkURL = Self.cliLinkURL
    let targetPath = Self.resolveAgentcExecutablePath()

    guard fm.isExecutableFile(atPath: targetPath) else {
      return getCLIInstallStatus()
    }

    let isAppBundle = targetPath.contains(".app/Contents/MacOS/")
    let needsLink: Bool = {
      if let dest = try? fm.destinationOfSymbolicLink(atPath: linkURL.path) {
        let stdDest = URL(fileURLWithPath: dest).standardizedFileURL.path
        if !fm.isExecutableFile(atPath: stdDest) { return true }
        if isAppBundle && stdDest != URL(fileURLWithPath: targetPath).standardizedFileURL.path {
          return true
        }
        return false
      }
      return !fm.fileExists(atPath: linkURL.path)
    }()

    if needsLink {
      try? fm.createDirectory(at: linkDir, withIntermediateDirectories: true)
      try? fm.removeItem(at: linkURL)
      try? fm.createSymbolicLink(atPath: linkURL.path, withDestinationPath: targetPath)
    }

    return getCLIInstallStatus()
  }

  func addCLIToShellProfile() throws -> CLIInstallStatus {
    let profileURL = Self.preferredShellProfileURL()
    let fm = FileManager.default
    let parent = profileURL.deletingLastPathComponent()
    try fm.createDirectory(at: parent, withIntermediateDirectories: true)

    let existing = (try? String(contentsOf: profileURL, encoding: .utf8)) ?? ""
    if !existing.contains(".local/bin") {
      let line: String
      if profileURL.lastPathComponent == "config.fish" {
        line = "\n# Added by agentc\nfish_add_path ~/.local/bin\n"
      } else {
        line = "\n# Added by agentc\nexport PATH=\"$HOME/.local/bin:$PATH\"\n"
      }
      let updated = existing.hasSuffix("\n") || existing.isEmpty ? (existing + line) : (existing + "\n" + line)
      try updated.write(to: profileURL, atomically: true, encoding: .utf8)
    }
    return ensureCLILinked()
  }

  func getLaunchAtLoginStatus() -> LaunchAtLoginStatus {
    #if os(macOS) && canImport(ServiceManagement)
      guard Bundle.main.bundleURL.pathExtension == "app" else {
        return LaunchAtLoginStatus(available: false, enabled: false, requiresApproval: false)
      }
      let status = SMAppService.mainApp.status
      return LaunchAtLoginStatus(
        available: true,
        enabled: status == .enabled,
        requiresApproval: status == .requiresApproval
      )
    #else
      return LaunchAtLoginStatus(available: false, enabled: false, requiresApproval: false)
    #endif
  }

  func setLaunchAtLogin(_ enabled: Bool) throws -> LaunchAtLoginStatus {
    #if os(macOS) && canImport(ServiceManagement)
      guard Bundle.main.bundleURL.pathExtension == "app" else {
        return LaunchAtLoginStatus(available: false, enabled: false, requiresApproval: false)
      }
      if enabled {
        try SMAppService.mainApp.register()
      } else {
        try SMAppService.mainApp.unregister()
      }
      return getLaunchAtLoginStatus()
    #else
      return LaunchAtLoginStatus(available: false, enabled: false, requiresApproval: false)
    #endif
  }

  private func buildWorkspaceSummaries(paths: [String]) -> [WorkspaceSummary] {
    let interactiveIds = Set(
      ["claude", "codex", "copilot", "agy"]
        + configurationItems().filter(\.isInteractiveAgent).map(\.name)
    )
    let appearances = stateLock.withLock { _ in loadPersistedState().workspaceAppearances }
    return paths.map { wsPath in
      let wsURL = URL(fileURLWithPath: wsPath).standardizedFileURL
      let settingsFolder = wsURL.appendingPathComponent(".agentc", isDirectory: true)
      let loaded = ProjectSettings.load(fromFolder: settingsFolder)
      let settings = loaded ?? ProjectSettings()
      let configs = settings.agent?.configurations ?? []
      let defaultAgent = configs.last(where: { interactiveIds.contains($0) }) ?? "claude"
      let envLayers = configs.filter { !interactiveIds.contains($0) }
      let issues = Self.collectProjectIssues(settings: settings, workspaceURL: wsURL)
      let appearance = appearances[wsURL.path]
      let customName = appearance?.displayName?.trimmingCharacters(in: .whitespacesAndNewlines)
      let resolvedName = (customName?.isEmpty == false) ? customName! : wsURL.lastPathComponent
      return WorkspaceSummary(
        path: wsPath,
        name: resolvedName,
        customName: (customName?.isEmpty == false) ? customName : nil,
        icon: appearance?.icon,
        iconColor: appearance?.iconColor,
        defaultAgent: defaultAgent,
        envLayers: envLayers,
        image: settings.agent?.image,
        profile: settings.agent?.profile ?? "default",
        cpus: settings.agent?.cpus,
        memoryMiB: settings.agent?.memoryMiB,
        issueCount: issues.count
      )
    }
  }

  func listTerminals() -> TerminalsResponse {
    let terminals = Self.detectTerminals()
    let preferred = stateLock.withLock { _ in loadPersistedState().preferredTerminal }
    let selected = Self.resolveSelectedTerminal(preferred: preferred, available: terminals)
    return TerminalsResponse(terminals: terminals, selectedTerminal: selected)
  }

  func selectTerminal(id: String) throws -> TerminalsResponse {
    let trimmed = id.trimmingCharacters(in: .whitespacesAndNewlines)
    let terminals = Self.detectTerminals()
    guard terminals.contains(where: { $0.id == trimmed && $0.installed }) else {
      throw UIServiceError(.badRequest, "Unsupported or unavailable terminal '\(id)'.")
    }
    stateLock.withLock { _ in
      var state = loadPersistedState()
      state.preferredTerminal = trimmed
      savePersistedState(state)
    }
    return TerminalsResponse(terminals: terminals, selectedTerminal: trimmed)
  }

  func pickWorkspace() async throws -> WorkspacesResponse {
    guard let picker = config.pickWorkspaceFolder else {
      throw UIServiceError(
        .notImplemented, "Native folder picker is only available in the macOS app window.")
    }
    guard let selectedURL = await picker() else {
      return listWorkspaces()
    }
    return try selectWorkspace(path: selectedURL.path)
  }

  func createProfile(name: String) throws -> ProfilesResponse {
    let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
    guard Self.isValidNewProfileName(trimmed) else {
      throw UIServiceError(.badRequest, "Invalid profile name '\(name)'.")
    }

    let profileDir = config.profilesDir.appendingPathComponent(trimmed, isDirectory: true)
    if FileManager.default.fileExists(atPath: profileDir.path) {
      throw UIServiceError(.conflict, "Profile '\(trimmed)' already exists.")
    }

    let homeDir = profileDir.appendingPathComponent("home", isDirectory: true)
    do {
      try FileManager.default.createDirectory(at: homeDir, withIntermediateDirectories: true)
    } catch {
      throw UIServiceError(.internalServerError, error.localizedDescription)
    }

    return try listProfiles()
  }

  func renameProfile(from oldName: String, to newName: String) throws -> ProfilesResponse {
    let trimmedOld = oldName.trimmingCharacters(in: .whitespacesAndNewlines)
    let trimmedNew = newName.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmedOld.isEmpty, Self.isValidNewProfileName(trimmedOld) else {
      throw UIServiceError(.badRequest, "Invalid profile name '\(oldName)'.")
    }
    guard trimmedOld != "default" else {
      throw UIServiceError(.badRequest, "The 'default' profile cannot be renamed.")
    }
    if trimmedOld == trimmedNew {
      return try listProfiles()
    }
    guard Self.isValidNewProfileName(trimmedNew), trimmedNew != "default" else {
      throw UIServiceError(.badRequest, "Invalid profile name '\(newName)'.")
    }

    let fm = FileManager.default
    let oldDir = config.profilesDir.appendingPathComponent(trimmedOld, isDirectory: true)
    let newDir = config.profilesDir.appendingPathComponent(trimmedNew, isDirectory: true)
    guard fm.fileExists(atPath: oldDir.path) else {
      throw UIServiceError(.notFound, "Profile '\(trimmedOld)' was not found.")
    }
    if fm.fileExists(atPath: newDir.path) {
      throw UIServiceError(.conflict, "Profile '\(trimmedNew)' already exists.")
    }

    let activeSidecar = oauthSidecars.withLock { dict in
      dict.removeValue(forKey: trimmedOld)
    }
    activeSidecar?.stop()

    do {
      try fm.moveItem(at: oldDir, to: newDir)
    } catch {
      throw UIServiceError(.internalServerError, error.localizedDescription)
    }

    let recentPaths = stateLock.withLock { _ in loadPersistedState().recentWorkspaces }
    for wsPath in recentPaths {
      let wsURL = URL(fileURLWithPath: wsPath).standardizedFileURL
      let folderURL = wsURL.appendingPathComponent(".agentc", isDirectory: true)
      if var loaded = ProjectSettings.load(fromFolder: folderURL),
        loaded.agent?.profile?.trimmingCharacters(in: .whitespacesAndNewlines) == trimmedOld
      {
        loaded.agent?.profile = trimmedNew
        _ = try? saveProject(
          request: SaveProjectSettingsRequest(workspacePath: wsURL.path, settings: loaded)
        )
      }
    }

    Self.invalidateProfileSizeCache(for: oldDir.path)
    Self.invalidateProfileSizeCache(for: newDir.path)
    return try listProfiles()
  }

  func launch(
    mode: String,
    configurations: String? = nil,
    terminal: String? = nil,
    workspacePath workspaceOverride: String? = nil,
    profileOverride: String? = nil
  ) async throws -> LaunchResponse {
    let trimmed = mode.trimmingCharacters(in: .whitespacesAndNewlines)
    guard trimmed == "run" || trimmed == "sh" else {
      throw UIServiceError(.badRequest, "Invalid launch mode '\(mode)'. Expected 'run' or 'sh'.")
    }

    let workspaceURL = resolveWorkspaceURL(workspaceOverride)
    var isDir: ObjCBool = false
    guard FileManager.default.fileExists(atPath: workspaceURL.path, isDirectory: &isDir),
      isDir.boolValue
    else {
      throw UIServiceError(.badRequest, "Workspace directory does not exist: \(workspaceURL.path)")
    }
    let workspacePath = workspaceURL.path
    let binPath = Self.resolveAgentcExecutablePath()
    var execArgs = [binPath, trimmed]
    var execCmd = "\(Self.shellQuoteIfNeeded(binPath)) \(trimmed)"
    if trimmed == "run",
      let configs = configurations?.trimmingCharacters(in: .whitespacesAndNewlines),
      !configs.isEmpty
    {
      execArgs += ["-c", configs]
      execCmd += " -c \(Self.shellQuoteIfNeeded(configs))"
    }
    if let prof = profileOverride?.trimmingCharacters(in: .whitespacesAndNewlines),
      !prof.isEmpty
    {
      execArgs += ["-p", prof]
      execCmd += " -p \(Self.shellQuoteIfNeeded(prof))"
    }
    let projectSettings = try? getProject(workspacePath: workspacePath).settings
    if projectSettings?.agent?.executionMode == .local {
      execArgs.append("--local")
      execCmd += " --local"
      if let fence = projectSettings?.agent?.localNetworkFence, fence != .proxyOnly {
        execArgs += ["--local-network", fence.rawValue]
        execCmd += " --local-network \(Self.shellQuoteIfNeeded(fence.rawValue))"
      }
      if let privacy = projectSettings?.agent?.localPrivacy, privacy != .standard {
        execArgs += ["--local-privacy", privacy.rawValue]
        execCmd += " --local-privacy \(Self.shellQuoteIfNeeded(privacy.rawValue))"
      }
    } else if !(projectSettings?.agent?.hostBinaries ?? []).isEmpty {
      execArgs.append("--allow-host-binaries")
      execCmd += " --allow-host-binaries"
    }
    return try await launchCommandInTerminal(
      execArgs: execArgs,
      execCmd: execCmd,
      workspacePath: workspacePath,
      terminal: terminal
    )
  }

  private func launchCommandInTerminal(
    execArgs: [String],
    execCmd: String,
    workspacePath: String,
    terminal: String? = nil
  ) async throws -> LaunchResponse {
    let fullShellCommand = "cd \(Self.shellQuoteIfNeeded(workspacePath)) && \(execCmd)"

    let available = Self.detectTerminals()
    let resolvedTerminal: String
    if let explicit = terminal?.trimmingCharacters(in: .whitespacesAndNewlines), !explicit.isEmpty {
      guard available.contains(where: { $0.id == explicit && $0.installed }) else {
        throw UIServiceError(.badRequest, "Unsupported or unavailable terminal '\(explicit)'.")
      }
      resolvedTerminal = explicit
    } else {
      let preferred = stateLock.withLock { _ in loadPersistedState().preferredTerminal }
      resolvedTerminal = Self.resolveSelectedTerminal(preferred: preferred, available: available)
    }

    if resolvedTerminal == "copy" {
      return LaunchResponse(
        launched: false,
        command: fullShellCommand,
        message: "Command ready to copy.",
        terminalId: "copy",
        copyOnly: true
      )
    }

    #if os(macOS)
      guard
        let descriptor = Self.macTerminalCatalog().first(where: { $0.id == resolvedTerminal }),
        let appPath = Self.installedBundlePath(for: descriptor)
      else {
        throw UIServiceError(.badRequest, "Terminal '\(resolvedTerminal)' is not installed.")
      }

      switch resolvedTerminal {
      case "rex":
        let rexBin = Self.resolveRexExecutable(appPath: appPath)
        let blockLabel = "agentc · \(URL(fileURLWithPath: workspacePath).lastPathComponent)"
        var rexRunArgs = [
          "run",
          "--cwd", workspacePath,
          "--interactive",
          "--label", blockLabel,
          "--",
        ]
        rexRunArgs.append(contentsOf: execArgs)
        do {
          try await Self.runTerminalProcess(
            executable: rexBin,
            arguments: rexRunArgs,
            terminalName: descriptor.name
          )
        } catch {
          var rexNewArgs = [
            "new",
            "--cwd", workspacePath,
            "--interactive",
            "--window", blockLabel,
            "--",
          ]
          rexNewArgs.append(contentsOf: execArgs)
          try await Self.runTerminalProcess(
            executable: rexBin,
            arguments: rexNewArgs,
            terminalName: descriptor.name
          )
        }
        try? await Self.runTerminalProcess(
          executable: .path("/usr/bin/open"),
          arguments: ["-a", appPath],
          terminalName: descriptor.name
        )
        return LaunchResponse(
          launched: true,
          command: fullShellCommand,
          message: "Launched Rex session.",
          terminalId: "rex",
          copyOnly: false
        )

      case "ghostty":
        let escapedWorkspace = Self.appleScriptEscape(workspacePath)
        let escapedExec = Self.appleScriptEscape(execCmd)
        let script = """
          tell application "Ghostty"
            set cfg to new surface configuration
            set initial working directory of cfg to "\(escapedWorkspace)"
            set command of cfg to "/bin/zsh -lic " & quoted form of "\(escapedExec)"
            set wait after command of cfg to true
            if (count of windows) > 0 then
              new tab in front window with configuration cfg
            else
              new window with configuration cfg
            end if
            activate
          end tell
          """
        try await Self.runTerminalProcess(
          executable: .path("/usr/bin/osascript"),
          arguments: ["-e", script],
          terminalName: descriptor.name
        )
        return LaunchResponse(
          launched: true,
          command: fullShellCommand,
          message: "Launched Ghostty session.",
          terminalId: "ghostty",
          copyOnly: false
        )

      case "iterm2":
        let escapedFull = Self.appleScriptEscape(fullShellCommand)
        let script = """
          tell application "iTerm"
            if (count of windows) > 0 then
              tell current window to create tab with default profile command "\(escapedFull)"
            else
              create window with default profile command "\(escapedFull)"
            end if
            activate
          end tell
          """
        try await Self.runTerminalProcess(
          executable: .path("/usr/bin/osascript"),
          arguments: ["-e", script],
          terminalName: descriptor.name
        )
        return LaunchResponse(
          launched: true,
          command: fullShellCommand,
          message: "Launched iTerm2 session.",
          terminalId: "iterm2",
          copyOnly: false
        )

      case "kitty":
        try await Self.runTerminalProcess(
          executable: .path("/usr/bin/open"),
          arguments: [
            "-na", appPath, "--args", "--directory", workspacePath, "--hold", "/bin/zsh", "-lic",
            execCmd,
          ],
          terminalName: descriptor.name
        )
        return LaunchResponse(
          launched: true,
          command: fullShellCommand,
          message: "Launched kitty session.",
          terminalId: "kitty",
          copyOnly: false
        )

      case "wezterm":
        let weztermBin = URL(fileURLWithPath: appPath)
          .appendingPathComponent("Contents/MacOS/wezterm").path
        try await Self.runTerminalProcess(
          executable: .path(FilePath(weztermBin)),
          arguments: ["start", "--cwd", workspacePath, "--", "/bin/zsh", "-lic", execCmd],
          terminalName: descriptor.name
        )
        return LaunchResponse(
          launched: true,
          command: fullShellCommand,
          message: "Launched WezTerm session.",
          terminalId: "wezterm",
          copyOnly: false
        )

      case "alacritty":
        try await Self.runTerminalProcess(
          executable: .path("/usr/bin/open"),
          arguments: [
            "-na", appPath, "--args", "--working-directory", workspacePath, "-e", "/bin/zsh",
            "-lic", execCmd,
          ],
          terminalName: descriptor.name
        )
        return LaunchResponse(
          launched: true,
          command: fullShellCommand,
          message: "Launched Alacritty session.",
          terminalId: "alacritty",
          copyOnly: false
        )

      case "rio":
        let rioBin = URL(fileURLWithPath: appPath)
          .appendingPathComponent("Contents/MacOS/rio").path
        try await Self.runTerminalProcess(
          executable: .path(FilePath(rioBin)),
          arguments: ["--working-dir", workspacePath, "-e", "/bin/zsh", "-lic", execCmd],
          terminalName: descriptor.name
        )
        return LaunchResponse(
          launched: true,
          command: fullShellCommand,
          message: "Launched Rio session.",
          terminalId: "rio",
          copyOnly: false
        )

      case "warp", "cmux", "tabby", "hyper", "wave", "windterm", "electerm":
        try await Self.runTerminalProcess(
          executable: .path("/usr/bin/open"),
          arguments: ["-a", appPath, workspacePath],
          terminalName: descriptor.name
        )
        return LaunchResponse(
          launched: true,
          command: execCmd,
          message: "Opened \(descriptor.name). Paste the copied command to start.",
          terminalId: resolvedTerminal,
          copyOnly: true
        )

      case "terminal":
        let escapedFull = Self.appleScriptEscape(fullShellCommand)
        try await Self.runTerminalProcess(
          executable: .path("/usr/bin/osascript"),
          arguments: [
            "-e", "tell application \"Terminal\"",
            "-e", "do script \"\(escapedFull)\"",
            "-e", "activate",
            "-e", "end tell",
          ],
          terminalName: descriptor.name
        )
        return LaunchResponse(
          launched: true,
          command: fullShellCommand,
          message: "Launched Terminal session.",
          terminalId: "terminal",
          copyOnly: false
        )

      default:
        throw UIServiceError(.badRequest, "Unsupported terminal '\(resolvedTerminal)'.")
      }
    #else
      throw UIServiceError(
        .notImplemented,
        "Launching Terminal is only supported on macOS. Run manually: \(fullShellCommand)"
      )
    #endif
  }

  func launchProfileLoginTerminal(
    profileName: String,
    agentId: String,
    terminal: String? = nil,
    isolatedBrowser: Bool = false
  ) async throws -> LaunchResponse {
    let trimmedProfile = profileName.trimmingCharacters(in: .whitespacesAndNewlines)
    let trimmedAgent = agentId.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmedProfile.isEmpty, Self.isValidNewProfileName(trimmedProfile) else {
      throw UIServiceError(.badRequest, "Invalid profile name '\(profileName)'.")
    }
    guard !trimmedAgent.isEmpty else {
      throw UIServiceError(.badRequest, "Agent ID cannot be empty.")
    }

    let fm = FileManager.default
    let profileDir = config.profilesDir.appendingPathComponent(trimmedProfile, isDirectory: true)
    let homeDir = profileDir.appendingPathComponent("home", isDirectory: true)
    do {
      try fm.createDirectory(at: homeDir, withIntermediateDirectories: true)
    } catch {
      throw UIServiceError(.internalServerError, error.localizedDescription)
    }

    let binPath = Self.resolveAgentcExecutablePath()
    var execArgs = [binPath, "auth", "-p", trimmedProfile, "-a", trimmedAgent]
    var execCmd =
      "\(Self.shellQuoteIfNeeded(binPath)) auth -p \(Self.shellQuoteIfNeeded(trimmedProfile)) -a \(Self.shellQuoteIfNeeded(trimmedAgent))"
    if isolatedBrowser {
      execArgs.append("--isolated-browser")
      execCmd += " --isolated-browser"
    }
    return try await launchCommandInTerminal(
      execArgs: execArgs,
      execCmd: execCmd,
      workspacePath: profileDir.path,
      terminal: terminal
    )
  }

  func reveal(path: String) async throws -> RevealResponse {
    let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else {
      throw UIServiceError(.badRequest, "Path must not be empty.")
    }

    let target = URL(fileURLWithPath: Self.expandTilde(trimmed))
      .resolvingSymlinksInPath()
      .standardizedFileURL
      .path

    let persistedWorkspaces = stateLock.withLock { _ in loadPersistedState().recentWorkspaces }
      .map { URL(fileURLWithPath: $0) }
    let allowedRoots = ([
      currentWorkspaceURL(),
      config.profilesDir,
      config.configurationsDir,
      config.telemetryStore.baseDirectory,
    ] + persistedWorkspaces).map { $0.resolvingSymlinksInPath().standardizedFileURL.path }

    guard allowedRoots.contains(where: { Self.path(target, isInsideOrEqualTo: $0) }) else {
      throw UIServiceError(.forbidden, "Path is outside allowed workspace, profiles, and configurations directories.")
    }

    guard FileManager.default.fileExists(atPath: target) else {
      throw UIServiceError(.notFound, "Path does not exist: \(target)")
    }

    #if os(macOS)
      do {
        let result = try await Subprocess.run(
          .path("/usr/bin/open"),
          arguments: ["-R", target],
          output: .discarded,
          error: .string(limit: 4096)
        )
        guard result.terminationStatus.isSuccess else {
          let stderr = result.standardError.trimmingCharacters(in: .whitespacesAndNewlines)
          let detail = stderr.isEmpty ? "open exited with \(result.terminationStatus)." : stderr
          throw UIServiceError(.internalServerError, "Failed to reveal path in Finder: \(detail)")
        }
      } catch let error as UIServiceError {
        throw error
      } catch {
        throw UIServiceError(.internalServerError, "Failed to reveal path in Finder: \(error.localizedDescription)")
      }

      return RevealResponse(revealed: true, path: target)
    #else
      throw UIServiceError(.notImplemented, "Reveal in Finder is only supported on macOS.")
    #endif
  }

  private struct CachedProfileDirectorySize: Sendable {
    let dirModTime: TimeInterval
    let homeModTime: TimeInterval
    let computedAt: TimeInterval
    let sizeBytes: Int64
    let lastModified: Date?
  }

  private static let profileDirectorySizeCache = Mutex<[String: CachedProfileDirectorySize]>([:])

  static func invalidateProfileSizeCache(for path: String? = nil) {
    profileDirectorySizeCache.withLock { cache in
      if let path {
        cache.removeValue(forKey: path)
      } else {
        cache.removeAll()
      }
    }
  }

  private static func resolveCachedProfileSize(
    manager: ProfileManager,
    quick: ProfileDetails
  ) -> (sizeBytes: Int64, lastModified: Date?) {
    let fm = FileManager.default
    let dirMod = ((try? fm.attributesOfItem(atPath: quick.path.path)[.modificationDate]) as? Date)?
      .timeIntervalSince1970 ?? 0
    let homeMod = quick.homeDirectoryExists
      ? (((try? fm.attributesOfItem(atPath: quick.homeDirectory.path)[.modificationDate]) as? Date)?
        .timeIntervalSince1970 ?? 0)
      : 0
    let now = Date().timeIntervalSinceReferenceDate
    let key = quick.path.path

    if let cached = profileDirectorySizeCache.withLock({ $0[key] }),
      cached.dirModTime == dirMod,
      cached.homeModTime == homeMod,
      (now - cached.computedAt) < 45.0
    {
      return (cached.sizeBytes, cached.lastModified)
    }

    let full = try? manager.inspect(name: quick.name)
    let size = full?.sizeBytes ?? 0
    let lastMod = full?.lastModified ?? quick.lastModified
    profileDirectorySizeCache.withLock { cache in
      cache[key] = CachedProfileDirectorySize(
        dirModTime: dirMod,
        homeModTime: homeMod,
        computedAt: now,
        sizeBytes: size,
        lastModified: lastMod
      )
    }
    return (size, lastMod)
  }

  func listProfiles() throws -> ProfilesResponse {
    let manager = ProfileManager(storageDirectory: config.profilesDir)
    let infos: [ProfileInfo]
    do {
      infos = try manager.list()
    } catch let error as ProfileManagerError {
      throw mapProfileError(error)
    }

    let workspacesByProfile = mapWorkspacesByProfile()
    let fm = FileManager.default

    var items: [ProfileItem] = []
    items.reserveCapacity(infos.count)
    for info in infos {
      if let details = try? manager.inspectQuick(name: info.name) {
        let (sizeBytes, lastModified) = Self.resolveCachedProfileSize(manager: manager, quick: details)
        let identity = ProfileIdentityStore.loadOrCreate(in: details.path)
        let agents = detectLoggedInAgents(homeDir: details.homeDirectory, fm: fm)
        let agentDetails = detectAgentDetails(
          profileDir: details.path,
          homeDir: details.homeDirectory,
          fm: fm
        )
        let installed = agentDetails.filter(\.installed).map(\.id)
        let browserInitialized = fm.fileExists(
          atPath: details.path.appendingPathComponent("oauth-browser/Default", isDirectory: true).path
        )
        items.append(
          ProfileItem(
            name: details.name,
            path: details.path.path,
            homeDirectory: details.homeDirectory.path,
            homeDirectoryExists: details.homeDirectoryExists,
            sizeBytes: sizeBytes,
            sizeFormatted: ProfilesCommand.formatSize(sizeBytes),
            lastModified: lastModified.map(ProfilesCommand.formatDate),
            boundCountryCode: identity.boundCountryCode,
            boundTimezone: identity.boundTimezone,
            lastExitIP: identity.lastExitIP,
            preferredProxyNode: identity.preferredProxyNode,
            preferredLandingProxy: identity.preferredLandingProxy,
            machineIdPrefix: String(identity.machineId.prefix(12)),
            guestMAC: identity.guestMACString,
            defaultHostname: identity.defaultHostname,
            loggedInAgents: agents,
            installedAgents: installed,
            agentDetails: agentDetails,
            usedByWorkspaces: workspacesByProfile[details.name] ?? [],
            browserInitialized: browserInitialized
          ))
      }
    }

    return ProfilesResponse(
      storageDirectory: config.profilesDir.path,
      profiles: items
    )
  }

  func updateProfileRoute(
    name: String,
    proxyNode: String?,
    landingProxy: String?
  ) throws -> ProfilesResponse {
    let dir = config.profilesDir.appendingPathComponent(name, isDirectory: true)
    ProfileIdentityStore.updatePreferredRoute(
      in: dir,
      proxyNode: proxyNode,
      landingProxy: landingProxy
    )
    quotaProxyPool.invalidateAll()
    AgentQuotaService.invalidateCache(for: dir.appendingPathComponent("home", isDirectory: true))
    return try listProfiles()
  }

  static func defaultWebURL(for agentId: String?) -> String {
    switch agentId?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
    case "claude":
      return "https://claude.ai"
    case "codex":
      return "https://chatgpt.com"
    case "copilot":
      return "https://github.com/copilot"
    case "agy":
      return "https://idx.google.com"
    default:
      return "https://claude.ai"
    }
  }

  static func buildOAuthBrowserLaunchSpec(
    appPath: String,
    executablePath: String?,
    socks5Port: UInt16,
    browserDataDir: URL,
    timezone: String,
    locale: String = OverseasPersona.defaultLocale,
    baseEnvironment: [String: String] = ProcessInfo.processInfo.environment,
    initialURL: String = "https://claude.ai"
  ) -> OAuthBrowserLaunchSpec {
    let socksURL = "socks5://127.0.0.1:\(socks5Port)"
    let trimmedURL = initialURL.trimmingCharacters(in: .whitespacesAndNewlines)
    let targetURL = trimmedURL.isEmpty ? "https://claude.ai" : trimmedURL
    let browserArgs = [
      "--proxy-server=\(socksURL)",
      "--host-resolver-rules=MAP * ~NOTFOUND , EXCLUDE 127.0.0.1",
      "--force-webrtc-ip-handling-policy=disable_non_proxied_udp",
      "--lang=en-US",
      "--accept-lang=en-US,en",
      "--user-data-dir=\(browserDataDir.path)",
      "--no-first-run",
      targetURL,
    ]
    let resolvedExecutable: String
    let resolvedArguments: [String]
    if let exec = executablePath?.trimmingCharacters(in: .whitespacesAndNewlines), !exec.isEmpty {
      resolvedExecutable = exec
      resolvedArguments = browserArgs
    } else {
      resolvedExecutable = "/usr/bin/open"
      resolvedArguments = ["-na", appPath, "--args"] + browserArgs
    }
    let effectiveLocale = locale.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      ? "en_US.UTF-8"
      : locale
    var env = baseEnvironment
    env["TZ"] = timezone
    env["LANG"] = effectiveLocale
    env["LC_ALL"] = effectiveLocale
    env["LANGUAGE"] = "en_US:en"
    return OAuthBrowserLaunchSpec(
      executablePath: resolvedExecutable,
      arguments: resolvedArguments,
      environment: env
    )
  }

  static func seedOAuthBrowserEnglishPreferences(in browserDataDir: URL) {
    let fm = FileManager.default
    // Do not overwrite Preferences while an existing Chromium instance holds SingletonLock.
    let lockURL = browserDataDir.appendingPathComponent("SingletonLock")
    if (try? fm.attributesOfItem(atPath: lockURL.path)) != nil {
      return
    }
    let defaultDir = browserDataDir.appendingPathComponent("Default", isDirectory: true)
    try? fm.createDirectory(at: defaultDir, withIntermediateDirectories: true)
    let prefsURL = defaultDir.appendingPathComponent("Preferences")

    var root: [String: Any] = [:]
    if let existingData = try? Data(contentsOf: prefsURL),
      let parsed = try? JSONSerialization.jsonObject(with: existingData) as? [String: Any]
    {
      root = parsed
    }

    var intl = (root["intl"] as? [String: Any]) ?? [:]
    intl["accept_languages"] = "en-US,en"
    intl["selected_languages"] = "en-US,en"
    root["intl"] = intl

    var translate = (root["translate"] as? [String: Any]) ?? [:]
    translate["enabled"] = false
    root["translate"] = translate

    if let encoded = try? JSONSerialization.data(withJSONObject: root, options: [.sortedKeys]) {
      try? encoded.write(to: prefsURL, options: .atomic)
    }
  }

  func launchOAuthBrowser(profileName: String, initialURL: String? = nil) async throws -> String {
    let dir = config.profilesDir.appendingPathComponent(profileName, isDirectory: true)
    let identity = ProfileIdentityStore.loadOrCreate(in: dir)
    let cfg = VMProxyStore.load(from: config.proxyConfigFile).resolved(for: identity)
    guard !cfg.nodes.isEmpty else {
      throw UIServiceError(.badRequest, "No proxy nodes configured.")
    }
    let sidecar = try await ProxySidecar.start(config: cfg, logLevel: "warning")
    let previous = oauthSidecars.withLock { dict -> ProxySidecar? in
      let old = dict[profileName]
      dict[profileName] = sidecar
      return old
    }
    previous?.stop()

    let socksURL = "socks5://127.0.0.1:\(sidecar.socks5Proxy.port)"
    #if os(macOS)
      let fm = FileManager.default
      let candidates = [
        "/Applications/Google Chrome.app",
        "/Applications/Brave Browser.app",
        "/Applications/Arc.app",
        "/Applications/Microsoft Edge.app",
        "/Applications/Chromium.app",
      ]
      if let appPath = candidates.first(where: { fm.fileExists(atPath: $0) }) {
        let browserDataDir = dir.appendingPathComponent("oauth-browser", isDirectory: true)
        try? fm.createDirectory(at: browserDataDir, withIntermediateDirectories: true)
        Self.seedOAuthBrowserEnglishPreferences(in: browserDataDir)
        let cachedTZ = cfg.cachedGeo(for: identity)?.timezone
        let validCachedTZ = (cachedTZ?.isEmpty == false) ? cachedTZ : nil
        let targetTZ = identity.boundTimezone ?? validCachedTZ ?? OverseasPersona.defaultTimezone
        let execPath = Bundle(path: appPath)?.executableURL?.path
        let spec = Self.buildOAuthBrowserLaunchSpec(
          appPath: appPath,
          executablePath: execPath,
          socks5Port: sidecar.socks5Proxy.port,
          browserDataDir: browserDataDir,
          timezone: targetTZ,
          locale: OverseasPersona.defaultLocale,
          initialURL: initialURL ?? "https://claude.ai"
        )
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: spec.executablePath)
        proc.arguments = spec.arguments
        proc.environment = spec.environment
        try proc.run()
        return "\(sidecar.routeLabel) (\(socksURL))"
      }
    #endif
    return socksURL
  }

  private func detectLoggedInAgents(homeDir: URL, fm: FileManager) -> [String] {
    let checks: [(label: String, paths: [String])] = [
      ("Claude", [".claude/.credentials.json", ".claude/.claude.json", ".claude.json", ".claude/projects"]),
      ("Codex", [".codex/auth.json", ".codex/sessions"]),
      ("Antigravity", [".gemini/antigravity-cli/brain", ".gemini/antigravity-cli"]),
      ("Copilot", [".copilot/config.json", ".copilot/session-state"]),
    ]
    var result: [String] = []
    for item in checks {
      let hasFile = item.paths.contains(where: { fm.fileExists(atPath: homeDir.appendingPathComponent($0).path) })
      let hasCred = item.label == "Claude" && ProfileCredentialSync.hasClaudeCredentials(profileHomeDir: homeDir)
      if hasFile || hasCred {
        result.append(item.label)
      }
    }
    return result
  }

  private func detectInstalledAgents(homeDir: URL, fm: FileManager) -> [String] {
    let localBin = homeDir.appendingPathComponent(".local/bin", isDirectory: true)
    return Self.supportedUpdateAgentOrder.filter { agentId in
      let binPath = localBin.appendingPathComponent(agentId).path
      // Use attributesOfItem (lstat) instead of fileExists because container symlinks
      // point to /home/agent/... which does not exist on the macOS host.
      return (try? fm.attributesOfItem(atPath: binPath)) != nil
    }
  }

  private static let agentVersionsCacheFile = "agent-versions.json"

  private static func loadCachedAgentVersions(in profileDir: URL) -> [String: String] {
    let url = profileDir.appendingPathComponent(agentVersionsCacheFile)
    guard let data = try? Data(contentsOf: url),
      let decoded = try? JSONDecoder().decode([String: String].self, from: data)
    else {
      return [:]
    }
    return decoded
  }

  private static func saveCachedAgentVersions(_ versions: [String: String], in profileDir: URL) {
    var existing = loadCachedAgentVersions(in: profileDir)
    for (k, v) in versions where !v.isEmpty {
      existing[k] = v
    }
    let url = profileDir.appendingPathComponent(agentVersionsCacheFile)
    if let data = try? JSONEncoder().encode(existing) {
      try? data.write(to: url, options: .atomic)
    }
  }

  static func extractVersionFromSymlinkTarget(agentId: String, target: String) -> String? {
    let last = URL(fileURLWithPath: target).lastPathComponent
    guard !last.isEmpty else { return nil }
    switch agentId {
    case "claude":
      // e.g. /home/agent/.local/share/claude/versions/2.1.348
      if target.contains("/versions/"), last.first?.isNumber == true {
        return last
      }
      return nil
    case "codex":
      // e.g. /home/agent/.codex/packages/standalone/releases/0.175.0-aarch64-unknown-linux-musl
      if let dash = last.firstIndex(of: "-") {
        let prefix = String(last[..<dash])
        if prefix.first?.isNumber == true {
          return prefix
        }
      }
      return last.first?.isNumber == true ? last : nil
    default:
      return nil
    }
  }

  private func detectAgentDetails(
    profileDir: URL,
    homeDir: URL,
    fm: FileManager
  ) -> [InstalledAgentInfo] {
    let localBin = homeDir.appendingPathComponent(".local/bin", isDirectory: true)
    let cachedVersions = Self.loadCachedAgentVersions(in: profileDir)
    let loginPathsByAgent: [String: [String]] = [
      "claude": [".claude/.credentials.json", ".claude/.claude.json", ".claude.json", ".claude/projects"],
      "codex": [".codex/auth.json", ".codex/sessions"],
      "agy": [".gemini/antigravity-cli/brain", ".gemini/antigravity-cli"],
      "copilot": [".copilot/config.json", ".copilot/session-state"],
    ]

    return Self.supportedUpdateAgentOrder.map { agentId in
      let binPath = localBin.appendingPathComponent(agentId).path
      let attrs = try? fm.attributesOfItem(atPath: binPath)
      let installed = attrs != nil
      let loggedIn =
        (loginPathsByAgent[agentId] ?? []).contains {
          fm.fileExists(atPath: homeDir.appendingPathComponent($0).path)
        }
        || (agentId == "claude" && ProfileCredentialSync.hasClaudeCredentials(profileHomeDir: homeDir))
      let updatedAt = (attrs?[.modificationDate] as? Date).map(ProfilesCommand.formatDate)

      var version: String? = nil
      if installed {
        if agentId == "claude",
          let target = try? fm.destinationOfSymbolicLink(atPath: binPath)
        {
          version = Self.extractVersionFromSymlinkTarget(agentId: "claude", target: target)
        } else if agentId == "codex" {
          let currentLink = homeDir.appendingPathComponent(
            ".codex/packages/standalone/current"
          ).path
          if let target = try? fm.destinationOfSymbolicLink(atPath: currentLink) {
            version = Self.extractVersionFromSymlinkTarget(agentId: "codex", target: target)
          }
        }
        if version == nil {
          version = cachedVersions[agentId]
        }
      }

      return InstalledAgentInfo(
        id: agentId,
        installed: installed,
        loggedIn: loggedIn,
        version: version,
        updatedAt: updatedAt
      )
    }
  }

  struct AgentUpdaterSpec: Sendable {
    let id: String
    let updateCommand: String
    let versionCommand: String
  }

  static let supportedUpdateAgentOrder = ["claude", "codex", "agy", "copilot"]

  static let agentUpdaterSpecs: [String: AgentUpdaterSpec] = [
    "claude": AgentUpdaterSpec(
      id: "claude",
      updateCommand: "(command -v claude >/dev/null 2>&1 && claude update) || (curl -fsSL https://claude.ai/install.sh | bash)",
      versionCommand: "claude --version 2>/dev/null | head -n 1"
    ),
    "codex": AgentUpdaterSpec(
      id: "codex",
      updateCommand: "curl -fsSL https://chatgpt.com/codex/install.sh | CODEX_NON_INTERACTIVE=1 sh",
      versionCommand: "codex --version 2>/dev/null | head -n 1"
    ),
    "agy": AgentUpdaterSpec(
      id: "agy",
      updateCommand: """
        _agy_tmp="$(mktemp -d)" && curl -fsSL https://antigravity.google/cli/install.sh | bash -s -- --dir "$_agy_tmp" && mkdir -p "$HOME/.local/bin" && mv -f "$_agy_tmp/agy" "$HOME/.local/bin/agy" && rm -rf "$_agy_tmp"
        """,
      versionCommand: "agy --version 2>/dev/null | head -n 1"
    ),
    "copilot": AgentUpdaterSpec(
      id: "copilot",
      updateCommand: "curl -fsSL https://gh.io/copilot-install | bash",
      versionCommand: "copilot --version 2>/dev/null | head -n 1"
    ),
  ]

  static func buildAgentUpdateScript(targets: [String]) -> String {
    var lines: [String] = [
      "export PATH=\"$HOME/.local/bin:$HOME/.bun/bin:$PATH\"",
      "set +e",
      "set -o pipefail 2>/dev/null || true",
    ]
    for id in targets {
      guard let spec = agentUpdaterSpecs[id] else { continue }
      lines.append(
        """
        _err_file="$(mktemp)"
        ( set -o pipefail 2>/dev/null || true; \(spec.updateCommand) ) >"$_err_file" 2>&1
        _rc=$?
        if [ "$_rc" -eq 0 ]; then
          _ver="$( (\(spec.versionCommand)) | tr -d '\\r\\n' | tr '|' ' ' )"
          printf '__AGENTC_UPDATE__|%s|OK|%s\\n' '\(id)' "$_ver"
        else
          _msg="$(sed -E 's/\\x1b\\[[0-9;]*[a-zA-Z]//g' "$_err_file" | grep -v '^[[:space:]]*$' | tail -n 5 | tr '\\r\\n' ' ' | tr '|' ' ' | cut -c1-360)"
          if [ -z "$_msg" ]; then
            _msg="exit code $_rc"
          fi
          printf '__AGENTC_UPDATE__|%s|FAIL|%s\\n' '\(id)' "$_msg"
        fi
        rm -f "$_err_file"
        """
      )
    }
    return lines.joined(separator: "\n")
  }

  static func parseAgentUpdateOutput(_ output: String, targets: [String]) -> [AgentUpdateResult] {
    var byId: [String: AgentUpdateResult] = [:]
    for rawLine in output.split(whereSeparator: \.isNewline) {
      let line = String(rawLine)
      guard line.hasPrefix("__AGENTC_UPDATE__|") else { continue }
      let parts = line.split(separator: "|", maxSplits: 3, omittingEmptySubsequences: false)
      guard parts.count >= 3 else { continue }
      let id = String(parts[1])
      let status = String(parts[2])
      let detail = parts.count >= 4 ? String(parts[3]).trimmingCharacters(in: .whitespacesAndNewlines) : ""
      if status == "OK" {
        byId[id] = AgentUpdateResult(
          agentId: id,
          succeeded: true,
          version: detail.isEmpty ? nil : detail,
          error: nil
        )
      } else {
        byId[id] = AgentUpdateResult(
          agentId: id,
          succeeded: false,
          version: nil,
          error: detail.isEmpty ? "Update command failed" : detail
        )
      }
    }

    let fallbackTail = output
      .split(whereSeparator: \.isNewline)
      .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { !$0.isEmpty && !$0.hasPrefix("__AGENTC_UPDATE__|") }
      .suffix(4)
      .joined(separator: " ")

    return targets.map { id in
      byId[id]
        ?? AgentUpdateResult(
          agentId: id,
          succeeded: false,
          version: nil,
          error: fallbackTail.isEmpty
            ? "No update status reported"
            : String(fallbackTail.prefix(360))
        )
    }
  }

  func updateProfileAgents(
    profileName: String,
    agentId: String? = nil
  ) async throws -> AgentUpdateResponse {
    let trimmedProfile = profileName.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmedProfile.isEmpty else {
      throw UIServiceError(.badRequest, "Profile name cannot be empty.")
    }

    let manager = ProfileManager(storageDirectory: config.profilesDir)
    let details: ProfileDetails
    do {
      details = try manager.inspectQuick(name: trimmedProfile)
    } catch let error as ProfileManagerError {
      throw mapProfileError(error)
    }

    let targets: [String]
    if let rawAgent = agentId?.trimmingCharacters(in: .whitespacesAndNewlines), !rawAgent.isEmpty {
      guard Self.agentUpdaterSpecs[rawAgent] != nil else {
        throw UIServiceError(.badRequest, "Unsupported agent '\(rawAgent)' for update.")
      }
      targets = [rawAgent]
    } else {
      let installed = detectInstalledAgents(homeDir: details.homeDirectory, fm: .default)
      guard !installed.isEmpty else {
        throw UIServiceError(
          .badRequest,
          "No agents are installed in profile '\(trimmedProfile)' yet. Choose a specific agent to install."
        )
      }
      targets = installed
    }

    let fm = FileManager.default
    let emptyWorkspace = fm.temporaryDirectory.appendingPathComponent(
      "agentc-update-agent-\(UUID().uuidString)", isDirectory: true)
    try fm.createDirectory(at: emptyWorkspace, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: emptyWorkspace) }

    let script = Self.buildAgentUpdateScript(targets: targets)
    let binPath = Self.resolveAgentcExecutablePath()
    let args = [
      "sh",
      "-p", trimmedProfile,
      "-c", targets[0],
      "--",
      script,
    ]

    let output: String = try await Task.detached(priority: .userInitiated) {
      let proc = Process()
      proc.executableURL = URL(fileURLWithPath: binPath)
      proc.arguments = args
      proc.currentDirectoryURL = emptyWorkspace

      let stdoutPipe = Pipe()
      let stderrPipe = Pipe()
      proc.standardOutput = stdoutPipe
      proc.standardError = stderrPipe
      proc.standardInput = FileHandle.nullDevice

      try proc.run()
      let stdoutData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
      let stderrData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
      proc.waitUntilExit()

      let outText = String(data: stdoutData, encoding: .utf8) ?? ""
      let errText = String(data: stderrData, encoding: .utf8) ?? ""
      if !outText.contains("__AGENTC_UPDATE__|") && proc.terminationStatus != 0 {
        let detail = errText.trimmingCharacters(in: .whitespacesAndNewlines)
        throw UIServiceError(
          .internalServerError,
          detail.isEmpty
            ? "Container exited with status \(proc.terminationStatus)."
            : String(detail.suffix(240))
        )
      }
      return outText + "\n" + errText
    }.value

    let results = Self.parseAgentUpdateOutput(output, targets: targets)
    var updatedVersions: [String: String] = [:]
    for item in results where item.succeeded {
      if let ver = item.version, !ver.isEmpty {
        updatedVersions[item.agentId] = ver
      }
    }
    if !updatedVersions.isEmpty {
      Self.saveCachedAgentVersions(updatedVersions, in: details.path)
    }
    let refreshedProfiles = try listProfiles()
    return AgentUpdateResponse(
      profileName: trimmedProfile,
      results: results,
      profiles: refreshedProfiles
    )
  }

  static func buildAgentVersionProbeScript(targets: [String]) -> String {
    var lines: [String] = [
      "export PATH=\"$HOME/.local/bin:$HOME/.bun/bin:$PATH\"",
      "set +e",
    ]
    for id in targets {
      guard let spec = agentUpdaterSpecs[id] else { continue }
      lines.append(
        """
        if command -v '\(id)' >/dev/null 2>&1; then
          _ver="$( (\(spec.versionCommand)) | tr -d '\\r\\n' | tr '|' ' ' )"
          printf '__AGENTC_UPDATE__|%s|OK|%s\\n' '\(id)' "$_ver"
        fi
        """
      )
    }
    return lines.joined(separator: "\n")
  }

  func probeProfileAgentVersions(profileName: String) async throws -> ProfilesResponse {
    let trimmedProfile = profileName.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmedProfile.isEmpty else {
      throw UIServiceError(.badRequest, "Profile name cannot be empty.")
    }

    let manager = ProfileManager(storageDirectory: config.profilesDir)
    let details: ProfileDetails
    do {
      details = try manager.inspectQuick(name: trimmedProfile)
    } catch let error as ProfileManagerError {
      throw mapProfileError(error)
    }

    let installed = detectInstalledAgents(homeDir: details.homeDirectory, fm: .default)
    guard !installed.isEmpty else {
      return try listProfiles()
    }

    let fm = FileManager.default
    let emptyWorkspace = fm.temporaryDirectory.appendingPathComponent(
      "agentc-probe-ver-\(UUID().uuidString)", isDirectory: true)
    try fm.createDirectory(at: emptyWorkspace, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: emptyWorkspace) }

    let script = Self.buildAgentVersionProbeScript(targets: installed)
    let binPath = Self.resolveAgentcExecutablePath()
    let args = [
      "sh",
      "-p", trimmedProfile,
      "-c", installed[0],
      "--",
      script,
    ]

    let output: String = try await Task.detached(priority: .userInitiated) {
      let proc = Process()
      proc.executableURL = URL(fileURLWithPath: binPath)
      proc.arguments = args
      proc.currentDirectoryURL = emptyWorkspace

      let stdoutPipe = Pipe()
      let stderrPipe = Pipe()
      proc.standardOutput = stdoutPipe
      proc.standardError = stderrPipe
      proc.standardInput = FileHandle.nullDevice

      try proc.run()
      let stdoutData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
      let stderrData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
      proc.waitUntilExit()

      let outText = String(data: stdoutData, encoding: .utf8) ?? ""
      let errText = String(data: stderrData, encoding: .utf8) ?? ""
      return outText + "\n" + errText
    }.value

    let results = Self.parseAgentUpdateOutput(output, targets: installed)
    var detected: [String: String] = [:]
    for item in results where item.succeeded {
      if let ver = item.version, !ver.isEmpty {
        detected[item.agentId] = ver
      }
    }
    if !detected.isEmpty {
      Self.saveCachedAgentVersions(detected, in: details.path)
    }
    return try listProfiles()
  }

  private static let versionRegex: NSRegularExpression? = try? NSRegularExpression(
    pattern: #"\bv?(\d+\.\d+(?:\.\d+)?)\b"#
  )

  /// Extract the leading `major.minor.patch` numeric components from version strings
  /// like `"2.1.348 (Claude Code)"`, `"v1.0.127"`, or `"codex-cli 0.175.0"`.
  static func normalizeVersionString(_ raw: String) -> String? {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty,
      let regex = versionRegex,
      let match = regex.firstMatch(
        in: trimmed,
        range: NSRange(trimmed.startIndex..., in: trimmed)
      ),
      let range = Range(match.range(at: 1), in: trimmed)
    else {
      return nil
    }
    return String(trimmed[range])
  }

  /// Returns `true` when `latest` is strictly newer than `current`.
  static func isAgentUpdateAvailable(current: String?, latest: String?) -> Bool {
    guard
      let rawCur = current, let curNorm = normalizeVersionString(rawCur),
      let rawLat = latest, let latNorm = normalizeVersionString(rawLat)
    else {
      return false
    }
    let curParts = curNorm.split(separator: ".").compactMap { Int($0) }
    let latParts = latNorm.split(separator: ".").compactMap { Int($0) }
    let count = max(curParts.count, latParts.count)
    for i in 0..<count {
      let c = i < curParts.count ? curParts[i] : 0
      let l = i < latParts.count ? latParts[i] : 0
      if l != c { return l > c }
    }
    return false
  }

  /// Returns an active loopback HTTP proxy port from the global proxy pool when enabled,
  /// allowing background GUI metadata checks to avoid leaking direct host IP.
  func acquireGlobalBackgroundHTTPProxyPort() async -> UInt16? {
    let cfg = VMProxyStore.load(from: config.proxyConfigFile)
    guard cfg.enabled, !cfg.nodes.isEmpty else { return nil }
    guard let sidecar = try? await quotaProxyPool.acquire(for: cfg) else { return nil }
    return sidecar.socks5Proxy.port
  }

  /// Fetch latest upstream versions for all supported coding agents in parallel.
  func fetchLatestAgentVersions() async -> [String: String] {
    #if os(macOS)
      if AppUpdater.isOfflineMode { return [:] }
    #endif
    let httpProxyPort = await acquireGlobalBackgroundHTTPProxyPort()
    return await withTaskGroup(of: (String, String?).self) { group in
      for agentId in Self.supportedUpdateAgentOrder {
        group.addTask {
          let ver = await Self.fetchLatestAgentVersion(for: agentId, httpProxyPort: httpProxyPort)
          return (agentId, ver)
        }
      }
      var result: [String: String] = [:]
      for await (id, ver) in group {
        if let ver, !ver.isEmpty {
          result[id] = ver
        }
      }
      return result
    }
  }

  /// Fetch remaining quota windows (5h / 7d / model pools) and reset times for a profile.
  func fetchProfileAgentQuotas(
    profileName: String,
    force: Bool = false
  ) async -> [String: AgentQuotaSnapshot] {
    let trimmedProfile = profileName.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmedProfile.isEmpty else { return [:] }
    let manager = ProfileManager(storageDirectory: config.profilesDir)
    guard let details = try? manager.inspectQuick(name: trimmedProfile) else {
      return [:]
    }
    let cfg = VMProxyStore.load(from: config.proxyConfigFile)
    let identity = ProfileIdentityStore.loadOrCreate(in: details.path)
    let effectiveCfg = cfg.resolved(for: identity)
    let installedVersions = Self.loadCachedAgentVersions(in: details.path)

    var socks5HostPort: String? = nil
    if effectiveCfg.enabled && !effectiveCfg.nodes.isEmpty {
      if let sidecar = try? await quotaProxyPool.acquire(for: effectiveCfg) {
        socks5HostPort = "127.0.0.1:\(sidecar.socks5Proxy.port)"
      }
    }

    return await AgentQuotaService.fetchQuotas(
      profileHome: details.homeDirectory,
      socks5Proxy: socks5HostPort,
      installedVersions: installedVersions,
      force: force
    )
  }

  private static func fetchLatestAgentVersion(
    for agentId: String,
    httpProxyPort: UInt16? = nil
  ) async -> String? {
    let config = URLSessionConfiguration.ephemeral
    config.timeoutIntervalForRequest = 8
    config.timeoutIntervalForResource = 10
    config.httpAdditionalHeaders = ["User-Agent": "agentc"]
    #if os(macOS)
      if let httpProxyPort, httpProxyPort > 0 {
        config.connectionProxyDictionary = [
          kCFNetworkProxiesHTTPEnable as String: 1,
          kCFNetworkProxiesHTTPProxy as String: "127.0.0.1",
          kCFNetworkProxiesHTTPPort as String: Int(httpProxyPort),
          kCFNetworkProxiesHTTPSEnable as String: 1,
          kCFNetworkProxiesHTTPSProxy as String: "127.0.0.1",
          kCFNetworkProxiesHTTPSPort as String: Int(httpProxyPort),
        ]
      }
    #endif
    let session = URLSession(configuration: config)
    defer { session.invalidateAndCancel() }

    switch agentId {
    case "claude":
      if let gcsURL = URL(
        string:
          "https://storage.googleapis.com/claude-code-dist-86c565f3-f756-42ad-8dfa-d59b1c096819/claude-code-releases/latest"
      ),
        let (data, resp) = try? await session.data(from: gcsURL),
        (resp as? HTTPURLResponse)?.statusCode == 200,
        let text = String(data: data, encoding: .utf8),
        let ver = normalizeVersionString(text)
      {
        return ver
      }
      return await fetchNPMVersion(package: "@anthropic-ai/claude-code", session: session)

    case "codex":
      return await fetchNPMVersion(package: "@openai/codex", session: session)

    case "agy":
      guard
        let url = URL(
          string:
            "https://antigravity-cli-auto-updater-974169037036.us-central1.run.app/manifests/linux_arm64.json"
        ),
        let (data, resp) = try? await session.data(from: url),
        (resp as? HTTPURLResponse)?.statusCode == 200,
        let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
        let raw = obj["version"] as? String
      else {
        return nil
      }
      return normalizeVersionString(raw) ?? raw

    case "copilot":
      guard let url = URL(string: "https://github.com/github/copilot-cli/releases/latest") else {
        return nil
      }
      var req = URLRequest(url: url)
      req.httpMethod = "HEAD"
      guard let (_, resp) = try? await session.data(for: req),
        let finalURL = resp.url?.absoluteString,
        let tagRange = finalURL.range(of: "/releases/tag/")
      else {
        return nil
      }
      let tag = String(finalURL[tagRange.upperBound...])
      return normalizeVersionString(tag) ?? tag

    default:
      return nil
    }
  }

  private static func fetchNPMVersion(package: String, session: URLSession) async -> String? {
    guard let url = URL(string: "https://registry.npmjs.org/\(package)/latest"),
      let (data, resp) = try? await session.data(from: url),
      (resp as? HTTPURLResponse)?.statusCode == 200,
      let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
      let raw = obj["version"] as? String
    else {
      return nil
    }
    return normalizeVersionString(raw) ?? raw
  }

  private func mapWorkspacesByProfile() -> [String: [String]] {
    let persisted = loadPersistedState()
    var map: [String: [String]] = [:]
    for path in persisted.recentWorkspaces {
      let wsURL = URL(fileURLWithPath: path)
      let wsName = wsURL.lastPathComponent
      let settings = try? ProjectSettings.findLocatedValidated(from: wsURL)?.settings
      let prof = (settings?.agent?.profile?.isEmpty == false) ? settings!.agent!.profile! : "default"
      map[prof, default: []].append(wsName)
    }
    return map
  }

  private func mapWorkspacesByImage() -> [String: [String]] {
    let persisted = loadPersistedState()
    var map: [String: [String]] = [:]
    for path in persisted.recentWorkspaces {
      let wsURL = URL(fileURLWithPath: path)
      let wsName = wsURL.lastPathComponent
      let settings = try? ProjectSettings.findLocatedValidated(from: wsURL)?.settings
      let rawImage = settings?.agent?.image?.trimmingCharacters(in: .whitespacesAndNewlines)
      let ref = (rawImage?.isEmpty == false) ? rawImage! : SharedOptions.defaultImage
      map[ref, default: []].append(wsName)
    }
    return map
  }

  func deleteProfile(name: String) throws -> ProfilesResponse {
    let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
    let targetDir = config.profilesDir.appendingPathComponent(trimmed, isDirectory: true)
    let targetPath = targetDir.path
    let oldSidecar = oauthSidecars.withLock { dict -> ProxySidecar? in
      dict.removeValue(forKey: trimmed)
    }
    oldSidecar?.stop()
    AgentQuotaService.invalidateCache(
      for: targetDir.appendingPathComponent("home", isDirectory: true)
    )

    let manager = ProfileManager(storageDirectory: config.profilesDir)
    do {
      try manager.delete(name: trimmed)
      let homeDir = targetDir.appendingPathComponent("home", isDirectory: true)
      ProfileCredentialSync.deleteKeychainCredentials(profileHomeDir: homeDir)
      ProfileKeychainStore.deleteProfileKeychain(profileDir: targetDir, profileHomeDir: homeDir)
      Self.invalidateProfileSizeCache(for: targetPath)
    } catch let error as ProfileManagerError {
      throw mapProfileError(error)
    }

    let remaining = (try? manager.list().map(\.name)) ?? []
    let fallbackExplicitProfile: String? = {
      if remaining.contains("default") {
        return nil
      }
      return remaining.first
    }()

    let persisted = loadPersistedState()
    for path in persisted.recentWorkspaces {
      let wsURL = URL(fileURLWithPath: path)
      var isDir: ObjCBool = false
      guard FileManager.default.fileExists(atPath: wsURL.path, isDirectory: &isDir), isDir.boolValue else {
        continue
      }
      let located = try? ProjectSettings.findLocatedValidated(from: wsURL)
      let rawProfile = located?.settings.agent?.profile?.trimmingCharacters(in: .whitespacesAndNewlines)
      let effectiveProfile = (rawProfile?.isEmpty == false) ? rawProfile! : "default"
      guard effectiveProfile == trimmed else { continue }
      if rawProfile == nil && fallbackExplicitProfile == nil {
        continue
      }
      var updatedSettings = located?.settings ?? ProjectSettings()
      var agent = updatedSettings.agent ?? ProjectSettings.AgentSettings()
      agent.profile = fallbackExplicitProfile
      updatedSettings.agent = agent
      _ = try? saveProject(
        request: SaveProjectSettingsRequest(workspacePath: wsURL.path, settings: updatedSettings)
      )
    }

    return try listProfiles()
  }

  func getConfigs(updateMessage: String? = nil) async -> ConfigRepoResponse {
    #if os(macOS)
      let shouldCheckRemote = !AppUpdater.isOfflineMode
    #else
      let shouldCheckRemote = true
    #endif
    let status = await ConfigurationsManager.status(
      at: config.configurationsDir,
      checkRemote: shouldCheckRemote
    )
    let items = configurationItems()
    let available = items.map(\.name)

    let freshness: String
    var freshnessDetail: String?
    var remoteCommit: String?

    switch status.freshness {
    case .notCloned:
      freshness = "not_cloned"
      freshnessDetail = "Configurations repository has not been cloned yet."
    case .upToDate:
      freshness = "up_to_date"
      freshnessDetail = "Local configurations match the remote HEAD."
    case .staleRemote(let rev):
      freshness = "stale_remote"
      remoteCommit = String(rev.prefix(7))
      freshnessDetail = "Remote is ahead at \(String(rev.prefix(7)))."
    case .staleLocal(let err):
      freshness = "stale_local"
      freshnessDetail = err ?? "Update interval elapsed while offline."
    case .remoteUnavailable(let err):
      freshness = "remote_unavailable"
      freshnessDetail = err ?? "Unable to reach remote."
    }

    return ConfigRepoResponse(
      directory: status.directory.path,
      isCloned: status.isCloned,
      repoURL: status.repoURL ?? ConfigurationsManager.defaultRepo,
      commitHash: status.localCommit?.revision,
      commitShortHash: status.localCommit?.shortRevision,
      commitSubject: status.localCommit?.subject,
      committedAt: status.localCommit?.committedAt,
      lastUpdated: status.lastUpdated.map { $0.formatted(.iso8601) },
      freshness: freshness,
      freshnessDetail: freshnessDetail,
      remoteCommit: remoteCommit,
      availableConfigurations: available,
      configurations: items,
      updateMessage: updateMessage
    )
  }

  func updateConfigs() async throws -> ConfigRepoResponse {
    let result: ConfigurationsManager.UpdateResult
    do {
      result = try await ConfigurationsManager.updateRepo(at: config.configurationsDir)
    } catch {
      throw UIServiceError(.internalServerError, error.localizedDescription)
    }

    let message: String
    switch result {
    case .cloned(let rev):
      if let rev, !rev.isEmpty {
        message = "Cloned configurations (\(String(rev.prefix(7))))."
      } else {
        message = "Cloned configurations."
      }
    case .updated(let from, let to):
      if let from, let to, !from.isEmpty, !to.isEmpty {
        message = "Updated configurations (\(String(from.prefix(7))) -> \(String(to.prefix(7))))."
      } else {
        message = "Updated configurations."
      }
    case .upToDate(let rev):
      if let rev, !rev.isEmpty {
        message = "Configurations are already up to date (\(String(rev.prefix(7))))."
      } else {
        message = "Configurations are already up to date."
      }
    }

    return await getConfigs(updateMessage: message)
  }

  func listImages() async -> ImagesResponse {
    let resolvedRuntime = RuntimeChoice.resolve(explicit: config.runtime)
    var options = ImageRuntimeOptions()
    options.runtime = config.runtime
    options.dockerEndpoint = config.dockerEndpoint
    options.storagePath = config.storagePath

    do {
      let managed = try await options.withRuntime { try await $0.listImages() }
      let workspacesByImage = mapWorkspacesByImage()
      let items = managed.map { image in
        let isSystem = image.name.lowercased().contains("containerization/vminit")
        let used = workspacesByImage[image.reference] ?? workspacesByImage[image.name] ?? []
        return ImageItem(
          name: image.name,
          tag: image.tag,
          reference: image.reference,
          storageUsage: image.storageUsage,
          sizeFormatted: Self.formatBytes(image.storageUsage),
          digest: image.digest,
          mediaType: image.mediaType,
          platforms: image.platforms ?? [],
          usedByWorkspaces: used,
          isSystemImage: isSystem
        )
      }
      return ImagesResponse(
        runtime: resolvedRuntime.rawValue,
        supported: true,
        message: nil,
        images: items
      )
    } catch AgentcError.imageManagementNotSupported(let runtimeName) {
      return ImagesResponse(
        runtime: runtimeName,
        supported: false,
        message: "Image management is handled by Docker directly when using the '\(runtimeName)' runtime.",
        images: []
      )
    } catch {
      return ImagesResponse(
        runtime: resolvedRuntime.rawValue,
        supported: false,
        message: error.localizedDescription,
        images: []
      )
    }
  }

  func deleteImage(reference: String) async throws -> ImagesResponse {
    let trimmed = reference.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else {
      throw UIServiceError(.badRequest, "Image reference must not be empty.")
    }

    var options = ImageRuntimeOptions()
    options.runtime = config.runtime
    options.dockerEndpoint = config.dockerEndpoint
    options.storagePath = config.storagePath

    do {
      try await options.withRuntime { try await $0.removeManagedImage(ref: trimmed) }
    } catch AgentcError.imageManagementNotSupported(let runtimeName) {
      throw UIServiceError(
        .badRequest,
        "Runtime '\(runtimeName)' does not support image management through agentc."
      )
    } catch AgentcError.imageNotFound(let ref) {
      throw UIServiceError(.notFound, "Image '\(ref)' was not found.")
    } catch {
      throw UIServiceError(.internalServerError, error.localizedDescription)
    }

    return await listImages()
  }

  func getProject(workspacePath: String?) throws -> ProjectSettingsResponse {
    let workspaceURL = resolveWorkspaceURL(workspacePath)
    let folderURL = workspaceURL.appendingPathComponent(".agentc", isDirectory: true)
    let settingsFile = folderURL.appendingPathComponent("settings.json")

    let loaded: ProjectSettings?
    do {
      loaded = try ProjectSettings.loadValidated(fromFolder: folderURL)
    } catch {
      throw UIServiceError(.badRequest, error.localizedDescription)
    }

    let settings = loaded ?? ProjectSettings()
    let profiles = (try? ProfileManager(storageDirectory: config.profilesDir).list().map(\.name)) ?? []
    let rawJSON: String
    if let loaded {
      let encoder = JSONEncoder()
      encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
      if let data = try? encoder.encode(loaded), let text = String(data: data, encoding: .utf8) {
        rawJSON = text
      } else {
        rawJSON = "{}"
      }
    } else {
      rawJSON = "{}"
    }

    let issues = Self.collectProjectIssues(settings: settings, workspaceURL: workspaceURL)

    return ProjectSettingsResponse(
      workspacePath: workspaceURL.path,
      settingsPath: settingsFile.path,
      exists: loaded != nil,
      settings: settings,
      rawJSON: rawJSON,
      commandPreview: Self.commandPreview(for: settings),
      availableConfigurations: availableConfigurations(),
      availableProfiles: profiles,
      issues: issues
    )
  }

  func saveProject(request: SaveProjectSettingsRequest) throws -> ProjectSettingsResponse {
    let workspaceURL = resolveWorkspaceURL(request.workspacePath)
    var isDir: ObjCBool = false
    guard FileManager.default.fileExists(atPath: workspaceURL.path, isDirectory: &isDir),
      isDir.boolValue
    else {
      throw UIServiceError(.badRequest, "Workspace directory does not exist: \(workspaceURL.path)")
    }

    let normalized = try validateAndNormalize(request.settings)

    let agentcDir = workspaceURL.appendingPathComponent(".agentc", isDirectory: true)
    try FileManager.default.createDirectory(at: agentcDir, withIntermediateDirectories: true)

    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    var data = try encoder.encode(normalized)
    data.append(0x0A)

    let settingsFile = agentcDir.appendingPathComponent("settings.json")
    try data.write(to: settingsFile, options: .atomic)

    return try getProject(workspacePath: workspaceURL.path)
  }

  private struct ConfigSettingsMetadata: Decodable {
    var dependsOn: [String]?
    var additionalMounts: [String]?
    var entrypoint: [String]?
  }

  func configurationItems() -> [ConfigurationItem] {
    let fm = FileManager.default
    var isDir: ObjCBool = false
    guard fm.fileExists(atPath: config.configurationsDir.path, isDirectory: &isDir), isDir.boolValue
    else {
      return []
    }
    guard
      let entries = try? fm.contentsOfDirectory(
        at: config.configurationsDir,
        includingPropertiesForKeys: [.isDirectoryKey],
        options: [.skipsHiddenFiles]
      )
    else {
      return []
    }

    var items: [ConfigurationItem] = []
    let decoder = JSONDecoder()
    for entry in entries {
      let values = try? entry.resourceValues(forKeys: [.isDirectoryKey])
      guard values?.isDirectory == true else { continue }
      let settingsURL = entry.appendingPathComponent("settings.json")
      guard fm.fileExists(atPath: settingsURL.path) else { continue }
      let metadata = (try? Data(contentsOf: settingsURL)).flatMap {
        try? decoder.decode(ConfigSettingsMetadata.self, from: $0)
      }
      let name = entry.lastPathComponent
      let hasEntrypoint = !(metadata?.entrypoint ?? []).isEmpty
      let isInteractiveAgent = hasEntrypoint && !name.hasSuffix("-acp")
      items.append(
        ConfigurationItem(
          name: name,
          dependsOn: metadata?.dependsOn ?? [],
          additionalMounts: metadata?.additionalMounts ?? [],
          hasEntrypoint: hasEntrypoint,
          isInteractiveAgent: isInteractiveAgent
        ))
    }
    items.sort { $0.name < $1.name }
    return items
  }

  func availableConfigurations() -> [String] {
    configurationItems().map(\.name)
  }

  private static func resolveProjectRelativeURL(
    _ raw: String,
    workspaceURL: URL,
    homeDirectory: URL = MigrationCheck.homeDir
  ) -> URL {
    SharedOptions.resolvePath(raw, relativeTo: workspaceURL, homeDirectory: homeDirectory)
  }

  private static func collectProjectIssues(
    settings: ProjectSettings,
    workspaceURL: URL
  ) -> [ProjectIssue] {
    let fm = FileManager.default
    var issues: [ProjectIssue] = []

    for raw in settings.agent?.additionalMounts ?? [] where !raw.isEmpty {
      let resolved = resolveProjectRelativeURL(raw, workspaceURL: workspaceURL)
      var isDir: ObjCBool = false
      if !fm.fileExists(atPath: resolved.path, isDirectory: &isDir) {
        issues.append(
          ProjectIssue(
            kind: "missing_mount",
            rawValue: raw,
            resolvedPath: resolved.path
          ))
      } else if !isDir.boolValue {
        issues.append(
          ProjectIssue(
            kind: "not_directory_mount",
            rawValue: raw,
            resolvedPath: resolved.path
          ))
      }
    }

    if let bootstrap = settings.agent?.bootstrap, !bootstrap.isEmpty {
      let resolved = resolveProjectRelativeURL(bootstrap, workspaceURL: workspaceURL)
      if !fm.fileExists(atPath: resolved.path) {
        issues.append(
          ProjectIssue(
            kind: "missing_bootstrap",
            rawValue: bootstrap,
            resolvedPath: resolved.path
          ))
      }
    }

    return issues
  }

  #if os(macOS)
    private struct MacTerminalApp {
      let id: String
      let name: String
      let candidatePaths: [String]
    }

    private static func macTerminalCatalog() -> [MacTerminalApp] {
      let userApps = MigrationCheck.homeDir.appendingPathComponent("Applications").path
      return [
        MacTerminalApp(
          id: "rex",
          name: "Rex",
          candidatePaths: ["/Applications/Rex.app", "\(userApps)/Rex.app"]
        ),
        MacTerminalApp(
          id: "ghostty",
          name: "Ghostty",
          candidatePaths: ["/Applications/Ghostty.app", "\(userApps)/Ghostty.app"]
        ),
        MacTerminalApp(
          id: "iterm2",
          name: "iTerm2",
          candidatePaths: ["/Applications/iTerm.app", "\(userApps)/iTerm.app"]
        ),
        MacTerminalApp(
          id: "kitty",
          name: "kitty",
          candidatePaths: ["/Applications/kitty.app", "\(userApps)/kitty.app"]
        ),
        MacTerminalApp(
          id: "wezterm",
          name: "WezTerm",
          candidatePaths: ["/Applications/WezTerm.app", "\(userApps)/WezTerm.app"]
        ),
        MacTerminalApp(
          id: "alacritty",
          name: "Alacritty",
          candidatePaths: ["/Applications/Alacritty.app", "\(userApps)/Alacritty.app"]
        ),
        MacTerminalApp(
          id: "rio",
          name: "Rio",
          candidatePaths: ["/Applications/Rio.app", "\(userApps)/Rio.app"]
        ),
        MacTerminalApp(
          id: "warp",
          name: "Warp",
          candidatePaths: ["/Applications/Warp.app", "\(userApps)/Warp.app"]
        ),
        MacTerminalApp(
          id: "cmux",
          name: "cmux",
          candidatePaths: ["/Applications/cmux.app", "\(userApps)/cmux.app"]
        ),
        MacTerminalApp(
          id: "tabby",
          name: "Tabby",
          candidatePaths: ["/Applications/Tabby.app", "\(userApps)/Tabby.app"]
        ),
        MacTerminalApp(
          id: "hyper",
          name: "Hyper",
          candidatePaths: ["/Applications/Hyper.app", "\(userApps)/Hyper.app"]
        ),
        MacTerminalApp(
          id: "wave",
          name: "Wave",
          candidatePaths: ["/Applications/Wave.app", "\(userApps)/Wave.app"]
        ),
        MacTerminalApp(
          id: "windterm",
          name: "WindTerm",
          candidatePaths: ["/Applications/WindTerm.app", "\(userApps)/WindTerm.app"]
        ),
        MacTerminalApp(
          id: "electerm",
          name: "Electerm",
          candidatePaths: ["/Applications/electerm.app", "\(userApps)/electerm.app"]
        ),
        MacTerminalApp(
          id: "terminal",
          name: "Terminal",
          candidatePaths: [
            "/System/Applications/Utilities/Terminal.app",
            "/Applications/Utilities/Terminal.app",
            "/Applications/Terminal.app",
            "\(userApps)/Terminal.app",
          ]
        ),
      ]
    }

    private static func installedBundlePath(for app: MacTerminalApp) -> String? {
      let fm = FileManager.default
      return app.candidatePaths.first { fm.fileExists(atPath: $0) }
    }

    private static func resolveRexExecutable(appPath: String) -> Executable {
      let fm = FileManager.default
      let candidates = [
        MigrationCheck.homeDir
          .appendingPathComponent(
            "Library/Application Support/com.superlogical.rex/RexServer/Versions/Current/Rex Server.app/Contents/MacOS/rex"
          ).path,
        URL(fileURLWithPath: appPath).appendingPathComponent("Contents/MacOS/rex").path,
        "/opt/homebrew/bin/rex",
        "/usr/local/bin/rex",
      ]
      if let found = candidates.first(where: { fm.isExecutableFile(atPath: $0) }) {
        return .path(FilePath(found))
      }
      return .name("rex")
    }

    private static func appleScriptEscape(_ value: String) -> String {
      value
        .replacingOccurrences(of: "\\", with: "\\\\")
        .replacingOccurrences(of: "\"", with: "\\\"")
    }

    private static func runTerminalProcess(
      executable: Executable,
      arguments: [String],
      terminalName: String
    ) async throws {
      do {
        let result = try await Subprocess.run(
          executable,
          arguments: Arguments(arguments),
          output: .string(limit: 4096),
          error: .string(limit: 4096)
        )
        guard result.terminationStatus.isSuccess else {
          let stderr = result.standardError.trimmingCharacters(in: .whitespacesAndNewlines)
          let detail =
            stderr.isEmpty ? "process exited with \(result.terminationStatus)." : stderr
          throw UIServiceError(.internalServerError, "Failed to launch \(terminalName): \(detail)")
        }
      } catch let error as UIServiceError {
        throw error
      } catch {
        throw UIServiceError(
          .internalServerError,
          "Failed to launch \(terminalName): \(error.localizedDescription)"
        )
      }
    }
  #endif

  static func detectTerminals() -> [TerminalOption] {
    #if os(macOS)
      var options: [TerminalOption] = []
      for app in macTerminalCatalog() {
        guard installedBundlePath(for: app) != nil else { continue }
        let isFirst = options.isEmpty
        options.append(
          TerminalOption(
            id: app.id,
            name: app.name,
            installed: true,
            recommended: isFirst
          ))
      }
      options.append(
        TerminalOption(
          id: "copy",
          name: "Copy command",
          installed: true,
          recommended: false
        ))
      return options
    #else
      return [
        TerminalOption(
          id: "copy",
          name: "Copy command",
          installed: true,
          recommended: true
        )
      ]
    #endif
  }

  private static func resolveSelectedTerminal(
    preferred: String?,
    available: [TerminalOption]
  ) -> String {
    if let preferred, available.contains(where: { $0.id == preferred && $0.installed }) {
      return preferred
    }
    if let recommended = available.first(where: { $0.installed && $0.recommended }) {
      return recommended.id
    }
    return available.first(where: \.installed)?.id ?? "copy"
  }

  private func resolveWorkspaceURL(_ override: String?) -> URL {
    if let override, !override.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      return URL(fileURLWithPath: Self.expandTilde(override.trimmingCharacters(in: .whitespacesAndNewlines)))
        .standardizedFileURL
    }
    return currentWorkspaceURL()
  }

  private func loadPersistedState() -> UIPersistedState {
    guard let data = try? Data(contentsOf: config.uiStateFile),
      let state = try? JSONDecoder().decode(UIPersistedState.self, from: data)
    else {
      return UIPersistedState()
    }
    return state
  }

  private func savePersistedState(_ state: UIPersistedState) {
    let parent = config.uiStateFile.deletingLastPathComponent()
    try? FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    guard var data = try? encoder.encode(state) else {
      return
    }
    data.append(0x0A)
    try? data.write(to: config.uiStateFile, options: .atomic)
  }

  private static func normalizeRecentWorkspaces(leading: [String], existing: [String]) -> [String] {
    let fm = FileManager.default
    var seen: Set<String> = []
    var result: [String] = []

    for raw in leading + existing {
      let standardized = URL(fileURLWithPath: raw).standardizedFileURL.path
      guard !standardized.isEmpty, seen.insert(standardized).inserted else { continue }
      var isDir: ObjCBool = false
      guard fm.fileExists(atPath: standardized, isDirectory: &isDir), isDir.boolValue else {
        continue
      }
      result.append(standardized)
      if result.count >= maxRecentWorkspaces {
        break
      }
    }
    return result
  }

  private static func isValidNewProfileName(_ name: String) -> Bool {
    guard !name.isEmpty, name != ".", name != "..", !name.hasPrefix(".") else {
      return false
    }
    return !name.contains("/") && !name.contains("\\") && !name.contains("\0")
  }

  private static func expandTilde(_ path: String) -> String {
    if path == "~" {
      return MigrationCheck.homeDir.path
    }
    if path.hasPrefix("~/") {
      return MigrationCheck.homeDir.path + String(path.dropFirst(1))
    }
    return path
  }

  private static func path(_ candidate: String, isInsideOrEqualTo root: String) -> Bool {
    if candidate == root {
      return true
    }
    let prefix = root.hasSuffix("/") ? root : root + "/"
    return candidate.hasPrefix(prefix)
  }

  private static func resolveAgentcExecutablePath() -> String {
    guard let arg0 = CommandLine.arguments.first, !arg0.isEmpty else {
      return "agentc"
    }
    if arg0.contains("/") {
      return URL(fileURLWithPath: arg0).standardizedFileURL.path
    }
    return arg0
  }

  private func validateAndNormalize(_ raw: ProjectSettings) throws -> ProjectSettings {
    var settings = raw

    if var agent = settings.agent {
      agent.image = trimmedOrNil(agent.image)
      agent.profile = trimmedOrNil(agent.profile)
      agent.bootstrap = trimmedOrNil(agent.bootstrap)

      if let hostname = trimmedOrNil(agent.hostname) {
        do {
          agent.hostname = try GuestHostname.validate(hostname)
        } catch {
          throw UIServiceError(.badRequest, error.localizedDescription)
        }
      } else {
        agent.hostname = nil
      }

      if let timezone = trimmedOrNil(agent.timezone) {
        do {
          agent.timezone = try OverseasPersona.validateTimezone(timezone)
        } catch {
          throw UIServiceError(.badRequest, error.localizedDescription)
        }
      } else {
        agent.timezone = nil
      }

      if let locale = trimmedOrNil(agent.locale) {
        do {
          agent.locale = try OverseasPersona.validateLocale(locale)
        } catch {
          throw UIServiceError(.badRequest, error.localizedDescription)
        }
      } else {
        agent.locale = nil
      }

      if let cpus = agent.cpus, cpus < 1 {
        throw UIServiceError(.badRequest, "CPUs must be at least 1.")
      }
      if let memoryMiB = agent.memoryMiB, memoryMiB < 128 {
        throw UIServiceError(.badRequest, "Memory limit must be at least 128 MiB.")
      }

      let proxy = trimmedOrNil(agent.socks5Proxy)
      let dns = trimmedOrNil(agent.socks5Dns)
      if dns != nil, proxy == nil {
        throw UIServiceError(
          .badRequest, "agent.socks5Dns requires agent.socks5Proxy to be configured.")
      }
      if let proxy {
        do {
          let parsedDNS = try dns.map { try SOCKS5DNS(url: $0) } ?? .default
          _ = try SOCKS5Proxy(url: proxy, dns: parsedDNS)
        } catch {
          throw UIServiceError(.badRequest, String(describing: error))
        }
      }
      agent.socks5Proxy = proxy
      agent.socks5Dns = dns

      agent.configurations = cleanedList(agent.configurations)
      agent.excludes = cleanedList(agent.excludes)
      agent.additionalMounts = cleanedList(agent.additionalMounts)
      agent.defaultArguments = cleanedList(agent.defaultArguments)
      agent.additionalArguments = cleanedList(agent.additionalArguments)

      if let env = agent.environment {
        let filtered = env.filter { !$0.key.trimmingCharacters(in: .whitespaces).isEmpty }
        agent.environment = filtered.isEmpty ? nil : filtered
      }

      if let hostBins = agent.hostBinaries {
        if hostBins.isEmpty {
          agent.hostBinaries = nil
        } else {
          do {
            try HostBridgeBroker.validate(hostBins)
          } catch {
            throw UIServiceError(.badRequest, error.localizedDescription)
          }
        }
      }

      settings.agent = agent
    }

    if var docker = settings.docker {
      docker.runtime = trimmedOrNil(docker.runtime)
      settings.docker = docker.runtime == nil ? nil : docker
    }

    return settings
  }

  private func trimmedOrNil(_ value: String?) -> String? {
    guard let value else { return nil }
    let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed.isEmpty ? nil : trimmed
  }

  private func cleanedList(_ values: [String]?) -> [String]? {
    guard let values else { return nil }
    let cleaned = values.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter {
      !$0.isEmpty
    }
    return cleaned.isEmpty ? nil : cleaned
  }

  private func mapProfileError(_ error: ProfileManagerError) -> UIServiceError {
    switch error {
    case .profileNotFound(let name):
      return UIServiceError(.notFound, "Profile '\(name)' was not found.")
    case .invalidProfileName(let name):
      return UIServiceError(.badRequest, "Invalid profile name '\(name)'.")
    case .storageNotADirectory(let url):
      return UIServiceError(.internalServerError, "Profiles path is not a directory: \(url.path)")
    }
  }

  static func commandPreview(for settings: ProjectSettings) -> String {
    var parts = ["agentc", "run"]
    if let agent = settings.agent {
      if agent.executionMode == .local {
        parts.append("--local")
        if let fence = agent.localNetworkFence {
          parts.append("--local-network")
          parts.append(fence.rawValue)
        }
        if let privacy = agent.localPrivacy, privacy != .standard {
          parts.append("--local-privacy")
          parts.append(privacy.rawValue)
        }
      }
      if let configs = agent.configurations, !configs.isEmpty, configs != ["claude"] {
        parts.append("-c")
        parts.append(configs.joined(separator: ","))
      }
      if let profile = agent.profile, !profile.isEmpty, profile != "default" {
        parts.append("-p")
        parts.append(shellQuoteIfNeeded(profile))
      }
      if let image = agent.image, !image.isEmpty, image != SharedOptions.defaultImage {
        parts.append("-i")
        parts.append(shellQuoteIfNeeded(image))
      }
      if let cpus = agent.cpus, cpus != 4 {
        parts.append("--cpus")
        parts.append("\(cpus)")
      }
      if let mem = agent.memoryMiB, mem != 4096 {
        parts.append("--memory-mib")
        parts.append("\(mem)")
      }
      if let hostname = agent.hostname, !hostname.isEmpty, hostname != GuestHostname.defaultValue {
        parts.append("--hostname")
        parts.append(shellQuoteIfNeeded(hostname))
      }
      if let proxy = agent.socks5Proxy, !proxy.isEmpty {
        parts.append("--socks5-proxy")
        parts.append(shellQuoteIfNeeded(proxy))
      }
      if !(agent.hostBinaries ?? []).isEmpty || agent.allowHostCommandRequests == true {
        parts.append("--allow-host-binaries")
      }
    }
    if let dockerRuntime = settings.docker?.runtime, !dockerRuntime.isEmpty {
      parts.append("--docker-runtime")
      parts.append(shellQuoteIfNeeded(dockerRuntime))
    }
    return parts.joined(separator: " ")
  }

  private static func shellQuoteIfNeeded(_ value: String) -> String {
    let safe = value.unicodeScalars.allSatisfy { scalar in
      let v = scalar.value
      return (v >= 0x30 && v <= 0x39)
        || (v >= 0x41 && v <= 0x5A)
        || (v >= 0x61 && v <= 0x7A)
        || v == 0x2D || v == 0x2E || v == 0x2F || v == 0x3A || v == 0x5F || v == 0x2C
    }
    if safe { return value }
    let escaped = value.replacingOccurrences(of: "'", with: "'\\''")
    return "'\(escaped)'"
  }

  private static func formatBytes(_ bytes: UInt64) -> String {
    let units = ["B", "KiB", "MiB", "GiB", "TiB"]
    var value = Double(bytes)
    var unit = 0
    while value >= 1024, unit < units.count - 1 {
      value /= 1024
      unit += 1
    }
    if unit == 0 {
      return "\(bytes) B"
    }
    return String(format: "%.1f %@", value, units[unit])
  }
}

struct HostBinaryPreset: Identifiable, Sendable {
  let id: String
  let nameZh: String
  let nameEn: String
  let subtitleZh: String
  let subtitleEn: String
  let icon: String
  let mappings: [HostBinaryMapping]
  let installed: Bool

  var toolNames: [String] {
    mappings.map { URL(fileURLWithPath: $0.containerPath).lastPathComponent }
  }
}

enum HostBinaryPresetCatalog {
  /// Auto-detects installed host developer toolchains (HarmonyOS, Xcode/iOS,
  /// Android, Flutter) and returns ready-to-use `HostBinaryMapping` presets.
  static func discover() -> [HostBinaryPreset] {
    [
      buildHarmonyOSPreset(),
      buildIOSXcodePreset(),
      buildAndroidPreset(),
      buildFlutterPreset(),
    ]
  }

  private static func isExecutable(_ path: String) -> Bool {
    access(path, X_OK) == 0
  }

  private static func firstExecutable(_ candidates: [String]) -> String? {
    candidates.first { isExecutable($0) }
  }

  private static func buildHarmonyOSPreset() -> HostBinaryPreset {
    let deveco = "/Applications/DevEco-Studio.app/Contents"
    let sdk = "\(deveco)/sdk"
    let hdcPath = "\(sdk)/default/openharmony/toolchains/hdc"
    let hvigorPath = "\(deveco)/tools/hvigor/bin/hvigorw"
    let ohpmPath = "\(deveco)/tools/ohpm/bin/ohpm"
    let envPath =
      "\(deveco)/tools/node/bin:\(deveco)/tools/ohpm/bin:\(deveco)/tools/hvigor/bin:/usr/bin:/bin"

    var mappings: [HostBinaryMapping] = []
    if isExecutable(hdcPath) {
      mappings.append(
        HostBinaryMapping(
          containerPath: "/usr/local/bin/hdc",
          hostCommand: hdcPath,
          forwardArguments: true
        )
      )
    }
    if isExecutable(hvigorPath) {
      mappings.append(
        HostBinaryMapping(
          containerPath: "/usr/local/bin/hvigorw",
          hostCommand: "/usr/bin/env",
          arguments: ["DEVECO_SDK_HOME=\(sdk)", "PATH=\(envPath)", hvigorPath],
          forwardArguments: true
        )
      )
    }
    if isExecutable(ohpmPath) {
      mappings.append(
        HostBinaryMapping(
          containerPath: "/usr/local/bin/ohpm",
          hostCommand: "/usr/bin/env",
          arguments: ["DEVECO_SDK_HOME=\(sdk)", "PATH=\(envPath)", ohpmPath],
          forwardArguments: true
        )
      )
    }

    return HostBinaryPreset(
      id: "harmonyos",
      nameZh: "鸿蒙 · DevEco",
      nameEn: "HarmonyOS · DevEco",
      subtitleZh: "真机调试 (hdc) 与编译构建 (hvigorw / ohpm)",
      subtitleEn: "Device debug (hdc) and build (hvigorw / ohpm)",
      icon: "iphone.gen3.radiowaves.left.and.right",
      mappings: mappings,
      installed: !mappings.isEmpty
    )
  }

  private static func buildIOSXcodePreset() -> HostBinaryPreset {
    var mappings: [HostBinaryMapping] = []
    if isExecutable("/usr/bin/xcodebuild") {
      mappings.append(
        HostBinaryMapping(
          containerPath: "/usr/local/bin/xcodebuild",
          hostCommand: "/usr/bin/xcodebuild",
          forwardArguments: true
        )
      )
    }
    if isExecutable("/usr/bin/xcrun") {
      mappings.append(
        HostBinaryMapping(
          containerPath: "/usr/local/bin/xcrun",
          hostCommand: "/usr/bin/xcrun",
          forwardArguments: true
        )
      )
    }
    if let asc = firstExecutable(["/opt/homebrew/bin/asc", "/usr/local/bin/asc"]) {
      mappings.append(
        HostBinaryMapping(
          containerPath: "/usr/local/bin/asc",
          hostCommand: asc,
          forwardArguments: true
        )
      )
    }
    var podCandidates = ["/opt/homebrew/bin/pod", "/usr/local/bin/pod"]
    if let rubyGems = try? FileManager.default.contentsOfDirectory(
      atPath: "/opt/homebrew/lib/ruby/gems")
    {
      for ver in rubyGems.sorted().reversed() {
        podCandidates.append("/opt/homebrew/lib/ruby/gems/\(ver)/bin/pod")
      }
    }
    if let pod = firstExecutable(podCandidates) {
      mappings.append(
        HostBinaryMapping(
          containerPath: "/usr/local/bin/pod",
          hostCommand: pod,
          forwardArguments: true
        )
      )
    }

    return HostBinaryPreset(
      id: "ios",
      nameZh: "iOS / macOS · Xcode",
      nameEn: "iOS / macOS · Xcode",
      subtitleZh: "Xcode 编译、模拟器/真机 (xcrun)、CocoaPods 与 ASC",
      subtitleEn: "xcodebuild, xcrun (simctl/devicectl), CocoaPods & asc",
      icon: "hammer",
      mappings: mappings,
      installed: !mappings.isEmpty
    )
  }

  private static func buildAndroidPreset() -> HostBinaryPreset {
    let home = MigrationCheck.homeDir.path
    var mappings: [HostBinaryMapping] = []
    if let adb = firstExecutable([
      "\(home)/Library/Android/sdk/platform-tools/adb",
      "/opt/homebrew/bin/adb",
      "/usr/local/bin/adb",
    ]) {
      mappings.append(
        HostBinaryMapping(
          containerPath: "/usr/local/bin/adb",
          hostCommand: adb,
          forwardArguments: true
        )
      )
    }
    return HostBinaryPreset(
      id: "android",
      nameZh: "Android · ADB",
      nameEn: "Android · ADB",
      subtitleZh: "真机与模拟器调试 (adb)",
      subtitleEn: "Device and emulator debugging (adb)",
      icon: "candybarphone",
      mappings: mappings,
      installed: !mappings.isEmpty
    )
  }

  private static func buildFlutterPreset() -> HostBinaryPreset {
    let home = MigrationCheck.homeDir.path
    var mappings: [HostBinaryMapping] = []
    if let flutter = firstExecutable([
      "/opt/homebrew/bin/flutter",
      "\(home)/flutter/bin/flutter",
      "\(home)/fvm/default/bin/flutter",
      "/usr/local/bin/flutter",
    ]) {
      mappings.append(
        HostBinaryMapping(
          containerPath: "/usr/local/bin/flutter",
          hostCommand: flutter,
          forwardArguments: true
        )
      )
    }
    return HostBinaryPreset(
      id: "flutter",
      nameZh: "Flutter",
      nameEn: "Flutter",
      subtitleZh: "跨端编译与设备运行 (flutter)",
      subtitleEn: "Cross-platform build and run (flutter)",
      icon: "square.grid.2x2",
      mappings: mappings,
      installed: !mappings.isEmpty
    )
  }
}
