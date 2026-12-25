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
          searchStart =
            result.index(afterScheme, offsetBy: 4, limitedBy: result.endIndex) ?? result.endIndex
        } else {
          searchStart = tokenEnd
        }
      }
    }
    return result
  }

  private static func gitExecutable(_ ctx: HostMCPToolContext) throws -> String {
    guard let path = ctx.resolveExecutable("git") else {
      throw HostMCPToolError.toolUnavailable("'git' executable was not found.")
    }
    return path
  }

  private static func ghExecutable(_ ctx: HostMCPToolContext) throws -> String {
    guard let path = ctx.resolveExecutable("gh") else {
      throw HostMCPToolError.toolUnavailable("GitHub CLI 'gh' is not installed.")
    }
    return path
  }

  /// Which of the project's files a command may update besides refs and objects.
  private enum Saves {
    case nothing
    case history
    case historyAndWorkingTree
  }

  /// Runs Git, or `gh` when given, without trusting the project's own Git settings.
  /// See `ProjectGitRepository`.
  private static func run(
    _ ctx: HostMCPToolContext, gh: String? = nil, _ arguments: [String], label: String,
    directory: String? = nil, timeoutSeconds: Int, saves: Saves, hooks: [String] = []
  ) throws -> (output: HostProcessOutput, note: String) {
    let body = {
      try runNow(
        ctx, gh: gh, arguments, label: label, directory: directory,
        timeoutSeconds: timeoutSeconds, saves: saves, hooks: hooks)
    }
    // Two commands that save the same files, such as two fetches, would find that the other
    // changed the project. The rest must not take a turn, because they can run for long:
    // `git push` may wait for the user, and `gh run watch` for a build.
    guard gh == nil, saves != .nothing, arguments.first != "push" else { return try body() }
    return try ToolTurns.take("git:\(ctx.workspacePath)", body)
  }

  private static func runNow(
    _ ctx: HostMCPToolContext, gh: String?, _ arguments: [String], label: String,
    directory: String?, timeoutSeconds: Int, saves: Saves, hooks: [String]
  ) throws -> (output: HostProcessOutput, note: String) {
    try ProjectGitRepository.with(ctx, git: gitExecutable(ctx), directory: directory) {
      guard let repository = $0 else {
        guard let gh else { throw noRepository }
        // `gh` also works outside a repository. This keeps the Git it starts from finding one
        // that appears after the check.
        let output = try ctx.runHostProcess(
          executable: gh, arguments: arguments, cwd: directory,
          timeoutSeconds: TimeInterval(timeoutSeconds),
          extraEnvironment: ["GIT_DIR": "/dev/null"])
        if output.timedOut {
          throw HostMCPToolError.timedOut(command: label, seconds: timeoutSeconds)
        }
        return (output, "")
      }
      var notes: [String] = []
      let output: HostProcessOutput
      if gh == nil, arguments.first == "push" {
        let plan = try GitPush.plan(
          Array(arguments.dropFirst()), in: repository,
          timeoutSeconds: TimeInterval(timeoutSeconds), ask: ctx.askUser)
        output =
          try plan.arguments.map {
            try repository.run(
              $0, timeoutSeconds: TimeInterval(timeoutSeconds), stopsWhenCancelled: true)
          } ?? plan.preview
        if output.exitCode == 0 {
          for (branch, upstream) in plan.upstreams {
            let result = try repository.run(
              ["branch", "--set-upstream-to=\(upstream)", branch], timeoutSeconds: 15)
            if result.exitCode != 0 {
              notes.append("\(branch) could not be set to track \(upstream).")
            }
          }
        }
      } else {
        output = try repository.run(
          executable: gh, arguments, timeoutSeconds: TimeInterval(timeoutSeconds),
          stopsWhenCancelled: true)
      }
      if saves == .historyAndWorkingTree, try repository.undoUnfinishedRebase() {
        notes.append(
          "The rebase stopped and was undone. The new commits are fetched, so rebase with your "
            + "own git to resolve conflicts.")
      }
      if saves != .nothing {
        try repository.copyBack(includingIndex: saves == .historyAndWorkingTree)
      }
      if output.timedOut {
        throw HostMCPToolError.timedOut(command: label, seconds: timeoutSeconds)
      }
      if output.exitCode != 0, !repository.ignoredSettings.isEmpty {
        notes.append(
          "These project Git settings were ignored because they can run programs or redirect "
            + "traffic: \(repository.ignoredSettings.joined(separator: ", ")). If they are needed, "
            + "ask the user to add them to their global Git settings.")
      }
      let skipped = output.exitCode == 0 ? repository.skippedHooks(hooks) : []
      if !skipped.isEmpty {
        notes.append(
          "Project hooks did not run: \(skipped.joined(separator: ", ")). Run their checks "
            + "yourself if the project relies on them.")
      }
      return (output, notes.map { "\nNote: \($0)" }.joined())
    }
  }

  private static let noRepository = HostMCPToolError.executionFailed(
    "This folder is not in a Git repository.")

  /// Runs a Git command and returns its text, or throws when it fails.
  private static func runGit(
    _ ctx: HostMCPToolContext, _ arguments: [String], timeoutSeconds: Int, saves: Saves,
    hooks: [String] = []
  ) throws -> String {
    let label = "git \(arguments[0])"
    let (output, note) = try run(
      ctx, arguments, label: label, timeoutSeconds: timeoutSeconds, saves: saves, hooks: hooks)
    let text = scrubRemoteCredentials(output.combinedText + note)
      .trimmingCharacters(in: .whitespacesAndNewlines)
    guard output.exitCode == 0 else {
      throw HostMCPToolError.processFailed(
        command: label, exitCode: output.exitCode, stderr: text)
    }
    return text
  }

  // MARK: - run_command

  /// Options `run_command` accepts for each Git command. Git also accepts shortened option
  /// names, so this lists what is allowed instead of what is dangerous.
  private static let commandOptions: [String: Set<String>] = [
    "fetch": [
      "--all", "--prune", "-p", "--prune-tags", "-P", "--tags", "-t", "--no-tags", "-n",
      "--force", "-f", "--depth", "--unshallow", "--atomic", "--dry-run", "--verbose", "-v",
      "--quiet", "-q",
    ],
    "pull": [
      "--ff-only", "--rebase", "--prune", "-p", "--tags", "-t", "--verbose", "-v", "--quiet", "-q",
    ],
    "push": [
      "--set-upstream", "-u", "--tags", "--follow-tags", "--all", "--delete", "-d", "--force",
      "-f", "--force-with-lease", "--atomic", "--dry-run", "-n", "--no-verify", "--porcelain",
      "--verbose", "-v", "--quiet", "-q",
    ],
    "ls-remote": [
      "--heads", "--branches", "-b", "--tags", "-t", "--refs", "--symref", "--exit-code", "--sort",
      "--quiet", "-q",
    ],
  ]

  /// These ask the user themselves, and only when a push is hard to undo. An earlier approval
  /// must never stand in for that question. See `GitPush`.
  static func asksUserItself(tool: HostMCPToolDefinition, executable: String?, arguments: [String])
    -> Bool
  {
    if tool.packName == HostMCPPack.git.rawValue, tool.name == "git_push" { return true }
    return executable?.lowercased() == "git" && arguments.first == "push"
  }

  static func isGitTool(_ executable: String) -> Bool {
    ["git", "gh"].contains(executable.lowercased())
  }

  /// Rejects Git arguments that could run programs or change settings. Local work is left to
  /// the agent's own Git, which sees the same repository.
  static func validateCommand(_ executable: String, _ arguments: [String]) throws {
    guard executable.lowercased() == "git" else { return }
    guard let command = arguments.first, let options = commandOptions[command] else {
      throw HostMCPToolError.invalidArgument(
        "Only \(commandOptions.keys.sorted().map { "'git \($0)'" }.joined(separator: ", ")) can run "
          + "through this tool. Use your own git for everything else: it works on the same "
          + "repository. To clone, use 'git init' and 'git remote add', then fetch here.")
    }
    for argument in arguments.dropFirst() where argument.hasPrefix("-") && argument != "--" {
      let name =
        argument.hasPrefix("--")
        ? String(argument.prefix(while: { $0 != "=" })) : argument
      guard options.contains(name) else {
        throw HostMCPToolError.invalidArgument(
          "'\(name)' is not available for 'git \(command)'. Available options: "
            + "\(options.sorted().joined(separator: " ")).")
      }
    }
    if command == "pull", !arguments.contains("--ff-only"), !arguments.contains("--rebase") {
      throw HostMCPToolError.invalidArgument("'git pull' needs '--ff-only' or '--rebase'.")
    }
  }

  static func runCommand(
    _ ctx: HostMCPToolContext, executable: String, arguments: [String], directory: String?,
    timeoutSeconds: Int
  ) throws -> HostProcessOutput {
    let gh = executable.lowercased() == "gh" ? try ghExecutable(ctx) : nil
    let saves: Saves
    switch arguments.first {
    case _ where gh != nil, "pull": saves = .historyAndWorkingTree
    case "ls-remote": saves = .nothing
    default: saves = .history
    }
    let (output, note) = try run(
      ctx, gh: gh, arguments, label: executable, directory: directory,
      timeoutSeconds: timeoutSeconds, saves: saves,
      hooks: gh == nil && arguments.first == "push" ? ["pre-push"] : [])
    return HostProcessOutput(
      exitCode: output.exitCode, stdout: output.stdout, stderr: output.stderr + Data(note.utf8),
      timedOut: false, truncated: output.truncated)
  }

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
        let (branch, upstream, ahead, behind, scrubbedRemotes, statusText) =
          try ProjectGitRepository.with(ctx, git: gitExecutable(ctx)) {
            guard let repository = $0 else { throw noRepository }
            func git(_ arguments: String...) throws -> HostProcessOutput {
              try repository.run(arguments, timeoutSeconds: 15)
            }
            func trimmed(_ output: HostProcessOutput) -> String {
              output.stdoutText.trimmingCharacters(in: .whitespacesAndNewlines)
            }

            let branchOut = try git("rev-parse", "--abbrev-ref", "HEAD")
            guard branchOut.exitCode == 0 else {
              throw HostMCPToolError.processFailed(
                command: "git rev-parse", exitCode: branchOut.exitCode,
                stderr: branchOut.stderrText)
            }
            let upstreamOut = try git("rev-parse", "--abbrev-ref", "--symbolic-full-name", "@{u}")
            let upstream = upstreamOut.exitCode == 0 ? trimmed(upstreamOut) : nil

            var ahead = 0
            var behind = 0
            if upstream != nil {
              let countsOut = try git("rev-list", "--left-right", "--count", "HEAD...@{u}")
              let parts = trimmed(countsOut).split(whereSeparator: { $0.isWhitespace })
              if countsOut.exitCode == 0, parts.count == 2 {
                ahead = Int(parts[0]) ?? 0
                behind = Int(parts[1]) ?? 0
              }
            }
            return (
              trimmed(branchOut), upstream, ahead, behind,
              scrubRemoteCredentials(trimmed(try git("remote", "-v"))),
              trimmed(try git("status", "--short", "--branch"))
            )
          }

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
        "Fetch commits and refs from a git remote using configured SSH/credential helpers.",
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
        let rawRemote = args["remote"]?.stringValue ?? "origin"
        let remote = try ctx.validateIdentifierToken(rawRemote, allowSlash: false, allowDot: true)
        let prune = args["prune"]?.boolValue ?? false

        var gitArgs = ["fetch"]
        if prune { gitArgs.append("--prune") }
        gitArgs.append(contentsOf: ["--", remote])

        let text = try runGit(ctx, gitArgs, timeoutSeconds: 90, saves: .history)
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
        "Pull updates from a git remote. Defaults to '--ff-only' strategy.",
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

        let text = try runGit(ctx, gitArgs, timeoutSeconds: 120, saves: .historyAndWorkingTree)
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
        "Push commits to a git remote. Ordinary branches are pushed right away. The user is asked first, in a dialog, before changes to the default branch, overwrites, deletions and tags. Raw --force is rejected; use forceWithLease only when required.",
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

        let text = try runGit(
          ctx, gitArgs, timeoutSeconds: 120, saves: .history, hooks: ["pre-push"])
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
        "Create a git commit using configured GPG/SSH signing keys.",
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

        var gitArgs = ["commit"]
        if sign { gitArgs.append("-S") }
        if amend { gitArgs.append("--amend") }
        gitArgs.append(contentsOf: ["-m", message])

        let text = try runGit(
          ctx, gitArgs, timeoutSeconds: 60, saves: .history,
          hooks: ["pre-commit", "prepare-commit-msg", "commit-msg", "post-commit"])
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
        "View a specific GitHub pull request by number or list recent open pull requests via 'gh'.",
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

        let (out, note) = try run(
          ctx, gh: gh, ghArgs, label: "gh pr", timeoutSeconds: 45, saves: .nothing)
        guard out.exitCode == 0 else {
          throw HostMCPToolError.processFailed(
            command: "gh pr", exitCode: out.exitCode, stderr: out.combinedText + note)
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
      description: "Create a GitHub pull request via 'gh'.",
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

        let (out, note) = try run(
          ctx, gh: gh, ghArgs, label: "gh pr create", timeoutSeconds: 60, saves: .history)
        guard out.exitCode == 0 else {
          throw HostMCPToolError.processFailed(
            command: "gh pr create", exitCode: out.exitCode, stderr: out.combinedText + note)
        }
        let text = out.combinedText.trimmingCharacters(in: .whitespacesAndNewlines)
        return .text(text, summary: "Created PR: \(title)")
      }
    )
  }
}
