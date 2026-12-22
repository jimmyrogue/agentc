import AgentIsolation
import Foundation
import Testing

#if os(macOS) && canImport(AppKit) && canImport(SwiftUI)
  import AppKit
  import SwiftUI
  @testable import agentc

  @Suite("First-Run Onboarding, Account Wizard & Workspace-VM Profile Switching")
  struct OnboardingAndAccountFlowTests {

    @Test("All 11 onboarding illustrations load non-nil NSImages with valid Retina dimensions")
    @MainActor
    func allOnboardingIllustrationsLoad() {
      #expect(OnboardingIllustration.allCases.count == 11)
      for item in OnboardingIllustration.allCases {
        let image = OnboardingIllustration.nsImage(for: item)
        #expect(image != nil, "Missing illustration for \(item.rawValue)")
        if let image {
          #expect(image.size.width > 100)
          #expect(image.size.height > 80)
        }
      }
    }

    @Test("FirstRunOnboardingState steps through all 5 screens in proxy-before-VM order")
    func firstRunStateProgression() {
      var state = FirstRunOnboardingState()
      #expect(state.step == .welcome)
      #expect(!state.canGoBack)
      #expect(abs(state.progressFraction - 0.2) < 0.001)
      #expect(state.illustration == .firstWelcome)

      state.advance()
      #expect(state.step == .proxy)
      #expect(state.canGoBack)
      #expect(state.illustration == .firstProxy)

      state.selectProxyChoice(.manual)
      #expect(state.showManualInput)
      state.selectProxyChoice(.detected("/Users/test/clash.yaml"))
      #expect(!state.showManualInput)

      state.advance()
      #expect(state.step == .vm)
      #expect(state.illustration == .firstVM)

      state.advance()
      #expect(state.step == .folder)
      #expect(state.illustration == .firstFolder)

      state.advance()
      #expect(state.step == .ready)
      #expect(abs(state.progressFraction - 1.0) < 0.001)
      #expect(state.illustration == .firstReady)

      state.goBack()
      #expect(state.step == .folder)
    }

    @Test("AccountOnboardingWizardState dynamically trims steps by user intent and generates clean slugs")
    func accountWizardBranchingAndSlugs() {
      var reg = AccountOnboardingWizardState()
      reg.selectIntent(.registerNew)
      #expect(reg.steps == [.start, .tools, .net, .browser, .install, .workspace])
      #expect(reg.steps.count == 6)

      var existing = AccountOnboardingWizardState()
      existing.selectIntent(.signInExisting)
      #expect(existing.steps == [.start, .tools, .net, .install, .workspace])
      #expect(existing.steps.count == 5)

      var slot = AccountOnboardingWizardState()
      slot.selectIntent(.emptySlot)
      #expect(slot.steps == [.start, .net, .workspace])
      #expect(slot.steps.count == 3)
      slot.advance()
      #expect(slot.currentStep == .net)
      slot.advance()
      #expect(slot.currentStep == .workspace)
      #expect(abs(slot.progressFraction - 1.0) < 0.001)

      let slugUS = AccountOnboardingWizardState.generateUniqueSlug(
        agentId: "claude",
        intent: .registerNew,
        routeHint: "🇺🇸 美国住宅-ISP",
        existingNames: ["default"]
      )
      #expect(slugUS == "claude-us")

      let slugCollision = AccountOnboardingWizardState.generateUniqueSlug(
        agentId: "claude",
        intent: .signInExisting,
        routeHint: "US-IEPL-01",
        existingNames: ["default", "claude-us"]
      )
      #expect(slugCollision == "claude-us-2")

      let slugCodexJP = AccountOnboardingWizardState.generateUniqueSlug(
        agentId: "codex",
        intent: .signInExisting,
        routeHint: "日本-Tokyo",
        existingNames: ["default"]
      )
      #expect(slugCodexJP == "chatgpt-jp")

      let slugEmpty = AccountOnboardingWizardState.generateUniqueSlug(
        agentId: "claude",
        intent: .emptySlot,
        routeHint: nil,
        existingNames: ["default", "account-2"]
      )
      #expect(slugEmpty == "account-3")
    }

    @Test("VMRuntimeSnapshotBuilder flags workspaceProfileChanged when workspace switches accounts and ignores login-workspace")
    func vmProfileSwitchStaleDetection() {
      let now = Date(timeIntervalSince1970: 1_700_010_000)
      let records: [TelemetrySessionRecord] = [
        TelemetrySessionRecord(
          sessionId: "vm-main",
          pid: 2001,
          mode: "run",
          workspacePath: "/tmp/project-alpha",
          workspaceName: "project-alpha",
          profile: "default",
          configurations: ["claude"],
          primaryAgent: "claude",
          image: "ubuntu:latest",
          runtime: "apple-container",
          startedAt: now.addingTimeInterval(-120)
        ),
        TelemetrySessionRecord(
          sessionId: "vm-login-temp",
          pid: 2002,
          mode: "run",
          workspacePath: "/tmp/profiles/claude-us/login-workspace",
          workspaceName: "login-workspace",
          profile: "claude-us",
          configurations: ["claude"],
          primaryAgent: "claude",
          image: "ubuntu:latest",
          runtime: "apple-container",
          startedAt: now.addingTimeInterval(-90),
          endedAt: now.addingTimeInterval(-30),
          exitCode: 0
        ),
      ]

      let stdAlpha = URL(fileURLWithPath: "/tmp/project-alpha").standardizedFileURL.path
      let snapshot = VMRuntimeSnapshotBuilder.build(
        records: records,
        aliveCheck: { $0.pid == 2001 },
        metricsByPID: [:],
        proxyConfig: VMProxyConfig(),
        identitiesByProfile: [:],
        appBinaryModifiedAt: now.addingTimeInterval(-60),
        bootstrapModifiedAt: nil,
        proxyConfigModifiedAt: nil,
        runtimeName: "apple-container",
        now: now,
        configuredProfilesByWorkspace: [stdAlpha: "claude-us"]
      )

      #expect(snapshot.running.count == 1)
      #expect(snapshot.running[0].staleReason == .workspaceProfileChanged)
      #expect(snapshot.staleRunningCount == 1)
      #expect(snapshot.recent.isEmpty)
    }

    @Test("UIService profile rename updates bound workspace settings and browser spec honors target web URL")
    func profileRenameAndDedicatedBrowserURL() throws {
      let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("agentc-onboarding-test-\(UUID())", isDirectory: true)
      let wsDir = root.appendingPathComponent("demo-project", isDirectory: true)
      let profilesDir = root.appendingPathComponent("profiles", isDirectory: true)
      let configsDir = root.appendingPathComponent("configurations", isDirectory: true)
      try FileManager.default.createDirectory(at: wsDir, withIntermediateDirectories: true)
      try FileManager.default.createDirectory(at: profilesDir, withIntermediateDirectories: true)
      try FileManager.default.createDirectory(at: configsDir, withIntermediateDirectories: true)
      defer { try? FileManager.default.removeItem(at: root) }

      let service = UIService(
        config: UIServiceConfig(
          workspace: wsDir,
          hasExplicitWorkspace: true,
          profilesDir: profilesDir,
          configurationsDir: configsDir,
          runtime: .docker,
          dockerEndpoint: nil,
          storagePath: nil,
          uiStateFile: root.appendingPathComponent("ui-state.json"),
          telemetryStore: TelemetryStore(
            baseDirectory: root.appendingPathComponent("telemetry", isDirectory: true)
          ),
          proxyConfigFile: root.appendingPathComponent("proxy-profile.json")
        )
      )

      _ = try service.selectWorkspace(path: wsDir.path)
      _ = try service.createProfile(name: "claude-us")
      _ = try service.updateProfileRoute(
        name: "claude-us",
        proxyNode: "DMIT-Hy2",
        landingProxy: "US-ISP"
      )

      var settings = ProjectSettings()
      settings.agent = ProjectSettings.AgentSettings(
        profile: "claude-us",
        configurations: ["claude"]
      )
      _ = try service.saveProject(
        request: SaveProjectSettingsRequest(workspacePath: wsDir.path, settings: settings)
      )

      let browserDefaultDir = profilesDir
        .appendingPathComponent("claude-us/oauth-browser/Default", isDirectory: true)
      try FileManager.default.createDirectory(at: browserDefaultDir, withIntermediateDirectories: true)

      let beforeRename = try service.listProfiles()
      let createdItem = try #require(beforeRename.profiles.first(where: { $0.name == "claude-us" }))
      #expect(createdItem.browserInitialized)
      #expect(createdItem.preferredProxyNode == "DMIT-Hy2")
      #expect(createdItem.preferredLandingProxy == "US-ISP")

      let afterRename = try service.renameProfile(from: "claude-us", to: "team-max")
      #expect(afterRename.profiles.contains(where: { $0.name == "team-max" }))
      #expect(!afterRename.profiles.contains(where: { $0.name == "claude-us" }))

      let reloadedProject = try service.getProject(workspacePath: wsDir.path)
      #expect(reloadedProject.settings.agent?.profile == "team-max")

      #expect(UIService.defaultWebURL(for: "claude") == "https://claude.ai")
      #expect(UIService.defaultWebURL(for: "codex") == "https://chatgpt.com")
      let spec = UIService.buildOAuthBrowserLaunchSpec(
        appPath: "/Applications/Google Chrome.app",
        executablePath: "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
        socks5Port: 1088,
        browserDataDir: root.appendingPathComponent("browser"),
        timezone: "America/Los_Angeles",
        initialURL: UIService.defaultWebURL(for: "codex")
      )
      #expect(spec.arguments.last == "https://chatgpt.com")
    }

    @Test("NativeFirstRunOnboardingSheet and NativeAccountOnboardingSheet lay out at 500pt and render non-empty bitmaps")
    @MainActor
    func onboardingSheetsRenderCleanly() throws {
      let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("agentc-onboarding-render-\(UUID())", isDirectory: true)
      let wsDir = root.appendingPathComponent("sample-ws", isDirectory: true)
      let profilesDir = root.appendingPathComponent("profiles", isDirectory: true)
      let configsDir = root.appendingPathComponent("configurations", isDirectory: true)
      try FileManager.default.createDirectory(at: wsDir, withIntermediateDirectories: true)
      try FileManager.default.createDirectory(at: profilesDir, withIntermediateDirectories: true)
      try FileManager.default.createDirectory(at: configsDir, withIntermediateDirectories: true)
      defer { try? FileManager.default.removeItem(at: root) }

      let service = UIService(
        config: UIServiceConfig(
          workspace: wsDir,
          hasExplicitWorkspace: true,
          profilesDir: profilesDir,
          configurationsDir: configsDir,
          runtime: .docker,
          dockerEndpoint: nil,
          storagePath: nil,
          uiStateFile: root.appendingPathComponent("ui-state.json"),
          telemetryStore: TelemetryStore(
            baseDirectory: root.appendingPathComponent("telemetry", isDirectory: true)
          ),
          proxyConfigFile: root.appendingPathComponent("proxy-profile.json")
        )
      )
      let model = NativeAppModel(service: service)

      let firstRunHosting = NSHostingView(rootView: NativeFirstRunOnboardingSheet(model: model))
      let firstSize = firstRunHosting.fittingSize
      #expect(abs(firstSize.width - 500) < 1.5)
      #expect(firstSize.height >= 360)
      firstRunHosting.frame = NSRect(origin: .zero, size: firstSize)
      firstRunHosting.layoutSubtreeIfNeeded()
      let firstRep = try #require(firstRunHosting.bitmapImageRepForCachingDisplay(in: firstRunHosting.bounds))
      firstRunHosting.cacheDisplay(in: firstRunHosting.bounds, to: firstRep)
      let firstPNG = try #require(firstRep.representation(using: .png, properties: [:]))
      #expect(firstPNG.count > 4096)

      let accountHosting = NSHostingView(rootView: NativeAccountOnboardingSheet(model: model))
      let accountSize = accountHosting.fittingSize
      #expect(abs(accountSize.width - 500) < 1.5)
      #expect(accountSize.height >= 360)
      accountHosting.frame = NSRect(origin: .zero, size: accountSize)
      accountHosting.layoutSubtreeIfNeeded()
      let accountRep = try #require(accountHosting.bitmapImageRepForCachingDisplay(in: accountHosting.bounds))
      accountHosting.cacheDisplay(in: accountHosting.bounds, to: accountRep)
      let accountPNG = try #require(accountRep.representation(using: .png, properties: [:]))
      #expect(accountPNG.count > 4096)

      if let snapDir = ProcessInfo.processInfo.environment["AGENTC_UI_SNAPSHOT_DIR"], !snapDir.isEmpty {
        let dirURL = URL(fileURLWithPath: snapDir)
        try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
        try firstPNG.write(to: dirURL.appendingPathComponent("07-first-run.png"))
        try accountPNG.write(to: dirURL.appendingPathComponent("08-account-wizard.png"))
      }
    }

    @Test("MUJI 3-pane workbench shell, aligned project table, inspector, accounts, proxy, and routing render cleanly")
    @MainActor
    func schemeACRedesignedShellAndTabsRenderCleanly() throws {
      #expect(CountryFlagHelper.inferCountryCode(from: "🇺🇸 美国住宅-ISP") == "US")
      #expect(CountryFlagHelper.inferCountryCode(from: "新加坡-in-01") == "SG")
      #expect(CountryFlagHelper.inferCountryCode(from: "UK-London-02") == "GB")
      #expect(CountryFlagHelper.flag(forCountryCode: "US") == "🇺🇸")

      let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("agentc-scheme-ac-render-\(UUID())", isDirectory: true)
      let ws1 = root.appendingPathComponent("Time_sentinel_monorepo", isDirectory: true)
      let ws2 = root.appendingPathComponent("shop-miniapp", isDirectory: true)
      let profilesDir = root.appendingPathComponent("profiles", isDirectory: true)
      let configsDir = root.appendingPathComponent("configurations", isDirectory: true)
      for dir in [ws1, ws2, profilesDir, configsDir] {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
      }
      defer { try? FileManager.default.removeItem(at: root) }

      let service = UIService(
        config: UIServiceConfig(
          workspace: ws1,
          hasExplicitWorkspace: true,
          profilesDir: profilesDir,
          configurationsDir: configsDir,
          runtime: .docker,
          dockerEndpoint: nil,
          storagePath: nil,
          uiStateFile: root.appendingPathComponent("ui-state.json"),
          telemetryStore: TelemetryStore(
            baseDirectory: root.appendingPathComponent("telemetry", isDirectory: true)
          ),
          proxyConfigFile: root.appendingPathComponent("proxy-profile.json")
        )
      )
      _ = try service.selectWorkspace(path: ws2.path)
      _ = try service.selectWorkspace(path: ws1.path)
      _ = try service.createProfile(name: "claude-us")

      let model = NativeAppModel(service: service)
      model.workspaces = service.listWorkspaces()
      model.profiles = try service.listProfiles()
      let populatedProxyStatus = VMProxyStatusResponse(
        enabled: true,
        mihomoAvailable: true,
        sourceInput: "~/Library/Application Support/mihomo-party/profiles/1a23579358f.yaml",
        selectedNode: "DMIT-Hy2",
        landingProxy: "🇺🇸 落地-ISP",
        nodes: [
          .init(name: "DMIT-Hy2", type: "hysteria2", server: "1.1.1.1", port: 443),
          .init(name: "🇺🇸 洛杉矶-CN2", type: "ss", server: "1.1.1.2", port: 443),
          .init(name: "🇺🇸 落地-ISP", type: "socks5", server: "1.1.1.3", port: 1080),
          .init(name: "🇯🇵 东京专线-01", type: "ss", server: "2.2.2.2", port: 443),
          .init(name: "剩余流量：888 GB", type: "ss", server: "3.3.3.3", port: 443),
        ],
        updatedAt: "2026-12-21T08:00:00Z",
        autoSyncTimezone: true,
        cachedRouteTimezone: "America/New_York",
        cachedRouteLocation: "Springfield, US",
        cachedRouteCountryCode: "US"
      )
      model.proxyStatus = populatedProxyStatus
      model.agentQuotasByProfile["claude-us"] = [
        "claude": AgentQuotaSnapshot(
          agentId: "claude",
          status: .ok,
          planLabel: "Max 5x",
          windows: [
            .init(id: "5h", label: "5h", remainingPercent: 81, resetsAt: Date().addingTimeInterval(7200)),
            .init(id: "7d", label: "7d", remainingPercent: 64, resetsAt: Date().addingTimeInterval(172800)),
          ],
          source: "oauth",
          detail: nil,
          fetchedAt: Date()
        )
      ]
      let summary = model.primaryQuotaSummary(forProfile: "claude-us", preferredAgentId: "claude")
      #expect(summary?.remainingPercent == 64)

      if let firstPath = model.workspaces?.workspaces.first?.path {
        model.inspectedWorkspacePath = firstPath
      }
      for (idx, testRoute) in [NativeRoute.workspaces, .sandboxes, .agents, .proxy, .routing, .monitor].enumerated() {
        model.route = testRoute
        let hosting = NSHostingView(rootView: NativeRootView(model: model))
        hosting.frame = NSRect(x: 0, y: 0, width: 1220, height: 720)
        hosting.layoutSubtreeIfNeeded()
        let rep = try #require(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
        hosting.cacheDisplay(in: hosting.bounds, to: rep)
        let png = try #require(rep.representation(using: .png, properties: [:]))
        #expect(png.count > 8192, "Expected rich bitmap for route \(testRoute.rawValue)")
        if let snapDir = ProcessInfo.processInfo.environment["AGENTC_UI_SNAPSHOT_DIR"], !snapDir.isEmpty {
          let dirURL = URL(fileURLWithPath: snapDir)
          try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
          try png.write(to: dirURL.appendingPathComponent(String(format: "%02d-%@.png", idx + 1, testRoute.rawValue)))
        }
      }

      let wsDialogHosting = NSHostingView(rootView: NativeWorkspaceDetailDialog(model: model))
      wsDialogHosting.frame = NSRect(x: 0, y: 0, width: 500, height: 512)
      wsDialogHosting.layoutSubtreeIfNeeded()
      let wsDialogRep = try #require(wsDialogHosting.bitmapImageRepForCachingDisplay(in: wsDialogHosting.bounds))
      wsDialogHosting.cacheDisplay(in: wsDialogHosting.bounds, to: wsDialogRep)
      let wsDialogPNG = try #require(wsDialogRep.representation(using: .png, properties: [:]))
      #expect(wsDialogPNG.count > 4096)

      let overviewHosting = NSHostingView(rootView: NativeSystemOverviewDialog(model: model))
      let ovSize = overviewHosting.fittingSize
      overviewHosting.frame = NSRect(origin: .zero, size: ovSize)
      overviewHosting.layoutSubtreeIfNeeded()
      let ovRep = try #require(overviewHosting.bitmapImageRepForCachingDisplay(in: overviewHosting.bounds))
      overviewHosting.cacheDisplay(in: overviewHosting.bounds, to: ovRep)
      let ovPNG = try #require(ovRep.representation(using: .png, properties: [:]))
      #expect(ovPNG.count > 2048)

      let pickerHosting = NSHostingView(
        rootView: NativeMenuSelectionDialog(
          fallbackTitle: "选择默认 AI",
          entries: [
            .item("Claude Code", checked: true, image: AgentBrandIcon.nsImage(for: "claude", size: 14)) {},
            .item("OpenAI Codex", checked: false, image: AgentBrandIcon.nsImage(for: "codex", size: 14)) {},
            .item("Antigravity (AGY)", checked: false, image: AgentBrandIcon.nsImage(for: "agy", size: 14)) {},
            .item("GitHub Copilot", checked: false, image: AgentBrandIcon.nsImage(for: "copilot", size: 14)) {},
          ],
          onDismiss: {}
        )
      )
      let pickerSize = pickerHosting.fittingSize
      pickerHosting.frame = NSRect(origin: .zero, size: pickerSize)
      pickerHosting.layoutSubtreeIfNeeded()
      let pickerRep = try #require(pickerHosting.bitmapImageRepForCachingDisplay(in: pickerHosting.bounds))
      pickerHosting.cacheDisplay(in: pickerHosting.bounds, to: pickerRep)
      let pickerPNG = try #require(pickerRep.representation(using: .png, properties: [:]))
      #expect(pickerPNG.count > 1024)

      let prefsHosting = NSHostingView(rootView: NativePreferencesSheet(model: model))
      prefsHosting.frame = NSRect(x: 0, y: 0, width: 580, height: 462)
      prefsHosting.layoutSubtreeIfNeeded()
      let prefsRep = try #require(prefsHosting.bitmapImageRepForCachingDisplay(in: prefsHosting.bounds))
      prefsHosting.cacheDisplay(in: prefsHosting.bounds, to: prefsRep)
      let prefsPNG = try #require(prefsRep.representation(using: .png, properties: [:]))
      #expect(prefsPNG.count > 4096)

      let projSettingsHosting = NSHostingView(rootView: ProjectSettingsSheet(model: model))
      projSettingsHosting.frame = NSRect(x: 0, y: 0, width: 700, height: 496)
      projSettingsHosting.layoutSubtreeIfNeeded()
      let projSettingsRep = try #require(projSettingsHosting.bitmapImageRepForCachingDisplay(in: projSettingsHosting.bounds))
      projSettingsHosting.cacheDisplay(in: projSettingsHosting.bounds, to: projSettingsRep)
      let projSettingsPNG = try #require(projSettingsRep.representation(using: .png, properties: [:]))
      #expect(projSettingsPNG.count > 4096)

      model.proxyStatus = populatedProxyStatus
      let proxyStageHosting = NSHostingView(rootView: GlobalProxySettingsPane(model: model))
      proxyStageHosting.frame = NSRect(x: 0, y: 0, width: 1000, height: 640)
      proxyStageHosting.layoutSubtreeIfNeeded()
      let proxyStageRep = try #require(proxyStageHosting.bitmapImageRepForCachingDisplay(in: proxyStageHosting.bounds))
      proxyStageHosting.cacheDisplay(in: proxyStageHosting.bounds, to: proxyStageRep)
      let proxyStagePNG = try #require(proxyStageRep.representation(using: .png, properties: [:]))
      #expect(proxyStagePNG.count > 4096)

      if let snapDir = ProcessInfo.processInfo.environment["AGENTC_UI_SNAPSHOT_DIR"], !snapDir.isEmpty {
        let dirURL = URL(fileURLWithPath: snapDir)
        try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
        try wsDialogPNG.write(to: dirURL.appendingPathComponent("09-workspace-dialog.png"))
        try ovPNG.write(to: dirURL.appendingPathComponent("10-overview-dialog.png"))
        try pickerPNG.write(to: dirURL.appendingPathComponent("11-picker-dialog.png"))
        try prefsPNG.write(to: dirURL.appendingPathComponent("12-preferences-dialog.png"))
        try projSettingsPNG.write(to: dirURL.appendingPathComponent("13-project-settings-dialog.png"))
        try proxyStagePNG.write(to: dirURL.appendingPathComponent("14-proxy-stage.png"))
      }
    }

    @Test("Deleting default profile permanently removes it without zombie resurrection and rebinds implicit workspaces to remaining account")
    func deletingDefaultProfileDoesNotResurrectAndRebindsWorkspaces() throws {
      let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("agentc-delete-default-\(UUID())", isDirectory: true)
      let wsDir = root.appendingPathComponent("my-project", isDirectory: true)
      let profilesDir = root.appendingPathComponent("profiles", isDirectory: true)
      let configsDir = root.appendingPathComponent("configurations", isDirectory: true)
      try FileManager.default.createDirectory(at: wsDir, withIntermediateDirectories: true)
      try FileManager.default.createDirectory(
        at: profilesDir.appendingPathComponent("default/home", isDirectory: true),
        withIntermediateDirectories: true
      )
      try FileManager.default.createDirectory(at: configsDir, withIntermediateDirectories: true)
      defer { try? FileManager.default.removeItem(at: root) }

      let service = UIService(
        config: UIServiceConfig(
          workspace: wsDir,
          hasExplicitWorkspace: true,
          profilesDir: profilesDir,
          configurationsDir: configsDir,
          runtime: .docker,
          dockerEndpoint: nil,
          storagePath: nil,
          uiStateFile: root.appendingPathComponent("ui-state.json"),
          telemetryStore: TelemetryStore(
            baseDirectory: root.appendingPathComponent("telemetry", isDirectory: true)
          ),
          proxyConfigFile: root.appendingPathComponent("proxy-profile.json")
        )
      )

      _ = try service.selectWorkspace(path: wsDir.path)
      _ = try service.createProfile(name: "claude-us")

      let afterDeleteDefault = try service.deleteProfile(name: "default")
      #expect(afterDeleteDefault.profiles.map(\.name) == ["claude-us"])
      #expect(!FileManager.default.fileExists(atPath: profilesDir.appendingPathComponent("default").path))

      // Implicitly default workspace is rebound to claude-us so launching won't recreate default.
      let reboundProject = try service.getProject(workspacePath: wsDir.path)
      #expect(reboundProject.settings.agent?.profile == "claude-us")

      // Read-only UI queries must NOT recreate profiles/default on disk.
      _ = service.getProfileIdentity(profileName: "default")
      _ = service.listVMSnapshots()
      let rechecked = try service.listProfiles()
      #expect(rechecked.profiles.map(\.name) == ["claude-us"])
      #expect(!FileManager.default.fileExists(atPath: profilesDir.appendingPathComponent("default").path))

      // Deleting the last remaining profile leaves an empty list cleanly.
      let allGone = try service.deleteProfile(name: "claude-us")
      #expect(allGone.profiles.isEmpty)
    }
  }
#endif
