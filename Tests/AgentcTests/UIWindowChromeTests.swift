#if os(macOS) && canImport(AppKit) && canImport(SwiftUI)
  import AgentIsolation
  import AppKit
  import Foundation
  import SwiftUI
  import Testing
  @testable import agentc

  /// Pixel checks for two things that only show up once a real window has drawn.
  @Suite("Window chrome and selector alignment", .serialized)
  @MainActor
  struct UIWindowChromeTests {
    @Test("The title bar matches the page, and the sidebar has no scroll view under it", arguments: [false, true])
    func titleBarMatchesContent(isDark: Bool) async throws {
      let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("agentc-chrome-\(UUID().uuidString.prefix(8))", isDirectory: true)
      try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
      defer { try? FileManager.default.removeItem(at: root) }
      let service = UIService(
        config: UIServiceConfig(
          workspace: root,
          hasExplicitWorkspace: true,
          profilesDir: root.appendingPathComponent("profiles"),
          configurationsDir: root.appendingPathComponent("configurations"),
          runtime: .docker,
          dockerEndpoint: nil,
          storagePath: nil,
          uiStateFile: root.appendingPathComponent("ui-state.json"),
          telemetryStore: TelemetryStore(baseDirectory: root.appendingPathComponent("telemetry")),
          proxyConfigFile: root.appendingPathComponent("proxy-profile.json")
        )
      )

      let size = NSSize(width: 1060, height: 690)
      let window = NSWindow(
        contentRect: NSRect(origin: .zero, size: size),
        styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
        backing: .buffered,
        defer: false
      )
      window.isReleasedWhenClosed = false
      window.titleVisibility = .hidden
      window.toolbarStyle = .unified
      window.titlebarAppearsTransparent = true
      window.titlebarSeparatorStyle = .none
      window.appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
      let host = NSHostingController(
        rootView: NativeRootView(model: NativeAppModel(service: service), runsStartup: false))
      host.sizingOptions = []
      window.contentViewController = host
      window.setContentSize(size)
      window.orderBack(nil)
      defer { window.close() }
      try await Task.sleep(for: .milliseconds(900))

      let frame = try #require(window.contentView?.superview)
      let bitmap = try #require(frame.bitmapImageRepForCachingDisplay(in: frame.bounds))
      frame.cacheDisplay(in: frame.bounds, to: bitmap)
      let scale = CGFloat(bitmap.pixelsWide) / frame.bounds.width

      func color(_ x: CGFloat, _ y: CGFloat) throws -> [Int] {
        let c = try #require(bitmap.colorAt(x: Int(x * scale), y: Int(y * scale)))
        return [c.redComponent, c.greenComponent, c.blueComponent].map { Int(($0 * 255).rounded()) }
      }
      func distance(_ a: [Int], _ b: [Int]) -> Int { zip(a, b).map { abs($0 - $1) }.max() ?? 255 }

      // Two empty points: one in the title bar, one in the page margin at the bottom. The sidebar is
      // left out: it is one system glass panel for the full height, and `cacheDisplay` can't draw it.
      let pageBar = try color(640, 6)
      let pageBody = try color(232, 676)
      #expect(distance(pageBar, pageBody) <= 2, "page \(pageBody), title bar \(pageBar)")

      // The installed app is stamped with the macOS 15 SDK. There, a sidebar scroll view under the
      // title bar draws its rows 52 pt below where they take clicks. This test process gets the newer
      // window style and would not show the shift, so check for the cause instead.
      func scrollViews(in view: NSView) -> [NSScrollView] {
        (view as? NSScrollView).map { [$0] } ?? view.subviews.flatMap(scrollViews)
      }
      let sidebarScrollViews = scrollViews(in: frame).filter { $0.convert($0.bounds, to: nil).maxX < 300 }
      #expect(sidebarScrollViews.isEmpty)
    }

    @Test("Every word in a selector sits on one baseline", arguments: [NativeTextStyle.body, .callout])
    func selectorBaseline(style: NativeTextStyle) throws {
      let scale: CGFloat = 4
      let hosting = NSHostingView(
        rootView: NativeSelectorLabel("HHHH", prefix: "HHHH", value: "HHHH", style: style)
          .padding(8)
          .background(.white)
          .environment(\.colorScheme, .light)
      )
      hosting.appearance = NSAppearance(named: .aqua)
      let size = hosting.fittingSize
      hosting.frame = NSRect(origin: .zero, size: size)
      hosting.layoutSubtreeIfNeeded()
      let bitmap = try #require(
        NSBitmapImageRep(
          bitmapDataPlanes: nil,
          pixelsWide: Int(size.width * scale),
          pixelsHigh: Int(size.height * scale),
          bitsPerSample: 8,
          samplesPerPixel: 4,
          hasAlpha: true,
          isPlanar: false,
          colorSpaceName: .deviceRGB,
          bytesPerRow: 0,
          bitsPerPixel: 0
        ))
      bitmap.size = size
      hosting.cacheDisplay(in: hosting.bounds, to: bitmap)

      // Lowest and highest inked row of each column; words are split by gaps wider than a letter space.
      var columns: [(x: Int, top: Int, bottom: Int)] = []
      for x in 0..<bitmap.pixelsWide {
        let rows = (0..<bitmap.pixelsHigh).filter { y in
          (bitmap.colorAt(x: x, y: y)?.brightnessComponent ?? 1) < 0.65
        }
        if let top = rows.first, let bottom = rows.last { columns.append((x, top, bottom)) }
      }
      var words: [(top: Int, bottom: Int)] = []
      var lastX = -100
      for column in columns {
        if column.x - lastX > Int(4 * scale) {
          words.append((column.top, column.bottom))
        } else if let word = words.last {
          words[words.count - 1] = (min(word.top, column.top), max(word.bottom, column.bottom))
        }
        lastX = column.x
      }

      // Prefix, title, value, then the caret.
      #expect(words.count == 4)
      let text = words.prefix(3)
      #expect(Set(text.map(\.bottom)).count == 1, "baselines: \(text.map(\.bottom))")
      // Weights differ, and heavier caps are a hair taller, so allow a quarter point.
      let tops = text.map(\.top)
      #expect((tops.max() ?? 0) - (tops.min() ?? 0) <= 1, "cap heights: \(tops)")
    }
  }
#endif
