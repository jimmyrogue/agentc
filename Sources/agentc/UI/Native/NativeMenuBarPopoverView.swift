#if os(macOS) && canImport(SwiftUI) && canImport(AppKit)
  import AppKit
  import SwiftUI

  enum MenuBarPopoverTab: String, CaseIterable, Identifiable {
    case monitor
    case workspaces
    case network
    var id: String { rawValue }
  }

  struct NativeMenuBarPopoverView: View {
    @Bindable var model: NativeAppModel
    let onOpenMainWindow: (NativeRoute?) -> Void
    let onPickWorkspace: () -> Void
    let onLaunchWorkspace: (String, String) -> Void
    let onToggleDockIcon: () -> Void
    let onRestart: () -> Void
    let onQuit: () -> Void

    @State private var tab: MenuBarPopoverTab = .monitor
    @State private var showsDockIcon: Bool = UIWindow.showsDockIcon

    private var totals: MonitorTotals? {
      model.monitorData?.totals
    }

    private var runningSessions: [MonitorSessionItem] {
      (model.monitorData?.sessions ?? []).filter { $0.status == "running" }
    }

    private var orderedWorkspaces: [String] {
      var list: [String] = []
      if let current = model.workspaces?.currentWorkspace, !current.isEmpty {
        list.append(current)
      }
      for ws in model.workspaces?.recentWorkspaces ?? [] where !list.contains(ws) {
        list.append(ws)
      }
      return Array(list.prefix(6))
    }

    private var proxyCountryCode: String? {
      if let cc = model.personaDetection?.countryCode, !cc.isEmpty {
        return cc.uppercased()
      }
      if let cc = model.activeProfileIdentity?.boundCountryCode, !cc.isEmpty {
        return cc.uppercased()
      }
      return nil
    }

    var body: some View {
      VStack(spacing: 0) {
        headerBar
          .padding(.horizontal, 14)
          .padding(.top, 12)
          .padding(.bottom, 10)

        if model.shouldShowUpdateBanner {
          popoverUpdateStrip
            .padding(.horizontal, 14)
            .padding(.bottom, 8)
        }

        tabPicker
          .padding(.horizontal, 14)
          .padding(.bottom, 10)

        ScrollView(.vertical, showsIndicators: false) {
          VStack(spacing: 10) {
            switch tab {
            case .monitor:
              monitorTabContent
            case .workspaces:
              workspacesTabContent
            case .network:
              networkTabContent
            }
          }
          .padding(.horizontal, 14)
          .padding(.bottom, 12)
        }
        .frame(maxHeight: 370)

        Divider()

        footerBar
          .padding(.horizontal, 14)
          .padding(.vertical, 9)
      }
      .frame(width: 344)
      .background(NativePalette.canvas)
      .onAppear {
        showsDockIcon = UIWindow.showsDockIcon
        model.refreshMonitor()
        model.workspaces = model.service.listWorkspaces()
        model.proxyStatus = model.service.getProxyStatus()
      }
    }

    // MARK: - Header

    @ViewBuilder
    private var popoverUpdateStrip: some View {
      HStack(spacing: 8) {
        if model.isInstallingUpdate {
          ProgressView()
            .controlSize(.mini)
          Text(model.updateStageLabel())
            .font(.caption2.weight(.medium))
            .foregroundStyle(NativePalette.textPrimary)
            .lineLimit(1)
          Spacer()
        } else if let update = model.availableUpdate {
          Image(systemName: "arrow.down.circle.fill")
            .font(.system(size: 12))
            .foregroundStyle(NativePalette.accent)
          Text(model.L("新版本 \(update.displayVersion)", "Update \(update.displayVersion)"))
            .font(.caption.weight(.medium))
            .foregroundStyle(NativePalette.textPrimary)
            .lineLimit(1)
            .truncationMode(.middle)
          Spacer(minLength: 4)
          Button(model.L("更新", "Update")) {
            Task { await model.installAvailableUpdate() }
          }
          .buttonStyle(NativePrimaryButtonStyle())
          .controlSize(.small)
        }
      }
      .padding(.horizontal, 10)
      .padding(.vertical, 6)
      .background(NativePalette.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
      .overlay(
        RoundedRectangle(cornerRadius: 7, style: .continuous)
          .strokeBorder(NativePalette.accent.opacity(0.24), lineWidth: 1)
      )
    }

    private var headerBar: some View {
      HStack(spacing: 8) {
        Text("ac")
          .font(.system(size: 10, weight: .bold, design: .monospaced))
          .foregroundStyle(.white)
          .frame(width: 21, height: 21)
          .background(
            RoundedRectangle(cornerRadius: 5.5, style: .continuous)
              .fill(Color(red: 0.13, green: 0.13, blue: 0.15))
          )

        Text("agentc")
          .font(.system(size: 14, weight: .semibold))
          .foregroundStyle(NativePalette.textPrimary)

        if let running = totals?.runningSessions, running > 0 {
          HStack(spacing: 4) {
            Circle()
              .fill(NativePalette.success)
              .frame(width: 6, height: 6)
            Text("\(running) VM")
              .font(.caption2.monospacedDigit().weight(.semibold))
              .foregroundStyle(NativePalette.success)
          }
          .padding(.horizontal, 6)
          .padding(.vertical, 2)
          .background(NativePalette.success.opacity(0.12), in: Capsule())
        }

        if let cc = proxyCountryCode {
          Text(cc)
            .font(.caption2.monospaced().weight(.semibold))
            .foregroundStyle(NativePalette.accent)
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(NativePalette.accent.opacity(0.12), in: Capsule())
        }

        Spacer()

        Button {
          model.refreshMonitor()
          Task { await model.refreshAll(showFeedback: false) }
        } label: {
          Image(systemName: "arrow.clockwise")
            .font(.system(size: 12.5, weight: .medium))
            .foregroundStyle(NativePalette.textSecondary)
            .frame(width: 26, height: 26)
            .background(NativePalette.surfaceSubtle, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(model.L("刷新监控数据", "Refresh monitor data"))

        Button {
          onOpenMainWindow(nil)
        } label: {
          Image(systemName: "arrow.up.forward.square")
            .font(.system(size: 12.5, weight: .medium))
            .foregroundStyle(NativePalette.textSecondary)
            .frame(width: 26, height: 26)
            .background(NativePalette.surfaceSubtle, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(model.L("打开主窗口", "Open main window"))

        Button {
          onOpenMainWindow(.projectSettings)
        } label: {
          Image(systemName: "gearshape")
            .font(.system(size: 12.5, weight: .medium))
            .foregroundStyle(NativePalette.textSecondary)
            .frame(width: 26, height: 26)
            .background(NativePalette.surfaceSubtle, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(model.L("项目设置", "Project settings"))
      }
    }

    // MARK: - Segmented Tabs

    private var tabPicker: some View {
      HStack(spacing: 4) {
        tabButton(
          .monitor,
          title: model.L("监控", "Monitor"),
          badge: (totals?.runningSessions ?? 0) > 0 ? "\(totals!.runningSessions)" : nil
        )
        tabButton(
          .workspaces,
          title: model.L("工作区", "Workspaces"),
          badge: orderedWorkspaces.isEmpty ? nil : "\(orderedWorkspaces.count)"
        )
        tabButton(
          .network,
          title: model.L("网络", "Network"),
          badge: nil
        )
      }
      .padding(3)
      .background(NativePalette.surfaceSubtle, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    private func tabButton(_ target: MenuBarPopoverTab, title: String, badge: String?) -> some View {
      let selected = tab == target
      return Button {
        withAnimation(.snappy(duration: 0.16)) {
          tab = target
        }
      } label: {
        HStack(spacing: 4) {
          Text(title)
            .font(.system(size: 12, weight: selected ? .semibold : .medium))
            .foregroundStyle(selected ? NativePalette.textPrimary : NativePalette.textSecondary)
          if let badge {
            Text(badge)
              .font(.system(size: 10.5, weight: .medium, design: .rounded).monospacedDigit())
              .foregroundStyle(selected ? NativePalette.textSecondary : NativePalette.textTertiary)
          }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 5)
        .background(
          selected ? NativePalette.surface : Color.clear,
          in: RoundedRectangle(cornerRadius: 6.5, style: .continuous)
        )
        .shadow(color: selected ? .black.opacity(0.06) : .clear, radius: 1.5, y: 0.5)
      }
      .buttonStyle(.plain)
    }

    // MARK: - Monitor Tab

    @ViewBuilder
    private var monitorTabContent: some View {
      let t = totals
      // 2x2 KPI Grid
      LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
        kpiCard(
          title: model.L("运行中沙箱", "Running VMs"),
          value: "\(t?.runningSessions ?? 0)",
          subtitle: model.L("24h 共 \(t?.totalSessions ?? 0) 次会话", "\(t?.totalSessions ?? 0) sessions (24h)"),
          accent: (t?.runningSessions ?? 0) > 0 ? NativePalette.success : NativePalette.textPrimary
        )
        kpiCard(
          title: model.L("24h Token 用量", "24h Tokens"),
          value: formatTokens(t?.totalTokens ?? 0),
          subtitle: formatCost(t?.estimatedCostUSD ?? 0),
          accent: NativePalette.textPrimary
        )
        kpiCard(
          title: model.L("工具 / 网络", "Tools / Net"),
          value: "\(t?.toolCalls ?? 0)",
          subtitle: model.L("网络 \(t?.networkRequests ?? 0) 次请求", "\(t?.networkRequests ?? 0) net reqs"),
          accent: NativePalette.textPrimary
        )
        let errCount = t?.errorCount ?? 0
        let cachePct = Int(((model.monitorData?.modelHealth.cacheHitRatio ?? 0) * 100).rounded())
        kpiCard(
          title: model.L("异常 / 缓存命中", "Errors / Cache"),
          value: "\(errCount)",
          subtitle: model.L("缓存命中 \(cachePct)%", "Cache hit \(cachePct)%"),
          accent: errCount > 0 ? NativePalette.danger : NativePalette.success
        )
      }

      // Running VMs list
      popoverCard {
        if runningSessions.isEmpty {
          HStack(spacing: 8) {
            Image(systemName: "moon.zzz")
              .font(.caption)
              .foregroundStyle(NativePalette.textTertiary)
            Text(model.L("当前没有运行中的沙箱", "No running sandboxes"))
              .font(.caption)
              .foregroundStyle(NativePalette.textSecondary)
            Spacer()
          }
          .padding(.horizontal, 12)
          .padding(.vertical, 10)
        } else {
          VStack(spacing: 0) {
            ForEach(Array(runningSessions.prefix(4).enumerated()), id: \.element.sessionId) { idx, session in
              if idx > 0 { Divider().padding(.leading, 12) }
              let agentDesc = KnownAgentDescriptor.descriptor(for: session.primaryAgent)
              HStack(spacing: 8) {
                Circle()
                  .fill(NativePalette.success)
                  .frame(width: 7, height: 7)
                VStack(alignment: .leading, spacing: 1) {
                  Text(session.workspaceName)
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                  Text("\(agentDesc.name) · \(formatDuration(session.durationSeconds))")
                    .font(.caption2)
                    .foregroundStyle(NativePalette.textSecondary)
                }
                Spacer(minLength: 4)
                Button {
                  model.stopSession(sessionId: session.sessionId)
                } label: {
                  Image(systemName: "stop.circle.fill")
                    .font(.system(size: 15))
                    .foregroundStyle(NativePalette.danger.opacity(0.85))
                }
                .buttonStyle(.plain)
                .help(model.L("停止此沙箱", "Stop sandbox"))
              }
              .padding(.horizontal, 12)
              .padding(.vertical, 8)
            }
          }
        }
      }

      // Errors or Top Models
      if let errors = model.monitorData?.errors, !errors.isEmpty {
        popoverCard {
          VStack(spacing: 0) {
            ForEach(Array(errors.prefix(3).enumerated()), id: \.offset) { idx, err in
              if idx > 0 { Divider().padding(.leading, 12) }
              HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                  .font(.caption)
                  .foregroundStyle(NativePalette.danger)
                VStack(alignment: .leading, spacing: 1) {
                  Text(err.title)
                    .font(.caption.weight(.medium))
                    .lineLimit(1)
                  if let detail = err.detail, !detail.isEmpty {
                    Text(detail)
                      .font(.caption2)
                      .foregroundStyle(NativePalette.textSecondary)
                      .lineLimit(1)
                  }
                }
                Spacer()
              }
              .padding(.horizontal, 12)
              .padding(.vertical, 7)
            }
          }
        }
      } else if let models = model.monitorData?.modelHealth.models, !models.isEmpty {
        popoverCard {
          VStack(spacing: 0) {
            ForEach(Array(models.prefix(3).enumerated()), id: \.offset) { idx, item in
              if idx > 0 { Divider().padding(.leading, 12) }
              HStack(spacing: 8) {
                Image(systemName: "cpu")
                  .font(.caption)
                  .foregroundStyle(NativePalette.textTertiary)
                Text(item.name)
                  .font(.caption.monospaced())
                  .lineLimit(1)
                  .truncationMode(.middle)
                Spacer()
                Text("\(item.count)")
                  .font(.caption.monospacedDigit())
                  .foregroundStyle(NativePalette.textSecondary)
              }
              .padding(.horizontal, 12)
              .padding(.vertical, 7)
            }
          }
        }
      }

      // Open full monitor shortcut
      Button {
        onOpenMainWindow(.monitor)
      } label: {
        HStack {
          Text(model.L("查看完整运行监控", "Open Full Activity Monitor"))
            .font(.caption.weight(.medium))
            .foregroundStyle(NativePalette.accent)
          Spacer()
          Image(systemName: "chevron.right")
            .font(.caption2.weight(.semibold))
            .foregroundStyle(NativePalette.accent)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(NativePalette.surface, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(
          RoundedRectangle(cornerRadius: 9, style: .continuous)
            .strokeBorder(NativePalette.border, lineWidth: 0.5)
        )
      }
      .buttonStyle(.plain)
    }

    // MARK: - Workspaces Tab

    @ViewBuilder
    private var workspacesTabContent: some View {
      popoverCard {
        VStack(spacing: 0) {
          if orderedWorkspaces.isEmpty {
            HStack {
              Text(model.L("暂无工作区", "No workspaces yet"))
                .font(.caption)
                .foregroundStyle(NativePalette.textSecondary)
              Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
          } else {
            ForEach(Array(orderedWorkspaces.enumerated()), id: \.element) { idx, wsPath in
              if idx > 0 { Divider().padding(.leading, 12) }
              let name = URL(fileURLWithPath: wsPath).lastPathComponent
              let isRunning = model.runningWorkspaceSet.contains(
                URL(fileURLWithPath: wsPath).standardizedFileURL.path)
              HStack(spacing: 8) {
                ZStack(alignment: .bottomTrailing) {
                  Image(systemName: "folder.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(isRunning ? NativePalette.success : NativePalette.accent)
                    .frame(width: 22, height: 22)
                  if isRunning {
                    Circle()
                      .fill(NativePalette.success)
                      .frame(width: 6, height: 6)
                  }
                }

                VStack(alignment: .leading, spacing: 1) {
                  Text(name)
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                  Text(abbreviatedPath(wsPath))
                    .font(.caption2.monospaced())
                    .foregroundStyle(NativePalette.textTertiary)
                    .lineLimit(1)
                    .truncationMode(.head)
                }

                Spacer(minLength: 4)

                Button {
                  onLaunchWorkspace(wsPath, "run")
                } label: {
                  Image(systemName: "play.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(NativePalette.accent)
                    .frame(width: 24, height: 24)
                    .background(NativePalette.accent.opacity(0.1), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .buttonStyle(.plain)
                .help(model.L("启动默认 Agent", "Launch default agent"))

                Button {
                  onLaunchWorkspace(wsPath, "sh")
                } label: {
                  Image(systemName: "terminal")
                    .font(.system(size: 11))
                    .foregroundStyle(NativePalette.textSecondary)
                    .frame(width: 24, height: 24)
                    .background(NativePalette.surfaceSubtle, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .buttonStyle(.plain)
                .help(model.L("进入 Shell", "Open shell"))
              }
              .padding(.horizontal, 12)
              .padding(.vertical, 8)
            }
          }

          Divider()

          Button {
            onPickWorkspace()
          } label: {
            HStack(spacing: 8) {
              Image(systemName: "folder.badge.plus")
                .font(.caption)
                .foregroundStyle(NativePalette.accent)
              Text(model.L("选择其他目录…", "Choose Another Folder…"))
                .font(.caption.weight(.medium))
                .foregroundStyle(NativePalette.accent)
              Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
          }
          .buttonStyle(.plain)
        }
      }
    }

    // MARK: - Network Tab

    @ViewBuilder
    private var networkTabContent: some View {
      popoverCard {
        VStack(spacing: 0) {
          let proxyOn = model.proxyStatus?.enabled == true
          HStack(spacing: 10) {
            Circle()
              .fill(proxyOn ? NativePalette.success : NativePalette.textTertiary)
              .frame(width: 8, height: 8)
            VStack(alignment: .leading, spacing: 2) {
              Text(proxyOn ? model.L("全局网络代理已开启", "Global Proxy Enabled") : model.L("全局网络代理未开启", "Global Proxy Disabled"))
                .font(.callout.weight(.medium))
              if proxyOn, let node = model.proxyStatus?.selectedNode, !node.isEmpty {
                let landing = model.proxyStatus?.landingProxy ?? ""
                Text(landing.isEmpty ? node : "\(node) → \(landing)")
                  .font(.caption2)
                  .foregroundStyle(NativePalette.textSecondary)
                  .lineLimit(1)
              }
            }
            Spacer()
            if let cc = proxyCountryCode {
              NativeBadge(text: cc, color: NativePalette.accent)
            }
          }
          .padding(.horizontal, 12)
          .padding(.vertical, 10)

          if let domains = model.monitorData?.domains, !domains.isEmpty {
            Divider()
            ForEach(Array(domains.prefix(5).enumerated()), id: \.offset) { idx, d in
              if idx > 0 { Divider().padding(.leading, 12) }
              HStack(spacing: 8) {
                Text(d.host)
                  .font(.caption.monospaced())
                  .lineLimit(1)
                  .truncationMode(.middle)
                Spacer()
                Text("\(d.count)")
                  .font(.caption2.monospacedDigit())
                  .foregroundStyle(NativePalette.textSecondary)
              }
              .padding(.horizontal, 12)
              .padding(.vertical, 7)
            }
          }
        }
      }

      Button {
        onOpenMainWindow(.proxy)
      } label: {
        HStack {
          Text(model.L("管理网络代理与节点", "Manage Network Proxy"))
            .font(.caption.weight(.medium))
            .foregroundStyle(NativePalette.accent)
          Spacer()
          Image(systemName: "chevron.right")
            .font(.caption2.weight(.semibold))
            .foregroundStyle(NativePalette.accent)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(NativePalette.surface, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(
          RoundedRectangle(cornerRadius: 9, style: .continuous)
            .strokeBorder(NativePalette.border, lineWidth: 0.5)
        )
      }
      .buttonStyle(.plain)
    }

    // MARK: - Footer

    private var footerBar: some View {
      HStack(spacing: 12) {
        Button {
          onToggleDockIcon()
          showsDockIcon = UIWindow.showsDockIcon
        } label: {
          HStack(spacing: 4) {
            Image(systemName: showsDockIcon ? "dock.rectangle" : "menubar.dock.rectangle")
              .font(.caption)
            Text(showsDockIcon ? model.L("隐藏程序坞图标", "Hide Dock Icon") : model.L("显示程序坞图标", "Show Dock Icon"))
              .font(.caption)
          }
          .foregroundStyle(NativePalette.textSecondary)
        }
        .buttonStyle(.plain)

        Spacer()

        Button {
          onRestart()
        } label: {
          HStack(spacing: 3) {
            Image(systemName: "arrow.triangle.2.circlepath")
              .font(.caption2)
            Text(model.L("重启", "Restart"))
              .font(.caption.weight(.medium))
          }
          .foregroundStyle(NativePalette.textSecondary)
        }
        .buttonStyle(.plain)
        .help(model.L("重新启动 agentc", "Restart agentc"))

        Button {
          onQuit()
        } label: {
          Text(model.L("退出", "Quit"))
            .font(.caption.weight(.medium))
            .foregroundStyle(NativePalette.textSecondary)
        }
        .buttonStyle(.plain)
      }
    }

    // MARK: - Helpers

    private func kpiCard(title: String, value: String, subtitle: String, accent: Color) -> some View {
      VStack(alignment: .leading, spacing: 3) {
        Text(title)
          .font(.caption2)
          .foregroundStyle(NativePalette.textSecondary)
          .lineLimit(1)
        Text(value)
          .font(.system(size: 18, weight: .semibold, design: .rounded).monospacedDigit())
          .foregroundStyle(accent)
          .lineLimit(1)
        Text(subtitle)
          .font(.caption2)
          .foregroundStyle(NativePalette.textTertiary)
          .lineLimit(1)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.horizontal, 11)
      .padding(.vertical, 9)
      .background(NativePalette.surface, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
      .overlay(
        RoundedRectangle(cornerRadius: 9, style: .continuous)
          .strokeBorder(NativePalette.border, lineWidth: 0.5)
      )
    }

    private func popoverCard<Content: View>(@ViewBuilder content: () -> Content) -> some View {
      content()
        .frame(maxWidth: .infinity)
        .background(NativePalette.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
          RoundedRectangle(cornerRadius: 10, style: .continuous)
            .strokeBorder(NativePalette.border, lineWidth: 0.5)
        )
    }

    private func formatTokens(_ count: Int) -> String {
      if count >= 1_000_000 {
        return String(format: "%.1fM", Double(count) / 1_000_000)
      }
      if count >= 1_000 {
        return String(format: "%.1fK", Double(count) / 1_000)
      }
      return "\(count)"
    }

    private func formatCost(_ usd: Double) -> String {
      if usd <= 0 { return "$0.00" }
      if usd < 0.01 { return "<$0.01" }
      return String(format: "$%.2f", usd)
    }

    private func formatDuration(_ seconds: Int) -> String {
      if seconds < 60 { return "\(seconds)s" }
      let mins = seconds / 60
      if mins < 60 { return "\(mins)m" }
      let hours = mins / 60
      let rem = mins % 60
      return rem == 0 ? "\(hours)h" : "\(hours)h \(rem)m"
    }

    private func abbreviatedPath(_ path: String) -> String {
      let home = FileManager.default.homeDirectoryForCurrentUser.path
      if path.hasPrefix(home) {
        return "~" + path.dropFirst(home.count)
      }
      return path
    }
  }
#endif
