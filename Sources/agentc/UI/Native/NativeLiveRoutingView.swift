#if os(macOS) && canImport(SwiftUI) && canImport(AppKit)
  import AgentIsolation
  import SwiftUI

  struct LiveRoutingAnchorKey: PreferenceKey {
    static var defaultValue: [String: Anchor<CGRect>] { [:] }

    static func reduce(
      value: inout [String: Anchor<CGRect>],
      nextValue: () -> [String: Anchor<CGRect>]
    ) {
      value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
  }

  private struct CubicCurve {
    let p0: CGPoint
    let p1: CGPoint
    let p2: CGPoint
    let p3: CGPoint

    func point(at rawT: CGFloat) -> CGPoint {
      let t = max(0, min(1, rawT))
      let u = 1 - t
      let uu = u * u
      let tt = t * t
      let uuu = uu * u
      let ttt = tt * t
      let x = uuu * p0.x + 3 * uu * t * p1.x + 3 * u * tt * p2.x + ttt * p3.x
      let y = uuu * p0.y + 3 * uu * t * p1.y + 3 * u * tt * p2.y + ttt * p3.y
      return CGPoint(x: x, y: y)
    }

    func path() -> Path {
      var p = Path()
      p.move(to: p0)
      p.addCurve(to: p3, control1: p1, control2: p2)
      return p
    }
  }

  struct LiveRoutingParticleCanvas: View {
    let anchors: [String: Anchor<CGRect>]
    let snapshot: LiveFlowStageSnapshot
    let pinnedID: String?
    let reduceMotion: Bool
    let isPaused: Bool
    let isReplaying: Bool
    var compact: Bool = false

    private var needsAnimation: Bool {
      !reduceMotion && !isPaused && (!snapshot.animatingRecords.isEmpty || isReplaying)
    }

    private var frameInterval: TimeInterval {
      if isReplaying { return 1.0 / 60.0 }
      let now = Date()
      let hasFastComet = snapshot.animatingRecords.contains { rec in
        switch rec.phase {
        case .started, .forwarding:
          return now.timeIntervalSince(rec.startedAt) < 0.65
        case .responding, .done, .blocked, .failed:
          return true
        }
      }
      return hasFastComet ? (1.0 / 60.0) : (1.0 / 12.0)
    }

    var body: some View {
      GeometryReader { proxy in
        if needsAnimation {
          TimelineView(.animation(minimumInterval: frameInterval)) { timeline in
            canvasView(proxy: proxy, now: timeline.date)
          }
        } else {
          canvasView(proxy: proxy, now: snapshot.generatedAt)
        }
      }
      .allowsHitTesting(false)
    }

    private func canvasView(proxy: GeometryProxy, now: Date) -> some View {
      Canvas { context, _ in
        guard let hubAnchor = anchors["live-hub"] else { return }
        let hubRect = proxy[hubAnchor]
        guard hubRect.width > 0 else { return }

        let focused = snapshot.focusedRecord

        var activeSourceTone: [String: Color] = [:]
        var activeTargetTone: [String: Color] = [:]
        for rec in snapshot.animatingRecords {
          let tone = wireTone(for: rec, now: now)
          if activeSourceTone[rec.sourceKey] == nil || rec.isFailedOrBlocked {
            activeSourceTone[rec.sourceKey] = tone
          }
          if activeTargetTone[rec.targetKey] == nil || rec.isFailedOrBlocked {
            activeTargetTone[rec.targetKey] = tone
          }
        }

        var hubLeftLit: Color? = nil
        var hubRightLit: Color? = nil

        for src in snapshot.sources {
          guard let a = anchors[src.id] else { continue }
          let rect = proxy[a]
          guard rect.width > 0 else { continue }
          let curve = makeWire(from: rect, to: hubRect)
          let isFocused = focused?.sourceKey == src.id
          let activeTone = activeSourceTone[src.id]

          if let tone = activeTone {
            context.stroke(
              curve.path(),
              with: .color(tone.opacity(0.38)),
              style: StrokeStyle(lineWidth: compact ? 1.15 : 1.35, lineCap: .round)
            )
            drawPortDot(context: &context, at: curve.p0, color: tone.opacity(0.85))
            hubLeftLit = tone
          } else if isFocused {
            let tone = (focused?.isFailedOrBlocked == true) ? NativePalette.danger : NativePalette.accent
            context.stroke(
              curve.path(),
              with: .color(tone.opacity(0.45)),
              style: StrokeStyle(lineWidth: compact ? 1.1 : 1.25, lineCap: .round)
            )
            drawPortDot(context: &context, at: curve.p0, color: tone.opacity(0.75))
            if hubLeftLit == nil { hubLeftLit = tone.opacity(0.75) }
          } else {
            context.stroke(
              curve.path(),
              with: .color(NativePalette.borderStrong.opacity(0.32)),
              style: StrokeStyle(lineWidth: compact ? 0.85 : 1.0, lineCap: .round)
            )
            drawPortDot(context: &context, at: curve.p0, color: NativePalette.borderStrong.opacity(0.5))
          }
        }

        for target in snapshot.targets {
          guard let a = anchors[target.id] else { continue }
          let rect = proxy[a]
          guard rect.width > 0 else { continue }
          let curve = makeWire(from: hubRect, to: rect)
          let isFocused = focused?.targetKey == target.id
          let activeTone = activeTargetTone[target.id]

          if let tone = activeTone {
            context.stroke(
              curve.path(),
              with: .color(tone.opacity(0.38)),
              style: StrokeStyle(lineWidth: compact ? 1.15 : 1.35, lineCap: .round)
            )
            drawPortDot(context: &context, at: curve.p3, color: tone.opacity(0.85))
            hubRightLit = tone
          } else if isFocused {
            let tone = (focused?.isFailedOrBlocked == true) ? NativePalette.danger : NativePalette.accent
            context.stroke(
              curve.path(),
              with: .color(tone.opacity(0.45)),
              style: StrokeStyle(lineWidth: compact ? 1.1 : 1.25, lineCap: .round)
            )
            drawPortDot(context: &context, at: curve.p3, color: tone.opacity(0.75))
            if hubRightLit == nil { hubRightLit = tone.opacity(0.75) }
          } else {
            context.stroke(
              curve.path(),
              with: .color(NativePalette.borderStrong.opacity(0.32)),
              style: StrokeStyle(lineWidth: compact ? 0.85 : 1.0, lineCap: .round)
            )
            drawPortDot(context: &context, at: curve.p3, color: NativePalette.borderStrong.opacity(0.5))
          }
        }

        if !snapshot.sources.isEmpty {
          drawPortDot(
            context: &context,
            at: CGPoint(x: hubRect.minX, y: hubRect.midY),
            color: hubLeftLit ?? NativePalette.borderStrong.opacity(0.5)
          )
        }
        if !snapshot.targets.isEmpty {
          drawPortDot(
            context: &context,
            at: CGPoint(x: hubRect.maxX, y: hubRect.midY),
            color: hubRightLit ?? NativePalette.borderStrong.opacity(0.5)
          )
        }

        for rec in snapshot.animatingRecords {
          guard let srcAnchor = anchors[rec.sourceKey] else { continue }
          let srcRect = proxy[srcAnchor]
          guard srcRect.width > 0 else { continue }

          let legIn = makeWire(from: srcRect, to: hubRect)
          let dstRect: CGRect? = anchors[rec.targetKey].map { proxy[$0] }.flatMap { $0.width > 0 ? $0 : nil }
          let legOut: CubicCurve? = dstRect.map { makeWire(from: hubRect, to: $0) }

          switch rec.phase {
          case .started, .forwarding:
            guard let legOut else { continue }
            let elapsed = max(0, now.timeIntervalSince(rec.startedAt))
            let outboundDuration: TimeInterval = 0.58
            if reduceMotion {
              drawBreathingNode(context: &context, at: legOut.p3, color: NativePalette.accent, intensity: 0.75)
            } else if elapsed < outboundDuration {
              let p = CGFloat(elapsed / outboundDuration)
              drawThroughHubJourney(
                context: &context,
                legIn: legIn,
                legOut: legOut,
                hubRect: hubRect,
                progress: p,
                reversed: false,
                color: NativePalette.accent
              )
            } else {
              let wave = (sin(now.timeIntervalSinceReferenceDate * (.pi * 2 / 1.4)) + 1) * 0.5
              drawBreathingNode(
                context: &context,
                at: legOut.p3,
                color: NativePalette.accent,
                intensity: 0.45 + 0.55 * wave
              )
            }

          case .responding:
            guard let legOut else { continue }
            let t = now.timeIntervalSinceReferenceDate
            let wave = (sin(t * (.pi * 2 / 1.3)) + 1) * 0.5
            drawBreathingNode(
              context: &context,
              at: legOut.p3,
              color: NativePalette.success,
              intensity: 0.50 + 0.50 * wave
            )
            if !reduceMotion {
              let cycle = CGFloat((t.truncatingRemainder(dividingBy: 1.15)) / 1.15)
              drawThroughHubJourney(
                context: &context,
                legIn: legIn,
                legOut: legOut,
                hubRect: hubRect,
                progress: cycle,
                reversed: true,
                color: NativePalette.success
              )
            }

          case .done:
            guard let legOut, let ended = rec.endedAt, !reduceMotion else { continue }
            let totalDuration = max(0, ended.timeIntervalSince(rec.startedAt))
            if totalDuration < 0.32 {
              let elapsed = max(0, now.timeIntervalSince(rec.startedAt))
              let outDur: TimeInterval = rec.cacheHit ? 0.28 : 0.34
              let retDur: TimeInterval = rec.cacheHit ? 0.38 : 0.48
              if elapsed < outDur {
                drawThroughHubJourney(
                  context: &context,
                  legIn: legIn,
                  legOut: legOut,
                  hubRect: hubRect,
                  progress: CGFloat(elapsed / outDur),
                  reversed: false,
                  color: NativePalette.accent
                )
              } else if elapsed < outDur + retDur {
                drawThroughHubJourney(
                  context: &context,
                  legIn: legIn,
                  legOut: legOut,
                  hubRect: hubRect,
                  progress: CGFloat((elapsed - outDur) / retDur),
                  reversed: true,
                  color: NativePalette.success
                )
              }
            } else {
              let sinceEnd = max(0, now.timeIntervalSince(ended))
              let retDur: TimeInterval = 0.78
              guard sinceEnd <= retDur else { continue }
              drawThroughHubJourney(
                context: &context,
                legIn: legIn,
                legOut: legOut,
                hubRect: hubRect,
                progress: CGFloat(sinceEnd / retDur),
                reversed: true,
                color: NativePalette.success
              )
            }

          case .blocked:
            guard let ended = rec.endedAt, !reduceMotion else { continue }
            let sinceEnd = max(0, now.timeIntervalSince(ended))
            let dur: TimeInterval = 0.72
            guard sinceEnd <= dur else { continue }
            let eased = easeInOutCubic(CGFloat(sinceEnd / dur))
            let headT = 1.0 - eased
            let edgeFade = endpointFade(eased)
            drawComet(
              context: &context,
              curve: legIn,
              headT: headT,
              reversed: true,
              color: NativePalette.danger,
              alpha: edgeFade
            )

          case .failed:
            guard let ended = rec.endedAt, !reduceMotion else { continue }
            let sinceEnd = max(0, now.timeIntervalSince(ended))
            let dur: TimeInterval = 0.85
            guard sinceEnd <= dur else { continue }
            if let legOut {
              drawThroughHubJourney(
                context: &context,
                legIn: legIn,
                legOut: legOut,
                hubRect: hubRect,
                progress: CGFloat(sinceEnd / dur),
                reversed: true,
                color: NativePalette.danger
              )
            } else {
              let eased = easeInOutCubic(CGFloat(sinceEnd / dur))
              drawComet(
                context: &context,
                curve: legIn,
                headT: 1.0 - eased,
                reversed: true,
                color: NativePalette.danger,
                alpha: endpointFade(eased)
              )
            }
          }
        }
      }
    }

    private func wireTone(for rec: LiveFlowRecord, now: Date) -> Color {
      if rec.isFailedOrBlocked { return NativePalette.danger }
      switch rec.phase {
      case .started, .forwarding:
        return NativePalette.accent
      case .responding:
        return NativePalette.success
      case .done:
        if let ended = rec.endedAt, ended.timeIntervalSince(rec.startedAt) < 0.32 {
          let outDur: TimeInterval = rec.cacheHit ? 0.28 : 0.34
          return now.timeIntervalSince(rec.startedAt) < outDur ? NativePalette.accent : NativePalette.success
        }
        return NativePalette.success
      case .blocked, .failed:
        return NativePalette.danger
      }
    }

    private func makeWire(from: CGRect, to: CGRect) -> CubicCurve {
      let start = CGPoint(x: from.maxX, y: from.midY)
      let end = CGPoint(x: to.minX, y: to.midY)
      let dx = max(12, abs(end.x - start.x))
      let span = dx * 0.48
      return CubicCurve(
        p0: start,
        p1: CGPoint(x: start.x + span, y: start.y),
        p2: CGPoint(x: end.x - span, y: end.y),
        p3: end
      )
    }

    private func easeInOutCubic(_ raw: CGFloat) -> CGFloat {
      let p = max(0, min(1, raw))
      return p < 0.5 ? 4 * p * p * p : 1 - pow(-2 * p + 2, 3) / 2
    }

    private func endpointFade(_ t: CGFloat) -> Double {
      let fadeIn = min(1.0, Double(t) / 0.08)
      let fadeOut = min(1.0, Double(1.0 - t) / 0.10)
      return max(0, min(fadeIn, fadeOut))
    }

    private func drawThroughHubJourney(
      context: inout GraphicsContext,
      legIn: CubicCurve,
      legOut: CubicCurve,
      hubRect: CGRect,
      progress rawP: CGFloat,
      reversed: Bool,
      color: Color
    ) {
      let p = max(0, min(1, rawP))
      let firstLeg = reversed ? legOut : legIn
      let secondLeg = reversed ? legIn : legOut

      if p < 0.48 {
        let local = easeInOutCubic(p / 0.48)
        let headT = reversed ? (1.0 - local) : local
        let alpha = endpointFade(local)
        drawComet(
          context: &context,
          curve: firstLeg,
          headT: headT,
          reversed: reversed,
          color: color,
          alpha: alpha
        )
      }

      if p >= 0.40 && p <= 0.60 {
        let mid = 1.0 - abs(Double(p) - 0.50) / 0.10
        let entryPt = CGPoint(x: reversed ? hubRect.maxX : hubRect.minX, y: hubRect.midY)
        let exitPt = CGPoint(x: reversed ? hubRect.minX : hubRect.maxX, y: hubRect.midY)
        drawBreathingNode(context: &context, at: entryPt, color: color, intensity: mid * 0.65)
        drawBreathingNode(context: &context, at: exitPt, color: color, intensity: mid * 0.65)
      }

      if p > 0.52 {
        let local = easeInOutCubic((p - 0.52) / 0.48)
        let headT = reversed ? (1.0 - local) : local
        let alpha = endpointFade(local)
        drawComet(
          context: &context,
          curve: secondLeg,
          headT: headT,
          reversed: reversed,
          color: color,
          alpha: alpha
        )
      }
    }

    private func drawComet(
      context: inout GraphicsContext,
      curve: CubicCurve,
      headT: CGFloat,
      reversed: Bool,
      color: Color,
      alpha: Double
    ) {
      guard alpha > 0.01 else { return }
      let segments = 8
      let tailSpan: CGFloat = compact ? 0.24 : 0.22
      let baseWidth: CGFloat = compact ? 2.0 : 2.5

      for i in 0..<segments {
        let f0 = CGFloat(i) / CGFloat(segments)
        let f1 = CGFloat(i + 1) / CGFloat(segments)
        let t0 = reversed ? min(1, headT + f0 * tailSpan) : max(0, headT - f0 * tailSpan)
        let t1 = reversed ? min(1, headT + f1 * tailSpan) : max(0, headT - f1 * tailSpan)
        if abs(t1 - t0) < 0.0005 { continue }

        var seg = Path()
        seg.move(to: curve.point(at: t0))
        seg.addLine(to: curve.point(at: t1))

        let decay = pow(1.0 - Double(f0), 1.8)
        let segAlpha = 0.58 * decay * alpha
        let segWidth = max(0.5, baseWidth * CGFloat(1.0 - f0 * 0.72))
        context.stroke(
          seg,
          with: .color(color.opacity(segAlpha)),
          style: StrokeStyle(lineWidth: segWidth, lineCap: .round)
        )
      }

      let head = curve.point(at: headT)
      let coreR: CGFloat = compact ? 2.1 : 2.6
      let bloomR: CGFloat = compact ? 5.0 : 6.2

      context.fill(
        Path(ellipseIn: CGRect(x: head.x - bloomR, y: head.y - bloomR, width: bloomR * 2, height: bloomR * 2)),
        with: .color(color.opacity(0.20 * alpha))
      )
      context.fill(
        Path(ellipseIn: CGRect(x: head.x - coreR, y: head.y - coreR, width: coreR * 2, height: coreR * 2)),
        with: .color(color.opacity(alpha))
      )
      let innerR = coreR * 0.42
      context.fill(
        Path(ellipseIn: CGRect(x: head.x - innerR, y: head.y - innerR, width: innerR * 2, height: innerR * 2)),
        with: .color(NativePalette.monogramFg.opacity(0.85 * alpha))
      )
    }

    private func drawBreathingNode(
      context: inout GraphicsContext,
      at point: CGPoint,
      color: Color,
      intensity: Double
    ) {
      let coreR: CGFloat = compact ? 2.0 : 2.5
      let bloomR: CGFloat = (compact ? 4.8 : 6.2) * CGFloat(0.8 + 0.35 * intensity)
      context.fill(
        Path(ellipseIn: CGRect(x: point.x - bloomR, y: point.y - bloomR, width: bloomR * 2, height: bloomR * 2)),
        with: .color(color.opacity(0.22 * intensity))
      )
      context.fill(
        Path(ellipseIn: CGRect(x: point.x - coreR, y: point.y - coreR, width: coreR * 2, height: coreR * 2)),
        with: .color(color.opacity(0.55 + 0.45 * intensity))
      )
    }

    private func drawPortDot(
      context: inout GraphicsContext,
      at point: CGPoint,
      color: Color
    ) {
      let r: CGFloat = compact ? 1.6 : 2.0
      context.fill(
        Path(ellipseIn: CGRect(x: point.x - r, y: point.y - r, width: r * 2, height: r * 2)),
        with: .color(color)
      )
    }
  }

  struct LiveRoutingMapPane: View {
    @Bindable var model: NativeAppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var expandedCommandID: String? = nil
    @State private var expandedHostDetailID: String? = nil

    private var snapshot: LiveFlowStageSnapshot {
      model.liveFlowSnapshot
    }

    private var masked: Bool {
      model.liveFlowPrivacyMask
    }

    var body: some View {
      VStack(alignment: .leading, spacing: 16) {
        controlsBar

        if model.isLiveReplaying {
          replayBar
            .transition(NativeMotion.disclosureTransition(reduceMotion: reduceMotion))
        }

        if snapshot.records.isEmpty && snapshot.sources.isEmpty {
          NativeEmptyState(
            icon: "arrow.left.arrow.right",
            title: model.L("还没有请求", "No requests yet"),
            subtitle: model.L("打开项目后，请求会实时显示", "Open a project and its requests show up live")
          )
        } else {
          stageCard
        }

        if let focused = snapshot.focusedRecord {
          storyCard(focused)
            .transition(.opacity)
        }

        if !snapshot.records.isEmpty {
          requestListSection
        }
      }
      .animation(NativeMotion.resolved(NativeMotion.disclosure, reduceMotion: reduceMotion), value: model.isLiveReplaying)
    }

    private var controlsBar: some View {
      ViewThatFits(in: .horizontal) {
        HStack(spacing: 8) {
          channelFilterChips
          Spacer(minLength: 8)
          actionButtons
        }
        VStack(alignment: .leading, spacing: 8) {
          HStack(spacing: 8) {
            channelFilterChips
            Spacer()
          }
          HStack(spacing: 8) {
            Spacer()
            actionButtons
          }
        }
      }
    }

    private var channelFilterChips: some View {
      HStack(spacing: 6) {
        NativeFilterChip(
          title: model.L("全部", "All"),
          isSelected: model.liveFlowChannelFilter == .all
        ) {
          model.setLiveFlowChannelFilter(.all)
        }
        NativeFilterChip(
          title: model.L("网络", "Network"),
          isSelected: model.liveFlowChannelFilter == .networkAndDNS
        ) {
          model.setLiveFlowChannelFilter(.networkAndDNS)
        }
        NativeFilterChip(
          title: "MCP",
          isSelected: model.liveFlowChannelFilter == .mcp
        ) {
          model.setLiveFlowChannelFilter(.mcp)
        }
        NativeFilterChip(
          title: model.L("本机命令", "Mac Commands"),
          isSelected: model.liveFlowChannelFilter == .hostBridge
        ) {
          model.setLiveFlowChannelFilter(.hostBridge)
        }
      }
    }

    private var actionButtons: some View {
      HStack(spacing: 6) {
        Button {
          NativeMotion.run(NativeMotion.selection, reduceMotion: reduceMotion) {
            model.toggleLiveFlowPause()
          }
        } label: {
          NativeButtonLabel(
            model.liveFlowPaused ? model.L("继续", "Resume") : model.L("暂停", "Pause"),
            symbol: model.liveFlowPaused ? .play : .pause
          )
        }
        .buttonStyle(NativeSecondaryButtonStyle(compact: true))
        .disabled(model.isLiveReplaying)

        Button {
          NativeMotion.run(NativeMotion.selection, reduceMotion: reduceMotion) {
            model.liveFlowPrivacyMask.toggle()
          }
        } label: {
          PhosphorIcon(masked ? .eyeSlash : .eye, size: .md)
        }
        .buttonStyle(NativeIconButtonStyle(isActive: masked, bordered: true, compact: true))
        .help(model.L("隐藏域名和路径", "Hide domains and paths"))

        Button {
          NativeMotion.run(NativeMotion.selection, reduceMotion: reduceMotion) {
            model.startLiveReplay(from: nil)
          }
        } label: {
          NativeButtonLabel(model.L("回放", "Replay"), symbol: .arrowCounterClockwise)
        }
        .buttonStyle(NativeSecondaryButtonStyle(compact: true))
        .disabled(model.isLiveReplaying || snapshot.records.filter { !$0.isActive }.isEmpty)

        Button {
          model.clearLiveFlows()
        } label: {
          PhosphorIcon(.trash, size: .md)
        }
        .buttonStyle(NativeIconButtonStyle(bordered: true, compact: true))
        .disabled(snapshot.records.isEmpty)
        .help(model.L("清空", "Clear"))
      }
    }

    private var replayBar: some View {
      let plan = model.liveReplayPlan
      let total = max(0.1, plan?.totalVirtualDuration ?? 1.0)
      let progress = max(0, min(1, model.liveReplayVirtualTime / total))

      return VStack(alignment: .leading, spacing: 8) {
        HStack(spacing: 8) {
          NativeBadge(text: model.L("回放", "Replay"), color: NativePalette.warning)

          Text(String(format: "%.1fs / %.1fs", model.liveReplayVirtualTime, total))
            .font(.ui(.callout).monospacedDigit())
            .foregroundStyle(NativePalette.textSecondary)

          if let count = plan?.items.count {
            Text(model.L("· \(count) 条", "· \(count) requests"))
              .font(.ui(.subheadline))
              .foregroundStyle(NativePalette.textTertiary)
          }

          Spacer()

          Button {
            model.cycleLiveReplaySpeed()
          } label: {
            Text("\(Int(model.liveReplaySpeed))×")
              .monospacedDigit()
          }
          .buttonStyle(NativeSecondaryButtonStyle(compact: true))

          Button(model.L("退出", "Exit")) {
            model.stopLiveReplay()
          }
          .buttonStyle(NativeSecondaryButtonStyle(compact: true))
        }

        GeometryReader { geo in
          ZStack(alignment: .leading) {
            Capsule()
              .fill(NativePalette.track)
              .frame(height: 5)
            Capsule()
              .fill(NativePalette.warning)
              .frame(width: max(4, geo.size.width * progress), height: 5)
            if let items = plan?.items {
              ForEach(items, id: \.record.id) { item in
                let x = geo.size.width * CGFloat(max(0, min(1, item.virtualStart / total)))
                Circle()
                  .fill(channelColor(item.record.channel))
                  .frame(width: 6, height: 6)
                  .offset(x: x - 3)
              }
            }
          }
          .contentShape(Rectangle())
          .gesture(
            DragGesture(minimumDistance: 0)
              .onChanged { value in
                let frac = max(0, min(1, value.location.x / max(1, geo.size.width)))
                model.seekLiveReplay(fraction: frac)
              }
          )
        }
        .frame(height: 12)
      }
      .padding(.horizontal, 16)
      .padding(.vertical, 8)
      .background(
        NativePalette.surface,
        in: RoundedRectangle(cornerRadius: NativeMetrics.cardRadius)
      )
      .overlay(
        RoundedRectangle(cornerRadius: NativeMetrics.cardRadius)
          .stroke(NativePalette.warning.opacity(0.45), lineWidth: 1)
      )
    }

    private var stageCard: some View {
      VStack(alignment: .leading, spacing: 16) {
        HStack(alignment: .center, spacing: 0) {
          VStack(spacing: 6) {
            if snapshot.sources.isEmpty {
              emptyStageSlot(
                icon: "terminal",
                title: model.L("没有运行中的沙箱", "No sandbox running")
              )
            } else {
              ForEach(snapshot.sources) { src in
                sourceTile(src)
              }
            }
          }
          .frame(minWidth: 214, maxWidth: 256)

          Spacer(minLength: 16)

          liveCenterHub
            .frame(width: 88)

          Spacer(minLength: 16)

          VStack(spacing: 6) {
            if snapshot.targets.isEmpty {
              emptyStageSlot(
                icon: "arrow.left.arrow.right",
                title: model.L("等待请求", "Waiting for requests")
              )
            } else {
              ForEach(snapshot.targets) { target in
                targetTile(target)
              }
            }
          }
          .frame(minWidth: 256, maxWidth: 340)
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 6)
        .frame(minHeight: 204)
        .overlayPreferenceValue(LiveRoutingAnchorKey.self) { anchors in
          LiveRoutingParticleCanvas(
            anchors: anchors,
            snapshot: snapshot,
            pinnedID: model.pinnedLiveFlowID,
            reduceMotion: reduceMotion,
            isPaused: model.liveFlowPaused,
            isReplaying: model.isLiveReplaying
          )
        }

        if !model.liveFlowSocketReady || !snapshot.caption.isEmpty || snapshot.issueCount > 0 {
          NativeDivider().opacity(0.35)

          HStack(spacing: 12) {
            Text(
              model.liveFlowSocketReady
                ? (masked ? LiveFlowPrivacyMask.maskText(snapshot.caption) : snapshot.caption)
                : model.L("连接中…", "Connecting…")
            )
            .font(.ui(.callout))
            .foregroundStyle(NativePalette.textSecondary)
            .lineLimit(1)
            .truncationMode(.tail)

            Spacer(minLength: 8)

            if snapshot.issueCount > 0 {
              Button {
                if let errRec = snapshot.records.first(where: { $0.isFailedOrBlocked }) {
                  model.pinnedLiveFlowID = errRec.id
                  model.syncLiveFlowSnapshot()
                }
              } label: {
                RoutingStageStat(
                  value: "\(snapshot.issueCount)",
                  label: model.L("个失败", "failed"),
                  tint: NativePalette.danger
                )
              }
              .buttonStyle(.plain)
              .help(model.L("查看最近一次失败", "Show the latest failure"))
            }
          }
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

    private func sourceTile(_ src: LiveFlowSourceNode) -> some View {
      let isFocused = snapshot.focusedRecord?.sourceKey == src.id
      let isActive = src.activeCount > 0
      let dotColor: Color = isActive
        ? NativePalette.accent
        : (src.isRunningVM ? NativePalette.success : NativePalette.textTertiary.opacity(0.6))

      return HStack(spacing: 8) {
        NativeStatusDot(color: dotColor)

        VStack(alignment: .leading, spacing: 2) {
          Text(masked ? LiveFlowPrivacyMask.maskText(src.label) : src.label)
            .font(.ui(.callout, isFocused ? .semibold : .medium))
            .foregroundStyle(NativePalette.textPrimary)
            .lineLimit(1)
          Text(src.subtitle)
            .font(.ui(.footnote))
            .foregroundStyle(NativePalette.textTertiary)
            .lineLimit(1)
        }

        Spacer(minLength: 4)

        if src.activeCount > 0 {
          Text("\(src.activeCount)")
            .font(.ui(.footnote, .semibold).monospacedDigit())
            .foregroundStyle(NativePalette.accent)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(
              NativePalette.accentSubtle,
              in: RoundedRectangle(cornerRadius: NativeMetrics.badgeRadius)
            )
        } else if src.totalCount > 0 {
          Text("\(src.totalCount)")
            .font(.ui(.footnote).monospacedDigit())
            .foregroundStyle(NativePalette.textTertiary)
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
            isFocused ? NativePalette.accent.opacity(0.45) : NativePalette.border,
            lineWidth: isFocused ? 1.0 : 0.75
          )
      )
      .anchorPreference(key: LiveRoutingAnchorKey.self, value: .bounds) { [src.id: $0] }
    }

    private var liveCenterHub: some View {
      let active = snapshot.activeCount
      return VStack(spacing: 6) {
        ZStack {
          RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
            .fill(active > 0 ? NativePalette.accentSolid : NativePalette.surface)
            .frame(width: 28, height: 28)
            .overlay(
              RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
                .stroke(active > 0 ? Color.clear : NativePalette.borderStrong, lineWidth: 1)
            )
          Text("ac")
            .font(.ui(.subheadline, .bold, mono: true))
            .foregroundStyle(active > 0 ? NativePalette.onAccent : NativePalette.textPrimary)
        }

        Text("Hub")
          .font(.ui(.callout, .semibold))
          .foregroundStyle(NativePalette.textPrimary)

        if active > 0 {
          Text("\(active)")
            .font(.ui(.footnote, .semibold).monospacedDigit())
            .foregroundStyle(NativePalette.accent)
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .background(
              NativePalette.accentSubtle,
              in: RoundedRectangle(cornerRadius: NativeMetrics.badgeRadius)
            )
        } else {
          Text("agentc")
            .font(.ui(.footnote))
            .foregroundStyle(NativePalette.textTertiary)
        }
      }
      .padding(.horizontal, 12)
      .padding(.vertical, 12)
      .frame(maxWidth: .infinity)
      .background(
        NativePalette.surfaceSubtle.opacity(0.85),
        in: RoundedRectangle(cornerRadius: NativeMetrics.cardRadius)
      )
      .overlay(
        RoundedRectangle(cornerRadius: NativeMetrics.cardRadius)
          .stroke(
            active > 0 ? NativePalette.accent.opacity(0.42) : NativePalette.borderStrong,
            lineWidth: active > 0 ? 1.0 : 0.75
          )
      )
      .anchorPreference(key: LiveRoutingAnchorKey.self, value: .bounds) { ["live-hub": $0] }
    }

    private func targetTile(_ target: LiveFlowTargetNode) -> some View {
      let isFocused = snapshot.focusedRecord?.targetKey == target.id
      let recentError = target.lastErrorAt.map { Date().timeIntervalSince($0) < 3.5 } ?? false
      let displayLabel = LiveFlowPrivacyMask.displayTargetLabel(
        for: target.label, channel: target.channel, masked: masked
      )
      let statusDot: Color = {
        if recentError { return NativePalette.danger }
        if target.activeCount > 0 { return NativePalette.accent }
        if target.cacheHits > 0 && target.channel == .dns { return NativePalette.success }
        return NativePalette.textTertiary.opacity(0.45)
      }()

      return Button {
        if let rec = snapshot.records.first(where: { $0.targetKey == target.id }) {
          model.pinnedLiveFlowID = (model.pinnedLiveFlowID == rec.id) ? nil : rec.id
          model.syncLiveFlowSnapshot()
        }
      } label: {
        HStack(spacing: 8) {
          NativeStatusDot(color: statusDot)

          channelBadge(target.channel)

          Text(displayLabel)
            .font(.ui(.callout, isFocused ? .semibold : .medium, mono: true))
            .foregroundStyle(NativePalette.textPrimary)
            .lineLimit(1)
            .truncationMode(.tail)

          Spacer(minLength: 6)

          if recentError {
            Text(model.L("异常", "ERR"))
              .font(.ui(.footnote, .semibold))
              .foregroundStyle(NativePalette.danger)
          } else if let ms = target.lastLatencyMs {
            Text("\(ms)ms")
              .font(.ui(.subheadline, .medium).monospacedDigit())
              .foregroundStyle(target.cacheHits > 0 && ms == 0 ? NativePalette.success : NativePalette.textSecondary)
          } else if target.bytesDown > 0 {
            Text("↓\(LiveFlowStore.formatBytesCompact(target.bytesDown))")
              .font(.ui(.footnote).monospacedDigit())
              .foregroundStyle(NativePalette.textSecondary)
          } else {
            Text("\(target.totalCount)×")
              .font(.ui(.footnote).monospacedDigit())
              .foregroundStyle(NativePalette.textTertiary)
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
              recentError
                ? NativePalette.danger.opacity(0.50)
                : (isFocused ? NativePalette.accent.opacity(0.45) : NativePalette.border),
              lineWidth: isFocused || recentError ? 1.0 : 0.75
            )
        )
      }
      .buttonStyle(.plain)
      .anchorPreference(key: LiveRoutingAnchorKey.self, value: .bounds) { [target.id: $0] }
    }

    private func emptyStageSlot(icon: String, title: String) -> some View {
      VStack(spacing: 4) {
        NativeIcon(icon, size: .md)
          .foregroundStyle(NativePalette.textTertiary)
        Text(title)
          .font(.ui(.callout, .medium))
          .foregroundStyle(NativePalette.textSecondary)
      }
      .padding(.horizontal, 12)
      .padding(.vertical, 12)
      .frame(maxWidth: .infinity)
      .background(
        NativePalette.surfaceSubtle.opacity(0.6),
        in: RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
      )
      .overlay(
        RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
          .stroke(NativePalette.border, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
      )
    }

    private func storyCard(_ rec: LiveFlowRecord) -> some View {
      let isPinned = model.pinnedLiveFlowID == rec.id
      let title = LiveFlowPrivacyMask.displayTitle(for: rec, masked: masked)
      let pColor = phaseColor(rec.phase)

      return VStack(alignment: .leading, spacing: 8) {
        HStack(spacing: 8) {
          channelBadge(rec.channel)

          Text(title)
            .font(.ui(.callout, .semibold, mono: true))
            .foregroundStyle(NativePalette.textPrimary)
            .lineLimit(1)
            .truncationMode(.middle)

          Spacer(minLength: 8)

          HStack(spacing: 12) {
            HStack(spacing: 4) {
              NativeStatusDot(color: pColor)
              Text(phaseLabel(rec.phase))
                .font(.ui(.subheadline, .medium))
                .foregroundStyle(pColor)
            }

            if rec.cacheHit {
              Text("0ms")
                .font(.ui(.subheadline, .medium).monospacedDigit())
                .foregroundStyle(NativePalette.success)
            } else if let dur = rec.durationMs {
              Text(formatLatency(dur))
                .font(.ui(.subheadline, .medium).monospacedDigit())
                .foregroundStyle(NativePalette.textSecondary)
            } else if let ttft = rec.ttftMs {
              Text("TTFT \(formatLatency(ttft))")
                .font(.ui(.subheadline, .medium).monospacedDigit())
                .foregroundStyle(NativePalette.textSecondary)
            }

            if rec.bytesUp > 0 || rec.bytesDown > 0 {
              Text("↑\(LiveFlowStore.formatBytesCompact(rec.bytesUp)) ↓\(LiveFlowStore.formatBytesCompact(rec.bytesDown))")
                .font(.ui(.subheadline).monospacedDigit())
                .foregroundStyle(NativePalette.textSecondary)
            }

            if rec.pathRewritesIn > 0 || rec.pathRewritesOut > 0 {
              Text("NAT ↑\(rec.pathRewritesIn) ↓\(rec.pathRewritesOut)")
                .font(.ui(.subheadline, .medium).monospacedDigit())
                .foregroundStyle(NativePalette.accent)
            }

            if let code = rec.statusCode {
              Text(rec.channel == .hostBridge ? "Exit \(code)" : "HTTP \(code)")
                .font(.ui(.subheadline, .medium).monospacedDigit())
                .foregroundStyle(rec.isFailedOrBlocked ? NativePalette.danger : NativePalette.textSecondary)
            }
          }

          if !rec.isActive && !model.isLiveReplaying {
            Button {
              model.startLiveReplay(from: rec)
            } label: {
              PhosphorIcon(.arrowCounterClockwise, size: .sm)
            }
            .buttonStyle(NativeIconButtonStyle())
            .help(model.L("回放", "Replay"))
          }

          if isPinned && !model.isLiveReplaying {
            Button {
              model.pinnedLiveFlowID = nil
              model.syncLiveFlowSnapshot()
            } label: {
              PhosphorIcon(.x, size: .xs)
            }
            .buttonStyle(NativeIconButtonStyle())
            .help(model.L("取消固定", "Unpin"))
          }
        }

        NativeDivider().opacity(0.35)

        ScrollView(.horizontal, showsIndicators: false) {
          HStack(spacing: 6) {
            hopChip(
              masked ? LiveFlowPrivacyMask.maskText(rec.sourceLabel) : rec.sourceLabel,
              emphasized: false
            )
            PhosphorIcon(.arrowRight, size: .xs)
              .foregroundStyle(NativePalette.textTertiary)
            hopChip("Hub", emphasized: false)
            ForEach(Array(rec.hops.enumerated()), id: \.element.id) { idx, hop in
              PhosphorIcon(.arrowRight, size: .xs)
                .foregroundStyle(NativePalette.textTertiary)
              let label = masked ? LiveFlowPrivacyMask.maskText(hop.label) : hop.label
              let isLast = idx == rec.hops.count - 1
              hopChip(
                label,
                emphasized: isLast,
                tint: hop.role == "cache"
                  ? NativePalette.success
                  : (rec.isFailedOrBlocked && isLast ? NativePalette.danger : nil)
              )
            }
          }
        }

        if rec.channel == .hostBridge {
          hostCommandDetailBlock(rec)
        } else if rec.channel == .mcp, let mcp = rec.mcpCall {
          mcpCallDetailBlock(rec, info: mcp)
        }

        if rec.isFailedOrBlocked, let err = rec.errorMessage, !err.isEmpty {
          HStack(spacing: 6) {
            NativeStatusDot(color: NativePalette.danger)
            Text(masked ? LiveFlowPrivacyMask.maskText(err) : err)
              .font(.ui(.subheadline))
              .foregroundStyle(NativePalette.danger)
              .lineLimit(1)
              .truncationMode(.tail)
          }
        }
      }
      .padding(.horizontal, 16)
      .padding(.vertical, 12)
      .background(
        NativePalette.surface,
        in: RoundedRectangle(cornerRadius: NativeMetrics.cardRadius)
      )
      .overlay(
        RoundedRectangle(cornerRadius: NativeMetrics.cardRadius)
          .stroke(isPinned ? NativePalette.accent.opacity(0.45) : NativePalette.border, lineWidth: 1)
      )
    }

    private var requestListSection: some View {
      VStack(alignment: .leading, spacing: 8) {
        HStack {
          Text(model.L("最近请求", "Recent"))
            .font(.ui(.callout, .semibold))
            .foregroundStyle(NativePalette.textSecondary)
          Spacer()
          Text(model.L("\(snapshot.records.count) 条", "\(snapshot.records.count)"))
            .font(.ui(.subheadline).monospacedDigit())
            .foregroundStyle(NativePalette.textTertiary)
        }

        let visibleRecords = Array(snapshot.records.prefix(60))
        LazyVStack(spacing: 0) {
          ForEach(Array(visibleRecords.enumerated()), id: \.element.id) { idx, rec in
            requestRow(rec)
            if idx < visibleRecords.count - 1 {
              NativeDivider().opacity(0.28).padding(.leading, 12)
            }
          }
        }
        .background(
          NativePalette.surface,
          in: RoundedRectangle(cornerRadius: NativeMetrics.cardRadius)
        )
        .overlay(
          RoundedRectangle(cornerRadius: NativeMetrics.cardRadius)
            .stroke(NativePalette.border, lineWidth: 1)
        )
      }
    }

    private func requestRow(_ rec: LiveFlowRecord) -> some View {
      let isSelected = model.pinnedLiveFlowID == rec.id
        || (model.pinnedLiveFlowID == nil && snapshot.focusedRecord?.id == rec.id)
      let displayTitle = LiveFlowPrivacyMask.displayTitle(for: rec, masked: masked)
      let displayRoute = compactRowSubtitle(for: rec)
      let pColor = phaseColor(rec.phase)

      return Button {
        model.pinnedLiveFlowID = (model.pinnedLiveFlowID == rec.id) ? nil : rec.id
        model.syncLiveFlowSnapshot()
      } label: {
        HStack(spacing: 8) {
          Text(Self.timeFormatter.string(from: rec.startedAt))
            .font(.ui(.subheadline).monospacedDigit())
            .foregroundStyle(NativePalette.textTertiary)
            .frame(width: 52, alignment: .leading)

          channelBadge(rec.channel)
            .frame(width: 36, alignment: .leading)

          Text(displayTitle)
            .font(.ui(.callout, .medium, mono: true))
            .foregroundStyle(NativePalette.textPrimary)
            .lineLimit(1)
            .truncationMode(.tail)
            .frame(minWidth: 150, idealWidth: 210, maxWidth: 260, alignment: .leading)

          Text(displayRoute)
            .font(.ui(.subheadline))
            .foregroundStyle(NativePalette.textSecondary)
            .lineLimit(1)
            .truncationMode(.tail)
            .frame(minWidth: 120, maxWidth: .infinity, alignment: .leading)

          Group {
            if rec.bytesUp > 0 || rec.bytesDown > 0 {
              Text("↓\(LiveFlowStore.formatBytesCompact(rec.bytesDown + rec.bytesUp))")
                .foregroundStyle(NativePalette.textTertiary)
            } else {
              Text("-")
                .foregroundStyle(NativePalette.textTertiary.opacity(0.4))
            }
          }
          .font(.ui(.subheadline, mono: true))
          .lineLimit(1)
          .frame(width: 66, alignment: .trailing)

          Group {
            if rec.cacheHit {
              Text("0ms")
                .foregroundStyle(NativePalette.success)
            } else if let ms = rec.durationMs ?? rec.ttftMs {
              Text(formatLatency(ms))
                .foregroundStyle(NativePalette.textSecondary)
            } else {
              Text("…")
                .foregroundStyle(NativePalette.accent)
            }
          }
          .font(.ui(.subheadline, .medium).monospacedDigit())
          .frame(width: 44, alignment: .trailing)

          Text(phaseLabel(rec.phase))
            .font(.ui(.footnote, .medium))
            .foregroundStyle(pColor)
            .lineLimit(1)
            .frame(width: 60)
            .padding(.vertical, 2)
            .background(
              pColor.opacity(0.11),
              in: RoundedRectangle(cornerRadius: NativeMetrics.badgeRadius)
            )
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(isSelected ? NativePalette.accentSubtle.opacity(0.55) : Color.clear)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
    }

    @ViewBuilder
    private func hostCommandDetailBlock(_ rec: LiveFlowRecord) -> some View {
      let info = rec.hostExec
      let rawCommand = rec.hostDisplayCommand
      let displayCommand = masked ? LiveFlowPrivacyMask.maskText(rawCommand) : rawCommand
      let isCmdExpanded = expandedCommandID == rec.id
      let isMetaExpanded = expandedHostDetailID == rec.id
      let canExpandCmd = displayCommand.count > 96 || displayCommand.contains("\n") || (info?.argumentsTruncated == true)
      let rewrites = info?.pathRewrites ?? []
      let hasExtra = !rewrites.isEmpty || (info?.reason?.isEmpty == false) || (info?.hostPath?.isEmpty == false)
      let hasCwd = (info?.cwd?.isEmpty == false)
      let hasAuth = (info?.authorization?.isEmpty == false)
      let isTruncated = (info?.argumentsTruncated == true)
      let isLegacyEvent = (info == nil)
      let showMetaRow = hasCwd || hasAuth || isTruncated || hasExtra || isLegacyEvent

      VStack(alignment: .leading, spacing: 6) {
        HStack(alignment: .top, spacing: 8) {
          Text(displayCommand)
            .font(.ui(.subheadline, mono: true))
            .foregroundStyle(NativePalette.textPrimary)
            .lineLimit(isCmdExpanded ? nil : 2)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture {
              if canExpandCmd {
                NativeMotion.run(NativeMotion.disclosure, reduceMotion: reduceMotion) {
                  expandedCommandID = isCmdExpanded ? nil : rec.id
                }
              }
            }

          HStack(spacing: 4) {
            if canExpandCmd {
              Button {
                NativeMotion.run(NativeMotion.disclosure, reduceMotion: reduceMotion) {
                  expandedCommandID = isCmdExpanded ? nil : rec.id
                }
              } label: {
                Text(isCmdExpanded ? model.L("收起", "Less") : model.L("展开", "More"))
                  .font(.ui(.footnote, .medium))
                  .foregroundStyle(NativePalette.textTertiary)
              }
              .buttonStyle(.plain)
            }

            Button {
              model.copyText(displayCommand, toastMessage: model.L("已复制", "Copied"))
            } label: {
              PhosphorIcon(.copy, size: .sm)
                .foregroundStyle(NativePalette.textSecondary)
                .frame(width: 22, height: 22)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(model.L("复制", "Copy"))
          }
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

        if showMetaRow {
          HStack(spacing: 8) {
            if let cwd = info?.cwd, !cwd.isEmpty {
              HStack(spacing: 4) {
                PhosphorIcon(.folderSimple, size: .xs)
                  .foregroundStyle(NativePalette.textTertiary)
                Text(masked ? LiveFlowPrivacyMask.maskText(cwd) : cwd)
                  .font(.ui(.subheadline, mono: true))
                  .foregroundStyle(NativePalette.textSecondary)
                  .lineLimit(1)
                  .truncationMode(.middle)
              }
            }

            if let auth = info?.authorization, !auth.isEmpty {
              Text(hostAuthorizationLabel(auth))
                .font(.ui(.subheadline))
                .foregroundStyle(auth == "deny" ? NativePalette.danger : NativePalette.textTertiary)
            } else if isLegacyEvent {
              Text(model.L("重启会话后显示完整参数", "Restart the session to see full arguments"))
                .font(.ui(.footnote))
                .foregroundStyle(NativePalette.textTertiary)
            }

            if isTruncated {
              Text(model.L("已截断", "Truncated"))
                .font(.ui(.footnote))
                .foregroundStyle(NativePalette.warning)
            }

            Spacer(minLength: 4)

            if hasExtra {
              Button {
                NativeMotion.run(NativeMotion.disclosure, reduceMotion: reduceMotion) {
                  expandedHostDetailID = isMetaExpanded ? nil : rec.id
                }
              } label: {
                HStack(spacing: 4) {
                  Text(
                    !rewrites.isEmpty
                      ? model.L("详情 · 改写 \(rewrites.count) 处", "Details · \(rewrites.count) rewritten")
                      : model.L("详情", "Details")
                  )
                  .font(.ui(.subheadline, .medium))
                  PhosphorIcon(isMetaExpanded ? .caretUp : .caretDown, size: .xs)
                }
                .foregroundStyle(NativePalette.textSecondary)
              }
              .buttonStyle(.plain)
            }
          }
        }

        if isMetaExpanded, hasExtra {
          VStack(alignment: .leading, spacing: 6) {
            if let hostPath = info?.hostPath, !hostPath.isEmpty {
              hostDetailKV(
                model.L("程序", "Binary"),
                masked ? LiveFlowPrivacyMask.maskText(hostPath) : hostPath,
                monospaced: true
              )
            }
            if let reason = info?.reason, !reason.isEmpty {
              hostDetailKV(
                model.L("理由", "Reason"),
                masked ? LiveFlowPrivacyMask.maskText(reason) : reason,
                monospaced: false
              )
            }
            if !rewrites.isEmpty {
              VStack(alignment: .leading, spacing: 4) {
                Text(model.L("路径改写", "Rewritten paths"))
                  .font(.ui(.footnote, .medium))
                  .foregroundStyle(NativePalette.textTertiary)
                ForEach(Array(rewrites.enumerated()), id: \.offset) { _, rw in
                  HStack(spacing: 6) {
                    Text(masked ? LiveFlowPrivacyMask.maskText(rw.from) : rw.from)
                      .foregroundStyle(NativePalette.textTertiary)
                      .lineLimit(1)
                      .truncationMode(.middle)
                    PhosphorIcon(.arrowRight, size: .xs)
                      .foregroundStyle(NativePalette.textTertiary)
                    Text(masked ? LiveFlowPrivacyMask.maskText(rw.to) : rw.to)
                      .foregroundStyle(NativePalette.textPrimary)
                      .lineLimit(1)
                      .truncationMode(.middle)
                  }
                  .font(.ui(.subheadline, mono: true))
                }
              }
            }
          }
          .padding(.horizontal, 12)
          .padding(.vertical, 8)
          .frame(maxWidth: .infinity, alignment: .leading)
          .background(
            NativePalette.surfaceSubtle.opacity(0.45),
            in: RoundedRectangle(cornerRadius: NativeMetrics.badgeRadius)
          )
        }
      }
    }

    private func hostDetailKV(_ label: String, _ value: String, monospaced: Bool) -> some View {
      HStack(alignment: .firstTextBaseline, spacing: 8) {
        Text(label)
          .font(.ui(.footnote, .medium))
          .foregroundStyle(NativePalette.textTertiary)
          .frame(width: 34, alignment: .leading)
        Text(value)
          .font(monospaced ? .ui(.subheadline, mono: true) : .ui(.subheadline))
          .foregroundStyle(NativePalette.textSecondary)
          .lineLimit(2)
          .truncationMode(.middle)
          .textSelection(.enabled)
      }
    }

    @ViewBuilder
    private func mcpCallDetailBlock(_ rec: LiveFlowRecord, info: LiveFlowMCPCallInfo) -> some View {
      let rawArgs = info.argumentsPreview?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
      let displayArgs = masked ? LiveFlowPrivacyMask.maskText(rawArgs) : rawArgs
      let rawResult = info.resultPreview?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
      let displayResult = masked ? LiveFlowPrivacyMask.maskText(rawResult) : rawResult
      let isArgsExpanded = expandedCommandID == rec.id
      let canExpandArgs = displayArgs.count > 96 || displayArgs.contains("\n")

      VStack(alignment: .leading, spacing: 6) {
        HStack(spacing: 6) {
          if !info.pack.isEmpty {
            NativeBadge(text: info.pack.uppercased(), color: NativePalette.textSecondary)
          }

          Text(info.toolName)
            .font(.ui(.subheadline, .semibold, mono: true))
            .foregroundStyle(NativePalette.textPrimary)
            .lineLimit(1)
            .truncationMode(.middle)
            .textSelection(.enabled)

          NativeBadge(
            text: info.readOnly ? model.L("只读", "Read") : model.L("写入", "Write"),
            color: info.readOnly ? NativePalette.textSecondary : NativePalette.warning
          )

          if let approval = info.approval, !approval.isEmpty {
            let badge = mcpApprovalBadge(approval)
            NativeBadge(text: badge.text, color: badge.color)
          }

          Spacer(minLength: 4)

          if !info.traceId.isEmpty {
            Button {
              model.hostMCPPackFilter = ""
              model.hostMCPStatusFilter = nil
              model.hostMCPTraceWorkspace = ""
              model.hostMCPSearchText = ""
              model.selectedHostMCPTraceId = info.traceId
              model.openHostMCP(.traces)
            } label: {
              HStack(spacing: 4) {
                Text(model.L("详情", "Details"))
                  .font(.ui(.subheadline, .medium))
                PhosphorIcon(.arrowUpRight, size: .xs)
              }
              .foregroundStyle(NativePalette.accent)
            }
            .buttonStyle(.plain)
          }
        }

        if !displayArgs.isEmpty {
          HStack(alignment: .top, spacing: 8) {
            Text(displayArgs)
              .font(.ui(.subheadline, mono: true))
              .foregroundStyle(NativePalette.textPrimary)
              .lineLimit(isArgsExpanded ? nil : 2)
              .textSelection(.enabled)
              .frame(maxWidth: .infinity, alignment: .leading)
              .contentShape(Rectangle())
              .onTapGesture {
                if canExpandArgs {
                  NativeMotion.run(NativeMotion.disclosure, reduceMotion: reduceMotion) {
                    expandedCommandID = isArgsExpanded ? nil : rec.id
                  }
                }
              }

            HStack(spacing: 4) {
              if canExpandArgs {
                Button {
                  NativeMotion.run(NativeMotion.disclosure, reduceMotion: reduceMotion) {
                    expandedCommandID = isArgsExpanded ? nil : rec.id
                  }
                } label: {
                  Text(isArgsExpanded ? model.L("收起", "Less") : model.L("展开", "More"))
                    .font(.ui(.footnote, .medium))
                    .foregroundStyle(NativePalette.textTertiary)
                }
                .buttonStyle(.plain)
              }

              Button {
                model.copyText(displayArgs, toastMessage: model.L("已复制", "Copied"))
              } label: {
                PhosphorIcon(.copy, size: .sm)
                  .foregroundStyle(NativePalette.textSecondary)
                  .frame(width: 22, height: 22)
                  .contentShape(Rectangle())
              }
              .buttonStyle(.plain)
              .help(model.L("复制", "Copy"))
            }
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

        if !displayResult.isEmpty {
          HStack(alignment: .top, spacing: 8) {
            Text(displayResult)
              .font(.ui(.subheadline, mono: true))
              .foregroundStyle(NativePalette.textSecondary)
              .lineLimit(3)
              .textSelection(.enabled)
              .frame(maxWidth: .infinity, alignment: .leading)

            Button {
              model.copyText(displayResult, toastMessage: model.L("已复制", "Copied"))
            } label: {
              PhosphorIcon(.copy, size: .xs)
                .foregroundStyle(NativePalette.textTertiary)
                .frame(width: 20, height: 20)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(model.L("复制", "Copy"))
          }
          .padding(.horizontal, 12)
          .padding(.vertical, 6)
          .background(
            NativePalette.surfaceSubtle.opacity(0.45),
            in: RoundedRectangle(cornerRadius: NativeMetrics.badgeRadius)
          )
        }
      }
    }

    private func mcpApprovalBadge(_ raw: String) -> (text: String, color: Color) {
      switch raw {
      case "auto_readonly": return (model.L("自动允许", "Auto"), NativePalette.textSecondary)
      case "policy_allow": return (model.L("规则允许", "Allowed by rule"), NativePalette.success)
      case "once": return (model.L("单次", "Once"), NativePalette.textSecondary)
      case "session": return (model.L("本会话", "Session"), NativePalette.accent)
      case "always": return (model.L("永久", "Always"), NativePalette.success)
      case "deny": return (model.L("已拒绝", "Denied"), NativePalette.danger)
      default: return (raw, NativePalette.textSecondary)
      }
    }

    private func hostAuthorizationLabel(_ raw: String) -> String {
      switch raw {
      case "configured": return model.L("已配置", "Configured")
      case "cached": return model.L("本会话已允许", "Allowed this session")
      case "once": return model.L("允许一次", "Allowed once")
      case "session": return model.L("本会话允许", "Allowed this session")
      case "always": return model.L("始终允许", "Always allowed")
      case "deny": return model.L("已拒绝", "Denied")
      default: return raw
      }
    }

    private func compactRowSubtitle(for rec: LiveFlowRecord) -> String {
      if rec.channel == .mcp, let mcp = rec.mcpCall {
        var parts: [String] = []
        if !mcp.pack.isEmpty {
          parts.append(mcp.pack.uppercased())
        }
        if let args = mcp.argumentsPreview?.trimmingCharacters(in: .whitespacesAndNewlines),
          !args.isEmpty
        {
          parts.append(masked ? LiveFlowPrivacyMask.maskText(args) : args)
        } else if let approval = mcp.approval, !approval.isEmpty {
          parts.append(mcpApprovalBadge(approval).text)
        }
        if rec.pathRewritesIn > 0 || rec.pathRewritesOut > 0 {
          parts.append("NAT ↑\(rec.pathRewritesIn) ↓\(rec.pathRewritesOut)")
        }
        return parts.isEmpty ? model.L("宿主机 MCP", "Host MCP") : parts.joined(separator: " · ")
      }
      if rec.channel == .hostBridge {
        var natSuffix = ""
        if rec.pathRewritesIn > 0 || rec.pathRewritesOut > 0 {
          var parts: [String] = []
          if rec.pathRewritesIn > 0 { parts.append("↑\(rec.pathRewritesIn)") }
          if rec.pathRewritesOut > 0 { parts.append("↓\(rec.pathRewritesOut)") }
          natSuffix = "NAT " + parts.joined(separator: " ")
        }
        let argsPreview: String = {
          if let formatted = rec.hostExec?.formattedArguments {
            let trimmed = formatted.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
              return masked ? LiveFlowPrivacyMask.maskText(trimmed) : trimmed
            }
            return ""
          }
          if let detail = rec.detail?.trimmingCharacters(in: .whitespacesAndNewlines),
            !detail.isEmpty, detail != rec.title
          {
            return masked ? LiveFlowPrivacyMask.maskText(detail) : detail
          }
          return ""
        }()
        if !argsPreview.isEmpty {
          return natSuffix.isEmpty ? argsPreview : "\(argsPreview) · \(natSuffix)"
        }
        if !natSuffix.isEmpty {
          return natSuffix
        }
        if rec.hostExec != nil {
          return model.L("无参数", "No args")
        }
        return model.L("本机命令", "Mac command")
      }
      if rec.cacheHit {
        return model.L("DNS 缓存命中", "DNS cache")
      }
      if let sub = rec.subtitle, !sub.isEmpty {
        return masked ? LiveFlowPrivacyMask.maskText(sub) : sub
      }
      if let lastHop = rec.hops.last, !lastHop.label.isEmpty {
        return masked ? LiveFlowPrivacyMask.maskText(lastHop.label) : lastHop.label
      }
      return "-"
    }

    private func formatLatency(_ ms: Int) -> String {
      if ms >= 1000 {
        return String(format: "%.1fs", Double(ms) / 1000.0)
      }
      return "\(ms)ms"
    }

    private func channelBadge(_ channel: LiveFlowChannel) -> some View {
      let text: String = {
        switch channel {
        case .network: return "NET"
        case .dns: return "DNS"
        case .mcp: return "MCP"
        case .hostBridge: return "HOST"
        }
      }()
      return Text(text)
        .font(.ui(.footnote, .semibold).monospacedDigit())
        .foregroundStyle(NativePalette.textSecondary)
        .lineLimit(1)
        .fixedSize(horizontal: true, vertical: false)
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .frame(minWidth: 40)
        .background(
          NativePalette.surface,
          in: RoundedRectangle(cornerRadius: NativeMetrics.badgeRadius)
        )
        .overlay(
          RoundedRectangle(cornerRadius: NativeMetrics.badgeRadius)
            .stroke(NativePalette.border, lineWidth: 1)
        )
    }

    private func hopChip(_ label: String, emphasized: Bool, tint: Color? = nil) -> some View {
      Text(label)
        .font(.ui(.subheadline, emphasized ? .medium : .regular).monospacedDigit())
        .foregroundStyle(tint ?? (emphasized ? NativePalette.textPrimary : NativePalette.textSecondary))
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(
          (tint?.opacity(0.09) ?? NativePalette.surfaceSubtle),
          in: RoundedRectangle(cornerRadius: NativeMetrics.badgeRadius)
        )
        .overlay(
          RoundedRectangle(cornerRadius: NativeMetrics.badgeRadius)
            .stroke(tint?.opacity(0.28) ?? NativePalette.border, lineWidth: 1)
        )
    }

    private func phaseLabel(_ phase: LiveFlowPhase) -> String {
      switch phase {
      case .started: return model.L("开始", "Started")
      case .forwarding: return model.L("发送", "Sending")
      case .responding: return model.L("接收", "Receiving")
      case .done: return model.L("完成", "Done")
      case .blocked: return model.L("拦截", "Blocked")
      case .failed: return model.L("失败", "Failed")
      }
    }

    private func phaseColor(_ phase: LiveFlowPhase) -> Color {
      switch phase {
      case .started, .forwarding: return NativePalette.accent
      case .responding, .done: return NativePalette.success
      case .blocked, .failed: return NativePalette.danger
      }
    }

    private func channelColor(_ channel: LiveFlowChannel) -> Color {
      switch channel {
      case .network, .dns: return NativePalette.chartPrimary
      case .mcp: return NativePalette.chartSecondary
      case .hostBridge: return NativePalette.chartTertiary
      }
    }

    private static let timeFormatter: DateFormatter = {
      let f = DateFormatter()
      f.dateFormat = "HH:mm:ss"
      return f
    }()
  }
#endif
