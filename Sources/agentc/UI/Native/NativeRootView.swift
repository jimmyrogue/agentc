#if os(macOS) && canImport(SwiftUI) && canImport(AppKit)
  import SwiftUI

  struct NativeRootView: View {
    @Bindable var model: NativeAppModel

    var body: some View {
      ZStack(alignment: .bottom) {
        Group {
          switch model.activeSection {
          case .workspaces:
            NativeHomeView(model: model)
          case .monitor:
            NativeMonitorView(model: model)
          case .settings:
            NativeSettingsView(model: model)
          }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)

        if let toast = model.toast {
          HStack(spacing: 8) {
            Image(systemName: toast.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
              .foregroundStyle(toast.isError ? .red : .green)
            Text(toast.message)
              .font(.callout)
              .lineLimit(2)
          }
          .padding(.horizontal, 14)
          .padding(.vertical, 8)
          .background(.regularMaterial, in: Capsule())
          .overlay(Capsule().strokeBorder(.separator.opacity(0.6), lineWidth: 0.5))
          .shadow(color: .black.opacity(0.14), radius: 10, y: 4)
          .padding(.bottom, 16)
          .transition(.move(edge: .bottom).combined(with: .opacity))
        }
      }
      .toolbar {
        ToolbarItem(placement: .navigation) {
          HStack(spacing: 7) {
            Text("ac")
              .font(.system(size: 11, weight: .bold, design: .monospaced))
              .foregroundStyle(.white)
              .frame(width: 22, height: 22)
              .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                  .fill(Color(red: 0.13, green: 0.13, blue: 0.15))
              )
            Text("agentc")
              .font(.headline)
          }
          .padding(.leading, 4)
        }

        ToolbarItem(placement: .principal) {
          Picker("", selection: $model.activeSection) {
            Label(model.L("工作区", "Workspaces"), systemImage: "folder")
              .tag(NativeTopSection.workspaces)
            Label(model.L("监控", "Monitor"), systemImage: "waveform.path.ecg")
              .tag(NativeTopSection.monitor)
            Label(model.L("设置", "Settings"), systemImage: "gearshape")
              .tag(NativeTopSection.settings)
          }
          .pickerStyle(.segmented)
          .frame(width: 250)
        }

        ToolbarItemGroup(placement: .primaryAction) {
          HStack(spacing: 5) {
            Circle()
              .fill((model.overview?.runtime.isEmpty == false) ? Color.green : Color.orange)
              .frame(width: 7, height: 7)
            Text(runtimeShortLabel)
              .font(.caption.weight(.medium))
              .foregroundStyle(.secondary)
          }
          .padding(.horizontal, 8)
          .padding(.vertical, 4)
          .background(.quaternary.opacity(0.6), in: Capsule())

          Button {
            model.isChinese.toggle()
          } label: {
            Text(model.isChinese ? "中" : "EN")
              .font(.caption.weight(.semibold))
              .frame(minWidth: 20)
          }
          .help(model.L("切换界面语言", "Switch language"))

          Button {
            Task { await model.refreshAll(showFeedback: true) }
          } label: {
            Image(systemName: "arrow.clockwise")
          }
          .disabled(model.isRefreshing)
          .help(model.L("刷新状态 (⌘R)", "Refresh (⌘R)"))
          .keyboardShortcut("r", modifiers: .command)
        }
      }
      .task {
        await model.initialLoad()
      }
    }

    private var runtimeShortLabel: String {
      let rt = (model.overview?.runtime ?? "").lowercased()
      if rt.contains("apple") { return "Apple VM" }
      if rt.contains("docker") { return "Docker" }
      return rt.isEmpty ? "Apple VM" : rt
    }
  }
#endif
