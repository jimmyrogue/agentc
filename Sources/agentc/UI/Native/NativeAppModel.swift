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
    case feed
    case hostMCP
    case diagnostics
    var id: String { rawValue }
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

  enum NativeInspectorTab: String, CaseIterable, Identifiable, Hashable {
    case config
    case files
    case json
    var id: String { rawValue }
  }

  enum NativePreferencesTab: String, CaseIterable, Identifiable, Hashable {
    case general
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
    var isInspectorPresented: Bool = false
    var showOverviewDialog: Bool = false
    var isShowingWorkspaceDetailDialog: Bool = false
    var inspectedWorkspacePath: String? = nil
    var didDismissWorkspaceInspectorSelection: Bool = false
    var inspectorTab: NativeInspectorTab = .config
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
    }

    func L(_ zh: String, _ en: String) -> String {
      isChinese ? zh : en
    }

    func inspectWorkspace(
      _ workspacePath: String?,
      tab: NativeInspectorTab? = nil,
      presentInspector: Bool = true
    ) {
      didDismissWorkspaceInspectorSelection = (workspacePath == nil)
      inspectedWorkspacePath = workspacePath
      if let tab {
        inspectorTab = tab
      }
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
      showToast(L("已清空扩展活动记录", "Cleared extension activity logs"))
    }

    func saveExtensionsConfig(_ config: ClaudeExtensionsConfig, showToast: Bool = true) {
      let normalized = config.normalized()
      do {
        try ClaudeExtensionsStore.save(normalized)
        extensionsConfig = ClaudeExtensionsStore.load()
        if showToast {
          self.showToast(L("扩展配置已保存", "Extension settings saved"))
        }
      } catch {
        self.showToast(
          L("保存扩展配置失败：\(error.localizedDescription)", "Failed to save extension settings: \(error.localizedDescription)"),
          isError: true
        )
      }
    }

    func sendTestExtensionNotification() {
      let playSound = extensionsConfig.notifications.playSound
      let title = L("通知已就绪", "Notifications Ready")
      let subtitle = L("Claude 扩展", "Claude Extensions")
      let body = L("长任务完成或等待确认时，将通过 agentc 提醒你。", "You will be notified here when a long Claude turn completes or needs input.")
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
      showToast(L("已发送测试通知", "Test notification sent"))
    }

    func saveTranslatorConfig(_ config: TranslatorConfig, showToast: Bool = true) {
      let normalized = config.normalized()
      do {
        try TranslatorStore.save(normalized)
        translatorConfig = TranslatorStore.load()
        if showToast {
          self.showToast(L("翻译配置已保存", "Translator settings saved"))
        }
      } catch {
        self.showToast(
          L("保存翻译配置失败：\(error.localizedDescription)", "Failed to save translator settings: \(error.localizedDescription)"),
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
        showToast(L("翻译接口测试通过（\(result.latencyMs)ms）", "Translator test passed (\(result.latencyMs)ms)"))
      } else {
        showToast(
          result.error ?? L("翻译接口测试失败", "Translator test failed"),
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
      await refreshAll(showFeedback: false)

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
      (route == .monitor && monitorTab == .hostMCP)
        || (route == .hostMCP && hostMCPTab == .traces)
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
      guard updatePollTask == nil else { return }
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
      isCheckingUpdate = true
      updateError = nil
      defer { isCheckingUpdate = false }

      do {
        if let manifest = try await AppUpdater.checkForUpdate() {
          availableUpdate = manifest
          if manual {
            dismissedUpdateVersion = nil
          }
        } else {
          availableUpdate = nil
          if manual {
            showToast(L("当前已是最新版本", "You're up to date"))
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
        return L("下载中 \(pct)%...", "Downloading \(pct)%...")
      case "verifying":
        return L("校验签名与哈希...", "Verifying checksum...")
      case "extracting":
        return L("正在解压...", "Extracting...")
      case "installing":
        return L("正在安装并重启...", "Installing & relaunching...")
      case "done":
        return L("正在重启...", "Relaunching...")
      default:
        return L("准备更新...", "Preparing update...")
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
      showToast(L("已清空申请记录", "Cleared request history"))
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
        showToast(L("已将 \(entry.command) 设为永久允许", "Permanently allowed \(entry.command)"))
      } catch {
        showToast(L("保存失败：\(error.localizedDescription)", "Failed to save: \(error.localizedDescription)"), isError: true)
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
          L("写入授权结果失败：\(error.localizedDescription)", "Failed to submit approval: \(error.localizedDescription)"),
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

    func refreshAll(showFeedback: Bool = false) async {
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
      if showFeedback {
        showToast(L("已刷新状态", "Refreshed"))
      }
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
      showToast(L("已为账号方案「\(name)」生成新设备指纹", "Reset device identity for \(name)"))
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
              "高危地区警告：当前代理出口位于 \(routeCC)，不在 Anthropic 支持地区名单内，请切换海外节点。",
              "Unsupported region: current proxy exits in \(routeCC), which is not supported by Anthropic."
            )
          )
        }

        if let boundCC = activeProfileIdentity?.boundCountryCode?.uppercased(), !boundCC.isEmpty,
          let routeCC = routeGeo?.countryCode?.uppercased(), !routeCC.isEmpty,
          boundCC != routeCC
        {
          warnings.append(
            L(
              "跨区提醒：账号方案「\(activeProfileName)」历史绑定地区为 \(boundCC)，当前出口为 \(routeCC)，建议切回同区节点或新建独立账号。",
              "Region mismatch: Profile '\(activeProfileName)' is bound to \(boundCC), while current route exits in \(routeCC)."
            )
          )
        }

        if let explicitTZ = project?.settings.agent?.timezone, !explicitTZ.isEmpty,
          let routeTZ = routeGeo?.timezone, !routeTZ.isEmpty,
          explicitTZ != routeTZ
        {
          warnings.append(
            L(
              "时区不一致：手动时区为 \(explicitTZ)，当前线路时区为 \(routeTZ)。",
              "Timezone mismatch: manual TZ (\(explicitTZ)) differs from route TZ (\(routeTZ))."
            )
          )
        }
      } else if !hasCustomSocks,
        let boundCC = activeProfileIdentity?.boundCountryCode?.uppercased(),
        !boundCC.isEmpty
      {
        warnings.append(
          L(
            "账号方案「\(activeProfileName)」已绑定地区 \(boundCC)，当前未开启代理，启动将被保护拦截。",
            "Profile '\(activeProfileName)' is bound to \(boundCC) while proxy is off. Launch guard is active."
          )
        )
      }

      if hasAbsoluteWorktree {
        warnings.append(
          L(
            "Worktree 宿主机路径暴露：当前目录 .git 指向绝对宿主机路径，建议运行 git worktree repair --relative-paths。",
            "Worktree host path exposure: .git points to an absolute host path. Run git worktree repair --relative-paths."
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
          "账号方案「\(profName)」已绑定地区 \(boundCC)，未开启代理已拦截启动，防止本机 IP 直连。",
          "Launch blocked: profile '\(profName)' is bound to \(boundCC). Enable proxy to prevent direct host IP exposure."
        )
      }

      guard proj?.settings.agent?.strictRegionGuard == true else { return nil }
      if !proxyEnabled && !hasCustomSocks {
        return L("已开启启动保护：请先开启网络代理或配置 SOCKS5。", "Launch blocked: enable Network Proxy or configure SOCKS5 first.")
      }
      if proxyEnabled, (effectiveRouteNodeName(for: identity) ?? "").isEmpty {
        return L("已开启启动保护：当前未选择可用代理节点。", "Launch blocked: no proxy node selected.")
      }
      if proxyEnabled {
        let routeGeo = effectiveRouteGeo(for: identity)
        guard let routeCC = routeGeo?.countryCode?.uppercased(), !routeCC.isEmpty else {
          return L(
            "已开启启动保护：当前线路尚未探测出口地区，请先在「网络与路由」检测连通性。",
            "Launch blocked: exit region not yet verified. Run a connectivity check in Network first."
          )
        }
        if ProxySidecar.unsupportedRegionCodes.contains(routeCC) {
          return L("已拦截启动：当前出口地区 \(routeCC) 不在支持名单内，请先切换节点。", "Launch blocked: exit region \(routeCC) is unsupported.")
        }
        if let boundCC = identity.boundCountryCode?.uppercased(), !boundCC.isEmpty, boundCC != routeCC {
          return L(
            "已拦截启动：账号方案「\(profName)」绑定地区为 \(boundCC)，与当前出口 \(routeCC) 不一致。",
            "Launch blocked: profile '\(profName)' is bound to \(boundCC), current exit is \(routeCC)."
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
        showToast(L("已创建体验沙箱 ~/agentc-playground", "Created playground ~/agentc-playground"))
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
        showToast(L("项目外观已更新", "Workspace appearance updated"))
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
            "首次运行环境正在自动准备中，完成后即可启动",
            "Runtime is preparing automatically. Ready to launch shortly."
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
          copyText(res.command, toastMessage: L("已复制启动命令", "Copied launch command"))
        } else {
          let agentName = KnownAgentDescriptor.descriptor(for: agentId ?? "claude").name
          showToast(
            mode == "sh"
              ? L("已打开容器 Shell", "Opened container shell")
              : L("已启动 \(agentName)", "Launched \(agentName)")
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
      case "bootstrap": return L("引导组件", "Bootstrap")
      case "presets": return L("预设脚本", "Presets")
      case "kernel": return L("Linux 内核", "Linux Kernel")
      case "image": return L("基础镜像", "Base Image")
      default: return id
      }
    }

    func prepareSetup() async {
      isPreparingSetup = true
      self.setupStatus = await service.startSetupPrepare()
      startSetupPolling()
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
        showToast(L("已安装 agentc 命令行链接", "Linked agentc CLI"))
      } else {
        showToast(L("CLI 链接失败，请检查 ~/.local/bin 权限", "Failed to link CLI in ~/.local/bin"), isError: true)
      }
    }

    func addCLIToShellProfile() {
      do {
        cliStatus = try service.addCLIToShellProfile()
        showToast(L("已将 ~/.local/bin 写入 Shell 配置，重开终端生效", "Added ~/.local/bin to shell profile"))
      } catch {
        showToast(error.localizedDescription, isError: true)
      }
    }

    func setLaunchAtLogin(_ enabled: Bool) {
      do {
        launchAtLogin = try service.setLaunchAtLogin(enabled)
        if launchAtLogin?.requiresApproval == true {
          showToast(L("请在系统设置中批准 agentc 登录项", "Approve agentc in System Settings Login Items"))
        } else {
          showToast(enabled ? L("已开启开机自启", "Launch at Login enabled") : L("已关闭开机自启", "Launch at Login disabled"))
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
            await self.refreshAll(showFeedback: false)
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
        showToast(L("代理配置已保存", "Proxy settings saved"))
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
        showToast(L("已导入 \(updated.nodes.count) 个节点并开启全局代理", "Imported \(updated.nodes.count) node(s)"))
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
          showToast(L("已导入 \(updated.nodes.count) 个节点并开启全局代理", "Imported \(updated.nodes.count) node(s)"))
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
        showToast(L("代理连通正常 · 出口 \(res.exitIP ?? "-")", "Proxy OK · Exit \(res.exitIP ?? "-")"))
      } else {
        showToast(res.error ?? L("代理测试失败", "Proxy test failed"), isError: true)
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
        showToast(res.error ?? L("线路环境检测失败", "Route detection failed"), isError: true)
      }
      return res
    }

    func updateConfigsRepo() async {
      isUpdatingConfigs = true
      defer { isUpdatingConfigs = false }
      do {
        self.configs = try await service.updateConfigs()
        showToast(L("预设仓库已更新", "Presets updated"))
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
            "已打开「\(profileName)」专属浏览器",
            "Opened dedicated browser for '\(profileName)'"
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

    func launchProfileLoginTerminal(profileName: String, agentId: String) async {
      do {
        let res = try await service.launchProfileLoginTerminal(
          profileName: profileName,
          agentId: agentId,
          terminal: terminals?.selectedTerminal
        )
        if res.copyOnly {
          copyText(res.command, toastMessage: L("已复制登录命令", "Copied sign-in command"))
        } else {
          showToast(
            L(
              "已在终端打开登录窗口，登录完成后会自动识别",
              "Opened terminal for sign-in"
            )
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
          ? L("已切换至账号「\(displayProfile)」", "Switched to profile '\(displayProfile)'")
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

      let targetLabel = agentId ?? L("全部已装 Agent", "installed agents")
      if let agentId {
        agentUpdateErrors.removeValue(forKey: "\(profileName):\(agentId)")
      } else {
        for id in UIService.supportedUpdateAgentOrder {
          agentUpdateErrors.removeValue(forKey: "\(profileName):\(id)")
        }
      }
      showToast(L("正在更新「\(profileName)」的 \(targetLabel)…", "Updating \(targetLabel) in '\(profileName)'…"))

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
            item.error ?? L("更新失败（未返回错误详情）", "Update failed (no error details)")
        }

        if failed.isEmpty {
          let details = succeeded.map { item -> String in
            if let ver = item.version, !ver.isEmpty {
              return "\(item.agentId) (\(ver))"
            }
            return item.agentId
          }.joined(separator: "、")
          showToast(L("已更新「\(profileName)」：\(details)", "Updated '\(profileName)': \(details)"))
        } else {
          let failSummary = failed.map { item -> String in
            let reason = item.error ?? "failed"
            return "\(item.agentId): \(reason)"
          }.joined(separator: "; ")
          showToast(
            L("「\(profileName)」更新失败：\(failSummary)", "Update failed in '\(profileName)': \(failSummary)"),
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
        showToast(L("已刷新「\(profileName)」的当前与最新版本", "Refreshed current and latest agent versions for '\(profileName)'"))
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
        showToast(L("已删除镜像", "Deleted image"))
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
        showToast(L("已清理 \(removed) 个未使用镜像", "Pruned \(removed) unused image(s)"))
      } else {
        showToast(L("没有可清理的镜像", "No images were removed"), isError: true)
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
      refreshHostMCPTraces()
    }

    private func monitorWindowSinceDate(_ window: String) -> Date? {
      switch window {
      case "24h":
        return Date().addingTimeInterval(-24 * 3600)
      case "7d":
        return Date().addingTimeInterval(-7 * 24 * 3600)
      default:
        return nil
      }
    }

    func refreshHostMCPTraces() {
      let ws = monitorWorkspaceFilter.isEmpty ? nil : monitorWorkspaceFilter
      let window = monitorWindow
      let since = monitorWindowSinceDate(window)
      let pack = hostMCPPackFilter.isEmpty ? nil : hostMCPPackFilter
      let status = hostMCPStatusFilter
      let rawSearch = hostMCPSearchText.trimmingCharacters(in: .whitespacesAndNewlines)
      let search = rawSearch.isEmpty ? nil : rawSearch
      let query = HostMCPTraceQuery(
        workspacePath: ws,
        pack: pack,
        status: status,
        searchText: search,
        since: since,
        limit: 250
      )
      hostMCPTracesRefreshTask?.cancel()
      hostMCPTracesRefreshTask = Task { [weak self] in
        let fresh = await Task.detached(priority: .userInitiated) {
          HostMCPTraceStore.shared.loadTraces(query)
        }.value
        guard !Task.isCancelled, let self else { return }
        let currentWs = self.monitorWorkspaceFilter.isEmpty ? nil : self.monitorWorkspaceFilter
        let currentPack = self.hostMCPPackFilter.isEmpty ? nil : self.hostMCPPackFilter
        let currentSearchRaw = self.hostMCPSearchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let currentSearch = currentSearchRaw.isEmpty ? nil : currentSearchRaw
        guard self.monitorWindow == window
          && currentWs == ws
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
      let ws = monitorWorkspaceFilter.isEmpty ? nil : monitorWorkspaceFilter
      Task { [weak self] in
        await Task.detached(priority: .userInitiated) {
          HostMCPTraceStore.shared.clearTraces(workspacePath: ws)
        }.value
        guard let self else { return }
        self.selectedHostMCPTraceId = nil
        self.refreshHostMCPTraces()
        self.showToast(self.L("已清空宿主机 MCP 调用记录", "Host MCP traces cleared"))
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
          HostMCPTraceStore.shared.clearTraces(workspacePath: nil)
        }.value
        guard let self else { return }
        self.selectedHostMCPTraceId = nil
        self.refreshMonitor()
        self.showToast(self.L("已清空统计日志", "Monitor logs cleared"))
      }
    }

    func setOTelMark(id: String, tag: String?, note: String? = nil) {
      service.setOTelMark(id: id, tag: tag, note: note)
      refreshMonitor()
    }

    func stopSession(sessionId: String) {
      let count = service.stopSessions(sessionId: sessionId)
      if count > 0 {
        showToast(L("已发送停止信号", "Sent stop signal"))
        Task {
          try? await Task.sleep(for: .milliseconds(700))
          await refreshAll(showFeedback: false)
        }
      } else {
        showToast(L("该会话已退出", "Session already exited"))
        refreshMonitor()
      }
    }

    func stopWorkspaceSessions(workspacePath: String) {
      let count = service.stopSessions(workspacePath: workspacePath)
      if count > 0 {
        showToast(L("已停止 \(count) 个虚拟机会话", "Stopped \(count) VM session(s)"))
        Task {
          try? await Task.sleep(for: .milliseconds(700))
          await refreshAll(showFeedback: false)
        }
      } else {
        showToast(L("没有正在运行的会话", "No running sessions"))
        Task { await refreshAll(showFeedback: false) }
      }
    }

    func exportMonitorAudit() async {
      guard let snapshot = monitorData else {
        showToast(L("暂无可导出的监控数据", "No monitor data to export"), isError: true)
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
        showToast(L("已导出审计日志至 \(destURL.lastPathComponent)", "Exported \(destURL.lastPathComponent)"))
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
            ? L("已发送强制终止信号", "Sent force kill signal")
            : L("已发送停止信号", "Sent stop signal")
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
        showToast(L("该虚拟机已退出", "VM already exited"))
        refreshVMs()
      }
    }

    func stopAllVMs() {
      let count = service.stopSessions()
      if count > 0 {
        showToast(L("已发送停止信号（\(count) 台虚拟机）", "Sent stop signal to \(count) VM(s)"))
        Task { [weak self] in
          try? await Task.sleep(for: .milliseconds(800))
          guard let self else { return }
          self.refreshVMs()
          self.workspaces = self.service.listWorkspaces()
          if self.route == .monitor { self.refreshMonitor() }
        }
      } else {
        showToast(L("当前没有运行中的虚拟机", "No running VMs"))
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
