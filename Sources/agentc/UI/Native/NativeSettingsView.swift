#if os(macOS) && canImport(SwiftUI) && canImport(AppKit)
  import AgentIsolation
  import SwiftUI

  struct GlobalProxySettingsPane: View {
    @Bindable var model: NativeAppModel

    var body: some View {
      NativePageScaffold(
        title: model.L("代理", "Proxy"),
        trailing: {
          if !(model.proxyStatus?.nodes.isEmpty ?? true) {
            Button {
              Task { await model.testProxy() }
            } label: {
              if model.isTestingProxy {
                HStack(spacing: 5) {
                  ProgressView().controlSize(.mini)
                  Text(model.L("检测中…", "Checking…"))
                }
              } else {
                Label(model.L("检测出口", "Check Exit"), systemImage: "network.badge.shield.half.filled")
              }
            }
            .buttonStyle(NativeSecondaryButtonStyle())
            .disabled(model.isTestingProxy)
          }
        }
      ) {
        GlobalProxySettingsBlock(model: model)
      }
    }
  }

  struct GlobalProxySettingsBlock: View {
    @Bindable var model: NativeAppModel
    @State private var sourceInput: String = ""
    @State private var customLandingInput: String = ""
    @State private var showCustomLanding = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var proxy: VMProxyStatusResponse {
      model.proxyStatus ?? VMProxyStatusResponse(
        enabled: false,
        mihomoAvailable: false,
        sourceInput: "",
        selectedNode: nil,
        landingProxy: nil,
        nodes: [],
        updatedAt: nil,
        autoSyncTimezone: true,
        cachedRouteTimezone: nil,
        cachedRouteLocation: nil,
        cachedRouteCountryCode: nil
      )
    }

    var body: some View {
      VStack(alignment: .leading, spacing: NativeMetrics.sectionSpacing) {
        NativeSection {
          NativeSettingRow(model.L("全局代理", "Global Proxy")) {
            Toggle(
              "",
              isOn: Binding(
                get: { proxy.enabled },
                set: { model.updateProxy(enabled: $0) }
              )
            )
            .labelsHidden()
            .toggleStyle(.switch)
          }
        }

        if !model.detectedProxySources.isEmpty {
          NativeSection(model.L("自动发现", "Detected Local Configs")) {
            ForEach(Array(model.detectedProxySources.enumerated()), id: \.element.id) { idx, source in
              if idx > 0 { Divider() }
              HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                  HStack(spacing: 6) {
                    Text(source.appName)
                      .font(.body.weight(.medium))
                      .foregroundStyle(NativePalette.textPrimary)
                    NativeBadge(
                      text: model.L("\(source.nodeCount) 节点", "\(source.nodeCount) nodes"),
                      color: NativePalette.accent
                    )
                  }
                  Text(model.shortenPath(source.configPath))
                    .font(.caption.monospaced())
                    .foregroundStyle(NativePalette.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                }
                Spacer()
                Button(model.isImportingProxy ? model.L("导入中…", "Importing…") : model.L("一键导入", "Import")) {
                  Task {
                    await model.importDetectedProxy(source)
                    sourceInput = model.proxyStatus?.sourceInput ?? source.configPath
                  }
                }
                .buttonStyle(NativeSecondaryButtonStyle())
                .disabled(model.isImportingProxy)
              }
              .padding(.horizontal, NativeMetrics.rowPadH)
              .padding(.vertical, NativeMetrics.rowPadV)
            }
          }
        }

        if proxy.enabled || !proxy.nodes.isEmpty {
          NativeSection(model.L("节点与出口", "Nodes & Exit")) {
            VStack(alignment: .leading, spacing: 8) {
              Text(model.L("订阅或配置", "Subscription or YAML"))
                .font(.callout.weight(.medium))
                .foregroundStyle(NativePalette.textPrimary)
              HStack(spacing: 8) {
                NativeTextField(
                  model.L("节点链接、订阅 URL 或本地 YAML 路径", "Node URI, subscription URL, or YAML path"),
                  text: $sourceInput,
                  monospaced: true
                ) {
                  if !sourceInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Task { await model.importProxy(source: sourceInput) }
                  }
                }

                Button(model.L("浏览", "Browse")) {
                  Task {
                    await model.pickProxyYAML()
                    sourceInput = model.proxyStatus?.sourceInput ?? sourceInput
                  }
                }
                .buttonStyle(NativeSecondaryButtonStyle())
                .fixedSize()
                .disabled(model.isImportingProxy)

                Button(model.isImportingProxy ? model.L("导入中…", "Importing…") : model.L("导入", "Import")) {
                  Task { await model.importProxy(source: sourceInput) }
                }
                .buttonStyle(NativePrimaryButtonStyle())
                .disabled(model.isImportingProxy || sourceInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
              }
            }
            .padding(.horizontal, NativeMetrics.rowPadH)
            .padding(.vertical, NativeMetrics.rowPadV)

            Divider()

            NativeSettingRow(model.L("主节点", "Primary Node")) {
              NativeDropdown(
                selection: Binding(
                  get: { proxy.selectedNode ?? proxy.nodes.first?.name ?? "" },
                  set: { if !$0.isEmpty { model.updateProxy(selectedNode: $0) } }
                ),
                options: proxy.nodes.map { .init(value: $0.name, title: "\($0.name) (\($0.type))") },
                placeholder: model.L("未导入节点", "No nodes"),
                isDisabled: proxy.nodes.isEmpty
              )
              .frame(width: NativeMetrics.controlWidth)
            }

            Divider()

            NativeSettingRow(model.L("落地节点", "Landing Node")) {
              NativeDropdown(
                selection: landingBinding,
                options: landingDropdownOptions
              )
              .frame(width: NativeMetrics.controlWidth)
            }

            if showCustomLanding {
              Divider()
              HStack(spacing: 8) {
                NativeTextField("socks5://user:pass@ip:port", text: $customLandingInput, monospaced: true)
                Button(model.L("应用", "Apply")) {
                  let val = customLandingInput.trimmingCharacters(in: .whitespacesAndNewlines)
                  model.updateProxy(landingProxy: val)
                  NativeMotion.run(NativeMotion.disclosure, reduceMotion: reduceMotion) {
                    showCustomLanding = false
                  }
                }
                .buttonStyle(NativePrimaryButtonStyle())
                Button(model.L("取消", "Cancel")) {
                  NativeMotion.run(NativeMotion.disclosure, reduceMotion: reduceMotion) {
                    showCustomLanding = false
                  }
                }
                .buttonStyle(NativeSecondaryButtonStyle())
              }
              .padding(.horizontal, NativeMetrics.rowPadH)
              .padding(.vertical, 9)
              .background(NativePalette.surfaceSubtle.opacity(0.5))
              .transition(NativeMotion.disclosureTransition(reduceMotion: reduceMotion))
            }

            Divider()

            NativeSettingRow(
              model.L("自动同步时区", "Auto-sync Timezone"),
              subtitle: proxy.cachedRouteTimezone.map { tz in
                let loc = proxy.cachedRouteLocation.map { " (\($0))" } ?? ""
                return "\(tz)\(loc)"
              }
            ) {
              Toggle(
                "",
                isOn: Binding(
                  get: { proxy.autoSyncTimezone },
                  set: { model.updateProxy(autoSyncTimezone: $0) }
                )
              )
              .toggleStyle(.switch)
              .labelsHidden()
            }

            Divider()

            HStack(alignment: .center, spacing: 16) {
              VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                  Text(model.L("出口检测", "Exit Verification"))
                    .font(.callout.weight(.medium))
                    .foregroundStyle(NativePalette.textPrimary)
                  if let res = model.proxyTestResult {
                    let (badgeText, badgeColor): (String, Color) = {
                      switch res.verdict {
                      case "clean":
                        return (model.L("住宅 / 推荐", "Clean"), NativePalette.success)
                      case "datacenter":
                        return (model.L("机房 / 代理", "Datacenter"), NativePalette.warning)
                      default:
                        return (model.L("受限 / 不可用", "Blocked"), NativePalette.danger)
                      }
                    }()
                    NativeBadge(text: badgeText, color: badgeColor)
                  }
                }

                if let res = model.proxyTestResult {
                  if res.ok {
                    let location = [res.city, res.countryCode].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
                    let ipType: String = {
                      if res.isProxy == true { return model.L("已知代理 / VPN", "Proxy / VPN") }
                      if res.isHosting == true { return model.L("机房 IP (Hosting)", "Datacenter (Hosting)") }
                      if res.isMobile == true { return model.L("移动网络 (Mobile)", "Mobile ISP") }
                      if res.isHosting == false { return model.L("住宅 / 家宽 ISP", "Residential ISP") }
                      return model.L("未知类型", "Unknown")
                    }()
                    let dualText: String = {
                      if let eq = res.dualExitConsistent {
                        return eq
                          ? model.L("双出口一致（默认 = Cloudflare）", "Dual-exit aligned (Default = Cloudflare)")
                          : model.L("双出口不一致（默认 \(res.exitIP ?? "-") / CF \(res.cloudflareExitIP ?? "-")）", "Split exit (Default \(res.exitIP ?? "-") / CF \(res.cloudflareExitIP ?? "-"))")
                      }
                      return model.L("出口 \(res.exitIP ?? "-")", "Exit \(res.exitIP ?? "-")")
                    }()
                    VStack(alignment: .leading, spacing: 3) {
                      Text(
                        model.L(
                          "出口 \(res.exitIP ?? "-")\(location.isEmpty ? "" : " · \(location)") · \(ipType)",
                          "Exit \(res.exitIP ?? "-")\(location.isEmpty ? "" : " · \(location)") · \(ipType)"
                        )
                      )
                      .font(.caption.monospaced())
                      .foregroundStyle(res.unsupportedRegion == true ? NativePalette.danger : NativePalette.textPrimary)
                      .textSelection(.enabled)

                      if let isp = res.isp, !isp.isEmpty {
                        Text("\(isp)\(res.asn.map { " · \($0)" } ?? "")")
                          .font(.caption2.monospaced())
                          .foregroundStyle(NativePalette.textSecondary)
                      }

                      Text(
                        "\(dualText) · DNS \(res.dnsLatencyMs ?? 0)ms · API \(res.apiLatencyMs ?? 0)ms"
                      )
                      .font(.caption2.monospaced())
                      .foregroundStyle(res.dualExitConsistent == false ? NativePalette.warning : NativePalette.textSecondary)

                      if res.unsupportedRegion == true {
                        Text(model.L("警告：出口位于受限地区，请更换海外节点。", "Warning: exit region is unsupported. Switch node."))
                          .font(.caption)
                          .foregroundStyle(NativePalette.danger)
                      }
                    }
                  } else {
                    Text(res.error ?? model.L("连接失败", "Connection failed"))
                      .font(.caption.monospaced())
                      .foregroundStyle(NativePalette.danger)
                      .textSelection(.enabled)
                  }
                } else {
                  Text(model.L("验证出口 IP 地区、ISP 与双栈一致性", "Verify exit IP country, ISP, and dual-stack match"))
                    .font(.caption)
                    .foregroundStyle(NativePalette.textSecondary)
                }
              }
              .frame(maxWidth: .infinity, alignment: .leading)

              Button {
                Task { await model.testProxy() }
              } label: {
                if model.isTestingProxy {
                  HStack(spacing: 5) {
                    ProgressView().controlSize(.small)
                    Text(model.L("检测中…", "Testing…"))
                  }
                } else {
                  Text(model.L("立即检测", "Check Now"))
                }
              }
              .buttonStyle(NativeSecondaryButtonStyle())
              .disabled(model.isTestingProxy || proxy.nodes.isEmpty)
            }
            .padding(.horizontal, NativeMetrics.rowPadH)
            .padding(.vertical, NativeMetrics.rowPadV)
          }
        }
      }
      .onAppear {
        sourceInput = proxy.sourceInput
      }
      .onChange(of: proxy.sourceInput) { _, newVal in
        if sourceInput.isEmpty { sourceInput = newVal }
      }
    }

    private var landingDropdownOptions: [NativeDropdown<String>.Option] {
      var opts: [NativeDropdown<String>.Option] = [
        .init(value: "", title: model.L("不使用", "None"))
      ]
      for node in proxy.nodes where node.name != proxy.selectedNode {
        opts.append(.init(value: node.name, title: "\(node.name) (\(node.type))"))
      }
      if let cur = proxy.landingProxy, !cur.isEmpty,
        !proxy.nodes.contains(where: { $0.name == cur })
      {
        opts.append(.init(value: cur, title: cur))
      }
      opts.append(.init(value: "__custom__", title: model.L("手动输入 SOCKS5…", "Custom SOCKS5…")))
      return opts
    }

    private var landingBinding: Binding<String> {
      Binding(
        get: { proxy.landingProxy ?? "" },
        set: { newVal in
          NativeMotion.run(NativeMotion.disclosure, reduceMotion: reduceMotion) {
            if newVal == "__custom__" {
              customLandingInput = proxy.landingProxy ?? ""
              showCustomLanding = true
            } else {
              showCustomLanding = false
              model.updateProxy(landingProxy: newVal)
            }
          }
        }
      )
    }
  }

  struct ProjectSettingsSheet: View {
    @Bindable var model: NativeAppModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var activeSummary: WorkspaceSummary? {
      model.workspaces?.workspaces.first(where: { $0.path == model.activeWorkspacePath })
    }

    private var workspaceBinding: Binding<String> {
      Binding(
        get: { model.activeWorkspacePath },
        set: { newPath in
          if !newPath.isEmpty && newPath != model.activeWorkspacePath {
            model.selectWorkspace(path: newPath)
          }
        }
      )
    }

    var body: some View {
      VStack(spacing: 0) {
        HStack(spacing: 10) {
          WorkspaceIconBadge(
            icon: activeSummary?.icon,
            colorToken: activeSummary?.iconColor,
            size: 28
          )

          VStack(alignment: .leading, spacing: 1.5) {
            HStack(spacing: 7) {
              Text(model.L("项目配置", "Project Settings"))
                .font(.headline)
                .foregroundStyle(NativePalette.textPrimary)
              NativeBadge(text: model.activeWorkspaceName, color: NativePalette.accent)
            }
            Text(model.shortenPath(model.activeWorkspacePath))
              .font(.caption.monospaced())
              .foregroundStyle(NativePalette.textSecondary)
              .lineLimit(1)
              .truncationMode(.middle)
          }

          Spacer(minLength: 8)

          if (model.workspaces?.workspaces.count ?? 0) > 1 {
            NativeDropdown(
              selection: workspaceBinding,
              options: (model.workspaces?.workspaces ?? []).map {
                .init(value: $0.path, title: $0.name)
              },
              leadingIcon: "folder"
            )
            .frame(width: 176)
          }

          Button(model.L("完成", "Done")) {
            dismiss()
          }
          .buttonStyle(NativePrimaryButtonStyle())
          .keyboardShortcut(.defaultAction)
        }
        .padding(.horizontal, 20)
        .padding(.top, 16)
        .padding(.bottom, 12)

        HStack {
          NativeSegmentedControl(
            selection: $model.projectSettingsTab,
            options: [
              .init(value: .runtime, title: model.L("运行", "Runtime")),
              .init(value: .files, title: model.L("目录", "Files")),
              .init(value: .tools, title: model.L("桥接", "Bridge")),
              .init(value: .identity, title: model.L("身份", "Identity")),
              .init(value: .json, title: "JSON"),
            ]
          )
          Spacer()
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 12)

        Divider()

        ScrollView(.vertical) {
          Group {
            switch model.projectSettingsTab {
            case .runtime:
              WorkspaceRuntimeSettingsPane(model: model)
            case .files:
              WorkspaceFilesSettingsPane(model: model)
            case .tools:
              WorkspaceAdvancedSettingsPane(model: model)
            case .identity:
              WorkspacePersonaSettingsPane(model: model)
            case .json:
              WorkspaceJSONSettingsPane(model: model)
            }
          }
          .id(model.projectSettingsTab)
          .transition(.opacity)
          .padding(20)
          .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .animation(reduceMotion ? NativeMotion.reducedFade : NativeMotion.contentSwap, value: model.projectSettingsTab)
      }
      .frame(width: 720, height: 560)
      .background(NativePalette.canvas)
    }
  }

  private struct WorkspaceRuntimeSettingsPane: View {
    @Bindable var model: NativeAppModel
    @State private var showCustomImageInput = false
    @State private var customImageDraft = ""

    private static let customImageSentinel = "__custom_image__"

    private struct PresetImage {
      let ref: String
      let zhTitle: String
      let enTitle: String
    }

    private static let recommendedImages: [PresetImage] = [
      PresetImage(
        ref: "ghcr.io/jimmyrogue/agentc-dev:latest",
        zhTitle: "全能开发版 (agentc-dev · 推荐)",
        enTitle: "Full Dev (agentc-dev · Recommended)"
      ),
      PresetImage(
        ref: "ubuntu:24.04",
        zhTitle: "Ubuntu 24.04 LTS (官方标准)",
        enTitle: "Ubuntu 24.04 LTS (Official)"
      ),
      PresetImage(
        ref: "debian:bookworm",
        zhTitle: "Debian 12 Bookworm (官方标准)",
        enTitle: "Debian 12 Bookworm (Official)"
      ),
      PresetImage(
        ref: "node:24-bookworm",
        zhTitle: "Node.js 24 LTS (Debian)",
        enTitle: "Node.js 24 LTS (Debian)"
      ),
      PresetImage(
        ref: "python:3.12-bookworm",
        zhTitle: "Python 3.12 (Debian)",
        enTitle: "Python 3.12 (Debian)"
      ),
      PresetImage(
        ref: "golang:1.24-bookworm",
        zhTitle: "Go 1.24 (Debian)",
        enTitle: "Go 1.24 (Debian)"
      ),
      PresetImage(
        ref: "rust:1-bookworm",
        zhTitle: "Rust Stable (Debian)",
        enTitle: "Rust Stable (Debian)"
      ),
    ]

    private var currentSettings: ProjectSettings {
      model.project?.settings ?? ProjectSettings()
    }

    private var currentAgent: ProjectSettings.AgentSettings {
      currentSettings.agent ?? ProjectSettings.AgentSettings()
    }

    private var selectedDefaultAgentID: String {
      let configs = currentAgent.configurations ?? []
      return configs.last(where: { model.interactiveAgentIDs.contains($0) }) ?? "claude"
    }

    private var cliPreviewCommand: String {
      var parts = ["agentc", "run"]
      let prof = currentAgent.profile?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
      if !prof.isEmpty && prof != "default" {
        parts.append("--profile \(prof)")
      }
      if let cpus = currentAgent.cpus, cpus != 4 {
        parts.append("--cpus \(cpus)")
      }
      if let mem = currentAgent.memoryMiB, mem != 4096 {
        parts.append("--memory \(mem)")
      }
      if let img = currentAgent.image, !img.isEmpty, img != SharedOptions.defaultImage {
        parts.append("--image \(img)")
      }
      parts.append(selectedDefaultAgentID)
      return parts.joined(separator: " ")
    }

    var body: some View {
      VStack(alignment: .leading, spacing: NativeMetrics.sectionSpacing) {
        NativeSection(model.L("运行环境", "Environment")) {
          NativeSettingRow(model.L("默认助手", "Default Agent")) {
            HStack(spacing: 6) {
              ForEach(model.orderedAgents.prefix(4)) { agent in
                let active = selectedDefaultAgentID == agent.id
                Button {
                  saveDefaultAgent(agent.id)
                } label: {
                  HStack(spacing: 5) {
                    AgentBrandBadge(agentId: agent.id, size: 16)
                    Text(shortAgentTitle(agent))
                      .font(.caption.weight(active ? .semibold : .medium))
                      .foregroundStyle(active ? NativePalette.textPrimary : NativePalette.textSecondary)
                  }
                  .padding(.horizontal, 8.5)
                  .frame(height: 26)
                  .background(
                    RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
                      .fill(active ? NativePalette.surfaceSubtle : NativePalette.surface)
                  )
                  .overlay(
                    RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
                      .strokeBorder(active ? NativePalette.accent.opacity(0.6) : NativePalette.border, lineWidth: 1)
                  )
                }
                .buttonStyle(.plain)
              }
            }
          }

          Divider()

          NativeSettingRow(model.L("容器镜像", "Container Image")) {
            NativeDropdown(
              selection: imageBinding,
              options: imageDropdownOptions
            )
            .frame(width: 280)
          }

          if showCustomImageInput {
            Divider()
            HStack(spacing: 8) {
              NativeTextField(
                model.L("例如 ghcr.io/your-org/dev:latest 或 ubuntu:24.04", "e.g. ghcr.io/your-org/dev:latest or ubuntu:24.04"),
                text: $customImageDraft,
                monospaced: true
              ) {
                commitCustomImage()
              }
              Button(model.L("应用", "Apply")) {
                commitCustomImage()
              }
              .buttonStyle(NativePrimaryButtonStyle())
              .disabled(customImageDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
              Button(model.L("取消", "Cancel")) {
                showCustomImageInput = false
              }
              .buttonStyle(NativeSecondaryButtonStyle())
            }
            .padding(.horizontal, NativeMetrics.rowPadH)
            .padding(.vertical, 9)
            .background(NativePalette.surfaceSubtle.opacity(0.5))
          }
        }

        NativeSection(model.L("资源与账号", "Resources & Profile")) {
          NativeSettingRow(model.L("CPU 与内存", "CPU & Memory")) {
            HStack(spacing: 8) {
              NativeDropdown(selection: cpuBinding, options: cpuDropdownOptions)
                .frame(width: 112)
              NativeDropdown(selection: memBinding, options: memDropdownOptions)
                .frame(width: 112)
            }
          }

          Divider()

          NativeSettingRow(
            model.L("账号方案", "Account Profile"),
            subtitle: model.activeProfileIdentity?.boundCountryCode.map { cc in
              model.L("绑定地区 \(cc.uppercased())", "Bound region \(cc.uppercased())")
            }
          ) {
            HStack(spacing: 8) {
              NativeDropdown(
                selection: profileBinding,
                options: profileDropdownOptions,
                leadingIcon: "person.crop.circle"
              )
              .frame(width: 184)

              Button(model.L("管理方案", "Profiles")) {
                model.isShowingProjectSettings = false
                model.openAgents(.profiles, profile: model.activeProfileName)
              }
              .buttonStyle(NativeSecondaryButtonStyle())
            }
          }
        }

        NativeSection(model.L("命令行", "CLI")) {
          HStack(spacing: 10) {
            Text(cliPreviewCommand)
              .font(.system(size: 12, design: .monospaced))
              .foregroundStyle(NativePalette.textPrimary)
              .textSelection(.enabled)
              .lineLimit(1)
              .truncationMode(.middle)
              .frame(maxWidth: .infinity, alignment: .leading)

            Button {
              model.copyText(cliPreviewCommand, toastMessage: model.L("已复制 CLI 命令", "Copied CLI command"))
            } label: {
              Label(model.L("复制命令", "Copy"), systemImage: "doc.on.doc")
            }
            .buttonStyle(NativeSecondaryButtonStyle(compact: true))
          }
          .padding(.horizontal, NativeMetrics.rowPadH)
          .padding(.vertical, 10)
          .background(NativePalette.surfaceCode)
        }
      }
    }

    private func shortAgentTitle(_ agent: KnownAgentDescriptor) -> String {
      switch agent.id {
      case "claude": return "Claude"
      case "codex": return "Codex"
      case "copilot": return "Copilot"
      case "agy": return "AGY"
      default: return agent.name
      }
    }

    private func saveDefaultAgent(_ agentId: String) {
      var s = currentSettings
      var a = s.agent ?? ProjectSettings.AgentSettings()
      let envLayers = (a.configurations ?? []).filter { !model.interactiveAgentIDs.contains($0) }
      a.configurations = envLayers + [agentId]
      s.agent = a
      model.saveProjectSettings(s)
    }

    private func commitCustomImage() {
      let trimmed = customImageDraft.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !trimmed.isEmpty else { return }
      var s = currentSettings
      var a = s.agent ?? ProjectSettings.AgentSettings()
      a.image = trimmed == SharedOptions.defaultImage ? nil : trimmed
      s.agent = a
      model.saveProjectSettings(s, toastMessage: model.L("容器镜像已更新", "Image updated"))
      showCustomImageInput = false
    }

    private var imageDropdownOptions: [NativeDropdown<String>.Option] {
      let localRefs = Set(
        (model.images?.images ?? [])
          .filter { !$0.isSystemImage }
          .map(\.reference)
      )
      let downloadedSuffix = model.L(" · 已缓存", " · Cached")
      var options: [NativeDropdown<String>.Option] = []
      var seen: Set<String> = ["", SharedOptions.defaultImage]

      let defaultHasLocal = localRefs.contains(SharedOptions.defaultImage)
      options.append(
        .init(
          value: "",
          title: model.L("精简默认版 (agentc)", "Minimal Default (agentc)")
            + (defaultHasLocal ? downloadedSuffix : "")
        )
      )

      for preset in Self.recommendedImages {
        seen.insert(preset.ref)
        let label = model.L(preset.zhTitle, preset.enTitle)
        let suffix = localRefs.contains(preset.ref) ? downloadedSuffix : ""
        options.append(.init(value: preset.ref, title: label + suffix))
      }

      for ref in localRefs.sorted() where !seen.contains(ref) {
        seen.insert(ref)
        options.append(.init(value: ref, title: ref + downloadedSuffix))
      }

      if let cur = currentAgent.image, !cur.isEmpty, !seen.contains(cur) {
        seen.insert(cur)
        options.append(.init(value: cur, title: cur + model.L(" (自定义)", " (Custom)")))
      }

      options.append(
        .init(
          value: Self.customImageSentinel,
          title: model.L("输入自定义镜像…", "Custom Image…")
        )
      )
      return options
    }

    private var imageBinding: Binding<String> {
      Binding(
        get: {
          let raw = currentAgent.image ?? ""
          return raw == SharedOptions.defaultImage ? "" : raw
        },
        set: { newValue in
          if newValue == Self.customImageSentinel {
            customImageDraft = currentAgent.image ?? ""
            showCustomImageInput = true
            return
          }
          showCustomImageInput = false
          var s = currentSettings
          var a = s.agent ?? ProjectSettings.AgentSettings()
          a.image = newValue.isEmpty ? nil : newValue
          s.agent = a
          model.saveProjectSettings(s, toastMessage: model.L("容器镜像已更新", "Image updated"))
        }
      )
    }

    private var cpuBinding: Binding<Int> {
      Binding(
        get: { currentAgent.cpus ?? 4 },
        set: { newValue in
          var s = currentSettings
          var a = s.agent ?? ProjectSettings.AgentSettings()
          a.cpus = newValue
          s.agent = a
          model.saveProjectSettings(s)
        }
      )
    }

    private var memBinding: Binding<Int> {
      Binding(
        get: { currentAgent.memoryMiB ?? 4096 },
        set: { newValue in
          var s = currentSettings
          var a = s.agent ?? ProjectSettings.AgentSettings()
          a.memoryMiB = newValue
          s.agent = a
          model.saveProjectSettings(s)
        }
      )
    }

    private var cpuDropdownOptions: [NativeDropdown<Int>.Option] {
      let cur = cpuBinding.wrappedValue
      var vals = [2, 4, 6, 8]
      if !vals.contains(cur) { vals.append(cur); vals.sort() }
      return vals.map { .init(value: $0, title: "\($0) CPU") }
    }

    private var memDropdownOptions: [NativeDropdown<Int>.Option] {
      let cur = memBinding.wrappedValue
      var vals = [2048, 4096, 8192, 16384]
      if !vals.contains(cur) { vals.append(cur); vals.sort() }
      return vals.map { mib in
        let title = mib % 1024 == 0 ? "\(mib / 1024) GB" : "\(mib) MB"
        return .init(value: mib, title: title)
      }
    }

    private var isolatedProfileSlug: String {
      let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
      let cleaned = model.activeWorkspaceName.unicodeScalars.map { allowed.contains($0) ? Character($0) : "-" }
      let slug = String(cleaned).trimmingCharacters(in: CharacterSet(charactersIn: "-")).lowercased()
      return slug.isEmpty ? "workspace" : String(slug.prefix(32))
    }

    private var profileDropdownOptions: [NativeDropdown<String>.Option] {
      var existing = (model.profiles?.profiles.map(\.name) ?? []).filter { $0 != "default" }
      if let cur = currentAgent.profile, !cur.isEmpty, cur != "default", !existing.contains(cur) {
        existing.append(cur)
      }
      var opts: [NativeDropdown<String>.Option] = [.init(value: "", title: "default")]
      opts += existing.map { .init(value: $0, title: $0) }
      let slug = isolatedProfileSlug
      if !existing.contains(slug) {
        opts.append(
          .init(
            value: "__create_isolated__",
            title: model.L("＋ 新建专属方案 (\(slug))", "+ New Profile (\(slug))")
          )
        )
      }
      return opts
    }

    private var profileBinding: Binding<String> {
      Binding(
        get: {
          let p = currentAgent.profile ?? ""
          return p == "default" ? "" : p
        },
        set: { newValue in
          var s = currentSettings
          var a = s.agent ?? ProjectSettings.AgentSettings()
          if newValue == "__create_isolated__" {
            let slug = isolatedProfileSlug
            model.createProfile(name: slug)
            a.profile = slug
          } else {
            a.profile = newValue.isEmpty ? nil : newValue
          }
          s.agent = a
          model.saveProjectSettings(
            s,
            toastMessage: newValue == "__create_isolated__"
              ? model.L("已创建并绑定独立方案 \(isolatedProfileSlug)", "Created and bound profile \(isolatedProfileSlug)")
              : nil
          )
          model.refreshActiveProfileIdentity()
        }
      )
    }
  }

  private struct EnvPair: Identifiable {
    let id = UUID()
    var key: String
    var val: String
  }

  private struct WorkspaceFilesSettingsPane: View {
    @Bindable var model: NativeAppModel
    @State private var excludesList: [String] = []
    @State private var mountsList: [String] = []
    @State private var envPairs: [EnvPair] = []
    @State private var isLoading = false
    @State private var autoSaveTask: Task<Void, Never>?

    private var currentSettings: ProjectSettings {
      model.project?.settings ?? ProjectSettings()
    }

    var body: some View {
      VStack(alignment: .leading, spacing: NativeMetrics.sectionSpacing) {
        NativeSection(model.L("目录与路径", "Directories & Paths")) {
          VStack(alignment: .leading, spacing: 8) {
            Text(model.L("隐藏路径", "Hidden Paths"))
              .font(.callout.weight(.medium))
              .foregroundStyle(NativePalette.textPrimary)

            NativeTokenListEditor(
              items: $excludesList,
              placeholder: model.L("相对路径（如 .env 或 secrets）", "Relative path (e.g. .env or secrets)"),
              addLabel: model.L("添加", "Add"),
              onChange: { saveNow(showToast: false) }
            )
          }
          .padding(.horizontal, NativeMetrics.rowPadH)
          .padding(.vertical, NativeMetrics.rowPadV)

          Divider()

          VStack(alignment: .leading, spacing: 8) {
            Text(model.L("额外挂载目录", "Extra Host Mounts"))
              .font(.callout.weight(.medium))
              .foregroundStyle(NativePalette.textPrimary)

            NativeTokenListEditor(
              items: $mountsList,
              placeholder: model.L("宿主机路径（如 ~/.gitconfig 或 ~/docs）", "Host path (e.g. ~/.gitconfig or ~/docs)"),
              addLabel: model.L("添加", "Add"),
              pickFolderLabel: model.L("选择目录…", "Choose Folder…"),
              onPickFolder: {
                if let url = await UIWindow.pickFolder() {
                  return model.shortenPath(url.path)
                }
                return nil
              },
              onChange: { saveNow(showToast: false) }
            )
          }
          .padding(.horizontal, NativeMetrics.rowPadH)
          .padding(.vertical, NativeMetrics.rowPadV)

          if !sensitiveMountWarnings.isEmpty {
            Divider()
            HStack(spacing: 8) {
              Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(NativePalette.warning)
                .font(.caption)
              Text(
                model.L(
                  "敏感路径：\(sensitiveMountWarnings.joined(separator: ", ")) 可能暴露本机凭证",
                  "Sensitive paths: \(sensitiveMountWarnings.joined(separator: ", ")) may expose host credentials"
                )
              )
              .font(.caption)
              .foregroundStyle(NativePalette.textPrimary)
              Spacer()
            }
            .padding(.horizontal, NativeMetrics.rowPadH)
            .padding(.vertical, 8)
            .background(NativePalette.warning.opacity(0.08))
          }

          Divider()

          NativeSettingRow(model.L("容器路径映射", "Container Mount Path")) {
            NativeDropdown(
              selection: mountSchemeBinding,
              options: [
                .init(value: "", title: model.L("默认隔离 (/workspace)", "Default Isolated (/workspace)")),
                .init(value: "workspace", title: "/workspace"),
                .init(value: "host", title: model.L("保持宿主机原路径", "Mirror Host Path")),
              ]
            )
            .frame(width: NativeMetrics.controlWidth)
          }
        }

        NativeSection(
          model.L("环境变量", "Environment Variables"),
          headerTrailing: {
            Button {
              envPairs.append(EnvPair(key: "", val: ""))
            } label: {
              Label(model.L("添加变量", "Add Variable"), systemImage: "plus")
            }
            .buttonStyle(NativeSecondaryButtonStyle(compact: true))
          }
        ) {
          if envPairs.isEmpty {
            NativeEmptyCardRow(text: model.L("未配置额外环境变量", "No custom environment variables"))
          } else {
            ForEach($envPairs) { $pair in
              if pair.id != envPairs.first?.id { Divider() }
              HStack(spacing: 8) {
                NativeTextField("KEY", text: $pair.key, monospaced: true) {
                  saveNow(showToast: true)
                }
                .frame(width: 190)
                .onChange(of: pair.key) { _, _ in scheduleAutoSave() }

                Text("=")
                  .font(.callout.monospaced())
                  .foregroundStyle(NativePalette.textSecondary)

                NativeTextField("VALUE", text: $pair.val, monospaced: true) {
                  saveNow(showToast: true)
                }
                .onChange(of: pair.val) { _, _ in scheduleAutoSave() }

                Button(role: .destructive) {
                  envPairs.removeAll { $0.id == pair.id }
                  saveNow(showToast: false)
                } label: {
                  Image(systemName: "minus.circle")
                }
                .buttonStyle(NativeIconButtonStyle())
              }
              .padding(.horizontal, NativeMetrics.rowPadH)
              .padding(.vertical, 8)
            }
          }
        }
      }
      .onAppear { loadFromModel() }
      .onChange(of: model.project?.workspacePath) { _, _ in loadFromModel() }
      .onDisappear { autoSaveTask?.cancel() }
    }

    private var sensitiveMountWarnings: [String] {
      let home = FileManager.default.homeDirectoryForCurrentUser.path
      let riskySuffixes = [
        "/.ssh", "/.aws", "/.gnupg", "/.kube", "/.docker",
        "/Library/Keychains", "/Library/Cookies", "/.config/gh", "/.netrc", "/.npmrc",
      ]
      return mountsList.filter { raw in
        let expanded: String
        if raw == "~" {
          expanded = home
        } else if raw.hasPrefix("~/") {
          expanded = home + String(raw.dropFirst(1))
        } else {
          expanded = raw
        }
        let clean = URL(fileURLWithPath: expanded).standardizedFileURL.path
        if clean == "/" || clean == home || clean == "/Users" { return true }
        return riskySuffixes.contains { suffix in
          clean == home + suffix || clean.hasPrefix(home + suffix + "/")
        }
      }
    }

    private func loadFromModel() {
      autoSaveTask?.cancel()
      isLoading = true
      let a = currentSettings.agent
      excludesList = a?.excludes ?? []
      mountsList = a?.additionalMounts ?? []
      let env = a?.environment ?? [:]
      envPairs = env.keys.sorted().map { EnvPair(key: $0, val: env[$0] ?? "") }
      DispatchQueue.main.async { isLoading = false }
    }

    private func scheduleAutoSave() {
      guard !isLoading else { return }
      autoSaveTask?.cancel()
      autoSaveTask = Task {
        try? await Task.sleep(for: .milliseconds(600))
        guard !Task.isCancelled else { return }
        saveNow(showToast: false)
      }
    }

    private func saveNow(showToast: Bool) {
      autoSaveTask?.cancel()
      var s = currentSettings
      var a = s.agent ?? ProjectSettings.AgentSettings()
      let cleanExcludes = excludesList.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
      let cleanMounts = mountsList.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
      a.excludes = cleanExcludes.isEmpty ? nil : cleanExcludes
      a.additionalMounts = cleanMounts.isEmpty ? nil : cleanMounts
      var dict: [String: String] = [:]
      for pair in envPairs {
        let k = pair.key.trimmingCharacters(in: .whitespacesAndNewlines)
        if !k.isEmpty { dict[k] = pair.val }
      }
      a.environment = dict.isEmpty ? nil : dict
      s.agent = a
      model.saveProjectSettings(s, toastMessage: showToast ? model.L("已保存", "Saved") : nil)
    }

    private var mountSchemeBinding: Binding<String> {
      Binding(
        get: { currentSettings.agent?.mountPathScheme?.rawValue ?? "" },
        set: { raw in
          var s = currentSettings
          var a = s.agent ?? ProjectSettings.AgentSettings()
          a.mountPathScheme = MountPathScheme(rawValue: raw)
          s.agent = a
          model.saveProjectSettings(s)
        }
      )
    }
  }

  private struct WorkspacePersonaSettingsPane: View {
    @Bindable var model: NativeAppModel
    @State private var hostname = ""
    @State private var timezone = ""
    @State private var locale = ""
    @State private var socks5Proxy = ""
    @State private var socks5Dns = ""
    @State private var telemetryMode = "minimal"
    @State private var strictRegionGuard = false
    @State private var captureLocalOTel = false
    @State private var isLoading = false
    @State private var autoSaveTask: Task<Void, Never>?

    private var currentSettings: ProjectSettings {
      model.project?.settings ?? ProjectSettings()
    }

    private var effectiveDefaultHostname: String {
      model.activeProfileIdentity?.defaultHostname ?? "dev"
    }

    var body: some View {
      VStack(alignment: .leading, spacing: NativeMetrics.sectionSpacing) {
        if !model.cachedPreflightWarnings.isEmpty {
          VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(model.cachedPreflightWarnings.enumerated()), id: \.offset) { _, msg in
              NativeCalloutBanner(
                icon: "exclamationmark.triangle.fill",
                tone: NativePalette.warning,
                message: msg
              )
            }
          }
        }

        NativeSection(model.L("隐私与保护", "Privacy & Protection")) {
          NativeSettingRow(model.L("遥测过滤", "Telemetry Filter")) {
            NativeDropdown(
              selection: Binding(
                get: { telemetryMode },
                set: { newValue in
                  telemetryMode = newValue
                  saveNow(showToast: false)
                }
              ),
              options: [
                .init(value: "minimal", title: model.L("精简过滤（推荐）", "Minimal (Recommended)")),
                .init(value: "silent", title: model.L("全静默拦截", "Silent (Block All)")),
                .init(value: "default", title: model.L("保持上游默认", "Upstream Default")),
              ]
            )
            .frame(width: NativeMetrics.controlWidth)
          }

          Divider()

          NativeSettingRow(
            model.L("出口地区启动保护", "Exit-Region Guard"),
            subtitle: model.L("出口未验证或与账号地区不一致时阻止启动", "Block launch on unverified or mismatched exit region")
          ) {
            Toggle(
              "",
              isOn: Binding(
                get: { strictRegionGuard },
                set: { newValue in
                  strictRegionGuard = newValue
                  saveNow(showToast: false)
                }
              )
            )
            .toggleStyle(.switch)
            .labelsHidden()
          }

          Divider()

          NativeSettingRow(model.L("本地 OTel 捕获", "Local OTel Capture")) {
            Toggle(
              "",
              isOn: Binding(
                get: { captureLocalOTel },
                set: { newValue in
                  captureLocalOTel = newValue
                  saveNow(showToast: false)
                }
              )
            )
            .toggleStyle(.switch)
            .labelsHidden()
          }
        }

        NativeSection(
          model.L("主机名与设备标识", "Hostname & Identity"),
          headerTrailing: {
            Button {
              Task { await autoMatchFromRoute() }
            } label: {
              if model.isDetectingPersona {
                HStack(spacing: 5) {
                  ProgressView().controlSize(.mini)
                  Text(model.L("匹配中…", "Matching…"))
                }
              } else {
                Label(model.L("按出口匹配", "Match Exit"), systemImage: "location.viewfinder")
              }
            }
            .buttonStyle(NativeSecondaryButtonStyle(compact: true))
            .disabled(model.isDetectingPersona)
          }
        ) {
          NativeSettingRow(model.L("主机名", "Guest Hostname")) {
            HStack(spacing: 6) {
              NativeTextField(effectiveDefaultHostname, text: $hostname, monospaced: true) {
                saveNow(showToast: true)
              }
              .frame(width: NativeMetrics.controlWidth - 34)
              .onChange(of: hostname) { _, _ in scheduleAutoSave() }

              Button {
                hostname = ProxySidecar.randomHostname()
                saveNow(showToast: false)
              } label: {
                Image(systemName: "shuffle")
              }
              .buttonStyle(NativeIconButtonStyle())
              .focusEffectDisabled()
              .help(model.L("随机生成主机名", "Randomize hostname"))
            }
          }

          Divider()

          NativeSettingRow(model.L("时区覆盖", "Timezone Override")) {
            NativeTextField(
              model.proxyStatus?.cachedRouteTimezone ?? "America/Los_Angeles",
              text: $timezone,
              monospaced: true
            ) {
              saveNow(showToast: true)
            }
            .frame(width: NativeMetrics.controlWidth)
            .onChange(of: timezone) { _, _ in scheduleAutoSave() }
          }

          Divider()

          NativeSettingRow(model.L("系统语言区域", "System Locale")) {
            NativeTextField("en_US.UTF-8", text: $locale, monospaced: true) {
              saveNow(showToast: true)
            }
            .frame(width: NativeMetrics.controlWidth)
            .onChange(of: locale) { _, _ in scheduleAutoSave() }
          }

          if let pid = model.activeProfileIdentity {
            Divider()
            NativeSettingRow(
              "Machine ID / MAC",
              subtitle: "\(String(pid.machineId.prefix(16)))… · \(pid.guestMACString)"
            ) {
              Button(model.L("重置指纹", "Reset Device ID")) {
                model.resetActiveProfileIdentity()
              }
              .buttonStyle(NativeSecondaryButtonStyle(compact: true))
            }
          }
        }

        NativeSection(model.L("独立 SOCKS5", "Custom SOCKS5")) {
          NativeSettingRow(model.L("SOCKS5 地址", "SOCKS5 URL")) {
            NativeTextField("socks5://127.0.0.1:1080", text: $socks5Proxy, monospaced: true) {
              saveNow(showToast: true)
            }
            .frame(width: NativeMetrics.controlWidth)
            .onChange(of: socks5Proxy) { _, _ in scheduleAutoSave() }
          }

          if !socks5Proxy.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            Divider()
            NativeSettingRow("SOCKS5 DNS") {
              NativeTextField("1.1.1.1:53", text: $socks5Dns, monospaced: true) {
                saveNow(showToast: true)
              }
              .frame(width: NativeMetrics.controlWidth)
              .onChange(of: socks5Dns) { _, _ in scheduleAutoSave() }
            }
          }
        }
      }
      .onAppear { loadFromModel() }
      .onChange(of: model.project?.workspacePath) { _, _ in loadFromModel() }
      .onDisappear { autoSaveTask?.cancel() }
    }

    private func loadFromModel() {
      autoSaveTask?.cancel()
      isLoading = true
      let a = currentSettings.agent
      hostname = a?.hostname ?? ""
      timezone = a?.timezone ?? ""
      locale = a?.locale ?? ""
      socks5Proxy = a?.socks5Proxy ?? ""
      socks5Dns = a?.socks5Dns ?? ""
      if let mode = a?.telemetryMode, !mode.isEmpty {
        telemetryMode = mode
      } else {
        telemetryMode = (a?.disableTelemetry ?? true) ? "minimal" : "default"
      }
      strictRegionGuard = a?.strictRegionGuard ?? false
      captureLocalOTel = a?.captureLocalOTel ?? false
      model.refreshActiveProfileIdentity()
      DispatchQueue.main.async { isLoading = false }
    }

    private func trimmed(_ s: String) -> String? {
      let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
      return t.isEmpty ? nil : t
    }

    private func scheduleAutoSave() {
      guard !isLoading else { return }
      autoSaveTask?.cancel()
      autoSaveTask = Task {
        try? await Task.sleep(for: .milliseconds(600))
        guard !Task.isCancelled else { return }
        saveNow(showToast: false)
      }
    }

    private func autoMatchFromRoute() async {
      let res = await model.detectPersona(customSocks5: trimmed(socks5Proxy))
      guard res.ok else { return }
      hostname = res.hostname
      if let tz = res.timezone, !tz.isEmpty { timezone = tz }
      if let loc = res.locale, !loc.isEmpty { locale = loc }
      saveNow(showToast: true)
    }

    private func saveNow(showToast: Bool) {
      autoSaveTask?.cancel()
      var s = currentSettings
      var a = s.agent ?? ProjectSettings.AgentSettings()
      a.hostname = trimmed(hostname)
      a.timezone = trimmed(timezone)
      a.locale = trimmed(locale)
      a.socks5Proxy = trimmed(socks5Proxy)
      a.socks5Dns = trimmed(socks5Dns)
      a.telemetryMode = telemetryMode
      a.disableTelemetry = telemetryMode != "default"
      a.strictRegionGuard = strictRegionGuard
      a.captureLocalOTel = captureLocalOTel ? true : nil
      s.agent = a
      model.saveProjectSettings(s, toastMessage: showToast ? model.L("已保存", "Saved") : nil)
    }
  }

  private struct WorkspaceAdvancedSettingsPane: View {
    @Bindable var model: NativeAppModel
    @State private var mcpUpstream = ""
    @State private var mcpPort = ""
    @State private var mcpAlias = ""
    @State private var defaultArgsList: [String] = []
    @State private var additionalArgsList: [String] = []
    @State private var bootstrap = ""
    @State private var respectEntrypoint = false
    @State private var acpBridge = false
    @State private var dockerRuntime = ""
    @State private var showAdvanced = false
    @State private var hostBinaries: [HostBinaryMapping] = []
    @State private var hostPresets: [HostBinaryPreset] = []
    @State private var allowHostCommandRequests = true
    @State private var hostApprovalPolicy = "ask"
    @State private var showCustomHostBinary = false
    @State private var newContainerCmd = ""
    @State private var newHostCmd = ""
    @State private var lastAutoResolvedHostCmd: String?
    @State private var newHostArgs = ""
    @State private var isLoading = false
    @State private var autoSaveTask: Task<Void, Never>?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var customHostBinaries: [HostBinaryMapping] {
      let enabledPresetPaths = Set(
        hostPresets
          .filter { isPresetEnabled($0) }
          .flatMap { $0.mappings.map(\.containerPath) }
      )
      return hostBinaries.filter { !enabledPresetPaths.contains($0.containerPath) }
    }

    private var currentSettings: ProjectSettings {
      model.project?.settings ?? ProjectSettings()
    }

    private var workspaceApprovalHistory: [HostBridgeApprovalHistoryEntry] {
      guard let ws = model.project?.workspacePath else { return [] }
      let norm = URL(fileURLWithPath: ws).standardizedFileURL.path
      return model.bridgeApprovalHistory.filter {
        URL(fileURLWithPath: $0.workspacePath).standardizedFileURL.path == norm
      }
    }

    private func decisionLabel(_ decision: HostBridgeApprovalDecision) -> (String, Color) {
      switch decision {
      case .once: return (model.L("仅本次", "Once"), NativePalette.textSecondary)
      case .session: return (model.L("本会话", "Session"), NativePalette.accent)
      case .always: return (model.L("永久", "Always"), NativePalette.success)
      case .deny: return (model.L("已拒绝", "Denied"), NativePalette.danger)
      }
    }

    private func isAlreadyPermanent(_ command: String) -> Bool {
      let safeName = URL(fileURLWithPath: HostCommandResolver.containerSafePath(for: command)).lastPathComponent
      return hostBinaries.contains {
        let base = URL(fileURLWithPath: $0.containerPath).lastPathComponent
        return base == command || base == safeName
      }
    }

    private func relativeTime(_ timestamp: TimeInterval) -> String {
      let delta = max(0, Int(Date().timeIntervalSince1970 - timestamp))
      if delta < 60 { return model.L("刚刚", "Just now") }
      if delta < 3600 { return model.L("\(delta / 60) 分钟前", "\(delta / 60)m ago") }
      if delta < 86400 { return model.L("\(delta / 3600) 小时前", "\(delta / 3600)h ago") }
      return model.L("\(delta / 86400) 天前", "\(delta / 86400)d ago")
    }

    private var advancedActiveCount: Int {
      var n = 0
      if trimmed(mcpUpstream) != nil { n += 1 }
      if !defaultArgsList.isEmpty || !additionalArgsList.isEmpty { n += 1 }
      if trimmed(bootstrap) != nil || respectEntrypoint || acpBridge || trimmed(dockerRuntime) != nil { n += 1 }
      return n
    }

    var body: some View {
      VStack(alignment: .leading, spacing: NativeMetrics.sectionSpacing) {
        NativeSection(model.L("本机工具桥接", "Host Tool Bridge")) {
          HStack(spacing: 12) {
            Image(systemName: "hand.raised.app")
              .font(.system(size: 13.5, weight: .medium))
              .foregroundStyle(NativePalette.accent)
              .frame(width: 24, height: 24)
              .background(
                NativePalette.accentSubtle,
                in: RoundedRectangle(cornerRadius: NativeMetrics.badgeRadius)
              )

            Text(model.L("允许按需申请本机命令 (host-exec)", "On-Demand Host Commands (host-exec)"))
              .font(.callout.weight(.medium))
              .foregroundStyle(NativePalette.textPrimary)

            Spacer(minLength: 8)

            Toggle(
              "",
              isOn: Binding(
                get: { allowHostCommandRequests },
                set: {
                  allowHostCommandRequests = $0
                  persistHostBinaries(
                    toast: $0
                      ? model.L("已开启本机命令按需申请", "Enabled on-demand host tool requests")
                      : model.L("已关闭本机命令按需申请", "Disabled on-demand host tool requests")
                  )
                }
              )
            )
            .toggleStyle(.switch)
            .labelsHidden()
          }
          .padding(.horizontal, NativeMetrics.rowPadH)
          .padding(.vertical, 10)

          if allowHostCommandRequests {
            Divider()
            NativeSettingRow(model.L("默认审批策略", "Approval Policy")) {
              NativeDropdown(
                selection: Binding(
                  get: { hostApprovalPolicy },
                  set: {
                    hostApprovalPolicy = $0
                    persistHostBinaries(
                      toast: model.L("已更新本机命令审批策略", "Updated host command approval policy")
                    )
                  }
                ),
                options: [
                  .init(value: "ask", title: model.L("每次弹窗询问（推荐）", "Ask Every Time (Recommended)")),
                  .init(value: "session", title: model.L("自动本会话允许", "Auto-Allow for Session")),
                  .init(value: "always", title: model.L("自动永久允许", "Auto-Allow Permanently")),
                  .init(value: "once", title: model.L("自动仅本次允许", "Auto-Allow Once")),
                  .init(value: "deny", title: model.L("自动拒绝", "Auto-Deny")),
                ]
              )
              .frame(width: 210)
            }
          }

          Divider()

          ForEach(Array(hostPresets.enumerated()), id: \.element.id) { idx, preset in
            if idx > 0 { Divider() }
            let enabled = isPresetEnabled(preset)
            HStack(spacing: 12) {
              Image(systemName: preset.icon)
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(preset.installed ? NativePalette.textPrimary : NativePalette.textTertiary)
                .frame(width: 24, height: 24)
                .background(
                  NativePalette.surfaceSubtle,
                  in: RoundedRectangle(cornerRadius: NativeMetrics.badgeRadius)
                )

              HStack(spacing: 6) {
                Text(model.L(preset.nameZh, preset.nameEn))
                  .font(.callout.weight(.medium))
                  .foregroundStyle(NativePalette.textPrimary)
                if preset.installed {
                  NativeBadge(text: preset.toolNames.joined(separator: " · "), color: NativePalette.textSecondary)
                } else {
                  NativeBadge(text: model.L("未安装", "Not Installed"), color: NativePalette.textTertiary)
                }
              }

              Spacer(minLength: 8)

              Toggle(
                "",
                isOn: Binding(
                  get: { enabled },
                  set: { togglePreset(preset, enable: $0) }
                )
              )
              .toggleStyle(.switch)
              .labelsHidden()
              .disabled(!preset.installed && !enabled)
            }
            .padding(.horizontal, NativeMetrics.rowPadH)
            .padding(.vertical, 10)
          }

          if !customHostBinaries.isEmpty {
            Divider()
            VStack(spacing: 0) {
              HStack {
                Text(model.L("自定义与永久授权命令", "Custom & Permanently Approved Commands"))
                  .font(.caption.weight(.medium))
                  .foregroundStyle(NativePalette.textSecondary)
                Spacer()
                Text("\(customHostBinaries.count)")
                  .font(.caption2.monospacedDigit())
                  .foregroundStyle(NativePalette.textTertiary)
              }
              .padding(.horizontal, NativeMetrics.rowPadH)
              .padding(.top, 8)
              .padding(.bottom, 4)

              ForEach(Array(customHostBinaries.enumerated()), id: \.element.containerPath) { idx, item in
                if idx > 0 {
                  Divider().padding(.leading, NativeMetrics.rowPadH)
                }
                HStack(spacing: 10) {
                  Text(URL(fileURLWithPath: item.containerPath).lastPathComponent)
                    .font(.caption.monospaced().weight(.semibold))
                    .foregroundStyle(NativePalette.textPrimary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(
                      NativePalette.surfaceSubtle,
                      in: RoundedRectangle(cornerRadius: NativeMetrics.badgeRadius)
                    )
                    .fixedSize()

                  Text(item.hostCommand)
                    .font(.caption.monospaced())
                    .foregroundStyle(NativePalette.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(item.hostCommand)

                  if let args = item.arguments, !args.isEmpty {
                    Text(args.joined(separator: " "))
                      .font(.caption2.monospaced())
                      .foregroundStyle(NativePalette.textTertiary)
                      .lineLimit(1)
                      .truncationMode(.tail)
                  }

                  Spacer(minLength: 8)

                  Button {
                    removeHostBinary(containerPath: item.containerPath)
                  } label: {
                    Image(systemName: "xmark.circle.fill")
                      .font(.system(size: 13))
                      .foregroundStyle(NativePalette.textTertiary)
                  }
                  .buttonStyle(.plain)
                  .help(model.L("移除此命令", "Remove command"))
                }
                .padding(.horizontal, NativeMetrics.rowPadH)
                .padding(.vertical, 7)
              }
            }
          }

          Divider()

          if showCustomHostBinary {
            VStack(alignment: .leading, spacing: 8) {
              HStack(spacing: 8) {
                NativeTextField(
                  model.L("命令名（如 docker）", "Command (e.g. docker)"),
                  text: $newContainerCmd,
                  monospaced: true
                )
                .frame(width: 168)
                .onChange(of: newContainerCmd) { _, newValue in
                  autoResolveHostPath(for: newValue)
                }

                NativeTextField(
                  model.L("宿主机可执行路径（自动探测）", "Host executable path (auto-detected)"),
                  text: $newHostCmd,
                  monospaced: true
                )
              }
              HStack(spacing: 8) {
                NativeTextField(
                  model.L("可选固定前置参数（空格分隔）", "Optional fixed prefix arguments"),
                  text: $newHostArgs,
                  monospaced: true
                )
                Button(model.L("添加", "Add")) {
                  addCustomHostBinary()
                }
                .buttonStyle(NativePrimaryButtonStyle())
                .disabled(trimmed(newContainerCmd) == nil || trimmed(newHostCmd) == nil)
                Button(model.L("取消", "Cancel")) {
                  showCustomHostBinary = false
                }
                .buttonStyle(NativeSecondaryButtonStyle())
              }
            }
            .padding(.horizontal, NativeMetrics.rowPadH)
            .padding(.vertical, 10)
            .background(NativePalette.surfaceSubtle.opacity(0.5))
          } else {
            HStack {
              Button {
                showCustomHostBinary = true
              } label: {
                Label(model.L("添加自定义本机命令", "Add Custom Command"), systemImage: "plus")
              }
              .buttonStyle(NativeSecondaryButtonStyle(compact: true))
              Spacer()
            }
            .padding(.horizontal, NativeMetrics.rowPadH)
            .padding(.vertical, 9)
          }
        }

        NativeSection(model.L("审批记录", "Approval History")) {
          if workspaceApprovalHistory.isEmpty {
            NativeEmptyCardRow(text: model.L("暂无申请记录", "No requests yet"))
          } else {
            HStack {
              Text(model.L("最近 \(workspaceApprovalHistory.count) 条", "Recent \(workspaceApprovalHistory.count)"))
                .font(.caption)
                .foregroundStyle(NativePalette.textSecondary)
              Spacer()
              Button(model.L("清空记录", "Clear")) {
                model.clearBridgeApprovalHistory(workspacePath: model.project?.workspacePath)
              }
              .buttonStyle(NativeSecondaryButtonStyle(compact: true))
            }
            .padding(.horizontal, NativeMetrics.rowPadH)
            .padding(.vertical, 7)

            ForEach(workspaceApprovalHistory.prefix(15)) { entry in
              Divider()
              let badge = decisionLabel(entry.decision)
              HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                  HStack(spacing: 6) {
                    Text(entry.command)
                      .font(.caption.monospaced().weight(.semibold))
                      .foregroundStyle(NativePalette.textPrimary)
                    NativeBadge(text: badge.0, color: badge.1)
                    Text(relativeTime(entry.decidedAt))
                      .font(.caption2)
                      .foregroundStyle(NativePalette.textTertiary)
                  }
                  Text(
                    entry.arguments.isEmpty
                      ? entry.hostPath
                      : "\(entry.command) \(entry.arguments.joined(separator: " "))"
                  )
                  .font(.caption2.monospaced())
                  .foregroundStyle(NativePalette.textSecondary)
                  .lineLimit(1)
                  .truncationMode(.tail)
                  .help(entry.hostPath)
                }

                Spacer(minLength: 8)

                if (entry.decision == .once || entry.decision == .session) && !isAlreadyPermanent(entry.command) {
                  Button(model.L("设为永久", "Always")) {
                    model.promoteHistoryEntryToAlways(entry)
                  }
                  .buttonStyle(NativeSecondaryButtonStyle(compact: true))
                }
              }
              .padding(.horizontal, NativeMetrics.rowPadH)
              .padding(.vertical, 8)
            }
          }
        }

        NativeSection {
          Button {
            NativeMotion.run(NativeMotion.disclosure, reduceMotion: reduceMotion) {
              showAdvanced.toggle()
            }
          } label: {
            HStack(spacing: 8) {
              Text(model.L("高级参数与 MCP", "Advanced Flags & MCP"))
                .font(.callout.weight(.medium))
                .foregroundStyle(NativePalette.textPrimary)
              if advancedActiveCount > 0 {
                NativeBadge(text: "\(advancedActiveCount)", color: NativePalette.accent)
              }
              Spacer()
              Image(systemName: showAdvanced ? "chevron.up" : "chevron.down")
                .font(.caption.weight(.semibold))
                .foregroundStyle(NativePalette.textTertiary)
            }
            .padding(.horizontal, NativeMetrics.rowPadH)
            .padding(.vertical, 11)
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)

          if showAdvanced {
            Divider()

            NativeSettingRow(model.L("本机 HTTP MCP 地址", "Local HTTP MCP Upstream")) {
              NativeTextField("http://127.0.0.1:3425", text: $mcpUpstream, monospaced: true) {
                saveNow(showToast: true)
              }
              .frame(width: NativeMetrics.controlWidth)
              .onChange(of: mcpUpstream) { _, _ in scheduleAutoSave() }
            }

            if !mcpUpstream.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
              Divider()
              NativeSettingRow(model.L("MCP 容器端口与主机别名", "MCP Guest Port & Alias")) {
                HStack(spacing: 8) {
                  NativeTextField("3426", text: $mcpPort, monospaced: true) {
                    saveNow(showToast: true)
                  }
                  .frame(width: 84)
                  .onChange(of: mcpPort) { _, _ in scheduleAutoSave() }

                  NativeTextField("dev-host", text: $mcpAlias, monospaced: true) {
                    saveNow(showToast: true)
                  }
                  .frame(width: NativeMetrics.controlWidth - 92)
                  .onChange(of: mcpAlias) { _, _ in scheduleAutoSave() }
                }
              }
            }

            Divider()

            VStack(alignment: .leading, spacing: 6) {
              Text(model.L("默认 CLI 启动参数", "Default CLI Arguments"))
                .font(.callout.weight(.medium))
                .foregroundStyle(NativePalette.textPrimary)
              NativeTokenListEditor(
                items: $defaultArgsList,
                placeholder: model.L("输入单个参数（如 --model 或 opus）", "Add flag or arg (e.g. --model)"),
                addLabel: model.L("添加", "Add"),
                onChange: { saveNow(showToast: false) }
              )
            }
            .padding(.horizontal, NativeMetrics.rowPadH)
            .padding(.vertical, NativeMetrics.rowPadV)

            Divider()

            VStack(alignment: .leading, spacing: 6) {
              Text(model.L("附加 CLI 启动参数", "Additional CLI Arguments"))
                .font(.callout.weight(.medium))
                .foregroundStyle(NativePalette.textPrimary)
              NativeTokenListEditor(
                items: $additionalArgsList,
                placeholder: model.L("输入附加参数（如 --verbose）", "Add extra flag (e.g. --verbose)"),
                addLabel: model.L("添加", "Add"),
                onChange: { saveNow(showToast: false) }
              )
            }
            .padding(.horizontal, NativeMetrics.rowPadH)
            .padding(.vertical, NativeMetrics.rowPadV)

            Divider()

            NativeSettingRow(model.L("容器初始化脚本", "Bootstrap Script")) {
              NativeTextField(".agentc/bootstrap.sh", text: $bootstrap, monospaced: true) {
                saveNow(showToast: true)
              }
              .frame(width: NativeMetrics.controlWidth)
              .onChange(of: bootstrap) { _, _ in scheduleAutoSave() }
            }

            Divider()

            NativeSettingRow(model.L("保留镜像原生 ENTRYPOINT", "Respect Image Entrypoint")) {
              Toggle(
                "",
                isOn: Binding(
                  get: { respectEntrypoint },
                  set: {
                    respectEntrypoint = $0
                    saveNow(showToast: false)
                  }
                )
              )
              .labelsHidden()
              .toggleStyle(.switch)
            }

            Divider()

            NativeSettingRow(model.L("ACP 标准流 MCP 桥接", "ACP Stdio MCP Bridge")) {
              Toggle(
                "",
                isOn: Binding(
                  get: { acpBridge },
                  set: {
                    acpBridge = $0
                    saveNow(showToast: false)
                  }
                )
              )
              .labelsHidden()
              .toggleStyle(.switch)
            }

            Divider()

            NativeSettingRow(model.L("Docker OCI 运行时", "Docker OCI Runtime")) {
              NativeTextField("runsc", text: $dockerRuntime, monospaced: true) {
                saveNow(showToast: true)
              }
              .frame(width: NativeMetrics.controlWidthSmall)
              .onChange(of: dockerRuntime) { _, _ in scheduleAutoSave() }
            }
          }
        }
      }
      .onAppear {
        loadFromModel()
        model.refreshBridgeApprovalHistory()
      }
      .onChange(of: model.project?.workspacePath) { _, _ in
        loadFromModel()
        model.refreshBridgeApprovalHistory()
      }
      .onChange(of: model.project?.settings) { _, _ in
        loadFromModel()
      }
      .onDisappear { autoSaveTask?.cancel() }
    }

    private func loadFromModel() {
      autoSaveTask?.cancel()
      isLoading = true
      let a = currentSettings.agent
      hostPresets = HostBinaryPresetCatalog.discover()
      hostBinaries = a?.hostBinaries ?? []
      allowHostCommandRequests = a?.allowHostCommandRequests ?? true
      hostApprovalPolicy = a?.hostCommandApprovalPolicy ?? "ask"
      mcpUpstream = a?.mcpProxy?.upstream ?? ""
      mcpPort = a?.mcpProxy?.port.map(String.init) ?? ""
      mcpAlias = a?.mcpProxy?.aliasHostname ?? ""
      defaultArgsList = a?.defaultArguments ?? []
      additionalArgsList = a?.additionalArguments ?? []
      bootstrap = a?.bootstrap ?? ""
      respectEntrypoint = a?.respectImageEntrypoint ?? false
      acpBridge = a?.acp?.bridgeHostStdioMcp ?? false
      dockerRuntime = currentSettings.docker?.runtime ?? ""
      DispatchQueue.main.async { isLoading = false }
    }

    private func trimmed(_ s: String) -> String? {
      let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
      return t.isEmpty ? nil : t
    }

    private func isPresetEnabled(_ preset: HostBinaryPreset) -> Bool {
      guard !preset.mappings.isEmpty else { return false }
      let activePaths = Set(hostBinaries.map(\.containerPath))
      return preset.mappings.allSatisfy { activePaths.contains($0.containerPath) }
    }

    private func togglePreset(_ preset: HostBinaryPreset, enable: Bool) {
      let presetPaths = Set(preset.mappings.map(\.containerPath))
      var next = hostBinaries.filter { !presetPaths.contains($0.containerPath) }
      if enable {
        next.append(contentsOf: preset.mappings)
      }
      hostBinaries = next
      persistHostBinaries(
        toast: enable
          ? model.L("已启用 \(preset.nameZh)", "Enabled \(preset.nameEn)")
          : model.L("已关闭 \(preset.nameZh)", "Disabled \(preset.nameEn)")
      )
    }

    private func removeHostBinary(containerPath: String) {
      hostBinaries.removeAll { $0.containerPath == containerPath }
      persistHostBinaries(toast: model.L("已移除桥接命令", "Removed bridged command"))
    }

    private func autoResolveHostPath(for rawCmd: String) {
      let cmd = rawCmd.trimmingCharacters(in: .whitespacesAndNewlines)
      let currentHost = newHostCmd.trimmingCharacters(in: .whitespacesAndNewlines)
      let canOverwrite = currentHost.isEmpty || currentHost == lastAutoResolvedHostCmd
      guard canOverwrite else { return }
      guard !cmd.isEmpty, !cmd.contains("/") else {
        if currentHost == lastAutoResolvedHostCmd {
          newHostCmd = ""
          lastAutoResolvedHostCmd = nil
        }
        return
      }
      if let resolved = HostCommandResolver.resolve(cmd) {
        newHostCmd = resolved
        lastAutoResolvedHostCmd = resolved
      } else if currentHost == lastAutoResolvedHostCmd {
        newHostCmd = ""
        lastAutoResolvedHostCmd = nil
      }
    }

    private func addCustomHostBinary() {
      guard let rawGuest = trimmed(newContainerCmd), let rawHostInput = trimmed(newHostCmd) else { return }
      let resolvedHost = rawHostInput.hasPrefix("/") ? rawHostInput : (HostCommandResolver.resolve(rawHostInput) ?? rawHostInput)
      if HostCommandResolver.isDirectory(resolvedHost) {
        model.showToast(
          model.L("宿主机路径不能是目录，请填写具体可执行文件：\(resolvedHost)", "Host path must be an executable file, not a directory: \(resolvedHost)"),
          isError: true
        )
        return
      }
      guard HostCommandResolver.isExecutableRegularFile(resolvedHost) else {
        model.showToast(
          model.L("宿主机路径不存在或不可执行：\(resolvedHost)", "Host executable not found or not executable: \(resolvedHost)"),
          isError: true
        )
        return
      }
      let containerPath = rawGuest.hasPrefix("/") ? rawGuest : HostCommandResolver.containerSafePath(for: rawGuest)
      let args = trimmed(newHostArgs)?.split(separator: " ").map(String.init)
      let mapping = HostBinaryMapping(
        containerPath: containerPath,
        hostCommand: resolvedHost,
        arguments: (args?.isEmpty == false) ? args : nil,
        forwardArguments: true
      )
      var next = hostBinaries.filter { $0.containerPath != containerPath }
      next.append(mapping)
      hostBinaries = next
      newContainerCmd = ""
      newHostCmd = ""
      lastAutoResolvedHostCmd = nil
      newHostArgs = ""
      showCustomHostBinary = false
      persistHostBinaries(toast: model.L("已添加 \(URL(fileURLWithPath: containerPath).lastPathComponent)", "Added \(containerPath)"))
    }

    private func persistHostBinaries(toast: String) {
      var s = currentSettings
      var a = s.agent ?? ProjectSettings.AgentSettings()
      a.hostBinaries = hostBinaries.isEmpty ? nil : hostBinaries
      a.allowHostCommandRequests = allowHostCommandRequests ? nil : false
      a.hostCommandApprovalPolicy = hostApprovalPolicy == "ask" ? nil : hostApprovalPolicy
      s.agent = a
      model.saveProjectSettings(s, toastMessage: toast)
    }

    private func scheduleAutoSave() {
      guard !isLoading else { return }
      autoSaveTask?.cancel()
      autoSaveTask = Task {
        try? await Task.sleep(for: .milliseconds(600))
        guard !Task.isCancelled else { return }
        saveNow(showToast: false)
      }
    }

    private func saveNow(showToast: Bool) {
      autoSaveTask?.cancel()
      var s = currentSettings
      var a = s.agent ?? ProjectSettings.AgentSettings()
      a.hostBinaries = hostBinaries.isEmpty ? nil : hostBinaries
      if let up = trimmed(mcpUpstream) {
        let portStr = trimmed(mcpPort)
        let parsedPort = portStr.flatMap(UInt16.init)
        if let portStr, parsedPort == nil || parsedPort == 0 || parsedPort == 53 {
          if showToast {
            model.showToast(model.L("MCP 端口无效（\(portStr)）", "Invalid MCP port (\(portStr))"), isError: true)
          }
          return
        }
        a.mcpProxy = .init(
          upstream: up,
          port: parsedPort,
          aliasHostname: trimmed(mcpAlias)
        )
      } else {
        a.mcpProxy = nil
      }
      let cleanDefaultArgs = defaultArgsList.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
      let cleanExtraArgs = additionalArgsList.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
      a.defaultArguments = cleanDefaultArgs.isEmpty ? nil : cleanDefaultArgs
      a.additionalArguments = cleanExtraArgs.isEmpty ? nil : cleanExtraArgs
      a.bootstrap = trimmed(bootstrap)
      a.respectImageEntrypoint = respectEntrypoint ? true : nil
      a.acp = acpBridge ? .init(bridgeHostStdioMcp: true) : nil
      s.agent = a
      if let rt = trimmed(dockerRuntime) {
        s.docker = .init(runtime: rt)
      } else {
        s.docker = nil
      }
      model.saveProjectSettings(s, toastMessage: showToast ? model.L("已保存", "Saved") : nil)
    }
  }

  private struct WorkspaceJSONSettingsPane: View {
    @Bindable var model: NativeAppModel

    var body: some View {
      VStack(alignment: .leading, spacing: 12) {
        HStack {
          Text(model.shortenPath(model.project?.settingsPath ?? ".agentc/settings.json"))
            .font(.caption.monospaced())
            .foregroundStyle(NativePalette.textSecondary)
          Spacer()
          if let path = model.project?.settingsPath, !path.isEmpty {
            Button {
              model.revealPath(path)
            } label: {
              Label(model.L("在访达中显示", "Reveal"), systemImage: "folder")
            }
            .buttonStyle(NativeSecondaryButtonStyle(compact: true))
          }
          Button {
            model.copyText(model.project?.rawJSON ?? "{}", toastMessage: model.L("已复制 JSON", "Copied JSON"))
          } label: {
            Label(model.L("复制 JSON", "Copy JSON"), systemImage: "doc.on.doc")
          }
          .buttonStyle(NativeSecondaryButtonStyle(compact: true))
        }

        NativeSection {
          Text(model.project?.rawJSON ?? "{}")
            .font(.system(size: 12, design: .monospaced))
            .foregroundStyle(NativePalette.textPrimary)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(NativeMetrics.rowPadH)
            .background(NativePalette.surfaceCode)
        }
      }
    }
  }

  struct NativePreferencesSheet: View {
    @Bindable var model: NativeAppModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showPruneImagesAlert = false

    private let repoURL = "https://github.com/jimmyrogue/agentc"
    private let upstreamURL = "https://github.com/laosb/agentc"

    private var userImages: [ImageItem] {
      (model.images?.images ?? []).filter { !$0.isSystemImage }
    }

    private var unusedImages: [ImageItem] {
      userImages.filter { $0.usedByWorkspaces.isEmpty }
    }

    private var totalImageBytes: UInt64 {
      userImages.reduce(0) { $0 + $1.storageUsage }
    }

    private var reclaimableImageBytes: UInt64 {
      unusedImages.reduce(0) { $0 + $1.storageUsage }
    }

    private func formatBytesShort(_ bytes: UInt64) -> String {
      let gb = Double(bytes) / 1_073_741_824.0
      if gb >= 1.0 { return String(format: "%.1f GB", gb) }
      let mb = Double(bytes) / 1_048_576.0
      return String(format: "%.0f MB", max(1, mb))
    }

    var body: some View {
      VStack(spacing: 0) {
        HStack(spacing: 10) {
          Text(model.L("设置", "Settings"))
            .font(.headline)
            .foregroundStyle(NativePalette.textPrimary)
          Spacer()
          Button(model.L("完成", "Done")) {
            dismiss()
          }
          .buttonStyle(NativePrimaryButtonStyle())
          .keyboardShortcut(.defaultAction)
        }
        .padding(.horizontal, 20)
        .padding(.top, 16)
        .padding(.bottom, 10)

        HStack {
          NativeSegmentedControl(
            selection: $model.preferencesTab,
            options: [
              .init(value: .general, title: model.L("通用", "General")),
              .init(value: .images, title: model.L("镜像", "Images")),
              .init(
                value: .about,
                title: model.L("关于", "About"),
                badgeCount: model.availableUpdate != nil ? 1 : 0,
                badgeColor: NativePalette.accent
              ),
            ]
          )
          Spacer()
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 12)

        Divider()

        ScrollView(.vertical) {
          Group {
            switch model.preferencesTab {
            case .general:
              generalTabContent
            case .images:
              imagesTabContent
            case .about:
              aboutTabContent
            }
          }
          .id(model.preferencesTab)
          .transition(.opacity)
          .padding(20)
          .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .animation(reduceMotion ? NativeMotion.reducedFade : NativeMotion.contentSwap, value: model.preferencesTab)
      }
      .frame(width: 600, height: 470)
      .background(NativePalette.canvas)
      .alert(
        model.L("清理未使用容器镜像？", "Prune Unused Container Images?"),
        isPresented: $showPruneImagesAlert
      ) {
        Button(model.L("立即清理", "Prune"), role: .destructive) {
          let refs = unusedImages.map(\.reference)
          Task { await model.pruneUnusedImages(references: refs) }
        }
        Button(model.L("取消", "Cancel"), role: .cancel) {}
      } message: {
        Text(
          model.L(
            "将删除 \(unusedImages.count) 个未被任何工作区引用的镜像，可释放约 \(formatBytesShort(reclaimableImageBytes)) 磁盘空间。",
            "Deletes \(unusedImages.count) unused image(s), freeing approximately \(formatBytesShort(reclaimableImageBytes))."
          )
        )
      }
    }

    private var generalTabContent: some View {
      VStack(alignment: .leading, spacing: NativeMetrics.sectionSpacing) {
        NativeSection(model.L("常规", "General")) {
          NativeSettingRow(model.L("界面语言", "Language")) {
            NativeSegmentedControl(
              selection: $model.isChinese,
              options: [
                .init(value: true, title: "中文"),
                .init(value: false, title: "English"),
              ]
            )
          }

          Divider()

          NativeSettingRow(model.L("在程序坞中显示图标", "Show Icon in Dock")) {
            Toggle(
              "",
              isOn: Binding(
                get: { model.showsDockIcon },
                set: { model.setShowsDockIcon($0) }
              )
            )
            .labelsHidden()
            .toggleStyle(.switch)
          }

          if let login = model.launchAtLogin, login.available {
            Divider()
            NativeSettingRow(
              model.L("登录时自动启动", "Launch at Login"),
              subtitle: login.requiresApproval
                ? model.L("请在系统设置 → 通用 → 登录项中允许 agentc", "Approve agentc in System Settings -> General -> Login Items")
                : nil
            ) {
              Toggle(
                "",
                isOn: Binding(
                  get: { login.enabled },
                  set: { model.setLaunchAtLogin($0) }
                )
              )
              .labelsHidden()
              .toggleStyle(.switch)
            }
          }
        }

        NativeSection(model.L("终端与命令行", "Terminal & CLI")) {
          NativeSettingRow(model.L("默认终端", "Default Terminal")) {
            NativeDropdown(
              selection: Binding(
                get: { model.terminals?.selectedTerminal ?? "terminal" },
                set: { model.selectTerminal(id: $0) }
              ),
              options: (model.terminals?.terminals ?? []).filter(\.installed).map {
                .init(
                  value: $0.id,
                  title: $0.id == "copy" ? model.L("仅复制命令", "Copy Command Only") : $0.name
                )
              },
              leadingIcon: "apple.terminal",
              placeholder: "Terminal"
            )
            .frame(width: 200)
          }

          Divider()

          NativeSettingRow(
            model.L("命令行工具", "CLI Tool"),
            subtitle: {
              guard let cli = model.cliStatus else { return nil }
              if cli.installed && cli.inShellPath {
                return "~/.local/bin/agentc"
              }
              if cli.installed {
                return model.L("~/.local/bin/agentc（未加入 PATH）", "~/.local/bin/agentc (not in PATH)")
              }
              return model.L("未安装 ~/.local/bin/agentc", "Not installed")
            }()
          ) {
            if let cli = model.cliStatus {
              if !cli.installed {
                Button(model.L("安装链接", "Install")) {
                  model.installCLILink()
                }
                .buttonStyle(NativeSecondaryButtonStyle(compact: true))
              } else if !cli.inShellPath {
                Button(model.L("写入 PATH", "Add to PATH")) {
                  model.addCLIToShellProfile()
                }
                .buttonStyle(NativeSecondaryButtonStyle(compact: true))
              } else {
                NativeBadge(text: model.L("已就绪", "Ready"), color: NativePalette.success)
              }
            }
          }

          Divider()

          NativeSettingRow(model.L("环境准备清单", "Setup Checklist")) {
            Button(model.L("显示引导", "Show")) {
              model.reopenReadinessGuide()
            }
            .buttonStyle(NativeSecondaryButtonStyle(compact: true))
          }
        }
      }
    }

    private var imagesTabContent: some View {
      VStack(alignment: .leading, spacing: NativeMetrics.sectionSpacing) {
        NativeSection(
          userImages.isEmpty
            ? model.L("本地缓存镜像", "Cached Container Images")
            : model.L(
              "本地缓存镜像 · 共 \(formatBytesShort(totalImageBytes))"
                + (reclaimableImageBytes > 0 ? "（可释放 \(formatBytesShort(reclaimableImageBytes))）" : ""),
              "Cached Images · \(formatBytesShort(totalImageBytes))"
                + (reclaimableImageBytes > 0 ? " (\(formatBytesShort(reclaimableImageBytes)) unused)" : "")
            ),
          headerTrailing: {
            if !unusedImages.isEmpty {
              Button {
                showPruneImagesAlert = true
              } label: {
                Label(model.L("清理未使用", "Prune Unused"), systemImage: "sparkles")
              }
              .buttonStyle(NativeSecondaryButtonStyle(compact: true))
            }
          }
        ) {
          if userImages.isEmpty {
            NativeEmptyCardRow(text: model.L("暂无缓存的容器镜像，启动项目时按需自动拉取", "No cached container images yet"))
          } else {
            ForEach(Array(userImages.enumerated()), id: \.element.reference) { idx, img in
              if idx > 0 { Divider() }
              HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                  HStack(spacing: 6) {
                    Text(img.reference)
                      .font(.callout.monospaced())
                      .foregroundStyle(NativePalette.textPrimary)
                      .lineLimit(1)
                      .truncationMode(.middle)
                    if !img.usedByWorkspaces.isEmpty {
                      NativeBadge(text: model.L("使用中", "In Use"), color: NativePalette.success)
                    } else {
                      NativeBadge(text: model.L("未使用", "Unused"), color: NativePalette.textSecondary)
                    }
                  }
                  Text(
                    img.usedByWorkspaces.isEmpty
                      ? img.sizeFormatted
                      : "\(img.sizeFormatted) · \(img.usedByWorkspaces.joined(separator: ", "))"
                  )
                  .font(.caption.monospaced())
                  .foregroundStyle(NativePalette.textSecondary)
                  .lineLimit(1)
                }
                Spacer()
                Button(role: .destructive) {
                  Task { await model.deleteImage(reference: img.reference) }
                } label: {
                  Image(systemName: "trash")
                }
                .buttonStyle(NativeDestructiveButtonStyle(compact: true))
              }
              .padding(.horizontal, NativeMetrics.rowPadH)
              .padding(.vertical, NativeMetrics.rowPadV)
            }
          }
        }
      }
    }

    private var aboutTabContent: some View {
      VStack(alignment: .leading, spacing: NativeMetrics.sectionSpacing) {
        NativeSection {
          HStack(spacing: 14) {
            AppMonogramBadge(size: 44)
            VStack(alignment: .leading, spacing: 3) {
              HStack(spacing: 8) {
                Text("agentc")
                  .font(.title3.weight(.semibold))
                  .foregroundStyle(NativePalette.textPrimary)
                if let ver = model.overview?.version, !ver.isEmpty {
                  NativeBadge(text: ver, color: NativePalette.textSecondary)
                }
              }
              Text(
                model.L(
                  "macOS Linux 沙箱工作台",
                  "macOS Linux sandbox workbench"
                )
              )
              .font(.caption)
              .foregroundStyle(NativePalette.textSecondary)
            }
            Spacer()
            Button {
              Task { await model.checkForUpdates(manual: true) }
            } label: {
              if model.isCheckingUpdate {
                HStack(spacing: 5) {
                  ProgressView().controlSize(.mini)
                  Text(model.L("检查中…", "Checking…"))
                }
              } else {
                Label(model.L("检查更新", "Check Updates"), systemImage: "arrow.triangle.2.circlepath")
              }
            }
            .buttonStyle(NativeSecondaryButtonStyle())
            .disabled(model.isCheckingUpdate || model.isInstallingUpdate)
          }
          .padding(NativeMetrics.rowPadH)

          if model.isInstallingUpdate || model.availableUpdate != nil {
            Divider()
            VStack(alignment: .leading, spacing: 8) {
              if model.isInstallingUpdate {
                HStack(spacing: 8) {
                  ProgressView().controlSize(.small)
                  Text(model.updateStageLabel())
                    .font(.caption.weight(.medium))
                    .foregroundStyle(NativePalette.textPrimary)
                }
                ProgressView(value: model.updateProgress, total: 1.0)
                  .progressViewStyle(.linear)
                  .tint(NativePalette.accent)
              } else if let update = model.availableUpdate {
                HStack(spacing: 8) {
                  Image(systemName: "arrow.down.circle.fill")
                    .foregroundStyle(NativePalette.accent)
                  Text(model.L("发现新版本 \(update.displayVersion)", "Update available: \(update.displayVersion)"))
                    .font(.callout.weight(.medium))
                    .foregroundStyle(NativePalette.textPrimary)
                  Spacer()
                  Button(model.L("下载并安装", "Download & Install")) {
                    Task { await model.installAvailableUpdate() }
                  }
                  .buttonStyle(NativePrimaryButtonStyle(compact: true))
                }
                if let notes = update.notes, !notes.isEmpty {
                  Text(notes)
                    .font(.caption.monospaced())
                    .foregroundStyle(NativePalette.textSecondary)
                    .lineLimit(4)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                      NativePalette.surfaceCode,
                      in: RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
                    )
                }
              }
            }
            .padding(NativeMetrics.rowPadH)
          }
        }

        NativeSection(model.L("系统与开源信息", "Runtime & Open Source")) {
          NativeSettingRow(model.L("容器运行引擎", "Container Runtime")) {
            Text(model.overview?.runtime ?? "Apple Containerization")
              .font(.callout.monospaced())
              .foregroundStyle(NativePalette.textPrimary)
          }

          Divider()

          NativeSettingRow("GitHub") {
            if let url = URL(string: repoURL) {
              Link("github.com/jimmyrogue/agentc", destination: url)
                .font(.callout.monospaced())
                .foregroundStyle(NativePalette.accent)
            }
          }

          Divider()

          NativeSettingRow(model.L("上游致谢", "Upstream")) {
            if let url = URL(string: upstreamURL) {
              Link("laosb/agentc (MIT)", destination: url)
                .font(.callout.monospaced())
                .foregroundStyle(NativePalette.textSecondary)
            }
          }
        }
      }
    }
  }
#endif
