import AgentIsolation
import Foundation
import Testing

#if canImport(FoundationNetworking)
  import FoundationNetworking
#endif

@testable import agentc

@Suite("UI Server & Command")
struct UIServerTests {
  @Test("Parses agentc ui CLI options")
  func parseCLIOptions() throws {
    let defaultCmd = try #require(AgentcCommand.parseAsRoot(["ui"]) as? UICommand)
    #expect(defaultCmd.port == 0)
    #expect(!defaultCmd.noOpen)
    #expect(defaultCmd.workspace == nil)
    #expect(defaultCmd.profilesDir == nil)
    #expect(defaultCmd.configurationsDir == nil)

    let configured = try #require(
      AgentcCommand.parseAsRoot([
        "ui",
        "--port", "8765",
        "--no-open",
        "--workspace", "/tmp/my-workspace",
        "--profiles-dir", "/tmp/my-profiles",
        "--configurations-dir", "/tmp/my-configs",
        "--runtime", "docker",
      ]) as? UICommand)
    #expect(configured.port == 8765)
    #expect(configured.noOpen)
    #expect(configured.workspace == "/tmp/my-workspace")
    #expect(configured.profilesDir == "/tmp/my-profiles")
    #expect(configured.configurationsDir == "/tmp/my-configs")
    #expect(configured.runtime == .docker)
  }

  @Test("UIRoute.parse matches all routes, decodes profile names, and handles mismatches")
  func routeParsing() {
    #expect(UIRoute.parse(method: .GET, uri: "/") == .matched(.index))
    #expect(UIRoute.parse(method: .POST, uri: "/") == .methodNotAllowed)

    #expect(UIRoute.parse(method: .GET, uri: "/api/overview") == .matched(.overview))
    #expect(UIRoute.parse(method: .DELETE, uri: "/api/overview") == .methodNotAllowed)

    #expect(UIRoute.parse(method: .GET, uri: "/api/workspaces") == .matched(.listWorkspaces))
    #expect(UIRoute.parse(method: .POST, uri: "/api/workspaces") == .methodNotAllowed)
    #expect(
      UIRoute.parse(method: .POST, uri: "/api/workspaces/select") == .matched(.selectWorkspace))
    #expect(UIRoute.parse(method: .GET, uri: "/api/workspaces/select") == .methodNotAllowed)
    #expect(UIRoute.parse(method: .POST, uri: "/api/workspaces/pick") == .matched(.pickWorkspace))
    #expect(UIRoute.parse(method: .GET, uri: "/api/workspaces/pick") == .methodNotAllowed)

    #expect(UIRoute.parse(method: .GET, uri: "/api/terminals") == .matched(.listTerminals))
    #expect(UIRoute.parse(method: .POST, uri: "/api/terminals") == .methodNotAllowed)
    #expect(
      UIRoute.parse(method: .POST, uri: "/api/terminals/select") == .matched(.selectTerminal))
    #expect(UIRoute.parse(method: .GET, uri: "/api/terminals/select") == .methodNotAllowed)

    #expect(UIRoute.parse(method: .GET, uri: "/api/profiles") == .matched(.listProfiles))
    #expect(UIRoute.parse(method: .POST, uri: "/api/profiles") == .matched(.createProfile))
    #expect(UIRoute.parse(method: .DELETE, uri: "/api/profiles") == .methodNotAllowed)

    #expect(
      UIRoute.parse(method: .DELETE, uri: "/api/profiles/my%20work%20profile")
        == .matched(.deleteProfile("my work profile")))
    #expect(UIRoute.parse(method: .GET, uri: "/api/profiles/work") == .methodNotAllowed)
    #expect(UIRoute.parse(method: .DELETE, uri: "/api/profiles/a/b") == .notFound)

    #expect(UIRoute.parse(method: .GET, uri: "/api/configs") == .matched(.getConfigs))
    #expect(UIRoute.parse(method: .POST, uri: "/api/configs/update") == .matched(.updateConfigs))
    #expect(UIRoute.parse(method: .GET, uri: "/api/configs/update") == .methodNotAllowed)

    #expect(UIRoute.parse(method: .GET, uri: "/api/images") == .matched(.listImages))
    #expect(UIRoute.parse(method: .DELETE, uri: "/api/images") == .matched(.deleteImage))
    #expect(UIRoute.parse(method: .PUT, uri: "/api/images") == .methodNotAllowed)

    #expect(UIRoute.parse(method: .GET, uri: "/api/project") == .matched(.getProject(workspace: nil)))
    #expect(
      UIRoute.parse(method: .GET, uri: "/api/project?path=%2Ftmp%2Fproj")
        == .matched(.getProject(workspace: "/tmp/proj")))
    #expect(UIRoute.parse(method: .PUT, uri: "/api/project") == .matched(.saveProject))
    #expect(UIRoute.parse(method: .DELETE, uri: "/api/project") == .methodNotAllowed)

    #expect(UIRoute.parse(method: .POST, uri: "/api/launch") == .matched(.launch))
    #expect(UIRoute.parse(method: .GET, uri: "/api/launch") == .methodNotAllowed)

    #expect(UIRoute.parse(method: .POST, uri: "/api/reveal") == .matched(.reveal))
    #expect(UIRoute.parse(method: .GET, uri: "/api/reveal") == .methodNotAllowed)

    #expect(UIRoute.parse(method: .GET, uri: "/api/unknown") == .notFound)
    #expect(UIRoute.parse(method: .GET, uri: "/does-not-exist") == .notFound)
  }

  @Test("GET / serves API-only JSON status with no-store header")
  func indexServesAPIStatus() async throws {
    let env = try TestEnvironment()
    defer { env.cleanup() }

    let (data, response) = try await env.request(path: "/", includeToken: false)
    #expect(response.statusCode == 200)
    #expect(response.value(forHTTPHeaderField: "Cache-Control") == "no-store")
    let contentType = response.value(forHTTPHeaderField: "Content-Type") ?? ""
    #expect(contentType.contains("application/json"))

    let body = String(decoding: data, as: UTF8.self)
    #expect(body.contains(#""mode":"api-only""#))
  }

  @Test("/api/overview rejects missing or wrong token with 403 and succeeds with valid token")
  func overviewAuthAndPayload() async throws {
    let env = try TestEnvironment()
    defer { env.cleanup() }

    let (_, missingTokenResp) = try await env.request(path: "/api/overview", includeToken: false)
    #expect(missingTokenResp.statusCode == 403)

    let (_, wrongTokenResp) = try await env.request(
      path: "/api/overview", tokenOverride: "00000000000000000000000000000000")
    #expect(wrongTokenResp.statusCode == 403)

    let (data, okResp) = try await env.request(path: "/api/overview")
    #expect(okResp.statusCode == 200)
    #expect(okResp.value(forHTTPHeaderField: "Cache-Control") == "no-store")

    let overview = try JSONDecoder().decode(OverviewResponse.self, from: data)
    #expect(overview.workspacePath == env.workspaceDir.path)
    #expect(overview.profilesDir == env.profilesDir.path)
    #expect(overview.configurationsDir == env.configsDir.path)
    #expect(overview.profileCount == 0)
    #expect(!overview.hasProjectSettings)
    #expect(overview.terminals.contains(where: { $0.id == "copy" && $0.installed }))
    #expect(overview.terminals.contains(where: { $0.id == overview.selectedTerminal }))
  }

  @Test("/api/profiles lists temp profiles and DELETE removes or returns 404")
  func profilesListAndDelete() async throws {
    let env = try TestEnvironment()
    defer { env.cleanup() }

    let workHome = env.profilesDir.appendingPathComponent("work/home")
    let personalHome = env.profilesDir.appendingPathComponent("personal/home")
    try FileManager.default.createDirectory(at: workHome, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: personalHome, withIntermediateDirectories: true)
    try Data("hello".utf8).write(to: workHome.appendingPathComponent("note.txt"))

    let (listData, listResp) = try await env.request(path: "/api/profiles")
    #expect(listResp.statusCode == 200)
    let listed = try JSONDecoder().decode(ProfilesResponse.self, from: listData)
    #expect(listed.profiles.map(\.name) == ["personal", "work"])
    let work = try #require(listed.profiles.first(where: { $0.name == "work" }))
    #expect(work.homeDirectoryExists)
    #expect(work.sizeBytes >= 5)

    let (delData, delResp) = try await env.request(method: "DELETE", path: "/api/profiles/work")
    #expect(delResp.statusCode == 200)
    let afterDelete = try JSONDecoder().decode(ProfilesResponse.self, from: delData)
    #expect(afterDelete.profiles.map(\.name) == ["personal"])

    let (_, missingResp) = try await env.request(method: "DELETE", path: "/api/profiles/nonexistent")
    #expect(missingResp.statusCode == 404)
  }

  @Test("/api/project reads defaults, validates, saves settings.json, and rejects invalid hostname")
  func projectSettingsLifecycle() async throws {
    let env = try TestEnvironment()
    defer { env.cleanup() }

    let (initialData, initialResp) = try await env.request(path: "/api/project")
    #expect(initialResp.statusCode == 200)
    let initial = try JSONDecoder().decode(ProjectSettingsResponse.self, from: initialData)
    #expect(!initial.exists)
    #expect(initial.rawJSON == "{}")
    #expect(initial.commandPreview == "agentc run")

    let newSettings = ProjectSettings(
      agent: .init(
        image: "ghcr.io/jimmyrogue/agentc:latest",
        hostname: "dev-box",
        timezone: "America/Los_Angeles",
        locale: "en_US.UTF-8",
        profile: "work",
        mountPathScheme: .workspace,
        excludes: ["node_modules"],
        configurations: ["claude", "codex"],
        environment: ["FOO": "bar"],
        socks5Proxy: "socks5://127.0.0.1:1080",
        socks5Dns: "1.1.1.1:53",
        cpus: 8,
        memoryMiB: 8192
      ),
      docker: .init(runtime: "runsc")
    )
    let savePayload = try JSONEncoder().encode(
      SaveProjectSettingsRequest(workspacePath: nil, settings: newSettings))

    let (savedData, saveResp) = try await env.request(
      method: "PUT", path: "/api/project", body: savePayload)
    #expect(saveResp.statusCode == 200)
    let saved = try JSONDecoder().decode(ProjectSettingsResponse.self, from: savedData)
    #expect(saved.exists)
    #expect(saved.rawJSON.contains("\"hostname\" : \"dev-box\""))
    #expect(saved.settings.agent?.hostname == "dev-box")
    #expect(saved.settings.agent?.cpus == 8)
    #expect(saved.settings.agent?.memoryMiB == 8192)
    #expect(saved.settings.docker?.runtime == "runsc")
    #expect(saved.commandPreview.contains("-c claude,codex"))
    #expect(saved.commandPreview.contains("-p work"))
    #expect(saved.commandPreview.contains("--cpus 8"))
    #expect(saved.commandPreview.contains("--memory-mib 8192"))

    let (reloadedData, reloadedResp) = try await env.request(path: "/api/project")
    #expect(reloadedResp.statusCode == 200)
    let reloaded = try JSONDecoder().decode(ProjectSettingsResponse.self, from: reloadedData)
    #expect(reloaded.exists)
    #expect(reloaded.settings.agent?.hostname == "dev-box")
    #expect(reloaded.settings.agent?.environment == ["FOO": "bar"])

    let invalidSettings = ProjectSettings(agent: .init(hostname: "-bad host!"))
    let invalidPayload = try JSONEncoder().encode(
      SaveProjectSettingsRequest(workspacePath: nil, settings: invalidSettings))
    let (errData, errResp) = try await env.request(
      method: "PUT", path: "/api/project", body: invalidPayload)
    #expect(errResp.statusCode == 400)
    let apiErr = try JSONDecoder().decode(APIErrorResponse.self, from: errData)
    #expect(apiErr.error.contains("Invalid hostname"))
  }

  @Test("/api/configs reports not_cloned for an empty configurations directory")
  func configsNotCloned() async throws {
    let env = try TestEnvironment()
    defer { env.cleanup() }

    let (data, resp) = try await env.request(path: "/api/configs")
    #expect(resp.statusCode == 200)
    let configs = try JSONDecoder().decode(ConfigRepoResponse.self, from: data)
    #expect(!configs.isCloned)
    #expect(configs.freshness == "not_cloned")
    #expect(configs.availableConfigurations.isEmpty)
    #expect(configs.configurations.isEmpty)
  }

  @Test("/api/workspaces lists, switches, persists recent workspaces, and rejects missing dirs")
  func workspacesLifecycle() async throws {
    let env = try TestEnvironment()
    defer { env.cleanup() }

    let secondWorkspace = env.root.appendingPathComponent("workspace-two", isDirectory: true)
    try FileManager.default.createDirectory(at: secondWorkspace, withIntermediateDirectories: true)

    let (initialData, initialResp) = try await env.request(path: "/api/workspaces")
    #expect(initialResp.statusCode == 200)
    let initial = try JSONDecoder().decode(WorkspacesResponse.self, from: initialData)
    #expect(initial.currentWorkspace == env.workspaceDir.path)
    #expect(initial.recentWorkspaces == [env.workspaceDir.path])
    #expect(!initial.canPickFolder)

    let selectPayload = try JSONEncoder().encode(
      SelectWorkspaceRequest(path: secondWorkspace.path))
    let (selectData, selectResp) = try await env.request(
      method: "POST", path: "/api/workspaces/select", body: selectPayload)
    #expect(selectResp.statusCode == 200)
    let selected = try JSONDecoder().decode(WorkspacesResponse.self, from: selectData)
    #expect(selected.currentWorkspace == secondWorkspace.path)
    #expect(selected.recentWorkspaces == [secondWorkspace.path, env.workspaceDir.path])

    let stateData = try Data(contentsOf: env.uiStateFile)
    let persisted = try JSONDecoder().decode(UIPersistedState.self, from: stateData)
    #expect(persisted.recentWorkspaces == [secondWorkspace.path, env.workspaceDir.path])

    let (overviewData, overviewResp) = try await env.request(path: "/api/overview")
    #expect(overviewResp.statusCode == 200)
    let overview = try JSONDecoder().decode(OverviewResponse.self, from: overviewData)
    #expect(overview.workspacePath == secondWorkspace.path)

    let missingPayload = try JSONEncoder().encode(
      SelectWorkspaceRequest(path: env.root.appendingPathComponent("does-not-exist").path))
    let (_, missingResp) = try await env.request(
      method: "POST", path: "/api/workspaces/select", body: missingPayload)
    #expect(missingResp.statusCode == 400)

    let (_, pickResp) = try await env.request(method: "POST", path: "/api/workspaces/pick")
    #expect(pickResp.statusCode == 501)
  }

  @Test("POST /api/profiles creates a profile, rejects duplicates with 409, and rejects invalid names with 400")
  func profilesCreateValidation() async throws {
    let env = try TestEnvironment()
    defer { env.cleanup() }

    let createPayload = try JSONEncoder().encode(CreateProfileRequest(name: "dev"))
    let (createdData, createdResp) = try await env.request(
      method: "POST", path: "/api/profiles", body: createPayload)
    #expect(createdResp.statusCode == 200)
    let created = try JSONDecoder().decode(ProfilesResponse.self, from: createdData)
    #expect(created.profiles.map(\.name) == ["dev"])
    let dev = try #require(created.profiles.first(where: { $0.name == "dev" }))
    #expect(dev.homeDirectoryExists)

    let (_, dupResp) = try await env.request(
      method: "POST", path: "/api/profiles", body: createPayload)
    #expect(dupResp.statusCode == 409)

    for badName in ["", "   ", ".", "..", ".hidden", "foo/bar", "foo\\bar"] {
      let badPayload = try JSONEncoder().encode(CreateProfileRequest(name: badName))
      let (_, badResp) = try await env.request(
        method: "POST", path: "/api/profiles", body: badPayload)
      #expect(badResp.statusCode == 400)
    }
  }

  @Test("/api/reveal rejects paths outside workspace, profiles, and configurations with 403")
  func revealBoundaryEnforcement() async throws {
    let env = try TestEnvironment()
    defer { env.cleanup() }

    let outsideDir = env.root.appendingPathComponent("outside", isDirectory: true)
    try FileManager.default.createDirectory(at: outsideDir, withIntermediateDirectories: true)

    let payload = try JSONEncoder().encode(RevealRequest(path: outsideDir.path))
    let (_, resp) = try await env.request(method: "POST", path: "/api/reveal", body: payload)
    #expect(resp.statusCode == 403)

    let etcPayload = try JSONEncoder().encode(RevealRequest(path: "/etc/hosts"))
    let (_, etcResp) = try await env.request(method: "POST", path: "/api/reveal", body: etcPayload)
    #expect(etcResp.statusCode == 403)
  }

  @Test("/api/configs parses ConfigurationItem metadata and interactive agent classification")
  func configsParsesMetadata() async throws {
    let env = try TestEnvironment()
    defer { env.cleanup() }

    let claudeDir = env.configsDir.appendingPathComponent("claude", isDirectory: true)
    try FileManager.default.createDirectory(at: claudeDir, withIntermediateDirectories: true)
    let claudeSettings = """
      {
        "dependsOn": ["base", "node24"],
        "additionalMounts": ["~/.claude.json"],
        "entrypoint": ["claude"]
      }
      """
    try Data(claudeSettings.utf8).write(to: claudeDir.appendingPathComponent("settings.json"))

    let claudeAcpDir = env.configsDir.appendingPathComponent("claude-acp", isDirectory: true)
    try FileManager.default.createDirectory(at: claudeAcpDir, withIntermediateDirectories: true)
    let claudeAcpSettings = """
      {
        "dependsOn": ["claude"],
        "entrypoint": ["claude-code-acp"]
      }
      """
    try Data(claudeAcpSettings.utf8).write(
      to: claudeAcpDir.appendingPathComponent("settings.json"))

    let node24Dir = env.configsDir.appendingPathComponent("node24", isDirectory: true)
    try FileManager.default.createDirectory(at: node24Dir, withIntermediateDirectories: true)
    try Data("{}".utf8).write(to: node24Dir.appendingPathComponent("settings.json"))

    let (data, resp) = try await env.request(path: "/api/configs")
    #expect(resp.statusCode == 200)
    let configs = try JSONDecoder().decode(ConfigRepoResponse.self, from: data)
    #expect(configs.availableConfigurations == ["claude", "claude-acp", "node24"])
    #expect(
      configs.configurations == [
        ConfigurationItem(
          name: "claude",
          dependsOn: ["base", "node24"],
          additionalMounts: ["~/.claude.json"],
          hasEntrypoint: true,
          isInteractiveAgent: true
        ),
        ConfigurationItem(
          name: "claude-acp",
          dependsOn: ["claude"],
          additionalMounts: [],
          hasEntrypoint: true,
          isInteractiveAgent: false
        ),
        ConfigurationItem(
          name: "node24",
          dependsOn: [],
          additionalMounts: [],
          hasEntrypoint: false,
          isInteractiveAgent: false
        ),
      ])
  }

  @Test("/api/project reports missing_mount and missing_bootstrap preflight issues until resolved")
  func projectPreflightIssues() async throws {
    let env = try TestEnvironment()
    defer { env.cleanup() }

    let missingMountRaw = "../does-not-exist-dir"
    let missingBootstrapRaw = "./scripts/custom-bootstrap.sh"
    let expectedMountPath = env.workspaceDir
      .appendingPathComponent(missingMountRaw)
      .standardizedFileURL
      .path
    let expectedBootstrapPath = env.workspaceDir
      .appendingPathComponent(missingBootstrapRaw)
      .standardizedFileURL
      .path

    let settingsWithMissingPaths = ProjectSettings(
      agent: .init(
        additionalMounts: [missingMountRaw],
        bootstrap: missingBootstrapRaw
      )
    )
    let savePayload = try JSONEncoder().encode(
      SaveProjectSettingsRequest(workspacePath: nil, settings: settingsWithMissingPaths))
    let (savedData, saveResp) = try await env.request(
      method: "PUT", path: "/api/project", body: savePayload)
    #expect(saveResp.statusCode == 200)
    let saved = try JSONDecoder().decode(ProjectSettingsResponse.self, from: savedData)
    #expect(
      saved.issues == [
        ProjectIssue(
          kind: "missing_mount",
          rawValue: missingMountRaw,
          resolvedPath: expectedMountPath
        ),
        ProjectIssue(
          kind: "missing_bootstrap",
          rawValue: missingBootstrapRaw,
          resolvedPath: expectedBootstrapPath
        ),
      ])

    try FileManager.default.createDirectory(
      at: URL(fileURLWithPath: expectedMountPath),
      withIntermediateDirectories: true
    )
    let (afterMountData, afterMountResp) = try await env.request(path: "/api/project")
    #expect(afterMountResp.statusCode == 200)
    let afterMount = try JSONDecoder().decode(ProjectSettingsResponse.self, from: afterMountData)
    #expect(
      afterMount.issues == [
        ProjectIssue(
          kind: "missing_bootstrap",
          rawValue: missingBootstrapRaw,
          resolvedPath: expectedBootstrapPath
        )
      ])

    let cleanSettings = ProjectSettings(agent: .init(additionalMounts: [missingMountRaw]))
    let cleanPayload = try JSONEncoder().encode(
      SaveProjectSettingsRequest(workspacePath: nil, settings: cleanSettings))
    let (cleanData, cleanResp) = try await env.request(
      method: "PUT", path: "/api/project", body: cleanPayload)
    #expect(cleanResp.statusCode == 200)
    let clean = try JSONDecoder().decode(ProjectSettingsResponse.self, from: cleanData)
    #expect(clean.issues.isEmpty)
  }

  @Test("/api/terminals lists, persists selection backwards-compatibly, and launches in copy mode")
  func terminalsSelectionAndCopyLaunch() async throws {
    let env = try TestEnvironment()
    defer { env.cleanup() }

    let legacyJSON = """
      {
        "recentWorkspaces": ["\(env.workspaceDir.path)"]
      }
      """
    try Data(legacyJSON.utf8).write(to: env.uiStateFile)

    let (listData, listResp) = try await env.request(path: "/api/terminals")
    #expect(listResp.statusCode == 200)
    let initial = try JSONDecoder().decode(TerminalsResponse.self, from: listData)
    #expect(initial.terminals.contains(where: { $0.id == "copy" && $0.installed }))
    #expect(initial.terminals.contains(where: { $0.id == initial.selectedTerminal }))

    let invalidPayload = try JSONEncoder().encode(SelectTerminalRequest(id: "not-a-real-terminal"))
    let (_, invalidResp) = try await env.request(
      method: "POST", path: "/api/terminals/select", body: invalidPayload)
    #expect(invalidResp.statusCode == 400)

    let selectCopyPayload = try JSONEncoder().encode(SelectTerminalRequest(id: "copy"))
    let (selectedData, selectResp) = try await env.request(
      method: "POST", path: "/api/terminals/select", body: selectCopyPayload)
    #expect(selectResp.statusCode == 200)
    let selected = try JSONDecoder().decode(TerminalsResponse.self, from: selectedData)
    #expect(selected.selectedTerminal == "copy")

    let persistedData = try Data(contentsOf: env.uiStateFile)
    let persistedState = try JSONDecoder().decode(UIPersistedState.self, from: persistedData)
    #expect(persistedState.preferredTerminal == "copy")
    #expect(persistedState.recentWorkspaces == [env.workspaceDir.path])

    let launchPayload = try JSONEncoder().encode(
      LaunchRequest(mode: "run", configurations: "claude", terminal: "copy"))
    let (launchData, launchResp) = try await env.request(
      method: "POST", path: "/api/launch", body: launchPayload)
    #expect(launchResp.statusCode == 200)
    let launched = try JSONDecoder().decode(LaunchResponse.self, from: launchData)
    #expect(!launched.launched)
    #expect(launched.copyOnly)
    #expect(launched.terminalId == "copy")
    #expect(launched.command.contains("cd "))
    #expect(launched.command.contains(env.workspaceDir.path))
    #expect(launched.command.hasSuffix(" run -c claude"))

    let defaultLaunchPayload = try JSONEncoder().encode(LaunchRequest(mode: "sh"))
    let (shData, shResp) = try await env.request(
      method: "POST", path: "/api/launch", body: defaultLaunchPayload)
    #expect(shResp.statusCode == 200)
    let shLaunch = try JSONDecoder().decode(LaunchResponse.self, from: shData)
    #expect(!shLaunch.launched)
    #expect(shLaunch.copyOnly)
    #expect(shLaunch.terminalId == "copy")
    #expect(shLaunch.command.hasSuffix(" sh"))
  }

  @Test("TelemetryStore parses DNS question names and aggregates monitor snapshot")
  func telemetryAndMonitorEndpoint() async throws {
    let env = try TestEnvironment()
    defer { env.cleanup() }

    let dnsPacket: [UInt8] = [
      0x12, 0x34, 0x01, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
      3, 0x61, 0x70, 0x69,
      9, 0x61, 0x6e, 0x74, 0x68, 0x72, 0x6f, 0x70, 0x69, 0x63,
      3, 0x63, 0x6f, 0x6d,
      0x00, 0x00, 0x01, 0x00, 0x01,
    ]
    #expect(TelemetryStore.parseDNSQuestionName(dnsPacket) == "api.anthropic.com")

    env.telemetryStore.recordSessionStart(
      TelemetrySessionRecord(
        sessionId: "sess-live-1",
        pid: getpid(),
        mode: "run",
        workspacePath: env.workspaceDir.path,
        workspaceName: env.workspaceDir.lastPathComponent,
        profile: "default",
        configurations: ["claude"],
        primaryAgent: "claude",
        image: "ghcr.io/jimmyrogue/agentc:latest",
        runtime: "apple-container"
      )
    )
    env.telemetryStore.recordEvent(
      TelemetryEvent(
        sessionId: "sess-live-1",
        workspacePath: env.workspaceDir.path,
        kind: .mcp,
        title: "memory_search",
        method: "tools/call",
        toolName: "memory_search",
        durationMs: 42,
        ok: true
      )
    )
    env.telemetryStore.recordEvent(
      TelemetryEvent(
        sessionId: "sess-live-1",
        workspacePath: env.workspaceDir.path,
        kind: .dns,
        title: "api.anthropic.com",
        host: "api.anthropic.com",
        port: 53,
        ok: true
      )
    )

    let claudeProjectDir = env.profilesDir
      .appendingPathComponent("default/home/.claude/projects/demo", isDirectory: true)
    try FileManager.default.createDirectory(at: claudeProjectDir, withIntermediateDirectories: true)
    let nowIso = ISO8601DateFormatter().string(from: Date())
    let claudeJSONL = """
      {"timestamp":"\(nowIso)","cwd":"\(env.workspaceDir.path)","message":{"id":"msg_1","model":"claude-sonnet-4-6","usage":{"input_tokens":1200,"output_tokens":300,"cache_read_input_tokens":500,"cache_creation_input_tokens":100},"content":[{"type":"tool_use","name":"Skill","input":{"skill":"ui"}},{"type":"tool_use","name":"mcp__context7__query-docs","input":{}}]}}
      {"timestamp":"\(nowIso)","cwd":"\(env.workspaceDir.path)","message":{"content":[{"type":"tool_result","is_error":true,"content":"Permission denied"}]}}
      """
    try claudeJSONL.write(
      to: claudeProjectDir.appendingPathComponent("session.jsonl"),
      atomically: true,
      encoding: .utf8
    )

    let (data, resp) = try await env.request(path: "/api/monitor?window=24h")
    #expect(resp.statusCode == 200)
    let monitor = try JSONDecoder().decode(MonitorResponse.self, from: data)
    #expect(monitor.totals.runningSessions == 1)
    #expect(monitor.totals.inputTokens == 1200)
    #expect(monitor.totals.outputTokens == 300)
    #expect(monitor.totals.totalTokens == 2100)
    #expect(monitor.totals.estimatedCostUSD > 0)
    #expect(monitor.totals.skillCalls == 1)
    #expect(monitor.totals.mcpCalls == 2)
    #expect(monitor.totals.networkRequests == 1)
    #expect(monitor.totals.errorCount == 1)
    #expect(monitor.skills.first?.name == "ui")
    #expect(monitor.domains.first?.host == "api.anthropic.com")
    #expect(monitor.errors.first?.detail?.contains("Permission denied") == true)

    let (wsData, wsResp) = try await env.request(path: "/api/workspaces")
    #expect(wsResp.statusCode == 200)
    let wsPayload = try JSONDecoder().decode(WorkspacesResponse.self, from: wsData)
    #expect(wsPayload.runningWorkspaces.contains(env.workspaceDir.path))

    let (setupData, setupResp) = try await env.request(path: "/api/setup")
    #expect(setupResp.statusCode == 200)
    let setupPayload = try JSONDecoder().decode(SetupStatusResponse.self, from: setupData)
    #expect(setupPayload.items.contains(where: { $0.id == "bootstrap" }))
    #expect(setupPayload.items.contains(where: { $0.id == "presets" && !$0.installed }))

    let importBody = try JSONEncoder().encode(
      ImportProxyRequest(
        sourceInput: "vless://11111111-1111-1111-1111-111111111111@example.com:443?security=tls&sni=example.com#US-Node\nss://YWVzLTI1Ni1nY206cGFzc3dvcmQ=@1.2.3.4:8388#JP-Node",
        landingProxy: nil
      )
    )
    let (impData, impResp) = try await env.request(
      method: "POST", path: "/api/proxy/import", body: importBody
    )
    #expect(impResp.statusCode == 200)
    let imported = try JSONDecoder().decode(VMProxyStatusResponse.self, from: impData)
    #expect(imported.enabled)
    #expect(imported.nodes.count == 2)
    #expect(imported.selectedNode == "US-Node")

    let updateBody = try JSONEncoder().encode(
      UpdateProxyRequest(enabled: true, selectedNode: "JP-Node", landingProxy: "socks5://u:p@5.6.7.8:1080")
    )
    let (updData, updResp) = try await env.request(
      method: "PUT", path: "/api/proxy", body: updateBody
    )
    #expect(updResp.statusCode == 200)
    let updated = try JSONDecoder().decode(VMProxyStatusResponse.self, from: updData)
    #expect(updated.selectedNode == "JP-Node")
    #expect(updated.landingProxy == "socks5://u:p@5.6.7.8:1080")
  }

  @Test("UITelemetry snapshot cache accelerates unchanged polls and invalidates on mark updates")
  func testTelemetrySnapshotCacheAndInvalidation() throws {
    let env = try TestEnvironment()
    defer { env.cleanup() }

    let claudeDir = env.profilesDir
      .appendingPathComponent("default/home/.claude/projects/demo", isDirectory: true)
    try FileManager.default.createDirectory(at: claudeDir, withIntermediateDirectories: true)

    let nowISO = ISO8601DateFormatter().string(from: Date())
    let sampleLine =
      #"{"timestamp":"\#(nowISO)","cwd":"\#(env.workspaceDir.path)","type":"assistant","message":{"model":"claude-sonnet-4-5","usage":{"input_tokens":120,"output_tokens":45,"cache_read_input_tokens":300,"cache_creation_input_tokens":0},"content":[{"type":"tool_use","name":"Read","input":{"file_path":"a.swift"}}]}}"#
    let fileContent = Array(repeating: sampleLine, count: 200).joined(separator: "\n") + "\n"
    for i in 0..<25 {
      try fileContent.write(
        to: claudeDir.appendingPathComponent("session-\(i).jsonl"),
        atomically: true,
        encoding: .utf8
      )
    }

    try FileManager.default.createDirectory(
      at: env.telemetryStore.baseDirectory,
      withIntermediateDirectories: true
    )
    let otelLine =
      #"{"path":"/v1/logs","payload":{"resourceLogs":[{"scopeLogs":[{"logRecords":[{"attributes":[{"key":"event.name","value":{"stringValue":"claude_code.api_request"}}],"body":{"stringValue":"claude_code.api_request"}}]}]}]},"sessionId":"s1","ts":"\#(nowISO)","workspacePath":"\#(env.workspaceDir.path)"}"#
      + "\n"
    try otelLine.write(
      to: env.telemetryStore.baseDirectory.appendingPathComponent("otel-raw.jsonl"),
      atomically: true,
      encoding: .utf8
    )

    UITelemetry.invalidateSnapshotCache()
    let clock = ContinuousClock()
    var coldSnapshot: MonitorResponse?
    let coldDuration = clock.measure {
      coldSnapshot = UITelemetry.buildSnapshot(
        profilesDir: env.profilesDir,
        store: env.telemetryStore,
        window: "24h",
        workspaceFilter: nil
      )
    }

    var warmDurations: [Duration] = []
    var warmSnapshot: MonitorResponse?
    for _ in 0..<5 {
      let d = clock.measure {
        warmSnapshot = UITelemetry.buildSnapshot(
          profilesDir: env.profilesDir,
          store: env.telemetryStore,
          window: "24h",
          workspaceFilter: nil
        )
      }
      warmDurations.append(d)
    }

    let cold = try #require(coldSnapshot)
    let warm = try #require(warmSnapshot)
    #expect(cold == warm)
    #expect(cold.totals.toolCalls == 5000)
    #expect(cold.otelRecords.count == 1)

    let coldMs = Double(coldDuration.components.seconds) * 1000.0
      + Double(coldDuration.components.attoseconds) / 1e15
    let warmMsList = warmDurations.map {
      Double($0.components.seconds) * 1000.0 + Double($0.components.attoseconds) / 1e15
    }.sorted()
    let warmMedianMs = warmMsList[warmMsList.count / 2]
    print(
      String(
        format: "[BENCH] UITelemetry.buildSnapshot cold=%.2fms warm_median=%.2fms speedup=%.1fx",
        coldMs, warmMedianMs, coldMs / max(warmMedianMs, 0.001)
      )
    )
    #expect(warmMedianMs < coldMs)

    let otelID = try #require(cold.otelRecords.first?.id)
    UITelemetry.saveOTelMark(
      in: env.telemetryStore.baseDirectory,
      id: otelID,
      tag: "suspicious",
      note: "check payload"
    )
    let afterMark = UITelemetry.buildSnapshot(
      profilesDir: env.profilesDir,
      store: env.telemetryStore,
      window: "24h",
      workspaceFilter: nil
    )
    #expect(afterMark.otelRecords.first?.markTag == "suspicious")
    #expect(afterMark.otelRecords.first?.markNote == "check payload")
  }

  @Test("OverseasPersona strips macOS host fingerprint env vars and sets LC_CTYPE")
  func testOverseasPersonaStripsMacHostLeaksAndSetsLCType() {
    let input: [String: String] = [
      "__CF_USER_TEXT_ENCODING": "0x1F5:0x19:0x34",
      "Apple_PubSub_Socket_Render": "/private/tmp/com.apple.launchd.xxx/Render",
      "XPC_SERVICE_NAME": "com.apple.Terminal",
      "HTTP_PROXY": "http://127.0.0.1:7890",
      "CUSTOM_KEEP": "ok",
    ]
    let out = OverseasPersona.applyDefaults(
      to: input,
      timezone: "America/Los_Angeles",
      locale: "en_US.UTF-8",
      socks5Active: true,
      telemetryMode: "minimal"
    )
    #expect(out["__CF_USER_TEXT_ENCODING"] == nil)
    #expect(out["Apple_PubSub_Socket_Render"] == nil)
    #expect(out["XPC_SERVICE_NAME"] == nil)
    #expect(out["HTTP_PROXY"] == nil)
    #expect(out["LC_CTYPE"] == "en_US.UTF-8")
    #expect(out["CUSTOM_KEEP"] == "ok")
  }

  @Test("Fresh app launch without explicit workspace starts empty and does not leak fallback home")
  func freshAppWorkspaceAndOnboardingState() throws {
    let root = FileManager.default.temporaryDirectory
      .appendingPathComponent("agentc-onboarding-test-\(UUID())", isDirectory: true)
    let fallbackHome = root.appendingPathComponent("fake-home", isDirectory: true)
    let firstProject = root.appendingPathComponent("first-project", isDirectory: true)
    let profilesDir = root.appendingPathComponent("profiles", isDirectory: true)
    let configsDir = root.appendingPathComponent("configurations", isDirectory: true)
    let uiStateFile = root.appendingPathComponent("ui-state.json")
    try FileManager.default.createDirectory(at: fallbackHome, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: firstProject, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: profilesDir, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: configsDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }

    let config = UIServiceConfig(
      workspace: fallbackHome,
      hasExplicitWorkspace: false,
      profilesDir: profilesDir,
      configurationsDir: configsDir,
      runtime: .docker,
      dockerEndpoint: nil,
      storagePath: nil,
      uiStateFile: uiStateFile,
      telemetryStore: TelemetryStore(baseDirectory: root.appendingPathComponent("telemetry", isDirectory: true)),
      proxyConfigFile: root.appendingPathComponent("proxy-profile.json")
    )
    let service = UIService(config: config)

    // 1. Fresh launch: workspaces should be empty (fallback home must NOT be inserted)
    let initial = service.listWorkspaces()
    #expect(initial.workspaces.isEmpty)
    #expect(initial.recentWorkspaces.isEmpty)
    #expect(!service.isOnboardingCompleted())

    // 2. Selecting the first real project must NOT backfill fallbackHome
    let afterSelect = try service.selectWorkspace(path: firstProject.path)
    #expect(afterSelect.recentWorkspaces == [firstProject.standardizedFileURL.path])
    #expect(!afterSelect.recentWorkspaces.contains(fallbackHome.standardizedFileURL.path))

    // 3. Removing the only workspace leaves the list empty
    let afterRemove = try service.removeWorkspace(path: firstProject.path)
    #expect(afterRemove.workspaces.isEmpty)
    #expect(service.listWorkspaces().workspaces.isEmpty)

    // 4. Onboarding completion persists cleanly
    service.completeOnboarding()
    #expect(service.isOnboardingCompleted())
  }

  private final class TestEnvironment {
    let root: URL
    let workspaceDir: URL
    let profilesDir: URL
    let configsDir: URL
    let uiStateFile: URL
    let telemetryStore: TelemetryStore
    let server: UIServer

    init() throws {
      root = FileManager.default.temporaryDirectory
        .appendingPathComponent("agentc-ui-test-\(UUID())", isDirectory: true)
      workspaceDir = root.appendingPathComponent("workspace", isDirectory: true)
      profilesDir = root.appendingPathComponent("profiles", isDirectory: true)
      configsDir = root.appendingPathComponent("configurations", isDirectory: true)
      uiStateFile = root.appendingPathComponent("ui-state.json")
      telemetryStore = TelemetryStore(
        baseDirectory: root.appendingPathComponent("telemetry", isDirectory: true))

      try FileManager.default.createDirectory(at: workspaceDir, withIntermediateDirectories: true)
      try FileManager.default.createDirectory(at: profilesDir, withIntermediateDirectories: true)
      try FileManager.default.createDirectory(at: configsDir, withIntermediateDirectories: true)

      let config = UIServiceConfig(
        workspace: workspaceDir,
        profilesDir: profilesDir,
        configurationsDir: configsDir,
        runtime: .docker,
        dockerEndpoint: nil,
        storagePath: nil,
        uiStateFile: uiStateFile,
        telemetryStore: telemetryStore,
        proxyConfigFile: root.appendingPathComponent("proxy-profile.json")
      )
      server = try UIServer.start(port: 0, service: UIService(config: config))
    }

    func cleanup() {
      server.stop()
      try? FileManager.default.removeItem(at: root)
    }

    func request(
      method: String = "GET",
      path: String,
      body: Data? = nil,
      includeToken: Bool = true,
      tokenOverride: String? = nil
    ) async throws -> (Data, HTTPURLResponse) {
      let url = try #require(URL(string: "http://127.0.0.1:\(server.port)\(path)"))
      var req = URLRequest(url: url)
      req.httpMethod = method
      if let tokenOverride {
        req.setValue(tokenOverride, forHTTPHeaderField: "X-Agentc-Token")
      } else if includeToken {
        req.setValue(server.authToken, forHTTPHeaderField: "X-Agentc-Token")
      }
      if let body {
        req.httpBody = body
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
      }
      let (data, response) = try await URLSession.shared.data(for: req)
      let http = try #require(response as? HTTPURLResponse)
      return (data, http)
    }
  }
}
