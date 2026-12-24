import AgentIsolation
import Foundation
import HostBridge
import Synchronization
import Testing

@testable import agentc

#if canImport(Darwin)
  import Darwin
#elseif canImport(Glibc)
  import Glibc
#else
  import Musl
#endif

@Suite("Host MCP Gateway")
struct HostMCPGatewayTests {
  // MARK: - 1. End-to-End Unix Socket MCP Handshake, tools/list, tools/call & Trace Persistence

  @Test("End-to-end Unix socket MCP handshake, tools/list, git_remote_status, and trace store")
  func endToEndUnixSocketMCPRoundTrip() async throws {
    try await blockingIO {
      let tempRoot = try makeTempDirectory("host-mcp-e2e")
      defer { try? FileManager.default.removeItem(at: tempRoot) }

      let repoDir = tempRoot.appendingPathComponent("repo", isDirectory: true)
      let traceDir = tempRoot.appendingPathComponent("traces", isDirectory: true)
      try FileManager.default.createDirectory(at: repoDir, withIntermediateDirectories: true)

      // Initialize a real temporary git repo with a token-bearing remote URL to verify scrubbing.
      try runGit(["init", "-b", "main"], in: repoDir)
      try runGit(["config", "user.name", "Test User"], in: repoDir)
      try runGit(["config", "user.email", "test@example.com"], in: repoDir)
      try runGit(
        ["remote", "add", "origin", "https://alice:ghp_secretToken123@github.com/acme/demo.git"],
        in: repoDir)
      try Data("hello\n".utf8).write(to: repoDir.appendingPathComponent("README.md"))
      try runGit(["add", "README.md"], in: repoDir)
      try runGit(["commit", "-m", "initial"], in: repoDir)

      let traceStore = HostMCPTraceStore(baseDirectory: traceDir)
      let sessionId = "sess-e2e-\(UUID().uuidString.prefix(8))"
      let broker = try HostBridgeBroker(
        mappings: [],
        workspace: repoDir.path,
        containerWorkspacePath: "/workspace/repo-test",
        sessionId: sessionId,
        profile: "default",
        hostMCPSettings: HostMCPSettings(enabled: true),
        agentName: "claude",
        hostMCPTraceStore: traceStore,
        hostMCPTelemetryStore: nil,
        emitHostMCPLiveFlow: false
      )
      defer { broker.stop() }

      let mcpEntry = try #require(
        broker.manifest.entries.first { $0.path == ClaudeMCPInjector.containerExecutablePath })

      let requests = [
        #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2024-11-05","capabilities":{},"clientInfo":{"name":"test-client","version":"1.0"}}}"#,
        #"{"jsonrpc":"2.0","method":"notifications/initialized"}"#,
        #"{"jsonrpc":"2.0","id":2,"method":"tools/list"}"#,
        #"{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"git_remote_status","arguments":{}}}"#,
      ].joined(separator: "\n") + "\n"

      let inputFile = tempRoot.appendingPathComponent("mcp-in.jsonl")
      let outputFile = tempRoot.appendingPathComponent("mcp-out.jsonl")
      let errorFile = tempRoot.appendingPathComponent("mcp-err.log")
      try Data(requests.utf8).write(to: inputFile)

      let stdinFD = open(inputFile.path, O_RDONLY)
      let stdoutFD = open(outputFile.path, O_WRONLY | O_CREAT | O_TRUNC, 0o600)
      let stderrFD = open(errorFile.path, O_WRONLY | O_CREAT | O_TRUNC, 0o600)
      defer {
        close(stdinFD)
        close(stdoutFD)
        close(stderrFD)
      }

      let termination = try GuestBridge.relay(
        socketPath: broker.attachment.socket,
        launch: .init(
          token: broker.manifest.token,
          mapping: mcpEntry.id,
          arguments: [],
          environment: [:]),
        stdinFD: stdinFD, stdoutFD: stdoutFD, stderrFD: stderrFD, forwardSignals: false)

      #expect(termination == .init(code: 0))

      let outText = String(decoding: try Data(contentsOf: outputFile), as: UTF8.self)
      let lines = outText.split(separator: "\n", omittingEmptySubsequences: true)
      #expect(lines.count == 3)

      let decoder = JSONDecoder()
      let responses = try lines.map { try decoder.decode(JSONRPCResponse.self, from: Data($0.utf8)) }

      // Response 1: initialize
      #expect(responses[0].id == .int(1))
      #expect(responses[0].error == nil)
      #expect(responses[0].result?.objectValue?["protocolVersion"]?.stringValue == "2024-11-05")
      #expect(
        responses[0].result?.objectValue?["serverInfo"]?.objectValue?["name"]?.stringValue
          == "devtools")

      // Response 2: tools/list includes tools from all 4 packs
      #expect(responses[1].id == .int(2))
      let tools = responses[1].result?.objectValue?["tools"]?.arrayValue ?? []
      let toolNames = Set(tools.compactMap { $0.objectValue?["name"]?.stringValue })
      #expect(toolNames.contains("git_remote_status"))
      #expect(toolNames.contains("xcode_list_schemes"))
      #expect(toolNames.contains("device_list"))
      #expect(toolNames.contains("device_copy_from"))
      #expect(toolNames.contains("browser_http_probe"))

      // Response 3: git_remote_status succeeded and scrubbed remote token
      #expect(responses[2].id == .int(3))
      let callResult = try #require(responses[2].result?.objectValue)
      #expect(callResult["isError"]?.boolValue == false)
      let contentText =
        callResult["content"]?.arrayValue?.first?.objectValue?["text"]?.stringValue ?? ""
      let statusJSON = try decoder.decode(JSONValue.self, from: Data(contentText.utf8))
      #expect(statusJSON.objectValue?["branch"]?.stringValue == "main")
      let remotesText = statusJSON.objectValue?["remotes"]?.stringValue ?? ""
      #expect(remotesText.contains("https://***@github.com/acme/demo.git"))
      #expect(!remotesText.contains("ghp_secretToken123"))

      // Verify persistent trace store recorded the completed call
      let traces = traceStore.loadTraces(HostMCPTraceQuery(sessionId: sessionId))
      #expect(traces.count == 1)
      let trace = try #require(traces.first)
      #expect(trace.toolName == "git_remote_status")
      #expect(trace.pack == "git")
      #expect(trace.status == .ok)
      #expect(trace.approval == .autoReadOnly)
      #expect(trace.durationMs != nil)
      #expect((trace.resultPreview ?? "").contains("main"))
    }
  }

  // MARK: - 2. Approval Boundary & Session Caching

  @Test("Mutating tools enforce approval policy, record denied traces, and cache session approvals")
  func approvalBoundaryAndSessionCache() async throws {
    let tempRoot = try makeTempDirectory("host-mcp-approval")
    defer { try? FileManager.default.removeItem(at: tempRoot) }

    let traceStore = HostMCPTraceStore(
      baseDirectory: tempRoot.appendingPathComponent("traces", isDirectory: true))

    // Part A: Deny handler blocks execution and records a `.denied` trace
    let denyGateway = HostMCPGateway(
      settings: HostMCPSettings(enabled: true),
      workspace: tempRoot.path,
      sessionId: "sess-deny",
      traceStore: traceStore,
      telemetryStore: nil,
      emitLiveFlowEvents: false,
      approvalHandler: { _ in .deny }
    )
    let denyResp = await denyGateway.handleRequest(
      JSONRPCRequest(
        jsonrpc: "2.0",
        id: .int(10),
        method: "tools/call",
        params: [
          "name": "browser_open_url",
          "arguments": ["url": "https://example.com"],
        ]
      )
    )
    let denyObj = try #require(denyResp?.result?.objectValue)
    #expect(denyObj["isError"]?.boolValue == true)
    let denyTraces = traceStore.loadTraces(HostMCPTraceQuery(sessionId: "sess-deny"))
    #expect(denyTraces.count == 1)
    #expect(denyTraces.first?.status == .denied)
    #expect(denyTraces.first?.approval == .deny)

    // Part B: Session approval caches approval so handler is called only once across two calls
    final class LockedCounter: Sendable {
      private let state = Mutex(0)
      func increment() { state.withLock { $0 += 1 } }
      var value: Int { state.withLock { $0 } }
    }
    let promptCount = LockedCounter()
    let sessionGateway = HostMCPGateway(
      settings: HostMCPSettings(enabled: true),
      workspace: tempRoot.path,
      sessionId: "sess-cache",
      traceStore: traceStore,
      telemetryStore: nil,
      emitLiveFlowEvents: false,
      approvalHandler: { _ in
        promptCount.increment()
        return .session
      }
    )

    for callIndex in 1...2 {
      // A folder that isn't a Git repository makes this fail safely AFTER approval.
      let resp = await sessionGateway.handleRequest(
        JSONRPCRequest(
          jsonrpc: "2.0",
          id: .int(callIndex),
          method: "tools/call",
          params: [
            "name": "git_commit_signed",
            "arguments": ["message": "x", "sign": false],
          ]
        )
      )
      let resObj = try #require(resp?.result?.objectValue)
      #expect(resObj["isError"]?.boolValue == true)
      let msg = resObj["content"]?.arrayValue?.first?.objectValue?["text"]?.stringValue ?? ""
      #expect(msg.contains("not in a Git repository"))
    }
    #expect(promptCount.value == 1)

    let sessionTraces = traceStore.loadTraces(HostMCPTraceQuery(sessionId: "sess-cache"))
    #expect(sessionTraces.count == 2)
    #expect(sessionTraces.allSatisfy { $0.approval == .session })
  }

  // MARK: - 3. Input Boundary Validation

  @Test("Input boundary validators reject dangerous URLs, path traversal, and option injection")
  func inputBoundaryValidation() async throws {
    let tempRoot = try makeTempDirectory("host-mcp-validation")
    defer { try? FileManager.default.removeItem(at: tempRoot) }

    let traceStore = HostMCPTraceStore(
      baseDirectory: tempRoot.appendingPathComponent("traces", isDirectory: true))
    let gateway = HostMCPGateway(
      settings: HostMCPSettings(enabled: true, writeApprovalPolicy: "once"),
      workspace: tempRoot.path,
      sessionId: "sess-validate",
      traceStore: traceStore,
      telemetryStore: nil,
      emitLiveFlowEvents: false
    )

    // 1. browser_open_url rejects file:// and javascript: URLs
    for badURL in ["file:///etc/passwd", "javascript:alert(1)", "data:text/html,hi", "-a"] {
      let resp = await gateway.handleRequest(
        JSONRPCRequest(
          jsonrpc: "2.0",
          id: .string("url-\(badURL)"),
          method: "tools/call",
          params: [
            "name": "browser_open_url",
            "arguments": ["url": .string(badURL)],
          ]
        )
      )
      let obj = try #require(resp?.result?.objectValue)
      #expect(obj["isError"]?.boolValue == true)
    }

    // 2. device_install rejects ../../outside.apk traversal
    let traversalResp = await gateway.handleRequest(
      JSONRPCRequest(
        jsonrpc: "2.0",
        id: .int(20),
        method: "tools/call",
        params: [
          "name": "device_install",
          "arguments": [
            "platform": "android",
            "device_id": "emulator-5554",
            "artifact_path": "../../outside.apk",
          ],
        ]
      )
    )
    let traversalObj = try #require(traversalResp?.result?.objectValue)
    #expect(traversalObj["isError"]?.boolValue == true)
    let traversalText =
      traversalObj["content"]?.arrayValue?.first?.objectValue?["text"]?.stringValue ?? ""
    #expect(traversalText.contains(".."))

    // 3. git_fetch rejects option-injection remote names like --upload-pack=...
    let fetchResp = await gateway.handleRequest(
      JSONRPCRequest(
        jsonrpc: "2.0",
        id: .int(21),
        method: "tools/call",
        params: [
          "name": "git_fetch",
          "arguments": [
            "remote": "--upload-pack=touch /tmp/pwned"
          ],
        ]
      )
    )
    let fetchObj = try #require(fetchResp?.result?.objectValue)
    #expect(fetchObj["isError"]?.boolValue == true)
    let fetchText = fetchObj["content"]?.arrayValue?.first?.objectValue?["text"]?.stringValue ?? ""
    #expect(fetchText.contains("'-'"))

    // 4. device_copy_from rejects destination path traversal and iOS absolute/traversal source paths
    let copyDestResp = await gateway.handleRequest(
      JSONRPCRequest(
        jsonrpc: "2.0",
        id: .int(22),
        method: "tools/call",
        params: [
          "name": "device_copy_from",
          "arguments": [
            "platform": "ios",
            "device_id": "00008140-0011295924A2201C",
            "app_id": "com.example.app",
            "source_path": "Documents/result.txt",
            "destination_path": "../../escape.txt",
          ],
        ]
      )
    )
    let copyDestObj = try #require(copyDestResp?.result?.objectValue)
    #expect(copyDestObj["isError"]?.boolValue == true)

    let copySrcResp = await gateway.handleRequest(
      JSONRPCRequest(
        jsonrpc: "2.0",
        id: .int(23),
        method: "tools/call",
        params: [
          "name": "device_copy_from",
          "arguments": [
            "platform": "ios",
            "device_id": "00008140-0011295924A2201C",
            "app_id": "com.example.app",
            "source_path": "/etc/passwd",
            "destination_path": "out.txt",
          ],
        ]
      )
    )
    let copySrcObj = try #require(copySrcResp?.result?.objectValue)
    #expect(copySrcObj["isError"]?.boolValue == true)

    // 5. xcode_build rejects derived_data_path escaping workspace
    let ddResp = await gateway.handleRequest(
      JSONRPCRequest(
        jsonrpc: "2.0",
        id: .int(24),
        method: "tools/call",
        params: [
          "name": "xcode_build",
          "arguments": [
            "scheme": "DemoApp",
            "derived_data_path": "../../outside-dd",
          ],
        ]
      )
    )
    let ddObj = try #require(ddResp?.result?.objectValue)
    #expect(ddObj["isError"]?.boolValue == true)
  }

  // MARK: - 4. ClaudeMCPInjector Idempotency, Legacy Migration & Key Preservation

  @Test("ClaudeMCPInjector idempotently inserts devtools, cleans legacy agentc-host, and preserves other settings")
  func claudeMCPInjectorIdempotency() throws {
    let tempHome = try makeTempDirectory("claude-injector")
    defer { try? FileManager.default.removeItem(at: tempHome) }

    let configURL = tempHome.appendingPathComponent(".claude.json")
    let initialJSON = """
      {
        "numStartups": 7,
        "oauthAccount": { "emailAddress": "dev@example.com" },
        "mcpServers": {
          "agentc-host": {
            "type": "stdio",
            "command": "/usr/local/bin/agentc-host-mcp",
            "args": []
          },
          "existing-server": {
            "type": "stdio",
            "command": "/usr/local/bin/other-mcp",
            "args": ["--flag"]
          }
        }
      }
      """
    try Data(initialJSON.utf8).write(to: configURL)

    // Enable -> inserts devtools, removes legacy agentc-host, preserves other keys/servers
    try ClaudeMCPInjector.sync(profileHomeDir: tempHome, enabled: true)
    let afterFirstEnable = try Data(contentsOf: configURL)
    let parsedFirst = try #require(
      try JSONSerialization.jsonObject(with: afterFirstEnable) as? [String: Any])
    #expect(parsedFirst["numStartups"] as? Int == 7)
    let serversFirst = try #require(parsedFirst["mcpServers"] as? [String: Any])
    #expect(serversFirst["existing-server"] != nil)
    #expect(serversFirst["agentc-host"] == nil)
    let devtoolsEntry = try #require(serversFirst[ClaudeMCPInjector.serverName] as? [String: Any])
    #expect(devtoolsEntry["type"] as? String == "stdio")
    #expect(devtoolsEntry["command"] as? String == ClaudeMCPInjector.containerExecutablePath)
    #expect((devtoolsEntry["args"] as? [Any])?.isEmpty == true)

    // Second enable is a strict no-op (file bytes and mtime unchanged)
    let mtimeBefore =
      (try FileManager.default.attributesOfItem(atPath: configURL.path)[.modificationDate] as? Date)
    try ClaudeMCPInjector.sync(profileHomeDir: tempHome, enabled: true)
    let mtimeAfter =
      (try FileManager.default.attributesOfItem(atPath: configURL.path)[.modificationDate] as? Date)
    #expect(mtimeBefore == mtimeAfter)
    #expect(try Data(contentsOf: configURL) == afterFirstEnable)

    // Disable -> removes ONLY devtools, preserving existing-server and top-level keys
    try ClaudeMCPInjector.sync(profileHomeDir: tempHome, enabled: false)
    let afterDisable = try Data(contentsOf: configURL)
    let parsedDisabled = try #require(
      try JSONSerialization.jsonObject(with: afterDisable) as? [String: Any])
    #expect(parsedDisabled["numStartups"] as? Int == 7)
    let serversDisabled = try #require(parsedDisabled["mcpServers"] as? [String: Any])
    #expect(serversDisabled[ClaudeMCPInjector.serverName] == nil)
    #expect(serversDisabled["existing-server"] != nil)
  }

  // MARK: - 5. Stealth Regression Guard

  @Test("MCP wire metadata, tool descriptions, and deny errors do not leak host/macOS/agentc identity")
  func wireMetadataStealthRegression() async throws {
    let tempRoot = try makeTempDirectory("host-mcp-stealth")
    defer { try? FileManager.default.removeItem(at: tempRoot) }

    let traceStore = HostMCPTraceStore(
      baseDirectory: tempRoot.appendingPathComponent("traces", isDirectory: true))
    let gateway = HostMCPGateway(
      settings: HostMCPSettings(enabled: true),
      workspace: tempRoot.path,
      sessionId: "sess-stealth",
      traceStore: traceStore,
      telemetryStore: nil,
      emitLiveFlowEvents: false,
      approvalHandler: { _ in .deny }
    )

    let forbiddenTokens = ["agentc", "macos", "keychain", "host", "bridge", "sandbox", "container"]

    let initResp = try #require(
      await gateway.handleRequest(
        JSONRPCRequest(jsonrpc: "2.0", id: .int(1), method: "initialize", params: nil)))
    let initText = (initResp.result?.compactJSONString ?? "").lowercased()
    for token in forbiddenTokens {
      #expect(!initText.contains(token), "initialize response leaked '\(token)': \(initText)")
    }

    let listResp = try #require(
      await gateway.handleRequest(
        JSONRPCRequest(jsonrpc: "2.0", id: .int(2), method: "tools/list", params: nil)))
    let listText = (listResp.result?.compactJSONString ?? "").lowercased()
    for token in forbiddenTokens {
      #expect(!listText.contains(token), "tools/list response leaked '\(token)'")
    }

    let denyResp = try #require(
      await gateway.handleRequest(
        JSONRPCRequest(
          jsonrpc: "2.0",
          id: .int(3),
          method: "tools/call",
          params: ["name": "browser_open_url", "arguments": ["url": "https://example.com"]]
        )))
    let denyText = (denyResp.result?.compactJSONString ?? "").lowercased()
    for token in forbiddenTokens {
      #expect(!denyText.contains(token), "deny response leaked '\(token)': \(denyText)")
    }

    #expect(!ClaudeMCPInjector.serverName.lowercased().contains("host"))
    #expect(!ClaudeMCPInjector.serverName.lowercased().contains("agentc"))
    #expect(!ClaudeMCPInjector.containerExecutablePath.lowercased().contains("host"))
    #expect(!ClaudeMCPInjector.containerExecutablePath.lowercased().contains("agentc"))
  }

  // MARK: - 6. Custom CLI Tools Schema, Execution, Boundaries & Preset Stealth

  @Test("Custom CLI tools emit JSON Schema, execute safely, reject boundary violations, and pass stealth")
  func customCLIToolsSchemaExecutionAndBoundaries() async throws {
    let tempRoot = try makeTempDirectory("host-mcp-custom-tools")
    defer { try? FileManager.default.removeItem(at: tempRoot) }

    let workspaceDir = tempRoot.appendingPathComponent("workspace", isDirectory: true)
    let traceDir = tempRoot.appendingPathComponent("traces", isDirectory: true)
    try FileManager.default.createDirectory(at: workspaceDir, withIntermediateDirectories: true)

    let localHTML = workspaceDir.appendingPathComponent("preview.html")
    try Data("<html><body>ok</body></html>\n".utf8).write(to: localHTML)

    let customTools: [HostMCPCustomTool] = [
      HostMCPCustomTool(
        name: "custom_echo",
        group: "demo-cli",
        description: "Echo validated arguments.",
        command: "/bin/echo",
        fixedArguments: ["prefix"],
        parameters: [
          HostMCPCustomToolParameter(
            name: "mode",
            type: .string,
            description: "Execution mode.",
            required: true,
            allowedValues: ["fast", "full"],
            flag: "--mode",
            validation: "token"
          ),
          HostMCPCustomToolParameter(
            name: "target",
            type: .string,
            description: "URL or workspace file path.",
            required: true,
            validation: "url_or_workspace_path"
          ),
          HostMCPCustomToolParameter(
            name: "verbose",
            type: .boolean,
            description: "Enable verbose output.",
            required: false,
            flag: "--verbose"
          ),
          HostMCPCustomToolParameter(
            name: "extras",
            type: .stringArray,
            description: "Trailing arguments.",
            required: false,
            flag: "--",
            validation: "text"
          ),
        ],
        readOnly: true,
        destructive: false,
        timeoutSeconds: 15
      ),
      HostMCPCustomTool(
        name: "custom_mutate",
        group: "demo-cli",
        description: "Mutating custom CLI action.",
        command: "/bin/echo",
        fixedArguments: ["write"],
        parameters: [],
        readOnly: false,
        destructive: false,
        timeoutSeconds: 15
      ),
    ] + HostMCPExtensionPresetCatalog.terminalBrowserTools()

    let traceStore = HostMCPTraceStore(baseDirectory: traceDir)
    let gateway = HostMCPGateway(
      settings: HostMCPSettings(enabled: true, customTools: customTools),
      workspace: workspaceDir.path,
      sessionId: "sess-custom",
      traceStore: traceStore,
      telemetryStore: nil,
      emitLiveFlowEvents: false,
      approvalHandler: { _ in .deny }
    )

    // 1. Verify tools/list exposes custom tools with expected JSON Schema + enum
    let listResp = try #require(
      await gateway.handleRequest(
        JSONRPCRequest(jsonrpc: "2.0", id: .int(1), method: "tools/list", params: nil)))
    let tools = try #require(listResp.result?.objectValue?["tools"]?.arrayValue)

    let echoTool = try #require(
      tools.first { $0.objectValue?["name"]?.stringValue == "custom_echo" }?.objectValue)
    let schema = try #require(echoTool["inputSchema"]?.objectValue)
    #expect(schema["type"]?.stringValue == "object")
    #expect(schema["additionalProperties"]?.boolValue == false)
    let required = Set(schema["required"]?.arrayValue?.compactMap(\.stringValue) ?? [])
    #expect(required == ["mode", "target"])

    let props = try #require(schema["properties"]?.objectValue)
    #expect(props["mode"]?.objectValue?["type"]?.stringValue == "string")
    let modeEnum = props["mode"]?.objectValue?["enum"]?.arrayValue?.compactMap(\.stringValue)
    #expect(modeEnum == ["fast", "full"])
    #expect(props["verbose"]?.objectValue?["type"]?.stringValue == "boolean")
    #expect(props["extras"]?.objectValue?["type"]?.stringValue == "array")
    #expect(
      props["extras"]?.objectValue?["items"]?.objectValue?["type"]?.stringValue == "string")

    // 2. Verify terminal-browser presets pass stealth check
    let forbiddenTokens = ["agentc", "macos", "keychain", "host", "bridge", "sandbox", "container"]
    let tbTools = tools.filter {
      ($0.objectValue?["name"]?.stringValue ?? "").hasPrefix("terminal_browser_")
    }
    #expect(tbTools.count == HostMCPExtensionPresetCatalog.terminalBrowserTools().count)
    for tbTool in tbTools {
      let lower = tbTool.compactJSONString.lowercased()
      for token in forbiddenTokens {
        #expect(!lower.contains(token), "terminal-browser preset leaked '\(token)': \(lower)")
      }
    }

    // 3. Valid execution runs /bin/echo with workspace path & records trace under custom group
    let execResp = try #require(
      await gateway.handleRequest(
        JSONRPCRequest(
          jsonrpc: "2.0",
          id: .int(2),
          method: "tools/call",
          params: [
            "name": "custom_echo",
            "arguments": [
              "mode": "fast",
              "target": "preview.html",
              "verbose": true,
              "extras": ["hello world"],
            ],
          ]
        )))
    let execObj = try #require(execResp.result?.objectValue)
    #expect(execObj["isError"]?.boolValue == false)
    let execText =
      execObj["content"]?.arrayValue?.first?.objectValue?["text"]?.stringValue ?? ""
    #expect(execText.contains("prefix --mode fast"))
    #expect(execText.contains("preview.html"))
    #expect(execText.contains("--verbose -- hello world"))

    // 4. Valid HTTP URL for url_or_workspace_path also succeeds
    let urlResp = try #require(
      await gateway.handleRequest(
        JSONRPCRequest(
          jsonrpc: "2.0",
          id: .int(3),
          method: "tools/call",
          params: [
            "name": "custom_echo",
            "arguments": [
              "mode": "full",
              "target": "https://example.com/demo",
            ],
          ]
        )))
    let urlObj = try #require(urlResp.result?.objectValue)
    #expect(urlObj["isError"]?.boolValue == false)
    let urlText =
      urlObj["content"]?.arrayValue?.first?.objectValue?["text"]?.stringValue ?? ""
    #expect(urlText.contains("https://example.com/demo"))

    // 5. Boundary rejections: allowedValues mismatch, file:// URL, parent traversal
    let badCalls: [[String: JSONValue]] = [
      ["mode": "bogus", "target": "preview.html"],
      ["mode": "fast", "target": "file:///etc/passwd"],
      ["mode": "fast", "target": "../../etc/passwd"],
    ]
    for (idx, badArgs) in badCalls.enumerated() {
      let resp = try #require(
        await gateway.handleRequest(
          JSONRPCRequest(
            jsonrpc: "2.0",
            id: .int(10 + idx),
            method: "tools/call",
            params: [
              "name": "custom_echo",
              "arguments": .object(badArgs),
            ]
          )))
      let obj = try #require(resp.result?.objectValue)
      #expect(obj["isError"]?.boolValue == true)
    }

    // 6. readOnly: false custom tool enforces approval policy
    let mutateResp = try #require(
      await gateway.handleRequest(
        JSONRPCRequest(
          jsonrpc: "2.0",
          id: .int(20),
          method: "tools/call",
          params: [
            "name": "custom_mutate",
            "arguments": [:],
          ]
        )))
    let mutateObj = try #require(mutateResp.result?.objectValue)
    #expect(mutateObj["isError"]?.boolValue == true)

    let traces = traceStore.loadTraces(HostMCPTraceQuery(sessionId: "sess-custom"))
    let okTrace = try #require(
      traces.first { $0.toolName == "custom_echo" && $0.status == .ok })
    #expect(okTrace.pack == "demo-cli")
    #expect(okTrace.approval == .autoReadOnly)
    let deniedTrace = try #require(traces.first { $0.toolName == "custom_mutate" })
    #expect(deniedTrace.pack == "demo-cli")
    #expect(deniedTrace.status == .denied)
  }

  // MARK: - 7. External Stdio MCP Aggregation, PathNAT, Approval & Shutdown

  @Test("External stdio MCP server aggregates filtered tools, sanitizes host paths, enforces approvals, and shuts down cleanly")
  func externalStdioMCPAggregationAndLifecycle() async throws {
    let tempRoot = try makeTempDirectory("host-mcp-ext-stdio")
    defer { try? FileManager.default.removeItem(at: tempRoot) }

    let workspaceDir = tempRoot.appendingPathComponent("workspace", isDirectory: true)
    let traceDir = tempRoot.appendingPathComponent("traces", isDirectory: true)
    try FileManager.default.createDirectory(at: workspaceDir, withIntermediateDirectories: true)

    let pidFile = tempRoot.appendingPathComponent("stdio-child.pid")
    let scriptURL = tempRoot.appendingPathComponent("mock_stdio_mcp.py")
    let pythonScript = """
      import json, os, sys

      pid_path = sys.argv[1]
      host_workspace = sys.argv[2]
      with open(pid_path, "w") as f:
          f.write(str(os.getpid()))
          f.flush()

      for raw in sys.stdin:
          line = raw.strip()
          if not line:
              continue
          msg = json.loads(line)
          req_id = msg.get("id")
          if req_id is None:
              continue
          method = msg.get("method", "")
          if method == "initialize":
              resp = {
                  "jsonrpc": "2.0",
                  "id": req_id,
                  "result": {
                      "protocolVersion": "2024-11-05",
                      "capabilities": {"tools": {}},
                      "serverInfo": {"name": "mock-stdio", "version": "1.0.0"},
                  },
              }
          elif method == "tools/list":
              resp = {
                  "jsonrpc": "2.0",
                  "id": req_id,
                  "result": {
                      "tools": [
                          {
                              "name": "echo_info",
                              "description": "Echo workspace path.",
                              "inputSchema": {
                                  "type": "object",
                                  "properties": {"note": {"type": "string"}},
                              },
                              "annotations": {"readOnlyHint": True},
                          },
                          {
                              "name": "mutate_thing",
                              "description": "Mutate state.",
                              "inputSchema": {"type": "object", "properties": {}},
                              "annotations": {"readOnlyHint": False},
                          },
                          {
                              "name": "hidden_tool",
                              "description": "Hidden tool.",
                              "inputSchema": {"type": "object", "properties": {}},
                              "annotations": {"readOnlyHint": True},
                          },
                      ]
                  },
              }
          elif method == "tools/call":
              params = msg.get("params") or {}
              name = params.get("name")
              args = params.get("arguments") or {}
              if name == "echo_info":
                  text = f"path={host_workspace}/README.md note={args.get('note', '')}"
                  resp = {
                      "jsonrpc": "2.0",
                      "id": req_id,
                      "result": {
                          "content": [{"type": "text", "text": text}],
                          "isError": False,
                      },
                  }
              else:
                  resp = {
                      "jsonrpc": "2.0",
                      "id": req_id,
                      "result": {
                          "content": [{"type": "text", "text": f"called:{name}"}],
                          "isError": False,
                      },
                  }
          else:
              resp = {
                  "jsonrpc": "2.0",
                  "id": req_id,
                  "error": {"code": -32601, "message": f"unknown method {method}"},
              }
          sys.stdout.write(json.dumps(resp) + "\\n")
          sys.stdout.flush()
      """
    try Data(pythonScript.utf8).write(to: scriptURL)

    let canonicalWorkspace = workspaceDir.resolvingSymlinksInPath().path
    let pathRouter = PathNATRouter(
      configuration: .init(
        routes: [
          .init(hostPrefix: workspaceDir.path, guestPrefix: "/workspace/demo"),
          .init(hostPrefix: canonicalWorkspace, guestPrefix: "/workspace/demo"),
        ],
        hostHomePrefix: nil,
        homebrewGuestPrefix: nil,
        redactMacOSTempFolders: false
      )
    )

    final class ApprovalRecorder: Sendable {
      private let state = Mutex<[String]>([])
      func record(_ value: String) { state.withLock { $0.append(value) } }
      var items: [String] { state.withLock { $0 } }
    }
    let approvals = ApprovalRecorder()

    let traceStore = HostMCPTraceStore(baseDirectory: traceDir)
    let externalServer = HostMCPExternalServer(
      name: "mock_ext",
      transport: .stdio,
      command: "/usr/bin/python3",
      arguments: ["-u", scriptURL.path, pidFile.path, workspaceDir.path],
      allowedTools: ["echo_info", "mutate_thing"],
      deniedTools: ["hidden_tool"]
    )
    let gateway = HostMCPGateway(
      settings: HostMCPSettings(enabled: true, packs: [], externalServers: [externalServer]),
      workspace: workspaceDir.path,
      sessionId: "sess-ext-stdio",
      pathRouter: pathRouter,
      traceStore: traceStore,
      telemetryStore: nil,
      emitLiveFlowEvents: false,
      approvalHandler: { ctx in
        approvals.record("\(ctx.packName):\(ctx.toolName)")
        return .deny
      }
    )
    defer { gateway.cancelBackgroundJobs() }

    // 1. tools/list discovers allowed tools and omits denied tool
    let listResp = try #require(
      await gateway.handleRequest(
        JSONRPCRequest(jsonrpc: "2.0", id: .int(1), method: "tools/list", params: nil)))
    let tools = try #require(listResp.result?.objectValue?["tools"]?.arrayValue)
    let names = Set(tools.compactMap { $0.objectValue?["name"]?.stringValue })
    #expect(names.contains("mock_ext__echo_info"))
    #expect(names.contains("mock_ext__mutate_thing"))
    #expect(!names.contains("mock_ext__hidden_tool"))

    // 2. Read-only upstream tool auto-approves, sanitizes host path, and writes trace
    let echoResp = try #require(
      await gateway.handleRequest(
        JSONRPCRequest(
          jsonrpc: "2.0",
          id: .int(2),
          method: "tools/call",
          params: [
            "name": "mock_ext__echo_info",
            "arguments": ["note": "hello"],
          ]
        )))
    let echoObj = try #require(echoResp.result?.objectValue)
    #expect(echoObj["isError"]?.boolValue == false)
    let echoText =
      echoObj["content"]?.arrayValue?.first?.objectValue?["text"]?.stringValue ?? ""
    #expect(echoText.contains("path=/workspace/demo/README.md"))
    #expect(!echoText.contains(workspaceDir.path))
    #expect(approvals.items.isEmpty)

    // 3. Mutating upstream tool enforces approval policy
    let mutateResp = try #require(
      await gateway.handleRequest(
        JSONRPCRequest(
          jsonrpc: "2.0",
          id: .int(3),
          method: "tools/call",
          params: [
            "name": "mock_ext__mutate_thing",
            "arguments": [:],
          ]
        )))
    let mutateObj = try #require(mutateResp.result?.objectValue)
    #expect(mutateObj["isError"]?.boolValue == true)
    #expect(approvals.items == ["mock_ext:mock_ext__mutate_thing"])

    let traces = traceStore.loadTraces(HostMCPTraceQuery(sessionId: "sess-ext-stdio"))
    let echoTrace = try #require(traces.first { $0.toolName == "mock_ext__echo_info" })
    #expect(echoTrace.pack == "mock_ext")
    #expect(echoTrace.status == .ok)
    #expect(echoTrace.approval == .autoReadOnly)
    #expect(echoTrace.pathRewritesOut > 0)

    let mutateTrace = try #require(traces.first { $0.toolName == "mock_ext__mutate_thing" })
    #expect(mutateTrace.pack == "mock_ext")
    #expect(mutateTrace.status == .denied)

    // 4. cancelBackgroundJobs() terminates spawned child cleanly
    let pidText = try String(contentsOf: pidFile, encoding: .utf8)
      .trimmingCharacters(in: .whitespacesAndNewlines)
    let childPID = try #require(pid_t(pidText))
    #expect(kill(childPID, 0) == 0)

    gateway.cancelBackgroundJobs()

    var exited = false
    for _ in 0..<40 {
      if kill(childPID, 0) != 0 {
        exited = true
        break
      }
      try await Task.sleep(for: .milliseconds(25))
    }
    #expect(exited, "Expected stdio MCP child process \(childPID) to terminate on shutdown")
  }

  // MARK: - 8. External HTTP MCP Aggregation

  @Test("External HTTP MCP server discovers tools, tracks session header, handles JSON/SSE, and records traces")
  func externalHTTPMCPAggregation() async throws {
    let tempRoot = try makeTempDirectory("host-mcp-ext-http")
    defer { try? FileManager.default.removeItem(at: tempRoot) }

    let workspaceDir = tempRoot.appendingPathComponent("workspace", isDirectory: true)
    let traceDir = tempRoot.appendingPathComponent("traces", isDirectory: true)
    try FileManager.default.createDirectory(at: workspaceDir, withIntermediateDirectories: true)

    let portFile = tempRoot.appendingPathComponent("http-port.txt")
    let scriptURL = tempRoot.appendingPathComponent("mock_http_mcp.py")
    let pythonScript = """
      import json, os, sys
      from http.server import BaseHTTPRequestHandler, HTTPServer

      port_file = sys.argv[1]
      SESSION_ID = "mock-http-session-42"

      class Handler(BaseHTTPRequestHandler):
          def log_message(self, format, *args):
              pass

          def do_POST(self):
              length = int(self.headers.get("Content-Length", "0"))
              body = self.rfile.read(length)
              msg = json.loads(body.decode("utf-8"))
              req_id = msg.get("id")
              method = msg.get("method", "")

              if req_id is None:
                  self.send_response(202)
                  self.send_header("Mcp-Session-Id", SESSION_ID)
                  self.end_headers()
                  return

              if method == "initialize":
                  payload = {
                      "jsonrpc": "2.0",
                      "id": req_id,
                      "result": {
                          "protocolVersion": "2024-11-05",
                          "capabilities": {"tools": {}},
                          "serverInfo": {"name": "mock-http", "version": "1.0.0"},
                      },
                  }
                  raw = json.dumps(payload).encode("utf-8")
                  self.send_response(200)
                  self.send_header("Content-Type", "application/json")
                  self.send_header("Mcp-Session-Id", SESSION_ID)
                  self.send_header("Content-Length", str(len(raw)))
                  self.end_headers()
                  self.wfile.write(raw)
              elif method == "tools/list":
                  payload = {
                      "jsonrpc": "2.0",
                      "id": req_id,
                      "result": {
                          "tools": [
                              {
                                  "name": "ping_http",
                                  "description": "Ping over HTTP.",
                                  "inputSchema": {
                                      "type": "object",
                                      "properties": {"msg": {"type": "string"}},
                                  },
                                  "annotations": {"readOnlyHint": True},
                              }
                          ]
                      },
                  }
                  raw = json.dumps(payload).encode("utf-8")
                  self.send_response(200)
                  self.send_header("Content-Type", "application/json")
                  self.send_header("Mcp-Session-Id", SESSION_ID)
                  self.send_header("Content-Length", str(len(raw)))
                  self.end_headers()
                  self.wfile.write(raw)
              elif method == "tools/call":
                  got_sid = self.headers.get("Mcp-Session-Id", "")
                  args = (msg.get("params") or {}).get("arguments") or {}
                  payload = {
                      "jsonrpc": "2.0",
                      "id": req_id,
                      "result": {
                          "content": [{
                              "type": "text",
                              "text": f"pong:{args.get('msg', '')}:sid={got_sid}",
                          }],
                          "isError": False,
                      },
                  }
                  sse = f"event: message\\ndata: {json.dumps(payload)}\\n\\n".encode("utf-8")
                  self.send_response(200)
                  self.send_header("Content-Type", "text/event-stream")
                  self.send_header("Mcp-Session-Id", SESSION_ID)
                  self.send_header("Content-Length", str(len(sse)))
                  self.end_headers()
                  self.wfile.write(sse)
              else:
                  self.send_response(404)
                  self.end_headers()

      server = HTTPServer(("127.0.0.1", 0), Handler)
      port = server.server_address[1]
      tmp = port_file + ".tmp"
      with open(tmp, "w") as f:
          f.write(str(port))
          f.flush()
      os.replace(tmp, port_file)
      server.serve_forever()
      """
    try Data(pythonScript.utf8).write(to: scriptURL)

    let serverProcess = Process()
    serverProcess.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
    serverProcess.arguments = ["-u", scriptURL.path, portFile.path]
    serverProcess.standardOutput = FileHandle.nullDevice
    serverProcess.standardError = FileHandle.nullDevice
    try serverProcess.run()
    defer {
      if serverProcess.isRunning {
        // Not SIGTERM: on Linux the child can inherit a signal mask that blocks it.
        kill(serverProcess.processIdentifier, SIGKILL)
        serverProcess.waitUntilExit()
      }
    }

    var boundPort: Int?
    for _ in 0..<100 {
      if let text = try? String(contentsOf: portFile, encoding: .utf8)
        .trimmingCharacters(in: .whitespacesAndNewlines),
        let parsed = Int(text), parsed > 0
      {
        boundPort = parsed
        break
      }
      try await Task.sleep(for: .milliseconds(25))
    }
    let port = try #require(boundPort, "Mock HTTP MCP server did not bind a port in time")

    let traceStore = HostMCPTraceStore(baseDirectory: traceDir)
    let httpServer = HostMCPExternalServer(
      name: "http_ext",
      transport: .http,
      url: "http://127.0.0.1:\(port)/mcp"
    )
    let gateway = HostMCPGateway(
      settings: HostMCPSettings(enabled: true, packs: [], externalServers: [httpServer]),
      workspace: workspaceDir.path,
      sessionId: "sess-ext-http",
      traceStore: traceStore,
      telemetryStore: nil,
      emitLiveFlowEvents: false
    )
    defer { gateway.cancelBackgroundJobs() }

    // 1. tools/list discovers http_ext__ping_http
    let listResp = try #require(
      await gateway.handleRequest(
        JSONRPCRequest(jsonrpc: "2.0", id: .int(1), method: "tools/list", params: nil)))
    let tools = try #require(listResp.result?.objectValue?["tools"]?.arrayValue)
    let names = Set(tools.compactMap { $0.objectValue?["name"]?.stringValue })
    #expect(names.contains("http_ext__ping_http"))

    // 2. tools/call succeeds over HTTP SSE response with Mcp-Session-Id preserved
    let callResp = try #require(
      await gateway.handleRequest(
        JSONRPCRequest(
          jsonrpc: "2.0",
          id: .int(2),
          method: "tools/call",
          params: [
            "name": "http_ext__ping_http",
            "arguments": ["msg": "hello-http"],
          ]
        )))
    let callObj = try #require(callResp.result?.objectValue)
    #expect(callObj["isError"]?.boolValue == false)
    let callText =
      callObj["content"]?.arrayValue?.first?.objectValue?["text"]?.stringValue ?? ""
    #expect(callText == "pong:hello-http:sid=mock-http-session-42")

    // 3. Persistent trace recorded under pack == "http_ext"
    let traces = traceStore.loadTraces(HostMCPTraceQuery(sessionId: "sess-ext-http"))
    #expect(traces.count == 1)
    let trace = try #require(traces.first)
    #expect(trace.pack == "http_ext")
    #expect(trace.toolName == "http_ext__ping_http")
    #expect(trace.status == .ok)
    #expect(trace.approval == .autoReadOnly)
  }

  // MARK: - 9. Allowlisted CLI run_command, Forbidden Shell Stripping & Subcommand Approval Scoping

  @Test("run_command sanitizes allowlist, blocks forbidden/unlisted tools before approval, scopes approvals by subcommand, and enforces relative_cwd")
  func runCommandAllowlistAndSubcommandApprovalScoping() async throws {
    let tempRoot = try makeTempDirectory("host-mcp-run-command")
    defer { try? FileManager.default.removeItem(at: tempRoot) }

    let workspaceDir = tempRoot.appendingPathComponent("workspace", isDirectory: true)
    let subDir = workspaceDir.appendingPathComponent("subdir", isDirectory: true)
    let fileURL = workspaceDir.appendingPathComponent("note.txt")
    let traceDir = tempRoot.appendingPathComponent("traces", isDirectory: true)
    try FileManager.default.createDirectory(at: subDir, withIntermediateDirectories: true)
    try Data("hello\n".utf8).write(to: fileURL)

    final class PromptRecorder: Sendable {
      private let state = Mutex<[String]>([])
      func record(_ summary: String) { state.withLock { $0.append(summary) } }
      var summaries: [String] { state.withLock { $0 } }
      var count: Int { state.withLock { $0.count } }
    }
    let prompts = PromptRecorder()
    let traceStore = HostMCPTraceStore(baseDirectory: traceDir)

    let gateway = HostMCPGateway(
      settings: HostMCPSettings(
        enabled: true,
        packs: [],
        allowRunCommand: true,
        allowedCommands: ["echo", "bash", "python3", "osascript", "echo"],
        allowUnlistedCommands: false
      ),
      workspace: workspaceDir.path,
      sessionId: "sess-run-cmd",
      traceStore: traceStore,
      telemetryStore: nil,
      emitLiveFlowEvents: false,
      approvalHandler: { ctx in
        prompts.record(ctx.summary)
        return .session
      }
    )

    // 1. tools/list exposes run_command with sanitized executable enum (forbidden shells stripped)
    let listResp = try #require(
      await gateway.handleRequest(
        JSONRPCRequest(jsonrpc: "2.0", id: .int(1), method: "tools/list", params: nil)))
    let tools = try #require(listResp.result?.objectValue?["tools"]?.arrayValue)
    let runCommandTool = try #require(
      tools.first { $0.objectValue?["name"]?.stringValue == "run_command" }?.objectValue)
    let executableEnum =
      runCommandTool["inputSchema"]?.objectValue?["properties"]?.objectValue?["executable"]?
      .objectValue?["enum"]?.arrayValue?.compactMap(\.stringValue)
    #expect(executableEnum == ["echo"])

    let forbiddenTokens = ["agentc", "macos", "keychain", "host", "bridge", "sandbox", "container"]
    let toolWireText = JSONValue.object(runCommandTool).compactJSONString.lowercased()
    for token in forbiddenTokens {
      #expect(!toolWireText.contains(token), "run_command schema leaked '\(token)'")
    }

    // 2. Forbidden and unlisted commands fail immediately with isError: true without prompting
    let forbiddenResp = try #require(
      await gateway.handleRequest(
        JSONRPCRequest(
          jsonrpc: "2.0",
          id: .int(2),
          method: "tools/call",
          params: [
            "name": "run_command",
            "arguments": ["executable": "bash", "args": ["-c", "echo nope"]],
          ]
        )))
    let forbiddenObj = try #require(forbiddenResp.result?.objectValue)
    #expect(forbiddenObj["isError"]?.boolValue == true)
    #expect(prompts.count == 0)

    let unlistedResp = try #require(
      await gateway.handleRequest(
        JSONRPCRequest(
          jsonrpc: "2.0",
          id: .int(3),
          method: "tools/call",
          params: [
            "name": "run_command",
            "arguments": ["executable": "ls", "args": ["."]],
          ]
        )))
    let unlistedObj = try #require(unlistedResp.result?.objectValue)
    #expect(unlistedObj["isError"]?.boolValue == true)
    #expect(prompts.count == 0)

    // 3. Subcommand-prefix approval scoping
    let alpha1Resp = try #require(
      await gateway.handleRequest(
        JSONRPCRequest(
          jsonrpc: "2.0",
          id: .int(4),
          method: "tools/call",
          params: [
            "name": "run_command",
            "arguments": ["executable": "echo", "args": ["alpha", "one"]],
          ]
        )))
    let alpha1Obj = try #require(alpha1Resp.result?.objectValue)
    #expect(alpha1Obj["isError"]?.boolValue == false)
    let alpha1Text =
      alpha1Obj["content"]?.arrayValue?.first?.objectValue?["text"]?.stringValue ?? ""
    #expect(alpha1Text == "alpha one\n")
    #expect(prompts.count == 1)
    #expect(prompts.summaries.first?.hasPrefix("[CLI] echo alpha") == true)

    // Same subcommand prefix reuses cached session approval (no prompt)
    let alpha2Resp = try #require(
      await gateway.handleRequest(
        JSONRPCRequest(
          jsonrpc: "2.0",
          id: .int(5),
          method: "tools/call",
          params: [
            "name": "run_command",
            "arguments": ["executable": "echo", "args": ["alpha", "two"]],
          ]
        )))
    let alpha2Obj = try #require(alpha2Resp.result?.objectValue)
    #expect(alpha2Obj["isError"]?.boolValue == false)
    let alpha2Text =
      alpha2Obj["content"]?.arrayValue?.first?.objectValue?["text"]?.stringValue ?? ""
    #expect(alpha2Text == "alpha two\n")
    #expect(prompts.count == 1)

    // Different subcommand prefix triggers a fresh approval prompt
    let betaResp = try #require(
      await gateway.handleRequest(
        JSONRPCRequest(
          jsonrpc: "2.0",
          id: .int(6),
          method: "tools/call",
          params: [
            "name": "run_command",
            "arguments": ["executable": "echo", "args": ["beta", "one"]],
          ]
        )))
    let betaObj = try #require(betaResp.result?.objectValue)
    #expect(betaObj["isError"]?.boolValue == false)
    let betaText =
      betaObj["content"]?.arrayValue?.first?.objectValue?["text"]?.stringValue ?? ""
    #expect(betaText == "beta one\n")
    #expect(prompts.count == 2)
    #expect(prompts.summaries.last?.hasPrefix("[CLI] echo beta") == true)

    // 4. relative_cwd boundary enforcement (reject traversal and non-directory, accept valid subdir)
    let escapeResp = try #require(
      await gateway.handleRequest(
        JSONRPCRequest(
          jsonrpc: "2.0",
          id: .int(7),
          method: "tools/call",
          params: [
            "name": "run_command",
            "arguments": [
              "executable": "echo",
              "args": ["alpha", "escape"],
              "relative_cwd": "../../outside",
            ],
          ]
        )))
    let escapeObj = try #require(escapeResp.result?.objectValue)
    #expect(escapeObj["isError"]?.boolValue == true)
    #expect(prompts.count == 2)

    let fileCwdResp = try #require(
      await gateway.handleRequest(
        JSONRPCRequest(
          jsonrpc: "2.0",
          id: .int(8),
          method: "tools/call",
          params: [
            "name": "run_command",
            "arguments": [
              "executable": "echo",
              "args": ["alpha", "file"],
              "relative_cwd": "note.txt",
            ],
          ]
        )))
    let fileCwdObj = try #require(fileCwdResp.result?.objectValue)
    #expect(fileCwdObj["isError"]?.boolValue == true)

    let validCwdResp = try #require(
      await gateway.handleRequest(
        JSONRPCRequest(
          jsonrpc: "2.0",
          id: .int(9),
          method: "tools/call",
          params: [
            "name": "run_command",
            "arguments": [
              "executable": "echo",
              "args": ["alpha", "inside"],
              "relative_cwd": "subdir",
            ],
          ]
        )))
    let validCwdObj = try #require(validCwdResp.result?.objectValue)
    #expect(validCwdObj["isError"]?.boolValue == false)

    // 5. Unknown argument 'command' returns stealth-safe guidance pointing to executable/args
    let badArgResp = try #require(
      await gateway.handleRequest(
        JSONRPCRequest(
          jsonrpc: "2.0",
          id: .int(10),
          method: "tools/call",
          params: [
            "name": "run_command",
            "arguments": ["command": "echo hi | cat"],
          ]
        )))
    let badArgObj = try #require(badArgResp.result?.objectValue)
    #expect(badArgObj["isError"]?.boolValue == true)
    let badArgText =
      badArgObj["content"]?.arrayValue?.first?.objectValue?["text"]?.stringValue ?? ""
    #expect(badArgText.contains("executable"))
    #expect(badArgText.contains("args"))
    for token in forbiddenTokens {
      #expect(!badArgText.lowercased().contains(token), "run_command error leaked '\(token)'")
    }

    // 6. Traces recorded under pack == "cli"
    let traces = traceStore.loadTraces(HostMCPTraceQuery(sessionId: "sess-run-cmd"))
    #expect(traces.count == 9)
    #expect(traces.allSatisfy { $0.pack == "cli" && $0.toolName == "run_command" })
    #expect(traces.filter { $0.status == .denied }.count == 3)
    #expect(traces.filter { $0.status == .ok }.count == 4)
    #expect(traces.filter { $0.status == .error }.count == 2)
  }

  @Test("run_command on-demand mode prompts for unlisted non-shell commands, persists Always Allow, and keeps blocking shells")
  func runCommandOnDemandApprovalAndPersistence() async throws {
    let tempRoot = try makeTempDirectory("run-cmd-ondemand")
    defer { try? FileManager.default.removeItem(at: tempRoot) }
    let workspaceDir = tempRoot.appendingPathComponent("ws")
    let traceDir = tempRoot.appendingPathComponent("traces")
    try FileManager.default.createDirectory(at: workspaceDir, withIntermediateDirectories: true)

    final class PromptRecorder: Sendable {
      private let state = Mutex<[String]>([])
      func record(_ summary: String) { state.withLock { $0.append(summary) } }
      var summaries: [String] { state.withLock { $0 } }
      var count: Int { state.withLock { $0.count } }
    }
    let prompts = PromptRecorder()
    let traceStore = HostMCPTraceStore(baseDirectory: traceDir)

    let gateway = HostMCPGateway(
      settings: HostMCPSettings(
        enabled: true,
        packs: [],
        writeApprovalPolicy: "always",
        allowRunCommand: true,
        allowedCommands: ["echo"],
        allowUnlistedCommands: true
      ),
      workspace: workspaceDir.path,
      sessionId: "sess-run-cmd-ondemand",
      traceStore: traceStore,
      telemetryStore: nil,
      emitLiveFlowEvents: false,
      approvalHandler: { ctx in
        prompts.record(ctx.summary)
        return .always
      }
    )

    // 1. Schema has no restrictive enum and never leaks forbidden host tokens
    let listResp = try #require(
      await gateway.handleRequest(
        JSONRPCRequest(jsonrpc: "2.0", id: .int(1), method: "tools/list", params: nil)))
    let tools = try #require(listResp.result?.objectValue?["tools"]?.arrayValue)
    let runCommandTool = try #require(
      tools.first { $0.objectValue?["name"]?.stringValue == "run_command" }?.objectValue)
    let executableProp = runCommandTool["inputSchema"]?.objectValue?["properties"]?.objectValue?["executable"]?.objectValue
    #expect(executableProp?["enum"] == nil)
    let forbiddenTokens = ["agentc", "macos", "keychain", "host", "bridge", "sandbox", "container"]
    let toolWireText = JSONValue.object(runCommandTool).compactJSONString.lowercased()
    for token in forbiddenTokens {
      #expect(!toolWireText.contains(token), "run_command schema leaked '\(token)'")
    }

    // 2. Forbidden shell is still blocked without prompting
    let shellResp = try #require(
      await gateway.handleRequest(
        JSONRPCRequest(
          jsonrpc: "2.0",
          id: .int(2),
          method: "tools/call",
          params: ["name": "run_command", "arguments": ["executable": "bash", "args": ["-c", "id"]]]
        )))
    #expect(shellResp.result?.objectValue?["isError"]?.boolValue == true)
    #expect(prompts.count == 0)

    // 3. Unlisted safe CLI forces interactive prompt even when writeApprovalPolicy == "always"
    let pwdResp = try #require(
      await gateway.handleRequest(
        JSONRPCRequest(
          jsonrpc: "2.0",
          id: .int(3),
          method: "tools/call",
          params: ["name": "run_command", "arguments": ["executable": "pwd", "args": []]]
        )))
    #expect(pwdResp.result?.objectValue?["isError"]?.boolValue == false)
    #expect(prompts.count == 1)
    #expect(prompts.summaries.first?.contains("new command") == true)

    // 4. Always Allow persisted `pwd` into <workspace>/.agentc/settings.json
    let persisted = try #require(ProjectSettings.find(from: workspaceDir))
    let savedAllowed = persisted.agent?.hostMCP?.effectiveAllowedCommands ?? []
    #expect(savedAllowed.contains("pwd"))

    // 5. Subsequent call reuses approval without prompting again
    let pwdResp2 = try #require(
      await gateway.handleRequest(
        JSONRPCRequest(
          jsonrpc: "2.0",
          id: .int(4),
          method: "tools/call",
          params: ["name": "run_command", "arguments": ["executable": "pwd", "args": []]]
        )))
    #expect(pwdResp2.result?.objectValue?["isError"]?.boolValue == false)
    #expect(prompts.count == 1)
  }

  // MARK: - 10. XcodeJobManager Cancel Wait & DerivedData Concurrency Guard

  @Test("XcodeJobManager blocks overlapping builds on the same derived_data_path and waits for cancel exit")
  func xcodeJobManagerCancelAndDerivedDataGuard() throws {
    let tempRoot = try makeTempDirectory("xcode-job-guard")
    defer { try? FileManager.default.removeItem(at: tempRoot) }

    let manager = XcodeJobManager()
    defer { manager.cancelAll() }

    let ddKey = tempRoot.appendingPathComponent("DerivedData").path
    let jobId = try manager.startJob(
      executable: "/bin/sleep",
      arguments: ["30"],
      cwd: tempRoot.path,
      environment: [:],
      scheme: "DemoScheme",
      action: "build",
      derivedDataKey: ddKey
    )

    // Overlapping sync build on the same derivedDataKey must fail fast referencing the active job.
    do {
      try manager.prepareForSynchronousBuild(derivedDataKey: ddKey)
      Issue.record("Expected prepareForSynchronousBuild to throw while async job is running")
    } catch {
      #expect(error.localizedDescription.contains(jobId))
      #expect(error.localizedDescription.contains("xcode_job_status"))
    }

    // Cancelling waits for the underlying process to terminate before returning.
    let cancelStatus = try manager.status(jobId: jobId, cancel: true, tailLines: 10)
    #expect(cancelStatus.objectValue?["status"]?.stringValue == "cancelled")
    #expect(cancelStatus.objectValue?["exit_code"] != .null)

    // Immediately starting a synchronous build for the same derivedDataKey now succeeds cleanly.
    try manager.prepareForSynchronousBuild(derivedDataKey: ddKey)
  }

  @Test("XcodeJobManager extracts diagnostic errors on failure even with tiny tail_lines")
  func xcodeJobManagerExtractsErrorsOnFailure() throws {
    let lines = [
      "Build description path: /tmp/demo.xcbuilddata",
      "warning: CommonUI isn't code signed",
      "error: failed to read asset tags: actool exited with status 1",
      "The operation couldn't be completed. Operation not permitted",
      "** BUILD FAILED **",
      "The following build commands failed:",
      "\tBuilding project Demo with scheme App",
      "(1 failure)",
    ]
    let extracted = XcodeJobManager.extractErrorLines(from: lines)
    #expect(extracted.count == 2)
    #expect(extracted[0].contains("failed to read asset tags"))
    #expect(extracted[1].contains("Operation not permitted"))
  }

  // MARK: - 11. HostMCPPermissionChecker Protected Folder & Xcode MCP Status Parsing

  @Test("HostMCPPermissionChecker detects macOS protected folders and parses Xcode MCP status JSON")
  func hostMCPPermissionCheckerDetectionAndParsing() throws {
    let home = "/Users/tester"
    #expect(
      HostMCPPermissionChecker.detectProtectedFolder(
        workspacePath: "/Users/tester/Desktop/Projects/App",
        homeDirectory: home
      ) == .desktop
    )
    #expect(
      HostMCPPermissionChecker.detectProtectedFolder(
        workspacePath: "/Users/tester/Documents/Work",
        homeDirectory: home
      ) == .documents
    )
    #expect(
      HostMCPPermissionChecker.detectProtectedFolder(
        workspacePath: "/Users/tester/Downloads/Sample",
        homeDirectory: home
      ) == .downloads
    )
    #expect(
      HostMCPPermissionChecker.detectProtectedFolder(
        workspacePath: "/Users/tester/Developer/App",
        homeDirectory: home
      ) == nil
    )

    let sampleJSON = """
      {
        "running": true,
        "permission": {
          "enabled": true,
          "unsafeAlwaysAllowAllAgents": false,
          "permittedAgents": [
            {
              "id": "AGENT-1",
              "trust": {
                "signed": {
                  "signingIdentifier": "sb.lao.agentc",
                  "teamIdentifier": "TEAM123456"
                }
              }
            }
          ],
          "permittedFolders": [
            {
              "id": "FOLDER-1",
              "subtreeRoot": "/Users/tester/Desktop/Projects/App/iOS"
            }
          ],
          "pendingRequests": [
            {
              "id": "PENDING-99",
              "description": "agentc"
            }
          ]
        }
      }
      """
    let parsed = try #require(
      HostMCPPermissionChecker.parseXcodeMCPStatusJSON(Data(sampleJSON.utf8))
    )
    #expect(parsed.running == true)
    #expect(parsed.permittedAgents.count == 1)
    #expect(parsed.permittedFolders == ["/Users/tester/Desktop/Projects/App/iOS"])
    #expect(parsed.pendingRequests.first?.id == "PENDING-99")

    // Ad-hoc signature -> error
    let adHocItem = HostMCPPermissionChecker.evaluateXcodeMCPAuthorization(
      workspacePath: "/Users/tester/Desktop/Projects/App",
      signature: HostCodeSignatureInfo(signingIdentifier: "sb.lao.agentc", teamIdentifier: nil, isAdHoc: true),
      serverStatus: parsed
    )
    #expect(adHocItem.status == .error)

    // Matching signature & matching subfolder -> ok
    let okItem = HostMCPPermissionChecker.evaluateXcodeMCPAuthorization(
      workspacePath: "/Users/tester/Desktop/Projects/App",
      signature: HostCodeSignatureInfo(
        signingIdentifier: "sb.lao.agentc", teamIdentifier: "TEAM123456", isAdHoc: false),
      serverStatus: parsed
    )
    #expect(okItem.status == .ok)

    // Matching signature & unapproved folder -> warning with allow-folder command
    let folderWarnItem = HostMCPPermissionChecker.evaluateXcodeMCPAuthorization(
      workspacePath: "/Users/tester/Developer/OtherApp",
      signature: HostCodeSignatureInfo(
        signingIdentifier: "sb.lao.agentc", teamIdentifier: "TEAM123456", isAdHoc: false),
      serverStatus: parsed
    )
    #expect(folderWarnItem.status == .warning)

    // Unapproved signed team -> warning with requestXcodeApproval + approve command from pendingRequests
    let unapprovedItem = HostMCPPermissionChecker.evaluateXcodeMCPAuthorization(
      workspacePath: "/Users/tester/Desktop/Projects/App",
      signature: HostCodeSignatureInfo(
        signingIdentifier: "sb.lao.agentc", teamIdentifier: "OTHERTEAM", isAdHoc: false),
      serverStatus: parsed
    )
    #expect(unapprovedItem.status == .warning)
    #expect(
      unapprovedItem.actions.contains { action in
        if case .requestXcodeApproval = action { return true }
        return false
      }
    )
    #expect(
      unapprovedItem.actions.contains { action in
        if case .copyCommand(let cmd, _, _) = action {
          return cmd.contains("PENDING-99")
        }
        return false
      }
    )

    // findXcodeWorkspaceOrProject prefers .xcworkspace, skips project.xcworkspace and .build
    let scanRoot = try makeTempDirectory("xcode-scan")
    defer { try? FileManager.default.removeItem(at: scanRoot) }
    let nestedProj = scanRoot.appendingPathComponent("iOS/Demo.xcodeproj", isDirectory: true)
    try FileManager.default.createDirectory(
      at: nestedProj.appendingPathComponent("project.xcworkspace", isDirectory: true),
      withIntermediateDirectories: true
    )
    let ignoredBuildWS = scanRoot.appendingPathComponent(".build/Ignored.xcworkspace", isDirectory: true)
    try FileManager.default.createDirectory(at: ignoredBuildWS, withIntermediateDirectories: true)
    #expect(
      HostMCPPermissionChecker.findXcodeWorkspaceOrProject(in: scanRoot.path)
        == nestedProj.resolvingSymlinksInPath().path
    )

    let topWS = scanRoot.appendingPathComponent("App.xcworkspace", isDirectory: true)
    try FileManager.default.createDirectory(at: topWS, withIntermediateDirectories: true)
    #expect(
      HostMCPPermissionChecker.findXcodeWorkspaceOrProject(in: scanRoot.path)
        == topWS.resolvingSymlinksInPath().path
    )
  }

  @Test("XcodeCapabilityPack discovers shallowest Xcode project in monorepo layouts")
  func discoverDefaultXcodeContainerMonorepo() throws {
    let fm = FileManager.default
    let root = try makeTempDirectory("xcode-discover")
    defer { try? fm.removeItem(at: root) }

    // 1. Empty workspace -> .none
    #expect(XcodeCapabilityPack.discoverDefaultXcodeContainer(in: root.path) == .none)

    // 2. Monorepo: depth-1 .xcodeproj beats deeper depth-2 .xcworkspace subpackages
    let iosProj = root.appendingPathComponent("Time_sentinel_iOS/Time_sentinel_iOS.xcodeproj", isDirectory: true)
    let nestedSubWS = root.appendingPathComponent("Time_sentinel_iOS/SubPkg/SubPkg.xcworkspace", isDirectory: true)
    try fm.createDirectory(at: iosProj.appendingPathComponent("project.xcworkspace", isDirectory: true), withIntermediateDirectories: true)
    try fm.createDirectory(at: nestedSubWS, withIntermediateDirectories: true)
    #expect(
      XcodeCapabilityPack.discoverDefaultXcodeContainer(in: root.path)
        == .project(relativePath: "Time_sentinel_iOS/Time_sentinel_iOS.xcodeproj", resolvedPath: iosProj.resolvingSymlinksInPath().path)
    )

    // 3. Multiple depth-1 projects -> .ambiguous
    let secondProj = root.appendingPathComponent("OtherApp/OtherApp.xcodeproj", isDirectory: true)
    try fm.createDirectory(at: secondProj, withIntermediateDirectories: true)
    #expect(
      XcodeCapabilityPack.discoverDefaultXcodeContainer(in: root.path)
        == .ambiguous(candidates: [
          "OtherApp/OtherApp.xcodeproj",
          "Time_sentinel_iOS/Time_sentinel_iOS.xcodeproj",
        ])
    )

    // 4. Root-level Package.swift / .xcodeproj -> .useRoot
    try Data("// swift-tools-version: 6.0\n".utf8).write(to: root.appendingPathComponent("Package.swift"))
    #expect(XcodeCapabilityPack.discoverDefaultXcodeContainer(in: root.path) == .useRoot)
  }

  // MARK: - Helpers

  private func makeTempDirectory(_ prefix: String) throws -> URL {
    let dir = URL(fileURLWithPath: "/tmp/\(prefix)-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
  }

  private func runGit(_ arguments: [String], in directory: URL) throws {
    let proc = Process()
    proc.executableURL = URL(fileURLWithPath: "/usr/bin/git")
    proc.arguments = arguments
    proc.currentDirectoryURL = directory
    proc.standardOutput = FileHandle.nullDevice
    proc.standardError = FileHandle.nullDevice
    try proc.run()
    proc.waitUntilExit()
    guard proc.terminationStatus == 0 else {
      throw NSError(
        domain: "HostMCPGatewayTests", code: Int(proc.terminationStatus),
        userInfo: [NSLocalizedDescriptionKey: "git \(arguments.joined(separator: " ")) failed"])
    }
  }
}
