import Foundation
import Testing
#if os(macOS) && canImport(AppKit) && canImport(SwiftUI)
  import AgentIsolation
  import AppKit
  import SwiftUI
  @testable import agentc
#endif

@Suite("Native UI Design System & View-Layer Performance Invariants")
struct UIDesignSystemConsistencyTests {
  private var repoRootURL: URL {
    URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent()
      .deletingLastPathComponent()
      .deletingLastPathComponent()
  }

  private func nativeViewFiles() throws -> [(name: String, content: String)] {
    let dir = repoRootURL.appendingPathComponent("Sources/agentc/UI/Native")
    let entries = try FileManager.default.contentsOfDirectory(
      at: dir,
      includingPropertiesForKeys: nil
    )
    .filter { $0.pathExtension == "swift" }
    .sorted { $0.lastPathComponent < $1.lastPathComponent }

    return try entries.map { url in
      (url.lastPathComponent, try String(contentsOf: url, encoding: .utf8))
    }
  }

  @Test("All Native SwiftUI views use design system tokens and controls without raw colors or AppKit fallbacks")
  func enforcesDesignSystemTokensAndControls() throws {
    let files = try nativeViewFiles()
    #expect(!files.isEmpty)

    let forbiddenEverywhere = [
      ".textFieldStyle(.roundedBorder)",
      ".buttonStyle(.borderedProminent)",
      ".menuStyle(.borderlessButton)",
      ".windowBackgroundColor",
      "JSONSerialization",
      "extractSensitiveOTelHints",
    ]

    let forbiddenOutsideDesignSystem = [
      "style: .continuous",
      "Color(red:",
      "Color.red",
      "Color.green",
      "Color.orange",
      "Color.purple",
      "Color.pink",
      "Color.yellow",
      "Color.teal",
      "Color.indigo",
      "Color.accentColor",
      ".systemIndigo",
      ".systemTeal",
      ".systemOrange",
      ".systemPurple",
      ".systemPink",
    ]

    for (name, content) in files {
      for token in forbiddenEverywhere {
        #expect(
          !content.contains(token),
          "\(name) must not contain forbidden fallback or body-parse token '\(token)'"
        )
      }

      if name != "NativeDesignSystem.swift" {
        for token in forbiddenOutsideDesignSystem {
          #expect(
            !content.contains(token),
            "\(name) must use NativePalette semantic tokens instead of '\(token)'"
          )
        }
      }
    }
  }

  @Test("App shell mounts only the active route and UIWindow avoids per-frame NSView recursion")
  func enforcesViewLayerPerformanceInvariants() throws {
    let rootViewPath = repoRootURL.appendingPathComponent("Sources/agentc/UI/Native/NativeRootView.swift")
    let rootView = try String(contentsOf: rootViewPath, encoding: .utf8)
    #expect(!rootView.contains("persistentRoutePage"))
    #expect(rootView.contains("switch model.route"))
    #expect(rootView.contains("keyboardUnlocked"))

    let uiWindowPath = repoRootURL.appendingPathComponent("Sources/agentc/UI/UIWindow.swift")
    let uiWindow = try String(contentsOf: uiWindowPath, encoding: .utf8)
    #expect(!uiWindow.contains("func windowDidUpdate"))
    #expect(uiWindow.contains("willStartLiveScrollNotification"))

    let appModelPath = repoRootURL.appendingPathComponent("Sources/agentc/UI/Native/NativeAppModel.swift")
    let appModel = try String(contentsOf: appModelPath, encoding: .utf8)
    for routeCase in ["case workspaces", "case sandboxes", "case routing", "case monitor", "case agents", "case proxy"] {
      #expect(appModel.contains(routeCase))
    }

    let popoverPath = repoRootURL.appendingPathComponent("Sources/agentc/UI/Native/NativeMenuBarPopoverView.swift")
    let popover = try String(contentsOf: popoverPath, encoding: .utf8)
    for requiredChart in ["usageChartCard", "agentQuotasCard", "popoverLiveRoutingStageCard", "networkChartCard"] {
      #expect(popover.contains(requiredChart))
    }
    #expect(popover.contains("popoverTabNamespace"))

    let designSystemPath = repoRootURL.appendingPathComponent("Sources/agentc/UI/Native/NativeDesignSystem.swift")
    let designSystem = try String(contentsOf: designSystemPath, encoding: .utf8)
    #expect(designSystem.contains("timingCurve(0.23, 1, 0.32, 1"))
    #expect(designSystem.contains("matchedGeometryEffect"))
    #expect(designSystem.contains("NativeDisclosureChevron"))

    for (name, content) in try nativeViewFiles() {
      #expect(!content.contains(".easeIn("), "\(name) must never use ease-in on UI elements")
      #expect(!content.contains(".scale(scale: 0)"), "\(name) must never use scale(0) entrances")
      #expect(!content.contains("scaleEffect(0)"), "\(name) must never use scaleEffect(0)")
    }
  }

  #if os(macOS) && canImport(AppKit) && canImport(SwiftUI)
    @Test("NativeMenuBarPopoverView lays out at 376pt width and renders bitmap cleanly")
    @MainActor
    func menuBarPopoverLaysOutAndRendersCleanly() throws {
      let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("agentc-popover-test-\(UUID())", isDirectory: true)
      let wsDir = root.appendingPathComponent("Time_sentinel_monorepo", isDirectory: true)
      let profilesDir = root.appendingPathComponent("profiles", isDirectory: true)
      let configsDir = root.appendingPathComponent("configurations", isDirectory: true)
      try FileManager.default.createDirectory(at: wsDir, withIntermediateDirectories: true)
      try FileManager.default.createDirectory(at: profilesDir, withIntermediateDirectories: true)
      try FileManager.default.createDirectory(at: configsDir, withIntermediateDirectories: true)
      defer { try? FileManager.default.removeItem(at: root) }

      let config = UIServiceConfig(
        workspace: wsDir,
        hasExplicitWorkspace: true,
        profilesDir: profilesDir,
        configurationsDir: configsDir,
        runtime: .docker,
        dockerEndpoint: nil,
        storagePath: nil,
        uiStateFile: root.appendingPathComponent("ui-state.json"),
        telemetryStore: TelemetryStore(baseDirectory: root.appendingPathComponent("telemetry", isDirectory: true)),
        proxyConfigFile: root.appendingPathComponent("proxy-profile.json")
      )
      let service = UIService(config: config)
      let model = NativeAppModel(service: service)
      model.agentQuotasByProfile["default"] = [
        "claude": AgentQuotaSnapshot(
          agentId: "claude",
          status: .ok,
          planLabel: "Max 5x",
          windows: [
            .init(id: "5h", label: "5h", remainingPercent: 81, resetsAt: Date().addingTimeInterval(1920)),
            .init(id: "7d", label: "7d", remainingPercent: 46, resetsAt: Date().addingTimeInterval(162000)),
          ],
          source: "oauth",
          detail: nil,
          fetchedAt: Date()
        )
      ]

      let view = NativeMenuBarPopoverView(
        model: model,
        onOpenMainWindow: { _ in },
        onOpenPreferences: {},
        onPickWorkspace: {},
        onLaunchWorkspace: { _, _, _ in },
        onRestart: {},
        onQuit: {}
      )
      let hosting = NSHostingView(rootView: view)
      let size = hosting.fittingSize
      #expect(abs(size.width - 376) < 1.0)
      #expect(size.height >= 260)

      hosting.frame = NSRect(origin: .zero, size: size)
      hosting.layoutSubtreeIfNeeded()
      let rep = try #require(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
      hosting.cacheDisplay(in: hosting.bounds, to: rep)
      let png = try #require(rep.representation(using: .png, properties: [:]))
      #expect(png.count > 2048)

      if let outDir = ProcessInfo.processInfo.environment["AGENTC_POPOVER_SNAPSHOT_DIR"], !outDir.isEmpty {
        let outURL = URL(fileURLWithPath: outDir).appendingPathComponent("pop-01-monitor.png")
        try FileManager.default.createDirectory(at: URL(fileURLWithPath: outDir), withIntermediateDirectories: true)
        try png.write(to: outURL)
      }
    }

    @Test("UIWindow GUI-only command classifier isolates UI process from running VM sessions")
    func guiOnlyCommandClassifierIsolatesUIFromVMs() throws {
      #expect(UIWindow.isGUIOnlyCommandLine("/Applications/agentc.app/Contents/MacOS/agentc"))
      #expect(UIWindow.isGUIOnlyCommandLine("/Applications/agentc.app/Contents/MacOS/agentc -psn_0_12345"))
      #expect(UIWindow.isGUIOnlyCommandLine("/Applications/agentc.app/Contents/MacOS/agentc ui --port 0"))
      #expect(!UIWindow.isGUIOnlyCommandLine("/Applications/agentc.app/Contents/MacOS/agentc run -c claude --allow-host-binaries"))
      #expect(!UIWindow.isGUIOnlyCommandLine("/Applications/agentc.app/Contents/MacOS/agentc sh"))
      #expect(!UIWindow.isGUIOnlyCommandLine("/Applications/agentc.app/Contents/MacOS/agentc --agentc-socks-network-v1"))

      let pidURL = FileManager.default.temporaryDirectory.appendingPathComponent("agentc-ui-pid-\(UUID()).pid")
      defer { try? FileManager.default.removeItem(at: pidURL) }
      UIWindow.writeUIPIDFile(pid: 42424, url: pidURL)
      UIWindow.removeUIPIDFileIfOwned(pid: 99999, url: pidURL)
      #expect(FileManager.default.fileExists(atPath: pidURL.path))
      UIWindow.removeUIPIDFileIfOwned(pid: 42424, url: pidURL)
      #expect(!FileManager.default.fileExists(atPath: pidURL.path))
    }
  #endif
}
