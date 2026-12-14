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
        scopeIsGlobal: true,
        subtitle: model.L("所有虚拟机共用的代理出口，不影响本机上网。", "Shared proxy exit for all VMs without changing Mac routing.")
      ) {
        NativeSection {
          NativeSettingRow(
            model.L("开启代理", "Enable Proxy"),
            subtitle: model.L("让所有虚拟机走代理上网，不影响本机。", "Route all VM traffic through proxy without affecting your Mac.")
          ) {
            Toggle("", isOn: Binding(
              get: { proxy.enabled },
              set: { model.updateProxy(enabled: $0) }
            ))
            .labelsHidden()
            .toggleStyle(.switch)
          }
        }

        if proxy.enabled {
          NativeSection(model.L("代理线路", "Proxy Route")) {
            VStack(alignment: .leading, spacing: 8) {
              VStack(alignment: .leading, spacing: 2) {
                Text(model.L("导入节点", "Import Nodes"))
                  .font(.body.weight(.medium))
                Text(model.L("粘贴节点链接、订阅地址，或直接选择 Clash YAML 文件。", "Paste share links, subscription URLs, or pick a Clash YAML file."))
                  .font(.caption)
                  .foregroundStyle(.secondary)
              }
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

            NativeSettingRow(
              model.L("主节点", "Primary Node"),
              subtitle: model.L("虚拟机连接外网使用的节点。", "Node used for VM outbound traffic.")
            ) {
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

            NativeSettingRow(
              model.L("落地节点（可选）", "Landing Node (Optional)"),
              subtitle: model.L("再加一层住宅/ISP 节点，隐藏机房 IP。", "Optional second-hop residential/ISP node.")
            ) {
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
              subtitle: {
                if let tz = proxy.cachedRouteTimezone {
                  let loc = proxy.cachedRouteLocation.map { " (\($0))" } ?? ""
                  return model.L(
                    "已缓存当前线路时区：\(tz)\(loc)。未手动指定工作区时区时自动生效。",
                    "Cached route timezone: \(tz)\(loc). Applied when workspace timezone is unset."
                  )
                }
                return model.L(
                  "启动虚拟机时自动按当前节点出口地区同步容器时区，避免 IP 与时区错位。",
                  "Automatically align guest TZ to exit IP location on launch."
                )
              }()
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
                } else {
                  Text(model.L("一键检测出口 IP 类型（住宅/机房）、双出口一致性、地区合规与 api.anthropic.com 延迟。", "Check IP type (residential vs datacenter), Cloudflare exit parity, region compliance, and api.anthropic.com latency."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
              }
              .frame(maxWidth: .infinity, alignment: .leading)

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
        scopeIsGlobal: true,
        subtitle: model.L("管理隔离方案、预设脚本和本地镜像。", "Manage Profiles, preset scripts, and cached images.")
      ) {
        NativeSection(
          model.L("账号方案", "Profiles"),
          footer: model.L("每个方案独立保存登录状态、聊天记录和设备指纹；换号时新建方案或重置指纹即可避免关联。", "Each profile isolates logins, chat history, and device identity. Create a new profile or reset identity when switching accounts."),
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
              Text(model.L("独立保存登录态、历史对话和设备指纹，避免多账号关联。", "Isolates logins, chat history, and device identity for another account."))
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
          footer: model.L("系统底层引导镜像已自动隐藏防误删。未被引用的旧镜像可放心清理释放空间。", "System boot images are hidden to prevent accidental deletion. Unused images can be pruned safely."),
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
            NativeEmptyCardRow(text: model.L("暂无本地托管镜像", "No cached images"))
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

        NativeSection(model.L("自动安装脚本", "Install Scripts")) {
          HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
              HStack(spacing: 6) {
                Circle()
                  .fill(model.configs?.isCloned == true ? Color.green : Color.orange)
                  .frame(width: 7, height: 7)
                Text(model.L("内置 Agent 安装脚本", "Built-in Agent Scripts"))
                  .font(.body.weight(.medium))
              }
              Text("Claude · Codex · Antigravity · Copilot")
                .font(.caption)
                .foregroundStyle(.secondary)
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
            }

            Divider()

            HStack(spacing: 8) {
              Button {
                model.revealPath(item.path)
              } label: {
                Label(model.L("在访达中打开", "Reveal in Finder"), systemImage: "folder")
              }
              .buttonStyle(NativeSecondaryButtonStyle())

              Button {
                model.resetProfileIdentity(name: item.name)
              } label: {
                Label(model.L("换号重置指纹", "Reset Device ID"), systemImage: "arrow.triangle.2.circlepath")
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
        scopeIsGlobal: false,
        subtitle: model.L("更改自动保存，下次启动虚拟机时生效。", "Changes auto-save and apply on next launch.")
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
          NativeSettingRow(
            model.L("隐藏目录", "Hidden Folders"),
            subtitle: model.L("对 Agent 完全不可见，逗号分隔", "Hidden from agent, comma-separated")
          ) {
            TextField(".env, secrets", text: $excludesText)
              .textFieldStyle(.roundedBorder)
              .font(.callout.monospaced())
              .frame(width: NativeMetrics.controlWidth)
              .onSubmit { saveNow(showToast: true) }
              .onChange(of: excludesText) { _, _ in scheduleAutoSave() }
          }

          Divider()

          NativeSettingRow(
            model.L("额外开放目录", "Extra Shared Folders"),
            subtitle: model.L("共享本机其他路径给容器，逗号分隔", "Share extra host paths, comma-separated")
          ) {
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

          NativeSettingRow(
            model.L("容器内路径", "Container Path"),
            subtitle: model.L("默认 /workspace，隐藏本机用户名", "Default /workspace hides host username")
          ) {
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
    @State private var showDeviceDetails = false
    @State private var isLoading = false
    @State private var autoSaveTask: Task<Void, Never>?

    private var currentSettings: ProjectSettings {
      model.project?.settings ?? ProjectSettings()
    }

    private var deviceSummary: String {
      let host = hostname.isEmpty ? "dev" : hostname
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
              model.L("绑定地区 \(cc) · \(model.activeProfileIdentity?.lastExitIP ?? "-")", "Bound \(cc) · \(model.activeProfileIdentity?.lastExitIP ?? "-")")
            } ?? model.L("独立保存登录态、记录与设备指纹", "Isolates logins, history & device ID")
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

          NativeSettingRow(
            model.L("屏蔽上报", "Telemetry"),
            subtitle: model.L("拦截遥测埋点，默认保留更新", "Blocks telemetry, keeps updates")
          ) {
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

          NativeSettingRow(
            model.L("异常地区阻止启动", "Strict Region Guard"),
            subtitle: model.L("出口不支持（CN/HK/MO）或跨区时拦住启动", "Blocks launch on unsupported or mismatched exit")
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
        }

        NativeSection {
          HStack(spacing: 10) {
            Button {
              withAnimation(.snappy(duration: 0.2)) { showDeviceDetails.toggle() }
            } label: {
              HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                  Text(model.L("设备指纹与地区覆盖", "Device Identity & Overrides"))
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
                TextField("dev", text: $hostname)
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

            NativeSettingRow(
              model.L("独立 SOCKS5", "Custom SOCKS5"),
              subtitle: model.L("仅关闭全局代理时生效", "Used when Global Proxy is off")
            ) {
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
    @State private var showCustomHostBinary = false
    @State private var newContainerCmd = ""
    @State private var newHostCmd = ""
    @State private var newHostArgs = ""
    @State private var isLoading = false
    @State private var autoSaveTask: Task<Void, Never>?

    private var currentSettings: ProjectSettings {
      model.project?.settings ?? ProjectSettings()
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
        NativeSection(
          model.L("本机开发工具桥接", "Host Developer Tools"),
          footer: model.L("按需把 Mac 上的调试/构建命令开放给容器，其余文件保持隔离。", "Expose selected Mac CLI tools into the VM while keeping other files isolated.")
        ) {
          ForEach(Array(hostPresets.enumerated()), id: \.element.id) { idx, preset in
            if idx > 0 { Divider() }
            let enabled = isPresetEnabled(preset)
            HStack(spacing: 12) {
              Image(systemName: preset.icon)
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(preset.installed ? NativePalette.textPrimary : NativePalette.textTertiary)
                .frame(width: 24, height: 24)
                .background(NativePalette.surfaceSubtle, in: RoundedRectangle(cornerRadius: 6, style: .continuous))

              VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                  Text(model.L(preset.nameZh, preset.nameEn))
                    .font(.body.weight(.medium))
                  if preset.installed {
                    NativeBadge(text: preset.toolNames.joined(separator: " · "), color: .secondary)
                  } else {
                    NativeBadge(text: model.L("未安装", "Not Installed"), color: .secondary)
                  }
                }
                Text(model.L(preset.subtitleZh, preset.subtitleEn))
                  .font(.caption)
                  .foregroundStyle(NativePalette.textSecondary)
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

          if !hostBinaries.isEmpty {
            Divider()
            HStack(spacing: 6) {
              ForEach(hostBinaries, id: \.containerPath) { item in
                HStack(spacing: 4) {
                  Text(URL(fileURLWithPath: item.containerPath).lastPathComponent)
                    .font(.caption.monospaced().weight(.medium))
                  Button {
                    removeHostBinary(containerPath: item.containerPath)
                  } label: {
                    Image(systemName: "xmark")
                      .font(.system(size: 8.5, weight: .bold))
                      .foregroundStyle(NativePalette.textTertiary)
                  }
                  .buttonStyle(.plain)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(NativePalette.surfaceSubtle, in: Capsule())
              }
              Spacer()
            }
            .padding(.horizontal, NativeMetrics.rowPadH)
            .padding(.vertical, 8)
          }

          Divider()

          if showCustomHostBinary {
            VStack(alignment: .leading, spacing: 8) {
              HStack(spacing: 8) {
                TextField(model.L("命令名（如 hdc）", "Cmd (e.g. hdc)"), text: $newContainerCmd)
                  .textFieldStyle(.roundedBorder)
                  .font(.callout.monospaced())
                  .frame(width: 150)
                TextField(model.L("宿主机可执行路径", "Host executable path"), text: $newHostCmd)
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

        NativeSection {
          Button {
            withAnimation(.snappy(duration: 0.2)) { showAdvanced.toggle() }
          } label: {
            HStack(spacing: 8) {
              Text(model.L("高级选项（MCP 桥接、启动参数、专家设置）", "Advanced (MCP Bridge, Args, Expert)"))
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
      .onAppear { loadFromModel() }
      .onChange(of: model.project?.workspacePath) { _, _ in loadFromModel() }
      .onDisappear { autoSaveTask?.cancel() }
    }

    private func loadFromModel() {
      autoSaveTask?.cancel()
      isLoading = true
      let a = currentSettings.agent
      hostPresets = HostBinaryPresetCatalog.discover()
      hostBinaries = a?.hostBinaries ?? []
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

    private func addCustomHostBinary() {
      guard let rawGuest = trimmed(newContainerCmd), let rawHost = trimmed(newHostCmd) else { return }
      let containerPath = rawGuest.hasPrefix("/") ? rawGuest : "/usr/local/bin/\(rawGuest)"
      let args = trimmed(newHostArgs)?.split(separator: " ").map(String.init)
      let mapping = HostBinaryMapping(
        containerPath: containerPath,
        hostCommand: rawHost,
        arguments: (args?.isEmpty == false) ? args : nil,
        forwardArguments: true
      )
      var next = hostBinaries.filter { $0.containerPath != containerPath }
      next.append(mapping)
      hostBinaries = next
      newContainerCmd = ""
      newHostCmd = ""
      newHostArgs = ""
      showCustomHostBinary = false
      persistHostBinaries(toast: model.L("已添加 \(URL(fileURLWithPath: containerPath).lastPathComponent)", "Added \(containerPath)"))
    }

    private func persistHostBinaries(toast: String) {
      var s = currentSettings
      var a = s.agent ?? ProjectSettings.AgentSettings()
      a.hostBinaries = hostBinaries.isEmpty ? nil : hostBinaries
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
