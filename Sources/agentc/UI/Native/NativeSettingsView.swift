#if os(macOS) && canImport(SwiftUI) && canImport(AppKit)
  import AgentIsolation
  import SwiftUI

  struct GlobalProxySettingsPane: View {
    @Bindable var model: NativeAppModel
    @State private var showSourcesDialog = false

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
            HStack(alignment: .center, spacing: 8) {
              HStack(spacing: 8) {
                NativeStatusDot(
                  color: (proxy?.enabled == true && hasNodes) ? NativePalette.success : NativePalette.textTertiary
                )
                Text(
                  hasNodes
                    ? (proxy?.enabled == true
                      ? model.L("已开启 · \(proxy?.nodes.count ?? 0) 个节点", "On · \(proxy?.nodes.count ?? 0) nodes")
                      : model.L("已关闭 · \(proxy?.nodes.count ?? 0) 个节点", "Off · \(proxy?.nodes.count ?? 0) nodes"))
                    : model.L("还没有节点", "No nodes yet")
                )
                .font(.ui(.callout))
                .foregroundStyle(NativePalette.textSecondary)
                .lineLimit(1)
              }

              Spacer(minLength: 8)

              HStack(spacing: 8) {
                Button {
                  showSourcesDialog = true
                } label: {
                  HStack(spacing: 6) {
                    PhosphorIcon(.linkSimple, size: .sm)
                      .foregroundStyle(NativePalette.textSecondary)
                    Text(hasNodes ? model.L("来源", "Sources") : model.L("导入", "Import"))
                  }
                }
                .buttonStyle(NativeSecondaryButtonStyle())

                Button {
                  Task { await model.testProxy() }
                } label: {
                  if model.isTestingProxy {
                    HStack(spacing: 6) {
                      ProgressView().controlSize(.mini)
                      Text(model.L("测试中", "Testing"))
                    }
                  } else {
                    HStack(spacing: 6) {
                      PhosphorIcon(.arrowsClockwise, size: .sm)
                        .foregroundStyle(NativePalette.textSecondary)
                      Text(model.L("测试", "Test"))
                    }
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
                .nativeSwitchStyle()
                .disabled(!hasNodes)
              }
            }
            .padding(.top, 12)

            GlobalProxySettingsBlock(
              model: model,
              externalShowSources: $showSourcesDialog
            )

            localFastReadinessSection
          }
          .padding(.horizontal, NativeMetrics.pagePadding)
          .padding(.bottom, NativeMetrics.pagePadding)
          .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        }
        .scrollContentBackground(.hidden)
        .clipped()
      }
    }

    private var localFastReadinessSection: some View {
      let _ = model.localClaudeInstallRevision
      let seatbeltReady = FileManager.default.isExecutableFile(atPath: SeatbeltNetworkFence.sandboxExecPath)
      let mihomoReady = proxy?.mihomoAvailable == true
      let resolvedClaude = LocalSessionRunner.resolveHostBinary(named: "claude")
      let claudeReady = resolvedClaude != nil

      return NativeSection(
        model.L("本地极速运行环境", "Local Fast Mode Readiness"),
        footer: model.L(
          "本地极速模式直接以原生磁盘速度运行 macOS CLI，同时通过 mihomo mixed-port 与 Seatbelt 强制全量走代理出口。",
          "Local Fast Mode runs native macOS CLIs at full disk speed while enforcing proxy-only egress via mihomo mixed-port and Seatbelt."
        )
      ) {
        NativeSettingRow(
          model.L("mihomo mixed-port 代理引擎", "mihomo mixed-port proxy"),
          subtitle: model.L("同一回环端口同时提供 HTTP CONNECT 与 SOCKS5", "Serves both HTTP CONNECT and SOCKS5 on one loopback port")
        ) {
          NativeBadge(
            text: mihomoReady ? model.L("已就绪", "Ready") : model.L("缺失", "Missing"),
            color: mihomoReady ? NativePalette.success : NativePalette.danger
          )
        }

        NativeDivider()

        NativeSettingRow(
          model.L("macOS Seatbelt 网络围栏", "macOS Seatbelt network fence"),
          subtitle: SeatbeltNetworkFence.sandboxExecPath
        ) {
          NativeBadge(
            text: seatbeltReady ? model.L("内核可用", "Available") : model.L("不可用", "Unavailable"),
            color: seatbeltReady ? NativePalette.success : NativePalette.warning
          )
        }

        NativeDivider()

        NativeSettingRow(
          model.L("本机原生 Claude CLI", "Native macOS Claude CLI"),
          subtitle: {
            if let path = resolvedClaude {
              return model.shortenPath(path)
            }
            return model.L(
              "未安装；首次本地启动时会自动下载到 ~/.agentc/bin/claude",
              "Not installed; auto-downloads to ~/.agentc/bin/claude on first local launch"
            )
          }()
        ) {
          HStack(spacing: 8) {
            if model.isInstallingLocalClaude {
              ProgressView().controlSize(.mini)
              Text(model.L("安装中…", "Installing…"))
                .font(.ui(.callout))
                .foregroundStyle(NativePalette.textSecondary)
            } else if claudeReady {
              NativeBadge(text: model.L("已就绪", "Ready"), color: NativePalette.success)
              Button(model.L("更新", "Update")) {
                Task { await model.installLocalNativeClaude() }
              }
              .buttonStyle(NativeSecondaryButtonStyle(compact: true))
            } else {
              NativeBadge(text: model.L("待安装", "Missing"), color: NativePalette.warning)
              Button(model.L("安装", "Install")) {
                Task { await model.installLocalNativeClaude() }
              }
              .buttonStyle(NativePrimaryButtonStyle(compact: true))
            }
          }
        }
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

  private enum ProxyActiveEditorSheet: String, Identifiable {
    case sandboxEnv
    case transitNode
    case landingNode
    case sources
    case diagnostics

    var id: String { rawValue }
  }

  private struct ProxyStageDotGridBackdrop: View {
    let active: Bool
    let tint: Color

    var body: some View {
      ZStack {
        NativePalette.surface

        if active {
          RadialGradient(
            colors: [tint.opacity(0.075), tint.opacity(0.015), Color.clear],
            center: .center,
            startRadius: 12,
            endRadius: 380
          )
        }

        Canvas { context, size in
          let spacing: CGFloat = 16
          let dotRadius: CGFloat = 0.85
          let dotColor = NativePalette.borderStrong.opacity(0.32)
          var y: CGFloat = 10
          while y < size.height - 6 {
            var x: CGFloat = 10
            while x < size.width - 6 {
              let rect = CGRect(
                x: x - dotRadius,
                y: y - dotRadius,
                width: dotRadius * 2,
                height: dotRadius * 2
              )
              context.fill(Path(ellipseIn: rect), with: .color(dotColor))
              x += spacing
            }
            y += spacing
          }
        }
      }
      .allowsHitTesting(false)
    }
  }

  private struct ProxyBreathingBeacon: View {
    let color: Color
    let animate: Bool

    var body: some View {
      if animate {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { timeline in
          let raw = (timeline.date.timeIntervalSinceReferenceDate / 2.2).truncatingRemainder(dividingBy: 1.0)
          let p = CGFloat(raw < 0 ? raw + 1.0 : raw)
          ZStack {
            Circle()
              .stroke(color.opacity(Double(1.0 - p) * 0.55), lineWidth: 1.25)
              .frame(width: 6 + 9 * p, height: 6 + 9 * p)
            Circle()
              .fill(color)
              .frame(width: 5.5, height: 5.5)
          }
          .frame(width: 15, height: 15)
        }
      } else {
        Circle()
          .fill(color)
          .frame(width: 5.5, height: 5.5)
          .frame(width: 15, height: 15)
      }
    }
  }

  private struct ProxyFlowConnector: View {
    var label: String? = nil
    let active: Bool
    let dashed: Bool
    let tint: Color
    let animateFlow: Bool
    var fastMode: Bool = false
    let phaseOffset: Double

    var body: some View {
      Group {
        if animateFlow && active && !dashed {
          TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { timeline in
            connectorCanvas(progress: flowProgress(for: timeline.date))
          }
        } else {
          connectorCanvas(progress: nil)
        }
      }
      .frame(width: 50, height: 22)
      .overlay(alignment: .top) {
        if let label, !label.isEmpty {
          Text(label)
            .font(.ui(.footnote, .medium))
            .foregroundStyle(NativePalette.textTertiary)
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .offset(y: -11)
        }
      }
      .allowsHitTesting(false)
    }

    private func flowProgress(for date: Date) -> CGFloat {
      let cycle: Double = fastMode ? 0.85 : 2.1
      let raw = (date.timeIntervalSinceReferenceDate / cycle + phaseOffset).truncatingRemainder(dividingBy: 1.0)
      return CGFloat(raw < 0 ? raw + 1.0 : raw)
    }

    private func connectorCanvas(progress: CGFloat?) -> some View {
      Canvas { context, size in
        let midY = size.height / 2
        let startX: CGFloat = 2
        let endX: CGFloat = size.width - 3
        guard endX > startX else { return }

        var line = Path()
        line.move(to: CGPoint(x: startX, y: midY))
        line.addLine(to: CGPoint(x: endX - 2, y: midY))

        if active && !dashed {
          // Soft ambient rail glow
          context.stroke(
            line,
            with: .color(tint.opacity(0.14)),
            style: StrokeStyle(lineWidth: 4.5, lineCap: .round)
          )
        }

        let wireColor = active ? tint.opacity(0.62) : NativePalette.borderStrong.opacity(0.48)
        let style = dashed
          ? StrokeStyle(lineWidth: 1.15, lineCap: .round, dash: [3.5, 3])
          : StrokeStyle(lineWidth: 1.35, lineCap: .round)
        context.stroke(line, with: .color(wireColor), style: style)

        // Subtle port dot on idle/static connectors
        if progress == nil {
          let dotR: CGFloat = 2.0
          context.fill(
            Path(ellipseIn: CGRect(x: startX - dotR, y: midY - dotR, width: dotR * 2, height: dotR * 2)),
            with: .color(active ? tint.opacity(0.75) : NativePalette.borderStrong.opacity(0.6))
          )
        }

        // Right-pointing directional arrowhead
        var arrow = Path()
        arrow.move(to: CGPoint(x: endX - 5.5, y: midY - 3.4))
        arrow.addLine(to: CGPoint(x: endX, y: midY))
        arrow.addLine(to: CGPoint(x: endX - 5.5, y: midY + 3.4))
        context.stroke(
          arrow,
          with: .color(active ? tint.opacity(0.88) : NativePalette.borderStrong.opacity(0.65)),
          style: StrokeStyle(lineWidth: 1.35, lineCap: .round, lineJoin: .round)
        )

        // Luminous traveling comet (tail + halo + core)
        if let progress {
          let travelStart = startX + 3
          let travelEnd = endX - 5
          let headX = travelStart + (travelEnd - travelStart) * progress
          let tailX = max(startX, headX - 15)
          let fade = sin(Double(progress) * .pi)

          var tail = Path()
          tail.move(to: CGPoint(x: tailX, y: midY))
          tail.addLine(to: CGPoint(x: headX, y: midY))
          context.stroke(
            tail,
            with: .linearGradient(
              Gradient(colors: [tint.opacity(0.0), tint.opacity(0.82 * fade)]),
              startPoint: CGPoint(x: tailX, y: midY),
              endPoint: CGPoint(x: headX, y: midY)
            ),
            style: StrokeStyle(lineWidth: 2.2, lineCap: .round)
          )

          let haloR: CGFloat = 4.8
          context.fill(
            Path(ellipseIn: CGRect(x: headX - haloR, y: midY - haloR, width: haloR * 2, height: haloR * 2)),
            with: .color(tint.opacity(0.24 * fade))
          )

          let coreR: CGFloat = 2.2
          context.fill(
            Path(ellipseIn: CGRect(x: headX - coreR, y: midY - coreR, width: coreR * 2, height: coreR * 2)),
            with: .color(tint.opacity(0.25 + 0.75 * fade))
          )
        }
      }
    }
  }

  private struct ProxyHopCard: View {
    let roleTitle: String
    let primaryText: String
    let secondaryText: String
    let symbol: PhosphorSymbol
    let statusColor: Color?
    let isDashed: Bool
    let isEmphasized: Bool
    let isBusy: Bool
    var pulseBeacon: Bool = false
    let onTap: () -> Void

    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var strokeColor: Color {
      if hovered { return NativePalette.textPrimary.opacity(0.55) }
      if isEmphasized { return (statusColor ?? NativePalette.textPrimary).opacity(0.42) }
      return NativePalette.border
    }

    private var medallionFill: Color {
      if isDashed { return NativePalette.surfaceSubtle.opacity(0.85) }
      guard let statusColor else { return NativePalette.surfaceSubtle }
      if statusColor == NativePalette.success { return NativePalette.successSubtle }
      if statusColor == NativePalette.warning { return NativePalette.warningSubtle }
      if statusColor == NativePalette.danger { return NativePalette.dangerSubtle }
      return NativePalette.surfaceSubtle
    }

    private var medallionIconColor: Color {
      if isDashed { return NativePalette.textTertiary }
      if let statusColor { return statusColor }
      return hovered ? NativePalette.textPrimary : NativePalette.textSecondary
    }

    var body: some View {
      Button(action: onTap) {
        VStack(alignment: .leading, spacing: 0) {
          HStack(alignment: .center, spacing: 8) {
            ZStack {
              RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
                .fill(medallionFill)
                .frame(width: 26, height: 26)
              if isBusy {
                ProgressView().controlSize(.mini)
              } else {
                PhosphorIcon(symbol, size: .md)
                  .foregroundStyle(medallionIconColor)
              }
            }

            Text(roleTitle)
              .font(.ui(.callout, .medium))
              .foregroundStyle(NativePalette.textSecondary)
              .lineLimit(1)

            Spacer(minLength: 4)

            if let statusColor, !isBusy {
              ProxyBreathingBeacon(color: statusColor, animate: pulseBeacon && !reduceMotion)
            }
          }

          Spacer(minLength: 8)

          HStack(alignment: .bottom, spacing: 6) {
            VStack(alignment: .leading, spacing: 2) {
              Text(primaryText)
                .font(.ui(.body, .semibold))
                .foregroundStyle(isDashed ? NativePalette.textSecondary : NativePalette.textPrimary)
                .lineLimit(1)
                .truncationMode(.tail)

              Text(secondaryText)
                .font(.ui(.subheadline))
                .monospacedDigit()
                .foregroundStyle(NativePalette.textTertiary)
                .lineLimit(1)
                .truncationMode(.middle)
            }

            Spacer(minLength: 2)

            PhosphorIcon(.slidersHorizontal, size: .sm)
              .foregroundStyle(NativePalette.textSecondary)
              .opacity(hovered ? 0.85 : 0.0)
          }
        }
        .padding(12)
        .frame(maxWidth: .infinity, minHeight: 102, maxHeight: 102, alignment: .topLeading)
        .background(
          RoundedRectangle(cornerRadius: NativeMetrics.cardRadius)
            .fill(
              isDashed
                ? (hovered ? NativePalette.surface : NativePalette.canvas.opacity(0.92))
                : NativePalette.surface
            )
        )
        .overlay(
          RoundedRectangle(cornerRadius: NativeMetrics.cardRadius)
            .stroke(
              strokeColor,
              style: isDashed
                ? StrokeStyle(lineWidth: 1, dash: [4, 3])
                : StrokeStyle(lineWidth: 1)
            )
        )
        .contentShape(RoundedRectangle(cornerRadius: NativeMetrics.cardRadius))
      }
      .buttonStyle(NativeScalePressButtonStyle(scale: 0.985))
      .focusEffectDisabled()
      .animation(NativeMotion.hover, value: hovered)
      .onHover { hovered = $0 }
    }
  }

  struct GlobalProxySettingsBlock: View {
    @Bindable var model: NativeAppModel
    var externalShowSources: Binding<Bool>? = nil

    @State private var activeEditor: ProxyActiveEditorSheet? = nil
    @State private var sourceInput: String = ""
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

    private var activeNodeSummary: VMProxyNodeSummary? {
      proxy.nodes.first(where: { $0.name == activeNodeName })
    }

    private var activeLandingName: String {
      proxy.landingProxy?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    private var hasLanding: Bool {
      !activeLandingName.isEmpty
    }

    private var activeLandingSummary: VMProxyNodeSummary? {
      guard hasLanding else { return nil }
      return proxy.nodes.first(where: { $0.name == activeLandingName })
    }

    private var activeCountryCode: String? {
      if let testCC = model.proxyTestResult?.countryCode, !testCC.isEmpty, model.proxyTestResult?.ok == true {
        return testCC.uppercased()
      }
      if let cachedCC = proxy.cachedRouteCountryCode, !cachedCC.isEmpty {
        return cachedCC.uppercased()
      }
      if hasLanding, let landingCC = CountryFlagHelper.inferCountryCode(from: activeLandingName) {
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
            displayName: model.L("其他", "Other"),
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
      VStack(alignment: .leading, spacing: 16) {
        networkPathStageCard
      }
      .onAppear {
        sourceInput = proxy.sourceInput
      }
      .onChange(of: proxy.sourceInput) { _, newVal in
        if sourceInput.isEmpty { sourceInput = newVal }
      }
      .onChange(of: externalShowSources?.wrappedValue ?? false) { _, newVal in
        if newVal {
          activeEditor = .sources
          externalShowSources?.wrappedValue = false
        }
      }
      .sheet(item: $activeEditor) { sheet in
        switch sheet {
        case .sandboxEnv:
          ProxySandboxEnvDialog(model: model, proxy: proxy) {
            activeEditor = nil
          }
        case .transitNode:
          ProxyTransitNodeDialog(
            model: model,
            buckets: countryBuckets,
            allNodes: proxy.nodes,
            activeNodeName: activeNodeName,
            onSelectNode: { chosen in
              if !proxy.enabled {
                model.updateProxy(enabled: true, selectedNode: chosen)
              } else {
                model.updateProxy(selectedNode: chosen)
              }
              activeEditor = nil
            },
            onClose: { activeEditor = nil }
          )
        case .landingNode:
          ProxyLandingConfigDialog(
            model: model,
            proxy: proxy,
            onClose: { activeEditor = nil }
          )
        case .sources:
          ProxySourcesDialog(
            model: model,
            sourceInput: $sourceInput,
            onClose: { activeEditor = nil }
          )
        case .diagnostics:
          ProxyExitDiagnosticsDialog(
            model: model,
            proxy: proxy,
            onClose: { activeEditor = nil }
          )
        }
      }
    }

    // MARK: - Hero 4-Hop Interactive Path Stage

    private var networkPathStageCard: some View {
      let flowColor: Color = {
        if !isShieldProtected { return NativePalette.textTertiary }
        if model.proxyTestResult?.ok == false { return NativePalette.danger }
        return isActiveUnsupported ? NativePalette.warning : NativePalette.success
      }()
      let showFooter = (model.proxyTestResult != nil) || isActiveUnsupported || (proxy.nodes.isEmpty && !model.detectedProxySources.isEmpty)

      return VStack(alignment: .leading, spacing: 16) {
        // 4-Hop horizontal flow diagram
        HStack(alignment: .center, spacing: 0) {
          // Hop 1: Local Fast Mode / Isolated VM
          ProxyHopCard(
            roleTitle: model.L("本机 / VM", "Local / VM"),
            primaryText: model.runningVMCount > 0
              ? model.L("\(model.runningVMCount) 个运行中", "\(model.runningVMCount) active")
              : model.L("已就绪", "Ready"),
            secondaryText: sandboxHopSubtitle,
            symbol: .terminalWindow,
            statusColor: model.runningVMCount > 0 ? NativePalette.success : nil,
            isDashed: false,
            isEmphasized: false,
            isBusy: false
          ) {
            activeEditor = .sandboxEnv
          }

          ProxyFlowConnector(
            label: isShieldProtected ? nil : model.L("直连", "Direct"),
            active: isShieldProtected,
            dashed: !isShieldProtected,
            tint: flowColor,
            animateFlow: !reduceMotion,
            fastMode: model.isTestingProxy,
            phaseOffset: 0.0
          )

          // Hop 2: Transit / Main Node
          ProxyHopCard(
            roleTitle: model.L("节点", "Node"),
            primaryText: proxy.nodes.isEmpty
              ? model.L("未导入", "None yet")
              : (activeNodeName.isEmpty ? "—" : activeNodeName),
            secondaryText: transitHopSubtitle,
            symbol: .hardDrives,
            statusColor: isShieldProtected ? flowColor : nil,
            isDashed: proxy.nodes.isEmpty,
            isEmphasized: isShieldProtected,
            isBusy: false,
            pulseBeacon: isShieldProtected
          ) {
            activeEditor = proxy.nodes.isEmpty ? .sources : .transitNode
          }

          ProxyFlowConnector(
            label: hasLanding ? nil : model.L("跳过", "Skip"),
            active: isShieldProtected && hasLanding,
            dashed: !isShieldProtected || !hasLanding,
            tint: flowColor,
            animateFlow: !reduceMotion,
            fastMode: model.isTestingProxy,
            phaseOffset: 0.33
          )

          // Hop 3: Residential Landing (Optional)
          ProxyHopCard(
            roleTitle: model.L("落地", "Exit node"),
            primaryText: hasLanding ? activeLandingName : model.L("未设置", "None"),
            secondaryText: landingHopSubtitle,
            symbol: hasLanding ? .shieldCheck : .shield,
            statusColor: (isShieldProtected && hasLanding) ? NativePalette.success : nil,
            isDashed: !hasLanding,
            isEmphasized: isShieldProtected && hasLanding,
            isBusy: false,
            pulseBeacon: isShieldProtected && hasLanding
          ) {
            activeEditor = .landingNode
          }

          ProxyFlowConnector(
            label: nil,
            active: isShieldProtected,
            dashed: !isShieldProtected,
            tint: flowColor,
            animateFlow: !reduceMotion,
            fastMode: model.isTestingProxy,
            phaseOffset: 0.66
          )

          // Hop 4: Verified Internet Exit
          ProxyHopCard(
            roleTitle: model.L("互联网", "Internet"),
            primaryText: exitHopPrimaryText,
            secondaryText: exitHopSecondaryText,
            symbol: (isActiveUnsupported || model.proxyTestResult?.ok == false) ? .warning : .globe,
            statusColor: isShieldProtected ? flowColor : nil,
            isDashed: !isShieldProtected,
            isEmphasized: false,
            isBusy: model.isTestingProxy,
            pulseBeacon: isShieldProtected
          ) {
            if model.proxyTestResult != nil {
              activeEditor = .diagnostics
            } else if !proxy.nodes.isEmpty {
              Task { await model.testProxy() }
            } else {
              activeEditor = .sources
            }
          }
        }
        .padding(.vertical, 16)

        if showFooter {
          NativeDivider().opacity(0.45)

          HStack(spacing: 12) {
            if let res = model.proxyTestResult, !res.ok {
              HStack(spacing: 6) {
                PhosphorIcon(.warning, size: .sm)
                  .foregroundStyle(NativePalette.danger)
                Text(res.error ?? model.L("连接失败", "Can't connect"))
                  .font(.ui(.callout))
                  .foregroundStyle(NativePalette.danger)
                  .lineLimit(1)
                  .truncationMode(.tail)
              }
            } else if let res = model.proxyTestResult, res.ok {
              Button {
                activeEditor = .diagnostics
              } label: {
                HStack(spacing: 8) {
                  if let ip = res.exitIP, !ip.isEmpty {
                    Text(ip)
                      .font(.ui(.callout, mono: true))
                      .foregroundStyle(NativePalette.textPrimary)
                  }
                  if let isp = res.isp, !isp.isEmpty {
                    Text(isp)
                      .font(.ui(.callout))
                      .foregroundStyle(NativePalette.textSecondary)
                      .lineLimit(1)
                  }
                  if let api = res.apiLatencyMs ?? res.httpLatencyMs {
                    Text("\(api) ms")
                      .font(.ui(.callout, .medium))
                      .monospacedDigit()
                      .foregroundStyle(NativePalette.textSecondary)
                  }
                }
              }
              .buttonStyle(.plain)
            } else if proxy.nodes.isEmpty, let first = model.detectedProxySources.first {
              Text(first.appName)
                .font(.ui(.callout, .medium))
                .foregroundStyle(NativePalette.textSecondary)
              Spacer(minLength: 8)
              Button {
                Task {
                  await model.importDetectedProxy(first)
                  sourceInput = model.proxyStatus?.sourceInput ?? first.configPath
                }
              } label: {
                Text(
                  model.isImportingProxy
                    ? model.L("导入中…", "Importing…")
                    : model.L("导入 · \(first.nodeCount)", "Import · \(first.nodeCount)")
                )
              }
              .buttonStyle(NativePrimaryButtonStyle(compact: true))
              .disabled(model.isImportingProxy)
            }

            if model.proxyTestResult != nil || isActiveUnsupported {
              Spacer(minLength: 8)
              if isActiveUnsupported {
                NativeBadge(text: model.L("地区不受支持", "Unsupported region"), color: NativePalette.warning)
              } else if model.proxyTestResult?.dualExitConsistent == false, model.proxyTestResult?.ok == true {
                Text(model.L("Cloudflare 出口不同", "Cloudflare sees another exit"))
                  .font(.ui(.subheadline, .medium))
                  .foregroundStyle(NativePalette.warning)
              }
            }
          }
        }
      }
      .padding(20)
      .background(
        ProxyStageDotGridBackdrop(active: isShieldProtected, tint: flowColor)
          .clipShape(RoundedRectangle(cornerRadius: NativeMetrics.stageRadius))
      )
      .overlay(
        RoundedRectangle(cornerRadius: NativeMetrics.stageRadius)
          .stroke(NativePalette.border, lineWidth: 1)
      )
    }

    // MARK: - Computed Labels

    private var sandboxHopSubtitle: String {
      if proxy.autoSyncTimezone {
        if let tz = proxy.cachedRouteTimezone, !tz.isEmpty {
          return tz
        }
        return model.L("自动时区", "Auto time zone")
      }
      return "UTC"
    }

    private var transitHopSubtitle: String {
      guard !proxy.nodes.isEmpty else {
        return model.L("点击导入", "Click to import")
      }
      return activeNodeSummary?.type ?? "proxy"
    }

    private var landingHopSubtitle: String {
      guard hasLanding else {
        return model.L("可选", "Optional")
      }
      return activeLandingSummary?.type ?? "socks5"
    }

    private var exitHopPrimaryText: String {
      guard isShieldProtected else {
        return model.L("直连", "Direct")
      }
      if let res = model.proxyTestResult, !res.ok {
        return model.L("连接失败", "Failed")
      }
      if let cc = activeCountryCode {
        return "\(cc) \(CountryFlagHelper.localizedCountryName(for: cc, isChinese: model.isChinese))"
      }
      return model.L("已连通", "Connected")
    }

    private var exitHopSecondaryText: String {
      guard isShieldProtected else {
        return "—"
      }
      if let res = model.proxyTestResult, res.ok {
        if let ms = res.apiLatencyMs ?? res.httpLatencyMs {
          return "\(ms) ms"
        }
        if let ip = res.exitIP, !ip.isEmpty {
          return ip
        }
      }
      if let loc = proxy.cachedRouteLocation, !loc.isEmpty {
        return loc
      }
      return "—"
    }
  }

  // MARK: - On-Diagram Proxy Configuration Dialogs

  private struct ProxyTransitNodeDialog: View {
    @Bindable var model: NativeAppModel
    let buckets: [CountryRegionBucket]
    let allNodes: [VMProxyNodeSummary]
    let activeNodeName: String
    let onSelectNode: (String) -> Void
    let onClose: () -> Void

    @State private var selectedRegionCode: String = "ALL"
    @State private var searchQuery: String = ""
    @State private var hoveredName: String? = nil

    private var visibleNodes: [VMProxyNodeSummary] {
      let base: [VMProxyNodeSummary]
      if selectedRegionCode == "ALL" {
        base = allNodes
      } else {
        base = buckets.first(where: { $0.code == selectedRegionCode })?.nodes ?? allNodes
      }
      let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
      guard !q.isEmpty else { return base }
      return base.filter {
        $0.name.lowercased().contains(q) || $0.type.lowercased().contains(q)
      }
    }

    var body: some View {
      VStack(spacing: 0) {
        NativeDialogHeader(
          model.L("节点", "Node"),
          onClose: onClose
        )

        VStack(alignment: .leading, spacing: 8) {
          if buckets.count > 1 {
            ScrollView(.horizontal, showsIndicators: false) {
              HStack(spacing: 6) {
                regionFilterPill(code: "ALL", label: model.L("全部 \(allNodes.count)", "All \(allNodes.count)"))
                ForEach(buckets) { b in
                  regionFilterPill(
                    code: b.code,
                    label: b.code == "OTHER" ? b.displayName : "\(b.code) \(b.displayName)"
                  )
                }
              }
            }
          }

          if allNodes.count >= 6 {
            NativeSearchField(placeholder: model.L("搜索", "Search"), text: $searchQuery)
          }

          let listHeight = min(max(CGFloat(visibleNodes.count) * 38 + 16, 84), 300)
          ScrollView(.vertical) {
            VStack(spacing: 2) {
              if visibleNodes.isEmpty {
                Text(model.L("无匹配", "No matches"))
                  .font(.ui(.callout))
                  .foregroundStyle(NativePalette.textTertiary)
                  .frame(maxWidth: .infinity)
                  .padding(.vertical, 24)
              } else {
                ForEach(visibleNodes, id: \.name) { node in
                  let isSelected = node.name == activeNodeName
                  let isHovered = hoveredName == node.name
                  Button {
                    onSelectNode(node.name)
                  } label: {
                    HStack(spacing: 8) {
                      Text(node.name)
                        .font(.ui(.body, isSelected ? .semibold : .regular))
                        .foregroundStyle(NativePalette.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.middle)

                      Spacer(minLength: 8)

                      Text(node.type)
                        .font(.ui(.subheadline).monospacedDigit())
                        .foregroundStyle(NativePalette.textTertiary)

                      if isSelected {
                        PhosphorIcon(.check, size: .md)
                          .foregroundStyle(NativePalette.success)
                      }
                    }
                    .padding(.horizontal, 12)
                    .frame(height: 36)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                      RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
                        .fill(
                          isSelected
                            ? NativePalette.surfaceSubtle
                            : (isHovered ? NativePalette.surfaceSubtle.opacity(0.6) : Color.clear)
                        )
                    )
                    .contentShape(RoundedRectangle(cornerRadius: NativeMetrics.controlRadius))
                  }
                  .buttonStyle(.plain)
                  .focusEffectDisabled()
                  .onHover { hoveredName = $0 ? node.name : (hoveredName == node.name ? nil : hoveredName) }
                }
              }
            }
            .padding(6)
          }
          .scrollContentBackground(.hidden)
          .frame(height: listHeight)
          .background(NativePalette.surface)
          .clipShape(RoundedRectangle(cornerRadius: NativeMetrics.cardRadius))
          .overlay(
            RoundedRectangle(cornerRadius: NativeMetrics.cardRadius)
              .strokeBorder(NativePalette.border, lineWidth: 1)
          )
        }
        .padding(16)

      }
      .frame(width: 440)
      .fixedSize(horizontal: false, vertical: true)
      .background(NativePalette.canvas)
    }

    private func regionFilterPill(code: String, label: String) -> some View {
      let active = selectedRegionCode == code
      return NativeFilterChip(title: label, isSelected: active) {
        selectedRegionCode = code
      }
    }
  }

  private struct ProxyLandingConfigDialog: View {
    @Bindable var model: NativeAppModel
    let proxy: VMProxyStatusResponse
    let onClose: () -> Void

    @State private var customURL: String = ""
    @State private var showCustomInput: Bool = false
    @State private var hoveredID: String? = nil

    private var currentLanding: String {
      proxy.landingProxy?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    private var candidateNodes: [VMProxyNodeSummary] {
      proxy.nodes.filter { $0.name != proxy.selectedNode }
    }

    var body: some View {
      VStack(spacing: 0) {
        NativeDialogHeader(
          model.L("落地节点", "Exit Node"),
          onClose: onClose
        )

        VStack(alignment: .leading, spacing: 12) {
          NativeSection {
            landingRow(
              id: "__none__",
              title: model.L("不使用", "None"),
              trailing: "",
              checked: currentLanding.isEmpty
            ) {
              model.updateProxy(landingProxy: "")
              onClose()
            }

            ForEach(candidateNodes, id: \.name) { node in
              NativeDivider()
              landingRow(
                id: node.name,
                title: node.name,
                trailing: node.type,
                checked: currentLanding == node.name
              ) {
                model.updateProxy(landingProxy: node.name)
                onClose()
              }
            }
          }

          NativeSection(model.L("自定义 SOCKS5", "Custom SOCKS5")) {
            HStack(spacing: 8) {
              NativeTextField("socks5://user:pass@ip:port", text: $customURL, monospaced: true) {
                applyCustom()
              }
              Button(model.L("应用", "Apply")) {
                applyCustom()
              }
              .buttonStyle(NativePrimaryButtonStyle(compact: true))
              .disabled(customURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
          }
        }
        .padding(16)

      }
      .frame(width: 448)
      .fixedSize(horizontal: false, vertical: true)
      .background(NativePalette.canvas)
      .onAppear {
        if !currentLanding.isEmpty && !proxy.nodes.contains(where: { $0.name == currentLanding }) {
          customURL = currentLanding
        }
      }
    }

    private func applyCustom() {
      let trimmed = customURL.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !trimmed.isEmpty else { return }
      model.updateProxy(landingProxy: trimmed)
      onClose()
    }

    private func landingRow(
      id: String,
      title: String,
      trailing: String,
      checked: Bool,
      action: @escaping () -> Void
    ) -> some View {
      let isHovered = hoveredID == id
      return Button(action: action) {
        HStack(spacing: 8) {
          Text(title)
            .font(.ui(.body, checked ? .semibold : .regular))
            .foregroundStyle(NativePalette.textPrimary)
            .lineLimit(1)
            .truncationMode(.middle)
          Spacer(minLength: 8)
          Text(trailing)
            .font(.ui(.subheadline).monospacedDigit())
            .foregroundStyle(NativePalette.textTertiary)
          if checked {
            PhosphorIcon(.check, size: .md)
              .foregroundStyle(NativePalette.success)
          }
        }
        .padding(.horizontal, NativeMetrics.rowPadH)
        .frame(height: 38)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
          checked
            ? NativePalette.surfaceSubtle
            : (isHovered ? NativePalette.surfaceSubtle.opacity(0.55) : Color.clear)
        )
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .focusEffectDisabled()
      .onHover { hoveredID = $0 ? id : (hoveredID == id ? nil : hoveredID) }
    }
  }

  private struct ProxySourcesDialog: View {
    @Bindable var model: NativeAppModel
    @Binding var sourceInput: String
    let onClose: () -> Void

    var body: some View {
      VStack(spacing: 0) {
        NativeDialogHeader(
          model.L("导入节点", "Import Nodes"),
          onClose: onClose
        )

        VStack(alignment: .leading, spacing: 16) {
          if !model.detectedProxySources.isEmpty {
            NativeSection(model.L("本机已有", "Found on this Mac")) {
              ForEach(Array(model.detectedProxySources.enumerated()), id: \.element.id) { idx, source in
                if idx > 0 { NativeDivider() }
                HStack(spacing: 8) {
                  VStack(alignment: .leading, spacing: 2) {
                    Text(source.appName)
                      .font(.ui(.body, .medium))
                      .foregroundStyle(NativePalette.textPrimary)
                    Text(model.shortenPath(source.configPath))
                      .font(.ui(.subheadline, mono: true))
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
                .padding(.horizontal, NativeMetrics.rowPadH)
                .padding(.vertical, 8)
              }
            }
          }

          NativeSection(model.L("订阅链接或 YAML", "Subscription or YAML")) {
            VStack(alignment: .leading, spacing: 8) {
              NativeTextField(
                model.L("链接或文件路径", "Link or file path"),
                text: $sourceInput,
                monospaced: true
              ) {
                if !sourceInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                  Task { await model.importProxy(source: sourceInput) }
                }
              }

              HStack(spacing: 8) {
                Button(model.L("选择文件…", "Choose File…")) {
                  Task {
                    await model.pickProxyYAML()
                    sourceInput = model.proxyStatus?.sourceInput ?? sourceInput
                  }
                }
                .buttonStyle(NativeSecondaryButtonStyle(compact: true))
                .disabled(model.isImportingProxy)

                Spacer()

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
                .disabled(!canImport)
              }
            }
            .padding(NativeMetrics.rowPadH)
          }
        }
        .padding(16)

      }
      .frame(width: 480)
      .fixedSize(horizontal: false, vertical: true)
      .background(NativePalette.canvas)
    }
  }

  private struct ProxySandboxEnvDialog: View {
    @Bindable var model: NativeAppModel
    let proxy: VMProxyStatusResponse
    let onClose: () -> Void

    var body: some View {
      VStack(spacing: 0) {
        NativeDialogHeader(
          model.L("沙箱时区", "Sandbox Time Zone"),
          onClose: onClose
        )

        VStack(alignment: .leading, spacing: 16) {
          NativeSection {
            NativeSettingRow(model.L("跟随出口", "Match the exit")) {
              Toggle(
                "",
                isOn: Binding(
                  get: { proxy.autoSyncTimezone },
                  set: { model.updateProxy(autoSyncTimezone: $0) }
                )
              )
              .nativeSwitchStyle()
              .labelsHidden()
            }

            if let tz = proxy.cachedRouteTimezone, !tz.isEmpty {
              NativeDivider()
              NativeSettingRow(model.L("当前", "Current")) {
                let loc = proxy.cachedRouteLocation.map { " (\($0))" } ?? ""
                Text("\(tz)\(loc)")
                  .font(.ui(.callout))
                  .monospacedDigit()
                  .foregroundStyle(NativePalette.textSecondary)
              }
            }

          }
        }
        .padding(16)

      }
      .frame(width: 440)
      .fixedSize(horizontal: false, vertical: true)
      .background(NativePalette.canvas)
    }
  }

  private struct ProxyExitDiagnosticsDialog: View {
    @Bindable var model: NativeAppModel
    let proxy: VMProxyStatusResponse
    let onClose: () -> Void

    var body: some View {
      VStack(spacing: 0) {
        NativeDialogHeader(
          model.L("出口检测", "Exit Check"),
          onClose: onClose
        )

        VStack(alignment: .leading, spacing: 16) {
          if let res = model.proxyTestResult {
            if res.ok {
              NativeSection {
                diagRow(model.L("IP 类型", "IP type")) {
                  let (label, color): (String, Color) = {
                    switch res.verdict {
                    case "clean": return (model.L("住宅", "Residential"), NativePalette.success)
                    case "datacenter": return (model.L("机房", "Datacenter"), NativePalette.warning)
                    default: return (model.L("不可用", "Blocked"), NativePalette.danger)
                    }
                  }()
                  NativeBadge(text: label, color: color)
                }
                if let ip = res.exitIP, !ip.isEmpty {
                  NativeDivider()
                  diagRow(model.L("IP", "IP")) {
                    Text(ip)
                      .font(.ui(.callout, mono: true))
                      .foregroundStyle(NativePalette.textPrimary)
                      .textSelection(.enabled)
                  }
                }
                if let isp = res.isp, !isp.isEmpty {
                  NativeDivider()
                  diagRow("ISP") {
                    Text("\(isp)\(res.asn.map { " · \($0)" } ?? "")")
                      .font(.ui(.callout))
                      .foregroundStyle(NativePalette.textSecondary)
                      .lineLimit(1)
                      .truncationMode(.tail)
                  }
                }
                if let eq = res.dualExitConsistent {
                  NativeDivider()
                  diagRow(model.L("Cloudflare 出口", "Cloudflare exit")) {
                    Text(
                      eq
                        ? model.L("相同", "Same")
                        : model.L("不同（\(res.cloudflareExitIP ?? "—")）", "Different (\(res.cloudflareExitIP ?? "—"))")
                    )
                    .font(.ui(.callout, .medium))
                    .foregroundStyle(eq ? NativePalette.success : NativePalette.warning)
                  }
                }
                NativeDivider()
                diagRow("DNS") { latencyLabel(res.dnsLatencyMs) }
                NativeDivider()
                diagRow("HTTP") { latencyLabel(res.httpLatencyMs) }
                NativeDivider()
                diagRow("API") { latencyLabel(res.apiLatencyMs) }
              }
            } else {
              NativeSection {
                Text(res.error ?? model.L("连接失败", "Can't connect"))
                  .font(.ui(.callout, mono: true))
                  .foregroundStyle(NativePalette.danger)
                  .textSelection(.enabled)
                  .padding(NativeMetrics.rowPadH)
              }
            }
          } else {
            NativeSection {
              NativeEmptyCardRow(text: model.L("还没有结果", "No results yet"))
            }
          }
        }
        .padding(16)

        NativeDialogFooter {
          Button {
            Task { await model.testProxy() }
          } label: {
            if model.isTestingProxy {
              HStack(spacing: 6) {
                ProgressView().controlSize(.mini)
                Text(model.L("测试中…", "Testing…"))
              }
            } else {
              Text(model.L("再测一次", "Test Again"))
            }
          }
          .buttonStyle(NativeSecondaryButtonStyle())
          .disabled(model.isTestingProxy || proxy.nodes.isEmpty)
        }
      }
      .frame(width: 448)
      .fixedSize(horizontal: false, vertical: true)
      .background(NativePalette.canvas)
    }

    private func diagRow<Content: View>(_ label: String, @ViewBuilder value: () -> Content) -> some View {
      HStack(spacing: 8) {
        Text(label)
          .font(.ui(.body, .medium))
          .foregroundStyle(NativePalette.textPrimary)
        Spacer(minLength: 8)
        value()
      }
      .padding(.horizontal, NativeMetrics.rowPadH)
      .frame(minHeight: 36)
    }

    private func latencyLabel(_ ms: Int?) -> some View {
      Text(ms.map { "\($0) ms" } ?? "—")
        .font(.ui(.callout, .medium))
        .monospacedDigit()
        .foregroundStyle(ms == nil ? NativePalette.textTertiary : NativePalette.textPrimary)
    }
  }

  struct ProjectSettingsSheet: View {
    @Bindable var model: NativeAppModel
    @Environment(\.dismiss) private var dismiss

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

        let isLocalMode = model.project?.settings.agent?.executionMode == .local
        NativeUnderlineTabBar(
          selection: $model.projectSettingsTab,
          options: [
            .init(value: .runtime, title: model.L("常规", "General")),
            .init(
              value: .files,
              title: isLocalMode
                ? model.L("环境变量", "Environment")
                : model.L("文件与变量", "Files & Variables")
            ),
            .init(
              value: .identity,
              title: isLocalMode
                ? model.L("网络与身份", "Network & Identity")
                : model.L("隐私与身份", "Privacy & Identity")
            ),
            .init(
              value: .tools,
              title: isLocalMode
                ? model.L("启动参数", "Arguments")
                : model.L("高级", "Advanced")
            ),
            .init(value: .json, title: "JSON"),
          ],
          horizontalPadding: NativeMetrics.dialogPadding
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
          .nativeContentSwap(model.projectSettingsTab)
          .padding(16)
          .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .scrollContentBackground(.hidden)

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
        zhTitle: "完整开发环境（推荐）",
        enTitle: "Full toolset (recommended)"
      ),
      PresetImage(
        ref: "ubuntu:24.04",
        zhTitle: "Ubuntu 24.04",
        enTitle: "Ubuntu 24.04"
      ),
      PresetImage(
        ref: "debian:bookworm",
        zhTitle: "Debian 12",
        enTitle: "Debian 12"
      ),
      PresetImage(
        ref: "node:24-bookworm",
        zhTitle: "Node.js 24",
        enTitle: "Node.js 24"
      ),
      PresetImage(
        ref: "python:3.12-bookworm",
        zhTitle: "Python 3.12",
        enTitle: "Python 3.12"
      ),
      PresetImage(
        ref: "golang:1.24-bookworm",
        zhTitle: "Go 1.24",
        enTitle: "Go 1.24"
      ),
      PresetImage(
        ref: "rust:1-bookworm",
        zhTitle: "Rust",
        enTitle: "Rust"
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
      let mode = currentAgent.executionMode ?? .vm
      if mode == .local {
        parts.append("--local")
        let fence = currentAgent.localNetworkFence ?? .proxyOnly
        if fence != .proxyOnly {
          parts.append("--local-network \(fence.rawValue)")
        }
      }
      let prof = currentAgent.profile?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
      if !prof.isEmpty && prof != "default" {
        parts.append("--profile \(prof)")
      }
      if mode == .vm {
        if let cpus = currentAgent.cpus, cpus != 4 {
          parts.append("--cpus \(cpus)")
        }
        if let mem = currentAgent.memoryMiB, mem != 4096 {
          parts.append("--memory \(mem)")
        }
        if let img = currentAgent.image, !img.isEmpty, img != SharedOptions.defaultImage {
          parts.append("--image \(img)")
        }
      }
      parts.append(selectedDefaultAgentID)
      return parts.joined(separator: " ")
    }

    var body: some View {
      let execMode = currentAgent.executionMode ?? .vm
      let fenceMode = currentAgent.localNetworkFence ?? .proxyOnly

      VStack(alignment: .leading, spacing: NativeMetrics.sectionSpacing) {
        NativeSection {
          NativeSettingRow(
            model.L("运行模式", "Execution mode"),
            subtitle: execMode == .local
              ? model.L("原生磁盘/Xcode 速度 + Seatbelt 围栏", "Native disk & Xcode speed + Seatbelt fence")
              : model.L("完整 Linux 容器隔离", "Full Linux container isolation")
          ) {
            NativeSegmentedControl(
              selection: Binding(
                get: { execMode },
                set: { newMode in
                  var s = currentSettings
                  var a = s.agent ?? ProjectSettings.AgentSettings()
                  a.executionMode = newMode == .vm ? nil : newMode
                  if newMode == .vm { a.localNetworkFence = nil }
                  s.agent = a
                  model.saveProjectSettings(s)
                }
              ),
              options: [
                .init(value: ExecutionMode.local, title: model.L("本地极速", "Local Fast")),
                .init(value: ExecutionMode.vm, title: model.L("隔离 VM", "Isolated VM")),
              ]
            )
          }

          if execMode == .local {
            NativeDivider()

            NativeSettingRow(
              model.L("网络围栏", "Network fence"),
              subtitle: model.L("拦截子进程直连外网，防宿主 IP 泄漏", "Blocks direct outbound IPs to prevent host IP leaks")
            ) {
              NativeSegmentedControl(
                selection: Binding(
                  get: { fenceMode },
                  set: { newFence in
                    var s = currentSettings
                    var a = s.agent ?? ProjectSettings.AgentSettings()
                    a.localNetworkFence = newFence == .proxyOnly ? nil : newFence
                    s.agent = a
                    model.saveProjectSettings(s)
                  }
                ),
                options: [
                  .init(value: LocalNetworkFenceMode.strict, title: model.L("标准", "Standard")),
                  .init(value: LocalNetworkFenceMode.proxyOnly, title: model.L("极致", "Max")),
                  .init(value: LocalNetworkFenceMode.off, title: model.L("无围栏", "Off")),
                ]
              )
            }

            NativeDivider()

            NativeSettingRow(
              model.L("隐私加固", "Privacy hardening"),
              subtitle: model.L("拦截硬件 UUID / 敏感目录 / 宿主机 Keychain 与 IPC 逃逸", "Blocks hardware UUID, ~/.ssh, host Keychain, and LaunchServices escapes")
            ) {
              NativeSegmentedControl(
                selection: Binding(
                  get: { currentAgent.localPrivacy ?? .standard },
                  set: { newPrivacy in
                    var s = currentSettings
                    var a = s.agent ?? ProjectSettings.AgentSettings()
                    a.localPrivacy = newPrivacy == .standard ? nil : newPrivacy
                    s.agent = a
                    model.saveProjectSettings(s)
                  }
                ),
                options: [
                  .init(value: LocalPrivacyMode.standard, title: model.L("标准", "Standard")),
                  .init(value: LocalPrivacyMode.hardened, title: model.L("加固", "Hardened")),
                  .init(value: LocalPrivacyMode.paranoid, title: model.L("偏执", "Paranoid")),
                ]
              )
            }
          }

          NativeDivider()

          NativeSettingRow(model.L("默认 AI", "Default AI")) {
            HStack(spacing: 6) {
              ForEach(model.orderedAgents.prefix(4)) { agent in
                let active = selectedDefaultAgentID == agent.id
                Button {
                  saveDefaultAgent(agent.id)
                } label: {
                  HStack(spacing: 6) {
                    AgentBrandBadge(agentId: agent.id, size: 16)
                    Text(shortAgentTitle(agent))
                      .font(.ui(.subheadline, active ? .semibold : .medium))
                      .foregroundStyle(active ? NativePalette.textPrimary : NativePalette.textSecondary)
                  }
                  .padding(.horizontal, 8)
                  .frame(height: NativeMetrics.controlHeightSmall)
                  .background(
                    RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
                      .fill(active ? NativePalette.accentSubtle : NativePalette.surface)
                  )
                  .overlay(
                    RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
                      .strokeBorder(active ? NativePalette.accentBorder : NativePalette.border, lineWidth: 1)
                  )
                }
                .buttonStyle(.plain)
              }
            }
          }

          if execMode == .vm {
            NativeDivider()

            NativeSettingRow(model.L("系统镜像", "Image")) {
              NativeDropdown(
                selection: imageBinding,
                options: imageDropdownOptions,
                dialogTitle: model.L("系统镜像", "Image")
              )
              .frame(width: 268)
            }

            if showCustomImageInput {
              NativeDivider()
              HStack(spacing: 8) {
                NativeTextField(
                  model.L("如 ubuntu:24.04", "e.g. ubuntu:24.04"),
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
              .padding(.vertical, 8)
              .background(NativePalette.surfaceSubtle.opacity(0.5))
            }

            NativeDivider()

            NativeSettingRow(model.L("CPU 与内存", "CPU & Memory")) {
              HStack(spacing: 8) {
                NativeDropdown(
                  selection: cpuBinding,
                  options: cpuDropdownOptions,
                  dialogTitle: model.L("CPU", "CPU")
                )
                .frame(width: 130)
                NativeDropdown(
                  selection: memBinding,
                  options: memDropdownOptions,
                  dialogTitle: model.L("内存", "Memory")
                )
                .frame(width: 130)
              }
            }
          }

          NativeDivider()

          NativeSettingRow(
            model.L("账号", "Account"),
            subtitle: model.activeProfileIdentity?.boundCountryCode.map { cc in
              model.L("地区 \(cc.uppercased())", "Region \(cc.uppercased())")
            }
          ) {
            NativeDropdown(
              selection: profileBinding,
              options: profileDropdownOptions,
              leadingIcon: "person.crop.circle",
              dialogTitle: model.L("账号", "Account")
            )
            .frame(width: 268)
          }
        }

        NativeSection(model.L("对应命令", "Same as running")) {
          HStack(spacing: 8) {
            Text(cliPreviewCommand)
              .font(.ui(.callout, mono: true))
              .foregroundStyle(NativePalette.textPrimary)
              .textSelection(.enabled)
              .lineLimit(1)
              .truncationMode(.middle)
              .frame(maxWidth: .infinity, alignment: .leading)

            Button {
              model.copyText(cliPreviewCommand, toastMessage: model.L("已复制", "Copied"))
            } label: {
              NativeButtonLabel(model.L("复制", "Copy"), symbol: .copy)
            }
            .buttonStyle(NativeRowActionButtonStyle(subtle: true))
          }
          .padding(.horizontal, NativeMetrics.rowPadH)
          .padding(.vertical, 8)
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
      model.saveProjectSettings(s, toastMessage: model.L("镜像已更新", "Image updated"))
      showCustomImageInput = false
    }

    private var imageDropdownOptions: [NativeDropdown<String>.Option] {
      let localRefs = Set(
        (model.images?.images ?? [])
          .filter { !$0.isSystemImage }
          .map(\.reference)
      )
      let downloadedSuffix = model.L(" · 已下载", " · Downloaded")
      var options: [NativeDropdown<String>.Option] = []
      var seen: Set<String> = ["", SharedOptions.defaultImage]

      let defaultHasLocal = localRefs.contains(SharedOptions.defaultImage)
      options.append(
        .init(
          value: "",
          title: model.L("精简（默认）", "Minimal (default)")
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
        options.append(.init(value: cur, title: cur + model.L("（自定义）", " (custom)")))
      }

      options.append(
        .init(
          value: Self.customImageSentinel,
          title: model.L("其他镜像…", "Other Image…")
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
          model.saveProjectSettings(s, toastMessage: model.L("镜像已更新", "Image updated"))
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

    private var profileDropdownOptions: [NativeDropdown<String>.Option] {
      var existing = (model.profiles?.profiles.map(\.name) ?? []).filter { $0 != "default" }
      if let cur = currentAgent.profile, !cur.isEmpty, cur != "default", !existing.contains(cur) {
        existing.append(cur)
      }
      var opts: [NativeDropdown<String>.Option] = [.init(value: "", title: "default")]
      opts += existing.map { .init(value: $0, title: $0) }
      opts.append(
        .init(
          value: "__open_account_wizard__",
          title: model.L("新建账号…", "New Account…")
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
          a.profile = newValue.isEmpty ? nil : newValue
          s.agent = a
          model.saveProjectSettings(s)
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

    private var isLocalMode: Bool {
      currentSettings.agent?.executionMode == .local
    }

    var body: some View {
      VStack(alignment: .leading, spacing: NativeMetrics.sectionSpacing) {
        if !isLocalMode {
          NativeSection {
            VStack(alignment: .leading, spacing: 8) {
              Text(model.L("对 AI 隐藏", "Hidden from the AI"))
                .font(.ui(.callout, .medium))
                .foregroundStyle(NativePalette.textPrimary)

              NativeTokenListEditor(
                items: $excludesList,
                placeholder: model.L("如 .env", "e.g. .env"),
                addLabel: model.L("添加", "Add"),
                onChange: { saveNow(showToast: false) }
              )
            }
            .padding(.horizontal, NativeMetrics.rowPadH)
            .padding(.vertical, NativeMetrics.rowPadV)

            NativeDivider()

            VStack(alignment: .leading, spacing: 8) {
              Text(model.L("额外共享的文件夹", "Extra shared folders"))
                .font(.ui(.callout, .medium))
                .foregroundStyle(NativePalette.textPrimary)

              NativeTokenListEditor(
                items: $mountsList,
                placeholder: model.L("如 ~/Downloads/资料", "e.g. ~/Downloads/docs"),
                addLabel: model.L("添加", "Add"),
                pickFolderLabel: model.L("选择…", "Choose…"),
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
              NativeDivider()
              HStack(spacing: 8) {
                PhosphorIcon(.warning, size: .md)
                  .foregroundStyle(NativePalette.warning)
                Text(
                  model.L(
                    "\(sensitiveMountWarnings.joined(separator: "、")) 可能包含本机凭证",
                    "\(sensitiveMountWarnings.joined(separator: ", ")) may contain credentials"
                  )
                )
                .font(.ui(.subheadline))
                .foregroundStyle(NativePalette.textPrimary)
                Spacer()
              }
              .padding(.horizontal, NativeMetrics.rowPadH)
              .padding(.vertical, 8)
              .background(NativePalette.warning.opacity(0.08))
            }

            NativeDivider()

            NativeSettingRow(model.L("沙箱内路径", "Path in the sandbox")) {
              NativeDropdown(
                selection: mountSchemeBinding,
                options: [
                  .init(value: "", title: "/workspace"),
                  .init(value: "host", title: model.L("与 Mac 相同", "Same as on this Mac")),
                ],
                dialogTitle: model.L("沙箱内路径", "Path in the sandbox")
              )
              .frame(width: NativeMetrics.controlWidth)
            }
          }
        }

        NativeSection(
          model.L("环境变量", "Environment variables"),
          headerTrailing: {
            Button {
              envPairs.append(EnvPair(key: "", val: ""))
            } label: {
              NativeButtonLabel(model.L("添加", "Add"), symbol: .plus)
            }
            .buttonStyle(NativeSecondaryButtonStyle(compact: true))
          }
        ) {
          if envPairs.isEmpty {
            NativeEmptyCardRow(text: model.L("无", "None"))
          } else {
            ForEach($envPairs) { $pair in
              if pair.id != envPairs.first?.id { NativeDivider() }
              HStack(spacing: 8) {
                NativeTextField("KEY", text: $pair.key, monospaced: true) {
                  saveNow(showToast: true)
                }
                .frame(width: 190)
                .onChange(of: pair.key) { _, _ in scheduleAutoSave() }

                Text("=")
                  .font(.ui(.callout, mono: true))
                  .foregroundStyle(NativePalette.textSecondary)

                NativeTextField("VALUE", text: $pair.val, monospaced: true) {
                  saveNow(showToast: true)
                }
                .onChange(of: pair.val) { _, _ in scheduleAutoSave() }

                Button(role: .destructive) {
                  envPairs.removeAll { $0.id == pair.id }
                  saveNow(showToast: false)
                } label: {
                  PhosphorIcon(.minusCircle, size: .md)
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
      .onDisappear { flushPendingSave() }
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
      autoSaveTask = nil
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

    /// Closing the dialog right after typing must not drop the last edit.
    private func flushPendingSave() {
      guard autoSaveTask != nil else { return }
      saveNow(showToast: false)
    }

    private func saveNow(showToast: Bool) {
      autoSaveTask?.cancel()
      autoSaveTask = nil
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
        // "workspace" is the default, so an explicit value reads as the default choice.
        get: { currentSettings.agent?.mountPathScheme == .host ? "host" : "" },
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

    private var isLocalMode: Bool {
      currentSettings.agent?.executionMode == .local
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

        NativeSection {
          NativeSettingRow(model.L("遥测", "Telemetry")) {
            NativeDropdown(
              selection: Binding(
                get: { telemetryMode },
                set: { newValue in
                  telemetryMode = newValue
                  saveNow(showToast: false)
                }
              ),
              options: isLocalMode
                ? [
                  .init(value: "default", title: model.L("不处理（本地推荐：全量走代理）", "Default (recommended: all via proxy)")),
                  .init(value: "minimal", title: model.L("精简", "Minimal")),
                  .init(value: "silent", title: model.L("全部拦截", "Block all")),
                ]
                : [
                  .init(value: "minimal", title: model.L("精简（推荐）", "Minimal (recommended)")),
                  .init(value: "silent", title: model.L("全部拦截", "Block all")),
                  .init(value: "default", title: model.L("不处理", "Leave as is")),
                ],
              dialogTitle: model.L("遥测", "Telemetry")
            )
            .frame(width: NativeMetrics.controlWidth)
          }

          NativeDivider()

          NativeSettingRow(
            model.L("地区不符时不启动", "Don't start in the wrong region")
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
            .nativeSwitchStyle()
            .labelsHidden()
          }

          NativeDivider()

          NativeSettingRow(
            model.L("在本机记录 OTel 事件", "Record OTel events on this Mac"),
            subtitle: model.L(
              "仅写入本机监控日志，不外发（记录 Token、费用与工具调用）",
              "Local-only monitor log for tokens, cost, and tool calls"
            )
          ) {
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
            .nativeSwitchStyle()
            .labelsHidden()
          }
        }

        NativeSection(
          isLocalMode
            ? model.L("进程环境身份", "Process locale & timezone")
            : model.L("VM 身份", "VM identity"),
          headerTrailing: {
            Button {
              Task { await autoMatchFromRoute() }
            } label: {
              if model.isDetectingPersona {
                HStack(spacing: 6) {
                  ProgressView().controlSize(.mini)
                  Text(model.L("匹配中…", "Matching…"))
                }
              } else {
                NativeButtonLabel(model.L("匹配出口", "Match Exit"), symbol: .globe)
              }
            }
            .buttonStyle(NativeSecondaryButtonStyle(compact: true))
            .disabled(model.isDetectingPersona)
          }
        ) {
          if !isLocalMode {
            NativeSettingRow(model.L("主机名", "Hostname")) {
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
                  PhosphorIcon(.shuffle, size: .md)
                }
                .buttonStyle(NativeIconButtonStyle())
                .focusEffectDisabled()
                .help(model.L("随机", "Randomize"))
              }
            }

            NativeDivider()
          }

          NativeSettingRow(model.L("时区", "Time zone")) {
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

          NativeDivider()

          NativeSettingRow(model.L("语言区域", "Locale")) {
            NativeTextField("en_US.UTF-8", text: $locale, monospaced: true) {
              saveNow(showToast: true)
            }
            .frame(width: NativeMetrics.controlWidth)
            .onChange(of: locale) { _, _ in scheduleAutoSave() }
          }

          if !isLocalMode, let pid = model.activeProfileIdentity {
            NativeDivider()
            NativeSettingRow(
              model.L("设备 ID", "Device ID"),
              subtitle: "\(String(pid.machineId.prefix(16)))… · \(pid.guestMACString)"
            ) {
              Button(model.L("重置", "Reset")) {
                model.resetActiveProfileIdentity()
              }
              .buttonStyle(NativeSecondaryButtonStyle(compact: true))
            }
          }
        }

        NativeSection {
          NativeSettingRow(model.L("此项目的 SOCKS5", "SOCKS5 for this project")) {
            NativeTextField("socks5://127.0.0.1:1080", text: $socks5Proxy, monospaced: true) {
              saveNow(showToast: true)
            }
            .frame(width: NativeMetrics.controlWidth)
            .onChange(of: socks5Proxy) { _, _ in scheduleAutoSave() }
          }

          if !socks5Proxy.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            NativeDivider()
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
      .onDisappear { flushPendingSave() }
    }

    private func loadFromModel() {
      autoSaveTask?.cancel()
      autoSaveTask = nil
      isLoading = true
      let a = currentSettings.agent
      hostname = a?.hostname ?? ""
      timezone = a?.timezone ?? ""
      locale = a?.locale ?? ""
      socks5Proxy = a?.socks5Proxy ?? ""
      socks5Dns = a?.socks5Dns ?? ""
      if let mode = a?.telemetryMode, !mode.isEmpty {
        telemetryMode = mode
      } else if a?.executionMode == .local && a?.disableTelemetry == nil {
        telemetryMode = "default"
      } else {
        telemetryMode = (a?.disableTelemetry ?? true) ? "minimal" : "default"
      }
      strictRegionGuard = a?.strictRegionGuard ?? false
      captureLocalOTel = a?.captureLocalOTel ?? (a?.executionMode == .local)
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

    /// Closing the dialog right after typing must not drop the last edit.
    private func flushPendingSave() {
      guard autoSaveTask != nil else { return }
      saveNow(showToast: false)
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
      autoSaveTask = nil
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
      a.captureLocalOTel = captureLocalOTel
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
    @State private var legacyHostBinaries: [HostBinaryMapping] = []
    @State private var legacyAllowHostExec = false
    @State private var isLoading = false
    @State private var autoSaveTask: Task<Void, Never>?

    private var currentSettings: ProjectSettings {
      model.project?.settings ?? ProjectSettings()
    }

    private var isLocalMode: Bool {
      currentSettings.agent?.executionMode == .local
    }

    private var hasLegacyHostBridgeConfig: Bool {
      !legacyHostBinaries.isEmpty || legacyAllowHostExec
    }

    var body: some View {
      VStack(alignment: .leading, spacing: NativeMetrics.sectionSpacing) {
        if !isLocalMode {
          HostMCPSummaryCard(model: model) {
            model.isShowingProjectSettings = false
            model.openHostMCP(.overview)
          }

          if hasLegacyHostBridgeConfig {
            NativeSection {
              HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                  Text(model.L("旧版 host-exec 设置", "Old host-exec settings"))
                    .font(.ui(.callout, .medium))
                    .foregroundStyle(NativePalette.textPrimary)
                  if !legacyHostBinaries.isEmpty {
                    Text(
                      legacyHostBinaries
                        .map { URL(fileURLWithPath: $0.containerPath).lastPathComponent }
                        .joined(separator: ", ")
                    )
                    .font(.ui(.subheadline, mono: true))
                    .foregroundStyle(NativePalette.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                  }
                }

                Spacer(minLength: 8)

                Button(model.L("移除", "Remove")) {
                  clearLegacyHostBridge()
                }
                .buttonStyle(NativeSecondaryButtonStyle(compact: true))
              }
              .padding(.horizontal, NativeMetrics.rowPadH)
              .padding(.vertical, 8)
            }
          }
        }

        NativeSection {
          if !isLocalMode {
            NativeSettingRow(model.L("本机 HTTP MCP", "HTTP MCP on this Mac")) {
              NativeTextField("http://127.0.0.1:3425", text: $mcpUpstream, monospaced: true) {
                saveNow(showToast: true)
              }
              .frame(width: NativeMetrics.controlWidth)
              .onChange(of: mcpUpstream) { _, _ in scheduleAutoSave() }
            }

            if !mcpUpstream.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
              NativeDivider()
              NativeSettingRow(model.L("VM 内端口和主机名", "Port and host name in VM")) {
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

            NativeDivider()
          }

          VStack(alignment: .leading, spacing: 6) {
            Text(model.L("默认参数", "Default arguments"))
              .font(.ui(.callout, .medium))
              .foregroundStyle(NativePalette.textPrimary)
            NativeTokenListEditor(
              items: $defaultArgsList,
              placeholder: model.L("如 --model", "e.g. --model"),
              addLabel: model.L("添加", "Add"),
              onChange: { saveNow(showToast: false) }
            )
          }
          .padding(.horizontal, NativeMetrics.rowPadH)
          .padding(.vertical, NativeMetrics.rowPadV)

          NativeDivider()

          VStack(alignment: .leading, spacing: 6) {
            Text(model.L("始终附加的参数", "Always add"))
              .font(.ui(.callout, .medium))
              .foregroundStyle(NativePalette.textPrimary)
            NativeTokenListEditor(
              items: $additionalArgsList,
              placeholder: model.L("如 --verbose", "e.g. --verbose"),
              addLabel: model.L("添加", "Add"),
              onChange: { saveNow(showToast: false) }
            )
          }
          .padding(.horizontal, NativeMetrics.rowPadH)
          .padding(.vertical, NativeMetrics.rowPadV)

          if !isLocalMode {
            NativeDivider()

            NativeSettingRow(model.L("启动脚本", "Startup script")) {
              NativeTextField(".agentc/bootstrap.sh", text: $bootstrap, monospaced: true) {
                saveNow(showToast: true)
              }
              .frame(width: NativeMetrics.controlWidth)
              .onChange(of: bootstrap) { _, _ in scheduleAutoSave() }
            }

            NativeDivider()

            NativeSettingRow(model.L("使用镜像的 ENTRYPOINT", "Use the image's entrypoint")) {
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
              .nativeSwitchStyle()
            }

            NativeDivider()

            NativeSettingRow(model.L("ACP 桥接本机 Stdio MCP", "Bridge stdio MCP over ACP")) {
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
              .nativeSwitchStyle()
            }

            NativeDivider()

            NativeSettingRow(model.L("Docker 运行时", "Docker runtime")) {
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
      }
      .onChange(of: model.project?.workspacePath) { _, _ in
        loadFromModel()
      }
      .onChange(of: model.project?.settings) { _, _ in
        loadFromModel()
      }
      .onDisappear { flushPendingSave() }
    }

    private func loadFromModel() {
      autoSaveTask?.cancel()
      autoSaveTask = nil
      isLoading = true
      let a = currentSettings.agent
      legacyHostBinaries = a?.hostBinaries ?? []
      legacyAllowHostExec = a?.allowHostCommandRequests == true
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

    private func clearLegacyHostBridge() {
      legacyHostBinaries = []
      legacyAllowHostExec = false
      var s = currentSettings
      var a = s.agent ?? ProjectSettings.AgentSettings()
      a.hostBinaries = nil
      a.allowHostCommandRequests = nil
      a.hostCommandApprovalPolicy = nil
      s.agent = a
      model.saveProjectSettings(
        s,
        toastMessage: model.L("已移除，改用宿主机 MCP", "Removed. Host MCP is used instead")
      )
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

    /// Closing the dialog right after typing must not drop the last edit.
    private func flushPendingSave() {
      guard autoSaveTask != nil else { return }
      saveNow(showToast: false)
    }

    private func saveNow(showToast: Bool) {
      autoSaveTask?.cancel()
      autoSaveTask = nil
      var s = currentSettings
      var a = s.agent ?? ProjectSettings.AgentSettings()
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
            .font(.ui(.subheadline, mono: true))
            .foregroundStyle(NativePalette.textSecondary)
          Spacer()
          if let path = model.project?.settingsPath, !path.isEmpty {
            Button {
              model.revealPath(path)
            } label: {
              PhosphorIcon(.folderSimple, size: .md)
            }
            .buttonStyle(NativeIconButtonStyle(compact: true))
            .help(model.L("在访达中显示", "Reveal in Finder"))
          }
          Button {
            model.copyText(model.project?.rawJSON ?? "{}", toastMessage: model.L("已复制", "Copied"))
          } label: {
            PhosphorIcon(.copy, size: .md)
          }
          .buttonStyle(NativeIconButtonStyle(compact: true))
          .help(model.L("复制", "Copy"))
        }

        NativeSection {
          Text(model.project?.rawJSON ?? "{}")
            .font(.ui(.callout, mono: true))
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
            .init(value: .appearance, title: model.L("主题", "Theme")),
            .init(value: .images, title: model.L("镜像", "Images")),
            .init(
              value: .about,
              title: model.availableUpdate != nil
                ? model.L("关于 · 有更新", "About · Update")
                : model.L("关于", "About")
            ),
          ],
          horizontalPadding: NativeMetrics.dialogPadding
        )
        .background(NativePalette.surface)

        ScrollView(.vertical) {
          Group {
            switch model.preferencesTab {
            case .general:
              generalTabContent
            case .appearance:
              appearanceTabContent
            case .images:
              imagesTabContent
            case .about:
              aboutTabContent
            }
          }
          .nativeContentSwap(model.preferencesTab)
          .padding(16)
          .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .scrollContentBackground(.hidden)

      }
      .frame(width: 580, height: 528)
      .background(NativePalette.canvas)
      .preferredColorScheme(model.appearanceMode.preferredColorScheme)
      .id(model.themeRevision)
      .alert(
        model.L("删除未使用的镜像？", "Remove unused images?"),
        isPresented: $showPruneImagesAlert
      ) {
        Button(model.L("删除", "Remove"), role: .destructive) {
          let refs = unusedImages.map(\.reference)
          Task { await model.pruneUnusedImages(references: refs) }
        }
        Button(model.L("取消", "Cancel"), role: .cancel) {}
      } message: {
        Text(
          model.L(
            "可释放 \(formatBytesShort(reclaimableImageBytes))。需要时会重新下载。",
            "Frees \(formatBytesShort(reclaimableImageBytes)). They download again when needed."
          )
        )
      }
    }

    private var generalTabContent: some View {
      VStack(alignment: .leading, spacing: NativeMetrics.sectionSpacing) {
        NativeSection {
          NativeSettingRow(model.L("语言", "Language")) {
            NativeSegmentedControl(
              selection: $model.isChinese,
              options: [
                .init(value: true, title: "中文"),
                .init(value: false, title: "English"),
              ]
            )
          }

          NativeDivider()

          NativeSettingRow(model.L("在程序坞显示", "Show in Dock")) {
            Toggle(
              "",
              isOn: Binding(
                get: { model.showsDockIcon },
                set: { model.setShowsDockIcon($0) }
              )
            )
            .labelsHidden()
            .nativeSwitchStyle()
          }

          if let login = model.launchAtLogin, login.available {
            NativeDivider()
            NativeSettingRow(
              model.L("登录时打开", "Open at login"),
              subtitle: login.requiresApproval
                ? model.L("请在系统设置 → 登录项中允许", "Allow it in System Settings → Login Items")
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
              .nativeSwitchStyle()
            }
          }

          NativeDivider()

          NativeSettingRow(model.L("终端", "Terminal")) {
            NativeDropdown(
              selection: Binding(
                get: { model.terminals?.selectedTerminal ?? "terminal" },
                set: { model.selectTerminal(id: $0) }
              ),
              options: (model.terminals?.terminals ?? []).filter(\.installed).map {
                .init(
                  value: $0.id,
                  title: $0.id == "copy" ? model.L("只复制命令", "Copy the command") : $0.name
                )
              },
              leadingIcon: "apple.terminal",
              placeholder: "Terminal",
              dialogTitle: model.L("终端", "Terminal")
            )
            .frame(width: 200)
          }

          NativeDivider()

          NativeSettingRow(
            model.L("agentc 命令", "agentc command"),
            subtitle: {
              guard let cli = model.cliStatus else { return nil }
              if cli.installed && cli.inShellPath {
                return "~/.local/bin/agentc"
              }
              if cli.installed {
                return model.L("不在 PATH 中", "Not in your PATH")
              }
              return model.L("未安装", "Not installed")
            }()
          ) {
            if let cli = model.cliStatus {
              if !cli.installed {
                Button(model.L("安装", "Install")) {
                  model.installCLILink()
                }
                .buttonStyle(NativeSecondaryButtonStyle(compact: true))
              } else if !cli.inShellPath {
                Button(model.L("加入 PATH", "Add to PATH")) {
                  model.addCLIToShellProfile()
                }
                .buttonStyle(NativeSecondaryButtonStyle(compact: true))
              } else {
                NativeBadge(text: model.L("已就绪", "Ready"), color: NativePalette.success)
              }
            } else {
              Text("~/.local/bin/agentc")
                .font(.ui(.callout, mono: true))
                .foregroundStyle(NativePalette.textTertiary)
            }
          }

          NativeDivider()

          NativeSettingRow(model.L("设置清单", "Setup checklist")) {
            Button(model.L("显示", "Show")) {
              model.reopenReadinessGuide()
            }
            .buttonStyle(NativeSecondaryButtonStyle(compact: true))
          }
        }
      }
    }

    private var appearanceTabContent: some View {
      let hasRex = NativeThemeStore.detectRexThemeSelection() != nil
      let columns = [
        GridItem(.flexible(), spacing: 8),
        GridItem(.flexible(), spacing: 8),
      ]

      return VStack(alignment: .leading, spacing: NativeMetrics.sectionSpacing) {
        NativeSection(
          model.L("外观模式", "Appearance"),
          headerTrailing: {
            if hasRex {
              Button {
                model.syncThemeFromRex()
              } label: {
                HStack(spacing: 4) {
                  PhosphorIcon(.arrowsClockwise, size: .sm)
                  Text(model.L("同步 Rex 主题", "Sync from Rex"))
                }
              }
              .buttonStyle(NativeRowActionButtonStyle(subtle: true))
            }
          }
        ) {
          NativeSettingRow(
            model.L("明暗外观", "Interface style"),
            subtitle: model.L(
              "浅色与深色分别使用独立 Rex 主题，切换即时生效",
              "Separate Rex themes for light and dark, applied live"
            )
          ) {
            NativeSegmentedControl(
              selection: Binding(
                get: { model.appearanceMode },
                set: { model.setAppearanceMode($0) }
              ),
              options: [
                .init(value: NativeAppearanceMode.system, title: model.L("跟随系统", "System")),
                .init(value: NativeAppearanceMode.light, title: model.L("浅色", "Light")),
                .init(value: NativeAppearanceMode.dark, title: model.L("深色", "Dark")),
              ]
            )
          }
        }

        VStack(alignment: .leading, spacing: 8) {
          Text(model.L("深色主题（Rex 预设）", "Dark Theme (Rex Presets)"))
            .font(.ui(.subheadline, .semibold))
            .foregroundStyle(NativePalette.textSecondary)

          LazyVGrid(columns: columns, spacing: 8) {
            ForEach(NativeThemeSpec.darkThemes) { spec in
              themeSwatchCard(
                spec: spec,
                isSelected: model.darkThemeID == spec.id
              ) {
                model.setDarkTheme(id: spec.id)
              }
            }
          }
        }

        VStack(alignment: .leading, spacing: 8) {
          Text(model.L("浅色主题（Rex 预设）", "Light Theme (Rex Presets)"))
            .font(.ui(.subheadline, .semibold))
            .foregroundStyle(NativePalette.textSecondary)

          LazyVGrid(columns: columns, spacing: 8) {
            ForEach(NativeThemeSpec.lightThemes) { spec in
              themeSwatchCard(
                spec: spec,
                isSelected: model.lightThemeID == spec.id
              ) {
                model.setLightTheme(id: spec.id)
              }
            }
          }
        }
      }
    }

    private func themeSwatchCard(
      spec: NativeThemeSpec,
      isSelected: Bool,
      action: @escaping () -> Void
    ) -> some View {
      Button(action: action) {
        HStack(spacing: 8) {
          // Mini 3-layer Rex preview (sidebar + canvas + raised surface + accent dot)
          HStack(spacing: 0) {
            NativePalette.swatchColor(spec.sidebar)
              .frame(width: 12)
            ZStack(alignment: .bottomTrailing) {
              NativePalette.swatchColor(spec.canvas)
              RoundedRectangle(cornerRadius: NativeMetrics.barRadius)
                .fill(NativePalette.swatchColor(spec.surface))
                .padding(4)
              Circle()
                .fill(NativePalette.swatchColor(spec.accent))
                .frame(width: 6, height: 6)
                .padding(4)
            }
          }
          .frame(width: 44, height: 28)
          .clipShape(RoundedRectangle(cornerRadius: NativeMetrics.badgeRadius))
          .overlay(
            RoundedRectangle(cornerRadius: NativeMetrics.badgeRadius)
              .strokeBorder(NativePalette.swatchColor(spec.inkTint, alpha: 0.18), lineWidth: 1)
          )

          Text(spec.name)
            .font(.ui(.callout, isSelected ? .semibold : .medium))
            .foregroundStyle(NativePalette.textPrimary)
            .lineLimit(1)

          Spacer(minLength: 4)

          if isSelected {
            PhosphorIcon(.check, size: .sm)
              .foregroundStyle(NativePalette.accent)
          }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(
          isSelected ? NativePalette.accentSubtle : NativePalette.surface,
          in: RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
        )
        .overlay(
          RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
            .strokeBorder(
              isSelected ? NativePalette.accentBorder : NativePalette.border,
              lineWidth: 1
            )
        )
      }
      .buttonStyle(.plain)
      .focusEffectDisabled()
    }

    private var imagesTabContent: some View {
      VStack(alignment: .leading, spacing: NativeMetrics.sectionSpacing) {
        NativeSection {
          NativeSettingRow(
            model.L("AI 安装脚本", "AI install scripts"),
            subtitle: model.configs?.commitShortHash.map { model.L("版本 \($0)", "Version \($0)") }
          ) {
            Button {
              Task { await model.updateConfigsRepo() }
            } label: {
              if model.isUpdatingConfigs {
                HStack(spacing: 6) {
                  ProgressView().controlSize(.mini)
                  Text(model.L("更新中…", "Updating…"))
                }
              } else {
                Text(model.L("更新", "Update"))
              }
            }
            .buttonStyle(NativeSecondaryButtonStyle(compact: true))
            .disabled(model.isUpdatingConfigs)
          }
        }

        NativeSection(
          userImages.isEmpty
            ? model.L("镜像", "Images")
            : model.L(
              "镜像 · \(formatBytesShort(totalImageBytes))",
              "Images · \(formatBytesShort(totalImageBytes))"
            ),
          headerTrailing: {
            if !unusedImages.isEmpty {
              Button {
                showPruneImagesAlert = true
              } label: {
                Text(
                  model.L(
                    "删除未使用（\(formatBytesShort(reclaimableImageBytes))）",
                    "Remove Unused (\(formatBytesShort(reclaimableImageBytes)))"
                  )
                )
              }
              .buttonStyle(NativeRowActionButtonStyle(subtle: true))
            }
          }
        ) {
          if userImages.isEmpty {
            NativeEmptyCardRow(text: model.L("打开项目时会自动下载", "Downloaded when you open a project"))
          } else {
            ForEach(Array(userImages.enumerated()), id: \.element.reference) { idx, img in
              if idx > 0 { NativeDivider() }
              HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                  HStack(spacing: 6) {
                    Text(img.reference)
                      .font(.ui(.callout, mono: true))
                      .foregroundStyle(NativePalette.textPrimary)
                      .lineLimit(1)
                      .truncationMode(.middle)
                    if img.usedByWorkspaces.isEmpty {
                      NativeBadge(text: model.L("未使用", "Unused"), color: NativePalette.textSecondary)
                    }
                  }
                  Text(
                    img.usedByWorkspaces.isEmpty
                      ? img.sizeFormatted
                      : "\(img.sizeFormatted) · \(img.usedByWorkspaces.joined(separator: ", "))"
                  )
                  .font(.ui(.subheadline).monospacedDigit())
                  .foregroundStyle(NativePalette.textSecondary)
                  .lineLimit(1)
                }
                Spacer()
                Button(role: .destructive) {
                  Task { await model.deleteImage(reference: img.reference) }
                } label: {
                  PhosphorIcon(.trash, size: .md)
                }
                .buttonStyle(NativeIconButtonStyle(destructive: true))
                .help(model.L("删除", "Delete"))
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
          HStack(spacing: 16) {
            AppMonogramBadge(size: 44)
            VStack(alignment: .leading, spacing: 4) {
              HStack(spacing: 8) {
                Text("agentc")
                  .font(.ui(.heading, .semibold))
                  .foregroundStyle(NativePalette.textPrimary)
                if let ver = model.overview?.version, !ver.isEmpty {
                  NativeBadge(text: ver, color: NativePalette.textSecondary)
                }
              }
              Text(
                model.L(
                  "在 Linux 沙箱里运行 AI 编程工具",
                  "Runs AI coding tools in Linux sandboxes"
                )
              )
              .font(.ui(.subheadline))
              .foregroundStyle(NativePalette.textSecondary)
            }
            Spacer()
            Button {
              Task { await model.checkForUpdates(manual: true) }
            } label: {
              if model.isCheckingUpdate {
                HStack(spacing: 6) {
                  ProgressView().controlSize(.mini)
                  Text(model.L("检查中…", "Checking…"))
                }
              } else {
                HStack(spacing: 6) {
                  PhosphorIcon(.arrowsClockwise, size: .sm)
                  Text(model.L("检查更新", "Check for Updates"))
                }
              }
            }
            .buttonStyle(NativeSecondaryButtonStyle())
            .disabled(model.isCheckingUpdate || model.isInstallingUpdate)
          }
          .padding(NativeMetrics.rowPadH)

          if model.isInstallingUpdate || model.availableUpdate != nil {
            NativeDivider()
            VStack(alignment: .leading, spacing: 8) {
              if model.isInstallingUpdate {
                HStack(spacing: 8) {
                  ProgressView().controlSize(.small)
                  Text(model.updateStageLabel())
                    .font(.ui(.subheadline, .medium))
                    .foregroundStyle(NativePalette.textPrimary)
                }
                ProgressView(value: model.updateProgress, total: 1.0)
                  .progressViewStyle(.linear)
                  .tint(NativePalette.accent)
              } else if let update = model.availableUpdate {
                HStack(spacing: 8) {
                  PhosphorIcon(.downloadSimple, size: .md)
                    .foregroundStyle(NativePalette.accent)
                  Text(model.L("新版本 \(update.displayVersion)", "Version \(update.displayVersion) is available"))
                    .font(.ui(.callout, .medium))
                    .foregroundStyle(NativePalette.textPrimary)
                  Spacer()
                  Button(model.L("安装", "Install")) {
                    Task { await model.installAvailableUpdate() }
                  }
                  .buttonStyle(NativePrimaryButtonStyle(compact: true))
                }
                if let notes = update.notes, !notes.isEmpty {
                  Text(notes)
                    .font(.ui(.subheadline).monospacedDigit())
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

        NativeSection {
          NativeSettingRow(model.L("沙箱引擎", "Sandbox engine")) {
            Text(model.overview?.runtime ?? "Apple Containerization")
              .font(.ui(.callout).monospacedDigit())
              .foregroundStyle(NativePalette.textPrimary)
          }

          NativeDivider()

          NativeSettingRow("GitHub") {
            if let url = URL(string: repoURL) {
              Link("github.com/jimmyrogue/agentc", destination: url)
                .font(.ui(.callout).monospacedDigit())
                .foregroundStyle(NativePalette.accent)
            }
          }

          NativeDivider()

          NativeSettingRow(model.L("基于", "Based on")) {
            if let url = URL(string: upstreamURL) {
              Link("laosb/agentc (MIT)", destination: url)
                .font(.ui(.callout).monospacedDigit())
                .foregroundStyle(NativePalette.textSecondary)
            }
          }
        }
      }
    }
  }
#endif
