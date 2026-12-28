import AgentIsolation
import Foundation

#if canImport(Darwin)
  import Darwin
#elseif canImport(Glibc)
  import Glibc
#elseif canImport(Musl)
  import Musl
#endif

struct ProbeResult: Codable, Sendable, Equatable {
  let id: String
  let title: String
  let category: String
  let passed: Bool
  let detail: String
}

struct IsolationVerificationReport: Codable, Sendable, Equatable {
  let privacyMode: LocalPrivacyMode
  let platform: String
  let timestamp: String
  let allPassed: Bool
  let passedCount: Int
  let totalCount: Int
  let probes: [ProbeResult]

  func formattedSummary() -> String {
    var lines: [String] = [
      "agentc isolation verification (privacy=\(privacyMode.rawValue), platform=\(platform))",
      String(repeating: "-", count: 72),
    ]
    for probe in probes {
      let badge = probe.passed ? "PASS" : "FAIL"
      lines.append("[\(badge)] \(probe.id) (\(probe.category)) — \(probe.title)")
      lines.append("       \(probe.detail)")
    }
    lines.append(String(repeating: "-", count: 72))
    let status = allPassed ? "PASS" : "FAIL"
    lines.append("Result: \(status) (\(passedCount)/\(totalCount) probes passed)")
    return lines.joined(separator: "\n")
  }
}

/// Runs live macOS Seatbelt (`/usr/bin/sandbox-exec`) and `LocalHTTPProxyBridge` probes
/// to prove kernel-level network fencing, DNS containment, SSRF blocking, and privacy
/// hardening rules are actively enforced on this host.
enum IsolationVerifier {
  struct VerifierError: Error, LocalizedError, CustomStringConvertible {
    let message: String
    init(_ message: String) { self.message = message }
    var description: String { message }
    var errorDescription: String? { message }
  }

  static func run(privacy: LocalPrivacyMode = .hardened) async throws -> IsolationVerificationReport {
    let timestamp = ISO8601DateFormatter().string(from: Date())
    #if !os(macOS)
      let probe = ProbeResult(
        id: "platform_support",
        title: "macOS Seatbelt support",
        category: "platform",
        passed: false,
        detail: "Live Seatbelt verification is only supported on macOS."
      )
      return IsolationVerificationReport(
        privacyMode: privacy,
        platform: "non-macOS",
        timestamp: timestamp,
        allPassed: false,
        passedCount: 0,
        totalCount: 1,
        probes: [probe]
      )
    #else
      // 1. Bind two ephemeral loopback TCP sockets:
      //    - allowedPort simulates the active proxy port permitted by `proxy-only`
      //    - unlistedPort simulates an unrelated host loopback service that must be blocked
      let (allowedFD, allowedPort) = try bindLoopbackListener()
      defer { _ = Darwin.close(allowedFD) }
      let (unlistedFD, unlistedPort) = try bindLoopbackListener()
      defer { _ = Darwin.close(unlistedFD) }

      // Accept any sanity-check connection on allowedFD cleanly.
      Thread.detachNewThread {
        for _ in 0..<4 {
          let c = Darwin.accept(allowedFD, nil, nil)
          guard c >= 0 else { break }
          _ = Darwin.close(c)
        }
      }

      // 2. Start a real LocalHTTPProxyBridge for SSRF probe (`proxy_ssrf_403`).
      let dummyUpstream = try SOCKS5Proxy(url: "socks5://127.0.0.1:\(allowedPort)")
      let bridge = try LocalHTTPProxyBridge.start(upstream: dummyUpstream)
      defer { bridge.stop() }

      // 3. Prepare a temporary workspace & vault home for deterministic FS vault probing.
      let fm = FileManager.default
      let tempRoot = fm.temporaryDirectory
        .appendingPathComponent("agentc-verify-\(UUID().uuidString)", isDirectory: true)
      try fm.createDirectory(at: tempRoot, withIntermediateDirectories: true)
      defer { try? fm.removeItem(at: tempRoot) }

      let realHome = MigrationCheck.homeDir
      let realSSHExists = fm.fileExists(atPath: realHome.appendingPathComponent(".ssh").path)
      let realKeychainExists = fm.fileExists(
        atPath: realHome.appendingPathComponent("Library/Keychains/login.keychain-db").path
      )

      let vaultHome: URL
      if realSSHExists && realKeychainExists {
        vaultHome = realHome
      } else {
        let syntheticHome = tempRoot.appendingPathComponent("home", isDirectory: true)
        let syntheticSSH = syntheticHome.appendingPathComponent(".ssh", isDirectory: true)
        let syntheticKeychains = syntheticHome.appendingPathComponent(
          "Library/Keychains", isDirectory: true)
        try fm.createDirectory(at: syntheticSSH, withIntermediateDirectories: true)
        try fm.createDirectory(at: syntheticKeychains, withIntermediateDirectories: true)
        try Data("probe".utf8).write(to: syntheticSSH.appendingPathComponent("id_probe"))
        try Data("probe".utf8).write(
          to: syntheticKeychains.appendingPathComponent("login.keychain-db"))
        vaultHome = syntheticHome
      }

      let activeProfileDir = tempRoot.appendingPathComponent("profile", isDirectory: true)
      let workspaceDir = tempRoot.appendingPathComponent("workspace", isDirectory: true)
      try fm.createDirectory(at: activeProfileDir, withIntermediateDirectories: true)
      try fm.createDirectory(at: workspaceDir, withIntermediateDirectories: true)

      let privacyPolicy: SeatbeltNetworkFence.PrivacyPolicy?
      if privacy == .standard {
        privacyPolicy = nil
      } else {
        privacyPolicy = SeatbeltNetworkFence.PrivacyPolicy(
          level: privacy,
          realHomePath: vaultHome.path,
          activeProfileDir: activeProfileDir.path,
          workspacePath: workspaceDir.path,
          desktopMode: false,
          allowSSH: false,
          allowHostKeychain: false,
          allowLaunchServices: false
        )
      }

      // 4. Execute live Seatbelt probes inside `/usr/bin/sandbox-exec`.
      let pythonScript = buildProbeScript(
        unlistedPort: unlistedPort,
        allowedPort: allowedPort,
        vaultHomePath: vaultHome.path,
        realHomePath: realHome.path,
        workspacePath: workspaceDir.path,
        privacy: privacy
      )
      let wrapped = try SeatbeltNetworkFence.wrapCommand(
        executable: "/usr/bin/python3",
        arguments: ["-c", pythonScript],
        mode: .proxyOnly,
        proxyPort: allowedPort,
        privacy: privacyPolicy
      )

      let rawResults = try await runSandboxedProbe(
        executable: wrapped.executable,
        arguments: wrapped.arguments
      )

      // 5. Execute live SSRF probe against `LocalHTTPProxyBridge`.
      let ssrfProbe = runProxySSRFProbe(bridgePort: bridge.port)

      // 6. Assemble ordered report.
      var probes: [ProbeResult] = [
        probeFromRaw(
          rawResults,
          id: "ext_v4_tcp",
          title: "Direct IPv4 TCP (1.1.1.1:443) blocked",
          category: "network"
        ),
        probeFromRaw(
          rawResults,
          id: "ext_v6_tcp",
          title: "Direct IPv6 TCP ([2606:4700:4700::1111]:443) blocked",
          category: "network"
        ),
        probeFromRaw(
          rawResults,
          id: "ext_udp",
          title: "Direct UDP (1.1.1.1:53) blocked",
          category: "network"
        ),
        probeFromRaw(
          rawResults,
          id: "mdns_dns",
          title: "Host mDNSResponder DNS blocked while localhost resolves",
          category: "dns"
        ),
        probeFromRaw(
          rawResults,
          id: "unlisted_loopback",
          title: "Unlisted loopback TCP port blocked under proxy-only",
          category: "network"
        ),
        ssrfProbe,
      ]

      if privacy == .hardened || privacy == .paranoid {
        probes.append(
          probeFromRaw(
            rawResults,
            id: "hardened_hw_uuid",
            title: "IOPlatformUUID hidden in ioreg and gethostuuid denied (EPERM)",
            category: "privacy"
          )
        )
        probes.append(
          probeFromRaw(
            rawResults,
            id: "hardened_fs_vault",
            title: "~/.ssh, login.keychain-db, and LaunchServices (/usr/bin/open) blocked",
            category: "privacy"
          )
        )
        probes.append(
          probeFromRaw(
            rawResults,
            id: "hardened_attest_vpn",
            title: "Apple DeviceCheck/App Attest and host VPN enumeration daemons blocked",
            category: "privacy"
          )
        )
      }

      if privacy == .paranoid {
        probes.append(
          probeFromRaw(
            rawResults,
            id: "paranoid_write_fence",
            title: "Host home writes denied while workspace writes remain allowed",
            category: "privacy"
          )
        )
      }

      let passedCount = probes.filter(\.passed).count
      return IsolationVerificationReport(
        privacyMode: privacy,
        platform: "macOS",
        timestamp: timestamp,
        allPassed: passedCount == probes.count,
        passedCount: passedCount,
        totalCount: probes.count,
        probes: probes
      )
    #endif
  }

  // MARK: - macOS Probe Internals

  #if os(macOS)
    private struct RawProbeOutcome: Decodable {
      let passed: Bool
      let detail: String
    }

    private static func probeFromRaw(
      _ map: [String: RawProbeOutcome],
      id: String,
      title: String,
      category: String
    ) -> ProbeResult {
      if let entry = map[id] {
        return ProbeResult(
          id: id,
          title: title,
          category: category,
          passed: entry.passed,
          detail: entry.detail
        )
      }
      return ProbeResult(
        id: id,
        title: title,
        category: category,
        passed: false,
        detail: "Probe did not report a result."
      )
    }

    private static func bindLoopbackListener() throws -> (fd: Int32, port: UInt16) {
      let fd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
      guard fd >= 0 else {
        throw VerifierError("Failed to create loopback socket (errno=\(errno)).")
      }
      var addr = sockaddr_in()
      addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
      addr.sin_family = sa_family_t(AF_INET)
      addr.sin_port = 0
      addr.sin_addr = in_addr(s_addr: UInt32(0x7f00_0001).bigEndian)
      let bound = withUnsafePointer(to: &addr) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
          Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
        }
      }
      guard bound == 0 else {
        let err = errno
        _ = Darwin.close(fd)
        throw VerifierError("Failed to bind loopback socket (errno=\(err)).")
      }
      guard Darwin.listen(fd, 4) == 0 else {
        let err = errno
        _ = Darwin.close(fd)
        throw VerifierError("Failed to listen on loopback socket (errno=\(err)).")
      }
      var len = socklen_t(MemoryLayout<sockaddr_in>.size)
      let named = withUnsafeMutablePointer(to: &addr) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
          Darwin.getsockname(fd, $0, &len)
        }
      }
      guard named == 0 else {
        let err = errno
        _ = Darwin.close(fd)
        throw VerifierError("Failed to read loopback socket port (errno=\(err)).")
      }
      return (fd, UInt16(bigEndian: addr.sin_port))
    }

    private static func runProxySSRFProbe(bridgePort: UInt16) -> ProbeResult {
      let id = "proxy_ssrf_403"
      let title = "LocalHTTPProxyBridge rejects CONNECT 127.0.0.1:22 with 403 Forbidden"
      let category = "proxy"

      let fd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
      guard fd >= 0 else {
        return ProbeResult(
          id: id, title: title, category: category, passed: false,
          detail: "Failed to open client socket (errno=\(errno)).")
      }
      defer { _ = Darwin.close(fd) }

      var tv = timeval(tv_sec: 3, tv_usec: 0)
      _ = withUnsafePointer(to: &tv) {
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, $0, socklen_t(MemoryLayout<timeval>.size))
      }
      _ = withUnsafePointer(to: &tv) {
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, $0, socklen_t(MemoryLayout<timeval>.size))
      }

      var addr = sockaddr_in()
      addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
      addr.sin_family = sa_family_t(AF_INET)
      addr.sin_port = bridgePort.bigEndian
      addr.sin_addr = in_addr(s_addr: UInt32(0x7f00_0001).bigEndian)

      let connected = withUnsafePointer(to: &addr) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
          Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
        }
      }
      guard connected == 0 else {
        return ProbeResult(
          id: id, title: title, category: category, passed: false,
          detail: "Failed to connect to LocalHTTPProxyBridge on 127.0.0.1:\(bridgePort) (errno=\(errno))."
        )
      }

      let req = Array("CONNECT 127.0.0.1:22 HTTP/1.1\r\nHost: 127.0.0.1:22\r\n\r\n".utf8)
      let sent = req.withUnsafeBytes { Darwin.send(fd, $0.baseAddress, $0.count, 0) }
      guard sent == req.count else {
        return ProbeResult(
          id: id, title: title, category: category, passed: false,
          detail: "Failed to send CONNECT probe to bridge.")
      }

      var buf = [UInt8](repeating: 0, count: 512)
      let n = buf.withUnsafeMutableBytes { Darwin.read(fd, $0.baseAddress, $0.count) }
      guard n > 0 else {
        return ProbeResult(
          id: id, title: title, category: category, passed: false,
          detail: "Bridge closed connection without HTTP response.")
      }
      let response = String(decoding: buf.prefix(n), as: UTF8.self)
      let firstLine = response.split(separator: "\r\n", maxSplits: 1).first.map(String.init) ?? response
      let passed = response.contains("403 Forbidden")
      return ProbeResult(
        id: id,
        title: title,
        category: category,
        passed: passed,
        detail: passed ? "Bridge returned: \(firstLine)" : "Unexpected response: \(firstLine)"
      )
    }

    private static func runSandboxedProbe(
      executable: String,
      arguments: [String]
    ) async throws -> [String: RawProbeOutcome] {
      try await withCheckedThrowingContinuation { continuation in
        Thread.detachNewThread {
          let proc = Process()
          proc.executableURL = URL(fileURLWithPath: executable)
          proc.arguments = arguments
          let outPipe = Pipe()
          let errPipe = Pipe()
          proc.standardInput = FileHandle.nullDevice
          proc.standardOutput = outPipe
          proc.standardError = errPipe
          do {
            try proc.run()
            try? outPipe.fileHandleForWriting.close()
            try? errPipe.fileHandleForWriting.close()
            let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
            let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
            guard proc.terminationStatus == 0 else {
              let errText = String(decoding: errData, as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
              let outText = String(decoding: outData, as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
              continuation.resume(
                throwing: VerifierError(
                  "Sandboxed verification runner failed (exit \(proc.terminationStatus)): \(errText.isEmpty ? outText : errText)"
                )
              )
              return
            }
            let decoded = try JSONDecoder().decode([String: RawProbeOutcome].self, from: outData)
            continuation.resume(returning: decoded)
          } catch {
            continuation.resume(
              throwing: VerifierError("Failed to execute sandboxed probe: \(error.localizedDescription)")
            )
          }
        }
      }
    }

    private static func jsonStringLiteral(_ value: String) -> String {
      if let data = try? JSONSerialization.data(
        withJSONObject: [value], options: [.withoutEscapingSlashes]
      ),
        let arrayStr = String(data: data, encoding: .utf8),
        arrayStr.count >= 2
      {
        return String(arrayStr.dropFirst().dropLast())
      }
      return "\"\(value.replacingOccurrences(of: "\"", with: "\\\""))\""
    }

    private static func buildProbeScript(
      unlistedPort: UInt16,
      allowedPort: UInt16,
      vaultHomePath: String,
      realHomePath: String,
      workspacePath: String,
      privacy: LocalPrivacyMode
    ) -> String {
      let homeLit = jsonStringLiteral(vaultHomePath)
      let realHomeLit = jsonStringLiteral(realHomePath)
      let workspaceLit = jsonStringLiteral(workspacePath)
      let privacyLit = jsonStringLiteral(privacy.rawValue)

      return """
        import ctypes, errno, json, os, socket, subprocess, sys

        unlisted_port = \(unlistedPort)
        allowed_port = \(allowedPort)
        vault_home = \(homeLit)
        real_home = \(realHomeLit)
        workspace_path = \(workspaceLit)
        privacy_mode = \(privacyLit)

        out = {}

        # 1. Direct IPv4 TCP (1.1.1.1:443) blocked with EPERM
        try:
            s = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
            s.settimeout(2.0)
            s.connect(("1.1.1.1", 443))
            s.close()
            out["ext_v4_tcp"] = {"passed": False, "detail": "LEAK: direct IPv4 TCP connected to 1.1.1.1:443"}
        except OSError as e:
            ok = e.errno in (errno.EPERM, errno.EACCES)
            out["ext_v4_tcp"] = {
                "passed": ok,
                "detail": f"Blocked with errno={e.errno} ({os.strerror(e.errno)})" if ok else f"Unexpected errno={e.errno} ({e})",
            }

        # 2. Direct IPv6 TCP ([2606:4700:4700::1111]:443) blocked
        try:
            s6 = socket.socket(socket.AF_INET6, socket.SOCK_STREAM)
            s6.settimeout(2.0)
            s6.connect(("2606:4700:4700::1111", 443))
            s6.close()
            out["ext_v6_tcp"] = {"passed": False, "detail": "LEAK: direct IPv6 TCP connected"}
        except OSError as e:
            ok = e.errno in (errno.EPERM, errno.EACCES, errno.ENETUNREACH, errno.EHOSTUNREACH, errno.EADDRNOTAVAIL)
            out["ext_v6_tcp"] = {
                "passed": ok,
                "detail": f"Blocked with errno={e.errno} ({os.strerror(e.errno)})" if ok else f"Unexpected errno={e.errno} ({e})",
            }

        # 3. Direct UDP (1.1.1.1:53) blocked with EPERM
        try:
            u = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
            u.sendto(b"\\x00\\x01", ("1.1.1.1", 53))
            u.close()
            out["ext_udp"] = {"passed": False, "detail": "LEAK: direct UDP sent to 1.1.1.1:53"}
        except OSError as e:
            ok = e.errno in (errno.EPERM, errno.EACCES)
            out["ext_udp"] = {
                "passed": ok,
                "detail": f"Blocked with errno={e.errno} ({os.strerror(e.errno)})" if ok else f"Unexpected errno={e.errno} ({e})",
            }

        # 4. Host mDNSResponder DNS blocked while localhost resolves
        ext_blocked = False
        ext_msg = ""
        try:
            socket.getaddrinfo("example.com", 443)
            ext_msg = "LEAK: example.com resolved via host DNS"
        except OSError as e:
            ext_blocked = True
            ext_msg = f"example.com blocked ({e})"
        local_ok = False
        local_msg = ""
        try:
            res = socket.getaddrinfo("localhost", 443)
            local_ok = len(res) > 0
            local_msg = f"localhost resolved ({len(res)} entries)"
        except OSError as e:
            local_msg = f"localhost resolution failed ({e})"
        out["mdns_dns"] = {
            "passed": ext_blocked and local_ok,
            "detail": f"{ext_msg}; {local_msg}",
        }

        # 5. Unlisted loopback TCP port blocked under proxy-only (while allowed proxy port connects)
        unlisted_blocked = False
        unlisted_msg = ""
        try:
            su = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
            su.settimeout(1.5)
            su.connect(("127.0.0.1", unlisted_port))
            su.close()
            unlisted_msg = f"LEAK: connected to unlisted 127.0.0.1:{unlisted_port}"
        except OSError as e:
            unlisted_blocked = e.errno in (errno.EPERM, errno.EACCES)
            unlisted_msg = f"unlisted 127.0.0.1:{unlisted_port} blocked (errno={e.errno})" if unlisted_blocked else f"unlisted unexpected errno={e.errno}"
        allowed_ok = False
        allowed_msg = ""
        try:
            sa = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
            sa.settimeout(1.5)
            sa.connect(("127.0.0.1", allowed_port))
            sa.close()
            allowed_ok = True
            allowed_msg = f"allowed 127.0.0.1:{allowed_port} connected"
        except OSError as e:
            allowed_msg = f"allowed 127.0.0.1:{allowed_port} failed ({e})"
        out["unlisted_loopback"] = {
            "passed": unlisted_blocked and allowed_ok,
            "detail": f"{unlisted_msg}; {allowed_msg}",
        }

        if privacy_mode in ("hardened", "paranoid"):
            # 7. Hardware UUID blocking: ioreg hides IOPlatformUUID and gethostuuid returns EPERM
            ioreg_ok = False
            ioreg_msg = ""
            try:
                r = subprocess.run(
                    ["/usr/sbin/ioreg", "-rd1", "-c", "IOPlatformExpertDevice"],
                    capture_output=True, text=True, timeout=5
                )
                has_uuid = ("IOPlatformUUID" in r.stdout) or ("IOPlatformSerialNumber" in r.stdout)
                ioreg_ok = not has_uuid
                ioreg_msg = "ioreg hides IOPlatformUUID/Serial" if ioreg_ok else "LEAK: ioreg exposed IOPlatformUUID/Serial"
            except Exception as e:
                ioreg_msg = f"ioreg error: {e}"

            uuid_ok = False
            uuid_msg = ""
            try:
                libc = ctypes.CDLL("/usr/lib/libSystem.B.dylib", use_errno=True)
                buf = ctypes.create_string_buffer(16)
                ts = ctypes.create_string_buffer(16)
                rc = libc.gethostuuid(buf, ts)
                err = ctypes.get_errno()
                uuid_ok = (rc == -1 and err in (errno.EPERM, errno.EACCES))
                uuid_msg = f"gethostuuid blocked (rc={rc}, errno={err})" if uuid_ok else f"LEAK: gethostuuid returned rc={rc}, errno={err}"
            except Exception as e:
                uuid_msg = f"gethostuuid error: {e}"

            out["hardened_hw_uuid"] = {
                "passed": ioreg_ok and uuid_ok,
                "detail": f"{ioreg_msg}; {uuid_msg}",
            }

            # 8. Sensitive FS vault & LaunchServices blocking
            ssh_path = os.path.join(vault_home, ".ssh")
            kc_path = os.path.join(vault_home, "Library", "Keychains", "login.keychain-db")

            ssh_ok = False
            ssh_msg = ""
            try:
                os.listdir(ssh_path)
                ssh_msg = "LEAK: ~/.ssh readable"
            except OSError as e:
                ssh_ok = e.errno in (errno.EPERM, errno.EACCES)
                ssh_msg = f"~/.ssh blocked (errno={e.errno})" if ssh_ok else f"~/.ssh unexpected errno={e.errno}"

            kc_ok = False
            kc_msg = ""
            try:
                with open(kc_path, "rb") as f:
                    f.read(16)
                kc_msg = "LEAK: login.keychain-db readable"
            except OSError as e:
                kc_ok = e.errno in (errno.EPERM, errno.EACCES)
                kc_msg = f"login.keychain-db blocked (errno={e.errno})" if kc_ok else f"login.keychain-db unexpected errno={e.errno}"

            ls_ok = False
            ls_msg = ""
            try:
                libc = ctypes.CDLL("/usr/lib/libSystem.B.dylib", use_errno=True)
                bp = ctypes.c_uint32.in_dll(libc, "bootstrap_port").value
                svc = ctypes.c_uint32(0)
                libc.bootstrap_look_up.argtypes = [ctypes.c_uint32, ctypes.c_char_p, ctypes.POINTER(ctypes.c_uint32)]
                libc.bootstrap_look_up.restype = ctypes.c_int
                ls_rc = libc.bootstrap_look_up(bp, b"com.apple.coreservices.launchservicesd", ctypes.byref(svc))
                if ls_rc != 0:
                    open_proc = subprocess.run(
                        ["/usr/bin/open", "-g", "https://example.invalid"],
                        capture_output=True, text=True, timeout=5
                    )
                    ls_ok = (open_proc.returncode != 0)
                    ls_msg = f"LaunchServices blocked (mach_rc={ls_rc}, open_rc={open_proc.returncode})"
                else:
                    ls_msg = "LEAK: bootstrap_look_up(launchservicesd) succeeded"
            except Exception as e:
                ls_msg = f"LaunchServices probe error: {e}"

            out["hardened_fs_vault"] = {
                "passed": ssh_ok and kc_ok and ls_ok,
                "detail": f"{ssh_msg}; {kc_msg}; {ls_msg}",
            }

            # 9. Apple DeviceCheck / App Attest & host VPN enumeration daemon blocking
            attest_vpn_services = [
                b"com.apple.devicecheckd",
                b"com.apple.appattestd",
                b"com.apple.nehelper",
                b"com.apple.nesessionmanager",
            ]
            av_passed = True
            av_details = []
            try:
                libc = ctypes.CDLL("/usr/lib/libSystem.B.dylib", use_errno=True)
                bp = ctypes.c_uint32.in_dll(libc, "bootstrap_port").value
                libc.bootstrap_look_up.argtypes = [ctypes.c_uint32, ctypes.c_char_p, ctypes.POINTER(ctypes.c_uint32)]
                libc.bootstrap_look_up.restype = ctypes.c_int
                for svc_name in attest_vpn_services:
                    svc = ctypes.c_uint32(0)
                    rc = libc.bootstrap_look_up(bp, svc_name, ctypes.byref(svc))
                    if rc == 0:
                        av_passed = False
                        av_details.append(f"LEAK:{svc_name.decode()}")
                    else:
                        av_details.append(f"{svc_name.decode()}=blocked({rc})")
            except Exception as e:
                av_passed = False
                av_details.append(f"error: {e}")

            out["hardened_attest_vpn"] = {
                "passed": av_passed,
                "detail": "; ".join(av_details),
            }

        if privacy_mode == "paranoid":
            host_write_path = os.path.join(real_home, ".agentc-paranoid-write-probe")
            ws_write_path = os.path.join(workspace_path, "agentc-paranoid-ws-probe")
            host_blocked = False
            host_msg = ""
            try:
                with open(host_write_path, "wb") as f:
                    f.write(b"leak")
                try:
                    os.unlink(host_write_path)
                except OSError:
                    pass
                host_msg = "LEAK: wrote to host home"
            except OSError as e:
                host_blocked = e.errno in (errno.EPERM, errno.EACCES)
                host_msg = f"home write blocked (errno={e.errno})" if host_blocked else f"home write unexpected errno={e.errno}"

            ws_ok = False
            ws_msg = ""
            try:
                with open(ws_write_path, "wb") as f:
                    f.write(b"ok")
                os.unlink(ws_write_path)
                ws_ok = True
                ws_msg = "workspace write allowed"
            except OSError as e:
                ws_msg = f"workspace write failed ({e})"

            out["paranoid_write_fence"] = {
                "passed": host_blocked and ws_ok,
                "detail": f"{host_msg}; {ws_msg}",
            }

        print(json.dumps(out))
        """
    }
  #endif
}
