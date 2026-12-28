#if os(macOS) && arch(arm64) && canImport(AppKit) && canImport(SwiftUI) && canImport(Virtualization)
  import AppKit
  import Carbon.HIToolbox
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
    var onViewReady: ((VZVirtualMachineView) -> Void)?

    func makeNSView(context: Context) -> VZVirtualMachineView {
      let view = VZVirtualMachineView()
      view.capturesSystemKeys = true
      view.automaticallyReconfiguresDisplay = true
      view.virtualMachine = virtualMachine
      onViewReady?(view)
      return view
    }

    func updateNSView(_ nsView: VZVirtualMachineView, context: Context) {
      if nsView.virtualMachine !== virtualMachine {
        nsView.virtualMachine = virtualMachine
      }
      nsView.capturesSystemKeys = true
      nsView.automaticallyReconfiguresDisplay = true
      onViewReady?(nsView)
    }
  }

  /// Observable view model bridging `MacOSVMSession` state into SwiftUI toolbar chrome.
  @MainActor
  @Observable
  final class MacOSVMWindowModel {
    let session: MacOSVMSession
    var runState: MacOSVMRunState
    var statusError: String?
    var statusNotice: String?
    var isBusy: Bool = false
    var isTypingClipboard: Bool = false
    weak var vmView: VZVirtualMachineView?

    private let onWindowShouldClose: @MainActor () -> Void
    private var noticeClearTask: Task<Void, Never>?
    private var typingTask: Task<Void, Never>?

    var clipboardBridge: MacOSVMClipboardBridge {
      session.clipboardBridge
    }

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
          self.typingTask?.cancel()
          self.onWindowShouldClose()
        }
      }
    }

    func showNotice(_ text: String) {
      statusNotice = text
      noticeClearTask?.cancel()
      noticeClearTask = Task { @MainActor [weak self] in
        try? await Task.sleep(for: .seconds(4))
        guard !Task.isCancelled else { return }
        if self?.statusNotice == text {
          self?.statusNotice = nil
        }
      }
    }

    /// Sends the host clipboard's ASCII text directly into the macOS guest as virtual
    /// USB HID keystrokes (zero guest install required — works in password boxes too).
    func typeHostClipboardASCII() {
      guard !isTypingClipboard else { return }
      guard let text = NSPasteboard.general.string(forType: .string), !text.isEmpty else {
        showNotice("宿主机剪贴板为空")
        return
      }
      let (strokes, skipped) = MacOSVMKeystrokeMapper.plan(for: text)
      guard !strokes.isEmpty else {
        showNotice("含纯中文/非英文字符，请用「剪贴板 → 推送/双向同步」")
        return
      }
      typeKeystrokes(
        strokes,
        label: skipped > 0
          ? "已键入 \(strokes.count) 个英文字符（跳过 \(skipped) 个中文字符，中文请用剪贴板同步）"
          : "已键入 \(strokes.count) 个字符"
      )
    }

    /// Types the short guest LaunchAgent installer command into the focused Terminal window.
    func typeGuestClipboardInstaller() {
      guard !isTypingClipboard else { return }
      let cmd = MacOSVMClipboardWire.guestToolsInstallCommand
      let (strokes, _) = MacOSVMKeystrokeMapper.plan(for: cmd)
      typeKeystrokes(
        strokes,
        perKeyDelayMs: 12,
        label: "已键入安装命令（也可直接在访达 My Shared Files/agentc-tools 双击安装）"
      )
    }

    func copyGuestInstallerCommand() {
      let cmd = MacOSVMClipboardWire.guestToolsInstallCommand.trimmingCharacters(in: .newlines)
      let pb = NSPasteboard.general
      pb.clearContents()
      pb.setString(cmd, forType: .string)
      showNotice("已复制安装命令到宿主机剪贴板")
    }

    func pushClipboardOverVsock() {
      _ = clipboardBridge.pushHostClipboardOnce()
      if let note = clipboardBridge.lastTransferNote {
        showNotice(note)
      }
    }

    func toggleAutoClipboardSync() {
      let next = !clipboardBridge.autoSyncEnabled
      clipboardBridge.setAutoSync(next)
      showNotice(
        next
          ? (clipboardBridge.isGuestHelperConnected
            ? "双向剪贴板同步已开启（支持中文 ⌘C / ⌘V）"
            : "同步已开启，请先在虚拟 Mac 终端安装助手")
          : "双向剪贴板同步已关闭（隐私隔离）"
      )
    }

    /// macOS `VZVirtualMachineView` checks `NX_DEVICELSHIFTKEYMASK` (0x02) together with
    /// `NSEvent.ModifierFlags.shift` (0x20000) to emit USB HID Left-Shift (Usage 0xE1) to the guest.
    private static let leftShiftFlags = NSEvent.ModifierFlags(
      rawValue: NSEvent.ModifierFlags.shift.rawValue | 0x0000_0002
    )

    private func typeKeystrokes(
      _ strokes: [MacOSVMKeystroke],
      perKeyDelayMs: UInt64 = 12,
      label: String
    ) {
      guard let view = vmView, let window = view.window else {
        showNotice("请先点击虚拟 Mac 画面聚焦光标")
        return
      }
      isTypingClipboard = true
      statusNotice = "正在键入 (\(strokes.count) 字符)…"
      window.makeKeyAndOrderFront(nil)
      window.makeFirstResponder(view)

      typingTask?.cancel()
      typingTask = Task { @MainActor [weak self, weak view, weak window] in
        defer {
          Task { @MainActor [weak self] in
            self?.isTypingClipboard = false
          }
        }
        // Brief pause so guest window focus settles before sending HID events.
        try? await Task.sleep(for: .milliseconds(100))
        var shiftHeld = false
        defer {
          if shiftHeld, let view, let window {
            Self.postShiftFlags(down: false, to: view, windowNumber: window.windowNumber)
          }
        }

        for stroke in strokes {
          guard !Task.isCancelled, let view, let window else { return }
          let winNum = window.windowNumber
          if stroke.shift != shiftHeld {
            Self.postShiftFlags(down: stroke.shift, to: view, windowNumber: winNum)
            shiftHeld = stroke.shift
            try? await Task.sleep(for: .milliseconds(16))
          }
          let ts = ProcessInfo.processInfo.systemUptime
          let mods: NSEvent.ModifierFlags = stroke.shift ? Self.leftShiftFlags : []
          if let down = NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: mods,
            timestamp: ts,
            windowNumber: winNum,
            context: nil,
            characters: stroke.characters,
            charactersIgnoringModifiers: stroke.unshifted,
            isARepeat: false,
            keyCode: stroke.keyCode
          ) {
            view.keyDown(with: down)
          }
          try? await Task.sleep(for: .milliseconds(5))
          if let up = NSEvent.keyEvent(
            with: .keyUp,
            location: .zero,
            modifierFlags: mods,
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: winNum,
            context: nil,
            characters: stroke.characters,
            charactersIgnoringModifiers: stroke.unshifted,
            isARepeat: false,
            keyCode: stroke.keyCode
          ) {
            view.keyUp(with: up)
          }
          try? await Task.sleep(for: .milliseconds(Int64(perKeyDelayMs)))
        }
        if shiftHeld, let view, let window {
          try? await Task.sleep(for: .milliseconds(12))
          Self.postShiftFlags(down: false, to: view, windowNumber: window.windowNumber)
          shiftHeld = false
        }
        self?.showNotice(label)
      }
    }

    private static func postShiftFlags(
      down: Bool,
      to view: VZVirtualMachineView,
      windowNumber: Int
    ) {
      if let ev = NSEvent.keyEvent(
        with: .flagsChanged,
        location: .zero,
        modifierFlags: down ? Self.leftShiftFlags : [],
        timestamp: ProcessInfo.processInfo.systemUptime,
        windowNumber: windowNumber,
        context: nil,
        characters: "",
        charactersIgnoringModifiers: "",
        isARepeat: false,
        keyCode: UInt16(kVK_Shift)
      ) {
        view.flagsChanged(with: ev)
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
    @State private var showClipboardPopover = false

    var body: some View {
      VStack(spacing: 0) {
        headerBar
        Divider()
        MacOSVMDisplayView(virtualMachine: model.session.virtualMachine) { view in
          model.vmView = view
        }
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
        } else if let notice = model.statusNotice, !notice.isEmpty {
          Text(notice)
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }

        Spacer(minLength: 8)

        Button {
          model.typeHostClipboardASCII()
        } label: {
          Label(
            model.isTypingClipboard ? "键入中…" : "键入剪贴板",
            systemImage: "keyboard"
          )
          .font(.system(size: 11, weight: .medium))
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .disabled(model.isBusy || model.isTypingClipboard || model.runState != .running)
        .help("无需安装助手：将宿主机剪贴板中的英文/密码/网址直接输入到虚拟 Mac 当前光标位置")

        Button {
          showClipboardPopover.toggle()
        } label: {
          HStack(spacing: 5) {
            Circle()
              .fill(
                model.clipboardBridge.isGuestHelperConnected
                  ? (model.clipboardBridge.autoSyncEnabled ? Color.green : Color.blue)
                  : Color.gray.opacity(0.6)
              )
              .frame(width: 6, height: 6)
            Label(
              model.clipboardBridge.autoSyncEnabled ? "剪贴板 · 同步开" : "剪贴板",
              systemImage: "doc.on.clipboard"
            )
            .font(.system(size: 11, weight: .medium))
          }
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .disabled(model.isBusy || model.runState != .running)
        .popover(isPresented: $showClipboardPopover, arrowEdge: .bottom) {
          MacOSVMClipboardPopoverView(model: model)
        }
        .help("基于隔离 vsock 总线的全中文剪贴板推送与双向同步（默认关闭以防偷读）")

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

  /// Native macOS popover card for the Tier 4 VM's isolated `vsock` clipboard bridge
  /// and one-click Finder installer guide.
  private struct MacOSVMClipboardPopoverView: View {
    @Bindable var model: MacOSVMWindowModel

    private var isConnected: Bool {
      model.clipboardBridge.isGuestHelperConnected
    }

    var body: some View {
      VStack(alignment: .leading, spacing: 12) {
        HStack(spacing: 8) {
          Image(systemName: "doc.on.clipboard.fill")
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(isConnected ? .green : .secondary)

          VStack(alignment: .leading, spacing: 1) {
            Text("剪贴板桥接")
              .font(.system(size: 13, weight: .semibold))
            Text("经隔离 vsock 内存总线传输，不经过网络")
              .font(.system(size: 11))
              .foregroundStyle(.secondary)
          }

          Spacer()

          Text(isConnected ? "已连接" : "待启用")
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(isConnected ? .green : .secondary)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(
              (isConnected ? Color.green : Color.primary).opacity(0.12),
              in: Capsule()
            )
        }

        Divider()

        if isConnected {
          Button {
            model.pushClipboardOverVsock()
          } label: {
            Label("推送当前剪贴板到虚拟 Mac（支持中文）", systemImage: "arrow.down.doc.fill")
              .frame(maxWidth: .infinity)
          }
          .buttonStyle(.borderedProminent)
          .controlSize(.regular)

          Toggle(
            isOn: Binding(
              get: { model.clipboardBridge.autoSyncEnabled },
              set: { next in
                if next != model.clipboardBridge.autoSyncEnabled {
                  model.toggleAutoClipboardSync()
                }
              }
            )
          ) {
            VStack(alignment: .leading, spacing: 2) {
              Text("双向自动同步 (⌘C / ⌘V)")
                .font(.system(size: 12, weight: .medium))
              Text("默认关闭以防止虚拟机后台读取宿主机剪贴板")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
            }
          }
          .toggleStyle(.switch)
          .controlSize(.small)
        } else {
          VStack(alignment: .leading, spacing: 8) {
            Text("首次启用全中文双向剪贴板（仅需 1 次，无需开终端）：")
              .font(.system(size: 11, weight: .medium))

            VStack(alignment: .leading, spacing: 6) {
              stepRow("1", "在虚拟 Mac 打开访达 → 位置 → My Shared Files → agentc-tools")
              stepRow("2", "双击「Enable Clipboard Sync.app（启用剪贴板同步）」，弹窗点「好」即可")
            }
            .padding(9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))

            HStack(spacing: 6) {
              ProgressView()
                .controlSize(.mini)
              Text("等待助手连接，启用后这里会自动变绿…")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            }

            Toggle(
              isOn: Binding(
                get: { model.clipboardBridge.autoSyncEnabled },
                set: { next in
                  if next != model.clipboardBridge.autoSyncEnabled {
                    model.toggleAutoClipboardSync()
                  }
                }
              )
            ) {
              Text("连接后自动开启双向同步 (⌘C / ⌘V)")
                .font(.system(size: 11))
            }
            .toggleStyle(.checkbox)
            .controlSize(.small)
          }
        }

        if let note = model.clipboardBridge.lastTransferNote, !note.isEmpty {
          Text(note)
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .lineLimit(2)
        }

        Divider()

        HStack {
          Button {
            model.typeHostClipboardASCII()
          } label: {
            Label("免安装：虚拟键盘键入英文/密码", systemImage: "keyboard")
              .font(.system(size: 11))
          }
          .buttonStyle(.link)
          .disabled(model.isTypingClipboard)

          Spacer()
        }
      }
      .padding(14)
      .frame(width: 320)
    }

    private func stepRow(_ num: String, _ text: String) -> some View {
      HStack(alignment: .top, spacing: 6) {
        Text(num)
          .font(.system(size: 10, weight: .bold))
          .foregroundStyle(.white)
          .frame(width: 16, height: 16)
          .background(Color.accentColor, in: Circle())
        Text(text)
          .font(.system(size: 11))
          .fixedSize(horizontal: false, vertical: true)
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
