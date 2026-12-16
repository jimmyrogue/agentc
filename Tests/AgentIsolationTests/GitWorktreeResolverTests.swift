import AgentIsolation
import Foundation
import Testing

@Suite("GitWorktreeResolver & AgentSession worktree auto-mount")
struct GitWorktreeResolverTests {

  private func canonicalHostPath(_ url: URL) -> String {
    let resolved = url.resolvingSymlinksInPath().path
    #if os(macOS)
      for prefix in ["/tmp/", "/var/", "/etc/"] {
        if resolved.hasPrefix(prefix) {
          return "/private" + resolved
        }
      }
    #endif
    return resolved
  }

  /// Creates a minimal fake git repository layout on disk:
  /// `<root>/main-repo/.git/{HEAD, objects/, worktrees/<name>/{HEAD, commondir}}`
  /// and `<root>/<worktreeName>/.git` pointing to the worktree gitdir.
  private func makeLinkedWorktreeFixture(
    worktreeSubpath: String = "wt-feat",
    useRelativeGitDir: Bool = false
  ) throws -> (root: URL, mainGitDir: URL, worktreeDir: URL, profileHome: URL) {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(
      "agentc-wt-\(UUID().uuidString)", isDirectory: true)
    let mainGitDir = root.appendingPathComponent("main-repo/.git", isDirectory: true)
    let objectsDir = mainGitDir.appendingPathComponent("objects", isDirectory: true)
    let wtGitDir = mainGitDir.appendingPathComponent("worktrees/feat", isDirectory: true)
    let worktreeDir = root.appendingPathComponent(worktreeSubpath, isDirectory: true)
    let profileHome = root.appendingPathComponent("profile/home", isDirectory: true)

    try fm.createDirectory(at: objectsDir, withIntermediateDirectories: true)
    try fm.createDirectory(at: wtGitDir, withIntermediateDirectories: true)
    try fm.createDirectory(at: worktreeDir, withIntermediateDirectories: true)

    try Data("ref: refs/heads/main\n".utf8).write(to: mainGitDir.appendingPathComponent("HEAD"))
    try Data("ref: refs/heads/feat\n".utf8).write(to: wtGitDir.appendingPathComponent("HEAD"))
    try Data("../..\n".utf8).write(to: wtGitDir.appendingPathComponent("commondir"))

    let gitDirTarget: String
    if useRelativeGitDir {
      let depth = worktreeSubpath.split(separator: "/").count
      let up = Array(repeating: "..", count: depth).joined(separator: "/")
      gitDirTarget = "\(up)/main-repo/.git/worktrees/feat"
    } else {
      gitDirTarget = wtGitDir.path
    }
    try Data("gitdir: \(gitDirTarget)\n".utf8)
      .write(to: worktreeDir.appendingPathComponent(".git"))

    return (root, mainGitDir, worktreeDir, profileHome)
  }

  @Test(
    "Automatically mounts common .git dir for absolute-path linked worktree",
    arguments: [MountPathScheme.workspace, MountPathScheme.host]
  )
  func mountsCommonGitDirForAbsoluteWorktree(scheme: MountPathScheme) async throws {
    let fixture = try makeLinkedWorktreeFixture(useRelativeGitDir: false)
    defer { try? FileManager.default.removeItem(at: fixture.root) }

    let runtime = MockRuntime(config: .init(storagePath: "/tmp"))
    let config = IsolationConfig(
      image: "test:latest",
      profileHomeDir: fixture.profileHome,
      workspace: fixture.worktreeDir,
      mountPathScheme: scheme,
      configurationsDir: fixture.root,
      configurations: []
    )

    let session = AgentSession(config: config, runtime: runtime)
    try await session.start()
    _ = try await session.wait()

    let container = try #require(runtime.lastContainerConfiguration)
    let canonicalMainGit = canonicalHostPath(fixture.mainGitDir)
    let expectedContainerPath = fixture.mainGitDir.path

    let gitMount = container.mounts.first { $0.containerPath == expectedContainerPath }
    let unwrapped = try #require(gitMount)
    #expect(unwrapped.hostPath == canonicalMainGit)
    #expect(!unwrapped.isReadOnly)

    // Main repository working tree itself must NOT be mounted.
    let mainRepoPath = canonicalHostPath(fixture.mainGitDir.deletingLastPathComponent())
    #expect(!container.mounts.contains { $0.hostPath == mainRepoPath })
  }

  @Test("Resolves relative-path linked worktree relative to container workspace path")
  func mountsCommonGitDirForRelativeWorktree() async throws {
    let fixture = try makeLinkedWorktreeFixture(
      worktreeSubpath: "wt-feat", useRelativeGitDir: true)
    defer { try? FileManager.default.removeItem(at: fixture.root) }

    let runtime = MockRuntime(config: .init(storagePath: "/tmp"))
    let config = IsolationConfig(
      image: "test:latest",
      profileHomeDir: fixture.profileHome,
      workspace: fixture.worktreeDir,
      mountPathScheme: .workspace,
      configurationsDir: fixture.root,
      configurations: []
    )

    let session = AgentSession(config: config, runtime: runtime)
    try await session.start()
    _ = try await session.wait()

    let container = try #require(runtime.lastContainerConfiguration)
    let canonicalMainGit = canonicalHostPath(fixture.mainGitDir)
    // Workspace is mounted at /workspace/<id>, so `../main-repo/.git/worktrees/feat`
    // with `commondir: ../..` resolves to `/workspace/main-repo/.git`.
    let gitMount = container.mounts.first { $0.containerPath == "/workspace/main-repo/.git" }
    let unwrapped = try #require(gitMount)
    #expect(unwrapped.hostPath == canonicalMainGit)
    #expect(!unwrapped.isReadOnly)
  }

  @Test("Skips auto-mount when relative path traverses above container root")
  func skipsRelativePathUnderflow() async throws {
    // Depth 3 under root -> relative gitdir starts with `../../../`, which
    // exceeds `/workspace/<id>` (depth 2).
    let fixture = try makeLinkedWorktreeFixture(
      worktreeSubpath: "a/b/wt-feat", useRelativeGitDir: true)
    defer { try? FileManager.default.removeItem(at: fixture.root) }

    let runtime = MockRuntime(config: .init(storagePath: "/tmp"))
    let config = IsolationConfig(
      image: "test:latest",
      profileHomeDir: fixture.profileHome,
      workspace: fixture.worktreeDir,
      mountPathScheme: .workspace,
      configurationsDir: fixture.root,
      configurations: []
    )

    let session = AgentSession(config: config, runtime: runtime)
    try await session.start()
    _ = try await session.wait()

    let container = try #require(runtime.lastContainerConfiguration)
    let canonicalMainGit = canonicalHostPath(fixture.mainGitDir)
    #expect(!container.mounts.contains { $0.hostPath == canonicalMainGit })
  }

  @Test("Respects excludeFolders containing .git and skips worktree auto-mount")
  func respectsExcludedGitFolder() async throws {
    let fixture = try makeLinkedWorktreeFixture(useRelativeGitDir: false)
    defer { try? FileManager.default.removeItem(at: fixture.root) }

    let runtime = MockRuntime(config: .init(storagePath: "/tmp"))
    let config = IsolationConfig(
      image: "test:latest",
      profileHomeDir: fixture.profileHome,
      workspace: fixture.worktreeDir,
      excludeFolders: ["/.git/"],
      configurationsDir: fixture.root,
      configurations: []
    )

    let session = AgentSession(config: config, runtime: runtime)
    try await session.start()
    _ = try await session.wait()

    let container = try #require(runtime.lastContainerConfiguration)
    let canonicalMainGit = canonicalHostPath(fixture.mainGitDir)
    #expect(!container.mounts.contains { $0.hostPath == canonicalMainGit })
  }

  @Test("Does not add extra mount for a standard repository where .git is a directory")
  func ignoresStandardGitDirectory() async throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(
      "agentc-stdgit-\(UUID().uuidString)", isDirectory: true)
    defer { try? fm.removeItem(at: root) }

    let repo = root.appendingPathComponent("repo", isDirectory: true)
    let gitDir = repo.appendingPathComponent(".git", isDirectory: true)
    try fm.createDirectory(at: gitDir.appendingPathComponent("objects"), withIntermediateDirectories: true)
    try Data("ref: refs/heads/main\n".utf8).write(to: gitDir.appendingPathComponent("HEAD"))

    let runtime = MockRuntime(config: .init(storagePath: "/tmp"))
    let config = IsolationConfig(
      image: "test:latest",
      profileHomeDir: root.appendingPathComponent("profile/home"),
      workspace: repo,
      configurationsDir: root,
      configurations: []
    )

    let session = AgentSession(config: config, runtime: runtime)
    try await session.start()
    _ = try await session.wait()

    let container = try #require(runtime.lastContainerConfiguration)
    let canonicalGit = canonicalHostPath(gitDir)
    #expect(!container.mounts.contains { $0.hostPath == canonicalGit })
  }

  @Test("Rejects symlinked .git pointer file and non-git target directories")
  func rejectsSymlinkAndNonGitTarget() async throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(
      "agentc-secgit-\(UUID().uuidString)", isDirectory: true)
    defer { try? fm.removeItem(at: root) }

    // 1. Target directory without `objects` (not a real git repo)
    let fakeDir = root.appendingPathComponent("not-a-git-dir", isDirectory: true)
    try fm.createDirectory(at: fakeDir, withIntermediateDirectories: true)
    try Data("anything\n".utf8).write(to: fakeDir.appendingPathComponent("HEAD"))

    let ws1 = root.appendingPathComponent("ws1", isDirectory: true)
    try fm.createDirectory(at: ws1, withIntermediateDirectories: true)
    try Data("gitdir: \(fakeDir.path)\n".utf8).write(to: ws1.appendingPathComponent(".git"))

    let runtime1 = MockRuntime(config: .init(storagePath: "/tmp"))
    let session1 = AgentSession(
      config: IsolationConfig(
        image: "test:latest",
        profileHomeDir: root.appendingPathComponent("p1/home"),
        workspace: ws1,
        configurationsDir: root,
        configurations: []
      ),
      runtime: runtime1
    )
    try await session1.start()
    _ = try await session1.wait()
    let c1 = try #require(runtime1.lastContainerConfiguration)
    #expect(!c1.mounts.contains { $0.hostPath == canonicalHostPath(fakeDir) })

    // 2. Symlinked `.git` file
    let validFixture = try makeLinkedWorktreeFixture(useRelativeGitDir: false)
    defer { try? fm.removeItem(at: validFixture.root) }

    let ws2 = root.appendingPathComponent("ws2", isDirectory: true)
    try fm.createDirectory(at: ws2, withIntermediateDirectories: true)
    try fm.createSymbolicLink(
      atPath: ws2.appendingPathComponent(".git").path,
      withDestinationPath: validFixture.worktreeDir.appendingPathComponent(".git").path
    )

    let runtime2 = MockRuntime(config: .init(storagePath: "/tmp"))
    let session2 = AgentSession(
      config: IsolationConfig(
        image: "test:latest",
        profileHomeDir: root.appendingPathComponent("p2/home"),
        workspace: ws2,
        configurationsDir: root,
        configurations: []
      ),
      runtime: runtime2
    )
    try await session2.start()
    _ = try await session2.wait()
    let c2 = try #require(runtime2.lastContainerConfiguration)
    #expect(!c2.mounts.contains { $0.hostPath == canonicalHostPath(validFixture.mainGitDir) })
  }

  @Test("Does not duplicate mount when main repository is already mounted in host scheme")
  func avoidsDuplicateMountWhenAlreadyCovered() async throws {
    let fixture = try makeLinkedWorktreeFixture(useRelativeGitDir: false)
    defer { try? FileManager.default.removeItem(at: fixture.root) }

    let mainRepoDir = fixture.mainGitDir.deletingLastPathComponent()
    let runtime = MockRuntime(config: .init(storagePath: "/tmp"))
    let config = IsolationConfig(
      image: "test:latest",
      profileHomeDir: fixture.profileHome,
      workspace: fixture.worktreeDir,
      mountPathScheme: .host,
      configurationsDir: fixture.root,
      configurations: [],
      additionalHostMounts: [mainRepoDir]
    )

    let session = AgentSession(config: config, runtime: runtime)
    try await session.start()
    _ = try await session.wait()

    let container = try #require(runtime.lastContainerConfiguration)
    let canonicalMainGit = canonicalHostPath(fixture.mainGitDir)
    #expect(!container.mounts.contains { $0.hostPath == canonicalMainGit })
  }

  @Test("Supports git submodule .git pointer without commondir")
  func mountsSubmoduleGitDir() async throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(
      "agentc-submod-\(UUID().uuidString)", isDirectory: true)
    defer { try? fm.removeItem(at: root) }

    let moduleGitDir = root.appendingPathComponent("parent/.git/modules/sub", isDirectory: true)
    let subDir = root.appendingPathComponent("parent/sub", isDirectory: true)
    try fm.createDirectory(
      at: moduleGitDir.appendingPathComponent("objects"), withIntermediateDirectories: true)
    try fm.createDirectory(at: subDir, withIntermediateDirectories: true)
    try Data("ref: refs/heads/main\n".utf8).write(to: moduleGitDir.appendingPathComponent("HEAD"))
    try Data("gitdir: \(moduleGitDir.path)\n".utf8)
      .write(to: subDir.appendingPathComponent(".git"))

    let runtime = MockRuntime(config: .init(storagePath: "/tmp"))
    let config = IsolationConfig(
      image: "test:latest",
      profileHomeDir: root.appendingPathComponent("profile/home"),
      workspace: subDir,
      configurationsDir: root,
      configurations: []
    )

    let session = AgentSession(config: config, runtime: runtime)
    try await session.start()
    _ = try await session.wait()

    let container = try #require(runtime.lastContainerConfiguration)
    let canonicalModuleGit = canonicalHostPath(moduleGitDir)
    let gitMount = container.mounts.first { $0.containerPath == moduleGitDir.path }
    let unwrapped = try #require(gitMount)
    #expect(unwrapped.hostPath == canonicalModuleGit)
    #expect(!unwrapped.isReadOnly)
  }

  @Test("Mounts main .git/hooks read-only when hooks directory exists")
  func mountsGitHooksReadOnly() async throws {
    let fixture = try makeLinkedWorktreeFixture(useRelativeGitDir: false)
    defer { try? FileManager.default.removeItem(at: fixture.root) }

    let hooksDir = fixture.mainGitDir.appendingPathComponent("hooks", isDirectory: true)
    try FileManager.default.createDirectory(at: hooksDir, withIntermediateDirectories: true)

    let runtime = MockRuntime(config: .init(storagePath: "/tmp"))
    let config = IsolationConfig(
      image: "test:latest",
      profileHomeDir: fixture.profileHome,
      workspace: fixture.worktreeDir,
      configurationsDir: fixture.root,
      configurations: []
    )

    let session = AgentSession(config: config, runtime: runtime)
    try await session.start()
    _ = try await session.wait()

    let container = try #require(runtime.lastContainerConfiguration)
    let hooksMount = container.mounts.first {
      $0.containerPath == "\(fixture.mainGitDir.path)/hooks"
    }
    let unwrapped = try #require(hooksMount)
    #expect(unwrapped.hostPath == canonicalHostPath(hooksDir))
    #expect(unwrapped.isReadOnly)
  }

  @Test("Automatically mounts common .git dir for linked worktree in additionalHostMounts")
  func mountsWorktreeInAdditionalHostMounts() async throws {
    let fixture = try makeLinkedWorktreeFixture(useRelativeGitDir: false)
    defer { try? FileManager.default.removeItem(at: fixture.root) }

    let primaryWorkspace = fixture.root.appendingPathComponent("primary", isDirectory: true)
    try FileManager.default.createDirectory(at: primaryWorkspace, withIntermediateDirectories: true)

    let runtime = MockRuntime(config: .init(storagePath: "/tmp"))
    let config = IsolationConfig(
      image: "test:latest",
      profileHomeDir: fixture.profileHome,
      workspace: primaryWorkspace,
      configurationsDir: fixture.root,
      configurations: [],
      additionalHostMounts: [fixture.worktreeDir]
    )

    let session = AgentSession(config: config, runtime: runtime)
    try await session.start()
    _ = try await session.wait()

    let container = try #require(runtime.lastContainerConfiguration)
    let gitMount = container.mounts.first { $0.containerPath == fixture.mainGitDir.path }
    let unwrapped = try #require(gitMount)
    #expect(unwrapped.hostPath == canonicalHostPath(fixture.mainGitDir))
    #expect(!unwrapped.isReadOnly)
  }

  @Test("Skips auto-mount when common .git destination would shadow an existing mount")
  func skipsWhenDestinationShadowsExistingMount() async throws {
    let fixture = try makeLinkedWorktreeFixture(useRelativeGitDir: false)
    defer { try? FileManager.default.removeItem(at: fixture.root) }

    let nestedDir = fixture.mainGitDir.appendingPathComponent("objects", isDirectory: true)
    let runtime = MockRuntime(config: .init(storagePath: "/tmp"))
    let config = IsolationConfig(
      image: "test:latest",
      profileHomeDir: fixture.profileHome,
      workspace: fixture.worktreeDir,
      mountPathScheme: .host,
      configurationsDir: fixture.root,
      configurations: [],
      additionalHostMounts: [nestedDir]
    )

    let session = AgentSession(config: config, runtime: runtime)
    try await session.start()
    _ = try await session.wait()

    let container = try #require(runtime.lastContainerConfiguration)
    let canonicalMainGit = canonicalHostPath(fixture.mainGitDir)
    #expect(!container.mounts.contains { $0.hostPath == canonicalMainGit })
  }
}
