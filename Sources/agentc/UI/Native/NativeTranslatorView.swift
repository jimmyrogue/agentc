#if os(macOS) && canImport(SwiftUI) && canImport(AppKit)
  import AgentIsolation
  import SwiftUI

  struct NativeTranslatorView: View {
    @Bindable var model: NativeAppModel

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

    @State private var didSyncInitial = false
    @FocusState private var isKeyFocused: Bool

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

    private var isEnabled: Bool {
      model.translatorConfig.enabled
    }

    private var effectiveReplyLanguage: String {
      claudeLanguage == "same-as-prompt" ? promptLanguage : claudeLanguage
    }

    private var effectiveOutputLanguage: String {
      outputLanguage == "same-as-claude" ? effectiveReplyLanguage : outputLanguage
    }

    var body: some View {
      NativePageScaffold(
        title: model.L("双向翻译", "Translator"),
        subtitle: model.L(
          "为 Claude Code 自动中译英并英译中 · 密钥与请求留在宿主机，不污染模型英文历史",
          "Bidirectional Claude Code translation via host gateway · keys stay on macOS, model history stays English"
        ),
        trailing: {
          HStack(spacing: 8) {
            if hasUnsavedChanges {
              Button {
                saveDraft(showFeedback: true)
              } label: {
                Text(model.L("保存修改", "Save Changes"))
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
                HStack(spacing: 5) {
                  PhosphorIcon(.arrowsClockwise, size: 12)
                    .foregroundStyle(NativePalette.textSecondary)
                  Text(model.L("测试翻译", "Test"))
                }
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
        statusBannerCard

        if !model.translatorPluginAvailable {
          missingPluginCard
        }

        providerSection

        languageSection

        tipsSection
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

    // MARK: - Status & Pipeline Overview

    private var statusBannerCard: some View {
      NativeSection {
        VStack(alignment: .leading, spacing: 10) {
          HStack(spacing: 8) {
            NativeStatusDot(
              color: isEnabled
                ? (draftConfig.isConfigured ? NativePalette.success : NativePalette.warning)
                : NativePalette.textTertiary,
              size: 7
            )
            Text(
              isEnabled
                ? (draftConfig.isConfigured
                  ? model.L("已启用 · 新建 Claude 会话自动加载", "Enabled · Auto-loaded for Claude sessions")
                  : model.L("已启用，但 API 配置尚不完整", "Enabled, but API configuration is incomplete"))
                : model.L("未启用 · 打开右上角开关即可为 Claude Code 启用", "Disabled · Turn on the switch to enable for Claude Code")
            )
            .font(.system(size: 12.5, weight: .semibold))
            .foregroundStyle(NativePalette.textPrimary)

            Spacer(minLength: 8)

            NativeBadge(
              text: outputMode == "display-only"
                ? model.L("仅界面显示 · 英文历史", "Display-Only · EN History")
                : model.L("写入会话历史", "Conversation Mode"),
              color: outputMode == "display-only" ? NativePalette.success : NativePalette.warning
            )

            NativeBadge(
              text: triggerShortBadge(outputTrigger),
              color: NativePalette.accent
            )
          }

          HStack(spacing: 6) {
            pipelineChip(
              title: model.L("输入", "Input"),
              value: languageLabel(inputLanguage)
            )
            Image(systemName: "arrow.right")
              .font(.system(size: 10, weight: .semibold))
              .foregroundStyle(NativePalette.textTertiary)
            pipelineChip(
              title: model.L("发给 Claude", "Prompt"),
              value: languageLabel(promptLanguage)
            )
            Image(systemName: "arrow.right")
              .font(.system(size: 10, weight: .semibold))
              .foregroundStyle(NativePalette.textTertiary)
            pipelineChip(
              title: model.L("Claude 回复", "Reply"),
              value: languageLabel(effectiveReplyLanguage)
            )
            Image(systemName: "arrow.right")
              .font(.system(size: 10, weight: .semibold))
              .foregroundStyle(NativePalette.textTertiary)
            pipelineChip(
              title: model.L("终端展示", "Display"),
              value: languageLabel(effectiveOutputLanguage)
            )
          }
          .frame(maxWidth: .infinity, alignment: .leading)

          if let test = model.translatorTestResult {
            Divider()
            HStack(alignment: .top, spacing: 8) {
              PhosphorIcon(test.ok ? .checkCircle : .warning, size: 14)
                .foregroundStyle(test.ok ? NativePalette.success : NativePalette.danger)
                .padding(.top, 1)

              VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                  Text(
                    test.ok
                      ? model.L("连接测试通过", "Connection test succeeded")
                      : model.L("连接测试失败", "Connection test failed")
                  )
                  .font(.system(size: 12, weight: .semibold))
                  .foregroundStyle(test.ok ? NativePalette.success : NativePalette.danger)

                  Text("\(test.latencyMs)ms")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(NativePalette.textSecondary)

                  if let resolvedModel = test.model, !resolvedModel.isEmpty {
                    Text("· \(resolvedModel)")
                      .font(.system(size: 11, design: .monospaced))
                      .foregroundStyle(NativePalette.textSecondary)
                      .lineLimit(1)
                  }
                }

                if let sample = test.sampleTranslation, !sample.isEmpty {
                  Text(model.L("实测译文：\(sample)", "Sample: \(sample)"))
                    .font(.system(size: 11.5))
                    .foregroundStyle(NativePalette.textSecondary)
                    .textSelection(.enabled)
                    .lineLimit(3)
                } else if let err = test.error, !err.isEmpty {
                  Text(err)
                    .font(.system(size: 11.5))
                    .foregroundStyle(NativePalette.danger)
                    .textSelection(.enabled)
                    .lineLimit(3)
                }
              }
              Spacer(minLength: 0)
            }
          }
        }
        .padding(.horizontal, NativeMetrics.rowPadH)
        .padding(.vertical, 12)
      }
    }

    private var missingPluginCard: some View {
      NativeSection {
        HStack(spacing: 10) {
          PhosphorIcon(.warning, size: 15)
            .foregroundStyle(NativePalette.warning)
          Text(
            model.L(
              "未找到内嵌翻译插件资源（Resources/Plugins/interaction-translator）。请重新通过 ./build-app.sh --install 构建安装包。",
              "Bundled translator plugin resources not found. Rebuild with ./build-app.sh --install."
            )
          )
          .font(.system(size: 12))
          .foregroundStyle(NativePalette.textPrimary)
          Spacer(minLength: 0)
        }
        .padding(.horizontal, NativeMetrics.rowPadH)
        .padding(.vertical, 10)
      }
    }

    // MARK: - Provider & API Configuration

    private var providerSection: some View {
      NativeSection(
        model.L("翻译接口（OpenAI 兼容 API）", "Translation API (OpenAI-Compatible)"),
        footer: model.L(
          "请求由 macOS 宿主机直接发出，不经过容器防封代理，API Key 保存在 ~/.agentc/translator.json (0600) 且永不进入容器。修改接口、模型或密钥对运行中的会话立即生效。",
          "Requests are sent directly from macOS (bypassing VM proxy). API keys stay in ~/.agentc/translator.json (0600) and never enter containers. Changes to URL, model, or key take effect immediately."
        )
      ) {
        NativeSettingRow(
          model.L("服务商预设", "Provider Preset"),
          subtitle: model.L(
            "选择常用兼容接口自动填入地址和推荐模型，或自定义任意地址",
            "Pick a preset endpoint and model, or configure any custom chat/completions URL"
          )
        ) {
          NativeDropdown(
            selection: Binding(
              get: { providerId },
              set: { applyPreset($0) }
            ),
            options: TranslatorProviderPreset.all.map { p in
              .init(value: p.id, title: model.L(p.nameZh, p.nameEn))
            },
            dialogTitle: model.L("选择翻译服务商", "Select Translation Provider")
          )
          .frame(width: 248)
        }

        Divider()

        NativeSettingRow(
          model.L("API 地址", "API URL"),
          subtitle: model.L(
            "完整的 OpenAI chat/completions 请求地址",
            "Full OpenAI-compatible chat/completions URL"
          )
        ) {
          NativeTextField(
            "https://.../v1/chat/completions",
            text: $apiUrl,
            monospaced: true,
            onSubmit: { saveDraft(showFeedback: true) }
          )
          .frame(width: 340)
        }

        Divider()

        NativeSettingRow(
          model.L("翻译模型", "Model ID"),
          subtitle: model.L(
            "推荐使用响应快、成本低的轻量模型（如 glm-5.3-flash / qwen-plus / deepseek-chat）",
            "Fast, low-cost models work best (e.g. glm-5.3-flash, qwen-plus, deepseek-chat)"
          )
        ) {
          NativeTextField(
            "glm-5.3-flash",
            text: $modelId,
            monospaced: true,
            onSubmit: { saveDraft(showFeedback: true) }
          )
          .frame(width: 248)
        }

        Divider()

        NativeSettingRow(
          model.L("API Key", "API Key"),
          subtitle: draftConfig.isLoopbackEndpoint
            ? model.L("本机回环地址（127.0.0.1 / localhost）可留空", "Optional for local loopback endpoints")
            : model.L("仅保存在宿主机，不会挂载或传入容器", "Stored only on macOS host, never exposed to containers")
        ) {
          HStack(spacing: 6) {
            Group {
              if showAPIKey {
                TextField("sk-...", text: $apiKey)
              } else {
                SecureField("sk-...", text: $apiKey)
              }
            }
            .textFieldStyle(.plain)
            .font(.system(size: 12.5, design: .monospaced))
            .foregroundStyle(NativePalette.textPrimary)
            .focused($isKeyFocused)
            .onSubmit { saveDraft(showFeedback: true) }
            .padding(.horizontal, 9)
            .frame(width: 214, height: NativeMetrics.controlHeight)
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
            .help(showAPIKey ? model.L("隐藏密钥", "Hide Key") : model.L("显示密钥", "Show Key"))
          }
        }

        Divider()

        NativeSettingRow(
          model.L("推理强度 (reasoning_effort)", "Reasoning Effort"),
          subtitle: model.L(
            "部分思考模型（如 GLM）可设为 low 以降低延迟；不支持该参数的接口请选“默认不发送”",
            "Use low for reasoning models like GLM; choose Default (omit) if unsupported"
          )
        ) {
          NativeDropdown(
            selection: $reasoningEffort,
            options: [
              .init(value: "default", title: model.L("默认（不发送该字段）", "Default (omit field)")),
              .init(value: "low", title: model.L("Low（低思考 · 推荐）", "Low (recommended)")),
              .init(value: "medium", title: "Medium"),
              .init(value: "high", title: "High"),
            ],
            dialogTitle: model.L("推理强度", "Reasoning Effort")
          )
          .frame(width: 248)
        }

        Divider()

        NativeSettingRow(
          model.L("单次请求超时", "Request Timeout"),
          subtitle: model.L(
            "单次翻译等待上限（秒），长回复建议 60–120 秒",
            "Per-request timeout in seconds (60–120s recommended for long replies)"
          )
        ) {
          NativeDropdown(
            selection: $timeoutSeconds,
            options: [
              .init(value: 30, title: model.L("30 秒", "30 seconds")),
              .init(value: 60, title: model.L("60 秒（默认）", "60 seconds (default)")),
              .init(value: 90, title: model.L("90 秒", "90 seconds")),
              .init(value: 120, title: model.L("120 秒", "120 seconds")),
              .init(value: 180, title: model.L("180 秒", "180 seconds")),
            ],
            dialogTitle: model.L("单次请求超时", "Request Timeout")
          )
          .frame(width: 248)
        }
      }
    }

    // MARK: - Language & Trigger Settings

    private var languageSection: some View {
      NativeSection(
        model.L("语言与显示策略", "Language & Display Behavior"),
        footer: model.L(
          "语言、显示模式和触发策略在新启动的 Claude Code 会话中生效；终端内保留代码、路径、URL、Markdown 结构和原版 ↑/↓ 输入历史。",
          "Language, output mode, and trigger take effect in newly started Claude Code sessions. Code blocks, paths, URLs, Markdown, and original ↑/↓ history are preserved."
        )
      ) {
        NativeSettingRow(
          model.L("输出翻译触发时机", "Output Translation Trigger"),
          subtitle: model.L(
            "仅控制助手回复；AskUserQuestion 交互选择面板始终自动翻译",
            "Controls assistant replies; interactive AskUserQuestion pickers always auto-translate"
          )
        ) {
          NativeDropdown(
            selection: Binding(
              get: { outputTrigger },
              set: {
                outputTrigger = $0
                saveDraft(showFeedback: false)
              }
            ),
            options: [
              .init(value: "final", title: model.L("仅自动翻译最终答复 (final · 推荐)", "Final reply only (final · Recommended)")),
              .init(value: "auto", title: model.L("自动翻译每条新回复 (auto)", "Auto-translate every reply (auto)")),
              .init(value: "manual", title: model.L("仅手动点击翻译 (manual)", "Manual click only (manual)")),
            ],
            dialogTitle: model.L("输出翻译触发时机", "Output Translation Trigger")
          )
          .frame(width: 268)
        }

        Divider()

        NativeSettingRow(
          model.L("输出显示模式", "Output Display Mode"),
          subtitle: model.L(
            "display-only 仅改写终端展示层，模型历史保持纯英文且不额外消耗中文上下文 Token",
            "display-only translates terminal display while keeping pure English model history"
          )
        ) {
          NativeDropdown(
            selection: Binding(
              get: { outputMode },
              set: {
                outputMode = $0
                saveDraft(showFeedback: false)
              }
            ),
            options: [
              .init(value: "display-only", title: model.L("仅界面显示，保留英文历史 (推荐)", "Display-only · Keep EN history (Recommended)")),
              .init(value: "conversation", title: model.L("同时写入会话历史 (conversation)", "Rewrite conversation transcript")),
            ],
            dialogTitle: model.L("输出显示模式", "Output Display Mode")
          )
          .frame(width: 268)
        }

        Divider()

        NativeSettingRow(
          model.L("用户输入语言", "Input Language"),
          subtitle: model.L("纯英文输入会自动识别并跳过翻译，零额外延迟", "Pure English input is detected locally and skipped with zero delay")
        ) {
          NativeDropdown(
            selection: Binding(
              get: { inputLanguage },
              set: {
                inputLanguage = $0
                saveDraft(showFeedback: false)
              }
            ),
            options: [
              .init(value: "cn", title: model.L("简体中文 (cn)", "Simplified Chinese (cn)")),
              .init(value: "auto", title: model.L("自动识别 (auto)", "Auto detect (auto)")),
              .init(value: "en", title: model.L("英文 (en)", "English (en)")),
              .init(value: "jp", title: model.L("日文 (jp)", "Japanese (jp)")),
              .init(value: "fr", title: model.L("法文 (fr)", "French (fr)")),
            ],
            dialogTitle: model.L("用户输入语言", "Input Language")
          )
          .frame(width: 220)
        }

        Divider()

        NativeSettingRow(
          model.L("发送给 Claude 的语言", "Prompt Language to Claude")
        ) {
          NativeDropdown(
            selection: Binding(
              get: { promptLanguage },
              set: {
                promptLanguage = $0
                saveDraft(showFeedback: false)
              }
            ),
            options: [
              .init(value: "en", title: model.L("英文 (en · 推荐)", "English (en · Recommended)")),
              .init(value: "cn", title: model.L("简体中文 (cn)", "Simplified Chinese (cn)")),
              .init(value: "jp", title: model.L("日文 (jp)", "Japanese (jp)")),
              .init(value: "fr", title: model.L("法文 (fr)", "French (fr)")),
            ],
            dialogTitle: model.L("发送给 Claude 的语言", "Prompt Language to Claude")
          )
          .frame(width: 220)
        }

        Divider()

        NativeSettingRow(
          model.L("要求 Claude 回复语言", "Claude Reply Language")
        ) {
          NativeDropdown(
            selection: Binding(
              get: { claudeLanguage },
              set: {
                claudeLanguage = $0
                saveDraft(showFeedback: false)
              }
            ),
            options: [
              .init(value: "same-as-prompt", title: model.L("跟随发送语言 (推荐)", "Same as prompt (Recommended)")),
              .init(value: "en", title: model.L("英文 (en)", "English (en)")),
              .init(value: "cn", title: model.L("简体中文 (cn)", "Simplified Chinese (cn)")),
              .init(value: "jp", title: model.L("日文 (jp)", "Japanese (jp)")),
              .init(value: "fr", title: model.L("法文 (fr)", "French (fr)")),
            ],
            dialogTitle: model.L("要求 Claude 回复语言", "Claude Reply Language")
          )
          .frame(width: 220)
        }

        Divider()

        NativeSettingRow(
          model.L("终端展示语言", "Terminal Output Language")
        ) {
          NativeDropdown(
            selection: Binding(
              get: { outputLanguage },
              set: {
                outputLanguage = $0
                saveDraft(showFeedback: false)
              }
            ),
            options: [
              .init(value: "cn", title: model.L("简体中文 (cn · 推荐)", "Simplified Chinese (cn · Recommended)")),
              .init(value: "en", title: model.L("英文 (en)", "English (en)")),
              .init(value: "jp", title: model.L("日文 (jp)", "Japanese (jp)")),
              .init(value: "fr", title: model.L("法文 (fr)", "French (fr)")),
              .init(value: "same-as-claude", title: model.L("与回复一致（跳过输出翻译）", "Same as Claude (skip output translation)")),
            ],
            dialogTitle: model.L("终端展示语言", "Terminal Output Language")
          )
          .frame(width: 220)
        }
      }
    }

    // MARK: - Usage Tips

    private var tipsSection: some View {
      NativeSection(model.L("终端快捷键与说明", "Terminal Shortcuts & Notes")) {
        VStack(alignment: .leading, spacing: 6) {
          tipRow(
            badge: "Ctrl+X → Tab",
            text: model.L(
              "在普通终端聚焦输入框上方的翻译控件：按 t 手动翻译过程回复，按 v 切换查看原文 / 译文，按 p / n 切换上一条 / 下一条。",
              "Focus controls above the prompt in standard terminal: t translates, v toggles original/translated, p/n cycles entries."
            )
          )
          tipRow(
            badge: "display-only",
            text: model.L(
              "聊天记录会显示你的中文原文与英文译文双语回显；Claude 上下文和 /export 导出记录始终保留纯英文。",
              "Your prompt shows bilingual echo locally, while Claude's context and /export transcript stay pure English."
            )
          )
          tipRow(
            badge: "Settings",
            text: model.L(
              "如需针对单个项目单独开关，可在 .agentc/settings.json 的 agent 字段添加 \"translatorEnabled\": true / false。",
              "Override per project by setting agent.translatorEnabled (true/false) in .agentc/settings.json."
            )
          )
        }
        .padding(.horizontal, NativeMetrics.rowPadH)
        .padding(.vertical, 10)
      }
    }

    // MARK: - Helpers

    private func pipelineChip(title: String, value: String) -> some View {
      HStack(spacing: 4) {
        Text(title)
          .font(.system(size: 11))
          .foregroundStyle(NativePalette.textTertiary)
        Text(value)
          .font(.system(size: 11.5, weight: .semibold))
          .foregroundStyle(NativePalette.textPrimary)
      }
      .padding(.horizontal, 8)
      .padding(.vertical, 4)
      .background(NativePalette.surfaceSubtle, in: RoundedRectangle(cornerRadius: 5))
    }

    private func tipRow(badge: String, text: String) -> some View {
      HStack(alignment: .top, spacing: 8) {
        Text(badge)
          .font(.system(size: 10.5, weight: .medium, design: .monospaced))
          .foregroundStyle(NativePalette.textSecondary)
          .padding(.horizontal, 6)
          .padding(.vertical, 2)
          .background(NativePalette.surfaceSubtle, in: RoundedRectangle(cornerRadius: 4))
          .frame(minWidth: 96, alignment: .leading)
        Text(text)
          .font(.system(size: 11.5))
          .foregroundStyle(NativePalette.textSecondary)
          .fixedSize(horizontal: false, vertical: true)
      }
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

    private func languageLabel(_ code: String) -> String {
      switch code {
      case "cn": return model.L("中文", "Chinese")
      case "en": return model.L("英文", "English")
      case "jp": return model.L("日文", "Japanese")
      case "fr": return model.L("法文", "French")
      case "auto": return model.L("自动", "Auto")
      default: return code
      }
    }

    private func triggerShortBadge(_ trigger: String) -> String {
      switch trigger {
      case "final": return model.L("最终答复自动译", "Final Auto")
      case "auto": return model.L("全自动翻译", "Full Auto")
      default: return model.L("手动翻译", "Manual")
      }
    }
  }
#endif
