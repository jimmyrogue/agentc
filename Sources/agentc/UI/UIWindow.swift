#if os(macOS) && canImport(AppKit) && canImport(WebKit)
  import AppKit
  import WebKit

  enum UIWindow {
    @MainActor
    static func run(
      url: URL,
      title: String = "agentc",
      onClose: @escaping @Sendable () -> Void
    ) {
      let app = NSApplication.shared
      app.setActivationPolicy(.regular)
      app.mainMenu = buildMainMenu(appName: title)

      let delegate = UIWindowDelegate(url: url, title: title, onClose: onClose)
      app.delegate = delegate

      withExtendedLifetime(delegate) {
        app.run()
      }
    }

    @MainActor
    static func pickFolder() async -> URL? {
      let panel = NSOpenPanel()
      panel.canChooseDirectories = true
      panel.canChooseFiles = false
      panel.allowsMultipleSelection = false
      panel.prompt = "Open Workspace"
      if let window = NSApp.keyWindow ?? NSApp.mainWindow {
        let response = await panel.beginSheetModal(for: window)
        return response == .OK ? panel.url : nil
      }
      return panel.runModal() == .OK ? panel.url : nil
    }

    @MainActor
    private static func buildMainMenu(appName: String) -> NSMenu {
      let mainMenu = NSMenu()

      let appMenuItem = NSMenuItem()
      mainMenu.addItem(appMenuItem)
      let appMenu = NSMenu()
      appMenu.addItem(
        withTitle: "Quit \(appName)",
        action: #selector(NSApplication.terminate(_:)),
        keyEquivalent: "q"
      )
      appMenuItem.submenu = appMenu

      // Edit menu (enables Cmd+C/V/X/A/Z inside WKWebView)
      let editMenuItem = NSMenuItem()
      mainMenu.addItem(editMenuItem)
      let editMenu = NSMenu(title: "Edit")
      editMenu.addItem(
        withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
      editMenu.addItem(
        withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
      editMenu.addItem(.separator())
      editMenu.addItem(
        withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
      editMenu.addItem(
        withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
      editMenu.addItem(
        withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
      editMenu.addItem(
        withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
      editMenuItem.submenu = editMenu

      let windowMenuItem = NSMenuItem()
      mainMenu.addItem(windowMenuItem)
      let windowMenu = NSMenu(title: "Window")
      windowMenu.addItem(
        withTitle: "Close",
        action: #selector(NSWindow.performClose(_:)),
        keyEquivalent: "w"
      )
      windowMenu.addItem(
        withTitle: "Minimize",
        action: #selector(NSWindow.performMiniaturize(_:)),
        keyEquivalent: "m"
      )
      windowMenuItem.submenu = windowMenu

      return mainMenu
    }
  }

  @MainActor
  private final class UIWindowDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate,
    WKNavigationDelegate, WKScriptMessageHandler
  {
    private let url: URL
    private let title: String
    private let onClose: @Sendable () -> Void
    private var window: NSWindow?
    private var webView: WKWebView?
    private var didClose = false

    init(url: URL, title: String, onClose: @escaping @Sendable () -> Void) {
      self.url = url
      self.title = title
      self.onClose = onClose
      super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
      logger.debug("UIWindow: applicationDidFinishLaunching for \(url.absoluteString)")
      let contentRect = NSRect(x: 0, y: 0, width: 540, height: 408)
      let config = WKWebViewConfiguration()
      config.websiteDataStore = .nonPersistent()
      config.userContentController.add(self, name: "windowDrag")

      let container = NSView(frame: contentRect)
      container.autoresizingMask = [.width, .height]

      let webView = InteractiveWebView(frame: contentRect, configuration: config)
      webView.navigationDelegate = self
      webView.autoresizingMask = [.width, .height]
      container.addSubview(webView)

      // Native drag strip over the 78x40 top-left traffic-light gutter (no HTML controls live there).
      // The rest of the top bar delegates non-interactive mousedown events via the `windowDrag` bridge,
      // matching Wails/Tauri behavior so header buttons keep 100% clickable hit areas.
      let trafficGutterDrag = WindowDragView(
        frame: NSRect(x: 0, y: contentRect.height - 40, width: 78, height: 40))
      trafficGutterDrag.autoresizingMask = [.minYMargin]
      container.addSubview(trafficGutterDrag)

      let window = NSWindow(
        contentRect: contentRect,
        styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
        backing: .buffered,
        defer: false
      )
      window.title = title
      window.titlebarAppearsTransparent = true
      window.titleVisibility = .hidden
      window.titlebarSeparatorStyle = .none
      window.isMovableByWindowBackground = false
      window.minSize = NSSize(width: 460, height: 400)
      window.contentView = container
      window.delegate = self
      window.center()
      window.makeKeyAndOrderFront(nil)

      self.window = window
      self.webView = webView
      NSApp.activate(ignoringOtherApps: true)

      webView.load(URLRequest(url: url))
    }

    func webView(
      _ webView: WKWebView,
      didFailProvisionalNavigation navigation: WKNavigation!,
      withError error: any Error
    ) {
      logger.error("UI navigation failed (provisional): \(error.localizedDescription)")
    }

    func webView(
      _ webView: WKWebView,
      didFail navigation: WKNavigation!,
      withError error: any Error
    ) {
      logger.error("UI navigation failed: \(error.localizedDescription)")
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
      logger.debug("UI loaded: \(webView.url?.absoluteString ?? url.absoluteString)")
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
      logger.error("UI WebContent process terminated unexpectedly")
    }

    func userContentController(
      _ userContentController: WKUserContentController,
      didReceive message: WKScriptMessage
    ) {
      guard message.name == "windowDrag" else { return }
      if let clicks = message.body as? Int, clicks == 2 {
        window?.performZoom(nil)
        return
      }
      if let dict = message.body as? [String: Any], let clicks = dict["clicks"] as? Int, clicks == 2
      {
        window?.performZoom(nil)
        return
      }
      if let event = NSApp.currentEvent {
        window?.performDrag(with: event)
      }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
      true
    }

    func windowWillClose(_ notification: Notification) {
      notifyClosed()
    }

    func applicationWillTerminate(_ notification: Notification) {
      notifyClosed()
    }

    private func notifyClosed() {
      guard !didClose else { return }
      didClose = true
      webView?.configuration.userContentController.removeScriptMessageHandler(forName: "windowDrag")
      onClose()
    }
  }

  @MainActor
  private final class InteractiveWebView: WKWebView {
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  }

  @MainActor
  private final class WindowDragView: NSView {
    override var mouseDownCanMoveWindow: Bool { true }

    override func mouseDown(with event: NSEvent) {
      if event.clickCount == 2 {
        window?.performZoom(nil)
      } else {
        window?.performDrag(with: event)
      }
    }
  }
#endif
