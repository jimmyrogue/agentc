import Foundation
import Synchronization

#if canImport(Security)
  import Security
#endif

#if canImport(Darwin)
  import Darwin
#elseif canImport(Glibc)
  import Glibc
#elseif canImport(Musl)
  import Musl
#endif

/// Manages an isolated, file-backed macOS Keychain per agentc profile at
/// `<profileHomeDir>/Library/Keychains/login.keychain-db` (or a custom filename).
///
/// Keeping a dedicated Keychain file per profile ensures OAuth tokens, refresh tokens,
/// and CLI/Desktop secrets stored for an agent profile never touch or mix with the host
/// user's `~/Library/Keychains/login.keychain-db`.
///
/// The unlock passphrase is a randomly generated 32-byte hex secret stored atomically
/// with `0600` permissions at `<profileDir>/.keychain-pass` and is ALWAYS piped to
/// `/usr/bin/security -i` over stdin so it never appears in process `argv` (`ps`).
enum ProfileKeychainStore: Sendable {
  /// Distinct filename (not `login.keychain-db`) so macOS `securityd` never resolves
  /// basename collisions against the host user's `~/Library/Keychains/login.keychain-db`.
  static let defaultKeychainFilename = "profile.keychain-db"

  struct KeychainError: Error, LocalizedError, CustomStringConvertible, Sendable {
    let message: String
    init(_ message: String) { self.message = message }
    var description: String { message }
    var errorDescription: String? { message }
  }

  /// Path to the profile's isolated macOS Keychain database.
  static func keychainURL(
    profileHomeDir: URL,
    filename: String = defaultKeychainFilename
  ) -> URL {
    let sanitizedFilename = URL(fileURLWithPath: filename).lastPathComponent
    let effectiveName = sanitizedFilename.isEmpty ? defaultKeychainFilename : sanitizedFilename
    return profileHomeDir
      .appendingPathComponent("Library", isDirectory: true)
      .appendingPathComponent("Keychains", isDirectory: true)
      .appendingPathComponent(effectiveName)
  }

  /// Path to the `0600` passphrase file inside the `0700` profile directory.
  static func passphraseURL(profileDir: URL) -> URL {
    profileDir.appendingPathComponent(".keychain-pass")
  }

  /// Builds a `/usr/bin/security -i` stdin script that creates, disables auto-lock on,
  /// and unlocks an isolated Keychain without placing the password in process `argv`.
  static func buildInteractiveCreateKeychainScript(
    keychainPath: String,
    password: String
  ) -> String {
    let escapedPath = escapeSecurityInteractiveArg(keychainPath)
    let escapedPassword = escapeSecurityInteractiveArg(password)
    return """
      create-keychain -p "\(escapedPassword)" "\(escapedPath)"
      set-keychain-settings "\(escapedPath)"
      unlock-keychain -p "\(escapedPassword)" "\(escapedPath)"
      """ + "\n"
  }

  /// Builds a `/usr/bin/security -i` stdin script that unlocks an existing isolated
  /// Keychain without placing the password in process `argv`.
  static func buildInteractiveUnlockKeychainScript(
    keychainPath: String,
    password: String
  ) -> String {
    let escapedPath = escapeSecurityInteractiveArg(keychainPath)
    let escapedPassword = escapeSecurityInteractiveArg(password)
    return "unlock-keychain -p \"\(escapedPassword)\" \"\(escapedPath)\"\n"
  }

  /// Builds a `/usr/bin/security -i` stdin script that stores a generic password in the
  /// target Keychain using `-X <hex>` so secret bytes never appear in process `argv`.
  static func buildInteractiveAddSecretScript(
    service: String,
    account: String,
    data: Data,
    keychainPath: String
  ) -> String {
    let escapedService = escapeSecurityInteractiveArg(service)
    let escapedAccount = escapeSecurityInteractiveArg(account)
    let escapedPath = escapeSecurityInteractiveArg(keychainPath)
    if data.isEmpty {
      return
        "add-generic-password -U -s \"\(escapedService)\" -a \"\(escapedAccount)\" -w \"\" \"\(escapedPath)\"\n"
    }
    let hex = data.map { String(format: "%02x", $0) }.joined()
    return
      "add-generic-password -U -s \"\(escapedService)\" -a \"\(escapedAccount)\" -X \(hex) \"\(escapedPath)\"\n"
  }

  /// Ensures the profile's isolated Keychain exists on disk and is unlocked.
  ///
  /// Creates `<profileDir>` (`0700`), `<profileHomeDir>/Library/Keychains` (`0700`),
  /// and `<profileDir>/.keychain-pass` (`0600`) if missing. On macOS, creates or unlocks
  /// the Keychain file via `/usr/bin/security -i` without modifying the user's global
  /// Keychain search list.
  @discardableResult
  static func ensureUnlockedProfileKeychain(
    profileDir: URL,
    profileHomeDir: URL,
    filename: String = defaultKeychainFilename
  ) throws -> URL {
    let fm = FileManager.default
    try fm.createDirectory(at: profileDir, withIntermediateDirectories: true)
    try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: profileDir.path)

    let targetURL = keychainURL(profileHomeDir: profileHomeDir, filename: filename)
    let keychainsDir = targetURL.deletingLastPathComponent()
    try fm.createDirectory(at: keychainsDir, withIntermediateDirectories: true)
    try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: keychainsDir.path)

    let passphrase = try readOrCreatePassphrase(profileDir: profileDir)

    #if os(macOS)
      if fm.fileExists(atPath: targetURL.path) {
        let unlockScript = buildInteractiveUnlockKeychainScript(
          keychainPath: targetURL.path,
          password: passphrase
        )
        guard runSecurity(arguments: ["-i"], stdinData: Data(unlockScript.utf8)) != nil else {
          throw KeychainError("Failed to unlock isolated profile Keychain at \(targetURL.path).")
        }
      } else {
        let createScript = buildInteractiveCreateKeychainScript(
          keychainPath: targetURL.path,
          password: passphrase
        )
        guard runSecurity(arguments: ["-i"], stdinData: Data(createScript.utf8)) != nil else {
          throw KeychainError("Failed to create isolated profile Keychain at \(targetURL.path).")
        }
      }
      try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: targetURL.path)
    #endif

    return targetURL
  }

  /// Stores or updates a generic password entry inside the isolated Keychain at `keychainURL`.
  /// Passes secret bytes via `/usr/bin/security -i` stdin (`-X <hex>`).
  @discardableResult
  static func storeSecret(
    service: String,
    account: String,
    data: Data,
    keychainURL: URL
  ) -> Bool {
    #if os(macOS)
      guard !service.isEmpty, !account.isEmpty else { return false }
      guard FileManager.default.fileExists(atPath: keychainURL.path) else { return false }
      let script = buildInteractiveAddSecretScript(
        service: service,
        account: account,
        data: data,
        keychainPath: keychainURL.path
      )
      return runSecurity(arguments: ["-i"], stdinData: Data(script.utf8)) != nil
    #else
      return false
    #endif
  }

  /// Reads a generic password entry from the isolated Keychain at `keychainURL`.
  static func readSecret(
    service: String,
    account: String,
    keychainURL: URL
  ) -> Data? {
    #if os(macOS)
      guard !service.isEmpty, !account.isEmpty else { return nil }
      guard FileManager.default.fileExists(atPath: keychainURL.path) else { return nil }
      guard
        let out = runSecurity(arguments: [
          "find-generic-password", "-s", service, "-a", account, "-w", keychainURL.path,
        ])
      else {
        return nil
      }
      return decodeSecurityPasswordOutput(out)
    #else
      return nil
    #endif
  }

  /// Removes the profile's isolated Keychain database and `.keychain-pass` secret file.
  static func deleteProfileKeychain(
    profileDir: URL,
    profileHomeDir: URL,
    filename: String = defaultKeychainFilename
  ) {
    let fm = FileManager.default
    let targetURL = keychainURL(profileHomeDir: profileHomeDir, filename: filename)
    let passURL = passphraseURL(profileDir: profileDir)

    #if os(macOS)
      if fm.fileExists(atPath: targetURL.path) {
        // Lock first so securityd releases any cached handle without touching the user's
        // global Keychain search list.
        _ = runSecurity(arguments: ["lock-keychain", targetURL.path])
      }
    #endif

    try? fm.removeItem(at: targetURL)
    try? fm.removeItem(at: passURL)
  }

  // MARK: - Passphrase & Decoding Helpers

  /// Reads the existing 32-byte hex passphrase at `<profileDir>/.keychain-pass`, or
  /// generates and atomically writes a new `0600` passphrase if missing or empty.
  static func readOrCreatePassphrase(profileDir: URL) throws -> String {
    let fm = FileManager.default
    try fm.createDirectory(at: profileDir, withIntermediateDirectories: true)
    try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: profileDir.path)

    let passURL = passphraseURL(profileDir: profileDir)
    if let existingData = try? Data(contentsOf: passURL) {
      let existing = String(decoding: existingData, as: UTF8.self)
        .trimmingCharacters(in: .whitespacesAndNewlines)
      if !existing.isEmpty {
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: passURL.path)
        return existing
      }
    }

    let generated = generateRandomHexPassphrase(byteCount: 32)
    ProfileCredentialSync.writePrivateFile(Data((generated + "\n").utf8), to: passURL)
    guard fm.fileExists(atPath: passURL.path) else {
      throw KeychainError("Failed to persist Keychain passphrase at \(passURL.path).")
    }
    return generated
  }

  static func generateRandomHexPassphrase(byteCount: Int = 32) -> String {
    var bytes = [UInt8](repeating: 0, count: max(16, byteCount))
    #if canImport(Security)
      let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
      if status != errSecSuccess {
        var rng = SystemRandomNumberGenerator()
        for idx in bytes.indices {
          bytes[idx] = UInt8.random(in: 0...255, using: &rng)
        }
      }
    #else
      var rng = SystemRandomNumberGenerator()
      for idx in bytes.indices {
        bytes[idx] = UInt8.random(in: 0...255, using: &rng)
      }
    #endif
    return bytes.map { String(format: "%02x", $0) }.joined()
  }

  /// Decodes raw stdout from `security find-generic-password -w`.
  ///
  /// macOS `security` prints printable single-line ASCII secrets verbatim followed by `\n`,
  /// and hex-encodes secrets containing newlines, control characters, or non-ASCII UTF-8 bytes.
  static func decodeSecurityPasswordOutput(_ raw: Data) -> Data {
    var text = String(decoding: raw, as: UTF8.self)
    if text.hasSuffix("\r\n") {
      text.removeLast(2)
    } else if text.hasSuffix("\n") {
      text.removeLast()
    }
    guard !text.isEmpty else { return Data() }
    if text.hasPrefix("{") {
      return Data(text.utf8)
    }
    if isLowercaseHexString(text), let decoded = decodeHex(text) {
      if decoded.first == UInt8(ascii: "{") {
        return decoded
      }
      if let utf8 = String(data: decoded, encoding: .utf8),
        decoded.contains(where: { $0 < 0x20 || $0 >= 0x7F })
      {
        return Data(utf8.utf8)
      }
    }
    return Data(text.utf8)
  }

  static func escapeSecurityInteractiveArg(_ value: String) -> String {
    value
      .replacingOccurrences(of: "\\", with: "\\\\")
      .replacingOccurrences(of: "\"", with: "\\\"")
      .replacingOccurrences(of: "\n", with: "")
      .replacingOccurrences(of: "\r", with: "")
  }

  private static func isLowercaseHexString(_ value: String) -> Bool {
    guard value.count >= 2, value.count % 2 == 0 else { return false }
    return value.utf8.allSatisfy { b in
      (b >= 0x30 && b <= 0x39) || (b >= 0x61 && b <= 0x66)
    }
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

  #if os(macOS)
    private static func runSecurity(
      arguments: [String],
      stdinData: Data? = nil,
      timeoutSeconds: TimeInterval = 8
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
        try? inPipe.fileHandleForWriting.write(contentsOf: stdinData)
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
      DispatchQueue(label: "agentc.profile-keychain.read").async {
        collected.set((try? readHandle.readToEnd()) ?? Data())
        drainGroup.leave()
      }
      drainGroup.enter()
      DispatchQueue(label: "agentc.profile-keychain.err").async {
        collectedErr.set((try? errHandle.readToEnd()) ?? Data())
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
        let lines = errText.split(whereSeparator: \.isNewline)
        if errText.contains("SecKeychain") || lines.contains(where: { $0.hasPrefix("security:") }) {
          return nil
        }
      }
      return collected.get()
    }
  #endif
}
