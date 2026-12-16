import Foundation
import Testing
@testable import agentc

@Suite("UIService Agent Updater")
struct AgentUpdaterTests {

  @Test("Builds update script containing requested supported agents only")
  func buildsUpdateScript() {
    let script = UIService.buildAgentUpdateScript(targets: ["claude", "codex", "unknown"])
    #expect(script.contains("claude update"))
    #expect(script.contains("https://chatgpt.com/codex/install.sh"))
    #expect(script.contains("__AGENTC_UPDATE__"))
    #expect(!script.contains("unknown"))
  }

  @Test("Parses mixed OK, FAIL, and missing agent update output lines")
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
    #expect(results[2].error == "No update status reported")
  }
}
