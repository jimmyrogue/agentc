#if os(macOS) && arch(arm64) && canImport(Virtualization)
  import AgentIsolation
  import Darwin
  import Foundation
  import SOCKSNetwork
  import Synchronization
  import Virtualization

  /// Errors raised by the Tier 4 native macOS Micro-VM runtime.
  enum MacOSVMError: Error, LocalizedError, Sendable {
    case unsupportedHostHardware
    case ipswNotFound(String)
    case ipswDownloadFailed(String)
    case proxyRequired
    case invalidNetworkIdentity(String)
    case concurrentLimitReached(activeProfiles: [String])
    case diskCreationFailed(String)
    case installerFailed(String)
    case stateTransitionFailed(String)

    var errorDescription: String? {
      switch self {
      case .unsupportedHostHardware:
        return "This Mac does not support the requested Apple Silicon macOS virtual machine hardware model."
      case .ipswNotFound(let path):
        return "macOS restore image (IPSW) not found at \(path)."
      case .ipswDownloadFailed(let detail):
        return "Failed to download macOS restore image (IPSW): \(detail)"
      case .proxyRequired:
        return "Tier 4 macOS VMs enforce zero-NAT egress. Enable agentc Network Shield or pass --socks5-proxy socks5://HOST:PORT."
      case .invalidNetworkIdentity(let mac):
        return "Invalid guest MAC address for virtual network interface: \(mac)."
      case .concurrentLimitReached(let activeProfiles):
        let activeDesc =
          activeProfiles.isEmpty
          ? "2 concurrent macOS VMs already running on this Mac"
          : "currently running: \(activeProfiles.joined(separator: ", "))"
        return "Apple macOS virtualization allows at most \(MacOSVMStore.maxConcurrentMacOSVMs) concurrent macOS VMs (\(activeDesc)). Suspend one VM to free a slot."
      case .diskCreationFailed(let detail):
        return "Failed to create sparse APFS disk image: \(detail)"
      case .installerFailed(let detail):
        return "macOS guest installation failed: \(detail)"
      case .stateTransitionFailed(let detail):
        return "macOS VM state transition failed: \(detail)"
      }
    }
  }

  /// Observable lifecycle state of a running Tier 4 macOS VM session.
  enum MacOSVMRunState: Sendable, Equatable {
    case idle
    case starting
    case running
    case suspending
    case suspended
    case stopping
    case stopped
    case error(String)

    var label: String {
      switch self {
      case .idle: return "Idle"
      case .starting: return "Starting"
      case .running: return "Running"
      case .suspending: return "Suspending…"
      case .suspended: return "Suspended"
      case .stopping: return "Shutting Down…"
      case .stopped: return "Stopped"
      case .error(let msg): return "Error: \(msg)"
      }
    }
  }

  /// Options for launching a cloned Tier 4 macOS Micro-VM profile.
  struct MacOSVMLaunchOptions: Sendable {
    var profileName: String
    /// Explicit host directories to auto-mount into `/Volumes/My Shared Files/<name>`.
    /// When `nil`, falls back to the profile's persisted `sharedDirectories`.
    /// When empty (`[]`), mounts nothing (pure filesystem isolation).
    var sharedDirectories: [URL]?
    var socks5ProxyURL: String?
    var socks5DNS: String?
    var allowResume: Bool = true
    var store: MacOSVMStore = MacOSVMStore()
  }

  /// Live Tier 4 macOS Micro-VM session bound to `@MainActor` (matching
  /// `VZVirtualMachine`'s main dispatch queue and `VZVirtualMachineView`).
  @MainActor
  final class MacOSVMSession: NSObject, VZVirtualMachineDelegate {
    let store: MacOSVMStore
    let profile: MacOSVMProfileConfig
    let virtualMachine: VZVirtualMachine
    let socksHelper: SOCKSNetworkHelper
    let proxySidecar: ProxySidecar?
    let proxyRouteLabel: String
    let ecidPrefix: String
    /// Mapping of guest Finder folder name (`/Volumes/My Shared Files/<name>`) -> host URL.
    let sharedDirectories: [String: URL]
    let clipboardBridge: MacOSVMClipboardBridge

    private(set) var state: MacOSVMRunState = .idle {
      didSet {
        onStateChange?(state)
      }
    }
    var onStateChange: (@MainActor (MacOSVMRunState) -> Void)?

    private var resourcesReleased = false

    init(
      store: MacOSVMStore,
      profile: MacOSVMProfileConfig,
      virtualMachine: VZVirtualMachine,
      socksHelper: SOCKSNetworkHelper,
      proxySidecar: ProxySidecar?,
      proxyRouteLabel: String,
      ecidPrefix: String,
      sharedDirectories: [String: URL]
    ) {
      self.store = store
      self.profile = profile
      self.virtualMachine = virtualMachine
      self.socksHelper = socksHelper
      self.proxySidecar = proxySidecar
      self.proxyRouteLabel = proxyRouteLabel
      self.ecidPrefix = ecidPrefix
      self.sharedDirectories = sharedDirectories
      self.clipboardBridge = MacOSVMClipboardBridge()
      super.init()
      self.virtualMachine.delegate = self
      self.clipboardBridge.attach(to: virtualMachine)
    }

    /// Boots the macOS VM: if a macOS 14+ `state.vzvmsave` snapshot exists and
    /// `allowResume` is true, restores and resumes in ~1-2 seconds; otherwise
    /// performs a cold boot.
    func startOrResume(allowResume: Bool = true) async throws {
      do {
        try store.acquireRuntimeLock(for: profile.profileName)
      } catch let err as MacOSVMStoreError {
        if case .concurrentLimitReached(let active) = err {
          throw MacOSVMError.concurrentLimitReached(activeProfiles: active)
        }
        throw err
      }

      state = .starting
      let savedStateURL = store.profileSavedStateURL(for: profile.profileName)

      if allowResume && store.hasSavedState(name: profile.profileName) {
        do {
          try await restoreMachineState(from: savedStateURL)
          try await resumeVM()
          try? store.removeSavedState(name: profile.profileName)
          state = .running
          return
        } catch {
          if MacOSVMRuntime.isConcurrentLimitError(error) {
            await cleanupNetworkingAndLock()
            state = .error(MacOSVMError.concurrentLimitReached(activeProfiles: []).localizedDescription)
            throw MacOSVMError.concurrentLimitReached(
              activeProfiles: store.activeRunningProfiles().map(\.profile))
          }
          // Saved state may be incompatible after a host macOS update or config
          // change; discard the stale snapshot and fall back cleanly to cold boot.
          logger.warning(
            "Failed to restore saved macOS VM state (\(error.localizedDescription)); falling back to cold boot."
          )
          try? store.removeSavedState(name: profile.profileName)
        }
      }

      do {
        try await startVM()
        state = .running
      } catch {
        await cleanupNetworkingAndLock()
        if MacOSVMRuntime.isConcurrentLimitError(error) {
          let err = MacOSVMError.concurrentLimitReached(
            activeProfiles: store.activeRunningProfiles().map(\.profile))
          state = .error(err.localizedDescription)
          throw err
        }
        state = .error(error.localizedDescription)
        throw error
      }
    }

    /// Pauses the macOS VM, saves full memory + device state to `state.vzvmsave`
    /// (enabling ~1-2s instant resume next time), and tears down `SOCKSNetworkHelper`
    /// + `ProxySidecar` + runtime slot lock so RAM and Apple's 2-VM slot are freed.
    func suspendAndSave() async throws {
      guard state == .running || virtualMachine.state == .running || virtualMachine.state == .paused else {
        await cleanupNetworkingAndLock()
        state = .stopped
        return
      }
      state = .suspending
      let savedStateURL = store.profileSavedStateURL(for: profile.profileName)
      do {
        if virtualMachine.state == .running {
          try await pauseVM()
        }
        // `saveMachineStateTo(url:)` fails if a prior save file exists.
        if FileManager.default.fileExists(atPath: savedStateURL.path) {
          try FileManager.default.removeItem(at: savedStateURL)
        }
        try await saveMachineState(to: savedStateURL)

        var updated = profile
        updated.hasSavedState = true
        try? store.saveProfileConfig(updated)

        if virtualMachine.canStop {
          try? await stopVM()
        }
        await cleanupNetworkingAndLock()
        state = .suspended
      } catch {
        state = .error(error.localizedDescription)
        throw MacOSVMError.stateTransitionFailed(error.localizedDescription)
      }
    }

    /// Requests a clean ACPI / guest OS shutdown inside macOS.
    func requestShutdown() throws {
      state = .stopping
      do {
        try virtualMachine.requestStop()
      } catch {
        throw MacOSVMError.stateTransitionFailed(error.localizedDescription)
      }
    }

    /// Forces the VM to stop and cleans up host networking and slot locks.
    func forceStop() async {
      state = .stopping
      if virtualMachine.canStop {
        try? await stopVM()
      }
      await cleanupNetworkingAndLock()
      state = .stopped
    }

    // MARK: - Swift 6 @MainActor-Safe VZVirtualMachine Async Bridges

    private func startVM() async throws {
      try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
        virtualMachine.start { result in
          continuation.resume(with: result)
        }
      }
    }

    private func pauseVM() async throws {
      try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
        virtualMachine.pause { result in
          continuation.resume(with: result)
        }
      }
    }

    private func resumeVM() async throws {
      try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
        virtualMachine.resume { result in
          continuation.resume(with: result)
        }
      }
    }

    private func stopVM() async throws {
      try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
        virtualMachine.stop { error in
          if let error {
            continuation.resume(throwing: error)
          } else {
            continuation.resume()
          }
        }
      }
    }

    private func saveMachineState(to url: URL) async throws {
      try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
        virtualMachine.saveMachineStateTo(url: url) { error in
          if let error {
            continuation.resume(throwing: error)
          } else {
            continuation.resume()
          }
        }
      }
    }

    private func restoreMachineState(from url: URL) async throws {
      try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
        virtualMachine.restoreMachineStateFrom(url: url) { error in
          if let error {
            continuation.resume(throwing: error)
          } else {
            continuation.resume()
          }
        }
      }
    }

    /// Idempotent teardown of `SOCKSNetworkHelper`, `ProxySidecar`, clipboard bridge, and PID lock.
    func cleanupNetworkingAndLock() async {
      guard !resourcesReleased else { return }
      resourcesReleased = true
      clipboardBridge.stop()
      await socksHelper.stopAsync()
      proxySidecar?.stop()
      store.releaseRuntimeLock(for: profile.profileName)
    }

    // MARK: - VZVirtualMachineDelegate

    nonisolated func guestDidStop(_ virtualMachine: VZVirtualMachine) {
      Task { @MainActor [weak self] in
        guard let self else { return }
        await self.cleanupNetworkingAndLock()
        if self.state != .suspended {
          self.state = .stopped
        }
      }
    }

    nonisolated func virtualMachine(
      _ virtualMachine: VZVirtualMachine,
      didStopWithError error: any Error
    ) {
      let message = error.localizedDescription
      Task { @MainActor [weak self] in
        guard let self else { return }
        await self.cleanupNetworkingAndLock()
        if self.state != .suspended {
          self.state = .error(message)
        }
      }
    }
  }

  /// Orchestrates Tier 4 Apple Silicon macOS Micro-VM golden image installation,
  /// hardware/network configuration, and session startup.
  enum MacOSVMRuntime {
    private struct RestoreImageSummary: Sendable {
      let hardwareModelData: Data
      let minimumCPUCount: Int
      let minimumMemorySize: UInt64
      let versionString: String
      let buildVersion: String
    }

    private static func fetchLatestSupportedRestoreImageURL() async throws -> URL {
      try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<URL, any Error>) in
        VZMacOSRestoreImage.fetchLatestSupported { result in
          switch result {
          case .success(let image):
            continuation.resume(returning: image.url)
          case .failure(let error):
            continuation.resume(throwing: error)
          }
        }
      }
    }

    private static func loadLocalRestoreImageSummary(from url: URL) async throws -> RestoreImageSummary {
      try await withCheckedThrowingContinuation {
        (continuation: CheckedContinuation<RestoreImageSummary, any Error>) in
        VZMacOSRestoreImage.load(from: url) { result in
          switch result {
          case .success(let image):
            guard let requirements = image.mostFeaturefulSupportedConfiguration,
              requirements.hardwareModel.isSupported
            else {
              continuation.resume(throwing: MacOSVMError.unsupportedHostHardware)
              return
            }
            let osVer = image.operatingSystemVersion
            let summary = RestoreImageSummary(
              hardwareModelData: requirements.hardwareModel.dataRepresentation,
              minimumCPUCount: requirements.minimumSupportedCPUCount,
              minimumMemorySize: requirements.minimumSupportedMemorySize,
              versionString: "\(osVer.majorVersion).\(osVer.minorVersion).\(osVer.patchVersion)",
              buildVersion: image.buildVersion
            )
            continuation.resume(returning: summary)
          case .failure(let error):
            continuation.resume(throwing: error)
          }
        }
      }
    }

    /// Downloads (or loads a local) macOS IPSW restore image, allocates a sparse
    /// APFS `disk.img`, initializes `VZMacAuxiliaryStorage`, and installs a clean
    /// golden macOS image via `VZMacOSInstaller`.
    @MainActor
    static func installGoldenImage(
      store: MacOSVMStore,
      ipswPath: String? = nil,
      diskSizeGiB: Int = 64,
      progress: (@Sendable (Double, String) -> Void)? = nil
    ) async throws -> MacOSVMGoldenMetadata {
      guard VZVirtualMachine.isSupported else {
        throw MacOSVMError.unsupportedHostHardware
      }

      let fm = FileManager.default
      try fm.createDirectory(at: store.goldenDirectory, withIntermediateDirectories: true)

      let localIPSWURL: URL
      let restoreSummary: RestoreImageSummary
      let ipswSourceLabel: String
      var shouldDeleteTempIPSW = false

      if let ipswPath, !ipswPath.isEmpty {
        let candidate = URL(fileURLWithPath: ipswPath).standardizedFileURL
        guard fm.fileExists(atPath: candidate.path) else {
          throw MacOSVMError.ipswNotFound(candidate.path)
        }
        progress?(0.02, "Loading local IPSW restore image…")
        restoreSummary = try await loadLocalRestoreImageSummary(from: candidate)
        localIPSWURL = candidate
        ipswSourceLabel = candidate.lastPathComponent
      } else {
        progress?(0.01, "Querying Apple for latest supported macOS restore image…")
        let remoteURL = try await fetchLatestSupportedRestoreImageURL()
        let tempIPSW = store.goldenDirectory.appendingPathComponent("restore-download.ipsw")
        if fm.fileExists(atPath: tempIPSW.path) {
          try? fm.removeItem(at: tempIPSW)
        }
        try await IPSWDownloader.download(from: remoteURL, to: tempIPSW) { fraction in
          // Allocate first 45% of overall setup progress to IPSW download.
          progress?(0.02 + fraction * 0.43, String(format: "Downloading macOS IPSW (%.0f%%)…", fraction * 100))
        }
        shouldDeleteTempIPSW = true
        restoreSummary = try await loadLocalRestoreImageSummary(from: tempIPSW)
        localIPSWURL = tempIPSW
        ipswSourceLabel = remoteURL.lastPathComponent
      }

      defer {
        if shouldDeleteTempIPSW {
          try? fm.removeItem(at: localIPSWURL)
        }
      }

      guard let hardwareModel = VZMacHardwareModel(dataRepresentation: restoreSummary.hardwareModelData),
        hardwareModel.isSupported
      else {
        throw MacOSVMError.unsupportedHostHardware
      }

      progress?(0.46, "Preparing sparse \(diskSizeGiB) GiB APFS disk and auxiliary storage…")
      try restoreSummary.hardwareModelData.write(
        to: store.goldenHardwareModelURL, options: .atomic)

      let clampedDiskGiB = max(32, diskSizeGiB)
      try createSparseDiskImage(at: store.goldenDiskURL, sizeGiB: clampedDiskGiB)

      let auxiliaryStorage = try VZMacAuxiliaryStorage(
        creatingStorageAt: store.goldenAuxiliaryURL,
        hardwareModel: hardwareModel,
        options: [.allowOverwrite]
      )

      // Build installer VM configuration using a throwaway installer ECID.
      // Every cloned profile generates its own unique ECID in `MacOSVMStore`.
      let platform = VZMacPlatformConfiguration()
      platform.hardwareModel = hardwareModel
      platform.auxiliaryStorage = auxiliaryStorage
      platform.machineIdentifier = VZMacMachineIdentifier()

      let config = VZVirtualMachineConfiguration()
      config.platform = platform
      config.bootLoader = VZMacOSBootLoader()
      config.cpuCount = max(
        restoreSummary.minimumCPUCount,
        min(4, ProcessInfo.processInfo.processorCount)
      )
      config.memorySize = max(
        restoreSummary.minimumMemorySize,
        UInt64(4) * 1024 * 1024 * 1024
      )

      let graphics = VZMacGraphicsDeviceConfiguration()
      graphics.displays = [
        VZMacGraphicsDisplayConfiguration(
          widthInPixels: 1920, heightInPixels: 1200, pixelsPerInch: 144)
      ]
      config.graphicsDevices = [graphics]

      let diskAttachment = try VZDiskImageStorageDeviceAttachment(
        url: store.goldenDiskURL, readOnly: false)
      config.storageDevices = [VZVirtioBlockDeviceConfiguration(attachment: diskAttachment)]
      config.entropyDevices = [VZVirtioEntropyDeviceConfiguration()]
      config.keyboards = [VZUSBKeyboardConfiguration()]
      config.pointingDevices = [
        VZMacTrackpadConfiguration(),
        VZUSBScreenCoordinatePointingDeviceConfiguration(),
      ]

      try config.validate()

      let vm = VZVirtualMachine(configuration: config)
      let installer = VZMacOSInstaller(virtualMachine: vm, restoringFromImageAt: localIPSWURL)
      let observation = installer.progress.observe(\.fractionCompleted, options: [.new]) {
        prog, _ in
        let fraction = min(max(prog.fractionCompleted, 0), 1)
        progress?(
          0.48 + fraction * 0.50,
          String(format: "Installing macOS golden image (%.0f%%)…", fraction * 100)
        )
      }
      defer { observation.invalidate() }

      do {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
          installer.install { result in
            continuation.resume(with: result)
          }
        }
      } catch {
        throw MacOSVMError.installerFailed(error.localizedDescription)
      }

      let metadata = MacOSVMGoldenMetadata(
        macOSVersion: restoreSummary.versionString,
        buildVersion: restoreSummary.buildVersion,
        diskSizeGiB: clampedDiskGiB,
        ipswSource: ipswSourceLabel
      )
      try store.saveGoldenMetadata(metadata)
      progress?(1.0, "Golden macOS \(restoreSummary.versionString) (\(restoreSummary.buildVersion)) ready.")
      return metadata
    }

    /// Builds a validated `VZVirtualMachineConfiguration` for a cloned Tier 4
    /// profile VM with:
    /// - Unique per-profile `VZMacMachineIdentifier` (synthetic ECID)
    /// - Metal GPU display (`VZMacGraphicsDeviceConfiguration`)
    /// - SOLE zero-NAT network interface backed by `SOCKSNetworkHelper` +
    ///   `VZFileHandleNetworkDeviceAttachment` (DHCPv4 + lwIP -> `ProxySidecar`)
    /// - Optional VirtioFS automount share (`macOSGuestAutomountTag`) mounting ONLY
    ///   the explicitly selected folders at `/Volumes/My Shared Files/<name>`
    static func buildConfiguration(
      store: MacOSVMStore,
      profile: MacOSVMProfileConfig,
      sharedDirectories: [String: URL],
      socksHelper: SOCKSNetworkHelper
    ) throws -> VZVirtualMachineConfiguration {
      let hardwareModel = try store.loadHardwareModel()
      guard hardwareModel.isSupported else {
        throw MacOSVMError.unsupportedHostHardware
      }
      let machineIdentifier = try store.loadMachineIdentifier(for: profile.profileName)
      let auxiliaryStorage = VZMacAuxiliaryStorage(
        url: store.profileAuxiliaryURL(for: profile.profileName))

      let platform = VZMacPlatformConfiguration()
      platform.hardwareModel = hardwareModel
      platform.machineIdentifier = machineIdentifier
      platform.auxiliaryStorage = auxiliaryStorage

      let config = VZVirtualMachineConfiguration()
      config.platform = platform
      config.bootLoader = VZMacOSBootLoader()

      let minCPU = VZVirtualMachineConfiguration.minimumAllowedCPUCount
      let maxCPU = VZVirtualMachineConfiguration.maximumAllowedCPUCount
      config.cpuCount = min(max(profile.cpus, minCPU), maxCPU)

      let requestedMem = UInt64(max(2, profile.memoryGiB)) * 1024 * 1024 * 1024
      let minMem = VZVirtualMachineConfiguration.minimumAllowedMemorySize
      let maxMem = VZVirtualMachineConfiguration.maximumAllowedMemorySize
      config.memorySize = min(max(requestedMem, minMem), maxMem)

      // Metal GPU accelerated display.
      let graphics = VZMacGraphicsDeviceConfiguration()
      graphics.displays = [
        VZMacGraphicsDisplayConfiguration(
          widthInPixels: profile.displayWidth,
          heightInPixels: profile.displayHeight,
          pixelsPerInch: profile.pixelsPerInch
        )
      ]
      config.graphicsDevices = [graphics]

      // Per-profile CoW-cloned APFS root disk.
      let diskAttachment = try VZDiskImageStorageDeviceAttachment(
        url: store.profileDiskURL(for: profile.profileName),
        readOnly: false
      )
      config.storageDevices = [VZVirtioBlockDeviceConfiguration(attachment: diskAttachment)]

      // SOLE network interface: raw Ethernet frames directly over SOCKSNetworkHelper
      // (zero VZNATNetworkDeviceAttachment fallback!).
      let networkDevice = VZVirtioNetworkDeviceConfiguration()
      guard let guestMAC = VZMACAddress(string: socksHelper.identity.guestMACString) else {
        throw MacOSVMError.invalidNetworkIdentity(socksHelper.identity.guestMACString)
      }
      networkDevice.macAddress = guestMAC
      networkDevice.attachment = try socksHelper.withPacketFileHandle { fileHandle in
        // Virtualization.framework recommends SO_RCVBUF >= 4 * SO_SNDBUF on the
        // datagram socket backing VZFileHandleNetworkDeviceAttachment.
        var sndBuf: Int32 = 131_072
        var rcvBuf: Int32 = 524_288
        _ = setsockopt(
          fileHandle.fileDescriptor, SOL_SOCKET, SO_SNDBUF, &sndBuf,
          socklen_t(MemoryLayout<Int32>.size))
        _ = setsockopt(
          fileHandle.fileDescriptor, SOL_SOCKET, SO_RCVBUF, &rcvBuf,
          socklen_t(MemoryLayout<Int32>.size))
        return VZFileHandleNetworkDeviceAttachment(fileHandle: fileHandle)
      }
      config.networkDevices = [networkDevice]

      // VirtioFS automount sharing (`macOSGuestAutomountTag`):
      // - User-selected host project folders (read-write)
      // - Read-only `agentc-tools` folder containing the zero-dependency clipboard helper installer
      var shares = sharedDirectories.mapValues { VZSharedDirectory(url: $0, readOnly: false) }
      if FileManager.default.fileExists(atPath: store.guestToolsDirectory.path),
        shares["agentc-tools"] == nil
      {
        shares["agentc-tools"] = VZSharedDirectory(url: store.guestToolsDirectory, readOnly: true)
      }
      if !shares.isEmpty {
        let fsDevice = VZVirtioFileSystemDeviceConfiguration(
          tag: VZVirtioFileSystemDeviceConfiguration.macOSGuestAutomountTag
        )
        fsDevice.share = VZMultipleDirectoryShare(directories: shares)
        config.directorySharingDevices = [fsDevice]
      }

      // Keyboard, trackpad/mouse, entropy, isolated vsock (clipboard), and audio devices.
      config.keyboards = [VZUSBKeyboardConfiguration()]
      config.pointingDevices = [
        VZMacTrackpadConfiguration(),
        VZUSBScreenCoordinatePointingDeviceConfiguration(),
      ]
      config.entropyDevices = [VZVirtioEntropyDeviceConfiguration()]
      config.socketDevices = [VZVirtioSocketDeviceConfiguration()]

      let soundDevice = VZVirtioSoundDeviceConfiguration()
      let outputStream = VZVirtioSoundDeviceOutputStreamConfiguration()
      outputStream.sink = VZHostAudioOutputStreamSink()
      let inputStream = VZVirtioSoundDeviceInputStreamConfiguration()
      inputStream.source = VZHostAudioInputStreamSource()
      soundDevice.streams = [outputStream, inputStream]
      config.audioDevices = [soundDevice]

      try config.validate()
      return config
    }

    /// Resolves profile identity + proxy egress (never allowing direct NAT),
    /// launches `SOCKSNetworkHelper`, constructs the `VZVirtualMachine`, and
    /// returns a ready-to-start `MacOSVMSession`.
    @MainActor
    static func prepareSession(_ options: MacOSVMLaunchOptions) async throws -> MacOSVMSession {
      let store = options.store
      let profile = try store.loadProfileConfig(name: options.profileName)

      // Check Apple's 2-VM concurrent cap early before spinning up sidecars.
      let active = store.activeRunningProfiles().filter { $0.profile != profile.profileName }
      if active.count >= MacOSVMStore.maxConcurrentMacOSVMs {
        throw MacOSVMError.concurrentLimitReached(activeProfiles: active.map(\.profile))
      }

      let profileDir = MigrationCheck.homeDir.appendingPathComponent(
        ".agentc/profiles/\(profile.profileName)", isDirectory: true)
      let profileIdentity = ProfileIdentityStore.loadOrCreate(in: profileDir)
      let networkIdentity = SOCKSNetworkIdentity(
        guestIP: profileIdentity.guestIP,
        gatewayIP: profileIdentity.gatewayIP,
        guestMAC: profileIdentity.guestMAC,
        gatewayMAC: profileIdentity.gatewayMAC
      )

      let effectiveDirectoryURLs: [URL] = {
        let rawURLs: [URL]
        if let explicit = options.sharedDirectories {
          rawURLs = explicit
        } else {
          rawURLs = profile.sharedDirectories.map {
            URL(fileURLWithPath: $0, isDirectory: true).standardizedFileURL
          }
        }
        let fm = FileManager.default
        return rawURLs.filter { url in
          var isDir: ObjCBool = false
          return fm.fileExists(atPath: url.path, isDirectory: &isDir) && isDir.boolValue
        }
      }()
      let sharedDirMap = MacOSVMStore.buildVirtioFSDirectoryMap(for: effectiveDirectoryURLs)
      let telemetryWorkspacePath = effectiveDirectoryURLs.first?.path ?? profileDir.path

      let sessionId = UUID().uuidString
      var proxySidecar: ProxySidecar?
      var activeProxy: SOCKS5Proxy?
      var routeLabel = ""

      if let explicitURL = options.socks5ProxyURL, !explicitURL.isEmpty {
        let dns = try options.socks5DNS.map { try SOCKS5DNS(url: $0) } ?? .default
        let parsed = try SOCKS5Proxy(
          url: explicitURL,
          environment: ProcessInfo.processInfo.environment,
          dns: dns,
          routeLabel: explicitURL,
          sessionId: sessionId,
          workspacePath: telemetryWorkspacePath
        )
        activeProxy = parsed
        routeLabel = "\(parsed.host):\(parsed.port)"
      } else {
        let vmProxyConfig = VMProxyStore.load().resolved(for: profileIdentity)
        if vmProxyConfig.enabled, !vmProxyConfig.nodes.isEmpty {
          let sidecar = try await ProxySidecar.start(
            config: vmProxyConfig,
            logLevel: "warning",
            sessionId: sessionId,
            workspacePath: telemetryWorkspacePath,
            streamErrorsToTelemetry: true,
            blockQUIC: true
          )
          proxySidecar = sidecar
          activeProxy = sidecar.socks5Proxy.withTelemetry(
            sessionId: sessionId,
            workspacePath: telemetryWorkspacePath
          )
          routeLabel = sidecar.selectedNodeName
        }
      }

      guard let socks5Proxy = activeProxy else {
        proxySidecar?.stop()
        throw MacOSVMError.proxyRequired
      }

      let socksHelper: SOCKSNetworkHelper
      do {
        socksHelper = try await SOCKSNetworkHelper.launch(
          proxy: socks5Proxy,
          identity: networkIdentity,
          executableURL: ExecutableLocation.url
        )
      } catch {
        proxySidecar?.stop()
        throw error
      }

      do {
        try? MacOSVMClipboardWire.materializeGuestTools(in: store.guestToolsDirectory)
        let configuration = try buildConfiguration(
          store: store,
          profile: profile,
          sharedDirectories: sharedDirMap,
          socksHelper: socksHelper
        )
        let vm = VZVirtualMachine(configuration: configuration)
        let ecidPrefix = store.machineIdentifierPrefix(for: profile.profileName)
        return MacOSVMSession(
          store: store,
          profile: profile,
          virtualMachine: vm,
          socksHelper: socksHelper,
          proxySidecar: proxySidecar,
          proxyRouteLabel: routeLabel.isEmpty ? "\(socks5Proxy.host):\(socks5Proxy.port)" : routeLabel,
          ecidPrefix: ecidPrefix,
          sharedDirectories: sharedDirMap
        )
      } catch {
        await socksHelper.stopAsync()
        proxySidecar?.stop()
        throw error
      }
    }

    static func isConcurrentLimitError(_ error: any Error) -> Bool {
      let nsError = error as NSError
      return nsError.domain == VZErrorDomain
        && nsError.code == VZError.Code.virtualMachineLimitExceeded.rawValue
    }

    static func createSparseDiskImage(at url: URL, sizeGiB: Int) throws {
      let fm = FileManager.default
      if fm.fileExists(atPath: url.path) {
        try fm.removeItem(at: url)
      }
      let fd = Darwin.open(url.path, O_RDWR | O_CREAT | O_TRUNC | O_CLOEXEC, 0o600)
      guard fd >= 0 else {
        let code = errno
        throw MacOSVMError.diskCreationFailed("\(String(cString: strerror(code))) (errno \(code))")
      }
      defer { _ = Darwin.close(fd) }
      let byteSize = off_t(sizeGiB) * 1024 * 1024 * 1024
      guard Darwin.ftruncate(fd, byteSize) == 0 else {
        let code = errno
        try? fm.removeItem(at: url)
        throw MacOSVMError.diskCreationFailed("\(String(cString: strerror(code))) (errno \(code))")
      }
    }
  }

  /// Streams a multi-gigabyte Apple IPSW restore image directly to disk without
  /// holding the archive in memory.
  private final class IPSWDownloader: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private struct State {
      var continuation: CheckedContinuation<Void, any Error>?
      var lastReportedPercent: Int = -1
    }

    private let destination: URL
    private let onProgress: (@Sendable (Double) -> Void)?
    private let state = Mutex(State())

    private init(destination: URL, onProgress: (@Sendable (Double) -> Void)?) {
      self.destination = destination
      self.onProgress = onProgress
      super.init()
    }

    static func download(
      from url: URL,
      to destination: URL,
      onProgress: (@Sendable (Double) -> Void)?
    ) async throws {
      let delegate = IPSWDownloader(destination: destination, onProgress: onProgress)
      let config = URLSessionConfiguration.default
      config.timeoutIntervalForResource = 60 * 60 * 4
      let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
      defer { session.finishTasksAndInvalidate() }

      try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
        delegate.state.withLock { $0.continuation = continuation }
        let task = session.downloadTask(with: url)
        task.resume()
      }
    }

    func urlSession(
      _ session: URLSession,
      downloadTask: URLSessionDownloadTask,
      didWriteData bytesWritten: Int64,
      totalBytesWritten: Int64,
      totalBytesExpectedToWrite: Int64
    ) {
      guard totalBytesExpectedToWrite > 0 else { return }
      let fraction = min(max(Double(totalBytesWritten) / Double(totalBytesExpectedToWrite), 0), 1)
      let percent = Int(fraction * 100)
      let shouldNotify = state.withLock { st -> Bool in
        guard percent != st.lastReportedPercent else { return false }
        st.lastReportedPercent = percent
        return true
      }
      if shouldNotify {
        onProgress?(fraction)
      }
    }

    func urlSession(
      _ session: URLSession,
      downloadTask: URLSessionDownloadTask,
      didFinishDownloadingTo location: URL
    ) {
      let result: Result<Void, any Error>
      do {
        let fm = FileManager.default
        if fm.fileExists(atPath: destination.path) {
          try fm.removeItem(at: destination)
        }
        try fm.moveItem(at: location, to: destination)
        result = .success(())
      } catch {
        result = .failure(MacOSVMError.ipswDownloadFailed(error.localizedDescription))
      }
      resumeOnce(with: result)
    }

    func urlSession(
      _ session: URLSession,
      task: URLSessionTask,
      didCompleteWithError error: (any Error)?
    ) {
      if let error {
        resumeOnce(with: .failure(MacOSVMError.ipswDownloadFailed(error.localizedDescription)))
      }
    }

    private func resumeOnce(with result: Result<Void, any Error>) {
      let cont = state.withLock { st -> CheckedContinuation<Void, any Error>? in
        let current = st.continuation
        st.continuation = nil
        return current
      }
      cont?.resume(with: result)
    }
  }
#endif
