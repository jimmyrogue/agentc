#if os(macOS) && canImport(SwiftUI) && canImport(AppKit)
  import AgentIsolation
  import SwiftUI

  struct NativeTranslatorView: View {
    @Bindable var model: NativeAppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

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

    private var hasUnsavedChanges: Bool {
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

    var body: some View {
      NativePageScaffold(
        title: model.L("双向翻译", "Translator"),
        trailing: {
          HStack(spacing: 8) {
            if hasUnsavedChanges {
              Button(model.L("保存", "Save")) {
                saveDraft(showFeedback: true)
              }
              .buttonStyle(NativePrimaryButtonStyle())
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
                Text(model.L("测试", "Test"))
              }
            }
            .buttonStyle(NativeSecondaryButtonStyle())
            .disabled(model.isTestingTranslator || !draftConfig.isConfigured)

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
        }
      ) {
        if !model.translatorPluginAvailable {
          missingPluginBanner
        }

        apiSection

        behaviorSection

        advancedSection
      }
      .onAppear {
        model.reloadTranslatorConfig()
        syncFromModel(force: !didSyncInitial)
      }
      .onChange(of: model.translatorConfig) { _, _ in
        if !hasUnsavedChanges {
          syncFromModel(force: true)
        }
      }
    }

    // MARK: - API Section

    private var apiSection: some View {
      NativeSection(
        model.L("翻译接口", "API"),
        footer: model.L(
          "密钥仅保存在本机并由宿主机直连发出，不进入容器，也不走防封代理。",
          "Keys stay on macOS and requests bypass the VM proxy."
        )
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
            onSubmit: { saveDraft(showFeedback: true) }
          )
          .frame(width: 340)
        }

        Divider()

        NativeSettingRow(model.L("模型", "Model")) {
          NativeTextField(
            "glm-5.3-flash",
            text: $modelId,
            monospaced: true,
            onSubmit: { saveDraft(showFeedback: true) }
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
            .onSubmit { saveDraft(showFeedback: true) }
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

    // MARK: - Behavior Section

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
                saveDraft(showFeedback: false)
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

    // MARK: - Collapsible Advanced Section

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
                  saveDraft(showFeedback: false)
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
                    saveDraft(showFeedback: false)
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
                    saveDraft(showFeedback: false)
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
                    saveDraft(showFeedback: false)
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

    private var missingPluginBanner: some View {
      NativeSection {
        HStack(spacing: 8) {
          PhosphorIcon(.warning, size: 14)
            .foregroundStyle(NativePalette.warning)
          Text(model.L("未找到内嵌翻译插件资源，请重新运行 ./build-app.sh --install。", "Bundled translator plugin missing. Rebuild with ./build-app.sh --install."))
            .font(.system(size: 12))
            .foregroundStyle(NativePalette.textPrimary)
          Spacer(minLength: 0)
        }
        .padding(.horizontal, NativeMetrics.rowPadH)
        .padding(.vertical, 9)
      }
    }

    // MARK: - Helpers

    private var directionOptions: [NativeDropdown<DirectionPreset>.Option] {
      var opts: [NativeDropdown<DirectionPreset>.Option] = [
        .init(value: .zhEn, title: model.L("中文 ↔ 英文（推荐）", "Chinese ↔ English (Recommended)")),
        .init(value: .autoEn, title: model.L("自动识别 → 英文 / 中文显示", "Auto → English / CN display")),
        .init(value: .jpEn, title: model.L("日文 ↔ 英文", "Japanese ↔ English")),
        .init(value: .inputOnly, title: model.L("仅输入译英，回复保留原文", "Input only, keep English reply")),
      ]
      if currentDirectionPreset == .custom {
        opts.append(.init(value: .custom, title: model.L("自定义（\(inputLanguage)→\(promptLanguage) / \(outputLanguage)）", "Custom (\(inputLanguage)→\(promptLanguage) / \(outputLanguage))")))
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
      saveDraft(showFeedback: false)
    }

    private func applyPreset(_ id: String) {
      providerId = id
      guard let preset = TranslatorProviderPreset.preset(for: id), id != "custom" else { return }
      apiUrl = preset.apiUrl
      modelId = preset.defaultModel
      reasoningEffort = preset.defaultReasoningEffort
    }

    private func saveDraft(showFeedback: Bool) {
      model.saveTranslatorConfig(draftConfig, showToast: showFeedback)
    }

    private func syncFromModel(force: Bool) {
      guard force else { return }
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
      didSyncInitial = true
    }
  }
#endif
