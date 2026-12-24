import Foundation
import Synchronization

#if canImport(Darwin)
  import Darwin
#elseif canImport(Glibc)
  import Glibc
#elseif canImport(Musl)
  import Musl
#endif

public struct TelemetrySessionRecord: Codable, Sendable, Equatable {
  public let sessionId: String
  public let pid: Int32
  public let mode: String
  public let workspacePath: String
  public let workspaceName: String
  public let profile: String
  public let configurations: [String]
  public let primaryAgent: String
  public let image: String
  public let runtime: String
  public let startedAt: Date
  public var endedAt: Date?
  public var exitCode: Int32?
  public var errorMessage: String?

  public init(
    sessionId: String,
    pid: Int32,
    mode: String,
    workspacePath: String,
    workspaceName: String,
    profile: String,
    configurations: [String],
    primaryAgent: String,
    image: String,
    runtime: String,
    startedAt: Date = Date(),
    endedAt: Date? = nil,
    exitCode: Int32? = nil,
    errorMessage: String? = nil
  ) {
    self.sessionId = sessionId
    self.pid = pid
    self.mode = mode
    self.workspacePath = workspacePath
    self.workspaceName = workspaceName
    self.profile = profile
    self.configurations = configurations
    self.primaryAgent = primaryAgent
    self.image = image
    self.runtime = runtime
    self.startedAt = startedAt
    self.endedAt = endedAt
    self.exitCode = exitCode
    self.errorMessage = errorMessage
  }
}

public struct TelemetryEvent: Codable, Sendable, Equatable {
  public enum Kind: String, Codable, Sendable {
    case session
    case mcp
    case network
    case dns
    case error
  }

  public let timestamp: Date
  public let sessionId: String?
  public let workspacePath: String?
  public let kind: Kind
  public let title: String
  public let detail: String?
  public let host: String?
  public let port: Int?
  public let method: String?
  public let toolName: String?
  public let durationMs: Int?
  public let bytes: Int?
  public let ok: Bool
  public let errorMessage: String?

  public init(
    timestamp: Date = Date(),
    sessionId: String? = nil,
    workspacePath: String? = nil,
    kind: Kind,
    title: String,
    detail: String? = nil,
    host: String? = nil,
    port: Int? = nil,
    method: String? = nil,
    toolName: String? = nil,
    durationMs: Int? = nil,
    bytes: Int? = nil,
    ok: Bool = true,
    errorMessage: String? = nil
  ) {
    self.timestamp = timestamp
    self.sessionId = sessionId
    self.workspacePath = workspacePath
    self.kind = kind
    self.title = title
    self.detail = detail
    self.host = host
    self.port = port
    self.method = method
    self.toolName = toolName
    self.durationMs = durationMs
    self.bytes = bytes
    self.ok = ok
    self.errorMessage = errorMessage
  }
}

public final class TelemetryStore: Sendable {
  public static let shared = TelemetryStore(
    baseDirectory: defaultTelemetryDirectory()
  )

  private static let maxEventsFileBytes: Int = 2 * 1024 * 1024
  private static let keepEventsFileBytes: Int = 1024 * 1024
  private static let maxStoredSessions: Int = 80

  public let baseDirectory: URL
  public var sessionsDirectory: URL {
    baseDirectory.appendingPathComponent("sessions", isDirectory: true)
  }
  public var eventsFileURL: URL {
    baseDirectory.appendingPathComponent("events.jsonl")
  }
  public var clearedAtFileURL: URL {
    baseDirectory.appendingPathComponent("cleared-at.txt")
  }

  private let lock = Mutex(())

  public init(baseDirectory: URL) {
    self.baseDirectory = baseDirectory
  }

  private static let isolatedTestTelemetryDirectory: URL = URL(
    fileURLWithPath: "/tmp/agentc-test-telemetry-\(ProcessInfo.processInfo.processIdentifier)",
    isDirectory: true
  )

  /// Returns true when the current process is an XCTest or Swift Testing runner
  /// so tests never emit live-flow or telemetry writes into `~/.agentc/telemetry`.
  public static func isRunningUnderTestHarness(
    environment: [String: String] = ProcessInfo.processInfo.environment,
    arguments: [String] = ProcessInfo.processInfo.arguments,
    bundlePath: String = Bundle.main.bundlePath
  ) -> Bool {
    if environment["XCTestConfigurationFilePath"] != nil
      || environment["XCTestBundlePath"] != nil
      || environment["XCTestSessionIdentifier"] != nil
    {
      return true
    }
    if bundlePath.hasSuffix(".xctest") {
      return true
    }
    if arguments.contains("--testing-library") {
      return true
    }
    if let exe = arguments.first {
      let name = URL(fileURLWithPath: exe).lastPathComponent
      if name == "xctest"
        || name == "swiftpm-testing-helper"
        || name.hasSuffix("PackageTests")
        || name.hasSuffix("Tests")
        || name.hasSuffix(".xctest")  // On Linux the test bundle is the program itself.
        || name.contains("testing-helper")
      {
        return true
      }
    }
    return false
  }

  public static func defaultTelemetryDirectory() -> URL {
    if let override = ProcessInfo.processInfo.environment["AGENTC_TELEMETRY_DIR"]?
      .trimmingCharacters(in: .whitespacesAndNewlines),
      !override.isEmpty
    {
      return URL(fileURLWithPath: override, isDirectory: true)
    }
    if isRunningUnderTestHarness() {
      return isolatedTestTelemetryDirectory
    }
    let home = FileManager.default.homeDirectoryForCurrentUser
    return home.appendingPathComponent(".agentc/telemetry", isDirectory: true)
  }

  public static func isProcessAlive(pid: Int32) -> Bool {
    guard pid > 0 else { return false }
    if kill(pid, 0) == 0 {
      return true
    }
    return errno == EPERM
  }

  public static func parseDNSQuestionName(_ message: [UInt8]) -> String? {
    guard message.count >= 13 else { return nil }
    let qdCount = (Int(message[4]) << 8) | Int(message[5])
    guard qdCount >= 1 else { return nil }

    var index = 12
    var labels: [String] = []
    var totalLen = 0
    while index < message.count {
      let length = Int(message[index])
      if length == 0 {
        break
      }
      if (length & 0xC0) != 0 {
        return nil
      }
      index += 1
      guard index + length <= message.count else { return nil }
      totalLen += length + 1
      guard totalLen <= 255 else { return nil }
      let slice = message[index..<(index + length)]
      guard let part = String(bytes: slice, encoding: .utf8), !part.isEmpty else {
        return nil
      }
      labels.append(part)
      index += length
    }
    guard !labels.isEmpty else { return nil }
    return labels.joined(separator: ".").lowercased()
  }

  public static func parseDNSAnswerIPv4s(_ message: [UInt8]) -> [String] {
    guard message.count >= 12 else { return [] }
    let qdCount = (Int(message[4]) << 8) | Int(message[5])
    let anCount = (Int(message[6]) << 8) | Int(message[7])
    guard anCount > 0 else { return [] }

    var idx = 12
    func skipName() -> Bool {
      var hops = 0
      while idx < message.count && hops < 128 {
        hops += 1
        let len = Int(message[idx])
        if len == 0 {
          idx += 1
          return true
        }
        if (len & 0xC0) == 0xC0 {
          guard idx + 2 <= message.count else { return false }
          idx += 2
          return true
        }
        idx += 1 + len
      }
      return false
    }

    for _ in 0..<qdCount {
      guard skipName(), idx + 4 <= message.count else { return [] }
      idx += 4
    }

    var ips: [String] = []
    for _ in 0..<anCount {
      guard skipName(), idx + 10 <= message.count else { break }
      let rtype = (Int(message[idx]) << 8) | Int(message[idx + 1])
      let rdlen = (Int(message[idx + 8]) << 8) | Int(message[idx + 9])
      idx += 10
      guard idx + rdlen <= message.count else { break }
      if rtype == 1 && rdlen == 4 {
        ips.append("\(message[idx]).\(message[idx + 1]).\(message[idx + 2]).\(message[idx + 3])")
      }
      idx += rdlen
    }
    return ips
  }

  public func recordSessionStart(_ session: TelemetrySessionRecord) {
    lock.withLock { _ in
      ensureDirectories()
      let file = sessionsDirectory.appendingPathComponent("\(session.sessionId).json")
      let encoder = makeEncoder()
      if let data = try? encoder.encode(session) {
        try? data.write(to: file, options: .atomic)
      }
      pruneOldSessionsLocked()
    }
    recordEvent(
      TelemetryEvent(
        sessionId: session.sessionId,
        workspacePath: session.workspacePath,
        kind: .session,
        title: session.mode == "sh" ? "Shell started" : "Started \(session.primaryAgent)",
        detail: "\(session.workspaceName) · \(session.image)",
        ok: true
      )
    )
  }

  public func recordSessionEnd(
    sessionId: String,
    exitCode: Int32,
    errorMessage: String? = nil
  ) {
    var updatedSession: TelemetrySessionRecord?
    lock.withLock { _ in
      let file = sessionsDirectory.appendingPathComponent("\(sessionId).json")
      guard let data = try? Data(contentsOf: file),
        var session = try? makeDecoder().decode(TelemetrySessionRecord.self, from: data)
      else { return }
      session.endedAt = Date()
      session.exitCode = exitCode
      session.errorMessage = errorMessage
      if let encoded = try? makeEncoder().encode(session) {
        try? encoded.write(to: file, options: .atomic)
      }
      updatedSession = session
    }

    if let session = updatedSession {
      let ok = exitCode == 0 && errorMessage == nil
      recordEvent(
        TelemetryEvent(
          sessionId: session.sessionId,
          workspacePath: session.workspacePath,
          kind: ok ? .session : .error,
          title: ok
            ? "Exited \(session.primaryAgent)"
            : "Session failed (\(exitCode))",
          detail: errorMessage ?? session.workspaceName,
          ok: ok,
          errorMessage: errorMessage
        )
      )
    }
  }

  private func withEventsFileLock<T>(_ body: () -> T) -> T {
    ensureDirectories()
    let lockPath = baseDirectory.appendingPathComponent(".events.lock").path
    let fd = open(lockPath, O_CREAT | O_RDWR, 0o600)
    if fd >= 0 {
      _ = flock(fd, LOCK_EX)
      defer {
        _ = flock(fd, LOCK_UN)
        close(fd)
      }
      return body()
    }
    return body()
  }

  public func recordEvent(_ event: TelemetryEvent) {
    lock.withLock { _ in
      withEventsFileLock {
        let encoder = makeEncoder()
        guard var data = try? encoder.encode(event) else { return }
        data.append(0x0A)

        let fd = open(eventsFileURL.path, O_WRONLY | O_CREAT | O_APPEND, 0o600)
        if fd >= 0 {
          defer { close(fd) }
          data.withUnsafeBytes { buf in
            guard let base = buf.baseAddress else { return }
            var written = 0
            while written < buf.count {
              let n = write(fd, base.advanced(by: written), buf.count - written)
              if n <= 0 { break }
              written += n
            }
          }
        }
        rotateEventsFileIfNeededLocked()
      }
    }
  }

  public func loadSessions() -> [TelemetrySessionRecord] {
    lock.withLock { _ in
      let fm = FileManager.default
      guard
        let files = try? fm.contentsOfDirectory(
          at: sessionsDirectory,
          includingPropertiesForKeys: nil,
          options: [.skipsHiddenFiles]
        )
      else { return [] }

      let decoder = makeDecoder()
      var results: [TelemetrySessionRecord] = []
      for url in files where url.pathExtension == "json" {
        guard let data = try? Data(contentsOf: url),
          let record = try? decoder.decode(TelemetrySessionRecord.self, from: data)
        else { continue }
        results.append(record)
      }
      return results.sorted { $0.startedAt > $1.startedAt }
    }
  }

  public func loadEvents(since: Date? = nil, limit: Int = 500) -> [TelemetryEvent] {
    lock.withLock { _ in
      guard let data = try? Data(contentsOf: eventsFileURL), !data.isEmpty else { return [] }
      let text = String(decoding: data, as: UTF8.self)

      let decoder = makeDecoder()
      var events: [TelemetryEvent] = []
      for line in text.split(separator: "\n", omittingEmptySubsequences: true).reversed() {
        guard let lineData = line.data(using: .utf8),
          let event = try? decoder.decode(TelemetryEvent.self, from: lineData)
        else { continue }
        if let since, event.timestamp < since {
          break
        }
        events.append(event)
        if events.count >= limit {
          break
        }
      }
      return events
    }
  }

  public func clearedAt() -> Date? {
    lock.withLock { _ in
      guard let raw = try? String(contentsOf: clearedAtFileURL, encoding: .utf8)
        .trimmingCharacters(in: .whitespacesAndNewlines),
        !raw.isEmpty
      else { return nil }
      let fmt = ISO8601DateFormatter()
      fmt.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
      let basic = ISO8601DateFormatter()
      basic.formatOptions = [.withInternetDateTime]
      return fmt.date(from: raw) ?? basic.date(from: raw)
    }
  }

  public func clearLogs() {
    lock.withLock { _ in
      withEventsFileLock {
        let fm = FileManager.default
        try? fm.removeItem(at: eventsFileURL)

        if let files = try? fm.contentsOfDirectory(
          at: sessionsDirectory,
          includingPropertiesForKeys: nil,
          options: [.skipsHiddenFiles]
        ) {
          let decoder = makeDecoder()
          for url in files where url.pathExtension == "json" {
            if let data = try? Data(contentsOf: url),
              let rec = try? decoder.decode(TelemetrySessionRecord.self, from: data),
              rec.endedAt == nil && Self.isProcessAlive(pid: rec.pid)
            {
              continue
            }
            try? fm.removeItem(at: url)
          }
        }

        let fmt = ISO8601DateFormatter()
        fmt.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let stamp = fmt.string(from: Date()) + "\n"
        try? stamp.data(using: .utf8)?.write(to: clearedAtFileURL, options: .atomic)
      }
    }
  }

  private func ensureDirectories() {
    let fm = FileManager.default
    try? fm.createDirectory(at: sessionsDirectory, withIntermediateDirectories: true)
  }

  private func rotateEventsFileIfNeededLocked() {
    let fm = FileManager.default
    guard let attrs = try? fm.attributesOfItem(atPath: eventsFileURL.path),
      let size = attrs[.size] as? Int,
      size > Self.maxEventsFileBytes,
      let data = try? Data(contentsOf: eventsFileURL)
    else { return }

    let start = max(0, data.count - Self.keepEventsFileBytes)
    let tail = data[start...]
    if let firstNewline = tail.firstIndex(of: 0x0A) {
      let trimmed = Data(tail[(firstNewline + 1)...])
      try? trimmed.write(to: eventsFileURL, options: .atomic)
    } else {
      try? Data(tail).write(to: eventsFileURL, options: .atomic)
    }
  }

  private func pruneOldSessionsLocked() {
    let fm = FileManager.default
    guard
      let files = try? fm.contentsOfDirectory(
        at: sessionsDirectory,
        includingPropertiesForKeys: [.contentModificationDateKey],
        options: [.skipsHiddenFiles]
      ),
      files.count > Self.maxStoredSessions
    else { return }

    let sorted = files.sorted { lhs, rhs in
      let lDate = (try? lhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
      let rDate = (try? rhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
      return lDate > rDate
    }
    for old in sorted.dropFirst(Self.maxStoredSessions) {
      try? fm.removeItem(at: old)
    }
  }

  private func makeEncoder() -> JSONEncoder {
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    return encoder
  }

  private func makeDecoder() -> JSONDecoder {
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    return decoder
  }
}
