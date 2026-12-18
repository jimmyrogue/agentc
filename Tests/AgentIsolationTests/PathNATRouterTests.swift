import AgentIsolation
import Foundation
import Testing

@Suite("PathNATRouter Tests")
struct PathNATRouterTests {
  private func makeStandardRouter() -> PathNATRouter {
    PathNATRouter(
      configuration: .init(
        routes: [
          .init(
            hostPrefix: "/Users/jimmy/Projects/app",
            guestPrefix: "/workspace/app-a1b2c3d4e5",
            bidirectional: true
          ),
          .init(
            hostPrefix: "/Users/jimmy/.agentc/profiles/default/home",
            guestPrefix: "/home/agent",
            bidirectional: true
          ),
          .init(
            hostPrefix: "/Users/jimmy/Library/Developer/Xcode/CodingAssistant/ExportedPlugins",
            guestPrefix: "/usr/local/share/xcode-plugins",
            bidirectional: true
          ),
        ],
        hostHomePrefix: "/Users/jimmy",
        guestHomeFallbackPrefix: "/var/local/host-home",
        homebrewGuestPrefix: "/var/local/host-brew",
        redactMacOSTempFolders: true,
        hostnamesToRedact: ["Jimmys-MacBook.local", "Jimmys-MacBook", "Mac"],
        aliasHostname: "dev-host-01"
      )
    )
  }

  @Test("Segment-aware LPM enforces segment boundaries and longest prefix precedence")
  func segmentBoundaryAndLongestPrefixMatch() {
    let router = makeStandardRouter()

    // Segment boundary: /Users/jimmy must NEVER match /Users/jimmy2 or /Users/jimmy_alt
    #expect(router.translateHostPath("/Users/jimmy2/notes.txt") == "/Users/jimmy2/notes.txt")
    #expect(router.translateHostPath("/Users/jimmy_alt/file") == "/Users/jimmy_alt/file")
    #expect(router.translateHostPath("/Users/jimmy-work/file") == "/Users/jimmy-work/file")

    // Exact segment match & trailing slash
    #expect(router.translateHostPath("/Users/jimmy") == "/var/local/host-home")
    #expect(router.translateHostPath("/Users/jimmy/") == "/var/local/host-home/")

    // Nested workspace inside host home beats host home fallback
    #expect(
      router.translateHostPath("/Users/jimmy/Projects/app/Sources/Main.swift")
        == "/workspace/app-a1b2c3d4e5/Sources/Main.swift"
    )
    #expect(
      router.translateHostPath("/Users/jimmy/Projects/app2/Sources/Main.swift")
        == "/var/local/host-home/Projects/app2/Sources/Main.swift"
    )

    // Case-insensitive host matching preserves original suffix casing
    #expect(
      router.translateHostPath("/users/JIMMY/projects/APP/Sources/MyView.swift")
        == "/workspace/app-a1b2c3d4e5/Sources/MyView.swift"
    )

    // /private prefix handling on host paths
    #expect(
      router.translateHostPath("/private/Users/jimmy/Projects/app/README.md")
        == "/workspace/app-a1b2c3d4e5/README.md"
    )
    #expect(
      router.translateHostPath("/private/Users/jimmy/Desktop/spec.md")
        == "/var/local/host-home/Desktop/spec.md"
    )
    #expect(router.translateHostPath("/private/tmp/scratch.txt") == "/tmp/scratch.txt")
    #expect(
      router.translateHostPath("/private/var/folders/ab/cdef123456/T/build.log")
        == "/tmp/build.log"
    )
  }

  @Test("Bidirectional lossless round-trips across all mapped and fallback prefixes")
  func bidirectionalLosslessRoundTrips() {
    let router = makeStandardRouter()

    let cases: [(host: String, guest: String)] = [
      (
        "/Users/jimmy/Projects/app/Package.swift",
        "/workspace/app-a1b2c3d4e5/Package.swift"
      ),
      (
        "/Users/jimmy/.agentc/profiles/default/home/.claude/settings.json",
        "/home/agent/.claude/settings.json"
      ),
      (
        "/Users/jimmy/Library/Developer/Xcode/CodingAssistant/ExportedPlugins/Xcode.plugin",
        "/usr/local/share/xcode-plugins/Xcode.plugin"
      ),
      (
        "/Users/jimmy/Documents/notes.txt",
        "/var/local/host-home/Documents/notes.txt"
      ),
      (
        "/opt/homebrew/bin/rg",
        "/var/local/host-brew/bin/rg"
      ),
    ]

    for (host, expectedGuest) in cases {
      let guest = router.translateHostPath(host)
      #expect(guest == expectedGuest)
      let restored = router.translateGuestPath(guest)
      #expect(restored == host)
    }

    // Reverse segment boundary enforcement
    #expect(
      router.translateGuestPath("/workspace/app-a1b2c3d4e5-extra/a.swift")
        == "/workspace/app-a1b2c3d4e5-extra/a.swift"
    )
    #expect(
      router.translateGuestPath("/var/local/host-home2/file")
        == "/var/local/host-home2/file"
    )
  }

  @Test("Restores guest paths in standalone, key=value, file://, and compound CLI arguments")
  func restoresGuestArguments() {
    let router = makeStandardRouter()

    #expect(
      router.restoreGuestArgument("/workspace/app-a1b2c3d4e5/src/main.swift")
        == "/Users/jimmy/Projects/app/src/main.swift"
    )
    #expect(
      router.restoreGuestArgument("--plugin=/usr/local/share/xcode-plugins/MyPlugin.bundle")
        == "--plugin=/Users/jimmy/Library/Developer/Xcode/CodingAssistant/ExportedPlugins/MyPlugin.bundle"
    )
    #expect(
      router.restoreGuestArgument("file:///workspace/app-a1b2c3d4e5/README.md")
        == "file:///Users/jimmy/Projects/app/README.md"
    )
    #expect(
      router.restoreGuestArgument("--uri=file:///var/local/host-home/Downloads/a.pdf")
        == "--uri=file:///Users/jimmy/Downloads/a.pdf"
    )
    #expect(
      router.restoreGuestArgument("file://localhost/var/local/host-brew/bin/jq")
        == "file://localhost/opt/homebrew/bin/jq"
    )
    #expect(
      router.restoreGuestArgument(
        "/workspace/app-a1b2c3d4e5/bin:/var/local/host-brew/bin")
        == "/Users/jimmy/Projects/app/bin:/opt/homebrew/bin"
    )
    #expect(
      router.restoreGuestArgument("/workspace/app-a1b2c3d4e5-other/file")
        == "/workspace/app-a1b2c3d4e5-other/file"
    )
  }

  @Test("Hostname redaction respects word boundaries and Leftmost-Longest matching")
  func hostnameWordBoundarySafety() {
    let router = makeStandardRouter()

    let input = """
      machine macro iMac my-mac mac_os Mac2 2Mac "host":"Mac" Mac.local Jimmys-MacBook.local JIMMYS-MACBOOK user@Mac:8080
      """
    let output = router.sanitizeHostToGuestText(input)

    // Words containing "mac" as a substring must remain completely untouched
    #expect(output.contains("machine"))
    #expect(output.contains("macro"))
    #expect(output.contains("iMac"))
    #expect(output.contains("my-mac"))
    #expect(output.contains("mac_os"))
    #expect(output.contains("Mac2"))
    #expect(output.contains("2Mac"))

    // Bounded hostnames and .local forms must be redacted
    #expect(output.contains("\"host\":\"dev-host-01\""))
    #expect(output.contains("dev-host-01.local"))
    #expect(output.contains("user@dev-host-01:8080"))
    #expect(!output.lowercased().contains("jimmys-macbook"))
    // Leftmost-Longest ensures Jimmys-MacBook.local becomes dev-host-01 (not dev-host-01.local twice)
    #expect(output.contains("dev-host-01.local dev-host-01 dev-host-01 user@dev-host-01:8080"))
  }

  @Test("Handles raw, JSON-escaped, unicode-escaped, URL-encoded variants and macOS temp folders")
  func encodedVariantsAndMacOSTempFolders() {
    let router = makeStandardRouter()

    let raw = """
      {"raw":"/Users/jimmy/Projects/app/a.swift",\
      "other":"/Users/jimmy2/keep",\
      "json":"\\/Users\\/jimmy\\/Projects\\/app\\/b.swift",\
      "uni":"\\u002fUsers\\u002fjimmy\\u002f.ssh",\
      "url":"file://%2FUsers%2Fjimmy%2FProjects%2Fapp%2Fc.swift",\
      "tmp1":"/private/var/folders/ab/cdef1234567890/T/out.log",\
      "tmp2":"/var/folders/xy/9876543210/T/img.png",\
      "tmpJson":"\\/private\\/var\\/folders\\/ab\\/cdef1234\\/T\\/a.txt",\
      "ptmp":"/private/tmp/x",\
      "brew":"/opt/homebrew/Cellar/git"}
      """

    let sanitized = router.sanitizeHostToGuestText(raw)
    #expect(sanitized.contains("\"raw\":\"/workspace/app-a1b2c3d4e5/a.swift\""))
    #expect(sanitized.contains("\"other\":\"/Users/jimmy2/keep\""))
    #expect(sanitized.contains("\"json\":\"\\/workspace\\/app-a1b2c3d4e5\\/b.swift\""))
    #expect(sanitized.contains("\"uni\":\"\\u002fvar\\u002flocal\\u002fhost-home\\u002f.ssh\""))
    #expect(
      sanitized.contains("\"url\":\"file://%2Fworkspace%2Fapp-a1b2c3d4e5%2Fc.swift\"")
    )
    #expect(sanitized.contains("\"tmp1\":\"/tmp/out.log\""))
    #expect(sanitized.contains("\"tmp2\":\"/tmp/img.png\""))
    #expect(sanitized.contains("\"tmpJson\":\"\\/tmp\\/a.txt\""))
    #expect(sanitized.contains("\"ptmp\":\"/tmp/x\""))
    #expect(sanitized.contains("\"brew\":\"/var/local/host-brew/Cellar/git\""))

    // Reverse text restoration for encoded variants
    let restored = router.restoreGuestToHostText(
      """
      {"a":"/workspace/app-a1b2c3d4e5/a.swift","b":"\\/usr\\/local\\/share\\/xcode-plugins\\/P","c":"%2Fvar%2Flocal%2Fhost-brew%2Fbin%2Fjq"}
      """
    )
    #expect(restored.contains("\"/Users/jimmy/Projects/app/a.swift\""))
    #expect(
      restored.contains(
        "\"\\/Users\\/jimmy\\/Library\\/Developer\\/Xcode\\/CodingAssistant\\/ExportedPlugins\\/P\""
      )
    )
    #expect(restored.contains("\"%2Fopt%2Fhomebrew%2Fbin%2Fjq\""))
  }

  @Test(
    "Streaming filter matches single-shot rewriting across arbitrary chunk sizes",
    arguments: [1, 3, 7, 16, 64]
  )
  func streamingChunkBoundarySplits(chunkSize: Int) {
    let router = makeStandardRouter()

    // Mix of newline-delimited lines, long single-line JSON (no newline), multi-byte UTF-8 emoji/CJK,
    // macOS temp folder paths, segment boundary guards, and hostname word boundary guards.
    let payload = """
      line1: /Users/jimmy/Projects/app/Sources/App.swift host=Jimmys-MacBook.local
      line2: /Users/jimmy2/untouched machine macro iMac "host":"Mac"
      line3: /Users/jimmy/Library/Developer/Xcode/CodingAssistant/ExportedPlugins/Tool.plugin 🌍 路径
      """
      + "\n"
      + String(repeating: "prefix_", count: 25)
      + "iMac /Users/jimmy/Projects/app/LongLine.swift /private/var/folders/ab/cdef1234/T/log.txt "
      + "\"h\":\"Jimmys-MacBook\" /Users/jimmy/Desktop/file.txt /opt/homebrew/bin/node "
      + String(repeating: "suffix_", count: 25)

    let expected = router.sanitizeHostToGuestText(payload)
    let rawBytes = Data(payload.utf8)

    let filter = PathNATStreamFilter(router: router, direction: .hostToGuest)
    var collected = Data()
    var offset = 0
    while offset < rawBytes.count {
      let end = min(offset + chunkSize, rawBytes.count)
      collected.append(filter.process(Data(rawBytes[offset..<end])))
      offset = end
    }
    collected.append(filter.finish())

    #expect(String(decoding: collected, as: UTF8.self) == expected)
  }

  @Test("Streaming filter bypasses binary streams untouched")
  func streamingBinaryPassthrough() {
    let router = makeStandardRouter()

    // 1. PNG header + binary body containing literal "/Users/jimmy" bytes
    var png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
    png.append(Data("/Users/jimmy/Projects/app/secret".utf8))
    png.append(Data([0x00, 0xFF, 0xFE, 0x01]))

    let pngFilter = PathNATStreamFilter(router: router, direction: .hostToGuest)
    var pngOut = Data()
    for i in stride(from: 0, to: png.count, by: 5) {
      let end = min(i + 5, png.count)
      pngOut.append(pngFilter.process(Data(png[i..<end])))
    }
    pngOut.append(pngFilter.finish())
    #expect(pngOut == png)

    // 2. NUL byte appearing after valid ASCII prefix triggers passthrough and preserves prefix raw
    var nulStream = Data("PK\u{03}\u{04}/Users/jimmy".utf8)
    nulStream.append(0x00)
    nulStream.append(Data("/Users/jimmy/Projects/app".utf8))

    let nulFilter = PathNATStreamFilter(router: router, direction: .hostToGuest)
    var nulOut = Data()
    for i in stride(from: 0, to: nulStream.count, by: 4) {
      let end = min(i + 4, nulStream.count)
      nulOut.append(nulFilter.process(Data(nulStream[i..<end])))
    }
    nulOut.append(nulFilter.finish())
    #expect(nulOut == nulStream)

    // 3. Full 0...255 byte sequence untouched
    let allBytes = Data((0...255).map(UInt8.init))
    let allFilter = PathNATStreamFilter(router: router, direction: .hostToGuest)
    var allOut = Data()
    for i in stride(from: 0, to: allBytes.count, by: 7) {
      let end = min(i + 7, allBytes.count)
      allOut.append(allFilter.process(Data(allBytes[i..<end])))
    }
    allOut.append(allFilter.finish())
    #expect(allOut == allBytes)
  }

  @Test("Explicit reverse route takes priority when fallback guest prefix collides")
  func explicitRouteWinsOverCollidingFallback() {
    let router = PathNATRouter(
      configuration: .init(
        routes: [
          .init(
            hostPrefix: "/Users/alice/.agentc/profiles/p1/home",
            guestPrefix: "/home/agent",
            bidirectional: true
          )
        ],
        hostHomePrefix: "/Users/alice",
        guestHomeFallbackPrefix: "/home/agent",
        hostHomeBidirectional: true
      )
    )

    // Reverse translation of /home/agent must map to the explicit profile home, not hostHomePrefix
    #expect(
      router.translateGuestPath("/home/agent/.config")
        == "/Users/alice/.agentc/profiles/p1/home/.config"
    )
    // Forward translation still maps unmounted host home paths to /home/agent
    #expect(
      router.translateHostPath("/Users/alice/Desktop/a.txt")
        == "/home/agent/Desktop/a.txt"
    )
  }
}
