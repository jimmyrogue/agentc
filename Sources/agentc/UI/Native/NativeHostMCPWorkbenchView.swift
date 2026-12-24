#if os(macOS) && canImport(SwiftUI) && canImport(AppKit)
  import AgentIsolation
  import AppKit
  import SwiftUI

  // MARK: - Top-Level Sidebar Workbench

  struct NativeHostMCPWorkbenchView: View {
    @Bindable var model: NativeAppModel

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
            NativeUnderlineTabBar(
              selection: $model.hostMCPTab,
              options: [
                .init(value: .overview, title: model.L("配置", "Settings")),
                .init(value: .traces, title: model.L("调用记录", "Activity")),
              ],
              horizontalPadding: 0,
              height: 42
            ) {
              HStack(spacing: 8) {
                if model.hostMCPTab == .traces {
                  NativeDropdown(
                    selection: $model.hostMCPTraceWorkspace,
                    options: [.init(value: "", title: model.L("全部项目", "All Projects"))]
                      + workspaceOptions,
                    leadingIcon: "folder",
                    dialogTitle: model.L("项目", "Project")
                  )
                  .frame(width: 196)
                } else if !availableWorkspaces.isEmpty {
                  NativeDropdown(
                    selection: workspaceBinding,
                    options: workspaceOptions,
                    leadingIcon: "folder",
                    dialogTitle: model.L("项目", "Project")
                  )
                  .frame(width: 196)
                }

                if model.hostMCPTab == .overview, hasActiveWorkspace {
                  Toggle(
                    "",
                    isOn: Binding(
                      get: { isHostMCPEnabled },
                      set: { enabled in
                        toggleHostMCPEnabled(enabled)
                      }
                    )
                  )
                  .nativeSwitchStyle()
                  .labelsHidden()
                }
              }
            }
            .padding(.top, 6)

            Group {
              switch model.hostMCPTab {
              case .overview:
                if hasActiveWorkspace {
                  HostMCPConfigWorkbench(model: model)
                } else {
                  emptyWorkspaceCard
                }
              case .traces:
                NativeHostMCPTracesView(model: model)
              }
            }
            .nativeContentSwap(model.hostMCPTab)
          }
          .padding(.horizontal, NativeMetrics.pagePadding)
          .padding(.bottom, NativeMetrics.pagePadding)
          .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        }
        .scrollContentBackground(.hidden)
        .clipped()
      }
      .onAppear {
        if model.project == nil, !model.activeWorkspacePath.isEmpty {
          model.reloadActiveProject()
        }
      }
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
          ? model.L("已开启宿主机 MCP", "Host MCP on")
          : model.L("已关闭宿主机 MCP", "Host MCP off")
      )
    }

    private var emptyWorkspaceCard: some View {
      NativeSection {
        NativeEmptyState(
          icon: "folder.badge.plus",
          title: model.L("还没有项目", "No project yet"),
          subtitle: model.L(
            "每个项目单独设置。",
            "Each project has its own settings."
          ),
          primaryTitle: model.L("添加项目…", "Add Project…"),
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
      guard isEnabled else { return model.L("已关", "Off") }
      let toolCount = mcp.effectivePacks.count + mcp.effectiveExternalServers.count
        + mcp.effectiveCustomTools.count
      let commandCount = mcp.effectiveAllowRunCommand ? mcp.effectiveAllowedCommands.count : 0
      return model.L(
        "\(toolCount) 项能力 · \(commandCount) 个命令",
        "\(toolCount) tools · \(commandCount) commands"
      )
    }

    var body: some View {
      NativeSection {
        NativeSettingRow(model.L("宿主机 MCP", "Host MCP"), subtitle: summaryLine) {
          Button(model.L("管理", "Manage"), action: onOpenWorkbench)
            .buttonStyle(NativeSecondaryButtonStyle(compact: true))
        }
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

    private var customExtensionCount: Int {
      customExternalServers.count + nonPresetCustomTools.count
    }

    var body: some View {
      VStack(alignment: .leading, spacing: NativeMetrics.sectionSpacing) {
        if !hostMCPEnabled {
          disabledStateCard
        } else {
          if permissionReport?.hasIssues == true {
            permissionIssuesSection
          }

          capabilitiesSection

          policySection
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
              toast: model.L("已添加 \(server.name)", "Added \(server.name)")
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
              toast: model.L("已添加 \(tool.name)", "Added \(tool.name)")
            )
          }
        )
      }
    }

    // MARK: - Off

    private var disabledStateCard: some View {
      NativeSection {
        NativeEmptyState(
          icon: "power",
          title: model.L("宿主机 MCP 已关闭", "Host MCP is off"),
          subtitle: model.L("沙箱里的 AI 无法使用这台 Mac 的工具。", "AI in the sandbox can't use tools on this Mac."),
          primaryTitle: model.L("开启", "Turn On"),
          primaryAction: {
            hostMCPEnabled = true
            persistHostMCP(toast: model.L("已开启宿主机 MCP", "Host MCP on"))
          }
        )
      }
    }

    // MARK: - Permissions (only shown when something needs fixing)

    private var permissionIssuesSection: some View {
      let issues = permissionReport?.items.filter { $0.status != .ok } ?? []

      return NativeSection(
        model.L("需要处理", "Needs attention"),
        headerTrailing: { recheckButton }
      ) {
        ForEach(Array(issues.enumerated()), id: \.element.id) { idx, item in
          if idx > 0 { NativeDivider() }
          permissionItemRow(item)
        }
      }
    }

    private var recheckButton: some View {
      Button {
        refreshPermissions()
      } label: {
        if isCheckingPermissions {
          ProgressView().controlSize(.mini)
        } else {
          Text(model.L("重新检测", "Recheck"))
        }
      }
      .buttonStyle(NativeRowActionButtonStyle(subtle: true))
      .disabled(isCheckingPermissions)
    }

    // MARK: - Section 1: Unified Capabilities Exposed via `devtools` MCP

    private var capabilitiesSection: some View {
      NativeSection {
        capabilityRow(
          icon: "hammer",
          title: model.L("Xcode 与模拟器", "Xcode & Simulators"),
          subtitle: model.L("构建、测试、截屏", "Build, test, take screenshots"),
          isOn: Binding(
            get: { hostMCPPacks.contains(.xcode) },
            set: { setPack(.xcode, enabled: $0) }
          )
        )

        NativeDivider()

        capabilityRow(
          icon: "iphone",
          title: model.L("真机调试", "Devices"),
          subtitle: model.L("安装、日志、截屏（iOS / Android / 鸿蒙）", "Install, read logs, take screenshots"),
          isOn: Binding(
            get: { hostMCPPacks.contains(.device) },
            set: { setPack(.device, enabled: $0) }
          )
        )

        NativeDivider()

        capabilityRow(
          icon: "arrow.triangle.branch",
          title: model.L("Git 与 PR", "Git & PRs"),
          subtitle: model.L("用本机凭据推送和拉取", "Push and pull with your credentials"),
          isOn: Binding(
            get: { hostMCPPacks.contains(.git) },
            set: { setPack(.git, enabled: $0) }
          )
        )

        NativeDivider()

        capabilityRow(
          icon: "globe",
          title: "Chrome DevTools",
          subtitle: model.L("控制台、网络、页面", "Console, network, page"),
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

        NativeDivider()

        capabilityRow(
          icon: "hammer.circle",
          title: model.L("Xcode IDE", "Xcode IDE"),
          subtitle: model.L("Xcode 自带的 MCP，需授权", "Xcode's own MCP, needs approval"),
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

        NativeDivider()

        HStack(alignment: .center, spacing: 12) {
          PhosphorIcon(.terminalWindow, size: .md)
            .foregroundStyle(NativePalette.textSecondary)
            .frame(width: 24, height: 24)

          VStack(alignment: .leading, spacing: 2) {
            Text(model.L("命令行", "Commands"))
              .font(.ui(.body, .medium))
              .foregroundStyle(NativePalette.textPrimary)
            Text(
              model.L("仅限允许的命令，不含 Shell", "Only allowed commands, never a shell")
            )
            .font(.ui(.subheadline))
            .foregroundStyle(NativePalette.textSecondary)
          }
          .frame(maxWidth: .infinity, alignment: .leading)

          if hostMCPAllowRunCommand {
            Button {
              showManageCommandsSheet = true
            } label: {
              Text(model.L("\(hostMCPAllowedCommands.count) 个命令", "\(hostMCPAllowedCommands.count) allowed"))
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
                    ? model.L("已开启命令行", "Commands on")
                    : model.L("已关闭命令行", "Commands off")
                )
              }
            )
          )
          .nativeSwitchStyle()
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
        NativeIcon(icon, size: .md)
          .foregroundStyle(NativePalette.textSecondary)
          .frame(width: 24, height: 24)

        VStack(alignment: .leading, spacing: 2) {
          Text(title)
            .font(.ui(.body, .medium))
            .foregroundStyle(NativePalette.textPrimary)
          Text(subtitle)
            .font(.ui(.subheadline))
            .foregroundStyle(NativePalette.textSecondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)

        Toggle("", isOn: isOn)
          .nativeSwitchStyle()
          .labelsHidden()
      }
      .padding(.horizontal, NativeMetrics.rowPadH)
      .padding(.vertical, NativeMetrics.rowPadV)
    }

    // MARK: - Section 2: Approval and advanced options

    private var policySection: some View {
      NativeSection {
        NativeSettingRow(
          model.L("修改类操作", "Changes"),
          subtitle: model.L("推送、安装、运行命令", "Pushes, installs, commands")
        ) {
          NativeSegmentedControl(
            selection: Binding(
              get: { hostMCPWriteApprovalPolicy },
              set: {
                hostMCPWriteApprovalPolicy = $0
                persistHostMCP(toast: model.L("已更新", "Updated"))
              }
            ),
            options: [
              .init(value: "ask", title: model.L("询问", "Ask")),
              .init(value: "session", title: model.L("本次会话", "Session")),
              .init(value: "always", title: model.L("允许", "Allow")),
              .init(value: "deny", title: model.L("拒绝", "Deny")),
            ]
          )
        }

        NativeDivider()

        Button {
          NativeMotion.run(NativeMotion.disclosure, reduceMotion: reduceMotion) {
            showAdvanced.toggle()
          }
        } label: {
          HStack(spacing: 8) {
            Text(model.L("高级", "Advanced"))
              .font(.ui(.body, .medium))
              .foregroundStyle(NativePalette.textPrimary)
            Spacer()
            if customExtensionCount > 0 {
              Text(model.L("\(customExtensionCount) 项自定义", "\(customExtensionCount) custom"))
                .font(.ui(.callout).monospacedDigit())
                .foregroundStyle(NativePalette.textSecondary)
            }
            NativeDisclosureChevron(isExpanded: showAdvanced)
          }
          .padding(.horizontal, NativeMetrics.rowPadH)
          .frame(height: 36)
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)

        if showAdvanced {
          NativeDivider()

          NativeSettingRow(
            model.L("只读操作免确认", "Read without asking"),
            subtitle: model.L("状态、日志、截屏", "Status, logs, screenshots")
          ) {
            Toggle(
              "",
              isOn: Binding(
                get: { hostMCPAutoApproveReadOnly },
                set: {
                  hostMCPAutoApproveReadOnly = $0
                  persistHostMCP(
                    toast: $0
                      ? model.L("只读操作不再询问", "Reads no longer ask")
                      : model.L("所有操作都会询问", "Every call now asks")
                  )
                }
              )
            )
            .nativeSwitchStyle()
            .labelsHidden()
          }

          NativeDivider()

          NativeSettingRow(
            model.L("可申请新命令", "Ask for new commands"),
            subtitle: model.L("关闭后直接拒绝未列出的命令", "When off, unlisted commands are refused")
          ) {
            Toggle(
              "",
              isOn: Binding(
                get: { hostMCPAllowUnlistedCommands },
                set: {
                  hostMCPAllowUnlistedCommands = $0
                  persistHostMCP(
                    toast: $0
                      ? model.L("新命令会先询问", "New commands will ask")
                      : model.L("只允许已列出的命令", "Only listed commands run")
                  )
                }
              )
            )
            .nativeSwitchStyle()
            .labelsHidden()
          }

          NativeDivider()

          NativeSettingRow(
            model.L("旧版 host-exec", "Legacy host-exec"),
            subtitle: model.L("仅供旧脚本，会暴露宿主机", "For old scripts; reveals the host")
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
            .nativeSwitchStyle()
            .labelsHidden()
          }

          NativeDivider()

          NativeSettingRow(
            model.L("Safari 与 Chrome", "Safari & Chrome"),
            subtitle: model.L("用 AppleScript 控制", "Controlled with AppleScript")
          ) {
            Toggle(
              "",
              isOn: Binding(
                get: { hostMCPPacks.contains(.browser) },
                set: { setPack(.browser, enabled: $0) }
              )
            )
            .nativeSwitchStyle()
            .labelsHidden()
          }

          NativeDivider()

          NativeSettingRow(
            "terminal-browser",
            subtitle: model.L("终端里的浏览器", "A browser inside the terminal")
          ) {
            Toggle(
              "",
              isOn: Binding(
                get: { isTerminalBrowserPresetEnabled },
                set: { toggleTerminalBrowserPreset($0) }
              )
            )
            .nativeSwitchStyle()
            .labelsHidden()
          }

          NativeDivider()

          NativeSettingRow(
            model.L("Mac 权限", "Mac permissions"),
            subtitle: permissionReport?.hasIssues == true
              ? model.L("需要处理", "Needs attention") : model.L("正常", "Ready")
          ) {
            recheckButton
          }

          NativeDivider()

          customExtensionsSublist
        }
      }
    }

    private var customExtensionsSublist: some View {
      let extraServers = customExternalServers
      let extraTools = nonPresetCustomTools

      return VStack(spacing: 0) {
        HStack(spacing: 8) {
          Text(model.L("自定义", "Custom"))
            .font(.ui(.body, .medium))
            .foregroundStyle(NativePalette.textPrimary)
          Spacer()

          Button {
            showAddExternalMCPSheet = true
          } label: {
            NativeButtonLabel(model.L("MCP", "MCP"), symbol: .plus)
          }
          .buttonStyle(NativeRowActionButtonStyle(subtle: true))

          Button {
            showAddCustomToolSheet = true
          } label: {
            NativeButtonLabel(model.L("命令", "Command"), symbol: .plus)
          }
          .buttonStyle(NativeRowActionButtonStyle(subtle: true))
        }
        .padding(.horizontal, NativeMetrics.rowPadH)
        .padding(.vertical, 8)

          ForEach(extraServers, id: \.name) { server in
            NativeDivider().padding(.leading, NativeMetrics.rowPadH)
            let preview = externalServerPreview(server)
            let isEnabled = server.effectiveEnabled
            HStack(spacing: 8) {
              VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                  Text(server.name)
                    .font(.ui(.subheadline, .semibold, mono: true))
                    .foregroundStyle(isEnabled ? NativePalette.textPrimary : NativePalette.textTertiary)
                  NativeBadge(
                    text: server.transport == .stdio ? "MCP" : "HTTP",
                    color: NativePalette.accent
                  )
                }
                if !preview.isEmpty {
                  Text(preview)
                    .font(.ui(.footnote, mono: true))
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
              .nativeSwitchStyle()
              .labelsHidden()

              Button {
                hostMCPExternalServers.removeAll { $0.name == server.name }
                persistHostMCP(toast: model.L("已移除 \(server.name)", "Removed \(server.name)"))
              } label: {
                PhosphorIcon(.trash, size: .sm)
              }
              .buttonStyle(NativeRowActionButtonStyle(subtle: true))
              .help(model.L("移除", "Remove"))
            }
            .padding(.horizontal, NativeMetrics.rowPadH)
            .padding(.vertical, 8)
            .opacity(isEnabled ? 1.0 : 0.65)
          }

          ForEach(extraTools, id: \.name) { tool in
            NativeDivider().padding(.leading, NativeMetrics.rowPadH)
            let preview = customToolPreview(tool)
            let isEnabled = tool.effectiveEnabled
            HStack(spacing: 8) {
              VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                  Text(tool.name)
                    .font(.ui(.subheadline, .semibold, mono: true))
                    .foregroundStyle(isEnabled ? NativePalette.textPrimary : NativePalette.textTertiary)
                  NativeBadge(text: "CLI", color: NativePalette.textSecondary)
                }
                if !preview.isEmpty {
                  Text(preview)
                    .font(.ui(.footnote, mono: true))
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
              .nativeSwitchStyle()
              .labelsHidden()

              Button {
                hostMCPCustomTools.removeAll { $0.name == tool.name }
                persistHostMCP(toast: model.L("已移除 \(tool.name)", "Removed \(tool.name)"))
              } label: {
                PhosphorIcon(.trash, size: .sm)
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

    // MARK: - Permission Item Row & Actions

    private func permissionItemRow(_ item: HostPermissionCheckItem) -> some View {
      let dotColor: Color = {
        switch item.status {
        case .ok: return NativePalette.success
        case .warning: return NativePalette.warning
        case .error: return NativePalette.danger
        }
      }()

      return HStack(alignment: .top, spacing: 8) {
        NativeStatusDot(color: dotColor)
          .padding(.top, 6)

        VStack(alignment: .leading, spacing: 4) {
          Text(model.L(item.titleZh, item.titleEn))
            .font(.ui(.body, .medium))
            .foregroundStyle(NativePalette.textPrimary)

          Text(model.L(item.detailZh, item.detailEn))
            .font(.ui(.callout))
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
      .padding(.vertical, 8)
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
          NativeButtonLabel(model.L(labelZh, labelEn), symbol: .gearSix)
        }
        .buttonStyle(NativeSecondaryButtonStyle(compact: true))

      case .copyCommand(let command, let labelZh, let labelEn):
        Button {
          NSPasteboard.general.clearContents()
          NSPasteboard.general.setString(command, forType: .string)
          model.showToast(model.L("已复制命令", "Copied command"))
        } label: {
          NativeButtonLabel(model.L(labelZh, labelEn), symbol: .copy)
        }
        .buttonStyle(NativeSecondaryButtonStyle(compact: true))

      case .requestFolderAccess(let path, let labelZh, let labelEn):
        Button {
          let granted = HostMCPPermissionChecker.requestFolderAccess(path: path)
          refreshPermissions()
          if granted {
            model.showToast(model.L("已允许访问", "Access granted"))
          } else {
            model.showToast(
              model.L("未获允许，请在系统设置中打开", "Not allowed. Turn it on in System Settings.")
            )
          }
        } label: {
          NativeButtonLabel(model.L(labelZh, labelEn), symbol: .handPalm)
        }
        .buttonStyle(NativeSecondaryButtonStyle(compact: true))

      case .requestXcodeApproval(let wsPath, let labelZh, let labelEn):
        Button {
          guard !isRequestingXcodeApproval else { return }
          isRequestingXcodeApproval = true
          model.showToast(
            model.L("正在请求 Xcode 授权…", "Asking Xcode for approval…")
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
                  self.model.L("批准命令已复制，请在终端运行", "Approve command copied. Run it in Terminal.")
                )
              case .triggered:
                self.model.showToast(
                  self.model.L("请在 Xcode 中确认，然后重新检测", "Confirm in Xcode, then recheck")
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
              PhosphorIcon(.shieldCheck, size: .sm)
            }
            Text(
              isRequestingXcodeApproval
                ? model.L("请求中…", "Requesting…")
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
        case .device: return model.L("真机调试", "Devices")
        case .browser: return model.L("Safari 与 Chrome", "Safari & Chrome")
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
          ? model.L("已开启 host-exec", "host-exec on")
          : model.L("已关闭 host-exec", "host-exec off")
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
          return .invalid(model.L("\(valid) 已添加", "\(valid) is already allowed"))
        }
        return .valid(valid)
      } catch let error as HostMCPCommandPolicyError {
        switch error {
        case .forbiddenExecutable(let name):
          return .invalid(
            model.L(
              "不能添加 \(name)：Shell 和脚本解释器始终拦截",
              "Can't add \(name): shells and interpreters stay blocked"
            )
          )
        case .invalidName:
          return .invalid(
            model.L("只填命令名，不含路径或空格", "Name only, no path or spaces")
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
          model.L("允许的命令", "Allowed Commands"),
          subtitle: model.L("Shell 和脚本解释器始终拦截", "Shells and interpreters stay blocked"),
          onClose: onClose
        )

        VStack(alignment: .leading, spacing: 12) {
          NativeSection {
            VStack(alignment: .leading, spacing: 8) {
              if commands.isEmpty {
                Text(model.L("没有允许的命令", "No commands allowed"))
                  .font(.ui(.subheadline))
                  .foregroundStyle(NativePalette.textTertiary)
              } else {
                FlowTokenWrap(spacing: 6) {
                  ForEach(commands, id: \.self) { cmd in
                    HStack(spacing: 6) {
                      Text(cmd)
                        .font(.ui(.callout, .medium, mono: true))
                        .foregroundStyle(NativePalette.textPrimary)
                        .lineLimit(1)
                      Button {
                        removeCommand(cmd)
                      } label: {
                        PhosphorIcon(.x, size: .xs)
                          .foregroundStyle(NativePalette.textTertiary)
                          .frame(width: 14, height: 14)
                          .contentShape(Rectangle())
                      }
                      .buttonStyle(.plain)
                    }
                    .padding(.leading, 8)
                    .padding(.trailing, 6)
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

              VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                  NativeTextField(
                    model.L("如 flutter", "e.g. flutter"),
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
                  HStack(alignment: .top, spacing: 6) {
                    PhosphorIcon(.warning, size: .sm)
                      .foregroundStyle(NativePalette.danger)
                      .padding(.top, 2)
                    Text(message)
                      .font(.ui(.subheadline))
                      .foregroundStyle(NativePalette.danger)
                  }
                }
              }

              HStack(spacing: 8) {
                if !availableSuggestions.isEmpty {
                  Button {
                    NativeMotion.run(NativeMotion.disclosure, reduceMotion: reduceMotion) {
                      showSuggestions.toggle()
                    }
                  } label: {
                    HStack(spacing: 4) {
                      Text(model.L("建议", "Suggestions"))
                      NativeDisclosureChevron(isExpanded: showSuggestions, size: .xs)
                    }
                  }
                  .buttonStyle(NativeRowActionButtonStyle(subtle: true))
                }

                Spacer()

                if !isDefault {
                  Button(model.L("恢复默认", "Reset")) {
                    NativeMotion.run(NativeMotion.selection, reduceMotion: reduceMotion) {
                      commands = HostMCPCommandPolicy.defaultAllowedCommands
                    }
                    draft = ""
                    onCommit(model.L("已恢复默认", "Reset to defaults"))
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
                        PhosphorIcon(.plus, size: .xs)
                          .foregroundStyle(NativePalette.textSecondary)
                        Text(cmd)
                          .font(.ui(.subheadline, mono: true))
                          .foregroundStyle(NativePalette.textSecondary)
                          .lineLimit(1)
                      }
                      .padding(.horizontal, 8)
                      .padding(.vertical, 4)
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
          model.L("添加 MCP", "Add MCP Server"),
          onClose: onCancel
        )

        VStack(alignment: .leading, spacing: 12) {
          NativeSection {
            NativeSettingRow(model.L("名称", "Name")) {
              NativeTextField(
                model.L("如 chrome_devtools", "e.g. chrome_devtools"),
                text: $name,
                monospaced: true
              )
              .frame(width: NativeMetrics.controlWidth)
            }

            NativeDivider()

            NativeSettingRow(model.L("连接方式", "Transport")) {
              NativeSegmentedControl(
                selection: $transport,
                options: [
                  .init(value: .stdio, title: "STDIO"),
                  .init(value: .http, title: "HTTP"),
                ]
              )
            }

            NativeDivider()

            if transport == .stdio {
              NativeSettingRow(model.L("启动命令", "Command")) {
                NativeTextField(
                  model.L("如 npx", "e.g. npx"),
                  text: $command,
                  monospaced: true
                )
                .frame(width: NativeMetrics.controlWidth)
              }

              NativeDivider()

              NativeSettingRow(model.L("参数", "Arguments")) {
                NativeTextField(
                  model.L("可选，空格分隔", "Optional, space-separated"),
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

            NativeDivider()

            NativeSettingRow(model.L("每次都询问", "Always ask")) {
              Toggle("", isOn: $requireApprovalForAll)
                .nativeSwitchStyle()
                .labelsHidden()
            }
          }

          if isDuplicateName {
            Text(model.L("名称已被使用", "That name is taken"))
              .font(.ui(.subheadline))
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
          model.L("添加命令", "Add Command"),
          onClose: onCancel
        )

        VStack(alignment: .leading, spacing: 12) {
          NativeSection {
            NativeSettingRow(model.L("名称", "Name")) {
              NativeTextField(
                model.L("如 my_cli_status", "e.g. my_cli_status"),
                text: $name,
                monospaced: true
              )
              .frame(width: NativeMetrics.controlWidth)
            }

            NativeDivider()

            NativeSettingRow(model.L("分组", "Group")) {
              NativeTextField("custom", text: $group, monospaced: true)
                .frame(width: NativeMetrics.controlWidth)
            }

            NativeDivider()

            NativeSettingRow(model.L("说明", "Description")) {
              NativeTextField(
                model.L("可选，告诉 AI 何时使用", "Optional, tells AI when to use it"),
                text: $descriptionText
              )
              .frame(width: NativeMetrics.controlWidth)
            }

            NativeDivider()

            NativeSettingRow(model.L("命令", "Command")) {
              NativeTextField(
                model.L("如 terminal-browser", "e.g. terminal-browser"),
                text: $command,
                monospaced: true
              )
              .frame(width: NativeMetrics.controlWidth)
            }

            NativeDivider()

            NativeSettingRow(model.L("参数", "Arguments")) {
              NativeTextField(
                model.L("可选，空格分隔", "Optional, space-separated"),
                text: $fixedArguments,
                monospaced: true
              )
              .frame(width: NativeMetrics.controlWidth)
            }

            NativeDivider()

            NativeSettingRow(model.L("只读", "Read-only")) {
              Toggle("", isOn: $readOnly)
                .nativeSwitchStyle()
                .labelsHidden()
            }
          }

          if isDuplicateName {
            Text(model.L("名称已被使用", "That name is taken"))
              .font(.ui(.subheadline))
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
