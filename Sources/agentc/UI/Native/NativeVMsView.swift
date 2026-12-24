#if os(macOS) && canImport(SwiftUI) && canImport(AppKit)
  import SwiftUI

  struct NativeVMsView: View {
    @Bindable var model: NativeAppModel
    @State private var inspectedVM: VMInstanceSnapshot?
    @State private var showRecentExited = false
    @State private var pendingForceKillVM: VMInstanceSnapshot?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
      let snapshot = model.vmSnapshot
      let running = snapshot?.running ?? []
      let recent = snapshot?.recent ?? []

      vmsContent(snapshot: snapshot, running: running, recent: recent)
      .onAppear {
        model.refreshVMs()
      }
      .sheet(item: $inspectedVM) { vm in
        vmDetailDialog(vm)
      }
      .alert(
        model.L(
          "停止全部 \(running.count) 个沙箱？",
          running.count == 1 ? "Stop 1 sandbox?" : "Stop all \(running.count) sandboxes?"
        ),
        isPresented: $model.confirmStopAllSandboxes
      ) {
        Button(model.L("取消", "Cancel"), role: .cancel) {}
        Button(model.L("全部停止", "Stop All"), role: .destructive) {
          model.stopAllVMs()
        }
      } message: {
        Text(model.L("运行中的任务会中断。", "Running tasks will be interrupted."))
      }
      .alert(
        model.L("强制结束沙箱？", "Force kill sandbox?"),
        isPresented: Binding(
          get: { pendingForceKillVM != nil },
          set: { if !$0 { pendingForceKillVM = nil } }
        ),
        presenting: pendingForceKillVM
      ) { vm in
        Button(model.L("取消", "Cancel"), role: .cancel) {
          pendingForceKillVM = nil
        }
        Button(model.L("强制结束", "Force Kill"), role: .destructive) {
          model.stopVM(sessionId: vm.sessionId, force: true)
          pendingForceKillVM = nil
        }
      } message: { vm in
        Text("PID \(vm.pid) · \(vm.workspaceName)")
      }
    }

    @ViewBuilder
    private func vmsContent(
      snapshot: VMRuntimeSnapshot?,
      running: [VMInstanceSnapshot],
      recent: [VMInstanceSnapshot]
    ) -> some View {
      VStack(alignment: .leading, spacing: NativeMetrics.sectionSpacing) {
        if snapshot != nil {
          NativeSection {
            if running.isEmpty {
              NativeEmptyState(
                icon: "terminal",
                title: model.L("没有运行中的沙箱", "No running sandboxes"),
                subtitle: model.L("启动项目后会显示在这里。", "Start a project and it appears here.")
              )
            } else {
              ForEach(Array(running.enumerated()), id: \.element.sessionId) { idx, vm in
                if idx > 0 { NativeDivider() }
                runningVMRow(vm)
              }
            }
          }

          if !recent.isEmpty {
            recentVMsCard(recent: recent)
          }
        } else {
          VStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text(model.L("加载中…", "Loading…"))
              .font(.ui(.subheadline))
              .foregroundStyle(NativePalette.textSecondary)
          }
          .frame(maxWidth: .infinity, minHeight: 160)
          .background(
            NativePalette.surface,
            in: RoundedRectangle(cornerRadius: NativeMetrics.cardRadius)
          )
          .overlay(
            RoundedRectangle(cornerRadius: NativeMetrics.cardRadius)
              .strokeBorder(NativePalette.border, lineWidth: 1)
          )
        }
      }
    }

    private func runningVMRow(_ vm: VMInstanceSnapshot) -> some View {
      let isStopping = model.stoppingSessionIDs.contains(vm.sessionId)
      let isRestarting = model.restartingSessionIDs.contains(vm.sessionId)
      let isStale = vm.staleReason != nil
      let busy = isStopping || isRestarting

      return HStack(spacing: 8) {
        Button {
          inspectedVM = vm
        } label: {
          HStack(spacing: 8) {
            NativeStatusDot(
              color: isStale ? NativePalette.warning : NativePalette.success
            )

            AgentBrandBadge(agentId: vm.primaryAgent, size: 20)

            VStack(alignment: .leading, spacing: 2) {
              HStack(spacing: 6) {
                Text(vm.workspaceName)
                  .font(.ui(.body, .semibold))
                  .foregroundStyle(NativePalette.textPrimary)
                  .lineLimit(1)

                NativeBadge(text: vm.profile, color: NativePalette.textSecondary)

                if let reason = vm.staleReason {
                  NativeBadge(text: staleShortLabel(reason), color: NativePalette.warning)
                }
              }

              Text(runningMetaLine(vm))
                .font(.ui(.callout).monospacedDigit())
                .foregroundStyle(NativePalette.textSecondary)
                .lineLimit(1)
            }

            Spacer(minLength: 8)
          }
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()

          HStack(spacing: 6) {
            if isStale {
              Button {
                Task { await model.restartVM(vm) }
              } label: {
                HStack(spacing: 6) {
                  PhosphorIcon(.arrowsClockwise, size: .sm)
                    .foregroundStyle(NativePalette.warning)
                  Text(isRestarting ? model.L("重启中", "Restarting") : model.L("重启", "Restart"))
                }
              }
              .buttonStyle(NativeRowActionButtonStyle())
              .disabled(busy)
            }

            Button {
              Task { await model.launch(workspacePath: vm.workspacePath, mode: "sh") }
            } label: {
              HStack(spacing: 6) {
                PhosphorIcon(.terminal, size: .sm)
                  .foregroundStyle(isStale ? NativePalette.textSecondary : NativePalette.textPrimary)
                Text("Shell")
              }
            }
            .buttonStyle(NativeRowActionButtonStyle(subtle: isStale))
            .disabled(busy)

            if !isStale {
              Button {
                Task { await model.restartVM(vm) }
              } label: {
                NativeButtonLabel(isRestarting ? model.L("重启中", "Restarting") : model.L("重启", "Restart"), symbol: .arrowsClockwise)
              }
              .buttonStyle(NativeRowActionButtonStyle(subtle: true))
              .disabled(busy)
            }

            Button {
              model.stopVM(sessionId: vm.sessionId)
            } label: {
              if isStopping {
                ProgressView().controlSize(.mini)
              } else {
                PhosphorIcon(.power, size: .md)
              }
            }
            .buttonStyle(NativeIconButtonStyle(destructive: true))
            .disabled(busy)
            .help(model.L("停止沙箱", "Stop Sandbox"))

            NativeMenuButton(
              compact: true,
              iconOnly: true,
              borderlessAtRest: true,
              dialogTitle: model.L("沙箱操作", "Sandbox Actions"),
              entries: {
              [
                .item(model.L("查看流量", "View Traffic"), systemImage: "point.3.connected.trianglepath.dotted") {
                  model.inspectVMRouting(vm)
                },
                .item(model.L("在访达中显示", "Reveal in Finder"), systemImage: "folder") {
                  model.revealPath(vm.workspacePath)
                },
                .item(model.L("复制信息", "Copy Details"), systemImage: "doc.on.doc") {
                  copyVMDetail(vm)
                },
                .divider,
                .item(model.L("强制结束", "Force Kill"), destructive: true, systemImage: "xmark.octagon") {
                  pendingForceKillVM = vm
                },
              ]
            }) {
              PhosphorIcon(.dotsThree, size: .sm)
                .foregroundStyle(NativePalette.textSecondary)
            }
          }
        }
        .padding(.horizontal, NativeMetrics.rowPadH)
        .padding(.vertical, 8)
    }

    private func vmDetailDialog(_ vm: VMInstanceSnapshot) -> some View {
      let exitText: String = {
        if let cc = vm.exitCountryCode, let ip = vm.exitIP, !ip.isEmpty {
          return "\(cc) · \(ip)"
        }
        if let cc = vm.exitCountryCode {
          return cc
        }
        return vm.usesDoH443 ? "DoH 443" : model.L("直连", "Direct")
      }()
      let compactImage = vm.image.split(separator: "/").last.map(String.init) ?? vm.image

      return VStack(spacing: 0) {
        NativeDialogHeader(
          vm.workspaceName,
          subtitle: runningMetaLine(vm),
          onClose: { inspectedVM = nil },
          leading: {
            NativeStatusDot(
              color: vm.staleReason != nil ? NativePalette.warning : NativePalette.success
            )
          },
          trailing: {
            Button {
              copyVMDetail(vm)
            } label: {
              PhosphorIcon(.copy, size: .md)
            }
            .buttonStyle(NativeIconButtonStyle())
            .help(model.L("复制信息", "Copy Details"))
          }
        )

        VStack(alignment: .leading, spacing: 16) {
          NativeSection {
            vmDetailKVRow(model.L("账号", "Account"), vm.profile)
            NativeDivider()
            vmDetailKVRow(model.L("出口", "Exit"), exitText)
            NativeDivider()
            vmDetailKVRow(
              model.L("目录", "Folder"),
              model.shortenPath(vm.workspacePath),
              help: vm.workspacePath
            )
            NativeDivider()
            vmDetailKVRow(model.L("镜像", "Image"), compactImage, help: vm.image)
            NativeDivider()
            vmDetailKVRow(model.L("容器", "Container"), "\(vm.guestHostname) · \(vm.guestIP)")
            NativeDivider()
            vmDetailKVRow(model.L("启动于", "Started"), Self.timeFormatter.string(from: vm.startedAt))
            NativeDivider()
            vmDetailKVRow(model.L("进程", "Process"), "\(vm.pid) · \(vm.sessionId.prefix(8))")
          }
        }
        .padding(16)
      }
      .frame(width: 468)
      .fixedSize(horizontal: false, vertical: true)
      .background(NativePalette.canvas)
    }

    private func vmDetailKVRow(_ label: String, _ value: String, help: String? = nil) -> some View {
      HStack(alignment: .center, spacing: 12) {
        Text(label)
          .font(.ui(.body, .medium))
          .foregroundStyle(NativePalette.textPrimary)
          .lineLimit(1)
        Spacer(minLength: 8)
        Text(value)
          .font(.ui(.callout))
          .monospacedDigit()
          .foregroundStyle(NativePalette.textSecondary)
          .lineLimit(1)
          .truncationMode(.middle)
          .textSelection(.enabled)
          .help(help ?? value)
      }
      .padding(.horizontal, NativeMetrics.rowPadH)
      .frame(minHeight: 37)
    }

    private func recentVMsCard(recent: [VMInstanceSnapshot]) -> some View {
      let errorCount = recent.filter { $0.status == .error }.count

      return VStack(alignment: .leading, spacing: 6) {
        Button {
          NativeMotion.run(NativeMotion.disclosure, reduceMotion: reduceMotion) {
            showRecentExited.toggle()
          }
        } label: {
          HStack(spacing: 6) {
            Text(model.L("最近退出", "Recent"))
              .font(.ui(.callout, .semibold))
              .foregroundStyle(NativePalette.textSecondary)

            Text("\(recent.count)")
              .font(.ui(.subheadline).monospacedDigit())
              .foregroundStyle(NativePalette.textTertiary)

            if errorCount > 0 {
              Text(model.L("· \(errorCount) 异常", "· \(errorCount) failed"))
                .font(.ui(.subheadline, .medium))
                .foregroundStyle(NativePalette.danger)
            }

            Spacer()

            NativeDisclosureChevron(isExpanded: showRecentExited, style: .vertical, size: .xs)
          }
          .padding(.horizontal, NativeMetrics.rowPadH)
          .padding(.vertical, 8)
          .background(
            NativePalette.surface,
            in: RoundedRectangle(cornerRadius: NativeMetrics.cardRadius)
          )
          .overlay(
            RoundedRectangle(cornerRadius: NativeMetrics.cardRadius)
              .strokeBorder(NativePalette.border, lineWidth: 1)
          )
          .contentShape(Rectangle())
        }
        .buttonStyle(NativeScalePressButtonStyle(scale: 0.99))
        .focusEffectDisabled()

        if showRecentExited {
          NativeSection {
            ForEach(Array(recent.enumerated()), id: \.element.id) { idx, vm in
              if idx > 0 { NativeDivider() }
              recentVMRow(vm)
            }
          }
          .transition(NativeMotion.disclosureTransition(reduceMotion: reduceMotion))
        }
      }
    }

    private func recentVMRow(_ vm: VMInstanceSnapshot) -> some View {
      let isError = vm.status == .error
      let isLaunching = model.restartingSessionIDs.contains(vm.sessionId)

      return HStack(spacing: 8) {
        NativeStatusDot(
          color: isError ? NativePalette.danger : NativePalette.textTertiary.opacity(0.55)
        )

        AgentBrandBadge(agentId: vm.primaryAgent, size: 18, dimmed: true)

        Text(vm.workspaceName)
          .font(.ui(.body, .medium))
          .foregroundStyle(NativePalette.textPrimary)
          .lineLimit(1)

        NativeBadge(text: vm.profile, color: NativePalette.textSecondary)

        if let err = vm.errorMessage, !err.isEmpty {
          Text(err)
            .font(.ui(.footnote))
            .foregroundStyle(NativePalette.danger)
            .lineLimit(1)
            .truncationMode(.tail)
        }

        Spacer(minLength: 8)

        Text(recentStatusText(vm))
          .font(.ui(.subheadline).monospacedDigit())
          .foregroundStyle(isError ? NativePalette.danger : NativePalette.textTertiary)
          .lineLimit(1)

        Button {
          Task { await model.restartVM(vm) }
        } label: {
          NativeButtonLabel(isLaunching ? model.L("启动中", "Starting") : model.L("启动", "Start"), symbol: .play)
        }
        .buttonStyle(NativeRowActionButtonStyle(subtle: true))
        .disabled(isLaunching)
      }
      .padding(.horizontal, NativeMetrics.rowPadH)
      .padding(.vertical, 8)
    }

    private func runningMetaLine(_ vm: VMInstanceSnapshot) -> String {
      var parts: [String] = []
      if let mem = vm.memoryMB {
        parts.append("\(Int(mem.rounded())) MB")
      }
      if let cpu = vm.cpuPercent {
        parts.append(String(format: "%.1f%% CPU", cpu))
      }
      if let cc = vm.exitCountryCode {
        parts.append(cc)
      }
      parts.append(formatDuration(vm.durationSeconds))
      return parts.joined(separator: " · ")
    }

    private func recentStatusText(_ vm: VMInstanceSnapshot) -> String {
      let dur = formatDuration(vm.durationSeconds)
      if vm.status == .error {
        let code = vm.exitCode.map { "exit \($0)" } ?? model.L("异常", "error")
        return "\(code) · \(dur)"
      }
      return "\(model.L("已退出", "exited")) · \(dur)"
    }

    private func staleShortLabel(_ reason: VMStaleReason) -> String {
      switch reason {
      case .workspaceProfileChanged:
        return model.L("账号已更换", "Account changed")
      case .appBinaryUpdated:
        return model.L("应用已更新", "App updated")
      case .bootstrapUpdated:
        return model.L("组件已更新", "Runtime updated")
      case .proxyConfigUpdated:
        return model.L("线路已更新", "Route updated")
      }
    }

    private func formatDuration(_ seconds: Int) -> String {
      if seconds < 60 { return "\(seconds)s" }
      let m = seconds / 60
      if m < 60 { return "\(m)m" }
      let h = m / 60
      let remM = m % 60
      return remM > 0 ? "\(h)h \(remM)m" : "\(h)h"
    }

    private static let timeFormatter: DateFormatter = {
      let f = DateFormatter()
      f.dateFormat = "HH:mm:ss"
      return f
    }()

    private func copyVMDetail(_ vm: VMInstanceSnapshot) {
      let lines = [
        "session=\(vm.sessionId)",
        "pid=\(vm.pid)",
        "workspace=\(vm.workspacePath)",
        "profile=\(vm.profile)",
        "agent=\(vm.primaryAgent) (\(vm.mode.rawValue))",
        "image=\(vm.image)",
        "runtime=\(vm.runtime)",
        "guest=\(vm.guestHostname) (\(vm.guestIP))",
      ]
      model.copyText(
        lines.joined(separator: "\n"),
        toastMessage: model.L("已复制", "Copied")
      )
    }
  }
#endif
