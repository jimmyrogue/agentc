import Foundation

/// Idempotently synchronizes the built-in `agentc-host` stdio MCP server entry
/// in `<profileHomeDir>/.claude.json` while preserving all unrelated keys and
/// other configured MCP servers.
enum ClaudeMCPInjector {
  static let serverName = "agentc-host"
  static let containerExecutablePath = "/usr/local/bin/agentc-host-mcp"

  static func sync(profileHomeDir: URL, enabled: Bool) throws {
    let fm = FileManager.default
    let configURL = profileHomeDir.appendingPathComponent(".claude.json")
    let fileExists = fm.fileExists(atPath: configURL.path)

    if !enabled && !fileExists {
      return
    }

    var root: [String: Any]
    if fileExists {
      let data = try Data(contentsOf: configURL)
      if data.isEmpty {
        root = [:]
      } else {
        guard
          let parsed = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        else {
          throw NSError(
            domain: "ClaudeMCPInjector",
            code: 1,
            userInfo: [
              NSLocalizedDescriptionKey: "Expected top-level JSON object in \(configURL.path)"
            ]
          )
        }
        root = parsed
      }
    } else {
      root = [:]
    }

    var mcpServers = (root["mcpServers"] as? [String: Any]) ?? [:]
    var changed = false

    if enabled {
      if let existing = mcpServers[serverName] as? [String: Any],
        isDesiredEntry(existing),
        fileExists
      {
        return
      }
      mcpServers[serverName] = [
        "type": "stdio",
        "command": containerExecutablePath,
        "args": [String](),
      ]
      root["mcpServers"] = mcpServers
      changed = true
    } else {
      guard mcpServers[serverName] != nil else {
        return
      }
      mcpServers.removeValue(forKey: serverName)
      root["mcpServers"] = mcpServers
      changed = true
    }

    guard changed else { return }

    try fm.createDirectory(at: profileHomeDir, withIntermediateDirectories: true)
    var serialized = try JSONSerialization.data(
      withJSONObject: root,
      options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    )
    serialized.append(0x0A)
    try serialized.write(to: configURL, options: .atomic)
    try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: configURL.path)
  }

  private static func isDesiredEntry(_ entry: [String: Any]) -> Bool {
    guard entry.count == 3,
      (entry["type"] as? String) == "stdio",
      (entry["command"] as? String) == containerExecutablePath,
      let args = entry["args"] as? [Any],
      args.isEmpty
    else {
      return false
    }
    return true
  }
}
