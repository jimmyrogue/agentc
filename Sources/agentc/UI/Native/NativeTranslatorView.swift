#if os(macOS) && canImport(SwiftUI) && canImport(AppKit)
  import AgentIsolation
  #if canImport(Charts)
    import Charts
  #endif
  import SwiftUI

  private enum ExtensionChartMetric: String, CaseIterable, Identifiable {
    case all
    case translations
    case redactions
    case latency
    var id: String { rawValue }
  }

  private enum ExtensionRecordFilter: String, CaseIterable, Identifiable {
    case all
    case translate
    case redact
    case notify
    case errors
    var id: String { rawValue }
  }

  struct NativeTranslatorView: View {
    @Bindable var model: NativeAppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    // Overview chart & activity filter state
    @State private var chartMetric: ExtensionChartMetric = .all
    @State private var hoveredHour: Int? = nil
    @State private var recordFilter: ExtensionRecordFilter = .all
    @State private var recordSearch: String = ""
    @State private var recordLimit: Int = 30

    // Translator draft state
    @State private var providerId: String = "glm"
    @State private var apiUrl: String = ""
    @State private var modelId: String = ""
    @State private var apiKey: String = ""
    @State private var showAPIKey: Bool = false
    @State private var reasoningEffort: String = "low"
    @State private var timeoutSeconds: Int = 60

    @State private var inputLanguage: String = "cn"
    @State private var promptLanguage: String = "en"
    @State private var claudeLanguage: String = "same-as-prompt"
    @State private var outputLanguage: String = "cn"
    @State private var outputMode: String = "display-only"
    @State private var outputTrigger: String = "final"

    @State private var showAdvanced: Bool = false
    @State private var didSyncInitial: Bool = false
    @FocusState private var isKeyFocused: Bool

    // Privacy custom words & Try-it state
    @State private var maskedWords: [String] = []
    @State private var privacyTryInput: String = ""

    private static let clockFormatter: DateFormatter = {
      let f = DateFormatter()
      f.dateFormat = "HH:mm:ss"
      return f
    }()

    private enum DirectionPreset: String, Hashable {
      case zhEn
      case autoEn
      case jpEn
      case inputOnly
      case custom
    }

    private var currentDirectionPreset: DirectionPreset {
      if inputLanguage == "cn", promptLanguage == "en",
        claudeLanguage == "same-as-prompt", outputLanguage == "cn"
      {
        return .zhEn
      }
      if inputLanguage == "auto", promptLanguage == "en",
        claudeLanguage == "same-as-prompt", outputLanguage == "cn"
      {
        return .autoEn
      }
      if inputLanguage == "jp", promptLanguage == "en",
        claudeLanguage == "same-as-prompt", outputLanguage == "jp"
      {
        return .jpEn
      }
      if inputLanguage == "cn", promptLanguage == "en",
        claudeLanguage == "same-as-prompt", outputLanguage == "same-as-claude"
      {
        return .inputOnly
      }
      return .custom
    }

    private var draftConfig: TranslatorConfig {
      TranslatorConfig(
        enabled: model.translatorConfig.enabled,
        providerId: providerId,
        apiUrl: apiUrl,
        model: modelId,
        apiKey: apiKey,
        reasoningEffort: reasoningEffort,
        timeoutSeconds: timeoutSeconds,
        inputLanguage: inputLanguage,
        promptLanguage: promptLanguage,
        claudeLanguage: claudeLanguage,
        outputLanguage: outputLanguage,
        outputMode: outputMode,
        outputTrigger: outputTrigger,
        updatedAt: model.translatorConfig.updatedAt
      ).normalized()
    }

    private var hasUnsavedTranslatorChanges: Bool {
      let saved = model.translatorConfig.normalized()
      let draft = draftConfig
      return saved.providerId != draft.providerId
        || saved.apiUrl != draft.apiUrl
        || saved.model != draft.model
        || saved.apiKey != draft.apiKey
        || saved.reasoningEffort != draft.reasoningEffort
        || saved.timeoutSeconds != draft.timeoutSeconds
        || saved.inputLanguage != draft.inputLanguage
        || saved.promptLanguage != draft.promptLanguage
        || saved.claudeLanguage != draft.claudeLanguage
        || saved.outputLanguage != draft.outputLanguage
        || saved.outputMode != draft.outputMode
        || saved.outputTrigger != draft.outputTrigger
    }

    private var enabledExtensionsCount: Int {
      [
        model.translatorConfig.enabled,
        model.extensionsConfig.privacy.enabled,
        model.extensionsConfig.statusLine.enabled,
        model.extensionsConfig.notifications.enabled,
      ].filter { $0 }.count
    }

    private var enabledStatusLineItemsCount: Int {
      let sl = model.extensionsConfig.statusLine
      return [sl.showModel, sl.showGit, sl.showContext, sl.showRateLimits, sl.showCost, sl.showRegion]
        .filter { $0 }.count
    }

    private var livePrivacyPreviewConfig: PrivacyRedactionConfig {
      var cfg = model.extensionsConfig.privacy
      cfg.enabled = true
      cfg.maskedWords = maskedWords
      return cfg.normalized()
    }

    var body: some View {
      ZStack(alignment: .top) {
        NativePalette.canvas
          .ignoresSafeArea()

        ScrollView(.vertical) {
          VStack(alignment: .leading, spacing: NativeMetrics.sectionSpacing) {
            NativeUnderlineTabBar(
              selection: $model.extensionsTab,
              options: [
                .init(value: .overview, title: model.L("概览", "Overview")),
                .init(value: .translator, title: model.L("双向翻译", "Translator")),
                .init(value: .privacy, title: model.L("隐私脱敏", "Privacy")),
                .init(value: .statusLine, title: model.L("状态条", "Status Line")),
                .init(value: .notifications, title: model.L("桌面通知", "Notifications")),
              ],
              horizontalPadding: 0,
              height: 42
            ) {
              extensionToolbarControls
            }
            .padding(.top, 6)

            kpiSummaryStrip

            Group {
              switch model.extensionsTab {
              case .overview:
                overviewTabBody
              case .translator:
                translatorTabBody
              case .privacy:
                privacyTabBody
              case .statusLine:
                statusLineTabBody
              case .notifications:
                notificationsTabBody
              }
            }
            .id(model.extensionsTab)
            .transition(.opacity)
          }
          .padding(.horizontal, NativeMetrics.pagePadding)
          .padding(.bottom, NativeMetrics.pagePadding)
          .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        }
        .scrollContentBackground(.hidden)
        .clipped()
        .animation(
          reduceMotion ? NativeMotion.reducedFade : NativeMotion.contentSwap,
          value: model.extensionsTab
        )
      }
      .onAppear {
        model.reloadTranslatorConfig()
        syncFromModel(force: !didSyncInitial)
      }
      .onChange(of: model.translatorConfig) { _, _ in
        if !hasUnsavedTranslatorChanges {
          syncTranslatorFromModel()
        }
      }
      .onChange(of: model.extensionsConfig) { _, _ in
        let saved = model.extensionsConfig.privacy.normalized().maskedWords
        if maskedWords != saved {
          maskedWords = saved
        }
      }
    }

    // MARK: - Toolbar Controls

    private var extensionToolbarControls: some View {
      HStack(spacing: 8) {
        NativeSegmentedControl(
          selection: $model.extensionsWindow,
          options: [
            .init(value: "24h", title: "24h"),
            .init(value: "7d", title: model.L("7天", "7d")),
            .init(value: "all", title: model.L("全部", "All")),
          ]
        )
        .onChange(of: model.extensionsWindow) { _, _ in
          model.refreshExtensionsStats()
        }

        Button {
          model.reloadTranslatorConfig()
        } label: {
          PhosphorIcon(.arrowsClockwise, size: 13)
        }
        .buttonStyle(NativeIconButtonStyle())
        .help(model.L("刷新统计", "Refresh Stats"))

        NativeMenuButton(
          dialogTitle: model.L("扩展记录", "Extension Logs"),
          entries: {
            [
              .item(
                model.L("在访达中显示记录文件", "Reveal Activity File"),
                systemImage: "folder"
              ) {
                model.revealPath(ClaudeExtensionActivityStore.defaultFileURL.deletingLastPathComponent().path)
              },
              .divider,
              .item(
                model.L("清空活动记录", "Clear Activity Logs"),
                destructive: true,
                systemImage: "trash"
              ) {
                model.clearExtensionsActivity()
              },
            ]
          }
        ) {
          HStack(spacing: 5) {
            PhosphorIcon(.slidersHorizontal, size: 12)
              .foregroundStyle(NativePalette.textSecondary)
            Text(model.L("操作", "Actions"))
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

    // MARK: - Unified 4-Cell KPI Summary Strip (matching NativeMonitorView)

    private var kpiSummaryStrip: some View {
      let stats = model.extensionsStats
      let transEnabled = model.translatorConfig.enabled
      let privEnabled = model.extensionsConfig.privacy.enabled
      let slEnabled = model.extensionsConfig.statusLine.enabled
      let notifEnabled = model.extensionsConfig.notifications.enabled

      return HStack(spacing: 0) {
        NativeKPICell(
          title: model.L("双向翻译", "Translations"),
          value: compactCount(stats.totalTranslations),
          subtitle: transEnabled
            ? (stats.avgTranslationLatencyMs > 0
              ? model.L("已开 · 均 \(stats.avgTranslationLatencyMs)ms", "On · avg \(stats.avgTranslationLatencyMs)ms")
              : model.L("已开 · \(model.translatorConfig.model.isEmpty ? "待配置" : model.translatorConfig.model)", "On · ready"))
            : model.L("未开启", "Off"),
          valueColor: stats.translationErrors > 0 ? NativePalette.danger : NativePalette.textPrimary,
          isSelected: model.extensionsTab == .translator
        ) {
          model.extensionsTab = .translator
        }

        Rectangle().fill(NativePalette.border).frame(width: 1)

        NativeKPICell(
          title: model.L("隐私脱敏", "Redacted"),
          value: compactCount(stats.totalRedactedItems),
          subtitle: privEnabled
            ? model.L("已开 · \(stats.totalRedactionEvents) 次拦截", "On · \(stats.totalRedactionEvents) prompts")
            : model.L("未开启", "Off"),
          valueColor: stats.totalRedactedItems > 0 ? NativePalette.success : NativePalette.textPrimary,
          isSelected: model.extensionsTab == .privacy
        ) {
          model.extensionsTab = .privacy
        }

        Rectangle().fill(NativePalette.border).frame(width: 1)

        NativeKPICell(
          title: model.L("终端状态条", "Status Line"),
          value: slEnabled ? "\(enabledStatusLineItemsCount)/6" : model.L("未开", "Off"),
          subtitle: slEnabled
            ? model.L("自动托管中", "Auto-managed")
            : model.L("点击启用", "Click to enable"),
          valueColor: NativePalette.textPrimary,
          isSelected: model.extensionsTab == .statusLine
        ) {
          model.extensionsTab = .statusLine
        }

        Rectangle().fill(NativePalette.border).frame(width: 1)

        NativeKPICell(
          title: model.L("桌面通知", "Notifications"),
          value: compactCount(stats.totalNotifications),
          subtitle: notifEnabled
            ? model.L("已开 · ≥\(model.extensionsConfig.notifications.minDurationSeconds)s", "On · ≥\(model.extensionsConfig.notifications.minDurationSeconds)s")
            : model.L("未开启", "Off"),
          valueColor: NativePalette.textPrimary,
          isSelected: model.extensionsTab == .notifications
        ) {
          model.extensionsTab = .notifications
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

    // MARK: - Tab 0: Overview, Charts & Activity Log

    @ViewBuilder
    private var overviewTabBody: some View {
      VStack(alignment: .leading, spacing: NativeMetrics.sectionSpacing) {
        #if canImport(Charts)
          activityChartSection
        #endif

        capabilitiesOverviewSection

        activityRecordsSection
      }
    }

    #if canImport(Charts)
      private var activityChartSection: some View {
        let stats = model.extensionsStats
        let buckets = stats.hourlyBuckets
        let maxVal = buckets.map(chartValue).max() ?? 0

        return NativeSection(model.L("小时级活动趋势", "Hourly Extension Activity")) {
          VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
              NativeFilterChip(title: model.L("全部", "All"), isSelected: chartMetric == .all) {
                chartMetric = .all
              }
              NativeFilterChip(title: model.L("翻译", "Translate"), isSelected: chartMetric == .translations) {
                chartMetric = .translations
              }
              NativeFilterChip(title: model.L("脱敏", "Redacted"), isSelected: chartMetric == .redactions) {
                chartMetric = .redactions
              }
              NativeFilterChip(title: model.L("延迟 (ms)", "Latency"), isSelected: chartMetric == .latency) {
                chartMetric = .latency
              }

              Spacer()

              HStack(spacing: 8) {
                if stats.totalTranslations > 0 {
                  Text(
                    model.L(
                      "入 \(stats.inputTranslations) · 出 \(stats.outputTranslations) · 均 \(stats.avgTranslationLatencyMs)ms",
                      "In \(stats.inputTranslations) · Out \(stats.outputTranslations) · \(stats.avgTranslationLatencyMs)ms"
                    )
                  )
                  .font(.caption2.monospacedDigit())
                  .foregroundStyle(NativePalette.textSecondary)
                }
                if stats.totalRedactedItems > 0 {
                  NativeBadge(
                    text: model.L(
                      "密钥 \(stats.secretHits) · 隐私 \(stats.piiHits) · 词 \(stats.wordHits)",
                      "Key \(stats.secretHits) · PII \(stats.piiHits) · Word \(stats.wordHits)"
                    ),
                    color: NativePalette.success
                  )
                }
                if stats.translationErrors > 0 {
                  NativeBadge(
                    text: model.L("失败 ×\(stats.translationErrors)", "Err ×\(stats.translationErrors)"),
                    color: NativePalette.danger
                  )
                }
              }
            }

            Chart {
              ForEach(buckets) { bucket in
                let isHovered = hoveredHour == bucket.hour
                BarMark(
                  x: .value("Hour", bucket.hour),
                  y: .value("Value", chartValue(for: bucket)),
                  width: .fixed(13)
                )
                .foregroundStyle(
                  hoveredHour == nil || isHovered
                    ? chartTint
                    : chartTint.opacity(0.32)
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
                    chartTooltip(for: bucket)
                  }
              }
            }
            .chartXScale(domain: -0.5...23.5)
            .chartYScale(domain: 0...(maxVal > 0 ? maxVal * 1.2 : 4))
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
                    Text(formatChartAxis(v))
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
            .frame(height: 156)
          }
          .padding(.horizontal, NativeMetrics.rowPadH)
          .padding(.vertical, 12)
        }
      }

      private var chartTint: Color {
        switch chartMetric {
        case .all: NativePalette.accent
        case .translations: NativePalette.agentClaude
        case .redactions: NativePalette.success
        case .latency: NativePalette.warning
        }
      }

      private func chartValue(for bucket: ClaudeExtensionHourlyBucket) -> Double {
        switch chartMetric {
        case .all: Double(bucket.total)
        case .translations: Double(bucket.translations)
        case .redactions: Double(bucket.redactions)
        case .latency: Double(bucket.avgLatencyMs)
        }
      }

      private func formatChartAxis(_ value: Double) -> String {
        if chartMetric == .latency {
          return value >= 1000 ? String(format: "%.1fs", value / 1000) : "\(Int(value.rounded()))ms"
        }
        return compactCount(Int(value.rounded()))
      }

      private func chartTooltip(for bucket: ClaudeExtensionHourlyBucket) -> some View {
        VStack(alignment: .leading, spacing: 2) {
          Text(String(format: "%02d:00 – %02d:59", bucket.hour, bucket.hour))
            .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
            .foregroundStyle(NativePalette.textPrimary)
          Text(
            model.L(
              "翻译 \(bucket.translations) · 脱敏 \(bucket.redactions) · 通知 \(bucket.notifications)",
              "Trans \(bucket.translations) · Mask \(bucket.redactions) · Notif \(bucket.notifications)"
            )
          )
          .font(.system(size: 10.5).monospacedDigit())
          .foregroundStyle(NativePalette.textSecondary)
          if bucket.avgLatencyMs > 0 {
            Text(model.L("平均延迟 \(bucket.avgLatencyMs)ms", "Avg latency \(bucket.avgLatencyMs)ms"))
              .font(.system(size: 10.5).monospacedDigit())
              .foregroundStyle(NativePalette.textTertiary)
          }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(NativePalette.surface)
        .clipShape(RoundedRectangle(cornerRadius: NativeMetrics.badgeRadius))
        .overlay(
          RoundedRectangle(cornerRadius: NativeMetrics.badgeRadius)
            .strokeBorder(NativePalette.border, lineWidth: 1)
        )
      }
    #endif

    private var capabilitiesOverviewSection: some View {
      let trans = model.translatorConfig
      let ext = model.extensionsConfig
      return NativeSection(model.L("内置能力开关", "Built-in Capabilities")) {
        capabilityOverviewRow(
          icon: .translate,
          title: model.L("双向翻译", "Bidirectional Translator"),
          subtitle: trans.isConfigured
            ? "\(trans.model) · \(trans.outputTrigger == "final" ? model.L("仅最终答复", "Final only") : trans.outputTrigger)"
            : model.L("尚未配置翻译接口与 API Key", "API endpoint & key not configured yet"),
          isEnabled: Binding(
            get: { model.translatorConfig.enabled },
            set: { newValue in
              var updated = draftConfig
              updated.enabled = newValue
              model.saveTranslatorConfig(updated, showToast: true)
            }
          ),
          onConfigure: { model.extensionsTab = .translator }
        )

        Divider()

        capabilityOverviewRow(
          icon: .shieldCheck,
          title: model.L("隐私脱敏", "Privacy Redaction"),
          subtitle: model.L(
            "密钥 \(ext.privacy.maskSecrets ? "开" : "关") · 隐私 \(ext.privacy.maskPersonalData ? "开" : "关") · 自定义词 \(ext.privacy.maskedWords.count) 条",
            "Secrets \(ext.privacy.maskSecrets ? "On" : "Off") · PII \(ext.privacy.maskPersonalData ? "On" : "Off") · \(ext.privacy.maskedWords.count) custom"
          ),
          isEnabled: Binding(
            get: { model.extensionsConfig.privacy.enabled },
            set: { v in updateExtensions(showToast: true) { $0.privacy.enabled = v } }
          ),
          onConfigure: { model.extensionsTab = .privacy }
        )

        Divider()

        capabilityOverviewRow(
          icon: .terminalWindow,
          title: model.L("终端状态条", "Managed Status Line"),
          subtitle: model.L(
            "两行紧凑显示 · 已勾选 \(enabledStatusLineItemsCount)/6 项，启动会话自动托管",
            "Two-line display · \(enabledStatusLineItemsCount)/6 items enabled, auto-synced"
          ),
          isEnabled: Binding(
            get: { model.extensionsConfig.statusLine.enabled },
            set: { v in updateExtensions(showToast: true) { $0.statusLine.enabled = v } }
          ),
          onConfigure: { model.extensionsTab = .statusLine }
        )

        Divider()

        capabilityOverviewRow(
          icon: .sparkle,
          title: model.L("桌面通知", "Desktop Notifications"),
          subtitle: model.L(
            "长任务 ≥\(ext.notifications.minDurationSeconds)s · 等待确认 \(ext.notifications.notifyOnQuestion ? "开" : "关") · 提示音 \(ext.notifications.playSound ? "开" : "关")",
            "Turns ≥\(ext.notifications.minDurationSeconds)s · Questions \(ext.notifications.notifyOnQuestion ? "On" : "Off") · Sound \(ext.notifications.playSound ? "On" : "Off")"
          ),
          isEnabled: Binding(
            get: { model.extensionsConfig.notifications.enabled },
            set: { v in updateExtensions(showToast: true) { $0.notifications.enabled = v } }
          ),
          onConfigure: { model.extensionsTab = .notifications }
        )
      }
    }

    private func capabilityOverviewRow(
      icon: PhosphorSymbol,
      title: String,
      subtitle: String,
      isEnabled: Binding<Bool>,
      onConfigure: @escaping () -> Void
    ) -> some View {
      HStack(spacing: 12) {
        PhosphorIcon(icon, size: 14)
          .foregroundStyle(isEnabled.wrappedValue ? NativePalette.accent : NativePalette.textTertiary)
          .frame(width: 28, height: 28)
          .background(
            isEnabled.wrappedValue ? NativePalette.accentSubtle : NativePalette.surfaceSubtle,
            in: RoundedRectangle(cornerRadius: NativeMetrics.badgeRadius)
          )

        VStack(alignment: .leading, spacing: 2) {
          Text(title)
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(NativePalette.textPrimary)
          Text(subtitle)
            .font(.caption)
            .foregroundStyle(NativePalette.textSecondary)
            .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)

        Button(model.L("配置", "Configure")) {
          onConfigure()
        }
        .buttonStyle(NativeSecondaryButtonStyle(compact: true))

        Toggle("", isOn: isEnabled)
          .labelsHidden()
          .toggleStyle(.switch)
          .tint(NativePalette.success)
      }
      .padding(.horizontal, NativeMetrics.rowPadH)
      .padding(.vertical, 10)
    }

    private var filteredActivityRecords: [ClaudeExtensionActivityRecord] {
      let query = recordSearch.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
      return model.extensionsStats.records.filter { rec in
        switch recordFilter {
        case .all: break
        case .translate:
          if rec.kind != .translateInput && rec.kind != .translateOutput { return false }
        case .redact:
          if rec.kind != .privacyRedact { return false }
        case .notify:
          if rec.kind != .notification { return false }
        case .errors:
          if rec.ok { return false }
        }
        if !query.isEmpty {
          let haystack = [
            rec.summary,
            rec.workspaceName ?? "",
            rec.model ?? "",
            rec.errorMessage ?? "",
          ].joined(separator: " ").lowercased()
          if !haystack.contains(query) { return false }
        }
        return true
      }
    }

    private var activityRecordsSection: some View {
      let records = filteredActivityRecords
      let visible = Array(records.prefix(recordLimit))

      return NativeSection(
        model.L("最近活动记录", "Recent Activity"),
        headerTrailing: {
          Text(model.L("共 \(records.count) 条", "\(records.count) records"))
            .font(.system(size: 11.5).monospacedDigit())
            .foregroundStyle(NativePalette.textTertiary)
        }
      ) {
        HStack(spacing: 6) {
          NativeFilterChip(title: model.L("全部", "All"), isSelected: recordFilter == .all) {
            recordFilter = .all
          }
          NativeFilterChip(title: model.L("翻译", "Translate"), isSelected: recordFilter == .translate) {
            recordFilter = .translate
          }
          NativeFilterChip(title: model.L("脱敏", "Privacy"), isSelected: recordFilter == .redact) {
            recordFilter = .redact
          }
          NativeFilterChip(title: model.L("通知", "Notify"), isSelected: recordFilter == .notify) {
            recordFilter = .notify
          }
          if model.extensionsStats.translationErrors > 0 || recordFilter == .errors {
            NativeFilterChip(title: model.L("异常", "Errors"), isSelected: recordFilter == .errors) {
              recordFilter = .errors
            }
          }

          Spacer(minLength: 8)

          NativeSearchField(
            placeholder: model.L("搜索模型、项目或摘要…", "Search model, project, summary…"),
            text: $recordSearch
          )
          .frame(width: 210)
        }
        .padding(.horizontal, NativeMetrics.rowPadH)
        .padding(.vertical, 10)

        Divider()

        if visible.isEmpty {
          NativeEmptyState(
            icon: "waveform.path.ecg",
            title: model.L("暂无扩展活动记录", "No Extension Activity Yet"),
            subtitle: model.L(
              "开启翻译、隐私脱敏或桌面通知并在新开 Claude 会话中使用后，这里会自动统计趋势与明细（仅保存元数据，不落盘原始敏感词）。",
              "Activity trends and events appear here once you use Translation, Privacy Redaction, or Notifications in a Claude session."
            ),
            primaryTitle: model.L("配置双向翻译", "Configure Translator"),
            primaryAction: { model.extensionsTab = .translator },
            secondaryTitle: model.L("测试通知", "Test Notification"),
            secondaryAction: { model.sendTestExtensionNotification() }
          )
        } else {
          ForEach(Array(visible.enumerated()), id: \.element.id) { idx, rec in
            if idx > 0 { Divider() }
            activityRecordRow(rec)
          }

          if records.count > visible.count {
            Divider()
            HStack {
              Spacer()
              Button(model.L("加载更多（剩余 \(records.count - visible.count) 条）", "Load more (\(records.count - visible.count) remaining)")) {
                recordLimit += 50
              }
              .buttonStyle(NativeSecondaryButtonStyle(compact: true))
              Spacer()
            }
            .padding(.vertical, 10)
          }
        }
      }
    }

    private func activityRecordRow(_ rec: ClaudeExtensionActivityRecord) -> some View {
      let badge = activityBadgeMeta(for: rec)
      return HStack(spacing: 10) {
        NativeStatusDot(
          color: rec.ok ? NativePalette.success : NativePalette.danger,
          size: 6
        )

        NativeBadge(text: badge.label, color: badge.color)

        VStack(alignment: .leading, spacing: 2) {
          HStack(spacing: 6) {
            Text(rec.summary)
              .font(.system(size: 12.5, weight: .medium))
              .foregroundStyle(NativePalette.textPrimary)
              .lineLimit(1)
            if let ws = rec.workspaceName, !ws.isEmpty {
              Text(ws)
                .font(.system(size: 11))
                .foregroundStyle(NativePalette.textTertiary)
                .lineLimit(1)
            }
          }
          if let err = rec.errorMessage, !err.isEmpty {
            Text(err)
              .font(.caption)
              .foregroundStyle(NativePalette.danger)
              .lineLimit(1)
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)

        if let count = rec.redactedCount, count > 0 {
          Text(model.L("\(count) 处", "\(count) items"))
            .font(.system(size: 11.5, design: .monospaced))
            .foregroundStyle(NativePalette.success)
        } else if let ms = rec.latencyMs, ms > 0 {
          Text("\(ms)ms")
            .font(.system(size: 11.5, design: .monospaced))
            .foregroundStyle(NativePalette.textSecondary)
        }

        Text(Self.clockFormatter.string(from: Date(timeIntervalSince1970: rec.timestamp)))
          .font(.system(size: 11.5).monospacedDigit())
          .foregroundStyle(NativePalette.textTertiary)
          .frame(width: 58, alignment: .trailing)
      }
      .padding(.horizontal, NativeMetrics.rowPadH)
      .padding(.vertical, 9)
    }

    private func activityBadgeMeta(for rec: ClaudeExtensionActivityRecord) -> (label: String, color: Color) {
      if !rec.ok {
        return (model.L("失败", "Error"), NativePalette.danger)
      }
      switch rec.kind {
      case .translateInput:
        return (model.L("输入译英", "Input"), NativePalette.agentClaude)
      case .translateOutput:
        return (model.L("回复译中", "Reply"), NativePalette.accent)
      case .privacyRedact:
        return (model.L("隐私脱敏", "Privacy"), NativePalette.success)
      case .notification:
        return (model.L("桌面通知", "Notify"), NativePalette.warning)
      }
    }

    // MARK: - Tab 1: Translator

    @ViewBuilder
    private var translatorTabBody: some View {
      VStack(alignment: .leading, spacing: NativeMetrics.sectionSpacing) {
        if !model.translatorPluginAvailable {
          NativeCalloutBanner(
            icon: "exclamationmark.triangle.fill",
            tone: NativePalette.warning,
            message: model.L(
              "未找到内嵌扩展插件资源，请重新运行 ./build-app.sh --install。",
              "Bundled extension plugin missing. Rebuild with ./build-app.sh --install."
            )
          )
        }

        apiSection
        behaviorSection
        advancedSection
      }
    }

    private var apiSection: some View {
      NativeSection(
        model.L("翻译接口", "API"),
        footer: model.L(
          "密钥仅保存在本机并由宿主机直连发出，不进入容器，也不走防封代理。",
          "Keys stay on macOS and requests bypass the VM proxy."
        ),
        headerTrailing: {
          HStack(spacing: 8) {
            if hasUnsavedTranslatorChanges {
              Button(model.L("保存", "Save")) {
                saveTranslatorDraft(showFeedback: true)
              }
              .buttonStyle(NativePrimaryButtonStyle(compact: true))
            }

            Button {
              Task { await model.testTranslatorConnection(draftConfig) }
            } label: {
              if model.isTestingTranslator {
                HStack(spacing: 5) {
                  ProgressView().controlSize(.mini)
                  Text(model.L("测试中", "Testing"))
                }
              } else {
                Text(model.L("测试连接", "Test"))
              }
            }
            .buttonStyle(NativeSecondaryButtonStyle(compact: true))
            .disabled(model.isTestingTranslator || !draftConfig.isConfigured)
          }
        }
      ) {
        NativeSettingRow(
          model.L("启用双向翻译", "Enable Translator"),
          subtitle: model.L("自动将中文提示译为英文，并在终端中将回复译回中文", "Translate prompts to English and replies back in terminal")
        ) {
          Toggle(
            "",
            isOn: Binding(
              get: { model.translatorConfig.enabled },
              set: { newValue in
                var updated = draftConfig
                updated.enabled = newValue
                model.saveTranslatorConfig(updated, showToast: true)
              }
            )
          )
          .labelsHidden()
          .toggleStyle(.switch)
          .tint(NativePalette.success)
        }

        Divider()

        NativeSettingRow(model.L("服务商", "Provider")) {
          NativeDropdown(
            selection: Binding(
              get: { providerId },
              set: { applyPreset($0) }
            ),
            options: TranslatorProviderPreset.all.map { p in
              .init(value: p.id, title: model.L(p.nameZh, p.nameEn))
            },
            dialogTitle: model.L("选择服务商", "Provider")
          )
          .frame(width: 280)
        }

        Divider()

        NativeSettingRow(model.L("API 地址", "Endpoint")) {
          NativeTextField(
            "https://.../v1/chat/completions",
            text: $apiUrl,
            monospaced: true,
            onSubmit: { saveTranslatorDraft(showFeedback: true) }
          )
          .frame(width: 340)
        }

        Divider()

        NativeSettingRow(model.L("模型", "Model")) {
          NativeTextField(
            "glm-5.3-flash",
            text: $modelId,
            monospaced: true,
            onSubmit: { saveTranslatorDraft(showFeedback: true) }
          )
          .frame(width: 280)
        }

        Divider()

        NativeSettingRow(model.L("API Key", "API Key")) {
          HStack(spacing: 6) {
            Group {
              if showAPIKey {
                TextField(
                  draftConfig.isLoopbackEndpoint ? model.L("本机可留空", "Optional") : "sk-...",
                  text: $apiKey
                )
              } else {
                SecureField(
                  draftConfig.isLoopbackEndpoint ? model.L("本机可留空", "Optional") : "sk-...",
                  text: $apiKey
                )
              }
            }
            .textFieldStyle(.plain)
            .font(.system(size: 12.5, design: .monospaced))
            .foregroundStyle(NativePalette.textPrimary)
            .focused($isKeyFocused)
            .onSubmit { saveTranslatorDraft(showFeedback: true) }
            .padding(.horizontal, 9)
            .frame(width: 246, height: NativeMetrics.controlHeight)
            .background(
              RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
                .fill(NativePalette.surface)
            )
            .overlay(
              RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
                .strokeBorder(
                  isKeyFocused ? NativePalette.accent.opacity(0.65) : NativePalette.border,
                  lineWidth: isKeyFocused ? 1.25 : 1
                )
            )

            Button {
              showAPIKey.toggle()
            } label: {
              Image(systemName: showAPIKey ? "eye.slash" : "eye")
                .font(.system(size: 12))
                .foregroundStyle(NativePalette.textSecondary)
                .frame(width: 28, height: NativeMetrics.controlHeight)
            }
            .buttonStyle(NativeIconButtonStyle())
            .help(showAPIKey ? model.L("隐藏", "Hide") : model.L("显示", "Show"))
          }
        }

        if let test = model.translatorTestResult {
          Divider()
          HStack(spacing: 8) {
            PhosphorIcon(test.ok ? .checkCircle : .warning, size: 13.5)
              .foregroundStyle(test.ok ? NativePalette.success : NativePalette.danger)
            Text(
              test.ok
                ? "\(test.latencyMs)ms · \(test.sampleTranslation ?? model.L("连接正常", "OK"))"
                : "\(test.latencyMs)ms · \(test.error ?? model.L("测试失败", "Failed"))"
            )
            .font(.system(size: 11.5))
            .foregroundStyle(test.ok ? NativePalette.textSecondary : NativePalette.danger)
            .lineLimit(2)
            .textSelection(.enabled)
            Spacer(minLength: 0)
          }
          .padding(.horizontal, NativeMetrics.rowPadH)
          .padding(.vertical, 8)
        }
      }
    }

    private var behaviorSection: some View {
      NativeSection(
        model.L("翻译方式", "Behavior"),
        footer: model.L(
          "仅改写终端显示，Claude 会话历史保持纯英文；新建 Claude 会话生效。",
          "Display-only by default so Claude's history stays English. Applies to new Claude sessions."
        )
      ) {
        NativeSettingRow(model.L("语言方向", "Direction")) {
          NativeDropdown(
            selection: Binding(
              get: { currentDirectionPreset },
              set: { applyDirectionPreset($0) }
            ),
            options: directionOptions,
            dialogTitle: model.L("语言方向", "Direction")
          )
          .frame(width: 260)
        }

        Divider()

        NativeSettingRow(model.L("回复翻译", "Reply Trigger")) {
          NativeDropdown(
            selection: Binding(
              get: { outputTrigger },
              set: {
                outputTrigger = $0
                saveTranslatorDraft(showFeedback: false)
              }
            ),
            options: [
              .init(value: "final", title: model.L("仅最终答复（推荐）", "Final reply only (Recommended)")),
              .init(value: "auto", title: model.L("每条自动翻译", "Auto every reply")),
              .init(value: "manual", title: model.L("手动点击翻译", "Manual click")),
            ],
            dialogTitle: model.L("回复翻译", "Reply Trigger")
          )
          .frame(width: 260)
        }
      }
    }

    private var advancedSection: some View {
      NativeSection {
        Button {
          NativeMotion.run(NativeMotion.disclosure, reduceMotion: reduceMotion) {
            showAdvanced.toggle()
          }
        } label: {
          HStack(spacing: 8) {
            Text(model.L("高级选项", "Advanced"))
              .font(.system(size: 12.5, weight: .medium))
              .foregroundStyle(NativePalette.textSecondary)
            Spacer()
            Text(advancedSummary)
              .font(.system(size: 11.5, design: .monospaced))
              .foregroundStyle(NativePalette.textTertiary)
              .lineLimit(1)
            NativeDisclosureChevron(isExpanded: showAdvanced)
          }
          .padding(.horizontal, NativeMetrics.rowPadH)
          .frame(height: 36)
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)

        if showAdvanced {
          Divider()

          NativeSettingRow(model.L("推理强度", "Reasoning Effort")) {
            NativeDropdown(
              selection: $reasoningEffort,
              options: [
                .init(value: "default", title: model.L("默认（不发送）", "Default (omit)")),
                .init(value: "low", title: "Low"),
                .init(value: "medium", title: "Medium"),
                .init(value: "high", title: "High"),
              ],
              dialogTitle: model.L("推理强度", "Reasoning Effort")
            )
            .frame(width: 200)
          }

          Divider()

          NativeSettingRow(model.L("超时时间", "Timeout")) {
            NativeDropdown(
              selection: $timeoutSeconds,
              options: [
                .init(value: 30, title: "30s"),
                .init(value: 60, title: "60s"),
                .init(value: 90, title: "90s"),
                .init(value: 120, title: "120s"),
                .init(value: 180, title: "180s"),
              ],
              dialogTitle: model.L("超时时间", "Timeout")
            )
            .frame(width: 200)
          }

          Divider()

          NativeSettingRow(model.L("输出模式", "Output Mode")) {
            NativeDropdown(
              selection: Binding(
                get: { outputMode },
                set: {
                  outputMode = $0
                  saveTranslatorDraft(showFeedback: false)
                }
              ),
              options: [
                .init(value: "display-only", title: model.L("仅界面显示（推荐）", "Display-only (Recommended)")),
                .init(value: "conversation", title: model.L("写入会话历史", "Conversation transcript")),
              ],
              dialogTitle: model.L("输出模式", "Output Mode")
            )
            .frame(width: 200)
          }

          Divider()

          NativeSettingRow(model.L("自定义语言", "Custom Languages")) {
            HStack(spacing: 6) {
              NativeDropdown(
                selection: Binding(
                  get: { inputLanguage },
                  set: {
                    inputLanguage = $0
                    saveTranslatorDraft(showFeedback: false)
                  }
                ),
                options: [
                  .init(value: "cn", title: model.L("入:中", "In:CN")),
                  .init(value: "auto", title: model.L("入:自动", "In:Auto")),
                  .init(value: "en", title: model.L("入:英", "In:EN")),
                  .init(value: "jp", title: model.L("入:日", "In:JP")),
                  .init(value: "fr", title: model.L("入:法", "In:FR")),
                ],
                dialogTitle: model.L("输入语言", "Input")
              )
              .frame(width: 82)

              NativeDropdown(
                selection: Binding(
                  get: { promptLanguage },
                  set: {
                    promptLanguage = $0
                    saveTranslatorDraft(showFeedback: false)
                  }
                ),
                options: [
                  .init(value: "en", title: model.L("送:英", "To:EN")),
                  .init(value: "cn", title: model.L("送:中", "To:CN")),
                  .init(value: "jp", title: model.L("送:日", "To:JP")),
                  .init(value: "fr", title: model.L("送:法", "To:FR")),
                ],
                dialogTitle: model.L("发送语言", "Prompt")
              )
              .frame(width: 82)

              NativeDropdown(
                selection: Binding(
                  get: { outputLanguage },
                  set: {
                    outputLanguage = $0
                    saveTranslatorDraft(showFeedback: false)
                  }
                ),
                options: [
                  .init(value: "cn", title: model.L("显:中", "Out:CN")),
                  .init(value: "en", title: model.L("显:英", "Out:EN")),
                  .init(value: "jp", title: model.L("显:日", "Out:JP")),
                  .init(value: "fr", title: model.L("显:法", "Out:FR")),
                  .init(value: "same-as-claude", title: model.L("显:原文", "Out:Raw")),
                ],
                dialogTitle: model.L("显示语言", "Output")
              )
              .frame(width: 88)
            }
          }
        }
      }
    }

    // MARK: - Tab 2: Privacy Redaction (Native TokenList + Magpie-style Try It)

    @ViewBuilder
    private var privacyTabBody: some View {
      let privacy = model.extensionsConfig.privacy
      let previewResult = PrivacyRedactor.redact(privacyTryInput, config: livePrivacyPreviewConfig)

      VStack(alignment: .leading, spacing: NativeMetrics.sectionSpacing) {
        if !model.translatorPluginAvailable {
          NativeCalloutBanner(
            icon: "exclamationmark.triangle.fill",
            tone: NativePalette.warning,
            message: model.L(
              "未找到内嵌扩展插件资源，请重新运行 ./build-app.sh --install。",
              "Bundled extension plugin missing. Rebuild with ./build-app.sh --install."
            )
          )
        }

        NativeSection(
          model.L("脱敏规则", "Redaction Rules"),
          footer: model.L(
            "发送给翻译接口与 Claude 前在宿主机静默替换为可逆占位符；终端显示时自动还原原文，不污染会话历史。",
            "Silently replaces sensitive text with reversible placeholders on macOS before translation or Claude, and restores originals in terminal display."
          )
        ) {
          NativeSettingRow(
            model.L("启用自动隐私脱敏", "Enable Privacy Redaction"),
            subtitle: model.L("自动静默处理，不打断交互流程", "Automatic silent redaction without confirmation prompts")
          ) {
            Toggle(
              "",
              isOn: Binding(
                get: { privacy.enabled },
                set: { newValue in
                  updateExtensions(showToast: true) { $0.privacy.enabled = newValue }
                }
              )
            )
            .labelsHidden()
            .toggleStyle(.switch)
            .tint(NativePalette.success)
          }

          Divider()

          NativeSettingRow(
            model.L("密钥与凭证", "Secrets & Credentials"),
            subtitle: model.L(
              "私钥块、API Key、JWT、URL 密码、Bearer / Token 赋值",
              "Private keys, API keys, JWTs, URL passwords, Bearer & token fields"
            )
          ) {
            Toggle(
              "",
              isOn: Binding(
                get: { privacy.maskSecrets },
                set: { newValue in
                  updateExtensions(showToast: false) { $0.privacy.maskSecrets = newValue }
                }
              )
            )
            .labelsHidden()
            .toggleStyle(.switch)
            .tint(NativePalette.success)
          }

          Divider()

          NativeSettingRow(
            model.L("个人隐私", "Personal Data"),
            subtitle: model.L(
              "邮箱地址、中国手机号、身份证号、银行卡号（Luhn 校验）",
              "Emails, CN mobile numbers, ID cards, Luhn-checked payment cards"
            )
          ) {
            Toggle(
              "",
              isOn: Binding(
                get: { privacy.maskPersonalData },
                set: { newValue in
                  updateExtensions(showToast: false) { $0.privacy.maskPersonalData = newValue }
                }
              )
            )
            .labelsHidden()
            .toggleStyle(.switch)
            .tint(NativePalette.success)
          }
        }

        NativeSection(
          model.L("自定义敏感词", "Custom Masked Terms"),
          footer: model.L(
            "如公司名、内部域名、项目代号；仅保存在本机，不进入容器。",
            "Company names, internal hosts, codenames. Stored on macOS only."
          ),
          headerTrailing: {
            Text(model.L("共 \(maskedWords.count) 条", "\(maskedWords.count) terms"))
              .font(.system(size: 11.5).monospacedDigit())
              .foregroundStyle(NativePalette.textTertiary)
          }
        ) {
          NativeTokenListEditor(
            items: $maskedWords,
            placeholder: model.L("输入词条后回车（如 internal.company.io）", "Type term and press Return…"),
            addLabel: model.L("添加", "Add"),
            onChange: {
              updateExtensions(showToast: false) { $0.privacy.maskedWords = maskedWords }
            }
          )
          .padding(.horizontal, NativeMetrics.rowPadH)
          .padding(.vertical, 12)
        }

        NativeSection(
          model.L("试一试", "Try It"),
          headerTrailing: {
            HStack(spacing: 8) {
              if !privacyTryInput.isEmpty {
                NativeBadge(
                  text: previewResult.count > 0
                    ? model.L("命中 \(previewResult.count) 处", "\(previewResult.count) redacted")
                    : model.L("未命中", "No matches"),
                  color: previewResult.count > 0 ? NativePalette.success : NativePalette.textTertiary
                )
              }
              Button(model.L("填入示例", "Sample")) {
                let customSample = maskedWords.first ?? "internal.acme.corp"
                privacyTryInput =
                  "用 key sk-proj-9f8e7d6c5b4a32109876543210abcdef 登录 https://admin:s3cr3tPass@\(customSample)，联系 alice@example.com 或 13812345678。"
              }
              .buttonStyle(NativeSecondaryButtonStyle(compact: true))
            }
          }
        ) {
          VStack(alignment: .leading, spacing: 10) {
            NativeTextField(
              model.L("输入或粘贴测试文本，实时查看发往模型前的脱敏结果…", "Paste text to preview redaction…"),
              text: $privacyTryInput,
              monospaced: true
            )

            VStack(alignment: .leading, spacing: 4) {
              Text(model.L("发往模型的内容", "Sent to model"))
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(NativePalette.textTertiary)

              Text(
                privacyTryInput.isEmpty
                  ? model.L("输入内容后将在此实时显示脱敏占位符…", "Redacted preview appears here…")
                  : previewResult.text
              )
              .font(.system(size: 12, design: .monospaced))
              .foregroundStyle(
                privacyTryInput.isEmpty
                  ? NativePalette.textTertiary
                  : NativePalette.textPrimary
              )
              .textSelection(.enabled)
              .frame(maxWidth: .infinity, alignment: .leading)
              .padding(10)
              .background(
                RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
                  .fill(NativePalette.surfaceSubtle)
              )
              .overlay(
                RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
                  .strokeBorder(NativePalette.border, lineWidth: 1)
              )
            }
          }
          .padding(.horizontal, NativeMetrics.rowPadH)
          .padding(.vertical, 12)
        }
      }
    }

    // MARK: - Tab 3: Managed Status Line

    @ViewBuilder
    private var statusLineTabBody: some View {
      let sl = model.extensionsConfig.statusLine
      let preview = statusLinePreviewLines(for: sl)

      VStack(alignment: .leading, spacing: NativeMetrics.sectionSpacing) {
        if !model.statusLineScriptAvailable {
          NativeCalloutBanner(
            icon: "exclamationmark.triangle.fill",
            tone: NativePalette.warning,
            message: model.L(
              "未找到内嵌状态条脚本资源，请重新运行 ./build-app.sh --install。",
              "Bundled status line script missing. Rebuild with ./build-app.sh --install."
            )
          )
        }

        NativeSection(
          model.L("终端状态条", "Managed Status Line"),
          footer: model.L(
            "启动 Claude 会话时自动写入 ~/.claude/settings.json，重装环境或新建账号均可开箱即用；关闭后自动还原原有状态条配置。",
            "Automatically synced to ~/.claude/settings.json on Claude launch; disabling restores any prior custom statusLine."
          )
        ) {
          NativeSettingRow(
            model.L("自动托管状态条", "Enable Managed Status Line"),
            subtitle: model.L("零依赖两行状态条，展示模型、分支、上下文、额度、费用与出口地区", "Two-line zero-dependency status bar for Claude Code")
          ) {
            Toggle(
              "",
              isOn: Binding(
                get: { sl.enabled },
                set: { newValue in
                  updateExtensions(showToast: true) { $0.statusLine.enabled = newValue }
                }
              )
            )
            .labelsHidden()
            .toggleStyle(.switch)
            .tint(NativePalette.success)
          }

          Divider()

          VStack(alignment: .leading, spacing: 5) {
            if !sl.enabled {
              Text(model.L("状态条托管已关闭", "Managed status line is off"))
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(NativePalette.textTertiary)
            } else if preview.line1.isEmpty && preview.line2.isEmpty {
              Text(model.L("请至少开启一个显示项", "Enable at least one item below"))
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(NativePalette.textTertiary)
            } else {
              if !preview.line1.isEmpty {
                Text(preview.line1)
                  .font(.system(size: 12, design: .monospaced))
                  .foregroundStyle(NativePalette.textPrimary)
                  .textSelection(.enabled)
              }
              if !preview.line2.isEmpty {
                Text(preview.line2)
                  .font(.system(size: 12, design: .monospaced))
                  .foregroundStyle(NativePalette.textSecondary)
                  .textSelection(.enabled)
              }
            }
          }
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(.horizontal, 12)
          .padding(.vertical, 11)
          .background(
            RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
              .fill(NativePalette.surfaceSubtle)
          )
          .overlay(
            RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
              .strokeBorder(NativePalette.border, lineWidth: 1)
          )
          .padding(.horizontal, NativeMetrics.rowPadH)
          .padding(.vertical, 12)
        }

        NativeSection(model.L("显示项", "Display Items")) {
          statusLineToggleRow(
            title: model.L("模型与状态", "Model & State"),
            subtitle: model.L("执行状态（READY / THINKING / 工具名）与当前模型及思考深度", "Activity state, model name, and effort level"),
            isOn: Binding(
              get: { sl.showModel },
              set: { v in updateExtensions(showToast: false) { $0.statusLine.showModel = v } }
            )
          )

          Divider()

          statusLineToggleRow(
            title: model.L("Git 分支", "Git Branch"),
            subtitle: model.L("当前分支名与未提交改动标记（*）", "Active branch and dirty indicator (*)"),
            isOn: Binding(
              get: { sl.showGit },
              set: { v in updateExtensions(showToast: false) { $0.statusLine.showGit = v } }
            )
          )

          Divider()

          statusLineToggleRow(
            title: model.L("上下文进度条", "Context Window"),
            subtitle: model.L("可视化进度条、占用百分比与 Token 用量", "Progress bar, percentage, and token usage"),
            isOn: Binding(
              get: { sl.showContext },
              set: { v in updateExtensions(showToast: false) { $0.statusLine.showContext = v } }
            )
          )

          Divider()

          statusLineToggleRow(
            title: model.L("5h / 7d 限额", "5h / 7d Rate Limits"),
            subtitle: model.L("账号剩余额度百分比与重置倒计时", "Remaining quota percentage and reset countdown"),
            isOn: Binding(
              get: { sl.showRateLimits },
              set: { v in updateExtensions(showToast: false) { $0.statusLine.showRateLimits = v } }
            )
          )

          Divider()

          statusLineToggleRow(
            title: model.L("会话费用", "Session Cost"),
            subtitle: model.L("当前会话累计估算花费（$）", "Estimated cost for the current session ($)"),
            isOn: Binding(
              get: { sl.showCost },
              set: { v in updateExtensions(showToast: false) { $0.statusLine.showCost = v } }
            )
          )

          Divider()

          statusLineToggleRow(
            title: model.L("出口地区", "Exit Region"),
            subtitle: model.L("防封网络当前出口国家代码（如 US / JP）", "Active proxy exit country code (e.g. US / JP)"),
            isOn: Binding(
              get: { sl.showRegion },
              set: { v in updateExtensions(showToast: false) { $0.statusLine.showRegion = v } }
            )
          )
        }
      }
    }

    private func statusLineToggleRow(
      title: String,
      subtitle: String,
      isOn: Binding<Bool>
    ) -> some View {
      NativeSettingRow(title, subtitle: subtitle) {
        Toggle("", isOn: isOn)
          .labelsHidden()
          .toggleStyle(.switch)
          .tint(NativePalette.success)
      }
    }

    private func statusLinePreviewLines(for sl: StatusLineConfig) -> (line1: String, line2: String) {
      let sep = " │ "
      var l1: [String] = []
      if sl.showModel {
        l1.append("✻ READY")
        l1.append("Opus 5.5 (Medium)")
      }
      if sl.showGit {
        l1.append("⎇ develop*")
      }
      l1.append("AUTO")
      if sl.showRegion {
        l1.append("US")
      }
      if sl.showCost {
        l1.append("$0.42")
      }

      var l2: [String] = []
      if sl.showContext {
        l2.append("CTX ━━━━──── 49% (236k/1M)")
      }
      if sl.showRateLimits {
        l2.append("5h 58% left ↻2h52m")
        l2.append("7d 90% left ↻5d22h")
      }

      return (l1.joined(separator: sep), l2.joined(separator: sep))
    }

    // MARK: - Tab 4: Desktop Notifications

    @ViewBuilder
    private var notificationsTabBody: some View {
      let notif = model.extensionsConfig.notifications

      VStack(alignment: .leading, spacing: NativeMetrics.sectionSpacing) {
        if !model.translatorPluginAvailable {
          NativeCalloutBanner(
            icon: "exclamationmark.triangle.fill",
            tone: NativePalette.warning,
            message: model.L(
              "未找到内嵌扩展插件资源，请重新运行 ./build-app.sh --install。",
              "Bundled extension plugin missing. Rebuild with ./build-app.sh --install."
            )
          )
        }

        NativeSection(
          model.L("提醒时机", "Triggers"),
          footer: model.L(
            "通过 macOS 原生通知提醒，不干扰终端输出；新建 Claude 会话生效。",
            "Delivered via native macOS notifications without cluttering your terminal. Applies to new Claude sessions."
          ),
          headerTrailing: {
            Button(model.L("发送测试通知", "Send Test")) {
              model.sendTestExtensionNotification()
            }
            .buttonStyle(NativeSecondaryButtonStyle(compact: true))
          }
        ) {
          NativeSettingRow(
            model.L("启用桌面通知", "Enable Notifications"),
            subtitle: model.L("后台执行长任务或等待人工确认时通过系统通知提醒", "Notify on long turns or interactive prompts")
          ) {
            Toggle(
              "",
              isOn: Binding(
                get: { notif.enabled },
                set: { newValue in
                  updateExtensions(showToast: true) { $0.notifications.enabled = newValue }
                }
              )
            )
            .labelsHidden()
            .toggleStyle(.switch)
            .tint(NativePalette.success)
          }

          Divider()

          NativeSettingRow(
            model.L("任务完成提醒", "Task Complete"),
            subtitle: model.L("Claude 单轮执行结束且耗时达到阈值时提醒", "Notify when a Claude turn finishes after the threshold")
          ) {
            Toggle(
              "",
              isOn: Binding(
                get: { notif.notifyOnTurnComplete },
                set: { v in
                  updateExtensions(showToast: false) { $0.notifications.notifyOnTurnComplete = v }
                }
              )
            )
            .labelsHidden()
            .toggleStyle(.switch)
            .tint(NativePalette.success)
          }

          Divider()

          NativeSettingRow(
            model.L("最低耗时阈值", "Min Duration"),
            subtitle: model.L("过滤短问答，仅在长耗时任务完成后推送", "Skip short replies and notify only after longer runs")
          ) {
            NativeDropdown(
              selection: Binding(
                get: { notif.minDurationSeconds },
                set: { v in
                  updateExtensions(showToast: false) { $0.notifications.minDurationSeconds = v }
                }
              ),
              options: [
                .init(value: 0, title: model.L("立即（每次完成）", "Immediate (every turn)")),
                .init(value: 10, title: model.L("10 秒", "10 seconds")),
                .init(value: 15, title: model.L("15 秒（推荐）", "15 seconds (Recommended)")),
                .init(value: 30, title: model.L("30 秒", "30 seconds")),
                .init(value: 60, title: model.L("60 秒", "60 seconds")),
              ],
              dialogTitle: model.L("最低耗时阈值", "Min Duration")
            )
            .frame(width: 220)
          }

          Divider()

          NativeSettingRow(
            model.L("等待确认提醒", "Awaiting Input"),
            subtitle: model.L("Claude 弹出问题或选项等待人工确认时提醒", "Notify when Claude calls AskUserQuestion")
          ) {
            Toggle(
              "",
              isOn: Binding(
                get: { notif.notifyOnQuestion },
                set: { v in
                  updateExtensions(showToast: false) { $0.notifications.notifyOnQuestion = v }
                }
              )
            )
            .labelsHidden()
            .toggleStyle(.switch)
            .tint(NativePalette.success)
          }

          Divider()

          NativeSettingRow(
            model.L("提示音", "Sound"),
            subtitle: model.L("通知弹出时播放系统提示音", "Play macOS alert sound with notifications")
          ) {
            Toggle(
              "",
              isOn: Binding(
                get: { notif.playSound },
                set: { v in
                  updateExtensions(showToast: false) { $0.notifications.playSound = v }
                }
              )
            )
            .labelsHidden()
            .toggleStyle(.switch)
            .tint(NativePalette.success)
          }
        }
      }
    }

    // MARK: - Helpers

    private func compactCount(_ value: Int) -> String {
      if value >= 1_000_000 {
        return String(format: "%.1fM", Double(value) / 1_000_000)
      }
      if value >= 10_000 {
        return String(format: "%.1fk", Double(value) / 1_000)
      }
      return "\(value)"
    }

    private var directionOptions: [NativeDropdown<DirectionPreset>.Option] {
      var opts: [NativeDropdown<DirectionPreset>.Option] = [
        .init(value: .zhEn, title: model.L("中文 ↔ 英文（推荐）", "Chinese ↔ English (Recommended)")),
        .init(value: .autoEn, title: model.L("自动识别 → 英文 / 中文显示", "Auto → English / CN display")),
        .init(value: .jpEn, title: model.L("日文 ↔ 英文", "Japanese ↔ English")),
        .init(value: .inputOnly, title: model.L("仅输入译英，回复保留原文", "Input only, keep English reply")),
      ]
      if currentDirectionPreset == .custom {
        opts.append(
          .init(
            value: .custom,
            title: model.L(
              "自定义（\(inputLanguage)→\(promptLanguage) / \(outputLanguage)）",
              "Custom (\(inputLanguage)→\(promptLanguage) / \(outputLanguage))"
            )
          )
        )
      }
      return opts
    }

    private var advancedSummary: String {
      "\(reasoningEffort) · \(timeoutSeconds)s · \(outputMode)"
    }

    private func applyDirectionPreset(_ preset: DirectionPreset) {
      switch preset {
      case .zhEn:
        inputLanguage = "cn"
        promptLanguage = "en"
        claudeLanguage = "same-as-prompt"
        outputLanguage = "cn"
      case .autoEn:
        inputLanguage = "auto"
        promptLanguage = "en"
        claudeLanguage = "same-as-prompt"
        outputLanguage = "cn"
      case .jpEn:
        inputLanguage = "jp"
        promptLanguage = "en"
        claudeLanguage = "same-as-prompt"
        outputLanguage = "jp"
      case .inputOnly:
        inputLanguage = "cn"
        promptLanguage = "en"
        claudeLanguage = "same-as-prompt"
        outputLanguage = "same-as-claude"
      case .custom:
        showAdvanced = true
        return
      }
      saveTranslatorDraft(showFeedback: false)
    }

    private func applyPreset(_ id: String) {
      providerId = id
      guard let preset = TranslatorProviderPreset.preset(for: id), id != "custom" else { return }
      apiUrl = preset.apiUrl
      modelId = preset.defaultModel
      reasoningEffort = preset.defaultReasoningEffort
    }

    private func saveTranslatorDraft(showFeedback: Bool) {
      model.saveTranslatorConfig(draftConfig, showToast: showFeedback)
    }

    private func updateExtensions(
      showToast: Bool,
      mutate: (inout ClaudeExtensionsConfig) -> Void
    ) {
      var updated = model.extensionsConfig
      mutate(&updated)
      model.saveExtensionsConfig(updated, showToast: showToast)
    }

    private func syncTranslatorFromModel() {
      let cfg = model.translatorConfig.normalized()
      providerId = cfg.providerId
      apiUrl = cfg.apiUrl
      modelId = cfg.model
      apiKey = cfg.apiKey
      reasoningEffort = cfg.reasoningEffort
      timeoutSeconds = cfg.timeoutSeconds
      inputLanguage = cfg.inputLanguage
      promptLanguage = cfg.promptLanguage
      claudeLanguage = cfg.claudeLanguage
      outputLanguage = cfg.outputLanguage
      outputMode = cfg.outputMode
      outputTrigger = cfg.outputTrigger
    }

    private func syncFromModel(force: Bool) {
      guard force else { return }
      syncTranslatorFromModel()
      maskedWords = model.extensionsConfig.privacy.normalized().maskedWords
      didSyncInitial = true
    }
  }
#endif
