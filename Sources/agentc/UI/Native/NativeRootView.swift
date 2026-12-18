#if os(macOS) && canImport(SwiftUI) && canImport(AppKit)
  import SwiftUI

  struct NativeRootView: View {
    @Bindable var model: NativeAppModel
    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    @State private var showAboutSheet = false

    var body: some View {
      ZStack(alignment: .bottom) {
        NavigationSplitView(columnVisibility: $columnVisibility) {
          VStack(spacing: 0) {
            VStack(spacing: 3) {
              NativeSidebarSectionHeader(title: model.L("项目", "Project"), topPadding: 8)

              let hasRunningVMs = !model.runningWorkspaceSet.isEmpty
              NativeSidebarRow(
                title: model.L("工作区", "Workspaces"),
                systemName: "square.stack",
                isSelected: model.route == .workspaces,
                iconTint: hasRunningVMs ? NativePalette.success : nil,
                iconEffect: hasRunningVMs ? .pulse : .none,
                action: { withAnimation(.easeOut(duration: 0.14)) { model.route = .workspaces } }
              )

              NativeSidebarRow(
                title: model.L("项目设置", "Project Settings"),
                systemName: "slider.horizontal.3",
                isSelected: model.route == .projectSettings,
                action: { withAnimation(.easeOut(duration: 0.14)) { model.route = .projectSettings } }
              )

              NativeSidebarSectionHeader(title: model.L("全局", "Global"))

              let anyAgentUpdating = !model.updatingAgentProfiles.isEmpty
              NativeSidebarRow(
                title: model.L("Agent 管理", "Agents"),
                systemName: "sparkles",
                isSelected: model.route == .agents,
                iconTint: anyAgentUpdating ? NativePalette.accent : nil,
                iconEffect: anyAgentUpdating ? .pulse : .none,
                action: { withAnimation(.easeOut(duration: 0.14)) { model.route = .agents } }
              )

              let proxyActive = model.proxyStatus?.enabled == true
              NativeSidebarRow(
                title: model.L("网络代理", "Network Proxy"),
                systemName: "network",
                isSelected: model.route == .proxy,
                iconTint: proxyActive ? NativePalette.success : nil,
                iconEffect: proxyActive ? .pulse : .none,
                action: { withAnimation(.easeOut(duration: 0.14)) { model.route = .proxy } }
              )

              NativeSidebarRow(
                title: model.L("系统与镜像", "System & Images"),
                systemName: "shippingbox",
                isSelected: model.route == .resources,
                action: { withAnimation(.easeOut(duration: 0.14)) { model.route = .resources } }
              )

              NativeSidebarSectionHeader(title: model.L("监控", "Activity"))

              let vmsRunning = runningVMCount > 0
              NativeSidebarRow(
                title: model.L("虚拟机", "VMs"),
                systemName: "desktopcomputer",
                isSelected: model.route == .vms,
                iconTint: vmsRunning ? NativePalette.success : nil,
                iconEffect: vmsRunning ? .pulse : .none,
                action: { withAnimation(.easeOut(duration: 0.14)) { model.route = .vms } }
              ) {
                if runningVMCount > 0 {
                  Text("\(runningVMCount)")
                    .font(.caption2.monospacedDigit().weight(.semibold))
                    .foregroundStyle(NativePalette.success)
                    .padding(.horizontal, 5.5)
                    .padding(.vertical, 1)
                    .background(NativePalette.success.opacity(0.12), in: Capsule())
                }
              }

              let monitorErrors = (model.monitorData?.totals.errorCount ?? 0) > 0
              let monitorRunning = (model.monitorData?.totals.runningSessions ?? 0) > 0
              let monitorIconTint: Color? = monitorErrors
                ? NativePalette.danger
                : (monitorRunning ? NativePalette.success : nil)
              let monitorIconEffect: NativeSidebarIconEffect = monitorErrors
                ? .pulse
                : (monitorRunning ? .variableColor : .none)
              NativeSidebarRow(
                title: model.L("运行监控", "Monitor"),
                systemName: "waveform.path.ecg",
                isSelected: model.route == .monitor,
                iconTint: monitorIconTint,
                iconEffect: monitorIconEffect,
                action: { withAnimation(.easeOut(duration: 0.14)) { model.route = .monitor } }
              )

              NativeSidebarRow(
                title: model.L("路由图", "Routing"),
                systemName: "point.3.connected.trianglepath.dotted",
                isSelected: model.route == .routing,
                iconTint: proxyActive ? NativePalette.accent : nil,
                action: { withAnimation(.easeOut(duration: 0.14)) { model.route = .routing } }
              )
            }
            .padding(.horizontal, 12)
            .padding(.top, 4)

            Spacer(minLength: 8)

            if model.shouldShowUpdateBanner {
              sidebarUpdateBanner
                .padding(.horizontal, 10)
                .padding(.bottom, 8)
            }

            Divider()

            HStack(spacing: 4) {
              Circle()
                .fill((model.overview?.runtime.isEmpty == false) ? NativePalette.success : NativePalette.warning)
                .frame(width: 7, height: 7)
              Text(runtimeShortLabel)
                .font(.caption.weight(.medium))
                .foregroundStyle(NativePalette.textSecondary)
                .lineLimit(1)
                .fixedSize()

              if let cc = sidebarCountryCode {
                Text(cc)
                  .font(.caption2.monospaced().weight(.semibold))
                  .foregroundStyle(NativePalette.accent)
                  .lineLimit(1)
                  .fixedSize()
                  .padding(.horizontal, 5)
                  .padding(.vertical, 1)
                  .background(NativePalette.accent.opacity(0.12), in: Capsule())
              }

              Spacer(minLength: 4)

              if runningVMCount > 0 {
                Button {
                  model.route = .vms
                } label: {
                  HStack(spacing: 3) {
                    Circle()
                      .fill(NativePalette.success)
                      .frame(width: 5, height: 5)
                    Text("\(runningVMCount) VM")
                      .font(.caption2.monospacedDigit().weight(.medium))
                      .foregroundStyle(NativePalette.success)
                      .lineLimit(1)
                      .fixedSize()
                  }
                  .fixedSize()
                  .padding(.horizontal, 6)
                  .padding(.vertical, 2)
                  .background(NativePalette.success.opacity(0.12), in: Capsule())
                }
                .buttonStyle(.plain)
                .help(model.L("查看运行中的虚拟机", "Inspect running VMs"))
              }

              Button {
                showAboutSheet = true
              } label: {
                Image(systemName: "info.circle")
                  .font(.system(size: 13))
                  .foregroundStyle(NativePalette.textTertiary)
              }
              .buttonStyle(.plain)
              .focusEffectDisabled()
              .help(model.L("关于 agentc", "About agentc"))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
          }
          .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
          .navigationSplitViewColumnWidth(min: 196, ideal: 212, max: 236)
          .toolbar(removing: .sidebarToggle)
        } detail: {
          ZStack {
            NativePalette.canvas.ignoresSafeArea()
            persistentRoutePage(.workspaces) { NativeHomeView(model: model) }
            persistentRoutePage(.agents) { NativeAgentsView(model: model) }
            persistentRoutePage(.vms) { NativeVMsView(model: model) }
            persistentRoutePage(.monitor) { NativeMonitorView(model: model) }
            persistentRoutePage(.routing) { NativeRoutingView(model: model) }
            persistentRoutePage(.projectSettings) { ProjectSettingsHubView(model: model) }
            persistentRoutePage(.proxy) { GlobalProxySettingsPane(model: model) }
            persistentRoutePage(.resources) { GlobalResourcesSettingsPane(model: model) }
          }
          .frame(minWidth: 720, maxWidth: .infinity, maxHeight: .infinity)
        }
        .navigationSplitViewStyle(.balanced)
        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)

        if let toast = model.toast {
          HStack(spacing: 8) {
            Image(systemName: toast.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
              .foregroundStyle(toast.isError ? .red : .green)
            Text(toast.message)
              .font(.callout)
              .lineLimit(2)
          }
          .padding(.horizontal, 14)
          .padding(.vertical, 8)
          .background(.regularMaterial, in: Capsule())
          .overlay(Capsule().strokeBorder(.separator.opacity(0.6), lineWidth: 0.5))
          .shadow(color: .black.opacity(0.14), radius: 10, y: 4)
          .padding(.bottom, 16)
          .transition(.opacity)
        }
      }
      .animation(.easeInOut(duration: 0.16), value: model.toast)
      .frame(minWidth: 960, minHeight: 620)
      .toolbar {
        ToolbarItem(placement: .navigation) {
          HStack(spacing: 10) {
            Button {
              withAnimation(.easeInOut(duration: 0.16)) {
                columnVisibility = (columnVisibility == .detailOnly) ? .all : .detailOnly
              }
            } label: {
              Image(systemName: "sidebar.left")
            }
            .buttonStyle(NativeIconButtonStyle())
            .focusEffectDisabled()
            .help(model.L("显示或隐藏侧边栏", "Toggle Sidebar"))

            HStack(spacing: 7) {
              Text("ac")
                .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                .foregroundStyle(.white)
                .frame(width: 21, height: 21)
                .background(
                  RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                    .fill(Color(red: 0.13, green: 0.13, blue: 0.15))
                )
              Text("agentc")
                .font(.headline)
            }
          }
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
          .help(model.L("切换界面语言（当前：中文）", "Switch language (Current: EN)"))

          Button {
            Task { await model.refreshAll(showFeedback: true) }
          } label: {
            Image(systemName: "arrow.clockwise")
          }
          .buttonStyle(NativeIconButtonStyle())
          .focusEffectDisabled()
          .disabled(model.isRefreshing)
          .help(model.L("刷新状态 (⌘R)", "Refresh (⌘R)"))
          .keyboardShortcut("r", modifiers: .command)
        }
      }
      .task {
        await model.initialLoad()
      }
      .sheet(isPresented: $showAboutSheet) {
        NativeAboutSheet(model: model)
      }
      .sheet(isPresented: $model.showOnboardingSheet) {
        NativeOnboardingSheet(model: model)
      }
      .sheet(item: $model.pendingHostBridgeRequest) { req in
        HostBridgeApprovalSheet(model: model, request: req)
      }
    }

    @ViewBuilder
    private func persistentRoutePage<Content: View>(
      _ route: NativeRoute,
      @ViewBuilder content: () -> Content
    ) -> some View {
      let active = model.route == route
      content()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .opacity(active ? 1 : 0)
        .allowsHitTesting(active)
        .accessibilityHidden(!active)
        .zIndex(active ? 1 : 0)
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
      if let cc = model.activeProfileIdentity?.boundCountryCode, !cc.isEmpty {
        return cc.uppercased()
      }
      return nil
    }

    private var runningVMCount: Int {
      max(
        model.vmSnapshot?.running.count ?? 0,
        max(
          model.workspaces?.runningWorkspaces.count ?? 0,
          model.monitorData?.totals.runningSessions ?? 0
        )
      )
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
            Text(model.L("有新版本", "Update"))
              .font(.caption.weight(.semibold))
              .foregroundStyle(NativePalette.textPrimary)
            Spacer(minLength: 2)
            Button {
              model.dismissAvailableUpdate()
            } label: {
              Image(systemName: "xmark")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(NativePalette.textTertiary)
            }
            .buttonStyle(.plain)
            .help(model.L("暂不提醒", "Dismiss"))
          }
          Text(update.displayVersion)
            .font(.caption2.monospaced())
            .foregroundStyle(NativePalette.textSecondary)
            .lineLimit(1)
            .truncationMode(.middle)
          Button {
            Task { await model.installAvailableUpdate() }
          } label: {
            Text(model.L("下载并更新", "Download & Update"))
              .font(.caption.weight(.medium))
              .frame(maxWidth: .infinity)
          }
          .buttonStyle(NativePrimaryButtonStyle())
          .focusEffectDisabled()
        }
      }
      .padding(9)
      .background(NativePalette.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
      .overlay(
        RoundedRectangle(cornerRadius: 8, style: .continuous)
          .strokeBorder(NativePalette.accent.opacity(0.24), lineWidth: 1)
      )
    }
  }

  private struct NativeAboutSheet: View {
    @Bindable var model: NativeAppModel
    @Environment(\.dismiss) private var dismiss

    private let repoURL = "https://github.com/jimmyrogue/agentc"
    private let upstreamURL = "https://github.com/laosb/agentc"

    var body: some View {
      VStack(alignment: .leading, spacing: 16) {
        HStack(spacing: 12) {
          Text("ac")
            .font(.system(size: 18, weight: .bold, design: .monospaced))
            .foregroundStyle(.white)
            .frame(width: 44, height: 44)
            .background(
              RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(Color(red: 0.13, green: 0.13, blue: 0.15))
            )

          VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
              Text("agentc")
                .font(.title3.weight(.semibold))
              if let ver = model.overview?.version, !ver.isEmpty {
                NativeBadge(text: ver, color: .secondary)
              }
            }
            Text(
              model.L(
                "macOS 轻量 Linux 虚拟机与隔离工作区管理器",
                "Lightweight macOS Linux VM & isolated workspace manager"
              )
            )
            .font(.caption)
            .foregroundStyle(.secondary)
          }

          Spacer()
        }

        Divider()

        VStack(alignment: .leading, spacing: 10) {
          aboutRow(
            label: model.L("作者", "Author"),
            value: "jimmyrogue"
          )

          aboutLinkRow(
            label: "GitHub",
            display: "github.com/jimmyrogue/agentc",
            urlString: repoURL
          )

          aboutLinkRow(
            label: model.L("项目来源", "Based on"),
            display: "laosb/agentc (MIT)",
            urlString: upstreamURL
          )

          aboutRow(
            label: model.L("运行引擎", "Runtime"),
            value: model.overview?.runtime ?? "Apple Containerization"
          )
        }

        Divider()

        VStack(alignment: .leading, spacing: 8) {
          if model.isInstallingUpdate {
            HStack(spacing: 8) {
              ProgressView()
                .controlSize(.small)
              Text(model.updateStageLabel())
                .font(.caption.weight(.medium))
                .foregroundStyle(NativePalette.textPrimary)
            }
            ProgressView(value: model.updateProgress, total: 1.0)
              .progressViewStyle(.linear)
              .tint(NativePalette.accent)
          } else if let update = model.availableUpdate {
            HStack(spacing: 8) {
              Image(systemName: "arrow.down.circle.fill")
                .foregroundStyle(NativePalette.accent)
              Text(model.L("发现新版本 \(update.displayVersion)", "Update available: \(update.displayVersion)"))
                .font(.callout.weight(.medium))
              Spacer()
              Button(model.L("立即更新", "Update Now")) {
                Task { await model.installAvailableUpdate() }
              }
              .buttonStyle(NativePrimaryButtonStyle())
            }
            if let notes = update.notes, !notes.isEmpty {
              Text(notes)
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
                .lineLimit(4)
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(NativePalette.surfaceSubtle, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
          }
        }

        HStack {
          Button {
            Task { await model.checkForUpdates(manual: true) }
          } label: {
            if model.isCheckingUpdate {
              HStack(spacing: 6) {
                ProgressView().controlSize(.mini)
                Text(model.L("检查中...", "Checking..."))
              }
            } else {
              Label(model.L("检查更新", "Check Updates"), systemImage: "arrow.triangle.2.circlepath")
            }
          }
          .buttonStyle(NativeSecondaryButtonStyle())
          .disabled(model.isCheckingUpdate || model.isInstallingUpdate)

          Button {
            model.copyText(repoURL, toastMessage: model.L("已复制 GitHub 仓库地址", "Copied GitHub URL"))
          } label: {
            Label(model.L("复制地址", "Copy URL"), systemImage: "doc.on.doc")
          }
          .buttonStyle(NativeSecondaryButtonStyle())

          Spacer()

          Button(model.L("关闭", "Close")) {
            dismiss()
          }
          .buttonStyle(NativePrimaryButtonStyle())
          .keyboardShortcut(.defaultAction)
        }
      }
      .padding(20)
      .frame(width: 400)
      .background(NativePalette.canvas)
    }

    private func aboutRow(label: String, value: String) -> some View {
      HStack(alignment: .firstTextBaseline, spacing: 12) {
        Text(label)
          .font(.callout)
          .foregroundStyle(.secondary)
          .frame(width: 72, alignment: .leading)
        Text(value)
          .font(.callout.monospaced())
          .foregroundStyle(NativePalette.textPrimary)
          .textSelection(.enabled)
        Spacer()
      }
    }

    private func aboutLinkRow(label: String, display: String, urlString: String) -> some View {
      HStack(alignment: .firstTextBaseline, spacing: 12) {
        Text(label)
          .font(.callout)
          .foregroundStyle(.secondary)
          .frame(width: 72, alignment: .leading)
        if let url = URL(string: urlString) {
          Link(display, destination: url)
            .font(.callout.monospaced())
            .foregroundStyle(NativePalette.accent)
        } else {
          Text(display)
            .font(.callout.monospaced())
        }
        Spacer()
      }
    }
  }
  private struct HostBridgeApprovalSheet: View {
    var model: NativeAppModel
    let request: HostBridgeApprovalRequest
    @State private var dontAskAgain = false

    private var commandLine: String {
      if request.arguments.isEmpty { return request.command }
      return ([request.command] + request.arguments).joined(separator: " ")
    }

    var body: some View {
      VStack(alignment: .leading, spacing: 16) {
        HStack(spacing: 12) {
          Image(systemName: "terminal.fill")
            .font(.system(size: 18, weight: .semibold))
            .foregroundStyle(NativePalette.accent)
            .frame(width: 38, height: 38)
            .background(NativePalette.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
          VStack(alignment: .leading, spacing: 2) {
            Text(model.L("Agent 请求调用 Mac 本机命令", "Agent Requests Host Command"))
              .font(.headline)
            Text(model.L("来自沙箱「\(request.workspaceName)」", "From sandbox \"\(request.workspaceName)\""))
              .font(.caption)
              .foregroundStyle(NativePalette.textSecondary)
          }
          Spacer()
        }

        VStack(alignment: .leading, spacing: 10) {
          VStack(alignment: .leading, spacing: 4) {
            Text(model.L("请求执行的命令", "Command"))
              .font(.caption.weight(.medium))
              .foregroundStyle(NativePalette.textSecondary)
            Text(commandLine)
              .font(.callout.monospaced().weight(.medium))
              .textSelection(.enabled)
              .lineLimit(4)
              .frame(maxWidth: .infinity, alignment: .leading)
              .padding(.horizontal, 10)
              .padding(.vertical, 8)
              .background(NativePalette.surfaceSubtle, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
          }

          HStack(spacing: 6) {
            Text(model.L("本机路径：", "Host path:"))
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
              Text(model.L("说明：", "Reason:"))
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
            "同意后该命令将在你的 Mac 上直接执行（不受容器隔离）。选择「本会话允许」或「永久允许」后，沙箱内会自动补全该命令，无需重启。",
            "Approved commands execute directly on your Mac outside container isolation. Choosing Session or Always automatically registers the command in the sandbox without restarting."
          )
        )
        .font(.caption)
        .foregroundStyle(NativePalette.textTertiary)
        .fixedSize(horizontal: false, vertical: true)

        Toggle(isOn: $dontAskAgain) {
          Text(
            model.L(
              "不再询问（后续自动按本次选择处理，可在项目设置中修改）",
              "Don't ask again (apply this choice to future requests; changeable in Settings)"
            )
          )
          .font(.caption)
          .foregroundStyle(NativePalette.textSecondary)
        }
        .toggleStyle(.checkbox)

        Divider()

        HStack(spacing: 8) {
          Button(model.L("拒绝", "Deny")) {
            model.decideHostBridgeRequest(.deny, rememberAsDefault: dontAskAgain)
          }
          .buttonStyle(NativeSecondaryButtonStyle())
          .keyboardShortcut(.cancelAction)

          Spacer()

          Button(model.L("仅本次", "Once")) {
            model.decideHostBridgeRequest(.once, rememberAsDefault: dontAskAgain)
          }
          .buttonStyle(NativeSecondaryButtonStyle())

          Button(model.L("本会话允许", "Session")) {
            model.decideHostBridgeRequest(.session, rememberAsDefault: dontAskAgain)
          }
          .buttonStyle(NativeSecondaryButtonStyle())

          Button(model.L("永久允许", "Always")) {
            model.decideHostBridgeRequest(.always, rememberAsDefault: dontAskAgain)
          }
          .buttonStyle(NativePrimaryButtonStyle())
          .keyboardShortcut(.defaultAction)
        }
      }
      .padding(20)
      .frame(width: 480)
    }
  }
#endif
