#if os(macOS) && canImport(SwiftUI) && canImport(AppKit)
  import SwiftUI

  struct NativeRootView: View {
    @Bindable var model: NativeAppModel
    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    @State private var refreshSymbolTrigger = 0
    @State private var gearHovered = false
    @Namespace private var sidebarNamespace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
      ZStack(alignment: .bottom) {
        NavigationSplitView(columnVisibility: $columnVisibility) {
          sidebarContent
            .frame(minWidth: 192, maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .navigationSplitViewColumnWidth(min: 192, ideal: 204, max: 228)
            .toolbar(removing: .sidebarToggle)
        } detail: {
          activeDetailRoute
            .frame(minWidth: 720, maxWidth: .infinity, maxHeight: .infinity)
            .background(NativePalette.canvas)
        }
        .navigationSplitViewStyle(.balanced)
        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)

        if let toast = model.toast {
          toastOverlay(toast)
        }
      }
      .animation(reduceMotion ? NativeMotion.reducedFade : NativeMotion.toast, value: model.toast)
      .frame(minWidth: 960, minHeight: 620)
      .toolbar {
        ToolbarItem(placement: .navigation) {
          Button {
            NativeMotion.run(NativeMotion.disclosure, reduceMotion: reduceMotion) {
              columnVisibility = (columnVisibility == .detailOnly) ? .all : .detailOnly
            }
          } label: {
            Image(systemName: "sidebar.left")
          }
          .buttonStyle(NativeIconButtonStyle())
          .focusEffectDisabled()
          .help(model.L("切换侧边栏", "Toggle Sidebar"))
        }

        ToolbarItem(placement: .principal) {
          Spacer()
        }

        ToolbarItemGroup(placement: .primaryAction) {
          Button {
            model.isChinese.toggle()
          } label: {
            Image(systemName: "translate")
          }
          .buttonStyle(NativeIconButtonStyle())
          .focusEffectDisabled()
          .help(model.L("切换语言", "Switch Language"))

          Button {
            if !reduceMotion {
              refreshSymbolTrigger &+= 1
            }
            Task { await model.refreshAll(showFeedback: true) }
          } label: {
            Image(systemName: "arrow.clockwise")
              .symbolEffect(.rotate.byLayer, options: .nonRepeating, value: refreshSymbolTrigger)
          }
          .buttonStyle(NativeIconButtonStyle())
          .focusEffectDisabled()
          .disabled(model.isRefreshing)
          .help(model.L("刷新 (⌘R)", "Refresh (⌘R)"))
        }
      }
      .task {
        await model.initialLoad()
      }
      .sheet(isPresented: $model.isShowingProjectSettings) {
        ProjectSettingsSheet(model: model)
      }
      .sheet(isPresented: $model.showPreferencesSheet) {
        NativePreferencesSheet(model: model)
      }
      .sheet(item: $model.pendingHostBridgeRequest) { req in
        HostBridgeApprovalSheet(model: model, request: req)
      }
    }

    @ViewBuilder
    private var activeDetailRoute: some View {
      switch model.route {
      case .workspaces:
        NativeHomeView(model: model)
      case .sandboxes:
        NativeVMsView(model: model)
      case .routing:
        NativeRoutingView(model: model)
      case .monitor:
        NativeMonitorView(model: model)
      case .agents:
        NativeAgentsView(model: model)
      case .proxy:
        GlobalProxySettingsPane(model: model)
      }
    }

    private var sidebarContent: some View {
      VStack(spacing: 0) {
        VStack(spacing: 2) {
          NativeSidebarSectionHeader(title: model.L("工作台", "Workspace"), topPadding: 8)

          let wsCount = model.workspaces?.workspaces.count ?? 0
          NativeSidebarRow(
            title: model.L("工作区", "Workspaces"),
            systemName: "folder",
            selectedSystemName: "folder.fill",
            isSelected: model.route == .workspaces,
            selectionNamespace: sidebarNamespace,
            action: { selectSidebarRoute(.workspaces) }
          ) {
            if wsCount > 0 {
              Text("\(wsCount)")
                .font(.system(size: 11, weight: .medium).monospacedDigit())
                .foregroundStyle(NativePalette.textTertiary)
                .contentTransition(reduceMotion ? .identity : .numericText())
            }
          }

          let vmCount = model.runningVMCount
          NativeSidebarRow(
            title: model.L("沙箱", "Sandboxes"),
            systemName: "terminal",
            selectedSystemName: "terminal.fill",
            isSelected: model.route == .sandboxes,
            iconTint: vmCount > 0 ? NativePalette.success : nil,
            selectionNamespace: sidebarNamespace,
            action: {
              selectSidebarRoute(.sandboxes) { model.openSandboxes() }
            }
          ) {
            if vmCount > 0 {
              Text("\(vmCount)")
                .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                .foregroundStyle(NativePalette.success)
                .contentTransition(reduceMotion ? .identity : .numericText())
                .padding(.horizontal, 5)
                .padding(.vertical, 1)
                .background(
                  NativePalette.success.opacity(0.12),
                  in: RoundedRectangle(cornerRadius: NativeMetrics.badgeRadius)
                )
                .transition(NativeMotion.popTransition(reduceMotion: reduceMotion, scale: 0.94))
            }
          }

          let activeFlows = model.liveFlowSnapshot.activeCount
          NativeSidebarRow(
            title: model.L("路由", "Routing"),
            systemName: "point.3.connected.trianglepath.dotted",
            isSelected: model.route == .routing,
            selectionNamespace: sidebarNamespace,
            action: { selectSidebarRoute(.routing) }
          ) {
            if activeFlows > 0 {
              Text("\(activeFlows)")
                .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                .foregroundStyle(NativePalette.accent)
                .contentTransition(reduceMotion ? .identity : .numericText())
                .padding(.horizontal, 5)
                .padding(.vertical, 1)
                .background(
                  NativePalette.accentSubtle,
                  in: RoundedRectangle(cornerRadius: NativeMetrics.badgeRadius)
                )
                .transition(NativeMotion.popTransition(reduceMotion: reduceMotion, scale: 0.94))
            }
          }

          NativeSidebarRow(
            title: model.L("监控", "Monitor"),
            systemName: "chart.bar",
            selectedSystemName: "chart.bar.fill",
            isSelected: model.route == .monitor,
            selectionNamespace: sidebarNamespace,
            action: {
              selectSidebarRoute(.monitor) { model.openMonitor(model.monitorTab) }
            }
          )

          NativeSidebarSectionHeader(title: model.L("全局", "Global"), topPadding: 14)

          let anyAgentUpdating = !model.updatingAgentProfiles.isEmpty
          NativeSidebarRow(
            title: "Agent",
            systemName: "sparkles",
            isSelected: model.route == .agents,
            iconTint: anyAgentUpdating ? NativePalette.accent : nil,
            iconEffect: anyAgentUpdating ? .pulse : .none,
            selectionNamespace: sidebarNamespace,
            action: { selectSidebarRoute(.agents) }
          )

          let proxyActive = model.proxyStatus?.enabled == true
          NativeSidebarRow(
            title: model.L("代理", "Proxy"),
            systemName: "network",
            isSelected: model.route == .proxy,
            iconTint: proxyActive ? NativePalette.success : nil,
            selectionNamespace: sidebarNamespace,
            action: {
              selectSidebarRoute(.proxy) { model.openProxy() }
            }
          ) {
            if let cc = sidebarCountryCode, proxyActive {
              Text(cc)
                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                .foregroundStyle(NativePalette.textSecondary)
                .transition(NativeMotion.popTransition(reduceMotion: reduceMotion, scale: 0.94))
            }
          }
        }
        .padding(.horizontal, 10)
        .padding(.top, 6)
        .animation(reduceMotion ? NativeMotion.reducedFade : NativeMotion.selection, value: model.runningVMCount)
        .animation(reduceMotion ? NativeMotion.reducedFade : NativeMotion.selection, value: model.liveFlowSnapshot.activeCount)
        .animation(reduceMotion ? NativeMotion.reducedFade : NativeMotion.selection, value: model.proxyStatus?.enabled)

        Spacer(minLength: 8)

        if model.shouldShowUpdateBanner {
          sidebarUpdateBanner
            .padding(.horizontal, 10)
            .padding(.bottom, 8)
            .transition(NativeMotion.popTransition(reduceMotion: reduceMotion, scale: 0.97))
        }

        Divider()

        HStack(spacing: 8) {
          HStack(spacing: 8.5) {
            NativeStatusDot(
              color: (model.overview?.runtime.isEmpty == false) ? NativePalette.success : NativePalette.warning,
              size: 6
            )
            .frame(width: 16, alignment: .center)

            Text(runtimeShortLabel)
              .font(.system(size: 12, weight: .medium))
              .foregroundStyle(NativePalette.textSecondary)
              .lineLimit(1)
              .fixedSize(horizontal: true, vertical: false)
          }

          Spacer(minLength: 4)

          Button {
            model.openPreferences(.general)
          } label: {
            Image(systemName: "gearshape")
              .font(.system(size: 12.5, weight: .medium))
              .foregroundStyle(gearHovered ? NativePalette.textPrimary : NativePalette.textSecondary)
              .frame(width: 22, height: 22)
              .background(
                RoundedRectangle(cornerRadius: NativeMetrics.badgeRadius)
                  .fill(gearHovered ? NativePalette.sidebarHover : Color.clear)
              )
              .contentShape(Rectangle())
          }
          .buttonStyle(NativeScalePressButtonStyle(scale: 0.92))
          .focusEffectDisabled()
          .animation(NativeMotion.hover, value: gearHovered)
          .onHover { gearHovered = $0 }
          .help(model.L("设置 (⌘,)", "Settings (⌘,)"))
        }
        .padding(.horizontal, 18)
        .frame(height: 36)
      }
      .animation(reduceMotion ? NativeMotion.reducedFade : NativeMotion.disclosure, value: model.shouldShowUpdateBanner)
    }

    private func selectSidebarRoute(_ target: NativeRoute, perform: (() -> Void)? = nil) {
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
        Image(systemName: toast.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
          .foregroundStyle(toast.isError ? NativePalette.danger : NativePalette.success)
          .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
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

    private var runtimeShortLabel: String {
      let rt = (model.overview?.runtime ?? "").lowercased()
      if rt.contains("apple") { return "Apple VM" }
      if rt.contains("docker") { return "Docker" }
      return rt.isEmpty ? "Apple VM" : rt
    }

    private var sidebarCountryCode: String? {
      if let cc = model.personaDetection?.countryCode, !cc.isEmpty {
        return cc.uppercased()
      }
      if let cc = model.proxyStatus?.cachedRouteCountryCode, !cc.isEmpty {
        return cc.uppercased()
      }
      if let cc = model.activeProfileIdentity?.boundCountryCode, !cc.isEmpty {
        return cc.uppercased()
      }
      return nil
    }

    @ViewBuilder
    private var sidebarUpdateBanner: some View {
      VStack(alignment: .leading, spacing: 6) {
        if model.isInstallingUpdate {
          HStack(spacing: 6) {
            ProgressView()
              .controlSize(.mini)
            Text(model.updateStageLabel())
              .font(.caption2.weight(.medium))
              .foregroundStyle(NativePalette.textPrimary)
              .lineLimit(1)
          }
          ProgressView(value: model.updateProgress, total: 1.0)
            .progressViewStyle(.linear)
            .tint(NativePalette.accent)
        } else if let update = model.availableUpdate {
          HStack(spacing: 6) {
            Image(systemName: "arrow.down.circle.fill")
              .font(.system(size: 12))
              .foregroundStyle(NativePalette.accent)
            Text(model.L("新版本", "Update"))
              .font(.caption.weight(.semibold))
              .foregroundStyle(NativePalette.textPrimary)
            Spacer(minLength: 2)
            Button {
              NativeMotion.run(NativeMotion.disclosure, reduceMotion: reduceMotion) {
                model.dismissAvailableUpdate()
              }
            } label: {
              Image(systemName: "xmark")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(NativePalette.textTertiary)
            }
            .buttonStyle(NativeScalePressButtonStyle(scale: 0.9))
          }
          Text(update.displayVersion)
            .font(.caption2.monospaced())
            .foregroundStyle(NativePalette.textSecondary)
            .lineLimit(1)
            .truncationMode(.middle)
          Button {
            Task { await model.installAvailableUpdate() }
          } label: {
            Text(model.L("下载并更新", "Update"))
              .frame(maxWidth: .infinity)
          }
          .buttonStyle(NativePrimaryButtonStyle(compact: true))
          .focusEffectDisabled()
        }
      }
      .padding(9)
      .background(
        NativePalette.accentSubtle,
        in: RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
      )
      .overlay(
        RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
          .strokeBorder(NativePalette.accent.opacity(0.26), lineWidth: 1)
      )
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
      VStack(alignment: .leading, spacing: 14) {
        HStack(spacing: 12) {
          Image(systemName: "terminal.fill")
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(NativePalette.accent)
            .frame(width: 34, height: 34)
            .background(
              NativePalette.accentSubtle,
              in: RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
            )
          VStack(alignment: .leading, spacing: 2) {
            Text(model.L("请求执行本机命令", "Host Command Request"))
              .font(.headline)
              .foregroundStyle(NativePalette.textPrimary)
            Text(request.workspaceName)
              .font(.caption)
              .foregroundStyle(NativePalette.textSecondary)
          }
          Spacer()
          if !keyboardUnlocked {
            NativeBadge(
              text: model.L("防误触 1s", "Key guard 1s"),
              color: NativePalette.textSecondary
            )
            .transition(NativeMotion.popTransition(reduceMotion: reduceMotion, scale: 0.95))
          }
        }

        VStack(alignment: .leading, spacing: 8) {
          Text(commandLine)
            .font(.callout.monospaced().weight(.medium))
            .foregroundStyle(NativePalette.textPrimary)
            .textSelection(.enabled)
            .lineLimit(4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
              NativePalette.surfaceCode,
              in: RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
            )
            .overlay(
              RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
                .strokeBorder(NativePalette.border, lineWidth: 1)
            )

          HStack(spacing: 6) {
            Text(model.L("路径", "Path"))
              .font(.caption)
              .foregroundStyle(NativePalette.textSecondary)
            Text(request.hostPath)
              .font(.caption.monospaced())
              .foregroundStyle(NativePalette.textPrimary)
              .lineLimit(1)
              .truncationMode(.middle)
              .help(request.hostPath)
          }

          if let reason = request.reason, !reason.isEmpty {
            HStack(alignment: .top, spacing: 6) {
              Text(model.L("原因", "Reason"))
                .font(.caption)
                .foregroundStyle(NativePalette.textSecondary)
              Text(reason)
                .font(.caption)
                .foregroundStyle(NativePalette.textPrimary)
                .lineLimit(3)
            }
          }
        }

        Text(
          model.L(
            "允许后该命令将在 Mac 上直接执行，不受沙箱隔离。",
            "Approved commands run directly on your Mac outside sandbox isolation."
          )
        )
        .font(.caption)
        .foregroundStyle(NativePalette.textSecondary)

        Toggle(isOn: $dontAskAgain) {
          Text(model.L("记住本次选择", "Remember this choice"))
            .font(.caption)
            .foregroundStyle(NativePalette.textSecondary)
        }
        .toggleStyle(.checkbox)

        Divider()

        HStack(spacing: 8) {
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

          Spacer()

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
      }
      .padding(20)
      .frame(width: 460)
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
