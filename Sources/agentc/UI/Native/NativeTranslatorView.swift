#if os(macOS) && canImport(SwiftUI) && canImport(AppKit)
  import AgentIsolation
  #if canImport(Charts)
    import Charts
  #endif
  import SwiftUI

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
                .init(value: .translator, title: model.L("翻译", "Translation")),
                .init(value: .privacy, title: model.L("脱敏", "Privacy")),
                .init(value: .statusLine, title: model.L("状态条", "Status Line")),
                .init(value: .notifications, title: model.L("通知", "Notifications")),
              ],
              horizontalPadding: 0,
              height: 42
            ) {
              if model.extensionsTab == .overview {
                extensionToolbarControls
              }
            }
            .padding(.top, 6)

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
            .nativeContentSwap(model.extensionsTab)
          }
          .padding(.horizontal, NativeMetrics.pagePadding)
          .padding(.bottom, NativeMetrics.pagePadding)
          .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        }
        .scrollContentBackground(.hidden)
        .clipped()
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

        NativeMenuButton(
          iconOnly: true,
          borderlessAtRest: true,
          dialogTitle: model.L("活动", "Activity"),
          entries: {
            [
              .item(
                model.L("在访达中显示", "Reveal in Finder"),
                systemImage: "folder"
              ) {
                model.revealPath(ClaudeExtensionActivityStore.defaultFileURL.deletingLastPathComponent().path)
              },
              .divider,
              .item(
                model.L("清空活动", "Clear Activity"),
                destructive: true,
                systemImage: "trash"
              ) {
                model.clearExtensionsActivity()
              },
            ]
          }
        ) {
          PhosphorIcon(.dotsThree, size: .md)
            .foregroundStyle(NativePalette.textSecondary)
        }
      }
    }

    // MARK: - Tab 0: Overview

    @ViewBuilder
    private var overviewTabBody: some View {
      VStack(alignment: .leading, spacing: NativeMetrics.sectionSpacing) {
        capabilitiesOverviewSection
        activitySection
      }
    }

    #if canImport(Charts)
      private var activityChart: some View {
        let buckets = model.extensionsStats.hourlyBuckets
        let maxVal = buckets.map(chartValue).max() ?? 0

        return Chart {
          ForEach(buckets) { bucket in
            let isHovered = hoveredHour == bucket.hour
            BarMark(
              x: .value("Hour", bucket.hour),
              y: .value("Value", chartValue(for: bucket)),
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
                Text(compactCount(Int(v.rounded())))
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
        .frame(height: 124)
      }

      private func chartValue(for bucket: ClaudeExtensionHourlyBucket) -> Double {
        switch recordFilter {
        case .all, .errors: Double(bucket.total)
        case .translate: Double(bucket.translations)
        case .redact: Double(bucket.redactions)
        case .notify: Double(bucket.notifications)
        }
      }

      private func chartTooltip(for bucket: ClaudeExtensionHourlyBucket) -> some View {
        VStack(alignment: .leading, spacing: 2) {
          Text(String(format: "%02d:00 – %02d:59", bucket.hour, bucket.hour))
            .font(.ui(.subheadline, .semibold).monospacedDigit())
            .foregroundStyle(NativePalette.textPrimary)
          Text(
            model.L(
              "翻译 \(bucket.translations) · 脱敏 \(bucket.redactions) · 通知 \(bucket.notifications)",
              "Translated \(bucket.translations) · Hidden \(bucket.redactions) · Sent \(bucket.notifications)"
            )
          )
          .font(.ui(.subheadline).monospacedDigit())
          .foregroundStyle(NativePalette.textSecondary)
          if bucket.avgLatencyMs > 0 {
            Text(model.L("平均 \(bucket.avgLatencyMs) ms", "Avg \(bucket.avgLatencyMs) ms"))
              .font(.ui(.subheadline).monospacedDigit())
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
      let stats = model.extensionsStats
      let trans = model.translatorConfig
      let ext = model.extensionsConfig

      return NativeSection {
        capabilityOverviewRow(
          icon: .translate,
          title: model.L("翻译", "Translation"),
          subtitle: !trans.isConfigured
            ? model.L("需要设置接口", "Needs an API")
            : (stats.totalTranslations > 0
              ? model.L(
                "\(compactCount(stats.totalTranslations)) 次 · 平均 \(stats.avgTranslationLatencyMs) ms",
                "\(compactCount(stats.totalTranslations)) translated · avg \(stats.avgTranslationLatencyMs) ms"
              )
              : trans.model),
          isEnabled: Binding(
            get: { model.translatorConfig.enabled },
            set: { newValue in
              var updated = draftConfig
              updated.enabled = newValue
              model.saveTranslatorConfig(updated, showToast: true)
            }
          ),
          tab: .translator
        )

        NativeDivider()

        capabilityOverviewRow(
          icon: .shieldCheck,
          title: model.L("脱敏", "Privacy"),
          subtitle: stats.totalRedactedItems > 0
            ? model.L(
              "已隐藏 \(compactCount(stats.totalRedactedItems)) 处",
              "\(compactCount(stats.totalRedactedItems)) hidden"
            )
            : model.L("隐藏密钥和个人信息", "Hides secrets and personal data"),
          isEnabled: Binding(
            get: { model.extensionsConfig.privacy.enabled },
            set: { v in updateExtensions(showToast: true) { $0.privacy.enabled = v } }
          ),
          tab: .privacy
        )

        NativeDivider()

        capabilityOverviewRow(
          icon: .terminalWindow,
          title: model.L("状态条", "Status Line"),
          subtitle: model.L(
            "显示 \(enabledStatusLineItemsCount) 项", "\(enabledStatusLineItemsCount) of 6 items"),
          isEnabled: Binding(
            get: { model.extensionsConfig.statusLine.enabled },
            set: { v in updateExtensions(showToast: true) { $0.statusLine.enabled = v } }
          ),
          tab: .statusLine
        )

        NativeDivider()

        capabilityOverviewRow(
          icon: .sparkle,
          title: model.L("通知", "Notifications"),
          subtitle: stats.totalNotifications > 0
            ? model.L(
              "已发送 \(compactCount(stats.totalNotifications)) 条",
              "\(compactCount(stats.totalNotifications)) sent"
            )
            : model.L(
              "任务超过 \(ext.notifications.minDurationSeconds) 秒时提醒",
              "After tasks over \(ext.notifications.minDurationSeconds)s"
            ),
          isEnabled: Binding(
            get: { model.extensionsConfig.notifications.enabled },
            set: { v in updateExtensions(showToast: true) { $0.notifications.enabled = v } }
          ),
          tab: .notifications
        )
      }
    }

    private func capabilityOverviewRow(
      icon: PhosphorSymbol,
      title: String,
      subtitle: String,
      isEnabled: Binding<Bool>,
      tab: NativeExtensionsTab
    ) -> some View {
      HStack(spacing: 12) {
        Button {
          model.extensionsTab = tab
        } label: {
          HStack(spacing: 12) {
            PhosphorIcon(icon, size: .md)
              .foregroundStyle(isEnabled.wrappedValue ? NativePalette.accent : NativePalette.textTertiary)
              .frame(width: 28, height: 28)
              .background(
                isEnabled.wrappedValue ? NativePalette.accentSubtle : NativePalette.surfaceSubtle,
                in: RoundedRectangle(cornerRadius: NativeMetrics.badgeRadius)
              )

            VStack(alignment: .leading, spacing: 2) {
              Text(title)
                .font(.ui(.body, .medium))
                .foregroundStyle(NativePalette.textPrimary)
              Text(subtitle)
                .font(.ui(.callout).monospacedDigit())
                .foregroundStyle(NativePalette.textSecondary)
                .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            PhosphorIcon(.caretRight, size: .xs)
              .foregroundStyle(NativePalette.iconMuted)
          }
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()

        Toggle("", isOn: isEnabled)
          .labelsHidden()
          .nativeSwitchStyle()
      }
      .padding(.horizontal, NativeMetrics.rowPadH)
      .padding(.vertical, 8)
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

    @ViewBuilder
    private var activitySection: some View {
      let records = filteredActivityRecords
      let visible = Array(records.prefix(recordLimit))

      if model.extensionsStats.records.isEmpty {
        NativeSection {
          NativeEmptyCardRow(text: model.L("还没有活动", "No activity yet"))
        }
      } else {
      NativeSection {
        HStack(spacing: 6) {
          NativeFilterChip(title: model.L("全部", "All"), isSelected: recordFilter == .all) {
            recordFilter = .all
          }
          NativeFilterChip(title: model.L("翻译", "Translation"), isSelected: recordFilter == .translate) {
            recordFilter = .translate
          }
          NativeFilterChip(title: model.L("脱敏", "Privacy"), isSelected: recordFilter == .redact) {
            recordFilter = .redact
          }
          NativeFilterChip(title: model.L("通知", "Notifications"), isSelected: recordFilter == .notify) {
            recordFilter = .notify
          }
          if model.extensionsStats.translationErrors > 0 || recordFilter == .errors {
            NativeFilterChip(title: model.L("错误", "Errors"), isSelected: recordFilter == .errors) {
              recordFilter = .errors
            }
          }

          Spacer(minLength: 8)

          NativeSearchField(
            placeholder: model.L("搜索", "Search"),
            text: $recordSearch,
            compact: true
          )
          .frame(width: 236)
        }
        .padding(.horizontal, NativeMetrics.rowPadH)
        .padding(.vertical, 8)

        NativeDivider()

        #if canImport(Charts)
          if recordFilter != .errors {
            activityChart
              .padding(.horizontal, NativeMetrics.rowPadH)
              .padding(.vertical, 12)
            NativeDivider()
          }
        #endif

        if visible.isEmpty {
          NativeEmptyCardRow(text: model.L("无匹配", "No matches"))
        } else {
          ForEach(Array(visible.enumerated()), id: \.element.id) { idx, rec in
            if idx > 0 { NativeDivider() }
            activityRecordRow(rec)
          }

          if records.count > visible.count {
            NativeDivider()
            HStack {
              Spacer()
              Button(model.L("还有 \(records.count - visible.count) 条", "\(records.count - visible.count) more")) {
                recordLimit += 50
              }
              .buttonStyle(NativeSecondaryButtonStyle(compact: true))
              Spacer()
            }
            .padding(.vertical, 8)
          }
        }
      }
      }
    }

    private func activityRecordRow(_ rec: ClaudeExtensionActivityRecord) -> some View {
      let badge = activityBadgeMeta(for: rec)
      return HStack(spacing: 8) {
        NativeStatusDot(
          color: rec.ok ? NativePalette.success : NativePalette.danger
        )

        NativeBadge(text: badge.label, color: badge.color)

        VStack(alignment: .leading, spacing: 2) {
          HStack(spacing: 6) {
            Text(rec.summary)
              .font(.ui(.body, .medium))
              .foregroundStyle(NativePalette.textPrimary)
              .lineLimit(1)
            if let ws = rec.workspaceName, !ws.isEmpty {
              Text(ws)
                .font(.ui(.subheadline))
                .foregroundStyle(NativePalette.textTertiary)
                .lineLimit(1)
            }
          }
          if let err = rec.errorMessage, !err.isEmpty {
            Text(err)
              .font(.ui(.subheadline))
              .foregroundStyle(NativePalette.danger)
              .lineLimit(1)
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)

        if let count = rec.redactedCount, count > 0 {
          Text(model.L("\(count) 处", "\(count) hidden"))
            .font(.ui(.callout).monospacedDigit())
            .foregroundStyle(NativePalette.success)
        } else if let ms = rec.latencyMs, ms > 0 {
          Text("\(ms)ms")
            .font(.ui(.callout).monospacedDigit())
            .foregroundStyle(NativePalette.textSecondary)
        }

        Text(Self.clockFormatter.string(from: Date(timeIntervalSince1970: rec.timestamp)))
          .font(.ui(.callout).monospacedDigit())
          .foregroundStyle(NativePalette.textTertiary)
          .frame(width: 58, alignment: .trailing)
      }
      .padding(.horizontal, NativeMetrics.rowPadH)
      .padding(.vertical, 8)
    }

    private func activityBadgeMeta(for rec: ClaudeExtensionActivityRecord) -> (label: String, color: Color) {
      if !rec.ok {
        return (model.L("失败", "Failed"), NativePalette.danger)
      }
      let label: String
      switch rec.kind {
      case .translateInput: label = model.L("输入", "Input")
      case .translateOutput: label = model.L("回复", "Reply")
      case .privacyRedact: label = model.L("脱敏", "Privacy")
      case .notification: label = model.L("通知", "Notification")
      }
      return (label, NativePalette.textSecondary)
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
              "缺少扩展组件，请重新安装 agentc",
              "Extension files are missing. Reinstall agentc."
            )
          )
        }

        translationSection
        apiSection
      }
    }

    private var apiSection: some View {
      NativeSection(
        model.L("接口", "API"),
        footer: model.L(
          "密钥只存在这台 Mac。翻译请求直接发出，不经过防封线路。",
          "Your key stays on this Mac. Requests go out directly, not through the shield."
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
                HStack(spacing: 6) {
                  ProgressView().controlSize(.mini)
                  Text(model.L("测试中", "Testing"))
                }
              } else {
                Text(model.L("测试", "Test"))
              }
            }
            .buttonStyle(NativeSecondaryButtonStyle(compact: true))
            .disabled(model.isTestingTranslator || !draftConfig.isConfigured)
          }
        }
      ) {
        NativeSettingRow(model.L("服务商", "Provider")) {
          NativeDropdown(
            selection: Binding(
              get: { providerId },
              set: { applyPreset($0) }
            ),
            options: TranslatorProviderPreset.all.map { p in
              .init(value: p.id, title: model.L(p.nameZh, p.nameEn))
            },
            dialogTitle: model.L("服务商", "Provider")
          )
          .frame(width: NativeMetrics.formFieldWidth)
        }

        NativeDivider()

        NativeSettingRow(model.L("地址", "Endpoint")) {
          NativeTextField(
            "https://.../v1/chat/completions",
            text: $apiUrl,
            monospaced: true,
            onSubmit: { saveTranslatorDraft(showFeedback: true) }
          )
          .frame(width: NativeMetrics.formFieldWidth)
        }

        NativeDivider()

        NativeSettingRow(model.L("模型", "Model")) {
          NativeTextField(
            "glm-5.3-flash",
            text: $modelId,
            monospaced: true,
            onSubmit: { saveTranslatorDraft(showFeedback: true) }
          )
          .frame(width: NativeMetrics.formFieldWidth)
        }

        NativeDivider()

        NativeSettingRow(model.L("API Key", "API Key")) {
          HStack(spacing: 8) {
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
            .font(.ui(.body, mono: true))
            .foregroundStyle(NativePalette.textPrimary)
            .focused($isKeyFocused)
            .onSubmit { saveTranslatorDraft(showFeedback: true) }
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity)
            .frame(height: NativeMetrics.controlHeight)
            .background(
              RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
                .fill(NativePalette.surface)
            )
            .overlay(
              RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
                .strokeBorder(
                  isKeyFocused ? NativePalette.accentSolid : NativePalette.border,
                  lineWidth: isKeyFocused ? 1.5 : 1
                )
            )

            Button {
              showAPIKey.toggle()
            } label: {
              PhosphorIcon(showAPIKey ? .eyeSlash : .eye, size: .md)
            }
            .buttonStyle(NativeIconButtonStyle(bordered: true))
            .help(showAPIKey ? model.L("隐藏", "Hide") : model.L("显示", "Show"))
          }
          .frame(width: NativeMetrics.formFieldWidth)
        }

        if let test = model.translatorTestResult {
          NativeDivider()
          HStack(spacing: 8) {
            PhosphorIcon(test.ok ? .checkCircle : .warning, size: .md)
              .foregroundStyle(test.ok ? NativePalette.success : NativePalette.danger)
            Text(
              test.ok
                ? "\(test.latencyMs)ms · \(test.sampleTranslation ?? model.L("连接正常", "OK"))"
                : "\(test.latencyMs)ms · \(test.error ?? model.L("测试失败", "Failed"))"
            )
            .font(.ui(.callout))
            .foregroundStyle(test.ok ? NativePalette.textSecondary : NativePalette.danger)
            .lineLimit(2)
            .textSelection(.enabled)
            Spacer(minLength: 0)
          }
          .padding(.horizontal, NativeMetrics.rowPadH)
          .padding(.vertical, 8)
        }

        NativeDivider()

        advancedRows
      }
    }

    private var translationSection: some View {
      NativeSection(footer: model.L("新会话生效", "Applies to new sessions")) {
        NativeSettingRow(
          model.L("翻译", "Translation"),
          subtitle: model.L("提问译成英文，回复译回中文", "Prompts to English, replies back to your language")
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
          .nativeSwitchStyle()
        }

        NativeDivider()

        NativeSettingRow(model.L("语言", "Languages")) {
          NativeDropdown(
            selection: Binding(
              get: { currentDirectionPreset },
              set: { applyDirectionPreset($0) }
            ),
            options: directionOptions,
            dialogTitle: model.L("语言", "Languages")
          )
          .frame(width: NativeMetrics.formFieldWidth)
        }

        NativeDivider()

        NativeSettingRow(model.L("翻译回复", "Translate replies")) {
          NativeDropdown(
            selection: Binding(
              get: { outputTrigger },
              set: {
                outputTrigger = $0
                saveTranslatorDraft(showFeedback: false)
              }
            ),
            options: [
              .init(value: "final", title: model.L("仅最终回复", "Final reply only")),
              .init(value: "auto", title: model.L("每条回复", "Every reply")),
              .init(value: "manual", title: model.L("手动", "When I ask")),
            ],
            dialogTitle: model.L("翻译回复", "Translate replies")
          )
          .frame(width: NativeMetrics.formFieldWidth)
        }
      }
    }

    @ViewBuilder
    private var advancedRows: some View {
      Button {
        NativeMotion.run(NativeMotion.disclosure, reduceMotion: reduceMotion) {
          showAdvanced.toggle()
        }
      } label: {
        HStack(spacing: 8) {
          Text(model.L("高级", "Advanced"))
            .font(.ui(.body, .medium))
            .foregroundStyle(NativePalette.textPrimary)
          Spacer()
          NativeDisclosureChevron(isExpanded: showAdvanced)
        }
        .padding(.horizontal, NativeMetrics.rowPadH)
        .frame(height: 36)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)

      if showAdvanced {
        NativeDivider()

        NativeSettingRow(model.L("推理强度", "Reasoning")) {
          NativeDropdown(
            selection: $reasoningEffort,
            options: [
              .init(value: "default", title: model.L("默认", "Default")),
              .init(value: "low", title: "Low"),
              .init(value: "medium", title: "Medium"),
              .init(value: "high", title: "High"),
            ],
            dialogTitle: model.L("推理强度", "Reasoning")
          )
          .frame(width: NativeMetrics.formFieldWidth)
        }

        NativeDivider()

        NativeSettingRow(model.L("超时", "Timeout")) {
          NativeDropdown(
            selection: $timeoutSeconds,
            options: [
              .init(value: 30, title: "30s"),
              .init(value: 60, title: "60s"),
              .init(value: 90, title: "90s"),
              .init(value: 120, title: "120s"),
              .init(value: 180, title: "180s"),
            ],
            dialogTitle: model.L("超时", "Timeout")
          )
          .frame(width: NativeMetrics.formFieldWidth)
        }

        NativeDivider()

        NativeSettingRow(model.L("译文", "Show translation")) {
          NativeDropdown(
            selection: Binding(
              get: { outputMode },
              set: {
                outputMode = $0
                saveTranslatorDraft(showFeedback: false)
              }
            ),
            options: [
              .init(value: "display-only", title: model.L("仅在终端显示", "In the terminal only")),
              .init(value: "conversation", title: model.L("写入会话记录", "In the conversation")),
            ],
            dialogTitle: model.L("译文", "Show translation")
          )
          .frame(width: NativeMetrics.formFieldWidth)
        }

        NativeDivider()

        NativeSettingRow(model.L("语言组合", "Language mix")) {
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
              "缺少扩展组件，请重新安装 agentc",
              "Extension files are missing. Reinstall agentc."
            )
          )
        }

        NativeSection(
          footer: model.L("发出前换成占位符，终端里仍显示原文", "Replaced before sending; your terminal still shows the original")
        ) {
          NativeSettingRow(
            model.L("脱敏", "Privacy")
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
            .nativeSwitchStyle()
          }

          NativeDivider()

          NativeSettingRow(
            model.L("密钥", "Secrets"),
            subtitle: model.L(
              "API Key、私钥、令牌、URL 密码",
              "API keys, private keys, tokens, URL passwords"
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
            .nativeSwitchStyle()
          }

          NativeDivider()

          NativeSettingRow(
            model.L("个人信息", "Personal data"),
            subtitle: model.L(
              "邮箱、手机号、身份证、银行卡",
              "Emails, phone numbers, ID and card numbers (China)"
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
            .nativeSwitchStyle()
          }
        }

        NativeSection(
          model.L("自定义词", "Your own words")
        ) {
          NativeTokenListEditor(
            items: $maskedWords,
            placeholder: model.L("如公司名、内部域名", "Company names, internal hosts…"),
            addLabel: model.L("添加", "Add"),
            onChange: {
              updateExtensions(showToast: false) { $0.privacy.maskedWords = maskedWords }
            }
          )
          .padding(.horizontal, NativeMetrics.rowPadH)
          .padding(.vertical, 12)
        }

        NativeSection(
          model.L("试一试", "Try it"),
          headerTrailing: {
            HStack(spacing: 8) {
              if !privacyTryInput.isEmpty {
                NativeBadge(
                  text: previewResult.count > 0
                    ? model.L("隐藏 \(previewResult.count) 处", "\(previewResult.count) hidden")
                    : model.L("无需隐藏", "Nothing to hide"),
                  color: previewResult.count > 0 ? NativePalette.success : NativePalette.textTertiary
                )
              }
              Button(model.L("示例", "Sample")) {
                let customSample = maskedWords.first ?? "internal.acme.corp"
                privacyTryInput =
                  "用 key sk-proj-9f8e7d6c5b4a32109876543210abcdef 登录 https://admin:s3cr3tPass@\(customSample)，联系 alice@example.com 或 13812345678。"
              }
              .buttonStyle(NativeSecondaryButtonStyle(compact: true))
            }
          }
        ) {
          VStack(alignment: .leading, spacing: 8) {
            NativeTextField(
              model.L("粘贴文本", "Paste some text"),
              text: $privacyTryInput,
              monospaced: true
            )

            if !privacyTryInput.isEmpty {
              Text(previewResult.text)
                .font(.ui(.callout, mono: true))
                .foregroundStyle(NativePalette.textPrimary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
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
              "缺少状态条脚本，请重新安装 agentc",
              "The status line script is missing. Reinstall agentc."
            )
          )
        }

        NativeSection {
          NativeSettingRow(
            model.L("状态条", "Status Line"),
            subtitle: model.L("关闭后恢复你原来的状态条", "Turning it off restores your own")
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
            .nativeSwitchStyle()
          }

          NativeDivider()

          VStack(alignment: .leading, spacing: 6) {
            if preview.line1.isEmpty && preview.line2.isEmpty {
              Text(model.L("未选择任何项", "Nothing selected"))
                .font(.ui(.callout, mono: true))
                .foregroundStyle(NativePalette.textTertiary)
            } else {
              if !preview.line1.isEmpty {
                Text(preview.line1)
                  .font(.ui(.callout, mono: true))
                  .foregroundStyle(NativePalette.textPrimary)
                  .textSelection(.enabled)
              }
              if !preview.line2.isEmpty {
                Text(preview.line2)
                  .font(.ui(.callout, mono: true))
                  .foregroundStyle(NativePalette.textSecondary)
                  .textSelection(.enabled)
              }
            }
          }
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(.horizontal, 12)
          .padding(.vertical, 12)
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
          .opacity(sl.enabled ? 1 : 0.5)

          if sl.enabled {
          NativeDivider()

          statusLineToggleRow(
            title: model.L("模型", "Model"),
            isOn: Binding(
              get: { sl.showModel },
              set: { v in updateExtensions(showToast: false) { $0.statusLine.showModel = v } }
            )
          )

          NativeDivider()

          statusLineToggleRow(
            title: model.L("Git 分支", "Git branch"),
            isOn: Binding(
              get: { sl.showGit },
              set: { v in updateExtensions(showToast: false) { $0.statusLine.showGit = v } }
            )
          )

          NativeDivider()

          statusLineToggleRow(
            title: model.L("上下文", "Context"),
            isOn: Binding(
              get: { sl.showContext },
              set: { v in updateExtensions(showToast: false) { $0.statusLine.showContext = v } }
            )
          )

          NativeDivider()

          statusLineToggleRow(
            title: model.L("额度", "Quota"),
            isOn: Binding(
              get: { sl.showRateLimits },
              set: { v in updateExtensions(showToast: false) { $0.statusLine.showRateLimits = v } }
            )
          )

          NativeDivider()

          statusLineToggleRow(
            title: model.L("费用", "Cost"),
            isOn: Binding(
              get: { sl.showCost },
              set: { v in updateExtensions(showToast: false) { $0.statusLine.showCost = v } }
            )
          )

          NativeDivider()

          statusLineToggleRow(
            title: model.L("出口地区", "Exit region"),
            isOn: Binding(
              get: { sl.showRegion },
              set: { v in updateExtensions(showToast: false) { $0.statusLine.showRegion = v } }
            )
          )
          }
        }
      }
    }

    private func statusLineToggleRow(
      title: String,
      isOn: Binding<Bool>
    ) -> some View {
      NativeSettingRow(title) {
        Toggle("", isOn: isOn)
          .labelsHidden()
          .nativeSwitchStyle()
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
              "缺少扩展组件，请重新安装 agentc",
              "Extension files are missing. Reinstall agentc."
            )
          )
        }

        NativeSection(footer: model.L("新会话生效", "Applies to new sessions")) {
          NativeSettingRow(model.L("通知", "Notifications")) {
            HStack(spacing: 12) {
              Button(model.L("测试", "Test")) {
                model.sendTestExtensionNotification()
              }
              .buttonStyle(NativeRowActionButtonStyle(subtle: true))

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
            .nativeSwitchStyle()
            }
          }

          NativeDivider()

          NativeSettingRow(
            model.L("任务完成", "Task finished")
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
            .nativeSwitchStyle()
          }

          NativeDivider()

          NativeSettingRow(
            model.L("仅当任务超过", "Only if it took over")
          ) {
            NativeDropdown(
              selection: Binding(
                get: { notif.minDurationSeconds },
                set: { v in
                  updateExtensions(showToast: false) { $0.notifications.minDurationSeconds = v }
                }
              ),
              options: [
                .init(value: 0, title: model.L("不限", "Any length")),
                .init(value: 10, title: model.L("10 秒", "10 seconds")),
                .init(value: 15, title: model.L("15 秒", "15 seconds")),
                .init(value: 30, title: model.L("30 秒", "30 seconds")),
                .init(value: 60, title: model.L("60 秒", "60 seconds")),
              ],
              dialogTitle: model.L("仅当任务超过", "Only if it took over")
            )
            .frame(width: 220)
          }

          NativeDivider()

          NativeSettingRow(
            model.L("等待你确认", "Waiting for you")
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
            .nativeSwitchStyle()
          }

          NativeDivider()

          NativeSettingRow(
            model.L("提示音", "Sound")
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
            .nativeSwitchStyle()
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
        return String(format: "%.1fK", Double(value) / 1_000)
      }
      return "\(value)"
    }

    private var directionOptions: [NativeDropdown<DirectionPreset>.Option] {
      var opts: [NativeDropdown<DirectionPreset>.Option] = [
        .init(value: .zhEn, title: model.L("中文 ↔ 英文", "Chinese ↔ English")),
        .init(value: .autoEn, title: model.L("自动 → 英文，中文显示", "Auto → English, shown in Chinese")),
        .init(value: .jpEn, title: model.L("日文 ↔ 英文", "Japanese ↔ English")),
        .init(value: .inputOnly, title: model.L("仅提问译成英文", "Prompts only")),
      ]
      if currentDirectionPreset == .custom {
        opts.append(
          .init(
            value: .custom,
            title: model.L(
              "自定义",
              "Custom"
            )
          )
        )
      }
      return opts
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
