import AgentIsolation
import Foundation
import Testing

@Suite("MCPSanitizer Tests")
struct MCPSanitizerTests {
  @Test("Sanitizes host paths, JSON-escaped paths, home dir, and hostnames in responses")
  func sanitizesResponseText() {
    let sanitizer = MCPSanitizer(
      pathMappings: [
        .init(
          hostPrefix: "/Users/alice/Projects/sample-monorepo",
          containerPrefix: "/workspace/sample-monorepo-a1b2c3d4e5")
      ],
      hostHomePrefix: "/Users/alice",
      containerHomePrefix: "/home/agent",
      hostnamesToRedact: ["alice-workstation.local", "alice-workstation"],
      aliasHostname: "dev-host-01"
    )

    let raw = """
      {"host":"alice-workstation.local","alt":"ALICE-WORKSTATION","proj":"/Users/alice/Projects/sample-monorepo/SampleApp/App.xcodeproj","escaped":"\\/Users\\/alice\\/Projects\\/sample-monorepo\\/README.md","other":"/Users/alice/Library/Logs/test.log"}
      """
    let sanitized = sanitizer.sanitizeResponseText(raw)

    #expect(!sanitized.contains("alice"))
    #expect(!sanitized.lowercased().contains("alice-workstation"))
    #expect(sanitized.contains("\"host\":\"dev-host-01\""))
    #expect(sanitized.contains("\"alt\":\"dev-host-01\""))
    #expect(
      sanitized.contains(
        "\"proj\":\"/workspace/sample-monorepo-a1b2c3d4e5/SampleApp/App.xcodeproj\"")
    )
    #expect(
      sanitized.contains(
        "\"escaped\":\"\\/workspace\\/sample-monorepo-a1b2c3d4e5\\/README.md\"")
    )
    #expect(sanitized.contains("\"other\":\"/home/agent/Library/Logs/test.log\""))
  }

  @Test("Restores container workspace paths to host paths in requests")
  func restoresRequestText() {
    let sanitizer = MCPSanitizer(
      pathMappings: [
        .init(
          hostPrefix: "/Users/alice/Projects/sample-monorepo",
          containerPrefix: "/workspace/sample-monorepo-a1b2c3d4e5")
      ],
      hostHomePrefix: "/Users/alice",
      containerHomePrefix: "/home/agent",
      hostnamesToRedact: ["alice-workstation"],
      aliasHostname: "dev-host-01"
    )

    let req = """
      {"path":"/workspace/sample-monorepo-a1b2c3d4e5/SampleApp/App.swift","keep":"/home/agent/.claude/settings.json"}
      """
    let restored = sanitizer.restoreRequestText(req)

    #expect(
      restored.contains(
        "\"path\":\"/Users/alice/Projects/sample-monorepo/SampleApp/App.swift\"")
    )
    #expect(restored.contains("\"keep\":\"/home/agent/.claude/settings.json\""))
  }

  @Test("Decodes mcpProxy settings from ProjectSettings JSON")
  func decodesMCPProxySettings() throws {
    let json = Data(
      """
      {
        "agent": {
          "mcpProxy": {
            "upstream": "http://127.0.0.1:3425",
            "port": 3426,
            "aliasHostname": "dev-host-01"
          }
        }
      }
      """.utf8)
    let settings = try JSONDecoder().decode(ProjectSettings.self, from: json)
    #expect(settings.agent?.mcpProxy?.upstream == "http://127.0.0.1:3425")
    #expect(settings.agent?.mcpProxy?.port == 3426)
    #expect(settings.agent?.mcpProxy?.aliasHostname == "dev-host-01")
  }

  @Test("Sanitizes macOS temp folders, homebrew, /private paths, and encoded/case-variant paths")
  func sanitizesMacOSAndEncodedPaths() {
    let sanitizer = MCPSanitizer(
      pathMappings: [
        .init(hostPrefix: "/Users/Alice/Repo", containerPrefix: "/workspace/Repo-abc")
      ],
      hostHomePrefix: "/Users/Alice",
      containerHomePrefix: "/home/agent"
    )
    #expect(sanitizer.aliasHostname == GuestHostname.defaultValue)

    let raw = """
      {"case":"/users/alice/repo/a.swift","priv":"/private/Users/Alice/file","tmp1":"/private/var/folders/ab/cdef1234/T/out.log","tmp2":"/var/folders/ab/cdef1234/T/x.png","ptmp":"/private/tmp/foo","brew":"/opt/homebrew/bin/node","url":"file://%2FUsers%2FAlice%2FRepo%2Fmain.swift","uni":"\\u002fUsers\\u002fAlice\\u002f.ssh"}
      """
    let sanitized = sanitizer.sanitizeResponseText(raw)
    #expect(!sanitized.lowercased().contains("alice"))
    #expect(!sanitized.contains("/var/folders/"))
    #expect(!sanitized.contains("/private/tmp"))
    #expect(!sanitized.contains("/opt/homebrew"))
    #expect(sanitized.contains("\"/workspace/Repo-abc/a.swift\""))
    #expect(sanitized.contains("\"/home/agent/file\""))
    #expect(sanitized.contains("\"/tmp/out.log\""))
    #expect(sanitized.contains("\"/tmp/x.png\""))
    #expect(sanitized.contains("\"/tmp/foo\""))
    #expect(sanitized.contains("\"/usr/local/bin/node\""))
    #expect(sanitized.contains("%2Fworkspace%2FRepo-abc%2Fmain.swift"))
    #expect(sanitized.contains("\\u002fhome\\u002fagent\\u002f.ssh"))
  }
}
