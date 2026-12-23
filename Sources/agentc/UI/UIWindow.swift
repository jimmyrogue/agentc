#if os(macOS) && canImport(AppKit) && canImport(SwiftUI)
  import AppKit
  import SwiftUI
  import UniformTypeIdentifiers

  enum UIWindow {
    fileprivate static let showDockIconKey = "agentc.ui.showDockIcon"

    static var uiPIDFileURL: URL {
      FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".agentc", isDirectory: true)
        .appendingPathComponent("ui.pid")
    }

    static func isGUIOnlyCommandLine(_ commandLine: String) -> Bool {
      let trimmed = commandLine.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !trimmed.isEmpty else { return false }
      let tokens = trimmed.split(whereSeparator: \.isWhitespace).map(String.init)
      guard let executable = tokens.first,
        URL(fileURLWithPath: executable).lastPathComponent == "agentc"
      else {
        return false
      }
      let args = Array(tokens.dropFirst())
      if args.isEmpty { return true }
      if args.allSatisfy({ $0.hasPrefix("-psn_") }) { return true }
      guard args.first == "ui" else { return false }
      let nonGUITokens: Set<String> = [
        "run", "sh", "exec", "init", "profiles", "images", "configs",
        "update", "version", "migrate-from-claudec", "--agentc-socks-network-v1",
      ]
      return !args.dropFirst().contains(where: { nonGUITokens.contains($0) })
    }

    static func writeUIPIDFile(pid: Int32 = getpid(), url: URL = uiPIDFileURL) {
      let dir = url.deletingLastPathComponent()
      try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
      try? "\(pid)\n".write(to: url, atomically: true, encoding: .utf8)
    }

    static func removeUIPIDFileIfOwned(pid: Int32 = getpid(), url: URL = uiPIDFileURL) {
      guard let raw = try? String(contentsOf: url, encoding: .utf8)
        .trimmingCharacters(in: .whitespacesAndNewlines),
        Int32(raw) == pid
      else {
        return
      }
      try? FileManager.default.removeItem(at: url)
    }

    @MainActor
    static var showsDockIcon: Bool {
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
    static func applyDockIconVisibility(_ enabled: Bool) {
      showsDockIcon = enabled
      let app = NSApplication.shared
      app.setActivationPolicy(enabled ? .regular : .accessory)
      if enabled {
        app.applicationIconImage = makeAppIcon()
      }
    }

    @MainActor
    static func runNative(
      title: String = "agentc",
      service: UIService,
      onClose: @escaping @Sendable () -> Void = {}
    ) {
      writeUIPIDFile()
      UserDefaults.standard.set("WhenScrolling", forKey: "AppleShowScrollBars")
      let app = NSApplication.shared
      app.setActivationPolicy(showsDockIcon ? .regular : .accessory)
      if showsDockIcon {
        app.applicationIconImage = makeAppIcon()
      }

      let delegate = UIWindowDelegate(
        title: title,
        service: service,
        onClose: onClose
      )
      app.mainMenu = delegate.buildMainMenu(appName: title)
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
  }

  @MainActor
  private final class UIWindowDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate,
    NSMenuDelegate, NSPopoverDelegate
  {
    private let title: String
    private let service: UIService
    private let model: NativeAppModel
    private let onClose: @Sendable () -> Void
    private var window: NSWindow?
    private var statusItem: NSStatusItem?
    private var statusPopover: NSPopover?
    private var scrollObserver: NSObjectProtocol?
    private var didClose = false

    private static let knownAgentLabels: [(id: String, name: String)] = [
      ("claude", "Claude Code"),
      ("codex", "Codex"),
      ("copilot", "GitHub Copilot"),
      ("agy", "Antigravity"),
    ]

    init(
      title: String,
      service: UIService,
      onClose: @escaping @Sendable () -> Void
    ) {
      self.title = title
      self.service = service
      self.model = NativeAppModel(service: service)
      self.onClose = onClose
      super.init()
    }

    private var prefersChinese: Bool {
      model.isChinese
    }

    private func label(zh: String, en: String) -> String {
      prefersChinese ? zh : en
    }

    func buildMainMenu(appName: String) -> NSMenu {
      let mainMenu = NSMenu()

      let appMenuItem = NSMenuItem()
      mainMenu.addItem(appMenuItem)
      let appMenu = NSMenu()
      let aboutItem = NSMenuItem(
        title: label(zh: "关于 \(appName)", en: "About \(appName)"),
        action: #selector(menuOpenAbout(_:)),
        keyEquivalent: ""
      )
      aboutItem.target = self
      appMenu.addItem(aboutItem)
      appMenu.addItem(.separator())

      let prefsItem = NSMenuItem(
        title: label(zh: "设置…", en: "Settings…"),
        action: #selector(menuOpenSettings(_:)),
        keyEquivalent: ","
      )
      prefsItem.target = self
      appMenu.addItem(prefsItem)
      appMenu.addItem(.separator())

      appMenu.addItem(
        withTitle: label(zh: "退出 \(appName)", en: "Quit \(appName)"),
        action: #selector(NSApplication.terminate(_:)),
        keyEquivalent: "q"
      )
      appMenuItem.submenu = appMenu

      let editMenuItem = NSMenuItem()
      mainMenu.addItem(editMenuItem)
      let editMenu = NSMenu(title: "Edit")
      editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
      editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
      editMenu.addItem(.separator())
      editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
      editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
      editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
      editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
      editMenuItem.submenu = editMenu

      let viewMenuItem = NSMenuItem()
      mainMenu.addItem(viewMenuItem)
      let viewMenu = NSMenu(title: label(zh: "视图", en: "View"))
      let navItems: [(zh: String, en: String, key: String, tag: Int)] = [
        ("工作台", "Home", "1", 0),
        ("AI 账号", "AI Accounts", "2", 4),
        ("防封网络", "Network Shield", "3", 5),
        ("实时流量与路由", "Live Traffic & Routing", "4", 2),
        ("历史用量与日志", "Usage & Audit Logs", "5", 3),
        ("底层沙箱进程", "Sandbox Processes", "6", 1),
      ]
      for (index, nav) in navItems.enumerated() {
        if index == 3 {
          viewMenu.addItem(.separator())
        }
        let item = NSMenuItem(
          title: label(zh: nav.zh, en: nav.en),
          action: #selector(menuSwitchRoute(_:)),
          keyEquivalent: nav.key
        )
        item.target = self
        item.tag = nav.tag
        viewMenu.addItem(item)
      }
      viewMenu.addItem(.separator())
      let refreshItem = NSMenuItem(
        title: label(zh: "刷新", en: "Refresh"),
        action: #selector(menuRefreshAll(_:)),
        keyEquivalent: "r"
      )
      refreshItem.target = self
      viewMenu.addItem(refreshItem)
      viewMenuItem.submenu = viewMenu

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

    func applicationDidFinishLaunching(_ notification: Notification) {
      logger.debug("UIWindow: launching native SwiftUI window")
      #if canImport(UserNotifications)
        ClaudeHostNotifier.startGUIHost()
      #endif
      DispatchQueue.global(qos: .utility).async {
        ProxySidecar.cleanupOrphanedSidecars()
      }
      setupStatusBarItem()
      installOverlayScrollerObserver()

      let contentRect = NSRect(x: 0, y: 0, width: 1060, height: 690)
      let hostingController = NSHostingController(rootView: NativeRootView(model: model))

      let window = NSWindow(
        contentRect: contentRect,
        styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
        backing: .buffered,
        defer: false
      )
      window.title = title
      window.titleVisibility = .hidden
      window.toolbarStyle = .unified
      window.titlebarAppearsTransparent = true
      window.titlebarSeparatorStyle = .none
      hostingController.sizingOptions = []
      window.contentViewController = hostingController
      window.contentMinSize = NSSize(width: 960, height: 620)
      window.minSize = NSSize(width: 960, height: 620)
      window.setContentSize(contentRect.size)
      window.delegate = self
      window.center()
      window.makeKeyAndOrderFront(nil)
      window.makeFirstResponder(nil)

      self.window = window
      model.setMainWindowVisible(true)
      NSApp.activate(ignoringOtherApps: true)
    }

    private func installOverlayScrollerObserver() {
      scrollObserver = NotificationCenter.default.addObserver(
        forName: NSScrollView.willStartLiveScrollNotification,
        object: nil,
        queue: .main
      ) { notification in
        guard let scrollView = notification.object as? NSScrollView else { return }
        MainActor.assumeIsolated {
          Self.configureOverlayScroller(on: scrollView)
        }
      }
    }

    private static func configureOverlayScroller(on scrollView: NSScrollView) {
      if scrollView.scrollerStyle != .overlay {
        scrollView.scrollerStyle = .overlay
      }
      if !scrollView.autohidesScrollers {
        scrollView.autohidesScrollers = true
      }
      if scrollView.hasVerticalScroller, !(scrollView.verticalScroller is ThinOverlayScroller) {
        let scroller = ThinOverlayScroller()
        scroller.scrollerStyle = .overlay
        scrollView.verticalScroller = scroller
      }
      if scrollView.hasHorizontalScroller, !(scrollView.horizontalScroller is ThinOverlayScroller) {
        let scroller = ThinOverlayScroller()
        scroller.scrollerStyle = .overlay
        scrollView.horizontalScroller = scroller
      }
    }

    func windowWillResize(_ sender: NSWindow, to frameSize: NSSize) -> NSSize {
      NSSize(
        width: max(frameSize.width, 960),
        height: max(frameSize.height, 620)
      )
    }

    private final class ThinOverlayScroller: NSScroller {
      override class var isCompatibleWithOverlayScrollers: Bool { true }

      override func drawKnobSlot(in slotRect: NSRect, highlight flag: Bool) {}

      override func drawKnob() {
        let knob = rect(for: .knob)
        guard !knob.isEmpty else { return }
        let isVertical = bounds.height >= bounds.width
        let pillRect: NSRect
        if isVertical {
          let width: CGFloat = 4.5
          let x = knob.maxX - width - 3
          pillRect = NSRect(x: x, y: knob.minY + 2, width: width, height: max(18, knob.height - 4))
        } else {
          let height: CGFloat = 4.5
          let y = knob.maxY - height - 3
          pillRect = NSRect(x: knob.minX + 2, y: y, width: max(18, knob.width - 4), height: height)
        }
        let path = NSBezierPath(roundedRect: pillRect, xRadius: 2.25, yRadius: 2.25)
        NSColor.labelColor.withAlphaComponent(0.24).setFill()
        path.fill()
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
      model.setMainWindowVisible(false)
      return false
    }

    func windowWillClose(_ notification: Notification) {
      model.setMainWindowVisible(false)
      if statusItem == nil {
        notifyClosed()
      }
    }

    func applicationWillTerminate(_ notification: Notification) {
      UIWindow.removeUIPIDFileIfOwned()
      if let scrollObserver {
        NotificationCenter.default.removeObserver(scrollObserver)
        self.scrollObserver = nil
      }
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
        button.target = self
        button.action = #selector(toggleStatusPopover(_:))
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
      }
      self.statusItem = item
    }

    @objc private func toggleStatusPopover(_ sender: Any?) {
      guard let button = statusItem?.button else { return }

      if let event = NSApp.currentEvent,
        event.type == .rightMouseUp || event.modifierFlags.contains(.control)
      {
        closeStatusPopover()
        let menu = NSMenu()
        rebuildStatusMenu(menu)
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height + 4), in: button)
        return
      }

      if let popover = statusPopover, popover.isShown {
        popover.performClose(sender)
        return
      }
      let popover = statusPopover ?? makeStatusPopover()
      self.statusPopover = popover
      model.setPopoverVisible(true)
      NSApp.activate(ignoringOtherApps: true)
      popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
      if let popWindow = popover.contentViewController?.view.window {
        popWindow.makeKey()
        popWindow.makeFirstResponder(nil)
      }
    }

    private func closeStatusPopover() {
      statusPopover?.performClose(nil)
    }

    private func makeStatusPopover() -> NSPopover {
      let popover = NSPopover()
      popover.behavior = .transient
      popover.animates = true
      popover.delegate = self
      let rootView = NativeMenuBarPopoverView(
        model: model,
        onOpenMainWindow: { [weak self] route in
          guard let self else { return }
          self.closeStatusPopover()
          if let route {
            self.model.route = route
          }
          self.showMainWindow()
          self.syncNativeState()
        },
        onOpenPreferences: { [weak self] in
          guard let self else { return }
          self.closeStatusPopover()
          self.showMainWindow()
          self.model.openPreferences(.general)
        },
        onPickWorkspace: { [weak self] in
          guard let self else { return }
          self.closeStatusPopover()
          self.menuPickWorkspace(nil)
        },
        onLaunchWorkspace: { [weak self] wsPath, mode, agentId in
          guard let self else { return }
          self.closeStatusPopover()
          self.launchWorkspaceFromPopover(workspacePath: wsPath, mode: mode, agentId: agentId)
        },
        onRestart: { [weak self] in
          self?.restartApp()
        },
        onQuit: {
          NSApp.terminate(nil)
        }
      )
      let hosting = NSHostingController(rootView: rootView)
      hosting.sizingOptions = .preferredContentSize
      popover.contentViewController = hosting
      return popover
    }

    func popoverDidClose(_ notification: Notification) {
      model.setMenuBarLiveRoutingVisible(false)
      model.setPopoverVisible(false)
    }

    private func restartApp() {
      closeStatusPopover()
      UIWindow.removeUIPIDFileIfOwned()
      let bundlePath = Bundle.main.bundlePath
      if bundlePath.hasSuffix(".app") {
        AppUpdater.relaunchGUIApp(at: URL(fileURLWithPath: bundlePath))
        return
      }
      let proc = Process()
      proc.executableURL = URL(fileURLWithPath: "/bin/sh")
      let execPath = CommandLine.arguments[0].replacingOccurrences(of: "'", with: "'\\''")
      let args = CommandLine.arguments.dropFirst().map {
        "'" + $0.replacingOccurrences(of: "'", with: "'\\''") + "'"
      }.joined(separator: " ")
      proc.arguments = ["-c", "sleep 0.35 && '\(execPath)' \(args) >/dev/null 2>&1 &"]
      proc.standardOutput = FileHandle.nullDevice
      proc.standardError = FileHandle.nullDevice
      try? proc.run()
      NSApp.terminate(nil)
    }

    private func launchWorkspaceFromPopover(
      workspacePath: String,
      mode: String,
      agentId: String? = nil
    ) {
      let svc = service
      Task {
        do {
          var configs: String? = nil
          if mode == "run", let agentId, !agentId.isEmpty {
            let project = try? svc.getProject(workspacePath: workspacePath)
            let base = project?.settings.agent?.configurations ?? []
            let knownIds = Set(Self.knownAgentLabels.map(\.id))
            var merged = base.filter { !knownIds.contains($0) && $0 != agentId }
            merged.append(agentId)
            configs = merged.joined(separator: ",")
          }
          let result = try await svc.launch(
            mode: mode,
            configurations: configs,
            workspacePath: workspacePath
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
        item.image = AgentBrandIcon.nsImage(for: agent.id, size: 15)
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

      let liveRoutingItem = NSMenuItem(
        title: label(zh: "实时路由", en: "Live Routing"),
        action: #selector(menuOpenLiveRouting(_:)),
        keyEquivalent: ""
      )
      liveRoutingItem.target = self
      menu.addItem(liveRoutingItem)

      let settingsItem = NSMenuItem(
        title: label(zh: "设置…", en: "Settings…"),
        action: #selector(menuOpenSettings(_:)),
        keyEquivalent: ","
      )
      settingsItem.target = self
      menu.addItem(settingsItem)

      let dockItem = NSMenuItem(
        title: label(zh: "在程序坞中显示图标", en: "Show Dock Icon"),
        action: #selector(menuToggleDockIcon(_:)),
        keyEquivalent: ""
      )
      dockItem.target = self
      dockItem.state = UIWindow.showsDockIcon ? .on : .off
      menu.addItem(dockItem)

      menu.addItem(.separator())

      let restartItem = NSMenuItem(
        title: label(zh: "重启 agentc", en: "Restart agentc"),
        action: #selector(menuRestartApp(_:)),
        keyEquivalent: ""
      )
      restartItem.target = self
      menu.addItem(restartItem)

      let quitItem = NSMenuItem(
        title: label(zh: "退出 agentc", en: "Quit agentc"),
        action: #selector(NSApplication.terminate(_:)),
        keyEquivalent: "q"
      )
      menu.addItem(quitItem)
    }

    @objc private func menuOpenSettings(_ sender: Any?) {
      showMainWindow()
      model.openPreferences(.general)
    }

    @objc private func menuOpenAbout(_ sender: Any?) {
      showMainWindow()
      model.openPreferences(.about)
    }

    @objc private func menuSwitchRoute(_ sender: NSMenuItem) {
      showMainWindow()
      switch sender.tag {
      case 0: model.route = .workspaces
      case 1: model.route = .sandboxes
      case 2: model.route = .routing
      case 3: model.route = .monitor
      case 4: model.route = .agents
      case 5: model.route = .proxy
      default: break
      }
    }

    @objc private func menuRefreshAll(_ sender: Any?) {
      Task { @MainActor in
        await model.refreshAll(showFeedback: true)
      }
    }

    @objc private func menuRestartApp(_ sender: Any?) {
      restartApp()
    }

    private func showMainWindow() {
      model.setMainWindowVisible(true)
      window?.makeKeyAndOrderFront(nil)
      NSApp.activate(ignoringOtherApps: true)
    }

    private func syncNativeState() {
      Task { @MainActor in
        await model.refreshAll(showFeedback: false)
      }
    }

    @objc private func menuOpenLiveRouting(_ sender: Any?) {
      model.openRouting(.live)
      showMainWindow()
      syncNativeState()
    }

    @objc private func menuShowWindow(_ sender: Any?) {
      showMainWindow()
      syncNativeState()
    }

    @objc private func menuToggleDockIcon(_ sender: Any?) {
      let next = !UIWindow.showsDockIcon
      let wasVisible = window?.isVisible == true
      model.setShowsDockIcon(next)
      if wasVisible {
        DispatchQueue.main.async { [weak self] in
          self?.showMainWindow()
        }
      }
    }

    @objc private func menuPickWorkspace(_ sender: Any?) {
      NSApp.activate(ignoringOtherApps: true)
      Task { @MainActor in
        if let folder = await UIWindow.pickFolder() {
          if (try? service.selectWorkspace(path: folder.path)) != nil {
            self.syncNativeState()
            self.showMainWindow()
          }
        }
      }
    }

    @objc private func menuLaunchTarget(_ sender: NSMenuItem) {
      guard let target = sender.representedObject as? MenuLaunchTarget else { return }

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
      let svc = service
      Task {
        do {
          let result = try await svc.launch(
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
      onClose()
    }
  }
#endif
