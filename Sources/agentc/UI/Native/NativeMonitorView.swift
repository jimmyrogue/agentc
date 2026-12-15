#if os(macOS) && canImport(SwiftUI) && canImport(AppKit)
  import SwiftUI

  struct NativeMonitorView: View {
    @Bindable var model: NativeAppModel

    var body: some View {
      NativePageScaffold(
        title: model.L("运行监控", "Monitor"),
        scopeBadge: "\(wsLabel) · \(windowLabel)",
        scopeIsGlobal: false
      ) {
        HStack(spacing: 8) {
          Button {
            Task { await model.exportMonitorAudit() }
          } label: {
            Label(model.L("导出", "Export"), systemImage: "square.and.arrow.up")
          }
          .buttonStyle(NativeSecondaryButtonStyle())

          Button {
            if let dir = model.monitorData?.telemetryDir {
              model.revealPath(dir)
            }
          } label: {
            Label(model.L("日志目录", "Logs"), systemImage: "folder")
          }
          .buttonStyle(NativeSecondaryButtonStyle())

          Button(role: .destructive) {
            model.clearMonitorLogs()
          } label: {
            Label(model.L("清空", "Clear"), systemImage: "trash")
          }
          .buttonStyle(NativeDestructiveButtonStyle())
        }
      } content: {
        // Unified Filter & Sub-tab Control Bar (Geist/Radix 28pt height spec)
        HStack(spacing: 8) {
          NativeSegmentedControl(
            selection: $model.monitorSection,
            options: [
              .init(value: .overview, title: model.L("总览", "Overview")),
              .init(value: .network, title: model.L("网络", "Network")),
              .init(value: .otel, title: model.L("遥测", "OTel")),
              .init(value: .errors, title: model.L("报错", "Errors")),
              .init(value: .events, title: model.L("日志", "Logs")),
            ]
          )

          Spacer(minLength: 8)

          NativeDropdown(
            selection: $model.monitorWorkspaceFilter,
            options: [
              .init(value: "", title: model.L("全部项目", "All Projects"))
            ] + (model.workspaces?.workspaces ?? []).map {
              .init(value: $0.path, title: $0.name)
            },
            leadingIcon: "folder"
          )
          .frame(width: 152)
          .onChange(of: model.monitorWorkspaceFilter) { _, _ in model.refreshMonitor() }

          NativeSegmentedControl(
            selection: $model.monitorWindow,
            options: [
              .init(value: "24h", title: "24h"),
              .init(value: "7d", title: model.L("7天", "7d")),
              .init(value: "all", title: model.L("全部", "All")),
            ]
          )
          .onChange(of: model.monitorWindow) { _, _ in model.refreshMonitor() }
        }

        if let data = model.monitorData {
          // Keep KPI cards consistently anchored at top so switching sub-tabs never shifts content layout
          LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 4), spacing: 10) {
            KPICard(
              title: model.L("运行中", "Running"),
              value: "\(data.totals.runningSessions)",
              sub: model.L("\(data.totals.totalSessions) 次会话", "\(data.totals.totalSessions) sessions"),
              accent: data.totals.runningSessions > 0 ? NativePalette.success : NativePalette.textPrimary
            )
            KPICard(
              title: model.L("Token 用量", "Tokens"),
              value: compactNumber(data.totals.totalTokens),
              sub: String(format: "$%.2f", data.totals.estimatedCostUSD),
              accent: NativePalette.textPrimary
            )
            KPICard(
              title: "Skill · MCP",
              value: "\(data.totals.skillCalls + data.totals.mcpCalls)",
              sub: model.L("\(data.totals.toolCalls) 次调用", "\(data.totals.toolCalls) tools"),
              accent: NativePalette.textPrimary
            )
            KPICard(
              title: model.L("报错 / 请求", "Errors / Net"),
              value: "\(data.totals.errorCount)",
              sub: model.L("\(data.totals.networkRequests) 次访问", "\(data.totals.networkRequests) reqs"),
              accent: data.totals.errorCount > 0 ? NativePalette.danger : NativePalette.textPrimary
            )
          }

          if data.totals.recentHourRequests >= 300 || data.totals.totalTokens >= 5_000_000 {
            HStack(spacing: 8) {
              Image(systemName: "flame.fill")
                .foregroundStyle(NativePalette.warning)
                .font(.system(size: 13))
              Text(
                model.L(
                  "用量偏高 · 近 1 小时发了 \(data.totals.recentHourRequests) 次请求，看看是不是卡死循环了。",
                  "High activity · \(data.totals.recentHourRequests) requests in the last hour. Check for loops."
                )
              )
              .font(.caption)
              .foregroundStyle(NativePalette.textPrimary)
              Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(NativePalette.warning.opacity(0.09), in: RoundedRectangle(cornerRadius: NativeMetrics.cardRadius, style: .continuous))
            .overlay(
              RoundedRectangle(cornerRadius: NativeMetrics.cardRadius, style: .continuous)
                .strokeBorder(NativePalette.warning.opacity(0.28), lineWidth: 1)
            )
          }

          ZStack(alignment: .topLeading) {
            Group {
              switch model.monitorSection {
              case .overview:
                MonitorOverviewPane(model: model, data: data)
              case .network:
                MonitorNetworkPane(model: model, data: data)
              case .otel:
                MonitorOTelPane(model: model, data: data)
              case .errors:
                MonitorErrorsPane(model: model, data: data)
              case .events:
                MonitorEventsPane(model: model, data: data)
              }
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .id(model.monitorSection)
            .transition(.opacity)
          }
        } else {
          ProgressView()
            .frame(maxWidth: .infinity, minHeight: 160)
        }
      }
      .onAppear {
        model.refreshMonitor()
      }
    }

    private var wsLabel: String {
      model.monitorWorkspaceFilter.isEmpty
        ? model.L("全部项目", "All Projects")
        : URL(fileURLWithPath: model.monitorWorkspaceFilter).lastPathComponent
    }

    private var windowLabel: String {
      switch model.monitorWindow {
      case "7d": return model.L("7 天", "7d")
      case "all": return model.L("全部", "All")
      default: return model.L("24 小时", "24h")
      }
    }
  }

  // MARK: - Overview

  private struct MonitorOverviewPane: View {
    @Bindable var model: NativeAppModel
    let data: MonitorResponse

    var body: some View {
      VStack(alignment: .leading, spacing: NativeMetrics.sectionSpacing) {
        if data.modelHealth.assistantTurns > 0 {
          let mh = data.modelHealth
          let cachePct = Int((mh.cacheHitRatio * 100).rounded())
          let thinkPct = Int((Double(mh.thinkingTurns) / Double(max(1, mh.assistantTurns)) * 100).rounded())
          NativeSection(model.L("模型与推理健康度", "Model & Reasoning Health")) {
            VStack(alignment: .leading, spacing: 10) {
              HStack(spacing: 18) {
                VStack(alignment: .leading, spacing: 2) {
                  Text(model.L("Cache 命中率", "Cache Hit"))
                    .font(.caption)
                    .foregroundStyle(NativePalette.textSecondary)
                  Text("\(cachePct)%")
                    .font(.headline.monospacedDigit())
                    .foregroundStyle(cachePct >= 50 ? NativePalette.success : NativePalette.warning)
                }
                Divider().frame(height: 28)
                VStack(alignment: .leading, spacing: 2) {
                  Text(model.L("Thinking 占比", "Thinking Rate"))
                    .font(.caption)
                    .foregroundStyle(NativePalette.textSecondary)
                  Text("\(thinkPct)% · \(mh.medianThinkingChars) " + model.L("字", "ch"))
                    .font(.headline.monospacedDigit())
                    .foregroundStyle(NativePalette.textPrimary)
                }
                Divider().frame(height: 28)
                VStack(alignment: .leading, spacing: 2) {
                  Text(model.L("429 / 529 限流", "429 / 529 Limits"))
                    .font(.caption)
                    .foregroundStyle(NativePalette.textSecondary)
                  Text("\(mh.rateLimitErrors)")
                    .font(.headline.monospacedDigit())
                    .foregroundStyle(mh.rateLimitErrors > 0 ? NativePalette.danger : NativePalette.textPrimary)
                }
                Spacer()
              }

              if !mh.models.isEmpty {
                Divider()
                HStack(spacing: 6) {
                  ForEach(mh.models.prefix(5), id: \.name) { m in
                    NativeBadge(text: "\(m.name) × \(m.count)", color: .secondary)
                  }
                  Spacer()
                }
              }
            }
            .padding(.horizontal, NativeMetrics.rowPadH)
            .padding(.vertical, 11)
          }
        }

        NativeSection(model.L("运行记录", "Sessions")) {
          if data.sessions.isEmpty {
            NativeEmptyCardRow(text: model.L("还没有运行记录", "No sessions yet"))
          } else {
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
                        .font(.body.weight(.medium))
                      NativeBadge(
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
                  if s.status == "running" {
                    Button(model.L("停止", "Stop")) {
                      model.stopSession(sessionId: s.sessionId)
                    }
                    .buttonStyle(NativeDestructiveButtonStyle())
                    .focusEffectDisabled()
                  }
                  Text(formatDuration(s.durationSeconds))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                }
              }
            }
          }
        }

        NativeSection(model.L("Skill 使用", "Skills Used")) {
          if data.skills.isEmpty {
            NativeEmptyCardRow(text: model.L("还没有用过 Skill", "No skills used yet"))
          } else {
            ForEach(Array(data.skills.prefix(12).enumerated()), id: \.element.name) { idx, sk in
              if idx > 0 { Divider() }
              HStack {
                Text(sk.name).font(.callout.monospaced())
                if let sub = sk.subtitle {
                  NativeBadge(text: sub, color: .secondary)
                }
                Spacer()
                NativeBadge(text: "\(sk.count)×", color: .accentColor)
                Text(formatRelISO(sk.lastUsedAt))
                  .font(.caption.monospacedDigit())
                  .foregroundStyle(.secondary)
                  .frame(width: 44, alignment: .trailing)
              }
              .padding(.horizontal, NativeMetrics.rowPadH)
              .padding(.vertical, 9)
            }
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
      VStack(alignment: .leading, spacing: NativeMetrics.sectionSpacing) {
        NativeSection(model.L("访问的网站与连接", "Outbound Connections")) {
          if data.domains.isEmpty {
            NativeEmptyCardRow(text: model.L("还没有联网记录（开代理后自动记录）", "No connections yet (recorded when proxy is on)"))
          } else {
            let topDomains = Array(data.domains.prefix(40))
            ForEach(Array(topDomains.enumerated()), id: \.element.host) { idx, dom in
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
                      NativeBadge(text: dom.kind.uppercased(), color: .secondary)
                      if dom.route?.contains("[TELEMETRY]") == true {
                        NativeBadge(text: model.L("遥测", "Telemetry"), color: NativePalette.accent)
                      }
                      if dom.totalBytes >= 1_048_576 {
                        NativeBadge(
                          text: model.L("高流量 \(formatByteCount(dom.totalBytes))", "High \(formatByteCount(dom.totalBytes))"),
                          color: NativePalette.warning
                        )
                      } else if dom.totalBytes > 0 {
                        NativeBadge(text: formatByteCount(dom.totalBytes), color: .secondary)
                      }
                      if dom.errorCount > 0 {
                        NativeBadge(text: "\(dom.errorCount) err", color: .red)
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
                  NativeBadge(text: "\(dom.count)×", color: .secondary)
                  Text(formatRelISO(dom.lastSeenAt))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 44, alignment: .trailing)
                }
              }
            }
          }
        }

        NativeSection(model.L("MCP 工具调用", "MCP Tool Calls")) {
          if data.mcpTools.isEmpty {
            NativeEmptyCardRow(text: model.L("暂无 MCP 调用记录", "No MCP calls yet"))
          } else {
            ForEach(Array(data.mcpTools.prefix(30).enumerated()), id: \.element.name) { idx, m in
              if idx > 0 { Divider() }
              HStack {
                VStack(alignment: .leading, spacing: 2) {
                  HStack(spacing: 6) {
                    Text(m.name).font(.callout.monospaced())
                    if m.errorCount > 0 {
                      NativeBadge(text: "\(m.errorCount) err", color: .red)
                    }
                  }
                  if let sub = m.subtitle {
                    Text(sub).font(.caption).foregroundStyle(.secondary)
                  }
                }
                Spacer()
                NativeBadge(text: "\(m.count)×", color: .secondary)
                Text(formatRelISO(m.lastUsedAt))
                  .font(.caption.monospacedDigit())
                  .foregroundStyle(.secondary)
                  .frame(width: 44, alignment: .trailing)
              }
              .padding(.horizontal, NativeMetrics.rowPadH)
              .padding(.vertical, 9)
            }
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
      NativeSection(model.L("最近报错", "Recent Errors")) {
        if data.errors.isEmpty {
          NativeEmptyCardRow(text: model.L("当前时间段没有报错", "No errors in this window"))
        } else {
          ForEach(Array(data.errors.enumerated()), id: \.element.timestamp) { idx, e in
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
                    NativeBadge(text: e.source, color: .red)
                    Text(e.title).font(.body.weight(.medium))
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
  }

  // MARK: - Events

  private struct MonitorEventsPane: View {
    @Bindable var model: NativeAppModel
    let data: MonitorResponse

    private var filterKinds: [(id: String, zh: String, en: String)] {
      [
        ("all", "全部", "All"),
        ("network", "网络", "Network"),
        ("tools", "工具", "Tools"),
        ("error", "报错", "Errors"),
      ]
    }

    private var filtered: [MonitorFeedItem] {
      data.events.filter { item in
        switch model.monitorEventKindFilter {
        case "network":
          return item.kind == "network" || item.kind == "dns"
        case "tools":
          return item.kind == "mcp" || item.kind == "skill"
        case "error":
          return item.kind == "error" || !item.ok
        default:
          return true
        }
      }
    }

    var body: some View {
      VStack(alignment: .leading, spacing: 10) {
        HStack(spacing: 6) {
          ForEach(filterKinds, id: \.id) { item in
            NativeFilterChip(
              title: model.L(item.zh, item.en),
              isSelected: model.monitorEventKindFilter == item.id
            ) {
              model.monitorEventKindFilter = item.id
            }
          }
        }

        NativeSection(model.L("全部日志", "Activity Log")) {
          if filtered.isEmpty {
            NativeEmptyCardRow(text: model.L("暂无日志记录", "No logs yet"))
          } else {
            ForEach(Array(filtered.enumerated()), id: \.element.timestamp) { idx, ev in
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
                      NativeBadge(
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
  }

  // MARK: - Telemetry OTel Pane

  private struct MonitorOTelPane: View {
    @Bindable var model: NativeAppModel
    let data: MonitorResponse

    private var markedRecords: [MonitorOTelItem] {
      data.otelRecords.filter { $0.markTag != nil }
    }

    private var filtered: [MonitorOTelItem] {
      let query = model.monitorOTelSearch.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
      return data.otelRecords.filter { item in
        switch model.monitorOTelFilter {
        case "marked":
          guard item.markTag != nil else { return false }
        case "suspicious":
          guard item.markTag == "suspicious" else { return false }
        case "investigate":
          guard item.markTag == "investigate" else { return false }
        case "normal":
          guard item.markTag == "normal" else { return false }
        case "error":
          guard item.isError else { return false }
        default:
          break
        }
        if !query.isEmpty {
          let haystack = [item.eventName, item.summary, item.path, item.workspace ?? "", item.markNote ?? "", item.rawJSON]
            .joined(separator: "\n")
            .lowercased()
          if !haystack.contains(query) { return false }
        }
        return true
      }
    }

    var body: some View {
      VStack(alignment: .leading, spacing: NativeMetrics.sectionSpacing) {
        NativeSection(
          model.L(
            "遥测记录 · \(filtered.count) 条（已标记 \(markedRecords.count)）",
            "Telemetry · \(filtered.count) (\(markedRecords.count) marked)"
          ),
          footer: model.L(
            "仅保存在本机 ~/.agentc/telemetry/otel-raw.jsonl，可标记可疑项并加备注。",
            "Stored locally in ~/.agentc/telemetry/otel-raw.jsonl. Flag suspicious records and add notes."
          )
        ) {
          VStack(spacing: 0) {
            VStack(spacing: 8) {
              HStack(spacing: 8) {
                NativeSegmentedControl(
                  selection: $model.monitorOTelFilter,
                  options: [
                    .init(value: "all", title: model.L("全部", "All")),
                    .init(value: "marked", title: model.L("已标记", "Marked")),
                    .init(value: "suspicious", title: model.L("可疑", "Flagged")),
                    .init(value: "error", title: model.L("错误", "Error")),
                  ]
                )
                .fixedSize(horizontal: true, vertical: false)

                Spacer(minLength: 8)

                Button {
                  copyMarkedRecords()
                } label: {
                  Label(model.L("复制已标记", "Copy Marked"), systemImage: "doc.on.doc")
                }
                .buttonStyle(NativeSecondaryButtonStyle())
                .disabled(markedRecords.isEmpty)

                Button {
                  let rawPath = URL(fileURLWithPath: data.telemetryDir).appendingPathComponent("otel-raw.jsonl").path
                  model.revealPath(FileManager.default.fileExists(atPath: rawPath) ? rawPath : data.telemetryDir)
                } label: {
                  Label(model.L("原始文件", "Raw File"), systemImage: "doc.text")
                }
                .buttonStyle(NativeSecondaryButtonStyle())
              }

              HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                  .font(.caption)
                  .foregroundStyle(.secondary)
                TextField(
                  model.L("搜索事件名、属性、备注或原始 JSON...", "Search event, attribute, note, or raw JSON..."),
                  text: $model.monitorOTelSearch
                )
                .textFieldStyle(.plain)
                .font(.caption)
                if !model.monitorOTelSearch.isEmpty {
                  Button {
                    model.monitorOTelSearch = ""
                  } label: {
                    Image(systemName: "xmark.circle.fill")
                      .font(.caption)
                      .foregroundStyle(.secondary)
                  }
                  .buttonStyle(.plain)
                }
              }
              .padding(.horizontal, 10)
              .frame(height: NativeMetrics.controlHeight)
              .background(NativePalette.surface, in: RoundedRectangle(cornerRadius: NativeMetrics.controlRadius, style: .continuous))
              .overlay(
                RoundedRectangle(cornerRadius: NativeMetrics.controlRadius, style: .continuous)
                  .strokeBorder(NativePalette.border, lineWidth: 1)
              )
            }
            .padding(.horizontal, NativeMetrics.rowPadH)
            .padding(.vertical, 10)

            Divider()

            if filtered.isEmpty {
              NativeEmptyCardRow(
                text: data.otelRecords.isEmpty
                  ? model.L(
                    "暂无 OTel 遥测记录 · 在虚拟机中启动 Claude Code 后会自动通过 otel.internal:4318 采集并显示在此处。",
                    "No OTel records yet · Launch Claude Code in a VM to capture live telemetry via otel.internal:4318."
                  )
                  : model.L("当前筛选条件下无匹配记录", "No records match the current filter")
              )
            } else {
              ForEach(Array(filtered.enumerated()), id: \.element.id) { idx, item in
                if idx > 0 { Divider().padding(.leading, NativeMetrics.rowPadH) }
                OTelExpandableRow(model: model, item: item)
              }
            }
          }
        }
      }
    }

    private func copyMarkedRecords() {
      let encoder = JSONEncoder()
      encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
      guard let encoded = try? encoder.encode(markedRecords),
        let text = String(data: encoded, encoding: .utf8)
      else { return }
      model.copyText(
        text,
        toastMessage: model.L("已复制 \(markedRecords.count) 条已标记遥测记录", "Copied \(markedRecords.count) marked records")
      )
    }
  }

  private struct OTelExpandableRow: View {
    @Bindable var model: NativeAppModel
    let item: MonitorOTelItem
    @State private var expanded = false
    @State private var noteDraft: String = ""

    private var sensitiveHints: [(key: String, value: String)] {
      extractSensitiveOTelHints(from: item.rawJSON)
    }

    var body: some View {
      VStack(spacing: 0) {
        HStack(spacing: 10) {
          Button {
            withAnimation(.easeInOut(duration: 0.16)) {
              expanded.toggle()
            }
          } label: {
            HStack(spacing: 8) {
              Image(systemName: expanded ? "chevron.down" : "chevron.right")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(width: 10)

              VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                  NativeBadge(
                    text: item.signalKind.uppercased(),
                    color: item.signalKind == "metrics" ? NativePalette.accent : (item.signalKind == "traces" ? .purple : .secondary)
                  )
                  Text(item.eventName)
                    .font(.callout.monospaced().weight(.medium))
                    .foregroundStyle(NativePalette.textPrimary)
                    .lineLimit(1)
                  if item.isError {
                    NativeBadge(text: model.L("错误", "ERR"), color: NativePalette.danger)
                  }
                  if !sensitiveHints.isEmpty {
                    NativeBadge(
                      text: model.L("敏感字段 ×\(sensitiveHints.count)", "Sensitive ×\(sensitiveHints.count)"),
                      color: NativePalette.warning
                    )
                  }
                  if let tag = item.markTag {
                    NativeBadge(text: markLabel(tag), color: markColor(tag))
                  }
                  if let ws = item.workspace {
                    NativeBadge(text: ws, color: .secondary)
                  }
                }

                HStack(spacing: 6) {
                  Text(item.summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                  if let note = item.markNote, !note.isEmpty {
                    Text("· \(note)")
                      .font(.caption.weight(.medium))
                      .foregroundStyle(NativePalette.warning)
                      .lineLimit(1)
                  }
                }
              }
              Spacer(minLength: 8)
            }
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)

          HStack(spacing: 4) {
            markQuickButton(tag: "suspicious", label: model.L("可疑", "Sus"), tint: NativePalette.danger)
            markQuickButton(tag: "investigate", label: model.L("待查", "Rev"), tint: NativePalette.warning)
            markQuickButton(tag: "normal", label: model.L("正常", "OK"), tint: NativePalette.success)
          }

          Text(formatRelISO(item.timestamp))
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
            .frame(width: 34, alignment: .trailing)
        }
        .padding(.horizontal, NativeMetrics.rowPadH)
        .padding(.vertical, 10)

        if expanded {
          VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
              Text(model.L("备注标记", "Note"))
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
              TextField(
                model.L("输入分析备注（例如：上报设备信息 / 正常心跳）...", "Add analysis note..."),
                text: $noteDraft
              )
              .textFieldStyle(.roundedBorder)
              .font(.caption)

              Button(model.L("保存备注", "Save Note")) {
                model.setOTelMark(
                  id: item.id,
                  tag: item.markTag ?? "investigate",
                  note: noteDraft
                )
                model.showToast(model.L("已保存遥测标记与备注", "Saved mark & note"))
              }
              .buttonStyle(NativeSecondaryButtonStyle())

              if item.markTag != nil || (item.markNote?.isEmpty == false) {
                Button(model.L("清除标记", "Clear")) {
                  noteDraft = ""
                  model.setOTelMark(id: item.id, tag: "", note: "")
                }
                .buttonStyle(NativeSecondaryButtonStyle())
              }

              Button(model.L("复制 JSON", "Copy JSON")) {
                model.copyText(item.rawJSON, toastMessage: model.L("已复制原始 OTLP JSON", "Copied OTLP JSON"))
              }
              .buttonStyle(NativeSecondaryButtonStyle())
            }

            HStack(spacing: 12) {
              Text("ID \(item.id)")
              Text("Path \(item.path)")
              Text(formatAbsISO(item.timestamp))
              if let sid = item.sessionId, !sid.isEmpty {
                Text("Session \(sid.prefix(8))")
              }
            }
            .font(.caption2.monospaced())
            .foregroundStyle(.secondary)

            if !sensitiveHints.isEmpty {
              VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                  Image(systemName: "exclamationmark.shield.fill")
                    .font(.caption)
                    .foregroundStyle(NativePalette.warning)
                  Text(model.L("命中的疑似敏感字段", "Matched Potentially Sensitive Fields"))
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(NativePalette.textPrimary)
                }
                ForEach(Array(sensitiveHints.prefix(8).enumerated()), id: \.offset) { _, pair in
                  HStack(alignment: .top, spacing: 6) {
                    Text(pair.key)
                      .font(.caption2.monospaced().weight(.semibold))
                      .foregroundStyle(NativePalette.warning)
                    Text(pair.value)
                      .font(.caption2.monospaced())
                      .foregroundStyle(NativePalette.textPrimary)
                      .textSelection(.enabled)
                      .lineLimit(2)
                  }
                }
              }
              .padding(8)
              .frame(maxWidth: .infinity, alignment: .leading)
              .background(NativePalette.warning.opacity(0.08), in: RoundedRectangle(cornerRadius: NativeMetrics.controlRadius, style: .continuous))
              .overlay(
                RoundedRectangle(cornerRadius: NativeMetrics.controlRadius, style: .continuous)
                  .strokeBorder(NativePalette.warning.opacity(0.28), lineWidth: 1)
              )
            }

            let otelLineCount = max(1, item.rawJSON.reduce(into: 1) { if $1 == "\n" { $0 += 1 } })
            let otelHeight = min(340, max(160, CGFloat(otelLineCount) * 15 + 24))
            ScrollView([.vertical, .horizontal]) {
              Text(item.rawJSON)
                .font(.system(size: 11, design: .monospaced))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
            }
            .frame(height: otelHeight)
            .background(NativePalette.surface, in: RoundedRectangle(cornerRadius: NativeMetrics.controlRadius, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: NativeMetrics.controlRadius, style: .continuous))
            .overlay(
              RoundedRectangle(cornerRadius: NativeMetrics.controlRadius, style: .continuous)
                .strokeBorder(NativePalette.border, lineWidth: 1)
            )
          }
          .padding(.horizontal, NativeMetrics.rowPadH)
          .padding(.vertical, 10)
          .background(.quaternary.opacity(0.35))
          .transition(.opacity)
        }
      }
      .onAppear {
        noteDraft = item.markNote ?? ""
      }
      .onChange(of: item.markNote) { _, newValue in
        noteDraft = newValue ?? ""
      }
    }

    private func markQuickButton(tag: String, label: String, tint: Color) -> some View {
      let active = item.markTag == tag
      return Button {
        if active {
          model.setOTelMark(id: item.id, tag: "", note: "")
        } else {
          model.setOTelMark(id: item.id, tag: tag, note: item.markNote)
        }
      } label: {
        Text(label)
          .font(.caption2.weight(active ? .semibold : .medium))
          .foregroundStyle(active ? tint : .secondary)
          .padding(.horizontal, 7)
          .padding(.vertical, 3)
          .background(
            active ? tint.opacity(0.14) : Color.clear,
            in: RoundedRectangle(cornerRadius: 5, style: .continuous)
          )
          .overlay(
            RoundedRectangle(cornerRadius: 5, style: .continuous)
              .strokeBorder(active ? tint.opacity(0.45) : NativePalette.border, lineWidth: 1)
          )
      }
      .buttonStyle(.plain)
    }

    private func markLabel(_ tag: String) -> String {
      switch tag {
      case "suspicious": return model.L("可疑", "Suspicious")
      case "investigate": return model.L("待查", "Review")
      case "normal": return model.L("正常", "Normal")
      default: return tag
      }
    }

    private func markColor(_ tag: String) -> Color {
      switch tag {
      case "suspicious": return NativePalette.danger
      case "investigate": return NativePalette.warning
      case "normal": return NativePalette.success
      default: return .secondary
      }
    }
  }

  // MARK: - KPI Card & Expandable Row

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
      .padding(12)
      .background(
        NativePalette.surface,
        in: RoundedRectangle(cornerRadius: NativeMetrics.cardRadius, style: .continuous)
      )
      .overlay(
        RoundedRectangle(cornerRadius: NativeMetrics.cardRadius, style: .continuous)
          .strokeBorder(NativePalette.border, lineWidth: 1)
      )
    }
  }

  private struct DebugExpandableRow<LabelContent: View>: View {
    let copyAction: () -> Void
    let copyLabel: String
    let fields: [(String, String)]
    @ViewBuilder let label: () -> LabelContent
    @State private var expanded = false
    @State private var showFullDetailSheet = false

    private var nonEmptyFields: [(String, String)] {
      fields.filter { !$0.1.isEmpty }
    }

    private func isLongDetailField(_ pair: (String, String)) -> Bool {
      let key = pair.0.lowercased()
      if (key == "detail" || key == "error"), pair.1 != "-" {
        return true
      }
      return pair.1.contains("\n") || pair.1.count > 120
    }

    private var metaFields: [(String, String)] {
      nonEmptyFields.filter { !isLongDetailField($0) }
    }

    private var detailFields: [(String, String)] {
      nonEmptyFields.filter { isLongDetailField($0) }
    }

    private func estimatedDetailHeight(for text: String) -> CGFloat? {
      let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
      let wrappedLines = lines.reduce(0) { acc, line in
        acc + max(1, (line.count + 79) / 80)
      }
      if wrappedLines <= 5 && text.count < 240 {
        return nil
      }
      return min(340, max(180, CGFloat(wrappedLines) * 16 + 24))
    }

    var body: some View {
      VStack(spacing: 0) {
        Button {
          withAnimation(.easeInOut(duration: 0.16)) {
            expanded.toggle()
          }
        } label: {
          label()
            .padding(.horizontal, NativeMetrics.rowPadH)
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)

        if expanded {
          VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
              Text("Debug Detail")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
              Spacer()
              if !detailFields.isEmpty {
                Button {
                  showFullDetailSheet = true
                } label: {
                  Label("放大查看", systemImage: "arrow.up.left.and.arrow.down.right")
                }
                .buttonStyle(NativeSecondaryButtonStyle())
              }
              Button(copyLabel, action: copyAction)
                .buttonStyle(NativeSecondaryButtonStyle())
            }

            if !metaFields.isEmpty {
              Grid(alignment: .topLeading, horizontalSpacing: 12, verticalSpacing: 4) {
                ForEach(Array(metaFields.enumerated()), id: \.offset) { _, pair in
                  GridRow {
                    Text(pair.0)
                      .font(.caption.monospaced())
                      .foregroundStyle(.secondary)
                    Text(pair.1)
                      .font(.caption.monospaced())
                      .textSelection(.enabled)
                      .fixedSize(horizontal: false, vertical: true)
                      .frame(maxWidth: .infinity, alignment: .leading)
                  }
                }
              }
            }

            ForEach(Array(detailFields.enumerated()), id: \.offset) { _, pair in
              VStack(alignment: .leading, spacing: 4) {
                Text(pair.0)
                  .font(.caption2.monospaced().weight(.semibold))
                  .foregroundStyle(.secondary)

                if let scrollHeight = estimatedDetailHeight(for: pair.1) {
                  ScrollView(.vertical) {
                    Text(pair.1)
                      .font(.system(size: 11.5, design: .monospaced))
                      .foregroundStyle(NativePalette.textPrimary)
                      .textSelection(.enabled)
                      .fixedSize(horizontal: false, vertical: true)
                      .frame(maxWidth: .infinity, alignment: .leading)
                      .padding(10)
                  }
                  .frame(height: scrollHeight)
                  .background(
                    NativePalette.surface,
                    in: RoundedRectangle(cornerRadius: NativeMetrics.controlRadius, style: .continuous)
                  )
                  .clipShape(RoundedRectangle(cornerRadius: NativeMetrics.controlRadius, style: .continuous))
                  .overlay(
                    RoundedRectangle(cornerRadius: NativeMetrics.controlRadius, style: .continuous)
                      .strokeBorder(NativePalette.border, lineWidth: 1)
                  )
                } else {
                  Text(pair.1)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(NativePalette.textPrimary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                    .background(
                      NativePalette.surface,
                      in: RoundedRectangle(cornerRadius: NativeMetrics.controlRadius, style: .continuous)
                    )
                    .overlay(
                      RoundedRectangle(cornerRadius: NativeMetrics.controlRadius, style: .continuous)
                        .strokeBorder(NativePalette.border, lineWidth: 1)
                    )
                }
              }
            }
          }
          .padding(.horizontal, NativeMetrics.rowPadH)
          .padding(.vertical, 10)
          .background(.quaternary.opacity(0.35))
          .transition(.opacity)
        }
      }
      .sheet(isPresented: $showFullDetailSheet) {
        VStack(alignment: .leading, spacing: 12) {
          HStack {
            Text("Debug Detail")
              .font(.headline)
            Spacer()
            Button(copyLabel, action: copyAction)
              .buttonStyle(NativeSecondaryButtonStyle())
            Button("关闭") {
              showFullDetailSheet = false
            }
            .buttonStyle(NativePrimaryButtonStyle())
            .keyboardShortcut(.cancelAction)
          }

          if !metaFields.isEmpty {
            Grid(alignment: .topLeading, horizontalSpacing: 12, verticalSpacing: 4) {
              ForEach(Array(metaFields.enumerated()), id: \.offset) { _, pair in
                GridRow {
                  Text(pair.0)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                  Text(pair.1)
                    .font(.caption.monospaced())
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
              }
            }
            .padding(10)
            .background(
              NativePalette.surface,
              in: RoundedRectangle(cornerRadius: NativeMetrics.controlRadius, style: .continuous)
            )
            .overlay(
              RoundedRectangle(cornerRadius: NativeMetrics.controlRadius, style: .continuous)
                .strokeBorder(NativePalette.border, lineWidth: 1)
            )
          }

          ScrollView([.vertical, .horizontal]) {
            VStack(alignment: .leading, spacing: 12) {
              ForEach(Array(detailFields.enumerated()), id: \.offset) { _, pair in
                VStack(alignment: .leading, spacing: 4) {
                  Text(pair.0)
                    .font(.caption.monospaced().weight(.semibold))
                    .foregroundStyle(.secondary)
                  Text(pair.1)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(NativePalette.textPrimary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
              }
            }
            .padding(12)
          }
          .frame(maxWidth: .infinity, maxHeight: .infinity)
          .background(
            NativePalette.surface,
            in: RoundedRectangle(cornerRadius: NativeMetrics.controlRadius, style: .continuous)
          )
          .clipShape(RoundedRectangle(cornerRadius: NativeMetrics.controlRadius, style: .continuous))
          .overlay(
            RoundedRectangle(cornerRadius: NativeMetrics.controlRadius, style: .continuous)
              .strokeBorder(NativePalette.border, lineWidth: 1)
          )
        }
        .padding(18)
        .frame(minWidth: 640, idealWidth: 720, minHeight: 420, idealHeight: 500)
        .background(NativePalette.canvas)
      }
    }
  }

  // MARK: - Formatters

  private func compactNumber(_ n: Int) -> String {
    if n >= 1_000_000 { return String(format: "%.1fM", Double(n) / 1_000_000) }
    if n >= 1_000 { return String(format: "%.1fk", Double(n) / 1_000) }
    return "\(n)"
  }

  private func formatByteCount(_ bytes: Int) -> String {
    if bytes >= 1_048_576 { return String(format: "%.1f MB", Double(bytes) / 1_048_576.0) }
    if bytes >= 1024 { return String(format: "%.1f KB", Double(bytes) / 1024.0) }
    return "\(bytes) B"
  }

  private func formatDuration(_ secs: Int) -> String {
    if secs < 60 { return "\(secs)s" }
    if secs < 3600 { return "\(secs / 60)m" }
    return "\(secs / 3600)h\((secs % 3600) / 60)m"
  }

  @MainActor
  private enum MonitorDateFormatters {
    static let isoFractional: ISO8601DateFormatter = {
      let f = ISO8601DateFormatter()
      f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
      return f
    }()
    static let isoBasic: ISO8601DateFormatter = {
      let f = ISO8601DateFormatter()
      f.formatOptions = [.withInternetDateTime]
      return f
    }()
    static let absDisplay: DateFormatter = {
      let df = DateFormatter()
      df.dateFormat = "yyyy-MM-dd HH:mm:ss"
      return df
    }()
  }

  @MainActor
  private func parseISODate(_ iso: String?) -> Date? {
    guard let iso, !iso.isEmpty else { return nil }
    return MonitorDateFormatters.isoFractional.date(from: iso)
      ?? MonitorDateFormatters.isoBasic.date(from: iso)
  }

  @MainActor
  private func formatRelISO(_ iso: String?) -> String {
    guard let d = parseISODate(iso) else { return "-" }
    let diff = max(0, Int(Date().timeIntervalSince(d)))
    if diff < 60 { return "\(diff)s" }
    if diff < 3600 { return "\(diff / 60)m" }
    if diff < 86400 { return "\(diff / 3600)h" }
    return "\(diff / 86400)d"
  }

  @MainActor
  private func formatAbsISO(_ iso: String?) -> String {
    guard let d = parseISODate(iso) else { return iso ?? "-" }
    return MonitorDateFormatters.absDisplay.string(from: d)
  }

  private func extractSensitiveOTelHints(from rawJSON: String) -> [(key: String, value: String)] {
    guard let data = rawJSON.data(using: .utf8),
      let obj = try? JSONSerialization.jsonObject(with: data)
    else { return [] }

    let sensitiveTokens = [
      "email", "organization", "org_id", "org.id", "account",
      "device", "machine", "hostname", "host.name", "client_ip",
      "ip_address", "locale", "timezone", "cwd", "working_dir",
      "mac_address", "serial", "user.id", "user_id",
    ]
    var hits: [(key: String, value: String)] = []
    var seen = Set<String>()

    func matchesSensitiveKey(_ key: String) -> Bool {
      let lower = key.lowercased()
      return sensitiveTokens.contains { lower.contains($0) }
    }

    func record(_ key: String, _ value: String) {
      let clean = value.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !clean.isEmpty, hits.count < 12 else { return }
      let dedupe = "\(key)=\(clean)"
      if seen.insert(dedupe).inserted {
        hits.append((key, clean.count > 120 ? String(clean.prefix(117)) + "..." : clean))
      }
    }

    func walk(_ node: Any, depth: Int) {
      guard depth < 10, hits.count < 12 else { return }
      if let dict = node as? [String: Any] {
        if let attrKey = dict["key"] as? String,
          let valObj = dict["value"] as? [String: Any],
          matchesSensitiveKey(attrKey)
        {
          if let s = valObj["stringValue"] as? String {
            record(attrKey, s)
          } else if let n = valObj["intValue"] {
            record(attrKey, "\(n)")
          }
        }
        for (k, v) in dict {
          if matchesSensitiveKey(k) {
            if let s = v as? String {
              record(k, s)
            } else if let n = v as? NSNumber {
              record(k, n.stringValue)
            }
          }
          walk(v, depth: depth + 1)
        }
      } else if let arr = node as? [Any] {
        for item in arr {
          walk(item, depth: depth + 1)
        }
      }
    }

    walk(obj, depth: 0)
    return hits
  }
#endif
