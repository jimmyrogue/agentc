#if os(macOS) && canImport(SwiftUI) && canImport(AppKit)
  import AgentIsolation
  import SwiftUI

  // MARK: - Anchor Preference & Hairline Bezier Canvas (Magpie-inspired)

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
          for edge in ordered {
            guard let fromAnchor = anchors[edge.fromID],
              let toAnchor = anchors[edge.toID]
            else { continue }

            let fromRect = proxy[fromAnchor]
            let toRect = proxy[toAnchor]
            guard fromRect.width > 0, toRect.width > 0 else { continue }

            let start = CGPoint(x: fromRect.maxX + 1, y: fromRect.midY)
            let end = CGPoint(x: toRect.minX - 1, y: toRect.midY)
            let span = max(18, abs(end.x - start.x) * 0.52)

            var path = Path()
            path.move(to: start)
            path.addCurve(
              to: end,
              control1: CGPoint(x: start.x + span, y: start.y),
              control2: CGPoint(x: end.x - span, y: end.y)
            )

            if edge.highlighted {
              let style = edge.dashed
                ? StrokeStyle(lineWidth: 1.45, lineCap: .round, dash: [4, 3.5])
                : StrokeStyle(lineWidth: 1.45, lineCap: .round)
              context.stroke(path, with: .color(edge.color.opacity(0.9)), style: style)
            } else {
              let style = StrokeStyle(lineWidth: 1.0, lineCap: .round)
              context.stroke(path, with: .color(NativePalette.borderStrong.opacity(0.45)), style: style)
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
          .help(model.L("刷新状态", "Refresh"))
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

  // MARK: - Tab 1: Network & Profile Routing (Minimalist Magpie Card)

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
        networkMagpieCard(selected: active, display: displayRoute)
      } else {
        NativeSection(model.L("网络与账号路由", "Network Routing")) {
          NativeEmptyCardRow(text: model.L("暂无账号方案", "No profiles configured"))
        }
      }
    }

    private func networkMagpieCard(
      selected: NetworkProfileRouteSnapshot,
      display: NetworkProfileRouteSnapshot
    ) -> some View {
      let edges = buildNetworkEdges(selected: selected, display: display)
      let totalCount = snapshot.networkRoutes.count
      let boundCount = snapshot.networkRoutes.filter { $0.boundCountryCode != nil }.count
      let issueCount = snapshot.networkRoutes.filter {
        $0.health == .blockedDirectNAT || $0.health == .regionMismatch || $0.health == .unsupportedRegion
      }.count

      return VStack(alignment: .leading, spacing: 18) {
        // Minimal 2-line header (Magpie style)
        VStack(alignment: .leading, spacing: 4) {
          HStack(spacing: 6) {
            Text(display.profileName)
              .font(.system(size: 14, weight: .semibold))
              .foregroundStyle(NativePalette.textPrimary)

            Text(headerMetaLine(display))
              .font(.system(size: 13))
              .foregroundStyle(NativePalette.textSecondary)
              .lineLimit(1)

            Spacer(minLength: 8)

            if display.runningSessions > 0 {
              HStack(spacing: 5) {
                Circle()
                  .fill(NativePalette.success)
                  .frame(width: 6, height: 6)
                Text(model.L("\(display.runningSessions) 个运行中", "\(display.runningSessions) running"))
                  .font(.caption)
                  .foregroundStyle(NativePalette.textSecondary)
              }
            }
          }

          Text(headerSummaryLine(display))
            .font(.caption)
            .foregroundStyle(NativePalette.textSecondary)
            .lineLimit(2)
        }

        // Asymmetric 3-column Magpie flow: compact left tiles -> square hub -> single-line right bars
        HStack(alignment: .center, spacing: 36) {
          // Left: Profile tiles
          VStack(spacing: 8) {
            ForEach(snapshot.networkRoutes) { route in
              profileTile(
                route: route,
                isSelected: route.profileName == selected.profileName,
                isHovered: hoveredProfile == route.profileName
              )
            }
          }
          .frame(width: 122)

          // Center: Monochrome hub
          networkCenterHub(route: display)
            .frame(width: 110)

          // Right: Clean single-line horizontal bars
          VStack(spacing: 8) {
            if let transit = display.primaryNodeName {
              MagpieRightBar(
                id: "net-bar-transit",
                isActive: display.health != .blockedDirectNAT,
                isDashed: false,
                dotColor: healthColor(display),
                title: model.L("中转", "Transit"),
                monoValue: transit,
                statusText: model.L("主节点", "Primary"),
                statusColor: NativePalette.textSecondary
              )
            }

            if let landing = display.landingNodeLabel {
              MagpieRightBar(
                id: "net-bar-landing",
                isActive: display.health != .blockedDirectNAT,
                isDashed: false,
                dotColor: NativePalette.accent,
                title: model.L("落地", "Landing"),
                monoValue: landing,
                statusText: "dialer",
                statusColor: NativePalette.accent
              )
            }

            MagpieRightBar(
              id: "net-bar-exit",
              isActive: display.health == .healthy,
              isDashed: display.health == .blockedDirectNAT || display.health == .regionMismatch || display.health == .unsupportedRegion,
              dotColor: healthColor(display),
              title: model.L("出口", "Exit"),
              monoValue: exitMonoLabel(display),
              statusText: healthLabel(display.health),
              statusColor: healthColor(display)
            )

            MagpieRightBar(
              id: "net-bar-vm",
              isActive: display.runningSessions > 0,
              isDashed: display.health == .blockedDirectNAT,
              dotColor: display.runningSessions > 0 ? NativePalette.success : NativePalette.textSecondary,
              title: model.L("VM 会话", "VM Session"),
              monoValue: display.guestHostname,
              statusText: display.health == .blockedDirectNAT
                ? model.L("已拦截", "Blocked")
                : (display.runningSessions > 0 ? "\(display.runningSessions) VM" : model.L("就绪", "Ready")),
              statusColor: display.health == .blockedDirectNAT
                ? NativePalette.danger
                : (display.runningSessions > 0 ? NativePalette.success : NativePalette.textSecondary)
            )

            MagpieRightBar(
              id: "net-bar-services",
              isActive: display.quotaProxied,
              isDashed: false,
              dotColor: display.quotaProxied ? NativePalette.accent : NativePalette.textTertiary,
              title: model.L("配额 · OAuth", "Quota · OAuth"),
              monoValue: display.quotaProxied
                ? model.L("同链路代理", "Shared proxy")
                : model.L("未代理", "Not proxied"),
              statusText: display.quotaProxied ? model.L("已隔离", "Isolated") : model.L("直连", "Direct"),
              statusColor: display.quotaProxied ? NativePalette.textPrimary : NativePalette.textTertiary
            )
          }
          .frame(maxWidth: .infinity)
        }
        .padding(.vertical, 6)
        .backgroundPreferenceValue(RoutingAnchorKey.self) { anchors in
          RoutingBezierCanvas(anchors: anchors, edges: edges)
        }

        Divider()

        // Quiet Magpie summary + 3 tabular numbers
        HStack(alignment: .firstTextBaseline, spacing: 16) {
          Text(footerTakeaway(display))
            .font(.system(size: 12.5))
            .foregroundStyle(NativePalette.textPrimary)
            .lineLimit(2)

          Spacer(minLength: 12)

          HStack(spacing: 20) {
            quietStat(value: "\(totalCount)", label: model.L("账号", "profiles"))
            quietStat(value: "\(boundCount)", label: model.L("绑定地区", "bound"))
            quietStat(
              value: "\(issueCount)",
              label: model.L("异常拦截", "blocked"),
              tint: issueCount > 0 ? NativePalette.danger : NativePalette.textPrimary
            )
          }
        }

        // Concise 3-bullet breakdown (Magpie "How it routes" style)
        VStack(alignment: .leading, spacing: 5) {
          Text(model.L("当前链路详情", "Active route details"))
            .font(.caption.weight(.semibold))
            .foregroundStyle(NativePalette.textPrimary)
            .padding(.bottom, 1)

          routeBullet(
            dot: NativePalette.textTertiary,
            text: model.L(
              "虚拟身份：\(display.guestHostname) · \(display.guestIP) · \(display.exitTimezone ?? "UTC")",
              "Guest identity: \(display.guestHostname) · \(display.guestIP) · \(display.exitTimezone ?? "UTC")"
            )
          )
          routeBullet(
            dot: display.usesDoH443 ? NativePalette.success : NativePalette.textTertiary,
            text: model.L("DNS 解析：\(display.dnsSummary)", "DNS: \(display.dnsSummary)")
          )
          routeBullet(
            dot: display.loggedInAgents.isEmpty ? NativePalette.textTertiary : NativePalette.accent,
            text: display.loggedInAgents.isEmpty
              ? model.L("已登录 Agent：暂无", "Signed-in agents: none")
              : model.L(
                "已登录 Agent：\(display.loggedInAgents.joined(separator: ", "))",
                "Signed-in agents: \(display.loggedInAgents.joined(separator: ", "))"
              )
          )
        }
      }
      .padding(18)
      .background(
        NativePalette.surface,
        in: RoundedRectangle(cornerRadius: NativeMetrics.cardRadius, style: .continuous)
      )
      .overlay(
        RoundedRectangle(cornerRadius: NativeMetrics.cardRadius, style: .continuous)
          .strokeBorder(NativePalette.border, lineWidth: 1)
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
        VStack(spacing: 4) {
          HStack(spacing: 5) {
            Circle()
              .fill(color)
              .frame(width: 6, height: 6)
            Text(route.profileName)
              .font(.system(size: 12.5, weight: .semibold))
              .foregroundStyle(NativePalette.textPrimary)
              .lineLimit(1)
          }

          Text(subtitle)
            .font(.system(size: 10.5, design: .monospaced))
            .foregroundStyle(NativePalette.textTertiary)
            .lineLimit(1)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity)
        .background(
          RoundedRectangle(cornerRadius: 9, style: .continuous)
            .fill(NativePalette.surface)
        )
        .overlay(
          RoundedRectangle(cornerRadius: 9, style: .continuous)
            .strokeBorder(
              isSelected
                ? NativePalette.textPrimary
                : (isHovered ? NativePalette.borderStrong : NativePalette.border),
              lineWidth: isSelected ? 1.25 : 1
            )
        )
        .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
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
        : (route.usesDoH443 ? "lock.shield" : (route.customSocks5 != nil ? "network" : "arrow.triangle.branch"))
      let title: String = {
        if isBlocked { return model.L("已拦截", "Blocked") }
        if route.usesDoH443 { return "Mihomo" }
        if route.customSocks5 != nil { return "SOCKS5" }
        return model.L("直连", "Direct")
      }()
      let sub: String = {
        if isBlocked { return "Direct NAT" }
        if route.usesDoH443 { return "DoH 443" }
        if route.customSocks5 != nil { return "Custom" }
        return "Host NAT"
      }()
      let pill: String = {
        if isBlocked { return model.L("禁止直连", "Blocked") }
        if route.landingNodeLabel != nil { return model.L("链式代理", "Chained") }
        if route.proxyEnabled { return model.L("代理中", "Proxied") }
        return model.L("本机直连", "Direct")
      }()

      return MagpieCenterHub(
        anchorID: "net-hub",
        icon: icon,
        title: title,
        subtitle: sub,
        pillText: pill,
        isDanger: isBlocked
      )
    }

    private func buildNetworkEdges(
      selected: NetworkProfileRouteSnapshot,
      display: NetworkProfileRouteSnapshot
    ) -> [RoutingBezierEdge] {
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
            dashed: isFocused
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
            color: activeColor,
            highlighted: !isBlocked,
            dashed: true
          )
        )
      }
      if display.landingNodeLabel != nil {
        edges.append(
          RoutingBezierEdge(
            fromID: "net-hub",
            toID: "net-bar-landing",
            color: NativePalette.accent,
            highlighted: !isBlocked,
            dashed: true
          )
        )
      }
      edges.append(
        RoutingBezierEdge(
          fromID: "net-hub",
          toID: "net-bar-exit",
          color: activeColor,
          highlighted: true,
          dashed: true
        )
      )
      edges.append(
        RoutingBezierEdge(
          fromID: "net-hub",
          toID: "net-bar-vm",
          color: display.runningSessions > 0 ? NativePalette.success : NativePalette.textSecondary,
          highlighted: display.runningSessions > 0,
          dashed: true
        )
      )
      edges.append(
        RoutingBezierEdge(
          fromID: "net-hub",
          toID: "net-bar-services",
          color: NativePalette.accent,
          highlighted: display.quotaProxied,
          dashed: true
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

    private func headerSummaryLine(_ route: NetworkProfileRouteSnapshot) -> String {
      if route.health == .blockedDirectNAT {
        return model.L(
          "已绑定地区 \(route.boundCountryCode ?? "")，全局代理未开启时自动拦截直连，防止暴露本机 IP。",
          "Bound to \(route.boundCountryCode ?? ""). Direct NAT is blocked while proxy is off to protect your host IP."
        )
      }
      if route.usesDoH443 {
        return model.L(
          "点击左侧账号可切换查看其专属代理链、DoH 443 解析与出口身份。",
          "Select a profile on the left to inspect its proxy chain, DoH 443 resolution, and exit identity."
        )
      }
      return model.L(
        "当前未启用内置全局代理，流量按本机或自定义 SOCKS5 规则出站。",
        "Built-in global proxy is off. Traffic exits directly or via custom SOCKS5."
      )
    }

    private func exitMonoLabel(_ route: NetworkProfileRouteSnapshot) -> String {
      if route.health == .blockedDirectNAT {
        return model.L("禁止直连出站", "Direct blocked")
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
      return route.proxyEnabled ? model.L("待探测出口", "Unverified") : model.L("本机网络", "Host network")
    }

    private func footerTakeaway(_ route: NetworkProfileRouteSnapshot) -> String {
      switch route.health {
      case .healthy:
        let city = route.exitCity.map { " (\($0))" } ?? ""
        return model.L(
          "出口 \(route.exitCountryCode ?? "--")\(city) 与账号绑定一致，VM、配额与 OAuth 共用此链路。",
          "Exit \(route.exitCountryCode ?? "--")\(city) matches profile binding across VM, quota, and OAuth."
        )
      case .blockedDirectNAT:
        return model.L(
          "启动已拦截：请先在「网络代理」开启代理后再启动该账号。",
          "Launch blocked: enable proxy in Network Proxy before starting this bound profile."
        )
      case .regionMismatch:
        return model.L(
          "出口地区 (\(route.exitCountryCode ?? "--")) 与绑定地区 (\(route.boundCountryCode ?? "--")) 不一致。",
          "Exit region (\(route.exitCountryCode ?? "--")) does not match bound region (\(route.boundCountryCode ?? "--"))."
        )
      case .unsupportedRegion:
        return model.L(
          "当前出口 (\(route.exitCountryCode ?? "--")) 位于高风险地区，建议切换节点。",
          "Exit (\(route.exitCountryCode ?? "--")) is in an unsupported region. Switch node."
        )
      case .unverified:
        return model.L(
          "代理已配置，建议在「网络代理」运行一次出口检测以锁定地区与时区。",
          "Proxy is active. Run an exit check in Network Proxy to verify region and timezone."
        )
      case .directUnbound:
        return model.L(
          "未绑定地区且未开启全局代理，当前通过宿主机网络直连。",
          "Unbound profile with proxy off; traffic exits through the host network."
        )
      }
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
        return model.L("合规", "Healthy")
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
  }

  // MARK: - Tab 2: Path NAT Routing (Minimalist Magpie Card + Slim Tester)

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
      let title: String
      let subZh: String
      let subEn: String
      let mountsOnly: Bool
    }

    private let channels: [NATChannel] = [
      .init(id: "host-exec", title: "host-exec", subZh: "双向改写", subEn: "Bi-NAT", mountsOnly: false),
      .init(id: "http-mcp", title: "HTTP MCP", subZh: "出站脱敏", subEn: "Sanitize", mountsOnly: false),
      .init(id: "stdio-mcp", title: "Stdio MCP", subZh: "双向流式", subEn: "Stream", mountsOnly: false),
      .init(id: "virtiofs", title: "VirtioFS", subZh: "目录挂载", subEn: "Mounts", mountsOnly: true),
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

        pathNATMagpieCard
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
        Image(systemName: "exclamationmark.triangle.fill")
          .font(.system(size: 12))
          .foregroundStyle(NativePalette.warning)

        Text(
          model.L(
            "当前工作区 .git 含绝对宿主路径，建议执行 `git worktree repair --relative-paths`。",
            "Workspace .git points to an absolute host path. Run `git worktree repair --relative-paths`."
          )
        )
        .font(.caption)
        .foregroundStyle(NativePalette.textPrimary)
        .lineLimit(2)

        Spacer(minLength: 6)

        Button(model.L("复制命令", "Copy")) {
          model.copyText(
            "git worktree repair --relative-paths",
            toastMessage: model.L("已复制修复命令", "Copied command")
          )
        }
        .buttonStyle(NativeSecondaryButtonStyle())
      }
      .padding(.horizontal, 12)
      .padding(.vertical, 9)
      .background(
        NativePalette.warning.opacity(0.08),
        in: RoundedRectangle(cornerRadius: NativeMetrics.cardRadius, style: .continuous)
      )
      .overlay(
        RoundedRectangle(cornerRadius: NativeMetrics.cardRadius, style: .continuous)
          .strokeBorder(NativePalette.warning.opacity(0.28), lineWidth: 1)
      )
    }

    private var pathNATMagpieCard: some View {
      let focused = highlightedRuleIDs
      let edges = buildPathNATEdges(focused: focused)
      let mountCount = snapshot.pathEntries.filter {
        $0.mode == .bidirectionalMountRW || $0.mode == .neutralMountRO
      }.count
      let natCount = snapshot.pathEntries.count - mountCount

      return VStack(alignment: .leading, spacing: 18) {
        // Minimal 2-line header
        VStack(alignment: .leading, spacing: 4) {
          HStack(spacing: 6) {
            Text("PathNATRouter")
              .font(.system(size: 14, weight: .semibold))
              .foregroundStyle(NativePalette.textPrimary)

            Text(
              model.L(
                "· \(snapshot.pathEntries.count) 条规则 · \(snapshot.mountPathScheme == .workspace ? "工作区隔离" : "宿主路径")",
                "· \(snapshot.pathEntries.count) rules · \(snapshot.mountPathScheme == .workspace ? "Workspace isolation" : "Host path")"
              )
            )
            .font(.system(size: 13))
            .foregroundStyle(NativePalette.textSecondary)
            .lineLimit(1)

            Spacer(minLength: 8)

            HStack(spacing: 5) {
              Circle()
                .fill(snapshot.hostBridgeEnabled ? NativePalette.success : NativePalette.textTertiary)
                .frame(width: 6, height: 6)
              Text(
                snapshot.hostBridgeEnabled
                  ? model.L("桥接已启用", "Bridge on")
                  : model.L("桥接未启用", "Bridge off")
              )
              .font(.caption)
              .foregroundStyle(NativePalette.textSecondary)
            }
          }

          Text(
            model.L(
              "按目录段最长前缀（LPM）与单遍扫描自动改写路径，隐藏宿主机用户名、临时目录与主机名。",
              "Rewrites host and container paths via segment LPM and single-pass scanning to hide host details."
            )
          )
          .font(.caption)
          .foregroundStyle(NativePalette.textSecondary)
        }

        // 3-column Magpie flow: entry channels -> monochrome hub -> single-line rule bars
        HStack(alignment: .center, spacing: 36) {
          // Left: Protected entry channels
          VStack(spacing: 8) {
            ForEach(channels) { channel in
              channelTile(channel: channel, focusedRules: focused)
            }
          }
          .frame(width: 118)

          // Center: Monochrome hub
          MagpieCenterHub(
            anchorID: "nat-hub",
            icon: "point.3.connected.trianglepath.dotted",
            title: "PathNAT",
            subtitle: "Radix · AC",
            pillText: "SNAT · DNAT",
            isDanger: false
          )
          .frame(width: 110)

          // Right: Single-line rule bars
          VStack(spacing: 7) {
            ForEach(snapshot.pathEntries) { entry in
              let isHit = focused.contains(entry.id)
              Button {
                withAnimation(.easeOut(duration: 0.14)) {
                  selectedRuleID = (selectedRuleID == entry.id) ? nil : entry.id
                }
              } label: {
                MagpieRightBar(
                  id: "nat-rule-\(entry.id)",
                  isActive: isHit,
                  isDashed: entry.mode == .oneWayRedaction && !isHit,
                  dotColor: modeColor(entry.mode),
                  title: shortRuleTitle(entry),
                  monoValue: entry.guestPattern,
                  statusText: modeShortLabel(entry.mode),
                  statusColor: isHit ? NativePalette.textPrimary : NativePalette.textSecondary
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
          .frame(maxWidth: .infinity)
        }
        .padding(.vertical, 4)
        .backgroundPreferenceValue(RoutingAnchorKey.self) { anchors in
          RoutingBezierCanvas(anchors: anchors, edges: edges)
        }

        Divider()

        // Quiet Magpie footer: full host -> guest mapping of focused rule + 2 quiet counts
        HStack(alignment: .center, spacing: 14) {
          if let focusedEntry = focusedRuleEntry {
            VStack(alignment: .leading, spacing: 3) {
              Text(model.isChinese ? focusedEntry.titleZh : focusedEntry.titleEn)
                .font(.caption.weight(.semibold))
                .foregroundStyle(NativePalette.textPrimary)
              HStack(spacing: 6) {
                Text(model.shortenPath(focusedEntry.hostPattern))
                  .font(.caption.monospaced())
                  .foregroundStyle(NativePalette.textSecondary)
                  .lineLimit(1)
                  .truncationMode(.middle)
                Image(systemName: focusedEntry.mode == .oneWayRedaction ? "arrow.right" : "arrow.left.arrow.right")
                  .font(.system(size: 9.5, weight: .semibold))
                  .foregroundStyle(NativePalette.textTertiary)
                Text(focusedEntry.guestPattern)
                  .font(.caption.monospaced().weight(.medium))
                  .foregroundStyle(NativePalette.textPrimary)
                  .lineLimit(1)
                  .truncationMode(.middle)
              }
              .textSelection(.enabled)
            }
          }

          Spacer(minLength: 10)

          HStack(spacing: 20) {
            quietStat(value: "\(mountCount)", label: model.L("挂载", "mounts"))
            quietStat(value: "\(natCount)", label: model.L("改写脱敏", "rewrites"))
          }
        }
      }
      .padding(18)
      .background(
        NativePalette.surface,
        in: RoundedRectangle(cornerRadius: NativeMetrics.cardRadius, style: .continuous)
      )
      .overlay(
        RoundedRectangle(cornerRadius: NativeMetrics.cardRadius, style: .continuous)
          .strokeBorder(NativePalette.border, lineWidth: 1)
      )
    }

    private func channelTile(channel: NATChannel, focusedRules: Set<String>) -> some View {
      let isHovered = hoveredChannelID == channel.id
      let isActive = isHovered || channelApplies(channel, to: focusedRules)

      return VStack(spacing: 3) {
        HStack(spacing: 5) {
          Circle()
            .fill(isActive ? NativePalette.accent : NativePalette.textTertiary.opacity(0.45))
            .frame(width: 5.5, height: 5.5)
          Text(channel.title)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(NativePalette.textPrimary)
            .lineLimit(1)
        }
        Text(model.isChinese ? channel.subZh : channel.subEn)
          .font(.system(size: 10.5))
          .foregroundStyle(NativePalette.textTertiary)
          .lineLimit(1)
      }
      .padding(.horizontal, 10)
      .padding(.vertical, 9)
      .frame(maxWidth: .infinity)
      .background(
        RoundedRectangle(cornerRadius: 9, style: .continuous)
          .fill(NativePalette.surface)
      )
      .overlay(
        RoundedRectangle(cornerRadius: 9, style: .continuous)
          .strokeBorder(
            isHovered ? NativePalette.textPrimary : NativePalette.border,
            lineWidth: isHovered ? 1.2 : 1
          )
      )
      .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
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
            highlighted: active,
            dashed: active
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
            dashed: true
          )
        )
      }

      return edges
    }

    // MARK: - Slim Inline Path Tester

    private var compactTesterCard: some View {
      let result = activeSimulation
      let clean = simDirection == .guestToHost || !hasPotentialHostLeak(result: result)

      return VStack(alignment: .leading, spacing: 10) {
        HStack(spacing: 8) {
          Text(model.L("路径测试", "Test Path"))
            .font(.caption.weight(.semibold))
            .foregroundStyle(NativePalette.textSecondary)

          ForEach(quickPresets(), id: \.title) { preset in
            Button {
              simInput = preset.value
              selectedRuleID = nil
            } label: {
              Text(preset.title)
                .font(.caption)
                .foregroundStyle(
                  simInput == preset.value ? NativePalette.textPrimary : NativePalette.textSecondary
                )
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(
                  RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                    .fill(simInput == preset.value ? NativePalette.surfaceSubtle : Color.clear)
                )
                .overlay(
                  RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                    .strokeBorder(
                      simInput == preset.value ? NativePalette.borderStrong : NativePalette.border,
                      lineWidth: 0.75
                    )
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
            HStack(spacing: 5) {
              Image(systemName: "arrow.left.arrow.right")
                .font(.system(size: 10, weight: .semibold))
              Text(
                simDirection == .hostToGuest
                  ? model.L("宿主 → 容器", "Host → Guest")
                  : model.L("容器 → 宿主", "Guest → Host")
              )
              .font(.caption.weight(.medium))
            }
          }
          .buttonStyle(NativeSecondaryButtonStyle())
        }

        HStack(spacing: 8) {
          TextField(
            model.L("输入路径或文本实时验证改写...", "Enter path or text to test rewrite..."),
            text: $simInput
          )
          .textFieldStyle(.plain)
          .font(.system(size: 12, design: .monospaced))
          .foregroundStyle(NativePalette.textPrimary)
          .padding(.horizontal, 10)
          .frame(height: 30)
          .background(
            NativePalette.surfaceSubtle,
            in: RoundedRectangle(cornerRadius: 7, style: .continuous)
          )
          .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
              .strokeBorder(NativePalette.border, lineWidth: 1)
          )
        }

        // Single-line rewritten output
        HStack(spacing: 8) {
          Text(
            result.changed
              ? (simDirection == .hostToGuest ? "SNAT" : "DNAT")
              : model.L("透传", "PASS")
          )
          .font(.system(size: 10, weight: .semibold, design: .monospaced))
          .foregroundStyle(
            result.changed
              ? (simDirection == .hostToGuest ? NativePalette.success : NativePalette.accent)
              : NativePalette.textTertiary
          )
          .padding(.horizontal, 6)
          .padding(.vertical, 2)
          .background(NativePalette.surface, in: RoundedRectangle(cornerRadius: 4.5, style: .continuous))
          .overlay(
            RoundedRectangle(cornerRadius: 4.5, style: .continuous)
              .strokeBorder(NativePalette.border, lineWidth: 0.75)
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
                  ? model.L("无宿主用户名或主机名泄露", "Clean: no host identifier leak")
                  : model.L("检测到未脱敏宿主标识", "Host identifier still present")
              )
          }

          Button {
            model.copyText(result.textOutput, toastMessage: model.L("已复制结果", "Copied output"))
          } label: {
            Image(systemName: "doc.on.doc")
              .font(.system(size: 11))
              .foregroundStyle(NativePalette.textSecondary)
          }
          .buttonStyle(.plain)
          .help(model.L("复制结果", "Copy"))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
          NativePalette.canvas,
          in: RoundedRectangle(cornerRadius: 7, style: .continuous)
        )
        .overlay(
          RoundedRectangle(cornerRadius: 7, style: .continuous)
            .strokeBorder(NativePalette.border, lineWidth: 1)
        )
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
      case .profileHome: return model.L("账号主目录", "Home")
      case .additionalMount: return model.isChinese ? entry.titleZh : entry.titleEn
      case .xcodePlugins: return model.L("Xcode 插件", "Xcode")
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
      case .bidirectionalTextNAT: return NativePalette.warning
      case .oneWayRedaction: return NativePalette.textSecondary
      }
    }

    private func modeShortLabel(_ mode: PathNATMode) -> String {
      switch mode {
      case .bidirectionalMountRW: return model.L("双向 RW", "RW mount")
      case .neutralMountRO: return model.L("只读 RO", "RO mount")
      case .bidirectionalTextNAT: return model.L("文本 NAT", "Text NAT")
      case .oneWayRedaction: return model.L("单向脱敏", "Redact")
      }
    }
  }

  // MARK: - Shared Magpie Visual Primitives

  private struct MagpieCenterHub: View {
    let anchorID: String
    let icon: String
    let title: String
    let subtitle: String
    let pillText: String
    let isDanger: Bool

    var body: some View {
      VStack(spacing: 6) {
        Image(systemName: icon)
          .font(.system(size: 18, weight: .medium))
          .foregroundStyle(isDanger ? NativePalette.danger : NativePalette.textPrimary)

        VStack(spacing: 1) {
          Text(title)
            .font(.system(size: 12.5, weight: .semibold))
            .foregroundStyle(NativePalette.textPrimary)
            .lineLimit(1)
          Text(subtitle)
            .font(.system(size: 10.5, design: .monospaced))
            .foregroundStyle(NativePalette.textTertiary)
            .lineLimit(1)
        }

        Text(pillText)
          .font(.system(size: 10, weight: .semibold))
          .foregroundStyle(isDanger ? Color.white : NativePalette.primaryFg)
          .padding(.horizontal, 8)
          .padding(.vertical, 3)
          .background(
            isDanger ? NativePalette.danger : NativePalette.primaryBg,
            in: Capsule()
          )
          .lineLimit(1)
      }
      .padding(.horizontal, 10)
      .padding(.vertical, 14)
      .frame(maxWidth: .infinity)
      .background(
        RoundedRectangle(cornerRadius: 11, style: .continuous)
          .fill(NativePalette.surface)
      )
      .overlay(
        RoundedRectangle(cornerRadius: 11, style: .continuous)
          .strokeBorder(isDanger ? NativePalette.danger : NativePalette.textPrimary, lineWidth: 1.25)
      )
      .anchorPreference(key: RoutingAnchorKey.self, value: .bounds) {
        [anchorID: $0]
      }
    }
  }

  private struct MagpieRightBar: View {
    let id: String
    let isActive: Bool
    let isDashed: Bool
    let dotColor: Color
    let title: String
    let monoValue: String
    let statusText: String
    let statusColor: Color

    var body: some View {
      HStack(spacing: 8) {
        // Magpie filled vs hollow indicator circle
        if isActive {
          Circle()
            .fill(dotColor)
            .frame(width: 6.5, height: 6.5)
        } else {
          Circle()
            .strokeBorder(NativePalette.textTertiary.opacity(0.65), lineWidth: 1.1)
            .frame(width: 6.5, height: 6.5)
        }

        Text(title)
          .font(.system(size: 12.5, weight: .semibold))
          .foregroundStyle(isActive ? NativePalette.textPrimary : NativePalette.textSecondary)
          .lineLimit(1)
          .fixedSize(horizontal: true, vertical: false)

        Text(monoValue)
          .font(.system(size: 11, design: .monospaced))
          .foregroundStyle(isActive ? NativePalette.textPrimary : NativePalette.textSecondary)
          .lineLimit(1)
          .truncationMode(.middle)
          .padding(.horizontal, 7)
          .padding(.vertical, 2.5)
          .background(
            NativePalette.surfaceSubtle,
            in: RoundedRectangle(cornerRadius: 5, style: .continuous)
          )

        Spacer(minLength: 6)

        Text(statusText)
          .font(.system(size: 11.5, weight: isActive ? .medium : .regular))
          .foregroundStyle(statusColor)
          .lineLimit(1)
          .fixedSize(horizontal: true, vertical: false)
      }
      .padding(.horizontal, 11)
      .frame(height: 36)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(
        RoundedRectangle(cornerRadius: 8.5, style: .continuous)
          .fill(NativePalette.surface)
      )
      .overlay(
        RoundedRectangle(cornerRadius: 8.5, style: .continuous)
          .strokeBorder(
            isActive
              ? NativePalette.textPrimary
              : (isDashed ? statusColor.opacity(0.45) : NativePalette.border),
            style: isDashed && !isActive
              ? StrokeStyle(lineWidth: 1, dash: [4, 3])
              : StrokeStyle(lineWidth: isActive ? 1.2 : 1)
          )
      )
      .contentShape(RoundedRectangle(cornerRadius: 8.5, style: .continuous))
      .anchorPreference(key: RoutingAnchorKey.self, value: .bounds) {
        [id: $0]
      }
    }
  }

  private func quietStat(
    value: String,
    label: String,
    tint: Color = NativePalette.textPrimary
  ) -> some View {
    VStack(alignment: .leading, spacing: 1) {
      Text(value)
        .font(.system(size: 16, weight: .semibold).monospacedDigit())
        .foregroundStyle(tint)
        .lineLimit(1)
      Text(label)
        .font(.system(size: 10.5))
        .foregroundStyle(NativePalette.textTertiary)
        .lineLimit(1)
    }
  }

  private func routeBullet(dot: Color, text: String) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: 7) {
      Circle()
        .fill(dot)
        .frame(width: 4.5, height: 4.5)
        .offset(y: -1)
      Text(text)
        .font(.caption)
        .foregroundStyle(NativePalette.textSecondary)
        .lineLimit(2)
        .textSelection(.enabled)
    }
  }
#endif
