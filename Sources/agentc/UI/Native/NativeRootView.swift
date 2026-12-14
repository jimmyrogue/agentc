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
              NativeSidebarSectionHeader(title: model.L("控制台", "Overview"), topPadding: 6)

              NativeSidebarRow(
                title: model.L("工作区", "Workspaces"),
                systemName: "square.stack",
                isSelected: model.route == .workspaces,
                action: { model.route = .workspaces }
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
                action: { model.route = .monitor }
              ) {
                if (model.monitorData?.totals.errorCount ?? 0) > 0 {
                  NativeBadge(text: "\(model.monitorData?.totals.errorCount ?? 0)", color: NativePalette.danger)
                } else if (model.monitorData?.totals.runningSessions ?? 0) > 0 {
                  Circle().fill(NativePalette.success).frame(width: 6, height: 6)
                }
              }

              NativeSidebarSectionHeader(title: model.L("本机全局", "Global"))

              NativeSidebarRow(
                title: model.L("全局代理", "Global Proxy"),
                systemName: "network",
                isSelected: model.route == .proxy,
                action: { model.route = .proxy }
              ) {
                if model.proxyStatus?.enabled == true {
                  Circle().fill(NativePalette.success).frame(width: 6, height: 6)
                }
              }

              NativeSidebarRow(
                title: model.L("本机资源", "Resources"),
                systemName: "shippingbox",
                isSelected: model.route == .resources,
                action: { model.route = .resources }
              )

              NativeSidebarSectionHeader(title: model.L("工作区配置", "Workspace Settings"))

              if !(model.workspaces?.workspaces ?? []).isEmpty {
                NativeDropdown(
                  selection: workspaceSelectionBinding,
                  options: (model.workspaces?.workspaces ?? []).map {
                    .init(value: $0.path, title: $0.name)
                  },
                  leadingIcon: "folder"
                )
                .padding(.horizontal, 2)
                .padding(.bottom, 4)
              }

              NativeSidebarRow(
                title: model.L("文件与环境", "Files & Env"),
                systemName: "folder",
                isSelected: model.route == .files,
                action: { model.route = .files }
              )

              NativeSidebarRow(
                title: model.L("伪装与网络", "Persona & Net"),
                systemName: "shield",
                isSelected: model.route == .persona,
                action: { model.route = .persona }
              )

              NativeSidebarRow(
                title: model.L("MCP 与高级", "MCP & Advanced"),
                systemName: "slider.horizontal.3",
                isSelected: model.route == .advanced,
                action: { model.route = .advanced }
              )

              NativeSidebarRow(
                title: model.L("原始 JSON", "Raw JSON"),
                systemName: "curlybraces",
                isSelected: model.route == .json,
                action: { model.route = .json }
              )
            }
            .padding(.horizontal, 10)

            Spacer(minLength: 8)

            Divider()

            HStack(spacing: 6) {
              Circle()
                .fill((model.overview?.runtime.isEmpty == false) ? NativePalette.success : NativePalette.warning)
                .frame(width: 7, height: 7)
              Text(runtimeShortLabel)
                .font(.caption.weight(.medium))
                .foregroundStyle(NativePalette.textSecondary)
                .lineLimit(1)

              if let cc = sidebarCountryCode {
                Text(cc)
                  .font(.caption2.monospaced().weight(.semibold))
                  .foregroundStyle(NativePalette.accent)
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
          Group {
            switch model.route {
            case .workspaces:
              NativeHomeView(model: model)
            case .monitor:
              NativeMonitorView(model: model)
            case .proxy:
              GlobalProxySettingsPane(model: model)
            case .resources:
              GlobalResourcesSettingsPane(model: model)
            case .files:
              WorkspaceFilesSettingsPane(model: model)
            case .persona:
              WorkspacePersonaSettingsPane(model: model)
            case .advanced:
              WorkspaceAdvancedSettingsPane(model: model)
            case .json:
              WorkspaceJSONSettingsPane(model: model)
            }
          }
          .frame(maxWidth: .infinity, maxHeight: .infinity)
          .transaction { $0.animation = nil }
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
          .transition(.move(edge: .bottom).combined(with: .opacity))
        }
      }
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

    private var workspaceSelectionBinding: Binding<String> {
      Binding(
        get: { model.activeWorkspacePath },
        set: { newPath in
          if !newPath.isEmpty && newPath != model.activeWorkspacePath {
            model.selectWorkspace(path: newPath)
          }
        }
      )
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
