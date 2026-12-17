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
  let attachment: HostBridgeAttachment
  let manifest: BridgeManifest
  private let root: URL
  private let listener: Int32
  private let mappings: [String: HostBinaryMapping]
  private let allowRequests: Bool
  private let workspace: String
  private let hostEnvironment: [String: String]
  private struct State {
    var stopped = false
    var connections: Set<Int32> = []
    var sessionMappings: [String: HostBinaryMapping] = [:]
  }
  private let state = Mutex(State())
  private let workers = DispatchGroup()

  init(
    mappings declarations: [HostBinaryMapping],
    workspace: String,
    containerWorkspacePath: String? = nil,
    allowRequests: Bool = false
  ) throws {
    try Self.validate(declarations)
    self.workspace = workspace
    self.allowRequests = allowRequests
    self.hostEnvironment = Self.sanitizedHostEnvironment(ProcessInfo.processInfo.environment)
    var mappings: [String: HostBinaryMapping] = [:]
    var entries: [BridgeManifest.Entry] = []
    for mapping in declarations {
      let id = UUID().uuidString
      mappings[id] = mapping
      entries.append(
        .init(
          id: id, path: mapping.containerPath, forwardEnvironment: mapping.forwardEnvironment ?? [])
      )
    }
    self.mappings = mappings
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
    let readOnlyHostMounts = Self.implicitReadOnlyHostMounts(
      for: declarations, allowRequests: allowRequests)
    attachment = .init(
      directory: directory.path, socket: socket, readOnlyHostMounts: readOnlyHostMounts)
    try FileManager.default.createDirectory(
      at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    do {
      try FileManager.default.createDirectory(
        at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o755])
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

  static func sanitizedHostEnvironment(_ raw: [String: String]) -> [String: String] {
    var result = raw.filter { key, _ in
      key != "LANGUAGE" && !key.hasPrefix("LC_")
    }
    result["TZ"] = "UTC"
    result["LANG"] = "C.UTF-8"
    result["LC_ALL"] = "C.UTF-8"
    return result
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
    do {
      let request = try connection.readLaunch()
      guard request.version == 1, request.token == manifest.token else {
        throw BridgeError("Unauthorized host bridge launch")
      }
      let mapping: HostBinaryMapping
      var emitShimCommand: String? = nil
      if request.mapping == BridgeLaunch.requestMapping {
        guard allowRequests, let requested = request.requestedCommand,
          !requested.isEmpty, !requested.contains("/"), !requested.contains("\0"),
          requested != ".", requested != ".."
        else {
          throw BridgeError("Unauthorized host bridge request")
        }
        if let existing = findAuthorizedMapping(forCommandName: requested) {
          mapping = existing
        } else {
          guard let resolvedHost = HostCommandResolver.resolve(requested) else {
            throw BridgeError("Host command '\(requested)' was not found on this Mac")
          }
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
            throw BridgeError("Host command '\(requested)' was denied by user")
          case .once:
            mapping = HostBinaryMapping(
              containerPath: HostCommandResolver.containerSafePath(for: requested),
              hostCommand: resolvedHost,
              forwardArguments: true
            )
          case .session:
            let approved = HostBinaryMapping(
              containerPath: HostCommandResolver.containerSafePath(for: requested),
              hostCommand: resolvedHost,
              forwardArguments: true
            )
            state.withLock { $0.sessionMappings[requested] = approved }
            mapping = approved
            emitShimCommand = requested
          case .always:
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
          throw BridgeError("Unauthorized host bridge launch")
        }
        mapping = configured
      }
      guard !request.arguments.contains(where: { $0.contains("\0") }),
        mapping.forwardArguments != false || request.arguments.isEmpty
      else {
        throw BridgeError("Host bridge arguments are not permitted")
      }
      let environment = try Self.environment(for: request, mapping: mapping, host: hostEnvironment)
      let effectiveCwd = Self.resolveExecutionCwd(
        workspace: workspace, relativeCwd: request.relativeCwd)
      let process = try HostBridgeProcess(
        command: mapping.hostCommand, arguments: (mapping.arguments ?? []) + request.arguments,
        environment: environment, cwd: effectiveCwd)
      if let shimCmd = emitShimCommand {
        try connection.enqueue(.init(.shim, Data(shimCmd.utf8)))
      }
      try process.relay(connection)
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

  /// Host directories that bridged tools reference by absolute host path in their output
  /// (for example, `xcrun agent plugin path --plugin-format claude` prints a path under
  /// `~/Library/Developer/Xcode/CodingAssistant/ExportedPlugins`). Mounting them read-only
  /// at the exact same path inside the container lets guest agents resolve and link them.
  static func implicitReadOnlyHostMounts(
    for declarations: [HostBinaryMapping],
    allowRequests: Bool,
    homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
    fileManager: FileManager = .default
  ) -> [String] {
    #if os(macOS)
      let hasExplicitXcrun = declarations.contains { mapping in
        URL(fileURLWithPath: mapping.hostCommand).lastPathComponent == "xcrun"
      }
      let codingAssistantDir =
        homeDirectory
        .appendingPathComponent("Library/Developer/Xcode/CodingAssistant", isDirectory: true)
      let exportedPluginsDir =
        codingAssistantDir
        .appendingPathComponent("ExportedPlugins", isDirectory: true)

      guard
        hasExplicitXcrun
          || (allowRequests && fileManager.fileExists(atPath: codingAssistantDir.path))
      else {
        return []
      }

      try? fileManager.createDirectory(
        at: exportedPluginsDir, withIntermediateDirectories: true)
      var isDirectory: ObjCBool = false
      guard
        fileManager.fileExists(atPath: exportedPluginsDir.path, isDirectory: &isDirectory),
        isDirectory.boolValue
      else {
        return []
      }
      return [exportedPluginsDir.standardizedFileURL.path]
    #else
      return []
    #endif
  }
}
