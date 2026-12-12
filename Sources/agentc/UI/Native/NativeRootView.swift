#if os(macOS) && canImport(SwiftUI) && canImport(AppKit)
  import SwiftUI

  struct NativeRootView: View {
    @Bindable var model: NativeAppModel

    var body: some View {
      ZStack(alignment: .bottom) {
        NavigationSplitView {
          List(selection: Binding(
            get: { Optional(model.route) },
            set: { if let val = $0 { model.route = val } }
          )) {
            Section(model.L("控制台", "Overview")) {
              HStack {
                Label(model.L("工作区", "Workspaces"), systemImage: "folder.fill")
                Spacer()
                let runningCount = model.runningWorkspaceSet.count
                if runningCount > 0 {
                  NativeBadge(text: "\(runningCount)", color: .green)
                }
              }
              .tag(NativeRoute.workspaces)

              HStack {
                Label(model.L("运行监控", "Monitor"), systemImage: "waveform.path.ecg")
                Spacer()
                if (model.monitorData?.totals.errorCount ?? 0) > 0 {
                  NativeBadge(text: "\(model.monitorData?.totals.errorCount ?? 0)", color: .red)
                } else if (model.monitorData?.totals.runningSessions ?? 0) > 0 {
                  Circle().fill(.green).frame(width: 7, height: 7)
                }
              }
              .tag(NativeRoute.monitor)
            }

            Section(model.L("本机全局", "Global")) {
              HStack {
                Label(model.L("全局代理", "Global Proxy"), systemImage: "globe")
                Spacer()
                if model.proxyStatus?.enabled == true {
                  Circle().fill(.green).frame(width: 7, height: 7)
                }
              }
              .tag(NativeRoute.proxy)

              Label(model.L("本机资源", "Resources"), systemImage: "square.stack.3d.up")
                .tag(NativeRoute.resources)
            }

            Section(model.L("工作区配置", "Workspace Settings")) {
              if !(model.workspaces?.workspaces ?? []).isEmpty {
                Picker(model.L("工作区", "Workspace"), selection: workspaceSelectionBinding) {
                  ForEach(model.workspaces?.workspaces ?? [], id: \.path) { ws in
                    Text(ws.name).tag(ws.path)
                  }
                }
                .labelsHidden()
                .controlSize(.small)
              }

              Label(model.L("文件与环境", "Files & Env"), systemImage: "doc.text")
                .tag(NativeRoute.files)

              Label(model.L("伪装与网络", "Persona & Net"), systemImage: "shield.lefthalf.filled")
                .tag(NativeRoute.persona)

              Label(model.L("MCP 与高级", "MCP & Advanced"), systemImage: "slider.horizontal.3")
                .tag(NativeRoute.advanced)

              Label(model.L("原始 JSON", "Raw JSON"), systemImage: "curlybraces")
                .tag(NativeRoute.json)
            }
          }
          .listStyle(.sidebar)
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
              .font(.system(size: 11, weight: .bold, design: .monospaced))
              .foregroundStyle(.white)
              .frame(width: 22, height: 22)
              .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                  .fill(Color(red: 0.13, green: 0.13, blue: 0.15))
              )
            Text("agentc")
              .font(.headline)
          }
        }

        ToolbarItemGroup(placement: .primaryAction) {
          HStack(spacing: 5) {
            Circle()
              .fill((model.overview?.runtime.isEmpty == false) ? Color.green : Color.orange)
              .frame(width: 7, height: 7)
            Text(runtimeShortLabel)
              .font(.caption.weight(.medium))
              .foregroundStyle(.secondary)
          }
          .padding(.horizontal, 9)
          .padding(.vertical, 4)
          .background(.quaternary.opacity(0.6), in: Capsule())

          Button {
            model.isChinese.toggle()
          } label: {
            Text(model.isChinese ? "中" : "EN")
              .font(.caption.weight(.semibold))
              .frame(minWidth: 20)
          }
          .help(model.L("切换界面语言", "Switch language"))

          Button {
            Task { await model.refreshAll(showFeedback: true) }
          } label: {
            Image(systemName: "arrow.clockwise")
          }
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
