#if os(macOS) && canImport(SwiftUI) && canImport(AppKit)
  import AgentIsolation
  import SwiftUI

  // MARK: - 1. Global Proxy

  struct GlobalProxySettingsPane: View {
    @Bindable var model: NativeAppModel
    @State private var sourceInput: String = ""
    @State private var customLandingInput: String = ""
    @State private var showCustomLanding = false

    private var proxy: VMProxyStatusResponse {
      model.proxyStatus ?? VMProxyStatusResponse(
        enabled: false, mihomoAvailable: false, sourceInput: "",
        selectedNode: nil, landingProxy: nil, nodes: [], updatedAt: nil,
        autoSyncTimezone: true, cachedRouteTimezone: nil, cachedRouteLocation: nil, cachedRouteCountryCode: nil
      )
    }

    var body: some View {
      NativePageScaffold(
        title: model.L("网络代理", "Network Proxy"),
        scopeBadge: model.L("全局生效", "Global"),
        scopeIsGlobal: true
      ) {
        NativeSection {
          NativeSettingRow(model.L("开启代理", "Enable Proxy")) {
            Toggle("", isOn: Binding(
              get: { proxy.enabled },
              set: { model.updateProxy(enabled: $0) }
            ))
            .labelsHidden()
            .toggleStyle(.switch)
          }
        }

        if !model.detectedProxySources.isEmpty {
          NativeSection(model.L("本机代理配置自动发现", "Detected Local Proxy Configs")) {
            ForEach(Array(model.detectedProxySources.enumerated()), id: \.element.id) { idx, source in
              if idx > 0 { Divider() }
              HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                  HStack(spacing: 6) {
                    Text(source.appName)
                      .font(.body.weight(.medium))
                    NativeBadge(
                      text: model.L("\(source.nodeCount) 节点", "\(source.nodeCount) nodes"),
                      color: NativePalette.accent
                    )
                  }
                  Text(model.shortenPath(source.configPath))
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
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

        if proxy.enabled {
          NativeSection(model.L("代理线路", "Proxy Route")) {
            VStack(alignment: .leading, spacing: 8) {
              Text(model.L("导入节点", "Import Nodes"))
                .font(.body.weight(.medium))
              HStack(spacing: 8) {
                TextField(model.L("粘贴链接、订阅地址或 YAML 路径", "Paste link, subscription URL, or YAML path"), text: $sourceInput)
                  .textFieldStyle(.roundedBorder)
                  .font(.callout.monospaced())
                Button(model.L("选 YAML…", "YAML…")) {
                  Task {
                    await model.pickProxyYAML()
                    sourceInput = model.proxyStatus?.sourceInput ?? sourceInput
                  }
                }
                .buttonStyle(NativeSecondaryButtonStyle())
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
                placeholder: model.L("未导入节点", "No nodes imported"),
                isDisabled: proxy.nodes.isEmpty
              )
              .frame(width: NativeMetrics.controlWidth)
            }

            Divider()

            NativeSettingRow(model.L("落地节点（可选）", "Landing Node (Optional)")) {
              NativeDropdown(
                selection: landingBinding,
                options: landingDropdownOptions
              )
              .frame(width: NativeMetrics.controlWidth)
            }

            if showCustomLanding {
              Divider()
              HStack(spacing: 8) {
                TextField("socks5://user:pass@ip:port", text: $customLandingInput)
                  .textFieldStyle(.roundedBorder)
                  .font(.callout.monospaced())
                Button(model.L("应用", "Apply")) {
                  let val = customLandingInput.trimmingCharacters(in: .whitespacesAndNewlines)
                  model.updateProxy(landingProxy: val)
                  showCustomLanding = false
                }
                .buttonStyle(NativePrimaryButtonStyle())
                Button(model.L("取消", "Cancel")) {
                  showCustomLanding = false
                }
                .buttonStyle(NativeSecondaryButtonStyle())
              }
              .padding(.horizontal, NativeMetrics.rowPadH)
              .padding(.vertical, 9)
              .background(.quaternary.opacity(0.25))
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
                  Text(model.L("Claude 环境检测", "Claude Environment Check"))
                    .font(.body.weight(.medium))
                  if let res = model.proxyTestResult {
                    let (badgeText, badgeColor): (String, Color) = {
                      switch res.verdict {
                      case "clean":
                        return (model.L("干净住宅 / 推荐", "Clean · Recommended"), NativePalette.success)
                      case "datacenter":
                        return (model.L("机房/代理 · 建议挂住宅落地", "Datacenter / Proxy"), NativePalette.warning)
                      default:
                        return (model.L("高风险 / 不可用", "Blocked / Risky"), NativePalette.danger)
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
                          .foregroundStyle(.secondary)
                      }

                      Text(
                        "\(dualText) · DNS \(res.dnsLatencyMs ?? 0)ms · API \(res.apiLatencyMs ?? 0)ms"
                      )
                      .font(.caption2.monospaced())
                      .foregroundStyle(res.dualExitConsistent == false ? NativePalette.warning : .secondary)

                      if res.unsupportedRegion == true {
                        Text(model.L("警告：出口位于 Anthropic 不支持地区，请更换海外节点。", "Warning: exit region is not supported by Anthropic."))
                          .font(.caption)
                          .foregroundStyle(NativePalette.danger)
                      }
                    }
                  } else {
                    Text(res.error ?? model.L("连接失败", "Connection failed"))
                      .font(.caption.monospaced())
                      .foregroundStyle(.red)
                      .textSelection(.enabled)
                  }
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

  struct GlobalResourcesSettingsPane: View {
    @Bindable var model: NativeAppModel
    @State private var newProfileName = ""
    @State private var showCreateProfileSheet = false
    @State private var pendingDeleteProfile: ProfileItem?
    @State private var showPruneImagesAlert = false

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
      NativePageScaffold(
        title: model.L("系统与镜像", "System & Images"),
        scopeBadge: model.L("全局生效", "Global"),
        scopeIsGlobal: true
      ) {
        NativeSection(
          model.L("账号方案", "Profiles"),
          headerTrailing: {
            Button {
              newProfileName = ""
              showCreateProfileSheet = true
            } label: {
              Label(model.L("新建方案", "New Profile"), systemImage: "plus")
            }
            .buttonStyle(NativeSecondaryButtonStyle())
          }
        ) {
          if let profiles = model.profiles?.profiles, !profiles.isEmpty {
            ForEach(Array(profiles.enumerated()), id: \.element.name) { idx, item in
              if idx > 0 { Divider() }
              ProfileExpandableRow(
                model: model,
                item: item,
                onRequestDelete: { pendingDeleteProfile = item }
              )
            }
          } else {
            NativeEmptyCardRow(text: model.L("暂无已保存方案", "No saved profiles"))
          }
        }
        .sheet(isPresented: $showCreateProfileSheet) {
          VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
              Text(model.L("新建账号方案", "New Profile"))
                .font(.headline)
              Text(model.L("给新账号建一个独立空间，不和旧账号串号。", "Creates an isolated space so accounts stay separate."))
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            TextField(model.L("输入方案名称（如 work-us）", "Profile name (e.g. work-us)"), text: $newProfileName)
              .textFieldStyle(.roundedBorder)
              .onSubmit {
                let name = newProfileName.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !name.isEmpty else { return }
                model.createProfile(name: name)
                newProfileName = ""
                showCreateProfileSheet = false
              }

            HStack {
              Spacer()
              Button(model.L("取消", "Cancel")) {
                showCreateProfileSheet = false
              }
              .buttonStyle(NativeSecondaryButtonStyle())

              Button(model.L("创建", "Create")) {
                let name = newProfileName.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !name.isEmpty else { return }
                model.createProfile(name: name)
                newProfileName = ""
                showCreateProfileSheet = false
              }
              .buttonStyle(NativePrimaryButtonStyle())
              .disabled(newProfileName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
              .keyboardShortcut(.defaultAction)
            }
          }
          .padding(20)
          .frame(width: 360)
          .background(NativePalette.canvas)
        }
        .alert(
          model.L("确认删除账号方案？", "Delete Profile?"),
          isPresented: Binding(
            get: { pendingDeleteProfile != nil },
            set: { if !$0 { pendingDeleteProfile = nil } }
          ),
          presenting: pendingDeleteProfile
        ) { target in
          Button(model.L("删除", "Delete"), role: .destructive) {
            model.deleteProfile(name: target.name)
            pendingDeleteProfile = nil
          }
          Button(model.L("取消", "Cancel"), role: .cancel) {
            pendingDeleteProfile = nil
          }
        } message: { target in
          Text(
            model.L(
              "将永久删除「\(target.name)」（\(target.sizeFormatted)）内的所有登录状态、聊天记录和设备指纹，无法恢复。",
              "Permanently deletes all logins, chat history, and device identity inside '\(target.name)' (\(target.sizeFormatted))."
            )
          )
        }

        NativeSection(
          userImages.isEmpty
            ? model.L("已下载的镜像", "Downloaded Images")
            : model.L(
              "已下载的镜像 · 共 \(formatBytesShort(totalImageBytes))"
                + (reclaimableImageBytes > 0 ? "（可清理 \(formatBytesShort(reclaimableImageBytes))）" : ""),
              "Downloaded Images · \(formatBytesShort(totalImageBytes))"
                + (reclaimableImageBytes > 0 ? " (\(formatBytesShort(reclaimableImageBytes)) unused)" : "")
            ),
          headerTrailing: {
            if !unusedImages.isEmpty {
              Button {
                showPruneImagesAlert = true
              } label: {
                Label(model.L("清理未使用", "Prune Unused"), systemImage: "sparkles")
              }
              .buttonStyle(NativeSecondaryButtonStyle())
            }
          }
        ) {
          if !userImages.isEmpty {
            ForEach(Array(userImages.enumerated()), id: \.element.reference) { idx, img in
              if idx > 0 { Divider() }
              HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                  HStack(spacing: 6) {
                    Text(img.reference)
                      .font(.callout.monospaced())
                      .lineLimit(1)
                      .truncationMode(.middle)
                    if !img.usedByWorkspaces.isEmpty {
                      NativeBadge(
                        text: model.L("使用中", "In Use"),
                        color: NativePalette.success
                      )
                    } else {
                      NativeBadge(
                        text: model.L("未使用", "Unused"),
                        color: .secondary
                      )
                    }
                  }
                  Text(
                    img.usedByWorkspaces.isEmpty
                      ? img.sizeFormatted
                      : "\(img.sizeFormatted) · \(img.usedByWorkspaces.joined(separator: ", "))"
                  )
                  .font(.caption.monospaced())
                  .foregroundStyle(.secondary)
                  .lineLimit(1)
                }
                Spacer()
                Button(role: .destructive) {
                  Task { await model.deleteImage(reference: img.reference) }
                } label: {
                  Image(systemName: "trash")
                }
                .buttonStyle(NativeDestructiveButtonStyle())
              }
              .padding(.horizontal, NativeMetrics.rowPadH)
              .padding(.vertical, NativeMetrics.rowPadV)
            }
          } else {
            NativeEmptyCardRow(text: model.L("还没有下载镜像", "No cached images"))
          }
        }
        .alert(
          model.L("清理未使用镜像？", "Prune Unused Images?"),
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
              "将删除 \(unusedImages.count) 个未被任何项目使用的镜像，可释放约 \(formatBytesShort(reclaimableImageBytes)) 磁盘空间。",
              "Deletes \(unusedImages.count) unused image(s), freeing about \(formatBytesShort(reclaimableImageBytes))."
            )
          )
        }

        NativeSection(model.L("应用与系统整合", "App & System Integration")) {
          NativeSettingRow(
            model.L("命令行工具 (agentc)", "CLI Command (agentc)"),
            subtitle: {
              guard let cli = model.cliStatus else { return nil }
              if cli.installed && cli.inShellPath {
                return model.L("已链接至 ~/.local/bin/agentc（PATH 已生效）", "Linked at ~/.local/bin/agentc (in PATH)")
              }
              if cli.installed {
                return model.L("已链接至 ~/.local/bin/agentc，需写入 Shell PATH", "Linked at ~/.local/bin/agentc — add to shell PATH")
              }
              return model.L("未安装命令行链接", "CLI symlink not installed")
            }()
          ) {
            if let cli = model.cliStatus {
              if !cli.installed {
                Button(model.L("安装链接", "Install CLI")) {
                  model.installCLILink()
                }
                .buttonStyle(NativeSecondaryButtonStyle())
              } else if !cli.inShellPath {
                Button(model.L("写入 Shell PATH", "Add to PATH")) {
                  model.addCLIToShellProfile()
                }
                .buttonStyle(NativeSecondaryButtonStyle())
              } else {
                NativeBadge(text: model.L("已就绪", "Ready"), color: NativePalette.success)
              }
            }
          }

          Divider()

          NativeSettingRow(model.L("默认启动终端", "Default Terminal")) {
            NativeDropdown(
              selection: Binding(
                get: { model.terminals?.selectedTerminal ?? "terminal" },
                set: { model.selectTerminal(id: $0) }
              ),
              options: (model.terminals?.terminals ?? []).map {
                .init(value: $0.id, title: $0.name)
              },
              placeholder: "Terminal"
            )
            .frame(width: NativeMetrics.controlWidth)
          }

          if let login = model.launchAtLogin, login.available {
            Divider()
            NativeSettingRow(
              model.L("开机自动启动", "Launch at Login"),
              subtitle: login.requiresApproval
                ? model.L("请在系统设置 → 登录项中批准", "Approve in System Settings → Login Items")
                : model.L("登录 macOS 后自动在菜单栏运行", "Start automatically in the menu bar on login")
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

          Divider()

          NativeSettingRow(
            model.L("新手引导", "First-Run Guide"),
            subtitle: model.L("重新查看首次配置检查与快速上手向导", "Re-open the initial setup and quick-start sheet")
          ) {
            Button(model.L("打开引导", "Open Guide")) {
              model.openOnboarding()
            }
            .buttonStyle(NativeSecondaryButtonStyle())
          }
        }

        NativeSection(model.L("自动安装脚本", "Install Scripts")) {
          HStack(spacing: 12) {
            HStack(spacing: 6) {
              Circle()
                .fill(model.configs?.isCloned == true ? Color.green : Color.orange)
                .frame(width: 7, height: 7)
              Text(model.L("Agent 自动安装脚本", "Agent Install Scripts"))
                .font(.body.weight(.medium))
            }
            Spacer()
            Button(model.isUpdatingConfigs ? model.L("更新中…", "Updating…") : model.L("检查更新", "Check Updates")) {
              Task { await model.updateConfigsRepo() }
            }
            .buttonStyle(NativeSecondaryButtonStyle())
            .disabled(model.isUpdatingConfigs)
          }
          .padding(.horizontal, NativeMetrics.rowPadH)
          .padding(.vertical, NativeMetrics.rowPadV)
        }
      }
    }
  }

  // MARK: - 3. Workspace Files & Env

  private struct EnvPair: Identifiable {
    let id = UUID()
    var key: String
    var val: String
  }

  private struct ProfileExpandableRow: View {
    @Bindable var model: NativeAppModel
    let item: ProfileItem
    let onRequestDelete: () -> Void
    @State private var expanded = false

    private var summarySubtitle: String {
      var parts: [String] = []
      if !item.loggedInAgents.isEmpty {
        let joined = item.loggedInAgents.joined(separator: "、")
        parts.append(model.L("已登录 \(joined)", "Signed in: \(item.loggedInAgents.joined(separator: ", "))"))
      } else {
        parts.append(model.L("未登录任何 Agent", "No signed-in agents"))
      }
      parts.append(item.sizeFormatted)
      return parts.joined(separator: " · ")
    }

    var body: some View {
      VStack(spacing: 0) {
        Button {
          withAnimation(.easeInOut(duration: 0.16)) {
            expanded.toggle()
          }
        } label: {
          HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
              HStack(spacing: 7) {
                Text(item.name)
                  .font(.body.weight(.medium))
                  .foregroundStyle(NativePalette.textPrimary)

                if let cc = item.boundCountryCode, !cc.isEmpty {
                  let isRisky = ProxySidecar.unsupportedRegionCodes.contains(cc.uppercased())
                  NativeBadge(
                    text: cc.uppercased(),
                    color: isRisky ? NativePalette.danger : NativePalette.success
                  )
                } else {
                  NativeBadge(text: model.L("未绑定", "Unbound"), color: .secondary)
                }

                if let pinned = item.preferredProxyNode, !pinned.isEmpty {
                  NativeBadge(text: pinned, color: NativePalette.accent)
                }
              }

              Text(summarySubtitle)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }

            Spacer(minLength: 8)

            HStack(spacing: 4) {
              Text(expanded ? model.L("收起", "Hide") : model.L("详情", "Details"))
                .font(.caption)
                .foregroundStyle(.secondary)
              Image(systemName: expanded ? "chevron.up" : "chevron.down")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
            }
          }
          .padding(.horizontal, NativeMetrics.rowPadH)
          .padding(.vertical, 11)
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)

        if expanded {
          VStack(alignment: .leading, spacing: 10) {
            Grid(alignment: .topLeading, horizontalSpacing: 14, verticalSpacing: 6) {
              detailRow(
                label: model.L("绑定地区", "Bound Region"),
                value: {
                  if let cc = item.boundCountryCode, !cc.isEmpty {
                    let tz = item.boundTimezone.map { "（\($0)）" } ?? ""
                    return "\(cc.uppercased())\(tz)"
                  }
                  return model.L("首次通过代理启动后自动绑定", "Bound automatically on first proxy launch")
                }()
              )
              detailRow(
                label: model.L("上次出口 IP", "Last Exit IP"),
                value: item.lastExitIP ?? "-"
              )
              detailRow(
                label: model.L("已装 Agent", "Installed"),
                value: item.installedAgents.isEmpty
                  ? model.L("尚未安装（首次启动自动安装）", "Not installed yet (auto-installed on first run)")
                  : item.installedAgents.joined(separator: ", ")
              )
              detailRow(
                label: model.L("关联项目", "Used By"),
                value: item.usedByWorkspaces.isEmpty
                  ? model.L("暂无项目绑定", "None")
                  : item.usedByWorkspaces.joined(separator: ", ")
              )
              detailRow(
                label: model.L("设备指纹", "Device ID"),
                value: [
                  item.machineIdPrefix.map { "ID \($0)…" },
                  item.guestMAC.map { "MAC \($0)" },
                ].compactMap { $0 }.joined(separator: " · ")
              )
              detailRow(
                label: model.L("本地目录", "Folder"),
                value: model.shortenPath(item.path)
              )
              if let nodes = model.proxyStatus?.nodes, !nodes.isEmpty {
                GridRow {
                  Text(model.L("专属线路", "Pinned Node"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(width: 78, alignment: .leading)
                  NativeDropdown(
                    selection: Binding(
                      get: { item.preferredProxyNode ?? "" },
                      set: { newNode in
                        model.updateProfileRoute(
                          name: item.name,
                          proxyNode: newNode.isEmpty ? nil : newNode,
                          landingProxy: item.preferredLandingProxy
                        )
                      }
                    ),
                    options: [
                      .init(value: "", title: model.L("跟随全局代理", "Follow Global Proxy"))
                    ] + nodes.map { .init(value: $0.name, title: "\($0.name) (\($0.type))") }
                  )
                  .frame(maxWidth: 260, alignment: .leading)
                }
              }
            }

            Divider()

            HStack(spacing: 8) {
              let isUpdatingAgents = model.updatingAgentProfiles.contains(item.name)
              Menu {
                if !item.installedAgents.isEmpty {
                  Button {
                    Task { await model.updateProfileAgents(profileName: item.name, agentId: nil) }
                  } label: {
                    Label(
                      model.L(
                        "更新全部已装 (\(item.installedAgents.joined(separator: ", ")))",
                        "Update All Installed (\(item.installedAgents.joined(separator: ", ")))"
                      ),
                      systemImage: "arrow.triangle.2.circlepath"
                    )
                  }
                  Divider()
                }
                ForEach(UIService.supportedUpdateAgentOrder, id: \.self) { agentId in
                  let desc = KnownAgentDescriptor.descriptor(for: agentId)
                  let installed = item.installedAgents.contains(agentId)
                  Button {
                    Task { await model.updateProfileAgents(profileName: item.name, agentId: agentId) }
                  } label: {
                    Text(
                      installed
                        ? model.L("更新 \(desc.name)", "Update \(desc.name)")
                        : model.L("安装 \(desc.name)", "Install \(desc.name)")
                    )
                  }
                }
              } label: {
                HStack(spacing: 5) {
                  if isUpdatingAgents {
                    ProgressView()
                      .controlSize(.mini)
                  } else {
                    Image(systemName: "arrow.down.circle")
                      .font(.system(size: 11, weight: .medium))
                  }
                  Text(isUpdatingAgents ? model.L("更新中…", "Updating…") : model.L("更新 Agent", "Update Agent"))
                    .font(.system(size: 12, weight: .medium))
                }
                .foregroundStyle(NativePalette.textPrimary)
                .padding(.horizontal, 10)
                .frame(height: NativeMetrics.controlHeight)
                .background(
                  NativePalette.surface,
                  in: RoundedRectangle(cornerRadius: NativeMetrics.controlRadius, style: .continuous)
                )
                .overlay(
                  RoundedRectangle(cornerRadius: NativeMetrics.controlRadius, style: .continuous)
                    .strokeBorder(NativePalette.border, lineWidth: 1)
                )
              }
              .menuStyle(.borderlessButton)
              .fixedSize()
              .disabled(isUpdatingAgents)

              Button {
                Task { await model.launchOAuthBrowser(profileName: item.name) }
              } label: {
                Label(model.L("同线路登录", "OAuth Browser"), systemImage: "safari")
              }
              .buttonStyle(NativeSecondaryButtonStyle())
              .disabled((model.proxyStatus?.nodes ?? []).isEmpty)

              Button {
                model.revealPath(item.path)
              } label: {
                Label(model.L("访达", "Finder"), systemImage: "folder")
              }
              .buttonStyle(NativeSecondaryButtonStyle())

              Button {
                model.resetProfileIdentity(name: item.name)
              } label: {
                Label(model.L("重置指纹", "Reset ID"), systemImage: "arrow.triangle.2.circlepath")
              }
              .buttonStyle(NativeSecondaryButtonStyle())

              Spacer()

              if item.name != "default" {
                Button(role: .destructive) {
                  onRequestDelete()
                } label: {
                  Label(model.L("删除方案", "Delete"), systemImage: "trash")
                }
                .buttonStyle(NativeDestructiveButtonStyle())
              }
            }
          }
          .padding(.horizontal, NativeMetrics.rowPadH)
          .padding(.vertical, 12)
          .background(.quaternary.opacity(0.28))
          .transition(.opacity)
        }
      }
    }

    private func detailRow(label: String, value: String) -> some View {
      GridRow {
        Text(label)
          .font(.caption)
          .foregroundStyle(.secondary)
          .frame(width: 78, alignment: .leading)
        Text(value.isEmpty ? "-" : value)
          .font(.caption.monospaced())
          .foregroundStyle(NativePalette.textPrimary)
          .textSelection(.enabled)
          .frame(maxWidth: .infinity, alignment: .leading)
      }
    }
  }

  // MARK: - 3. Unified Project Settings Hub

  struct ProjectSettingsHubView: View {
    @Bindable var model: NativeAppModel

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
      NativePageScaffold(
        title: model.L("项目设置", "Project Settings"),
        scopeBadge: model.activeWorkspaceName,
        scopeIsGlobal: false
      ) {
        if !(model.workspaces?.workspaces ?? []).isEmpty {
          NativeDropdown(
            selection: workspaceBinding,
            options: (model.workspaces?.workspaces ?? []).map {
              .init(value: $0.path, title: $0.name)
            },
            leadingIcon: "folder"
          )
          .frame(width: 190)
        }
      } content: {
        HStack {
          NativeSegmentedControl(
            selection: $model.projectSettingsTab,
            options: [
              .init(value: .files, title: model.L("文件", "Files")),
              .init(value: .persona, title: model.L("伪装", "Persona")),
              .init(value: .advanced, title: model.L("工具", "Tools")),
              .init(value: .json, title: "JSON"),
            ]
          )
          .fixedSize(horizontal: true, vertical: false)
          Spacer()
        }

        ZStack(alignment: .topLeading) {
          Group {
            switch model.projectSettingsTab {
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
          .frame(maxWidth: .infinity, alignment: .topLeading)
          .id(model.projectSettingsTab)
          .transition(.opacity)
        }
      }
    }
  }

  struct WorkspaceFilesSettingsPane: View {
    @Bindable var model: NativeAppModel
    @State private var excludesText = ""
    @State private var mountsText = ""
    @State private var envPairs: [EnvPair] = []
    @State private var showEnvSection = false
    @State private var isLoading = false
    @State private var autoSaveTask: Task<Void, Never>?

    private var currentSettings: ProjectSettings {
      model.project?.settings ?? ProjectSettings()
    }

    var body: some View {
      VStack(alignment: .leading, spacing: NativeMetrics.sectionSpacing) {
        NativeSection(model.L("目录与隔离", "Directories & Isolation")) {
          NativeSettingRow(model.L("隐藏目录", "Hidden Folders")) {
            TextField(".env, secrets", text: $excludesText)
              .textFieldStyle(.roundedBorder)
              .font(.callout.monospaced())
              .frame(width: NativeMetrics.controlWidth)
              .onSubmit { saveNow(showToast: true) }
              .onChange(of: excludesText) { _, _ in scheduleAutoSave() }
          }

          Divider()

          NativeSettingRow(model.L("额外开放目录", "Extra Shared Folders")) {
            TextField("~/.gitconfig, ~/docs", text: $mountsText)
              .textFieldStyle(.roundedBorder)
              .font(.callout.monospaced())
              .frame(width: NativeMetrics.controlWidth)
              .onSubmit { saveNow(showToast: true) }
              .onChange(of: mountsText) { _, _ in scheduleAutoSave() }
          }

          if !sensitiveMountWarnings.isEmpty {
            HStack(spacing: 8) {
              Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(NativePalette.warning)
                .font(.caption)
              Text(
                model.L(
                  "高风险路径：\(sensitiveMountWarnings.joined(separator: ", ")) 可能包含宿主机密钥。",
                  "Sensitive paths: \(sensitiveMountWarnings.joined(separator: ", ")) may expose credentials."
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

          NativeSettingRow(model.L("容器内路径", "Container Path")) {
            NativeDropdown(
              selection: mountSchemeBinding,
              options: [
                .init(value: "", title: model.L("默认 (/workspace)", "Default (/workspace)")),
                .init(value: "workspace", title: "/workspace"),
                .init(value: "host", title: model.L("宿主机原路径", "Host path")),
              ]
            )
            .frame(width: NativeMetrics.controlWidth)
          }
        }

        NativeSection {
          Button {
            withAnimation(.snappy(duration: 0.2)) { showEnvSection.toggle() }
          } label: {
            HStack(spacing: 8) {
              Text(model.L("自定义环境变量", "Environment Variables"))
                .font(.callout.weight(.medium))
                .foregroundStyle(NativePalette.textPrimary)
              if !envPairs.isEmpty {
                NativeBadge(text: "\(envPairs.count)", color: NativePalette.accent)
              }
              Spacer()
              Image(systemName: "chevron.down")
                .font(.caption.weight(.semibold))
                .foregroundStyle(NativePalette.textTertiary)
                .rotationEffect(.degrees(showEnvSection ? 180 : 0))
            }
            .padding(.horizontal, NativeMetrics.rowPadH)
            .padding(.vertical, 11)
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)

          if showEnvSection {
            if !envPairs.isEmpty {
              Divider()
              ForEach($envPairs) { $pair in
                if pair.id != envPairs.first?.id { Divider() }
                HStack(spacing: 8) {
                  TextField("KEY", text: $pair.key)
                    .textFieldStyle(.roundedBorder)
                    .font(.callout.monospaced())
                    .frame(width: 170)
                    .onSubmit { saveNow(showToast: true) }
                    .onChange(of: pair.key) { _, _ in scheduleAutoSave() }
                  Text("=").foregroundStyle(.secondary)
                  TextField("VALUE", text: $pair.val)
                    .textFieldStyle(.roundedBorder)
                    .font(.callout.monospaced())
                    .onSubmit { saveNow(showToast: true) }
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

            Divider()

            HStack {
              Button {
                envPairs.append(EnvPair(key: "", val: ""))
              } label: {
                Label(model.L("添加变量", "Add Variable"), systemImage: "plus")
              }
              .buttonStyle(NativeSecondaryButtonStyle())
              Spacer()
            }
            .padding(.horizontal, NativeMetrics.rowPadH)
            .padding(.vertical, 9)
          }
        }
      }
      .onAppear { loadFromModel() }
      .onChange(of: model.project?.workspacePath) { _, _ in loadFromModel() }
      .onDisappear { autoSaveTask?.cancel() }
    }

    private var sensitiveMountWarnings: [String] {
      let entries = parseCSV(mountsText) ?? []
      let home = FileManager.default.homeDirectoryForCurrentUser.path
      let riskySuffixes = [
        "/.ssh", "/.aws", "/.gnupg", "/.kube", "/.docker",
        "/Library/Keychains", "/Library/Cookies", "/.config/gh", "/.netrc", "/.npmrc",
      ]
      return entries.filter { raw in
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
      excludesText = (a?.excludes ?? []).joined(separator: ", ")
      mountsText = (a?.additionalMounts ?? []).joined(separator: ", ")
      let env = a?.environment ?? [:]
      envPairs = env.keys.sorted().map { EnvPair(key: $0, val: env[$0] ?? "") }
      if !envPairs.isEmpty { showEnvSection = true }
      DispatchQueue.main.async { isLoading = false }
    }

    private func parseCSV(_ raw: String) -> [String]? {
      let items = raw.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
      return items.isEmpty ? nil : items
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
      a.excludes = parseCSV(excludesText)
      a.additionalMounts = parseCSV(mountsText)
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

  // MARK: - 4. Workspace Persona & Network Override

  struct WorkspacePersonaSettingsPane: View {
    @Bindable var model: NativeAppModel
    @State private var hostname = ""
    @State private var timezone = ""
    @State private var locale = ""
    @State private var socks5Proxy = ""
    @State private var socks5Dns = ""
    @State private var telemetryMode = "minimal"
    @State private var strictRegionGuard = false
    @State private var captureLocalOTel = false
    @State private var showDeviceDetails = false
    @State private var isLoading = false
    @State private var autoSaveTask: Task<Void, Never>?

    private var currentSettings: ProjectSettings {
      model.project?.settings ?? ProjectSettings()
    }

    private var effectiveDefaultHostname: String {
      model.activeProfileIdentity?.defaultHostname ?? "dev"
    }

    private var deviceSummary: String {
      let proxyActive = model.proxyStatus?.enabled == true || !socks5Proxy.isEmpty
      let defaultHost = proxyActive ? effectiveDefaultHostname : "dev"
      let host = hostname.isEmpty ? defaultHost : hostname
      let tz = timezone.isEmpty ? model.L("自动时区", "Auto TZ") : timezone
      let loc = locale.isEmpty ? "en_US" : locale
      return "\(host) · \(tz) · \(loc)"
    }

    var body: some View {
      VStack(alignment: .leading, spacing: NativeMetrics.sectionSpacing) {
        let preflight = model.preflightWarnings
        if !preflight.isEmpty {
          VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(preflight.enumerated()), id: \.offset) { _, msg in
              HStack(alignment: .top, spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                  .foregroundStyle(NativePalette.warning)
                  .font(.system(size: 13))
                  .padding(.top, 1)
                Text(msg)
                  .font(.caption)
                  .foregroundStyle(NativePalette.textPrimary)
                Spacer()
              }
            }
          }
          .padding(.horizontal, 12)
          .padding(.vertical, 9)
          .background(NativePalette.warning.opacity(0.09), in: RoundedRectangle(cornerRadius: NativeMetrics.cardRadius, style: .continuous))
          .overlay(
            RoundedRectangle(cornerRadius: NativeMetrics.cardRadius, style: .continuous)
              .strokeBorder(NativePalette.warning.opacity(0.28), lineWidth: 1)
          )
        }

        NativeSection(
          model.L("账号与隐私保护", "Account & Privacy"),
          headerTrailing: {
            Button(model.L("管理方案", "Manage")) {
              withAnimation(.easeOut(duration: 0.14)) {
                model.route = .resources
              }
            }
            .buttonStyle(NativeSecondaryButtonStyle())
          }
        ) {
          NativeSettingRow(
            model.L("账号方案", "Profile"),
            subtitle: model.activeProfileIdentity?.boundCountryCode.map { cc in
              "\(cc) · \(model.activeProfileIdentity?.lastExitIP ?? "-")"
            }
          ) {
            HStack(spacing: 8) {
              if let cc = model.activeProfileIdentity?.boundCountryCode, !cc.isEmpty {
                let bad = ProxySidecar.unsupportedRegionCodes.contains(cc.uppercased())
                NativeBadge(text: cc.uppercased(), color: bad ? NativePalette.danger : NativePalette.success)
              }
              NativeDropdown(
                selection: Binding(
                  get: { model.activeProfileName },
                  set: { newProfile in
                    var s = currentSettings
                    var a = s.agent ?? ProjectSettings.AgentSettings()
                    a.profile = newProfile == "default" ? nil : newProfile
                    s.agent = a
                    model.saveProjectSettings(s)
                    model.refreshActiveProfileIdentity()
                  }
                ),
                options: profilePickerOptions,
                leadingIcon: "person.crop.circle"
              )
              .frame(width: 170)
            }
          }

          Divider()

          NativeSettingRow(model.L("屏蔽上报", "Telemetry")) {
            NativeDropdown(
              selection: Binding(
                get: { telemetryMode },
                set: { newValue in
                  telemetryMode = newValue
                  saveNow(showToast: false)
                }
              ),
              options: [
                .init(value: "minimal", title: model.L("仅关遥测（推荐）", "Minimal (Recommended)")),
                .init(value: "silent", title: model.L("全静默模式", "Silent (All Off)")),
                .init(value: "default", title: model.L("保持默认", "Default")),
              ]
            )
            .frame(width: NativeMetrics.controlWidth)
          }

          Divider()

          NativeSettingRow(model.L("异常地区阻止启动", "Strict Region Guard")) {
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
        }

        NativeSection {
          HStack(spacing: 10) {
            Button {
              withAnimation(.snappy(duration: 0.2)) { showDeviceDetails.toggle() }
            } label: {
              HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                  Text(model.L("机器名、时区与指纹", "Hostname, Timezone & Identity"))
                    .font(.callout.weight(.medium))
                    .foregroundStyle(NativePalette.textPrimary)
                  Text(deviceSummary)
                    .font(.caption.monospaced())
                    .foregroundStyle(NativePalette.textSecondary)
                    .lineLimit(1)
                }
                Spacer()
                Image(systemName: "chevron.down")
                  .font(.caption.weight(.semibold))
                  .foregroundStyle(NativePalette.textTertiary)
                  .rotationEffect(.degrees(showDeviceDetails ? 180 : 0))
              }
              .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button {
              Task { await autoMatchFromRoute() }
            } label: {
              if model.isDetectingPersona {
                ProgressView().controlSize(.small)
              } else {
                Text(model.L("按线路匹配", "Match Route"))
              }
            }
            .buttonStyle(NativeSecondaryButtonStyle())
            .disabled(model.isDetectingPersona)
          }
          .padding(.horizontal, NativeMetrics.rowPadH)
          .padding(.vertical, 10)

          if showDeviceDetails {
            Divider()

            NativeSettingRow(model.L("电脑名称", "Hostname")) {
              HStack(spacing: 6) {
                TextField(effectiveDefaultHostname, text: $hostname)
                  .textFieldStyle(.roundedBorder)
                  .font(.callout.monospaced())
                  .frame(width: NativeMetrics.controlWidth - 34)
                  .onSubmit { saveNow(showToast: true) }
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

            NativeSettingRow(model.L("时区", "Timezone")) {
              TextField("America/Los_Angeles", text: $timezone)
                .textFieldStyle(.roundedBorder)
                .font(.callout.monospaced())
                .frame(width: NativeMetrics.controlWidth)
                .onSubmit { saveNow(showToast: true) }
                .onChange(of: timezone) { _, _ in scheduleAutoSave() }
            }

            Divider()

            NativeSettingRow(model.L("系统语言", "Language")) {
              TextField("en_US.UTF-8", text: $locale)
                .textFieldStyle(.roundedBorder)
                .font(.callout.monospaced())
                .frame(width: NativeMetrics.controlWidth)
                .onSubmit { saveNow(showToast: true) }
                .onChange(of: locale) { _, _ in scheduleAutoSave() }
            }

            if let pid = model.activeProfileIdentity {
              Divider()
              NativeSettingRow(
                "Machine ID / MAC",
                subtitle: "\(String(pid.machineId.prefix(16)))… · \(pid.guestMACString)"
              ) {
                Button(model.L("重置指纹", "Reset")) {
                  model.resetActiveProfileIdentity()
                }
                .buttonStyle(NativeSecondaryButtonStyle())
              }
            }

            Divider()

            NativeSettingRow(model.L("独立 SOCKS5", "Custom SOCKS5")) {
              TextField("socks5://127.0.0.1:1080", text: $socks5Proxy)
                .textFieldStyle(.roundedBorder)
                .font(.callout.monospaced())
                .frame(width: NativeMetrics.controlWidth)
                .onSubmit { saveNow(showToast: true) }
                .onChange(of: socks5Proxy) { _, _ in scheduleAutoSave() }
            }

            if !socks5Proxy.isEmpty {
              Divider()
              NativeSettingRow("SOCKS5 DNS") {
                TextField("1.1.1.1:53", text: $socks5Dns)
                  .textFieldStyle(.roundedBorder)
                  .font(.callout.monospaced())
                  .frame(width: NativeMetrics.controlWidth)
                  .onSubmit { saveNow(showToast: true) }
                  .onChange(of: socks5Dns) { _, _ in scheduleAutoSave() }
              }
            }

            Divider()

            NativeSettingRow(model.L("本地 OTel 遥测捕获", "Capture Local OTel")) {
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
        }
      }
      .onAppear { loadFromModel() }
      .onChange(of: model.project?.workspacePath) { _, _ in loadFromModel() }
      .onDisappear { autoSaveTask?.cancel() }
    }

    private var profilePickerOptions: [NativeDropdown<String>.Option] {
      var names = Set<String>(["default", model.activeProfileName])
      for p in model.profiles?.profiles ?? [] {
        names.insert(p.name)
      }
      let sorted = names.sorted { lhs, rhs in
        if lhs == "default" { return true }
        if rhs == "default" { return false }
        return lhs < rhs
      }
      return sorted.map { name in
        let cc = model.profiles?.profiles.first(where: { $0.name == name })?.boundCountryCode
        let suffix = cc.map { " (\($0.uppercased()))" } ?? ""
        return .init(value: name, title: "\(name)\(suffix)")
      }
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

  // MARK: - 5. Workspace MCP & Advanced

  struct WorkspaceAdvancedSettingsPane: View {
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

    /// Bridged commands not covered by any currently enabled preset.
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
      case .once: return (model.L("仅本次", "Once"), .secondary)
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
      if parseCSV(defaultArgs) != nil || parseCSV(additionalArgs) != nil { n += 1 }
      if trimmed(bootstrap) != nil || respectEntrypoint || acpBridge || trimmed(dockerRuntime) != nil { n += 1 }
      return n
    }

    var body: some View {
      VStack(alignment: .leading, spacing: NativeMetrics.sectionSpacing) {
        NativeSection(model.L("调用 Mac 本机工具", "Host Mac Tools")) {
          HStack(spacing: 12) {
            Image(systemName: "hand.raised.app")
              .font(.system(size: 13.5, weight: .medium))
              .foregroundStyle(NativePalette.accent)
              .frame(width: 24, height: 24)
              .background(NativePalette.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 6, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
              Text(model.L("允许 Agent 按需申请本机命令", "Allow Agent to Request Host Commands"))
                .font(.body.weight(.medium))
              Text(
                model.L(
                  "沙箱内可通过 host-exec 申请本机工具，经你弹窗同意后自动补全并立即生效",
                  "Agents can request host tools via host-exec; approved commands take effect immediately"
                )
              )
              .font(.caption)
              .foregroundStyle(NativePalette.textSecondary)
            }

            Spacer(minLength: 8)

            Toggle(
              "",
              isOn: Binding(
                get: { allowHostCommandRequests },
                set: {
                  allowHostCommandRequests = $0
                  persistHostBinaries(
                    toast: $0
                      ? model.L("已允许 Agent 按需申请本机命令", "Enabled on-demand host tool requests")
                      : model.L("已关闭 Agent 按需申请", "Disabled on-demand host tool requests")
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
            NativeSettingRow(model.L("新命令审批策略", "Request Approval Policy")) {
              Picker(
                "",
                selection: Binding(
                  get: { hostApprovalPolicy },
                  set: {
                    hostApprovalPolicy = $0
                    persistHostBinaries(
                      toast: model.L("已更新本机命令审批策略", "Updated host command approval policy")
                    )
                  }
                )
              ) {
                Text(model.L("每次弹窗询问", "Ask every time")).tag("ask")
                Text(model.L("自动本会话允许", "Auto-allow for session")).tag("session")
                Text(model.L("自动永久允许", "Auto-allow permanently")).tag("always")
                Text(model.L("自动仅本次允许", "Auto-allow once")).tag("once")
                Text(model.L("自动拒绝", "Auto-deny")).tag("deny")
              }
              .labelsHidden()
              .frame(width: 170)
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
                .background(NativePalette.surfaceSubtle, in: RoundedRectangle(cornerRadius: 6, style: .continuous))

              HStack(spacing: 6) {
                Text(model.L(preset.nameZh, preset.nameEn))
                  .font(.body.weight(.medium))
                if preset.installed {
                  NativeBadge(text: preset.toolNames.joined(separator: " · "), color: .secondary)
                } else {
                  NativeBadge(text: model.L("未安装", "Not Installed"), color: .secondary)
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
                Text(model.L("自定义与已授权命令", "Custom & Approved Commands"))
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
                    .background(NativePalette.surfaceSubtle, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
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
                TextField(model.L("命令名（如 docker）", "Cmd (e.g. docker)"), text: $newContainerCmd)
                  .textFieldStyle(.roundedBorder)
                  .font(.callout.monospaced())
                  .frame(width: 150)
                  .onChange(of: newContainerCmd) { _, newValue in
                    autoResolveHostPath(for: newValue)
                  }
                TextField(model.L("宿主机可执行路径（自动匹配）", "Host executable path (auto-detected)"), text: $newHostCmd)
                  .textFieldStyle(.roundedBorder)
                  .font(.callout.monospaced())
              }
              HStack(spacing: 8) {
                TextField(model.L("可选前置参数（空格分隔）", "Optional fixed args"), text: $newHostArgs)
                  .textFieldStyle(.roundedBorder)
                  .font(.callout.monospaced())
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
            .background(NativePalette.surfaceSubtle.opacity(0.6))
          } else {
            HStack {
              Button {
                showCustomHostBinary = true
              } label: {
                Label(model.L("添加自定义命令", "Add Custom Command"), systemImage: "plus")
              }
              .buttonStyle(NativeSecondaryButtonStyle())
              Spacer()
            }
            .padding(.horizontal, NativeMetrics.rowPadH)
            .padding(.vertical, 9)
          }
        }

        NativeSection(model.L("Agent 申请记录", "Agent Request History")) {
          if workspaceApprovalHistory.isEmpty {
            HStack(spacing: 8) {
              Image(systemName: "clock")
                .font(.caption)
                .foregroundStyle(NativePalette.textTertiary)
              Text(
                model.L(
                  "暂无申请记录。沙箱内 Agent 通过 host-exec 申请的命令及审批结果会显示在这里。",
                  "No requests yet. Host commands requested by agents via host-exec will appear here."
                )
              )
              .font(.caption)
              .foregroundStyle(NativePalette.textSecondary)
              Spacer()
            }
            .padding(.horizontal, NativeMetrics.rowPadH)
            .padding(.vertical, 11)
          } else {
            HStack {
              Text(model.L("最近 \(workspaceApprovalHistory.count) 条", "Recent \(workspaceApprovalHistory.count)"))
                .font(.caption)
                .foregroundStyle(NativePalette.textSecondary)
              Spacer()
              Button(model.L("清空记录", "Clear")) {
                model.clearBridgeApprovalHistory(workspacePath: model.project?.workspacePath)
              }
              .buttonStyle(.plain)
              .font(.caption)
              .foregroundStyle(NativePalette.textTertiary)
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
                  .buttonStyle(NativeSecondaryButtonStyle())
                  .controlSize(.small)
                }
              }
              .padding(.horizontal, NativeMetrics.rowPadH)
              .padding(.vertical, 8)
            }
          }
        }

        NativeSection {
          Button {
            withAnimation(.snappy(duration: 0.2)) { showAdvanced.toggle() }
          } label: {
            HStack(spacing: 8) {
              Text(model.L("更多高级选项", "More Advanced Options"))
                .font(.callout.weight(.medium))
                .foregroundStyle(NativePalette.textPrimary)
              if advancedActiveCount > 0 {
                NativeBadge(text: "\(advancedActiveCount)", color: NativePalette.accent)
              }
              Spacer()
              Image(systemName: "chevron.down")
                .font(.caption.weight(.semibold))
                .foregroundStyle(NativePalette.textTertiary)
                .rotationEffect(.degrees(showAdvanced ? 180 : 0))
            }
            .padding(.horizontal, NativeMetrics.rowPadH)
            .padding(.vertical, 11)
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)

          if showAdvanced {
            Divider()

            NativeSettingRow(model.L("本机 MCP 地址", "Local MCP URL")) {
              TextField("http://127.0.0.1:3425", text: $mcpUpstream)
                .textFieldStyle(.roundedBorder)
                .font(.callout.monospaced())
                .frame(width: NativeMetrics.controlWidth)
                .onSubmit { saveNow(showToast: true) }
                .onChange(of: mcpUpstream) { _, _ in scheduleAutoSave() }
            }

            if !mcpUpstream.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
              Divider()
              NativeSettingRow(model.L("MCP 容器端口 / 别名", "MCP Port / Alias")) {
                HStack(spacing: 8) {
                  TextField("3426", text: $mcpPort)
                    .textFieldStyle(.roundedBorder)
                    .font(.callout.monospaced())
                    .frame(width: 84)
                    .onSubmit { saveNow(showToast: true) }
                    .onChange(of: mcpPort) { _, _ in scheduleAutoSave() }
                  TextField("dev-host", text: $mcpAlias)
                    .textFieldStyle(.roundedBorder)
                    .font(.callout.monospaced())
                    .frame(width: NativeMetrics.controlWidth - 92)
                    .onSubmit { saveNow(showToast: true) }
                    .onChange(of: mcpAlias) { _, _ in scheduleAutoSave() }
                }
              }
            }

            Divider()

            NativeSettingRow(model.L("默认启动参数", "Default Args")) {
              TextField("--model, opus", text: $defaultArgs)
                .textFieldStyle(.roundedBorder)
                .font(.callout.monospaced())
                .frame(width: NativeMetrics.controlWidth)
                .onSubmit { saveNow(showToast: true) }
                .onChange(of: defaultArgs) { _, _ in scheduleAutoSave() }
            }

            Divider()

            NativeSettingRow(model.L("附加启动参数", "Extra Args")) {
              TextField("--verbose", text: $additionalArgs)
                .textFieldStyle(.roundedBorder)
                .font(.callout.monospaced())
                .frame(width: NativeMetrics.controlWidth)
                .onSubmit { saveNow(showToast: true) }
                .onChange(of: additionalArgs) { _, _ in scheduleAutoSave() }
            }

            Divider()

            NativeSettingRow(model.L("初始化脚本", "Bootstrap Script")) {
              TextField(".agentc/bootstrap.sh", text: $bootstrap)
                .textFieldStyle(.roundedBorder)
                .font(.callout.monospaced())
                .frame(width: NativeMetrics.controlWidth)
                .onSubmit { saveNow(showToast: true) }
                .onChange(of: bootstrap) { _, _ in scheduleAutoSave() }
            }

            Divider()

            NativeSettingRow(model.L("保留镜像 ENTRYPOINT", "Respect Image Entrypoint")) {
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

            NativeSettingRow(model.L("ACP 标准流桥接", "ACP Stdio Bridge")) {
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
              TextField("runsc", text: $dockerRuntime)
                .textFieldStyle(.roundedBorder)
                .font(.callout.monospaced())
                .frame(width: NativeMetrics.controlWidthSmall)
                .onSubmit { saveNow(showToast: true) }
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
      defaultArgs = (a?.defaultArguments ?? []).joined(separator: ", ")
      additionalArgs = (a?.additionalArguments ?? []).joined(separator: ", ")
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

    private func parseCSV(_ raw: String) -> [String]? {
      let items = raw.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
      return items.isEmpty ? nil : items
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
      model.saveProjectSettings(s, toastMessage: showToast ? model.L("已保存", "Saved") : nil)
    }
  }

  // MARK: - 6. Raw JSON

  struct WorkspaceJSONSettingsPane: View {
    @Bindable var model: NativeAppModel

    var body: some View {
      VStack(alignment: .leading, spacing: NativeMetrics.sectionSpacing) {
        HStack {
          Text(model.shortenPath(model.project?.settingsPath ?? ".agentc/settings.json"))
            .font(.caption.monospaced())
            .foregroundStyle(.secondary)
          Spacer()
          Button {
            model.copyText(model.project?.rawJSON ?? "{}", toastMessage: model.L("已复制 JSON", "Copied JSON"))
          } label: {
            Label(model.L("复制 JSON", "Copy JSON"), systemImage: "doc.on.doc")
          }
          .buttonStyle(NativeSecondaryButtonStyle())
        }

        NativeSection {
          Text(model.project?.rawJSON ?? "{}")
            .font(.callout.monospaced())
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(NativeMetrics.rowPadH)
        }
      }
    }
  }
#endif
