import AgentIsolation
import Foundation

enum GitCapabilityPack {
  static func tools() -> [HostMCPToolDefinition] {
    [
      gitRemoteStatusTool(),
      gitFetchTool(),
      gitPullTool(),
      gitPushTool(),
      gitCommitSignedTool(),
      ghPRViewTool(),
      ghPRCreateTool(),
    ]
  }

  /// Scrubs embedded credentials (`user:pass@` or `token@`) from HTTP(S)/SSH URLs
  /// in `git remote -v` output so host tokens never leak into the guest VM.
  static func scrubRemoteCredentials(_ text: String) -> String {
    text.split(separator: "\n", omittingEmptySubsequences: false).map { rawLine in
      let line = String(rawLine)
      // Match scheme://credentials@host patterns safely without regex backtracking.
      return scrubCredentialsInLine(line)
    }.joined(separator: "\n")
  }

  private static func scrubCredentialsInLine(_ line: String) -> String {
    var result = line
    let schemes = ["https://", "http://", "ssh://"]
    for scheme in schemes {
      var searchStart = result.startIndex
      while let schemeRange = result.range(
        of: scheme, options: .caseInsensitive, range: searchStart..<result.endIndex)
      {
        let afterScheme = schemeRange.upperBound
        let tokenEnd =
          result[afterScheme...].firstIndex(where: { $0.isWhitespace }) ?? result.endIndex
        let authorityAndPath = result[afterScheme..<tokenEnd]
        let pathStart = authorityAndPath.firstIndex(of: "/") ?? tokenEnd
        let authority = result[afterScheme..<pathStart]
        if let atIndex = authority.lastIndex(of: "@") {
          result.replaceSubrange(afterScheme..<atIndex, with: "***")
          searchStart = result.index(afterScheme, offsetBy: 4, limitedBy: result.endIndex) ?? result.endIndex
        } else {
          searchStart = tokenEnd
        }
      }
    }
    return result
  }

  private static func gitExecutable(_ ctx: HostMCPToolContext) throws -> String {
    guard let path = ctx.resolveExecutable("git") else {
      throw HostMCPToolError.toolUnavailable("Host 'git' executable was not found.")
    }
    return path
  }

  private static func ghExecutable(_ ctx: HostMCPToolContext) throws -> String {
    guard let path = ctx.resolveExecutable("gh") else {
      throw HostMCPToolError.toolUnavailable(
        "GitHub CLI 'gh' is not installed on the macOS host.")
    }
    return path
  }

  private static let nonInteractiveGitEnv: [String: String] = [
    "GIT_TERMINAL_PROMPT": "0",
    "GCM_INTERACTIVE": "never",
  ]

  // MARK: - git_remote_status

  private static func gitRemoteStatusTool() -> HostMCPToolDefinition {
    HostMCPToolDefinition(
      pack: .git,
      name: "git_remote_status",
      description:
        "Inspect current branch, tracking upstream, ahead/behind counts, short working-tree status, and configured git remotes (with embedded credentials scrubbed).",
      inputSchema: [
        "type": "object",
        "properties": [:],
        "additionalProperties": false,
      ],
      annotations: HostMCPToolAnnotation(
        readOnlyHint: true, destructiveHint: false, idempotentHint: true, openWorldHint: false),
      handler: { ctx, _ in
        let git = try gitExecutable(ctx)
        let branchOut = try ctx.runHostProcess(
          executable: git, arguments: ["rev-parse", "--abbrev-ref", "HEAD"],
          timeoutSeconds: 15, extraEnvironment: nonInteractiveGitEnv)
        guard branchOut.exitCode == 0 else {
          throw HostMCPToolError.processFailed(
            command: "git rev-parse", exitCode: branchOut.exitCode, stderr: branchOut.stderrText)
        }
        let branch = branchOut.stdoutText.trimmingCharacters(in: .whitespacesAndNewlines)

        let upstreamOut = try ctx.runHostProcess(
          executable: git,
          arguments: ["rev-parse", "--abbrev-ref", "--symbolic-full-name", "@{u}"],
          timeoutSeconds: 15, extraEnvironment: nonInteractiveGitEnv)
        let upstream =
          upstreamOut.exitCode == 0
          ? upstreamOut.stdoutText.trimmingCharacters(in: .whitespacesAndNewlines) : nil

        var ahead = 0
        var behind = 0
        if upstream != nil {
          let countsOut = try ctx.runHostProcess(
            executable: git,
            arguments: ["rev-list", "--left-right", "--count", "HEAD...@{u}"],
            timeoutSeconds: 15, extraEnvironment: nonInteractiveGitEnv)
          if countsOut.exitCode == 0 {
            let parts = countsOut.stdoutText
              .trimmingCharacters(in: .whitespacesAndNewlines)
              .split(whereSeparator: { $0.isWhitespace })
            if parts.count == 2 {
              ahead = Int(parts[0]) ?? 0
              behind = Int(parts[1]) ?? 0
            }
          }
        }

        let remotesOut = try ctx.runHostProcess(
          executable: git, arguments: ["remote", "-v"],
          timeoutSeconds: 15, extraEnvironment: nonInteractiveGitEnv)
        let scrubbedRemotes = scrubRemoteCredentials(
          remotesOut.stdoutText.trimmingCharacters(in: .whitespacesAndNewlines))

        let statusOut = try ctx.runHostProcess(
          executable: git, arguments: ["status", "--short", "--branch"],
          timeoutSeconds: 15, extraEnvironment: nonInteractiveGitEnv)
        let statusText = statusOut.stdoutText.trimmingCharacters(in: .whitespacesAndNewlines)

        let payload: JSONValue = [
          "branch": .string(branch),
          "upstream": upstream.map(JSONValue.string) ?? .null,
          "ahead": .int(ahead),
          "behind": .int(behind),
          "remotes": .string(scrubbedRemotes),
          "status": .string(statusText),
        ]
        return .text(
          payload.prettyJSONString,
          summary: "Branch \(branch) (ahead \(ahead), behind \(behind))")
      }
    )
  }

  // MARK: - git_fetch

  private static func gitFetchTool() -> HostMCPToolDefinition {
    HostMCPToolDefinition(
      pack: .git,
      name: "git_fetch",
      description:
        "Fetch commits and refs from a git remote using host macOS SSH/keychain credentials.",
      inputSchema: [
        "type": "object",
        "properties": [
          "remote": [
            "type": "string",
            "description": "Remote name to fetch from (default: 'origin').",
          ],
          "prune": [
            "type": "boolean",
            "description": "Prune deleted remote-tracking branches (default: false).",
          ],
        ],
        "additionalProperties": false,
      ],
      annotations: HostMCPToolAnnotation(
        readOnlyHint: true, destructiveHint: false, idempotentHint: true, openWorldHint: true),
      handler: { ctx, args in
        let git = try gitExecutable(ctx)
        let rawRemote = args["remote"]?.stringValue ?? "origin"
        let remote = try ctx.validateIdentifierToken(rawRemote, allowSlash: false, allowDot: true)
        let prune = args["prune"]?.boolValue ?? false

        var gitArgs = ["fetch"]
        if prune { gitArgs.append("--prune") }
        gitArgs.append(contentsOf: ["--", remote])

        let out = try ctx.runHostProcess(
          executable: git, arguments: gitArgs, timeoutSeconds: 90,
          extraEnvironment: nonInteractiveGitEnv)
        if out.timedOut {
          throw HostMCPToolError.timedOut(command: "git fetch", seconds: 90)
        }
        guard out.exitCode == 0 else {
          throw HostMCPToolError.processFailed(
            command: "git fetch", exitCode: out.exitCode,
            stderr: scrubRemoteCredentials(out.combinedText))
        }
        let text = scrubRemoteCredentials(out.combinedText).trimmingCharacters(
          in: .whitespacesAndNewlines)
        return .text(
          text.isEmpty ? "Fetched from '\(remote)' successfully." : text,
          summary: "Fetched remote '\(remote)'")
      }
    )
  }

  // MARK: - git_pull

  private static func gitPullTool() -> HostMCPToolDefinition {
    HostMCPToolDefinition(
      pack: .git,
      name: "git_pull",
      description:
        "Pull updates from a git remote using host credentials. Defaults to '--ff-only' strategy.",
      inputSchema: [
        "type": "object",
        "properties": [
          "remote": [
            "type": "string",
            "description": "Remote name (default: 'origin').",
          ],
          "branch": [
            "type": "string",
            "description": "Optional remote branch name.",
          ],
          "strategy": [
            "type": "string",
            "enum": ["ff-only", "rebase"],
            "description": "Merge strategy: 'ff-only' (default) or 'rebase'.",
          ],
        ],
        "additionalProperties": false,
      ],
      annotations: HostMCPToolAnnotation(
        readOnlyHint: false, destructiveHint: false, idempotentHint: false, openWorldHint: true),
      handler: { ctx, args in
        let git = try gitExecutable(ctx)
        let rawRemote = args["remote"]?.stringValue ?? "origin"
        let remote = try ctx.validateIdentifierToken(rawRemote, allowSlash: false, allowDot: true)
        let branch: String?
        if let rawBranch = args["branch"]?.stringValue, !rawBranch.isEmpty {
          branch = try ctx.validateIdentifierToken(rawBranch, allowSlash: true, allowDot: true)
        } else {
          branch = nil
        }
        let strategy = args["strategy"]?.stringValue ?? "ff-only"
        let strategyFlag: String
        switch strategy {
        case "ff-only": strategyFlag = "--ff-only"
        case "rebase": strategyFlag = "--rebase"
        default:
          throw HostMCPToolError.invalidArgument(
            "Invalid pull strategy '\(strategy)'. Expected 'ff-only' or 'rebase'.")
        }

        var gitArgs = ["pull", strategyFlag, "--", remote]
        if let branch { gitArgs.append(branch) }

        let out = try ctx.runHostProcess(
          executable: git, arguments: gitArgs, timeoutSeconds: 120,
          extraEnvironment: nonInteractiveGitEnv)
        if out.timedOut {
          throw HostMCPToolError.timedOut(command: "git pull", seconds: 120)
        }
        guard out.exitCode == 0 else {
          throw HostMCPToolError.processFailed(
            command: "git pull", exitCode: out.exitCode,
            stderr: scrubRemoteCredentials(out.combinedText))
        }
        let text = scrubRemoteCredentials(out.combinedText).trimmingCharacters(
          in: .whitespacesAndNewlines)
        return .text(
          text.isEmpty ? "Pulled from '\(remote)' successfully." : text,
          summary: "Pulled \(remote)\(branch.map { "/\($0)" } ?? "") (\(strategy))")
      }
    )
  }

  // MARK: - git_push

  private static func gitPushTool() -> HostMCPToolDefinition {
    HostMCPToolDefinition(
      pack: .git,
      name: "git_push",
      description:
        "Push commits to a git remote using host macOS SSH/keychain credentials. Raw --force is rejected; use forceWithLease only when required.",
      inputSchema: [
        "type": "object",
        "properties": [
          "remote": [
            "type": "string",
            "description": "Remote name (default: 'origin').",
          ],
          "branch": [
            "type": "string",
            "description": "Optional branch ref to push.",
          ],
          "setUpstream": [
            "type": "boolean",
            "description": "Set upstream tracking reference (-u).",
          ],
          "forceWithLease": [
            "type": "boolean",
            "description": "Use --force-with-lease instead of normal push (destructive).",
          ],
        ],
        "additionalProperties": false,
      ],
      annotations: HostMCPToolAnnotation(
        readOnlyHint: false, destructiveHint: false, idempotentHint: false, openWorldHint: true),
      handler: { ctx, args in
        if args["force"]?.boolValue == true {
          throw HostMCPToolError.invalidArgument(
            "Raw '--force' push is forbidden. Use 'forceWithLease: true' if lease-checked force push is required."
          )
        }
        let git = try gitExecutable(ctx)
        let rawRemote = args["remote"]?.stringValue ?? "origin"
        let remote = try ctx.validateIdentifierToken(rawRemote, allowSlash: false, allowDot: true)
        let branch: String?
        if let rawBranch = args["branch"]?.stringValue, !rawBranch.isEmpty {
          branch = try ctx.validateIdentifierToken(rawBranch, allowSlash: true, allowDot: true)
        } else {
          branch = nil
        }
        let setUpstream = args["setUpstream"]?.boolValue ?? false
        let forceWithLease = args["forceWithLease"]?.boolValue ?? false

        var gitArgs = ["push"]
        if setUpstream { gitArgs.append("-u") }
        if forceWithLease { gitArgs.append("--force-with-lease") }
        gitArgs.append(contentsOf: ["--", remote])
        if let branch { gitArgs.append(branch) }

        let out = try ctx.runHostProcess(
          executable: git, arguments: gitArgs, timeoutSeconds: 120,
          extraEnvironment: nonInteractiveGitEnv)
        if out.timedOut {
          throw HostMCPToolError.timedOut(command: "git push", seconds: 120)
        }
        guard out.exitCode == 0 else {
          throw HostMCPToolError.processFailed(
            command: "git push", exitCode: out.exitCode,
            stderr: scrubRemoteCredentials(out.combinedText))
        }
        let text = scrubRemoteCredentials(out.combinedText).trimmingCharacters(
          in: .whitespacesAndNewlines)
        return .text(
          text.isEmpty ? "Pushed to '\(remote)' successfully." : text,
          summary: "Pushed to \(remote)\(branch.map { "/\($0)" } ?? "")")
      }
    )
  }

  // MARK: - git_commit_signed

  private static func gitCommitSignedTool() -> HostMCPToolDefinition {
    HostMCPToolDefinition(
      pack: .git,
      name: "git_commit_signed",
      description:
        "Create a git commit on the host using macOS GPG/SSH signing keys.",
      inputSchema: [
        "type": "object",
        "properties": [
          "message": [
            "type": "string",
            "description": "Commit message.",
          ],
          "sign": [
            "type": "boolean",
            "description": "Pass -S to sign the commit (default: true).",
          ],
          "amend": [
            "type": "boolean",
            "description": "Amend the previous commit (default: false).",
          ],
        ],
        "required": ["message"],
        "additionalProperties": false,
      ],
      annotations: HostMCPToolAnnotation(
        readOnlyHint: false, destructiveHint: false, idempotentHint: false, openWorldHint: false),
      handler: { ctx, args in
        guard let message = args["message"]?.stringValue,
          !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
          !message.contains("\0")
        else {
          throw HostMCPToolError.invalidArgument("'message' must be a non-empty string.")
        }
        let sign = args["sign"]?.boolValue ?? true
        let amend = args["amend"]?.boolValue ?? false

        let git = try gitExecutable(ctx)
        var gitArgs = ["commit"]
        if sign { gitArgs.append("-S") }
        if amend { gitArgs.append("--amend") }
        gitArgs.append(contentsOf: ["-m", message])

        let out = try ctx.runHostProcess(
          executable: git, arguments: gitArgs, timeoutSeconds: 60,
          extraEnvironment: nonInteractiveGitEnv)
        if out.timedOut {
          throw HostMCPToolError.timedOut(command: "git commit", seconds: 60)
        }
        guard out.exitCode == 0 else {
          throw HostMCPToolError.processFailed(
            command: "git commit", exitCode: out.exitCode, stderr: out.combinedText)
        }
        let text = out.combinedText.trimmingCharacters(in: .whitespacesAndNewlines)
        return .text(
          text.isEmpty ? "Commit created successfully." : text,
          summary: sign ? "Created signed commit" : "Created commit")
      }
    )
  }

  // MARK: - gh_pr_view

  private static func ghPRViewTool() -> HostMCPToolDefinition {
    HostMCPToolDefinition(
      pack: .git,
      name: "gh_pr_view",
      description:
        "View a specific GitHub pull request by number or list recent open pull requests using host 'gh' auth.",
      inputSchema: [
        "type": "object",
        "properties": [
          "number": [
            "type": "integer",
            "description": "Optional pull request number. If omitted, lists up to 10 open PRs.",
          ]
        ],
        "additionalProperties": false,
      ],
      annotations: HostMCPToolAnnotation(
        readOnlyHint: true, destructiveHint: false, idempotentHint: true, openWorldHint: true),
      handler: { ctx, args in
        let gh = try ghExecutable(ctx)
        let ghArgs: [String]
        let summaryLabel: String
        if let number = args["number"]?.intValue {
          guard number > 0 else {
            throw HostMCPToolError.invalidArgument("'number' must be a positive integer.")
          }
          ghArgs = [
            "pr", "view", "\(number)", "--json",
            "number,title,state,author,url,baseRefName,headRefName,body,isDraft,mergeable,reviewDecision,statusCheckRollup",
          ]
          summaryLabel = "Viewed PR #\(number)"
        } else {
          ghArgs = [
            "pr", "list", "--limit", "10", "--json",
            "number,title,state,author,url,baseRefName,headRefName,isDraft",
          ]
          summaryLabel = "Listed open PRs"
        }

        let out = try ctx.runHostProcess(executable: gh, arguments: ghArgs, timeoutSeconds: 45)
        if out.timedOut {
          throw HostMCPToolError.timedOut(command: "gh pr", seconds: 45)
        }
        guard out.exitCode == 0 else {
          throw HostMCPToolError.processFailed(
            command: "gh pr", exitCode: out.exitCode, stderr: out.combinedText)
        }
        return .text(out.stdoutText, summary: summaryLabel)
      }
    )
  }

  // MARK: - gh_pr_create

  private static func ghPRCreateTool() -> HostMCPToolDefinition {
    HostMCPToolDefinition(
      pack: .git,
      name: "gh_pr_create",
      description: "Create a GitHub pull request using host 'gh' authentication.",
      inputSchema: [
        "type": "object",
        "properties": [
          "title": ["type": "string", "description": "Pull request title."],
          "body": ["type": "string", "description": "Pull request body (Markdown)."],
          "base": ["type": "string", "description": "Optional base branch name."],
          "draft": ["type": "boolean", "description": "Create as a draft PR (default: false)."],
        ],
        "required": ["title", "body"],
        "additionalProperties": false,
      ],
      annotations: HostMCPToolAnnotation(
        readOnlyHint: false, destructiveHint: false, idempotentHint: false, openWorldHint: true),
      handler: { ctx, args in
        guard let title = args["title"]?.stringValue,
          !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
          !title.contains("\0")
        else {
          throw HostMCPToolError.invalidArgument("'title' must be a non-empty string.")
        }
        guard let body = args["body"]?.stringValue, !body.contains("\0") else {
          throw HostMCPToolError.invalidArgument("'body' must be a string.")
        }
        let draft = args["draft"]?.boolValue ?? false

        let gh = try ghExecutable(ctx)
        var ghArgs = ["pr", "create", "--title", title, "--body", body]
        if let rawBase = args["base"]?.stringValue, !rawBase.isEmpty {
          let base = try ctx.validateIdentifierToken(rawBase, allowSlash: true, allowDot: true)
          ghArgs.append(contentsOf: ["--base", base])
        }
        if draft { ghArgs.append("--draft") }

        let out = try ctx.runHostProcess(executable: gh, arguments: ghArgs, timeoutSeconds: 60)
        if out.timedOut {
          throw HostMCPToolError.timedOut(command: "gh pr create", seconds: 60)
        }
        guard out.exitCode == 0 else {
          throw HostMCPToolError.processFailed(
            command: "gh pr create", exitCode: out.exitCode, stderr: out.combinedText)
        }
        let text = out.combinedText.trimmingCharacters(in: .whitespacesAndNewlines)
        return .text(text, summary: "Created PR: \(title)")
      }
    )
  }
}
