#if os(macOS) && canImport(SwiftUI) && canImport(AppKit)
  import AppKit
  import SwiftUI

  enum NativePalette {
    private static func dynamic(
      light: UInt32,
      dark: UInt32,
      lightAlpha: CGFloat = 1,
      darkAlpha: CGFloat = 1
    ) -> Color {
      Color(nsColor: NSColor(name: nil) { appearance in
        let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        return srgbColor(isDark ? dark : light, alpha: isDark ? darkAlpha : lightAlpha)
      })
    }

    private static func themed(
      _ keyPath: KeyPath<NativeThemeSpec, UInt32>,
      lightAlpha: CGFloat = 1,
      darkAlpha: CGFloat = 1
    ) -> Color {
      Color(nsColor: NSColor(name: nil) { appearance in
        let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let spec = NativeThemeStore.shared.activeSpec(isDark: isDark)
        return srgbColor(spec[keyPath: keyPath], alpha: isDark ? darkAlpha : lightAlpha)
      })
    }

    private static func srgbColor(_ hex: UInt32, alpha: CGFloat = 1) -> NSColor {
      let r = CGFloat((hex >> 16) & 0xFF) / 255.0
      let g = CGFloat((hex >> 8) & 0xFF) / 255.0
      let b = CGFloat(hex & 0xFF) / 255.0
      return NSColor(srgbRed: r, green: g, blue: b, alpha: alpha)
    }

    /// Static sRGB swatch color for theme preview cards in Settings.
    static func swatchColor(_ hex: UInt32, alpha: CGFloat = 1) -> Color {
      Color(nsColor: srgbColor(hex, alpha: alpha))
    }

    // MARK: Surfaces (driven live by Rex-style NativeThemeStore: Static Noir / Porcelain Morning default)

    static let sidebar = themed(\.sidebar)
    static let canvas = themed(\.canvas)
    static let surface = themed(\.surface)
    static let surfaceSubtle = themed(\.surfaceSubtle)
    static let surfaceHover = themed(\.surfaceHover)
    static let surfaceCode = themed(\.surfaceCode)
    static let sidebarSelection = themed(\.sidebarSelection)
    static let sidebarHover = themed(\.inkTint, lightAlpha: 0.05, darkAlpha: 0.06)

    static let border = themed(\.inkTint, lightAlpha: 0.10, darkAlpha: 0.11)
    static let borderStrong = themed(\.inkTint, lightAlpha: 0.20, darkAlpha: 0.20)
    static let track = themed(\.inkTint, lightAlpha: 0.09, darkAlpha: 0.12)

    // MARK: Text (each >= 4.5:1 WCAG AA on every surface above, across all 16 built-in themes)

    static let textPrimary = themed(\.textPrimary)
    static let textSecondary = themed(\.textSecondary)
    static let textTertiary = themed(\.textTertiary)
    /// Carets, separators and other decoration. At least 3:1; never use it for words.
    static let iconMuted = themed(\.iconMuted)

    // MARK: Accent (theme-defined signal color)

    static let accent = themed(\.accent)
    static let accentSubtle = themed(\.accent, lightAlpha: 0.10, darkAlpha: 0.15)
    static let accentBorder = themed(\.accent, lightAlpha: 0.34, darkAlpha: 0.38)
    static let accentSolid = themed(\.accentSolid)
    static let accentSolidHover = themed(\.accentSolidHover)
    static let onAccent = dynamic(light: 0xFFFFFF, dark: 0xFFFFFF)

    // MARK: Status (theme-derived ANSI semantic colors with WCAG AA floor)

    static let success = themed(\.success)
    static let successSubtle = themed(\.success, lightAlpha: 0.10, darkAlpha: 0.14)
    static let warning = themed(\.warning)
    static let warningSubtle = themed(\.warning, lightAlpha: 0.10, darkAlpha: 0.14)
    static let danger = themed(\.danger)
    static let dangerSubtle = themed(\.danger, lightAlpha: 0.10, darkAlpha: 0.14)
    static let info = themed(\.info)

    // MARK: Charts (marks only; the three hues stay apart under colour-vision deficiency)

    static let chartPrimary = themed(\.accent)
    static let chartSecondary = themed(\.success)
    static let chartTertiary = themed(\.info)

    // MARK: Brand marks

    static let monogramBg = themed(\.textPrimary)
    static let monogramFg = themed(\.canvas)
    static let agentClaude = dynamic(light: 0xD46B48, dark: 0xE68565)
    static let agentCodex = dynamic(light: 0x158A6C, dark: 0x36C9A8)
    static let agentCopilot = dynamic(light: 0x5E63DF, dark: 0x898EF2)
    static let agentAntigravity = dynamic(light: 0x2F74E6, dark: 0x64A0F8)

    static let workspaceColorTokens: [(id: String, color: Color)] = [
      ("gray", textSecondary),
      ("blue", dynamic(light: 0x2563EB, dark: 0x60A5FA)),
      ("indigo", accent),
      ("purple", dynamic(light: 0x6550B9, dark: 0xBAA7FF)),
      ("pink", dynamic(light: 0xDB2777, dark: 0xF472B6)),
      ("red", danger),
      ("orange", dynamic(light: 0xC25E0C, dark: 0xFB923C)),
      ("yellow", warning),
      ("green", success),
      ("teal", info),
    ]

    /// Remaining quota reads the same everywhere: plenty, running low (35% or less), nearly out.
    static func quotaTint(remainingPercent: Double) -> Color {
      if remainingPercent > 35 { return success }
      if remainingPercent >= 20 { return warning }
      return danger
    }

    static func workspaceTint(for token: String?) -> Color? {
      guard let token, !token.isEmpty, token != "gray" else { return nil }
      return workspaceColorTokens.first(where: { $0.id == token })?.color
    }
  }

  /// Text styles on the macOS type scale. 13pt is the default size and 10pt the smallest allowed.
  enum NativeTextStyle: CGFloat, CaseIterable, Sendable {
    /// Headline numbers.
    case metric = 22
    /// Popover totals and other secondary headline numbers.
    case title = 17
    /// Window, dialog and card titles.
    case heading = 15
    /// Controls, row titles and running text.
    case body = 13
    /// Row subtitles, tabs and supporting text.
    case callout = 12
    /// Column headers, badges and metadata.
    case subheadline = 11
    /// Axis labels, counters and other dense annotations.
    case footnote = 10
  }

  extension Font {
    /// The only way native views pick a font size. Set `mono` for paths, commands and identifiers;
    /// for numbers that change or line up in columns use `.monospacedDigit()` instead.
    static func ui(
      _ style: NativeTextStyle,
      _ weight: Font.Weight = .regular,
      mono: Bool = false
    ) -> Font {
      guard mono else { return .system(size: style.rawValue, weight: weight) }
      // SF Mono looks a size larger than SF Pro next to body text.
      let size = style == .body ? NativeTextStyle.callout.rawValue : style.rawValue
      return .system(size: size, weight: weight, design: .monospaced)
    }
  }

  enum NativeMetrics {
    /// Every gap and inset in the native UI comes from this scale.
    static let spacingScale: [CGFloat] = [0, 1, 2, 4, 6, 8, 12, 16, 20, 24]

    static let pagePadding: CGFloat = 20
    static let pageMaxWidth: CGFloat = 1040
    static let sectionSpacing: CGFloat = 16
    static let dialogPadding: CGFloat = 16

    static let badgeRadius: CGFloat = 4
    static let controlRadius: CGFloat = 6
    static let cardRadius: CGFloat = 10
    static let stageRadius: CGFloat = 10
    /// Rounded ends of thin bars: chart bars, quota tracks, legend swatches.
    static let barRadius: CGFloat = 2

    static let controlHeight: CGFloat = 28
    static let controlHeightSmall: CGFloat = 24
    static let rowPadH: CGFloat = 16
    static let rowPadV: CGFloat = 8
    static let controlWidth: CGFloat = 236
    static let controlWidthSmall: CGFloat = 148
    /// Shared width for the controls in a settings form, so their left edges line up.
    static let formFieldWidth: CGFloat = 320
    /// How far a borderless control's content sits inside its hit area. Pull the control out by
    /// this much to line its glyph or text up with the column edge.
    static let menuContentInset: CGFloat = 8
    static let iconButtonInset: CGFloat = 7
  }

  enum NativeMotion {
    // Sanctioned curves: strong UI ease-out cubic-bezier(0.23, 1, 0.32, 1)
    static let hover = Animation.easeOut(duration: 0.12)
    static let press = Animation.timingCurve(0.23, 1, 0.32, 1, duration: 0.14)
    static let selection = Animation.timingCurve(0.23, 1, 0.32, 1, duration: 0.16)
    static let contentSwap = Animation.timingCurve(0.23, 1, 0.32, 1, duration: 0.16)
    static let disclosure = Animation.timingCurve(0.23, 1, 0.32, 1, duration: 0.18)
    static let tabIndicator = Animation.timingCurve(0.23, 1, 0.32, 1, duration: 0.20)
    static let toast = Animation.timingCurve(0.23, 1, 0.32, 1, duration: 0.24)
    static let reducedFade = Animation.easeOut(duration: 0.14)
    /// One turn of a refresh icon after a click.
    static let spin = Animation.timingCurve(0.23, 1, 0.32, 1, duration: 0.60)

    /// `animation`, or a plain fade when Reduce Motion is on. Pair it with `.animation(_:value:)`
    /// so a selection indicator moves without animating the page it switches.
    static func resolved(_ animation: Animation, reduceMotion: Bool) -> Animation {
      reduceMotion ? reducedFade : animation
    }

    static func run(_ animation: Animation, reduceMotion: Bool, _ updates: () -> Void) {
      withAnimation(resolved(animation, reduceMotion: reduceMotion), updates)
    }

    static func popTransition(reduceMotion: Bool, scale: CGFloat = 0.96) -> AnyTransition {
      if reduceMotion {
        return .opacity
      }
      return .scale(scale: scale).combined(with: .opacity)
    }

    static func disclosureTransition(reduceMotion: Bool) -> AnyTransition {
      if reduceMotion {
        return .opacity
      }
      return .opacity.combined(with: .offset(y: -4))
    }

    static func toastTransition(reduceMotion: Bool) -> AnyTransition {
      if reduceMotion {
        return .opacity
      }
      return .offset(y: 12).combined(with: .scale(scale: 0.96)).combined(with: .opacity)
    }
  }

  private struct NativeContentFadeIn: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isShown: Bool

    init(startsHidden: Bool) {
      _isShown = State(initialValue: !startsHidden)
    }

    func body(content: Content) -> some View {
      content
        .opacity(isShown || reduceMotion ? 1 : 0)
        .onAppear {
          guard !isShown else { return }
          withAnimation(NativeMotion.contentSwap) { isShown = true }
        }
    }
  }

  private struct NativeContentSwap<Value: Hashable>: ViewModifier {
    let value: Value
    @State private var hasAppeared = false

    func body(content: Content) -> some View {
      content
        .modifier(NativeContentFadeIn(startsHidden: hasAppeared))
        .id(value)
        .onAppear { hasAppeared = true }
    }
  }

  extension View {
    /// Swaps a page or tab: the old content leaves at once and the new content fades in, so the
    /// two never overlap. The first content is drawn straight away, without a fade.
    func nativeContentSwap<Value: Hashable>(_ value: Value) -> some View {
      modifier(NativeContentSwap(value: value))
    }

    /// The one look for switches: accent when on, small, no visible label.
    func nativeSwitchStyle() -> some View {
      toggleStyle(.switch)
        .controlSize(.small)
        .tint(NativePalette.accentSolid)
    }
  }

  /// Hairline in the border colour. The system `Divider` ignores the palette and turns
  /// bright in dark mode. Follows the stack axis the same way `Divider` does.
  struct NativeDivider: View {
    var body: some View {
      Divider()
        .opacity(0)
        // By default a colour overlay also fills any safe area it touches. Under the title bar
        // that turned the hairline into a grey strip across the whole window top.
        .overlay(NativePalette.border, ignoresSafeAreaEdges: [])
    }
  }

  /// Separator for system menus, where only the system `Divider` is allowed.
  typealias NativeMenuSeparator = Divider

  struct NativeScalePressButtonStyle: ButtonStyle {
    var scale: CGFloat = 0.97

    func makeBody(configuration: Configuration) -> some View {
      BodyView(configuration: configuration, scale: scale)
    }

    private struct BodyView: View {
      let configuration: Configuration
      let scale: CGFloat
      @Environment(\.isEnabled) private var isEnabled
      @Environment(\.accessibilityReduceMotion) private var reduceMotion

      var body: some View {
        configuration.label
          .scaleEffect((configuration.isPressed && isEnabled && !reduceMotion) ? scale : 1.0)
          .animation(reduceMotion ? nil : NativeMotion.press, value: configuration.isPressed)
      }
    }
  }

  struct NativeDisclosureChevron: View {
    enum Style {
      case trailing
      case vertical
    }

    let isExpanded: Bool
    var style: Style = .vertical
    var size: NativeIconSize = .xs
    var color: Color = NativePalette.iconMuted
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var symbol: PhosphorSymbol {
      switch style {
      case .trailing:
        return reduceMotion && isExpanded ? .caretDown : .caretRight
      case .vertical:
        return reduceMotion && isExpanded ? .caretUp : .caretDown
      }
    }

    private var rotationDegrees: Double {
      guard !reduceMotion, isExpanded else { return 0 }
      switch style {
      case .trailing:
        return 90
      case .vertical:
        return -180
      }
    }

    var body: some View {
      PhosphorIcon(symbol, size: size)
        .foregroundStyle(color)
        .rotationEffect(.degrees(rotationDegrees))
        .animation(reduceMotion ? nil : NativeMotion.disclosure, value: isExpanded)
    }
  }

  struct AppMonogramBadge: View {
    var size: CGFloat = 22

    var body: some View {
      let radius = max(4.5, size * 0.22)
      let fontSize = round(size * 0.46 * 2) / 2
      Text("ac")
        .font(.system(size: fontSize, weight: .bold, design: .monospaced))
        .foregroundStyle(NativePalette.monogramFg)
        .frame(width: size, height: size)
        .background(
          RoundedRectangle(cornerRadius: radius, style: .continuous)
            .fill(NativePalette.monogramBg)
        )
        .overlay(
          RoundedRectangle(cornerRadius: radius, style: .continuous)
            .strokeBorder(NativePalette.borderStrong, lineWidth: 0.5)
        )
    }
  }


  struct NativeSidebarRow<Trailing: View>: View {
    let title: String
    let symbol: PhosphorSymbol
    let isSelected: Bool
    let selectionNamespace: Namespace.ID?
    let action: () -> Void
    @ViewBuilder let trailing: () -> Trailing
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(
      title: String,
      phosphor: PhosphorSymbol,
      isSelected: Bool,
      selectionNamespace: Namespace.ID? = nil,
      action: @escaping () -> Void,
      @ViewBuilder trailing: @escaping () -> Trailing = { EmptyView() }
    ) {
      self.title = title
      self.symbol = phosphor
      self.isSelected = isSelected
      self.selectionNamespace = selectionNamespace
      self.action = action
      self.trailing = trailing
    }

    private var selectionPill: some View {
      RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
        .fill(NativePalette.sidebarSelection)
        .overlay(
          RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
            .strokeBorder(NativePalette.border, lineWidth: 1)
        )
    }

    var body: some View {
      Button(action: action) {
        HStack(spacing: 8) {
          PhosphorIcon(symbol, size: .lg)
            .foregroundStyle(isSelected ? NativePalette.accent : NativePalette.textSecondary)
          NativeStableWeightText(title, style: .body, isEmphasized: isSelected, restingWeight: .regular)
            .foregroundStyle(isSelected ? NativePalette.textPrimary : NativePalette.textSecondary)
            .layoutPriority(1)
          Spacer(minLength: 4)
          trailing()
            .font(.ui(.subheadline).monospacedDigit())
            .foregroundStyle(isSelected ? NativePalette.textSecondary : NativePalette.textTertiary)
            .lineLimit(1)
        }
        .padding(.horizontal, 8)
        .frame(height: 30)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
          if isSelected {
            if let ns = selectionNamespace, !reduceMotion {
              selectionPill.matchedGeometryEffect(id: "sidebarActivePill", in: ns)
            } else {
              selectionPill
            }
          } else if hovered {
            RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
              .fill(NativePalette.sidebarHover)
          }
        }
        .contentShape(RoundedRectangle(cornerRadius: NativeMetrics.controlRadius))
      }
      .buttonStyle(NativeScalePressButtonStyle(scale: 0.985))
      .focusEffectDisabled()
      .animation(NativeMotion.hover, value: hovered)
      .onHover { hovered = $0 }
    }
  }

  /// A label that turns semibold when selected but always takes the semibold width,
  /// so its neighbours do not move when the selection changes.
  struct NativeStableWeightText: View {
    let text: String
    let style: NativeTextStyle
    let isEmphasized: Bool
    let restingWeight: Font.Weight

    init(
      _ text: String,
      style: NativeTextStyle,
      isEmphasized: Bool,
      restingWeight: Font.Weight = .medium
    ) {
      self.text = text
      self.style = style
      self.isEmphasized = isEmphasized
      self.restingWeight = restingWeight
    }

    var body: some View {
      Text(text)
        .font(.ui(style, .semibold))
        .hidden()
        .accessibilityHidden(true)
        .overlay(alignment: .leading) {
          Text(text)
            .font(.ui(style, isEmphasized ? .semibold : restingWeight))
            .fixedSize()
        }
        .lineLimit(1)
        .fixedSize(horizontal: true, vertical: false)
    }
  }

  enum AgentBrandIcon {
    @MainActor
    private static var cache: [String: NSImage] = [:]

    @MainActor
    static func brandNSColor(for agentId: String) -> NSColor {
      switch agentId {
      case "claude":
        return NSColor(calibratedRed: 0.85, green: 0.45, blue: 0.32, alpha: 1.0)
      case "codex":
        return NSColor(calibratedRed: 0.08, green: 0.58, blue: 0.44, alpha: 1.0)
      case "copilot":
        return NSColor(calibratedRed: 0.42, green: 0.34, blue: 0.88, alpha: 1.0)
      case "agy":
        return NSColor(calibratedRed: 0.24, green: 0.52, blue: 0.96, alpha: 1.0)
      default:
        return NSColor(calibratedRed: 0.42, green: 0.45, blue: 0.50, alpha: 1.0)
      }
    }

    @MainActor
    static func nsImage(for agentId: String, size: CGFloat = 15, color: NSColor? = nil) -> NSImage {
      let quantized = Int((size * 2).rounded())
      let cacheKey = color == nil ? "\(agentId):\(quantized)" : "\(agentId):\(quantized):custom"
      if color == nil, let hit = cache[cacheKey] {
        return hit
      }

      let tint = color ?? brandNSColor(for: agentId)
      let image = NSImage(size: NSSize(width: size, height: size), flipped: true) { rect in
        guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
        let s = min(rect.width, rect.height)
        ctx.saveGState()
        ctx.translateBy(x: (rect.width - s) / 2, y: (rect.height - s) / 2)
        ctx.scaleBy(x: s / 16.0, y: s / 16.0)
        ctx.setStrokeColor(tint.cgColor)
        ctx.setFillColor(tint.cgColor)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)

        switch agentId {
        case "claude":
          ctx.setLineWidth(1.65)
          let rays: [(CGPoint, CGPoint)] = [
            (CGPoint(x: 8, y: 1.6), CGPoint(x: 8, y: 14.4)),
            (CGPoint(x: 1.6, y: 8), CGPoint(x: 14.4, y: 8)),
            (CGPoint(x: 3.45, y: 3.45), CGPoint(x: 12.55, y: 12.55)),
            (CGPoint(x: 12.55, y: 3.45), CGPoint(x: 3.45, y: 12.55)),
          ]
          for (p0, p1) in rays {
            ctx.move(to: p0)
            ctx.addLine(to: p1)
          }
          ctx.strokePath()

        case "codex":
          ctx.setLineWidth(1.25)
          ctx.translateBy(x: 8, y: 8)
          for i in 0..<6 {
            ctx.saveGState()
            ctx.rotate(by: CGFloat(i) * (.pi / 3.0))
            let petal = CGPath(
              roundedRect: CGRect(x: -2.05, y: -6.2, width: 4.1, height: 6.4),
              cornerWidth: 2.05,
              cornerHeight: 2.05,
              transform: nil
            )
            ctx.addPath(petal)
            ctx.strokePath()
            ctx.restoreGState()
          }

        case "copilot":
          ctx.setLineWidth(1.45)
          let brow = CGMutablePath()
          brow.move(to: CGPoint(x: 3.2, y: 7.1))
          brow.addCurve(
            to: CGPoint(x: 12.8, y: 7.1),
            control1: CGPoint(x: 3.2, y: 3.3),
            control2: CGPoint(x: 12.8, y: 3.3)
          )
          ctx.addPath(brow)
          ctx.strokePath()

          let visor = CGPath(
            roundedRect: CGRect(x: 1.7, y: 6.7, width: 12.6, height: 6.1),
            cornerWidth: 3.05,
            cornerHeight: 3.05,
            transform: nil
          )
          ctx.addPath(visor)
          ctx.strokePath()

          ctx.setLineWidth(1.55)
          ctx.move(to: CGPoint(x: 5.8, y: 9.0))
          ctx.addLine(to: CGPoint(x: 5.8, y: 10.6))
          ctx.move(to: CGPoint(x: 10.2, y: 9.0))
          ctx.addLine(to: CGPoint(x: 10.2, y: 10.6))
          ctx.strokePath()

        case "agy":
          ctx.setLineWidth(1.45)
          let wing = CGMutablePath()
          wing.move(to: CGPoint(x: 8.0, y: 2.0))
          wing.addLine(to: CGPoint(x: 13.1, y: 13.4))
          wing.addLine(to: 8.0, y: 10.5)
          wing.addLine(to: CGPoint(x: 2.9, y: 13.4))
          wing.closeSubpath()
          ctx.addPath(wing)
          ctx.strokePath()

        default:
          ctx.setLineWidth(1.4)
          let box = CGPath(
            roundedRect: CGRect(x: 2.1, y: 2.4, width: 11.8, height: 11.2),
            cornerWidth: 2.6,
            cornerHeight: 2.6,
            transform: nil
          )
          ctx.addPath(box)
          ctx.strokePath()
          ctx.move(to: CGPoint(x: 5.0, y: 6.3))
          ctx.addLine(to: CGPoint(x: 7.2, y: 8.0))
          ctx.addLine(to: CGPoint(x: 5.0, y: 9.7))
          ctx.move(to: CGPoint(x: 8.6, y: 9.7))
          ctx.addLine(to: CGPoint(x: 11.0, y: 9.7))
          ctx.strokePath()
        }

        ctx.restoreGState()
        return true
      }
      image.isTemplate = false
      if color == nil {
        cache[cacheKey] = image
      }
      return image
    }
  }

  private extension CGMutablePath {
    func addLine(to x: CGFloat, y: CGFloat) {
      addLine(to: CGPoint(x: x, y: y))
    }
  }

  struct AgentBrandBadge: View {
    let agentId: String
    var size: CGFloat = 18
    var dimmed: Bool = false

    private var descriptor: KnownAgentDescriptor {
      KnownAgentDescriptor.descriptor(for: agentId)
    }

    var body: some View {
      ZStack {
        RoundedRectangle(cornerRadius: max(4, size * 0.22))
          .fill(descriptor.tint.opacity(dimmed ? 0.36 : 1.0))
          .frame(width: size, height: size)
        Image(nsImage: AgentBrandIcon.nsImage(for: agentId, size: size * 0.64, color: .white))
          .renderingMode(.original)
          .opacity(dimmed ? 0.72 : 1.0)
          .frame(width: size * 0.64, height: size * 0.64)
      }
    }
  }

  struct NativePrimaryButtonStyle: ButtonStyle {
    var compact: Bool = false

    func makeBody(configuration: Configuration) -> some View {
      BodyView(configuration: configuration, compact: compact)
    }

    private struct BodyView: View {
      let configuration: Configuration
      let compact: Bool
      @Environment(\.isEnabled) private var isEnabled
      @Environment(\.accessibilityReduceMotion) private var reduceMotion
      @State private var hovered = false

      var body: some View {
        configuration.label
          .font(.ui(compact ? .callout : .body, .medium))
          .foregroundStyle(NativePalette.onAccent)
          .padding(.horizontal, compact ? 8 : 12)
          .frame(height: compact ? NativeMetrics.controlHeightSmall : NativeMetrics.controlHeight)
          .background(
            RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
              .fill(
                (hovered || configuration.isPressed) && isEnabled
                  ? NativePalette.accentSolidHover
                  : NativePalette.accentSolid
              )
          )
          .opacity(isEnabled ? 1.0 : 0.42)
          .scaleEffect((configuration.isPressed && isEnabled && !reduceMotion) ? 0.97 : 1.0)
          .animation(reduceMotion ? nil : NativeMotion.press, value: configuration.isPressed)
          .animation(NativeMotion.hover, value: hovered)
          .onHover { hovered = $0 }
      }
    }
  }

  /// Icon and title for a button. Use it instead of `Label`, which draws SF Symbols and picks its own gap.
  struct NativeButtonLabel: View {
    let title: String
    let symbol: PhosphorSymbol

    init(_ title: String, symbol: PhosphorSymbol) {
      self.title = title
      self.symbol = symbol
    }

    var body: some View {
      HStack(spacing: 6) {
        PhosphorIcon(symbol, size: .sm)
        Text(title)
          .lineLimit(1)
      }
    }
  }

  struct NativeSecondaryButtonStyle: ButtonStyle {
    var compact: Bool = false

    func makeBody(configuration: Configuration) -> some View {
      BodyView(configuration: configuration, compact: compact)
    }

    private struct BodyView: View {
      let configuration: Configuration
      let compact: Bool
      @Environment(\.isEnabled) private var isEnabled
      @Environment(\.accessibilityReduceMotion) private var reduceMotion
      @State private var hovered = false

      var body: some View {
        configuration.label
          .font(.ui(compact ? .callout : .body, .medium))
          .foregroundStyle(NativePalette.textPrimary)
          .opacity(isEnabled ? 1.0 : 0.48)
          .padding(.horizontal, compact ? 8 : 12)
          .frame(height: compact ? NativeMetrics.controlHeightSmall : NativeMetrics.controlHeight)
          .background(
            RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
              .fill(
                !isEnabled
                  ? NativePalette.surface.opacity(0.82)
                  : (configuration.isPressed
                    ? NativePalette.surfaceHover
                    : (hovered ? NativePalette.surfaceSubtle : NativePalette.surface))
              )
          )
          .overlay(
            RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
              .strokeBorder(
                (hovered && isEnabled) ? NativePalette.borderStrong : NativePalette.border,
                lineWidth: 1
              )
          )
          .scaleEffect((configuration.isPressed && isEnabled && !reduceMotion) ? 0.97 : 1.0)
          .animation(reduceMotion ? nil : NativeMotion.press, value: configuration.isPressed)
          .animation(NativeMotion.hover, value: hovered)
          .onHover { hovered = $0 }
      }
    }
  }

  struct NativeDestructiveButtonStyle: ButtonStyle {
    var compact: Bool = false

    func makeBody(configuration: Configuration) -> some View {
      BodyView(configuration: configuration, compact: compact)
    }

    private struct BodyView: View {
      let configuration: Configuration
      let compact: Bool
      @Environment(\.isEnabled) private var isEnabled
      @Environment(\.accessibilityReduceMotion) private var reduceMotion
      @State private var hovered = false

      var body: some View {
        configuration.label
          .font(.ui(compact ? .callout : .body, .medium))
          .foregroundStyle(NativePalette.danger)
          .padding(.horizontal, compact ? 8 : 12)
          .frame(height: compact ? NativeMetrics.controlHeightSmall : NativeMetrics.controlHeight)
          .background(
            RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
              .fill(NativePalette.danger.opacity(configuration.isPressed ? 0.16 : (hovered ? 0.11 : 0.06)))
          )
          .overlay(
            RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
              .strokeBorder(NativePalette.danger.opacity(hovered ? 0.34 : 0.24), lineWidth: 1)
          )
          .opacity(isEnabled ? 1.0 : 0.42)
          .scaleEffect((configuration.isPressed && isEnabled && !reduceMotion) ? 0.97 : 1.0)
          .animation(reduceMotion ? nil : NativeMotion.press, value: configuration.isPressed)
          .animation(NativeMotion.hover, value: hovered)
          .onHover { hovered = $0 }
      }
    }
  }

  struct NativeRowActionButtonStyle: ButtonStyle {
    var subtle: Bool = false
    var fixedWidth: CGFloat? = nil

    func makeBody(configuration: Configuration) -> some View {
      BodyView(configuration: configuration, subtle: subtle, fixedWidth: fixedWidth)
    }

    private struct BodyView: View {
      let configuration: Configuration
      let subtle: Bool
      let fixedWidth: CGFloat?
      @Environment(\.isEnabled) private var isEnabled
      @Environment(\.accessibilityReduceMotion) private var reduceMotion
      @State private var hovered = false

      var body: some View {
        configuration.label
          .font(.ui(.callout, .medium))
          .foregroundStyle(subtle ? (hovered ? NativePalette.textPrimary : NativePalette.textSecondary) : NativePalette.textPrimary)
          .padding(.horizontal, fixedWidth == nil ? 8 : 6)
          .frame(width: fixedWidth, height: NativeMetrics.controlHeight)
          .background(
            RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
              .fill(
                !isEnabled
                  ? Color.clear
                  : (configuration.isPressed
                    ? NativePalette.surfaceHover
                    : (hovered
                      ? (subtle ? NativePalette.surface : NativePalette.surfaceSubtle)
                      : (subtle ? Color.clear : NativePalette.surface)))
              )
          )
          .overlay(
            RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
              .strokeBorder(
                (hovered && isEnabled)
                  ? NativePalette.borderStrong
                  : (subtle ? NativePalette.border : NativePalette.borderStrong),
                lineWidth: 1
              )
          )
          .contentShape(RoundedRectangle(cornerRadius: NativeMetrics.controlRadius))
          .opacity(isEnabled ? 1.0 : 0.42)
          .scaleEffect((configuration.isPressed && isEnabled && !reduceMotion) ? 0.98 : 1.0)
          .animation(reduceMotion ? nil : NativeMotion.press, value: configuration.isPressed)
          .animation(NativeMotion.hover, value: hovered)
          .onHover { hovered = $0 }
      }
    }
  }

  struct NativeUnderlineTabBar<Selection: Hashable, Trailing: View>: View {
    struct Option: Identifiable {
      let value: Selection
      let title: String
      var id: Selection { value }
    }

    @Binding var selection: Selection
    let options: [Option]
    var horizontalPadding: CGFloat = 16
    var height: CGFloat = 36
    @ViewBuilder let trailing: () -> Trailing
    @Namespace private var underlineNamespace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(
      selection: Binding<Selection>,
      options: [Option],
      horizontalPadding: CGFloat = 16,
      height: CGFloat = 36,
      @ViewBuilder trailing: @escaping () -> Trailing
    ) {
      self._selection = selection
      self.options = options
      self.horizontalPadding = horizontalPadding
      self.height = height
      self.trailing = trailing
    }

    var body: some View {
      VStack(spacing: 0) {
        HStack(spacing: 20) {
          HStack(spacing: 20) {
            ForEach(options) { opt in
              let isSelected = selection == opt.value
              Button {
                selection = opt.value
              } label: {
                VStack(spacing: 0) {
                  Spacer(minLength: 0)
                  NativeStableWeightText(opt.title, style: .body, isEmphasized: isSelected)
                    .foregroundStyle(isSelected ? NativePalette.textPrimary : NativePalette.textSecondary)
                  Spacer(minLength: 0)
                  ZStack {
                    Color.clear.frame(height: 2)
                    if isSelected {
                      if reduceMotion {
                        Rectangle()
                          .fill(NativePalette.accentSolid)
                          .frame(height: 2)
                      } else {
                        Rectangle()
                          .fill(NativePalette.accentSolid)
                          .frame(height: 2)
                          .matchedGeometryEffect(id: "underlineTab", in: underlineNamespace)
                      }
                    }
                  }
                }
                .frame(height: height)
                .fixedSize(horizontal: true, vertical: false)
                .contentShape(Rectangle())
              }
              .buttonStyle(.plain)
              .focusEffectDisabled()
              .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
          }
          .animation(
            NativeMotion.resolved(NativeMotion.tabIndicator, reduceMotion: reduceMotion),
            value: selection
          )
          Spacer(minLength: 0)
          trailing()
        }
        .padding(.horizontal, horizontalPadding)

        NativeDivider()
      }
    }
  }

  extension NativeUnderlineTabBar where Trailing == EmptyView {
    init(
      selection: Binding<Selection>,
      options: [Option],
      horizontalPadding: CGFloat = 16,
      height: CGFloat = 36
    ) {
      self._selection = selection
      self.options = options
      self.horizontalPadding = horizontalPadding
      self.height = height
      self.trailing = { EmptyView() }
    }
  }

  struct NativeIconButtonStyle: ButtonStyle {
    var isActive: Bool = false
    var bordered: Bool = false
    var compact: Bool = false
    var destructive: Bool = false

    func makeBody(configuration: Configuration) -> some View {
      BodyView(
        configuration: configuration,
        isActive: isActive,
        bordered: bordered,
        compact: compact,
        destructive: destructive
      )
    }

    private struct BodyView: View {
      let configuration: Configuration
      let isActive: Bool
      let bordered: Bool
      let compact: Bool
      let destructive: Bool
      @Environment(\.isEnabled) private var isEnabled
      @Environment(\.accessibilityReduceMotion) private var reduceMotion
      @State private var hovered = false

      var body: some View {
        let side = compact ? NativeMetrics.controlHeightSmall : NativeMetrics.controlHeight
        let fg: Color = {
          if destructive && hovered { return NativePalette.danger }
          if isActive { return NativePalette.textPrimary }
          return hovered ? NativePalette.textPrimary : NativePalette.textSecondary
        }()
        configuration.label
          .font(.ui(compact ? .callout : .body, .medium))
          .symbolRenderingMode(.hierarchical)
          .foregroundStyle(fg)
          .frame(width: side, height: side)
          .background(
            RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
              .fill(
                isActive
                  ? NativePalette.surfaceHover
                  : (configuration.isPressed
                    ? NativePalette.surfaceHover
                    : (hovered
                      ? NativePalette.surfaceSubtle
                      : Color.clear))
              )
          )
          .overlay(
            RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
              .strokeBorder(
                isActive
                  ? NativePalette.borderStrong
                  : (bordered
                    ? (hovered ? NativePalette.borderStrong : NativePalette.border)
                    : Color.clear),
                lineWidth: 1
              )
          )
          .opacity(isEnabled ? 1.0 : 0.42)
          .scaleEffect((configuration.isPressed && isEnabled && !reduceMotion) ? 0.94 : 1.0)
          .animation(reduceMotion ? nil : NativeMotion.press, value: configuration.isPressed)
          .animation(NativeMotion.resolved(NativeMotion.selection, reduceMotion: reduceMotion), value: isActive)
          .animation(NativeMotion.hover, value: hovered)
          .onHover { hovered = $0 }
      }
    }
  }

  struct NativeTextField: View {
    let placeholder: String
    @Binding var text: String
    var monospaced: Bool = false
    var alignment: TextAlignment = .leading
    var onSubmit: (() -> Void)? = nil

    @FocusState private var isFocused: Bool

    init(
      _ placeholder: String,
      text: Binding<String>,
      monospaced: Bool = false,
      alignment: TextAlignment = .leading,
      onSubmit: (() -> Void)? = nil
    ) {
      self.placeholder = placeholder
      self._text = text
      self.monospaced = monospaced
      self.alignment = alignment
      self.onSubmit = onSubmit
    }

    var body: some View {
      TextField(
        placeholder,
        text: $text,
        prompt: Text(placeholder).foregroundStyle(NativePalette.textTertiary)
      )
        .textFieldStyle(.plain)
        .font(.ui(.body, mono: monospaced))
        .foregroundStyle(NativePalette.textPrimary)
        .multilineTextAlignment(alignment)
        .focused($isFocused)
        .onSubmit { onSubmit?() }
        .padding(.horizontal, 8)
        .frame(height: NativeMetrics.controlHeight)
        .background(
          RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
            .fill(NativePalette.surface)
        )
        .overlay(
          RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
            .strokeBorder(
              isFocused ? NativePalette.accentSolid : NativePalette.border,
              lineWidth: isFocused ? 1.5 : 1
            )
        )
        .animation(NativeMotion.hover, value: isFocused)
    }
  }

  struct NativeSearchField: View {
    let placeholder: String
    @Binding var text: String
    /// Matches the height of filter chips in the same row.
    var compact = false
    @FocusState private var isFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
      HStack(spacing: 6) {
        PhosphorIcon(.magnifyingGlass, size: compact ? .sm : .md)
          .foregroundStyle(isFocused ? NativePalette.accent : NativePalette.iconMuted)

        TextField(
          placeholder,
          text: $text,
          prompt: Text(placeholder).foregroundStyle(NativePalette.textTertiary)
        )
          .textFieldStyle(.plain)
          .font(.ui(compact ? .callout : .body))
          .foregroundStyle(NativePalette.textPrimary)
          .focused($isFocused)

        if !text.isEmpty {
          Button {
            NativeMotion.run(NativeMotion.selection, reduceMotion: reduceMotion) {
              text = ""
            }
          } label: {
            PhosphorIcon(.xCircle, size: .md)
              .foregroundStyle(NativePalette.iconMuted)
              .contentShape(Rectangle())
          }
          .buttonStyle(NativeScalePressButtonStyle(scale: 0.92))
          .transition(NativeMotion.popTransition(reduceMotion: reduceMotion, scale: 0.92))
        }
      }
      .padding(.horizontal, 8)
      .frame(height: compact ? NativeMetrics.controlHeightSmall : NativeMetrics.controlHeight)
      .background(
        RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
          .fill(NativePalette.surface)
      )
      .overlay(
        RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
          .strokeBorder(
            isFocused ? NativePalette.accentSolid : NativePalette.border,
            lineWidth: isFocused ? 1.5 : 1
          )
      )
      .animation(NativeMotion.hover, value: isFocused)
      .animation(NativeMotion.resolved(NativeMotion.selection, reduceMotion: reduceMotion), value: text.isEmpty)
    }
  }

  struct NativeTokenListEditor: View {
    @Binding var items: [String]
    let placeholder: String
    let addLabel: String
    var pickFolderLabel: String? = nil
    var onPickFolder: (() async -> String?)? = nil
    var onChange: () -> Void

    @State private var draft = ""
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
      VStack(alignment: .leading, spacing: 8) {
        if !items.isEmpty {
          FlowTokenWrap(spacing: 6) {
            ForEach(items, id: \.self) { token in
              HStack(spacing: 4) {
                Text(token)
                  .font(.ui(.callout, mono: true))
                  .foregroundStyle(NativePalette.textPrimary)
                  .lineLimit(1)
                  .truncationMode(.middle)
                Button {
                  NativeMotion.run(NativeMotion.selection, reduceMotion: reduceMotion) {
                    items.removeAll { $0 == token }
                  }
                  onChange()
                } label: {
                  PhosphorIcon(.x, size: .xs)
                    .foregroundStyle(NativePalette.iconMuted)
                    .contentShape(Rectangle())
                }
                .buttonStyle(NativeScalePressButtonStyle(scale: 0.9))
              }
              .padding(.horizontal, 8)
              .padding(.vertical, 4)
              .background(
                NativePalette.surfaceSubtle,
                in: RoundedRectangle(cornerRadius: NativeMetrics.badgeRadius)
              )
              .overlay(
                RoundedRectangle(cornerRadius: NativeMetrics.badgeRadius)
                  .strokeBorder(NativePalette.border, lineWidth: 1)
              )
              .transition(NativeMotion.popTransition(reduceMotion: reduceMotion, scale: 0.95))
            }
          }
        }

        HStack(spacing: 6) {
          NativeTextField(placeholder, text: $draft, monospaced: true) {
            commitDraft()
          }
          Button(addLabel) {
            commitDraft()
          }
          .buttonStyle(NativeSecondaryButtonStyle())
          .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

          if let pickFolderLabel, let onPickFolder {
            Button(pickFolderLabel) {
              Task {
                if let picked = await onPickFolder() {
                  appendUnique(picked)
                }
              }
            }
            .buttonStyle(NativeSecondaryButtonStyle())
          }
        }
      }
    }

    private func commitDraft() {
      let trimmed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !trimmed.isEmpty else { return }
      draft = ""
      appendUnique(trimmed)
    }

    private func appendUnique(_ value: String) {
      let clean = value.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !clean.isEmpty, !items.contains(clean) else { return }
      NativeMotion.run(NativeMotion.selection, reduceMotion: reduceMotion) {
        items.append(clean)
      }
      onChange()
    }
  }

  struct FlowTokenWrap: Layout {
    var spacing: CGFloat = 6
    var rowSpacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
      let maxWidth = proposal.width ?? .infinity
      var x: CGFloat = 0
      var y: CGFloat = 0
      var rowHeight: CGFloat = 0
      var usedWidth: CGFloat = 0

      for sub in subviews {
        let size = sub.sizeThatFits(.unspecified)
        if x > 0 && x + size.width > maxWidth {
          x = 0
          y += rowHeight + rowSpacing
          rowHeight = 0
        }
        usedWidth = max(usedWidth, x + size.width)
        rowHeight = max(rowHeight, size.height)
        x += size.width + spacing
      }
      return CGSize(width: min(maxWidth, usedWidth), height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
      var x = bounds.minX
      var y = bounds.minY
      var rowHeight: CGFloat = 0

      for sub in subviews {
        let size = sub.sizeThatFits(.unspecified)
        if x > bounds.minX && x + size.width > bounds.maxX {
          x = bounds.minX
          y += rowHeight + rowSpacing
          rowHeight = 0
        }
        sub.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
        rowHeight = max(rowHeight, size.height)
        x += size.width + spacing
      }
    }
  }

  struct NativeFilterChip: View {
    let title: String
    let isSelected: Bool
    var monospaced: Bool = false
    let action: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false

    var body: some View {
      Button {
        NativeMotion.run(NativeMotion.selection, reduceMotion: reduceMotion, action)
      } label: {
        Text(title)
          .font(.ui(.callout, .medium, mono: monospaced))
          .padding(.horizontal, 8)
          .frame(height: NativeMetrics.controlHeightSmall)
          .background(
            RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
              .fill(
                isSelected
                  ? NativePalette.accentSubtle
                  : (hovered ? NativePalette.surfaceSubtle : NativePalette.surface)
              )
          )
          .overlay(
            RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
              .strokeBorder(
                isSelected
                  ? NativePalette.accentBorder
                  : (hovered ? NativePalette.borderStrong : NativePalette.border),
                lineWidth: 1
              )
          )
          .foregroundStyle(isSelected ? NativePalette.accent : (hovered ? NativePalette.textPrimary : NativePalette.textSecondary))
          .contentShape(RoundedRectangle(cornerRadius: NativeMetrics.controlRadius))
      }
      .buttonStyle(NativeScalePressButtonStyle(scale: 0.97))
      .focusEffectDisabled()
      .accessibilityAddTraits(isSelected ? .isSelected : [])
      .animation(NativeMotion.hover, value: hovered)
      .animation(NativeMotion.resolved(NativeMotion.selection, reduceMotion: reduceMotion), value: isSelected)
      .onHover { hovered = $0 }
    }
  }

  struct NativeSegmentedControl<Selection: Hashable>: View {
    struct Option: Identifiable {
      let value: Selection
      let title: String
      var icon: String? = nil
      var badgeCount: Int = 0
      var badgeColor: Color = NativePalette.danger
      var id: Selection { value }
    }

    @Binding var selection: Selection
    let options: [Option]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var indicatorNamespace
    @State private var hoveredID: Selection?

    var body: some View {
      HStack(spacing: 2) {
        ForEach(options) { opt in
          let active = selection == opt.value
          let hovered = hoveredID == opt.value
          Button {
            guard selection != opt.value else { return }
            selection = opt.value
          } label: {
            HStack(spacing: 6) {
              if let icon = opt.icon {
                NativeIcon(icon, size: .sm)
                  .foregroundStyle(active ? NativePalette.accent : NativePalette.textSecondary)
              }
              NativeStableWeightText(opt.title, style: .callout, isEmphasized: active)
                .foregroundStyle(
                  active || hovered ? NativePalette.textPrimary : NativePalette.textSecondary
                )
              if opt.badgeCount > 0 {
                Text("\(opt.badgeCount)")
                  .font(.ui(.footnote, .semibold).monospacedDigit())
                  .foregroundStyle(opt.badgeColor)
                  .contentTransition(reduceMotion ? .identity : .numericText())
                  .padding(.horizontal, 4)
                  .background(
                    opt.badgeColor.opacity(0.14),
                    in: RoundedRectangle(cornerRadius: NativeMetrics.badgeRadius)
                  )
              }
            }
            .padding(.horizontal, 12)
            .frame(height: NativeMetrics.controlHeight - 4)
            .background {
              if active {
                if reduceMotion {
                  RoundedRectangle(cornerRadius: NativeMetrics.badgeRadius)
                    .fill(NativePalette.surface)
                    .overlay(
                      RoundedRectangle(cornerRadius: NativeMetrics.badgeRadius)
                        .strokeBorder(NativePalette.border, lineWidth: 1)
                    )
                } else {
                  RoundedRectangle(cornerRadius: NativeMetrics.badgeRadius)
                    .fill(NativePalette.surface)
                    .overlay(
                      RoundedRectangle(cornerRadius: NativeMetrics.badgeRadius)
                        .strokeBorder(NativePalette.border, lineWidth: 1)
                    )
                    .shadow(color: .black.opacity(0.05), radius: 1.5, y: 0.5)
                    .matchedGeometryEffect(id: "activeSegmentIndicator", in: indicatorNamespace)
                }
              } else if hovered {
                RoundedRectangle(cornerRadius: NativeMetrics.badgeRadius)
                  .fill(NativePalette.sidebarHover)
              }
            }
            .contentShape(Rectangle())
          }
          .buttonStyle(NativeScalePressButtonStyle(scale: 0.98))
          .focusEffectDisabled()
          .accessibilityAddTraits(active ? .isSelected : [])
          .onHover { isHovering in
            hoveredID = isHovering ? opt.value : (hoveredID == opt.value ? nil : hoveredID)
          }
        }
      }
      .padding(2)
      .frame(height: NativeMetrics.controlHeight)
      .background(
        NativePalette.surfaceSubtle,
        in: RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
      )
      .overlay(
        RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
          .strokeBorder(NativePalette.border, lineWidth: 1)
      )
      .animation(NativeMotion.hover, value: hoveredID)
      .animation(NativeMotion.resolved(NativeMotion.tabIndicator, reduceMotion: reduceMotion), value: selection)
    }
  }

  /// Compact choice between two to four views of the same card, for example a chart's metric.
  struct NativePillPicker<Selection: Hashable>: View {
    struct Option: Identifiable {
      let value: Selection
      let title: String
      var id: Selection { value }
    }

    @Binding var selection: Selection
    let options: [Option]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var pillNamespace
    @State private var hoveredID: Selection?

    private var pill: some View {
      RoundedRectangle(cornerRadius: NativeMetrics.badgeRadius)
        .fill(NativePalette.accentSubtle)
    }

    var body: some View {
      HStack(spacing: 4) {
        ForEach(options) { opt in
          let active = selection == opt.value
          Button {
            guard selection != opt.value else { return }
            selection = opt.value
          } label: {
            NativeStableWeightText(opt.title, style: .subheadline, isEmphasized: active)
              .foregroundStyle(
                active
                  ? NativePalette.accent
                  : (hoveredID == opt.value ? NativePalette.textPrimary : NativePalette.textSecondary)
              )
              .padding(.horizontal, 8)
              .frame(height: 20)
              .background {
                if active {
                  if reduceMotion {
                    pill
                  } else {
                    pill.matchedGeometryEffect(id: "activePill", in: pillNamespace)
                  }
                }
              }
              .contentShape(Rectangle())
          }
          .buttonStyle(NativeScalePressButtonStyle())
          .focusEffectDisabled()
          .accessibilityAddTraits(active ? .isSelected : [])
          .onHover { isHovering in
            hoveredID = isHovering ? opt.value : (hoveredID == opt.value ? nil : hoveredID)
          }
        }
      }
      .animation(NativeMotion.hover, value: hoveredID)
      .animation(
        NativeMotion.resolved(NativeMotion.tabIndicator, reduceMotion: reduceMotion),
        value: selection
      )
    }
  }

  @MainActor
  private final class NativeDropdownAnchorView: NSView {
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
  }

  private struct NativeDropdownAnchor: NSViewRepresentable {
    @Binding var anchorView: NSView?

    func makeNSView(context: Context) -> NSView {
      let view = NativeDropdownAnchorView()
      DispatchQueue.main.async {
        anchorView = view
      }
      return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
      if anchorView !== nsView {
        DispatchQueue.main.async {
          anchorView = nsView
        }
      }
    }
  }

  @MainActor
  private final class NativeMenuActionTrampoline: NSObject {
    var actions: [@MainActor () -> Void] = []
    let handler: (@MainActor (Int) -> Void)?

    init(handler: (@MainActor (Int) -> Void)? = nil) {
      self.handler = handler
    }

    @objc func didSelectItem(_ sender: NSMenuItem) {
      if let handler {
        handler(sender.tag)
      } else if actions.indices.contains(sender.tag) {
        actions[sender.tag]()
      }
    }
  }

  struct NativeMenuEntry {
    enum Kind {
      case action(
        title: String,
        checked: Bool = false,
        destructive: Bool = false,
        image: NSImage? = nil,
        systemImage: String? = nil,
        isEnabled: Bool = true,
        handler: @MainActor () -> Void
      )
      case header(String)
      case divider
    }

    let kind: Kind

    static func item(
      _ title: String,
      checked: Bool = false,
      destructive: Bool = false,
      image: NSImage? = nil,
      systemImage: String? = nil,
      isEnabled: Bool = true,
      action: @escaping @MainActor () -> Void
    ) -> NativeMenuEntry {
      NativeMenuEntry(
        kind: .action(
          title: title,
          checked: checked,
          destructive: destructive,
          image: image,
          systemImage: systemImage,
          isEnabled: isEnabled,
          handler: action
        )
      )
    }

    static func header(_ title: String) -> NativeMenuEntry {
      NativeMenuEntry(kind: .header(title))
    }

    static var divider: NativeMenuEntry {
      NativeMenuEntry(kind: .divider)
    }
  }

  struct NativeMenuButton<LabelContent: View>: View {
    var compact: Bool = false
    var iconOnly: Bool = false
    var borderlessAtRest: Bool = false
    /// Edges where the label, not the invisible hit area, lines up with the column.
    var bleed: Edge.Set = []
    var dialogTitle: String? = nil
    var preferSystemMenu: Bool = false
    var entries: () -> [NativeMenuEntry] = { [] }
    @ViewBuilder let label: () -> LabelContent
    /// Runs instead of opening a list, for selectors whose choices need a form of their own.
    var onPress: (() -> Void)? = nil
    @Environment(\.nativeIsChinese) private var isChinese

    @State private var hovered = false
    @State private var isOpen = false
    @State private var anchorView: NSView?
    @State private var builtEntries: [NativeMenuEntry] = []

    var body: some View {
      let height = compact ? NativeMetrics.controlHeightSmall : NativeMetrics.controlHeight
      Button {
        if let onPress {
          onPress()
          return
        }
        let items = entries()
        guard !items.isEmpty else { return }
        if preferSystemMenu {
          presentSystemMenu(items)
        } else {
          builtEntries = items
          isOpen = true
        }
      } label: {
        label()
          .padding(.horizontal, iconOnly ? 0 : ((borderlessAtRest || compact) ? 8 : 12))
          .frame(width: iconOnly ? height : nil, height: height)
          .background(
            RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
              .fill(
                isOpen
                  ? NativePalette.surfaceHover
                  : (hovered
                    ? NativePalette.surfaceSubtle
                    : (borderlessAtRest ? Color.clear : NativePalette.surface))
              )
          )
          .overlay(
            RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
              .strokeBorder(
                (isOpen || hovered)
                  ? (borderlessAtRest ? NativePalette.border : NativePalette.borderStrong)
                  : (borderlessAtRest ? Color.clear : NativePalette.border),
                lineWidth: 1
              )
          )
          .contentShape(RoundedRectangle(cornerRadius: NativeMetrics.controlRadius))
      }
      .buttonStyle(NativeScalePressButtonStyle(scale: iconOnly ? 0.94 : 0.97))
      .focusEffectDisabled()
      .background(NativeDropdownAnchor(anchorView: $anchorView))
      .animation(NativeMotion.hover, value: hovered)
      .animation(NativeMotion.hover, value: isOpen)
      .onHover { hovered = $0 }
      .padding(bleed, -NativeMetrics.menuContentInset)
      .sheet(isPresented: $isOpen) {
        NativeMenuSelectionDialog(
          fallbackTitle: dialogTitle ?? (isChinese ? "选择" : "Choose"),
          entries: builtEntries,
          onDismiss: { isOpen = false }
        )
      }
    }

    @MainActor
    private func presentSystemMenu(_ built: [NativeMenuEntry]) {
      guard let anchorView, !built.isEmpty else { return }
      let menu = NSMenu()
      menu.autoenablesItems = false
      menu.minimumWidth = max(anchorView.bounds.width, 140)

      let trampoline = NativeMenuActionTrampoline()

      for entry in built {
        switch entry.kind {
        case .divider:
          menu.addItem(.separator())
        case .header(let title):
          let headerItem = NSMenuItem.sectionHeader(title: title)
          menu.addItem(headerItem)
        case .action(let title, let checked, let destructive, let image, let systemImage, let enabled, let handler):
          let tag = trampoline.actions.count
          trampoline.actions.append(handler)
          let item = NSMenuItem(
            title: title,
            action: #selector(NativeMenuActionTrampoline.didSelectItem(_:)),
            keyEquivalent: ""
          )
          item.target = trampoline
          item.tag = tag
          item.isEnabled = enabled
          item.state = checked ? .on : .off
          if let image {
            item.image = image
          } else if let systemImage,
            let sym = NSImage(systemSymbolName: systemImage, accessibilityDescription: nil)
          {
            item.image = sym
          }
          if destructive {
            item.attributedTitle = NSAttributedString(
              string: title,
              attributes: [
                .foregroundColor: NSColor.systemRed,
                .font: NSFont.menuFont(ofSize: 0),
              ]
            )
          }
          menu.addItem(item)
        }
      }

      isOpen = true
      withExtendedLifetime(trampoline) {
        _ = menu.popUp(
          positioning: nil,
          at: NSPoint(x: 0, y: anchorView.bounds.height + 4),
          in: anchorView
        )
      }
      isOpen = false
    }
  }

  /// What a selector shows: an optional mark, words of one size on one baseline, then the caret.
  struct NativeSelectorLabel<Leading: View>: View {
    let title: String
    var prefix: String? = nil
    var value: String? = nil
    var valueColor: Color = NativePalette.textSecondary
    /// `.callout` is for selectors that sit in a line of metadata.
    var style: NativeTextStyle = .body
    @ViewBuilder let leading: () -> Leading
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(
      _ title: String,
      prefix: String? = nil,
      value: String? = nil,
      valueColor: Color = NativePalette.textSecondary,
      style: NativeTextStyle = .body,
      @ViewBuilder leading: @escaping () -> Leading = { EmptyView() }
    ) {
      self.title = title
      self.style = style
      self.prefix = prefix
      self.value = value
      self.valueColor = valueColor
      self.leading = leading
    }

    var body: some View {
      HStack(spacing: 6) {
        leading()

        HStack(alignment: .firstTextBaseline, spacing: 6) {
          if let prefix {
            Text(prefix)
              .foregroundStyle(NativePalette.textTertiary)
              .layoutPriority(1)
          }

          Text(title)
            .foregroundStyle(style == .body ? NativePalette.textPrimary : NativePalette.textSecondary)
            .truncationMode(.middle)

          if let value {
            Text(value)
              .monospacedDigit()
              .foregroundStyle(valueColor)
              .contentTransition(reduceMotion ? .identity : .numericText())
              .layoutPriority(1)
          }
        }
        .font(.ui(style))
        .lineLimit(1)

        PhosphorIcon(.caretDown, size: .xs)
          .foregroundStyle(NativePalette.iconMuted)
      }
    }
  }

  struct NativeDialogHeader<Leading: View, Trailing: View>: View {
    let title: String
    var subtitle: String? = nil
    var showDivider: Bool = true
    var onClose: (() -> Void)? = nil
    @ViewBuilder let leading: () -> Leading
    @ViewBuilder let trailing: () -> Trailing

    init(
      _ title: String,
      subtitle: String? = nil,
      showDivider: Bool = true,
      onClose: (() -> Void)? = nil,
      @ViewBuilder leading: @escaping () -> Leading,
      @ViewBuilder trailing: @escaping () -> Trailing
    ) {
      self.title = title
      self.subtitle = subtitle
      self.showDivider = showDivider
      self.onClose = onClose
      self.leading = leading
      self.trailing = trailing
    }

    var body: some View {
      VStack(spacing: 0) {
        HStack(spacing: 8) {
          leading()

          VStack(alignment: .leading, spacing: 2) {
            Text(title)
              .font(.ui(.heading, .semibold))
              .foregroundStyle(NativePalette.textPrimary)
              .lineLimit(1)
              .truncationMode(.tail)

            if let subtitle, !subtitle.isEmpty {
              Text(subtitle)
                .font(.ui(.callout))
                .foregroundStyle(NativePalette.textSecondary)
                .lineLimit(1)
                .truncationMode(.middle)
            }
          }
          .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)

          trailing()

          if let onClose {
            Button(action: onClose) {
              PhosphorIcon(.x, size: .md)
            }
            .buttonStyle(NativeIconButtonStyle())
            .keyboardShortcut(.cancelAction)
            .focusEffectDisabled()
            .padding(.trailing, -NativeMetrics.iconButtonInset)
          }
        }
        .padding(.horizontal, NativeMetrics.dialogPadding)
        .frame(height: (subtitle?.isEmpty == false) ? 56 : 48)
        .background(NativePalette.surface)

        if showDivider {
          NativeDivider()
        }
      }
    }
  }

  extension NativeDialogHeader where Leading == EmptyView, Trailing == EmptyView {
    init(
      _ title: String,
      subtitle: String? = nil,
      showDivider: Bool = true,
      onClose: (() -> Void)? = nil
    ) {
      self.title = title
      self.subtitle = subtitle
      self.showDivider = showDivider
      self.onClose = onClose
      self.leading = { EmptyView() }
      self.trailing = { EmptyView() }
    }
  }

  extension NativeDialogHeader where Leading == EmptyView {
    init(
      _ title: String,
      subtitle: String? = nil,
      showDivider: Bool = true,
      onClose: (() -> Void)? = nil,
      @ViewBuilder trailing: @escaping () -> Trailing
    ) {
      self.title = title
      self.subtitle = subtitle
      self.showDivider = showDivider
      self.onClose = onClose
      self.leading = { EmptyView() }
      self.trailing = trailing
    }
  }

  extension NativeDialogHeader where Trailing == EmptyView {
    init(
      _ title: String,
      subtitle: String? = nil,
      showDivider: Bool = true,
      onClose: (() -> Void)? = nil,
      @ViewBuilder leading: @escaping () -> Leading
    ) {
      self.title = title
      self.subtitle = subtitle
      self.showDivider = showDivider
      self.onClose = onClose
      self.leading = leading
      self.trailing = { EmptyView() }
    }
  }

  struct NativeDialogFooter<Leading: View, Trailing: View>: View {
    @ViewBuilder let leading: () -> Leading
    @ViewBuilder let trailing: () -> Trailing

    var body: some View {
      VStack(spacing: 0) {
        NativeDivider()
        HStack(spacing: 8) {
          leading()
          Spacer(minLength: 8)
          trailing()
        }
        .padding(.horizontal, NativeMetrics.dialogPadding)
        .frame(height: 52)
        .background(NativePalette.surface)
      }
    }
  }

  extension NativeDialogFooter where Leading == EmptyView {
    init(@ViewBuilder trailing: @escaping () -> Trailing) {
      self.leading = { EmptyView() }
      self.trailing = trailing
    }
  }

  extension EnvironmentValues {
    /// The app's own language setting, for shared controls that have no model to ask.
    @Entry var nativeIsChinese = false
  }

  struct NativeMenuSelectionDialog: View {
    let fallbackTitle: String
    let entries: [NativeMenuEntry]
    let onDismiss: () -> Void
    @Environment(\.nativeIsChinese) private var isChinese
    @State private var searchQuery = ""
    @State private var hoveredIndex: Int? = nil

    private var resolvedTitle: String {
      if case .header(let title) = entries.first?.kind, !title.isEmpty {
        return title
      }
      return fallbackTitle
    }

    private var bodyEntries: [(index: Int, entry: NativeMenuEntry)] {
      let start = (entries.first.map { if case .header = $0.kind { return 1 } else { return 0 } }) ?? 0
      return entries.dropFirst(start).enumerated().map { (index: $0.offset, entry: $0.element) }
    }

    private var actionCount: Int {
      bodyEntries.reduce(into: 0) { count, pair in
        if case .action = pair.entry.kind { count += 1 }
      }
    }

    private var filteredEntries: [(index: Int, entry: NativeMenuEntry)] {
      let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
      guard !q.isEmpty else { return bodyEntries }
      return bodyEntries.filter { pair in
        switch pair.entry.kind {
        case .action(let title, _, _, _, _, _, _):
          return title.lowercased().contains(q)
        case .header, .divider:
          return false
        }
      }
    }

    private var exactListHeight: CGFloat {
      guard !filteredEntries.isEmpty else { return 76 }
      var total: CGFloat = 16
      for (offset, pair) in filteredEntries.enumerated() {
        if offset > 0 { total += 2 }
        switch pair.entry.kind {
        case .action:
          total += 34
        case .header:
          total += 24
        case .divider:
          total += 9
        }
      }
      return min(max(total, 58), 340)
    }

    var body: some View {
      VStack(spacing: 0) {
        HStack(spacing: 8) {
          Text(resolvedTitle)
            .font(.ui(.heading, .semibold))
            .foregroundStyle(NativePalette.textPrimary)
            .lineLimit(1)
          Spacer(minLength: 8)
          Button {
            onDismiss()
          } label: {
            PhosphorIcon(.x, size: .md)
          }
          .buttonStyle(NativeIconButtonStyle())
          .keyboardShortcut(.cancelAction)
          .focusEffectDisabled()
          .padding(.trailing, -NativeMetrics.iconButtonInset)
        }
        .padding(.horizontal, NativeMetrics.dialogPadding)
        .frame(height: 48)
        .background(NativePalette.surface)

        if actionCount >= 6 {
          NativeSearchField(placeholder: isChinese ? "搜索" : "Search", text: $searchQuery)
            .padding(.horizontal, NativeMetrics.dialogPadding)
            .padding(.bottom, 12)
            .background(NativePalette.surface)
        }

        NativeDivider()

        ScrollView(.vertical) {
          VStack(spacing: 2) {
            if filteredEntries.isEmpty {
              Text(isChinese ? "无匹配" : "No matches")
                .font(.ui(.callout))
                .foregroundStyle(NativePalette.textTertiary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 24)
            } else {
              ForEach(filteredEntries, id: \.index) { pair in
                entryRow(pair.entry, rowIndex: pair.index)
              }
            }
          }
          .padding(8)
        }
        .scrollContentBackground(.hidden)
        .frame(height: exactListHeight)
      }
      .frame(width: 360)
      .background(NativePalette.surface)
    }

    @ViewBuilder
    private func entryRow(_ entry: NativeMenuEntry, rowIndex: Int) -> some View {
      switch entry.kind {
      case .divider:
        NativeDivider()
          .padding(.vertical, 4)
          .padding(.horizontal, 8)
      case .header(let title):
        Text(title)
          .font(.ui(.subheadline, .medium))
          .foregroundStyle(NativePalette.textTertiary)
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(.horizontal, 8)
          .padding(.top, 6)
          .padding(.bottom, 2)
      case .action(let title, let checked, let destructive, let image, let systemImage, let enabled, let handler):
        let isHovered = hoveredIndex == rowIndex
        Button {
          onDismiss()
          handler()
        } label: {
          HStack(spacing: 8) {
            if let image {
              Image(nsImage: image)
                .renderingMode(.original)
                .frame(width: 16, height: 16)
            } else if let systemImage {
              NativeIcon(systemImage, size: .md)
                .foregroundStyle(destructive ? NativePalette.danger : NativePalette.textSecondary)
                .frame(width: 16, height: 16)
            }

            Text(title)
              .font(.ui(.body, checked ? .semibold : .regular))
              .foregroundStyle(
                destructive
                  ? NativePalette.danger
                  : (enabled ? NativePalette.textPrimary : NativePalette.textTertiary)
              )
              .lineLimit(1)
              .truncationMode(.middle)

            Spacer(minLength: 8)

            if checked {
              PhosphorIcon(.check, size: .md)
                .foregroundStyle(NativePalette.accent)
            }
          }
          .padding(.horizontal, 8)
          .frame(height: 34)
          .frame(maxWidth: .infinity, alignment: .leading)
          .background(
            RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
              .fill(
                checked
                  ? NativePalette.surfaceSubtle
                  : (isHovered && enabled ? NativePalette.surfaceSubtle.opacity(0.65) : Color.clear)
              )
          )
          .contentShape(RoundedRectangle(cornerRadius: NativeMetrics.controlRadius))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .focusEffectDisabled()
        .onHover { hovering in
          hoveredIndex = hovering ? rowIndex : (hoveredIndex == rowIndex ? nil : hoveredIndex)
        }
      }
    }
  }

  struct NativeDropdown<Selection: Hashable>: View {
    struct Option: Identifiable {
      let value: Selection
      let title: String
      var id: Selection { value }
    }

    @Binding var selection: Selection
    let options: [Option]
    var leadingIcon: String? = nil
    var placeholder: String = ""
    var dialogTitle: String? = nil
    var isDisabled: Bool = false
    @Environment(\.nativeIsChinese) private var isChinese

    @State private var hovered = false
    @State private var isOpen = false

    private var selectedTitle: String {
      options.first(where: { $0.value == selection })?.title ?? placeholder
    }

    var body: some View {
      Button {
        guard !isDisabled, !options.isEmpty else { return }
        isOpen = true
      } label: {
        HStack(spacing: 6) {
          if let leadingIcon {
            NativeIcon(leadingIcon, size: .md)
              .foregroundStyle(NativePalette.textSecondary)
          }
          Text(selectedTitle)
            .font(.ui(.body, .medium))
            .foregroundStyle(isDisabled ? NativePalette.textTertiary : NativePalette.textPrimary)
            .lineLimit(1)
            .truncationMode(.tail)
          Spacer(minLength: 6)
          PhosphorIcon(.caretDown, size: .xs)
            .foregroundStyle(NativePalette.iconMuted)
        }
        .padding(.horizontal, 8)
        .frame(height: NativeMetrics.controlHeight)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
          RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
            .fill(
              isOpen
                ? NativePalette.surfaceHover
                : (hovered && !isDisabled ? NativePalette.surfaceSubtle : NativePalette.surface)
            )
        )
        .overlay(
          RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
            .strokeBorder(
              (isOpen || (hovered && !isDisabled)) ? NativePalette.borderStrong : NativePalette.border,
              lineWidth: 1
            )
        )
        .contentShape(RoundedRectangle(cornerRadius: NativeMetrics.controlRadius))
      }
      .buttonStyle(NativeScalePressButtonStyle(scale: 0.98))
      .focusEffectDisabled()
      .disabled(isDisabled)
      .opacity(isDisabled ? 0.5 : 1.0)
      .animation(NativeMotion.hover, value: hovered)
      .animation(NativeMotion.hover, value: isOpen)
      .onHover { hovered = $0 }
      .sheet(isPresented: $isOpen) {
        NativeMenuSelectionDialog(
          fallbackTitle: dialogTitle
            ?? (placeholder.isEmpty ? (isChinese ? "选择" : "Choose") : placeholder),
          entries: options.map { opt in
            .item(opt.title, checked: opt.value == selection) {
              selection = opt.value
            }
          },
          onDismiss: { isOpen = false }
        )
      }
    }
  }

  struct NativeSection<HeaderTrailing: View, Content: View>: View {
    let title: String?
    let footer: String?
    @ViewBuilder let headerTrailing: () -> HeaderTrailing
    @ViewBuilder let content: () -> Content

    init(
      _ title: String? = nil,
      footer: String? = nil,
      @ViewBuilder headerTrailing: @escaping () -> HeaderTrailing = { EmptyView() },
      @ViewBuilder content: @escaping () -> Content
    ) {
      self.title = title
      self.footer = footer
      self.headerTrailing = headerTrailing
      self.content = content
    }

    var body: some View {
      VStack(alignment: .leading, spacing: 6) {
        if let title {
          HStack(alignment: .center) {
            Text(title)
              .font(.ui(.callout, .semibold))
              .foregroundStyle(NativePalette.textSecondary)
            Spacer()
            headerTrailing()
          }
        }

        VStack(spacing: 0) {
          content()
        }
        .background(NativePalette.surface)
        .clipShape(RoundedRectangle(cornerRadius: NativeMetrics.cardRadius))
        .overlay(
          RoundedRectangle(cornerRadius: NativeMetrics.cardRadius)
            .strokeBorder(NativePalette.border, lineWidth: 1)
        )

        if let footer, !footer.isEmpty {
          Text(footer)
            .font(.ui(.callout))
            .foregroundStyle(NativePalette.textSecondary)
        }
      }
    }
  }

  struct NativeSettingRow<Control: View>: View {
    let title: String
    let subtitle: String?
    @ViewBuilder let control: () -> Control

    init(
      _ title: String,
      subtitle: String? = nil,
      @ViewBuilder control: @escaping () -> Control
    ) {
      self.title = title
      self.subtitle = subtitle
      self.control = control
    }

    var body: some View {
      HStack(alignment: .center, spacing: 16) {
        VStack(alignment: .leading, spacing: 2) {
          Text(title)
            .font(.ui(.body, .medium))
            .foregroundStyle(NativePalette.textPrimary)
          if let subtitle, !subtitle.isEmpty {
            Text(subtitle)
              .font(.ui(.callout))
              .foregroundStyle(NativePalette.textSecondary)
              .fixedSize(horizontal: false, vertical: true)
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)

        control()
      }
      .padding(.horizontal, NativeMetrics.rowPadH)
      .padding(.vertical, NativeMetrics.rowPadV)
    }
  }

  struct NativeBadge: View {
    let text: String
    let color: Color

    var body: some View {
      Text(text)
        .font(.ui(.subheadline, .medium).monospacedDigit())
        .foregroundStyle(color)
        .lineLimit(1)
        .padding(.horizontal, 6)
        .frame(height: 18)
        .background(
          color.opacity(0.11),
          in: RoundedRectangle(cornerRadius: NativeMetrics.badgeRadius)
        )
    }
  }

  struct NativeStatusDot: View {
    static let size: CGFloat = 6

    let color: Color
    /// An outline marks "idle", so running and idle differ in shape as well as colour.
    var isHollow = false

    var body: some View {
      Group {
        if isHollow {
          Circle().strokeBorder(color, lineWidth: 1.25)
        } else {
          Circle().fill(color)
        }
      }
      .frame(width: Self.size, height: Self.size)
    }
  }

  struct NativeCalloutBanner: View {
    let icon: String
    let tone: Color
    let message: String
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
      HStack(alignment: .center, spacing: 8) {
        NativeIcon(icon, size: .md)
          .foregroundStyle(tone)
        Text(message)
          .font(.ui(.callout))
          .foregroundStyle(NativePalette.textPrimary)
          .fixedSize(horizontal: false, vertical: true)
        Spacer(minLength: 8)
        if let actionTitle, let action {
          Button(actionTitle, action: action)
            .buttonStyle(NativeSecondaryButtonStyle(compact: true))
        }
      }
      .padding(.horizontal, NativeMetrics.rowPadH)
      .padding(.vertical, 8)
      .background(
        tone.opacity(0.08),
        in: RoundedRectangle(cornerRadius: NativeMetrics.cardRadius)
      )
      .overlay(
        RoundedRectangle(cornerRadius: NativeMetrics.cardRadius)
          .strokeBorder(tone.opacity(0.26), lineWidth: 1)
      )
    }
  }

  struct NativeKPICell: View {
    let title: String
    let value: String
    var subtitle: String? = nil
    var valueColor: Color = NativePalette.textPrimary
    var isSelected: Bool = false
    var action: (() -> Void)? = nil
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
      Group {
        if let action {
          Button {
            action()
          } label: {
            cellBody(interactive: true)
          }
          .buttonStyle(NativeScalePressButtonStyle(scale: 0.985))
          .focusEffectDisabled()
          .onHover { hovered = $0 }
        } else {
          cellBody(interactive: false)
        }
      }
    }

    private func cellBody(interactive: Bool) -> some View {
      VStack(alignment: .leading, spacing: 2) {
        Text(title)
          .font(.ui(.subheadline, .medium))
          .foregroundStyle(NativePalette.textSecondary)
          .lineLimit(1)
        Text(value)
          .font(.ui(.metric, .semibold).monospacedDigit())
          .foregroundStyle(valueColor)
          .contentTransition(reduceMotion ? .identity : .numericText())
          .lineLimit(1)
          .minimumScaleFactor(0.8)
        if let subtitle {
          Text(subtitle)
            .font(.ui(.subheadline))
            .foregroundStyle(NativePalette.textTertiary)
            .lineLimit(1)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.horizontal, NativeMetrics.rowPadH)
      .padding(.vertical, 12)
      .background(
        isSelected
          ? NativePalette.accentSubtle
          : ((interactive && hovered) ? NativePalette.surfaceSubtle.opacity(0.6) : Color.clear)
      )
      .contentShape(Rectangle())
      .animation(NativeMotion.hover, value: hovered)
      .animation(NativeMotion.resolved(NativeMotion.selection, reduceMotion: reduceMotion), value: isSelected)
    }
  }

  struct NativeEmptyState: View {
    let icon: String
    let title: String
    var subtitle: String? = nil
    var primaryTitle: String? = nil
    var primaryAction: (() -> Void)? = nil
    var secondaryTitle: String? = nil
    var secondaryIcon: String? = nil
    var secondaryAction: (() -> Void)? = nil

    var body: some View {
      VStack(spacing: 12) {
        NativeIcon(icon, size: .xl)
          .foregroundStyle(NativePalette.textSecondary)
          .frame(width: 40, height: 40)
          .background(
            NativePalette.surfaceSubtle,
            in: RoundedRectangle(cornerRadius: NativeMetrics.cardRadius)
          )

        VStack(spacing: 4) {
          Text(title)
            .font(.ui(.heading, .semibold))
            .foregroundStyle(NativePalette.textPrimary)
          if let subtitle {
            Text(subtitle)
              .font(.ui(.callout))
              .foregroundStyle(NativePalette.textSecondary)
              .multilineTextAlignment(.center)
              .frame(maxWidth: 380)
          }
        }

        if primaryTitle != nil || secondaryTitle != nil {
          HStack(spacing: 8) {
            if let primaryTitle, let primaryAction {
              Button(primaryTitle, action: primaryAction)
                .buttonStyle(NativePrimaryButtonStyle())
            }
            if let secondaryTitle, let secondaryAction {
              Button(action: secondaryAction) {
                if let secondaryIcon {
                  HStack(spacing: 6) {
                    NativeIcon(secondaryIcon, size: .md)
                    Text(secondaryTitle)
                  }
                } else {
                  Text(secondaryTitle)
                }
              }
              .buttonStyle(NativeSecondaryButtonStyle())
            }
          }
          .padding(.top, 4)
        }
      }
      .frame(maxWidth: .infinity)
      .padding(.vertical, 24)
      .padding(.horizontal, 16)
    }
  }

  struct NativeEmptyCardRow: View {
    let text: String

    var body: some View {
      Text(text)
        .font(.ui(.body))
        .foregroundStyle(NativePalette.textSecondary)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 24)
    }
  }

  enum CountryFlagHelper {
    private static let supportedISOCodes: Set<String> = [
      "US", "JP", "SG", "GB", "DE", "HK", "TW", "KR", "NL", "FR",
      "CA", "AU", "CH", "SE", "IE", "IN", "BR",
    ]

    private static let regionKeywordMappings: [(keyword: String, code: String)] = [
      ("澳大利亚", "AU"),
      ("法兰克福", "DE"),
      ("新加坡", "SG"),
      ("加拿大", "CA"),
      ("美国", "US"),
      ("美西", "US"),
      ("美东", "US"),
      ("日本", "JP"),
      ("东京", "JP"),
      ("大阪", "JP"),
      ("狮城", "SG"),
      ("英国", "GB"),
      ("伦敦", "GB"),
      ("德国", "DE"),
      ("香港", "HK"),
      ("台湾", "TW"),
      ("台北", "TW"),
      ("韩国", "KR"),
      ("首尔", "KR"),
      ("澳洲", "AU"),
      ("法国", "FR"),
      ("荷兰", "NL"),
      ("瑞士", "CH"),
      ("瑞典", "SE"),
      ("爱尔兰", "IE"),
      ("印度", "IN"),
      ("巴西", "BR"),
    ]

    private static func normalizeCode(_ code: String) -> String {
      let upper = code.uppercased()
      return upper == "UK" ? "GB" : upper
    }

    static func flag(forCountryCode code: String?) -> String {
      guard let raw = code?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
        return "🌐"
      }
      let normalized = normalizeCode(raw)
      let scalars = Array(normalized.unicodeScalars)
      guard scalars.count == 2,
        scalars.allSatisfy({ $0.value >= 65 && $0.value <= 90 })
      else {
        return "🌐"
      }
      var result = String.UnicodeScalarView()
      for scalar in scalars {
        if let regional = UnicodeScalar(0x1F1E6 + (scalar.value - 65)) {
          result.append(regional)
        }
      }
      return result.count == 2 ? String(result) : "🌐"
    }

    static func inferCountryCode(from raw: String?) -> String? {
      guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty
      else {
        return nil
      }

      if trimmed.count == 2 {
        let normalized = normalizeCode(trimmed)
        let scalars = Array(normalized.unicodeScalars)
        if scalars.count == 2, scalars.allSatisfy({ $0.value >= 65 && $0.value <= 90 }) {
          if supportedISOCodes.contains(normalized) {
            return normalized
          }
          if normalized != "OK" && normalized != "NA" {
            return normalized
          }
        }
      }

      let scalars = Array(trimmed.unicodeScalars)
      if scalars.count >= 2 {
        var idx = 0
        while idx + 1 < scalars.count {
          let first = scalars[idx].value
          let second = scalars[idx + 1].value
          if (0x1F1E6...0x1F1FF).contains(first), (0x1F1E6...0x1F1FF).contains(second) {
            if let a = UnicodeScalar(65 + (first - 0x1F1E6)),
              let b = UnicodeScalar(65 + (second - 0x1F1E6))
            {
              return normalizeCode(String(String.UnicodeScalarView([a, b])))
            }
          }
          idx += 1
        }
      }

      for mapping in regionKeywordMappings where trimmed.contains(mapping.keyword) {
        return mapping.code
      }

      let tokens = trimmed.split { ch in
        guard let scalar = ch.unicodeScalars.first, ch.unicodeScalars.count == 1 else {
          return true
        }
        let v = scalar.value
        return !((48...57).contains(v) || (65...90).contains(v) || (97...122).contains(v))
      }.map(String.init)

      for token in tokens where token.count == 2 && token == token.uppercased() {
        let normalized = normalizeCode(token)
        if supportedISOCodes.contains(normalized) {
          return normalized
        }
      }

      for token in tokens where token.count == 2 && token != "in" {
        let normalized = normalizeCode(token)
        if supportedISOCodes.contains(normalized) {
          return normalized
        }
      }

      let lower = trimmed.lowercased()
      let englishKeywords: [(String, String)] = [
        ("united states", "US"), ("los angeles", "US"), ("seattle", "US"), ("silicon valley", "US"), ("san jose", "US"),
        ("tokyo", "JP"), ("osaka", "JP"), ("japan", "JP"),
        ("singapore", "SG"),
        ("united kingdom", "GB"), ("london", "GB"),
        ("frankfurt", "DE"), ("germany", "DE"),
        ("hong kong", "HK"), ("hongkong", "HK"),
        ("taiwan", "TW"), ("taipei", "TW"),
        ("seoul", "KR"), ("korea", "KR"),
        ("amsterdam", "NL"), ("netherlands", "NL"),
        ("paris", "FR"), ("france", "FR"),
        ("canada", "CA"), ("toronto", "CA"), ("vancouver", "CA"),
        ("australia", "AU"), ("sydney", "AU"),
        ("zurich", "CH"), ("switzerland", "CH"),
        ("stockholm", "SE"), ("sweden", "SE"),
        ("dublin", "IE"), ("ireland", "IE"),
        ("mumbai", "IN"), ("india", "IN"),
        ("brazil", "BR"), ("sao paulo", "BR"),
      ]
      for (kw, code) in englishKeywords where lower.contains(kw) {
        return code
      }

      return nil
    }

    static func localizedCountryName(for code: String, isChinese: Bool) -> String {
      let normalized = normalizeCode(code.trimmingCharacters(in: .whitespacesAndNewlines))
      switch normalized {
      case "US": return isChinese ? "美国" : "United States"
      case "JP": return isChinese ? "日本" : "Japan"
      case "SG": return isChinese ? "新加坡" : "Singapore"
      case "GB": return isChinese ? "英国" : "United Kingdom"
      case "DE": return isChinese ? "德国" : "Germany"
      case "HK": return isChinese ? "香港" : "Hong Kong"
      case "TW": return isChinese ? "台湾" : "Taiwan"
      case "KR": return isChinese ? "韩国" : "South Korea"
      case "CA": return isChinese ? "加拿大" : "Canada"
      case "AU": return isChinese ? "澳大利亚" : "Australia"
      case "FR": return isChinese ? "法国" : "France"
      case "NL": return isChinese ? "荷兰" : "Netherlands"
      case "CH": return isChinese ? "瑞士" : "Switzerland"
      case "SE": return isChinese ? "瑞典" : "Sweden"
      case "IE": return isChinese ? "爱尔兰" : "Ireland"
      case "IN": return isChinese ? "印度" : "India"
      case "BR": return isChinese ? "巴西" : "Brazil"
      default: return normalized
      }
    }
  }
#endif
