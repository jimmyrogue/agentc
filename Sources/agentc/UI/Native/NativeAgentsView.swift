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

    var body: some View {
      ZStack(alignment: .top) {
        NativePalette.canvas
          .ignoresSafeArea()

        ScrollView(.vertical) {
          VStack(alignment: .leading, spacing: 0) {
            if !availableProfiles.isEmpty {
              pageHeader
                .padding(.vertical, 12)
            }

            VStack(alignment: .leading, spacing: NativeMetrics.sectionSpacing) {
              if model.profiles == nil {
                NativeSection {
                  NativeEmptyCardRow(text: model.L("加载中…", "Loading…"))
                }
              } else if availableProfiles.isEmpty {
                NativeSection {
                  NativeEmptyState(
                    icon: "person.crop.circle.badge.plus",
                    title: model.L("还没有账号", "No accounts yet"),
                    subtitle: model.L(
                      "每个账号有独立的浏览器和线路。",
                      "Each account has its own browser and route."
                    ),
                    primaryTitle: model.L("新建账号", "New Account"),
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
        model.L("删除账号「\(pendingDeleteProfile?.name ?? "")」？", "Delete '\(pendingDeleteProfile?.name ?? "")'?"),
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
            "登录状态和本地数据（\(target.sizeFormatted)）将被永久删除。",
            "Its sign-in and local data (\(target.sizeFormatted)) will be deleted for good."
          )
        )
      }
    }

    private var pageHeader: some View {
      HStack(alignment: .center, spacing: 8) {
        VStack(alignment: .leading, spacing: 2) {
          Text(
            model.L(
              "\(availableProfiles.count) 个隔离账号",
              availableProfiles.count == 1 ? "1 isolated account" : "\(availableProfiles.count) isolated accounts"
            )
          )
          .font(.ui(.body, .semibold))
          .foregroundStyle(NativePalette.textPrimary)
          .lineLimit(1)

          Text(
            model.L(
              "在极简 Auth VM 中登录或注册，凭据自动同步至本机 Keychain 供本地极速运行",
              "Sign in or register in a minimal Auth VM; credentials sync to macOS Keychain for Local Fast Mode"
            )
          )
          .font(.ui(.callout))
          .foregroundStyle(NativePalette.textSecondary)
          .lineLimit(1)
        }

        Spacer(minLength: 8)

        Button {
          model.openAccountWizard()
        } label: {
          NativeButtonLabel(model.L("新建账号", "New Account"), symbol: .plus)
        }
        .buttonStyle(NativePrimaryButtonStyle())
      }
      .frame(minHeight: NativeMetrics.controlHeight)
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
        ? model.L("默认账号", "Default")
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
        return pinnedLanding
      }
      return model.L("默认", "Default")
    }

    private var installedCLISummary: String {
      guard let first = installedDetails.first else {
        return model.L("未安装", "Not installed")
      }
      let name = shortAgentName(for: first.id)
      let version = first.version.flatMap { UIService.normalizeVersionString($0) }
      let label = version.map { "\(name) \($0)" } ?? name
      let others = installedDetails.count - 1
      return others > 0 ? "\(label) +\(others)" : label
    }

    private var boundProjectsSummary: String {
      guard let first = item.usedByWorkspaces.first else { return model.L("无", "None") }
      let others = item.usedByWorkspaces.count - 1
      return others > 0 ? "\(first) +\(others)" : first
    }

    private var cardBorderColor: Color {
      if activePanel != nil {
        return NativePalette.borderStrong
      }
      return hovered ? NativePalette.borderStrong : NativePalette.border
    }

    var body: some View {
      HStack(alignment: .center, spacing: 16) {
        VStack(alignment: .leading, spacing: 2) {
          identityRow
          settingsRow
        }
        .frame(maxWidth: .infinity, alignment: .leading)

        quotaZone
          .frame(width: 220, alignment: .trailing)

        actions
      }
      .padding(.horizontal, 16)
      .padding(.vertical, 12)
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
          Label(model.L("打开浏览器", "Open Browser"), systemImage: "globe")
        }

        Button {
          Task {
            await model.launchProfileLoginTerminal(
              profileName: item.name,
              agentId: primaryAgentForWeb,
              isolatedBrowser: true
            )
          }
        } label: {
          Label(model.L("独立 Chromium VM", "Isolated Chromium VM"), systemImage: "externaldrive")
        }

        Button {
          onTogglePanel(.cli)
        } label: {
          Label(model.L("CLI 与登录", "CLI & Sign-in"), systemImage: "terminal")
        }

        Button {
          model.revealPath(item.path)
        } label: {
          Label(model.L("在访达中显示", "Reveal in Finder"), systemImage: "folder")
        }

        Button {
          model.resetProfileIdentity(name: item.name)
        } label: {
          Label(model.L("重置设备 ID", "Reset Device ID"), systemImage: "arrow.triangle.2.circlepath")
        }

        NativeMenuSeparator()

        Button(role: .destructive) {
          onRequestDelete()
        } label: {
          Label(model.L("删除账号…", "Delete Account…"), systemImage: "trash")
        }
      }
    }

    private var identityRow: some View {
      let isSignedIn = !signedInAgentIDs.isEmpty || primaryQuotaSnapshot != nil
      return HStack(alignment: .center, spacing: 8) {
        Text(displayAccountName)
          .font(.ui(.heading, .semibold))
          .foregroundStyle(NativePalette.textPrimary)
          .lineLimit(1)

        NativeBadge(
          text: isSignedIn
            ? model.L("本地就绪", "Local Ready")
            : model.L("需登录", "Sign-in Needed"),
          color: isSignedIn ? NativePalette.success : NativePalette.warning
        )

        if let code = regionCode {
          NativeBadge(
            text: isRegionRestricted ? model.L("\(code) 受限", "\(code) Restricted") : code,
            color: isRegionRestricted ? NativePalette.danger : NativePalette.info
          )
        }

        if let plan = accountPlanLabel, !plan.isEmpty {
          Text(plan)
            .font(.ui(.callout, .medium))
            .foregroundStyle(NativePalette.accent)
            .lineLimit(1)
        }
      }
    }

    /// Route, projects and tools: each one shows its current value and opens where to change it.
    private var settingsRow: some View {
      HStack(alignment: .center, spacing: 20) {
        NativeMenuButton(
          compact: true,
          borderlessAtRest: true,
          bleed: .horizontal,
          label: {
            NativeSelectorLabel(
              routeSummaryText,
              prefix: model.L("线路", "Route"),
              style: .callout
            )
          },
          onPress: { onTogglePanel(.route) }
        )

        NativeMenuButton(
          compact: true,
          borderlessAtRest: true,
          bleed: .horizontal,
          entries: buildWorkspaceBindEntries,
          label: {
            NativeSelectorLabel(
              boundProjectsSummary,
              prefix: model.L("项目", "Projects"),
              style: .callout
            )
          }
        )

        NativeMenuButton(
          compact: true,
          borderlessAtRest: true,
          bleed: .horizontal,
          label: {
            NativeSelectorLabel(
              installedCLISummary,
              prefix: "CLI",
              value: updatableAgentCount > 0 ? model.L("可更新", "Update") : nil,
              valueColor: NativePalette.warning,
              style: .callout
            )
          },
          onPress: { onTogglePanel(.cli) }
        )
      }
    }

    @ViewBuilder
    private var quotaZone: some View {
      if let snap = primaryQuotaSnapshot {
        let windows = Array(snap.windows.prefix(2))
        let minPct = primaryQuotaWindow?.remaining ?? 0
        let fill = NativePalette.quotaTint(remainingPercent: minPct)

        VStack(alignment: .leading, spacing: 6) {
          HStack(spacing: 0) {
            ForEach(Array(windows.enumerated()), id: \.element.id) { idx, win in
              if idx > 0 {
                Spacer(minLength: 8)
              }
              let pctInt = Int(max(0, min(100, win.remainingPercent)).rounded())
              HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(win.label)
                  .font(.ui(.subheadline, .medium))
                  .foregroundStyle(NativePalette.textTertiary)
                Text("\(pctInt)%")
                  .font(.ui(.body, .semibold).monospacedDigit())
                  .foregroundStyle(NativePalette.quotaTint(remainingPercent: win.remainingPercent))
                if let reset = win.resetsAt {
                  Text(
                    AgentQuotaFormatter.formatResetCountdown(
                      until: reset, isChinese: model.isChinese, compact: true)
                  )
                  .font(.ui(.subheadline).monospacedDigit())
                  .foregroundStyle(NativePalette.textTertiary)
                  .help(model.L("距离额度重置", "Time until this quota resets"))
                }
              }
              .fixedSize()
            }
          }

          GeometryReader { geo in
            ZStack(alignment: .leading) {
              RoundedRectangle(cornerRadius: NativeMetrics.barRadius)
                .fill(NativePalette.track)
              RoundedRectangle(cornerRadius: NativeMetrics.barRadius)
                .fill(fill)
                .frame(width: max(3, geo.size.width * CGFloat(minPct / 100.0)))
            }
          }
          .frame(height: 4)
        }
      } else if signedInAgentIDs.isEmpty {
        Text(model.L("未登录", "Signed out"))
          .font(.ui(.callout))
          .foregroundStyle(NativePalette.textTertiary)
      } else if signedInAgentIDs.contains(where: { AgentQuotaService.supportedQuotaAgentIds.contains($0) }) {
        Button(isLoadingQuota ? model.L("查询中…", "Checking…") : model.L("查余量", "Check quota")) {
          Task { await model.refreshAgentQuotas(profileName: item.name, force: true) }
        }
        .buttonStyle(NativeRowActionButtonStyle(subtle: true))
        .disabled(isLoadingQuota)
      } else {
        Text(model.L("已登录", "Signed in"))
          .font(.ui(.callout))
          .foregroundStyle(NativePalette.success)
      }
    }

    private var actions: some View {
      let needsSignIn = signedInAgentIDs.isEmpty && primaryQuotaSnapshot == nil
      return HStack(spacing: 6) {
        if needsSignIn {
          Button {
            Task {
              await model.launchProfileLoginTerminal(
                profileName: item.name,
                agentId: primaryAgentForWeb,
                isolatedBrowser: false
              )
            }
          } label: {
            HStack(spacing: 6) {
              PhosphorIcon(.key, size: .sm)
              Text(model.L("Auth 登录", "Auth VM"))
            }
          }
          .buttonStyle(NativePrimaryButtonStyle(compact: true))
          .help(model.L("启动极简零挂载 Auth VM 登录并同步到本地", "Sign in inside minimal zero-mount Auth VM and sync locally"))
        } else {
          Button {
            Task {
              await model.launchProfileLoginTerminal(
                profileName: item.name,
                agentId: primaryAgentForWeb,
                isolatedBrowser: false
              )
            }
          } label: {
            HStack(spacing: 6) {
              PhosphorIcon(.key, size: .sm)
                .foregroundStyle(NativePalette.accent)
              Text(model.L("Auth 登录", "Auth VM"))
            }
          }
          .buttonStyle(NativeRowActionButtonStyle())
          .help(model.L("在极简 Auth VM 中重新登录或刷新凭据", "Re-authenticate inside minimal Auth VM"))
        }

        Button {
          Task {
            await model.launchOAuthBrowser(
              profileName: item.name,
              agentId: primaryAgentForWeb
            )
          }
        } label: {
          HStack(spacing: 6) {
            PhosphorIcon(.globe, size: .sm)
              .foregroundStyle(NativePalette.textSecondary)
            Text(model.L("浏览器", "Browser"))
          }
        }
        .buttonStyle(NativeRowActionButtonStyle(subtle: true))
        .help(model.L("打开此账号专属代理浏览器（与工作台一致）", "Open this account's proxy-bound browser (same as Projects)"))

        NativeMenuButton(
          compact: true,
          iconOnly: true,
          borderlessAtRest: true,
          dialogTitle: displayAccountName,
          entries: {
            [
              .item(
                model.L("独立 Chromium VM（深度隔离）", "Isolated Chromium VM"),
                systemImage: "externaldrive"
              ) {
                Task {
                  await model.launchProfileLoginTerminal(
                    profileName: item.name,
                    agentId: primaryAgentForWeb,
                    isolatedBrowser: true
                  )
                }
              },
              .item(
                model.L("CLI 与凭据详情…", "CLI & Credentials…"),
                systemImage: "terminal"
              ) {
                onTogglePanel(.cli)
              },
              .item(
                model.L("在访达中显示", "Reveal in Finder"),
                systemImage: "folder"
              ) {
                model.revealPath(item.path)
              },
              .item(
                model.L("重置设备 ID", "Reset Device ID"),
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
          PhosphorIcon(.dotsThree, size: .md)
            .foregroundStyle(NativePalette.textSecondary)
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
      let subtitleText = [displayAccountName, item.lastExitIP ?? ""]
        .filter { !$0.isEmpty }
        .joined(separator: " · ")

      return VStack(spacing: 0) {
        NativeDialogHeader(
          model.L("线路", "Route"),
          subtitle: subtitleText,
          onClose: { onTogglePanel(.route) }
        )

        VStack(alignment: .leading, spacing: 16) {
          NativeSection {
            NativeSettingRow(model.L("线路", "Node")) {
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
                dialogTitle: model.L("线路", "Node")
              )
              .frame(width: 204)
            }

            NativeDivider()

            NativeSettingRow(
              model.L("住宅落地", "Residential exit"),
              subtitle: model.L("可选", "Optional")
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
                dialogTitle: model.L("住宅落地", "Residential exit")
              )
              .frame(width: 204)
            }

            NativeDivider()

            NativeSettingRow(
              model.L("设备 ID", "Device ID"),
              subtitle: model.L("重新生成，降低账号关联风险", "A new ID lowers the risk of linked accounts")
            ) {
              Button {
                model.resetProfileIdentity(name: item.name)
              } label: {
                NativeButtonLabel(model.L("重置", "Reset"), symbol: .arrowsClockwise)
              }
              .buttonStyle(NativeRowActionButtonStyle(subtle: true))
            }
          }
        }
        .padding(16)
      }
      .frame(width: 468)
      .fixedSize(horizontal: false, vertical: true)
      .background(NativePalette.canvas)
    }

    private var cliDialog: some View {
      VStack(spacing: 0) {
        NativeDialogHeader(
          model.L("CLI 与登录", "CLI & Sign-in"),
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
                    Text(model.L("检查中", "Checking"))
                  }
                } else {
                  Text(model.L("检查更新", "Check for Updates"))
                }
              }
              .buttonStyle(NativeRowActionButtonStyle(subtle: true))
              .disabled(isProfileBusy)
            }
          }
        )

        VStack(alignment: .leading, spacing: 16) {
          NativeSection {
            ForEach(Array(resolvedAgentDetails.enumerated()), id: \.element.id) { idx, info in
              if idx > 0 {
                NativeDivider()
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

    private func primaryNodeOptions(nodes: [VMProxyNodeSummary]) -> [NativeDropdown<String>.Option] {
      var opts: [NativeDropdown<String>.Option] = [
        .init(value: "", title: model.L("默认线路", "Default"))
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
        ? model.L("默认落地", "Default")
        : model.L("不使用", "None")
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
        .header(model.L("使用此账号的项目", "Projects Using This Account"))
      ]
      let workspaces = model.workspaces?.workspaces ?? []
      if workspaces.isEmpty {
        list.append(
          .item(
            model.L("添加项目…", "Add Project…"),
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
          model.L("添加项目…", "Add Project…"),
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
        HStack(spacing: 8) {
          AgentBrandBadge(agentId: info.id, size: 22, dimmed: !info.installed)

          VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
              Text(descriptor.name)
                .font(.ui(.body, .medium))
                .foregroundStyle(NativePalette.textPrimary)
                .lineLimit(1)

              if let plan = planLabel, !plan.isEmpty {
                NativeBadge(text: plan, color: descriptor.tint)
              } else if info.loggedIn {
                NativeBadge(text: model.L("已登录", "Signed in"), color: NativePalette.success)
              }

              if hasUpdate, let lat = latestVersion {
                NativeBadge(
                  text: model.L("可更新 \(lat)", "Update \(lat)"),
                  color: NativePalette.warning
                )
              } else if !info.installed {
                NativeBadge(
                  text: model.L("未安装", "Not installed"),
                  color: NativePalette.textSecondary
                )
              }
            }

            if info.installed, let ver = info.version, !ver.isEmpty {
              let displayCur = UIService.normalizeVersionString(ver) ?? ver
              Text(displayCur)
                .font(.ui(.subheadline).monospacedDigit())
                .foregroundStyle(NativePalette.textSecondary)
                .lineLimit(1)
            } else if !info.installed, let lat = latestVersion, !lat.isEmpty {
              Text(model.L("最新 \(lat)", "Latest \(lat)"))
                .font(.ui(.subheadline).monospacedDigit())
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
                  PhosphorIcon(.key, size: .sm)
                    .foregroundStyle(NativePalette.accent)
                  Text(model.L("登录", "Sign In"))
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
            PhosphorIcon(.warning, size: .sm)
              .foregroundStyle(NativePalette.danger)
              .padding(.top, 1)
            Text(err)
              .font(.ui(.subheadline, mono: true))
              .foregroundStyle(NativePalette.danger)
              .textSelection(.enabled)
              .frame(maxWidth: .infinity, alignment: .leading)
            Button {
              model.agentUpdateErrors.removeValue(forKey: "\(profileName):\(info.id)")
            } label: {
              PhosphorIcon(.x, size: .sm)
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
      .padding(.horizontal, 12)
      .padding(.vertical, 8)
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
