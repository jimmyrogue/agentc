#if os(macOS) && canImport(AppKit) && canImport(SwiftUI) && canImport(WebKit) && canImport(Network)
  import AppKit
  import Foundation
  import Network
  import Observation
  import SwiftUI
  import WebKit

  /// Native macOS 15 isolated OAuth sign-in WebView.
  ///
  /// Uses an ephemeral `WKWebsiteDataStore.nonPersistent()` (zero shared host Safari/system
  /// cookies) bound to a fail-closed `Network.ProxyConfiguration(httpCONNECTProxy:)` targeting
  /// `127.0.0.1:<httpProxyPort>` with `allowFailover = false`, ensuring login traffic can
  /// never leak over the host's direct IP.
  ///
  /// Intercepts `claude://`, `claude-cli://`, and `http://127.0.0.1:<port>/callback` /
  /// `http://localhost:<port>/callback` navigations so deep-links are delivered directly to
  /// `targetPID` via `LocalOAuthBrokerServer.deliverDeepLinkURL` and loopback callbacks are
  /// delivered cleanly without hitting the proxy SSRF filter.
  struct InAppOAuthWebView: View {
    static let standaloneFlag = "--_oauth-webview"

    enum NavigationInterception: Equatable, Sendable {
      case allow
      case deepLink(URL)
      case loopbackCallback(URL)
    }

    @MainActor
    @Observable
    final class WebViewState {
      var currentURL: URL
      var isLoading: Bool = true
      var estimatedProgress: Double = 0.0
      var canGoBack: Bool = false
      var lastErrorMessage: String?
      var statusBanner: String?
      fileprivate weak var webView: WKWebView?

      init(initialURL: URL) {
        self.currentURL = initialURL
      }

      func goBack() {
        webView?.goBack()
      }

      func reload() {
        lastErrorMessage = nil
        webView?.reload()
      }
    }

    let initialURL: URL
    let httpProxyPort: UInt16
    let locale: String
    let targetPID: pid_t?
    let autoForwardLoopbackCallback: Bool
    let onCallbackURL: (@MainActor (URL) -> Void)?
    let onCancel: (@MainActor () -> Void)?

    @State private var webState: WebViewState

    init(
      initialURL: URL,
      httpProxyPort: UInt16,
      locale: String = "en_US.UTF-8",
      targetPID: pid_t? = nil,
      autoForwardLoopbackCallback: Bool = true,
      onCallbackURL: (@MainActor (URL) -> Void)? = nil,
      onCancel: (@MainActor () -> Void)? = nil
    ) {
      self.initialURL = initialURL
      self.httpProxyPort = httpProxyPort
      self.locale = locale
      self.targetPID = targetPID
      self.autoForwardLoopbackCallback = autoForwardLoopbackCallback
      self.onCallbackURL = onCallbackURL
      self.onCancel = onCancel
      self._webState = State(initialValue: WebViewState(initialURL: initialURL))
    }

    /// Creates a hardened, non-persistent `WKWebViewConfiguration` whose network traffic is
    /// strictly pinned to `127.0.0.1:<httpProxyPort>` with `allowFailover = false`.
    @MainActor
    static func makeIsolatedConfiguration(
      httpProxyPort: UInt16,
      locale: String = "en_US.UTF-8"
    ) -> WKWebViewConfiguration {
      let configuration = WKWebViewConfiguration()
      let dataStore = WKWebsiteDataStore.nonPersistent()

      if httpProxyPort > 0, let port = NWEndpoint.Port(rawValue: httpProxyPort) {
        var proxyConfig = ProxyConfiguration(
          httpCONNECTProxy: NWEndpoint.hostPort(host: "127.0.0.1", port: port)
        )
        proxyConfig.allowFailover = false
        dataStore.proxyConfigurations = [proxyConfig]
      }

      configuration.websiteDataStore = dataStore
      configuration.defaultWebpagePreferences.allowsContentJavaScript = true
      configuration.preferences.isElementFullscreenEnabled = false

      let bcp47 = bcp47LanguageTag(from: locale)
      if !bcp47.isEmpty {
        let escaped = bcp47
          .replacingOccurrences(of: "\\", with: "\\\\")
          .replacingOccurrences(of: "'", with: "\\'")
        let langScriptSource = """
          (() => {
            try {
              const lang = '\(escaped)';
              Object.defineProperty(Navigator.prototype, 'language', {
                get: () => lang,
                configurable: true
              });
              Object.defineProperty(Navigator.prototype, 'languages', {
                get: () => Object.freeze([lang]),
                configurable: true
              });
            } catch (_) {}
          })();
          """
        let userScript = WKUserScript(
          source: langScriptSource,
          injectionTime: .atDocumentStart,
          forMainFrameOnly: false
        )
        configuration.userContentController.addUserScript(userScript)
      }

      return configuration
    }

    /// Classifies whether an outgoing navigation should proceed normally inside the proxied
    /// `WKWebView`, be intercepted as a custom deep-link (`claude://`, `claude-cli://`), or
    /// be intercepted as a loopback OAuth callback (`http://127.0.0.1:<port>/callback`,
    /// `http://localhost:<port>/callback`).
    static func classifyNavigationURL(_ url: URL) -> NavigationInterception {
      let scheme = url.scheme?.lowercased() ?? ""
      if scheme == "claude" || scheme == "claude-cli" {
        return .deepLink(url)
      }
      if scheme == "http",
        let host = url.host?.lowercased(),
        host == "127.0.0.1" || host == "localhost",
        url.port != nil
      {
        let path = url.path.lowercased()
        if path == "/callback" || path.hasPrefix("/callback/") || path.contains("/callback") {
          return .loopbackCallback(url)
        }
      }
      return .allow
    }

    /// Converts a POSIX locale (e.g. `en_US.UTF-8`) into a BCP-47 language tag (`en-US`).
    static func bcp47LanguageTag(from posixLocale: String) -> String {
      let trimmed = posixLocale.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !trimmed.isEmpty else { return "en-US" }
      let withoutEncoding = trimmed.split(separator: ".", maxSplits: 1).first.map(String.init) ?? trimmed
      let withoutModifier = withoutEncoding.split(separator: "@", maxSplits: 1).first.map(String.init) ?? withoutEncoding
      let upper = withoutModifier.uppercased()
      if upper == "C" || upper == "POSIX" {
        return "en-US"
      }
      let normalized = withoutModifier.replacingOccurrences(of: "_", with: "-")
      return normalized.isEmpty ? "en-US" : normalized
    }

    var body: some View {
      VStack(spacing: 0) {
        headerBar
        if webState.isLoading {
          ProgressView(value: min(max(webState.estimatedProgress, 0.08), 1.0))
            .progressViewStyle(.linear)
            .tint(NativePalette.accent)
            .frame(height: 2)
        } else {
          NativeDivider()
        }

        if let banner = webState.statusBanner {
          HStack(spacing: 8) {
            PhosphorIcon(.shieldCheck, size: .sm)
              .foregroundStyle(NativePalette.success)
            Text(banner)
              .font(.ui(.callout, .medium))
              .foregroundStyle(NativePalette.textPrimary)
            Spacer()
          }
          .padding(.horizontal, 12)
          .padding(.vertical, 8)
          .background(NativePalette.success.opacity(0.12))
          NativeDivider()
        }

        if let err = webState.lastErrorMessage {
          HStack(spacing: 8) {
            PhosphorIcon(.warning, size: .sm)
              .foregroundStyle(NativePalette.danger)
            Text(err)
              .font(.ui(.callout))
              .foregroundStyle(NativePalette.textPrimary)
              .lineLimit(2)
            Spacer()
            Button("Retry") {
              webState.reload()
            }
            .controlSize(.small)
          }
          .padding(.horizontal, 12)
          .padding(.vertical, 8)
          .background(NativePalette.danger.opacity(0.12))
          NativeDivider()
        }

        IsolatedWKWebViewRepresentable(
          initialURL: initialURL,
          httpProxyPort: httpProxyPort,
          locale: locale,
          targetPID: targetPID,
          autoForwardLoopbackCallback: autoForwardLoopbackCallback,
          webState: webState,
          onCallbackURL: onCallbackURL
        )
      }
      .frame(minWidth: 460, minHeight: 580)
    }

    private var headerBar: some View {
      HStack(spacing: 8) {
        HStack(spacing: 4) {
          Button {
            webState.goBack()
          } label: {
            PhosphorIcon(.caretLeft, size: .sm)
          }
          .buttonStyle(.borderless)
          .disabled(!webState.canGoBack)
          .help("Back")

          Button {
            webState.reload()
          } label: {
            PhosphorIcon(.arrowsClockwise, size: .sm)
          }
          .buttonStyle(.borderless)
          .help("Reload")
        }

        HStack(spacing: 6) {
          PhosphorIcon(.shield, size: .xs)
            .foregroundStyle(NativePalette.textSecondary)
          Text(webState.currentURL.host ?? webState.currentURL.absoluteString)
            .font(.ui(.callout, .medium, mono: true))
            .foregroundStyle(NativePalette.textPrimary)
            .lineLimit(1)
            .truncationMode(.middle)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(
          NativePalette.surfaceSubtle,
          in: RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
        )

        Spacer(minLength: 8)

        HStack(spacing: 4) {
          PhosphorIcon(.shieldCheck, size: .xs)
          Text("127.0.0.1:\(httpProxyPort) · Fail-Closed")
            .font(.ui(.subheadline, .semibold, mono: true))
        }
        .foregroundStyle(NativePalette.success)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(NativePalette.success.opacity(0.12), in: Capsule())
        .help("Ephemeral session pinned to proxy 127.0.0.1:\(httpProxyPort) with allowFailover = false")

        if let onCancel {
          Button("Cancel") {
            onCancel()
          }
          .controlSize(.small)
        }
      }
      .padding(.horizontal, 12)
      .padding(.vertical, 8)
      .background(NativePalette.surface)
    }

    // MARK: - Standalone CLI Entrypoint

    /// Launches a standalone native macOS window hosting `InAppOAuthWebView` so CLI sessions
    /// (`agentc --_oauth-webview ...`) can complete OAuth sign-in without `agentc.app` running.
    /// Returns `0` when an OAuth callback was intercepted, or `1` if cancelled/closed.
    nonisolated static func runStandaloneOAuthWindow(
      url: URL,
      httpProxyPort: UInt16,
      locale: String = "en_US.UTF-8",
      targetPID: pid_t? = nil
    ) -> Int32 {
      let executeOnMain: @MainActor () -> Int32 = {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        installMinimalEditMenu(on: app)

        @MainActor
        final class CompletionBox {
          var completed = false
        }
        let completion = CompletionBox()
        let controller = InAppOAuthWindowController(
          initialURL: url,
          httpProxyPort: httpProxyPort,
          locale: locale,
          targetPID: targetPID,
          autoForwardLoopbackCallback: true
        ) { callbackURL in
          completion.completed = (callbackURL != nil)
          app.stop(nil)
          let wakeup = NSEvent.otherEvent(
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
          if let wakeup {
            app.postEvent(wakeup, atStart: true)
          }
        }

        controller.showWindow(nil)
        controller.window?.makeKeyAndOrderFront(nil)
        app.activate(ignoringOtherApps: true)
        app.run()
        controller.close()
        return completion.completed ? 0 : 1
      }

      if Thread.isMainThread {
        return MainActor.assumeIsolated { executeOnMain() }
      }
      return DispatchQueue.main.sync {
        MainActor.assumeIsolated { executeOnMain() }
      }
    }

    /// Parses CLI arguments after `--_oauth-webview`:
    /// `<url> <httpProxyPort> [locale] [targetPID]`
    /// or `--url <url> --proxy-port <port> [--locale <locale>] [--target-pid <pid>]`.
    nonisolated static func runStandaloneOAuthCLI(arguments: [String]) -> Int32 {
      var rawURL: String?
      var portValue: UInt16?
      var locale = "en_US.UTF-8"
      var targetPID: pid_t?

      if arguments.contains(where: { $0.hasPrefix("--") }) {
        var i = 0
        while i < arguments.count {
          let arg = arguments[i]
          switch arg {
          case "--url":
            if i + 1 < arguments.count { rawURL = arguments[i + 1]; i += 2 } else { i += 1 }
          case "--proxy-port":
            if i + 1 < arguments.count {
              portValue = UInt16(arguments[i + 1])
              i += 2
            } else {
              i += 1
            }
          case "--locale":
            if i + 1 < arguments.count { locale = arguments[i + 1]; i += 2 } else { i += 1 }
          case "--target-pid":
            if i + 1 < arguments.count {
              targetPID = pid_t(arguments[i + 1])
              i += 2
            } else {
              i += 1
            }
          default:
            i += 1
          }
        }
      } else {
        if arguments.count >= 1 { rawURL = arguments[0] }
        if arguments.count >= 2 { portValue = UInt16(arguments[1]) }
        if arguments.count >= 3, !arguments[2].isEmpty { locale = arguments[2] }
        if arguments.count >= 4 { targetPID = pid_t(arguments[3]) }
      }

      guard let rawURL,
        LocalOAuthBrokerServer.isAllowedOAuthURL(rawURL),
        let url = URL(string: rawURL),
        let httpProxyPort = portValue,
        httpProxyPort > 0
      else {
        try? FileHandle.standardError.write(
          contentsOf: Data("agentc oauth webview: invalid or disallowed OAuth URL / proxy port\n".utf8)
        )
        return 1
      }

      return runStandaloneOAuthWindow(
        url: url,
        httpProxyPort: httpProxyPort,
        locale: locale,
        targetPID: targetPID
      )
    }

    @MainActor
    private static func installMinimalEditMenu(on app: NSApplication) {
      guard app.mainMenu == nil else { return }
      let mainMenu = NSMenu()

      let appMenuItem = NSMenuItem()
      let appMenu = NSMenu(title: "agentc")
      appMenu.addItem(
        withTitle: "Close Window",
        action: #selector(NSWindow.performClose(_:)),
        keyEquivalent: "w"
      )
      appMenu.addItem(
        withTitle: "Quit",
        action: #selector(NSApplication.terminate(_:)),
        keyEquivalent: "q"
      )
      appMenuItem.submenu = appMenu
      mainMenu.addItem(appMenuItem)

      let editMenuItem = NSMenuItem()
      let editMenu = NSMenu(title: "Edit")
      editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
      editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
      editMenu.addItem(.separator())
      editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
      editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
      editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
      editMenu.addItem(
        withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
      editMenuItem.submenu = editMenu
      mainMenu.addItem(editMenuItem)

      app.mainMenu = mainMenu
    }
  }

  /// AppKit window controller presenting `InAppOAuthWebView` in a dedicated isolated window.
  @MainActor
  final class InAppOAuthWindowController: NSWindowController, NSWindowDelegate {
    private var didFinish = false
    private let onFinish: (@MainActor (URL?) -> Void)?

    init(
      initialURL: URL,
      httpProxyPort: UInt16,
      locale: String = "en_US.UTF-8",
      targetPID: pid_t? = nil,
      autoForwardLoopbackCallback: Bool = true,
      onFinish: (@MainActor (URL?) -> Void)? = nil
    ) {
      self.onFinish = onFinish
      let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 540, height: 720),
        styleMask: [.titled, .closable, .miniaturizable, .resizable],
        backing: .buffered,
        defer: false
      )
      window.title = "Isolated OAuth Sign-In"
      window.isReleasedWhenClosed = false
      window.center()

      super.init(window: window)
      window.delegate = self

      let rootView = InAppOAuthWebView(
        initialURL: initialURL,
        httpProxyPort: httpProxyPort,
        locale: locale,
        targetPID: targetPID,
        autoForwardLoopbackCallback: autoForwardLoopbackCallback,
        onCallbackURL: { [weak self] callbackURL in
          self?.complete(with: callbackURL)
        },
        onCancel: { [weak self] in
          self?.complete(with: nil)
        }
      )
      window.contentView = NSHostingView(rootView: rootView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
      fatalError("init(coder:) has not been implemented")
    }

    func windowWillClose(_ notification: Notification) {
      complete(with: nil)
    }

    private func complete(with callbackURL: URL?) {
      guard !didFinish else { return }
      didFinish = true
      let finishHandler = onFinish
      window?.orderOut(nil)
      finishHandler?(callbackURL)
    }
  }

  // MARK: - NSViewRepresentable Bridge

  @MainActor
  private struct IsolatedWKWebViewRepresentable: NSViewRepresentable {
    let initialURL: URL
    let httpProxyPort: UInt16
    let locale: String
    let targetPID: pid_t?
    let autoForwardLoopbackCallback: Bool
    let webState: InAppOAuthWebView.WebViewState
    let onCallbackURL: (@MainActor (URL) -> Void)?

    func makeCoordinator() -> Coordinator {
      Coordinator(
        targetPID: targetPID,
        autoForwardLoopbackCallback: autoForwardLoopbackCallback,
        webState: webState,
        onCallbackURL: onCallbackURL
      )
    }

    func makeNSView(context: Context) -> WKWebView {
      let config = InAppOAuthWebView.makeIsolatedConfiguration(
        httpProxyPort: httpProxyPort,
        locale: locale
      )
      let webView = WKWebView(frame: .zero, configuration: config)
      webView.navigationDelegate = context.coordinator
      webView.uiDelegate = context.coordinator
      webView.allowsBackForwardNavigationGestures = true
      context.coordinator.attachObservers(to: webView)
      webState.webView = webView
      webView.load(URLRequest(url: initialURL))
      return webView
    }

    func updateNSView(_ nsView: WKWebView, context: Context) {
      // Initial request is loaded once in makeNSView; user drives subsequent navigations.
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
      private let targetPID: pid_t?
      private let autoForwardLoopbackCallback: Bool
      private let webState: InAppOAuthWebView.WebViewState
      private let onCallbackURL: (@MainActor (URL) -> Void)?
      private var progressObservation: NSKeyValueObservation?
      private var urlObservation: NSKeyValueObservation?

      init(
        targetPID: pid_t?,
        autoForwardLoopbackCallback: Bool,
        webState: InAppOAuthWebView.WebViewState,
        onCallbackURL: (@MainActor (URL) -> Void)?
      ) {
        self.targetPID = targetPID
        self.autoForwardLoopbackCallback = autoForwardLoopbackCallback
        self.webState = webState
        self.onCallbackURL = onCallbackURL
      }

      func attachObservers(to webView: WKWebView) {
        progressObservation = webView.observe(\.estimatedProgress, options: [.new]) {
          [weak self] _, change in
          guard let progress = change.newValue else { return }
          Task { @MainActor [weak self] in
            self?.webState.estimatedProgress = progress
          }
        }
        urlObservation = webView.observe(\.url, options: [.new]) { [weak self] _, change in
          guard let nextURL = change.newValue ?? nil else { return }
          Task { @MainActor [weak self] in
            self?.webState.currentURL = nextURL
          }
        }
      }

      func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction
      ) async -> WKNavigationActionPolicy {
        guard let url = navigationAction.request.url else {
          return .allow
        }

        switch InAppOAuthWebView.classifyNavigationURL(url) {
        case .allow:
          return .allow

        case .deepLink(let deepLinkURL):
          if let pid = targetPID {
            _ = LocalOAuthBrokerServer.deliverDeepLinkURL(deepLinkURL, toPID: pid)
          }
          webState.statusBanner = "Sign-in callback delivered."
          onCallbackURL?(deepLinkURL)
          return .cancel

        case .loopbackCallback(let callbackURL):
          webState.statusBanner = "Completing sign-in callback…"
          if autoForwardLoopbackCallback {
            await Self.forwardLoopbackCallback(callbackURL)
          }
          webState.statusBanner = "Sign-in complete."
          onCallbackURL?(callbackURL)
          return .cancel
        }
      }

      func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
      ) -> WKWebView? {
        guard navigationAction.targetFrame == nil, let url = navigationAction.request.url else {
          return nil
        }
        switch InAppOAuthWebView.classifyNavigationURL(url) {
        case .allow:
          webView.load(navigationAction.request)
        case .deepLink(let deepLinkURL):
          if let pid = targetPID {
            _ = LocalOAuthBrokerServer.deliverDeepLinkURL(deepLinkURL, toPID: pid)
          }
          webState.statusBanner = "Sign-in callback delivered."
          onCallbackURL?(deepLinkURL)
        case .loopbackCallback(let callbackURL):
          Task { @MainActor in
            webState.statusBanner = "Completing sign-in callback…"
            if autoForwardLoopbackCallback {
              await Self.forwardLoopbackCallback(callbackURL)
            }
            webState.statusBanner = "Sign-in complete."
            onCallbackURL?(callbackURL)
          }
        }
        return nil
      }

      func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        webState.isLoading = true
        webState.lastErrorMessage = nil
        webState.canGoBack = webView.canGoBack
        if let url = webView.url {
          webState.currentURL = url
        }
      }

      func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        webState.isLoading = false
        webState.estimatedProgress = 1.0
        webState.canGoBack = webView.canGoBack
        if let url = webView.url {
          webState.currentURL = url
        }
      }

      func webView(
        _ webView: WKWebView,
        didFailProvisionalNavigation navigation: WKNavigation!,
        withError error: Error
      ) {
        handleNavigationError(error, webView: webView)
      }

      func webView(
        _ webView: WKWebView,
        didFail navigation: WKNavigation!,
        withError error: Error
      ) {
        handleNavigationError(error, webView: webView)
      }

      private func handleNavigationError(_ error: Error, webView: WKWebView) {
        let nsError = error as NSError
        // Ignore expected cancellations (e.g. intercepted OAuth callbacks or user redirect).
        if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled {
          return
        }
        if nsError.domain == "WebKitErrorDomain" && nsError.code == 102 {
          return
        }
        webState.isLoading = false
        webState.canGoBack = webView.canGoBack
        webState.lastErrorMessage = error.localizedDescription
      }

      /// Forwards an intercepted `http://127.0.0.1:<port>/callback` or
      /// `http://localhost:<port>/callback` GET directly over loopback without any proxy.
      private static func forwardLoopbackCallback(_ url: URL) async {
        guard case .loopbackCallback = InAppOAuthWebView.classifyNavigationURL(url) else { return }
        let cfg = URLSessionConfiguration.ephemeral
        cfg.connectionProxyDictionary = [:]
        cfg.timeoutIntervalForRequest = 10
        cfg.timeoutIntervalForResource = 10
        let session = URLSession(configuration: cfg)
        defer { session.invalidateAndCancel() }
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        _ = try? await session.data(for: req)
      }
    }
  }
#endif
