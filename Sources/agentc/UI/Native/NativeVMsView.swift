#if os(macOS) && canImport(SwiftUI) && canImport(AppKit)
  import SwiftUI

  struct NativeVMsView: View {
    @Bindable var model: NativeAppModel
    var embeddedInWorkspaces: Bool = false
    @State private var inspectedVM: VMInstanceSnapshot?
    @State private var showRecentExited = false
    @State private var pendingForceKillVM: VMInstanceSnapshot?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
      let snapshot = model.vmSnapshot
      let running = snapshot?.running ?? []
      let recent = snapshot?.recent ?? []

      Group {
        if embeddedInWorkspaces {
          vmsContent(snapshot: snapshot, running: running, recent: recent)
        } else {
          ZStack(alignment: .top) {
            NativePalette.canvas
              .ignoresSafeArea()

            ScrollView(.vertical) {
              VStack(alignment: .leading, spacing: NativeMetrics.sectionSpacing) {
                pageHeader(snapshot: snapshot, running: running)
                vmsContent(snapshot: snapshot, running: running, recent: recent)
              }
              .padding(.horizontal, NativeMetrics.pagePadding)
              .padding(.bottom, NativeMetrics.pagePadding)
              .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            }
            .scrollContentBackground(.hidden)
            .clipped()
          }
        }
      }
      .onAppear {
        model.refreshVMs()
      }
      .sheet(item: $inspectedVM) { vm in
        vmDetailDialog(vm)
      }
      .alert(
        model.L("停止全部 \(running.count) 台沙箱？", "Stop all \(running.count) sandboxes?"),
        isPresented: $model.confirmStopAllSandboxes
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

    @ViewBuilder
    private func vmsContent(
      snapshot: VMRuntimeSnapshot?,
      running: [VMInstanceSnapshot],
      recent: [VMInstanceSnapshot]
    ) -> some View {
      VStack(alignment: .leading, spacing: NativeMetrics.sectionSpacing) {
        sandboxSummaryStrip(snapshot: snapshot, running: running, recent: recent)

        if let snapshot {
          if snapshot.staleRunningCount > 0 {
            let staleCount = snapshot.staleRunningCount
            let profileChangedCount = running.filter { $0.staleReason == .workspaceProfileChanged }.count
            NativeCalloutBanner(
              icon: "arrow.triangle.2.circlepath",
              tone: NativePalette.warning,
              message: profileChangedCount > 0
                ? model.L(
                  "\(profileChangedCount) 台沙箱所属项目已切换账号，点「重启换号」立即生效。",
                  "\(profileChangedCount) sandbox(es) switched accounts. Click 'Switch & Restart' to apply."
                )
                : model.L(
                  "\(staleCount) 台沙箱配置已更新，重启后生效。",
                  "\(staleCount) sandbox(es) need a restart to apply updated config."
                )
            )
          }

          NativeSection {
            if running.isEmpty {
              NativeEmptyState(
                icon: "terminal",
                title: model.L("暂无运行中的沙箱", "No Running Sandboxes"),
                subtitle: model.L("在项目列表启动任意工作区即可创建隔离沙箱。", "Launch a project from Projects to start a sandbox."),
                primaryTitle: model.L("前往项目列表", "Open Projects"),
                primaryAction: {
                  model.workspacesTab = .projects
                  model.route = .workspaces
                }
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
    }

    private func sandboxSummaryStrip(
      snapshot: VMRuntimeSnapshot?,
      running: [VMInstanceSnapshot],
      recent: [VMInstanceSnapshot]
    ) -> some View {
      let runtimeLabel = (snapshot?.runtimeName ?? model.overview?.runtime ?? "Apple Container")
        .lowercased().contains("docker") ? "Docker" : "Apple Container"
      let memMB = snapshot?.totalMemoryMB ?? 0
      let memLabel: String = {
        guard !running.isEmpty else { return "0 MB" }
        return memMB >= 1024
          ? String(format: "%.2f GB", memMB / 1024.0)
          : "\(Int(memMB.rounded())) MB"
      }()
      let staleCount = snapshot?.staleRunningCount ?? 0

      return HStack(spacing: 0) {
        NativeKPICell(
          title: model.L("运行中沙箱", "Running"),
          value: "\(running.count)",
          subtitle: staleCount > 0
            ? model.L("\(staleCount) 台待重启", "\(staleCount) need restart")
            : runtimeLabel,
          valueColor: running.isEmpty ? NativePalette.textPrimary : NativePalette.success
        )

        Rectangle().fill(NativePalette.border).frame(width: 1)

        NativeKPICell(
          title: model.L("总内存占用", "Memory"),
          value: memLabel,
          subtitle: running.isEmpty
            ? model.L("无容器占用", "No active containers")
            : model.L("含代理与隔离环境", "Containers & sidecars")
        )

        Rectangle().fill(NativePalette.border).frame(width: 1)

        NativeKPICell(
          title: model.L("最近会话", "Recent"),
          value: "\(recent.count)",
          subtitle: model.L("历史退出记录", "Exited sessions")
        )
      }
      .fixedSize(horizontal: false, vertical: true)
      .background(NativePalette.surface)
      .clipShape(RoundedRectangle(cornerRadius: NativeMetrics.cardRadius))
      .overlay(
        RoundedRectangle(cornerRadius: NativeMetrics.cardRadius)
          .strokeBorder(NativePalette.border, lineWidth: 1)
      )
    }

    private func pageHeader(snapshot: VMRuntimeSnapshot?, running: [VMInstanceSnapshot]) -> some View {
      HStack(alignment: .center, spacing: 10) {
        HStack(spacing: 7) {
          NativeStatusDot(
            color: running.isEmpty ? NativePalette.textTertiary : NativePalette.success,
            size: 6
          )
          if let snapshot, !running.isEmpty {
            let memLabel = snapshot.totalMemoryMB >= 1024
              ? String(format: "%.2f GB", snapshot.totalMemoryMB / 1024.0)
              : "\(Int(snapshot.totalMemoryMB.rounded())) MB"
            Text(
              model.L(
                "\(running.count) 台沙箱运行中 · 内存 \(memLabel)",
                "\(running.count) running · \(memLabel)"
              )
            )
            .font(.system(size: 12).monospacedDigit())
            .foregroundStyle(NativePalette.textSecondary)
          } else {
            Text(model.L("暂无运行中的沙箱", "No active sandboxes"))
              .font(.system(size: 12))
              .foregroundStyle(NativePalette.textSecondary)
          }
        }

        Spacer(minLength: 8)

        HStack(spacing: 8) {
          Button {
            model.refreshVMs()
          } label: {
            PhosphorIcon(.arrowsClockwise, size: 14)
          }
          .buttonStyle(NativeIconButtonStyle(bordered: true))
          .help(model.L("刷新", "Refresh"))

          if !running.isEmpty {
            Button(model.L("全部停止", "Stop All")) {
              model.confirmStopAllSandboxes = true
            }
            .buttonStyle(NativeSecondaryButtonStyle())
          }
        }
      }
      .padding(.top, 12)
    }

    private func runningVMRow(_ vm: VMInstanceSnapshot) -> some View {
      let isStopping = model.stoppingSessionIDs.contains(vm.sessionId)
      let isRestarting = model.restartingSessionIDs.contains(vm.sessionId)
      let isProfileChanged = vm.staleReason == .workspaceProfileChanged
      let isStale = vm.staleReason != nil
      let busy = isStopping || isRestarting

      return HStack(spacing: 10) {
        Button {
          inspectedVM = vm
        } label: {
          HStack(spacing: 10) {
            NativeStatusDot(
              color: isStale ? NativePalette.warning : NativePalette.success,
              size: 6
            )

            AgentBrandBadge(agentId: vm.primaryAgent, size: 20)

            VStack(alignment: .leading, spacing: 2) {
              HStack(spacing: 6) {
                Text(vm.workspaceName)
                  .font(.system(size: 13, weight: .semibold))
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
            if isStale {
              Button {
                Task { await model.restartVM(vm) }
              } label: {
                HStack(spacing: 5) {
                  PhosphorIcon(.arrowsClockwise, size: 12)
                    .foregroundStyle(NativePalette.warning)
                  Text(
                    isProfileChanged
                      ? (isRestarting ? model.L("换号中…", "Switching…") : model.L("重启换号", "Switch & Restart"))
                      : (isRestarting ? model.L("重启中…", "Restarting…") : model.L("重启", "Restart"))
                  )
                }
              }
              .buttonStyle(NativeRowActionButtonStyle())
              .disabled(busy)
            }

            Button {
              Task { await model.launch(workspacePath: vm.workspacePath, mode: "sh") }
            } label: {
              HStack(spacing: 5) {
                PhosphorIcon(.terminal, size: 12)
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
                HStack(spacing: 4) {
                  PhosphorIcon(.arrowsClockwise, size: 12)
                  Text(isRestarting ? model.L("重启中", "Restarting") : model.L("重启", "Restart"))
                }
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
                PhosphorIcon(.power, size: 14)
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
              color: vm.staleReason != nil ? NativePalette.warning : NativePalette.success,
              size: 6
            )
          }
        )

        VStack(alignment: .leading, spacing: 14) {
          NativeSection(model.L("实例信息", "Instance")) {
            vmDetailKVRow(model.L("绑定账号", "Account"), vm.profile)
            Divider()
            vmDetailKVRow(model.L("容器镜像", "Image"), compactImage, help: vm.image)
            Divider()
            vmDetailKVRow(model.L("启动时间", "Started"), Self.timeFormatter.string(from: vm.startedAt))
            Divider()
            vmDetailKVRow(model.L("会话 ID", "Session"), String(vm.sessionId.prefix(8)))
            Divider()
            vmDetailKVRow(
              model.L("项目目录", "Path"),
              model.shortenPath(vm.workspacePath),
              help: vm.workspacePath
            )
          }

          NativeSection(model.L("网络与出口", "Network")) {
            vmDetailKVRow(model.L("容器地址", "Container"), "\(vm.guestHostname) · \(vm.guestIP)")
            Divider()
            vmDetailKVRow(model.L("当前出口", "Exit"), exitText)
          }
        }
        .padding(16)

        NativeDialogFooter(
          leading: {
            Button(model.L("复制信息", "Copy")) {
              copyVMDetail(vm)
            }
            .buttonStyle(NativeRowActionButtonStyle(subtle: true))

            Button(model.L("查看流量", "Traffic")) {
              inspectedVM = nil
              model.inspectVMRouting(vm)
            }
            .buttonStyle(NativeRowActionButtonStyle(subtle: true))

            Button(model.L("访达打开", "Finder")) {
              model.revealPath(vm.workspacePath)
            }
            .buttonStyle(NativeRowActionButtonStyle(subtle: true))
          },
          trailing: {
            Button(model.L("完成", "Done")) {
              inspectedVM = nil
            }
            .buttonStyle(NativePrimaryButtonStyle())
            .keyboardShortcut(.defaultAction)
          }
        )
      }
      .frame(width: 468)
      .fixedSize(horizontal: false, vertical: true)
      .background(NativePalette.canvas)
    }

    private func vmDetailKVRow(_ label: String, _ value: String, help: String? = nil) -> some View {
      HStack(alignment: .center, spacing: 12) {
        Text(label)
          .font(.system(size: 12.5, weight: .medium))
          .foregroundStyle(NativePalette.textPrimary)
          .lineLimit(1)
        Spacer(minLength: 8)
        Text(value)
          .font(.system(size: 12, weight: .regular))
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
          HStack(spacing: 4) {
            PhosphorIcon(.play, size: 11)
            Text(isLaunching ? model.L("启动中", "Starting") : model.L("启动", "Relaunch"))
          }
        }
        .buttonStyle(NativeRowActionButtonStyle(subtle: true))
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
      case .workspaceProfileChanged:
        return model.L("账号已变更，待重启", "Account changed")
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
