#if os(macOS) && canImport(SwiftUI) && canImport(AppKit)
  import AgentIsolation
  import AppKit
  import SwiftUI

  // MARK: - Top-Level Sidebar Workbench

  struct NativeHostMCPWorkbenchView: View {
    @Bindable var model: NativeAppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var availableWorkspaces: [WorkspaceSummary] {
      model.workspaces?.workspaces ?? []
    }

    private var hasActiveWorkspace: Bool {
      !model.activeWorkspacePath.isEmpty && !availableWorkspaces.isEmpty
    }

    private var isHostMCPEnabled: Bool {
      model.project?.settings.agent?.hostMCP?.effectiveEnabled ?? true
    }

    private var workspaceBinding: Binding<String> {
      Binding(
        get: { model.activeWorkspacePath },
        set: { newPath in
          guard !newPath.isEmpty, newPath != model.activeWorkspacePath else { return }
          model.selectWorkspace(path: newPath)
        }
      )
    }

    private var workspaceOptions: [NativeDropdown<String>.Option] {
      availableWorkspaces.map { ws in
        let custom = ws.customName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return .init(value: ws.path, title: custom.isEmpty ? ws.name : custom)
      }
    }

    var body: some View {
      ZStack(alignment: .top) {
        NativePalette.canvas
          .ignoresSafeArea()

        ScrollView(.vertical) {
          VStack(alignment: .leading, spacing: NativeMetrics.sectionSpacing) {
            headerBar

            NativeUnderlineTabBar(
              selection: $model.hostMCPTab,
              options: [
                .init(value: .overview, title: model.L("基础设置", "Overview")),
                .init(value: .extensions, title: model.L("扩展与命令", "Extensions")),
                .init(value: .traces, title: model.L("调用记录", "Activity")),
              ],
              horizontalPadding: 0
            )

            Group {
              switch model.hostMCPTab {
              case .overview:
                if hasActiveWorkspace {
                  HostMCPConfigWorkbench(model: model, mode: .overview)
                } else {
                  emptyWorkspaceCard
                }
              case .extensions:
                if hasActiveWorkspace {
                  HostMCPConfigWorkbench(model: model, mode: .extensions)
                } else {
                  emptyWorkspaceCard
                }
              case .traces:
                NativeHostMCPTracesView(model: model, showConfigureShortcut: false)
              }
            }
            .id(model.hostMCPTab)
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
          value: model.hostMCPTab
        )
      }
      .onAppear {
        if model.project == nil, !model.activeWorkspacePath.isEmpty {
          model.reloadActiveProject()
        }
      }
    }

    private var headerBar: some View {
      HStack(alignment: .center, spacing: 10) {
        HStack(spacing: 8) {
          Text(model.L("宿主机 MCP", "Host MCP"))
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(NativePalette.textPrimary)

          if hasActiveWorkspace {
            HStack(spacing: 5) {
              NativeStatusDot(
                color: isHostMCPEnabled ? NativePalette.success : NativePalette.textTertiary,
                size: 6
              )
              Text(
                isHostMCPEnabled
                  ? model.L("已开启", "On")
                  : model.L("已关闭", "Off")
              )
              .font(.system(size: 12, weight: .medium))
              .foregroundStyle(
                isHostMCPEnabled ? NativePalette.textSecondary : NativePalette.textTertiary
              )
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(NativePalette.surfaceSubtle, in: Capsule())
          }
        }

        Spacer(minLength: 8)

        if !availableWorkspaces.isEmpty {
          NativeDropdown(
            selection: workspaceBinding,
            options: workspaceOptions,
            leadingIcon: "folder",
            dialogTitle: model.L("切换项目", "Switch Project")
          )
          .frame(width: 196)
        }
      }
      .frame(height: 54)
    }

    private var emptyWorkspaceCard: some View {
      NativeSection {
        NativeEmptyState(
          icon: "folder.badge.plus",
          title: model.L("先选择一个项目", "Select a Workspace"),
          subtitle: model.L(
            "本机能力开关按项目保存。添加一个项目后即可管理允许 AI 使用的 Mac 工具。",
            "Host MCP settings are saved per project. Add a workspace to manage which Mac tools agents can use."
          ),
          primaryTitle: model.L("添加项目…", "Add Workspace…"),
          primaryAction: {
            Task { await model.pickAndAddWorkspace() }
          }
        )
      }
    }
  }

  // MARK: - Compact Summary Card for Project Settings Sheet

  struct HostMCPSummaryCard: View {
    @Bindable var model: NativeAppModel
    var onOpenWorkbench: () -> Void

    private var mcp: HostMCPSettings {
      model.project?.settings.agent?.hostMCP ?? HostMCPSettings()
    }

    private var isEnabled: Bool { mcp.effectiveEnabled }

    private var summaryLine: String {
      guard isEnabled else {
        return model.L("已关闭，沙箱 AI 不会接入本机工具", "Off. Sandboxed agents cannot call Mac tools.")
      }
      let packCount = mcp.effectivePacks.count
      let cmdCount = mcp.effectiveAllowRunCommand ? mcp.effectiveAllowedCommands.count : 0
      let extCount = mcp.effectiveExternalServers.count + mcp.effectiveCustomTools.count
      if extCount > 0 {
        return model.L(
          "已开启 · \(packCount) 项能力 · \(cmdCount) 个命令 · \(extCount) 项扩展",
          "On · \(packCount) capabilities · \(cmdCount) commands · \(extCount) extensions"
        )
      }
      return model.L(
        "已开启 · \(packCount) 项基础能力 · \(cmdCount) 个白名单命令",
        "On · \(packCount) capabilities · \(cmdCount) allowed commands"
      )
    }

    var body: some View {
      NativeSection(model.L("宿主机 MCP", "Host MCP")) {
        HStack(spacing: 12) {
          PhosphorIcon(.linkSimple, size: 14)
            .foregroundStyle(isEnabled ? NativePalette.accent : NativePalette.textTertiary)
            .frame(width: 26, height: 26)
            .background(
              isEnabled ? NativePalette.accentSubtle : NativePalette.surfaceSubtle,
              in: RoundedRectangle(cornerRadius: NativeMetrics.badgeRadius)
            )

          VStack(alignment: .leading, spacing: 2) {
            Text(model.L("本机能力与扩展", "Mac Tools & Extensions"))
              .font(.callout.weight(.medium))
              .foregroundStyle(NativePalette.textPrimary)
            Text(summaryLine)
              .font(.caption)
              .foregroundStyle(NativePalette.textSecondary)
          }

          Spacer(minLength: 8)

          Button {
            onOpenWorkbench()
          } label: {
            Text(model.L("管理配置", "Manage"))
          }
          .buttonStyle(NativeSecondaryButtonStyle(compact: true))
        }
        .padding(.horizontal, NativeMetrics.rowPadH)
        .padding(.vertical, 10)
      }
    }
  }

  // MARK: - Unified Config Workbench (Overview + Extensions)

  private struct HostMCPConfigWorkbench: View {
    enum Mode {
      case overview
      case extensions
    }

    @Bindable var model: NativeAppModel
    let mode: Mode

    @State private var hostMCPEnabled: Bool = true
    @State private var hostMCPPacks: Set<HostMCPPack> = Set(HostMCPPack.allCases)
    @State private var hostMCPAutoApproveReadOnly: Bool = true
    @State private var hostMCPWriteApprovalPolicy: String = "ask"
    @State private var hostMCPAllowRunCommand: Bool = true
    @State private var hostMCPAllowedCommands: [String] = HostMCPCommandPolicy.defaultAllowedCommands
    @State private var newAllowedCommandDraft: String = ""
    @State private var showSuggestedCommands: Bool = false
    @State private var hostMCPExternalServers: [HostMCPExternalServer] = []
    @State private var hostMCPCustomTools: [HostMCPCustomTool] = []
    @State private var showAddExternalMCPSheet = false
    @State private var showAddCustomToolSheet = false
    @State private var permissionReport: HostMCPPermissionReport? = nil
    @State private var isCheckingPermissions = false
    @State private var isRequestingXcodeApproval = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private enum CommandDraftValidation: Equatable {
      case empty
      case valid(String)
      case invalid(String)
    }

    private var currentSettings: ProjectSettings {
      model.project?.settings ?? ProjectSettings()
    }

    private var commandDraftValidation: CommandDraftValidation {
      let trimmed = newAllowedCommandDraft.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !trimmed.isEmpty else { return .empty }
      do {
        let valid = try HostMCPCommandPolicy.validateExecutableName(trimmed)
        if hostMCPAllowedCommands.contains(valid) {
          return .invalid(model.L("「\(valid)」已在白名单里", "'\(valid)' is already allowed."))
        }
        return .valid(valid)
      } catch let error as HostMCPCommandPolicyError {
        switch error {
        case .forbiddenExecutable(let name):
          return .invalid(
            model.L(
              "不支持放行「\(name)」，Shell 与脚本解释器默认拦截",
              "'\(name)' is blocked. Shells and script interpreters cannot be allowlisted."
            )
          )
        case .invalidName:
          return .invalid(
            model.L(
              "请只填命令名本身，不要包含路径或空格",
              "Enter a plain command name without paths or spaces."
            )
          )
        }
      } catch {
        return .invalid(error.localizedDescription)
      }
    }

    private var canAddAllowedCommand: Bool {
      if case .valid = commandDraftValidation { return true }
      return false
    }

    private var availableSuggestedCommands: [String] {
      let existing = Set(hostMCPAllowedCommands)
      return HostMCPCommandPolicy.suggestedExtraCommands.filter { !existing.contains($0) }
    }

    private var isDefaultAllowedCommands: Bool {
      hostMCPAllowedCommands == HostMCPCommandPolicy.defaultAllowedCommands
    }

    private var isTerminalBrowserPresetEnabled: Bool {
      hostMCPCustomTools.contains { $0.group == HostMCPExtensionPresetCatalog.terminalBrowserGroup }
    }

    private var isChromeDevToolsPresetEnabled: Bool {
      hostMCPExternalServers.contains { $0.name == "chrome_devtools" }
    }

    private var isXcodeIDEPresetEnabled: Bool {
      hostMCPExternalServers.contains { $0.name == "xcode_ide" }
    }

    private var activeSummaryText: String {
      let cmdCount = hostMCPAllowRunCommand ? hostMCPAllowedCommands.count : 0
      return model.L(
        "\(hostMCPPacks.count) 项基础能力 · \(cmdCount) 个放行命令",
        "\(hostMCPPacks.count) capabilities · \(cmdCount) commands"
      )
    }

    var body: some View {
      VStack(alignment: .leading, spacing: NativeMetrics.sectionSpacing) {
        switch mode {
        case .overview:
          overviewContent
        case .extensions:
          extensionsContent
        }
      }
      .onAppear {
        loadFromModel()
        refreshPermissions()
      }
      .onChange(of: model.project?.workspacePath) { _, _ in
        newAllowedCommandDraft = ""
        loadFromModel()
        refreshPermissions()
      }
      .onChange(of: model.project?.settings.agent?.hostMCP) { _, _ in
        loadFromModel()
        refreshPermissions()
      }
      .sheet(isPresented: $showAddExternalMCPSheet) {
        AddExternalMCPServerSheet(
          model: model,
          existingNames: Set(hostMCPExternalServers.map(\.name)),
          onCancel: { showAddExternalMCPSheet = false },
          onSave: { server in
            hostMCPExternalServers.append(server)
            showAddExternalMCPSheet = false
            persistHostMCP(
              toast: model.L("已添加外部 MCP：\(server.name)", "Added MCP: \(server.name)")
            )
          }
        )
      }
      .sheet(isPresented: $showAddCustomToolSheet) {
        AddCustomMCPToolSheet(
          model: model,
          existingNames: Set(hostMCPCustomTools.map(\.name)),
          onCancel: { showAddCustomToolSheet = false },
          onSave: { tool in
            hostMCPCustomTools.append(tool)
            showAddCustomToolSheet = false
            persistHostMCP(
              toast: model.L("已添加自定义命令：\(tool.name)", "Added tool: \(tool.name)")
            )
          }
        )
      }
    }

    // MARK: - Tab 1: Overview (3-second comprehension)

    @ViewBuilder
    private var overviewContent: some View {
      // 1. Plain-language intro + master switch
      NativeSection {
        HStack(alignment: .center, spacing: 14) {
          PhosphorIcon(.linkSimple, size: 16)
            .foregroundStyle(hostMCPEnabled ? NativePalette.accent : NativePalette.textTertiary)
            .frame(width: 34, height: 34)
            .background(
              hostMCPEnabled ? NativePalette.accentSubtle : NativePalette.surfaceSubtle,
              in: RoundedRectangle(cornerRadius: 8)
            )

          VStack(alignment: .leading, spacing: 3) {
            Text(model.L("让沙箱里的 AI 安全借用 Mac 工具", "Let sandboxed AI use Mac tools safely"))
              .font(.system(size: 14, weight: .semibold))
              .foregroundStyle(NativePalette.textPrimary)
            Text(
              model.L(
                "代码留在隔离环境，只放行下方开启的本机能力，修改类操作默认弹窗确认。",
                "Code stays isolated. Only enabled Mac tools are exposed, and writes ask before running."
              )
            )
            .font(.system(size: 12))
            .foregroundStyle(NativePalette.textSecondary)
          }

          Spacer(minLength: 12)

          if hostMCPEnabled {
            Text(activeSummaryText)
              .font(.system(size: 11.5).monospacedDigit())
              .foregroundStyle(NativePalette.textTertiary)
          }

          Toggle(
            "",
            isOn: Binding(
              get: { hostMCPEnabled },
              set: {
                hostMCPEnabled = $0
                persistHostMCP(
                  toast: $0
                    ? model.L("已开启宿主机 MCP", "Enabled Host MCP")
                    : model.L("已关闭宿主机 MCP", "Disabled Host MCP")
                )
              }
            )
          )
          .toggleStyle(.switch)
          .labelsHidden()
        }
        .padding(.horizontal, NativeMetrics.rowPadH)
        .padding(.vertical, 14)
      }

      if hostMCPEnabled {
        // 2. Built-in capabilities as a clean 2x2 tile grid
        VStack(alignment: .leading, spacing: 8) {
          HStack {
            Text(model.L("常用能力", "Built-in Capabilities"))
              .font(.system(size: 12, weight: .medium))
              .foregroundStyle(NativePalette.textSecondary)
            Spacer()
            Text(model.L("已开 \(hostMCPPacks.count)/\(HostMCPPack.allCases.count)", "\(hostMCPPacks.count)/\(HostMCPPack.allCases.count) active"))
              .font(.system(size: 11.5).monospacedDigit())
              .foregroundStyle(NativePalette.textTertiary)
          }
          .padding(.horizontal, 2)

          LazyVGrid(
            columns: [
              GridItem(.flexible(), spacing: 10),
              GridItem(.flexible(), spacing: 10),
            ],
            spacing: 10
          ) {
            ForEach(HostMCPPack.allCases, id: \.rawValue) { pack in
              capabilityTile(pack)
            }
          }
        }

        // 3. Approval policy (2 compact rows)
        NativeSection(model.L("审批规则", "Approval")) {
          NativeSettingRow(
            model.L("查看类操作免确认", "Auto-allow read-only"),
            subtitle: model.L("查状态、看日志、截屏直接执行", "Status checks, logs, and screenshots run without prompts")
          ) {
            Toggle(
              "",
              isOn: Binding(
                get: { hostMCPAutoApproveReadOnly },
                set: {
                  hostMCPAutoApproveReadOnly = $0
                  persistHostMCP(
                    toast: $0
                      ? model.L("已开启查看类操作免确认", "Enabled read-only auto-allow")
                      : model.L("已改为所有操作均需确认", "All calls will now ask")
                  )
                }
              )
            )
            .toggleStyle(.switch)
            .labelsHidden()
          }

          Divider()

          NativeSettingRow(
            model.L("修改类操作", "Write & run actions"),
            subtitle: model.L("推送代码、装包、执行命令时的处理方式", "How pushes, installs, and commands are approved")
          ) {
            NativeSegmentedControl(
              selection: Binding(
                get: { hostMCPWriteApprovalPolicy },
                set: {
                  hostMCPWriteApprovalPolicy = $0
                  persistHostMCP(
                    toast: model.L("已更新审批规则", "Updated approval policy")
                  )
                }
              ),
              options: [
                .init(value: "ask", title: model.L("每次询问", "Ask")),
                .init(value: "session", title: model.L("本次会话", "Session")),
                .init(value: "always", title: model.L("总是允许", "Always")),
                .init(value: "deny", title: model.L("全部拒绝", "Deny")),
              ]
            )
          }
        }

        // 4. Host macOS TCC & Xcode authorization readiness checks
        permissionsReadinessSection
      }
    }

    private var permissionsReadinessSection: some View {
      NativeSection {
        VStack(alignment: .leading, spacing: 0) {
          HStack(alignment: .center, spacing: 8) {
            Text(model.L("本机授权与环境检查", "Host Permissions & Readiness"))
              .font(.system(size: 12.5, weight: .semibold))
              .foregroundStyle(NativePalette.textPrimary)

            if let report = permissionReport {
              let badgeColor: Color =
                report.hasErrors
                ? NativePalette.danger
                : (report.hasIssues ? NativePalette.warning : NativePalette.success)
              let badgeText: String =
                report.hasErrors
                ? model.L("需处理", "Action Needed")
                : (report.hasIssues ? model.L("有提醒", "Attention") : model.L("正常", "Ready"))
              HStack(spacing: 4) {
                NativeStatusDot(color: badgeColor, size: 6)
                Text(badgeText)
                  .font(.system(size: 11, weight: .medium))
                  .foregroundStyle(badgeColor)
              }
              .padding(.horizontal, 7)
              .padding(.vertical, 2)
              .background(badgeColor.opacity(0.10), in: Capsule())
            }

            Spacer(minLength: 8)

            Button {
              refreshPermissions()
            } label: {
              HStack(spacing: 4) {
                if isCheckingPermissions {
                  ProgressView()
                    .controlSize(.mini)
                } else {
                  Image(systemName: "arrow.clockwise")
                    .font(.system(size: 10.5, weight: .medium))
                }
                Text(model.L("重新检测", "Recheck"))
              }
            }
            .buttonStyle(NativeSecondaryButtonStyle(compact: true))
            .disabled(isCheckingPermissions)
          }
          .padding(.horizontal, NativeMetrics.rowPadH)
          .padding(.vertical, 10)

          if let report = permissionReport {
            ForEach(Array(report.items.enumerated()), id: \.element.id) { index, item in
              Divider()
              permissionItemRow(item)
            }
          } else {
            Divider()
            HStack(spacing: 8) {
              ProgressView()
                .controlSize(.small)
              Text(model.L("正在检测 macOS 文件夹权限与工具链状态…", "Checking macOS folder permissions and tooling…"))
                .font(.caption)
                .foregroundStyle(NativePalette.textSecondary)
            }
            .padding(.horizontal, NativeMetrics.rowPadH)
            .padding(.vertical, 12)
          }
        }
      }
    }

    private func permissionItemRow(_ item: HostPermissionCheckItem) -> some View {
      let dotColor: Color = {
        switch item.status {
        case .ok: return NativePalette.success
        case .warning: return NativePalette.warning
        case .error: return NativePalette.danger
        }
      }()

      return HStack(alignment: .top, spacing: 10) {
        NativeStatusDot(color: dotColor, size: 7)
          .padding(.top, 5)

        VStack(alignment: .leading, spacing: 3) {
          Text(model.L(item.titleZh, item.titleEn))
            .font(.system(size: 12.5, weight: .medium))
            .foregroundStyle(NativePalette.textPrimary)

          Text(model.L(item.detailZh, item.detailEn))
            .font(.system(size: 11.5))
            .foregroundStyle(NativePalette.textSecondary)
            .fixedSize(horizontal: false, vertical: true)

          if !item.actions.isEmpty {
            HStack(spacing: 6) {
              ForEach(Array(item.actions.enumerated()), id: \.offset) { _, action in
                permissionActionButton(action)
              }
            }
            .padding(.top, 4)
          }
        }
        Spacer(minLength: 0)
      }
      .padding(.horizontal, NativeMetrics.rowPadH)
      .padding(.vertical, 10)
    }

    @ViewBuilder
    private func permissionActionButton(_ action: HostPermissionCheckItem.Action) -> some View {
      switch action {
      case .openSystemSettings(let urlString, let labelZh, let labelEn):
        Button {
          if let url = URL(string: urlString) {
            NSWorkspace.shared.open(url)
          }
        } label: {
          HStack(spacing: 4) {
            Image(systemName: "gearshape")
              .font(.system(size: 10.5))
            Text(model.L(labelZh, labelEn))
          }
        }
        .buttonStyle(NativeSecondaryButtonStyle(compact: true))

      case .copyCommand(let command, let labelZh, let labelEn):
        Button {
          NSPasteboard.general.clearContents()
          NSPasteboard.general.setString(command, forType: .string)
          model.showToast(model.L("已复制命令", "Copied command"))
        } label: {
          HStack(spacing: 4) {
            Image(systemName: "doc.on.doc")
              .font(.system(size: 10.5))
            Text(model.L(labelZh, labelEn))
          }
        }
        .buttonStyle(NativeSecondaryButtonStyle(compact: true))

      case .requestFolderAccess(let path, let labelZh, let labelEn):
        Button {
          let granted = HostMCPPermissionChecker.requestFolderAccess(path: path)
          refreshPermissions()
          if granted {
            model.showToast(model.L("目录访问已放行", "Folder access granted"))
          } else {
            model.showToast(
              model.L("系统未放行，请点击「文件与文件夹」在系统设置中勾选", "Access not granted yet. Open Files & Folders in System Settings.")
            )
          }
        } label: {
          HStack(spacing: 4) {
            Image(systemName: "hand.raised")
              .font(.system(size: 10.5))
            Text(model.L(labelZh, labelEn))
          }
        }
        .buttonStyle(NativeSecondaryButtonStyle(compact: true))

      case .requestXcodeApproval(let wsPath, let labelZh, let labelEn):
        Button {
          guard !isRequestingXcodeApproval else { return }
          isRequestingXcodeApproval = true
          model.showToast(
            model.L("正在向 Xcode 发起审批请求，留意弹窗…", "Requesting Xcode approval — check for a system prompt…")
          )
          Task.detached(priority: .userInitiated) {
            let result = HostMCPPermissionChecker.requestXcodeMCPApproval(workspacePath: wsPath)
            await MainActor.run {
              self.isRequestingXcodeApproval = false
              self.refreshPermissions()
              switch result.outcome {
              case .approved:
                self.model.showToast(
                  self.model.L("Xcode 已批准 agentc", "Xcode approved agentc")
                )
              case .pending(_, let command):
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(command, forType: .string)
                self.model.showToast(
                  self.model.L("已生成待审批请求，批准命令已复制，在终端运行即可", "Pending request created; approve command copied to clipboard")
                )
              case .triggered:
                self.model.showToast(
                  self.model.L("已向 Xcode 发送审批请求，请在 Xcode 弹窗或终端中确认后点「重新检测」", "Approval request sent; confirm in Xcode or terminal, then click Recheck")
                )
              case .failed(let message):
                self.model.showToast(message, isError: true)
              }
            }
          }
        } label: {
          HStack(spacing: 4) {
            if isRequestingXcodeApproval {
              ProgressView()
                .controlSize(.mini)
            } else {
              Image(systemName: "checkmark.shield")
                .font(.system(size: 10.5))
            }
            Text(
              isRequestingXcodeApproval
                ? model.L("等待 Xcode 响应…", "Requesting…")
                : model.L(labelZh, labelEn)
            )
          }
        }
        .buttonStyle(NativeSecondaryButtonStyle(compact: true))
        .disabled(isRequestingXcodeApproval)
      }
    }

    private func refreshPermissions() {
      let wsPath = model.activeWorkspacePath
      guard !wsPath.isEmpty else {
        permissionReport = nil
        return
      }
      let currentMCP = buildHostMCPSettings() ?? HostMCPSettings()
      isCheckingPermissions = true
      Task.detached(priority: .userInitiated) {
        let report = HostMCPPermissionChecker.inspect(
          workspacePath: wsPath,
          settings: currentMCP,
          includeXcodeServerProbe: true
        )
        await MainActor.run {
          self.permissionReport = report
          self.isCheckingPermissions = false
        }
      }
    }

    private func capabilityTile(_ pack: HostMCPPack) -> some View {
      let meta = packMeta(pack)
      let isEnabled = hostMCPPacks.contains(pack)

      return HStack(alignment: .center, spacing: 12) {
        Image(systemName: meta.icon)
          .font(.system(size: 14, weight: .medium))
          .foregroundStyle(isEnabled ? NativePalette.accent : NativePalette.textTertiary)
          .frame(width: 28, height: 28)
          .background(
            isEnabled ? NativePalette.accentSubtle : NativePalette.surfaceSubtle,
            in: RoundedRectangle(cornerRadius: 6)
          )

        VStack(alignment: .leading, spacing: 2) {
          Text(meta.title)
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(NativePalette.textPrimary)
          Text(meta.subtitle)
            .font(.system(size: 11.5))
            .foregroundStyle(NativePalette.textSecondary)
            .lineLimit(1)
        }

        Spacer(minLength: 6)

        Toggle(
          "",
          isOn: Binding(
            get: { isEnabled },
            set: { enabled in
              setPack(pack, enabled: enabled)
            }
          )
        )
        .toggleStyle(.switch)
        .labelsHidden()
      }
      .padding(.horizontal, 14)
      .padding(.vertical, 12)
      .background(
        NativePalette.surface,
        in: RoundedRectangle(cornerRadius: NativeMetrics.cardRadius)
      )
      .overlay(
        RoundedRectangle(cornerRadius: NativeMetrics.cardRadius)
          .strokeBorder(
            isEnabled ? NativePalette.accent.opacity(0.28) : NativePalette.border,
            lineWidth: 1
          )
      )
      .contentShape(RoundedRectangle(cornerRadius: NativeMetrics.cardRadius))
      .onTapGesture {
        setPack(pack, enabled: !isEnabled)
      }
    }

    private func setPack(_ pack: HostMCPPack, enabled: Bool) {
      if enabled {
        hostMCPPacks.insert(pack)
      } else {
        hostMCPPacks.remove(pack)
      }
      let title = packMeta(pack).title
      persistHostMCP(
        toast: enabled
          ? model.L("已开启 \(title)", "Enabled \(title)")
          : model.L("已关闭 \(title)", "Disabled \(title)")
      )
    }

    private func packMeta(_ pack: HostMCPPack) -> (icon: String, title: String, subtitle: String) {
      switch pack {
      case .git:
        return (
          "arrow.triangle.branch",
          model.L("Git 与 PR", "Git & PRs"),
          model.L("推送、拉取与签名提交", "Push, pull, and signed commits")
        )
      case .xcode:
        return (
          "hammer",
          model.L("Xcode 与模拟器", "Xcode & Simulators"),
          model.L("构建项目、跑测试与截屏", "Builds, tests, and simulator shots")
        )
      case .device:
        return (
          "iphone",
          model.L("真机调试", "Physical Devices"),
          model.L("装包、启动、拉取文件与日志", "Install, launch, copy files, and logs")
        )
      case .browser:
        return (
          "safari",
          model.L("浏览器", "Browser"),
          model.L("打开网页、查标签与截屏", "Open URLs, list tabs, and capture")
        )
      }
    }

    // MARK: - Tab 2: Extensions & Commands (Merged & Quiet)

    @ViewBuilder
    private var extensionsContent: some View {
      if !hostMCPEnabled {
        NativeSection {
          HStack(spacing: 12) {
            Text(
              model.L(
                "宿主机 MCP 当前已关闭，请先在「基础设置」里开启总开关。",
                "Host MCP is off. Enable it in Overview to configure extensions."
              )
            )
            .font(.callout)
            .foregroundStyle(NativePalette.textSecondary)
            Spacer()
            Button(model.L("去开启", "Go to Overview")) {
              model.hostMCPTab = .overview
            }
            .buttonStyle(NativeSecondaryButtonStyle(compact: true))
          }
          .padding(.horizontal, NativeMetrics.rowPadH)
          .padding(.vertical, 12)
        }
      } else {
        // Card 1: Presets + Unified External/Custom Integrations
        NativeSection(model.L("插件与扩展", "Plugins & Extensions")) {
          // 3 compact 1-click presets in a single row grid
          VStack(alignment: .leading, spacing: 8) {
            Text(model.L("推荐扩展", "Recommended"))
              .font(.caption.weight(.medium))
              .foregroundStyle(NativePalette.textSecondary)

            LazyVGrid(
              columns: [
                GridItem(.flexible(), spacing: 8),
                GridItem(.flexible(), spacing: 8),
                GridItem(.flexible(), spacing: 8),
              ],
              spacing: 8
            ) {
              presetCard(
                icon: "rectangle.split.2x1",
                title: "terminal-browser",
                subtitle: model.L("终端分屏浏览器", "Split-pane browser"),
                isOn: Binding(
                  get: { isTerminalBrowserPresetEnabled },
                  set: { toggleTerminalBrowserPreset($0) }
                )
              )

              presetCard(
                icon: "globe",
                title: "Chrome DevTools",
                subtitle: model.L("网页控制台与网络", "Console & network"),
                isOn: Binding(
                  get: { isChromeDevToolsPresetEnabled },
                  set: {
                    toggleExternalServerPreset(
                      server: HostMCPExtensionPresetCatalog.chromeDevToolsServer(),
                      displayName: "Chrome DevTools",
                      enable: $0
                    )
                  }
                )
              )

              presetCard(
                icon: "hammer.circle",
                title: "Xcode IDE",
                subtitle: model.L("官方 Xcode MCP 桥", "Official Xcode bridge"),
                isOn: Binding(
                  get: { isXcodeIDEPresetEnabled },
                  set: {
                    toggleExternalServerPreset(
                      server: HostMCPExtensionPresetCatalog.xcodeIDEServer(),
                      displayName: "Xcode IDE",
                      enable: $0
                    )
                  }
                )
              )
            }
          }
          .padding(.horizontal, NativeMetrics.rowPadH)
          .padding(.vertical, 12)

          Divider()

          // Unified list of all configured external MCP servers + custom CLI tools
          unifiedCustomIntegrationsList
        }

        // Card 2: Allowlisted CLI Runner (run_command)
        runCommandAllowlistCard
      }
    }

    private func presetCard(
      icon: String,
      title: String,
      subtitle: String,
      isOn: Binding<Bool>
    ) -> some View {
      let active = isOn.wrappedValue
      return VStack(alignment: .leading, spacing: 8) {
        HStack {
          Image(systemName: icon)
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(active ? NativePalette.accent : NativePalette.textTertiary)
          Spacer()
          Toggle("", isOn: isOn)
            .toggleStyle(.switch)
            .controlSize(.mini)
            .labelsHidden()
        }

        VStack(alignment: .leading, spacing: 2) {
          Text(title)
            .font(.system(size: 12.5, weight: .medium))
            .foregroundStyle(NativePalette.textPrimary)
            .lineLimit(1)
          Text(subtitle)
            .font(.system(size: 11))
            .foregroundStyle(NativePalette.textSecondary)
            .lineLimit(1)
        }
      }
      .padding(10)
      .background(
        active ? NativePalette.accentSubtle.opacity(0.45) : NativePalette.surfaceSubtle,
        in: RoundedRectangle(cornerRadius: 7)
      )
      .overlay(
        RoundedRectangle(cornerRadius: 7)
          .strokeBorder(
            active ? NativePalette.accent.opacity(0.35) : NativePalette.border,
            lineWidth: 1
          )
      )
    }

    private var unifiedCustomIntegrationsList: some View {
      let totalCount = hostMCPExternalServers.count + hostMCPCustomTools.count
      return VStack(spacing: 0) {
        HStack(spacing: 8) {
          Text(model.L("已接入服务与工具", "Connected Services & Tools"))
            .font(.caption.weight(.medium))
            .foregroundStyle(NativePalette.textSecondary)
          if totalCount > 0 {
            Text("\(totalCount)")
              .font(.caption2.monospacedDigit())
              .foregroundStyle(NativePalette.textTertiary)
          }
          Spacer()

          Button {
            showAddExternalMCPSheet = true
          } label: {
            HStack(spacing: 4) {
              PhosphorIcon(.plus, size: 10)
              Text(model.L("外部 MCP", "External MCP"))
            }
          }
          .buttonStyle(NativeRowActionButtonStyle(subtle: true))

          Button {
            showAddCustomToolSheet = true
          } label: {
            HStack(spacing: 4) {
              PhosphorIcon(.plus, size: 10)
              Text(model.L("自定义命令", "Custom CLI"))
            }
          }
          .buttonStyle(NativeRowActionButtonStyle(subtle: true))
        }
        .padding(.horizontal, NativeMetrics.rowPadH)
        .padding(.top, 10)
        .padding(.bottom, totalCount == 0 ? 4 : 6)

        if totalCount == 0 {
          Text(
            model.L(
              "未添加额外扩展。点上方一键开关或右上角按钮即可接入其他本机 MCP 和命令。",
              "No extensions added yet. Enable a preset above or add a custom MCP or CLI."
            )
          )
          .font(.caption)
          .foregroundStyle(NativePalette.textTertiary)
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(.horizontal, NativeMetrics.rowPadH)
          .padding(.bottom, 12)
        } else {
          // External MCP Servers
          ForEach(Array(hostMCPExternalServers.enumerated()), id: \.offset) { idx, server in
            if idx > 0 {
              Divider().padding(.leading, NativeMetrics.rowPadH)
            }
            let preview = externalServerPreview(server)
            let isEnabled = server.effectiveEnabled
            HStack(spacing: 10) {
              VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                  Text(server.name)
                    .font(.caption.monospaced().weight(.semibold))
                    .foregroundStyle(isEnabled ? NativePalette.textPrimary : NativePalette.textTertiary)
                  NativeBadge(
                    text: server.transport == .stdio ? "MCP" : "HTTP",
                    color: NativePalette.accent
                  )
                }
                if !preview.isEmpty {
                  Text(preview)
                    .font(.caption2.monospaced())
                    .foregroundStyle(NativePalette.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                }
              }

              Spacer(minLength: 8)

              Toggle(
                "",
                isOn: Binding(
                  get: { isEnabled },
                  set: { enabled in
                    guard hostMCPExternalServers.indices.contains(idx) else { return }
                    hostMCPExternalServers[idx].enabled = enabled
                    persistHostMCP(
                      toast: enabled
                        ? model.L("已启用 \(server.name)", "Enabled \(server.name)")
                        : model.L("已暂停 \(server.name)", "Paused \(server.name)")
                    )
                  }
                )
              )
              .toggleStyle(.switch)
              .controlSize(.small)
              .labelsHidden()

              Button {
                guard hostMCPExternalServers.indices.contains(idx) else { return }
                let removed = hostMCPExternalServers.remove(at: idx)
                persistHostMCP(
                  toast: model.L("已移除 \(removed.name)", "Removed \(removed.name)")
                )
              } label: {
                PhosphorIcon(.trash, size: 12)
              }
              .buttonStyle(NativeRowActionButtonStyle(subtle: true))
              .help(model.L("移除", "Remove"))
            }
            .padding(.horizontal, NativeMetrics.rowPadH)
            .padding(.vertical, 8)
            .opacity(isEnabled ? 1.0 : 0.65)
          }

          // Custom CLI Tools
          ForEach(Array(hostMCPCustomTools.enumerated()), id: \.offset) { idx, tool in
            if idx > 0 || !hostMCPExternalServers.isEmpty {
              Divider().padding(.leading, NativeMetrics.rowPadH)
            }
            let preview = customToolPreview(tool)
            let isEnabled = tool.effectiveEnabled
            HStack(spacing: 10) {
              VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                  Text(tool.name)
                    .font(.caption.monospaced().weight(.semibold))
                    .foregroundStyle(isEnabled ? NativePalette.textPrimary : NativePalette.textTertiary)
                  NativeBadge(text: "CLI", color: NativePalette.enji)
                  if tool.effectiveGroup != "custom" {
                    Text(tool.effectiveGroup)
                      .font(.caption2)
                      .foregroundStyle(NativePalette.textTertiary)
                  }
                }
                if !preview.isEmpty {
                  Text(preview)
                    .font(.caption2.monospaced())
                    .foregroundStyle(NativePalette.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                }
              }

              Spacer(minLength: 8)

              Toggle(
                "",
                isOn: Binding(
                  get: { isEnabled },
                  set: { enabled in
                    guard hostMCPCustomTools.indices.contains(idx) else { return }
                    hostMCPCustomTools[idx].enabled = enabled
                    persistHostMCP(
                      toast: enabled
                        ? model.L("已启用 \(tool.name)", "Enabled \(tool.name)")
                        : model.L("已暂停 \(tool.name)", "Paused \(tool.name)")
                    )
                  }
                )
              )
              .toggleStyle(.switch)
              .controlSize(.small)
              .labelsHidden()

              Button {
                guard hostMCPCustomTools.indices.contains(idx) else { return }
                let removed = hostMCPCustomTools.remove(at: idx)
                persistHostMCP(
                  toast: model.L("已移除 \(removed.name)", "Removed \(removed.name)")
                )
              } label: {
                PhosphorIcon(.trash, size: 12)
              }
              .buttonStyle(NativeRowActionButtonStyle(subtle: true))
              .help(model.L("移除", "Remove"))
            }
            .padding(.horizontal, NativeMetrics.rowPadH)
            .padding(.vertical, 8)
            .opacity(isEnabled ? 1.0 : 0.65)
          }
        }
      }
    }

    // MARK: - Card 2: Allowlisted CLI Runner (run_command)

    private var runCommandAllowlistCard: some View {
      NativeSection(model.L("命令行白名单", "Command Allowlist")) {
        HStack(spacing: 12) {
          VStack(alignment: .leading, spacing: 2) {
            Text(model.L("允许直接调用白名单命令", "Allow listed CLI commands"))
              .font(.callout.weight(.medium))
              .foregroundStyle(NativePalette.textPrimary)
            Text(
              model.L(
                "按子命令单独确认，自动拦截 bash、python 等脚本解释器。",
                "Approved per subcommand. Shells and script interpreters are blocked."
              )
            )
            .font(.caption)
            .foregroundStyle(NativePalette.textSecondary)
          }

          Spacer(minLength: 8)

          Toggle(
            "",
            isOn: Binding(
              get: { hostMCPAllowRunCommand },
              set: {
                hostMCPAllowRunCommand = $0
                persistHostMCP(
                  toast: $0
                    ? model.L("已开启命令行白名单", "Enabled command allowlist")
                    : model.L("已关闭命令行白名单", "Disabled command allowlist")
                )
              }
            )
          )
          .toggleStyle(.switch)
          .labelsHidden()
        }
        .padding(.horizontal, NativeMetrics.rowPadH)
        .padding(.vertical, 10)

        if hostMCPAllowRunCommand {
          Divider()

          VStack(alignment: .leading, spacing: 10) {
            if hostMCPAllowedCommands.isEmpty {
              Text(model.L("白名单为空，所有命令都会被拒绝。", "Allowlist is empty. All commands are blocked."))
                .font(.caption)
                .foregroundStyle(NativePalette.textTertiary)
            } else {
              FlowTokenWrap(spacing: 6) {
                ForEach(hostMCPAllowedCommands, id: \.self) { cmd in
                  allowedCommandChip(cmd)
                }
              }
              .frame(maxWidth: .infinity, alignment: .leading)
            }

            VStack(alignment: .leading, spacing: 5) {
              HStack(spacing: 8) {
                NativeTextField(
                  model.L("输入命令名，如 flutter、pod…", "Add command, e.g. flutter, pod…"),
                  text: $newAllowedCommandDraft,
                  monospaced: true
                ) {
                  commitNewAllowedCommand()
                }

                Button(model.L("添加", "Add")) {
                  commitNewAllowedCommand()
                }
                .buttonStyle(NativeSecondaryButtonStyle(compact: true))
                .disabled(!canAddAllowedCommand)
              }

              if case .invalid(let message) = commandDraftValidation {
                HStack(alignment: .top, spacing: 5) {
                  PhosphorIcon(.warning, size: 11)
                    .foregroundStyle(NativePalette.danger)
                    .padding(.top, 1.5)
                  Text(message)
                    .font(.caption)
                    .foregroundStyle(NativePalette.danger)
                }
              }
            }

            HStack(spacing: 10) {
              if !availableSuggestedCommands.isEmpty {
                Button {
                  withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
                    showSuggestedCommands.toggle()
                  }
                } label: {
                  HStack(spacing: 4) {
                    Text(
                      model.L(
                        "常用工具 (\(availableSuggestedCommands.count))",
                        "Suggestions (\(availableSuggestedCommands.count))"
                      )
                    )
                    Image(systemName: showSuggestedCommands ? "chevron.up" : "chevron.down")
                      .font(.system(size: 9.5, weight: .semibold))
                  }
                }
                .buttonStyle(NativeRowActionButtonStyle(subtle: true))
              }

              Spacer()

              if !isDefaultAllowedCommands {
                Button(model.L("恢复默认", "Reset Defaults")) {
                  resetAllowedCommandsToDefaults()
                }
                .buttonStyle(NativeRowActionButtonStyle(subtle: true))
              }
            }

            if showSuggestedCommands && !availableSuggestedCommands.isEmpty {
              FlowTokenWrap(spacing: 6) {
                ForEach(availableSuggestedCommands, id: \.self) { cmd in
                  suggestedCommandChip(cmd)
                }
              }
              .frame(maxWidth: .infinity, alignment: .leading)
            }
          }
          .padding(.horizontal, NativeMetrics.rowPadH)
          .padding(.vertical, 12)
        }
      }
    }

    private func allowedCommandChip(_ command: String) -> some View {
      HStack(spacing: 5) {
        Text(command)
          .font(.system(size: 11.5, weight: .medium, design: .monospaced))
          .foregroundStyle(NativePalette.textPrimary)
          .lineLimit(1)

        Button {
          removeAllowedCommand(command)
        } label: {
          PhosphorIcon(.x, size: 9)
            .foregroundStyle(NativePalette.textTertiary)
            .frame(width: 14, height: 14)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(model.L("移出白名单", "Remove"))
      }
      .padding(.leading, 8)
      .padding(.trailing, 5)
      .padding(.vertical, 4)
      .background(
        NativePalette.surfaceSubtle,
        in: RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
      )
      .overlay(
        RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
          .strokeBorder(NativePalette.border, lineWidth: 1)
      )
    }

    private func suggestedCommandChip(_ command: String) -> some View {
      Button {
        addAllowedCommand(command)
      } label: {
        HStack(spacing: 4) {
          PhosphorIcon(.plus, size: 9)
            .foregroundStyle(NativePalette.textSecondary)
          Text(command)
            .font(.system(size: 11, design: .monospaced))
            .foregroundStyle(NativePalette.textSecondary)
            .lineLimit(1)
        }
        .padding(.horizontal, 7.5)
        .padding(.vertical, 3.5)
        .background(
          NativePalette.surface,
          in: RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
        )
        .overlay(
          RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
            .strokeBorder(NativePalette.border, lineWidth: 1)
        )
      }
      .buttonStyle(NativeScalePressButtonStyle())
      .focusEffectDisabled()
    }

    // MARK: - Actions & Persistence

    private func commitNewAllowedCommand() {
      guard case .valid(let valid) = commandDraftValidation else { return }
      newAllowedCommandDraft = ""
      addAllowedCommand(valid)
    }

    private func addAllowedCommand(_ raw: String) {
      guard let valid = try? HostMCPCommandPolicy.validateExecutableName(raw),
        !hostMCPAllowedCommands.contains(valid)
      else { return }
      NativeMotion.run(NativeMotion.selection, reduceMotion: reduceMotion) {
        hostMCPAllowedCommands.append(valid)
      }
      persistHostMCP(toast: model.L("已放行 \(valid)", "Allowed \(valid)"))
    }

    private func removeAllowedCommand(_ command: String) {
      guard hostMCPAllowedCommands.contains(command) else { return }
      NativeMotion.run(NativeMotion.selection, reduceMotion: reduceMotion) {
        hostMCPAllowedCommands.removeAll { $0 == command }
      }
      persistHostMCP(toast: model.L("已移出 \(command)", "Removed \(command)"))
    }

    private func resetAllowedCommandsToDefaults() {
      guard !isDefaultAllowedCommands else { return }
      NativeMotion.run(NativeMotion.selection, reduceMotion: reduceMotion) {
        hostMCPAllowedCommands = HostMCPCommandPolicy.defaultAllowedCommands
      }
      newAllowedCommandDraft = ""
      persistHostMCP(toast: model.L("已恢复默认白名单", "Reset allowlist"))
    }

    private func toggleTerminalBrowserPreset(_ enable: Bool) {
      if enable {
        var next = hostMCPCustomTools
        var existingNames = Set(next.map(\.name))
        for tool in HostMCPExtensionPresetCatalog.terminalBrowserTools()
        where !existingNames.contains(tool.name) {
          next.append(tool)
          existingNames.insert(tool.name)
        }
        hostMCPCustomTools = next
      } else {
        hostMCPCustomTools.removeAll { $0.group == HostMCPExtensionPresetCatalog.terminalBrowserGroup }
      }
      persistHostMCP(
        toast: enable
          ? model.L("已开启 terminal-browser", "Enabled terminal-browser")
          : model.L("已关闭 terminal-browser", "Disabled terminal-browser")
      )
    }

    private func toggleExternalServerPreset(
      server: HostMCPExternalServer,
      displayName: String,
      enable: Bool
    ) {
      if enable {
        if !hostMCPExternalServers.contains(where: { $0.name == server.name }) {
          hostMCPExternalServers.append(server)
        }
      } else {
        hostMCPExternalServers.removeAll { $0.name == server.name }
      }
      persistHostMCP(
        toast: enable
          ? model.L("已开启 \(displayName)", "Enabled \(displayName)")
          : model.L("已关闭 \(displayName)", "Disabled \(displayName)")
      )
    }

    private func externalServerPreview(_ server: HostMCPExternalServer) -> String {
      switch server.transport {
      case .stdio:
        let cmd = server.command?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let args = server.arguments ?? []
        return ([cmd] + args).filter { !$0.isEmpty }.joined(separator: " ")
      case .http:
        return server.url?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
      }
    }

    private func customToolPreview(_ tool: HostMCPCustomTool) -> String {
      ([tool.command] + (tool.fixedArguments ?? []))
        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        .filter { !$0.isEmpty }
        .joined(separator: " ")
    }

    private func loadFromModel() {
      let mcp = model.project?.settings.agent?.hostMCP
      hostMCPEnabled = mcp?.effectiveEnabled ?? true
      hostMCPPacks = Set(mcp?.effectivePacks ?? HostMCPPack.allCases)
      hostMCPAutoApproveReadOnly = mcp?.effectiveAutoApproveReadOnly ?? true
      let rawWritePolicy = mcp?.writeApprovalPolicy ?? "ask"
      hostMCPWriteApprovalPolicy =
        ["ask", "session", "always", "deny"].contains(rawWritePolicy) ? rawWritePolicy : "ask"
      hostMCPAllowRunCommand = mcp?.effectiveAllowRunCommand ?? true
      hostMCPAllowedCommands = mcp?.effectiveAllowedCommands ?? HostMCPCommandPolicy.defaultAllowedCommands
      hostMCPExternalServers = mcp?.externalServers ?? []
      hostMCPCustomTools = mcp?.customTools ?? []
    }

    private func buildHostMCPSettings() -> HostMCPSettings? {
      let orderedPacks = HostMCPPack.allCases.filter { hostMCPPacks.contains($0) }
      let isDefaultEnabled = hostMCPEnabled == true
      let isDefaultPacks = orderedPacks == HostMCPPack.allCases
      let isDefaultReadOnly = hostMCPAutoApproveReadOnly == true
      let isDefaultWritePolicy = hostMCPWriteApprovalPolicy == "ask"
      let isDefaultAllowRunCommand = hostMCPAllowRunCommand == true
      let isDefaultAllowed = hostMCPAllowedCommands == HostMCPCommandPolicy.defaultAllowedCommands
      let hasExternalServers = !hostMCPExternalServers.isEmpty
      let hasCustomTools = !hostMCPCustomTools.isEmpty
      if isDefaultEnabled
        && isDefaultPacks
        && isDefaultReadOnly
        && isDefaultWritePolicy
        && isDefaultAllowRunCommand
        && isDefaultAllowed
        && !hasExternalServers
        && !hasCustomTools
      {
        return nil
      }
      return HostMCPSettings(
        enabled: isDefaultEnabled ? nil : hostMCPEnabled,
        packs: isDefaultPacks ? nil : orderedPacks,
        autoApproveReadOnly: isDefaultReadOnly ? nil : hostMCPAutoApproveReadOnly,
        writeApprovalPolicy: isDefaultWritePolicy ? nil : hostMCPWriteApprovalPolicy,
        allowRunCommand: isDefaultAllowRunCommand ? nil : hostMCPAllowRunCommand,
        allowedCommands: isDefaultAllowed ? nil : hostMCPAllowedCommands,
        externalServers: hasExternalServers ? hostMCPExternalServers : nil,
        customTools: hasCustomTools ? hostMCPCustomTools : nil
      )
    }

    private func persistHostMCP(toast: String) {
      var s = currentSettings
      var a = s.agent ?? ProjectSettings.AgentSettings()
      a.hostMCP = buildHostMCPSettings()
      s.agent = a
      model.saveProjectSettings(s, toastMessage: toast)
    }
  }

  // MARK: - Add Sheets

  private struct AddExternalMCPServerSheet: View {
    @Bindable var model: NativeAppModel
    let existingNames: Set<String>
    let onCancel: () -> Void
    let onSave: (HostMCPExternalServer) -> Void

    @State private var name = ""
    @State private var transport: HostMCPExternalServer.Transport = .stdio
    @State private var command = ""
    @State private var arguments = ""
    @State private var url = ""
    @State private var requireApprovalForAll = false

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var trimmedCommand: String { command.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var trimmedURL: String { url.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var isDuplicateName: Bool { !trimmedName.isEmpty && existingNames.contains(trimmedName) }

    private var canSave: Bool {
      guard !trimmedName.isEmpty, !isDuplicateName else { return false }
      return transport == .stdio ? !trimmedCommand.isEmpty : !trimmedURL.isEmpty
    }

    var body: some View {
      VStack(spacing: 0) {
        NativeDialogHeader(
          model.L("添加外部 MCP", "Add External MCP"),
          subtitle: model.L("接入本机已安装的 stdio 或 HTTP MCP 服务", "Connect a local stdio or HTTP MCP server"),
          onClose: onCancel
        )

        VStack(alignment: .leading, spacing: 12) {
          NativeSection {
            NativeSettingRow(model.L("名称", "Name")) {
              NativeTextField(
                model.L("例如 chrome_devtools", "e.g. chrome_devtools"),
                text: $name,
                monospaced: true
              )
              .frame(width: NativeMetrics.controlWidth)
            }

            Divider()

            NativeSettingRow(model.L("连接方式", "Transport")) {
              NativeSegmentedControl(
                selection: $transport,
                options: [
                  .init(value: .stdio, title: "STDIO"),
                  .init(value: .http, title: "HTTP"),
                ]
              )
            }

            Divider()

            if transport == .stdio {
              NativeSettingRow(model.L("启动命令", "Command")) {
                NativeTextField(
                  model.L("例如 npx 或 /usr/bin/xcrun", "e.g. npx or /usr/bin/xcrun"),
                  text: $command,
                  monospaced: true
                )
                .frame(width: NativeMetrics.controlWidth)
              }

              Divider()

              NativeSettingRow(model.L("参数", "Arguments")) {
                NativeTextField(
                  model.L("空格分隔（可选）", "Space-separated (optional)"),
                  text: $arguments,
                  monospaced: true
                )
                .frame(width: NativeMetrics.controlWidth)
              }
            } else {
              NativeSettingRow(model.L("服务地址", "URL")) {
                NativeTextField(
                  "http://127.0.0.1:3425/mcp",
                  text: $url,
                  monospaced: true
                )
                .frame(width: NativeMetrics.controlWidth)
              }
            }

            Divider()

            NativeSettingRow(
              model.L("每次调用均需确认", "Ask before every call")
            ) {
              Toggle("", isOn: $requireApprovalForAll)
                .toggleStyle(.switch)
                .labelsHidden()
            }
          }

          if isDuplicateName {
            Text(model.L("已存在同名服务：\(trimmedName)", "A server named \"\(trimmedName)\" already exists."))
              .font(.caption)
              .foregroundStyle(NativePalette.danger)
              .padding(.horizontal, 4)
          }
        }
        .padding(16)

        NativeDialogFooter {
          Button(model.L("取消", "Cancel"), action: onCancel)
            .buttonStyle(NativeSecondaryButtonStyle())
            .keyboardShortcut(.cancelAction)

          Button(model.L("保存", "Save")) {
            let parsedArgs = arguments.split(whereSeparator: \.isWhitespace).map(String.init)
            onSave(
              HostMCPExternalServer(
                name: trimmedName,
                transport: transport,
                command: transport == .stdio ? trimmedCommand : nil,
                arguments: (transport == .stdio && !parsedArgs.isEmpty) ? parsedArgs : nil,
                url: transport == .http ? trimmedURL : nil,
                enabled: true,
                requireApprovalForAll: requireApprovalForAll ? true : nil
              )
            )
          }
          .buttonStyle(NativePrimaryButtonStyle())
          .keyboardShortcut(.defaultAction)
          .disabled(!canSave)
        }
      }
      .frame(width: 460)
      .fixedSize(horizontal: false, vertical: true)
      .background(NativePalette.canvas)
    }
  }

  private struct AddCustomMCPToolSheet: View {
    @Bindable var model: NativeAppModel
    let existingNames: Set<String>
    let onCancel: () -> Void
    let onSave: (HostMCPCustomTool) -> Void

    @State private var name = ""
    @State private var group = "custom"
    @State private var descriptionText = ""
    @State private var command = ""
    @State private var fixedArguments = ""
    @State private var readOnly = true

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var trimmedGroup: String { group.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var trimmedDescription: String { descriptionText.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var trimmedCommand: String { command.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var isDuplicateName: Bool { !trimmedName.isEmpty && existingNames.contains(trimmedName) }
    private var canSave: Bool { !trimmedName.isEmpty && !trimmedCommand.isEmpty && !isDuplicateName }

    var body: some View {
      VStack(spacing: 0) {
        NativeDialogHeader(
          model.L("添加自定义命令", "Add Custom CLI"),
          subtitle: model.L("把本机命令行封装为 AI 可调用的单个工具", "Expose a local command as a single MCP tool"),
          onClose: onCancel
        )

        VStack(alignment: .leading, spacing: 12) {
          NativeSection {
            NativeSettingRow(model.L("工具名", "Tool Name")) {
              NativeTextField(
                model.L("例如 my_cli_status", "e.g. my_cli_status"),
                text: $name,
                monospaced: true
              )
              .frame(width: NativeMetrics.controlWidth)
            }

            Divider()

            NativeSettingRow(model.L("分组", "Group")) {
              NativeTextField(
                "custom",
                text: $group,
                monospaced: true
              )
              .frame(width: NativeMetrics.controlWidth)
            }

            Divider()

            NativeSettingRow(model.L("用途说明", "Description")) {
              NativeTextField(
                model.L("可选，帮 AI 理解何时调用", "Optional short hint for agents"),
                text: $descriptionText
              )
              .frame(width: NativeMetrics.controlWidth)
            }

            Divider()

            NativeSettingRow(model.L("本机命令", "Command")) {
              NativeTextField(
                model.L("例如 terminal-browser", "e.g. terminal-browser"),
                text: $command,
                monospaced: true
              )
              .frame(width: NativeMetrics.controlWidth)
            }

            Divider()

            NativeSettingRow(model.L("固定参数", "Fixed Args")) {
              NativeTextField(
                model.L("空格分隔（可选）", "Space-separated (optional)"),
                text: $fixedArguments,
                monospaced: true
              )
              .frame(width: NativeMetrics.controlWidth)
            }

            Divider()

            NativeSettingRow(
              model.L("只读命令", "Read-only")
            ) {
              Toggle("", isOn: $readOnly)
                .toggleStyle(.switch)
                .labelsHidden()
            }
          }

          if isDuplicateName {
            Text(model.L("已存在同名工具：\(trimmedName)", "A tool named \"\(trimmedName)\" already exists."))
              .font(.caption)
              .foregroundStyle(NativePalette.danger)
              .padding(.horizontal, 4)
          }
        }
        .padding(16)

        NativeDialogFooter {
          Button(model.L("取消", "Cancel"), action: onCancel)
            .buttonStyle(NativeSecondaryButtonStyle())
            .keyboardShortcut(.cancelAction)

          Button(model.L("保存", "Save")) {
            let parsedArgs = fixedArguments.split(whereSeparator: \.isWhitespace).map(String.init)
            onSave(
              HostMCPCustomTool(
                name: trimmedName,
                group: trimmedGroup.isEmpty ? nil : trimmedGroup,
                description: trimmedDescription.isEmpty ? "Run \(trimmedCommand)" : trimmedDescription,
                command: trimmedCommand,
                fixedArguments: parsedArgs.isEmpty ? nil : parsedArgs,
                readOnly: readOnly,
                destructive: false,
                enabled: true
              )
            )
          }
          .buttonStyle(NativePrimaryButtonStyle())
          .keyboardShortcut(.defaultAction)
          .disabled(!canSave)
        }
      }
      .frame(width: 460)
      .fixedSize(horizontal: false, vertical: true)
      .background(NativePalette.canvas)
    }
  }
#endif
