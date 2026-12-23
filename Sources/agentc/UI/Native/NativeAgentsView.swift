#if os(macOS) && canImport(SwiftUI) && canImport(AppKit)
  import SwiftUI

  struct NativeAgentsView: View {
    @Bindable var model: NativeAppModel
    @State private var activePanels: [String: AccountInlinePanel] = [:]
    @State private var pendingDeleteProfile: ProfileItem?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    fileprivate enum AccountInlinePanel: Equatable {
      case route
      case cli
    }

    private var availableProfiles: [ProfileItem] {
      model.profiles?.profiles ?? []
    }

    private var isRefreshingAny: Bool {
      model.isFetchingLatestAgentVersions
        || !model.loadingQuotaProfiles.isEmpty
        || !model.probingAgentProfiles.isEmpty
    }

    private let gridColumns: [GridItem] = [
      GridItem(.adaptive(minimum: 360, maximum: 520), spacing: 14, alignment: .top)
    ]

    var body: some View {
      ZStack(alignment: .top) {
        NativePalette.canvas
          .ignoresSafeArea()

        ScrollView(.vertical) {
          VStack(alignment: .leading, spacing: 0) {
            pageHeader
              .padding(.top, 12)
              .padding(.bottom, 12)

            VStack(alignment: .leading, spacing: NativeMetrics.sectionSpacing) {
              if model.profiles == nil {
                NativeSection {
                  NativeEmptyCardRow(text: model.L("正在加载账号列表…", "Loading accounts…"))
                }
              } else if availableProfiles.isEmpty {
                NativeSection {
                  NativeEmptyState(
                    icon: "person.crop.circle.badge.plus",
                    title: model.L("暂无 AI 账号", "No AI Accounts Yet"),
                    subtitle: model.L(
                      "新建一个独立防封账号，自带专属浏览器与固定海外地区线路。",
                      "Create an isolated anti-ban account with its own browser and region route."
                    ),
                    primaryTitle: model.L("+ 新建账号", "+ New Account"),
                    primaryAction: { model.openAccountWizard() }
                  )
                }
              } else {
                VStack(alignment: .leading, spacing: 12) {
                  ForEach(availableProfiles, id: \.name) { item in
                    AccountBankCard(
                      model: model,
                      item: item,
                      activePanel: activePanels[item.name],
                      onTogglePanel: { panel in
                        NativeMotion.run(NativeMotion.disclosure, reduceMotion: reduceMotion) {
                          if activePanels[item.name] == panel {
                            activePanels.removeValue(forKey: item.name)
                          } else {
                            activePanels[item.name] = panel
                          }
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
          .padding(.horizontal, NativeMetrics.pagePadding)
          .padding(.bottom, NativeMetrics.pagePadding)
          .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        }
        .scrollContentBackground(.hidden)
        .clipped()
      }
      .onAppear {
        Task {
          async let v: Void = model.fetchLatestAgentVersions()
          async let q: Void = model.refreshBoundProfileQuotas()
          _ = await (v, q)
        }
      }
      .alert(
        model.L("删除账号「\(pendingDeleteProfile?.name ?? "")」？", "Delete Account?"),
        isPresented: Binding(
          get: { pendingDeleteProfile != nil },
          set: { if !$0 { pendingDeleteProfile = nil } }
        ),
        presenting: pendingDeleteProfile
      ) { target in
        Button(model.L("删除账号", "Delete"), role: .destructive) {
          activePanels.removeValue(forKey: target.name)
          model.deleteProfile(name: target.name)
          pendingDeleteProfile = nil
        }
        Button(model.L("取消", "Cancel"), role: .cancel) {
          pendingDeleteProfile = nil
        }
      } message: { target in
        Text(
          model.L(
            "将永久移除「\(target.name)」独立目录与登录态（占用 \(target.sizeFormatted)）。",
            "Permanently removes isolated storage and sign-in state for '\(target.name)' (\(target.sizeFormatted))."
          )
        )
      }
    }

    private var pageHeader: some View {
      HStack(alignment: .center, spacing: 10) {
        Text(
          availableProfiles.isEmpty
            ? model.L("创建独立防封账号与浏览器登录态", "Isolated anti-ban accounts and sessions")
            : model.L("\(availableProfiles.count) 个独立防封账号", "\(availableProfiles.count) isolated accounts")
        )
        .font(.system(size: 12))
        .foregroundStyle(NativePalette.textSecondary)
        .lineLimit(1)

        Spacer(minLength: 8)

        HStack(spacing: 8) {
          Button {
            refreshAllAccountStatuses()
          } label: {
            if isRefreshingAny {
              ProgressView().controlSize(.mini)
            } else {
              PhosphorIcon(.arrowsClockwise, size: 14)
            }
          }
          .buttonStyle(NativeIconButtonStyle(bordered: true))
          .disabled(isRefreshingAny)
          .help(model.L("刷新账号余量与版本", "Refresh quotas and CLI versions"))

          Button {
            model.openAccountWizard()
          } label: {
            HStack(spacing: 4) {
              PhosphorIcon(.plus, size: 12)
              Text(model.L("新建账号", "New Account"))
            }
          }
          .buttonStyle(NativePrimaryButtonStyle())
        }
      }
      .frame(minHeight: NativeMetrics.controlHeight)
    }

    private func refreshAllAccountStatuses() {
      Task {
        async let v: Void = model.fetchLatestAgentVersions(force: true)
        async let q: Void = model.refreshBoundProfileQuotas(force: true)
        async let p: Void = model.refreshProfilesSnapshotSilently()
        _ = await (v, q, p)
      }
    }
  }

  private struct AccountBankCard: View {
    @Bindable var model: NativeAppModel
    let item: ProfileItem
    let activePanel: NativeAgentsView.AccountInlinePanel?
    let onTogglePanel: (NativeAgentsView.AccountInlinePanel) -> Void
    let onRequestDelete: () -> Void

    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var displayAccountName: String {
      item.name == "default"
        ? model.L("默认账号 (default)", "Default (default)")
        : item.name
    }

    private var resolvedAgentDetails: [InstalledAgentInfo] {
      let byId = Dictionary(uniqueKeysWithValues: item.agentDetails.map { ($0.id, $0) })
      return UIService.supportedUpdateAgentOrder.map { agentId in
        if let existing = byId[agentId] {
          return existing
        }
        return InstalledAgentInfo(
          id: agentId,
          installed: item.installedAgents.contains(agentId),
          loggedIn: item.loggedInAgents.contains(agentId),
          version: nil,
          updatedAt: nil
        )
      }
    }

    private var installedDetails: [InstalledAgentInfo] {
      resolvedAgentDetails.filter(\.installed)
    }

    private var signedInAgentIDs: [String] {
      let fromDetails = resolvedAgentDetails.filter(\.loggedIn).map(\.id)
      if !fromDetails.isEmpty {
        return fromDetails
      }
      return item.loggedInAgents
    }

    private var primaryAgentForWeb: String {
      signedInAgentIDs.first ?? installedDetails.first?.id ?? "claude"
    }

    private var updatableAgentCount: Int {
      installedDetails.filter { hasUpdate(for: $0) }.count
    }

    private var isProfileBusy: Bool {
      model.updatingAgentProfiles.contains(item.name)
        || model.probingAgentProfiles.contains(item.name)
    }

    private var isLoadingQuota: Bool {
      model.loadingQuotaProfiles.contains(item.name)
    }

    private var profileQuotas: [String: AgentQuotaSnapshot] {
      model.agentQuotasByProfile[item.name] ?? [:]
    }

    private var primaryQuotaSnapshot: AgentQuotaSnapshot? {
      for id in UIService.supportedUpdateAgentOrder {
        if let snap = profileQuotas[id], snap.status == .ok, !snap.windows.isEmpty {
          return snap
        }
      }
      return nil
    }

    private var primaryQuotaWindow: (snap: AgentQuotaSnapshot, remaining: Double)? {
      guard let snap = primaryQuotaSnapshot,
        let win = snap.windows.min(by: { $0.remainingPercent < $1.remainingPercent })
      else {
        return nil
      }
      return (snap, max(0, min(100, win.remainingPercent)))
    }

    private var accountPlanLabel: String? {
      primaryQuotaSnapshot?.planLabel?.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var regionCode: String? {
      guard let cc = item.boundCountryCode?.trimmingCharacters(in: .whitespacesAndNewlines), !cc.isEmpty else {
        return nil
      }
      return cc.uppercased()
    }

    private var isRegionRestricted: Bool {
      guard let code = regionCode else { return false }
      return ProxySidecar.unsupportedRegionCodes.contains(code)
    }

    private var routeSummaryText: String {
      let pinnedNode = item.preferredProxyNode?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
      let pinnedLanding = item.preferredLandingProxy?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
      if !pinnedNode.isEmpty && !pinnedLanding.isEmpty {
        return "\(pinnedNode) · \(pinnedLanding)"
      }
      if !pinnedNode.isEmpty {
        return pinnedNode
      }
      if !pinnedLanding.isEmpty {
        return model.L("落地 \(pinnedLanding)", "Landing \(pinnedLanding)")
      }
      return model.L("跟随默认线路", "Default Shield")
    }

    private var installedCLISummary: String {
      if installedDetails.isEmpty {
        return model.L("未安装", "Not installed")
      }
      return installedDetails.map { info in
        let name = shortAgentName(for: info.id)
        if let rawVer = info.version, !rawVer.isEmpty {
          let norm = UIService.normalizeVersionString(rawVer) ?? rawVer
          return "\(name) \(norm)"
        }
        return name
      }.joined(separator: ", ")
    }

    private var boundProjectsSummary: String {
      if item.usedByWorkspaces.isEmpty {
        return model.L("未绑定", "Unbound")
      }
      if item.usedByWorkspaces.count <= 2 {
        return item.usedByWorkspaces.joined(separator: ", ")
      }
      return model.L(
        "\(item.usedByWorkspaces[0]) 等 \(item.usedByWorkspaces.count) 个",
        "\(item.usedByWorkspaces[0]) +\(item.usedByWorkspaces.count - 1)"
      )
    }

    private var cardBorderColor: Color {
      if activePanel != nil {
        return NativePalette.borderStrong
      }
      return hovered ? NativePalette.borderStrong : NativePalette.border
    }

    var body: some View {
      VStack(alignment: .leading, spacing: 12) {
        twoZoneHeader
        Divider()
        footerActionsRow
      }
      .padding(.horizontal, 16)
      .padding(.vertical, 14)
      .frame(maxWidth: .infinity, alignment: .topLeading)
      .background(NativePalette.surface)
      .clipShape(RoundedRectangle(cornerRadius: NativeMetrics.cardRadius))
      .overlay(
        RoundedRectangle(cornerRadius: NativeMetrics.cardRadius)
          .strokeBorder(cardBorderColor, lineWidth: 1)
      )
      .animation(NativeMotion.hover, value: hovered)
      .onHover { hovered = $0 }
      .sheet(
        isPresented: Binding(
          get: { activePanel != nil },
          set: { if !$0, let current = activePanel { onTogglePanel(current) } }
        )
      ) {
        if let panel = activePanel {
          accountDialog(panel)
        }
      }
      .contextMenu {
        Button {
          Task {
            await model.launchOAuthBrowser(
              profileName: item.name,
              agentId: primaryAgentForWeb
            )
          }
        } label: {
          Label(model.L("打开专属网页", "Open Dedicated Web"), systemImage: "globe")
        }

        Button {
          onTogglePanel(.cli)
        } label: {
          Label(model.L("管理 CLI 与版本", "Manage CLI & Versions"), systemImage: "terminal")
        }

        Button {
          model.revealPath(item.path)
        } label: {
          Label(model.L("在访达查看", "Reveal in Finder"), systemImage: "folder")
        }

        Button {
          model.resetProfileIdentity(name: item.name)
        } label: {
          Label(model.L("重置设备指纹", "Reset Device ID"), systemImage: "arrow.triangle.2.circlepath")
        }

        Divider()

        Button(role: .destructive) {
          onRequestDelete()
        } label: {
          Label(model.L("删除账号…", "Delete Account…"), systemImage: "trash")
        }
      }
    }

    // MARK: - Two-Zone Card Header (Cursor + Base44 inspired)

    private var twoZoneHeader: some View {
      HStack(alignment: .center, spacing: 20) {
        // Left zone: Identity, region, route & bound projects
        VStack(alignment: .leading, spacing: 6) {
          HStack(alignment: .center, spacing: 7) {
            if let code = regionCode {
              Text(code)
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundStyle(isRegionRestricted ? NativePalette.danger : NativePalette.textSecondary)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(
                  isRegionRestricted ? NativePalette.dangerSubtle : NativePalette.surfaceSubtle,
                  in: RoundedRectangle(cornerRadius: NativeMetrics.badgeRadius)
                )
            }

            Text(displayAccountName)
              .font(.system(size: 14, weight: .semibold))
              .foregroundStyle(NativePalette.textPrimary)
              .lineLimit(1)

            if let plan = accountPlanLabel, !plan.isEmpty {
              NativeBadge(text: plan, color: NativePalette.accent)
            }

            if isRegionRestricted {
              NativeBadge(text: model.L("受限区", "Restricted"), color: NativePalette.danger)
            }
          }

          HStack(alignment: .center, spacing: 6) {
            Text(model.L("线路", "Route"))
              .font(.system(size: 11.5))
              .foregroundStyle(NativePalette.textTertiary)
            Text(routeSummaryText)
              .font(.system(size: 11.5, weight: .medium))
              .foregroundStyle(NativePalette.textSecondary)
              .lineLimit(1)
              .truncationMode(.middle)

            Text("·")
              .font(.system(size: 11))
              .foregroundStyle(NativePalette.textTertiary)

            NativeMenuButton(
              compact: true,
              borderlessAtRest: true,
              dialogTitle: model.L("绑定项目", "Bind Projects"),
              entries: buildWorkspaceBindEntries
            ) {
              HStack(spacing: 3) {
                Text(model.L("绑定：", "Projects: "))
                  .font(.system(size: 11.5))
                  .foregroundStyle(NativePalette.textTertiary)
                Text(boundProjectsSummary)
                  .font(.system(size: 11.5, weight: .medium))
                  .foregroundStyle(
                    item.usedByWorkspaces.isEmpty ? NativePalette.textTertiary : NativePalette.textSecondary
                  )
                  .lineLimit(1)
                PhosphorIcon(.caretDown, size: 8.5)
                  .foregroundStyle(NativePalette.textTertiary)
              }
            }

            Text("·")
              .font(.system(size: 11))
              .foregroundStyle(NativePalette.textTertiary)

            Text(item.sizeFormatted)
              .font(.system(size: 11.5, design: .monospaced))
              .foregroundStyle(NativePalette.textTertiary)
              .fixedSize()
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)

        // Right zone: Hairline-divided multi-window quota + thin track bar
        quotaRightZone
          .frame(minWidth: 220, maxWidth: 300, alignment: .trailing)
      }
    }

    @ViewBuilder
    private var quotaRightZone: some View {
      if let snap = primaryQuotaSnapshot {
        let windows = Array(snap.windows.prefix(2))
        let minPct = primaryQuotaWindow?.remaining ?? 0
        let fill = quotaTint(for: minPct)

        VStack(alignment: .trailing, spacing: 7) {
          HStack(spacing: 0) {
            ForEach(Array(windows.enumerated()), id: \.element.id) { idx, win in
              if idx > 0 {
                Rectangle()
                  .fill(NativePalette.border)
                  .frame(width: 1, height: 14)
                  .padding(.horizontal, 10)
              }
              let pctInt = Int(max(0, min(100, win.remainingPercent)).rounded())
              HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(win.label)
                  .font(.system(size: 11, weight: .medium))
                  .foregroundStyle(NativePalette.textTertiary)
                Text("\(pctInt)%")
                  .font(.system(size: 12.5, weight: .semibold).monospacedDigit())
                  .foregroundStyle(quotaTint(for: win.remainingPercent))
                if let reset = win.resetsAt {
                  Text(
                    "↻\(AgentQuotaFormatter.formatResetCountdown(until: reset, isChinese: model.isChinese, compact: true))"
                  )
                  .font(.system(size: 10.5).monospacedDigit())
                  .foregroundStyle(NativePalette.textTertiary)
                }
              }
              .fixedSize()
            }
          }

          GeometryReader { geo in
            ZStack(alignment: .leading) {
              RoundedRectangle(cornerRadius: 2)
                .fill(NativePalette.track)
              RoundedRectangle(cornerRadius: 2)
                .fill(fill)
                .frame(width: max(3, geo.size.width * CGFloat(minPct / 100.0)))
            }
          }
          .frame(height: 4)
        }
      } else {
        quotaTrailingPill
      }
    }

    @ViewBuilder
    private var quotaTrailingPill: some View {
      if let quota = primaryQuotaWindow {
        let pctInt = Int(quota.remaining.rounded())
        let isWarn = quota.remaining <= 35
        let fg = quotaTint(for: quota.remaining)
        let bg = quota.remaining < 20
          ? NativePalette.dangerSubtle
          : (isWarn ? NativePalette.warningSubtle : NativePalette.successSubtle)

        Text(model.L("余 \(pctInt)%", "\(pctInt)%"))
          .font(.system(size: 11, weight: .semibold).monospacedDigit())
          .foregroundStyle(fg)
          .padding(.horizontal, 7)
          .frame(height: 20)
          .background(bg, in: RoundedRectangle(cornerRadius: NativeMetrics.badgeRadius))
      } else if !signedInAgentIDs.isEmpty {
        if signedInAgentIDs.contains(where: { AgentQuotaService.supportedQuotaAgentIds.contains($0) }) {
          Button {
            Task { await model.refreshAgentQuotas(profileName: item.name, force: true) }
          } label: {
            Text(isLoadingQuota ? model.L("查询中…", "Checking…") : model.L("查余量", "Quota"))
              .font(.system(size: 11, weight: .medium))
              .foregroundStyle(NativePalette.textSecondary)
              .padding(.horizontal, 7)
              .frame(height: 20)
              .background(
                NativePalette.surfaceSubtle,
                in: RoundedRectangle(cornerRadius: NativeMetrics.badgeRadius)
              )
          }
          .buttonStyle(.plain)
          .disabled(isLoadingQuota)
        } else {
          Text(model.L("已登录", "Signed In"))
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(NativePalette.success)
            .padding(.horizontal, 7)
            .frame(height: 20)
            .background(
              NativePalette.successSubtle,
              in: RoundedRectangle(cornerRadius: NativeMetrics.badgeRadius)
            )
        }
      } else {
        Text(model.L("未登录", "Signed Out"))
          .font(.system(size: 11, weight: .medium))
          .foregroundStyle(NativePalette.textTertiary)
          .padding(.horizontal, 7)
          .frame(height: 20)
          .background(
            NativePalette.surfaceSubtle,
            in: RoundedRectangle(cornerRadius: NativeMetrics.badgeRadius)
          )
      }
    }

    private var footerActionsRow: some View {
      HStack(spacing: 8) {
        // Left: Neutral CLI chips + zero-noise update badge (only when updates exist)
        HStack(spacing: 6) {
          if installedDetails.isEmpty {
            Button {
              onTogglePanel(.cli)
            } label: {
              Text(model.L("安装 CLI", "Install CLI"))
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(NativePalette.textSecondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(
                  NativePalette.surfaceSubtle,
                  in: RoundedRectangle(cornerRadius: NativeMetrics.badgeRadius)
                )
                .overlay(
                  RoundedRectangle(cornerRadius: NativeMetrics.badgeRadius)
                    .strokeBorder(NativePalette.border, lineWidth: 1)
                )
            }
            .buttonStyle(.plain)
          } else {
            ForEach(installedDetails, id: \.id) { info in
              let name = shortAgentName(for: info.id)
              let ver = info.version.flatMap { UIService.normalizeVersionString($0) }
              Button {
                onTogglePanel(.cli)
              } label: {
                Text(ver.map { "\(name) \($0)" } ?? name)
                  .font(.system(size: 11, design: .monospaced))
                  .foregroundStyle(NativePalette.textSecondary)
                  .padding(.horizontal, 7)
                  .padding(.vertical, 3)
                  .background(
                    NativePalette.surfaceSubtle,
                    in: RoundedRectangle(cornerRadius: NativeMetrics.badgeRadius)
                  )
                  .overlay(
                    RoundedRectangle(cornerRadius: NativeMetrics.badgeRadius)
                      .strokeBorder(NativePalette.border, lineWidth: 1)
                  )
              }
              .buttonStyle(.plain)
              .help(model.L("管理 CLI 与检查更新", "Manage CLI & updates"))
            }
          }

          if updatableAgentCount > 0 {
            Button {
              onTogglePanel(.cli)
            } label: {
              HStack(spacing: 4) {
                NativeStatusDot(color: NativePalette.warning, size: 5)
                Text(model.L("可更新 \(updatableAgentCount)", "Update \(updatableAgentCount)"))
                  .font(.system(size: 11, weight: .medium))
                  .foregroundStyle(NativePalette.warning)
              }
              .padding(.horizontal, 7)
              .padding(.vertical, 3)
              .background(
                NativePalette.warningSubtle,
                in: RoundedRectangle(cornerRadius: NativeMetrics.badgeRadius)
              )
            }
            .buttonStyle(.plain)
          }
        }

        Spacer(minLength: 8)

        // Right: Quiet primary actions + overflow menu (Cursor/Supabase style)
        HStack(spacing: 6) {
          Button {
            Task {
              await model.launchOAuthBrowser(
                profileName: item.name,
                agentId: primaryAgentForWeb
              )
            }
          } label: {
            HStack(spacing: 5) {
              PhosphorIcon(.globe, size: 12)
                .foregroundStyle(NativePalette.textSecondary)
              Text(model.L("专属网页", "Web"))
            }
          }
          .buttonStyle(NativeRowActionButtonStyle())

          Button {
            onTogglePanel(.route)
          } label: {
            HStack(spacing: 5) {
              PhosphorIcon(.slidersHorizontal, size: 12)
                .foregroundStyle(activePanel == .route ? NativePalette.textPrimary : NativePalette.textSecondary)
              Text(model.L("切换线路", "Route"))
            }
          }
          .buttonStyle(NativeRowActionButtonStyle(subtle: activePanel != .route))

          NativeMenuButton(
            compact: true,
            borderlessAtRest: true,
            dialogTitle: displayAccountName,
            entries: {
              [
                .item(
                  updatableAgentCount > 0
                    ? model.L("更新 CLI（\(updatableAgentCount) 项可用）", "Update CLI (\(updatableAgentCount))")
                    : model.L("管理 CLI 与版本", "Manage CLI & Versions"),
                  systemImage: "terminal"
                ) {
                  onTogglePanel(.cli)
                },
                .item(
                  model.L("在访达查看", "Reveal in Finder"),
                  systemImage: "folder"
                ) {
                  model.revealPath(item.path)
                },
                .item(
                  model.L("重置设备指纹", "Reset Device ID"),
                  systemImage: "arrow.triangle.2.circlepath"
                ) {
                  model.resetProfileIdentity(name: item.name)
                },
                .divider,
                .item(
                  model.L("删除账号…", "Delete Account…"),
                  destructive: true,
                  systemImage: "trash"
                ) {
                  onRequestDelete()
                },
              ]
            }
          ) {
            Image(systemName: "ellipsis")
              .font(.system(size: 13, weight: .medium))
              .foregroundStyle(NativePalette.textSecondary)
              .frame(width: 22, height: 22)
          }
        }
      }
    }

    @ViewBuilder
    private func accountDialog(_ panel: NativeAgentsView.AccountInlinePanel) -> some View {
      switch panel {
      case .route:
        routeDialog
      case .cli:
        cliDialog
      }
    }

    private var routeDialog: some View {
      let nodes = model.proxyStatus?.nodes ?? []
      let subtitleText: String = {
        if let exitIP = item.lastExitIP, !exitIP.isEmpty {
          return "\(displayAccountName) · \(model.L("出口", "Exit")) \(exitIP)"
        }
        return displayAccountName
      }()

      return VStack(spacing: 0) {
        NativeDialogHeader(
          model.L("专属线路", "Dedicated Route"),
          subtitle: subtitleText,
          onClose: { onTogglePanel(.route) }
        )

        VStack(alignment: .leading, spacing: 14) {
          NativeSection(model.L("网络出口", "Network Route")) {
            NativeSettingRow(
              model.L("主线路", "Primary Node"),
              subtitle: model.L("访问 AI 接口使用的默认节点", "Default node for AI requests")
            ) {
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
                options: primaryNodeOptions(nodes: nodes),
                dialogTitle: model.L("选择主线路", "Select Primary Node")
              )
              .frame(width: 204)
            }

            Divider()

            NativeSettingRow(
              model.L("住宅落地", "Residential Landing"),
              subtitle: model.L("可选，叠加纯净住宅出口防风控", "Optional residential exit for stricter accounts")
            ) {
              NativeDropdown(
                selection: Binding(
                  get: { item.preferredLandingProxy ?? "" },
                  set: { newLanding in
                    model.updateProfileRoute(
                      name: item.name,
                      proxyNode: item.preferredProxyNode,
                      landingProxy: newLanding.isEmpty ? nil : newLanding
                    )
                  }
                ),
                options: landingNodeOptions(nodes: nodes),
                dialogTitle: model.L("选择住宅落地", "Select Residential Landing")
              )
              .frame(width: 204)
            }
          }

          NativeSection(model.L("设备隔离", "Device Isolation")) {
            NativeSettingRow(
              model.L("设备指纹", "Device Fingerprint"),
              subtitle: model.L("重新生成机器 ID，降低账号关联风险", "Regenerate machine ID for this account")
            ) {
              Button {
                model.resetProfileIdentity(name: item.name)
              } label: {
                HStack(spacing: 5) {
                  PhosphorIcon(.arrowsClockwise, size: 11.5)
                  Text(model.L("重置", "Reset"))
                }
              }
              .buttonStyle(NativeRowActionButtonStyle(subtle: true))
            }
          }
        }
        .padding(16)

        NativeDialogFooter {
          Button(model.L("完成", "Done")) {
            onTogglePanel(.route)
          }
          .buttonStyle(NativePrimaryButtonStyle())
          .keyboardShortcut(.defaultAction)
        }
      }
      .frame(width: 468)
      .fixedSize(horizontal: false, vertical: true)
      .background(NativePalette.canvas)
    }

    private var cliDialog: some View {
      VStack(spacing: 0) {
        NativeDialogHeader(
          model.L("AI 工具与登录", "AI Tools & Sign-In"),
          subtitle: displayAccountName,
          onClose: { onTogglePanel(.cli) },
          trailing: {
            if !installedDetails.isEmpty {
              Button {
                Task { await model.probeProfileAgentVersions(profileName: item.name) }
              } label: {
                if model.probingAgentProfiles.contains(item.name) {
                  HStack(spacing: 4) {
                    ProgressView().controlSize(.mini)
                    Text(model.L("检测中", "Checking"))
                  }
                } else {
                  Text(model.L("检测版本", "Check Updates"))
                }
              }
              .buttonStyle(NativeRowActionButtonStyle(subtle: true))
              .disabled(isProfileBusy)
            }
          }
        )

        VStack(alignment: .leading, spacing: 14) {
          NativeSection {
            ForEach(Array(resolvedAgentDetails.enumerated()), id: \.element.id) { idx, info in
              if idx > 0 {
                Divider()
              }
              AccountAgentDrawerRow(
                model: model,
                profileName: item.name,
                info: info,
                isProfileBusy: isProfileBusy
              )
            }
          }
        }
        .padding(16)

        NativeDialogFooter {
          Button(model.L("完成", "Done")) {
            onTogglePanel(.cli)
          }
          .buttonStyle(NativePrimaryButtonStyle())
          .keyboardShortcut(.defaultAction)
        }
      }
      .frame(width: 484)
      .fixedSize(horizontal: false, vertical: true)
      .background(NativePalette.canvas)
    }

    private func shortAgentName(for agentId: String) -> String {
      switch agentId {
      case "claude": return "Claude"
      case "codex": return "Codex"
      case "agy": return "AGY"
      case "copilot": return "Copilot"
      default: return KnownAgentDescriptor.descriptor(for: agentId).name
      }
    }

    private func hasUpdate(for info: InstalledAgentInfo) -> Bool {
      info.installed
        && UIService.isAgentUpdateAvailable(
          current: info.version,
          latest: model.latestAgentVersions[info.id]
        )
    }

    private func quotaTint(for remainingPercent: Double) -> Color {
      if remainingPercent > 35 { return NativePalette.success }
      if remainingPercent >= 20 { return NativePalette.warning }
      return NativePalette.danger
    }

    private func primaryNodeOptions(nodes: [VMProxyNodeSummary]) -> [NativeDropdown<String>.Option] {
      var opts: [NativeDropdown<String>.Option] = [
        .init(value: "", title: model.L("跟随默认防封线路", "Follow Default Shield"))
      ]
      let knownNames = Set(nodes.map(\.name))
      if let cur = item.preferredProxyNode, !cur.isEmpty, !knownNames.contains(cur) {
        opts.append(.init(value: cur, title: cur))
      }
      opts += nodes.map { .init(value: $0.name, title: "\($0.name) (\($0.type))") }
      return opts
    }

    private func landingNodeOptions(nodes: [VMProxyNodeSummary]) -> [NativeDropdown<String>.Option] {
      let hasGlobalLanding = model.proxyStatus?.landingProxy?.isEmpty == false
      let emptyTitle = hasGlobalLanding
        ? model.L("跟随默认住宅落地", "Follow Default Landing")
        : model.L("不使用住宅落地", "No Landing Proxy")
      var opts: [NativeDropdown<String>.Option] = [
        .init(value: "", title: emptyTitle)
      ]
      let knownNames = Set(nodes.map(\.name))
      if let cur = item.preferredLandingProxy, !cur.isEmpty, !knownNames.contains(cur) {
        opts.append(.init(value: cur, title: cur))
      }
      opts += nodes.map { .init(value: $0.name, title: "\($0.name) (\($0.type))") }
      return opts
    }

    @MainActor
    private func buildWorkspaceBindEntries() -> [NativeMenuEntry] {
      var list: [NativeMenuEntry] = [
        .header(model.L("勾选要使用此账号的项目", "Projects Bound to This Account"))
      ]
      let workspaces = model.workspaces?.workspaces ?? []
      if workspaces.isEmpty {
        list.append(
          .item(
            model.L("添加项目文件夹…", "Add Project Folder…"),
            systemImage: "folder.badge.plus"
          ) {
            Task { await model.pickAndAddWorkspace() }
          }
        )
        return list
      }
      for ws in workspaces {
        let cached = model.projectCache[ws.path]?.settings.agent?.profile?
          .trimmingCharacters(in: .whitespacesAndNewlines)
        let raw = (cached?.isEmpty == false)
          ? cached!
          : ws.profile.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveProfile = raw.isEmpty ? "default" : raw
        let isBound = (effectiveProfile == item.name)
        list.append(
          .item(
            ws.name,
            checked: isBound,
            systemImage: "folder"
          ) {
            let fallbackOther = (model.profiles?.profiles ?? [])
              .first(where: { $0.name != item.name })?.name ?? "default"
            let targetProfile = isBound ? fallbackOther : item.name
            model.assignWorkspaceProfile(workspacePath: ws.path, profileName: targetProfile)
          }
        )
      }
      list.append(.divider)
      list.append(
        .item(
          model.L("添加新项目文件夹…", "Add Project Folder…"),
          systemImage: "folder.badge.plus"
        ) {
          Task { await model.pickAndAddWorkspace() }
        }
      )
      return list
    }
  }

  private struct AccountAgentDrawerRow: View {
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

    private var lastError: String? {
      model.agentUpdateErrors["\(profileName):\(info.id)"]
    }

    private var planLabel: String? {
      model.agentQuotasByProfile[profileName]?[info.id]?.planLabel
    }

    var body: some View {
      VStack(alignment: .leading, spacing: 6) {
        HStack(spacing: 10) {
          AgentBrandBadge(agentId: info.id, size: 22, dimmed: !info.installed)

          VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 5) {
              Text(descriptor.name)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(NativePalette.textPrimary)
                .lineLimit(1)

              if let plan = planLabel, !plan.isEmpty {
                NativeBadge(text: plan, color: descriptor.tint)
              } else if info.loggedIn {
                NativeBadge(text: model.L("已登录", "Signed In"), color: NativePalette.success)
              }

              if hasUpdate, let lat = latestVersion {
                NativeBadge(
                  text: model.L("可更新 \(lat)", "Update \(lat)"),
                  color: NativePalette.warning
                )
              } else if !info.installed {
                NativeBadge(
                  text: model.L("未安装", "Not Installed"),
                  color: NativePalette.textSecondary
                )
              }
            }

            if info.installed, let ver = info.version, !ver.isEmpty {
              let displayCur = UIService.normalizeVersionString(ver) ?? ver
              Text("v\(displayCur)")
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(NativePalette.textSecondary)
                .lineLimit(1)
            } else if !info.installed, let lat = latestVersion, !lat.isEmpty {
              Text(model.L("最新版本 v\(lat)", "Latest v\(lat)"))
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(NativePalette.textTertiary)
                .lineLimit(1)
            }
          }

          Spacer(minLength: 6)

          HStack(spacing: 6) {
            if info.installed && !info.loggedIn {
              Button {
                Task {
                  await model.launchProfileLoginTerminal(
                    profileName: profileName,
                    agentId: info.id
                  )
                }
              } label: {
                HStack(spacing: 4) {
                  PhosphorIcon(.key, size: 11.5)
                    .foregroundStyle(NativePalette.accent)
                  Text(model.L("终端登录", "Sign In"))
                }
              }
              .buttonStyle(NativeRowActionButtonStyle())
              .disabled(isProfileBusy)
            }

            installOrUpdateButton
              .buttonStyle(NativeRowActionButtonStyle(subtle: !hasUpdate))
          }
        }

        if let err = lastError, !err.isEmpty {
          HStack(alignment: .top, spacing: 6) {
            PhosphorIcon(.warning, size: 12)
              .foregroundStyle(NativePalette.danger)
              .padding(.top, 1)
            Text(err)
              .font(.system(size: 10.5, design: .monospaced))
              .foregroundStyle(NativePalette.danger)
              .textSelection(.enabled)
              .frame(maxWidth: .infinity, alignment: .leading)
            Button {
              model.agentUpdateErrors.removeValue(forKey: "\(profileName):\(info.id)")
            } label: {
              PhosphorIcon(.x, size: 11)
                .foregroundStyle(NativePalette.textSecondary)
            }
            .buttonStyle(.plain)
          }
          .padding(.horizontal, 8)
          .padding(.vertical, 6)
          .background(
            NativePalette.dangerSubtle,
            in: RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
          )
          .overlay(
            RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
              .strokeBorder(NativePalette.danger.opacity(0.24), lineWidth: 1)
          )
        }
      }
      .padding(.horizontal, 11)
      .padding(.vertical, 8.5)
    }

    private var installOrUpdateButton: some View {
      Button {
        Task {
          await model.updateProfileAgents(
            profileName: profileName,
            agentId: info.id
          )
        }
      } label: {
        if isThisUpdating {
          HStack(spacing: 4) {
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
      .disabled(isProfileBusy)
    }
  }
#endif
