#if os(macOS) && canImport(SwiftUI) && canImport(AppKit)
  #if canImport(Charts)
    import Charts
  #endif
  import SwiftUI

  struct NativeMonitorView: View {
    @Bindable var model: NativeAppModel

    var body: some View {
      let errorCount = model.monitorData?.totals.errorCount ?? 0
      let activeFlows = model.liveFlowSnapshot.activeCount

      ZStack(alignment: .top) {
        NativePalette.canvas
          .ignoresSafeArea()

        ScrollView(.vertical) {
          VStack(alignment: .leading, spacing: NativeMetrics.sectionSpacing) {
            NativeUnderlineTabBar(
              selection: $model.monitorTab,
              options: [
                .init(value: .usage, title: model.L("用量", "Usage")),
                .init(
                  value: .live,
                  title: activeFlows > 0
                    ? model.L("实时流量 \(activeFlows)", "Live \(activeFlows)")
                    : model.L("实时流量", "Live")
                ),
                .init(value: .feed, title: model.L("活动", "Activity")),
                .init(
                  value: .diagnostics,
                  title: errorCount > 0
                    ? model.L("诊断 \(errorCount)", "Diagnostics \(errorCount)")
                    : model.L("诊断", "Diagnostics")
                ),
              ],
              horizontalPadding: 0,
              height: 42
            ) {
              if model.monitorTab != .live {
                HStack(spacing: 8) {
                  NativeDropdown(
                    selection: $model.monitorWorkspaceFilter,
                    options: [
                      .init(value: "", title: model.L("全部项目", "All Projects"))
                    ] + (model.workspaces?.workspaces ?? []).map {
                      .init(value: $0.path, title: $0.name)
                    },
                    leadingIcon: "folder",
                    dialogTitle: model.L("项目", "Project")
                  )
                  .frame(width: 140)
                  .onChange(of: model.monitorWorkspaceFilter) { _, _ in model.refreshMonitor() }

                  NativeSegmentedControl(
                    selection: $model.monitorWindow,
                    options: [
                      .init(value: "24h", title: "24h"),
                      .init(value: "7d", title: model.L("7天", "7d")),
                      .init(value: "all", title: model.L("全部", "All")),
                    ]
                  )
                  .onChange(of: model.monitorWindow) { _, _ in model.refreshMonitor() }

                  NativeMenuButton(
                    iconOnly: true,
                    borderlessAtRest: true,
                    dialogTitle: model.L("日志", "Logs"),
                    entries: {
                      [
                        .item(model.L("导出 JSON…", "Export JSON…"), systemImage: "square.and.arrow.up") {
                          Task { await model.exportMonitorAudit() }
                        },
                        .item(model.L("在访达中显示", "Reveal in Finder"), systemImage: "folder") {
                          if let dir = model.monitorData?.telemetryDir {
                            model.revealPath(dir)
                          }
                        },
                        .divider,
                        .item(model.L("清空日志", "Clear Logs"), destructive: true, systemImage: "trash") {
                          model.clearMonitorLogs()
                        },
                      ]
                    }
                  ) {
                    PhosphorIcon(.dotsThree, size: .md)
                      .foregroundStyle(NativePalette.textSecondary)
                  }
                }
              }
            }
            .padding(.top, 6)

            Group {
              if model.monitorTab == .live {
                LiveRoutingMapPane(model: model)
              } else if let data = model.monitorData {
                switch model.monitorTab {
                case .usage:
                  MonitorUsageAndToolsPane(model: model, data: data)
                case .live:
                  LiveRoutingMapPane(model: model)
                case .feed:
                  MonitorEventsPane(model: model, data: data)
                case .diagnostics:
                  MonitorDiagnosticsPane(model: model, data: data)
                }
              } else {
                loadingCard
              }
            }
            .nativeContentSwap(model.monitorTab)
            .frame(maxWidth: .infinity, alignment: .topLeading)
          }
          .padding(.horizontal, NativeMetrics.pagePadding)
          .padding(.bottom, NativeMetrics.pagePadding)
          .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        }
        .scrollContentBackground(.hidden)
        .clipped()
      }
      .onAppear {
        model.refreshMonitor()
      }
    }

    private var loadingCard: some View {
      VStack(spacing: 8) {
        ProgressView()
          .controlSize(.small)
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

  private enum MainUsageChartMetric: String, CaseIterable, Identifiable {
    case tokens
    case cost
    case requests
    var id: String { rawValue }
  }

  private enum MainExtChartMetric: String, CaseIterable, Identifiable {
    case all
    case mcp
    case skill
    var id: String { rawValue }
  }

  private struct MonitorUsageAndToolsPane: View {
    @Bindable var model: NativeAppModel
    let data: MonitorResponse
    @State private var chartMetric: MainUsageChartMetric = .tokens
    @State private var hoveredHour: Int? = nil
    @State private var extMetric: MainExtChartMetric = .all
    @State private var hoveredExtHour: Int? = nil

    private func metricValue(for bucket: MonitorHourlyBucket) -> Double {
      switch chartMetric {
      case .tokens: return Double(bucket.tokens)
      case .cost: return bucket.costUSD
      case .requests: return Double(bucket.requests)
      }
    }

    private var metricStrip: some View {
      let totals = data.totals
      let health = data.modelHealth
      let cachePercent = Int((health.cacheHitRatio * 100).rounded())
      let requests = data.hourlyUsage.reduce(0) { $0 + $1.requests }

      return HStack(spacing: 0) {
        NativeKPICell(
          title: model.L("Token", "Tokens"),
          value: compactNumber(totals.totalTokens),
          isSelected: chartMetric == .tokens
        ) {
          chartMetric = .tokens
        }
        .help(
          model.L(
            "\(totals.totalSessions) 次会话",
            totals.totalSessions == 1 ? "1 session" : "\(totals.totalSessions) sessions"
          )
        )

        metricSeparator

        NativeKPICell(
          title: model.L("费用", "Cost"),
          value: String(format: "$%.2f", totals.estimatedCostUSD),
          isSelected: chartMetric == .cost
        ) {
          chartMetric = .cost
        }
        .help(model.L("估算值", "Estimate"))

        metricSeparator

        NativeKPICell(
          title: model.L("请求", "Requests"),
          value: compactNumber(requests),
          isSelected: chartMetric == .requests
        ) {
          chartMetric = .requests
        }
        .help(model.L("\(totals.toolCalls) 次工具调用", "\(totals.toolCalls) tool calls"))

        metricSeparator

        NativeKPICell(title: model.L("缓存命中", "Cache hits"), value: "\(cachePercent)%")
      }
      .fixedSize(horizontal: false, vertical: true)
    }

    private var metricSeparator: some View {
      Rectangle().fill(NativePalette.border).frame(width: 1)
    }

    private var toolRows: [(item: MonitorCounterItem, isSkill: Bool)] {
      let skills = extMetric == .mcp ? [] : data.skills.map { (item: $0, isSkill: true) }
      let tools = extMetric == .skill ? [] : data.mcpTools.map { (item: $0, isSkill: false) }
      return Array((skills + tools).sorted { $0.item.count > $1.item.count }.prefix(30))
    }

    private func extValue(for bucket: MonitorHourlyBucket) -> Int {
      switch extMetric {
      case .skill: return bucket.skillCalls
      case .mcp: return bucket.mcpCalls
      case .all: return bucket.skillCalls + bucket.mcpCalls
      }
    }

    private func formatAxisValue(_ raw: Double) -> String {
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

    var body: some View {
      VStack(alignment: .leading, spacing: NativeMetrics.sectionSpacing) {
        #if canImport(Charts)
          usageChartSection
        #endif

        if data.totals.skillCalls + data.totals.mcpCalls > 0 {
          toolsSection
        }

        if !data.domains.isEmpty {
          hostsSection
        }
      }
    }

    private var hostsSection: some View {
      NativeSection(
        model.L("域名", "Hosts"),
        headerTrailing: {
          Button(model.L("查看流量", "View Traffic")) {
            model.openRouting(.live)
          }
          .buttonStyle(NativeRowActionButtonStyle(subtle: true))
        }
      ) {
        let topDomains = Array(data.domains.prefix(40))
        VStack(spacing: 0) {
          ForEach(Array(topDomains.enumerated()), id: \.element.id) { idx, dom in
            if idx > 0 { NativeDivider() }
            let target = dom.host + ((dom.port != nil && dom.port != 53) ? ":\(dom.port!)" : "")
            DebugExpandableRow(
              isChinese: model.isChinese,
              copyAction: {
                let txt = "target=\(target)\nkind=\(dom.kind)\nroute=\(dom.route ?? "direct")\ncount=\(dom.count)\nlastSeen=\(formatAbsISO(dom.lastSeenAt))"
                model.copyText(txt, toastMessage: model.L("已复制", "Copied"))
              },
              copyLabel: model.L("复制", "Copy"),
              fields: [
                ("Target", target),
                ("Kind", feedKindLabel(dom.kind, isChinese: model.isChinese)),
                ("Route", dom.route ?? model.L("直连", "Direct")),
                ("Hits", "\(dom.count)" + (dom.errorCount > 0 ? model.L("（失败 \(dom.errorCount)）", " (\(dom.errorCount) failed)") : "")),
                ("Last seen", formatAbsISO(dom.lastSeenAt)),
              ]
            ) {
              HStack {
                VStack(alignment: .leading, spacing: 2) {
                  HStack(spacing: 6) {
                    Text(target)
                      .font(.ui(.callout, mono: true))
                      .foregroundStyle(NativePalette.textPrimary)
                    if dom.kind == "dns" {
                      NativeBadge(text: "DNS", color: NativePalette.textSecondary)
                    }
                    if dom.route?.contains("[TELEMETRY]") == true {
                      NativeBadge(text: model.L("遥测", "Telemetry"), color: NativePalette.accent)
                    }
                    if dom.totalBytes >= 1_048_576 {
                      NativeBadge(
                        text: formatByteCount(dom.totalBytes),
                        color: NativePalette.warning
                      )
                    } else if dom.totalBytes > 0 {
                      NativeBadge(text: formatByteCount(dom.totalBytes), color: NativePalette.textSecondary)
                    }
                    if dom.errorCount > 0 {
                      NativeBadge(text: model.L("\(dom.errorCount) 失败", "\(dom.errorCount) failed"), color: NativePalette.danger)
                    }
                  }
                  if let route = dom.route, !route.isEmpty {
                    Text(route)
                      .font(.ui(.subheadline))
                      .foregroundStyle(NativePalette.textTertiary)
                      .lineLimit(1)
                  }
                }
                Spacer()
                NativeBadge(text: "\(dom.count)×", color: NativePalette.textSecondary)
                Text(formatRelISO(dom.lastSeenAt))
                  .font(.ui(.subheadline).monospacedDigit())
                  .foregroundStyle(NativePalette.textSecondary)
                  .frame(width: 44, alignment: .trailing)
              }
            }
          }
        }
      }
    }

    private var toolsSection: some View {
      NativeSection(
        model.L("Skill 与 MCP", "Skills & MCP"),
        headerTrailing: {
          HStack(spacing: 6) {
            NativeFilterChip(title: model.L("全部", "All"), isSelected: extMetric == .all) {
              extMetric = .all
            }
            NativeFilterChip(title: "MCP \(data.totals.mcpCalls)", isSelected: extMetric == .mcp) {
              extMetric = .mcp
            }
            NativeFilterChip(title: "Skill \(data.totals.skillCalls)", isSelected: extMetric == .skill) {
              extMetric = .skill
            }
          }
        }
      ) {
        #if canImport(Charts)
          extChart
            .padding(.horizontal, NativeMetrics.rowPadH)
            .padding(.vertical, 12)
        #endif

        ForEach(Array(toolRows.enumerated()), id: \.offset) { _, row in
          NativeDivider()
          toolRow(row.item, isSkill: row.isSkill)
        }
      }
    }

    private func toolRow(_ item: MonitorCounterItem, isSkill: Bool) -> some View {
      HStack(spacing: 8) {
        NativeBadge(text: isSkill ? "Skill" : "MCP", color: NativePalette.textSecondary)
          .frame(width: 44, alignment: .leading)
        Text(item.name)
          .font(.ui(.callout, mono: true))
          .foregroundStyle(NativePalette.textPrimary)
          .lineLimit(1)
          .truncationMode(.middle)
          .help(item.subtitle ?? item.name)
        if item.errorCount > 0 {
          NativeBadge(
            text: model.L("\(item.errorCount) 错误", "\(item.errorCount) failed"),
            color: NativePalette.danger
          )
        }
        Spacer(minLength: 8)
        Text("\(item.count)×")
          .font(.ui(.callout).monospacedDigit())
          .foregroundStyle(NativePalette.textSecondary)
        Text(formatRelISO(item.lastUsedAt))
          .font(.ui(.subheadline).monospacedDigit())
          .foregroundStyle(NativePalette.textTertiary)
          .frame(width: 44, alignment: .trailing)
      }
      .padding(.horizontal, NativeMetrics.rowPadH)
      .padding(.vertical, 8)
    }

    #if canImport(Charts)
      private var usageChartSection: some View {
        let buckets = data.hourlyUsage
        let maxVal = buckets.map(metricValue).max() ?? 0
        let mh = data.modelHealth
        let thinkPct = Int((Double(mh.thinkingTurns) / Double(max(1, mh.assistantTurns)) * 100).rounded())
        let maxModelCount = Double(mh.models.map(\.count).max() ?? 1)

        return NativeSection {
          metricStrip
          NativeDivider()

          VStack(alignment: .leading, spacing: 12) {
            Chart {
              ForEach(buckets, id: \.hour) { bucket in
                let isHovered = hoveredHour == bucket.hour
                BarMark(
                  x: .value("Hour", bucket.hour),
                  y: .value("Value", metricValue(for: bucket)),
                  width: .fixed(13)
                )
                .foregroundStyle(
                  hoveredHour == nil || isHovered
                    ? NativePalette.chartPrimary
                    : NativePalette.chartPrimary.opacity(0.32)
                )
                .cornerRadius(3)
              }

              if let h = hoveredHour,
                let bucket = buckets.first(where: { $0.hour == h })
              {
                RuleMark(x: .value("Hovered", h))
                  .foregroundStyle(NativePalette.borderStrong)
                  .lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 2]))
                  .annotation(
                    position: .top,
                    spacing: 6,
                    overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))
                  ) {
                    usageTooltip(for: bucket)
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
              AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [2, 2]))
                  .foregroundStyle(NativePalette.border)
                AxisValueLabel {
                  if let v = value.as(Double.self) {
                    Text(formatAxisValue(v))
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
            .frame(height: 152)

            if !mh.models.isEmpty {
              NativeDivider()
              HStack(spacing: 8) {
                Text(model.L("模型", "Models"))
                  .font(.ui(.subheadline, .medium))
                  .foregroundStyle(NativePalette.textSecondary)
                Spacer(minLength: 8)
                if mh.rateLimitErrors > 0 {
                  NativeBadge(
                    text: model.L("限流 \(mh.rateLimitErrors) 次", "Rate-limited \(mh.rateLimitErrors)×"),
                    color: NativePalette.danger
                  )
                }
                if mh.assistantTurns > 0 {
                  Text(model.L("思考 \(thinkPct)%", "Thinking \(thinkPct)%"))
                    .font(.ui(.subheadline).monospacedDigit())
                    .foregroundStyle(NativePalette.textTertiary)
                }
              }
              VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(mh.models.prefix(4)), id: \.name) { m in
                  let ratio = max(0.03, min(1.0, maxModelCount > 0 ? Double(m.count) / maxModelCount : 0))
                  VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                      RoundedRectangle(cornerRadius: NativeMetrics.barRadius)
                        .fill(NativePalette.chartPrimary)
                        .frame(width: 7, height: 7)
                      Text(m.name)
                        .font(.ui(.subheadline, .medium, mono: true))
                        .foregroundStyle(NativePalette.textPrimary)
                        .lineLimit(1)
                      Spacer()
                      Text(model.L("\(m.count) 次", "\(m.count)×"))
                        .font(.ui(.subheadline).monospacedDigit())
                        .foregroundStyle(NativePalette.textSecondary)
                    }
                    GeometryReader { barGeo in
                      ZStack(alignment: .leading) {
                        RoundedRectangle(cornerRadius: NativeMetrics.barRadius)
                          .fill(NativePalette.surfaceSubtle)
                        RoundedRectangle(cornerRadius: NativeMetrics.barRadius)
                          .fill(NativePalette.chartPrimary.opacity(0.85))
                          .frame(width: max(4, barGeo.size.width * ratio))
                      }
                    }
                    .frame(height: 4)
                  }
                }
              }
            }
          }
          .padding(.horizontal, NativeMetrics.rowPadH)
          .padding(.vertical, 12)
        }
      }

      private func usageTooltip(for bucket: MonitorHourlyBucket) -> some View {
        VStack(alignment: .leading, spacing: 6) {
          Text(String(format: "%02d:00 - %02d:59", bucket.hour, bucket.hour))
            .font(.ui(.footnote, .semibold).monospacedDigit())
            .foregroundStyle(NativePalette.textPrimary)
          HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: NativeMetrics.barRadius)
              .fill(NativePalette.chartPrimary)
              .frame(width: 6, height: 6)
            Text(chartMetric == .cost ? model.L("费用", "Cost") : (chartMetric == .requests ? model.L("请求", "Reqs") : "Token"))
              .font(.ui(.footnote))
              .foregroundStyle(NativePalette.textSecondary)
            Spacer(minLength: 12)
            Text(
              chartMetric == .cost
                ? String(format: "$%.2f", bucket.costUSD)
                : (chartMetric == .requests ? "\(bucket.requests)" : compactNumber(bucket.tokens))
            )
            .font(.ui(.footnote, .semibold).monospacedDigit())
            .foregroundStyle(NativePalette.textPrimary)
          }
          NativeDivider()
          Text(
            model.L(
              "Token \(compactNumber(bucket.tokens)) · \(String(format: "$%.2f", bucket.costUSD)) · \(bucket.requests) 次",
              "\(compactNumber(bucket.tokens)) · \(String(format: "$%.2f", bucket.costUSD)) · \(bucket.requests) reqs"
            )
          )
          .font(.ui(.footnote).monospacedDigit())
          .foregroundStyle(NativePalette.textSecondary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(minWidth: 168)
        .background(
          NativePalette.surface,
          in: RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
        )
        .overlay(
          RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
            .strokeBorder(NativePalette.border, lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.12), radius: 8, y: 3)
      }

      private var extChart: some View {
        let buckets = data.hourlyUsage
        let maxVal = buckets.map(extValue).max() ?? 0

        return Chart {
          ForEach(buckets, id: \.hour) { bucket in
            let isHovered = hoveredExtHour == bucket.hour
            BarMark(
              x: .value("Hour", bucket.hour),
              y: .value("Calls", extValue(for: bucket)),
              width: .fixed(13)
            )
            .foregroundStyle(
              hoveredExtHour == nil || isHovered
                ? NativePalette.chartPrimary
                : NativePalette.chartPrimary.opacity(0.32)
            )
            .cornerRadius(3)
          }

          if let h = hoveredExtHour,
            let bucket = buckets.first(where: { $0.hour == h })
          {
            RuleMark(x: .value("Hovered", h))
              .foregroundStyle(NativePalette.borderStrong)
              .lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 2]))
              .annotation(
                position: .top,
                spacing: 6,
                overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))
              ) {
                VStack(alignment: .leading, spacing: 4) {
                  Text(String(format: "%02d:00 - %02d:59", bucket.hour, bucket.hour))
                    .font(.ui(.footnote, .semibold).monospacedDigit())
                    .foregroundStyle(NativePalette.textPrimary)
                  Text("Skill \(bucket.skillCalls) · MCP \(bucket.mcpCalls)")
                    .font(.ui(.footnote).monospacedDigit())
                    .foregroundStyle(NativePalette.textSecondary)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(
                  NativePalette.surface,
                  in: RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
                )
                .overlay(
                  RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
                    .strokeBorder(NativePalette.border, lineWidth: 1)
                )
                .shadow(color: .black.opacity(0.12), radius: 8, y: 3)
              }
          }
        }
        .chartXScale(domain: -0.5...23.5)
        .chartYScale(domain: 0...(maxVal > 0 ? Double(maxVal) * 1.18 : 1))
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
          AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
            AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [2, 2]))
              .foregroundStyle(NativePalette.border)
            AxisValueLabel {
              if let v = value.as(Int.self) {
                Text("\(v)")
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
                    hoveredExtHour = (0..<24).contains(idx) ? idx : nil
                  } else {
                    hoveredExtHour = nil
                  }
                case .ended:
                  hoveredExtHour = nil
                }
              }
          }
        }
        .frame(height: 112)
      }
    #endif
  }

  private enum MonitorTimelineEntry: Identifiable {
    case action(MonitorActionItem)
    case event(MonitorFeedItem, stableID: String)

    var id: String {
      switch self {
      case .action(let a): return "a:\(a.id)"
      case .event(_, let sid): return sid
      }
    }

    var timestamp: String {
      switch self {
      case .action(let a): return a.timestamp
      case .event(let e, _): return e.timestamp
      }
    }
  }

  private struct MonitorEventsPane: View {
    @Bindable var model: NativeAppModel
    let data: MonitorResponse
    @State private var visibleLimit = 60
    @State private var expandedEntryID: String? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var actions: [MonitorActionItem] {
      model.monitorActions.isEmpty ? data.actions : model.monitorActions
    }

    private var shellCount: Int {
      actions.reduce(0) { $0 + ($1.category == "shell" ? 1 : 0) }
    }

    private var fileSearchCount: Int {
      actions.reduce(0) {
        $0 + (($1.category == "file" || $1.category == "search" || $1.category == "web") ? 1 : 0)
      }
    }

    private var filterKinds: [(id: String, title: String)] {
      [
        ("all", model.L("全部", "All")),
        ("shell", shellCount > 0 ? model.L("命令 \(shellCount)", "Shell \(shellCount)") : model.L("命令", "Shell")),
        ("file_search", fileSearchCount > 0 ? model.L("文件 \(fileSearchCount)", "Files \(fileSearchCount)") : model.L("文件", "Files")),
        ("tools", model.L("工具", "Tools")),
        ("network", model.L("网络", "Network")),
        ("error", model.L("错误", "Errors")),
      ]
    }

    private var filteredEntries: [MonitorTimelineEntry] {
      let query = model.monitorEventSearch
        .trimmingCharacters(in: .whitespacesAndNewlines)
        .lowercased()

      func matchesAction(_ a: MonitorActionItem) -> Bool {
        guard !query.isEmpty else { return true }
        return a.summary.lowercased().contains(query)
          || a.tool.lowercased().contains(query)
          || a.agent.lowercased().contains(query)
          || (a.detail?.lowercased().contains(query) ?? false)
          || (a.note?.lowercased().contains(query) ?? false)
          || (a.workspace?.lowercased().contains(query) ?? false)
          || (a.cwd?.lowercased().contains(query) ?? false)
          || (a.errorPreview?.lowercased().contains(query) ?? false)
      }

      func matchesEvent(_ e: MonitorFeedItem) -> Bool {
        guard !query.isEmpty else { return true }
        return e.title.lowercased().contains(query)
          || e.kind.lowercased().contains(query)
          || (e.detail?.lowercased().contains(query) ?? false)
          || (e.workspace?.lowercased().contains(query) ?? false)
      }

      var entries: [MonitorTimelineEntry] = []
      switch model.monitorEventKindFilter {
      case "shell":
        entries = actions
          .filter { $0.category == "shell" && matchesAction($0) }
          .map { .action($0) }

      case "file_search":
        entries = actions
          .filter { ($0.category == "file" || $0.category == "search" || $0.category == "web") && matchesAction($0) }
          .map { .action($0) }

      case "tools":
        let toolActions = actions
          .filter { ($0.category == "mcp" || $0.category == "skill" || $0.category == "agent" || $0.category == "tool") && matchesAction($0) }
          .map { MonitorTimelineEntry.action($0) }
        if !toolActions.isEmpty {
          entries = toolActions
        } else {
          entries = data.events.enumerated().compactMap { idx, ev in
            guard (ev.kind == "mcp" || ev.kind == "skill") && matchesEvent(ev) else { return nil }
            return .event(ev, stableID: "e:\(ev.timestamp):\(idx)")
          }
        }

      case "network":
        entries = data.events.enumerated().compactMap { idx, ev in
          guard (ev.kind == "network" || ev.kind == "dns") && matchesEvent(ev) else { return nil }
          return .event(ev, stableID: "e:\(ev.timestamp):\(idx)")
        }

      case "error":
        for a in actions where !a.ok && matchesAction(a) {
          entries.append(.action(a))
        }
        for (idx, ev) in data.events.enumerated() where (ev.kind == "error" || !ev.ok) && matchesEvent(ev) {
          entries.append(.event(ev, stableID: "e:\(ev.timestamp):\(idx)"))
        }
        entries.sort { $0.timestamp > $1.timestamp }

      default:
        for a in actions where matchesAction(a) {
          entries.append(.action(a))
        }
        let hasActionMCPOrSkill = actions.contains { $0.category == "mcp" || $0.category == "skill" }
        for (idx, ev) in data.events.enumerated() {
          if hasActionMCPOrSkill && (ev.kind == "mcp" || ev.kind == "skill") { continue }
          if matchesEvent(ev) {
            entries.append(.event(ev, stableID: "e:\(ev.timestamp):\(idx)"))
          }
        }
        entries.sort { $0.timestamp > $1.timestamp }
      }
      var seenEntryIDs = Set<String>()
      return entries.filter { seenEntryIDs.insert($0.id).inserted }
    }

    var body: some View {
      let entries = filteredEntries

      VStack(alignment: .leading, spacing: NativeMetrics.sectionSpacing) {
        ViewThatFits(in: .horizontal) {
          HStack(spacing: 6) {
            filterChipRow
            Spacer(minLength: 8)
            searchField
          }
          VStack(alignment: .leading, spacing: 8) {
            filterChipRow
            searchField
          }
        }

        NativeSection {
          if entries.isEmpty {
            NativeEmptyCardRow(
              text: model.monitorEventSearch.isEmpty
                ? model.L("还没有活动", "No activity yet")
                : model.L("无匹配", "No matches")
            )
          } else {
            let visibleItems = Array(entries.prefix(visibleLimit))
            VStack(spacing: 0) {
              ForEach(Array(visibleItems.enumerated()), id: \.element.id) { idx, entry in
                if idx > 0 { NativeDivider().opacity(0.6) }
                switch entry {
                case .action(let action):
                  actionRow(action)
                case .event(let ev, _):
                  feedEventRow(ev)
                }
              }

              if entries.count > visibleLimit {
                NativeDivider()
                Button {
                  visibleLimit += 80
                } label: {
                  Text(
                    model.L(
                      "还有 \(entries.count - visibleLimit) 条",
                      "\(entries.count - visibleLimit) more"
                    )
                  )
                  .font(.ui(.subheadline, .medium))
                  .foregroundStyle(NativePalette.accent)
                  .frame(maxWidth: .infinity)
                  .padding(.vertical, 8)
                  .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
              }
            }
          }
        }
      }
      .onAppear {
        Task { await model.refreshMonitorActionsIncremental() }
      }
    }

    private var filterChipRow: some View {
      HStack(spacing: 6) {
        ForEach(filterKinds, id: \.id) { item in
          NativeFilterChip(
            title: item.title,
            isSelected: model.monitorEventKindFilter == item.id
          ) {
            model.monitorEventKindFilter = item.id
            visibleLimit = 60
          }
        }
      }
    }

    private var searchField: some View {
      NativeSearchField(
        placeholder: model.L("搜索", "Search"),
        text: $model.monitorEventSearch,
        compact: true
      )
      .frame(width: 236)
    }

    private func actionRow(_ action: MonitorActionItem) -> some View {
      let entryID = "a:\(action.id)"
      let isExpanded = expandedEntryID == entryID
      let badgeTint = actionBadgeColor(for: action)

      return VStack(alignment: .leading, spacing: 0) {
        Button {
          NativeMotion.run(NativeMotion.disclosure, reduceMotion: reduceMotion) {
            expandedEntryID = isExpanded ? nil : entryID
          }
        } label: {
          HStack(alignment: .top, spacing: 8) {
            FeedKindColumn(text: action.tool, ok: action.ok, badgeColor: badgeTint)

            VStack(alignment: .leading, spacing: 2) {
              Text(action.summary)
                .font(.ui(.callout, mono: true))
                .foregroundStyle(NativePalette.textPrimary)
                .lineLimit(1)
                .frame(minHeight: FeedKindColumn.height)
                .truncationMode(action.category == "file" ? .middle : .tail)

              let subParts = actionSubtitleParts(action)
              if !subParts.isEmpty || (!action.ok && action.errorPreview != nil) {
                HStack(spacing: 6) {
                  if !subParts.isEmpty {
                    Text(subParts.joined(separator: " · "))
                      .foregroundStyle(NativePalette.textTertiary)
                      .lineLimit(1)
                  }
                  if !action.ok, let err = action.errorPreview, !err.isEmpty {
                    Text("· \(err)")
                      .foregroundStyle(NativePalette.danger)
                      .lineLimit(1)
                      .truncationMode(.tail)
                  }
                }
                .font(.ui(.subheadline))
              }
            }

            Spacer(minLength: 8)

            HStack(spacing: 6) {
              Text(formatRelISO(action.timestamp))
                .font(.ui(.subheadline).monospacedDigit())
                .foregroundStyle(NativePalette.textTertiary)
              NativeDisclosureChevron(isExpanded: isExpanded, style: .vertical, size: .xs)
            }
            .frame(height: FeedKindColumn.height)
          }
          .padding(.horizontal, NativeMetrics.rowPadH)
          .padding(.vertical, 8)
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()

        if isExpanded {
          let fullText = (action.detail?.isEmpty == false) ? action.detail! : action.summary
          VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 8) {
              Text(fullText)
                .font(.ui(.subheadline, mono: true))
                .foregroundStyle(NativePalette.textPrimary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)

              Button {
                model.copyText(fullText, toastMessage: model.L("已复制", "Copied"))
              } label: {
                PhosphorIcon(.copy, size: .sm)
              }
              .buttonStyle(NativeIconButtonStyle(compact: true))
              .help(model.L("复制", "Copy"))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(
              NativePalette.surfaceCode,
              in: RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
            )
            .overlay(
              RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
                .strokeBorder(NativePalette.border, lineWidth: 1)
            )

            HStack(spacing: 8) {
              Text(formatAbsISO(action.timestamp))
              Text(action.agent)
              if let ws = action.workspace, !ws.isEmpty {
                Text(ws)
              }
              if let cwd = action.cwd, !cwd.isEmpty {
                Text(cwd)
                  .font(.ui(.subheadline, mono: true))
                  .lineLimit(1)
                  .truncationMode(.middle)
              }
              Spacer(minLength: 4)
            }
            .font(.ui(.subheadline).monospacedDigit())
            .foregroundStyle(NativePalette.textTertiary)

            if !action.ok, let err = action.errorPreview, !err.isEmpty {
              HStack(alignment: .top, spacing: 6) {
                NativeStatusDot(color: NativePalette.danger)
                  .padding(.top, 4)
                Text(err)
                  .font(.ui(.subheadline, mono: true))
                  .foregroundStyle(NativePalette.danger)
                  .textSelection(.enabled)
              }
              .padding(.horizontal, 8)
              .padding(.vertical, 6)
              .frame(maxWidth: .infinity, alignment: .leading)
              .background(
                NativePalette.danger.opacity(0.07),
                in: RoundedRectangle(cornerRadius: NativeMetrics.badgeRadius)
              )
            }
          }
          .padding(.leading, NativeMetrics.rowPadH + FeedKindColumn.width + 8)
          .padding(.trailing, NativeMetrics.rowPadH)
          .padding(.bottom, 12)
          .transition(NativeMotion.disclosureTransition(reduceMotion: reduceMotion))
        }
      }
      .background(isExpanded ? NativePalette.accentSubtle.opacity(0.35) : Color.clear)
      .clipped()
    }

    private func actionSubtitleParts(_ action: MonitorActionItem) -> [String] {
      var parts: [String] = [action.agent]
      if let ws = action.workspace, !ws.isEmpty {
        parts.append(ws)
      }
      if let note = action.note, !note.isEmpty {
        parts.append(note)
      }
      return parts
    }

    private func actionBadgeColor(for action: MonitorActionItem) -> Color {
      if !action.ok { return NativePalette.danger }
      return NativePalette.textSecondary
    }

    private func feedEventRow(_ ev: MonitorFeedItem) -> some View {
      DebugExpandableRow(
        isChinese: model.isChinese,
        copyAction: {
          let txt = "[\(formatAbsISO(ev.timestamp))] [\(ev.kind)] \(ev.title)\n\(ev.detail ?? "")"
          model.copyText(txt, toastMessage: model.L("已复制", "Copied"))
        },
        copyLabel: model.L("复制", "Copy"),
        chevronAlignment: .top,
        fields: [
          ("Time", formatAbsISO(ev.timestamp)),
          ("Kind", feedKindLabel(ev.kind, isChinese: model.isChinese)),
          ("Workspace", ev.workspace ?? "-"),
          ("Title", ev.title),
          ("Detail", ev.detail ?? "-"),
        ]
      ) {
        HStack(alignment: .top, spacing: 8) {
          FeedKindColumn(
            text: feedKindLabel(ev.kind, isChinese: model.isChinese),
            ok: ev.ok,
            badgeColor: ev.ok ? NativePalette.textSecondary : NativePalette.danger
          )

          VStack(alignment: .leading, spacing: 2) {
            Text(ev.title)
              .font(.ui(.callout, mono: true))
              .foregroundStyle(NativePalette.textPrimary)
              .lineLimit(1)
              .frame(minHeight: FeedKindColumn.height)
            let subParts = [ev.workspace, ev.detail].compactMap { $0 }.filter { !$0.isEmpty }
            if !subParts.isEmpty {
              Text(subParts.joined(separator: " · "))
                .font(.ui(.subheadline))
                .foregroundStyle(NativePalette.textTertiary)
                .lineLimit(1)
            }
          }

          Spacer(minLength: 8)

          Text(formatRelISO(ev.timestamp))
            .font(.ui(.subheadline).monospacedDigit())
            .foregroundStyle(NativePalette.textTertiary)
            .frame(height: FeedKindColumn.height)
        }
      }
    }
  }

  /// Status dot and kind badge in a fixed-width column, so every feed title starts at the same x.
  private struct FeedKindColumn: View {
    static let width: CGFloat = 80
    static let height: CGFloat = 18

    let text: String
    let ok: Bool
    let badgeColor: Color

    var body: some View {
      HStack(spacing: 8) {
        NativeStatusDot(color: ok ? NativePalette.success : NativePalette.danger)
        NativeBadge(text: text, color: badgeColor)
      }
      .frame(width: Self.width, alignment: .leading)
    }
  }

  private struct MonitorDiagnosticsPane: View {
    @Bindable var model: NativeAppModel
    let data: MonitorResponse
    @State private var visibleOTelLimit = 60

    private var markedRecords: [MonitorOTelItem] {
      data.otelRecords.filter { $0.markTag != nil }
    }

    private var filteredOTel: [MonitorOTelItem] {
      let query = model.monitorOTelSearch.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
      return data.otelRecords.filter { item in
        switch model.monitorOTelFilter {
        case "marked":
          guard item.markTag != nil else { return false }
        case "suspicious":
          guard item.markTag == "suspicious" else { return false }
        case "investigate":
          guard item.markTag == "investigate" else { return false }
        case "normal":
          guard item.markTag == "normal" else { return false }
        case "error":
          guard item.isError else { return false }
        default:
          break
        }
        if !query.isEmpty {
          let haystack = [
            item.eventName, item.summary, item.path, item.workspace ?? "", item.markNote ?? "", item.rawJSON,
          ]
          .joined(separator: "\n")
          .lowercased()
          if !haystack.contains(query) { return false }
        }
        return true
      }
    }

    var body: some View {
      VStack(alignment: .leading, spacing: NativeMetrics.sectionSpacing) {
        NativeSection(model.L("错误", "Errors")) {
          if data.errors.isEmpty {
            NativeEmptyCardRow(text: model.L("没有错误", "No errors"))
          } else {
            VStack(spacing: 0) {
              ForEach(Array(data.errors.enumerated()), id: \.offset) { idx, e in
                if idx > 0 { NativeDivider() }
                DebugExpandableRow(
                  isChinese: model.isChinese,
                  copyAction: {
                    let txt = "[\(formatAbsISO(e.timestamp))] [\(e.source)] \(e.title)\n\(e.detail ?? "")"
                    model.copyText(txt, toastMessage: model.L("已复制", "Copied"))
                  },
                  copyLabel: model.L("复制", "Copy"),
                  fields: [
                    ("Time", formatAbsISO(e.timestamp)),
                    ("Source", e.source),
                    ("Workspace", e.workspace ?? "-"),
                    ("Title", e.title),
                    ("Detail", e.detail ?? "-"),
                  ]
                ) {
                  HStack {
                    VStack(alignment: .leading, spacing: 2) {
                      HStack(spacing: 6) {
                        NativeBadge(text: e.source, color: NativePalette.danger)
                        Text(e.title)
                          .font(.ui(.body, .medium))
                          .foregroundStyle(NativePalette.textPrimary)
                      }
                      Text([e.workspace, e.detail].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.ui(.subheadline))
                        .foregroundStyle(NativePalette.textSecondary)
                        .lineLimit(1)
                    }
                    Spacer()
                    Text(formatRelISO(e.timestamp))
                      .font(.ui(.subheadline).monospacedDigit())
                      .foregroundStyle(NativePalette.textSecondary)
                  }
                }
              }
            }
          }
        }

        NativeSection("OTel") {
          VStack(spacing: 0) {
            if !data.otelRecords.isEmpty {
              VStack(spacing: 8) {
                HStack(spacing: 6) {
                  NativeFilterChip(
                    title: model.L("全部 \(data.otelRecords.count)", "All \(data.otelRecords.count)"),
                    isSelected: model.monitorOTelFilter == "all"
                  ) {
                    model.monitorOTelFilter = "all"
                  }
                  NativeFilterChip(title: model.L("已标记", "Marked"), isSelected: model.monitorOTelFilter == "marked") {
                    model.monitorOTelFilter = "marked"
                  }
                  NativeFilterChip(title: model.L("可疑", "Flagged"), isSelected: model.monitorOTelFilter == "suspicious") {
                    model.monitorOTelFilter = "suspicious"
                  }
                  NativeFilterChip(title: model.L("错误", "Errors"), isSelected: model.monitorOTelFilter == "error") {
                    model.monitorOTelFilter = "error"
                  }

                  Spacer(minLength: 8)

                  Button {
                    copyMarkedRecords()
                  } label: {
                    NativeButtonLabel(model.L("复制已标记", "Copy Marked"), symbol: .copy)
                  }
                  .buttonStyle(NativeRowActionButtonStyle(subtle: true))
                  .disabled(markedRecords.isEmpty)

                  Button {
                    let rawPath = URL(fileURLWithPath: data.telemetryDir).appendingPathComponent("otel-raw.jsonl").path
                    model.revealPath(FileManager.default.fileExists(atPath: rawPath) ? rawPath : data.telemetryDir)
                  } label: {
                    NativeButtonLabel(model.L("在访达中显示", "Reveal in Finder"), symbol: .folderSimple)
                  }
                  .buttonStyle(NativeRowActionButtonStyle(subtle: true))
                }

                NativeSearchField(
                  placeholder: model.L("搜索", "Search"),
                  text: $model.monitorOTelSearch
                )
              }
              .padding(.horizontal, NativeMetrics.rowPadH)
              .padding(.vertical, 8)
              .onChange(of: model.monitorOTelFilter) { _, _ in visibleOTelLimit = 60 }
              .onChange(of: model.monitorOTelSearch) { _, _ in visibleOTelLimit = 60 }

              NativeDivider()
            }

            if filteredOTel.isEmpty {
              NativeEmptyCardRow(
                text: data.otelRecords.isEmpty
                  ? model.L(
                    "在项目设置中开启 OTel 采集后显示",
                    "Turn on OTel capture in Project Settings"
                  )
                  : model.L("无匹配", "No matches")
              )
            } else {
              let visibleOTel = Array(filteredOTel.prefix(visibleOTelLimit))
              VStack(spacing: 0) {
                ForEach(Array(visibleOTel.enumerated()), id: \.element.uiID) { idx, item in
                  if idx > 0 { NativeDivider().padding(.leading, NativeMetrics.rowPadH) }
                  OTelExpandableRow(model: model, item: item)
                }

                if filteredOTel.count > visibleOTelLimit {
                  NativeDivider()
                  Button {
                    visibleOTelLimit += 80
                  } label: {
                    Text(
                      model.L(
                        "还有 \(filteredOTel.count - visibleOTelLimit) 条",
                        "\(filteredOTel.count - visibleOTelLimit) more"
                      )
                    )
                    .font(.ui(.subheadline, .medium))
                    .foregroundStyle(NativePalette.accent)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .contentShape(Rectangle())
                  }
                  .buttonStyle(.plain)
                  .focusEffectDisabled()
                }
              }
            }
          }
        }
      }
    }

    private func copyMarkedRecords() {
      let encoder = JSONEncoder()
      encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
      guard let encoded = try? encoder.encode(markedRecords),
        let text = String(data: encoded, encoding: .utf8)
      else { return }
      model.copyText(
        text,
        toastMessage: model.L("已复制", "Copied")
      )
    }
  }

  private struct OTelExpandableRow: View {
    @Bindable var model: NativeAppModel
    let item: MonitorOTelItem
    @State private var expanded = false
    @State private var noteDraft: String = ""
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
      let hints = item.sensitiveHints

      VStack(spacing: 0) {
        HStack(spacing: 8) {
          Button {
            NativeMotion.run(NativeMotion.disclosure, reduceMotion: reduceMotion) {
              expanded.toggle()
            }
          } label: {
            HStack(spacing: 8) {
              NativeDisclosureChevron(
                isExpanded: expanded,
                style: .trailing,
                color: NativePalette.textSecondary
              )
              .frame(width: 10)

              VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                  NativeBadge(
                    text: item.signalKind.uppercased(),
                    color: NativePalette.textSecondary
                  )
                  Text(item.eventName)
                    .font(.ui(.callout, .medium, mono: true))
                    .foregroundStyle(NativePalette.textPrimary)
                    .lineLimit(1)
                  if item.isError {
                    NativeBadge(text: model.L("错误", "Error"), color: NativePalette.danger)
                  }
                  if !hints.isEmpty {
                    NativeBadge(
                      text: model.L("敏感 \(hints.count)", "Sensitive \(hints.count)"),
                      color: NativePalette.warning
                    )
                  }
                  if let tag = item.markTag {
                    NativeBadge(text: markLabel(tag), color: markColor(tag))
                  }
                  if let ws = item.workspace {
                    NativeBadge(text: ws, color: NativePalette.textSecondary)
                  }
                }

                HStack(spacing: 6) {
                  Text(item.summary)
                    .font(.ui(.subheadline))
                    .foregroundStyle(NativePalette.textSecondary)
                    .lineLimit(1)
                  if let note = item.markNote, !note.isEmpty {
                    Text("· \(note)")
                      .font(.ui(.subheadline, .medium))
                      .foregroundStyle(NativePalette.warning)
                      .lineLimit(1)
                  }
                }
              }
              Spacer(minLength: 8)
            }
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)

          HStack(spacing: 4) {
            markQuickButton(tag: "suspicious", label: model.L("可疑", "Flag"), tint: NativePalette.danger)
            markQuickButton(tag: "investigate", label: model.L("待查", "Review"), tint: NativePalette.warning)
            markQuickButton(tag: "normal", label: model.L("正常", "OK"), tint: NativePalette.success)
          }

          Text(formatRelISO(item.timestamp))
            .font(.ui(.subheadline).monospacedDigit())
            .foregroundStyle(NativePalette.textSecondary)
            .frame(width: 34, alignment: .trailing)
        }
        .padding(.horizontal, NativeMetrics.rowPadH)
        .padding(.vertical, 8)

        if expanded {
          VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
              Text(model.L("备注", "Note"))
                .font(.ui(.footnote, .semibold))
                .foregroundStyle(NativePalette.textSecondary)

              NativeTextField(
                model.L("添加备注", "Add a note"),
                text: $noteDraft
              )

              Button(model.L("保存", "Save")) {
                model.setOTelMark(
                  id: item.id,
                  tag: item.markTag ?? "investigate",
                  note: noteDraft
                )
                model.showToast(model.L("已保存", "Saved"))
              }
              .buttonStyle(NativeSecondaryButtonStyle(compact: true))

              if item.markTag != nil || (item.markNote?.isEmpty == false) {
                Button(model.L("清除", "Clear")) {
                  noteDraft = ""
                  model.setOTelMark(id: item.id, tag: "", note: "")
                }
                .buttonStyle(NativeSecondaryButtonStyle(compact: true))
              }

              Button(model.L("复制 JSON", "Copy JSON")) {
                model.copyText(item.rawJSON, toastMessage: model.L("已复制", "Copied"))
              }
              .buttonStyle(NativeSecondaryButtonStyle(compact: true))
            }

            HStack(spacing: 12) {
              Text("ID \(item.id)")
              Text("Path \(item.path)")
              Text(formatAbsISO(item.timestamp))
              if let sid = item.sessionId, !sid.isEmpty {
                Text("Session \(sid.prefix(8))")
              }
            }
            .font(.ui(.footnote, mono: true))
            .foregroundStyle(NativePalette.textSecondary)

            if !hints.isEmpty {
              VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                  PhosphorIcon(.warning, size: .sm)
                    .foregroundStyle(NativePalette.warning)
                  Text(model.L("可能含敏感信息", "May contain sensitive data"))
                    .font(.ui(.footnote, .semibold))
                    .foregroundStyle(NativePalette.textPrimary)
                }
                ForEach(Array(hints.prefix(8).enumerated()), id: \.offset) { _, pair in
                  HStack(alignment: .top, spacing: 6) {
                    Text(pair.key)
                      .font(.ui(.footnote, .semibold, mono: true))
                      .foregroundStyle(NativePalette.warning)
                    Text(pair.value)
                      .font(.ui(.footnote, mono: true))
                      .foregroundStyle(NativePalette.textPrimary)
                      .textSelection(.enabled)
                      .lineLimit(2)
                  }
                }
              }
              .padding(8)
              .frame(maxWidth: .infinity, alignment: .leading)
              .background(
                NativePalette.warning.opacity(0.08),
                in: RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
              )
              .overlay(
                RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
                  .strokeBorder(NativePalette.warning.opacity(0.28), lineWidth: 1)
              )
            }

            let otelLineCount = max(1, item.rawJSON.reduce(into: 1) { if $1 == "\n" { $0 += 1 } })
            let otelHeight = min(340, max(160, CGFloat(otelLineCount) * 15 + 24))
            ScrollView([.vertical, .horizontal]) {
              Text(item.rawJSON)
                .font(.ui(.subheadline, mono: true))
                .foregroundStyle(NativePalette.textPrimary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
            }
            .frame(height: otelHeight)
            .background(
              NativePalette.surfaceCode,
              in: RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
            )
            .clipShape(RoundedRectangle(cornerRadius: NativeMetrics.controlRadius))
            .overlay(
              RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
                .strokeBorder(NativePalette.border, lineWidth: 1)
            )
          }
          .padding(.horizontal, NativeMetrics.rowPadH)
          .padding(.vertical, 8)
          .background(NativePalette.surfaceSubtle.opacity(0.45))
          .transition(NativeMotion.disclosureTransition(reduceMotion: reduceMotion))
        }
      }
      .clipped()
      .onAppear {
        noteDraft = item.markNote ?? ""
      }
      .onChange(of: item.markNote) { _, newValue in
        noteDraft = newValue ?? ""
      }
    }

    private func markQuickButton(tag: String, label: String, tint: Color) -> some View {
      let active = item.markTag == tag
      return Button {
        NativeMotion.run(NativeMotion.selection, reduceMotion: reduceMotion) {
          if active {
            model.setOTelMark(id: item.id, tag: "", note: "")
          } else {
            model.setOTelMark(id: item.id, tag: tag, note: item.markNote)
          }
        }
      } label: {
        Text(label)
          .font(.ui(.footnote, active ? .semibold : .medium))
          .foregroundStyle(active ? tint : NativePalette.textSecondary)
          .padding(.horizontal, 8)
          .padding(.vertical, 4)
          .background(
            active ? tint.opacity(0.14) : Color.clear,
            in: RoundedRectangle(cornerRadius: NativeMetrics.badgeRadius)
          )
          .overlay(
            RoundedRectangle(cornerRadius: NativeMetrics.badgeRadius)
              .strokeBorder(active ? tint.opacity(0.45) : NativePalette.border, lineWidth: 1)
          )
      }
      .buttonStyle(NativeScalePressButtonStyle(scale: 0.94))
      .animation(NativeMotion.resolved(NativeMotion.selection, reduceMotion: reduceMotion), value: active)
    }

    private func markLabel(_ tag: String) -> String {
      switch tag {
      case "suspicious": return model.L("可疑", "Flagged")
      case "investigate": return model.L("待查", "Review")
      case "normal": return model.L("正常", "OK")
      default: return tag
      }
    }

    private func markColor(_ tag: String) -> Color {
      switch tag {
      case "suspicious": return NativePalette.danger
      case "investigate": return NativePalette.warning
      case "normal": return NativePalette.success
      default: return NativePalette.textSecondary
      }
    }
  }

  private struct DebugExpandableRow<LabelContent: View>: View {
    let isChinese: Bool
    let copyAction: () -> Void
    let copyLabel: String
    var chevronAlignment: VerticalAlignment = .center
    let fieldsProvider: () -> [(String, String)]
    @ViewBuilder let label: () -> LabelContent
    @State private var expanded = false
    @State private var showFullDetailSheet = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(
      isChinese: Bool,
      copyAction: @escaping () -> Void,
      copyLabel: String,
      chevronAlignment: VerticalAlignment = .center,
      fields: @escaping @autoclosure () -> [(String, String)],
      @ViewBuilder label: @escaping () -> LabelContent
    ) {
      self.isChinese = isChinese
      self.copyAction = copyAction
      self.copyLabel = copyLabel
      self.chevronAlignment = chevronAlignment
      self.fieldsProvider = fields
      self.label = label
    }

    private func L(_ zh: String, _ en: String) -> String {
      isChinese ? zh : en
    }

    /// Field names stay English in code (and in copied text); only what is drawn is translated.
    private func fieldLabel(_ key: String) -> String {
      switch key {
      case "Time": return L("时间", "Time")
      case "Kind": return L("类型", "Kind")
      case "Workspace": return L("项目", "Project")
      case "Title": return L("标题", "Title")
      case "Detail": return L("详情", "Detail")
      case "Target": return L("目标", "Host")
      case "Route": return L("线路", "Route")
      case "Hits": return L("次数", "Count")
      case "Last seen": return L("最近", "Last seen")
      case "Source": return L("来源", "Source")
      default: return key
      }
    }

    private func nonEmptyFields(from all: [(String, String)]) -> [(String, String)] {
      all.filter { !$0.1.isEmpty }
    }

    private func isLongDetailField(_ pair: (String, String)) -> Bool {
      let key = pair.0.lowercased()
      if (key == "detail" || key == "error"), pair.1 != "-" {
        return true
      }
      return pair.1.contains("\n") || pair.1.count > 120
    }

    private func estimatedDetailHeight(for text: String) -> CGFloat? {
      let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
      let wrappedLines = lines.reduce(0) { acc, line in
        acc + max(1, (line.count + 79) / 80)
      }
      if wrappedLines <= 5 && text.count < 240 {
        return nil
      }
      return min(340, max(180, CGFloat(wrappedLines) * 16 + 24))
    }

    var body: some View {
      VStack(spacing: 0) {
        Button {
          NativeMotion.run(NativeMotion.disclosure, reduceMotion: reduceMotion) {
            expanded.toggle()
          }
        } label: {
          HStack(alignment: chevronAlignment, spacing: 6) {
            label()
            NativeDisclosureChevron(isExpanded: expanded, style: .vertical, size: .xs)
              .frame(height: FeedKindColumn.height)
          }
          .padding(.horizontal, NativeMetrics.rowPadH)
          .padding(.vertical, 8)
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)

        if expanded {
          let resolvedFields = nonEmptyFields(from: fieldsProvider())
          let metaFields = resolvedFields.filter { !isLongDetailField($0) }
          let detailFields = resolvedFields.filter { isLongDetailField($0) }
          VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
              Spacer()
              if !detailFields.isEmpty {
                Button {
                  showFullDetailSheet = true
                } label: {
                  NativeButtonLabel(L("全文", "Full Text"), symbol: .arrowSquareOut)
                }
                .buttonStyle(NativeRowActionButtonStyle(subtle: true))
              }
              Button(copyLabel, action: copyAction)
                .buttonStyle(NativeSecondaryButtonStyle(compact: true))
            }

            if !metaFields.isEmpty {
              Grid(alignment: .topLeading, horizontalSpacing: 12, verticalSpacing: 4) {
                ForEach(Array(metaFields.enumerated()), id: \.offset) { _, pair in
                  GridRow {
                    Text(fieldLabel(pair.0))
                      .font(.ui(.subheadline))
                      .foregroundStyle(NativePalette.textSecondary)
                    Text(pair.1)
                      .font(.ui(.subheadline, mono: true))
                      .foregroundStyle(NativePalette.textPrimary)
                      .textSelection(.enabled)
                      .fixedSize(horizontal: false, vertical: true)
                      .frame(maxWidth: .infinity, alignment: .leading)
                  }
                }
              }
            }

            ForEach(Array(detailFields.enumerated()), id: \.offset) { _, pair in
              VStack(alignment: .leading, spacing: 4) {
                Text(fieldLabel(pair.0))
                  .font(.ui(.footnote, .semibold))
                  .foregroundStyle(NativePalette.textSecondary)

                if let scrollHeight = estimatedDetailHeight(for: pair.1) {
                  ScrollView(.vertical) {
                    Text(pair.1)
                      .font(.ui(.callout, mono: true))
                      .foregroundStyle(NativePalette.textPrimary)
                      .textSelection(.enabled)
                      .fixedSize(horizontal: false, vertical: true)
                      .frame(maxWidth: .infinity, alignment: .leading)
                      .padding(12)
                  }
                  .frame(height: scrollHeight)
                  .background(
                    NativePalette.surfaceCode,
                    in: RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
                  )
                  .clipShape(RoundedRectangle(cornerRadius: NativeMetrics.controlRadius))
                  .overlay(
                    RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
                      .strokeBorder(NativePalette.border, lineWidth: 1)
                  )
                } else {
                  Text(pair.1)
                    .font(.ui(.callout, mono: true))
                    .foregroundStyle(NativePalette.textPrimary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .background(
                      NativePalette.surfaceCode,
                      in: RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
                    )
                    .overlay(
                      RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
                        .strokeBorder(NativePalette.border, lineWidth: 1)
                    )
                }
              }
            }
          }
          .padding(.horizontal, NativeMetrics.rowPadH)
          .padding(.vertical, 8)
          .background(NativePalette.surfaceSubtle.opacity(0.45))
          .transition(NativeMotion.disclosureTransition(reduceMotion: reduceMotion))
          .sheet(isPresented: $showFullDetailSheet) {
            let resolvedFields = nonEmptyFields(from: fieldsProvider())
            let metaFields = resolvedFields.filter { !isLongDetailField($0) }
            let detailFields = resolvedFields.filter { isLongDetailField($0) }
            VStack(spacing: 0) {
              NativeDialogHeader(
                L("详情", "Details"),
                onClose: { showFullDetailSheet = false },
                trailing: {
                  Button(copyLabel, action: copyAction)
                    .buttonStyle(NativeRowActionButtonStyle(subtle: true))
                }
              )

              VStack(alignment: .leading, spacing: 12) {
                if !metaFields.isEmpty {
                  NativeSection {
                    Grid(alignment: .topLeading, horizontalSpacing: 12, verticalSpacing: 6) {
                      ForEach(Array(metaFields.enumerated()), id: \.offset) { _, pair in
                        GridRow {
                          Text(fieldLabel(pair.0))
                            .font(.ui(.callout))
                            .foregroundStyle(NativePalette.textSecondary)
                          Text(pair.1)
                            .font(.ui(.callout, mono: true))
                            .foregroundStyle(NativePalette.textPrimary)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                      }
                    }
                    .padding(12)
                  }
                }

                NativeSection {
                  ScrollView([.vertical, .horizontal]) {
                    VStack(alignment: .leading, spacing: 12) {
                      ForEach(Array(detailFields.enumerated()), id: \.offset) { _, pair in
                        VStack(alignment: .leading, spacing: 4) {
                          Text(fieldLabel(pair.0))
                            .font(.ui(.subheadline, .semibold, mono: true))
                            .foregroundStyle(NativePalette.textSecondary)
                          Text(pair.1)
                            .font(.ui(.callout, mono: true))
                            .foregroundStyle(NativePalette.textPrimary)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                      }
                    }
                    .padding(12)
                  }
                  .frame(maxWidth: .infinity, maxHeight: .infinity)
                  .background(NativePalette.surfaceCode)
                }
              }
              .padding(16)
            }
            .frame(minWidth: 620, idealWidth: 700, minHeight: 420, idealHeight: 500)
            .background(NativePalette.canvas)
          }
        }
      }
      .clipped()
    }
  }

  private func feedKindLabel(_ kind: String, isChinese: Bool) -> String {
    switch kind {
    case "network": return isChinese ? "网络" : "Network"
    case "dns": return "DNS"
    case "mcp": return "MCP"
    case "skill": return isChinese ? "技能" : "Skill"
    case "session": return isChinese ? "会话" : "Session"
    case "error": return isChinese ? "错误" : "Error"
    default: return kind
    }
  }

  private func compactNumber(_ n: Int) -> String {
    if n >= 1_000_000 { return String(format: "%.1fM", Double(n) / 1_000_000) }
    if n >= 1_000 { return String(format: "%.1fK", Double(n) / 1_000) }
    return "\(n)"
  }

  private func formatByteCount(_ bytes: Int) -> String {
    if bytes >= 1_048_576 { return String(format: "%.1f MB", Double(bytes) / 1_048_576.0) }
    if bytes >= 1024 { return String(format: "%.1f KB", Double(bytes) / 1024.0) }
    return "\(bytes) B"
  }

  @MainActor
  private enum MonitorAbsDateFormatter {
    static let display: DateFormatter = {
      let df = DateFormatter()
      df.dateFormat = "yyyy-MM-dd HH:mm:ss"
      return df
    }()
  }

  private func formatRelISO(_ iso: String?) -> String {
    guard let iso, let d = FastISO8601.parse(iso) else { return "-" }
    let diff = max(0, Int(Date().timeIntervalSince(d)))
    if diff < 60 { return "\(diff)s" }
    if diff < 3600 { return "\(diff / 60)m" }
    if diff < 86400 { return "\(diff / 3600)h" }
    return "\(diff / 86400)d"
  }

  @MainActor
  private func formatAbsISO(_ iso: String?) -> String {
    guard let iso, let d = FastISO8601.parse(iso) else { return iso ?? "-" }
    return MonitorAbsDateFormatter.display.string(from: d)
  }
#endif
