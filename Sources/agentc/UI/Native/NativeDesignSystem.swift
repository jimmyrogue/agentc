#if os(macOS) && canImport(SwiftUI) && canImport(AppKit)
  import SwiftUI

  // MARK: - Design Tokens (Apple HIG macOS Unified Spec)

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

  // MARK: - Unified Icon System (Apple Settings Squircle + Brand Marks)

  struct NativeSidebarIcon: View {
    let systemName: String
    let color: Color

    var body: some View {
      ZStack {
        RoundedRectangle(cornerRadius: 5.5, style: .continuous)
          .fill(
            LinearGradient(
              colors: [color.opacity(0.92), color],
              startPoint: .top,
              endPoint: .bottom
            )
          )
          .frame(width: 20, height: 20)
        Image(systemName: systemName)
          .font(.system(size: 10.5, weight: .semibold))
          .symbolRenderingMode(.hierarchical)
          .foregroundStyle(.white)
      }
      .shadow(color: color.opacity(0.22), radius: 2, y: 1)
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
          .fill(descriptor.tint.opacity(0.14))
          .frame(width: size, height: size)
        Image(systemName: brandSymbol)
          .font(.system(size: size * 0.56, weight: .semibold))
          .symbolRenderingMode(.hierarchical)
          .foregroundStyle(descriptor.tint)
      }
    }

    private var brandSymbol: String {
      switch agentId {
      case "claude": return "sun.max.fill"
      case "codex": return "apple.terminal.fill"
      case "copilot": return "sparkles"
      case "agy": return "paperplane.fill"
      default: return "cpu.fill"
      }
    }
  }

  // MARK: - Unified Button Styles (4 Strict Variants)

  struct NativePrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
      configuration.label
        .font(.callout.weight(.medium))
        .foregroundStyle(.white)
        .padding(.horizontal, 12)
        .frame(height: NativeMetrics.controlHeight)
        .background(
          RoundedRectangle(cornerRadius: NativeMetrics.controlRadius, style: .continuous)
            .fill(Color.accentColor.opacity(configuration.isPressed ? 0.84 : 1.0))
        )
        .overlay(
          RoundedRectangle(cornerRadius: NativeMetrics.controlRadius, style: .continuous)
            .strokeBorder(.white.opacity(0.16), lineWidth: 0.5)
        )
        .opacity(isEnabled ? 1.0 : 0.45)
        .scaleEffect(configuration.isPressed ? 0.985 : 1.0)
        .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
    }
  }

  struct NativeSecondaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
      configuration.label
        .font(.callout.weight(.medium))
        .foregroundStyle(.primary)
        .padding(.horizontal, 11)
        .frame(height: NativeMetrics.controlHeight)
        .background(
          RoundedRectangle(cornerRadius: NativeMetrics.controlRadius, style: .continuous)
            .fill(
              configuration.isPressed
                ? Color(nsColor: .selectedControlColor).opacity(0.28)
                : (hovered ? Color(nsColor: .controlBackgroundColor).opacity(0.95) : Color(nsColor: .controlBackgroundColor))
            )
        )
        .overlay(
          RoundedRectangle(cornerRadius: NativeMetrics.controlRadius, style: .continuous)
            .strokeBorder(Color(nsColor: .separatorColor).opacity(hovered ? 0.95 : 0.72), lineWidth: 0.75)
        )
        .shadow(color: .black.opacity(0.04), radius: 1, y: 0.5)
        .opacity(isEnabled ? 1.0 : 0.45)
        .scaleEffect(configuration.isPressed ? 0.985 : 1.0)
        .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
        .onHover { hovered = $0 }
    }
  }

  struct NativeDestructiveButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
      configuration.label
        .font(.callout.weight(.medium))
        .foregroundStyle(.red)
        .padding(.horizontal, 11)
        .frame(height: NativeMetrics.controlHeight)
        .background(
          RoundedRectangle(cornerRadius: NativeMetrics.controlRadius, style: .continuous)
            .fill(Color.red.opacity(configuration.isPressed ? 0.18 : (hovered ? 0.13 : 0.08)))
        )
        .overlay(
          RoundedRectangle(cornerRadius: NativeMetrics.controlRadius, style: .continuous)
            .strokeBorder(Color.red.opacity(0.24), lineWidth: 0.75)
        )
        .opacity(isEnabled ? 1.0 : 0.45)
        .scaleEffect(configuration.isPressed ? 0.985 : 1.0)
        .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
        .onHover { hovered = $0 }
    }
  }

  struct NativeIconButtonStyle: ButtonStyle {
    var isActive: Bool = false
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
      configuration.label
        .font(.system(size: 12.5, weight: .medium))
        .symbolRenderingMode(.hierarchical)
        .foregroundStyle(isActive ? Color.accentColor : Color.secondary)
        .frame(width: NativeMetrics.controlHeight, height: NativeMetrics.controlHeight)
        .background(
          RoundedRectangle(cornerRadius: NativeMetrics.controlRadius, style: .continuous)
            .fill(
              isActive
                ? Color.accentColor.opacity(0.14)
                : (configuration.isPressed
                  ? Color.primary.opacity(0.10)
                  : (hovered ? Color.primary.opacity(0.06) : Color.clear))
            )
        )
        .opacity(isEnabled ? 1.0 : 0.45)
        .scaleEffect(configuration.isPressed ? 0.96 : 1.0)
        .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
        .onHover { hovered = $0 }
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
          .frame(height: 25)
          .background(
            RoundedRectangle(cornerRadius: 6.5, style: .continuous)
              .fill(isSelected ? Color.accentColor : Color(nsColor: .controlBackgroundColor))
          )
          .overlay(
            RoundedRectangle(cornerRadius: 6.5, style: .continuous)
              .strokeBorder(
                isSelected ? Color.accentColor : Color(nsColor: .separatorColor).opacity(0.7),
                lineWidth: 0.75
              )
          )
          .foregroundStyle(isSelected ? Color.white : Color.primary)
      }
      .buttonStyle(.plain)
    }
  }

  // MARK: - Unified Layout Primitives

  struct NativePageScaffold<Trailing: View, Content: View>: View {
    let title: String
    let scopeBadge: String?
    let scopeIsGlobal: Bool
    let subtitle: String
    @ViewBuilder let trailing: () -> Trailing
    @ViewBuilder let content: () -> Content

    init(
      title: String,
      scopeBadge: String? = nil,
      scopeIsGlobal: Bool = false,
      subtitle: String,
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
      ScrollView {
        VStack(alignment: .leading, spacing: NativeMetrics.sectionSpacing) {
          HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
              HStack(spacing: 8) {
                Text(title)
                  .font(.title2.weight(.semibold))
                if let scopeBadge, !scopeBadge.isEmpty {
                  NativeBadge(
                    text: scopeBadge,
                    color: scopeIsGlobal ? .accentColor : .secondary
                  )
                }
              }
              Text(subtitle)
                .font(.callout)
                .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            trailing()
          }

          content()
        }
        .padding(NativeMetrics.pagePadding)
        .frame(maxWidth: NativeMetrics.pageMaxWidth, alignment: .leading)
        .frame(maxWidth: .infinity, alignment: .top)
      }
      .background(Color(nsColor: .windowBackgroundColor))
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
              .font(.subheadline.weight(.semibold))
              .foregroundStyle(.secondary)
            Spacer()
            headerTrailing()
          }
          .padding(.horizontal, 2)
        }

        VStack(spacing: 0) {
          content()
        }
        .background(
          Color(nsColor: .controlBackgroundColor),
          in: RoundedRectangle(cornerRadius: NativeMetrics.cardRadius, style: .continuous)
        )
        .overlay(
          RoundedRectangle(cornerRadius: NativeMetrics.cardRadius, style: .continuous)
            .strokeBorder(Color(nsColor: .separatorColor).opacity(0.65), lineWidth: 0.75)
        )

        if let footer, !footer.isEmpty {
          Text(footer)
            .font(.caption)
            .foregroundStyle(.secondary)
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
          if let subtitle, !subtitle.isEmpty {
            Text(subtitle)
              .font(.caption)
              .foregroundStyle(.secondary)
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
        .background(color.opacity(0.13), in: Capsule())
    }
  }

  struct NativeEmptyCardRow: View {
    let text: String

    var body: some View {
      Text(text)
        .font(.callout)
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 26)
    }
  }
#endif
