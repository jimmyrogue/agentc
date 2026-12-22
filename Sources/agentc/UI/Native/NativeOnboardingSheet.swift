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
    let stepIndex: Int
    let totalSteps: Int
    let progressFraction: Double
    let closeHelp: String
    let onClose: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
      VStack(spacing: 0) {
        HStack(spacing: 8) {
          Text(title)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(NativePalette.textPrimary)
            .lineLimit(1)

          Text("\(stepIndex + 1) / \(max(totalSteps, 1))")
            .font(.system(size: 11.5, weight: .regular, design: .monospaced).monospacedDigit())
            .foregroundStyle(NativePalette.textTertiary)
            .lineLimit(1)

          Spacer(minLength: 8)

          Button(action: onClose) {
            PhosphorIcon(.x, size: 13)
          }
          .buttonStyle(NativeIconButtonStyle())
          .focusEffectDisabled()
          .help(closeHelp)
        }
        .padding(.horizontal, 16)
        .frame(height: OnboardingSheetMetrics.headerHeight)
        .background(NativePalette.surface)

        ZStack(alignment: .leading) {
          Divider()
          GeometryReader { geo in
            let clamped = min(max(progressFraction, 0.05), 1.0)
            Rectangle()
              .fill(NativePalette.textPrimary)
              .frame(width: max(12, geo.size.width * clamped), height: 2)
              .animation(
                reduceMotion ? NativeMotion.reducedFade : NativeMotion.tabIndicator,
                value: clamped
              )
          }
          .frame(height: 2)
        }
        .frame(height: 2)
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
        HStack(spacing: items.count >= 6 ? 14 : 18) {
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
                HStack(spacing: 4) {
                  Text(String(format: "%02d", item.index + 1))
                    .font(.system(size: 11, weight: isActive ? .semibold : .regular, design: .monospaced).monospacedDigit())
                  Text(item.label)
                    .font(.system(size: 11.5, weight: isActive ? .semibold : .regular))
                    .lineLimit(1)
                }
                .foregroundStyle(
                  isActive
                    ? NativePalette.textPrimary
                    : (isDone ? NativePalette.textSecondary : NativePalette.textTertiary)
                )
                Spacer(minLength: 0)
                Rectangle()
                  .fill(isActive ? NativePalette.textPrimary : Color.clear)
                  .frame(height: 1.5)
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
        .padding(.horizontal, 22)
        .frame(height: OnboardingSheetMetrics.railHeight)
        .background(NativePalette.surface)

        Divider()
      }
    }
  }

  private struct OnboardingEditorialHeader: View {
    let title: String
    let description: String

    var body: some View {
      VStack(alignment: .leading, spacing: 4) {
        Text(title)
          .font(.system(size: 16, weight: .semibold))
          .foregroundStyle(NativePalette.textPrimary)
          .lineLimit(1)

        Text(description)
          .font(.system(size: 12))
          .foregroundStyle(NativePalette.textSecondary)
          .fixedSize(horizontal: false, vertical: true)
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
          PhosphorIcon(.check, size: 10)
        }
        Text(text)
          .font(.system(size: 11, weight: .semibold).monospacedDigit())
          .lineLimit(1)
      }
      .foregroundStyle(tone.foreground)
      .padding(.horizontal, 7)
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
            isSelected ? NativePalette.textPrimary : NativePalette.borderStrong,
            lineWidth: 1.25
          )
          .frame(width: 14, height: 14)

        if isSelected {
          Circle()
            .fill(NativePalette.textPrimary)
            .frame(width: 6, height: 6)
        }
      }
    }
  }

  private struct OnboardingCheckboxIndicator: View {
    let isChecked: Bool

    var body: some View {
      ZStack {
        RoundedRectangle(cornerRadius: 3)
          .fill(isChecked ? NativePalette.primaryBg : Color.clear)
          .frame(width: 14, height: 14)
        RoundedRectangle(cornerRadius: 3)
          .strokeBorder(
            isChecked ? NativePalette.primaryBg : NativePalette.borderStrong,
            lineWidth: 1.25
          )
          .frame(width: 14, height: 14)

        if isChecked {
          PhosphorIcon(.check, size: 9)
            .foregroundStyle(NativePalette.primaryFg)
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
      HStack(spacing: 11) {
        PhosphorIcon(icon, size: 16)
          .foregroundStyle(iconColor)
          .frame(width: 20, height: 20)
          .background(Color.clear)

        VStack(alignment: .leading, spacing: 2) {
          Text(title)
            .font(.system(size: 12.5, weight: .semibold))
            .foregroundStyle(NativePalette.textPrimary)
            .lineLimit(1)
          if let subtitle, !subtitle.isEmpty {
            Text(subtitle)
              .font(.system(size: 11.5))
              .foregroundStyle(NativePalette.textSecondary)
              .lineLimit(1)
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)

        trailing()
      }
      .padding(.horizontal, 14)
      .padding(.vertical, 10)
      .frame(minHeight: 46)
      .background(NativePalette.surface)
    }
  }

  private struct OnboardingChoiceRow<Trailing: View>: View {
    let icon: PhosphorSymbol
    let iconColor: Color
    let title: String
    let subtitle: String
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
        HStack(spacing: 11) {
          Group {
            if isBusy {
              ProgressView()
                .controlSize(.mini)
            } else {
              PhosphorIcon(icon, size: 16)
                .foregroundStyle(iconColor)
            }
          }
          .frame(width: 20, height: 20)
          .background(Color.clear)

          VStack(alignment: .leading, spacing: 2) {
            Text(title)
              .font(.system(size: 12.5, weight: .semibold))
              .foregroundStyle(NativePalette.textPrimary)
              .lineLimit(1)
            Text(subtitle)
              .font(.system(size: 11.5))
              .foregroundStyle(NativePalette.textSecondary)
              .lineLimit(1)
          }
          .frame(maxWidth: .infinity, alignment: .leading)

          trailing()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(minHeight: 48)
        .background(
          isSelected
            ? NativePalette.surfaceSubtle
            : (hovered ? NativePalette.surfaceSubtle.opacity(0.55) : NativePalette.surface)
        )
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .focusEffectDisabled()
      .animation(NativeMotion.hover, value: hovered)
      .animation(
        reduceMotion ? NativeMotion.reducedFade : NativeMotion.selection,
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
          PhosphorIcon(icon, size: 13)
            .foregroundStyle(tone.foreground)
            .background(Color.clear)
        }

        Text(message)
          .font(.system(size: 12, weight: .medium))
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
    let title: String
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
      Button(action: action) {
        Text(title)
          .font(.system(size: 12, weight: .medium))
          .foregroundStyle(hovered ? NativePalette.textPrimary : NativePalette.textSecondary)
          .padding(.horizontal, 10)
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
    }
  }

  private struct OnboardingSheetFooter<Leading: View, Trailing: View>: View {
    @ViewBuilder let leading: () -> Leading
    @ViewBuilder let trailing: () -> Trailing

    var body: some View {
      VStack(spacing: 0) {
        Divider()
        HStack(spacing: 10) {
          leading()
          Spacer(minLength: 8)
          trailing()
        }
        .padding(.horizontal, 18)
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
      case welcome = 0
      case proxy = 1
      case vm = 2
      case folder = 3
      case ready = 4
    }

    enum ProxyChoice: Equatable, Sendable {
      case detected(String)
      case manual
      case directOverseas
    }

    var step: Step = .welcome
    var proxyChoice: ProxyChoice = .directOverseas
    var manualProxyInput: String = ""
    var showManualInput: Bool = false

    var progressFraction: Double {
      Double(step.rawValue + 1) / 5.0
    }

    var canGoBack: Bool {
      step != .welcome
    }

    var illustration: OnboardingIllustration {
      switch step {
      case .welcome: return .firstWelcome
      case .proxy: return .firstProxy
      case .vm: return .firstVM
      case .folder: return .firstFolder
      case .ready: return .firstReady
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

    private var installedTerminals: [TerminalOption] {
      (model.terminals?.terminals ?? []).filter { $0.installed && $0.id != "copy" }
    }

    private var currentTerminalTitle: String {
      let selectedId = model.terminals?.selectedTerminal ?? "terminal"
      if let match = installedTerminals.first(where: { $0.id == selectedId }) {
        return match.name
      }
      return installedTerminals.first?.name ?? "Terminal"
    }

    private var railItems: [OnboardingStepRailItem] {
      [
        OnboardingStepRailItem(id: "welcome", index: 0, label: model.L("环境", "Setup"), isEnabled: true),
        OnboardingStepRailItem(id: "proxy", index: 1, label: model.L("网络", "Network"), isEnabled: true),
        OnboardingStepRailItem(id: "vm", index: 2, label: model.L("沙箱", "Sandbox"), isEnabled: true),
        OnboardingStepRailItem(id: "folder", index: 3, label: model.L("项目", "Project"), isEnabled: true),
        OnboardingStepRailItem(id: "ready", index: 4, label: model.L("完成", "Done"), isEnabled: true),
      ]
    }

    var body: some View {
      VStack(spacing: 0) {
        OnboardingSheetHeader(
          title: model.L("开箱引导", "Setup Guide"),
          stepIndex: state.step.rawValue,
          totalSteps: FirstRunOnboardingState.Step.allCases.count,
          progressFraction: state.progressFraction,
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
        .padding(.horizontal, 22)
        .padding(.top, 18)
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
      case .welcome:
        OnboardingEditorialHeader(
          title: model.L("欢迎使用 agentc", "Welcome to agentc"),
          description: model.L(
            "给每个 AI 分配独立的沙箱空间与固定海外线路，先确认本机基础环境。",
            "Give each AI an isolated sandbox and dedicated exit route. First, confirm your Mac environment."
          )
        )
      case .proxy:
        OnboardingEditorialHeader(
          title: model.L("连接海外网络", "Connect Overseas Network"),
          description: model.L(
            "下载隔离沙箱镜像与登录海外 AI 账号都需要先连通海外出口。",
            "A working connection keeps sandbox image downloads and AI sign-in smooth."
          )
        )
      case .vm:
        OnboardingEditorialHeader(
          title: model.L("准备隔离沙箱", "Prepare Isolated Sandbox"),
          description: model.L(
            "首次运行需准备轻量 Linux 沙箱环境（仅下载一次），防止 AI 误触本机其他文件。",
            "First-time setup prepares a lightweight Linux sandbox once so AI never touches other files on your Mac."
          )
        )
      case .folder:
        OnboardingEditorialHeader(
          title: model.L("放进第一个项目文件夹", "Add Your First Project"),
          description: model.L(
            "AI 只能读写你放进来的这个文件夹，绝对碰不到桌面和其他私人文件。",
            "AI can only read and edit this folder, keeping the rest of your Mac untouched."
          )
        )
      case .ready:
        OnboardingEditorialHeader(
          title: model.L("环境已全部配好", "Everything Is Ready"),
          description: model.L(
            "接下来配好第一个独立 AI 账号，就能直接开始写代码。",
            "Set up your first isolated AI account next and start coding right away."
          )
        )
      }
    }

    @ViewBuilder
    private var stepContent: some View {
      switch state.step {
      case .welcome:
        welcomeContent
      case .proxy:
        proxyContent
      case .vm:
        vmContent
      case .folder:
        folderContent
      case .ready:
        readyContent
      }
    }

    private var welcomeContent: some View {
      let cmdReady = model.cliStatus?.installed == true
      return OnboardingHairlineGroup {
        OnboardingInfoRow(
          icon: .cpu,
          iconColor: NativePalette.success,
          title: model.L("Apple Silicon 虚拟化", "Apple Silicon Virtualization"),
          subtitle: model.L(
            "支持原生轻量虚拟机，运行安全隔离沙箱",
            "Supports native lightweight VMs for isolated sandboxes"
          )
        ) {
          OnboardingSoftPill(
            text: model.L("已就绪", "Ready"),
            tone: .success,
            showCheck: true
          )
        }

        Divider()

        OnboardingInfoRow(
          icon: .terminalWindow,
          iconColor: cmdReady ? NativePalette.success : NativePalette.warning,
          title: model.L("终端命令 (agentc)", "Terminal Command (agentc)"),
          subtitle: model.L(
            "关联后可在终端直接输入 agentc 启动项目",
            "Run agentc directly in Terminal once linked"
          )
        ) {
          if cmdReady {
            OnboardingSoftPill(
              text: model.L("已关联", "Linked"),
              tone: .success,
              showCheck: true
            )
          } else {
            Button(model.L("一键关联", "Auto Link")) {
              model.autoConfigureCLIAndShellPathSilently()
            }
            .buttonStyle(NativeSecondaryButtonStyle(compact: true))
          }
        }

        Divider()

        OnboardingInfoRow(
          icon: .terminal,
          iconColor: NativePalette.accent,
          title: model.L("默认启动终端：\(currentTerminalTitle)", "Terminal: \(currentTerminalTitle)"),
          subtitle: model.L(
            "点击项目「打开 AI」或 Shell 时默认唤起此终端",
            "Used automatically when launching AI sessions or Shell"
          )
        ) {
          if !installedTerminals.isEmpty {
            NativeMenuButton(
              compact: true,
              dialogTitle: model.L("选择默认终端", "Select Default Terminal"),
              entries: {
                installedTerminals.map { term in
                  .item(
                    term.name,
                    checked: term.id == (model.terminals?.selectedTerminal ?? "terminal"),
                    systemImage: "terminal"
                  ) {
                    model.selectTerminal(id: term.id)
                  }
                }
              }
            ) {
              HStack(spacing: 4) {
                Text(model.L("切换", "Switch"))
                  .font(.system(size: 11.5, weight: .medium))
                  .foregroundStyle(NativePalette.textPrimary)
                PhosphorIcon(.caretDown, size: 10)
                  .foregroundStyle(NativePalette.textSecondary)
              }
            }
          }
        }

        if let firstProxy = model.detectedProxySources.first {
          Divider()
          OnboardingInfoRow(
            icon: .shieldCheck,
            iconColor: NativePalette.accent,
            title: model.L("已检测到 \(firstProxy.appName)", "Detected \(firstProxy.appName)"),
            subtitle: model.L(
              "下一步可一键导入现有 \(firstProxy.nodeCount) 个海外节点",
              "Import \(firstProxy.nodeCount) existing proxy nodes in the next step"
            )
          ) {
            OnboardingSoftPill(
              text: model.L("已发现", "Found"),
              tone: .accent
            )
          }
        }
      }
    }

    private var proxyContent: some View {
      let detected = Array(model.detectedProxySources.prefix(2))
      return VStack(alignment: .leading, spacing: 12) {
        OnboardingHairlineGroup {
          ForEach(Array(detected.enumerated()), id: \.element.id) { idx, src in
            if idx > 0 {
              Divider()
            }
            let choice = FirstRunOnboardingState.ProxyChoice.detected(src.configPath)
            let isSelected = state.proxyChoice == choice
            OnboardingChoiceRow(
              icon: .shieldCheck,
              iconColor: NativePalette.success,
              title: model.L("一键导入 \(src.appName)", "One-Click Import \(src.appName)"),
              subtitle: model.L(
                "自动同步本机已配置的节点，无需手动填代理",
                "Automatically sync nodes from this app without manual setup"
              ),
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
                    ? model.L("\(src.nodeCount) 节点", "\(src.nodeCount) nodes")
                    : model.L("本机已装", "Detected"),
                  tone: .success
                )
                OnboardingRadioIndicator(isSelected: isSelected)
              }
            }
          }

          if !detected.isEmpty {
            Divider()
          }

          OnboardingChoiceRow(
            icon: .linkSimple,
            iconColor: NativePalette.accent,
            title: model.L("粘贴订阅链接或本地 YAML 文件", "Paste Subscription Link or Local YAML"),
            subtitle: model.L(
              "支持机场订阅地址、节点链接或 Clash YAML",
              "Supports subscription URLs, node links, or Clash YAML"
            ),
            isSelected: state.proxyChoice == .manual
          ) {
            didUserPickProxyChoice = true
            state.selectProxyChoice(.manual)
          } trailing: {
            OnboardingRadioIndicator(isSelected: state.proxyChoice == .manual)
          }

          Divider()

          OnboardingChoiceRow(
            icon: .globe,
            iconColor: NativePalette.textSecondary,
            title: model.L("我已在海外，直接联网", "I'm Overseas, Direct Connection"),
            subtitle: model.L(
              "跳过代理配置，使用当前本机直连网络",
              "Skip proxy setup and use direct internet access"
            ),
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
              model.L("https://... 或本地 YAML 路径", "https://... or local YAML path"),
              text: $state.manualProxyInput,
              monospaced: true
            ) {
              Task {
                await model.importProxy(source: state.manualProxyInput)
                await model.testProxy()
              }
            }

            Button(model.L("选文件", "Pick File")) {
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
          message: model.L("正在检测出口连通性…", "Checking exit connectivity…")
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
            "出口连通正常 · \(exitBadge)",
            "Connected · Exit \(exitBadge)"
          )
        ) {
          Button(model.L("测速", "Test")) {
            Task { await model.testProxy() }
          }
          .buttonStyle(NativeSecondaryButtonStyle(compact: true))
        }
      } else if let res = model.proxyTestResult, !res.ok {
        OnboardingStatusBar(
          tone: .warning,
          icon: .warning,
          message: model.L("连接未通，建议换条线路重试", "Connection failed — try another node")
        ) {
          Button(model.L("点此重试", "Retry")) {
            Task { await model.testProxy() }
          }
          .buttonStyle(NativeSecondaryButtonStyle(compact: true))
        }
      } else if !(model.proxyStatus?.nodes.isEmpty ?? true) {
        OnboardingStatusBar(
          tone: .neutral,
          icon: .shieldCheck,
          message: model.L(
            "已载入 \(model.proxyStatus?.nodes.count ?? 0) 个节点，点击右侧测速",
            "Loaded \(model.proxyStatus?.nodes.count ?? 0) nodes — click Test to verify"
          )
        ) {
          Button(model.L("测速", "Test")) {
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

      return VStack(alignment: .leading, spacing: 12) {
        OnboardingHairlineGroup {
          vmComponentRow(
            icon: .cpu,
            title: model.L("隔离引擎", "Isolation Engine"),
            subtitle: model.L(
              "macOS 原生 Apple Container 虚拟化驱动与预设",
              "Native macOS virtualization driver & sandbox presets"
            ),
            done: engineDone,
            active: engineActive
          )
          Divider()
          vmComponentRow(
            icon: .downloadSimple,
            title: model.L("Apple 虚拟内核", "Apple Virtual Kernel"),
            subtitle: model.L(
              "隔离容器专用的精简 Linux 内核",
              "Minimal Linux kernel dedicated to isolated containers"
            ),
            done: kernelDone,
            active: kernelActive
          )
          Divider()
          vmComponentRow(
            icon: .terminalWindow,
            title: model.L("Linux 基础环境", "Linux Base Environment"),
            subtitle: model.L(
              "内置 Node、Git 与常见开发工具链",
              "Preinstalled Node, Git, and core developer tools"
            ),
            done: imageDone,
            active: imageActive
          )
        }

        if let err = model.setupStatus?.error, !err.isEmpty {
          OnboardingStatusBar(
            tone: .danger,
            icon: .warning,
            message: model.L("下载受阻，可切换网络后重试", "Download interrupted — check network & retry")
          ) {
            HStack(spacing: 6) {
              Button(model.L("返回换网络", "Change Network")) {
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
      subtitle: String,
      done: Bool,
      active: Bool
    ) -> some View {
      OnboardingInfoRow(
        icon: icon,
        iconColor: done
          ? NativePalette.success
          : (active ? NativePalette.accent : NativePalette.textSecondary),
        title: title,
        subtitle: subtitle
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
              text: model.L("下载准备中…", "Preparing…"),
              tone: .accent
            )
          }
        } else {
          OnboardingSoftPill(
            text: model.L("待下载", "Pending"),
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
            title: model.L("选择已有代码文件夹…", "Choose Existing Code Folder…"),
            subtitle: model.L(
              "从访达挑选你要让 AI 协助开发的本地项目",
              "Pick a local repository or project directory in Finder"
            ),
            isSelected: hasExistingFolder
          ) {
            Task { await model.pickAndAddWorkspace() }
          } trailing: {
            OnboardingSoftPill(
              text: model.L("访达", "Finder"),
              tone: .neutral
            )
          }

          Divider()

          OnboardingChoiceRow(
            icon: .sparkle,
            iconColor: NativePalette.success,
            title: model.L("一键创建体验文件夹", "Create Playground Folder"),
            subtitle: model.L(
              "自动新建空白试玩目录，零风险体验隔离效果",
              "Create an empty playground folder to test safely"
            ),
            isSelected: hasPlayground
          ) {
            Task { await model.createPlaygroundWorkspace() }
          } trailing: {
            OnboardingSoftPill(
              text: model.L("零配置", "Instant"),
              tone: .success
            )
          }
        }

        if let firstWS = wsList.first {
          let displayName = (firstWS.customName?.isEmpty == false) ? firstWS.customName! : firstWS.name
          OnboardingStatusBar(
            tone: .success,
            icon: .check,
            message: model.L(
              "已添加项目：\(displayName)  \(abbreviateHomePath(firstWS.path))",
              "Added: \(displayName)  \(abbreviateHomePath(firstWS.path))"
            )
          ) {
            Text(model.L("\(wsList.count) 个项目", "\(wsList.count) project(s)"))
              .font(.system(size: 11.5, weight: .medium).monospacedDigit())
              .foregroundStyle(NativePalette.success)
          }
        }
      }
    }

    private var readyContent: some View {
      let networkDetail: String = {
        if model.proxyStatus?.enabled == true {
          let code = (
            model.proxyTestResult?.countryCode
              ?? model.proxyStatus?.cachedRouteCountryCode
              ?? model.proxyStatus?.selectedNode
              ?? ""
          )
          return code.isEmpty ? model.L("已开启", "Enabled") : code
        }
        return model.L("直连模式", "Direct")
      }()

      let sandboxDetail: String = {
        if setupReady { return "Apple Container" }
        if setupRunning { return model.L("后台下载中", "Preparing") }
        return model.L("可稍后完成", "Pending")
      }()

      let projectDetail: String = {
        if let first = model.workspaces?.workspaces.first {
          return (first.customName?.isEmpty == false) ? first.customName! : first.name
        }
        return model.L("稍后添加", "Add later")
      }()

      return OnboardingHairlineGroup {
        OnboardingInfoRow(
          icon: .shieldCheck,
          iconColor: NativePalette.success,
          title: model.L("防封网络已就绪", "Network Configured")
        ) {
          Text(networkDetail)
            .font(.system(size: 12, weight: .medium, design: .monospaced))
            .foregroundStyle(NativePalette.success)
            .lineLimit(1)
        }

        Divider()

        OnboardingInfoRow(
          icon: .terminalWindow,
          iconColor: setupReady ? NativePalette.success : NativePalette.accent,
          title: model.L("隔离沙箱已就绪", "Isolated Sandbox")
        ) {
          Text(sandboxDetail)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(NativePalette.textSecondary)
            .lineLimit(1)
        }

        Divider()

        OnboardingInfoRow(
          icon: .folderSimple,
          iconColor: NativePalette.success,
          title: model.L("首个项目已加入", "Workspace Ready")
        ) {
          Text(projectDetail)
            .font(.system(size: 12, weight: .medium, design: .monospaced))
            .foregroundStyle(NativePalette.textSecondary)
            .lineLimit(1)
        }
      }
    }

    @ViewBuilder
    private var stepFooter: some View {
      switch state.step {
      case .welcome:
        OnboardingSheetFooter {
          OnboardingGhostButton(title: model.L("稍后配置", "Set Up Later")) {
            model.dismissReadinessGuide(markCompleted: true)
          }
        } trailing: {
          Button(model.L("开始配置 →", "Start Setup →")) {
            NativeMotion.run(NativeMotion.contentSwap, reduceMotion: reduceMotion) {
              state.advance()
            }
          }
          .buttonStyle(NativePrimaryButtonStyle())
        }

      case .proxy:
        OnboardingSheetFooter {
          OnboardingGhostButton(title: model.L("上一步", "Back")) {
            NativeMotion.run(NativeMotion.contentSwap, reduceMotion: reduceMotion) {
              state.goBack()
            }
          }
        } trailing: {
          Button(model.L("下一步：准备沙箱 →", "Next: Sandbox →")) {
            if !setupReady && !setupRunning {
              Task { await model.prepareSetup() }
            }
            NativeMotion.run(NativeMotion.contentSwap, reduceMotion: reduceMotion) {
              state.advance()
            }
          }
          .buttonStyle(NativePrimaryButtonStyle())
        }

      case .vm:
        OnboardingSheetFooter {
          if setupRunning {
            OnboardingGhostButton(
              title: model.L("后台继续下载，先下一步", "Continue in background, next")
            ) {
              NativeMotion.run(NativeMotion.contentSwap, reduceMotion: reduceMotion) {
                state.advance()
              }
            }
          } else {
            OnboardingGhostButton(title: model.L("上一步", "Back")) {
              NativeMotion.run(NativeMotion.contentSwap, reduceMotion: reduceMotion) {
                state.goBack()
              }
            }
          }
        } trailing: {
          if setupReady {
            Button(model.L("下一步：添加项目 →", "Next: Project →")) {
              NativeMotion.run(NativeMotion.contentSwap, reduceMotion: reduceMotion) {
                state.advance()
              }
            }
            .buttonStyle(NativePrimaryButtonStyle())
          } else if setupRunning {
            Button {
            } label: {
              HStack(spacing: 6) {
                ProgressView()
                  .controlSize(.mini)
                Text(model.L("正在下载准备…", "Preparing…"))
              }
            }
            .buttonStyle(NativePrimaryButtonStyle())
            .disabled(true)
          } else {
            Button(model.L("开始下载准备", "Start Setup")) {
              Task { await model.prepareSetup() }
            }
            .buttonStyle(NativePrimaryButtonStyle())
          }
        }

      case .folder:
        let hasWS = !(model.workspaces?.workspaces.isEmpty ?? true)
        OnboardingSheetFooter {
          if !hasWS {
            OnboardingGhostButton(title: model.L("先跳过此步", "Skip for now")) {
              NativeMotion.run(NativeMotion.contentSwap, reduceMotion: reduceMotion) {
                state.advance()
              }
            }
          } else {
            OnboardingGhostButton(title: model.L("上一步", "Back")) {
              NativeMotion.run(NativeMotion.contentSwap, reduceMotion: reduceMotion) {
                state.goBack()
              }
            }
          }
        } trailing: {
          Button(model.L("完成开箱 →", "Finish Setup →")) {
            NativeMotion.run(NativeMotion.contentSwap, reduceMotion: reduceMotion) {
              state.advance()
            }
          }
          .buttonStyle(NativePrimaryButtonStyle())
        }

      case .ready:
        OnboardingSheetFooter {
          OnboardingGhostButton(title: model.L("跳过，进入工作台", "Skip, Enter App")) {
            model.dismissReadinessGuide(markCompleted: true)
          }
        } trailing: {
          Button(model.L("接着配置第一个 AI 账号 →", "Set Up First AI Account →")) {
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
      case tools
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
        return [.start, .tools, .net, .browser, .install, .workspace]
      case .signInExisting:
        return [.start, .tools, .net, .install, .workspace]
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
      case .tools: return .accountTools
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
      let zhDesc: String
      let enDesc: String
    }

    private static let brandGridItems: [AgentChoiceMeta] = [
      AgentChoiceMeta(
        id: "claude",
        title: "Claude Code",
        zhDesc: "Anthropic 官方终端助手",
        enDesc: "Official Anthropic CLI assistant"
      ),
      AgentChoiceMeta(
        id: "codex",
        title: "Codex CLI",
        zhDesc: "OpenAI 官方终端助手",
        enDesc: "Official OpenAI CLI assistant"
      ),
      AgentChoiceMeta(
        id: "agy",
        title: "Antigravity",
        zhDesc: "Google 多模型编程助手",
        enDesc: "Google multi-model assistant"
      ),
      AgentChoiceMeta(
        id: "copilot",
        title: "Copilot CLI",
        zhDesc: "GitHub 终端编程助手",
        enDesc: "GitHub terminal assistant"
      ),
    ]

    private var agentDisplayName: String {
      Self.brandGridItems.first(where: { $0.id == state.selectedAgentId })?.title
        ?? KnownAgentDescriptor.descriptor(for: state.selectedAgentId).name
    }

    private var currentProfileName: String {
      state.createdProfileName ?? "account"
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
      case .start: return model.L("方式", "Mode")
      case .tools: return "AI"
      case .net: return model.L("线路", "Route")
      case .browser: return model.L("开号", "Web")
      case .install: return model.L("安装登录", "Setup")
      case .workspace: return model.L("绑定项目", "Bind")
      }
    }

    var body: some View {
      VStack(spacing: 0) {
        OnboardingSheetHeader(
          title: model.L("新建账号", "New Account"),
          stepIndex: min(max(state.stepIndex, 0), max(state.steps.count - 1, 0)),
          totalSteps: state.steps.count,
          progressFraction: state.progressFraction,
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
        .padding(.horizontal, 22)
        .padding(.top, 18)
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
        OnboardingEditorialHeader(
          title: model.L("准备怎么使用这个新账号？", "How Will You Use This Account?"),
          description: model.L(
            "按当前情况选择，系统会自动跳过不需要的步骤。",
            "Choose your starting point and unnecessary steps will be skipped automatically."
          )
        )
      case .tools:
        OnboardingEditorialHeader(
          title: model.L("这个账号主要用哪个 AI？", "Which AI Will You Use?"),
          description: model.L(
            "每个账号独享自己的安装目录与登录凭证，绝不和旧号串号。",
            "Each account gets its own isolated installation and credentials."
          )
        )
      case .net:
        OnboardingEditorialHeader(
          title: model.L("给它分配哪条防封线路？", "Choose Its Network Route"),
          description: model.L(
            "一账号固定一地区出口，可大幅降低风控与封号概率。",
            "Pinning one account to one consistent exit region keeps it safe."
          )
        )
      case .browser:
        OnboardingEditorialHeader(
          title: model.L("先在专属浏览器完成注册与付费", "Register in Dedicated Browser"),
          description: model.L(
            "此浏览器独享 Cookie 与环境指纹，并自动走上面选定的固定出口，不与本机浏览器串号。",
            "Uses isolated cookies and your chosen exit route, separate from your main browser."
          )
        )
      case .install:
        OnboardingEditorialHeader(
          title: model.L("在独立空间全新安装并登录", "Fresh Install & Sign In"),
          description: model.L(
            "官方纯净安装，不拷贝本机旧配置；登录后凭证仅保存在此账号隔离目录内。",
            "Clean-room official install; credentials stay strictly inside this account."
          )
        )
      case .workspace:
        OnboardingEditorialHeader(
          title: model.L("起个名字并绑定到项目", "Name & Bind to Projects"),
          description: model.L(
            "勾选后，以后启动这些项目会自动切到此新账号，不影响其他项目。",
            "Checked projects will automatically launch with this new account."
          )
        )
      }
    }

    @ViewBuilder
    private var stepContent: some View {
      switch state.currentStep {
      case .start:
        startContent
      case .tools:
        toolsContent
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
      OnboardingHairlineGroup {
        OnboardingChoiceRow(
          icon: .globe,
          iconColor: NativePalette.accent,
          title: model.L("还没号，去注册并开会员", "New Account — Sign Up & Subscribe"),
          subtitle: model.L(
            "会先打开专属防封浏览器供注册与付费（6 步）",
            "Opens a dedicated browser for signup & billing (6 steps)"
          ),
          isSelected: state.intent == .registerNew
        ) {
          state.selectIntent(.registerNew)
        } trailing: {
          HStack(spacing: 8) {
            OnboardingSoftPill(
              text: model.L("含专属网页", "Dedicated Web"),
              tone: .accent
            )
            OnboardingRadioIndicator(isSelected: state.intent == .registerNew)
          }
        }

        Divider()

        OnboardingChoiceRow(
          icon: .key,
          iconColor: NativePalette.success,
          title: model.L("已有账号，直接登录使用", "Have an Account — Sign In Now"),
          subtitle: model.L(
            "跳过网页注册，直接在独立空间安装并登录（5 步）",
            "Skip web signup; install & sign in directly (5 steps)"
          ),
          isSelected: state.intent == .signInExisting
        ) {
          state.selectIntent(.signInExisting)
        } trailing: {
          HStack(spacing: 8) {
            OnboardingSoftPill(
              text: model.L("最快 1 分钟", "1 Min"),
              tone: .success
            )
            OnboardingRadioIndicator(isSelected: state.intent == .signInExisting)
          }
        }

        Divider()

        OnboardingChoiceRow(
          icon: .userCircle,
          iconColor: NativePalette.textSecondary,
          title: model.L("先建一个独立空位，以后再登", "Create Empty Slot — Sign In Later"),
          subtitle: model.L(
            "只创建隔离目录和固定线路，不立即登录（3 步）",
            "Create isolated space & route now, sign in later (3 steps)"
          ),
          isSelected: state.intent == .emptySlot
        ) {
          state.selectIntent(.emptySlot)
        } trailing: {
          HStack(spacing: 8) {
            OnboardingSoftPill(
              text: model.L("10 秒建好", "10 Sec"),
              tone: .neutral
            )
            OnboardingRadioIndicator(isSelected: state.intent == .emptySlot)
          }
        }
      }
    }

    private var toolsContent: some View {
      let columns = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10),
      ]
      return LazyVGrid(columns: columns, spacing: 10) {
        ForEach(Self.brandGridItems, id: \.id) { item in
          let isSelected = state.selectedAgentId == item.id
          MUJIAgentChoiceCard(
            agentId: item.id,
            title: item.title,
            subtitle: model.L(item.zhDesc, item.enDesc),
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
      return model.L("跟随全局线路（\(globalRouteTagText)）", "Global Route (\(globalRouteTagText))")
    }

    private var netContent: some View {
      let nodes = model.proxyStatus?.nodes ?? []
      return VStack(alignment: .leading, spacing: 12) {
        OnboardingHairlineGroup {
          OnboardingChoiceRow(
            icon: .graph,
            iconColor: NativePalette.textSecondary,
            title: model.L("跟随全局默认防封线路", "Follow Global Default Route"),
            subtitle: model.L(
              "与当前全局出口一致（\(globalRouteTagText)），换区时同步变动",
              "Follows global exit (\(globalRouteTagText)) when you switch regions"
            ),
            isSelected: state.routeMode == .followGlobal
          ) {
            state.routeMode = .followGlobal
          } trailing: {
            HStack(spacing: 8) {
              OnboardingSoftPill(text: globalRouteTagText, tone: .neutral)
              OnboardingRadioIndicator(isSelected: state.routeMode == .followGlobal)
            }
          }

          Divider()

          OnboardingChoiceRow(
            icon: .shieldCheck,
            iconColor: NativePalette.success,
            title: model.L("绑定专属节点与住宅 IP 落地", "Dedicated Node & Residential Exit"),
            subtitle: model.L(
              "独立固定出口与纯净住宅 IP，多账号互不干扰",
              "Dedicated exit route & residential IP, isolated per account"
            ),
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
              message: model.L("当前还没有可用代理节点", "No proxy nodes loaded yet")
            ) {
              Button(model.L("一键导入代理…", "Import Proxy…")) {
                Task { await model.pickProxyYAML() }
              }
              .buttonStyle(NativePrimaryButtonStyle(compact: true))
              .disabled(model.isImportingProxy)
            }
            .transition(NativeMotion.disclosureTransition(reduceMotion: reduceMotion))
          } else {
            OnboardingHairlineGroup {
              HStack(spacing: 10) {
                Text(model.L("专属主线路", "Main Route"))
                  .font(.system(size: 12, weight: .medium))
                  .foregroundStyle(NativePalette.textSecondary)
                  .frame(width: 78, alignment: .leading)

                NativeDropdown(
                  selection: $state.customProxyNode,
                  options: [
                    .init(value: "", title: model.L("跟随全局", "Follow Global"))
                  ] + nodes.map { .init(value: $0.name, title: $0.name) },
                  leadingIcon: "network",
                  dialogTitle: model.L("选择专属主线路", "Select Primary Route")
                )
              }
              .padding(.horizontal, 14)
              .padding(.vertical, 8)

              Divider()

              HStack(spacing: 10) {
                Text(model.L("住宅落地出口", "Residential"))
                  .font(.system(size: 12, weight: .medium))
                  .foregroundStyle(NativePalette.textSecondary)
                  .frame(width: 78, alignment: .leading)

                NativeDropdown(
                  selection: $state.customLandingProxy,
                  options: [
                    .init(value: "", title: model.L("不挂落地", "None"))
                  ] + nodes.map { .init(value: $0.name, title: $0.name) },
                  leadingIcon: "house",
                  dialogTitle: model.L("选择住宅落地出口", "Select Residential Exit")
                )
              }
              .padding(.horizontal, 14)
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
            PhosphorIcon(.globe, size: 18)
              .foregroundStyle(NativePalette.accent)
              .frame(width: 24, height: 24)
              .background(Color.clear)

            VStack(alignment: .leading, spacing: 2) {
              Text(
                model.L(
                  "\(agentDisplayName) 专属防封浏览器",
                  "\(agentDisplayName) Dedicated Browser"
                )
              )
              .font(.system(size: 13, weight: .semibold))
              .foregroundStyle(NativePalette.textPrimary)
              .lineLimit(1)

              Text(resolvedRouteSummary)
                .font(.system(size: 11.5, design: .monospaced))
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
              HStack(spacing: 5) {
                if isLaunchingBrowser {
                  ProgressView()
                    .controlSize(.mini)
                }
                Text(model.L("打开浏览器", "Open Browser"))
                PhosphorIcon(.arrowSquareOut, size: 12)
              }
            }
            .buttonStyle(NativePrimaryButtonStyle())
            .disabled(isLaunchingBrowser)
          }
          .padding(.horizontal, 16)
          .padding(.vertical, 14)
        }

        if didOpenBrowser || currentProfileItem?.browserInitialized == true {
          OnboardingStatusBar(
            tone: .success,
            icon: .check,
            message: model.L(
              "专属浏览器已就绪，以后在项目旁点地球图标即可随时打开",
              "Dedicated browser ready — open anytime via the globe icon"
            )
          )
        }
      }
    }

    private var installContent: some View {
      VStack(alignment: .leading, spacing: 12) {
        OnboardingHairlineGroup {
          HStack(spacing: 11) {
            AgentBrandBadge(agentId: state.selectedAgentId, size: 24)

            VStack(alignment: .leading, spacing: 2) {
              Text(
                model.L(
                  "全新安装 \(agentDisplayName)",
                  "Fresh Install \(agentDisplayName)"
                )
              )
              .font(.system(size: 12.5, weight: .semibold))
              .foregroundStyle(NativePalette.textPrimary)
              .lineLimit(1)

              Text(
                model.L(
                  "下载官方最新版本到此账号独立空间",
                  "Download latest official release into this isolated space"
                )
              )
              .font(.system(size: 11.5))
              .foregroundStyle(NativePalette.textSecondary)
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
                  ? model.L("等待沙箱就绪…", "Preparing…")
                  : model.L("先准备沙箱", "Prepare Sandbox")
              ) {
                Task { await model.prepareSetup() }
              }
              .buttonStyle(NativeSecondaryButtonStyle(compact: true))
              .disabled(preparing)
            } else {
              Button(agentInstallError != nil ? model.L("重试", "Retry") : model.L("开始安装", "Install")) {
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
          .padding(.horizontal, 14)
          .padding(.vertical, 10)
          .frame(minHeight: 50)

          Divider()

          OnboardingInfoRow(
            icon: .key,
            iconColor: isAgentLoggedIn ? NativePalette.success : NativePalette.accent,
            title: model.L("登录新账号", "Sign In"),
            subtitle: model.L(
              "在隔离终端完成 OAuth 授权，凭证自动隔离保存",
              "Authorize in an isolated terminal; credentials stay isolated"
            )
          ) {
            if isAgentLoggedIn {
              OnboardingSoftPill(
                text: model.L("已登录", "Signed In"),
                tone: .success,
                showCheck: true
              )
            } else {
              HStack(spacing: 6) {
                Button(model.L("终端登录", "Terminal")) {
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

                OnboardingGhostButton(title: model.L("同线路网页", "Web")) {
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
      let trimmedDraft = renameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
      let nameDirty = !trimmedDraft.isEmpty && trimmedDraft != currentProfileName

      return VStack(alignment: .leading, spacing: 12) {
        VStack(alignment: .leading, spacing: 5) {
          Text(model.L("账号名称（便于在项目列表辨认）", "Account Name"))
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(NativePalette.textTertiary)

          HStack(spacing: 6) {
            NativeTextField(
              model.L("账号名称", "Account name"),
              text: $renameDraft,
              monospaced: true
            ) {
              Task { await commitProfileRename() }
            }

            if nameDirty {
              Button(model.L("应用改名", "Rename")) {
                Task { await commitProfileRename() }
              }
              .buttonStyle(NativeSecondaryButtonStyle(compact: true))
              .disabled(isRenamingProfile)
            }
          }
        }

        OnboardingHairlineGroup {
          if !wsList.isEmpty {
            ScrollView(.vertical) {
              VStack(spacing: 0) {
                ForEach(Array(wsList.enumerated()), id: \.element.path) { idx, ws in
                  if idx > 0 {
                    Divider()
                  }
                  workspaceMultiSelectRow(ws)
                }
              }
            }
            .frame(maxHeight: 152)

            Divider()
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
              PhosphorIcon(.plus, size: 13)
                .foregroundStyle(NativePalette.accent)
                .frame(width: 14, height: 14)
                .background(Color.clear)
              Text(model.L("选择新的本地项目文件夹…", "Choose New Project Folder…"))
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(NativePalette.accent)
              Spacer(minLength: 4)
            }
            .padding(.horizontal, 14)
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
                  "顺便重启正在运行的沙箱，立即切换到新账号",
                  "Restart running sandboxes to switch to this account immediately"
                )
              )
              .font(.system(size: 12))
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
        HStack(spacing: 10) {
          OnboardingCheckboxIndicator(isChecked: selected)

          VStack(alignment: .leading, spacing: 1) {
            Text(title)
              .font(.system(size: 12.5, weight: .semibold))
              .foregroundStyle(NativePalette.textPrimary)
              .lineLimit(1)
            Text(abbreviateHomePath(ws.path))
              .font(.system(size: 11, design: .monospaced))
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
          } else {
            OnboardingSoftPill(
              text: model.L("休眠", "Idle"),
              tone: .neutral
            )
          }
        }
        .padding(.horizontal, 14)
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
        case .start, .tools:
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
                Text(model.L("正在创建独立空间…", "Creating Space…"))
              }
            } else {
              Text(model.L("创建独立空间 →", "Create Space →"))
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
          Button(
            isAgentLoggedIn
              ? model.L("登录完成，去绑定项目", "Signed In, Bind Projects")
              : model.L("下一步：绑定项目", "Next: Bind Projects")
          ) {
            NativeMotion.run(NativeMotion.contentSwap, reduceMotion: reduceMotion) {
              state.advance()
            }
          }
          .buttonStyle(NativePrimaryButtonStyle())

        case .workspace:
          Button(model.L("完成创建", "Finish")) {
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
    let subtitle: String
    let isSelected: Bool
    let action: () -> Void

    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
      Button(action: action) {
        VStack(alignment: .leading, spacing: 6) {
          HStack(spacing: 8) {
            AgentBrandBadge(agentId: agentId, size: 24)
            Text(title)
              .font(.system(size: 13, weight: .semibold))
              .foregroundStyle(NativePalette.textPrimary)
              .lineLimit(1)
            Spacer(minLength: 4)
            if isSelected {
              PhosphorIcon(.check, size: 13)
                .foregroundStyle(NativePalette.success)
            } else {
              Circle()
                .strokeBorder(NativePalette.borderStrong, lineWidth: 1.25)
                .frame(width: 7, height: 7)
            }
          }

          Text(subtitle)
            .font(.system(size: 11.5))
            .foregroundStyle(NativePalette.textSecondary)
            .lineLimit(1)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
          RoundedRectangle(cornerRadius: NativeMetrics.cardRadius)
            .fill(
              isSelected
                ? NativePalette.surfaceHover
                : (hovered ? NativePalette.surfaceSubtle : NativePalette.surface)
            )
        )
        .overlay(
          RoundedRectangle(cornerRadius: NativeMetrics.cardRadius)
            .strokeBorder(
              isSelected
                ? NativePalette.textPrimary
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
        reduceMotion ? NativeMotion.reducedFade : NativeMotion.selection,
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
        return model.L("安全沙箱下载遇到问题：\(err)", "Sandbox setup issue: \(err)")
      }
      if setupRunning {
        let items = model.setupStatus?.items ?? []
        let done = items.filter(\.installed).count
        let total = max(items.count, 4)
        return model.L(
          "正在后台准备安全隔离沙箱 (\(done)/\(total))…",
          "Preparing isolated sandbox in background (\(done)/\(total))…"
        )
      }
      if setupReady {
        return model.L("安全隔离沙箱已准备就绪", "Isolated sandbox ready")
      }
      return model.L("安全隔离沙箱待完成准备", "Isolated sandbox setup pending")
    }

    var body: some View {
      HStack(spacing: 10) {
        Group {
          if model.setupStatus?.error != nil {
            PhosphorIcon(.warning, size: 15)
              .foregroundStyle(NativePalette.danger)
          } else if setupRunning {
            ProgressView()
              .controlSize(.mini)
          } else if setupReady {
            PhosphorIcon(.checkCircle, size: 15)
              .foregroundStyle(NativePalette.success)
          } else {
            PhosphorIcon(.sparkle, size: 15)
              .foregroundStyle(NativePalette.accent)
          }
        }
        .frame(width: 18, height: 18)
        .background(Color.clear)

        Text(statusMessage)
          .font(.system(size: 12.5, weight: .medium))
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

        Button(model.L("查看开箱引导", "Setup Guide")) {
          model.showReadinessGuide = true
        }
        .buttonStyle(NativePrimaryButtonStyle(compact: true))
      }
      .padding(.horizontal, 14)
      .padding(.vertical, 10)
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
