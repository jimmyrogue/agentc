#if os(macOS) && canImport(SwiftUI) && canImport(AppKit)
  import AgentIsolation
  import SwiftUI

  struct NativeHomeView: View {
    @Bindable var model: NativeAppModel

    var body: some View {
      NativePageScaffold(
        title: model.L("工作区", "Workspaces"),
        scopeBadge: "\(workspaceItems.count)",
        scopeIsGlobal: false,
        subtitle: model.L("选择一个本地代码目录，在独立隔离的 Linux 虚拟机中启动 Agent。", "Launch isolated Linux VM agent sessions for your local projects.")
      ) {
        HStack(spacing: 8) {
          if let proxy = model.proxyStatus, proxy.enabled {
            Button {
              model.route = .proxy
            } label: {
              HStack(spacing: 5) {
                Circle().fill(.green).frame(width: 6, height: 6)
                Text(proxy.selectedNode ?? model.L("全局代理", "Global Proxy"))
                  .lineLimit(1)
              }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
          }

          Button {
            Task { await model.pickAndAddWorkspace() }
          } label: {
            Label(model.L("添加工作区", "Add Workspace"), systemImage: "plus")
          }
          .buttonStyle(.borderedProminent)
          .controlSize(.small)
        }
      } content: {
        if let setup = model.setupStatus, (!setup.ready || setup.running || setup.error != nil) {
          SetupBannerCard(model: model, setup: setup)
        }

        NativeSection(model.L("已添加的工作区", "Configured Workspaces")) {
          if workspaceItems.isEmpty {
            VStack(spacing: 10) {
              Image(systemName: "folder.badge.plus")
                .font(.system(size: 28))
                .foregroundStyle(.secondary)
              Text(model.L("暂无工作区", "No Workspaces"))
                .font(.headline)
              Text(model.L("点击右上角「添加工作区」，选择一个代码目录即可开始。", "Click Add Workspace to pick a project directory."))
                .font(.caption)
                .foregroundStyle(.secondary)
              Button(model.L("添加工作区", "Add Workspace")) {
                Task { await model.pickAndAddWorkspace() }
              }
              .buttonStyle(.borderedProminent)
              .controlSize(.small)
              .padding(.top, 2)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 34)
          } else {
            ForEach(Array(workspaceItems.enumerated()), id: \.element.path) { index, ws in
              if index > 0 {
                Divider().padding(.leading, 56)
              }
              WorkspaceRowView(
                model: model,
                workspace: ws,
                isRunning: model.runningWorkspaceSet.contains(ws.path),
                isExpanded: model.expandedWorkspacePath == ws.path,
                onToggleExpand: {
                  withAnimation(.snappy(duration: 0.24)) {
                    if model.expandedWorkspacePath == ws.path {
                      model.expandedWorkspacePath = nil
                    } else {
                      model.expandedWorkspacePath = ws.path
                      _ = model.loadProject(for: ws.path)
                    }
                  }
                }
              )
            }
          }
        }
      }
    }

    private var workspaceItems: [WorkspaceSummary] {
      model.workspaces?.workspaces ?? []
    }
  }

  private struct SetupBannerCard: View {
    @Bindable var model: NativeAppModel
    let setup: SetupStatusResponse

    var body: some View {
      NativeSection(model.L("运行环境初始化", "Environment Setup")) {
        VStack(alignment: .leading, spacing: 10) {
          HStack {
            Label {
              Text(model.L("首次使用需下载基础组件与 Linux 内核", "First-run setup downloads bootstrap, presets, and Linux kernel"))
                .font(.body.weight(.medium))
            } icon: {
              Image(systemName: setup.error != nil ? "exclamationmark.triangle.fill" : "sparkles")
                .foregroundStyle(setup.error != nil ? .red : .orange)
            }
            Spacer()
            Button {
              Task { await model.prepareSetup() }
            } label: {
              if setup.running || model.isPreparingSetup {
                HStack(spacing: 6) {
                  ProgressView().controlSize(.small)
                  Text(model.L("准备中…", "Preparing…"))
                }
              } else {
                Text(model.L("一键准备", "Prepare Now"))
              }
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .disabled(setup.running || model.isPreparingSetup)
          }

          HStack(spacing: 8) {
            ForEach(setup.items, id: \.id) { item in
              HStack(spacing: 5) {
                Image(systemName: item.installed ? "checkmark.circle.fill" : "circle.dashed")
                  .foregroundStyle(item.installed ? .green : .secondary)
                  .font(.caption)
                Text(stepLabel(item.id))
                  .font(.caption)
                  .foregroundStyle(item.installed ? .primary : .secondary)
              }
              .padding(.horizontal, 8)
              .padding(.vertical, 3)
              .background(.quaternary.opacity(0.6), in: Capsule())
            }
          }

          if let err = setup.error, !err.isEmpty {
            Text(err)
              .font(.caption)
              .foregroundStyle(.red)
          }
        }
        .padding(.horizontal, NativeMetrics.rowPadH)
        .padding(.vertical, NativeMetrics.rowPadV)
      }
    }

    private func stepLabel(_ id: String) -> String {
      switch id {
      case "bootstrap": return model.L("引导组件", "Bootstrap")
      case "presets": return model.L("预设脚本", "Presets")
      case "kernel": return model.L("Linux 内核", "Linux Kernel")
      case "image": return model.L("基础镜像", "Base Image")
      default: return id
      }
    }
  }

  private struct WorkspaceRowView: View {
    @Bindable var model: NativeAppModel
    let workspace: WorkspaceSummary
    let isRunning: Bool
    let isExpanded: Bool
    let onToggleExpand: () -> Void

    @State private var selectedAgentId: String = "claude"

    var body: some View {
      VStack(spacing: 0) {
        HStack(spacing: 12) {
          ZStack(alignment: .bottomTrailing) {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
              .fill(.quaternary.opacity(0.75))
              .frame(width: 34, height: 34)
              .overlay(
                Image(systemName: "folder.fill")
                  .font(.system(size: 15))
                  .foregroundStyle(.secondary)
              )
            if isRunning {
              Circle()
                .fill(.green)
                .frame(width: 9, height: 9)
                .overlay(Circle().stroke(Color(nsColor: .controlBackgroundColor), lineWidth: 1.5))
                .offset(x: 2, y: 2)
            }
          }

          VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
              Text(workspace.name)
                .font(.body.weight(.medium))
                .lineLimit(1)
              if isRunning {
                NativeBadge(text: model.L("运行中", "Running"), color: .green)
              }
              if workspace.issueCount > 0 {
                NativeBadge(text: model.L("\(workspace.issueCount) 警告", "\(workspace.issueCount) issues"), color: .orange)
              }
            }
            Text(model.shortenPath(workspace.path))
              .font(.caption.monospaced())
              .foregroundStyle(.secondary)
              .lineLimit(1)
              .truncationMode(.middle)
          }

          Spacer(minLength: 8)

          HStack(spacing: 6) {
            HStack(spacing: 0) {
              Button {
                Task { await model.launch(workspacePath: workspace.path, mode: "run", agentId: effectiveAgent.id) }
              } label: {
                HStack(spacing: 5) {
                  Image(systemName: effectiveAgent.symbol)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(effectiveAgent.tint)
                  Text(model.L("启动", "Launch"))
                    .font(.callout.weight(.medium))
                }
                .padding(.horizontal, 10)
                .frame(height: 26)
              }
              .buttonStyle(.plain)

              Divider().frame(height: 15)

              Menu {
                ForEach(model.orderedAgents) { agent in
                  Button {
                    selectedAgentId = agent.id
                    saveDefaultAgent(agent.id)
                    Task { await model.launch(workspacePath: workspace.path, mode: "run", agentId: agent.id) }
                  } label: {
                    Label(agent.name, systemImage: agent.symbol)
                  }
                }
                Divider()
                Button {
                  Task { await model.launch(workspacePath: workspace.path, mode: "sh") }
                } label: {
                  Label(model.L("打开容器 Shell", "Open Container Shell"), systemImage: "apple.terminal")
                }
              } label: {
                Image(systemName: "chevron.down")
                  .font(.system(size: 9.5, weight: .semibold))
                  .foregroundStyle(.secondary)
                  .frame(width: 24, height: 26)
              }
              .menuStyle(.borderlessButton)
              .menuIndicator(.hidden)
              .fixedSize()
            }
            .background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(
              RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(Color(nsColor: .separatorColor), lineWidth: 0.75)
            )

            Button(action: onToggleExpand) {
              Image(systemName: "slider.horizontal.3")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(isExpanded ? Color.accentColor : Color.secondary)
                .frame(width: 26, height: 26)
                .background(
                  RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(isExpanded ? Color.accentColor.opacity(0.13) : Color.clear)
                )
            }
            .buttonStyle(.plain)
            .help(model.L("运行参数", "Launch parameters"))
          }
        }
        .padding(.horizontal, NativeMetrics.rowPadH)
        .padding(.vertical, NativeMetrics.rowPadV)
        .contentShape(Rectangle())
        .contextMenu {
          Button {
            Task { await model.launch(workspacePath: workspace.path, mode: "sh") }
          } label: {
            Label(model.L("打开容器 Shell", "Open Container Shell"), systemImage: "apple.terminal")
          }
          Button {
            model.selectWorkspace(path: workspace.path)
            model.route = .files
          } label: {
            Label(model.L("工作区设置…", "Workspace Settings…"), systemImage: "gearshape")
          }
          Button {
            model.revealPath(workspace.path)
          } label: {
            Label(model.L("在访达中显示", "Reveal in Finder"), systemImage: "folder")
          }
          Divider()
          Button(role: .destructive) {
            model.removeWorkspace(path: workspace.path)
          } label: {
            Label(model.L("从列表移除", "Remove from List"), systemImage: "trash")
          }
        }

        if isExpanded {
          WorkspaceParamsDrawer(model: model, workspace: workspace)
            .transition(.opacity)
        }
      }
      .onAppear {
        selectedAgentId = workspace.defaultAgent
      }
      .onChange(of: workspace.defaultAgent) { _, newValue in
        selectedAgentId = newValue
      }
    }

    private var effectiveAgent: KnownAgentDescriptor {
      KnownAgentDescriptor.descriptor(for: selectedAgentId)
    }

    private func saveDefaultAgent(_ agentId: String) {
      var settings = model.loadProject(for: workspace.path)?.settings ?? ProjectSettings()
      var agent = settings.agent ?? ProjectSettings.AgentSettings()
      let envLayers = (agent.configurations ?? []).filter { !model.interactiveAgentIDs.contains($0) }
      agent.configurations = envLayers + [agentId]
      settings.agent = agent
      model.saveProjectSettings(settings, workspacePath: workspace.path)
    }
  }

  private struct WorkspaceParamsDrawer: View {
    @Bindable var model: NativeAppModel
    let workspace: WorkspaceSummary

    private var currentSettings: ProjectSettings {
      model.projectCache[workspace.path]?.settings ?? ProjectSettings()
    }

    private var currentAgent: ProjectSettings.AgentSettings {
      currentSettings.agent ?? ProjectSettings.AgentSettings()
    }

    var body: some View {
      VStack(alignment: .leading, spacing: 10) {
        Divider()

        Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 9) {
          GridRow {
            Text(model.L("容器镜像", "Image"))
              .font(.caption.weight(.medium))
              .foregroundStyle(.secondary)
              .frame(width: 72, alignment: .leading)
            Picker("", selection: imageBinding) {
              Text(model.L("官方默认 (claudec:latest)", "Official Default (claudec:latest)")).tag("")
              ForEach(availableImageRefs, id: \.self) { ref in
                Text(ref).tag(ref)
              }
            }
            .labelsHidden()
            .controlSize(.small)
            .frame(maxWidth: 320, alignment: .leading)
          }

          GridRow {
            Text(model.L("虚拟机算力", "Compute"))
              .font(.caption.weight(.medium))
              .foregroundStyle(.secondary)
            HStack(spacing: 8) {
              Picker("", selection: cpuBinding) {
                Text("2 CPU").tag(2)
                Text("4 CPU").tag(4)
                Text("6 CPU").tag(6)
                Text("8 CPU").tag(8)
              }
              .labelsHidden()
              .controlSize(.small)
              .frame(width: 96)

              Picker("", selection: memBinding) {
                Text("2 GB").tag(2048)
                Text("4 GB").tag(4096)
                Text("8 GB").tag(8192)
                Text("16 GB").tag(16384)
              }
              .labelsHidden()
              .controlSize(.small)
              .frame(width: 96)
            }
          }

          GridRow {
            Text(model.L("终端与方案", "Terminal"))
              .font(.caption.weight(.medium))
              .foregroundStyle(.secondary)
            HStack(spacing: 8) {
              Picker("", selection: terminalBinding) {
                ForEach(model.terminals?.terminals.filter(\.installed) ?? [], id: \.id) { term in
                  Text(term.name).tag(term.id)
                }
                Text(model.L("仅复制命令", "Copy Command")).tag("copy")
              }
              .labelsHidden()
              .controlSize(.small)
              .frame(width: 150)

              Picker("", selection: profileBinding) {
                Text("default").tag("")
                ForEach((model.profiles?.profiles.map(\.name) ?? []).filter { $0 != "default" }, id: \.self) { name in
                  Text(name).tag(name)
                }
              }
              .labelsHidden()
              .controlSize(.small)
              .frame(width: 120)
            }
          }

          if !model.nonInteractiveEnvPresets.isEmpty {
            GridRow {
              Text(model.L("工具环境", "Toolchains"))
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
              HStack(spacing: 6) {
                ForEach(model.nonInteractiveEnvPresets.prefix(6), id: \.self) { preset in
                  let active = currentEnvLayers.contains(preset)
                  Button {
                    toggleEnvLayer(preset)
                  } label: {
                    Text(preset)
                      .font(.caption.monospaced())
                      .padding(.horizontal, 8)
                      .padding(.vertical, 3)
                      .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                          .fill(active ? Color.accentColor.opacity(0.16) : Color.secondary.opacity(0.1))
                      )
                      .foregroundStyle(active ? Color.accentColor : Color.secondary)
                  }
                  .buttonStyle(.plain)
                }
              }
            }
          }
        }

        HStack {
          Spacer()
          Button {
            model.selectWorkspace(path: workspace.path)
            model.route = .files
          } label: {
            Label(model.L("完整工作区配置…", "All Workspace Settings…"), systemImage: "gearshape")
              .font(.caption)
          }
          .buttonStyle(.link)
        }
      }
      .padding(.horizontal, NativeMetrics.rowPadH)
      .padding(.bottom, 12)
      .background(.quaternary.opacity(0.25))
    }

    private var availableImageRefs: [String] {
      var refs = (model.images?.images.map(\.reference) ?? [])
      if let cur = currentAgent.image, !cur.isEmpty, !refs.contains(cur) {
        refs.insert(cur, at: 0)
      }
      return refs
    }

    private var currentEnvLayers: [String] {
      (currentAgent.configurations ?? workspace.envLayers).filter {
        !model.interactiveAgentIDs.contains($0)
      }
    }

    private var imageBinding: Binding<String> {
      Binding(
        get: { currentAgent.image ?? "" },
        set: { newValue in
          var s = currentSettings
          var a = s.agent ?? ProjectSettings.AgentSettings()
          a.image = newValue.isEmpty ? nil : newValue
          s.agent = a
          model.saveProjectSettings(s, workspacePath: workspace.path, toastMessage: model.L("镜像已更新", "Image updated"))
        }
      )
    }

    private var cpuBinding: Binding<Int> {
      Binding(
        get: { currentAgent.cpus ?? workspace.cpus ?? 4 },
        set: { newValue in
          var s = currentSettings
          var a = s.agent ?? ProjectSettings.AgentSettings()
          a.cpus = newValue
          s.agent = a
          model.saveProjectSettings(s, workspacePath: workspace.path)
        }
      )
    }

    private var memBinding: Binding<Int> {
      Binding(
        get: { currentAgent.memoryMiB ?? workspace.memoryMiB ?? 4096 },
        set: { newValue in
          var s = currentSettings
          var a = s.agent ?? ProjectSettings.AgentSettings()
          a.memoryMiB = newValue
          s.agent = a
          model.saveProjectSettings(s, workspacePath: workspace.path)
        }
      )
    }

    private var terminalBinding: Binding<String> {
      Binding(
        get: { model.terminals?.selectedTerminal ?? "terminal" },
        set: { model.selectTerminal(id: $0) }
      )
    }

    private var profileBinding: Binding<String> {
      Binding(
        get: {
          let p = currentAgent.profile ?? ""
          return p == "default" ? "" : p
        },
        set: { newValue in
          var s = currentSettings
          var a = s.agent ?? ProjectSettings.AgentSettings()
          a.profile = newValue.isEmpty ? nil : newValue
          s.agent = a
          model.saveProjectSettings(s, workspacePath: workspace.path)
        }
      )
    }

    private func toggleEnvLayer(_ preset: String) {
      var s = currentSettings
      var a = s.agent ?? ProjectSettings.AgentSettings()
      let existing = a.configurations ?? []
      let agentId = existing.last(where: { model.interactiveAgentIDs.contains($0) }) ?? workspace.defaultAgent
      var layers = existing.filter { !model.interactiveAgentIDs.contains($0) }
      if let idx = layers.firstIndex(of: preset) {
        layers.remove(at: idx)
      } else {
        layers.append(preset)
      }
      a.configurations = layers + [agentId]
      s.agent = a
      model.saveProjectSettings(s, workspacePath: workspace.path)
    }
  }
#endif
