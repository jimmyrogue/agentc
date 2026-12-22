#if os(macOS) && canImport(SwiftUI) && canImport(AppKit)
  import AgentIsolation
  import AppKit
  import SwiftUI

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
                .init(
                  value: .config,
                  title: model.L("能力与白名单", "Capabilities & Allowlist")
                ),
                .init(
                  value: .traces,
                  title: model.L("调用追踪", "Call Traces")
                ),
              ],
              horizontalPadding: 0
            )

            Group {
              switch model.hostMCPTab {
              case .config:
                if hasActiveWorkspace {
                  HostMCPConfigEditorView(model: model)
                } else {
                  NativeSection {
                    NativeEmptyState(
                      icon: "folder.badge.plus",
                      title: model.L("尚未选择项目", "No Workspace Selected"),
                      subtitle: model.L(
                        "宿主机 MCP 的能力包、命令白名单与外部服务器按项目保存。添加一个项目即可开始配置。",
                        "Host MCP capability packs, command allowlists, and external servers are saved per workspace. Add a workspace to configure."
                      ),
                      primaryTitle: model.L("添加项目…", "Add Workspace…"),
                      primaryAction: {
                        Task { await model.pickAndAddWorkspace() }
                      }
                    )
                  }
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

          NativeBadge(text: "devtools", color: NativePalette.accent)

          if hasActiveWorkspace {
            NativeBadge(
              text: isHostMCPEnabled
                ? model.L("已启用", "Enabled")
                : model.L("已关闭", "Disabled"),
              color: isHostMCPEnabled ? NativePalette.success : NativePalette.textTertiary
            )
          }
        }

        Spacer(minLength: 8)

        HStack(spacing: 8) {
          if !availableWorkspaces.isEmpty {
            NativeDropdown(
              selection: workspaceBinding,
              options: workspaceOptions,
              leadingIcon: "folder",
              dialogTitle: model.L("切换项目", "Switch Project")
            )
            .frame(width: 188)
          }

          if hasActiveWorkspace {
            Button {
              model.openProjectSettings(.tools)
            } label: {
              HStack(spacing: 4) {
                PhosphorIcon(.slidersHorizontal, size: 12)
                Text(model.L("所有项目设置", "All Settings"))
              }
            }
            .buttonStyle(NativeRowActionButtonStyle(subtle: true))
          }
        }
      }
      .frame(height: 54)
    }
  }

  struct HostMCPConfigEditorView: View {
    @Bindable var model: NativeAppModel
    @State private var hostMCPEnabled: Bool = true
    @State private var hostMCPPacks: Set<HostMCPPack> = Set(HostMCPPack.allCases)
    @State private var hostMCPAutoApproveReadOnly: Bool = true
    @State private var hostMCPWriteApprovalPolicy: String = "ask"
    @State private var hostMCPAllowRunCommand: Bool = true
    @State private var hostMCPAllowedCommands: [String] = HostMCPCommandPolicy.defaultAllowedCommands
    @State private var newAllowedCommandDraft: String = ""
    @State private var hostMCPExternalServers: [HostMCPExternalServer] = []
    @State private var hostMCPCustomTools: [HostMCPCustomTool] = []
    @State private var showAddExternalMCPSheet = false
    @State private var showAddCustomToolSheet = false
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
          return .invalid(
            model.L("「\(valid)」已在白名单中", "'\(valid)' is already in the allowlist.")
          )
        }
        return .valid(valid)
      } catch let error as HostMCPCommandPolicyError {
        switch error {
        case .forbiddenExecutable(let name):
          return .invalid(
            model.L(
              "命令「\(name)」被安全策略拦截（禁止放行 Shell、解释器与高危系统命令）",
              "'\(name)' is blocked by security policy (shells and interpreters are not permitted)."
            )
          )
        case .invalidName(let msg):
          return .invalid(
            model.L(
              "命令名格式无效：仅允许纯命令名（字母、数字、-、_、.），不可包含路径或以 '-' 开头",
              msg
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

    var body: some View {
      NativeSection(model.L("内置宿主机 MCP 网关", "Built-in Host MCP Gateway")) {
        HStack(spacing: 12) {
          Image(systemName: "network")
            .font(.system(size: 13.5, weight: .medium))
            .foregroundStyle(NativePalette.accent)
            .frame(width: 24, height: 24)
            .background(
              NativePalette.accentSubtle,
              in: RoundedRectangle(cornerRadius: NativeMetrics.badgeRadius)
            )

          VStack(alignment: .leading, spacing: 2) {
            Text(model.L("启用内置宿主机 MCP (devtools)", "Enable Built-in Host MCP (devtools)"))
              .font(.callout.weight(.medium))
              .foregroundStyle(NativePalette.textPrimary)
            Text(
              model.L(
                "自动注入到 Claude Code 等沙箱代理，安全暴露宿主机结构化能力",
                "Auto-injected for Claude Code and sandbox agents for structured host capabilities"
              )
            )
            .font(.caption)
            .foregroundStyle(NativePalette.textSecondary)
          }

          Spacer(minLength: 8)

          Toggle(
            "",
            isOn: Binding(
              get: { hostMCPEnabled },
              set: {
                hostMCPEnabled = $0
                persistHostMCP(
                  toast: $0
                    ? model.L("已启用内置宿主机 MCP 网关", "Enabled Built-in Host MCP Gateway")
                    : model.L("已关闭内置宿主机 MCP 网关", "Disabled Built-in Host MCP Gateway")
                )
              }
            )
          )
          .toggleStyle(.switch)
          .labelsHidden()
        }
        .padding(.horizontal, NativeMetrics.rowPadH)
        .padding(.vertical, 10)

        if hostMCPEnabled {
          Divider()

          hostMCPPacksSection

          Divider()

          NativeSettingRow(
            model.L("自动放行只读工具", "Auto-Approve Read-Only Tools"),
            subtitle: model.L(
              "查询状态、日志与截图等只读调用无需弹窗即可执行",
              "Allow read-only status, log, and inspection calls without prompting"
            )
          ) {
            Toggle(
              "",
              isOn: Binding(
                get: { hostMCPAutoApproveReadOnly },
                set: {
                  hostMCPAutoApproveReadOnly = $0
                  persistHostMCP(
                    toast: $0
                      ? model.L("已开启只读工具自动放行", "Enabled read-only auto-approval")
                      : model.L("已关闭只读工具自动放行", "Disabled read-only auto-approval")
                  )
                }
              )
            )
            .toggleStyle(.switch)
            .labelsHidden()
          }

          Divider()

          NativeSettingRow(
            model.L("写入工具审批策略", "Write Tool Approval Policy"),
            subtitle: model.L(
              "控制提交代码、修改状态等写入类调用的审批方式",
              "Approval policy for mutating tools"
            )
          ) {
            NativeSegmentedControl(
              selection: Binding(
                get: { hostMCPWriteApprovalPolicy },
                set: {
                  hostMCPWriteApprovalPolicy = $0
                  persistHostMCP(
                    toast: model.L("已更新 MCP 写入审批策略", "Updated Host MCP write approval policy")
                  )
                }
              ),
              options: [
                .init(value: "ask", title: model.L("每次询问", "Ask")),
                .init(value: "session", title: model.L("本会话允许", "Session")),
                .init(value: "always", title: model.L("永久允许", "Always")),
                .init(value: "deny", title: model.L("拒绝", "Deny")),
              ]
            )
          }

          Divider()

          hostMCPRunCommandSection

          Divider()

          hostMCPQuickPresetsSection

          Divider()

          hostMCPExternalServersSection

          Divider()

          hostMCPCustomToolsSection
        }
      }
      .onAppear {
        loadFromModel()
      }
      .onChange(of: model.project?.workspacePath) { _, _ in
        newAllowedCommandDraft = ""
        loadFromModel()
      }
      .onChange(of: model.project?.settings.agent?.hostMCP) { _, _ in
        loadFromModel()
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
              toast: model.L("已添加外部 MCP：\(server.name)", "Added external MCP: \(server.name)")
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
              toast: model.L("已添加自定义工具：\(tool.name)", "Added custom tool: \(tool.name)")
            )
          }
        )
      }
    }

    // MARK: - Built-in Capability Packs

    @ViewBuilder
    private var hostMCPPacksSection: some View {
      VStack(spacing: 0) {
        HStack {
          Text(model.L("能力包", "Capability Packs"))
            .font(.caption.weight(.medium))
            .foregroundStyle(NativePalette.textSecondary)
          Spacer()
          Text("\(hostMCPPacks.count)/\(HostMCPPack.allCases.count)")
            .font(.caption2.monospacedDigit())
            .foregroundStyle(NativePalette.textTertiary)
        }
        .padding(.horizontal, NativeMetrics.rowPadH)
        .padding(.top, 8)
        .padding(.bottom, 4)

        ForEach(Array(HostMCPPack.allCases.enumerated()), id: \.element.rawValue) { idx, pack in
          if idx > 0 {
            Divider().padding(.leading, NativeMetrics.rowPadH)
          }
          let packInfo = hostMCPPackDescription(pack)
          let isEnabled = hostMCPPacks.contains(pack)
          HStack(spacing: 12) {
            Image(systemName: packInfo.icon)
              .font(.system(size: 13, weight: .medium))
              .foregroundStyle(isEnabled ? NativePalette.textPrimary : NativePalette.textTertiary)
              .frame(width: 24, height: 24)
              .background(
                NativePalette.surfaceSubtle,
                in: RoundedRectangle(cornerRadius: NativeMetrics.badgeRadius)
              )

            VStack(alignment: .leading, spacing: 1.5) {
              Text(pack.displayName)
                .font(.callout.weight(.medium))
                .foregroundStyle(NativePalette.textPrimary)
              Text(packInfo.subtitle)
                .font(.caption)
                .foregroundStyle(NativePalette.textSecondary)
                .lineLimit(1)
            }

            Spacer(minLength: 8)

            Toggle(
              "",
              isOn: Binding(
                get: { isEnabled },
                set: { enabled in
                  if enabled {
                    hostMCPPacks.insert(pack)
                  } else {
                    hostMCPPacks.remove(pack)
                  }
                  persistHostMCP(
                    toast: enabled
                      ? model.L("已启用 \(pack.displayName) 能力包", "Enabled \(pack.displayName) pack")
                      : model.L("已关闭 \(pack.displayName) 能力包", "Disabled \(pack.displayName) pack")
                  )
                }
              )
            )
            .toggleStyle(.switch)
            .labelsHidden()
          }
          .padding(.horizontal, NativeMetrics.rowPadH)
          .padding(.vertical, 8)
        }
      }
    }

    // MARK: - Allowlisted CLI Runner (run_command)

    @ViewBuilder
    private var hostMCPRunCommandSection: some View {
      VStack(alignment: .leading, spacing: 0) {
        HStack(spacing: 12) {
          Image(systemName: "terminal")
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(hostMCPAllowRunCommand ? NativePalette.enji : NativePalette.textTertiary)
            .frame(width: 24, height: 24)
            .background(
              hostMCPAllowRunCommand ? NativePalette.enji.opacity(0.11) : NativePalette.surfaceSubtle,
              in: RoundedRectangle(cornerRadius: NativeMetrics.badgeRadius)
            )

          VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
              Text(model.L("受控命令行白名单", "Allowlisted CLI Runner"))
                .font(.callout.weight(.medium))
                .foregroundStyle(NativePalette.textPrimary)
              NativeBadge(text: "run_command", color: NativePalette.enji)
            }
            Text(
              model.L(
                "无 Shell 直调白名单工具，按子命令前缀审批，自动拦截 bash/sh/python/osascript 等解释器",
                "Direct shell-free execution of allowlisted CLIs with subcommand-prefix approval; shells and interpreters are blocked"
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
                    ? model.L("已开启受控命令行 (run_command)", "Enabled allowlisted CLI runner (run_command)")
                    : model.L("已关闭受控命令行 (run_command)", "Disabled allowlisted CLI runner (run_command)")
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
          VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
              Text(model.L("已放行命令", "Allowed Commands"))
                .font(.caption.weight(.medium))
                .foregroundStyle(NativePalette.textSecondary)
              Text("\(hostMCPAllowedCommands.count)")
                .font(.caption2.monospacedDigit())
                .foregroundStyle(NativePalette.textTertiary)
              Spacer()
              Button(model.L("恢复默认", "Reset Defaults")) {
                resetAllowedCommandsToDefaults()
              }
              .buttonStyle(NativeRowActionButtonStyle(subtle: true))
              .disabled(isDefaultAllowedCommands)
            }

            if hostMCPAllowedCommands.isEmpty {
              Text(
                model.L(
                  "当前白名单为空，所有 run_command 调用都将被拒绝。",
                  "Allowlist is empty; all run_command calls will be denied."
                )
              )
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
                  model.L("输入命令名，如 flutter、pod…", "Add executable, e.g. flutter, pod…"),
                  text: $newAllowedCommandDraft,
                  monospaced: true
                ) {
                  commitNewAllowedCommand()
                }

                Button {
                  commitNewAllowedCommand()
                } label: {
                  HStack(spacing: 4) {
                    PhosphorIcon(.plus, size: 11)
                    Text(model.L("添加", "Add"))
                  }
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

            if !availableSuggestedCommands.isEmpty {
              VStack(alignment: .leading, spacing: 6) {
                Text(model.L("快捷添加常用工具", "Suggested Tools"))
                  .font(.caption2.weight(.medium))
                  .foregroundStyle(NativePalette.textTertiary)

                FlowTokenWrap(spacing: 6) {
                  ForEach(availableSuggestedCommands, id: \.self) { cmd in
                    suggestedCommandChip(cmd)
                  }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
              }
            }
          }
          .padding(.horizontal, NativeMetrics.rowPadH)
          .padding(.bottom, 12)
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
        .help(model.L("移出白名单", "Remove from allowlist"))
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
      .help(model.L("将 \(command) 加入白名单", "Add \(command) to allowlist"))
    }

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
      persistHostMCP(
        toast: model.L("已放行命令：\(valid)", "Allowed command: \(valid)")
      )
    }

    private func removeAllowedCommand(_ command: String) {
      guard hostMCPAllowedCommands.contains(command) else { return }
      NativeMotion.run(NativeMotion.selection, reduceMotion: reduceMotion) {
        hostMCPAllowedCommands.removeAll { $0 == command }
      }
      persistHostMCP(
        toast: model.L("已移出白名单：\(command)", "Removed command: \(command)")
      )
    }

    private func resetAllowedCommandsToDefaults() {
      guard !isDefaultAllowedCommands else { return }
      NativeMotion.run(NativeMotion.selection, reduceMotion: reduceMotion) {
        hostMCPAllowedCommands = HostMCPCommandPolicy.defaultAllowedCommands
      }
      newAllowedCommandDraft = ""
      persistHostMCP(
        toast: model.L("已恢复默认命令白名单", "Reset command allowlist to defaults")
      )
    }

    // MARK: - Quick Extension Presets

    private var isTerminalBrowserPresetEnabled: Bool {
      hostMCPCustomTools.contains { $0.group == HostMCPExtensionPresetCatalog.terminalBrowserGroup }
    }

    private var isChromeDevToolsPresetEnabled: Bool {
      hostMCPExternalServers.contains { $0.name == "chrome_devtools" }
    }

    private var isXcodeIDEPresetEnabled: Bool {
      hostMCPExternalServers.contains { $0.name == "xcode_ide" }
    }

    private var enabledExtensionPresetCount: Int {
      (isTerminalBrowserPresetEnabled ? 1 : 0)
        + (isChromeDevToolsPresetEnabled ? 1 : 0)
        + (isXcodeIDEPresetEnabled ? 1 : 0)
    }

    @ViewBuilder
    private var hostMCPQuickPresetsSection: some View {
      VStack(spacing: 0) {
        HStack {
          Text(model.L("快捷扩展预设", "Quick Extension Presets"))
            .font(.caption.weight(.medium))
            .foregroundStyle(NativePalette.textSecondary)
          Spacer()
          Text("\(enabledExtensionPresetCount)/3")
            .font(.caption2.monospacedDigit())
            .foregroundStyle(NativePalette.textTertiary)
        }
        .padding(.horizontal, NativeMetrics.rowPadH)
        .padding(.top, 8)
        .padding(.bottom, 4)

        hostMCPPresetRow(
          icon: "rectangle.split.2x1",
          title: "terminal-browser",
          subtitle: model.L(
            "分屏浏览器与页面交互（4 个受控 CLI 工具，自动屏蔽 shutdown / 清缓存）",
            "Split terminal browser & page actions (4 guarded CLI tools)"
          ),
          isOn: Binding(
            get: { isTerminalBrowserPresetEnabled },
            set: { toggleTerminalBrowserPreset($0) }
          )
        )

        Divider().padding(.leading, NativeMetrics.rowPadH)

        hostMCPPresetRow(
          icon: "globe",
          title: "Chrome DevTools MCP",
          subtitle: model.L(
            "npx -y chrome-devtools-mcp@latest · 深度网页调试/网络/控制台",
            "Full browser automation, console & network inspection"
          ),
          isOn: Binding(
            get: { isChromeDevToolsPresetEnabled },
            set: {
              toggleExternalServerPreset(
                server: HostMCPExtensionPresetCatalog.chromeDevToolsServer(),
                displayName: "Chrome DevTools MCP",
                enable: $0
              )
            }
          )
        )

        Divider().padding(.leading, NativeMetrics.rowPadH)

        hostMCPPresetRow(
          icon: "hammer.circle",
          title: "Xcode IDE (mcpbridge)",
          subtitle: model.L(
            "xcrun mcpbridge · 桥接 Xcode 官方 IDE MCP 能力",
            "Bridge official Xcode IDE MCP capabilities"
          ),
          isOn: Binding(
            get: { isXcodeIDEPresetEnabled },
            set: {
              toggleExternalServerPreset(
                server: HostMCPExtensionPresetCatalog.xcodeIDEServer(),
                displayName: "Xcode IDE (mcpbridge)",
                enable: $0
              )
            }
          )
        )
      }
    }

    private func hostMCPPresetRow(
      icon: String,
      title: String,
      subtitle: String,
      isOn: Binding<Bool>
    ) -> some View {
      HStack(spacing: 12) {
        Image(systemName: icon)
          .font(.system(size: 13, weight: .medium))
          .foregroundStyle(isOn.wrappedValue ? NativePalette.accent : NativePalette.textTertiary)
          .frame(width: 24, height: 24)
          .background(
            isOn.wrappedValue ? NativePalette.accentSubtle : NativePalette.surfaceSubtle,
            in: RoundedRectangle(cornerRadius: NativeMetrics.badgeRadius)
          )

        VStack(alignment: .leading, spacing: 1.5) {
          Text(title)
            .font(.callout.weight(.medium))
            .foregroundStyle(NativePalette.textPrimary)
          Text(subtitle)
            .font(.caption)
            .foregroundStyle(NativePalette.textSecondary)
            .lineLimit(2)
        }

        Spacer(minLength: 8)

        Toggle("", isOn: isOn)
          .toggleStyle(.switch)
          .labelsHidden()
      }
      .padding(.horizontal, NativeMetrics.rowPadH)
      .padding(.vertical, 8)
    }

    // MARK: - External MCP Servers

    @ViewBuilder
    private var hostMCPExternalServersSection: some View {
      VStack(spacing: 0) {
        HStack(spacing: 8) {
          Text(model.L("外部宿主机 MCP 聚合", "External MCP Servers"))
            .font(.caption.weight(.medium))
            .foregroundStyle(NativePalette.textSecondary)
          if !hostMCPExternalServers.isEmpty {
            Text("\(hostMCPExternalServers.count)")
              .font(.caption2.monospacedDigit())
              .foregroundStyle(NativePalette.textTertiary)
          }
          Spacer()
          Button {
            showAddExternalMCPSheet = true
          } label: {
            HStack(spacing: 4) {
              PhosphorIcon(.plus, size: 11)
              Text(model.L("添加", "Add"))
            }
          }
          .buttonStyle(NativeRowActionButtonStyle(subtle: true))
        }
        .padding(.horizontal, NativeMetrics.rowPadH)
        .padding(.top, 8)
        .padding(.bottom, hostMCPExternalServers.isEmpty ? 6 : 4)

        if hostMCPExternalServers.isEmpty {
          Text(
            model.L(
              "暂无外部 MCP 服务器，可开启上方预设或手动添加 stdio / HTTP 服务器。",
              "No external MCP servers configured. Enable a preset above or add a stdio/HTTP server."
            )
          )
          .font(.caption)
          .foregroundStyle(NativePalette.textTertiary)
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(.horizontal, NativeMetrics.rowPadH)
          .padding(.bottom, 10)
        } else {
          ForEach(Array(hostMCPExternalServers.enumerated()), id: \.offset) { idx, server in
            if idx > 0 {
              Divider().padding(.leading, NativeMetrics.rowPadH)
            }
            let preview = externalServerPreview(server)
            let isEnabled = server.effectiveEnabled
            HStack(spacing: 10) {
              VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                  Text(server.name)
                    .font(.caption.monospaced().weight(.semibold))
                    .foregroundStyle(isEnabled ? NativePalette.textPrimary : NativePalette.textTertiary)
                    .lineLimit(1)
                  NativeBadge(
                    text: server.transport == .stdio ? "STDIO" : "HTTP",
                    color: server.transport == .stdio ? NativePalette.accent : NativePalette.info
                  )
                  if server.requireApprovalForAll == true {
                    NativeBadge(
                      text: model.L("全部审批", "Approval"),
                      color: NativePalette.warning
                    )
                  }
                }
                if !preview.isEmpty {
                  Text(preview)
                    .font(.caption2.monospaced())
                    .foregroundStyle(NativePalette.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(preview)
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
                        ? model.L("已启用外部 MCP：\(server.name)", "Enabled external MCP: \(server.name)")
                        : model.L("已暂停外部 MCP：\(server.name)", "Disabled external MCP: \(server.name)")
                    )
                  }
                )
              )
              .toggleStyle(.switch)
              .labelsHidden()

              Button {
                guard hostMCPExternalServers.indices.contains(idx) else { return }
                let removed = hostMCPExternalServers.remove(at: idx)
                persistHostMCP(
                  toast: model.L("已移除外部 MCP：\(removed.name)", "Removed external MCP: \(removed.name)")
                )
              } label: {
                PhosphorIcon(.trash, size: 12)
              }
              .buttonStyle(NativeRowActionButtonStyle(subtle: true))
              .help(model.L("移除服务器", "Remove server"))
            }
            .padding(.horizontal, NativeMetrics.rowPadH)
            .padding(.vertical, 8)
            .opacity(isEnabled ? 1.0 : 0.72)
          }
        }
      }
    }

    // MARK: - Custom CLI Tools

    @ViewBuilder
    private var hostMCPCustomToolsSection: some View {
      VStack(spacing: 0) {
        HStack(spacing: 8) {
          Text(model.L("自定义 CLI 工具", "Custom CLI Tools"))
            .font(.caption.weight(.medium))
            .foregroundStyle(NativePalette.textSecondary)
          if !hostMCPCustomTools.isEmpty {
            Text("\(hostMCPCustomTools.count)")
              .font(.caption2.monospacedDigit())
              .foregroundStyle(NativePalette.textTertiary)
          }
          Spacer()
          Button {
            showAddCustomToolSheet = true
          } label: {
            HStack(spacing: 4) {
              PhosphorIcon(.plus, size: 11)
              Text(model.L("添加", "Add"))
            }
          }
          .buttonStyle(NativeRowActionButtonStyle(subtle: true))
        }
        .padding(.horizontal, NativeMetrics.rowPadH)
        .padding(.top, 8)
        .padding(.bottom, hostMCPCustomTools.isEmpty ? 6 : 4)

        if hostMCPCustomTools.isEmpty {
          Text(
            model.L(
              "暂无自定义 CLI 工具，可开启上方 terminal-browser 预设或手动声明受控命令。",
              "No custom CLI tools configured. Enable terminal-browser above or declare a guarded command."
            )
          )
          .font(.caption)
          .foregroundStyle(NativePalette.textTertiary)
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(.horizontal, NativeMetrics.rowPadH)
          .padding(.bottom, 10)
        } else {
          ForEach(Array(hostMCPCustomTools.enumerated()), id: \.offset) { idx, tool in
            if idx > 0 {
              Divider().padding(.leading, NativeMetrics.rowPadH)
            }
            let preview = customToolPreview(tool)
            let isEnabled = tool.effectiveEnabled
            let isReadOnly = tool.readOnly ?? false
            HStack(spacing: 10) {
              VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                  Text(tool.name)
                    .font(.caption.monospaced().weight(.semibold))
                    .foregroundStyle(isEnabled ? NativePalette.textPrimary : NativePalette.textTertiary)
                    .lineLimit(1)
                  NativeBadge(
                    text: tool.effectiveGroup,
                    color: customToolGroupColor(tool.effectiveGroup)
                  )
                  NativeBadge(
                    text: isReadOnly ? model.L("只读", "Read-only") : model.L("写入", "Write"),
                    color: isReadOnly ? NativePalette.info : NativePalette.warning
                  )
                }
                if !preview.isEmpty {
                  Text(preview)
                    .font(.caption2.monospaced())
                    .foregroundStyle(NativePalette.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(tool.description.isEmpty ? preview : "\(preview)\n\(tool.description)")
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
                        ? model.L("已启用工具：\(tool.name)", "Enabled tool: \(tool.name)")
                        : model.L("已暂停工具：\(tool.name)", "Disabled tool: \(tool.name)")
                    )
                  }
                )
              )
              .toggleStyle(.switch)
              .labelsHidden()

              Button {
                guard hostMCPCustomTools.indices.contains(idx) else { return }
                let removed = hostMCPCustomTools.remove(at: idx)
                persistHostMCP(
                  toast: model.L("已移除工具：\(removed.name)", "Removed tool: \(removed.name)")
                )
              } label: {
                PhosphorIcon(.trash, size: 12)
              }
              .buttonStyle(NativeRowActionButtonStyle(subtle: true))
              .help(model.L("移除工具", "Remove tool"))
            }
            .padding(.horizontal, NativeMetrics.rowPadH)
            .padding(.vertical, 8)
            .opacity(isEnabled ? 1.0 : 0.72)
          }
        }
      }
    }

    // MARK: - Persistence & Helpers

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

    private func hostMCPPackDescription(_ pack: HostMCPPack) -> (icon: String, subtitle: String) {
      switch pack {
      case .git:
        return (
          "arrow.triangle.branch",
          model.L("仓库状态、diff、日志、分支与提交操作", "Repository status, diff, log, branches & commits")
        )
      case .xcode:
        return (
          "hammer",
          model.L("Scheme 发现、xcodebuild 构建与测试", "Scheme discovery, xcodebuild builds & tests")
        )
      case .device:
        return (
          "iphone",
          model.L("iOS 模拟器与真机控制、日志与截图", "iOS simulator & device control, logs & screenshots")
        )
      case .browser:
        return (
          "safari",
          model.L("宿主机浏览器页面操作、检查与截图", "Host browser automation, inspection & screenshots")
        )
      }
    }

    private func toggleTerminalBrowserPreset(_ enable: Bool) {
      if enable {
        var next = hostMCPCustomTools
        var existingNames = Set(next.map(\.name))
        for tool in HostMCPExtensionPresetCatalog.terminalBrowserTools() where !existingNames.contains(tool.name) {
          next.append(tool)
          existingNames.insert(tool.name)
        }
        hostMCPCustomTools = next
      } else {
        hostMCPCustomTools.removeAll { $0.group == HostMCPExtensionPresetCatalog.terminalBrowserGroup }
      }
      persistHostMCP(
        toast: enable
          ? model.L("已启用 terminal-browser 扩展预设", "Enabled terminal-browser preset")
          : model.L("已关闭 terminal-browser 扩展预设", "Disabled terminal-browser preset")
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
          ? model.L("已启用 \(displayName)", "Enabled \(displayName)")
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

    private func customToolGroupColor(_ group: String) -> Color {
      switch group.lowercased() {
      case HostMCPExtensionPresetCatalog.terminalBrowserGroup, "terminal_browser":
        return NativePalette.agentCodex
      case "custom":
        return NativePalette.agentClaude
      default:
        return NativePalette.accent
      }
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

    private var trimmedName: String {
      name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var trimmedCommand: String {
      command.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var trimmedURL: String {
      url.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var isDuplicateName: Bool {
      !trimmedName.isEmpty && existingNames.contains(trimmedName)
    }

    private var canSave: Bool {
      guard !trimmedName.isEmpty, !isDuplicateName else { return false }
      switch transport {
      case .stdio:
        return !trimmedCommand.isEmpty
      case .http:
        return !trimmedURL.isEmpty
      }
    }

    var body: some View {
      VStack(spacing: 0) {
        NativeDialogHeader(
          model.L("添加外部 MCP 服务器", "Add External MCP Server"),
          subtitle: model.L(
            "将宿主机 stdio 或 HTTP MCP 服务器聚合进内置网关",
            "Aggregate a host stdio or HTTP MCP server into the built-in gateway"
          ),
          onClose: onCancel
        )

        VStack(alignment: .leading, spacing: 12) {
          NativeSection {
            NativeSettingRow(model.L("服务器名称", "Server Name")) {
              NativeTextField(
                model.L("例如 chrome_devtools", "e.g. chrome_devtools"),
                text: $name,
                monospaced: true
              )
              .frame(width: NativeMetrics.controlWidth)
            }

            Divider()

            NativeSettingRow(model.L("传输方式", "Transport")) {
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

              NativeSettingRow(model.L("启动参数", "Arguments")) {
                NativeTextField(
                  model.L("空格分隔（可选）", "Space-separated (optional)"),
                  text: $arguments,
                  monospaced: true
                )
                .frame(width: NativeMetrics.controlWidth)
              }
            } else {
              NativeSettingRow(model.L("服务器 URL", "Endpoint URL")) {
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
              model.L("所有工具均需审批", "Require approval for all tools"),
              subtitle: model.L(
                "开启后该服务器暴露的所有工具均按写入策略审批",
                "Route every tool from this server through write approval"
              )
            ) {
              Toggle("", isOn: $requireApprovalForAll)
                .toggleStyle(.switch)
                .labelsHidden()
            }
          }

          if isDuplicateName {
            Text(
              model.L(
                "已存在同名外部 MCP 服务器：\(trimmedName)",
                "An external MCP server named \"\(trimmedName)\" already exists."
              )
            )
            .font(.caption)
            .foregroundStyle(NativePalette.danger)
            .padding(.horizontal, 4)
          }
        }
        .padding(16)

        NativeDialogFooter {
          Button(model.L("取消", "Cancel")) {
            onCancel()
          }
          .buttonStyle(NativeSecondaryButtonStyle())
          .keyboardShortcut(.cancelAction)

          Button(model.L("保存", "Save")) {
            let parsedArgs = arguments.split(whereSeparator: \.isWhitespace).map(String.init)
            let server = HostMCPExternalServer(
              name: trimmedName,
              transport: transport,
              command: transport == .stdio ? trimmedCommand : nil,
              arguments: (transport == .stdio && !parsedArgs.isEmpty) ? parsedArgs : nil,
              url: transport == .http ? trimmedURL : nil,
              enabled: true,
              requireApprovalForAll: requireApprovalForAll ? true : nil
            )
            onSave(server)
          }
          .buttonStyle(NativePrimaryButtonStyle())
          .keyboardShortcut(.defaultAction)
          .disabled(!canSave)
        }
      }
      .frame(width: 480)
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

    private var trimmedName: String {
      name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var trimmedGroup: String {
      group.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var trimmedDescription: String {
      descriptionText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var trimmedCommand: String {
      command.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var isDuplicateName: Bool {
      !trimmedName.isEmpty && existingNames.contains(trimmedName)
    }

    private var canSave: Bool {
      !trimmedName.isEmpty && !trimmedCommand.isEmpty && !isDuplicateName
    }

    var body: some View {
      VStack(spacing: 0) {
        NativeDialogHeader(
          model.L("添加自定义 CLI 工具", "Add Custom CLI Tool"),
          subtitle: model.L(
            "将受控宿主机命令行封装为结构化 MCP 工具",
            "Expose a guarded host CLI command as a structured MCP tool"
          ),
          onClose: onCancel
        )

        VStack(alignment: .leading, spacing: 12) {
          NativeSection {
            NativeSettingRow(model.L("工具名称", "Tool Name")) {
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
                "custom / terminal-browser",
                text: $group,
                monospaced: true
              )
              .frame(width: NativeMetrics.controlWidth)
            }

            Divider()

            NativeSettingRow(model.L("工具描述", "Description")) {
              NativeTextField(
                model.L("向代理说明该工具用途（可选）", "Short description for agents (optional)"),
                text: $descriptionText
              )
              .frame(width: NativeMetrics.controlWidth)
            }

            Divider()

            NativeSettingRow(model.L("宿主机命令", "Host Command")) {
              NativeTextField(
                model.L("例如 terminal-browser 或绝对路径", "e.g. terminal-browser or full path"),
                text: $command,
                monospaced: true
              )
              .frame(width: NativeMetrics.controlWidth)
            }

            Divider()

            NativeSettingRow(model.L("固定前置参数", "Fixed Arguments")) {
              NativeTextField(
                model.L("空格分隔（可选）", "Space-separated (optional)"),
                text: $fixedArguments,
                monospaced: true
              )
              .frame(width: NativeMetrics.controlWidth)
            }

            Divider()

            NativeSettingRow(
              model.L("只读工具", "Read-Only Tool"),
              subtitle: model.L(
                "不会修改宿主机状态，可随只读策略自动放行",
                "Does not mutate host state and respects read-only auto-approval"
              )
            ) {
              Toggle("", isOn: $readOnly)
                .toggleStyle(.switch)
                .labelsHidden()
            }
          }

          if isDuplicateName {
            Text(
              model.L(
                "已存在同名自定义工具：\(trimmedName)",
                "A custom tool named \"\(trimmedName)\" already exists."
              )
            )
            .font(.caption)
            .foregroundStyle(NativePalette.danger)
            .padding(.horizontal, 4)
          }
        }
        .padding(16)

        NativeDialogFooter {
          Button(model.L("取消", "Cancel")) {
            onCancel()
          }
          .buttonStyle(NativeSecondaryButtonStyle())
          .keyboardShortcut(.cancelAction)

          Button(model.L("保存", "Save")) {
            let parsedArgs = fixedArguments.split(whereSeparator: \.isWhitespace).map(String.init)
            let resolvedDesc = trimmedDescription.isEmpty ? "Run \(trimmedCommand)" : trimmedDescription
            let tool = HostMCPCustomTool(
              name: trimmedName,
              group: trimmedGroup.isEmpty ? nil : trimmedGroup,
              description: resolvedDesc,
              command: trimmedCommand,
              fixedArguments: parsedArgs.isEmpty ? nil : parsedArgs,
              readOnly: readOnly,
              destructive: false,
              enabled: true
            )
            onSave(tool)
          }
          .buttonStyle(NativePrimaryButtonStyle())
          .keyboardShortcut(.defaultAction)
          .disabled(!canSave)
        }
      }
      .frame(width: 480)
      .fixedSize(horizontal: false, vertical: true)
      .background(NativePalette.canvas)
    }
  }
#endif
