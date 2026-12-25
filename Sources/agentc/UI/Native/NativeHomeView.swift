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

    private var memoryLabel: String? {
      guard let megabytes = model.vmSnapshot?.totalMemoryMB, megabytes > 0 else { return nil }
      return megabytes >= 1024
        ? String(format: "%.1f GB", megabytes / 1024.0)
        : "\(Int(megabytes.rounded())) MB"
    }

    private var activeRouteSummary: String {
      guard isNetworkProtected, let proxy = model.proxyStatus else {
        return model.L("防封代理未开启", "Proxy Off")
      }
      var parts: [String] = []
      if let cc = inferredGlobalProxyCountryCode {
        parts.append(cc)
      }
      if let landing = proxy.landingProxy?.trimmingCharacters(in: .whitespacesAndNewlines), !landing.isEmpty {
        parts.append(landing)
      } else if let node = proxy.selectedNode?.trimmingCharacters(in: .whitespacesAndNewlines), !node.isEmpty {
        parts.append(node)
      }
      if let tz = proxy.cachedRouteTimezone?.trimmingCharacters(in: .whitespacesAndNewlines), !tz.isEmpty {
        parts.append(tz)
      }
      return parts.isEmpty ? model.L("防封代理已开启", "Proxy On") : parts.joined(separator: " · ")
    }

    private var localProjectCount: Int {
      allWorkspaces.filter {
        model.projectCache[$0.path]?.settings.agent?.executionMode == .local
      }.count
    }

    private var commandDeckStrip: some View {
      let seatbeltReady = FileManager.default.isExecutableFile(atPath: SeatbeltNetworkFence.sandboxExecPath)
      return HStack(spacing: 12) {
        Button {
          model.openProxy()
        } label: {
          HStack(spacing: 6) {
            NativeStatusDot(color: isNetworkProtected ? NativePalette.success : NativePalette.warning)
            Text(activeRouteSummary)
              .font(.ui(.callout, .medium))
              .foregroundStyle(NativePalette.textPrimary)
              .lineLimit(1)
              .truncationMode(.tail)
          }
        }
        .buttonStyle(.plain)
        .help(model.L("查看或切换出口代理", "View or switch exit proxy"))

        Rectangle()
          .fill(NativePalette.border)
          .frame(width: 1, height: 12)

        HStack(spacing: 6) {
          PhosphorIcon(.shieldCheck, size: .sm)
            .foregroundStyle(seatbeltReady ? NativePalette.accent : NativePalette.warning)
          Text(
            seatbeltReady
              ? model.L("本地围栏就绪", "Fence Ready")
              : model.L("仅 VM 模式", "VM Only")
          )
          .font(.ui(.callout))
          .foregroundStyle(NativePalette.textSecondary)
          .lineLimit(1)
        }

        Spacer(minLength: 8)

        if !allWorkspaces.isEmpty {
          Text(
            model.L(
              "\(localProjectCount) 本地 · \(max(0, allWorkspaces.count - localProjectCount)) VM",
              "\(localProjectCount) local · \(max(0, allWorkspaces.count - localProjectCount)) VM"
            )
          )
          .font(.ui(.subheadline, .medium).monospacedDigit())
          .foregroundStyle(NativePalette.textTertiary)
          .lineLimit(1)
        }
      }
      .padding(.horizontal, 12)
      .frame(height: 36)
      .background(NativePalette.surface)
      .clipShape(RoundedRectangle(cornerRadius: NativeMetrics.cardRadius))
      .overlay(
        RoundedRectangle(cornerRadius: NativeMetrics.cardRadius)
          .strokeBorder(NativePalette.border, lineWidth: 1)
      )
    }

    var body: some View {
      let runningCount = model.runningVMCount
      let staleLocalCount = model.vmSnapshot?.staleLocalCount ?? 0
      let staleVMCount = model.vmSnapshot?.staleVMCount ?? 0
      let staleCount = staleLocalCount + staleVMCount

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
                    ? model.L("项目", "Projects")
                    : model.L("项目 \(allWorkspaces.count)", "Projects \(allWorkspaces.count)")
                ),
                .init(
                  value: .sandboxes,
                  title: runningCount > 0
                    ? model.L("运行中 \(runningCount)", "Active \(runningCount)")
                    : model.L("运行中", "Active")
                ),
              ],
              horizontalPadding: 0,
              height: 42
            ) {
              if model.workspacesTab == .projects {
                HStack(spacing: 8) {
                  NativeSearchField(
                    placeholder: model.L("搜索", "Search"),
                    text: $model.workspaceSearchQuery
                  )
                  .frame(width: 190)

                  Button {
                    Task { await model.pickAndAddWorkspace() }
                  } label: {
                    NativeButtonLabel(model.L("添加项目", "Add Project"), symbol: .plus)
                  }
                  .buttonStyle(NativePrimaryButtonStyle())
                  .fixedSize(horizontal: true, vertical: false)
                  .focusEffectDisabled()
                }
              } else if runningCount > 0 {
                HStack(spacing: 12) {
                  if let memoryLabel {
                    Text(memoryLabel)
                      .font(.ui(.callout).monospacedDigit())
                      .foregroundStyle(NativePalette.textSecondary)
                      .contentTransition(reduceMotion ? .identity : .numericText())
                      .help(model.L("运行中会话内存合计", "Total active session memory"))
                  }

                  Button(model.L("全部停止", "Stop All")) {
                    model.confirmStopAllSandboxes = true
                  }
                  .buttonStyle(NativeSecondaryButtonStyle())
                }
              }
            }
            .padding(.top, 6)

            Group {
              switch model.workspacesTab {
              case .projects:
                VStack(alignment: .leading, spacing: NativeMetrics.sectionSpacing) {
                  commandDeckStrip

                  if model.shouldDisplayReadinessCard {
                    NativeReadinessCard(model: model)
                      .transition(NativeMotion.popTransition(reduceMotion: reduceMotion, scale: 0.98))
                  }

                  if staleCount > 0 {
                    let staleMessage: String = {
                      if staleLocalCount > 0 && staleVMCount > 0 {
                        return model.L(
                          "\(staleLocalCount) 个本地会话、\(staleVMCount) 个隔离 VM 需重启生效",
                          "\(staleLocalCount) local & \(staleVMCount) VM sessions need a restart"
                        )
                      } else if staleLocalCount > 0 {
                        return model.L(
                          "\(staleLocalCount) 个本地会话需重启生效",
                          staleLocalCount == 1
                            ? "1 local session needs a restart"
                            : "\(staleLocalCount) local sessions need a restart"
                        )
                      } else {
                        return model.L(
                          "\(staleVMCount) 个隔离 VM 需重启生效",
                          staleVMCount == 1
                            ? "1 isolated VM needs a restart"
                            : "\(staleVMCount) isolated VMs need a restart"
                        )
                      }
                    }()
                    NativeCalloutBanner(
                      icon: "arrow.triangle.2.circlepath",
                      tone: NativePalette.warning,
                      message: staleMessage,
                      actionTitle: model.L("查看", "View")
                    ) {
                      model.workspacesTab = .sandboxes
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
                NativeVMsView(model: model)
              }
            }
            .nativeContentSwap(model.workspacesTab)
          }
          .padding(.horizontal, NativeMetrics.pagePadding)
          .padding(.bottom, NativeMetrics.pagePadding)
          .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        }
        .scrollContentBackground(.hidden)
        .clipped()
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
          title: model.L("添加第一个项目", "Add your first project"),
          subtitle: model.L("AI 将在沙箱中处理这个文件夹。", "AI works on the folder inside a sandbox."),
          primaryTitle: model.L("选择文件夹…", "Choose Folder…"),
          primaryAction: { Task { await model.pickAndAddWorkspace() } },
          secondaryTitle: model.L("新建示例项目", "Create a Sample"),
          secondaryIcon: "sparkles",
          secondaryAction: { Task { await model.createPlaygroundWorkspace() } }
        )
        .padding(.vertical, 12)
        .background(NativePalette.surface)
        .clipShape(RoundedRectangle(cornerRadius: NativeMetrics.cardRadius))
        .overlay(
          RoundedRectangle(cornerRadius: NativeMetrics.cardRadius)
            .strokeBorder(NativePalette.border, lineWidth: 1)
        )
      } else if filteredWorkspaces.isEmpty {
        VStack(spacing: 8) {
          NativeEmptyCardRow(text: model.L("无匹配项目", "No matching projects"))
          if !model.workspaceSearchQuery.isEmpty {
            Button(model.L("清除搜索", "Clear Search")) {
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
          NativeDivider()

          ForEach(filteredWorkspaces, id: \.path) { ws in
            if ws.path != filteredWorkspaces.first?.path {
              NativeDivider()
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
          .padding(.leading, NativeStatusDot.size + 8)
          .frame(minWidth: 140, maxWidth: .infinity, alignment: .leading)
        Text(model.L("模式", "Mode"))
          .frame(width: WorkspaceTableRow.modeWidth, alignment: .leading)
        Text("AI")
          .frame(width: WorkspaceTableRow.agentWidth, alignment: .leading)
        Text(model.L("账号与余量", "Account"))
          .frame(width: WorkspaceTableRow.accountWidth, alignment: .leading)
        Color.clear
          .frame(width: WorkspaceTableRow.actionsWidth, height: 1)
      }
      .font(.ui(.subheadline, .medium))
      .foregroundStyle(NativePalette.textTertiary)
      .padding(.horizontal, 16)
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
    static let modeWidth: CGFloat = 112
    static let agentWidth: CGFloat = 96
    static let accountWidth: CGFloat = 164
    /// Start (86) + Shell (48) + two 28pt icon buttons + three 6pt gaps.
    static let actionsWidth: CGFloat = 208

    @Bindable var model: NativeAppModel
    let workspace: WorkspaceSummary
    let globalProxyCountryCode: String?

    @State private var selectedAgentId: String = "claude"
    @State private var showAppearanceSheet = false
    @State private var hovered = false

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

    private var executionMode: ExecutionMode {
      model.projectCache[workspace.path]?.settings.agent?.executionMode ?? .vm
    }

    private var localFenceMode: LocalNetworkFenceMode {
      model.projectCache[workspace.path]?.settings.agent?.localNetworkFence ?? .proxyOnly
    }

    private var extraMountCount: Int {
      guard executionMode == .vm else { return 0 }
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
          .padding(.trailing, 16)
          .frame(minWidth: 140, maxWidth: .infinity, alignment: .leading)

        modeColumn
          .frame(width: Self.modeWidth, alignment: .leading)

        agentColumn
          .frame(width: Self.agentWidth, alignment: .leading)

        accountColumn
          .frame(width: Self.accountWidth, alignment: .leading)

        actionsColumn(staleVM: activeStaleVM)
          .frame(width: Self.actionsWidth, alignment: .leading)
      }
      .padding(.horizontal, 16)
      .frame(height: 54)
      .background(hovered ? NativePalette.surfaceSubtle.opacity(0.65) : Color.clear)
      .contentShape(Rectangle())
      .animation(NativeMotion.hover, value: hovered)
      .animation(
        NativeMotion.resolved(NativeMotion.selection, reduceMotion: reduceMotion),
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
      HStack(spacing: 8) {
        statusDot(staleVM: staleVM)

        VStack(alignment: .leading, spacing: 2) {
          HStack(spacing: 6) {
            Text(displayName)
              .font(.ui(.body, .semibold))
              .foregroundStyle(NativePalette.textPrimary)
              .lineLimit(1)
              .truncationMode(.tail)

            if workspace.issueCount > 0 {
              NativeStatusDot(color: NativePalette.warning)
                .help(
                  model.L(
                    "\(workspace.issueCount) 条提醒",
                    workspace.issueCount == 1 ? "1 notice" : "\(workspace.issueCount) notices"
                  )
                )
            }
          }

          HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(model.shortenPath(workspace.path))
              .font(.ui(.subheadline, mono: true))
              .truncationMode(.middle)

            if extraMountCount > 0 {
              Text(
                model.L(
                  "+\(extraMountCount) 目录",
                  extraMountCount == 1 ? "+1 folder" : "+\(extraMountCount) folders"
                )
              )
              .font(.ui(.subheadline).monospacedDigit())
              .layoutPriority(1)
            }
          }
          .foregroundStyle(NativePalette.textTertiary)
          .lineLimit(1)
        }
      }
      .help(model.shortenPath(workspace.path))
    }

    @ViewBuilder
    private func statusDot(staleVM: VMInstanceSnapshot?) -> some View {
      if staleVM != nil {
        NativeStatusDot(color: NativePalette.warning)
          .help(model.L("账号已更换，需重启", "Account changed, restart needed"))
      } else if isRunning {
        NativeStatusDot(color: NativePalette.success)
          .help(model.L("运行中", "Running"))
      } else {
        NativeStatusDot(color: NativePalette.iconMuted, isHollow: true)
          .help(model.L("未运行", "Stopped"))
      }
    }

    private var modeColumn: some View {
      let isLocal = executionMode == .local
      let modeColor: Color = {
        guard isLocal else { return NativePalette.info }
        return localFenceMode == .off ? NativePalette.warning : NativePalette.accent
      }()
      let modeIcon: PhosphorSymbol = {
        guard isLocal else { return .hardDrives }
        switch localFenceMode {
        case .strict: return .shieldCheck
        case .proxyOnly: return .handPalm
        case .off: return .globe
        }
      }()
      let shortTitle: String = {
        guard isLocal else { return model.L("隔离 VM", "VM") }
        switch localFenceMode {
        case .strict: return model.L("本地 · 标准", "Local · Std")
        case .proxyOnly: return model.L("本地 · 极致", "Local · Max")
        case .off: return model.L("本地 · 无围栏", "Local · Open")
        }
      }()

      return NativeMenuButton(
        compact: true,
        borderlessAtRest: true,
        bleed: .leading,
        dialogTitle: model.L("运行模式", "Execution Mode"),
        entries: buildModeMenuEntries
      ) {
        HStack(spacing: 4) {
          PhosphorIcon(modeIcon, size: .sm)
            .foregroundStyle(modeColor)
          Text(shortTitle)
            .font(.ui(.subheadline, .semibold))
            .foregroundStyle(modeColor)
            .lineLimit(1)
        }
      }
      .help(
        isLocal
          ? model.L("本地极速：原生速度 + 网络围栏", "Local Fast: native speed + network fence")
          : model.L("隔离 Linux VM：文件与网络全隔离", "Isolated Linux VM: full filesystem & network isolation")
      )
    }

    @MainActor
    private func buildModeMenuEntries() -> [NativeMenuEntry] {
      let isLocal = executionMode == .local
      return [
        .header(model.L("本地极速", "Local Fast")),
        .item(
          model.L("标准围栏 · 放本机", "Standard · Localhost OK"),
          checked: isLocal && localFenceMode == .strict,
          systemImage: "checkmark.shield"
        ) {
          saveMode(.local, fence: .strict)
        },
        .item(
          model.L("极致围栏 · 仅代理", "Max · Proxy Port Only"),
          checked: isLocal && localFenceMode == .proxyOnly,
          systemImage: "hand.raised"
        ) {
          saveMode(.local, fence: .proxyOnly)
        },
        .item(
          model.L("无围栏 · 放局域网", "No Fence · Allow LAN"),
          checked: isLocal && localFenceMode == .off,
          systemImage: "globe"
        ) {
          saveMode(.local, fence: .off)
        },
        .divider,
        .header(model.L("虚拟机隔离", "VM Isolation")),
        .item(
          model.L("隔离 VM", "Isolated VM"),
          checked: !isLocal,
          systemImage: "externaldrive"
        ) {
          saveMode(.vm, fence: nil)
        },
      ]
    }

    private func saveMode(_ mode: ExecutionMode, fence: LocalNetworkFenceMode?) {
      var settings = model.loadProject(for: workspace.path)?.settings ?? ProjectSettings()
      var agent = settings.agent ?? ProjectSettings.AgentSettings()
      agent.executionMode = mode == .vm ? nil : mode
      if let fence {
        agent.localNetworkFence = fence == .proxyOnly ? nil : fence
      } else if mode == .vm {
        agent.localNetworkFence = nil
      }
      settings.agent = agent
      model.saveProjectSettings(
        settings,
        workspacePath: workspace.path,
        toastMessage: mode == .local
          ? model.L("已切换为本地极速模式", "Switched to Local Fast mode")
          : model.L("已切换为隔离 VM 模式", "Switched to Isolated VM mode")
      )
    }

    private var agentColumn: some View {
      NativeMenuButton(
        compact: true,
        borderlessAtRest: true,
        bleed: .leading,
        entries: buildAgentMenuEntries
      ) {
        NativeSelectorLabel(shortAgentLabel) {
          AgentBrandBadge(agentId: effectiveAgent.id, size: 18)
        }
      }
      .help(model.L("切换默认 AI", "Change default AI"))
    }

    private var accountColumn: some View {
      let quota = currentQuota
      return NativeMenuButton(
        compact: true,
        borderlessAtRest: true,
        bleed: .leading,
        entries: buildProfileMenuEntries
      ) {
        NativeSelectorLabel(
          effectiveProfileName,
          prefix: resolvedProfileCountryCode,
          value: quota.map { "\($0.remainingPercent)%" },
          valueColor: quota.map {
            NativePalette.quotaTint(remainingPercent: Double($0.remainingPercent))
          } ?? NativePalette.textSecondary
        )
      }
      .help(
        quota.map { q in
          model.L(
            "\(effectiveProfileName) · \(q.windowLabel) 剩余 \(q.remainingPercent)%",
            "\(effectiveProfileName) · \(q.windowLabel) \(q.remainingPercent)% left"
          )
        }
          ?? effectiveProfileName
      )
    }

    private func actionsColumn(staleVM: VMInstanceSnapshot?) -> some View {
      HStack(spacing: 6) {
        if let staleVM {
          let isSwitching = model.restartingSessionIDs.contains(staleVM.sessionId)
          Button {
            Task { await model.restartVM(staleVM) }
          } label: {
            HStack(spacing: 6) {
              PhosphorIcon(.arrowsClockwise, size: .sm)
                .foregroundStyle(NativePalette.warning)
              Text(isSwitching ? model.L("重启中", "Restarting") : model.L("重启", "Restart"))
                .lineLimit(1)
            }
          }
          .buttonStyle(NativeRowActionButtonStyle(fixedWidth: 86))
          .disabled(isSwitching)
          .focusEffectDisabled()
          .help(model.L("重启以使用新账号", "Restart to use the new account"))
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
            HStack(spacing: 6) {
              PhosphorIcon(.terminal, size: .sm)
                .foregroundStyle(NativePalette.success)
              Text(model.L("打开", "Open"))
                .lineLimit(1)
            }
          }
          .buttonStyle(NativeRowActionButtonStyle(fixedWidth: 86))
          .focusEffectDisabled()
          .help(model.L("打开 \(shortAgentLabel)", "Open \(shortAgentLabel)"))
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
            HStack(spacing: 6) {
              PhosphorIcon(.play, size: .sm)
                .foregroundStyle(NativePalette.textPrimary)
              Text(model.L("启动", "Start"))
                .lineLimit(1)
            }
          }
          .buttonStyle(NativeRowActionButtonStyle(fixedWidth: 86))
          .focusEffectDisabled()
          .help(
            executionMode == .local
              ? model.L("本地极速启动 \(shortAgentLabel)（Seatbelt 围栏）", "Start \(shortAgentLabel) locally with Seatbelt fence")
              : model.L("在隔离 VM 中启动 \(shortAgentLabel)", "Start \(shortAgentLabel) in an isolated VM")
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
        .help(
          executionMode == .local
            ? model.L("打开带代理围栏的本地 Shell", "Open fenced local shell")
            : model.L("打开沙箱终端", "Open a shell in the sandbox")
        )

        Button {
          Task {
            await model.launchOAuthBrowser(
              profileName: effectiveProfileName,
              agentId: effectiveAgent.id
            )
          }
        } label: {
          PhosphorIcon(.globe, size: .md)
        }
        .buttonStyle(NativeIconButtonStyle())
        .focusEffectDisabled()
        .help(model.L("打开 \(effectiveProfileName) 的浏览器", "Open \(effectiveProfileName)'s browser"))

        if isRunning {
          Button {
            model.stopWorkspaceSessions(workspacePath: workspace.path)
          } label: {
            PhosphorIcon(.power, size: .md)
          }
          .buttonStyle(NativeIconButtonStyle(destructive: true))
          .focusEffectDisabled()
          .help(
            executionMode == .local
              ? model.L("停止本地会话", "Stop Local Session")
              : model.L("停止隔离 VM", "Stop Isolated VM")
          )
        } else {
          Color.clear
            .frame(width: NativeMetrics.controlHeight, height: NativeMetrics.controlHeight)
        }
      }
    }

    @MainActor
    private func buildAgentMenuEntries() -> [NativeMenuEntry] {
      var list: [NativeMenuEntry] = [
        .header(model.L("默认 AI", "Default AI"))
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
        .header(model.L("账号", "Account"))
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
          model.L("新建账号…", "New Account…"),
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
            model.L("重启", "Restart"),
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
            ? model.L("打开 \(shortAgentLabel)", "Open \(shortAgentLabel)")
            : model.L("启动 \(shortAgentLabel)", "Start \(shortAgentLabel)"),
          systemImage: isRunning ? "terminal.fill" : "play.fill"
        )
      }

      Button {
        Task { await model.launch(workspacePath: workspace.path, mode: "sh") }
      } label: {
        Label(model.L("打开 Shell", "Open Shell"), systemImage: "terminal")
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
          model.L("打开账号浏览器", "Open Account Browser"),
          systemImage: "globe"
        )
      }

      NativeMenuSeparator()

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
        NativeMenuSeparator()
        Button {
          model.openAccountWizard(
            preselectedWorkspacePath: workspace.path,
            suggestedAgentId: effectiveAgent.id
          )
        } label: {
          Label(
            model.L("新建账号…", "New Account…"),
            systemImage: "plus.circle"
          )
        }
      } label: {
        Label(model.L("账号", "Account"), systemImage: "person.text.rectangle")
      }

      NativeMenuSeparator()

      Button {
        model.inspectWorkspace(workspace.path)
      } label: {
        Label(model.L("挂载目录…", "Mounted Folders…"), systemImage: "folder.badge.plus")
      }

      Button {
        showAppearanceSheet = true
      } label: {
        Label(model.L("名称与图标…", "Name & Icon…"), systemImage: "paintbrush")
      }

      Button {
        model.openProjectSettings(.runtime, workspacePath: workspace.path)
      } label: {
        Label(model.L("项目设置…", "Project Settings…"), systemImage: "slider.horizontal.3")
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
            model.L("查看流量", "View Traffic"),
            systemImage: "point.3.connected.trianglepath.dotted"
          )
        }

        NativeMenuSeparator()

        Button(role: .destructive) {
          model.stopWorkspaceSessions(workspacePath: workspace.path)
        } label: {
          Label(
            executionMode == .local
              ? model.L("停止本地会话", "Stop Local Session")
              : model.L("停止隔离 VM", "Stop Isolated VM"),
            systemImage: "power"
          )
        }
      }

      NativeMenuSeparator()

      Button(role: .destructive) {
        model.removeWorkspace(path: workspace.path)
        if model.inspectedWorkspacePath == workspace.path {
          model.inspectWorkspace(nil, presentInspector: false)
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
              .font(.system(size: (size * 0.42).rounded(), weight: .medium))
              .foregroundStyle(tintColor ?? NativePalette.textSecondary)
              .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
          }
        }
        .animation(NativeMotion.resolved(NativeMotion.selection, reduceMotion: reduceMotion), value: trimmedIcon)
        .animation(NativeMotion.resolved(NativeMotion.selection, reduceMotion: reduceMotion), value: colorToken)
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
          previewName,
          subtitle: model.shortenPath(workspace.path),
          onClose: { dismiss() },
          leading: {
            WorkspaceIconBadge(icon: effectiveIcon, colorToken: effectiveColor, size: 34)
          }
        )

        VStack(alignment: .leading, spacing: 16) {
          NativeSection {
            VStack(alignment: .leading, spacing: 6) {
              Text(model.L("名称", "Name"))
                .font(.ui(.callout, .medium))
                .foregroundStyle(NativePalette.textSecondary)
              NativeTextField(defaultFolderName, text: $nameDraft) {
                saveAndDismiss()
              }
            }
            .padding(.horizontal, NativeMetrics.rowPadH)
            .padding(.vertical, 8)

            NativeDivider()

            VStack(alignment: .leading, spacing: 8) {
              Text(model.L("颜色", "Color"))
                .font(.ui(.callout, .medium))
                .foregroundStyle(NativePalette.textSecondary)
              HStack(spacing: 8) {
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
                          .padding(-2)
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
              .animation(NativeMotion.resolved(NativeMotion.selection, reduceMotion: reduceMotion), value: selectedColor)
            }
            .padding(.horizontal, NativeMetrics.rowPadH)
            .padding(.vertical, 8)

            NativeDivider()

            VStack(alignment: .leading, spacing: 8) {
              HStack {
                Text(model.L("图标", "Icon"))
                  .font(.ui(.callout, .medium))
                  .foregroundStyle(NativePalette.textSecondary)
                Spacer()
                HStack(spacing: 6) {
                  Text("Emoji")
                    .font(.ui(.subheadline))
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
                        .font(.ui(.body, isSelected ? .semibold : .medium))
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
              .animation(NativeMotion.resolved(NativeMotion.selection, reduceMotion: reduceMotion), value: selectedIcon)
            }
            .padding(.horizontal, NativeMetrics.rowPadH)
            .padding(.vertical, 8)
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
