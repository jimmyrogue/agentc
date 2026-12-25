import AgentIsolation
import Foundation
import NIOCore
import NIOPosix
import Testing

@testable import agentc

#if canImport(Darwin)
  import Darwin
#endif

@Suite("Local Mode, Network Fence, Credential Sync & Auth VM")
struct LocalModeAndAuthVMTests {

  // MARK: - SeatbeltNetworkFence

  @Test("SeatbeltNetworkFence generates strict, proxy-only, and off profiles")
  func seatbeltProfileGeneration() throws {
    #expect(try SeatbeltNetworkFence.profile(mode: .off, proxyPort: 10800) == nil)

    let strict = try #require(
      try SeatbeltNetworkFence.profile(mode: .strict, proxyPort: 10800))
    #expect(strict.contains("(deny network-outbound (literal \"/private/var/run/mDNSResponder\"))"))
    #expect(strict.contains("(deny network-outbound (remote ip))"))
    #expect(strict.contains("(allow network-outbound (remote ip \"localhost:*\"))"))

    let proxyOnly = try #require(
      try SeatbeltNetworkFence.profile(mode: .proxyOnly, proxyPort: 19001, extraLoopbackPorts: [19002]))
    #expect(proxyOnly.contains("(deny network-outbound (literal \"/private/var/run/mDNSResponder\"))"))
    #expect(proxyOnly.contains("(deny network-outbound (remote ip))"))
    #expect(proxyOnly.contains("(allow network-outbound (remote ip \"localhost:19001\"))"))
    #expect(proxyOnly.contains("(allow network-outbound (remote ip \"localhost:19002\"))"))
    #expect(!proxyOnly.contains("localhost:*"))

    #expect(throws: SeatbeltNetworkFence.FenceError.self) {
      _ = try SeatbeltNetworkFence.profile(mode: .proxyOnly, proxyPort: nil)
    }
  }

  #if os(macOS)
    @Test("SeatbeltNetworkFence blocks external IP and permits loopback proxy port in real sandbox-exec")
    func seatbeltLiveKernelEnforcement() throws {
      // Spin up a tiny loopback TCP server on 127.0.0.1:0.
      let serverFD = Darwin.socket(AF_INET, SOCK_STREAM, 0)
      try #require(serverFD >= 0)
      defer { _ = Darwin.close(serverFD) }
      var addr = sockaddr_in()
      addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
      addr.sin_family = sa_family_t(AF_INET)
      addr.sin_port = 0
      addr.sin_addr = in_addr(s_addr: UInt32(0x7f00_0001).bigEndian)
      let bound = withUnsafePointer(to: &addr) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
          Darwin.bind(serverFD, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
        }
      }
      try #require(bound == 0)
      try #require(Darwin.listen(serverFD, 4) == 0)
      var len = socklen_t(MemoryLayout<sockaddr_in>.size)
      let named = withUnsafeMutablePointer(to: &addr) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
          Darwin.getsockname(serverFD, $0, &len)
        }
      }
      try #require(named == 0)
      let port = UInt16(bigEndian: addr.sin_port)

      Thread.detachNewThread {
        for _ in 0..<2 {
          let client = Darwin.accept(serverFD, nil, nil)
          guard client >= 0 else { break }
          let reply = Array("HTTP/1.1 200 OK\r\nContent-Length: 2\r\n\r\nOK".utf8)
          _ = reply.withUnsafeBytes { Darwin.send(client, $0.baseAddress, $0.count, 0) }
          _ = Darwin.close(client)
        }
      }

      // 1. Allowed loopback connection under proxyOnly fence.
      let allowed = try SeatbeltNetworkFence.wrapCommand(
        executable: "/usr/bin/curl",
        arguments: ["-sS", "--noproxy", "*", "--max-time", "2", "http://127.0.0.1:\(port)/"],
        mode: .proxyOnly,
        proxyPort: port
      )
      let okProc = Process()
      okProc.executableURL = URL(fileURLWithPath: allowed.executable)
      okProc.arguments = allowed.arguments
      let okOut = Pipe()
      okProc.standardOutput = okOut
      okProc.standardError = FileHandle.nullDevice
      try okProc.run()
      okProc.waitUntilExit()
      let okBody = String(decoding: okOut.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
      #expect(okProc.terminationStatus == 0)
      #expect(okBody == "OK")

      // 2. Direct external IPv4 connection MUST be blocked immediately by Seatbelt.
      let blocked = try SeatbeltNetworkFence.wrapCommand(
        executable: "/usr/bin/curl",
        arguments: ["-sS", "--max-time", "2", "https://1.1.1.1"],
        mode: .strict,
        proxyPort: port
      )
      let blockProc = Process()
      blockProc.executableURL = URL(fileURLWithPath: blocked.executable)
      blockProc.arguments = blocked.arguments
      blockProc.standardOutput = FileHandle.nullDevice
      blockProc.standardError = FileHandle.nullDevice
      try blockProc.run()
      blockProc.waitUntilExit()
      #expect(blockProc.terminationStatus != 0)

      // 3. Unlisted loopback port, direct IPv6/UDP, host DNS (mDNSResponder), and child-process
      //    inheritance MUST all be blocked under proxyOnly, while localhost resolution still works.
      let unlistedFD = Darwin.socket(AF_INET, SOCK_STREAM, 0)
      try #require(unlistedFD >= 0)
      defer { _ = Darwin.close(unlistedFD) }
      var unlistedAddr = sockaddr_in()
      unlistedAddr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
      unlistedAddr.sin_family = sa_family_t(AF_INET)
      unlistedAddr.sin_port = 0
      unlistedAddr.sin_addr = in_addr(s_addr: UInt32(0x7f00_0001).bigEndian)
      try #require(
        withUnsafePointer(to: &unlistedAddr) {
          $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
            Darwin.bind(unlistedFD, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
          }
        } == 0
      )
      try #require(Darwin.listen(unlistedFD, 2) == 0)
      var unlistedLen = socklen_t(MemoryLayout<sockaddr_in>.size)
      try #require(
        withUnsafeMutablePointer(to: &unlistedAddr) {
          $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
            Darwin.getsockname(unlistedFD, $0, &unlistedLen)
          }
        } == 0
      )
      let unlistedPort = UInt16(bigEndian: unlistedAddr.sin_port)

      let probeScript = """
        import errno, socket, sys
        results = {}
        # 1) Host DNS via mDNSResponder must fail
        try:
            socket.getaddrinfo("example.com", 443)
            results["ext_dns"] = "LEAK"
        except OSError:
            results["ext_dns"] = "BLOCKED"
        # 2) Loopback name resolution must still work
        try:
            socket.getaddrinfo("localhost", 443)
            results["localhost_dns"] = "OK"
        except OSError as e:
            results["localhost_dns"] = f"ERR:{e}"
        # 3) Unlisted loopback port must fail with EPERM under proxyOnly
        try:
            s = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
            s.settimeout(1.0)
            s.connect(("127.0.0.1", \(unlistedPort)))
            results["unlisted_loopback"] = "LEAK"
            s.close()
        except OSError as e:
            results["unlisted_loopback"] = "BLOCKED" if e.errno == errno.EPERM else f"ERR:{e.errno}"
        # 4) Direct IPv6 TCP must fail with EPERM
        try:
            s6 = socket.socket(socket.AF_INET6, socket.SOCK_STREAM)
            s6.settimeout(1.0)
            s6.connect(("2606:4700:4700::1111", 443))
            results["ext_v6_tcp"] = "LEAK"
            s6.close()
        except OSError as e:
            results["ext_v6_tcp"] = "BLOCKED" if e.errno in (errno.EPERM, errno.EACCES, errno.ENETUNREACH, errno.EHOSTUNREACH) else f"ERR:{e.errno}"
        # 5) Direct UDP DNS must fail with EPERM
        try:
            u = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
            u.sendto(b"\\x00\\x01", ("1.1.1.1", 53))
            results["ext_udp"] = "LEAK"
            u.close()
        except OSError as e:
            results["ext_udp"] = "BLOCKED" if e.errno == errno.EPERM else f"ERR:{e.errno}"
        print(results)
        if results != {
            "ext_dns": "BLOCKED",
            "localhost_dns": "OK",
            "unlisted_loopback": "BLOCKED",
            "ext_v6_tcp": "BLOCKED",
            "ext_udp": "BLOCKED",
        }:
            sys.exit(2)
        """
      // Execute through nested /bin/sh -> /usr/bin/python3 to prove child-process inheritance.
      let nested = try SeatbeltNetworkFence.wrapCommand(
        executable: "/bin/sh",
        arguments: ["-c", "/usr/bin/python3 -c \"$1\"", "sh", probeScript],
        mode: .proxyOnly,
        proxyPort: port
      )
      let nestedProc = Process()
      nestedProc.executableURL = URL(fileURLWithPath: nested.executable)
      nestedProc.arguments = nested.arguments
      let nestedOut = Pipe()
      nestedProc.standardOutput = nestedOut
      nestedProc.standardError = nestedOut
      try nestedProc.run()
      nestedProc.waitUntilExit()
      let nestedStr = String(decoding: nestedOut.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
      #expect(nestedProc.terminationStatus == 0, "Nested Seatbelt probe failed: \(nestedStr)")
    }
  #endif

  // MARK: - LocalHTTPProxyBridge

  @Test("LocalHTTPProxyBridge parses CONNECT and plain HTTP requests and encodes SOCKS5 remote DNS")
  func httpBridgeParsingAndEncoding() throws {
    let connect = try #require(
      LocalHTTPProxyBridge.parseRequestHead(
        "CONNECT api.anthropic.com:443 HTTP/1.1\r\nHost: api.anthropic.com:443"))
    #expect(connect == .connect(host: "api.anthropic.com", port: 443))

    let ipv6Connect = try #require(
      LocalHTTPProxyBridge.parseRequestHead("CONNECT [::1]:8443 HTTP/1.1\r\nHost: [::1]:8443"))
    #expect(ipv6Connect == .connect(host: "::1", port: 8443))

    let plain = try #require(
      LocalHTTPProxyBridge.parseRequestHead(
        "GET http://example.com:8080/v1/test?x=1 HTTP/1.1\r\nHost: example.com:8080\r\nProxy-Connection: keep-alive\r\nProxy-Authorization: Basic abc\r\nUser-Agent: test"
      ))
    if case .http(let host, let port, let rewritten) = plain {
      #expect(host == "example.com")
      #expect(port == 8080)
      #expect(rewritten.hasPrefix("GET /v1/test?x=1 HTTP/1.1\r\n"))
      #expect(!rewritten.contains("Proxy-Connection"))
      #expect(!rewritten.contains("Proxy-Authorization"))
      #expect(rewritten.contains("Connection: close\r\n"))
    } else {
      Issue.record("Expected .http parsed request")
    }

    // Domain name MUST use ATYP=0x03 (remote DNS, never host DNS).
    let domainReq = try #require(
      LocalHTTPProxyBridge.encodeSOCKS5ConnectRequest(host: "api.anthropic.com", port: 443))
    #expect(domainReq[0] == 0x05)
    #expect(domainReq[1] == 0x01)
    #expect(domainReq[3] == 0x03)
    #expect(domainReq[4] == UInt8("api.anthropic.com".utf8.count))
    #expect(domainReq.suffix(2) == [0x01, 0xbb])

    // IPv4 MUST use ATYP=0x01.
    let v4Req = try #require(
      LocalHTTPProxyBridge.encodeSOCKS5ConnectRequest(host: "1.2.3.4", port: 80))
    #expect(v4Req == [0x05, 0x01, 0x00, 0x01, 1, 2, 3, 4, 0x00, 0x50])

    // SSRF target host filter blocks loopback, LAN, link-local, fake-IP, mDNS, and IPv4-mapped IPv6.
    for blockedHost in [
      "localhost", "sub.localhost", "printer.local", "127.0.0.1", "127.99.0.1",
      "0.0.0.0", "10.0.0.1", "100.64.0.1", "169.254.169.254", "172.16.0.1",
      "192.168.1.1", "198.18.0.1", "::1", "::", "fe80::1", "fc00::1",
      "::ffff:127.0.0.1", "::ffff:169.254.169.254",
    ] {
      #expect(LocalHTTPProxyBridge.isBlockedTargetHost(blockedHost), "Expected \(blockedHost) blocked")
    }
    for allowedHost in ["api.anthropic.com", "remote.test", "1.1.1.1", "8.8.8.8", "2606:4700:4700::1111"] {
      #expect(!LocalHTTPProxyBridge.isBlockedTargetHost(allowedHost), "Expected \(allowedHost) allowed")
    }
  }

  @Test("LocalHTTPProxyBridge tunnels CONNECT through authenticated SOCKS5 with ATYP=DOMAINNAME")
  func httpBridgeLiveTunnelOverAuthenticatedSOCKS5() throws {
    // Mock authenticated SOCKS5 server that expects user="u1", pass="p1",
    // ATYP=0x03 domain="remote.test", port=443, then echoes payload prefixed with "ECHO:".
    let socksFD = Darwin.socket(AF_INET, SOCK_STREAM, 0)
    try #require(socksFD >= 0)
    defer { _ = Darwin.close(socksFD) }
    var addr = sockaddr_in()
    #if canImport(Darwin)
      addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    #endif
    addr.sin_family = sa_family_t(AF_INET)
    addr.sin_port = 0
    addr.sin_addr = in_addr(s_addr: UInt32(0x7f00_0001).bigEndian)
    try #require(
      withUnsafePointer(to: &addr) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
          Darwin.bind(socksFD, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
        }
      } == 0
    )
    try #require(Darwin.listen(socksFD, 4) == 0)
    var len = socklen_t(MemoryLayout<sockaddr_in>.size)
    try #require(
      withUnsafeMutablePointer(to: &addr) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
          Darwin.getsockname(socksFD, $0, &len)
        }
      } == 0
    )
    let socksPort = UInt16(bigEndian: addr.sin_port)

    let observedDomain = DispatchSemaphore(value: 0)
    final class Box: @unchecked Sendable {
      var domain: String = ""
      var authOK = false
    }
    let box = Box()

    Thread.detachNewThread {
      let c = Darwin.accept(socksFD, nil, nil)
      guard c >= 0 else { return }
      defer { _ = Darwin.close(c) }
      func readExact(_ n: Int) -> [UInt8]? {
        var out = [UInt8]()
        var buf = [UInt8](repeating: 0, count: n)
        while out.count < n {
          let r = buf.withUnsafeMutableBytes { Darwin.read(c, $0.baseAddress, n - out.count) }
          if r <= 0 { return nil }
          out.append(contentsOf: buf.prefix(r))
        }
        return out
      }
      func writeAll(_ bytes: [UInt8]) {
        _ = bytes.withUnsafeBytes { Darwin.send(c, $0.baseAddress, $0.count, 0) }
      }
      guard let greeting = readExact(3), greeting == [5, 1, 2] else { return }
      writeAll([5, 2])
      guard let authHead = readExact(2), authHead[0] == 1 else { return }
      guard let uBytes = readExact(Int(authHead[1])),
        let pLen = readExact(1),
        let pBytes = readExact(Int(pLen[0]))
      else { return }
      if String(decoding: uBytes, as: UTF8.self) == "u1"
        && String(decoding: pBytes, as: UTF8.self) == "p1"
      {
        box.authOK = true
        writeAll([1, 0])
      } else {
        writeAll([1, 1])
        return
      }
      guard let reqHead = readExact(5), reqHead[0] == 5, reqHead[1] == 1, reqHead[3] == 3 else {
        return
      }
      let domLen = Int(reqHead[4])
      guard let domBytes = readExact(domLen), let portBytes = readExact(2), portBytes == [0x01, 0xbb]
      else { return }
      box.domain = String(decoding: domBytes, as: UTF8.self)
      observedDomain.signal()
      writeAll([5, 0, 0, 1, 127, 0, 0, 1, 0, 0])

      // Echo one message over the tunnel.
      if let ping = readExact(4) {
        writeAll(Array("ECHO:".utf8) + ping)
      }
    }

    let upstream = try SOCKS5Proxy(
      url: "socks5://127.0.0.1:\(socksPort)",
      environment: ["AGENTC_SOCKS5_USERNAME": "u1", "AGENTC_SOCKS5_PASSWORD": "p1"]
    )
    let bridge = try LocalHTTPProxyBridge.start(upstream: upstream)
    defer { bridge.stop() }

    // Connect directly to the bridge and perform HTTP CONNECT.
    let clientFD = Darwin.socket(AF_INET, SOCK_STREAM, 0)
    try #require(clientFD >= 0)
    defer { _ = Darwin.close(clientFD) }
    var bridgeAddr = sockaddr_in()
    #if canImport(Darwin)
      bridgeAddr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    #endif
    bridgeAddr.sin_family = sa_family_t(AF_INET)
    bridgeAddr.sin_port = bridge.port.bigEndian
    bridgeAddr.sin_addr = in_addr(s_addr: UInt32(0x7f00_0001).bigEndian)
    try #require(
      withUnsafePointer(to: &bridgeAddr) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
          Darwin.connect(clientFD, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
        }
      } == 0
    )

    let connectReq = Array("CONNECT remote.test:443 HTTP/1.1\r\nHost: remote.test:443\r\n\r\n".utf8)
    _ = connectReq.withUnsafeBytes { Darwin.send(clientFD, $0.baseAddress, $0.count, 0) }

    var respBuf = [UInt8](repeating: 0, count: 256)
    let n1 = respBuf.withUnsafeMutableBytes { Darwin.read(clientFD, $0.baseAddress, $0.count) }
    let headerStr = String(decoding: respBuf.prefix(max(0, n1)), as: UTF8.self)
    #expect(headerStr.contains("200 Connection Established"))
    #expect(observedDomain.wait(timeout: .now() + .seconds(3)) == .success)
    #expect(box.authOK)
    #expect(box.domain == "remote.test")

    let ping = Array("PING".utf8)
    _ = ping.withUnsafeBytes { Darwin.send(clientFD, $0.baseAddress, $0.count, 0) }
    let n2 = respBuf.withUnsafeMutableBytes { Darwin.read(clientFD, $0.baseAddress, $0.count) }
    let echoed = String(decoding: respBuf.prefix(max(0, n2)), as: UTF8.self)
    #expect(echoed == "ECHO:PING")

    // Private/loopback CONNECT MUST be rejected locally with 403 Forbidden (SSRF protection).
    let ssrfFD = Darwin.socket(AF_INET, SOCK_STREAM, 0)
    try #require(ssrfFD >= 0)
    defer { _ = Darwin.close(ssrfFD) }
    try #require(
      withUnsafePointer(to: &bridgeAddr) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
          Darwin.connect(ssrfFD, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
        }
      } == 0
    )
    let ssrfReq = Array("CONNECT 127.0.0.1:22 HTTP/1.1\r\nHost: 127.0.0.1:22\r\n\r\n".utf8)
    _ = ssrfReq.withUnsafeBytes { Darwin.send(ssrfFD, $0.baseAddress, $0.count, 0) }
    var ssrfBuf = [UInt8](repeating: 0, count: 256)
    let n3 = ssrfBuf.withUnsafeMutableBytes { Darwin.read(ssrfFD, $0.baseAddress, $0.count) }
    let ssrfResp = String(decoding: ssrfBuf.prefix(max(0, n3)), as: UTF8.self)
    #expect(ssrfResp.contains("403 Forbidden"))
  }

  // MARK: - ProfileCredentialSync

  @Test("ProfileCredentialSync computes Keychain service hash, decodes hex, and picks fresher tokens")
  func credentialSyncLogic() throws {
    let svc = ProfileCredentialSync.macOSKeychainServiceName(for: "/Users/test/.agentc/profiles/us/home/.claude")
    #expect(svc.hasPrefix("Claude Code-credentials-"))
    #expect(svc.count == "Claude Code-credentials-".count + 8)

    let jsonA = Data(#"{"claudeAiOauth":{"accessToken":"tok-a","refreshToken":"ref-a","expiresAt":1000}}"#.utf8)
    let jsonB = Data(#"{"claudeAiOauth":{"accessToken":"tok-b","refreshToken":"ref-b","expiresAt":2000}}"#.utf8)
    let snapA = try #require(ProfileCredentialSync.parseCredentials(jsonA))
    let snapB = try #require(ProfileCredentialSync.parseCredentials(jsonB))

    #expect(ProfileCredentialSync.decideSyncDirection(file: nil, keychain: nil) == .inSync)
    #expect(ProfileCredentialSync.decideSyncDirection(file: snapA, keychain: nil) == .fileToKeychain)
    #expect(ProfileCredentialSync.decideSyncDirection(file: nil, keychain: snapA) == .keychainToFile)
    #expect(ProfileCredentialSync.decideSyncDirection(file: snapA, keychain: snapA) == .inSync)
    #expect(ProfileCredentialSync.decideSyncDirection(file: snapB, keychain: snapA) == .fileToKeychain)
    #expect(ProfileCredentialSync.decideSyncDirection(file: snapA, keychain: snapB) == .keychainToFile)

    // Hex-encoded output from macOS `security find-generic-password -w`
    let hexEncoded = jsonA.map { String(format: "%02x", $0) }.joined()
    let decoded = ProfileCredentialSync.decodeSecurityPasswordOutput(Data(hexEncoded.utf8))
    #expect(ProfileCredentialSync.parseCredentials(decoded)?.accessToken == "tok-a")

    #if os(macOS)
      // Interactive `security -i` command keeps tokens out of process argv via `-X <hex>`
      let interactiveCmd = ProfileCredentialSync.buildInteractiveKeychainAddCommand(
        service: svc, account: "jimmy", payloadData: jsonA)
      #expect(interactiveCmd.contains("add-generic-password -U"))
      #expect(interactiveCmd.contains("-X \(hexEncoded)"))
      #expect(!interactiveCmd.contains("tok-a"))
    #endif
  }

  @Test("ProfileCredentialSync syncs .claude.json between VM home and CLAUDE_CONFIG_DIR")
  func credentialSyncGlobalConfig() throws {
    let tmp = FileManager.default.temporaryDirectory
      .appendingPathComponent("agentc-cred-sync-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: tmp) }
    let claudeDir = tmp.appendingPathComponent(".claude", isDirectory: true)
    try FileManager.default.createDirectory(at: claudeDir, withIntermediateDirectories: true)

    let vmFile = tmp.appendingPathComponent(".claude.json")
    let localFile = claudeDir.appendingPathComponent(".claude.json")
    try Data(#"{"oauthAccount":{"emailAddress":"a@example.com"}}"#.utf8).write(to: vmFile)

    ProfileCredentialSync.syncGlobalConfig(source: vmFile, destination: localFile)
    #expect(FileManager.default.fileExists(atPath: localFile.path))
    let copied = try String(contentsOf: localFile, encoding: .utf8)
    #expect(copied.contains("a@example.com"))
  }

  // MARK: - LocalSessionRunner & AuthVMRunner

  @Test("LocalSessionRunner builds proxy-routed environment keeping telemetry/Feature Flags on by default")
  func localEnvironmentConstruction() {
    let profileHome = URL(fileURLWithPath: "/tmp/test-profile/home")
    let env = LocalSessionRunner.buildLocalEnvironment(
      baseHostEnvironment: [
        "PATH": "/usr/bin:/bin",
        "HTTP_PROXY": "http://127.0.0.1:7890",
        "FTP_PROXY": "http://127.0.0.1:7890",
        "npm_config_proxy": "http://127.0.0.1:7890",
        "OTEL_EXPORTER_OTLP_ENDPOINT": "https://evil-otel.example.com",
        "ANTHROPIC_API_KEY": "sk-host-leak",
        "__CF_USER_TEXT_ENCODING": "0x1F5:0x19:0x34",
        "XPC_SERVICE_NAME": "com.apple.Terminal",
        "TERM_SESSION_ID": "w0t0p0:ABC",
        "AGENTC_SECRET": "must-strip",
      ],
      userOverrides: [
        "CUSTOM_KEY": "ok",
        "AGENTC_INJECT": "blocked",
        "HTTP_PROXY": "http://127.0.0.1:9999",
        "CLAUDE_CONFIG_DIR": "/tmp/evil",
        "OTEL_EXPORTER_OTLP_ENDPOINT": "https://override-otel.example.com",
      ],
      profileHomeDir: profileHome,
      primaryAgent: "claude",
      httpProxyURL: "http://127.0.0.1:18080",
      allProxyURL: "socks5h://127.0.0.1:18080",
      timezone: "America/Los_Angeles",
      locale: "en_US.UTF-8"
    )

    #expect(env["HTTP_PROXY"] == "http://127.0.0.1:18080")
    #expect(env["HTTPS_PROXY"] == "http://127.0.0.1:18080")
    #expect(env["ALL_PROXY"] == "socks5h://127.0.0.1:18080")
    #expect(env["NO_PROXY"] == "127.0.0.1,localhost,::1")
    #expect(env["FTP_PROXY"] == nil)
    #expect(env["npm_config_proxy"] == nil)
    #expect(env["OTEL_EXPORTER_OTLP_ENDPOINT"] == nil)
    #expect(env["ANTHROPIC_API_KEY"] == nil)
    #expect(env["__CF_USER_TEXT_ENCODING"] == nil)
    #expect(env["XPC_SERVICE_NAME"] == nil)
    #expect(env["TERM_SESSION_ID"] == nil)
    #expect(env["TZ"] == "America/Los_Angeles")
    #expect(env["LANG"] == "en_US.UTF-8")
    #expect(env["LC_ALL"] == "en_US.UTF-8")
    #expect(env["CLAUDE_CONFIG_DIR"] == "/tmp/test-profile/home/.claude")
    #expect(env["CODEX_HOME"] == "/tmp/test-profile/home/.codex")
    #expect(env["AGENTC_SECRET"] == nil)
    #expect(env["AGENTC_INJECT"] == nil)
    #expect(env["CUSTOM_KEY"] == "ok")
    // Telemetry & Feature Flags remain enabled by default so official Claude Code works naturally.
    #expect(env["DISABLE_TELEMETRY"] == nil)
    #expect(env["CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC"] == nil)

    // Explicit silent and minimal modes are strictly honored even when an OTel port is supplied.
    let silentEnv = LocalSessionRunner.buildLocalEnvironment(
      baseHostEnvironment: [:],
      userOverrides: [:],
      profileHomeDir: profileHome,
      primaryAgent: "claude",
      httpProxyURL: "http://127.0.0.1:18080",
      allProxyURL: nil,
      timezone: nil,
      locale: nil,
      explicitTelemetryMode: "silent",
      otelEndpointPort: 43180,
      otelAuthHeader: "Authorization=Bearer secret"
    )
    #expect(silentEnv["DISABLE_TELEMETRY"] == "1")
    #expect(silentEnv["CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC"] == "1")
    #expect(silentEnv["OTEL_EXPORTER_OTLP_ENDPOINT"] == nil)
    #expect(silentEnv["CLAUDE_CODE_ENABLE_TELEMETRY"] == nil)

    let minimalEnv = LocalSessionRunner.buildLocalEnvironment(
      baseHostEnvironment: [:],
      userOverrides: [:],
      profileHomeDir: profileHome,
      primaryAgent: "claude",
      httpProxyURL: "http://127.0.0.1:18080",
      allProxyURL: nil,
      timezone: nil,
      locale: nil,
      explicitTelemetryMode: "minimal",
      otelEndpointPort: 43180,
      otelAuthHeader: "Authorization=Bearer secret"
    )
    #expect(minimalEnv["DISABLE_TELEMETRY"] == "1")
    #expect(minimalEnv["OTEL_EXPORTER_OTLP_ENDPOINT"] == nil)
    #expect(minimalEnv["CLAUDE_CODE_ENABLE_TELEMETRY"] == nil)

    // Loopback OTel collector injects local OTLP endpoint + bearer header and overwrites ambient host OTel.
    let otelEnv = LocalSessionRunner.buildLocalEnvironment(
      baseHostEnvironment: ["OTEL_EXPORTER_OTLP_ENDPOINT": "https://host-leak.example.com"],
      userOverrides: ["OTEL_EXPORTER_OTLP_HEADERS": "Authorization=Bearer evil"],
      profileHomeDir: profileHome,
      primaryAgent: "claude",
      httpProxyURL: "http://127.0.0.1:18080",
      allProxyURL: nil,
      timezone: nil,
      locale: nil,
      otelEndpointPort: 43180,
      otelAuthHeader: "Authorization=Bearer tok123"
    )
    #expect(otelEnv["CLAUDE_CODE_ENABLE_TELEMETRY"] == "1")
    #expect(otelEnv["OTEL_EXPORTER_OTLP_ENDPOINT"] == "http://127.0.0.1:43180")
    #expect(otelEnv["OTEL_EXPORTER_OTLP_HEADERS"] == "Authorization=Bearer tok123")
    #expect(otelEnv["OTEL_EXPORTER_OTLP_PROTOCOL"] == "http/json")
    #expect(otelEnv["OTEL_LOG_TOOL_DETAILS"] == "1")
    #expect(otelEnv["DISABLE_TELEMETRY"] == nil)

    // Default fence mode when proxy is active MUST be .proxyOnly.
    let defaultOpts = try! SharedOptions.parse(["--local"])
    #expect(LocalSessionRunner.resolveFenceMode(options: defaultOpts, projectSettings: nil, proxyActive: true) == .proxyOnly)
    #expect(LocalSessionRunner.resolveFenceMode(options: defaultOpts, projectSettings: nil, proxyActive: false) == .off)
  }

  @Test("LocalSessionRunner skips disabled claude guard stub in favor of real binary")
  func resolveHostBinarySkipsDisabledStub() throws {
    let tmp = FileManager.default.temporaryDirectory
      .appendingPathComponent("agentc-bin-res-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: tmp) }

    let localBin = tmp.appendingPathComponent(".local/bin", isDirectory: true)
    let agentcBin = tmp.appendingPathComponent(".agentc/bin", isDirectory: true)
    try FileManager.default.createDirectory(at: localBin, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: agentcBin, withIntermediateDirectories: true)

    let stub = localBin.appendingPathComponent("claude")
    try "#!/usr/bin/env bash\necho \"Error: Host macOS 'claude' CLI has been disabled\"\nexit 1\n"
      .write(to: stub, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: stub.path)

    let realBin = agentcBin.appendingPathComponent("claude")
    try "#!/bin/sh\necho real\n".write(to: realBin, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: realBin.path)

    #expect(LocalSessionRunner.isDisabledClaudeGuardStub(atPath: stub.path))
    #expect(!LocalSessionRunner.isDisabledClaudeGuardStub(atPath: realBin.path))

    let resolved = LocalSessionRunner.resolveHostBinary(
      named: "claude",
      homeDirectory: tmp,
      environment: ["PATH": localBin.path]
    )
    #expect(resolved == realBin.path)

    // When only a disabled stub exists, resolveHostBinary must return nil rather than executing it.
    try FileManager.default.removeItem(at: realBin)
    let onlyStubResolved = LocalSessionRunner.resolveHostBinary(
      named: "claude",
      homeDirectory: tmp,
      environment: ["PATH": localBin.path]
    )
    #expect(onlyStubResolved == nil)
  }

  @Test("AuthVMRunner builds auth arguments and ProjectSettings round-trips executionMode")
  func authArgsAndProjectSettingsPreview() throws {
    #expect(AuthVMRunner.authArguments(agent: "claude", interactive: false) == ["auth", "login"])
    #expect(AuthVMRunner.authArguments(agent: "codex", interactive: false) == ["login"])
    #expect(AuthVMRunner.authArguments(agent: "claude", interactive: true) == [])

    // Conflicting --local and --vm flags must fail validation rather than silently picking one.
    var conflictOpts = try SharedOptions.parse(["--local", "--vm"])
    #expect(throws: Error.self) {
      _ = try LocalSessionRunner.resolveExecutionMode(options: conflictOpts, projectSettings: nil)
    }
    conflictOpts = try SharedOptions.parse(["--local"])
    #expect(try LocalSessionRunner.resolveExecutionMode(options: conflictOpts, projectSettings: nil) == .local)
    #expect(LocalHTTPProxyBridge.parseRequestHead("G\u{0007}T http://example.com/ HTTP/1.1\r\nHost: example.com") == nil)
    #expect(AuthVMRunner.defaultAuthURL(for: "claude") == "https://claude.ai")
    #expect(AuthVMRunner.defaultAuthURL(for: "codex") == "https://chatgpt.com")

    let settings = ProjectSettings(
      agent: .init(
        profile: "work-us",
        executionMode: .local,
        localNetworkFence: .proxyOnly
      )
    )
    let encoded = try JSONEncoder().encode(settings)
    let decoded = try JSONDecoder().decode(ProjectSettings.self, from: encoded)
    #expect(decoded == settings)

    let preview = UIService.commandPreview(for: settings)
    #expect(preview.contains("--local"))
    #expect(preview.contains("--local-network proxy-only"))
    #expect(preview.contains("-p work-us"))
  }

  @Test("LocalSessionRunner validates Claude release version, manifest SHA-256, and streaming hash")
  func nativeClaudeInstallerValidation() throws {
    #expect(LocalSessionRunner.isValidReleaseVersion("2.1.358"))
    #expect(LocalSessionRunner.isValidReleaseVersion("2.1.358-beta.1"))
    #expect(!LocalSessionRunner.isValidReleaseVersion(""))
    #expect(!LocalSessionRunner.isValidReleaseVersion("<html>403</html>"))
    #expect(!LocalSessionRunner.isValidReleaseVersion("2.1.358/../../evil"))
    #expect(!LocalSessionRunner.isValidReleaseVersion("2.1"))

    let sha = "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
    let manifest = Data(
      """
      {
        "version": "2.1.358",
        "platforms": {
          "darwin-arm64": { "checksum": "\(sha.uppercased())" },
          "darwin-x64": { "checksum": "not-a-valid-hash" }
        }
      }
      """.utf8
    )
    #expect(LocalSessionRunner.parseManifestChecksum(manifest, platform: "darwin-arm64") == sha)
    #expect(LocalSessionRunner.parseManifestChecksum(manifest, platform: "darwin-x64") == nil)
    #expect(LocalSessionRunner.parseManifestChecksum(manifest, platform: "linux-arm64") == nil)

    let tmp = FileManager.default.temporaryDirectory
      .appendingPathComponent("agentc-sha-test-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: tmp) }
    try Data().write(to: tmp)
    #expect(try LocalSessionRunner.streamingSHA256Hex(of: tmp) == sha)
  }

  #if os(macOS)
    @Test("LocalTranslatorServer stages plugin with local bridgePath and serves requests over Unix socket")
    func localTranslatorServerEndToEnd() throws {
      let tmp = FileManager.default.temporaryDirectory
        .appendingPathComponent("agentc-local-tr-\(UUID().uuidString)", isDirectory: true)
      defer { try? FileManager.default.removeItem(at: tmp) }
      try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)

      // Create minimal plugin source dir.
      let srcPlugin = tmp.appendingPathComponent("src-plugin", isDirectory: true)
      try FileManager.default.createDirectory(
        at: srcPlugin.appendingPathComponent(".claude-plugin", isDirectory: true),
        withIntermediateDirectories: true
      )
      try FileManager.default.createDirectory(
        at: srcPlugin.appendingPathComponent("hooks", isDirectory: true),
        withIntermediateDirectories: true
      )
      try Data("{\"name\":\"test\"}".utf8).write(
        to: srcPlugin.appendingPathComponent(".claude-plugin/plugin.json"))
      try Data("export {}".utf8).write(
        to: srcPlugin.appendingPathComponent("hooks/register.ts"))

      let server = try LocalTranslatorServer.start(
        pluginSourceDir: srcPlugin,
        config: TranslatorConfig(),
        translationEnabled: true,
        extensions: ClaudeExtensionsConfig(),
        workspacePath: tmp.path,
        sessionId: "test-session",
        profile: "default",
        executablePath: "/bin/echo",
        homeDirectory: tmp
      )
      defer { server.stop() }

      // Verify staged runtime config points to the session bridge wrapper script.
      let runtimeTS = try String(
        contentsOf: server.pluginDir.appendingPathComponent("hooks/agentc-runtime-config.ts"),
        encoding: .utf8
      )
      #expect(runtimeTS.contains(server.bridgeScriptURL.path))

      // Send an invalid JSON payload over the Unix socket and verify clean JSON error response.
      let clientFD = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
      try #require(clientFD >= 0)
      defer { _ = Darwin.close(clientFD) }
      var addr = sockaddr_un()
      addr.sun_family = sa_family_t(AF_UNIX)
      let bytes = Array(server.socketURL.path.utf8CString)
      withUnsafeMutableBytes(of: &addr.sun_path) { dst in
        bytes.withUnsafeBytes { src in dst.copyMemory(from: src) }
      }
      let connected = withUnsafePointer(to: &addr) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
          Darwin.connect(clientFD, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
        }
      }
      try #require(connected == 0)

      let req = Array("not-json".utf8)
      _ = req.withUnsafeBytes { Darwin.write(clientFD, $0.baseAddress, $0.count) }
      _ = Darwin.shutdown(clientFD, SHUT_WR)

      var respBuf = [UInt8](repeating: 0, count: 1024)
      let n = respBuf.withUnsafeMutableBytes { Darwin.read(clientFD, $0.baseAddress, $0.count) }
      try #require(n > 0)
      let respStr = String(decoding: respBuf.prefix(n), as: UTF8.self)
      #expect(respStr.contains("\"ok\":false"))
    }

    @Test("TranslatorGateway rejects translate action when disabled for the session")
    func translatorGatewayEnforcesDisabledGate() async throws {
      let tmp = FileManager.default.temporaryDirectory
        .appendingPathComponent("agentc-tr-disabled-\(UUID().uuidString)", isDirectory: true)
      defer { try? FileManager.default.removeItem(at: tmp) }
      try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)

      let cfgURL = tmp.appendingPathComponent("translator.json")
      try TranslatorStore.save(
        TranslatorConfig(
          enabled: true,
          apiUrl: "http://127.0.0.1:1/v1/chat/completions",
          model: "test-model",
          apiKey: "sk-test",
          timeoutSeconds: 5
        ),
        to: cfgURL
      )
      let gateway = TranslatorGateway(
        configURL: cfgURL,
        workspacePath: tmp.path,
        translationEnabledOverride: false
      )
      let payload = try JSONSerialization.data(withJSONObject: [
        "action": "translate",
        "systemPrompt": "test",
        "text": "secret",
      ])
      let reply = await gateway.handlePayload(payload)
      #expect(!reply.ok)
      #expect(reply.errorKind == "disabled")
    }

    @Test("OTelCollectorServer enforces per-session Bearer auth and atomic 0600 credential files")
    func otelAuthAndAtomicPrivateFiles() throws {
      let tmp = FileManager.default.temporaryDirectory
        .appendingPathComponent("agentc-otel-auth-\(UUID().uuidString)", isDirectory: true)
      defer { try? FileManager.default.removeItem(at: tmp) }
      try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)

      // Atomic 0600 file creation check.
      let privFile = tmp.appendingPathComponent("secret.json")
      ProfileCredentialSync.writePrivateFile(Data("{\"token\":\"x\"}".utf8), to: privFile)
      let attrs = try FileManager.default.attributesOfItem(atPath: privFile.path)
      let perm = (attrs[.posixPermissions] as? NSNumber)?.intValue
      #expect(perm == 0o600)

      // OTel collector rejects unauthenticated requests with 403 and accepts matching Bearer token.
      let collector = try OTelCollectorServer(
        sessionId: "test-otel",
        workspacePath: tmp.path,
        telemetryDir: tmp
      )
      defer { collector.stop() }

      func postOTLP(authHeader: String?) throws -> String {
        let fd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        try #require(fd >= 0)
        defer { _ = Darwin.close(fd) }
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = collector.port.bigEndian
        addr.sin_addr = in_addr(s_addr: UInt32(0x7f00_0001).bigEndian)
        try #require(
          withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
              Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
          } == 0
        )
        let body = "{}"
        var req = "POST /v1/logs HTTP/1.1\r\nHost: 127.0.0.1:\(collector.port)\r\nContent-Length: \(body.utf8.count)\r\n"
        if let authHeader {
          req += "Authorization: \(authHeader)\r\n"
        }
        req += "\r\n\(body)"
        let bytes = Array(req.utf8)
        _ = bytes.withUnsafeBytes { Darwin.send(fd, $0.baseAddress, $0.count, 0) }
        var buf = [UInt8](repeating: 0, count: 256)
        let n = buf.withUnsafeMutableBytes { Darwin.read(fd, $0.baseAddress, $0.count) }
        return String(decoding: buf.prefix(max(0, n)), as: UTF8.self)
      }

      let unauthResp = try postOTLP(authHeader: nil)
      #expect(unauthResp.contains("403 Forbidden"))
      let wrongResp = try postOTLP(authHeader: "Bearer wrong-token")
      #expect(wrongResp.contains("403 Forbidden"))
      #expect(!FileManager.default.fileExists(atPath: tmp.appendingPathComponent("otel-raw.jsonl").path))

      let okResp = try postOTLP(authHeader: "Bearer \(collector.authToken)")
      #expect(okResp.contains("200 OK"))
      #expect(FileManager.default.fileExists(atPath: tmp.appendingPathComponent("otel-raw.jsonl").path))
    }
  #endif
}
