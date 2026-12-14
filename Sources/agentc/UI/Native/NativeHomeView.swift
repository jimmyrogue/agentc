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
        subtitle: model.L("添加本地代码目录后，一键在独立隔离的 Linux 虚拟机中启动 Agent。", "Add a local project folder and launch an isolated Linux VM agent in one click.")
      ) {
        HStack(spacing: 8) {
          if let proxy = model.proxyStatus, proxy.enabled {
            Button {
              model.route = .proxy
            } label: {
              HStack(spacing: 6) {
                Circle().fill(.green).frame(width: 6, height: 6)
                Text(proxy.selectedNode ?? model.L("全局代理", "Global Proxy"))
                  .lineLimit(1)
              }
            }
            .buttonStyle(NativeSecondaryButtonStyle())
          }

          Button {
            Task { await model.pickAndAddWorkspace() }
          } label: {
            Label(model.L("添加工作区", "Add Workspace"), systemImage: "plus")
          }
          .buttonStyle(NativePrimaryButtonStyle())
        }
      } content: {
        if let setup = model.setupStatus, (!setup.ready || setup.running || setup.error != nil) {
          SetupBannerCard(model: model, setup: setup)
        }

        let preflight = model.preflightWarnings
        if !preflight.isEmpty {
          HStack(alignment: .center, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
              .foregroundStyle(NativePalette.warning)
              .font(.system(size: 13.5))
            Text(preflight.first ?? "")
              .font(.caption)
              .foregroundStyle(NativePalette.textPrimary)
              .lineLimit(2)
            Spacer(minLength: 8)
            Button(model.L("去处理", "Review")) {
              model.openProjectSettings(.persona)
            }
            .buttonStyle(NativeSecondaryButtonStyle())
          }
          .padding(.horizontal, 12)
          .padding(.vertical, 9)
          .background(NativePalette.warning.opacity(0.09), in: RoundedRectangle(cornerRadius: NativeMetrics.cardRadius, style: .continuous))
          .overlay(
            RoundedRectangle(cornerRadius: NativeMetrics.cardRadius, style: .continuous)
              .strokeBorder(NativePalette.warning.opacity(0.28), lineWidth: 1)
          )
        }

        NativeSection(model.L("项目列表", "Projects")) {
          if workspaceItems.isEmpty {
            VStack(spacing: 12) {
              Image(systemName: "folder.badge.plus")
                .font(.system(size: 28))
                .foregroundStyle(.secondary)
              Text(model.L("还没有添加项目", "No Projects Yet"))
                .font(.headline)
              Text(
                model.L(
                  "三步开始：1. 在「网络代理」选好节点 → 2. 添加代码目录 → 3. 点启动进入隔离终端。",
                  "3 steps: 1. Pick a node in Network Proxy → 2. Add a project folder → 3. Click Launch."
                )
              )
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
              Button(model.L("添加工作区", "Add Workspace")) {
                Task { await model.pickAndAddWorkspace() }
              }
              .buttonStyle(NativePrimaryButtonStyle())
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
                  withAnimation(.easeInOut(duration: 0.16)) {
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
            .buttonStyle(NativePrimaryButtonStyle())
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
            if isRunning {
              Button {
                model.stopWorkspaceSessions(workspacePath: workspace.path)
              } label: {
                Image(systemName: "stop.fill")
                  .font(.system(size: 10.5, weight: .semibold))
              }
              .buttonStyle(NativeDestructiveButtonStyle())
              .focusEffectDisabled()
              .help(model.L("停止运行中的虚拟机", "Stop running VM"))
            }

            HStack(spacing: 0) {
              Button {
                Task { await model.launch(workspacePath: workspace.path, mode: "run", agentId: effectiveAgent.id) }
              } label: {
                HStack(spacing: 6) {
                  AgentBrandBadge(agentId: effectiveAgent.id, size: 17)
                  Text(model.L("启动", "Launch"))
                    .font(.callout.weight(.medium))
                }
                .padding(.horizontal, 10)
                .frame(height: NativeMetrics.controlHeight)
              }
              .buttonStyle(.plain)
              .focusEffectDisabled()

              Divider().frame(height: 16)

              Menu {
                ForEach(model.orderedAgents) { agent in
                  Button {
                    selectedAgentId = agent.id
                    saveDefaultAgent(agent.id)
                    Task { await model.launch(workspacePath: workspace.path, mode: "run", agentId: agent.id) }
                  } label: {
                    Label {
                      Text(agent.name)
                    } icon: {
                      Image(nsImage: AgentBrandIcon.nsImage(for: agent.id, size: 15))
                        .renderingMode(.original)
                    }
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
                  .foregroundStyle(NativePalette.textSecondary)
                  .frame(width: 24, height: NativeMetrics.controlHeight)
              }
              .menuStyle(.borderlessButton)
              .menuIndicator(.hidden)
              .focusEffectDisabled()
              .fixedSize()
            }
            .background(NativePalette.surface, in: RoundedRectangle(cornerRadius: NativeMetrics.controlRadius, style: .continuous))
            .overlay(
              RoundedRectangle(cornerRadius: NativeMetrics.controlRadius, style: .continuous)
                .strokeBorder(NativePalette.border, lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.04), radius: 1, y: 0.5)

            Button(action: onToggleExpand) {
              Image(systemName: "slider.horizontal.3")
            }
            .buttonStyle(NativeIconButtonStyle(isActive: isExpanded))
            .focusEffectDisabled()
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
            model.openProjectSettings(.files)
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
              .foregroundStyle(NativePalette.textSecondary)
              .frame(width: 72, alignment: .leading)
            NativeDropdown(
              selection: imageBinding,
              options: [
                .init(value: "", title: model.L("官方默认 (claudec:latest)", "Official Default (claudec:latest)"))
              ] + availableImageRefs.map { .init(value: $0, title: $0) }
            )
            .frame(maxWidth: 320, alignment: .leading)
          }

          GridRow {
            Text(model.L("虚拟机算力", "Compute"))
              .font(.caption.weight(.medium))
              .foregroundStyle(NativePalette.textSecondary)
            HStack(spacing: 8) {
              NativeDropdown(
                selection: cpuBinding,
                options: [2, 4, 6, 8].map { .init(value: $0, title: "\($0) CPU") }
              )
              .frame(width: 100)

              NativeDropdown(
                selection: memBinding,
                options: [
                  .init(value: 2048, title: "2 GB"),
                  .init(value: 4096, title: "4 GB"),
                  .init(value: 8192, title: "8 GB"),
                  .init(value: 16384, title: "16 GB"),
                ]
              )
              .frame(width: 100)
            }
          }

          GridRow {
            Text(model.L("终端与方案", "Terminal"))
              .font(.caption.weight(.medium))
              .foregroundStyle(NativePalette.textSecondary)
            HStack(spacing: 8) {
              NativeDropdown(
                selection: terminalBinding,
                options: (model.terminals?.terminals.filter(\.installed) ?? []).map {
                  .init(value: $0.id, title: $0.name)
                } + [.init(value: "copy", title: model.L("仅复制命令", "Copy Command"))],
                leadingIcon: "apple.terminal"
              )
              .frame(width: 156)

              NativeDropdown(
                selection: profileBinding,
                options: profileDropdownOptions,
                leadingIcon: "person.crop.circle"
              )
              .frame(width: 148)
            }
          }

          if !model.nonInteractiveEnvPresets.isEmpty {
            GridRow {
              Text(model.L("工具环境", "Toolchains"))
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
              HStack(spacing: 6) {
                ForEach(model.nonInteractiveEnvPresets.prefix(6), id: \.self) { preset in
                  NativeFilterChip(
                    title: preset,
                    isSelected: currentEnvLayers.contains(preset),
                    monospaced: true
                  ) {
                    toggleEnvLayer(preset)
                  }
                }
              }
            }
          }
        }

        HStack {
          Spacer()
          Button {
            model.selectWorkspace(path: workspace.path)
            model.openProjectSettings(.files)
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

    private var isolatedProfileSlug: String {
      let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
      let cleaned = workspace.name.unicodeScalars.map { allowed.contains($0) ? Character($0) : "-" }
      let slug = String(cleaned).trimmingCharacters(in: CharacterSet(charactersIn: "-")).lowercased()
      return slug.isEmpty ? "workspace" : String(slug.prefix(32))
    }

    private var profileDropdownOptions: [NativeDropdown<String>.Option] {
      let existing = (model.profiles?.profiles.map(\.name) ?? []).filter { $0 != "default" }
      var opts: [NativeDropdown<String>.Option] = [.init(value: "", title: "default")]
      opts += existing.map { .init(value: $0, title: $0) }
      let slug = isolatedProfileSlug
      if !existing.contains(slug) {
        opts.append(
          .init(
            value: "__create_isolated__",
            title: model.L("＋ 创建专属环境 (\(slug))", "+ Isolated (\(slug))")
          )
        )
      }
      return opts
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
          if newValue == "__create_isolated__" {
            a.profile = isolatedProfileSlug
          } else {
            a.profile = newValue.isEmpty ? nil : newValue
          }
          s.agent = a
          model.saveProjectSettings(
            s,
            workspacePath: workspace.path,
            toastMessage: newValue == "__create_isolated__"
              ? model.L("已绑定专属隔离环境 \(isolatedProfileSlug)", "Bound isolated profile \(isolatedProfileSlug)")
              : nil
          )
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
