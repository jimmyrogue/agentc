#if os(macOS) && canImport(SwiftUI) && canImport(AppKit)
  import AgentIsolation
  import SwiftUI

  // MARK: - Anchor Preference & Unified Minimalist Bezier Canvas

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
    let dashed: Bool

    init(
      fromID: String,
      toID: String,
      color: Color,
      highlighted: Bool,
      dashed: Bool = false
    ) {
      self.id = "\(fromID)->\(toID)"
      self.fromID = fromID
      self.toID = toID
      self.color = color
      self.highlighted = highlighted
      self.dashed = dashed
    }
  }

  private struct RoutingBezierCanvas: View {
    let anchors: [String: Anchor<CGRect>]
    let edges: [RoutingBezierEdge]

    var body: some View {
      GeometryReader { proxy in
        Canvas { context, _ in
          let ordered = edges.filter { !$0.highlighted } + edges.filter { $0.highlighted }
          var portColors: [String: (point: CGPoint, color: Color, lit: Bool)] = [:]

          for edge in ordered {
            guard let fromAnchor = anchors[edge.fromID],
              let toAnchor = anchors[edge.toID]
            else { continue }

            let fromRect = proxy[fromAnchor]
            let toRect = proxy[toAnchor]
            guard fromRect.width > 0, toRect.width > 0 else { continue }

            let start = CGPoint(x: fromRect.maxX, y: fromRect.midY)
            let end = CGPoint(x: toRect.minX, y: toRect.midY)
            let span = max(16, abs(end.x - start.x) * 0.48)

            var path = Path()
            path.move(to: start)
            path.addCurve(
              to: end,
              control1: CGPoint(x: start.x + span, y: start.y),
              control2: CGPoint(x: end.x - span, y: end.y)
            )

            if edge.highlighted {
              let style = edge.dashed
                ? StrokeStyle(lineWidth: 1.25, lineCap: .round, dash: [3.5, 3])
                : StrokeStyle(lineWidth: 1.25, lineCap: .round)
              context.stroke(path, with: .color(edge.color.opacity(0.50)), style: style)
              portColors["\(edge.fromID):out"] = (start, edge.color.opacity(0.82), true)
              portColors["\(edge.toID):in"] = (end, edge.color.opacity(0.82), true)
            } else {
              context.stroke(
                path,
                with: .color(NativePalette.borderStrong.opacity(0.32)),
                style: StrokeStyle(lineWidth: 1.0, lineCap: .round)
              )
              if portColors["\(edge.fromID):out"]?.lit != true {
                portColors["\(edge.fromID):out"] = (start, NativePalette.borderStrong.opacity(0.50), false)
              }
              if portColors["\(edge.toID):in"]?.lit != true {
                portColors["\(edge.toID):in"] = (end, NativePalette.borderStrong.opacity(0.50), false)
              }
            }
          }

          // Precision port dots matching LiveRoutingParticleCanvas
          for entry in portColors.values {
            let r: CGFloat = 2.0
            let rect = CGRect(x: entry.point.x - r, y: entry.point.y - r, width: r * 2, height: r * 2)
            context.fill(Path(ellipseIn: rect), with: .color(entry.color))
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
        title: model.L("路由", "Routing"),
        scopeBadge: snapshot.workspaceName,
        scopeIsGlobal: false
      ) {
        HStack(spacing: 6) {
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
            Image(systemName: "arrow.clockwise")
          }
          .buttonStyle(NativeIconButtonStyle())
          .disabled(model.isRefreshing)
          .help(model.L("刷新", "Refresh"))
        }
      } content: {
        let sectionTabs = NativeSegmentedControl(
          selection: $model.routingSection,
          options: [
            .init(value: .live, title: model.L("实时路由", "Live")),
            .init(value: .network, title: model.L("网络与账号", "Network")),
            .init(value: .pathNAT, title: model.L("路径 NAT", "Path NAT")),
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

        HStack(spacing: 10) {
          sectionTabs
          Spacer(minLength: 8)
          if workspaceOptions.count > 1 {
            NativeDropdown(
              selection: workspaceBinding,
              options: workspaceOptions,
              leadingIcon: "folder",
              placeholder: snapshot.workspaceName
            )
            .frame(width: 172)
          }
        }

        Group {
          switch model.routingSection {
          case .live:
            LiveRoutingMapPane(model: model)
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
        model.syncLiveFlowSnapshot()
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

  // MARK: - Tab 2: Network & Profile Routing (Unified Minimalist Style)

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

    private var focusedRoute: NetworkProfileRouteSnapshot? {
      if let hovered = hoveredProfile,
        let match = snapshot.networkRoutes.first(where: { $0.profileName == hovered })
      {
        return match
      }
      return selectedRoute
    }

    var body: some View {
      if let active = selectedRoute {
        let displayRoute = focusedRoute ?? active
        VStack(alignment: .leading, spacing: 14) {
          networkStageCard(selected: active, display: displayRoute)
          networkDetailCard(display: displayRoute)
        }
      } else {
        NativeEmptyCardRow(text: model.L("暂无账号方案", "No profiles configured"))
      }
    }

    private func networkStageCard(
      selected: NetworkProfileRouteSnapshot,
      display: NetworkProfileRouteSnapshot
    ) -> some View {
      let edges = buildNetworkEdges(display: display)
      let totalCount = snapshot.networkRoutes.count
      let boundCount = snapshot.networkRoutes.filter { $0.boundCountryCode != nil }.count
      let issueCount = snapshot.networkRoutes.filter {
        $0.health == .blockedDirectNAT || $0.health == .regionMismatch || $0.health == .unsupportedRegion
      }.count

      return VStack(alignment: .leading, spacing: 14) {
        // Unified compact header
        HStack(spacing: 8) {
          Text(display.profileName)
            .font(.system(size: 13.5, weight: .semibold))
            .foregroundStyle(NativePalette.textPrimary)

          Text(headerMetaLine(display))
            .font(.system(size: 12))
            .foregroundStyle(NativePalette.textSecondary)
            .lineLimit(1)

          Spacer(minLength: 8)

          HStack(spacing: 5) {
            Circle()
              .fill(healthColor(display))
              .frame(width: 6, height: 6)
            Text(
              display.runningSessions > 0
                ? model.L("\(display.runningSessions) 运行中", "\(display.runningSessions) active")
                : healthLabel(display.health)
            )
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(NativePalette.textSecondary)
          }
        }

        // 3-column minimalist stage matching Live Routing proportions
        HStack(alignment: .center, spacing: 0) {
          // Left: Profile tiles
          VStack(spacing: 6) {
            ForEach(snapshot.networkRoutes) { route in
              profileTile(
                route: route,
                isSelected: route.profileName == selected.profileName,
                isHovered: hoveredProfile == route.profileName
              )
            }
          }
          .frame(width: 164)

          Spacer(minLength: 52)

          // Center: Unified minimalist Hub
          networkCenterHub(route: display)
            .frame(width: 96)

          Spacer(minLength: 52)

          // Right: Clean single-line route target bars
          VStack(spacing: 6) {
            if let transit = display.primaryNodeName {
              RoutingStageRow(
                id: "net-bar-transit",
                isFocused: display.health != .blockedDirectNAT,
                dotColor: display.health == .blockedDirectNAT ? NativePalette.danger : NativePalette.accent,
                tag: model.L("中转", "NODE"),
                primaryText: transit,
                isMonospace: true,
                trailingText: model.L("节点", "Primary"),
                trailingColor: NativePalette.textTertiary
              )
            }

            if let landing = display.landingNodeLabel {
              RoutingStageRow(
                id: "net-bar-landing",
                isFocused: display.health != .blockedDirectNAT,
                dotColor: NativePalette.accent,
                tag: model.L("落地", "CHAIN"),
                primaryText: landing,
                isMonospace: true,
                trailingText: model.L("链式", "Dialer"),
                trailingColor: NativePalette.accent
              )
            }

            RoutingStageRow(
              id: "net-bar-exit",
              isFocused: true,
              isDanger: display.health == .blockedDirectNAT || display.health == .unsupportedRegion,
              dotColor: healthColor(display),
              tag: model.L("出口", "EXIT"),
              primaryText: exitMonoLabel(display),
              isMonospace: true,
              trailingText: healthLabel(display.health),
              trailingColor: healthColor(display)
            )

            RoutingStageRow(
              id: "net-bar-vm",
              isFocused: display.runningSessions > 0,
              isDanger: display.health == .blockedDirectNAT,
              dotColor: display.health == .blockedDirectNAT
                ? NativePalette.danger
                : (display.runningSessions > 0 ? NativePalette.success : NativePalette.textTertiary.opacity(0.5)),
              tag: model.L("沙箱", "VM"),
              primaryText: display.guestHostname,
              isMonospace: true,
              trailingText: display.health == .blockedDirectNAT
                ? model.L("已拦截", "Blocked")
                : (display.runningSessions > 0 ? "\(display.runningSessions) VM" : model.L("就绪", "Ready")),
              trailingColor: display.health == .blockedDirectNAT
                ? NativePalette.danger
                : (display.runningSessions > 0 ? NativePalette.success : NativePalette.textTertiary)
            )

            RoutingStageRow(
              id: "net-bar-services",
              isFocused: display.quotaProxied,
              dotColor: display.quotaProxied ? NativePalette.accent : NativePalette.textTertiary.opacity(0.45),
              tag: model.L("服务", "AUTH"),
              primaryText: model.L("配额 · OAuth", "Quota · OAuth"),
              isMonospace: false,
              trailingText: display.quotaProxied ? model.L("同链路", "Proxied") : model.L("直连", "Direct"),
              trailingColor: display.quotaProxied ? NativePalette.textSecondary : NativePalette.textTertiary
            )
          }
          .frame(minWidth: 236, maxWidth: 312)
        }
        .padding(.vertical, 14)
        .padding(.horizontal, 6)
        .frame(minHeight: 204)
        .overlayPreferenceValue(RoutingAnchorKey.self) { anchors in
          RoutingBezierCanvas(anchors: anchors, edges: edges)
        }

        Divider().opacity(0.35)

        // Unified footer: single-line summary + 3 inline stats
        HStack(spacing: 12) {
          Text(footerTakeaway(display))
            .font(.system(size: 12))
            .foregroundStyle(NativePalette.textSecondary)
            .lineLimit(1)
            .truncationMode(.middle)

          Spacer(minLength: 8)

          HStack(spacing: 14) {
            RoutingStageStat(value: "\(totalCount)", label: model.L("账号", "profiles"), tint: NativePalette.textPrimary)
            RoutingStageStat(value: "\(boundCount)", label: model.L("绑定", "bound"), tint: NativePalette.accent)
            RoutingStageStat(
              value: "\(issueCount)",
              label: model.L("异常", "issues"),
              tint: issueCount > 0 ? NativePalette.danger : NativePalette.textSecondary
            )
          }
        }
      }
      .padding(18)
      .background(NativePalette.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
      .overlay(
        RoundedRectangle(cornerRadius: 12, style: .continuous)
          .stroke(NativePalette.border, lineWidth: 1)
      )
    }

    private func networkDetailCard(display: NetworkProfileRouteSnapshot) -> some View {
      HStack(spacing: 16) {
        RoutingInfoItem(
          label: model.L("沙箱身份", "Identity"),
          value: "\(display.guestHostname) · \(display.guestIP) · \(display.exitTimezone ?? "UTC")",
          dotColor: NativePalette.textTertiary
        )

        Divider().frame(height: 26).opacity(0.45)

        RoutingInfoItem(
          label: "DNS",
          value: display.dnsSummary,
          dotColor: display.usesDoH443 ? NativePalette.success : NativePalette.textTertiary
        )

        Divider().frame(height: 26).opacity(0.45)

        RoutingInfoItem(
          label: model.L("已登录", "Agents"),
          value: display.loggedInAgents.isEmpty
            ? model.L("暂无", "None")
            : display.loggedInAgents.joined(separator: ", "),
          dotColor: display.loggedInAgents.isEmpty ? NativePalette.textTertiary : NativePalette.accent
        )
      }
      .padding(.horizontal, 14)
      .padding(.vertical, 11)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(NativePalette.surface, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
      .overlay(
        RoundedRectangle(cornerRadius: 11, style: .continuous)
          .stroke(NativePalette.border, lineWidth: 1)
      )
    }

    private func profileTile(
      route: NetworkProfileRouteSnapshot,
      isSelected: Bool,
      isHovered: Bool
    ) -> some View {
      let color = healthColor(route)
      let subtitle: String = {
        if let bound = route.boundCountryCode {
          return route.runningSessions > 0 ? "\(bound) · \(route.runningSessions) VM" : bound
        }
        return route.runningSessions > 0
          ? "\(route.runningSessions) VM"
          : model.L("未绑定", "Unbound")
      }()

      return Button {
        withAnimation(.easeOut(duration: 0.14)) {
          model.selectedRoutingProfile = route.profileName
        }
      } label: {
        HStack(spacing: 8) {
          Circle()
            .fill(color)
            .frame(width: 6, height: 6)

          VStack(alignment: .leading, spacing: 1.5) {
            Text(route.profileName)
              .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
              .foregroundStyle(NativePalette.textPrimary)
              .lineLimit(1)
            Text(subtitle)
              .font(.system(size: 10, design: .monospaced))
              .foregroundStyle(NativePalette.textTertiary)
              .lineLimit(1)
          }

          Spacer(minLength: 4)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
          NativePalette.surfaceSubtle.opacity(0.75),
          in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        )
        .overlay(
          RoundedRectangle(cornerRadius: 8, style: .continuous)
            .stroke(
              isSelected
                ? NativePalette.accent.opacity(0.45)
                : (isHovered ? NativePalette.borderStrong : NativePalette.border),
              lineWidth: isSelected ? 1.0 : 0.75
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

    private func networkCenterHub(route: NetworkProfileRouteSnapshot) -> some View {
      let isBlocked = route.health == .blockedDirectNAT
      let icon = isBlocked
        ? "shield.slash"
        : (route.usesDoH443 ? "shield" : "network")
      let title: String = {
        if isBlocked { return model.L("已拦截", "Blocked") }
        if route.usesDoH443 { return "Mihomo" }
        if route.customSocks5 != nil { return "SOCKS5" }
        return model.L("直连", "Direct")
      }()
      let sub: String = {
        if isBlocked { return "Direct NAT" }
        if route.landingNodeLabel != nil { return model.L("链式代理", "Chained") }
        if route.usesDoH443 { return "DoH 443" }
        if route.customSocks5 != nil { return "Custom" }
        return "Host NAT"
      }()

      return RoutingStageHub(
        anchorID: "net-hub",
        icon: icon,
        title: title,
        subtitle: sub,
        isActive: route.proxyEnabled && !isBlocked,
        isDanger: isBlocked
      )
    }

    private func buildNetworkEdges(display: NetworkProfileRouteSnapshot) -> [RoutingBezierEdge] {
      var edges: [RoutingBezierEdge] = []
      let activeName = display.profileName

      for route in snapshot.networkRoutes {
        let isFocused = route.profileName == activeName
        edges.append(
          RoutingBezierEdge(
            fromID: "net-profile-\(route.profileName)",
            toID: "net-hub",
            color: healthColor(route),
            highlighted: isFocused,
            dashed: route.health == .blockedDirectNAT
          )
        )
      }

      let activeColor = healthColor(display)
      let isBlocked = display.health == .blockedDirectNAT

      if display.primaryNodeName != nil {
        edges.append(
          RoutingBezierEdge(
            fromID: "net-hub",
            toID: "net-bar-transit",
            color: NativePalette.accent,
            highlighted: !isBlocked
          )
        )
      }
      if display.landingNodeLabel != nil {
        edges.append(
          RoutingBezierEdge(
            fromID: "net-hub",
            toID: "net-bar-landing",
            color: NativePalette.accent,
            highlighted: !isBlocked
          )
        )
      }
      edges.append(
        RoutingBezierEdge(
          fromID: "net-hub",
          toID: "net-bar-exit",
          color: activeColor,
          highlighted: true,
          dashed: isBlocked
        )
      )
      edges.append(
        RoutingBezierEdge(
          fromID: "net-hub",
          toID: "net-bar-vm",
          color: isBlocked ? NativePalette.danger : NativePalette.success,
          highlighted: display.runningSessions > 0 || isBlocked,
          dashed: isBlocked
        )
      )
      edges.append(
        RoutingBezierEdge(
          fromID: "net-hub",
          toID: "net-bar-services",
          color: NativePalette.accent,
          highlighted: display.quotaProxied
        )
      )

      return edges
    }

    private func headerMetaLine(_ route: NetworkProfileRouteSnapshot) -> String {
      var parts: [String] = []
      if route.usesDoH443 {
        parts.append("DoH 443")
      } else if route.customSocks5 != nil {
        parts.append("SOCKS5")
      } else {
        parts.append(model.L("直连", "Direct"))
      }
      if let bound = route.boundCountryCode {
        parts.append(model.L("绑定 \(bound)", "Bound \(bound)"))
      }
      return "· " + parts.joined(separator: " · ")
    }

    private func exitMonoLabel(_ route: NetworkProfileRouteSnapshot) -> String {
      if route.health == .blockedDirectNAT {
        return model.L("禁止直连", "Blocked")
      }
      if let cc = route.exitCountryCode, let ip = route.exitIP, !ip.isEmpty {
        return "\(cc) · \(ip)"
      }
      if let cc = route.exitCountryCode {
        return cc
      }
      if let custom = route.customSocks5 {
        return custom
      }
      return route.proxyEnabled ? model.L("待探测", "Unverified") : model.L("本机网络", "Host")
    }

    private func footerTakeaway(_ route: NetworkProfileRouteSnapshot) -> String {
      switch route.health {
      case .healthy:
        let city = route.exitCity.map { " (\($0))" } ?? ""
        return model.L(
          "出口 \(route.exitCountryCode ?? "--")\(city) 与绑定一致，沙箱与服务共用此链路。",
          "Exit \(route.exitCountryCode ?? "--")\(city) matches binding across sandbox and services."
        )
      case .blockedDirectNAT:
        return model.L(
          "已拦截直连：请先在「网络代理」开启代理后再启动该账号。",
          "Direct NAT blocked: enable proxy before starting this bound profile."
        )
      case .regionMismatch:
        return model.L(
          "出口地区 (\(route.exitCountryCode ?? "--")) 与绑定地区 (\(route.boundCountryCode ?? "--")) 不一致。",
          "Exit (\(route.exitCountryCode ?? "--")) does not match bound region (\(route.boundCountryCode ?? "--"))."
        )
      case .unsupportedRegion:
        return model.L(
          "当前出口 (\(route.exitCountryCode ?? "--")) 位于受限地区，建议切换节点。",
          "Exit (\(route.exitCountryCode ?? "--")) is unsupported. Switch node."
        )
      case .unverified:
        return model.L(
          "代理已开启，建议在「网络代理」检测一次出口地区。",
          "Proxy active. Run an exit check in Proxy settings to verify region."
        )
      case .directUnbound:
        return model.L(
          "未绑定地区且代理关闭，当前经本机网络直连。",
          "Unbound profile with proxy off; exiting via host network."
        )
      }
    }

    private func healthColor(_ route: NetworkProfileRouteSnapshot) -> Color {
      switch route.health {
      case .healthy: return NativePalette.success
      case .blockedDirectNAT, .unsupportedRegion: return NativePalette.danger
      case .regionMismatch, .unverified: return NativePalette.warning
      case .directUnbound: return NativePalette.textSecondary
      }
    }

    private func healthLabel(_ health: NetworkRouteHealth) -> String {
      switch health {
      case .healthy: return model.L("合规", "Healthy")
      case .blockedDirectNAT: return model.L("已拦截", "Blocked")
      case .regionMismatch: return model.L("跨区", "Mismatch")
      case .unsupportedRegion: return model.L("受限", "Restricted")
      case .unverified: return model.L("待探测", "Unverified")
      case .directUnbound: return model.L("直连", "Direct")
      }
    }
  }

  // MARK: - Tab 3: Path NAT Routing (Unified Minimalist Style)

  private struct PathNATRoutingMapPane: View {
    @Bindable var model: NativeAppModel
    let snapshot: RoutingSnapshot

    @State private var selectedRuleID: String?
    @State private var hoveredRuleID: String?
    @State private var hoveredChannelID: String?
    @State private var simDirection: PathNATSimulationDirection = .hostToGuest
    @State private var simInput: String = ""

    private struct NATChannel: Identifiable {
      let id: String
      let titleZh: String
      let titleEn: String
      let subZh: String
      let subEn: String
      let mountsOnly: Bool
    }

    private let channels: [NATChannel] = [
      .init(id: "host-exec", titleZh: "宿主机命令", titleEn: "Host Exec", subZh: "双向改写", subEn: "Bi-NAT", mountsOnly: false),
      .init(id: "http-mcp", titleZh: "HTTP MCP", titleEn: "HTTP MCP", subZh: "出站脱敏", subEn: "Sanitize", mountsOnly: false),
      .init(id: "stdio-mcp", titleZh: "Stdio MCP", titleEn: "Stdio MCP", subZh: "流式改写", subEn: "Stream", mountsOnly: false),
      .init(id: "virtiofs", titleZh: "目录挂载", titleEn: "Mounts", subZh: "VirtioFS", subEn: "VirtioFS", mountsOnly: true),
    ]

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
      if let channelID = hoveredChannelID,
        let channel = channels.first(where: { $0.id == channelID })
      {
        if channel.mountsOnly {
          return Set(
            snapshot.pathEntries
              .filter { $0.mode == .bidirectionalMountRW || $0.mode == .neutralMountRO }
              .map(\.id)
          )
        }
        return Set(snapshot.pathEntries.map(\.id))
      }
      if let selected = selectedRuleID {
        return [selected]
      }
      let simMatched = Set(activeSimulation.matchedRuleIDs)
      if !simMatched.isEmpty {
        return simMatched
      }
      if let first = snapshot.pathEntries.first {
        return [first.id]
      }
      return []
    }

    private var focusedRuleEntry: PathNATRuleDescriptor? {
      if let hovered = hoveredRuleID,
        let entry = snapshot.pathEntries.first(where: { $0.id == hovered })
      {
        return entry
      }
      if let selected = selectedRuleID,
        let entry = snapshot.pathEntries.first(where: { $0.id == selected })
      {
        return entry
      }
      if let firstMatched = activeSimulation.matchedRuleIDs.first,
        let entry = snapshot.pathEntries.first(where: { $0.id == firstMatched })
      {
        return entry
      }
      return snapshot.pathEntries.first
    }

    var body: some View {
      VStack(alignment: .leading, spacing: 14) {
        if snapshot.hasAbsoluteWorktreePointer {
          compactWorktreeNotice
        }

        pathNATStageCard
        compactTesterCard
      }
      .onAppear {
        if simInput.isEmpty {
          simInput = defaultSample(direction: simDirection)
        }
      }
    }

    private var compactWorktreeNotice: some View {
      HStack(spacing: 10) {
        Image(systemName: "exclamationmark.triangle")
          .font(.system(size: 12, weight: .medium))
          .foregroundStyle(NativePalette.warning)

        Text(
          model.L(
            "工作区 .git 含宿主绝对路径，建议执行 git worktree repair --relative-paths。",
            "Workspace .git points to an absolute host path. Run git worktree repair --relative-paths."
          )
        )
        .font(.system(size: 12))
        .foregroundStyle(NativePalette.textPrimary)
        .lineLimit(1)
        .truncationMode(.tail)

        Spacer(minLength: 6)

        Button(model.L("复制", "Copy")) {
          model.copyText(
            "git worktree repair --relative-paths",
            toastMessage: model.L("已复制命令", "Copied")
          )
        }
        .buttonStyle(NativeSecondaryButtonStyle())
      }
      .padding(.horizontal, 12)
      .padding(.vertical, 9)
      .background(
        NativePalette.warning.opacity(0.08),
        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
      )
      .overlay(
        RoundedRectangle(cornerRadius: 10, style: .continuous)
          .stroke(NativePalette.warning.opacity(0.28), lineWidth: 1)
      )
    }

    private var pathNATStageCard: some View {
      let focused = highlightedRuleIDs
      let edges = buildPathNATEdges(focused: focused)
      let mountCount = snapshot.pathEntries.filter {
        $0.mode == .bidirectionalMountRW || $0.mode == .neutralMountRO
      }.count
      let natCount = snapshot.pathEntries.count - mountCount

      return VStack(alignment: .leading, spacing: 14) {
        // Unified compact header
        HStack(spacing: 8) {
          Text(model.L("路径映射", "Path Mapping"))
            .font(.system(size: 13.5, weight: .semibold))
            .foregroundStyle(NativePalette.textPrimary)

          Text(
            model.L(
              "· \(snapshot.pathEntries.count) 条规则 · \(snapshot.mountPathScheme == .workspace ? "工作区隔离" : "宿主路径")",
              "· \(snapshot.pathEntries.count) rules · \(snapshot.mountPathScheme == .workspace ? "Workspace isolated" : "Host path")"
            )
          )
          .font(.system(size: 12))
          .foregroundStyle(NativePalette.textSecondary)
          .lineLimit(1)

          Spacer(minLength: 8)

          HStack(spacing: 5) {
            Circle()
              .fill(snapshot.hostBridgeEnabled ? NativePalette.success : NativePalette.textTertiary.opacity(0.5))
              .frame(width: 6, height: 6)
            Text(
              snapshot.hostBridgeEnabled
                ? model.L("桥接已开启", "Bridge on")
                : model.L("桥接未开启", "Bridge off")
            )
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(NativePalette.textSecondary)
          }
        }

        // 3-column minimalist stage matching Live & Network proportions
        HStack(alignment: .center, spacing: 0) {
          // Left: Protected entry channels
          VStack(spacing: 6) {
            ForEach(channels) { channel in
              channelTile(channel: channel, focusedRules: focused)
            }
          }
          .frame(width: 164)

          Spacer(minLength: 52)

          // Center: Unified minimalist Hub
          RoutingStageHub(
            anchorID: "nat-hub",
            icon: "arrow.left.arrow.right",
            title: "Path NAT",
            subtitle: "SNAT · DNAT",
            isActive: !focused.isEmpty,
            isDanger: false
          )
          .frame(width: 96)

          Spacer(minLength: 52)

          // Right: Clean single-line rule rows
          VStack(spacing: 6) {
            ForEach(snapshot.pathEntries) { entry in
              let isHit = focused.contains(entry.id)
              Button {
                withAnimation(.easeOut(duration: 0.14)) {
                  selectedRuleID = (selectedRuleID == entry.id) ? nil : entry.id
                }
              } label: {
                RoutingStageRow(
                  id: "nat-rule-\(entry.id)",
                  isFocused: isHit,
                  dotColor: modeColor(entry.mode),
                  tag: modeShortTag(entry.mode),
                  primaryText: entry.guestPattern,
                  isMonospace: true,
                  trailingText: shortRuleTitle(entry),
                  trailingColor: isHit ? NativePalette.textPrimary : NativePalette.textTertiary
                )
              }
              .buttonStyle(.plain)
              .focusEffectDisabled()
              .onHover { hovering in
                hoveredRuleID = hovering ? entry.id : (hoveredRuleID == entry.id ? nil : hoveredRuleID)
              }
              .help("\(entry.hostPattern) → \(entry.guestPattern)")
            }
          }
          .frame(minWidth: 236, maxWidth: 312)
        }
        .padding(.vertical, 14)
        .padding(.horizontal, 6)
        .frame(minHeight: 204)
        .overlayPreferenceValue(RoutingAnchorKey.self) { anchors in
          RoutingBezierCanvas(anchors: anchors, edges: edges)
        }

        Divider().opacity(0.35)

        // Unified footer: focused host -> guest mapping + 2 inline stats
        HStack(spacing: 12) {
          if let focusedEntry = focusedRuleEntry {
            HStack(spacing: 6) {
              Text(model.shortenPath(focusedEntry.hostPattern))
                .font(.system(size: 11.5, design: .monospaced))
                .foregroundStyle(NativePalette.textSecondary)
                .lineLimit(1)
                .truncationMode(.middle)
              Image(systemName: focusedEntry.mode == .oneWayRedaction ? "arrow.right" : "arrow.left.arrow.right")
                .font(.system(size: 9, weight: .medium))
                .foregroundStyle(NativePalette.textTertiary)
              Text(focusedEntry.guestPattern)
                .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                .foregroundStyle(NativePalette.textPrimary)
                .lineLimit(1)
                .truncationMode(.middle)
            }
            .textSelection(.enabled)
          }

          Spacer(minLength: 8)

          HStack(spacing: 14) {
            RoutingStageStat(value: "\(mountCount)", label: model.L("挂载", "mounts"), tint: NativePalette.success)
            RoutingStageStat(value: "\(natCount)", label: model.L("改写", "rewrites"), tint: NativePalette.accent)
          }
        }
      }
      .padding(18)
      .background(NativePalette.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
      .overlay(
        RoundedRectangle(cornerRadius: 12, style: .continuous)
          .stroke(NativePalette.border, lineWidth: 1)
      )
    }

    private func channelTile(channel: NATChannel, focusedRules: Set<String>) -> some View {
      let isHovered = hoveredChannelID == channel.id
      let isActive = isHovered || channelApplies(channel, to: focusedRules)

      return HStack(spacing: 8) {
        Circle()
          .fill(isActive ? NativePalette.accent : NativePalette.textTertiary.opacity(0.45))
          .frame(width: 6, height: 6)

        VStack(alignment: .leading, spacing: 1.5) {
          Text(model.isChinese ? channel.titleZh : channel.titleEn)
            .font(.system(size: 12, weight: isHovered ? .semibold : .medium))
            .foregroundStyle(NativePalette.textPrimary)
            .lineLimit(1)
          Text(model.isChinese ? channel.subZh : channel.subEn)
            .font(.system(size: 10))
            .foregroundStyle(NativePalette.textTertiary)
            .lineLimit(1)
        }

        Spacer(minLength: 4)
      }
      .padding(.horizontal, 10)
      .padding(.vertical, 8)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(
        NativePalette.surfaceSubtle.opacity(0.75),
        in: RoundedRectangle(cornerRadius: 8, style: .continuous)
      )
      .overlay(
        RoundedRectangle(cornerRadius: 8, style: .continuous)
          .stroke(
            isHovered ? NativePalette.accent.opacity(0.45) : NativePalette.border,
            lineWidth: isHovered ? 1.0 : 0.75
          )
      )
      .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
      .onHover { hovering in
        hoveredChannelID = hovering ? channel.id : (hoveredChannelID == channel.id ? nil : hoveredChannelID)
      }
      .anchorPreference(key: RoutingAnchorKey.self, value: .bounds) {
        ["nat-ch-\(channel.id)": $0]
      }
    }

    private func channelApplies(_ channel: NATChannel, to ruleIDs: Set<String>) -> Bool {
      guard !ruleIDs.isEmpty else { return false }
      if !channel.mountsOnly { return true }
      return snapshot.pathEntries.contains {
        ruleIDs.contains($0.id) && ($0.mode == .bidirectionalMountRW || $0.mode == .neutralMountRO)
      }
    }

    private func buildPathNATEdges(focused: Set<String>) -> [RoutingBezierEdge] {
      var edges: [RoutingBezierEdge] = []

      for channel in channels {
        let active: Bool
        if let hovered = hoveredChannelID {
          active = hovered == channel.id
        } else {
          active = channelApplies(channel, to: focused)
        }
        edges.append(
          RoutingBezierEdge(
            fromID: "nat-ch-\(channel.id)",
            toID: "nat-hub",
            color: NativePalette.accent,
            highlighted: active
          )
        )
      }

      for entry in snapshot.pathEntries {
        let isHit = focused.contains(entry.id)
        edges.append(
          RoutingBezierEdge(
            fromID: "nat-hub",
            toID: "nat-rule-\(entry.id)",
            color: modeColor(entry.mode),
            highlighted: isHit,
            dashed: entry.mode == .oneWayRedaction
          )
        )
      }

      return edges
    }

    // MARK: - Inline Path Verification Card

    private var compactTesterCard: some View {
      let result = activeSimulation
      let clean = simDirection == .guestToHost || !hasPotentialHostLeak(result: result)

      return VStack(alignment: .leading, spacing: 10) {
        HStack(spacing: 8) {
          Text(model.L("路径验证", "Verify Path"))
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(NativePalette.textPrimary)

          ForEach(quickPresets(), id: \.title) { preset in
            let selected = simInput == preset.value
            Button {
              simInput = preset.value
              selectedRuleID = nil
            } label: {
              Text(preset.title)
                .font(.system(size: 11, weight: selected ? .semibold : .medium))
                .foregroundStyle(selected ? NativePalette.textPrimary : NativePalette.textSecondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(
                  selected ? NativePalette.surfaceSubtle : Color.clear,
                  in: Capsule()
                )
                .overlay(
                  Capsule()
                    .stroke(selected ? NativePalette.accent.opacity(0.45) : NativePalette.border, lineWidth: 0.75)
                )
            }
            .buttonStyle(.plain)
          }

          Spacer(minLength: 6)

          Button {
            let next: PathNATSimulationDirection = simDirection == .hostToGuest ? .guestToHost : .hostToGuest
            if result.changed {
              simInput = result.textOutput
            } else if simInput.isEmpty {
              simInput = defaultSample(direction: next)
            }
            simDirection = next
          } label: {
            Label(
              simDirection == .hostToGuest
                ? model.L("宿主 → 沙箱", "Host → Sandbox")
                : model.L("沙箱 → 宿主", "Sandbox → Host"),
              systemImage: "arrow.left.arrow.right"
            )
          }
          .buttonStyle(NativeSecondaryButtonStyle())
        }

        TextField(
          model.L("输入路径或命令输出，实时查看改写结果…", "Enter a path or output to preview rewrite…"),
          text: $simInput
        )
        .textFieldStyle(.plain)
        .font(.system(size: 12, design: .monospaced))
        .foregroundStyle(NativePalette.textPrimary)
        .padding(.horizontal, 10)
        .frame(height: 30)
        .background(
          NativePalette.surfaceSubtle.opacity(0.75),
          in: RoundedRectangle(cornerRadius: 7, style: .continuous)
        )
        .overlay(
          RoundedRectangle(cornerRadius: 7, style: .continuous)
            .stroke(NativePalette.border, lineWidth: 0.75)
        )

        // Single-line output
        HStack(spacing: 8) {
          Text(
            result.changed
              ? (simDirection == .hostToGuest ? "SNAT" : "DNAT")
              : model.L("透传", "PASS")
          )
          .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
          .foregroundStyle(
            result.changed
              ? (simDirection == .hostToGuest ? NativePalette.success : NativePalette.accent)
              : NativePalette.textTertiary
          )
          .padding(.horizontal, 6)
          .padding(.vertical, 2)
          .background(NativePalette.surface, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
          .overlay(
            RoundedRectangle(cornerRadius: 4, style: .continuous)
              .stroke(NativePalette.border, lineWidth: 0.6)
          )

          Text(result.textOutput.isEmpty ? "—" : result.textOutput)
            .font(.system(size: 12, design: .monospaced))
            .foregroundStyle(NativePalette.textPrimary)
            .textSelection(.enabled)
            .lineLimit(2)
            .frame(maxWidth: .infinity, alignment: .leading)

          if simDirection == .hostToGuest {
            Image(systemName: clean ? "checkmark.shield" : "exclamationmark.triangle")
              .font(.system(size: 12, weight: .medium))
              .foregroundStyle(clean ? NativePalette.success : NativePalette.warning)
              .help(
                clean
                  ? model.L("无宿主标识泄露", "Clean: no host identifier leak")
                  : model.L("检测到未脱敏宿主标识", "Host identifier still present")
              )
          }

          Button {
            model.copyText(result.textOutput, toastMessage: model.L("已复制", "Copied"))
          } label: {
            Image(systemName: "doc.on.doc")
              .font(.system(size: 11))
              .foregroundStyle(NativePalette.textSecondary)
          }
          .buttonStyle(.plain)
          .help(model.L("复制", "Copy"))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
          NativePalette.canvas,
          in: RoundedRectangle(cornerRadius: 7, style: .continuous)
        )
        .overlay(
          RoundedRectangle(cornerRadius: 7, style: .continuous)
            .stroke(NativePalette.border, lineWidth: 0.75)
        )
      }
      .padding(14)
      .background(NativePalette.surface, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
      .overlay(
        RoundedRectangle(cornerRadius: 11, style: .continuous)
          .stroke(NativePalette.border, lineWidth: 1)
      )
    }

    private func defaultSample(direction: PathNATSimulationDirection) -> String {
      if direction == .hostToGuest {
        return "\(snapshot.workspacePath)/README.md"
      }
      let guestWS = snapshot.pathEntries.first(where: { $0.category == .workspace })?.guestPattern ?? "/workspace"
      return "\(guestWS)/README.md"
    }

    private func quickPresets() -> [(title: String, value: String)] {
      let hostHome = MigrationCheck.homeDir.path
      if simDirection == .hostToGuest {
        return [
          (model.L("工作区", "Workspace"), "\(snapshot.workspacePath)/src/main.swift"),
          (model.L("宿主目录", "Host Home"), "\(hostHome)/.config/tool.json"),
          (model.L("临时目录", "Temp"), "/var/folders/ab/cdef0123/T/build.log"),
        ]
      } else {
        let guestWS = snapshot.pathEntries.first(where: { $0.category == .workspace })?.guestPattern ?? "/workspace"
        return [
          (model.L("工作区", "Workspace"), "\(guestWS)/src/main.swift"),
          (model.L("宿主目录", "Host Home"), "/var/local/host-home/.config/tool.json"),
          ("Homebrew", "/var/local/host-brew/bin/rg"),
        ]
      }
    }

    private func hasPotentialHostLeak(result: PathNATSimulationResult) -> Bool {
      let lowerOut = result.textOutput.lowercased()
      let hostHome = MigrationCheck.homeDir.path.lowercased()
      if !hostHome.isEmpty && hostHome != "/" && lowerOut.contains(hostHome) {
        return true
      }
      for host in snapshot.pathRouter.configuration.hostnamesToRedact where !host.isEmpty {
        if lowerOut.contains(host.lowercased()) {
          return true
        }
      }
      return false
    }

    private func shortRuleTitle(_ entry: PathNATRuleDescriptor) -> String {
      switch entry.category {
      case .workspace: return model.L("工作区", "Workspace")
      case .profileHome: return model.L("账号目录", "Home")
      case .additionalMount: return model.isChinese ? entry.titleZh : entry.titleEn
      case .xcodePlugins: return "Xcode"
      case .hostHomeFallback: return model.L("宿主目录", "Host Home")
      case .homebrewFallback: return "Homebrew"
      case .macTemp: return model.L("临时目录", "Temp")
      case .hostname: return model.L("主机名", "Hostname")
      }
    }

    private func modeColor(_ mode: PathNATMode) -> Color {
      switch mode {
      case .bidirectionalMountRW: return NativePalette.success
      case .neutralMountRO: return NativePalette.accent
      case .bidirectionalTextNAT: return NativePalette.accent
      case .oneWayRedaction: return NativePalette.textTertiary
      }
    }

    private func modeShortTag(_ mode: PathNATMode) -> String {
      switch mode {
      case .bidirectionalMountRW: return "RW"
      case .neutralMountRO: return "RO"
      case .bidirectionalTextNAT: return "NAT"
      case .oneWayRedaction: return model.L("脱敏", "MASK")
      }
    }
  }

  // MARK: - Shared Unified Routing Primitives (Consistent Across Live / Network / Path NAT)

  private struct RoutingStageHub: View {
    let anchorID: String
    let icon: String
    let title: String
    let subtitle: String
    let isActive: Bool
    let isDanger: Bool

    var body: some View {
      VStack(spacing: 5) {
        ZStack {
          RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(
              isDanger
                ? NativePalette.danger.opacity(0.14)
                : (isActive ? NativePalette.primaryBg : NativePalette.surface)
            )
            .frame(width: 28, height: 28)
            .overlay(
              RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(
                  isDanger
                    ? NativePalette.danger.opacity(0.4)
                    : (isActive ? Color.clear : NativePalette.borderStrong),
                  lineWidth: 0.75
                )
            )
          Image(systemName: icon)
            .font(.system(size: 12.5, weight: .medium))
            .foregroundStyle(
              isDanger
                ? NativePalette.danger
                : (isActive ? NativePalette.primaryFg : NativePalette.textPrimary)
            )
        }

        Text(title)
          .font(.system(size: 11.5, weight: .semibold))
          .foregroundStyle(NativePalette.textPrimary)
          .lineLimit(1)

        Text(subtitle)
          .font(.system(size: 9.5, weight: .medium))
          .foregroundStyle(isDanger ? NativePalette.danger : NativePalette.textTertiary)
          .lineLimit(1)
      }
      .padding(.horizontal, 10)
      .padding(.vertical, 12)
      .frame(maxWidth: .infinity)
      .background(
        NativePalette.surfaceSubtle.opacity(0.85),
        in: RoundedRectangle(cornerRadius: 11, style: .continuous)
      )
      .overlay(
        RoundedRectangle(cornerRadius: 11, style: .continuous)
          .stroke(
            isDanger
              ? NativePalette.danger.opacity(0.50)
              : (isActive ? NativePalette.accent.opacity(0.42) : NativePalette.borderStrong),
            lineWidth: isDanger || isActive ? 1.0 : 0.75
          )
      )
      .anchorPreference(key: RoutingAnchorKey.self, value: .bounds) {
        [anchorID: $0]
      }
    }
  }

  private struct RoutingStageRow: View {
    let id: String
    let isFocused: Bool
    var isDanger: Bool = false
    let dotColor: Color
    let tag: String
    let primaryText: String
    let isMonospace: Bool
    let trailingText: String
    let trailingColor: Color

    var body: some View {
      HStack(spacing: 7) {
        Circle()
          .fill(dotColor)
          .frame(width: 5.5, height: 5.5)

        Text(tag)
          .font(.system(size: 9, weight: .semibold, design: .monospaced))
          .foregroundStyle(NativePalette.textSecondary)
          .padding(.horizontal, 4.5)
          .padding(.vertical, 1.5)
          .background(NativePalette.surface, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
          .overlay(
            RoundedRectangle(cornerRadius: 4, style: .continuous)
              .stroke(NativePalette.border, lineWidth: 0.6)
          )
          .fixedSize(horizontal: true, vertical: false)

        Text(primaryText)
          .font(
            isMonospace
              ? .system(size: 11.5, weight: isFocused ? .semibold : .medium, design: .monospaced)
              : .system(size: 11.5, weight: isFocused ? .semibold : .medium)
          )
          .foregroundStyle(NativePalette.textPrimary)
          .lineLimit(1)
          .truncationMode(.middle)

        Spacer(minLength: 6)

        Text(trailingText)
          .font(.system(size: 10.5, weight: .medium))
          .foregroundStyle(trailingColor)
          .lineLimit(1)
          .fixedSize(horizontal: true, vertical: false)
      }
      .padding(.horizontal, 10)
      .padding(.vertical, 7.5)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(
        NativePalette.surfaceSubtle.opacity(0.75),
        in: RoundedRectangle(cornerRadius: 8, style: .continuous)
      )
      .overlay(
        RoundedRectangle(cornerRadius: 8, style: .continuous)
          .stroke(
            isDanger
              ? NativePalette.danger.opacity(0.50)
              : (isFocused ? NativePalette.accent.opacity(0.45) : NativePalette.border),
            lineWidth: isFocused || isDanger ? 1.0 : 0.75
          )
      )
      .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
      .anchorPreference(key: RoutingAnchorKey.self, value: .bounds) {
        [id: $0]
      }
    }
  }

  struct RoutingStageStat: View {
    let value: String
    let label: String
    var tint: Color = NativePalette.textPrimary

    var body: some View {
      HStack(spacing: 4) {
        Text(value)
          .font(.system(size: 12, weight: .semibold).monospacedDigit())
          .foregroundStyle(tint)
        Text(label)
          .font(.system(size: 11))
          .foregroundStyle(NativePalette.textTertiary)
      }
    }
  }

  private struct RoutingInfoItem: View {
    let label: String
    let value: String
    let dotColor: Color

    var body: some View {
      VStack(alignment: .leading, spacing: 3) {
        HStack(spacing: 5) {
          Circle()
            .fill(dotColor)
            .frame(width: 5, height: 5)
          Text(label)
            .font(.system(size: 10.5, weight: .medium))
            .foregroundStyle(NativePalette.textTertiary)
        }
        Text(value)
          .font(.system(size: 11.5, design: .monospaced))
          .foregroundStyle(NativePalette.textPrimary)
          .lineLimit(1)
          .truncationMode(.middle)
          .textSelection(.enabled)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
  }
#endif
