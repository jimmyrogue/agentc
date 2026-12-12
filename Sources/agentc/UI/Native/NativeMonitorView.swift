#if os(macOS) && canImport(SwiftUI) && canImport(AppKit)
  import SwiftUI

  struct NativeMonitorView: View {
    @Bindable var model: NativeAppModel

    var body: some View {
      NavigationSplitView {
        VStack(spacing: 0) {
          List(selection: Binding(
            get: { Optional(model.monitorSection) },
            set: { if let val = $0 { model.monitorSection = val } }
          )) {
            Section(model.L("筛选范围", "Filter")) {
              Picker(model.L("工作区", "Workspace"), selection: $model.monitorWorkspaceFilter) {
                Text(model.L("全部工作区", "All Workspaces")).tag("")
                ForEach(model.workspaces?.workspaces ?? [], id: \.path) { ws in
                  Text(ws.name).tag(ws.path)
                }
              }
              .labelsHidden()
              .controlSize(.small)
              .onChange(of: model.monitorWorkspaceFilter) { _, _ in model.refreshMonitor() }

              Picker("", selection: $model.monitorWindow) {
                Text(model.L("24h", "24h")).tag("24h")
                Text(model.L("7 天", "7d")).tag("7d")
                Text(model.L("全部", "All")).tag("all")
              }
              .pickerStyle(.segmented)
              .labelsHidden()
              .controlSize(.small)
              .onChange(of: model.monitorWindow) { _, _ in model.refreshMonitor() }
            }

            Section(model.L("监控视图", "Views")) {
              HStack {
                Label(model.L("总览", "Overview"), systemImage: "square.grid.2x2")
                Spacer()
                if (model.monitorData?.totals.runningSessions ?? 0) > 0 {
                  Circle().fill(.green).frame(width: 7, height: 7)
                }
              }
              .tag(NativeMonitorSection.overview)

              HStack {
                Label(model.L("网络与 MCP", "Network & MCP"), systemImage: "network")
                Spacer()
                let netCount = model.monitorData?.domains.count ?? 0
                if netCount > 0 {
                  Text("\(netCount)")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                }
              }
              .tag(NativeMonitorSection.network)

              HStack {
                Label(model.L("报错", "Errors"), systemImage: "exclamationmark.triangle")
                Spacer()
                let errCount = model.monitorData?.totals.errorCount ?? 0
                if errCount > 0 {
                  Text("\(errCount)")
                    .font(.caption2.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.red)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(Color.red.opacity(0.12), in: Capsule())
                }
              }
              .tag(NativeMonitorSection.errors)

              HStack {
                Label(model.L("事件流", "Events"), systemImage: "list.bullet.rectangle")
                Spacer()
                let evtCount = model.monitorData?.events.count ?? 0
                if evtCount > 0 {
                  Text("\(evtCount)")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                }
              }
              .tag(NativeMonitorSection.events)
            }
          }
          .listStyle(.sidebar)

          Divider()

          VStack(spacing: 6) {
            Button {
              if let dir = model.monitorData?.telemetryDir {
                model.revealPath(dir)
              }
            } label: {
              Label(model.L("打开日志目录", "Open Logs Folder"), systemImage: "folder")
                .frame(maxWidth: .infinity)
            }
            .controlSize(.small)

            Button(role: .destructive) {
              model.clearMonitorLogs()
            } label: {
              Label(model.L("清空统计日志", "Clear Logs"), systemImage: "trash")
                .frame(maxWidth: .infinity)
            }
            .controlSize(.small)
          }
          .padding(10)
        }
        .navigationSplitViewColumnWidth(min: 185, ideal: 205, max: 240)
      } detail: {
        ScrollView {
          VStack(alignment: .leading, spacing: 14) {
            MonitorHeaderBar(model: model)

            if let data = model.monitorData {
              switch model.monitorSection {
              case .overview:
                MonitorOverviewPane(model: model, data: data)
              case .network:
                MonitorNetworkPane(model: model, data: data)
              case .errors:
                MonitorErrorsPane(model: model, data: data)
              case .events:
                MonitorEventsPane(model: model, data: data)
              }
            } else {
              ProgressView()
                .frame(maxWidth: .infinity, minHeight: 160)
            }
          }
          .padding(20)
          .frame(maxWidth: 760)
          .frame(maxWidth: .infinity)
        }
        .background(Color(nsColor: .windowBackgroundColor))
      }
      .navigationSplitViewStyle(.balanced)
      .onAppear {
        model.refreshMonitor()
      }
    }
  }

  private struct MonitorHeaderBar: View {
    @Bindable var model: NativeAppModel

    var body: some View {
      VStack(alignment: .leading, spacing: 3) {
        HStack(spacing: 8) {
          Text(sectionTitle)
            .font(.title3.weight(.semibold))
          Text("\(wsLabel) · \(windowLabel)")
            .font(.caption2.weight(.medium))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
            .background(.quaternary, in: Capsule())
        }
        Text(sectionDesc)
          .font(.caption)
          .foregroundStyle(.secondary)
      }
    }

    private var wsLabel: String {
      model.monitorWorkspaceFilter.isEmpty
        ? model.L("全部工作区", "All Workspaces")
        : URL(fileURLWithPath: model.monitorWorkspaceFilter).lastPathComponent
    }

    private var windowLabel: String {
      switch model.monitorWindow {
      case "7d": return model.L("7 天", "7d")
      case "all": return model.L("全部", "All")
      default: return model.L("24 小时", "24h")
      }
    }

    private var sectionTitle: String {
      switch model.monitorSection {
      case .overview: return model.L("运行总览", "Overview")
      case .network: return model.L("网络与 MCP", "Network & MCP")
      case .errors: return model.L("报错记录", "Errors")
      case .events: return model.L("实时事件流", "Event Stream")
      }
    }

    private var sectionDesc: String {
      switch model.monitorSection {
      case .overview: return model.L("虚拟机活跃会话、Token 估算与 Skill / MCP 调用概览，点击行可展开详情。", "Active VM sessions, token estimates, and Skill / MCP usage.")
      case .network: return model.L("虚拟机外联域名、实际代理出口链路与 MCP 工具调用，按最新时间排序。", "Outbound domains, proxy exit routes, and MCP tool calls.")
      case .errors: return model.L("虚拟机、代理网络、MCP 与 Agent 工具执行产生的全部报错。", "All recorded errors across VM, network, MCP, and agent tools.")
      case .events: return model.L("按时间倒序汇总的实时活动事件流，可按分类筛选并复制原始调试信息。", "Chronological event stream filterable by category.")
      }
    }
  }

  // MARK: - Overview

  private struct MonitorOverviewPane: View {
    @Bindable var model: NativeAppModel
    let data: MonitorResponse

    var body: some View {
      VStack(alignment: .leading, spacing: 14) {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 4), spacing: 10) {
          KPICard(
            title: model.L("运行中 VM", "Active VMs"),
            value: "\(data.totals.runningSessions)",
            sub: model.L("\(data.totals.totalSessions) 会话", "\(data.totals.totalSessions) sessions"),
            accent: data.totals.runningSessions > 0 ? .green : .primary
          )
          KPICard(
            title: model.L("Token · 估算", "Tokens · Est."),
            value: compactNumber(data.totals.totalTokens),
            sub: String(format: "$%.2f", data.totals.estimatedCostUSD),
            accent: .primary
          )
          KPICard(
            title: "Skill · MCP",
            value: "\(data.totals.skillCalls + data.totals.mcpCalls)",
            sub: model.L("\(data.totals.toolCalls) 工具调用", "\(data.totals.toolCalls) tools"),
            accent: .primary
          )
          KPICard(
            title: model.L("报错 · 外联", "Errors · Net"),
            value: "\(data.totals.errorCount)",
            sub: model.L("\(data.totals.networkRequests) 请求", "\(data.totals.networkRequests) reqs"),
            accent: data.totals.errorCount > 0 ? .red : .primary
          )
        }

        MonitorCardSection(title: model.L("虚拟机会话", "VM Sessions"), isEmpty: data.sessions.isEmpty, emptyText: model.L("暂无虚拟机运行记录", "No VM sessions yet")) {
          ForEach(Array(data.sessions.prefix(12).enumerated()), id: \.element.sessionId) { idx, s in
            if idx > 0 { Divider() }
            DebugExpandableRow(
              copyAction: {
                let txt = "session=\(s.sessionId)\nworkspace=\(s.workspacePath)\nagent=\(s.primaryAgent)\nimage=\(s.image)\nstatus=\(s.status)\nerror=\(s.errorMessage ?? "-")"
                model.copyText(txt, toastMessage: model.L("已复制会话详情", "Copied session detail"))
              },
              copyLabel: model.L("复制", "Copy"),
              fields: [
                ("Session", s.sessionId),
                ("Workspace", s.workspacePath),
                ("Agent", "\(s.primaryAgent) (\(s.mode))"),
                ("Profile", s.profile),
                ("Image", s.image),
                ("Runtime", s.runtime),
                ("Started", formatAbsISO(s.startedAt)),
                ("Ended", s.endedAt.map(formatAbsISO) ?? "running"),
                ("Exit", s.exitCode.map(String.init) ?? "-"),
                ("Error", s.errorMessage ?? ""),
              ]
            ) {
              HStack {
                VStack(alignment: .leading, spacing: 2) {
                  HStack(spacing: 6) {
                    Text("\(s.workspaceName) · \(s.primaryAgent)")
                      .font(.callout.weight(.medium))
                    StatusPillBadge(
                      text: s.status == "running" ? model.L("运行中", "Running") : (s.status == "error" ? model.L("异常", "Error") : model.L("已退出", "Exited")),
                      color: s.status == "running" ? .green : (s.status == "error" ? .red : .secondary)
                    )
                  }
                  Text("\(s.errorMessage ?? s.image) · \(s.runtime)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                }
                Spacer()
                Text(formatDuration(s.durationSeconds))
                  .font(.caption.monospacedDigit())
                  .foregroundStyle(.secondary)
              }
            }
          }
        }

        MonitorCardSection(title: model.L("Skill 使用", "Skills Used"), isEmpty: data.skills.isEmpty, emptyText: model.L("暂无 Skill 调用记录", "No Skill invocations")) {
          ForEach(Array(data.skills.prefix(12).enumerated()), id: \.element.name) { idx, sk in
            if idx > 0 { Divider() }
            HStack {
              Text(sk.name).font(.callout.monospaced())
              if let sub = sk.subtitle {
                StatusPillBadge(text: sub, color: .secondary)
              }
              Spacer()
              StatusPillBadge(text: "\(sk.count)×", color: .accentColor)
              Text(formatRelISO(sk.lastUsedAt))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 42, alignment: .trailing)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
          }
        }
      }
    }
  }

  // MARK: - Network & MCP

  private struct MonitorNetworkPane: View {
    @Bindable var model: NativeAppModel
    let data: MonitorResponse

    var body: some View {
      VStack(alignment: .leading, spacing: 14) {
        MonitorCardSection(
          title: model.L("外联域名与连接（最新优先）", "Outbound Domains & Connections (Latest First)"),
          isEmpty: data.domains.isEmpty,
          emptyText: model.L("暂无外联记录（开启全局代理或 SOCKS5 后自动采集）", "No outbound network events yet")
        ) {
          ForEach(Array(data.domains.prefix(40).enumerated()), id: \.offset) { idx, dom in
            if idx > 0 { Divider() }
            let target = dom.host + ((dom.port != nil && dom.port != 53) ? ":\(dom.port!)" : "")
            DebugExpandableRow(
              copyAction: {
                let txt = "target=\(target)\nkind=\(dom.kind)\nroute=\(dom.route ?? "direct")\ncount=\(dom.count)\nlastSeen=\(formatAbsISO(dom.lastSeenAt))"
                model.copyText(txt, toastMessage: model.L("已复制连接详情", "Copied network detail"))
              },
              copyLabel: model.L("复制", "Copy"),
              fields: [
                ("Target", target),
                ("Type", dom.kind.uppercased()),
                ("Route", dom.route ?? "direct"),
                ("Hits", "\(dom.count)" + (dom.errorCount > 0 ? " (\(dom.errorCount) errors)" : "")),
                ("Last seen", formatAbsISO(dom.lastSeenAt)),
              ]
            ) {
              HStack {
                VStack(alignment: .leading, spacing: 2) {
                  HStack(spacing: 6) {
                    Text(target).font(.callout.monospaced())
                    StatusPillBadge(text: dom.kind.uppercased(), color: .secondary)
                    if dom.errorCount > 0 {
                      StatusPillBadge(text: "\(dom.errorCount) err", color: .red)
                    }
                  }
                  if let route = dom.route, !route.isEmpty {
                    Text("→ \(route)")
                      .font(.caption.monospaced())
                      .foregroundStyle(.secondary)
                      .lineLimit(1)
                  }
                }
                Spacer()
                StatusPillBadge(text: "\(dom.count)×", color: .secondary)
                Text(formatRelISO(dom.lastSeenAt))
                  .font(.caption.monospacedDigit())
                  .foregroundStyle(.secondary)
                  .frame(width: 42, alignment: .trailing)
              }
            }
          }
        }

        MonitorCardSection(
          title: model.L("MCP 工具调用", "MCP Tool Calls"),
          isEmpty: data.mcpTools.isEmpty,
          emptyText: model.L("暂无 MCP 调用记录", "No MCP calls yet")
        ) {
          ForEach(Array(data.mcpTools.prefix(30).enumerated()), id: \.element.name) { idx, m in
            if idx > 0 { Divider() }
            HStack {
              VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                  Text(m.name).font(.callout.monospaced())
                  if m.errorCount > 0 {
                    StatusPillBadge(text: "\(m.errorCount) err", color: .red)
                  }
                }
                if let sub = m.subtitle {
                  Text(sub).font(.caption).foregroundStyle(.secondary)
                }
              }
              Spacer()
              StatusPillBadge(text: "\(m.count)×", color: .secondary)
              Text(formatRelISO(m.lastUsedAt))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 42, alignment: .trailing)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
          }
        }
      }
    }
  }

  // MARK: - Errors

  private struct MonitorErrorsPane: View {
    @Bindable var model: NativeAppModel
    let data: MonitorResponse

    var body: some View {
      MonitorCardSection(
        title: model.L("报错列表", "Recorded Errors"),
        isEmpty: data.errors.isEmpty,
        emptyText: model.L("该时间段内无报错记录", "No errors in this window")
      ) {
        ForEach(Array(data.errors.enumerated()), id: \.offset) { idx, e in
          if idx > 0 { Divider() }
          DebugExpandableRow(
            copyAction: {
              let txt = "[\(formatAbsISO(e.timestamp))] [\(e.source)] \(e.title)\n\(e.detail ?? "")"
              model.copyText(txt, toastMessage: model.L("已复制报错详情", "Copied error detail"))
            },
            copyLabel: model.L("复制", "Copy"),
            fields: [
              ("Time", formatAbsISO(e.timestamp)),
              ("Source", e.source),
              ("Workspace", e.workspace ?? "-"),
              ("Title", e.title),
              ("Detail", e.detail ?? "-"),
            ]
          ) {
            HStack {
              VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                  StatusPillBadge(text: e.source, color: .red)
                  Text(e.title).font(.callout.weight(.medium))
                }
                Text((e.workspace.map { "[\($0)] " } ?? "") + (e.detail ?? ""))
                  .font(.caption)
                  .foregroundStyle(.secondary)
                  .lineLimit(1)
              }
              Spacer()
              Text(formatRelISO(e.timestamp))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            }
          }
        }
      }
    }
  }

  // MARK: - Events

  private struct MonitorEventsPane: View {
    @Bindable var model: NativeAppModel
    let data: MonitorResponse

    private var filterKinds: [(id: String, zh: String, en: String)] {
      [
        ("all", "全部", "All"),
        ("network", "网络", "Network"),
        ("dns", "DNS", "DNS"),
        ("mcp", "MCP", "MCP"),
        ("skill", "Skill", "Skill"),
        ("error", "报错", "Error"),
        ("session", "会话", "Session"),
      ]
    }

    private var filtered: [MonitorFeedItem] {
      data.events.filter { model.monitorEventKindFilter == "all" || $0.kind == model.monitorEventKindFilter }
    }

    var body: some View {
      VStack(alignment: .leading, spacing: 10) {
        HStack(spacing: 6) {
          ForEach(filterKinds, id: \.id) { item in
            let active = model.monitorEventKindFilter == item.id
            Button {
              model.monitorEventKindFilter = item.id
            } label: {
              Text(model.L(item.zh, item.en))
                .font(.caption.weight(.medium))
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(
                  RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(active ? Color.accentColor : Color.secondary.opacity(0.12))
                )
                .foregroundStyle(active ? Color.white : Color.primary)
            }
            .buttonStyle(.plain)
          }
        }

        MonitorCardSection(
          title: model.L("活动事件流", "Activity Stream"),
          isEmpty: filtered.isEmpty,
          emptyText: model.L("暂无活动事件", "No activity events yet")
        ) {
          ForEach(Array(filtered.enumerated()), id: \.offset) { idx, ev in
            if idx > 0 { Divider() }
            DebugExpandableRow(
              copyAction: {
                let txt = "[\(formatAbsISO(ev.timestamp))] [\(ev.kind)] \(ev.title)\n\(ev.detail ?? "")"
                model.copyText(txt, toastMessage: model.L("已复制事件详情", "Copied event detail"))
              },
              copyLabel: model.L("复制", "Copy"),
              fields: [
                ("Time", formatAbsISO(ev.timestamp)),
                ("Kind", "\(ev.kind) (\(ev.ok ? "ok" : "error"))"),
                ("Workspace", ev.workspace ?? "-"),
                ("Title", ev.title),
                ("Detail", ev.detail ?? "-"),
              ]
            ) {
              HStack {
                VStack(alignment: .leading, spacing: 2) {
                  HStack(spacing: 6) {
                    StatusPillBadge(
                      text: ev.kind,
                      color: !ev.ok ? .red : (ev.kind == "skill" ? .accentColor : (ev.kind == "session" ? .green : .secondary))
                    )
                    Text(ev.title).font(.callout.monospaced()).lineLimit(1)
                  }
                  if ev.detail != nil || ev.workspace != nil {
                    Text((ev.workspace.map { "[\($0)] " } ?? "") + (ev.detail ?? ""))
                      .font(.caption)
                      .foregroundStyle(.secondary)
                      .lineLimit(1)
                  }
                }
                Spacer()
                Text(formatRelISO(ev.timestamp))
                  .font(.caption.monospacedDigit())
                  .foregroundStyle(.secondary)
              }
            }
          }
        }
      }
    }
  }

  // MARK: - Reusable Native Monitor Components

  private struct KPICard: View {
    let title: String
    let value: String
    let sub: String
    let accent: Color

    var body: some View {
      VStack(alignment: .leading, spacing: 4) {
        Text(title)
          .font(.caption)
          .foregroundStyle(.secondary)
          .lineLimit(1)
        Text(value)
          .font(.title3.weight(.semibold).monospacedDigit())
          .foregroundStyle(accent)
          .lineLimit(1)
        Text(sub)
          .font(.caption2.monospaced())
          .foregroundStyle(.secondary)
          .lineLimit(1)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(11)
      .background(.background, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
      .overlay(
        RoundedRectangle(cornerRadius: 10, style: .continuous)
          .strokeBorder(.separator.opacity(0.6), lineWidth: 0.75)
      )
    }
  }

  private struct StatusPillBadge: View {
    let text: String
    let color: Color

    var body: some View {
      Text(text)
        .font(.caption2.weight(.medium))
        .foregroundStyle(color)
        .padding(.horizontal, 6)
        .padding(.vertical, 1.5)
        .background(color.opacity(0.12), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
    }
  }

  private struct MonitorCardSection<Content: View>: View {
    let title: String
    let isEmpty: Bool
    let emptyText: String
    @ViewBuilder let content: () -> Content

    var body: some View {
      VStack(alignment: .leading, spacing: 6) {
        Text(title)
          .font(.caption.weight(.semibold))
          .foregroundStyle(.secondary)
          .padding(.horizontal, 2)

        VStack(spacing: 0) {
          if isEmpty {
            Text(emptyText)
              .font(.callout)
              .foregroundStyle(.secondary)
              .frame(maxWidth: .infinity)
              .padding(.vertical, 24)
          } else {
            content()
          }
        }
        .background(.background, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
          RoundedRectangle(cornerRadius: 10, style: .continuous)
            .strokeBorder(.separator.opacity(0.6), lineWidth: 0.75)
        )
      }
    }
  }

  private struct DebugExpandableRow<LabelContent: View>: View {
    let copyAction: () -> Void
    let copyLabel: String
    let fields: [(String, String)]
    @ViewBuilder let label: () -> LabelContent
    @State private var expanded = false

    var body: some View {
      VStack(spacing: 0) {
        Button {
          withAnimation(.easeInOut(duration: 0.16)) {
            expanded.toggle()
          }
        } label: {
          label()
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)

        if expanded {
          VStack(alignment: .leading, spacing: 6) {
            HStack {
              Text("Debug Detail")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
              Spacer()
              Button(copyLabel, action: copyAction)
                .controlSize(.mini)
            }
            Grid(alignment: .topLeading, horizontalSpacing: 10, verticalSpacing: 4) {
              ForEach(Array(fields.filter { !$0.1.isEmpty }.enumerated()), id: \.offset) { _, pair in
                GridRow {
                  Text(pair.0)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                  Text(pair.1)
                    .font(.caption.monospaced())
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
              }
            }
          }
          .padding(.horizontal, 12)
          .padding(.vertical, 9)
          .background(.quaternary.opacity(0.35))
        }
      }
    }
  }

  // MARK: - Formatters

  private func compactNumber(_ n: Int) -> String {
    if n >= 1_000_000 { return String(format: "%.1fM", Double(n) / 1_000_000) }
    if n >= 1_000 { return String(format: "%.1fk", Double(n) / 1_000) }
    return "\(n)"
  }

  private func formatDuration(_ secs: Int) -> String {
    if secs < 60 { return "\(secs)s" }
    if secs < 3600 { return "\(secs / 60)m" }
    return "\(secs / 3600)h\((secs % 3600) / 60)m"
  }

  private func parseISODate(_ iso: String?) -> Date? {
    guard let iso, !iso.isEmpty else { return nil }
    let f1 = ISO8601DateFormatter()
    f1.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    if let d = f1.date(from: iso) { return d }
    let f2 = ISO8601DateFormatter()
    f2.formatOptions = [.withInternetDateTime]
    return f2.date(from: iso)
  }

  private func formatRelISO(_ iso: String?) -> String {
    guard let d = parseISODate(iso) else { return "-" }
    let diff = max(0, Int(Date().timeIntervalSince(d)))
    if diff < 60 { return "\(diff)s" }
    if diff < 3600 { return "\(diff / 60)m" }
    if diff < 86400 { return "\(diff / 3600)h" }
    return "\(diff / 86400)d"
  }

  private func formatAbsISO(_ iso: String?) -> String {
    guard let d = parseISODate(iso) else { return iso ?? "-" }
    let df = DateFormatter()
    df.dateFormat = "yyyy-MM-dd HH:mm:ss"
    return df.string(from: d)
  }
#endif
