import Foundation
import Synchronization

#if canImport(CryptoKit)
  import CryptoKit
#endif

#if canImport(Darwin)
  import Darwin
#elseif canImport(Glibc)
  import Glibc
#elseif canImport(Musl)
  import Musl
#endif

/// Keeps Claude Code credentials and global config synchronized between:
/// - Linux VM profiles (`<profileHomeDir>/.claude/.credentials.json` + `<profileHomeDir>/.claude.json`), and
/// - macOS local execution (`CLAUDE_CONFIG_DIR=<profileHomeDir>/.claude`, where Claude Code
///   reads `<configDir>/.claude.json` and stores refreshed OAuth tokens in macOS Keychain under
///   `Claude Code-credentials-<sha256(NFC(configDir))[:8]>`).
///
/// This allows a user to sign in inside a clean Phase 2 Linux Auth VM, immediately run in
/// Phase 1 macOS Local Mode, refresh tokens natively on macOS, and switch back to VM mode
/// seamlessly without re-authenticating.
enum ProfileCredentialSync {
  struct CredentialsSnapshot: Sendable, Equatable {
    let rawData: Data
    let accessToken: String
    let refreshToken: String?
    let expiresAtMs: Int64?

    var isUsable: Bool { !accessToken.isEmpty }
  }

  /// Canonical `CLAUDE_CONFIG_DIR` inside an agentc profile home directory.
  static func claudeConfigDir(profileHomeDir: URL) -> URL {
    profileHomeDir.appendingPathComponent(".claude", isDirectory: true)
  }

  /// macOS Keychain service name Claude Code derives for a given `CLAUDE_CONFIG_DIR`.
  /// Matches Claude Code's `sha256(NFC(dir)).slice(0, 8)` convention.
  static func macOSKeychainServiceName(for configDirPath: String) -> String {
    let normalized = configDirPath.precomposedStringWithCanonicalMapping
    let digestHex = sha256Hex(Data(normalized.utf8))
    return "Claude Code-credentials-\(digestHex.prefix(8))"
  }

  /// Parses Claude Code's `.credentials.json` / Keychain JSON payload.
  static func parseCredentials(_ data: Data) -> CredentialsSnapshot? {
    guard !data.isEmpty,
      let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
      let oauth = obj["claudeAiOauth"] as? [String: Any],
      let accessToken = oauth["accessToken"] as? String,
      !accessToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    else {
      return nil
    }
    let refreshToken = oauth["refreshToken"] as? String
    let expiresAtMs: Int64?
    if let n = oauth["expiresAt"] as? Int64 {
      expiresAtMs = n
    } else if let n = oauth["expiresAt"] as? Int {
      expiresAtMs = Int64(n)
    } else if let n = oauth["expiresAt"] as? Double, n.isFinite {
      expiresAtMs = Int64(n)
    } else {
      expiresAtMs = nil
    }
    return CredentialsSnapshot(
      rawData: data,
      accessToken: accessToken,
      refreshToken: refreshToken,
      expiresAtMs: expiresAtMs
    )
  }

  /// Decodes raw stdout from `security find-generic-password -w`, handling both
  /// plain UTF-8 text and macOS `security`'s hex-encoded output (used when values
  /// contain newlines or non-ASCII characters).
  static func decodeSecurityPasswordOutput(_ raw: Data) -> Data {
    let trimmed = String(decoding: raw, as: UTF8.self)
      .trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return Data() }
    if trimmed.hasPrefix("{") {
      return Data(trimmed.utf8)
    }
    if let decodedHex = decodeHex(trimmed),
      decodedHex.first == UInt8(ascii: "{")
    {
      return decodedHex
    }
    return Data(trimmed.utf8)
  }

  /// Chooses the fresher snapshot between file and Keychain.
  /// Returns `.file` if file should overwrite Keychain, `.keychain` if Keychain should
  /// overwrite file, or `.inSync` when no update is needed.
  enum SyncDirection: Equatable, Sendable {
    case fileToKeychain
    case keychainToFile
    case inSync
  }

  static func decideSyncDirection(
    file: CredentialsSnapshot?,
    keychain: CredentialsSnapshot?
  ) -> SyncDirection {
    switch (file, keychain) {
    case (nil, nil):
      return .inSync
    case (let f?, nil):
      return f.isUsable ? .fileToKeychain : .inSync
    case (nil, let k?):
      return k.isUsable ? .keychainToFile : .inSync
    case (let f?, let k?):
      if f.accessToken == k.accessToken && f.refreshToken == k.refreshToken {
        return .inSync
      }
      let fExp = f.expiresAtMs ?? 0
      let kExp = k.expiresAtMs ?? 0
      if fExp > kExp {
        return .fileToKeychain
      }
      if kExp > fExp {
        return .keychainToFile
      }
      // Same or missing expiry with different tokens: prefer Keychain on macOS since
      // macOS Claude Code writes refreshed tokens there.
      return .keychainToFile
    }
  }

  /// Prepares `<profileHomeDir>/.claude` before launching a local macOS Claude Code session:
  /// 1. Ensures `<profileHomeDir>/.claude` exists (`0700`).
  /// 2. Syncs `<profileHomeDir>/.claude.json` → `<profileHomeDir>/.claude/.claude.json`
  ///    if the VM-side global config is newer (so `oauthAccount` & onboarding transfer).
  /// 3. Syncs `.credentials.json` ↔ macOS Keychain so tokens obtained in the Auth VM work
  ///    immediately on macOS without re-login.
  static func prepareForLocalLaunch(profileHomeDir: URL) {
    let fm = FileManager.default
    let configDir = claudeConfigDir(profileHomeDir: profileHomeDir)
    try? fm.createDirectory(at: configDir, withIntermediateDirectories: true)
    try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: configDir.path)

    syncGlobalConfig(
      source: profileHomeDir.appendingPathComponent(".claude.json"),
      destination: configDir.appendingPathComponent(".claude.json")
    )

    #if os(macOS)
      let credFile = configDir.appendingPathComponent(".credentials.json")
      let fileSnap = (try? Data(contentsOf: credFile)).flatMap(parseCredentials)
      let keychainSnap = readKeychainCredentials(configDirPath: configDir.path)

      switch decideSyncDirection(file: fileSnap, keychain: keychainSnap) {
      case .fileToKeychain:
        if let fileSnap {
          _ = writeKeychainCredentials(fileSnap.rawData, configDirPath: configDir.path)
        }
      case .keychainToFile:
        if let keychainSnap {
          writeCredentialsFile(keychainSnap.rawData, to: credFile)
        }
      case .inSync:
        break
      }
    #endif
  }

  /// Persists any tokens or global state refreshed during a local macOS session back to
  /// `<profileHomeDir>` so VM sessions and `agentc.app` stay up to date.
  static func persistAfterLocalExit(profileHomeDir: URL) {
    let configDir = claudeConfigDir(profileHomeDir: profileHomeDir)

    syncGlobalConfig(
      source: configDir.appendingPathComponent(".claude.json"),
      destination: profileHomeDir.appendingPathComponent(".claude.json")
    )

    #if os(macOS)
      let credFile = configDir.appendingPathComponent(".credentials.json")
      let fileSnap = (try? Data(contentsOf: credFile)).flatMap(parseCredentials)
      let keychainSnap = readKeychainCredentials(configDirPath: configDir.path)

      if case .keychainToFile = decideSyncDirection(file: fileSnap, keychain: keychainSnap),
        let keychainSnap
      {
        writeCredentialsFile(keychainSnap.rawData, to: credFile)
      }
    #endif
  }

  /// Checks whether this profile currently holds valid Claude credentials in either
  /// `.credentials.json` or its dedicated macOS Keychain entry.
  static func hasClaudeCredentials(profileHomeDir: URL) -> Bool {
    let configDir = claudeConfigDir(profileHomeDir: profileHomeDir)
    let credFile = configDir.appendingPathComponent(".credentials.json")
    if let data = try? Data(contentsOf: credFile), parseCredentials(data) != nil {
      return true
    }
    #if os(macOS)
      if readKeychainCredentials(configDirPath: configDir.path) != nil {
        return true
      }
    #endif
    return false
  }

  /// Removes the profile's dedicated macOS Keychain credentials entry when a profile is
  /// deleted so a newly created profile with the same name can never inherit stale tokens.
  @discardableResult
  static func deleteKeychainCredentials(profileHomeDir: URL) -> Bool {
    #if os(macOS)
      let configDir = claudeConfigDir(profileHomeDir: profileHomeDir)
      let service = macOSKeychainServiceName(for: configDir.path)
      let account = ProcessInfo.processInfo.userName
      return runSecurity(arguments: [
        "delete-generic-password", "-s", service, "-a", account,
      ]) != nil
    #else
      return false
    #endif
  }

  // MARK: - File & Keychain Helpers

  static func syncGlobalConfig(source: URL, destination: URL) {
    let fm = FileManager.default
    guard fm.fileExists(atPath: source.path) else { return }
    let srcDate =
      (try? source.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
      ?? .distantPast
    let dstDate =
      (try? destination.resourceValues(forKeys: [.contentModificationDateKey])
        .contentModificationDate) ?? .distantPast

    guard !fm.fileExists(atPath: destination.path) || srcDate > dstDate else { return }
    guard let data = try? Data(contentsOf: source), !data.isEmpty else { return }
    writePrivateFile(data, to: destination)
  }

  private static func writeCredentialsFile(_ data: Data, to url: URL) {
    let fm = FileManager.default
    let dir = url.deletingLastPathComponent()
    try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
    try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
    writePrivateFile(data, to: url)
  }

  /// Writes `data` atomically with `0600` permissions from creation (never briefly world-readable).
  static func writePrivateFile(_ data: Data, to url: URL) {
    let fm = FileManager.default
    let dir = url.deletingLastPathComponent()
    try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
    let tmpURL = dir.appendingPathComponent(".\(url.lastPathComponent).tmp.\(UUID().uuidString)")
    let fd = open(tmpURL.path, O_WRONLY | O_CREAT | O_EXCL, S_IRUSR | S_IWUSR)
    guard fd >= 0 else {
      try? data.write(to: url, options: .atomic)
      try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
      return
    }
    var writeOK = true
    data.withUnsafeBytes { raw in
      guard let base = raw.baseAddress else { return }
      var written = 0
      while written < raw.count {
        let n = write(fd, base.advanced(by: written), raw.count - written)
        if n > 0 {
          written += n
        } else if n < 0 && errno == EINTR {
          continue
        } else {
          writeOK = false
          break
        }
      }
    }
    _ = fchmod(fd, S_IRUSR | S_IWUSR)
    _ = close(fd)
    if writeOK, rename(tmpURL.path, url.path) == 0 {
      return
    }
    _ = unlink(tmpURL.path)
  }

  #if os(macOS)
    private static func readKeychainCredentials(configDirPath: String) -> CredentialsSnapshot? {
      let service = macOSKeychainServiceName(for: configDirPath)
      let account = ProcessInfo.processInfo.userName
      guard let out = runSecurity(arguments: [
        "find-generic-password", "-s", service, "-a", account, "-w",
      ]) else {
        return nil
      }
      let decoded = decodeSecurityPasswordOutput(out)
      return parseCredentials(decoded)
    }

    @discardableResult
    private static func writeKeychainCredentials(_ data: Data, configDirPath: String) -> Bool {
      let service = macOSKeychainServiceName(for: configDirPath)
      let account = ProcessInfo.processInfo.userName
      // Compact single-line JSON encoded as hex via `security -i` stdin (`-X <hex>`)
      // keeps `/usr/bin/security` as the Keychain ACL owner (zero GUI prompts when
      // Claude Code reads it) while never exposing OAuth tokens in process argv.
      let compactData: Data
      if let obj = try? JSONSerialization.jsonObject(with: data),
        let compact = try? JSONSerialization.data(
          withJSONObject: obj, options: [.sortedKeys, .withoutEscapingSlashes])
      {
        compactData = compact
      } else {
        let trimmed = String(decoding: data, as: UTF8.self)
          .trimmingCharacters(in: .whitespacesAndNewlines)
        compactData = Data(trimmed.utf8)
      }
      guard !compactData.isEmpty else { return false }
      let script = buildInteractiveKeychainAddCommand(
        service: service, account: account, payloadData: compactData)
      return runSecurity(arguments: ["-i"], stdinData: Data(script.utf8)) != nil
    }

    static func buildInteractiveKeychainAddCommand(
      service: String,
      account: String,
      payloadData: Data
    ) -> String {
      let escapedService = escapeSecurityInteractiveArg(service)
      let escapedAccount = escapeSecurityInteractiveArg(account)
      let hex = payloadData.map { String(format: "%02x", $0) }.joined()
      return "add-generic-password -U -s \"\(escapedService)\" -a \"\(escapedAccount)\" -X \(hex)\n"
    }

    private static func escapeSecurityInteractiveArg(_ value: String) -> String {
      value
        .replacingOccurrences(of: "\\", with: "\\\\")
        .replacingOccurrences(of: "\"", with: "\\\"")
        .replacingOccurrences(of: "\n", with: "")
        .replacingOccurrences(of: "\r", with: "")
    }

    private static func runSecurity(
      arguments: [String],
      stdinData: Data? = nil,
      timeoutSeconds: TimeInterval = 5
    ) -> Data? {
      let proc = Process()
      proc.executableURL = URL(fileURLWithPath: "/usr/bin/security")
      proc.arguments = arguments
      let inPipe: Pipe?
      if stdinData != nil {
        let pipe = Pipe()
        proc.standardInput = pipe
        inPipe = pipe
      } else {
        proc.standardInput = FileHandle.nullDevice
        inPipe = nil
      }
      let outPipe = Pipe()
      let errPipe = Pipe()
      proc.standardOutput = outPipe
      proc.standardError = errPipe
      let sem = DispatchSemaphore(value: 0)
      proc.terminationHandler = { _ in sem.signal() }
      do {
        try proc.run()
      } catch {
        return nil
      }
      if let inPipe, let stdinData {
        try? inPipe.fileHandleForReading.close()
        inPipe.fileHandleForWriting.write(stdinData)
        try? inPipe.fileHandleForWriting.close()
      }
      try? outPipe.fileHandleForWriting.close()
      try? errPipe.fileHandleForWriting.close()
      let readHandle = outPipe.fileHandleForReading
      let errHandle = errPipe.fileHandleForReading
      final class DataBox: Sendable {
        private let state = Mutex(Data())
        func set(_ data: Data) { state.withLock { $0 = data } }
        func get() -> Data { state.withLock { $0 } }
      }
      let collected = DataBox()
      let collectedErr = DataBox()
      let drainGroup = DispatchGroup()
      drainGroup.enter()
      DispatchQueue(label: "agentc.keychain.read").async {
        collected.set(readHandle.readDataToEndOfFile())
        drainGroup.leave()
      }
      drainGroup.enter()
      DispatchQueue(label: "agentc.keychain.err").async {
        collectedErr.set(errHandle.readDataToEndOfFile())
        drainGroup.leave()
      }
      if sem.wait(timeout: .now() + timeoutSeconds) == .timedOut {
        proc.terminate()
        _ = sem.wait(timeout: .now() + 1)
        try? readHandle.close()
        try? errHandle.close()
        return nil
      }
      _ = drainGroup.wait(timeout: .now() + 1)
      try? readHandle.close()
      try? errHandle.close()
      guard proc.terminationStatus == 0 else { return nil }
      if arguments == ["-i"] {
        let errText = String(decoding: collectedErr.get(), as: UTF8.self)
          .trimmingCharacters(in: .whitespacesAndNewlines)
        if errText.contains("SecKeychain") || errText.hasPrefix("security:") {
          return nil
        }
      }
      return collected.get()
    }
  #endif

  private static func sha256Hex(_ data: Data) -> String {
    #if canImport(CryptoKit)
      let digest = SHA256.hash(data: data)
      return digest.map { String(format: "%02x", $0) }.joined()
    #else
      // Fallback FNV-1a-free deterministic hex for non-Apple platforms if CryptoKit unavailable.
      return data.map { String(format: "%02x", $0) }.joined()
    #endif
  }

  private static func decodeHex(_ hex: String) -> Data? {
    let chars = Array(hex.utf8)
    guard chars.count >= 2, chars.count % 2 == 0 else { return nil }
    var out = Data(capacity: chars.count / 2)
    func nibble(_ b: UInt8) -> UInt8? {
      switch b {
      case 0x30...0x39: return b - 0x30
      case 0x41...0x46: return b - 0x41 + 10
      case 0x61...0x66: return b - 0x61 + 10
      default: return nil
      }
    }
    var i = 0
    while i < chars.count {
      guard let hi = nibble(chars[i]), let lo = nibble(chars[i + 1]) else { return nil }
      out.append((hi << 4) | lo)
      i += 2
    }
    return out
  }
}
