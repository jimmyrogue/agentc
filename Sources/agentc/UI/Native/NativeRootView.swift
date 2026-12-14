#if os(macOS) && canImport(SwiftUI) && canImport(AppKit)
  import SwiftUI

  struct NativeRootView: View {
    @Bindable var model: NativeAppModel
    @State private var columnVisibility: NavigationSplitViewVisibility = .all

    var body: some View {
      ZStack(alignment: .bottom) {
        NavigationSplitView(columnVisibility: $columnVisibility) {
          VStack(spacing: 0) {
            VStack(spacing: 2) {
              NativeSidebarSectionHeader(title: model.L("常用", "Core"), topPadding: 6)

              NativeSidebarRow(
                title: model.L("工作区", "Workspaces"),
                systemName: "square.stack",
                isSelected: model.route == .workspaces,
                action: { withAnimation(.easeOut(duration: 0.14)) { model.route = .workspaces } }
              ) {
                let runningCount = model.runningWorkspaceSet.count
                if runningCount > 0 {
                  Text("\(runningCount)")
                    .font(.caption2.weight(.semibold).monospacedDigit())
                    .foregroundStyle(NativePalette.success)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1.5)
                    .background(NativePalette.success.opacity(0.13), in: Capsule())
                }
              }

              NativeSidebarRow(
                title: model.L("运行监控", "Monitor"),
                systemName: "waveform.path.ecg",
                isSelected: model.route == .monitor,
                action: { withAnimation(.easeOut(duration: 0.14)) { model.route = .monitor } }
              ) {
                if (model.monitorData?.totals.errorCount ?? 0) > 0 {
                  NativeBadge(text: "\(model.monitorData?.totals.errorCount ?? 0)", color: NativePalette.danger)
                } else if (model.monitorData?.totals.runningSessions ?? 0) > 0 {
                  Circle().fill(NativePalette.success).frame(width: 6, height: 6)
                }
              }

              NativeSidebarSectionHeader(title: model.L("配置", "Configure"))

              NativeSidebarRow(
                title: model.L("项目设置", "Project Settings"),
                systemName: "slider.horizontal.3",
                isSelected: model.route == .projectSettings,
                action: { withAnimation(.easeOut(duration: 0.14)) { model.route = .projectSettings } }
              )

              NativeSidebarRow(
                title: model.L("网络代理", "Network Proxy"),
                systemName: "network",
                isSelected: model.route == .proxy,
                action: { withAnimation(.easeOut(duration: 0.14)) { model.route = .proxy } }
              ) {
                if model.proxyStatus?.enabled == true {
                  Circle().fill(NativePalette.success).frame(width: 6, height: 6)
                }
              }

              NativeSidebarRow(
                title: model.L("系统与镜像", "System & Images"),
                systemName: "shippingbox",
                isSelected: model.route == .resources,
                action: { withAnimation(.easeOut(duration: 0.14)) { model.route = .resources } }
              )
            }
            .padding(.horizontal, 10)

            Spacer(minLength: 8)

            Divider()

            HStack(spacing: 5) {
              Circle()
                .fill((model.overview?.runtime.isEmpty == false) ? NativePalette.success : NativePalette.warning)
                .frame(width: 7, height: 7)
              Text(runtimeShortLabel)
                .font(.caption.weight(.medium))
                .foregroundStyle(NativePalette.textSecondary)
                .fixedSize()

              if let cc = sidebarCountryCode {
                Text(cc)
                  .font(.caption2.monospaced().weight(.semibold))
                  .foregroundStyle(NativePalette.accent)
                  .fixedSize()
                  .padding(.horizontal, 5)
                  .padding(.vertical, 1)
                  .background(NativePalette.accent.opacity(0.12), in: Capsule())
              }

              Spacer(minLength: 4)

              if runningVMCount > 0 {
                Button {
                  model.route = .monitor
                } label: {
                  HStack(spacing: 3) {
                    Circle()
                      .fill(NativePalette.success)
                      .frame(width: 5, height: 5)
                    Text("\(runningVMCount) VM")
                      .font(.caption2.monospacedDigit().weight(.medium))
                      .foregroundStyle(NativePalette.success)
                  }
                  .padding(.horizontal, 6)
                  .padding(.vertical, 2)
                  .background(NativePalette.success.opacity(0.12), in: Capsule())
                }
                .buttonStyle(.plain)
                .help(model.L("查看运行中的虚拟机", "Inspect running VMs"))
              } else if let ver = model.overview?.version, !ver.isEmpty {
                Text(ver)
                  .font(.caption2.monospaced())
                  .foregroundStyle(NativePalette.textTertiary)
              }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
          }
          .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
          .navigationSplitViewColumnWidth(min: 196, ideal: 212, max: 240)
          .toolbar(removing: .sidebarToggle)
        } detail: {
          ZStack {
            NativePalette.canvas.ignoresSafeArea()
            persistentRoutePage(.workspaces) { NativeHomeView(model: model) }
            persistentRoutePage(.monitor) { NativeMonitorView(model: model) }
            persistentRoutePage(.projectSettings) { ProjectSettingsHubView(model: model) }
            persistentRoutePage(.proxy) { GlobalProxySettingsPane(model: model) }
            persistentRoutePage(.resources) { GlobalResourcesSettingsPane(model: model) }
          }
          .frame(maxWidth: .infinity, maxHeight: .infinity)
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
        model.workspaces?.runningWorkspaces.count ?? 0,
        model.monitorData?.totals.runningSessions ?? 0
      )
    }
  }
#endif
