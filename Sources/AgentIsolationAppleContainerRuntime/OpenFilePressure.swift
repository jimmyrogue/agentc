#if canImport(Containerization)
  import Containerization
  import Darwin
  import Foundation

  /// Keeps running VMs from using up the Mac's open files.
  ///
  /// For a shared folder, the Mac side of the VM holds a file open for every file the guest
  /// kernel remembers, and the guest forgets files only when it runs low on memory. A few
  /// sessions on large projects can reach the system-wide limit, and then other apps and
  /// simulators fail to open files. When the Mac runs low, the guest is told to forget files
  /// it is not using.
  enum OpenFilePressure {
    static let checkInterval: Duration = .seconds(10)
    /// Leaves the guest's cache useful when files in active use keep the count high.
    static let retryInterval: Duration = .seconds(60)

    /// Whether more than half of the system-wide open file limit is used.
    static func isHigh(open: Int32, limit: Int32) -> Bool {
      limit > 0 && open > limit / 2
    }

    static func isHigh() -> Bool {
      guard let open = systemValue("kern.num_files"), let limit = systemValue("kern.maxfiles")
      else { return false }
      return isHigh(open: open, limit: limit)
    }

    private static func systemValue(_ name: String) -> Int32? {
      var value: Int32 = 0
      var size = MemoryLayout<Int32>.size
      return sysctlbyname(name, &value, &size, nil, 0) == 0 ? value : nil
    }

    /// Runs until cancelled.
    static func relieve(_ container: LinuxContainer) async {
      while !Task.isCancelled {
        try? await Task.sleep(for: checkInterval)
        guard !Task.isCancelled, isHigh() else { continue }
        // "2" drops unused file entries. Entries with cached contents can survive that, so
        // "3" also drops the contents, but only if the first was not enough.
        try? await dropCaches("2", in: container)
        try? await Task.sleep(for: .seconds(3))
        if !Task.isCancelled, isHigh() { try? await dropCaches("3", in: container) }
        try? await Task.sleep(for: retryInterval)
      }
    }

    /// Goes through the VM's init, because the setting is read-only inside the container.
    private static func dropCaches(_ level: String, in container: LinuxContainer) async throws {
      try await container.withVirtualMachineInstance { vm in
        guard let agent = try await vm.dialAgent() as? Vminitd else { return }
        do {
          try await agent.sysctl(settings: ["vm.drop_caches": level])
          try await agent.close()
        } catch {
          try? await agent.close()
          throw error
        }
      }
    }
  }
#endif
