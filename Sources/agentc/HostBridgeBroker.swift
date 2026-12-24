import AgentIsolation
import Dispatch
import HostBridge
import Synchronization

#if canImport(FoundationEssentials)
  import FoundationEssentials
#else
  import Foundation
#endif
#if canImport(Darwin)
  import Darwin
#elseif canImport(Glibc)
  import Glibc
#else
  import Musl
#endif

/// One broker per container. A bounded number of blocking IO workers keeps the
/// POSIX loops off Swift's cooperative executor without unbounded task queues.
final class HostBridgeBroker: Sendable {
  static let xcodePluginsContainerPath = "/usr/local/share/xcode-plugins"

  let attachment: HostBridgeAttachment
  let manifest: BridgeManifest
  private let root: URL
  private let listener: Int32
  private let mappings: [String: HostBinaryMapping]
  /// Whichever way one of these is requested, it runs as the restricted account.
  private let macToolPaths: Set<String>
  private let account: RestrictedAccount
  private let allowRequests: Bool
  private let workspace: String
  private let sessionId: String?
  private let profile: String?
  private let hostEnvironment: [String: String]
  private let pathRouter: PathNATRouter?
  private let hostMcpMappingId: String?
  private let hostMCPGateway: HostMCPGateway?
  private let translatorMappingId: String?
  private let translatorGateway: TranslatorGateway?
  private struct State {
    var stopped = false
    var connections: Set<Int32> = []
    var sessionMappings: [String: HostBinaryMapping] = [:]
  }
  private let state = Mutex(State())
  private let workers = DispatchGroup()

  init(
    mappings: [HostBinaryMapping],
    macTools: [MacTool] = [],
    account: RestrictedAccount = .standard,
    workspace: String,
    containerWorkspacePath: String? = nil,
    allowRequests: Bool = false,
    personaTimezone: String? = nil,
    personaLocale: String? = nil,
    pathRouter: PathNATRouter? = nil,
    sessionId: String? = nil,
    profile: String? = nil,
    hostMCPSettings: HostMCPSettings? = nil,
    translatorConfig: TranslatorConfig? = nil,
    translatorPluginSourceDir: URL? = nil,
    translationEnabled: Bool = true,
    extensionsConfig: ClaudeExtensionsConfig? = nil,
    statusLineConfig: StatusLineConfig? = nil,
    statusLineSourceDir: URL? = nil,
    statusLineRegionCode: String? = nil,
    agentName: String? = nil,
    hostMCPTraceStore: HostMCPTraceStore = .shared,
    hostMCPTelemetryStore: TelemetryStore? = .shared,
    emitHostMCPLiveFlow: Bool = true,
    hostMCPApprovalHandler: (@Sendable (HostMCPApprovalContext) -> HostBridgeApprovalDecision)? = nil
  ) throws {
    // A tool enabled for the restricted account replaces one that would run as the user.
    let toolPaths = Set(macTools.map(\.containerPath))
    let declarations = mappings.filter { !toolPaths.contains($0.containerPath) }
    let toolMappings = macTools.map {
      HostBinaryMapping(
        containerPath: $0.containerPath, hostCommand: $0.hostPath,
        forwardEnvironment: MacTool.forwardedEnvironment)
    }
    try Self.validate(declarations + toolMappings)
    self.account = account
    self.workspace = workspace
    self.allowRequests = allowRequests
    self.sessionId = sessionId
    self.profile = profile
    self.pathRouter = pathRouter
    let sanitizedEnv = Self.sanitizedHostEnvironment(
      ProcessInfo.processInfo.environment,
      timezone: personaTimezone,
      locale: personaLocale)
    self.hostEnvironment = sanitizedEnv
    var mappings: [String: HostBinaryMapping] = [:]
    var entries: [BridgeManifest.Entry] = []
    for mapping in declarations + toolMappings {
      let id = UUID().uuidString
      mappings[id] = mapping
      entries.append(
        .init(
          id: id, path: mapping.containerPath, forwardEnvironment: mapping.forwardEnvironment ?? [])
      )
    }
    if let hostMCPSettings, hostMCPSettings.effectiveEnabled {
      let mcpId = UUID().uuidString
      self.hostMcpMappingId = mcpId
      if !entries.contains(where: { $0.path == ClaudeMCPInjector.containerExecutablePath }) {
        entries.append(
          .init(
            id: mcpId,
            path: ClaudeMCPInjector.containerExecutablePath,
            forwardEnvironment: []
          )
        )
      }
      let effectiveMCPRouter: PathNATRouter?
      if let pathRouter {
        effectiveMCPRouter = pathRouter
      } else if let containerWorkspacePath, containerWorkspacePath != workspace {
        let canonicalWorkspace = URL(fileURLWithPath: workspace).resolvingSymlinksInPath().path
        effectiveMCPRouter = PathNATRouter(
          configuration: .init(
            routes: [
              .init(hostPrefix: workspace, guestPrefix: containerWorkspacePath),
              .init(hostPrefix: canonicalWorkspace, guestPrefix: containerWorkspacePath),
            ],
            hostHomePrefix: nil,
            homebrewGuestPrefix: nil,
            redactMacOSTempFolders: false
          )
        )
      } else {
        effectiveMCPRouter = nil
      }
      self.hostMCPGateway = HostMCPGateway(
        settings: hostMCPSettings,
        workspace: workspace,
        sessionId: sessionId ?? UUID().uuidString,
        profile: profile,
        agent: agentName,
        hostEnvironment: sanitizedEnv,
        pathRouter: effectiveMCPRouter,
        traceStore: hostMCPTraceStore,
        telemetryStore: hostMCPTelemetryStore,
        emitLiveFlowEvents: emitHostMCPLiveFlow,
        approvalHandler: hostMCPApprovalHandler
      )
    } else {
      self.hostMcpMappingId = nil
      self.hostMCPGateway = nil
    }
    let resolvedExtensions = extensionsConfig ?? ClaudeExtensionsConfig()
    let hasExtensionPlugin =
      translatorPluginSourceDir != nil
      && (translatorConfig != nil
        || resolvedExtensions.privacy.enabled
        || resolvedExtensions.notifications.enabled)
    let hasStatusLine = (statusLineConfig?.enabled == true) && (statusLineSourceDir != nil)

    if hasExtensionPlugin {
      let translatorId = UUID().uuidString
      self.translatorMappingId = translatorId
      if !entries.contains(where: { $0.path == TranslatorGateway.containerExecutablePath }) {
        entries.append(
          .init(
            id: translatorId,
            path: TranslatorGateway.containerExecutablePath,
            forwardEnvironment: []
          )
        )
      }
      self.translatorGateway = TranslatorGateway(
        sessionId: sessionId,
        workspacePath: workspace,
        profile: profile
      )
    } else {
      self.translatorMappingId = nil
      self.translatorGateway = nil
    }
    self.mappings = mappings
    self.macToolPaths = toolPaths
    manifest = .init(
      token: UUID().uuidString + UUID().uuidString,
      workspacePath: containerWorkspacePath,
      entries: entries,
      allowRequests: allowRequests ? true : nil
    )
    // A short path is necessary on Darwin (sun_path is only 104 bytes). The
    // private parent is never mounted; the readable guest subtree is mounted RO.
    root = URL(fileURLWithPath: "/tmp/agentc-bridge-\(UUID().uuidString)")
    let directory = root.appendingPathComponent("guest")
    let socket = root.appendingPathComponent("socket").path
    var readOnlyMounts = Self.implicitReadOnlyMounts(for: declarations)
    let stagedTranslatorDir = root.appendingPathComponent("translator-plugin")
    if hasExtensionPlugin {
      readOnlyMounts.append(
        .init(
          hostPath: stagedTranslatorDir.path,
          containerPath: TranslatorPluginManager.containerPluginPath
        ))
    }
    let stagedStatusLineDir = root.appendingPathComponent("statusline")
    if hasStatusLine {
      readOnlyMounts.append(
        .init(
          hostPath: stagedStatusLineDir.path,
          containerPath: ClaudeStatusLineManager.containerDirPath
        ))
    }
    attachment = .init(
      directory: directory.path, socket: socket, readOnlyMounts: readOnlyMounts)
    try FileManager.default.createDirectory(
      at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    do {
      try FileManager.default.createDirectory(
        at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o755])
      if hasExtensionPlugin, let translatorPluginSourceDir {
        try TranslatorPluginManager.stageSessionPlugin(
          from: translatorPluginSourceDir,
          to: stagedTranslatorDir,
          config: translatorConfig ?? TranslatorConfig(),
          translationEnabled: translationEnabled && translatorConfig != nil,
          extensions: resolvedExtensions,
          workspaceName: URL(fileURLWithPath: workspace).lastPathComponent
        )
      }
      if hasStatusLine, let statusLineConfig, let statusLineSourceDir {
        try ClaudeStatusLineManager.stageSessionStatusLine(
          from: statusLineSourceDir,
          to: stagedStatusLineDir,
          config: statusLineConfig,
          regionCode: statusLineRegionCode
        )
      }
      try JSONEncoder().encode(manifest).write(
        to: directory.appendingPathComponent("manifest.json"))
      try FileManager.default.setAttributes(
        [.posixPermissions: 0o644],
        ofItemAtPath: directory.appendingPathComponent("manifest.json").path)
      // Relay/bind target must exist inside the read-only manifest mount.
      try Data().write(to: directory.appendingPathComponent("socket"))
      listener = try BridgePOSIX.socket(path: socket, listening: true)
    } catch {
      try? FileManager.default.removeItem(at: root)
      throw error
    }
    // The private parent protects host access; the guest may have a different uid.
    chmod(socket, 0o666)
    workers.enter()
    // Long-lived poll loops must not occupy the shared global worker pool:
    // callers can be waiting synchronously for work that pool has yet to start.
    DispatchQueue(label: "agentc.host-bridge.accept").async { [self] in
      defer {
        close(listener)
        workers.leave()
      }
      acceptConnections()
    }
  }

  static func validate(_ mappings: [HostBinaryMapping]) throws {
    var paths: Set<String> = []
    for mapping in mappings {
      let path = mapping.containerPath
      let components = path.split(separator: "/", omittingEmptySubsequences: false)
      guard path.hasPrefix("/"), !path.contains("\0"), path != "/",
        !components.dropFirst().contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }),
        paths.insert(path).inserted,
        !["/proc", "/sys", "/dev", "/etc", "/run", "/agent-isolation", "/entrypoint-bootstrap"]
          .contains(where: { path == $0 || path.hasPrefix($0 + "/") })
      else { throw BridgeError("Invalid, reserved, or duplicate host bridge path: \(path)") }
      guard HostCommandResolver.isExecutableRegularFile(mapping.hostCommand)
      else {
        if HostCommandResolver.isDirectory(mapping.hostCommand) {
          throw BridgeError(
            "Host command must be an executable file, not a directory: \(mapping.hostCommand)")
        }
        throw BridgeError(
          "Host command must be an absolute executable path: \(mapping.hostCommand)")
      }
      guard !(mapping.arguments ?? []).contains(where: { $0.contains("\0") }) else {
        throw BridgeError("Host bridge arguments cannot contain NUL")
      }
      for name in mapping.forwardEnvironment ?? [] {
        guard !name.isEmpty, !name.contains("="), !name.contains("\0"),
          !name.contains("*"), !name.hasPrefix("AGENTC_")
        else {
          throw BridgeError("Invalid host bridge environment name: \(name)")
        }
      }
    }
  }

  static func sanitizedHostEnvironment(
    _ raw: [String: String],
    timezone: String? = nil,
    locale: String? = nil
  ) -> [String: String] {
    var result = raw.filter { key, _ in
      key != "LANGUAGE" && !key.hasPrefix("LC_")
    }
    let validatedTimezone = sanitizedEnvironmentToken(timezone)
    let validatedLocale = sanitizedEnvironmentToken(locale)
    result["TZ"] = validatedTimezone ?? "UTC"
    result["LANG"] = validatedLocale ?? "C.UTF-8"
    result["LC_ALL"] = validatedLocale ?? "C.UTF-8"
    if let language = languageTag(from: validatedLocale) {
      result["LANGUAGE"] = language
    }
    return result
  }

  private static func sanitizedEnvironmentToken(_ value: String?) -> String? {
    guard let raw = value else { return nil }
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty,
      !trimmed.contains(where: { $0 == "\0" || $0.isWhitespace })
    else {
      return nil
    }
    return trimmed
  }

  private static func languageTag(from locale: String?) -> String? {
    guard let locale else { return nil }
    let withoutModifier = locale.split(separator: "@", maxSplits: 1).first.map(String.init) ?? locale
    let base =
      withoutModifier.split(separator: ".", maxSplits: 1).first.map(String.init) ?? withoutModifier
    guard !base.isEmpty, base != "C", base != "POSIX" else { return nil }
    if let underscore = base.firstIndex(of: "_") {
      let primary = String(base[..<underscore])
      if !primary.isEmpty && primary != base {
        return "\(base):\(primary)"
      }
    }
    return base
  }

  static func environment(
    for request: BridgeLaunch, mapping: HostBinaryMapping, host: [String: String]
  ) throws -> [String: String] {
    let allowed = Set(mapping.forwardEnvironment ?? [])
    guard
      request.environment.allSatisfy({
        allowed.contains($0.key) && !$0.value.contains("\0")
      })
    else { throw BridgeError("Host bridge environment is outside the allow list") }
    return host.merging(request.environment) { _, forwarded in forwarded }
  }

  /// Stops accepting, interrupts every IO loop, waits for child reaping, then
  /// removes credentials. Safe to call repeatedly, but never from a worker.
  func stop() {
    hostMCPGateway?.cancelBackgroundJobs()
    state.withLock {
      $0.stopped = true
      for fd in $0.connections { _ = shutdown(fd, Int32(SHUT_RDWR)) }
    }
    workers.wait()
    try? FileManager.default.removeItem(at: root)
  }

  private func acceptConnections() {
    while !state.withLock({ $0.stopped }) {
      var descriptors = [pollfd(fd: listener, events: Int16(POLLIN), revents: 0)]
      do { try BridgePOSIX.poll(&descriptors) } catch { return }
      guard descriptors[0].revents != 0 else { continue }
      let fd = BridgePOSIX.accept(listener)
      guard fd >= 0 else { continue }
      do { try BridgePOSIX.configureSocket(fd) } catch {
        close(fd)
        continue
      }
      let admitted = state.withLock { state -> Bool in
        guard !state.stopped, state.connections.count < 32 else { return false }
        state.connections.insert(fd)
        workers.enter()
        return true
      }
      guard admitted else {
        close(fd)
        continue
      }
      DispatchQueue(label: "agentc.host-bridge.connection").async { [self] in
        serve(fd)
        workers.leave()
      }
    }
  }

  private func serve(_ fd: Int32) {
    // Do not change the host application's global signal disposition. Blocking
    // SIGPIPE on this worker converts broken pipes into ordinary write errors.
    var mask = sigset_t()
    var previous = sigset_t()
    sigemptyset(&mask)
    sigaddset(&mask, SIGPIPE)
    pthread_sigmask(SIG_BLOCK, &mask, &previous)
    defer {
      var pending = sigset_t()
      sigpending(&pending)
      if sigismember(&pending, SIGPIPE) == 1 {
        var number: Int32 = 0
        sigwait(&mask, &number)
      }
      pthread_sigmask(SIG_SETMASK, &previous, nil)
    }
    let connection = BridgeConnection(fd: fd)
    defer {
      state.withLock { _ = $0.connections.remove(fd) }
      withExtendedLifetime(connection) {}
    }
    let flowId = "hb-\(UUID().uuidString.prefix(10))"
    let startedAt = Date()
    let wsName = URL(fileURLWithPath: workspace).lastPathComponent
    var commandName = "host-exec"
    var rewritesIn = 0
    var detailPreview: String? = nil
    var capturedArgs: [String] = []
    var capturedArgsTruncated = false
    var capturedCwd: String? = nil
    var capturedHostPath: String? = nil
    var capturedAuthorization: String? = nil
    var capturedReason: String? = nil
    var capturedPathRewrites: [LiveFlowPathRewrite] = []

    func updateCapturedCommand(
      command: String,
      arguments: [String],
      cwd: String?,
      reason: String? = nil
    ) {
      commandName = command
      let clamped = LiveFlowHostExecInfo.clampedArguments(arguments)
      capturedArgs = clamped.arguments
      capturedArgsTruncated = clamped.truncated
      let trimmedCwd = cwd?.trimmingCharacters(in: .whitespacesAndNewlines)
      capturedCwd = (trimmedCwd?.isEmpty == false)
        ? LiveFlowHostExecInfo.truncateUTF8(trimmedCwd!, maxBytes: LiveFlowHostExecInfo.maxSingleFieldBytes)
        : nil
      if let reason {
        let trimmedReason = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedReason.isEmpty {
          capturedReason = LiveFlowHostExecInfo.truncateUTF8(
            trimmedReason, maxBytes: LiveFlowHostExecInfo.maxSingleFieldBytes)
        }
      }
      let info = LiveFlowHostExecInfo(
        command: commandName,
        arguments: capturedArgs,
        argumentsTruncated: capturedArgsTruncated,
        cwd: capturedCwd,
        hostPath: capturedHostPath,
        authorization: capturedAuthorization,
        reason: capturedReason,
        pathRewrites: capturedPathRewrites
      )
      detailPreview = LiveFlowHostExecInfo.truncateUTF8(
        info.formattedCommandLine,
        maxBytes: LiveFlowHostExecInfo.maxDetailPreviewChars
      )
    }

    func emitBridgeFlow(
      phase: LiveFlowPhase,
      bytesUp: Int64 = 0,
      bytesDown: Int64 = 0,
      ttftMs: Int? = nil,
      rewritesOut: Int = 0,
      exitCode: Int? = nil,
      errorMessage: String? = nil,
      detail: String? = nil
    ) {
      let durationMs = max(0, Int(Date().timeIntervalSince(startedAt) * 1000))
      let targetKey = "hb:\(commandName)"
      var subParts = ["HostBridge"]
      if pathRouter != nil {
        subParts.append("PathNAT ↑\(rewritesIn) ↓\(rewritesOut)")
      }
      let hostExec = LiveFlowHostExecInfo(
        command: commandName,
        arguments: capturedArgs,
        argumentsTruncated: capturedArgsTruncated,
        cwd: capturedCwd,
        hostPath: capturedHostPath,
        authorization: capturedAuthorization,
        reason: capturedReason,
        pathRewrites: capturedPathRewrites
      )
      LiveFlowClient.shared.emit(
        LiveFlowEvent(
          id: flowId,
          sessionId: sessionId,
          workspacePath: workspace,
          workspaceName: wsName,
          profile: profile,
          channel: .hostBridge,
          phase: phase,
          title: commandName,
          subtitle: subParts.joined(separator: " · "),
          targetKey: targetKey,
          targetLabel: "host: \(commandName)",
          hops: [
            .init(id: "hb-pathnat", label: pathRouter != nil ? "HostBridge + PathNAT" : "HostBridge", role: "transit"),
            .init(id: targetKey, label: "macOS \(commandName)", role: "host"),
          ],
          bytesUp: bytesUp,
          bytesDown: bytesDown,
          ttftMs: ttftMs,
          durationMs: phase.isTerminal ? durationMs : nil,
          pathRewritesIn: rewritesIn,
          pathRewritesOut: rewritesOut,
          statusCode: exitCode,
          errorMessage: errorMessage,
          detail: detail ?? detailPreview,
          hostExec: hostExec
        )
      )
    }

    do {
      let request = try connection.readLaunch()
      guard request.version == 1, request.token == manifest.token else {
        throw BridgeError("Unauthorized host bridge launch")
      }
      if let hostMcpMappingId, let hostMCPGateway, request.mapping == hostMcpMappingId {
        try HostMCPBridgeTransport.serve(
          connection: connection,
          gateway: hostMCPGateway,
          isStopped: { [self] in state.withLock { $0.stopped } }
        )
        return
      }
      if let translatorMappingId, let translatorGateway, request.mapping == translatorMappingId {
        try TranslatorBridgeTransport.serve(
          connection: connection,
          gateway: translatorGateway,
          isStopped: { [self] in state.withLock { $0.stopped } }
        )
        return
      }
      let mapping: HostBinaryMapping
      var emitShimCommand: String? = nil
      if request.mapping == BridgeLaunch.requestMapping {
        guard allowRequests, let requested = request.requestedCommand,
          !requested.isEmpty, !requested.contains("/"), !requested.contains("\0"),
          requested != ".", requested != ".."
        else {
          emitBridgeFlow(phase: .blocked, errorMessage: "Unauthorized host bridge request")
          throw BridgeError("Unauthorized host bridge request")
        }
        updateCapturedCommand(
          command: requested,
          arguments: request.arguments,
          cwd: request.relativeCwd,
          reason: request.reason
        )
        if let existing = findAuthorizedMapping(forCommandName: requested) {
          mapping = existing
          capturedHostPath = existing.hostCommand
          capturedAuthorization = state.withLock({ $0.sessionMappings[requested] != nil })
            ? "cached" : "configured"
        } else {
          guard let resolvedHost = HostCommandResolver.resolve(requested) else {
            emitBridgeFlow(phase: .failed, errorMessage: "Host command '\(requested)' not found")
            throw BridgeError("Host command '\(requested)' was not found")
          }
          capturedHostPath = resolvedHost
          emitBridgeFlow(phase: .started, detail: "Awaiting approval · \(detailPreview ?? requested)")
          let approvalReq = HostBridgeApprovalRequest(
            id: UUID().uuidString,
            workspacePath: workspace,
            workspaceName: URL(fileURLWithPath: workspace).lastPathComponent,
            command: requested,
            hostPath: resolvedHost,
            arguments: request.arguments,
            reason: request.reason,
            createdAt: Date().timeIntervalSince1970,
            pid: getpid()
          )
          let decision: HostBridgeApprovalDecision
          if let autoPolicy = HostBridgeApprovalStore.loadApprovalPolicy(workspacePath: workspace) {
            HostBridgeApprovalStore.recordHistory(request: approvalReq, decision: autoPolicy)
            decision = autoPolicy
          } else {
            decision = HostBridgeApprovalStore.requestApproval(
              approvalReq,
              isCancelled: { [self] in state.withLock { $0.stopped } }
            )
          }
          switch decision {
          case .deny:
            capturedAuthorization = "deny"
            emitBridgeFlow(phase: .blocked, errorMessage: "Denied by user")
            throw BridgeError("Host command '\(requested)' was denied by user")
          case .once:
            capturedAuthorization = "once"
            mapping = HostBinaryMapping(
              containerPath: HostCommandResolver.containerSafePath(for: requested),
              hostCommand: resolvedHost,
              forwardArguments: true
            )
          case .session:
            capturedAuthorization = "session"
            let approved = HostBinaryMapping(
              containerPath: HostCommandResolver.containerSafePath(for: requested),
              hostCommand: resolvedHost,
              forwardArguments: true
            )
            state.withLock { $0.sessionMappings[requested] = approved }
            mapping = approved
            emitShimCommand = requested
          case .always:
            capturedAuthorization = "always"
            let approved = HostBinaryMapping(
              containerPath: HostCommandResolver.containerSafePath(for: requested),
              hostCommand: resolvedHost,
              forwardArguments: true
            )
            state.withLock { $0.sessionMappings[requested] = approved }
            try? HostBridgeApprovalStore.persistAlwaysMapping(
              workspacePath: workspace, command: requested, hostPath: resolvedHost)
            mapping = approved
            emitShimCommand = requested
          }
        }
      } else {
        guard let configured = mappings[request.mapping] else {
          emitBridgeFlow(phase: .blocked, errorMessage: "Unauthorized host bridge launch")
          throw BridgeError("Unauthorized host bridge launch")
        }
        mapping = configured
        capturedHostPath = configured.hostCommand
        capturedAuthorization = "configured"
        updateCapturedCommand(
          command: URL(fileURLWithPath: configured.hostCommand).lastPathComponent,
          arguments: request.arguments,
          cwd: request.relativeCwd,
          reason: request.reason
        )
      }
      guard !request.arguments.contains(where: { $0.contains("\0") }),
        mapping.forwardArguments != false || request.arguments.isEmpty
      else {
        emitBridgeFlow(phase: .blocked, errorMessage: "Arguments not permitted")
        throw BridgeError("Host bridge arguments are not permitted")
      }
      let forwardedArguments: [String]
      if let pathRouter {
        forwardedArguments = request.arguments.map { arg in
          let restored = pathRouter.restoreGuestArgument(arg)
          if restored != arg {
            rewritesIn += 1
            if capturedPathRewrites.count < LiveFlowHostExecInfo.maxPathRewrites {
              capturedPathRewrites.append(
                LiveFlowPathRewrite(
                  from: LiveFlowHostExecInfo.truncateUTF8(
                    arg, maxBytes: LiveFlowHostExecInfo.maxSingleFieldBytes),
                  to: LiveFlowHostExecInfo.truncateUTF8(
                    restored, maxBytes: LiveFlowHostExecInfo.maxSingleFieldBytes)
                )
              )
            }
          }
          return restored
        }
      } else {
        forwardedArguments = request.arguments
      }
      emitBridgeFlow(phase: .forwarding)
      let isMacTool = macToolPaths.contains(mapping.containerPath)
      let environment = try Self.environment(
        for: request, mapping: mapping,
        host: isMacTool
          ? hostEnvironment.filter { ["TZ", "LANG", "LC_ALL"].contains($0.key) } : hostEnvironment)
      let effectiveCwd = Self.resolveExecutionCwd(
        workspace: workspace, relativeCwd: request.relativeCwd)
      let process = try HostBridgeProcess(
        command: mapping.hostCommand, arguments: (mapping.arguments ?? []) + forwardedArguments,
        environment: environment, cwd: effectiveCwd, account: isMacTool ? account : nil)
      if let shimCmd = emitShimCommand {
        try connection.enqueue(.init(.shim, Data(shimCmd.utf8)))
      }
      let stdoutFilter = pathRouter.map { PathNATStreamFilter(router: $0, direction: .hostToGuest) }
      let stderrFilter = pathRouter.map { PathNATStreamFilter(router: $0, direction: .hostToGuest) }
      let relayStats = try process.relay(
        connection,
        stdoutFilter: stdoutFilter,
        stderrFilter: stderrFilter,
        onProgress: { bytesUp, bytesDown, rewritesOut, ttftMs in
          emitBridgeFlow(
            phase: .responding,
            bytesUp: bytesUp,
            bytesDown: bytesDown,
            ttftMs: ttftMs,
            rewritesOut: rewritesOut
          )
        }
      )
      let ok = relayStats.exitCode == 0
      emitBridgeFlow(
        phase: ok ? .done : .failed,
        bytesUp: relayStats.bytesUp,
        bytesDown: relayStats.bytesDown,
        ttftMs: relayStats.ttftMs,
        rewritesOut: relayStats.rewritesOut,
        exitCode: Int(relayStats.exitCode),
        errorMessage: ok ? nil : "exit \(relayStats.exitCode)"
      )
    } catch {
      // No host paths, environment values, or raw POSIX errors are leaked to the guest.
      let message = (error as? BridgeError)?.description ?? "Bridge execution failed"
      try? connection.enqueue(.init(.failure, Data(message.utf8)))
      try? connection.flush()
    }
  }

  private func findAuthorizedMapping(forCommandName name: String) -> HostBinaryMapping? {
    if let cached = state.withLock({ $0.sessionMappings[name] }) {
      return cached
    }
    let hostPrefixed = "host-\(name)"
    for mapping in mappings.values {
      let base = URL(fileURLWithPath: mapping.containerPath).lastPathComponent
      if base == name || base == hostPrefixed {
        return mapping
      }
    }
    return nil
  }

  /// Resolves a guest-supplied workspace-relative subdirectory to a host directory,
  /// failing closed back to `workspace` if the path escapes the canonical workspace
  /// root (e.g. via `..`, absolute paths, NUL bytes, or symlinks).
  static func resolveExecutionCwd(workspace: String, relativeCwd: String?) -> String {
    guard let raw = relativeCwd, !raw.isEmpty, !raw.hasPrefix("/"), !raw.contains("\0") else {
      return workspace
    }
    let parts = raw.split(separator: "/", omittingEmptySubsequences: false)
    guard !parts.isEmpty,
      !parts.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." })
    else {
      return workspace
    }
    let canonicalRoot = URL(fileURLWithPath: workspace).resolvingSymlinksInPath().path
    let candidate = URL(fileURLWithPath: canonicalRoot).appendingPathComponent(raw)
      .resolvingSymlinksInPath().path
    guard candidate == canonicalRoot || candidate.hasPrefix(canonicalRoot + "/") else {
      return workspace
    }
    var isDir: ObjCBool = false
    guard FileManager.default.fileExists(atPath: candidate, isDirectory: &isDir),
      isDir.boolValue
    else {
      return workspace
    }
    return candidate
  }

  /// Host directories that explicitly bridged tools reference by absolute host path
  /// (for example, `xcrun agent plugin path --plugin-format claude` prints a path under
  /// `~/Library/Developer/Xcode/CodingAssistant/ExportedPlugins`). Mounted read-only
  /// at a neutral container path so guest agents can read plugins without seeing `/Users/...`.
  static func implicitReadOnlyMounts(
    for declarations: [HostBinaryMapping],
    homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
    fileManager: FileManager = .default
  ) -> [HostBridgeAttachment.ReadOnlyMount] {
    #if os(macOS)
      let hasExplicitXcrun = declarations.contains { mapping in
        URL(fileURLWithPath: mapping.hostCommand).lastPathComponent == "xcrun"
      }
      guard hasExplicitXcrun else {
        return []
      }

      let exportedPluginsDir =
        homeDirectory
        .appendingPathComponent(
          "Library/Developer/Xcode/CodingAssistant/ExportedPlugins", isDirectory: true)
      try? fileManager.createDirectory(
        at: exportedPluginsDir, withIntermediateDirectories: true)
      var isDirectory: ObjCBool = false
      guard
        fileManager.fileExists(atPath: exportedPluginsDir.path, isDirectory: &isDirectory),
        isDirectory.boolValue
      else {
        return []
      }
      return [
        .init(
          hostPath: exportedPluginsDir.standardizedFileURL.path,
          containerPath: xcodePluginsContainerPath)
      ]
    #else
      return []
    #endif
  }
}
