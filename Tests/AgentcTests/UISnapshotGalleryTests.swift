#if os(macOS) && canImport(AppKit) && canImport(SwiftUI)
  import AgentIsolation
  import AppKit
  import Foundation
  import SwiftUI
  import Testing
  @testable import agentc

  /// Renders every primary screen with seeded data: light in English, dark in Chinese, so each run
  /// shows both languages without doubling the images.
  ///
  /// The bitmaps are recorded as Swift Testing attachments, so a visual review only needs:
  ///
  ///     swift test --filter UISnapshotGalleryTests --attachments-path .build/ui-snapshots
  ///
  /// Without `--attachments-path` the suite still verifies that each screen lays out and draws.
  ///
  /// Keep the bitmaps local: `07-translator` loads `~/.agentc/translator.json` when it appears, so it
  /// shows this machine's provider and model names (the API key stays masked).
  @Suite("UI snapshot gallery", .serialized)
  @MainActor
  struct UISnapshotGalleryTests {
    private static let appearances: [(name: String, value: NSAppearance.Name, isChinese: Bool)] = [
      ("light", .aqua, false),
      ("dark", .darkAqua, true),
    ]

    @Test("Main window routes render in light and dark")
    func mainWindowRoutes() throws {
      let fixture = try Fixture()
      defer { fixture.cleanUp() }
      let model = fixture.model

      let screens: [(name: String, prepare: () -> Void)] = [
        ("01-projects", { model.route = .workspaces; model.workspacesTab = .projects }),
        ("02-sandboxes", { model.route = .workspaces; model.workspacesTab = .sandboxes }),
        ("02b-macos-vms", { model.route = .macOSVMs }),
        ("03-accounts", { model.route = .agents }),
        ("04-host-mcp", { model.route = .hostMCP; model.hostMCPTab = .overview }),
        ("05-host-mcp-traces", { model.route = .hostMCP; model.hostMCPTab = .traces }),
        ("06-extensions", { model.route = .translator; model.extensionsTab = .overview }),
        ("07-translator", { model.route = .translator; model.extensionsTab = .translator }),
        ("07b-privacy", { model.route = .translator; model.extensionsTab = .privacy }),
        ("07c-status-line", { model.route = .translator; model.extensionsTab = .statusLine }),
        ("07d-notifications", { model.route = .translator; model.extensionsTab = .notifications }),
        ("08-shield", { model.route = .proxy }),
        ("09-live-routing", { model.route = .routing; model.routingTab = .live }),
        ("10-topology", { model.route = .routing; model.routingTab = .topology }),
        ("11-path-nat", { model.route = .routing; model.routingTab = .pathNAT }),
        ("12-usage", { model.route = .monitor; model.monitorTab = .usage }),
        ("12b-activity-live", { model.route = .monitor; model.monitorTab = .live }),
        ("13-commands", { model.route = .monitor; model.monitorTab = .feed }),
        ("14-diagnostics", { model.route = .monitor; model.monitorTab = .diagnostics }),
      ]
      for screen in screens {
        screen.prepare()
        fixture.seedVolatileState()
        try record(
          NativeRootView(model: model, runsStartup: false), model: model, name: screen.name, size: NSSize(width: 1180, height: 760))
      }
    }

    @Test("Dialogs and the menu bar popover render in light and dark")
    func dialogsAndPopover() throws {
      let fixture = try Fixture()
      defer { fixture.cleanUp() }
      let model = fixture.model
      fixture.seedVolatileState()

      let popover = NativeMenuBarPopoverView(
        model: model,
        onOpenMainWindow: { _ in },
        onOpenPreferences: {},
        onPickWorkspace: {},
        onLaunchWorkspace: { _, _, _ in },
        onRestart: {},
        onQuit: {}
      )
      try record(popover, model: model, name: "20-popover", size: nil)
      try record(NativeSystemOverviewDialog(model: model), model: model, name: "21-overview", size: nil)
      for tab in [NativePreferencesTab.general, .appearance, .images, .about] {
        model.preferencesTab = tab
        try record(
          NativePreferencesSheet(model: model), model: model, name: "22-preferences-\(tab)",
          size: NSSize(width: 580, height: 528))
      }
      for tab in [NativeProjectSettingsTab.runtime, .files, .identity, .tools, .json] {
        model.projectSettingsTab = tab
        try record(
          ProjectSettingsSheet(model: model), model: model, name: "23-project-settings-\(tab)",
          size: NSSize(width: 700, height: 496))
      }
      try record(
        NativeWorkspaceDetailDialog(model: model), model: model, name: "24-workspace-detail",
        size: NSSize(width: 500, height: 512))
      // On appear this sheet links the CLI and edits the shell profile when either is missing.
      // Only draw it where that work is already done, so a test run never changes the machine.
      let cli = model.service.getCLIInstallStatus()
      if cli.installed && cli.inShellPath {
        try record(NativeFirstRunOnboardingSheet(model: model), model: model, name: "25-first-run", size: nil)
      }
      try record(NativeAccountOnboardingSheet(model: model), model: model, name: "26-account-wizard", size: nil)
    }

    @Test("Shared controls render in light and dark")
    func controlGallery() throws {
      try record(ControlGallery(), name: "30-controls", size: NSSize(width: 760, height: 560))
    }

    @Test("Swapped content is visible at first and again after a change")
    func contentSwapSettlesVisible() async throws {
      let state = SwapState()
      let hosting = NSHostingView(rootView: SwapProbe(state: state))
      let frame = NSRect(x: 0, y: 0, width: 80, height: 80)
      hosting.frame = frame
      let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
      window.isReleasedWhenClosed = false
      window.contentView = hosting
      hosting.layoutSubtreeIfNeeded()

      func centerRed() throws -> CGFloat {
        try #require(Self.bitmap(of: hosting, scale: 1)?.colorAt(x: 40, y: 40)).redComponent
      }
      #expect(try centerRed() < 0.1, "the first page must be drawn without waiting for an animation")

      state.page = 1
      try await Task.sleep(for: .milliseconds(600))
      hosting.layoutSubtreeIfNeeded()
      #expect(try centerRed() < 0.1, "the new page must end fully visible")
    }

    // MARK: - Rendering

    private func record(
      _ view: some View, model: NativeAppModel? = nil, name: String, size: NSSize?
    ) throws {
      let savedLanguage = model?.isChinese
      defer { if let savedLanguage { model?.isChinese = savedLanguage } }
      for appearance in Self.appearances {
        model?.isChinese = appearance.isChinese
        let hosting = NSHostingView(rootView: view)
        hosting.appearance = NSAppearance(named: appearance.value)
        hosting.frame = NSRect(origin: .zero, size: size ?? hosting.fittingSize)
        hosting.layoutSubtreeIfNeeded()

        let bitmap = try #require(Self.bitmap(of: hosting, scale: 2))
        #expect(
          Self.distinctColors(in: bitmap) >= 8,
          "\(name)-\(appearance.name) drew no content in its main area"
        )
        let png = try #require(bitmap.representation(using: .png, properties: [:]))
        // Bytes, because `Data` is only attachable with some Swift and Xcode combinations.
        Attachment.record([UInt8](png), named: "\(name)-\(appearance.name).png")
      }
    }

    /// Colours on a coarse grid over the main area, right of the sidebar. A blank page has one or two.
    private static func distinctColors(in bitmap: NSBitmapImageRep) -> Int {
      var colors: Set<String> = []
      for x in stride(from: bitmap.pixelsWide / 4, to: bitmap.pixelsWide, by: 7) {
        for y in stride(from: bitmap.pixelsHigh / 20, to: bitmap.pixelsHigh / 2, by: 5) {
          guard let color = bitmap.colorAt(x: x, y: y) else { continue }
          colors.insert(
            [color.redComponent, color.greenComponent, color.blueComponent]
              .map { String(Int($0 * 255)) }.joined(separator: ","))
        }
      }
      return colors.count
    }

    private static func bitmap(of view: NSView, scale: CGFloat) -> NSBitmapImageRep? {
      let bounds = view.bounds
      guard
        let rep = NSBitmapImageRep(
          bitmapDataPlanes: nil,
          pixelsWide: Int(bounds.width * scale),
          pixelsHigh: Int(bounds.height * scale),
          bitsPerSample: 8,
          samplesPerPixel: 4,
          hasAlpha: true,
          isPlanar: false,
          colorSpaceName: .deviceRGB,
          bytesPerRow: 0,
          bitsPerPixel: 0
        )
      else { return nil }
      rep.size = bounds.size
      view.cacheDisplay(in: bounds, to: rep)
      return rep
    }
  }

  @Observable
  @MainActor
  private final class SwapState {
    var page = 0
  }

  private struct SwapProbe: View {
    let state: SwapState

    var body: some View {
      Rectangle()
        .fill(.black)
        .nativeContentSwap(state.page)
        .background(.white)
    }
  }

  // MARK: - Shared controls

  private struct ControlGallery: View {
    @State private var text = "~/Projects/agentc"
    @State private var search = ""
    @State private var segment = "24h"
    @State private var tab = "usage"
    @State private var choice = "claude"

    var body: some View {
      VStack(alignment: .leading, spacing: 16) {
        NativeUnderlineTabBar(
          selection: $tab,
          options: [
            .init(value: "usage", title: "用量"),
            .init(value: "feed", title: "Commands"),
            .init(value: "diag", title: "诊断"),
          ],
          horizontalPadding: 0
        )
        HStack(spacing: 8) {
          Button("主要操作") {}.buttonStyle(NativePrimaryButtonStyle())
          Button("Secondary") {}.buttonStyle(NativeSecondaryButtonStyle())
          Button("删除") {}.buttonStyle(NativeDestructiveButtonStyle())
          Button("Disabled") {}.buttonStyle(NativeSecondaryButtonStyle()).disabled(true)
          Button {
          } label: {
            PhosphorIcon(.gearSix, size: .md)
          }
          .buttonStyle(NativeIconButtonStyle(bordered: true))
        }
        HStack(spacing: 8) {
          Button("Compact") {}.buttonStyle(NativePrimaryButtonStyle(compact: true))
          Button("Compact") {}.buttonStyle(NativeSecondaryButtonStyle(compact: true))
          NativeFilterChip(title: "全部", isSelected: true) {}
          NativeFilterChip(title: "Network", isSelected: false) {}
        }
        HStack(spacing: 8) {
          NativeTextField("Path", text: $text).frame(width: 200)
          NativeSearchField(placeholder: "搜索项目", text: $search).frame(width: 180)
          NativeSegmentedControl(
            selection: $segment,
            options: [
              .init(value: "24h", title: "24h"),
              .init(value: "7d", title: "7天"),
              .init(value: "all", title: "全部"),
            ])
          NativeDropdown(
            selection: $choice,
            options: [.init(value: "claude", title: "Claude Code")]
          )
          .frame(width: 140)
        }
        HStack(spacing: 8) {
          NativeBadge(text: "已登录", color: NativePalette.success)
          NativeBadge(text: "Pending", color: NativePalette.warning)
          NativeBadge(text: "失败", color: NativePalette.danger)
          NativeBadge(text: "Info", color: NativePalette.accent)
          NativeStatusDot(color: NativePalette.success)
          Text("textPrimary").foregroundStyle(NativePalette.textPrimary)
          Text("textSecondary").foregroundStyle(NativePalette.textSecondary)
          Text("textTertiary").foregroundStyle(NativePalette.textTertiary)
        }
        NativeCalloutBanner(
          icon: "exclamationmark.triangle.fill",
          tone: NativePalette.warning,
          message: "2 台运行中的沙箱配置已更新，需要重启生效。",
          actionTitle: "查看沙箱"
        ) {}
        NativeSection("分组标题", footer: "Footer copy explains the group in one sentence.") {
          NativeSettingRow("设置项 Setting", subtitle: "说明文字 with mixed Latin text") {
            Button("更改…") {}.buttonStyle(NativeSecondaryButtonStyle())
          }
          NativeDivider()
          NativeSettingRow("Switch", subtitle: "On and off") {
            HStack(spacing: 8) {
              Toggle("", isOn: .constant(true)).labelsHidden().nativeSwitchStyle()
              Toggle("", isOn: .constant(false)).labelsHidden().nativeSwitchStyle()
            }
          }
          NativeDivider()
          HStack(spacing: 0) {
            NativeKPICell(title: "Tokens", value: "1.28M", subtitle: "↑ 12% vs 24h")
            NativeDivider()
            NativeKPICell(title: "请求", value: "342", subtitle: "3 failed")
          }
          .frame(height: 78)
        }
      }
      .padding(20)
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      .background(NativePalette.canvas)
    }
  }

  // MARK: - Fixture

  @MainActor
  private final class Fixture {
    let root: URL
    let model: NativeAppModel
    private let workspaces: [URL]
    private let profilesDir: URL
    private let store: TelemetryStore

    init() throws {
      let fm = FileManager.default
      let base = fm.temporaryDirectory
        .appendingPathComponent("agentc-gallery-\(UUID().uuidString.prefix(8))", isDirectory: true)
      root = base
      workspaces = ["storefront-ios", "payments-api", "design-tokens"].map {
        base.appendingPathComponent($0, isDirectory: true)
      }
      profilesDir = root.appendingPathComponent("profiles", isDirectory: true)
      let configsDir = root.appendingPathComponent("configurations", isDirectory: true)
      for dir in workspaces + [profilesDir, configsDir] {
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
      }

      store = TelemetryStore(baseDirectory: root.appendingPathComponent("telemetry", isDirectory: true))
      let service = UIService(
        config: UIServiceConfig(
          workspace: workspaces[0],
          hasExplicitWorkspace: true,
          profilesDir: profilesDir,
          configurationsDir: configsDir,
          runtime: .docker,
          dockerEndpoint: nil,
          storagePath: nil,
          uiStateFile: root.appendingPathComponent("ui-state.json"),
          telemetryStore: store,
          proxyConfigFile: root.appendingPathComponent("proxy-profile.json")
        )
      )
      for ws in workspaces.reversed() {
        _ = try service.selectWorkspace(path: ws.path)
      }
      for name in ["claude-us", "team-codex"] {
        _ = try service.createProfile(name: name)
      }

      model = NativeAppModel(service: service)
      // Showcase both Local Fast Mode and Isolated VM Mode in the workspace gallery.
      var localProj = ProjectSettings()
      var localAgent = ProjectSettings.AgentSettings()
      localAgent.profile = "claude-us"
      localAgent.configurations = ["claude"]
      localAgent.executionMode = .local
      localAgent.localNetworkFence = .strict
      localProj.agent = localAgent
      model.saveProjectSettings(localProj, workspacePath: workspaces[0].path)
      model.workspaces = service.listWorkspaces()
      model.profiles = try service.listProfiles()
      model.inspectedWorkspacePath = workspaces[0].path
      model.translatorConfig = TranslatorConfig()
      seedTelemetry()
      model.monitorData = UITelemetry.buildSnapshot(
        profilesDir: profilesDir, store: store, window: "24h", workspaceFilter: nil)
      model.monitorActions = model.monitorData?.actions ?? []
      seedVolatileState()
    }

    func cleanUp() {
      try? FileManager.default.removeItem(at: root)
    }

    /// Re-applied before each render because view lifecycles may refresh these from disk.
    func seedVolatileState() {
      let now = Date()
      model.proxyStatus = VMProxyStatusResponse(
        enabled: true,
        mihomoAvailable: true,
        sourceInput: "~/.config/mihomo/profiles/main.yaml",
        selectedNode: "🇯🇵 东京专线-01",
        landingProxy: "🇺🇸 落地-ISP",
        nodes: [
          .init(name: "🇯🇵 东京专线-01", type: "ss", server: "192.0.2.10", port: 443),
          .init(name: "🇺🇸 洛杉矶-CN2", type: "hysteria2", server: "192.0.2.11", port: 443),
          .init(name: "🇺🇸 落地-ISP", type: "socks5", server: "192.0.2.12", port: 1080),
        ],
        updatedAt: "2026-12-21T08:00:00Z",
        autoSyncTimezone: true,
        cachedRouteTimezone: "America/New_York",
        cachedRouteLocation: "Springfield, US",
        cachedRouteCountryCode: "US"
      )
      model.agentQuotasByProfile["claude-us"] = ["claude": quota("claude", "Max 5x", 81, 64, now)]
      model.agentQuotasByProfile["default"] = [
        "claude": quota("claude", "Pro", 42, 18, now),
        "codex": quota("codex", "Plus", 93, 71, now),
      ]

      let running = [
        vm(0, profile: "claude-us", agent: "claude", memory: 1840, startedAgo: 5400, now: now),
        vm(1, profile: "default", agent: "codex", memory: 960, startedAgo: 840, stale: true, now: now),
      ]
      model.vmSnapshot = VMRuntimeSnapshot(
        running: running,
        recent: [vm(2, profile: "default", agent: "claude", memory: nil, startedAgo: 9000, running: false, now: now)],
        totalMemoryMB: 2800,
        staleRunningCount: 1,
        runtimeName: "docker",
        refreshedAt: now
      )
      model.hostMCPTraces = traces(now: now)
      model.liveFlowSocketReady = true
      model.liveFlowSnapshot = liveFlows(running: running, now: now)
    }

    private func quota(
      _ agent: String, _ plan: String, _ fiveHour: Double, _ week: Double, _ now: Date
    ) -> AgentQuotaSnapshot {
      AgentQuotaSnapshot(
        agentId: agent,
        status: .ok,
        planLabel: plan,
        windows: [
          .init(id: "5h", label: "5h", remainingPercent: fiveHour, resetsAt: now.addingTimeInterval(7200)),
          .init(id: "7d", label: "7d", remainingPercent: week, resetsAt: now.addingTimeInterval(172_800)),
        ],
        source: "oauth",
        detail: nil,
        fetchedAt: now
      )
    }

    private func vm(
      _ index: Int, profile: String, agent: String, memory: Double?, startedAgo: TimeInterval,
      stale: Bool = false, running: Bool = true, now: Date
    ) -> VMInstanceSnapshot {
      VMInstanceSnapshot(
        sessionId: "session-\(index)",
        pid: Int32(4200 + index),
        status: running ? .running : .exited,
        mode: .run,
        workspacePath: workspaces[index].path,
        workspaceName: workspaces[index].lastPathComponent,
        profile: profile,
        primaryAgent: agent,
        configurations: [agent],
        image: "ghcr.io/jimmyrogue/agentc:latest",
        runtime: "docker",
        startedAt: now.addingTimeInterval(-startedAgo),
        endedAt: running ? nil : now.addingTimeInterval(-startedAgo + 1200),
        durationSeconds: Int(running ? startedAgo : 1200),
        exitCode: running ? nil : 0,
        errorMessage: nil,
        cpuPercent: memory == nil ? nil : 12.4,
        memoryMB: memory,
        guestHostname: "devbox",
        guestIP: "10.0.2.15",
        exitCountryCode: "US",
        exitIP: "203.0.113.24",
        usesDoH443: true,
        staleReason: stale ? .workspaceProfileChanged : nil
      )
    }

    private func traces(now: Date) -> [HostMCPTraceRecord] {
      let rows: [(String, String, Bool, HostMCPCallStatus, Int, String?)] = [
        ("xcode", "xcode_build", false, .ok, 48_200, nil),
        ("git", "git_fetch", true, .ok, 1320, nil),
        ("device", "device_screenshot", true, .error, 2100, "No connected device"),
        ("browser", "browser_capture_page", true, .ok, 3400, nil),
        ("git", "git_push", false, .denied, 12, "Denied by user"),
      ]
      return rows.enumerated().map { index, row in
        HostMCPTraceRecord(
          id: "trace-\(index)",
          sessionId: "session-0",
          workspacePath: workspaces[0].path,
          workspaceName: workspaces[0].lastPathComponent,
          profile: "claude-us",
          agent: "claude",
          pack: row.0,
          toolName: row.1,
          readOnly: row.2,
          argumentsJSON: #"{"scheme":"Storefront","configuration":"Debug"}"#,
          approval: row.3 == .denied ? .deny : (row.2 ? .autoReadOnly : .session),
          status: row.3,
          startedAt: now.addingTimeInterval(Double(-90 * (index + 1))),
          finishedAt: now.addingTimeInterval(Double(-90 * (index + 1)) + 2),
          durationMs: row.4,
          resultPreview: "Build complete",
          resultBytes: 5120,
          errorMessage: row.5
        )
      }
    }

    private func liveFlows(running: [VMInstanceSnapshot], now: Date) -> LiveFlowStageSnapshot {
      var flows = LiveFlowStore()
      let rows: [(LiveFlowChannel, LiveFlowPhase, String, Int64)] = [
        (.network, .responding, "api.anthropic.com", 48_120),
        (.network, .done, "registry.npmjs.org", 921_000),
        (.dns, .done, "github.com", 320),
        (.mcp, .done, "xcode_build", 5200),
        (.hostBridge, .failed, "adb devices", 180),
      ]
      for (index, row) in rows.enumerated() {
        flows.ingest(
          LiveFlowEvent(
            id: "flow-\(index)",
            timestamp: now.addingTimeInterval(Double(index - rows.count)),
            sessionId: "session-\(index % 2)",
            workspacePath: workspaces[index % 2].path,
            workspaceName: workspaces[index % 2].lastPathComponent,
            profile: index % 2 == 0 ? "claude-us" : "default",
            agent: index % 2 == 0 ? "claude" : "codex",
            channel: row.0,
            phase: row.1,
            title: row.2,
            targetKey: "\(row.0.rawValue):\(row.2)",
            targetLabel: row.2,
            bytesUp: 2048,
            bytesDown: row.3,
            durationMs: 120 * (index + 1)
          )
        )
      }
      return flows.buildSnapshot(runningVMs: running, now: now)
    }

    private func seedTelemetry() {
      let now = Date()
      let hosts = ["api.anthropic.com", "registry.npmjs.org", "github.com", "pypi.org"]
      for hour in 0..<18 {
        for (index, host) in hosts.enumerated() where (hour + index) % 3 != 0 {
          store.recordEvent(
            TelemetryEvent(
              timestamp: now.addingTimeInterval(Double(-3600 * hour - 60 * index)),
              sessionId: "session-0",
              workspacePath: workspaces[0].path,
              kind: index == 2 ? .dns : .network,
              title: "\(host):443",
              detail: "🇯🇵 东京专线-01 → 🇺🇸 落地-ISP",
              host: host,
              port: 443,
              method: "TCP",
              durationMs: 80 + 13 * index,
              bytes: 4096 * (index + 1) * (hour % 5 + 1),
              ok: !(hour == 3 && index == 1)
            )
          )
        }
      }

      let projectDir = profilesDir.appendingPathComponent(
        "claude-us/home/.claude/projects/-workspace-storefront-ios", isDirectory: true)
      try? FileManager.default.createDirectory(at: projectDir, withIntermediateDirectories: true)
      let commands = ["swift test --filter Cart", "git status", "rg TODO Sources", "npm run lint"]
      var lines: [String] = []
      for hour in 0..<16 {
        let stamp = FastISO8601.formatBasic(now.addingTimeInterval(Double(-3600 * hour - 120)))
        let command = commands[hour % commands.count]
        let output = 900 + 420 * (hour * 7 % 5)
        lines.append(
          #"{"timestamp":"\#(stamp)","type":"assistant","cwd":"\#(workspaces[0].path)","message":{"id":"msg_\#(hour)","model":"claude-opus-5-6","usage":{"input_tokens":\#(output * 3),"output_tokens":\#(output),"cache_read_input_tokens":\#(output * 9)},"content":[{"type":"tool_use","id":"toolu_\#(hour)","name":"Bash","input":{"command":"\#(command)"}}]}}"#
        )
        if hour == 2 {
          lines.append(
            #"{"timestamp":"\#(stamp)","type":"user","cwd":"\#(workspaces[0].path)","message":{"content":[{"type":"tool_result","tool_use_id":"toolu_\#(hour)","is_error":true,"content":"Exit code 1: no matches"}]}}"#
          )
        }
      }
      try? Data((lines.joined(separator: "\n") + "\n").utf8)
        .write(to: projectDir.appendingPathComponent("session.jsonl"))
    }
  }
#endif
