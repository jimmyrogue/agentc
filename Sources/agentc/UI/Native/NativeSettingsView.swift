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
            HStack(alignment: .center, spacing: 10) {
              Text(model.L("防封网络", "Network Shield"))
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(NativePalette.textPrimary)

              Spacer(minLength: 8)

              HStack(spacing: 8) {
                Button {
                  showSourcesDialog = true
                } label: {
                  HStack(spacing: 5) {
                    PhosphorIcon(.linkSimple, size: 12.5)
                      .foregroundStyle(NativePalette.textSecondary)
                    Text(hasNodes ? model.L("来源", "Sources") : model.L("导入", "Import"))
                  }
                }
                .buttonStyle(NativeSecondaryButtonStyle())

                Button {
                  Task { await model.testProxy() }
                } label: {
                  if model.isTestingProxy {
                    HStack(spacing: 5) {
                      ProgressView().controlSize(.mini)
                      Text(model.L("测速中", "Testing"))
                    }
                  } else {
                    HStack(spacing: 5) {
                      PhosphorIcon(.arrowsClockwise, size: 12)
                        .foregroundStyle(NativePalette.textSecondary)
                      Text(model.L("测速", "Test"))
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
                .toggleStyle(.switch)
                .tint(NativePalette.success)
                .disabled(!hasNodes)
              }
            }
            .frame(height: 54)

            GlobalProxySettingsBlock(
              model: model,
              externalShowSources: $showSourcesDialog
            )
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
            .font(.system(size: 10, weight: .medium))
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
              RoundedRectangle(cornerRadius: 6)
                .fill(medallionFill)
                .frame(width: 26, height: 26)
              if isBusy {
                ProgressView().controlSize(.mini)
              } else {
                PhosphorIcon(symbol, size: 13.5)
                  .foregroundStyle(medallionIconColor)
              }
            }

            Text(roleTitle)
              .font(.system(size: 11.5, weight: .medium))
              .foregroundStyle(NativePalette.textSecondary)
              .lineLimit(1)

            Spacer(minLength: 4)

            if let statusColor, !isBusy {
              ProxyBreathingBeacon(color: statusColor, animate: pulseBeacon && !reduceMotion)
            }
          }

          Spacer(minLength: 10)

          HStack(alignment: .bottom, spacing: 6) {
            VStack(alignment: .leading, spacing: 2.5) {
              Text(primaryText)
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(isDashed ? NativePalette.textSecondary : NativePalette.textPrimary)
                .lineLimit(1)
                .truncationMode(.tail)

              Text(secondaryText)
                .font(.system(size: 11))
                .monospacedDigit()
                .foregroundStyle(NativePalette.textTertiary)
                .lineLimit(1)
                .truncationMode(.middle)
            }

            Spacer(minLength: 2)

            PhosphorIcon(.slidersHorizontal, size: 11)
              .foregroundStyle(NativePalette.textSecondary)
              .opacity(hovered ? 0.85 : 0.0)
          }
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 12)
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
                : StrokeStyle(lineWidth: isEmphasized || hovered ? 1.15 : 1)
            )
        )
        .shadow(
          color: NativePalette.textPrimary.opacity(
            isDashed ? 0.0 : (hovered ? 0.08 : 0.035)
          ),
          radius: hovered ? 10 : 4,
          x: 0,
          y: hovered ? 3 : 1.5
        )
        .offset(y: (hovered && !reduceMotion) ? -1.5 : 0)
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
      VStack(alignment: .leading, spacing: 14) {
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
            onOpenSources: {
              activeEditor = .sources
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

      return VStack(alignment: .leading, spacing: 14) {
        // 4-Hop horizontal flow diagram
        HStack(alignment: .center, spacing: 0) {
          // Hop 1: Sandbox VM
          ProxyHopCard(
            roleTitle: model.L("沙箱", "VM"),
            primaryText: model.runningVMCount > 0
              ? model.L("\(model.runningVMCount) 台运行", "\(model.runningVMCount) Active")
              : model.L("空闲", "Idle"),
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
              ? model.L("未导入", "Empty")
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
            roleTitle: model.L("落地", "Exit"),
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
          Divider().opacity(0.45)

          HStack(spacing: 12) {
            if let res = model.proxyTestResult, !res.ok {
              HStack(spacing: 6) {
                PhosphorIcon(.warning, size: 12.5)
                  .foregroundStyle(NativePalette.danger)
                Text(res.error ?? model.L("连接未通", "Unreachable"))
                  .font(.system(size: 12))
                  .foregroundStyle(NativePalette.danger)
                  .lineLimit(1)
                  .truncationMode(.tail)
              }
            } else if let res = model.proxyTestResult, res.ok {
              Button {
                activeEditor = .diagnostics
              } label: {
                HStack(spacing: 10) {
                  if let ip = res.exitIP, !ip.isEmpty {
                    Text(ip)
                      .font(.system(size: 11.5, design: .monospaced))
                      .foregroundStyle(NativePalette.textPrimary)
                  }
                  if let isp = res.isp, !isp.isEmpty {
                    Text(isp)
                      .font(.system(size: 11.5))
                      .foregroundStyle(NativePalette.textSecondary)
                      .lineLimit(1)
                  }
                  if let api = res.apiLatencyMs ?? res.httpLatencyMs {
                    Text("\(api) ms")
                      .font(.system(size: 11.5, weight: .medium))
                      .monospacedDigit()
                      .foregroundStyle(NativePalette.textSecondary)
                  }
                }
              }
              .buttonStyle(.plain)
            } else if proxy.nodes.isEmpty, let first = model.detectedProxySources.first {
              Text(first.appName)
                .font(.system(size: 12, weight: .medium))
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
                NativeBadge(text: model.L("受限区", "Restricted"), color: NativePalette.warning)
              } else if let eq = model.proxyTestResult?.dualExitConsistent, model.proxyTestResult?.ok == true {
                Text(eq ? model.L("双栈一致", "Aligned") : model.L("双栈分流", "Split"))
                  .font(.system(size: 11, weight: .medium))
                  .foregroundStyle(eq ? NativePalette.success : NativePalette.warning)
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
        return model.L("自动时区", "Auto TZ")
      }
      return "UTC"
    }

    private var transitHopSubtitle: String {
      guard !proxy.nodes.isEmpty else {
        return model.L("点击导入", "Import")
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
        return model.L("异常", "Error")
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
    let onOpenSources: () -> Void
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
          model.L("中转节点", "Transit Node"),
          onClose: onClose
        )

        VStack(alignment: .leading, spacing: 10) {
          if buckets.count > 1 {
            ScrollView(.horizontal, showsIndicators: false) {
              HStack(spacing: 6) {
                regionFilterPill(code: "ALL", label: model.L("全部 \(allNodes.count)", "All \(allNodes.count)"))
                ForEach(buckets) { b in
                  let tag = b.code == "OTHER" ? "EXT" : b.code
                  regionFilterPill(code: b.code, label: "\(tag) \(b.displayName)")
                }
              }
            }
          }

          if allNodes.count >= 6 {
            NativeSearchField(placeholder: model.L("搜索节点名称或协议…", "Search nodes…"), text: $searchQuery)
          }

          let listHeight = min(max(CGFloat(visibleNodes.count) * 38 + 16, 84), 300)
          ScrollView(.vertical) {
            VStack(spacing: 2) {
              if visibleNodes.isEmpty {
                Text(model.L("无匹配节点", "No matching nodes"))
                  .font(.system(size: 12))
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
                    HStack(spacing: 10) {
                      Text(node.name)
                        .font(.system(size: 12.5, weight: isSelected ? .semibold : .regular))
                        .foregroundStyle(NativePalette.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.middle)

                      Spacer(minLength: 8)

                      Text(node.type)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(NativePalette.textTertiary)

                      if isSelected {
                        PhosphorIcon(.check, size: 13)
                          .foregroundStyle(NativePalette.success)
                      }
                    }
                    .padding(.horizontal, 10)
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

        NativeDialogFooter(
          leading: {
            Button(model.L("管理节点来源…", "Manage Sources…")) {
              onOpenSources()
            }
            .buttonStyle(NativeRowActionButtonStyle(subtle: true))
          },
          trailing: {
            Button(model.L("完成", "Done")) {
              onClose()
            }
            .buttonStyle(NativePrimaryButtonStyle())
            .keyboardShortcut(.defaultAction)
          }
        )
      }
      .frame(width: 440)
      .fixedSize(horizontal: false, vertical: true)
      .background(NativePalette.canvas)
    }

    private func regionFilterPill(code: String, label: String) -> some View {
      let active = selectedRegionCode == code
      return Button {
        selectedRegionCode = code
      } label: {
        Text(label)
          .font(.system(size: 11.5, weight: active ? .semibold : .medium))
          .foregroundStyle(active ? NativePalette.textPrimary : NativePalette.textSecondary)
          .padding(.horizontal, 10)
          .frame(height: 26)
          .background(
            RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
              .fill(active ? NativePalette.surface : Color.clear)
          )
          .overlay(
            RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
              .strokeBorder(active ? NativePalette.textPrimary.opacity(0.45) : NativePalette.border, lineWidth: 1)
          )
      }
      .buttonStyle(.plain)
      .focusEffectDisabled()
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
          model.L("住宅落地", "Residential Exit"),
          onClose: onClose
        )

        VStack(alignment: .leading, spacing: 12) {
          NativeSection {
            landingRow(
              id: "__none__",
              title: model.L("不使用", "None"),
              trailing: model.L("直出", "Bypass"),
              checked: currentLanding.isEmpty
            ) {
              model.updateProxy(landingProxy: "")
              onClose()
            }

            ForEach(candidateNodes, id: \.name) { node in
              Divider()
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

          NativeSection(model.L("自定义 SOCKS5 地址", "Custom SOCKS5 URL")) {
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
            .padding(.vertical, 10)
          }
        }
        .padding(16)

        NativeDialogFooter {
          Button(model.L("完成", "Done")) {
            onClose()
          }
          .buttonStyle(NativePrimaryButtonStyle())
          .keyboardShortcut(.defaultAction)
        }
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
        HStack(spacing: 10) {
          Text(title)
            .font(.system(size: 12.5, weight: checked ? .semibold : .regular))
            .foregroundStyle(NativePalette.textPrimary)
            .lineLimit(1)
            .truncationMode(.middle)
          Spacer(minLength: 8)
          Text(trailing)
            .font(.system(size: 10.5, design: .monospaced))
            .foregroundStyle(NativePalette.textTertiary)
          if checked {
            PhosphorIcon(.check, size: 13)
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
          model.L("节点来源", "Sources"),
          onClose: onClose
        )

        VStack(alignment: .leading, spacing: 14) {
          if !model.detectedProxySources.isEmpty {
            NativeSection(model.L("本机已发现", "Detected Locally")) {
              ForEach(Array(model.detectedProxySources.enumerated()), id: \.element.id) { idx, source in
                if idx > 0 { Divider() }
                HStack(spacing: 10) {
                  VStack(alignment: .leading, spacing: 2) {
                    Text(source.appName)
                      .font(.system(size: 12.5, weight: .medium))
                      .foregroundStyle(NativePalette.textPrimary)
                    Text(model.shortenPath(source.configPath))
                      .font(.system(size: 11, design: .monospaced))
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
                .padding(.vertical, 10)
              }
            }
          }

          NativeSection(model.L("订阅链接或 YAML 文件", "Subscription URL or YAML")) {
            VStack(alignment: .leading, spacing: 8) {
              NativeTextField(
                model.L("输入订阅 URL、节点链接或 YAML 路径", "Subscription URL, node URI, or YAML path"),
                text: $sourceInput,
                monospaced: true
              ) {
                if !sourceInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                  Task { await model.importProxy(source: sourceInput) }
                }
              }

              HStack(spacing: 8) {
                Button(model.L("浏览文件…", "Browse…")) {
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
                Button(model.isImportingProxy ? model.L("导入中…", "Importing…") : model.L("导入节点", "Import")) {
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

        NativeDialogFooter {
          Button(model.L("完成", "Done")) {
            onClose()
          }
          .buttonStyle(NativePrimaryButtonStyle())
          .keyboardShortcut(.defaultAction)
        }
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
          model.L("沙箱时区", "Timezone"),
          onClose: onClose
        )

        VStack(alignment: .leading, spacing: 14) {
          NativeSection {
            NativeSettingRow(model.L("自动同步时区", "Auto-sync Timezone")) {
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

            if let tz = proxy.cachedRouteTimezone, !tz.isEmpty {
              Divider()
              NativeSettingRow(model.L("当前检测时区", "Detected Timezone")) {
                let loc = proxy.cachedRouteLocation.map { " (\($0))" } ?? ""
                Text("\(tz)\(loc)")
                  .font(.system(size: 12))
                  .monospacedDigit()
                  .foregroundStyle(NativePalette.textSecondary)
              }
            }

            Divider()

            NativeSettingRow(model.L("当前运行沙箱", "Active Sandboxes")) {
              Button {
                onClose()
                model.route = .sandboxes
              } label: {
                HStack(spacing: 4) {
                  Text(model.L("\(model.runningVMCount) 台 · 查看", "\(model.runningVMCount) · View"))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(NativePalette.textPrimary)
                  PhosphorIcon(.caretRight, size: 10)
                    .foregroundStyle(NativePalette.textTertiary)
                }
              }
              .buttonStyle(.plain)
            }
          }
        }
        .padding(16)

        NativeDialogFooter {
          Button(model.L("完成", "Done")) {
            onClose()
          }
          .buttonStyle(NativePrimaryButtonStyle())
          .keyboardShortcut(.defaultAction)
        }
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
          model.L("出口诊断", "Diagnostics"),
          onClose: onClose
        )

        VStack(alignment: .leading, spacing: 14) {
          if let res = model.proxyTestResult {
            if res.ok {
              NativeSection(model.L("出口信息", "Exit Identity")) {
                diagRow(model.L("IP 评级", "Verdict")) {
                  let (label, color): (String, Color) = {
                    switch res.verdict {
                    case "clean": return (model.L("纯净住宅", "Clean Residential"), NativePalette.success)
                    case "datacenter": return (model.L("机房 / 代理", "Datacenter"), NativePalette.warning)
                    default: return (model.L("受限 / 不可用", "Blocked"), NativePalette.danger)
                    }
                  }()
                  NativeBadge(text: label, color: color)
                }
                if let ip = res.exitIP, !ip.isEmpty {
                  Divider()
                  diagRow(model.L("出口 IP", "Exit IP")) {
                    Text(ip)
                      .font(.system(size: 12, design: .monospaced))
                      .foregroundStyle(NativePalette.textPrimary)
                      .textSelection(.enabled)
                  }
                }
                if let isp = res.isp, !isp.isEmpty {
                  Divider()
                  diagRow("ISP") {
                    Text("\(isp)\(res.asn.map { " · \($0)" } ?? "")")
                      .font(.system(size: 12))
                      .foregroundStyle(NativePalette.textSecondary)
                      .lineLimit(1)
                      .truncationMode(.tail)
                  }
                }
                if let eq = res.dualExitConsistent {
                  Divider()
                  diagRow(model.L("双栈一致性", "Dual-Exit")) {
                    Text(
                      eq
                        ? model.L("一致（默认 = Cloudflare）", "Aligned")
                        : model.L("分流（CF \(res.cloudflareExitIP ?? "—")）", "Split (\(res.cloudflareExitIP ?? "—"))")
                    )
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(eq ? NativePalette.success : NativePalette.warning)
                  }
                }
              }

              NativeSection(model.L("延迟表现", "Latency")) {
                diagRow("DNS") { latencyLabel(res.dnsLatencyMs) }
                Divider()
                diagRow("HTTP") { latencyLabel(res.httpLatencyMs) }
                Divider()
                diagRow("API") { latencyLabel(res.apiLatencyMs) }
              }
            } else {
              NativeSection(model.L("错误信息", "Error")) {
                Text(res.error ?? model.L("连接测试未通过", "Connectivity test failed"))
                  .font(.system(size: 12, design: .monospaced))
                  .foregroundStyle(NativePalette.danger)
                  .textSelection(.enabled)
                  .padding(NativeMetrics.rowPadH)
              }
            }
          } else {
            NativeSection {
              NativeEmptyCardRow(text: model.L("尚未执行测速，请点击下方开始检测", "Run a test to inspect exit details"))
            }
          }
        }
        .padding(16)

        NativeDialogFooter(
          leading: {
            Button {
              Task { await model.testProxy() }
            } label: {
              if model.isTestingProxy {
                HStack(spacing: 5) {
                  ProgressView().controlSize(.mini)
                  Text(model.L("测速中…", "Testing…"))
                }
              } else {
                Text(model.L("重新测速", "Re-test"))
              }
            }
            .buttonStyle(NativeSecondaryButtonStyle())
            .disabled(model.isTestingProxy || proxy.nodes.isEmpty)
          },
          trailing: {
            Button(model.L("完成", "Done")) {
              onClose()
            }
            .buttonStyle(NativePrimaryButtonStyle())
            .keyboardShortcut(.defaultAction)
          }
        )
      }
      .frame(width: 448)
      .fixedSize(horizontal: false, vertical: true)
      .background(NativePalette.canvas)
    }

    private func diagRow<Content: View>(_ label: String, @ViewBuilder value: () -> Content) -> some View {
      HStack(spacing: 10) {
        Text(label)
          .font(.system(size: 12.5, weight: .medium))
          .foregroundStyle(NativePalette.textPrimary)
        Spacer(minLength: 8)
        value()
      }
      .padding(.horizontal, NativeMetrics.rowPadH)
      .frame(minHeight: 36)
    }

    private func latencyLabel(_ ms: Int?) -> some View {
      Text(ms.map { "\($0) ms" } ?? "—")
        .font(.system(size: 12, weight: .medium))
        .monospacedDigit()
        .foregroundStyle(ms == nil ? NativePalette.textTertiary : NativePalette.textPrimary)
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
    @State private var hostMCPEnabled: Bool = true
    @State private var hostMCPPacks: Set<HostMCPPack> = Set(HostMCPPack.allCases)
    @State private var hostMCPAutoApproveReadOnly: Bool = true
    @State private var hostMCPWriteApprovalPolicy: String = "ask"
    @State private var hostMCPExternalServers: [HostMCPExternalServer] = []
    @State private var hostMCPCustomTools: [HostMCPCustomTool] = []
    @State private var showAddExternalMCPSheet = false
    @State private var showAddCustomToolSheet = false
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

        NativeSection(model.L("内置宿主机 MCP 网关", "Built-in Host MCP Gateway")) {
          HStack(spacing: 12) {
            Image(systemName: "network")
              .font(.system(size: 13.5, weight: .medium))
              .foregroundStyle(NativePalette.accent)
              .frame(width: 24, height: 24)
              .background(
                NativePalette.accentSubtle,
                in: RoundedRectangle(cornerRadius: NativeMetrics.badgeRadius)
              )

            VStack(alignment: .leading, spacing: 2) {
              Text(model.L("启用内置宿主机 MCP (devtools)", "Enable Built-in Host MCP (devtools)"))
                .font(.callout.weight(.medium))
                .foregroundStyle(NativePalette.textPrimary)
              Text(
                model.L(
                  "自动注入到 Claude Code 等沙箱代理，安全暴露宿主机结构化能力",
                  "Auto-injected for Claude Code and sandbox agents for structured host capabilities"
                )
              )
              .font(.caption)
              .foregroundStyle(NativePalette.textSecondary)
            }

            Spacer(minLength: 8)

            Toggle(
              "",
              isOn: Binding(
                get: { hostMCPEnabled },
                set: {
                  hostMCPEnabled = $0
                  persistHostMCP(
                    toast: $0
                      ? model.L("已启用内置宿主机 MCP 网关", "Enabled Built-in Host MCP Gateway")
                      : model.L("已关闭内置宿主机 MCP 网关", "Disabled Built-in Host MCP Gateway")
                  )
                }
              )
            )
            .toggleStyle(.switch)
            .labelsHidden()
          }
          .padding(.horizontal, NativeMetrics.rowPadH)
          .padding(.vertical, 10)

          if hostMCPEnabled {
            Divider()

            VStack(spacing: 0) {
              HStack {
                Text(model.L("能力包", "Capability Packs"))
                  .font(.caption.weight(.medium))
                  .foregroundStyle(NativePalette.textSecondary)
                Spacer()
                Text("\(hostMCPPacks.count)/\(HostMCPPack.allCases.count)")
                  .font(.caption2.monospacedDigit())
                  .foregroundStyle(NativePalette.textTertiary)
              }
              .padding(.horizontal, NativeMetrics.rowPadH)
              .padding(.top, 8)
              .padding(.bottom, 4)

              ForEach(Array(HostMCPPack.allCases.enumerated()), id: \.element.rawValue) { idx, pack in
                if idx > 0 {
                  Divider().padding(.leading, NativeMetrics.rowPadH)
                }
                let packInfo = hostMCPPackDescription(pack)
                let isEnabled = hostMCPPacks.contains(pack)
                HStack(spacing: 12) {
                  Image(systemName: packInfo.icon)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(isEnabled ? NativePalette.textPrimary : NativePalette.textTertiary)
                    .frame(width: 24, height: 24)
                    .background(
                      NativePalette.surfaceSubtle,
                      in: RoundedRectangle(cornerRadius: NativeMetrics.badgeRadius)
                    )

                  VStack(alignment: .leading, spacing: 1.5) {
                    Text(pack.displayName)
                      .font(.callout.weight(.medium))
                      .foregroundStyle(NativePalette.textPrimary)
                    Text(packInfo.subtitle)
                      .font(.caption)
                      .foregroundStyle(NativePalette.textSecondary)
                      .lineLimit(1)
                  }

                  Spacer(minLength: 8)

                  Toggle(
                    "",
                    isOn: Binding(
                      get: { isEnabled },
                      set: { enabled in
                        if enabled {
                          hostMCPPacks.insert(pack)
                        } else {
                          hostMCPPacks.remove(pack)
                        }
                        persistHostMCP(
                          toast: enabled
                            ? model.L("已启用 \(pack.displayName) 能力包", "Enabled \(pack.displayName) pack")
                            : model.L("已关闭 \(pack.displayName) 能力包", "Disabled \(pack.displayName) pack")
                        )
                      }
                    )
                  )
                  .toggleStyle(.switch)
                  .labelsHidden()
                }
                .padding(.horizontal, NativeMetrics.rowPadH)
                .padding(.vertical, 8)
              }
            }

            Divider()

            NativeSettingRow(
              model.L("自动放行只读工具", "Auto-Approve Read-Only Tools"),
              subtitle: model.L(
                "查询状态、日志与截图等只读调用无需弹窗即可执行",
                "Allow read-only status, log, and inspection calls without prompting"
              )
            ) {
              Toggle(
                "",
                isOn: Binding(
                  get: { hostMCPAutoApproveReadOnly },
                  set: {
                    hostMCPAutoApproveReadOnly = $0
                    persistHostMCP(
                      toast: $0
                        ? model.L("已开启只读工具自动放行", "Enabled read-only auto-approval")
                        : model.L("已关闭只读工具自动放行", "Disabled read-only auto-approval")
                    )
                  }
                )
              )
              .toggleStyle(.switch)
              .labelsHidden()
            }

            Divider()

            NativeSettingRow(
              model.L("写入工具审批策略", "Write Tool Approval Policy"),
              subtitle: model.L(
                "控制提交代码、修改状态等写入类调用的审批方式",
                "Approval policy for mutating tools"
              )
            ) {
              NativeSegmentedControl(
                selection: Binding(
                  get: { hostMCPWriteApprovalPolicy },
                  set: {
                    hostMCPWriteApprovalPolicy = $0
                    persistHostMCP(
                      toast: model.L("已更新 MCP 写入审批策略", "Updated Host MCP write approval policy")
                    )
                  }
                ),
                options: [
                  .init(value: "ask", title: model.L("每次询问", "Ask")),
                  .init(value: "session", title: model.L("本会话允许", "Session")),
                  .init(value: "always", title: model.L("永久允许", "Always")),
                  .init(value: "deny", title: model.L("拒绝", "Deny")),
                ]
              )
            }

            Divider()

            hostMCPQuickPresetsSection

            Divider()

            hostMCPExternalServersSection

            Divider()

            hostMCPCustomToolsSection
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
      .sheet(isPresented: $showAddExternalMCPSheet) {
        AddExternalMCPServerSheet(
          model: model,
          existingNames: Set(hostMCPExternalServers.map(\.name)),
          onCancel: { showAddExternalMCPSheet = false },
          onSave: { server in
            hostMCPExternalServers.append(server)
            showAddExternalMCPSheet = false
            persistHostMCP(
              toast: model.L("已添加外部 MCP：\(server.name)", "Added external MCP: \(server.name)")
            )
          }
        )
      }
      .sheet(isPresented: $showAddCustomToolSheet) {
        AddCustomMCPToolSheet(
          model: model,
          existingNames: Set(hostMCPCustomTools.map(\.name)),
          onCancel: { showAddCustomToolSheet = false },
          onSave: { tool in
            hostMCPCustomTools.append(tool)
            showAddCustomToolSheet = false
            persistHostMCP(
              toast: model.L("已添加自定义工具：\(tool.name)", "Added custom tool: \(tool.name)")
            )
          }
        )
      }
    }

    private func loadFromModel() {
      autoSaveTask?.cancel()
      isLoading = true
      let a = currentSettings.agent
      hostPresets = HostBinaryPresetCatalog.discover()
      hostBinaries = a?.hostBinaries ?? []
      allowHostCommandRequests = a?.allowHostCommandRequests ?? true
      hostApprovalPolicy = a?.hostCommandApprovalPolicy ?? "ask"
      let mcp = a?.hostMCP
      hostMCPEnabled = mcp?.effectiveEnabled ?? true
      hostMCPPacks = Set(mcp?.effectivePacks ?? HostMCPPack.allCases)
      hostMCPAutoApproveReadOnly = mcp?.effectiveAutoApproveReadOnly ?? true
      let rawWritePolicy = mcp?.writeApprovalPolicy ?? "ask"
      hostMCPWriteApprovalPolicy =
        ["ask", "session", "always", "deny"].contains(rawWritePolicy) ? rawWritePolicy : "ask"
      hostMCPExternalServers = mcp?.externalServers ?? []
      hostMCPCustomTools = mcp?.customTools ?? []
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

    private func hostMCPPackDescription(_ pack: HostMCPPack) -> (icon: String, subtitle: String) {
      switch pack {
      case .git:
        return (
          "arrow.triangle.branch",
          model.L("仓库状态、diff、日志、分支与提交操作", "Repository status, diff, log, branches & commits")
        )
      case .xcode:
        return (
          "hammer",
          model.L("Scheme 发现、xcodebuild 构建与测试", "Scheme discovery, xcodebuild builds & tests")
        )
      case .device:
        return (
          "iphone",
          model.L("iOS 模拟器与真机控制、日志与截图", "iOS simulator & device control, logs & screenshots")
        )
      case .browser:
        return (
          "safari",
          model.L("宿主机浏览器页面操作、检查与截图", "Host browser automation, inspection & screenshots")
        )
      }
    }

    private var isTerminalBrowserPresetEnabled: Bool {
      hostMCPCustomTools.contains { $0.group == HostMCPExtensionPresetCatalog.terminalBrowserGroup }
    }

    private var isChromeDevToolsPresetEnabled: Bool {
      hostMCPExternalServers.contains { $0.name == "chrome_devtools" }
    }

    private var isXcodeIDEPresetEnabled: Bool {
      hostMCPExternalServers.contains { $0.name == "xcode_ide" }
    }

    private var enabledExtensionPresetCount: Int {
      (isTerminalBrowserPresetEnabled ? 1 : 0)
        + (isChromeDevToolsPresetEnabled ? 1 : 0)
        + (isXcodeIDEPresetEnabled ? 1 : 0)
    }

    @ViewBuilder
    private var hostMCPQuickPresetsSection: some View {
      VStack(spacing: 0) {
        HStack {
          Text(model.L("快捷扩展预设", "Quick Extension Presets"))
            .font(.caption.weight(.medium))
            .foregroundStyle(NativePalette.textSecondary)
          Spacer()
          Text("\(enabledExtensionPresetCount)/3")
            .font(.caption2.monospacedDigit())
            .foregroundStyle(NativePalette.textTertiary)
        }
        .padding(.horizontal, NativeMetrics.rowPadH)
        .padding(.top, 8)
        .padding(.bottom, 4)

        hostMCPPresetRow(
          icon: "rectangle.split.2x1",
          title: "terminal-browser",
          subtitle: model.L(
            "分屏浏览器与页面交互（4 个受控 CLI 工具，自动屏蔽 shutdown / 清缓存）",
            "Split terminal browser & page actions (4 guarded CLI tools)"
          ),
          isOn: Binding(
            get: { isTerminalBrowserPresetEnabled },
            set: { toggleTerminalBrowserPreset($0) }
          )
        )

        Divider().padding(.leading, NativeMetrics.rowPadH)

        hostMCPPresetRow(
          icon: "globe",
          title: "Chrome DevTools MCP",
          subtitle: model.L(
            "npx -y chrome-devtools-mcp@latest · 深度网页调试/网络/控制台",
            "Full browser automation, console & network inspection"
          ),
          isOn: Binding(
            get: { isChromeDevToolsPresetEnabled },
            set: {
              toggleExternalServerPreset(
                server: HostMCPExtensionPresetCatalog.chromeDevToolsServer(),
                displayName: "Chrome DevTools MCP",
                enable: $0
              )
            }
          )
        )

        Divider().padding(.leading, NativeMetrics.rowPadH)

        hostMCPPresetRow(
          icon: "hammer.circle",
          title: "Xcode IDE (mcpbridge)",
          subtitle: model.L(
            "xcrun mcpbridge · 桥接 Xcode 官方 IDE MCP 能力",
            "Bridge official Xcode IDE MCP capabilities"
          ),
          isOn: Binding(
            get: { isXcodeIDEPresetEnabled },
            set: {
              toggleExternalServerPreset(
                server: HostMCPExtensionPresetCatalog.xcodeIDEServer(),
                displayName: "Xcode IDE (mcpbridge)",
                enable: $0
              )
            }
          )
        )
      }
    }

    private func hostMCPPresetRow(
      icon: String,
      title: String,
      subtitle: String,
      isOn: Binding<Bool>
    ) -> some View {
      HStack(spacing: 12) {
        Image(systemName: icon)
          .font(.system(size: 13, weight: .medium))
          .foregroundStyle(isOn.wrappedValue ? NativePalette.accent : NativePalette.textTertiary)
          .frame(width: 24, height: 24)
          .background(
            isOn.wrappedValue ? NativePalette.accentSubtle : NativePalette.surfaceSubtle,
            in: RoundedRectangle(cornerRadius: NativeMetrics.badgeRadius)
          )

        VStack(alignment: .leading, spacing: 1.5) {
          Text(title)
            .font(.callout.weight(.medium))
            .foregroundStyle(NativePalette.textPrimary)
          Text(subtitle)
            .font(.caption)
            .foregroundStyle(NativePalette.textSecondary)
            .lineLimit(2)
        }

        Spacer(minLength: 8)

        Toggle("", isOn: isOn)
          .toggleStyle(.switch)
          .labelsHidden()
      }
      .padding(.horizontal, NativeMetrics.rowPadH)
      .padding(.vertical, 8)
    }

    @ViewBuilder
    private var hostMCPExternalServersSection: some View {
      VStack(spacing: 0) {
        HStack(spacing: 8) {
          Text(model.L("外部宿主机 MCP 聚合", "External MCP Servers"))
            .font(.caption.weight(.medium))
            .foregroundStyle(NativePalette.textSecondary)
          if !hostMCPExternalServers.isEmpty {
            Text("\(hostMCPExternalServers.count)")
              .font(.caption2.monospacedDigit())
              .foregroundStyle(NativePalette.textTertiary)
          }
          Spacer()
          Button {
            showAddExternalMCPSheet = true
          } label: {
            HStack(spacing: 4) {
              PhosphorIcon(.plus, size: 11)
              Text(model.L("添加", "Add"))
            }
          }
          .buttonStyle(NativeRowActionButtonStyle(subtle: true))
        }
        .padding(.horizontal, NativeMetrics.rowPadH)
        .padding(.top, 8)
        .padding(.bottom, hostMCPExternalServers.isEmpty ? 6 : 4)

        if hostMCPExternalServers.isEmpty {
          Text(
            model.L(
              "暂无外部 MCP 服务器，可开启上方预设或手动添加 stdio / HTTP 服务器。",
              "No external MCP servers configured. Enable a preset above or add a stdio/HTTP server."
            )
          )
          .font(.caption)
          .foregroundStyle(NativePalette.textTertiary)
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(.horizontal, NativeMetrics.rowPadH)
          .padding(.bottom, 10)
        } else {
          ForEach(Array(hostMCPExternalServers.enumerated()), id: \.offset) { idx, server in
            if idx > 0 {
              Divider().padding(.leading, NativeMetrics.rowPadH)
            }
            let preview = externalServerPreview(server)
            let isEnabled = server.effectiveEnabled
            HStack(spacing: 10) {
              VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                  Text(server.name)
                    .font(.caption.monospaced().weight(.semibold))
                    .foregroundStyle(isEnabled ? NativePalette.textPrimary : NativePalette.textTertiary)
                    .lineLimit(1)
                  NativeBadge(
                    text: server.transport == .stdio ? "STDIO" : "HTTP",
                    color: server.transport == .stdio ? NativePalette.accent : NativePalette.info
                  )
                  if server.requireApprovalForAll == true {
                    NativeBadge(
                      text: model.L("全部审批", "Approval"),
                      color: NativePalette.warning
                    )
                  }
                }
                if !preview.isEmpty {
                  Text(preview)
                    .font(.caption2.monospaced())
                    .foregroundStyle(NativePalette.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(preview)
                }
              }

              Spacer(minLength: 8)

              Toggle(
                "",
                isOn: Binding(
                  get: { isEnabled },
                  set: { enabled in
                    guard hostMCPExternalServers.indices.contains(idx) else { return }
                    hostMCPExternalServers[idx].enabled = enabled
                    persistHostMCP(
                      toast: enabled
                        ? model.L("已启用外部 MCP：\(server.name)", "Enabled external MCP: \(server.name)")
                        : model.L("已暂停外部 MCP：\(server.name)", "Disabled external MCP: \(server.name)")
                    )
                  }
                )
              )
              .toggleStyle(.switch)
              .labelsHidden()

              Button {
                guard hostMCPExternalServers.indices.contains(idx) else { return }
                let removed = hostMCPExternalServers.remove(at: idx)
                persistHostMCP(
                  toast: model.L("已移除外部 MCP：\(removed.name)", "Removed external MCP: \(removed.name)")
                )
              } label: {
                PhosphorIcon(.trash, size: 12)
              }
              .buttonStyle(NativeRowActionButtonStyle(subtle: true))
              .help(model.L("移除服务器", "Remove server"))
            }
            .padding(.horizontal, NativeMetrics.rowPadH)
            .padding(.vertical, 8)
            .opacity(isEnabled ? 1.0 : 0.72)
          }
        }
      }
    }

    @ViewBuilder
    private var hostMCPCustomToolsSection: some View {
      VStack(spacing: 0) {
        HStack(spacing: 8) {
          Text(model.L("自定义 CLI 工具", "Custom CLI Tools"))
            .font(.caption.weight(.medium))
            .foregroundStyle(NativePalette.textSecondary)
          if !hostMCPCustomTools.isEmpty {
            Text("\(hostMCPCustomTools.count)")
              .font(.caption2.monospacedDigit())
              .foregroundStyle(NativePalette.textTertiary)
          }
          Spacer()
          Button {
            showAddCustomToolSheet = true
          } label: {
            HStack(spacing: 4) {
              PhosphorIcon(.plus, size: 11)
              Text(model.L("添加", "Add"))
            }
          }
          .buttonStyle(NativeRowActionButtonStyle(subtle: true))
        }
        .padding(.horizontal, NativeMetrics.rowPadH)
        .padding(.top, 8)
        .padding(.bottom, hostMCPCustomTools.isEmpty ? 6 : 4)

        if hostMCPCustomTools.isEmpty {
          Text(
            model.L(
              "暂无自定义 CLI 工具，可开启上方 terminal-browser 预设或手动声明受控命令。",
              "No custom CLI tools configured. Enable terminal-browser above or declare a guarded command."
            )
          )
          .font(.caption)
          .foregroundStyle(NativePalette.textTertiary)
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(.horizontal, NativeMetrics.rowPadH)
          .padding(.bottom, 10)
        } else {
          ForEach(Array(hostMCPCustomTools.enumerated()), id: \.offset) { idx, tool in
            if idx > 0 {
              Divider().padding(.leading, NativeMetrics.rowPadH)
            }
            let preview = customToolPreview(tool)
            let isEnabled = tool.effectiveEnabled
            let isReadOnly = tool.readOnly ?? false
            HStack(spacing: 10) {
              VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                  Text(tool.name)
                    .font(.caption.monospaced().weight(.semibold))
                    .foregroundStyle(isEnabled ? NativePalette.textPrimary : NativePalette.textTertiary)
                    .lineLimit(1)
                  NativeBadge(
                    text: tool.effectiveGroup,
                    color: customToolGroupColor(tool.effectiveGroup)
                  )
                  NativeBadge(
                    text: isReadOnly ? model.L("只读", "Read-only") : model.L("写入", "Write"),
                    color: isReadOnly ? NativePalette.info : NativePalette.warning
                  )
                }
                if !preview.isEmpty {
                  Text(preview)
                    .font(.caption2.monospaced())
                    .foregroundStyle(NativePalette.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(tool.description.isEmpty ? preview : "\(preview)\n\(tool.description)")
                }
              }

              Spacer(minLength: 8)

              Toggle(
                "",
                isOn: Binding(
                  get: { isEnabled },
                  set: { enabled in
                    guard hostMCPCustomTools.indices.contains(idx) else { return }
                    hostMCPCustomTools[idx].enabled = enabled
                    persistHostMCP(
                      toast: enabled
                        ? model.L("已启用工具：\(tool.name)", "Enabled tool: \(tool.name)")
                        : model.L("已暂停工具：\(tool.name)", "Disabled tool: \(tool.name)")
                    )
                  }
                )
              )
              .toggleStyle(.switch)
              .labelsHidden()

              Button {
                guard hostMCPCustomTools.indices.contains(idx) else { return }
                let removed = hostMCPCustomTools.remove(at: idx)
                persistHostMCP(
                  toast: model.L("已移除工具：\(removed.name)", "Removed tool: \(removed.name)")
                )
              } label: {
                PhosphorIcon(.trash, size: 12)
              }
              .buttonStyle(NativeRowActionButtonStyle(subtle: true))
              .help(model.L("移除工具", "Remove tool"))
            }
            .padding(.horizontal, NativeMetrics.rowPadH)
            .padding(.vertical, 8)
            .opacity(isEnabled ? 1.0 : 0.72)
          }
        }
      }
    }

    private func toggleTerminalBrowserPreset(_ enable: Bool) {
      if enable {
        var next = hostMCPCustomTools
        var existingNames = Set(next.map(\.name))
        for tool in HostMCPExtensionPresetCatalog.terminalBrowserTools() where !existingNames.contains(tool.name) {
          next.append(tool)
          existingNames.insert(tool.name)
        }
        hostMCPCustomTools = next
      } else {
        hostMCPCustomTools.removeAll { $0.group == HostMCPExtensionPresetCatalog.terminalBrowserGroup }
      }
      persistHostMCP(
        toast: enable
          ? model.L("已启用 terminal-browser 扩展预设", "Enabled terminal-browser preset")
          : model.L("已关闭 terminal-browser 扩展预设", "Disabled terminal-browser preset")
      )
    }

    private func toggleExternalServerPreset(
      server: HostMCPExternalServer,
      displayName: String,
      enable: Bool
    ) {
      if enable {
        if !hostMCPExternalServers.contains(where: { $0.name == server.name }) {
          hostMCPExternalServers.append(server)
        }
      } else {
        hostMCPExternalServers.removeAll { $0.name == server.name }
      }
      persistHostMCP(
        toast: enable
          ? model.L("已启用 \(displayName)", "Enabled \(displayName)")
          : model.L("已关闭 \(displayName)", "Disabled \(displayName)")
      )
    }

    private func externalServerPreview(_ server: HostMCPExternalServer) -> String {
      switch server.transport {
      case .stdio:
        let cmd = server.command?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let args = server.arguments ?? []
        return ([cmd] + args).filter { !$0.isEmpty }.joined(separator: " ")
      case .http:
        return server.url?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
      }
    }

    private func customToolPreview(_ tool: HostMCPCustomTool) -> String {
      ([tool.command] + (tool.fixedArguments ?? []))
        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        .filter { !$0.isEmpty }
        .joined(separator: " ")
    }

    private func customToolGroupColor(_ group: String) -> Color {
      switch group.lowercased() {
      case HostMCPExtensionPresetCatalog.terminalBrowserGroup, "terminal_browser":
        return NativePalette.agentCodex
      case "custom":
        return NativePalette.agentClaude
      default:
        return NativePalette.accent
      }
    }

    private func buildHostMCPSettings() -> HostMCPSettings? {
      let orderedPacks = HostMCPPack.allCases.filter { hostMCPPacks.contains($0) }
      let isDefaultEnabled = hostMCPEnabled == true
      let isDefaultPacks = orderedPacks == HostMCPPack.allCases
      let isDefaultReadOnly = hostMCPAutoApproveReadOnly == true
      let isDefaultWritePolicy = hostMCPWriteApprovalPolicy == "ask"
      let hasExternalServers = !hostMCPExternalServers.isEmpty
      let hasCustomTools = !hostMCPCustomTools.isEmpty
      if isDefaultEnabled
        && isDefaultPacks
        && isDefaultReadOnly
        && isDefaultWritePolicy
        && !hasExternalServers
        && !hasCustomTools
      {
        return nil
      }
      return HostMCPSettings(
        enabled: isDefaultEnabled ? nil : hostMCPEnabled,
        packs: isDefaultPacks ? nil : orderedPacks,
        autoApproveReadOnly: isDefaultReadOnly ? nil : hostMCPAutoApproveReadOnly,
        writeApprovalPolicy: isDefaultWritePolicy ? nil : hostMCPWriteApprovalPolicy,
        externalServers: hasExternalServers ? hostMCPExternalServers : nil,
        customTools: hasCustomTools ? hostMCPCustomTools : nil
      )
    }

    private func persistHostMCP(toast: String) {
      var s = currentSettings
      var a = s.agent ?? ProjectSettings.AgentSettings()
      a.hostMCP = buildHostMCPSettings()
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

  private struct AddExternalMCPServerSheet: View {
    @Bindable var model: NativeAppModel
    let existingNames: Set<String>
    let onCancel: () -> Void
    let onSave: (HostMCPExternalServer) -> Void

    @State private var name = ""
    @State private var transport: HostMCPExternalServer.Transport = .stdio
    @State private var command = ""
    @State private var arguments = ""
    @State private var url = ""
    @State private var requireApprovalForAll = false

    private var trimmedName: String {
      name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var trimmedCommand: String {
      command.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var trimmedURL: String {
      url.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var isDuplicateName: Bool {
      !trimmedName.isEmpty && existingNames.contains(trimmedName)
    }

    private var canSave: Bool {
      guard !trimmedName.isEmpty, !isDuplicateName else { return false }
      switch transport {
      case .stdio:
        return !trimmedCommand.isEmpty
      case .http:
        return !trimmedURL.isEmpty
      }
    }

    var body: some View {
      VStack(spacing: 0) {
        NativeDialogHeader(
          model.L("添加外部 MCP 服务器", "Add External MCP Server"),
          subtitle: model.L(
            "将宿主机 stdio 或 HTTP MCP 服务器聚合进内置网关",
            "Aggregate a host stdio or HTTP MCP server into the built-in gateway"
          ),
          onClose: onCancel
        )

        VStack(alignment: .leading, spacing: 12) {
          NativeSection {
            NativeSettingRow(model.L("服务器名称", "Server Name")) {
              NativeTextField(
                model.L("例如 chrome_devtools", "e.g. chrome_devtools"),
                text: $name,
                monospaced: true
              )
              .frame(width: NativeMetrics.controlWidth)
            }

            Divider()

            NativeSettingRow(model.L("传输方式", "Transport")) {
              NativeSegmentedControl(
                selection: $transport,
                options: [
                  .init(value: .stdio, title: "STDIO"),
                  .init(value: .http, title: "HTTP"),
                ]
              )
            }

            Divider()

            if transport == .stdio {
              NativeSettingRow(model.L("启动命令", "Command")) {
                NativeTextField(
                  model.L("例如 npx 或 /usr/bin/xcrun", "e.g. npx or /usr/bin/xcrun"),
                  text: $command,
                  monospaced: true
                )
                .frame(width: NativeMetrics.controlWidth)
              }

              Divider()

              NativeSettingRow(model.L("启动参数", "Arguments")) {
                NativeTextField(
                  model.L("空格分隔（可选）", "Space-separated (optional)"),
                  text: $arguments,
                  monospaced: true
                )
                .frame(width: NativeMetrics.controlWidth)
              }
            } else {
              NativeSettingRow(model.L("服务器 URL", "Endpoint URL")) {
                NativeTextField(
                  "http://127.0.0.1:3425/mcp",
                  text: $url,
                  monospaced: true
                )
                .frame(width: NativeMetrics.controlWidth)
              }
            }

            Divider()

            NativeSettingRow(
              model.L("所有工具均需审批", "Require approval for all tools"),
              subtitle: model.L(
                "开启后该服务器暴露的所有工具均按写入策略审批",
                "Route every tool from this server through write approval"
              )
            ) {
              Toggle("", isOn: $requireApprovalForAll)
                .toggleStyle(.switch)
                .labelsHidden()
            }
          }

          if isDuplicateName {
            Text(model.L("已存在同名外部 MCP 服务器：\(trimmedName)", "An external MCP server named \"\(trimmedName)\" already exists."))
              .font(.caption)
              .foregroundStyle(NativePalette.danger)
              .padding(.horizontal, 4)
          }
        }
        .padding(16)

        NativeDialogFooter {
          Button(model.L("取消", "Cancel")) {
            onCancel()
          }
          .buttonStyle(NativeSecondaryButtonStyle())
          .keyboardShortcut(.cancelAction)

          Button(model.L("保存", "Save")) {
            let parsedArgs = arguments.split(whereSeparator: \.isWhitespace).map(String.init)
            let server = HostMCPExternalServer(
              name: trimmedName,
              transport: transport,
              command: transport == .stdio ? trimmedCommand : nil,
              arguments: (transport == .stdio && !parsedArgs.isEmpty) ? parsedArgs : nil,
              url: transport == .http ? trimmedURL : nil,
              enabled: true,
              requireApprovalForAll: requireApprovalForAll ? true : nil
            )
            onSave(server)
          }
          .buttonStyle(NativePrimaryButtonStyle())
          .keyboardShortcut(.defaultAction)
          .disabled(!canSave)
        }
      }
      .frame(width: 480)
      .fixedSize(horizontal: false, vertical: true)
      .background(NativePalette.canvas)
    }
  }

  private struct AddCustomMCPToolSheet: View {
    @Bindable var model: NativeAppModel
    let existingNames: Set<String>
    let onCancel: () -> Void
    let onSave: (HostMCPCustomTool) -> Void

    @State private var name = ""
    @State private var group = "custom"
    @State private var descriptionText = ""
    @State private var command = ""
    @State private var fixedArguments = ""
    @State private var readOnly = true

    private var trimmedName: String {
      name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var trimmedGroup: String {
      group.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var trimmedDescription: String {
      descriptionText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var trimmedCommand: String {
      command.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var isDuplicateName: Bool {
      !trimmedName.isEmpty && existingNames.contains(trimmedName)
    }

    private var canSave: Bool {
      !trimmedName.isEmpty && !trimmedCommand.isEmpty && !isDuplicateName
    }

    var body: some View {
      VStack(spacing: 0) {
        NativeDialogHeader(
          model.L("添加自定义 CLI 工具", "Add Custom CLI Tool"),
          subtitle: model.L(
            "将受控宿主机命令行封装为结构化 MCP 工具",
            "Expose a guarded host CLI command as a structured MCP tool"
          ),
          onClose: onCancel
        )

        VStack(alignment: .leading, spacing: 12) {
          NativeSection {
            NativeSettingRow(model.L("工具名称", "Tool Name")) {
              NativeTextField(
                model.L("例如 my_cli_status", "e.g. my_cli_status"),
                text: $name,
                monospaced: true
              )
              .frame(width: NativeMetrics.controlWidth)
            }

            Divider()

            NativeSettingRow(model.L("分组", "Group")) {
              NativeTextField(
                "custom / terminal-browser",
                text: $group,
                monospaced: true
              )
              .frame(width: NativeMetrics.controlWidth)
            }

            Divider()

            NativeSettingRow(model.L("工具描述", "Description")) {
              NativeTextField(
                model.L("向代理说明该工具用途（可选）", "Short description for agents (optional)"),
                text: $descriptionText
              )
              .frame(width: NativeMetrics.controlWidth)
            }

            Divider()

            NativeSettingRow(model.L("宿主机命令", "Host Command")) {
              NativeTextField(
                model.L("例如 terminal-browser 或绝对路径", "e.g. terminal-browser or full path"),
                text: $command,
                monospaced: true
              )
              .frame(width: NativeMetrics.controlWidth)
            }

            Divider()

            NativeSettingRow(model.L("固定前置参数", "Fixed Arguments")) {
              NativeTextField(
                model.L("空格分隔（可选）", "Space-separated (optional)"),
                text: $fixedArguments,
                monospaced: true
              )
              .frame(width: NativeMetrics.controlWidth)
            }

            Divider()

            NativeSettingRow(
              model.L("只读工具", "Read-Only Tool"),
              subtitle: model.L(
                "不会修改宿主机状态，可随只读策略自动放行",
                "Does not mutate host state and respects read-only auto-approval"
              )
            ) {
              Toggle("", isOn: $readOnly)
                .toggleStyle(.switch)
                .labelsHidden()
            }
          }

          if isDuplicateName {
            Text(model.L("已存在同名自定义工具：\(trimmedName)", "A custom tool named \"\(trimmedName)\" already exists."))
              .font(.caption)
              .foregroundStyle(NativePalette.danger)
              .padding(.horizontal, 4)
          }
        }
        .padding(16)

        NativeDialogFooter {
          Button(model.L("取消", "Cancel")) {
            onCancel()
          }
          .buttonStyle(NativeSecondaryButtonStyle())
          .keyboardShortcut(.cancelAction)

          Button(model.L("保存", "Save")) {
            let parsedArgs = fixedArguments.split(whereSeparator: \.isWhitespace).map(String.init)
            let resolvedDesc = trimmedDescription.isEmpty ? "Run \(trimmedCommand)" : trimmedDescription
            let tool = HostMCPCustomTool(
              name: trimmedName,
              group: trimmedGroup.isEmpty ? nil : trimmedGroup,
              description: resolvedDesc,
              command: trimmedCommand,
              fixedArguments: parsedArgs.isEmpty ? nil : parsedArgs,
              readOnly: readOnly,
              destructive: false,
              enabled: true
            )
            onSave(tool)
          }
          .buttonStyle(NativePrimaryButtonStyle())
          .keyboardShortcut(.defaultAction)
          .disabled(!canSave)
        }
      }
      .frame(width: 480)
      .fixedSize(horizontal: false, vertical: true)
      .background(NativePalette.canvas)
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
