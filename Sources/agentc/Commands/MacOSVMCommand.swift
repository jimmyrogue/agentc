import ArgumentParser
import Foundation

#if canImport(Darwin)
  import Darwin
#elseif canImport(Glibc)
  import Glibc
#elseif canImport(Musl)
  import Musl
#endif

struct MacOSVMCommand: AsyncParsableCommand, LoggedCommand {
  @OptionGroup var logging: LoggingOptions

  static let configuration = CommandConfiguration(
    commandName: "macos-vm",
    abstract: "Manage native Apple Silicon macOS Micro-VMs (Tier 4 isolation)",
    discussion: """
      Provisions and runs full macOS virtual machines on Apple Silicon using \
      Virtualization.framework, APFS copy-on-write per-profile disk clones, \
      unique synthetic ECIDs (VZMacMachineIdentifier), zero-NAT SOCKS5 egress \
      with stateless DHCPv4, and macOS 14+ instant suspend/resume snapshots.

      Examples:
        agentc macos-vm setup                       # download & install golden macOS base image
        agentc macos-vm setup --ipsw ~/macOS.ipsw   # install golden image from local IPSW
        agentc macos-vm clone work-us               # instant APFS CoW clone with unique ECID
        agentc macos-vm list                        # list cloned macOS VM profiles
        agentc macos-vm start work-us               # boot or ~1-2s resume in native Metal window
        agentc macos-vm suspend work-us             # snapshot-suspend running VM to free slot
        agentc macos-vm delete work-us              # remove cloned profile VM
      """,
    subcommands: [
      Setup.self,
      Clone.self,
      List.self,
      Start.self,
      Suspend.self,
      Delete.self,
    ],
    defaultSubcommand: List.self
  )

  static func resolveStore(explicit: String?) -> MacOSVMStore {
    if let explicit, !explicit.isEmpty {
      return MacOSVMStore(baseDirectory: URL(fileURLWithPath: explicit, isDirectory: true))
    }
    return MacOSVMStore()
  }

  static func printUnsupportedPlatformMessage() {
    let message =
      "agentc macos-vm requires an Apple Silicon Mac (macOS 15+ on arm64 with Virtualization.framework).\n"
    try? FileHandle.standardError.write(contentsOf: Data(message.utf8))
  }
}

// MARK: - setup

extension MacOSVMCommand {
  struct Setup: AsyncParsableCommand, LoggedCommand {
    @OptionGroup var logging: LoggingOptions

    static let configuration = CommandConfiguration(
      commandName: "setup",
      abstract: "Install the golden macOS base image used for instant APFS CoW profile clones"
    )

    @Option(name: .long, help: "Optional path to a local macOS .ipsw restore image.")
    var ipsw: String?

    @Option(name: .customLong("disk-gb"), help: "Sparse APFS disk size in GiB (default: 64).")
    var diskGB: Int = 64

    @Option(name: .customLong("store-dir"), help: "Custom macOS VM storage directory.")
    var storeDir: String?

    mutating func run() async throws {
      #if os(macOS) && arch(arm64) && canImport(Virtualization)
        let store = MacOSVMCommand.resolveStore(explicit: storeDir)
        let metadata = try await MacOSVMRuntime.installGoldenImage(
          store: store,
          ipswPath: ipsw,
          diskSizeGiB: diskGB
        ) { fraction, status in
          let pct = Int((fraction * 100).rounded())
          print("[\(pct)%] \(status)")
          fflush(nil)
        }
        print(
          "Golden macOS \(metadata.macOSVersion) (\(metadata.buildVersion)) installed at \(store.goldenDirectory.path)."
        )
      #else
        MacOSVMCommand.printUnsupportedPlatformMessage()
        throw ExitCode(1)
      #endif
    }
  }
}

// MARK: - clone

extension MacOSVMCommand {
  struct Clone: AsyncParsableCommand, LoggedCommand {
    @OptionGroup var logging: LoggingOptions

    static let configuration = CommandConfiguration(
      commandName: "clone",
      abstract: "Clone the golden macOS image into an isolated per-profile VM via APFS CoW"
    )

    @Argument(help: "Profile name for the cloned macOS VM.")
    var profile: String

    @Option(
      name: .long,
      help: "Optional existing macOS VM profile to clone from instead of the clean golden image."
    )
    var from: String?

    @Option(name: .long, help: "Virtual CPU count (default: 4).")
    var cpus: Int = 4

    @Option(name: .customLong("memory-gb"), help: "Virtual memory size in GiB (default: 8).")
    var memoryGB: Int = 8

    @Option(name: .customLong("display-width"), help: "Virtual display width in pixels (default: 1920).")
    var displayWidth: Int = 1920

    @Option(name: .customLong("display-height"), help: "Virtual display height in pixels (default: 1200).")
    var displayHeight: Int = 1200

    @Option(name: .customLong("store-dir"), help: "Custom macOS VM storage directory.")
    var storeDir: String?

    mutating func run() async throws {
      #if os(macOS) && arch(arm64) && canImport(Virtualization)
        let store = MacOSVMCommand.resolveStore(explicit: storeDir)
        let config: MacOSVMProfileConfig
        if let source = from?.trimmingCharacters(in: .whitespacesAndNewlines), !source.isEmpty {
          config = try store.cloneProfileVM(
            from: source,
            to: profile,
            cpus: cpus,
            memoryGiB: memoryGB,
            displayWidth: displayWidth,
            displayHeight: displayHeight
          )
        } else {
          config = try store.createProfileVM(
            name: profile,
            cpus: cpus,
            memoryGiB: memoryGB,
            displayWidth: displayWidth,
            displayHeight: displayHeight
          )
        }
        let ecid = store.machineIdentifierPrefix(for: config.profileName)
        let sourceLabel = from.map { " from '\($0)'" } ?? ""
        print(
          "Cloned macOS VM profile '\(config.profileName)'\(sourceLabel) (\(config.cpus) CPU, \(config.memoryGiB) GiB RAM, ECID \(ecid))."
        )
      #else
        MacOSVMCommand.printUnsupportedPlatformMessage()
        throw ExitCode(1)
      #endif
    }
  }
}

// MARK: - list

extension MacOSVMCommand {
  struct List: AsyncParsableCommand, LoggedCommand {
    @OptionGroup var logging: LoggingOptions

    static let configuration = CommandConfiguration(
      commandName: "list",
      abstract: "List golden image status and cloned macOS VM profiles"
    )

    @Option(name: .customLong("store-dir"), help: "Custom macOS VM storage directory.")
    var storeDir: String?

    mutating func run() async throws {
      let store = MacOSVMCommand.resolveStore(explicit: storeDir)
      if let golden = store.inspectGoldenImage() {
        let ver = golden.metadata.map { "\($0.macOSVersion) (\($0.buildVersion))" } ?? "installed"
        print("Golden image: \(ver) at \(golden.directory.path)")
      } else {
        print("Golden image: not installed (run 'agentc macos-vm setup')")
      }

      let active = Dictionary(
        uniqueKeysWithValues: store.activeRunningProfiles().map { ($0.profile, $0.pid) })
      let profiles = try store.listProfileVMs()
      if profiles.isEmpty {
        print("No macOS VM profiles found in \(store.profilesDirectory.path).")
        return
      }
      print("")
      for vm in profiles {
        let ecid = store.machineIdentifierPrefix(for: vm.profileName)
        let status: String
        if let pid = active[vm.profileName] {
          status = "running (pid \(pid))"
        } else if vm.hasSavedState {
          status = "suspended (snapshot ready)"
        } else {
          status = "stopped"
        }
        print(
          "  \(vm.profileName)  [\(status)]  \(vm.cpus) CPU / \(vm.memoryGiB) GiB  ECID \(ecid)"
        )
      }
    }
  }
}

// MARK: - start

extension MacOSVMCommand {
  struct Start: AsyncParsableCommand, LoggedCommand {
    @OptionGroup var logging: LoggingOptions

    static let configuration = CommandConfiguration(
      commandName: "start",
      abstract: "Boot (or ~1-2s resume) a cloned macOS VM profile in a native Metal window"
    )

    @Argument(help: "Profile name of the cloned macOS VM to start.")
    var profile: String

    @Option(
      name: .shortAndLong,
      help: "Host workspace directory to auto-mount in Finder (/Volumes/My Shared Files/<name>). Repeat for multiple."
    )
    var workspace: [String] = []

    @Flag(
      name: .customLong("no-workspace"),
      help: "Start with zero shared host directories (overrides saved profile mounts)."
    )
    var noWorkspace: Bool = false

    @Option(name: .customLong("socks5-proxy"), help: "Explicit socks5://HOST:PORT proxy override.")
    var socks5Proxy: String?

    @Option(name: .customLong("socks5-dns"), help: "Upstream DNS over TCP through SOCKS5 as IPv4:PORT.")
    var socks5Dns: String?

    @Flag(name: .customLong("no-resume"), help: "Ignore any saved snapshot and perform a cold boot.")
    var noResume: Bool = false

    @Option(name: .customLong("store-dir"), help: "Custom macOS VM storage directory.")
    var storeDir: String?

    private func resolveSharedDirectoriesOverride() -> [URL]? {
      if noWorkspace {
        return []
      }
      let cleaned = workspace
        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        .filter { !$0.isEmpty }
      guard !cleaned.isEmpty else { return nil }
      return cleaned.map { URL(fileURLWithPath: $0, isDirectory: true).standardizedFileURL }
    }

    #if os(macOS) && arch(arm64) && canImport(AppKit) && canImport(SwiftUI) && canImport(Virtualization)
      /// Must execute on the raw OS main thread (Thread 0) before `dispatchMain()` because
      /// AppKit (`NSApplication` / `NSMenu` / `VZVirtualMachineView`) asserts `pthread_main_np() != 0`.
      func runOnMainThread() throws {
        let store = MacOSVMCommand.resolveStore(explicit: storeDir)
        let options = MacOSVMLaunchOptions(
          profileName: profile,
          sharedDirectories: resolveSharedDirectoriesOverride(),
          socks5ProxyURL: socks5Proxy,
          socks5DNS: socks5Dns,
          allowResume: !noResume,
          store: store
        )
        try MainActor.assumeIsolated {
          try MacOSVMWindow.runStandaloneOnMainThread(options: options)
        }
      }
    #endif

    mutating func run() async throws {
      #if os(macOS) && arch(arm64) && canImport(AppKit) && canImport(SwiftUI) && canImport(Virtualization)
        let store = MacOSVMCommand.resolveStore(explicit: storeDir)
        let options = MacOSVMLaunchOptions(
          profileName: profile,
          sharedDirectories: resolveSharedDirectoriesOverride(),
          socks5ProxyURL: socks5Proxy,
          socks5DNS: socks5Dns,
          allowResume: !noResume,
          store: store
        )
        let session = try await MacOSVMRuntime.prepareSession(options)
        let allowResume = !noResume
        await MainActor.run {
          MacOSVMWindow.runStandalone(session: session, allowResume: allowResume)
        }
      #else
        MacOSVMCommand.printUnsupportedPlatformMessage()
        throw ExitCode(1)
      #endif
    }
  }
}

// MARK: - suspend

extension MacOSVMCommand {
  struct Suspend: AsyncParsableCommand, LoggedCommand {
    @OptionGroup var logging: LoggingOptions

    static let configuration = CommandConfiguration(
      commandName: "suspend",
      abstract: "Snapshot-suspend a running macOS VM profile to disk to free RAM and a 2-VM slot"
    )

    @Argument(help: "Profile name of the running macOS VM to suspend.")
    var profile: String

    @Option(name: .customLong("store-dir"), help: "Custom macOS VM storage directory.")
    var storeDir: String?

    mutating func run() async throws {
      #if os(macOS) && arch(arm64) && canImport(Virtualization)
        let store = MacOSVMCommand.resolveStore(explicit: storeDir)
        let config = try store.loadProfileConfig(name: profile)
        guard let pid = store.runningPID(for: config.profileName) else {
          if store.hasSavedState(name: config.profileName) {
            print("macOS VM profile '\(config.profileName)' is already suspended (snapshot saved).")
            return
          }
          print(
            "macOS VM profile '\(config.profileName)' is not currently running. Use the 'Suspend & Save' toolbar button in an active VM window or start it first."
          )
          return
        }
        guard Darwin.kill(pid, SIGUSR1) == 0 else {
          let code = errno
          throw ValidationError(
            "Failed to signal running VM process \(pid): \(String(cString: strerror(code)))."
          )
        }
        print(
          "Requested snapshot-suspend for '\(config.profileName)' (pid \(pid)). Waiting for state.vzvmsave…"
        )
        let deadline = ContinuousClock.now + .seconds(30)
        while ContinuousClock.now < deadline {
          if store.runningPID(for: config.profileName) == nil {
            if store.hasSavedState(name: config.profileName) {
              print("Suspended '\(config.profileName)' — snapshot saved for instant resume.")
            } else {
              print("VM '\(config.profileName)' stopped.")
            }
            return
          }
          try await Task.sleep(for: .milliseconds(250))
        }
        print(
          "Snapshot save is still in progress for '\(config.profileName)' (pid \(pid)); check 'agentc macos-vm list' shortly."
        )
      #else
        MacOSVMCommand.printUnsupportedPlatformMessage()
        throw ExitCode(1)
      #endif
    }
  }
}

// MARK: - delete

extension MacOSVMCommand {
  struct Delete: AsyncParsableCommand, LoggedCommand {
    @OptionGroup var logging: LoggingOptions

    static let configuration = CommandConfiguration(
      commandName: "delete",
      abstract: "Delete a cloned macOS VM profile and its disk/snapshot data",
      aliases: ["rm"]
    )

    @Argument(help: "Profile name of the cloned macOS VM to delete.")
    var profile: String

    @Flag(name: .shortAndLong, help: "Do not error if the profile VM does not exist.")
    var force: Bool = false

    @Option(name: .customLong("store-dir"), help: "Custom macOS VM storage directory.")
    var storeDir: String?

    mutating func run() async throws {
      let store = MacOSVMCommand.resolveStore(explicit: storeDir)
      if let pid = store.runningPID(for: profile) {
        throw ValidationError(
          "Cannot delete macOS VM profile '\(profile)' while it is running (pid \(pid)). Suspend or stop it first."
        )
      }
      do {
        try store.deleteProfileVM(name: profile)
        print("Deleted macOS VM profile '\(profile)'.")
      } catch MacOSVMStoreError.profileNotFound {
        if force { return }
        throw ValidationError("macOS VM profile '\(profile)' does not exist.")
      }
    }
  }
}
