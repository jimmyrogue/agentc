import Foundation

/// Works out what a `git push` would change, asks the user when that is hard to undo, and then
/// pushes exactly the commits that were shown, whatever happens in the project meanwhile.
enum GitPush {
  struct Plan {
    /// Nil when there is nothing to push or Git refused. `preview` then explains which.
    var arguments: [String]?
    var preview: HostProcessOutput
    /// Branches to track afterwards (`git push -u`).
    var upstreams: [(branch: String, upstream: String)] = []
  }

  private struct Update {
    let flag: Character
    let source: String
    let ref: String
    var commit = ""
    var old: String?
  }

  static let declined = HostMCPToolError.executionFailed(
    "The user chose not to push. Nothing was pushed. Don't try another way; ask them what to do.")

  /// `arguments` are those after "push".
  static func plan(
    _ arguments: [String], in repository: ProjectGitRepository, timeoutSeconds: TimeInterval,
    ask: (String) -> Bool
  ) throws -> Plan {
    let options = arguments.prefix { $0 != "--" }.filter { $0.hasPrefix("-") }
    let names = arguments.filter { !$0.hasPrefix("-") }
    guard let remote = names.first else {
      throw HostMCPToolError.invalidArgument(
        "Name the remote, for example 'git push origin topic'.")
    }
    func git(_ arguments: [String]) throws -> HostProcessOutput {
      let output = try repository.run(
        arguments, timeoutSeconds: timeoutSeconds, stopsWhenCancelled: true)
      guard !output.timedOut else {
        throw HostMCPToolError.timedOut(
          command: "git \(arguments[0])", seconds: Int(timeoutSeconds))
      }
      return output
    }
    func line(_ arguments: [String]) throws -> String? {
      let output = try git(arguments)
      let text = output.stdoutText.trimmingCharacters(in: .whitespacesAndNewlines)
      return output.exitCode == 0 && !text.isEmpty ? text : nil
    }

    // --no-verify, because hooks also run in a dry run and the LFS one uploads files.
    let quiet: Set<String> = ["-q", "--quiet", "-v", "--verbose"]
    let preview = try git(
      ["push", "--dry-run", "--no-verify", "--porcelain"] + arguments.filter { !quiet.contains($0) }
    )
    let onlyPreview = options.contains("--dry-run") || options.contains("-n")
    guard preview.exitCode == 0, !preview.truncated, !onlyPreview else {
      return Plan(preview: preview)
    }
    var updates = preview.stdoutText.split(separator: "\n").compactMap { row -> Update? in
      let fields = row.split(separator: "\t", omittingEmptySubsequences: false)
      guard fields.count >= 3, let flag = fields[0].first, fields[0].count == 1,
        let colon = fields[1].lastIndex(of: ":")
      else { return nil }
      return Update(
        flag: flag, source: String(fields[1][..<colon]),
        ref: String(fields[1][fields[1].index(after: colon)...]))
    }
    var upstreams: [(branch: String, upstream: String)] = []
    if options.contains("-u") || options.contains("--set-upstream") {
      for update in updates where update.flag != "-" {
        let source =
          update.source == "HEAD" ? try line(["symbolic-ref", "--quiet", "HEAD"]) : update.source
        guard let source, source.hasPrefix("refs/heads/"), update.ref.hasPrefix("refs/heads/")
        else { continue }
        upstreams.append(
          (
            String(source.dropFirst("refs/heads/".count)),
            "\(remote)/\(update.ref.dropFirst("refs/heads/".count))"
          ))
      }
    }
    updates.removeAll { $0.flag == "=" }
    guard !updates.isEmpty else { return Plan(preview: preview, upstreams: upstreams) }

    // What the remote has now, straight from the remote.
    let addresses =
      try line(["remote", "get-url", "--push", "--all", remote])?
      .split(separator: "\n").map(String.init) ?? [remote]
    guard addresses.count == 1 else {
      throw HostMCPToolError.executionFailed(
        "'\(remote)' pushes to \(addresses.count) addresses at once. Use a remote with only one.")
    }
    let fetchAddress = try line(["remote", "get-url", remote]) ?? remote
    let source = fetchAddress == addresses[0] ? remote : addresses[0]
    let listing = try git(["ls-remote", "--symref", "--", source, "HEAD"] + updates.map(\.ref))
    guard listing.exitCode == 0 else { return Plan(preview: listing) }
    var remoteRefs: [String: String] = [:]
    var protected: Set<String> = ["refs/heads/main", "refs/heads/master"]
    for row in listing.stdoutText.split(separator: "\n") {
      let fields = row.split(separator: "\t").map(String.init)
      guard fields.count == 2 else { continue }
      if fields[0].hasPrefix("ref: "), fields[1] == "HEAD" {
        protected.insert(String(fields[0].dropFirst(5)))
      } else {
        remoteRefs[fields[1]] = fields[0]
      }
    }

    let address = displayAddress(addresses[0])
    var questions: [String] = []
    var pinned: [String] = []
    var leases: [String] = []
    for index in updates.indices {
      updates[index].old = remoteRefs[updates[index].ref]
      if updates[index].flag != "-" {
        guard let commit = try line(["rev-parse", "--verify", "--quiet", updates[index].source])
        else { throw HostMCPToolError.executionFailed("Can't find '\(updates[index].source)'.") }
        updates[index].commit = commit
      }
      let update = updates[index]
      pinned.append("\(update.commit):\(update.ref)")
      if update.flag == "+" || update.flag == "-" {
        leases.append("--force-with-lease=\(update.ref):\(update.old ?? "")")
      }
      if let question = try question(
        for: update, protected: protected, address: address, line: line)
      {
        questions.append(question)
      }
    }
    if !questions.isEmpty, !ask(questions.joined(separator: "\n\n")) { throw declined }

    let kept = options.filter {
      quiet.contains($0) || ["--atomic", "--no-verify", "--porcelain"].contains($0)
    }
    return Plan(
      arguments: ["push", "--no-follow-tags"] + kept + leases + ["--", remote] + pinned,
      preview: preview,
      upstreams: upstreams)
  }

  /// Nil when the update is an ordinary one that needs no question.
  private static func question(
    for update: Update, protected: Set<String>, address: String,
    line: ([String]) throws -> String?
  ) throws -> String? {
    let isBranch = update.ref.hasPrefix("refs/heads/")
    let name = printable(
      isBranch
        ? String(update.ref.dropFirst("refs/heads/".count))
        : update.ref.hasPrefix("refs/tags/")
          ? "tag \(update.ref.dropFirst("refs/tags/".count))" : update.ref)
    if update.flag == "-" { return "Delete \(name) from \(address)?" }

    // The remote's commit may not be in this project, and then nothing can be counted.
    let range =
      update.old.map { ["\($0)..\(update.commit)"] } ?? [update.commit, "--not", "--remotes"]
    let count = try line(["rev-list", "--count"] + range).flatMap { Int($0) }
    let commits =
      switch count {
      case nil, 0: "commit \(update.commit.prefix(7))"
      case 1: "1 commit"
      case let count?: "\(count) commits"
      }
    let title: String
    if update.flag == "+" {
      title =
        "Overwrite \(name) on \(address) with \(commits)? Commits that are only there are lost."
    } else if !isBranch {
      return "Push \(name) to \(address)?"
    } else if protected.contains(update.ref) {
      title = "Push \(commits) to \(name) on \(address)?"
    } else {
      return nil
    }
    let shown = 8
    guard let count, count > 0,
      let log = try line(["log", "--no-color", "--format=%h %s", "--max-count=\(shown)"] + range)
    else { return title }
    var rows = log.split(separator: "\n").map { "  \(printable(String($0)))" }
    if count > shown { rows.append("  and \(count - shown) more") }
    return "\(title)\n\n\(rows.joined(separator: "\n"))"
  }

  /// Names and commit messages are written by the agent. They must not be able to restyle or
  /// add lines to the question.
  static func printable(_ text: String) -> String {
    let clean = String(
      String.UnicodeScalarView(
        text.unicodeScalars.map {
          switch $0.properties.generalCategory {
          case .control, .format, .lineSeparator, .paragraphSeparator, .surrogate, .privateUse: " "
          default: $0
          }
        }))
    return clean.count > 100 ? "\(clean.prefix(99))…" : clean
  }

  private static func displayAddress(_ url: String) -> String {
    var text = GitCapabilityPack.scrubRemoteCredentials(url).replacingOccurrences(
      of: "***@", with: "")
    if let scheme = text.range(of: "://") { text = String(text[scheme.upperBound...]) }
    if text.hasSuffix(".git") { text.removeLast(4) }
    return printable(text)
  }
}
