#if os(macOS) && canImport(SwiftUI) && canImport(AppKit)
  import AgentIsolation
  import AppKit
  import Darwin
  import Foundation
  import Observation
  import SwiftUI
  import Synchronization

  enum NativeRoute: String, CaseIterable, Identifiable, Hashable {
    case workspaces
    case sandboxes
    case macOSVMs
    case agents
    case hostMCP
    case translator
    case routing
    case monitor
    case proxy
    var id: String { rawValue }
  }

  enum NativeHostMCPTab: String, CaseIterable, Identifiable, Hashable {
    case overview
    case traces
    var id: String { rawValue }
  }

  enum NativeWorkspacesTab: String, CaseIterable, Identifiable, Hashable {
    case projects
    case sandboxes
    var id: String { rawValue }
  }

  enum NativeExtensionsTab: String, CaseIterable, Identifiable, Hashable {
    case overview
    case translator
    case privacy
    case statusLine
    case notifications
    var id: String { rawValue }
  }

  enum NativeMonitorTab: String, CaseIterable, Identifiable, Hashable {
    case usage
    case live
    case feed
    case diagnostics
    var id: String { rawValue }
  }

  /// Streamlined 3-choice execution preset used across Home, Inspector, and Project Settings
  /// (replacing separate ExecutionMode × NetworkFence × PrivacyHardening matrices).
  enum NativeExecutionPreset: String, CaseIterable, Identifiable, Hashable, Sendable {
    case localSafe
    case localParanoid
    case linuxVM
    var id: String { rawValue }

    static func from(agent: ProjectSettings.AgentSettings?) -> NativeExecutionPreset {
      guard agent?.executionMode == .local else { return .linuxVM }
      if agent?.localPrivacy == .paranoid { return .localParanoid }
      return .localSafe
    }

    func apply(to agent: inout ProjectSettings.AgentSettings) {
      switch self {
      case .localSafe:
        agent.executionMode = .local
        if agent.localNetworkFence == .off {
          agent.localNetworkFence = nil
        }
        agent.localPrivacy = .hardened
      case .localParanoid:
        agent.executionMode = .local
        agent.localNetworkFence = nil
        agent.localPrivacy = .paranoid
      case .linuxVM:
        agent.executionMode = nil
        agent.localNetworkFence = nil
        agent.localPrivacy = nil
      }
    }

    func shortTitle(L: (String, String) -> String) -> String {
      switch self {
      case .localSafe: return L("本地安全", "Local Safe")
      case .localParanoid: return L("本地极严", "Local Max")
      case .linuxVM: return L("隔离 VM", "Linux VM")
      }
    }

    func subtitle(L: (String, String) -> String) -> String {
      switch self {
      case .localSafe:
        return L(
          "原生磁盘与 Xcode 速度 · 锁代理防 DNS / 硬件 UUID / DeviceCheck 泄露",
          "Native speed · proxy-only fence blocking DNS, hardware UUID, and DeviceCheck"
        )
      case .localParanoid:
        return L(
          "仅允许写工作区与当前 Profile，封死剪贴板与跨进程读取",
          "Workspace-only writes with clipboard and cross-process isolation"
        )
      case .linuxVM:
        return L(
          "独立 Linux 虚机 + L2 透明代理，文件系统与硬件全隔离",
          "Isolated Linux container with transparent L2 SOCKS5 networking"
        )
      }
    }

    func switchedToast(L: (String, String) -> String) -> String {
      switch self {
      case .localSafe: return L("已切换为本地安全模式", "Switched to Local Safe mode")
      case .localParanoid: return L("已切换为本地极严模式", "Switched to Local Max mode")
      case .linuxVM: return L("已切换为隔离 VM 模式", "Switched to Linux VM mode")
      }
    }
  }

  enum NativeRoutingTab: String, CaseIterable, Identifiable, Hashable {
    case live
    case topology
    case pathNAT
    var id: String { rawValue }
  }

  enum NativeAgentsTab: String, CaseIterable, Identifiable, Hashable {
    case agents
    case profiles
    var id: String { rawValue }
  }

  enum NativeProjectSettingsTab: String, CaseIterable, Identifiable, Hashable {
    case runtime
    case files
    case tools
    case identity
    case json
    var id: String { rawValue }
  }

  enum NativePreferencesTab: String, CaseIterable, Identifiable, Hashable {
    case general
    case appearance
    case images
    case about
    var id: String { rawValue }
  }

  struct KnownAgentDescriptor: Identifiable, Sendable, Hashable {
    let id: String
    let name: String
    let symbol: String
    let tint: Color

    static let all: [KnownAgentDescriptor] = [
      .init(id: "claude", name: "Claude Code", symbol: "sparkle", tint: NativePalette.agentClaude),
      .init(id: "codex", name: "Codex", symbol: "terminal", tint: NativePalette.agentCodex),
      .init(
        id: "copilot",
        name: "GitHub Copilot",
        symbol: "chevron.left.forwardslash.chevron.right",
        tint: NativePalette.agentCopilot
      ),
      .init(
        id: "agy",
        name: "Antigravity",
        symbol: "paperplane.fill",
        tint: NativePalette.agentAntigravity
      ),
    ]

    static func descriptor(for id: String) -> KnownAgentDescriptor {
      all.first { $0.id == id }
        ?? KnownAgentDescriptor(id: id, name: id, symbol: "cpu", tint: NativePalette.accent)
    }
  }

  struct NativeToast: Equatable {
    let message: String
    let isError: Bool
  }

  @MainActor
  @Observable
  final class NativeAppModel {
    private static let langKey = "agentc.ui.lang"

    let service: UIService

    var isChinese: Bool {
      didSet {
        UserDefaults.standard.set(isChinese ? "zh" : "en", forKey: Self.langKey)
        scheduleDerivedStateRefresh()
      }
    }

    var showsDockIcon: Bool = UIWindow.showsDockIcon
    var appearanceMode: NativeAppearanceMode = NativeThemeStore.shared.current.appearance
    var darkThemeID: String = NativeThemeStore.shared.current.dark.id
    var lightThemeID: String = NativeThemeStore.shared.current.light.id
    var themeRevision: Int = 0
    var isInstallingLocalClaude: Bool = false
    var localClaudeInstallRevision: Int = 0

    var isMainWindowVisible: Bool = true {
      didSet {
        if oldValue != isMainWindowVisible {
          syncPollingLifecycle()
        }
      }
    }

    var isPopoverVisible: Bool = false {
      didSet {
        if oldValue != isPopoverVisible {
          syncPollingLifecycle()
        }
      }
    }

    var route: NativeRoute = .workspaces {
      didSet {
        if route == .sandboxes {
          workspacesTab = .sandboxes
          route = .workspaces
          return
        }
        if oldValue != route {
          if route == .workspaces {
            refreshVMs()
          }
          if route == .macOSVMs {
            refreshMacOSVMs()
          }
          if route == .agents {
            refreshResourcesIfStale()
          }
          if route == .hostMCP {
            if project == nil, !activeWorkspacePath.isEmpty {
              reloadActiveProject()
            }
            if hostMCPTab == .traces {
              refreshHostMCPTraces()
            }
          }
          if route == .routing {
            refreshRoutingIfNeeded()
          } else if route == .monitor && monitorTab == .live {
            syncLiveFlowSnapshot()
            refreshVMs()
          } else {
            stopLiveReplay()
          }
          if route == .proxy {
            proxyStatus = service.getProxyStatus()
          }
          if route == .translator {
            reloadTranslatorConfig()
          }
          syncPollingLifecycle()
        }
      }
    }

    var monitorTab: NativeMonitorTab = .usage {
      didSet {
        if oldValue != monitorTab {
          if monitorTab == .live {
            syncLiveFlowSnapshot()
            refreshVMs()
          } else if route == .monitor {
            stopLiveReplay()
          }
          syncPollingLifecycle()
        }
      }
    }

    var routingTab: NativeRoutingTab = .live {
      didSet {
        if routingTab == .live {
          syncLiveFlowSnapshot()
        } else {
          stopLiveReplay()
          rebuildRoutingSnapshot()
        }
      }
    }

    var agentsTab: NativeAgentsTab = .agents
    var workspacesTab: NativeWorkspacesTab = .projects
    var confirmStopAllSandboxes: Bool = false
    var extensionsTab: NativeExtensionsTab = .overview
    var extensionsWindow: String = "24h"
    var extensionsStats: ClaudeExtensionStatsSnapshot = .empty

    var hostMCPTab: NativeHostMCPTab = .overview {
      didSet {
        if oldValue != hostMCPTab {
          if hostMCPTab == .traces {
            refreshHostMCPTraces()
          }
          syncPollingLifecycle()
        }
      }
    }

    /// Project shown on the Host MCP activity tab. Empty means every project.
    var hostMCPTraceWorkspace: String = "" {
      didSet {
        if oldValue != hostMCPTraceWorkspace { refreshHostMCPTraces() }
      }
    }

    var selectedRoutingProfile: String = ""
    var routingWorkspacePath: String = "" {
      didSet {
        if route == .routing {
          if routingTab == .live {
            syncLiveFlowSnapshot()
          } else {
            rebuildRoutingSnapshot()
          }
        }
      }
    }

    var selectedInspectedProfile: String = "default"
    var showOverviewDialog: Bool = false
    var isShowingWorkspaceDetailDialog: Bool = false
    var inspectedWorkspacePath: String? = nil
    var didDismissWorkspaceInspectorSelection: Bool = false
    var projectSettingsTab: NativeProjectSettingsTab = .runtime
    var isShowingProjectSettings = false
    var preferencesTab: NativePreferencesTab = .general
    var showPreferencesSheet = false
    var showReadinessGuide = false
    var isOnboardingCompleted = false
    var isShowingAccountWizard = false
    var accountWizardPreselectedWorkspace: String? = nil
    var accountWizardSuggestedAgentId: String = "claude"

    var liveFlowSocketReady = false
    var liveFlowPaused = false
    var liveFlowPrivacyMask = false
    var liveFlowChannelFilter: LiveFlowChannelFilter = .all
    var pinnedLiveFlowID: String? = nil
    var isMenuBarLiveRoutingVisible = false
    var liveFlowSnapshot = LiveFlowStageSnapshot(
      sources: [],
      targets: [],
      records: [],
      focusedRecord: nil,
      animatingRecords: [],
      totalRequests: 0,
      activeCount: 0,
      natAndCacheCount: 0,
      issueCount: 0,
      caption: "",
      generatedAt: Date()
    )
    var isLiveReplaying = false
    var liveReplayPlan: LiveFlowReplayPlan? = nil
    var liveReplayVirtualTime: TimeInterval = 0
    var liveReplaySpeed: Double = 1.0

    var overview: OverviewResponse?
    var workspaces: WorkspacesResponse?
    var project: ProjectSettingsResponse?
    var projectCache: [String: ProjectSettingsResponse] = [:]
    var terminals: TerminalsResponse?
    var configs: ConfigRepoResponse?
    var profiles: ProfilesResponse?
    var images: ImagesResponse?
    var setupStatus: SetupStatusResponse?
    var proxyStatus: VMProxyStatusResponse?
    var proxyTestResult: ProxyConnectivityResult?
    var translatorConfig: TranslatorConfig = TranslatorStore.load()
    var translatorTestResult: TranslatorConnectivityResult?
    var isTestingTranslator = false
    var translatorPluginAvailable: Bool = TranslatorPluginManager.resolvePluginDirectory() != nil
    var extensionsConfig: ClaudeExtensionsConfig = ClaudeExtensionsStore.load()
    var statusLineScriptAvailable: Bool = ClaudeStatusLineManager.resolveScriptDirectory() != nil
    var personaDetection: PersonaDetectionResult?
    var activeProfileIdentity: ProfileIdentity?
    var monitorData: MonitorResponse?
    var vmSnapshot: VMRuntimeSnapshot?
    var stoppingSessionIDs: Set<String> = []
    var restartingSessionIDs: Set<String> = []
    var macOSVMGolden: MacOSVMGoldenInfo?
    var macOSVMProfiles: [MacOSVMProfileConfig] = []
    var macOSVMActivePIDs: [String: Int32] = [:]
    var macOSVMECIDPrefixes: [String: String] = [:]
    var isSettingUpMacOSVM = false
    var macOSVMSetupStatus: String?
    var macOSVMSetupProgress: Double = 0
    var busyMacOSVMProfiles: Set<String> = []
    var isolationReport: IsolationVerificationReport?
    var isVerifyingIsolation = false
    var cliStatus: CLIInstallStatus?
    var launchAtLogin: LaunchAtLoginStatus?
    var detectedProxySources: [DetectedProxySource] = []

    var cachedPreflightWarnings: [String] = []
    var cachedRoutingSnapshot: RoutingSnapshot?

    var workspaceSearchQuery: String = ""
    var isRefreshing = false
    var isPreparingSetup = false
    var isImportingProxy = false
    var isTestingProxy = false
    var isDetectingPersona = false
    var isUpdatingConfigs = false
    var updatingAgentProfiles: Set<String> = []
    var updatingAgentKeys: Set<String> = []
    var probingAgentProfiles: Set<String> = []
    var latestAgentVersions: [String: String] = [:]
    var isFetchingLatestAgentVersions = false
    var agentUpdateErrors: [String: String] = [:]
    var agentQuotasByProfile: [String: [String: AgentQuotaSnapshot]] = [:]
    var loadingQuotaProfiles: Set<String> = []
    var monitorWindow: String = "24h"
    var monitorWorkspaceFilter: String = ""
    var monitorEventKindFilter: String = "all"
    var monitorEventSearch: String = ""
    var monitorActions: [MonitorActionItem] = []
    var monitorOTelFilter: String = "all"
    var monitorOTelSearch: String = ""
    var hostMCPTraces: [HostMCPTraceRecord] = []
    var hostMCPPackFilter: String = ""
    var hostMCPStatusFilter: HostMCPCallStatus? = nil
    var hostMCPSearchText: String = ""
    var selectedHostMCPTraceId: String? = nil
    var toast: NativeToast?
    var pendingHostBridgeRequest: HostBridgeApprovalRequest?
    var bridgeApprovalHistory: [HostBridgeApprovalHistoryEntry] = []

    var availableUpdate: UpdateManifest?
    var dismissedUpdateVersion: String?
    var isCheckingUpdate = false
    var isInstallingUpdate = false
    var updateProgress: Double = 0
    var updateStage: String = ""
    var updateError: String?

    var shouldShowUpdateBanner: Bool {
      isInstallingUpdate || (availableUpdate != nil && dismissedUpdateVersion != availableUpdate?.version)
    }

    var shouldDisplayCompactReadinessBanner: Bool {
      guard !showReadinessGuide else { return false }
      if let setup = setupStatus, (!setup.ready || setup.running || setup.error != nil) {
        return true
      }
      return false
    }

    var shouldDisplayReadinessCard: Bool {
      shouldDisplayCompactReadinessBanner
    }

    var runningVMCount: Int {
      max(
        vmSnapshot?.running.count ?? 0,
        max(
          workspaces?.runningWorkspaces.count ?? 0,
          monitorData?.totals.runningSessions ?? 0
        )
      )
    }

    private var monitorTask: Task<Void, Never>?
    private var monitorRefreshTask: Task<Void, Never>?
    private var monitorActionsAutoRefreshTask: Task<Void, Never>?
    private var hostMCPTracesRefreshTask: Task<Void, Never>?
    private var hostMCPTracesAutoRefreshTask: Task<Void, Never>?
    private var vmPollTask: Task<Void, Never>?
    private var vmRefreshTask: Task<Void, Never>?
    private var resourcesRefreshTask: Task<Void, Never>?
    private var lastResourcesRefreshAt: Date?
    private var setupPollTask: Task<Void, Never>?
    private var bridgeHeartbeatTask: Task<Void, Never>?
    private var bridgeDirWatcher: DispatchSourceFileSystemObject?
    private var bridgeDirFD: Int32 = -1
    private var derivedStateTask: Task<Void, Never>?
    private var updatePollTask: Task<Void, Never>?
    private var toastTask: Task<Void, Never>?
    private var didAutoStartSetup = false
    private let liveFlowBuffer = Mutex<LiveFlowStore>(LiveFlowStore())
    private let liveFlowSyncScheduled = Mutex<Bool>(false)
    private var liveFlowServer: LiveFlowServer?
    private var liveFlowReturnCleanupTask: Task<Void, Never>?
    private var liveReplayTask: Task<Void, Never>?

    init(service: UIService) {
      self.service = service
      if let saved = UserDefaults.standard.string(forKey: Self.langKey) {
        self.isChinese = saved == "zh"
      } else {
        self.isChinese = Locale.preferredLanguages.first?.lowercased().hasPrefix("zh") == true
      }
      self.isOnboardingCompleted = service.isOnboardingCompleted()
      let themeState = NativeThemeStore.shared.current
      self.appearanceMode = themeState.appearance
      self.darkThemeID = themeState.dark.id
      self.lightThemeID = themeState.light.id
    }

    func setAppearanceMode(_ mode: NativeAppearanceMode) {
      appearanceMode = mode
      NativeThemeStore.shared.update(appearance: mode)
      applyLiveThemeRefresh()
    }

    func setDarkTheme(id: String) {
      darkThemeID = id
      NativeThemeStore.shared.update(darkThemeID: id)
      applyLiveThemeRefresh()
    }

    func setLightTheme(id: String) {
      lightThemeID = id
      NativeThemeStore.shared.update(lightThemeID: id)
      applyLiveThemeRefresh()
    }

    func syncThemeFromRex() {
      guard let rex = NativeThemeStore.detectRexThemeSelection() else {
        showToast(
          L("未检测到 Rex 的内置主题配置", "No matching Rex theme preference found"),
          isError: true
        )
        return
      }
      if let mode = rex.appearance { appearanceMode = mode }
      if let dark = rex.darkThemeID { darkThemeID = dark }
      if let light = rex.lightThemeID { lightThemeID = light }
      NativeThemeStore.shared.update(
        appearance: rex.appearance,
        darkThemeID: rex.darkThemeID,
        lightThemeID: rex.lightThemeID
      )
      applyLiveThemeRefresh()
      let darkName = NativeThemeSpec.dark(id: darkThemeID).name
      let lightName = NativeThemeSpec.light(id: lightThemeID).name
      showToast(L("已同步 Rex 主题：\(darkName) / \(lightName)", "Synced Rex theme: \(darkName) / \(lightName)"))
    }

    private func applyLiveThemeRefresh() {
      themeRevision &+= 1
      if NSApp != nil {
        NSApp.appearance = appearanceMode.nsAppearance
        for window in NSApp.windows {
          window.appearance = appearanceMode.nsAppearance
          window.viewsNeedDisplay = true
          window.contentView?.needsDisplay = true
        }
      }
    }

    func L(_ zh: String, _ en: String) -> String {
      isChinese ? zh : en
    }

    func inspectWorkspace(
      _ workspacePath: String?,
      presentInspector: Bool = true
    ) {
      didDismissWorkspaceInspectorSelection = (workspacePath == nil)
      inspectedWorkspacePath = workspacePath
      if presentInspector {
        if let workspacePath, !workspacePath.isEmpty {
          isShowingWorkspaceDetailDialog = true
        } else {
          isShowingWorkspaceDetailDialog = false
          showOverviewDialog = true
        }
      }
      if let workspacePath, !workspacePath.isEmpty {
        if workspacePath != activeWorkspacePath {
          selectWorkspace(path: workspacePath)
        } else if project == nil {
          reloadActiveProject()
        }
      }
    }

    func ensureDefaultInspectedWorkspace() {
      // Detail and overview now present as modal dialogs on demand rather than a pinned drawer.
    }

    func openProjectSettings(
      _ tab: NativeProjectSettingsTab = .runtime,
      workspacePath: String? = nil
    ) {
      if let workspacePath, !workspacePath.isEmpty, workspacePath != activeWorkspacePath {
        selectWorkspace(path: workspacePath)
      } else if project == nil, !activeWorkspacePath.isEmpty {
        reloadActiveProject()
      }
      projectSettingsTab = tab
      isShowingProjectSettings = true
    }

    func openPreferences(_ tab: NativePreferencesTab = .general) {
      preferencesTab = tab
      if tab == .images {
        refreshResourcesIfStale()
      }
      showPreferencesSheet = true
    }

    func openSandboxes() {
      workspacesTab = .sandboxes
      route = .workspaces
      refreshVMs()
      syncPollingLifecycle()
    }

    func openMonitor(_ tab: NativeMonitorTab = .usage) {
      monitorTab = tab
      route = .monitor
      syncPollingLifecycle()
    }

    func openRouting(_ tab: NativeRoutingTab = .live) {
      routingTab = tab
      route = .routing
      if tab == .live {
        syncLiveFlowSnapshot()
      } else {
        rebuildRoutingSnapshot()
      }
    }

    func openAgents(_ tab: NativeAgentsTab = .agents, profile: String? = nil) {
      if let profile, !profile.isEmpty {
        selectedInspectedProfile = profile
      }
      agentsTab = tab
      route = .agents
    }

    func openHostMCP(_ tab: NativeHostMCPTab = .overview, workspacePath: String? = nil) {
      if let workspacePath, !workspacePath.isEmpty, workspacePath != activeWorkspacePath {
        selectWorkspace(path: workspacePath)
      } else if project == nil, !activeWorkspacePath.isEmpty {
        reloadActiveProject()
      }
      hostMCPTab = tab
      route = .hostMCP
      if tab == .traces {
        refreshHostMCPTraces()
      }
      syncPollingLifecycle()
    }

    func openProxy() {
      route = .proxy
    }

    func openTranslator() {
      openExtensions(nil)
    }

    func openExtensions(_ tab: NativeExtensionsTab? = nil) {
      if let tab {
        extensionsTab = tab
      }
      reloadTranslatorConfig()
      route = .translator
    }

    func reloadTranslatorConfig() {
      translatorConfig = TranslatorStore.load()
      translatorPluginAvailable = TranslatorPluginManager.resolvePluginDirectory() != nil
      extensionsConfig = ClaudeExtensionsStore.load()
      statusLineScriptAvailable = ClaudeStatusLineManager.resolveScriptDirectory() != nil
      refreshExtensionsStats()
    }

    func refreshExtensionsStats() {
      let window = extensionsWindow
      Task.detached(priority: .utility) {
        let snap = ClaudeExtensionActivityStore.shared.snapshot(window: window)
        await MainActor.run {
          if self.extensionsWindow == window {
            self.extensionsStats = snap
          }
        }
      }
    }

    func clearExtensionsActivity() {
      ClaudeExtensionActivityStore.shared.clear()
      extensionsStats = ClaudeExtensionActivityStore.shared.snapshot(window: extensionsWindow)
      showToast(L("已清空", "Cleared"))
    }

    func saveExtensionsConfig(_ config: ClaudeExtensionsConfig, showToast: Bool = true) {
      let normalized = config.normalized()
      do {
        try ClaudeExtensionsStore.save(normalized)
        extensionsConfig = ClaudeExtensionsStore.load()
        if showToast {
          self.showToast(L("已保存", "Saved"))
        }
      } catch {
        self.showToast(
          L("保存失败：\(error.localizedDescription)", "Couldn't save: \(error.localizedDescription)"),
          isError: true
        )
      }
    }

    func sendTestExtensionNotification() {
      let playSound = extensionsConfig.notifications.playSound
      let title = L("通知已开启", "Notifications are on")
      let subtitle = L("Claude 扩展", "Claude Extensions")
      let body = L("任务完成或需要确认时会提醒你", "You'll hear when a task finishes or needs you")
      Task.detached(priority: .userInitiated) {
        ClaudeHostNotifier.send(
          title: title,
          subtitle: subtitle,
          body: body,
          playSound: playSound
        )
        ClaudeExtensionActivityStore.shared.record(
          ClaudeExtensionActivityRecord(
            kind: .notification,
            ok: true,
            workspaceName: "Test",
            summary: "\(title) · \(body)"
          )
        )
        await MainActor.run {
          self.refreshExtensionsStats()
        }
      }
      showToast(L("已发送", "Sent"))
    }

    func saveTranslatorConfig(_ config: TranslatorConfig, showToast: Bool = true) {
      let normalized = config.normalized()
      do {
        try TranslatorStore.save(normalized)
        translatorConfig = TranslatorStore.load()
        if showToast {
          self.showToast(L("已保存", "Saved"))
        }
      } catch {
        self.showToast(
          L("保存失败：\(error.localizedDescription)", "Couldn't save: \(error.localizedDescription)"),
          isError: true
        )
      }
    }

    func testTranslatorConnection(_ config: TranslatorConfig) async {
      isTestingTranslator = true
      defer { isTestingTranslator = false }
      let result = await TranslatorGateway.testConnection(config: config)
      translatorTestResult = result
      if result.ok {
        showToast(L("连接正常 · \(result.latencyMs) ms", "Connected · \(result.latencyMs) ms"))
      } else {
        showToast(
          result.error ?? L("连接失败", "Can't connect"),
          isError: true
        )
      }
    }

    func setShowsDockIcon(_ enabled: Bool) {
      UIWindow.applyDockIconVisibility(enabled)
      showsDockIcon = UIWindow.showsDockIcon
    }

    func setMainWindowVisible(_ visible: Bool) {
      isMainWindowVisible = visible
      if visible {
        HostBridgeApprovalStore.touchUIHeartbeat()
      }
    }

    func setPopoverVisible(_ visible: Bool) {
      isPopoverVisible = visible
      if visible {
        workspaces = service.listWorkspaces()
        proxyStatus = service.getProxyStatus()
        refreshVMs()
        refreshMonitor()
      }
    }

    func showToast(_ message: String, isError: Bool = false) {
      toastTask?.cancel()
      let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
      NativeMotion.run(NativeMotion.toast, reduceMotion: reduceMotion) {
        toast = NativeToast(message: message, isError: isError)
      }
      toastTask = Task { [weak self] in
        try? await Task.sleep(for: .seconds(isError ? 4.2 : 2.4))
        guard !Task.isCancelled else { return }
        await MainActor.run {
          let reduce = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
          NativeMotion.run(NativeMotion.toast, reduceMotion: reduce) {
            self?.toast = nil
          }
        }
      }
    }

    func initialLoad() async {
      AppUpdater.cleanupPreviousAppBackup()
      startLiveFlowServer()
      startHostBridgeApprovalWatcher()
      startPeriodicUpdateCheck()
      refreshBridgeApprovalHistory()
      cliStatus = service.ensureCLILinked()
      launchAtLogin = service.getLaunchAtLoginStatus()
      await refreshAll()

      let svc = service
      Task.detached(priority: .utility) { [weak self] in
        let detected = svc.detectLocalProxyConfigs()
        await MainActor.run {
          self?.detectedProxySources = detected
        }
      }

      let shouldDeferSetupForFirstRunProxy = !service.isOnboardingCompleted() && (proxyStatus?.enabled != true)
      if !shouldDeferSetupForFirstRunProxy,
        let setup = setupStatus, !setup.ready, !setup.running, setup.error == nil, !didAutoStartSetup
      {
        didAutoStartSetup = true
        await prepareSetup()
      } else if !shouldDeferSetupForFirstRunProxy,
        !AppUpdater.isOfflineMode,
        LocalSessionRunner.resolveHostBinary(named: "claude") == nil
      {
        Task { [weak self] in
          await self?.installLocalNativeClaude(silentIfRunning: true)
        }
      }

      isOnboardingCompleted = service.isOnboardingCompleted()
      if !isOnboardingCompleted {
        let hasWorkspaces = !(workspaces?.workspaces.isEmpty ?? true)
        let setupReady = setupStatus?.ready == true
        if setupReady && hasWorkspaces {
          service.completeOnboarding()
          isOnboardingCompleted = true
        } else {
          showReadinessGuide = true
        }
      }
    }

    private var isViewingHostMCPTraces: Bool {
      route == .hostMCP && hostMCPTab == .traces
    }

    private func syncPollingLifecycle() {
      let anyVisible = isMainWindowVisible || isPopoverVisible
      let needsVMPoll = anyVisible && (isPopoverVisible || route == .workspaces || route == .sandboxes)
      let needsMonitorPoll = anyVisible && route == .monitor
      let needsEventsPoll = anyVisible && route == .monitor && monitorTab == .feed
      let needsHostMCPPoll = anyVisible && isViewingHostMCPTraces

      if needsVMPoll {
        startVMPolling()
      } else {
        stopVMPolling()
      }

      if needsMonitorPoll {
        startMonitorPolling()
      } else {
        stopMonitorPolling()
      }

      setMonitorEventsAutoRefresh(needsEventsPoll)
      setHostMCPTracesAutoRefresh(needsHostMCPPoll)

      if !anyVisible {
        stopLiveReplay()
      }
    }

    func startPeriodicUpdateCheck() {
      guard updatePollTask == nil, !AppUpdater.isOfflineMode else { return }
      updatePollTask = Task { [weak self] in
        try? await Task.sleep(for: .seconds(4))
        while !Task.isCancelled {
          await self?.checkForUpdates(manual: false)
          try? await Task.sleep(for: .seconds(2 * 3600))
        }
      }
    }

    func checkForUpdates(manual: Bool = false) async {
      guard !isCheckingUpdate, !isInstallingUpdate else { return }
      if !manual && AppUpdater.isOfflineMode { return }
      isCheckingUpdate = true
      updateError = nil
      defer { isCheckingUpdate = false }

      do {
        let httpProxyPort = await service.acquireGlobalBackgroundHTTPProxyPort()
        if let manifest = try await AppUpdater.checkForUpdate(httpProxyPort: httpProxyPort) {
          availableUpdate = manifest
          if manual {
            dismissedUpdateVersion = nil
          }
        } else {
          availableUpdate = nil
          if manual {
            showToast(L("已是最新版本", "You're up to date"))
          }
        }
      } catch {
        if manual {
          updateError = error.localizedDescription
          showToast(
            L("检查更新失败：\(error.localizedDescription)", "Update check failed: \(error.localizedDescription)"),
            isError: true
          )
        }
      }
    }

    func dismissAvailableUpdate() {
      dismissedUpdateVersion = availableUpdate?.version
    }

    func updateStageLabel() -> String {
      let pct = Int((updateProgress * 100).rounded())
      switch updateStage {
      case "downloading":
        return L("下载中 \(pct)%", "Downloading \(pct)%")
      case "verifying":
        return L("校验中…", "Verifying…")
      case "extracting":
        return L("解压中…", "Unpacking…")
      case "installing":
        return L("安装中…", "Installing…")
      case "done":
        return L("重启中…", "Restarting…")
      default:
        return L("准备中…", "Preparing…")
      }
    }

    func installAvailableUpdate() async {
      guard let manifest = availableUpdate, !isInstallingUpdate else { return }
      isInstallingUpdate = true
      updateProgress = 0
      updateStage = "downloading"
      updateError = nil

      do {
        let installedURL = try await AppUpdater.downloadAndInstall(manifest) { [weak self] progress, stage in
          Task { @MainActor [weak self] in
            self?.updateProgress = progress
            self?.updateStage = stage
          }
        }
        AppUpdater.relaunchGUIApp(at: installedURL)
      } catch {
        isInstallingUpdate = false
        updateProgress = 0
        updateStage = ""
        updateError = error.localizedDescription
        showToast(
          L("更新失败：\(error.localizedDescription)", "Update failed: \(error.localizedDescription)"),
          isError: true
        )
      }
    }

    func refreshBridgeApprovalHistory() {
      bridgeApprovalHistory = HostBridgeApprovalStore.loadHistory(workspacePath: nil)
    }

    func clearBridgeApprovalHistory(workspacePath: String?) {
      HostBridgeApprovalStore.clearHistory(workspacePath: workspacePath)
      refreshBridgeApprovalHistory()
      showToast(L("已清空", "Cleared"))
    }

    func promoteHistoryEntryToAlways(_ entry: HostBridgeApprovalHistoryEntry) {
      do {
        try HostBridgeApprovalStore.persistAlwaysMapping(
          workspacePath: entry.workspacePath,
          command: entry.command,
          hostPath: entry.hostPath
        )
        projectCache.removeValue(forKey: entry.workspacePath)
        reloadActiveProject()
        refreshBridgeApprovalHistory()
        showToast(L("已始终允许 \(entry.command)", "\(entry.command) is always allowed"))
      } catch {
        showToast(L("保存失败：\(error.localizedDescription)", "Couldn't save: \(error.localizedDescription)"), isError: true)
      }
    }

    private func scanPendingHostBridgeRequests() {
      let pending = HostBridgeApprovalStore.listPendingRequests()
      if let current = pendingHostBridgeRequest {
        if !pending.contains(where: { $0.id == current.id }) {
          pendingHostBridgeRequest = pending.first
        }
      } else if let next = pending.first {
        pendingHostBridgeRequest = next
        NSApp.requestUserAttention(.criticalRequest)
        NSApp.activate(ignoringOtherApps: true)
      }
    }

    func startHostBridgeApprovalWatcher() {
      guard bridgeHeartbeatTask == nil else { return }
      let dirURL = HostBridgeApprovalStore.directoryURL
      try? FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
      HostBridgeApprovalStore.touchUIHeartbeat()
      scanPendingHostBridgeRequests()

      let fd = Darwin.open(dirURL.path, O_EVTONLY)
      if fd >= 0 {
        bridgeDirFD = fd
        let source = DispatchSource.makeFileSystemObjectSource(
          fileDescriptor: fd,
          eventMask: [.write, .rename, .delete, .extend],
          queue: .main
        )
        source.setEventHandler { [weak self] in
          MainActor.assumeIsolated {
            self?.scanPendingHostBridgeRequests()
          }
        }
        source.setCancelHandler {
          Darwin.close(fd)
        }
        source.resume()
        bridgeDirWatcher = source
      }

      bridgeHeartbeatTask = Task { [weak self] in
        while !Task.isCancelled {
          try? await Task.sleep(for: .seconds(3))
          guard let self, !Task.isCancelled else { return }
          if self.runningVMCount > 0 || self.isMainWindowVisible || self.isPopoverVisible {
            HostBridgeApprovalStore.touchUIHeartbeat()
          }
          if self.bridgeDirWatcher == nil {
            self.scanPendingHostBridgeRequests()
          }
        }
      }
    }

    func decideHostBridgeRequest(
      _ decision: HostBridgeApprovalDecision,
      rememberAsDefault: Bool = false
    ) {
      guard let req = pendingHostBridgeRequest else { return }
      if rememberAsDefault {
        try? HostBridgeApprovalStore.saveApprovalPolicy(
          workspacePath: req.workspacePath,
          policy: decision.rawValue
        )
      }
      do {
        try HostBridgeApprovalStore.submitResponse(request: req, decision: decision)
      } catch {
        showToast(
          L("无法提交：\(error.localizedDescription)", "Couldn't send your answer: \(error.localizedDescription)"),
          isError: true
        )
      }
      pendingHostBridgeRequest = nil
      scanPendingHostBridgeRequests()
      refreshBridgeApprovalHistory()
      if decision == .always || rememberAsDefault {
        Task { [weak self] in
          try? await Task.sleep(for: .milliseconds(350))
          await MainActor.run {
            self?.projectCache.removeValue(forKey: req.workspacePath)
            self?.reloadActiveProject()
            if rememberAsDefault {
              self?.showToast(
                self?.L("已记住选择，后续本机命令申请将不再询问", "Choice saved. Future requests will not prompt.") ?? ""
              )
            } else if decision == .always {
              self?.showToast(
                self?.L("已永久允许本机命令 \(req.command)", "Permanently allowed host tool \(req.command)") ?? ""
              )
            }
          }
        }
      }
    }

    func refreshAll() async {
      isRefreshing = true
      defer { isRefreshing = false }

      let svc = service
      async let ov = svc.overview()
      async let cfg = svc.getConfigs()
      async let setup = svc.getSetupStatus()
      async let imgs = svc.listImages()
      async let profs = Task.detached(priority: .utility) {
        try? svc.listProfiles()
      }.value

      self.workspaces = svc.listWorkspaces()
      self.terminals = svc.listTerminals()
      self.proxyStatus = svc.getProxyStatus()
      self.translatorConfig = TranslatorStore.load()
      self.translatorPluginAvailable = TranslatorPluginManager.resolvePluginDirectory() != nil
      self.extensionsConfig = ClaudeExtensionsStore.load()
      self.statusLineScriptAvailable = ClaudeStatusLineManager.resolveScriptDirectory() != nil
      self.refreshExtensionsStats()
      self.cliStatus = svc.getCLIInstallStatus()
      self.launchAtLogin = svc.getLaunchAtLoginStatus()
      self.projectCache.removeAll()

      self.overview = await ov
      self.configs = await cfg
      self.setupStatus = await setup
      self.images = await imgs
      self.profiles = await profs
      self.lastResourcesRefreshAt = Date()

      reloadActiveProject()
      refreshVMs()
      if route == .monitor || isPopoverVisible {
        refreshMonitor()
      }
      if setupStatus?.running == true {
        startSetupPolling()
      }
      scheduleDerivedStateRefresh()
    }

    /// The toolbar button and ⌘R: refreshes the shared state, then what the open page shows.
    func refreshCurrentPage() async {
      await refreshAll()
      switch route {
      case .macOSVMs:
        refreshMacOSVMs()
      case .agents:
        async let versions: Void = fetchLatestAgentVersions(force: true)
        async let quotas: Void = refreshBoundProfileQuotas(force: true)
        _ = await (versions, quotas)
      case .hostMCP:
        refreshHostMCPTraces()
      default:
        break
      }
      showToast(L("已刷新", "Refreshed"))
    }

    func refreshResourcesIfStale() {
      if let last = lastResourcesRefreshAt,
        profiles != nil,
        images != nil,
        Date().timeIntervalSince(last) < 60
      {
        return
      }
      resourcesRefreshTask?.cancel()
      let svc = service
      resourcesRefreshTask = Task { [weak self] in
        async let profs = Task.detached(priority: .utility) {
          try? svc.listProfiles()
        }.value
        async let cfg = svc.getConfigs()
        async let imgs = svc.listImages()
        let (p, c, i) = await (profs, cfg, imgs)
        guard !Task.isCancelled, let self else { return }
        self.profiles = p
        self.configs = c
        self.images = i
        self.lastResourcesRefreshAt = Date()
        if self.route == .routing && self.routingTab != .live {
          self.rebuildRoutingSnapshot()
        }
      }
    }

    func refreshRoutingIfNeeded() {
      self.proxyStatus = service.getProxyStatus()
      if profiles == nil {
        refreshResourcesIfStale()
      }
      if monitorData == nil {
        refreshMonitor()
      }
      if routingTab == .live {
        syncLiveFlowSnapshot()
      } else {
        rebuildRoutingSnapshot()
      }
    }

    func scheduleDerivedStateRefresh() {
      derivedStateTask?.cancel()
      let wsPath = activeWorkspacePath
      derivedStateTask = Task { [weak self] in
        let hasAbsWorktree: Bool = await Task.detached(priority: .utility) {
          guard !wsPath.isEmpty else { return false }
          return GitWorktreeResolver.hasAbsoluteHostGitPointer(at: URL(fileURLWithPath: wsPath))
        }.value
        guard !Task.isCancelled, let self else { return }
        self.cachedPreflightWarnings = self.buildPreflightWarnings(hasAbsoluteWorktree: hasAbsWorktree)
        if self.route == .routing && self.routingTab != .live {
          self.rebuildRoutingSnapshot()
        }
      }
    }

    func rebuildRoutingSnapshot() {
      cachedRoutingSnapshot = computeRoutingSnapshot()
    }

    func routingSnapshotOrBuild() -> RoutingSnapshot {
      if let cached = cachedRoutingSnapshot {
        return cached
      }
      let built = computeRoutingSnapshot()
      cachedRoutingSnapshot = built
      return built
    }

    private func computeRoutingSnapshot() -> RoutingSnapshot {
      let allWorkspaces = workspaces?.workspaces ?? []
      let effectiveWsPath: String = {
        if !routingWorkspacePath.isEmpty,
          allWorkspaces.isEmpty || allWorkspaces.contains(where: { $0.path == routingWorkspacePath })
        {
          return routingWorkspacePath
        }
        return activeWorkspacePath
      }()

      let effectiveProject: ProjectSettingsResponse? = {
        if !effectiveWsPath.isEmpty {
          return loadProject(for: effectiveWsPath) ?? project
        }
        return project
      }()

      let effectiveWsName: String = {
        if let match = allWorkspaces.first(where: { $0.path == effectiveWsPath }) {
          if let custom = match.customName?.trimmingCharacters(in: .whitespacesAndNewlines), !custom.isEmpty {
            return custom
          }
          return match.name
        }
        if !effectiveWsPath.isEmpty {
          return URL(fileURLWithPath: effectiveWsPath).lastPathComponent
        }
        return activeWorkspaceName
      }()

      let effectiveProfileName: String = {
        let p = effectiveProject?.settings.agent?.profile?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return p.isEmpty ? activeProfileName : p
      }()

      let proxyConfig = VMProxyStore.load(from: service.config.proxyConfigFile)
      let customSocks5 = effectiveProject?.settings.agent?.socks5Proxy

      var runningByProfile: [String: Int] = [:]
      for session in monitorData?.sessions ?? [] where session.status == "running" {
        let name = session.profile.isEmpty ? "default" : session.profile
        runningByProfile[name, default: 0] += 1
      }

      var profileInputs: [(name: String, identity: ProfileIdentity, loggedInAgents: [String], runningSessions: Int)] = []
      var seenProfiles = Set<String>()

      for item in profiles?.profiles ?? [] {
        guard seenProfiles.insert(item.name).inserted else { continue }
        let identity = service.getProfileIdentity(profileName: item.name)
        profileInputs.append((
          name: item.name,
          identity: identity,
          loggedInAgents: item.loggedInAgents,
          runningSessions: runningByProfile[item.name] ?? 0
        ))
      }

      if seenProfiles.insert(effectiveProfileName).inserted {
        let identity = service.getProfileIdentity(profileName: effectiveProfileName)
        profileInputs.insert((
          name: effectiveProfileName,
          identity: identity,
          loggedInAgents: [],
          runningSessions: runningByProfile[effectiveProfileName] ?? 0
        ), at: 0)
      }

      let networkRoutes = RoutingTopologyBuilder.buildNetworkRoutes(
        proxyConfig: proxyConfig,
        customSocks5: customSocks5,
        activeProfileName: effectiveProfileName,
        profiles: profileInputs
      )

      let workspaceURL = URL(
        fileURLWithPath: effectiveWsPath.isEmpty
          ? FileManager.default.currentDirectoryPath
          : effectiveWsPath
      )
      let profileHomeDir = service.config.profilesDir
        .appendingPathComponent(effectiveProfileName)
        .appendingPathComponent("home")
      let mountScheme = effectiveProject?.settings.agent?.mountPathScheme ?? .workspace
      let additionalMounts = RoutingTopologyBuilder.resolveAdditionalMountURLs(
        rawMounts: effectiveProject?.settings.agent?.additionalMounts ?? [],
        workspaceURL: workspaceURL
      )
      let hostBinaries = effectiveProject?.settings.agent?.hostBinaries ?? []
      let activeIdentity = service.getProfileIdentity(profileName: effectiveProfileName)
      let explicitHostname = effectiveProject?.settings.agent?.hostname?
        .trimmingCharacters(in: .whitespacesAndNewlines)
      let aliasHostname = (explicitHostname?.isEmpty == false)
        ? explicitHostname!
        : activeIdentity.defaultHostname

      let builtNAT = PathNATRouterBuilder.buildHostBridgeRouter(
        workspace: workspaceURL,
        profileHomeDir: profileHomeDir,
        mountPathScheme: mountScheme,
        additionalHostMounts: additionalMounts,
        hostBinaries: hostBinaries,
        aliasHostname: aliasHostname
      )

      let hasAbsoluteWorktree = !effectiveWsPath.isEmpty
        && GitWorktreeResolver.hasAbsoluteHostGitPointer(at: workspaceURL.resolvingSymlinksInPath())
      let hostMCPEnabled =
        (effectiveProject?.settings.agent?.hostMCP?.effectiveEnabled ?? true)
        && (effectiveProject?.settings.agent?.respectImageEntrypoint != true)
      let hostBridgeEnabled = !hostBinaries.isEmpty
        || hostMCPEnabled
        || ((effectiveProject?.settings.agent?.allowHostCommandRequests == true)
          && (effectiveProject?.settings.agent?.respectImageEntrypoint != true))
      let globalProxyActive = proxyConfig.enabled && !proxyConfig.nodes.isEmpty
      let hasCustomSocks = !(customSocks5?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "").isEmpty

      return RoutingSnapshot(
        workspacePath: effectiveWsPath,
        workspaceName: effectiveWsName,
        activeProfileName: effectiveProfileName,
        mountPathScheme: mountScheme,
        hasAbsoluteWorktreePointer: hasAbsoluteWorktree,
        hostBridgeEnabled: hostBridgeEnabled,
        socks5Active: globalProxyActive || hasCustomSocks,
        globalProxyEnabled: globalProxyActive,
        networkRoutes: networkRoutes,
        pathEntries: builtNAT.entries,
        pathRouter: builtNAT.router
      )
    }

    func reloadActiveProject() {
      do {
        let proj = try service.getProject(workspacePath: nil)
        self.project = proj
        self.projectCache[proj.workspacePath] = proj
      } catch let err as UIServiceError {
        self.project = nil
        showToast(err.message, isError: true)
      } catch {
        self.project = nil
        showToast(error.localizedDescription, isError: true)
      }
      refreshActiveProfileIdentity()
      scheduleDerivedStateRefresh()
    }

    func loadProject(for workspacePath: String) -> ProjectSettingsResponse? {
      if let cached = projectCache[workspacePath] {
        return cached
      }
      if let fetched = try? service.getProject(workspacePath: workspacePath) {
        projectCache[workspacePath] = fetched
        return fetched
      }
      return nil
    }

    var activeWorkspacePath: String {
      workspaces?.currentWorkspace ?? overview?.workspacePath ?? ""
    }

    var activeWorkspaceName: String {
      let path = activeWorkspacePath
      if let match = workspaces?.workspaces.first(where: { $0.path == path }) {
        if let custom = match.customName?.trimmingCharacters(in: .whitespacesAndNewlines), !custom.isEmpty {
          return custom
        }
        return match.name
      }
      return path.isEmpty ? "workspace" : URL(fileURLWithPath: path).lastPathComponent
    }

    var activeProfileName: String {
      let p = project?.settings.agent?.profile?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
      return p.isEmpty ? "default" : p
    }

    func refreshActiveProfileIdentity() {
      self.activeProfileIdentity = service.getProfileIdentity(profileName: activeProfileName)
    }

    func resetActiveProfileIdentity() {
      resetProfileIdentity(name: activeProfileName)
    }

    func resetProfileIdentity(name: String) {
      let updated = service.resetProfileIdentity(profileName: name)
      if name == activeProfileName {
        self.activeProfileIdentity = updated
      }
      let svc = service
      Task { [weak self] in
        let fresh = await Task.detached(priority: .utility) {
          try? svc.listProfiles()
        }.value
        guard let self, let fresh else { return }
        self.profiles = fresh
        self.lastResourcesRefreshAt = Date()
        self.scheduleDerivedStateRefresh()
      }
      showToast(L("已重置 \(name) 的设备 ID", "New device ID for \(name)"))
    }

    func effectiveRouteNodeName(for identity: ProfileIdentity?) -> String? {
      guard let proxy = proxyStatus else { return nil }
      if let prefNode = identity?.preferredProxyNode?.trimmingCharacters(in: .whitespacesAndNewlines),
        !prefNode.isEmpty,
        proxy.nodes.contains(where: { $0.name == prefNode })
      {
        return prefNode
      }
      return proxy.selectedNode
    }

    func effectiveRouteGeo(for identity: ProfileIdentity?) -> RouteGeoSnapshot? {
      guard let proxy = proxyStatus else { return nil }
      let selected = effectiveRouteNodeName(for: identity)
      var landing = proxy.landingProxy
      if let prefLanding = identity?.preferredLandingProxy?.trimmingCharacters(in: .whitespacesAndNewlines),
        !prefLanding.isEmpty
      {
        landing = prefLanding == "__none__" ? nil : prefLanding
      }
      let key = "\(selected ?? "")->\(landing ?? "")"
      if let snap = proxy.routeGeoCache?[key] {
        return snap
      }
      if selected == proxy.selectedNode && landing == proxy.landingProxy,
        (proxy.cachedRouteCountryCode != nil || proxy.cachedRouteTimezone != nil)
      {
        return RouteGeoSnapshot(
          exitIP: nil,
          country: nil,
          countryCode: proxy.cachedRouteCountryCode,
          city: nil,
          timezone: proxy.cachedRouteTimezone ?? "",
          updatedAt: ""
        )
      }
      return nil
    }

    private func buildPreflightWarnings(hasAbsoluteWorktree: Bool) -> [String] {
      var warnings: [String] = []
      let proxyEnabled = proxyStatus?.enabled == true
      let hasCustomSocks = !(project?.settings.agent?.socks5Proxy ?? "").isEmpty

      if proxyEnabled {
        let routeGeo = effectiveRouteGeo(for: activeProfileIdentity)
        if let routeCC = routeGeo?.countryCode?.uppercased(), !routeCC.isEmpty,
          ProxySidecar.unsupportedRegionCodes.contains(routeCC)
        {
          warnings.append(
            L(
              "Anthropic 不支持 \(routeCC)，请换节点",
              "Anthropic doesn't support \(routeCC). Switch nodes"
            )
          )
        }

        if let boundCC = activeProfileIdentity?.boundCountryCode?.uppercased(), !boundCC.isEmpty,
          let routeCC = routeGeo?.countryCode?.uppercased(), !routeCC.isEmpty,
          boundCC != routeCC
        {
          warnings.append(
            L(
              "\(activeProfileName) 应使用 \(boundCC)，当前出口是 \(routeCC)",
              "\(activeProfileName) should use \(boundCC), but the exit is \(routeCC)"
            )
          )
        }

        if let explicitTZ = project?.settings.agent?.timezone, !explicitTZ.isEmpty,
          let routeTZ = routeGeo?.timezone, !routeTZ.isEmpty,
          explicitTZ != routeTZ
        {
          warnings.append(
            L(
              "时区是 \(explicitTZ)，出口在 \(routeTZ)",
              "Time zone is \(explicitTZ), but the exit is in \(routeTZ)"
            )
          )
        }
      } else if !hasCustomSocks,
        let boundCC = activeProfileIdentity?.boundCountryCode?.uppercased(),
        !boundCC.isEmpty
      {
        warnings.append(
          L(
            "\(activeProfileName) 绑定了 \(boundCC)，开启代理后才能启动",
            "\(activeProfileName) is set to \(boundCC). Turn on the proxy to start it"
          )
        )
      }

      if hasAbsoluteWorktree {
        warnings.append(
          L(
            ".git 使用了本机绝对路径，请运行 git worktree repair --relative-paths",
            ".git uses an absolute path. Run git worktree repair --relative-paths"
          )
        )
      }
      return warnings
    }

    func launchBlockReason(for workspacePath: String) -> String? {
      let proj = loadProject(for: workspacePath)
      let profName = (proj?.settings.agent?.profile?.isEmpty == false) ? proj!.settings.agent!.profile! : "default"
      let identity = service.getProfileIdentity(profileName: profName)
      let proxyEnabled = proxyStatus?.enabled == true
      let hasCustomSocks = !(proj?.settings.agent?.socks5Proxy ?? "").isEmpty

      if let boundCC = identity.boundCountryCode?.uppercased(), !boundCC.isEmpty,
        !proxyEnabled && !hasCustomSocks
      {
        return L(
          "未启动：\(profName) 绑定了 \(boundCC)，请先开启代理",
          "Not started: \(profName) is set to \(boundCC). Turn on the proxy first"
        )
      }

      guard proj?.settings.agent?.strictRegionGuard == true else { return nil }
      if !proxyEnabled && !hasCustomSocks {
        return L("未启动：请先开启代理或设置 SOCKS5", "Not started: turn on the proxy or set up SOCKS5 first")
      }
      if proxyEnabled, (effectiveRouteNodeName(for: identity) ?? "").isEmpty {
        return L("未启动：请先选择节点", "Not started: choose a node first")
      }
      if proxyEnabled {
        let routeGeo = effectiveRouteGeo(for: identity)
        guard let routeCC = routeGeo?.countryCode?.uppercased(), !routeCC.isEmpty else {
          return L(
            "未启动：请先在「防封网络」测试一次",
            "Not started: run a test in Network Shield first"
          )
        }
        if ProxySidecar.unsupportedRegionCodes.contains(routeCC) {
          return L("未启动：\(routeCC) 不受支持，请换节点", "Not started: \(routeCC) isn't supported. Switch nodes")
        }
        if let boundCC = identity.boundCountryCode?.uppercased(), !boundCC.isEmpty, boundCC != routeCC {
          return L(
            "未启动：\(profName) 应使用 \(boundCC)，当前出口是 \(routeCC)",
            "Not started: \(profName) should use \(boundCC), but the exit is \(routeCC)"
          )
        }
      }
      return nil
    }

    var orderedAgents: [KnownAgentDescriptor] {
      var result = KnownAgentDescriptor.all
      var seen = Set(result.map(\.id))
      for item in configs?.configurations ?? [] where item.isInteractiveAgent {
        if seen.insert(item.name).inserted {
          result.append(.descriptor(for: item.name))
        }
      }
      return result
    }

    var interactiveAgentIDs: Set<String> {
      Set(orderedAgents.map(\.id))
    }

    var nonInteractiveEnvPresets: [String] {
      let agents = interactiveAgentIDs
      let raw = configs?.availableConfigurations ?? ["base", "node24"]
      return raw.filter { !agents.contains($0) && $0 != "base" }
    }

    var runningWorkspaceSet: Set<String> {
      Set(workspaces?.runningWorkspaces ?? [])
    }

    func selectWorkspace(path: String) {
      do {
        self.workspaces = try service.selectWorkspace(path: path)
        reloadActiveProject()
        Task { self.overview = await service.overview() }
      } catch {
        showToast(error.localizedDescription, isError: true)
      }
    }

    func pickAndAddWorkspace() async {
      do {
        let updated = try await service.pickWorkspace()
        self.workspaces = updated
        reloadActiveProject()
        self.overview = await service.overview()
      } catch {
        showToast(error.localizedDescription, isError: true)
      }
    }

    func createPlaygroundWorkspace() async {
      do {
        let updated = try service.createPlaygroundWorkspace()
        self.workspaces = updated
        reloadActiveProject()
        self.overview = await service.overview()
        showToast(L("已创建 ~/agentc-playground", "Created ~/agentc-playground"))
      } catch {
        showToast(error.localizedDescription, isError: true)
      }
    }

    func removeWorkspace(path: String) {
      do {
        self.workspaces = try service.removeWorkspace(path: path)
        projectCache.removeValue(forKey: path)
        reloadActiveProject()
      } catch {
        showToast(error.localizedDescription, isError: true)
      }
    }

    func updateWorkspaceAppearance(
      path: String,
      displayName: String?,
      icon: String?,
      iconColor: String?
    ) {
      do {
        self.workspaces = try service.updateWorkspaceAppearance(
          path: path,
          displayName: displayName,
          icon: icon,
          iconColor: iconColor
        )
        scheduleDerivedStateRefresh()
        showToast(L("已保存", "Saved"))
      } catch {
        showToast(error.localizedDescription, isError: true)
      }
    }

    func saveProjectSettings(
      _ settings: ProjectSettings,
      workspacePath: String? = nil,
      toastMessage: String? = nil
    ) {
      do {
        let saved = try service.saveProject(
          request: SaveProjectSettingsRequest(workspacePath: workspacePath, settings: settings)
        )
        projectCache[saved.workspacePath] = saved
        if saved.workspacePath == activeWorkspacePath || workspacePath == nil {
          self.project = saved
        }
        self.workspaces = service.listWorkspaces()
        scheduleDerivedStateRefresh()
        if let toastMessage {
          showToast(toastMessage)
        }
      } catch let err as UIServiceError {
        showToast(err.message, isError: true)
      } catch {
        showToast(error.localizedDescription, isError: true)
      }
    }

    func selectTerminal(id: String) {
      do {
        self.terminals = try service.selectTerminal(id: id)
        Task { self.overview = await service.overview() }
      } catch {
        showToast(error.localizedDescription, isError: true)
      }
    }

    func launch(workspacePath: String, mode: String, agentId: String? = nil) async {
      if let setup = setupStatus, !setup.ready {
        if !setup.running && !isPreparingSetup {
          await prepareSetup()
        }
        showToast(
          L(
            "正在准备沙箱，稍后再试",
            "The sandbox is still being set up. Try again shortly"
          )
        )
        return
      }
      if let blockReason = launchBlockReason(for: workspacePath) {
        showToast(blockReason, isError: true)
        return
      }
      var launchConfigs: String? = nil
      if mode == "run", let agentId {
        let proj = loadProject(for: workspacePath)
        let envLayers = (proj?.settings.agent?.configurations ?? []).filter {
          !interactiveAgentIDs.contains($0)
        }
        launchConfigs = (envLayers + [agentId]).joined(separator: ",")
      }
      do {
        let res = try await service.launch(
          mode: mode,
          configurations: launchConfigs,
          terminal: terminals?.selectedTerminal,
          workspacePath: workspacePath
        )
        if res.copyOnly {
          copyText(res.command, toastMessage: L("已复制命令", "Command copied"))
        } else {
          let agentName = KnownAgentDescriptor.descriptor(for: agentId ?? "claude").name
          showToast(
            mode == "sh"
              ? L("已打开终端", "Shell opened")
              : L("已打开 \(agentName)", "\(agentName) opened")
          )
        }
        try? await Task.sleep(for: .milliseconds(500))
        self.workspaces = service.listWorkspaces()
        self.refreshVMs()
      } catch let err as UIServiceError {
        showToast(err.message, isError: true)
      } catch {
        showToast(error.localizedDescription, isError: true)
      }
    }

    func setupStepLabel(_ id: String) -> String {
      switch id {
      case "bootstrap": return L("沙箱引擎", "Sandbox engine")
      case "presets": return L("安装脚本", "Install scripts")
      case "kernel": return L("Linux 内核", "Linux kernel")
      case "image": return L("系统镜像", "System image")
      default: return id
      }
    }

    func prepareSetup() async {
      isPreparingSetup = true
      self.setupStatus = await service.startSetupPrepare()
      startSetupPolling()
      if LocalSessionRunner.resolveHostBinary(named: "claude") == nil {
        Task { [weak self] in
          await self?.installLocalNativeClaude(silentIfRunning: true)
        }
      }
    }

    func installLocalNativeClaude(silentIfRunning: Bool = false) async {
      guard !isInstallingLocalClaude else { return }
      isInstallingLocalClaude = true
      defer {
        isInstallingLocalClaude = false
        localClaudeInstallRevision &+= 1
      }
      do {
        var sidecar: ProxySidecar?
        var extBridge: LocalHTTPProxyBridge?
        var httpProxyURL: String?
        let vmProxyConfig = VMProxyStore.load()
        if vmProxyConfig.enabled, !vmProxyConfig.nodes.isEmpty {
          let started = try await ProxySidecar.start(
            config: vmProxyConfig,
            logLevel: "warning",
            streamErrorsToTelemetry: false
          )
          sidecar = started
          httpProxyURL = started.httpProxyURL
        } else if let rawEnvProxy = ProcessInfo.processInfo.environment["AGENTC_SOCKS5_PROXY"],
          !rawEnvProxy.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
          let extProxy = try? SOCKS5Proxy(
            url: rawEnvProxy,
            environment: ProcessInfo.processInfo.environment
          )
        {
          let bridge = try LocalHTTPProxyBridge.start(upstream: extProxy)
          extBridge = bridge
          httpProxyURL = bridge.proxyURL
        }
        defer {
          extBridge?.stop()
          sidecar?.stop()
        }

        let installed = try await LocalSessionRunner.installNativeClaudeBinary(
          httpProxyURL: httpProxyURL
        )
        showToast(
          L(
            "已安装原生 Claude Code \(installed.version)",
            "Installed native Claude Code \(installed.version)"
          )
        )
      } catch {
        if !silentIfRunning {
          showToast(error.localizedDescription, isError: true)
        }
      }
    }

    // MARK: - Tier 1–4 GUI Entrypoints (macOS Micro-VM, Isolated Desktop & Privacy Verifier)

    var isClaudeDesktopInstalled: Bool {
      FileManager.default.isExecutableFile(atPath: LocalDesktopRunner.defaultAppPath)
    }

    func openMacOSVMs() {
      route = .macOSVMs
      refreshMacOSVMs()
    }

    func refreshMacOSVMs() {
      Task.detached(priority: .utility) { [weak self] in
        let store = MacOSVMStore()
        let golden = store.inspectGoldenImage()
        let profiles = (try? store.listProfileVMs()) ?? []
        let active = Dictionary(
          uniqueKeysWithValues: store.activeRunningProfiles().map { ($0.profile, $0.pid) }
        )
        var ecids: [String: String] = [:]
        for p in profiles {
          ecids[p.profileName] = store.machineIdentifierPrefix(for: p.profileName)
        }
        await MainActor.run { [weak self] in
          guard let self else { return }
          self.macOSVMGolden = golden
          self.macOSVMProfiles = profiles
          self.macOSVMActivePIDs = active
          self.macOSVMECIDPrefixes = ecids
        }
      }
    }

    func setupMacOSVMGoldenImage(ipswPath: String? = nil) {
      guard !isSettingUpMacOSVM else { return }
      #if os(macOS) && arch(arm64) && canImport(Virtualization)
        isSettingUpMacOSVM = true
        macOSVMSetupProgress = 0
        macOSVMSetupStatus = ipswPath == nil
          ? L("正在获取官方 macOS 恢复镜像…", "Fetching official macOS restore image…")
          : L("正在加载本地 IPSW 镜像…", "Loading local IPSW restore image…")
        Task { [weak self] in
          guard let self else { return }
          defer {
            self.isSettingUpMacOSVM = false
            self.macOSVMSetupProgress = 0
            self.refreshMacOSVMs()
          }
          do {
            let store = MacOSVMStore()
            let meta = try await MacOSVMRuntime.installGoldenImage(
              store: store,
              ipswPath: ipswPath,
              diskSizeGiB: 64
            ) { [weak self] fraction, message in
              Task { @MainActor [weak self] in
                self?.macOSVMSetupProgress = min(max(fraction, 0), 1)
                if fraction > 0 {
                  self?.macOSVMSetupStatus = "\(message) (\(Int((fraction * 100).rounded()))%)"
                } else {
                  self?.macOSVMSetupStatus = message
                }
              }
            }
            self.macOSVMSetupStatus = nil
            self.showToast(
              self.L(
                "macOS \(meta.macOSVersion) 母盘已就绪",
                "macOS \(meta.macOSVersion) golden image ready"
              )
            )
          } catch {
            self.macOSVMSetupStatus = nil
            self.showToast(error.localizedDescription, isError: true)
          }
        }
      #else
        showToast(
          L("原生 macOS 微虚机仅支持 Apple Silicon Mac", "Native macOS VMs require Apple Silicon"),
          isError: true
        )
      #endif
    }

    func pickAndInstallLocalIPSW() {
      let panel = NSOpenPanel()
      panel.title = L("选择本地 macOS .ipsw 恢复镜像", "Select Local macOS .ipsw Restore Image")
      panel.canChooseFiles = true
      panel.canChooseDirectories = false
      panel.allowsMultipleSelection = false
      panel.allowedFileTypes = ["ipsw"]
      guard panel.runModal() == .OK, let url = panel.url else { return }
      setupMacOSVMGoldenImage(ipswPath: url.path)
    }

    func pickHostFolderForMacOSVM() -> String? {
      let panel = NSOpenPanel()
      panel.title = L("选择要自动挂载到虚拟 Mac 的文件夹", "Choose Folder to Auto-Mount in macOS VM")
      panel.canChooseFiles = false
      panel.canChooseDirectories = true
      panel.allowsMultipleSelection = false
      guard panel.runModal() == .OK, let url = panel.url else { return nil }
      return url.standardizedFileURL.path
    }

    func cloneMacOSVM(
      profileName: String,
      sourceProfileName: String? = nil,
      cpus: Int = 4,
      memoryGiB: Int = 8,
      displayWidth: Int = 1920,
      displayHeight: Int = 1200,
      sharedDirectories: [String] = []
    ) {
      let cleanedName = profileName.trimmingCharacters(in: .whitespacesAndNewlines)
      let cleanedSource = sourceProfileName?.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !cleanedName.isEmpty, !busyMacOSVMProfiles.contains(cleanedName) else { return }
      busyMacOSVMProfiles.insert(cleanedName)
      Task.detached(priority: .userInitiated) { [weak self] in
        let store = MacOSVMStore()
        do {
          let cfg: MacOSVMProfileConfig
          if let src = cleanedSource, !src.isEmpty {
            cfg = try store.cloneProfileVM(
              from: src,
              to: cleanedName,
              cpus: cpus,
              memoryGiB: memoryGiB,
              displayWidth: displayWidth,
              displayHeight: displayHeight,
              sharedDirectories: sharedDirectories
            )
          } else {
            cfg = try store.createProfileVM(
              name: cleanedName,
              cpus: cpus,
              memoryGiB: memoryGiB,
              displayWidth: displayWidth,
              displayHeight: displayHeight,
              sharedDirectories: sharedDirectories
            )
          }
          let ecid = store.machineIdentifierPrefix(for: cfg.profileName)
          await MainActor.run { [weak self] in
            guard let self else { return }
            self.busyMacOSVMProfiles.remove(cleanedName)
            self.refreshMacOSVMs()
            self.showToast(
              cleanedSource.map { src in
                self.L(
                  "已从「\(src)」模板克隆 \(cleanedName)（全新 ECID \(ecid)）",
                  "Cloned '\(cleanedName)' from '\(src)' (new ECID \(ecid))"
                )
              }
                ?? self.L(
                  "已为 \(cleanedName) 克隆独立 Mac（ECID \(ecid)）",
                  "Cloned macOS VM for \(cleanedName) (ECID \(ecid))"
                )
            )
          }
        } catch {
          await MainActor.run { [weak self] in
            guard let self else { return }
            self.busyMacOSVMProfiles.remove(cleanedName)
            self.showToast(error.localizedDescription, isError: true)
          }
        }
      }
    }

    func updateMacOSVMConfig(_ updated: MacOSVMProfileConfig) {
      let store = MacOSVMStore()
      do {
        let previous = try? store.loadProfileConfig(name: updated.profileName)
        let hardwareOrMountsChanged =
          previous?.cpus != updated.cpus
          || previous?.memoryGiB != updated.memoryGiB
          || previous?.displayWidth != updated.displayWidth
          || previous?.displayHeight != updated.displayHeight
          || previous?.sharedDirectories != updated.sharedDirectories
        var clearedSnapshot = false
        if hardwareOrMountsChanged && store.hasSavedState(name: updated.profileName) {
          try store.removeSavedState(name: updated.profileName)
          clearedSnapshot = true
        }
        var toSave = updated
        if clearedSnapshot {
          toSave.hasSavedState = false
        }
        try store.saveProfileConfig(toSave)
        refreshMacOSVMs()
        showToast(
          clearedSnapshot
            ? L("已保存配置（因硬件或挂载变更，已清理旧快照）", "Saved config (cleared snapshot after hardware/mount change)")
            : L("已保存虚拟 Mac 配置", "Saved macOS VM settings")
        )
      } catch {
        showToast(error.localizedDescription, isError: true)
      }
    }

    func startMacOSVM(profileName: String, coldBoot: Bool = false) {
      guard let exe = ExecutableLocation.url?.path else {
        showToast(L("未找到 agentc 可执行文件", "Could not locate agentc executable"), isError: true)
        return
      }
      var args = ["macos-vm", "start", profileName]
      if coldBoot {
        args.append("--no-resume")
      }
      do {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: exe)
        proc.arguments = args
        proc.standardInput = FileHandle.nullDevice
        proc.standardOutput = FileHandle.nullDevice
        let errPipe = Pipe()
        proc.standardError = errPipe
        proc.terminationHandler = { [weak self] finished in
          let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
          let errText = String(decoding: errData, as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
          Task { @MainActor [weak self] in
            guard let self else { return }
            self.refreshMacOSVMs()
            if finished.terminationStatus != 0 {
              let msg = errText.isEmpty
                ? self.L("虚拟 Mac 退出异常（exit \(finished.terminationStatus)）", "macOS VM exited with status \(finished.terminationStatus)")
                : errText.components(separatedBy: .newlines).last ?? errText
              self.showToast(msg, isError: true)
            }
          }
        }
        try proc.run()
        try? errPipe.fileHandleForWriting.close()
        showToast(
          coldBoot
            ? L("正在冷启动 \(profileName) 虚拟 Mac…", "Cold booting macOS VM '\(profileName)'…")
            : L("正在启动 \(profileName) 虚拟 Mac…", "Starting macOS VM for \(profileName)…")
        )
        Task { [weak self] in
          try? await Task.sleep(for: .seconds(1))
          self?.refreshMacOSVMs()
        }
      } catch {
        showToast(error.localizedDescription, isError: true)
      }
    }

    func focusMacOSVM(profileName: String) {
      let store = MacOSVMStore()
      guard let pid = macOSVMActivePIDs[profileName] ?? store.runningPID(for: profileName) else {
        refreshMacOSVMs()
        showToast(L("该虚拟 Mac 未在运行", "This macOS VM is not running"), isError: true)
        return
      }
      if let runningApp = NSRunningApplication(processIdentifier: pid) {
        runningApp.activate(options: [.activateAllWindows])
      } else {
        showToast(L("无法聚焦虚拟 Mac 窗口", "Could not focus macOS VM window"), isError: true)
      }
    }

    func suspendMacOSVM(profileName: String) {
      let store = MacOSVMStore()
      guard let pid = store.runningPID(for: profileName) else {
        refreshMacOSVMs()
        return
      }
      if Darwin.kill(pid, SIGUSR1) == 0 {
        showToast(L("正在挂起并保存 \(profileName) 内存快照…", "Suspending and saving snapshot for \(profileName)…"))
        Task { [weak self] in
          try? await Task.sleep(for: .seconds(2))
          self?.refreshMacOSVMs()
        }
      } else {
        showToast(L("挂起信号发送失败", "Failed to send suspend signal"), isError: true)
      }
    }

    func forceStopMacOSVM(profileName: String) {
      let store = MacOSVMStore()
      guard let pid = store.runningPID(for: profileName) else {
        refreshMacOSVMs()
        return
      }
      if Darwin.kill(pid, SIGTERM) == 0 {
        showToast(L("正在强制关闭 \(profileName) 虚拟 Mac…", "Force stopping macOS VM '\(profileName)'…"))
        Task { [weak self] in
          try? await Task.sleep(for: .seconds(2))
          self?.refreshMacOSVMs()
        }
      } else {
        showToast(L("关闭信号发送失败", "Failed to send stop signal"), isError: true)
      }
    }

    func discardMacOSVMSnapshot(profileName: String) {
      let store = MacOSVMStore()
      do {
        try store.removeSavedState(name: profileName)
        refreshMacOSVMs()
        showToast(L("已清除 \(profileName) 的内存快照", "Discarded snapshot for '\(profileName)'"))
      } catch {
        showToast(error.localizedDescription, isError: true)
      }
    }

    func revealMacOSVMInFinder(profileName: String? = nil) {
      let store = MacOSVMStore()
      let url = profileName.map { store.profileDirectory(for: $0) } ?? store.goldenDirectory
      if FileManager.default.fileExists(atPath: url.path) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
      } else {
        NSWorkspace.shared.open(store.baseDirectory)
      }
    }

    func deleteMacOSVM(profileName: String) {
      guard !busyMacOSVMProfiles.contains(profileName) else { return }
      busyMacOSVMProfiles.insert(profileName)
      Task.detached(priority: .userInitiated) { [weak self] in
        let store = MacOSVMStore()
        do {
          try store.deleteProfileVM(name: profileName)
          await MainActor.run { [weak self] in
            guard let self else { return }
            self.busyMacOSVMProfiles.remove(profileName)
            self.refreshMacOSVMs()
            self.showToast(self.L("已删除 \(profileName) 虚拟 Mac", "Deleted macOS VM '\(profileName)'"))
          }
        } catch {
          await MainActor.run { [weak self] in
            guard let self else { return }
            self.busyMacOSVMProfiles.remove(profileName)
            self.showToast(error.localizedDescription, isError: true)
          }
        }
      }
    }

    func launchIsolatedDesktop(profileName: String) {
      guard isClaudeDesktopInstalled else {
        showToast(
          L("未检测到 /Applications/Claude.app，请先安装 Claude Desktop", "/Applications/Claude.app not found"),
          isError: true
        )
        return
      }
      guard let exe = ExecutableLocation.url?.path else {
        showToast(L("未找到 agentc 可执行文件", "Could not locate agentc executable"), isError: true)
        return
      }
      do {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: exe)
        proc.arguments = ["desktop", "-p", profileName, "--local-privacy", "hardened"]
        proc.standardInput = FileHandle.nullDevice
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        try proc.run()
        showToast(
          L(
            "已用 \(profileName) 账号在安全围栏内启动 Claude Desktop",
            "Launched isolated Claude Desktop for '\(profileName)'"
          )
        )
      } catch {
        showToast(error.localizedDescription, isError: true)
      }
    }

    func runIsolationVerification(privacy: LocalPrivacyMode = .paranoid) {
      guard !isVerifyingIsolation else { return }
      isVerifyingIsolation = true
      Task { [weak self] in
        guard let self else { return }
        defer { self.isVerifyingIsolation = false }
        do {
          let report = try await IsolationVerifier.run(privacy: privacy)
          self.isolationReport = report
          self.showToast(
            report.allPassed
              ? self.L(
                "隐私自检通过：\(report.passedCount)/\(report.totalCount) 项内核与代理探针全部拦截",
                "Isolation verified: \(report.passedCount)/\(report.totalCount) probes passed"
              )
              : self.L(
                "隐私自检发现异常：\(report.passedCount)/\(report.totalCount) 通过",
                "Isolation check: \(report.passedCount)/\(report.totalCount) passed"
              ),
            isError: !report.allPassed
          )
        } catch {
          self.showToast(error.localizedDescription, isError: true)
        }
      }
    }

    func dismissReadinessGuide(markCompleted: Bool = true) {
      if markCompleted {
        service.completeOnboarding()
        isOnboardingCompleted = true
      }
      showReadinessGuide = false
    }

    func reopenReadinessGuide() {
      showPreferencesSheet = false
      showReadinessGuide = true
      route = .workspaces
    }

    func openAccountWizard(
      preselectedWorkspacePath: String? = nil,
      suggestedAgentId: String? = nil
    ) {
      let trimmedWs = preselectedWorkspacePath?.trimmingCharacters(in: .whitespacesAndNewlines)
      accountWizardPreselectedWorkspace = (trimmedWs?.isEmpty == false) ? trimmedWs : nil
      let trimmedAgent = suggestedAgentId?.trimmingCharacters(in: .whitespacesAndNewlines)
      if let trimmedAgent, !trimmedAgent.isEmpty {
        accountWizardSuggestedAgentId = trimmedAgent
      } else if let wsPath = accountWizardPreselectedWorkspace,
        let match = workspaces?.workspaces.first(where: { $0.path == wsPath })
      {
        accountWizardSuggestedAgentId = match.defaultAgent
      } else {
        accountWizardSuggestedAgentId = "claude"
      }
      isShowingAccountWizard = true
    }

    func handoffFirstRunToAccountWizard(workspacePath: String?) {
      dismissReadinessGuide(markCompleted: true)
      openAccountWizard(preselectedWorkspacePath: workspacePath)
    }

    func autoConfigureCLIAndShellPathSilently() {
      cliStatus = service.ensureCLILinked()
      if cliStatus?.installed == true && cliStatus?.inShellPath == false {
        if let updated = try? service.addCLIToShellProfile() {
          cliStatus = updated
        }
      }
    }

    func installCLILink() {
      cliStatus = service.ensureCLILinked()
      if cliStatus?.installed == true {
        showToast(L("已安装 agentc 命令", "agentc command installed"))
      } else {
        showToast(L("无法写入 ~/.local/bin", "Can't write to ~/.local/bin"), isError: true)
      }
    }

    func addCLIToShellProfile() {
      do {
        cliStatus = try service.addCLIToShellProfile()
        showToast(L("已加入 PATH，重开终端生效", "Added to PATH. Reopen Terminal to use it"))
      } catch {
        showToast(error.localizedDescription, isError: true)
      }
    }

    func setLaunchAtLogin(_ enabled: Bool) {
      do {
        launchAtLogin = try service.setLaunchAtLogin(enabled)
        if launchAtLogin?.requiresApproval == true {
          showToast(L("请在系统设置 → 登录项中允许", "Allow it in System Settings → Login Items"))
        } else {
          showToast(enabled ? L("登录时会打开", "Opens at login") : L("登录时不再打开", "No longer opens at login"))
        }
      } catch {
        launchAtLogin = service.getLaunchAtLoginStatus()
        showToast(error.localizedDescription, isError: true)
      }
    }

    func importDetectedProxy(_ source: DetectedProxySource) async {
      await importProxy(source: source.configPath)
    }

    private func startSetupPolling() {
      setupPollTask?.cancel()
      setupPollTask = Task { [weak self] in
        while !Task.isCancelled {
          try? await Task.sleep(for: .milliseconds(1200))
          guard let self, !Task.isCancelled else { return }
          let st = await self.service.getSetupStatus()
          self.setupStatus = st
          if !st.running {
            self.isPreparingSetup = false
            await self.refreshAll()
            if st.ready {
              self.showToast(self.L("运行环境准备完成", "Environment ready"))
            } else if let err = st.error {
              self.showToast(err, isError: true)
            }
            return
          }
        }
      }
    }

    func updateProxy(
      enabled: Bool? = nil,
      selectedNode: String? = nil,
      landingProxy: String? = nil,
      autoSyncTimezone: Bool? = nil
    ) {
      do {
        self.proxyStatus = try service.updateProxy(
          request: UpdateProxyRequest(
            enabled: enabled,
            selectedNode: selectedNode,
            landingProxy: landingProxy,
            autoSyncTimezone: autoSyncTimezone
          )
        )
        self.proxyTestResult = nil
        self.personaDetection = nil
        scheduleDerivedStateRefresh()
        showToast(L("已保存", "Saved"))
      } catch let err as UIServiceError {
        showToast(err.message, isError: true)
      } catch {
        showToast(error.localizedDescription, isError: true)
      }
    }

    func importProxy(source: String) async {
      let trimmed = source.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !trimmed.isEmpty else { return }
      isImportingProxy = true
      defer { isImportingProxy = false }
      do {
        let updated = try await service.importProxy(
          request: ImportProxyRequest(
            sourceInput: trimmed,
            landingProxy: proxyStatus?.landingProxy
          )
        )
        self.proxyStatus = updated
        self.proxyTestResult = nil
        self.personaDetection = nil
        scheduleDerivedStateRefresh()
        showToast(L("已导入 \(updated.nodes.count) 个节点，代理已开启", "Proxy is on · nodes imported: \(updated.nodes.count)"))
      } catch let err as UIServiceError {
        showToast(err.message, isError: true)
      } catch {
        showToast(error.localizedDescription, isError: true)
      }
    }

    func pickProxyYAML() async {
      isImportingProxy = true
      defer { isImportingProxy = false }
      do {
        let prev = proxyStatus?.updatedAt
        let updated = try await service.pickProxyYAMLFile()
        self.proxyStatus = updated
        if updated.updatedAt != prev {
          self.proxyTestResult = nil
          self.personaDetection = nil
          scheduleDerivedStateRefresh()
          showToast(L("已导入 \(updated.nodes.count) 个节点，代理已开启", "Proxy is on · nodes imported: \(updated.nodes.count)"))
        }
      } catch let err as UIServiceError {
        showToast(err.message, isError: true)
      } catch {
        showToast(error.localizedDescription, isError: true)
      }
    }

    func testProxy() async {
      isTestingProxy = true
      defer { isTestingProxy = false }
      let res = await service.testProxyConnectivity()
      self.proxyTestResult = res
      self.proxyStatus = service.getProxyStatus()
      scheduleDerivedStateRefresh()
      if res.ok {
        showToast(L("已连接 · \(res.exitIP ?? "-")", "Connected · \(res.exitIP ?? "-")"))
      } else {
        showToast(res.error ?? L("连接失败", "Can't connect"), isError: true)
      }
    }

    func detectPersona(customSocks5: String? = nil) async -> PersonaDetectionResult {
      isDetectingPersona = true
      defer { isDetectingPersona = false }
      let res = await service.detectPersona(customSocks5: customSocks5)
      self.personaDetection = res
      self.proxyStatus = service.getProxyStatus()
      scheduleDerivedStateRefresh()
      if !res.ok {
        showToast(res.error ?? L("检测失败", "Check failed"), isError: true)
      }
      return res
    }

    func updateConfigsRepo() async {
      isUpdatingConfigs = true
      defer { isUpdatingConfigs = false }
      do {
        self.configs = try await service.updateConfigs()
        showToast(L("安装脚本已更新", "Install scripts updated"))
      } catch let err as UIServiceError {
        showToast(err.message, isError: true)
      } catch {
        showToast(error.localizedDescription, isError: true)
      }
    }

    func createProfile(name: String) {
      let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !trimmed.isEmpty else { return }
      let svc = service
      Task { [weak self] in
        let result: Result<ProfilesResponse, Error> = await Task.detached(priority: .userInitiated) {
          Result { try svc.createProfile(name: trimmed) }
        }.value
        guard let self else { return }
        switch result {
        case .success(let updated):
          self.profiles = updated
          self.selectedInspectedProfile = trimmed
          self.scheduleDerivedStateRefresh()
          self.showToast(self.L("已创建方案 \(trimmed)", "Created profile \(trimmed)"))
        case .failure(let err as UIServiceError):
          self.showToast(err.message, isError: true)
        case .failure(let err):
          self.showToast(err.localizedDescription, isError: true)
        }
      }
    }

    func deleteProfile(name: String) {
      let svc = service
      Task { [weak self] in
        let result: Result<ProfilesResponse, Error> = await Task.detached(priority: .userInitiated) {
          Result { try svc.deleteProfile(name: name) }
        }.value
        guard let self else { return }
        switch result {
        case .success(let updated):
          self.profiles = updated
          self.agentQuotasByProfile.removeValue(forKey: name)
          self.projectCache.removeAll()
          self.workspaces = svc.listWorkspaces()
          self.reloadActiveProject()
          if self.selectedInspectedProfile == name {
            self.selectedInspectedProfile = updated.profiles.first?.name ?? "default"
          }
          self.refreshActiveProfileIdentity()
          self.refreshVMs()
          self.scheduleDerivedStateRefresh()
          self.showToast(self.L("已删除账号「\(name)」", "Deleted account '\(name)'"))
        case .failure(let err as UIServiceError):
          self.showToast(err.message, isError: true)
        case .failure(let err):
          self.showToast(err.localizedDescription, isError: true)
        }
      }
    }

    func updateProfileRoute(name: String, proxyNode: String?, landingProxy: String?) {
      let svc = service
      Task { [weak self] in
        let result: Result<ProfilesResponse, Error> = await Task.detached(priority: .userInitiated) {
          Result { try svc.updateProfileRoute(name: name, proxyNode: proxyNode, landingProxy: landingProxy) }
        }.value
        guard let self else { return }
        switch result {
        case .success(let updated):
          self.profiles = updated
          self.refreshActiveProfileIdentity()
          self.scheduleDerivedStateRefresh()
          self.showToast(self.L("已更新方案专属线路", "Updated profile route"))
        case .failure(let err as UIServiceError):
          self.showToast(err.message, isError: true)
        case .failure(let err):
          self.showToast(err.localizedDescription, isError: true)
        }
      }
    }

    func launchOAuthBrowser(
      profileName: String,
      agentId: String? = nil,
      initialURL: String? = nil
    ) async {
      let trimmedURL = initialURL?.trimmingCharacters(in: .whitespacesAndNewlines)
      let url = (trimmedURL?.isEmpty == false) ? trimmedURL! : UIService.defaultWebURL(for: agentId)
      do {
        _ = try await service.launchOAuthBrowser(profileName: profileName, initialURL: url)
        let svc = service
        if let refreshed = await Task.detached(priority: .utility, operation: { try? svc.listProfiles() }).value {
          self.profiles = refreshed
        }
        showToast(
          L(
            "已打开 \(profileName) 的浏览器",
            "Browser opened for \(profileName)"
          )
        )
      } catch let err as UIServiceError {
        showToast(err.message, isError: true)
      } catch {
        showToast(error.localizedDescription, isError: true)
      }
    }

    @discardableResult
    func ensureProfileCreatedAndRouted(
      name: String,
      proxyNode: String?,
      landingProxy: String?
    ) async throws -> ProfilesResponse {
      let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
      let svc = service
      let updated = try await Task.detached(priority: .userInitiated) {
        let existing = try svc.listProfiles()
        if !existing.profiles.contains(where: { $0.name == trimmed }) {
          _ = try svc.createProfile(name: trimmed)
        }
        return try svc.updateProfileRoute(
          name: trimmed,
          proxyNode: proxyNode,
          landingProxy: landingProxy
        )
      }.value
      self.profiles = updated
      self.selectedInspectedProfile = trimmed
      self.refreshActiveProfileIdentity()
      self.scheduleDerivedStateRefresh()
      return updated
    }

    @discardableResult
    func renameProfileAsync(from oldName: String, to newName: String) async throws -> String {
      let trimmedOld = oldName.trimmingCharacters(in: .whitespacesAndNewlines)
      let trimmedNew = newName.trimmingCharacters(in: .whitespacesAndNewlines)
      let svc = service
      let updated = try await Task.detached(priority: .userInitiated) {
        try svc.renameProfile(from: trimmedOld, to: trimmedNew)
      }.value
      if let oldQuotas = self.agentQuotasByProfile.removeValue(forKey: trimmedOld) {
        self.agentQuotasByProfile[trimmedNew] = oldQuotas
      }
      self.projectCache.removeAll()
      self.profiles = updated
      self.workspaces = service.listWorkspaces()
      self.selectedInspectedProfile = trimmedNew
      if !self.activeWorkspacePath.isEmpty, let proj = try? service.getProject(workspacePath: nil) {
        self.project = proj
        self.projectCache[proj.workspacePath] = proj
      }
      self.refreshActiveProfileIdentity()
      self.scheduleDerivedStateRefresh()
      self.refreshVMs()
      return trimmedNew
    }

    func launchProfileLoginTerminal(
      profileName: String,
      agentId: String,
      isolatedBrowser: Bool = false
    ) async {
      do {
        let res = try await service.launchProfileLoginTerminal(
          profileName: profileName,
          agentId: agentId,
          terminal: terminals?.selectedTerminal,
          isolatedBrowser: isolatedBrowser
        )
        if res.copyOnly {
          copyText(res.command, toastMessage: L("已复制命令", "Command copied"))
        } else {
          showToast(
            isolatedBrowser
              ? L("已启动隔离浏览器认证 VM", "Isolated browser auth VM started")
              : L("请在终端里的极简认证 VM 完成登录", "Finish signing in inside the Auth VM")
          )
        }
      } catch let err as UIServiceError {
        showToast(err.message, isError: true)
      } catch {
        showToast(error.localizedDescription, isError: true)
      }
    }

    func refreshProfilesSnapshotSilently() async {
      let svc = service
      if let fresh = await Task.detached(priority: .utility, operation: { try? svc.listProfiles() }).value {
        if self.profiles != fresh {
          self.profiles = fresh
        }
        self.lastResourcesRefreshAt = Date()
      }
    }

    func assignWorkspaceProfile(
      workspacePath: String,
      profileName: String,
      defaultAgentId: String? = nil,
      showFeedback: Bool = true
    ) {
      let trimmedProfile = profileName.trimmingCharacters(in: .whitespacesAndNewlines)
      let displayProfile = trimmedProfile.isEmpty ? "default" : trimmedProfile
      var settings = loadProject(for: workspacePath)?.settings ?? ProjectSettings()
      var agent = settings.agent ?? ProjectSettings.AgentSettings()
      agent.profile = (trimmedProfile.isEmpty || trimmedProfile == "default") ? nil : trimmedProfile
      if let rawAgent = defaultAgentId?.trimmingCharacters(in: .whitespacesAndNewlines),
        !rawAgent.isEmpty
      {
        let envLayers = (agent.configurations ?? []).filter {
          !interactiveAgentIDs.contains($0)
        }
        agent.configurations = envLayers + [rawAgent]
      }
      settings.agent = agent
      saveProjectSettings(
        settings,
        workspacePath: workspacePath,
        toastMessage: showFeedback
          ? L("已切换到 \(displayProfile)", "Switched to \(displayProfile)")
          : nil
      )
      if let refreshed = try? service.listProfiles() {
        self.profiles = refreshed
      }
      self.refreshActiveProfileIdentity()
      self.refreshVMs()
    }

    func setWorkspacesForProfile(
      profileName: String,
      selectedWorkspacePaths: Set<String>,
      defaultAgentId: String? = nil
    ) {
      let trimmedProfile = profileName.trimmingCharacters(in: .whitespacesAndNewlines)
      let effectiveTarget = trimmedProfile.isEmpty ? "default" : trimmedProfile
      let normalizedSelected = Set(
        selectedWorkspacePaths.map { URL(fileURLWithPath: $0).standardizedFileURL.path }
      ).union(selectedWorkspacePaths)

      let currentList = workspaces?.workspaces ?? service.listWorkspaces().workspaces
      for ws in currentList {
        let stdWsPath = URL(fileURLWithPath: ws.path).standardizedFileURL.path
        let isSelected = normalizedSelected.contains(ws.path) || normalizedSelected.contains(stdWsPath)
        var settings = loadProject(for: ws.path)?.settings ?? ProjectSettings()
        let currentRaw = settings.agent?.profile?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let currentEffective = currentRaw.isEmpty ? "default" : currentRaw

        if isSelected {
          var agent = settings.agent ?? ProjectSettings.AgentSettings()
          agent.profile = (effectiveTarget == "default") ? nil : effectiveTarget
          if let rawAgent = defaultAgentId?.trimmingCharacters(in: .whitespacesAndNewlines),
            !rawAgent.isEmpty
          {
            let envLayers = (agent.configurations ?? []).filter {
              !interactiveAgentIDs.contains($0)
            }
            agent.configurations = envLayers + [rawAgent]
          }
          settings.agent = agent
          if let saved = try? service.saveProject(
            request: SaveProjectSettingsRequest(workspacePath: ws.path, settings: settings)
          ) {
            projectCache[saved.workspacePath] = saved
            if saved.workspacePath == activeWorkspacePath {
              self.project = saved
            }
          }
        } else if effectiveTarget != "default" && currentEffective == effectiveTarget {
          var agent = settings.agent ?? ProjectSettings.AgentSettings()
          agent.profile = nil
          settings.agent = agent
          if let saved = try? service.saveProject(
            request: SaveProjectSettingsRequest(workspacePath: ws.path, settings: settings)
          ) {
            projectCache[saved.workspacePath] = saved
            if saved.workspacePath == activeWorkspacePath {
              self.project = saved
            }
          }
        }
      }

      self.workspaces = service.listWorkspaces()
      if let refreshed = try? service.listProfiles() {
        self.profiles = refreshed
      }
      self.refreshActiveProfileIdentity()
      self.scheduleDerivedStateRefresh()
      self.refreshVMs()
    }

    func runningVMs(forWorkspacePath path: String) -> [VMInstanceSnapshot] {
      guard !path.isEmpty, let running = vmSnapshot?.running, !running.isEmpty else {
        return []
      }
      let targetStd = URL(fileURLWithPath: path).standardizedFileURL.path
      return running.filter { vm in
        !vm.workspacePath.isEmpty
          && URL(fileURLWithPath: vm.workspacePath).standardizedFileURL.path == targetStd
      }
    }

    func staleProfileChangedVM(forWorkspacePath path: String) -> VMInstanceSnapshot? {
      runningVMs(forWorkspacePath: path).first { $0.staleReason == .workspaceProfileChanged }
    }

    func updateProfileAgents(profileName: String, agentId: String? = nil) async {
      guard !updatingAgentProfiles.contains(profileName) else { return }
      let key = "\(profileName):\(agentId ?? "*")"
      updatingAgentProfiles.insert(profileName)
      updatingAgentKeys.insert(key)
      defer {
        updatingAgentProfiles.remove(profileName)
        updatingAgentKeys.remove(key)
      }

      let targetLabel = agentId ?? L("全部 AI 工具", "all AI tools")
      if let agentId {
        agentUpdateErrors.removeValue(forKey: "\(profileName):\(agentId)")
      } else {
        for id in UIService.supportedUpdateAgentOrder {
          agentUpdateErrors.removeValue(forKey: "\(profileName):\(id)")
        }
      }
      showToast(L("正在更新 \(profileName) 的 \(targetLabel)…", "Updating \(targetLabel) in \(profileName)…"))

      do {
        let response = try await service.updateProfileAgents(
          profileName: profileName,
          agentId: agentId
        )
        self.profiles = response.profiles
        let succeeded = response.results.filter(\.succeeded)
        let failed = response.results.filter { !$0.succeeded }

        for item in succeeded {
          agentUpdateErrors.removeValue(forKey: "\(profileName):\(item.agentId)")
        }
        for item in failed {
          agentUpdateErrors["\(profileName):\(item.agentId)"] =
            item.error ?? L("更新失败", "Update failed")
        }

        if failed.isEmpty {
          let details = succeeded.map { item -> String in
            if let ver = item.version, !ver.isEmpty {
              return "\(item.agentId) (\(ver))"
            }
            return item.agentId
          }.joined(separator: "、")
          showToast(L("\(profileName) 已更新：\(details)", "Updated \(profileName): \(details)"))
        } else {
          let failSummary = failed.map { item -> String in
            let reason = item.error ?? "failed"
            return "\(item.agentId): \(reason)"
          }.joined(separator: "; ")
          showToast(
            L("\(profileName) 更新失败：\(failSummary)", "Couldn't update \(profileName): \(failSummary)"),
            isError: true
          )
        }
      } catch let err as UIServiceError {
        if let agentId {
          agentUpdateErrors["\(profileName):\(agentId)"] = err.message
        } else {
          for id in UIService.supportedUpdateAgentOrder {
            agentUpdateErrors["\(profileName):\(id)"] = err.message
          }
        }
        showToast(err.message, isError: true)
      } catch {
        let msg = error.localizedDescription
        if let agentId {
          agentUpdateErrors["\(profileName):\(agentId)"] = msg
        }
        showToast(msg, isError: true)
      }
    }

    func probeProfileAgentVersions(profileName: String) async {
      guard !probingAgentProfiles.contains(profileName) else { return }
      probingAgentProfiles.insert(profileName)
      defer { probingAgentProfiles.remove(profileName) }
      async let latestFetch = service.fetchLatestAgentVersions()
      do {
        self.profiles = try await service.probeProfileAgentVersions(profileName: profileName)
        let latest = await latestFetch
        if !latest.isEmpty {
          self.latestAgentVersions.merge(latest) { _, new in new }
        }
        showToast(L("已检查更新", "Checked for updates"))
      } catch let err as UIServiceError {
        let latest = await latestFetch
        if !latest.isEmpty {
          self.latestAgentVersions.merge(latest) { _, new in new }
        }
        showToast(err.message, isError: true)
      } catch {
        _ = await latestFetch
        showToast(error.localizedDescription, isError: true)
      }
    }

    func fetchLatestAgentVersions(force: Bool = false) async {
      guard !isFetchingLatestAgentVersions else { return }
      if !force && !latestAgentVersions.isEmpty { return }
      isFetchingLatestAgentVersions = true
      defer { isFetchingLatestAgentVersions = false }
      let fetched = await service.fetchLatestAgentVersions()
      if !fetched.isEmpty {
        self.latestAgentVersions.merge(fetched) { _, new in new }
      }
    }

    func refreshAgentQuotas(profileName: String, force: Bool = false) async {
      let trimmed = profileName.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !trimmed.isEmpty else { return }
      guard !loadingQuotaProfiles.contains(trimmed) else { return }
      if !force, let existing = agentQuotasByProfile[trimmed], !existing.isEmpty {
        let newest = existing.values.map(\.fetchedAt).max() ?? .distantPast
        if Date().timeIntervalSince(newest) < 60 {
          return
        }
      }
      loadingQuotaProfiles.insert(trimmed)
      defer { loadingQuotaProfiles.remove(trimmed) }
      let fetched = await service.fetchProfileAgentQuotas(profileName: trimmed, force: force)
      if !fetched.isEmpty {
        self.agentQuotasByProfile[trimmed] = fetched
      }
    }

    func refreshBoundProfileQuotas(force: Bool = false) async {
      var seen = Set<String>()
      var ordered: [String] = []
      func appendUnique(_ raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, seen.insert(trimmed).inserted else { return }
        ordered.append(trimmed)
      }

      for ws in workspaces?.workspaces ?? [] {
        appendUnique(ws.profile)
      }
      let allProfileNames = (profiles?.profiles ?? []).map(\.name)
      if allProfileNames.isEmpty {
        appendUnique("default")
      } else {
        for name in allProfileNames {
          appendUnique(name)
        }
      }

      let targets = Array(ordered.prefix(8))
      let tasks = targets.map { name in
        Task {
          await self.refreshAgentQuotas(profileName: name, force: force)
        }
      }
      for task in tasks {
        await task.value
      }
    }

    func primaryQuotaSummary(
      forProfile profileName: String,
      preferredAgentId: String? = nil
    ) -> (remainingPercent: Int, windowLabel: String, resetsAt: Date?)? {
      let trimmed = profileName.trimmingCharacters(in: .whitespacesAndNewlines)
      let key = trimmed.isEmpty ? "default" : trimmed
      guard let map = agentQuotasByProfile[key] else { return nil }

      var candidateIds: [String] = []
      if let preferred = preferredAgentId?.trimmingCharacters(in: .whitespacesAndNewlines),
        !preferred.isEmpty
      {
        candidateIds.append(preferred)
      }
      for id in AgentQuotaService.supportedQuotaAgentIds where !candidateIds.contains(id) {
        candidateIds.append(id)
      }

      for agentId in candidateIds {
        guard let snapshot = map[agentId],
          snapshot.status == .ok,
          let win = snapshot.windows.min(by: { $0.remainingPercent < $1.remainingPercent })
        else {
          continue
        }
        return (Int(win.remainingPercent.rounded()), win.label, win.resetsAt)
      }
      return nil
    }

    func deleteImage(reference: String) async {
      do {
        self.images = try await service.deleteImage(reference: reference)
        showToast(L("已删除", "Removed"))
      } catch let err as UIServiceError {
        showToast(err.message, isError: true)
      } catch {
        showToast(error.localizedDescription, isError: true)
      }
    }

    func pruneUnusedImages(references: [String]) async {
      guard !references.isEmpty else { return }
      var removed = 0
      for ref in references {
        if let updated = try? await service.deleteImage(reference: ref) {
          self.images = updated
          removed += 1
        }
      }
      if removed > 0 {
        showToast(L("已删除 \(removed) 个镜像", "Images removed: \(removed)"))
      } else {
        showToast(L("没有删除任何镜像", "No images were removed"), isError: true)
      }
    }

    func refreshMonitor() {
      let ws = monitorWorkspaceFilter.isEmpty ? nil : monitorWorkspaceFilter
      let window = monitorWindow
      let svc = service
      monitorRefreshTask?.cancel()
      monitorRefreshTask = Task { [weak self] in
        let snapshot = await Task.detached(priority: .userInitiated) {
          svc.monitor(window: window, workspace: ws)
        }.value
        guard !Task.isCancelled, let self else { return }
        if self.monitorWindow == window && (self.monitorWorkspaceFilter.isEmpty ? nil : self.monitorWorkspaceFilter) == ws {
          self.monitorData = snapshot
          self.monitorActions = snapshot.actions
          if self.route == .routing && self.routingTab != .live {
            self.rebuildRoutingSnapshot()
          }
        }
      }
    }

    func refreshHostMCPTraces() {
      let ws = hostMCPTraceWorkspace.isEmpty ? nil : hostMCPTraceWorkspace
      let pack = hostMCPPackFilter.isEmpty ? nil : hostMCPPackFilter
      let status = hostMCPStatusFilter
      let rawSearch = hostMCPSearchText.trimmingCharacters(in: .whitespacesAndNewlines)
      let search = rawSearch.isEmpty ? nil : rawSearch
      let query = HostMCPTraceQuery(
        workspacePath: ws,
        pack: pack,
        status: status,
        searchText: search,
        limit: 250
      )
      hostMCPTracesRefreshTask?.cancel()
      hostMCPTracesRefreshTask = Task { [weak self] in
        let fresh = await Task.detached(priority: .userInitiated) {
          HostMCPTraceStore.shared.loadTraces(query)
        }.value
        guard !Task.isCancelled, let self else { return }
        let currentWs = self.hostMCPTraceWorkspace.isEmpty ? nil : self.hostMCPTraceWorkspace
        let currentPack = self.hostMCPPackFilter.isEmpty ? nil : self.hostMCPPackFilter
        let currentSearchRaw = self.hostMCPSearchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let currentSearch = currentSearchRaw.isEmpty ? nil : currentSearchRaw
        guard currentWs == ws
          && currentPack == pack
          && self.hostMCPStatusFilter == status
          && currentSearch == search
        else { return }

        if self.hostMCPTraces != fresh {
          self.hostMCPTraces = fresh
        }
        if let selected = self.selectedHostMCPTraceId {
          if !fresh.contains(where: { $0.id == selected }) {
            self.selectedHostMCPTraceId = fresh.first?.id
          }
        } else {
          self.selectedHostMCPTraceId = fresh.first?.id
        }
      }
    }

    func clearHostMCPTraces() {
      let ws = hostMCPTraceWorkspace.isEmpty ? nil : hostMCPTraceWorkspace
      Task { [weak self] in
        await Task.detached(priority: .userInitiated) {
          HostMCPTraceStore.shared.clearTraces(workspacePath: ws)
        }.value
        guard let self else { return }
        self.selectedHostMCPTraceId = nil
        self.refreshHostMCPTraces()
        self.showToast(self.L("已清空", "Activity cleared"))
      }
    }

    func setHostMCPTracesAutoRefresh(_ active: Bool) {
      hostMCPTracesAutoRefreshTask?.cancel()
      hostMCPTracesAutoRefreshTask = nil
      guard active else { return }
      refreshHostMCPTraces()
      hostMCPTracesAutoRefreshTask = Task { [weak self] in
        while !Task.isCancelled {
          try? await Task.sleep(for: .milliseconds(2500))
          guard !Task.isCancelled, let self else { break }
          guard (self.isMainWindowVisible || self.isPopoverVisible)
            && self.isViewingHostMCPTraces
          else { break }
          self.refreshHostMCPTraces()
        }
      }
    }

    func setMonitorEventsAutoRefresh(_ active: Bool) {
      monitorActionsAutoRefreshTask?.cancel()
      monitorActionsAutoRefreshTask = nil
      guard active else { return }
      monitorActionsAutoRefreshTask = Task { [weak self] in
        while !Task.isCancelled {
          try? await Task.sleep(for: .seconds(3))
          guard !Task.isCancelled, let self else { break }
          guard (self.isMainWindowVisible || self.isPopoverVisible)
            && self.route == .monitor
            && self.monitorTab == .feed
          else { break }
          await self.refreshMonitorActionsIncremental()
        }
      }
    }

    func refreshMonitorActionsIncremental() async {
      let ws = monitorWorkspaceFilter.isEmpty ? nil : monitorWorkspaceFilter
      let window = monitorWindow
      let svc = service
      let fresh = await Task.detached(priority: .utility) {
        svc.monitorActions(window: window, workspace: ws)
      }.value
      guard !Task.isCancelled else { return }
      if self.monitorWindow == window
        && (self.monitorWorkspaceFilter.isEmpty ? nil : self.monitorWorkspaceFilter) == ws
        && self.monitorActions != fresh
      {
        self.monitorActions = fresh
      }
    }

    func clearMonitorLogs() {
      let svc = service
      Task { [weak self] in
        await Task.detached(priority: .userInitiated) {
          _ = svc.clearMonitorLogs()
        }.value
        guard let self else { return }
        self.refreshMonitor()
        self.showToast(self.L("已清空", "Logs cleared"))
      }
    }

    func setOTelMark(id: String, tag: String?, note: String? = nil) {
      service.setOTelMark(id: id, tag: tag, note: note)
      refreshMonitor()
    }

    func stopSession(sessionId: String) {
      let count = service.stopSessions(sessionId: sessionId)
      if count > 0 {
        showToast(L("正在停止", "Stopping"))
        Task {
          try? await Task.sleep(for: .milliseconds(700))
          await refreshAll()
        }
      } else {
        showToast(L("已停止", "Already stopped"))
        refreshMonitor()
      }
    }

    func stopWorkspaceSessions(workspacePath: String) {
      let count = service.stopSessions(workspacePath: workspacePath)
      if count > 0 {
        showToast(L("正在停止 \(count) 个会话", "Stopping \(count) session(s)"))
        Task {
          try? await Task.sleep(for: .milliseconds(700))
          await refreshAll()
        }
      } else {
        showToast(L("没有运行中的会话", "No active session"))
        Task { await refreshAll() }
      }
    }

    func exportMonitorAudit() async {
      guard let snapshot = monitorData else {
        showToast(L("没有可导出的数据", "Nothing to export"), isError: true)
        return
      }
      let panel = NSSavePanel()
      panel.nameFieldStringValue = "agentc-audit-\(monitorWindow).json"
      panel.canCreateDirectories = true
      let response: NSApplication.ModalResponse
      if let window = NSApp.keyWindow ?? NSApp.mainWindow {
        response = await panel.beginSheetModal(for: window)
      } else {
        response = panel.runModal()
      }
      guard response == .OK, let destURL = panel.url else { return }
      do {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        var data = try encoder.encode(snapshot)
        data.append(0x0A)
        try data.write(to: destURL, options: .atomic)
        showToast(L("已导出 \(destURL.lastPathComponent)", "Exported \(destURL.lastPathComponent)"))
      } catch {
        showToast(error.localizedDescription, isError: true)
      }
    }

    func refreshVMs() {
      let svc = service
      vmRefreshTask?.cancel()
      vmRefreshTask = Task { [weak self] in
        let snap = await Task.detached(priority: .userInitiated) {
          svc.listVMSnapshots()
        }.value
        guard !Task.isCancelled, let self else { return }
        self.vmSnapshot = snap
        let liveIDs = Set(snap.running.map(\.sessionId))
        self.stoppingSessionIDs.formIntersection(liveIDs)
      }
    }

    func stopVM(sessionId: String, force: Bool = false) {
      stoppingSessionIDs.insert(sessionId)
      let count = service.stopSessions(sessionId: sessionId, force: force)
      if count > 0 {
        showToast(
          force
            ? L("正在强制停止", "Force stopping")
            : L("正在停止", "Stopping")
        )
        Task { [weak self] in
          try? await Task.sleep(for: .milliseconds(700))
          guard let self else { return }
          self.refreshVMs()
          self.workspaces = self.service.listWorkspaces()
          if self.route == .monitor { self.refreshMonitor() }
        }
      } else {
        stoppingSessionIDs.remove(sessionId)
        showToast(L("已停止", "Already stopped"))
        refreshVMs()
      }
    }

    func stopAllVMs() {
      let count = service.stopSessions()
      if count > 0 {
        showToast(L("正在停止 \(count) 个会话", "Stopping \(count) session(s)"))
        Task { [weak self] in
          try? await Task.sleep(for: .milliseconds(800))
          guard let self else { return }
          self.refreshVMs()
          self.workspaces = self.service.listWorkspaces()
          if self.route == .monitor { self.refreshMonitor() }
        }
      } else {
        showToast(L("没有运行中的会话", "No active session"))
        refreshVMs()
      }
    }

    func restartVM(_ vm: VMInstanceSnapshot) async {
      guard !restartingSessionIDs.contains(vm.sessionId) else { return }
      restartingSessionIDs.insert(vm.sessionId)
      defer { restartingSessionIDs.remove(vm.sessionId) }

      if vm.isRunning {
        _ = service.stopSessions(sessionId: vm.sessionId)
        for _ in 0..<16 {
          if !TelemetryStore.isProcessAlive(pid: vm.pid) {
            break
          }
          try? await Task.sleep(for: .milliseconds(250))
        }
      }

      let agentArg: String? = vm.mode == .sh ? nil : vm.primaryAgent
      await launch(workspacePath: vm.workspacePath, mode: vm.mode.rawValue, agentId: agentArg)
      try? await Task.sleep(for: .milliseconds(450))
      refreshVMs()
    }

    func inspectVMRouting(_ vm: VMInstanceSnapshot) {
      routingWorkspacePath = vm.workspacePath
      selectedRoutingProfile = vm.profile
      openRouting(.live)
    }

    private var isLiveFlowUIActive: Bool {
      ((isMainWindowVisible && route == .routing && routingTab == .live) || isMenuBarLiveRoutingVisible)
    }

    func setMenuBarLiveRoutingVisible(_ visible: Bool) {
      guard isMenuBarLiveRoutingVisible != visible else { return }
      isMenuBarLiveRoutingVisible = visible
      if visible {
        syncLiveFlowSnapshot()
      } else if !isLiveFlowUIActive {
        liveFlowReturnCleanupTask?.cancel()
        liveFlowReturnCleanupTask = nil
      }
    }

    func startLiveFlowServer() {
      guard liveFlowServer == nil else { return }
      let server = LiveFlowServer { [weak self] event in
        guard let self else { return }
        self.liveFlowBuffer.withLock { store in
          store.ingest(event)
        }
        let shouldSchedule = self.liveFlowSyncScheduled.withLock { scheduled -> Bool in
          if scheduled { return false }
          scheduled = true
          return true
        }
        guard shouldSchedule else { return }
        Task { @MainActor [weak self] in
          try? await Task.sleep(for: .milliseconds(65))
          guard let self else { return }
          self.liveFlowSyncScheduled.withLock { $0 = false }
          guard !self.liveFlowPaused, !self.isLiveReplaying, self.isLiveFlowUIActive
          else { return }
          self.syncLiveFlowSnapshot()
        }
      }
      do {
        try server.start()
        liveFlowServer = server
        liveFlowSocketReady = true
      } catch {
        liveFlowSocketReady = false
      }
    }

    func syncLiveFlowSnapshot() {
      let runningVMs = vmSnapshot?.running ?? []
      let filter = liveFlowChannelFilter
      let mainRoutingActive = (route == .routing && routingTab == .live)
      let wsFilter = mainRoutingActive ? routingWorkspacePath : ""
      let pinned = pinnedLiveFlowID
      let now = Date()
      let snap = liveFlowBuffer.withLock { store -> LiveFlowStageSnapshot in
        store.expireStaleActiveFlows(now: now)
        return store.buildSnapshot(
          channelFilter: filter,
          workspaceFilter: wsFilter,
          pinnedID: pinned,
          runningVMs: runningVMs,
          now: now
        )
      }
      liveFlowSnapshot = snap

      liveFlowReturnCleanupTask?.cancel()
      if snap.activeCount == 0 && !snap.animatingRecords.isEmpty && !isLiveReplaying
        && isLiveFlowUIActive
      {
        liveFlowReturnCleanupTask = Task { [weak self] in
          try? await Task.sleep(for: .milliseconds(1550))
          guard let self, !Task.isCancelled, !self.isLiveReplaying, self.isLiveFlowUIActive
          else { return }
          self.syncLiveFlowSnapshot()
        }
      }
    }

    func setLiveFlowChannelFilter(_ filter: LiveFlowChannelFilter) {
      liveFlowChannelFilter = filter
      if !isLiveReplaying {
        syncLiveFlowSnapshot()
      }
    }

    func toggleLiveFlowPause() {
      liveFlowPaused.toggle()
      if !liveFlowPaused {
        syncLiveFlowSnapshot()
      }
    }

    func clearLiveFlows() {
      stopLiveReplay()
      pinnedLiveFlowID = nil
      liveFlowBuffer.withLock { $0.clear() }
      syncLiveFlowSnapshot()
    }

    func startLiveReplay(from singleRecord: LiveFlowRecord?) {
      stopLiveReplay()
      let sourceRecords: [LiveFlowRecord]
      if let singleRecord {
        sourceRecords = [singleRecord]
      } else {
        sourceRecords = Array(liveFlowSnapshot.records.filter { !$0.isActive }.prefix(20))
      }
      guard let plan = LiveFlowReplayPlan.build(from: sourceRecords) else { return }
      liveReplayPlan = plan
      liveReplayVirtualTime = 0
      isLiveReplaying = true
      pinnedLiveFlowID = nil
      applyReplayFrame(at: 0)

      liveReplayTask = Task { [weak self] in
        var lastTick = Date()
        while !Task.isCancelled {
          try? await Task.sleep(for: .milliseconds(80))
          guard let self, !Task.isCancelled, self.isLiveReplaying, let plan = self.liveReplayPlan else {
            return
          }
          let now = Date()
          let dt = min(0.35, now.timeIntervalSince(lastTick)) * self.liveReplaySpeed
          lastTick = now
          let nextV = self.liveReplayVirtualTime + dt
          if nextV >= plan.totalVirtualDuration {
            self.stopLiveReplay()
            return
          }
          self.liveReplayVirtualTime = nextV
          self.applyReplayFrame(at: nextV)
        }
      }
    }

    func seekLiveReplay(fraction: Double) {
      guard isLiveReplaying, let plan = liveReplayPlan else { return }
      let v = max(0, min(1, fraction)) * plan.totalVirtualDuration
      liveReplayVirtualTime = v
      applyReplayFrame(at: v)
    }

    func cycleLiveReplaySpeed() {
      if liveReplaySpeed < 1.5 {
        liveReplaySpeed = 2.0
      } else if liveReplaySpeed < 3.0 {
        liveReplaySpeed = 4.0
      } else {
        liveReplaySpeed = 1.0
      }
    }

    func stopLiveReplay() {
      liveReplayTask?.cancel()
      liveReplayTask = nil
      guard isLiveReplaying || liveReplayPlan != nil else { return }
      isLiveReplaying = false
      liveReplayPlan = nil
      liveReplayVirtualTime = 0
      syncLiveFlowSnapshot()
    }

    private func applyReplayFrame(at v: TimeInterval) {
      guard let plan = liveReplayPlan else { return }
      let now = Date()
      let ghosts = plan.ghostRecords(at: v, now: now)
      let runningVMs = vmSnapshot?.running ?? []
      let snap = liveFlowBuffer.withLock { store in
        store.buildSnapshot(
          channelFilter: .all,
          workspaceFilter: "",
          pinnedID: nil,
          runningVMs: runningVMs,
          overrideRecords: ghosts,
          now: now
        )
      }
      liveFlowSnapshot = snap
    }

    private func startVMPolling() {
      guard vmPollTask == nil else { return }
      refreshVMs()
      vmPollTask = Task { [weak self] in
        while !Task.isCancelled {
          try? await Task.sleep(for: .seconds(3))
          guard let self, !Task.isCancelled else { return }
          guard self.isMainWindowVisible || self.isPopoverVisible else { continue }
          self.refreshVMs()
        }
      }
    }

    private func stopVMPolling() {
      vmPollTask?.cancel()
      vmPollTask = nil
    }

    private func startMonitorPolling() {
      guard monitorTask == nil else { return }
      refreshMonitor()
      monitorTask = Task { [weak self] in
        while !Task.isCancelled {
          try? await Task.sleep(for: .seconds(5))
          guard let self, !Task.isCancelled else { return }
          guard self.isMainWindowVisible || self.isPopoverVisible else { continue }
          self.refreshMonitor()
        }
      }
    }

    private func stopMonitorPolling() {
      monitorTask?.cancel()
      monitorTask = nil
    }

    func revealPath(_ path: String) {
      Task {
        do {
          _ = try await service.reveal(path: path)
        } catch let err as UIServiceError {
          showToast(err.message, isError: true)
        } catch {
          showToast(error.localizedDescription, isError: true)
        }
      }
    }

    func copyText(_ text: String, toastMessage: String? = nil) {
      NSPasteboard.general.clearContents()
      NSPasteboard.general.setString(text, forType: .string)
      showToast(toastMessage ?? L("已复制", "Copied"))
    }

    func shortenPath(_ path: String) -> String {
      let home = FileManager.default.homeDirectoryForCurrentUser.path
      if path == home { return "~" }
      if path.hasPrefix(home + "/") {
        return "~" + path.dropFirst(home.count)
      }
      return path
    }
  }
#endif
