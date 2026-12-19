#if os(macOS) && canImport(SwiftUI) && canImport(AppKit)
  import AgentIsolation
  import SwiftUI

  // MARK: - Anchor Preference for Live Routing Stage

  struct LiveRoutingAnchorKey: PreferenceKey {
    static var defaultValue: [String: Anchor<CGRect>] { [:] }

    static func reduce(
      value: inout [String: Anchor<CGRect>],
      nextValue: () -> [String: Anchor<CGRect>]
    ) {
      value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
  }

  // MARK: - Cubic Bezier Math (Zero-Allocation Path Evaluation for 15fps Canvas)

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

    func tangentAngle(at rawT: CGFloat, reversed: Bool = false) -> CGFloat {
      let t = max(0.001, min(0.999, rawT))
      let u = 1 - t
      let dx =
        3 * u * u * (p1.x - p0.x)
        + 6 * u * t * (p2.x - p1.x)
        + 3 * t * t * (p3.x - p2.x)
      let dy =
        3 * u * u * (p1.y - p0.y)
        + 6 * u * t * (p2.y - p1.y)
        + 3 * t * t * (p3.y - p2.y)
      let angle = atan2(dy, dx)
      return reversed ? angle + .pi : angle
    }

    func path() -> Path {
      var p = Path()
      p.move(to: p0)
      p.addCurve(to: p3, control1: p1, control2: p2)
      return p
    }
  }

  // MARK: - 60fps Minimalist Hairline & Luminous Comet Canvas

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

    var body: some View {
      GeometryReader { proxy in
        if needsAnimation {
          TimelineView(.animation(minimumInterval: 1.0 / 60.0)) { timeline in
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

        // Precompute per-wire semantic state from currently animating records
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

        // 1. Clean hairline S-curves (Sources -> Hub)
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

        // 2. Clean hairline S-curves (Hub -> Targets)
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

        // Hub entry & exit port terminals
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

        // 3. Minimalist luminous comets gliding cleanly through Hub (no roof-jump, no chevron clutter)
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
              // Calm breathing beacon at target port while waiting for upstream response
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
              // Fast request (e.g. 0ms DNS cache or quick local call): play crisp continuous out -> back round-trip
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
            // Blocked at Isolation Hub: rose comet bounces directly back from Hub -> Source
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

    /// Passes a luminous comet cleanly through the Hub:
    /// Leg A -> smooth dissolve into Hub port -> brief subtle Hub port glow -> Leg B.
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

      // Subtle Hub port transit glow while passing inside the Hub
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

    /// Minimalist tapered luminous comet along the exact Bezier curve.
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
        with: .color(Color.white.opacity(0.85 * alpha))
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

  // MARK: - Main Live Routing View (Magpie-Style Live Stage + Story + Stream)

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
      VStack(alignment: .leading, spacing: 14) {
        controlsBar

        if model.isLiveReplaying {
          replayBar
        }

        stageCard

        if let focused = snapshot.focusedRecord {
          storyCard(focused)
        }

        requestListSection
      }
    }

    // MARK: Top Controls Bar

    private var controlsBar: some View {
      HStack(spacing: 8) {
        // Live status indicator (pulses ONLY when flows are active)
        HStack(spacing: 6) {
          Circle()
            .fill(
              model.isLiveReplaying
                ? NativePalette.warning
                : (model.liveFlowPaused
                  ? NativePalette.textTertiary
                  : (snapshot.activeCount > 0 ? NativePalette.success : NativePalette.accent))
            )
            .frame(width: 7, height: 7)
          Text(
            model.isLiveReplaying
              ? model.L("回放中", "Replay")
              : (model.liveFlowPaused
                ? model.L("已暂停", "Paused")
                : (snapshot.activeCount > 0
                  ? model.L("\(snapshot.activeCount) 在途", "\(snapshot.activeCount) active")
                  : model.L("监听中", "Live")))
          )
          .font(.system(size: 11.5, weight: .semibold))
          .foregroundStyle(NativePalette.textPrimary)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(NativePalette.surfaceSubtle, in: Capsule())

        // Channel filter pills
        HStack(spacing: 4) {
          filterPill(.all, title: model.L("全部", "All"))
          filterPill(.networkAndDNS, title: model.L("网络 · DNS", "Net · DNS"))
          filterPill(.mcp, title: "MCP")
          filterPill(.hostBridge, title: model.L("宿主机", "Host"))
        }

        Spacer(minLength: 8)

        // Pause / Resume
        Button {
          model.toggleLiveFlowPause()
        } label: {
          Label(
            model.liveFlowPaused ? model.L("继续", "Resume") : model.L("暂停", "Pause"),
            systemImage: model.liveFlowPaused ? "play.fill" : "pause.fill"
          )
        }
        .buttonStyle(NativeSecondaryButtonStyle())
        .disabled(model.isLiveReplaying)

        // Privacy mask
        Button {
          model.liveFlowPrivacyMask.toggle()
        } label: {
          Image(systemName: masked ? "eye.slash" : "eye")
            .foregroundStyle(masked ? NativePalette.accent : NativePalette.textSecondary)
        }
        .buttonStyle(NativeIconButtonStyle())
        .help(model.L("隐私遮罩（隐藏域名与路径）", "Privacy mask (redact domains & paths)"))

        // Replay recent completed flows
        Button {
          if model.isLiveReplaying {
            model.stopLiveReplay()
          } else {
            model.startLiveReplay(from: nil)
          }
        } label: {
          Label(
            model.isLiveReplaying ? model.L("停止", "Stop") : model.L("回放", "Replay"),
            systemImage: model.isLiveReplaying ? "stop.fill" : "arrow.counterclockwise"
          )
        }
        .buttonStyle(NativeSecondaryButtonStyle())
        .disabled(!model.isLiveReplaying && snapshot.records.filter { !$0.isActive }.isEmpty)

        // Clear memory ring
        Button {
          model.clearLiveFlows()
        } label: {
          Image(systemName: "trash")
        }
        .buttonStyle(NativeIconButtonStyle())
        .disabled(snapshot.records.isEmpty)
        .help(model.L("清空记录", "Clear"))
      }
    }

    private func filterPill(_ filter: LiveFlowChannelFilter, title: String) -> some View {
      let selected = model.liveFlowChannelFilter == filter
      return Button {
        model.setLiveFlowChannelFilter(filter)
      } label: {
        Text(title)
          .font(.system(size: 11.5, weight: selected ? .semibold : .medium))
          .foregroundStyle(selected ? NativePalette.textPrimary : NativePalette.textSecondary)
          .padding(.horizontal, 9)
          .padding(.vertical, 4.5)
          .background(
            selected ? NativePalette.accent.opacity(0.14) : Color.clear,
            in: Capsule()
          )
          .overlay(
            Capsule()
              .stroke(selected ? NativePalette.accent.opacity(0.45) : NativePalette.border, lineWidth: 1)
          )
      }
      .buttonStyle(.plain)
    }

    // MARK: Replay Bar (Magpie-Style Silence-Compressed Scrubbing)

    private var replayBar: some View {
      let plan = model.liveReplayPlan
      let total = max(0.1, plan?.totalVirtualDuration ?? 1.0)
      let progress = max(0, min(1, model.liveReplayVirtualTime / total))

      return VStack(alignment: .leading, spacing: 8) {
        HStack(spacing: 8) {
          Text(model.L("时间轴回放", "Replay"))
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundStyle(NativePalette.warning)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(NativePalette.warning.opacity(0.14), in: Capsule())

          Text(String(format: "%.1fs / %.1fs", model.liveReplayVirtualTime, total))
            .font(.system(size: 11.5).monospacedDigit())
            .foregroundStyle(NativePalette.textSecondary)

          if let count = plan?.items.count {
            Text(model.L("· 共 \(count) 条请求（静默段已压缩）", "· \(count) flows (quiet gaps compressed)"))
              .font(.caption)
              .foregroundStyle(NativePalette.textTertiary)
          }

          Spacer()

          Button {
            model.cycleLiveReplaySpeed()
          } label: {
            Text("\(Int(model.liveReplaySpeed))×")
              .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
          }
          .buttonStyle(NativeSecondaryButtonStyle())

          Button {
            model.stopLiveReplay()
          } label: {
            Text(model.L("退出回放", "Exit replay"))
              .font(.system(size: 11.5, weight: .medium))
          }
          .buttonStyle(NativeSecondaryButtonStyle())
        }

        // Scrubbable progress bar with flow markers
        GeometryReader { geo in
          ZStack(alignment: .leading) {
            Capsule()
              .fill(NativePalette.border)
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
      .padding(.horizontal, 14)
      .padding(.vertical, 10)
      .background(NativePalette.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
      .overlay(
        RoundedRectangle(cornerRadius: 10, style: .continuous)
          .stroke(NativePalette.warning.opacity(0.45), lineWidth: 1)
      )
    }

    // MARK: Core 3-Column Magpie Stage Card

    private var stageCard: some View {
      VStack(alignment: .leading, spacing: 14) {
        // Unified compact header
        HStack(spacing: 8) {
          Text(model.L("实时流量", "Live Traffic"))
            .font(.system(size: 13.5, weight: .semibold))
            .foregroundStyle(NativePalette.textPrimary)

          Text(
            model.liveFlowSocketReady
              ? model.L("· 纯内存流", "· In-Memory")
              : model.L("· 连接中", "· Connecting")
          )
          .font(.system(size: 12))
          .foregroundStyle(NativePalette.textSecondary)

          Spacer()

          if model.pinnedLiveFlowID != nil && !model.isLiveReplaying {
            Button {
              model.pinnedLiveFlowID = nil
              model.syncLiveFlowSnapshot()
            } label: {
              Label(model.L("回到实时", "Live"), systemImage: "arrow.uturn.backward")
                .font(.system(size: 11.5, weight: .medium))
            }
            .buttonStyle(NativeSecondaryButtonStyle())
          }
        }

        // 3-column live stage with clean hairline curves & luminous comets
        HStack(alignment: .center, spacing: 0) {
          // Left Column: Active VMs / Agents
          VStack(spacing: 6) {
            if snapshot.sources.isEmpty {
              emptyStageSlot(
                icon: "terminal",
                title: model.L("暂无活跃沙箱", "No active sandboxes"),
                subtitle: model.L("启动 agentc run 自动接入", "Starts with agentc run")
              )
            } else {
              ForEach(snapshot.sources) { src in
                sourceTile(src)
              }
            }
          }
          .frame(width: 164)

          Spacer(minLength: 52)

          // Center Hub: Compact minimalist Gateway pill
          liveCenterHub
            .frame(width: 96)

          Spacer(minLength: 52)

          // Right Column: Dynamic Targets (stable vertical slots)
          VStack(spacing: 6) {
            if snapshot.targets.isEmpty {
              emptyStageSlot(
                icon: "arrow.left.arrow.right",
                title: model.L("等待流量", "Waiting for traffic"),
                subtitle: model.L("网络、DNS、MCP 与宿主机请求", "Network, DNS, MCP & Host")
              )
            } else {
              ForEach(snapshot.targets) { target in
                targetTile(target)
              }
            }
          }
          .frame(minWidth: 236, maxWidth: 312)
        }
        .padding(.vertical, 14)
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

        Divider().opacity(0.35)

        // Footer: Single-line narration + 3 unified inline stats
        HStack(spacing: 12) {
          Text(
            snapshot.caption.isEmpty
              ? model.L(
                "沙箱发起请求后，实时展示去程、中枢处理与回程路径。",
                "Requests leaving a sandbox animate live across outbound, hub, and return."
              )
              : (masked ? LiveFlowPrivacyMask.maskText(snapshot.caption) : snapshot.caption)
          )
          .font(.system(size: 12))
          .foregroundStyle(NativePalette.textSecondary)
          .lineLimit(1)
          .truncationMode(.middle)

          Spacer(minLength: 8)

          HStack(spacing: 14) {
            RoutingStageStat(value: "\(snapshot.totalRequests)", label: model.L("请求", "requests"), tint: NativePalette.textPrimary)
            RoutingStageStat(value: "\(snapshot.natAndCacheCount)", label: model.L("NAT/缓存", "NAT/cache"), tint: NativePalette.accent)
            Button {
              if let errRec = snapshot.records.first(where: { $0.isFailedOrBlocked }) {
                model.pinnedLiveFlowID = errRec.id
                model.syncLiveFlowSnapshot()
              }
            } label: {
              RoutingStageStat(
                value: "\(snapshot.issueCount)",
                label: model.L("异常", "issues"),
                tint: snapshot.issueCount > 0 ? NativePalette.danger : NativePalette.textSecondary
              )
            }
            .buttonStyle(.plain)
            .disabled(snapshot.issueCount == 0)
            .help(model.L("定位最新异常请求", "Jump to latest issue"))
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

    private func sourceTile(_ src: LiveFlowSourceNode) -> some View {
      let isFocused = snapshot.focusedRecord?.sourceKey == src.id
      let isActive = src.activeCount > 0
      let dotColor: Color = isActive
        ? NativePalette.accent
        : (src.isRunningVM ? NativePalette.success : NativePalette.textTertiary.opacity(0.6))

      return HStack(spacing: 8) {
        Circle()
          .fill(dotColor)
          .frame(width: 6, height: 6)

        VStack(alignment: .leading, spacing: 1.5) {
          Text(masked ? LiveFlowPrivacyMask.maskText(src.label) : src.label)
            .font(.system(size: 12, weight: isFocused ? .semibold : .medium))
            .foregroundStyle(NativePalette.textPrimary)
            .lineLimit(1)
          Text(src.subtitle)
            .font(.system(size: 10))
            .foregroundStyle(NativePalette.textTertiary)
            .lineLimit(1)
        }

        Spacer(minLength: 4)

        if src.activeCount > 0 {
          Text("\(src.activeCount)")
            .font(.system(size: 10, weight: .semibold).monospacedDigit())
            .foregroundStyle(NativePalette.accent)
            .padding(.horizontal, 5.5)
            .padding(.vertical, 1.5)
            .background(NativePalette.accent.opacity(0.11), in: Capsule())
        } else if src.totalCount > 0 {
          Text("\(src.totalCount)")
            .font(.system(size: 10).monospacedDigit())
            .foregroundStyle(NativePalette.textTertiary)
        }
      }
      .padding(.horizontal, 10)
      .padding(.vertical, 8)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(NativePalette.surfaceSubtle.opacity(0.75), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
      .overlay(
        RoundedRectangle(cornerRadius: 8, style: .continuous)
          .stroke(
            isFocused ? NativePalette.accent.opacity(0.45) : NativePalette.border,
            lineWidth: isFocused ? 1.0 : 0.75
          )
      )
      .anchorPreference(key: LiveRoutingAnchorKey.self, value: .bounds) { [src.id: $0] }
    }

    private var liveCenterHub: some View {
      let active = snapshot.activeCount
      return VStack(spacing: 5) {
        ZStack {
          RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(active > 0 ? NativePalette.primaryBg : NativePalette.surface)
            .frame(width: 28, height: 28)
            .overlay(
              RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(active > 0 ? Color.clear : NativePalette.borderStrong, lineWidth: 0.75)
            )
          Text("ac")
            .font(.system(size: 11, weight: .bold, design: .monospaced))
            .foregroundStyle(active > 0 ? NativePalette.primaryFg : NativePalette.textPrimary)
        }

        Text("Hub")
          .font(.system(size: 11.5, weight: .semibold))
          .foregroundStyle(NativePalette.textPrimary)

        if active > 0 {
          Text("\(active)")
            .font(.system(size: 9.5, weight: .semibold).monospacedDigit())
            .foregroundStyle(NativePalette.accent)
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .background(NativePalette.accent.opacity(0.11), in: Capsule())
        } else {
          Text("agentc")
            .font(.system(size: 9.5))
            .foregroundStyle(NativePalette.textTertiary)
        }
      }
      .padding(.horizontal, 10)
      .padding(.vertical, 12)
      .frame(maxWidth: .infinity)
      .background(NativePalette.surfaceSubtle.opacity(0.85), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
      .overlay(
        RoundedRectangle(cornerRadius: 11, style: .continuous)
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
        HStack(spacing: 7) {
          Circle()
            .fill(statusDot)
            .frame(width: 5.5, height: 5.5)

          channelBadge(target.channel)

          Text(displayLabel)
            .font(.system(size: 11.5, weight: isFocused ? .semibold : .medium, design: .monospaced))
            .foregroundStyle(NativePalette.textPrimary)
            .lineLimit(1)
            .truncationMode(.middle)

          Spacer(minLength: 6)

          if recentError {
            Text(model.L("异常", "ERR"))
              .font(.system(size: 9, weight: .semibold))
              .foregroundStyle(NativePalette.danger)
          } else if let ms = target.lastLatencyMs {
            Text("\(ms)ms")
              .font(.system(size: 10.5, weight: .medium).monospacedDigit())
              .foregroundStyle(target.cacheHits > 0 && ms == 0 ? NativePalette.success : NativePalette.textSecondary)
          } else if target.bytesDown > 0 {
            Text("↓\(LiveFlowStore.formatBytesCompact(target.bytesDown))")
              .font(.system(size: 10).monospacedDigit())
              .foregroundStyle(NativePalette.textSecondary)
          } else {
            Text("\(target.totalCount)×")
              .font(.system(size: 10).monospacedDigit())
              .foregroundStyle(NativePalette.textTertiary)
          }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7.5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(NativePalette.surfaceSubtle.opacity(0.75), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
          RoundedRectangle(cornerRadius: 8, style: .continuous)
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

    private func emptyStageSlot(icon: String, title: String, subtitle: String) -> some View {
      VStack(spacing: 4) {
        Image(systemName: icon)
          .font(.system(size: 14))
          .foregroundStyle(NativePalette.textTertiary)
        Text(title)
          .font(.system(size: 11.5, weight: .medium))
          .foregroundStyle(NativePalette.textSecondary)
        Text(subtitle)
          .font(.system(size: 10))
          .foregroundStyle(NativePalette.textTertiary)
          .multilineTextAlignment(.center)
      }
      .padding(.horizontal, 10)
      .padding(.vertical, 14)
      .frame(maxWidth: .infinity)
      .background(NativePalette.surfaceSubtle.opacity(0.6), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
      .overlay(
        RoundedRectangle(cornerRadius: 9, style: .continuous)
          .stroke(NativePalette.border, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
      )
    }

    // MARK: Request Path Card (Clean 2-Row Summary + Breadcrumb)

    private func storyCard(_ rec: LiveFlowRecord) -> some View {
      let isPinned = model.pinnedLiveFlowID == rec.id
      let title = LiveFlowPrivacyMask.displayTitle(for: rec, masked: masked)
      let pColor = phaseColor(rec.phase)

      return VStack(alignment: .leading, spacing: 10) {
        // Row 1: Target identity + compact inline metrics + actions
        HStack(spacing: 8) {
          channelBadge(rec.channel)

          Text(title)
            .font(.system(size: 12, weight: .semibold, design: .monospaced))
            .foregroundStyle(NativePalette.textPrimary)
            .lineLimit(1)
            .truncationMode(.middle)

          if isPinned {
            Text(model.L("已固定", "Pinned"))
              .font(.system(size: 9.5, weight: .medium))
              .foregroundStyle(NativePalette.accent)
              .padding(.horizontal, 6)
              .padding(.vertical, 1.5)
              .background(NativePalette.accent.opacity(0.11), in: Capsule())
          }

          Spacer(minLength: 8)

          // Quiet inline metrics (zero duplication)
          HStack(spacing: 12) {
            HStack(spacing: 4.5) {
              Circle()
                .fill(pColor)
                .frame(width: 5.5, height: 5.5)
              Text(phaseLabel(rec.phase))
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(pColor)
            }

            if rec.cacheHit {
              Text("0ms")
                .font(.system(size: 11, weight: .medium).monospacedDigit())
                .foregroundStyle(NativePalette.success)
            } else if let dur = rec.durationMs {
              Text(formatLatency(dur))
                .font(.system(size: 11, weight: .medium).monospacedDigit())
                .foregroundStyle(NativePalette.textSecondary)
            } else if let ttft = rec.ttftMs {
              Text("TTFT \(formatLatency(ttft))")
                .font(.system(size: 11, weight: .medium).monospacedDigit())
                .foregroundStyle(NativePalette.textSecondary)
            }

            if rec.bytesUp > 0 || rec.bytesDown > 0 {
              Text("↑\(LiveFlowStore.formatBytesCompact(rec.bytesUp)) ↓\(LiveFlowStore.formatBytesCompact(rec.bytesDown))")
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(NativePalette.textSecondary)
            }

            if rec.pathRewritesIn > 0 || rec.pathRewritesOut > 0 {
              Text("NAT ↑\(rec.pathRewritesIn) ↓\(rec.pathRewritesOut)")
                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                .foregroundStyle(NativePalette.accent)
            }

            if let code = rec.statusCode {
              Text(rec.channel == .hostBridge ? "Exit \(code)" : "HTTP \(code)")
                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                .foregroundStyle(rec.isFailedOrBlocked ? NativePalette.danger : NativePalette.textSecondary)
            }
          }

          if !rec.isActive && !model.isLiveReplaying {
            Button {
              model.startLiveReplay(from: rec)
            } label: {
              Image(systemName: "arrow.counterclockwise")
                .font(.system(size: 11, weight: .medium))
            }
            .buttonStyle(NativeIconButtonStyle())
            .help(model.L("回放此条请求", "Replay this flow"))
          }

          if isPinned && !model.isLiveReplaying {
            Button {
              model.pinnedLiveFlowID = nil
              model.syncLiveFlowSnapshot()
            } label: {
              Image(systemName: "xmark")
                .font(.system(size: 10, weight: .semibold))
            }
            .buttonStyle(NativeIconButtonStyle())
            .help(model.L("取消固定", "Unpin"))
          }
        }

        Divider().opacity(0.35)

        // Row 2: Clean uniform hop breadcrumbs
        ScrollView(.horizontal, showsIndicators: false) {
          HStack(spacing: 6) {
            hopChip(
              masked ? LiveFlowPrivacyMask.maskText(rec.sourceLabel) : rec.sourceLabel,
              emphasized: false
            )
            Image(systemName: "arrow.right")
              .font(.system(size: 8.5, weight: .medium))
              .foregroundStyle(NativePalette.textTertiary)
            hopChip("Hub", emphasized: false)
            ForEach(Array(rec.hops.enumerated()), id: \.element.id) { idx, hop in
              Image(systemName: "arrow.right")
                .font(.system(size: 8.5, weight: .medium))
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
        }

        if rec.isFailedOrBlocked, let err = rec.errorMessage, !err.isEmpty {
          HStack(spacing: 6) {
            Circle()
              .fill(NativePalette.danger)
              .frame(width: 5, height: 5)
            Text(masked ? LiveFlowPrivacyMask.maskText(err) : err)
              .font(.system(size: 11))
              .foregroundStyle(NativePalette.danger)
              .lineLimit(1)
              .truncationMode(.tail)
          }
        }
      }
      .padding(.horizontal, 14)
      .padding(.vertical, 12)
      .background(NativePalette.surface, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
      .overlay(
        RoundedRectangle(cornerRadius: 11, style: .continuous)
          .stroke(isPinned ? NativePalette.accent.opacity(0.45) : NativePalette.border, lineWidth: 1)
      )
    }

    // MARK: Live Request List (Laser-Aligned Fixed-Column Table)

    private var requestListSection: some View {
      VStack(alignment: .leading, spacing: 8) {
        HStack {
          Text(model.L("最近请求", "Recent Requests"))
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(NativePalette.textSecondary)
          Spacer()
          Text(model.L("\(snapshot.records.count) 条", "\(snapshot.records.count)"))
            .font(.caption.monospacedDigit())
            .foregroundStyle(NativePalette.textTertiary)
        }

        if snapshot.records.isEmpty {
          NativeEmptyCardRow(
            text: model.L(
              "暂无请求记录，在沙箱中发起网络、MCP 或宿主机命令后将实时显示。",
              "No flows yet. Run any network, MCP, or host command in a sandbox."
            )
          )
        } else {
          VStack(spacing: 0) {
            ForEach(Array(snapshot.records.prefix(60).enumerated()), id: \.element.id) { idx, rec in
              requestRow(rec)
              if idx < min(snapshot.records.count, 60) - 1 {
                Divider().opacity(0.28).padding(.leading, 12)
              }
            }
          }
          .background(NativePalette.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
          .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
              .stroke(NativePalette.border, lineWidth: 1)
          )
        }
      }
    }

    private func requestRow(_ rec: LiveFlowRecord) -> some View {
      let isSelected = model.pinnedLiveFlowID == rec.id || (model.pinnedLiveFlowID == nil && snapshot.focusedRecord?.id == rec.id)
      let displayTitle = LiveFlowPrivacyMask.displayTitle(for: rec, masked: masked)
      let displayRoute = compactRowSubtitle(for: rec)
      let pColor = phaseColor(rec.phase)

      return Button {
        model.pinnedLiveFlowID = (model.pinnedLiveFlowID == rec.id) ? nil : rec.id
        model.syncLiveFlowSnapshot()
      } label: {
        HStack(spacing: 10) {
          // Col 1: Timestamp (fixed)
          Text(Self.timeFormatter.string(from: rec.startedAt))
            .font(.system(size: 10.5, design: .monospaced))
            .foregroundStyle(NativePalette.textTertiary)
            .frame(width: 54, alignment: .leading)

          // Col 2: Channel tag (fixed)
          channelBadge(rec.channel)
            .frame(width: 36, alignment: .leading)

          // Col 3: Target / Command (fixed)
          Text(displayTitle)
            .font(.system(size: 11.5, weight: .medium, design: .monospaced))
            .foregroundStyle(NativePalette.textPrimary)
            .lineLimit(1)
            .truncationMode(.middle)
            .frame(width: 168, alignment: .leading)

          // Col 4: Route / PathNAT note (flexible, left-aligned consistently)
          Text(displayRoute)
            .font(.system(size: 11))
            .foregroundStyle(NativePalette.textSecondary)
            .lineLimit(1)
            .truncationMode(.tail)
            .frame(maxWidth: .infinity, alignment: .leading)

          // Col 5: Traffic (fixed slot so Col 4 never shifts!)
          Group {
            if rec.bytesUp > 0 || rec.bytesDown > 0 {
              Text("↑\(LiveFlowStore.formatBytesCompact(rec.bytesUp)) ↓\(LiveFlowStore.formatBytesCompact(rec.bytesDown))")
                .foregroundStyle(NativePalette.textTertiary)
            } else {
              Text("—")
                .foregroundStyle(NativePalette.textTertiary.opacity(0.4))
            }
          }
          .font(.system(size: 10.5, design: .monospaced))
          .lineLimit(1)
          .frame(width: 112, alignment: .trailing)

          // Col 6: Latency (fixed)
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
          .font(.system(size: 10.5, weight: .medium).monospacedDigit())
          .frame(width: 48, alignment: .trailing)

          // Col 7: Status pill (fixed)
          Text(phaseLabel(rec.phase))
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(pColor)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(pColor.opacity(0.11), in: Capsule())
            .frame(width: 48, alignment: .trailing)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7.5)
        .background(isSelected ? NativePalette.accent.opacity(0.06) : Color.clear)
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
        // Minimal monospace command bar (2 lines default, expandable, copyable)
        HStack(alignment: .top, spacing: 8) {
          Text(displayCommand)
            .font(.system(size: 11, design: .monospaced))
            .foregroundStyle(NativePalette.textPrimary)
            .lineLimit(isCmdExpanded ? nil : 2)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture {
              if canExpandCmd {
                withAnimation(.snappy(duration: 0.14)) {
                  expandedCommandID = isCmdExpanded ? nil : rec.id
                }
              }
            }

          HStack(spacing: 4) {
            if canExpandCmd {
              Button {
                withAnimation(.snappy(duration: 0.14)) {
                  expandedCommandID = isCmdExpanded ? nil : rec.id
                }
              } label: {
                Text(isCmdExpanded ? model.L("收起", "Less") : model.L("展开", "More"))
                  .font(.system(size: 10, weight: .medium))
                  .foregroundStyle(NativePalette.textTertiary)
              }
              .buttonStyle(.plain)
            }

            Button {
              model.copyText(displayCommand, toastMessage: model.L("已复制命令", "Command copied"))
            } label: {
              Image(systemName: "doc.on.doc")
                .font(.system(size: 10.5))
                .foregroundStyle(NativePalette.textSecondary)
                .frame(width: 22, height: 22)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(model.L("复制命令", "Copy command"))
          }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(NativePalette.surfaceSubtle.opacity(0.8), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .overlay(
          RoundedRectangle(cornerRadius: 7, style: .continuous)
            .stroke(NativePalette.border, lineWidth: 0.6)
        )

        // Quiet single-line metadata + optional collapsed disclosure
        if showMetaRow {
          HStack(spacing: 10) {
            if let cwd = info?.cwd, !cwd.isEmpty {
              HStack(spacing: 3.5) {
                Image(systemName: "folder")
                  .font(.system(size: 9.5))
                  .foregroundStyle(NativePalette.textTertiary)
                Text(masked ? LiveFlowPrivacyMask.maskText(cwd) : cwd)
                  .font(.system(size: 10.5, design: .monospaced))
                  .foregroundStyle(NativePalette.textSecondary)
                  .lineLimit(1)
                  .truncationMode(.middle)
              }
            }

            if let auth = info?.authorization, !auth.isEmpty {
              Text(hostAuthorizationLabel(auth))
                .font(.system(size: 10.5))
                .foregroundStyle(auth == "deny" ? NativePalette.danger : NativePalette.textTertiary)
            } else if isLegacyEvent {
              Text(model.L("旧会话未上报详细参数，重启会话后生效", "Legacy session event · restart session for full args"))
                .font(.system(size: 10))
                .foregroundStyle(NativePalette.textTertiary)
            }

            if isTruncated {
              Text(model.L("参数已截断", "Truncated"))
                .font(.system(size: 10))
                .foregroundStyle(NativePalette.warning)
            }

            Spacer(minLength: 4)

            if hasExtra {
              Button {
                withAnimation(.snappy(duration: 0.14)) {
                  expandedHostDetailID = isMetaExpanded ? nil : rec.id
                }
              } label: {
                HStack(spacing: 3.5) {
                  Text(
                    !rewrites.isEmpty
                      ? model.L("详情 · \(rewrites.count) 处改写", "Details · \(rewrites.count) NAT")
                      : model.L("详情", "Details")
                  )
                  .font(.system(size: 10.5, weight: .medium))
                  Image(systemName: isMetaExpanded ? "chevron.up" : "chevron.down")
                    .font(.system(size: 8.5, weight: .semibold))
                }
                .foregroundStyle(NativePalette.textSecondary)
              }
              .buttonStyle(.plain)
            }
          }
        }

        if isMetaExpanded, hasExtra {
          VStack(alignment: .leading, spacing: 5) {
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
              VStack(alignment: .leading, spacing: 3) {
                Text("PathNAT")
                  .font(.system(size: 10, weight: .medium))
                  .foregroundStyle(NativePalette.textTertiary)
                ForEach(Array(rewrites.enumerated()), id: \.offset) { _, rw in
                  HStack(spacing: 5) {
                    Text(masked ? LiveFlowPrivacyMask.maskText(rw.from) : rw.from)
                      .foregroundStyle(NativePalette.textTertiary)
                      .lineLimit(1)
                      .truncationMode(.middle)
                    Image(systemName: "arrow.right")
                      .font(.system(size: 8))
                      .foregroundStyle(NativePalette.textTertiary)
                    Text(masked ? LiveFlowPrivacyMask.maskText(rw.to) : rw.to)
                      .foregroundStyle(NativePalette.textPrimary)
                      .lineLimit(1)
                      .truncationMode(.middle)
                  }
                  .font(.system(size: 10.5, design: .monospaced))
                }
              }
            }
          }
          .padding(.horizontal, 10)
          .padding(.vertical, 7)
          .frame(maxWidth: .infinity, alignment: .leading)
          .background(NativePalette.surfaceSubtle.opacity(0.45), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
      }
    }

    private func hostDetailKV(_ label: String, _ value: String, monospaced: Bool) -> some View {
      HStack(alignment: .firstTextBaseline, spacing: 8) {
        Text(label)
          .font(.system(size: 10, weight: .medium))
          .foregroundStyle(NativePalette.textTertiary)
          .frame(width: 34, alignment: .leading)
        Text(value)
          .font(monospaced ? .system(size: 10.5, design: .monospaced) : .system(size: 10.5))
          .foregroundStyle(NativePalette.textSecondary)
          .lineLimit(2)
          .truncationMode(.middle)
          .textSelection(.enabled)
      }
    }

    private func hostAuthorizationLabel(_ raw: String) -> String {
      switch raw {
      case "configured": return model.L("已配置", "Configured")
      case "cached": return model.L("会话缓存", "Session cached")
      case "once": return model.L("本次审批", "Approved once")
      case "session": return model.L("会话审批", "Session approved")
      case "always": return model.L("始终允许", "Always allowed")
      case "deny": return model.L("已拒绝", "Denied")
      default: return raw
      }
    }

    private func compactRowSubtitle(for rec: LiveFlowRecord) -> String {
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
          return "Path\(natSuffix)"
        }
        if rec.hostExec != nil {
          return model.L("无参数", "No args")
        }
        return model.L("宿主机命令", "Host exec")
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
      return "—"
    }

    private func formatLatency(_ ms: Int) -> String {
      if ms >= 1000 {
        return String(format: "%.1fs", Double(ms) / 1000.0)
      }
      return "\(ms)ms"
    }

    // MARK: Small UI Helpers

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
        .font(.system(size: 9, weight: .semibold, design: .monospaced))
        .foregroundStyle(NativePalette.textSecondary)
        .padding(.horizontal, 4.5)
        .padding(.vertical, 1.5)
        .background(NativePalette.surface, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
        .overlay(
          RoundedRectangle(cornerRadius: 4, style: .continuous)
            .stroke(NativePalette.border, lineWidth: 0.6)
        )
        .frame(width: 34)
    }

    private func hopChip(_ label: String, emphasized: Bool, tint: Color? = nil) -> some View {
      Text(label)
        .font(.system(size: 11, weight: emphasized ? .medium : .regular, design: .monospaced))
        .foregroundStyle(tint ?? (emphasized ? NativePalette.textPrimary : NativePalette.textSecondary))
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(
          (tint?.opacity(0.09) ?? NativePalette.surfaceSubtle),
          in: RoundedRectangle(cornerRadius: 6, style: .continuous)
        )
        .overlay(
          RoundedRectangle(cornerRadius: 6, style: .continuous)
            .stroke(tint?.opacity(0.28) ?? NativePalette.border, lineWidth: 0.6)
        )
    }

    private func metricKV(_ key: String, _ value: String, tint: Color) -> some View {
      HStack(spacing: 4) {
        Text(key)
          .font(.system(size: 11))
          .foregroundStyle(NativePalette.textTertiary)
        Text(value)
          .font(.system(size: 11, weight: .semibold).monospacedDigit())
          .foregroundStyle(tint)
      }
    }

    private func liveStatPill(value: String, label: String, tint: Color) -> some View {
      HStack(spacing: 4) {
        Text(value)
          .font(.system(size: 12, weight: .semibold).monospacedDigit())
          .foregroundStyle(tint)
        Text(label)
          .font(.system(size: 11))
          .foregroundStyle(NativePalette.textTertiary)
      }
    }

    private func phaseLabel(_ phase: LiveFlowPhase) -> String {
      switch phase {
      case .started: return model.L("进入", "Start")
      case .forwarding: return model.L("去程", "Out")
      case .responding: return model.L("回传", "Recv")
      case .done: return model.L("完成", "Done")
      case .blocked: return model.L("拦截", "Block")
      case .failed: return model.L("失败", "Fail")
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
      case .network: return NativePalette.accent
      case .dns: return Color(nsColor: .systemTeal)
      case .mcp: return Color(nsColor: .systemIndigo)
      case .hostBridge: return Color(nsColor: .systemOrange)
      }
    }

    private func sourceAccent(_ idx: Int) -> Color {
      let palette: [Color] = [
        NativePalette.accent,
        Color(nsColor: .systemIndigo),
        Color(nsColor: .systemTeal),
        Color(nsColor: .systemOrange),
        Color(nsColor: .systemPurple),
        Color(nsColor: .systemPink),
      ]
      return palette[idx % palette.count]
    }

    private static let timeFormatter: DateFormatter = {
      let f = DateFormatter()
      f.dateFormat = "HH:mm:ss"
      return f
    }()
  }
#endif
