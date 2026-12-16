#if os(macOS) && canImport(SwiftUI) && canImport(AppKit)
  import AppKit
  import SwiftUI

  // MARK: - Design System Palette (Aligned to Vercel Geist / Radix Neutral Spec)

  enum NativePalette {
    private static func dynamic(light: UInt32, dark: UInt32, lightAlpha: CGFloat = 1, darkAlpha: CGFloat = 1) -> Color {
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

    // 3-tier neutral surfaces (Geist / Radix Slate)
    static let canvas = dynamic(light: 0xF7F8FA, dark: 0x111214)
    static let surface = dynamic(light: 0xFFFFFF, dark: 0x181A1E)
    static let surfaceSubtle = dynamic(light: 0xF1F3F6, dark: 0x1F2228)
    static let surfaceHover = dynamic(light: 0xECEFF3, dark: 0x262931)

    // Hairline borders
    static let border = dynamic(light: 0x0F172A, dark: 0xFFFFFF, lightAlpha: 0.09, darkAlpha: 0.09)
    static let borderStrong = dynamic(light: 0x0F172A, dark: 0xFFFFFF, lightAlpha: 0.16, darkAlpha: 0.16)

    // Typography inks
    static let textPrimary = dynamic(light: 0x111827, dark: 0xF3F4F6)
    static let textSecondary = dynamic(light: 0x64748B, dark: 0x9CA3AF)
    static let textTertiary = dynamic(light: 0x94A3B8, dark: 0x6B7280)

    // Primary CTA ink (Geist high-contrast monochrome)
    static let primaryBg = dynamic(light: 0x18181B, dark: 0xF4F4F5)
    static let primaryFg = dynamic(light: 0xFFFFFF, dark: 0x111214)

    // Single refined accent (Indigo)
    static let accent = dynamic(light: 0x4F46E5, dark: 0x818CF8)

    // Desaturated semantic colors (Radix Emerald / Amber / Rose)
    static let success = dynamic(light: 0x15803D, dark: 0x34D399)
    static let warning = dynamic(light: 0xB45309, dark: 0xFBBF24)
    static let danger = dynamic(light: 0xDC2626, dark: 0xF87171)
  }

  enum NativeMetrics {
    static let pagePadding: CGFloat = 22
    static let pageMaxWidth: CGFloat = 760
    static let sectionSpacing: CGFloat = 18
    static let cardRadius: CGFloat = 10
    static let controlRadius: CGFloat = 7
    static let controlHeight: CGFloat = 28
    static let rowPadH: CGFloat = 14
    static let rowPadV: CGFloat = 11
    static let controlWidth: CGFloat = 244
    static let controlWidthSmall: CGFloat = 144
  }

  // MARK: - Minimalist Monochrome Sidebar Icon & Restrained Agent Badges

  enum NativeSidebarIconEffect: Equatable {
    case none
    case pulse
    case variableColor
  }

  struct NativeSidebarIcon: View {
    let systemName: String
    var isSelected: Bool = false
    var tint: Color? = nil
    var effect: NativeSidebarIconEffect = .none
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var bounceTrigger = 0

    var body: some View {
      Image(systemName: systemName)
        .font(.system(size: 13.5, weight: isSelected ? .semibold : .medium))
        .symbolRenderingMode(.hierarchical)
        .foregroundStyle(tint ?? (isSelected ? NativePalette.textPrimary : NativePalette.textSecondary))
        .frame(width: 18, height: 18)
        .symbolEffect(.bounce.up.byLayer, options: .speed(1.2), value: bounceTrigger)
        .symbolEffect(
          .pulse.byLayer,
          options: .repeating.speed(0.45),
          isActive: !reduceMotion && effect == .pulse
        )
        .symbolEffect(
          .variableColor.iterative.dimInactiveLayers,
          options: .repeating.speed(0.6),
          isActive: !reduceMotion && effect == .variableColor
        )
        .onChange(of: isSelected) { _, selected in
          if selected && !reduceMotion {
            bounceTrigger &+= 1
          }
        }
    }
  }

  struct NativeSidebarSectionHeader: View {
    let title: String
    var topPadding: CGFloat = 18

    var body: some View {
      Text(title)
        .font(.caption2.weight(.semibold))
        .tracking(0.3)
        .foregroundStyle(NativePalette.textTertiary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.top, topPadding)
        .padding(.bottom, 5)
    }
  }

  struct NativeSidebarRow<Trailing: View>: View {
    let title: String
    let systemName: String
    let isSelected: Bool
    let iconTint: Color?
    let iconEffect: NativeSidebarIconEffect
    let action: () -> Void
    @ViewBuilder let trailing: () -> Trailing
    @State private var hovered = false

    init(
      title: String,
      systemName: String,
      isSelected: Bool,
      iconTint: Color? = nil,
      iconEffect: NativeSidebarIconEffect = .none,
      action: @escaping () -> Void,
      @ViewBuilder trailing: @escaping () -> Trailing = { EmptyView() }
    ) {
      self.title = title
      self.systemName = systemName
      self.isSelected = isSelected
      self.iconTint = iconTint
      self.iconEffect = iconEffect
      self.action = action
      self.trailing = trailing
    }

    var body: some View {
      Button(action: action) {
        HStack(spacing: 9) {
          NativeSidebarIcon(
            systemName: systemName,
            isSelected: isSelected,
            tint: iconTint,
            effect: iconEffect
          )
          Text(title)
            .font(.callout.weight(isSelected ? .medium : .regular))
            .foregroundStyle(isSelected ? NativePalette.textPrimary : NativePalette.textSecondary)
            .lineLimit(1)
            .layoutPriority(1)
          Spacer(minLength: 0)
          trailing()
        }
        .padding(.horizontal, 10)
        .frame(height: 32)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
          RoundedRectangle(cornerRadius: NativeMetrics.controlRadius, style: .continuous)
            .fill(
              isSelected
                ? NativePalette.surface
                : (hovered ? NativePalette.textPrimary.opacity(0.05) : Color.clear)
            )
        )
        .overlay(
          RoundedRectangle(cornerRadius: NativeMetrics.controlRadius, style: .continuous)
            .strokeBorder(isSelected ? NativePalette.border : Color.clear, lineWidth: 0.75)
        )
        .shadow(color: isSelected ? .black.opacity(0.05) : .clear, radius: 1, y: 0.5)
        .contentShape(RoundedRectangle(cornerRadius: NativeMetrics.controlRadius, style: .continuous))
      }
      .buttonStyle(.plain)
      .focusEffectDisabled()
      .onHover { hovered = $0 }
    }
  }

  enum AgentBrandIcon {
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

    /// Renders a crisp, retina-sharp vector brand mark for each known coding agent.
    @MainActor
    static func nsImage(for agentId: String, size: CGFloat = 15, color: NSColor? = nil) -> NSImage {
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
          // Anthropic / Claude 8-ray starburst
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
          // OpenAI / Codex 6-lobe geometric knot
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
          // GitHub Copilot visor/goggles mark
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
          // Antigravity delta-wing mark
          ctx.setLineWidth(1.45)
          let wing = CGMutablePath()
          wing.move(to: CGPoint(x: 8.0, y: 2.0))
          wing.addLine(to: CGPoint(x: 13.1, y: 13.4))
          wing.addLine(to: CGPoint(x: 8.0, y: 10.5))
          wing.addLine(to: CGPoint(x: 2.9, y: 13.4))
          wing.closeSubpath()
          ctx.addPath(wing)
          ctx.strokePath()

        default:
          // Generic coding agent terminal box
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
      return image
    }
  }

  struct AgentBrandBadge: View {
    let agentId: String
    var size: CGFloat = 18

    private var descriptor: KnownAgentDescriptor {
      KnownAgentDescriptor.descriptor(for: agentId)
    }

    var body: some View {
      ZStack {
        RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
          .fill(descriptor.tint.opacity(0.12))
          .frame(width: size, height: size)
        Image(nsImage: AgentBrandIcon.nsImage(for: agentId, size: size * 0.72))
          .renderingMode(.original)
          .frame(width: size * 0.72, height: size * 0.72)
      }
    }
  }

  // MARK: - Unified Button Styles (Geist / Radix Monochrome + Semantic)

  struct NativePrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
      configuration.label
        .font(.callout.weight(.medium))
        .foregroundStyle(NativePalette.primaryFg)
        .padding(.horizontal, 12)
        .frame(height: NativeMetrics.controlHeight)
        .background(
          RoundedRectangle(cornerRadius: NativeMetrics.controlRadius, style: .continuous)
            .fill(NativePalette.primaryBg.opacity(configuration.isPressed ? 0.82 : 1.0))
        )
        .opacity(isEnabled ? 1.0 : 0.42)
        .scaleEffect(configuration.isPressed ? 0.985 : 1.0)
        .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
    }
  }

  struct NativeSecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
      BodyView(configuration: configuration)
    }

    private struct BodyView: View {
      let configuration: Configuration
      @Environment(\.isEnabled) private var isEnabled
      @State private var hovered = false

      var body: some View {
        configuration.label
          .font(.callout.weight(.medium))
          .foregroundStyle(NativePalette.textPrimary)
          .padding(.horizontal, 11)
          .frame(height: NativeMetrics.controlHeight)
          .background(
            RoundedRectangle(cornerRadius: NativeMetrics.controlRadius, style: .continuous)
              .fill(
                configuration.isPressed
                  ? NativePalette.surfaceHover
                  : (hovered ? NativePalette.surfaceSubtle : NativePalette.surface)
              )
          )
          .overlay(
            RoundedRectangle(cornerRadius: NativeMetrics.controlRadius, style: .continuous)
              .strokeBorder(hovered ? NativePalette.borderStrong : NativePalette.border, lineWidth: 1)
          )
          .opacity(isEnabled ? 1.0 : 0.42)
          .scaleEffect(configuration.isPressed ? 0.985 : 1.0)
          .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
          .onHover { hovered = $0 }
      }
    }
  }

  struct NativeDestructiveButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
      BodyView(configuration: configuration)
    }

    private struct BodyView: View {
      let configuration: Configuration
      @Environment(\.isEnabled) private var isEnabled
      @State private var hovered = false

      var body: some View {
        configuration.label
          .font(.callout.weight(.medium))
          .foregroundStyle(NativePalette.danger)
          .padding(.horizontal, 11)
          .frame(height: NativeMetrics.controlHeight)
          .background(
            RoundedRectangle(cornerRadius: NativeMetrics.controlRadius, style: .continuous)
              .fill(NativePalette.danger.opacity(configuration.isPressed ? 0.16 : (hovered ? 0.11 : 0.06)))
          )
          .overlay(
            RoundedRectangle(cornerRadius: NativeMetrics.controlRadius, style: .continuous)
              .strokeBorder(NativePalette.danger.opacity(0.22), lineWidth: 1)
          )
          .opacity(isEnabled ? 1.0 : 0.42)
          .scaleEffect(configuration.isPressed ? 0.985 : 1.0)
          .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
          .onHover { hovered = $0 }
      }
    }
  }

  struct NativeIconButtonStyle: ButtonStyle {
    var isActive: Bool = false

    func makeBody(configuration: Configuration) -> some View {
      BodyView(configuration: configuration, isActive: isActive)
    }

    private struct BodyView: View {
      let configuration: Configuration
      let isActive: Bool
      @Environment(\.isEnabled) private var isEnabled
      @State private var hovered = false

      var body: some View {
        configuration.label
          .font(.system(size: 13, weight: .medium))
          .symbolRenderingMode(.hierarchical)
          .foregroundStyle(isActive ? NativePalette.textPrimary : NativePalette.textSecondary)
          .frame(width: NativeMetrics.controlHeight, height: NativeMetrics.controlHeight)
          .background(
            RoundedRectangle(cornerRadius: NativeMetrics.controlRadius, style: .continuous)
              .fill(
                isActive
                  ? NativePalette.surfaceHover
                  : (configuration.isPressed
                    ? NativePalette.surfaceHover
                    : (hovered ? NativePalette.surfaceSubtle : Color.clear))
              )
          )
          .opacity(isEnabled ? 1.0 : 0.42)
          .scaleEffect(configuration.isPressed ? 0.96 : 1.0)
          .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
          .onHover { hovered = $0 }
      }
    }
  }

  struct NativeFilterChip: View {
    let title: String
    let isSelected: Bool
    var monospaced: Bool = false
    let action: () -> Void

    var body: some View {
      Button(action: action) {
        Text(title)
          .font(monospaced ? .caption.monospaced().weight(.medium) : .caption.weight(.medium))
          .padding(.horizontal, 10)
          .frame(height: 26)
          .background(
            RoundedRectangle(cornerRadius: 6.5, style: .continuous)
              .fill(isSelected ? NativePalette.primaryBg : NativePalette.surface)
          )
          .overlay(
            RoundedRectangle(cornerRadius: 6.5, style: .continuous)
              .strokeBorder(
                isSelected ? NativePalette.primaryBg : NativePalette.border,
                lineWidth: 1
              )
          )
          .foregroundStyle(isSelected ? NativePalette.primaryFg : NativePalette.textSecondary)
      }
      .buttonStyle(.plain)
    }
  }

  /// Geist/Radix-styled segmented control matching NativeMetrics.controlHeight (28pt).
  struct NativeSegmentedControl<Selection: Hashable>: View {
    struct Option: Identifiable {
      let value: Selection
      let title: String
      var id: Selection { value }
    }

    @Binding var selection: Selection
    let options: [Option]

    var body: some View {
      HStack(spacing: 2) {
        ForEach(options) { opt in
          let active = selection == opt.value
          Button {
            withAnimation(.easeOut(duration: 0.14)) {
              selection = opt.value
            }
          } label: {
            Text(opt.title)
              .font(.system(size: 12, weight: active ? .semibold : .medium))
              .foregroundStyle(active ? NativePalette.textPrimary : NativePalette.textSecondary)
              .lineLimit(1)
              .fixedSize(horizontal: true, vertical: false)
              .padding(.horizontal, 9)
              .frame(height: NativeMetrics.controlHeight - 4)
              .background(
                RoundedRectangle(cornerRadius: NativeMetrics.controlRadius - 1.5, style: .continuous)
                  .fill(active ? NativePalette.surface : Color.clear)
              )
              .overlay(
                RoundedRectangle(cornerRadius: NativeMetrics.controlRadius - 1.5, style: .continuous)
                  .strokeBorder(active ? NativePalette.border : Color.clear, lineWidth: 0.75)
              )
              .shadow(color: active ? .black.opacity(0.05) : .clear, radius: 1, y: 0.5)
              .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .focusEffectDisabled()
        }
      }
      .padding(2)
      .frame(height: NativeMetrics.controlHeight)
      .background(
        NativePalette.surfaceSubtle,
        in: RoundedRectangle(cornerRadius: NativeMetrics.controlRadius, style: .continuous)
      )
      .overlay(
        RoundedRectangle(cornerRadius: NativeMetrics.controlRadius, style: .continuous)
          .strokeBorder(NativePalette.border, lineWidth: 1)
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
    let handler: @MainActor (Int) -> Void

    init(handler: @escaping @MainActor (Int) -> Void) {
      self.handler = handler
    }

    @objc func didSelectItem(_ sender: NSMenuItem) {
      handler(sender.tag)
    }
  }

  /// Geist/Radix-styled dropdown menu matching NativeSecondaryButtonStyle (28pt height).
  /// Uses a custom SwiftUI trigger paired with native AppKit NSMenu so macOS never strips
  /// custom borders, fills, or chevrons from the button label.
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
    var isDisabled: Bool = false

    @State private var hovered = false
    @State private var isOpen = false
    @State private var anchorView: NSView?

    private var selectedTitle: String {
      options.first(where: { $0.value == selection })?.title ?? placeholder
    }

    var body: some View {
      Button {
        presentMenu()
      } label: {
        HStack(spacing: 6) {
          if let leadingIcon {
            Image(systemName: leadingIcon)
              .font(.system(size: 11.5, weight: .medium))
              .foregroundStyle(NativePalette.textSecondary)
          }
          Text(selectedTitle)
            .font(.callout.weight(.medium))
            .foregroundStyle(isDisabled ? NativePalette.textTertiary : NativePalette.textPrimary)
            .lineLimit(1)
            .truncationMode(.tail)
          Spacer(minLength: 6)
          Image(systemName: "chevron.up.chevron.down")
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(isDisabled ? NativePalette.textTertiary : NativePalette.textSecondary)
        }
        .padding(.horizontal, 10)
        .frame(height: NativeMetrics.controlHeight)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
          RoundedRectangle(cornerRadius: NativeMetrics.controlRadius, style: .continuous)
            .fill(
              isOpen
                ? NativePalette.surfaceHover
                : (hovered && !isDisabled ? NativePalette.surfaceSubtle : NativePalette.surface)
            )
        )
        .overlay(
          RoundedRectangle(cornerRadius: NativeMetrics.controlRadius, style: .continuous)
            .strokeBorder(
              (isOpen || (hovered && !isDisabled)) ? NativePalette.borderStrong : NativePalette.border,
              lineWidth: 1
            )
        )
        .shadow(color: .black.opacity(0.04), radius: 1, y: 0.5)
        .contentShape(RoundedRectangle(cornerRadius: NativeMetrics.controlRadius, style: .continuous))
      }
      .buttonStyle(.plain)
      .focusEffectDisabled()
      .background(NativeDropdownAnchor(anchorView: $anchorView))
      .disabled(isDisabled)
      .opacity(isDisabled ? 0.5 : 1.0)
      .onHover { hovered = $0 }
    }

    @MainActor
    private func presentMenu() {
      guard !isDisabled, let anchorView, !options.isEmpty else { return }
      let menu = NSMenu()
      menu.autoenablesItems = false
      menu.minimumWidth = max(anchorView.bounds.width, 120)

      let trampoline = NativeMenuActionTrampoline { idx in
        guard options.indices.contains(idx) else { return }
        selection = options[idx].value
      }

      for (idx, opt) in options.enumerated() {
        let item = NSMenuItem(
          title: opt.title,
          action: #selector(NativeMenuActionTrampoline.didSelectItem(_:)),
          keyEquivalent: ""
        )
        item.target = trampoline
        item.tag = idx
        item.state = (opt.value == selection) ? .on : .off
        menu.addItem(item)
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

  // MARK: - Unified Layout Primitives

  struct NativePageScaffold<Trailing: View, Content: View>: View {
    let title: String
    let scopeBadge: String?
    let scopeIsGlobal: Bool
    let subtitle: String?
    @ViewBuilder let trailing: () -> Trailing
    @ViewBuilder let content: () -> Content

    init(
      title: String,
      scopeBadge: String? = nil,
      scopeIsGlobal: Bool = false,
      subtitle: String? = nil,
      @ViewBuilder trailing: @escaping () -> Trailing = { EmptyView() },
      @ViewBuilder content: @escaping () -> Content
    ) {
      self.title = title
      self.scopeBadge = scopeBadge
      self.scopeIsGlobal = scopeIsGlobal
      self.subtitle = subtitle
      self.trailing = trailing
      self.content = content
    }

    var body: some View {
      ZStack(alignment: .top) {
        NativePalette.canvas
          .ignoresSafeArea()

        ScrollView(.vertical) {
          VStack(alignment: .leading, spacing: NativeMetrics.sectionSpacing) {
            HStack(alignment: subtitle == nil ? .center : .top, spacing: 12) {
              VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                  Text(title)
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(NativePalette.textPrimary)
                  if let scopeBadge, !scopeBadge.isEmpty {
                    NativeBadge(
                      text: scopeBadge,
                      color: scopeIsGlobal ? NativePalette.accent : NativePalette.textSecondary
                    )
                  }
                }
                if let subtitle, !subtitle.isEmpty {
                  Text(subtitle)
                    .font(.callout)
                    .foregroundStyle(NativePalette.textSecondary)
                }
              }
              Spacer(minLength: 8)
              trailing()
            }

            content()
          }
          .padding(NativeMetrics.pagePadding)
          .frame(minWidth: 0, maxWidth: NativeMetrics.pageMaxWidth, alignment: .leading)
          .frame(maxWidth: .infinity, alignment: .top)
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
      VStack(alignment: .leading, spacing: 7) {
        if let title {
          HStack {
            Text(title)
              .font(.caption.weight(.semibold))
              .foregroundStyle(NativePalette.textSecondary)
            Spacer()
            headerTrailing()
          }
          .padding(.horizontal, 2)
        }

        VStack(spacing: 0) {
          content()
        }
        .background(
          NativePalette.surface,
          in: RoundedRectangle(cornerRadius: NativeMetrics.cardRadius, style: .continuous)
        )
        .overlay(
          RoundedRectangle(cornerRadius: NativeMetrics.cardRadius, style: .continuous)
            .strokeBorder(NativePalette.border, lineWidth: 1)
        )

        if let footer, !footer.isEmpty {
          Text(footer)
            .font(.caption)
            .foregroundStyle(NativePalette.textSecondary)
            .padding(.horizontal, 2)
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
            .font(.body.weight(.medium))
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
        .font(.caption2.weight(.semibold))
        .foregroundStyle(color)
        .padding(.horizontal, 7)
        .padding(.vertical, 2)
        .background(color.opacity(0.11), in: Capsule())
    }
  }

  struct NativeEmptyCardRow: View {
    let text: String

    var body: some View {
      Text(text)
        .font(.callout)
        .foregroundStyle(NativePalette.textSecondary)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 26)
    }
  }
#endif
