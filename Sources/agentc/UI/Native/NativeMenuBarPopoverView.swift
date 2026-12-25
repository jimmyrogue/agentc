#if os(macOS) && canImport(SwiftUI) && canImport(AppKit)
  import AgentIsolation
  import AppKit
  #if canImport(Charts)
    import Charts
  #endif
  import SwiftUI

  enum MenuBarPopoverTab: String, CaseIterable, Identifiable {
    case monitor
    case workspaces
    case routing
    case network
    var id: String { rawValue }
  }

  private enum PopoverChartMetric: String, CaseIterable, Identifiable {
    case tokens
    case cost
    case requests
    var id: String { rawValue }
  }

  private enum PopoverNetworkMetric: String, CaseIterable, Identifiable {
    case requests
    case bytes
    var id: String { rawValue }
  }

  struct NativeMenuBarPopoverView: View {
    /// Row padding + 24pt badge + gap: where row text, and so its divider, starts.
    private static let rowTextInset: CGFloat = 12 + 24 + 8

    @Bindable var model: NativeAppModel
    let onOpenMainWindow: (NativeRoute?) -> Void
    let onOpenPreferences: () -> Void
    let onPickWorkspace: () -> Void
    let onLaunchWorkspace: (String, String, String?) -> Void
    let onRestart: () -> Void
    let onQuit: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var tab: MenuBarPopoverTab = .monitor
    @State private var hoveredTab: MenuBarPopoverTab? = nil
    @State private var proxyPillHovered = false
    @State private var refreshSymbolTrigger = 0
    @State private var chartMetric: PopoverChartMetric = .tokens
    @State private var hoveredHour: Int? = nil
    @State private var networkMetric: PopoverNetworkMetric = .requests
    @State private var hoveredNetworkHour: Int? = nil
    @Namespace private var popoverTabNamespace

    private var totals: MonitorTotals? {
      model.monitorData?.totals
    }

    private var runningVMs: [VMInstanceSnapshot] {
      model.vmSnapshot?.running ?? []
    }

    private var workspaceSummaries: [WorkspaceSummary] {
      let all = model.workspaces?.workspaces ?? []
      let current = model.workspaces?.currentWorkspace ?? ""
      var ordered: [WorkspaceSummary] = []
      if let curMatch = all.first(where: { $0.path == current }) {
        ordered.append(curMatch)
      }
      for item in all where !ordered.contains(where: { $0.path == item.path }) {
        ordered.append(item)
      }
      return Array(ordered.prefix(6))
    }

    private var proxyCountryCode: String? {
      if let cc = model.proxyStatus?.cachedRouteCountryCode, !cc.isEmpty {
        return cc.uppercased()
      }
      if let cc = model.personaDetection?.countryCode, !cc.isEmpty {
        return cc.uppercased()
      }
      if let cc = model.activeProfileIdentity?.boundCountryCode, !cc.isEmpty {
        return cc.uppercased()
      }
      return nil
    }

    private var activeQuotaProfileName: String {
      if let currentWs = model.workspaces?.currentWorkspace,
        let prof = model.projectCache[currentWs]?.settings.agent?.profile,
        !prof.isEmpty
      {
        return prof
      }
      if let prof = model.project?.settings.agent?.profile, !prof.isEmpty {
        return prof
      }
      return model.activeProfileName
    }

    private var activeProfileQuotas: [String: AgentQuotaSnapshot] {
      model.agentQuotasByProfile[activeQuotaProfileName] ?? [:]
    }

    private var visibleQuotaSnapshots: [AgentQuotaSnapshot] {
      AgentQuotaService.supportedQuotaAgentIds.compactMap { id -> AgentQuotaSnapshot? in
        guard let snap = activeProfileQuotas[id] else { return nil }
        if snap.status == .notSignedIn { return nil }
        return snap
      }
    }

    var body: some View {
      VStack(spacing: 0) {
        headerBar
          .padding(.horizontal, 16)
          .padding(.top, 12)
          .padding(.bottom, 8)

        if model.shouldShowUpdateBanner {
          updateStrip
            .padding(.horizontal, 16)
            .padding(.bottom, 8)
            .transition(NativeMotion.popTransition(reduceMotion: reduceMotion, scale: 0.97))
        }

        tabPicker
          .padding(.horizontal, 16)
          .padding(.bottom, 8)

        NativeDivider()

        ScrollView(.vertical, showsIndicators: false) {
          VStack(alignment: .leading, spacing: 8) {
            switch tab {
            case .monitor:
              monitorTabContent
            case .workspaces:
              workspacesTabContent
            case .routing:
              routingTabContent
            case .network:
              networkTabContent
            }
          }
          .nativeContentSwap(tab)
          .padding(.horizontal, 16)
          .padding(.vertical, 12)
        }
        .frame(maxHeight: 440)

        NativeDivider()

        footerBar
          .padding(.horizontal, 16)
          .padding(.vertical, 8)
      }
      .frame(width: 376)
      .background(NativePalette.canvas)
      .preferredColorScheme(model.appearanceMode.preferredColorScheme)
      .id(model.themeRevision)
      .environment(\.nativeIsChinese, model.isChinese)
      .onAppear {
        model.refreshMonitor()
        model.workspaces = model.service.listWorkspaces()
        model.proxyStatus = model.service.getProxyStatus()
        model.syncLiveFlowSnapshot()
        model.setMenuBarLiveRoutingVisible(tab == .routing)
        Task {
          await model.refreshAgentQuotas(profileName: activeQuotaProfileName)
        }
      }
      .onDisappear {
        model.setMenuBarLiveRoutingVisible(false)
      }
      .onChange(of: tab) { _, newTab in
        model.setMenuBarLiveRoutingVisible(newTab == .routing)
      }
    }

    private var headerBar: some View {
      HStack(spacing: 8) {
        AppMonogramBadge(size: 20)
        Text("agentc")
          .font(.ui(.body, .semibold))
          .foregroundStyle(NativePalette.textPrimary)
          .fixedSize()

        proxyStatusButton

        Spacer(minLength: 4)

        Button {
          if !reduceMotion {
            refreshSymbolTrigger &+= 1
          }
          model.refreshMonitor()
          Task {
            await model.refreshAll()
            await model.refreshAgentQuotas(profileName: activeQuotaProfileName, force: true)
          }
        } label: {
          PhosphorIcon(.arrowsClockwise, size: .md)
            .rotationEffect(.degrees(Double(refreshSymbolTrigger) * 180))
            .animation(NativeMotion.spin, value: refreshSymbolTrigger)
        }
        .buttonStyle(NativeIconButtonStyle(compact: true))
        .help(model.L("刷新", "Refresh"))

        Button {
          onOpenMainWindow(nil)
        } label: {
          PhosphorIcon(.appWindow, size: .md)
        }
        .buttonStyle(NativeIconButtonStyle(compact: true))
        .help(model.L("打开 agentc", "Open agentc"))

        Button {
          onOpenPreferences()
        } label: {
          PhosphorIcon(.gearSix, size: .md)
        }
        .buttonStyle(NativeIconButtonStyle(compact: true))
        .help(model.L("设置 (⌘,)", "Settings (⌘,)"))
      }
    }

    private var proxyStatusButton: some View {
      let enabled = model.proxyStatus?.enabled == true
      let hasNodes = !(model.proxyStatus?.nodes.isEmpty ?? true)
      let nodeName = model.proxyStatus?.selectedNode?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
      let statusLabel: String = {
        guard enabled else { return model.L("直连", "Direct") }
        if let cc = proxyCountryCode, !nodeName.isEmpty {
          return "\(cc) · \(nodeName)"
        }
        if let cc = proxyCountryCode {
          return "\(cc) · Proxy"
        }
        if !nodeName.isEmpty {
          return nodeName
        }
        return model.L("代理已开", "Proxy On")
      }()

      return Button {
        if hasNodes {
          NativeMotion.run(NativeMotion.selection, reduceMotion: reduceMotion) {
            model.updateProxy(enabled: !enabled)
          }
        } else {
          onOpenMainWindow(.proxy)
        }
      } label: {
        HStack(spacing: 4) {
          NativeStatusDot(
            color: enabled ? NativePalette.success : NativePalette.textTertiary
          )
          Text(statusLabel)
            .font(.ui(.subheadline, .medium).monospacedDigit())
            .foregroundStyle(enabled ? NativePalette.textPrimary : NativePalette.textSecondary)
            .lineLimit(1)
            .truncationMode(.tail)
        }
        .padding(.horizontal, 8)
        .frame(height: NativeMetrics.controlHeightSmall)
        .background(
          proxyPillHovered ? NativePalette.surfaceSubtle : NativePalette.surface,
          in: RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
        )
        .overlay(
          RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
            .strokeBorder(proxyPillHovered ? NativePalette.borderStrong : NativePalette.border, lineWidth: 1)
        )
      }
      .buttonStyle(NativeScalePressButtonStyle(scale: 0.96))
      .focusEffectDisabled()
      .animation(NativeMotion.hover, value: proxyPillHovered)
      .animation(NativeMotion.resolved(NativeMotion.selection, reduceMotion: reduceMotion), value: enabled)
      .onHover { proxyPillHovered = $0 }
      .help(
        hasNodes
          ? model.L("开关代理", "Turn the proxy on or off")
          : model.L("设置代理", "Set up the proxy")
      )
    }

    @ViewBuilder
    private var updateStrip: some View {
      HStack(spacing: 8) {
        if model.isInstallingUpdate {
          ProgressView().controlSize(.mini)
          Text(model.updateStageLabel())
            .font(.ui(.footnote, .medium))
            .foregroundStyle(NativePalette.textPrimary)
            .lineLimit(1)
          Spacer()
        } else if let update = model.availableUpdate {
          PhosphorIcon(.downloadSimple, size: .md)
            .foregroundStyle(NativePalette.accent)
          Text(model.L("新版本 \(update.displayVersion)", "Update \(update.displayVersion)"))
            .font(.ui(.subheadline, .medium))
            .foregroundStyle(NativePalette.textPrimary)
            .lineLimit(1)
          Spacer()
          Button(model.L("更新", "Update")) {
            Task { await model.installAvailableUpdate() }
          }
          .buttonStyle(NativePrimaryButtonStyle(compact: true))
        }
      }
      .padding(.horizontal, 12)
      .padding(.vertical, 8)
      .background(
        NativePalette.accentSubtle,
        in: RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
      )
      .overlay(
        RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
          .strokeBorder(NativePalette.accent.opacity(0.28), lineWidth: 1)
      )
    }

    private var tabPicker: some View {
      HStack(spacing: 2) {
        popoverTabButton(.monitor, title: model.L("用量", "Usage"))
        popoverTabButton(
          .workspaces,
          title: model.L("项目", "Projects"),
          badgeCount: runningVMs.count,
          badgeTint: NativePalette.success
        )
        popoverTabButton(
          .routing,
          title: model.L("流量", "Traffic"),
          showLiveDot: model.liveFlowSnapshot.activeCount > 0
        )
        popoverTabButton(.network, title: model.L("网络", "Network"))
      }
      .padding(2)
      .frame(height: NativeMetrics.controlHeight)
      .background(
        NativePalette.surfaceSubtle,
        in: RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
      )
      .overlay(
        RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
          .strokeBorder(NativePalette.border, lineWidth: 1)
      )
      .animation(NativeMotion.hover, value: hoveredTab)
      .animation(NativeMotion.resolved(NativeMotion.tabIndicator, reduceMotion: reduceMotion), value: tab)
    }

    private func popoverTabButton(
      _ target: MenuBarPopoverTab,
      title: String,
      badgeCount: Int = 0,
      badgeTint: Color = NativePalette.accent,
      showLiveDot: Bool = false
    ) -> some View {
      let selected = tab == target
      let hovered = hoveredTab == target
      return Button {
        guard tab != target else { return }
        tab = target
      } label: {
        HStack(spacing: 4) {
          if showLiveDot {
            NativeStatusDot(color: NativePalette.success)
          }
          NativeStableWeightText(title, style: .callout, isEmphasized: selected)
            .foregroundStyle(selected || hovered ? NativePalette.textPrimary : NativePalette.textSecondary)
          if badgeCount > 0 {
            Text("\(badgeCount)")
              .font(.ui(.footnote, .semibold).monospacedDigit())
              .foregroundStyle(badgeTint)
              .contentTransition(reduceMotion ? .identity : .numericText())
              .padding(.horizontal, 4)
              .background(
                badgeTint.opacity(0.14),
                in: RoundedRectangle(cornerRadius: NativeMetrics.badgeRadius)
              )
          }
        }
        .frame(maxWidth: .infinity)
        .frame(height: NativeMetrics.controlHeight - 4)
        .background {
          if selected {
            if reduceMotion {
              RoundedRectangle(cornerRadius: NativeMetrics.badgeRadius)
                .fill(NativePalette.surface)
                .overlay(
                  RoundedRectangle(cornerRadius: NativeMetrics.badgeRadius)
                    .strokeBorder(NativePalette.border, lineWidth: 1)
                )
            } else {
              RoundedRectangle(cornerRadius: NativeMetrics.badgeRadius)
                .fill(NativePalette.surface)
                .overlay(
                  RoundedRectangle(cornerRadius: NativeMetrics.badgeRadius)
                    .strokeBorder(NativePalette.border, lineWidth: 1)
                )
                .shadow(color: .black.opacity(0.05), radius: 1.5, y: 0.5)
                .matchedGeometryEffect(id: "popoverTabThumb", in: popoverTabNamespace)
            }
          } else if hovered {
            RoundedRectangle(cornerRadius: NativeMetrics.badgeRadius)
              .fill(NativePalette.sidebarHover)
          }
        }
        .contentShape(Rectangle())
      }
      .buttonStyle(NativeScalePressButtonStyle(scale: 0.98))
      .focusEffectDisabled()
      .onHover { isHovering in
        hoveredTab = isHovering ? target : (hoveredTab == target ? nil : hoveredTab)
      }
    }

    @ViewBuilder
    private var monitorTabContent: some View {
      let t = totals
      let errCount = max(t?.errorCount ?? 0, model.monitorData?.errors.count ?? 0)
      let cachePct = Int(((model.monitorData?.modelHealth.cacheHitRatio ?? 0) * 100).rounded())

      popoverCard {
        HStack(spacing: 0) {
          metricCell(
            title: model.L("24h Token", "24h Tokens"),
            value: formatTokens(t?.totalTokens ?? 0),
            subtitle: formatCost(t?.estimatedCostUSD ?? 0),
            accent: NativePalette.textPrimary
          ) {
            model.monitorTab = .usage
            onOpenMainWindow(.monitor)
          }

          NativeDivider().frame(height: 32)

          metricCell(
            title: model.L("缓存命中", "Cache hits"),
            value: "\(cachePct)%",
            subtitle: model.L("\(t?.toolCalls ?? 0) 次工具调用", "\(t?.toolCalls ?? 0) tool calls"),
            accent: NativePalette.textPrimary
          ) {
            model.monitorTab = .usage
            onOpenMainWindow(.monitor)
          }

          NativeDivider().frame(height: 32)

          metricCell(
            title: model.L("错误", "Errors"),
            value: "\(errCount)",
            subtitle: errCount > 0 ? model.L("查看", "View") : model.L("无", "None"),
            accent: errCount > 0 ? NativePalette.danger : NativePalette.success
          ) {
            model.monitorTab = errCount > 0 ? .diagnostics : .usage
            onOpenMainWindow(.monitor)
          }
        }
        .padding(.vertical, 8)
      }

      agentQuotasCard

      #if canImport(Charts)
        usageChartCard
      #endif
    }

    @ViewBuilder
    private var agentQuotasCard: some View {
      let isLoading = model.loadingQuotaProfiles.contains(activeQuotaProfileName)
      if !visibleQuotaSnapshots.isEmpty || isLoading {
        popoverCard {
          VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
              Text(model.L("剩余额度", "Quota left"))
                .font(.ui(.subheadline, .semibold))
                .foregroundStyle(NativePalette.textSecondary)

              if activeQuotaProfileName != "default" {
                Text("· \(activeQuotaProfileName)")
                  .font(.ui(.footnote).monospacedDigit())
                  .foregroundStyle(NativePalette.textTertiary)
                  .lineLimit(1)
              }

              Spacer()

              Button {
                Task { await model.refreshAgentQuotas(profileName: activeQuotaProfileName, force: true) }
              } label: {
                if isLoading {
                  ProgressView().controlSize(.mini)
                } else {
                  PhosphorIcon(.arrowsClockwise, size: .xs)
                    .foregroundStyle(NativePalette.textTertiary)
                }
              }
              .buttonStyle(.plain)
              .focusEffectDisabled()
              .disabled(isLoading)
              .help(model.L("刷新", "Refresh"))
            }

            if visibleQuotaSnapshots.isEmpty {
              HStack(spacing: 6) {
                ProgressView().controlSize(.mini)
                Text(model.L("查询中…", "Fetching…"))
                  .font(.ui(.subheadline))
                  .foregroundStyle(NativePalette.textTertiary)
              }
            } else {
              VStack(spacing: 8) {
                ForEach(Array(visibleQuotaSnapshots.enumerated()), id: \.element.agentId) { idx, snap in
                  if idx > 0 { NativeDivider().opacity(0.6) }
                  popoverQuotaAgentRow(snap)
                }
              }
            }
          }
          .padding(.horizontal, 12)
          .padding(.vertical, 8)
        }
      }
    }

    private func popoverQuotaAgentRow(_ snap: AgentQuotaSnapshot) -> some View {
      let desc = KnownAgentDescriptor.descriptor(for: snap.agentId)
      return Button {
        model.agentsTab = .agents
        onOpenMainWindow(.agents)
      } label: {
        VStack(alignment: .leading, spacing: 4) {
          HStack(spacing: 6) {
            AgentBrandBadge(agentId: snap.agentId, size: 14)
            Text(desc.name)
              .font(.ui(.callout, .medium))
              .foregroundStyle(NativePalette.textPrimary)
            if let plan = snap.planLabel, !plan.isEmpty {
              NativeBadge(text: plan, color: NativePalette.textSecondary)
            }
            Spacer()
            if snap.status == .proxyRequired {
              Text(model.L("需要代理", "Needs proxy"))
                .font(.ui(.footnote))
                .foregroundStyle(NativePalette.textTertiary)
            } else if snap.status == .tokenExpired {
              Text(model.L("登录已过期", "Sign-in expired"))
                .font(.ui(.footnote))
                .foregroundStyle(NativePalette.textTertiary)
            } else if snap.status == .rateLimited {
              Text(model.L("稍后再试", "Try later"))
                .font(.ui(.footnote))
                .foregroundStyle(NativePalette.textTertiary)
            } else if snap.status == .error {
              Text(model.L("暂不可用", "Unavailable"))
                .font(.ui(.footnote))
                .foregroundStyle(NativePalette.textTertiary)
            }
          }

          if snap.status == .ok, !snap.windows.isEmpty {
            HStack(spacing: 8) {
              ForEach(snap.windows) { win in
                let tint = NativePalette.quotaTint(remainingPercent: win.remainingPercent)
                let pctInt = Int(win.remainingPercent.rounded())
                VStack(alignment: .leading, spacing: 4) {
                  HStack(spacing: 4) {
                    Text(win.label)
                      .font(.ui(.footnote, .medium).monospacedDigit())
                      .foregroundStyle(NativePalette.textSecondary)
                    Text("\(pctInt)%")
                      .font(.ui(.footnote, .semibold).monospacedDigit())
                      .foregroundStyle(tint)
                    Spacer(minLength: 2)
                    if let resetsAt = win.resetsAt {
                      Text(
                        AgentQuotaFormatter.formatResetCountdown(
                          until: resetsAt,
                          isChinese: model.isChinese,
                          compact: true
                        )
                      )
                      .font(.ui(.footnote).monospacedDigit())
                      .foregroundStyle(NativePalette.textTertiary)
                      .lineLimit(1)
                    }
                  }

                  GeometryReader { geo in
                    ZStack(alignment: .leading) {
                      RoundedRectangle(cornerRadius: NativeMetrics.barRadius)
                        .fill(NativePalette.track)
                      RoundedRectangle(cornerRadius: NativeMetrics.barRadius)
                        .fill(tint)
                        .frame(width: max(2.5, geo.size.width * CGFloat(win.remainingPercent / 100.0)))
                    }
                  }
                  .frame(height: 3)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
              }
            }
          }
        }
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .focusEffectDisabled()
    }

    #if canImport(Charts)
      private func chartMetricValue(for bucket: MonitorHourlyBucket) -> Double {
        switch chartMetric {
        case .tokens: return Double(bucket.tokens)
        case .cost: return bucket.costUSD
        case .requests: return Double(bucket.requests)
        }
      }

      private func formatChartAxisValue(_ raw: Double) -> String {
        switch chartMetric {
        case .tokens:
          if raw <= 0 { return "0" }
          if raw >= 1_000_000 { return String(format: "%.0fM", raw / 1_000_000) }
          if raw >= 1_000 { return String(format: "%.0fK", raw / 1_000) }
          return String(format: "%.0f", raw)
        case .cost:
          if raw <= 0 { return "$0" }
          if raw >= 10 { return String(format: "$%.0f", raw) }
          return String(format: "$%.1f", raw)
        case .requests:
          return String(format: "%.0f", raw)
        }
      }

      private var usageChartCard: some View {
        let buckets = model.monitorData?.hourlyUsage ?? (0..<24).map {
          MonitorHourlyBucket(
            hour: $0,
            tokens: 0,
            costUSD: 0,
            requests: 0,
            networkRequests: 0,
            networkBytes: 0,
            skillCalls: 0,
            mcpCalls: 0
          )
        }
        let maxVal = buckets.map(chartMetricValue).max() ?? 0
        let topModel = model.monitorData?.modelHealth.models.first

        return popoverCard {
          VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 4) {
              NativePillPicker(
                selection: $chartMetric,
                options: [
                  .init(value: .tokens, title: model.L("Token", "Tokens")),
                  .init(value: .cost, title: model.L("费用", "Cost")),
                  .init(value: .requests, title: model.L("请求", "Reqs")),
                ]
              )
              Spacer()
              Text("24h")
                .font(.ui(.footnote).monospacedDigit())
                .foregroundStyle(NativePalette.textTertiary)
            }

            Chart {
              ForEach(buckets, id: \.hour) { bucket in
                let isHovered = hoveredHour == bucket.hour
                BarMark(
                  x: .value("Hour", bucket.hour),
                  y: .value("Value", chartMetricValue(for: bucket)),
                  width: .fixed(7.5)
                )
                .foregroundStyle(
                  hoveredHour == nil || isHovered
                    ? NativePalette.chartPrimary
                    : NativePalette.chartPrimary.opacity(0.32)
                )
                .cornerRadius(2)
              }

              if let h = hoveredHour,
                let bucket = buckets.first(where: { $0.hour == h })
              {
                RuleMark(x: .value("Hovered", h))
                  .foregroundStyle(NativePalette.borderStrong)
                  .lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 2]))
                  .annotation(
                    position: .top,
                    spacing: 4,
                    overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))
                  ) {
                    chartTooltipCard(for: bucket)
                  }
              }
            }
            .chartXScale(domain: -0.5...23.5)
            .chartYScale(domain: 0...(maxVal > 0 ? maxVal * 1.18 : 1))
            .chartXAxis {
              AxisMarks(values: [0, 4, 8, 12, 16, 20]) { value in
                AxisValueLabel {
                  if let h = value.as(Int.self) {
                    Text(String(format: "%02d:00", h))
                      .font(.ui(.footnote).monospacedDigit())
                      .foregroundStyle(NativePalette.textTertiary)
                  }
                }
              }
            }
            .chartYAxis {
              AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [2, 2]))
                  .foregroundStyle(NativePalette.border)
                AxisValueLabel {
                  if let v = value.as(Double.self) {
                    Text(formatChartAxisValue(v))
                      .font(.ui(.footnote).monospacedDigit())
                      .foregroundStyle(NativePalette.textTertiary)
                  }
                }
              }
            }
            .chartOverlay { proxy in
              GeometryReader { geo in
                Rectangle()
                  .fill(.clear)
                  .contentShape(Rectangle())
                  .onContinuousHover { phase in
                    switch phase {
                    case .active(let location):
                      guard let plotFrame = proxy.plotFrame else { return }
                      let plotRect = geo[plotFrame]
                      let relX = location.x - plotRect.origin.x
                      if relX >= 0, relX <= plotRect.width,
                        let rawHour: Double = proxy.value(atX: relX)
                      {
                        let idx = Int(rawHour.rounded())
                        hoveredHour = (0..<24).contains(idx) ? idx : nil
                      } else {
                        hoveredHour = nil
                      }
                    case .ended:
                      hoveredHour = nil
                    }
                  }
              }
            }
            .frame(height: 112)

            if let topModel {
              VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                  RoundedRectangle(cornerRadius: NativeMetrics.barRadius)
                    .fill(NativePalette.chartPrimary)
                    .frame(width: 7, height: 7)
                  Text(topModel.name)
                    .font(.ui(.subheadline, mono: true))
                    .foregroundStyle(NativePalette.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                  Spacer()
                  Text(
                    chartMetric == .cost
                      ? formatCost(totals?.estimatedCostUSD ?? 0)
                      : (chartMetric == .requests
                        ? "\(model.monitorData?.modelHealth.assistantTurns ?? topModel.count)"
                        : formatTokens(totals?.totalTokens ?? 0))
                  )
                  .font(.ui(.subheadline, .semibold).monospacedDigit())
                  .foregroundStyle(NativePalette.textPrimary)
                }
                RoundedRectangle(cornerRadius: NativeMetrics.barRadius)
                  .fill(NativePalette.chartPrimary)
                  .frame(height: 3)
              }
            }
          }
          .padding(.horizontal, 12)
          .padding(.vertical, 8)
        }
      }

      private func chartTooltipCard(for bucket: MonitorHourlyBucket) -> some View {
        let primaryLabel: String
        let primaryValue: String
        let secondarySummary: String
        switch chartMetric {
        case .tokens:
          primaryLabel = "Token"
          primaryValue = formatTokens(bucket.tokens)
          secondarySummary = model.L(
            "\(formatCost(bucket.costUSD)) · \(bucket.requests) 次",
            "\(formatCost(bucket.costUSD)) · \(bucket.requests) reqs"
          )
        case .cost:
          primaryLabel = model.L("费用", "Cost")
          primaryValue = formatCost(bucket.costUSD)
          secondarySummary = model.L(
            "\(formatTokens(bucket.tokens)) · \(bucket.requests) 次",
            "\(formatTokens(bucket.tokens)) · \(bucket.requests) reqs"
          )
        case .requests:
          primaryLabel = model.L("请求", "Requests")
          primaryValue = "\(bucket.requests)"
          secondarySummary = "\(formatTokens(bucket.tokens)) · \(formatCost(bucket.costUSD))"
        }

        return VStack(alignment: .leading, spacing: 6) {
          Text(String(format: "%02d:00 - %02d:59", bucket.hour, bucket.hour))
            .font(.ui(.footnote, .semibold).monospacedDigit())
            .foregroundStyle(NativePalette.textPrimary)

          HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: NativeMetrics.barRadius)
              .fill(NativePalette.chartPrimary)
              .frame(width: 6, height: 6)
            Text(primaryLabel)
              .font(.ui(.footnote))
              .foregroundStyle(NativePalette.textSecondary)
            Spacer(minLength: 12)
            Text(primaryValue)
              .font(.ui(.footnote, .semibold).monospacedDigit())
              .foregroundStyle(NativePalette.textPrimary)
          }

          NativeDivider()

          HStack(spacing: 6) {
            Text(model.L("合计", "Total"))
              .font(.ui(.footnote))
              .foregroundStyle(NativePalette.textTertiary)
            Spacer(minLength: 8)
            Text(secondarySummary)
              .font(.ui(.footnote).monospacedDigit())
              .foregroundStyle(NativePalette.textSecondary)
          }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 8)
        .frame(minWidth: 156)
        .background(
          NativePalette.surface,
          in: RoundedRectangle(cornerRadius: NativeMetrics.cardRadius)
        )
        .overlay(
          RoundedRectangle(cornerRadius: NativeMetrics.cardRadius)
            .strokeBorder(NativePalette.borderStrong, lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.10), radius: 6, y: 2)
      }

    #endif

    @ViewBuilder
    private var workspacesTabContent: some View {
      if !runningVMs.isEmpty {
        runningSandboxesSection
      }
      workspacesQuickLaunchSection
    }

    private func workspaceDisplayName(for wsPath: String, fallback: String) -> String {
      let norm = URL(fileURLWithPath: wsPath).standardizedFileURL.path
      if let match = model.workspaces?.workspaces.first(where: {
        URL(fileURLWithPath: $0.path).standardizedFileURL.path == norm
      }), !match.name.isEmpty {
        return match.name
      }
      return fallback
    }

    private var runningSandboxesSection: some View {
      VStack(alignment: .leading, spacing: 6) {
        HStack {
          Text(model.L("会话", "Sessions"))
            .font(.ui(.footnote, .semibold))
            .foregroundStyle(NativePalette.textSecondary)
          Spacer()
          Button(model.L("查看", "View")) {
            onOpenMainWindow(.sandboxes)
          }
          .buttonStyle(.plain)
          .font(.ui(.footnote, .medium))
          .foregroundStyle(NativePalette.accent)
        }

        popoverCard {
          VStack(spacing: 0) {
            ForEach(Array(runningVMs.enumerated()), id: \.element.sessionId) { idx, vm in
              if idx > 0 { NativeDivider().padding(.leading, Self.rowTextInset) }
              HStack(spacing: 8) {
                ZStack(alignment: .bottomTrailing) {
                  AgentBrandBadge(agentId: vm.primaryAgent, size: 24)
                  NativeStatusDot(
                    color: vm.staleReason != nil ? NativePalette.warning : NativePalette.success
                  )
                  .background(
                    Circle()
                      .fill(NativePalette.surface)
                      .frame(width: 9, height: 9)
                  )
                  .offset(x: 2, y: 2)
                }

                VStack(alignment: .leading, spacing: 2) {
                  Text(workspaceDisplayName(for: vm.workspacePath, fallback: vm.workspaceName))
                    .font(.ui(.callout, .semibold))
                    .foregroundStyle(NativePalette.textPrimary)
                    .lineLimit(1)
                  Text(compactVMMeta(vm))
                    .font(.ui(.footnote).monospacedDigit())
                    .foregroundStyle(NativePalette.textSecondary)
                    .lineLimit(1)
                }

                Spacer(minLength: 4)

                Button("Shell") {
                  onLaunchWorkspace(vm.workspacePath, "sh", nil)
                }
                .buttonStyle(NativeSecondaryButtonStyle(compact: true))
                .fixedSize(horizontal: true, vertical: false)

                Button(model.L("停止", "Stop")) {
                  model.stopVM(sessionId: vm.sessionId)
                }
                .buttonStyle(NativeDestructiveButtonStyle(compact: true))
                .fixedSize(horizontal: true, vertical: false)
                .disabled(model.stoppingSessionIDs.contains(vm.sessionId))
              }
              .padding(.horizontal, 12)
              .padding(.vertical, 8)
            }
          }
        }
      }
    }

    private var workspacesQuickLaunchSection: some View {
      VStack(alignment: .leading, spacing: 6) {
        HStack {
          Text(model.L("项目", "Projects"))
            .font(.ui(.footnote, .semibold))
            .foregroundStyle(NativePalette.textSecondary)
          Spacer()
          Button {
            onPickWorkspace()
          } label: {
            HStack(spacing: 4) {
              PhosphorIcon(.plus, size: .xs)
              Text(model.L("添加", "Add"))
                .font(.ui(.footnote, .medium))
            }
            .foregroundStyle(NativePalette.accent)
          }
          .buttonStyle(.plain)
        }

        popoverCard {
          VStack(spacing: 0) {
            if workspaceSummaries.isEmpty {
              VStack(spacing: 8) {
                Text(model.L("还没有项目", "No projects yet"))
                  .font(.ui(.subheadline))
                  .foregroundStyle(NativePalette.textSecondary)
                Button(model.L("添加项目…", "Add Project…")) {
                  onPickWorkspace()
                }
                .buttonStyle(NativePrimaryButtonStyle(compact: true))
              }
              .frame(maxWidth: .infinity)
              .padding(.vertical, 16)
            } else {
              ForEach(Array(workspaceSummaries.enumerated()), id: \.element.path) { idx, ws in
                if idx > 0 { NativeDivider().padding(.leading, Self.rowTextInset) }
                popoverWorkspaceRow(ws)
              }
            }
          }
        }
      }
    }

    private func popoverWorkspaceRow(_ ws: WorkspaceSummary) -> some View {
      let normPath = URL(fileURLWithPath: ws.path).standardizedFileURL.path
      let isRunning = model.runningWorkspaceSet.contains(normPath) || model.runningWorkspaceSet.contains(ws.path)
      let defaultAgent = ws.defaultAgent

      return HStack(spacing: 8) {
        ZStack(alignment: .bottomTrailing) {
          WorkspaceIconBadge(icon: ws.icon, colorToken: ws.iconColor, size: 24)
          if isRunning {
            NativeStatusDot(color: NativePalette.success)
              .background(
                Circle()
                  .fill(NativePalette.surface)
                  .frame(width: 9, height: 9)
              )
              .offset(x: 2, y: 2)
          }
        }

        VStack(alignment: .leading, spacing: 2) {
          HStack(spacing: 6) {
            Text(ws.name)
              .font(.ui(.callout, .medium))
              .foregroundStyle(NativePalette.textPrimary)
              .lineLimit(1)
            let isLocal = model.projectCache[ws.path]?.settings.agent?.executionMode == .local
            NativeBadge(
              text: isLocal ? model.L("本地", "Local") : "VM",
              color: isLocal ? NativePalette.accent : NativePalette.info
            )
          }
          Text(model.shortenPath(ws.path))
            .font(.ui(.footnote, mono: true))
            .foregroundStyle(NativePalette.textTertiary)
            .lineLimit(1)
            .truncationMode(.middle)
        }

        Spacer(minLength: 4)

        NativeMenuButton(compact: true, preferSystemMenu: true) {
          var entries: [NativeMenuEntry] = model.orderedAgents.map { agent in
            .item(
              agent.name,
              checked: agent.id == defaultAgent,
              image: AgentBrandIcon.nsImage(for: agent.id, size: 14)
            ) {
              onLaunchWorkspace(ws.path, "run", agent.id)
            }
          }
          entries.append(.divider)
          entries.append(
            .item(
              model.L("终端", "Shell"),
              systemImage: "apple.terminal"
            ) {
              onLaunchWorkspace(ws.path, "sh", nil)
            }
          )
          return entries
        } label: {
          HStack(spacing: 4) {
            AgentBrandBadge(agentId: defaultAgent, size: 14)
            PhosphorIcon(.caretDown, size: .xs)
              .foregroundStyle(NativePalette.iconMuted)
          }
        }

        Button(isRunning ? model.L("打开", "Open") : model.L("启动", "Start")) {
          onLaunchWorkspace(ws.path, "run", defaultAgent)
        }
        .buttonStyle(NativePrimaryButtonStyle(compact: true))
        .fixedSize(horizontal: true, vertical: false)
      }
      .padding(.horizontal, 12)
      .padding(.vertical, 8)
    }

    @ViewBuilder
    private var routingTabContent: some View {
      popoverLiveRoutingStageCard
      popoverLiveFlowListCard
    }

    private var popoverLiveRoutingStageCard: some View {
      let snap = model.liveFlowSnapshot
      let visibleSources = Array(snap.sources.prefix(3))
      let visibleTargets = Array(snap.targets.prefix(4))
      let focused = snap.focusedRecord

      let statusColor: Color = {
        if !model.liveFlowSocketReady { return NativePalette.textTertiary }
        if model.liveFlowPaused { return NativePalette.warning }
        if snap.activeCount > 0 { return NativePalette.success }
        return NativePalette.accent
      }()

      let statusText: String = {
        if !model.liveFlowSocketReady { return model.L("连接中", "Connecting") }
        if model.liveFlowPaused { return model.L("已暂停", "Paused") }
        if snap.activeCount > 0 { return model.L("进行中 \(snap.activeCount)", "\(snap.activeCount) active") }
        return model.L("等待请求", "Waiting")
      }()

      return popoverCard {
        VStack(alignment: .leading, spacing: 8) {
          HStack(spacing: 6) {
            HStack(spacing: 4) {
              NativeStatusDot(color: statusColor)
              Text(statusText)
                .font(.ui(.subheadline, .semibold).monospacedDigit())
                .foregroundStyle(NativePalette.textPrimary)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(
              NativePalette.surfaceSubtle,
              in: RoundedRectangle(cornerRadius: NativeMetrics.badgeRadius)
            )

            Spacer(minLength: 4)

            Button {
              NativeMotion.run(NativeMotion.selection, reduceMotion: reduceMotion) {
                model.toggleLiveFlowPause()
              }
            } label: {
              PhosphorIcon(model.liveFlowPaused ? .play : .pause, size: .sm)
            }
            .buttonStyle(NativeIconButtonStyle(isActive: model.liveFlowPaused, bordered: true, compact: true))
            .help(model.liveFlowPaused ? model.L("继续", "Resume") : model.L("暂停", "Pause"))

            Button {
              NativeMotion.run(NativeMotion.selection, reduceMotion: reduceMotion) {
                model.liveFlowPrivacyMask.toggle()
              }
            } label: {
              PhosphorIcon(model.liveFlowPrivacyMask ? .eyeSlash : .eye, size: .sm)
            }
            .buttonStyle(NativeIconButtonStyle(isActive: model.liveFlowPrivacyMask, bordered: true, compact: true))
            .help(model.L("隐藏域名和路径", "Hide domains and paths"))

          }

          HStack(spacing: 4) {
            NativePillPicker(
              selection: Binding(
                get: { model.liveFlowChannelFilter },
                set: { model.setLiveFlowChannelFilter($0) }
              ),
              options: [
                .init(value: .all, title: model.L("全部", "All")),
                .init(value: .networkAndDNS, title: model.L("网络", "Network")),
                .init(value: .mcp, title: "MCP"),
                .init(value: .hostBridge, title: model.L("本机", "Mac")),
              ]
            )
            Spacer()
          }

          HStack(alignment: .center, spacing: 0) {
            VStack(spacing: 6) {
              if visibleSources.isEmpty {
                popoverMiniEmptyNode(model.L("没有运行中会话", "No active session"))
              } else {
                ForEach(visibleSources) { src in
                  popoverMiniSourceNode(src, isFocused: focused?.sourceKey == src.id)
                }
              }
            }
            .frame(width: 90)

            Spacer(minLength: 16)

            VStack(spacing: 4) {
              Text("ac")
                .font(.ui(.footnote, .bold, mono: true))
                .foregroundStyle(snap.activeCount > 0 ? NativePalette.onAccent : NativePalette.textPrimary)
                .frame(width: 22, height: 22)
                .background(
                  RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
                    .fill(snap.activeCount > 0 ? NativePalette.accentSolid : NativePalette.surface)
                )
                .overlay(
                  RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
                    .strokeBorder(snap.activeCount > 0 ? Color.clear : NativePalette.borderStrong, lineWidth: 1)
                )
              Text(snap.activeCount > 0 ? "\(snap.activeCount)" : "Hub")
                .font(.ui(.footnote, .semibold).monospacedDigit())
                .foregroundStyle(snap.activeCount > 0 ? NativePalette.accent : NativePalette.textTertiary)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 8)
            .frame(width: 44)
            .background(
              NativePalette.surface,
              in: RoundedRectangle(cornerRadius: NativeMetrics.cardRadius)
            )
            .overlay(
              RoundedRectangle(cornerRadius: NativeMetrics.cardRadius)
                .strokeBorder(
                  snap.activeCount > 0 ? NativePalette.accent.opacity(0.45) : NativePalette.border,
                  lineWidth: snap.activeCount > 0 ? 1.0 : 0.75
                )
            )
            .anchorPreference(key: LiveRoutingAnchorKey.self, value: .bounds) { ["live-hub": $0] }

            Spacer(minLength: 16)

            VStack(spacing: 6) {
              if visibleTargets.isEmpty {
                popoverMiniEmptyNode(model.L("没有请求", "No requests"))
              } else {
                ForEach(visibleTargets) { target in
                  popoverMiniTargetNode(target, isFocused: focused?.targetKey == target.id)
                }
              }
            }
            .frame(width: 108)
          }
          .padding(.vertical, 8)
          .padding(.horizontal, 6)
          .frame(minHeight: 116)
          .background(
            NativePalette.canvas.opacity(0.75),
            in: RoundedRectangle(cornerRadius: NativeMetrics.cardRadius)
          )
          .overlay(
            RoundedRectangle(cornerRadius: NativeMetrics.cardRadius)
              .strokeBorder(NativePalette.border, lineWidth: 1)
          )
          .overlayPreferenceValue(LiveRoutingAnchorKey.self) { anchors in
            LiveRoutingParticleCanvas(
              anchors: anchors,
              snapshot: snap,
              pinnedID: model.pinnedLiveFlowID,
              reduceMotion: reduceMotion,
              isPaused: model.liveFlowPaused,
              isReplaying: model.isLiveReplaying,
              compact: true
            )
          }

          if !snap.caption.isEmpty {
            Text(
              model.liveFlowPrivacyMask ? LiveFlowPrivacyMask.maskText(snap.caption) : snap.caption
            )
            .font(.ui(.subheadline))
            .foregroundStyle(NativePalette.textSecondary)
            .lineLimit(1)
            .truncationMode(.middle)
          }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
      }
    }

    private var popoverLiveFlowListCard: some View {
      let recent = Array(model.liveFlowSnapshot.records.prefix(8))

      return popoverCard {
        VStack(alignment: .leading, spacing: 0) {
          HStack(spacing: 6) {
            Text(model.L("最近请求", "Recent"))
              .font(.ui(.subheadline, .semibold))
              .foregroundStyle(NativePalette.textPrimary)
            if !recent.isEmpty {
              Text("\(model.liveFlowSnapshot.records.count)")
                .font(.ui(.footnote, .medium).monospacedDigit())
                .foregroundStyle(NativePalette.textTertiary)
            }
            Spacer()
            if !recent.isEmpty {
              Button {
                model.clearLiveFlows()
              } label: {
                Text(model.L("清空", "Clear"))
                  .font(.ui(.footnote, .medium))
                  .foregroundStyle(NativePalette.textTertiary)
              }
              .buttonStyle(.plain)
              .focusEffectDisabled()
            }
            Button {
              model.routingTab = .live
              onOpenMainWindow(.routing)
            } label: {
              Text(model.L("查看全部", "View All"))
                .font(.ui(.subheadline, .medium))
                .foregroundStyle(NativePalette.accent)
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()
          }
          .padding(.horizontal, 12)
          .padding(.vertical, 8)

          NativeDivider()

          if recent.isEmpty {
            HStack(spacing: 6) {
              PhosphorIcon(.pulse, size: .sm)
                .foregroundStyle(NativePalette.textTertiary)
              Text(model.L("还没有请求", "No requests yet"))
                .font(.ui(.subheadline))
                .foregroundStyle(NativePalette.textTertiary)
              Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 12)
          } else {
            ForEach(Array(recent.enumerated()), id: \.element.id) { idx, rec in
              if idx > 0 { NativeDivider().padding(.leading, 12) }
              popoverLiveFlowRow(rec)
            }
          }
        }
      }
    }

    private func popoverLiveFlowRow(_ rec: LiveFlowRecord) -> some View {
      let isPinned = model.pinnedLiveFlowID == rec.id
      let pColor = popoverPhaseColor(rec.phase)
      let rawTarget = rec.title.isEmpty ? rec.targetLabel : rec.title
      let displayTarget = model.liveFlowPrivacyMask
        ? LiveFlowPrivacyMask.maskText(LiveFlowPrivacyMask.maskDomain(rawTarget))
        : rawTarget

      let trailingMetric: String = {
        if let err = rec.errorMessage, !err.isEmpty, rec.isFailedOrBlocked {
          return rec.phase == .blocked ? model.L("拦截", "Blocked") : model.L("失败", "Failed")
        }
        if rec.cacheHit { return "0ms" }
        if let dur = rec.durationMs { return "\(dur)ms" }
        if let ttft = rec.ttftMs { return "\(ttft)ms" }
        if rec.bytesDown > 0 { return "↓\(formatCompactBytes(Int(rec.bytesDown)))" }
        return rec.phase == .responding ? model.L("接收", "Receiving") : model.L("发送", "Sending")
      }()

      return VStack(alignment: .leading, spacing: 6) {
        Button {
          NativeMotion.run(NativeMotion.selection, reduceMotion: reduceMotion) {
            model.pinnedLiveFlowID = isPinned ? nil : rec.id
            model.syncLiveFlowSnapshot()
          }
        } label: {
          HStack(spacing: 6) {
            NativeStatusDot(color: pColor)

            Text(popoverChannelShortLabel(rec.channel))
              .font(.ui(.footnote, .semibold).monospacedDigit())
              .foregroundStyle(NativePalette.textSecondary)
              .frame(width: 34)
              .padding(.vertical, 2)
              .background(
                NativePalette.surfaceSubtle,
                in: RoundedRectangle(cornerRadius: NativeMetrics.badgeRadius)
              )
              .overlay(
                RoundedRectangle(cornerRadius: NativeMetrics.badgeRadius)
                  .strokeBorder(NativePalette.border, lineWidth: 1)
              )

            VStack(alignment: .leading, spacing: 1) {
              Text(displayTarget)
                .font(.ui(.subheadline, .medium, mono: true))
                .foregroundStyle(NativePalette.textPrimary)
                .lineLimit(1)
                .truncationMode(.middle)
              HStack(spacing: 4) {
                Text(rec.sourceLabel)
                  .font(.ui(.footnote))
                  .foregroundStyle(NativePalette.textTertiary)
                  .lineLimit(1)
                if rec.cacheHit {
                  Text("Cache")
                    .font(.ui(.footnote, .semibold))
                    .foregroundStyle(NativePalette.success)
                } else if rec.totalRewrites > 0 {
                  Text("NAT ×\(rec.totalRewrites)")
                    .font(.ui(.footnote, .semibold).monospacedDigit())
                    .foregroundStyle(NativePalette.accent)
                } else if let hop = rec.hops.last, !hop.label.isEmpty {
                  Text("→ \(hop.label)")
                    .font(.ui(.footnote))
                    .foregroundStyle(NativePalette.textTertiary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                }
              }
            }

            Spacer(minLength: 4)

            Text(trailingMetric)
              .font(.ui(.footnote, .semibold).monospacedDigit())
              .foregroundStyle(rec.isFailedOrBlocked ? NativePalette.danger : NativePalette.textSecondary)
              .lineLimit(1)
              .fixedSize(horizontal: true, vertical: false)
          }
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()

        if isPinned {
          VStack(alignment: .leading, spacing: 6) {
            ScrollView(.horizontal, showsIndicators: false) {
              HStack(spacing: 4) {
                popoverMiniHopChip(rec.sourceLabel, tint: NativePalette.accent)
                PhosphorIcon(.arrowRight, size: .xs)
                  .foregroundStyle(NativePalette.textTertiary)
                popoverMiniHopChip("Hub", tint: NativePalette.textSecondary)
                ForEach(rec.hops, id: \.id) { hop in
                  PhosphorIcon(.arrowRight, size: .xs)
                    .foregroundStyle(NativePalette.textTertiary)
                  popoverMiniHopChip(
                    model.liveFlowPrivacyMask ? LiveFlowPrivacyMask.maskText(hop.label) : hop.label,
                    tint: hop.role == "cache" ? NativePalette.success : NativePalette.textPrimary
                  )
                }
                if rec.phase == .responding || rec.phase == .done {
                  PhosphorIcon(.arrowLeft, size: .xs)
                    .foregroundStyle(NativePalette.success)
                  popoverMiniHopChip(model.L("返回", "Return"), tint: NativePalette.success)
                }
              }
            }

            if rec.channel == .hostBridge {
              let rawCmd = rec.hostDisplayCommand
              let displayCmd = model.liveFlowPrivacyMask ? LiveFlowPrivacyMask.maskText(rawCmd) : rawCmd
              HStack(alignment: .top, spacing: 6) {
                Text(displayCmd)
                  .font(.ui(.footnote, mono: true))
                  .foregroundStyle(NativePalette.textPrimary)
                  .lineLimit(2)
                  .truncationMode(.tail)
                  .textSelection(.enabled)
                  .frame(maxWidth: .infinity, alignment: .leading)
                Button {
                  model.copyText(displayCmd, toastMessage: model.L("已复制", "Copied"))
                } label: {
                  PhosphorIcon(.copy, size: .xs)
                    .foregroundStyle(NativePalette.textTertiary)
                    .frame(width: 18, height: 18)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
                .help(model.L("复制", "Copy"))
              }
              .padding(.horizontal, 8)
              .padding(.vertical, 6)
              .background(
                NativePalette.surfaceCode,
                in: RoundedRectangle(cornerRadius: NativeMetrics.badgeRadius)
              )
            }

            HStack(spacing: 8) {
              if rec.bytesUp > 0 || rec.bytesDown > 0 {
                Text("↑\(formatCompactBytes(Int(rec.bytesUp)))  ↓\(formatCompactBytes(Int(rec.bytesDown)))")
                  .font(.ui(.footnote).monospacedDigit())
                  .foregroundStyle(NativePalette.textTertiary)
              }
              if let code = rec.statusCode {
                Text(rec.channel == .hostBridge ? "Exit \(code)" : "HTTP \(code)")
                  .font(.ui(.footnote, .medium).monospacedDigit())
                  .foregroundStyle(rec.isFailedOrBlocked ? NativePalette.danger : NativePalette.textSecondary)
              }
              Spacer()
              if !rec.isActive {
                Button {
                  model.routingTab = .live
                  onOpenMainWindow(.routing)
                  model.startLiveReplay(from: rec)
                } label: {
                  HStack(spacing: 4) {
                    PhosphorIcon(.arrowCounterClockwise, size: .xs)
                    Text(model.L("回放", "Replay"))
                      .font(.ui(.footnote, .semibold))
                  }
                  .foregroundStyle(NativePalette.accent)
                  .padding(.horizontal, 8)
                  .padding(.vertical, 2)
                  .background(
                    NativePalette.accentSubtle,
                    in: RoundedRectangle(cornerRadius: NativeMetrics.badgeRadius)
                  )
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
              }
            }
          }
          .padding(.leading, 12)
          .padding(.top, 2)
          .transition(NativeMotion.disclosureTransition(reduceMotion: reduceMotion))
        }
      }
      .padding(.horizontal, 12)
      .padding(.vertical, 8)
      .background(isPinned ? NativePalette.accentSubtle.opacity(0.55) : Color.clear)
      .clipped()
    }

    private func popoverMiniSourceNode(_ src: LiveFlowSourceNode, isFocused: Bool) -> some View {
      let dotColor: Color = src.activeCount > 0
        ? NativePalette.accent
        : (src.isRunningVM ? NativePalette.success : NativePalette.textTertiary.opacity(0.45))
      return HStack(spacing: 6) {
        NativeStatusDot(color: dotColor)
        Text(src.label)
          .font(.ui(.footnote, isFocused ? .semibold : .medium))
          .foregroundStyle(NativePalette.textPrimary)
          .lineLimit(1)
          .truncationMode(.tail)
        Spacer(minLength: 0)
      }
      .padding(.horizontal, 6)
      .padding(.vertical, 6)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(
        NativePalette.surface,
        in: RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
      )
      .overlay(
        RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
          .strokeBorder(
            isFocused ? NativePalette.accent.opacity(0.45) : NativePalette.border,
            lineWidth: isFocused ? 1.0 : 0.75
          )
      )
      .anchorPreference(key: LiveRoutingAnchorKey.self, value: .bounds) { [src.id: $0] }
    }

    private func popoverMiniTargetNode(_ target: LiveFlowTargetNode, isFocused: Bool) -> some View {
      let displayLabel = model.liveFlowPrivacyMask
        ? LiveFlowPrivacyMask.maskDomain(target.label)
        : target.label
      let dotColor: Color = {
        if target.lastErrorAt.map({ Date().timeIntervalSince($0) < 3.5 }) == true {
          return NativePalette.danger
        }
        if target.activeCount > 0 { return NativePalette.accent }
        if target.cacheHits > 0 && target.channel == .dns { return NativePalette.success }
        return NativePalette.textTertiary.opacity(0.4)
      }()
      return HStack(spacing: 4) {
        NativeStatusDot(color: dotColor)
        Text(displayLabel)
          .font(.ui(.footnote, isFocused ? .semibold : .medium, mono: true))
          .foregroundStyle(NativePalette.textPrimary)
          .lineLimit(1)
          .truncationMode(.middle)
        Spacer(minLength: 0)
      }
      .padding(.horizontal, 6)
      .padding(.vertical, 4)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(
        NativePalette.surface,
        in: RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
      )
      .overlay(
        RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
          .strokeBorder(
            isFocused ? NativePalette.accent.opacity(0.45) : NativePalette.border,
            lineWidth: isFocused ? 1.0 : 0.75
          )
      )
      .anchorPreference(key: LiveRoutingAnchorKey.self, value: .bounds) { [target.id: $0] }
    }

    private func popoverMiniEmptyNode(_ label: String) -> some View {
      Text(label)
        .font(.ui(.footnote))
        .foregroundStyle(NativePalette.textTertiary)
        .padding(.horizontal, 6)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity)
        .background(
          NativePalette.surface.opacity(0.6),
          in: RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
        )
        .overlay(
          RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
            .strokeBorder(NativePalette.border, style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
        )
    }

    private func popoverMiniHopChip(_ text: String, tint: Color) -> some View {
      Text(text)
        .font(.ui(.footnote, .medium).monospacedDigit())
        .foregroundStyle(tint)
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(
          tint.opacity(0.11),
          in: RoundedRectangle(cornerRadius: NativeMetrics.badgeRadius)
        )
    }

    private func popoverChannelShortLabel(_ channel: LiveFlowChannel) -> String {
      switch channel {
      case .network: return "NET"
      case .dns: return "DNS"
      case .mcp: return "MCP"
      case .hostBridge: return "HOST"
      }
    }

    private func popoverPhaseColor(_ phase: LiveFlowPhase) -> Color {
      switch phase {
      case .started, .forwarding: return NativePalette.accent
      case .responding, .done: return NativePalette.success
      case .blocked, .failed: return NativePalette.danger
      }
    }

    private struct MergedDomainStat: Identifiable {
      let host: String
      let count: Int
      let bytes: Int
      var id: String { host }
    }

    private var mergedTopDomains: [MergedDomainStat] {
      var byHost: [String: (count: Int, bytes: Int)] = [:]
      for d in model.monitorData?.domains ?? [] {
        let key = d.host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { continue }
        var acc = byHost[key] ?? (0, 0)
        acc.count += d.count
        acc.bytes += d.totalBytes
        byHost[key] = acc
      }
      return byHost.map { MergedDomainStat(host: $0.key, count: $0.value.count, bytes: $0.value.bytes) }
        .sorted { lhs, rhs in
          if networkMetric == .bytes && lhs.bytes != rhs.bytes {
            return lhs.bytes > rhs.bytes
          }
          return lhs.count > rhs.count
        }
    }

    @ViewBuilder
    private var networkTabContent: some View {
      let proxyOn = model.proxyStatus?.enabled == true
      let hasNodes = !(model.proxyStatus?.nodes.isEmpty ?? true)

      popoverCard {
        HStack(spacing: 8) {
          NativeStatusDot(
            color: proxyOn ? NativePalette.success : NativePalette.textTertiary
          )

          VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
              Text(model.L("防封网络", "Network Shield"))
                .font(.ui(.body, .semibold))
                .foregroundStyle(NativePalette.textPrimary)
              if let cc = proxyCountryCode {
                NativeBadge(text: cc, color: proxyOn ? NativePalette.accent : NativePalette.textSecondary)
              }
            }
            if proxyOn, let node = model.proxyStatus?.selectedNode, !node.isEmpty {
              let landing = model.proxyStatus?.landingProxy ?? ""
              Text(landing.isEmpty ? node : "\(node) → \(landing)")
                .font(.ui(.subheadline).monospacedDigit())
                .foregroundStyle(NativePalette.textSecondary)
                .lineLimit(1)
            } else {
              Text(
                hasNodes
                  ? model.L("已关闭 · 直连", "Off · Direct")
                  : model.L("还没有节点", "No nodes yet")
              )
              .font(.ui(.subheadline))
              .foregroundStyle(NativePalette.textSecondary)
            }
          }

          Spacer(minLength: 6)

          Button(model.L("设置", "Set Up")) {
            onOpenMainWindow(.proxy)
          }
          .buttonStyle(NativeSecondaryButtonStyle(compact: true))
          .fixedSize(horizontal: true, vertical: false)

          if hasNodes {
            Toggle(
              "",
              isOn: Binding(
                get: { proxyOn },
                set: { model.updateProxy(enabled: $0) }
              )
            )
            .labelsHidden()
            .nativeSwitchStyle()
          }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
      }

      #if canImport(Charts)
        networkChartCard
      #endif
    }

    #if canImport(Charts)
      private func networkMetricValue(for bucket: MonitorHourlyBucket) -> Double {
        switch networkMetric {
        case .requests: return Double(bucket.networkRequests)
        case .bytes: return Double(bucket.networkBytes)
        }
      }

      private func formatNetworkAxisValue(_ raw: Double) -> String {
        switch networkMetric {
        case .requests:
          return String(format: "%.0f", raw)
        case .bytes:
          if raw <= 0 { return "0" }
          if raw >= 1_048_576 { return String(format: "%.0fM", raw / 1_048_576) }
          if raw >= 1_024 { return String(format: "%.0fK", raw / 1_024) }
          return String(format: "%.0fB", raw)
        }
      }

      private var networkChartCard: some View {
        let buckets = model.monitorData?.hourlyUsage ?? (0..<24).map {
          MonitorHourlyBucket(
            hour: $0,
            tokens: 0,
            costUSD: 0,
            requests: 0,
            networkRequests: 0,
            networkBytes: 0,
            skillCalls: 0,
            mcpCalls: 0
          )
        }
        let maxVal = buckets.map(networkMetricValue).max() ?? 0
        let totalReqs = buckets.reduce(0) { $0 + $1.networkRequests }
        let totalBytes = buckets.reduce(0) { $0 + $1.networkBytes }
        let topDomains = Array(mergedTopDomains.prefix(3))
        let maxDomainMetric = Double(
          topDomains.map { networkMetric == .bytes ? $0.bytes : $0.count }.max() ?? 1
        )

        return popoverCard {
          VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 4) {
              NativePillPicker(
                selection: $networkMetric,
                options: [
                  .init(value: .requests, title: model.L("请求", "Reqs")),
                  .init(value: .bytes, title: model.L("流量", "Traffic")),
                ]
              )
              Spacer()
              Text(
                networkMetric == .bytes
                  ? formatCompactBytes(totalBytes)
                  : model.L("\(totalReqs) 次", "\(totalReqs) reqs")
              )
              .font(.ui(.footnote).monospacedDigit())
              .foregroundStyle(NativePalette.textTertiary)
            }

            Chart {
              ForEach(buckets, id: \.hour) { bucket in
                let isHovered = hoveredNetworkHour == bucket.hour
                BarMark(
                  x: .value("Hour", bucket.hour),
                  y: .value("Value", networkMetricValue(for: bucket)),
                  width: .fixed(7.5)
                )
                .foregroundStyle(
                  hoveredNetworkHour == nil || isHovered
                    ? NativePalette.chartPrimary
                    : NativePalette.chartPrimary.opacity(0.32)
                )
                .cornerRadius(2)
              }

              if let h = hoveredNetworkHour,
                let bucket = buckets.first(where: { $0.hour == h })
              {
                RuleMark(x: .value("Hovered", h))
                  .foregroundStyle(NativePalette.borderStrong)
                  .lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 2]))
                  .annotation(
                    position: .top,
                    spacing: 4,
                    overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))
                  ) {
                    networkTooltipCard(for: bucket)
                  }
              }
            }
            .chartXScale(domain: -0.5...23.5)
            .chartYScale(domain: 0...(maxVal > 0 ? maxVal * 1.18 : 1))
            .chartXAxis {
              AxisMarks(values: [0, 4, 8, 12, 16, 20]) { value in
                AxisValueLabel {
                  if let h = value.as(Int.self) {
                    Text(String(format: "%02d:00", h))
                      .font(.ui(.footnote).monospacedDigit())
                      .foregroundStyle(NativePalette.textTertiary)
                  }
                }
              }
            }
            .chartYAxis {
              AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [2, 2]))
                  .foregroundStyle(NativePalette.border)
                AxisValueLabel {
                  if let v = value.as(Double.self) {
                    Text(formatNetworkAxisValue(v))
                      .font(.ui(.footnote).monospacedDigit())
                      .foregroundStyle(NativePalette.textTertiary)
                  }
                }
              }
            }
            .chartOverlay { proxy in
              GeometryReader { geo in
                Rectangle()
                  .fill(.clear)
                  .contentShape(Rectangle())
                  .onContinuousHover { phase in
                    switch phase {
                    case .active(let location):
                      guard let plotFrame = proxy.plotFrame else { return }
                      let plotRect = geo[plotFrame]
                      let relX = location.x - plotRect.origin.x
                      if relX >= 0, relX <= plotRect.width,
                        let rawHour: Double = proxy.value(atX: relX)
                      {
                        let idx = Int(rawHour.rounded())
                        hoveredNetworkHour = (0..<24).contains(idx) ? idx : nil
                      } else {
                        hoveredNetworkHour = nil
                      }
                    case .ended:
                      hoveredNetworkHour = nil
                    }
                  }
              }
            }
            .frame(height: 102)

            if !topDomains.isEmpty {
              VStack(alignment: .leading, spacing: 6) {
                ForEach(topDomains) { dom in
                  let val = Double(networkMetric == .bytes ? dom.bytes : dom.count)
                  let ratio = max(0.04, min(1.0, maxDomainMetric > 0 ? val / maxDomainMetric : 0))
                  VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                      RoundedRectangle(cornerRadius: NativeMetrics.barRadius)
                        .fill(NativePalette.chartPrimary)
                        .frame(width: 6, height: 6)
                      Text(dom.host)
                        .font(.ui(.footnote, mono: true))
                        .foregroundStyle(NativePalette.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                      Spacer()
                      Text(
                        networkMetric == .bytes && dom.bytes > 0
                          ? formatCompactBytes(dom.bytes)
                          : "\(dom.count)"
                      )
                      .font(.ui(.footnote, .medium).monospacedDigit())
                      .foregroundStyle(NativePalette.textSecondary)
                    }
                    GeometryReader { barGeo in
                      ZStack(alignment: .leading) {
                        RoundedRectangle(cornerRadius: NativeMetrics.barRadius)
                          .fill(NativePalette.track)
                        RoundedRectangle(cornerRadius: NativeMetrics.barRadius)
                          .fill(NativePalette.chartPrimary.opacity(0.88))
                          .frame(width: max(4, barGeo.size.width * ratio))
                      }
                    }
                    .frame(height: 3)
                  }
                }
              }
            }
          }
          .padding(.horizontal, 12)
          .padding(.vertical, 8)
        }
      }

      private func networkTooltipCard(for bucket: MonitorHourlyBucket) -> some View {
        VStack(alignment: .leading, spacing: 6) {
          Text(String(format: "%02d:00 - %02d:59", bucket.hour, bucket.hour))
            .font(.ui(.footnote, .semibold).monospacedDigit())
            .foregroundStyle(NativePalette.textPrimary)

          HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: NativeMetrics.barRadius)
              .fill(NativePalette.chartPrimary)
              .frame(width: 6, height: 6)
            Text(networkMetric == .bytes ? model.L("流量", "Traffic") : model.L("请求", "Requests"))
              .font(.ui(.footnote))
              .foregroundStyle(NativePalette.textSecondary)
            Spacer(minLength: 12)
            Text(
              networkMetric == .bytes
                ? formatCompactBytes(bucket.networkBytes)
                : "\(bucket.networkRequests)"
            )
            .font(.ui(.footnote, .semibold).monospacedDigit())
            .foregroundStyle(NativePalette.textPrimary)
          }

          NativeDivider()

          HStack(spacing: 6) {
            Text(model.L("合计", "Total"))
              .font(.ui(.footnote))
              .foregroundStyle(NativePalette.textTertiary)
            Spacer(minLength: 8)
            Text(
              model.L(
                "\(bucket.networkRequests) 次 · \(formatCompactBytes(bucket.networkBytes))",
                "\(bucket.networkRequests) reqs · \(formatCompactBytes(bucket.networkBytes))"
              )
            )
            .font(.ui(.footnote).monospacedDigit())
            .foregroundStyle(NativePalette.textSecondary)
          }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 8)
        .frame(minWidth: 152)
        .background(
          NativePalette.surface,
          in: RoundedRectangle(cornerRadius: NativeMetrics.cardRadius)
        )
        .overlay(
          RoundedRectangle(cornerRadius: NativeMetrics.cardRadius)
            .strokeBorder(NativePalette.borderStrong, lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.10), radius: 6, y: 2)
      }

    #endif

    private var footerBar: some View {
      HStack(spacing: 8) {
        if let ver = model.overview?.version, !ver.isEmpty {
          let shortVer = ver.split(separator: "+").first.map(String.init) ?? ver
          Text(shortVer.hasPrefix("v") ? shortVer : "v\(shortVer)")
            .font(.ui(.footnote).monospacedDigit())
            .foregroundStyle(NativePalette.textTertiary)
            .lineLimit(1)
            .help(ver)
        }

        if !runningVMs.isEmpty {
          Button {
            onOpenMainWindow(.sandboxes)
          } label: {
            HStack(spacing: 4) {
              NativeStatusDot(color: NativePalette.success)
              Text(model.L("\(runningVMs.count) 个运行中", "\(runningVMs.count) running"))
                .font(.ui(.subheadline, .medium).monospacedDigit())
                .foregroundStyle(NativePalette.textSecondary)
            }
          }
          .buttonStyle(.plain)
          .focusEffectDisabled()
        }

        Spacer()

        Button(model.L("重启", "Restart"), action: onRestart)
          .buttonStyle(.plain)
          .font(.ui(.subheadline))
          .foregroundStyle(NativePalette.textSecondary)

        Button(model.L("退出", "Quit"), action: onQuit)
          .buttonStyle(.plain)
          .font(.ui(.subheadline))
          .foregroundStyle(NativePalette.textSecondary)
      }
    }

    private func metricCell(
      title: String,
      value: String,
      subtitle: String,
      accent: Color,
      action: @escaping () -> Void
    ) -> some View {
      Button(action: action) {
        VStack(alignment: .leading, spacing: 2) {
          Text(title)
            .font(.ui(.footnote))
            .foregroundStyle(NativePalette.textSecondary)
            .lineLimit(1)
          Text(value)
            .font(.ui(.heading, .semibold).monospacedDigit())
            .foregroundStyle(accent)
            .contentTransition(reduceMotion ? .identity : .numericText())
            .lineLimit(1)
            .minimumScaleFactor(0.8)
          Text(subtitle)
            .font(.ui(.footnote).monospacedDigit())
            .foregroundStyle(NativePalette.textTertiary)
            .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12)
        .contentShape(Rectangle())
      }
      .buttonStyle(NativeScalePressButtonStyle(scale: 0.97))
      .focusEffectDisabled()
    }

    private func popoverCard<Content: View>(@ViewBuilder content: () -> Content) -> some View {
      content()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
          NativePalette.surface,
          in: RoundedRectangle(cornerRadius: NativeMetrics.cardRadius)
        )
        .clipShape(RoundedRectangle(cornerRadius: NativeMetrics.cardRadius))
        .overlay(
          RoundedRectangle(cornerRadius: NativeMetrics.cardRadius)
            .strokeBorder(NativePalette.border, lineWidth: 1)
        )
    }

    private func compactVMMeta(_ vm: VMInstanceSnapshot) -> String {
      var parts: [String] = []
      if let mem = vm.memoryMB {
        parts.append("\(Int(mem.rounded()))MB")
      }
      if let cc = vm.exitCountryCode {
        parts.append(cc)
      }
      let s = vm.durationSeconds
      let dur = s < 60 ? "\(s)s" : (s < 3600 ? "\(s / 60)m" : "\(s / 3600)h")
      parts.append(dur)
      return parts.joined(separator: " · ")
    }

    private func formatTokens(_ count: Int) -> String {
      if count >= 1_000_000 {
        return String(format: "%.1fM", Double(count) / 1_000_000)
      }
      if count >= 1_000 {
        return String(format: "%.1fK", Double(count) / 1_000)
      }
      return "\(count)"
    }

    private func formatCost(_ usd: Double) -> String {
      if usd <= 0 { return "$0.00" }
      if usd < 0.01 { return "<$0.01" }
      return String(format: "$%.2f", usd)
    }

    private func formatCompactBytes(_ bytes: Int) -> String {
      if bytes >= 1_073_741_824 {
        return String(format: "%.1f GB", Double(bytes) / 1_073_741_824)
      }
      if bytes >= 1_048_576 {
        return String(format: "%.1f MB", Double(bytes) / 1_048_576)
      }
      if bytes >= 1_024 {
        return String(format: "%.0f KB", Double(bytes) / 1_024)
      }
      return "\(bytes) B"
    }
  }
#endif
