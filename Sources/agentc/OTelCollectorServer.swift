#if os(macOS)
  import AgentIsolation
  import Darwin
  import Dispatch
  import Foundation
  import Synchronization

  /// Lightweight host-side loopback OTLP/HTTP JSON collector (`127.0.0.1:<ephemeral>`).
  /// Exposed to the isolated container as `http://otel.internal:4318` over the
  /// SOCKSNetwork gateway so Claude Code's native OpenTelemetry stream is captured
  /// locally in `~/.agentc/telemetry/otel-raw.jsonl` and surfaced in the Monitor
  /// without ever leaving the machine.
  final class OTelCollectorServer: Sendable {
    static let guestPort: UInt16 = 4318
    static let guestHostname = "otel.internal"
    private static let maxRawFileBytes: UInt64 = 10 * 1024 * 1024

    let port: UInt16
    let authToken: String
    var otlpHeadersValue: String { "Authorization=Bearer \(authToken)" }
    private let sessionId: String
    private let workspacePath: String
    private let listenerFD: Int32
    private let rawLogURL: URL
    private let stopped = Mutex(false)
    private let fileLock = Mutex(())
    private let concurrencyLimit = DispatchSemaphore(value: 16)

    init(sessionId: String, workspacePath: String, telemetryDir: URL = TelemetryStore.defaultTelemetryDirectory()) throws {
      self.sessionId = sessionId
      self.workspacePath = workspacePath
      var rng = SystemRandomNumberGenerator()
      self.authToken = String(format: "%016llx%016llx", rng.next(), rng.next())
      self.rawLogURL = telemetryDir.appendingPathComponent("otel-raw.jsonl")
      try? FileManager.default.createDirectory(at: telemetryDir, withIntermediateDirectories: true)

      let fd = socket(AF_INET, SOCK_STREAM, 0)
      guard fd >= 0 else {
        throw NSError(domain: "OTelCollectorServer", code: Int(errno), userInfo: [NSLocalizedDescriptionKey: "socket failed"])
      }
      var one: Int32 = 1
      _ = setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &one, socklen_t(MemoryLayout<Int32>.size))

      var addr = sockaddr_in()
      addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
      addr.sin_family = sa_family_t(AF_INET)
      addr.sin_port = 0
      addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))

      let bindRes = withUnsafePointer(to: &addr) { ptr in
        ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
          Darwin.bind(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
        }
      }
      guard bindRes == 0, Darwin.listen(fd, 32) == 0 else {
        let err = errno
        close(fd)
        throw NSError(domain: "OTelCollectorServer", code: Int(err), userInfo: [NSLocalizedDescriptionKey: "bind/listen failed"])
      }

      var bound = sockaddr_in()
      var len = socklen_t(MemoryLayout<sockaddr_in>.size)
      _ = withUnsafeMutablePointer(to: &bound) { ptr in
        ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
          getsockname(fd, sockPtr, &len)
        }
      }
      self.port = UInt16(bigEndian: bound.sin_port)
      self.listenerFD = fd

      DispatchQueue(label: "agentc.otel.accept", qos: .utility).async { [weak self] in
        self?.acceptLoop()
      }
    }

    deinit {
      stop()
    }

    func stop() {
      let shouldStop = stopped.withLock { s -> Bool in
        if s { return false }
        s = true
        return true
      }
      guard shouldStop else { return }
      _ = Darwin.shutdown(listenerFD, SHUT_RDWR)
      close(listenerFD)
    }

    private func acceptLoop() {
      while !stopped.withLock({ $0 }) {
        var clientAddr = sockaddr_in()
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        let clientFD = withUnsafeMutablePointer(to: &clientAddr) { ptr in
          ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
            Darwin.accept(listenerFD, sockPtr, &len)
          }
        }
        if clientFD < 0 {
          if errno == EINTR { continue }
          break
        }
        if concurrencyLimit.wait(timeout: .now()) != .success {
          close(clientFD)
          continue
        }
        let semaphore = concurrencyLimit
        DispatchQueue.global(qos: .utility).async { [weak self] in
          defer { semaphore.signal() }
          guard let self else {
            close(clientFD)
            return
          }
          self.handleConnection(clientFD)
        }
      }
    }

    private func handleConnection(_ fd: Int32) {
      defer { close(fd) }
      var noSigPipe: Int32 = 1
      _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))
      var tv = timeval(tv_sec: 3, tv_usec: 0)
      _ = setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
      _ = setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

      var raw = Data()
      var buf = [UInt8](repeating: 0, count: 16384)
      var headerEnd: Int? = nil
      var expectedContentLength = 0
      let maxRequestBytes = 2 * 1024 * 1024

      while raw.count < maxRequestBytes {
        let n = Darwin.recv(fd, &buf, buf.count, 0)
        if n <= 0 { break }
        raw.append(contentsOf: buf[0..<n])
        if headerEnd == nil, let sep = raw.range(of: Data([0x0D, 0x0A, 0x0D, 0x0A])) {
          headerEnd = sep.upperBound
          let headerStr = String(decoding: raw[..<sep.lowerBound], as: UTF8.self)
          for line in headerStr.split(separator: "\r\n") {
            let lower = line.lowercased()
            if lower.hasPrefix("content-length:") {
              let val = line.dropFirst("content-length:".count).trimmingCharacters(in: .whitespaces)
              expectedContentLength = Int(val) ?? 0
            }
          }
        }
        if let end = headerEnd, raw.count - end >= expectedContentLength {
          break
        }
      }

      if let end = headerEnd {
        let headerStr = String(decoding: raw[..<end], as: UTF8.self)
        let lines = headerStr.split(separator: "\r\n", omittingEmptySubsequences: false)
        guard isAuthorizedRequest(headerLines: lines) else {
          let forbidden =
            "HTTP/1.1 403 Forbidden\r\nContent-Type: text/plain\r\nContent-Length: 9\r\nConnection: close\r\n\r\nForbidden"
          _ = forbidden.withCString { ptr in
            Darwin.send(fd, ptr, strlen(ptr), 0)
          }
          return
        }
        let firstLine = lines.first.map(String.init) ?? ""
        let parts = firstLine.split(separator: " ")
        let path = parts.count >= 2 ? String(parts[1]) : "/v1/logs"
        let body = raw.subdata(in: end..<min(raw.count, end + max(0, expectedContentLength)))
        if !body.isEmpty {
          processOTLP(path: path, body: body)
        }
      }

      let response =
        "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: 2\r\nConnection: close\r\n\r\n{}"
      _ = response.withCString { ptr in
        Darwin.send(fd, ptr, strlen(ptr), 0)
      }
    }

    private func isAuthorizedRequest(headerLines: [Substring]) -> Bool {
      var hostHeader: String?
      var authHeader: String?
      for line in headerLines.dropFirst() {
        guard let colon = line.firstIndex(of: ":") else { continue }
        let name = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
        let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        if name == "host" {
          hostHeader = value.lowercased()
        } else if name == "authorization" {
          authHeader = value
        }
      }

      if let hostHeader {
        let hostOnly: String
        if hostHeader.hasPrefix("[") {
          hostOnly = hostHeader.split(separator: "]", maxSplits: 1).first.map { String($0) + "]" } ?? hostHeader
        } else {
          hostOnly = hostHeader.split(separator: ":", maxSplits: 1).first.map(String.init) ?? hostHeader
        }
        let allowedHosts: Set<String> = ["127.0.0.1", "localhost", "[::1]", Self.guestHostname]
        guard allowedHosts.contains(hostOnly) else { return false }
      }

      guard let authHeader else { return false }
      let expected = Array("Bearer \(authToken)".utf8)
      let provided = Array(authHeader.utf8)
      guard expected.count == provided.count else { return false }
      var diff: UInt8 = 0
      for i in 0..<expected.count {
        diff |= expected[i] ^ provided[i]
      }
      return diff == 0
    }

    private func processOTLP(path: String, body: Data) {
      let nowISO = ISO8601DateFormatter().string(from: Date())
      let parsed = try? JSONSerialization.jsonObject(with: body)

      // 1. Append raw OTLP record to `~/.agentc/telemetry/otel-raw.jsonl` for deep post-hoc inspection.
      var envelope: [String: Any] = [
        "ts": nowISO,
        "sessionId": sessionId,
        "workspacePath": workspacePath,
        "path": path,
      ]
      if let parsed {
        envelope["payload"] = parsed
      } else {
        envelope["raw"] = String(decoding: body.prefix(4096), as: UTF8.self)
      }
      if var lineData = try? JSONSerialization.data(withJSONObject: envelope, options: [.sortedKeys]) {
        lineData.append(0x0A)
        appendRawLine(lineData)
      }

      // 2. Surface key OTel log records (errors / tool calls) in real time to TelemetryStore.
      guard let dict = parsed as? [String: Any],
        let resourceLogs = dict["resourceLogs"] as? [[String: Any]]
      else { return }

      for rl in resourceLogs {
        for sl in (rl["scopeLogs"] as? [[String: Any]]) ?? [] {
          for rec in (sl["logRecords"] as? [[String: Any]]) ?? [] {
            let bodyVal = (rec["body"] as? [String: Any])?["stringValue"] as? String ?? ""
            var attrs: [String: String] = [:]
            for attr in (rec["attributes"] as? [[String: Any]]) ?? [] {
              guard let k = attr["key"] as? String,
                let vObj = attr["value"] as? [String: Any]
              else { continue }
              if let s = vObj["stringValue"] as? String {
                attrs[k] = s
              } else if let n = vObj["intValue"] {
                attrs[k] = "\(n)"
              } else if let b = vObj["boolValue"] as? Bool {
                attrs[k] = b ? "true" : "false"
              }
            }
            let eventName = attrs["event.name"] ?? bodyVal
            guard !eventName.isEmpty else { continue }
            let lower = eventName.lowercased()
            if lower.contains("error") || attrs["success"] == "false" {
              let detail = attrs["error"] ?? attrs["tool_name"] ?? bodyVal
              TelemetryStore.shared.recordEvent(
                TelemetryEvent(
                  sessionId: sessionId,
                  workspacePath: workspacePath,
                  kind: .error,
                  title: "OTel · \(eventName)",
                  detail: detail.isEmpty ? nil : String(detail.prefix(300)),
                  ok: false,
                  errorMessage: detail.isEmpty ? eventName : String(detail.prefix(220))
                )
              )
            }
          }
        }
      }
    }

    private func appendRawLine(_ data: Data) {
      fileLock.withLock { _ in
        let fm = FileManager.default
        if let attrs = try? fm.attributesOfItem(atPath: rawLogURL.path),
          let size = attrs[.size] as? UInt64,
          size > Self.maxRawFileBytes
        {
          let backup = rawLogURL.appendingPathExtension("old")
          try? fm.removeItem(at: backup)
          try? fm.moveItem(at: rawLogURL, to: backup)
        }
        if !fm.fileExists(atPath: rawLogURL.path) {
          fm.createFile(atPath: rawLogURL.path, contents: data)
          try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: rawLogURL.path)
        } else if let handle = try? FileHandle(forWritingTo: rawLogURL) {
          defer { try? handle.close() }
          _ = try? handle.seekToEnd()
          try? handle.write(contentsOf: data)
        }
      }
    }
  }
#endif
