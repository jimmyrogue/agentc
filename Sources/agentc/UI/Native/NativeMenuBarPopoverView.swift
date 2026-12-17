#if os(macOS) && canImport(SwiftUI) && canImport(AppKit)
  import AppKit
  #if canImport(Charts)
    import Charts
  #endif
  import SwiftUI

  enum MenuBarPopoverTab: String, CaseIterable, Identifiable {
    case monitor
    case workspaces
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
    @Bindable var model: NativeAppModel
    let onOpenMainWindow: (NativeRoute?) -> Void
    let onPickWorkspace: () -> Void
    let onLaunchWorkspace: (String, String, String?) -> Void
    let onRestart: () -> Void
    let onQuit: () -> Void

    @State private var tab: MenuBarPopoverTab = .monitor
    @State private var chartMetric: PopoverChartMetric = .tokens
    @State private var hoveredHour: Int? = nil
    @State private var networkMetric: PopoverNetworkMetric = .requests
    @State private var hoveredNetworkHour: Int? = nil

    private var totals: MonitorTotals? {
      model.monitorData?.totals
    }

    private var runningSessions: [MonitorSessionItem] {
      (model.monitorData?.sessions ?? []).filter { $0.status == "running" }
    }

    private var orderedWorkspaces: [String] {
      var list: [String] = []
      if let current = model.workspaces?.currentWorkspace, !current.isEmpty {
        list.append(current)
      }
      for ws in model.workspaces?.recentWorkspaces ?? [] where !list.contains(ws) {
        list.append(ws)
      }
      return Array(list.prefix(6))
    }

    private var proxyCountryCode: String? {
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
      return "default"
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

    private func quotaTint(for remainingPercent: Double) -> Color {
      if remainingPercent >= 50 { return NativePalette.success }
      if remainingPercent >= 20 { return NativePalette.warning }
      return NativePalette.danger
    }

    var body: some View {
      VStack(spacing: 0) {
        headerBar
          .padding(.horizontal, 14)
          .padding(.top, 12)
          .padding(.bottom, 10)

        if model.shouldShowUpdateBanner {
          popoverUpdateStrip
            .padding(.horizontal, 14)
            .padding(.bottom, 8)
        }

        tabPicker
          .padding(.horizontal, 14)
          .padding(.bottom, 10)

        ScrollView(.vertical, showsIndicators: false) {
          VStack(spacing: 10) {
            switch tab {
            case .monitor:
              monitorTabContent
            case .workspaces:
              workspacesTabContent
            case .network:
              networkTabContent
            }
          }
          .padding(.horizontal, 14)
          .padding(.bottom, 12)
        }
        .frame(maxHeight: 430)

        Divider()

        footerBar
          .padding(.horizontal, 14)
          .padding(.vertical, 9)
      }
      .frame(width: 360)
      .background(NativePalette.canvas)
      .onAppear {
        model.refreshMonitor()
        model.workspaces = model.service.listWorkspaces()
        model.proxyStatus = model.service.getProxyStatus()
        Task { await model.refreshAgentQuotas(profileName: activeQuotaProfileName) }
      }
    }

    // MARK: - Header

    @ViewBuilder
    private var popoverUpdateStrip: some View {
      HStack(spacing: 8) {
        if model.isInstallingUpdate {
          ProgressView()
            .controlSize(.mini)
          Text(model.updateStageLabel())
            .font(.caption2.weight(.medium))
            .foregroundStyle(NativePalette.textPrimary)
            .lineLimit(1)
          Spacer()
        } else if let update = model.availableUpdate {
          Image(systemName: "arrow.down.circle.fill")
            .font(.system(size: 12))
            .foregroundStyle(NativePalette.accent)
          Text(model.L("新版本 \(update.displayVersion)", "Update \(update.displayVersion)"))
            .font(.caption.weight(.medium))
            .foregroundStyle(NativePalette.textPrimary)
            .lineLimit(1)
            .truncationMode(.middle)
          Spacer(minLength: 4)
          Button(model.L("更新", "Update")) {
            Task { await model.installAvailableUpdate() }
          }
          .buttonStyle(NativePrimaryButtonStyle())
          .controlSize(.small)
        }
      }
      .padding(.horizontal, 10)
      .padding(.vertical, 6)
      .background(NativePalette.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
      .overlay(
        RoundedRectangle(cornerRadius: 7, style: .continuous)
          .strokeBorder(NativePalette.accent.opacity(0.24), lineWidth: 1)
      )
    }

    private var headerBar: some View {
      HStack(spacing: 8) {
        Text("ac")
          .font(.system(size: 10, weight: .bold, design: .monospaced))
          .foregroundStyle(.white)
          .frame(width: 21, height: 21)
          .background(
            RoundedRectangle(cornerRadius: 5.5, style: .continuous)
              .fill(Color(red: 0.13, green: 0.13, blue: 0.15))
          )

        Text("agentc")
          .font(.system(size: 14, weight: .semibold))
          .foregroundStyle(NativePalette.textPrimary)

        if let running = totals?.runningSessions, running > 0 {
          HStack(spacing: 4) {
            Circle()
              .fill(NativePalette.success)
              .frame(width: 6, height: 6)
            Text("\(running) VM")
              .font(.caption2.monospacedDigit().weight(.semibold))
              .foregroundStyle(NativePalette.success)
          }
          .padding(.horizontal, 6)
          .padding(.vertical, 2)
          .background(NativePalette.success.opacity(0.12), in: Capsule())
        }

        if let cc = proxyCountryCode {
          Text(cc)
            .font(.caption2.monospaced().weight(.semibold))
            .foregroundStyle(NativePalette.accent)
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(NativePalette.accent.opacity(0.12), in: Capsule())
        }

        Spacer()

        Button {
          model.refreshMonitor()
          Task {
            await model.refreshAll(showFeedback: false)
            await model.refreshAgentQuotas(profileName: activeQuotaProfileName, force: true)
          }
        } label: {
          Image(systemName: "arrow.clockwise")
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(NativePalette.textTertiary)
            .frame(width: 24, height: 24)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .help(model.L("刷新", "Refresh"))

        Button {
          onOpenMainWindow(nil)
        } label: {
          Image(systemName: "arrow.up.forward.square")
            .font(.system(size: 12.5, weight: .medium))
            .foregroundStyle(NativePalette.textSecondary)
            .frame(width: 24, height: 24)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .help(model.L("打开主窗口", "Open main window"))
      }
    }

    // MARK: - Segmented Tabs

    private var tabPicker: some View {
      HStack(spacing: 4) {
        tabButton(.monitor, title: model.L("监控", "Monitor"))
        tabButton(.workspaces, title: model.L("工作区", "Workspaces"))
        tabButton(.network, title: model.L("网络", "Network"))
      }
      .padding(3)
      .background(NativePalette.surfaceSubtle, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    private func tabButton(_ target: MenuBarPopoverTab, title: String) -> some View {
      let selected = tab == target
      return Button {
        withAnimation(.snappy(duration: 0.16)) {
          tab = target
        }
      } label: {
        Text(title)
          .font(.system(size: 12, weight: selected ? .semibold : .medium))
          .foregroundStyle(selected ? NativePalette.textPrimary : NativePalette.textSecondary)
          .frame(maxWidth: .infinity)
          .padding(.vertical, 5)
          .background(
            selected ? NativePalette.surface : Color.clear,
            in: RoundedRectangle(cornerRadius: 6.5, style: .continuous)
          )
          .contentShape(Rectangle())
          .shadow(color: selected ? .black.opacity(0.06) : .clear, radius: 1.5, y: 0.5)
      }
      .buttonStyle(.plain)
      .focusEffectDisabled()
    }

    // MARK: - Monitor Tab

    @ViewBuilder
    private var monitorTabContent: some View {
      let t = totals
      let errCount = max(t?.errorCount ?? 0, model.monitorData?.errors.count ?? 0)
      let cachePct = Int(((model.monitorData?.modelHealth.cacheHitRatio ?? 0) * 100).rounded())

      // Card 1: Single unified 3-column metrics strip
      popoverCard {
        HStack(spacing: 0) {
          metricCell(
            title: "24h Token",
            value: formatTokens(t?.totalTokens ?? 0),
            subtitle: formatCost(t?.estimatedCostUSD ?? 0),
            accent: NativePalette.textPrimary
          ) {
            model.monitorSection = .overview
            onOpenMainWindow(.monitor)
          }

          Divider().frame(height: 32)

          metricCell(
            title: model.L("缓存命中", "Cache"),
            value: "\(cachePct)%",
            subtitle: model.L("\(t?.toolCalls ?? 0) 工具", "\(t?.toolCalls ?? 0) tools"),
            accent: NativePalette.textPrimary
          ) {
            model.monitorSection = .overview
            onOpenMainWindow(.monitor)
          }

          Divider().frame(height: 32)

          metricCell(
            title: model.L("异常", "Errors"),
            value: "\(errCount)",
            subtitle: errCount > 0 ? model.L("查看详情 ›", "Inspect ›") : model.L("正常", "Clean"),
            accent: errCount > 0 ? NativePalette.danger : NativePalette.success
          ) {
            model.monitorSection = errCount > 0 ? .errors : .overview
            onOpenMainWindow(.monitor)
          }
        }
        .padding(.vertical, 10)
      }

      // Card 2: Agent 5h / 7d remaining quotas
      agentQuotasCard

      // Card 3: Magpie-style 24h usage bar chart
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
              Text(model.L("Agent 剩余额度", "Agent Quotas"))
                .font(.caption.weight(.semibold))
                .foregroundStyle(NativePalette.textPrimary)

              if activeQuotaProfileName != "default" {
                Text(activeQuotaProfileName)
                  .font(.system(size: 9.5, weight: .medium))
                  .foregroundStyle(NativePalette.textSecondary)
                  .padding(.horizontal, 5)
                  .padding(.vertical, 1)
                  .background(NativePalette.surfaceSubtle, in: Capsule())
              }

              Spacer()

              Button {
                Task { await model.refreshAgentQuotas(profileName: activeQuotaProfileName, force: true) }
              } label: {
                if isLoading {
                  ProgressView()
                    .controlSize(.mini)
                } else {
                  Image(systemName: "arrow.clockwise")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(NativePalette.textTertiary)
                }
              }
              .buttonStyle(.plain)
              .focusEffectDisabled()
              .disabled(isLoading)
              .help(model.L("刷新额度", "Refresh quotas"))
            }

            if visibleQuotaSnapshots.isEmpty {
              HStack(spacing: 6) {
                ProgressView()
                  .controlSize(.mini)
                Text(model.L("正在查询剩余额度…", "Fetching quotas…"))
                  .font(.caption2)
                  .foregroundStyle(NativePalette.textSecondary)
              }
              .padding(.vertical, 2)
            } else {
              VStack(spacing: 8) {
                ForEach(Array(visibleQuotaSnapshots.enumerated()), id: \.element.agentId) { idx, snap in
                  if idx > 0 { Divider() }
                  popoverQuotaAgentRow(snap)
                }
              }
            }
          }
          .padding(.horizontal, 12)
          .padding(.vertical, 10)
        }
      }
    }

    private func popoverQuotaAgentRow(_ snap: AgentQuotaSnapshot) -> some View {
      let desc = KnownAgentDescriptor.descriptor(for: snap.agentId)
      return Button {
        onOpenMainWindow(.agents)
      } label: {
        VStack(alignment: .leading, spacing: 5) {
          HStack(spacing: 6) {
            AgentBrandBadge(agentId: snap.agentId, size: 15)
            Text(desc.name)
              .font(.caption.weight(.medium))
              .foregroundStyle(NativePalette.textPrimary)
            if let plan = snap.planLabel, !plan.isEmpty {
              Text(plan)
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(desc.tint)
                .padding(.horizontal, 5)
                .padding(.vertical, 1)
                .background(desc.tint.opacity(0.12), in: Capsule())
            }
            Spacer()
            if snap.status == .tokenExpired {
              Text(model.L("凭证已过期", "Expired"))
                .font(.system(size: 10))
                .foregroundStyle(NativePalette.warning)
            } else if snap.status == .rateLimited {
              Text(model.L("查询受限", "Rate limited"))
                .font(.system(size: 10))
                .foregroundStyle(NativePalette.warning)
            } else if snap.status == .error {
              Text(model.L("暂不可用", "Unavailable"))
                .font(.system(size: 10))
                .foregroundStyle(NativePalette.textTertiary)
            }
          }

          if snap.status == .ok, !snap.windows.isEmpty {
            HStack(spacing: 8) {
              ForEach(snap.windows) { win in
                let tint = quotaTint(for: win.remainingPercent)
                let pctInt = Int(win.remainingPercent.rounded())
                VStack(alignment: .leading, spacing: 3) {
                  HStack(spacing: 4) {
                    Text(win.label)
                      .font(.system(size: 10, weight: .semibold))
                      .foregroundStyle(NativePalette.textSecondary)
                    Text("\(pctInt)%")
                      .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                      .foregroundStyle(tint)
                    Spacer(minLength: 2)
                    if let resetsAt = win.resetsAt {
                      Text(
                        AgentQuotaFormatter.formatResetCountdown(
                          until: resetsAt,
                          isChinese: model.isChinese
                        )
                      )
                      .font(.system(size: 9.5).monospacedDigit())
                      .foregroundStyle(NativePalette.textTertiary)
                      .lineLimit(1)
                    }
                  }

                  GeometryReader { geo in
                    ZStack(alignment: .leading) {
                      Capsule()
                        .fill(NativePalette.surfaceSubtle)
                      Capsule()
                        .fill(tint)
                        .frame(width: max(3, geo.size.width * CGFloat(win.remainingPercent / 100.0)))
                    }
                  }
                  .frame(height: 3.5)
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
      private var chartBarTint: Color {
        switch chartMetric {
        case .tokens: return Color(red: 0.86, green: 0.45, blue: 0.06)
        case .cost: return Color(red: 0.14, green: 0.62, blue: 0.36)
        case .requests: return NativePalette.accent
        }
      }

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
          MonitorHourlyBucket(hour: $0, tokens: 0, costUSD: 0, requests: 0, networkRequests: 0, networkBytes: 0, skillCalls: 0, mcpCalls: 0)
        }
        let maxVal = buckets.map(chartMetricValue).max() ?? 0
        let topModel = model.monitorData?.modelHealth.models.first

        return popoverCard {
          VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 4) {
              chartMetricPill(.tokens, label: "Token")
              chartMetricPill(.cost, label: model.L("费用", "Cost"))
              chartMetricPill(.requests, label: model.L("请求", "Reqs"))
              Spacer()
              Text(model.L("近 24h", "24h"))
                .font(.caption2)
                .foregroundStyle(NativePalette.textTertiary)
            }

            Chart {
              ForEach(buckets, id: \.hour) { bucket in
                let isHovered = hoveredHour == bucket.hour
                BarMark(
                  x: .value("Hour", bucket.hour),
                  y: .value("Value", chartMetricValue(for: bucket)),
                  width: .fixed(7)
                )
                .foregroundStyle(
                  hoveredHour == nil || isHovered
                    ? chartBarTint
                    : chartBarTint.opacity(0.35)
                )
                .cornerRadius(2.5)
              }

              if let h = hoveredHour,
                let bucket = buckets.first(where: { $0.hour == h })
              {
                RuleMark(x: .value("Hovered", h))
                  .foregroundStyle(NativePalette.border.opacity(0.8))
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
                      .font(.system(size: 9.5).monospacedDigit())
                      .foregroundStyle(NativePalette.textTertiary)
                  }
                }
              }
            }
            .chartYAxis {
              AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [2, 2]))
                  .foregroundStyle(NativePalette.border.opacity(0.7))
                AxisValueLabel {
                  if let v = value.as(Double.self) {
                    Text(formatChartAxisValue(v))
                      .font(.system(size: 9.5).monospacedDigit())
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
            .frame(height: 108)

            if let topModel {
              VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                  RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(chartBarTint)
                    .frame(width: 7, height: 7)
                  Text(topModel.name)
                    .font(.caption.weight(.medium))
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
                  .font(.caption.monospacedDigit().weight(.semibold))
                  .foregroundStyle(NativePalette.textPrimary)
                }
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                  .fill(chartBarTint)
                  .frame(height: 3.5)
              }
            }
          }
          .padding(.horizontal, 12)
          .padding(.vertical, 10)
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
            "\(formatCost(bucket.costUSD)) · \(bucket.requests) 次请求",
            "\(formatCost(bucket.costUSD)) · \(bucket.requests) reqs"
          )
        case .cost:
          primaryLabel = model.L("费用", "Cost")
          primaryValue = formatCost(bucket.costUSD)
          secondarySummary = model.L(
            "\(formatTokens(bucket.tokens)) · \(bucket.requests) 次请求",
            "\(formatTokens(bucket.tokens)) · \(bucket.requests) reqs"
          )
        case .requests:
          primaryLabel = model.L("请求", "Requests")
          primaryValue = "\(bucket.requests)"
          secondarySummary = "\(formatTokens(bucket.tokens)) · \(formatCost(bucket.costUSD))"
        }

        return VStack(alignment: .leading, spacing: 5) {
          Text(String(format: "%02d:00 – %02d:59", bucket.hour, bucket.hour))
            .font(.caption2.weight(.semibold).monospacedDigit())
            .foregroundStyle(NativePalette.textPrimary)

          HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 2, style: .continuous)
              .fill(chartBarTint)
              .frame(width: 6, height: 6)
            Text(primaryLabel)
              .font(.caption2)
              .foregroundStyle(NativePalette.textSecondary)
            Spacer(minLength: 10)
            Text(primaryValue)
              .font(.caption2.weight(.semibold).monospacedDigit())
              .foregroundStyle(NativePalette.textPrimary)
          }

          Divider()

          HStack(spacing: 6) {
            Text(model.L("合计", "Total"))
              .font(.system(size: 10))
              .foregroundStyle(NativePalette.textTertiary)
            Spacer(minLength: 8)
            Text(secondarySummary)
              .font(.system(size: 10).monospacedDigit())
              .foregroundStyle(NativePalette.textSecondary)
          }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .frame(minWidth: 158)
        .background(NativePalette.surface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
          RoundedRectangle(cornerRadius: 8, style: .continuous)
            .strokeBorder(NativePalette.border, lineWidth: 0.6)
        )
        .shadow(color: .black.opacity(0.12), radius: 8, y: 3)
      }

      private func chartMetricPill(_ metric: PopoverChartMetric, label: String) -> some View {
        let selected = chartMetric == metric
        return Button {
          withAnimation(.snappy(duration: 0.14)) {
            chartMetric = metric
          }
        } label: {
          Text(label)
            .font(.system(size: 11, weight: selected ? .semibold : .medium))
            .foregroundStyle(selected ? NativePalette.textPrimary : NativePalette.textSecondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(
              selected ? NativePalette.surfaceSubtle : Color.clear,
              in: RoundedRectangle(cornerRadius: 6, style: .continuous)
            )
            .overlay(
              RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(selected ? NativePalette.border : Color.clear, lineWidth: 0.5)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
      }
    #endif

    // MARK: - Workspaces Tab

    private func workspaceDisplayName(for wsPath: String) -> String {
      if let item = model.workspaces?.workspaces.first(where: { $0.path == wsPath }),
        !item.name.isEmpty
      {
        return item.name
      }
      return URL(fileURLWithPath: wsPath).lastPathComponent
    }

    private func workspaceDefaultAgentId(for wsPath: String) -> String {
      let cachedConfigs = model.projectCache[wsPath]?.settings.agent?.configurations
      let activeConfigs = model.project?.workspacePath == wsPath ? model.project?.settings.agent?.configurations : nil
      let configs = cachedConfigs ?? activeConfigs ?? []
      let knownIds = Set(model.orderedAgents.map(\.id))
      return configs.last(where: { knownIds.contains($0) }) ?? model.orderedAgents.first?.id ?? "claude"
    }

    @ViewBuilder
    private var workspacesTabContent: some View {
      popoverCard {
        VStack(spacing: 0) {
          if orderedWorkspaces.isEmpty {
            HStack {
              Text(model.L("暂无工作区", "No workspaces yet"))
                .font(.caption)
                .foregroundStyle(NativePalette.textSecondary)
              Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
          } else {
            ForEach(Array(orderedWorkspaces.enumerated()), id: \.element) { idx, wsPath in
              if idx > 0 { Divider().padding(.leading, 12) }
              let name = workspaceDisplayName(for: wsPath)
              let isRunning = model.runningWorkspaceSet.contains(
                URL(fileURLWithPath: wsPath).standardizedFileURL.path)
              let defaultAgentId = workspaceDefaultAgentId(for: wsPath)
              HStack(spacing: 8) {
                Circle()
                  .fill(isRunning ? NativePalette.success : NativePalette.textTertiary.opacity(0.45))
                  .frame(width: 7, height: 7)

                Text(name)
                  .font(.callout.weight(.medium))
                  .foregroundStyle(NativePalette.textPrimary)
                  .lineLimit(1)
                  .truncationMode(.middle)

                if isRunning {
                  Text(model.L("运行中", "Running"))
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(NativePalette.success)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(NativePalette.success.opacity(0.1), in: Capsule())
                }

                Spacer(minLength: 6)

                HStack(spacing: 0) {
                  Button {
                    onLaunchWorkspace(wsPath, "run", defaultAgentId)
                  } label: {
                    HStack(spacing: 5) {
                      AgentBrandBadge(agentId: defaultAgentId, size: 15)
                      Text(model.L("启动", "Launch"))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(NativePalette.textPrimary)
                    }
                    .padding(.horizontal, 9)
                    .frame(height: 26)
                    .contentShape(Rectangle())
                  }
                  .buttonStyle(.plain)
                  .focusEffectDisabled()

                  Divider().frame(height: 14)

                  Menu {
                    ForEach(model.orderedAgents) { agent in
                      Button {
                        onLaunchWorkspace(wsPath, "run", agent.id)
                      } label: {
                        Label {
                          Text(agent.name)
                        } icon: {
                          Image(nsImage: AgentBrandIcon.nsImage(for: agent.id, size: 15))
                            .renderingMode(.original)
                        }
                      }
                    }
                    Divider()
                    Button {
                      onLaunchWorkspace(wsPath, "sh", nil)
                    } label: {
                      Label(model.L("打开终端", "Open Shell"), systemImage: "apple.terminal")
                    }
                  } label: {
                    Image(systemName: "chevron.down")
                      .font(.system(size: 9, weight: .semibold))
                      .foregroundStyle(NativePalette.textSecondary)
                      .frame(width: 22, height: 26)
                      .contentShape(Rectangle())
                  }
                  .menuStyle(.borderlessButton)
                  .menuIndicator(.hidden)
                  .focusEffectDisabled()
                  .fixedSize()
                }
                .background(NativePalette.surfaceSubtle, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay(
                  RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(NativePalette.border, lineWidth: 0.8)
                )
              }
              .padding(.horizontal, 12)
              .padding(.vertical, 9)
              .help(wsPath)
            }
          }

          Divider()

          Button {
            onPickWorkspace()
          } label: {
            HStack(spacing: 6) {
              Image(systemName: "plus")
                .font(.caption.weight(.semibold))
                .foregroundStyle(NativePalette.textSecondary)
              Text(model.L("选择其他目录…", "Choose Folder…"))
                .font(.caption.weight(.medium))
                .foregroundStyle(NativePalette.textSecondary)
              Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .focusEffectDisabled()
        }
      }
    }

    // MARK: - Network Tab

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

    @ViewBuilder
    private var networkTabContent: some View {
      let proxyOn = model.proxyStatus?.enabled == true

      // Card 1: Clickable proxy status card (opens Network Proxy settings)
      Button {
        onOpenMainWindow(.proxy)
      } label: {
        popoverCard {
          HStack(spacing: 10) {
            Circle()
              .fill(proxyOn ? NativePalette.success : NativePalette.textTertiary)
              .frame(width: 8, height: 8)
            VStack(alignment: .leading, spacing: 2) {
              Text(proxyOn ? model.L("全局网络代理已开启", "Global Proxy Enabled") : model.L("全局网络代理未开启", "Global Proxy Disabled"))
                .font(.callout.weight(.medium))
                .foregroundStyle(NativePalette.textPrimary)
              if proxyOn, let node = model.proxyStatus?.selectedNode, !node.isEmpty {
                let landing = model.proxyStatus?.landingProxy ?? ""
                Text(landing.isEmpty ? node : "\(node) → \(landing)")
                  .font(.caption2)
                  .foregroundStyle(NativePalette.textSecondary)
                  .lineLimit(1)
              }
            }
            Spacer()
            if let cc = proxyCountryCode {
              NativeBadge(text: cc, color: NativePalette.accent)
            }
            Image(systemName: "chevron.right")
              .font(.caption2.weight(.semibold))
              .foregroundStyle(NativePalette.textTertiary)
          }
          .padding(.horizontal, 12)
          .padding(.vertical, 10)
          .contentShape(Rectangle())
        }
      }
      .buttonStyle(.plain)
      .focusEffectDisabled()

      // Card 2: 24h network activity chart + top 3 deduplicated domains
      #if canImport(Charts)
        networkChartCard
      #endif
    }

    #if canImport(Charts)
      private var networkBarTint: Color {
        switch networkMetric {
        case .requests: return NativePalette.accent
        case .bytes: return Color(red: 0.08, green: 0.56, blue: 0.68)
        }
      }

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
          MonitorHourlyBucket(hour: $0, tokens: 0, costUSD: 0, requests: 0, networkRequests: 0, networkBytes: 0, skillCalls: 0, mcpCalls: 0)
        }
        let maxVal = buckets.map(networkMetricValue).max() ?? 0
        let totalReqs = buckets.reduce(0) { $0 + $1.networkRequests }
        let totalBytes = buckets.reduce(0) { $0 + $1.networkBytes }
        let topDomains = Array(mergedTopDomains.prefix(3))
        let maxDomainMetric = Double(
          topDomains.map { networkMetric == .bytes ? $0.bytes : $0.count }.max() ?? 1
        )

        return popoverCard {
          VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 4) {
              networkMetricPill(.requests, label: model.L("请求", "Reqs"))
              networkMetricPill(.bytes, label: model.L("流量", "Traffic"))
              Spacer()
              Text(
                networkMetric == .bytes
                  ? formatCompactBytes(totalBytes)
                  : model.L("\(totalReqs) 次", "\(totalReqs) reqs")
              )
              .font(.caption2.monospacedDigit())
              .foregroundStyle(NativePalette.textTertiary)
            }

            Chart {
              ForEach(buckets, id: \.hour) { bucket in
                let isHovered = hoveredNetworkHour == bucket.hour
                BarMark(
                  x: .value("Hour", bucket.hour),
                  y: .value("Value", networkMetricValue(for: bucket)),
                  width: .fixed(7)
                )
                .foregroundStyle(
                  hoveredNetworkHour == nil || isHovered
                    ? networkBarTint
                    : networkBarTint.opacity(0.35)
                )
                .cornerRadius(2.5)
              }

              if let h = hoveredNetworkHour,
                let bucket = buckets.first(where: { $0.hour == h })
              {
                RuleMark(x: .value("Hovered", h))
                  .foregroundStyle(NativePalette.border.opacity(0.8))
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
                      .font(.system(size: 9.5).monospacedDigit())
                      .foregroundStyle(NativePalette.textTertiary)
                  }
                }
              }
            }
            .chartYAxis {
              AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [2, 2]))
                  .foregroundStyle(NativePalette.border.opacity(0.7))
                AxisValueLabel {
                  if let v = value.as(Double.self) {
                    Text(formatNetworkAxisValue(v))
                      .font(.system(size: 9.5).monospacedDigit())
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
            .frame(height: 98)

            if !topDomains.isEmpty {
              VStack(alignment: .leading, spacing: 6) {
                ForEach(topDomains) { dom in
                  let val = Double(networkMetric == .bytes ? dom.bytes : dom.count)
                  let ratio = max(0.04, min(1.0, maxDomainMetric > 0 ? val / maxDomainMetric : 0))
                  VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                      RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(networkBarTint)
                        .frame(width: 6, height: 6)
                      Text(dom.host)
                        .font(.caption2.monospaced())
                        .foregroundStyle(NativePalette.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                      Spacer()
                      Text(
                        networkMetric == .bytes && dom.bytes > 0
                          ? formatCompactBytes(dom.bytes)
                          : "\(dom.count)"
                      )
                      .font(.caption2.monospacedDigit().weight(.medium))
                      .foregroundStyle(NativePalette.textSecondary)
                    }
                    GeometryReader { barGeo in
                      ZStack(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 2, style: .continuous)
                          .fill(NativePalette.surfaceSubtle)
                        RoundedRectangle(cornerRadius: 2, style: .continuous)
                          .fill(networkBarTint.opacity(0.85))
                          .frame(width: max(4, barGeo.size.width * ratio))
                      }
                    }
                    .frame(height: 3.5)
                  }
                }
              }
            }
          }
          .padding(.horizontal, 12)
          .padding(.vertical, 10)
        }
      }

      private func networkTooltipCard(for bucket: MonitorHourlyBucket) -> some View {
        VStack(alignment: .leading, spacing: 5) {
          Text(String(format: "%02d:00 – %02d:59", bucket.hour, bucket.hour))
            .font(.caption2.weight(.semibold).monospacedDigit())
            .foregroundStyle(NativePalette.textPrimary)

          HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 2, style: .continuous)
              .fill(networkBarTint)
              .frame(width: 6, height: 6)
            Text(networkMetric == .bytes ? model.L("流量", "Traffic") : model.L("请求", "Requests"))
              .font(.caption2)
              .foregroundStyle(NativePalette.textSecondary)
            Spacer(minLength: 10)
            Text(
              networkMetric == .bytes
                ? formatCompactBytes(bucket.networkBytes)
                : "\(bucket.networkRequests)"
            )
            .font(.caption2.weight(.semibold).monospacedDigit())
            .foregroundStyle(NativePalette.textPrimary)
          }

          Divider()

          HStack(spacing: 6) {
            Text(model.L("合计", "Total"))
              .font(.system(size: 10))
              .foregroundStyle(NativePalette.textTertiary)
            Spacer(minLength: 8)
            Text(
              model.L(
                "\(bucket.networkRequests) 次 · \(formatCompactBytes(bucket.networkBytes))",
                "\(bucket.networkRequests) reqs · \(formatCompactBytes(bucket.networkBytes))"
              )
            )
            .font(.system(size: 10).monospacedDigit())
            .foregroundStyle(NativePalette.textSecondary)
          }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .frame(minWidth: 152)
        .background(NativePalette.surface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
          RoundedRectangle(cornerRadius: 8, style: .continuous)
            .strokeBorder(NativePalette.border, lineWidth: 0.6)
        )
        .shadow(color: .black.opacity(0.12), radius: 8, y: 3)
      }

      private func networkMetricPill(_ metric: PopoverNetworkMetric, label: String) -> some View {
        let selected = networkMetric == metric
        return Button {
          withAnimation(.snappy(duration: 0.14)) {
            networkMetric = metric
          }
        } label: {
          Text(label)
            .font(.system(size: 11, weight: selected ? .semibold : .medium))
            .foregroundStyle(selected ? NativePalette.textPrimary : NativePalette.textSecondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(
              selected ? NativePalette.surfaceSubtle : Color.clear,
              in: RoundedRectangle(cornerRadius: 6, style: .continuous)
            )
            .overlay(
              RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(selected ? NativePalette.border : Color.clear, lineWidth: 0.5)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
      }
    #endif

    // MARK: - Footer

    private var footerBar: some View {
      HStack(spacing: 12) {
        if let ver = model.overview?.version, !ver.isEmpty {
          let shortVer = ver.split(separator: "+").first.map(String.init) ?? ver
          Text(shortVer.hasPrefix("v") ? shortVer : "v\(shortVer)")
            .font(.caption2.monospaced())
            .foregroundStyle(NativePalette.textTertiary)
            .lineLimit(1)
            .help(ver)
        }

        Spacer()

        Button {
          onRestart()
        } label: {
          HStack(spacing: 3) {
            Image(systemName: "arrow.triangle.2.circlepath")
              .font(.caption2)
            Text(model.L("重启", "Restart"))
              .font(.caption.weight(.medium))
          }
          .foregroundStyle(NativePalette.textSecondary)
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .help(model.L("重新启动 agentc", "Restart agentc"))

        Button {
          onQuit()
        } label: {
          Text(model.L("退出", "Quit"))
            .font(.caption.weight(.medium))
            .foregroundStyle(NativePalette.textSecondary)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
      }
    }

    // MARK: - Helpers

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
            .font(.caption2)
            .foregroundStyle(NativePalette.textSecondary)
            .lineLimit(1)
          Text(value)
            .font(.system(size: 16, weight: .semibold, design: .rounded).monospacedDigit())
            .foregroundStyle(accent)
            .lineLimit(1)
          Text(subtitle)
            .font(.caption2)
            .foregroundStyle(NativePalette.textTertiary)
            .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 11)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .focusEffectDisabled()
    }

    private func popoverCard<Content: View>(@ViewBuilder content: () -> Content) -> some View {
      content()
        .frame(maxWidth: .infinity)
        .background(NativePalette.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
          RoundedRectangle(cornerRadius: 10, style: .continuous)
            .strokeBorder(NativePalette.border, lineWidth: 0.5)
        )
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

    private func formatDuration(_ seconds: Int) -> String {
      if seconds < 60 { return "\(seconds)s" }
      let mins = seconds / 60
      if mins < 60 { return "\(mins)m" }
      let hours = mins / 60
      let rem = mins % 60
      return rem == 0 ? "\(hours)h" : "\(hours)h \(rem)m"
    }

    private func abbreviatedPath(_ path: String) -> String {
      let home = FileManager.default.homeDirectoryForCurrentUser.path
      if path.hasPrefix(home) {
        return "~" + path.dropFirst(home.count)
      }
      return path
    }
  }
#endif
