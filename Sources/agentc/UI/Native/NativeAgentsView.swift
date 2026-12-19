#if os(macOS) && canImport(SwiftUI) && canImport(AppKit)
  import SwiftUI

  struct NativeAgentsView: View {
    @Bindable var model: NativeAppModel
    @State private var showCreateProfileSheet = false
    @State private var newProfileName = ""
    @State private var pendingDeleteProfile: ProfileItem?
    @State private var expandedProfileDetailName: String? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var availableProfiles: [ProfileItem] {
      model.profiles?.profiles ?? []
    }

    private var activeProfile: ProfileItem? {
      if let matched = availableProfiles.first(where: { $0.name == model.selectedInspectedProfile }) {
        return matched
      }
      return availableProfiles.first(where: { $0.name == "default" }) ?? availableProfiles.first
    }

    private var effectiveProfileName: String {
      activeProfile?.name ?? "default"
    }

    private var agentDetails: [InstalledAgentInfo] {
      if let existing = activeProfile?.agentDetails, !existing.isEmpty {
        return existing
      }
      return UIService.supportedUpdateAgentOrder.map {
        InstalledAgentInfo(id: $0, installed: false, loggedIn: false, version: nil, updatedAt: nil)
      }
    }

    private var installedCount: Int {
      agentDetails.filter(\.installed).count
    }

    private var updatableCount: Int {
      agentDetails.filter {
        $0.installed && UIService.isAgentUpdateAvailable(current: $0.version, latest: model.latestAgentVersions[$0.id])
      }.count
    }

    private var isProfileUpdating: Bool {
      model.updatingAgentProfiles.contains(effectiveProfileName)
    }

    private var isProbingVersions: Bool {
      model.probingAgentProfiles.contains(effectiveProfileName)
    }

    private var isLoadingQuotas: Bool {
      model.loadingQuotaProfiles.contains(effectiveProfileName)
    }

    var body: some View {
      NativePageScaffold(title: "Agent") {
        HStack(spacing: 8) {
          if model.agentsTab == .agents {
            if availableProfiles.count > 1 {
              NativeDropdown(
                selection: Binding(
                  get: { effectiveProfileName },
                  set: { model.selectedInspectedProfile = $0 }
                ),
                options: availableProfiles.map { .init(value: $0.name, title: $0.name) },
                leadingIcon: "person.crop.circle"
              )
              .frame(width: 140)
            }

            Button {
              refreshSelectedProfileAgents()
            } label: {
              if isProbingVersions || model.isFetchingLatestAgentVersions || isLoadingQuotas {
                HStack(spacing: 5) {
                  ProgressView().controlSize(.mini)
                  Text(model.L("刷新中", "Refreshing"))
                }
              } else {
                Label(model.L("刷新", "Refresh"), systemImage: "arrow.clockwise")
              }
            }
            .buttonStyle(NativeSecondaryButtonStyle())
            .disabled(
              isProbingVersions || isProfileUpdating || model.isFetchingLatestAgentVersions || isLoadingQuotas
            )

            if installedCount > 0 {
              Button {
                Task {
                  await model.updateProfileAgents(
                    profileName: effectiveProfileName,
                    agentId: nil
                  )
                }
              } label: {
                if model.updatingAgentKeys.contains("\(effectiveProfileName):*") {
                  HStack(spacing: 5) {
                    ProgressView().controlSize(.mini)
                    Text(model.L("更新中", "Updating"))
                  }
                } else {
                  Text(model.L("全部更新", "Update All"))
                }
              }
              .buttonStyle(
                updatableCount > 0
                  ? AnyButtonStyle(NativePrimaryButtonStyle())
                  : AnyButtonStyle(NativeSecondaryButtonStyle())
              )
              .disabled(isProfileUpdating || isProbingVersions)
            }
          } else {
            Button {
              newProfileName = ""
              showCreateProfileSheet = true
            } label: {
              Label(model.L("新建账号方案", "New Profile"), systemImage: "plus")
            }
            .buttonStyle(NativePrimaryButtonStyle())
          }
        }
      } content: {
        HStack {
          NativeSegmentedControl(
            selection: $model.agentsTab,
            options: [
              .init(value: .agents, title: model.L("编程助手", "Coding Agents")),
              .init(
                value: .profiles,
                title: model.L("账号方案", "Profiles"),
                badgeCount: availableProfiles.count > 1 ? availableProfiles.count : 0,
                badgeColor: NativePalette.textSecondary
              ),
            ]
          )
          Spacer()
        }

        Group {
          switch model.agentsTab {
          case .agents:
            VStack(alignment: .leading, spacing: NativeMetrics.sectionSpacing) {
              NativeSection {
                ForEach(Array(agentDetails.enumerated()), id: \.element.id) { idx, info in
                  if idx > 0 { Divider() }
                  AgentManagementRow(
                    model: model,
                    profileName: effectiveProfileName,
                    info: info,
                    isProfileBusy: isProfileUpdating || isProbingVersions
                  )
                }
              }

              NativeSection {
                HStack(spacing: 10) {
                  NativeStatusDot(
                    color: model.configs?.isCloned == true ? NativePalette.success : NativePalette.warning,
                    size: 6
                  )
                  Text(model.L("安装脚本", "Install Presets"))
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(NativePalette.textPrimary)

                  if let sha = model.configs?.commitShortHash, !sha.isEmpty {
                    NativeBadge(text: sha, color: NativePalette.textSecondary)
                  }

                  Spacer()

                  Button(model.isUpdatingConfigs ? model.L("同步中…", "Syncing…") : model.L("同步", "Sync")) {
                    Task { await model.updateConfigsRepo() }
                  }
                  .buttonStyle(NativeSecondaryButtonStyle(compact: true))
                  .disabled(model.isUpdatingConfigs)
                }
                .padding(.horizontal, NativeMetrics.rowPadH)
                .padding(.vertical, 9)
              }
            }

          case .profiles:
            NativeSection {
              if availableProfiles.isEmpty {
                NativeEmptyCardRow(text: model.L("加载中…", "Loading…"))
              } else {
                ForEach(Array(availableProfiles.enumerated()), id: \.element.name) { idx, item in
                  if idx > 0 { Divider() }
                  ProfileRow(
                    model: model,
                    item: item,
                    isDetailExpanded: expandedProfileDetailName == item.name,
                    onToggleDetail: {
                      expandedProfileDetailName = (expandedProfileDetailName == item.name) ? nil : item.name
                    },
                    onInspectAgents: {
                      NativeMotion.run(NativeMotion.tabIndicator, reduceMotion: reduceMotion) {
                        model.selectedInspectedProfile = item.name
                        model.agentsTab = .agents
                      }
                    },
                    onRequestDelete: {
                      pendingDeleteProfile = item
                    }
                  )
                }
              }
            }
          }
        }
        .id(model.agentsTab)
        .transition(.opacity)
        .animation(reduceMotion ? NativeMotion.reducedFade : NativeMotion.contentSwap, value: model.agentsTab)
      }
      .onAppear {
        if availableProfiles.contains(where: { $0.name == model.selectedInspectedProfile }) == false {
          model.selectedInspectedProfile = availableProfiles.first(where: { $0.name == "default" })?.name
            ?? availableProfiles.first?.name
            ?? "default"
        }
        Task {
          async let versionsTask: Void = model.fetchLatestAgentVersions()
          async let quotasTask: Void = model.refreshAgentQuotas(profileName: effectiveProfileName)
          _ = await (versionsTask, quotasTask)
        }
      }
      .onChange(of: effectiveProfileName) { _, newProfile in
        Task { await model.refreshAgentQuotas(profileName: newProfile) }
      }
      .sheet(isPresented: $showCreateProfileSheet) {
        createProfileSheet
      }
      .alert(
        model.L("删除方案「\(pendingDeleteProfile?.name ?? "")」？", "Delete Profile?"),
        isPresented: Binding(
          get: { pendingDeleteProfile != nil },
          set: { if !$0 { pendingDeleteProfile = nil } }
        ),
        presenting: pendingDeleteProfile
      ) { target in
        Button(model.L("删除", "Delete"), role: .destructive) {
          model.deleteProfile(name: target.name)
          pendingDeleteProfile = nil
        }
        Button(model.L("取消", "Cancel"), role: .cancel) {
          pendingDeleteProfile = nil
        }
      } message: { target in
        Text("\(target.name) · \(target.sizeFormatted)")
      }
    }

    private func refreshSelectedProfileAgents() {
      Task {
        async let quotasTask: Void = model.refreshAgentQuotas(
          profileName: effectiveProfileName,
          force: true
        )
        if installedCount > 0 {
          async let versionsTask: Void = model.probeProfileAgentVersions(
            profileName: effectiveProfileName
          )
          _ = await (quotasTask, versionsTask)
        } else {
          async let latestTask: Void = model.fetchLatestAgentVersions(force: true)
          _ = await (quotasTask, latestTask)
        }
      }
    }

    private var createProfileSheet: some View {
      VStack(alignment: .leading, spacing: 14) {
        Text(model.L("新建账号方案", "New Profile"))
          .font(.headline)
          .foregroundStyle(NativePalette.textPrimary)

        NativeTextField(
          model.L("方案名称（如 work-us）", "Profile name (e.g. work-us)"),
          text: $newProfileName,
          monospaced: true
        ) {
          commitNewProfile()
        }

        HStack {
          Spacer()
          Button(model.L("取消", "Cancel")) {
            showCreateProfileSheet = false
          }
          .buttonStyle(NativeSecondaryButtonStyle())
          .keyboardShortcut(.cancelAction)

          Button(model.L("创建", "Create")) {
            commitNewProfile()
          }
          .buttonStyle(NativePrimaryButtonStyle())
          .disabled(newProfileName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
          .keyboardShortcut(.defaultAction)
        }
      }
      .padding(20)
      .frame(width: 360)
      .background(NativePalette.canvas)
    }

    private func commitNewProfile() {
      let name = newProfileName.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !name.isEmpty else { return }
      model.createProfile(name: name)
      newProfileName = ""
      showCreateProfileSheet = false
    }
  }

  private struct ProfileRow: View {
    @Bindable var model: NativeAppModel
    let item: ProfileItem
    let isDetailExpanded: Bool
    let onToggleDetail: () -> Void
    let onInspectAgents: () -> Void
    let onRequestDelete: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var signedInAgentIDs: [String] {
      if !item.agentDetails.isEmpty {
        return item.agentDetails.filter(\.loggedIn).map(\.id)
      }
      return item.installedAgents
    }

    var body: some View {
      VStack(spacing: 0) {
        HStack(spacing: 12) {
          VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
              Text(item.name)
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(NativePalette.textPrimary)

              if let cc = item.boundCountryCode, !cc.isEmpty {
                let isRisky = ProxySidecar.unsupportedRegionCodes.contains(cc.uppercased())
                NativeBadge(
                  text: cc.uppercased(),
                  color: isRisky ? NativePalette.danger : NativePalette.success
                )
              } else {
                NativeBadge(text: model.L("未绑定", "Unbound"), color: NativePalette.textSecondary)
              }

              if let pinned = item.preferredProxyNode, !pinned.isEmpty {
                NativeBadge(text: pinned, color: NativePalette.accent)
              }
            }

            HStack(spacing: 6) {
              Text(
                item.loggedInAgents.isEmpty
                  ? model.L("未登录", "Not signed in")
                  : item.loggedInAgents.joined(separator: ", ")
              )
              Text("·")
              Text(item.sizeFormatted)
              if !item.usedByWorkspaces.isEmpty {
                Text("·")
                Text(model.L("\(item.usedByWorkspaces.count) 个项目", "\(item.usedByWorkspaces.count) ws"))
              }
            }
            .font(.caption)
            .foregroundStyle(NativePalette.textSecondary)
            .lineLimit(1)
          }

          Spacer(minLength: 8)

          if !signedInAgentIDs.isEmpty {
            HStack(spacing: 4) {
              ForEach(signedInAgentIDs.prefix(4), id: \.self) { agentId in
                AgentBrandBadge(agentId: agentId, size: 18)
              }
            }
          }

          HStack(spacing: 6) {
            Button(model.L("查看 Agent", "Agents"), action: onInspectAgents)
              .buttonStyle(NativeSecondaryButtonStyle(compact: true))

            Button {
              Task { await model.launchOAuthBrowser(profileName: item.name) }
            } label: {
              Text(model.L("浏览器登录", "OAuth"))
            }
            .buttonStyle(NativeSecondaryButtonStyle(compact: true))
            .disabled((model.proxyStatus?.nodes ?? []).isEmpty)

            Button {
              NativeMotion.run(NativeMotion.disclosure, reduceMotion: reduceMotion, onToggleDetail)
            } label: {
              NativeDisclosureChevron(
                isExpanded: isDetailExpanded,
                style: .vertical,
                size: 10,
                color: isDetailExpanded ? NativePalette.accent : NativePalette.textSecondary
              )
            }
            .buttonStyle(NativeIconButtonStyle(isActive: isDetailExpanded, bordered: true, compact: true))
          }
        }
        .padding(.horizontal, NativeMetrics.rowPadH)
        .padding(.vertical, 10)

        if isDetailExpanded {
          Divider()
          VStack(alignment: .leading, spacing: 10) {
            Grid(alignment: .topLeading, horizontalSpacing: 14, verticalSpacing: 6) {
              detailRow(
                label: model.L("绑定地区", "Region"),
                value: {
                  if let cc = item.boundCountryCode, !cc.isEmpty {
                    let tz = item.boundTimezone.map { " (\($0))" } ?? ""
                    return "\(cc.uppercased())\(tz)"
                  }
                  return "-"
                }()
              )
              detailRow(label: model.L("上次出口", "Exit IP"), value: item.lastExitIP ?? "-")
              detailRow(
                label: model.L("关联项目", "Projects"),
                value: item.usedByWorkspaces.isEmpty ? "-" : item.usedByWorkspaces.joined(separator: ", ")
              )
              detailRow(
                label: model.L("设备指纹", "Device ID"),
                value: [
                  item.machineIdPrefix.map { "ID \($0)…" },
                  item.guestMAC.map { "MAC \($0)" },
                ].compactMap { $0 }.joined(separator: " · ")
              )
              detailRow(label: model.L("目录", "Path"), value: model.shortenPath(item.path))

              if let nodes = model.proxyStatus?.nodes, !nodes.isEmpty {
                GridRow {
                  Text(model.L("专属节点", "Node"))
                    .font(.caption)
                    .foregroundStyle(NativePalette.textSecondary)
                    .frame(width: 72, alignment: .leading)
                  NativeDropdown(
                    selection: Binding(
                      get: { item.preferredProxyNode ?? "" },
                      set: { newNode in
                        model.updateProfileRoute(
                          name: item.name,
                          proxyNode: newNode.isEmpty ? nil : newNode,
                          landingProxy: item.preferredLandingProxy
                        )
                      }
                    ),
                    options: [
                      .init(value: "", title: model.L("跟随全局代理", "Follow Global"))
                    ] + nodes.map { .init(value: $0.name, title: "\($0.name) (\($0.type))") }
                  )
                  .frame(maxWidth: 240, alignment: .leading)
                }
              }
            }

            Divider()

            HStack(spacing: 8) {
              Button {
                model.revealPath(item.path)
              } label: {
                Label(model.L("访达", "Finder"), systemImage: "folder")
              }
              .buttonStyle(NativeSecondaryButtonStyle(compact: true))

              Button {
                model.resetProfileIdentity(name: item.name)
              } label: {
                Label(model.L("重置指纹", "Reset ID"), systemImage: "arrow.triangle.2.circlepath")
              }
              .buttonStyle(NativeSecondaryButtonStyle(compact: true))

              Spacer()

              if item.name != "default" {
                Button(role: .destructive) {
                  onRequestDelete()
                } label: {
                  Text(model.L("删除", "Delete"))
                }
                .buttonStyle(NativeDestructiveButtonStyle(compact: true))
              }
            }
          }
          .padding(.horizontal, NativeMetrics.rowPadH)
          .padding(.vertical, 11)
          .background(NativePalette.surfaceSubtle.opacity(0.45))
          .transition(NativeMotion.disclosureTransition(reduceMotion: reduceMotion))
        }
      }
      .clipped()
    }

    private func detailRow(label: String, value: String) -> some View {
      GridRow {
        Text(label)
          .font(.caption)
          .foregroundStyle(NativePalette.textSecondary)
          .frame(width: 72, alignment: .leading)
        Text(value.isEmpty ? "-" : value)
          .font(.caption.monospaced())
          .foregroundStyle(NativePalette.textPrimary)
          .textSelection(.enabled)
          .frame(maxWidth: .infinity, alignment: .leading)
      }
    }
  }

  private struct AgentManagementRow: View {
    @Bindable var model: NativeAppModel
    let profileName: String
    let info: InstalledAgentInfo
    let isProfileBusy: Bool

    private var descriptor: KnownAgentDescriptor {
      KnownAgentDescriptor.descriptor(for: info.id)
    }

    private var isThisUpdating: Bool {
      model.updatingAgentKeys.contains("\(profileName):\(info.id)")
        || model.updatingAgentKeys.contains("\(profileName):*")
    }

    private var latestVersion: String? {
      model.latestAgentVersions[info.id]
    }

    private var hasUpdate: Bool {
      info.installed
        && UIService.isAgentUpdateAvailable(current: info.version, latest: latestVersion)
    }

    private var isUpToDate: Bool {
      guard info.installed,
        let cur = info.version.flatMap(UIService.normalizeVersionString),
        let lat = latestVersion.flatMap(UIService.normalizeVersionString)
      else {
        return false
      }
      return !UIService.isAgentUpdateAvailable(current: cur, latest: lat)
    }

    private var lastError: String? {
      model.agentUpdateErrors["\(profileName):\(info.id)"]
    }

    private var supportsQuota: Bool {
      AgentQuotaService.supportedQuotaAgentIds.contains(info.id)
    }

    private var quotaSnapshot: AgentQuotaSnapshot? {
      model.agentQuotasByProfile[profileName]?[info.id]
    }

    private var isLoadingQuota: Bool {
      model.loadingQuotaProfiles.contains(profileName)
    }

    private func quotaTint(for remainingPercent: Double) -> Color {
      if remainingPercent >= 50 { return NativePalette.success }
      if remainingPercent >= 20 { return NativePalette.warning }
      return NativePalette.danger
    }

    var body: some View {
      VStack(alignment: .leading, spacing: 8) {
        HStack(spacing: 12) {
          AgentBrandBadge(agentId: info.id, size: 32, dimmed: !info.installed)

          VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
              Text(descriptor.name)
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(NativePalette.textPrimary)

              if info.installed {
                if hasUpdate, let lat = latestVersion {
                  NativeBadge(
                    text: model.L("可更新 \(lat)", "Update \(lat)"),
                    color: NativePalette.warning
                  )
                } else if isUpToDate {
                  NativeBadge(
                    text: model.L("最新", "Latest"),
                    color: NativePalette.success
                  )
                } else {
                  NativeBadge(
                    text: model.L("已安装", "Installed"),
                    color: NativePalette.success
                  )
                }
              } else {
                NativeBadge(
                  text: model.L("未安装", "Not Installed"),
                  color: NativePalette.textSecondary
                )
              }

              if let plan = quotaSnapshot?.planLabel, !plan.isEmpty {
                NativeBadge(text: plan, color: descriptor.tint)
              } else if info.loggedIn {
                NativeBadge(text: model.L("已登录", "Signed In"), color: NativePalette.accent)
              }
            }

            HStack(spacing: 6) {
              if info.installed {
                if let ver = info.version, !ver.isEmpty {
                  let displayCur = UIService.normalizeVersionString(ver) ?? ver
                  Text("v\(displayCur)")
                    .font(.caption.monospaced())
                    .foregroundStyle(NativePalette.textSecondary)
                  if hasUpdate, let lat = latestVersion, !lat.isEmpty {
                    Text("→ v\(lat)")
                      .font(.caption.monospaced())
                      .foregroundStyle(NativePalette.warning)
                  }
                } else {
                  Text(model.L("未读取版本", "Version unknown"))
                    .font(.caption)
                    .foregroundStyle(NativePalette.textTertiary)
                }
              } else if let lat = latestVersion, !lat.isEmpty {
                Text(model.L("最新 v\(lat)", "Latest v\(lat)"))
                  .font(.caption.monospaced())
                  .foregroundStyle(NativePalette.textSecondary)
              }
            }
            .lineLimit(1)
          }

          Spacer(minLength: 8)

          Button {
            Task {
              await model.updateProfileAgents(
                profileName: profileName,
                agentId: info.id
              )
            }
          } label: {
            if isThisUpdating {
              HStack(spacing: 5) {
                ProgressView().controlSize(.mini)
                Text(model.L("执行中", "Running"))
              }
            } else if hasUpdate {
              Text(model.L("更新", "Update"))
            } else if info.installed {
              Text(model.L("重装", "Reinstall"))
            } else {
              Text(model.L("安装", "Install"))
            }
          }
          .buttonStyle(
            hasUpdate
              ? AnyButtonStyle(NativePrimaryButtonStyle(compact: true))
              : AnyButtonStyle(NativeSecondaryButtonStyle(compact: true))
          )
          .disabled(isProfileBusy)
        }

        if supportsQuota {
          agentQuotaStrip
        }

        if let err = lastError, !err.isEmpty {
          HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
              .font(.caption)
              .foregroundStyle(NativePalette.danger)
              .padding(.top, 1)
            Text(err)
              .font(.caption.monospaced())
              .foregroundStyle(NativePalette.danger)
              .textSelection(.enabled)
              .frame(maxWidth: .infinity, alignment: .leading)
            Button {
              model.agentUpdateErrors.removeValue(forKey: "\(profileName):\(info.id)")
            } label: {
              Image(systemName: "xmark")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(NativePalette.textSecondary)
            }
            .buttonStyle(.plain)
          }
          .padding(.horizontal, 10)
          .padding(.vertical, 7)
          .background(
            NativePalette.danger.opacity(0.08),
            in: RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
          )
          .overlay(
            RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
              .strokeBorder(NativePalette.danger.opacity(0.25), lineWidth: 1)
          )
        }
      }
      .padding(.horizontal, NativeMetrics.rowPadH)
      .padding(.vertical, 10)
    }

    @ViewBuilder
    private var agentQuotaStrip: some View {
      if let snap = quotaSnapshot {
        switch snap.status {
        case .ok where !snap.windows.isEmpty:
          HStack(spacing: 14) {
            ForEach(Array(snap.windows.enumerated()), id: \.element.id) { idx, win in
              if idx > 0 {
                Divider().frame(height: 11)
              }
              let tint = quotaTint(for: win.remainingPercent)
              let pctInt = Int(win.remainingPercent.rounded())
              HStack(spacing: 6) {
                Text(win.label)
                  .font(.system(size: 11, weight: .medium))
                  .foregroundStyle(NativePalette.textSecondary)

                ZStack(alignment: .leading) {
                  RoundedRectangle(cornerRadius: 2)
                    .fill(NativePalette.track)
                  RoundedRectangle(cornerRadius: 2)
                    .fill(tint)
                    .frame(width: max(3, 56 * CGFloat(win.remainingPercent / 100.0)))
                }
                .frame(width: 56, height: 3.5)

                Text("\(pctInt)%")
                  .font(.system(size: 11, weight: .semibold).monospacedDigit())
                  .foregroundStyle(tint)

                if let resetsAt = win.resetsAt {
                  let countdown = AgentQuotaFormatter.formatResetCountdown(
                    until: resetsAt,
                    isChinese: model.isChinese,
                    compact: true
                  )
                  Text(model.L("\(countdown)后重置", "in \(countdown)"))
                    .font(.system(size: 10.5).monospacedDigit())
                    .foregroundStyle(NativePalette.textTertiary)
                }
              }
            }
            Spacer(minLength: 0)
          }
          .padding(.leading, 44)

        case .tokenExpired:
          Text(model.L("凭证已过期，运行一次 \(info.id) 后刷新", "Token expired. Run \(info.id) once then refresh."))
            .font(.system(size: 11))
            .foregroundStyle(NativePalette.textTertiary)
            .padding(.leading, 44)

        case .proxyRequired:
          Text(model.L("需开启代理后查询额度", "Enable Proxy to check quota"))
            .font(.system(size: 11))
            .foregroundStyle(NativePalette.textTertiary)
            .padding(.leading, 44)

        case .rateLimited:
          Text(model.L("额度查询受限，稍后重试", "Quota check rate-limited"))
            .font(.system(size: 11))
            .foregroundStyle(NativePalette.textTertiary)
            .padding(.leading, 44)

        case .error:
          if info.loggedIn {
            Text(model.L("暂时无法获取额度", "Quota unavailable"))
              .font(.system(size: 11))
              .foregroundStyle(NativePalette.textTertiary)
              .padding(.leading, 44)
          }

        case .notSignedIn, .ok:
          EmptyView()
        }
      } else if isLoadingQuota && info.loggedIn {
        HStack(spacing: 5) {
          ProgressView().controlSize(.mini)
          Text(model.L("查询额度…", "Checking quota…"))
            .font(.system(size: 11))
            .foregroundStyle(NativePalette.textTertiary)
        }
        .padding(.leading, 44)
      }
    }
  }
#endif
