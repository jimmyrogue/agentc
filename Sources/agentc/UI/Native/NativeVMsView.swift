#if os(macOS) && canImport(SwiftUI) && canImport(AppKit)
  import SwiftUI

  struct NativeVMsView: View {
    @Bindable var model: NativeAppModel
    @State private var expandedSessionID: String?
    @State private var showRecentExited = false
    @State private var confirmStopAll = false
    @State private var pendingForceKillVM: VMInstanceSnapshot?
    @State private var refreshSymbolTrigger = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
      let snapshot = model.vmSnapshot
      let running = snapshot?.running ?? []
      let recent = snapshot?.recent ?? []

      NativePageScaffold(title: model.L("沙箱", "Sandboxes")) {
        HStack(spacing: 8) {
          if let snapshot, !running.isEmpty {
            let memLabel = snapshot.totalMemoryMB >= 1024
              ? String(format: "%.1f GB", snapshot.totalMemoryMB / 1024.0)
              : "\(Int(snapshot.totalMemoryMB.rounded())) MB"
            Text("\(running.count) \(model.L("运行中", "active")) · \(memLabel)")
              .font(.system(size: 12, design: .monospaced))
              .foregroundStyle(NativePalette.textSecondary)
          }

          if running.count > 1 {
            Button(model.L("全部停止", "Stop All")) {
              confirmStopAll = true
            }
            .buttonStyle(NativeDestructiveButtonStyle())
          }

          Button {
            if !reduceMotion {
              refreshSymbolTrigger &+= 1
            }
            model.refreshVMs()
          } label: {
            Image(systemName: "arrow.clockwise")
              .symbolEffect(.rotate.byLayer, options: .nonRepeating, value: refreshSymbolTrigger)
          }
          .buttonStyle(NativeIconButtonStyle(bordered: true))
          .help(model.L("刷新", "Refresh"))
        }
      } content: {
        if let snapshot {
          if let staleCount = Optional(snapshot.staleRunningCount), staleCount > 0 {
            NativeCalloutBanner(
              icon: "arrow.triangle.2.circlepath",
              tone: NativePalette.warning,
              message: model.L(
                "\(staleCount) 台沙箱配置已更新，重启后生效。",
                "\(staleCount) sandbox(es) need a restart to apply updated config."
              )
            )
          }

          NativeSection(model.L("运行中", "Running")) {
            if running.isEmpty {
              NativeEmptyState(
                icon: "terminal",
                title: model.L("暂无运行中的沙箱", "No Running Sandboxes"),
                subtitle: model.L("在工作区选择项目即可启动隔离沙箱。", "Launch a project from Workspaces to start a sandbox."),
                primaryTitle: model.L("前往工作区", "Open Workspaces"),
                primaryAction: { model.route = .workspaces }
              )
            } else {
              ForEach(Array(running.enumerated()), id: \.element.sessionId) { idx, vm in
                if idx > 0 { Divider() }
                runningVMRow(vm)
              }
            }
          }

          if !recent.isEmpty {
            recentVMsCard(recent: recent)
          }
        } else {
          VStack(spacing: 10) {
            ProgressView().controlSize(.small)
            Text(model.L("加载中…", "Loading…"))
              .font(.caption)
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
      .onAppear {
        model.refreshVMs()
      }
      .alert(
        model.L("停止全部 \(running.count) 台沙箱？", "Stop all \(running.count) sandboxes?"),
        isPresented: $confirmStopAll
      ) {
        Button(model.L("取消", "Cancel"), role: .cancel) {}
        Button(model.L("全部停止", "Stop All"), role: .destructive) {
          model.stopAllVMs()
        }
      } message: {
        Text(model.L("将优雅关闭所有运行中的容器与代理进程。", "Cleanly stops all active containers and proxy sidecars."))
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

    private func runningVMRow(_ vm: VMInstanceSnapshot) -> some View {
      let isExpanded = expandedSessionID == vm.sessionId
      let isStopping = model.stoppingSessionIDs.contains(vm.sessionId)
      let isRestarting = model.restartingSessionIDs.contains(vm.sessionId)
      let busy = isStopping || isRestarting

      return VStack(spacing: 0) {
        HStack(spacing: 10) {
          Button {
            NativeMotion.run(NativeMotion.disclosure, reduceMotion: reduceMotion) {
              expandedSessionID = isExpanded ? nil : vm.sessionId
            }
          } label: {
            HStack(spacing: 10) {
              NativeDisclosureChevron(isExpanded: isExpanded, style: .trailing, size: 9.5)
                .frame(width: 10)

              NativeStatusDot(
                color: vm.staleReason != nil ? NativePalette.warning : NativePalette.success,
                size: 6.5
              )

              AgentBrandBadge(agentId: vm.primaryAgent, size: 20)

              VStack(alignment: .leading, spacing: 2.5) {
                HStack(spacing: 6) {
                  Text(vm.workspaceName)
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(NativePalette.textPrimary)
                    .lineLimit(1)

                  NativeBadge(text: vm.profile, color: NativePalette.textSecondary)

                  if let reason = vm.staleReason {
                    NativeBadge(text: staleShortLabel(reason), color: NativePalette.warning)
                  }
                }

                Text(runningMetaLine(vm))
                  .font(.system(size: 11.5, design: .monospaced))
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
            Button("Shell") {
              Task { await model.launch(workspacePath: vm.workspacePath, mode: "sh") }
            }
            .buttonStyle(NativeSecondaryButtonStyle(compact: true))
            .disabled(busy)

            Button {
              Task { await model.restartVM(vm) }
            } label: {
              Text(isRestarting ? model.L("重启中", "Restarting") : model.L("重启", "Restart"))
            }
            .buttonStyle(NativeSecondaryButtonStyle(compact: true))
            .disabled(busy)

            Button {
              model.stopVM(sessionId: vm.sessionId)
            } label: {
              Text(isStopping ? model.L("停止中", "Stopping") : model.L("停止", "Stop"))
            }
            .buttonStyle(NativeDestructiveButtonStyle(compact: true))
            .disabled(busy)

            NativeMenuButton(compact: true, iconOnly: true, entries: {
              [
                .item(model.L("查看实时流量", "View Live Traffic"), systemImage: "point.3.connected.trianglepath.dotted") {
                  model.inspectVMRouting(vm)
                },
                .item(model.L("在访达中显示", "Reveal in Finder"), systemImage: "folder") {
                  model.revealPath(vm.workspacePath)
                },
                .item(model.L("复制实例信息", "Copy Details"), systemImage: "doc.on.doc") {
                  copyVMDetail(vm)
                },
                .divider,
                .item(model.L("强制结束 (SIGKILL)", "Force Kill (SIGKILL)"), destructive: true, systemImage: "xmark.octagon") {
                  pendingForceKillVM = vm
                },
              ]
            }) {
              Image(systemName: "ellipsis")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(NativePalette.textSecondary)
            }
          }
        }
        .padding(.horizontal, NativeMetrics.rowPadH)
        .padding(.vertical, 10.5)

        if isExpanded {
          Divider()
          vmDetailStrip(vm)
            .transition(NativeMotion.disclosureTransition(reduceMotion: reduceMotion))
        }
      }
      .clipped()
    }

    private func vmDetailStrip(_ vm: VMInstanceSnapshot) -> some View {
      let exitText: String = {
        if let cc = vm.exitCountryCode, let ip = vm.exitIP, !ip.isEmpty {
          return "\(cc) · \(ip)"
        }
        if let cc = vm.exitCountryCode {
          return cc
        }
        return vm.usesDoH443 ? "DoH 443" : model.L("直连", "Direct")
      }()

      return VStack(alignment: .leading, spacing: 6) {
        HStack(spacing: 18) {
          detailKV(model.L("主机名", "Host"), vm.guestHostname)
          detailKV("IP", vm.guestIP)
          detailKV(model.L("出口", "Exit"), exitText)
        }
        HStack(spacing: 18) {
          detailKV(model.L("镜像", "Image"), vm.image)
          detailKV(model.L("启动", "Started"), Self.timeFormatter.string(from: vm.startedAt))
          detailKV("ID", String(vm.sessionId.prefix(8)))
        }
        detailKV(model.L("路径", "Path"), model.shortenPath(vm.workspacePath))
      }
      .padding(.horizontal, NativeMetrics.rowPadH)
      .padding(.vertical, 10)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(NativePalette.surfaceSubtle.opacity(0.55))
    }

    private func detailKV(_ label: String, _ value: String) -> some View {
      HStack(spacing: 5) {
        Text(label)
          .font(.system(size: 11, weight: .medium))
          .foregroundStyle(NativePalette.textTertiary)
        Text(value)
          .font(.system(size: 11, design: .monospaced))
          .foregroundStyle(NativePalette.textPrimary)
          .lineLimit(1)
          .truncationMode(.middle)
          .textSelection(.enabled)
      }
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
              .font(.system(size: 12, weight: .semibold))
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

            NativeDisclosureChevron(isExpanded: showRecentExited, style: .vertical, size: 10)
          }
          .padding(.horizontal, NativeMetrics.rowPadH)
          .padding(.vertical, 9)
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
              if idx > 0 { Divider() }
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

      return HStack(spacing: 10) {
        NativeStatusDot(
          color: isError ? NativePalette.danger : NativePalette.textTertiary.opacity(0.55),
          size: 6
        )

        AgentBrandBadge(agentId: vm.primaryAgent, size: 18, dimmed: true)

        Text(vm.workspaceName)
          .font(.system(size: 12.5, weight: .medium))
          .foregroundStyle(NativePalette.textPrimary)
          .lineLimit(1)

        NativeBadge(text: vm.profile, color: NativePalette.textSecondary)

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
          Text(isLaunching ? model.L("启动中", "Starting") : model.L("启动", "Relaunch"))
        }
        .buttonStyle(NativeSecondaryButtonStyle(compact: true))
        .disabled(isLaunching)
      }
      .padding(.horizontal, NativeMetrics.rowPadH)
      .padding(.vertical, 9)
    }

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
      if vm.status == .error {
        let code = vm.exitCode.map { "exit \($0)" } ?? model.L("异常", "error")
        return "\(code) · \(dur)"
      }
      return "\(model.L("已退出", "exited")) · \(dur)"
    }

    private func staleShortLabel(_ reason: VMStaleReason) -> String {
      switch reason {
      case .appBinaryUpdated:
        return model.L("应用已更新", "App updated")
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
