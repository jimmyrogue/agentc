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
        let hex = isDark ? dark : light
        let alpha = isDark ? darkAlpha : lightAlpha
        let r = CGFloat((hex >> 16) & 0xFF) / 255.0
        let g = CGFloat((hex >> 8) & 0xFF) / 255.0
        let b = CGFloat(hex & 0xFF) / 255.0
        return NSColor(srgbRed: r, green: g, blue: b, alpha: alpha)
      })
    }

    static let sidebar = dynamic(light: 0xF2F2F3, dark: 0x1F1F22)
    static let canvas = dynamic(light: 0xFAFAFA, dark: 0x252528)
    static let surface = dynamic(light: 0xFFFFFF, dark: 0x2C2C30)
    static let onboardingArtSurface = dynamic(light: 0xFFFFFF, dark: 0x2C2C30)
    static let surfaceSubtle = dynamic(light: 0xF3F3F4, dark: 0x35353A)
    static let surfaceHover = dynamic(light: 0xEBEBEC, dark: 0x3D3D43)
    static let surfaceCode = dynamic(light: 0xF5F5F6, dark: 0x212124)
    static let sidebarSelection = dynamic(light: 0xFFFFFF, dark: 0x2C2C30)
    static let sidebarHover = dynamic(light: 0x18181A, dark: 0xFFFFFF, lightAlpha: 0.04, darkAlpha: 0.055)

    static let border = dynamic(light: 0x18181A, dark: 0xFFFFFF, lightAlpha: 0.085, darkAlpha: 0.095)
    static let borderStrong = dynamic(light: 0x18181A, dark: 0xFFFFFF, lightAlpha: 0.165, darkAlpha: 0.18)
    static let track = dynamic(light: 0x18181A, dark: 0xFFFFFF, lightAlpha: 0.075, darkAlpha: 0.10)

    static let textPrimary = dynamic(light: 0x18181A, dark: 0xF2F2F4)
    static let textSecondary = dynamic(light: 0x626268, dark: 0xA6A6AE)
    static let textTertiary = dynamic(light: 0x92929A, dark: 0x787882)

    static let primaryBg = dynamic(light: 0x1C1C1E, dark: 0xF2F2F4)
    static let primaryFg = dynamic(light: 0xFFFFFF, dark: 0x1C1C1E)
    static let monogramBg = dynamic(light: 0x1C1C1E, dark: 0x2C2C30)
    static let monogramFg = dynamic(light: 0xFFFFFF, dark: 0xF2F2F4)

    static let enji = dynamic(light: 0x8C2D2B, dark: 0xD87773)
    static let accent = dynamic(light: 0x3563C7, dark: 0x6EA0F7)
    static let accentSubtle = dynamic(light: 0x3563C7, dark: 0x6EA0F7, lightAlpha: 0.10, darkAlpha: 0.14)

    static let success = dynamic(light: 0x1E7A50, dark: 0x4CC38A)
    static let successSubtle = dynamic(light: 0x1E7A50, dark: 0x4CC38A, lightAlpha: 0.10, darkAlpha: 0.14)
    static let warning = dynamic(light: 0xB56914, dark: 0xE6AD55)
    static let warningSubtle = dynamic(light: 0xB56914, dark: 0xE6AD55, lightAlpha: 0.10, darkAlpha: 0.14)
    static let danger = dynamic(light: 0xC23A34, dark: 0xEE7B75)
    static let dangerSubtle = dynamic(light: 0xC23A34, dark: 0xEE7B75, lightAlpha: 0.10, darkAlpha: 0.14)
    static let info = dynamic(light: 0x0E7490, dark: 0x38BDF8)
    static let seriesTokens = dynamic(light: 0xC25E0C, dark: 0xFB923C)
    static let seriesSkills = dynamic(light: 0x6D28D9, dark: 0xA78BFA)

    static let agentClaude = dynamic(light: 0xD46B48, dark: 0xE68565)
    static let agentCodex = dynamic(light: 0x158A6C, dark: 0x36C9A8)
    static let agentCopilot = dynamic(light: 0x5E63DF, dark: 0x898EF2)
    static let agentAntigravity = dynamic(light: 0x2F74E6, dark: 0x64A0F8)

    static let tileActiveFill = dynamic(light: 0xFFFFFF, dark: 0x2C2C30)
    static let tileActiveBorder = dynamic(light: 0x1E7A50, dark: 0x4CC38A, lightAlpha: 0.34, darkAlpha: 0.36)
    static let tileStaleFill = dynamic(light: 0xFFFFFF, dark: 0x2C2C30)
    static let tileStaleBorder = dynamic(light: 0xB56914, dark: 0xE6AD55, lightAlpha: 0.38, darkAlpha: 0.38)
    static let shieldProtectedFill = dynamic(light: 0xFFFFFF, dark: 0x2C2C30)
    static let shieldProtectedBorder = dynamic(light: 0x1E7A50, dark: 0x4CC38A, lightAlpha: 0.30, darkAlpha: 0.34)
    static let shieldWarningFill = dynamic(light: 0xFFFFFF, dark: 0x2C2C30)
    static let shieldWarningBorder = dynamic(light: 0xB56914, dark: 0xE6AD55, lightAlpha: 0.34, darkAlpha: 0.36)

    static let workspaceColorTokens: [(id: String, color: Color)] = [
      ("gray", textSecondary),
      ("blue", dynamic(light: 0x2563EB, dark: 0x60A5FA)),
      ("indigo", accent),
      ("purple", seriesSkills),
      ("pink", dynamic(light: 0xDB2777, dark: 0xF472B6)),
      ("red", danger),
      ("orange", seriesTokens),
      ("yellow", warning),
      ("green", success),
      ("teal", info),
    ]

    static func workspaceTint(for token: String?) -> Color? {
      guard let token, !token.isEmpty, token != "gray" else { return nil }
      return workspaceColorTokens.first(where: { $0.id == token })?.color
    }
  }

  enum NativeMetrics {
    static let pagePadding: CGFloat = 20
    static let pageMaxWidth: CGFloat = 1040
    static let sectionSpacing: CGFloat = 14

    static let badgeRadius: CGFloat = 4
    static let controlRadius: CGFloat = 5
    static let cardRadius: CGFloat = 7
    static let stageRadius: CGFloat = 7
    static let tileRadius: CGFloat = 7

    static let controlHeight: CGFloat = 26
    static let controlHeightSmall: CGFloat = 26
    static let rowPadH: CGFloat = 14
    static let rowPadV: CGFloat = 10
    static let controlWidth: CGFloat = 236
    static let controlWidthSmall: CGFloat = 148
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

    static func run(_ animation: Animation, reduceMotion: Bool, _ updates: () -> Void) {
      if reduceMotion {
        withAnimation(reducedFade, updates)
      } else {
        withAnimation(animation, updates)
      }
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
      return .offset(y: 10).combined(with: .scale(scale: 0.96)).combined(with: .opacity)
    }
  }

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
    var size: CGFloat = 10
    var color: Color = NativePalette.textTertiary
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var symbolName: String {
      switch style {
      case .trailing:
        return reduceMotion ? (isExpanded ? "chevron.down" : "chevron.right") : "chevron.right"
      case .vertical:
        return reduceMotion ? (isExpanded ? "chevron.up" : "chevron.down") : "chevron.down"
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
      Image(systemName: symbolName)
        .font(.system(size: size, weight: .semibold))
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

  enum NativeSidebarIconEffect: Equatable {
    case none
    case pulse
    case variableColor
  }

  struct NativeSidebarIcon: View {
    let systemName: String
    var selectedSystemName: String? = nil
    var isSelected: Bool = false
    var tint: Color? = nil
    var effect: NativeSidebarIconEffect = .none
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var transitionPulseTrigger = 0

    private var activeSymbolName: String {
      if isSelected, let selectedSystemName, !selectedSystemName.isEmpty {
        return selectedSystemName
      }
      return systemName
    }

    private var resolvedForeground: Color {
      if let tint { return tint }
      return isSelected ? NativePalette.accent : NativePalette.textSecondary
    }

    var body: some View {
      Image(systemName: activeSymbolName)
        .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
        .symbolRenderingMode(.hierarchical)
        .foregroundStyle(resolvedForeground)
        .frame(width: 16, height: 16)
        .scaleEffect((isSelected && !reduceMotion) ? 1.05 : 1.0)
        .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
        .symbolEffect(.pulse.byLayer, options: .nonRepeating, value: transitionPulseTrigger)
        .animation(reduceMotion ? NativeMotion.reducedFade : NativeMotion.selection, value: isSelected)
        .onChange(of: effect) { oldValue, newValue in
          if !reduceMotion && oldValue == .none && newValue != .none {
            transitionPulseTrigger &+= 1
          }
        }
    }
  }

  struct NativeSidebarSectionHeader: View {
    let title: String
    var topPadding: CGFloat = 14

    var body: some View {
      Text(title)
        .font(.system(size: 11, weight: .semibold))
        .foregroundStyle(NativePalette.textTertiary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 8)
        .padding(.top, topPadding)
        .padding(.bottom, 3)
    }
  }

  struct NativeSidebarRow<Trailing: View>: View {
    let title: String
    let phosphorSymbol: PhosphorSymbol?
    let systemName: String
    let selectedSystemName: String?
    let isSelected: Bool
    let iconTint: Color?
    let iconEffect: NativeSidebarIconEffect
    let selectionNamespace: Namespace.ID?
    let action: () -> Void
    @ViewBuilder let trailing: () -> Trailing
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(
      title: String,
      systemName: String,
      selectedSystemName: String? = nil,
      isSelected: Bool,
      iconTint: Color? = nil,
      iconEffect: NativeSidebarIconEffect = .none,
      selectionNamespace: Namespace.ID? = nil,
      action: @escaping () -> Void,
      @ViewBuilder trailing: @escaping () -> Trailing = { EmptyView() }
    ) {
      self.title = title
      self.phosphorSymbol = nil
      self.systemName = systemName
      self.selectedSystemName = selectedSystemName
      self.isSelected = isSelected
      self.iconTint = iconTint
      self.iconEffect = iconEffect
      self.selectionNamespace = selectionNamespace
      self.action = action
      self.trailing = trailing
    }

    init(
      title: String,
      phosphor: PhosphorSymbol,
      isSelected: Bool,
      iconTint: Color? = nil,
      selectionNamespace: Namespace.ID? = nil,
      action: @escaping () -> Void,
      @ViewBuilder trailing: @escaping () -> Trailing = { EmptyView() }
    ) {
      self.title = title
      self.phosphorSymbol = phosphor
      self.systemName = ""
      self.selectedSystemName = nil
      self.isSelected = isSelected
      self.iconTint = iconTint
      self.iconEffect = .none
      self.selectionNamespace = selectionNamespace
      self.action = action
      self.trailing = trailing
    }

    var body: some View {
      Button(action: action) {
        HStack(spacing: 8) {
          if let phosphorSymbol {
            PhosphorIcon(phosphorSymbol, size: 15)
              .foregroundStyle(iconTint ?? (isSelected ? NativePalette.textPrimary : NativePalette.textTertiary))
              .frame(width: 16, height: 16)
          } else {
            NativeSidebarIcon(
              systemName: systemName,
              selectedSystemName: selectedSystemName,
              isSelected: isSelected,
              tint: iconTint,
              effect: iconEffect
            )
          }
          Text(title)
            .font(.system(size: 12.5, weight: isSelected ? .semibold : .regular))
            .foregroundStyle(isSelected ? NativePalette.textPrimary : NativePalette.textSecondary)
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .layoutPriority(1)
          Spacer(minLength: 4)
          trailing()
        }
        .padding(.horizontal, 9)
        .frame(height: 30)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
          ZStack {
            if isSelected {
              if let ns = selectionNamespace, !reduceMotion {
                RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
                  .fill(NativePalette.sidebarSelection)
                  .overlay(
                    RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
                      .strokeBorder(NativePalette.border, lineWidth: 1)
                  )
                  .matchedGeometryEffect(id: "sidebarActivePill", in: ns)
              } else {
                RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
                  .fill(NativePalette.sidebarSelection)
                  .overlay(
                    RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
                      .strokeBorder(NativePalette.border, lineWidth: 1)
                  )
              }
            } else if hovered {
              RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
                .fill(NativePalette.sidebarHover)
            }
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

      var body: some View {
        configuration.label
          .font(.system(size: compact ? 11.5 : 12.5, weight: .medium))
          .foregroundStyle(NativePalette.primaryFg)
          .padding(.horizontal, compact ? 9 : 12)
          .frame(height: compact ? NativeMetrics.controlHeightSmall : NativeMetrics.controlHeight)
          .background(
            RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
              .fill(NativePalette.primaryBg.opacity(configuration.isPressed ? 0.82 : 1.0))
          )
          .opacity(isEnabled ? 1.0 : 0.42)
          .scaleEffect((configuration.isPressed && isEnabled && !reduceMotion) ? 0.97 : 1.0)
          .animation(reduceMotion ? nil : NativeMotion.press, value: configuration.isPressed)
      }
    }
  }

  struct NativeSuccessButtonStyle: ButtonStyle {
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
          .font(.system(size: compact ? 11.5 : 12.5, weight: .semibold))
          .foregroundStyle(NativePalette.onboardingArtSurface)
          .padding(.horizontal, compact ? 9 : 12)
          .frame(height: compact ? NativeMetrics.controlHeightSmall : NativeMetrics.controlHeight)
          .background(
            RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
              .fill(
                NativePalette.success.opacity(
                  configuration.isPressed
                    ? 0.82
                    : ((hovered && isEnabled) ? 0.91 : 1.0)
                )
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

  struct NativeWarningButtonStyle: ButtonStyle {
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
          .font(.system(size: compact ? 11.5 : 12.5, weight: .semibold))
          .foregroundStyle(NativePalette.onboardingArtSurface)
          .padding(.horizontal, compact ? 9 : 12)
          .frame(height: compact ? NativeMetrics.controlHeightSmall : NativeMetrics.controlHeight)
          .background(
            RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
              .fill(
                NativePalette.warning.opacity(
                  configuration.isPressed
                    ? 0.82
                    : ((hovered && isEnabled) ? 0.91 : 1.0)
                )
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

  struct NativeOnboardingPillButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
      BodyView(configuration: configuration)
    }

    private struct BodyView: View {
      let configuration: Configuration
      @Environment(\.isEnabled) private var isEnabled
      @Environment(\.accessibilityReduceMotion) private var reduceMotion
      @State private var hovered = false

      var body: some View {
        configuration.label
          .font(.system(size: 13.5, weight: .semibold))
          .foregroundStyle(NativePalette.primaryFg)
          .padding(.horizontal, 18)
          .frame(maxWidth: .infinity)
          .frame(height: 40)
          .background(
            Capsule()
              .fill(
                NativePalette.primaryBg.opacity(
                  configuration.isPressed
                    ? 0.84
                    : ((hovered && isEnabled) ? 0.92 : 1.0)
                )
              )
          )
          .contentShape(Capsule())
          .opacity(isEnabled ? 1.0 : 0.44)
          .scaleEffect((configuration.isPressed && isEnabled && !reduceMotion) ? 0.98 : 1.0)
          .animation(reduceMotion ? nil : NativeMotion.press, value: configuration.isPressed)
          .animation(NativeMotion.hover, value: hovered)
          .onHover { hovered = $0 }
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
          .font(.system(size: compact ? 11.5 : 12.5, weight: .medium))
          .foregroundStyle(NativePalette.textPrimary)
          .opacity(isEnabled ? 1.0 : 0.48)
          .padding(.horizontal, compact ? 9 : 11)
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
          .font(.system(size: compact ? 11.5 : 12.5, weight: .medium))
          .foregroundStyle(NativePalette.danger)
          .padding(.horizontal, compact ? 9 : 11)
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
          .font(.system(size: 12, weight: .medium))
          .foregroundStyle(subtle ? (hovered ? NativePalette.textPrimary : NativePalette.textSecondary) : NativePalette.textPrimary)
          .padding(.horizontal, fixedWidth == nil ? 9 : 6)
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
    var height: CGFloat = 34
    @ViewBuilder let trailing: () -> Trailing
    @Namespace private var underlineNamespace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(
      selection: Binding<Selection>,
      options: [Option],
      horizontalPadding: CGFloat = 16,
      height: CGFloat = 34,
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
        HStack(spacing: 18) {
          ForEach(options) { opt in
            let isSelected = selection == opt.value
            Button {
              NativeMotion.run(NativeMotion.tabIndicator, reduceMotion: reduceMotion) {
                selection = opt.value
              }
            } label: {
              VStack(spacing: 0) {
                Spacer(minLength: 0)
                Text(opt.title)
                  .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                  .foregroundStyle(isSelected ? NativePalette.textPrimary : NativePalette.textSecondary)
                  .lineLimit(1)
                Spacer(minLength: 0)
                ZStack {
                  Color.clear.frame(height: 1.5)
                  if isSelected {
                    if reduceMotion {
                      Rectangle()
                        .fill(NativePalette.textPrimary)
                        .frame(height: 1.5)
                    } else {
                      Rectangle()
                        .fill(NativePalette.textPrimary)
                        .frame(height: 1.5)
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
          }
          Spacer(minLength: 0)
          trailing()
        }
        .padding(.horizontal, horizontalPadding)

        Divider()
      }
    }
  }

  extension NativeUnderlineTabBar where Trailing == EmptyView {
    init(
      selection: Binding<Selection>,
      options: [Option],
      horizontalPadding: CGFloat = 16,
      height: CGFloat = 34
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
          .font(.system(size: compact ? 11.5 : 12.5, weight: .medium))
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
          .animation(reduceMotion ? NativeMotion.reducedFade : NativeMotion.selection, value: isActive)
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
      TextField(placeholder, text: $text)
        .textFieldStyle(.plain)
        .font(monospaced ? .system(size: 12.5, design: .monospaced) : .system(size: 12.5))
        .foregroundStyle(NativePalette.textPrimary)
        .multilineTextAlignment(alignment)
        .focused($isFocused)
        .onSubmit { onSubmit?() }
        .padding(.horizontal, 9)
        .frame(height: NativeMetrics.controlHeight)
        .background(
          RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
            .fill(NativePalette.surface)
        )
        .overlay(
          RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
            .strokeBorder(
              isFocused ? NativePalette.accent.opacity(0.65) : NativePalette.border,
              lineWidth: isFocused ? 1.25 : 1
            )
        )
        .animation(NativeMotion.hover, value: isFocused)
    }
  }

  struct NativeSearchField: View {
    let placeholder: String
    @Binding var text: String
    @FocusState private var isFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
      HStack(spacing: 6) {
        Image(systemName: "magnifyingglass")
          .font(.system(size: 11.5, weight: .medium))
          .foregroundStyle(isFocused ? NativePalette.accent : NativePalette.textTertiary)

        TextField(placeholder, text: $text)
          .textFieldStyle(.plain)
          .font(.system(size: 12))
          .foregroundStyle(NativePalette.textPrimary)
          .focused($isFocused)

        if !text.isEmpty {
          Button {
            NativeMotion.run(NativeMotion.selection, reduceMotion: reduceMotion) {
              text = ""
            }
          } label: {
            Image(systemName: "xmark.circle.fill")
              .font(.system(size: 11.5))
              .foregroundStyle(NativePalette.textTertiary)
          }
          .buttonStyle(NativeScalePressButtonStyle(scale: 0.92))
          .transition(NativeMotion.popTransition(reduceMotion: reduceMotion, scale: 0.92))
        }
      }
      .padding(.horizontal, 9)
      .frame(height: NativeMetrics.controlHeight)
      .background(
        RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
          .fill(NativePalette.surface)
      )
      .overlay(
        RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
          .strokeBorder(
            isFocused ? NativePalette.accent.opacity(0.65) : NativePalette.border,
            lineWidth: isFocused ? 1.25 : 1
          )
      )
      .animation(NativeMotion.hover, value: isFocused)
      .animation(reduceMotion ? NativeMotion.reducedFade : NativeMotion.selection, value: text.isEmpty)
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
              HStack(spacing: 5) {
                Text(token)
                  .font(.system(size: 11.5, design: .monospaced))
                  .foregroundStyle(NativePalette.textPrimary)
                  .lineLimit(1)
                  .truncationMode(.middle)
                Button {
                  NativeMotion.run(NativeMotion.selection, reduceMotion: reduceMotion) {
                    items.removeAll { $0 == token }
                  }
                  onChange()
                } label: {
                  Image(systemName: "xmark")
                    .font(.system(size: 8.5, weight: .bold))
                    .foregroundStyle(NativePalette.textTertiary)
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
          y += rowHeight + spacing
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
          y += rowHeight + spacing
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
          .font(
            monospaced
              ? .system(size: 11.5, weight: isSelected ? .semibold : .medium, design: .monospaced)
              : .system(size: 11.5, weight: isSelected ? .semibold : .medium)
          )
          .padding(.horizontal, 9)
          .frame(height: NativeMetrics.controlHeightSmall)
          .background(
            RoundedRectangle(cornerRadius: NativeMetrics.badgeRadius)
              .fill(
                isSelected
                  ? NativePalette.primaryBg
                  : (hovered ? NativePalette.surfaceSubtle : NativePalette.surface)
              )
          )
          .overlay(
            RoundedRectangle(cornerRadius: NativeMetrics.badgeRadius)
              .strokeBorder(
                isSelected
                  ? NativePalette.primaryBg
                  : (hovered ? NativePalette.borderStrong : NativePalette.border),
                lineWidth: 1
              )
          )
          .foregroundStyle(isSelected ? NativePalette.primaryFg : (hovered ? NativePalette.textPrimary : NativePalette.textSecondary))
          .contentShape(RoundedRectangle(cornerRadius: NativeMetrics.badgeRadius))
      }
      .buttonStyle(NativeScalePressButtonStyle(scale: 0.97))
      .focusEffectDisabled()
      .animation(NativeMotion.hover, value: hovered)
      .animation(reduceMotion ? NativeMotion.reducedFade : NativeMotion.selection, value: isSelected)
      .onHover { hovered = $0 }
    }
  }

  struct NativeSegmentedControl<Selection: Hashable>: View {
    struct Option: Identifiable {
      let value: Selection
      let title: String
      var icon: String? = nil
      var selectedIcon: String? = nil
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
            NativeMotion.run(NativeMotion.tabIndicator, reduceMotion: reduceMotion) {
              selection = opt.value
            }
          } label: {
            HStack(spacing: 5) {
              if let icon = opt.icon {
                let symbol = (active ? (opt.selectedIcon ?? icon) : icon)
                Image(systemName: symbol)
                  .font(.system(size: 11, weight: active ? .semibold : .medium))
                  .foregroundStyle(active ? NativePalette.accent : NativePalette.textSecondary)
                  .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
              }
              Text(opt.title)
                .font(.system(size: 12, weight: active ? .semibold : .medium))
                .foregroundStyle(
                  active
                    ? NativePalette.textPrimary
                    : (hovered ? NativePalette.textPrimary.opacity(0.85) : NativePalette.textSecondary)
                )
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
              if opt.badgeCount > 0 {
                Text("\(opt.badgeCount)")
                  .font(.system(size: 10, weight: .semibold).monospacedDigit())
                  .foregroundStyle(opt.badgeColor)
                  .contentTransition(reduceMotion ? .identity : .numericText())
                  .padding(.horizontal, 4)
                  .padding(.vertical, 0.5)
                  .background(
                    opt.badgeColor.opacity(0.14),
                    in: RoundedRectangle(cornerRadius: 3)
                  )
              }
            }
            .padding(.horizontal, 10)
            .frame(height: NativeMetrics.controlHeight - 4)
            .background {
              if active {
                if reduceMotion {
                  RoundedRectangle(cornerRadius: NativeMetrics.badgeRadius)
                    .fill(NativePalette.surface)
                    .overlay(
                      RoundedRectangle(cornerRadius: NativeMetrics.badgeRadius)
                        .strokeBorder(NativePalette.border, lineWidth: 0.75)
                    )
                } else {
                  RoundedRectangle(cornerRadius: NativeMetrics.badgeRadius)
                    .fill(NativePalette.surface)
                    .overlay(
                      RoundedRectangle(cornerRadius: NativeMetrics.badgeRadius)
                        .strokeBorder(NativePalette.border, lineWidth: 0.75)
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
      .animation(reduceMotion ? NativeMotion.reducedFade : NativeMotion.tabIndicator, value: selection)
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
    var dialogTitle: String? = nil
    var preferSystemMenu: Bool = false
    let entries: () -> [NativeMenuEntry]
    @ViewBuilder let label: () -> LabelContent

    @State private var hovered = false
    @State private var isOpen = false
    @State private var anchorView: NSView?
    @State private var builtEntries: [NativeMenuEntry] = []

    var body: some View {
      let height = compact ? NativeMetrics.controlHeightSmall : NativeMetrics.controlHeight
      Button {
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
          .padding(.horizontal, iconOnly ? 0 : (borderlessAtRest ? 7 : (compact ? 8 : 10)))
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
      .sheet(isPresented: $isOpen) {
        NativeMenuSelectionDialog(
          fallbackTitle: dialogTitle ?? "选择",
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
        HStack(spacing: 10) {
          leading()

          VStack(alignment: .leading, spacing: 2) {
            Text(title)
              .font(.system(size: 14, weight: .semibold))
              .foregroundStyle(NativePalette.textPrimary)
              .lineLimit(1)
              .truncationMode(.tail)

            if let subtitle, !subtitle.isEmpty {
              Text(subtitle)
                .font(.system(size: 11.5))
                .foregroundStyle(NativePalette.textSecondary)
                .lineLimit(1)
                .truncationMode(.middle)
            }
          }
          .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)

          trailing()

          if let onClose {
            Button(action: onClose) {
              PhosphorIcon(.x, size: 13)
            }
            .buttonStyle(NativeIconButtonStyle())
            .keyboardShortcut(.cancelAction)
            .focusEffectDisabled()
          }
        }
        .padding(.horizontal, 18)
        .frame(height: (subtitle?.isEmpty == false) ? 56 : 48)
        .background(NativePalette.surface)

        if showDivider {
          Divider()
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
        Divider()
        HStack(spacing: 8) {
          leading()
          Spacer(minLength: 10)
          trailing()
        }
        .padding(.horizontal, 18)
        .frame(height: 50)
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

  struct NativeMenuSelectionDialog: View {
    let fallbackTitle: String
    let entries: [NativeMenuEntry]
    let onDismiss: () -> Void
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
        HStack(spacing: 10) {
          Text(resolvedTitle)
            .font(.system(size: 13.5, weight: .semibold))
            .foregroundStyle(NativePalette.textPrimary)
            .lineLimit(1)
          Spacer(minLength: 8)
          Button {
            onDismiss()
          } label: {
            PhosphorIcon(.x, size: 12.5)
          }
          .buttonStyle(NativeIconButtonStyle())
          .keyboardShortcut(.cancelAction)
          .focusEffectDisabled()
        }
        .padding(.horizontal, 16)
        .frame(height: 44)
        .background(NativePalette.surface)

        if actionCount >= 6 {
          NativeSearchField(placeholder: "搜索选项…", text: $searchQuery)
            .padding(.horizontal, 12)
            .padding(.bottom, 10)
            .background(NativePalette.surface)
        }

        Divider()

        ScrollView(.vertical) {
          VStack(spacing: 2) {
            if filteredEntries.isEmpty {
              Text("无匹配项")
                .font(.system(size: 12))
                .foregroundStyle(NativePalette.textTertiary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 22)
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
        Divider()
          .padding(.vertical, 4)
          .padding(.horizontal, 8)
      case .header(let title):
        Text(title)
          .font(.system(size: 11, weight: .medium))
          .foregroundStyle(NativePalette.textTertiary)
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(.horizontal, 10)
          .padding(.top, 6)
          .padding(.bottom, 2)
      case .action(let title, let checked, let destructive, let image, let systemImage, let enabled, let handler):
        let isHovered = hoveredIndex == rowIndex
        Button {
          onDismiss()
          handler()
        } label: {
          HStack(spacing: 9) {
            if let image {
              Image(nsImage: image)
                .renderingMode(.original)
                .frame(width: 16, height: 16)
            } else if let systemImage {
              Image(systemName: systemImage)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(destructive ? NativePalette.danger : NativePalette.textSecondary)
                .frame(width: 16, height: 16)
            }

            Text(title)
              .font(.system(size: 12.5, weight: checked ? .semibold : .regular))
              .foregroundStyle(
                destructive
                  ? NativePalette.danger
                  : (enabled ? NativePalette.textPrimary : NativePalette.textTertiary)
              )
              .lineLimit(1)
              .truncationMode(.middle)

            Spacer(minLength: 8)

            if checked {
              PhosphorIcon(.check, size: 13)
                .foregroundStyle(NativePalette.success)
            }
          }
          .padding(.horizontal, 10)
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
            Image(systemName: leadingIcon)
              .font(.system(size: 11.5, weight: .medium))
              .foregroundStyle(NativePalette.textSecondary)
          }
          Text(selectedTitle)
            .font(.system(size: 12.5, weight: .medium))
            .foregroundStyle(isDisabled ? NativePalette.textTertiary : NativePalette.textPrimary)
            .lineLimit(1)
            .truncationMode(.tail)
          Spacer(minLength: 6)
          PhosphorIcon(.caretDown, size: 10)
            .foregroundStyle(isDisabled ? NativePalette.textTertiary : NativePalette.textSecondary)
        }
        .padding(.horizontal, 10)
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
          fallbackTitle: dialogTitle ?? (placeholder.isEmpty ? "选择" : placeholder),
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

  struct NativePageScaffold<Trailing: View, Content: View>: View {
    let title: String
    let countText: String?
    let subtitle: String?
    @ViewBuilder let trailing: () -> Trailing
    @ViewBuilder let content: () -> Content

    init(
      title: String,
      countText: String? = nil,
      scopeBadge: String? = nil,
      scopeIsGlobal: Bool = false,
      subtitle: String? = nil,
      @ViewBuilder trailing: @escaping () -> Trailing = { EmptyView() },
      @ViewBuilder content: @escaping () -> Content
    ) {
      self.title = title
      self.countText = countText
      self.subtitle = subtitle
      self.trailing = trailing
      self.content = content
    }

    var body: some View {
      ZStack(alignment: .top) {
        NativePalette.canvas
          .ignoresSafeArea()

        ScrollView(.vertical) {
          VStack(alignment: .leading, spacing: 0) {
            if !title.isEmpty || subtitle != nil {
              HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                  HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(title)
                      .font(.system(size: 16, weight: .semibold))
                      .foregroundStyle(NativePalette.textPrimary)
                    if let countText, !countText.isEmpty {
                      Text(countText)
                        .font(.system(size: 12, weight: .regular).monospacedDigit())
                        .foregroundStyle(NativePalette.textTertiary)
                    }
                  }
                  if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                      .font(.caption)
                      .foregroundStyle(NativePalette.textSecondary)
                  }
                }
                Spacer(minLength: 8)
                trailing()
              }
              .frame(height: 54)
            } else {
              HStack(alignment: .center, spacing: 12) {
                trailing()
              }
              .padding(.top, 12)
              .padding(.bottom, 12)
            }

            VStack(alignment: .leading, spacing: NativeMetrics.sectionSpacing) {
              content()
            }
          }
          .padding(.horizontal, NativeMetrics.pagePadding)
          .padding(.bottom, NativeMetrics.pagePadding)
          .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        }
        .scrollContentBackground(.hidden)
        .clipped()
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
              .font(.system(size: 12, weight: .semibold))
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
            .font(.caption)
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
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(NativePalette.textPrimary)
          if let subtitle, !subtitle.isEmpty {
            Text(subtitle)
              .font(.caption)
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
        .font(.system(size: 10.5, weight: .medium))
        .foregroundStyle(color)
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(
          color.opacity(0.11),
          in: RoundedRectangle(cornerRadius: NativeMetrics.badgeRadius)
        )
    }
  }

  struct NativeStatusDot: View {
    let color: Color
    var size: CGFloat = 6

    var body: some View {
      Circle()
        .fill(color)
        .frame(width: size, height: size)
    }
  }

  struct NativeCalloutBanner: View {
    let icon: String
    let tone: Color
    let message: String
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
      HStack(alignment: .center, spacing: 10) {
        Image(systemName: icon)
          .foregroundStyle(tone)
          .font(.system(size: 13, weight: .semibold))
        Text(message)
          .font(.caption)
          .foregroundStyle(NativePalette.textPrimary)
          .fixedSize(horizontal: false, vertical: true)
        Spacer(minLength: 8)
        if let actionTitle, let action {
          Button(actionTitle, action: action)
            .buttonStyle(NativeSecondaryButtonStyle(compact: true))
        }
      }
      .padding(.horizontal, 12)
      .padding(.vertical, 9)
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
    let subtitle: String
    var valueColor: Color = NativePalette.textPrimary
    var isSelected: Bool = false
    var action: (() -> Void)? = nil
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
      Group {
        if let action {
          Button {
            NativeMotion.run(NativeMotion.tabIndicator, reduceMotion: reduceMotion, action)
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
      VStack(alignment: .leading, spacing: 3) {
        Text(title)
          .font(.system(size: 11, weight: .medium))
          .foregroundStyle(NativePalette.textSecondary)
          .lineLimit(1)
        Text(value)
          .font(.system(size: 18, weight: .semibold).monospacedDigit())
          .foregroundStyle(valueColor)
          .contentTransition(reduceMotion ? .identity : .numericText())
          .lineLimit(1)
          .minimumScaleFactor(0.8)
        Text(subtitle)
          .font(.system(size: 11))
          .foregroundStyle(NativePalette.textTertiary)
          .lineLimit(1)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.horizontal, 14)
      .padding(.vertical, 11)
      .background(
        isSelected
          ? NativePalette.surfaceSubtle.opacity(0.8)
          : ((interactive && hovered) ? NativePalette.surfaceSubtle.opacity(0.4) : Color.clear)
      )
      .contentShape(Rectangle())
      .animation(NativeMotion.hover, value: hovered)
      .animation(reduceMotion ? NativeMotion.reducedFade : NativeMotion.selection, value: isSelected)
    }
  }

  struct NativeEmptyState: View {
    let icon: String
    let title: String
    let subtitle: String
    var primaryTitle: String? = nil
    var primaryAction: (() -> Void)? = nil
    var secondaryTitle: String? = nil
    var secondaryIcon: String? = nil
    var secondaryAction: (() -> Void)? = nil

    var body: some View {
      VStack(spacing: 10) {
        Image(systemName: icon)
          .font(.system(size: 19, weight: .medium))
          .foregroundStyle(NativePalette.textTertiary)
          .frame(width: 38, height: 38)
          .background(
            NativePalette.surfaceSubtle,
            in: RoundedRectangle(cornerRadius: NativeMetrics.cardRadius)
          )

        VStack(spacing: 3) {
          Text(title)
            .font(.system(size: 13.5, weight: .semibold))
            .foregroundStyle(NativePalette.textPrimary)
          Text(subtitle)
            .font(.caption)
            .foregroundStyle(NativePalette.textSecondary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: 380)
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
                  Label(secondaryTitle, systemImage: secondaryIcon)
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
      .padding(.vertical, 26)
      .padding(.horizontal, 16)
    }
  }

  struct NativeEmptyCardRow: View {
    let text: String

    var body: some View {
      Text(text)
        .font(.system(size: 12.5))
        .foregroundStyle(NativePalette.textSecondary)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 22)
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
