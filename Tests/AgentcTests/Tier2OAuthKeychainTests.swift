import Foundation
import Synchronization
import Testing

@testable import agentc

#if os(macOS) && canImport(AppKit) && canImport(SwiftUI) && canImport(WebKit) && canImport(Network)
  import Network
  import WebKit
#endif

@Suite("Tier 2: Isolated Keychain, OAuth Broker & In-App Proxied WKWebView")
struct Tier2OAuthKeychainTests {

  // MARK: - ProfileKeychainStore

  @Test("ProfileKeychainStore derives isolated keychain and passphrase paths")
  func keychainPaths() {
    let profileDir = URL(fileURLWithPath: "/tmp/test-profile-dir", isDirectory: true)
    let profileHome = profileDir.appendingPathComponent("home", isDirectory: true)

    let defaultKC = ProfileKeychainStore.keychainURL(profileHomeDir: profileHome)
    #expect(defaultKC.path == "/tmp/test-profile-dir/home/Library/Keychains/profile.keychain-db")

    let customKC = ProfileKeychainStore.keychainURL(
      profileHomeDir: profileHome, filename: "claude-desktop.keychain-db")
    #expect(
      customKC.path == "/tmp/test-profile-dir/home/Library/Keychains/claude-desktop.keychain-db")

    let passURL = ProfileKeychainStore.passphraseURL(profileDir: profileDir)
    #expect(passURL.path == "/tmp/test-profile-dir/.keychain-pass")
  }

  @Test("ProfileKeychainStore generates security -i stdin scripts without argv exposure")
  func interactiveScripts() {
    let path = "/tmp/isolated profile/Library/Keychains/login.keychain-db"
    let pass = "secret\"pass\\word\nline2"

    let createScript = ProfileKeychainStore.buildInteractiveCreateKeychainScript(
      keychainPath: path,
      password: pass
    )
    #expect(createScript.contains("create-keychain -p \"secret\\\"pass\\\\wordline2\" \"\(path)\""))
    #expect(createScript.contains("set-keychain-settings \"\(path)\""))
    #expect(createScript.contains("unlock-keychain -p \"secret\\\"pass\\\\wordline2\" \"\(path)\""))
    #expect(createScript.hasSuffix("\n"))

    let unlockScript = ProfileKeychainStore.buildInteractiveUnlockKeychainScript(
      keychainPath: path,
      password: pass
    )
    #expect(
      unlockScript == "unlock-keychain -p \"secret\\\"pass\\\\wordline2\" \"\(path)\"\n"
    )

    let addScript = ProfileKeychainStore.buildInteractiveAddSecretScript(
      service: "Claude Code-credentials-12345678",
      account: "agent-user",
      data: Data("{\"token\":\"abc\"}".utf8),
      keychainPath: path
    )
    #expect(addScript.contains("add-generic-password -U -s \"Claude Code-credentials-12345678\""))
    #expect(addScript.contains("-a \"agent-user\""))
    #expect(addScript.contains("-X 7b22746f6b656e223a22616263227d"))
    #expect(!addScript.contains("abc"))
  }

  #if os(macOS)
    @Test("ProfileKeychainStore live isolated Keychain create, store, read, re-unlock & delete")
    func liveIsolatedKeychainRoundTrip() throws {
      let fm = FileManager.default
      let root = fm.temporaryDirectory.appendingPathComponent(
        "agentc-tier2-kc-\(UUID().uuidString)", isDirectory: true)
      let profileDir = root.appendingPathComponent("profile", isDirectory: true)
      let profileHome = profileDir.appendingPathComponent("home", isDirectory: true)
      try fm.createDirectory(at: profileHome, withIntermediateDirectories: true)
      defer {
        ProfileKeychainStore.deleteProfileKeychain(
          profileDir: profileDir, profileHomeDir: profileHome)
        try? fm.removeItem(at: root)
      }

      // 1. Create and unlock isolated Keychain in temp directory.
      let kcURL = try ProfileKeychainStore.ensureUnlockedProfileKeychain(
        profileDir: profileDir,
        profileHomeDir: profileHome
      )
      #expect(fm.fileExists(atPath: kcURL.path))

      let passURL = ProfileKeychainStore.passphraseURL(profileDir: profileDir)
      #expect(fm.fileExists(atPath: passURL.path))
      let passAttrs = try fm.attributesOfItem(atPath: passURL.path)
      let passPerms = (passAttrs[.posixPermissions] as? NSNumber)?.intValue
      #expect(passPerms == 0o600)

      let initialPass = try String(contentsOf: passURL, encoding: .utf8)
        .trimmingCharacters(in: .whitespacesAndNewlines)
      #expect(initialPass.count == 64)

      // 2. Store and read JSON secret.
      let service = "agentc-tier2-test-\(UUID().uuidString.prefix(8))"
      let account = "isolated-user"
      let payload = Data("{\"claudeAiOauth\":{\"accessToken\":\"tok_initial_123\"}}".utf8)
      #expect(
        ProfileKeychainStore.storeSecret(
          service: service, account: account, data: payload, keychainURL: kcURL)
      )

      let readBack = ProfileKeychainStore.readSecret(
        service: service, account: account, keychainURL: kcURL)
      #expect(readBack == payload)

      // 3. Overwrite existing secret (-U) and test multiline UTF-8 payload.
      let updatedPayload = Data("{\n  \"note\": \"隔离密钥\",\n  \"token\": \"tok_updated_456\"\n}".utf8)
      #expect(
        ProfileKeychainStore.storeSecret(
          service: service, account: account, data: updatedPayload, keychainURL: kcURL)
      )
      let readUpdated = ProfileKeychainStore.readSecret(
        service: service, account: account, keychainURL: kcURL)
      #expect(readUpdated == updatedPayload)

      // 4. Re-calling ensureUnlockedProfileKeychain reuses passphrase and preserves secrets.
      let kcURL2 = try ProfileKeychainStore.ensureUnlockedProfileKeychain(
        profileDir: profileDir,
        profileHomeDir: profileHome
      )
      #expect(kcURL2 == kcURL)
      let samePass = try String(contentsOf: passURL, encoding: .utf8)
        .trimmingCharacters(in: .whitespacesAndNewlines)
      #expect(samePass == initialPass)
      #expect(
        ProfileKeychainStore.readSecret(service: service, account: account, keychainURL: kcURL2)
          == updatedPayload
      )

      // 5. Delete cleanly removes keychain file and passphrase file.
      ProfileKeychainStore.deleteProfileKeychain(
        profileDir: profileDir, profileHomeDir: profileHome)
      #expect(!fm.fileExists(atPath: kcURL.path))
      #expect(!fm.fileExists(atPath: passURL.path))
    }
  #endif

  // MARK: - LocalOAuthBrokerServer URL Allowlist

  @Test("LocalOAuthBrokerServer.isAllowedOAuthURL allows only vetted HTTPS OAuth hosts")
  func oauthURLAllowlist() {
    // Allowed defaults
    #expect(LocalOAuthBrokerServer.isAllowedOAuthURL("https://claude.ai/oauth/authorize?client_id=1"))
    #expect(LocalOAuthBrokerServer.isAllowedOAuthURL("https://console.claude.ai/login"))
    #expect(LocalOAuthBrokerServer.isAllowedOAuthURL("https://claude.com/login"))
    #expect(LocalOAuthBrokerServer.isAllowedOAuthURL("https://sub.claude.com/oauth"))
    #expect(LocalOAuthBrokerServer.isAllowedOAuthURL("https://anthropic.com/login"))
    #expect(LocalOAuthBrokerServer.isAllowedOAuthURL("https://console.anthropic.com/oauth"))
    #expect(LocalOAuthBrokerServer.isAllowedOAuthURL("https://auth.openai.com/authorize"))
    #expect(LocalOAuthBrokerServer.isAllowedOAuthURL("https://chatgpt.com/auth/login"))
    #expect(LocalOAuthBrokerServer.isAllowedOAuthURL("https://accounts.google.com/o/oauth2/v2/auth"))
    #expect(LocalOAuthBrokerServer.isAllowedOAuthURL("https://github.com/login/oauth/authorize"))
    #expect(
      LocalOAuthBrokerServer.isAllowedOAuthURL(
        "https://login.microsoftonline.com/common/oauth2/v2.0/authorize"))

    // Rejected schemes & hosts
    #expect(!LocalOAuthBrokerServer.isAllowedOAuthURL("file:///etc/passwd"))
    #expect(!LocalOAuthBrokerServer.isAllowedOAuthURL("http://claude.ai"))
    #expect(!LocalOAuthBrokerServer.isAllowedOAuthURL("http://claude.ai/oauth/authorize"))
    #expect(!LocalOAuthBrokerServer.isAllowedOAuthURL("https://evil.example.com"))
    #expect(!LocalOAuthBrokerServer.isAllowedOAuthURL("https://notclaude.ai/oauth"))
    #expect(!LocalOAuthBrokerServer.isAllowedOAuthURL("https://claude.ai@evil.example.com/oauth"))
    #expect(!LocalOAuthBrokerServer.isAllowedOAuthURL("javascript:alert(1)"))
    #expect(!LocalOAuthBrokerServer.isAllowedOAuthURL("data:text/html,<script>alert(1)</script>"))
    #expect(!LocalOAuthBrokerServer.isAllowedOAuthURL(""))

    // Caller-configured extra allowed hosts (exact and wildcard, rejecting bare "*")
    #expect(
      LocalOAuthBrokerServer.isAllowedOAuthURL(
        "https://sso.corp.example/login",
        extraAllowedHosts: ["sso.corp.example"]
      ))
    #expect(
      LocalOAuthBrokerServer.isAllowedOAuthURL(
        "https://id.corp.example/authorize",
        extraAllowedHosts: ["*.corp.example"]
      ))
    #expect(
      !LocalOAuthBrokerServer.isAllowedOAuthURL(
        "https://evil.example.com/phish",
        extraAllowedHosts: ["*", "*."]
      ))
  }

  // MARK: - LocalOAuthBrokerServer End-to-End Socket & Shim

  @Test("LocalOAuthBrokerServer end-to-end Unix socket server and browser shim")
  func oauthBrokerEndToEnd() throws {
    let fm = FileManager.default
    let tempHome = fm.temporaryDirectory.appendingPathComponent(
      "agentc-tier2-oauth-\(UUID().uuidString.prefix(8))", isDirectory: true)
    try fm.createDirectory(at: tempHome, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: tempHome) }

    final class Recorder: Sendable {
      private let urls = Mutex<[URL]>([])
      func append(_ url: URL) { urls.withLock { $0.append(url) } }
      func all() -> [URL] { urls.withLock { $0 } }
    }
    let recorder = Recorder()

    let server = try LocalOAuthBrokerServer.start(
      executablePath: "/usr/local/bin/agentc",
      homeDirectory: tempHome
    ) { url in
      recorder.append(url)
      return .success(callbackURL: "claude://oauth-complete")
    }
    defer { server.stop() }

    // Verify socket & shim files and permissions.
    #expect(fm.fileExists(atPath: server.socketURL.path))
    #expect(fm.fileExists(atPath: server.browserShimURL.path))

    let sockAttrs = try fm.attributesOfItem(atPath: server.socketURL.path)
    #expect((sockAttrs[.posixPermissions] as? NSNumber)?.intValue == 0o600)

    let shimAttrs = try fm.attributesOfItem(atPath: server.browserShimURL.path)
    #expect((shimAttrs[.posixPermissions] as? NSNumber)?.intValue == 0o700)

    let shimText = try String(contentsOf: server.browserShimURL, encoding: .utf8)
    #expect(shimText.contains(LocalOAuthBrokerServer.browserShimFlag))
    #expect(shimText.contains(server.socketURL.path))
    #expect(shimText.contains("\"$1\""))

    // Allowed OAuth URL succeeds and invokes callback handler.
    let allowedURL = "https://claude.ai/oauth/authorize?client_id=test&state=xyz"
    let okCode = LocalOAuthBrokerServer.runBrowserShimClient(
      socketPath: server.socketURL.path,
      targetURL: allowedURL
    )
    #expect(okCode == 0)
    #expect(recorder.all().map(\.absoluteString) == [allowedURL])

    // Disallowed URLs fail closed and never invoke the handler.
    let blockedFile = LocalOAuthBrokerServer.runBrowserShimClient(
      socketPath: server.socketURL.path,
      targetURL: "file:///etc/passwd"
    )
    #expect(blockedFile != 0)

    let blockedEvil = LocalOAuthBrokerServer.runBrowserShimClient(
      socketPath: server.socketURL.path,
      targetURL: "https://evil.example.com/steal"
    )
    #expect(blockedEvil != 0)
    #expect(recorder.all().count == 1)

    // Stopping cleans up the socket and staging directory.
    let sockPath = server.socketURL.path
    let stagingPath = server.stagingDir.path
    server.stop()
    #expect(!fm.fileExists(atPath: sockPath))
    #expect(!fm.fileExists(atPath: stagingPath))
  }

  // MARK: - InAppOAuthWebView Isolated Configuration & Interception

  #if os(macOS) && canImport(AppKit) && canImport(SwiftUI) && canImport(WebKit) && canImport(Network)
    @Test("InAppOAuthWebView.makeIsolatedConfiguration uses non-persistent store and fail-closed proxy")
    @MainActor
    func isolatedWebViewConfiguration() {
      let config = InAppOAuthWebView.makeIsolatedConfiguration(
        httpProxyPort: 18443,
        locale: "en_US.UTF-8"
      )

      #expect(config.websiteDataStore.isPersistent == false)
      #expect(config.websiteDataStore.proxyConfigurations.count == 1)
      #expect(config.websiteDataStore.proxyConfigurations.first?.allowFailover == false)
      #expect(!config.userContentController.userScripts.isEmpty)
    }

    @Test("InAppOAuthWebView classifies deep-links, loopback callbacks, and normal navigations")
    func webViewNavigationClassification() throws {
      let deepLink1 = try #require(URL(string: "claude://auth/callback?code=123"))
      #expect(InAppOAuthWebView.classifyNavigationURL(deepLink1) == .deepLink(deepLink1))

      let deepLink2 = try #require(URL(string: "claude-cli://callback?code=456"))
      #expect(InAppOAuthWebView.classifyNavigationURL(deepLink2) == .deepLink(deepLink2))

      let loopback1 = try #require(URL(string: "http://127.0.0.1:54321/callback?code=abc&state=1"))
      #expect(InAppOAuthWebView.classifyNavigationURL(loopback1) == .loopbackCallback(loopback1))

      let loopback2 = try #require(URL(string: "http://localhost:54321/callback?code=def"))
      #expect(InAppOAuthWebView.classifyNavigationURL(loopback2) == .loopbackCallback(loopback2))

      let normal = try #require(URL(string: "https://claude.ai/oauth/authorize?client_id=abc"))
      #expect(InAppOAuthWebView.classifyNavigationURL(normal) == .allow)

      #expect(InAppOAuthWebView.bcp47LanguageTag(from: "en_US.UTF-8") == "en-US")
      #expect(InAppOAuthWebView.bcp47LanguageTag(from: "ja_JP.UTF-8") == "ja-JP")
      #expect(InAppOAuthWebView.bcp47LanguageTag(from: "C") == "en-US")
    }
  #endif
}
