import Foundation

#if canImport(Darwin)
  import Darwin
#elseif canImport(Glibc)
  import Glibc
#elseif canImport(Musl)
  import Musl
#endif

#if os(macOS) && arch(arm64) && canImport(Virtualization)
  import Virtualization
#endif

#if canImport(Darwin)
  // `clonefile(2)` is present in libSystem on macOS 10.12+. Declare directly so
  // builds do not depend on Darwin module map re-exports of <sys/clonefile.h>.
  @_silgen_name("clonefile")
  private func macOSVMSystemClonefile(
    _ source: UnsafePointer<CChar>,
    _ destination: UnsafePointer<CChar>,
    _ flags: UInt32
  ) -> Int32
#endif

/// Method used to materialize a per-profile macOS VM disk/auxiliary file from
/// the golden base image.
enum MacOSVMCloneMethod: String, Sendable, Equatable {
  /// Instant APFS copy-on-write clone (`clonefile(2)`).
  case apfsClone
  /// Full independent byte copy fallback (non-APFS / cross-volume).
  case copy
}

/// Metadata persisted alongside the installed macOS golden base image under
/// `~/.agentc/macos-vm/golden/metadata.json`.
struct MacOSVMGoldenMetadata: Codable, Sendable, Equatable {
  var macOSVersion: String
  var buildVersion: String
  var diskSizeGiB: Int
  var createdAt: String
  var ipswSource: String

  init(
    macOSVersion: String,
    buildVersion: String,
    diskSizeGiB: Int,
    createdAt: String = ISO8601DateFormatter().string(from: Date()),
    ipswSource: String
  ) {
    self.macOSVersion = macOSVersion
    self.buildVersion = buildVersion
    self.diskSizeGiB = diskSizeGiB
    self.createdAt = createdAt
    self.ipswSource = ipswSource
  }
}

/// Inspection summary of the installed golden macOS base image.
struct MacOSVMGoldenInfo: Sendable, Equatable {
  var directory: URL
  var diskURL: URL
  var hardwareModelURL: URL
  var auxiliaryURL: URL
  var metadata: MacOSVMGoldenMetadata?
  var diskSizeBytes: Int64
}

/// Configuration persisted for each cloned macOS VM profile under
/// `~/.agentc/macos-vm/profiles/<profileName>/config.json`.
struct MacOSVMProfileConfig: Codable, Sendable, Equatable {
  var profileName: String
  var cpus: Int
  var memoryGiB: Int
  var diskSizeGiB: Int
  var displayWidth: Int
  var displayHeight: Int
  var pixelsPerInch: Int
  var createdAt: String
  var hasSavedState: Bool
  /// Host directory paths auto-mounted into the macOS guest at `/Volumes/My Shared Files/<name>`.
  var sharedDirectories: [String]

  enum CodingKeys: String, CodingKey {
    case profileName
    case cpus
    case memoryGiB
    case diskSizeGiB
    case displayWidth
    case displayHeight
    case pixelsPerInch
    case createdAt
    case hasSavedState
    case sharedDirectories
  }

  init(
    profileName: String,
    cpus: Int = 4,
    memoryGiB: Int = 8,
    diskSizeGiB: Int = 64,
    displayWidth: Int = 1920,
    displayHeight: Int = 1200,
    pixelsPerInch: Int = 144,
    createdAt: String = ISO8601DateFormatter().string(from: Date()),
    hasSavedState: Bool = false,
    sharedDirectories: [String] = []
  ) {
    self.profileName = profileName
    self.cpus = cpus
    self.memoryGiB = memoryGiB
    self.diskSizeGiB = diskSizeGiB
    self.displayWidth = displayWidth
    self.displayHeight = displayHeight
    self.pixelsPerInch = pixelsPerInch
    self.createdAt = createdAt
    self.hasSavedState = hasSavedState
    self.sharedDirectories = sharedDirectories
  }

  init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    self.profileName = try container.decode(String.self, forKey: .profileName)
    self.cpus = try container.decode(Int.self, forKey: .cpus)
    self.memoryGiB = try container.decode(Int.self, forKey: .memoryGiB)
    self.diskSizeGiB = try container.decode(Int.self, forKey: .diskSizeGiB)
    self.displayWidth = try container.decode(Int.self, forKey: .displayWidth)
    self.displayHeight = try container.decode(Int.self, forKey: .displayHeight)
    self.pixelsPerInch = try container.decode(Int.self, forKey: .pixelsPerInch)
    self.createdAt = try container.decode(String.self, forKey: .createdAt)
    self.hasSavedState = try container.decodeIfPresent(Bool.self, forKey: .hasSavedState) ?? false
    self.sharedDirectories = try container.decodeIfPresent([String].self, forKey: .sharedDirectories) ?? []
  }
}

/// Errors thrown by `MacOSVMStore`.
enum MacOSVMStoreError: Error, LocalizedError, Sendable, Equatable {
  case invalidProfileName(String)
  case goldenImageMissing(String)
  case profileAlreadyExists(String)
  case profileNotFound(String)
  case sourceProfileRunning(String)
  case destinationAlreadyExists(String)
  case cloneFailed(String)
  case invalidHardwareModel
  case invalidMachineIdentifier
  case concurrentLimitReached(activeProfiles: [String])

  var errorDescription: String? {
    switch self {
    case .invalidProfileName(let name):
      return "Invalid macOS VM profile name '\(name)'. Use letters, digits, '-', '_', or '.'."
    case .goldenImageMissing(let detail):
      return "Golden macOS VM image is not ready (\(detail)). Run 'agentc macos-vm setup' first."
    case .profileAlreadyExists(let name):
      return "macOS VM profile '\(name)' already exists."
    case .profileNotFound(let name):
      return "macOS VM profile '\(name)' does not exist. Run 'agentc macos-vm clone \(name)' first."
    case .sourceProfileRunning(let name):
      return "Cannot clone from '\(name)' while it is running. Suspend or shut down '\(name)' first so its disk is clean."
    case .destinationAlreadyExists(let path):
      return "Refusing to overwrite existing file at \(path)."
    case .cloneFailed(let detail):
      return "Failed to clone VM image file: \(detail)"
    case .invalidHardwareModel:
      return "Saved golden hardware-model.bin is invalid or unreadable."
    case .invalidMachineIdentifier:
      return "Saved profile machine-id.bin is invalid or unreadable."
    case .concurrentLimitReached(let activeProfiles):
      let list = activeProfiles.isEmpty ? "2 active macOS VMs" : activeProfiles.joined(separator: ", ")
      return "Apple macOS virtualization allows at most \(MacOSVMStore.maxConcurrentMacOSVMs) concurrent macOS VMs (currently running: \(list)). Suspend one with 'agentc macos-vm suspend <profile>' to free a slot."
    }
  }
}

/// Manages on-disk storage for Tier 4 native Apple Silicon macOS Micro-VMs:
///
/// ```
/// ~/.agentc/macos-vm/
/// ├── golden/
/// │   ├── disk.img
/// │   ├── hardware-model.bin
/// │   ├── auxiliary.img
/// │   └── metadata.json
/// ├── profiles/
/// │   └── <profileName>/
/// │       ├── disk.img          (APFS CoW clone of golden/disk.img)
/// │       ├── auxiliary.img     (APFS CoW clone of golden/auxiliary.img)
/// │       ├── machine-id.bin    (unique per-profile VZMacMachineIdentifier ECID)
/// │       ├── state.vzvmsave    (macOS 14+ instant suspend/resume snapshot)
/// │       └── config.json
/// └── run/
///     └── <profileName>.pid     (live process lock for 2-VM limit & CLI suspend)
/// ```
struct MacOSVMStore: Sendable {
  /// Apple macOS SLA and Virtualization.framework enforce a hard cap of 2
  /// concurrently running macOS virtual machines per host.
  static let maxConcurrentMacOSVMs = 2

  let baseDirectory: URL

  static var defaultBaseDirectory: URL {
    MigrationCheck.homeDir.appendingPathComponent(".agentc/macos-vm", isDirectory: true)
  }

  init(baseDirectory: URL = MacOSVMStore.defaultBaseDirectory) {
    self.baseDirectory = baseDirectory.standardizedFileURL
  }

  // MARK: - Golden Image Paths

  var goldenDirectory: URL {
    baseDirectory.appendingPathComponent("golden", isDirectory: true)
  }

  var goldenDiskURL: URL {
    goldenDirectory.appendingPathComponent("disk.img")
  }

  var goldenHardwareModelURL: URL {
    goldenDirectory.appendingPathComponent("hardware-model.bin")
  }

  var goldenAuxiliaryURL: URL {
    goldenDirectory.appendingPathComponent("auxiliary.img")
  }

  var goldenMetadataURL: URL {
    goldenDirectory.appendingPathComponent("metadata.json")
  }

  /// Read-only guest tools directory mounted at `/Volumes/My Shared Files/agentc-tools`
  /// containing the zero-dependency clipboard sync helper and double-clickable installer.
  var guestToolsDirectory: URL {
    baseDirectory.appendingPathComponent("tools", isDirectory: true)
  }

  // MARK: - Profile VM Paths

  var profilesDirectory: URL {
    baseDirectory.appendingPathComponent("profiles", isDirectory: true)
  }

  var runtimeLocksDirectory: URL {
    baseDirectory.appendingPathComponent("run", isDirectory: true)
  }

  func profileDirectory(for name: String) -> URL {
    profilesDirectory.appendingPathComponent(name, isDirectory: true)
  }

  func profileDiskURL(for name: String) -> URL {
    profileDirectory(for: name).appendingPathComponent("disk.img")
  }

  func profileAuxiliaryURL(for name: String) -> URL {
    profileDirectory(for: name).appendingPathComponent("auxiliary.img")
  }

  func profileMachineIDURL(for name: String) -> URL {
    profileDirectory(for: name).appendingPathComponent("machine-id.bin")
  }

  func profileSavedStateURL(for name: String) -> URL {
    profileDirectory(for: name).appendingPathComponent("state.vzvmsave")
  }

  func profileConfigURL(for name: String) -> URL {
    profileDirectory(for: name).appendingPathComponent("config.json")
  }

  func runtimeLockURL(for name: String) -> URL {
    runtimeLocksDirectory.appendingPathComponent("\(name).pid")
  }

  // MARK: - Validation & APFS CoW Cloning

  static func validateProfileName(_ raw: String) throws -> String {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty, trimmed != ".", trimmed != "..", trimmed.count <= 64 else {
      throw MacOSVMStoreError.invalidProfileName(raw)
    }
    let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_."))
    guard trimmed.unicodeScalars.allSatisfy({ allowed.contains($0) }) else {
      throw MacOSVMStoreError.invalidProfileName(raw)
    }
    return trimmed
  }

  /// Clones `source` to `destination` using APFS copy-on-write (`clonefile(2)`)
  /// when supported on Darwin, falling back to an independent byte copy only when
  /// the underlying filesystem does not support CoW clones.
  @discardableResult
  static func cloneFileCoW(from source: URL, to destination: URL) throws -> MacOSVMCloneMethod {
    let fm = FileManager.default
    guard !fm.fileExists(atPath: destination.path) else {
      throw MacOSVMStoreError.destinationAlreadyExists(destination.path)
    }

    #if canImport(Darwin)
      let rc = source.withUnsafeFileSystemRepresentation { srcPath -> Int32 in
        guard let srcPath else { return -1 }
        return destination.withUnsafeFileSystemRepresentation { dstPath -> Int32 in
          guard let dstPath else { return -1 }
          return macOSVMSystemClonefile(srcPath, dstPath, 0)
        }
      }
      if rc == 0 {
        return .apfsClone
      }
      let code = errno
      let unsupported = code == ENOTSUP || code == EOPNOTSUPP || code == EXDEV || code == EINVAL
      if !unsupported {
        throw MacOSVMStoreError.cloneFailed("\(String(cString: strerror(code))) (errno \(code))")
      }
    #endif

    do {
      try fm.copyItem(at: source, to: destination)
      return .copy
    } catch {
      throw MacOSVMStoreError.cloneFailed(error.localizedDescription)
    }
  }

  // MARK: - Golden Image Operations

  func inspectGoldenImage() -> MacOSVMGoldenInfo? {
    let fm = FileManager.default
    guard fm.fileExists(atPath: goldenDiskURL.path),
      fm.fileExists(atPath: goldenHardwareModelURL.path),
      fm.fileExists(atPath: goldenAuxiliaryURL.path)
    else {
      return nil
    }
    let metadata: MacOSVMGoldenMetadata?
    if let data = try? Data(contentsOf: goldenMetadataURL) {
      metadata = try? JSONDecoder().decode(MacOSVMGoldenMetadata.self, from: data)
    } else {
      metadata = nil
    }
    let attrs = try? fm.attributesOfItem(atPath: goldenDiskURL.path)
    let sizeBytes = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
    return MacOSVMGoldenInfo(
      directory: goldenDirectory,
      diskURL: goldenDiskURL,
      hardwareModelURL: goldenHardwareModelURL,
      auxiliaryURL: goldenAuxiliaryURL,
      metadata: metadata,
      diskSizeBytes: sizeBytes
    )
  }

  func saveGoldenMetadata(_ metadata: MacOSVMGoldenMetadata) throws {
    let fm = FileManager.default
    try fm.createDirectory(at: goldenDirectory, withIntermediateDirectories: true)
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    var data = try encoder.encode(metadata)
    data.append(0x0A)
    try data.write(to: goldenMetadataURL, options: .atomic)
  }

  // MARK: - Profile VM Operations

  /// Normalizes host directories into unique Finder mount names for
  /// `VZMultipleDirectoryShare` under `/Volumes/My Shared Files/<name>`.
  static func buildVirtioFSDirectoryMap(for urls: [URL]) -> [String: URL] {
    var seenPaths = Set<String>()
    var usedNames = Set<String>()
    var mapping: [String: URL] = [:]

    for rawURL in urls {
      let standardized = rawURL.standardizedFileURL
      guard seenPaths.insert(standardized.path).inserted else { continue }
      let rawName = standardized.lastPathComponent
        .replacingOccurrences(of: "/", with: "-")
        .trimmingCharacters(in: .whitespacesAndNewlines)
      let baseName = (rawName.isEmpty || rawName == "." || rawName == "..") ? "workspace" : rawName
      var candidate = baseName
      var suffix = 2
      while usedNames.contains(candidate.lowercased()) {
        candidate = "\(baseName)-\(suffix)"
        suffix += 1
      }
      usedNames.insert(candidate.lowercased())
      mapping[candidate] = standardized
    }
    return mapping
  }

  /// Clones the golden macOS disk and auxiliary storage via APFS CoW into a new
  /// per-profile VM directory and generates a brand-new unique synthetic hardware
  /// ECID (`VZMacMachineIdentifier`) persisted to `machine-id.bin`.
  @discardableResult
  func createProfileVM(
    name rawName: String,
    cpus: Int = 4,
    memoryGiB: Int = 8,
    displayWidth: Int = 1920,
    displayHeight: Int = 1200,
    pixelsPerInch: Int = 144,
    sharedDirectories: [String] = []
  ) throws -> MacOSVMProfileConfig {
    let name = try Self.validateProfileName(rawName)
    let fm = FileManager.default

    guard fm.fileExists(atPath: goldenDiskURL.path) else {
      throw MacOSVMStoreError.goldenImageMissing("missing golden/disk.img")
    }
    guard fm.fileExists(atPath: goldenHardwareModelURL.path) else {
      throw MacOSVMStoreError.goldenImageMissing("missing golden/hardware-model.bin")
    }
    guard fm.fileExists(atPath: goldenAuxiliaryURL.path) else {
      throw MacOSVMStoreError.goldenImageMissing("missing golden/auxiliary.img")
    }

    let dir = profileDirectory(for: name)
    guard !fm.fileExists(atPath: dir.path) else {
      throw MacOSVMStoreError.profileAlreadyExists(name)
    }

    try fm.createDirectory(at: dir, withIntermediateDirectories: true)
    do {
      try Self.cloneFileCoW(from: goldenDiskURL, to: profileDiskURL(for: name))
      try Self.cloneFileCoW(from: goldenAuxiliaryURL, to: profileAuxiliaryURL(for: name))

      let machineIDData = Self.generateUniqueMachineIdentifierData()
      let machineIDURL = profileMachineIDURL(for: name)
      try machineIDData.write(to: machineIDURL, options: .atomic)
      try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: machineIDURL.path)

      let goldenInfo = inspectGoldenImage()
      let inferredDiskGiB: Int = {
        if let metaGiB = goldenInfo?.metadata?.diskSizeGiB, metaGiB > 0 {
          return metaGiB
        }
        if let bytes = goldenInfo?.diskSizeBytes, bytes > 0 {
          return max(1, Int((bytes + (1 << 30) - 1) / (1 << 30)))
        }
        return 64
      }()

      let config = MacOSVMProfileConfig(
        profileName: name,
        cpus: max(1, cpus),
        memoryGiB: max(2, memoryGiB),
        diskSizeGiB: inferredDiskGiB,
        displayWidth: max(800, displayWidth),
        displayHeight: max(600, displayHeight),
        pixelsPerInch: max(72, pixelsPerInch),
        hasSavedState: false,
        sharedDirectories: sharedDirectories
      )
      try saveProfileConfig(config)
      return config
    } catch {
      try? fm.removeItem(at: dir)
      throw error
    }
  }

  /// Clones an already-configured macOS VM profile (e.g. one with Setup Assistant completed,
  /// Claude Desktop installed, and Clipboard Sync enabled) via APFS CoW into a brand-new
  /// profile with a fresh unique synthetic ECID (`VZMacMachineIdentifier`) and clean boot state.
  @discardableResult
  func cloneProfileVM(
    from sourceRawName: String,
    to targetRawName: String,
    cpus: Int? = nil,
    memoryGiB: Int? = nil,
    displayWidth: Int? = nil,
    displayHeight: Int? = nil,
    sharedDirectories: [String]? = nil
  ) throws -> MacOSVMProfileConfig {
    let sourceName = try Self.validateProfileName(sourceRawName)
    let targetName = try Self.validateProfileName(targetRawName)
    let fm = FileManager.default

    let sourceConfig = try loadProfileConfig(name: sourceName)
    if runningPID(for: sourceName) != nil {
      throw MacOSVMStoreError.sourceProfileRunning(sourceName)
    }

    let targetDir = profileDirectory(for: targetName)
    guard !fm.fileExists(atPath: targetDir.path) else {
      throw MacOSVMStoreError.profileAlreadyExists(targetName)
    }

    try fm.createDirectory(at: targetDir, withIntermediateDirectories: true)
    do {
      try Self.cloneFileCoW(from: profileDiskURL(for: sourceName), to: profileDiskURL(for: targetName))
      try Self.cloneFileCoW(
        from: profileAuxiliaryURL(for: sourceName), to: profileAuxiliaryURL(for: targetName))

      // Always mint a brand-new hardware ECID so the cloned VM is a distinct Mac identity.
      let machineIDData = Self.generateUniqueMachineIdentifierData()
      let machineIDURL = profileMachineIDURL(for: targetName)
      try machineIDData.write(to: machineIDURL, options: .atomic)
      try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: machineIDURL.path)

      let config = MacOSVMProfileConfig(
        profileName: targetName,
        cpus: max(1, cpus ?? sourceConfig.cpus),
        memoryGiB: max(2, memoryGiB ?? sourceConfig.memoryGiB),
        diskSizeGiB: sourceConfig.diskSizeGiB,
        displayWidth: max(800, displayWidth ?? sourceConfig.displayWidth),
        displayHeight: max(600, displayHeight ?? sourceConfig.displayHeight),
        pixelsPerInch: sourceConfig.pixelsPerInch,
        hasSavedState: false,
        sharedDirectories: sharedDirectories ?? sourceConfig.sharedDirectories
      )
      try saveProfileConfig(config)
      return config
    } catch {
      try? fm.removeItem(at: targetDir)
      throw error
    }
  }

  func loadProfileConfig(name rawName: String) throws -> MacOSVMProfileConfig {
    let name = try Self.validateProfileName(rawName)
    let url = profileConfigURL(for: name)
    guard FileManager.default.fileExists(atPath: url.path) else {
      throw MacOSVMStoreError.profileNotFound(name)
    }
    let data = try Data(contentsOf: url)
    var config = try JSONDecoder().decode(MacOSVMProfileConfig.self, from: data)
    config.hasSavedState = hasSavedState(name: name)
    return config
  }

  func saveProfileConfig(_ config: MacOSVMProfileConfig) throws {
    let name = try Self.validateProfileName(config.profileName)
    let dir = profileDirectory(for: name)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    var data = try encoder.encode(config)
    data.append(0x0A)
    try data.write(to: profileConfigURL(for: name), options: .atomic)
  }

  func listProfileVMs() throws -> [MacOSVMProfileConfig] {
    let fm = FileManager.default
    guard fm.fileExists(atPath: profilesDirectory.path) else {
      return []
    }
    let entries = try fm.contentsOfDirectory(
      at: profilesDirectory,
      includingPropertiesForKeys: [.isDirectoryKey],
      options: [.skipsHiddenFiles]
    )
    var results: [MacOSVMProfileConfig] = []
    for entry in entries {
      let values = try? entry.resourceValues(forKeys: [.isDirectoryKey])
      guard values?.isDirectory == true else { continue }
      let name = entry.lastPathComponent
      if let config = try? loadProfileConfig(name: name) {
        results.append(config)
      }
    }
    return results.sorted { $0.profileName.localizedCaseInsensitiveCompare($1.profileName) == .orderedAscending }
  }

  func deleteProfileVM(name rawName: String) throws {
    let name = try Self.validateProfileName(rawName)
    let dir = profileDirectory(for: name)
    guard FileManager.default.fileExists(atPath: dir.path) else {
      throw MacOSVMStoreError.profileNotFound(name)
    }
    try FileManager.default.removeItem(at: dir)
    try? FileManager.default.removeItem(at: runtimeLockURL(for: name))
  }

  func hasSavedState(name rawName: String) -> Bool {
    guard let name = try? Self.validateProfileName(rawName) else { return false }
    return FileManager.default.fileExists(atPath: profileSavedStateURL(for: name).path)
  }

  func removeSavedState(name rawName: String) throws {
    let name = try Self.validateProfileName(rawName)
    let url = profileSavedStateURL(for: name)
    if FileManager.default.fileExists(atPath: url.path) {
      try FileManager.default.removeItem(at: url)
    }
    if var config = try? loadProfileConfig(name: name) {
      config.hasSavedState = false
      try? saveProfileConfig(config)
    }
  }

  /// Short uppercase hex identifier derived from `machine-id.bin` for display
  /// in window chrome and CLI listings (proves per-profile synthetic ECID).
  func machineIdentifierPrefix(for rawName: String) -> String {
    guard let name = try? Self.validateProfileName(rawName),
      let data = try? Data(contentsOf: profileMachineIDURL(for: name)),
      !data.isEmpty
    else {
      return "unknown"
    }
    // Skip any common plist/header prefix by folding the full representation
    // into a stable 64-bit FNV-1a digest for concise, distinct ECID display.
    var hash: UInt64 = 0xcbf2_9ce4_8422_2325
    for byte in data {
      hash ^= UInt64(byte)
      hash &*= 0x0000_0100_0000_01b3
    }
    return String(format: "%012llX", hash & 0x0000_ffff_ffff_ffff)
  }

  // MARK: - Concurrent macOS VM Slot Tracking (Apple 2-VM Limit)

  func activeRunningProfiles() -> [(profile: String, pid: Int32)] {
    let fm = FileManager.default
    guard let files = try? fm.contentsOfDirectory(
      at: runtimeLocksDirectory,
      includingPropertiesForKeys: nil,
      options: [.skipsHiddenFiles]
    ) else {
      return []
    }
    var active: [(String, Int32)] = []
    for file in files where file.pathExtension == "pid" {
      let profile = file.deletingPathExtension().lastPathComponent
      guard let raw = try? String(contentsOf: file, encoding: .utf8)
        .trimmingCharacters(in: .whitespacesAndNewlines),
        let pid = Int32(raw), pid > 0,
        Self.isProcessAlive(pid)
      else {
        try? fm.removeItem(at: file)
        continue
      }
      active.append((profile, pid))
    }
    return active.sorted { $0.0 < $1.0 }
  }

  func runningPID(for rawName: String) -> Int32? {
    guard let name = try? Self.validateProfileName(rawName) else { return nil }
    return activeRunningProfiles().first(where: { $0.profile == name })?.pid
  }

  func acquireRuntimeLock(for rawName: String, pid: Int32 = getpid()) throws {
    let name = try Self.validateProfileName(rawName)
    let active = activeRunningProfiles()
    let others = active.filter { $0.profile != name || $0.pid != pid }
    if others.count >= Self.maxConcurrentMacOSVMs {
      throw MacOSVMStoreError.concurrentLimitReached(activeProfiles: others.map(\.profile))
    }
    try FileManager.default.createDirectory(
      at: runtimeLocksDirectory, withIntermediateDirectories: true)
    try "\(pid)\n".write(to: runtimeLockURL(for: name), atomically: true, encoding: .utf8)
  }

  func releaseRuntimeLock(for rawName: String, pid: Int32 = getpid()) {
    guard let name = try? Self.validateProfileName(rawName) else { return }
    let url = runtimeLockURL(for: name)
    guard let raw = try? String(contentsOf: url, encoding: .utf8)
      .trimmingCharacters(in: .whitespacesAndNewlines),
      Int32(raw) == pid
    else {
      return
    }
    try? FileManager.default.removeItem(at: url)
  }

  private static func isProcessAlive(_ pid: Int32) -> Bool {
    guard pid > 0 else { return false }
    #if canImport(Darwin)
      if Darwin.kill(pid, 0) == 0 { return true }
      return errno == EPERM
    #elseif canImport(Glibc)
      if Glibc.kill(pid, 0) == 0 { return true }
      return errno == EPERM
    #elseif canImport(Musl)
      if Musl.kill(pid, 0) == 0 { return true }
      return errno == EPERM
    #else
      return false
    #endif
  }

  private static func generateUniqueMachineIdentifierData() -> Data {
    #if os(macOS) && arch(arm64) && canImport(Virtualization)
      return VZMacMachineIdentifier().dataRepresentation
    #else
      var bytes = [UInt8](repeating: 0, count: 32)
      for i in 0..<bytes.count {
        bytes[i] = UInt8.random(in: 0...255)
      }
      return Data(bytes)
    #endif
  }

  // MARK: - Apple Silicon Virtualization Helpers

  #if os(macOS) && arch(arm64) && canImport(Virtualization)
    func loadHardwareModel() throws -> VZMacHardwareModel {
      let data: Data
      do {
        data = try Data(contentsOf: goldenHardwareModelURL)
      } catch {
        throw MacOSVMStoreError.goldenImageMissing("missing golden/hardware-model.bin")
      }
      guard let model = VZMacHardwareModel(dataRepresentation: data) else {
        throw MacOSVMStoreError.invalidHardwareModel
      }
      return model
    }

    func loadMachineIdentifier(for rawName: String) throws -> VZMacMachineIdentifier {
      let name = try Self.validateProfileName(rawName)
      let data: Data
      do {
        data = try Data(contentsOf: profileMachineIDURL(for: name))
      } catch {
        throw MacOSVMStoreError.profileNotFound(name)
      }
      guard let identifier = VZMacMachineIdentifier(dataRepresentation: data) else {
        throw MacOSVMStoreError.invalidMachineIdentifier
      }
      return identifier
    }
  #endif
}
