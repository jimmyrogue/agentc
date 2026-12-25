#if os(macOS) && canImport(SwiftUI) && canImport(AppKit)
  import AgentIsolation
  import AppKit
  import SwiftUI

  struct NativeWorkspaceDetailDialog: View {
    @Bindable var model: NativeAppModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
      NativeInspectorView(
        model: model,
        mode: .workspace,
        onClose: {
          model.isShowingWorkspaceDetailDialog = false
          dismiss()
        }
      )
      .frame(width: 460)
      .fixedSize(horizontal: false, vertical: true)
    }
  }

  struct NativeSystemOverviewDialog: View {
    @Bindable var model: NativeAppModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
      NativeInspectorView(
        model: model,
        mode: .overview,
        onClose: {
          model.showOverviewDialog = false
          dismiss()
        }
      )
      .frame(width: 420)
      .fixedSize(horizontal: false, vertical: true)
    }
  }

  struct NativeInspectorView: View {
    enum Mode {
      case workspace
      case overview
    }

    @Bindable var model: NativeAppModel
    let mode: Mode
    let onClose: () -> Void
    @State private var showAppearanceSheet = false

    private var inspectedWorkspace: WorkspaceSummary? {
      if mode == .overview { return nil }
      guard let path = model.inspectedWorkspacePath, !path.isEmpty else {
        return nil
      }
      return model.workspaces?.workspaces.first(where: { $0.path == path })
    }

    private func closePanel() {
      onClose()
    }

    var body: some View {
      Group {
        if let ws = inspectedWorkspace {
          workspaceInspector(ws)
            .sheet(isPresented: $showAppearanceSheet) {
              WorkspaceAppearanceSheet(model: model, workspace: ws)
            }
        } else {
          overviewInspector
        }
      }
      .frame(maxWidth: .infinity, alignment: .topLeading)
      .background(NativePalette.canvas)
      .onAppear {
        if let path = model.inspectedWorkspacePath, !path.isEmpty,
          model.projectCache[path] == nil
        {
          _ = model.loadProject(for: path)
        }
        if model.monitorData == nil {
          model.refreshMonitor()
        }
      }
      .onChange(of: model.inspectedWorkspacePath) { _, newPath in
        if let newPath, !newPath.isEmpty, model.projectCache[newPath] == nil {
          _ = model.loadProject(for: newPath)
        }
      }
    }

    // MARK: - Workspace Mode

    private func workspaceInspector(_ ws: WorkspaceSummary) -> some View {
      let proj = projectResponse(for: ws.path)
      let mounts = cleanMounts(for: proj)

      return VStack(spacing: 0) {
        VStack(spacing: 0) {
          HStack(spacing: 8) {
            workspaceStatusDot(for: ws)

            VStack(alignment: .leading, spacing: 2) {
              Text(workspaceDisplayName(ws))
                .font(.ui(.heading, .semibold))
                .foregroundStyle(NativePalette.textPrimary)
                .lineLimit(1)
                .truncationMode(.tail)

              Text(model.shortenPath(ws.path))
                .font(.ui(.callout))
                .foregroundStyle(NativePalette.textSecondary)
                .lineLimit(1)
                .truncationMode(.middle)
            }
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)

            Button {
              closePanel()
            } label: {
              PhosphorIcon(.x, size: .md)
            }
            .buttonStyle(NativeIconButtonStyle())
            .keyboardShortcut(.cancelAction)
            .focusEffectDisabled()
            .padding(.trailing, -NativeMetrics.iconButtonInset)
          }
          .padding(.horizontal, 16)
          .frame(height: 56)
          .background(NativePalette.surface)
        }

        NativeDivider()

        VStack(alignment: .leading, spacing: 16) {
          runtimeSection(ws: ws, proj: proj)
          if (proj?.settings.agent?.executionMode ?? .vm) == .vm {
            mountsSection(ws: ws, mounts: mounts)
          }
        }
        .padding(16)

        NativeDialogFooter(
          leading: {
            Button(model.L("名称与图标", "Name & Icon")) {
              showAppearanceSheet = true
            }
            .buttonStyle(NativeRowActionButtonStyle(subtle: true))

            Button(model.L("项目设置…", "Settings…")) {
              closePanel()
              model.openProjectSettings(.runtime, workspacePath: ws.path)
            }
            .buttonStyle(NativeRowActionButtonStyle(subtle: true))
          },
          trailing: {
            Button {
              model.removeWorkspace(path: ws.path)
              model.inspectWorkspace(nil, presentInspector: false)
              closePanel()
            } label: {
              Text(model.L("移出列表", "Remove"))
                .font(.ui(.callout, .medium))
                .foregroundStyle(NativePalette.danger)
                .padding(.horizontal, 8)
                .frame(height: NativeMetrics.controlHeight)
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()
            .help(model.L("文件不会被删除", "Your files are kept"))
          }
        )
      }
    }

    private func runtimeSection(ws: WorkspaceSummary, proj: ProjectSettingsResponse?) -> some View {
      let agentId = resolvedAgentId(for: ws, proj: proj)
      let profileName = resolvedProfileName(for: ws, proj: proj)
      let fullImage = resolvedImageName(for: ws, proj: proj)
      let execMode = proj?.settings.agent?.executionMode ?? .vm
      let fenceMode = proj?.settings.agent?.localNetworkFence ?? .proxyOnly
      let flowCount = workspaceFlowCount(for: ws)

      return NativeSection {
        dialogKVRow(model.L("运行模式", "Mode")) {
          NativeMenuButton(
            compact: true,
            borderlessAtRest: true,
            bleed: .trailing,
            dialogTitle: model.L("运行模式", "Execution Mode"),
            entries: {
              [
                .item(
                  model.L("本地极速", "Local Fast"),
                  checked: execMode == .local,
                  systemImage: "checkmark.shield"
                ) {
                  saveExecutionMode(.local, workspacePath: ws.path)
                },
                .item(
                  model.L("隔离 VM", "Isolated VM"),
                  checked: execMode == .vm,
                  systemImage: "externaldrive"
                ) {
                  saveExecutionMode(.vm, workspacePath: ws.path)
                },
              ]
            }
          ) {
            NativeSelectorLabel(
              execMode == .local
                ? model.L("本地极速", "Local Fast")
                : model.L("隔离 VM", "Isolated VM")
            )
          }
        }

        if execMode == .local {
          NativeDivider()

          dialogKVRow(model.L("网络围栏", "Network Fence")) {
            NativeMenuButton(
              compact: true,
              borderlessAtRest: true,
              bleed: .trailing,
              dialogTitle: model.L("网络围栏", "Network Fence"),
              entries: {
                [
                  .item(
                    model.L("标准围栏 · 放本机", "Standard · Localhost OK"),
                    checked: fenceMode == .strict,
                    systemImage: "checkmark.shield"
                  ) {
                    saveLocalNetworkFence(.strict, workspacePath: ws.path)
                  },
                  .item(
                    model.L("极致围栏 · 仅代理", "Max · Proxy Port Only"),
                    checked: fenceMode == .proxyOnly,
                    systemImage: "hand.raised"
                  ) {
                    saveLocalNetworkFence(.proxyOnly, workspacePath: ws.path)
                  },
                  .item(
                    model.L("无围栏 · 放局域网", "No Fence · Allow LAN"),
                    checked: fenceMode == .off,
                    systemImage: "globe"
                  ) {
                    saveLocalNetworkFence(.off, workspacePath: ws.path)
                  },
                ]
              }
            ) {
              NativeSelectorLabel(localFenceLabel(fenceMode))
            }
          }
        }

        NativeDivider()

        dialogKVRow(model.L("默认 AI", "Default AI")) {
          NativeMenuButton(
            compact: true,
            borderlessAtRest: true,
            bleed: .trailing,
            dialogTitle: model.L("默认 AI", "Default AI"),
            entries: { buildAgentMenuEntries(for: ws, currentAgentId: agentId) }
          ) {
            NativeSelectorLabel(shortAgentLabel(for: agentId)) {
              AgentBrandBadge(agentId: agentId, size: 16)
            }
          }
        }

        NativeDivider()

        dialogKVRow(model.L("账号", "Account")) {
          NativeMenuButton(
            compact: true,
            borderlessAtRest: true,
            bleed: .trailing,
            dialogTitle: model.L("账号", "Account"),
            entries: {
              buildProfileMenuEntries(
                for: ws,
                currentProfile: profileName,
                agentId: agentId
              )
            }
          ) {
            NativeSelectorLabel(profileName)
          }
        }

        if execMode == .vm {
          NativeDivider()

          dialogKVRow(model.L("镜像", "Image")) {
            Text(compactImageLabel(fullImage))
              .font(.ui(.body))
              .monospacedDigit()
              .foregroundStyle(NativePalette.textSecondary)
              .lineLimit(1)
              .truncationMode(.middle)
              .help(fullImage)
          }

          NativeDivider()

          DialogLinkRow(title: model.L("宿主机 MCP", "Host MCP"), value: hostBridgeSummary(for: proj)) {
            closePanel()
            model.openHostMCP(.overview, workspacePath: ws.path)
          }
        }

        NativeDivider()

        DialogLinkRow(
          title: model.L("流量", "Traffic"),
          value: flowCount > 0
            ? model.L("\(flowCount) 个连接", flowCount == 1 ? "1 connection" : "\(flowCount) connections")
            : ""
        ) {
          closePanel()
          openLiveTraffic(for: ws, profileName: profileName)
        }

        NativeDivider()

        DialogLinkRow(title: model.L("用量", "Usage")) {
          closePanel()
          model.monitorWorkspaceFilter = ws.path
          model.openMonitor(.usage)
          model.refreshMonitor()
        }

        NativeDivider()

        DialogLinkRow(title: model.L("在访达中显示", "Reveal in Finder")) {
          model.revealPath(ws.path)
        }
      }
    }

    private func mountsSection(ws: WorkspaceSummary, mounts: [String]) -> some View {
      NativeSection(
        model.L("挂载目录", "Mounted Folders"),
        headerTrailing: {
          Button {
            Task { await addMountFolder(workspacePath: ws.path) }
          } label: {
            NativeButtonLabel(model.L("添加", "Add"), symbol: .plus)
          }
          .buttonStyle(NativeRowActionButtonStyle(subtle: true))
        }
      ) {
        if mounts.isEmpty {
          NativeEmptyCardRow(text: model.L("没有额外目录", "No extra folders"))
        } else {
          mountRows(ws: ws, mounts: mounts)
        }
      }
    }

    @ViewBuilder
    private func mountRows(ws: WorkspaceSummary, mounts: [String]) -> some View {
      let rowHeight: CGFloat = 38
      let visibleRows = min(mounts.count, 5)
      ScrollView(.vertical) {
        VStack(spacing: 0) {
          ForEach(Array(mounts.enumerated()), id: \.element) { idx, mount in
            if idx > 0 {
              NativeDivider()
            }
            HStack(spacing: 8) {
              Text(model.shortenPath(mount))
                .font(.ui(.callout, mono: true))
                .foregroundStyle(NativePalette.textPrimary)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(mount)

              Spacer(minLength: 6)

              Button {
                removeMount(mount, workspacePath: ws.path)
              } label: {
                Text(model.L("移除", "Remove"))
                  .font(.ui(.subheadline, .medium))
                  .foregroundStyle(NativePalette.danger)
                  .padding(.horizontal, 6)
                  .frame(height: 22)
              }
              .buttonStyle(.plain)
              .focusEffectDisabled()
            }
            .padding(.horizontal, NativeMetrics.rowPadH)
            .frame(height: rowHeight)
          }
        }
      }
      .scrollBounceBehavior(.basedOnSize)
      .frame(height: CGFloat(visibleRows) * (rowHeight + 1))
    }

    // MARK: - Overview Mode

    private var overviewInspector: some View {
      let proxyActive = (model.proxyStatus?.enabled == true) && !(model.proxyStatus?.nodes.isEmpty ?? true)
      let sandboxSummary = overviewSandboxSummary
      let activeFlows = model.liveFlowSnapshot.activeCount
      let usageSummary = overviewUsageSummary

      return VStack(spacing: 0) {
        NativeDialogHeader(
          model.L("概览", "Overview"),
          onClose: { closePanel() }
        )

        NativeSection {
          DialogLinkRow(
            title: model.L("防封网络", "Network Shield"),
            value: proxyActive ? overviewShieldSummary : model.L("未开启", "Off")
          ) {
            closePanel()
            model.route = .proxy
          }

          NativeDivider()

          DialogLinkRow(title: model.L("沙箱", "Sandboxes"), value: sandboxSummary) {
            closePanel()
            model.route = .sandboxes
          }

          NativeDivider()

          DialogLinkRow(title: model.L("连接", "Connections"), value: "\(activeFlows)") {
            closePanel()
            model.openRouting(.live)
          }

          NativeDivider()

          DialogLinkRow(title: model.L("近 24 小时", "Last 24 hours"), value: usageSummary) {
            closePanel()
            model.openMonitor(.usage)
            model.refreshMonitor()
          }
        }
        .padding(16)
      }
    }

    // MARK: - Helpers

    private func dialogKVRow<Value: View>(
      _ key: String,
      @ViewBuilder value: () -> Value
    ) -> some View {
      HStack(alignment: .center, spacing: 8) {
        Text(key)
          .font(.ui(.body, .medium))
          .foregroundStyle(NativePalette.textPrimary)
          .lineLimit(1)
        Spacer(minLength: 8)
        value()
      }
      .padding(.horizontal, NativeMetrics.rowPadH)
      .frame(minHeight: 36)
    }

    @ViewBuilder
    private func workspaceStatusDot(for ws: WorkspaceSummary) -> some View {
      if model.staleProfileChangedVM(forWorkspacePath: ws.path) != nil {
        NativeStatusDot(color: NativePalette.warning)
      } else if !model.runningVMs(forWorkspacePath: ws.path).isEmpty
        || model.runningWorkspaceSet.contains(ws.path)
      {
        NativeStatusDot(color: NativePalette.success)
      } else {
        NativeStatusDot(color: NativePalette.iconMuted, isHollow: true)
      }
    }

    private func workspaceDisplayName(_ ws: WorkspaceSummary) -> String {
      if let custom = ws.customName?.trimmingCharacters(in: .whitespacesAndNewlines),
        !custom.isEmpty
      {
        return custom
      }
      return ws.name
    }

    private func projectResponse(for workspacePath: String) -> ProjectSettingsResponse? {
      if let p = model.project, p.workspacePath == workspacePath {
        return p
      }
      return model.projectCache[workspacePath]
    }

    private func cleanMounts(for proj: ProjectSettingsResponse?) -> [String] {
      (proj?.settings.agent?.additionalMounts ?? [])
        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        .filter { !$0.isEmpty }
    }

    private func resolvedAgentId(
      for ws: WorkspaceSummary,
      proj: ProjectSettingsResponse?
    ) -> String {
      if let configs = proj?.settings.agent?.configurations,
        let matched = configs.last(where: { model.interactiveAgentIDs.contains($0) })
      {
        return matched
      }
      return ws.defaultAgent
    }

    private func resolvedProfileName(
      for ws: WorkspaceSummary,
      proj: ProjectSettingsResponse?
    ) -> String {
      let fromProj = proj?.settings.agent?.profile?.trimmingCharacters(in: .whitespacesAndNewlines)
      if let fromProj, !fromProj.isEmpty { return fromProj }
      let fromWs = ws.profile.trimmingCharacters(in: .whitespacesAndNewlines)
      return fromWs.isEmpty ? "default" : fromWs
    }

    private func resolvedImageName(
      for ws: WorkspaceSummary,
      proj: ProjectSettingsResponse?
    ) -> String {
      if let img = proj?.settings.agent?.image?.trimmingCharacters(in: .whitespacesAndNewlines),
        !img.isEmpty
      {
        return img
      }
      if let img = ws.image?.trimmingCharacters(in: .whitespacesAndNewlines), !img.isEmpty {
        return img
      }
      return SharedOptions.defaultImage
    }

    private func compactImageLabel(_ image: String) -> String {
      if let last = image.split(separator: "/").last, !last.isEmpty {
        return String(last)
      }
      return image
    }

    private func hostBridgeSummary(for proj: ProjectSettingsResponse?) -> String {
      let agent = proj?.settings.agent
      if (agent?.hostMCP ?? HostMCPSettings()).effectiveEnabled {
        return model.L("已开", "On")
      }
      let binaries = agent?.hostBinaries ?? []
      return binaries.isEmpty
        ? model.L("已关", "Off")
        : model.L("旧版 (\(binaries.count))", "Legacy (\(binaries.count))")
    }

    private func workspaceFlowCount(for ws: WorkspaceSummary) -> Int {
      let stdWs = URL(fileURLWithPath: ws.path).standardizedFileURL.path
      let records = model.liveFlowSnapshot.records
      let matchingActive = records.filter { rec in
        guard rec.isActive else { return false }
        if let recPath = rec.workspacePath, !recPath.isEmpty {
          return URL(fileURLWithPath: recPath).standardizedFileURL.path == stdWs
        }
        return rec.workspaceName == ws.name
      }
      if !matchingActive.isEmpty {
        return matchingActive.count
      }
      return records.filter { rec in
        if let recPath = rec.workspacePath, !recPath.isEmpty {
          return URL(fileURLWithPath: recPath).standardizedFileURL.path == stdWs
        }
        return rec.workspaceName == ws.name
      }.count
    }

    private func openLiveTraffic(for ws: WorkspaceSummary, profileName: String) {
      if let vm = model.runningVMs(forWorkspacePath: ws.path).first {
        model.inspectVMRouting(vm)
      } else {
        model.routingWorkspacePath = ws.path
        model.selectedRoutingProfile = profileName
        model.openRouting(.live)
      }
    }

    @MainActor
    private func buildAgentMenuEntries(
      for ws: WorkspaceSummary,
      currentAgentId: String
    ) -> [NativeMenuEntry] {
      model.orderedAgents.map { agent in
        let icon = AgentBrandIcon.nsImage(for: agent.id, size: 14)
        return .item(
          agent.name,
          checked: agent.id == currentAgentId,
          image: icon
        ) {
          saveDefaultAgent(agent.id, workspacePath: ws.path)
        }
      }
    }

    @MainActor
    private func buildProfileMenuEntries(
      for ws: WorkspaceSummary,
      currentProfile: String,
      agentId: String
    ) -> [NativeMenuEntry] {
      var list: [NativeMenuEntry] = []
      let profiles = model.profiles?.profiles ?? []
      if profiles.isEmpty {
        list.append(
          .item("default", checked: currentProfile == "default") {
            model.assignWorkspaceProfile(workspacePath: ws.path, profileName: "default")
          }
        )
      } else {
        for p in profiles {
          list.append(
            .item(p.name, checked: p.name == currentProfile) {
              model.assignWorkspaceProfile(workspacePath: ws.path, profileName: p.name)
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
            preselectedWorkspacePath: ws.path,
            suggestedAgentId: agentId
          )
        }
      )
      return list
    }

    private func saveDefaultAgent(_ agentId: String, workspacePath: String) {
      var settings = model.loadProject(for: workspacePath)?.settings ?? ProjectSettings()
      var agent = settings.agent ?? ProjectSettings.AgentSettings()
      let envLayers = (agent.configurations ?? []).filter { !model.interactiveAgentIDs.contains($0) }
      agent.configurations = envLayers + [agentId]
      settings.agent = agent
      model.saveProjectSettings(settings, workspacePath: workspacePath)
    }

    private func saveExecutionMode(_ mode: ExecutionMode, workspacePath: String) {
      var settings = model.loadProject(for: workspacePath)?.settings ?? ProjectSettings()
      var agent = settings.agent ?? ProjectSettings.AgentSettings()
      agent.executionMode = (mode == .vm) ? nil : mode
      settings.agent = agent
      model.saveProjectSettings(
        settings,
        workspacePath: workspacePath,
        toastMessage: mode == .local
          ? model.L("已切到本地极速模式", "Switched to Local Fast mode")
          : model.L("已切到完整 VM 模式", "Switched to Linux VM mode")
      )
    }

    private func saveLocalNetworkFence(_ mode: LocalNetworkFenceMode, workspacePath: String) {
      var settings = model.loadProject(for: workspacePath)?.settings ?? ProjectSettings()
      var agent = settings.agent ?? ProjectSettings.AgentSettings()
      agent.localNetworkFence = (mode == .proxyOnly) ? nil : mode
      settings.agent = agent
      model.saveProjectSettings(settings, workspacePath: workspacePath)
    }

    private func localFenceLabel(_ mode: LocalNetworkFenceMode) -> String {
      switch mode {
      case .strict: return model.L("标准", "Standard")
      case .proxyOnly: return model.L("极致", "Max")
      case .off: return model.L("无围栏", "Off")
      }
    }

    private func removeMount(_ mount: String, workspacePath: String) {
      var settings = model.loadProject(for: workspacePath)?.settings ?? ProjectSettings()
      var agent = settings.agent ?? ProjectSettings.AgentSettings()
      let remaining = (agent.additionalMounts ?? []).filter {
        $0.trimmingCharacters(in: .whitespacesAndNewlines) != mount
      }
      agent.additionalMounts = remaining.isEmpty ? nil : remaining
      settings.agent = agent
      model.saveProjectSettings(
        settings,
        workspacePath: workspacePath,
        toastMessage: model.L("已移除", "Folder removed")
      )
    }

    private func addMountFolder(workspacePath: String) async {
      guard let url = await UIWindow.pickFolder() else { return }
      let path = url.path
      var settings = model.loadProject(for: workspacePath)?.settings ?? ProjectSettings()
      var agent = settings.agent ?? ProjectSettings.AgentSettings()
      var current = (agent.additionalMounts ?? [])
        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        .filter { !$0.isEmpty }
      if !current.contains(path) {
        current.append(path)
      }
      agent.additionalMounts = current
      settings.agent = agent
      model.saveProjectSettings(
        settings,
        workspacePath: workspacePath,
        toastMessage: model.L("已挂载 \(url.lastPathComponent)", "Mounted \(url.lastPathComponent)")
      )
    }

    private func shortAgentLabel(for agentId: String) -> String {
      switch agentId {
      case "claude": return "Claude"
      case "codex": return "Codex"
      case "copilot": return "Copilot"
      case "agy": return "AGY"
      default: return KnownAgentDescriptor.descriptor(for: agentId).name
      }
    }

    private var overviewExitSummary: String {
      guard let proxy = model.proxyStatus, proxy.enabled, !proxy.nodes.isEmpty else {
        return "—"
      }
      let cc = model.personaDetection?.countryCode
        ?? model.proxyTestResult?.countryCode
        ?? proxy.cachedRouteCountryCode
        ?? CountryFlagHelper.inferCountryCode(from: proxy.landingProxy)
        ?? CountryFlagHelper.inferCountryCode(from: proxy.selectedNode)
      let hasLanding = !(proxy.landingProxy?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "").isEmpty
      let kindLabel: String? = {
        if let test = model.proxyTestResult, test.ok {
          if test.isMobile == true { return model.L("移动", "Mobile") }
          if test.isHosting == false && test.isProxy == false {
            return model.L("住宅", "Residential")
          }
          if test.isHosting == true { return model.L("机房", "Datacenter") }
        }
        return hasLanding ? model.L("落地", "Landing") : nil
      }()
      if let cc, !cc.isEmpty {
        if let kindLabel {
          return "\(cc.uppercased()) · \(kindLabel)"
        }
        return cc.uppercased()
      }
      if let node = proxy.selectedNode, !node.isEmpty {
        return node
      }
      return model.L("已连接", "Connected")
    }

    private var overviewShieldSummary: String {
      guard let test = model.proxyTestResult, test.ok,
        let ms = test.apiLatencyMs ?? test.httpLatencyMs ?? test.dnsLatencyMs
      else {
        return overviewExitSummary
      }
      return "\(overviewExitSummary) · \(ms) ms"
    }

    private var overviewSandboxSummary: String {
      let count = model.runningVMCount
      let memMB = model.vmSnapshot?.totalMemoryMB ?? 0
      if count > 0, memMB > 0 {
        if memMB >= 1024 {
          return String(format: "%d · %.2f GB", count, memMB / 1024.0)
        }
        return String(format: "%d · %.0f MB", count, memMB)
      }
      return "\(count)"
    }

    private var overviewUsageSummary: String {
      guard let totals = model.monitorData?.totals else { return "—" }
      let tok = formatTokens(totals.totalTokens)
      let cost = formatCost(totals.estimatedCostUSD)
      return "\(tok) · \(cost)"
    }

    private func formatTokens(_ count: Int) -> String {
      if count >= 1_000_000 {
        return String(format: "%.1fM", Double(count) / 1_000_000.0)
      }
      if count >= 1_000 {
        return String(format: "%.1fK", Double(count) / 1_000.0)
      }
      return "\(count)"
    }

    private func formatCost(_ usd: Double) -> String {
      if usd < 0.01 && usd > 0 {
        return "<$0.01"
      }
      return String(format: "$%.2f", usd)
    }
  }

  /// A row that leads somewhere else: the whole row is the button.
  private struct DialogLinkRow: View {
    let title: String
    var value = ""
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
      Button(action: action) {
        HStack(spacing: 8) {
          Text(title)
            .font(.ui(.body, .medium))
            .foregroundStyle(NativePalette.textPrimary)
          Spacer(minLength: 8)
          Text(value)
            .font(.ui(.body).monospacedDigit())
            .foregroundStyle(NativePalette.textSecondary)
            .truncationMode(.middle)
          PhosphorIcon(.caretRight, size: .xs)
            .foregroundStyle(NativePalette.iconMuted)
        }
        .lineLimit(1)
        .padding(.horizontal, NativeMetrics.rowPadH)
        .frame(minHeight: 36)
        .background(hovered ? NativePalette.surfaceSubtle : Color.clear)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .focusEffectDisabled()
      .animation(NativeMotion.hover, value: hovered)
      .onHover { hovered = $0 }
    }
  }
#endif
