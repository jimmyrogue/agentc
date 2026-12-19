#if os(macOS) && canImport(SwiftUI) && canImport(AppKit)
  #if canImport(Charts)
    import Charts
  #endif
  import SwiftUI

  struct NativeMonitorView: View {
    @Bindable var model: NativeAppModel

    var body: some View {
      NativePageScaffold(
        title: model.L("运行监控", "Monitor"),
        scopeBadge: "\(wsLabel) · \(windowLabel)",
        scopeIsGlobal: false
      ) {
        HStack(spacing: 8) {
          Button {
            Task { await model.exportMonitorAudit() }
          } label: {
            Label(model.L("导出", "Export"), systemImage: "square.and.arrow.up")
          }
          .buttonStyle(NativeSecondaryButtonStyle())

          Menu {
            Button {
              if let dir = model.monitorData?.telemetryDir {
                model.revealPath(dir)
              }
            } label: {
              Label(model.L("打开日志目录", "Reveal Logs Folder"), systemImage: "folder")
            }

            Divider()

            Button(role: .destructive) {
              model.clearMonitorLogs()
            } label: {
              Label(model.L("清空监控日志", "Clear Monitor Logs"), systemImage: "trash")
            }
          } label: {
            Image(systemName: "ellipsis")
              .font(.system(size: 12, weight: .semibold))
              .foregroundStyle(NativePalette.textSecondary)
              .frame(width: 28, height: NativeMetrics.controlHeight)
              .background(NativePalette.surface, in: RoundedRectangle(cornerRadius: NativeMetrics.controlRadius, style: .continuous))
              .overlay(
                RoundedRectangle(cornerRadius: NativeMetrics.controlRadius, style: .continuous)
                  .strokeBorder(NativePalette.border, lineWidth: 1)
              )
          }
          .menuStyle(.borderlessButton)
          .menuIndicator(.hidden)
          .focusEffectDisabled()
          .fixedSize()
        }
      } content: {
        // Adaptive Filter & Sub-tab Control Bar (single row when wide, clean 2-row wrap when compact)
        let sectionTabs = NativeSegmentedControl(
          selection: $model.monitorSection,
          options: [
            .init(value: .overview, title: model.L("总览", "Overview")),
            .init(value: .extensions, title: "Skill · MCP"),
            .init(value: .network, title: model.L("网络", "Network")),
            .init(value: .otel, title: model.L("遥测", "OTel")),
            .init(value: .errors, title: model.L("报错", "Errors")),
            .init(value: .events, title: model.L("日志", "Logs")),
          ]
        )

        let workspacePicker = NativeDropdown(
          selection: $model.monitorWorkspaceFilter,
          options: [
            .init(value: "", title: model.L("全部项目", "All Projects"))
          ] + (model.workspaces?.workspaces ?? []).map {
            .init(value: $0.path, title: $0.name)
          },
          leadingIcon: "folder"
        )
        .frame(width: 140)
        .onChange(of: model.monitorWorkspaceFilter) { _, _ in model.refreshMonitor() }

        let windowPicker = NativeSegmentedControl(
          selection: $model.monitorWindow,
          options: [
            .init(value: "24h", title: "24h"),
            .init(value: "7d", title: model.L("7天", "7d")),
            .init(value: "all", title: model.L("全部", "All")),
          ]
        )
        .onChange(of: model.monitorWindow) { _, _ in model.refreshMonitor() }

        ViewThatFits(in: .horizontal) {
          HStack(spacing: 8) {
            sectionTabs
            Spacer(minLength: 8)
            workspacePicker
            windowPicker
          }

          VStack(alignment: .leading, spacing: 8) {
            sectionTabs
            HStack(spacing: 8) {
              workspacePicker
              Spacer(minLength: 8)
              windowPicker
            }
          }
        }

        if let data = model.monitorData {
          // Unified 4-column Magpie-style KPI strip (clean single surface, clickable to jump to sections)
          let cachePct = Int((data.modelHealth.cacheHitRatio * 100).rounded())
          let totalNetBytes = data.hourlyUsage.reduce(0) { $0 + $1.networkBytes }
          HStack(spacing: 0) {
            monitorMetricCell(
              title: model.L("Token 用量", "Tokens"),
              value: compactNumber(data.totals.totalTokens),
              sub: String(format: "$%.2f · %@", data.totals.estimatedCostUSD, model.L("\(data.totals.totalSessions) 会话", "\(data.totals.totalSessions) sess")),
              accent: NativePalette.textPrimary
            ) {
              model.monitorSection = .overview
            }

            Divider().frame(height: 36)

            monitorMetricCell(
              title: model.L("缓存命中", "Cache Hit"),
              value: "\(cachePct)%",
              sub: model.L("\(data.totals.toolCalls) 工具 · \(data.totals.skillCalls + data.totals.mcpCalls) 扩展", "\(data.totals.toolCalls) tools · \(data.totals.skillCalls + data.totals.mcpCalls) ext"),
              accent: cachePct >= 50 ? NativePalette.success : NativePalette.textPrimary
            ) {
              model.monitorSection = .extensions
            }

            Divider().frame(height: 36)

            monitorMetricCell(
              title: model.L("网络请求", "Network"),
              value: "\(data.totals.networkRequests)",
              sub: totalNetBytes > 0 ? formatByteCount(totalNetBytes) : model.L("\(data.domains.count) 个目标", "\(data.domains.count) hosts"),
              accent: NativePalette.textPrimary
            ) {
              model.monitorSection = .network
            }

            Divider().frame(height: 36)

            monitorMetricCell(
              title: model.L("异常", "Errors"),
              value: "\(data.totals.errorCount)",
              sub: data.totals.runningSessions > 0
                ? model.L("\(data.totals.runningSessions) 个沙箱运行中", "\(data.totals.runningSessions) VM running")
                : model.L("当前无运行中沙箱", "No running VMs"),
              accent: data.totals.errorCount > 0 ? NativePalette.danger : NativePalette.success
            ) {
              if data.totals.errorCount > 0 {
                model.monitorSection = .errors
              }
            }
          }
          .padding(.vertical, 12)
          .background(NativePalette.surface, in: RoundedRectangle(cornerRadius: NativeMetrics.cardRadius, style: .continuous))
          .overlay(
            RoundedRectangle(cornerRadius: NativeMetrics.cardRadius, style: .continuous)
              .strokeBorder(NativePalette.border, lineWidth: 1)
          )

          ZStack(alignment: .topLeading) {
            Group {
              switch model.monitorSection {
              case .overview:
                MonitorOverviewPane(model: model, data: data)
              case .extensions:
                MonitorExtensionsPane(model: model, data: data)
              case .network:
                MonitorNetworkPane(model: model, data: data)
              case .otel:
                MonitorOTelPane(model: model, data: data)
              case .errors:
                MonitorErrorsPane(model: model, data: data)
              case .events:
                MonitorEventsPane(model: model, data: data)
              }
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .id(model.monitorSection)
            .transition(.opacity)
          }
        } else {
          ProgressView()
            .frame(maxWidth: .infinity, minHeight: 160)
        }
      }
      .onAppear {
        model.refreshMonitor()
      }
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

    private func monitorMetricCell(
      title: String,
      value: String,
      sub: String,
      accent: Color,
      action: @escaping () -> Void
    ) -> some View {
      Button(action: action) {
        VStack(alignment: .leading, spacing: 3) {
          Text(title)
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(NativePalette.textSecondary)
            .lineLimit(1)
          Text(value)
            .font(.system(size: 19, weight: .semibold, design: .rounded).monospacedDigit())
            .foregroundStyle(accent)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
          Text(sub)
            .font(.system(size: 11))
            .foregroundStyle(NativePalette.textTertiary)
            .lineLimit(1)
            .truncationMode(.tail)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .focusEffectDisabled()
    }
  }

  // MARK: - Overview

  private enum MainUsageChartMetric: String, CaseIterable, Identifiable {
    case tokens
    case cost
    case requests
    var id: String { rawValue }
  }

  private struct MonitorOverviewPane: View {
    @Bindable var model: NativeAppModel
    let data: MonitorResponse
    @State private var chartMetric: MainUsageChartMetric = .tokens
    @State private var hoveredHour: Int? = nil

    private var barTint: Color {
      switch chartMetric {
      case .tokens: return Color(red: 0.86, green: 0.45, blue: 0.06)
      case .cost: return Color(red: 0.14, green: 0.62, blue: 0.36)
      case .requests: return NativePalette.accent
      }
    }

    private func metricValue(for bucket: MonitorHourlyBucket) -> Double {
      switch chartMetric {
      case .tokens: return Double(bucket.tokens)
      case .cost: return bucket.costUSD
      case .requests: return Double(bucket.requests)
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

        NativeSection(model.L("运行记录", "Sessions")) {
          if data.sessions.isEmpty {
            NativeEmptyCardRow(text: model.L("还没有运行记录", "No sessions yet"))
          } else {
            ForEach(Array(data.sessions.prefix(12).enumerated()), id: \.element.sessionId) { idx, s in
              if idx > 0 { Divider() }
              DebugExpandableRow(
                copyAction: {
                  let txt = "session=\(s.sessionId)\nworkspace=\(s.workspacePath)\nagent=\(s.primaryAgent)\nimage=\(s.image)\nstatus=\(s.status)\nerror=\(s.errorMessage ?? "-")"
                  model.copyText(txt, toastMessage: model.L("已复制会话详情", "Copied session detail"))
                },
                copyLabel: model.L("复制", "Copy"),
                fields: [
                  ("Session", s.sessionId),
                  ("Workspace", s.workspacePath),
                  ("Agent", "\(s.primaryAgent) (\(s.mode))"),
                  ("Profile", s.profile),
                  ("Image", s.image),
                  ("Runtime", s.runtime),
                  ("Started", formatAbsISO(s.startedAt)),
                  ("Ended", s.endedAt.map(formatAbsISO) ?? "running"),
                  ("Exit", s.exitCode.map(String.init) ?? "-"),
                  ("Error", s.errorMessage ?? ""),
                ]
              ) {
                HStack {
                  VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                      Text("\(s.workspaceName) · \(s.primaryAgent)")
                        .font(.body.weight(.medium))
                      NativeBadge(
                        text: s.status == "running" ? model.L("运行中", "Running") : (s.status == "error" ? model.L("异常", "Error") : model.L("已退出", "Exited")),
                        color: s.status == "running" ? .green : (s.status == "error" ? .red : .secondary)
                      )
                    }
                    Text("\(s.errorMessage ?? s.image) · \(s.runtime)")
                      .font(.caption)
                      .foregroundStyle(.secondary)
                      .lineLimit(1)
                  }
                  Spacer()
                  if s.status == "running" {
                    Button(model.L("停止", "Stop")) {
                      model.stopSession(sessionId: s.sessionId)
                    }
                    .buttonStyle(NativeDestructiveButtonStyle())
                    .focusEffectDisabled()
                  }
                  Text(formatDuration(s.durationSeconds))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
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

        return NativeSection(model.L("用量趋势", "Usage Activity")) {
          VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
              chartPill(.tokens, label: "Token")
              chartPill(.cost, label: model.L("费用", "Cost"))
              chartPill(.requests, label: model.L("请求", "Requests"))

              Spacer()

              if mh.assistantTurns > 0 {
                HStack(spacing: 8) {
                  Text(model.L("Thinking \(thinkPct)%", "Thinking \(thinkPct)%"))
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
                    ? barTint
                    : barTint.opacity(0.32)
                )
                .cornerRadius(3)
              }

              if let h = hoveredHour,
                let bucket = buckets.first(where: { $0.hour == h })
              {
                RuleMark(x: .value("Hovered", h))
                  .foregroundStyle(NativePalette.border.opacity(0.8))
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
                  .foregroundStyle(NativePalette.border.opacity(0.75))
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
                      RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(barTint)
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
                        RoundedRectangle(cornerRadius: 2, style: .continuous)
                          .fill(NativePalette.surfaceSubtle)
                        RoundedRectangle(cornerRadius: 2, style: .continuous)
                          .fill(barTint.opacity(0.85))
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
          Text(String(format: "%02d:00 – %02d:59", bucket.hour, bucket.hour))
            .font(.caption2.weight(.semibold).monospacedDigit())
            .foregroundStyle(NativePalette.textPrimary)
          HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 2, style: .continuous)
              .fill(barTint)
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
        .background(NativePalette.surface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
          RoundedRectangle(cornerRadius: 8, style: .continuous)
            .strokeBorder(NativePalette.border, lineWidth: 0.6)
        )
        .shadow(color: .black.opacity(0.12), radius: 8, y: 3)
      }

      private func chartPill(_ metric: MainUsageChartMetric, label: String) -> some View {
        let selected = chartMetric == metric
        return Button {
          withAnimation(.snappy(duration: 0.14)) {
            chartMetric = metric
          }
        } label: {
          Text(label)
            .font(.caption.weight(selected ? .semibold : .medium))
            .foregroundStyle(selected ? NativePalette.textPrimary : NativePalette.textSecondary)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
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
  }

  // MARK: - Skill & MCP

  private enum MainExtChartMetric: String, CaseIterable, Identifiable {
    case all
    case mcp
    case skill
    var id: String { rawValue }
  }

  private struct MonitorExtensionsPane: View {
    @Bindable var model: NativeAppModel
    let data: MonitorResponse
    @State private var chartMetric: MainExtChartMetric = .all
    @State private var hoveredHour: Int? = nil

    private var barTint: Color {
      switch chartMetric {
      case .skill: return Color(red: 0.56, green: 0.34, blue: 0.88)
      case .mcp: return NativePalette.accent
      case .all: return Color(red: 0.38, green: 0.44, blue: 0.92)
      }
    }

    private func metricValue(for bucket: MonitorHourlyBucket) -> Int {
      switch chartMetric {
      case .skill: return bucket.skillCalls
      case .mcp: return bucket.mcpCalls
      case .all: return bucket.skillCalls + bucket.mcpCalls
      }
    }

    var body: some View {
      VStack(alignment: .leading, spacing: NativeMetrics.sectionSpacing) {
        #if canImport(Charts)
          extChartSection
        #endif

        NativeSection(model.L("Skill 使用", "Skills Used")) {
          if data.skills.isEmpty {
            NativeEmptyCardRow(text: model.L("当前时间段还没有用过 Skill", "No skills used in this window"))
          } else {
            ForEach(Array(data.skills.prefix(20).enumerated()), id: \.offset) { idx, sk in
              if idx > 0 { Divider() }
              HStack {
                Text(sk.name).font(.callout.monospaced())
                if let sub = sk.subtitle {
                  NativeBadge(text: sub, color: .secondary)
                }
                Spacer()
                NativeBadge(text: "\(sk.count)×", color: Color(red: 0.56, green: 0.34, blue: 0.88))
                Text(formatRelISO(sk.lastUsedAt))
                  .font(.caption.monospacedDigit())
                  .foregroundStyle(.secondary)
                  .frame(width: 44, alignment: .trailing)
              }
              .padding(.horizontal, NativeMetrics.rowPadH)
              .padding(.vertical, 9)
            }
          }
        }

        NativeSection(model.L("MCP 工具调用", "MCP Tool Calls")) {
          if data.mcpTools.isEmpty {
            NativeEmptyCardRow(text: model.L("暂无 MCP 调用记录", "No MCP calls yet"))
          } else {
            ForEach(Array(data.mcpTools.prefix(30).enumerated()), id: \.offset) { idx, m in
              if idx > 0 { Divider() }
              HStack {
                VStack(alignment: .leading, spacing: 2) {
                  HStack(spacing: 6) {
                    Text(m.name).font(.callout.monospaced())
                    if m.errorCount > 0 {
                      NativeBadge(text: "\(m.errorCount) err", color: .red)
                    }
                  }
                  if let sub = m.subtitle {
                    Text(sub).font(.caption).foregroundStyle(.secondary)
                  }
                }
                Spacer()
                NativeBadge(text: "\(m.count)×", color: .secondary)
                Text(formatRelISO(m.lastUsedAt))
                  .font(.caption.monospacedDigit())
                  .foregroundStyle(.secondary)
                  .frame(width: 44, alignment: .trailing)
              }
              .padding(.horizontal, NativeMetrics.rowPadH)
              .padding(.vertical, 9)
            }
          }
        }
      }
    }

    #if canImport(Charts)
      private var extChartSection: some View {
        let buckets = data.hourlyUsage
        let maxVal = buckets.map(metricValue).max() ?? 0
        let topItems: [(name: String, count: Int, tag: String)] = {
          switch chartMetric {
          case .skill:
            return data.skills.prefix(4).map { ($0.name, $0.count, "Skill") }
          case .mcp:
            return data.mcpTools.prefix(4).map { ($0.name, $0.count, $0.subtitle ?? "MCP") }
          case .all:
            let merged = data.skills.map { ($0.name, $0.count, "Skill") }
              + data.mcpTools.map { ($0.name, $0.count, $0.subtitle ?? "MCP") }
            return Array(merged.sorted { $0.1 > $1.1 }.prefix(4))
          }
        }()
        let maxItemCount = Double(topItems.map(\.count).max() ?? 1)

        return NativeSection(model.L("Skill · MCP 调用趋势", "Skill & MCP Activity")) {
          VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
              extPill(.all, label: model.L("全部", "All"))
              extPill(.mcp, label: "MCP (\(data.totals.mcpCalls))")
              extPill(.skill, label: "Skill (\(data.totals.skillCalls))")
              Spacer()
            }

            Chart {
              ForEach(buckets, id: \.hour) { bucket in
                let isHovered = hoveredHour == bucket.hour
                BarMark(
                  x: .value("Hour", bucket.hour),
                  y: .value("Calls", metricValue(for: bucket)),
                  width: .fixed(13)
                )
                .foregroundStyle(
                  hoveredHour == nil || isHovered
                    ? barTint
                    : barTint.opacity(0.32)
                )
                .cornerRadius(3)
              }

              if let h = hoveredHour,
                let bucket = buckets.first(where: { $0.hour == h })
              {
                RuleMark(x: .value("Hovered", h))
                  .foregroundStyle(NativePalette.border.opacity(0.8))
                  .lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 2]))
                  .annotation(
                    position: .top,
                    spacing: 6,
                    overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))
                  ) {
                    VStack(alignment: .leading, spacing: 4) {
                      Text(String(format: "%02d:00 – %02d:59", bucket.hour, bucket.hour))
                        .font(.caption2.weight(.semibold).monospacedDigit())
                      Text("Skill \(bucket.skillCalls) · MCP \(bucket.mcpCalls)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(NativePalette.textSecondary)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(NativePalette.surface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(
                      RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(NativePalette.border, lineWidth: 0.6)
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
                  .foregroundStyle(NativePalette.border.opacity(0.75))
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
            .frame(height: 140)

            if !topItems.isEmpty {
              Divider()
              VStack(alignment: .leading, spacing: 7) {
                ForEach(Array(topItems.enumerated()), id: \.offset) { _, item in
                  let ratio = max(0.03, min(1.0, maxItemCount > 0 ? Double(item.count) / maxItemCount : 0))
                  VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                      RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(barTint)
                        .frame(width: 7, height: 7)
                      Text(item.name)
                        .font(.caption.monospaced())
                        .foregroundStyle(NativePalette.textPrimary)
                        .lineLimit(1)
                      NativeBadge(text: item.tag, color: .secondary)
                      Spacer()
                      Text("\(item.count)×")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(NativePalette.textSecondary)
                    }
                    GeometryReader { barGeo in
                      ZStack(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 2, style: .continuous)
                          .fill(NativePalette.surfaceSubtle)
                        RoundedRectangle(cornerRadius: 2, style: .continuous)
                          .fill(barTint.opacity(0.85))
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

      private func extPill(_ metric: MainExtChartMetric, label: String) -> some View {
        let selected = chartMetric == metric
        return Button {
          withAnimation(.snappy(duration: 0.14)) {
            chartMetric = metric
          }
        } label: {
          Text(label)
            .font(.caption.weight(selected ? .semibold : .medium))
            .foregroundStyle(selected ? NativePalette.textPrimary : NativePalette.textSecondary)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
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
  }

  // MARK: - Network

  private enum MainNetworkChartMetric: String, CaseIterable, Identifiable {
    case requests
    case bytes
    var id: String { rawValue }
  }

  private struct MonitorNetworkPane: View {
    @Bindable var model: NativeAppModel
    let data: MonitorResponse
    @State private var chartMetric: MainNetworkChartMetric = .requests
    @State private var hoveredHour: Int? = nil

    private var barTint: Color {
      chartMetric == .bytes ? Color(red: 0.08, green: 0.56, blue: 0.68) : NativePalette.accent
    }

    private func metricValue(for bucket: MonitorHourlyBucket) -> Double {
      chartMetric == .bytes ? Double(bucket.networkBytes) : Double(bucket.networkRequests)
    }

    private func formatAxisValue(_ raw: Double) -> String {
      if chartMetric == .requests {
        return String(format: "%.0f", raw)
      }
      if raw <= 0 { return "0" }
      if raw >= 1_048_576 { return String(format: "%.0fM", raw / 1_048_576) }
      if raw >= 1_024 { return String(format: "%.0fK", raw / 1_024) }
      return String(format: "%.0fB", raw)
    }

    var body: some View {
      VStack(alignment: .leading, spacing: NativeMetrics.sectionSpacing) {
        #if canImport(Charts)
          networkChartSection
        #endif
        NativeSection(model.L("访问的网站与连接", "Outbound Connections")) {
          if data.domains.isEmpty {
            NativeEmptyCardRow(text: model.L("还没有联网记录（开代理后自动记录）", "No connections yet (recorded when proxy is on)"))
          } else {
            let topDomains = Array(data.domains.prefix(40))
            ForEach(Array(topDomains.enumerated()), id: \.element.host) { idx, dom in
              if idx > 0 { Divider() }
              let target = dom.host + ((dom.port != nil && dom.port != 53) ? ":\(dom.port!)" : "")
              DebugExpandableRow(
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
                      Text(target).font(.callout.monospaced())
                      NativeBadge(text: dom.kind.uppercased(), color: .secondary)
                      if dom.route?.contains("[TELEMETRY]") == true {
                        NativeBadge(text: model.L("遥测", "Telemetry"), color: NativePalette.accent)
                      }
                      if dom.totalBytes >= 1_048_576 {
                        NativeBadge(
                          text: model.L("高流量 \(formatByteCount(dom.totalBytes))", "High \(formatByteCount(dom.totalBytes))"),
                          color: NativePalette.warning
                        )
                      } else if dom.totalBytes > 0 {
                        NativeBadge(text: formatByteCount(dom.totalBytes), color: .secondary)
                      }
                      if dom.errorCount > 0 {
                        NativeBadge(text: "\(dom.errorCount) err", color: .red)
                      }
                    }
                    if let route = dom.route, !route.isEmpty {
                      Text("→ \(route)")
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    }
                  }
                  Spacer()
                  NativeBadge(text: "\(dom.count)×", color: .secondary)
                  Text(formatRelISO(dom.lastSeenAt))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 44, alignment: .trailing)
                }
              }
            }
          }
        }
      }
    }

    #if canImport(Charts)
      private var networkChartSection: some View {
        let buckets = data.hourlyUsage
        let maxVal = buckets.map(metricValue).max() ?? 0
        var byHost: [String: (count: Int, bytes: Int)] = [:]
        for d in data.domains {
          var acc = byHost[d.host] ?? (0, 0)
          acc.count += d.count
          acc.bytes += d.totalBytes
          byHost[d.host] = acc
        }
        let topHosts = byHost.map { (host: $0.key, count: $0.value.count, bytes: $0.value.bytes) }
          .sorted {
            chartMetric == .bytes && $0.bytes != $1.bytes ? $0.bytes > $1.bytes : $0.count > $1.count
          }
          .prefix(4)
        let maxHostVal = Double(topHosts.map { chartMetric == .bytes ? $0.bytes : $0.count }.max() ?? 1)

        return NativeSection(model.L("网络趋势", "Network Activity")) {
          VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
              netPill(.requests, label: model.L("请求", "Requests"))
              netPill(.bytes, label: model.L("流量", "Traffic"))
              Spacer()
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
                    ? barTint
                    : barTint.opacity(0.32)
                )
                .cornerRadius(3)
              }

              if let h = hoveredHour,
                let bucket = buckets.first(where: { $0.hour == h })
              {
                RuleMark(x: .value("Hovered", h))
                  .foregroundStyle(NativePalette.border.opacity(0.8))
                  .lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 2]))
                  .annotation(
                    position: .top,
                    spacing: 6,
                    overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))
                  ) {
                    VStack(alignment: .leading, spacing: 4) {
                      Text(String(format: "%02d:00 – %02d:59", bucket.hour, bucket.hour))
                        .font(.caption2.weight(.semibold).monospacedDigit())
                      Text(
                        model.L(
                          "\(bucket.networkRequests) 次请求 · \(formatByteCount(bucket.networkBytes))",
                          "\(bucket.networkRequests) reqs · \(formatByteCount(bucket.networkBytes))"
                        )
                      )
                      .font(.caption2.monospacedDigit())
                      .foregroundStyle(NativePalette.textSecondary)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(NativePalette.surface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(
                      RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(NativePalette.border, lineWidth: 0.6)
                    )
                    .shadow(color: .black.opacity(0.12), radius: 8, y: 3)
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
                  .foregroundStyle(NativePalette.border.opacity(0.75))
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
            .frame(height: 140)

            if !topHosts.isEmpty {
              Divider()
              VStack(alignment: .leading, spacing: 7) {
                ForEach(Array(topHosts), id: \.host) { item in
                  let val = Double(chartMetric == .bytes ? item.bytes : item.count)
                  let ratio = max(0.03, min(1.0, maxHostVal > 0 ? val / maxHostVal : 0))
                  VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                      RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(barTint)
                        .frame(width: 7, height: 7)
                      Text(item.host)
                        .font(.caption.monospaced())
                        .foregroundStyle(NativePalette.textPrimary)
                        .lineLimit(1)
                      Spacer()
                      Text(
                        chartMetric == .bytes && item.bytes > 0
                          ? formatByteCount(item.bytes)
                          : model.L("\(item.count) 次", "\(item.count) reqs")
                      )
                      .font(.caption.monospacedDigit())
                      .foregroundStyle(NativePalette.textSecondary)
                    }
                    GeometryReader { barGeo in
                      ZStack(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 2, style: .continuous)
                          .fill(NativePalette.surfaceSubtle)
                        RoundedRectangle(cornerRadius: 2, style: .continuous)
                          .fill(barTint.opacity(0.85))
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

      private func netPill(_ metric: MainNetworkChartMetric, label: String) -> some View {
        let selected = chartMetric == metric
        return Button {
          withAnimation(.snappy(duration: 0.14)) {
            chartMetric = metric
          }
        } label: {
          Text(label)
            .font(.caption.weight(selected ? .semibold : .medium))
            .foregroundStyle(selected ? NativePalette.textPrimary : NativePalette.textSecondary)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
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
  }

  // MARK: - Errors

  private struct MonitorErrorsPane: View {
    @Bindable var model: NativeAppModel
    let data: MonitorResponse

    var body: some View {
      NativeSection(model.L("最近报错", "Recent Errors")) {
        if data.errors.isEmpty {
          NativeEmptyCardRow(text: model.L("当前时间段没有报错", "No errors in this window"))
        } else {
          LazyVStack(spacing: 0) {
            ForEach(Array(data.errors.enumerated()), id: \.offset) { idx, e in
              if idx > 0 { Divider() }
              DebugExpandableRow(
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
                      NativeBadge(text: e.source, color: .red)
                      Text(e.title).font(.body.weight(.medium))
                    }
                    Text((e.workspace.map { "[\($0)] " } ?? "") + (e.detail ?? ""))
                      .font(.caption)
                      .foregroundStyle(.secondary)
                      .lineLimit(1)
                  }
                  Spacer()
                  Text(formatRelISO(e.timestamp))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                }
              }
            }
          }
        }
      }
    }
  }

  // MARK: - Events & Agent Actions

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
        ("tools", model.L("工具", "Tools")),
        ("network", model.L("网络", "Network")),
        ("error", model.L("报错", "Errors")),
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
      return entries
    }

    var body: some View {
      let entries = filteredEntries

      VStack(alignment: .leading, spacing: 10) {
        // Filter chips + compact search + live incremental indicator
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

        NativeSection(model.L("活动与命令日志", "Activity & Commands")) {
          if entries.isEmpty {
            NativeEmptyCardRow(
              text: model.monitorEventSearch.isEmpty
                ? model.L("暂无日志记录", "No logs yet")
                : model.L("没有匹配的命令或日志", "No matching commands or logs")
            )
          } else {
            let visibleItems = Array(entries.prefix(visibleLimit))
            LazyVStack(spacing: 0) {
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
                      "加载更多（还有 \(entries.count - visibleLimit) 条）",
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
        model.setMonitorEventsAutoRefresh(true)
        Task { await model.refreshMonitorActionsIncremental() }
      }
      .onDisappear {
        model.setMonitorEventsAutoRefresh(false)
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
        HStack(spacing: 5) {
          Image(systemName: "magnifyingglass")
            .font(.system(size: 11))
            .foregroundStyle(NativePalette.textTertiary)
          TextField(
            model.L("搜索命令、文件或 Agent…", "Filter commands, files, agent…"),
            text: $model.monitorEventSearch
          )
          .textFieldStyle(.plain)
          .font(.system(size: 11.5))
          if !model.monitorEventSearch.isEmpty {
            Button {
              model.monitorEventSearch = ""
            } label: {
              Image(systemName: "xmark.circle.fill")
                .font(.system(size: 11))
                .foregroundStyle(NativePalette.textTertiary)
            }
            .buttonStyle(.plain)
          }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4.5)
        .frame(width: 196)
        .background(NativePalette.surface, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .overlay(
          RoundedRectangle(cornerRadius: 7, style: .continuous)
            .strokeBorder(NativePalette.border, lineWidth: 1)
        )

        HStack(spacing: 4.5) {
          Circle()
            .fill(NativePalette.success)
            .frame(width: 5.5, height: 5.5)
          Text(model.L("自动同步", "Live"))
            .font(.system(size: 10.5))
            .foregroundStyle(NativePalette.textTertiary)
        }
        .help(model.L("每 3 秒增量读取最新命令与操作", "Incrementally syncs new agent commands every 3s"))
      }
    }

    private func actionRow(_ action: MonitorActionItem) -> some View {
      let entryID = "a:\(action.id)"
      let isExpanded = expandedEntryID == entryID
      let badgeTint = actionBadgeColor(for: action)

      return VStack(alignment: .leading, spacing: 0) {
        Button {
          withAnimation(.snappy(duration: 0.14)) {
            expandedEntryID = isExpanded ? nil : entryID
          }
        } label: {
          HStack(alignment: .top, spacing: 8) {
            Circle()
              .fill(action.ok ? NativePalette.success : NativePalette.danger)
              .frame(width: 6, height: 6)
              .padding(.top, 5)

            Text(action.tool)
              .font(.system(size: 10, weight: .semibold, design: .monospaced))
              .foregroundStyle(badgeTint)
              .padding(.horizontal, 5.5)
              .padding(.vertical, 1.5)
              .background(badgeTint.opacity(0.11), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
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
              Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(NativePalette.textTertiary.opacity(0.8))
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
                Image(systemName: "doc.on.doc")
                  .font(.system(size: 10.5))
                  .foregroundStyle(NativePalette.textSecondary)
                  .frame(width: 22, height: 22)
                  .contentShape(Rectangle())
              }
              .buttonStyle(.plain)
              .help(model.L("复制完整内容", "Copy full text"))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(NativePalette.surfaceSubtle.opacity(0.85), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay(
              RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(NativePalette.border, lineWidth: 0.6)
            )

            // Quiet single-line metadata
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
                Circle()
                  .fill(NativePalette.danger)
                  .frame(width: 5, height: 5)
                  .padding(.top, 4)
                Text(err)
                  .font(.system(size: 11, design: .monospaced))
                  .foregroundStyle(NativePalette.danger)
                  .textSelection(.enabled)
              }
              .padding(.horizontal, 8)
              .padding(.vertical, 5)
              .frame(maxWidth: .infinity, alignment: .leading)
              .background(NativePalette.danger.opacity(0.07), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
          }
          .padding(.leading, 26)
          .padding(.trailing, 12)
          .padding(.bottom, 10)
        }
      }
      .background(isExpanded ? NativePalette.accent.opacity(0.03) : Color.clear)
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
      case "search", "web": return NativePalette.textSecondary
      case "mcp", "skill", "agent": return Color(nsColor: .systemIndigo)
      default: return NativePalette.textSecondary
      }
    }

    private func feedEventRow(_ ev: MonitorFeedItem) -> some View {
      DebugExpandableRow(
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
                color: !ev.ok ? .red : (ev.kind == "skill" ? .accentColor : (ev.kind == "session" ? .green : .secondary))
              )
              Text(ev.title).font(.callout.monospaced()).lineLimit(1)
            }
            if ev.detail != nil || ev.workspace != nil {
              Text((ev.workspace.map { "[\($0)] " } ?? "") + (ev.detail ?? ""))
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
          }
          Spacer()
          Text(formatRelISO(ev.timestamp))
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
        }
      }
    }
  }

  // MARK: - Telemetry OTel Pane

  private struct MonitorOTelPane: View {
    @Bindable var model: NativeAppModel
    let data: MonitorResponse

    private var markedRecords: [MonitorOTelItem] {
      data.otelRecords.filter { $0.markTag != nil }
    }

    private var filtered: [MonitorOTelItem] {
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
          let haystack = [item.eventName, item.summary, item.path, item.workspace ?? "", item.markNote ?? "", item.rawJSON]
            .joined(separator: "\n")
            .lowercased()
          if !haystack.contains(query) { return false }
        }
        return true
      }
    }

    var body: some View {
      VStack(alignment: .leading, spacing: NativeMetrics.sectionSpacing) {
        NativeSection(
          model.L(
            "遥测记录 · \(filtered.count) 条（已标记 \(markedRecords.count)）",
            "Telemetry · \(filtered.count) (\(markedRecords.count) marked)"
          ),
          footer: model.L(
            "仅保存在本机 ~/.agentc/telemetry/otel-raw.jsonl，可标记可疑项并加备注。",
            "Stored locally in ~/.agentc/telemetry/otel-raw.jsonl. Flag suspicious records and add notes."
          )
        ) {
          VStack(spacing: 0) {
            VStack(spacing: 8) {
              HStack(spacing: 8) {
                NativeSegmentedControl(
                  selection: $model.monitorOTelFilter,
                  options: [
                    .init(value: "all", title: model.L("全部", "All")),
                    .init(value: "marked", title: model.L("已标记", "Marked")),
                    .init(value: "suspicious", title: model.L("可疑", "Flagged")),
                    .init(value: "error", title: model.L("错误", "Error")),
                  ]
                )
                .fixedSize(horizontal: true, vertical: false)

                Spacer(minLength: 8)

                Button {
                  copyMarkedRecords()
                } label: {
                  Label(model.L("复制已标记", "Copy Marked"), systemImage: "doc.on.doc")
                }
                .buttonStyle(NativeSecondaryButtonStyle())
                .disabled(markedRecords.isEmpty)

                Button {
                  let rawPath = URL(fileURLWithPath: data.telemetryDir).appendingPathComponent("otel-raw.jsonl").path
                  model.revealPath(FileManager.default.fileExists(atPath: rawPath) ? rawPath : data.telemetryDir)
                } label: {
                  Label(model.L("原始文件", "Raw File"), systemImage: "doc.text")
                }
                .buttonStyle(NativeSecondaryButtonStyle())
              }

              HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                  .font(.caption)
                  .foregroundStyle(.secondary)
                TextField(
                  model.L("搜索事件名、属性、备注或原始 JSON...", "Search event, attribute, note, or raw JSON..."),
                  text: $model.monitorOTelSearch
                )
                .textFieldStyle(.plain)
                .font(.caption)
                if !model.monitorOTelSearch.isEmpty {
                  Button {
                    model.monitorOTelSearch = ""
                  } label: {
                    Image(systemName: "xmark.circle.fill")
                      .font(.caption)
                      .foregroundStyle(.secondary)
                  }
                  .buttonStyle(.plain)
                }
              }
              .padding(.horizontal, 10)
              .frame(height: NativeMetrics.controlHeight)
              .background(NativePalette.surface, in: RoundedRectangle(cornerRadius: NativeMetrics.controlRadius, style: .continuous))
              .overlay(
                RoundedRectangle(cornerRadius: NativeMetrics.controlRadius, style: .continuous)
                  .strokeBorder(NativePalette.border, lineWidth: 1)
              )
            }
            .padding(.horizontal, NativeMetrics.rowPadH)
            .padding(.vertical, 10)

            Divider()

            if filtered.isEmpty {
              NativeEmptyCardRow(
                text: data.otelRecords.isEmpty
                  ? model.L(
                    "暂无 OTel 遥测记录 · 在虚拟机中启动 Claude Code 后会自动通过 otel.internal:4318 采集并显示在此处。",
                    "No OTel records yet · Launch Claude Code in a VM to capture live telemetry via otel.internal:4318."
                  )
                  : model.L("当前筛选条件下无匹配记录", "No records match the current filter")
              )
            } else {
              ForEach(Array(filtered.enumerated()), id: \.element.id) { idx, item in
                if idx > 0 { Divider().padding(.leading, NativeMetrics.rowPadH) }
                OTelExpandableRow(model: model, item: item)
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

    private var sensitiveHints: [(key: String, value: String)] {
      extractSensitiveOTelHints(from: item.rawJSON)
    }

    var body: some View {
      VStack(spacing: 0) {
        HStack(spacing: 10) {
          Button {
            withAnimation(.easeInOut(duration: 0.16)) {
              expanded.toggle()
            }
          } label: {
            HStack(spacing: 8) {
              Image(systemName: expanded ? "chevron.down" : "chevron.right")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(width: 10)

              VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                  NativeBadge(
                    text: item.signalKind.uppercased(),
                    color: item.signalKind == "metrics" ? NativePalette.accent : (item.signalKind == "traces" ? .purple : .secondary)
                  )
                  Text(item.eventName)
                    .font(.callout.monospaced().weight(.medium))
                    .foregroundStyle(NativePalette.textPrimary)
                    .lineLimit(1)
                  if item.isError {
                    NativeBadge(text: model.L("错误", "ERR"), color: NativePalette.danger)
                  }
                  if !sensitiveHints.isEmpty {
                    NativeBadge(
                      text: model.L("敏感字段 ×\(sensitiveHints.count)", "Sensitive ×\(sensitiveHints.count)"),
                      color: NativePalette.warning
                    )
                  }
                  if let tag = item.markTag {
                    NativeBadge(text: markLabel(tag), color: markColor(tag))
                  }
                  if let ws = item.workspace {
                    NativeBadge(text: ws, color: .secondary)
                  }
                }

                HStack(spacing: 6) {
                  Text(item.summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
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
            .foregroundStyle(.secondary)
            .frame(width: 34, alignment: .trailing)
        }
        .padding(.horizontal, NativeMetrics.rowPadH)
        .padding(.vertical, 10)

        if expanded {
          VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
              Text(model.L("备注标记", "Note"))
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
              TextField(
                model.L("输入分析备注（例如：上报设备信息 / 正常心跳）...", "Add analysis note..."),
                text: $noteDraft
              )
              .textFieldStyle(.roundedBorder)
              .font(.caption)

              Button(model.L("保存备注", "Save Note")) {
                model.setOTelMark(
                  id: item.id,
                  tag: item.markTag ?? "investigate",
                  note: noteDraft
                )
                model.showToast(model.L("已保存遥测标记与备注", "Saved mark & note"))
              }
              .buttonStyle(NativeSecondaryButtonStyle())

              if item.markTag != nil || (item.markNote?.isEmpty == false) {
                Button(model.L("清除标记", "Clear")) {
                  noteDraft = ""
                  model.setOTelMark(id: item.id, tag: "", note: "")
                }
                .buttonStyle(NativeSecondaryButtonStyle())
              }

              Button(model.L("复制 JSON", "Copy JSON")) {
                model.copyText(item.rawJSON, toastMessage: model.L("已复制原始 OTLP JSON", "Copied OTLP JSON"))
              }
              .buttonStyle(NativeSecondaryButtonStyle())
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
            .foregroundStyle(.secondary)

            if !sensitiveHints.isEmpty {
              VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                  Image(systemName: "exclamationmark.shield.fill")
                    .font(.caption)
                    .foregroundStyle(NativePalette.warning)
                  Text(model.L("命中的疑似敏感字段", "Matched Potentially Sensitive Fields"))
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(NativePalette.textPrimary)
                }
                ForEach(Array(sensitiveHints.prefix(8).enumerated()), id: \.offset) { _, pair in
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
              .background(NativePalette.warning.opacity(0.08), in: RoundedRectangle(cornerRadius: NativeMetrics.controlRadius, style: .continuous))
              .overlay(
                RoundedRectangle(cornerRadius: NativeMetrics.controlRadius, style: .continuous)
                  .strokeBorder(NativePalette.warning.opacity(0.28), lineWidth: 1)
              )
            }

            let otelLineCount = max(1, item.rawJSON.reduce(into: 1) { if $1 == "\n" { $0 += 1 } })
            let otelHeight = min(340, max(160, CGFloat(otelLineCount) * 15 + 24))
            ScrollView([.vertical, .horizontal]) {
              Text(item.rawJSON)
                .font(.system(size: 11, design: .monospaced))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
            }
            .frame(height: otelHeight)
            .background(NativePalette.surface, in: RoundedRectangle(cornerRadius: NativeMetrics.controlRadius, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: NativeMetrics.controlRadius, style: .continuous))
            .overlay(
              RoundedRectangle(cornerRadius: NativeMetrics.controlRadius, style: .continuous)
                .strokeBorder(NativePalette.border, lineWidth: 1)
            )
          }
          .padding(.horizontal, NativeMetrics.rowPadH)
          .padding(.vertical, 10)
          .background(.quaternary.opacity(0.35))
          .transition(.opacity)
        }
      }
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
        if active {
          model.setOTelMark(id: item.id, tag: "", note: "")
        } else {
          model.setOTelMark(id: item.id, tag: tag, note: item.markNote)
        }
      } label: {
        Text(label)
          .font(.caption2.weight(active ? .semibold : .medium))
          .foregroundStyle(active ? tint : .secondary)
          .padding(.horizontal, 7)
          .padding(.vertical, 3)
          .background(
            active ? tint.opacity(0.14) : Color.clear,
            in: RoundedRectangle(cornerRadius: 5, style: .continuous)
          )
          .overlay(
            RoundedRectangle(cornerRadius: 5, style: .continuous)
              .strokeBorder(active ? tint.opacity(0.45) : NativePalette.border, lineWidth: 1)
          )
      }
      .buttonStyle(.plain)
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
      default: return .secondary
      }
    }
  }

  // MARK: - KPI Card & Expandable Row

  private struct KPICard: View {
    let title: String
    let value: String
    let sub: String
    let accent: Color

    var body: some View {
      VStack(alignment: .leading, spacing: 4) {
        Text(title)
          .font(.caption)
          .foregroundStyle(.secondary)
          .lineLimit(1)
        Text(value)
          .font(.title3.weight(.semibold).monospacedDigit())
          .foregroundStyle(accent)
          .lineLimit(1)
        Text(sub)
          .font(.caption2.monospaced())
          .foregroundStyle(.secondary)
          .lineLimit(1)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(12)
      .background(
        NativePalette.surface,
        in: RoundedRectangle(cornerRadius: NativeMetrics.cardRadius, style: .continuous)
      )
      .overlay(
        RoundedRectangle(cornerRadius: NativeMetrics.cardRadius, style: .continuous)
          .strokeBorder(NativePalette.border, lineWidth: 1)
      )
    }
  }

  private struct DebugExpandableRow<LabelContent: View>: View {
    let copyAction: () -> Void
    let copyLabel: String
    let fieldsProvider: () -> [(String, String)]
    @ViewBuilder let label: () -> LabelContent
    @State private var expanded = false
    @State private var showFullDetailSheet = false

    init(
      copyAction: @escaping () -> Void,
      copyLabel: String,
      fields: @escaping @autoclosure () -> [(String, String)],
      @ViewBuilder label: @escaping () -> LabelContent
    ) {
      self.copyAction = copyAction
      self.copyLabel = copyLabel
      self.fieldsProvider = fields
      self.label = label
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
          withAnimation(.easeInOut(duration: 0.16)) {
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
              Text("Debug Detail")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
              Spacer()
              if !detailFields.isEmpty {
                Button {
                  showFullDetailSheet = true
                } label: {
                  Label("放大查看", systemImage: "arrow.up.left.and.arrow.down.right")
                }
                .buttonStyle(NativeSecondaryButtonStyle())
              }
              Button(copyLabel, action: copyAction)
                .buttonStyle(NativeSecondaryButtonStyle())
            }

            if !metaFields.isEmpty {
              Grid(alignment: .topLeading, horizontalSpacing: 12, verticalSpacing: 4) {
                ForEach(Array(metaFields.enumerated()), id: \.offset) { _, pair in
                  GridRow {
                    Text(pair.0)
                      .font(.caption.monospaced())
                      .foregroundStyle(.secondary)
                    Text(pair.1)
                      .font(.caption.monospaced())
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
                  .foregroundStyle(.secondary)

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
                    NativePalette.surface,
                    in: RoundedRectangle(cornerRadius: NativeMetrics.controlRadius, style: .continuous)
                  )
                  .clipShape(RoundedRectangle(cornerRadius: NativeMetrics.controlRadius, style: .continuous))
                  .overlay(
                    RoundedRectangle(cornerRadius: NativeMetrics.controlRadius, style: .continuous)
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
                      NativePalette.surface,
                      in: RoundedRectangle(cornerRadius: NativeMetrics.controlRadius, style: .continuous)
                    )
                    .overlay(
                      RoundedRectangle(cornerRadius: NativeMetrics.controlRadius, style: .continuous)
                        .strokeBorder(NativePalette.border, lineWidth: 1)
                    )
                }
              }
            }
          }
          .padding(.horizontal, NativeMetrics.rowPadH)
          .padding(.vertical, 10)
          .background(.quaternary.opacity(0.35))
          .transition(.opacity)
          .sheet(isPresented: $showFullDetailSheet) {
            let resolvedFields = nonEmptyFields(from: fieldsProvider())
            let metaFields = resolvedFields.filter { !isLongDetailField($0) }
            let detailFields = resolvedFields.filter { isLongDetailField($0) }
            VStack(alignment: .leading, spacing: 12) {
              HStack {
                Text("Debug Detail")
                  .font(.headline)
                Spacer()
                Button(copyLabel, action: copyAction)
                  .buttonStyle(NativeSecondaryButtonStyle())
                Button("关闭") {
                  showFullDetailSheet = false
                }
                .buttonStyle(NativePrimaryButtonStyle())
                .keyboardShortcut(.cancelAction)
              }

              if !metaFields.isEmpty {
                Grid(alignment: .topLeading, horizontalSpacing: 12, verticalSpacing: 4) {
                  ForEach(Array(metaFields.enumerated()), id: \.offset) { _, pair in
                    GridRow {
                      Text(pair.0)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                      Text(pair.1)
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                  }
                }
                .padding(10)
                .background(
                  NativePalette.surface,
                  in: RoundedRectangle(cornerRadius: NativeMetrics.controlRadius, style: .continuous)
                )
                .overlay(
                  RoundedRectangle(cornerRadius: NativeMetrics.controlRadius, style: .continuous)
                    .strokeBorder(NativePalette.border, lineWidth: 1)
                )
              }

              ScrollView([.vertical, .horizontal]) {
                VStack(alignment: .leading, spacing: 12) {
                  ForEach(Array(detailFields.enumerated()), id: \.offset) { _, pair in
                    VStack(alignment: .leading, spacing: 4) {
                      Text(pair.0)
                        .font(.caption.monospaced().weight(.semibold))
                        .foregroundStyle(.secondary)
                      Text(pair.1)
                        .font(.system(size: 12, design: .monospaced))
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
              .background(
                NativePalette.surface,
                in: RoundedRectangle(cornerRadius: NativeMetrics.controlRadius, style: .continuous)
              )
              .clipShape(RoundedRectangle(cornerRadius: NativeMetrics.controlRadius, style: .continuous))
              .overlay(
                RoundedRectangle(cornerRadius: NativeMetrics.controlRadius, style: .continuous)
                  .strokeBorder(NativePalette.border, lineWidth: 1)
              )
            }
            .padding(18)
            .frame(minWidth: 640, idealWidth: 720, minHeight: 420, idealHeight: 500)
            .background(NativePalette.canvas)
          }
        }
      }
    }
  }

  // MARK: - Formatters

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

  private func formatDuration(_ secs: Int) -> String {
    if secs < 60 { return "\(secs)s" }
    if secs < 3600 { return "\(secs / 60)m" }
    return "\(secs / 3600)h\((secs % 3600) / 60)m"
  }

  @MainActor
  private enum MonitorDateFormatters {
    static let isoFractional: ISO8601DateFormatter = {
      let f = ISO8601DateFormatter()
      f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
      return f
    }()
    static let isoBasic: ISO8601DateFormatter = {
      let f = ISO8601DateFormatter()
      f.formatOptions = [.withInternetDateTime]
      return f
    }()
    static let absDisplay: DateFormatter = {
      let df = DateFormatter()
      df.dateFormat = "yyyy-MM-dd HH:mm:ss"
      return df
    }()
  }

  @MainActor
  private func parseISODate(_ iso: String?) -> Date? {
    guard let iso, !iso.isEmpty else { return nil }
    if iso.contains(".") {
      return MonitorDateFormatters.isoFractional.date(from: iso)
        ?? MonitorDateFormatters.isoBasic.date(from: iso)
    }
    return MonitorDateFormatters.isoBasic.date(from: iso)
      ?? MonitorDateFormatters.isoFractional.date(from: iso)
  }

  @MainActor
  private func formatRelISO(_ iso: String?) -> String {
    guard let d = parseISODate(iso) else { return "-" }
    let diff = max(0, Int(Date().timeIntervalSince(d)))
    if diff < 60 { return "\(diff)s" }
    if diff < 3600 { return "\(diff / 60)m" }
    if diff < 86400 { return "\(diff / 3600)h" }
    return "\(diff / 86400)d"
  }

  @MainActor
  private func formatAbsISO(_ iso: String?) -> String {
    guard let d = parseISODate(iso) else { return iso ?? "-" }
    return MonitorDateFormatters.absDisplay.string(from: d)
  }

  private func extractSensitiveOTelHints(from rawJSON: String) -> [(key: String, value: String)] {
    guard let data = rawJSON.data(using: .utf8),
      let obj = try? JSONSerialization.jsonObject(with: data)
    else { return [] }

    let sensitiveTokens = [
      "email", "organization", "org_id", "org.id", "account",
      "device", "machine", "hostname", "host.name", "client_ip",
      "ip_address", "locale", "timezone", "cwd", "working_dir",
      "mac_address", "serial", "user.id", "user_id",
    ]
    var hits: [(key: String, value: String)] = []
    var seen = Set<String>()

    func matchesSensitiveKey(_ key: String) -> Bool {
      let lower = key.lowercased()
      return sensitiveTokens.contains { lower.contains($0) }
    }

    func record(_ key: String, _ value: String) {
      let clean = value.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !clean.isEmpty, hits.count < 12 else { return }
      let dedupe = "\(key)=\(clean)"
      if seen.insert(dedupe).inserted {
        hits.append((key, clean.count > 120 ? String(clean.prefix(117)) + "..." : clean))
      }
    }

    func walk(_ node: Any, depth: Int) {
      guard depth < 10, hits.count < 12 else { return }
      if let dict = node as? [String: Any] {
        if let attrKey = dict["key"] as? String,
          let valObj = dict["value"] as? [String: Any],
          matchesSensitiveKey(attrKey)
        {
          if let s = valObj["stringValue"] as? String {
            record(attrKey, s)
          } else if let n = valObj["intValue"] {
            record(attrKey, "\(n)")
          }
        }
        for (k, v) in dict {
          if matchesSensitiveKey(k) {
            if let s = v as? String {
              record(k, s)
            } else if let n = v as? NSNumber {
              record(k, n.stringValue)
            }
          }
          walk(v, depth: depth + 1)
        }
      } else if let arr = node as? [Any] {
        for item in arr {
          walk(item, depth: depth + 1)
        }
      }
    }

    walk(obj, depth: 0)
    return hits
  }
#endif
