#if os(macOS) && canImport(SwiftUI) && canImport(AppKit)
  import SwiftUI

  /// Dedicated top-level workspace for Tier 4 native Apple Silicon macOS Micro-VMs,
  /// VirtioFS Finder auto-mount configuration, isolated Claude Desktop, and live privacy checks.
  struct NativeMacOSVMView: View {
    @Bindable var model: NativeAppModel

    @State private var configuringVM: MacOSVMProfileConfig?
    @State private var showCloneSheet = false
    @State private var cloneSourceProfile: String?
    @State private var pendingDeleteProfile: String?
    @State private var pendingForceStopProfile: String?

    private var isProxyReady: Bool {
      guard let proxy = model.proxyStatus else { return false }
      return proxy.enabled && !proxy.nodes.isEmpty
    }

    private var proxySummaryText: String {
      guard isProxyReady else {
        return model.L("未开启", "Off")
      }
      if let node = model.proxyStatus?.selectedNode, !node.isEmpty {
        return node
      }
      return model.L("已就绪", "Ready")
    }

    var body: some View {
      ScrollView {
        VStack(alignment: .leading, spacing: NativeMetrics.sectionSpacing) {
          summaryStrip

          if !isProxyReady {
            proxyRequiredBanner
          }

          virtualMacsSection

          goldenImageSection

          localPrivacyToolsSection
        }
        .padding(.horizontal, NativeMetrics.pagePadding)
        .padding(.vertical, 16)
        .frame(maxWidth: NativeMetrics.pageMaxWidth, alignment: .leading)
        .frame(maxWidth: .infinity, alignment: .top)
      }
      .background(NativePalette.canvas)
      .onAppear {
        model.refreshMacOSVMs()
      }
      .sheet(item: $configuringVM) { vm in
        MacOSVMConfigureSheet(model: model, initialConfig: vm) {
          configuringVM = nil
        }
      }
      .sheet(isPresented: $showCloneSheet) {
        MacOSVMCloneSheet(model: model, initialSourceProfile: cloneSourceProfile) {
          showCloneSheet = false
          cloneSourceProfile = nil
        }
      }
      .alert(
        model.L("删除虚拟 Mac？", "Delete macOS VM?"),
        isPresented: Binding(
          get: { pendingDeleteProfile != nil },
          set: { if !$0 { pendingDeleteProfile = nil } }
        ),
        presenting: pendingDeleteProfile
      ) { profile in
        Button(model.L("取消", "Cancel"), role: .cancel) {
          pendingDeleteProfile = nil
        }
        Button(model.L("确认删除", "Delete"), role: .destructive) {
          model.deleteMacOSVM(profileName: profile)
          pendingDeleteProfile = nil
        }
      } message: { profile in
        Text(
          model.L(
            "将永久删除「\(profile)」的独立系统盘、ECID 标识和内存快照，不会影响母盘和宿主机项目文件。",
            "Permanently removes the cloned disk, ECID, and snapshot for '\(profile)'. Golden image and host projects are untouched."
          )
        )
      }
      .alert(
        model.L("强制关闭虚拟 Mac？", "Force Power Off macOS VM?"),
        isPresented: Binding(
          get: { pendingForceStopProfile != nil },
          set: { if !$0 { pendingForceStopProfile = nil } }
        ),
        presenting: pendingForceStopProfile
      ) { profile in
        Button(model.L("取消", "Cancel"), role: .cancel) {
          pendingForceStopProfile = nil
        }
        Button(model.L("强制关机", "Force Power Off"), role: .destructive) {
          model.forceStopMacOSVM(profileName: profile)
          pendingForceStopProfile = nil
        }
      } message: { profile in
        Text(
          model.L(
            "将直接切断「\(profile)」电源而不保存内存快照（适合系统卡在初始化向导时使用）。",
            "Powers off '\(profile)' without saving a resume snapshot."
          )
        )
      }
    }

    // MARK: - Top Summary Strip

    private var summaryStrip: some View {
      let golden = model.macOSVMGolden
      let runningCount = model.macOSVMActivePIDs.count
      let totalCount = model.macOSVMProfiles.count

      return NativeSection {
        HStack(spacing: 0) {
          NativeKPICell(
            title: model.L("运行槽位（Apple 上限 2）", "Active Slots (Apple cap 2)"),
            value: "\(runningCount) / \(MacOSVMStore.maxConcurrentMacOSVMs)",
            subtitle: totalCount == 0
              ? model.L("尚未克隆实例", "No cloned VMs yet")
              : model.L("共 \(totalCount) 台独立虚拟 Mac", "\(totalCount) cloned macOS VMs"),
            valueColor: runningCount > 0 ? NativePalette.success : NativePalette.textPrimary
          )

          NativeDivider()

          NativeKPICell(
            title: model.L("macOS 母盘", "Golden Base Image"),
            value: golden.flatMap { $0.metadata.map { "macOS \($0.macOSVersion)" } }
              ?? (golden != nil ? model.L("已就绪", "Ready") : model.L("未安装", "Missing")),
            subtitle: golden != nil
              ? model.L("APFS 写时复制秒克隆", "APFS CoW instant clone")
              : model.L("首次安装一次即可反复克隆", "Install once, clone instantly"),
            valueColor: golden != nil ? NativePalette.success : NativePalette.textSecondary
          )

          NativeDivider()

          NativeKPICell(
            title: model.L("零 NAT 代理出口", "Zero-NAT Proxy Egress"),
            value: proxySummaryText,
            subtitle: isProxyReady
              ? model.L("虚拟网卡强制经代理出网", "Virtual NIC forced via proxy")
              : model.L("需先开启网络防封代理", "Enable Network Shield first"),
            valueColor: isProxyReady ? NativePalette.accent : NativePalette.warning
          )
        }
      }
    }

    private var proxyRequiredBanner: some View {
      NativeCalloutBanner(
        icon: "exclamationmark.triangle",
        tone: NativePalette.warning,
        message: model.L(
          "虚拟 Mac 强制零 NAT 经代理出网以防止真实 IP 泄露。请先在「网络」中开启防封代理再启动虚拟 Mac。",
          "macOS VMs enforce zero-NAT proxy egress to prevent IP leaks. Enable Network Shield before starting a VM."
        ),
        actionTitle: model.L("去开启网络", "Open Network")
      ) {
        model.route = .proxy
        model.openProxy()
      }
    }

    // MARK: - Cloned Virtual Macs

    private var virtualMacsSection: some View {
      let golden = model.macOSVMGolden
      let vmProfiles = model.macOSVMProfiles
      let existingNames = Set(vmProfiles.map(\.profileName))
      let quickCloneProfiles = (model.profiles?.profiles.map(\.name) ?? ["default"])
        .filter { !existingNames.contains($0) }

      return NativeSection(
        model.L("独立虚拟 Mac（访达自动挂载项目）", "Cloned macOS VMs (Finder Auto-Mount)"),
        headerTrailing: {
          if golden != nil {
            HStack(spacing: 6) {
              if !quickCloneProfiles.isEmpty {
                NativeMenuButton(
                  compact: true,
                  dialogTitle: model.L("快速按账号克隆", "Quick Clone for Account"),
                  entries: {
                    quickCloneProfiles.map { name in
                      .item(
                        model.L("一键克隆「\(name)」", "Quick Clone '\(name)'"),
                        systemImage: "plus.circle"
                      ) {
                        let defaultMounts = model.workspaces?.workspaces.first.map { [$0.path] } ?? []
                        model.cloneMacOSVM(profileName: name, sharedDirectories: defaultMounts)
                      }
                    }
                  }
                ) {
                  HStack(spacing: 4) {
                    PhosphorIcon(.userPlus, size: .sm)
                    Text(model.L("一键克隆账号", "Quick Clone"))
                      .font(.ui(.subheadline, .medium))
                  }
                }
              }

              Button {
                cloneSourceProfile = nil
                showCloneSheet = true
              } label: {
                HStack(spacing: 6) {
                  PhosphorIcon(.plus, size: .sm)
                  Text(model.L("自定义新建", "New VM"))
                }
              }
              .buttonStyle(NativeRowActionButtonStyle())
            }
          }
        }
      ) {
        if vmProfiles.isEmpty {
          NativeEmptyState(
            icon: "macwindow",
            title: golden != nil
              ? model.L("还没有克隆的虚拟 Mac", "No macOS VMs yet")
              : model.L("先安装一次 macOS 母盘", "Install the macOS Golden Image first"),
            subtitle: golden != nil
              ? model.L(
                "点击右上角「一键克隆账号」或「自定义新建」，毫秒级 APFS 克隆出一台独立 ECID 虚拟 Mac；挂载的项目会自动出现在访达「我的共享文件」中。",
                "Clone an isolated macOS VM with a unique ECID in milliseconds via APFS CoW. Mounted projects auto-appear in Finder → My Shared Files."
              )
              : model.L(
                "在下方安装母盘后，就可以为每个账号秒克隆独立虚拟 Mac，完整隔离硬件 UUID、DeviceCheck 与系统状态。",
                "Once the golden image is installed below, clone isolated macOS VMs per account with independent ECID and zero-NAT networking."
              )
          )
        } else {
          ForEach(Array(vmProfiles.enumerated()), id: \.element.profileName) { idx, vm in
            if idx > 0 { NativeDivider() }
            macOSVMProfileRow(vm)
          }
        }
      }
    }

    private func macOSVMProfileRow(_ vm: MacOSVMProfileConfig) -> some View {
      let activePID = model.macOSVMActivePIDs[vm.profileName]
      let isRunning = activePID != nil
      let isBusy = model.busyMacOSVMProfiles.contains(vm.profileName)
      let ecid = model.macOSVMECIDPrefixes[vm.profileName] ?? "-"
      let mountNames = vm.sharedDirectories.map { URL(fileURLWithPath: $0).lastPathComponent }

      return HStack(alignment: .center, spacing: 12) {
        NativeStatusDot(
          color: isRunning
            ? NativePalette.success
            : (vm.hasSavedState ? NativePalette.accent : NativePalette.textTertiary)
        )

        VStack(alignment: .leading, spacing: 4) {
          HStack(spacing: 6) {
            Text(vm.profileName)
              .font(.ui(.body, .semibold))
              .foregroundStyle(NativePalette.textPrimary)

            NativeBadge(text: "ECID \(ecid)", color: NativePalette.textSecondary)

            if isRunning {
              NativeBadge(text: model.L("运行中", "Running"), color: NativePalette.success)
            } else if vm.hasSavedState {
              NativeBadge(text: model.L("快照就绪", "Snapshot"), color: NativePalette.accent)
            } else {
              NativeBadge(text: model.L("已停止", "Stopped"), color: NativePalette.textTertiary)
            }
          }

          HStack(spacing: 8) {
            Text("\(vm.cpus) CPU · \(vm.memoryGiB) GiB · \(vm.displayWidth)×\(vm.displayHeight)")
              .font(.ui(.callout).monospacedDigit())
              .foregroundStyle(NativePalette.textSecondary)

            Text("·")
              .font(.ui(.callout))
              .foregroundStyle(NativePalette.textTertiary)

            if mountNames.isEmpty {
              HStack(spacing: 4) {
                PhosphorIcon(.shield, size: .xs)
                  .foregroundStyle(NativePalette.textSecondary)
                Text(model.L("纯隔离（未挂载宿主机目录）", "Pure isolation (no shared folders)"))
                  .font(.ui(.callout))
                  .foregroundStyle(NativePalette.textSecondary)
              }
            } else {
              HStack(spacing: 4) {
                PhosphorIcon(.folderSimple, size: .xs)
                  .foregroundStyle(NativePalette.accent)
                Text(
                  model.L(
                    "访达自动挂载：\(mountNames.joined(separator: ", "))",
                    "My Shared Files: \(mountNames.joined(separator: ", "))"
                  )
                )
                .font(.ui(.callout))
                .foregroundStyle(NativePalette.textPrimary)
                .lineLimit(1)
                .truncationMode(.tail)
              }
              .help(
                vm.sharedDirectories
                  .map { "/Volumes/My Shared Files/\(URL(fileURLWithPath: $0).lastPathComponent)  ←  \($0)" }
                  .joined(separator: "\n")
              )
            }
          }
        }

        Spacer(minLength: 8)

        HStack(spacing: 6) {
          if isRunning {
            Button {
              model.focusMacOSVM(profileName: vm.profileName)
            } label: {
              HStack(spacing: 6) {
                PhosphorIcon(.appWindow, size: .sm)
                Text(model.L("前置窗口", "Focus"))
              }
            }
            .buttonStyle(NativeRowActionButtonStyle())

            Button {
              model.suspendMacOSVM(profileName: vm.profileName)
            } label: {
              HStack(spacing: 6) {
                PhosphorIcon(.pause, size: .sm)
                Text(model.L("挂起存快照", "Suspend"))
              }
            }
            .buttonStyle(NativeRowActionButtonStyle(subtle: true))
            .disabled(isBusy)

            NativeMenuButton(
              compact: true,
              iconOnly: true,
              borderlessAtRest: true,
              dialogTitle: model.L("虚拟 Mac 操作", "VM Actions"),
              entries: {
                [
                  .item(model.L("在访达中显示磁盘", "Reveal Disk in Finder"), systemImage: "folder") {
                    model.revealMacOSVMInFinder(profileName: vm.profileName)
                  },
                  .divider,
                  .item(model.L("强制关机", "Force Power Off"), destructive: true, systemImage: "xmark.octagon") {
                    pendingForceStopProfile = vm.profileName
                  },
                ]
              }
            ) {
              PhosphorIcon(.dotsThree, size: .sm)
                .foregroundStyle(NativePalette.textSecondary)
            }
          } else {
            Button {
              model.startMacOSVM(profileName: vm.profileName)
            } label: {
              HStack(spacing: 6) {
                PhosphorIcon(.play, size: .sm)
                Text(vm.hasSavedState ? model.L("秒醒", "Resume") : model.L("启动", "Start"))
              }
            }
            .buttonStyle(NativePrimaryButtonStyle(compact: true))
            .disabled(isBusy)

            Button {
              configuringVM = vm
            } label: {
              HStack(spacing: 6) {
                PhosphorIcon(.slidersHorizontal, size: .sm)
                Text(model.L("挂载与配置", "Configure"))
              }
            }
            .buttonStyle(NativeRowActionButtonStyle(subtle: true))
            .disabled(isBusy)

            NativeMenuButton(
              compact: true,
              iconOnly: true,
              borderlessAtRest: true,
              dialogTitle: model.L("虚拟 Mac 操作", "VM Actions"),
              entries: {
                var items: [NativeMenuEntry] = []
                if vm.hasSavedState {
                  items.append(
                    .item(model.L("冷启动（忽略快照）", "Cold Boot (Ignore Snapshot)"), systemImage: "arrow.clockwise") {
                      model.startMacOSVM(profileName: vm.profileName, coldBoot: true)
                    }
                  )
                  items.append(
                    .item(model.L("清除内存快照", "Discard Snapshot"), systemImage: "minus.circle") {
                      model.discardMacOSVMSnapshot(profileName: vm.profileName)
                    }
                  )
                  items.append(.divider)
                }
                items.append(
                  .item(model.L("以此为模板克隆新账号", "Clone New VM from This"), systemImage: "plus.circle") {
                    cloneSourceProfile = vm.profileName
                    showCloneSheet = true
                  }
                )
                items.append(
                  .item(model.L("在访达中显示磁盘", "Reveal Disk in Finder"), systemImage: "folder") {
                    model.revealMacOSVMInFinder(profileName: vm.profileName)
                  }
                )
                items.append(.divider)
                items.append(
                  .item(model.L("删除虚拟 Mac", "Delete macOS VM"), destructive: true, systemImage: "trash") {
                    pendingDeleteProfile = vm.profileName
                  }
                )
                return items
              }
            ) {
              PhosphorIcon(.dotsThree, size: .sm)
                .foregroundStyle(NativePalette.textSecondary)
            }
          }
        }
      }
      .padding(.horizontal, NativeMetrics.rowPadH)
      .padding(.vertical, 12)
    }

    // MARK: - Golden Base Image

    private var goldenImageSection: some View {
      let golden = model.macOSVMGolden

      return NativeSection(model.L("macOS 母盘（基础镜像）", "macOS Golden Image")) {
        VStack(alignment: .leading, spacing: 8) {
          HStack(spacing: 8) {
            PhosphorIcon(.hardDrives, size: .md)
              .foregroundStyle(golden != nil ? NativePalette.success : NativePalette.textSecondary)

            VStack(alignment: .leading, spacing: 2) {
              HStack(spacing: 6) {
                Text(
                  golden?.metadata.map { "macOS \($0.macOSVersion) (\($0.buildVersion))" }
                    ?? model.L("macOS 恢复镜像母盘", "macOS Base Image")
                )
                .font(.ui(.body, .semibold))
                .foregroundStyle(NativePalette.textPrimary)

                NativeBadge(
                  text: golden != nil ? model.L("已就绪", "Ready") : model.L("未安装", "Not Installed"),
                  color: golden != nil ? NativePalette.success : NativePalette.textSecondary
                )
              }

              Text(
                model.macOSVMSetupStatus
                  ?? (golden != nil
                    ? model.L(
                      "所有虚拟 Mac 均基于此母盘通过 APFS clonefile 零拷贝克隆；安装后自动删除临时 IPSW 释放空间。",
                      "All VMs APFS-clone from this base image with ~0 GB overhead; temp IPSW is cleaned up after install."
                    )
                    : model.L(
                      "首次需下载约 15–17 GB 官方 IPSW 恢复镜像并安装一次母盘，也可直接导入本地已下载的 .ipsw 文件。",
                      "Downloads Apple's official IPSW once (~15-17 GB), or import an existing local .ipsw file."
                    ))
              )
              .font(.ui(.callout))
              .foregroundStyle(NativePalette.textSecondary)
              .lineLimit(2)
            }

            Spacer(minLength: 8)

            HStack(spacing: 6) {
              if golden == nil {
                Button {
                  model.pickAndInstallLocalIPSW()
                } label: {
                  HStack(spacing: 6) {
                    PhosphorIcon(.folderSimple, size: .sm)
                    Text(model.L("本地 IPSW", "Local IPSW"))
                  }
                }
                .buttonStyle(NativeRowActionButtonStyle(subtle: true))
                .disabled(model.isSettingUpMacOSVM)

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
                        : model.L("在线安装母盘", "Download & Install")
                    )
                  }
                }
                .buttonStyle(NativePrimaryButtonStyle(compact: true))
                .disabled(model.isSettingUpMacOSVM)
              } else {
                Button {
                  model.revealMacOSVMInFinder(profileName: nil)
                } label: {
                  HStack(spacing: 6) {
                    PhosphorIcon(.folderSimple, size: .sm)
                    Text(model.L("在访达中查看", "Reveal"))
                  }
                }
                .buttonStyle(NativeRowActionButtonStyle(subtle: true))

                Button {
                  model.pickAndInstallLocalIPSW()
                } label: {
                  HStack(spacing: 6) {
                    PhosphorIcon(.arrowsClockwise, size: .sm)
                    Text(model.L("替换 IPSW", "Replace IPSW"))
                  }
                }
                .buttonStyle(NativeRowActionButtonStyle(subtle: true))
                .disabled(model.isSettingUpMacOSVM)
              }
            }
          }

          if model.isSettingUpMacOSVM {
            ProgressView(value: model.macOSVMSetupProgress, total: 1.0)
              .progressViewStyle(.linear)
              .tint(NativePalette.accent)
          }
        }
        .padding(.horizontal, NativeMetrics.rowPadH)
        .padding(.vertical, 12)
      }
    }

    // MARK: - Local Mac Privacy Tools

    private var localPrivacyToolsSection: some View {
      let profileNames = model.profiles?.profiles.map(\.name) ?? ["default"]
      let desktopInstalled = model.isClaudeDesktopInstalled

      return NativeSection(
        model.L("本机轻量隔离与隐私自检", "Local Desktop Fence & Live Privacy Check")
      ) {
        HStack(spacing: 8) {
          PhosphorIcon(.shield, size: .md)
            .foregroundStyle(desktopInstalled ? NativePalette.accent : NativePalette.textSecondary)

          VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
              Text(model.L("围栏版 Claude Desktop（本机直跑）", "Isolated Claude Desktop (Host)"))
                .font(.ui(.body, .semibold))
                .foregroundStyle(NativePalette.textPrimary)

              NativeBadge(
                text: desktopInstalled ? model.L("已检测到", "Installed") : model.L("未安装", "Not Found"),
                color: desktopInstalled ? NativePalette.success : NativePalette.textSecondary
              )
            }
            Text(
              model.L(
                "不开虚拟 Mac 时的轻量方案：在宿主机 Seatbelt 围栏中启动 Claude Desktop，封锁 DeviceCheck / ShipIt / VPN 枚举",
                "Lightweight host alternative: runs Claude Desktop behind Seatbelt blocking DeviceCheck, ShipIt & VPN leaks"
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
        .padding(.vertical, 12)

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
        .padding(.vertical, 12)
      }
    }
  }

  extension MacOSVMProfileConfig: Identifiable {
    var id: String { profileName }
  }

  // MARK: - Configure Mounted Folders & Hardware Sheet

  private struct MacOSVMConfigureSheet: View {
    @Bindable var model: NativeAppModel
    let initialConfig: MacOSVMProfileConfig
    let onDismiss: () -> Void

    @State private var cpus: Int
    @State private var memoryGiB: Int
    @State private var resolutionPreset: String
    @State private var selectedDirs: [String]

    init(model: NativeAppModel, initialConfig: MacOSVMProfileConfig, onDismiss: @escaping () -> Void) {
      self.model = model
      self.initialConfig = initialConfig
      self.onDismiss = onDismiss
      _cpus = State(initialValue: initialConfig.cpus)
      _memoryGiB = State(initialValue: initialConfig.memoryGiB)
      _resolutionPreset = State(initialValue: "\(initialConfig.displayWidth)x\(initialConfig.displayHeight)")
      _selectedDirs = State(initialValue: initialConfig.sharedDirectories)
    }

    private var workspacePaths: [WorkspaceSummary] {
      model.workspaces?.workspaces ?? []
    }

    private var customDirs: [String] {
      let known = Set(workspacePaths.map(\.path))
      return selectedDirs.filter { !known.contains($0) }
    }

    var body: some View {
      VStack(spacing: 0) {
        NativeDialogHeader(
          model.L("配置虚拟 Mac「\(initialConfig.profileName)」", "Configure '\(initialConfig.profileName)'"),
          subtitle: model.L(
            "勾选的目录将自动挂载到虚拟 Mac 访达「我的共享文件」中",
            "Selected folders auto-mount in Finder → My Shared Files"
          ),
          onClose: onDismiss,
          leading: {
            PhosphorIcon(.slidersHorizontal, size: .lg)
              .foregroundStyle(NativePalette.accent)
          }
        )

        ScrollView {
          VStack(alignment: .leading, spacing: 16) {
            NativeSection(
              model.L("访达自动挂载目录（/Volumes/My Shared Files/）", "Finder Auto-Mount Folders (/Volumes/My Shared Files/)"),
              headerTrailing: {
                HStack(spacing: 6) {
                  if !selectedDirs.isEmpty {
                    Button {
                      selectedDirs = []
                    } label: {
                      Text(model.L("清空（纯隔离）", "Clear"))
                        .font(.ui(.subheadline, .medium))
                    }
                    .buttonStyle(NativeRowActionButtonStyle(subtle: true))
                  }

                  Button {
                    if let folder = model.pickHostFolderForMacOSVM(), !selectedDirs.contains(folder) {
                      selectedDirs.append(folder)
                    }
                  } label: {
                    HStack(spacing: 4) {
                      PhosphorIcon(.folderPlus, size: .sm)
                      Text(model.L("添加文件夹…", "Add Folder…"))
                    }
                  }
                  .buttonStyle(NativeRowActionButtonStyle())
                }
              }
            ) {
              if workspacePaths.isEmpty && customDirs.isEmpty {
                NativeEmptyCardRow(
                  text: model.L("未选择任何目录（纯隔离模式，虚拟 Mac 无法访问宿主机文件）", "No folders mounted (pure filesystem isolation)")
                )
              } else {
                ForEach(Array(workspacePaths.enumerated()), id: \.element.path) { idx, ws in
                  if idx > 0 { NativeDivider() }
                  folderToggleRow(title: ws.name, path: ws.path)
                }

                ForEach(customDirs, id: \.self) { path in
                  NativeDivider()
                  folderToggleRow(
                    title: URL(fileURLWithPath: path).lastPathComponent,
                    path: path,
                    removable: true
                  )
                }
              }
            }

            NativeSection(model.L("虚拟硬件资源", "Virtual Hardware")) {
              NativeSettingRow(
                model.L("CPU 核心数", "CPU Cores"),
                subtitle: model.L("建议 4 核即可流畅运行 Claude Desktop 与终端", "4 cores is smooth for Claude Desktop")
              ) {
                NativePillPicker(
                  selection: $cpus,
                  options: [
                    .init(value: 2, title: "2"),
                    .init(value: 4, title: "4"),
                    .init(value: 6, title: "6"),
                    .init(value: 8, title: "8"),
                  ]
                )
              }

              NativeDivider()

              NativeSettingRow(
                model.L("内存容量", "Memory"),
                subtitle: model.L("建议 8 GiB 起步，多开桌面应用可选 12–16 GiB", "8 GiB recommended; 12–16 GiB for heavy apps")
              ) {
                NativePillPicker(
                  selection: $memoryGiB,
                  options: [
                    .init(value: 4, title: "4G"),
                    .init(value: 8, title: "8G"),
                    .init(value: 12, title: "12G"),
                    .init(value: 16, title: "16G"),
                  ]
                )
              }

              NativeDivider()

              NativeSettingRow(
                model.L("显示分辨率", "Display Resolution"),
                subtitle: model.L("Metal 硬件加速虚拟屏幕", "Metal-accelerated virtual display")
              ) {
                NativePillPicker(
                  selection: $resolutionPreset,
                  options: [
                    .init(value: "1440x900", title: "1440×900"),
                    .init(value: "1920x1200", title: "1920×1200"),
                    .init(value: "2560x1600", title: "2560×1600"),
                  ]
                )
              }
            }

            if initialConfig.hasSavedState {
              NativeCalloutBanner(
                icon: "exclamationmark.triangle",
                tone: NativePalette.warning,
                message: model.L(
                  "当前存在内存快照。若修改了硬件资源或挂载目录，保存后会自动清理旧快照，下次启动将进行一次干净的冷启动使配置生效。",
                  "This VM has a saved snapshot. Changing hardware or mounted folders clears the old snapshot so the next boot applies them cleanly."
                )
              )
            }
          }
          .padding(16)
        }

        NativeDialogFooter(
          trailing: {
            Button(model.L("取消", "Cancel")) {
              onDismiss()
            }
            .buttonStyle(NativeSecondaryButtonStyle())

            Button(model.L("保存配置", "Save")) {
              var updated = initialConfig
              updated.cpus = cpus
              updated.memoryGiB = memoryGiB
              let dims = resolutionPreset.split(separator: "x").compactMap { Int($0) }
              if dims.count == 2 {
                updated.displayWidth = dims[0]
                updated.displayHeight = dims[1]
              }
              updated.sharedDirectories = selectedDirs
              model.updateMacOSVMConfig(updated)
              onDismiss()
            }
            .buttonStyle(NativePrimaryButtonStyle())
            .keyboardShortcut(.defaultAction)
          }
        )
      }
      .frame(width: 560, height: 540)
      .background(NativePalette.canvas)
    }

    private func folderToggleRow(title: String, path: String, removable: Bool = false) -> some View {
      let isSelected = selectedDirs.contains(path)
      return HStack(spacing: 8) {
        Toggle(
          isOn: Binding(
            get: { isSelected },
            set: { checked in
              if checked {
                if !selectedDirs.contains(path) {
                  selectedDirs.append(path)
                }
              } else {
                selectedDirs.removeAll { $0 == path }
              }
            }
          )
        ) {
          VStack(alignment: .leading, spacing: 2) {
            Text(title)
              .font(.ui(.body, .medium))
              .foregroundStyle(NativePalette.textPrimary)
            Text(model.shortenPath(path))
              .font(.ui(.subheadline, mono: true))
              .foregroundStyle(NativePalette.textSecondary)
              .lineLimit(1)
              .truncationMode(.middle)
          }
        }
        .toggleStyle(.checkbox)

        Spacer(minLength: 8)

        if removable {
          Button {
            selectedDirs.removeAll { $0 == path }
          } label: {
            PhosphorIcon(.x, size: .sm)
          }
          .buttonStyle(NativeIconButtonStyle(compact: true))
        }
      }
      .padding(.horizontal, NativeMetrics.rowPadH)
      .padding(.vertical, 8)
    }
  }

  // MARK: - Custom Clone / Create VM Sheet

  private struct MacOSVMCloneSheet: View {
    @Bindable var model: NativeAppModel
    var initialSourceProfile: String? = nil
    let onDismiss: () -> Void

    @State private var name: String = ""
    @State private var sourceSelection: String = "__golden__"
    @State private var cpus: Int = 4
    @State private var memoryGiB: Int = 8
    @State private var selectedDirs: [String] = []

    private var availableProfiles: [String] {
      let existing = Set(model.macOSVMProfiles.map(\.profileName))
      return (model.profiles?.profiles.map(\.name) ?? ["default"]).filter { !existing.contains($0) }
    }

    private var templateVMs: [MacOSVMProfileConfig] {
      model.macOSVMProfiles.filter { model.macOSVMActivePIDs[$0.profileName] == nil }
    }

    private var canCreate: Bool {
      let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !trimmed.isEmpty else { return false }
      let existing = Set(model.macOSVMProfiles.map(\.profileName))
      return !existing.contains(trimmed)
    }

    var body: some View {
      VStack(spacing: 0) {
        NativeDialogHeader(
          model.L("新建独立虚拟 Mac", "Create Cloned macOS VM"),
          subtitle: model.L(
            "毫秒级 APFS 写时复制克隆，自动分配全新硬件 ECID 与虚拟网卡",
            "Instant APFS CoW clone with a brand-new synthetic ECID and virtual NIC"
          ),
          onClose: onDismiss,
          leading: {
            PhosphorIcon(.appWindow, size: .lg)
              .foregroundStyle(NativePalette.accent)
          }
        )

        ScrollView {
          VStack(alignment: .leading, spacing: 16) {
            if !templateVMs.isEmpty {
              NativeSection(model.L("克隆来源", "Clone Source")) {
                VStack(alignment: .leading, spacing: 8) {
                  HStack(spacing: 6) {
                    NativeFilterChip(
                      title: model.L("全新 macOS 母盘", "Clean Golden Image"),
                      isSelected: sourceSelection == "__golden__"
                    ) {
                      sourceSelection = "__golden__"
                    }
                    ForEach(templateVMs, id: \.profileName) { vm in
                      NativeFilterChip(
                        title: model.L("模板：\(vm.profileName)", "Template: \(vm.profileName)"),
                        isSelected: sourceSelection == vm.profileName
                      ) {
                        sourceSelection = vm.profileName
                        cpus = vm.cpus
                        memoryGiB = vm.memoryGiB
                      }
                    }
                  }

                  Text(
                    sourceSelection == "__golden__"
                      ? model.L("从纯净母盘克隆，首次开机需走 macOS 初始化向导", "Starts fresh from the golden macOS base image")
                      : model.L(
                        "保留「\(sourceSelection)」已装好的 Claude Desktop 与剪贴板助手，自动生成全新 ECID 硬件标识（仅需停机态克隆）",
                        "Keeps installed apps & clipboard helper from '\(sourceSelection)' with a brand-new ECID"
                      )
                  )
                  .font(.ui(.subheadline))
                  .foregroundStyle(NativePalette.textSecondary)
                }
                .padding(.horizontal, NativeMetrics.rowPadH)
                .padding(.vertical, 12)
              }
            }

            NativeSection(model.L("身份与名称", "Identity")) {
              VStack(alignment: .leading, spacing: 8) {
                NativeTextField(
                  model.L("输入虚拟 Mac 名称（如 work-us）", "VM profile name (e.g. work-us)"),
                  text: $name
                )

                if !availableProfiles.isEmpty {
                  HStack(spacing: 6) {
                    Text(model.L("关联账号：", "Accounts:"))
                      .font(.ui(.subheadline))
                      .foregroundStyle(NativePalette.textSecondary)
                    ForEach(availableProfiles.prefix(5), id: \.self) { profile in
                      NativeFilterChip(
                        title: profile,
                        isSelected: name == profile
                      ) {
                        name = profile
                      }
                    }
                  }
                }
              }
              .padding(.horizontal, NativeMetrics.rowPadH)
              .padding(.vertical, 12)
            }

            NativeSection(model.L("虚拟硬件", "Hardware")) {
              NativeSettingRow(model.L("CPU 核心数", "CPU Cores")) {
                NativePillPicker(
                  selection: $cpus,
                  options: [
                    .init(value: 2, title: "2"),
                    .init(value: 4, title: "4"),
                    .init(value: 6, title: "6"),
                    .init(value: 8, title: "8"),
                  ]
                )
              }

              NativeDivider()

              NativeSettingRow(model.L("内存容量", "Memory")) {
                NativePillPicker(
                  selection: $memoryGiB,
                  options: [
                    .init(value: 4, title: "4G"),
                    .init(value: 8, title: "8G"),
                    .init(value: 12, title: "12G"),
                    .init(value: 16, title: "16G"),
                  ]
                )
              }
            }

            NativeSection(
              model.L("初始自动挂载项目（可选）", "Auto-Mount Projects (Optional)"),
              headerTrailing: {
                Button {
                  if let folder = model.pickHostFolderForMacOSVM(), !selectedDirs.contains(folder) {
                    selectedDirs.append(folder)
                  }
                } label: {
                  HStack(spacing: 4) {
                    PhosphorIcon(.folderPlus, size: .sm)
                    Text(model.L("选择目录…", "Add Folder…"))
                  }
                }
                .buttonStyle(NativeRowActionButtonStyle(subtle: true))
              }
            ) {
              let workspaces = model.workspaces?.workspaces ?? []
              if workspaces.isEmpty && selectedDirs.isEmpty {
                NativeEmptyCardRow(
                  text: model.L("不勾选即以纯隔离模式创建（稍后随时可改）", "Leave empty for pure isolation (configurable anytime)")
                )
              } else {
                ForEach(Array(workspaces.enumerated()), id: \.element.path) { idx, ws in
                  if idx > 0 { NativeDivider() }
                  let isSelected = selectedDirs.contains(ws.path)
                  Toggle(
                    isOn: Binding(
                      get: { isSelected },
                      set: { checked in
                        if checked {
                          if !selectedDirs.contains(ws.path) { selectedDirs.append(ws.path) }
                        } else {
                          selectedDirs.removeAll { $0 == ws.path }
                        }
                      }
                    )
                  ) {
                    Text(ws.name)
                      .font(.ui(.body, .medium))
                      .foregroundStyle(NativePalette.textPrimary)
                  }
                  .toggleStyle(.checkbox)
                  .padding(.horizontal, NativeMetrics.rowPadH)
                  .padding(.vertical, 8)
                }
              }
            }
          }
          .padding(16)
        }

        NativeDialogFooter(
          trailing: {
            Button(model.L("取消", "Cancel")) {
              onDismiss()
            }
            .buttonStyle(NativeSecondaryButtonStyle())

            Button(model.L("立即克隆", "Clone Now")) {
              model.cloneMacOSVM(
                profileName: name,
                sourceProfileName: sourceSelection == "__golden__" ? nil : sourceSelection,
                cpus: cpus,
                memoryGiB: memoryGiB,
                sharedDirectories: selectedDirs
              )
              onDismiss()
            }
            .buttonStyle(NativePrimaryButtonStyle())
            .disabled(!canCreate)
            .keyboardShortcut(.defaultAction)
          }
        )
      }
      .frame(width: 540, height: 560)
      .background(NativePalette.canvas)
      .onAppear {
        if let initialSourceProfile, !initialSourceProfile.isEmpty {
          sourceSelection = initialSourceProfile
          if let src = model.macOSVMProfiles.first(where: { $0.profileName == initialSourceProfile }) {
            cpus = src.cpus
            memoryGiB = src.memoryGiB
          }
        }
        if name.isEmpty, let first = availableProfiles.first {
          name = first
        }
        if selectedDirs.isEmpty, let firstWS = model.workspaces?.workspaces.first?.path {
          selectedDirs = [firstWS]
        }
      }
    }
  }
#endif
