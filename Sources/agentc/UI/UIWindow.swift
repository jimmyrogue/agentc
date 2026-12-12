#if os(macOS) && canImport(AppKit) && canImport(WebKit)
  import AppKit
  import UniformTypeIdentifiers
  import WebKit

  enum UIWindow {
    fileprivate static let showDockIconKey = "agentc.ui.showDockIcon"

    @MainActor
    fileprivate static var showsDockIcon: Bool {
      get {
        if UserDefaults.standard.object(forKey: showDockIconKey) == nil {
          return true
        }
        return UserDefaults.standard.bool(forKey: showDockIconKey)
      }
      set {
        UserDefaults.standard.set(newValue, forKey: showDockIconKey)
      }
    }

    @MainActor
    static func run(
      url: URL,
      title: String = "agentc",
      service: UIService? = nil,
      onClose: @escaping @Sendable () -> Void
    ) {
      let app = NSApplication.shared
      app.setActivationPolicy(showsDockIcon ? .regular : .accessory)
      if showsDockIcon {
        app.applicationIconImage = makeAppIcon()
      }
      app.mainMenu = buildMainMenu(appName: title)

      let delegate = UIWindowDelegate(
        url: url,
        title: title,
        service: service,
        onClose: onClose
      )
      app.delegate = delegate

      withExtendedLifetime(delegate) {
        app.run()
      }
    }

    @MainActor
    static func makeAppIcon() -> NSImage {
      let size = NSSize(width: 256, height: 256)
      let image = NSImage(size: size, flipped: false) { rect in
        guard let ctx = NSGraphicsContext.current?.cgContext else { return false }

        let inset: CGFloat = 20
        let box = rect.insetBy(dx: inset, dy: inset)
        let cornerRadius: CGFloat = box.width * 0.225
        let path = NSBezierPath(roundedRect: box, xRadius: cornerRadius, yRadius: cornerRadius)

        ctx.saveGState()
        let shadow = NSShadow()
        shadow.shadowColor = NSColor(calibratedWhite: 0, alpha: 0.28)
        shadow.shadowOffset = NSSize(width: 0, height: -5)
        shadow.shadowBlurRadius = 12
        shadow.set()
        NSColor(calibratedRed: 0.11, green: 0.11, blue: 0.13, alpha: 1).setFill()
        path.fill()
        ctx.restoreGState()

        ctx.saveGState()
        path.addClip()
        let gradient = NSGradient(
          starting: NSColor(calibratedRed: 0.165, green: 0.165, blue: 0.195, alpha: 1),
          ending: NSColor(calibratedRed: 0.085, green: 0.085, blue: 0.102, alpha: 1)
        )
        gradient?.draw(in: box, angle: -90)
        ctx.restoreGState()

        let strokeRect = box.insetBy(dx: 0.75, dy: 0.75)
        let strokePath = NSBezierPath(
          roundedRect: strokeRect,
          xRadius: cornerRadius - 0.75,
          yRadius: cornerRadius - 0.75
        )
        NSColor(calibratedWhite: 1, alpha: 0.13).setStroke()
        strokePath.lineWidth = 1.5
        strokePath.stroke()

        let font = NSFont.monospacedSystemFont(ofSize: 108, weight: .bold)
        let attrs: [NSAttributedString.Key: Any] = [
          .font: font,
          .foregroundColor: NSColor.white,
          .kern: -4.0,
        ]
        let label = NSAttributedString(string: "ac", attributes: attrs)
        let textSize = label.size()
        let textOrigin = NSPoint(
          x: box.midX - textSize.width / 2,
          y: box.midY - textSize.height / 2 + 2
        )
        label.draw(at: textOrigin)
        return true
      }
      image.isTemplate = false
      return image
    }

    @MainActor
    static func makeMenuBarIcon() -> NSImage {
      let size = NSSize(width: 18, height: 18)
      let image = NSImage(size: size, flipped: false) { rect in
        guard let ctx = NSGraphicsContext.current?.cgContext else { return false }

        let box = NSRect(x: 1, y: 1.5, width: 16, height: 15)
        let path = NSBezierPath(roundedRect: box, xRadius: 3.8, yRadius: 3.8)
        NSColor.black.setFill()
        path.fill()

        ctx.saveGState()
        ctx.setBlendMode(.destinationOut)
        let font = NSFont.monospacedSystemFont(ofSize: 9.4, weight: .heavy)
        let attrs: [NSAttributedString.Key: Any] = [
          .font: font,
          .foregroundColor: NSColor.black,
          .kern: -0.6,
        ]
        let label = NSAttributedString(string: "ac", attributes: attrs)
        let textSize = label.size()
        let textOrigin = NSPoint(
          x: box.midX - textSize.width / 2,
          y: box.midY - textSize.height / 2 + 0.5
        )
        label.draw(at: textOrigin)
        ctx.restoreGState()
        return true
      }
      image.isTemplate = true
      return image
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
    static func pickYAMLFile() async -> URL? {
      let panel = NSOpenPanel()
      panel.canChooseDirectories = false
      panel.canChooseFiles = true
      panel.allowsMultipleSelection = false
      panel.prompt = "Import YAML"
      var types: [UTType] = []
      if let yaml = UTType(filenameExtension: "yaml") { types.append(yaml) }
      if let yml = UTType(filenameExtension: "yml") { types.append(yml) }
      if !types.isEmpty { panel.allowedContentTypes = types }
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
    WKNavigationDelegate, WKScriptMessageHandler, NSMenuDelegate
  {
    private let url: URL
    private let title: String
    private let service: UIService?
    private let onClose: @Sendable () -> Void
    private var window: NSWindow?
    private var webView: WKWebView?
    private var statusItem: NSStatusItem?
    private var didClose = false

    private static let knownAgentLabels: [(id: String, name: String)] = [
      ("claude", "Claude Code"),
      ("codex", "Codex"),
      ("copilot", "GitHub Copilot"),
      ("agy", "Antigravity"),
    ]

    init(
      url: URL,
      title: String,
      service: UIService?,
      onClose: @escaping @Sendable () -> Void
    ) {
      self.url = url
      self.title = title
      self.service = service
      self.onClose = onClose
      super.init()
    }

    private var prefersChinese: Bool {
      Locale.preferredLanguages.first?.lowercased().hasPrefix("zh") == true
    }

    private func label(zh: String, en: String) -> String {
      prefersChinese ? zh : en
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
      logger.debug("UIWindow: applicationDidFinishLaunching for \(url.absoluteString)")
      setupStatusBarItem()
      let contentRect = NSRect(x: 0, y: 0, width: 680, height: 500)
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
      window.minSize = NSSize(width: 560, height: 420)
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
      statusItem == nil
    }

    func applicationShouldHandleReopen(
      _ sender: NSApplication,
      hasVisibleWindows flag: Bool
    ) -> Bool {
      if !flag {
        showMainWindow()
      }
      return true
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
      guard statusItem != nil else { return true }
      sender.orderOut(nil)
      return false
    }

    func windowWillClose(_ notification: Notification) {
      if statusItem == nil {
        notifyClosed()
      }
    }

    func applicationWillTerminate(_ notification: Notification) {
      if let statusItem {
        NSStatusBar.system.removeStatusItem(statusItem)
        self.statusItem = nil
      }
      notifyClosed()
    }

    private func setupStatusBarItem() {
      let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
      if let button = item.button {
        button.image = UIWindow.makeMenuBarIcon()
        button.imagePosition = .imageOnly
        button.toolTip = "agentc"
      }
      let menu = NSMenu()
      menu.delegate = self
      item.menu = menu
      self.statusItem = item
    }

    func menuWillOpen(_ menu: NSMenu) {
      rebuildStatusMenu(menu)
    }

    private final class MenuLaunchTarget {
      let workspacePath: String
      let mode: String
      let agentId: String?

      init(workspacePath: String, mode: String, agentId: String? = nil) {
        self.workspacePath = workspacePath
        self.mode = mode
        self.agentId = agentId
      }
    }

    private func rebuildStatusMenu(_ menu: NSMenu) {
      menu.removeAllItems()

      if let service {
        let wsState = service.listWorkspaces()
        let currentPath = wsState.currentWorkspace
        let configItems = service.configurationItems()
        let interactiveIds = Set(
          Self.knownAgentLabels.map(\.id)
            + configItems.filter(\.isInteractiveAgent).map(\.name)
        )

        var seenAgents = Set<String>()
        var orderedAgents: [(id: String, name: String)] = []
        for item in Self.knownAgentLabels where seenAgents.insert(item.id).inserted {
          orderedAgents.append(item)
        }
        for item in configItems where item.isInteractiveAgent {
          if seenAgents.insert(item.name).inserted {
            orderedAgents.append((id: item.name, name: item.name))
          }
        }

        let sectionHeader = NSMenuItem(
          title: label(zh: "工作区", en: "Workspaces"),
          action: nil,
          keyEquivalent: ""
        )
        sectionHeader.isEnabled = false
        menu.addItem(sectionHeader)

        var workspaces: [String] = []
        if !currentPath.isEmpty {
          workspaces.append(currentPath)
        }
        for recent in wsState.recentWorkspaces where !workspaces.contains(recent) {
          workspaces.append(recent)
        }

        for wsPath in workspaces.prefix(6) {
          let wsName = URL(fileURLWithPath: wsPath).lastPathComponent
          let wsItem = NSMenuItem(title: wsName, action: nil, keyEquivalent: "")
          wsItem.toolTip = wsPath
          wsItem.submenu = buildWorkspaceSubmenu(
            workspacePath: wsPath,
            orderedAgents: orderedAgents,
            interactiveIds: interactiveIds,
            service: service
          )
          menu.addItem(wsItem)
        }

        let pickWs = NSMenuItem(
          title: label(zh: "选择其他目录…", en: "Choose Folder…"),
          action: #selector(menuPickWorkspace(_:)),
          keyEquivalent: ""
        )
        pickWs.target = self
        menu.addItem(pickWs)

        menu.addItem(.separator())
      }

      addWindowAndQuitItems(to: menu)
    }

    private func buildWorkspaceSubmenu(
      workspacePath: String,
      orderedAgents: [(id: String, name: String)],
      interactiveIds: Set<String>,
      service: UIService
    ) -> NSMenu {
      let submenu = NSMenu()
      let project = try? service.getProject(workspacePath: workspacePath)
      let currentConfigs = project?.settings.agent?.configurations ?? []
      let defaultAgentId = currentConfigs.last(where: { interactiveIds.contains($0) }) ?? "claude"

      var sortedAgents = orderedAgents
      if let idx = sortedAgents.firstIndex(where: { $0.id == defaultAgentId }), idx > 0 {
        let def = sortedAgents.remove(at: idx)
        sortedAgents.insert(def, at: 0)
      }

      for agent in sortedAgents {
        let isDefault = agent.id == defaultAgentId
        let title =
          isDefault
          ? label(zh: "启动 \(agent.name)（默认）", en: "Launch \(agent.name) (Default)")
          : label(zh: "启动 \(agent.name)", en: "Launch \(agent.name)")
        let item = NSMenuItem(
          title: title,
          action: #selector(menuLaunchTarget(_:)),
          keyEquivalent: ""
        )
        item.target = self
        item.representedObject = MenuLaunchTarget(
          workspacePath: workspacePath,
          mode: "run",
          agentId: agent.id
        )
        submenu.addItem(item)
      }

      submenu.addItem(.separator())

      let shellItem = NSMenuItem(
        title: label(zh: "打开容器 Shell", en: "Open Container Shell"),
        action: #selector(menuLaunchTarget(_:)),
        keyEquivalent: ""
      )
      shellItem.target = self
      shellItem.representedObject = MenuLaunchTarget(
        workspacePath: workspacePath,
        mode: "sh"
      )
      submenu.addItem(shellItem)

      return submenu
    }

    private func addWindowAndQuitItems(to menu: NSMenu) {
      let showItem = NSMenuItem(
        title: label(zh: "打开主窗口", en: "Open Window"),
        action: #selector(menuShowWindow(_:)),
        keyEquivalent: ""
      )
      showItem.target = self
      menu.addItem(showItem)

      let dockItem = NSMenuItem(
        title: label(zh: "在程序坞中显示图标", en: "Show Dock Icon"),
        action: #selector(menuToggleDockIcon(_:)),
        keyEquivalent: ""
      )
      dockItem.target = self
      dockItem.state = UIWindow.showsDockIcon ? .on : .off
      menu.addItem(dockItem)

      menu.addItem(.separator())

      let quitItem = NSMenuItem(
        title: label(zh: "退出 agentc", en: "Quit agentc"),
        action: #selector(NSApplication.terminate(_:)),
        keyEquivalent: "q"
      )
      menu.addItem(quitItem)
    }

    private func showMainWindow() {
      window?.makeKeyAndOrderFront(nil)
      NSApp.activate(ignoringOtherApps: true)
    }

    private func syncWebViewState() {
      webView?.evaluateJavaScript(
        "window.dispatchEvent(new CustomEvent('agentc-refresh'))",
        completionHandler: nil
      )
    }

    @objc private func menuShowWindow(_ sender: Any?) {
      showMainWindow()
    }

    @objc private func menuToggleDockIcon(_ sender: Any?) {
      let next = !UIWindow.showsDockIcon
      UIWindow.showsDockIcon = next
      let wasVisible = window?.isVisible == true
      NSApp.setActivationPolicy(next ? .regular : .accessory)
      if next {
        NSApp.applicationIconImage = UIWindow.makeAppIcon()
      }
      if wasVisible {
        DispatchQueue.main.async { [weak self] in
          self?.showMainWindow()
        }
      }
    }

    @objc private func menuPickWorkspace(_ sender: Any?) {
      guard let service else { return }
      NSApp.activate(ignoringOtherApps: true)
      Task { @MainActor in
        if let folder = await UIWindow.pickFolder() {
          if (try? service.selectWorkspace(path: folder.path)) != nil {
            self.syncWebViewState()
            self.showMainWindow()
          }
        }
      }
    }

    @objc private func menuLaunchTarget(_ sender: NSMenuItem) {
      guard let service, let target = sender.representedObject as? MenuLaunchTarget else { return }

      var launchConfigs: String?
      if target.mode == "run", let agentId = target.agentId {
        let project = try? service.getProject(workspacePath: target.workspacePath)
        let configItems = service.configurationItems()
        let interactiveIds = Set(
          Self.knownAgentLabels.map(\.id)
            + configItems.filter(\.isInteractiveAgent).map(\.name)
        )
        let envLayers = (project?.settings.agent?.configurations ?? []).filter {
          !interactiveIds.contains($0)
        }
        launchConfigs = (envLayers + [agentId]).joined(separator: ",")
      }

      let mode = target.mode
      let configs = launchConfigs
      let wsPath = target.workspacePath
      Task {
        do {
          let result = try await service.launch(
            mode: mode,
            configurations: configs,
            workspacePath: wsPath
          )
          if result.copyOnly {
            await MainActor.run {
              NSPasteboard.general.clearContents()
              NSPasteboard.general.setString(result.command, forType: .string)
            }
          }
        } catch {
          logger.error("Menu bar launch failed: \(error.localizedDescription)")
        }
      }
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
