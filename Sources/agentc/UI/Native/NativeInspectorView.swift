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
      .frame(width: 500, height: 512)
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
      case auto
      case workspace
      case overview
    }

    @Bindable var model: NativeAppModel
    var mode: Mode = .auto
    var onClose: (() -> Void)? = nil
    @State private var showAppearanceSheet = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var inspectedWorkspace: WorkspaceSummary? {
      if mode == .overview { return nil }
      if mode == .auto, model.route != .workspaces { return nil }
      guard let path = model.inspectedWorkspacePath, !path.isEmpty else {
        return nil
      }
      return model.workspaces?.workspaces.first(where: { $0.path == path })
    }

    private func closePanel() {
      if let onClose {
        onClose()
      } else {
        NativeMotion.run(NativeMotion.disclosure, reduceMotion: reduceMotion) {
          model.isInspectorPresented = false
        }
      }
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
          HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
              HStack(spacing: 7) {
                workspaceStatusDot(for: ws)
                Text(workspaceDisplayName(ws))
                  .font(.system(size: 14, weight: .semibold))
                  .foregroundStyle(NativePalette.textPrimary)
                  .lineLimit(1)
                  .truncationMode(.tail)
              }

              Text(model.shortenPath(ws.path))
                .font(.system(size: 11.5))
                .foregroundStyle(NativePalette.textSecondary)
                .lineLimit(1)
                .truncationMode(.middle)
            }
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)

            Button {
              closePanel()
            } label: {
              PhosphorIcon(.x, size: 13)
            }
            .buttonStyle(NativeIconButtonStyle())
            .keyboardShortcut(.cancelAction)
            .focusEffectDisabled()
          }
          .padding(.horizontal, 18)
          .frame(height: 56)
          .background(NativePalette.surface)
        }

        NativeUnderlineTabBar(
          selection: $model.inspectorTab,
          options: [
            .init(value: .config, title: model.L("概览", "Overview")),
            .init(
              value: .files,
              title: mounts.isEmpty
                ? model.L("挂载目录", "Mounts")
                : model.L("挂载目录 \(mounts.count)", "Mounts \(mounts.count)")
            ),
            .init(value: .json, title: "JSON"),
          ],
          horizontalPadding: 18,
          height: 34
        )
        .background(NativePalette.surface)

        ScrollView(.vertical) {
          VStack(alignment: .leading, spacing: 14) {
            switch model.inspectorTab {
            case .config:
              configTabContent(ws: ws, proj: proj)
            case .files:
              filesTabContent(ws: ws, mounts: mounts)
            case .json:
              jsonTabContent(ws: ws, proj: proj)
            }
          }
          .padding(16)
        }
        .scrollContentBackground(.hidden)
        .frame(maxHeight: .infinity)

        NativeDialogFooter(
          leading: {
            Button(model.L("改名与图标", "Appearance")) {
              showAppearanceSheet = true
            }
            .buttonStyle(NativeRowActionButtonStyle(subtle: true))

            Button(model.L("宿主机 MCP", "Host MCP")) {
              closePanel()
              model.openHostMCP(.overview, workspacePath: ws.path)
            }
            .buttonStyle(NativeRowActionButtonStyle(subtle: true))

            Button(model.L("更多设置…", "Settings…")) {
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
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(NativePalette.danger)
                .padding(.horizontal, 8)
                .frame(height: NativeMetrics.controlHeight)
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()

            Button(model.L("完成", "Done")) {
              closePanel()
            }
            .buttonStyle(NativePrimaryButtonStyle())
            .keyboardShortcut(.defaultAction)
          }
        )
      }
    }

    private func configTabContent(ws: WorkspaceSummary, proj: ProjectSettingsResponse?) -> some View {
      let agentId = resolvedAgentId(for: ws, proj: proj)
      let profileName = resolvedProfileName(for: ws, proj: proj)
      let fullImage = resolvedImageName(for: ws, proj: proj)
      let flowCount = workspaceFlowCount(for: ws)

      return VStack(alignment: .leading, spacing: 14) {
        NativeSection(model.L("运行配置", "Runtime")) {
          dialogKVRow(model.L("默认 AI", "Default AI")) {
            NativeMenuButton(
              compact: true,
              borderlessAtRest: true,
              dialogTitle: model.L("选择默认 AI", "Select Default AI"),
              entries: { buildAgentMenuEntries(for: ws, currentAgentId: agentId) }
            ) {
              HStack(spacing: 5) {
                AgentBrandBadge(agentId: agentId, size: 16)
                Text(shortAgentLabel(for: agentId))
                  .font(.system(size: 12, weight: .medium))
                  .foregroundStyle(NativePalette.textPrimary)
                  .lineLimit(1)
                PhosphorIcon(.caretDown, size: 9)
                  .foregroundStyle(NativePalette.textTertiary)
              }
            }
          }

          Divider()

          dialogKVRow(model.L("绑定账号", "Account")) {
            NativeMenuButton(
              compact: true,
              borderlessAtRest: true,
              dialogTitle: model.L("选择绑定账号", "Select Account"),
              entries: {
                buildProfileMenuEntries(
                  for: ws,
                  currentProfile: profileName,
                  agentId: agentId
                )
              }
            ) {
              HStack(spacing: 4) {
                Text(profileName)
                  .font(.system(size: 12, weight: .medium))
                  .foregroundStyle(NativePalette.textPrimary)
                  .lineLimit(1)
                  .truncationMode(.middle)
                PhosphorIcon(.caretDown, size: 9)
                  .foregroundStyle(NativePalette.textTertiary)
              }
            }
          }

          Divider()

          dialogKVRow(model.L("容器镜像", "Image")) {
            Text(compactImageLabel(fullImage))
              .font(.system(size: 12, weight: .medium))
              .monospacedDigit()
              .foregroundStyle(NativePalette.textSecondary)
              .lineLimit(1)
              .truncationMode(.middle)
              .help(fullImage)
          }

          Divider()

          dialogKVRow(model.L("命令授权", "Host Commands")) {
            dialogLinkButton(hostBridgeSummary(for: proj)) {
              closePanel()
              model.openProjectSettings(.tools, workspacePath: ws.path)
            }
          }
        }

        NativeSection(model.L("活动与目录", "Activity & Location")) {
          dialogKVRow(model.L("实时连接", "Live Traffic")) {
            dialogLinkButton(
              flowCount > 0 ? model.L("\(flowCount) 条 · 查看", "\(flowCount) · View") : model.L("查看流量", "View"),
              accent: flowCount > 0
            ) {
              closePanel()
              openLiveTraffic(for: ws, profileName: profileName)
            }
          }

          Divider()

          dialogKVRow(model.L("用量记录", "Usage")) {
            dialogLinkButton(model.L("查看统计", "View Usage")) {
              closePanel()
              model.monitorWorkspaceFilter = ws.path
              model.openMonitor(.usage)
              model.refreshMonitor()
            }
          }

          Divider()

          dialogKVRow(model.L("本地文件夹", "Folder")) {
            dialogLinkButton(model.L("在访达打开", "Open in Finder")) {
              model.revealPath(ws.path)
            }
          }
        }
      }
    }

    private func filesTabContent(ws: WorkspaceSummary, mounts: [String]) -> some View {
      VStack(alignment: .leading, spacing: 14) {
        NativeSection(
          model.L("额外挂载目录", "Extra Mounted Folders"),
          headerTrailing: {
            Button {
              Task { await addMountFolder(workspacePath: ws.path) }
            } label: {
              HStack(spacing: 4) {
                PhosphorIcon(.plus, size: 11.5)
                Text(model.L("添加目录", "Add Folder"))
              }
            }
            .buttonStyle(NativeRowActionButtonStyle(subtle: true))
          }
        ) {
          if mounts.isEmpty {
            NativeEmptyCardRow(text: model.L("仅访问当前项目目录，尚未挂载额外文件夹", "No extra folders mounted"))
          } else {
            ForEach(Array(mounts.enumerated()), id: \.element) { idx, mount in
              if idx > 0 {
                Divider()
              }
              HStack(spacing: 8) {
                Text(model.shortenPath(mount))
                  .font(.system(size: 11.5, design: .monospaced))
                  .foregroundStyle(NativePalette.textPrimary)
                  .lineLimit(1)
                  .truncationMode(.middle)
                  .help(mount)

                Spacer(minLength: 6)

                Button {
                  removeMount(mount, workspacePath: ws.path)
                } label: {
                  Text(model.L("移除", "Remove"))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(NativePalette.danger)
                    .padding(.horizontal, 6)
                    .frame(height: 22)
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
              }
              .padding(.horizontal, NativeMetrics.rowPadH)
              .frame(minHeight: 38)
            }
          }
        }

        NativeSection(model.L("高级路径", "Advanced")) {
          dialogKVRow(model.L("隐藏路径与环境变量", "Hidden Paths & Env")) {
            dialogLinkButton(model.L("前往配置", "Configure")) {
              closePanel()
              model.openProjectSettings(.files, workspacePath: ws.path)
            }
          }
        }
      }
    }

    private func jsonTabContent(ws: WorkspaceSummary, proj: ProjectSettingsResponse?) -> some View {
      let rawJSON = proj?.rawJSON ?? "{}"

      return NativeSection(
        model.L("配置文件", "Configuration"),
        headerTrailing: {
          HStack(spacing: 6) {
            Button {
              model.copyText(rawJSON, toastMessage: model.L("已复制 JSON", "Copied JSON"))
            } label: {
              HStack(spacing: 4) {
                PhosphorIcon(.copy, size: 11.5)
                Text(model.L("复制", "Copy"))
              }
            }
            .buttonStyle(NativeRowActionButtonStyle(subtle: true))

            Button(model.L("编辑", "Edit")) {
              closePanel()
              model.openProjectSettings(.json, workspacePath: ws.path)
            }
            .buttonStyle(NativeRowActionButtonStyle(subtle: true))
          }
        }
      ) {
        ScrollView(.horizontal) {
          Text(rawJSON)
            .font(.system(size: 11, design: .monospaced))
            .foregroundStyle(NativePalette.textPrimary)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
        }
        .background(NativePalette.surfaceCode)
      }
    }

    // MARK: - Overview Mode

    private var overviewInspector: some View {
      let proxyActive = (model.proxyStatus?.enabled == true) && !(model.proxyStatus?.nodes.isEmpty ?? true)
      let exitSummary = overviewExitSummary
      let latencyText = overviewLatencyText
      let sandboxSummary = overviewSandboxSummary
      let activeFlows = model.liveFlowSnapshot.activeCount
      let usageSummary = overviewUsageSummary

      return VStack(spacing: 0) {
        NativeDialogHeader(
          model.L("运行概览", "Overview"),
          subtitle: model.L("防封网络与沙箱状态", "Shield & sandbox status"),
          onClose: { closePanel() }
        )

        VStack(alignment: .leading, spacing: 14) {
          NativeSection(
            model.L("防封网络", "Shield Network"),
            headerTrailing: {
              dialogSubtleSectionLink(model.L("管理", "Manage")) {
                closePanel()
                model.route = .proxy
              }
            }
          ) {
            dialogKVRow(model.L("状态", "Status")) {
              HStack(spacing: 6) {
                if proxyActive {
                  Circle()
                    .fill(NativePalette.success)
                    .frame(width: 6, height: 6)
                } else {
                  Circle()
                    .strokeBorder(NativePalette.textTertiary, lineWidth: 1.25)
                    .frame(width: 6, height: 6)
                }
                Text(proxyActive ? model.L("保护中", "Active") : model.L("未开启", "Off"))
                  .font(.system(size: 12.5, weight: .medium))
                  .foregroundStyle(NativePalette.textPrimary)
              }
            }

            Divider()

            dialogKVRow(model.L("出口", "Exit")) {
              Text(exitSummary)
                .font(.system(size: 12.5, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(exitSummary == "—" ? NativePalette.textTertiary : NativePalette.textPrimary)
                .lineLimit(1)
                .truncationMode(.tail)
            }

            Divider()

            dialogKVRow(model.L("延迟", "Latency")) {
              Text(latencyText)
                .font(.system(size: 12.5, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(latencyText == "—" ? NativePalette.textTertiary : NativePalette.textPrimary)
            }
          }

          NativeSection(model.L("运行与用量", "Runtime & Usage")) {
            dialogKVRow(model.L("运行沙箱", "Sandboxes")) {
              dialogLinkButton(sandboxSummary) {
                closePanel()
                model.route = .sandboxes
              }
            }

            Divider()

            dialogKVRow(model.L("活跃连接", "Active Flows")) {
              dialogLinkButton("\(activeFlows)", accent: activeFlows > 0) {
                closePanel()
                model.openRouting(.live)
              }
            }

            Divider()

            dialogKVRow(model.L("近 24 小时用量", "24h Usage")) {
              dialogLinkButton(usageSummary, muted: usageSummary == "—") {
                closePanel()
                model.openMonitor(.usage)
                model.refreshMonitor()
              }
            }
          }
        }
        .padding(16)

        NativeDialogFooter {
          Button(model.L("完成", "Done")) {
            closePanel()
          }
          .buttonStyle(NativePrimaryButtonStyle())
          .keyboardShortcut(.defaultAction)
        }
      }
    }

    // MARK: - Helpers

    private func dialogKVRow<Value: View>(
      _ key: String,
      @ViewBuilder value: () -> Value
    ) -> some View {
      HStack(alignment: .center, spacing: 10) {
        Text(key)
          .font(.system(size: 12.5, weight: .medium))
          .foregroundStyle(NativePalette.textPrimary)
          .lineLimit(1)
        Spacer(minLength: 8)
        value()
      }
      .padding(.horizontal, NativeMetrics.rowPadH)
      .frame(minHeight: 37)
    }

    private func dialogLinkButton(
      _ label: String,
      accent: Bool = false,
      muted: Bool = false,
      action: @escaping () -> Void
    ) -> some View {
      Button(action: action) {
        HStack(spacing: 4) {
          Text(label)
            .font(.system(size: 12.5, weight: .medium))
            .monospacedDigit()
            .foregroundStyle(
              accent
                ? NativePalette.accent
                : (muted ? NativePalette.textTertiary : NativePalette.textPrimary)
            )
            .lineLimit(1)
          PhosphorIcon(.caretRight, size: 10)
            .foregroundStyle(NativePalette.textTertiary)
        }
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .focusEffectDisabled()
    }

    private func dialogSubtleSectionLink(
      _ label: String,
      action: @escaping () -> Void
    ) -> some View {
      Button(action: action) {
        HStack(spacing: 3) {
          Text(label)
            .font(.system(size: 11.5, weight: .regular))
            .foregroundStyle(NativePalette.textSecondary)
            .lineLimit(1)
          PhosphorIcon(.caretRight, size: 9.5)
            .foregroundStyle(NativePalette.textTertiary)
        }
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .focusEffectDisabled()
    }

    @ViewBuilder
    private func workspaceStatusDot(for ws: WorkspaceSummary) -> some View {
      if model.staleProfileChangedVM(forWorkspacePath: ws.path) != nil {
        Circle()
          .fill(NativePalette.warning)
          .frame(width: 6, height: 6)
      } else if !model.runningVMs(forWorkspacePath: ws.path).isEmpty
        || model.runningWorkspaceSet.contains(ws.path)
      {
        Circle()
          .fill(NativePalette.success)
          .frame(width: 6, height: 6)
      } else {
        Circle()
          .strokeBorder(NativePalette.textTertiary, lineWidth: 1.25)
          .frame(width: 6, height: 6)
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
      let allowRequests = agent?.allowHostCommandRequests ?? true
      let binaries = agent?.hostBinaries ?? []
      if !allowRequests && binaries.isEmpty {
        return model.L("关闭", "Off")
      }
      if !binaries.isEmpty {
        let names = binaries.prefix(2).map {
          URL(fileURLWithPath: $0.containerPath).lastPathComponent
        }
        let suffix = binaries.count > 2 ? " +\(binaries.count - 2)" : ""
        return model.L(
          "允许 \(names.joined(separator: ", "))\(suffix)",
          "Allow \(names.joined(separator: ", "))\(suffix)"
        )
      }
      switch agent?.hostCommandApprovalPolicy {
      case "always":
        return model.L("始终允许", "Always Allow")
      case "session":
        return model.L("按会话允许", "Per Session")
      case "once":
        return model.L("单次允许", "Allow Once")
      case "deny":
        return model.L("拒绝", "Deny")
      default:
        return model.L("逐次确认", "Ask Each Time")
      }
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
          model.L("＋ 新建独立账号并绑定…", "+ New Isolated Account…"),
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
        toastMessage: model.L("已移除挂载目录", "Removed mounted folder")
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

    private var overviewLatencyText: String {
      guard let test = model.proxyTestResult, test.ok,
        let ms = test.apiLatencyMs ?? test.httpLatencyMs ?? test.dnsLatencyMs
      else {
        return "—"
      }
      return "\(ms) ms"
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
        return String(format: "%.1fk", Double(count) / 1_000.0)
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
#endif
