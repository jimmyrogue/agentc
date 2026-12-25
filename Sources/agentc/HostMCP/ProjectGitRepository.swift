import Foundation

#if canImport(Darwin)
  import Darwin
#elseif canImport(Glibc)
  import Glibc
#elseif canImport(Musl)
  import Musl
#endif

/// Runs Git on a project whose `.git` directory the agent can write to.
///
/// Git trusts a repository's own settings: hooks, filters, `core.fsmonitor`, `core.sshCommand`
/// and many others name programs it starts, and files such as `FETCH_HEAD` are written through
/// symlinks. So Git is never pointed at the project's Git directory. It gets a private one with:
/// - an allowlisted copy of the project's settings, and a full copy of the user's global ones,
/// - copies of the small state files (`HEAD`, `index`, `packed-refs`, ...),
/// - links to the project's `objects` and `refs`.
///
/// `copyBack` then saves changed state files to the project without following symlinks. Because
/// Git only reads the copies, the agent cannot change a setting between the check and the run.
final class ProjectGitRepository {
  typealias Setting = (key: String, value: String?)

  /// Settings that are plain data. Everything else in the project's config is dropped.
  private static let safeSettings: [String: Set<String>] = [
    "core": [
      "repositoryformatversion", "filemode", "ignorecase", "precomposeunicode", "symlinks",
      "autocrlf", "eol", "safecrlf", "quotepath", "longpaths", "sparsecheckout",
      "sparsecheckoutcone", "trustctime", "checkstat", "bigfilethreshold",
    ],
    "extensions": [
      "objectformat", "compatobjectformat", "partialclone", "preciousobjects",
      "relativeworktrees", "noop",
    ],
    "user": ["name", "email", "signingkey"],
    "author": ["name", "email"],
    "committer": ["name", "email"],
    "commit": ["gpgsign", "cleanup"],
    "gpg": ["format"],
    "pull": ["rebase", "ff"],
    "push": ["default", "autosetupremote", "followtags"],
    "fetch": ["prune", "prunetags"],
    "http": ["postbuffer", "version"],
    "lfs": ["repositoryformatversion"],
  ]

  /// Same, for sections with a subsection such as `[remote "origin"]`.
  private static let safeNamedSettings: [String: Set<String>] = [
    "remote": [
      "url", "pushurl", "fetch", "push", "tagopt", "prune", "prunetags", "mirror", "promisor",
      "partialclonefilter", "gh-resolved",
    ],
    "branch": ["remote", "merge", "rebase", "pushremote", "gh-merge-base"],
    "credential": ["username", "usehttppath"],
  ]

  /// `git lfs install --local` writes these exact values, which only run Git LFS itself.
  private static let safeExactSettings: [String: String] = [
    "filter.lfs.clean": "git-lfs clean -- %f",
    "filter.lfs.smudge": "git-lfs smudge -- %f",
    "filter.lfs.process": "git-lfs filter-process",
    "filter.lfs.required": "true",
  ]

  /// Dropped settings worth naming when Git fails, because the project may depend on them.
  private static let notableSettingNames: Set<String> = [
    "sshcommand", "gitproxy", "askpass", "helper", "insteadof", "pushinsteadof", "proxy",
    "extraheader", "path", "program", "uploadpack", "receivepack", "driver", "clean", "smudge",
    "process", "sslcert", "sslkey", "sslcainfo",
  ]

  /// Always applied on top of the project's and the user's settings.
  /// - Housekeeping is off because this Git directory has no reflogs, so it could delete
  ///   commits the project can still reach.
  /// - Submodules have their own agent-writable settings, so Git must not enter them.
  /// - Local paths are not valid remotes: they would expose other repositories on disk.
  private static let fixedSettings: [Setting] = [
    ("core.bare", "false"),
    ("core.fsmonitor", "false"),
    ("core.commitgraph", "false"),
    ("core.logallrefupdates", "false"),
    ("gc.auto", "0"),
    ("maintenance.auto", "false"),
    ("fetch.writecommitgraph", "false"),
    ("submodule.recurse", "false"),
    ("fetch.recursesubmodules", "false"),
    ("push.recursesubmodules", "no"),
    ("rebase.autostash", "false"),
    ("merge.autostash", "false"),
    ("protocol.file.allow", "never"),
    ("protocol.ext.allow", "never"),
  ]

  private static let worktreeStateFiles = [
    "HEAD", "ORIG_HEAD", "FETCH_HEAD", "MERGE_HEAD", "MERGE_MODE", "MERGE_MSG", "SQUASH_MSG",
    "CHERRY_PICK_HEAD", "REVERT_HEAD",
  ]
  private static let sharedStateFiles = ["packed-refs", "shallow"]

  private let context: HostMCPToolContext
  private let git: String
  private let workingDirectory: String
  private let topLevel: String
  /// Per-worktree Git directory. Same as `commonDirectory` except in linked worktrees.
  private let gitDirectory: GitDirectory
  private let commonDirectory: GitDirectory
  private let privatePath: String

  private var originals: [String: Data] = [:]
  private var projectSettings: [Setting] = []
  private var customHooksPath: String?
  private var hasLFS = false
  private var submodulePaths: [String] = []
  private var preparedIndex: Data?
  private(set) var ignoredSettings: [String] = []

  /// Opens the repository containing `directory`, or returns nil when there is none.
  /// The private Git directory is deleted when `body` returns.
  static func with<T>(
    _ context: HostMCPToolContext,
    git: String,
    directory: String? = nil,
    _ body: (ProjectGitRepository?) throws -> T
  ) throws -> T {
    let directory = directory ?? context.workspacePath
    guard let location = try Location.find(from: directory, workspace: context.workspacePath)
    else {
      return try body(nil)
    }
    let repository = try ProjectGitRepository(
      context: context, git: git, workingDirectory: directory, location: location)
    defer { try? FileManager.default.removeItem(atPath: repository.privatePath) }
    try repository.prepare(location)
    return try body(repository)
  }

  private init(
    context: HostMCPToolContext, git: String, workingDirectory: String, location: Location
  ) throws {
    self.context = context
    self.git = git
    self.workingDirectory = workingDirectory
    topLevel = location.topLevel
    gitDirectory = try GitDirectory(path: location.gitDirectory)
    commonDirectory = try GitDirectory(path: location.commonDirectory)

    let url = FileManager.default.temporaryDirectory
      .appendingPathComponent("git-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(
      at: url, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    privatePath = resolvedPath(url.path) ?? url.path
  }

  // MARK: - Running

  var environment: [String: String] {
    [
      "GIT_DIR": privatePath,
      "GIT_CONFIG_GLOBAL": "\(privatePath)/user-config",
      "GIT_TERMINAL_PROMPT": "0",
      // The agent could use these to show other commits than the ones being pushed.
      "GIT_NO_REPLACE_OBJECTS": "1",
      "GCM_INTERACTIVE": "never",
    ]
  }

  /// Runs Git, or another tool that starts Git itself, against the private Git directory.
  /// Only the command the agent asked for stops when the call is cancelled. The steps around it
  /// always finish, so the project isn't left half updated.
  func run(
    executable: String? = nil, _ arguments: [String], timeoutSeconds: TimeInterval,
    maxOutputBytes: Int = 512 * 1024, stopsWhenCancelled: Bool = false
  ) throws -> HostProcessOutput {
    let output = try context.runHostProcess(
      executable: executable ?? git, arguments: arguments, cwd: workingDirectory,
      timeoutSeconds: timeoutSeconds, maxOutputBytes: maxOutputBytes,
      extraEnvironment: environment, stopsWhenCancelled: stopsWhenCancelled)
    return HostProcessOutput(
      exitCode: output.exitCode,
      stdout: hidingPrivatePath(output.stdout),
      stderr: hidingPrivatePath(output.stderr),
      timedOut: output.timedOut,
      truncated: output.truncated)
  }

  /// Undoes a rebase that stopped on conflicts. Its state lives in the private directory, so
  /// the agent could not continue it. Returns whether there was one to undo.
  func undoUnfinishedRebase() throws -> Bool {
    guard
      ["rebase-merge", "rebase-apply"].contains(where: {
        FileManager.default.fileExists(atPath: "\(privatePath)/\($0)")
      })
    else { return false }
    // A Git process stopped by a timeout can leave its lock behind.
    try? FileManager.default.removeItem(atPath: "\(privatePath)/index.lock")
    let output = try run(["rebase", "--abort"], timeoutSeconds: 60)
    guard output.exitCode == 0 else {
      throw HostMCPToolError.executionFailed(
        "The rebase stopped and could not be undone. Check the working tree before continuing. "
          + output.combinedText)
    }
    return true
  }

  /// Saves what Git changed to the project. Refs and objects are already there.
  /// Pass `includingIndex` only for commands that update the working tree.
  func copyBack(includingIndex: Bool) throws {
    do {
      for name in Self.sharedStateFiles { try copyBack(name, to: commonDirectory) }
      for name in Self.worktreeStateFiles { try copyBack(name, to: gitDirectory) }
      if includingIndex, privateFile("index") != preparedIndex {
        try setSubmodulesSkipped(false)
        try copyBack("index", to: gitDirectory)
      }
      try copyBackSettings()
    } catch {
      throw HostMCPToolError.executionFailed(
        "Git finished, but its result could not be saved to the project: "
          + error.localizedDescription)
    }
  }

  /// Hooks among `names` that a normal Git command would have run. They never run here: even
  /// the user's own global hooks often call the project's.
  func skippedHooks(_ names: [String]) -> [String] {
    let directory: String
    if let customHooksPath {
      let expanded = (customHooksPath as NSString).expandingTildeInPath
      directory = expanded.hasPrefix("/") ? expanded : "\(topLevel)/\(expanded)"
    } else {
      directory = "\(commonDirectory.path)/hooks"
    }
    return names.filter { name in
      if name == "pre-push", hasLFS, customHooksPath == nil { return false }
      return FileManager.default.isExecutableFile(atPath: "\(directory)/\(name)")
    }
  }

  // MARK: - Preparing the private Git directory

  private func prepare(_ location: Location) throws {
    let settings = try readProjectSettings()
    if let pointer = location.requiredWorktreeSetting {
      // A submodule's Git directory outside the project must name this checkout as its own.
      guard
        let value = settings.last(where: { $0.key == "core.worktree" })?.value,
        resolvedPath(value, relativeTo: pointer) == topLevel
      else { throw Location.unrelated }
    }
    try copyUserSettings()
    try writeSettings(settings)

    for directory in ["objects", "refs"] {
      guard commonDirectory.containsDirectory(directory) else {
        throw HostMCPToolError.executionFailed(
          "The project's Git '\(directory)' folder is not usable.")
      }
      try rejectLinkedFolders(
        in: "\(commonDirectory.path)/\(directory)", recursive: directory == "refs")
      try link(directory)
    }
    if commonDirectory.containsDirectory("lfs") {
      hasLFS = true
      try link("lfs")
      try writeLFSPushHook()
    }

    for name in Self.sharedStateFiles { try copyIn(name, from: commonDirectory) }
    for name in Self.worktreeStateFiles + ["index"] { try copyIn(name, from: gitDirectory) }

    try FileManager.default.createDirectory(
      atPath: "\(privatePath)/info", withIntermediateDirectories: false)
    for name in ["info/exclude", "info/attributes"] {
      try writePrivate(name, commonDirectory.read(name))
    }
    try writePrivate("info/sparse-checkout", gitDirectory.read("info/sparse-checkout"))

    submodulePaths = try findSubmodules()
    try setSubmodulesSkipped(true)
    preparedIndex = privateFile("index")
  }

  private func readProjectSettings() throws -> [Setting] {
    let config = try commonDirectory.read("config")
    originals["config"] = config
    var settings = try parseSettings(config)
    if settings.contains(where: { $0.key == "extensions.worktreeconfig" && $0.value != "false" }) {
      settings += try parseSettings(gitDirectory.read("config.worktree"))
    }
    return settings
  }

  private func parseSettings(_ config: Data?) throws -> [Setting] {
    guard let config else { return [] }
    try writePrivate("project-config", config)
    return try listSettings(in: "project-config")
  }

  private func listSettings(in file: String) throws -> [Setting] {
    let output = try run(
      ["config", "--file", "\(privatePath)/\(file)", "--no-includes", "-z", "--list"],
      timeoutSeconds: 15, maxOutputBytes: 16 * 1024 * 1024)
    guard output.exitCode == 0, !output.truncated else {
      throw HostMCPToolError.executionFailed(
        "The project's Git settings could not be read. \(output.stderrText)")
    }
    return output.stdoutText.split(separator: "\0").map(Self.parse)
  }

  /// Parses one entry of `git config -z --list`: the key, then a newline and the value if any.
  private static func parse(_ entry: Substring) -> Setting {
    let parts = entry.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
    return (String(parts[0]), parts.count > 1 ? String(parts[1]) : nil)
  }

  /// The user may choose an identity or key per folder with `includeIf "gitdir:..."`. Git would
  /// compare that with the private folder, so the settings are resolved for the real one here.
  /// Listing settings only reads files.
  private func copyUserSettings() throws {
    let output = try context.runHostProcess(
      executable: git, arguments: ["config", "--includes", "--show-scope", "-z", "--list"],
      cwd: privatePath, timeoutSeconds: 15, maxOutputBytes: 16 * 1024 * 1024,
      extraEnvironment: ["GIT_DIR": gitDirectory.path], stopsWhenCancelled: false)
    guard output.exitCode == 0, !output.truncated else {
      throw HostMCPToolError.executionFailed(
        "The Git settings could not be read. \(output.stderrText)")
    }
    // Entries alternate between a scope and a setting.
    let fields = output.stdoutText.split(separator: "\0", omittingEmptySubsequences: false)
    var settings: [Setting] = []
    for index in stride(from: 0, to: fields.count - 1, by: 2) where fields[index] == "global" {
      let setting = Self.parse(fields[index + 1])
      if ["include", "includeif"].contains(Self.split(setting.key).section) { continue }
      if setting.key == "core.hookspath" { customHooksPath = setting.value }
      settings.append(setting)
    }
    try writePrivate("user-config", Data(settings.map(Self.configLine).joined().utf8))
  }

  private func writeSettings(_ settings: [Setting]) throws {
    for setting in settings {
      let (section, subsection, name) = Self.split(setting.key)
      if Self.isSafe(setting) {
        projectSettings.append(setting)
      } else if section == "extensions", name != "worktreeconfig" {
        // Extensions change the repository format, so ignoring one could corrupt it.
        throw HostMCPToolError.executionFailed(
          "This repository uses a Git format that is not supported here (\(setting.key)).")
      } else if setting.key == "core.hookspath" {
        customHooksPath = setting.value
      } else if Self.notableSettingNames.contains(name), subsection != "lfs",
        !ignoredSettings.contains(setting.key)
      {
        ignoredSettings.append(setting.key)
      }
    }
    let hooksPath = "\(privatePath)/hooks"
    try FileManager.default.createDirectory(
      atPath: hooksPath, withIntermediateDirectories: false)
    let all =
      projectSettings + Self.fixedSettings
      + [("core.worktree", topLevel), ("core.hookspath", hooksPath)]
    try writePrivate("config", Data(all.map(Self.configLine).joined().utf8))
  }

  static func isSafe(_ setting: Setting) -> Bool {
    if let expected = safeExactSettings[setting.key] { return setting.value == expected }
    let (section, subsection, name) = split(setting.key)
    let allowed = subsection == nil ? safeSettings : safeNamedSettings
    return allowed[section]?.contains(name) == true
  }

  /// Splits `remote.my.origin.url` into `remote`, `my.origin` and `url`.
  private static func split(_ key: String) -> (section: String, subsection: String?, name: String) {
    let parts = key.split(separator: ".", omittingEmptySubsequences: false)
    guard parts.count > 1 else { return (key, nil, "") }
    let subsection = parts.count > 2 ? parts[1..<(parts.count - 1)].joined(separator: ".") : nil
    return (String(parts[0]), subsection, String(parts[parts.count - 1]))
  }

  static func configLine(_ setting: Setting) -> String {
    let (section, subsection, name) = split(setting.key)
    func escape(_ text: String) -> String {
      text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
    }
    let header = subsection.map { "[\(section) \"\(escape($0))\"]" } ?? "[\(section)]"
    guard let value = setting.value else { return "\(header)\n\t\(name)\n" }
    let escaped = escape(value).replacingOccurrences(of: "\n", with: "\\n")
    return "\(header)\n\t\(name) = \"\(escaped)\"\n"
  }

  /// The project's own LFS hook does not run, and a push without it would leave the remote
  /// with pointers to files that were never uploaded.
  private func writeLFSPushHook() throws {
    let hook = """
      #!/bin/sh
      command -v git-lfs >/dev/null 2>&1 || {
        echo "Git LFS is not installed, so its files cannot be uploaded." >&2
        exit 1
      }
      exec git lfs pre-push "$@"

      """
    try writePrivate("hooks/pre-push", Data(hook.utf8))
    try FileManager.default.setAttributes(
      [.posixPermissions: 0o700], ofItemAtPath: "\(privatePath)/hooks/pre-push")
  }

  /// A linked folder here would make Git write outside the project.
  private func rejectLinkedFolders(in path: String, recursive: Bool) throws {
    let options: FileManager.DirectoryEnumerationOptions =
      recursive ? [] : [.skipsSubdirectoryDescendants]
    let entries = FileManager.default.enumerator(
      at: URL(fileURLWithPath: path), includingPropertiesForKeys: [.isSymbolicLinkKey],
      options: options)
    while let entry = entries?.nextObject() as? URL {
      guard try entry.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == true,
        HostCommandResolver.isDirectory(entry.path)
      else { continue }
      throw HostMCPToolError.executionFailed(
        "The project's Git folder contains a linked folder ('\(entry.lastPathComponent)'), "
          + "which is not supported here.")
    }
  }

  // MARK: - Submodules

  private func findSubmodules() throws -> [String] {
    guard privateFile("index") != nil else { return [] }
    let output = try run(
      ["ls-files", "--stage", "--full-name", "-z", "--", ":/"], timeoutSeconds: 60,
      maxOutputBytes: 512 * 1024 * 1024)
    guard output.exitCode == 0, !output.truncated else {
      throw HostMCPToolError.executionFailed(
        "The project's Git index could not be read. \(output.stderrText)")
    }
    return output.stdoutText.split(separator: "\0")
      .filter { $0.hasPrefix("160000 ") }
      .compactMap { $0.split(separator: "\t", maxSplits: 1).last.map(String.init) }
  }

  /// `git status` starts another Git inside each submodule, using that submodule's settings.
  /// Marking submodules as unchanged in the private index prevents this for every command,
  /// including those `gh` runs.
  private func setSubmodulesSkipped(_ skipped: Bool) throws {
    guard !submodulePaths.isEmpty else { return }
    let stillPresent = skipped ? submodulePaths : try findSubmodules()
    let paths = submodulePaths.filter(Set(stillPresent).contains)
    guard !paths.isEmpty else { return }
    let output = try context.runHostProcess(
      executable: git,
      arguments: [
        "update-index", skipped ? "--assume-unchanged" : "--no-assume-unchanged", "--",
      ] + paths,
      cwd: topLevel, timeoutSeconds: 60, extraEnvironment: environment,
      stopsWhenCancelled: false)
    guard output.exitCode == 0 else {
      throw HostMCPToolError.executionFailed(
        "The project's submodules could not be prepared. \(output.stderrText)")
    }
  }

  // MARK: - Copying state

  private func copyIn(_ name: String, from directory: GitDirectory) throws {
    let data = try directory.read(name)
    originals[name] = data
    try writePrivate(name, data)
  }

  private func copyBack(_ name: String, to directory: GitDirectory) throws {
    let updated = privateFile(name)
    guard updated != originals[name] else { return }
    try directory.replace(name, expecting: originals[name], with: updated)
    originals[name] = updated
  }

  /// Saves branch tracking and remote changes, for example from `git push -u`.
  private func copyBackSettings() throws {
    func grouped(_ settings: [Setting]) -> [String: [String]] {
      settings.reduce(into: [:]) { result, setting in
        let section = Self.split(setting.key).section
        guard section == "branch" || section == "remote", Self.isSafe(setting) else { return }
        result[setting.key, default: []].append(setting.value ?? "true")
      }
    }
    let before = grouped(projectSettings)
    let after = grouped(try listSettings(in: "config"))
    guard before != after else { return }

    let edited = "\(privatePath)/project-config"
    try writePrivate("project-config", originals["config"] ?? Data())
    for key in Set(before.keys).union(after.keys).sorted() where before[key] != after[key] {
      // Exit code 5 means there was nothing to unset.
      _ = try run(["config", "--file", edited, "--unset-all", key], timeoutSeconds: 15)
      for value in after[key] ?? [] {
        let output = try run(
          ["config", "--file", edited, "--add", key, value], timeoutSeconds: 15)
        guard output.exitCode == 0 else {
          throw HostMCPToolError.executionFailed(output.stderrText)
        }
      }
    }
    try commonDirectory.replace(
      "config", expecting: originals["config"], with: privateFile("project-config"))
  }

  private func privateFile(_ name: String) -> Data? {
    FileManager.default.contents(atPath: "\(privatePath)/\(name)")
  }

  private func writePrivate(_ name: String, _ data: Data?) throws {
    guard let data else { return }
    try data.write(to: URL(fileURLWithPath: "\(privatePath)/\(name)"))
  }

  private func link(_ name: String) throws {
    try FileManager.default.createSymbolicLink(
      atPath: "\(privatePath)/\(name)", withDestinationPath: "\(commonDirectory.path)/\(name)")
  }

  /// Messages should name the project's Git directory, not the temporary one.
  private func hidingPrivatePath(_ data: Data) -> Data {
    guard data.range(of: Data(privatePath.utf8)) != nil else { return data }
    return Data(
      String(decoding: data, as: UTF8.self)
        .replacingOccurrences(of: privatePath, with: gitDirectory.path).utf8)
  }
}

// MARK: - Locating the repository

extension ProjectGitRepository {
  fileprivate struct Location {
    let topLevel: String
    let gitDirectory: String
    let commonDirectory: String
    /// Set when `core.worktree`, relative to this folder, must lead back to `topLevel`.
    var requiredWorktreeSetting: String?

    static let unrelated = HostMCPToolError.executionFailed(
      "The project's '.git' points to a repository that does not belong to this project.")

    /// Walks up from `directory` like Git does. The agent can edit `.git` pointer files, so a
    /// Git directory outside the project is accepted only if it points back to this checkout.
    static func find(from directory: String, workspace: String) throws -> Location? {
      guard var current = resolvedPath(directory), let workspace = resolvedPath(workspace) else {
        return nil
      }
      var info = stat()
      while lstat("\(current)/.git", &info) != 0 {
        guard current != "/" else { return nil }
        current = (current as NSString).deletingLastPathComponent
      }
      let topLevel = current
      let dotGit = "\(topLevel)/.git"

      let gitDirectory: String
      switch info.st_mode & S_IFMT {
      case S_IFDIR:
        gitDirectory = dotGit
      case S_IFREG:
        let line = try GitDirectory(path: topLevel).readLine(".git") ?? ""
        guard line.hasPrefix("gitdir:"),
          let target = resolvedPath(
            line.dropFirst("gitdir:".count).trimmingCharacters(in: .whitespaces),
            relativeTo: topLevel)
        else {
          throw HostMCPToolError.executionFailed("The project's '.git' file is not valid.")
        }
        gitDirectory = target
      default:
        throw HostMCPToolError.executionFailed(
          "The project's '.git' must be a folder or a Git pointer file.")
      }

      let handle = try GitDirectory(path: gitDirectory)
      var commonDirectory = gitDirectory
      if let line = try handle.readLine("commondir") {
        guard let target = resolvedPath(line, relativeTo: gitDirectory) else { throw unrelated }
        commonDirectory = target
      }

      func belongsToProject(_ path: String) -> Bool {
        [workspace, topLevel].contains { path == $0 || path.hasPrefix($0 + "/") }
      }
      var location = Location(
        topLevel: topLevel, gitDirectory: gitDirectory, commonDirectory: commonDirectory)
      if belongsToProject(gitDirectory) {
        guard belongsToProject(commonDirectory) else { throw unrelated }
      } else if commonDirectory == gitDirectory {
        location.requiredWorktreeSetting = gitDirectory
      } else {
        // Linked worktree: `<common>/worktrees/<name>/gitdir` names the checkout's `.git` file.
        let worktrees = (gitDirectory as NSString).deletingLastPathComponent
        guard worktrees == "\(commonDirectory)/worktrees",
          let backlink = try handle.readLine("gitdir"),
          resolvedPath(
            (backlink as NSString).deletingLastPathComponent, relativeTo: gitDirectory) == topLevel
        else { throw unrelated }
      }
      return location
    }
  }
}

/// Reads and replaces files in a Git directory the agent can write to, never following symlinks.
private final class GitDirectory {
  let path: String
  private let descriptor: Int32

  init(path: String) throws {
    self.path = path
    #if canImport(Darwin)
      let noFollow = O_NOFOLLOW_ANY
    #else
      let noFollow = O_NOFOLLOW
    #endif
    descriptor = open(path, O_RDONLY | O_DIRECTORY | O_CLOEXEC | noFollow)
    guard descriptor >= 0 else {
      throw HostMCPToolError.executionFailed("The project's Git folder could not be opened.")
    }
  }

  deinit { close(descriptor) }

  func containsDirectory(_ name: String) -> Bool {
    var info = stat()
    return fstatat(descriptor, name, &info, AT_SYMLINK_NOFOLLOW) == 0
      && (info.st_mode & S_IFMT) == S_IFDIR
  }

  /// Returns nil when the file does not exist.
  func read(_ name: String) throws -> Data? {
    let file = openat(descriptor, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
    guard file >= 0 else {
      if errno == ENOENT { return nil }
      throw HostMCPToolError.executionFailed(
        "The project's Git file '\(name)' could not be read.")
    }
    let handle = FileHandle(fileDescriptor: file, closeOnDealloc: true)
    var info = stat()
    guard fstat(file, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else {
      throw HostMCPToolError.executionFailed(
        "The project's Git file '\(name)' is not a regular file.")
    }
    return try handle.readToEnd() ?? Data()
  }

  func readLine(_ name: String) throws -> String? {
    guard let data = try read(name) else { return nil }
    return String(decoding: data.prefix(4096), as: UTF8.self)
      .split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false).first
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
  }

  /// Replaces a file, or deletes it when `data` is nil, using Git's own `<name>.lock` protocol.
  func replace(_ name: String, expecting original: Data?, with data: Data?) throws {
    let lock = "\(name).lock"
    let file = openat(
      descriptor, lock, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o644)
    guard file >= 0 else {
      throw HostMCPToolError.executionFailed(
        "another Git command is using the repository ('\(lock)' exists).")
    }
    let handle = FileHandle(fileDescriptor: file, closeOnDealloc: true)
    var renamed = false
    defer { if !renamed { unlinkat(descriptor, lock, 0) } }

    guard try read(name) == original else {
      throw HostMCPToolError.executionFailed("'\(name)' changed while Git was running.")
    }
    guard let data else {
      unlinkat(descriptor, name, 0)
      return
    }
    try handle.write(contentsOf: data)
    try handle.close()
    guard renameat(descriptor, lock, descriptor, name) == 0 else {
      throw HostMCPToolError.executionFailed("'\(name)' could not be written.")
    }
    renamed = true
  }
}

/// `realpath(3)`. Unlike Foundation's variants, it keeps `/private` on macOS, so results from
/// different inputs compare equal.
private func resolvedPath(_ path: String, relativeTo base: String? = nil) -> String? {
  let absolute = path.hasPrefix("/") ? path : "\(base ?? ".")/\(path)"
  guard !path.isEmpty, let resolved = realpath(absolute, nil) else { return nil }
  defer { free(resolved) }
  return String(cString: resolved)
}
