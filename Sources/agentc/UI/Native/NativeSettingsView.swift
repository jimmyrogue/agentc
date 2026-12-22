#if os(macOS) && canImport(SwiftUI) && canImport(AppKit)
  import AgentIsolation
  import SwiftUI

  struct GlobalProxySettingsPane: View {
    @Bindable var model: NativeAppModel

    private var proxy: VMProxyStatusResponse? {
      model.proxyStatus
    }

    private var hasNodes: Bool {
      !(proxy?.nodes.isEmpty ?? true)
    }

    var body: some View {
      ZStack(alignment: .top) {
        NativePalette.canvas
          .ignoresSafeArea()

        ScrollView(.vertical) {
          VStack(alignment: .leading, spacing: NativeMetrics.sectionSpacing) {
            HStack(alignment: .center, spacing: 10) {
              Text(model.L("防封网络", "Network Shield"))
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(NativePalette.textPrimary)

              Spacer(minLength: 8)

              HStack(spacing: 10) {
                Button {
                  Task { await model.testProxy() }
                } label: {
                  if model.isTestingProxy {
                    HStack(spacing: 5) {
                      ProgressView().controlSize(.mini)
                      Text(model.L("测速中", "Testing"))
                    }
                  } else {
                    Text(model.L("测速", "Test"))
                  }
                }
                .buttonStyle(NativeSecondaryButtonStyle())
                .disabled(model.isTestingProxy || !hasNodes)

                Toggle(
                  "",
                  isOn: Binding(
                    get: { proxy?.enabled ?? false },
                    set: { model.updateProxy(enabled: $0) }
                  )
                )
                .labelsHidden()
                .toggleStyle(.switch)
                .tint(NativePalette.success)
                .disabled(!hasNodes)
              }
            }
            .frame(height: 54)

            GlobalProxySettingsBlock(model: model)
          }
          .padding(.horizontal, NativeMetrics.pagePadding)
          .padding(.bottom, NativeMetrics.pagePadding)
          .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        }
        .scrollContentBackground(.hidden)
        .clipped()
      }
    }
  }

  private struct CountryRegionBucket: Identifiable {
    let code: String
    let displayName: String
    let nodes: [VMProxyNodeSummary]
    let isUnsupportedRegion: Bool
    var id: String { code }
  }

  private struct CountryRegionTile: View {
    @Bindable var model: NativeAppModel
    let bucket: CountryRegionBucket
    let activeNodeName: String
    let isProxyEnabled: Bool
    let onSelectNode: (String) -> Void

    @State private var hovered = false

    private var isBucketActive: Bool {
      isProxyEnabled && bucket.nodes.contains(where: { $0.name == activeNodeName })
    }

    private var isBucketMatchedWhenOff: Bool {
      !isProxyEnabled && bucket.nodes.contains(where: { $0.name == activeNodeName })
    }

    private var representativeNode: String {
      if bucket.nodes.contains(where: { $0.name == activeNodeName }) {
        return activeNodeName
      }
      return bucket.nodes.first?.name ?? ""
    }

    private var codeDisplay: String {
      bucket.code == "OTHER" ? "EXT" : bucket.code
    }

    private var borderStroke: Color {
      if isBucketActive {
        return bucket.isUnsupportedRegion ? NativePalette.warning : NativePalette.textPrimary
      }
      if isBucketMatchedWhenOff {
        return NativePalette.borderStrong
      }
      return hovered ? NativePalette.borderStrong : NativePalette.border
    }

    var body: some View {
      VStack(alignment: .leading, spacing: 4) {
        Button {
          guard !representativeNode.isEmpty else { return }
          onSelectNode(representativeNode)
        } label: {
          VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .center, spacing: 6) {
              Text(codeDisplay)
                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                .foregroundStyle(NativePalette.textPrimary)

              Spacer(minLength: 4)

              if isBucketActive {
                NativeStatusDot(
                  color: bucket.isUnsupportedRegion ? NativePalette.warning : NativePalette.success,
                  size: 6
                )
              } else {
                Text("\(bucket.nodes.count)")
                  .font(.system(size: 11, design: .monospaced))
                  .foregroundStyle(NativePalette.textTertiary)
              }
            }

            Text(bucket.displayName)
              .font(.system(size: 13, weight: .semibold))
              .foregroundStyle(NativePalette.textPrimary)
              .lineLimit(1)

            if isBucketActive || isBucketMatchedWhenOff {
              Text(activeNodeName)
                .font(.system(size: 11))
                .foregroundStyle(
                  bucket.isUnsupportedRegion
                    ? NativePalette.warning
                    : (isBucketActive ? NativePalette.textSecondary : NativePalette.textTertiary)
                )
                .lineLimit(1)
                .truncationMode(.tail)
            }
          }
          .frame(maxWidth: .infinity, alignment: .leading)
          .contentShape(Rectangle())
        }
        .buttonStyle(NativeScalePressButtonStyle(scale: 0.985))
        .focusEffectDisabled()

        Spacer(minLength: 4)

        HStack(alignment: .center) {
          if isBucketActive && bucket.nodes.count > 1 {
            NativeMenuButton(
              compact: true,
              borderlessAtRest: true,
              dialogTitle: model.L("\(bucket.displayName) · 切换节点", "\(bucket.displayName) · Switch Node"),
              entries: buildCountryNodeEntries
            ) {
              HStack(spacing: 4) {
                Text(model.L("切换节点", "Switch Node"))
                  .font(.system(size: 11, weight: .medium))
                  .foregroundStyle(NativePalette.textSecondary)
                PhosphorIcon(.caretDown, size: 9)
                  .foregroundStyle(NativePalette.textTertiary)
              }
            }
            .padding(.leading, -7)
          } else {
            Text(
              bucket.isUnsupportedRegion
                ? model.L("受限 · \(bucket.nodes.count) 节点", "Restricted · \(bucket.nodes.count)")
                : model.L("\(bucket.nodes.count) 个节点", "\(bucket.nodes.count) node(s)")
            )
            .font(.system(size: 11))
            .foregroundStyle(bucket.isUnsupportedRegion ? NativePalette.warning : NativePalette.textTertiary)
            .lineLimit(1)
            .frame(height: 26, alignment: .leading)
          }
          Spacer(minLength: 0)
        }
      }
      .padding(.horizontal, 12)
      .padding(.vertical, 11)
      .frame(maxWidth: .infinity, minHeight: 102, maxHeight: 102, alignment: .topLeading)
      .background(
        hovered && !isBucketActive ? NativePalette.surfaceSubtle : NativePalette.surface,
        in: RoundedRectangle(cornerRadius: NativeMetrics.cardRadius)
      )
      .overlay(
        RoundedRectangle(cornerRadius: NativeMetrics.cardRadius)
          .strokeBorder(borderStroke, lineWidth: 1)
      )
      .animation(NativeMotion.hover, value: hovered)
      .onHover { hovered = $0 }
    }

    @MainActor
    private func buildCountryNodeEntries() -> [NativeMenuEntry] {
      var list: [NativeMenuEntry] = [
        .header("\(codeDisplay) \(bucket.displayName)")
      ]
      for node in bucket.nodes {
        list.append(
          .item(
            "\(node.name) (\(node.type))",
            checked: node.name == activeNodeName
          ) {
            onSelectNode(node.name)
          }
        )
      }
      return list
    }
  }

  struct GlobalProxySettingsBlock: View {
    @Bindable var model: NativeAppModel
    @State private var sourceInput: String = ""
    @State private var customLandingInput: String = ""
    @State private var showCustomLanding = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let bannerNodeKeywords: [String] = [
      "剩余流量", "距离下次重置", "套餐到期", "到期时间", "过期时间",
      "流量重置", "流量到期", "官网", "网址", "公告", "客服", "群组",
      "频道", "备用域名", "最新地址", "订阅更新", "traffic:", "expire:",
    ]

    private static let preferredCountryOrder: [String] = [
      "US", "JP", "SG", "GB", "DE", "CA", "AU", "KR", "TW",
      "NL", "FR", "CH", "SE", "IE", "IN", "BR",
    ]

    private let regionGridColumns: [GridItem] = [
      GridItem(.adaptive(minimum: 152, maximum: 220), spacing: 10)
    ]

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

    private var isShieldProtected: Bool {
      proxy.enabled && !proxy.nodes.isEmpty
    }

    private var activeNodeName: String {
      proxy.selectedNode ?? proxy.nodes.first?.name ?? ""
    }

    private var activeCountryCode: String? {
      if let testCC = model.proxyTestResult?.countryCode, !testCC.isEmpty, model.proxyTestResult?.ok == true {
        return testCC.uppercased()
      }
      if let cachedCC = proxy.cachedRouteCountryCode, !cachedCC.isEmpty {
        return cachedCC.uppercased()
      }
      if let landing = proxy.landingProxy, !landing.isEmpty,
        let landingCC = CountryFlagHelper.inferCountryCode(from: landing)
      {
        return landingCC.uppercased()
      }
      return CountryFlagHelper.inferCountryCode(from: activeNodeName)?.uppercased()
    }

    private var isActiveUnsupported: Bool {
      if model.proxyTestResult?.unsupportedRegion == true { return true }
      if let cc = activeCountryCode {
        return ProxySidecar.unsupportedRegionCodes.contains(cc)
      }
      return false
    }

    private var activeRouteHumanSummary: String {
      let baseNode = activeNodeName.isEmpty ? model.L("未选择节点", "No node") : activeNodeName
      if let landing = proxy.landingProxy, !landing.isEmpty {
        return "\(baseNode) → \(landing)"
      }
      return baseNode
    }

    private var countryBuckets: [CountryRegionBucket] {
      var grouped: [String: [VMProxyNodeSummary]] = [:]
      var uncategorized: [VMProxyNodeSummary] = []

      for node in proxy.nodes where !Self.isBannerInfoNode(node.name) {
        if let cc = CountryFlagHelper.inferCountryCode(from: node.name)?.uppercased() {
          grouped[cc, default: []].append(node)
        } else {
          uncategorized.append(node)
        }
      }

      if !activeNodeName.isEmpty,
        let selectedSummary = proxy.nodes.first(where: { $0.name == activeNodeName }),
        !grouped.values.contains(where: { list in list.contains(where: { $0.name == activeNodeName }) }),
        !uncategorized.contains(where: { $0.name == activeNodeName })
      {
        if let cc = CountryFlagHelper.inferCountryCode(from: selectedSummary.name)?.uppercased() {
          grouped[cc, default: []].append(selectedSummary)
        } else {
          uncategorized.insert(selectedSummary, at: 0)
        }
      }

      let rankMap = Dictionary(
        uniqueKeysWithValues: Self.preferredCountryOrder.enumerated().map { ($1, $0) }
      )

      let sortedCodes = grouped.keys.sorted { lhs, rhs in
        let lhsUnsupported = ProxySidecar.unsupportedRegionCodes.contains(lhs)
        let rhsUnsupported = ProxySidecar.unsupportedRegionCodes.contains(rhs)
        if lhsUnsupported != rhsUnsupported {
          return !lhsUnsupported
        }
        let lhsRank = rankMap[lhs] ?? 999
        let rhsRank = rankMap[rhs] ?? 999
        if lhsRank != rhsRank {
          return lhsRank < rhsRank
        }
        return lhs < rhs
      }

      var result: [CountryRegionBucket] = sortedCodes.compactMap { code in
        guard let list = grouped[code], !list.isEmpty else { return nil }
        return CountryRegionBucket(
          code: code,
          displayName: CountryFlagHelper.localizedCountryName(for: code, isChinese: model.isChinese),
          nodes: list,
          isUnsupportedRegion: ProxySidecar.unsupportedRegionCodes.contains(code)
        )
      }

      if !uncategorized.isEmpty {
        result.append(
          CountryRegionBucket(
            code: "OTHER",
            displayName: model.L("其他专线", "Other Routes"),
            nodes: uncategorized,
            isUnsupportedRegion: false
          )
        )
      }

      return result
    }

    private static func isBannerInfoNode(_ name: String) -> Bool {
      let lower = name.lowercased()
      return bannerNodeKeywords.contains { lower.contains($0) }
    }

    var body: some View {
      VStack(alignment: .leading, spacing: NativeMetrics.sectionSpacing) {
        statusStrip

        if !proxy.nodes.isEmpty {
          countryRegionsSection
        }

        uncollapsedPanelsRow
      }
      .onAppear {
        sourceInput = proxy.sourceInput
      }
      .onChange(of: proxy.sourceInput) { _, newVal in
        if sourceInput.isEmpty { sourceInput = newVal }
      }
    }

    private var statusPrimarySummary: String {
      guard isShieldProtected else {
        if proxy.nodes.isEmpty {
          return model.L("尚未导入代理节点", "No Proxy Nodes Imported")
        }
        return model.L("防封已关闭", "Shield Off")
      }

      var parts: [String] = []
      if let cc = activeCountryCode {
        let name = CountryFlagHelper.localizedCountryName(for: cc, isChinese: model.isChinese)
        parts.append("\(cc) \(name)")
      }
      if let res = model.proxyTestResult, res.ok {
        if res.unsupportedRegion == true {
          parts.append(model.L("受限地区", "Restricted"))
        } else if res.verdict == "clean" || (res.isHosting == false && res.isProxy != true) {
          parts.append(model.L("纯净住宅", "Clean Residential"))
        } else if res.isMobile == true {
          parts.append(model.L("移动网络", "Mobile"))
        } else {
          parts.append(activeRouteHumanSummary)
        }
      } else {
        parts.append(activeRouteHumanSummary)
      }
      return parts.joined(separator: " · ")
    }

    private var statusMetaSummary: String? {
      guard isShieldProtected else {
        return proxy.nodes.isEmpty ? nil : activeRouteHumanSummary
      }
      var parts: [String] = []
      if let res = model.proxyTestResult, res.ok {
        if let ip = res.exitIP, !ip.isEmpty {
          parts.append(ip)
        }
        if let ms = res.apiLatencyMs ?? res.httpLatencyMs {
          parts.append("\(ms) ms")
        }
      }
      if let tz = proxy.cachedRouteTimezone, !tz.isEmpty {
        parts.append(tz)
      }
      return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private var statusStrip: some View {
      let dotColor: Color = {
        if !isShieldProtected { return NativePalette.textTertiary }
        if model.proxyTestResult?.ok == false { return NativePalette.danger }
        return isActiveUnsupported ? NativePalette.warning : NativePalette.success
      }()

      return VStack(alignment: .leading, spacing: 0) {
        HStack(alignment: .center, spacing: 10) {
          NativeStatusDot(color: dotColor, size: 6)

          Text(statusPrimarySummary)
            .font(.system(size: 12.5, weight: .semibold))
            .foregroundStyle(NativePalette.textPrimary)
            .lineLimit(1)

          if let meta = statusMetaSummary {
            Text(meta)
              .font(.system(size: 12, design: .monospaced))
              .foregroundStyle(NativePalette.textTertiary)
              .lineLimit(1)
              .truncationMode(.tail)
              .textSelection(.enabled)
          }

          Spacer(minLength: 8)

          statusStripTrailing
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)

        if let res = model.proxyTestResult, !res.ok {
          Divider()
          HStack(spacing: 8) {
            PhosphorIcon(.warning, size: 12.5)
              .foregroundStyle(NativePalette.danger)
            Text(
              res.error ?? model.L("连接未通，请切换下方其他地区节点", "Connection failed — try another region below")
            )
            .font(.system(size: 12))
            .foregroundStyle(NativePalette.danger)
            .textSelection(.enabled)
            Spacer(minLength: 0)
          }
          .padding(.horizontal, 16)
          .padding(.vertical, 8.5)
        }
      }
      .background(NativePalette.surface)
      .clipShape(RoundedRectangle(cornerRadius: NativeMetrics.cardRadius))
      .overlay(
        RoundedRectangle(cornerRadius: NativeMetrics.cardRadius)
          .strokeBorder(NativePalette.border, lineWidth: 1)
      )
    }

    @ViewBuilder
    private var statusStripTrailing: some View {
      if !isShieldProtected {
        if !proxy.nodes.isEmpty {
          Button(model.L("开启保护", "Enable")) {
            model.updateProxy(enabled: true)
          }
          .buttonStyle(NativePrimaryButtonStyle(compact: true))
        } else if let firstSource = model.detectedProxySources.first {
          Button {
            Task {
              await model.importDetectedProxy(firstSource)
              sourceInput = model.proxyStatus?.sourceInput ?? firstSource.configPath
            }
          } label: {
            Text(
              model.isImportingProxy
                ? model.L("导入中…", "Importing…")
                : model.L("导入 \(firstSource.appName)", "Import \(firstSource.appName)")
            )
          }
          .buttonStyle(NativePrimaryButtonStyle(compact: true))
          .disabled(model.isImportingProxy)
        }
      } else if isActiveUnsupported {
        NativeBadge(text: model.L("建议换区", "Switch Region"), color: NativePalette.warning)
      } else if let res = model.proxyTestResult, res.ok, let eq = res.dualExitConsistent {
        if eq {
          Text(model.L("双栈一致", "Dual-exit aligned"))
            .font(.system(size: 11.5))
            .foregroundStyle(NativePalette.textTertiary)
        } else {
          NativeBadge(text: model.L("双栈分流", "Split Exit"), color: NativePalette.warning)
        }
      }
    }

    @ViewBuilder
    private var countryRegionsSection: some View {
      if !countryBuckets.isEmpty {
        LazyVGrid(columns: regionGridColumns, spacing: 10) {
          ForEach(countryBuckets) { bucket in
            CountryRegionTile(
              model: model,
              bucket: bucket,
              activeNodeName: activeNodeName,
              isProxyEnabled: proxy.enabled
            ) { chosenNode in
              if !proxy.enabled {
                model.updateProxy(enabled: true, selectedNode: chosenNode)
              } else {
                model.updateProxy(selectedNode: chosenNode)
              }
            }
          }
        }
      }
    }

    private var uncollapsedPanelsRow: some View {
      HStack(alignment: .top, spacing: 14) {
        landingAndEnvironmentPanel
          .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        nodeSourcesPanel
          .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      }
      .fixedSize(horizontal: false, vertical: true)
    }

    private var landingAndEnvironmentPanel: some View {
      VStack(alignment: .leading, spacing: 0) {
        Text(model.L("落地与环境", "Landing & Environment"))
          .font(.system(size: 11, weight: .medium))
          .foregroundStyle(NativePalette.textTertiary)
          .padding(.horizontal, 16)
          .padding(.top, 12)
          .padding(.bottom, 6)

        VStack(spacing: 0) {
          HStack(alignment: .center, spacing: 10) {
            Text(model.L("住宅落地", "Residential Exit"))
              .font(.system(size: 12))
              .foregroundStyle(NativePalette.textSecondary)
            Spacer(minLength: 8)
            NativeDropdown(
              selection: landingBinding,
              options: landingDropdownOptions,
              dialogTitle: model.L("选择住宅落地", "Select Residential Exit")
            )
            .frame(maxWidth: 220)
          }
          .padding(.horizontal, 16)
          .padding(.vertical, 9)

          if showCustomLanding {
            Divider()
            HStack(spacing: 6) {
              NativeTextField("socks5://user:pass@ip:port", text: $customLandingInput, monospaced: true)
              Button(model.L("应用", "Apply")) {
                let val = customLandingInput.trimmingCharacters(in: .whitespacesAndNewlines)
                model.updateProxy(landingProxy: val)
                NativeMotion.run(NativeMotion.disclosure, reduceMotion: reduceMotion) {
                  showCustomLanding = false
                }
              }
              .buttonStyle(NativePrimaryButtonStyle(compact: true))
              Button(model.L("取消", "Cancel")) {
                NativeMotion.run(NativeMotion.disclosure, reduceMotion: reduceMotion) {
                  showCustomLanding = false
                }
              }
              .buttonStyle(NativeSecondaryButtonStyle(compact: true))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
            .background(NativePalette.canvas)
            .transition(NativeMotion.disclosureTransition(reduceMotion: reduceMotion))
          }

          Divider()

          HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 1.5) {
              Text(model.L("自动同步时区", "Auto-sync Timezone"))
                .font(.system(size: 12))
                .foregroundStyle(NativePalette.textSecondary)
              if let tz = proxy.cachedRouteTimezone, !tz.isEmpty {
                let loc = proxy.cachedRouteLocation.map { " (\($0))" } ?? ""
                Text("\(tz)\(loc)")
                  .font(.system(size: 10.5, design: .monospaced))
                  .foregroundStyle(NativePalette.textTertiary)
                  .lineLimit(1)
              }
            }
            Spacer(minLength: 8)
            Toggle(
              "",
              isOn: Binding(
                get: { proxy.autoSyncTimezone },
                set: { model.updateProxy(autoSyncTimezone: $0) }
              )
            )
            .toggleStyle(.switch)
            .tint(NativePalette.success)
            .labelsHidden()
          }
          .padding(.horizontal, 16)
          .padding(.vertical, 9)

          if let res = model.proxyTestResult {
            Divider()
            advancedTelemetryReadout(res)
          }
        }
        Spacer(minLength: 0)
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      .background(NativePalette.surface)
      .clipShape(RoundedRectangle(cornerRadius: NativeMetrics.cardRadius))
      .overlay(
        RoundedRectangle(cornerRadius: NativeMetrics.cardRadius)
          .strokeBorder(NativePalette.border, lineWidth: 1)
      )
    }

    private var nodeSourcesPanel: some View {
      VStack(alignment: .leading, spacing: 0) {
        Text(model.L("节点来源", "Node Sources"))
          .font(.system(size: 11, weight: .medium))
          .foregroundStyle(NativePalette.textTertiary)
          .padding(.horizontal, 16)
          .padding(.top, 12)
          .padding(.bottom, 6)

        VStack(spacing: 0) {
          if !model.detectedProxySources.isEmpty {
            ForEach(Array(model.detectedProxySources.enumerated()), id: \.element.id) { idx, source in
              if idx > 0 { Divider() }
              HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 1.5) {
                  Text(source.appName)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(NativePalette.textPrimary)
                  Text(model.shortenPath(source.configPath))
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(NativePalette.textTertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                }
                Spacer(minLength: 8)
                Button {
                  Task {
                    await model.importDetectedProxy(source)
                    sourceInput = model.proxyStatus?.sourceInput ?? source.configPath
                  }
                } label: {
                  Text(
                    model.isImportingProxy
                      ? model.L("导入中…", "Importing…")
                      : model.L("导入 · \(source.nodeCount)", "Import · \(source.nodeCount)")
                  )
                }
                .buttonStyle(NativeRowActionButtonStyle())
                .disabled(model.isImportingProxy)
              }
              .padding(.horizontal, 16)
              .padding(.vertical, 9)
            }
            Divider()
          }

          VStack(alignment: .leading, spacing: 7) {
            Text(model.L("订阅链接 / YAML", "Subscription / YAML"))
              .font(.system(size: 12))
              .foregroundStyle(NativePalette.textSecondary)

            HStack(spacing: 6) {
              NativeTextField(
                model.L("订阅 URL、节点链接或 YAML 路径", "Subscription URL, node URI, or YAML path"),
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
              .buttonStyle(NativeRowActionButtonStyle(subtle: true))
              .fixedSize()
              .disabled(model.isImportingProxy)

              let canImport = !model.isImportingProxy
                && !sourceInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
              Button(model.isImportingProxy ? model.L("导入中…", "Importing…") : model.L("导入", "Import")) {
                Task { await model.importProxy(source: sourceInput) }
              }
              .buttonStyle(
                canImport
                  ? AnyButtonStyle(NativePrimaryButtonStyle(compact: true))
                  : AnyButtonStyle(NativeSecondaryButtonStyle(compact: true))
              )
              .fixedSize()
              .disabled(!canImport)
            }
          }
          .padding(.horizontal, 16)
          .padding(.vertical, 10)

          Divider()

          HStack(alignment: .center, spacing: 10) {
            Text(model.L("全部原始节点", "All Raw Nodes"))
              .font(.system(size: 12))
              .foregroundStyle(NativePalette.textSecondary)
            Spacer(minLength: 8)
            NativeDropdown(
              selection: Binding(
                get: { activeNodeName },
                set: {
                  guard !$0.isEmpty else { return }
                  if !proxy.enabled {
                    model.updateProxy(enabled: true, selectedNode: $0)
                  } else {
                    model.updateProxy(selectedNode: $0)
                  }
                }
              ),
              options: proxy.nodes.map { .init(value: $0.name, title: "\($0.name) (\($0.type))") },
              placeholder: model.L("未导入节点", "No nodes"),
              dialogTitle: model.L("选择出口节点", "Select Exit Node"),
              isDisabled: proxy.nodes.isEmpty
            )
            .frame(maxWidth: 220)
          }
          .padding(.horizontal, 16)
          .padding(.vertical, 9)
        }
        Spacer(minLength: 0)
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      .background(NativePalette.surface)
      .clipShape(RoundedRectangle(cornerRadius: NativeMetrics.cardRadius))
      .overlay(
        RoundedRectangle(cornerRadius: NativeMetrics.cardRadius)
          .strokeBorder(NativePalette.border, lineWidth: 1)
      )
    }

    private func advancedTelemetryReadout(_ res: ProxyConnectivityResult) -> some View {
      VStack(alignment: .leading, spacing: 5) {
        HStack(spacing: 8) {
          Text(model.L("连通性诊断", "Diagnostics"))
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(NativePalette.textSecondary)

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

          Spacer(minLength: 6)

          Button {
            Task { await model.testProxy() }
          } label: {
            Text(model.isTestingProxy ? model.L("测速中…", "Testing…") : model.L("重新检测", "Re-test"))
          }
          .buttonStyle(NativeRowActionButtonStyle(subtle: true))
          .disabled(model.isTestingProxy || proxy.nodes.isEmpty)
        }

        if res.ok {
          let dualText: String = {
            if let eq = res.dualExitConsistent {
              return eq
                ? model.L("双栈一致（默认 = Cloudflare）", "Dual-exit aligned")
                : model.L(
                  "双栈分流（默认 \(res.exitIP ?? "-") / CF \(res.cloudflareExitIP ?? "-")）",
                  "Split exit (\(res.exitIP ?? "-") / CF \(res.cloudflareExitIP ?? "-"))"
                )
            }
            return model.L("出口 \(res.exitIP ?? "-")", "Exit \(res.exitIP ?? "-")")
          }()

          if let isp = res.isp, !isp.isEmpty {
            Text("ISP: \(isp)\(res.asn.map { " · \($0)" } ?? "")")
              .font(.system(size: 11, design: .monospaced))
              .foregroundStyle(NativePalette.textSecondary)
              .textSelection(.enabled)
          }

          Text(
            "\(dualText) · DNS \(res.dnsLatencyMs ?? 0)ms · HTTP \(res.httpLatencyMs ?? 0)ms · API \(res.apiLatencyMs ?? 0)ms"
          )
          .font(.system(size: 10.5, design: .monospaced))
          .foregroundStyle(
            res.dualExitConsistent == false ? NativePalette.warning : NativePalette.textTertiary
          )
          .textSelection(.enabled)
        } else {
          Text(res.error ?? model.L("连接测试未通过", "Connectivity test failed"))
            .font(.system(size: 11, design: .monospaced))
            .foregroundStyle(NativePalette.danger)
            .textSelection(.enabled)
        }
      }
      .padding(.horizontal, 16)
      .padding(.vertical, 10)
      .background(NativePalette.canvas)
    }

    private var landingDropdownOptions: [NativeDropdown<String>.Option] {
      var opts: [NativeDropdown<String>.Option] = [
        .init(value: "", title: model.L("不使用住宅落地", "None"))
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
        NativeDialogHeader(
          model.L("项目设置", "Project Settings"),
          subtitle: model.shortenPath(model.activeWorkspacePath),
          showDivider: false,
          onClose: { dismiss() },
          leading: {
            WorkspaceIconBadge(
              icon: activeSummary?.icon,
              colorToken: activeSummary?.iconColor,
              size: 26
            )
          },
          trailing: {
            if (model.workspaces?.workspaces.count ?? 0) > 1 {
              NativeDropdown(
                selection: workspaceBinding,
                options: (model.workspaces?.workspaces ?? []).map {
                  .init(value: $0.path, title: $0.name)
                },
                leadingIcon: "folder",
                dialogTitle: model.L("切换项目", "Switch Project")
              )
              .frame(width: 196)
            }
          }
        )

        NativeUnderlineTabBar(
          selection: $model.projectSettingsTab,
          options: [
            .init(value: .runtime, title: model.L("运行", "Runtime")),
            .init(value: .files, title: model.L("目录", "Files")),
            .init(value: .tools, title: model.L("命令授权", "Commands")),
            .init(value: .identity, title: model.L("身份与防护", "Identity")),
            .init(value: .json, title: "JSON"),
          ],
          horizontalPadding: 18
        )
        .background(NativePalette.surface)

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
          .padding(18)
          .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .scrollContentBackground(.hidden)
        .animation(reduceMotion ? NativeMotion.reducedFade : NativeMotion.contentSwap, value: model.projectSettingsTab)

        NativeDialogFooter {
          Button(model.L("完成", "Done")) {
            dismiss()
          }
          .buttonStyle(NativePrimaryButtonStyle())
          .keyboardShortcut(.defaultAction)
        }
      }
      .frame(width: 700, height: 496)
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
          NativeSettingRow(model.L("默认 AI", "Default AI")) {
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
                      .strokeBorder(active ? NativePalette.textPrimary.opacity(0.55) : NativePalette.border, lineWidth: active ? 1.25 : 1)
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
              options: imageDropdownOptions,
              dialogTitle: model.L("选择容器镜像", "Select Container Image")
            )
            .frame(width: 268)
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

        NativeSection(model.L("资源与账号", "Resources & Account")) {
          NativeSettingRow(model.L("CPU 与内存", "CPU & Memory")) {
            HStack(spacing: 8) {
              NativeDropdown(
                selection: cpuBinding,
                options: cpuDropdownOptions,
                dialogTitle: model.L("选择 CPU 核数", "Select CPU Cores")
              )
                .frame(width: 130)
              NativeDropdown(
                selection: memBinding,
                options: memDropdownOptions,
                dialogTitle: model.L("选择内存大小", "Select Memory")
              )
                .frame(width: 130)
            }
          }

          Divider()

          NativeSettingRow(
            model.L("绑定账号", "Account"),
            subtitle: model.activeProfileIdentity?.boundCountryCode.map { cc in
              model.L("地区 \(cc.uppercased())", "Region \(cc.uppercased())")
            }
          ) {
            HStack(spacing: 8) {
              NativeDropdown(
                selection: profileBinding,
                options: profileDropdownOptions,
                leadingIcon: "person.crop.circle",
                dialogTitle: model.L("选择绑定账号", "Select Account")
              )
              .frame(width: 184)

              Button(model.L("管理账号", "Accounts")) {
                model.isShowingProjectSettings = false
                model.openAgents(.profiles, profile: model.activeProfileName)
              }
              .buttonStyle(NativeSecondaryButtonStyle())
              .frame(width: 76)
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
              HStack(spacing: 4) {
                PhosphorIcon(.copy, size: 12)
                Text(model.L("复制命令", "Copy"))
              }
            }
            .buttonStyle(NativeRowActionButtonStyle(subtle: true))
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
      opts.append(
        .init(
          value: "__open_account_wizard__",
          title: model.L("＋ 向导新建独立账号…", "+ Guided New Account…")
        )
      )
      return opts
    }

    private var profileBinding: Binding<String> {
      Binding(
        get: {
          let p = currentAgent.profile ?? ""
          return p == "default" ? "" : p
        },
        set: { newValue in
          if newValue == "__open_account_wizard__" {
            let wsPath = model.activeWorkspacePath
            model.isShowingProjectSettings = false
            model.openAccountWizard(preselectedWorkspacePath: wsPath)
            return
          }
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
          model.refreshVMs()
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
              placeholder: model.L("宿主机目录（如 ~/Downloads/资料 或 /opt/data）", "Host folder (e.g. ~/Downloads/docs or /opt/data)"),
              addLabel: model.L("添加", "Add"),
              pickFolderLabel: model.L("选择目录…", "Choose Folder…"),
              onPickFolder: {
                if let url = await UIWindow.pickFolder() {
                  return url.path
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
              ],
              dialogTitle: model.L("选择容器路径映射", "Select Mount Path Scheme")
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
              ],
              dialogTitle: model.L("选择遥测过滤策略", "Select Telemetry Filter")
            )
            .frame(width: NativeMetrics.controlWidth)
          }

          Divider()

          NativeSettingRow(
            model.L("出口地区保护", "Exit-Region Guard"),
            subtitle: model.L("出口与账号地区不一致时阻止启动", "Block launch on mismatched exit region")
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
            .tint(NativePalette.success)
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
            .tint(NativePalette.success)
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
                ],
                dialogTitle: model.L("选择审批策略", "Select Approval Policy")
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
              HStack(spacing: 4) {
                PhosphorIcon(.folderSimple, size: 12)
                Text(model.L("在访达中显示", "Reveal"))
              }
            }
            .buttonStyle(NativeRowActionButtonStyle(subtle: true))
          }
          Button {
            model.copyText(model.project?.rawJSON ?? "{}", toastMessage: model.L("已复制 JSON", "Copied JSON"))
          } label: {
            HStack(spacing: 4) {
              PhosphorIcon(.copy, size: 12)
              Text(model.L("复制 JSON", "Copy JSON"))
            }
          }
          .buttonStyle(NativeRowActionButtonStyle(subtle: true))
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
        NativeDialogHeader(
          model.L("设置", "Settings"),
          showDivider: false,
          onClose: { dismiss() }
        )

        NativeUnderlineTabBar(
          selection: $model.preferencesTab,
          options: [
            .init(value: .general, title: model.L("通用", "General")),
            .init(value: .images, title: model.L("镜像", "Images")),
            .init(
              value: .about,
              title: model.availableUpdate != nil
                ? model.L("关于 · 有更新", "About · Update")
                : model.L("关于", "About")
            ),
          ],
          horizontalPadding: 18
        )
        .background(NativePalette.surface)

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
          .padding(18)
          .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .scrollContentBackground(.hidden)
        .animation(reduceMotion ? NativeMotion.reducedFade : NativeMotion.contentSwap, value: model.preferencesTab)

        NativeDialogFooter {
          Button(model.L("完成", "Done")) {
            dismiss()
          }
          .buttonStyle(NativePrimaryButtonStyle())
          .keyboardShortcut(.defaultAction)
        }
      }
      .frame(width: 580, height: 462)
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
      let hasLoginItem = model.launchAtLogin?.available == true
      return VStack(alignment: .leading, spacing: NativeMetrics.sectionSpacing) {
        NativeSection(
          hasLoginItem
            ? model.L("外观与启动", "Appearance & Startup")
            : model.L("外观与显示", "Appearance")
        ) {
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

          NativeSettingRow(model.L("程序坞图标", "Show in Dock")) {
            Toggle(
              "",
              isOn: Binding(
                get: { model.showsDockIcon },
                set: { model.setShowsDockIcon($0) }
              )
            )
            .labelsHidden()
            .toggleStyle(.switch)
            .tint(NativePalette.success)
          }

          if let login = model.launchAtLogin, login.available {
            Divider()
            NativeSettingRow(
              model.L("开机启动", "Launch at Login"),
              subtitle: login.requiresApproval
                ? model.L("需在系统设置 → 登录项中允许", "Approve in System Settings -> Login Items")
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
              .tint(NativePalette.success)
            }
          }
        }

        NativeSection(model.L("终端与工具", "Terminal & CLI")) {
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
              placeholder: "Terminal",
              dialogTitle: model.L("选择默认终端", "Select Default Terminal")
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
                HStack(spacing: 4) {
                  PhosphorIcon(.sparkle, size: 12)
                  Text(model.L("清理未使用", "Prune Unused"))
                }
              }
              .buttonStyle(NativeRowActionButtonStyle(subtle: true))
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
                  PhosphorIcon(.trash, size: 14)
                }
                .buttonStyle(NativeIconButtonStyle(destructive: true))
                .help(model.L("删除镜像", "Delete Image"))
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
                HStack(spacing: 5) {
                  PhosphorIcon(.arrowsClockwise, size: 12)
                  Text(model.L("检查更新", "Check Updates"))
                }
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
                  PhosphorIcon(.downloadSimple, size: 14)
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
