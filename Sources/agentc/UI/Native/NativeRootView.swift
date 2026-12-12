#if os(macOS) && canImport(SwiftUI) && canImport(AppKit)
  import SwiftUI

  struct NativeRootView: View {
    @Bindable var model: NativeAppModel

    var body: some View {
      ZStack(alignment: .bottom) {
        NavigationSplitView {
          VStack(spacing: 0) {
            List(selection: Binding(
              get: { Optional(model.route) },
              set: { if let val = $0 { model.route = val } }
            )) {
              Section(model.L("控制台", "Overview")) {
                HStack(spacing: 8) {
                  NativeSidebarIcon(systemName: "square.stack", isSelected: model.route == .workspaces)
                  Text(model.L("工作区", "Workspaces"))
                  Spacer()
                  let runningCount = model.runningWorkspaceSet.count
                  if runningCount > 0 {
                    Text("\(runningCount)")
                      .font(.caption2.weight(.semibold).monospacedDigit())
                      .foregroundStyle(model.route == .workspaces ? .white : NativePalette.success)
                      .padding(.horizontal, 6)
                      .padding(.vertical, 1.5)
                      .background(
                        (model.route == .workspaces ? Color.white.opacity(0.22) : NativePalette.success.opacity(0.13)),
                        in: Capsule()
                      )
                  }
                }
                .tag(NativeRoute.workspaces)

                HStack(spacing: 8) {
                  NativeSidebarIcon(systemName: "waveform.path.ecg", isSelected: model.route == .monitor)
                  Text(model.L("运行监控", "Monitor"))
                  Spacer()
                  if (model.monitorData?.totals.errorCount ?? 0) > 0 {
                    NativeBadge(text: "\(model.monitorData?.totals.errorCount ?? 0)", color: NativePalette.danger)
                  } else if (model.monitorData?.totals.runningSessions ?? 0) > 0 {
                    Circle().fill(NativePalette.success).frame(width: 6, height: 6)
                  }
                }
                .tag(NativeRoute.monitor)
              }

              Section(model.L("本机全局", "Global")) {
                HStack(spacing: 8) {
                  NativeSidebarIcon(systemName: "network", isSelected: model.route == .proxy)
                  Text(model.L("全局代理", "Global Proxy"))
                  Spacer()
                  if model.proxyStatus?.enabled == true {
                    Circle().fill(NativePalette.success).frame(width: 6, height: 6)
                  }
                }
                .tag(NativeRoute.proxy)

                HStack(spacing: 8) {
                  NativeSidebarIcon(systemName: "shippingbox", isSelected: model.route == .resources)
                  Text(model.L("本机资源", "Resources"))
                }
                .tag(NativeRoute.resources)
              }

              Section(model.L("工作区配置", "Workspace Settings")) {
                if !(model.workspaces?.workspaces ?? []).isEmpty {
                  NativeDropdown(
                    selection: workspaceSelectionBinding,
                    options: (model.workspaces?.workspaces ?? []).map {
                      .init(value: $0.path, title: $0.name)
                    },
                    leadingIcon: "folder"
                  )
                  .padding(.bottom, 2)
                }

                HStack(spacing: 8) {
                  NativeSidebarIcon(systemName: "folder", isSelected: model.route == .files)
                  Text(model.L("文件与环境", "Files & Env"))
                }
                .tag(NativeRoute.files)

                HStack(spacing: 8) {
                  NativeSidebarIcon(systemName: "shield", isSelected: model.route == .persona)
                  Text(model.L("伪装与网络", "Persona & Net"))
                }
                .tag(NativeRoute.persona)

                HStack(spacing: 8) {
                  NativeSidebarIcon(systemName: "slider.horizontal.3", isSelected: model.route == .advanced)
                  Text(model.L("MCP 与高级", "MCP & Advanced"))
                }
                .tag(NativeRoute.advanced)

                HStack(spacing: 8) {
                  NativeSidebarIcon(systemName: "curlybraces", isSelected: model.route == .json)
                  Text(model.L("原始 JSON", "Raw JSON"))
                }
                .tag(NativeRoute.json)
              }
            }
            .listStyle(.sidebar)

            Divider()

            HStack(spacing: 6) {
              Circle()
                .fill((model.overview?.runtime.isEmpty == false) ? Color.green : Color.orange)
                .frame(width: 7, height: 7)
              Text(runtimeShortLabel)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
              Spacer()
              if let ver = model.overview?.version, !ver.isEmpty {
                Text(ver)
                  .font(.caption2.monospaced())
                  .foregroundStyle(.tertiary)
              }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
          }
          .navigationSplitViewColumnWidth(min: 196, ideal: 212, max: 240)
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
          .help(model.L("切换界面语言（当前：中文）", "Switch language (Current: EN)"))

          Button {
            Task { await model.refreshAll(showFeedback: true) }
          } label: {
            Image(systemName: "arrow.clockwise")
          }
          .buttonStyle(NativeIconButtonStyle())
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
  }
#endif
