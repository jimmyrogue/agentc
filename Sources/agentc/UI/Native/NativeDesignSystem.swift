#if os(macOS) && canImport(SwiftUI) && canImport(AppKit)
  import SwiftUI

  enum NativeMetrics {
    static let pagePadding: CGFloat = 22
    static let pageMaxWidth: CGFloat = 760
    static let sectionSpacing: CGFloat = 18
    static let cardRadius: CGFloat = 10
    static let rowPadH: CGFloat = 14
    static let rowPadV: CGFloat = 11
    static let controlWidth: CGFloat = 240
    static let controlWidthSmall: CGFloat = 140
  }

  /// Consistent scrollable page container used by every route so switching
  /// between sidebar destinations never shifts header coordinates or margins.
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

  /// Consistent titled card section used across Workspaces, Monitor, and Settings.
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

  /// Standard aligned two-column setting row (left title + subtitle, right control).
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
