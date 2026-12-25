#if os(macOS) && canImport(SwiftUI) && canImport(AppKit)
  import AppKit
  import SwiftUI

  // MARK: - Illustrations (Preserved for Compatibility & Asset Tests)

  enum OnboardingIllustration: String, CaseIterable, Sendable {
    case firstWelcome = "first_welcome"
    case firstProxy = "first_proxy"
    case firstVM = "first_vm"
    case firstFolder = "first_folder"
    case firstReady = "first_ready"
    case accountStart = "account_start"
    case accountTools = "account_tools"
    case accountNetwork = "account_network"
    case accountBrowser = "account_browser"
    case accountInstall = "account_install"
    case accountWorkspace = "account_workspace"

    @MainActor
    private static var cache: [OnboardingIllustration: NSImage] = [:]

    @MainActor
    static func nsImage(for item: OnboardingIllustration) -> NSImage? {
      if let hit = cache[item] {
        return hit
      }

      let fm = FileManager.default
      var candidates: [URL] = []
      if let resourceURL = Bundle.main.resourceURL {
        candidates.append(resourceURL.appendingPathComponent("Onboarding/\(item.rawValue).jpg"))
      }
      let repoFallback = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .appendingPathComponent("Resources/Onboarding/\(item.rawValue).jpg")
      candidates.append(repoFallback)

      for url in candidates where fm.fileExists(atPath: url.path) {
        if let loaded = NSImage(contentsOf: url) {
          cache[item] = loaded
          return loaded
        }
      }
      return nil
    }
  }

  // MARK: - MUJI Onboarding Primitives

  private enum OnboardingSheetMetrics {
    static let sheetWidth: CGFloat = 500
    static let headerHeight: CGFloat = 46
    static let railHeight: CGFloat = 34
    static let footerHeight: CGFloat = 52
    static let bodyMinHeight: CGFloat = 248
    /// One left edge for the title, step rail, content and footer.
    static let insetH: CGFloat = 20
  }

  private enum OnboardingPillTone {
    case success
    case accent
    case warning
    case danger
    case neutral

    var foreground: Color {
      switch self {
      case .success: return NativePalette.success
      case .accent: return NativePalette.accent
      case .warning: return NativePalette.warning
      case .danger: return NativePalette.danger
      case .neutral: return NativePalette.textSecondary
      }
    }

    var background: Color {
      switch self {
      case .success: return NativePalette.successSubtle
      case .accent: return NativePalette.accentSubtle
      case .warning: return NativePalette.warningSubtle
      case .danger: return NativePalette.dangerSubtle
      case .neutral: return NativePalette.surfaceSubtle
      }
    }

    var border: Color {
      switch self {
      case .success: return NativePalette.success.opacity(0.28)
      case .accent: return NativePalette.accent.opacity(0.26)
      case .warning: return NativePalette.warning.opacity(0.30)
      case .danger: return NativePalette.danger.opacity(0.28)
      case .neutral: return NativePalette.border
      }
    }
  }

  private struct OnboardingSheetHeader: View {
    let title: String
    let closeHelp: String
    let onClose: () -> Void

    var body: some View {
      VStack(spacing: 0) {
        HStack(spacing: 8) {
          Text(title)
            .font(.ui(.heading, .semibold))
            .foregroundStyle(NativePalette.textPrimary)
            .lineLimit(1)

          Spacer(minLength: 8)

          Button(action: onClose) {
            PhosphorIcon(.x, size: .md)
          }
          .buttonStyle(NativeIconButtonStyle())
          .focusEffectDisabled()
          .padding(.trailing, -NativeMetrics.iconButtonInset)
          .help(closeHelp)
        }
        .padding(.horizontal, OnboardingSheetMetrics.insetH)
        .frame(height: OnboardingSheetMetrics.headerHeight)
        .background(NativePalette.surface)

        NativeDivider()
      }
    }
  }

  private struct OnboardingStepRailItem: Identifiable {
    let id: String
    let index: Int
    let label: String
    let isEnabled: Bool
  }

  private struct OnboardingStepRail: View {
    let items: [OnboardingStepRailItem]
    let currentIndex: Int
    let onSelect: (Int) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
      VStack(spacing: 0) {
        HStack(spacing: 16) {
          ForEach(items) { item in
            let isActive = item.index == currentIndex
            let isDone = item.index < currentIndex
            Button {
              guard item.isEnabled, item.index != currentIndex else { return }
              NativeMotion.run(NativeMotion.contentSwap, reduceMotion: reduceMotion) {
                onSelect(item.index)
              }
            } label: {
              VStack(spacing: 0) {
                Spacer(minLength: 0)
                NativeStableWeightText(
                  "\(item.index + 1)  \(item.label)", style: .callout, isEmphasized: isActive)
                .foregroundStyle(
                  isActive
                    ? NativePalette.textPrimary
                    : (isDone ? NativePalette.textSecondary : NativePalette.textTertiary)
                )
                Spacer(minLength: 0)
                Rectangle()
                  .fill(isActive ? NativePalette.accentSolid : Color.clear)
                  .frame(height: 2)
              }
              .frame(height: OnboardingSheetMetrics.railHeight)
              .fixedSize(horizontal: true, vertical: false)
              .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!item.isEnabled)
            .focusEffectDisabled()
          }
          Spacer(minLength: 0)
        }
        .padding(.horizontal, OnboardingSheetMetrics.insetH)
        .frame(height: OnboardingSheetMetrics.railHeight)
        .background(NativePalette.surface)

        NativeDivider()
      }
    }
  }

  private struct OnboardingEditorialHeader: View {
    let title: String
    var description: String? = nil

    var body: some View {
      VStack(alignment: .leading, spacing: 4) {
        Text(title)
          .font(.ui(.heading, .semibold))
          .foregroundStyle(NativePalette.textPrimary)
          .lineLimit(1)

        if let description {
          Text(description)
            .font(.ui(.callout))
            .foregroundStyle(NativePalette.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
  }

  private struct OnboardingHairlineGroup<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
      VStack(spacing: 0) {
        content()
      }
      .background(NativePalette.surface)
      .clipShape(RoundedRectangle(cornerRadius: NativeMetrics.cardRadius))
      .overlay(
        RoundedRectangle(cornerRadius: NativeMetrics.cardRadius)
          .strokeBorder(NativePalette.border, lineWidth: 1)
      )
    }
  }

  private struct OnboardingSoftPill: View {
    let text: String
    let tone: OnboardingPillTone
    var showCheck: Bool = false

    var body: some View {
      HStack(spacing: 4) {
        if showCheck {
          PhosphorIcon(.check, size: .xs)
        }
        Text(text)
          .font(.ui(.subheadline, .semibold).monospacedDigit())
          .lineLimit(1)
      }
      .foregroundStyle(tone.foreground)
      .padding(.horizontal, 8)
      .frame(height: 20)
      .background(
        RoundedRectangle(cornerRadius: NativeMetrics.badgeRadius)
          .fill(tone.background)
      )
    }
  }

  private struct OnboardingRadioIndicator: View {
    let isSelected: Bool

    var body: some View {
      ZStack {
        Circle()
          .strokeBorder(
            isSelected ? NativePalette.accentSolid : NativePalette.borderStrong,
            lineWidth: 1.25
          )
          .frame(width: 14, height: 14)

        if isSelected {
          Circle()
            .fill(NativePalette.accentSolid)
            .frame(width: 6, height: 6)
        }
      }
    }
  }

  private struct OnboardingCheckboxIndicator: View {
    let isChecked: Bool

    var body: some View {
      ZStack {
        RoundedRectangle(cornerRadius: NativeMetrics.badgeRadius)
          .fill(isChecked ? NativePalette.accentSolid : Color.clear)
          .frame(width: 14, height: 14)
        RoundedRectangle(cornerRadius: NativeMetrics.badgeRadius)
          .strokeBorder(
            isChecked ? NativePalette.accentSolid : NativePalette.borderStrong,
            lineWidth: 1.25
          )
          .frame(width: 14, height: 14)

        if isChecked {
          PhosphorIcon(.check, size: .xs)
            .foregroundStyle(NativePalette.onAccent)
        }
      }
    }
  }

  private struct OnboardingInfoRow<Trailing: View>: View {
    let icon: PhosphorSymbol
    let iconColor: Color
    let title: String
    var subtitle: String? = nil
    @ViewBuilder let trailing: () -> Trailing

    var body: some View {
      HStack(spacing: 12) {
        PhosphorIcon(icon, size: .lg)
          .foregroundStyle(iconColor)
          .frame(width: 20, height: 20)
          .background(Color.clear)

        VStack(alignment: .leading, spacing: 2) {
          Text(title)
            .font(.ui(.body, .semibold))
            .foregroundStyle(NativePalette.textPrimary)
            .lineLimit(1)
          if let subtitle, !subtitle.isEmpty {
            Text(subtitle)
              .font(.ui(.callout))
              .foregroundStyle(NativePalette.textSecondary)
              .lineLimit(1)
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)

        trailing()
      }
      .padding(.horizontal, 16)
      .padding(.vertical, 8)
      .frame(minHeight: 46)
      .background(NativePalette.surface)
    }
  }

  private struct OnboardingChoiceRow<Trailing: View>: View {
    let icon: PhosphorSymbol
    let iconColor: Color
    let title: String
    var subtitle: String? = nil
    let isSelected: Bool
    var isBusy: Bool = false
    let action: () -> Void
    @ViewBuilder let trailing: () -> Trailing

    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
      Button {
        NativeMotion.run(NativeMotion.selection, reduceMotion: reduceMotion, action)
      } label: {
        HStack(spacing: 12) {
          Group {
            if isBusy {
              ProgressView()
                .controlSize(.mini)
            } else {
              PhosphorIcon(icon, size: .lg)
                .foregroundStyle(iconColor)
            }
          }
          .frame(width: 20, height: 20)
          .background(Color.clear)

          VStack(alignment: .leading, spacing: 2) {
            Text(title)
              .font(.ui(.body, .semibold))
              .foregroundStyle(NativePalette.textPrimary)
              .lineLimit(1)
            if let subtitle {
              Text(subtitle)
                .font(.ui(.callout))
                .foregroundStyle(NativePalette.textSecondary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            }
          }
          .frame(maxWidth: .infinity, alignment: .leading)

          trailing()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .frame(minHeight: 48)
        .background(
          isSelected
            ? NativePalette.accentSubtle
            : (hovered ? NativePalette.surfaceSubtle.opacity(0.55) : NativePalette.surface)
        )
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .focusEffectDisabled()
      .animation(NativeMotion.hover, value: hovered)
      .animation(
        NativeMotion.resolved(NativeMotion.selection, reduceMotion: reduceMotion),
        value: isSelected
      )
      .onHover { hovered = $0 }
    }
  }

  private struct OnboardingStatusBar<Trailing: View>: View {
    let tone: OnboardingPillTone
    let icon: PhosphorSymbol?
    var isBusy: Bool = false
    let message: String
    @ViewBuilder let trailing: () -> Trailing

    init(
      tone: OnboardingPillTone,
      icon: PhosphorSymbol? = nil,
      isBusy: Bool = false,
      message: String,
      @ViewBuilder trailing: @escaping () -> Trailing = { EmptyView() }
    ) {
      self.tone = tone
      self.icon = icon
      self.isBusy = isBusy
      self.message = message
      self.trailing = trailing
    }

    var body: some View {
      HStack(spacing: 8) {
        if isBusy {
          ProgressView()
            .controlSize(.mini)
        } else if let icon {
          PhosphorIcon(icon, size: .md)
            .foregroundStyle(tone.foreground)
            .background(Color.clear)
        }

        Text(message)
          .font(.ui(.callout, .medium))
          .foregroundStyle(tone == .neutral ? NativePalette.textPrimary : tone.foreground)
          .lineLimit(1)

        Spacer(minLength: 6)

        trailing()
      }
      .padding(.horizontal, 12)
      .padding(.vertical, 8)
      .frame(minHeight: 36)
      .background(
        RoundedRectangle(cornerRadius: NativeMetrics.cardRadius)
          .fill(tone == .neutral ? NativePalette.canvas : tone.background)
      )
      .overlay(
        RoundedRectangle(cornerRadius: NativeMetrics.cardRadius)
          .strokeBorder(tone.border, lineWidth: 1)
      )
    }
  }

  private struct OnboardingGhostButton: View {
    private static let insetH: CGFloat = 12

    let title: String
    /// In a footer the text, not the invisible hit area, starts at the sheet's left edge.
    var bleedsLeading = true
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
      Button(action: action) {
        Text(title)
          .font(.ui(.callout, .medium))
          .foregroundStyle(hovered ? NativePalette.textPrimary : NativePalette.textSecondary)
          .padding(.horizontal, Self.insetH)
          .frame(height: NativeMetrics.controlHeight)
          .background(
            RoundedRectangle(cornerRadius: NativeMetrics.controlRadius)
              .fill(hovered ? NativePalette.surfaceSubtle : Color.clear)
          )
          .contentShape(RoundedRectangle(cornerRadius: NativeMetrics.controlRadius))
      }
      .buttonStyle(NativeScalePressButtonStyle(scale: 0.98))
      .focusEffectDisabled()
      .animation(NativeMotion.hover, value: hovered)
      .onHover { hovered = $0 }
      .padding(.leading, bleedsLeading ? -Self.insetH : 0)
    }
  }

  private struct OnboardingSheetFooter<Leading: View, Trailing: View>: View {
    @ViewBuilder let leading: () -> Leading
    @ViewBuilder let trailing: () -> Trailing

    var body: some View {
      VStack(spacing: 0) {
        NativeDivider()
        HStack(spacing: 8) {
          leading()
          Spacer(minLength: 8)
          trailing()
        }
        .padding(.horizontal, OnboardingSheetMetrics.insetH)
        .frame(height: OnboardingSheetMetrics.footerHeight)
        .background(NativePalette.canvas)
      }
    }
  }

  private func abbreviateHomePath(_ path: String) -> String {
    let home = NSHomeDirectory()
    if path == home {
      return "~"
    }
    if path.hasPrefix(home + "/") {
      return "~" + path.dropFirst(home.count)
    }
    return path
  }

  // MARK: - State Machine 1: First-Install Onboarding

  struct FirstRunOnboardingState: Equatable, Sendable {
    enum Step: Int, CaseIterable, Equatable, Sendable {
      case proxy = 0
      case vm = 1
      case folder = 2
    }

    enum ProxyChoice: Equatable, Sendable {
      case detected(String)
      case manual
      case directOverseas
    }

    var step: Step = .proxy
    var proxyChoice: ProxyChoice = .directOverseas
    var manualProxyInput: String = ""
    var showManualInput: Bool = false

    var progressFraction: Double {
      Double(step.rawValue + 1) / Double(Step.allCases.count)
    }

    var canGoBack: Bool {
      step != .proxy
    }

    var illustration: OnboardingIllustration {
      switch step {
      case .proxy: return .firstProxy
      case .vm: return .firstVM
      case .folder: return .firstFolder
      }
    }

    mutating func selectProxyChoice(_ choice: ProxyChoice) {
      proxyChoice = choice
      showManualInput = (choice == .manual)
    }

    mutating func goBack() {
      guard let prev = Step(rawValue: step.rawValue - 1) else { return }
      step = prev
    }

    mutating func advance() {
      guard let next = Step(rawValue: step.rawValue + 1) else { return }
      step = next
    }
  }

  struct NativeFirstRunOnboardingSheet: View {
    @Bindable var model: NativeAppModel
    @State private var state = FirstRunOnboardingState()
    @State private var didUserPickProxyChoice = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var setupReady: Bool {
      model.setupStatus?.ready == true
    }

    private var setupRunning: Bool {
      model.setupStatus?.running == true || model.isPreparingSetup
    }

    private var railItems: [OnboardingStepRailItem] {
      [
        OnboardingStepRailItem(id: "proxy", index: 0, label: model.L("网络", "Network"), isEnabled: true),
        OnboardingStepRailItem(id: "vm", index: 1, label: model.L("沙箱", "Sandbox"), isEnabled: true),
        OnboardingStepRailItem(id: "folder", index: 2, label: model.L("项目", "Project"), isEnabled: true),
      ]
    }

    var body: some View {
      VStack(spacing: 0) {
        OnboardingSheetHeader(
          title: model.L("开始使用", "Get Started"),
          closeHelp: model.L("关闭", "Close"),
          onClose: {
            model.dismissReadinessGuide(markCompleted: true)
          }
        )

        OnboardingStepRail(
          items: railItems,
          currentIndex: state.step.rawValue
        ) { targetIdx in
          if let targetStep = FirstRunOnboardingState.Step(rawValue: targetIdx) {
            state.step = targetStep
          }
        }

        VStack(alignment: .leading, spacing: 16) {
          stepHeader
          stepContent
        }
        .padding(.horizontal, OnboardingSheetMetrics.insetH)
        .padding(.top, 16)
        .padding(.bottom, 20)
        .frame(maxWidth: .infinity, minHeight: OnboardingSheetMetrics.bodyMinHeight, alignment: .topLeading)
        .background(NativePalette.surface)

        stepFooter
      }
      .frame(width: OnboardingSheetMetrics.sheetWidth)
      .background(NativePalette.surface)
      .onAppear {
        model.autoConfigureCLIAndShellPathSilently()
        syncInitialProxySelection()
      }
      .onChange(of: model.detectedProxySources) { _, _ in
        if !didUserPickProxyChoice {
          syncInitialProxySelection()
        }
      }
    }

    private func syncInitialProxySelection() {
      if model.proxyStatus?.enabled == true {
        let currentSource = model.proxyStatus?.sourceInput ?? ""
        if let hit = model.detectedProxySources.first(where: { $0.configPath == currentSource }) {
          state.selectProxyChoice(.detected(hit.configPath))
        } else if !currentSource.isEmpty {
          state.manualProxyInput = currentSource
          state.selectProxyChoice(.manual)
        } else if let first = model.detectedProxySources.first {
          state.selectProxyChoice(.detected(first.configPath))
        }
      } else if let first = model.detectedProxySources.first {
        state.selectProxyChoice(.detected(first.configPath))
      } else {
        state.selectProxyChoice(.directOverseas)
      }
    }

    @ViewBuilder
    private var stepHeader: some View {
      switch state.step {
      case .proxy:
        OnboardingEditorialHeader(
          title: model.L("连接海外网络", "Connect to the network"),
          description: model.L(
            "下载沙箱和登录 AI 都要用到", "Needed to download the sandbox and sign in to AI tools")
        )
      case .vm:
        OnboardingEditorialHeader(
          title: model.L("准备沙箱", "Set up the sandbox"),
          description: model.L("只需下载一次", "A one-time download")
        )
      case .folder:
        OnboardingEditorialHeader(
          title: model.L("添加项目", "Add a project"),
          description: model.L("AI 只在你选的文件夹里工作", "The AI works only in the folder you choose")
        )
      }
    }

    @ViewBuilder
    private var stepContent: some View {
      switch state.step {
      case .proxy:
        proxyContent
      case .vm:
        vmContent
      case .folder:
        folderContent
      }
    }

    private var proxyContent: some View {
      let detected = Array(model.detectedProxySources.prefix(2))
      return VStack(alignment: .leading, spacing: 12) {
        OnboardingHairlineGroup {
          ForEach(Array(detected.enumerated()), id: \.element.id) { idx, src in
            if idx > 0 {
              NativeDivider()
            }
            let choice = FirstRunOnboardingState.ProxyChoice.detected(src.configPath)
            let isSelected = state.proxyChoice == choice
            OnboardingChoiceRow(
              icon: .shieldCheck,
              iconColor: NativePalette.success,
              title: model.L("使用 \(src.appName)", "Use \(src.appName)"),
              isSelected: isSelected,
              isBusy: isSelected && (model.isImportingProxy || model.isTestingProxy)
            ) {
              didUserPickProxyChoice = true
              state.selectProxyChoice(choice)
              Task {
                await model.importDetectedProxy(src)
                await model.testProxy()
              }
            } trailing: {
              HStack(spacing: 8) {
                OnboardingSoftPill(
                  text: src.nodeCount > 0
                    ? model.L("\(src.nodeCount) 个节点", "\(src.nodeCount) nodes")
                    : model.L("已安装", "Installed"),
                  tone: .success
                )
                OnboardingRadioIndicator(isSelected: isSelected)
              }
            }
          }

          if !detected.isEmpty {
            NativeDivider()
          }

          OnboardingChoiceRow(
            icon: .linkSimple,
            iconColor: NativePalette.accent,
            title: model.L("使用订阅链接或 YAML", "Use a subscription or YAML"),
            isSelected: state.proxyChoice == .manual
          ) {
            didUserPickProxyChoice = true
            state.selectProxyChoice(.manual)
          } trailing: {
            OnboardingRadioIndicator(isSelected: state.proxyChoice == .manual)
          }

          NativeDivider()

          OnboardingChoiceRow(
            icon: .globe,
            iconColor: NativePalette.textSecondary,
            title: model.L("不用代理，直接连接", "No proxy, connect directly"),
            isSelected: state.proxyChoice == .directOverseas
          ) {
            didUserPickProxyChoice = true
            state.selectProxyChoice(.directOverseas)
            if model.proxyStatus?.enabled == true {
              model.updateProxy(enabled: false)
            }
          } trailing: {
            OnboardingRadioIndicator(isSelected: state.proxyChoice == .directOverseas)
          }
        }

        if state.showManualInput {
          HStack(spacing: 6) {
            NativeTextField(
              model.L("链接或文件路径", "Link or file path"),
              text: $state.manualProxyInput,
              monospaced: true
            ) {
              Task {
                await model.importProxy(source: state.manualProxyInput)
                await model.testProxy()
              }
            }

            Button(model.L("选择文件…", "Choose File…")) {
              Task {
                await model.pickProxyYAML()
                if model.proxyStatus?.enabled == true {
                  await model.testProxy()
                }
              }
            }
            .buttonStyle(NativeSecondaryButtonStyle(compact: true))
            .disabled(model.isImportingProxy)

            Button(model.L("导入", "Import")) {
              Task {
                await model.importProxy(source: state.manualProxyInput)
                await model.testProxy()
              }
            }
            .buttonStyle(NativePrimaryButtonStyle(compact: true))
            .disabled(
              model.isImportingProxy
                || state.manualProxyInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            )
          }
          .transition(NativeMotion.disclosureTransition(reduceMotion: reduceMotion))
        }

        if model.proxyStatus?.enabled == true || model.isImportingProxy || model.isTestingProxy {
          proxyConnectivityStrip
        }
      }
    }

    @ViewBuilder
    private var proxyConnectivityStrip: some View {
      if model.isImportingProxy || model.isTestingProxy {
        OnboardingStatusBar(
          tone: .neutral,
          isBusy: true,
          message: model.L("检测中…", "Checking…")
        )
      } else if let res = model.proxyTestResult, res.ok {
        let exitBadge = (
          res.countryCode
            ?? model.proxyStatus?.cachedRouteCountryCode
            ?? res.exitIP
            ?? "OK"
        ).uppercased()
        OnboardingStatusBar(
          tone: .success,
          icon: .check,
          message: model.L(
            "已连接 · \(exitBadge)",
            "Connected · \(exitBadge)"
          )
        ) {
          Button(model.L("测试", "Test")) {
            Task { await model.testProxy() }
          }
          .buttonStyle(NativeSecondaryButtonStyle(compact: true))
        }
      } else if let res = model.proxyTestResult, !res.ok {
        OnboardingStatusBar(
          tone: .warning,
          icon: .warning,
          message: model.L("连接失败，请换一个节点", "Can't connect. Try another node")
        ) {
          Button(model.L("重试", "Retry")) {
            Task { await model.testProxy() }
          }
          .buttonStyle(NativeSecondaryButtonStyle(compact: true))
        }
      } else if !(model.proxyStatus?.nodes.isEmpty ?? true) {
        OnboardingStatusBar(
          tone: .neutral,
          icon: .shieldCheck,
          message: model.L(
            "已导入 \(model.proxyStatus?.nodes.count ?? 0) 个节点",
            "\(model.proxyStatus?.nodes.count ?? 0) nodes imported"
          )
        ) {
          Button(model.L("测试", "Test")) {
            Task { await model.testProxy() }
          }
          .buttonStyle(NativeSecondaryButtonStyle(compact: true))
        }
      }
    }

    private var vmContent: some View {
      let items = model.setupStatus?.items ?? []
      let currentStep = model.setupStatus?.currentStep
      let bootstrapDone = items.first(where: { $0.id == "bootstrap" })?.installed == true
      let presetsDone = items.first(where: { $0.id == "presets" })?.installed == true
      let engineDone = setupReady || (bootstrapDone && presetsDone)
      let engineActive = setupRunning && !engineDone
        && (currentStep == "bootstrap" || currentStep == "presets" || currentStep == nil)

      let kernelDone = setupReady || (items.first(where: { $0.id == "kernel" })?.installed == true)
      let kernelActive = setupRunning && !kernelDone && currentStep == "kernel"

      let imageDone = setupReady || (items.first(where: { $0.id == "image" })?.installed == true)
      let imageActive = setupRunning && !imageDone && currentStep == "image"

      let _ = model.localClaudeInstallRevision
      let localClaudeDone = LocalSessionRunner.resolveHostBinary(named: "claude") != nil
      let localClaudeActive = model.isInstallingLocalClaude

      return VStack(alignment: .leading, spacing: 12) {
        OnboardingHairlineGroup {
          vmComponentRow(
            icon: .shieldCheck,
            title: model.L("本机原生 Claude CLI（本地极速）", "Native Claude CLI (Local Fast)"),
            done: localClaudeDone,
            active: localClaudeActive,
            actionTitle: model.L("安装", "Install"),
            action: {
              Task { await model.installLocalNativeClaude() }
            }
          )
          NativeDivider()
          vmComponentRow(
            icon: .cpu,
            title: model.L("沙箱引擎", "Sandbox engine"),
            done: engineDone,
            active: engineActive
          )
          NativeDivider()
          vmComponentRow(
            icon: .downloadSimple,
            title: model.L("Linux 内核", "Linux kernel"),
            done: kernelDone,
            active: kernelActive
          )
          NativeDivider()
          vmComponentRow(
            icon: .terminalWindow,
            title: model.L("系统镜像", "System image"),
            done: imageDone,
            active: imageActive
          )
        }

        if let err = model.setupStatus?.error, !err.isEmpty {
          OnboardingStatusBar(
            tone: .danger,
            icon: .warning,
            message: model.L("下载失败", "Download failed")
          ) {
            HStack(spacing: 6) {
              Button(model.L("更换网络", "Change Network")) {
                NativeMotion.run(NativeMotion.contentSwap, reduceMotion: reduceMotion) {
                  state.step = .proxy
                }
              }
              .buttonStyle(NativeSecondaryButtonStyle(compact: true))

              Button(model.L("重试", "Retry")) {
                Task { await model.prepareSetup() }
              }
              .buttonStyle(NativePrimaryButtonStyle(compact: true))
            }
          }
        }
      }
    }

    private func vmComponentRow(
      icon: PhosphorSymbol,
      title: String,
      done: Bool,
      active: Bool,
      actionTitle: String? = nil,
      action: (() -> Void)? = nil
    ) -> some View {
      OnboardingInfoRow(
        icon: icon,
        iconColor: done
          ? NativePalette.success
          : (active ? NativePalette.accent : NativePalette.textSecondary),
        title: title
      ) {
        if done {
          OnboardingSoftPill(
            text: model.L("已就绪", "Ready"),
            tone: .success,
            showCheck: true
          )
        } else if active {
          HStack(spacing: 6) {
            ProgressView()
              .controlSize(.mini)
            OnboardingSoftPill(
              text: model.L("下载中…", "Downloading…"),
              tone: .accent
            )
          }
        } else if let actionTitle, let action {
          Button(actionTitle, action: action)
            .buttonStyle(NativeSecondaryButtonStyle(compact: true))
        } else {
          OnboardingSoftPill(
            text: model.L("未下载", "Not downloaded"),
            tone: .neutral
          )
        }
      }
    }

    private var folderContent: some View {
      let wsList = model.workspaces?.workspaces ?? []
      let hasPlayground = wsList.contains(where: { $0.path.hasSuffix("agentc-playground") })
      let hasExistingFolder = !wsList.isEmpty && !hasPlayground

      return VStack(alignment: .leading, spacing: 12) {
        OnboardingHairlineGroup {
          OnboardingChoiceRow(
            icon: .folderPlus,
            iconColor: NativePalette.accent,
            title: model.L("选择文件夹…", "Choose a folder…"),
            isSelected: hasExistingFolder
          ) {
            Task { await model.pickAndAddWorkspace() }
          } trailing: {
            EmptyView()
          }

          NativeDivider()

          OnboardingChoiceRow(
            icon: .sparkle,
            iconColor: NativePalette.success,
            title: model.L("新建一个空文件夹试用", "Try it in a new empty folder"),
            isSelected: hasPlayground
          ) {
            Task { await model.createPlaygroundWorkspace() }
          } trailing: {
            EmptyView()
          }
        }

        if let firstWS = wsList.first {
          let displayName = (firstWS.customName?.isEmpty == false) ? firstWS.customName! : firstWS.name
          OnboardingStatusBar(
            tone: .success,
            icon: .check,
            message: wsList.count > 1
              ? model.L("已添加 \(displayName) 等 \(wsList.count) 个项目", "Added \(displayName) and \(wsList.count - 1) more")
              : model.L("已添加 \(displayName)", "Added \(displayName)")
          )
        }

        if model.cliStatus?.installed == true {
          Text(model.L("也可以在终端运行 agentc", "You can also run agentc in Terminal"))
            .font(.ui(.subheadline))
            .foregroundStyle(NativePalette.textTertiary)
        }
      }
    }

    private func go(_ change: () -> Void) {
      NativeMotion.run(NativeMotion.contentSwap, reduceMotion: reduceMotion, change)
    }

    @ViewBuilder
    private var stepFooter: some View {
      switch state.step {
      case .proxy:
        OnboardingSheetFooter {
          OnboardingGhostButton(title: model.L("稍后设置", "Set Up Later")) {
            model.dismissReadinessGuide(markCompleted: true)
          }
        } trailing: {
          Button(model.L("下一步", "Next")) {
            if !setupReady && !setupRunning {
              Task { await model.prepareSetup() }
            }
            go { state.advance() }
          }
          .buttonStyle(NativePrimaryButtonStyle())
        }

      case .vm:
        OnboardingSheetFooter {
          OnboardingGhostButton(title: model.L("上一步", "Back")) {
            go { state.goBack() }
          }
        } trailing: {
          if setupReady || setupRunning {
            Button(
              setupReady
                ? model.L("下一步", "Next")
                : model.L("后台下载并继续", "Continue While Downloading")
            ) {
              go { state.advance() }
            }
            .buttonStyle(NativePrimaryButtonStyle())
          } else {
            Button(model.L("下载", "Download")) {
              Task { await model.prepareSetup() }
            }
            .buttonStyle(NativePrimaryButtonStyle())
          }
        }

      case .folder:
        OnboardingSheetFooter {
          OnboardingGhostButton(title: model.L("上一步", "Back")) {
            go { state.goBack() }
          }
        } trailing: {
          Button(model.L("完成", "Finish")) {
            model.dismissReadinessGuide(markCompleted: true)
          }
          .buttonStyle(NativeSecondaryButtonStyle())

          Button(model.L("添加 AI 账号", "Add an AI Account")) {
            let wsPath: String? = {
              if !model.activeWorkspacePath.isEmpty {
                return model.activeWorkspacePath
              }
              return model.workspaces?.workspaces.first?.path
            }()
            model.handoffFirstRunToAccountWizard(workspacePath: wsPath)
          }
          .buttonStyle(NativePrimaryButtonStyle())
        }
      }
    }
  }

  // MARK: - State Machine 2: New Isolated Account Onboarding Wizard

  struct AccountOnboardingWizardState: Equatable, Sendable {
    enum Intent: String, CaseIterable, Equatable, Sendable {
      case registerNew
      case signInExisting
      case emptySlot
    }

    enum Step: Equatable, Sendable {
      case start
      case net
      case browser
      case install
      case workspace
    }

    enum RouteMode: Equatable, Sendable {
      case followGlobal
      case dedicatedRoute
    }

    var intent: Intent = .registerNew
    var selectedAgentId: String = "claude"
    var routeMode: RouteMode = .followGlobal
    var customProxyNode: String = ""
    var customLandingProxy: String = ""
    var stepIndex: Int = 0
    var createdProfileName: String? = nil
    var selectedWorkspacePaths: Set<String> = []
    var autoRestartRunningVMs: Bool = true

    var steps: [Step] {
      switch intent {
      case .registerNew:
        return [.start, .net, .browser, .install, .workspace]
      case .signInExisting:
        return [.start, .net, .install, .workspace]
      case .emptySlot:
        return [.start, .net, .workspace]
      }
    }

    var currentStep: Step {
      let activeSteps = steps
      guard !activeSteps.isEmpty else { return .start }
      let clamped = min(max(stepIndex, 0), activeSteps.count - 1)
      return activeSteps[clamped]
    }

    var progressFraction: Double {
      let activeSteps = steps
      guard !activeSteps.isEmpty else { return 0 }
      let clamped = min(max(stepIndex, 0), activeSteps.count - 1)
      return Double(clamped + 1) / Double(activeSteps.count)
    }

    var canGoBack: Bool {
      stepIndex > 0
    }

    var illustration: OnboardingIllustration {
      switch currentStep {
      case .start: return .accountStart
      case .net: return .accountNetwork
      case .browser: return .accountBrowser
      case .install: return .accountInstall
      case .workspace: return .accountWorkspace
      }
    }

    mutating func selectIntent(_ newIntent: Intent) {
      intent = newIntent
      let maxIndex = max(steps.count - 1, 0)
      if stepIndex > maxIndex {
        stepIndex = maxIndex
      }
    }

    mutating func advance() {
      let next = stepIndex + 1
      if next < steps.count {
        stepIndex = next
      }
    }

    mutating func goBack() {
      if stepIndex > 0 {
        stepIndex -= 1
      }
    }

    static func generateUniqueSlug(
      agentId: String,
      intent: Intent,
      routeHint: String?,
      existingNames: Set<String>
    ) -> String {
      let rawBase: String = {
        if intent == .emptySlot {
          return "account"
        }
        let lower = agentId.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if lower == "codex" {
          return "chatgpt"
        }
        return lower.isEmpty ? "account" : lower
      }()

      let sanitizedBase = sanitizeSlugToken(rawBase, maxLength: 16) ?? "account"
      let existingLower = Set(existingNames.map { $0.lowercased() })

      func isAcceptable(_ candidate: String) -> Bool {
        guard !candidate.isEmpty, candidate.count <= 24 else { return false }
        guard candidate != "default", candidate != ".", candidate != ".." else { return false }
        guard !candidate.hasPrefix("-"), !candidate.hasSuffix("-"), !candidate.hasPrefix(".") else {
          return false
        }
        guard !existingNames.contains(candidate), !existingLower.contains(candidate.lowercased()) else {
          return false
        }
        return candidate.utf8.allSatisfy { byte in
          (byte >= 97 && byte <= 122) || (byte >= 48 && byte <= 57) || byte == 45
        }
      }

      if let cc = extractCountryCode(from: routeHint) {
        let primary = String("\(sanitizedBase)-\(cc)".prefix(24))
          .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        if isAcceptable(primary) {
          return primary
        }
        for n in 2...999 {
          let suffix = "-\(cc)-\(n)"
          let maxBase = max(1, 24 - suffix.count)
          let trimmedBase = String(sanitizedBase.prefix(maxBase))
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
          let candidate = "\(trimmedBase.isEmpty ? "a" : trimmedBase)\(suffix)"
          if isAcceptable(candidate) {
            return candidate
          }
        }
      }

      for n in 2...999 {
        let suffix = "-\(n)"
        let maxBase = max(1, 24 - suffix.count)
        let trimmedBase = String(sanitizedBase.prefix(maxBase))
          .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        let candidate = "\(trimmedBase.isEmpty ? "a" : trimmedBase)\(suffix)"
        if isAcceptable(candidate) {
          return candidate
        }
      }

      return "\(String(sanitizedBase.prefix(18)))-999"
    }

    private static func sanitizeSlugToken(_ input: String, maxLength: Int) -> String? {
      var chars: [Character] = []
      var previousWasHyphen = false
      for scalar in input.lowercased().unicodeScalars {
        let v = scalar.value
        let isAlphaNum = (v >= 97 && v <= 122) || (v >= 48 && v <= 57)
        if isAlphaNum {
          chars.append(Character(scalar))
          previousWasHyphen = false
        } else if !chars.isEmpty && !previousWasHyphen {
          chars.append("-")
          previousWasHyphen = true
        }
        if chars.count >= maxLength {
          break
        }
      }
      while chars.last == "-" {
        chars.removeLast()
      }
      return chars.isEmpty ? nil : String(chars)
    }

    private static func extractCountryCode(from hint: String?) -> String? {
      guard let raw = hint?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
        return nil
      }

      if raw.count == 2,
        raw.utf8.allSatisfy({ ($0 >= 65 && $0 <= 90) || ($0 >= 97 && $0 <= 122) })
      {
        return raw.lowercased()
      }

      let scalars = Array(raw.unicodeScalars)
      if scalars.count >= 2 {
        for idx in 0..<(scalars.count - 1) {
          let s0 = scalars[idx].value
          let s1 = scalars[idx + 1].value
          if (0x1F1E6...0x1F1FF).contains(s0) && (0x1F1E6...0x1F1FF).contains(s1),
            let c0 = UnicodeScalar(97 + (s0 - 0x1F1E6)),
            let c1 = UnicodeScalar(97 + (s1 - 0x1F1E6))
          {
            return String([Character(c0), Character(c1)])
          }
        }
      }

      let knownCountryTokens: Set<String> = [
        "us", "jp", "sg", "uk", "gb", "de", "hk", "tw", "kr",
        "nl", "fr", "ca", "au", "ch", "se", "ie", "in", "br",
      ]
      var currentASCII = ""
      var tokens: [String] = []
      for scalar in scalars {
        let v = scalar.value
        let isUpper = (v >= 65 && v <= 90)
        let isLower = (v >= 97 && v <= 122)
        if isUpper || isLower {
          currentASCII.append(Character(scalar).lowercased())
        } else if !currentASCII.isEmpty {
          tokens.append(currentASCII)
          currentASCII = ""
        }
      }
      if !currentASCII.isEmpty {
        tokens.append(currentASCII)
      }
      if let matched = tokens.first(where: { knownCountryTokens.contains($0) }) {
        return matched
      }

      let localizedMap: [(needle: String, code: String)] = [
        ("美国", "us"),
        ("日本", "jp"),
        ("新加坡", "sg"),
        ("狮城", "sg"),
        ("英国", "uk"),
        ("德国", "de"),
        ("香港", "hk"),
        ("台湾", "tw"),
        ("韩国", "kr"),
        ("加拿大", "ca"),
        ("澳大利亚", "au"),
        ("澳洲", "au"),
        ("法国", "fr"),
        ("荷兰", "nl"),
      ]
      for entry in localizedMap where raw.contains(entry.needle) {
        return entry.code
      }
      return nil
    }
  }

  struct NativeAccountOnboardingSheet: View {
    @Bindable var model: NativeAppModel
    @State private var state = AccountOnboardingWizardState()
    @State private var didInitialize = false
    @State private var isMaterializingProfile = false
    @State private var didOpenBrowser = false
    @State private var isLaunchingBrowser = false
    @State private var autoTriggeredInstalls: Set<String> = []
    @State private var renameDraft = ""
    @State private var isRenamingProfile = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private struct AgentChoiceMeta {
      let id: String
      let title: String
    }

    private static let brandGridItems: [AgentChoiceMeta] = [
      AgentChoiceMeta(id: "claude", title: "Claude Code"),
      AgentChoiceMeta(id: "codex", title: "Codex CLI"),
      AgentChoiceMeta(id: "agy", title: "Antigravity"),
      AgentChoiceMeta(id: "copilot", title: "Copilot CLI"),
    ]

    private var agentDisplayName: String {
      Self.brandGridItems.first(where: { $0.id == state.selectedAgentId })?.title
        ?? KnownAgentDescriptor.descriptor(for: state.selectedAgentId).name
    }

    private var currentProfileItem: ProfileItem? {
      guard let name = state.createdProfileName else { return nil }
      return model.profiles?.profiles.first(where: { $0.name == name })
    }

    private var currentAgentDetail: InstalledAgentInfo? {
      currentProfileItem?.agentDetails.first(where: { $0.id == state.selectedAgentId })
    }

    private var isAgentInstalled: Bool {
      currentAgentDetail?.installed == true
        || (currentProfileItem?.installedAgents.contains(state.selectedAgentId) == true)
    }

    private var isAgentLoggedIn: Bool {
      currentAgentDetail?.loggedIn == true
        || (currentProfileItem?.loggedInAgents.contains(state.selectedAgentId) == true)
    }

    private var isAgentInstalling: Bool {
      guard let name = state.createdProfileName else { return false }
      return model.updatingAgentProfiles.contains(name)
        || model.updatingAgentKeys.contains("\(name):\(state.selectedAgentId)")
    }

    private var agentInstallError: String? {
      guard let name = state.createdProfileName else { return nil }
      return model.agentUpdateErrors["\(name):\(state.selectedAgentId)"]
    }

    private var staleVMsToRestart: [VMInstanceSnapshot] {
      guard let targetProfile = state.createdProfileName else { return [] }
      var seen = Set<String>()
      var list: [VMInstanceSnapshot] = []
      for path in state.selectedWorkspacePaths {
        for vm in model.runningVMs(forWorkspacePath: path) where vm.profile != targetProfile {
          if seen.insert(vm.sessionId).inserted {
            list.append(vm)
          }
        }
      }
      return list
    }

    private var railItems: [OnboardingStepRailItem] {
      let activeSteps = state.steps
      let netIndex = activeSteps.firstIndex(of: .net) ?? 0
      return activeSteps.enumerated().map { idx, step in
        let canJump = idx <= state.stepIndex || idx <= netIndex || state.createdProfileName != nil
        return OnboardingStepRailItem(
          id: "\(step)-\(idx)",
          index: idx,
          label: stepRailLabel(for: step),
          isEnabled: canJump
        )
      }
    }

    private func stepRailLabel(for step: AccountOnboardingWizardState.Step) -> String {
      switch step {
      case .start: return model.L("账号", "Account")
      case .net: return model.L("线路", "Route")
      case .browser: return model.L("注册", "Sign Up")
      case .install: return model.L("登录", "Sign In")
      case .workspace: return model.L("项目", "Projects")
      }
    }

    var body: some View {
      VStack(spacing: 0) {
        OnboardingSheetHeader(
          title: model.L("新建账号", "New Account"),
          closeHelp: model.L("关闭", "Close"),
          onClose: {
            model.isShowingAccountWizard = false
          }
        )

        OnboardingStepRail(
          items: railItems,
          currentIndex: min(max(state.stepIndex, 0), max(state.steps.count - 1, 0))
        ) { targetIdx in
          guard targetIdx >= 0, targetIdx < state.steps.count else { return }
          state.stepIndex = targetIdx
        }

        VStack(alignment: .leading, spacing: 16) {
          stepHeader
          stepContent
        }
        .padding(.horizontal, OnboardingSheetMetrics.insetH)
        .padding(.top, 16)
        .padding(.bottom, 20)
        .frame(maxWidth: .infinity, minHeight: OnboardingSheetMetrics.bodyMinHeight, alignment: .topLeading)
        .background(NativePalette.surface)

        stepFooter
      }
      .frame(width: OnboardingSheetMetrics.sheetWidth)
      .background(NativePalette.surface)
      .onAppear {
        initializeIfNeeded()
      }
      .task(id: state.currentStep) {
        guard state.currentStep == .install else { return }
        maybeTriggerCleanRoomInstall()
        while !Task.isCancelled && state.currentStep == .install {
          try? await Task.sleep(for: .milliseconds(1500))
          guard !Task.isCancelled, state.currentStep == .install else { break }
          await model.refreshProfilesSnapshotSilently()
        }
      }
    }

    private func initializeIfNeeded() {
      guard !didInitialize else { return }
      didInitialize = true

      let suggested = model.accountWizardSuggestedAgentId
        .trimmingCharacters(in: .whitespacesAndNewlines)
        .lowercased()
      if Self.brandGridItems.contains(where: { $0.id == suggested }) {
        state.selectedAgentId = suggested
      } else {
        state.selectedAgentId = "claude"
      }

      if let pre = model.accountWizardPreselectedWorkspace, !pre.isEmpty {
        state.selectedWorkspacePaths = [pre]
      } else if !model.activeWorkspacePath.isEmpty,
        (model.workspaces?.workspaces ?? []).contains(where: { $0.path == model.activeWorkspacePath })
      {
        state.selectedWorkspacePaths = [model.activeWorkspacePath]
      }

      if model.profiles == nil {
        Task { await model.refreshProfilesSnapshotSilently() }
      }
    }

    private func maybeTriggerCleanRoomInstall() {
      guard let profileName = state.createdProfileName else { return }
      let key = "\(profileName):\(state.selectedAgentId)"
      guard !autoTriggeredInstalls.contains(key) else { return }
      guard !isAgentInstalled, model.setupStatus?.ready == true, !isAgentInstalling else { return }
      autoTriggeredInstalls.insert(key)
      Task {
        await model.updateProfileAgents(
          profileName: profileName,
          agentId: state.selectedAgentId
        )
      }
    }

    @ViewBuilder
    private var stepHeader: some View {
      switch state.currentStep {
      case .start:
        OnboardingEditorialHeader(title: model.L("添加哪种账号？", "What are you adding?"))
      case .net:
        OnboardingEditorialHeader(
          title: model.L("选择线路", "Choose a route"),
          description: model.L("每个账号最好固定一个地区", "It's best to keep one region per account")
        )
      case .browser:
        OnboardingEditorialHeader(
          title: model.L("在专用浏览器里注册", "Sign up in its own browser"),
          description: model.L("使用独立 Cookie 和你选的线路", "It has separate cookies and uses the route you chose")
        )
      case .install:
        OnboardingEditorialHeader(
          title: model.L("安装并登录", "Install and sign in"),
          description: model.L("登录信息只存在这个账号里", "Sign-in details stay in this account")
        )
      case .workspace:
        OnboardingEditorialHeader(title: model.L("名称和项目", "Name and projects"))
      }
    }

    @ViewBuilder
    private var stepContent: some View {
      switch state.currentStep {
      case .start:
        startContent
      case .net:
        netContent
      case .browser:
        browserContent
      case .install:
        installContent
      case .workspace:
        workspaceContent
      }
    }

    private var startContent: some View {
      VStack(alignment: .leading, spacing: 12) {
        OnboardingHairlineGroup {
          intentRow(
            .registerNew, icon: .globe,
            title: model.L("注册新账号", "Sign up for a new account"))
          NativeDivider()
          intentRow(
            .signInExisting, icon: .key,
            title: model.L("登录已有账号", "Sign in to an account I have"))
          NativeDivider()
          intentRow(
            .emptySlot, icon: .userCircle,
            title: model.L("先建好，以后再登录", "Create it now, sign in later"))
        }

        if state.intent != .emptySlot {
          agentGrid
            .transition(NativeMotion.disclosureTransition(reduceMotion: reduceMotion))
        }
      }
    }

    private func intentRow(
      _ intent: AccountOnboardingWizardState.Intent,
      icon: PhosphorSymbol,
      title: String
    ) -> some View {
      let isSelected = state.intent == intent
      return OnboardingChoiceRow(
        icon: icon,
        iconColor: isSelected ? NativePalette.accent : NativePalette.textSecondary,
        title: title,
        isSelected: isSelected
      ) {
        state.selectIntent(intent)
      } trailing: {
        OnboardingRadioIndicator(isSelected: isSelected)
      }
    }

    private var agentGrid: some View {
      let columns = [
        GridItem(.flexible(), spacing: 8),
        GridItem(.flexible(), spacing: 8),
      ]
      return LazyVGrid(columns: columns, spacing: 8) {
        ForEach(Self.brandGridItems, id: \.id) { item in
          let isSelected = state.selectedAgentId == item.id
          MUJIAgentChoiceCard(
            agentId: item.id,
            title: item.title,
            isSelected: isSelected
          ) {
            NativeMotion.run(NativeMotion.selection, reduceMotion: reduceMotion) {
              state.selectedAgentId = item.id
            }
          }
        }
      }
    }

    private var globalRouteTagText: String {
      if let cc = model.proxyStatus?.cachedRouteCountryCode, !cc.isEmpty {
        return cc.uppercased()
      }
      if let node = model.proxyStatus?.selectedNode, !node.isEmpty {
        return String(node.prefix(12))
      }
      return model.L("默认", "Default")
    }

    private var resolvedRouteSummary: String {
      if state.routeMode == .dedicatedRoute {
        let main = state.customProxyNode.isEmpty ? model.L("跟随全局", "Global") : state.customProxyNode
        if !state.customLandingProxy.isEmpty {
          return "\(main) → \(state.customLandingProxy)"
        }
        return main
      }
      return model.L("全局线路 · \(globalRouteTagText)", "Global route · \(globalRouteTagText)")
    }

    private var netContent: some View {
      let nodes = model.proxyStatus?.nodes ?? []
      return VStack(alignment: .leading, spacing: 12) {
        OnboardingHairlineGroup {
          OnboardingChoiceRow(
            icon: .graph,
            iconColor: NativePalette.textSecondary,
            title: model.L("跟随全局线路", "Follow the global route"),
            isSelected: state.routeMode == .followGlobal
          ) {
            state.routeMode = .followGlobal
          } trailing: {
            HStack(spacing: 8) {
              OnboardingSoftPill(text: globalRouteTagText, tone: .neutral)
              OnboardingRadioIndicator(isSelected: state.routeMode == .followGlobal)
            }
          }

          NativeDivider()

          OnboardingChoiceRow(
            icon: .shieldCheck,
            iconColor: NativePalette.success,
            title: model.L("使用专用线路", "Use its own route"),
            isSelected: state.routeMode == .dedicatedRoute
          ) {
            state.routeMode = .dedicatedRoute
          } trailing: {
            HStack(spacing: 8) {
              OnboardingSoftPill(
                text: model.L("推荐", "Recommended"),
                tone: .success
              )
              OnboardingRadioIndicator(isSelected: state.routeMode == .dedicatedRoute)
            }
          }
        }

        if state.routeMode == .dedicatedRoute {
          if nodes.isEmpty {
            OnboardingStatusBar(
              tone: .neutral,
              icon: .warning,
              message: model.L("还没有节点", "No nodes yet")
            ) {
              Button(model.L("导入…", "Import…")) {
                Task { await model.pickProxyYAML() }
              }
              .buttonStyle(NativePrimaryButtonStyle(compact: true))
              .disabled(model.isImportingProxy)
            }
            .transition(NativeMotion.disclosureTransition(reduceMotion: reduceMotion))
          } else {
            OnboardingHairlineGroup {
              HStack(spacing: 8) {
                Text(model.L("节点", "Node"))
                  .font(.ui(.callout, .medium))
                  .foregroundStyle(NativePalette.textSecondary)
                  .frame(width: 78, alignment: .leading)

                NativeDropdown(
                  selection: $state.customProxyNode,
                  options: [
                    .init(value: "", title: model.L("跟随全局", "Global"))
                  ] + nodes.map { .init(value: $0.name, title: $0.name) },
                  leadingIcon: "network",
                  dialogTitle: model.L("节点", "Node")
                )
              }
              .padding(.horizontal, 16)
              .padding(.vertical, 8)

              NativeDivider()

              HStack(spacing: 8) {
                Text(model.L("落地", "Exit node"))
                  .font(.ui(.callout, .medium))
                  .foregroundStyle(NativePalette.textSecondary)
                  .frame(width: 78, alignment: .leading)

                NativeDropdown(
                  selection: $state.customLandingProxy,
                  options: [
                    .init(value: "", title: model.L("无", "None"))
                  ] + nodes.map { .init(value: $0.name, title: $0.name) },
                  leadingIcon: "house",
                  dialogTitle: model.L("落地节点", "Exit node")
                )
              }
              .padding(.horizontal, 16)
              .padding(.vertical, 8)
            }
            .transition(NativeMotion.disclosureTransition(reduceMotion: reduceMotion))
          }
        }
      }
    }

    private var browserContent: some View {
      VStack(alignment: .leading, spacing: 12) {
        OnboardingHairlineGroup {
          HStack(spacing: 12) {
            PhosphorIcon(.globe, size: .xl)
              .foregroundStyle(NativePalette.accent)
              .frame(width: 24, height: 24)
              .background(Color.clear)

            VStack(alignment: .leading, spacing: 2) {
              Text(
                model.L(
                  "\(agentDisplayName) 浏览器",
                  "\(agentDisplayName) browser"
                )
              )
              .font(.ui(.body, .semibold))
              .foregroundStyle(NativePalette.textPrimary)
              .lineLimit(1)

              Text(resolvedRouteSummary)
                .font(.ui(.callout).monospacedDigit())
                .foregroundStyle(NativePalette.textSecondary)
                .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Button {
              guard let profileName = state.createdProfileName else { return }
              didOpenBrowser = true
              isLaunchingBrowser = true
              Task {
                await model.launchOAuthBrowser(
                  profileName: profileName,
                  agentId: state.selectedAgentId
                )
                isLaunchingBrowser = false
              }
            } label: {
              HStack(spacing: 6) {
                if isLaunchingBrowser {
                  ProgressView()
                    .controlSize(.mini)
                }
                Text(model.L("打开浏览器", "Open Browser"))
                PhosphorIcon(.arrowSquareOut, size: .sm)
              }
            }
            .buttonStyle(NativePrimaryButtonStyle())
            .disabled(isLaunchingBrowser)
          }
          .padding(.horizontal, 16)
          .padding(.vertical, 12)
        }

        if didOpenBrowser || currentProfileItem?.browserInitialized == true {
          OnboardingStatusBar(
            tone: .success,
            icon: .check,
            message: model.L(
              "以后可在「账号」页打开",
              "You can open it again from Accounts"
            )
          )
        }
      }
    }

    private var installContent: some View {
      VStack(alignment: .leading, spacing: 12) {
        OnboardingHairlineGroup {
          HStack(spacing: 12) {
            AgentBrandBadge(agentId: state.selectedAgentId, size: 24)

            VStack(alignment: .leading, spacing: 2) {
              Text(model.L("安装 \(agentDisplayName)", "Install \(agentDisplayName)"))
              .font(.ui(.body, .semibold))
              .foregroundStyle(NativePalette.textPrimary)
              .lineLimit(1)

            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if isAgentInstalling {
              HStack(spacing: 6) {
                ProgressView()
                  .controlSize(.mini)
                OnboardingSoftPill(
                  text: model.L("安装中…", "Installing…"),
                  tone: .accent
                )
              }
            } else if isAgentInstalled {
              OnboardingSoftPill(
                text: model.L("已安装", "Installed"),
                tone: .success,
                showCheck: true
              )
            } else if model.setupStatus?.ready != true {
              let preparing = model.setupStatus?.running == true || model.isPreparingSetup
              Button(
                preparing
                  ? model.L("沙箱准备中…", "Preparing…")
                  : model.L("准备沙箱", "Set Up Sandbox")
              ) {
                Task { await model.prepareSetup() }
              }
              .buttonStyle(NativeSecondaryButtonStyle(compact: true))
              .disabled(preparing)
            } else {
              Button(agentInstallError != nil ? model.L("重试", "Retry") : model.L("安装", "Install")) {
                guard let profileName = state.createdProfileName else { return }
                Task {
                  await model.updateProfileAgents(
                    profileName: profileName,
                    agentId: state.selectedAgentId
                  )
                }
              }
              .buttonStyle(NativePrimaryButtonStyle(compact: true))
            }
          }
          .padding(.horizontal, 16)
          .padding(.vertical, 8)
          .frame(minHeight: 50)

          NativeDivider()

          OnboardingInfoRow(
            icon: .key,
            iconColor: isAgentLoggedIn ? NativePalette.success : NativePalette.accent,
            title: model.L("登录", "Sign in")
          ) {
            if isAgentLoggedIn {
              OnboardingSoftPill(
                text: model.L("已登录", "Signed In"),
                tone: .success,
                showCheck: true
              )
            } else {
              HStack(spacing: 6) {
                Button(model.L("终端", "Terminal")) {
                  guard let profileName = state.createdProfileName else { return }
                  Task {
                    await model.launchProfileLoginTerminal(
                      profileName: profileName,
                      agentId: state.selectedAgentId
                    )
                  }
                }
                .buttonStyle(NativeSecondaryButtonStyle(compact: true))
                .disabled(isAgentInstalling)

                OnboardingGhostButton(title: model.L("浏览器", "Browser"), bleedsLeading: false) {
                  guard let profileName = state.createdProfileName else { return }
                  Task {
                    await model.launchOAuthBrowser(
                      profileName: profileName,
                      agentId: state.selectedAgentId
                    )
                  }
                }
              }
            }
          }
        }

        if let err = agentInstallError, !err.isEmpty, !isAgentInstalling, !isAgentInstalled {
          OnboardingStatusBar(
            tone: .danger,
            icon: .warning,
            message: err
          )
        }
      }
    }

    private var workspaceContent: some View {
      let wsList = model.workspaces?.workspaces ?? []

      return VStack(alignment: .leading, spacing: 12) {
        VStack(alignment: .leading, spacing: 6) {
          Text(model.L("账号名称", "Account name"))
            .font(.ui(.subheadline, .medium))
            .foregroundStyle(NativePalette.textTertiary)

          NativeTextField(
            model.L("账号名称", "Account name"),
            text: $renameDraft,
            monospaced: true
          ) {
            Task { await commitProfileRename() }
          }
        }

        OnboardingHairlineGroup {
          if !wsList.isEmpty {
            ScrollView(.vertical) {
              VStack(spacing: 0) {
                ForEach(Array(wsList.enumerated()), id: \.element.path) { idx, ws in
                  if idx > 0 {
                    NativeDivider()
                  }
                  workspaceMultiSelectRow(ws)
                }
              }
            }
            .frame(maxHeight: 152)

            NativeDivider()
          }

          Button {
            Task {
              let before = Set((model.workspaces?.workspaces ?? []).map(\.path))
              await model.pickAndAddWorkspace()
              let after = Set((model.workspaces?.workspaces ?? []).map(\.path))
              for added in after.subtracting(before) {
                state.selectedWorkspacePaths.insert(added)
              }
            }
          } label: {
            HStack(spacing: 8) {
              PhosphorIcon(.plus, size: .md)
                .foregroundStyle(NativePalette.accent)
                .frame(width: 14, height: 14)
                .background(Color.clear)
              Text(model.L("添加项目…", "Add Project…"))
                .font(.ui(.body, .medium))
                .foregroundStyle(NativePalette.accent)
              Spacer(minLength: 4)
            }
            .padding(.horizontal, 16)
            .frame(height: 38)
            .background(NativePalette.surface)
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .focusEffectDisabled()
        }

        if !staleVMsToRestart.isEmpty {
          Button {
            state.autoRestartRunningVMs.toggle()
          } label: {
            HStack(spacing: 8) {
              OnboardingCheckboxIndicator(isChecked: state.autoRestartRunningVMs)
              Text(
                model.L(
                  "立即重启运行中的沙箱",
                  "Restart running sandboxes now"
                )
              )
              .font(.ui(.callout))
              .foregroundStyle(NativePalette.textSecondary)
              Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .focusEffectDisabled()
        }
      }
    }

    private func workspaceMultiSelectRow(_ ws: WorkspaceSummary) -> some View {
      let stdPath = URL(fileURLWithPath: ws.path).standardizedFileURL.path
      let selected = state.selectedWorkspacePaths.contains(ws.path)
        || state.selectedWorkspacePaths.contains(stdPath)
      let title = (ws.customName?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
        ? ws.customName!
        : ws.name
      let isRunning = !model.runningVMs(forWorkspacePath: ws.path).isEmpty

      return Button {
        NativeMotion.run(NativeMotion.selection, reduceMotion: reduceMotion) {
          if selected {
            state.selectedWorkspacePaths.remove(ws.path)
            state.selectedWorkspacePaths.remove(stdPath)
          } else {
            state.selectedWorkspacePaths.insert(ws.path)
          }
        }
      } label: {
        HStack(spacing: 8) {
          OnboardingCheckboxIndicator(isChecked: selected)

          VStack(alignment: .leading, spacing: 1) {
            Text(title)
              .font(.ui(.body, .semibold))
              .foregroundStyle(NativePalette.textPrimary)
              .lineLimit(1)
            Text(abbreviateHomePath(ws.path))
              .font(.ui(.subheadline, mono: true))
              .foregroundStyle(NativePalette.textTertiary)
              .lineLimit(1)
              .truncationMode(.middle)
          }
          .frame(maxWidth: .infinity, alignment: .leading)

          if isRunning {
            OnboardingSoftPill(
              text: model.L("运行中", "Running"),
              tone: .success
            )
          } else if ws.profile != "default" {
            OnboardingSoftPill(
              text: ws.profile,
              tone: ws.profile == state.createdProfileName ? .accent : .neutral
            )
          }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .frame(minHeight: 44)
        .background(selected ? NativePalette.surfaceSubtle : NativePalette.surface)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .focusEffectDisabled()
    }

    @ViewBuilder
    private var stepFooter: some View {
      OnboardingSheetFooter {
        if state.canGoBack {
          OnboardingGhostButton(title: model.L("上一步", "Back")) {
            NativeMotion.run(NativeMotion.contentSwap, reduceMotion: reduceMotion) {
              state.goBack()
            }
          }
        } else {
          OnboardingGhostButton(title: model.L("取消", "Cancel")) {
            model.isShowingAccountWizard = false
          }
        }
      } trailing: {
        switch state.currentStep {
        case .start:
          Button(model.L("下一步", "Next")) {
            NativeMotion.run(NativeMotion.contentSwap, reduceMotion: reduceMotion) {
              state.advance()
            }
          }
          .buttonStyle(NativePrimaryButtonStyle())

        case .net:
          Button {
            Task { await materializeProfileAndAdvance() }
          } label: {
            if isMaterializingProfile {
              HStack(spacing: 6) {
                ProgressView()
                  .controlSize(.mini)
                Text(model.L("创建中…", "Creating…"))
              }
            } else {
              Text(model.L("创建账号", "Create Account"))
            }
          }
          .buttonStyle(NativePrimaryButtonStyle())
          .disabled(isMaterializingProfile)

        case .browser:
          Button(model.L("下一步", "Next")) {
            NativeMotion.run(NativeMotion.contentSwap, reduceMotion: reduceMotion) {
              state.advance()
            }
          }
          .buttonStyle(NativePrimaryButtonStyle())

        case .install:
          Button(model.L("下一步", "Next")) {
            NativeMotion.run(NativeMotion.contentSwap, reduceMotion: reduceMotion) {
              state.advance()
            }
          }
          .buttonStyle(NativePrimaryButtonStyle())

        case .workspace:
          Button(model.L("完成", "Finish")) {
            Task { await finishAndApply() }
          }
          .buttonStyle(NativePrimaryButtonStyle())
          .disabled(isRenamingProfile)
        }
      }
    }

    private func materializeProfileAndAdvance() async {
      guard !isMaterializingProfile else { return }
      isMaterializingProfile = true
      defer { isMaterializingProfile = false }

      let proxyNode: String? = {
        guard state.routeMode == .dedicatedRoute else { return nil }
        let trimmed = state.customProxyNode.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
      }()

      let landingProxy: String? = {
        guard state.routeMode == .dedicatedRoute else { return nil }
        let trimmed = state.customLandingProxy.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
      }()

      let routeHint: String? = {
        if state.routeMode == .dedicatedRoute {
          if let landingProxy { return landingProxy }
          if let proxyNode { return proxyNode }
        }
        return model.proxyStatus?.cachedRouteCountryCode ?? model.proxyStatus?.selectedNode
      }()

      let targetName: String
      if let existing = state.createdProfileName, !existing.isEmpty {
        targetName = existing
      } else {
        let existingNames = Set((model.profiles?.profiles ?? []).map(\.name))
        targetName = AccountOnboardingWizardState.generateUniqueSlug(
          agentId: state.selectedAgentId,
          intent: state.intent,
          routeHint: routeHint,
          existingNames: existingNames
        )
      }

      do {
        _ = try await model.ensureProfileCreatedAndRouted(
          name: targetName,
          proxyNode: proxyNode,
          landingProxy: landingProxy
        )
        state.createdProfileName = targetName
        renameDraft = targetName
        NativeMotion.run(NativeMotion.contentSwap, reduceMotion: reduceMotion) {
          state.advance()
        }
      } catch let err as UIServiceError {
        model.showToast(err.message, isError: true)
      } catch {
        model.showToast(error.localizedDescription, isError: true)
      }
    }

    @discardableResult
    private func commitProfileRename() async -> Bool {
      guard let oldName = state.createdProfileName else { return false }
      let trimmed = renameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !trimmed.isEmpty else { return true }
      if trimmed == oldName {
        return true
      }
      isRenamingProfile = true
      defer { isRenamingProfile = false }
      do {
        let newName = try await model.renameProfileAsync(from: oldName, to: trimmed)
        state.createdProfileName = newName
        renameDraft = newName
        return true
      } catch let err as UIServiceError {
        model.showToast(err.message, isError: true)
        return false
      } catch {
        model.showToast(error.localizedDescription, isError: true)
        return false
      }
    }

    private func finishAndApply() async {
      guard state.createdProfileName != nil else {
        model.isShowingAccountWizard = false
        return
      }
      let trimmedDraft = renameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
      if !trimmedDraft.isEmpty, trimmedDraft != state.createdProfileName {
        let ok = await commitProfileRename()
        if !ok { return }
      }
      guard let profileName = state.createdProfileName else {
        model.isShowingAccountWizard = false
        return
      }

      let defaultAgent: String? = (state.intent == .emptySlot) ? nil : state.selectedAgentId
      let vmsToRestart = state.autoRestartRunningVMs ? staleVMsToRestart : []

      for path in state.selectedWorkspacePaths.sorted() {
        model.assignWorkspaceProfile(
          workspacePath: path,
          profileName: profileName,
          defaultAgentId: defaultAgent,
          showFeedback: false
        )
      }

      model.isShowingAccountWizard = false
      model.showToast(
        model.L(
          "账号「\(profileName)」已就绪",
          "Account '\(profileName)' is ready"
        )
      )

      if !vmsToRestart.isEmpty {
        Task {
          for vm in vmsToRestart {
            await model.restartVM(vm)
          }
        }
      }
    }
  }

  private struct MUJIAgentChoiceCard: View {
    let agentId: String
    let title: String
    let isSelected: Bool
    let action: () -> Void

    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
      Button(action: action) {
        HStack(spacing: 8) {
          AgentBrandBadge(agentId: agentId, size: 24)
          Text(title)
            .font(.ui(.body, .semibold))
            .foregroundStyle(NativePalette.textPrimary)
            .lineLimit(1)
          Spacer(minLength: 4)
          OnboardingRadioIndicator(isSelected: isSelected)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
          RoundedRectangle(cornerRadius: NativeMetrics.cardRadius)
            .fill(
              isSelected
                ? NativePalette.accentSubtle
                : (hovered ? NativePalette.surfaceSubtle : NativePalette.surface)
            )
        )
        .overlay(
          RoundedRectangle(cornerRadius: NativeMetrics.cardRadius)
            .strokeBorder(
              isSelected
                ? NativePalette.accentBorder
                : (hovered ? NativePalette.borderStrong : NativePalette.border),
              lineWidth: 1
            )
        )
        .contentShape(RoundedRectangle(cornerRadius: NativeMetrics.cardRadius))
      }
      .buttonStyle(NativeScalePressButtonStyle(scale: 0.985))
      .focusEffectDisabled()
      .animation(NativeMotion.hover, value: hovered)
      .animation(
        NativeMotion.resolved(NativeMotion.selection, reduceMotion: reduceMotion),
        value: isSelected
      )
      .onHover { hovered = $0 }
    }
  }

  // MARK: - Compact Background Readiness Banner & Shared Button Style Eraser

  struct NativeReadinessCard: View {
    @Bindable var model: NativeAppModel

    private var setupReady: Bool {
      model.setupStatus?.ready == true
    }

    private var setupRunning: Bool {
      model.setupStatus?.running == true || model.isPreparingSetup
    }

    private var statusMessage: String {
      if let err = model.setupStatus?.error, !err.isEmpty {
        return model.L("沙箱下载失败：\(err)", "Sandbox download failed: \(err)")
      }
      if setupRunning {
        let items = model.setupStatus?.items ?? []
        let done = items.filter(\.installed).count
        let total = max(items.count, 4)
        return model.L(
          "正在准备沙箱（\(done)/\(total)）",
          "Setting up the sandbox (\(done)/\(total))"
        )
      }
      if setupReady {
        return model.L("沙箱已就绪", "Sandbox ready")
      }
      return model.L("沙箱还没准备好", "The sandbox isn't set up yet")
    }

    var body: some View {
      HStack(spacing: 8) {
        Group {
          if model.setupStatus?.error != nil {
            PhosphorIcon(.warning, size: .lg)
              .foregroundStyle(NativePalette.danger)
          } else if setupRunning {
            ProgressView()
              .controlSize(.mini)
          } else if setupReady {
            PhosphorIcon(.checkCircle, size: .lg)
              .foregroundStyle(NativePalette.success)
          } else {
            PhosphorIcon(.sparkle, size: .lg)
              .foregroundStyle(NativePalette.accent)
          }
        }
        .frame(width: 18, height: 18)
        .background(Color.clear)

        Text(statusMessage)
          .font(.ui(.body, .medium))
          .foregroundStyle(
            model.setupStatus?.error != nil ? NativePalette.danger : NativePalette.textPrimary
          )
          .lineLimit(1)

        Spacer(minLength: 8)

        if model.setupStatus?.error != nil && !setupRunning {
          Button(model.L("重试", "Retry")) {
            Task { await model.prepareSetup() }
          }
          .buttonStyle(NativeSecondaryButtonStyle(compact: true))
        }

        Button(model.L("继续设置", "Continue Setup")) {
          model.showReadinessGuide = true
        }
        .buttonStyle(NativePrimaryButtonStyle(compact: true))
      }
      .padding(.horizontal, 16)
      .padding(.vertical, 8)
      .background(
        NativePalette.surface,
        in: RoundedRectangle(cornerRadius: NativeMetrics.cardRadius)
      )
      .overlay(
        RoundedRectangle(cornerRadius: NativeMetrics.cardRadius)
          .strokeBorder(NativePalette.border, lineWidth: 1)
      )
    }
  }

  struct AnyButtonStyle: ButtonStyle {
    private let _makeBody: (Configuration) -> AnyView

    init<S: ButtonStyle>(_ style: S) {
      self._makeBody = { configuration in
        AnyView(style.makeBody(configuration: configuration))
      }
    }

    func makeBody(configuration: Configuration) -> some View {
      _makeBody(configuration)
    }
  }
#endif
