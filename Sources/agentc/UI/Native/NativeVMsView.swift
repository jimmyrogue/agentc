#if os(macOS) && canImport(SwiftUI) && canImport(AppKit)
  import SwiftUI

  struct NativeVMsView: View {
    @Bindable var model: NativeAppModel
    @State private var expandedSessionID: String?
    @State private var showRecentExited = false
    @State private var confirmStopAll = false
    @State private var pendingForceKillVM: VMInstanceSnapshot?

    var body: some View {
      let snapshot = model.vmSnapshot
      let running = snapshot?.running ?? []
      let recent = snapshot?.recent ?? []
      let runtimeLabel = snapshot?.runtimeName ?? model.overview?.runtime ?? "apple-container"

      NativePageScaffold(
        title: model.L("虚拟机", "VMs"),
        scopeBadge: runtimeLabel,
        scopeIsGlobal: true
      ) {
        HStack(spacing: 6) {
          if running.count > 1 {
            Button(model.L("全部停止", "Stop All")) {
              confirmStopAll = true
            }
            .buttonStyle(NativeDestructiveButtonStyle())
          }

          Button {
            model.refreshVMs()
          } label: {
            Image(systemName: "arrow.clockwise")
          }
          .buttonStyle(NativeIconButtonStyle())
          .help(model.L("立即刷新", "Refresh"))
        }
      } content: {
        if let snapshot {
          runningVMsCard(snapshot: snapshot)

          if !recent.isEmpty {
            recentVMsCard(recent: recent)
          }
        } else {
          VStack(spacing: 10) {
            ProgressView()
              .controlSize(.small)
            Text(model.L("正在读取运行中的虚拟机...", "Loading running VMs..."))
              .font(.caption)
              .foregroundStyle(NativePalette.textSecondary)
          }
          .frame(maxWidth: .infinity, minHeight: 160)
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
      .onAppear {
        model.refreshVMs()
      }
      .alert(
        model.L("停止全部 \(running.count) 台虚拟机？", "Stop all \(running.count) running VMs?"),
        isPresented: $confirmStopAll
      ) {
        Button(model.L("取消", "Cancel"), role: .cancel) {}
        Button(model.L("全部停止", "Stop All"), role: .destructive) {
          model.stopAllVMs()
        }
      } message: {
        Text(
          model.L(
            "将向所有运行中的 agentc 沙箱发送 SIGTERM 信号，优雅关闭容器与代理进程。",
            "Sends SIGTERM to every running agentc sandbox to cleanly stop containers and proxy sidecars."
          )
        )
      }
      .alert(
        model.L("强制结束虚拟机？", "Force kill VM?"),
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
        Text(
          model.L(
            "将向 \(vm.workspaceName) (PID \(vm.pid)) 发送 SIGKILL，仅在普通停止无响应时使用。",
            "Sends SIGKILL to \(vm.workspaceName) (PID \(vm.pid)). Use only if graceful Stop does not respond."
          )
        )
      }
    }

    // MARK: - Running VMs Card (Magpie Minimalist Style)

    private func runningVMsCard(snapshot: VMRuntimeSnapshot) -> some View {
      let running = snapshot.running
      let memLabel = snapshot.totalMemoryMB >= 1024
        ? String(format: "%.1f GB", snapshot.totalMemoryMB / 1024.0)
        : "\(Int(snapshot.totalMemoryMB.rounded())) MB"

      return VStack(alignment: .leading, spacing: 16) {
        // Minimal 2-line header
        VStack(alignment: .leading, spacing: 4) {
          HStack(spacing: 6) {
            Text(model.L("运行中", "Running"))
              .font(.system(size: 14, weight: .semibold))
              .foregroundStyle(NativePalette.textPrimary)

            Text(
              model.L(
                "· \(running.count) 台虚拟机 · 每 3 秒同步",
                "· \(running.count) active · syncs every 3s"
              )
            )
            .font(.system(size: 13))
            .foregroundStyle(NativePalette.textSecondary)

            Spacer(minLength: 8)

            if snapshot.staleRunningCount > 0 {
              HStack(spacing: 5) {
                Circle()
                  .fill(NativePalette.warning)
                  .frame(width: 6, height: 6)
                Text(
                  model.L(
                    "\(snapshot.staleRunningCount) 台需重启生效",
                    "\(snapshot.staleRunningCount) restart recommended"
                  )
                )
                .font(.caption.weight(.medium))
                .foregroundStyle(NativePalette.warning)
              }
            }
          }

          Text(
            running.isEmpty
              ? model.L(
                "当前没有运行中的沙箱实例，可在工作区一键启动。",
                "No sandbox VMs are currently running. Launch one from Workspaces."
              )
              : model.L(
                "点击任意实例可展开网络身份与镜像信息，支持单台优雅停止或重启。",
                "Click any instance to inspect guest identity and image details, or stop/restart individually."
              )
          )
          .font(.caption)
          .foregroundStyle(NativePalette.textSecondary)
        }

        if running.isEmpty {
          HStack(spacing: 12) {
            Image(systemName: "desktopcomputer")
              .font(.system(size: 15, weight: .medium))
              .foregroundStyle(NativePalette.textTertiary)
            Text(model.L("暂无运行中的虚拟机", "No running VMs"))
              .font(.callout)
              .foregroundStyle(NativePalette.textSecondary)
            Spacer()
            Button(model.L("前往工作区", "Open Workspaces")) {
              withAnimation(.easeOut(duration: 0.14)) {
                model.route = .workspaces
              }
            }
            .buttonStyle(NativeSecondaryButtonStyle())
          }
          .padding(.horizontal, 14)
          .padding(.vertical, 14)
          .background(
            NativePalette.surfaceSubtle.opacity(0.6),
            in: RoundedRectangle(cornerRadius: 9, style: .continuous)
          )
          .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
              .strokeBorder(NativePalette.border, lineWidth: 1)
          )
        } else {
          VStack(spacing: 8) {
            ForEach(running) { vm in
              runningVMRow(vm)
            }
          }
        }

        Divider()

        // Quiet bottom summary + 3 Magpie tabular stats
        HStack(alignment: .firstTextBaseline, spacing: 14) {
          Text(
            snapshot.staleRunningCount > 0
              ? model.L(
                "检测到应用、引导程序或代理配置已更新，重启对应虚拟机即可生效。",
                "App, bootstrap, or proxy config changed after boot. Restart marked VMs to apply."
              )
              : model.L(
                "停止会向沙箱发送 SIGTERM，同步回收容器、路径桥接与代理进程。",
                "Stopping sends SIGTERM to cleanly tear down the container, host bridge, and proxy sidecar."
              )
          )
          .font(.system(size: 12))
          .foregroundStyle(NativePalette.textSecondary)
          .lineLimit(2)

          Spacer(minLength: 10)

          HStack(spacing: 20) {
            vmQuietStat(
              value: "\(running.count)",
              label: model.L("运行中", "running"),
              tint: running.isEmpty ? NativePalette.textPrimary : NativePalette.success
            )
            vmQuietStat(
              value: memLabel,
              label: model.L("进程内存", "host RSS")
            )
            vmQuietStat(
              value: "\(snapshot.staleRunningCount)",
              label: model.L("待重启", "stale"),
              tint: snapshot.staleRunningCount > 0 ? NativePalette.warning : NativePalette.textPrimary
            )
          }
        }
      }
      .padding(18)
      .background(
        NativePalette.surface,
        in: RoundedRectangle(cornerRadius: NativeMetrics.cardRadius, style: .continuous)
      )
      .overlay(
        RoundedRectangle(cornerRadius: NativeMetrics.cardRadius, style: .continuous)
          .strokeBorder(NativePalette.border, lineWidth: 1)
      )
    }

    private func runningVMRow(_ vm: VMInstanceSnapshot) -> some View {
      let isExpanded = expandedSessionID == vm.sessionId
      let isStopping = model.stoppingSessionIDs.contains(vm.sessionId)
      let isRestarting = model.restartingSessionIDs.contains(vm.sessionId)
      let busy = isStopping || isRestarting

      return VStack(spacing: 0) {
        HStack(spacing: 10) {
          Button {
            withAnimation(.easeOut(duration: 0.14)) {
              expandedSessionID = isExpanded ? nil : vm.sessionId
            }
          } label: {
            HStack(spacing: 9) {
              Circle()
                .fill(vm.staleReason != nil ? NativePalette.warning : NativePalette.success)
                .frame(width: 6.5, height: 6.5)

              AgentBrandBadge(agentId: vm.primaryAgent, size: 18)

              VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                  Text(vm.workspaceName)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(NativePalette.textPrimary)
                    .lineLimit(1)

                  Text(vm.profile)
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(NativePalette.textSecondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1.5)
                    .background(
                      NativePalette.surfaceSubtle,
                      in: RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                    )

                  if let reason = vm.staleReason {
                    Text(staleShortLabel(reason))
                      .font(.system(size: 10, weight: .medium))
                      .foregroundStyle(NativePalette.warning)
                      .padding(.horizontal, 6)
                      .padding(.vertical, 1.5)
                      .background(
                        NativePalette.warning.opacity(0.12),
                        in: RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                      )
                  }
                }

                Text(runningMetaLine(vm))
                  .font(.system(size: 11, design: .monospaced))
                  .foregroundStyle(NativePalette.textSecondary)
                  .lineLimit(1)
              }

              Spacer(minLength: 8)
            }
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .focusEffectDisabled()

          // Action buttons (fixed height, zero layout shift)
          HStack(spacing: 6) {
            Button {
              Task { await model.restartVM(vm) }
            } label: {
              if isRestarting {
                HStack(spacing: 5) {
                  ProgressView()
                    .controlSize(.mini)
                  Text(model.L("重启中", "Restarting"))
                }
              } else {
                Text(model.L("重启", "Restart"))
              }
            }
            .buttonStyle(NativeSecondaryButtonStyle())
            .disabled(busy)

            Button {
              model.stopVM(sessionId: vm.sessionId)
            } label: {
              Text(isStopping ? model.L("停止中", "Stopping") : model.L("停止", "Stop"))
            }
            .buttonStyle(NativeDestructiveButtonStyle())
            .disabled(busy)

            Menu {
              Button {
                model.inspectVMRouting(vm)
              } label: {
                Label(model.L("查看路由图", "View Routing"), systemImage: "point.3.connected.trianglepath.dotted")
              }

              Button {
                model.revealPath(vm.workspacePath)
              } label: {
                Label(model.L("在 Finder 中显示", "Reveal Workspace"), systemImage: "folder")
              }

              Button {
                copyVMDetail(vm)
              } label: {
                Label(model.L("复制实例信息", "Copy Details"), systemImage: "doc.on.doc")
              }

              Divider()

              Button(role: .destructive) {
                pendingForceKillVM = vm
              } label: {
                Label(model.L("强制结束 (SIGKILL)", "Force Kill (SIGKILL)"), systemImage: "xmark.octagon")
              }
            } label: {
              Image(systemName: "ellipsis")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(NativePalette.textSecondary)
                .frame(width: 28, height: NativeMetrics.controlHeight)
                .background(
                  NativePalette.surface,
                  in: RoundedRectangle(cornerRadius: NativeMetrics.controlRadius, style: .continuous)
                )
                .overlay(
                  RoundedRectangle(cornerRadius: NativeMetrics.controlRadius, style: .continuous)
                    .strokeBorder(NativePalette.border, lineWidth: 1)
                )
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .focusEffectDisabled()
            .fixedSize()
          }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)

        if isExpanded {
          Divider()
          vmDetailStrip(vm)
        }
      }
      .background(
        RoundedRectangle(cornerRadius: 9, style: .continuous)
          .fill(NativePalette.surface)
      )
      .overlay(
        RoundedRectangle(cornerRadius: 9, style: .continuous)
          .strokeBorder(
            isExpanded ? NativePalette.textPrimary : NativePalette.border,
            lineWidth: isExpanded ? 1.2 : 1
          )
      )
    }

    private func vmDetailStrip(_ vm: VMInstanceSnapshot) -> some View {
      let exitText: String = {
        if let cc = vm.exitCountryCode, let ip = vm.exitIP, !ip.isEmpty {
          return "\(cc) · \(ip)"
        }
        if let cc = vm.exitCountryCode {
          return cc
        }
        return vm.usesDoH443 ? "DoH 443" : model.L("本机直连", "Direct")
      }()

      return VStack(alignment: .leading, spacing: 6) {
        HStack(spacing: 16) {
          detailKV(model.L("主机名", "Host"), vm.guestHostname)
          detailKV(model.L("私网 IP", "LAN IP"), vm.guestIP)
          detailKV(model.L("出口", "Exit"), exitText)
        }
        HStack(spacing: 16) {
          detailKV(model.L("镜像", "Image"), vm.image)
          detailKV(model.L("启动时间", "Started"), formatTime(vm.startedAt))
          detailKV(model.L("会话 ID", "Session"), String(vm.sessionId.prefix(8)))
        }
        detailKV(model.L("工作区", "Workspace"), model.shortenPath(vm.workspacePath))
      }
      .padding(.horizontal, 12)
      .padding(.vertical, 10)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(NativePalette.surfaceSubtle.opacity(0.65))
    }

    private func detailKV(_ label: String, _ value: String) -> some View {
      HStack(spacing: 5) {
        Text(label)
          .font(.system(size: 10.5, weight: .medium))
          .foregroundStyle(NativePalette.textTertiary)
        Text(value)
          .font(.system(size: 11, design: .monospaced))
          .foregroundStyle(NativePalette.textPrimary)
          .lineLimit(1)
          .truncationMode(.middle)
          .textSelection(.enabled)
      }
    }

    // MARK: - Recent Exited Sessions (Collapsed by Default)

    private func recentVMsCard(recent: [VMInstanceSnapshot]) -> some View {
      let errorCount = recent.filter { $0.status == "error" }.count

      return VStack(alignment: .leading, spacing: 8) {
        Button {
          withAnimation(.easeOut(duration: 0.14)) {
            showRecentExited.toggle()
          }
        } label: {
          HStack(spacing: 6) {
            Text(model.L("最近结束", "Recent"))
              .font(.system(size: 12, weight: .medium))
              .foregroundStyle(NativePalette.textSecondary)

            Text("\(recent.count)")
              .font(.system(size: 11, design: .monospaced))
              .foregroundStyle(NativePalette.textTertiary)

            if errorCount > 0 {
              Text(model.L("· \(errorCount) 异常", "· \(errorCount) failed"))
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(NativePalette.danger)
            }

            Spacer()

            Image(systemName: showRecentExited ? "chevron.up" : "chevron.down")
              .font(.system(size: 10, weight: .semibold))
              .foregroundStyle(NativePalette.textTertiary)
          }
          .padding(.horizontal, 12)
          .padding(.vertical, 9)
          .background(
            NativePalette.surface,
            in: RoundedRectangle(cornerRadius: NativeMetrics.cardRadius, style: .continuous)
          )
          .overlay(
            RoundedRectangle(cornerRadius: NativeMetrics.cardRadius, style: .continuous)
              .strokeBorder(NativePalette.border, lineWidth: 1)
          )
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()

        if showRecentExited {
          VStack(spacing: 0) {
            ForEach(Array(recent.enumerated()), id: \.element.id) { idx, vm in
              if idx > 0 { Divider().opacity(0.6) }
              recentVMRow(vm)
            }
          }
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
    }

    private func recentVMRow(_ vm: VMInstanceSnapshot) -> some View {
      let isError = vm.status == "error"
      let isLaunching = model.restartingSessionIDs.contains(vm.sessionId)

      return HStack(spacing: 9) {
        Circle()
          .fill(isError ? NativePalette.danger : NativePalette.textTertiary.opacity(0.55))
          .frame(width: 6, height: 6)

        Text(vm.workspaceName)
          .font(.system(size: 12.5, weight: .medium))
          .foregroundStyle(NativePalette.textPrimary)
          .lineLimit(1)

        Text("\(vm.primaryAgent) · \(vm.profile)")
          .font(.system(size: 11, design: .monospaced))
          .foregroundStyle(NativePalette.textSecondary)
          .padding(.horizontal, 6)
          .padding(.vertical, 2)
          .background(
            NativePalette.surfaceSubtle,
            in: RoundedRectangle(cornerRadius: 4.5, style: .continuous)
          )

        if let err = vm.errorMessage, !err.isEmpty {
          Text(err)
            .font(.caption2)
            .foregroundStyle(NativePalette.danger)
            .lineLimit(1)
            .truncationMode(.tail)
        }

        Spacer(minLength: 8)

        Text(recentStatusText(vm))
          .font(.system(size: 11, design: .monospaced))
          .foregroundStyle(isError ? NativePalette.danger : NativePalette.textTertiary)
          .lineLimit(1)

        Button {
          Task { await model.restartVM(vm) }
        } label: {
          Text(isLaunching ? model.L("启动中", "Starting") : model.L("重新启动", "Relaunch"))
        }
        .buttonStyle(NativeSecondaryButtonStyle())
        .disabled(isLaunching)
      }
      .padding(.horizontal, 12)
      .padding(.vertical, 9)
    }

    // MARK: - Formatting Helpers

    private func runningMetaLine(_ vm: VMInstanceSnapshot) -> String {
      var parts: [String] = ["PID \(vm.pid)"]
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
      if vm.status == "error" {
        let code = vm.exitCode.map { "exit \($0)" } ?? model.L("异常", "error")
        return "\(code) · \(dur)"
      }
      return "\(model.L("已退出", "exited")) · \(dur)"
    }

    private func staleShortLabel(_ reason: VMStaleReason) -> String {
      switch reason {
      case .appBinaryUpdated:
        return model.L("新版本需重启", "App updated")
      case .bootstrapUpdated:
        return model.L("引导已更新", "Bootstrap updated")
      case .proxyConfigUpdated:
        return model.L("代理已变更", "Proxy updated")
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

    private func formatTime(_ date: Date) -> String {
      let f = DateFormatter()
      f.dateFormat = "HH:mm:ss"
      return f.string(from: date)
    }

    private func copyVMDetail(_ vm: VMInstanceSnapshot) {
      let lines = [
        "session=\(vm.sessionId)",
        "pid=\(vm.pid)",
        "workspace=\(vm.workspacePath)",
        "profile=\(vm.profile)",
        "agent=\(vm.primaryAgent) (\(vm.mode))",
        "image=\(vm.image)",
        "runtime=\(vm.runtime)",
        "guest=\(vm.guestHostname) (\(vm.guestIP))",
      ]
      model.copyText(
        lines.joined(separator: "\n"),
        toastMessage: model.L("已复制虚拟机信息", "Copied VM details")
      )
    }

    private func vmQuietStat(
      value: String,
      label: String,
      tint: Color = NativePalette.textPrimary
    ) -> some View {
      VStack(alignment: .leading, spacing: 1) {
        Text(value)
          .font(.system(size: 16, weight: .semibold).monospacedDigit())
          .foregroundStyle(tint)
          .lineLimit(1)
        Text(label)
          .font(.system(size: 10.5))
          .foregroundStyle(NativePalette.textTertiary)
          .lineLimit(1)
      }
    }
  }
#endif
