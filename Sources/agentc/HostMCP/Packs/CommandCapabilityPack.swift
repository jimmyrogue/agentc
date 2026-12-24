import AgentIsolation
import Foundation

enum CommandCapabilityPack {
  static let toolName = "run_command"
  static let packName = "cli"
  static let packDisplayName = "CLI"

  private static let allowedArgumentKeys: Set<String> = [
    "executable",
    "args",
    "relative_cwd",
    "timeout_seconds",
  ]

  static func tools(allowedCommands: [String], allowUnlisted: Bool = true) -> [HostMCPToolDefinition]
  {
    var seen: Set<String> = []
    var sanitizedAllowed: [String] = []
    sanitizedAllowed.reserveCapacity(allowedCommands.count)
    for raw in allowedCommands {
      if let valid = try? HostMCPCommandPolicy.validateExecutableName(raw),
        seen.insert(valid).inserted
      {
        sanitizedAllowed.append(valid)
      }
    }
    guard !sanitizedAllowed.isEmpty || allowUnlisted else { return [] }

    let allowedSet = Set(sanitizedAllowed)
    let executableSchema: JSONValue
    if allowUnlisted {
      let preApprovedNote =
        sanitizedAllowed.isEmpty
        ? "Any non-shell CLI executable name (requires confirmation)."
        : "CLI executable name to run directly (pre-approved: \(sanitizedAllowed.joined(separator: ", ")); other non-shell CLI tools require confirmation)."
      executableSchema = [
        "type": "string",
        "description": .string(preApprovedNote),
      ]
    } else {
      executableSchema = [
        "type": "string",
        "enum": .array(sanitizedAllowed.map(JSONValue.string)),
        "description": "Allowlisted executable name to run directly.",
      ]
    }

    return [
      HostMCPToolDefinition(
        packName: packName,
        packDisplayName: packDisplayName,
        name: toolName,
        description: allowUnlisted
          ? "Run a CLI executable directly without a shell using structured argv arguments."
          : "Run an allowlisted CLI executable directly without a shell using structured argv arguments.",
        inputSchema: [
          "type": "object",
          "properties": [
            "executable": executableSchema,
            "args": [
              "type": "array",
              "items": ["type": "string"],
              "description": "Arguments passed verbatim as argv (no shell expansion).",
            ],
            "relative_cwd": [
              "type": "string",
              "description": "Optional workspace-relative working directory.",
            ],
            "timeout_seconds": [
              "type": "integer",
              "description": "Optional timeout in seconds (5..600, default: 90).",
            ],
          ],
          "required": ["executable"],
          "additionalProperties": false,
        ],
        annotations: HostMCPToolAnnotation(
          readOnlyHint: false,
          destructiveHint: false,
          idempotentHint: false,
          openWorldHint: true
        ),
        handler: { ctx, args in
          let invocation = try parseAndValidateInvocation(
            arguments: args,
            allowedSet: allowedSet,
            allowUnlisted: allowUnlisted
          )

          let effectiveCwd: String?
          if let relativeCwd = invocation.relativeCwd {
            let resolvedDir = try ctx.resolveWorkspaceRelativePath(relativeCwd, mustExist: true)
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: resolvedDir, isDirectory: &isDir),
              isDir.boolValue
            else {
              throw HostMCPToolError.invalidArgument(
                "'relative_cwd' must point to an existing directory inside the workspace."
              )
            }
            effectiveCwd = resolvedDir
          } else {
            effectiveCwd = nil
          }

          let out: HostProcessOutput
          if GitCapabilityPack.isGitTool(invocation.executable) {
            out = try GitCapabilityPack.runCommand(
              ctx,
              executable: invocation.executable,
              arguments: invocation.args,
              directory: effectiveCwd,
              timeoutSeconds: Int(invocation.timeoutSeconds)
            )
          } else {
            guard let resolvedBin = ctx.resolveExecutable(invocation.executable) else {
              throw HostMCPToolError.toolUnavailable("'\(invocation.executable)' is not installed.")
            }
            out = try ctx.runHostProcess(
              executable: resolvedBin,
              arguments: invocation.args,
              cwd: effectiveCwd,
              timeoutSeconds: invocation.timeoutSeconds,
              maxOutputBytes: 512 * 1024
            )
          }
          if out.timedOut {
            throw HostMCPToolError.timedOut(
              command: invocation.executable,
              seconds: Int(invocation.timeoutSeconds)
            )
          }

          var outputText = out.combinedText
          if out.truncated {
            if !outputText.isEmpty && !outputText.hasSuffix("\n") {
              outputText.append("\n")
            }
            outputText.append("[output truncated]")
          }

          let scope = HostMCPCommandPolicy.approvalScope(
            executable: invocation.executable,
            arguments: invocation.args
          )
          return HostMCPToolResult(
            content: [.text(outputText)],
            isError: out.exitCode != 0,
            summary: "\(scope) (exit \(out.exitCode))"
          )
        }
      )
    ]
  }

  static func parseAndValidateInvocation(
    arguments: [String: JSONValue],
    allowedSet: Set<String>,
    allowUnlisted: Bool = false
  ) throws -> (
    executable: String,
    args: [String],
    relativeCwd: String?,
    timeoutSeconds: TimeInterval,
    isUnlisted: Bool
  ) {
    for key in arguments.keys.sorted() where !allowedArgumentKeys.contains(key) {
      throw HostMCPToolError.invalidArgument(
        "Unknown argument '\(key)'. Expected structured fields: 'executable' (required), 'args' (string array), 'relative_cwd', 'timeout_seconds' (shell command strings are not supported)."
      )
    }

    guard let rawExecutable = arguments["executable"]?.stringValue else {
      throw HostMCPToolError.invalidArgument("'executable' is required.")
    }
    let validExecutable = try HostMCPCommandPolicy.validateExecutableName(rawExecutable)
    let isUnlisted = !allowedSet.contains(validExecutable)
    if isUnlisted && !allowUnlisted {
      throw HostMCPToolError.invalidArgument(
        "Executable '\(validExecutable)' is not in the configured allowlist."
      )
    }

    let parsedArgs: [String]
    if let rawArgs = arguments["args"], rawArgs != .null {
      guard let stringArgs = rawArgs.stringArrayValue else {
        throw HostMCPToolError.invalidArgument("'args' must be an array of strings.")
      }
      guard !stringArgs.contains(where: { $0.contains("\0") }) else {
        throw HostMCPToolError.invalidArgument("'args' must not contain NUL bytes.")
      }
      parsedArgs = stringArgs
    } else {
      parsedArgs = []
    }
    try GitCapabilityPack.validateCommand(validExecutable, parsedArgs)

    let parsedRelativeCwd: String?
    if let rawCwd = arguments["relative_cwd"], rawCwd != .null {
      guard let cwdString = rawCwd.stringValue else {
        throw HostMCPToolError.invalidArgument("'relative_cwd' must be a string.")
      }
      guard !cwdString.contains("\0") else {
        throw HostMCPToolError.invalidArgument("'relative_cwd' must not contain NUL bytes.")
      }
      let trimmedCwd = cwdString.trimmingCharacters(in: .whitespacesAndNewlines)
      parsedRelativeCwd = trimmedCwd.isEmpty ? nil : trimmedCwd
    } else {
      parsedRelativeCwd = nil
    }

    let clampedTimeout: Int
    if let rawTimeout = arguments["timeout_seconds"], rawTimeout != .null {
      guard let timeoutInt = rawTimeout.intValue else {
        throw HostMCPToolError.invalidArgument("'timeout_seconds' must be an integer.")
      }
      clampedTimeout = min(max(timeoutInt, 5), 600)
    } else {
      clampedTimeout = 90
    }

    return (
      executable: validExecutable,
      args: parsedArgs,
      relativeCwd: parsedRelativeCwd,
      timeoutSeconds: TimeInterval(clampedTimeout),
      isUnlisted: isUnlisted
    )
  }
}
