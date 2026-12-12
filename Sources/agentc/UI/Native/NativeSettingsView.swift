#if os(macOS) && canImport(SwiftUI) && canImport(AppKit)
  import AgentIsolation
  import SwiftUI

  struct NativeSettingsView: View {
    @Bindable var model: NativeAppModel

    var body: some View {
      NavigationSplitView {
        List(selection: Binding(
          get: { Optional(model.settingsSection) },
          set: { if let val = $0 { model.settingsSection = val } }
        )) {
          Section(model.L("本机全局", "Global")) {
            HStack {
              Label(model.L("全局代理", "Global Proxy"), systemImage: "globe")
              Spacer()
              if model.proxyStatus?.enabled == true {
                Circle().fill(.green).frame(width: 7, height: 7)
              }
            }
            .tag(NativeSettingsSection.proxy)

            Label(model.L("本机资源", "Resources"), systemImage: "square.stack.3d.up")
              .tag(NativeSettingsSection.resources)
          }

          Section(model.L("当前工作区", "Workspace")) {
            Picker(model.L("工作区", "Workspace"), selection: workspaceSelectionBinding) {
              ForEach(model.workspaces?.workspaces ?? [], id: \.path) { ws in
                Text(ws.name).tag(ws.path)
              }
            }
            .labelsHidden()
            .controlSize(.small)

            Label(model.L("文件与环境", "Files & Env"), systemImage: "doc.text")
              .tag(NativeSettingsSection.files)

            Label(model.L("伪装与网络", "Persona & Net"), systemImage: "shield.lefthalf.filled")
              .tag(NativeSettingsSection.persona)

            Label(model.L("MCP 与高级", "MCP & Advanced"), systemImage: "slider.horizontal.3")
              .tag(NativeSettingsSection.advanced)

            Label(model.L("原始 JSON", "Raw JSON"), systemImage: "curlybraces")
              .tag(NativeSettingsSection.json)
          }
        }
        .listStyle(.sidebar)
        .navigationSplitViewColumnWidth(min: 185, ideal: 205, max: 240)
      } detail: {
        Group {
          switch model.settingsSection {
          case .proxy:
            GlobalProxySettingsPane(model: model)
          case .resources:
            GlobalResourcesSettingsPane(model: model)
          case .files:
            WorkspaceFilesSettingsPane(model: model)
          case .persona:
            WorkspacePersonaSettingsPane(model: model)
          case .advanced:
            WorkspaceAdvancedSettingsPane(model: model)
          case .json:
            WorkspaceJSONSettingsPane(model: model)
          }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
      }
      .navigationSplitViewStyle(.balanced)
    }

    private var workspaceSelectionBinding: Binding<String> {
      Binding(
        get: { model.activeWorkspacePath },
        set: { newPath in
          if !newPath.isEmpty && newPath != model.activeWorkspacePath {
            model.selectWorkspace(path: newPath)
          }
        }
      )
    }
  }

  private struct SettingRowHeader: View {
    let title: String
    let subtitle: String

    var body: some View {
      VStack(alignment: .leading, spacing: 2) {
        Text(title)
        Text(subtitle)
          .font(.caption)
          .foregroundStyle(.secondary)
      }
    }
  }

  private struct ScopeHeaderBanner: View {
    let title: String
    let scopeLabel: String
    let isGlobal: Bool
    let subtitle: String

    var body: some View {
      VStack(alignment: .leading, spacing: 3) {
        HStack(spacing: 8) {
          Text(title)
            .font(.title3.weight(.semibold))
          Text(scopeLabel)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(isGlobal ? Color.accentColor : Color.secondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
            .background(
              (isGlobal ? Color.accentColor.opacity(0.12) : Color.secondary.opacity(0.12)),
              in: Capsule()
            )
        }
        Text(subtitle)
          .font(.caption)
          .foregroundStyle(.secondary)
      }
      .padding(.bottom, 2)
    }
  }

  // MARK: - 1. Global Proxy

  private struct GlobalProxySettingsPane: View {
    @Bindable var model: NativeAppModel
    @State private var sourceInput: String = ""
    @State private var customLandingInput: String = ""
    @State private var showCustomLanding = false

    private var proxy: VMProxyStatusResponse {
      model.proxyStatus ?? VMProxyStatusResponse(
        enabled: false, mihomoAvailable: false, sourceInput: "",
        selectedNode: nil, landingProxy: nil, nodes: [], updatedAt: nil
      )
    }

    var body: some View {
      Form {
        Section {
          ScopeHeaderBanner(
            title: model.L("全局代理", "Global Proxy"),
            scopeLabel: model.L("本机全局", "Global"),
            isGlobal: true,
            subtitle: model.L("所有工作区共享的虚拟机网络出口，不影响宿主机分流。", "Shared VM-only global proxy across all workspaces without modifying host rules.")
          )
        }

        Section {
          Toggle(isOn: Binding(
            get: { proxy.enabled },
            set: { model.updateProxy(enabled: $0) }
          )) {
            SettingRowHeader(
              title: model.L("启用内置全局代理", "Enable Built-in Global Proxy"),
              subtitle: model.L("开启后虚拟机全部出站与 DNS 流量经内置 Mihomo 转发。", "Routes all VM outbound and DNS traffic through bundled Mihomo.")
            )
          }
        }

        if proxy.enabled {
          Section(model.L("节点与出口链路", "Nodes & Exit Route")) {
            VStack(alignment: .leading, spacing: 8) {
              SettingRowHeader(
                title: model.L("节点 / 订阅 / Clash YAML", "Node / Subscription / YAML"),
                subtitle: model.L("支持 vless / hy2 / ss / trojan 链接、订阅地址或本地 YAML 文件。", "Supports share links, subscription URLs, or local Clash YAML files.")
              )
              HStack(spacing: 8) {
                TextField(model.L("粘贴链接、订阅地址或 YAML 路径", "Paste link, subscription URL, or YAML path"), text: $sourceInput)
                  .textFieldStyle(.roundedBorder)
                  .font(.system(.callout, design: .monospaced))
                Button(model.L("选 YAML…", "YAML…")) {
                  Task {
                    await model.pickProxyYAML()
                    sourceInput = model.proxyStatus?.sourceInput ?? sourceInput
                  }
                }
                .disabled(model.isImportingProxy)

                Button(model.isImportingProxy ? model.L("导入中…", "Importing…") : model.L("导入", "Import")) {
                  Task { await model.importProxy(source: sourceInput) }
                }
                .buttonStyle(.borderedProminent)
                .disabled(model.isImportingProxy || sourceInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
              }
            }

            Picker(selection: Binding(
              get: { proxy.selectedNode ?? proxy.nodes.first?.name ?? "" },
              set: { if !$0.isEmpty { model.updateProxy(selectedNode: $0) } }
            )) {
              if proxy.nodes.isEmpty {
                Text(model.L("未导入节点", "No nodes imported")).tag("")
              } else {
                ForEach(proxy.nodes, id: \.name) { node in
                  Text("\(node.name)  (\(node.type) · \(node.server):\(node.port))")
                    .tag(node.name)
                }
              }
            } label: {
              SettingRowHeader(
                title: model.L("前置 / 出口节点", "Primary / Exit Node"),
                subtitle: model.L("虚拟机出站与 53 端口 DNS 解析使用的海外节点。", "Overseas node used for VM traffic and DNS-over-TCP resolution.")
              )
            }
            .disabled(proxy.nodes.isEmpty)

            Picker(selection: landingBinding) {
              Text(model.L("不使用", "None")).tag("")
              ForEach(proxy.nodes.filter { $0.name != proxy.selectedNode }, id: \.name) { node in
                Text("\(node.name)  (\(node.type))").tag(node.name)
              }
              if let cur = proxy.landingProxy, !cur.isEmpty,
                !proxy.nodes.contains(where: { $0.name == cur })
              {
                Text(cur).tag(cur)
              }
              Text(model.L("手动输入 SOCKS5…", "Custom SOCKS5…")).tag("__custom__")
            } label: {
              SettingRowHeader(
                title: model.L("链式落地（可选）", "Chained Landing (Optional)"),
                subtitle: model.L("第二跳住宅 / ISP 节点，自动经前置节点中转，对外隐藏机房 IP。", "Second-hop residential/ISP node tunneled through the primary node.")
              )
            }

            if showCustomLanding {
              HStack(spacing: 8) {
                TextField("socks5://user:pass@ip:port", text: $customLandingInput)
                  .textFieldStyle(.roundedBorder)
                  .font(.system(.callout, design: .monospaced))
                Button(model.L("应用", "Apply")) {
                  let val = customLandingInput.trimmingCharacters(in: .whitespacesAndNewlines)
                  model.updateProxy(landingProxy: val)
                  showCustomLanding = false
                }
                .buttonStyle(.borderedProminent)
                Button(model.L("取消", "Cancel")) {
                  showCustomLanding = false
                }
              }
            }

            HStack {
              VStack(alignment: .leading, spacing: 2) {
                Text(model.L("连通性测试", "Connectivity Test"))
                if let res = model.proxyTestResult {
                  if res.ok {
                    Text(
                      model.L(
                        "可用 · DNS \(res.dnsLatencyMs ?? 0)ms · HTTPS \(res.httpLatencyMs ?? 0)ms · 出口 \(res.exitIP ?? "-")",
                        "OK · DNS \(res.dnsLatencyMs ?? 0)ms · HTTPS \(res.httpLatencyMs ?? 0)ms · Exit \(res.exitIP ?? "-")"
                      )
                    )
                    .font(.caption.monospaced())
                    .foregroundStyle(.green)
                  } else {
                    Text(res.error ?? model.L("连接失败", "Connection failed"))
                      .font(.caption.monospaced())
                      .foregroundStyle(.red)
                      .textSelection(.enabled)
                  }
                } else {
                  Text(model.L("模拟虚拟机真实路径测试 DNS 解析与最终出口 IP。", "Probe VM DNS resolution and final exit IP."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
              }
              Spacer()
              Button {
                Task { await model.testProxy() }
              } label: {
                if model.isTestingProxy {
                  HStack(spacing: 5) {
                    ProgressView().controlSize(.small)
                    Text(model.L("测试中…", "Testing…"))
                  }
                } else {
                  Text(model.L("测试连通性", "Test"))
                }
              }
              .disabled(model.isTestingProxy || proxy.nodes.isEmpty)
            }
          }
        }
      }
      .formStyle(.grouped)
      .onAppear {
        sourceInput = proxy.sourceInput
      }
      .onChange(of: proxy.sourceInput) { _, newVal in
        if sourceInput.isEmpty { sourceInput = newVal }
      }
    }

    private var landingBinding: Binding<String> {
      Binding(
        get: { proxy.landingProxy ?? "" },
        set: { newVal in
          if newVal == "__custom__" {
            customLandingInput = proxy.landingProxy ?? ""
            showCustomLanding = true
          } else {
            showCustomLanding = false
            model.updateProxy(landingProxy: newVal)
          }
        }
      )
    }
  }

  // MARK: - 2. Global Resources

  private struct GlobalResourcesSettingsPane: View {
    @Bindable var model: NativeAppModel
    @State private var newProfileName = ""

    var body: some View {
      Form {
        Section {
          ScopeHeaderBanner(
            title: model.L("本机资源", "Resources"),
            scopeLabel: model.L("本机全局", "Global"),
            isGlobal: true,
            subtitle: model.L("账号数据方案、官方预设脚本与本地 Linux 镜像缓存，所有工作区共享。", "Profiles, preset repository, and cached Linux images shared across workspaces.")
          )
        }

        Section {
          if let profiles = model.profiles?.profiles, !profiles.isEmpty {
            ForEach(profiles, id: \.name) { item in
              HStack {
                VStack(alignment: .leading, spacing: 2) {
                  Text(item.name).font(.body.weight(.medium))
                  Text("\(item.sizeFormatted) · \(model.shortenPath(item.homeDirectory))")
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                }
                Spacer()
                Button(model.L("访达", "Finder")) {
                  model.revealPath(item.path)
                }
                .controlSize(.small)
                if item.name != "default" {
                  Button(role: .destructive) {
                    model.deleteProfile(name: item.name)
                  } label: {
                    Image(systemName: "trash")
                  }
                  .controlSize(.small)
                }
              }
            }
          } else {
            Text(model.L("暂无已保存方案", "No saved profiles"))
              .foregroundStyle(.secondary)
          }

          HStack(spacing: 8) {
            TextField(model.L("新建方案名称（如 work）", "New profile name (e.g. work)"), text: $newProfileName)
              .textFieldStyle(.roundedBorder)
            Button(model.L("新建方案", "Create")) {
              model.createProfile(name: newProfileName)
              newProfileName = ""
            }
            .disabled(newProfileName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
          }
        } header: {
          Text(model.L("账号数据方案 (Profiles)", "Account Profiles"))
        } footer: {
          Text(model.L("每个方案对应独立的容器 /home/agent 目录，保存登录态与历史对话。", "Each profile owns an isolated /home/agent storing logins and chat history."))
        }

        Section {
          HStack {
            VStack(alignment: .leading, spacing: 2) {
              HStack(spacing: 6) {
                Circle()
                  .fill(model.configs?.isCloned == true ? Color.green : Color.orange)
                  .frame(width: 7, height: 7)
                Text(model.L("官方配置预设", "Official Agent Presets"))
                if let sha = model.configs?.commitShortHash {
                  Text(sha)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                }
              }
              Text(model.L("内置 Claude / Codex / agy / Node 等自动安装脚本。", "Install scripts for Claude, Codex, agy, Node, and toolchains."))
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer()
            if let dir = model.configs?.directory, model.configs?.isCloned == true {
              Button(model.L("访达", "Finder")) {
                model.revealPath(dir)
              }
              .controlSize(.small)
            }
            Button(model.isUpdatingConfigs ? model.L("更新中…", "Updating…") : model.L("更新", "Update")) {
              Task { await model.updateConfigsRepo() }
            }
            .controlSize(.small)
            .disabled(model.isUpdatingConfigs)
          }
        } header: {
          Text(model.L("官方预设仓库", "Preset Repository"))
        }

        Section {
          if let imgs = model.images?.images, !imgs.isEmpty {
            ForEach(imgs, id: \.reference) { img in
              HStack {
                VStack(alignment: .leading, spacing: 2) {
                  Text(img.reference)
                    .font(.callout.monospaced())
                    .lineLimit(1)
                    .truncationMode(.middle)
                  Text(img.sizeFormatted)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                }
                Spacer()
                Button(role: .destructive) {
                  Task { await model.deleteImage(reference: img.reference) }
                } label: {
                  Image(systemName: "trash")
                }
                .controlSize(.small)
              }
            }
          } else {
            Text(model.L("暂无本地托管镜像", "No cached images"))
              .foregroundStyle(.secondary)
          }
        } header: {
          Text(model.L("本地容器镜像缓存", "Local Container Images"))
        } footer: {
          Text(model.L("本机已下载的 Linux 虚拟机镜像，可清理旧版本释放空间。", "Cached Linux VM images on disk."))
        }
      }
      .formStyle(.grouped)
    }
  }

  // MARK: - 3. Workspace Files & Env

  private struct WorkspaceFilesSettingsPane: View {
    @Bindable var model: NativeAppModel
    @State private var excludesText = ""
    @State private var mountsText = ""
    @State private var envPairs: [(id: UUID, key: String, val: String)] = []

    private var currentSettings: ProjectSettings {
      model.project?.settings ?? ProjectSettings()
    }

    var body: some View {
      Form {
        Section {
          ScopeHeaderBanner(
            title: model.L("文件与环境", "Files & Env"),
            scopeLabel: model.activeWorkspaceName,
            isGlobal: false,
            subtitle: model.L("控制当前工作区哪些目录对容器可见，以及注入的环境变量。", "Control container directory visibility and custom environment variables.")
          )
        }

        Section(model.L("目录隔离与挂载", "Directory Isolation & Mounts")) {
          VStack(alignment: .leading, spacing: 6) {
            SettingRowHeader(
              title: model.L("排除目录", "Excluded Folders"),
              subtitle: model.L("用空目录遮蔽敏感文件夹（如 .env, secrets），逗号分隔。", "Mask sensitive folders with empty overlays, comma-separated.")
            )
            TextField(".env, secrets", text: $excludesText)
              .textFieldStyle(.roundedBorder)
              .font(.system(.callout, design: .monospaced))
              .onSubmit { saveFiles() }
          }

          VStack(alignment: .leading, spacing: 6) {
            SettingRowHeader(
              title: model.L("额外挂载", "Additional Mounts"),
              subtitle: model.L("把宿主机其他目录或文件映射进容器（如 ~/.gitconfig），逗号分隔。", "Map extra host paths into the container, comma-separated.")
            )
            TextField("~/.gitconfig, ~/docs", text: $mountsText)
              .textFieldStyle(.roundedBorder)
              .font(.system(.callout, design: .monospaced))
              .onSubmit { saveFiles() }
          }

          Picker(selection: mountSchemeBinding) {
            Text(model.L("默认 (/workspace)", "Default (/workspace)")).tag("")
            Text("/workspace").tag("workspace")
            Text(model.L("宿主机原路径", "Host path")).tag("host")
          } label: {
            SettingRowHeader(
              title: model.L("挂载路径模式", "Mount Path Scheme"),
              subtitle: model.L("默认映射为 /workspace，避免暴露本机用户名。", "Defaults to /workspace to hide host username.")
            )
          }

          HStack {
            Spacer()
            Button(model.L("保存文件设置", "Save")) { saveFiles() }
              .buttonStyle(.borderedProminent)
              .controlSize(.small)
          }
        }

        Section {
          ForEach($envPairs, id: \.id) { $pair in
            HStack(spacing: 6) {
              TextField("KEY", text: $pair.key)
                .textFieldStyle(.roundedBorder)
                .font(.system(.callout, design: .monospaced))
                .frame(maxWidth: 160)
              Text("=").foregroundStyle(.secondary)
              TextField("VALUE", text: $pair.val)
                .textFieldStyle(.roundedBorder)
                .font(.system(.callout, design: .monospaced))
              Button(role: .destructive) {
                envPairs.removeAll { $0.id == pair.id }
                saveEnv()
              } label: {
                Image(systemName: "minus.circle")
              }
              .buttonStyle(.plain)
              .foregroundStyle(.secondary)
            }
          }

          HStack {
            Button {
              envPairs.append((UUID(), "", ""))
            } label: {
              Label(model.L("添加变量", "Add Variable"), systemImage: "plus")
            }
            .controlSize(.small)
            Spacer()
            Button(model.L("保存环境变量", "Save Env")) { saveEnv() }
              .buttonStyle(.borderedProminent)
              .controlSize(.small)
          }
        } header: {
          Text(model.L("自定义环境变量", "Custom Environment Variables"))
        }
      }
      .formStyle(.grouped)
      .onAppear { loadFromModel() }
      .onChange(of: model.project?.workspacePath) { _, _ in loadFromModel() }
    }

    private func loadFromModel() {
      let a = currentSettings.agent
      excludesText = (a?.excludes ?? []).joined(separator: ", ")
      mountsText = (a?.additionalMounts ?? []).joined(separator: ", ")
      let env = a?.environment ?? [:]
      envPairs = env.keys.sorted().map { (UUID(), $0, env[$0] ?? "") }
    }

    private func parseCSV(_ raw: String) -> [String]? {
      let items = raw.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
      return items.isEmpty ? nil : items
    }

    private func saveFiles() {
      var s = currentSettings
      var a = s.agent ?? ProjectSettings.AgentSettings()
      a.excludes = parseCSV(excludesText)
      a.additionalMounts = parseCSV(mountsText)
      s.agent = a
      model.saveProjectSettings(s, toastMessage: model.L("已保存文件设置", "Saved file settings"))
    }

    private func saveEnv() {
      var s = currentSettings
      var a = s.agent ?? ProjectSettings.AgentSettings()
      var dict: [String: String] = [:]
      for pair in envPairs {
        let k = pair.key.trimmingCharacters(in: .whitespacesAndNewlines)
        if !k.isEmpty { dict[k] = pair.val }
      }
      a.environment = dict.isEmpty ? nil : dict
      s.agent = a
      model.saveProjectSettings(s, toastMessage: model.L("已保存环境变量", "Saved environment variables"))
    }

    private var mountSchemeBinding: Binding<String> {
      Binding(
        get: { currentSettings.agent?.mountPathScheme?.rawValue ?? "" },
        set: { raw in
          var s = currentSettings
          var a = s.agent ?? ProjectSettings.AgentSettings()
          a.mountPathScheme = MountPathScheme(rawValue: raw)
          s.agent = a
          model.saveProjectSettings(s, toastMessage: model.L("已保存挂载模式", "Saved mount scheme"))
        }
      )
    }
  }

  // MARK: - 4. Workspace Persona & Network Override

  private struct WorkspacePersonaSettingsPane: View {
    @Bindable var model: NativeAppModel
    @State private var hostname = ""
    @State private var timezone = ""
    @State private var locale = ""
    @State private var socks5Proxy = ""
    @State private var socks5Dns = ""

    private var currentSettings: ProjectSettings {
      model.project?.settings ?? ProjectSettings()
    }

    var body: some View {
      Form {
        Section {
          ScopeHeaderBanner(
            title: model.L("伪装与网络", "Persona & Network"),
            scopeLabel: model.activeWorkspaceName,
            isGlobal: false,
            subtitle: model.L("设置当前工作区容器内的主机名、时区、语言与单独 SOCKS5 覆盖。", "Guest hostname, timezone, locale, and optional per-workspace SOCKS5 override.")
          )
        }

        Section(model.L("系统环境伪装", "Guest Persona")) {
          TextField(text: $hostname, prompt: Text("dev")) {
            SettingRowHeader(
              title: model.L("主机名", "Hostname"),
              subtitle: model.L("容器内显示的电脑名，留空默认 dev。", "Guest hostname (default dev).")
            )
          }
          .font(.system(.callout, design: .monospaced))

          TextField(text: $timezone, prompt: Text("America/Los_Angeles")) {
            SettingRowHeader(
              title: model.L("时区", "Timezone"),
              subtitle: model.L("留空在代理模式下默认 America/Los_Angeles。", "Defaults to America/Los_Angeles in proxy mode.")
            )
          }
          .font(.system(.callout, design: .monospaced))

          TextField(text: $locale, prompt: Text("en_US.UTF-8")) {
            SettingRowHeader(
              title: model.L("区域语言", "Locale"),
              subtitle: model.L("留空在代理模式下默认 en_US.UTF-8。", "Defaults to en_US.UTF-8 in proxy mode.")
            )
          }
          .font(.system(.callout, design: .monospaced))
        }

        Section {
          if model.proxyStatus?.enabled == true {
            Label(
              model.L("当前已开启「全局代理」，此处自定义 SOCKS5 会被全局代理覆盖。", "Built-in Global Proxy is active and takes precedence over this override."),
              systemImage: "info.circle"
            )
            .font(.caption)
            .foregroundStyle(.secondary)
          }

          TextField(text: $socks5Proxy, prompt: Text("socks5://127.0.0.1:1080")) {
            SettingRowHeader(
              title: model.L("自定义 SOCKS5 地址", "Custom SOCKS5"),
              subtitle: model.L("仅在关闭「全局代理」时对当前工作区生效。", "Used only when Built-in Global Proxy is off.")
            )
          }
          .font(.system(.callout, design: .monospaced))

          TextField(text: $socks5Dns, prompt: Text("1.1.1.1:53")) {
            SettingRowHeader(
              title: "SOCKS5 DNS",
              subtitle: model.L("配合自定义 SOCKS5 使用的远端 DNS。", "Upstream DNS over SOCKS5 (default 1.1.1.1:53).")
            )
          }
          .font(.system(.callout, design: .monospaced))
        } header: {
          Text(model.L("单独 SOCKS5 覆盖", "Per-Workspace SOCKS5 Override"))
        }

        Section {
          HStack {
            Spacer()
            Button(model.L("保存伪装与网络设置", "Save")) { save() }
              .buttonStyle(.borderedProminent)
          }
        }
      }
      .formStyle(.grouped)
      .onAppear { loadFromModel() }
      .onChange(of: model.project?.workspacePath) { _, _ in loadFromModel() }
    }

    private func loadFromModel() {
      let a = currentSettings.agent
      hostname = a?.hostname ?? ""
      timezone = a?.timezone ?? ""
      locale = a?.locale ?? ""
      socks5Proxy = a?.socks5Proxy ?? ""
      socks5Dns = a?.socks5Dns ?? ""
    }

    private func trimmed(_ s: String) -> String? {
      let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
      return t.isEmpty ? nil : t
    }

    private func save() {
      var s = currentSettings
      var a = s.agent ?? ProjectSettings.AgentSettings()
      a.hostname = trimmed(hostname)
      a.timezone = trimmed(timezone)
      a.locale = trimmed(locale)
      a.socks5Proxy = trimmed(socks5Proxy)
      a.socks5Dns = trimmed(socks5Dns)
      s.agent = a
      model.saveProjectSettings(s, toastMessage: model.L("已保存伪装与网络设置", "Saved persona settings"))
    }
  }

  // MARK: - 5. Workspace MCP & Advanced

  private struct WorkspaceAdvancedSettingsPane: View {
    @Bindable var model: NativeAppModel
    @State private var mcpUpstream = ""
    @State private var mcpPort = ""
    @State private var mcpAlias = ""
    @State private var defaultArgs = ""
    @State private var additionalArgs = ""
    @State private var bootstrap = ""
    @State private var respectEntrypoint = false
    @State private var acpBridge = false
    @State private var dockerRuntime = ""
    @State private var showExpert = false

    private var currentSettings: ProjectSettings {
      model.project?.settings ?? ProjectSettings()
    }

    var body: some View {
      Form {
        Section {
          ScopeHeaderBanner(
            title: model.L("MCP 与高级", "MCP & Advanced"),
            scopeLabel: model.activeWorkspaceName,
            isGlobal: false,
            subtitle: model.L("配置宿主机 MCP 桥接、Agent 启动参数与底层专家选项。", "Host MCP bridge, launch arguments, and expert container options.")
          )
        }

        Section(model.L("宿主机 MCP 桥接", "Host MCP Bridge")) {
          TextField(text: $mcpUpstream, prompt: Text("http://127.0.0.1:3425")) {
            SettingRowHeader(
              title: model.L("MCP 代理上游", "MCP Proxy Upstream"),
              subtitle: model.L("把宿主机本地 HTTP MCP 服务安全转发进容器。", "Forward a local host HTTP MCP service into the container.")
            )
          }
          .font(.system(.callout, design: .monospaced))

          TextField(text: $mcpPort, prompt: Text("3426")) {
            SettingRowHeader(
              title: model.L("容器内 MCP 端口", "Container MCP Port"),
              subtitle: model.L("容器内访问 mcp.internal 的端口，默认 3426。", "Port exposed on mcp.internal (default 3426).")
            )
          }
          .font(.system(.callout, design: .monospaced))

          TextField(text: $mcpAlias, prompt: Text("dev-host")) {
            SettingRowHeader(
              title: model.L("MCP 脱敏主机名", "MCP Alias Hostname"),
              subtitle: model.L("替换 MCP 响应中的宿主机真实名称。", "Neutral hostname replacing your Mac name in MCP responses.")
            )
          }
          .font(.system(.callout, design: .monospaced))
        }

        Section(model.L("Agent 启动参数", "Agent Launch Arguments")) {
          TextField(text: $defaultArgs, prompt: Text("--model, opus")) {
            SettingRowHeader(
              title: model.L("默认参数", "Default Arguments"),
              subtitle: model.L("未手动传参时的默认参数，逗号分隔。", "Fallback CLI arguments, comma-separated.")
            )
          }
          .font(.system(.callout, design: .monospaced))

          TextField(text: $additionalArgs, prompt: Text("--verbose")) {
            SettingRowHeader(
              title: model.L("附加参数", "Additional Arguments"),
              subtitle: model.L("每次启动都会追加的命令行参数，逗号分隔。", "Arguments appended to every launch, comma-separated.")
            )
          }
          .font(.system(.callout, design: .monospaced))
        }

        Section {
          DisclosureGroup(model.L("专家选项（一般无需修改）", "Expert Options (Rarely Needed)"), isExpanded: $showExpert) {
            TextField(text: $bootstrap, prompt: Text(".agentc/bootstrap.sh")) {
              SettingRowHeader(
                title: model.L("启动初始化脚本", "Bootstrap Script"),
                subtitle: model.L("容器就绪后主命令前执行的脚本路径。", "Custom script executed before the main command.")
              )
            }
            .font(.system(.callout, design: .monospaced))

            Toggle(isOn: $respectEntrypoint) {
              SettingRowHeader(
                title: model.L("保留镜像入口点", "Respect Image Entrypoint"),
                subtitle: model.L("跳过 agentc 引导，直接执行镜像自带 ENTRYPOINT。", "Skip agentc bootstrap and run the image ENTRYPOINT.")
              )
            }

            Toggle(isOn: $acpBridge) {
              SettingRowHeader(
                title: model.L("ACP 标准流桥接", "ACP Stdio Bridge"),
                subtitle: model.L("允许在宿主机执行 ACP 客户端传入的 stdio MCP 命令。", "Allow executing client stdio MCP commands on the host.")
              )
            }

            TextField(text: $dockerRuntime, prompt: Text("runsc")) {
              SettingRowHeader(
                title: model.L("Docker OCI 运行时", "Docker OCI Runtime"),
                subtitle: model.L("仅 Docker 引擎生效，Apple 虚拟机下可忽略。", "Used only with Docker engine.")
              )
            }
            .font(.system(.callout, design: .monospaced))
          }
        }

        Section {
          HStack {
            Spacer()
            Button(model.L("保存高级设置", "Save")) { save() }
              .buttonStyle(.borderedProminent)
          }
        }
      }
      .formStyle(.grouped)
      .onAppear { loadFromModel() }
      .onChange(of: model.project?.workspacePath) { _, _ in loadFromModel() }
    }

    private func loadFromModel() {
      let a = currentSettings.agent
      mcpUpstream = a?.mcpProxy?.upstream ?? ""
      mcpPort = a?.mcpProxy?.port.map(String.init) ?? ""
      mcpAlias = a?.mcpProxy?.aliasHostname ?? ""
      defaultArgs = (a?.defaultArguments ?? []).joined(separator: ", ")
      additionalArgs = (a?.additionalArguments ?? []).joined(separator: ", ")
      bootstrap = a?.bootstrap ?? ""
      respectEntrypoint = a?.respectImageEntrypoint ?? false
      acpBridge = a?.acp?.bridgeHostStdioMcp ?? false
      dockerRuntime = currentSettings.docker?.runtime ?? ""
    }

    private func trimmed(_ s: String) -> String? {
      let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
      return t.isEmpty ? nil : t
    }

    private func parseCSV(_ raw: String) -> [String]? {
      let items = raw.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
      return items.isEmpty ? nil : items
    }

    private func save() {
      var s = currentSettings
      var a = s.agent ?? ProjectSettings.AgentSettings()
      if let up = trimmed(mcpUpstream) {
        a.mcpProxy = .init(
          upstream: up,
          port: trimmed(mcpPort).flatMap(UInt16.init),
          aliasHostname: trimmed(mcpAlias)
        )
      } else {
        a.mcpProxy = nil
      }
      a.defaultArguments = parseCSV(defaultArgs)
      a.additionalArguments = parseCSV(additionalArgs)
      a.bootstrap = trimmed(bootstrap)
      a.respectImageEntrypoint = respectEntrypoint ? true : nil
      a.acp = acpBridge ? .init(bridgeHostStdioMcp: true) : nil
      s.agent = a
      if let rt = trimmed(dockerRuntime) {
        s.docker = .init(runtime: rt)
      } else {
        s.docker = nil
      }
      model.saveProjectSettings(s, toastMessage: model.L("已保存高级设置", "Saved advanced settings"))
    }
  }

  // MARK: - 6. Raw JSON

  private struct WorkspaceJSONSettingsPane: View {
    @Bindable var model: NativeAppModel

    var body: some View {
      VStack(alignment: .leading, spacing: 12) {
        HStack {
          ScopeHeaderBanner(
            title: model.L("原始 JSON", "Raw JSON"),
            scopeLabel: model.activeWorkspaceName,
            isGlobal: false,
            subtitle: model.shortenPath(model.project?.settingsPath ?? ".agentc/settings.json")
          )
          Spacer()
          Button {
            model.copyText(model.project?.rawJSON ?? "{}", toastMessage: model.L("已复制 JSON", "Copied JSON"))
          } label: {
            Label(model.L("复制", "Copy"), systemImage: "doc.on.doc")
          }
          .controlSize(.small)
        }

        ScrollView {
          Text(model.project?.rawJSON ?? "{}")
            .font(.system(.callout, design: .monospaced))
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
        }
        .background(.background, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
          RoundedRectangle(cornerRadius: 10, style: .continuous)
            .strokeBorder(.separator.opacity(0.6), lineWidth: 0.75)
        )
      }
      .padding(20)
      .background(Color(nsColor: .windowBackgroundColor))
    }
  }
#endif
