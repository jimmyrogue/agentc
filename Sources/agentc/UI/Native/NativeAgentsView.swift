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

    private var isLoadingQuotas: Bool {
      model.loadingQuotaProfiles.contains(effectiveProfileName)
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
              async let quotasTask: Void = model.refreshAgentQuotas(
                profileName: effectiveProfileName,
                force: true
              )
              if installedCount > 0 {
                async let versionsTask: Void = model.probeProfileAgentVersions(
                  profileName: effectiveProfileName
                )
                _ = await (quotasTask, versionsTask)
              } else {
                async let latestTask: Void = model.fetchLatestAgentVersions(force: true)
                _ = await (quotasTask, latestTask)
              }
            }
          } label: {
            if isProbingVersions || model.isFetchingLatestAgentVersions || isLoadingQuotas {
              HStack(spacing: 5) {
                ProgressView()
                  .controlSize(.mini)
                Text(model.L("刷新中…", "Refreshing…"))
              }
            } else {
              Label(model.L("刷新", "Refresh"), systemImage: "arrow.clockwise")
            }
          }
          .buttonStyle(NativeSecondaryButtonStyle())
          .disabled(
            isProbingVersions || isProfileUpdating || model.isFetchingLatestAgentVersions || isLoadingQuotas
          )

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
        Task {
          async let versionsTask: Void = model.fetchLatestAgentVersions()
          async let quotasTask: Void = model.refreshAgentQuotas(profileName: effectiveProfileName)
          _ = await (versionsTask, quotasTask)
        }
      }
      .onChange(of: effectiveProfileName) { _, newProfile in
        Task { await model.refreshAgentQuotas(profileName: newProfile) }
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

    private var supportsQuota: Bool {
      AgentQuotaService.supportedQuotaAgentIds.contains(info.id)
    }

    private var quotaSnapshot: AgentQuotaSnapshot? {
      model.agentQuotasByProfile[profileName]?[info.id]
    }

    private var isLoadingQuota: Bool {
      model.loadingQuotaProfiles.contains(profileName)
    }

    private func quotaTint(for remainingPercent: Double) -> Color {
      if remainingPercent >= 50 { return NativePalette.success }
      if remainingPercent >= 20 { return NativePalette.warning }
      return NativePalette.danger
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

            if let plan = quotaSnapshot?.planLabel, !plan.isEmpty {
              NativeBadge(
                text: plan,
                color: descriptor.tint
              )
            } else if info.loggedIn {
              NativeBadge(
                text: model.L("已登录", "Signed In"),
                color: NativePalette.accent
              )
            }
          }

          HStack(spacing: 6) {
            if info.installed {
              if let ver = info.version, !ver.isEmpty {
                let displayCur = UIService.normalizeVersionString(ver) ?? ver
                Text("v\(displayCur)")
                  .font(.caption.monospaced())
                  .foregroundStyle(NativePalette.textSecondary)
                if hasUpdate, let lat = latestVersion, !lat.isEmpty {
                  Text("→ v\(lat)")
                    .font(.caption.monospaced())
                    .foregroundStyle(NativePalette.warning)
                }
              } else {
                Text(model.L("版本未知（点击「刷新」检测）", "Version unknown (click Refresh)"))
                  .font(.caption)
                  .foregroundStyle(.secondary)
              }
            } else {
              if let lat = latestVersion, !lat.isEmpty {
                Text(model.L("最新 v\(lat) · 点击右侧安装", "Latest v\(lat) · Click Install"))
                  .font(.caption)
                  .foregroundStyle(.secondary)
              } else {
                Text(model.L("未安装 · 点击右侧可安装到当前方案", "Not installed · Click Install to set up"))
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

        if supportsQuota {
          agentQuotaStrip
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

    @ViewBuilder
    private var agentQuotaStrip: some View {
      if let snap = quotaSnapshot {
        switch snap.status {
        case .ok where !snap.windows.isEmpty:
          HStack(spacing: 14) {
            ForEach(Array(snap.windows.enumerated()), id: \.element.id) { idx, win in
              if idx > 0 {
                Divider()
                  .frame(height: 11)
              }
              let tint = quotaTint(for: win.remainingPercent)
              let pctInt = Int(win.remainingPercent.rounded())
              HStack(spacing: 6) {
                Text(win.label)
                  .font(.system(size: 11, weight: .medium))
                  .foregroundStyle(NativePalette.textSecondary)

                ZStack(alignment: .leading) {
                  Capsule()
                    .fill(NativePalette.border.opacity(0.65))
                  Capsule()
                    .fill(tint)
                    .frame(width: max(3, 56 * CGFloat(win.remainingPercent / 100.0)))
                }
                .frame(width: 56, height: 3.5)

                Text("\(pctInt)%")
                  .font(.system(size: 11, weight: .semibold).monospacedDigit())
                  .foregroundStyle(tint)

                if let resetsAt = win.resetsAt {
                  let countdown = AgentQuotaFormatter.formatResetCountdown(
                    until: resetsAt,
                    isChinese: model.isChinese,
                    compact: true
                  )
                  Text(model.L("\(countdown)后刷新", "in \(countdown)"))
                    .font(.system(size: 10.5).monospacedDigit())
                    .foregroundStyle(NativePalette.textTertiary)
                }
              }
            }
            if snap.source == "local" {
              Text(model.L("· 本地日志", "· Local"))
                .font(.system(size: 10))
                .foregroundStyle(NativePalette.textTertiary)
            }
            Spacer(minLength: 0)
          }
          .padding(.leading, 46)
          .padding(.top, 1)

        case .tokenExpired:
          HStack(spacing: 5) {
            Image(systemName: "key.slash")
              .font(.system(size: 10))
              .foregroundStyle(NativePalette.textTertiary)
            Text(
              model.L(
                "凭证已过期 · 运行一次 \(info.id) 后点击刷新",
                "Token expired · run \(info.id) once then refresh"
              )
            )
            .font(.system(size: 11))
            .foregroundStyle(NativePalette.textTertiary)
          }
          .padding(.leading, 46)

        case .proxyRequired:
          HStack(spacing: 5) {
            Image(systemName: "network.slash")
              .font(.system(size: 10))
              .foregroundStyle(NativePalette.textTertiary)
            Text(model.L("需开代理", "Proxy off"))
              .font(.system(size: 11))
              .foregroundStyle(NativePalette.textTertiary)
              .help(model.L("开启网络代理后可查询剩余额度", "Enable Network Proxy to fetch quotas"))
          }
          .padding(.leading, 46)

        case .rateLimited:
          HStack(spacing: 5) {
            Image(systemName: "hourglass")
              .font(.system(size: 10))
              .foregroundStyle(NativePalette.textTertiary)
            Text(model.L("额度查询受限，请稍后再试", "Quota query rate-limited"))
              .font(.system(size: 11))
              .foregroundStyle(NativePalette.textTertiary)
          }
          .padding(.leading, 46)

        case .error:
          if info.loggedIn {
            Text(model.L("暂时无法获取剩余额度", "Quota unavailable"))
              .font(.system(size: 11))
              .foregroundStyle(NativePalette.textTertiary)
              .help(snap.detail ?? "")
              .padding(.leading, 46)
          }

        case .notSignedIn, .ok:
          EmptyView()
        }
      } else if isLoadingQuota && info.loggedIn {
        HStack(spacing: 5) {
          ProgressView()
            .controlSize(.mini)
          Text(model.L("查询额度中…", "Checking quotas…"))
            .font(.system(size: 11))
            .foregroundStyle(NativePalette.textTertiary)
        }
        .padding(.leading, 46)
      }
    }
  }
#endif
