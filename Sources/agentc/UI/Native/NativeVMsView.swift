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
        model.refreshMacOSVMs()
      }
      .sheet(item: $inspectedVM) { vm in
        vmDetailDialog(vm)
      }
      .alert(
        model.L(
          "停止全部 \(running.count) 个运行中会话？",
          running.count == 1 ? "Stop 1 active session?" : "Stop all \(running.count) active sessions?"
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
        pendingForceKillVM?.isLocalSession == true
          ? model.L("强制结束本地会话？", "Force kill local session?")
          : model.L("强制结束隔离 VM？", "Force kill isolated VM?"),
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
      let runningLocal = running.filter(\.isLocalSession)
      let runningIsolatedVMs = running.filter { !$0.isLocalSession }

      VStack(alignment: .leading, spacing: NativeMetrics.sectionSpacing) {
        if snapshot != nil {
          if running.isEmpty {
            NativeSection {
              NativeEmptyState(
                icon: "terminal",
                title: model.L("没有运行中的会话", "No active sessions"),
                subtitle: model.L("启动项目后会显示在这里。", "Start a project and it appears here.")
              )
            }
          } else {
            if !runningLocal.isEmpty {
              NativeSection(
                model.L(
                  "本地极速会话 (\(runningLocal.count))",
                  "Local Fast Sessions (\(runningLocal.count))"
                )
              ) {
                ForEach(Array(runningLocal.enumerated()), id: \.element.sessionId) { idx, session in
                  if idx > 0 { NativeDivider() }
                  runningVMRow(session)
                }
              }
            }

            if !runningIsolatedVMs.isEmpty {
              NativeSection(
                model.L(
                  "隔离 Linux VM (\(runningIsolatedVMs.count))",
                  "Isolated Linux VMs (\(runningIsolatedVMs.count))"
                )
              ) {
                ForEach(Array(runningIsolatedVMs.enumerated()), id: \.element.sessionId) { idx, vm in
                  if idx > 0 { NativeDivider() }
                  runningVMRow(vm)
                }
              }
            }
          }

          if !recent.isEmpty {
            recentVMsCard(recent: recent)
          }

          macOSMicroVMSection

          localSecurityToolsSection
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

    private var macOSMicroVMSection: some View {
      let golden = model.macOSVMGolden
      let vmProfiles = model.macOSVMProfiles
      let existingNames = Set(vmProfiles.map(\.profileName))
      let cloneableProfiles = (model.profiles?.profiles.map(\.name) ?? ["default"])
        .filter { !existingNames.contains($0) }

      return NativeSection(
        model.L("原生 macOS 微虚机（完全硬件与桌面隔离）", "Native macOS Micro-VMs (Full Hardware & Desktop Isolation)")
      ) {
        HStack(spacing: 8) {
          PhosphorIcon(.appWindow, size: .md)
            .foregroundStyle(golden != nil ? NativePalette.success : NativePalette.textSecondary)

          VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
              Text(model.L("macOS 母盘", "macOS Golden Image"))
                .font(.ui(.body, .semibold))
                .foregroundStyle(NativePalette.textPrimary)

              if let golden {
                let ver = golden.metadata.map { "macOS \($0.macOSVersion)" } ?? model.L("已就绪", "Ready")
                NativeBadge(text: ver, color: NativePalette.success)
              } else {
                NativeBadge(text: model.L("未安装", "Not Installed"), color: NativePalette.textSecondary)
              }
            }

            Text(
              model.macOSVMSetupStatus
                ?? (golden != nil
                  ? model.L(
                    "APFS 秒克隆（几乎 0 增量）· 独立 ECID/UUID · 零 NAT 代理网卡 · 1–2 秒快照秒醒",
                    "APFS instant clone (~0 GB) · unique ECID/UUID · zero-NAT SOCKS5 · 1–2s snapshot resume"
                  )
                  : model.L(
                    "首次下载官方 IPSW 安装一次母盘后，可为每个账号秒克隆独立虚拟 Mac 跑 Claude Desktop",
                    "Install once from Apple IPSW, then instantly clone isolated macOS VMs per account"
                  ))
            )
            .font(.ui(.callout))
            .foregroundStyle(NativePalette.textSecondary)
            .lineLimit(2)
          }

          Spacer(minLength: 8)

          if golden == nil {
            Button {
              model.setupMacOSVMGoldenImage()
            } label: {
              HStack(spacing: 6) {
                if model.isSettingUpMacOSVM {
                  ProgressView().controlSize(.mini)
                } else {
                  PhosphorIcon(.downloadSimple, size: .sm)
                }
                Text(
                  model.isSettingUpMacOSVM
                    ? model.L("安装中…", "Installing…")
                    : model.L("安装母盘", "Setup Base")
                )
              }
            }
            .buttonStyle(NativeRowActionButtonStyle())
            .disabled(model.isSettingUpMacOSVM)
          } else if !cloneableProfiles.isEmpty {
            NativeMenuButton(
              compact: true,
              dialogTitle: model.L("克隆独立 Mac", "Clone macOS VM"),
              entries: {
                cloneableProfiles.map { name in
                  .item(
                    model.L("为账号「\(name)」克隆", "Clone for '\(name)'"),
                    systemImage: "plus.square.on.square"
                  ) {
                    model.cloneMacOSVM(profileName: name)
                  }
                }
              }
            ) {
              HStack(spacing: 6) {
                PhosphorIcon(.plus, size: .sm)
                Text(model.L("克隆账号", "Clone Profile"))
                  .font(.ui(.subheadline, .medium))
              }
            }
          }
        }
        .padding(.horizontal, NativeMetrics.rowPadH)
        .padding(.vertical, 8)

        ForEach(vmProfiles, id: \.profileName) { vm in
          NativeDivider()
          macOSVMProfileRow(vm)
        }
      }
    }

    private func macOSVMProfileRow(_ vm: MacOSVMProfileConfig) -> some View {
      let activePID = model.macOSVMActivePIDs[vm.profileName]
      let isRunning = activePID != nil
      let isBusy = model.busyMacOSVMProfiles.contains(vm.profileName)
      let ecid = model.macOSVMECIDPrefixes[vm.profileName] ?? "-"

      return HStack(spacing: 8) {
        NativeStatusDot(
          color: isRunning
            ? NativePalette.success
            : (vm.hasSavedState ? NativePalette.accent : NativePalette.textTertiary)
        )

        VStack(alignment: .leading, spacing: 2) {
          HStack(spacing: 6) {
            Text(vm.profileName)
              .font(.ui(.body, .semibold))
              .foregroundStyle(NativePalette.textPrimary)

            NativeBadge(text: "ECID \(ecid)", color: NativePalette.textSecondary)

            if isRunning {
              NativeBadge(text: model.L("运行中", "Running"), color: NativePalette.success)
            } else if vm.hasSavedState {
              NativeBadge(text: model.L("快照就绪", "Snapshot"), color: NativePalette.accent)
            }
          }

          Text("\(vm.cpus) CPU · \(vm.memoryGiB) GiB · \(vm.displayWidth)×\(vm.displayHeight)")
            .font(.ui(.callout).monospacedDigit())
            .foregroundStyle(NativePalette.textSecondary)
        }

        Spacer(minLength: 8)

        if isRunning {
          Button {
            model.suspendMacOSVM(profileName: vm.profileName)
          } label: {
            HStack(spacing: 6) {
              PhosphorIcon(.pause, size: .sm)
              Text(model.L("挂起存快照", "Suspend"))
            }
          }
          .buttonStyle(NativeRowActionButtonStyle())
          .disabled(isBusy)
        } else {
          Button {
            model.startMacOSVM(profileName: vm.profileName)
          } label: {
            HStack(spacing: 6) {
              PhosphorIcon(.play, size: .sm)
              Text(
                vm.hasSavedState
                  ? model.L("秒醒", "Resume")
                  : model.L("启动", "Start")
              )
            }
          }
          .buttonStyle(NativeRowActionButtonStyle())
          .disabled(isBusy)

          Button {
            model.deleteMacOSVM(profileName: vm.profileName)
          } label: {
            PhosphorIcon(.trash, size: .sm)
          }
          .buttonStyle(NativeIconButtonStyle(destructive: true))
          .disabled(isBusy)
          .help(model.L("删除该虚拟 Mac", "Delete macOS VM"))
        }
      }
      .padding(.horizontal, NativeMetrics.rowPadH)
      .padding(.vertical, 8)
    }

    private var localSecurityToolsSection: some View {
      let profileNames = model.profiles?.profiles.map(\.name) ?? ["default"]
      let desktopInstalled = model.isClaudeDesktopInstalled

      return NativeSection(
        model.L("隔离桌面与实时隐私自检", "Isolated Desktop & Live Privacy Check")
      ) {
        HStack(spacing: 8) {
          PhosphorIcon(.shield, size: .md)
            .foregroundStyle(desktopInstalled ? NativePalette.accent : NativePalette.textSecondary)

          VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
              Text(model.L("隔离版 Claude Desktop", "Isolated Claude Desktop"))
                .font(.ui(.body, .semibold))
                .foregroundStyle(NativePalette.textPrimary)

              NativeBadge(
                text: desktopInstalled ? model.L("已检测到", "Installed") : model.L("未安装", "Not Found"),
                color: desktopInstalled ? NativePalette.success : NativePalette.textSecondary
              )
            }
            Text(
              model.L(
                "本地围栏运行 Claude Desktop · 强制代理、封 DeviceCheck / ShipIt / VPN 枚举",
                "Runs Claude Desktop behind hardened Seatbelt · blocks DeviceCheck, ShipIt & VPN leaks"
              )
            )
            .font(.ui(.callout))
            .foregroundStyle(NativePalette.textSecondary)
          }

          Spacer(minLength: 8)

          NativeMenuButton(
            compact: true,
            dialogTitle: model.L("选择账号启动 Claude Desktop", "Launch Isolated Desktop"),
            entries: {
              profileNames.map { name in
                .item(
                  model.L("以账号「\(name)」启动", "Launch as '\(name)'"),
                  systemImage: "macwindow"
                ) {
                  model.launchIsolatedDesktop(profileName: name)
                }
              }
            }
          ) {
            HStack(spacing: 6) {
              PhosphorIcon(.play, size: .sm)
              Text(model.L("启动 Desktop", "Launch"))
                .font(.ui(.subheadline, .medium))
            }
          }
          .disabled(!desktopInstalled)
        }
        .padding(.horizontal, NativeMetrics.rowPadH)
        .padding(.vertical, 8)

        NativeDivider()

        VStack(alignment: .leading, spacing: 8) {
          HStack(spacing: 8) {
            PhosphorIcon(.shieldCheck, size: .md)
              .foregroundStyle(
                model.isolationReport?.allPassed == true
                  ? NativePalette.success
                  : NativePalette.accent
              )

            VStack(alignment: .leading, spacing: 2) {
              HStack(spacing: 6) {
                Text(model.L("本机实时内核隐私自检", "Live Kernel Privacy Self-Test"))
                  .font(.ui(.body, .semibold))
                  .foregroundStyle(NativePalette.textPrimary)

                if let report = model.isolationReport {
                  NativeBadge(
                    text: "\(report.allPassed ? "PASS" : "WARN") \(report.passedCount)/\(report.totalCount)",
                    color: report.allPassed ? NativePalette.success : NativePalette.danger
                  )
                }
              }
              Text(
                model.L(
                  "现场运行 10 项真实 Seatbelt 与代理探针（直连 IP / DNS / SSRF / UUID / DeviceCheck / VPN / 写盘）",
                  "Runs 10 live Seatbelt & proxy probes (IP, DNS, SSRF, UUID, DeviceCheck, VPN, writes)"
                )
              )
              .font(.ui(.callout))
              .foregroundStyle(NativePalette.textSecondary)
            }

            Spacer(minLength: 8)

            Button {
              model.runIsolationVerification(privacy: .paranoid)
            } label: {
              HStack(spacing: 6) {
                if model.isVerifyingIsolation {
                  ProgressView().controlSize(.mini)
                } else {
                  PhosphorIcon(.shieldCheck, size: .sm)
                }
                Text(
                  model.isVerifyingIsolation
                    ? model.L("检测中…", "Checking…")
                    : model.L("运行自检", "Run Check")
                )
              }
            }
            .buttonStyle(NativeRowActionButtonStyle())
            .disabled(model.isVerifyingIsolation)
          }

          if let report = model.isolationReport {
            VStack(alignment: .leading, spacing: 4) {
              ForEach(report.probes, id: \.id) { probe in
                HStack(spacing: 6) {
                  PhosphorIcon(probe.passed ? .checkCircle : .warning, size: .xs)
                    .foregroundStyle(probe.passed ? NativePalette.success : NativePalette.danger)
                  Text(probe.id)
                    .font(.ui(.subheadline, .semibold, mono: true))
                    .foregroundStyle(NativePalette.textPrimary)
                  Text(probe.detail)
                    .font(.ui(.subheadline))
                    .foregroundStyle(NativePalette.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                  Spacer(minLength: 4)
                }
              }
            }
            .padding(8)
            .background(
              NativePalette.surfaceSubtle,
              in: RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
            )
          }
        }
        .padding(.horizontal, NativeMetrics.rowPadH)
        .padding(.vertical, 8)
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

                NativeBadge(
                  text: sessionModeBadgeLabel(vm),
                  color: vm.isLocalSession ? NativePalette.accent : NativePalette.textSecondary
                )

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
            .help(
              vm.isLocalSession
                ? model.L("停止本地会话", "Stop Local Session")
                : model.L("停止隔离 VM", "Stop Isolated VM")
            )

            NativeMenuButton(
              compact: true,
              iconOnly: true,
              borderlessAtRest: true,
              dialogTitle: vm.isLocalSession
                ? model.L("会话操作", "Session Actions")
                : model.L("VM 操作", "VM Actions"),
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
            vmDetailKVRow(model.L("运行模式", "Mode"), sessionModeDetailLabel(vm))
            if !vm.isLocalSession {
              NativeDivider()
              vmDetailKVRow(model.L("镜像", "Image"), compactImage, help: vm.image)
              NativeDivider()
              vmDetailKVRow(model.L("容器", "Container"), "\(vm.guestHostname) · \(vm.guestIP)")
            }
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

        NativeBadge(
          text: vm.isLocalSession ? model.L("本地", "Local") : "VM",
          color: vm.isLocalSession ? NativePalette.accent : NativePalette.textSecondary
        )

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

    private func sessionModeBadgeLabel(_ vm: VMInstanceSnapshot) -> String {
      guard vm.isLocalSession else {
        return model.L("隔离 VM", "Isolated VM")
      }
      switch vm.localFenceModeRaw {
      case "proxy-only":
        return model.L("极致围栏", "Proxy-Only")
      case "off":
        return model.L("无围栏", "No Fence")
      default:
        return model.L("本地极速", "Local Fast")
      }
    }

    private func sessionModeDetailLabel(_ vm: VMInstanceSnapshot) -> String {
      guard vm.isLocalSession else {
        return model.L("隔离 Linux VM", "Isolated Linux VM")
      }
      switch vm.localFenceModeRaw {
      case "proxy-only":
        return model.L("本地极速 · 极致围栏（仅代理）", "Local Fast · Proxy-Only Fence")
      case "off":
        return model.L("本地极速 · 无围栏", "Local Fast · Fence Off")
      default:
        return model.L("本地极速 · 标准围栏（放本机）", "Local Fast · Standard Fence")
      }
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
