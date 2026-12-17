#if os(macOS) && canImport(SwiftUI) && canImport(AppKit)
  import SwiftUI

  struct NativeAgentsView: View {
    @Bindable var model: NativeAppModel
    @State private var selectedProfileName: String = "default"

    private var availableProfiles: [ProfileItem] {
      model.profiles?.profiles ?? []
    }

    private var activeProfile: ProfileItem? {
      if let matched = availableProfiles.first(where: { $0.name == selectedProfileName }) {
        return matched
      }
      return availableProfiles.first(where: { $0.name == "default" }) ?? availableProfiles.first
    }

    private var effectiveProfileName: String {
      activeProfile?.name ?? "default"
    }

    private var agentDetails: [InstalledAgentInfo] {
      if let existing = activeProfile?.agentDetails, !existing.isEmpty {
        return existing
      }
      return UIService.supportedUpdateAgentOrder.map {
        InstalledAgentInfo(id: $0, installed: false, loggedIn: false, version: nil, updatedAt: nil)
      }
    }

    private var installedCount: Int {
      agentDetails.filter(\.installed).count
    }

    private var isProfileUpdating: Bool {
      model.updatingAgentProfiles.contains(effectiveProfileName)
    }

    private var isProbingVersions: Bool {
      model.probingAgentProfiles.contains(effectiveProfileName)
    }

    var body: some View {
      NativePageScaffold(
        title: model.L("Agent 管理", "Agents"),
        scopeBadge: model.L("全局 · 按方案独立", "Global · Per Profile"),
        scopeIsGlobal: true
      ) {
        HStack(spacing: 8) {
          if availableProfiles.count > 1 {
            NativeDropdown(
              selection: Binding(
                get: { effectiveProfileName },
                set: { selectedProfileName = $0 }
              ),
              options: availableProfiles.map {
                .init(value: $0.name, title: $0.name)
              },
              leadingIcon: "person.crop.circle"
            )
            .frame(width: 150)
          }

          Button {
            Task {
              if installedCount > 0 {
                await model.probeProfileAgentVersions(profileName: effectiveProfileName)
              } else {
                await model.fetchLatestAgentVersions(force: true)
              }
            }
          } label: {
            if isProbingVersions || model.isFetchingLatestAgentVersions {
              HStack(spacing: 5) {
                ProgressView()
                  .controlSize(.mini)
                Text(model.L("检测中…", "Checking…"))
              }
            } else {
              Label(model.L("检查版本", "Check Versions"), systemImage: "arrow.clockwise")
            }
          }
          .buttonStyle(NativeSecondaryButtonStyle())
          .disabled(isProbingVersions || isProfileUpdating || model.isFetchingLatestAgentVersions)

          if installedCount > 0 {
            Button {
              Task {
                await model.updateProfileAgents(
                  profileName: effectiveProfileName,
                  agentId: nil
                )
              }
            } label: {
              if model.updatingAgentKeys.contains("\(effectiveProfileName):*") {
                HStack(spacing: 5) {
                  ProgressView()
                    .controlSize(.mini)
                  Text(model.L("更新中…", "Updating…"))
                }
              } else {
                Label(model.L("更新全部", "Update All"), systemImage: "arrow.down.circle")
              }
            }
            .buttonStyle(NativePrimaryButtonStyle())
            .disabled(isProfileUpdating || isProbingVersions)
          }
        }
      } content: {
        NativeSection(
          model.L(
            "方案「\(effectiveProfileName)」中的 Coding Agents",
            "Coding Agents in Profile '\(effectiveProfileName)'"
          )
        ) {
          ForEach(Array(agentDetails.enumerated()), id: \.element.id) { idx, info in
            if idx > 0 { Divider() }
            AgentManagementRow(
              model: model,
              profileName: effectiveProfileName,
              info: info,
              isProfileBusy: isProfileUpdating || isProbingVersions
            )
          }
        }

        NativeSection(model.L("自动安装脚本仓库", "Install Scripts Repository")) {
          HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
              HStack(spacing: 6) {
                Circle()
                  .fill(model.configs?.isCloned == true ? Color.green : Color.orange)
                  .frame(width: 7, height: 7)
                Text(model.L("Agent 配置与安装脚本", "Agent Configurations & Scripts"))
                  .font(.body.weight(.medium))
                if let sha = model.configs?.commitShortHash, !sha.isEmpty {
                  Text(sha)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(.quaternary.opacity(0.6), in: Capsule())
                }
              }
              Text(
                model.configs?.lastUpdated.map {
                  model.L("上次同步：\($0)", "Last synced: \($0)")
                } ?? model.L("决定各 Agent 在容器中的安装方式与入口", "Defines how agents are installed and launched in containers")
              )
              .font(.caption)
              .foregroundStyle(.secondary)
            }

            Spacer()

            Button(
              model.isUpdatingConfigs
                ? model.L("更新中…", "Updating…")
                : model.L("更新脚本", "Update Scripts")
            ) {
              Task { await model.updateConfigsRepo() }
            }
            .buttonStyle(NativeSecondaryButtonStyle())
            .disabled(model.isUpdatingConfigs)
          }
          .padding(.horizontal, NativeMetrics.rowPadH)
          .padding(.vertical, NativeMetrics.rowPadV)
        }
      }
      .onAppear {
        if let active = availableProfiles.first(where: { $0.name == selectedProfileName }) {
          selectedProfileName = active.name
        } else if let def = availableProfiles.first(where: { $0.name == "default" }) ?? availableProfiles.first {
          selectedProfileName = def.name
        }
        Task { await model.fetchLatestAgentVersions() }
      }
    }
  }

  private struct AgentManagementRow: View {
    @Bindable var model: NativeAppModel
    let profileName: String
    let info: InstalledAgentInfo
    let isProfileBusy: Bool

    private var descriptor: KnownAgentDescriptor {
      KnownAgentDescriptor.descriptor(for: info.id)
    }

    private var isThisUpdating: Bool {
      model.updatingAgentKeys.contains("\(profileName):\(info.id)")
        || model.updatingAgentKeys.contains("\(profileName):*")
    }

    private var latestVersion: String? {
      model.latestAgentVersions[info.id]
    }

    private var hasUpdate: Bool {
      info.installed
        && UIService.isAgentUpdateAvailable(current: info.version, latest: latestVersion)
    }

    private var isUpToDate: Bool {
      guard info.installed,
        let cur = info.version.flatMap(UIService.normalizeVersionString),
        let lat = latestVersion.flatMap(UIService.normalizeVersionString)
      else {
        return false
      }
      return !UIService.isAgentUpdateAvailable(current: cur, latest: lat)
    }

    private var lastError: String? {
      model.agentUpdateErrors["\(profileName):\(info.id)"]
    }

    var body: some View {
      VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 12) {
        ZStack {
          RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(descriptor.tint.opacity(info.installed ? 0.14 : 0.06))
            .frame(width: 34, height: 34)
          Image(systemName: descriptor.symbol)
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(info.installed ? descriptor.tint : NativePalette.textTertiary)
        }

        VStack(alignment: .leading, spacing: 4) {
          HStack(spacing: 7) {
            Text(descriptor.name)
              .font(.body.weight(.medium))
              .foregroundStyle(NativePalette.textPrimary)

            if info.installed {
              if hasUpdate, let lat = latestVersion {
                NativeBadge(
                  text: model.L("可更新 \(lat)", "Update \(lat)"),
                  color: NativePalette.warning
                )
              } else if isUpToDate {
                NativeBadge(
                  text: model.L("已是最新", "Up to Date"),
                  color: NativePalette.success
                )
              } else {
                NativeBadge(
                  text: model.L("已安装", "Installed"),
                  color: NativePalette.success
                )
              }
            } else {
              NativeBadge(
                text: model.L("未安装", "Not Installed"),
                color: .secondary
              )
            }

            if info.loggedIn {
              NativeBadge(
                text: model.L("已登录", "Signed In"),
                color: NativePalette.accent
              )
            }
          }

          HStack(spacing: 8) {
            if info.installed {
              if let ver = info.version, !ver.isEmpty {
                let displayCur = UIService.normalizeVersionString(ver) ?? ver
                Text(model.L("当前 \(displayCur)", "Current \(displayCur)"))
                  .font(.caption.monospaced())
                  .foregroundStyle(NativePalette.textPrimary)
              } else {
                Text(model.L("当前版本未知（点击「检查版本」）", "Current unknown (click Check Versions)"))
                  .font(.caption)
                  .foregroundStyle(.secondary)
              }

              if let lat = latestVersion, !lat.isEmpty {
                Text("·")
                  .font(.caption)
                  .foregroundStyle(.tertiary)
                Text(model.L("最新 \(lat)", "Latest \(lat)"))
                  .font(.caption.monospaced())
                  .foregroundStyle(hasUpdate ? NativePalette.warning : .secondary)
              } else if model.isFetchingLatestAgentVersions {
                Text("·")
                  .font(.caption)
                  .foregroundStyle(.tertiary)
                Text(model.L("正在查询最新版本…", "Fetching latest…"))
                  .font(.caption)
                  .foregroundStyle(.secondary)
              }

              if let updatedAt = info.updatedAt, !updatedAt.isEmpty {
                Text("·")
                  .font(.caption)
                  .foregroundStyle(.tertiary)
                Text(model.L("更新于 \(updatedAt)", "Updated \(updatedAt)"))
                  .font(.caption)
                  .foregroundStyle(.secondary)
              }
            } else {
              if let lat = latestVersion, !lat.isEmpty {
                Text(model.L("最新版本 \(lat) · 点击右侧可安装到当前方案", "Latest \(lat) · Click Install to set up in this profile"))
                  .font(.caption)
                  .foregroundStyle(.secondary)
              } else {
                Text(model.L("未在此方案中安装，点击右侧可立即安装到容器环境", "Not installed in this profile yet. Click Install to set it up."))
                  .font(.caption)
                  .foregroundStyle(.secondary)
              }
            }
          }
          .lineLimit(1)
        }

        Spacer(minLength: 8)

        if hasUpdate {
          Button {
            Task {
              await model.updateProfileAgents(
                profileName: profileName,
                agentId: info.id
              )
            }
          } label: {
            if isThisUpdating {
              HStack(spacing: 5) {
                ProgressView()
                  .controlSize(.mini)
                Text(model.L("更新中…", "Updating…"))
              }
            } else {
              Label(model.L("更新", "Update"), systemImage: "arrow.down.circle")
            }
          }
          .buttonStyle(NativePrimaryButtonStyle())
          .disabled(isProfileBusy)
        } else {
          Button {
            Task {
              await model.updateProfileAgents(
                profileName: profileName,
                agentId: info.id
              )
            }
          } label: {
            if isThisUpdating {
              HStack(spacing: 5) {
                ProgressView()
                  .controlSize(.mini)
                Text(model.L("更新中…", "Updating…"))
              }
            } else if info.installed {
              Label(model.L("更新", "Update"), systemImage: "arrow.down.circle")
            } else {
              Label(model.L("安装", "Install"), systemImage: "plus.circle")
            }
          }
          .buttonStyle(NativeSecondaryButtonStyle())
          .disabled(isProfileBusy)
        }
      }

        if let err = lastError, !err.isEmpty {
          HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
              .font(.caption)
              .foregroundStyle(NativePalette.danger)
              .padding(.top, 1)
            Text(err)
              .font(.caption.monospaced())
              .foregroundStyle(NativePalette.danger)
              .textSelection(.enabled)
              .frame(maxWidth: .infinity, alignment: .leading)
            Button {
              model.agentUpdateErrors.removeValue(forKey: "\(profileName):\(info.id)")
            } label: {
              Image(systemName: "xmark")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help(model.L("关闭错误提示", "Dismiss error"))
          }
          .padding(.horizontal, 10)
          .padding(.vertical, 7)
          .background(NativePalette.danger.opacity(0.08), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
          .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
              .strokeBorder(NativePalette.danger.opacity(0.25), lineWidth: 1)
          )
        }
      }
      .padding(.horizontal, NativeMetrics.rowPadH)
      .padding(.vertical, 11)
    }
  }
#endif
