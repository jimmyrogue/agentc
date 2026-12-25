#if os(macOS)
  import AgentIsolation
  import CFNetwork
  import CryptoKit
  import Darwin
  import Foundation
  #if canImport(AppKit)
    import AppKit
  #endif

  struct UpdateManifest: Codable, Sendable, Equatable {
    let version: String
    let shortVersion: String?
    let build: Int
    let gitSHA: String
    let tag: String
    let publishedAt: String?
    let url: String
    let sha256: String
    let sizeBytes: Int64?
    let notes: String?

    var displayVersion: String {
      version.hasPrefix("v") ? version : "v\(version)"
    }
  }

  enum AppUpdateError: LocalizedError {
    case invalidManifestURL(String)
    case networkFailure(String)
    case invalidManifest(String)
    case checksumMismatch(expected: String, actual: String)
    case invalidArchive(String)
    case installPermissionDenied(String)
    case commandFailed(String)

    var errorDescription: String? {
      switch self {
      case .invalidManifestURL(let s):
        return "Invalid update URL: \(s)"
      case .networkFailure(let msg):
        return "Failed to fetch update: \(msg)"
      case .invalidManifest(let msg):
        return "Invalid update manifest: \(msg)"
      case .checksumMismatch(let expected, let actual):
        return "SHA-256 verification failed (expected \(expected.prefix(12))..., got \(actual.prefix(12))...)"
      case .invalidArchive(let msg):
        return "Invalid update archive: \(msg)"
      case .installPermissionDenied(let path):
        return "No write permission to \(path). Please ensure agentc.app is in /Applications or a writable folder."
      case .commandFailed(let msg):
        return msg
      }
    }
  }

  enum AppUpdater {
    static let defaultRepo = "jimmyrogue/agentc"

    static var manifestURLString: String {
      if let override = ProcessInfo.processInfo.environment["AGENTC_UPDATE_URL"],
        !override.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      {
        return override.trimmingCharacters(in: .whitespacesAndNewlines)
      }
      let repo = ProcessInfo.processInfo.environment["AGENTC_REPO"] ?? defaultRepo
      return "https://github.com/\(repo)/releases/latest/download/update.json"
    }

    static func currentVersionInfo() -> (version: String, build: Int, gitSHA: String) {
      let info = Bundle.main.infoDictionary
      let plistVersion = (info?["CFBundleShortVersionString"] as? String) ?? ""
      let plistBuild = (info?["CFBundleVersion"] as? String).flatMap(Int.init) ?? 0

      let version: String
      if BuildInfo.version != "dev" && !BuildInfo.version.isEmpty {
        version = BuildInfo.version
      } else if !plistVersion.isEmpty {
        version = plistVersion
      } else {
        version = "dev"
      }

      let build = BuildInfo.buildNumber > 0 ? BuildInfo.buildNumber : plistBuild
      let sha = BuildInfo.gitSHA
      return (version, build, sha)
    }

    static func isNewer(
      _ manifest: UpdateManifest,
      currentVersion: String,
      currentBuild: Int,
      currentGitSHA: String
    ) -> Bool {
      let remoteSHA = manifest.gitSHA.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
      let localSHA = currentGitSHA.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
      if !remoteSHA.isEmpty, !localSHA.isEmpty, localSHA != "unknown", localSHA != "dev" {
        if remoteSHA == localSHA || remoteSHA.hasPrefix(localSHA) || localSHA.hasPrefix(remoteSHA) {
          return false
        }
      }

      if manifest.build > 0 && currentBuild > 0 {
        return manifest.build > currentBuild
      }

      let remoteCore = parseSemverCore(manifest.shortVersion ?? manifest.version)
      let localCore = parseSemverCore(currentVersion)
      if let r = remoteCore, let l = localCore {
        if r != l {
          return r.lexicographicallyPrecedes(l) == false
        }
      }

      // If build number isn't embedded in an older installed app (e.g. <= v1.7.2),
      // treat a different remote commit SHA with a valid build number as newer.
      if manifest.build > 0 && currentBuild == 0 && !remoteSHA.isEmpty {
        return true
      }
      return false
    }

    private static func parseSemverCore(_ raw: String) -> [Int]? {
      var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
      if s.hasPrefix("v") || s.hasPrefix("V") {
        s.removeFirst()
      }
      if let plusIdx = s.firstIndex(of: "+") {
        s = String(s[..<plusIdx])
      }
      if let dashIdx = s.firstIndex(of: "-") {
        s = String(s[..<dashIdx])
      }
      let parts = s.split(separator: ".").compactMap { Int($0) }
      guard parts.count >= 2 else { return nil }
      var padded = parts
      while padded.count < 3 { padded.append(0) }
      return Array(padded.prefix(3))
    }

    static var isOfflineMode: Bool {
      let raw = ProcessInfo.processInfo.environment["AGENTC_OFFLINE"]?
        .trimmingCharacters(in: .whitespacesAndNewlines)
        .lowercased()
      return raw == "1" || raw == "true" || raw == "yes"
    }

    static func fetchManifest(httpProxyPort: UInt16? = nil) async throws -> UpdateManifest {
      if isOfflineMode {
        throw AppUpdateError.networkFailure("Offline mode (AGENTC_OFFLINE=1) disabled update checks.")
      }
      let urlStr = manifestURLString
      guard let url = URL(string: urlStr) else {
        throw AppUpdateError.invalidManifestURL(urlStr)
      }
      var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: 15)
      req.setValue("agentc-updater/\(BuildInfo.version)", forHTTPHeaderField: "User-Agent")

      let cfg = URLSessionConfiguration.ephemeral
      cfg.timeoutIntervalForRequest = 15
      cfg.timeoutIntervalForResource = 20
      if let httpProxyPort, httpProxyPort > 0 {
        cfg.connectionProxyDictionary = [
          kCFNetworkProxiesHTTPEnable as String: 1,
          kCFNetworkProxiesHTTPProxy as String: "127.0.0.1",
          kCFNetworkProxiesHTTPPort as String: Int(httpProxyPort),
          kCFNetworkProxiesHTTPSEnable as String: 1,
          kCFNetworkProxiesHTTPSProxy as String: "127.0.0.1",
          kCFNetworkProxiesHTTPSPort as String: Int(httpProxyPort),
        ]
      }
      let session = URLSession(configuration: cfg)
      defer { session.invalidateAndCancel() }

      let data: Data
      let response: URLResponse
      do {
        (data, response) = try await session.data(for: req)
      } catch {
        throw AppUpdateError.networkFailure(error.localizedDescription)
      }
      if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
        throw AppUpdateError.networkFailure("HTTP \(http.statusCode)")
      }
      do {
        return try JSONDecoder().decode(UpdateManifest.self, from: data)
      } catch {
        throw AppUpdateError.invalidManifest(error.localizedDescription)
      }
    }

    /// Checks remote manifest and returns it if newer than the running version, else `nil`.
    static func checkForUpdate(httpProxyPort: UInt16? = nil) async throws -> UpdateManifest? {
      let manifest = try await fetchManifest(httpProxyPort: httpProxyPort)
      let current = currentVersionInfo()
      if isNewer(
        manifest,
        currentVersion: current.version,
        currentBuild: current.build,
        currentGitSHA: current.gitSHA
      ) {
        return manifest
      }
      return nil
    }

    static func resolvedTargetAppURL() -> URL {
      if Bundle.main.bundleURL.pathExtension == "app" {
        return Bundle.main.bundleURL.standardizedFileURL
      }
      // When invoked via CLI symlink (~/.local/bin/agentc -> /Applications/agentc.app/Contents/MacOS/agentc)
      let execURL = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
      var cursor = execURL
      while cursor.path != "/" {
        if cursor.pathExtension == "app" {
          return cursor.standardizedFileURL
        }
        cursor = cursor.deletingLastPathComponent()
      }
      return URL(fileURLWithPath: "/Applications/agentc.app")
    }

    /// Removes the `.agentc-old` backup bundle left by a previous atomic update swap once no
    /// running sandbox VM session is still executing from inside `.agentc-old`.
    static func cleanupPreviousAppBackup() {
      // Tests use their own telemetry folder, so they can't see the sessions that still need it.
      guard !TelemetryStore.isRunningUnderTestHarness() else { return }
      let target = resolvedTargetAppURL()
      let backup = target.deletingLastPathComponent().appendingPathComponent(".agentc-old")
      guard FileManager.default.fileExists(atPath: backup.path) else { return }

      let backupPrefix = backup.standardizedFileURL.path + "/"
      let store = TelemetryStore(baseDirectory: TelemetryStore.defaultTelemetryDirectory())
      let hasLiveSessionInBackup = store.loadSessions().contains { rec in
        guard rec.endedAt == nil, rec.pid > 1, TelemetryStore.isProcessAlive(pid: rec.pid) else {
          return false
        }
        var pathBuf = [UInt8](repeating: 0, count: 4096)
        let len = proc_pidpath(rec.pid, &pathBuf, UInt32(pathBuf.count))
        guard len > 0 else { return false }
        let execPath = String(decoding: pathBuf.prefix(Int(len)), as: UTF8.self)
        return execPath.hasPrefix(backupPrefix)
      }
      guard !hasLiveSessionInBackup else { return }

      try? FileManager.default.removeItem(at: backup)
    }

    /// Downloads, verifies SHA-256, unpacks, verifies signature, atomically swaps `.app`,
    /// and relinks `~/.local/bin/agentc`.
    @discardableResult
    static func downloadAndInstall(
      _ manifest: UpdateManifest,
      targetAppURL: URL? = nil,
      onProgress: (@Sendable (Double, String) -> Void)? = nil
    ) async throws -> URL {
      guard let downloadURL = URL(string: manifest.url) else {
        throw AppUpdateError.invalidManifestURL(manifest.url)
      }

      let targetURL = (targetAppURL ?? resolvedTargetAppURL()).standardizedFileURL
      let parentDir = targetURL.deletingLastPathComponent()
      let fm = FileManager.default

      guard fm.isWritableFile(atPath: parentDir.path) else {
        throw AppUpdateError.installPermissionDenied(parentDir.path)
      }

      onProgress?(0.02, "downloading")
      let tmpZipURL = try await downloadFileWithProgress(from: downloadURL) { fraction in
        onProgress?(0.02 + fraction * 0.78, "downloading")
      }
      defer { try? fm.removeItem(at: tmpZipURL) }

      onProgress?(0.82, "verifying")
      let actualSHA = try sha256Hex(of: tmpZipURL)
      let expectedSHA = manifest.sha256.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
      guard !expectedSHA.isEmpty, actualSHA == expectedSHA else {
        throw AppUpdateError.checksumMismatch(expected: expectedSHA, actual: actualSHA)
      }

      onProgress?(0.86, "extracting")
      let stagingDir = parentDir.appendingPathComponent(".agentc-update-\(UUID().uuidString)")
      try fm.createDirectory(at: stagingDir, withIntermediateDirectories: true)
      defer { try? fm.removeItem(at: stagingDir) }

      try runTool("/usr/bin/ditto", arguments: ["-x", "-k", tmpZipURL.path, stagingDir.path])

      let stagedApp = stagingDir.appendingPathComponent("agentc.app")
      guard fm.fileExists(atPath: stagedApp.path) else {
        throw AppUpdateError.invalidArchive("agentc.app not found inside archive")
      }

      _ = try? runTool("/usr/bin/xattr", arguments: ["-dr", "com.apple.quarantine", stagedApp.path])
      try runTool("/usr/bin/codesign", arguments: ["--verify", "--deep", "--strict", stagedApp.path])

      onProgress?(0.94, "installing")
      let backupURL = parentDir.appendingPathComponent(".agentc-old")
      if fm.fileExists(atPath: backupURL.path) {
        try? fm.removeItem(at: backupURL)
      }

      let hadExistingApp = fm.fileExists(atPath: targetURL.path)
      if hadExistingApp {
        try fm.moveItem(at: targetURL, to: backupURL)
      }
      do {
        try fm.moveItem(at: stagedApp, to: targetURL)
      } catch {
        // Atomic rollback on failure.
        if hadExistingApp, !fm.fileExists(atPath: targetURL.path), fm.fileExists(atPath: backupURL.path) {
          try? fm.moveItem(at: backupURL, to: targetURL)
        }
        throw error
      }

      // Re-link ~/.local/bin/agentc -> <targetURL>/Contents/MacOS/agentc
      let cliDir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin")
      let cliLink = cliDir.appendingPathComponent("agentc")
      let binaryInsideApp = targetURL.appendingPathComponent("Contents/MacOS/agentc")
      if fm.isExecutableFile(atPath: binaryInsideApp.path) {
        try? fm.createDirectory(at: cliDir, withIntermediateDirectories: true)
        try? fm.removeItem(at: cliLink)
        try? fm.createSymbolicLink(atPath: cliLink.path, withDestinationPath: binaryInsideApp.path)
      }

      onProgress?(1.0, "done")
      return targetURL
    }

    #if canImport(AppKit)
      @MainActor
      static func relaunchGUIApp(at appURL: URL) {
        let escaped = appURL.path.replacingOccurrences(of: "'", with: "'\\''")
        let pid = ProcessInfo.processInfo.processIdentifier

        // Dismiss any attached modal sheets (e.g. About sheet), otherwise AppKit
        // silently defers/ignores NSApp.terminate(nil).
        for window in NSApp.windows {
          for sheet in window.sheets {
            window.endSheet(sheet)
          }
        }

        // Wait for this GUI PID to exit cleanly (with a TERM fallback) before launching
        // the updated bundle so two GUI instances never appear side-by-side.
        let script = """
          for _ in 1 2 3 4 5 6 7 8 9 10; do
            kill -0 \(pid) 2>/dev/null || break
            sleep 0.1
          done
          if kill -0 \(pid) 2>/dev/null; then
            kill -TERM \(pid) 2>/dev/null || true
            sleep 0.25
          fi
          /usr/bin/open '\(escaped)'
          """

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/sh")
        proc.arguments = ["-c", script]
        try? proc.run()

        NSApp.terminate(nil)
        // Guaranteed fallback in case a modal/sheet still blocks NSApp.terminate.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
          Darwin.exit(0)
        }
      }
    #endif

    // MARK: - Helpers

    private static func sha256Hex(of fileURL: URL) throws -> String {
      let handle = try FileHandle(forReadingFrom: fileURL)
      defer { try? handle.close() }
      var hasher = SHA256()
      while true {
        let chunk = try handle.read(upToCount: 1024 * 1024) ?? Data()
        if chunk.isEmpty { break }
        hasher.update(data: chunk)
      }
      return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    @discardableResult
    private static func runTool(_ executable: String, arguments: [String]) throws -> String {
      let proc = Process()
      proc.executableURL = URL(fileURLWithPath: executable)
      proc.arguments = arguments
      let outPipe = Pipe()
      let errPipe = Pipe()
      proc.standardOutput = outPipe
      proc.standardError = errPipe
      try proc.run()
      proc.waitUntilExit()
      let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
      let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
      if proc.terminationStatus != 0 {
        let errText = String(decoding: errData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        let outText = String(decoding: outData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        let detail = !errText.isEmpty ? errText : (!outText.isEmpty ? outText : "exit code \(proc.terminationStatus)")
        throw AppUpdateError.commandFailed("\(URL(fileURLWithPath: executable).lastPathComponent) failed: \(detail)")
      }
      return String(decoding: outData, as: UTF8.self)
    }

    private static func downloadFileWithProgress(
      from url: URL,
      onProgress: @escaping @Sendable (Double) -> Void
    ) async throws -> URL {
      try await withCheckedThrowingContinuation { continuation in
        let delegate = ProgressDownloadDelegate(onProgress: onProgress, continuation: continuation)
        let session = URLSession(configuration: .ephemeral, delegate: delegate, delegateQueue: nil)
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: 120)
        req.setValue("agentc-updater/\(BuildInfo.version)", forHTTPHeaderField: "User-Agent")
        let task = session.downloadTask(with: req)
        delegate.session = session
        task.resume()
      }
    }
  }

  private final class ProgressDownloadDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let onProgress: @Sendable (Double) -> Void
    private var continuation: CheckedContinuation<URL, Error>?
    private let lock = NSLock()
    var session: URLSession?

    init(
      onProgress: @escaping @Sendable (Double) -> Void,
      continuation: CheckedContinuation<URL, Error>
    ) {
      self.onProgress = onProgress
      self.continuation = continuation
    }

    private func finish(_ result: Result<URL, Error>) {
      lock.lock()
      let cont = continuation
      continuation = nil
      let sess = session
      session = nil
      lock.unlock()
      sess?.finishTasksAndInvalidate()
      if let cont {
        cont.resume(with: result)
      }
    }

    func urlSession(
      _ session: URLSession,
      downloadTask: URLSessionDownloadTask,
      didWriteData bytesWritten: Int64,
      totalBytesWritten: Int64,
      totalBytesExpectedToWrite: Int64
    ) {
      guard totalBytesExpectedToWrite > 0 else { return }
      let fraction = min(1.0, max(0.0, Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)))
      onProgress(fraction)
    }

    func urlSession(
      _ session: URLSession,
      downloadTask: URLSessionDownloadTask,
      didFinishDownloadingTo location: URL
    ) {
      if let http = downloadTask.response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
        finish(.failure(AppUpdateError.networkFailure("HTTP \(http.statusCode)")))
        return
      }
      let dest = FileManager.default.temporaryDirectory.appendingPathComponent("agentc-update-\(UUID().uuidString).zip")
      do {
        try FileManager.default.moveItem(at: location, to: dest)
        finish(.success(dest))
      } catch {
        finish(.failure(error))
      }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
      if let error {
        finish(.failure(AppUpdateError.networkFailure(error.localizedDescription)))
      }
    }
  }
#endif
