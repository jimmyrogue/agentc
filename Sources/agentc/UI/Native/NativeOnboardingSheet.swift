#if os(macOS) && canImport(SwiftUI) && canImport(AppKit)
  import SwiftUI

  struct NativeOnboardingSheet: View {
    @Bindable var model: NativeAppModel

    private var setupReady: Bool {
      model.setupStatus?.ready == true
    }

    private var setupRunning: Bool {
      model.setupStatus?.running == true || model.isPreparingSetup
    }

    private var firstWorkspace: WorkspaceSummary? {
      model.workspaces?.workspaces.first
    }

    var body: some View {
      VStack(alignment: .leading, spacing: 18) {
        // Header
        HStack(spacing: 12) {
          Text("ac")
            .font(.system(size: 18, weight: .bold, design: .monospaced))
            .foregroundStyle(.white)
            .frame(width: 44, height: 44)
            .background(
              RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(Color(red: 0.13, green: 0.13, blue: 0.15))
            )

          VStack(alignment: .leading, spacing: 3) {
            Text(model.L("欢迎使用 agentc", "Welcome to agentc"))
              .font(.title3.weight(.semibold))
              .foregroundStyle(NativePalette.textPrimary)
            Text(
              model.L(
                "在独立 Linux 虚拟机中安全运行 AI 编程助手，正在为你自动完成首次配置。",
                "Run AI coding agents inside an isolated Linux VM. Setting up automatically."
              )
            )
            .font(.caption)
            .foregroundStyle(NativePalette.textSecondary)
          }

          Spacer()
        }

        // Card 1: Automatic Runtime Setup
        onboardingCard {
          VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
              if setupReady {
                Image(systemName: "checkmark.circle.fill")
                  .foregroundStyle(NativePalette.success)
                Text(model.L("Linux 运行环境已就绪", "Linux Runtime Ready"))
                  .font(.callout.weight(.semibold))
              } else if setupRunning {
                ProgressView()
                  .controlSize(.small)
                let stepText = model.setupStatus?.currentStep.map { model.setupStepLabel($0) }
                Text(
                  stepText.map {
                    model.L("正在自动准备：\($0)…", "Preparing automatically: \($0)…")
                  } ?? model.L("正在自动准备运行环境…", "Preparing runtime automatically…")
                )
                .font(.callout.weight(.semibold))
              } else if model.setupStatus?.error != nil {
                Image(systemName: "exclamationmark.triangle.fill")
                  .foregroundStyle(NativePalette.danger)
                Text(model.L("部分运行文件下载失败", "Some runtime files failed to download"))
                  .font(.callout.weight(.semibold))
              } else {
                Image(systemName: "sparkles")
                  .foregroundStyle(NativePalette.accent)
                Text(model.L("运行环境准备", "Runtime Preparation"))
                  .font(.callout.weight(.semibold))
              }

              Spacer()

              if !setupReady && !setupRunning {
                Button(model.L("重试", "Retry")) {
                  Task { await model.prepareSetup() }
                }
                .buttonStyle(NativeSecondaryButtonStyle())
              }
            }

            if let items = model.setupStatus?.items, !items.isEmpty {
              HStack(spacing: 7) {
                ForEach(items, id: \.id) { item in
                  let isCurrent = setupRunning && model.setupStatus?.currentStep == item.id && !item.installed
                  HStack(spacing: 5) {
                    if item.installed {
                      Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(NativePalette.success)
                        .font(.caption)
                    } else if isCurrent {
                      ProgressView()
                        .controlSize(.mini)
                    } else {
                      Image(systemName: "circle.dashed")
                        .foregroundStyle(NativePalette.textTertiary)
                        .font(.caption)
                    }
                    Text(model.setupStepLabel(item.id))
                      .font(.caption)
                      .foregroundStyle(item.installed || isCurrent ? NativePalette.textPrimary : NativePalette.textSecondary)
                  }
                  .padding(.horizontal, 8)
                  .padding(.vertical, 3.5)
                  .background(NativePalette.surfaceSubtle, in: Capsule())
                }
              }
            }

            if let err = model.setupStatus?.error, !err.isEmpty {
              VStack(alignment: .leading, spacing: 6) {
                Text(err)
                  .font(.caption)
                  .foregroundStyle(NativePalette.danger)
                  .lineLimit(3)
                HStack(spacing: 8) {
                  Button(model.L("配置网络代理", "Configure Network Proxy")) {
                    model.dismissOnboarding(markCompleted: false)
                    model.route = .proxy
                  }
                  .buttonStyle(NativeSecondaryButtonStyle())
                  if let detected = model.detectedProxySources.first {
                    Button(
                      model.L(
                        "一键导入 \(detected.appName) 并重试",
                        "Import \(detected.appName) & Retry"
                      )
                    ) {
                      Task {
                        await model.importDetectedProxy(detected)
                        await model.prepareSetup()
                      }
                    }
                    .buttonStyle(NativeSecondaryButtonStyle())
                  }
                }
              }
            }
          }
        }

        // Card 2: Automatic Local Integration
        onboardingCard {
          VStack(spacing: 0) {
            HStack(spacing: 12) {
              VStack(alignment: .leading, spacing: 2) {
                Text(model.L("命令行工具 (agentc)", "CLI Command (agentc)"))
                  .font(.callout.weight(.medium))
                Text(cliSubtitle)
                  .font(.caption)
                  .foregroundStyle(NativePalette.textSecondary)
              }
              Spacer()
              if let cli = model.cliStatus {
                if !cli.installed {
                  Button(model.L("自动安装", "Install CLI")) {
                    model.installCLILink()
                  }
                  .buttonStyle(NativeSecondaryButtonStyle())
                } else if !cli.inShellPath {
                  Button(model.L("写入 PATH", "Add to PATH")) {
                    model.addCLIToShellProfile()
                  }
                  .buttonStyle(NativeSecondaryButtonStyle())
                } else {
                  NativeBadge(text: model.L("已就绪", "Ready"), color: NativePalette.success)
                }
              }
            }
            .padding(.bottom, 10)

            Divider()

            HStack(spacing: 12) {
              VStack(alignment: .leading, spacing: 2) {
                Text(model.L("默认启动终端", "Default Terminal"))
                  .font(.callout.weight(.medium))
                Text(model.L("已自动选择本机可用终端", "Auto-selected from installed terminals"))
                  .font(.caption)
                  .foregroundStyle(NativePalette.textSecondary)
              }
              Spacer()
              NativeDropdown(
                selection: Binding(
                  get: { model.terminals?.selectedTerminal ?? "terminal" },
                  set: { model.selectTerminal(id: $0) }
                ),
                options: (model.terminals?.terminals ?? []).map {
                  .init(value: $0.id, title: $0.name)
                },
                placeholder: "Terminal"
              )
              .frame(width: 170)
            }
            .padding(.vertical, 10)

            if let login = model.launchAtLogin, login.available {
              Divider()
              HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                  Text(model.L("开机自动启动", "Launch at Login"))
                    .font(.callout.weight(.medium))
                  Text(model.L("常驻菜单栏，随时一键启动工作区", "Stay in the menu bar for instant workspace launch"))
                    .font(.caption)
                    .foregroundStyle(NativePalette.textSecondary)
                }
                Spacer()
                Toggle(
                  "",
                  isOn: Binding(
                    get: { login.enabled },
                    set: { model.setLaunchAtLogin($0) }
                  )
                )
                .labelsHidden()
                .toggleStyle(.switch)
              }
              .padding(.top, 10)
            }
          }
        }

        // Card 3: First Workspace
        onboardingCard {
          VStack(alignment: .leading, spacing: 10) {
            HStack {
              VStack(alignment: .leading, spacing: 2) {
                Text(model.L("第一个工作区", "First Workspace"))
                  .font(.callout.weight(.semibold))
                Text(
                  model.L(
                    "只会将所选文件夹挂载进虚拟机，你 Mac 上的其他文件始终保持隔离。",
                    "Only the selected folder is mounted inside the VM; your other Mac files stay isolated."
                  )
                )
                .font(.caption)
                .foregroundStyle(NativePalette.textSecondary)
              }
              Spacer()
            }

            if let ws = firstWorkspace {
              HStack(spacing: 8) {
                Image(systemName: "checkmark.circle.fill")
                  .foregroundStyle(NativePalette.success)
                VStack(alignment: .leading, spacing: 1) {
                  Text(ws.name)
                    .font(.callout.weight(.medium))
                  Text(model.shortenPath(ws.path))
                    .font(.caption.monospaced())
                    .foregroundStyle(NativePalette.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                }
                Spacer()
                Button(model.L("换一个…", "Add Another…")) {
                  Task { await model.pickAndAddWorkspace() }
                }
                .buttonStyle(NativeSecondaryButtonStyle())
              }
            } else {
              HStack(spacing: 8) {
                Button {
                  Task { await model.pickAndAddWorkspace() }
                } label: {
                  Label(model.L("选择项目文件夹…", "Choose Project Folder…"), systemImage: "folder.badge.plus")
                }
                .buttonStyle(NativeSecondaryButtonStyle())

                Button {
                  Task { await model.createPlaygroundWorkspace() }
                } label: {
                  Label(model.L("一键创建体验沙箱", "Create Playground Sandbox"), systemImage: "sparkles")
                }
                .buttonStyle(NativeSecondaryButtonStyle())
              }
            }
          }
        }

        // Footer
        HStack(spacing: 10) {
          if let detected = model.detectedProxySources.first, model.proxyStatus?.enabled != true {
            Button {
              Task {
                await model.importDetectedProxy(detected)
              }
            } label: {
              HStack(spacing: 5) {
                Image(systemName: "network")
                  .font(.caption)
                Text(
                  model.L(
                    "可选：导入 \(detected.appName) 代理（\(detected.nodeCount) 节点）",
                    "Optional: Import \(detected.appName) (\(detected.nodeCount) nodes)"
                  )
                )
                .font(.caption)
              }
              .foregroundStyle(NativePalette.accent)
            }
            .buttonStyle(.plain)
          } else {
            Text(model.L("网络代理为可选项，稍后可随时在侧栏配置。", "Network proxy is optional and can be configured anytime."))
              .font(.caption)
              .foregroundStyle(NativePalette.textTertiary)
          }

          Spacer()

          Button(
            setupRunning
              ? model.L("后台继续并进入", "Continue in Background")
              : model.L("开始使用", "Get Started")
          ) {
            model.dismissOnboarding(markCompleted: true)
          }
          .buttonStyle(NativePrimaryButtonStyle())
          .keyboardShortcut(.defaultAction)
        }
      }
      .padding(22)
      .frame(width: 540)
      .background(NativePalette.canvas)
    }

    private var cliSubtitle: String {
      guard let cli = model.cliStatus else {
        return model.L("检测中…", "Checking…")
      }
      if cli.installed && cli.inShellPath {
        return model.L("已链接至 ~/.local/bin/agentc，可在终端直接运行", "Linked at ~/.local/bin/agentc and ready in your shell")
      }
      if cli.installed {
        return model.L("已链接至 ~/.local/bin/agentc，点击右侧写入 Shell PATH", "Linked at ~/.local/bin/agentc — add to your shell PATH")
      }
      return model.L("尚未链接到 ~/.local/bin/agentc", "Not yet linked to ~/.local/bin/agentc")
    }

    private func onboardingCard<Content: View>(@ViewBuilder content: () -> Content) -> some View {
      content()
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
          NativePalette.surface,
          in: RoundedRectangle(cornerRadius: NativeMetrics.cardRadius, style: .continuous)
        )
        .overlay(
          RoundedRectangle(cornerRadius: NativeMetrics.cardRadius, style: .continuous)
            .strokeBorder(NativePalette.border, lineWidth: 1)
        )
    }
  }
#endif
