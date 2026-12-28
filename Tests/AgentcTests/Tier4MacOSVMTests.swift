import ArgumentParser
import Foundation
import Testing

@testable import agentc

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

@Suite("Tier 4 Native macOS Micro-VM")
struct Tier4MacOSVMTests {

  private static func makeTempDir() throws -> URL {
    let dir = FileManager.default.temporaryDirectory
      .appendingPathComponent("agentc-tier4-tests-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
  }

  private static func seedFakeGoldenImage(in store: MacOSVMStore) throws {
    try FileManager.default.createDirectory(
      at: store.goldenDirectory, withIntermediateDirectories: true)
    try Data("GOLDEN-DISK-CONTENT-0123456789".utf8).write(to: store.goldenDiskURL)
    try Data("GOLDEN-AUX-CONTENT".utf8).write(to: store.goldenAuxiliaryURL)
    try Data([0xde, 0xad, 0xbe, 0xef]).write(to: store.goldenHardwareModelURL)
    let metadata = MacOSVMGoldenMetadata(
      macOSVersion: "15.4.0",
      buildVersion: "24E248",
      diskSizeGiB: 64,
      createdAt: "2026-01-01T00:00:00Z",
      ipswSource: "UniversalMac_15.4_24E248_Restore.ipsw"
    )
    try store.saveGoldenMetadata(metadata)
  }

  // MARK: - Store Layout & APFS CoW Cloning

  @Test("MacOSVMStore directory layout matches ~/.agentc/macos-vm specification")
  func directoryLayout() throws {
    let root = try Self.makeTempDir()
    defer { try? FileManager.default.removeItem(at: root) }
    let store = MacOSVMStore(baseDirectory: root)

    #expect(store.goldenDirectory == root.appendingPathComponent("golden", isDirectory: true))
    #expect(store.goldenDiskURL.lastPathComponent == "disk.img")
    #expect(store.goldenHardwareModelURL.lastPathComponent == "hardware-model.bin")
    #expect(store.goldenAuxiliaryURL.lastPathComponent == "auxiliary.img")
    #expect(store.goldenMetadataURL.lastPathComponent == "metadata.json")
    #expect(store.profileDiskURL(for: "work-us").path.hasSuffix("/profiles/work-us/disk.img"))
    #expect(store.profileAuxiliaryURL(for: "work-us").path.hasSuffix("/profiles/work-us/auxiliary.img"))
    #expect(store.profileMachineIDURL(for: "work-us").path.hasSuffix("/profiles/work-us/machine-id.bin"))
    #expect(store.profileSavedStateURL(for: "work-us").path.hasSuffix("/profiles/work-us/state.vzvmsave"))
    #expect(store.profileConfigURL(for: "work-us").path.hasSuffix("/profiles/work-us/config.json"))
  }

  @Test("cloneFileCoW clones via APFS clonefile(2) and maintains copy-on-write independence")
  func apfsCoWCloneIndependence() throws {
    let root = try Self.makeTempDir()
    defer { try? FileManager.default.removeItem(at: root) }

    let source = root.appendingPathComponent("golden.img")
    let clone = root.appendingPathComponent("cloned.img")
    let originalBytes = Data("ORIGINAL-GOLDEN-DISK-DATA-AAA".utf8)
    try originalBytes.write(to: source)

    let method = try MacOSVMStore.cloneFileCoW(from: source, to: clone)
    #if os(macOS)
      // macOS temp volume is APFS in standard environments; either way clone must succeed.
      #expect(method == .apfsClone || method == .copy)
    #else
      #expect(method == .copy)
    #endif

    #expect(try Data(contentsOf: clone) == originalBytes)

    // Mutate the clone and verify source is untouched (true CoW, never a hard link).
    let mutatedBytes = Data("MUTATED-PROFILE-DISK-DATA-BBB".utf8)
    try mutatedBytes.write(to: clone, options: .atomic)
    #expect(try Data(contentsOf: source) == originalBytes)
    #expect(try Data(contentsOf: clone) == mutatedBytes)

    // Refuses to overwrite an existing destination.
    #expect(throws: MacOSVMStoreError.destinationAlreadyExists(clone.path)) {
      try MacOSVMStore.cloneFileCoW(from: source, to: clone)
    }
  }

  // MARK: - Per-Profile Unique ECID & Metadata Round-Trip

  @Test("createProfileVM generates distinct persistent VZMacMachineIdentifier ECIDs per profile")
  func uniquePerProfileMachineIdentifiers() throws {
    let root = try Self.makeTempDir()
    defer { try? FileManager.default.removeItem(at: root) }
    let store = MacOSVMStore(baseDirectory: root)
    try Self.seedFakeGoldenImage(in: store)

    let configA = try store.createProfileVM(name: "profile-a", cpus: 4, memoryGiB: 8)
    let configB = try store.createProfileVM(name: "profile-b", cpus: 6, memoryGiB: 12)

    #expect(configA.profileName == "profile-a")
    #expect(configA.cpus == 4)
    #expect(configA.memoryGiB == 8)
    #expect(configB.profileName == "profile-b")
    #expect(configB.cpus == 6)
    #expect(configB.memoryGiB == 12)

    let dataA = try Data(contentsOf: store.profileMachineIDURL(for: "profile-a"))
    let dataB = try Data(contentsOf: store.profileMachineIDURL(for: "profile-b"))
    #expect(!dataA.isEmpty)
    #expect(!dataB.isEmpty)
    #expect(dataA != dataB)

    let prefixA = store.machineIdentifierPrefix(for: "profile-a")
    let prefixB = store.machineIdentifierPrefix(for: "profile-b")
    #expect(prefixA != "unknown")
    #expect(prefixB != "unknown")
    #expect(prefixA != prefixB)

    #if os(macOS) && arch(arm64) && canImport(Virtualization)
      let idA = try store.loadMachineIdentifier(for: "profile-a")
      let idB = try store.loadMachineIdentifier(for: "profile-b")
      #expect(idA != idB)
      #expect(idA.dataRepresentation == dataA)
      #expect(idB.dataRepresentation == dataB)
    #endif

    // Verify list, saved state detection, golden inspection, and deletion.
    let golden = try #require(store.inspectGoldenImage())
    #expect(golden.metadata?.macOSVersion == "15.4.0")
    #expect(golden.metadata?.buildVersion == "24E248")

    #expect(!store.hasSavedState(name: "profile-a"))
    try Data([1, 2, 3, 4]).write(to: store.profileSavedStateURL(for: "profile-a"))
    #expect(store.hasSavedState(name: "profile-a"))

    let listed = try store.listProfileVMs()
    #expect(listed.map(\.profileName) == ["profile-a", "profile-b"])
    #expect(listed.first(where: { $0.profileName == "profile-a" })?.hasSavedState == true)
    #expect(listed.first(where: { $0.profileName == "profile-b" })?.hasSavedState == false)

    try store.removeSavedState(name: "profile-a")
    #expect(!store.hasSavedState(name: "profile-a"))

    try store.deleteProfileVM(name: "profile-b")
    #expect(try store.listProfileVMs().map(\.profileName) == ["profile-a"])
  }

  @Test("MacOSVMProfileConfig JSON round-trip and validation errors")
  func configRoundTripAndValidation() throws {
    let original = MacOSVMProfileConfig(
      profileName: "us-prod_01",
      cpus: 4,
      memoryGiB: 16,
      diskSizeGiB: 80,
      displayWidth: 2560,
      displayHeight: 1600,
      pixelsPerInch: 220,
      createdAt: "2026-04-01T12:00:00Z",
      hasSavedState: true,
      sharedDirectories: ["/tmp/proj-a", "/tmp/proj-b"]
    )
    let encoded = try JSONEncoder().encode(original)
    let decoded = try JSONDecoder().decode(MacOSVMProfileConfig.self, from: encoded)
    #expect(decoded == original)

    // Backward compatibility: legacy config.json without sharedDirectories decodes to [].
    let legacyJSON = """
      {"profileName":"legacy","cpus":4,"memoryGiB":8,"diskSizeGiB":64,"displayWidth":1920,"displayHeight":1200,"pixelsPerInch":144,"createdAt":"2026-01-01T00:00:00Z","hasSavedState":false}
      """
    let legacyDecoded = try JSONDecoder().decode(MacOSVMProfileConfig.self, from: Data(legacyJSON.utf8))
    #expect(legacyDecoded.sharedDirectories.isEmpty)

    // VirtioFS Finder automount name deduplication & collision handling.
    let dirMap = MacOSVMStore.buildVirtioFSDirectoryMap(for: [
      URL(fileURLWithPath: "/tmp/a/agentc"),
      URL(fileURLWithPath: "/tmp/b/agentc"),
      URL(fileURLWithPath: "/tmp/a/agentc"),
    ])
    #expect(dirMap.count == 2)
    #expect(dirMap["agentc"]?.path == "/tmp/a/agentc")
    #expect(dirMap["agentc-2"]?.path == "/tmp/b/agentc")

    let root = try Self.makeTempDir()
    defer { try? FileManager.default.removeItem(at: root) }
    let store = MacOSVMStore(baseDirectory: root)

    // Missing golden image fails clearly.
    #expect(throws: MacOSVMStoreError.goldenImageMissing("missing golden/disk.img")) {
      try store.createProfileVM(name: "alpha")
    }

    // Invalid profile names are rejected.
    #expect(throws: MacOSVMStoreError.invalidProfileName("../escape")) {
      _ = try MacOSVMStore.validateProfileName("../escape")
    }
    #expect(throws: MacOSVMStoreError.invalidProfileName("")) {
      _ = try MacOSVMStore.validateProfileName("")
    }

    // Duplicate profile fails clearly.
    try Self.seedFakeGoldenImage(in: store)
    _ = try store.createProfileVM(name: "dup")
    #expect(throws: MacOSVMStoreError.profileAlreadyExists("dup")) {
      try store.createProfileVM(name: "dup")
    }
  }

  @Test("Runtime slot lock enforces Apple's 2-concurrent-macOS-VM limit and prunes dead PIDs")
  func concurrentLimitEnforcement() throws {
    let root = try Self.makeTempDir()
    defer { try? FileManager.default.removeItem(at: root) }
    let store = MacOSVMStore(baseDirectory: root)

    let selfPID = getpid()
    // Seed a stale PID lock that should be automatically pruned.
    try FileManager.default.createDirectory(
      at: store.runtimeLocksDirectory, withIntermediateDirectories: true)
    try "9999999\n".write(to: store.runtimeLockURL(for: "stale"), atomically: true, encoding: .utf8)
    #expect(store.activeRunningProfiles().isEmpty)

    // Acquire 2 live slots using current process PID on distinct profile names.
    try store.acquireRuntimeLock(for: "vm-one", pid: selfPID)
    try store.acquireRuntimeLock(for: "vm-two", pid: selfPID)
    #expect(store.activeRunningProfiles().count == 2)

    // A third concurrent VM must be rejected with concurrentLimitReached.
    #expect(throws: MacOSVMStoreError.concurrentLimitReached(activeProfiles: ["vm-one", "vm-two"])) {
      try store.acquireRuntimeLock(for: "vm-three", pid: selfPID)
    }

    // Releasing one slot allows the third VM to acquire cleanly.
    store.releaseRuntimeLock(for: "vm-one", pid: selfPID)
    try store.acquireRuntimeLock(for: "vm-three", pid: selfPID)
    #expect(store.activeRunningProfiles().map(\.profile) == ["vm-three", "vm-two"])
  }

  // MARK: - CLI Argument Parsing

  @Test("MacOSVMCommand parses setup, clone, list, start, suspend, and delete subcommands")
  func cliParsing() throws {
    let setup = try MacOSVMCommand.Setup.parse([
      "--ipsw", "/tmp/macOS.ipsw", "--disk-gb", "96",
    ])
    #expect(setup.ipsw == "/tmp/macOS.ipsw")
    #expect(setup.diskGB == 96)

    let clone = try MacOSVMCommand.Clone.parse([
      "work-us", "--from", "base-us", "--cpus", "6", "--memory-gb", "12",
    ])
    #expect(clone.profile == "work-us")
    #expect(clone.from == "base-us")
    #expect(clone.cpus == 6)
    #expect(clone.memoryGB == 12)

    let list = try MacOSVMCommand.List.parse(["--store-dir", "/tmp/macos-vms"])
    #expect(list.storeDir == "/tmp/macos-vms")

    let start = try MacOSVMCommand.Start.parse([
      "work-us",
      "--workspace", "/tmp/project",
      "--workspace", "/tmp/other",
      "--socks5-proxy", "socks5://127.0.0.1:1080",
      "--no-resume",
    ])
    #expect(start.profile == "work-us")
    #expect(start.workspace == ["/tmp/project", "/tmp/other"])
    #expect(start.noWorkspace == false)
    #expect(start.socks5Proxy == "socks5://127.0.0.1:1080")
    #expect(start.noResume == true)

    let isolatedStart = try MacOSVMCommand.Start.parse(["work-us", "--no-workspace"])
    #expect(isolatedStart.noWorkspace == true)

    let suspend = try MacOSVMCommand.Suspend.parse(["work-us"])
    #expect(suspend.profile == "work-us")

    let del = try MacOSVMCommand.Delete.parse(["work-us", "--force"])
    #expect(del.profile == "work-us")
    #expect(del.force == true)
  }

  @Test("ProxySidecar blockQUIC injects UDP 443 REJECT rule for macOS VM stability")
  func mihomoBlockQUICRule() throws {
    let cfg = ProxySidecar.buildMihomoConfig(
      socksPort: 10808,
      dnsPort: 10853,
      proxies: [["name": "__agentc_exit__", "type": "socks5", "server": "127.0.0.1", "port": 1080]],
      primaryName: "__agentc_exit__",
      finalExitName: "__agentc_exit__",
      logLevel: "warning",
      useDoH: true,
      usePrimaryDNSFallback: false,
      blockQUIC: true
    )
    let rules = try #require(cfg["rules"] as? [String])
    #expect(rules.contains("AND,((NETWORK,UDP),(DST-PORT,443)),REJECT"))
  }

  @Test("MacOSVMKeystrokeMapper maps ASCII/symbols cleanly and skips CJK cleanly")
  func keystrokeMapperCoverage() {
    #if os(macOS)
      let sample = "Ab1!@:-/\n\t"
      let (strokes, skipped) = MacOSVMKeystrokeMapper.plan(for: sample)
      #expect(skipped == 0)
      #expect(strokes.count == sample.count)
      #expect(strokes[0].shift == true)
      #expect(strokes[1].shift == false)
      #expect(strokes[3].shift == true)

      let mixed = MacOSVMKeystrokeMapper.plan(for: "hi你好!")
      #expect(mixed.strokes.count == 3)
      #expect(mixed.skippedCount == 2)
    #endif
  }

  @Test("MacOSVMClipboardWire encodes exact Darwin sockaddr_vm, UTF-8 frames, and pure-ASCII installer")
  func clipboardWireProtocolAndInstaller() throws {
    let sockaddr = MacOSVMClipboardWire.darwinSockaddrVMData(port: 59_001, cid: 2)
    #expect(sockaddr.count == 12)
    #expect(sockaddr.map { String(format: "%02x", $0) }.joined() == "0c28000079e6000002000000")

    let utf8Sample = "你好 Claude Desktop 🚀\nline 2"
    let reply = MacOSVMClipboardWire.HostReply(
      t: "set",
      b: Data(utf8Sample.utf8).base64EncodedString()
    )
    let frame = try MacOSVMClipboardWire.encodeFrame(reply)
    let header = frame.prefix(8)
    let bodyLen = try #require(MacOSVMClipboardWire.decodeLengthHeader(header))
    #expect(bodyLen == frame.count - 8)
    let decoded = try JSONDecoder().decode(
      MacOSVMClipboardWire.HostReply.self,
      from: frame.dropFirst(8)
    )
    #expect(decoded == reply)
    let decodedB64 = try #require(decoded.b)
    let decodedData = try #require(Data(base64Encoded: decodedB64))
    let roundTrippedText = String(data: decodedData, encoding: .utf8)
    #expect(roundTrippedText == utf8Sample)

    // The one-line LaunchAgent installer MUST be 100% typable via HID keystrokes with 0 skipped chars.
    let oneLiner = MacOSVMClipboardWire.guestInstallOneLiner()
    #expect(oneLiner.contains("sb.lao.agentc.clipboard"))
    #if os(macOS)
      let (strokes, skipped) = MacOSVMKeystrokeMapper.plan(for: oneLiner)
      #expect(skipped == 0)
      #expect(strokes.count == oneLiner.count)
    #endif

    // Read-only mounted guest tools directory produces native `.app` bundle + cleans up legacy files.
    let toolsRoot = try Self.makeTempDir()
    defer { try? FileManager.default.removeItem(at: toolsRoot) }
    try Data("old".utf8).write(to: toolsRoot.appendingPathComponent("install-clipboard.command"))
    try MacOSVMClipboardWire.materializeGuestTools(in: toolsRoot)
    #expect(!FileManager.default.fileExists(atPath: toolsRoot.appendingPathComponent("install-clipboard.command").path))
    let appURL = toolsRoot.appendingPathComponent(MacOSVMClipboardWire.guestInstallerAppName)
    #expect(FileManager.default.fileExists(atPath: appURL.appendingPathComponent("Contents/Info.plist").path))
    #expect(FileManager.default.fileExists(atPath: appURL.appendingPathComponent("Contents/Resources/clipboard.js").path))
    #expect(FileManager.default.isExecutableFile(atPath: appURL.appendingPathComponent("Contents/MacOS/run").path))
    #if os(macOS)
      let shortPlan = MacOSVMKeystrokeMapper.plan(for: MacOSVMClipboardWire.guestToolsInstallCommand)
      #expect(shortPlan.skippedCount == 0)
    #endif

    // Template cloning copies disk via CoW, mints a distinct ECID, and blocks cloning a running VM.
    let storeRoot = try Self.makeTempDir()
    defer { try? FileManager.default.removeItem(at: storeRoot) }
    let vmStore = MacOSVMStore(baseDirectory: storeRoot)
    try Self.seedFakeGoldenImage(in: vmStore)
    _ = try vmStore.createProfileVM(name: "tmpl-a", cpus: 4, memoryGiB: 8)
    try Data("CUSTOM-CLAUDE-DESKTOP-INSTALLED".utf8).write(to: vmStore.profileDiskURL(for: "tmpl-a"))
    try Data([1, 2]).write(to: vmStore.profileSavedStateURL(for: "tmpl-a"))

    try vmStore.acquireRuntimeLock(for: "tmpl-a", pid: getpid())
    #expect(throws: MacOSVMStoreError.sourceProfileRunning("tmpl-a")) {
      try vmStore.cloneProfileVM(from: "tmpl-a", to: "tmpl-b")
    }
    vmStore.releaseRuntimeLock(for: "tmpl-a", pid: getpid())

    let cloned = try vmStore.cloneProfileVM(from: "tmpl-a", to: "tmpl-b")
    #expect(cloned.profileName == "tmpl-b")
    #expect(cloned.hasSavedState == false)
    #expect(try Data(contentsOf: vmStore.profileDiskURL(for: "tmpl-b")) == Data("CUSTOM-CLAUDE-DESKTOP-INSTALLED".utf8))
    #expect(vmStore.machineIdentifierPrefix(for: "tmpl-a") != vmStore.machineIdentifierPrefix(for: "tmpl-b"))

    #if os(macOS) && arch(arm64) && canImport(AppKit) && canImport(Virtualization)
      // Verify readExact / writeAll handle O_NONBLOCK descriptors (like VZVirtioSocketConnection)
      // without failing spuriously on EAGAIN.
      var fds: [Int32] = [-1, -1]
      #expect(Darwin.socketpair(AF_UNIX, SOCK_STREAM, 0, &fds) == 0)
      defer {
        if fds[0] >= 0 { _ = Darwin.close(fds[0]) }
        if fds[1] >= 0 { _ = Darwin.close(fds[1]) }
      }
      let curFlags = fcntl(fds[0], F_GETFL, 0)
      _ = fcntl(fds[0], F_SETFL, curFlags | O_NONBLOCK)
      let payload = Data("你好-O_NONBLOCK-OK".utf8)
      let writerFD = fds[1]
      DispatchQueue.global().asyncAfter(deadline: .now() + .milliseconds(40)) {
        _ = MacOSVMClipboardBridge.writeAll(fd: writerFD, data: payload)
      }
      let received = MacOSVMClipboardBridge.readExact(fd: fds[0], count: payload.count)
      #expect(received == payload)
    #endif
  }
}
