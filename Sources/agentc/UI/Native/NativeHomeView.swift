#if os(macOS) && canImport(SwiftUI) && canImport(AppKit)
  import AgentIsolation
  import SwiftUI

  struct NativeHomeView: View {
    @Bindable var model: NativeAppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var allWorkspaces: [WorkspaceSummary] {
      model.workspaces?.workspaces ?? []
    }

    private var filteredWorkspaces: [WorkspaceSummary] {
      let query = model.workspaceSearchQuery
        .trimmingCharacters(in: .whitespacesAndNewlines)
        .lowercased()
      guard !query.isEmpty else { return allWorkspaces }
      return allWorkspaces.filter { ws in
        let display = (ws.customName?.isEmpty == false ? ws.customName! : ws.name).lowercased()
        return display.contains(query)
          || ws.path.lowercased().contains(query)
          || ws.profile.lowercased().contains(query)
          || ws.defaultAgent.lowercased().contains(query)
      }
    }

    var body: some View {
      NativePageScaffold(title: model.L("工作区", "Workspaces")) {
        HStack(spacing: 8) {
          if allWorkspaces.count >= 4 {
            NativeSearchField(
              placeholder: model.L("搜索项目…", "Search…"),
              text: $model.workspaceSearchQuery
            )
            .frame(width: 190)
          }

          if let proxy = model.proxyStatus, proxy.enabled {
            Button {
              model.openProxy()
            } label: {
              HStack(spacing: 6) {
                NativeStatusDot(color: NativePalette.success, size: 6)
                Text(proxyBadgeTitle(proxy))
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
          .buttonStyle(
            allWorkspaces.isEmpty
              ? AnyButtonStyle(NativePrimaryButtonStyle())
              : AnyButtonStyle(NativeSecondaryButtonStyle())
          )
        }
      } content: {
        if model.shouldDisplayReadinessCard {
          NativeReadinessCard(model: model)
            .transition(NativeMotion.popTransition(reduceMotion: reduceMotion, scale: 0.98))
        }

        if let firstWarning = model.cachedPreflightWarnings.first {
          NativeCalloutBanner(
            icon: "exclamationmark.triangle.fill",
            tone: NativePalette.warning,
            message: firstWarning,
            actionTitle: model.L("查看", "Review")
          ) {
            model.openProjectSettings(.identity)
          }
          .transition(NativeMotion.popTransition(reduceMotion: reduceMotion, scale: 0.98))
        }

        NativeSection {
          if allWorkspaces.isEmpty {
            NativeEmptyState(
              icon: "folder.badge.plus",
              title: model.L("暂无项目", "No Projects"),
              subtitle: model.L(
                "添加本地项目目录或创建体验沙箱即可启动隔离环境。",
                "Add a folder or create a playground to start an isolated sandbox."
              ),
              primaryTitle: model.L("添加项目…", "Add Project…"),
              primaryAction: { Task { await model.pickAndAddWorkspace() } },
              secondaryTitle: model.L("创建体验沙箱", "Create Playground"),
              secondaryIcon: "sparkles",
              secondaryAction: { Task { await model.createPlaygroundWorkspace() } }
            )
          } else if filteredWorkspaces.isEmpty {
            NativeEmptyCardRow(
              text: model.L("无匹配项目", "No matching workspaces")
            )
          } else {
            ForEach(Array(filteredWorkspaces.enumerated()), id: \.element.path) { index, ws in
              if index > 0 {
                Divider().padding(.leading, 58)
              }
              WorkspaceRowView(
                model: model,
                workspace: ws,
                isRunning: model.runningWorkspaceSet.contains(ws.path)
              )
            }
          }
        }
      }
    }

    private func proxyBadgeTitle(_ proxy: VMProxyStatusResponse) -> String {
      if let cc = proxy.cachedRouteCountryCode, !cc.isEmpty {
        return "\(cc.uppercased()) · \(proxy.selectedNode ?? "Proxy")"
      }
      return proxy.selectedNode ?? model.L("代理已开", "Proxy On")
    }
  }

  private struct WorkspaceRowView: View {
    @Bindable var model: NativeAppModel
    let workspace: WorkspaceSummary
    let isRunning: Bool

    @State private var selectedAgentId: String = "claude"
    @State private var showAppearanceSheet = false
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var effectiveAgent: KnownAgentDescriptor {
      KnownAgentDescriptor.descriptor(for: selectedAgentId)
    }

    private var effectiveProfileName: String {
      let cached = model.projectCache[workspace.path]?.settings.agent?.profile?
        .trimmingCharacters(in: .whitespacesAndNewlines)
      if let cached, !cached.isEmpty { return cached }
      let summaryProfile = workspace.profile.trimmingCharacters(in: .whitespacesAndNewlines)
      if !summaryProfile.isEmpty {
        return summaryProfile
      }
      return "default"
    }

    private var shortAgentLabel: String {
      switch effectiveAgent.id {
      case "claude": return "Claude"
      case "codex": return "Codex"
      case "copilot": return "Copilot"
      case "agy": return "AGY"
      default: return effectiveAgent.name
      }
    }

    var body: some View {
      HStack(spacing: 12) {
        Button {
          showAppearanceSheet = true
        } label: {
          ZStack(alignment: .bottomTrailing) {
            WorkspaceIconBadge(icon: workspace.icon, colorToken: workspace.iconColor, size: 34)
            if isRunning {
              Circle()
                .fill(NativePalette.success)
                .frame(width: 9, height: 9)
                .overlay(Circle().stroke(NativePalette.surface, lineWidth: 1.5))
                .offset(x: 2, y: 2)
                .transition(NativeMotion.popTransition(reduceMotion: reduceMotion, scale: 0.9))
            }
          }
        }
        .buttonStyle(NativeScalePressButtonStyle(scale: 0.94))
        .focusEffectDisabled()
        .help(model.L("修改名称与图标", "Edit name & icon"))

        VStack(alignment: .leading, spacing: 2) {
          HStack(spacing: 6) {
            Text(workspace.name)
              .font(.system(size: 13.5, weight: .medium))
              .foregroundStyle(NativePalette.textPrimary)
              .lineLimit(1)

            if isRunning {
              NativeBadge(text: model.L("运行中", "Running"), color: NativePalette.success)
                .transition(NativeMotion.popTransition(reduceMotion: reduceMotion, scale: 0.95))
            }

            if effectiveProfileName != "default" {
              NativeBadge(text: effectiveProfileName, color: NativePalette.accent)
            }

            if workspace.issueCount > 0 {
              NativeBadge(
                text: model.L("\(workspace.issueCount) 提醒", "\(workspace.issueCount) notice"),
                color: NativePalette.warning
              )
            }
          }

          Text(model.shortenPath(workspace.path))
            .font(.system(size: 11.5, design: .monospaced))
            .foregroundStyle(NativePalette.textSecondary)
            .lineLimit(1)
            .truncationMode(.middle)
        }

        Spacer(minLength: 8)

        HStack(spacing: 6) {
          if isRunning {
            Button("Shell") {
              Task { await model.launch(workspacePath: workspace.path, mode: "sh") }
            }
            .buttonStyle(NativeSecondaryButtonStyle())
            .focusEffectDisabled()
            .transition(NativeMotion.popTransition(reduceMotion: reduceMotion, scale: 0.95))

            Button(model.L("停止", "Stop")) {
              model.stopWorkspaceSessions(workspacePath: workspace.path)
            }
            .buttonStyle(NativeDestructiveButtonStyle())
            .focusEffectDisabled()
            .transition(NativeMotion.popTransition(reduceMotion: reduceMotion, scale: 0.95))
          }

          NativeMenuButton(entries: buildAgentMenuEntries) {
            HStack(spacing: 5) {
              AgentBrandBadge(agentId: effectiveAgent.id, size: 16)
              Text(shortAgentLabel)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(NativePalette.textPrimary)
              Image(systemName: "chevron.up.chevron.down")
                .font(.system(size: 9, weight: .medium))
                .foregroundStyle(NativePalette.textSecondary)
            }
          }

          Button(model.L("启动", "Launch")) {
            Task {
              await model.launch(
                workspacePath: workspace.path,
                mode: "run",
                agentId: effectiveAgent.id
              )
            }
          }
          .buttonStyle(NativePrimaryButtonStyle())
          .focusEffectDisabled()

          Button {
            model.openProjectSettings(.runtime, workspacePath: workspace.path)
          } label: {
            Image(systemName: "slider.horizontal.3")
          }
          .buttonStyle(NativeIconButtonStyle(bordered: true))
          .focusEffectDisabled()
          .help(model.L("项目配置", "Configure"))
        }
      }
      .padding(.horizontal, NativeMetrics.rowPadH)
      .padding(.vertical, 10)
      .background(hovered ? NativePalette.surfaceSubtle.opacity(0.35) : Color.clear)
      .contentShape(Rectangle())
      .animation(NativeMotion.hover, value: hovered)
      .animation(reduceMotion ? NativeMotion.reducedFade : NativeMotion.selection, value: isRunning)
      .onHover { hovered = $0 }
      .contextMenu {
        Button {
          Task { await model.launch(workspacePath: workspace.path, mode: "run", agentId: effectiveAgent.id) }
        } label: {
          Label(model.L("启动 \(effectiveAgent.name)", "Launch \(effectiveAgent.name)"), systemImage: "play.fill")
        }

        Button {
          Task { await model.launch(workspacePath: workspace.path, mode: "sh") }
        } label: {
          Label(model.L("打开容器 Shell", "Open Shell"), systemImage: "apple.terminal")
        }

        Divider()

        Button {
          model.openProjectSettings(.runtime, workspacePath: workspace.path)
        } label: {
          Label(model.L("项目配置…", "Configure…"), systemImage: "slider.horizontal.3")
        }

        Button {
          showAppearanceSheet = true
        } label: {
          Label(model.L("修改名称与图标…", "Rename & Icon…"), systemImage: "pencil")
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
          Label(model.L("移除", "Remove"), systemImage: "trash")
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

    @MainActor
    private func buildAgentMenuEntries() -> [NativeMenuEntry] {
      var list: [NativeMenuEntry] = [
        .header(model.L("默认助手", "Default Agent"))
      ]
      for agent in model.orderedAgents {
        let icon = AgentBrandIcon.nsImage(for: agent.id, size: 14)
        list.append(
          .item(
            agent.name,
            checked: agent.id == selectedAgentId,
            image: icon
          ) {
            selectedAgentId = agent.id
            saveDefaultAgent(agent.id)
          }
        )
      }
      list.append(.divider)
      list.append(
        .item(
          model.L("打开容器 Shell", "Open Container Shell"),
          systemImage: "terminal"
        ) {
          Task { await model.launch(workspacePath: workspace.path, mode: "sh") }
        }
      )
      return list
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

  struct WorkspaceIconBadge: View {
    let icon: String?
    let colorToken: String?
    var size: CGFloat = 34
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var tintColor: Color? {
      NativePalette.workspaceTint(for: colorToken)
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
      let radius = max(5, size * 0.20)
      RoundedRectangle(cornerRadius: radius)
        .fill(tintColor.map { $0.opacity(0.13) } ?? NativePalette.surfaceSubtle)
        .frame(width: size, height: size)
        .overlay {
          if isEmojiIcon {
            Text(String(trimmedIcon.prefix(2)))
              .font(.system(size: size * 0.50))
          } else {
            Image(systemName: trimmedIcon.isEmpty ? "folder.fill" : trimmedIcon)
              .font(.system(size: size * 0.42, weight: .medium))
              .foregroundStyle(tintColor ?? NativePalette.textSecondary)
              .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
          }
        }
        .animation(reduceMotion ? NativeMotion.reducedFade : NativeMotion.selection, value: trimmedIcon)
        .animation(reduceMotion ? NativeMotion.reducedFade : NativeMotion.selection, value: colorToken)
    }
  }

  private struct WorkspaceAppearanceSheet: View {
    @Bindable var model: NativeAppModel
    let workspace: WorkspaceSummary
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var nameDraft: String
    @State private var selectedIcon: String
    @State private var customEmoji: String
    @State private var selectedColor: String
    @State private var hoveredColor: String?
    @State private var hoveredIcon: String?
    @Namespace private var iconGridNamespace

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
      VStack(alignment: .leading, spacing: 14) {
        HStack(spacing: 12) {
          WorkspaceIconBadge(icon: effectiveIcon, colorToken: effectiveColor, size: 40)
          VStack(alignment: .leading, spacing: 2) {
            Text(previewName)
              .font(.headline)
              .foregroundStyle(NativePalette.textPrimary)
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
        .background(
          NativePalette.surface,
          in: RoundedRectangle(cornerRadius: NativeMetrics.cardRadius)
        )
        .overlay(
          RoundedRectangle(cornerRadius: NativeMetrics.cardRadius)
            .strokeBorder(NativePalette.border, lineWidth: 1)
        )

        VStack(alignment: .leading, spacing: 6) {
          Text(model.L("显示名称", "Display Name"))
            .font(.caption.weight(.medium))
            .foregroundStyle(NativePalette.textSecondary)
          NativeTextField(defaultFolderName, text: $nameDraft) {
            saveAndDismiss()
          }
        }

        VStack(alignment: .leading, spacing: 8) {
          Text(model.L("颜色", "Color"))
            .font(.caption.weight(.medium))
            .foregroundStyle(NativePalette.textSecondary)
          HStack(spacing: 10) {
            ForEach(NativePalette.workspaceColorTokens, id: \.id) { opt in
              let isSelected = selectedColor == opt.id
              let isHovered = hoveredColor == opt.id
              Button {
                guard selectedColor != opt.id else { return }
                NativeMotion.run(NativeMotion.selection, reduceMotion: reduceMotion) {
                  selectedColor = opt.id
                }
              } label: {
                Circle()
                  .fill(opt.color)
                  .frame(width: 18, height: 18)
                  .scaleEffect(
                    reduceMotion
                      ? 1.0
                      : (isSelected ? 1.08 : (isHovered ? 1.04 : 1.0))
                  )
                  .overlay(
                    Circle()
                      .strokeBorder(NativePalette.canvas, lineWidth: isSelected ? 2 : 0)
                      .padding(2)
                  )
                  .overlay(
                    Circle()
                      .strokeBorder(
                        opt.color.opacity(isSelected ? 1.0 : (isHovered ? 0.45 : 0.0)),
                        lineWidth: isSelected ? 1.5 : (isHovered ? 1.0 : 0)
                      )
                      .padding(-2.5)
                  )
              }
              .buttonStyle(NativeScalePressButtonStyle(scale: 0.92))
              .focusEffectDisabled()
              .onHover { isHovering in
                hoveredColor = isHovering ? opt.id : (hoveredColor == opt.id ? nil : hoveredColor)
              }
            }
          }
          .animation(NativeMotion.hover, value: hoveredColor)
          .animation(reduceMotion ? NativeMotion.reducedFade : NativeMotion.selection, value: selectedColor)
        }

        VStack(alignment: .leading, spacing: 8) {
          HStack {
            Text(model.L("图标", "Icon"))
              .font(.caption.weight(.medium))
              .foregroundStyle(NativePalette.textSecondary)
            Spacer()
            HStack(spacing: 6) {
              Text("Emoji")
                .font(.caption2)
                .foregroundStyle(NativePalette.textTertiary)
              NativeTextField("🚀", text: $customEmoji, alignment: .center)
                .frame(width: 54)
                .onChange(of: customEmoji) { _, newValue in
                  if !newValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    NativeMotion.run(NativeMotion.selection, reduceMotion: reduceMotion) {
                      selectedIcon = ""
                    }
                  }
                }
            }
          }

          LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 8), spacing: 6) {
            ForEach(Self.presetIcons, id: \.self) { symbol in
              let isSelected = customEmoji.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && (selectedIcon == symbol || (selectedIcon.isEmpty && symbol == "folder.fill"))
              let isHovered = hoveredIcon == symbol
              Button {
                NativeMotion.run(NativeMotion.selection, reduceMotion: reduceMotion) {
                  customEmoji = ""
                  selectedIcon = symbol
                }
              } label: {
                ZStack {
                  RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
                    .fill(isHovered && !isSelected ? NativePalette.surfaceSubtle : NativePalette.surface)
                    .overlay(
                      RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
                        .strokeBorder(
                          isHovered && !isSelected ? NativePalette.borderStrong : NativePalette.border,
                          lineWidth: 1
                        )
                    )

                  if isSelected {
                    if reduceMotion {
                      RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
                        .fill(NativePalette.accentSubtle)
                        .overlay(
                          RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
                            .strokeBorder(NativePalette.accent.opacity(0.65), lineWidth: 1.25)
                        )
                    } else {
                      RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
                        .fill(NativePalette.accentSubtle)
                        .overlay(
                          RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
                            .strokeBorder(NativePalette.accent.opacity(0.65), lineWidth: 1.25)
                        )
                        .matchedGeometryEffect(id: "activePresetIconCell", in: iconGridNamespace)
                    }
                  }

                  Image(systemName: symbol)
                    .font(.system(size: 13.5, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? NativePalette.accent : NativePalette.textPrimary)
                    .scaleEffect((isSelected && !reduceMotion) ? 1.08 : 1.0)
                }
                .frame(height: 32)
              }
              .buttonStyle(NativeScalePressButtonStyle(scale: 0.93))
              .focusEffectDisabled()
              .onHover { isHovering in
                hoveredIcon = isHovering ? symbol : (hoveredIcon == symbol ? nil : hoveredIcon)
              }
            }
          }
          .animation(NativeMotion.hover, value: hoveredIcon)
          .animation(reduceMotion ? NativeMotion.reducedFade : NativeMotion.selection, value: selectedIcon)
        }

        Divider()

        HStack {
          Button(model.L("重置", "Reset")) {
            NativeMotion.run(NativeMotion.selection, reduceMotion: reduceMotion) {
              nameDraft = ""
              selectedIcon = "folder.fill"
              customEmoji = ""
              selectedColor = "gray"
            }
          }
          .buttonStyle(NativeSecondaryButtonStyle())

          Spacer()

          Button(model.L("取消", "Cancel")) {
            dismiss()
          }
          .buttonStyle(NativeSecondaryButtonStyle())
          .keyboardShortcut(.cancelAction)

          Button(model.L("保存", "Save")) {
            saveAndDismiss()
          }
          .buttonStyle(NativePrimaryButtonStyle())
          .keyboardShortcut(.defaultAction)
        }
      }
      .padding(20)
      .frame(width: 416)
      .background(NativePalette.canvas)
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
#endif
