#if canImport(FoundationEssentials)
  import FoundationEssentials
#else
  import Foundation
#endif

/// A protocol that defines the interface for a container runtime, which is responsible for
/// managing container images and running containers.
///
/// This protocol and its parts are intentionally designed to be minimal and flexible as long as
/// they can cover the needs of running isolated agent sessions.
/// The implementation details are left to the conforming types, allowing for different container
/// runtimes (e.g., Docker, Podman, custom runtimes) to be used as needed.
/// `Image` and `Container` are associated types that represent the container image and container
/// instances managed by the runtime, respectively.
public protocol ContainerRuntime: Sendable {
  associatedtype Image: ContainerRuntimeImage
  associatedtype Container: ContainerRuntimeContainer

  init(config: ContainerRuntimeConfiguration)

  /// Prepare necessary setup.
  ///
  /// Download supporting files, start services, etc.
  func prepare() async throws

  /// Pull the specified image.
  ///
  /// The runtime should always check image version with remote to see if there's newer version
  /// to pull. If newer version is available, the runtime should update the local image and return
  /// the new image. Returns `nil` if the image doesn't exist on remote.
  func pullImage(ref: String) async throws -> Image?

  /// Inspect the specified image locally.
  ///
  /// Returns `nil` when the image does not exist locally.
  func inspectImage(ref: String) async throws -> Image?

  /// Remove an image by its reference.
  ///
  /// The image store should always be purged before return.
  func removeImage(ref: String) async throws

  /// Remove an image by its digest.
  ///
  /// The image store should always be purged before return.
  func removeImage(digest: String) async throws

  /// Run a container with specified `imageRef` and container configuration.
  func runContainer(
    imageRef: String,
    configuration: ContainerConfiguration
  ) async throws -> Container

  /// Remove a container.
  func removeContainer(_ container: Container) async throws

  /// Shut down the runtime, releasing any resources (e.g. HTTP clients, connections).
  ///
  /// The default implementation is a no-op. Runtimes that hold persistent connections
  /// or other resources should override this to perform proper cleanup.
  func shutdown() async throws

  /// How this runtime maps host file ownership into the container, if that has
  /// been characterized.
  ///
  /// `nil` — the default — keeps the profile-ownership fast path off. A runtime
  /// that silently ignores `chown`, or reports success without changing anything,
  /// would let an ownership record claim a profile is fine when it is not, so a
  /// runtime opts in only once its mapping has actually been measured.
  var profileOwnershipMapping: ProfileOwnershipMapping? { get }

  /// IDs of containers this runtime still has registered, or `nil` when it cannot
  /// enumerate them.
  ///
  /// Used to notice a container that outlived the agentc process that started it:
  /// after a crash the process lock is gone, but the container may still have the
  /// profile mounted, and repairing ownership underneath it would corrupt a live
  /// session. A released lock alone is not proof the profile is idle.
  func liveContainerIDs() async -> Set<String>?

  /// Fail closed unless this runtime can securely relay host Unix sockets.
  func validateHostSocketRelay() async throws
}

extension ContainerRuntime {
  public func shutdown() async throws {}

  public var profileOwnershipMapping: ProfileOwnershipMapping? { nil }

  public func liveContainerIDs() async -> Set<String>? { nil }

  public func validateHostSocketRelay() async throws {
    throw ContainerRuntimeError.hostSocketRelayNotSupported
  }
}

public struct ContainerRuntimeConfiguration: Sendable {
  public var storagePath: String
  public var endpoint: String?

  /// An explicit low-level runtime (OCI runtime binary or containerd shim) to run
  /// containers with — Docker's `HostConfig.Runtime`, for example.
  ///
  /// Runtime names are administrator-defined aliases, so this is an opaque value passed
  /// through to the runtime unvalidated. When `nil`, a conforming runtime is free to pick
  /// one itself; ``AgentIsolationDockerRuntime`` discovers what the daemon offers and
  /// prefers the strongest isolation available.
  public var ociRuntime: String?

  /// Invoked with user-facing security or configuration warnings raised while setting up
  /// the runtime. Messages are multi-line and pre-formatted; the host decides where they
  /// go. When `nil`, the runtime falls back to its logger.
  public var warningHandler: (@Sendable (String) -> Void)?

  /// Optional sink for startup phase measurements. `nil` (the default) disables
  /// instrumentation entirely; conforming runtimes must behave identically either way.
  public var diagnostics: StartupDiagnostics?

  /// Whether the runtime may reuse an unpacked image rootfs between sessions.
  ///
  /// Only ``AgentIsolationAppleContainerRuntime`` acts on this; Docker manages its
  /// own image storage. Enabled by default with a bounded LRU cache (`defaultMaxEntries = 2`)
  /// so macOS APFS `clonefile(2)` produces instant copy-on-write session disks without
  /// unpacking multi-gigabyte OCI images on every launch. Every session still gets a
  /// fresh, independent writable rootfs that is deleted on exit.
  public var rootfsCacheEnabled: Bool

  /// Enforced outside the guest; unsupported runtimes must reject it.
  public var socks5Proxy: SOCKS5Proxy?

  /// Explicit exception for agentc's authenticated host stdio MCP listener.
  /// Proxy networking permits only gateway:port -> macOS loopback:port.
  public var hostMCPPort: UInt16?
  public var guestMCPPort: UInt16?
  public var hostOTelPort: UInt16?
  /// Optional host-to-guest loopback port forward (`127.0.0.1:hostForwardPort` -> `guestIP:guestInboundPort`).
  /// Used by `agentc auth --isolated-browser` so the user can view an isolated browser VM
  /// over loopback while 100% of guest outbound traffic remains locked behind SOCKS5.
  public var hostForwardPort: UInt16?
  public var guestInboundPort: UInt16?

  public init(
    storagePath: String,
    endpoint: String? = nil,
    ociRuntime: String? = nil,
    warningHandler: (@Sendable (String) -> Void)? = nil,
    diagnostics: StartupDiagnostics? = nil,
    rootfsCacheEnabled: Bool = true,
    socks5Proxy: SOCKS5Proxy? = nil,
    hostMCPPort: UInt16? = nil,
    guestMCPPort: UInt16? = nil,
    hostOTelPort: UInt16? = nil,
    hostForwardPort: UInt16? = nil,
    guestInboundPort: UInt16? = nil
  ) {
    self.storagePath = storagePath
    self.endpoint = endpoint
    self.ociRuntime = ociRuntime
    self.warningHandler = warningHandler
    self.diagnostics = diagnostics
    self.rootfsCacheEnabled = rootfsCacheEnabled
    self.socks5Proxy = socks5Proxy
    self.hostMCPPort = hostMCPPort
    self.guestMCPPort = guestMCPPort
    self.hostOTelPort = hostOTelPort
    self.hostForwardPort = hostForwardPort
    self.guestInboundPort = guestInboundPort
  }
}

public struct ContainerConfiguration: Sendable {
  public var entrypoint: [String]
  public var hostname: String
  /// When true, `entrypoint` replaces the container image's built-in entrypoint.
  /// When false, `entrypoint` is passed as command/arguments to the image's entrypoint.
  public var overridesImageEntrypoint: Bool
  public var workingDirectory: String?
  public var environment: [String: String]
  public var mounts: [Mount]
  public var io: IO
  /// Optional callbacks for the bytes forwarded through stdin and stdout.
  public var stdioObserver: StdioObserver?
  /// Optional stdin byte transform (e.g. bracketed-paste attachment staging).
  public var stdinTransform: (any StdinTransform)?
  /// Number of CPUs to allocate to the container.
  public var cpuCount: Int
  /// Memory limit for the container in mebibytes (MiB).
  public var memoryLimitMiB: Int

  public var socketRelays: [SocketRelay] = []
  public var profileIdentity: ProfileIdentity? = nil

  public struct SocketRelay: Sendable {
    public var hostPath: String
    public var containerPath: String
    public init(hostPath: String, containerPath: String) {
      self.hostPath = hostPath
      self.containerPath = containerPath
    }
  }

  public init(
    entrypoint: [String],
    hostname: String = GuestHostname.defaultValue,
    overridesImageEntrypoint: Bool = false,
    workingDirectory: String? = nil,
    environment: [String: String] = [:],
    mounts: [Mount] = [],
    io: IO = .currentTerminal,
    stdioObserver: StdioObserver? = nil,
    stdinTransform: (any StdinTransform)? = nil,
    cpuCount: Int = 4,
    memoryLimitMiB: Int = 4096
  ) {
    self.entrypoint = entrypoint
    self.hostname = hostname
    self.overridesImageEntrypoint = overridesImageEntrypoint
    self.workingDirectory = workingDirectory
    self.environment = environment
    self.mounts = mounts
    self.io = io
    self.stdioObserver = stdioObserver
    self.stdinTransform = stdinTransform
    self.cpuCount = cpuCount
    self.memoryLimitMiB = memoryLimitMiB
  }

  public struct Mount: Sendable {
    public var hostPath: String
    public var containerPath: String
    public var isReadOnly: Bool

    public init(hostPath: String, containerPath: String, isReadOnly: Bool = false) {
      self.hostPath = hostPath
      self.containerPath = containerPath
      self.isReadOnly = isReadOnly
    }
  }

  public enum IO: Sendable {
    case currentTerminal
    case standardIO
    case custom(
      stdin: any ReaderStream, stdout: any Writer, stderr: any Writer, isTerminal: Bool = false)
  }
}

public protocol ContainerRuntimeImage: Sendable {
  var ref: String { get set }
  var digest: String { get set }
}

public protocol ContainerRuntimeContainer: Identifiable, Sendable, AnyObject {
  var id: String { get }

  /// Wait for the process in the container to end and return its exit code.
  func wait(timeoutInSeconds: Int64?) async throws -> Int32

  /// Stop the current container.
  ///
  /// Will be called even after ``wait(timeoutInSeconds:)``.
  func stop() async throws

  /// Resize the container's PTY, in character cells.
  ///
  /// Only meaningful when the container was started with a terminal
  /// (e.g. ``ContainerConfiguration/IO/currentTerminal`` or
  /// ``ContainerConfiguration/IO/custom(stdin:stdout:stderr:isTerminal:)`` with
  /// `isTerminal: true`). The default implementation throws
  /// ``ContainerRuntimeError/resizeNotSupported``; runtimes that support
  /// resizing should override it.
  func resize(cols: Int, rows: Int) async throws
}

extension ContainerRuntimeContainer {
  public func resize(cols: Int, rows: Int) async throws {
    throw ContainerRuntimeError.resizeNotSupported
  }
}

/// Errors reported by conforming ``ContainerRuntime`` implementations.
public enum ContainerRuntimeError: Error, Sendable {
  case hostSocketRelayNotSupported
  /// The runtime does not support resizing this container's PTY.
  case resizeNotSupported
}
