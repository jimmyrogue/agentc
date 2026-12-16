#if os(macOS)
  import Foundation
  import Testing

  @testable import agentc

  @Suite("AppUpdater")
  struct AppUpdaterTests {
    private func sampleManifest(
      version: String = "1.7.2+420.abcdef1",
      shortVersion: String? = "1.7.2",
      build: Int = 420,
      gitSHA: String = "abcdef1"
    ) -> UpdateManifest {
      UpdateManifest(
        version: version,
        shortVersion: shortVersion,
        build: build,
        gitSHA: gitSHA,
        tag: "main-latest",
        publishedAt: "2026-12-15T10:50:00Z",
        url: "https://github.com/jimmyrogue/agentc/releases/download/main-latest/agentc-macos-arm64-app.zip",
        sha256: String(repeating: "a", count: 64),
        sizeBytes: 12_345_678,
        notes: "- fix(ui): sample fix (abcdef1)"
      )
    }

    @Test("Same commit SHA is never treated as newer")
    func sameCommitNotNewer() {
      let m = sampleManifest(build: 420, gitSHA: "abcdef1")
      #expect(!AppUpdater.isNewer(m, currentVersion: "1.7.2+419.abcdef1", currentBuild: 419, currentGitSHA: "abcdef1"))
      #expect(!AppUpdater.isNewer(m, currentVersion: "dev", currentBuild: 0, currentGitSHA: "abcdef1"))
    }

    @Test("Monotonic build number determines newer main builds")
    func buildNumberComparison() {
      let m = sampleManifest(build: 420, gitSHA: "abcdef1")
      #expect(AppUpdater.isNewer(m, currentVersion: "1.7.2+419.1111111", currentBuild: 419, currentGitSHA: "1111111"))
      #expect(!AppUpdater.isNewer(m, currentVersion: "1.7.2+420.1111111", currentBuild: 420, currentGitSHA: "1111111"))
      #expect(!AppUpdater.isNewer(m, currentVersion: "1.7.2+425.1111111", currentBuild: 425, currentGitSHA: "1111111"))
    }

    @Test("Legacy installed app without build number upgrades to newer manifest")
    func legacyInstalledAppUpgrades() {
      let m = sampleManifest(version: "1.7.2+420.abcdef1", shortVersion: "1.7.2", build: 420, gitSHA: "abcdef1")
      #expect(AppUpdater.isNewer(m, currentVersion: "0.1.0", currentBuild: 0, currentGitSHA: "28c81d4"))
      #expect(AppUpdater.isNewer(m, currentVersion: "1.7.2", currentBuild: 0, currentGitSHA: "03310bb"))
    }

    @Test("Parses agentc update CLI options")
    func parseUpdateCommand() throws {
      let defaultCmd = try #require(AgentcCommand.parseAsRoot(["update"]) as? UpdateCommand)
      #expect(!defaultCmd.check)
      #expect(!defaultCmd.force)

      let checkCmd = try #require(AgentcCommand.parseAsRoot(["update", "--check", "--force"]) as? UpdateCommand)
      #expect(checkCmd.check)
      #expect(checkCmd.force)
    }

    @Test("Decodes update.json manifest")
    func decodeManifest() throws {
      let json = """
        {
          "version": "1.7.2+420.abcdef1",
          "shortVersion": "1.7.2",
          "build": 420,
          "gitSHA": "abcdef1",
          "tag": "main-latest",
          "publishedAt": "2026-12-15T10:50:00Z",
          "url": "https://example.com/agentc-macos-arm64-app.zip",
          "sha256": "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef",
          "sizeBytes": 1024,
          "notes": "- fix: small tweak"
        }
        """
      let decoded = try JSONDecoder().decode(UpdateManifest.self, from: Data(json.utf8))
      #expect(decoded.version == "1.7.2+420.abcdef1")
      #expect(decoded.displayVersion == "v1.7.2+420.abcdef1")
      #expect(decoded.build == 420)
      #expect(decoded.gitSHA == "abcdef1")
    }
  }
#endif
