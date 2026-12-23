#if os(macOS) && canImport(SwiftUI) && canImport(AppKit)
  import SwiftUI

  struct NativeRootView: View {
    @Bindable var model: NativeAppModel
    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    @State private var proxyStatusHovered = false
    @State private var overviewBtnHovered = false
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
      case .workspaces:
        return model.L("项目", "Projects")
      case .sandboxes:
        return model.L("运行沙箱", "Sandboxes")
      case .agents:
        return model.L("AI 账号", "AI Accounts")
      case .hostMCP:
        return model.L("宿主机 MCP", "Host MCP")
      case .translator:
        return model.L("Claude 扩展", "Claude Extensions")
      case .proxy:
        return model.L("防封网络", "Network Shield")
      case .routing:
        return model.L("实时流量", "Live Traffic")
      case .monitor:
        return model.L("用量日志", "Usage & Logs")
      }
    }

    private var currentRouteMeta: String? {
      switch model.route {
      case .workspaces:
        if model.workspacesTab == .sandboxes {
          if let snapshot = model.vmSnapshot, !snapshot.running.isEmpty {
            let memLabel = snapshot.totalMemoryMB >= 1024
              ? String(format: "%.2f GB", snapshot.totalMemoryMB / 1024.0)
              : "\(Int(snapshot.totalMemoryMB.rounded())) MB"
            return "\(snapshot.running.count) · \(memLabel)"
          }
          return nil
        }
        let count = model.workspaces?.workspaces.count ?? 0
        return count > 0 ? "\(count)" : nil
      case .sandboxes:
        guard let snapshot = model.vmSnapshot else { return nil }
        let runningCount = snapshot.running.count
        guard runningCount > 0 else { return nil }
        let memLabel = snapshot.totalMemoryMB >= 1024
          ? String(format: "%.2f GB", snapshot.totalMemoryMB / 1024.0)
          : "\(Int(snapshot.totalMemoryMB.rounded())) MB"
        return "\(runningCount) · \(memLabel)"
      case .agents:
        let count = model.profiles?.profiles.count ?? 0
        return count > 0 ? "\(count)" : nil
      case .hostMCP:
        return nil
      case .translator:
        let enabledCount = [
          model.translatorConfig.enabled,
          model.extensionsConfig.privacy.enabled,
          model.extensionsConfig.statusLine.enabled,
          model.extensionsConfig.notifications.enabled,
        ].filter { $0 }.count
        return "\(enabledCount)/4"
      case .proxy:
        return isProxyActive ? currentNetworkCountryCode : nil
      case .routing:
        let active = model.liveFlowSnapshot.activeCount
        return active > 0 ? "\(active)" : nil
      case .monitor:
        return nil
      }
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
            Divider()

            if model.shouldShowUpdateBanner {
              topUpdateBanner
                .transition(NativeMotion.disclosureTransition(reduceMotion: reduceMotion))
            }

            activeDetailRoute
              .frame(minWidth: 620, maxWidth: .infinity, maxHeight: .infinity)
              .background(NativePalette.canvas)
          }
          .background(NativePalette.canvas)
        }
        .navigationSplitViewStyle(.balanced)

        if let toast = model.toast {
          toastOverlay(toast)
        }
      }
      .background(NativePalette.canvas.ignoresSafeArea())
      .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
      .animation(
        reduceMotion ? NativeMotion.reducedFade : NativeMotion.disclosure,
        value: model.shouldShowUpdateBanner
      )
      .animation(
        reduceMotion ? NativeMotion.reducedFade : NativeMotion.disclosure,
        value: model.isInspectorPresented
      )
      .animation(reduceMotion ? NativeMotion.reducedFade : NativeMotion.toast, value: model.toast)
      .frame(minWidth: 960, minHeight: 620)
      .toolbar {
        ToolbarItem(placement: .navigation) {
          HStack(spacing: 10) {
            Button {
              NativeMotion.run(NativeMotion.disclosure, reduceMotion: reduceMotion) {
                columnVisibility = (columnVisibility == .detailOnly) ? .all : .detailOnly
              }
            } label: {
              PhosphorIcon(.sidebarSimple, size: 15)
            }
            .buttonStyle(NativeIconButtonStyle())
            .focusEffectDisabled()
            .help(model.L("切换侧边栏", "Toggle Sidebar"))

            HStack(alignment: .firstTextBaseline, spacing: 6) {
              Text(currentRouteTitle)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(NativePalette.textPrimary)
                .lineLimit(1)

              if let meta = currentRouteMeta, !meta.isEmpty {
                Text(meta)
                  .font(.system(size: 11.5).monospacedDigit())
                  .foregroundStyle(NativePalette.textTertiary)
                  .lineLimit(1)
              }
            }
            .fixedSize(horizontal: true, vertical: false)
          }
        }

        ToolbarItem(placement: .principal) {
          Spacer()
        }

        ToolbarItemGroup(placement: .primaryAction) {
          Button {
            selectRoute(.proxy) { model.openProxy() }
          } label: {
            HStack(spacing: 6) {
              PhosphorIcon(.shieldCheck, size: 14)
                .foregroundStyle(isProxyActive ? NativePalette.success : NativePalette.warning)

              Text(toolbarProxyLabel)
                .font(.system(size: 12, weight: .medium).monospacedDigit())
                .foregroundStyle(
                  proxyStatusHovered ? NativePalette.textPrimary : NativePalette.textSecondary
                )
                .lineLimit(1)
            }
            .padding(.horizontal, 9)
            .frame(height: NativeMetrics.controlHeight)
            .background(
              RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
                .fill(proxyStatusHovered ? NativePalette.surface : Color.clear)
            )
            .overlay(
              RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
                .strokeBorder(
                  proxyStatusHovered ? NativePalette.border : Color.clear,
                  lineWidth: 1
                )
            )
            .contentShape(RoundedRectangle(cornerRadius: NativeMetrics.controlRadius))
          }
          .buttonStyle(NativeScalePressButtonStyle(scale: 0.98))
          .focusEffectDisabled()
          .animation(NativeMotion.hover, value: proxyStatusHovered)
          .onHover { proxyStatusHovered = $0 }
          .help(model.L("防封网络状态，点击管理节点", "Network Shield status — click to manage"))

          Button {
            model.isChinese.toggle()
          } label: {
            PhosphorIcon(.translate, size: 14)
          }
          .buttonStyle(NativeIconButtonStyle())
          .focusEffectDisabled()
          .help(model.L("切换语言 (中 / EN)", "Switch Language (EN / 中文)"))

          Button {
            Task { await model.refreshAll(showFeedback: true) }
          } label: {
            PhosphorIcon(.arrowsClockwise, size: 14)
          }
          .buttonStyle(NativeIconButtonStyle())
          .focusEffectDisabled()
          .disabled(model.isRefreshing)
          .help(model.L("刷新 (⌘R)", "Refresh (⌘R)"))

          Button {
            model.showOverviewDialog = true
          } label: {
            HStack(spacing: 5) {
              PhosphorIcon(.chartBar, size: 14)
                .foregroundStyle(
                  overviewBtnHovered ? NativePalette.textPrimary : NativePalette.textSecondary
                )
              Text(model.L("概览", "Overview"))
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(
                  overviewBtnHovered ? NativePalette.textPrimary : NativePalette.textSecondary
                )
                .lineLimit(1)
            }
            .padding(.horizontal, 9)
            .frame(height: NativeMetrics.controlHeight)
            .background(
              RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
                .fill(overviewBtnHovered ? NativePalette.surface : Color.clear)
            )
            .overlay(
              RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
                .strokeBorder(
                  overviewBtnHovered ? NativePalette.border : Color.clear,
                  lineWidth: 1
                )
            )
            .contentShape(RoundedRectangle(cornerRadius: NativeMetrics.controlRadius))
          }
          .buttonStyle(NativeScalePressButtonStyle(scale: 0.98))
          .focusEffectDisabled()
          .animation(NativeMotion.hover, value: overviewBtnHovered)
          .onHover { overviewBtnHovered = $0 }
          .keyboardShortcut("i", modifiers: [.command, .option])
          .help(model.L("系统概览 (⌥⌘I)", "System Overview (⌥⌘I)"))
        }
      }
      .task {
        await model.initialLoad()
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

    private var sidebarPane: some View {
      let workspaceCount = model.workspaces?.workspaces.count ?? 0
      let runningCount = model.runningVMCount
      let profileCount = model.profiles?.profiles.count ?? 0
      let hostMCPEnabled = model.project?.settings.agent?.hostMCP?.effectiveEnabled ?? true
      let enabledExtensionsCount = [
        model.translatorConfig.enabled,
        model.extensionsConfig.privacy.enabled,
        model.extensionsConfig.statusLine.enabled,
        model.extensionsConfig.notifications.enabled,
      ].filter { $0 }.count
      let activeFlows = model.liveFlowSnapshot.activeCount
      let proxyEnabled = isProxyActive
      let countryCode = currentNetworkCountryCode

      return VStack(spacing: 0) {
        Divider()

        ScrollView(.vertical) {
          VStack(alignment: .leading, spacing: 2) {
            NativeSidebarSectionHeader(
              title: model.L("工作台", "Workspace"),
              topPadding: 4
            )

            NativeSidebarRow(
              title: model.L("项目", "Workspaces"),
              phosphor: .folderSimple,
              isSelected: model.route == .workspaces || model.route == .sandboxes,
              selectionNamespace: sidebarNamespace,
              action: { selectRoute(.workspaces) }
            ) {
              if runningCount > 0 {
                sidebarTrailingLabel(
                  model.L("\(runningCount) 运行", "\(runningCount) run"),
                  isSelected: model.route == .workspaces || model.route == .sandboxes
                )
                .contentTransition(reduceMotion ? .identity : .numericText())
              } else if workspaceCount > 0 {
                sidebarTrailingCount(
                  workspaceCount,
                  isSelected: model.route == .workspaces || model.route == .sandboxes
                )
              }
            }

            NativeSidebarRow(
              title: model.L("AI 账号", "AI Accounts"),
              phosphor: .userCircle,
              isSelected: model.route == .agents,
              selectionNamespace: sidebarNamespace,
              action: { selectRoute(.agents) { model.openAgents(model.agentsTab) } }
            ) {
              if profileCount > 0 {
                sidebarTrailingCount(profileCount, isSelected: model.route == .agents)
              }
            }

            NativeSidebarRow(
              title: model.L("宿主机 MCP", "Host MCP"),
              phosphor: .linkSimple,
              isSelected: model.route == .hostMCP,
              selectionNamespace: sidebarNamespace,
              action: { selectRoute(.hostMCP) { model.openHostMCP(model.hostMCPTab) } }
            ) {
              sidebarTrailingLabel(
                hostMCPEnabled ? model.L("已开", "On") : model.L("已关", "Off"),
                isSelected: model.route == .hostMCP
              )
            }

            NativeSidebarRow(
              title: model.L("Claude 扩展", "Extensions"),
              phosphor: .sparkle,
              isSelected: model.route == .translator,
              selectionNamespace: sidebarNamespace,
              action: { selectRoute(.translator) { model.openExtensions() } }
            ) {
              sidebarTrailingLabel(
                enabledExtensionsCount > 0 ? "\(enabledExtensionsCount)/4" : model.L("未开", "Off"),
                isSelected: model.route == .translator
              )
            }

            NativeSidebarSectionHeader(
              title: model.L("网络与观测", "Network & Ops"),
              topPadding: 14
            )

            NativeSidebarRow(
              title: model.L("防封网络", "Network Shield"),
              phosphor: .shieldCheck,
              isSelected: model.route == .proxy,
              selectionNamespace: sidebarNamespace,
              action: { selectRoute(.proxy) { model.openProxy() } }
            ) {
              sidebarTrailingLabel(
                proxyEnabled
                  ? (countryCode ?? model.L("已开", "On"))
                  : model.L("未开", "Off"),
                isSelected: model.route == .proxy
              )
            }

            NativeSidebarRow(
              title: model.L("实时流量", "Live Traffic"),
              phosphor: .graph,
              isSelected: model.route == .routing,
              selectionNamespace: sidebarNamespace,
              action: { selectRoute(.routing) { model.openRouting(model.routingTab) } }
            ) {
              if activeFlows > 0 {
                sidebarTrailingCount(activeFlows, isSelected: model.route == .routing)
                  .contentTransition(reduceMotion ? .identity : .numericText())
              }
            }

            NativeSidebarRow(
              title: model.L("用量日志", "Usage & Logs"),
              phosphor: .chartBar,
              isSelected: model.route == .monitor,
              selectionNamespace: sidebarNamespace,
              action: { selectRoute(.monitor) { model.openMonitor(model.monitorTab) } }
            )
          }
          .padding(.horizontal, 10)
          .padding(.vertical, 12)
        }
        .scrollContentBackground(.hidden)

        Divider()

        HStack(spacing: 6) {
          NativeStatusDot(
            color: isRuntimeReady ? NativePalette.success : NativePalette.warning,
            size: 6
          )
          Text(runtimeShortLabel)
            .font(.system(size: 11.5))
            .foregroundStyle(NativePalette.textSecondary)
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)

          Spacer(minLength: 4)

          Button {
            model.openPreferences(.general)
          } label: {
            PhosphorIcon(.gearSix, size: 14)
          }
          .buttonStyle(NativeIconButtonStyle(isActive: model.showPreferencesSheet))
          .focusEffectDisabled()
          .help(model.L("偏好设置与镜像 (⌘,)", "Preferences & Images (⌘,)"))
        }
        .padding(.horizontal, 12)
        .frame(height: 40)
      }
      .background(NativePalette.sidebar.ignoresSafeArea())
    }

    @ViewBuilder
    private var activeDetailRoute: some View {
      switch model.route {
      case .workspaces, .sandboxes:
        NativeHomeView(model: model)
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
        HStack(spacing: 10) {
          if model.isInstallingUpdate {
            ProgressView()
              .controlSize(.small)
            Text(model.updateStageLabel())
              .font(.system(size: 12, weight: .medium))
              .foregroundStyle(NativePalette.textPrimary)
              .lineLimit(1)
            ProgressView(value: model.updateProgress, total: 1.0)
              .progressViewStyle(.linear)
              .tint(NativePalette.accent)
              .frame(maxWidth: 180)
            Spacer(minLength: 8)
          } else if let update = model.availableUpdate {
            PhosphorIcon(.downloadSimple, size: 14)
              .foregroundStyle(NativePalette.accent)

            Text(model.L("发现新版本", "Update Available"))
              .font(.system(size: 12, weight: .semibold))
              .foregroundStyle(NativePalette.textPrimary)

            Text(update.displayVersion)
              .font(.system(size: 11.5, design: .monospaced))
              .foregroundStyle(NativePalette.textSecondary)
              .lineLimit(1)
              .truncationMode(.middle)

            Spacer(minLength: 8)

            Button {
              Task { await model.installAvailableUpdate() }
            } label: {
              Text(model.L("下载并更新", "Download & Update"))
            }
            .buttonStyle(NativePrimaryButtonStyle(compact: true))
            .focusEffectDisabled()

            Button {
              NativeMotion.run(NativeMotion.disclosure, reduceMotion: reduceMotion) {
                model.dismissAvailableUpdate()
              }
            } label: {
              PhosphorIcon(.x, size: 12)
            }
            .buttonStyle(NativeIconButtonStyle(compact: true))
            .focusEffectDisabled()
            .help(model.L("忽略此版本", "Dismiss"))
          }
        }
        .padding(.horizontal, NativeMetrics.pagePadding)
        .frame(height: 36)
        .background(NativePalette.accentSubtle)

        Divider()
      }
    }

    private func sidebarTrailingCount(_ count: Int, isSelected: Bool) -> some View {
      Text("\(count)")
        .font(.system(size: 11.5).monospacedDigit())
        .foregroundStyle(isSelected ? NativePalette.textSecondary : NativePalette.textTertiary)
    }

    private func sidebarTrailingLabel(_ text: String, isSelected: Bool) -> some View {
      Text(text)
        .font(.system(size: 11, weight: .medium, design: .monospaced))
        .lineLimit(1)
        .fixedSize(horizontal: true, vertical: false)
        .foregroundStyle(isSelected ? NativePalette.textSecondary : NativePalette.textTertiary)
    }

    private func selectRoute(_ target: NativeRoute, perform: (() -> Void)? = nil) {
      guard model.route != target else {
        perform?()
        return
      }
      NativeMotion.run(NativeMotion.tabIndicator, reduceMotion: reduceMotion) {
        if let perform {
          perform()
        } else {
          model.route = target
        }
      }
    }

    private func toastOverlay(_ toast: NativeToast) -> some View {
      HStack(spacing: 8) {
        PhosphorIcon(toast.isError ? .warning : .checkCircle, size: 14)
          .foregroundStyle(toast.isError ? NativePalette.danger : NativePalette.success)
        Text(toast.message)
          .font(.system(size: 12.5, weight: .medium))
          .foregroundStyle(NativePalette.textPrimary)
          .lineLimit(2)
      }
      .padding(.horizontal, 12)
      .padding(.vertical, 7.5)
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
          model.L("本机命令授权", "Host Command Request"),
          subtitle: request.workspaceName,
          onClose: nil,
          leading: {
            PhosphorIcon(.terminal, size: 15)
              .foregroundStyle(NativePalette.textPrimary)
          },
          trailing: {
            if !keyboardUnlocked {
              NativeBadge(
                text: model.L("防误触 1s", "Key guard 1s"),
                color: NativePalette.textSecondary
              )
              .transition(NativeMotion.popTransition(reduceMotion: reduceMotion, scale: 0.95))
            }
          }
        )

        VStack(alignment: .leading, spacing: 12) {
          NativeSection(model.L("请求内容", "Command")) {
            Text(commandLine)
              .font(.system(size: 12, weight: .medium, design: .monospaced))
              .foregroundStyle(NativePalette.textPrimary)
              .textSelection(.enabled)
              .lineLimit(4)
              .frame(maxWidth: .infinity, alignment: .leading)
              .padding(.horizontal, NativeMetrics.rowPadH)
              .padding(.vertical, 10)
              .background(NativePalette.surfaceCode)

            Divider()

            HStack(spacing: 10) {
              Text(model.L("执行路径", "Path"))
                .font(.system(size: 12))
                .foregroundStyle(NativePalette.textSecondary)
              Spacer(minLength: 8)
              Text(request.hostPath)
                .font(.system(size: 11.5, design: .monospaced))
                .foregroundStyle(NativePalette.textPrimary)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(request.hostPath)
            }
            .padding(.horizontal, NativeMetrics.rowPadH)
            .frame(minHeight: 34)

            if let reason = request.reason, !reason.isEmpty {
              Divider()
              HStack(alignment: .top, spacing: 10) {
                Text(model.L("说明", "Reason"))
                  .font(.system(size: 12))
                  .foregroundStyle(NativePalette.textSecondary)
                Spacer(minLength: 8)
                Text(reason)
                  .font(.system(size: 12))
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
                "允许后将在 Mac 本机直接执行，不受沙箱隔离。",
                "Runs directly on your Mac outside sandbox isolation."
              )
            )
            .font(.system(size: 11.5))
            .foregroundStyle(NativePalette.textSecondary)
            Spacer(minLength: 6)
            Toggle(isOn: $dontAskAgain) {
              Text(model.L("记住选择", "Remember"))
                .font(.system(size: 11.5))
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
