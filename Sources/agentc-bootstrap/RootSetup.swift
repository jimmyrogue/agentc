#if canImport(FoundationEssentials) && canImport(Musl)
  import FoundationEssentials
  import Musl

  /// The privileged half of the bootstrap: everything that has to happen before
  /// the process drops to the agent user.
  ///
  /// Split into three separable pieces — account creation, small directory
  /// initialization, and profile ownership — because only the last of them is
  /// expensive, and only the last of them has to negotiate with the host.
  /// ``ProfileOwnership`` handles that separately.
  enum RootSetup {
    /// Create the agent account and the directories the container needs.
    ///
    /// Deliberately does *not* touch the profile home: ownership is settled
    /// afterwards, once the host has said what it expects.
    static func perform() throws {
      try Diagnostics.span("bootstrap.agent_user") { try createAgentUser() }
      Diagnostics.span("bootstrap.sudo") { configureSudo() }
      Diagnostics.span("bootstrap.hostname") { configureHostname() }
      Diagnostics.span("bootstrap.timezone") { configureTimezone() }
      Diagnostics.span("bootstrap.locale") { configureLocale() }
      Diagnostics.span("bootstrap.git") { configureGitSafeDirectory() }
      Diagnostics.span("bootstrap.directories") { createDirectories() }
    }

    private static func createAgentUser() throws {
      // Skip if agent user already exists.
      guard getpwnam("agent") == nil else { return }

      let shell = access("/bin/bash", X_OK) == 0 ? "/bin/bash" : "/bin/sh"

      if Helpers.commandExists("useradd") {
        // Debian/Ubuntu: -d sets home without creating it (no -m).
        try Helpers.run(
          command: "useradd",
          arguments: ["-d", "/home/agent", "-s", shell, "agent"],
          output: .stderr)
      } else if Helpers.commandExists("adduser") {
        // Alpine/BusyBox: -H prevents creating the home directory.
        try Helpers.run(
          command: "adduser",
          arguments: [
            "-D", "-h", "/home/agent", "-s", shell, "-H", "agent",
          ],
          output: .stderr)
      } else {
        throw BootstrapError.setupFailed(
          "No useradd or adduser command found")
      }
    }

    private static func configureSudo() {
      Helpers.mkdirp("/etc/sudoers.d")
      let url = URL(fileURLWithPath: "/etc/sudoers.d/agent")
      try? Data("agent ALL=(ALL) NOPASSWD:ALL\n".utf8).write(to: url)
      chmod("/etc/sudoers.d/agent", 0o440)
    }

    private static func configureHostname() {
      var buf = [UInt8](repeating: 0, count: 256)
      guard gethostname(&buf, buf.count) == 0 else { return }
      let end = buf.firstIndex(of: 0) ?? buf.endIndex
      let name = String(decoding: buf[..<end], as: UTF8.self)
      guard !name.isEmpty else { return }
      try? Data("\(name)\n".utf8).write(to: URL(fileURLWithPath: "/etc/hostname"))
      chmod("/etc/hostname", 0o644)
    }

    private static func configureTimezone() {
      guard let tz = Helpers.envVar("TZ"), !tz.isEmpty,
        !tz.hasPrefix("/"), !tz.contains("..")
      else { return }
      let zoneInfoPath = "/usr/share/zoneinfo/\(tz)"
      guard access(zoneInfoPath, R_OK) == 0 else { return }
      _ = unlink("/etc/localtime")
      _ = symlink(zoneInfoPath, "/etc/localtime")
      try? Data("\(tz)\n".utf8).write(to: URL(fileURLWithPath: "/etc/timezone"))
      chmod("/etc/timezone", 0o644)
    }

    private static func configureLocale() {
      guard let lang = Helpers.envVar("LANG"), !lang.isEmpty else { return }
      Helpers.mkdirp("/etc/default")
      try? Data("LANG=\(lang)\n".utf8).write(to: URL(fileURLWithPath: "/etc/default/locale"))
      chmod("/etc/default/locale", 0o644)
    }

    private static func configureGitSafeDirectory() {
      let path = "/etc/gitconfig"
      let url = URL(fileURLWithPath: path)
      let existing =
        (try? Data(contentsOf: url)).map { String(decoding: $0, as: UTF8.self) } ?? ""
      guard !existing.contains("directory = *") else { return }
      let updated: String
      if existing.isEmpty {
        updated = "[safe]\n\tdirectory = *\n"
      } else if existing.hasSuffix("\n") {
        updated = existing + "\n[safe]\n\tdirectory = *\n"
      } else {
        updated = existing + "\n\n[safe]\n\tdirectory = *\n"
      }
      try? Data(updated.utf8).write(to: url)
      chmod(path, 0o644)
    }

    /// Create the small, fixed set of container-owned directories.
    ///
    /// These are container paths, not profile contents, so they are cheap and
    /// unconditional. `/home/agent` is left to ``ProfileOwnership``.
    private static func createDirectories() {
      Helpers.mkdirp("/workspace")
      Helpers.mkdirp("/agent-isolation")

      guard let identity = ProfileOwnership.resolveAgentIdentity() else { return }
      chown("/workspace", identity.uid, identity.gid)
    }
  }
#endif
