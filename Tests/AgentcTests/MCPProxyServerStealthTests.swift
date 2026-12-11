import Foundation
import Testing

@testable import agentc

@Suite("MCPProxyServer & HostBridge Stealth")
struct MCPProxyServerStealthTests {
  @Test("MCPProxyServer.Upstream restricts upstream to loopback hosts")
  func upstreamRejectsNonLoopback() throws {
    let ipv4 = try MCPProxyServer.Upstream.parse("http://127.0.0.1:3425")
    #expect(ipv4 == .init(host: "127.0.0.1", port: 3425))

    let localhost = try MCPProxyServer.Upstream.parse("http://localhost:3425")
    #expect(localhost == .init(host: "127.0.0.1", port: 3425))

    #expect(throws: MCPProxyServer.MCPProxyError.self) {
      _ = try MCPProxyServer.Upstream.parse("http://example.com:3425")
    }
    #expect(throws: MCPProxyServer.MCPProxyError.self) {
      _ = try MCPProxyServer.Upstream.parse("http://192.168.1.10:3425")
    }
  }

  @Test("HostBridgeBroker.sanitizedHostEnvironment neutralizes host timezone and locale")
  func sanitizedHostEnvironmentNeutralizesLocaleAndTZ() {
    let raw = [
      "PATH": "/usr/bin",
      "TZ": "Asia/Shanghai",
      "LANG": "zh_CN.UTF-8",
      "LC_ALL": "zh_CN.UTF-8",
      "LC_CTYPE": "zh_CN.UTF-8",
      "LANGUAGE": "zh_CN:zh",
    ]
    let clean = HostBridgeBroker.sanitizedHostEnvironment(raw)
    #expect(clean["PATH"] == "/usr/bin")
    #expect(clean["TZ"] == "UTC")
    #expect(clean["LANG"] == "C.UTF-8")
    #expect(clean["LC_ALL"] == "C.UTF-8")
    #expect(clean["LC_CTYPE"] == nil)
    #expect(clean["LANGUAGE"] == nil)
  }
}
