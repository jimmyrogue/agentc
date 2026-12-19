#if os(macOS) && canImport(SwiftUI) && canImport(AppKit)
  import SwiftUI

  struct NativeReadinessCard: View {
    @Bindable var model: NativeAppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var setupReady: Bool {
      model.setupStatus?.ready == true
    }

    private var setupRunning: Bool {
      model.setupStatus?.running == true || model.isPreparingSetup
    }

    private var cliReady: Bool {
      model.cliStatus?.installed == true && model.cliStatus?.inShellPath == true
    }

    private var hasWorkspace: Bool {
      !(model.workspaces?.workspaces.isEmpty ?? true)
    }

    private var completedSteps: Int {
      (setupReady ? 1 : 0) + (cliReady ? 1 : 0) + (hasWorkspace ? 1 : 0)
    }

    var body: some View {
      NativeSection(
        model.L("环境准备 (\(completedSteps)/3)", "Setup (\(completedSteps)/3)"),
        headerTrailing: {
          HStack(spacing: 6) {
            if let detected = model.detectedProxySources.first, model.proxyStatus?.enabled != true {
              Button {
                Task { await model.importDetectedProxy(detected) }
              } label: {
                Text(model.L("导入 \(detected.appName)", "Import \(detected.appName)"))
              }
              .buttonStyle(NativeSecondaryButtonStyle(compact: true))
              .disabled(model.isImportingProxy)
            }

            if setupReady || !setupRunning {
              Button(model.L("关闭", "Dismiss")) {
                NativeMotion.run(NativeMotion.disclosure, reduceMotion: reduceMotion) {
                  model.dismissReadinessGuide(markCompleted: true)
                }
              }
              .buttonStyle(NativeSecondaryButtonStyle(compact: true))
            }
          }
        }
      ) {
        VStack(alignment: .leading, spacing: 8) {
          HStack(spacing: 10) {
            stepBadge(index: 1, done: setupReady, active: setupRunning, hasError: model.setupStatus?.error != nil)

            Text(
              setupReady
                ? model.L("Linux 运行环境", "Linux Runtime")
                : (setupRunning
                  ? (model.setupStatus?.currentStep.map {
                    model.L("正在准备 \(model.setupStepLabel($0))…", "Preparing \(model.setupStepLabel($0))…")
                  } ?? model.L("正在准备 Linux 运行环境…", "Preparing Linux runtime…"))
                  : model.L("Linux 内核与基础镜像", "Linux Kernel & Base Image"))
            )
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(NativePalette.textPrimary)

            Spacer(minLength: 8)

            if setupReady {
              NativeBadge(text: model.L("已就绪", "Ready"), color: NativePalette.success)
            } else if setupRunning {
              Text(model.L("准备中", "Preparing"))
                .font(.caption)
                .foregroundStyle(NativePalette.textSecondary)
            } else {
              HStack(spacing: 6) {
                if model.setupStatus?.error != nil {
                  Button(model.L("配置代理", "Proxy")) {
                    model.openProxy()
                  }
                  .buttonStyle(NativeSecondaryButtonStyle(compact: true))
                }
                Button(model.setupStatus?.error != nil ? model.L("重试", "Retry") : model.L("准备", "Prepare")) {
                  Task { await model.prepareSetup() }
                }
                .buttonStyle(NativePrimaryButtonStyle(compact: true))
              }
            }
          }

          if let items = model.setupStatus?.items, !items.isEmpty, !setupReady {
            FlowTokenWrap(spacing: 6) {
              ForEach(items, id: \.id) { item in
                let isCurrent = setupRunning && model.setupStatus?.currentStep == item.id && !item.installed
                HStack(spacing: 4) {
                  if item.installed {
                    Image(systemName: "checkmark")
                      .foregroundStyle(NativePalette.success)
                      .font(.system(size: 9, weight: .bold))
                  } else if isCurrent {
                    ProgressView().controlSize(.mini)
                  }
                  Text(model.setupStepLabel(item.id))
                    .font(.caption)
                    .foregroundStyle(
                      item.installed || isCurrent
                        ? NativePalette.textPrimary
                        : NativePalette.textSecondary
                    )
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 2.5)
                .background(
                  NativePalette.surfaceSubtle,
                  in: RoundedRectangle(cornerRadius: NativeMetrics.badgeRadius)
                )
              }
            }
            .padding(.leading, 28)
          }

          if let err = model.setupStatus?.error, !err.isEmpty {
            HStack(spacing: 8) {
              Text(err)
                .font(.caption)
                .foregroundStyle(NativePalette.danger)
                .lineLimit(2)
              Spacer(minLength: 4)
              if let detected = model.detectedProxySources.first {
                Button(model.L("导入 \(detected.appName) 并重试", "Import \(detected.appName) & Retry")) {
                  Task {
                    await model.importDetectedProxy(detected)
                    await model.prepareSetup()
                  }
                }
                .buttonStyle(NativeSecondaryButtonStyle(compact: true))
              }
            }
            .padding(.leading, 28)
          }
        }
        .padding(.horizontal, NativeMetrics.rowPadH)
        .padding(.vertical, 9)

        Divider()

        HStack(spacing: 10) {
          stepBadge(index: 2, done: cliReady, active: false, hasError: false)

          Text(model.L("命令行与终端", "CLI & Terminal"))
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(NativePalette.textPrimary)

          Text("~/.local/bin/agentc")
            .font(.caption.monospaced())
            .foregroundStyle(NativePalette.textSecondary)

          Spacer(minLength: 8)

          HStack(spacing: 6) {
            if let cli = model.cliStatus {
              if !cli.installed {
                Button(model.L("安装链接", "Link CLI")) {
                  model.installCLILink()
                }
                .buttonStyle(NativeSecondaryButtonStyle(compact: true))
              } else if !cli.inShellPath {
                Button(model.L("写入 PATH", "Add to PATH")) {
                  model.addCLIToShellProfile()
                }
                .buttonStyle(NativeSecondaryButtonStyle(compact: true))
              }
            }

            NativeDropdown(
              selection: Binding(
                get: { model.terminals?.selectedTerminal ?? "terminal" },
                set: { model.selectTerminal(id: $0) }
              ),
              options: (model.terminals?.terminals ?? []).filter(\.installed).map {
                .init(
                  value: $0.id,
                  title: $0.id == "copy" ? model.L("仅复制命令", "Copy Command") : $0.name
                )
              },
              leadingIcon: "apple.terminal",
              placeholder: "Terminal"
            )
            .frame(width: 144)
          }
        }
        .padding(.horizontal, NativeMetrics.rowPadH)
        .padding(.vertical, 9)

        Divider()

        HStack(spacing: 10) {
          stepBadge(index: 3, done: hasWorkspace, active: false, hasError: false)

          Text(model.L("添加项目目录", "Add Project Folder"))
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(NativePalette.textPrimary)

          Spacer(minLength: 8)

          if !hasWorkspace {
            HStack(spacing: 6) {
              Button(model.L("体验沙箱", "Playground")) {
                Task { await model.createPlaygroundWorkspace() }
              }
              .buttonStyle(NativeSecondaryButtonStyle(compact: true))

              Button(model.L("选择目录…", "Choose Folder…")) {
                Task { await model.pickAndAddWorkspace() }
              }
              .buttonStyle(NativePrimaryButtonStyle(compact: true))
            }
          } else {
            NativeBadge(text: model.L("已就绪", "Ready"), color: NativePalette.success)
          }
        }
        .padding(.horizontal, NativeMetrics.rowPadH)
        .padding(.vertical, 9)
      }
    }

    @ViewBuilder
    private func stepBadge(index: Int, done: Bool, active: Bool, hasError: Bool) -> some View {
      ZStack {
        RoundedRectangle(cornerRadius: NativeMetrics.badgeRadius)
          .fill(
            done
              ? NativePalette.success.opacity(0.12)
              : (hasError
                ? NativePalette.danger.opacity(0.12)
                : (active ? NativePalette.accentSubtle : NativePalette.surfaceSubtle))
          )
          .frame(width: 18, height: 18)
        if done {
          Image(systemName: "checkmark")
            .font(.system(size: 9, weight: .bold))
            .foregroundStyle(NativePalette.success)
            .transition(NativeMotion.popTransition(reduceMotion: reduceMotion, scale: 0.9))
        } else if active {
          ProgressView().controlSize(.mini)
        } else if hasError {
          Image(systemName: "exclamationmark")
            .font(.system(size: 9.5, weight: .bold))
            .foregroundStyle(NativePalette.danger)
            .transition(NativeMotion.popTransition(reduceMotion: reduceMotion, scale: 0.9))
        } else {
          Text("\(index)")
            .font(.system(size: 10, weight: .semibold).monospacedDigit())
            .foregroundStyle(NativePalette.textSecondary)
        }
      }
      .animation(reduceMotion ? NativeMotion.reducedFade : NativeMotion.selection, value: done)
      .animation(reduceMotion ? NativeMotion.reducedFade : NativeMotion.selection, value: active)
    }
  }

  struct AnyButtonStyle: ButtonStyle {
    private let _makeBody: (Configuration) -> AnyView

    init<S: ButtonStyle>(_ style: S) {
      self._makeBody = { configuration in
        AnyView(style.makeBody(configuration: configuration))
      }
    }

    func makeBody(configuration: Configuration) -> some View {
      _makeBody(configuration)
    }
  }
#endif
