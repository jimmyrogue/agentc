#if os(macOS) && canImport(SwiftUI) && canImport(AppKit)
  import AgentIsolation
  import AppKit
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

    private var isNetworkProtected: Bool {
      guard let proxy = model.proxyStatus else { return false }
      return proxy.enabled && !proxy.nodes.isEmpty
    }

    private var inferredGlobalProxyCountryCode: String? {
      guard let proxy = model.proxyStatus else { return nil }
      return CountryFlagHelper.inferCountryCode(from: proxy.cachedRouteCountryCode)
        ?? CountryFlagHelper.inferCountryCode(from: proxy.landingProxy)
        ?? CountryFlagHelper.inferCountryCode(from: proxy.selectedNode)
        ?? CountryFlagHelper.inferCountryCode(from: proxy.cachedRouteLocation)
    }

    var body: some View {
      let runningCount = model.runningVMCount
      let staleCount = model.vmSnapshot?.staleRunningCount ?? 0

      ZStack(alignment: .top) {
        NativePalette.canvas
          .ignoresSafeArea()

        ScrollView(.vertical) {
          VStack(alignment: .leading, spacing: NativeMetrics.sectionSpacing) {
            NativeUnderlineTabBar(
              selection: $model.workspacesTab,
              options: [
                .init(
                  value: .projects,
                  title: allWorkspaces.isEmpty
                    ? model.L("项目列表", "Projects")
                    : model.L("项目列表 \(allWorkspaces.count)", "Projects \(allWorkspaces.count)")
                ),
                .init(
                  value: .sandboxes,
                  title: runningCount > 0
                    ? model.L("运行沙箱 \(runningCount)", "Sandboxes \(runningCount)")
                    : model.L("运行沙箱", "Sandboxes")
                ),
              ],
              horizontalPadding: 0,
              height: 42
            ) {
              if model.workspacesTab == .projects {
                HStack(spacing: 8) {
                  NativeSearchField(
                    placeholder: model.L("搜索项目", "Search projects"),
                    text: $model.workspaceSearchQuery
                  )
                  .frame(width: 190)

                  Button {
                    Task { await model.pickAndAddWorkspace() }
                  } label: {
                    HStack(spacing: 5) {
                      PhosphorIcon(.plus, size: 12)
                      Text(model.L("添加项目", "Add Project"))
                        .lineLimit(1)
                    }
                  }
                  .buttonStyle(NativePrimaryButtonStyle())
                  .fixedSize(horizontal: true, vertical: false)
                  .focusEffectDisabled()
                }
              } else {
                HStack(spacing: 8) {
                  Button {
                    model.refreshVMs()
                  } label: {
                    PhosphorIcon(.arrowsClockwise, size: 14)
                  }
                  .buttonStyle(NativeIconButtonStyle(bordered: true))
                  .help(model.L("刷新", "Refresh"))

                  if runningCount > 0 {
                    Button(model.L("全部停止", "Stop All")) {
                      model.confirmStopAllSandboxes = true
                    }
                    .buttonStyle(NativeSecondaryButtonStyle())
                  }
                }
              }
            }
            .padding(.top, 6)

            Group {
              switch model.workspacesTab {
              case .projects:
                VStack(alignment: .leading, spacing: NativeMetrics.sectionSpacing) {
                  if model.shouldDisplayReadinessCard {
                    NativeReadinessCard(model: model)
                      .transition(NativeMotion.popTransition(reduceMotion: reduceMotion, scale: 0.98))
                  }

                  if staleCount > 0 {
                    NativeCalloutBanner(
                      icon: "arrow.triangle.2.circlepath",
                      tone: NativePalette.warning,
                      message: model.L(
                        "\(staleCount) 台运行中的沙箱配置已更新，需要重启生效。",
                        "\(staleCount) running sandbox(es) need a restart to apply changes."
                      ),
                      actionTitle: model.L("查看沙箱", "View Sandboxes")
                    ) {
                      NativeMotion.run(NativeMotion.tabIndicator, reduceMotion: reduceMotion) {
                        model.workspacesTab = .sandboxes
                      }
                    }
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

                  workspacesSheet
                }

              case .sandboxes:
                NativeVMsView(model: model, embeddedInWorkspaces: true)
              }
            }
            .id(model.workspacesTab)
            .transition(.opacity)
          }
          .padding(.horizontal, NativeMetrics.pagePadding)
          .padding(.bottom, NativeMetrics.pagePadding)
          .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        }
        .scrollContentBackground(.hidden)
        .clipped()
        .animation(
          reduceMotion ? NativeMotion.reducedFade : NativeMotion.contentSwap,
          value: model.workspacesTab
        )
      }
      .onAppear {
        warmWorkspaceProjectCache()
        model.ensureDefaultInspectedWorkspace()
        model.refreshVMs()
      }
      .onChange(of: allWorkspaces.map(\.path)) { _, _ in
        warmWorkspaceProjectCache()
        model.ensureDefaultInspectedWorkspace()
      }
      .task {
        if model.profiles == nil {
          await model.refreshProfilesSnapshotSilently()
        }
        await model.refreshBoundProfileQuotas(force: false)
      }
    }

    @ViewBuilder
    private var workspacesSheet: some View {
      if allWorkspaces.isEmpty {
        NativeEmptyState(
          icon: "folder.badge.plus",
          title: model.L("添加第一个项目文件夹", "Add Your First Project Folder"),
          subtitle: model.L(
            "选择本地代码目录，在独立隔离沙箱与固定防封线路中启动 AI。",
            "Choose a local folder to run AI inside an isolated sandbox with a dedicated network exit."
          ),
          primaryTitle: model.L("选择已有代码文件夹…", "Choose Project Folder…"),
          primaryAction: { Task { await model.pickAndAddWorkspace() } },
          secondaryTitle: model.L("创建体验文件夹", "Create Playground Folder"),
          secondaryIcon: "sparkles",
          secondaryAction: { Task { await model.createPlaygroundWorkspace() } }
        )
        .padding(.vertical, 14)
        .background(NativePalette.surface)
        .clipShape(RoundedRectangle(cornerRadius: NativeMetrics.cardRadius))
        .overlay(
          RoundedRectangle(cornerRadius: NativeMetrics.cardRadius)
            .strokeBorder(NativePalette.border, lineWidth: 1)
        )
      } else if filteredWorkspaces.isEmpty {
        VStack(spacing: 10) {
          NativeEmptyCardRow(text: model.L("无匹配项目", "No matching projects"))
          if !model.workspaceSearchQuery.isEmpty {
            Button(model.L("清空搜索", "Clear Search")) {
              NativeMotion.run(NativeMotion.selection, reduceMotion: reduceMotion) {
                model.workspaceSearchQuery = ""
              }
            }
            .buttonStyle(NativeSecondaryButtonStyle(compact: true))
            .padding(.bottom, 16)
          }
        }
        .frame(maxWidth: .infinity)
        .background(NativePalette.surface)
        .clipShape(RoundedRectangle(cornerRadius: NativeMetrics.cardRadius))
        .overlay(
          RoundedRectangle(cornerRadius: NativeMetrics.cardRadius)
            .strokeBorder(NativePalette.border, lineWidth: 1)
        )
      } else {
        VStack(spacing: 0) {
          tableHeaderRow
          Divider()

          ForEach(filteredWorkspaces, id: \.path) { ws in
            if ws.path != filteredWorkspaces.first?.path {
              Divider()
            }
            WorkspaceTableRow(
              model: model,
              workspace: ws,
              globalProxyCountryCode: isNetworkProtected ? inferredGlobalProxyCountryCode : nil
            )
          }
        }
        .background(NativePalette.surface)
        .clipShape(RoundedRectangle(cornerRadius: NativeMetrics.cardRadius))
        .overlay(
          RoundedRectangle(cornerRadius: NativeMetrics.cardRadius)
            .strokeBorder(NativePalette.border, lineWidth: 1)
        )
      }
    }

    private var tableHeaderRow: some View {
      HStack(spacing: 8) {
        Text(model.L("项目", "Project"))
          .frame(minWidth: 180, maxWidth: .infinity, alignment: .leading)
        Text(model.L("默认 AI", "Default AI"))
          .frame(width: 104, alignment: .leading)
        Text(model.L("独立账号与余量", "Account & Quota"))
          .frame(width: 156, alignment: .leading)
        Text(model.L("额外目录", "Mounts"))
          .frame(width: 72, alignment: .leading)
        Text(model.L("操作", "Actions"))
          .frame(width: 210, alignment: .trailing)
      }
      .font(.system(size: 11, weight: .medium))
      .foregroundStyle(NativePalette.textTertiary)
      .padding(.horizontal, 14)
      .frame(height: 32)
      .background(NativePalette.canvas)
    }

    private func warmWorkspaceProjectCache() {
      for ws in allWorkspaces where model.projectCache[ws.path] == nil {
        _ = model.loadProject(for: ws.path)
      }
    }
  }

  private struct WorkspaceTableRow: View {
    @Bindable var model: NativeAppModel
    let workspace: WorkspaceSummary
    let globalProxyCountryCode: String?

    @State private var selectedAgentId: String = "claude"
    @State private var showAppearanceSheet = false
    @State private var hovered = false
    @State private var mountsHovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isSelected: Bool {
      model.inspectedWorkspacePath == workspace.path
    }

    private var displayName: String {
      if let custom = workspace.customName?.trimmingCharacters(in: .whitespacesAndNewlines),
        !custom.isEmpty
      {
        return custom
      }
      return workspace.name
    }

    private var effectiveAgent: KnownAgentDescriptor {
      KnownAgentDescriptor.descriptor(for: selectedAgentId)
    }

    private var shortAgentLabel: String {
      Self.shortLabel(for: effectiveAgent.id)
    }

    private var runningVMs: [VMInstanceSnapshot] {
      model.runningVMs(forWorkspacePath: workspace.path)
    }

    private var staleVM: VMInstanceSnapshot? {
      model.staleProfileChangedVM(forWorkspacePath: workspace.path)
    }

    private var isRunning: Bool {
      !runningVMs.isEmpty || model.runningWorkspaceSet.contains(workspace.path)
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

    private var extraMountCount: Int {
      let rawMounts = model.projectCache[workspace.path]?.settings.agent?.additionalMounts ?? []
      return rawMounts.reduce(into: 0) { count, entry in
        if !entry.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
          count += 1
        }
      }
    }

    private var resolvedProfileCountryCode: String? {
      let matched = model.profiles?.profiles.first(where: { $0.name == effectiveProfileName })
      let runningExit = runningVMs.first(where: { $0.profile == effectiveProfileName })?.exitCountryCode
      return Self.resolveCountryCode(
        for: matched,
        liveExitCountryCode: runningExit,
        globalProxyCountryCode: globalProxyCountryCode
      )
    }

    private var currentQuota: (remainingPercent: Int, windowLabel: String, resetsAt: Date?)? {
      model.primaryQuotaSummary(
        forProfile: effectiveProfileName,
        preferredAgentId: effectiveAgent.id
      )
    }

    var body: some View {
      let activeStaleVM = staleVM

      HStack(spacing: 8) {
        projectColumn(staleVM: activeStaleVM)
          .padding(.trailing, 14)
          .frame(minWidth: 180, maxWidth: .infinity, alignment: .leading)

        agentColumn
          .padding(.leading, -7)
          .frame(width: 104, alignment: .leading)

        accountColumn
          .padding(.leading, -7)
          .frame(width: 156, alignment: .leading)

        mountsColumn
          .padding(.leading, -7)
          .frame(width: 72, alignment: .leading)

        actionsColumn(staleVM: activeStaleVM)
          .frame(width: 210, alignment: .trailing)
      }
      .padding(.horizontal, 14)
      .frame(height: 54)
      .background(hovered ? NativePalette.surfaceSubtle.opacity(0.65) : Color.clear)
      .contentShape(Rectangle())
      .animation(NativeMotion.hover, value: hovered)
      .animation(
        reduceMotion ? NativeMotion.reducedFade : NativeMotion.selection,
        value: isSelected
      )
      .onHover { hovered = $0 }
      .onTapGesture {
        model.inspectWorkspace(workspace.path)
      }
      .contextMenu {
        rowContextMenu(staleVM: activeStaleVM)
      }
      .onAppear {
        selectedAgentId = workspace.defaultAgent
        if model.projectCache[workspace.path] == nil {
          _ = model.loadProject(for: workspace.path)
        }
      }
      .onChange(of: workspace.defaultAgent) { _, newValue in
        selectedAgentId = newValue
      }
      .sheet(isPresented: $showAppearanceSheet) {
        WorkspaceAppearanceSheet(model: model, workspace: workspace)
      }
    }

    private func projectColumn(staleVM: VMInstanceSnapshot?) -> some View {
      HStack(spacing: 10) {
        statusDot(staleVM: staleVM)

        VStack(alignment: .leading, spacing: 2) {
          HStack(spacing: 5) {
            Text(displayName)
              .font(.system(size: 13, weight: .semibold))
              .foregroundStyle(NativePalette.textPrimary)
              .lineLimit(1)
              .truncationMode(.tail)

            if workspace.issueCount > 0 {
              NativeStatusDot(color: NativePalette.warning, size: 5)
                .help(
                  model.L(
                    "\(workspace.issueCount) 条配置提醒",
                    "\(workspace.issueCount) notice(s)"
                  )
                )
            }
          }

          Text(model.shortenPath(workspace.path))
            .font(.system(size: 11, design: .monospaced))
            .foregroundStyle(NativePalette.textTertiary)
            .lineLimit(1)
            .truncationMode(.middle)
        }
      }
      .help(model.shortenPath(workspace.path))
    }

    @ViewBuilder
    private func statusDot(staleVM: VMInstanceSnapshot?) -> some View {
      if staleVM != nil {
        Circle()
          .fill(NativePalette.warning)
          .frame(width: 6, height: 6)
          .help(model.L("账号已更换，待重启生效", "Account changed — restart to apply"))
      } else if isRunning {
        Circle()
          .fill(NativePalette.success)
          .frame(width: 6, height: 6)
          .help(model.L("运行中", "Running"))
      } else {
        Circle()
          .strokeBorder(NativePalette.textTertiary, lineWidth: 1.25)
          .frame(width: 6, height: 6)
          .help(model.L("休眠", "Idle"))
      }
    }

    private var agentColumn: some View {
      NativeMenuButton(
        compact: true,
        borderlessAtRest: true,
        dialogTitle: model.L("选择默认 AI", "Select Default AI"),
        entries: buildAgentMenuEntries
      ) {
        HStack(spacing: 5) {
          AgentBrandBadge(agentId: effectiveAgent.id, size: 18)

          Text(shortAgentLabel)
            .font(.system(size: 12.5))
            .foregroundStyle(NativePalette.textPrimary)
            .lineLimit(1)

          PhosphorIcon(.caretDown, size: 10)
            .foregroundStyle(NativePalette.textTertiary)
        }
      }
      .help(model.L("点击切换此项目默认 AI", "Click to switch default AI"))
    }

    private var accountColumn: some View {
      let quota = currentQuota
      return NativeMenuButton(
        compact: true,
        borderlessAtRest: true,
        dialogTitle: model.L("选择绑定账号", "Select Account"),
        entries: buildProfileMenuEntries
      ) {
        HStack(spacing: 4.5) {
          if let code = resolvedProfileCountryCode {
            Text(code)
              .font(.system(size: 10.5, weight: .medium, design: .monospaced))
              .foregroundStyle(NativePalette.textTertiary)
              .layoutPriority(1)
          }

          Text(effectiveProfileName)
            .font(.system(size: 12.5))
            .foregroundStyle(NativePalette.textPrimary)
            .lineLimit(1)
            .truncationMode(.middle)

          if let quota {
            Text("\(quota.remainingPercent)%")
              .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
              .foregroundStyle(
                quota.remainingPercent <= 35 ? NativePalette.warning : NativePalette.success
              )
              .contentTransition(reduceMotion ? .identity : .numericText())
              .lineLimit(1)
              .layoutPriority(1)
          }

          PhosphorIcon(.caretDown, size: 10)
            .foregroundStyle(NativePalette.textTertiary)
            .layoutPriority(1)
        }
      }
      .help(
        quota.map { q in
          model.L(
            "独立账号：\(effectiveProfileName)（\(q.windowLabel) 余 \(q.remainingPercent)%）· 点击切换",
            "Account: \(effectiveProfileName) (\(q.windowLabel) \(q.remainingPercent)% left) · Click to switch"
          )
        }
          ?? model.L(
            "独立账号：\(effectiveProfileName) · 点击切换或新建防封账号",
            "Account: \(effectiveProfileName) · Click to switch or add account"
          )
      )
    }

    private var mountsColumn: some View {
      Button {
        model.inspectWorkspace(workspace.path, tab: .files)
      } label: {
        Text(
          extraMountCount > 0
            ? model.L("已挂 \(extraMountCount)", "\(extraMountCount)")
            : model.L("无", "None")
        )
        .font(.system(size: 12).monospacedDigit())
        .foregroundStyle(
          extraMountCount > 0 ? NativePalette.textSecondary : NativePalette.textTertiary
        )
        .lineLimit(1)
        .padding(.horizontal, 7)
        .frame(height: NativeMetrics.controlHeight)
        .background(
          RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
            .fill(mountsHovered ? NativePalette.surfaceSubtle : Color.clear)
        )
        .overlay(
          RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
            .strokeBorder(mountsHovered ? NativePalette.border : Color.clear, lineWidth: 1)
        )
        .contentShape(RoundedRectangle(cornerRadius: NativeMetrics.controlRadius))
      }
      .buttonStyle(NativeScalePressButtonStyle(scale: 0.97))
      .focusEffectDisabled()
      .animation(NativeMotion.hover, value: mountsHovered)
      .onHover { mountsHovered = $0 }
      .help(model.L("点击在检查器管理额外挂载目录", "Manage extra mounted folders in Inspector"))
    }

    private func actionsColumn(staleVM: VMInstanceSnapshot?) -> some View {
      HStack(spacing: 5) {
        if let staleVM {
          let isSwitching = model.restartingSessionIDs.contains(staleVM.sessionId)
          Button {
            Task { await model.restartVM(staleVM) }
          } label: {
            HStack(spacing: 5) {
              PhosphorIcon(.arrowsClockwise, size: 12)
                .foregroundStyle(NativePalette.warning)
              Text(isSwitching ? model.L("重启中", "Switching") : model.L("重启换号", "Restart"))
                .lineLimit(1)
            }
          }
          .buttonStyle(NativeRowActionButtonStyle(fixedWidth: 86))
          .disabled(isSwitching)
          .focusEffectDisabled()
          .help(model.L("账号已更换，重启沙箱以生效", "Account changed — restart sandbox to apply"))
        } else if isRunning {
          Button {
            Task {
              await model.launch(
                workspacePath: workspace.path,
                mode: "run",
                agentId: effectiveAgent.id
              )
            }
          } label: {
            HStack(spacing: 5) {
              PhosphorIcon(.terminal, size: 12)
                .foregroundStyle(NativePalette.success)
              Text(model.L("打开 AI", "Open AI"))
                .lineLimit(1)
            }
          }
          .buttonStyle(NativeRowActionButtonStyle(fixedWidth: 86))
          .focusEffectDisabled()
          .help(
            model.L(
              "在运行中的沙箱里打开 \(shortAgentLabel)",
              "Open \(shortAgentLabel) in the running sandbox"
            )
          )
        } else {
          Button {
            Task {
              await model.launch(
                workspacePath: workspace.path,
                mode: "run",
                agentId: effectiveAgent.id
              )
            }
          } label: {
            HStack(spacing: 5) {
              PhosphorIcon(.play, size: 11)
                .foregroundStyle(NativePalette.textPrimary)
              Text(model.L("启动 AI", "Start AI"))
                .lineLimit(1)
            }
          }
          .buttonStyle(NativeRowActionButtonStyle(fixedWidth: 86))
          .focusEffectDisabled()
          .help(
            model.L(
              "启动隔离沙箱并运行 \(shortAgentLabel)",
              "Start isolated sandbox and launch \(shortAgentLabel)"
            )
          )
        }

        Button {
          Task { await model.launch(workspacePath: workspace.path, mode: "sh") }
        } label: {
          Text("Shell")
            .lineLimit(1)
        }
        .buttonStyle(NativeRowActionButtonStyle(subtle: true, fixedWidth: 48))
        .focusEffectDisabled()
        .help(model.L("进入隔离 Linux 容器命令行", "Open container shell"))

        Button {
          Task {
            await model.launchOAuthBrowser(
              profileName: effectiveProfileName,
              agentId: effectiveAgent.id
            )
          }
        } label: {
          PhosphorIcon(.globe, size: 14)
        }
        .buttonStyle(NativeIconButtonStyle())
        .focusEffectDisabled()
        .help(
          model.L(
            "打开「\(effectiveProfileName)」专属防封网页版",
            "Open dedicated browser for '\(effectiveProfileName)'"
          )
        )

        if isRunning {
          Button {
            model.stopWorkspaceSessions(workspacePath: workspace.path)
          } label: {
            PhosphorIcon(.power, size: 14)
          }
          .buttonStyle(NativeIconButtonStyle(destructive: true))
          .focusEffectDisabled()
          .help(model.L("停止沙箱", "Stop Sandbox"))
        } else {
          Color.clear
            .frame(width: NativeMetrics.controlHeight, height: NativeMetrics.controlHeight)
        }
      }
    }

    @MainActor
    private func buildAgentMenuEntries() -> [NativeMenuEntry] {
      var list: [NativeMenuEntry] = [
        .header(model.L("此项目默认 AI", "Default AI for Project"))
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
      return list
    }

    @MainActor
    private func buildProfileMenuEntries() -> [NativeMenuEntry] {
      var list: [NativeMenuEntry] = [
        .header(model.L("独立防封账号", "Isolated Account"))
      ]
      let profiles = model.profiles?.profiles ?? []
      if profiles.isEmpty {
        list.append(
          .item("default", checked: effectiveProfileName == "default") {
            model.assignWorkspaceProfile(workspacePath: workspace.path, profileName: "default")
          }
        )
      } else {
        var seenCurrent = false
        for p in profiles {
          if p.name == effectiveProfileName { seenCurrent = true }
          list.append(
            .item(
              profileMenuTitle(for: p),
              checked: p.name == effectiveProfileName
            ) {
              model.assignWorkspaceProfile(workspacePath: workspace.path, profileName: p.name)
            }
          )
        }
        if !seenCurrent {
          list.append(
            .item(effectiveProfileName, checked: true) {
              model.assignWorkspaceProfile(
                workspacePath: workspace.path,
                profileName: effectiveProfileName
              )
            }
          )
        }
      }

      list.append(.divider)
      list.append(
        .item(
          model.L("＋ 新建独立账号并绑定…", "+ New Isolated Account…"),
          systemImage: "plus.circle"
        ) {
          model.openAccountWizard(
            preselectedWorkspacePath: workspace.path,
            suggestedAgentId: effectiveAgent.id
          )
        }
      )
      return list
    }

    @ViewBuilder
    private func rowContextMenu(staleVM: VMInstanceSnapshot?) -> some View {
      if let staleVM {
        Button {
          Task { await model.restartVM(staleVM) }
        } label: {
          Label(
            model.L("重启换号", "Restart & Switch Account"),
            systemImage: "arrow.triangle.2.circlepath"
          )
        }
      }

      Button {
        Task {
          await model.launch(
            workspacePath: workspace.path,
            mode: "run",
            agentId: effectiveAgent.id
          )
        }
      } label: {
        Label(
          isRunning
            ? model.L("打开 AI (\(shortAgentLabel))", "Open AI (\(shortAgentLabel))")
            : model.L("启动 AI (\(shortAgentLabel))", "Start AI (\(shortAgentLabel))"),
          systemImage: isRunning ? "terminal.fill" : "play.fill"
        )
      }

      Button {
        Task { await model.launch(workspacePath: workspace.path, mode: "sh") }
      } label: {
        Label(model.L("打开容器 Shell", "Open Container Shell"), systemImage: "terminal")
      }

      Button {
        Task {
          await model.launchOAuthBrowser(
            profileName: effectiveProfileName,
            agentId: effectiveAgent.id
          )
        }
      } label: {
        Label(
          model.L("打开「\(effectiveProfileName)」专属防封网页版", "Open Dedicated Web Browser"),
          systemImage: "globe"
        )
      }

      Divider()

      Menu {
        ForEach(model.orderedAgents) { agent in
          Button {
            selectedAgentId = agent.id
            saveDefaultAgent(agent.id)
          } label: {
            if agent.id == selectedAgentId {
              Label(agent.name, systemImage: "checkmark")
            } else {
              Text(agent.name)
            }
          }
        }
      } label: {
        Label(model.L("默认 AI", "Default AI"), systemImage: "sparkles")
      }

      Menu {
        let profiles = model.profiles?.profiles ?? []
        if profiles.isEmpty {
          Button {
            model.assignWorkspaceProfile(workspacePath: workspace.path, profileName: "default")
          } label: {
            if effectiveProfileName == "default" {
              Label("default", systemImage: "checkmark")
            } else {
              Text("default")
            }
          }
        } else {
          ForEach(profiles, id: \.name) { p in
            let label = profileMenuTitle(for: p)
            Button {
              model.assignWorkspaceProfile(workspacePath: workspace.path, profileName: p.name)
            } label: {
              if p.name == effectiveProfileName {
                Label(label, systemImage: "checkmark")
              } else {
                Text(label)
              }
            }
          }
        }
        Divider()
        Button {
          model.openAccountWizard(
            preselectedWorkspacePath: workspace.path,
            suggestedAgentId: effectiveAgent.id
          )
        } label: {
          Label(
            model.L("＋ 新建独立账号并绑定…", "+ New Isolated Account…"),
            systemImage: "plus.circle"
          )
        }
      } label: {
        Label(model.L("绑定独立账号", "Switch Account"), systemImage: "person.text.rectangle")
      }

      Divider()

      Button {
        model.inspectWorkspace(workspace.path, tab: .files)
      } label: {
        Label(model.L("管理额外目录", "Manage Extra Mounts"), systemImage: "folder.badge.plus")
      }

      Button {
        showAppearanceSheet = true
      } label: {
        Label(model.L("修改名称与图标…", "Edit Name & Icon…"), systemImage: "paintbrush")
      }

      Button {
        model.openProjectSettings(.runtime, workspacePath: workspace.path)
      } label: {
        Label(model.L("完整项目设置…", "Full Project Settings…"), systemImage: "slider.horizontal.3")
      }

      Button {
        model.revealPath(workspace.path)
      } label: {
        Label(model.L("在访达中显示", "Reveal in Finder"), systemImage: "folder")
      }

      if isRunning {
        Button {
          openLiveOutboundTraffic()
        } label: {
          Label(
            model.L("查看实时出站流量", "Inspect Live Traffic"),
            systemImage: "point.3.connected.trianglepath.dotted"
          )
        }

        Divider()

        Button(role: .destructive) {
          model.stopWorkspaceSessions(workspacePath: workspace.path)
        } label: {
          Label(model.L("停止沙箱", "Stop Sandbox"), systemImage: "power")
        }
      }

      Divider()

      Button(role: .destructive) {
        model.removeWorkspace(path: workspace.path)
        if model.inspectedWorkspacePath == workspace.path {
          model.inspectWorkspace(nil, presentInspector: model.isInspectorPresented)
        }
      } label: {
        Label(model.L("移出列表", "Remove from List"), systemImage: "trash")
      }
    }

    private func profileMenuTitle(for profile: ProfileItem) -> String {
      let code = Self.resolveCountryCode(
        for: profile,
        liveExitCountryCode: nil,
        globalProxyCountryCode: globalProxyCountryCode
      )
      let prefix = code.map { "[\($0)] " } ?? ""
      if let quota = model.primaryQuotaSummary(
        forProfile: profile.name,
        preferredAgentId: effectiveAgent.id
      ) {
        return model.L(
          "\(prefix)\(profile.name) · 余 \(quota.remainingPercent)%",
          "\(prefix)\(profile.name) · \(quota.remainingPercent)%"
        )
      }
      return "\(prefix)\(profile.name)"
    }

    private func openLiveOutboundTraffic() {
      if let vm = runningVMs.first {
        model.inspectVMRouting(vm)
      } else {
        model.routingWorkspacePath = workspace.path
        model.selectedRoutingProfile = effectiveProfileName
        model.openRouting(.live)
      }
    }

    private func saveDefaultAgent(_ agentId: String) {
      var settings = model.loadProject(for: workspace.path)?.settings ?? ProjectSettings()
      var agent = settings.agent ?? ProjectSettings.AgentSettings()
      let envLayers = (agent.configurations ?? []).filter { !model.interactiveAgentIDs.contains($0) }
      agent.configurations = envLayers + [agentId]
      settings.agent = agent
      model.saveProjectSettings(settings, workspacePath: workspace.path)
    }

    private static func shortLabel(for agentId: String) -> String {
      switch agentId {
      case "claude": return "Claude"
      case "codex": return "Codex"
      case "copilot": return "Copilot"
      case "agy": return "AGY"
      default: return KnownAgentDescriptor.descriptor(for: agentId).name
      }
    }

    private static func resolveCountryCode(
      for profile: ProfileItem?,
      liveExitCountryCode: String?,
      globalProxyCountryCode: String?
    ) -> String? {
      CountryFlagHelper.inferCountryCode(from: profile?.boundCountryCode)
        ?? CountryFlagHelper.inferCountryCode(from: liveExitCountryCode)
        ?? CountryFlagHelper.inferCountryCode(from: profile?.preferredLandingProxy)
        ?? CountryFlagHelper.inferCountryCode(from: profile?.preferredProxyNode)
        ?? globalProxyCountryCode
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

  struct WorkspaceAppearanceSheet: View {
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
      let isEmoji = rawIcon.unicodeScalars.contains {
        $0.properties.isEmojiPresentation || $0.value > 0x2300
      }
      _selectedIcon = State(
        initialValue: isEmoji ? "" : (rawIcon.isEmpty ? "folder.fill" : rawIcon)
      )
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
      VStack(spacing: 0) {
        NativeDialogHeader(
          model.L("项目外观", "Project Appearance"),
          subtitle: model.shortenPath(workspace.path),
          onClose: { dismiss() }
        )

        VStack(alignment: .leading, spacing: 14) {
          NativeSection {
            HStack(spacing: 12) {
              WorkspaceIconBadge(icon: effectiveIcon, colorToken: effectiveColor, size: 36)
              VStack(alignment: .leading, spacing: 2) {
                Text(previewName)
                  .font(.system(size: 13.5, weight: .semibold))
                  .foregroundStyle(NativePalette.textPrimary)
                  .lineLimit(1)
                Text(defaultFolderName)
                  .font(.system(size: 11, design: .monospaced))
                  .foregroundStyle(NativePalette.textTertiary)
                  .lineLimit(1)
              }
              Spacer()
            }
            .padding(.horizontal, NativeMetrics.rowPadH)
            .padding(.vertical, 10)
          }

          NativeSection(model.L("名称与标识", "Name & Badge")) {
            VStack(alignment: .leading, spacing: 6) {
              Text(model.L("显示名称", "Display Name"))
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(NativePalette.textSecondary)
              NativeTextField(defaultFolderName, text: $nameDraft) {
                saveAndDismiss()
              }
            }
            .padding(.horizontal, NativeMetrics.rowPadH)
            .padding(.vertical, 10)

            Divider()

            VStack(alignment: .leading, spacing: 8) {
              Text(model.L("标记颜色", "Color"))
                .font(.system(size: 12, weight: .medium))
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
                          .strokeBorder(NativePalette.surface, lineWidth: isSelected ? 2 : 0)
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
            .padding(.horizontal, NativeMetrics.rowPadH)
            .padding(.vertical, 10)

            Divider()

            VStack(alignment: .leading, spacing: 8) {
              HStack {
                Text(model.L("图标", "Icon"))
                  .font(.system(size: 12, weight: .medium))
                  .foregroundStyle(NativePalette.textSecondary)
                Spacer()
                HStack(spacing: 6) {
                  Text("Emoji")
                    .font(.system(size: 11))
                    .foregroundStyle(NativePalette.textTertiary)
                  NativeTextField("🚀", text: $customEmoji, alignment: .center)
                    .frame(width: 52)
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
                        .fill(isHovered && !isSelected ? NativePalette.surfaceSubtle : NativePalette.canvas)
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
                            .fill(NativePalette.surfaceSubtle)
                            .overlay(
                              RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
                                .strokeBorder(NativePalette.textPrimary.opacity(0.45), lineWidth: 1.25)
                            )
                        } else {
                          RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
                            .fill(NativePalette.surfaceSubtle)
                            .overlay(
                              RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
                                .strokeBorder(NativePalette.textPrimary.opacity(0.45), lineWidth: 1.25)
                            )
                            .matchedGeometryEffect(id: "activePresetIconCell", in: iconGridNamespace)
                        }
                      }

                      Image(systemName: symbol)
                        .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(isSelected ? NativePalette.textPrimary : NativePalette.textSecondary)
                        .scaleEffect((isSelected && !reduceMotion) ? 1.06 : 1.0)
                    }
                    .frame(height: 30)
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
            .padding(.horizontal, NativeMetrics.rowPadH)
            .padding(.vertical, 10)
          }
        }
        .padding(16)

        NativeDialogFooter(
          leading: {
            Button(model.L("恢复默认", "Reset")) {
              NativeMotion.run(NativeMotion.selection, reduceMotion: reduceMotion) {
                nameDraft = ""
                selectedIcon = "folder.fill"
                customEmoji = ""
                selectedColor = "gray"
              }
            }
            .buttonStyle(NativeRowActionButtonStyle(subtle: true))
          },
          trailing: {
            Button(model.L("取消", "Cancel")) {
              dismiss()
            }
            .buttonStyle(NativeSecondaryButtonStyle())

            Button(model.L("保存", "Save")) {
              saveAndDismiss()
            }
            .buttonStyle(NativePrimaryButtonStyle())
            .keyboardShortcut(.defaultAction)
          }
        )
      }
      .frame(width: 428)
      .fixedSize(horizontal: false, vertical: true)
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
