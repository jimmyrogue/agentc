#if os(macOS) && canImport(SwiftUI) && canImport(AppKit)
  import SwiftUI

  struct NativeRootView: View {
    @Bindable var model: NativeAppModel
    /// Off in tests: start-up touches the real CLI link, approval folder and installed app.
    var runsStartup = true
    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    @State private var proxyStatusHovered = false
    @Namespace private var sidebarNamespace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isProxyActive: Bool {
      guard let proxy = model.proxyStatus else { return false }
      return proxy.enabled && !proxy.nodes.isEmpty
    }

    private var currentNetworkCountryCode: String? {
      if let cc = model.personaDetection?.countryCode, !cc.isEmpty {
        return cc.uppercased()
      }
      if let cc = model.proxyTestResult?.countryCode, !cc.isEmpty {
        return cc.uppercased()
      }
      if let cc = model.proxyStatus?.cachedRouteCountryCode, !cc.isEmpty {
        return cc.uppercased()
      }
      if let inferred = CountryFlagHelper.inferCountryCode(from: model.proxyStatus?.selectedNode) {
        return inferred
      }
      if let cc = model.activeProfileIdentity?.boundCountryCode, !cc.isEmpty {
        return cc.uppercased()
      }
      return nil
    }

    private var currentNetworkLatencyMs: Int? {
      guard let test = model.proxyTestResult, test.ok else { return nil }
      return test.apiLatencyMs ?? test.httpLatencyMs ?? test.dnsLatencyMs
    }

    private var toolbarProxyLabel: String {
      guard isProxyActive else {
        return model.L("防封未开启", "Shield Off")
      }
      var suffixParts: [String] = []
      if let cc = currentNetworkCountryCode {
        suffixParts.append(cc)
      }
      if let ms = currentNetworkLatencyMs {
        suffixParts.append("\(ms)ms")
      }
      if suffixParts.isEmpty {
        return model.L("防封已开", "Shield On")
      }
      return model.L(
        "防封 · \(suffixParts.joined(separator: " "))",
        "Shield · \(suffixParts.joined(separator: " "))"
      )
    }

    private var isRefreshingPage: Bool {
      if model.isRefreshing { return true }
      return model.route == .agents
        && (model.isFetchingLatestAgentVersions
          || !model.loadingQuotaProfiles.isEmpty
          || !model.probingAgentProfiles.isEmpty)
    }

    private var runtimeShortLabel: String {
      let raw = (model.vmSnapshot?.runtimeName ?? model.overview?.runtime ?? "container")
        .lowercased()
      if raw.contains("docker") {
        return "Docker"
      }
      return "Apple Container"
    }

    private var isRuntimeReady: Bool {
      model.setupStatus?.ready != false
    }

    private var currentRouteTitle: String {
      switch model.route {
      case .workspaces, .sandboxes:
        return model.L("工作台", "Projects")
      case .macOSVMs:
        return model.L("虚拟 Mac", "macOS VMs")
      case .agents:
        return model.L("账号与认证", "Accounts")
      case .hostMCP, .translator:
        return model.L("高级", "Advanced")
      case .proxy:
        return model.L("网络与围栏", "Network")
      case .routing:
        return model.L("监控 · 流量", "Activity · Traffic")
      case .monitor:
        return model.L("监控", "Activity")
      }
    }

    private var isAdvancedRoute: Bool {
      model.route == .hostMCP || model.route == .translator
    }

    var body: some View {
      ZStack(alignment: .bottom) {
        NavigationSplitView(columnVisibility: $columnVisibility) {
          sidebarPane
            .frame(minWidth: 196, maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .navigationSplitViewColumnWidth(min: 204, ideal: 212, max: 236)
            .toolbar(removing: .sidebarToggle)
        } detail: {
          VStack(spacing: 0) {
            if model.shouldShowUpdateBanner {
              topUpdateBanner
                .transition(NativeMotion.disclosureTransition(reduceMotion: reduceMotion))
            }

            if isAdvancedRoute {
              advancedSectionTabBar
            }

            activeDetailRoute
              .nativeContentSwap(detailRoute)
              .frame(minWidth: 620, maxWidth: .infinity, maxHeight: .infinity)
              .background(NativePalette.canvas)
          }
          .background(NativePalette.canvas)
        }
        .navigationSplitViewStyle(.balanced)
        .id(model.themeRevision)

        if let toast = model.toast {
          toastOverlay(toast)
        }
      }
      .background(NativePalette.canvas.ignoresSafeArea())
      .preferredColorScheme(model.appearanceMode.preferredColorScheme)
      .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
      .animation(
        NativeMotion.resolved(NativeMotion.disclosure, reduceMotion: reduceMotion),
        value: model.shouldShowUpdateBanner
      )
      .animation(NativeMotion.resolved(NativeMotion.toast, reduceMotion: reduceMotion), value: model.toast)
      .frame(minWidth: 960, minHeight: 620)
      .environment(\.nativeIsChinese, model.isChinese)
      .toolbar {
        ToolbarItem(placement: .navigation) {
          Button {
            NativeMotion.run(NativeMotion.disclosure, reduceMotion: reduceMotion) {
              columnVisibility = (columnVisibility == .detailOnly) ? .all : .detailOnly
            }
          } label: {
            PhosphorIcon(.sidebarSimple, size: .lg)
          }
          .buttonStyle(NativeIconButtonStyle())
          .focusEffectDisabled()
          .help(model.L("切换侧边栏", "Toggle Sidebar"))
        }

        // The title is text, not a control, so it stays out of the glass capsule around buttons.
        if #available(macOS 26.0, *) {
          ToolbarItem(placement: .navigation) { toolbarTitle }
            .sharedBackgroundVisibility(.hidden)
        } else {
          ToolbarItem(placement: .navigation) { toolbarTitle }
        }

        ToolbarItem(placement: .principal) {
          Spacer()
        }

        ToolbarItemGroup(placement: .primaryAction) {
          // The sidebar row already shows this, so the button is only needed without a sidebar.
          if columnVisibility == .detailOnly {
            shieldStatusButton
          }

          Button {
            Task { await model.refreshCurrentPage() }
          } label: {
            if isRefreshingPage {
              ProgressView().controlSize(.mini)
            } else {
              PhosphorIcon(.arrowsClockwise, size: .md)
            }
          }
          .buttonStyle(NativeIconButtonStyle())
          .focusEffectDisabled()
          .disabled(isRefreshingPage)
          .help(model.L("刷新 (⌘R)", "Refresh (⌘R)"))

          Button {
            model.showOverviewDialog = true
          } label: {
            PhosphorIcon(.pulse, size: .md)
          }
          .buttonStyle(NativeIconButtonStyle())
          .focusEffectDisabled()
          .keyboardShortcut("i", modifiers: [.command, .option])
          .help(model.L("概览 (⌥⌘I)", "Overview (⌥⌘I)"))
        }
      }
      .task {
        if runsStartup { await model.initialLoad() }
      }
      .sheet(isPresented: $model.isShowingWorkspaceDetailDialog) {
        NativeWorkspaceDetailDialog(model: model)
      }
      .sheet(isPresented: $model.showOverviewDialog) {
        NativeSystemOverviewDialog(model: model)
      }
      .sheet(isPresented: $model.isShowingProjectSettings) {
        ProjectSettingsSheet(model: model)
      }
      .sheet(isPresented: $model.showPreferencesSheet) {
        NativePreferencesSheet(model: model)
      }
      .sheet(isPresented: $model.showReadinessGuide) {
        NativeFirstRunOnboardingSheet(model: model)
      }
      .sheet(isPresented: $model.isShowingAccountWizard) {
        NativeAccountOnboardingSheet(model: model)
      }
      .sheet(item: $model.pendingHostBridgeRequest) { req in
        HostBridgeApprovalSheet(model: model, request: req)
      }
    }

    private var toolbarTitle: some View {
      Text(currentRouteTitle)
        .font(.ui(.heading, .semibold))
        .foregroundStyle(NativePalette.textPrimary)
        .lineLimit(1)
        .fixedSize(horizontal: true, vertical: false)
    }

    private var shieldStatusButton: some View {
      Button {
        selectRoute(.proxy) { model.openProxy() }
      } label: {
        HStack(spacing: 6) {
          PhosphorIcon(.shieldCheck, size: .md)
            .foregroundStyle(isProxyActive ? NativePalette.success : NativePalette.warning)

          Text(toolbarProxyLabel)
            .font(.ui(.callout, .medium).monospacedDigit())
            .foregroundStyle(
              proxyStatusHovered ? NativePalette.textPrimary : NativePalette.textSecondary
            )
            .lineLimit(1)
        }
        .padding(.horizontal, 8)
        .frame(height: NativeMetrics.controlHeight)
        .background(
          RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
            .fill(proxyStatusHovered ? NativePalette.surfaceSubtle : Color.clear)
        )
        .contentShape(RoundedRectangle(cornerRadius: NativeMetrics.controlRadius))
      }
      .buttonStyle(NativeScalePressButtonStyle(scale: 0.98))
      .focusEffectDisabled()
      .animation(NativeMotion.hover, value: proxyStatusHovered)
      .onHover { proxyStatusHovered = $0 }
      .help(model.L("防封网络", "Network Shield"))
    }

    private var sidebarPane: some View {
      let workspaceCount = model.workspaces?.workspaces.count ?? 0
      let runningCount = model.runningVMCount
      let macOSVMCount = model.macOSVMProfiles.count
      let macOSVMRunningCount = model.macOSVMActivePIDs.count
      let profileCount = model.profiles?.profiles.count ?? 0
      let activeFlows = model.liveFlowSnapshot.activeCount
      let proxyEnabled = isProxyActive
      let countryCode = currentNetworkCountryCode
      let seatbeltReady = FileManager.default.isExecutableFile(atPath: SeatbeltNetworkFence.sandboxExecPath)

      return VStack(spacing: 0) {
        // Focused sidebar built around Local Fast Mode, Native macOS VMs, and Network Shield.
        // Not a scroll view: six compact rows always fit and keep macOS 15 titlebar hit-testing exact.
        VStack(alignment: .leading, spacing: 4) {
          NativeSidebarRow(
            title: model.L("工作台", "Projects"),
            phosphor: .folderSimple,
            isSelected: model.route == .workspaces || model.route == .sandboxes,
            selectionNamespace: sidebarNamespace,
            action: { selectRoute(.workspaces) }
          ) {
            if runningCount > 0 {
              Text(model.L("\(runningCount) 运行", "\(runningCount) live"))
                .foregroundStyle(NativePalette.success)
                .contentTransition(reduceMotion ? .identity : .numericText())
            } else if workspaceCount > 0 {
              Text("\(workspaceCount)")
            }
          }

          NativeSidebarRow(
            title: model.L("虚拟 Mac", "macOS VMs"),
            phosphor: .appWindow,
            isSelected: model.route == .macOSVMs,
            selectionNamespace: sidebarNamespace,
            action: { selectRoute(.macOSVMs) { model.refreshMacOSVMs() } }
          ) {
            if macOSVMRunningCount > 0 {
              Text(model.L("\(macOSVMRunningCount)/2 运行", "\(macOSVMRunningCount)/2 live"))
                .foregroundStyle(NativePalette.success)
                .contentTransition(reduceMotion ? .identity : .numericText())
            } else if macOSVMCount > 0 {
              Text("\(macOSVMCount)")
            }
          }

          NativeSidebarRow(
            title: model.L("账号", "Accounts"),
            phosphor: .userCircle,
            isSelected: model.route == .agents,
            selectionNamespace: sidebarNamespace,
            action: { selectRoute(.agents) { model.openAgents(model.agentsTab) } }
          ) {
            if profileCount > 0 {
              Text("\(profileCount)")
            }
          }

          NativeSidebarRow(
            title: model.L("网络", "Network"),
            phosphor: .shieldCheck,
            isSelected: model.route == .proxy,
            selectionNamespace: sidebarNamespace,
            action: { selectRoute(.proxy) { model.openProxy() } }
          ) {
            Text(
              proxyEnabled
                ? (countryCode ?? model.L("已开", "On"))
                : model.L("未开", "Off")
            )
            .foregroundStyle(proxyEnabled ? NativePalette.success : NativePalette.textTertiary)
          }

          NativeSidebarRow(
            title: model.L("监控", "Activity"),
            phosphor: .chartBar,
            isSelected: model.route == .monitor || model.route == .routing,
            selectionNamespace: sidebarNamespace,
            action: { selectRoute(.monitor) { model.openMonitor(model.monitorTab) } }
          ) {
            if activeFlows > 0 {
              Text("\(activeFlows)")
                .foregroundStyle(NativePalette.accent)
                .contentTransition(reduceMotion ? .identity : .numericText())
            }
          }

          NativeSidebarRow(
            title: model.L("高级", "Advanced"),
            phosphor: .slidersHorizontal,
            isSelected: isAdvancedRoute,
            selectionNamespace: sidebarNamespace,
            action: {
              if !isAdvancedRoute {
                selectRoute(.translator) { model.openExtensions(model.extensionsTab) }
              }
            }
          ) {
            if model.translatorConfig.enabled {
              Text(model.L("翻译", "Trans"))
                .foregroundStyle(NativePalette.accent)
            }
          }
        }
        .animation(
          NativeMotion.resolved(NativeMotion.tabIndicator, reduceMotion: reduceMotion),
          value: detailRoute
        )
        .padding(.horizontal, 8)
        .padding(.top, 8)
        .padding(.bottom, 12)

        Spacer(minLength: 0)

        NativeDivider()
          .padding(.horizontal, 12)

        HStack(spacing: 6) {
          NativeStatusDot(
            color: (seatbeltReady && (proxyEnabled || isRuntimeReady))
              ? NativePalette.success
              : NativePalette.warning
          )
          Text(
            seatbeltReady
              ? model.L("本地围栏就绪", "Fence Ready")
              : runtimeShortLabel
          )
          .font(.ui(.callout))
          .foregroundStyle(NativePalette.textSecondary)
          .lineLimit(1)
          .fixedSize(horizontal: true, vertical: false)

          Spacer(minLength: 4)

          Button {
            model.openPreferences(.appearance)
          } label: {
            PhosphorIcon(.sparkle, size: .md)
          }
          .buttonStyle(
            NativeIconButtonStyle(
              isActive: model.showPreferencesSheet && model.preferencesTab == .appearance
            )
          )
          .focusEffectDisabled()
          .help(model.L("切换外观与 Rex 主题", "Appearance & Rex Themes"))

          Button {
            model.openPreferences(.general)
          } label: {
            PhosphorIcon(.gearSix, size: .md)
          }
          .buttonStyle(
            NativeIconButtonStyle(
              isActive: model.showPreferencesSheet && model.preferencesTab != .appearance
            )
          )
          .focusEffectDisabled()
          .help(model.L("设置与高级工具 (⌘,)", "Settings & Advanced Tools (⌘,)"))
        }
        .padding(.horizontal, 12)
        .frame(height: 40)
      }
      .background(NativePalette.sidebar.ignoresSafeArea())
    }

    private var advancedSectionTabBar: some View {
      VStack(spacing: 0) {
        HStack(spacing: 12) {
          NativeSegmentedControl(
            selection: Binding<NativeRoute>(
              get: { model.route == .hostMCP ? .hostMCP : .translator },
              set: { next in
                if next == .hostMCP {
                  selectRoute(.hostMCP) { model.openHostMCP(model.hostMCPTab) }
                } else {
                  selectRoute(.translator) { model.openExtensions(model.extensionsTab) }
                }
              }
            ),
            options: [
              .init(value: .translator, title: model.L("自动翻译与扩展", "Translation & Extensions")),
              .init(value: .hostMCP, title: model.L("宿主机 MCP", "Host MCP")),
            ]
          )

          Spacer(minLength: 8)

          Text(
            model.route == .hostMCP
              ? model.L("仅在隔离 VM 模式下生效", "Isolated VM mode only")
              : model.L("本地极速与隔离 VM 均可用", "Works in Local Fast & Isolated VM")
          )
          .font(.ui(.callout))
          .foregroundStyle(NativePalette.textSecondary)
          .lineLimit(1)
        }
        .padding(.horizontal, NativeMetrics.pagePadding)
        .frame(height: 44)
        .background(NativePalette.surfaceSubtle)

        NativeDivider()
      }
    }

    /// Projects and sandboxes are two tabs of one page, so moving between them is not a page change.
    private var detailRoute: NativeRoute {
      model.route == .sandboxes ? .workspaces : model.route
    }

    @ViewBuilder
    private var activeDetailRoute: some View {
      switch model.route {
      case .workspaces, .sandboxes:
        NativeHomeView(model: model)
      case .macOSVMs:
        NativeMacOSVMView(model: model)
      case .routing:
        NativeRoutingView(model: model)
      case .monitor:
        NativeMonitorView(model: model)
      case .agents:
        NativeAgentsView(model: model)
      case .hostMCP:
        NativeHostMCPWorkbenchView(model: model)
      case .translator:
        NativeTranslatorView(model: model)
      case .proxy:
        GlobalProxySettingsPane(model: model)
      }
    }

    @ViewBuilder
    private var topUpdateBanner: some View {
      VStack(spacing: 0) {
        HStack(spacing: 8) {
          if model.isInstallingUpdate {
            ProgressView()
              .controlSize(.small)
            Text(model.updateStageLabel())
              .font(.ui(.callout, .medium))
              .foregroundStyle(NativePalette.textPrimary)
              .lineLimit(1)
            ProgressView(value: model.updateProgress, total: 1.0)
              .progressViewStyle(.linear)
              .tint(NativePalette.accent)
              .frame(maxWidth: 180)
            Spacer(minLength: 8)
          } else if let update = model.availableUpdate {
            PhosphorIcon(.downloadSimple, size: .md)
              .foregroundStyle(NativePalette.accent)

            Text(model.L("有新版本", "Update available"))
              .font(.ui(.callout, .semibold))
              .foregroundStyle(NativePalette.textPrimary)

            Text(update.displayVersion)
              .font(.ui(.callout).monospacedDigit())
              .foregroundStyle(NativePalette.textSecondary)
              .lineLimit(1)
              .truncationMode(.middle)

            Spacer(minLength: 8)

            Button {
              Task { await model.installAvailableUpdate() }
            } label: {
              Text(model.L("更新", "Update"))
            }
            .buttonStyle(NativePrimaryButtonStyle(compact: true))
            .focusEffectDisabled()

            Button {
              NativeMotion.run(NativeMotion.disclosure, reduceMotion: reduceMotion) {
                model.dismissAvailableUpdate()
              }
            } label: {
              PhosphorIcon(.x, size: .sm)
            }
            .buttonStyle(NativeIconButtonStyle(compact: true))
            .focusEffectDisabled()
            .help(model.L("忽略此版本", "Dismiss"))
          }
        }
        .padding(.horizontal, NativeMetrics.pagePadding)
        .frame(height: 36)
        .background(NativePalette.accentSubtle, ignoresSafeAreaEdges: [])

        NativeDivider()
      }
    }

    private func selectRoute(_ target: NativeRoute, perform: (() -> Void)? = nil) {
      guard model.route != target else {
        perform?()
        return
      }
      if let perform {
        perform()
      } else {
        model.route = target
      }
    }

    private func toastOverlay(_ toast: NativeToast) -> some View {
      HStack(spacing: 8) {
        PhosphorIcon(toast.isError ? .warning : .checkCircle, size: .md)
          .foregroundStyle(toast.isError ? NativePalette.danger : NativePalette.success)
        Text(toast.message)
          .font(.ui(.body, .medium))
          .foregroundStyle(NativePalette.textPrimary)
          .lineLimit(2)
      }
      .padding(.horizontal, 12)
      .padding(.vertical, 8)
      .background(
        NativePalette.surface,
        in: RoundedRectangle(cornerRadius: NativeMetrics.cardRadius)
      )
      .overlay(
        RoundedRectangle(cornerRadius: NativeMetrics.cardRadius)
          .strokeBorder(NativePalette.borderStrong, lineWidth: 1)
      )
      .shadow(color: .black.opacity(0.12), radius: 8, y: 3)
      .padding(.bottom, 16)
      .transition(NativeMotion.toastTransition(reduceMotion: reduceMotion))
    }
  }

  private struct HostBridgeApprovalSheet: View {
    var model: NativeAppModel
    let request: HostBridgeApprovalRequest
    @State private var dontAskAgain = false
    @State private var keyboardUnlocked = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var commandLine: String {
      if request.arguments.isEmpty { return request.command }
      return ([request.command] + request.arguments).joined(separator: " ")
    }

    var body: some View {
      VStack(spacing: 0) {
        NativeDialogHeader(
          model.L("在本机运行命令？", "Run on this Mac?"),
          subtitle: request.workspaceName,
          onClose: nil,
          leading: {
            PhosphorIcon(.terminal, size: .lg)
              .foregroundStyle(NativePalette.textPrimary)
          },
          trailing: {
            if !keyboardUnlocked {
              NativeBadge(
                text: model.L("请稍候", "Wait 1s"),
                color: NativePalette.textSecondary
              )
              .transition(NativeMotion.popTransition(reduceMotion: reduceMotion, scale: 0.95))
            }
          }
        )

        VStack(alignment: .leading, spacing: 12) {
          NativeSection {
            Text(commandLine)
              .font(.ui(.callout, .medium, mono: true))
              .foregroundStyle(NativePalette.textPrimary)
              .textSelection(.enabled)
              .lineLimit(4)
              .frame(maxWidth: .infinity, alignment: .leading)
              .padding(.horizontal, NativeMetrics.rowPadH)
              .padding(.vertical, 8)
              .background(NativePalette.surfaceCode)

            NativeDivider()

            HStack(spacing: 8) {
              Text(model.L("目录", "Folder"))
                .font(.ui(.callout))
                .foregroundStyle(NativePalette.textSecondary)
              Spacer(minLength: 8)
              Text(request.hostPath)
                .font(.ui(.callout, mono: true))
                .foregroundStyle(NativePalette.textPrimary)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(request.hostPath)
            }
            .padding(.horizontal, NativeMetrics.rowPadH)
            .frame(minHeight: 34)

            if let reason = request.reason, !reason.isEmpty {
              NativeDivider()
              HStack(alignment: .top, spacing: 8) {
                Text(model.L("用途", "Reason"))
                  .font(.ui(.callout))
                  .foregroundStyle(NativePalette.textSecondary)
                Spacer(minLength: 8)
                Text(reason)
                  .font(.ui(.callout))
                  .foregroundStyle(NativePalette.textPrimary)
                  .multilineTextAlignment(.trailing)
                  .lineLimit(3)
              }
              .padding(.horizontal, NativeMetrics.rowPadH)
              .padding(.vertical, 8)
            }
          }

          HStack(spacing: 8) {
            Text(
              model.L(
                "不受沙箱隔离",
                "Runs outside the sandbox"
              )
            )
            .font(.ui(.callout))
            .foregroundStyle(NativePalette.textSecondary)
            Spacer(minLength: 6)
            Toggle(isOn: $dontAskAgain) {
              Text(model.L("记住选择", "Remember choice"))
                .font(.ui(.callout))
                .foregroundStyle(NativePalette.textSecondary)
            }
            .toggleStyle(.checkbox)
          }
          .padding(.horizontal, 2)
        }
        .padding(16)

        NativeDialogFooter(
          leading: {
            if keyboardUnlocked {
              Button(model.L("拒绝", "Deny")) {
                model.decideHostBridgeRequest(.deny, rememberAsDefault: dontAskAgain)
              }
              .buttonStyle(NativeDestructiveButtonStyle())
              .keyboardShortcut(.cancelAction)
            } else {
              Button(model.L("拒绝", "Deny")) {
                model.decideHostBridgeRequest(.deny, rememberAsDefault: dontAskAgain)
              }
              .buttonStyle(NativeDestructiveButtonStyle())
            }
          },
          trailing: {
            Button(model.L("仅本次", "Once")) {
              model.decideHostBridgeRequest(.once, rememberAsDefault: dontAskAgain)
            }
            .buttonStyle(NativeSecondaryButtonStyle())

            Button(model.L("本会话", "Session")) {
              model.decideHostBridgeRequest(.session, rememberAsDefault: dontAskAgain)
            }
            .buttonStyle(NativeSecondaryButtonStyle())

            if keyboardUnlocked {
              Button(model.L("始终允许", "Always")) {
                model.decideHostBridgeRequest(.always, rememberAsDefault: dontAskAgain)
              }
              .buttonStyle(NativePrimaryButtonStyle())
              .keyboardShortcut(.defaultAction)
            } else {
              Button(model.L("始终允许", "Always")) {
                model.decideHostBridgeRequest(.always, rememberAsDefault: dontAskAgain)
              }
              .buttonStyle(NativePrimaryButtonStyle())
            }
          }
        )
      }
      .frame(width: 480)
      .fixedSize(horizontal: false, vertical: true)
      .background(NativePalette.canvas)
      .task(id: request.id) {
        keyboardUnlocked = false
        try? await Task.sleep(for: .seconds(1))
        if !Task.isCancelled {
          NativeMotion.run(NativeMotion.selection, reduceMotion: reduceMotion) {
            keyboardUnlocked = true
          }
        }
      }
    }
  }
#endif
