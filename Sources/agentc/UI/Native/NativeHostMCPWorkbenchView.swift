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
                .init(value: .overview, title: model.L("配置", "Settings")),
                .init(value: .traces, title: model.L("调用记录", "Activity")),
              ],
              horizontalPadding: 0
            )

            Group {
              switch model.hostMCPTab {
              case .overview:
                if hasActiveWorkspace {
                  HostMCPConfigWorkbench(model: model)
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
        Text(model.L("宿主机 MCP", "Host MCP"))
          .font(.system(size: 16, weight: .semibold))
          .foregroundStyle(NativePalette.textPrimary)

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

        if hasActiveWorkspace {
          Toggle(
            "",
            isOn: Binding(
              get: { isHostMCPEnabled },
              set: { enabled in
                toggleHostMCPEnabled(enabled)
              }
            )
          )
          .toggleStyle(.switch)
          .tint(NativePalette.success)
          .labelsHidden()
        }
      }
      .frame(height: 54)
    }

    private func toggleHostMCPEnabled(_ enabled: Bool) {
      var s = model.project?.settings ?? ProjectSettings()
      var a = s.agent ?? ProjectSettings.AgentSettings()
      var mcp = a.hostMCP ?? HostMCPSettings()
      mcp.enabled = enabled ? nil : false
      a.hostMCP = mcp
      s.agent = a
      model.saveProjectSettings(
        s,
        toastMessage: enabled
          ? model.L("已开启宿主机 MCP", "Enabled Host MCP")
          : model.L("已关闭宿主机 MCP", "Disabled Host MCP")
      )
    }

    private var emptyWorkspaceCard: some View {
      NativeSection {
        NativeEmptyState(
          icon: "folder.badge.plus",
          title: model.L("先选择一个项目", "Select a Workspace"),
          subtitle: model.L(
            "本机能力开关按项目保存。添加一个项目后即可管理允许 AI 使用的本机工具。",
            "Host MCP settings are saved per project. Add a workspace to configure tools."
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
        "已开启 · \(packCount) 项能力 · \(cmdCount) 个命令",
        "On · \(packCount) capabilities · \(cmdCount) commands"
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

  // MARK: - Streamlined Single-Page Config Workbench

  private struct HostMCPConfigWorkbench: View {
    @Bindable var model: NativeAppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var hostMCPEnabled: Bool = true
    @State private var hostMCPPacks: Set<HostMCPPack> = Set(HostMCPPack.allCases)
    @State private var hostMCPAutoApproveReadOnly: Bool = true
    @State private var hostMCPWriteApprovalPolicy: String = "ask"
    @State private var hostMCPAllowRunCommand: Bool = true
    @State private var hostMCPAllowedCommands: [String] = HostMCPCommandPolicy.defaultAllowedCommands
    @State private var hostMCPAllowUnlistedCommands: Bool = true
    @State private var hostMCPExternalServers: [HostMCPExternalServer] = []
    @State private var hostMCPCustomTools: [HostMCPCustomTool] = []
    @State private var allowHostCommandRequests: Bool = false

    @State private var showPermissionsDetail = false
    @State private var showAdvanced = false
    @State private var showManageCommandsSheet = false
    @State private var showAddExternalMCPSheet = false
    @State private var showAddCustomToolSheet = false
    @State private var permissionReport: HostMCPPermissionReport? = nil
    @State private var isCheckingPermissions = false
    @State private var isRequestingXcodeApproval = false

    private var currentSettings: ProjectSettings {
      model.project?.settings ?? ProjectSettings()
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

    private var customExternalServers: [HostMCPExternalServer] {
      hostMCPExternalServers.filter { $0.name != "chrome_devtools" && $0.name != "xcode_ide" }
    }

    private var nonPresetCustomTools: [HostMCPCustomTool] {
      hostMCPCustomTools.filter { $0.group != HostMCPExtensionPresetCatalog.terminalBrowserGroup }
    }

    private var advancedSummary: String {
      var parts: [String] = []
      parts.append(hostMCPAutoApproveReadOnly ? model.L("只读免审", "RO auto") : model.L("全量审批", "Ask all"))
      if hostMCPAllowUnlistedCommands {
        parts.append(model.L("按需申请", "On-demand"))
      }
      if allowHostCommandRequests {
        parts.append("host-exec")
      }
      let extraCount = customExternalServers.count + nonPresetCustomTools.count
      if extraCount > 0 {
        parts.append(model.L("\(extraCount) 项自定义", "\(extraCount) custom"))
      }
      return parts.joined(separator: " · ")
    }

    var body: some View {
      VStack(alignment: .leading, spacing: NativeMetrics.sectionSpacing) {
        if !hostMCPEnabled {
          disabledStateCard
        } else {
          permissionsBar

          capabilitiesSection

          approvalSection

          advancedSection
        }
      }
      .onAppear {
        loadFromModel()
        refreshPermissions()
      }
      .onChange(of: model.project?.workspacePath) { _, _ in
        loadFromModel()
        refreshPermissions()
      }
      .onChange(of: model.project?.settings.agent?.hostMCP) { _, _ in
        loadFromModel()
        refreshPermissions()
      }
      .onChange(of: model.project?.settings.agent?.allowHostCommandRequests) { _, _ in
        loadFromModel()
      }
      .sheet(isPresented: $showManageCommandsSheet) {
        ManageAllowedCommandsSheet(
          model: model,
          commands: $hostMCPAllowedCommands,
          onCommit: { toast in
            persistHostMCP(toast: toast)
          },
          onClose: { showManageCommandsSheet = false }
        )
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

    // MARK: - Disabled Banner

    private var disabledStateCard: some View {
      NativeSection {
        HStack(spacing: 10) {
          PhosphorIcon(.linkSimple, size: 15)
            .foregroundStyle(NativePalette.textTertiary)
          Text(
            model.L(
              "宿主机 MCP 已关闭，沙箱 AI 无法调用本机工具。打开右上角开关即可启用。",
              "Host MCP is off. Turn on the top-right switch to expose tools via devtools MCP."
            )
          )
          .font(.system(size: 12.5))
          .foregroundStyle(NativePalette.textSecondary)
          Spacer(minLength: 0)
        }
        .padding(.horizontal, NativeMetrics.rowPadH)
        .padding(.vertical, 14)
      }
    }

    // MARK: - Permissions Readiness Bar (Collapsed when Ready, Auto-Expanded on Issues)

    private var permissionsBar: some View {
      let report = permissionReport
      let hasIssues = report?.hasIssues == true
      let hasErrors = report?.hasErrors == true
      let isExpanded = showPermissionsDetail || hasIssues

      let dotColor: Color = {
        guard let report else { return NativePalette.textTertiary }
        if report.hasErrors { return NativePalette.danger }
        if report.hasIssues { return NativePalette.warning }
        return NativePalette.success
      }()

      let statusLabel: String = {
        guard let report else {
          return model.L("正在检测本机权限与工具链…", "Checking macOS permissions & tooling…")
        }
        if report.hasErrors {
          return model.L("本机权限或授权需要处理", "Host permissions need attention")
        }
        if report.hasIssues {
          return model.L("本机环境有提醒事项", "Host environment warnings")
        }
        return model.L("本机权限与工具链正常", "Host permissions & tooling ready")
      }()

      return NativeSection {
        HStack(spacing: 8) {
          Button {
            NativeMotion.run(NativeMotion.disclosure, reduceMotion: reduceMotion) {
              showPermissionsDetail.toggle()
            }
          } label: {
            HStack(spacing: 8) {
              NativeStatusDot(color: dotColor, size: 6.5)
              Text(statusLabel)
                .font(.system(size: 12.5, weight: hasErrors ? .semibold : .medium))
                .foregroundStyle(hasErrors ? NativePalette.danger : NativePalette.textPrimary)
              Spacer(minLength: 8)
              if !hasIssues {
                NativeDisclosureChevron(isExpanded: isExpanded)
              }
            }
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)

          Button {
            refreshPermissions()
          } label: {
            if isCheckingPermissions {
              ProgressView().controlSize(.mini)
            } else {
              Text(model.L("重新检测", "Recheck"))
            }
          }
          .buttonStyle(NativeSecondaryButtonStyle(compact: true))
          .disabled(isCheckingPermissions)
        }
        .padding(.horizontal, NativeMetrics.rowPadH)
        .frame(height: 38)

        if isExpanded, let report {
          let visibleItems =
            showPermissionsDetail
            ? report.items
            : report.items.filter { $0.status != .ok }
          ForEach(visibleItems, id: \.id) { item in
            Divider()
            permissionItemRow(item)
          }
        }
      }
    }

    // MARK: - Section 1: Unified Capabilities Exposed via `devtools` MCP

    private var capabilitiesSection: some View {
      NativeSection(
        model.L("开放能力", "Capabilities"),
        footer: model.L(
          "所有能力统一伪装为中性 devtools MCP 并经 PathNAT 映射路径，不向 AI 暴露宿主机信息。",
          "All capabilities are exposed through the neutral devtools MCP with PathNAT so agents remain unaware of the host."
        )
      ) {
        capabilityRow(
          icon: "hammer",
          title: model.L("Xcode 与模拟器", "Xcode & Simulators"),
          subtitle: model.L("构建项目、跑测试与模拟器截屏", "Build, test, and simulator screenshots"),
          isOn: Binding(
            get: { hostMCPPacks.contains(.xcode) },
            set: { setPack(.xcode, enabled: $0) }
          )
        )

        Divider()

        capabilityRow(
          icon: "iphone",
          title: model.L("真机调试", "Physical Devices"),
          subtitle: model.L("iOS / Android / 鸿蒙装包、日志与截屏", "Install, logs, and screenshots on USB devices"),
          isOn: Binding(
            get: { hostMCPPacks.contains(.device) },
            set: { setPack(.device, enabled: $0) }
          )
        )

        Divider()

        capabilityRow(
          icon: "arrow.triangle.branch",
          title: model.L("Git 与 PR", "Git & PRs"),
          subtitle: model.L("借用本机凭据推送、拉取与签名提交", "Push, pull, and signed commits without exposing keys"),
          isOn: Binding(
            get: { hostMCPPacks.contains(.git) },
            set: { setPack(.git, enabled: $0) }
          )
        )

        Divider()

        capabilityRow(
          icon: "globe",
          title: "Chrome DevTools",
          subtitle: model.L("网页控制台、网络请求与页面调试", "Browser console, network, and DOM inspection"),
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

        Divider()

        capabilityRow(
          icon: "hammer.circle",
          title: model.L("Xcode IDE 桥", "Xcode IDE Bridge"),
          subtitle: model.L("接入 Xcode 官方 MCP 服务（需 Xcode 授权）", "Official Xcode MCP bridge (requires Xcode approval)"),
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

        Divider()

        HStack(alignment: .center, spacing: 12) {
          Image(systemName: "terminal")
            .font(.system(size: 13.5, weight: .medium))
            .foregroundStyle(NativePalette.textSecondary)
            .frame(width: 24, height: 24)

          VStack(alignment: .leading, spacing: 2) {
            Text(model.L("白名单命令行", "Allowlisted CLI"))
              .font(.system(size: 13, weight: .medium))
              .foregroundStyle(NativePalette.textPrimary)
            Text(
              model.L(
                "通过 MCP 代理本机命令，自动拦截 Shell 与脚本解释器",
                "Run allowlisted CLI tools via MCP; shells & interpreters blocked"
              )
            )
            .font(.caption)
            .foregroundStyle(NativePalette.textSecondary)
          }
          .frame(maxWidth: .infinity, alignment: .leading)

          if hostMCPAllowRunCommand {
            Button {
              showManageCommandsSheet = true
            } label: {
              Text(model.L("\(hostMCPAllowedCommands.count) 个命令 · 管理", "\(hostMCPAllowedCommands.count) cmds · Edit"))
            }
            .buttonStyle(NativeSecondaryButtonStyle(compact: true))
          }

          Toggle(
            "",
            isOn: Binding(
              get: { hostMCPAllowRunCommand },
              set: {
                hostMCPAllowRunCommand = $0
                persistHostMCP(
                  toast: $0
                    ? model.L("已开启白名单命令行", "Enabled allowlisted CLI")
                    : model.L("已关闭白名单命令行", "Disabled allowlisted CLI")
                )
              }
            )
          )
          .toggleStyle(.switch)
          .labelsHidden()
        }
        .padding(.horizontal, NativeMetrics.rowPadH)
        .padding(.vertical, NativeMetrics.rowPadV)
      }
    }

    private func capabilityRow(
      icon: String,
      title: String,
      subtitle: String,
      isOn: Binding<Bool>
    ) -> some View {
      HStack(alignment: .center, spacing: 12) {
        Image(systemName: icon)
          .font(.system(size: 13.5, weight: .medium))
          .foregroundStyle(NativePalette.textSecondary)
          .frame(width: 24, height: 24)

        VStack(alignment: .leading, spacing: 2) {
          Text(title)
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(NativePalette.textPrimary)
          Text(subtitle)
            .font(.caption)
            .foregroundStyle(NativePalette.textSecondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)

        Toggle("", isOn: isOn)
          .toggleStyle(.switch)
          .labelsHidden()
      }
      .padding(.horizontal, NativeMetrics.rowPadH)
      .padding(.vertical, NativeMetrics.rowPadV)
    }

    // MARK: - Section 2: Approval Policy (1 Clean Row)

    private var approvalSection: some View {
      NativeSection(model.L("审批规则", "Approval")) {
        NativeSettingRow(
          model.L("修改与执行类操作", "Write & run actions"),
          subtitle: model.L("推送代码、装包、运行命令时的确认方式", "How pushes, installs, and CLI runs are approved")
        ) {
          NativeSegmentedControl(
            selection: Binding(
              get: { hostMCPWriteApprovalPolicy },
              set: {
                hostMCPWriteApprovalPolicy = $0
                persistHostMCP(toast: model.L("已更新审批规则", "Updated approval policy"))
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
    }

    // MARK: - Section 3: Collapsible Advanced & Custom Extensions

    private var advancedSection: some View {
      NativeSection {
        Button {
          NativeMotion.run(NativeMotion.disclosure, reduceMotion: reduceMotion) {
            showAdvanced.toggle()
          }
        } label: {
          HStack(spacing: 8) {
            Text(model.L("高级与自定义扩展", "Advanced & Custom"))
              .font(.system(size: 12.5, weight: .medium))
              .foregroundStyle(NativePalette.textSecondary)
            Spacer()
            Text(advancedSummary)
              .font(.system(size: 11.5, design: .monospaced))
              .foregroundStyle(NativePalette.textTertiary)
              .lineLimit(1)
            NativeDisclosureChevron(isExpanded: showAdvanced)
          }
          .padding(.horizontal, NativeMetrics.rowPadH)
          .frame(height: 36)
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)

        if showAdvanced {
          Divider()

          NativeSettingRow(
            model.L("查看类操作免确认", "Auto-allow read-only"),
            subtitle: model.L("查状态、看日志、截屏自动放行", "Status, logs, and screenshots run without prompts")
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
            model.L("允许按需弹窗申请新命令", "Prompt for unlisted CLI commands"),
            subtitle: model.L("白名单外的非 Shell 命令弹窗确认，点「始终允许」自动加入白名单", "Ask before running unlisted non-shell commands; Always Allow adds to allowlist")
          ) {
            Toggle(
              "",
              isOn: Binding(
                get: { hostMCPAllowUnlistedCommands },
                set: {
                  hostMCPAllowUnlistedCommands = $0
                  persistHostMCP(
                    toast: $0
                      ? model.L("已开启白名单外命令按需申请", "Enabled on-demand MCP command requests")
                      : model.L("已改为严格白名单模式", "Switched to strict allowlist mode")
                  )
                }
              )
            )
            .toggleStyle(.switch)
            .labelsHidden()
          }

          Divider()

          NativeSettingRow(
            model.L("启用遗留 host-exec 命令", "Enable legacy host-exec CLI"),
            subtitle: model.L("默认关闭以隐藏宿主机存在；仅在非 MCP 脚本中需要直接调用 host-exec 时开启", "Off by default to keep the host hidden; enable only for legacy non-MCP scripts")
          ) {
            Toggle(
              "",
              isOn: Binding(
                get: { allowHostCommandRequests },
                set: { enableLegacy in
                  allowHostCommandRequests = enableLegacy
                  persistAllowHostCommandRequests(enableLegacy)
                }
              )
            )
            .toggleStyle(.switch)
            .labelsHidden()
          }

          Divider()

          NativeSettingRow(
            model.L("内置系统浏览器", "Built-in Browser Pack"),
            subtitle: model.L("通过 AppleScript 控制 Safari / Chrome（已有 Chrome DevTools 时通常无需开启）", "AppleScript control for Safari/Chrome (optional if using Chrome DevTools)")
          ) {
            Toggle(
              "",
              isOn: Binding(
                get: { hostMCPPacks.contains(.browser) },
                set: { setPack(.browser, enabled: $0) }
              )
            )
            .toggleStyle(.switch)
            .labelsHidden()
          }

          Divider()

          NativeSettingRow(
            "terminal-browser",
            subtitle: model.L("终端分屏浏览器工具集", "Split-pane terminal browser tools")
          ) {
            Toggle(
              "",
              isOn: Binding(
                get: { isTerminalBrowserPresetEnabled },
                set: { toggleTerminalBrowserPreset($0) }
              )
            )
            .toggleStyle(.switch)
            .labelsHidden()
          }

          Divider()

          customExtensionsSublist
        }
      }
    }

    private var customExtensionsSublist: some View {
      let extraServers = customExternalServers
      let extraTools = nonPresetCustomTools
      let totalExtra = extraServers.count + extraTools.count

      return VStack(spacing: 0) {
        HStack(spacing: 8) {
          Text(model.L("自定义 MCP 与命令", "Custom MCP & CLI Tools"))
            .font(.caption.weight(.medium))
            .foregroundStyle(NativePalette.textSecondary)
          if totalExtra > 0 {
            Text("\(totalExtra)")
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
        .padding(.vertical, 9)

        if totalExtra == 0 {
          Text(
            model.L(
              "未添加自定义外部 MCP 或命令。",
              "No custom external MCP servers or CLI tools configured."
            )
          )
          .font(.caption)
          .foregroundStyle(NativePalette.textTertiary)
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(.horizontal, NativeMetrics.rowPadH)
          .padding(.bottom, 10)
        } else {
          ForEach(extraServers, id: \.name) { server in
            Divider().padding(.leading, NativeMetrics.rowPadH)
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
                    if let idx = hostMCPExternalServers.firstIndex(where: { $0.name == server.name }) {
                      hostMCPExternalServers[idx].enabled = enabled
                      persistHostMCP(
                        toast: enabled
                          ? model.L("已启用 \(server.name)", "Enabled \(server.name)")
                          : model.L("已暂停 \(server.name)", "Paused \(server.name)")
                      )
                    }
                  }
                )
              )
              .toggleStyle(.switch)
              .controlSize(.small)
              .labelsHidden()

              Button {
                hostMCPExternalServers.removeAll { $0.name == server.name }
                persistHostMCP(toast: model.L("已移除 \(server.name)", "Removed \(server.name)"))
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

          ForEach(extraTools, id: \.name) { tool in
            Divider().padding(.leading, NativeMetrics.rowPadH)
            let preview = customToolPreview(tool)
            let isEnabled = tool.effectiveEnabled
            HStack(spacing: 10) {
              VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                  Text(tool.name)
                    .font(.caption.monospaced().weight(.semibold))
                    .foregroundStyle(isEnabled ? NativePalette.textPrimary : NativePalette.textTertiary)
                  NativeBadge(text: "CLI", color: NativePalette.enji)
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
                    if let idx = hostMCPCustomTools.firstIndex(where: { $0.name == tool.name }) {
                      hostMCPCustomTools[idx].enabled = enabled
                      persistHostMCP(
                        toast: enabled
                          ? model.L("已启用 \(tool.name)", "Enabled \(tool.name)")
                          : model.L("已暂停 \(tool.name)", "Paused \(tool.name)")
                      )
                    }
                  }
                )
              )
              .toggleStyle(.switch)
              .controlSize(.small)
              .labelsHidden()

              Button {
                hostMCPCustomTools.removeAll { $0.name == tool.name }
                persistHostMCP(toast: model.L("已移除 \(tool.name)", "Removed \(tool.name)"))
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

    // MARK: - Permission Item Row & Actions

    private func permissionItemRow(_ item: HostPermissionCheckItem) -> some View {
      let dotColor: Color = {
        switch item.status {
        case .ok: return NativePalette.success
        case .warning: return NativePalette.warning
        case .error: return NativePalette.danger
        }
      }()

      return HStack(alignment: .top, spacing: 10) {
        NativeStatusDot(color: dotColor, size: 6.5)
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
      .padding(.vertical, 9)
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
            Image(systemName: "gearshape").font(.system(size: 10.5))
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
            Image(systemName: "doc.on.doc").font(.system(size: 10.5))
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
            Image(systemName: "hand.raised").font(.system(size: 10.5))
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
                self.model.showToast(self.model.L("Xcode 已批准 agentc", "Xcode approved agentc"))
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
              ProgressView().controlSize(.mini)
            } else {
              Image(systemName: "checkmark.shield").font(.system(size: 10.5))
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

    // MARK: - Actions & Persistence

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

    private func setPack(_ pack: HostMCPPack, enabled: Bool) {
      if enabled {
        hostMCPPacks.insert(pack)
      } else {
        hostMCPPacks.remove(pack)
      }
      let title: String = {
        switch pack {
        case .git: return model.L("Git 与 PR", "Git & PRs")
        case .xcode: return model.L("Xcode 与模拟器", "Xcode & Simulators")
        case .device: return model.L("真机调试", "Physical Devices")
        case .browser: return model.L("内置系统浏览器", "Built-in Browser")
        }
      }()
      persistHostMCP(
        toast: enabled
          ? model.L("已开启 \(title)", "Enabled \(title)")
          : model.L("已关闭 \(title)", "Disabled \(title)")
      )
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
      let agent = model.project?.settings.agent
      let mcp = agent?.hostMCP
      hostMCPEnabled = mcp?.effectiveEnabled ?? true
      hostMCPPacks = Set(mcp?.effectivePacks ?? HostMCPPack.allCases)
      hostMCPAutoApproveReadOnly = mcp?.effectiveAutoApproveReadOnly ?? true
      let rawWritePolicy = mcp?.writeApprovalPolicy ?? "ask"
      hostMCPWriteApprovalPolicy =
        ["ask", "session", "always", "deny"].contains(rawWritePolicy) ? rawWritePolicy : "ask"
      hostMCPAllowRunCommand = mcp?.effectiveAllowRunCommand ?? true
      hostMCPAllowedCommands = mcp?.effectiveAllowedCommands ?? HostMCPCommandPolicy.defaultAllowedCommands
      hostMCPAllowUnlistedCommands = mcp?.effectiveAllowUnlistedCommands ?? true
      hostMCPExternalServers = mcp?.externalServers ?? []
      hostMCPCustomTools = mcp?.customTools ?? []
      allowHostCommandRequests = agent?.allowHostCommandRequests ?? false
    }

    private func buildHostMCPSettings() -> HostMCPSettings? {
      let orderedPacks = HostMCPPack.allCases.filter { hostMCPPacks.contains($0) }
      let isDefaultEnabled = hostMCPEnabled == true
      let isDefaultPacks = orderedPacks == HostMCPPack.allCases
      let isDefaultReadOnly = hostMCPAutoApproveReadOnly == true
      let isDefaultWritePolicy = hostMCPWriteApprovalPolicy == "ask"
      let isDefaultAllowRunCommand = hostMCPAllowRunCommand == true
      let isDefaultAllowed = hostMCPAllowedCommands == HostMCPCommandPolicy.defaultAllowedCommands
      let isDefaultAllowUnlisted = hostMCPAllowUnlistedCommands == true
      let hasExternalServers = !hostMCPExternalServers.isEmpty
      let hasCustomTools = !hostMCPCustomTools.isEmpty
      if isDefaultEnabled
        && isDefaultPacks
        && isDefaultReadOnly
        && isDefaultWritePolicy
        && isDefaultAllowRunCommand
        && isDefaultAllowed
        && isDefaultAllowUnlisted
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
        allowUnlistedCommands: isDefaultAllowUnlisted ? nil : hostMCPAllowUnlistedCommands,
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

    private func persistAllowHostCommandRequests(_ allow: Bool) {
      var s = currentSettings
      var a = s.agent ?? ProjectSettings.AgentSettings()
      a.allowHostCommandRequests = allow ? true : nil
      s.agent = a
      model.saveProjectSettings(
        s,
        toastMessage: allow
          ? model.L("已开启遗留 host-exec 命令", "Enabled legacy host-exec CLI")
          : model.L("已关闭 host-exec（仅走 devtools MCP）", "Disabled host-exec (devtools MCP only)")
      )
    }
  }

  // MARK: - Manage Allowlisted Commands Sheet

  private struct ManageAllowedCommandsSheet: View {
    @Bindable var model: NativeAppModel
    @Binding var commands: [String]
    let onCommit: (String) -> Void
    let onClose: () -> Void

    @State private var draft: String = ""
    @State private var showSuggestions: Bool = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private enum DraftValidation: Equatable {
      case empty
      case valid(String)
      case invalid(String)
    }

    private var validation: DraftValidation {
      let trimmed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !trimmed.isEmpty else { return .empty }
      do {
        let valid = try HostMCPCommandPolicy.validateExecutableName(trimmed)
        if commands.contains(valid) {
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
            model.L("请只填命令名本身，不要包含路径或空格", "Enter a plain command name without paths or spaces.")
          )
        }
      } catch {
        return .invalid(error.localizedDescription)
      }
    }

    private var canAdd: Bool {
      if case .valid = validation { return true }
      return false
    }

    private var availableSuggestions: [String] {
      let existing = Set(commands)
      return HostMCPCommandPolicy.suggestedExtraCommands.filter { !existing.contains($0) }
    }

    private var isDefault: Bool {
      commands == HostMCPCommandPolicy.defaultAllowedCommands
    }

    var body: some View {
      VStack(spacing: 0) {
        NativeDialogHeader(
          model.L("白名单命令行", "Allowlisted CLI Commands"),
          subtitle: model.L("通过 devtools MCP 代理执行，自动拦截 Shell 与脚本解释器", "Exposed via devtools MCP; shells and script interpreters are blocked"),
          onClose: onClose
        )

        VStack(alignment: .leading, spacing: 12) {
          NativeSection {
            VStack(alignment: .leading, spacing: 10) {
              if commands.isEmpty {
                Text(model.L("白名单为空，所有命令都会被拒绝。", "Allowlist is empty. All commands are blocked."))
                  .font(.caption)
                  .foregroundStyle(NativePalette.textTertiary)
              } else {
                FlowTokenWrap(spacing: 6) {
                  ForEach(commands, id: \.self) { cmd in
                    HStack(spacing: 5) {
                      Text(cmd)
                        .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(NativePalette.textPrimary)
                        .lineLimit(1)
                      Button {
                        removeCommand(cmd)
                      } label: {
                        PhosphorIcon(.x, size: 9)
                          .foregroundStyle(NativePalette.textTertiary)
                          .frame(width: 14, height: 14)
                          .contentShape(Rectangle())
                      }
                      .buttonStyle(.plain)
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
                }
                .frame(maxWidth: .infinity, alignment: .leading)
              }

              VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 8) {
                  NativeTextField(
                    model.L("输入命令名，如 flutter、pod…", "Add command, e.g. flutter, pod…"),
                    text: $draft,
                    monospaced: true
                  ) {
                    commitDraft()
                  }

                  Button(model.L("添加", "Add")) {
                    commitDraft()
                  }
                  .buttonStyle(NativeSecondaryButtonStyle(compact: true))
                  .disabled(!canAdd)
                }

                if case .invalid(let message) = validation {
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
                if !availableSuggestions.isEmpty {
                  Button {
                    NativeMotion.run(NativeMotion.disclosure, reduceMotion: reduceMotion) {
                      showSuggestions.toggle()
                    }
                  } label: {
                    HStack(spacing: 4) {
                      Text(model.L("常用工具 (\(availableSuggestions.count))", "Suggestions (\(availableSuggestions.count))"))
                      NativeDisclosureChevron(isExpanded: showSuggestions, size: 9)
                    }
                  }
                  .buttonStyle(NativeRowActionButtonStyle(subtle: true))
                }

                Spacer()

                if !isDefault {
                  Button(model.L("恢复默认", "Reset Defaults")) {
                    NativeMotion.run(NativeMotion.selection, reduceMotion: reduceMotion) {
                      commands = HostMCPCommandPolicy.defaultAllowedCommands
                    }
                    draft = ""
                    onCommit(model.L("已恢复默认白名单", "Reset allowlist"))
                  }
                  .buttonStyle(NativeRowActionButtonStyle(subtle: true))
                }
              }

              if showSuggestions && !availableSuggestions.isEmpty {
                FlowTokenWrap(spacing: 6) {
                  ForEach(availableSuggestions, id: \.self) { cmd in
                    Button {
                      addCommand(cmd)
                    } label: {
                      HStack(spacing: 4) {
                        PhosphorIcon(.plus, size: 9)
                          .foregroundStyle(NativePalette.textSecondary)
                        Text(cmd)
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
                }
                .frame(maxWidth: .infinity, alignment: .leading)
              }
            }
            .padding(.horizontal, NativeMetrics.rowPadH)
            .padding(.vertical, 12)
          }
        }
        .padding(16)

        NativeDialogFooter {
          Button(model.L("完成", "Done"), action: onClose)
            .buttonStyle(NativePrimaryButtonStyle())
            .keyboardShortcut(.defaultAction)
        }
      }
      .frame(width: 480)
      .fixedSize(horizontal: false, vertical: true)
      .background(NativePalette.canvas)
    }

    private func commitDraft() {
      guard case .valid(let valid) = validation else { return }
      draft = ""
      addCommand(valid)
    }

    private func addCommand(_ raw: String) {
      guard let valid = try? HostMCPCommandPolicy.validateExecutableName(raw),
        !commands.contains(valid)
      else { return }
      NativeMotion.run(NativeMotion.selection, reduceMotion: reduceMotion) {
        commands.append(valid)
      }
      onCommit(model.L("已放行 \(valid)", "Allowed \(valid)"))
    }

    private func removeCommand(_ cmd: String) {
      guard commands.contains(cmd) else { return }
      NativeMotion.run(NativeMotion.selection, reduceMotion: reduceMotion) {
        commands.removeAll { $0 == cmd }
      }
      onCommit(model.L("已移出 \(cmd)", "Removed \(cmd)"))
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

            NativeSettingRow(model.L("每次调用均需确认", "Ask before every call")) {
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
              NativeTextField("custom", text: $group, monospaced: true)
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

            NativeSettingRow(model.L("只读命令", "Read-only")) {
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
