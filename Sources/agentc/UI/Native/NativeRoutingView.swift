#if os(macOS) && canImport(SwiftUI) && canImport(AppKit)
  import AgentIsolation
  import SwiftUI

  // MARK: - Anchor Preference & Bezier Edge Overlay

  private struct RoutingAnchorKey: PreferenceKey {
    static var defaultValue: [String: Anchor<CGRect>] { [:] }

    static func reduce(
      value: inout [String: Anchor<CGRect>],
      nextValue: () -> [String: Anchor<CGRect>]
    ) {
      value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
  }

  private struct RoutingBezierEdge: Identifiable {
    let id: String
    let fromID: String
    let toID: String
    let color: Color
    let highlighted: Bool
    let dimmed: Bool
    let dashed: Bool

    init(
      fromID: String,
      toID: String,
      color: Color,
      highlighted: Bool,
      dimmed: Bool = false,
      dashed: Bool = false
    ) {
      self.id = "\(fromID)->\(toID)"
      self.fromID = fromID
      self.toID = toID
      self.color = color
      self.highlighted = highlighted
      self.dimmed = dimmed
      self.dashed = dashed
    }
  }

  private struct RoutingBezierCanvas: View {
    let anchors: [String: Anchor<CGRect>]
    let edges: [RoutingBezierEdge]

    var body: some View {
      GeometryReader { proxy in
        Canvas { context, _ in
          // Draw non-highlighted edges first so active/focused paths always render cleanly on top.
          let ordered = edges.filter { !$0.highlighted } + edges.filter { $0.highlighted }
          for edge in ordered {
            guard let fromAnchor = anchors[edge.fromID],
              let toAnchor = anchors[edge.toID]
            else { continue }

            let fromRect = proxy[fromAnchor]
            let toRect = proxy[toAnchor]
            guard fromRect.width > 0, toRect.width > 0 else { continue }

            let start = CGPoint(x: fromRect.maxX, y: fromRect.midY)
            let end = CGPoint(x: toRect.minX, y: toRect.midY)
            let span = max(24, abs(end.x - start.x) * 0.48)
            let c1 = CGPoint(x: start.x + span, y: start.y)
            let c2 = CGPoint(x: end.x - span, y: end.y)

            var path = Path()
            path.move(to: start)
            path.addCurve(to: end, control1: c1, control2: c2)

            if edge.highlighted {
              // Subtle soft glow under active route curve
              context.stroke(
                path,
                with: .color(edge.color.opacity(0.16)),
                style: StrokeStyle(lineWidth: 6, lineCap: .round)
              )

              let style = edge.dashed
                ? StrokeStyle(lineWidth: 2.0, lineCap: .round, dash: [5, 4])
                : StrokeStyle(lineWidth: 2.2, lineCap: .round)
              context.stroke(path, with: .color(edge.color), style: style)

              // Source anchor dot
              let startDot = Path(
                ellipseIn: CGRect(x: start.x - 2.5, y: start.y - 2.5, width: 5, height: 5))
              context.fill(startDot, with: .color(edge.color))

              // Target port dot + directional chevron
              let endDot = Path(
                ellipseIn: CGRect(x: end.x - 3.0, y: end.y - 3.0, width: 6, height: 6))
              context.fill(endDot, with: .color(edge.color))

              var arrow = Path()
              arrow.move(to: CGPoint(x: end.x - 7.5, y: end.y - 3.5))
              arrow.addLine(to: CGPoint(x: end.x - 2.5, y: end.y))
              arrow.addLine(to: CGPoint(x: end.x - 7.5, y: end.y + 3.5))
              context.stroke(
                arrow,
                with: .color(edge.color),
                style: StrokeStyle(lineWidth: 1.7, lineCap: .round, lineJoin: .round)
              )
            } else {
              let opacity: Double = edge.dimmed ? 0.18 : 0.55
              let style = edge.dashed
                ? StrokeStyle(lineWidth: 1.0, lineCap: .round, dash: [4, 4])
                : StrokeStyle(lineWidth: 1.15, lineCap: .round)
              context.stroke(path, with: .color(edge.color.opacity(opacity)), style: style)

              let endDot = Path(
                ellipseIn: CGRect(x: end.x - 2.0, y: end.y - 2.0, width: 4, height: 4))
              context.fill(endDot, with: .color(edge.color.opacity(opacity)))
            }
          }
        }
      }
      .allowsHitTesting(false)
    }
  }

  // MARK: - Main Routing Page

  struct NativeRoutingView: View {
    @Bindable var model: NativeAppModel

    var body: some View {
      let snapshot = model.currentRoutingSnapshot()
      let workspaceOptions = buildWorkspaceOptions(snapshot: snapshot)

      NativePageScaffold(
        title: model.L("路由图", "Routing"),
        scopeBadge: snapshot.workspaceName,
        scopeIsGlobal: false
      ) {
        HStack(spacing: 8) {
          Button {
            withAnimation(.easeOut(duration: 0.14)) {
              model.route = .proxy
            }
          } label: {
            Label(model.L("网络代理", "Proxy"), systemImage: "network")
          }
          .buttonStyle(NativeSecondaryButtonStyle())

          Button {
            Task { await model.refreshAll(showFeedback: true) }
          } label: {
            Label(model.L("刷新", "Refresh"), systemImage: "arrow.clockwise")
          }
          .buttonStyle(NativeSecondaryButtonStyle())
          .disabled(model.isRefreshing)
        }
      } content: {
        let sectionTabs = NativeSegmentedControl(
          selection: $model.routingSection,
          options: [
            .init(value: .network, title: model.L("网络与账号路由", "Network & Profiles")),
            .init(value: .pathNAT, title: model.L("路径 NAT 路由", "Path NAT")),
          ]
        )

        let workspaceBinding = Binding<String>(
          get: {
            if !model.routingWorkspacePath.isEmpty,
              workspaceOptions.contains(where: { $0.value == model.routingWorkspacePath })
            {
              return model.routingWorkspacePath
            }
            return snapshot.workspacePath
          },
          set: { newValue in
            model.routingWorkspacePath = newValue
          }
        )

        let workspacePicker = NativeDropdown(
          selection: workspaceBinding,
          options: workspaceOptions,
          leadingIcon: "folder",
          placeholder: snapshot.workspaceName,
          isDisabled: workspaceOptions.count <= 1
        )
        .frame(width: 176)

        ViewThatFits(in: .horizontal) {
          HStack(spacing: 8) {
            sectionTabs
            Spacer(minLength: 8)
            workspacePicker
          }

          VStack(alignment: .leading, spacing: 8) {
            sectionTabs
            HStack {
              workspacePicker
              Spacer()
            }
          }
        }

        Group {
          switch model.routingSection {
          case .network:
            NetworkRoutingMapPane(model: model, snapshot: snapshot)
          case .pathNAT:
            PathNATRoutingMapPane(model: model, snapshot: snapshot)
          }
        }
        .id(model.routingSection)
        .transition(.opacity)
      }
      .onAppear {
        model.refreshRoutingIfNeeded()
      }
    }

    private func buildWorkspaceOptions(snapshot: RoutingSnapshot) -> [NativeDropdown<String>.Option] {
      var opts: [NativeDropdown<String>.Option] = []
      var seen = Set<String>()
      for ws in model.workspaces?.workspaces ?? [] {
        guard seen.insert(ws.path).inserted else { continue }
        let title = (ws.customName?.isEmpty == false) ? ws.customName! : ws.name
        opts.append(.init(value: ws.path, title: title))
      }
      if !snapshot.workspacePath.isEmpty, seen.insert(snapshot.workspacePath).inserted {
        opts.insert(.init(value: snapshot.workspacePath, title: snapshot.workspaceName), at: 0)
      }
      return opts
    }
  }

  // MARK: - Tab 1: Network & Profile Routing Map

  private struct NetworkRoutingMapPane: View {
    @Bindable var model: NativeAppModel
    let snapshot: RoutingSnapshot
    @State private var hoveredProfile: String?

    private var selectedRoute: NetworkProfileRouteSnapshot? {
      if !model.selectedRoutingProfile.isEmpty,
        let match = snapshot.networkRoutes.first(where: { $0.profileName == model.selectedRoutingProfile })
      {
        return match
      }
      return snapshot.networkRoutes.first(where: { $0.isActiveProfile }) ?? snapshot.networkRoutes.first
    }

    var body: some View {
      VStack(alignment: .leading, spacing: NativeMetrics.sectionSpacing) {
        networkKPIStrip

        if let active = selectedRoute {
          topologyDiagramCard(selected: active)
          profileRoutingTableCard(selected: active)
        } else {
          NativeSection(model.L("网络与账号路由", "Network & Profile Routing")) {
            NativeEmptyCardRow(text: model.L("暂无账号方案", "No profiles configured"))
          }
        }
      }
    }

    private var networkKPIStrip: some View {
      let routes = snapshot.networkRoutes
      let active = selectedRoute
      let healthyCount = routes.filter { $0.health == .healthy || $0.health == .directUnbound }.count
      let boundCount = routes.filter { $0.boundCountryCode != nil }.count
      let blockedCount = routes.filter { $0.health == .blockedDirectNAT }.count

      let modeTitle: String
      let modeSub: String
      let modeColor: Color
      if active?.usesDoH443 == true {
        modeTitle = "DoH 443"
        modeSub = model.L("Mihomo SOCKS5 · 防 53 泄露", "Mihomo SOCKS5 · No DNS53 leak")
        modeColor = NativePalette.success
      } else if active?.customSocks5 != nil {
        modeTitle = "SOCKS5"
        modeSub = model.L("自定义代理直连", "Custom SOCKS5 upstream")
        modeColor = NativePalette.accent
      } else if active?.health == .blockedDirectNAT {
        modeTitle = model.L("已拦截", "Blocked")
        modeSub = model.L("绑定账号禁止直连本机 IP", "Bound profile blocks direct NAT")
        modeColor = NativePalette.danger
      } else {
        modeTitle = model.L("本机直连", "Direct")
        modeSub = model.L("未开启全局代理", "Global proxy disabled")
        modeColor = NativePalette.warning
      }

      let exitTitle: String = {
        if let cc = active?.exitCountryCode {
          if let city = active?.exitCity, !city.isEmpty {
            return "\(cc) · \(city)"
          }
          return cc
        }
        return "--"
      }()
      let exitSub: String = {
        let parts = [active?.exitIP, active?.exitTimezone].compactMap { $0 }.filter { !$0.isEmpty }
        return parts.isEmpty
          ? model.L("尚未检测出口 IP", "Run check in Network Proxy")
          : parts.joined(separator: " · ")
      }()

      return HStack(spacing: 0) {
        routingKPICell(
          title: model.L("模式与 DNS", "Mode & DNS"),
          value: modeTitle,
          sub: modeSub,
          accent: modeColor
        )
        Divider().frame(height: 36)
        routingKPICell(
          title: model.L("账号合规", "Profiles Aligned"),
          value: "\(healthyCount)/\(routes.count)",
          sub: blockedCount > 0
            ? model.L("\(blockedCount) 个已拦截直连", "\(blockedCount) blocked direct")
            : model.L("\(boundCount) 个已绑定地区", "\(boundCount) region-bound"),
          accent: blockedCount > 0 ? NativePalette.danger : NativePalette.textPrimary
        )
        Divider().frame(height: 36)
        routingKPICell(
          title: model.L("配额与登录隔离", "Quota & OAuth"),
          value: snapshot.globalProxyEnabled
            ? model.L("全链路代理", "Proxied")
            : model.L("未代理", "Bypassed"),
          sub: snapshot.globalProxyEnabled
            ? model.L("配额轮询 · OAuth 防泄露", "Quota poll · OAuth hardened")
            : model.L("开启代理以隔离本机指纹", "Enable proxy for isolation"),
          accent: snapshot.globalProxyEnabled ? NativePalette.accent : NativePalette.textSecondary
        )
        Divider().frame(height: 36)
        routingKPICell(
          title: model.L("当前出口与时区", "Active Exit & TZ"),
          value: exitTitle,
          sub: exitSub,
          accent: active.map(healthColor) ?? NativePalette.textSecondary
        )
      }
      .padding(.vertical, 12)
      .background(
        NativePalette.surface,
        in: RoundedRectangle(cornerRadius: NativeMetrics.cardRadius, style: .continuous)
      )
      .overlay(
        RoundedRectangle(cornerRadius: NativeMetrics.cardRadius, style: .continuous)
          .strokeBorder(NativePalette.border, lineWidth: 1)
      )
    }

    private func topologyDiagramCard(selected: NetworkProfileRouteSnapshot) -> some View {
      let edges = buildNetworkEdges(selected: selected)

      return VStack(alignment: .leading, spacing: 12) {
        HStack(spacing: 10) {
          VStack(alignment: .leading, spacing: 2) {
            Text(model.L("网络与账号拓扑", "Network & Profile Topology"))
              .font(.callout.weight(.semibold))
              .foregroundStyle(NativePalette.textPrimary)
            Text(
              model.L(
                "点击任意账号节点可高亮其专属代理链路、DoH 解析与出口身份",
                "Select any profile node to inspect its proxy chain, DoH resolution, and exit identity"
              )
            )
            .font(.caption)
            .foregroundStyle(NativePalette.textSecondary)
          }
          Spacer()
          HStack(spacing: 10) {
            legendDot(color: NativePalette.success, text: model.L("合规", "Healthy"))
            legendDot(color: NativePalette.accent, text: model.L("中转/落地", "Chained"))
            legendDot(color: NativePalette.danger, text: model.L("拦截/异常", "Blocked"))
          }
        }

        Divider()

        HStack(alignment: .center, spacing: 44) {
          // Column 1: Profiles & Entry Channels
          VStack(alignment: .leading, spacing: 8) {
            columnLabel(model.L("账号与入口", "Profiles & Entry"))

            VStack(alignment: .leading, spacing: 7) {
              ForEach(snapshot.networkRoutes) { route in
                networkProfileNode(
                  route: route,
                  isSelected: route.profileName == selected.profileName,
                  isHovered: hoveredProfile == route.profileName
                )
              }
            }

            // Traffic channels sharing this profile's route
            HStack(spacing: 5) {
              channelChip(
                title: model.L("VM 会话", "VM"),
                active: selected.health != .blockedDirectNAT,
                color: healthColor(selected)
              )
              channelChip(
                title: model.L("配额轮询", "Quota"),
                active: selected.quotaProxied,
                color: selected.quotaProxied ? NativePalette.accent : NativePalette.textTertiary
              )
              channelChip(
                title: "OAuth",
                active: selected.oauthHardened,
                color: selected.oauthHardened ? NativePalette.success : NativePalette.textTertiary
              )
            }
            .padding(.top, 2)
          }
          .frame(maxWidth: .infinity, alignment: .leading)

          // Column 2: Proxy & DoH Engine
          VStack(alignment: .leading, spacing: 8) {
            columnLabel(model.L("代理与 DoH 引擎", "Proxy & DoH Engine"))

            networkEngineNode(selected: selected)

            if let transit = selected.primaryNodeName {
              flowConnectorArrow(color: healthColor(selected))
              networkTransitNode(name: transit, color: healthColor(selected))
            }

            if let landing = selected.landingNodeLabel {
              flowConnectorArrow(color: NativePalette.accent)
              networkLandingNode(label: landing)
            }
          }
          .frame(maxWidth: .infinity, alignment: .leading)

          // Column 3: Exit Identity & Upstreams
          VStack(alignment: .leading, spacing: 8) {
            columnLabel(model.L("出口身份与上游", "Exit & Upstreams"))

            networkExitIdentityNode(selected: selected)
            networkUpstreamsNode(selected: selected)
          }
          .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 6)
        .frame(minHeight: 280)
        .backgroundPreferenceValue(RoutingAnchorKey.self) { anchors in
          RoutingBezierCanvas(anchors: anchors, edges: edges)
        }
      }
      .padding(14)
      .background(
        NativePalette.surface,
        in: RoundedRectangle(cornerRadius: NativeMetrics.cardRadius, style: .continuous)
      )
      .overlay(
        RoundedRectangle(cornerRadius: NativeMetrics.cardRadius, style: .continuous)
          .strokeBorder(NativePalette.border, lineWidth: 1)
      )
    }

    private func buildNetworkEdges(selected: NetworkProfileRouteSnapshot) -> [RoutingBezierEdge] {
      var edges: [RoutingBezierEdge] = []

      for route in snapshot.networkRoutes {
        let isSelected = route.profileName == selected.profileName
        let isHovered = hoveredProfile == route.profileName
        let color = isSelected || isHovered ? healthColor(route) : NativePalette.borderStrong
        edges.append(
          RoutingBezierEdge(
            fromID: "net-profile-\(route.profileName)",
            toID: "net-engine",
            color: color,
            highlighted: isSelected || isHovered,
            dimmed: !isSelected && !isHovered,
            dashed: route.health == .blockedDirectNAT || route.health == .directUnbound
          )
        )
      }

      let egressAnchorID: String
      if selected.landingNodeLabel != nil {
        egressAnchorID = "net-landing"
      } else if selected.primaryNodeName != nil {
        egressAnchorID = "net-transit"
      } else {
        egressAnchorID = "net-engine"
      }

      let egressColor = selected.landingNodeLabel != nil && selected.health == .healthy
        ? NativePalette.accent
        : healthColor(selected)
      let isBlocked = selected.health == .blockedDirectNAT

      edges.append(
        RoutingBezierEdge(
          fromID: egressAnchorID,
          toID: "net-exit",
          color: egressColor,
          highlighted: true,
          dashed: isBlocked || selected.health == .directUnbound
        )
      )
      edges.append(
        RoutingBezierEdge(
          fromID: egressAnchorID,
          toID: "net-upstreams",
          color: isBlocked ? NativePalette.danger : egressColor,
          highlighted: true,
          dashed: isBlocked || selected.health == .directUnbound
        )
      )

      return edges
    }

    private func networkProfileNode(
      route: NetworkProfileRouteSnapshot,
      isSelected: Bool,
      isHovered: Bool
    ) -> some View {
      let color = healthColor(route)
      return Button {
        withAnimation(.easeOut(duration: 0.14)) {
          model.selectedRoutingProfile = route.profileName
        }
      } label: {
        VStack(alignment: .leading, spacing: 5) {
          HStack(spacing: 6) {
            Circle()
              .fill(route.runningSessions > 0 ? NativePalette.success : color.opacity(0.7))
              .frame(width: 6.5, height: 6.5)

            Text(route.profileName)
              .font(.callout.weight(isSelected ? .semibold : .medium))
              .foregroundStyle(NativePalette.textPrimary)
              .lineLimit(1)

            Spacer(minLength: 4)

            if let bound = route.boundCountryCode {
              Text(bound)
                .font(.caption2.monospaced().weight(.semibold))
                .foregroundStyle(color)
                .padding(.horizontal, 5)
                .padding(.vertical, 1)
                .background(color.opacity(0.12), in: Capsule())
            }
          }

          HStack(spacing: 5) {
            if route.loggedInAgents.isEmpty {
              Text(model.L("未登录 Agent", "No signed-in agents"))
                .font(.caption2)
                .foregroundStyle(NativePalette.textTertiary)
                .lineLimit(1)
            } else {
              ForEach(route.loggedInAgents.prefix(4), id: \.self) { agentId in
                AgentBrandBadge(agentId: agentId, size: 15)
              }
            }
            Spacer(minLength: 4)
            if route.runningSessions > 0 {
              Text("\(route.runningSessions) VM")
                .font(.caption2.monospacedDigit().weight(.medium))
                .foregroundStyle(NativePalette.success)
            } else if route.isActiveProfile {
              Text(model.L("当前", "Active"))
                .font(.caption2.weight(.medium))
                .foregroundStyle(NativePalette.textTertiary)
            }
          }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
          RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(
              isSelected
                ? color.opacity(0.08)
                : (isHovered ? NativePalette.surfaceSubtle : NativePalette.surfaceSubtle.opacity(0.55))
            )
        )
        .overlay(
          RoundedRectangle(cornerRadius: 8, style: .continuous)
            .strokeBorder(
              isSelected
                ? color.opacity(0.75)
                : (isHovered ? NativePalette.borderStrong : NativePalette.border),
              lineWidth: isSelected ? 1.4 : 0.9
            )
        )
        .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .anchorPreference(key: RoutingAnchorKey.self, value: .bounds) {
          ["net-profile-\(route.profileName)": $0]
        }
      }
      .buttonStyle(.plain)
      .focusEffectDisabled()
      .onHover { hovering in
        hoveredProfile = hovering ? route.profileName : (hoveredProfile == route.profileName ? nil : hoveredProfile)
      }
    }

    private func networkEngineNode(selected: NetworkProfileRouteSnapshot) -> some View {
      let color = healthColor(selected)
      let isBlocked = selected.health == .blockedDirectNAT
      let icon = isBlocked
        ? "shield.slash.fill"
        : (selected.usesDoH443 ? "lock.shield.fill" : (selected.customSocks5 != nil ? "network" : "wifi.exclamationmark"))
      let title: String
      if isBlocked {
        title = model.L("已拦截直连", "Direct Blocked")
      } else if selected.usesDoH443 {
        title = "Mihomo SOCKS5"
      } else if selected.customSocks5 != nil {
        title = model.L("自定义 SOCKS5", "Custom SOCKS5")
      } else {
        title = model.L("宿主机直连 NAT", "Host Direct NAT")
      }

      return VStack(alignment: .leading, spacing: 6) {
        HStack(spacing: 6) {
          Image(systemName: icon)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(color)
          Text(title)
            .font(.callout.weight(.semibold))
            .foregroundStyle(NativePalette.textPrimary)
            .lineLimit(1)
          Spacer(minLength: 2)
          if selected.usesDoH443 {
            NativeBadge(text: "443 DoH", color: NativePalette.success)
          }
        }

        Text(selected.dnsSummary)
          .font(.caption2.monospaced())
          .foregroundStyle(NativePalette.textSecondary)
          .lineLimit(2)

        if let custom = selected.customSocks5 {
          Text(custom)
            .font(.caption2.monospaced())
            .foregroundStyle(NativePalette.accent)
            .lineLimit(1)
            .truncationMode(.middle)
        }
      }
      .padding(10)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(
        RoundedRectangle(cornerRadius: 8.5, style: .continuous)
          .fill(isBlocked ? NativePalette.danger.opacity(0.08) : NativePalette.surfaceSubtle)
      )
      .overlay(
        RoundedRectangle(cornerRadius: 8.5, style: .continuous)
          .strokeBorder(color.opacity(0.55), lineWidth: 1.2)
      )
      .anchorPreference(key: RoutingAnchorKey.self, value: .bounds) {
        ["net-engine": $0]
      }
    }

    private func networkTransitNode(name: String, color: Color) -> some View {
      VStack(alignment: .leading, spacing: 4) {
        HStack(spacing: 5) {
          Image(systemName: "arrow.triangle.branch")
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(color)
          Text(model.L("中转节点", "Transit Node"))
            .font(.caption2.weight(.semibold))
            .foregroundStyle(NativePalette.textSecondary)
        }
        Text(name)
          .font(.caption.monospaced().weight(.medium))
          .foregroundStyle(NativePalette.textPrimary)
          .lineLimit(1)
          .truncationMode(.middle)
          .help(name)
      }
      .padding(.horizontal, 10)
      .padding(.vertical, 7)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(
        RoundedRectangle(cornerRadius: 8, style: .continuous)
          .fill(NativePalette.surface)
      )
      .overlay(
        RoundedRectangle(cornerRadius: 8, style: .continuous)
          .strokeBorder(NativePalette.borderStrong, lineWidth: 1)
      )
      .anchorPreference(key: RoutingAnchorKey.self, value: .bounds) {
        ["net-transit": $0]
      }
    }

    private func networkLandingNode(label: String) -> some View {
      VStack(alignment: .leading, spacing: 4) {
        HStack(spacing: 5) {
          Image(systemName: "pin.circle.fill")
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(NativePalette.accent)
          Text(model.L("落地代理", "Landing Proxy"))
            .font(.caption2.weight(.semibold))
            .foregroundStyle(NativePalette.accent)
          Spacer(minLength: 2)
          Text("dialer")
            .font(.system(size: 9.5, weight: .medium, design: .monospaced))
            .foregroundStyle(NativePalette.textTertiary)
        }
        Text(label)
          .font(.caption.monospaced().weight(.medium))
          .foregroundStyle(NativePalette.textPrimary)
          .lineLimit(1)
          .truncationMode(.middle)
          .help(label)
      }
      .padding(.horizontal, 10)
      .padding(.vertical, 7)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(
        RoundedRectangle(cornerRadius: 8, style: .continuous)
          .fill(NativePalette.accent.opacity(0.08))
      )
      .overlay(
        RoundedRectangle(cornerRadius: 8, style: .continuous)
          .strokeBorder(NativePalette.accent.opacity(0.45), lineWidth: 1.1)
      )
      .anchorPreference(key: RoutingAnchorKey.self, value: .bounds) {
        ["net-landing": $0]
      }
    }

    private func networkExitIdentityNode(selected: NetworkProfileRouteSnapshot) -> some View {
      let color = healthColor(selected)
      return VStack(alignment: .leading, spacing: 6) {
        HStack(spacing: 6) {
          Text(selected.exitCountryCode ?? "--")
            .font(.caption.monospaced().weight(.bold))
            .foregroundStyle(color)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(color.opacity(0.14), in: Capsule())

          Text(selected.exitCity ?? healthLabel(selected.health))
            .font(.caption.weight(.medium))
            .foregroundStyle(NativePalette.textPrimary)
            .lineLimit(1)

          Spacer(minLength: 2)
        }

        VStack(alignment: .leading, spacing: 3) {
          identityMetaRow(
            label: "IP",
            value: selected.exitIP ?? model.L("未探测", "Unverified")
          )
          identityMetaRow(
            label: "TZ",
            value: selected.exitTimezone ?? "UTC"
          )
          identityMetaRow(
            label: "Host",
            value: selected.guestHostname
          )
          identityMetaRow(
            label: "LAN",
            value: selected.guestIP
          )
        }
      }
      .padding(10)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(
        RoundedRectangle(cornerRadius: 8.5, style: .continuous)
          .fill(NativePalette.surfaceSubtle)
      )
      .overlay(
        RoundedRectangle(cornerRadius: 8.5, style: .continuous)
          .strokeBorder(color.opacity(0.45), lineWidth: 1.1)
      )
      .anchorPreference(key: RoutingAnchorKey.self, value: .bounds) {
        ["net-exit": $0]
      }
    }

    private func networkUpstreamsNode(selected: NetworkProfileRouteSnapshot) -> some View {
      let blocked = selected.health == .blockedDirectNAT
      let targets = ["api.anthropic.com", "chatgpt.com", "googleapis.com"]
      return VStack(alignment: .leading, spacing: 5) {
        HStack(spacing: 5) {
          Image(systemName: blocked ? "xmark.octagon.fill" : "globe")
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(blocked ? NativePalette.danger : NativePalette.textSecondary)
          Text(model.L("上游 API 目标", "Upstream APIs"))
            .font(.caption2.weight(.semibold))
            .foregroundStyle(NativePalette.textSecondary)
          Spacer()
          Text(blocked ? model.L("已阻断", "Blocked") : "TLS 443")
            .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
            .foregroundStyle(blocked ? NativePalette.danger : NativePalette.success)
        }

        ForEach(targets, id: \.self) { host in
          HStack(spacing: 5) {
            Circle()
              .fill(blocked ? NativePalette.danger : NativePalette.success.opacity(0.8))
              .frame(width: 4.5, height: 4.5)
            Text(host)
              .font(.caption2.monospaced())
              .foregroundStyle(NativePalette.textPrimary)
              .lineLimit(1)
          }
        }
      }
      .padding(.horizontal, 10)
      .padding(.vertical, 8)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(
        RoundedRectangle(cornerRadius: 8, style: .continuous)
          .fill(NativePalette.surface)
      )
      .overlay(
        RoundedRectangle(cornerRadius: 8, style: .continuous)
          .strokeBorder(NativePalette.border, lineWidth: 1)
      )
      .anchorPreference(key: RoutingAnchorKey.self, value: .bounds) {
        ["net-upstreams": $0]
      }
    }

    private func profileRoutingTableCard(selected: NetworkProfileRouteSnapshot) -> some View {
      NativeSection(
        model.L("账号路由明细", "Profile Routing Table"),
        footer: model.L(
          "每个账号方案拥有独立的 Linux 主机名、私网 IP、MAC 与地区绑定；开启全局代理后，VM 会话、配额轮询与 OAuth 浏览器共享同一条出口链路。",
          "Each profile keeps its own Linux hostname, LAN IP, MAC, and region binding. When global proxy is enabled, VM sessions, quota polling, and OAuth browser share the exact same exit chain."
        )
      ) {
        // Table header
        HStack(spacing: 8) {
          Text(model.L("账号", "Profile"))
            .frame(width: 96, alignment: .leading)
          Text(model.L("绑定", "Bound"))
            .frame(width: 48, alignment: .leading)
          Text(model.L("有效线路", "Effective Route"))
            .frame(maxWidth: .infinity, alignment: .leading)
          Text("DNS")
            .frame(width: 96, alignment: .leading)
          Text(model.L("配额", "Quota"))
            .frame(width: 64, alignment: .leading)
          Text(model.L("状态", "Status"))
            .frame(width: 82, alignment: .trailing)
        }
        .font(.caption2.weight(.semibold))
        .foregroundStyle(NativePalette.textTertiary)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(NativePalette.surfaceSubtle.opacity(0.6))

        Divider()

        ForEach(Array(snapshot.networkRoutes.enumerated()), id: \.element.id) { idx, route in
          if idx > 0 { Divider() }
          let isRowSelected = route.profileName == selected.profileName
          Button {
            withAnimation(.easeOut(duration: 0.14)) {
              model.selectedRoutingProfile = route.profileName
            }
          } label: {
            HStack(spacing: 8) {
              HStack(spacing: 5) {
                Circle()
                  .fill(isRowSelected ? healthColor(route) : NativePalette.borderStrong)
                  .frame(width: 6, height: 6)
                Text(route.profileName)
                  .font(.callout.weight(isRowSelected ? .semibold : .regular))
                  .foregroundStyle(NativePalette.textPrimary)
                  .lineLimit(1)
              }
              .frame(width: 96, alignment: .leading)

              Text(route.boundCountryCode ?? "--")
                .font(.caption.monospaced().weight(.medium))
                .foregroundStyle(route.boundCountryCode != nil ? NativePalette.textPrimary : NativePalette.textTertiary)
                .frame(width: 48, alignment: .leading)

              Text(routeSummaryText(route))
                .font(.caption.monospaced())
                .foregroundStyle(NativePalette.textSecondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
                .help(routeSummaryText(route))

              Text(route.usesDoH443 ? "443 DoH" : (route.customSocks5 != nil ? "SOCKS5" : model.L("直连", "Direct")))
                .font(.caption.monospaced())
                .foregroundStyle(route.usesDoH443 ? NativePalette.success : NativePalette.textSecondary)
                .frame(width: 96, alignment: .leading)

              Text(route.quotaProxied ? model.L("代理", "Proxied") : model.L("直连", "Direct"))
                .font(.caption)
                .foregroundStyle(route.quotaProxied ? NativePalette.accent : NativePalette.textTertiary)
                .frame(width: 64, alignment: .leading)

              NativeBadge(text: healthLabel(route.health), color: healthColor(route))
                .frame(width: 82, alignment: .trailing)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(isRowSelected ? healthColor(route).opacity(0.06) : Color.clear)
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .focusEffectDisabled()
        }
      }
    }

    private func routeSummaryText(_ route: NetworkProfileRouteSnapshot) -> String {
      if let custom = route.customSocks5 {
        return custom
      }
      if let primary = route.primaryNodeName {
        if let landing = route.landingNodeLabel {
          return "\(primary) → \(landing)"
        }
        return primary
      }
      return route.health == .blockedDirectNAT
        ? model.L("已拦截本机直连", "Blocked direct NAT")
        : model.L("宿主机直连", "Host Direct")
    }

    private func healthColor(_ route: NetworkProfileRouteSnapshot) -> Color {
      switch route.health {
      case .healthy:
        return NativePalette.success
      case .blockedDirectNAT, .unsupportedRegion:
        return NativePalette.danger
      case .regionMismatch, .unverified:
        return NativePalette.warning
      case .directUnbound:
        return NativePalette.textSecondary
      }
    }

    private func healthLabel(_ health: NetworkRouteHealth) -> String {
      switch health {
      case .healthy:
        return model.L("正常", "Healthy")
      case .blockedDirectNAT:
        return model.L("已拦截", "Blocked")
      case .regionMismatch:
        return model.L("跨区", "Mismatch")
      case .unsupportedRegion:
        return model.L("高危地区", "Blocked CC")
      case .unverified:
        return model.L("待探测", "Unverified")
      case .directUnbound:
        return model.L("直连", "Direct")
      }
    }

    private func identityMetaRow(label: String, value: String) -> some View {
      HStack(spacing: 6) {
        Text(label)
          .font(.system(size: 10, weight: .semibold, design: .monospaced))
          .foregroundStyle(NativePalette.textTertiary)
          .frame(width: 30, alignment: .leading)
        Text(value)
          .font(.caption2.monospaced())
          .foregroundStyle(NativePalette.textPrimary)
          .lineLimit(1)
          .truncationMode(.middle)
      }
    }

    private func channelChip(title: String, active: Bool, color: Color) -> some View {
      HStack(spacing: 4) {
        Circle()
          .fill(active ? color : NativePalette.textTertiary.opacity(0.4))
          .frame(width: 5, height: 5)
        Text(title)
          .font(.system(size: 10.5, weight: .medium))
          .foregroundStyle(active ? NativePalette.textPrimary : NativePalette.textTertiary)
          .lineLimit(1)
      }
      .padding(.horizontal, 6)
      .padding(.vertical, 3)
      .background(
        NativePalette.surfaceSubtle,
        in: RoundedRectangle(cornerRadius: 5.5, style: .continuous)
      )
      .overlay(
        RoundedRectangle(cornerRadius: 5.5, style: .continuous)
          .strokeBorder(NativePalette.border, lineWidth: 0.75)
      )
    }

    private func flowConnectorArrow(color: Color) -> some View {
      HStack {
        Spacer()
        Image(systemName: "arrow.down")
          .font(.system(size: 10, weight: .semibold))
          .foregroundStyle(color.opacity(0.8))
        Spacer()
      }
      .padding(.vertical, -3)
    }
  }

  // MARK: - Tab 2: Path NAT Routing Map

  private struct PathNATRoutingMapPane: View {
    @Bindable var model: NativeAppModel
    let snapshot: RoutingSnapshot

    @State private var selectedRuleID: String?
    @State private var hoveredRuleID: String?
    @State private var simDirection: PathNATSimulationDirection = .hostToGuest
    @State private var simInput: String = ""

    private var activeSimulation: PathNATSimulationResult {
      RoutingTopologyBuilder.simulatePathNAT(
        router: snapshot.pathRouter,
        entries: snapshot.pathEntries,
        input: simInput,
        direction: simDirection
      )
    }

    private var highlightedRuleIDs: Set<String> {
      if let hovered = hoveredRuleID {
        return [hovered]
      }
      if let selected = selectedRuleID {
        return [selected]
      }
      let simMatched = Set(activeSimulation.matchedRuleIDs)
      if !simMatched.isEmpty {
        return simMatched
      }
      return []
    }

    var body: some View {
      VStack(alignment: .leading, spacing: NativeMetrics.sectionSpacing) {
        pathNATKPIStrip

        if snapshot.hasAbsoluteWorktreePointer {
          worktreeWarningBanner
        }

        pathNATDiagramCard
        liveSimulatorCard
      }
      .onAppear {
        if simInput.isEmpty {
          simInput = defaultWorkspaceSample(direction: simDirection)
        }
      }
    }

    private var pathNATKPIStrip: some View {
      let rwCount = snapshot.pathEntries.filter { $0.mode == .bidirectionalMountRW }.count
      let natCount = snapshot.pathEntries.count - rwCount
      let hasXcodeRule = snapshot.pathEntries.contains { $0.category == .xcodePlugins }

      return HStack(spacing: 0) {
        routingKPICell(
          title: model.L("NAT 引擎", "NAT Engine"),
          value: "Radix + AC",
          sub: "LPM · Leftmost-Longest",
          accent: NativePalette.accent
        )
        Divider().frame(height: 36)
        routingKPICell(
          title: model.L("生效规则", "Active Rules"),
          value: "\(snapshot.pathEntries.count)",
          sub: model.L("\(rwCount) 挂载 · \(natCount) 改写脱敏", "\(rwCount) mounts · \(natCount) rewrites"),
          accent: NativePalette.textPrimary
        )
        Divider().frame(height: 36)
        routingKPICell(
          title: model.L("宿主桥接", "Host-Bridge"),
          value: snapshot.hostBridgeEnabled
            ? model.L("已启用", "Active")
            : model.L("未启用", "Off"),
          sub: "HTTP MCP · host-exec · Stdio",
          accent: snapshot.hostBridgeEnabled ? NativePalette.success : NativePalette.textSecondary
        )
        Divider().frame(height: 36)
        routingKPICell(
          title: model.L("挂载与防护", "Mount & Guard"),
          value: snapshot.mountPathScheme == .workspace
            ? model.L("工作区隔离", "Workspace")
            : model.L("宿主路径", "Host Path"),
          sub: snapshot.hasAbsoluteWorktreePointer
            ? model.L("检测到绝对 Worktree 路径", "Absolute worktree pointer")
            : (hasXcodeRule
              ? model.L("Xcode 插件中性挂载已就绪", "Xcode neutral mount ready")
              : model.L("无宿主绝对路径风险", "No worktree path leak")),
          accent: snapshot.hasAbsoluteWorktreePointer ? NativePalette.warning : NativePalette.success
        )
      }
      .padding(.vertical, 12)
      .background(
        NativePalette.surface,
        in: RoundedRectangle(cornerRadius: NativeMetrics.cardRadius, style: .continuous)
      )
      .overlay(
        RoundedRectangle(cornerRadius: NativeMetrics.cardRadius, style: .continuous)
          .strokeBorder(NativePalette.border, lineWidth: 1)
      )
    }

    private var worktreeWarningBanner: some View {
      HStack(spacing: 10) {
        Image(systemName: "exclamationmark.triangle.fill")
          .font(.system(size: 13))
          .foregroundStyle(NativePalette.warning)

        VStack(alignment: .leading, spacing: 2) {
          Text(model.L("检测到绝对路径 Git Worktree 指针", "Absolute Git Worktree Pointer Detected"))
            .font(.caption.weight(.semibold))
            .foregroundStyle(NativePalette.textPrimary)
          Text(
            model.L(
              "当前工作区 .git 文件指向宿主机绝对路径，建议运行 `git worktree repair --relative-paths` 转为相对路径以避免泄露。",
              "This workspace's .git file points to an absolute host path. Run `git worktree repair --relative-paths` to convert it."
            )
          )
          .font(.caption)
          .foregroundStyle(NativePalette.textSecondary)
        }

        Spacer(minLength: 8)

        Button {
          model.copyText(
            "git worktree repair --relative-paths",
            toastMessage: model.L("已复制修复命令", "Copied repair command")
          )
        } label: {
          Label(model.L("复制命令", "Copy"), systemImage: "doc.on.doc")
        }
        .buttonStyle(NativeSecondaryButtonStyle())
      }
      .padding(11)
      .background(
        NativePalette.warning.opacity(0.09),
        in: RoundedRectangle(cornerRadius: NativeMetrics.cardRadius, style: .continuous)
      )
      .overlay(
        RoundedRectangle(cornerRadius: NativeMetrics.cardRadius, style: .continuous)
          .strokeBorder(NativePalette.warning.opacity(0.32), lineWidth: 1)
      )
    }

    private var pathNATDiagramCard: some View {
      let focused = highlightedRuleIDs
      let hasFocus = !focused.isEmpty
      let edges = buildPathNATEdges(focused: focused, hasFocus: hasFocus)

      return VStack(alignment: .leading, spacing: 12) {
        HStack(spacing: 10) {
          VStack(alignment: .leading, spacing: 2) {
            Text(model.L("路径 NAT 拓扑", "Path NAT Topology"))
              .font(.callout.weight(.semibold))
              .foregroundStyle(NativePalette.textPrimary)
            Text(
              model.L(
                "悬停或点击规则卡片可高亮宿主机前缀与容器虚拟路径之间的 SNAT / DNAT 映射",
                "Hover or click any rule to highlight its exact host-to-guest SNAT / DNAT flow"
              )
            )
            .font(.caption)
            .foregroundStyle(NativePalette.textSecondary)
          }
          Spacer()
          if selectedRuleID != nil {
            Button(model.L("重置高亮", "Clear Focus")) {
              selectedRuleID = nil
            }
            .buttonStyle(NativeSecondaryButtonStyle())
          }
        }

        HStack(spacing: 12) {
          legendDot(color: NativePalette.success, text: model.L("双向挂载 RW", "Bidirectional RW"))
          legendDot(color: NativePalette.accent, text: model.L("只读中性挂载 RO", "Neutral RO"))
          legendDot(color: NativePalette.warning, text: model.L("双向文本 NAT", "Bidirectional NAT"))
          legendDot(color: NativePalette.textSecondary, text: model.L("单向脱敏", "One-Way Redact"))
        }

        Divider()

        HStack(alignment: .center, spacing: 38) {
          // Col 1: Host Sources
          VStack(alignment: .leading, spacing: 7) {
            columnLabel(model.L("宿主机真实路径", "Host Sources"))
            ForEach(snapshot.pathEntries) { entry in
              pathRuleNode(
                entry: entry,
                isHostSide: true,
                isHighlighted: focused.contains(entry.id),
                isDimmed: hasFocus && !focused.contains(entry.id)
              )
            }
          }
          .frame(maxWidth: .infinity, alignment: .leading)

          // Col 2: Central PathNATRouter Hub
          pathNATHubNode
            .frame(width: 178)

          // Col 3: Container Targets
          VStack(alignment: .leading, spacing: 7) {
            columnLabel(model.L("容器可见路径", "Container Targets"))
            ForEach(snapshot.pathEntries) { entry in
              pathRuleNode(
                entry: entry,
                isHostSide: false,
                isHighlighted: focused.contains(entry.id),
                isDimmed: hasFocus && !focused.contains(entry.id)
              )
            }
          }
          .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 6)
        .frame(minHeight: 280)
        .backgroundPreferenceValue(RoutingAnchorKey.self) { anchors in
          RoutingBezierCanvas(anchors: anchors, edges: edges)
        }
      }
      .padding(14)
      .background(
        NativePalette.surface,
        in: RoundedRectangle(cornerRadius: NativeMetrics.cardRadius, style: .continuous)
      )
      .overlay(
        RoundedRectangle(cornerRadius: NativeMetrics.cardRadius, style: .continuous)
          .strokeBorder(NativePalette.border, lineWidth: 1)
      )
    }

    private func buildPathNATEdges(focused: Set<String>, hasFocus: Bool) -> [RoutingBezierEdge] {
      var edges: [RoutingBezierEdge] = []
      for entry in snapshot.pathEntries {
        let color = modeColor(entry.mode)
        let isHighlighted = hasFocus ? focused.contains(entry.id) : false
        let isDimmed = hasFocus && !focused.contains(entry.id)
        let dashed = entry.mode == .oneWayRedaction

        edges.append(
          RoutingBezierEdge(
            fromID: "nat-host-\(entry.id)",
            toID: "nat-hub",
            color: color,
            highlighted: isHighlighted,
            dimmed: isDimmed,
            dashed: dashed
          )
        )
        edges.append(
          RoutingBezierEdge(
            fromID: "nat-hub",
            toID: "nat-guest-\(entry.id)",
            color: color,
            highlighted: isHighlighted,
            dimmed: isDimmed,
            dashed: dashed
          )
        )
      }
      return edges
    }

    private func pathRuleNode(
      entry: PathNATRuleDescriptor,
      isHostSide: Bool,
      isHighlighted: Bool,
      isDimmed: Bool
    ) -> some View {
      let color = modeColor(entry.mode)
      let pattern = isHostSide ? entry.hostPattern : entry.guestPattern
      let anchorKey = isHostSide ? "nat-host-\(entry.id)" : "nat-guest-\(entry.id)"

      return Button {
        withAnimation(.easeOut(duration: 0.14)) {
          selectedRuleID = (selectedRuleID == entry.id) ? nil : entry.id
        }
      } label: {
        VStack(alignment: .leading, spacing: 3) {
          HStack(spacing: 5) {
            Circle()
              .fill(color)
              .frame(width: 6, height: 6)
            Text(model.isChinese ? entry.titleZh : entry.titleEn)
              .font(.caption.weight(.semibold))
              .foregroundStyle(NativePalette.textPrimary)
              .lineLimit(1)
            Spacer(minLength: 2)
            if !isHostSide {
              Text(modeShortTag(entry.mode))
                .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                .foregroundStyle(color)
            }
          }

          Text(isHostSide ? model.shortenPath(pattern) : pattern)
            .font(.system(size: 10.5, design: .monospaced))
            .foregroundStyle(NativePalette.textSecondary)
            .lineLimit(1)
            .truncationMode(.middle)
            .help(pattern)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
          RoundedRectangle(cornerRadius: 7.5, style: .continuous)
            .fill(isHighlighted ? color.opacity(0.10) : NativePalette.surfaceSubtle.opacity(0.65))
        )
        .overlay(
          RoundedRectangle(cornerRadius: 7.5, style: .continuous)
            .strokeBorder(
              isHighlighted ? color.opacity(0.8) : NativePalette.border,
              lineWidth: isHighlighted ? 1.35 : 0.85
            )
        )
        .opacity(isDimmed ? 0.5 : 1.0)
        .contentShape(RoundedRectangle(cornerRadius: 7.5, style: .continuous))
        .anchorPreference(key: RoutingAnchorKey.self, value: .bounds) {
          [anchorKey: $0]
        }
      }
      .buttonStyle(.plain)
      .focusEffectDisabled()
      .onHover { hovering in
        hoveredRuleID = hovering ? entry.id : (hoveredRuleID == entry.id ? nil : hoveredRuleID)
      }
    }

    private var pathNATHubNode: some View {
      VStack(alignment: .leading, spacing: 9) {
        HStack(spacing: 6) {
          Image(systemName: "point.3.connected.trianglepath.dotted")
            .font(.system(size: 13.5, weight: .semibold))
            .foregroundStyle(NativePalette.accent)
          Text("PathNATRouter")
            .font(.callout.weight(.semibold))
            .foregroundStyle(NativePalette.textPrimary)
            .lineLimit(1)
        }

        HStack(spacing: 4) {
          NativeBadge(text: "SNAT", color: NativePalette.success)
          Image(systemName: "arrow.left.arrow.right")
            .font(.system(size: 9, weight: .semibold))
            .foregroundStyle(NativePalette.textTertiary)
          NativeBadge(text: "DNAT", color: NativePalette.accent)
        }

        Divider()

        VStack(alignment: .leading, spacing: 4) {
          hubFeatureRow("Segment LPM")
          hubFeatureRow("Leftmost-Longest")
          hubFeatureRow("Binary Passthrough")
        }

        Divider()

        VStack(alignment: .leading, spacing: 4) {
          Text(model.L("受保护通道", "Protected Channels"))
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(NativePalette.textTertiary)
          LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 4) {
            hubChannelPill("HTTP MCP")
            hubChannelPill("host-exec")
            hubChannelPill("Stdio MCP")
            hubChannelPill("Paste")
          }
        }
      }
      .padding(12)
      .background(
        RoundedRectangle(cornerRadius: 10, style: .continuous)
          .fill(NativePalette.surface)
      )
      .overlay(
        RoundedRectangle(cornerRadius: 10, style: .continuous)
          .strokeBorder(NativePalette.accent.opacity(0.45), lineWidth: 1.3)
      )
      .shadow(color: .black.opacity(0.06), radius: 6, y: 2)
      .anchorPreference(key: RoutingAnchorKey.self, value: .bounds) {
        ["nat-hub": $0]
      }
    }

    private func hubFeatureRow(_ label: String) -> some View {
      HStack(spacing: 5) {
        Image(systemName: "checkmark.circle.fill")
          .font(.system(size: 9.5))
          .foregroundStyle(NativePalette.success)
        Text(label)
          .font(.system(size: 10.5, weight: .medium, design: .monospaced))
          .foregroundStyle(NativePalette.textSecondary)
          .lineLimit(1)
      }
    }

    private func hubChannelPill(_ title: String) -> some View {
      Text(title)
        .font(.system(size: 9.5, weight: .medium, design: .monospaced))
        .foregroundStyle(NativePalette.textPrimary)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 3)
        .background(
          NativePalette.surfaceSubtle,
          in: RoundedRectangle(cornerRadius: 4.5, style: .continuous)
        )
    }

    // MARK: - Live NAT Simulator Card

    private var liveSimulatorCard: some View {
      let result = activeSimulation
      let leakDetected = hasPotentialHostLeak(result: result)

      return VStack(alignment: .leading, spacing: 12) {
        HStack(spacing: 10) {
          VStack(alignment: .leading, spacing: 2) {
            Text(model.L("实时路径 NAT 模拟器", "Live Path NAT Simulator"))
              .font(.callout.weight(.semibold))
              .foregroundStyle(NativePalette.textPrimary)
            Text(
              model.L(
                "输入任意路径、命令参数或 JSON 文本，实时验证当前工作区的改写结果与防泄露状态",
                "Test any path, CLI argument, or JSON snippet against this workspace's live PathNATRouter"
              )
            )
            .font(.caption)
            .foregroundStyle(NativePalette.textSecondary)
          }
          Spacer()
          NativeSegmentedControl(
            selection: $simDirection,
            options: [
              .init(value: .hostToGuest, title: model.L("宿主 → 容器", "Host → Guest")),
              .init(value: .guestToHost, title: model.L("容器 → 宿主", "Guest → Host")),
            ]
          )
          .onChange(of: simDirection) { _, newDirection in
            // Flip current output into input for instant round-trip testing when unchanged or preset
            if result.changed {
              simInput = result.textOutput
            } else if simInput.isEmpty {
              simInput = defaultWorkspaceSample(direction: newDirection)
            }
          }
        }

        // 1-click preset chips
        ScrollView(.horizontal, showsIndicators: false) {
          HStack(spacing: 6) {
            ForEach(simulatorPresets(), id: \.title) { preset in
              NativeFilterChip(
                title: preset.title,
                isSelected: simInput == preset.value,
                action: {
                  simInput = preset.value
                  selectedRuleID = nil
                }
              )
            }
          }
        }

        // Input box
        HStack(spacing: 8) {
          TextField(
            model.L("输入宿主机或容器路径 / JSON...", "Enter host or container path / JSON..."),
            text: $simInput
          )
          .textFieldStyle(.plain)
          .font(.callout.monospaced())
          .foregroundStyle(NativePalette.textPrimary)
          .padding(.horizontal, 10)
          .padding(.vertical, 7)
          .background(
            NativePalette.surfaceSubtle,
            in: RoundedRectangle(cornerRadius: 7, style: .continuous)
          )
          .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
              .strokeBorder(NativePalette.border, lineWidth: 1)
          )

          if !simInput.isEmpty {
            Button {
              simInput = ""
            } label: {
              Image(systemName: "xmark.circle.fill")
                .foregroundStyle(NativePalette.textTertiary)
            }
            .buttonStyle(.plain)
            .help(model.L("清空", "Clear"))
          }
        }

        // Output box
        VStack(alignment: .leading, spacing: 6) {
          HStack(spacing: 6) {
            Text(model.L("改写结果", "Rewritten Output"))
              .font(.caption.weight(.semibold))
              .foregroundStyle(NativePalette.textSecondary)

            if result.changed {
              NativeBadge(
                text: simDirection == .hostToGuest ? "SNAT" : "DNAT",
                color: simDirection == .hostToGuest ? NativePalette.success : NativePalette.accent
              )
            } else {
              NativeBadge(text: model.L("原样透传", "Passthrough"), color: NativePalette.textTertiary)
            }

            Spacer()

            if simDirection == .hostToGuest {
              HStack(spacing: 4) {
                Image(systemName: leakDetected ? "exclamationmark.triangle.fill" : "checkmark.shield.fill")
                  .font(.system(size: 11))
                  .foregroundStyle(leakDetected ? NativePalette.warning : NativePalette.success)
                Text(
                  leakDetected
                    ? model.L("检测到未脱敏宿主标识", "Host identifier present")
                    : model.L("无宿主用户名/主机名泄露", "Clean · No host leak")
                )
                .font(.caption2.weight(.semibold))
                .foregroundStyle(leakDetected ? NativePalette.warning : NativePalette.success)
              }
            }

            Button {
              model.copyText(result.textOutput, toastMessage: model.L("已复制改写结果", "Copied output"))
            } label: {
              Image(systemName: "doc.on.doc")
                .font(.system(size: 11))
                .foregroundStyle(NativePalette.textSecondary)
            }
            .buttonStyle(.plain)
            .help(model.L("复制结果", "Copy output"))
          }

          Text(result.textOutput.isEmpty ? " " : result.textOutput)
            .font(.callout.monospaced())
            .foregroundStyle(NativePalette.textPrimary)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
              NativePalette.canvas,
              in: RoundedRectangle(cornerRadius: 7, style: .continuous)
            )
            .overlay(
              RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(NativePalette.border, lineWidth: 1)
            )

          if result.pathOutput != result.textOutput {
            HStack(spacing: 6) {
              Text(model.L("LPM 独立路径：", "LPM Path:"))
                .font(.caption2.weight(.medium))
                .foregroundStyle(NativePalette.textTertiary)
              Text(result.pathOutput)
                .font(.caption2.monospaced())
                .foregroundStyle(NativePalette.textSecondary)
                .textSelection(.enabled)
                .lineLimit(1)
                .truncationMode(.middle)
            }
          }

          if !result.matchedRuleIDs.isEmpty {
            HStack(spacing: 6) {
              Text(model.L("命中规则：", "Matched:"))
                .font(.caption2.weight(.medium))
                .foregroundStyle(NativePalette.textTertiary)
              ForEach(result.matchedRuleIDs, id: \.self) { ruleID in
                if let entry = snapshot.pathEntries.first(where: { $0.id == ruleID }) {
                  Button {
                    withAnimation(.easeOut(duration: 0.14)) {
                      selectedRuleID = (selectedRuleID == ruleID) ? nil : ruleID
                    }
                  } label: {
                    NativeBadge(
                      text: model.isChinese ? entry.titleZh : entry.titleEn,
                      color: modeColor(entry.mode)
                    )
                  }
                  .buttonStyle(.plain)
                }
              }
            }
          }
        }
      }
      .padding(14)
      .background(
        NativePalette.surface,
        in: RoundedRectangle(cornerRadius: NativeMetrics.cardRadius, style: .continuous)
      )
      .overlay(
        RoundedRectangle(cornerRadius: NativeMetrics.cardRadius, style: .continuous)
          .strokeBorder(NativePalette.border, lineWidth: 1)
      )
    }

    private func defaultWorkspaceSample(direction: PathNATSimulationDirection) -> String {
      let wsEntry = snapshot.pathEntries.first(where: { $0.category == .workspace })
      let base = direction == .hostToGuest
        ? (wsEntry?.hostPattern ?? snapshot.workspacePath)
        : (wsEntry?.guestPattern ?? "/workspace/project")
      return "\(base)/Sources/App.swift"
    }

    private func simulatorPresets() -> [(title: String, value: String)] {
      let home = MigrationCheck.homeDir.path
      let wsHost = snapshot.pathEntries.first(where: { $0.category == .workspace })?.hostPattern
        ?? (snapshot.workspacePath.isEmpty ? "\(home)/workspace" : snapshot.workspacePath)
      let wsGuest = snapshot.pathEntries.first(where: { $0.category == .workspace })?.guestPattern
        ?? "/workspace/project"
      let xcodeEntry = snapshot.pathEntries.first(where: { $0.category == .xcodePlugins })
      let firstHost = snapshot.pathRouter.configuration.hostnamesToRedact.first ?? "MacBook-Pro.local"

      if simDirection == .hostToGuest {
        let xcodeHost = xcodeEntry?.hostPattern
          ?? "\(home)/Library/Developer/Xcode/CodingAssistant/ExportedPlugins"
        return [
          (model.L("工作区", "Workspace"), "\(wsHost)/Sources/App.swift"),
          (model.L("Xcode 插件", "Xcode Plugins"), "\(xcodeHost)/claude/plugin.json"),
          (
            model.L("simctl 路径", "simctl Path"),
            "\(home)/Library/Developer/CoreSimulator/Devices/0A1B/data/tmp/boot.log"
          ),
          ("Homebrew", "/opt/homebrew/bin/rg --version"),
          (
            model.L("Mac 主机名 JSON", "Mac Hostname JSON"),
            #"{"host":"\#(firstHost)","cwd":"\#(wsHost)","tmp":"/var/folders/ab/cdef0123456789/T/out.log"}"#
          ),
        ]
      } else {
        let xcodeGuest = xcodeEntry?.guestPattern ?? "/usr/local/share/xcode-plugins"
        return [
          (model.L("工作区", "Workspace"), "\(wsGuest)/Sources/App.swift"),
          (model.L("Xcode 插件", "Xcode Plugins"), "\(xcodeGuest)/claude/plugin.json"),
          (
            model.L("simctl 路径", "simctl Path"),
            "/var/local/host-home/Library/Developer/CoreSimulator/Devices/0A1B/data/tmp/boot.log"
          ),
          ("Homebrew", "/var/local/host-brew/bin/rg --version"),
          (model.L("账号主目录", "Profile Home"), "/home/agent/.claude/settings.json"),
        ]
      }
    }

    private func hasPotentialHostLeak(result: PathNATSimulationResult) -> Bool {
      guard simDirection == .hostToGuest, !result.textOutput.isEmpty else { return false }
      let outputLower = result.textOutput.lowercased()
      if let hostHome = snapshot.pathRouter.configuration.hostHomePrefix,
        !hostHome.isEmpty,
        snapshot.mountPathScheme != .host,
        outputLower.contains(hostHome.lowercased())
      {
        return true
      }
      for host in snapshot.pathRouter.configuration.hostnamesToRedact {
        let lower = host.lowercased()
        if !lower.isEmpty && outputLower.contains(lower) {
          return true
        }
      }
      return false
    }

    private func modeColor(_ mode: PathNATMode) -> Color {
      switch mode {
      case .bidirectionalMountRW:
        return NativePalette.success
      case .neutralMountRO:
        return NativePalette.accent
      case .bidirectionalTextNAT:
        return NativePalette.warning
      case .oneWayRedaction:
        return NativePalette.textSecondary
      }
    }

    private func modeShortTag(_ mode: PathNATMode) -> String {
      switch mode {
      case .bidirectionalMountRW: return "RW"
      case .neutralMountRO: return "RO"
      case .bidirectionalTextNAT: return "NAT"
      case .oneWayRedaction: return "1-WAY"
      }
    }
  }

  // MARK: - Shared Visual Primitives

  private func columnLabel(_ title: String) -> some View {
    Text(title)
      .font(.caption2.weight(.semibold))
      .foregroundStyle(NativePalette.textTertiary)
      .padding(.horizontal, 2)
  }

  private func legendDot(color: Color, text: String) -> some View {
    HStack(spacing: 4) {
      Circle()
        .fill(color)
        .frame(width: 6, height: 6)
      Text(text)
        .font(.caption2)
        .foregroundStyle(NativePalette.textSecondary)
    }
  }

  private func routingKPICell(
    title: String,
    value: String,
    sub: String,
    accent: Color
  ) -> some View {
    VStack(alignment: .leading, spacing: 3) {
      Text(title)
        .font(.system(size: 11.5, weight: .medium))
        .foregroundStyle(NativePalette.textSecondary)
        .lineLimit(1)
      Text(value)
        .font(.system(size: 17.5, weight: .semibold, design: .rounded).monospacedDigit())
        .foregroundStyle(accent)
        .lineLimit(1)
        .minimumScaleFactor(0.75)
      Text(sub)
        .font(.system(size: 11))
        .foregroundStyle(NativePalette.textTertiary)
        .lineLimit(1)
        .truncationMode(.tail)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(.horizontal, 14)
  }
#endif
