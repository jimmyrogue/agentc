#if os(macOS) && canImport(SwiftUI) && canImport(AppKit)
  import AgentIsolation
  import AppKit
  import SwiftUI

  struct NativeHostMCPTracesView: View {
    @Bindable var model: NativeAppModel
    @State private var containerWidth: CGFloat = 960
    @State private var loadedResultText: String? = nil
    @State private var loadedResultTraceId: String? = nil
    @State private var loadedScreenshot: NSImage? = nil
    @State private var showScreenshotSheet = false
    @State private var searchDebounceTask: Task<Void, Never>? = nil
    @State private var discoveredExtraPacks: Set<String> = []
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let builtInPackIds: Set<String> = Set(HostMCPPack.allCases.map(\.rawValue))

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
        if !model.hostMCPTraces.isEmpty || hasActiveFilters {
          filterStrip
        }

        if model.hostMCPTraces.isEmpty {
          emptyStateCard
        } else if containerWidth >= 740 {
          HStack(spacing: 0) {
            traceListColumn
              .frame(minWidth: 280, idealWidth: 340, maxWidth: 380)
            NativeDivider()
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
      HStack(spacing: 8) {
        HStack(spacing: 6) {
          statusChip(nil, title: model.L("全部", "All"))
          statusChip(.error, title: model.L("错误", "Errors"))
          statusChip(.denied, title: model.L("已拒绝", "Denied"))
        }

        Spacer(minLength: 8)

        NativeDropdown(
          selection: Binding(
            get: { model.hostMCPPackFilter },
            set: { pack in
              model.hostMCPPackFilter = pack
              model.refreshHostMCPTraces()
            }
          ),
          options: packOptions,
          dialogTitle: model.L("工具", "Tools")
        )
        .frame(width: 164)

        NativeSearchField(
          placeholder: model.L("搜索", "Search"),
          text: $model.hostMCPSearchText
        )
        .frame(width: 190)

        Button {
          discoveredExtraPacks.removeAll()
          model.clearHostMCPTraces()
        } label: {
          PhosphorIcon(.trash, size: .md)
        }
        .buttonStyle(NativeIconButtonStyle())
        .disabled(model.hostMCPTraces.isEmpty)
        .help(model.L("清空记录", "Clear Activity"))
      }
    }

    private var packOptions: [NativeDropdown<String>.Option] {
      let builtIn = HostMCPPack.allCases.map { (id: $0.rawValue, name: $0.displayName) }
      let extra = extraPackIds.map { (id: $0, name: packDisplayName($0)) }
      return [.init(value: "", title: model.L("全部工具", "All Tools"))]
        + (builtIn + extra).map { pack in
          let count = packCounts[pack.id] ?? 0
          return .init(value: pack.id, title: count > 0 ? "\(pack.name) (\(count))" : pack.name)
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
      NativeSection {
        NativeEmptyState(
          icon: "network",
          title: hasActiveFilters ? model.L("无匹配", "No matches") : model.L("还没有调用", "No calls yet"),
          subtitle: hasActiveFilters
            ? nil : model.L("AI 使用 Mac 工具时会记录在这里。", "When AI uses a tool on your Mac, it shows up here."),
          secondaryTitle: hasActiveFilters ? model.L("清除筛选", "Clear Filters") : nil,
          secondaryAction: hasActiveFilters
            ? {
              model.hostMCPPackFilter = ""
              model.hostMCPStatusFilter = nil
              model.hostMCPSearchText = ""
              model.refreshHostMCPTraces()
            } : nil
        )
      }
    }

    // MARK: - Left Call List

    private var traceListColumn: some View {
      VStack(spacing: 0) {
        ScrollView(.vertical) {
          LazyVStack(spacing: 0) {
            ForEach(Array(model.hostMCPTraces.enumerated()), id: \.element.id) { idx, rec in
              let isSelected = selectedRecord?.id == rec.id
              traceRow(rec, isSelected: isSelected)
              if idx < model.hostMCPTraces.count - 1 {
                NativeDivider().opacity(0.35).padding(.leading, 12)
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
        HStack(alignment: .firstTextBaseline, spacing: 8) {
          NativeStatusDot(color: statusColor(rec.status))
            .alignmentGuide(.firstTextBaseline) { $0[.bottom] + 2 }

          VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
              Text(rec.toolName)
                .font(.ui(.callout, .medium, mono: true))
                .foregroundStyle(NativePalette.textPrimary)
                .lineLimit(1)
                .truncationMode(.tail)

              Spacer(minLength: 4)

              Text(Self.clockFormatter.string(from: rec.startedAt))
                .font(.ui(.subheadline).monospacedDigit())
                .foregroundStyle(NativePalette.textTertiary)
            }

            HStack(spacing: 6) {
              packBadge(rec.pack)
              NativeBadge(text: approval.text, color: approval.color)

              if !rec.workspaceName.isEmpty {
                Text(rec.workspaceName)
                  .font(.ui(.subheadline))
                  .foregroundStyle(NativePalette.textSecondary)
                  .lineLimit(1)
                  .truncationMode(.tail)
              }

              if rec.resultMimeType?.hasPrefix("image/") == true {
                PhosphorIcon(.image, size: .sm)
                  .foregroundStyle(NativePalette.iconMuted)
              }

              Spacer(minLength: 4)

              if let outcome = traceOutcomeText(rec) {
                Text(outcome)
                  .font(.ui(.subheadline).monospacedDigit())
                  .foregroundStyle(NativePalette.textTertiary)
                  .lineLimit(1)
                  .fixedSize()
              }
            }
          }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(isSelected ? NativePalette.accentSubtle.opacity(0.65) : Color.clear)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
    }

    /// "1.2s · 4 KB", or "Running" while the call is open.
    private func traceOutcomeText(_ rec: HostMCPTraceRecord) -> String? {
      var parts: [String] = []
      if let ms = rec.durationMs {
        parts.append(formatDuration(ms))
      } else if rec.status == .running {
        parts.append(statusLabel(rec.status))
      }
      if rec.resultBytes > 0 {
        parts.append(formatBytes(rec.resultBytes))
      }
      return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    // MARK: - Right Detail Inspector

    @ViewBuilder
    private var detailColumn: some View {
      if let rec = selectedRecord {
        ScrollView(.vertical) {
          VStack(alignment: .leading, spacing: 16) {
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
          .padding(16)
          .frame(maxWidth: .infinity, alignment: .leading)
        }
      } else {
        VStack(spacing: 8) {
          Text(model.L("选择一条记录", "Select a call"))
            .font(.ui(.subheadline))
            .foregroundStyle(NativePalette.textSecondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
      }
    }

    private func inspectorHeader(_ rec: HostMCPTraceRecord) -> some View {
      let approval = approvalDisplay(rec.approval)
      return VStack(alignment: .leading, spacing: 8) {
        Text(rec.toolName)
          .font(.ui(.heading, .semibold, mono: true))
          .foregroundStyle(NativePalette.textPrimary)
          .textSelection(.enabled)
          .lineLimit(1)
          .truncationMode(.middle)

        HStack(spacing: 6) {
          NativeBadge(text: statusLabel(rec.status), color: statusColor(rec.status))
          packBadge(rec.pack)
          NativeBadge(
            text: rec.readOnly ? model.L("只读", "Read-only") : model.L("写入", "Write"),
            color: rec.readOnly ? NativePalette.textSecondary : NativePalette.warning
          )
          NativeBadge(text: approval.text, color: approval.color)
        }

        FlowTokenWrap(spacing: 16, rowSpacing: 4) {
          metaItem(label: model.L("时间", "Time"), value: Self.fullDateFormatter.string(from: rec.startedAt))
          if let ms = rec.durationMs {
            metaItem(label: model.L("耗时", "Duration"), value: formatDuration(ms))
          }
          if !rec.workspaceName.isEmpty {
            metaItem(label: model.L("项目", "Project"), value: rec.workspaceName)
              .help(rec.workspacePath)
          }
          if let agent = rec.agent, !agent.isEmpty {
            let profileSuffix = (rec.profile?.isEmpty == false) ? " · \(rec.profile!)" : ""
            metaItem(label: model.L("代理", "Agent"), value: "\(agent)\(profileSuffix)")
          }
          if rec.resultBytes > 0 {
            metaItem(label: model.L("大小", "Size"), value: formatBytes(rec.resultBytes))
          }
        }
      }
      .padding(.bottom, 4)
    }

    private func metaItem(label: String, value: String) -> some View {
      HStack(spacing: 4) {
        Text(label)
          .font(.ui(.subheadline))
          .foregroundStyle(NativePalette.textTertiary)
        Text(value)
          .font(.ui(.subheadline, .medium).monospacedDigit())
          .foregroundStyle(NativePalette.textSecondary)
      }
      .lineLimit(1)
    }

    private func errorBanner(_ message: String) -> some View {
      HStack(alignment: .top, spacing: 8) {
        PhosphorIcon(.warning, size: .md)
          .foregroundStyle(NativePalette.danger)
          .padding(.top, 1)

        Text(message)
          .font(.ui(.callout, mono: true))
          .foregroundStyle(NativePalette.danger)
          .textSelection(.enabled)
          .frame(maxWidth: .infinity, alignment: .leading)

        Button {
          model.copyText(message, toastMessage: model.L("已复制", "Copied"))
        } label: {
          PhosphorIcon(.copy, size: .sm)
            .foregroundStyle(NativePalette.danger)
        }
        .buttonStyle(.plain)
        .help(model.L("复制", "Copy"))
      }
      .padding(12)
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
          Text(model.L("参数", "Arguments"))
            .font(.ui(.callout, .semibold))
            .foregroundStyle(NativePalette.textSecondary)
          Spacer()
          Button {
            model.copyText(formatted, toastMessage: model.L("已复制", "Copied"))
          } label: {
            NativeButtonLabel(model.L("复制", "Copy"), symbol: .copy)
          }
          .buttonStyle(NativeRowActionButtonStyle(subtle: true))
        }

        ScrollView([.vertical, .horizontal]) {
          Text(formatted.isEmpty ? "{}" : formatted)
            .font(.ui(.subheadline, mono: true))
            .foregroundStyle(NativePalette.textPrimary)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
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
          Text(model.L("路径改写", "Path rewrites"))
            .font(.ui(.callout, .semibold))
            .foregroundStyle(NativePalette.textSecondary)
          if !rec.pathRewritesIn.isEmpty {
            NativeBadge(
              text: model.L("入 \(rec.pathRewritesIn.count)", "In \(rec.pathRewritesIn.count)"),
              color: NativePalette.accent
            )
          }
          if rec.pathRewritesOut > 0 {
            NativeBadge(
              text: model.L("出 \(rec.pathRewritesOut)", "Out \(rec.pathRewritesOut)"),
              color: NativePalette.accent
            )
          }
          Spacer()
        }

        VStack(alignment: .leading, spacing: 6) {
          ForEach(Array(rec.pathRewritesIn.enumerated()), id: \.offset) { _, rw in
            HStack(spacing: 6) {
              Text(rw.from)
                .foregroundStyle(NativePalette.textTertiary)
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
              PhosphorIcon(.arrowRight, size: .xs)
                .foregroundStyle(NativePalette.textTertiary)
              Text(rw.to)
                .foregroundStyle(NativePalette.textPrimary)
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
            }
            .font(.ui(.subheadline, mono: true))
          }

          if rec.pathRewritesIn.isEmpty && rec.pathRewritesOut > 0 {
            Text(
              model.L("结果中的 Mac 路径已换成沙箱路径", "Mac paths in the result were changed to sandbox paths")
            )
            .font(.ui(.subheadline))
            .foregroundStyle(NativePalette.textSecondary)
          }
        }
        .padding(12)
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
          Text(model.L("结果", "Result"))
            .font(.ui(.callout, .semibold))
            .foregroundStyle(NativePalette.textSecondary)

          if let mime = rec.resultMimeType, !mime.isEmpty {
            NativeBadge(text: mime, color: NativePalette.textSecondary)
          }

          Spacer()

          if let blobPath = rec.fullResultBlobPath, !blobPath.isEmpty {
            Button {
              model.revealPath(blobPath)
            } label: {
              NativeButtonLabel(model.L("在访达中显示", "Reveal in Finder"), symbol: .folderSimple)
            }
            .buttonStyle(NativeRowActionButtonStyle(subtle: true))
          }

          if !isImage && !displayText.isEmpty {
            Button {
              model.copyText(displayText, toastMessage: model.L("已复制", "Copied"))
            } label: {
              NativeButtonLabel(model.L("复制", "Copy"), symbol: .copy)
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
              }
              .padding(12)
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
                ? model.L("截图已不存在", "Screenshot no longer available")
                : model.L("加载中…", "Loading…")
            )
            .font(.ui(.subheadline))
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
              .font(.ui(.subheadline, mono: true))
              .foregroundStyle(NativePalette.textPrimary)
              .textSelection(.enabled)
              .frame(maxWidth: .infinity, alignment: .leading)
              .padding(12)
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
              ? model.L("运行中…", "Running…")
              : model.L("无输出", "No output")
          )
          .font(.ui(.subheadline))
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
        NativeDialogHeader(
          record.toolName,
          onClose: { showScreenshotSheet = false },
          trailing: {
            if let blobPath = record.fullResultBlobPath {
              Button(model.L("在访达中显示", "Reveal in Finder")) {
                model.revealPath(blobPath)
              }
              .buttonStyle(NativeRowActionButtonStyle(subtle: true))
            }
          }
        )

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
        return model.L("外部", "External")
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

    private func packBadge(_ pack: String) -> some View {
      NativeBadge(text: packDisplayName(pack), color: NativePalette.textSecondary)
        .fixedSize(horizontal: true, vertical: false)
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
        return (model.L("自动", "Auto"), NativePalette.textSecondary)
      case .policyAllow:
        return (model.L("规则", "Rule"), NativePalette.success)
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
