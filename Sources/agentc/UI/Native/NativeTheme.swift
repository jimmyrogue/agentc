#if os(macOS) && canImport(SwiftUI) && canImport(AppKit)
  import AppKit
  import Foundation
  import SwiftUI
  import Synchronization

  enum NativeAppearanceMode: String, CaseIterable, Identifiable, Sendable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var preferredColorScheme: ColorScheme? {
      switch self {
      case .system: return nil
      case .light: return .light
      case .dark: return .dark
      }
    }

    @MainActor
    var nsAppearance: NSAppearance? {
      switch self {
      case .system: return nil
      case .light: return NSAppearance(named: .aqua)
      case .dark: return NSAppearance(named: .darkAqua)
      }
    }
  }

  /// Complete semantic palette for one appearance (light or dark), lifted from Rex's
  /// curated theme system (`SuperDesignTokens/themes.json`) with WCAG AA >= 4.5:1 floors.
  struct NativeThemeSpec: Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    let isDark: Bool
    let sidebar: UInt32
    let canvas: UInt32
    let surface: UInt32
    let surfaceSubtle: UInt32
    let surfaceHover: UInt32
    let surfaceCode: UInt32
    let sidebarSelection: UInt32
    let inkTint: UInt32
    let textPrimary: UInt32
    let textSecondary: UInt32
    let textTertiary: UInt32
    let iconMuted: UInt32
    let accent: UInt32
    let accentSolid: UInt32
    let accentSolidHover: UInt32
    let success: UInt32
    let warning: UInt32
    let danger: UInt32
    let info: UInt32

    static let defaultDarkID = "static-noir"
    static let defaultLightID = "porcelain-morning"

    static let darkThemes: [NativeThemeSpec] = [
      NativeThemeSpec(
        id: "static-noir", name: "Static Noir", isDark: true,
        sidebar: 0x080808, canvas: 0x0A0A0A, surface: 0x101010, surfaceSubtle: 0x191919,
        surfaceHover: 0x232323, surfaceCode: 0x070707, sidebarSelection: 0x191919,
        inkTint: 0xEDEDED, textPrimary: 0xEDEDED, textSecondary: 0x8C8C8C,
        textTertiary: 0x828282, iconMuted: 0x696969, accent: 0xFF3B30,
        accentSolid: 0xDA3229, accentSolidHover: 0xBF2C24, success: 0xB7E2A3,
        warning: 0xF2D47C, danger: 0xFF6E64, info: 0x93E1E2
      ),
      NativeThemeSpec(
        id: "merino-dark", name: "Merino Dark", isDark: true,
        sidebar: 0x0A0C0F, canvas: 0x0C0E11, surface: 0x131519, surfaceSubtle: 0x1E2023,
        surfaceHover: 0x282A2D, surfaceCode: 0x090B0E, sidebarSelection: 0x1E2023,
        inkTint: 0xE6EDF3, textPrimary: 0xE6EDF3, textSecondary: 0x8D9296,
        textTertiary: 0x85888C, iconMuted: 0x6B6E73, accent: 0x3A88F7,
        accentSolid: 0x2971D9, accentSolidHover: 0x2463BE, success: 0x56D364,
        warning: 0xE3B341, danger: 0xFFA198, info: 0x56D4DD
      ),
      NativeThemeSpec(
        id: "silver-point-dark", name: "Silver Point Dark", isDark: true,
        sidebar: 0x111111, canvas: 0x131313, surface: 0x1A1A1A, surfaceSubtle: 0x232323,
        surfaceHover: 0x2D2D2D, surfaceCode: 0x101010, sidebarSelection: 0x232323,
        inkTint: 0xB4B4B4, textPrimary: 0xB4B4B4, textSecondary: 0x949494,
        textTertiary: 0x8B8B8B, iconMuted: 0x717171, accent: 0xF4F4F4,
        accentSolid: 0x747474, accentSolidHover: 0x666666, success: 0x5CD69B,
        warning: 0xECBC5B, danger: 0xE56B6F, info: 0x75B8DE
      ),
      NativeThemeSpec(
        id: "cobalt-foundry", name: "Cobalt Foundry", isDark: true,
        sidebar: 0x0E131A, canvas: 0x10151C, surface: 0x171C22, surfaceSubtle: 0x20252C,
        surfaceHover: 0x2A2F36, surfaceCode: 0x0D1219, sidebarSelection: 0x20252C,
        inkTint: 0xC2CEDB, textPrimary: 0xC2CEDB, textSecondary: 0x8E97A1,
        textTertiary: 0x868D95, iconMuted: 0x6A737D, accent: 0x4FA8FF,
        accentSolid: 0x3877B5, accentSolidHover: 0x31689F, success: 0x9CC983,
        warning: 0xE5C07E, danger: 0xEF8F8F, info: 0x78CBDA
      ),
      NativeThemeSpec(
        id: "midnight-tundra", name: "Midnight Tundra", isDark: true,
        sidebar: 0x0C1219, canvas: 0x0E141B, surface: 0x151B21, surfaceSubtle: 0x1E242B,
        surfaceHover: 0x282E35, surfaceCode: 0x0B1118, sidebarSelection: 0x1E242B,
        inkTint: 0xC9D4DE, textPrimary: 0xC9D4DE, textSecondary: 0x8D969E,
        textTertiary: 0x858C93, iconMuted: 0x69727B, accent: 0x8FB8D8,
        accentSolid: 0x5C778C, accentSolidHover: 0x50687B, success: 0x99CFA3,
        warning: 0xE8C88F, danger: 0xE88A95, info: 0x8CCED0
      ),
      NativeThemeSpec(
        id: "ink-meridian", name: "Ink Meridian", isDark: true,
        sidebar: 0x0E1421, canvas: 0x101623, surface: 0x171D29, surfaceSubtle: 0x202734,
        surfaceHover: 0x2A313E, surfaceCode: 0x0D1320, sidebarSelection: 0x202734,
        inkTint: 0xCCD6EA, textPrimary: 0xCCD6EA, textSecondary: 0x9098A9,
        textTertiary: 0x888F9C, iconMuted: 0x6C7485, accent: 0x83A8F2,
        accentSolid: 0x5A74A6, accentSolidHover: 0x4F6692, success: 0x98D4A7,
        warning: 0xE9C78C, danger: 0xEC8B97, info: 0x87CEE2
      ),
      NativeThemeSpec(
        id: "basalt-shore", name: "Basalt Shore", isDark: true,
        sidebar: 0x121618, canvas: 0x14181A, surface: 0x1B1F21, surfaceSubtle: 0x25282A,
        surfaceHover: 0x2F3234, surfaceCode: 0x111517, sidebarSelection: 0x25282A,
        inkTint: 0xC8D3D3, textPrimary: 0xC8D3D3, textSecondary: 0x929B9B,
        textTertiary: 0x8A9091, iconMuted: 0x6E7677, accent: 0x7FD8C4,
        accentSolid: 0x4A7D72, accentSolidHover: 0x416E64, success: 0x97D5B7,
        warning: 0xE3C78E, danger: 0xEA948D, info: 0x86D9CC
      ),
      NativeThemeSpec(
        id: "charcoal-atelier", name: "Charcoal Atelier", isDark: true,
        sidebar: 0x141414, canvas: 0x161616, surface: 0x1D1D1D, surfaceSubtle: 0x262626,
        surfaceHover: 0x303030, surfaceCode: 0x131313, sidebarSelection: 0x262626,
        inkTint: 0xD6D2CC, textPrimary: 0xD6D2CC, textSecondary: 0x9A9793,
        textTertiary: 0x8F8E8B, iconMuted: 0x757370, accent: 0xE36C4C,
        accentSolid: 0xC15032, accentSolidHover: 0xA9462C, success: 0xB3C39D,
        warning: 0xE0C493, danger: 0xE8886E, info: 0xA8C7C0
      ),
    ]

    static let lightThemes: [NativeThemeSpec] = [
      NativeThemeSpec(
        id: "porcelain-morning", name: "Porcelain Morning", isDark: false,
        sidebar: 0xEDEFF0, canvas: 0xF7F9FA, surface: 0xFFFFFF, surfaceSubtle: 0xEDEFF0,
        surfaceHover: 0xE3E5E6, surfaceCode: 0xF2F4F5, sidebarSelection: 0xFFFFFF,
        inkTint: 0x2E3A42, textPrimary: 0x2E3A42, textSecondary: 0x5C646B,
        textTertiary: 0x666C71, iconMuted: 0x7E868C, accent: 0x1F6BB8,
        accentSolid: 0x2275C9, accentSolidHover: 0x1D66B0, success: 0x357743,
        warning: 0x8B621B, danger: 0xB3463B, info: 0x1F747D
      ),
      NativeThemeSpec(
        id: "merino-light", name: "Merino Light", isDark: false,
        sidebar: 0xECEEF2, canvas: 0xF6F7F9, surface: 0xFFFFFF, surfaceSubtle: 0xECEEF2,
        surfaceHover: 0xE2E4E8, surfaceCode: 0xF1F2F4, sidebarSelection: 0xFFFFFF,
        inkTint: 0x1F2328, textPrimary: 0x1F2328, textSecondary: 0x5F6367,
        textTertiary: 0x696B6E, iconMuted: 0x828589, accent: 0x0966D3,
        accentSolid: 0x0969DA, accentSolidHover: 0x075CBF, success: 0x116329,
        warning: 0x9A5A00, danger: 0xCD222D, info: 0x19747B
      ),
      NativeThemeSpec(
        id: "ivory-gallery", name: "Ivory Gallery", isDark: false,
        sidebar: 0xF5F5F5, canvas: 0xFFFFFF, surface: 0xFFFFFF, surfaceSubtle: 0xF5F5F5,
        surfaceHover: 0xEBEBEB, surfaceCode: 0xFAFAFA, sidebarSelection: 0xFFFFFF,
        inkTint: 0x1F2328, textPrimary: 0x1F2328, textSecondary: 0x64676B,
        textTertiary: 0x6E6F72, iconMuted: 0x87898C, accent: 0x196CCF,
        accentSolid: 0x1A6FD4, accentSolidHover: 0x1661BA, success: 0x2F7D3C,
        warning: 0x936500, danger: 0xC13A24, info: 0x1A7888
      ),
      NativeThemeSpec(
        id: "silver-point-light", name: "Silver Point Light", isDark: false,
        sidebar: 0xEAEAEA, canvas: 0xF4F4F4, surface: 0xFFFFFF, surfaceSubtle: 0xEAEAEA,
        surfaceHover: 0xE0E0E0, surfaceCode: 0xEFEFEF, sidebarSelection: 0xFFFFFF,
        inkTint: 0x1A1A1A, textPrimary: 0x1A1A1A, textSecondary: 0x606060,
        textTertiary: 0x686868, iconMuted: 0x828282, accent: 0x1A1A1A,
        accentSolid: 0x1A1A1A, accentSolidHover: 0x161616, success: 0x1B7148,
        warning: 0x8F5200, danger: 0xB82E33, info: 0x1D5E7A
      ),
      NativeThemeSpec(
        id: "alpine-milk", name: "Alpine Milk", isDark: false,
        sidebar: 0xF0F0F0, canvas: 0xFAFAFA, surface: 0xFFFFFF, surfaceSubtle: 0xF0F0F0,
        surfaceHover: 0xE6E6E6, surfaceCode: 0xF5F5F5, sidebarSelection: 0xFFFFFF,
        inkTint: 0x333940, textPrimary: 0x333940, textSecondary: 0x60646A,
        textTertiary: 0x696C70, iconMuted: 0x82868B, accent: 0x386DA5,
        accentSolid: 0x3D77B3, accentSolidHover: 0x35689D, success: 0x3C7746,
        warning: 0x88651A, danger: 0xB4473F, info: 0x257482
      ),
      NativeThemeSpec(
        id: "coastal-linen", name: "Coastal Linen", isDark: false,
        sidebar: 0xEFECE5, canvas: 0xFAF6EE, surface: 0xFFFFFF, surfaceSubtle: 0xEFECE5,
        surfaceHover: 0xE5E2DB, surfaceCode: 0xF5F1E9, sidebarSelection: 0xFFFFFF,
        inkTint: 0x3D4652, textPrimary: 0x3D4652, textSecondary: 0x5C626A,
        textTertiary: 0x666A6E, iconMuted: 0x7F8489, accent: 0x257184,
        accentSolid: 0x297E92, accentSolidHover: 0x246E80, success: 0x46733E,
        warning: 0x84631C, danger: 0xAA4B3E, info: 0x257184
      ),
      NativeThemeSpec(
        id: "glacier-mint", name: "Glacier Mint", isDark: false,
        sidebar: 0xE7EFEC, canvas: 0xF0F9F6, surface: 0xFFFFFF, surfaceSubtle: 0xE7EFEC,
        surfaceHover: 0xDDE5E2, surfaceCode: 0xEBF4F1, sidebarSelection: 0xFFFFFF,
        inkTint: 0x2F4640, textPrimary: 0x2F4640, textSecondary: 0x546661,
        textTertiary: 0x606D69, iconMuted: 0x768882, accent: 0x1E7661,
        accentSolid: 0x21826B, accentSolidHover: 0x1D725E, success: 0x32764E,
        warning: 0x80661C, danger: 0xAE493F, info: 0x1E7570
      ),
      NativeThemeSpec(
        id: "newsprint-fog", name: "Newsprint Fog", isDark: false,
        sidebar: 0xE8E8E6, canvas: 0xF2F2F0, surface: 0xFFFFFF, surfaceSubtle: 0xE8E8E6,
        surfaceHover: 0xDEDEDC, surfaceCode: 0xEDEDEB, sidebarSelection: 0xFFFFFF,
        inkTint: 0x333331, textPrimary: 0x333331, textSecondary: 0x5F5F5D,
        textTertiary: 0x676766, iconMuted: 0x81817F, accent: 0xB23F2E,
        accentSolid: 0xB3402E, accentSolidHover: 0x9D3828, success: 0x506E47,
        warning: 0x7C631B, danger: 0xB23F2E, info: 0x426D6B
      ),
    ]

    static func dark(id: String) -> NativeThemeSpec {
      darkThemes.first(where: { $0.id == id }) ?? darkThemes[0]
    }

    static func light(id: String) -> NativeThemeSpec {
      lightThemes.first(where: { $0.id == id }) ?? lightThemes[0]
    }
  }

  /// Thread-safe active theme store queried live by `NativePalette`'s dynamic `NSColor`
  /// providers so switching themes repaints every surface without restarting the app.
  final class NativeThemeStore: Sendable {
    static let shared = NativeThemeStore()

    static let appearanceDefaultsKey = "agentc.ui.appearance"
    static let darkThemeDefaultsKey = "agentc.ui.darkThemeID"
    static let lightThemeDefaultsKey = "agentc.ui.lightThemeID"

    struct State: Equatable, Sendable {
      var appearance: NativeAppearanceMode
      var dark: NativeThemeSpec
      var light: NativeThemeSpec
    }

    private let state: Mutex<State>

    private init() {
      let defaults = UserDefaults.standard
      let appearance =
        defaults.string(forKey: Self.appearanceDefaultsKey)
        .flatMap(NativeAppearanceMode.init(rawValue:)) ?? .system
      let darkID = defaults.string(forKey: Self.darkThemeDefaultsKey) ?? NativeThemeSpec.defaultDarkID
      let lightID =
        defaults.string(forKey: Self.lightThemeDefaultsKey) ?? NativeThemeSpec.defaultLightID
      self.state = Mutex(
        State(
          appearance: appearance,
          dark: NativeThemeSpec.dark(id: darkID),
          light: NativeThemeSpec.light(id: lightID)
        )
      )
    }

    var current: State {
      state.withLock { $0 }
    }

    func activeSpec(isDark: Bool) -> NativeThemeSpec {
      state.withLock { isDark ? $0.dark : $0.light }
    }

    func update(
      appearance: NativeAppearanceMode? = nil,
      darkThemeID: String? = nil,
      lightThemeID: String? = nil,
      persist: Bool = true
    ) {
      let updated: State = state.withLock { st in
        if let appearance { st.appearance = appearance }
        if let darkThemeID { st.dark = NativeThemeSpec.dark(id: darkThemeID) }
        if let lightThemeID { st.light = NativeThemeSpec.light(id: lightThemeID) }
        return st
      }
      if persist {
        let defaults = UserDefaults.standard
        defaults.set(updated.appearance.rawValue, forKey: Self.appearanceDefaultsKey)
        defaults.set(updated.dark.id, forKey: Self.darkThemeDefaultsKey)
        defaults.set(updated.light.id, forKey: Self.lightThemeDefaultsKey)
      }
    }

    /// Reads the user's currently active Rex theme IDs and appearance from macOS preferences
    /// (`~/Library/Preferences/com.superlogical.rex.plist`), when Rex is installed.
    struct RexThemeSelection: Equatable, Sendable {
      let appearance: NativeAppearanceMode?
      let darkThemeID: String?
      let lightThemeID: String?
    }

    static func detectRexThemeSelection(
      plistURL: URL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Preferences/com.superlogical.rex.plist")
    ) -> RexThemeSelection? {
      guard let data = try? Data(contentsOf: plistURL),
        let plist = try? PropertyListSerialization.propertyList(from: data, format: nil)
          as? [String: Any]
      else {
        return nil
      }
      let rawAppearance = (plist["Workspace.appearance"] as? String)?.lowercased()
      let appearance = rawAppearance.flatMap(NativeAppearanceMode.init(rawValue:))
      let darkID = (plist["Workspace.darkThemeID"] as? String)?.trimmingCharacters(
        in: .whitespacesAndNewlines)
      let lightID = (plist["Workspace.lightThemeID"] as? String)?.trimmingCharacters(
        in: .whitespacesAndNewlines)
      let matchedDark = darkID.flatMap { id in
        NativeThemeSpec.darkThemes.contains(where: { $0.id == id }) ? id : nil
      }
      let matchedLight = lightID.flatMap { id in
        NativeThemeSpec.lightThemes.contains(where: { $0.id == id }) ? id : nil
      }
      guard appearance != nil || matchedDark != nil || matchedLight != nil else { return nil }
      return RexThemeSelection(
        appearance: appearance,
        darkThemeID: matchedDark,
        lightThemeID: matchedLight
      )
    }
  }
#endif
