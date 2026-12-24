import AgentIsolation
import Foundation
import Testing

@testable import agentc

/// The agent can write to the project's `.git`, so nothing there may run a program or redirect
/// a write when the Git tools use it. Normal Git work must still give normal results.
@Suite("Project Git repository")
struct ProjectGitRepositoryTests {
  // MARK: - Programs named by the project never run

  struct Attack: Sendable, CustomTestStringConvertible {
    let testDescription: String
    /// Shell commands run in the project. `$EVIL` is a program that creates the marker file.
    let plant: String
    /// The plain Git command that is known to run the program.
    let plainGit: [String]
    let tool: String
    var arguments: [String: JSONValue] = [:]
  }

  static let attacks: [Attack] = [
    Attack(
      testDescription: "status: core.fsmonitor",
      plant: "git config core.fsmonitor $EVIL",
      plainGit: ["status"], tool: "git_remote_status"),
    Attack(
      testDescription: "status: clean filter",
      plant: """
        git config filter.x.clean $EVIL; echo '* filter=x' > .gitattributes
        touch -t 200001010000 file.txt
        """,
      plainGit: ["status"], tool: "git_remote_status"),
    Attack(
      testDescription: "status: included settings",
      plant: """
        printf '[core]\\n fsmonitor = %s\\n' $EVIL > .git/extra
        git config include.path extra
        """,
      plainGit: ["status"], tool: "git_remote_status"),
    Attack(
      testDescription: "status: worktree settings",
      plant: """
        git config extensions.worktreeConfig true
        git config --worktree core.fsmonitor $EVIL
        """,
      plainGit: ["status"], tool: "git_remote_status"),
    Attack(
      testDescription: "status: settings of a submodule",
      plant: """
        git init -q sub; git -C sub -c user.name=T -c user.email=t@e.x commit -q --allow-empty -m s
        git add sub; printf '[submodule "sub"]\\n path = sub\\n url = x\\n ignore = none\\n' > .gitmodules
        git -C sub config core.fsmonitor $EVIL
        """,
      plainGit: ["status"], tool: "git_remote_status"),
    Attack(
      testDescription: "fetch: core.sshCommand",
      plant: "git config core.sshCommand $EVIL",
      plainGit: ["fetch", "origin"], tool: "git_fetch"),
    Attack(
      testDescription: "fetch: ext:: remote",
      plant: "git remote set-url origin \"ext::$EVIL\"",
      plainGit: ["-c", "protocol.ext.allow=always", "fetch", "origin"], tool: "git_fetch"),
    Attack(
      testDescription: "fetch: remote.uploadpack",
      plant: "git remote set-url origin .; git config remote.origin.uploadpack $EVIL",
      plainGit: ["fetch", "origin"], tool: "git_fetch"),
    Attack(
      testDescription: "commit: hook",
      plant: "cp $EVIL .git/hooks/pre-commit; echo 2 >> file.txt; git add file.txt",
      plainGit: ["commit", "-m", "x"], tool: "git_commit_signed",
      arguments: ["message": "x", "sign": false]),
    Attack(
      testDescription: "commit: gpg.program",
      plant: "git config gpg.program $EVIL; echo 2 >> file.txt; git add file.txt",
      plainGit: ["commit", "-S", "-m", "x"], tool: "git_commit_signed",
      arguments: ["message": "x"]),
    Attack(
      testDescription: "push: hook",
      plant: "cp $EVIL .git/hooks/pre-push; git commit -q --allow-empty -m x",
      plainGit: ["push", "origin", "main"], tool: "git_push", arguments: ["branch": "main"]),
  ]

  @Test("Programs named by the project never run", arguments: attacks)
  func projectProgramsNeverRun(_ attack: Attack) async throws {
    // Plain Git must run the program, or the check on the tool would prove nothing.
    for usesTool in [false, true] {
      let fixture = try GitFixture()
      defer { fixture.remove() }
      let marker = fixture.root.appendingPathComponent("marker")
      let evil = fixture.root.appendingPathComponent("evil")
      try fixture.writeScript("touch '\(marker.path)'; exit 1", to: evil)
      try fixture.shell("EVIL='\(evil.path)'; \(attack.plant)")
      try? FileManager.default.removeItem(at: marker)

      if usesTool {
        _ = try? await fixture.call(attack.tool, attack.arguments)
      } else {
        _ = try? fixture.git(attack.plainGit)
      }
      #expect(FileManager.default.fileExists(atPath: marker.path) == !usesTool)
    }
  }

  @Test("Tools that start Git themselves, such as gh, are covered")
  func childGitIsCovered() throws {
    let fixture = try GitFixture()
    defer { fixture.remove() }
    let marker = fixture.root.appendingPathComponent("marker")
    let evil = fixture.root.appendingPathComponent("evil")
    let tool = fixture.root.appendingPathComponent("tool")
    try fixture.writeScript("touch '\(marker.path)'", to: evil)
    try fixture.writeScript("git status --porcelain && git remote -v", to: tool)
    try fixture.git(["config", "core.fsmonitor", evil.path])

    let output = try fixture.withRepository {
      try $0.run(executable: tool.path, [], timeoutSeconds: 30)
    }
    #expect(output.exitCode == 0)
    #expect(output.stdoutText.contains("origin"))
    #expect(!FileManager.default.fileExists(atPath: marker.path))
  }

  // MARK: - Writes stay inside the project

  @Test(
    "Linked state files are never written through",
    arguments: ["FETCH_HEAD", "COMMIT_EDITMSG", "logs/HEAD", "index", "packed-refs"])
  func linkedStateFilesAreNotFollowed(_ name: String) async throws {
    let fixture = try GitFixture()
    defer { fixture.remove() }
    let outside = fixture.root.appendingPathComponent("outside")
    try fixture.shell("echo 2 >> file.txt; git add file.txt")
    try fixture.shell("rm -f .git/\(name); ln -s '\(outside.path)' .git/\(name)")

    _ = try? await fixture.call("git_fetch")
    _ = try? await fixture.call("git_commit_signed", ["message": "x", "sign": false])
    _ = try? await fixture.call("git_pull")
    #expect(!FileManager.default.fileExists(atPath: outside.path))
  }

  @Test("Linked folders inside .git are refused", arguments: ["objects", "refs", "refs/remotes"])
  func linkedFoldersAreRefused(_ name: String) async throws {
    let fixture = try GitFixture()
    defer { fixture.remove() }
    try fixture.shell("mv .git/\(name) ../moved; ln -s '\(fixture.root.path)/moved' .git/\(name)")
    await #expect(throws: HostMCPToolError.self) { try await fixture.call("git_fetch") }
  }

  @Test("A .git file cannot point at an unrelated repository")
  func unrelatedRepositoryIsRefused() async throws {
    let fixture = try GitFixture()
    defer { fixture.remove() }
    let other = fixture.root.appendingPathComponent("other", isDirectory: true)
    try fixture.git(["clone", "-q", fixture.remote.path, other.path])
    try fixture.shell("rm -rf .git; echo 'gitdir: \(other.path)/.git' > .git")
    await #expect(throws: HostMCPToolError.self) { try await fixture.call("git_remote_status") }

    // The same through `commondir` in an otherwise normal Git directory.
    try fixture.shell("rm .git; git init -q .; echo '\(other.path)/.git' > .git/commondir")
    await #expect(throws: HostMCPToolError.self) { try await fixture.call("git_remote_status") }
  }

  @Test("Other repositories on disk are not valid remotes")
  func localRemotesAreRefused() async throws {
    let fixture = try GitFixture()
    defer { fixture.remove() }
    try fixture.git(["remote", "set-url", "origin", fixture.remote.path])
    await #expect(throws: HostMCPToolError.self) { try await fixture.call("git_fetch") }
  }

  // MARK: - Normal work

  // The remote is only reachable through `core.sshCommand` in the user's global settings, so
  // these tests also show that the user's own settings keep working.

  @Test("Push with upstream, fetch with prune, and fast-forward pull")
  func pushFetchPull() async throws {
    let fixture = try GitFixture()
    defer { fixture.remove() }
    try fixture.shell("git checkout -q -b topic; git commit -q --allow-empty -m topic")
    try await fixture.call("git_push", ["branch": "topic", "setUpstream": true])
    #expect(try fixture.git(["rev-parse", "--abbrev-ref", "@{u}"]) == "origin/topic")
    #expect(try fixture.git(["config", "user.name"]) == "Test")

    // Someone else adds to `main` and deletes `topic`.
    let other = fixture.root.appendingPathComponent("other", isDirectory: true)
    try fixture.git(["clone", "-q", "-b", "main", fixture.remote.path, other.path])
    try fixture.shell(
      """
      cd '\(other.path)'; echo theirs > new.txt; git add .; git commit -q -m theirs
      git push -q origin main :topic
      """)
    try fixture.shell("git checkout -q main; git branch -q -u origin/main; git pack-refs --all")

    try await fixture.call("git_fetch", ["prune": true])
    // Newer Git versions also create `origin/HEAD` when fetching.
    let branches = try fixture.git(["branch", "-r", "--format=%(refname)"]).split(separator: "\n")
    #expect(branches.contains("refs/remotes/origin/main"))
    #expect(!branches.contains("refs/remotes/origin/topic"))
    let status = try await fixture.call("git_remote_status")
    #expect(status.contains("\"behind\" : 1"))

    try await fixture.call("git_pull")
    #expect(try fixture.git(["log", "-1", "--format=%s"]) == "theirs")
    #expect(try fixture.git(["status", "--porcelain"]) == "")
    #expect(try fixture.git(["fsck"]) == "")
  }

  @Test("A rebase that conflicts is undone completely")
  func conflictingRebaseIsUndone() async throws {
    let fixture = try GitFixture()
    defer { fixture.remove() }
    let other = fixture.root.appendingPathComponent("other", isDirectory: true)
    try fixture.git(["clone", "-q", "-b", "main", fixture.remote.path, other.path])
    try fixture.shell(
      """
      echo mine > file.txt; git commit -q -am mine
      cd '\(other.path)'; echo theirs > file.txt; git commit -q -am theirs; git push -q origin main
      """)
    let head = try fixture.git(["rev-parse", "HEAD"])

    let error = await #expect(throws: HostMCPToolError.self) {
      try await fixture.call("git_pull", ["branch": "main", "strategy": "rebase"])
    }
    #expect(error?.localizedDescription.contains("was undone") == true)
    #expect(try fixture.git(["rev-parse", "HEAD"]) == head)
    #expect(try fixture.git(["symbolic-ref", "HEAD"]) == "refs/heads/main")
    #expect(try fixture.git(["status", "--porcelain"]) == "")
    #expect(try fixture.git(["log", "-1", "--format=%s", "origin/main"]) == "theirs")
  }

  @Test("Committing concludes a merge the agent prepared, and works on a detached HEAD")
  func commitKeepsMergeAndDetachedHead() async throws {
    let fixture = try GitFixture()
    defer { fixture.remove() }
    try fixture.shell(
      """
      git checkout -q -b side; echo s > side.txt; git add .; git commit -q -m side
      git checkout -q main; git commit -q --allow-empty -m main2
      git merge -q --no-commit --no-ff side
      """)
    try await fixture.call("git_commit_signed", ["message": "merged", "sign": false])
    #expect(try fixture.git(["log", "-1", "--format=%P"]).split(separator: " ").count == 2)
    #expect(!fixture.exists(".git/MERGE_HEAD"))
    #expect(try fixture.git(["status", "--porcelain"]) == "")

    try fixture.shell("git checkout -q --detach; echo d >> file.txt; git add .")
    try await fixture.call("git_commit_signed", ["message": "detached", "sign": false])
    #expect(try fixture.git(["log", "-1", "--format=%s"]) == "detached")
  }

  @Test("Linked worktrees outside the main checkout work")
  func linkedWorktree() async throws {
    let fixture = try GitFixture()
    defer { fixture.remove() }
    let worktree = fixture.root.appendingPathComponent("tree", isDirectory: true)
    try fixture.git(["worktree", "add", "-q", "-b", "tree", worktree.path])
    try fixture.shell("cd '\(worktree.path)'; echo t >> file.txt; git add .")

    try await fixture.call(
      "git_commit_signed", ["message": "tree", "sign": false], in: worktree)
    #expect(try fixture.git(["log", "-1", "--format=%s", "tree"]) == "tree")
    #expect(try fixture.git(["log", "-1", "--format=%s", "main"]) == "initial")
  }

  @Test("Skipped hooks and ignored settings are reported")
  func reportsWhatWasIgnored() async throws {
    let fixture = try GitFixture()
    defer { fixture.remove() }
    try fixture.shell(
      """
      printf '#!/bin/sh\\n' > .git/hooks/pre-commit; chmod +x .git/hooks/pre-commit
      git config core.sshCommand 'ssh -i key'; git remote add broken nowhere:/missing
      """)
    let commit = try await fixture.call(
      "git_commit_signed", ["message": "x", "sign": false, "amend": true])
    #expect(commit.contains("pre-commit"))

    let error = await #expect(throws: HostMCPToolError.self) {
      try await fixture.call("git_fetch", ["remote": "broken"])
    }
    #expect(error?.localizedDescription.contains("core.sshcommand") == true)
  }

  // MARK: - Settings

  @Test("The user's global settings apply, including the ones chosen by folder")
  func userSettingsApply() async throws {
    let fixture = try GitFixture()
    defer { fixture.remove() }
    try fixture.shell(
      """
      git config --unset user.name; git config --unset user.email
      git config --global includeIf.gitdir:'\(fixture.root.path)/'.path work.inc
      printf '[user]\\n email = work@example.com\\n' > "$HOME/work.inc"
      echo 2 >> file.txt; git add .
      """)
    try await fixture.call("git_commit_signed", ["message": "x", "sign": false])
    #expect(
      try fixture.git(["log", "-1", "--format=%an <%ae>"]) == "Global <work@example.com>")
  }

  @Test("Settings survive being copied, whatever characters they contain")
  func settingsRoundTrip() throws {
    let fixture = try GitFixture()
    defer { fixture.remove() }
    let value = "a \"quoted\" \\ back\\slash # ; tab\tand\nnewline "
    try fixture.git(["config", "user.name", value])
    try fixture.git(["config", #"branch.we"ird\name.x.merge"#, "refs/heads/x"])
    try fixture.withRepository {
      let name = try $0.run(["config", "-z", "user.name"], timeoutSeconds: 10).stdoutText
      #expect(name == value + "\0")
      let merge = try $0.run(
        ["config", #"branch.we"ird\name.x.merge"#], timeoutSeconds: 10
      ).stdoutText
      #expect(merge == "refs/heads/x\n")
    }
  }

  @Test("Only the standard Git LFS filter is accepted")
  func lfsFilter() {
    #expect(ProjectGitRepository.isSafe(("filter.lfs.process", "git-lfs filter-process")))
    #expect(!ProjectGitRepository.isSafe(("filter.lfs.process", "git-lfs filter-process; evil")))
    #expect(!ProjectGitRepository.isSafe(("filter.other.clean", "git-lfs clean -- %f")))
  }

  // MARK: - run_command

  @Test(
    "run_command refuses Git arguments that can run programs",
    arguments: [
      ["-c", "core.fsmonitor=x", "fetch"], ["config", "--global", "alias.x", "!x"],
      ["fetch", "--upload-pack=x", "origin"], ["fetch", "--upl=x", "origin"],
      ["push", "--receive-pack", "x"], ["pull", "origin"], ["submodule", "foreach", "x"],
      ["credential", "fill"], ["clone", "x"], [],
    ])
  func runCommandRefusesUnsafeGit(_ arguments: [String]) {
    for executable in ["git", "GIT"] {
      #expect(throws: HostMCPToolError.self) {
        try CommandCapabilityPack.parseAndValidateInvocation(
          arguments: [
            "executable": .string(executable), "args": .array(arguments.map(JSONValue.string)),
          ],
          allowedSet: [executable])
      }
    }
  }

  @Test("run_command keeps the Git commands that need the user's credentials")
  func runCommandAllowsNetworkGit() async throws {
    let fixture = try GitFixture()
    defer { fixture.remove() }
    let tool = try #require(CommandCapabilityPack.tools(allowedCommands: ["git"]).first)
    let context = fixture.context(for: fixture.project)
    try fixture.git(["tag", "v1"])
    for arguments in [["push", "origin", "--tags"], ["fetch", "--depth=1", "origin"]] {
      let result = try await tool.handler(
        context,
        ["executable": "git", "args": .array(arguments.map(JSONValue.string))])
      #expect(!result.isError)
    }
    let refs = try await tool.handler(
      context, ["executable": "git", "args": ["ls-remote", "--tags", "origin"]])
    #expect(GitFixture.text(refs).contains("refs/tags/v1"))
  }
}

// MARK: - Fixture

/// A project with one pushed commit. Its remote uses an SSH address that only works through the
/// `core.sshCommand` in the fixture's global Git settings.
struct GitFixture {
  let root: URL
  let project: URL
  let remote: URL
  private let environment: [String: String]

  init() throws {
    let created = FileManager.default.temporaryDirectory
      .appendingPathComponent("project-git-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: created, withIntermediateDirectories: true)
    // Foundation shortens `/private/var` to `/var` on macOS, but Git compares real paths.
    let real = try #require(realpath(created.path, nil))
    defer { free(real) }
    root = URL(fileURLWithPath: String(cString: real), isDirectory: true)
    project = root.appendingPathComponent("project", isDirectory: true)
    remote = root.appendingPathComponent("remote.git", isDirectory: true)
    let home = root.appendingPathComponent("home", isDirectory: true)
    try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    environment = [
      "HOME": home.path, "PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "GIT_CONFIG_NOSYSTEM": "1",
      "GIT_SSH_VARIANT": "simple",
    ]

    let ssh = root.appendingPathComponent("ssh")
    try writeScript(#"shift; exec sh -c "$1""#, to: ssh)
    try Data(
      """
      [user]
        name = Global
        email = global@example.com
      [core]
        sshCommand = \(ssh.path)
      [advice]
        addEmbeddedRepo = false
      """.utf8
    ).write(to: home.appendingPathComponent(".gitconfig"))

    try shell(
      """
      git init -q -b main . && git init -q --bare -b main '\(remote.path)'
      git config user.name Test && git config user.email test@example.com
      echo 1 > file.txt && git add file.txt && git commit -q -m initial
      git remote add origin 'server:\(remote.path)' && git push -q origin main
      """)
  }

  func remove() { try? FileManager.default.removeItem(at: root) }

  func exists(_ path: String) -> Bool {
    FileManager.default.fileExists(atPath: project.appendingPathComponent(path).path)
  }

  /// Says yes to every question unless a test wants to see them.
  func context(
    for directory: URL, askUser: @escaping @Sendable (String) -> Bool = { _ in true }
  ) -> HostMCPToolContext {
    HostMCPToolContext(
      workspacePath: directory.path, hostEnvironment: environment, pathRouter: nil,
      askUser: askUser)
  }

  /// A gateway that works on this project, as in a session.
  func gateway(
    settings: HostMCPSettings = HostMCPSettings(enabled: true),
    approvalHandler: @escaping @Sendable (HostMCPApprovalContext) -> HostBridgeApprovalDecision
  ) -> HostMCPGateway {
    HostMCPGateway(
      settings: settings, workspace: project.path, sessionId: "git-push",
      hostEnvironment: environment,
      traceStore: HostMCPTraceStore(baseDirectory: root.appendingPathComponent("traces")),
      telemetryStore: nil, emitLiveFlowEvents: false, approvalHandler: approvalHandler)
  }

  func remoteHead(_ ref: String) throws -> String? {
    let text = try git(["--git-dir", remote.path, "for-each-ref", "--format=%(objectname)", ref])
    return text.isEmpty ? nil : text
  }

  func withRepository<T>(_ body: (ProjectGitRepository) throws -> T) throws -> T {
    try ProjectGitRepository.with(context(for: project), git: "/usr/bin/git") {
      try body(#require($0))
    }
  }

  @discardableResult
  func call(
    _ tool: String, _ arguments: [String: JSONValue] = [:], in directory: URL? = nil
  ) async throws -> String {
    let definition = try #require(GitCapabilityPack.tools().first { $0.name == tool })
    return Self.text(
      try await definition.handler(context(for: directory ?? project), arguments))
  }

  static func text(_ result: HostMCPToolResult) -> String {
    result.content.map { content in
      if case .text(let text) = content { return text }
      return ""
    }.joined()
  }

  func writeScript(_ body: String, to url: URL) throws {
    // Written by a child process: a process another test starts at the same moment could inherit
    // this file while it is open for writing, and Linux would then refuse to run it.
    try run(
      "/bin/sh",
      ["-c", #"printf '#!/bin/sh\n%s\n' "$1" > "$2" && chmod 755 "$2""#, "sh", body, url.path])
  }

  @discardableResult
  func git(_ arguments: [String]) throws -> String {
    try run("/usr/bin/git", arguments)
  }

  func shell(_ script: String) throws {
    try run("/bin/sh", ["-c", script])
  }

  @discardableResult
  private func run(_ executable: String, _ arguments: [String]) throws -> String {
    let output = try context(for: project).runHostProcess(
      executable: executable, arguments: arguments, timeoutSeconds: 60)
    guard output.exitCode == 0 else {
      throw HostMCPToolError.processFailed(
        command: arguments.joined(separator: " "), exitCode: output.exitCode,
        stderr: output.combinedText)
    }
    return output.stdoutText.trimmingCharacters(in: .whitespacesAndNewlines)
  }
}
