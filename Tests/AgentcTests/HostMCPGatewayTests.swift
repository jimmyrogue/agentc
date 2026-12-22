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
        hostMCPTraceStore: traceStore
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
      approvalHandler: { _ in
        promptCount.increment()
        return .session
      }
    )

    for callIndex in 1...2 {
      // Trigger git_push with invalid raw force=true so it fails safely AFTER approval
      // without executing any external network operation.
      let resp = await sessionGateway.handleRequest(
        JSONRPCRequest(
          jsonrpc: "2.0",
          id: .int(callIndex),
          method: "tools/call",
          params: [
            "name": "git_push",
            "arguments": ["force": true],
          ]
        )
      )
      let resObj = try #require(resp?.result?.objectValue)
      #expect(resObj["isError"]?.boolValue == true)
      let msg = resObj["content"]?.arrayValue?.first?.objectValue?["text"]?.stringValue ?? ""
      #expect(msg.contains("forceWithLease"))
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
      traceStore: traceStore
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
