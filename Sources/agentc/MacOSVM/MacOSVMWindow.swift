#if os(macOS) && arch(arm64) && canImport(AppKit) && canImport(SwiftUI) && canImport(Virtualization)
  import AppKit
  import Darwin
  import Dispatch
  import Observation
  import SwiftUI
  import Virtualization

  /// `NSViewRepresentable` wrapper around Apple's `VZVirtualMachineView` for
  /// Metal-accelerated macOS guest display and keyboard/trackpad capture.
  @MainActor
  struct MacOSVMDisplayView: NSViewRepresentable {
    let virtualMachine: VZVirtualMachine

    func makeNSView(context: Context) -> VZVirtualMachineView {
      let view = VZVirtualMachineView()
      view.capturesSystemKeys = true
      view.automaticallyReconfiguresDisplay = true
      view.virtualMachine = virtualMachine
      return view
    }

    func updateNSView(_ nsView: VZVirtualMachineView, context: Context) {
      if nsView.virtualMachine !== virtualMachine {
        nsView.virtualMachine = virtualMachine
      }
      nsView.capturesSystemKeys = true
      nsView.automaticallyReconfiguresDisplay = true
    }
  }

  /// Observable view model bridging `MacOSVMSession` state into SwiftUI toolbar chrome.
  @MainActor
  @Observable
  final class MacOSVMWindowModel {
    let session: MacOSVMSession
    var runState: MacOSVMRunState
    var statusError: String?
    var isBusy: Bool = false

    private let onWindowShouldClose: @MainActor () -> Void

    init(
      session: MacOSVMSession,
      onWindowShouldClose: @escaping @MainActor () -> Void
    ) {
      self.session = session
      self.runState = session.state
      self.onWindowShouldClose = onWindowShouldClose
      session.onStateChange = { [weak self] newState in
        guard let self else { return }
        self.runState = newState
        if case .error(let msg) = newState {
          self.statusError = msg
        }
        if newState == .suspended || newState == .stopped {
          self.isBusy = false
          self.onWindowShouldClose()
        }
      }
    }

    func suspendAndSave() {
      guard !isBusy else { return }
      isBusy = true
      statusError = nil
      Task { @MainActor in
        do {
          try await session.suspendAndSave()
        } catch {
          statusError = error.localizedDescription
          isBusy = false
        }
      }
    }

    func requestShutdown() {
      guard !isBusy else { return }
      statusError = nil
      do {
        try session.requestShutdown()
      } catch {
        statusError = error.localizedDescription
      }
    }

    func forceStop() {
      guard !isBusy else { return }
      isBusy = true
      statusError = nil
      Task { @MainActor in
        await session.forceStop()
      }
    }
  }

  /// Native SwiftUI window content wrapping the macOS guest display with a
  /// compact status header (Profile, Proxy Route, Synthetic ECID) and instant
  /// Suspend & Save Snapshot / Shutdown controls.
  struct MacOSVMContainerView: View {
    @Bindable var model: MacOSVMWindowModel

    var body: some View {
      VStack(spacing: 0) {
        headerBar
        Divider()
        MacOSVMDisplayView(virtualMachine: model.session.virtualMachine)
          .frame(maxWidth: .infinity, maxHeight: .infinity)
          .background(Color.black)
      }
    }

    private var headerBar: some View {
      HStack(spacing: 10) {
        HStack(spacing: 6) {
          Circle()
            .fill(stateColor)
            .frame(width: 8, height: 8)
          Text(model.session.profile.profileName)
            .font(.system(size: 12, weight: .semibold))
          Text(model.runState.label)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(Color.primary.opacity(0.06), in: Capsule())

        Label(model.session.proxyRouteLabel, systemImage: "network")
          .font(.system(size: 11, weight: .medium, design: .monospaced))
          .foregroundStyle(.secondary)
          .lineLimit(1)

        Text("ECID \(model.session.ecidPrefix)")
          .font(.system(size: 11, weight: .medium, design: .monospaced))
          .foregroundStyle(.secondary)
          .padding(.horizontal, 7)
          .padding(.vertical, 3)
          .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 5))

        sharedFoldersPill

        if let error = model.statusError, !error.isEmpty {
          Text(error)
            .font(.system(size: 11))
            .foregroundStyle(.red)
            .lineLimit(1)
        }

        Spacer(minLength: 8)

        Button {
          model.suspendAndSave()
        } label: {
          Label("Suspend & Save", systemImage: "pause.circle.fill")
            .font(.system(size: 11, weight: .medium))
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.small)
        .disabled(model.isBusy || model.runState != .running)
        .help("Save VM state to disk (~1-2s instant resume next time) and free RAM + 2-VM slot")

        Menu {
          Button {
            model.requestShutdown()
          } label: {
            Label("Clean Shutdown", systemImage: "power")
          }
          Divider()
          Button(role: .destructive) {
            model.forceStop()
          } label: {
            Label("Force Power Off", systemImage: "bolt.slash")
          }
        } label: {
          Label("Power", systemImage: "power")
            .font(.system(size: 11, weight: .medium))
        }
        .menuStyle(.borderedButton)
        .controlSize(.small)
        .disabled(model.isBusy || model.runState != .running)
        .help("Shutdown or force power off the macOS guest")
      }
      .padding(.horizontal, 12)
      .padding(.vertical, 7)
      .background(.bar)
    }

    private var sharedFoldersPill: some View {
      let names = model.session.sharedDirectories.keys.sorted()
      let label: String = {
        if names.isEmpty { return "No Shared Folders" }
        if names.count == 1 { return "My Shared Files: \(names[0])" }
        return "My Shared Files: \(names.count) folders"
      }()
      let tooltip: String = {
        if names.isEmpty {
          return "Pure isolation: no host directories are mounted in this VM."
        }
        return names
          .map { name in
            let hostPath = model.session.sharedDirectories[name]?.path ?? ""
            return "/Volumes/My Shared Files/\(name)  ←  \(hostPath)"
          }
          .joined(separator: "\n")
      }()
      return Label(label, systemImage: names.isEmpty ? "lock.shield" : "folder")
        .font(.system(size: 11, weight: .medium))
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 5))
        .help(tooltip)
    }

    private var stateColor: Color {
      switch model.runState {
      case .running: return .green
      case .starting, .suspending, .stopping: return .orange
      case .suspended: return .blue
      case .error: return .red
      case .idle, .stopped: return .gray
      }
    }
  }

  /// Presents and manages the native `NSWindow` for a Tier 4 macOS VM session.
  @MainActor
  final class MacOSVMWindowController: NSObject, NSWindowDelegate {
    private let session: MacOSVMSession
    private let stopAppOnClose: Bool
    private var window: NSWindow?
    private var model: MacOSVMWindowModel?
    private var suspendSignalSource: (any DispatchSourceSignal)?
    private var terminateSignalSource: (any DispatchSourceSignal)?
    private var isClosing = false

    init(session: MacOSVMSession, stopAppOnClose: Bool) {
      self.session = session
      self.stopAppOnClose = stopAppOnClose
      super.init()
    }

    func show(allowResume: Bool) {
      let model = MacOSVMWindowModel(session: session) { [weak self] in
        self?.finishAndCloseWindow()
      }
      self.model = model

      let contentWidth = max(960, min(1440, session.profile.displayWidth / 2))
      let contentHeight = max(600, min(900, session.profile.displayHeight / 2 + 40))

      let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: contentWidth, height: contentHeight),
        styleMask: [.titled, .closable, .miniaturizable, .resizable],
        backing: .buffered,
        defer: false
      )
      window.title = "agentc macOS VM — \(session.profile.profileName)"
      window.minSize = NSSize(width: 800, height: 540)
      window.center()
      window.delegate = self
      window.isReleasedWhenClosed = false
      window.contentViewController = NSHostingController(rootView: MacOSVMContainerView(model: model))
      self.window = window

      installSuspendSignalHandler()

      window.makeKeyAndOrderFront(nil)
      NSApplication.shared.activate(ignoringOtherApps: true)

      Task { @MainActor [weak self] in
        guard let self else { return }
        do {
          try await self.session.startOrResume(allowResume: allowResume)
        } catch {
          self.model?.statusError = error.localizedDescription
          self.model?.runState = .error(error.localizedDescription)
        }
      }
    }

    /// Handles `SIGUSR1` (snapshot-suspend) and `SIGTERM` (force power off)
    /// so external CLI or GUI actions can control a running VM window cleanly.
    private func installSuspendSignalHandler() {
      Darwin.signal(SIGUSR1, SIG_IGN)
      let source = DispatchSource.makeSignalSource(signal: SIGUSR1, queue: .main)
      source.setEventHandler { [weak self] in
        MainActor.assumeIsolated {
          self?.model?.suspendAndSave()
        }
      }
      source.resume()
      suspendSignalSource = source

      Darwin.signal(SIGTERM, SIG_IGN)
      let termSource = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
      termSource.setEventHandler { [weak self] in
        MainActor.assumeIsolated {
          self?.model?.forceStop()
        }
      }
      termSource.resume()
      terminateSignalSource = termSource
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
      guard !isClosing else { return true }
      if session.state == .running || session.virtualMachine.state == .running {
        // Closing the window while running automatically triggers snapshot-suspend
        // so work is preserved and the 2-VM slot + proxy sidecar are released cleanly.
        model?.suspendAndSave()
        return false
      }
      Task { @MainActor [weak self] in
        guard let self else { return }
        await self.session.forceStop()
        self.finishAndCloseWindow()
      }
      return false
    }

    func windowWillClose(_ notification: Notification) {
      suspendSignalSource?.cancel()
      suspendSignalSource = nil
      terminateSignalSource?.cancel()
      terminateSignalSource = nil
      if stopAppOnClose {
        NSApplication.shared.stop(nil)
        // Post a dummy event to wake up NSApplication's run loop immediately.
        let event = NSEvent.otherEvent(
          with: .applicationDefined,
          location: .zero,
          modifierFlags: [],
          timestamp: 0,
          windowNumber: 0,
          context: nil,
          subtype: 0,
          data1: 0,
          data2: 0
        )
        if let event {
          NSApplication.shared.postEvent(event, atStart: true)
        }
      }
    }

    private func finishAndCloseWindow() {
      guard !isClosing else { return }
      isClosing = true
      suspendSignalSource?.cancel()
      suspendSignalSource = nil
      terminateSignalSource?.cancel()
      terminateSignalSource = nil
      window?.close()
    }
  }

  /// Entrypoints for presenting a Tier 4 macOS VM window either standalone from
  /// the CLI or inside an already-running `agentc` macOS UI process.
  enum MacOSVMWindow {
    /// Opens a VM window inside an already-running AppKit application.
    @MainActor
    @discardableResult
    static func openWindow(
      session: MacOSVMSession,
      allowResume: Bool = true
    ) -> MacOSVMWindowController {
      let controller = MacOSVMWindowController(session: session, stopAppOnClose: false)
      controller.show(allowResume: allowResume)
      return controller
    }

    /// Runs a standalone AppKit event loop on the raw OS main thread (Thread 0, BEFORE
    /// `dispatchMain()`) for `agentc macos-vm start <profile>`. Prepares the VM session
    /// asynchronously while pumping AppKit events, then presents the VM window until
    /// suspend or shutdown.
    @MainActor
    static func runStandaloneOnMainThread(options: MacOSVMLaunchOptions) throws {
      let app = NSApplication.shared
      app.setActivationPolicy(.regular)
      app.applicationIconImage = UIWindow.makeAppIcon()
      if app.mainMenu == nil {
        app.mainMenu = buildMinimalMenu(appName: "agentc macOS VM")
      }

      @MainActor
      final class LaunchState {
        var controller: MacOSVMWindowController?
        var startupError: (any Error)?
      }
      let launchState = LaunchState()

      Task { @MainActor in
        do {
          let session = try await MacOSVMRuntime.prepareSession(options)
          let controller = MacOSVMWindowController(session: session, stopAppOnClose: true)
          launchState.controller = controller
          controller.show(allowResume: options.allowResume)
        } catch {
          launchState.startupError = error
          app.stop(nil)
          if let wakeup = NSEvent.otherEvent(
            with: .applicationDefined,
            location: .zero,
            modifierFlags: [],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            subtype: 0,
            data1: 0,
            data2: 0
          ) {
            app.postEvent(wakeup, atStart: true)
          }
        }
      }

      app.run()
      launchState.controller = nil
      if let startupError = launchState.startupError {
        throw startupError
      }
    }

    /// Runs a standalone AppKit event loop for `agentc macos-vm start <profile>`
    /// until the VM suspends or shuts down.
    @MainActor
    static func runStandalone(
      session: MacOSVMSession,
      allowResume: Bool = true
    ) {
      let app = NSApplication.shared
      app.setActivationPolicy(.regular)
      app.applicationIconImage = UIWindow.makeAppIcon()
      if app.mainMenu == nil {
        app.mainMenu = buildMinimalMenu(appName: "agentc macOS VM")
      }
      let controller = MacOSVMWindowController(session: session, stopAppOnClose: true)
      controller.show(allowResume: allowResume)
      withExtendedLifetime(controller) {
        app.run()
      }
    }

    @MainActor
    private static func buildMinimalMenu(appName: String) -> NSMenu {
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
      return mainMenu
    }
  }
#endif
