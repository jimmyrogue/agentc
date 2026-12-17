import Foundation
import Testing
@testable import agentc

@Suite("UIService Agent Updater")
struct AgentUpdaterTests {

  @Test("Builds update script with pipefail and requested supported agents only")
  func buildsUpdateScript() {
    let script = UIService.buildAgentUpdateScript(targets: ["claude", "codex", "unknown"])
    #expect(script.contains("set -o pipefail"))
    #expect(script.contains("claude update"))
    #expect(script.contains("https://chatgpt.com/codex/install.sh"))
    #expect(script.contains("__AGENTC_UPDATE__"))
    #expect(!script.contains("unknown"))
  }

  @Test("Parses mixed OK, FAIL, and missing agent update output lines with fallback tail")
  func parsesUpdateOutput() {
    let output = """
      some installer log
      __AGENTC_UPDATE__|claude|OK|2.1.10 (Claude Code)
      __AGENTC_UPDATE__|codex|FAIL|curl: (7) Failed to connect
      """
    let results = UIService.parseAgentUpdateOutput(output, targets: ["claude", "codex", "agy"])
    #expect(results.count == 3)

    #expect(results[0].agentId == "claude")
    #expect(results[0].succeeded)
    #expect(results[0].version == "2.1.10 (Claude Code)")
    #expect(results[0].error == nil)

    #expect(results[1].agentId == "codex")
    #expect(!results[1].succeeded)
    #expect(results[1].version == nil)
    #expect(results[1].error == "curl: (7) Failed to connect")

    #expect(results[2].agentId == "agy")
    #expect(!results[2].succeeded)
    #expect(results[2].error == "some installer log")
  }

  @Test("Extracts claude and codex versions from container symlink targets")
  func extractsSymlinkVersions() {
    #expect(
      UIService.extractVersionFromSymlinkTarget(
        agentId: "claude",
        target: "/home/agent/.local/share/claude/versions/2.1.348"
      ) == "2.1.348"
    )
    #expect(
      UIService.extractVersionFromSymlinkTarget(
        agentId: "codex",
        target: "/home/agent/.codex/packages/standalone/releases/0.175.0-aarch64-unknown-linux-musl"
      ) == "0.175.0"
    )
    #expect(
      UIService.extractVersionFromSymlinkTarget(
        agentId: "agy",
        target: "/home/agent/.local/bin/agy"
      ) == nil
    )
  }

  @Test("Normalizes and compares semantic agent versions accurately")
  func comparesSemanticVersions() {
    #expect(UIService.normalizeVersionString("2.1.348 (Claude Code)") == "2.1.348")
    #expect(UIService.normalizeVersionString("v1.0.127") == "1.0.127")
    #expect(UIService.normalizeVersionString("codex-cli 0.175.0") == "0.175.0")

    #expect(UIService.isAgentUpdateAvailable(current: "0.175.0", latest: "0.178.0"))
    #expect(UIService.isAgentUpdateAvailable(current: "2.1.9", latest: "2.1.10"))
    #expect(!UIService.isAgentUpdateAvailable(current: "2.1.348 (Claude Code)", latest: "2.1.348"))
    #expect(!UIService.isAgentUpdateAvailable(current: "1.5.32", latest: "1.5.31"))
    #expect(!UIService.isAgentUpdateAvailable(current: nil, latest: "1.5.32"))
  }
}
