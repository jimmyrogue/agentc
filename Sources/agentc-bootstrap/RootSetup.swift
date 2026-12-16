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
      Diagnostics.span("bootstrap.machine_id") { configureMachineID() }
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

    private static func configureMachineID() {
      // Prefer the persistent per-Profile 32-hex machine-id supplied by the host
      // (scrubbed from env before agent exec) so the same Profile presents a
      // stable workstation identity across sessions; fall back to random.
      let hex: String
      if let envId = Helpers.envVar("AGENTC_MACHINE_ID"),
        envId.count == 32,
        envId.unicodeScalars.allSatisfy({
          ($0.value >= 0x30 && $0.value <= 0x39) || ($0.value >= 0x61 && $0.value <= 0x66)
        })
      {
        hex = envId
      } else {
        let chars: [UInt8] = Array("0123456789abcdef".utf8)
        hex = (0..<16).map { _ in
          let b = UInt8.random(in: 0...255)
          return String(decoding: [chars[Int(b >> 4)], chars[Int(b & 0x0F)]], as: UTF8.self)
        }.joined()
      }
      let payload = Data("\(hex)\n".utf8)
      let machineIdURL = URL(fileURLWithPath: "/etc/machine-id")
      if (try? Data(contentsOf: machineIdURL)) != payload {
        try? payload.write(to: machineIdURL)
        chmod("/etc/machine-id", 0o444)
      }
      if access("/var/lib/dbus", F_OK) == 0 {
        let dbusURL = URL(fileURLWithPath: "/var/lib/dbus/machine-id")
        if (try? Data(contentsOf: dbusURL)) != payload {
          try? payload.write(to: dbusURL)
          chmod("/var/lib/dbus/machine-id", 0o444)
        }
      }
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
      // If locale-gen is installed and the requested locale is non-default, try generating it
      // quietly; if unavailable and not C.UTF-8/en_US.UTF-8, keep /etc/default/locale consistent.
      if lang != "C.UTF-8", lang != "en_US.UTF-8", Helpers.commandExists("locale-gen") {
        let localeGenPath = "/etc/locale.gen"
        if access(localeGenPath, W_OK) == 0 {
          let localeGenURL = URL(fileURLWithPath: localeGenPath)
          let content = (try? Data(contentsOf: localeGenURL)).map { String(decoding: $0, as: UTF8.self) } ?? ""
          let entry = "\(lang) UTF-8"
          let hasEntry = content.split(separator: "\n").contains { line in
            var s = line
            while s.first?.isWhitespace == true { s = s.dropFirst() }
            while s.last?.isWhitespace == true { s = s.dropLast() }
            return s == entry
          }
          if !hasEntry {
            let updated = content.hasSuffix("\n") || content.isEmpty ? "\(content)\(entry)\n" : "\(content)\n\(entry)\n"
            try? Data(updated.utf8).write(to: localeGenURL)
          }
        }
        _ = try? Helpers.run(command: "locale-gen", arguments: [lang], output: .discarded)
      }
      Helpers.mkdirp("/etc/default")
      try? Data("LANG=\(lang)\n".utf8).write(to: URL(fileURLWithPath: "/etc/default/locale"))
      chmod("/etc/default/locale", 0o644)
    }

    private static func configureGitSafeDirectory() {
      let path = "/etc/gitconfig"
      let url = URL(fileURLWithPath: path)
      var content =
        (try? Data(contentsOf: url)).map { String(decoding: $0, as: UTF8.self) } ?? ""
      var modified = false

      if !content.contains("directory = *") {
        appendGitConfigSection(&content, "[safe]\n\tdirectory = *\n")
        modified = true
      }
      if !content.contains("useRelativePaths") {
        appendGitConfigSection(&content, "[worktree]\n\tuseRelativePaths = true\n")
        modified = true
      }
      if !content.contains("worktreePruneExpire") {
        appendGitConfigSection(&content, "[gc]\n\tworktreePruneExpire = never\n")
        modified = true
      }

      guard modified else { return }
      try? Data(content.utf8).write(to: url)
      chmod(path, 0o644)
    }

    private static func appendGitConfigSection(_ content: inout String, _ section: String) {
      if content.isEmpty {
        content = section
      } else if content.hasSuffix("\n") {
        content += "\n" + section
      } else {
        content += "\n\n" + section
      }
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
