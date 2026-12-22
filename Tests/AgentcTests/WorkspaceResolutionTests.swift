import AgentIsolation
import Foundation
import Testing

@testable import agentc

@Suite("Workspace and project settings resolution")
struct WorkspaceResolutionTests {
  private func makeTempDir() throws -> URL {
    let dir = URL(fileURLWithPath: "/tmp/agentc-ws-res-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
  }

  private func writeSettings(_ json: String, in projectRoot: URL, folder: String = ".agentc") throws
  {
    let settingsDir = projectRoot.appendingPathComponent(folder)
    try FileManager.default.createDirectory(at: settingsDir, withIntermediateDirectories: true)
    try Data(json.utf8).write(to: settingsDir.appendingPathComponent("settings.json"))
  }

  @Test("Explicit --workspace loads settings from target workspace rather than caller cwd")
  func explicitWorkspaceLoadsTargetSettings() throws {
    let root = try makeTempDir()
    defer { try? FileManager.default.removeItem(at: root) }

    let callerDir = root.appendingPathComponent("caller")
    let targetDir = root.appendingPathComponent("target")
    let fakeHome = root.appendingPathComponent("home")
    try FileManager.default.createDirectory(at: callerDir, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: targetDir, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: fakeHome, withIntermediateDirectories: true)

    try writeSettings(#"{"agent":{"image":"caller:wrong","cpus":2}}"#, in: callerDir)
    try writeSettings(#"{"agent":{"image":"target:right","cpus":6}}"#, in: targetDir)

    let options = try SharedOptions.parse(["--workspace", targetDir.path])
    let located = try #require(try options.loadLocatedProjectSettings(currentDirectory: callerDir))
    #expect(located.projectRoot.path == targetDir.path)
    #expect(located.settings.agent?.image == "target:right")
    #expect(located.settings.agent?.cpus == 6)

    let resolved = options.resolveWorkspaceAndSubdirectory(
      located: located, currentDirectory: callerDir, homeDirectory: fakeHome)
    #expect(resolved.workspace.path == targetDir.path)
    #expect(resolved.workingSubdirectory == nil)
  }

  @Test("Explicit --workspace pointing at a monorepo subdirectory does not widen workspace mount")
  func explicitSubdirectoryWorkspaceDoesNotWiden() throws {
    let root = try makeTempDir()
    defer { try? FileManager.default.removeItem(at: root) }

    let monorepo = root.appendingPathComponent("Time_sentinel_monorepo")
    let subproject = monorepo.appendingPathComponent("Time_sentinel_iOS")
    let fakeHome = root.appendingPathComponent("home")
    try FileManager.default.createDirectory(at: subproject, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: fakeHome, withIntermediateDirectories: true)

    try writeSettings(#"{"agent":{"image":"monorepo:image"}}"#, in: monorepo)

    let options = try SharedOptions.parse(["--workspace", subproject.path])
    let located = try #require(try options.loadLocatedProjectSettings(currentDirectory: root))
    #expect(located.projectRoot.path == monorepo.path)
    #expect(located.settings.agent?.image == "monorepo:image")

    let resolved = options.resolveWorkspaceAndSubdirectory(
      located: located, currentDirectory: root, homeDirectory: fakeHome)
    #expect(resolved.workspace.path == subproject.path)
    #expect(resolved.workingSubdirectory == nil)
  }

  @Test("Subdirectory invocation anchors workspace to ancestor projectRoot and preserves relative cwd")
  func monorepoSubdirectoryAnchorsToProjectRoot() throws {
    let root = try makeTempDir()
    defer { try? FileManager.default.removeItem(at: root) }

    let monorepo = root.appendingPathComponent("Time_sentinel_monorepo")
    let subproject = monorepo.appendingPathComponent("Time_sentinel_iOS")
    let sharedTools = root.appendingPathComponent("shared-tools")
    let localExtra = subproject.appendingPathComponent("local-extra")
    let fakeHome = root.appendingPathComponent("home")
    for dir in [subproject, sharedTools, localExtra, fakeHome] {
      try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    try writeSettings(
      #"{"agent":{"image":"monorepo:v1","additionalMounts":["../shared-tools"]}}"#,
      in: monorepo)

    let options = try SharedOptions.parse(["--additional-mount", "local-extra"])
    let located = try #require(
      try options.loadLocatedProjectSettings(currentDirectory: subproject))
    #expect(located.projectRoot.path == monorepo.path)

    let resolved = options.resolveWorkspaceAndSubdirectory(
      located: located, currentDirectory: subproject, homeDirectory: fakeHome)
    #expect(resolved.workspace.path == monorepo.path)
    #expect(resolved.workingSubdirectory == "Time_sentinel_iOS")

    let mounts = options.resolveAdditionalMounts(
      projectSettings: located.settings,
      projectRoot: located.projectRoot,
      currentDirectory: subproject,
      homeDirectory: fakeHome)
    #expect(mounts.map(\.path) == [localExtra.path, sharedTools.path])

    let atRoot = options.resolveWorkspaceAndSubdirectory(
      located: located, currentDirectory: monorepo, homeDirectory: fakeHome)
    #expect(atRoot.workspace.path == monorepo.path)
    #expect(atRoot.workingSubdirectory == nil)
  }

  @Test("Home directory .agentc/settings.json never widens workspace or rebases relative mounts to HOME")
  func homeSettingsNeverMountHomeDirectory() throws {
    let root = try makeTempDir()
    defer { try? FileManager.default.removeItem(at: root) }

    let fakeHome = root.appendingPathComponent("home")
    let scratchProject = fakeHome.appendingPathComponent("Desktop/scratch")
    try FileManager.default.createDirectory(at: scratchProject, withIntermediateDirectories: true)

    try writeSettings(
      #"{"agent":{"image":"user-default:latest","additionalMounts":["relative-mount"]}}"#,
      in: fakeHome)

    let options = try SharedOptions.parse([])
    let located = try #require(
      try options.loadLocatedProjectSettings(currentDirectory: scratchProject))
    #expect(located.projectRoot.path == fakeHome.path)
    #expect(located.settings.agent?.image == "user-default:latest")

    let resolved = options.resolveWorkspaceAndSubdirectory(
      located: located, currentDirectory: scratchProject, homeDirectory: fakeHome)
    #expect(resolved.workspace.path == scratchProject.path)
    #expect(resolved.workingSubdirectory == nil)

    let mounts = options.resolveAdditionalMounts(
      projectSettings: located.settings,
      projectRoot: located.projectRoot,
      currentDirectory: scratchProject,
      homeDirectory: fakeHome)
    #expect(mounts.map(\.path) == [scratchProject.appendingPathComponent("relative-mount").path])
  }

  @Test("Explicit --agentc-folder does not widen workspace to settings folder parent")
  func explicitAgentcFolderDoesNotWidenWorkspace() throws {
    let root = try makeTempDir()
    defer { try? FileManager.default.removeItem(at: root) }

    let parent = root.appendingPathComponent("parent")
    let child = parent.appendingPathComponent("child")
    let customFolder = parent.appendingPathComponent("custom-agentc")
    let fakeHome = root.appendingPathComponent("home")
    for dir in [child, customFolder, fakeHome] {
      try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    try writeSettings(#"{"agent":{"image":"custom:v1"}}"#, in: parent, folder: "custom-agentc")

    let options = try SharedOptions.parse(["--agentc-folder", customFolder.path])
    let located = try #require(try options.loadLocatedProjectSettings(currentDirectory: child))
    #expect(located.settings.agent?.image == "custom:v1")

    let resolved = options.resolveWorkspaceAndSubdirectory(
      located: located, currentDirectory: child, homeDirectory: fakeHome)
    #expect(resolved.workspace.path == child.path)
    #expect(resolved.workingSubdirectory == nil)
  }

  @Test("Tilde-prefixed additionalMounts (including Unicode folder names from UI picker) expand against homeDirectory instead of projectRoot")
  func tildeAdditionalMountsExpandToHomeDirectory() throws {
    let root = try makeTempDir()
    defer { try? FileManager.default.removeItem(at: root) }

    let fakeHome = root.appendingPathComponent("Users/jimmy")
    let projectRoot = fakeHome.appendingPathComponent("Desktop/HTX/Time_sentinel_monorepo")
    let downloadsUnicode = fakeHome.appendingPathComponent("Downloads/星座档案-9语种")
    for dir in [projectRoot, downloadsUnicode] {
      try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    try writeSettings(
      #"{"agent":{"additionalMounts":["~/Downloads/星座档案-9语种"]}}"#,
      in: projectRoot
    )

    let options = try SharedOptions.parse(["--additional-mount", "~/Downloads/星座档案-9语种"])
    let located = try #require(
      try options.loadLocatedProjectSettings(currentDirectory: projectRoot)
    )
    let mounts = options.resolveAdditionalMounts(
      projectSettings: located.settings,
      projectRoot: located.projectRoot,
      currentDirectory: projectRoot,
      homeDirectory: fakeHome
    )
    #expect(mounts.map(\.path) == [downloadsUnicode.path, downloadsUnicode.path])
  }
}
