#if os(macOS) && canImport(SwiftUI) && canImport(AppKit)
  import AgentIsolation
  import SwiftUI

  struct NativeHomeView: View {
    @Bindable var model: NativeAppModel

    var body: some View {
      NativePageScaffold(
        title: model.L("工作区", "Workspaces"),
        scopeBadge: "\(workspaceItems.count)",
        scopeIsGlobal: false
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
            Label(model.L("添加项目", "Add Project"), systemImage: "plus")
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
                  "添加一个项目文件夹，或一键创建体验沙箱即可在隔离 Linux 虚拟机中启动 AI 助手。（网络代理为可选项）",
                  "Add a project folder or create a sandbox playground to launch AI agents inside an isolated Linux VM. Network proxy is optional."
                )
              )
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
              HStack(spacing: 10) {
                Button(model.L("添加项目", "Add Project")) {
                  Task { await model.pickAndAddWorkspace() }
                }
                .buttonStyle(NativePrimaryButtonStyle())

                Button {
                  Task { await model.createPlaygroundWorkspace() }
                } label: {
                  Label(model.L("创建体验沙箱", "Create Playground"), systemImage: "sparkles")
                }
                .buttonStyle(NativeSecondaryButtonStyle())
              }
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

    private var isRunning: Bool {
      setup.running || model.isPreparingSetup
    }

    var body: some View {
      NativeSection(model.L("首次准备", "First-Run Setup")) {
        VStack(alignment: .leading, spacing: 10) {
          HStack {
            Label {
              if isRunning {
                let stepName = setup.currentStep.map { model.setupStepLabel($0) }
                Text(
                  stepName.map {
                    model.L("正在自动准备：\($0)…", "Preparing automatically: \($0)…")
                  } ?? model.L("正在自动准备运行环境…", "Preparing runtime automatically…")
                )
                .font(.body.weight(.medium))
              } else if setup.error != nil {
                Text(model.L("部分运行文件准备失败，可重试或配置网络代理。", "Runtime setup failed. Retry or configure Network Proxy."))
                  .font(.body.weight(.medium))
              } else {
                Text(model.L("还差几个运行文件，正在等待自动安装。", "A few runtime files are needed."))
                  .font(.body.weight(.medium))
              }
            } icon: {
              if isRunning {
                ProgressView().controlSize(.small)
              } else {
                Image(systemName: setup.error != nil ? "exclamationmark.triangle.fill" : "sparkles")
                  .foregroundStyle(setup.error != nil ? .red : .orange)
              }
            }
            Spacer()
            if setup.error != nil {
              Button(model.L("网络代理", "Network Proxy")) {
                model.route = .proxy
              }
              .buttonStyle(NativeSecondaryButtonStyle())
            }
            Button {
              Task { await model.prepareSetup() }
            } label: {
              if isRunning {
                Text(model.L("准备中…", "Preparing…"))
              } else if setup.error != nil {
                Text(model.L("重试", "Retry"))
              } else {
                Text(model.L("一键准备", "Prepare Now"))
              }
            }
            .buttonStyle(NativePrimaryButtonStyle())
            .disabled(isRunning)
          }

          HStack(spacing: 8) {
            ForEach(setup.items, id: \.id) { item in
              let isCurrent = isRunning && setup.currentStep == item.id && !item.installed
              HStack(spacing: 5) {
                if item.installed {
                  Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .font(.caption)
                } else if isCurrent {
                  ProgressView()
                    .controlSize(.mini)
                } else {
                  Image(systemName: "circle.dashed")
                    .foregroundStyle(.secondary)
                    .font(.caption)
                }
                Text(model.setupStepLabel(item.id))
                  .font(.caption)
                  .foregroundStyle(item.installed || isCurrent ? .primary : .secondary)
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
  }

  private struct WorkspaceRowView: View {
    @Bindable var model: NativeAppModel
    let workspace: WorkspaceSummary
    let isRunning: Bool
    let isExpanded: Bool
    let onToggleExpand: () -> Void

    @State private var selectedAgentId: String = "claude"
    @State private var showAppearanceSheet = false

    var body: some View {
      VStack(spacing: 0) {
        HStack(spacing: 12) {
          Button {
            showAppearanceSheet = true
          } label: {
            ZStack(alignment: .bottomTrailing) {
              WorkspaceIconBadge(icon: workspace.icon, colorToken: workspace.iconColor, size: 34)
              if isRunning {
                Circle()
                  .fill(.green)
                  .frame(width: 9, height: 9)
                  .overlay(Circle().stroke(Color(nsColor: .controlBackgroundColor), lineWidth: 1.5))
                  .offset(x: 2, y: 2)
              }
            }
          }
          .buttonStyle(.plain)
          .focusEffectDisabled()
          .help(model.L("点击修改项目名称与图标", "Click to edit name & icon"))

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
                  Label(model.L("打开终端", "Open Shell"), systemImage: "apple.terminal")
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
            showAppearanceSheet = true
          } label: {
            Label(model.L("重命名与更换图标…", "Rename & Change Icon…"), systemImage: "pencil")
          }
          Divider()
          Button {
            Task { await model.launch(workspacePath: workspace.path, mode: "sh") }
          } label: {
            Label(model.L("打开终端", "Open Shell"), systemImage: "apple.terminal")
          }
          if UIService.agentUpdaterSpecs[selectedAgentId] != nil {
            let wsProfile = {
              let raw = model.projectCache[workspace.path]?.settings.agent?.profile?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
              return raw.isEmpty ? "default" : raw
            }()
            Button {
              Task {
                await model.updateProfileAgents(
                  profileName: wsProfile,
                  agentId: selectedAgentId
                )
              }
            } label: {
              Label(
                model.L("更新 \(effectiveAgent.name)", "Update \(effectiveAgent.name)"),
                systemImage: "arrow.down.circle"
              )
            }
            .disabled(model.updatingAgentProfiles.contains(wsProfile))
          }
          Button {
            model.selectWorkspace(path: workspace.path)
            model.openProjectSettings(.files)
          } label: {
            Label(model.L("项目设置…", "Project Settings…"), systemImage: "gearshape")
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
      .sheet(isPresented: $showAppearanceSheet) {
        WorkspaceAppearanceSheet(model: model, workspace: workspace)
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

  private struct WorkspaceIconBadge: View {
    let icon: String?
    let colorToken: String?
    var size: CGFloat = 34

    private static let colorMap: [String: Color] = [
      "blue": .blue,
      "indigo": .indigo,
      "purple": .purple,
      "pink": .pink,
      "red": .red,
      "orange": .orange,
      "yellow": .yellow,
      "green": .green,
      "teal": .teal,
    ]

    private var tintColor: Color? {
      guard let token = colorToken, !token.isEmpty, token != "gray" else { return nil }
      return Self.colorMap[token]
    }

    private var trimmedIcon: String {
      icon?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    private var isEmojiIcon: Bool {
      guard !trimmedIcon.isEmpty else { return false }
      return trimmedIcon.unicodeScalars.contains { scalar in
        scalar.properties.isEmojiPresentation || scalar.value > 0x2300
      }
    }

    var body: some View {
      let radius = max(7, size * 0.24)
      RoundedRectangle(cornerRadius: radius, style: .continuous)
        .fill(tintColor.map { $0.opacity(0.14) } ?? Color.secondary.opacity(0.12))
        .frame(width: size, height: size)
        .overlay {
          if isEmojiIcon {
            Text(String(trimmedIcon.prefix(2)))
              .font(.system(size: size * 0.52))
          } else {
            Image(systemName: trimmedIcon.isEmpty ? "folder.fill" : trimmedIcon)
              .font(.system(size: size * 0.44, weight: .medium))
              .foregroundStyle(tintColor ?? .secondary)
          }
        }
    }
  }

  private struct WorkspaceAppearanceSheet: View {
    @Bindable var model: NativeAppModel
    let workspace: WorkspaceSummary
    @Environment(\.dismiss) private var dismiss

    @State private var nameDraft: String
    @State private var selectedIcon: String
    @State private var customEmoji: String
    @State private var selectedColor: String

    private static let presetIcons: [String] = [
      "folder.fill",
      "terminal.fill",
      "chevron.left.forwardslash.chevron.right",
      "iphone",
      "laptopcomputer",
      "globe",
      "cpu",
      "hammer.fill",
      "cube.fill",
      "bolt.fill",
      "sparkles",
      "flame.fill",
      "leaf.fill",
      "shield.fill",
      "server.rack",
      "cloud.fill",
      "book.fill",
      "doc.text.fill",
      "paintbrush.fill",
      "wrench.and.screwdriver.fill",
      "gamecontroller.fill",
      "cart.fill",
      "music.note",
      "antenna.radiowaves.left.and.right",
    ]

    private static let colorOptions: [(id: String, color: Color)] = [
      ("gray", .secondary),
      ("blue", .blue),
      ("indigo", .indigo),
      ("purple", .purple),
      ("pink", .pink),
      ("red", .red),
      ("orange", .orange),
      ("yellow", .yellow),
      ("green", .green),
      ("teal", .teal),
    ]

    init(model: NativeAppModel, workspace: WorkspaceSummary) {
      self.model = model
      self.workspace = workspace
      _nameDraft = State(initialValue: workspace.customName ?? "")
      let rawIcon = workspace.icon?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
      let isEmoji = rawIcon.unicodeScalars.contains { $0.properties.isEmojiPresentation || $0.value > 0x2300 }
      _selectedIcon = State(initialValue: isEmoji ? "" : (rawIcon.isEmpty ? "folder.fill" : rawIcon))
      _customEmoji = State(initialValue: isEmoji ? rawIcon : "")
      _selectedColor = State(initialValue: workspace.iconColor ?? "gray")
    }

    private var defaultFolderName: String {
      URL(fileURLWithPath: workspace.path).lastPathComponent
    }

    private var effectiveIcon: String? {
      let emoji = customEmoji.trimmingCharacters(in: .whitespacesAndNewlines)
      if !emoji.isEmpty { return String(emoji.prefix(2)) }
      if selectedIcon.isEmpty || selectedIcon == "folder.fill" { return nil }
      return selectedIcon
    }

    private var effectiveColor: String? {
      selectedColor == "gray" ? nil : selectedColor
    }

    private var previewName: String {
      let trimmed = nameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
      return trimmed.isEmpty ? defaultFolderName : trimmed
    }

    var body: some View {
      VStack(alignment: .leading, spacing: 16) {
        HStack(spacing: 12) {
          WorkspaceIconBadge(icon: effectiveIcon, colorToken: effectiveColor, size: 44)
          VStack(alignment: .leading, spacing: 2) {
            Text(previewName)
              .font(.headline)
              .lineLimit(1)
            Text(model.shortenPath(workspace.path))
              .font(.caption.monospaced())
              .foregroundStyle(NativePalette.textSecondary)
              .lineLimit(1)
              .truncationMode(.middle)
          }
          Spacer()
        }
        .padding(12)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

        VStack(alignment: .leading, spacing: 6) {
          Text(model.L("显示名称", "Display Name"))
            .font(.caption.weight(.medium))
            .foregroundStyle(NativePalette.textSecondary)
          TextField(defaultFolderName, text: $nameDraft)
            .textFieldStyle(.roundedBorder)
            .onSubmit { saveAndDismiss() }
          Text(model.L("只改这里显示的名字，不会改你电脑里的文件夹。", "Changes the display name here only. Your folder on disk stays untouched."))
            .font(.caption2)
            .foregroundStyle(NativePalette.textTertiary)
        }

        VStack(alignment: .leading, spacing: 8) {
          Text(model.L("图标颜色", "Icon Color"))
            .font(.caption.weight(.medium))
            .foregroundStyle(NativePalette.textSecondary)
          HStack(spacing: 10) {
            ForEach(Self.colorOptions, id: \.id) { opt in
              let isSelected = selectedColor == opt.id
              Button {
                selectedColor = opt.id
              } label: {
                Circle()
                  .fill(opt.color)
                  .frame(width: 20, height: 20)
                  .overlay(
                    Circle()
                      .strokeBorder(Color(nsColor: .windowBackgroundColor), lineWidth: isSelected ? 2 : 0)
                      .padding(2)
                  )
                  .overlay(
                    Circle()
                      .strokeBorder(opt.color, lineWidth: isSelected ? 1.5 : 0)
                      .padding(-2.5)
                  )
              }
              .buttonStyle(.plain)
              .focusEffectDisabled()
            }
          }
        }

        VStack(alignment: .leading, spacing: 8) {
          HStack {
            Text(model.L("选择图标", "Choose Icon"))
              .font(.caption.weight(.medium))
              .foregroundStyle(NativePalette.textSecondary)
            Spacer()
            HStack(spacing: 6) {
              Text(model.L("或 Emoji", "or Emoji"))
                .font(.caption2)
                .foregroundStyle(NativePalette.textTertiary)
              TextField("🚀", text: $customEmoji)
                .textFieldStyle(.roundedBorder)
                .frame(width: 56)
                .multilineTextAlignment(.center)
                .onChange(of: customEmoji) { _, newValue in
                  if !newValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    selectedIcon = ""
                  }
                }
            }
          }

          LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 8), spacing: 8) {
            ForEach(Self.presetIcons, id: \.self) { symbol in
              let isSelected = customEmoji.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && (selectedIcon == symbol || (selectedIcon.isEmpty && symbol == "folder.fill"))
              Button {
                customEmoji = ""
                selectedIcon = symbol
              } label: {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                  .fill(isSelected ? Color.accentColor.opacity(0.14) : Color.secondary.opacity(0.08))
                  .frame(height: 34)
                  .overlay(
                    Image(systemName: symbol)
                      .font(.system(size: 14, weight: .medium))
                      .foregroundStyle(isSelected ? Color.accentColor : NativePalette.textPrimary)
                  )
                  .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                      .strokeBorder(isSelected ? Color.accentColor : Color.clear, lineWidth: 1.5)
                  )
              }
              .buttonStyle(.plain)
              .focusEffectDisabled()
            }
          }
        }

        Divider()

        HStack {
          Button(model.L("恢复默认", "Reset")) {
            nameDraft = ""
            selectedIcon = "folder.fill"
            customEmoji = ""
            selectedColor = "gray"
          }
          .buttonStyle(.plain)
          .foregroundStyle(NativePalette.textSecondary)
          Spacer()
          Button(model.L("取消", "Cancel")) {
            dismiss()
          }
          .keyboardShortcut(.cancelAction)
          Button(model.L("保存", "Save")) {
            saveAndDismiss()
          }
          .buttonStyle(.borderedProminent)
          .keyboardShortcut(.defaultAction)
        }
      }
      .padding(20)
      .frame(width: 420)
    }

    private func saveAndDismiss() {
      model.updateWorkspaceAppearance(
        path: workspace.path,
        displayName: nameDraft,
        icon: effectiveIcon,
        iconColor: effectiveColor
      )
      dismiss()
    }
  }

  private struct WorkspaceParamsDrawer: View {
    @Bindable var model: NativeAppModel
    let workspace: WorkspaceSummary
    @State private var showCustomImageSheet = false
    @State private var customImageDraft = ""

    private static let customImageSentinel = "__custom_image__"

    private struct PresetImage {
      let ref: String
      let zhTitle: String
      let enTitle: String
    }

    private static let recommendedImages: [PresetImage] = [
      PresetImage(
        ref: "ghcr.io/jimmyrogue/agentc-dev:latest",
        zhTitle: "全能开发版 (agentc-dev · 推荐)",
        enTitle: "Full Dev (agentc-dev · Recommended)"
      ),
      PresetImage(
        ref: "ubuntu:24.04",
        zhTitle: "Ubuntu 24.04 LTS (官方标准)",
        enTitle: "Ubuntu 24.04 LTS (Official)"
      ),
      PresetImage(
        ref: "debian:bookworm",
        zhTitle: "Debian 12 Bookworm (官方标准)",
        enTitle: "Debian 12 Bookworm (Official)"
      ),
      PresetImage(
        ref: "node:24-bookworm",
        zhTitle: "Node.js 24 LTS (Debian)",
        enTitle: "Node.js 24 LTS (Debian)"
      ),
      PresetImage(
        ref: "python:3.12-bookworm",
        zhTitle: "Python 3.12 (Debian)",
        enTitle: "Python 3.12 (Debian)"
      ),
      PresetImage(
        ref: "golang:1.24-bookworm",
        zhTitle: "Go 1.24 (Debian)",
        enTitle: "Go 1.24 (Debian)"
      ),
      PresetImage(
        ref: "rust:1-bookworm",
        zhTitle: "Rust Stable (Debian)",
        enTitle: "Rust Stable (Debian)"
      ),
    ]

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
            Text(model.L("系统镜像", "Image"))
              .font(.caption.weight(.medium))
              .foregroundStyle(NativePalette.textSecondary)
              .frame(width: 72, alignment: .leading)
            NativeDropdown(
              selection: imageBinding,
              options: imageDropdownOptions
            )
            .frame(maxWidth: 360, alignment: .leading)
          }

          GridRow {
            Text(model.L("电脑配置", "Resources"))
              .font(.caption.weight(.medium))
              .foregroundStyle(NativePalette.textSecondary)
            HStack(spacing: 8) {
              NativeDropdown(
                selection: cpuBinding,
                options: cpuDropdownOptions
              )
              .frame(width: 100)

              NativeDropdown(
                selection: memBinding,
                options: memDropdownOptions
              )
              .frame(width: 100)
            }
          }

          GridRow {
            Text(model.L("终端和账号", "Terminal & Profile"))
              .font(.caption.weight(.medium))
              .foregroundStyle(NativePalette.textSecondary)
            HStack(spacing: 8) {
              NativeDropdown(
                selection: terminalBinding,
                options: terminalDropdownOptions,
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
        }

        HStack {
          Spacer()
          Button {
            model.selectWorkspace(path: workspace.path)
            model.openProjectSettings(.files)
          } label: {
            Label(model.L("更多设置…", "More Settings…"), systemImage: "gearshape")
              .font(.caption)
          }
          .buttonStyle(.link)
        }
      }
      .padding(.horizontal, NativeMetrics.rowPadH)
      .padding(.bottom, 12)
      .background(.quaternary.opacity(0.25))
      .sheet(isPresented: $showCustomImageSheet) {
        VStack(alignment: .leading, spacing: 14) {
          Text(model.L("自定义容器镜像", "Custom Container Image"))
            .font(.headline)
          Text(
            model.L(
              "输入任意镜像地址（支持 arm64 Linux），启动时自动下载。",
              "Enter any arm64 Linux image reference. Pulled automatically on launch."
            )
          )
          .font(.caption)
          .foregroundStyle(NativePalette.textSecondary)
          .fixedSize(horizontal: false, vertical: true)

          TextField(
            model.L("例如 ghcr.io/your-org/dev:latest 或 ubuntu:24.04", "e.g. ghcr.io/your-org/dev:latest or ubuntu:24.04"),
            text: $customImageDraft
          )
          .textFieldStyle(.roundedBorder)
          .font(.system(.body, design: .monospaced))
          .onSubmit {
            commitCustomImage()
          }

          HStack {
            Spacer()
            Button(model.L("取消", "Cancel")) {
              showCustomImageSheet = false
            }
            .keyboardShortcut(.cancelAction)
            Button(model.L("保存镜像", "Save Image")) {
              commitCustomImage()
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(.defaultAction)
            .disabled(customImageDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
          }
        }
        .padding(20)
        .frame(width: 440)
      }
    }

    private func commitCustomImage() {
      let trimmed = customImageDraft.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !trimmed.isEmpty else { return }
      var s = currentSettings
      var a = s.agent ?? ProjectSettings.AgentSettings()
      a.image = trimmed == SharedOptions.defaultImage ? nil : trimmed
      s.agent = a
      model.saveProjectSettings(s, workspacePath: workspace.path, toastMessage: model.L("镜像已更新", "Image updated"))
      showCustomImageSheet = false
    }

    private var imageDropdownOptions: [NativeDropdown<String>.Option] {
      let localRefs = Set(
        (model.images?.images ?? [])
          .filter { !$0.isSystemImage }
          .map(\.reference)
      )
      let downloadedSuffix = model.L(" · 已下载", " · Local")
      var options: [NativeDropdown<String>.Option] = []
      var seen: Set<String> = ["", SharedOptions.defaultImage]

      let defaultHasLocal = localRefs.contains(SharedOptions.defaultImage)
      options.append(
        .init(
          value: "",
          title: model.L("精简默认版 (agentc)", "Minimal Default (agentc)")
            + (defaultHasLocal ? downloadedSuffix : "")
        )
      )

      for preset in Self.recommendedImages {
        seen.insert(preset.ref)
        let label = model.L(preset.zhTitle, preset.enTitle)
        let suffix = localRefs.contains(preset.ref) ? downloadedSuffix : ""
        options.append(.init(value: preset.ref, title: label + suffix))
      }

      // Include any other user-downloaded non-system images not in presets.
      for ref in localRefs.sorted() where !seen.contains(ref) {
        seen.insert(ref)
        options.append(.init(value: ref, title: ref + downloadedSuffix))
      }

      // Preserve current custom image if not yet downloaded or in presets.
      if let cur = currentAgent.image, !cur.isEmpty, !seen.contains(cur) {
        seen.insert(cur)
        options.append(.init(value: cur, title: cur + model.L(" (自定义)", " (Custom)")))
      }

      options.append(
        .init(
          value: Self.customImageSentinel,
          title: model.L("自定义镜像…", "Custom Image…")
        )
      )
      return options
    }

    private var imageBinding: Binding<String> {
      Binding(
        get: {
          let raw = currentAgent.image ?? ""
          return raw == SharedOptions.defaultImage ? "" : raw
        },
        set: { newValue in
          if newValue == Self.customImageSentinel {
            customImageDraft = currentAgent.image ?? ""
            showCustomImageSheet = true
            return
          }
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

    private var cpuDropdownOptions: [NativeDropdown<Int>.Option] {
      let cur = cpuBinding.wrappedValue
      var vals = [2, 4, 6, 8]
      if !vals.contains(cur) { vals.append(cur); vals.sort() }
      return vals.map { .init(value: $0, title: "\($0) CPU") }
    }

    private var memDropdownOptions: [NativeDropdown<Int>.Option] {
      let cur = memBinding.wrappedValue
      var vals = [2048, 4096, 8192, 16384]
      if !vals.contains(cur) { vals.append(cur); vals.sort() }
      return vals.map { mib in
        let title = mib % 1024 == 0 ? "\(mib / 1024) GB" : "\(mib) MB"
        return .init(value: mib, title: title)
      }
    }

    private var terminalDropdownOptions: [NativeDropdown<String>.Option] {
      var opts: [NativeDropdown<String>.Option] = []
      var hasCopy = false
      for t in model.terminals?.terminals ?? [] where t.installed {
        if t.id == "copy" {
          hasCopy = true
          opts.append(.init(value: "copy", title: model.L("仅复制命令", "Copy Command")))
        } else {
          opts.append(.init(value: t.id, title: t.name))
        }
      }
      if !hasCopy {
        opts.append(.init(value: "copy", title: model.L("仅复制命令", "Copy Command")))
      }
      return opts
    }

    private var isolatedProfileSlug: String {
      let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
      let cleaned = workspace.name.unicodeScalars.map { allowed.contains($0) ? Character($0) : "-" }
      let slug = String(cleaned).trimmingCharacters(in: CharacterSet(charactersIn: "-")).lowercased()
      return slug.isEmpty ? "workspace" : String(slug.prefix(32))
    }

    private var profileDropdownOptions: [NativeDropdown<String>.Option] {
      var existing = (model.profiles?.profiles.map(\.name) ?? []).filter { $0 != "default" }
      if let cur = currentAgent.profile, !cur.isEmpty, cur != "default", !existing.contains(cur) {
        existing.append(cur)
      }
      var opts: [NativeDropdown<String>.Option] = [.init(value: "", title: "default")]
      opts += existing.map { .init(value: $0, title: $0) }
      let slug = isolatedProfileSlug
      if !existing.contains(slug) {
        opts.append(
          .init(
            value: "__create_isolated__",
            title: model.L("＋ 新建独立账号 (\(slug))", "+ New Profile (\(slug))")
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
            let slug = isolatedProfileSlug
            model.createProfile(name: slug)
            a.profile = slug
          } else {
            a.profile = newValue.isEmpty ? nil : newValue
          }
          s.agent = a
          model.saveProjectSettings(
            s,
            workspacePath: workspace.path,
            toastMessage: newValue == "__create_isolated__"
              ? model.L("已创建并绑定独立账号 \(isolatedProfileSlug)", "Created and bound profile \(isolatedProfileSlug)")
              : nil
          )
        }
      )
    }
  }
#endif
