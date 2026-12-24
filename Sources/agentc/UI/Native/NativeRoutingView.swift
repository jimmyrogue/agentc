#if os(macOS) && canImport(SwiftUI) && canImport(AppKit)
  import AgentIsolation
  import SwiftUI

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

  struct NativeRoutingView: View {
    @Bindable var model: NativeAppModel

    var body: some View {
      let projectOptions = buildWorkspaceOptions()
      // Requests can be shown for every project at once; routes and paths belong to one.
      let workspaceOptions =
        model.routingTab == .live
        ? [.init(value: "", title: model.L("全部项目", "All Projects"))] + projectOptions
        : projectOptions
      let activeCount = model.liveFlowSnapshot.activeCount

      ZStack(alignment: .top) {
        NativePalette.canvas
          .ignoresSafeArea()

        ScrollView(.vertical) {
          VStack(alignment: .leading, spacing: NativeMetrics.sectionSpacing) {
            NativeUnderlineTabBar(
              selection: $model.routingTab,
              options: [
                .init(
                  value: .live,
                  title: activeCount > 0
                    ? model.L("请求 \(activeCount)", "Requests \(activeCount)")
                    : model.L("请求", "Requests")
                ),
                .init(value: .topology, title: model.L("线路", "Routes")),
                .init(value: .pathNAT, title: model.L("路径", "Paths")),
              ],
              horizontalPadding: 0,
              height: 42
            ) {
              if projectOptions.count > 1 {
                NativeDropdown(
                  selection: Binding(
                    get: {
                      if workspaceOptions.contains(where: { $0.value == model.routingWorkspacePath }) {
                        return model.routingWorkspacePath
                      }
                      return model.routingTab == .live ? "" : model.activeWorkspacePath
                    },
                    set: { model.routingWorkspacePath = $0 }
                  ),
                  options: workspaceOptions,
                  leadingIcon: "folder",
                  placeholder: model.activeWorkspaceName,
                  dialogTitle: model.L("项目", "Project")
                )
                .frame(width: 210)
              }
            }
            .padding(.top, 6)

            Group {
              switch model.routingTab {
              case .live:
                LiveRoutingMapPane(model: model)
              case .topology:
                NetworkRoutingMapPane(model: model, snapshot: model.routingSnapshotOrBuild())
              case .pathNAT:
                PathNATRoutingMapPane(model: model, snapshot: model.routingSnapshotOrBuild())
              }
            }
            .nativeContentSwap(model.routingTab)
          }
            .padding(.horizontal, NativeMetrics.pagePadding)
            .padding(.bottom, NativeMetrics.pagePadding)
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        }
        .scrollContentBackground(.hidden)
        .clipped()
      }
      .onAppear {
        model.refreshRoutingIfNeeded()
      }
    }

    private func buildWorkspaceOptions() -> [NativeDropdown<String>.Option] {
      var opts: [NativeDropdown<String>.Option] = []
      var seen = Set<String>()
      for ws in model.workspaces?.workspaces ?? [] {
        guard seen.insert(ws.path).inserted else { continue }
        let title = (ws.customName?.isEmpty == false) ? ws.customName! : ws.name
        opts.append(.init(value: ws.path, title: title))
      }
      let active = model.activeWorkspacePath
      if !active.isEmpty, seen.insert(active).inserted {
        opts.insert(.init(value: active, title: model.activeWorkspaceName), at: 0)
      }
      return opts
    }
  }

  private struct NetworkRoutingMapPane: View {
    @Bindable var model: NativeAppModel
    let snapshot: RoutingSnapshot
    @State private var hoveredProfile: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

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
        VStack(alignment: .leading, spacing: 16) {
          networkStageCard(selected: active, display: displayRoute)
        }
      } else {
        NativeEmptyCardRow(text: model.L("还没有账号", "No accounts yet"))
      }
    }

    private func networkStageCard(
      selected: NetworkProfileRouteSnapshot,
      display: NetworkProfileRouteSnapshot
    ) -> some View {
      let edges = buildNetworkEdges(display: display)

      return VStack(alignment: .leading, spacing: 16) {
        HStack(spacing: 8) {
          Text(display.profileName)
            .font(.ui(.body, .semibold))
            .foregroundStyle(NativePalette.textPrimary)

          Spacer(minLength: 8)

          HStack(spacing: 6) {
            NativeStatusDot(color: healthColor(display))
            Text(routeSummary(display))
              .font(.ui(.callout))
              .foregroundStyle(NativePalette.textSecondary)
              .lineLimit(1)
          }
        }

        HStack(alignment: .center, spacing: 0) {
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

          Spacer(minLength: 44)

          networkCenterHub(route: display)
            .frame(width: 96)

          Spacer(minLength: 44)

          VStack(spacing: 6) {
            if let transit = display.primaryNodeName {
              RoutingStageRow(
                id: "net-bar-transit",
                isFocused: display.health != .blockedDirectNAT,
                dotColor: display.health == .blockedDirectNAT ? NativePalette.danger : NativePalette.accent,
                tag: model.L("节点", "Node"),
                primaryText: transit,
                isMonospace: true,
                trailingText: "",
                trailingColor: NativePalette.textTertiary
              )
            }

            if let landing = display.landingNodeLabel {
              RoutingStageRow(
                id: "net-bar-landing",
                isFocused: display.health != .blockedDirectNAT,
                dotColor: NativePalette.accent,
                tag: model.L("落地", "Chain"),
                primaryText: landing,
                isMonospace: true,
                trailingText: "",
                trailingColor: NativePalette.accent
              )
            }

            RoutingStageRow(
              id: "net-bar-exit",
              isFocused: true,
              isDanger: display.health == .blockedDirectNAT || display.health == .unsupportedRegion,
              dotColor: healthColor(display),
              tag: model.L("出口", "Exit"),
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
              tag: model.L("账号", "Login"),
              primaryText: model.L("登录与额度", "Sign-in, quota"),
              isMonospace: false,
              trailingText: display.quotaProxied ? model.L("同线路", "Same route") : model.L("直连", "Direct"),
              trailingColor: display.quotaProxied ? NativePalette.textSecondary : NativePalette.textTertiary
            )
          }
          .frame(minWidth: 236, maxWidth: 312)
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 6)
        .frame(minHeight: 204)
        .overlayPreferenceValue(RoutingAnchorKey.self) { anchors in
          RoutingBezierCanvas(anchors: anchors, edges: edges)
        }

        NativeDivider().opacity(0.35)

        HStack(spacing: 16) {
          RoutingInfoItem(
            label: model.L("沙箱身份", "Sandbox identity"),
            value: "\(display.guestHostname) · \(display.guestIP) · \(display.exitTimezone ?? "UTC")"
          )
          RoutingInfoItem(label: "DNS", value: dnsLabel(display.dns))
          RoutingInfoItem(
            label: model.L("已登录", "Signed in"),
            value: display.loggedInAgents.isEmpty
              ? model.L("无", "None")
              : display.loggedInAgents.joined(separator: ", ")
          )
        }
      }
      .padding(16)
      .background(
        NativePalette.surface,
        in: RoundedRectangle(cornerRadius: NativeMetrics.stageRadius)
      )
      .overlay(
        RoundedRectangle(cornerRadius: NativeMetrics.stageRadius)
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
          : model.L("未绑定地区", "Any region")
      }()

      return Button {
        NativeMotion.run(NativeMotion.selection, reduceMotion: reduceMotion) {
          model.selectedRoutingProfile = route.profileName
        }
      } label: {
        HStack(spacing: 8) {
          NativeStatusDot(color: color)

          VStack(alignment: .leading, spacing: 2) {
            Text(route.profileName)
              .font(.ui(.callout, isSelected ? .semibold : .medium))
              .foregroundStyle(NativePalette.textPrimary)
              .lineLimit(1)
            Text(subtitle)
              .font(.ui(.footnote).monospacedDigit())
              .foregroundStyle(NativePalette.textTertiary)
              .lineLimit(1)
          }

          Spacer(minLength: 4)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
          NativePalette.surfaceSubtle.opacity(0.75),
          in: RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
        )
        .overlay(
          RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
            .stroke(
              isSelected
                ? NativePalette.accent.opacity(0.45)
                : (isHovered ? NativePalette.borderStrong : NativePalette.border),
              lineWidth: isSelected ? 1.0 : 0.75
            )
        )
        .contentShape(RoundedRectangle(cornerRadius: NativeMetrics.controlRadius))
        .anchorPreference(key: RoutingAnchorKey.self, value: .bounds) {
          ["net-profile-\(route.profileName)": $0]
        }
      }
      .buttonStyle(NativeScalePressButtonStyle(scale: 0.98))
      .focusEffectDisabled()
      .animation(NativeMotion.hover, value: isHovered)
      .animation(NativeMotion.resolved(NativeMotion.selection, reduceMotion: reduceMotion), value: isSelected)
      .onHover { hovering in
        hoveredProfile = hovering ? route.profileName : (hoveredProfile == route.profileName ? nil : hoveredProfile)
      }
    }

    private func dnsLabel(_ dns: NetworkRouteDNS) -> String {
      switch dns {
      case .doh: return "DoH · 1.1.1.1, 8.8.8.8"
      case .dohExitBlocksPort53: return model.L("DoH · 出口封了 53 端口", "DoH · exit blocks port 53")
      case .socks5: return "SOCKS5"
      case .blocked: return model.L("已拦截", "Blocked")
      case .host: return model.L("本机", "This Mac")
      }
    }

    private func networkCenterHub(route: NetworkProfileRouteSnapshot) -> some View {
      let isBlocked = route.health == .blockedDirectNAT
      let symbol: PhosphorSymbol = isBlocked
        ? .warning
        : (route.usesDoH443 ? .shieldCheck : .globe)
      let title: String = {
        if isBlocked { return model.L("已拦截", "Blocked") }
        if route.usesDoH443 { return "Mihomo" }
        if route.customSocks5 != nil { return "SOCKS5" }
        return model.L("直连", "Direct")
      }()
      let sub: String = {
        if isBlocked { return model.L("代理已关", "Proxy off") }
        if route.landingNodeLabel != nil { return model.L("链式", "Chained") }
        if route.usesDoH443 { return "DoH 443" }
        if route.customSocks5 != nil { return model.L("自定义", "Custom") }
        return model.L("本机网络", "This Mac")
      }()

      return RoutingStageHub(
        anchorID: "net-hub",
        symbol: symbol,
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

    private func exitMonoLabel(_ route: NetworkProfileRouteSnapshot) -> String {
      if route.health == .blockedDirectNAT {
        return model.L("已拦截", "Blocked")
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
      return route.proxyEnabled ? model.L("未检测", "Not checked") : model.L("本机网络", "This Mac")
    }

    private func routeSummary(_ route: NetworkProfileRouteSnapshot) -> String {
      let exit = route.exitCountryCode ?? "--"
      switch route.health {
      case .healthy:
        return model.L("出口 \(exit)，与绑定一致", "Exit \(exit), as set")
      case .blockedDirectNAT:
        return model.L("已拦截：请先开启代理", "Blocked: turn on the proxy first")
      case .regionMismatch:
        let bound = route.boundCountryCode ?? "--"
        return model.L("出口 \(exit)，应为 \(bound)", "Exit is \(exit), expected \(bound)")
      case .unsupportedRegion:
        return model.L("\(exit) 不受支持，请换节点", "\(exit) isn't supported. Switch nodes")
      case .unverified:
        return model.L("出口未检测", "Exit not checked")
      case .directUnbound:
        return model.L("经本机网络直连", "Direct through this Mac")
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
      case .healthy: return model.L("正常", "OK")
      case .blockedDirectNAT: return model.L("已拦截", "Blocked")
      case .regionMismatch: return model.L("地区不符", "Wrong region")
      case .unsupportedRegion: return model.L("不支持", "Unsupported")
      case .unverified: return model.L("未检测", "Not checked")
      case .directUnbound: return model.L("直连", "Direct")
      }
    }
  }

  private struct PathNATRoutingMapPane: View {
    @Bindable var model: NativeAppModel
    let snapshot: RoutingSnapshot

    @State private var selectedRuleID: String?
    @State private var hoveredRuleID: String?
    @State private var hoveredChannelID: String?
    @State private var simDirection: PathNATSimulationDirection = .hostToGuest
    @State private var simInput: String = ""
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private struct NATChannel: Identifiable {
      let id: String
      let titleZh: String
      let titleEn: String
      let subZh: String
      let subEn: String
      let mountsOnly: Bool
    }

    private let channels: [NATChannel] = [
      .init(id: "host-exec", titleZh: "本机命令", titleEn: "Mac commands", subZh: "双向改写", subEn: "Both ways", mountsOnly: false),
      .init(id: "http-mcp", titleZh: "HTTP MCP", titleEn: "HTTP MCP", subZh: "出站脱敏", subEn: "Outgoing only", mountsOnly: false),
      .init(id: "stdio-mcp", titleZh: "Stdio MCP", titleEn: "Stdio MCP", subZh: "双向改写", subEn: "Both ways", mountsOnly: false),
      .init(id: "virtiofs", titleZh: "共享文件夹", titleEn: "Shared folders", subZh: "直接挂载", subEn: "Mounted", mountsOnly: true),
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
      VStack(alignment: .leading, spacing: 16) {
        if snapshot.hasAbsoluteWorktreePointer {
          NativeCalloutBanner(
            icon: "exclamationmark.triangle.fill",
            tone: NativePalette.warning,
            message: model.L(
              "Git worktree 用了绝对路径，沙箱内无法识别",
              "This Git worktree uses an absolute path the sandbox can't follow"
            ),
            actionTitle: model.L("复制修复命令", "Copy Fix")
          ) {
            model.copyText(
              "git worktree repair --relative-paths",
              toastMessage: model.L("已复制命令", "Copied")
            )
          }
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

    private var pathNATStageCard: some View {
      let focused = highlightedRuleIDs
      let edges = buildPathNATEdges(focused: focused)

      return VStack(alignment: .leading, spacing: 16) {
        HStack(spacing: 8) {
          Text(model.L("沙箱看到的路径", "What the sandbox sees"))
            .font(.ui(.body, .semibold))
            .foregroundStyle(NativePalette.textPrimary)

          Spacer(minLength: 8)

          if !snapshot.hostBridgeEnabled {
            HStack(spacing: 6) {
              NativeStatusDot(color: NativePalette.textTertiary.opacity(0.5))
              Text(model.L("本机桥接已关闭", "Host bridge off"))
                .font(.ui(.callout))
                .foregroundStyle(NativePalette.textSecondary)
            }
          }
        }

        HStack(alignment: .center, spacing: 0) {
          VStack(spacing: 6) {
            ForEach(channels) { channel in
              channelTile(channel: channel, focusedRules: focused)
            }
          }
          .frame(width: 164)

          Spacer(minLength: 44)

          RoutingStageHub(
            anchorID: "nat-hub",
            symbol: .graph,
            title: model.L("路径改写", "Rewrite"),
            subtitle: model.L("\(snapshot.pathEntries.count) 条规则", "\(snapshot.pathEntries.count) rules"),
            isActive: !focused.isEmpty,
            isDanger: false
          )
          .frame(width: 96)

          Spacer(minLength: 44)

          VStack(spacing: 6) {
            ForEach(snapshot.pathEntries) { entry in
              let isHit = focused.contains(entry.id)
              Button {
                NativeMotion.run(NativeMotion.selection, reduceMotion: reduceMotion) {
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
              .buttonStyle(NativeScalePressButtonStyle(scale: 0.98))
              .focusEffectDisabled()
              .onHover { hovering in
                hoveredRuleID = hovering ? entry.id : (hoveredRuleID == entry.id ? nil : hoveredRuleID)
              }
              .help("\(entry.hostPattern) → \(entry.guestPattern)")
            }
          }
          .frame(minWidth: 236, maxWidth: 312)
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 6)
        .frame(minHeight: 204)
        .overlayPreferenceValue(RoutingAnchorKey.self) { anchors in
          RoutingBezierCanvas(anchors: anchors, edges: edges)
        }

        NativeDivider().opacity(0.35)

        HStack(spacing: 12) {
          if let focusedEntry = focusedRuleEntry {
            HStack(spacing: 6) {
              Text(model.shortenPath(focusedEntry.hostPattern))
                .font(.ui(.callout, mono: true))
                .foregroundStyle(NativePalette.textSecondary)
                .lineLimit(1)
                .truncationMode(.middle)
              PhosphorIcon(focusedEntry.mode == .oneWayRedaction ? .arrowRight : .arrowsLeftRight, size: .xs)
                .foregroundStyle(NativePalette.textTertiary)
              Text(focusedEntry.guestPattern)
                .font(.ui(.callout, .medium, mono: true))
                .foregroundStyle(NativePalette.textPrimary)
                .lineLimit(1)
                .truncationMode(.middle)
            }
            .textSelection(.enabled)
          }

          Spacer(minLength: 0)
        }
      }
      .padding(16)
      .background(
        NativePalette.surface,
        in: RoundedRectangle(cornerRadius: NativeMetrics.stageRadius)
      )
      .overlay(
        RoundedRectangle(cornerRadius: NativeMetrics.stageRadius)
          .stroke(NativePalette.border, lineWidth: 1)
      )
    }

    private func channelTile(channel: NATChannel, focusedRules: Set<String>) -> some View {
      let isHovered = hoveredChannelID == channel.id
      let isActive = isHovered || channelApplies(channel, to: focusedRules)

      return HStack(spacing: 8) {
        NativeStatusDot(
          color: isActive ? NativePalette.accent : NativePalette.textTertiary.opacity(0.45)
        )

        VStack(alignment: .leading, spacing: 2) {
          Text(model.isChinese ? channel.titleZh : channel.titleEn)
            .font(.ui(.callout, isHovered ? .semibold : .medium))
            .foregroundStyle(NativePalette.textPrimary)
            .lineLimit(1)
          Text(model.isChinese ? channel.subZh : channel.subEn)
            .font(.ui(.footnote))
            .foregroundStyle(NativePalette.textTertiary)
            .lineLimit(1)
        }

        Spacer(minLength: 4)
      }
      .padding(.horizontal, 12)
      .padding(.vertical, 8)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(
        NativePalette.surfaceSubtle.opacity(0.75),
        in: RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
      )
      .overlay(
        RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
          .stroke(
            isHovered ? NativePalette.accent.opacity(0.45) : NativePalette.border,
            lineWidth: isHovered ? 1.0 : 0.75
          )
      )
      .contentShape(RoundedRectangle(cornerRadius: NativeMetrics.controlRadius))
      .animation(NativeMotion.hover, value: isHovered)
      .animation(NativeMotion.resolved(NativeMotion.selection, reduceMotion: reduceMotion), value: isActive)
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

    private var compactTesterCard: some View {
      let result = activeSimulation
      let clean = simDirection == .guestToHost || !hasPotentialHostLeak(result: result)

      return VStack(alignment: .leading, spacing: 8) {
        HStack(spacing: 8) {
          Text(model.L("试一试", "Try it"))
            .font(.ui(.callout, .semibold))
            .foregroundStyle(NativePalette.textPrimary)

          ForEach(quickPresets(), id: \.title) { preset in
            NativeFilterChip(
              title: preset.title,
              isSelected: simInput == preset.value
            ) {
              simInput = preset.value
              selectedRuleID = nil
            }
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
            HStack(spacing: 6) {
              PhosphorIcon(.arrowsClockwise, size: .sm)
              Text(
                simDirection == .hostToGuest
                  ? model.L("Mac → 沙箱", "Mac → Sandbox")
                  : model.L("沙箱 → Mac", "Sandbox → Mac")
              )
            }
          }
          .buttonStyle(NativeRowActionButtonStyle(subtle: true))
        }

        NativeTextField(
          model.L("粘贴路径或命令输出", "Paste a path or command output"),
          text: $simInput,
          monospaced: true
        )

        HStack(spacing: 8) {
          Text(
            result.changed
              ? model.L("已改写", "Rewritten")
              : model.L("不变", "Unchanged")
          )
          .font(.ui(.footnote, .semibold).monospacedDigit())
          .foregroundStyle(
            result.changed
              ? (simDirection == .hostToGuest ? NativePalette.success : NativePalette.accent)
              : NativePalette.textTertiary
          )
          .padding(.horizontal, 6)
          .padding(.vertical, 2)
          .background(
            NativePalette.surface,
            in: RoundedRectangle(cornerRadius: NativeMetrics.badgeRadius)
          )
          .overlay(
            RoundedRectangle(cornerRadius: NativeMetrics.badgeRadius)
              .stroke(NativePalette.border, lineWidth: 1)
          )

          Text(result.textOutput.isEmpty ? "-" : result.textOutput)
            .font(.ui(.callout, mono: true))
            .foregroundStyle(NativePalette.textPrimary)
            .textSelection(.enabled)
            .lineLimit(2)
            .frame(maxWidth: .infinity, alignment: .leading)

          if simDirection == .hostToGuest {
            PhosphorIcon(clean ? .shieldCheck : .warning, size: .md)
              .foregroundStyle(clean ? NativePalette.success : NativePalette.warning)
              .help(
                clean
                  ? model.L("不含本机用户名和机器名", "No Mac user or computer name found")
                  : model.L("仍含本机用户名或机器名", "Still contains your Mac user or computer name")
              )
          }

          Button {
            model.copyText(result.textOutput, toastMessage: model.L("已复制", "Copied"))
          } label: {
            PhosphorIcon(.copy, size: .sm)
          }
          .buttonStyle(NativeIconButtonStyle(compact: true))
          .help(model.L("复制", "Copy"))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
          NativePalette.surfaceCode,
          in: RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
        )
        .overlay(
          RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
            .stroke(NativePalette.border, lineWidth: 1)
        )
      }
      .padding(16)
      .background(
        NativePalette.surface,
        in: RoundedRectangle(cornerRadius: NativeMetrics.cardRadius)
      )
      .overlay(
        RoundedRectangle(cornerRadius: NativeMetrics.cardRadius)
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
          (model.L("项目", "Project"), "\(snapshot.workspacePath)/src/main.swift"),
          (model.L("用户目录", "Home folder"), "\(hostHome)/.config/tool.json"),
          (model.L("临时文件", "Temp files"), "/var/folders/ab/cdef0123/T/build.log"),
        ]
      } else {
        let guestWS = snapshot.pathEntries.first(where: { $0.category == .workspace })?.guestPattern ?? "/workspace"
        return [
          (model.L("项目", "Project"), "\(guestWS)/src/main.swift"),
          (model.L("用户目录", "Home folder"), "/var/local/host-home/.config/tool.json"),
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
      case .workspace: return model.L("项目", "Project")
      case .profileHome: return model.L("账号目录", "Account")
      case .additionalMount: return model.isChinese ? entry.titleZh : entry.titleEn
      case .xcodePlugins: return "Xcode"
      case .hostHomeFallback: return model.L("用户目录", "Home folder")
      case .homebrewFallback: return "Homebrew"
      case .macTemp: return model.L("临时文件", "Temp files")
      case .hostname: return model.L("机器名", "Computer name")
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
      case .oneWayRedaction: return model.L("隐藏", "Hidden")
      }
    }
  }

  private struct RoutingStageHub: View {
    let anchorID: String
    let symbol: PhosphorSymbol
    let title: String
    let subtitle: String
    let isActive: Bool
    let isDanger: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
      VStack(spacing: 6) {
        PhosphorIcon(symbol, size: .xl)
          .foregroundStyle(
            isDanger
              ? NativePalette.danger
              : (isActive ? NativePalette.textPrimary : NativePalette.textSecondary)
          )
          .frame(width: 24, height: 24)

        Text(title)
          .font(.ui(.callout, .semibold))
          .foregroundStyle(NativePalette.textPrimary)
          .lineLimit(1)

        Text(subtitle)
          .font(.ui(.footnote, .medium))
          .foregroundStyle(isDanger ? NativePalette.danger : NativePalette.textTertiary)
          .lineLimit(1)
      }
      .padding(.horizontal, 12)
      .padding(.vertical, 12)
      .frame(maxWidth: .infinity)
      .background(
        NativePalette.surface,
        in: RoundedRectangle(cornerRadius: NativeMetrics.cardRadius)
      )
      .overlay(
        RoundedRectangle(cornerRadius: NativeMetrics.cardRadius)
          .stroke(
            isDanger
              ? NativePalette.danger.opacity(0.50)
              : (isActive ? NativePalette.borderStrong : NativePalette.border),
            lineWidth: 1
          )
      )
      .anchorPreference(key: RoutingAnchorKey.self, value: .bounds) {
        [anchorID: $0]
      }
      .animation(NativeMotion.resolved(NativeMotion.selection, reduceMotion: reduceMotion), value: isActive)
      .animation(NativeMotion.resolved(NativeMotion.selection, reduceMotion: reduceMotion), value: isDanger)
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
      HStack(spacing: 8) {
        NativeStatusDot(color: dotColor)

        Text(tag)
          .font(.ui(.footnote, .semibold).monospacedDigit())
          .foregroundStyle(NativePalette.textSecondary)
          .padding(.horizontal, 4)
          .padding(.vertical, 2)
          .background(
            NativePalette.surface,
            in: RoundedRectangle(cornerRadius: NativeMetrics.badgeRadius)
          )
          .overlay(
            RoundedRectangle(cornerRadius: NativeMetrics.badgeRadius)
              .stroke(NativePalette.border, lineWidth: 1)
          )
          .fixedSize(horizontal: true, vertical: false)

        Text(primaryText)
          .font(
            isMonospace
              ? .ui(.callout, isFocused ? .semibold : .medium, mono: true)
              : .ui(.callout, isFocused ? .semibold : .medium)
          )
          .foregroundStyle(NativePalette.textPrimary)
          .lineLimit(1)
          .truncationMode(.middle)

        Spacer(minLength: 6)

        if !trailingText.isEmpty {
          Text(trailingText)
            .font(.ui(.subheadline, .medium))
            .foregroundStyle(trailingColor)
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
        }
      }
      .padding(.horizontal, 12)
      .padding(.vertical, 8)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(
        NativePalette.surfaceSubtle.opacity(0.75),
        in: RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
      )
      .overlay(
        RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
          .stroke(
            isDanger
              ? NativePalette.danger.opacity(0.50)
              : (isFocused ? NativePalette.accent.opacity(0.45) : NativePalette.border),
            lineWidth: isFocused || isDanger ? 1.0 : 0.75
          )
      )
      .contentShape(RoundedRectangle(cornerRadius: NativeMetrics.controlRadius))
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
          .font(.ui(.callout, .semibold).monospacedDigit())
          .foregroundStyle(tint)
        Text(label)
          .font(.ui(.subheadline))
          .foregroundStyle(NativePalette.textTertiary)
      }
    }
  }

  private struct RoutingInfoItem: View {
    let label: String
    let value: String

    var body: some View {
      VStack(alignment: .leading, spacing: 2) {
        Text(label)
          .font(.ui(.subheadline))
          .foregroundStyle(NativePalette.textTertiary)
        Text(value)
          .font(.ui(.callout).monospacedDigit())
          .foregroundStyle(NativePalette.textPrimary)
          .lineLimit(1)
          .truncationMode(.middle)
          .textSelection(.enabled)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
  }
#endif
