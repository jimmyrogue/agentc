#if os(macOS) && canImport(SwiftUI) && canImport(AppKit)
  import AgentIsolation
  import AppKit
  import SwiftUI

  struct NativeHostMCPTracesView: View {
    @Bindable var model: NativeAppModel
    var showConfigureShortcut: Bool = true
    @State private var containerWidth: CGFloat = 960
    @State private var loadedResultText: String? = nil
    @State private var loadedResultTraceId: String? = nil
    @State private var loadedScreenshot: NSImage? = nil
    @State private var showScreenshotSheet = false
    @State private var searchDebounceTask: Task<Void, Never>? = nil
    @State private var discoveredExtraPacks: Set<String> = []
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let builtInPackIds: Set<String> = Set(HostMCPPack.allCases.map(\.rawValue))

    private static let dynamicPackPalette: [Color] = [
      NativePalette.agentCodex,
      NativePalette.agentCopilot,
      NativePalette.agentClaude,
      NativePalette.success,
      NativePalette.enji,
      NativePalette.warning,
    ]

    private static let uppercasePackTokens: Set<String> = [
      "mcp", "ide", "cli", "api", "http", "https", "json", "sql", "ios", "ui", "db", "url",
    ]

    private static let clockFormatter: DateFormatter = {
      let f = DateFormatter()
      f.dateFormat = "HH:mm:ss"
      return f
    }()

    private static let fullDateFormatter: DateFormatter = {
      let f = DateFormatter()
      f.dateFormat = "yyyy-MM-dd HH:mm:ss"
      return f
    }()

    private var selectedRecord: HostMCPTraceRecord? {
      if let id = model.selectedHostMCPTraceId,
        let match = model.hostMCPTraces.first(where: { $0.id == id })
      {
        return match
      }
      return model.hostMCPTraces.first
    }

    private var hasActiveFilters: Bool {
      !model.hostMCPPackFilter.isEmpty
        || model.hostMCPStatusFilter != nil
        || !model.hostMCPSearchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var packCounts: [String: Int] {
      var counts: [String: Int] = [:]
      for trace in model.hostMCPTraces {
        let key = trace.pack.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !key.isEmpty {
          counts[key, default: 0] += 1
        }
      }
      return counts
    }

    private var extraPackIds: [String] {
      var ids = discoveredExtraPacks
      for key in packCounts.keys where !Self.builtInPackIds.contains(key) {
        ids.insert(key)
      }
      let activeFilter = model.hostMCPPackFilter.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
      if !activeFilter.isEmpty && !Self.builtInPackIds.contains(activeFilter) {
        ids.insert(activeFilter)
      }
      return ids.sorted()
    }

    var body: some View {
      VStack(alignment: .leading, spacing: NativeMetrics.sectionSpacing) {
        filterStrip

        if model.hostMCPTraces.isEmpty {
          emptyStateCard
        } else if containerWidth >= 740 {
          HStack(spacing: 0) {
            traceListColumn
              .frame(minWidth: 280, idealWidth: 340, maxWidth: 380)
            Divider()
            detailColumn
              .frame(maxWidth: .infinity, maxHeight: .infinity)
          }
          .frame(height: 580)
          .background(NativePalette.surface)
          .clipShape(RoundedRectangle(cornerRadius: NativeMetrics.cardRadius))
          .overlay(
            RoundedRectangle(cornerRadius: NativeMetrics.cardRadius)
              .strokeBorder(NativePalette.border, lineWidth: 1)
          )
        } else {
          VStack(spacing: NativeMetrics.sectionSpacing) {
            traceListColumn
              .frame(height: 260)
              .background(NativePalette.surface)
              .clipShape(RoundedRectangle(cornerRadius: NativeMetrics.cardRadius))
              .overlay(
                RoundedRectangle(cornerRadius: NativeMetrics.cardRadius)
                  .strokeBorder(NativePalette.border, lineWidth: 1)
              )

            detailColumn
              .frame(minHeight: 360)
              .background(NativePalette.surface)
              .clipShape(RoundedRectangle(cornerRadius: NativeMetrics.cardRadius))
              .overlay(
                RoundedRectangle(cornerRadius: NativeMetrics.cardRadius)
                  .strokeBorder(NativePalette.border, lineWidth: 1)
              )
          }
        }
      }
      .onGeometryChange(for: CGFloat.self) { proxy in
        proxy.size.width
      } action: { newWidth in
        if newWidth > 0 {
          containerWidth = newWidth
        }
      }
      .onAppear {
        recordDiscoveredExtraPacks()
        model.refreshHostMCPTraces()
      }
      .onDisappear {
        searchDebounceTask?.cancel()
      }
      .onChange(of: model.hostMCPTraces) { _, _ in
        recordDiscoveredExtraPacks()
      }
      .onChange(of: model.hostMCPPackFilter) { _, _ in
        recordDiscoveredExtraPacks()
      }
      .onChange(of: model.hostMCPSearchText) { _, _ in
        searchDebounceTask?.cancel()
        searchDebounceTask = Task {
          try? await Task.sleep(for: .milliseconds(200))
          guard !Task.isCancelled else { return }
          model.refreshHostMCPTraces()
        }
      }
      .task(id: selectedRecord?.id) {
        await loadResultAssets(for: selectedRecord)
      }
      .sheet(isPresented: $showScreenshotSheet) {
        if let rec = selectedRecord, let image = loadedScreenshot {
          screenshotPreviewSheet(record: rec, image: image)
        }
      }
    }

    // MARK: - Filter Strip

    private var filterStrip: some View {
      VStack(alignment: .leading, spacing: 10) {
        HStack(spacing: 8) {
          ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
              packChip(id: "", title: model.L("全部", "All"), count: model.hostMCPPackFilter.isEmpty ? model.hostMCPTraces.count : nil)
              ForEach(HostMCPPack.allCases, id: \.rawValue) { pack in
                let count = packCounts[pack.rawValue]
                packChip(
                  id: pack.rawValue,
                  title: pack.displayName,
                  count: (count ?? 0) > 0 ? count : nil
                )
              }
              ForEach(extraPackIds, id: \.self) { packId in
                let count = packCounts[packId]
                packChip(
                  id: packId,
                  title: packDisplayName(packId),
                  count: (count ?? 0) > 0 ? count : nil
                )
              }
            }
          }
          .fixedSize(horizontal: false, vertical: true)

          if showConfigureShortcut {
            Button {
              model.openHostMCP(.overview)
            } label: {
              HStack(spacing: 4) {
                PhosphorIcon(.slidersHorizontal, size: 12)
                Text(model.L("能力配置", "Configure"))
              }
            }
            .buttonStyle(NativeRowActionButtonStyle(subtle: true))
          }

          Button {
            model.refreshHostMCPTraces()
          } label: {
            HStack(spacing: 4) {
              PhosphorIcon(.arrowsClockwise, size: 12)
              Text(model.L("刷新", "Refresh"))
            }
          }
          .buttonStyle(NativeRowActionButtonStyle(subtle: true))

          Button {
            discoveredExtraPacks.removeAll()
            model.clearHostMCPTraces()
          } label: {
            HStack(spacing: 4) {
              PhosphorIcon(.trash, size: 12)
              Text(model.L("清空", "Clear"))
            }
          }
          .buttonStyle(NativeRowActionButtonStyle(subtle: true))
          .disabled(model.hostMCPTraces.isEmpty)
        }

        HStack(spacing: 8) {
          HStack(spacing: 6) {
            statusChip(nil, title: model.L("全部状态", "All"))
            statusChip(.ok, title: model.L("成功", "OK"))
            statusChip(.error, title: model.L("错误", "Error"))
            statusChip(.denied, title: model.L("已拒绝", "Denied"))
            statusChip(.running, title: model.L("运行中", "Running"))
          }

          NativeSearchField(
            placeholder: model.L("搜索工具名、参数、结果或错误…", "Search tool, arguments, result, or error…"),
            text: $model.hostMCPSearchText
          )
        }
      }
      .padding(.horizontal, NativeMetrics.rowPadH)
      .padding(.vertical, 10)
      .background(NativePalette.surface)
      .clipShape(RoundedRectangle(cornerRadius: NativeMetrics.cardRadius))
      .overlay(
        RoundedRectangle(cornerRadius: NativeMetrics.cardRadius)
          .strokeBorder(NativePalette.border, lineWidth: 1)
      )
    }

    private func packChip(id: String, title: String, count: Int?) -> some View {
      let label = count.map { "\(title) \($0)" } ?? title
      let normalizedFilter = model.hostMCPPackFilter.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
      return NativeFilterChip(
        title: label,
        isSelected: normalizedFilter == id
      ) {
        model.hostMCPPackFilter = id
        model.refreshHostMCPTraces()
      }
    }

    private func recordDiscoveredExtraPacks() {
      for trace in model.hostMCPTraces {
        let key = trace.pack.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !key.isEmpty && !Self.builtInPackIds.contains(key) {
          discoveredExtraPacks.insert(key)
        }
      }
      let active = model.hostMCPPackFilter.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
      if !active.isEmpty && !Self.builtInPackIds.contains(active) {
        discoveredExtraPacks.insert(active)
      }
    }

    private func statusChip(_ status: HostMCPCallStatus?, title: String) -> some View {
      NativeFilterChip(
        title: title,
        isSelected: model.hostMCPStatusFilter == status
      ) {
        model.hostMCPStatusFilter = status
        model.refreshHostMCPTraces()
      }
    }

    // MARK: - Empty State

    private var emptyStateCard: some View {
      VStack(spacing: 12) {
        Image(systemName: "network")
          .font(.system(size: 20, weight: .medium))
          .foregroundStyle(NativePalette.textSecondary)
          .frame(width: 40, height: 40)
          .background(
            NativePalette.surfaceSubtle,
            in: RoundedRectangle(cornerRadius: NativeMetrics.cardRadius)
          )

        VStack(spacing: 4) {
          Text(
            hasActiveFilters
              ? model.L("当前筛选条件下无匹配调用", "No Host MCP Calls Match Your Filter")
              : model.L("暂无宿主机 MCP 调用记录", "No Host MCP Calls Yet")
          )
          .font(.callout.weight(.semibold))
          .foregroundStyle(NativePalette.textPrimary)

          Text(
            hasActiveFilters
              ? model.L("尝试切换能力包、状态筛选或清空搜索关键词。", "Try clearing filters or broadening the time window.")
              : model.L(
                "沙箱中的代理（如 Claude Code）调用内置宿主机 MCP 网关后，完整参数、路径改写、审批状态和返回结果（含截图）会自动记录在此。",
                "Built-in Host MCP calls from VM agents (Claude Code, etc.) will appear here automatically with full arguments, PathNAT rewrites, approvals, and results."
              )
          )
          .font(.caption)
          .foregroundStyle(NativePalette.textSecondary)
          .multilineTextAlignment(.center)
          .frame(maxWidth: 480)
        }

        if hasActiveFilters {
          Button(model.L("重置筛选", "Reset Filters")) {
            model.hostMCPPackFilter = ""
            model.hostMCPStatusFilter = nil
            model.hostMCPSearchText = ""
            model.refreshHostMCPTraces()
          }
          .buttonStyle(NativeSecondaryButtonStyle(compact: true))
        }
      }
      .frame(maxWidth: .infinity, minHeight: 240)
      .padding(24)
      .background(NativePalette.surface)
      .clipShape(RoundedRectangle(cornerRadius: NativeMetrics.cardRadius))
      .overlay(
        RoundedRectangle(cornerRadius: NativeMetrics.cardRadius)
          .strokeBorder(NativePalette.border, lineWidth: 1)
      )
    }

    // MARK: - Left Call List

    private var traceListColumn: some View {
      VStack(spacing: 0) {
        HStack {
          Text(model.L("调用记录", "Calls"))
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundStyle(NativePalette.textSecondary)
          Spacer()
          Text("\(model.hostMCPTraces.count)")
            .font(.caption2.monospacedDigit())
            .foregroundStyle(NativePalette.textTertiary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(NativePalette.surfaceSubtle.opacity(0.45))

        Divider()

        ScrollView(.vertical) {
          LazyVStack(spacing: 0) {
            ForEach(Array(model.hostMCPTraces.enumerated()), id: \.element.id) { idx, rec in
              let isSelected = selectedRecord?.id == rec.id
              traceRow(rec, isSelected: isSelected)
              if idx < model.hostMCPTraces.count - 1 {
                Divider().opacity(0.35).padding(.leading, 12)
              }
            }
          }
        }
      }
    }

    private func traceRow(_ rec: HostMCPTraceRecord, isSelected: Bool) -> some View {
      let approval = approvalDisplay(rec.approval)
      return Button {
        NativeMotion.run(NativeMotion.selection, reduceMotion: reduceMotion) {
          model.selectedHostMCPTraceId = rec.id
        }
      } label: {
        VStack(alignment: .leading, spacing: 5) {
          HStack(spacing: 6) {
            NativeStatusDot(color: statusColor(rec.status), size: 6)

            packBadge(rec.pack)

            Text(rec.toolName)
              .font(.system(size: 11.5, weight: .medium, design: .monospaced))
              .foregroundStyle(NativePalette.textPrimary)
              .lineLimit(1)
              .truncationMode(.tail)

            Spacer(minLength: 4)

            Text(Self.clockFormatter.string(from: rec.startedAt))
              .font(.system(size: 10, design: .monospaced))
              .foregroundStyle(NativePalette.textTertiary)
          }

          HStack(spacing: 6) {
            NativeBadge(text: approval.text, color: approval.color)

            if !rec.workspaceName.isEmpty {
              Text(rec.workspaceName)
                .font(.system(size: 10.5))
                .foregroundStyle(NativePalette.textSecondary)
                .lineLimit(1)
                .truncationMode(.tail)
            }

            if rec.resultMimeType?.hasPrefix("image/") == true {
              Image(systemName: "photo")
                .font(.system(size: 10))
                .foregroundStyle(NativePalette.accent)
            }

            Spacer(minLength: 4)

            if let ms = rec.durationMs {
              Text(formatDuration(ms))
                .font(.system(size: 10.5).monospacedDigit())
                .foregroundStyle(NativePalette.textSecondary)
            } else if rec.status == .running {
              Text("…")
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(NativePalette.accent)
            }

            if rec.resultBytes > 0 {
              Text(formatBytes(rec.resultBytes))
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(NativePalette.textTertiary)
            }
          }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(isSelected ? NativePalette.accentSubtle.opacity(0.65) : Color.clear)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
    }

    // MARK: - Right Detail Inspector

    @ViewBuilder
    private var detailColumn: some View {
      if let rec = selectedRecord {
        ScrollView(.vertical) {
          VStack(alignment: .leading, spacing: 14) {
            inspectorHeader(rec)

            if let err = rec.errorMessage, !err.isEmpty {
              errorBanner(err)
            }

            argumentsSection(rec)

            if !rec.pathRewritesIn.isEmpty || rec.pathRewritesOut > 0 {
              pathRewritesSection(rec)
            }

            resultSection(rec)
          }
          .padding(14)
          .frame(maxWidth: .infinity, alignment: .leading)
        }
      } else {
        VStack(spacing: 8) {
          Text(model.L("选择一条调用记录查看详情", "Select a call to inspect details"))
            .font(.caption)
            .foregroundStyle(NativePalette.textSecondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
      }
    }

    private func inspectorHeader(_ rec: HostMCPTraceRecord) -> some View {
      let approval = approvalDisplay(rec.approval)
      return VStack(alignment: .leading, spacing: 8) {
        HStack(alignment: .center, spacing: 8) {
          packBadge(rec.pack)

          Text(rec.toolName)
            .font(.system(size: 14, weight: .semibold, design: .monospaced))
            .foregroundStyle(NativePalette.textPrimary)
            .textSelection(.enabled)
            .lineLimit(1)
            .truncationMode(.middle)

          Spacer(minLength: 8)

          NativeBadge(
            text: rec.readOnly ? model.L("只读", "Read-only") : model.L("写入", "Mutating"),
            color: rec.readOnly ? NativePalette.info : NativePalette.warning
          )
          NativeBadge(text: statusLabel(rec.status), color: statusColor(rec.status))
          NativeBadge(text: approval.text, color: approval.color)
        }

        HStack(spacing: 12) {
          metaItem(label: model.L("时间", "Time"), value: Self.fullDateFormatter.string(from: rec.startedAt), monospaced: true)
          if let ms = rec.durationMs {
            metaItem(label: model.L("耗时", "Duration"), value: formatDuration(ms), monospaced: true)
          }
          if !rec.workspaceName.isEmpty {
            metaItem(label: model.L("项目", "Workspace"), value: rec.workspaceName, monospaced: false)
              .help(rec.workspacePath)
          }
          if let agent = rec.agent, !agent.isEmpty {
            let profileSuffix = (rec.profile?.isEmpty == false) ? " · \(rec.profile!)" : ""
            metaItem(label: model.L("代理", "Agent"), value: "\(agent)\(profileSuffix)", monospaced: false)
          }
          if rec.resultBytes > 0 {
            metaItem(label: model.L("大小", "Size"), value: formatBytes(rec.resultBytes), monospaced: true)
          }
        }
      }
      .padding(.bottom, 4)
    }

    private func metaItem(label: String, value: String, monospaced: Bool) -> some View {
      HStack(spacing: 4) {
        Text(label)
          .font(.system(size: 10.5))
          .foregroundStyle(NativePalette.textTertiary)
        Text(value)
          .font(monospaced ? .system(size: 10.5, design: .monospaced) : .system(size: 10.5, weight: .medium))
          .foregroundStyle(NativePalette.textSecondary)
          .lineLimit(1)
      }
    }

    private func errorBanner(_ message: String) -> some View {
      HStack(alignment: .top, spacing: 8) {
        PhosphorIcon(.warning, size: 13)
          .foregroundStyle(NativePalette.danger)
          .padding(.top, 1)

        Text(message)
          .font(.system(size: 11.5, design: .monospaced))
          .foregroundStyle(NativePalette.danger)
          .textSelection(.enabled)
          .frame(maxWidth: .infinity, alignment: .leading)

        Button {
          model.copyText(message, toastMessage: model.L("已复制错误信息", "Error copied"))
        } label: {
          PhosphorIcon(.copy, size: 12)
            .foregroundStyle(NativePalette.danger)
        }
        .buttonStyle(.plain)
        .help(model.L("复制错误", "Copy error"))
      }
      .padding(10)
      .background(
        NativePalette.dangerSubtle,
        in: RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
      )
      .overlay(
        RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
          .strokeBorder(NativePalette.danger.opacity(0.32), lineWidth: 1)
      )
    }

    private func argumentsSection(_ rec: HostMCPTraceRecord) -> some View {
      let formatted = prettyPrintedJSON(rec.argumentsJSON)
      return VStack(alignment: .leading, spacing: 6) {
        HStack {
          Text(model.L("参数 JSON", "Arguments"))
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundStyle(NativePalette.textSecondary)
          Spacer()
          Button {
            model.copyText(formatted, toastMessage: model.L("已复制参数 JSON", "Arguments copied"))
          } label: {
            HStack(spacing: 4) {
              PhosphorIcon(.copy, size: 11.5)
              Text(model.L("复制", "Copy"))
            }
          }
          .buttonStyle(NativeRowActionButtonStyle(subtle: true))
        }

        ScrollView([.vertical, .horizontal]) {
          Text(formatted.isEmpty ? "{}" : formatted)
            .font(.system(size: 11, design: .monospaced))
            .foregroundStyle(NativePalette.textPrimary)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
        }
        .frame(maxHeight: 160)
        .background(
          NativePalette.surfaceCode,
          in: RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
        )
        .overlay(
          RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
            .strokeBorder(NativePalette.border, lineWidth: 1)
        )
      }
    }

    private func pathRewritesSection(_ rec: HostMCPTraceRecord) -> some View {
      VStack(alignment: .leading, spacing: 6) {
        HStack(spacing: 8) {
          Text(model.L("PathNAT 路径改写", "PathNAT Rewrites"))
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundStyle(NativePalette.textSecondary)
          if !rec.pathRewritesIn.isEmpty {
            NativeBadge(
              text: model.L("入站 ×\(rec.pathRewritesIn.count)", "In ×\(rec.pathRewritesIn.count)"),
              color: NativePalette.accent
            )
          }
          if rec.pathRewritesOut > 0 {
            NativeBadge(
              text: model.L("出站 ×\(rec.pathRewritesOut)", "Out ×\(rec.pathRewritesOut)"),
              color: NativePalette.info
            )
          }
          Spacer()
        }

        VStack(alignment: .leading, spacing: 5) {
          ForEach(Array(rec.pathRewritesIn.enumerated()), id: \.offset) { _, rw in
            HStack(spacing: 6) {
              Text(rw.from)
                .foregroundStyle(NativePalette.textTertiary)
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
              Image(systemName: "arrow.right")
                .font(.system(size: 8.5))
                .foregroundStyle(NativePalette.textTertiary)
              Text(rw.to)
                .foregroundStyle(NativePalette.textPrimary)
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
            }
            .font(.system(size: 11, design: .monospaced))
          }

          if rec.pathRewritesIn.isEmpty && rec.pathRewritesOut > 0 {
            Text(
              model.L(
                "返回内容中已自动将 \(rec.pathRewritesOut) 处宿主机路径映射回容器路径。",
                "Mapped \(rec.pathRewritesOut) host path(s) back to container paths in the response."
              )
            )
            .font(.caption)
            .foregroundStyle(NativePalette.textSecondary)
          }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
          NativePalette.surfaceSubtle.opacity(0.5),
          in: RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
        )
        .overlay(
          RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
            .strokeBorder(NativePalette.border, lineWidth: 1)
        )
      }
    }

    private func resultSection(_ rec: HostMCPTraceRecord) -> some View {
      let isImage = rec.resultMimeType?.hasPrefix("image/") == true
      let displayText: String = {
        if loadedResultTraceId == rec.id, let full = loadedResultText {
          return full
        }
        return rec.resultPreview ?? ""
      }()

      return VStack(alignment: .leading, spacing: 6) {
        HStack(spacing: 8) {
          Text(model.L("返回结果", "Result"))
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundStyle(NativePalette.textSecondary)

          if let mime = rec.resultMimeType, !mime.isEmpty {
            NativeBadge(text: mime, color: NativePalette.textSecondary)
          }

          Spacer()

          if let blobPath = rec.fullResultBlobPath, !blobPath.isEmpty {
            Button {
              model.revealPath(blobPath)
            } label: {
              HStack(spacing: 4) {
                PhosphorIcon(.folderSimple, size: 11.5)
                Text(isImage ? model.L("在 Finder 中显示", "Reveal in Finder") : model.L("打开输出文件", "Reveal Output File"))
              }
            }
            .buttonStyle(NativeRowActionButtonStyle(subtle: true))
          }

          if !isImage && !displayText.isEmpty {
            Button {
              model.copyText(displayText, toastMessage: model.L("已复制调用结果", "Result copied"))
            } label: {
              HStack(spacing: 4) {
                PhosphorIcon(.copy, size: 11.5)
                Text(model.L("复制", "Copy"))
              }
            }
            .buttonStyle(NativeRowActionButtonStyle(subtle: true))
          }
        }

        if isImage {
          if let image = loadedScreenshot, loadedResultTraceId == rec.id {
            Button {
              showScreenshotSheet = true
            } label: {
              VStack(spacing: 6) {
                Image(nsImage: image)
                  .resizable()
                  .aspectRatio(contentMode: .fit)
                  .frame(maxWidth: .infinity, maxHeight: 260)
                  .clipShape(RoundedRectangle(cornerRadius: NativeMetrics.controlRadius))
                HStack(spacing: 5) {
                  Image(systemName: "magnifyingglass")
                    .font(.system(size: 10))
                  Text(model.L("点击放大预览截图", "Click to inspect full screenshot"))
                    .font(.caption2)
                }
                .foregroundStyle(NativePalette.textSecondary)
              }
              .padding(10)
              .frame(maxWidth: .infinity)
              .background(
                NativePalette.surfaceCode,
                in: RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
              )
              .overlay(
                RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
                  .strokeBorder(NativePalette.border, lineWidth: 1)
              )
            }
            .buttonStyle(.plain)
          } else {
            Text(
              rec.fullResultBlobPath == nil
                ? model.L("无可用的截图文件", "Screenshot blob unavailable")
                : model.L("正在加载截图…", "Loading screenshot…")
            )
            .font(.caption)
            .foregroundStyle(NativePalette.textTertiary)
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
              NativePalette.surfaceCode,
              in: RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
            )
          }
        }

        if !displayText.isEmpty {
          ScrollView([.vertical, .horizontal]) {
            Text(displayText)
              .font(.system(size: 11, design: .monospaced))
              .foregroundStyle(NativePalette.textPrimary)
              .textSelection(.enabled)
              .frame(maxWidth: .infinity, alignment: .leading)
              .padding(10)
          }
          .frame(minHeight: 80, maxHeight: 280)
          .background(
            NativePalette.surfaceCode,
            in: RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
          )
          .overlay(
            RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
              .strokeBorder(NativePalette.border, lineWidth: 1)
          )
        } else if !isImage {
          Text(
            rec.status == .running
              ? model.L("等待宿主机执行返回…", "Waiting for host execution result…")
              : model.L("（无文本输出）", "(No text output)")
          )
          .font(.caption)
          .foregroundStyle(NativePalette.textTertiary)
          .padding(12)
          .frame(maxWidth: .infinity, alignment: .leading)
          .background(
            NativePalette.surfaceCode,
            in: RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
          )
          .overlay(
            RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
              .strokeBorder(NativePalette.border, lineWidth: 1)
          )
        }
      }
    }

    private func screenshotPreviewSheet(record: HostMCPTraceRecord, image: NSImage) -> some View {
      VStack(spacing: 0) {
        HStack(spacing: 10) {
          packBadge(record.pack)
          Text(record.toolName)
            .font(.system(size: 13, weight: .semibold, design: .monospaced))
            .foregroundStyle(NativePalette.textPrimary)
          Spacer()
          if let blobPath = record.fullResultBlobPath {
            Button(model.L("在 Finder 中显示", "Reveal in Finder")) {
              model.revealPath(blobPath)
            }
            .buttonStyle(NativeSecondaryButtonStyle(compact: true))
          }
          Button(model.L("关闭", "Close")) {
            showScreenshotSheet = false
          }
          .buttonStyle(NativePrimaryButtonStyle(compact: true))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(NativePalette.surface)

        Divider()

        ScrollView([.vertical, .horizontal]) {
          Image(nsImage: image)
            .resizable()
            .aspectRatio(contentMode: .fit)
            .frame(maxWidth: 960, maxHeight: 680)
            .padding(16)
        }
        .frame(minWidth: 640, minHeight: 460)
        .background(NativePalette.canvas)
      }
    }

    // MARK: - Async Asset Loader

    private func loadResultAssets(for record: HostMCPTraceRecord?) async {
      guard let record else {
        loadedResultTraceId = nil
        loadedResultText = nil
        loadedScreenshot = nil
        return
      }
      let traceId = record.id
      let isImage = record.resultMimeType?.hasPrefix("image/") == true
      let blobPath = record.fullResultBlobPath

      if isImage {
        let imageData: Data? = await Task.detached(priority: .userInitiated) {
          guard let blobPath, !blobPath.isEmpty else { return nil }
          return try? Data(contentsOf: URL(fileURLWithPath: blobPath))
        }.value
        guard !Task.isCancelled else { return }
        loadedResultTraceId = traceId
        loadedScreenshot = imageData.flatMap(NSImage.init(data:))
        loadedResultText = record.resultPreview
      } else {
        let fullText: String? = await Task.detached(priority: .userInitiated) {
          HostMCPTraceStore.shared.readFullResultText(for: record)
        }.value
        guard !Task.isCancelled else { return }
        loadedResultTraceId = traceId
        loadedScreenshot = nil
        loadedResultText = fullText
      }
    }

    // MARK: - Formatting & Badges

    private func packDisplayName(_ pack: String) -> String {
      let trimmed = pack.trimmingCharacters(in: .whitespacesAndNewlines)
      let lower = trimmed.lowercased()
      if let builtIn = HostMCPPack(rawValue: lower) {
        return builtIn.displayName
      }
      switch lower {
      case "cli":
        return "CLI"
      case HostMCPExtensionPresetCatalog.terminalBrowserGroup, "terminal_browser":
        return "Terminal Browser"
      case "chrome_devtools", "chrome-devtools":
        return "Chrome DevTools"
      case "xcode_ide", "xcode-ide":
        return "Xcode IDE"
      case "custom":
        return model.L("自定义", "Custom")
      case "external":
        return model.L("外部 MCP", "External")
      default:
        let words = trimmed
          .split(whereSeparator: { $0 == "_" || $0 == "-" || $0.isWhitespace })
          .map { segment -> String in
            let s = String(segment)
            if Self.uppercasePackTokens.contains(s.lowercased()) {
              return s.uppercased()
            }
            return s.prefix(1).uppercased() + s.dropFirst()
          }
        return words.isEmpty ? trimmed : words.joined(separator: " ")
      }
    }

    private func packColor(_ pack: String) -> Color {
      let lower = pack.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
      switch lower {
      case "git":
        return NativePalette.seriesTokens
      case "xcode":
        return NativePalette.accent
      case "device":
        return NativePalette.seriesSkills
      case "browser":
        return NativePalette.info
      case "cli":
        return NativePalette.enji
      case HostMCPExtensionPresetCatalog.terminalBrowserGroup, "terminal_browser":
        return NativePalette.agentCodex
      case "chrome_devtools", "chrome-devtools":
        return NativePalette.agentAntigravity
      case "xcode_ide", "xcode-ide":
        return NativePalette.agentCopilot
      case "custom":
        return NativePalette.agentClaude
      default:
        guard !lower.isEmpty else { return NativePalette.textSecondary }
        var hash: UInt64 = 14695981039346656037
        for byte in lower.utf8 {
          hash ^= UInt64(byte)
          hash &*= 1099511628211
        }
        return Self.dynamicPackPalette[Int(hash % UInt64(Self.dynamicPackPalette.count))]
      }
    }

    private func packBadge(_ pack: String) -> some View {
      let color = packColor(pack)
      return Text(packDisplayName(pack))
        .font(.system(size: 9.5, weight: .semibold))
        .foregroundStyle(color)
        .lineLimit(1)
        .fixedSize(horizontal: true, vertical: false)
        .padding(.horizontal, 5.5)
        .padding(.vertical, 1.5)
        .background(
          color.opacity(0.11),
          in: RoundedRectangle(cornerRadius: NativeMetrics.badgeRadius)
        )
    }

    private func statusColor(_ status: HostMCPCallStatus) -> Color {
      switch status {
      case .ok: return NativePalette.success
      case .error: return NativePalette.danger
      case .denied: return NativePalette.warning
      case .running: return NativePalette.accent
      case .cancelled: return NativePalette.textTertiary
      }
    }

    private func statusLabel(_ status: HostMCPCallStatus) -> String {
      switch status {
      case .ok: return model.L("成功", "OK")
      case .error: return model.L("错误", "Error")
      case .denied: return model.L("已拒绝", "Denied")
      case .running: return model.L("运行中", "Running")
      case .cancelled: return model.L("已取消", "Cancelled")
      }
    }

    private func approvalDisplay(_ outcome: HostMCPApprovalOutcome) -> (text: String, color: Color) {
      switch outcome {
      case .autoReadOnly:
        return (model.L("自动只读", "Auto R/O"), NativePalette.info)
      case .policyAllow:
        return (model.L("策略允许", "Policy"), NativePalette.success)
      case .once:
        return (model.L("单次", "Once"), NativePalette.textSecondary)
      case .session:
        return (model.L("本会话", "Session"), NativePalette.accent)
      case .always:
        return (model.L("永久", "Always"), NativePalette.success)
      case .deny:
        return (model.L("已拒绝", "Denied"), NativePalette.danger)
      }
    }

    private func formatDuration(_ ms: Int) -> String {
      if ms >= 1000 {
        return String(format: "%.2fs", Double(ms) / 1000.0)
      }
      return "\(ms) ms"
    }

    private func formatBytes(_ bytes: Int) -> String {
      if bytes < 1024 { return "\(bytes) B" }
      let kb = Double(bytes) / 1024.0
      if kb < 1024 { return String(format: "%.1f KB", kb) }
      return String(format: "%.1f MB", kb / 1024.0)
    }

    private func prettyPrintedJSON(_ raw: String) -> String {
      let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !trimmed.isEmpty,
        let data = trimmed.data(using: .utf8),
        let obj = try? JSONSerialization.jsonObject(with: data),
        let pretty = try? JSONSerialization.data(
          withJSONObject: obj,
          options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        ),
        let str = String(data: pretty, encoding: .utf8)
      else {
        return raw
      }
      return str
    }
  }
#endif
