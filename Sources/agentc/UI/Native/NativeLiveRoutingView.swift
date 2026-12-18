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

  // MARK: - Geometric Light Particle & Wire Overlay Canvas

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
          TimelineView(.periodic(from: .now, by: 1.0 / 15.0)) { timeline in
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
        let activeSourceIDs = Set(snapshot.animatingRecords.map(\.sourceKey))

        // 1. Base static hairline wires (Sources -> Hub)
        for src in snapshot.sources {
          guard let a = anchors[src.id] else { continue }
          let rect = proxy[a]
          guard rect.width > 0 else { continue }
          let curve = makeWire(from: rect, to: hubRect)
          let isFocused = focused?.sourceKey == src.id
          let isActive = activeSourceIDs.contains(src.id)
          if isActive && !reduceMotion {
            drawFlowingWire(
              context: &context,
              curve: curve,
              color: sourceAccent(src.accentIndex),
              now: now,
              reverse: false,
              lineWidth: 1.55
            )
          } else if isFocused {
            context.stroke(
              curve.path(),
              with: .color(sourceAccent(src.accentIndex).opacity(0.85)),
              style: StrokeStyle(lineWidth: 1.5, lineCap: .round)
            )
          } else {
            context.stroke(
              curve.path(),
              with: .color(NativePalette.borderStrong.opacity(0.42)),
              style: StrokeStyle(lineWidth: 1.0, lineCap: .round)
            )
          }
        }

        // 2. Base static hairline wires (Hub -> Targets)
        for target in snapshot.targets {
          guard let a = anchors[target.id] else { continue }
          let rect = proxy[a]
          guard rect.width > 0 else { continue }
          let curve = makeWire(from: hubRect, to: rect)
          let isFocused = focused?.targetKey == target.id
          let matchingAnimating = snapshot.animatingRecords.first(where: { $0.targetKey == target.id })
          let color = channelColor(target.channel, failed: target.lastError != nil && target.activeCount == 0 && isFocused && (focused?.isFailedOrBlocked == true))

          if let anim = matchingAnimating, !reduceMotion {
            let isReturning = anim.phase == .responding || anim.phase == .done || anim.isFailedOrBlocked
            let wireColor: Color =
              anim.isFailedOrBlocked
              ? NativePalette.danger
              : (anim.phase == .done || anim.phase == .responding ? NativePalette.success : color)
            drawFlowingWire(
              context: &context,
              curve: curve,
              color: wireColor,
              now: now,
              reverse: isReturning,
              lineWidth: 1.6
            )
          } else if isFocused {
            let focusColor: Color = (focused?.isFailedOrBlocked == true) ? NativePalette.danger : color
            context.stroke(
              curve.path(),
              with: .color(focusColor.opacity(0.85)),
              style: StrokeStyle(lineWidth: 1.5, lineCap: .round)
            )
          } else {
            context.stroke(
              curve.path(),
              with: .color(NativePalette.borderStrong.opacity(0.42)),
              style: StrokeStyle(lineWidth: 1.0, lineCap: .round)
            )
          }
        }

        // 3. Geometric light particles flying outbound, held/breathing at target, or returning home
        let sourceIndexMap = Dictionary(uniqueKeysWithValues: snapshot.sources.map { ($0.id, $0.accentIndex) })
        for rec in snapshot.animatingRecords {
          guard let srcAnchor = anchors[rec.sourceKey],
            let dstAnchor = anchors[rec.targetKey]
          else { continue }
          let srcRect = proxy[srcAnchor]
          let dstRect = proxy[dstAnchor]
          guard srcRect.width > 0, dstRect.width > 0 else { continue }

          let legIn = makeWire(from: srcRect, to: hubRect)
          let legOut = makeWire(from: hubRect, to: dstRect)
          let hubArc = makeHubTopArc(inEnd: legIn.p3, outStart: legOut.p0, hubRect: hubRect)

          let srcColor = sourceAccent(sourceIndexMap[rec.sourceKey] ?? 0)
          let chanColor = channelColor(rec.channel, failed: rec.isFailedOrBlocked)

          switch rec.phase {
          case .started, .forwarding:
            // Outbound flight: Source -> Hub top arc -> Target (0.85s), then dock at target
            let elapsed = max(0, now.timeIntervalSince(rec.startedAt))
            let flightDuration: TimeInterval = 0.85
            if reduceMotion {
              drawGeometricParticle(
                context: &context,
                at: legOut.p3,
                angle: 0,
                color: srcColor,
                haloOpacity: 0.25,
                showChevron: false
              )
            } else if elapsed < flightDuration {
              let p = CGFloat(elapsed / flightDuration)
              let (pt, angle) = sampleThreeLegPath(
                leg1: legIn, arc: hubArc, leg2: legOut, progress: p, reversed: false
              )
              drawGeometricParticle(
                context: &context,
                at: pt,
                angle: angle,
                color: srcColor,
                haloOpacity: 0.28,
                showChevron: true
              )
            } else {
              // Docked at target waiting for first byte (gentle 1.2s pulse)
              let phase = sin(now.timeIntervalSinceReferenceDate * (.pi * 2 / 1.2))
              let alpha = 0.55 + 0.45 * ((phase + 1) / 2)
              drawGeometricParticle(
                context: &context,
                at: legOut.p3,
                angle: 0,
                color: chanColor.opacity(alpha),
                haloOpacity: 0.28 * alpha,
                showChevron: false
              )
            }

          case .responding:
            // Breathing emerald/channel glow at target + gentle return pulse traveling home
            let t = now.timeIntervalSinceReferenceDate
            let pulse = 0.52 + 0.48 * ((sin(t * (.pi * 2 / 1.1)) + 1) / 2)
            drawGeometricParticle(
              context: &context,
              at: legOut.p3,
              angle: .pi,
              color: NativePalette.success.opacity(pulse),
              haloOpacity: 0.30 * pulse,
              showChevron: false
            )
            if !reduceMotion {
              let cycle = CGFloat((t.truncatingRemainder(dividingBy: 1.35)) / 1.35)
              let (pt, angle) = sampleThreeLegPath(
                leg1: legIn, arc: hubArc, leg2: legOut, progress: cycle, reversed: true
              )
              drawGeometricParticle(
                context: &context,
                at: pt,
                angle: angle,
                color: NativePalette.success,
                haloOpacity: 0.22,
                showChevron: true,
                radius: 3.5
              )
            }

          case .done:
            // Return trip home: Target -> Hub top arc -> Source (1.1s)
            guard let ended = rec.endedAt else { continue }
            let sinceEnd = max(0, now.timeIntervalSince(ended))
            let returnDuration: TimeInterval = rec.cacheHit ? 0.65 : 1.05
            guard sinceEnd <= returnDuration else { continue }
            if !reduceMotion {
              let p = CGFloat(sinceEnd / returnDuration)
              let (pt, angle) = sampleThreeLegPath(
                leg1: legIn, arc: hubArc, leg2: legOut, progress: p, reversed: true
              )
              drawGeometricParticle(
                context: &context,
                at: pt,
                angle: angle,
                color: NativePalette.success,
                haloOpacity: 0.30,
                showChevron: true
              )
            }

          case .failed, .blocked:
            // Error / blocked bounce back: Target -> Hub -> Source in danger red
            guard let ended = rec.endedAt else { continue }
            let sinceEnd = max(0, now.timeIntervalSince(ended))
            let returnDuration: TimeInterval = 1.1
            guard sinceEnd <= returnDuration else { continue }
            if !reduceMotion {
              let p = CGFloat(sinceEnd / returnDuration)
              let (pt, angle) = sampleThreeLegPath(
                leg1: legIn, arc: hubArc, leg2: legOut, progress: p, reversed: true
              )
              drawGeometricParticle(
                context: &context,
                at: pt,
                angle: angle,
                color: NativePalette.danger,
                haloOpacity: 0.32,
                showChevron: true
              )
            }
          }
        }
      }
    }

    private func makeWire(from: CGRect, to: CGRect) -> CubicCurve {
      let start = CGPoint(x: from.maxX + 1, y: from.midY)
      let end = CGPoint(x: to.minX - 1, y: to.midY)
      let span = max(compact ? 10 : 18, abs(end.x - start.x) * (compact ? 0.45 : 0.52))
      return CubicCurve(
        p0: start,
        p1: CGPoint(x: start.x + span, y: start.y),
        p2: CGPoint(x: end.x - span, y: end.y),
        p3: end
      )
    }

    /// Magpie-inspired top-edge arc clearing the Hub center text.
    private func makeHubTopArc(inEnd: CGPoint, outStart: CGPoint, hubRect: CGRect) -> CubicCurve {
      let clearanceY = hubRect.minY - (compact ? 5 : 7)
      let cy = (8 * clearanceY - inEnd.y - outStart.y) / 6
      return CubicCurve(
        p0: inEnd,
        p1: CGPoint(x: inEnd.x, y: cy),
        p2: CGPoint(x: outStart.x, y: cy),
        p3: outStart
      )
    }

    private func sampleThreeLegPath(
      leg1: CubicCurve,
      arc: CubicCurve,
      leg2: CubicCurve,
      progress rawP: CGFloat,
      reversed: Bool
    ) -> (CGPoint, CGFloat) {
      let p = max(0, min(1, rawP))
      // Ease in-out cubic for physical motion
      let eased = p < 0.5 ? 4 * p * p * p : 1 - pow(-2 * p + 2, 3) / 2
      let u = reversed ? (1 - eased) : eased
      if u < 0.42 {
        let local = u / 0.42
        return (leg1.point(at: local), leg1.tangentAngle(at: local, reversed: reversed))
      } else if u < 0.58 {
        let local = (u - 0.42) / 0.16
        return (arc.point(at: local), arc.tangentAngle(at: local, reversed: reversed))
      } else {
        let local = (u - 0.58) / 0.42
        return (leg2.point(at: local), leg2.tangentAngle(at: local, reversed: reversed))
      }
    }

    private func drawFlowingWire(
      context: inout GraphicsContext,
      curve: CubicCurve,
      color: Color,
      now: Date,
      reverse: Bool,
      lineWidth: CGFloat
    ) {
      let dashCycle: CGFloat = 10
      let speed: Double = 24  // px/sec
      let rawOffset = CGFloat((now.timeIntervalSinceReferenceDate * speed).truncatingRemainder(dividingBy: Double(dashCycle)))
      let phase = reverse ? rawOffset : -rawOffset
      // Soft under-glow
      context.stroke(
        curve.path(),
        with: .color(color.opacity(0.18)),
        style: StrokeStyle(lineWidth: lineWidth + 2.2, lineCap: .round)
      )
      // Animated flowing dashes
      context.stroke(
        curve.path(),
        with: .color(color.opacity(0.92)),
        style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, dash: [4.5, 5.5], dashPhase: phase)
      )
    }

    private func drawGeometricParticle(
      context: inout GraphicsContext,
      at point: CGPoint,
      angle: CGFloat,
      color: Color,
      haloOpacity: Double,
      showChevron: Bool,
      radius rawRadius: CGFloat = 4.2
    ) {
      let radius = compact ? rawRadius * 0.8 : rawRadius
      // Soft geometric halo
      let haloR = radius * 2.35
      let haloRect = CGRect(x: point.x - haloR, y: point.y - haloR, width: haloR * 2, height: haloR * 2)
      context.fill(Path(ellipseIn: haloRect), with: .color(color.opacity(haloOpacity)))

      // Crisp core dot with inner specular highlight
      let coreRect = CGRect(x: point.x - radius, y: point.y - radius, width: radius * 2, height: radius * 2)
      context.fill(Path(ellipseIn: coreRect), with: .color(color))
      let innerR = radius * 0.42
      let innerRect = CGRect(x: point.x - innerR, y: point.y - innerR, width: innerR * 2, height: innerR * 2)
      context.fill(Path(ellipseIn: innerRect), with: .color(Color.white.opacity(0.75)))

      if showChevron {
        // Tiny trailing directional chevron (geometric, zero icon clutter)
        let cosA = cos(angle)
        let sinA = sin(angle)
        let tipOffset: CGFloat = compact ? 3.2 : 4.2
        let wing: CGFloat = compact ? 2.4 : 3.1
        let tip = CGPoint(x: point.x + cosA * (radius + tipOffset), y: point.y + sinA * (radius + tipOffset))
        let back = CGPoint(x: point.x + cosA * (radius + 0.5), y: point.y + sinA * (radius + 0.5))
        let perpX = -sinA * wing
        let perpY = cosA * wing
        var chev = Path()
        chev.move(to: CGPoint(x: back.x + perpX, y: back.y + perpY))
        chev.addLine(to: tip)
        chev.addLine(to: CGPoint(x: back.x - perpX, y: back.y - perpY))
        context.stroke(
          chev,
          with: .color(color.opacity(0.92)),
          style: StrokeStyle(lineWidth: compact ? 1.2 : 1.4, lineCap: .round, lineJoin: .round)
        )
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

    private func channelColor(_ channel: LiveFlowChannel, failed: Bool) -> Color {
      if failed { return NativePalette.danger }
      switch channel {
      case .network: return NativePalette.accent
      case .dns: return Color(nsColor: .systemTeal)
      case .mcp: return Color(nsColor: .systemIndigo)
      case .hostBridge: return Color(nsColor: .systemOrange)
      }
    }
  }

  // MARK: - Main Live Routing View (Magpie-Style Live Stage + Story + Stream)

  struct LiveRoutingMapPane: View {
    @Bindable var model: NativeAppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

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
              ? model.L("回放中", "Replaying")
              : (model.liveFlowPaused
                ? model.L("已暂停", "Paused")
                : (snapshot.activeCount > 0
                  ? model.L("\(snapshot.activeCount) 个请求在途", "\(snapshot.activeCount) in flight")
                  : model.L("实时监听", "Live")))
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
          filterPill(.networkAndDNS, title: model.L("网络 & DNS", "Network & DNS"))
          filterPill(.mcp, title: "MCP")
          filterPill(.hostBridge, title: "HostBridge")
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

        // Privacy mask (Magpie "Hide accounts" equivalent for safe screenshots)
        Button {
          model.liveFlowPrivacyMask.toggle()
        } label: {
          Image(systemName: masked ? "eye.slash.fill" : "eye")
            .foregroundStyle(masked ? NativePalette.accent : NativePalette.textSecondary)
        }
        .buttonStyle(NativeIconButtonStyle())
        .help(model.L("隐私遮罩（隐藏域名与路径便于截图）", "Privacy mask (redact domains & paths for screenshots)"))

        // Replay recent completed flows
        Button {
          if model.isLiveReplaying {
            model.stopLiveReplay()
          } else {
            model.startLiveReplay(from: nil)
          }
        } label: {
          Label(
            model.isLiveReplaying ? model.L("停止回放", "Stop") : model.L("回放", "Replay"),
            systemImage: model.isLiveReplaying ? "stop.fill" : "gobackward"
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
        .help(model.L("清空内存流记录", "Clear in-memory flows"))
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
        // Minimal 2-line header
        HStack(alignment: .firstTextBaseline, spacing: 8) {
          Text(model.L("实时请求流向舞台", "Live Request Flow Stage"))
            .font(.system(size: 13.5, weight: .semibold))
            .foregroundStyle(NativePalette.textPrimary)

          Text(
            model.liveFlowSocketReady
              ? model.L("· Unix Socket 实时流 · 零落盘", "· Unix Socket · In-Memory")
              : model.L("· 等待本地通道就绪", "· Socket initializing")
          )
          .font(.system(size: 12))
          .foregroundStyle(NativePalette.textSecondary)

          Spacer()

          if model.pinnedLiveFlowID != nil && !model.isLiveReplaying {
            Button {
              model.pinnedLiveFlowID = nil
              model.syncLiveFlowSnapshot()
            } label: {
              Label(model.L("回到实时", "Back to live"), systemImage: "dot.radiowaves.left.and.right")
                .font(.system(size: 11.5, weight: .medium))
            }
            .buttonStyle(NativeSecondaryButtonStyle())
          }
        }

        // 3-column live stage with geometric particle canvas
        HStack(alignment: .center, spacing: 0) {
          // Left Column: Active VMs / Agents
          VStack(spacing: 8) {
            if snapshot.sources.isEmpty {
              emptyStageSlot(
                icon: "desktopcomputer",
                title: model.L("暂无运行中沙箱", "No active sandboxes"),
                subtitle: model.L("启动 agentc run 后自动接入", "Appears when agentc run starts")
              )
            } else {
              ForEach(snapshot.sources) { src in
                sourceTile(src)
              }
            }
          }
          .frame(width: 176)

          Spacer(minLength: 42)

          // Center Hub: agentc Gateway
          liveCenterHub
            .frame(width: 146)

          Spacer(minLength: 42)

          // Right Column: Dynamic Targets (Network / DNS / MCP / HostBridge)
          VStack(spacing: 6) {
            if snapshot.targets.isEmpty {
              emptyStageSlot(
                icon: "point.3.connected.trianglepath.dotted",
                title: model.L("等待请求经过网关", "Waiting for traffic"),
                subtitle: model.L("网络、DoH、MCP、HostBridge 实时呈现", "Network, DoH, MCP & HostBridge appear live")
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
        .padding(.horizontal, 4)
        .frame(minHeight: 220)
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

        // Footer: Single-line narration + 3 counters
        HStack(spacing: 12) {
          Text(
            snapshot.caption.isEmpty
              ? model.L(
                "每条穿出沙箱的请求都会在这里实时展示去程、中枢处理与回程路径。",
                "Every request leaving a sandbox plays live here — outbound, hub handling, and return."
              )
              : (masked ? LiveFlowPrivacyMask.maskText(snapshot.caption) : snapshot.caption)
          )
          .font(.system(size: 12))
          .foregroundStyle(NativePalette.textSecondary)
          .lineLimit(1)
          .truncationMode(.middle)

          Spacer(minLength: 8)

          HStack(spacing: 14) {
            liveStatPill(value: "\(snapshot.totalRequests)", label: model.L("请求", "requests"), tint: NativePalette.textPrimary)
            liveStatPill(value: "\(snapshot.natAndCacheCount)", label: model.L("NAT/缓存", "NAT/cache"), tint: NativePalette.accent)
            Button {
              if let errRec = snapshot.records.first(where: { $0.isFailedOrBlocked }) {
                model.pinnedLiveFlowID = errRec.id
                model.syncLiveFlowSnapshot()
              }
            } label: {
              liveStatPill(
                value: "\(snapshot.issueCount)",
                label: model.L("失败/拦截", "issues"),
                tint: snapshot.issueCount > 0 ? NativePalette.danger : NativePalette.textSecondary
              )
            }
            .buttonStyle(.plain)
            .disabled(snapshot.issueCount == 0)
            .help(model.L("定位最新一条失败或被拦截的请求", "Jump to latest failed or blocked request"))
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
      let color = sourceAccent(src.accentIndex)
      let justReturned = src.lastReturnAt.map { Date().timeIntervalSince($0) < 1.1 } ?? false

      return HStack(spacing: 9) {
        Circle()
          .fill(src.activeCount > 0 || src.isRunningVM ? color : NativePalette.textTertiary)
          .frame(width: 8, height: 8)

        VStack(alignment: .leading, spacing: 2) {
          Text(masked ? LiveFlowPrivacyMask.maskText(src.label) : src.label)
            .font(.system(size: 12.5, weight: isFocused ? .semibold : .medium))
            .foregroundStyle(NativePalette.textPrimary)
            .lineLimit(1)
          Text(src.subtitle)
            .font(.system(size: 10.5))
            .foregroundStyle(NativePalette.textTertiary)
            .lineLimit(1)
        }

        Spacer(minLength: 4)

        if src.activeCount > 0 {
          Text("\(src.activeCount)")
            .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
            .foregroundStyle(color)
            .padding(.horizontal, 6)
            .padding(.vertical, 1.5)
            .background(color.opacity(0.14), in: Capsule())
        } else if src.totalCount > 0 {
          Text("\(src.totalCount)")
            .font(.system(size: 10.5).monospacedDigit())
            .foregroundStyle(NativePalette.textTertiary)
        }
      }
      .padding(.horizontal, 11)
      .padding(.vertical, 9)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(
        isFocused ? color.opacity(0.08) : NativePalette.surfaceSubtle,
        in: RoundedRectangle(cornerRadius: 9, style: .continuous)
      )
      .overlay(
        RoundedRectangle(cornerRadius: 9, style: .continuous)
          .stroke(
            justReturned
              ? NativePalette.success.opacity(0.75)
              : (isFocused ? color.opacity(0.55) : NativePalette.border),
            lineWidth: isFocused || justReturned ? 1.2 : 1
          )
      )
      .anchorPreference(key: LiveRoutingAnchorKey.self, value: .bounds) { [src.id: $0] }
    }

    private var liveCenterHub: some View {
      let active = snapshot.activeCount
      return VStack(spacing: 5) {
        ZStack {
          RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(active > 0 ? NativePalette.accent.opacity(0.14) : NativePalette.surfaceSubtle)
            .frame(width: 34, height: 34)
          Image(systemName: "arrow.left.arrow.right.circle.fill")
            .font(.system(size: 16, weight: .medium))
            .foregroundStyle(active > 0 ? NativePalette.accent : NativePalette.textSecondary)
        }

        Text("agentc")
          .font(.system(size: 12.5, weight: .semibold))
          .foregroundStyle(NativePalette.textPrimary)

        Text(model.L("隔离路由中枢", "Isolation Hub"))
          .font(.system(size: 10.5))
          .foregroundStyle(NativePalette.textTertiary)

        Text(
          active > 0
            ? model.L("\(active) 条活跃", "\(active) active")
            : "DoH · PathNAT"
        )
        .font(.system(size: 10, weight: .medium).monospacedDigit())
        .foregroundStyle(active > 0 ? NativePalette.accent : NativePalette.textSecondary)
        .padding(.horizontal, 8)
        .padding(.vertical, 2)
        .background(
          (active > 0 ? NativePalette.accent : NativePalette.borderStrong).opacity(0.12),
          in: Capsule()
        )
      }
      .padding(.horizontal, 12)
      .padding(.vertical, 12)
      .frame(maxWidth: .infinity)
      .background(NativePalette.surfaceSubtle, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
      .overlay(
        RoundedRectangle(cornerRadius: 12, style: .continuous)
          .stroke(
            active > 0 ? NativePalette.accent.opacity(0.5) : NativePalette.borderStrong,
            lineWidth: 1.1
          )
      )
      .anchorPreference(key: LiveRoutingAnchorKey.self, value: .bounds) { ["live-hub": $0] }
    }

    private func targetTile(_ target: LiveFlowTargetNode) -> some View {
      let isFocused = snapshot.focusedRecord?.targetKey == target.id
      let color = channelColor(target.channel)
      let recentError = target.lastErrorAt.map { Date().timeIntervalSince($0) < 3.5 } ?? false
      let displayLabel = LiveFlowPrivacyMask.displayTargetLabel(
        for: target.label, channel: target.channel, masked: masked
      )

      return Button {
        if let rec = snapshot.records.first(where: { $0.targetKey == target.id }) {
          model.pinnedLiveFlowID = (model.pinnedLiveFlowID == rec.id) ? nil : rec.id
          model.syncLiveFlowSnapshot()
        }
      } label: {
        HStack(spacing: 8) {
          channelBadge(target.channel)

          VStack(alignment: .leading, spacing: 1.5) {
            HStack(spacing: 5) {
              Text(displayLabel)
                .font(.system(size: 11.5, weight: isFocused ? .semibold : .medium, design: .monospaced))
                .foregroundStyle(NativePalette.textPrimary)
                .lineLimit(1)
                .truncationMode(.middle)
              if recentError {
                Text(model.L("异常", "ERR"))
                  .font(.system(size: 9, weight: .bold))
                  .foregroundStyle(NativePalette.danger)
                  .padding(.horizontal, 4.5)
                  .padding(.vertical, 1)
                  .background(NativePalette.danger.opacity(0.14), in: Capsule())
              }
            }
            if !target.subtitle.isEmpty {
              Text(masked ? LiveFlowPrivacyMask.maskText(target.subtitle) : target.subtitle)
                .font(.system(size: 10))
                .foregroundStyle(NativePalette.textTertiary)
                .lineLimit(1)
                .truncationMode(.middle)
            }
          }

          Spacer(minLength: 6)

          VStack(alignment: .trailing, spacing: 1.5) {
            HStack(spacing: 4) {
              if target.activeCount > 0 {
                Circle()
                  .fill(NativePalette.success)
                  .frame(width: 5.5, height: 5.5)
              }
              if let ms = target.lastLatencyMs {
                Text("\(ms)ms")
                  .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                  .foregroundStyle(NativePalette.textSecondary)
              } else {
                Text("\(target.totalCount)×")
                  .font(.system(size: 10.5).monospacedDigit())
                  .foregroundStyle(NativePalette.textSecondary)
              }
            }
            if target.bytesUp > 0 || target.bytesDown > 0 {
              Text("↑\(LiveFlowStore.formatBytesCompact(target.bytesUp)) ↓\(LiveFlowStore.formatBytesCompact(target.bytesDown))")
                .font(.system(size: 9.5).monospacedDigit())
                .foregroundStyle(NativePalette.textTertiary)
            } else if target.cacheHits > 0 {
              Text(model.L("\(target.cacheHits) 命中", "\(target.cacheHits) hit"))
                .font(.system(size: 9.5))
                .foregroundStyle(NativePalette.success)
            }
          }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
          isFocused ? color.opacity(0.08) : NativePalette.surfaceSubtle,
          in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        )
        .overlay(
          RoundedRectangle(cornerRadius: 8, style: .continuous)
            .stroke(
              recentError
                ? NativePalette.danger.opacity(0.65)
                : (isFocused ? color.opacity(0.55) : NativePalette.border),
              lineWidth: isFocused || recentError ? 1.2 : 1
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

    // MARK: Request Story Panel ("How this request was routed")

    private func storyCard(_ rec: LiveFlowRecord) -> some View {
      let isPinned = model.pinnedLiveFlowID == rec.id
      let title = LiveFlowPrivacyMask.displayTitle(for: rec, masked: masked)

      return VStack(alignment: .leading, spacing: 10) {
        HStack(spacing: 8) {
          channelBadge(rec.channel)
          Text(
            isPinned
              ? model.L("已固定 · 这条请求的往返路径", "Pinned · How this request was routed")
              : model.L("最近请求的往返路径", "How the latest request was routed")
          )
          .font(.system(size: 12.5, weight: .semibold))
          .foregroundStyle(NativePalette.textPrimary)

          Text(title)
            .font(.system(size: 12, design: .monospaced))
            .foregroundStyle(NativePalette.textSecondary)
            .lineLimit(1)
            .truncationMode(.middle)

          Spacer()

          if !rec.isActive && !model.isLiveReplaying {
            Button {
              model.startLiveReplay(from: rec)
            } label: {
              Label(model.L("回放此条", "Replay"), systemImage: "play.circle")
                .font(.system(size: 11.5))
            }
            .buttonStyle(NativeSecondaryButtonStyle())
          }

          if isPinned && !model.isLiveReplaying {
            Button {
              model.pinnedLiveFlowID = nil
              model.syncLiveFlowSnapshot()
            } label: {
              Text(model.L("取消固定", "Unpin"))
                .font(.system(size: 11.5))
            }
            .buttonStyle(NativeSecondaryButtonStyle())
          }
        }

        // Hop breadcrumbs: Source -> Hub -> Transit -> Landing -> Target
        ScrollView(.horizontal, showsIndicators: false) {
          HStack(spacing: 6) {
            hopChip(masked ? LiveFlowPrivacyMask.maskText(rec.sourceLabel) : rec.sourceLabel, tint: NativePalette.accent)
            Image(systemName: "arrow.right")
              .font(.system(size: 9, weight: .semibold))
              .foregroundStyle(NativePalette.textTertiary)
            hopChip("agentc Hub", tint: NativePalette.textSecondary)
            ForEach(rec.hops, id: \.id) { hop in
              Image(systemName: "arrow.right")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(NativePalette.textTertiary)
              let label = masked ? LiveFlowPrivacyMask.maskText(hop.label) : hop.label
              hopChip(
                label,
                tint: hop.role == "cache"
                  ? NativePalette.success
                  : (hop.role == "landing" ? NativePalette.accent : NativePalette.textPrimary)
              )
            }
          }
        }

        // Metrics strip
        HStack(spacing: 16) {
          metricKV(model.L("状态", "Phase"), phaseLabel(rec.phase), tint: phaseColor(rec.phase))
          if let ttft = rec.ttftMs {
            metricKV("TTFT", "\(ttft)ms", tint: NativePalette.textPrimary)
          }
          if let dur = rec.durationMs {
            metricKV(model.L("总耗时", "Total"), "\(dur)ms", tint: NativePalette.textPrimary)
          }
          if rec.bytesUp > 0 || rec.bytesDown > 0 {
            metricKV(
              model.L("往返流量", "Traffic"),
              "↑\(LiveFlowStore.formatBytesCompact(rec.bytesUp))  ↓\(LiveFlowStore.formatBytesCompact(rec.bytesDown))",
              tint: NativePalette.textPrimary
            )
          }
          if rec.pathRewritesIn > 0 || rec.pathRewritesOut > 0 {
            metricKV(
              "PathNAT",
              model.L("还原 \(rec.pathRewritesIn) · 脱敏 \(rec.pathRewritesOut)", "in \(rec.pathRewritesIn) · out \(rec.pathRewritesOut)"),
              tint: NativePalette.accent
            )
          }
          if let code = rec.statusCode {
            metricKV(rec.channel == .hostBridge ? "Exit" : "HTTP", "\(code)", tint: rec.isFailedOrBlocked ? NativePalette.danger : NativePalette.success)
          }
          Spacer()
        }

        // Step-by-step phase timeline
        VStack(alignment: .leading, spacing: 5) {
          ForEach(rec.steps) { step in
            HStack(spacing: 8) {
              Text(Self.timeFormatter.string(from: step.timestamp))
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(NativePalette.textTertiary)
                .frame(width: 72, alignment: .leading)
              Circle()
                .fill(phaseColor(step.phase))
                .frame(width: 5.5, height: 5.5)
              Text(phaseLabel(step.phase))
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(phaseColor(step.phase))
                .frame(width: 58, alignment: .leading)
              Text(masked ? LiveFlowPrivacyMask.maskText(step.note) : step.note)
                .font(.system(size: 11.5))
                .foregroundStyle(NativePalette.textSecondary)
                .lineLimit(1)
                .truncationMode(.tail)
              Spacer()
            }
          }
        }
        .padding(.top, 2)
      }
      .padding(14)
      .background(NativePalette.surface, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
      .overlay(
        RoundedRectangle(cornerRadius: 11, style: .continuous)
          .stroke(isPinned ? NativePalette.accent.opacity(0.55) : NativePalette.border, lineWidth: 1)
      )
    }

    // MARK: Live Request List

    private var requestListSection: some View {
      VStack(alignment: .leading, spacing: 8) {
        HStack {
          Text(model.L("实时请求流（点击行可固定查看路径）", "Live Requests (click any row to pin its path)"))
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(NativePalette.textSecondary)
          Spacer()
          Text(model.L("内存保留最近 \(snapshot.records.count) 条", "\(snapshot.records.count) in memory"))
            .font(.caption)
            .foregroundStyle(NativePalette.textTertiary)
        }

        if snapshot.records.isEmpty {
          NativeEmptyCardRow(
            text: model.L(
              "尚无实时流记录。保持此窗口打开，在任意沙箱中发起网络请求、MCP 或 host-exec 即可实时看到每一跳路径。",
              "No live flows yet. Keep this window open and run any network, MCP, or host-exec action inside a sandbox."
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
      let displaySub = rec.subtitle.map { masked ? LiveFlowPrivacyMask.maskText($0) : $0 } ?? ""

      return Button {
        model.pinnedLiveFlowID = (model.pinnedLiveFlowID == rec.id) ? nil : rec.id
        model.syncLiveFlowSnapshot()
      } label: {
        HStack(spacing: 9) {
          Text(Self.timeFormatter.string(from: rec.startedAt))
            .font(.system(size: 10.5, design: .monospaced))
            .foregroundStyle(NativePalette.textTertiary)
            .frame(width: 60, alignment: .leading)

          channelBadge(rec.channel)

          Text(displayTitle)
            .font(.system(size: 11.5, weight: .medium, design: .monospaced))
            .foregroundStyle(NativePalette.textPrimary)
            .lineLimit(1)
            .truncationMode(.middle)
            .frame(minWidth: 140, maxWidth: 230, alignment: .leading)

          if !displaySub.isEmpty {
            Text(displaySub)
              .font(.system(size: 11))
              .foregroundStyle(NativePalette.textSecondary)
              .lineLimit(1)
              .truncationMode(.tail)
          }

          Spacer(minLength: 6)

          if rec.bytesUp > 0 || rec.bytesDown > 0 {
            Text("↑\(LiveFlowStore.formatBytesCompact(rec.bytesUp)) ↓\(LiveFlowStore.formatBytesCompact(rec.bytesDown))")
              .font(.system(size: 10.5, design: .monospaced))
              .foregroundStyle(NativePalette.textTertiary)
          }

          if rec.cacheHit {
            Text("0ms")
              .font(.system(size: 10.5, weight: .medium).monospacedDigit())
              .foregroundStyle(NativePalette.success)
              .frame(width: 48, alignment: .trailing)
          } else if let ms = rec.durationMs ?? rec.ttftMs {
            Text(ms >= 1000 ? String(format: "%.1fs", Double(ms) / 1000.0) : "\(ms)ms")
              .font(.system(size: 10.5, weight: .medium).monospacedDigit())
              .foregroundStyle(NativePalette.textSecondary)
              .frame(width: 48, alignment: .trailing)
          } else {
            Text("…")
              .font(.system(size: 10.5))
              .foregroundStyle(NativePalette.accent)
              .frame(width: 48, alignment: .trailing)
          }

          Text(phaseLabel(rec.phase))
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(phaseColor(rec.phase))
            .padding(.horizontal, 6.5)
            .padding(.vertical, 2)
            .background(phaseColor(rec.phase).opacity(0.12), in: Capsule())
            .frame(width: 58, alignment: .center)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7.5)
        .background(isSelected ? NativePalette.accent.opacity(0.07) : Color.clear)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
    }

    // MARK: Small UI Helpers

    private func channelBadge(_ channel: LiveFlowChannel) -> some View {
      let (text, color): (String, Color) = {
        switch channel {
        case .network: return ("NET", NativePalette.accent)
        case .dns: return ("DNS", Color(nsColor: .systemTeal))
        case .mcp: return ("MCP", Color(nsColor: .systemIndigo))
        case .hostBridge: return ("HOST", Color(nsColor: .systemOrange))
        }
      }()
      return Text(text)
        .font(.system(size: 9, weight: .bold, design: .monospaced))
        .foregroundStyle(color)
        .padding(.horizontal, 5)
        .padding(.vertical, 2)
        .background(color.opacity(0.13), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
        .frame(width: 36)
    }

    private func hopChip(_ label: String, tint: Color) -> some View {
      Text(label)
        .font(.system(size: 11, weight: .medium, design: .monospaced))
        .foregroundStyle(tint)
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(tint.opacity(0.10), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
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
