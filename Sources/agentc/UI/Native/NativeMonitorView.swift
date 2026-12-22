#if os(macOS) && canImport(SwiftUI) && canImport(AppKit)
  #if canImport(Charts)
    import Charts
  #endif
  import SwiftUI

  struct NativeMonitorView: View {
    @Bindable var model: NativeAppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
      let errorCount = model.monitorData?.totals.errorCount ?? 0

      ZStack(alignment: .top) {
        NativePalette.canvas
          .ignoresSafeArea()

        ScrollView(.vertical) {
          VStack(alignment: .leading, spacing: NativeMetrics.sectionSpacing) {
            HStack(alignment: .center, spacing: 10) {
              Text(model.L("用量日志", "Usage & Logs"))
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(NativePalette.textPrimary)

              Spacer(minLength: 8)

              HStack(spacing: 10) {
                NativeDropdown(
                  selection: $model.monitorWorkspaceFilter,
                  options: [
                    .init(value: "", title: model.L("全部项目", "All Projects"))
                  ] + (model.workspaces?.workspaces ?? []).map {
                    .init(value: $0.path, title: $0.name)
                  },
                  leadingIcon: "folder",
                  dialogTitle: model.L("筛选项目", "Filter Project")
                )
                .frame(width: 148)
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
                  dialogTitle: model.L("日志操作", "Log Actions"),
                  entries: {
                  [
                    .item(model.L("导出审计 JSON…", "Export Audit JSON…"), systemImage: "square.and.arrow.up") {
                      Task { await model.exportMonitorAudit() }
                    },
                    .item(model.L("打开日志目录", "Reveal Logs Folder"), systemImage: "folder") {
                      if let dir = model.monitorData?.telemetryDir {
                        model.revealPath(dir)
                      }
                    },
                    .divider,
                    .item(model.L("清空统计日志", "Clear Logs"), destructive: true, systemImage: "trash") {
                      model.clearMonitorLogs()
                    },
                  ]
                }) {
                  HStack(spacing: 5) {
                    PhosphorIcon(.downloadSimple, size: 12)
                      .foregroundStyle(NativePalette.textSecondary)
                    Text(model.L("导出", "Export"))
                      .font(.system(size: 12, weight: .medium))
                      .foregroundStyle(NativePalette.textPrimary)
                      .lineLimit(1)
                      .fixedSize(horizontal: true, vertical: false)
                    PhosphorIcon(.caretDown, size: 9)
                      .foregroundStyle(NativePalette.textTertiary)
                  }
                  .fixedSize(horizontal: true, vertical: false)
                }
              }
            }
            .frame(height: 54)

            kpiSummaryStrip(errorCount: errorCount)

            NativeUnderlineTabBar(
              selection: $model.monitorTab,
              options: [
                .init(value: .usage, title: model.L("用量", "Usage")),
                .init(value: .feed, title: model.L("命令流", "Commands")),
                .init(value: .hostMCP, title: model.L("宿主机 MCP", "Host MCP")),
                .init(
                  value: .diagnostics,
                  title: errorCount > 0
                    ? model.L("诊断 \(errorCount)", "Diagnostics \(errorCount)")
                    : model.L("诊断", "Diagnostics")
                ),
              ],
              horizontalPadding: 0
            )

            Group {
              if model.monitorTab == .hostMCP {
                NativeHostMCPTracesView(model: model)
              } else if let data = model.monitorData {
                switch model.monitorTab {
                case .usage:
                  MonitorUsageAndToolsPane(model: model, data: data)
                case .feed:
                  MonitorEventsPane(model: model, data: data)
                case .hostMCP:
                  NativeHostMCPTracesView(model: model)
                case .diagnostics:
                  MonitorDiagnosticsPane(model: model, data: data)
                }
              } else {
                loadingCard
              }
            }
            .id(model.monitorTab)
            .transition(.opacity)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .animation(reduceMotion ? NativeMotion.reducedFade : NativeMotion.contentSwap, value: model.monitorTab)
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

    private var monitorRangeUnderlineBar: some View {
      let ranges: [(value: String, title: String)] = [
        ("24h", "24h"),
        ("7d", model.L("7天", "7d")),
        ("all", model.L("全部", "All")),
      ]
      return HStack(spacing: 12) {
        ForEach(ranges, id: \.value) { item in
          let active = model.monitorWindow == item.value
          Button {
            guard model.monitorWindow != item.value else { return }
            NativeMotion.run(NativeMotion.tabIndicator, reduceMotion: reduceMotion) {
              model.monitorWindow = item.value
            }
            model.refreshMonitor()
          } label: {
            VStack(spacing: 0) {
              Spacer(minLength: 0)
              Text(item.title)
                .font(.system(size: 12, weight: active ? .semibold : .medium))
                .foregroundStyle(active ? NativePalette.textPrimary : NativePalette.textSecondary)
              Spacer(minLength: 0)
              Rectangle()
                .fill(active ? NativePalette.textPrimary : Color.clear)
                .frame(height: 1.5)
            }
            .frame(height: NativeMetrics.controlHeight)
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .focusEffectDisabled()
        }
      }
    }

    private func kpiSummaryStrip(errorCount: Int) -> some View {
      let data = model.monitorData
      let totalTokens = data?.totals.totalTokens ?? 0
      let costUSD = data?.totals.estimatedCostUSD ?? 0
      let totalSessions = data?.totals.totalSessions ?? 0
      let cachePct = Int(((data?.modelHealth.cacheHitRatio ?? 0) * 100).rounded())
      let toolCalls = data?.totals.toolCalls ?? 0
      let extCalls = (data?.totals.skillCalls ?? 0) + (data?.totals.mcpCalls ?? 0)
      let otelCount = data?.otelRecords.count ?? 0

      return HStack(spacing: 0) {
        NativeKPICell(
          title: "Token",
          value: compactNumber(totalTokens),
          subtitle: model.L("\(totalSessions) 次会话", "\(totalSessions) sessions"),
          valueColor: NativePalette.textPrimary,
          isSelected: model.monitorTab == .usage
        ) {
          model.monitorTab = .usage
        }

        Rectangle().fill(NativePalette.border).frame(width: 1)

        NativeKPICell(
          title: model.L("预估费用", "Est. Cost"),
          value: String(format: "$%.2f", costUSD),
          subtitle: windowLabel,
          valueColor: NativePalette.textPrimary,
          isSelected: false
        ) {
          model.monitorTab = .usage
        }

        Rectangle().fill(NativePalette.border).frame(width: 1)

        NativeKPICell(
          title: model.L("缓存命中", "Cache Hit"),
          value: "\(cachePct)%",
          subtitle: model.L("\(toolCalls) 工具 · \(extCalls) 扩展", "\(toolCalls) tools · \(extCalls) ext"),
          valueColor: cachePct >= 50 ? NativePalette.success : NativePalette.textPrimary,
          isSelected: false
        ) {
          model.monitorTab = .usage
        }

        Rectangle().fill(NativePalette.border).frame(width: 1)

        NativeKPICell(
          title: model.L("异常", "Errors"),
          value: "\(errorCount)",
          subtitle: model.L("\(otelCount) 条 OTel", "\(otelCount) OTel"),
          valueColor: errorCount > 0 ? NativePalette.danger : NativePalette.textPrimary,
          isSelected: model.monitorTab == .diagnostics
        ) {
          model.monitorTab = .diagnostics
        }
      }
      .fixedSize(horizontal: false, vertical: true)
      .background(NativePalette.surface)
      .clipShape(RoundedRectangle(cornerRadius: NativeMetrics.cardRadius))
      .overlay(
        RoundedRectangle(cornerRadius: NativeMetrics.cardRadius)
          .strokeBorder(NativePalette.border, lineWidth: 1)
      )
    }

    private var loadingCard: some View {
      VStack(spacing: 10) {
        ProgressView()
          .controlSize(.small)
        Text(model.L("正在读取监控与统计数据…", "Loading activity telemetry…"))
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

    private var wsLabel: String {
      model.monitorWorkspaceFilter.isEmpty
        ? model.L("全部项目", "All Projects")
        : URL(fileURLWithPath: model.monitorWorkspaceFilter).lastPathComponent
    }

    private var windowLabel: String {
      switch model.monitorWindow {
      case "7d": return model.L("7 天", "7d")
      case "all": return model.L("全部", "All")
      default: return model.L("24 小时", "24h")
      }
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

    private var usageTint: Color {
      switch chartMetric {
      case .tokens: return NativePalette.seriesTokens
      case .cost: return NativePalette.success
      case .requests: return NativePalette.accent
      }
    }

    private var extTint: Color {
      switch extMetric {
      case .skill: return NativePalette.seriesSkills
      case .mcp: return NativePalette.accent
      case .all: return NativePalette.info
      }
    }

    private func metricValue(for bucket: MonitorHourlyBucket) -> Double {
      switch chartMetric {
      case .tokens: return Double(bucket.tokens)
      case .cost: return bucket.costUSD
      case .requests: return Double(bucket.requests)
      }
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
          extChartSection
        #endif

        if !data.skills.isEmpty || !data.mcpTools.isEmpty {
          if !data.skills.isEmpty {
            NativeSection(model.L("Skill 调用明细", "Skills Used")) {
              ForEach(Array(data.skills.prefix(20).enumerated()), id: \.offset) { idx, sk in
                if idx > 0 { Divider() }
                HStack {
                  Text(sk.name)
                    .font(.callout.monospaced())
                    .foregroundStyle(NativePalette.textPrimary)
                  if let sub = sk.subtitle {
                    NativeBadge(text: sub, color: NativePalette.textSecondary)
                  }
                  Spacer()
                  NativeBadge(text: "\(sk.count)×", color: NativePalette.seriesSkills)
                  Text(formatRelISO(sk.lastUsedAt))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(NativePalette.textSecondary)
                    .frame(width: 44, alignment: .trailing)
                }
                .padding(.horizontal, NativeMetrics.rowPadH)
                .padding(.vertical, 9)
              }
            }
          }

          if !data.mcpTools.isEmpty {
            NativeSection(model.L("MCP 工具调用明细", "MCP Tool Calls")) {
              ForEach(Array(data.mcpTools.prefix(30).enumerated()), id: \.offset) { idx, m in
                if idx > 0 { Divider() }
                HStack {
                  VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                      Text(m.name)
                        .font(.callout.monospaced())
                        .foregroundStyle(NativePalette.textPrimary)
                      if m.errorCount > 0 {
                        NativeBadge(text: "\(m.errorCount) err", color: NativePalette.danger)
                      }
                    }
                    if let sub = m.subtitle {
                      Text(sub)
                        .font(.caption)
                        .foregroundStyle(NativePalette.textSecondary)
                    }
                  }
                  Spacer()
                  NativeBadge(text: "\(m.count)×", color: NativePalette.textSecondary)
                  Text(formatRelISO(m.lastUsedAt))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(NativePalette.textSecondary)
                    .frame(width: 44, alignment: .trailing)
                }
                .padding(.horizontal, NativeMetrics.rowPadH)
                .padding(.vertical, 9)
              }
            }
          }
        }

        NativeSection(
          model.L("出站域名", "Outbound Hosts"),
          headerTrailing: {
            Button(model.L("实时流量", "Live Traffic")) {
              model.openRouting(.live)
            }
            .buttonStyle(NativeSecondaryButtonStyle(compact: true))
          }
        ) {
          if data.domains.isEmpty {
            NativeEmptyCardRow(
              text: model.L("暂无联网统计（开启代理后自动聚合出站目标）", "No outbound connections recorded in this window")
            )
          } else {
            let topDomains = Array(data.domains.prefix(40))
            VStack(spacing: 0) {
              ForEach(Array(topDomains.enumerated()), id: \.element.id) { idx, dom in
                if idx > 0 { Divider() }
                let target = dom.host + ((dom.port != nil && dom.port != 53) ? ":\(dom.port!)" : "")
                DebugExpandableRow(
                  isChinese: model.isChinese,
                  copyAction: {
                    let txt = "target=\(target)\nkind=\(dom.kind)\nroute=\(dom.route ?? "direct")\ncount=\(dom.count)\nlastSeen=\(formatAbsISO(dom.lastSeenAt))"
                    model.copyText(txt, toastMessage: model.L("已复制连接详情", "Copied network detail"))
                  },
                  copyLabel: model.L("复制", "Copy"),
                  fields: [
                    ("Target", target),
                    ("Type", dom.kind.uppercased()),
                    ("Route", dom.route ?? "direct"),
                    ("Hits", "\(dom.count)" + (dom.errorCount > 0 ? " (\(dom.errorCount) errors)" : "")),
                    ("Last seen", formatAbsISO(dom.lastSeenAt)),
                  ]
                ) {
                  HStack {
                    VStack(alignment: .leading, spacing: 2) {
                      HStack(spacing: 6) {
                        Text(target)
                          .font(.callout.monospaced())
                          .foregroundStyle(NativePalette.textPrimary)
                        NativeBadge(text: dom.kind.uppercased(), color: NativePalette.textSecondary)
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
                          NativeBadge(text: "\(dom.errorCount) err", color: NativePalette.danger)
                        }
                      }
                      if let route = dom.route, !route.isEmpty {
                        Text("→ \(route)")
                          .font(.caption.monospaced())
                          .foregroundStyle(NativePalette.textSecondary)
                          .lineLimit(1)
                      }
                    }
                    Spacer()
                    NativeBadge(text: "\(dom.count)×", color: NativePalette.textSecondary)
                    Text(formatRelISO(dom.lastSeenAt))
                      .font(.caption.monospacedDigit())
                      .foregroundStyle(NativePalette.textSecondary)
                      .frame(width: 44, alignment: .trailing)
                  }
                }
              }
            }
          }
        }
      }
    }

    #if canImport(Charts)
      private var usageChartSection: some View {
        let buckets = data.hourlyUsage
        let maxVal = buckets.map(metricValue).max() ?? 0
        let mh = data.modelHealth
        let thinkPct = Int((Double(mh.thinkingTurns) / Double(max(1, mh.assistantTurns)) * 100).rounded())
        let maxModelCount = Double(mh.models.map(\.count).max() ?? 1)

        return NativeSection(model.L("小时级用量趋势", "Hourly Usage Activity")) {
          VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
              NativeFilterChip(title: "Token", isSelected: chartMetric == .tokens) {
                chartMetric = .tokens
              }
              NativeFilterChip(title: model.L("费用", "Cost"), isSelected: chartMetric == .cost) {
                chartMetric = .cost
              }
              NativeFilterChip(title: model.L("请求", "Requests"), isSelected: chartMetric == .requests) {
                chartMetric = .requests
              }

              Spacer()

              if mh.assistantTurns > 0 {
                HStack(spacing: 8) {
                  Text("Thinking \(thinkPct)%")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(NativePalette.textSecondary)
                  if mh.rateLimitErrors > 0 {
                    NativeBadge(text: "429 ×\(mh.rateLimitErrors)", color: NativePalette.danger)
                  }
                }
              }
            }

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
                    ? usageTint
                    : usageTint.opacity(0.32)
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
                      .font(.caption2.monospacedDigit())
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
                      .font(.caption2.monospacedDigit())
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
              Divider()
              VStack(alignment: .leading, spacing: 7) {
                ForEach(Array(mh.models.prefix(4)), id: \.name) { m in
                  let ratio = max(0.03, min(1.0, maxModelCount > 0 ? Double(m.count) / maxModelCount : 0))
                  VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                      RoundedRectangle(cornerRadius: 2)
                        .fill(usageTint)
                        .frame(width: 7, height: 7)
                      Text(m.name)
                        .font(.caption.monospaced().weight(.medium))
                        .foregroundStyle(NativePalette.textPrimary)
                        .lineLimit(1)
                      Spacer()
                      Text(model.L("\(m.count) 次请求", "\(m.count) turns"))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(NativePalette.textSecondary)
                    }
                    GeometryReader { barGeo in
                      ZStack(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 2)
                          .fill(NativePalette.surfaceSubtle)
                        RoundedRectangle(cornerRadius: 2)
                          .fill(usageTint.opacity(0.85))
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
        VStack(alignment: .leading, spacing: 5) {
          Text(String(format: "%02d:00 - %02d:59", bucket.hour, bucket.hour))
            .font(.caption2.weight(.semibold).monospacedDigit())
            .foregroundStyle(NativePalette.textPrimary)
          HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 2)
              .fill(usageTint)
              .frame(width: 6, height: 6)
            Text(chartMetric == .cost ? model.L("费用", "Cost") : (chartMetric == .requests ? model.L("请求", "Reqs") : "Token"))
              .font(.caption2)
              .foregroundStyle(NativePalette.textSecondary)
            Spacer(minLength: 10)
            Text(
              chartMetric == .cost
                ? String(format: "$%.2f", bucket.costUSD)
                : (chartMetric == .requests ? "\(bucket.requests)" : compactNumber(bucket.tokens))
            )
            .font(.caption2.weight(.semibold).monospacedDigit())
            .foregroundStyle(NativePalette.textPrimary)
          }
          Divider()
          Text(
            model.L(
              "Token \(compactNumber(bucket.tokens)) · \(String(format: "$%.2f", bucket.costUSD)) · \(bucket.requests) 次",
              "\(compactNumber(bucket.tokens)) · \(String(format: "$%.2f", bucket.costUSD)) · \(bucket.requests) reqs"
            )
          )
          .font(.system(size: 10).monospacedDigit())
          .foregroundStyle(NativePalette.textSecondary)
        }
        .padding(.horizontal, 10)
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

      private var extChartSection: some View {
        let buckets = data.hourlyUsage
        let maxVal = buckets.map(extValue).max() ?? 0

        return NativeSection(model.L("Skill 与 MCP 调用趋势", "Skill & MCP Activity")) {
          VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
              NativeFilterChip(title: model.L("全部", "All"), isSelected: extMetric == .all) {
                extMetric = .all
              }
              NativeFilterChip(title: "MCP (\(data.totals.mcpCalls))", isSelected: extMetric == .mcp) {
                extMetric = .mcp
              }
              NativeFilterChip(title: "Skill (\(data.totals.skillCalls))", isSelected: extMetric == .skill) {
                extMetric = .skill
              }
              Spacer()
            }

            Chart {
              ForEach(buckets, id: \.hour) { bucket in
                let isHovered = hoveredExtHour == bucket.hour
                BarMark(
                  x: .value("Hour", bucket.hour),
                  y: .value("Calls", extValue(for: bucket)),
                  width: .fixed(13)
                )
                .foregroundStyle(
                  hoveredExtHour == nil || isHovered
                    ? extTint
                    : extTint.opacity(0.32)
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
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(NativePalette.textPrimary)
                      Text("Skill \(bucket.skillCalls) · MCP \(bucket.mcpCalls)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(NativePalette.textSecondary)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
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
                      .font(.caption2.monospacedDigit())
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
                      .font(.caption2.monospacedDigit())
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
            .frame(height: 132)
          }
          .padding(.horizontal, NativeMetrics.rowPadH)
          .padding(.vertical, 12)
        }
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
        ("file_search", fileSearchCount > 0 ? model.L("文件·检索 \(fileSearchCount)", "Files \(fileSearchCount)") : model.L("文件·检索", "Files")),
        ("tools", model.L("扩展工具", "Tools")),
        ("network", model.L("网络", "Network")),
        ("error", model.L("异常", "Errors")),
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

      VStack(alignment: .leading, spacing: 10) {
        ViewThatFits(in: .horizontal) {
          HStack(spacing: 6) {
            filterChipRow
            Spacer(minLength: 8)
            searchAndLiveControls
          }
          VStack(alignment: .leading, spacing: 8) {
            filterChipRow
            searchAndLiveControls
          }
        }

        NativeSection(model.L("实时命令与操作流", "Agent Commands & Event Stream")) {
          if entries.isEmpty {
            NativeEmptyCardRow(
              text: model.monitorEventSearch.isEmpty
                ? model.L("暂无命令或活动记录", "No commands or events recorded yet")
                : model.L("没有匹配当前搜索条件的记录", "No matching commands or events")
            )
          } else {
            let visibleItems = Array(entries.prefix(visibleLimit))
            VStack(spacing: 0) {
              ForEach(Array(visibleItems.enumerated()), id: \.element.id) { idx, entry in
                if idx > 0 { Divider().opacity(0.6) }
                switch entry {
                case .action(let action):
                  actionRow(action)
                case .event(let ev, _):
                  feedEventRow(ev)
                }
              }

              if entries.count > visibleLimit {
                Divider()
                Button {
                  visibleLimit += 80
                } label: {
                  Text(
                    model.L(
                      "加载更多（剩余 \(entries.count - visibleLimit) 条）",
                      "Load More (\(entries.count - visibleLimit) remaining)"
                    )
                  )
                  .font(.caption.weight(.medium))
                  .foregroundStyle(NativePalette.accent)
                  .frame(maxWidth: .infinity)
                  .padding(.vertical, 10)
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

    private var searchAndLiveControls: some View {
      HStack(spacing: 8) {
        NativeSearchField(
          placeholder: model.L("过滤命令、文件或 Agent…", "Filter commands, files, agent…"),
          text: $model.monitorEventSearch
        )
        .frame(width: 210)

        HStack(spacing: 4.5) {
          NativeStatusDot(color: NativePalette.success, size: 5.5)
          Text(model.L("增量同步", "Live"))
            .font(.system(size: 10.5))
            .foregroundStyle(NativePalette.textTertiary)
        }
        .help(model.L("每 3 秒按字节偏移增量读取最新 Agent 操作", "Incrementally reads new JSONL lines every 3s"))
      }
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
            NativeStatusDot(
              color: action.ok ? NativePalette.success : NativePalette.danger,
              size: 6
            )
            .padding(.top, 5)

            Text(action.tool)
              .font(.system(size: 10, weight: .semibold, design: .monospaced))
              .foregroundStyle(badgeTint)
              .padding(.horizontal, 5.5)
              .padding(.vertical, 1.5)
              .background(
                badgeTint.opacity(0.11),
                in: RoundedRectangle(cornerRadius: NativeMetrics.badgeRadius)
              )
              .lineLimit(1)

            VStack(alignment: .leading, spacing: 2.5) {
              Text(action.summary)
                .font(.system(size: 12, weight: action.category == "shell" ? .medium : .regular, design: .monospaced))
                .foregroundStyle(NativePalette.textPrimary)
                .lineLimit(1)
                .truncationMode(action.category == "file" ? .middle : .tail)

              let subParts = actionSubtitleParts(action)
              if !subParts.isEmpty || (!action.ok && action.errorPreview != nil) {
                HStack(spacing: 5) {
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
                .font(.system(size: 11))
              }
            }

            Spacer(minLength: 8)

            HStack(spacing: 6) {
              Text(formatRelISO(action.timestamp))
                .font(.system(size: 11).monospacedDigit())
                .foregroundStyle(NativePalette.textTertiary)
              NativeDisclosureChevron(isExpanded: isExpanded, style: .vertical, size: 9)
            }
            .padding(.top, 1)
          }
          .padding(.horizontal, 12)
          .padding(.vertical, 8.5)
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()

        if isExpanded {
          let fullText = (action.detail?.isEmpty == false) ? action.detail! : action.summary
          VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 8) {
              Text(fullText)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(NativePalette.textPrimary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)

              Button {
                model.copyText(fullText, toastMessage: model.L("已复制", "Copied"))
              } label: {
                PhosphorIcon(.copy, size: 12)
              }
              .buttonStyle(NativeIconButtonStyle(compact: true))
              .help(model.L("复制完整内容", "Copy full text"))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
              NativePalette.surfaceCode,
              in: RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
            )
            .overlay(
              RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
                .strokeBorder(NativePalette.border, lineWidth: 1)
            )

            HStack(spacing: 10) {
              Text(formatAbsISO(action.timestamp))
              Text(action.agent)
              if let ws = action.workspace, !ws.isEmpty {
                Text(ws)
              }
              if let cwd = action.cwd, !cwd.isEmpty {
                Text(cwd)
                  .lineLimit(1)
                  .truncationMode(.middle)
              }
              Spacer(minLength: 4)
            }
            .font(.system(size: 10.5, design: .monospaced))
            .foregroundStyle(NativePalette.textTertiary)

            if !action.ok, let err = action.errorPreview, !err.isEmpty {
              HStack(alignment: .top, spacing: 6) {
                NativeStatusDot(color: NativePalette.danger, size: 5)
                  .padding(.top, 4)
                Text(err)
                  .font(.system(size: 11, design: .monospaced))
                  .foregroundStyle(NativePalette.danger)
                  .textSelection(.enabled)
              }
              .padding(.horizontal, 8)
              .padding(.vertical, 5)
              .frame(maxWidth: .infinity, alignment: .leading)
              .background(
                NativePalette.danger.opacity(0.07),
                in: RoundedRectangle(cornerRadius: NativeMetrics.badgeRadius)
              )
            }
          }
          .padding(.leading, 26)
          .padding(.trailing, 12)
          .padding(.bottom, 10)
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
      switch action.category {
      case "shell": return NativePalette.accent
      case "file": return NativePalette.textPrimary
      case "search", "web": return NativePalette.info
      case "mcp", "skill", "agent": return NativePalette.seriesSkills
      default: return NativePalette.textSecondary
      }
    }

    private func feedEventRow(_ ev: MonitorFeedItem) -> some View {
      DebugExpandableRow(
        isChinese: model.isChinese,
        copyAction: {
          let txt = "[\(formatAbsISO(ev.timestamp))] [\(ev.kind)] \(ev.title)\n\(ev.detail ?? "")"
          model.copyText(txt, toastMessage: model.L("已复制事件详情", "Copied event detail"))
        },
        copyLabel: model.L("复制", "Copy"),
        fields: [
          ("Time", formatAbsISO(ev.timestamp)),
          ("Kind", "\(ev.kind) (\(ev.ok ? "ok" : "error"))"),
          ("Workspace", ev.workspace ?? "-"),
          ("Title", ev.title),
          ("Detail", ev.detail ?? "-"),
        ]
      ) {
        HStack {
          VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
              NativeBadge(
                text: ev.kind,
                color: !ev.ok
                  ? NativePalette.danger
                  : (ev.kind == "skill"
                    ? NativePalette.accent
                    : (ev.kind == "session" ? NativePalette.success : NativePalette.textSecondary))
              )
              Text(ev.title)
                .font(.callout.monospaced())
                .foregroundStyle(NativePalette.textPrimary)
                .lineLimit(1)
            }
            if ev.detail != nil || ev.workspace != nil {
              Text((ev.workspace.map { "[\($0)] " } ?? "") + (ev.detail ?? ""))
                .font(.caption)
                .foregroundStyle(NativePalette.textSecondary)
                .lineLimit(1)
            }
          }
          Spacer()
          Text(formatRelISO(ev.timestamp))
            .font(.caption.monospacedDigit())
            .foregroundStyle(NativePalette.textSecondary)
        }
      }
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
        NativeSection(model.L("最近异常与报错", "Recent Errors")) {
          if data.errors.isEmpty {
            NativeEmptyCardRow(text: model.L("当前时间窗口内没有报错记录", "No errors recorded in this window"))
          } else {
            VStack(spacing: 0) {
              ForEach(Array(data.errors.enumerated()), id: \.offset) { idx, e in
                if idx > 0 { Divider() }
                DebugExpandableRow(
                  isChinese: model.isChinese,
                  copyAction: {
                    let txt = "[\(formatAbsISO(e.timestamp))] [\(e.source)] \(e.title)\n\(e.detail ?? "")"
                    model.copyText(txt, toastMessage: model.L("已复制报错详情", "Copied error detail"))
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
                          .font(.body.weight(.medium))
                          .foregroundStyle(NativePalette.textPrimary)
                      }
                      Text((e.workspace.map { "[\($0)] " } ?? "") + (e.detail ?? ""))
                        .font(.caption)
                        .foregroundStyle(NativePalette.textSecondary)
                        .lineLimit(1)
                    }
                    Spacer()
                    Text(formatRelISO(e.timestamp))
                      .font(.caption.monospacedDigit())
                      .foregroundStyle(NativePalette.textSecondary)
                  }
                }
              }
            }
          }
        }

        NativeSection(
          model.L(
            "本地 OTel (\(filteredOTel.count))",
            "Local OTel (\(filteredOTel.count))"
          )
        ) {
          VStack(spacing: 0) {
            VStack(spacing: 8) {
              HStack(spacing: 6) {
                NativeFilterChip(title: model.L("全部", "All"), isSelected: model.monitorOTelFilter == "all") {
                  model.monitorOTelFilter = "all"
                }
                NativeFilterChip(title: model.L("已标记", "Marked"), isSelected: model.monitorOTelFilter == "marked") {
                  model.monitorOTelFilter = "marked"
                }
                NativeFilterChip(title: model.L("可疑", "Flagged"), isSelected: model.monitorOTelFilter == "suspicious") {
                  model.monitorOTelFilter = "suspicious"
                }
                NativeFilterChip(title: model.L("错误", "Error"), isSelected: model.monitorOTelFilter == "error") {
                  model.monitorOTelFilter = "error"
                }

                Spacer(minLength: 8)

                Button {
                  copyMarkedRecords()
                } label: {
                  HStack(spacing: 4) {
                    PhosphorIcon(.copy, size: 12)
                    Text(model.L("复制已标记", "Copy Marked"))
                  }
                }
                .buttonStyle(NativeRowActionButtonStyle(subtle: true))
                .disabled(markedRecords.isEmpty)

                Button {
                  let rawPath = URL(fileURLWithPath: data.telemetryDir).appendingPathComponent("otel-raw.jsonl").path
                  model.revealPath(FileManager.default.fileExists(atPath: rawPath) ? rawPath : data.telemetryDir)
                } label: {
                  HStack(spacing: 4) {
                    PhosphorIcon(.folderSimple, size: 12)
                    Text(model.L("原始文件", "Raw File"))
                  }
                }
                .buttonStyle(NativeRowActionButtonStyle(subtle: true))
              }

              NativeSearchField(
                placeholder: model.L("搜索事件名、属性、备注或原始 JSON…", "Search event name, attributes, notes, or raw JSON…"),
                text: $model.monitorOTelSearch
              )
            }
            .padding(.horizontal, NativeMetrics.rowPadH)
            .padding(.vertical, 10)
            .onChange(of: model.monitorOTelFilter) { _, _ in visibleOTelLimit = 60 }
            .onChange(of: model.monitorOTelSearch) { _, _ in visibleOTelLimit = 60 }

            Divider()

            if filteredOTel.isEmpty {
              NativeEmptyCardRow(
                text: data.otelRecords.isEmpty
                  ? model.L(
                    "暂无本地 OTel 记录（在项目配置开启「本地 OTel 遥测捕获」后自动采集）。",
                    "No local OTel records yet. Enable Capture Local OTel in Project Settings to inspect payloads."
                  )
                  : model.L("当前筛选条件下无匹配记录", "No OTel records match your filter")
              )
            } else {
              let visibleOTel = Array(filteredOTel.prefix(visibleOTelLimit))
              VStack(spacing: 0) {
                ForEach(Array(visibleOTel.enumerated()), id: \.element.uiID) { idx, item in
                  if idx > 0 { Divider().padding(.leading, NativeMetrics.rowPadH) }
                  OTelExpandableRow(model: model, item: item)
                }

                if filteredOTel.count > visibleOTelLimit {
                  Divider()
                  Button {
                    visibleOTelLimit += 80
                  } label: {
                    Text(
                      model.L(
                        "加载更多（剩余 \(filteredOTel.count - visibleOTelLimit) 条）",
                        "Load More (\(filteredOTel.count - visibleOTelLimit) remaining)"
                      )
                    )
                    .font(.caption.weight(.medium))
                    .foregroundStyle(NativePalette.accent)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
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
        toastMessage: model.L("已复制 \(markedRecords.count) 条已标记遥测记录", "Copied \(markedRecords.count) marked records")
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
        HStack(spacing: 10) {
          Button {
            NativeMotion.run(NativeMotion.disclosure, reduceMotion: reduceMotion) {
              expanded.toggle()
            }
          } label: {
            HStack(spacing: 8) {
              NativeDisclosureChevron(
                isExpanded: expanded,
                style: .trailing,
                size: 9.5,
                color: NativePalette.textSecondary
              )
              .frame(width: 10)

              VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                  NativeBadge(
                    text: item.signalKind.uppercased(),
                    color: item.signalKind == "metrics"
                      ? NativePalette.accent
                      : (item.signalKind == "traces" ? NativePalette.seriesSkills : NativePalette.textSecondary)
                  )
                  Text(item.eventName)
                    .font(.callout.monospaced().weight(.medium))
                    .foregroundStyle(NativePalette.textPrimary)
                    .lineLimit(1)
                  if item.isError {
                    NativeBadge(text: model.L("错误", "ERR"), color: NativePalette.danger)
                  }
                  if !hints.isEmpty {
                    NativeBadge(
                      text: model.L("敏感字段 ×\(hints.count)", "Sensitive ×\(hints.count)"),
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
                    .font(.caption)
                    .foregroundStyle(NativePalette.textSecondary)
                    .lineLimit(1)
                  if let note = item.markNote, !note.isEmpty {
                    Text("· \(note)")
                      .font(.caption.weight(.medium))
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
            markQuickButton(tag: "suspicious", label: model.L("可疑", "Sus"), tint: NativePalette.danger)
            markQuickButton(tag: "investigate", label: model.L("待查", "Rev"), tint: NativePalette.warning)
            markQuickButton(tag: "normal", label: model.L("正常", "OK"), tint: NativePalette.success)
          }

          Text(formatRelISO(item.timestamp))
            .font(.caption.monospacedDigit())
            .foregroundStyle(NativePalette.textSecondary)
            .frame(width: 34, alignment: .trailing)
        }
        .padding(.horizontal, NativeMetrics.rowPadH)
        .padding(.vertical, 10)

        if expanded {
          VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
              Text(model.L("备注标记", "Note"))
                .font(.caption2.weight(.semibold))
                .foregroundStyle(NativePalette.textSecondary)

              NativeTextField(
                model.L("输入分析备注（例如：上报设备信息 / 正常心跳）…", "Add analysis note…"),
                text: $noteDraft
              )

              Button(model.L("保存备注", "Save Note")) {
                model.setOTelMark(
                  id: item.id,
                  tag: item.markTag ?? "investigate",
                  note: noteDraft
                )
                model.showToast(model.L("已保存遥测标记与备注", "Saved mark & note"))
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
                model.copyText(item.rawJSON, toastMessage: model.L("已复制原始 OTLP JSON", "Copied OTLP JSON"))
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
            .font(.caption2.monospaced())
            .foregroundStyle(NativePalette.textSecondary)

            if !hints.isEmpty {
              VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                  PhosphorIcon(.warning, size: 12)
                    .foregroundStyle(NativePalette.warning)
                  Text(model.L("命中的疑似敏感字段", "Matched Potentially Sensitive Fields"))
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(NativePalette.textPrimary)
                }
                ForEach(Array(hints.prefix(8).enumerated()), id: \.offset) { _, pair in
                  HStack(alignment: .top, spacing: 6) {
                    Text(pair.key)
                      .font(.caption2.monospaced().weight(.semibold))
                      .foregroundStyle(NativePalette.warning)
                    Text(pair.value)
                      .font(.caption2.monospaced())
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
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(NativePalette.textPrimary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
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
          .padding(.vertical, 10)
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
          .font(.caption2.weight(active ? .semibold : .medium))
          .foregroundStyle(active ? tint : NativePalette.textSecondary)
          .padding(.horizontal, 7)
          .padding(.vertical, 3)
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
      .animation(reduceMotion ? NativeMotion.reducedFade : NativeMotion.selection, value: active)
    }

    private func markLabel(_ tag: String) -> String {
      switch tag {
      case "suspicious": return model.L("可疑", "Suspicious")
      case "investigate": return model.L("待查", "Review")
      case "normal": return model.L("正常", "Normal")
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
    let fieldsProvider: () -> [(String, String)]
    @ViewBuilder let label: () -> LabelContent
    @State private var expanded = false
    @State private var showFullDetailSheet = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(
      isChinese: Bool,
      copyAction: @escaping () -> Void,
      copyLabel: String,
      fields: @escaping @autoclosure () -> [(String, String)],
      @ViewBuilder label: @escaping () -> LabelContent
    ) {
      self.isChinese = isChinese
      self.copyAction = copyAction
      self.copyLabel = copyLabel
      self.fieldsProvider = fields
      self.label = label
    }

    private func L(_ zh: String, _ en: String) -> String {
      isChinese ? zh : en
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
          label()
            .padding(.horizontal, NativeMetrics.rowPadH)
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)

        if expanded {
          let resolvedFields = nonEmptyFields(from: fieldsProvider())
          let metaFields = resolvedFields.filter { !isLongDetailField($0) }
          let detailFields = resolvedFields.filter { isLongDetailField($0) }
          VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
              Text(L("诊断详情", "Details"))
                .font(.caption2.weight(.semibold))
                .foregroundStyle(NativePalette.textSecondary)
              Spacer()
              if !detailFields.isEmpty {
                Button {
                  showFullDetailSheet = true
                } label: {
                  HStack(spacing: 4) {
                    PhosphorIcon(.arrowSquareOut, size: 11.5)
                    Text(L("展开全文", "Expand"))
                  }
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
                    Text(pair.0)
                      .font(.caption.monospaced())
                      .foregroundStyle(NativePalette.textSecondary)
                    Text(pair.1)
                      .font(.caption.monospaced())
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
                Text(pair.0)
                  .font(.caption2.monospaced().weight(.semibold))
                  .foregroundStyle(NativePalette.textSecondary)

                if let scrollHeight = estimatedDetailHeight(for: pair.1) {
                  ScrollView(.vertical) {
                    Text(pair.1)
                      .font(.system(size: 11.5, design: .monospaced))
                      .foregroundStyle(NativePalette.textPrimary)
                      .textSelection(.enabled)
                      .fixedSize(horizontal: false, vertical: true)
                      .frame(maxWidth: .infinity, alignment: .leading)
                      .padding(10)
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
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(NativePalette.textPrimary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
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
          .padding(.vertical, 10)
          .background(NativePalette.surfaceSubtle.opacity(0.45))
          .transition(NativeMotion.disclosureTransition(reduceMotion: reduceMotion))
          .sheet(isPresented: $showFullDetailSheet) {
            let resolvedFields = nonEmptyFields(from: fieldsProvider())
            let metaFields = resolvedFields.filter { !isLongDetailField($0) }
            let detailFields = resolvedFields.filter { isLongDetailField($0) }
            VStack(spacing: 0) {
              NativeDialogHeader(
                L("日志详情", "Event Details"),
                onClose: { showFullDetailSheet = false },
                trailing: {
                  Button(copyLabel, action: copyAction)
                    .buttonStyle(NativeRowActionButtonStyle(subtle: true))
                }
              )

              VStack(alignment: .leading, spacing: 12) {
                if !metaFields.isEmpty {
                  NativeSection(L("基本信息", "Metadata")) {
                    Grid(alignment: .topLeading, horizontalSpacing: 14, verticalSpacing: 6) {
                      ForEach(Array(metaFields.enumerated()), id: \.offset) { _, pair in
                        GridRow {
                          Text(pair.0)
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundStyle(NativePalette.textSecondary)
                          Text(pair.1)
                            .font(.system(size: 11.5, design: .monospaced))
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

                NativeSection(L("原始记录", "Payload")) {
                  ScrollView([.vertical, .horizontal]) {
                    VStack(alignment: .leading, spacing: 12) {
                      ForEach(Array(detailFields.enumerated()), id: \.offset) { _, pair in
                        VStack(alignment: .leading, spacing: 4) {
                          Text(pair.0)
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .foregroundStyle(NativePalette.textSecondary)
                          Text(pair.1)
                            .font(.system(size: 11.5, design: .monospaced))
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

              NativeDialogFooter {
                Button(L("完成", "Done")) {
                  showFullDetailSheet = false
                }
                .buttonStyle(NativePrimaryButtonStyle())
                .keyboardShortcut(.defaultAction)
              }
            }
            .frame(minWidth: 620, idealWidth: 700, minHeight: 420, idealHeight: 500)
            .background(NativePalette.canvas)
          }
        }
      }
      .clipped()
    }
  }

  private func compactNumber(_ n: Int) -> String {
    if n >= 1_000_000 { return String(format: "%.1fM", Double(n) / 1_000_000) }
    if n >= 1_000 { return String(format: "%.1fk", Double(n) / 1_000) }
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
