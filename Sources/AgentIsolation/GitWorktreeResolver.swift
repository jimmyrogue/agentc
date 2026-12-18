#if canImport(FoundationEssentials)
  import FoundationEssentials
#else
  import Foundation
#endif

/// Detects linked git worktrees (and git submodules) whose `.git` file points to
/// a git directory outside the mounted workspace, and computes a safe container
/// mount for that common git directory so git operations work seamlessly inside
/// the container without exposing the main repository's working tree.
public enum GitWorktreeResolver {
  private static let maxGitPointerBytes = 4096

  /// Returns `true` when `<canonicalRoot>/.git` is a regular `gitdir:` pointer file
  /// pointing to an absolute host path starting with `/`.
  public static func hasAbsoluteHostGitPointer(at canonicalRoot: URL) -> Bool {
    let dotGitPath = canonicalRoot.appendingPathComponent(".git").path
    guard let rawGitDir = readGitDirPointer(atPath: dotGitPath) else {
      return false
    }
    return rawGitDir.hasPrefix("/")
  }

  /// Resolve automatic mounts for an external git common directory, if needed.
  ///
  /// When a mount is returned and `<commonGitDir>/hooks` exists, a read-only
  /// overlay mount for `hooks` is also returned so container workloads cannot
  /// plant hooks that would later execute on the host.
  ///
  /// Returns an empty array when:
  /// - `.git` is excluded via `excludedFolders`
  /// - `<root>/.git` is absent, a directory, a symlink, or not a valid `gitdir:` file
  /// - the target git directory does not look like a valid git repository (`HEAD` + `objects`)
  /// - the common git directory already lives inside the mounted root
  /// - the resolved container destination would collide with a reserved path, the root,
  ///   or an existing mount
  static func resolveMounts(
    canonicalRoot: URL,
    rootContainerPath: String,
    excludedFolders: [String],
    existingMounts: [ContainerConfiguration.Mount]
  ) -> [ContainerConfiguration.Mount] {
    if isGitExcluded(excludedFolders) {
      return []
    }

    let dotGitPath = canonicalRoot.appendingPathComponent(".git").path
    guard let rawGitDir = readGitDirPointer(atPath: dotGitPath) else {
      return []
    }

    let lexicalHostGitDir: String
    if rawGitDir.hasPrefix("/") {
      lexicalHostGitDir = AgentIsolationPathUtils.lexicallyStandardizedAbsolutePath(rawGitDir)
    } else {
      guard
        let resolved = resolveRelativePath(
          base: canonicalRoot.path,
          relative: rawGitDir
        )
      else {
        return []
      }
      lexicalHostGitDir = resolved
    }

    guard isExistingDirectory(lexicalHostGitDir),
      FileManager.default.fileExists(atPath: "\(lexicalHostGitDir)/HEAD")
    else {
      return []
    }

    let rawCommonDir = readCommonDirPointer(atPath: "\(lexicalHostGitDir)/commondir")
    let lexicalHostCommonDir: String
    if let rawCommonDir {
      if rawCommonDir.hasPrefix("/") {
        lexicalHostCommonDir = AgentIsolationPathUtils.lexicallyStandardizedAbsolutePath(
          rawCommonDir)
      } else {
        guard
          let resolved = resolveRelativePath(
            base: lexicalHostGitDir,
            relative: rawCommonDir
          )
        else {
          return []
        }
        lexicalHostCommonDir = resolved
      }
    } else {
      lexicalHostCommonDir = lexicalHostGitDir
    }

    guard isValidGitCommonDirectory(lexicalHostCommonDir) else {
      return []
    }

    let canonicalHostCommonDir = AgentIsolationPathUtils.resolveSymlinksWithPlatformConsiderations(
      URL(fileURLWithPath: lexicalHostCommonDir)
    ).path

    // Already inside the mounted root — no extra mount needed.
    if isSameOrDescendant(canonicalHostCommonDir, of: canonicalRoot.path) {
      return []
    }

    // Compute the destination path inside the container so git can follow `.git`
    // (and `commondir`) without rewriting any host files.
    let containerGitDir: String
    if rawGitDir.hasPrefix("/") {
      containerGitDir = AgentIsolationPathUtils.lexicallyStandardizedAbsolutePath(rawGitDir)
    } else {
      guard
        let resolved = resolveRelativePath(
          base: rootContainerPath,
          relative: rawGitDir
        )
      else {
        return []
      }
      containerGitDir = resolved
    }

    let containerCommonDir: String
    if let rawCommonDir {
      if rawCommonDir.hasPrefix("/") {
        containerCommonDir = AgentIsolationPathUtils.lexicallyStandardizedAbsolutePath(
          rawCommonDir)
      } else {
        guard
          let resolved = resolveRelativePath(
            base: containerGitDir,
            relative: rawCommonDir
          )
        else {
          return []
        }
        containerCommonDir = resolved
      }
    } else {
      containerCommonDir = containerGitDir
    }

    // Safety & collision checks.
    guard !AgentIsolationPathUtils.isReservedHostMountDestination(containerCommonDir) else {
      return []
    }
    guard
      !isSameOrDescendant(containerCommonDir, of: rootContainerPath),
      !isSameOrDescendant(rootContainerPath, of: containerCommonDir)
    else {
      return []
    }

    // Avoid duplicating, covering, or conflicting with existing mounts.
    for mount in existingMounts {
      let existingDest = AgentIsolationPathUtils.lexicallyStandardizedAbsolutePath(
        mount.containerPath)
      if existingDest == containerCommonDir
        || isSameOrDescendant(existingDest, of: containerCommonDir)
      {
        return []
      }
      if isSameOrDescendant(containerCommonDir, of: existingDest), !mount.isReadOnly {
        let existingHost = AgentIsolationPathUtils.resolveSymlinksWithPlatformConsiderations(
          URL(fileURLWithPath: mount.hostPath)
        ).path
        if isSameOrDescendant(canonicalHostCommonDir, of: existingHost) {
          return []
        }
      }
    }

    var result: [ContainerConfiguration.Mount] = [
      ContainerConfiguration.Mount(
        hostPath: canonicalHostCommonDir,
        containerPath: containerCommonDir,
        isReadOnly: false
      )
    ]

    // Protect host-side git hooks from modification inside the container.
    let hooksHostPath = "\(canonicalHostCommonDir)/hooks"
    if isExistingDirectory(hooksHostPath) {
      let canonicalHooksHost = AgentIsolationPathUtils.resolveSymlinksWithPlatformConsiderations(
        URL(fileURLWithPath: hooksHostPath)
      ).path
      result.append(
        ContainerConfiguration.Mount(
          hostPath: canonicalHooksHost,
          containerPath: "\(containerCommonDir)/hooks",
          isReadOnly: true
        )
      )
    }

    return result
  }

  private static func isGitExcluded(_ excludedFolders: [String]) -> Bool {
    for rawFolder in excludedFolders {
      guard !rawFolder.contains("\0") else { continue }
      let components = rawFolder
        .trimmingCharacters(in: .init(charactersIn: "/"))
        .split(separator: "/", omittingEmptySubsequences: true)
      if components == [".git"] {
        return true
      }
    }
    return false
  }

  private static func readGitDirPointer(atPath path: String) -> String? {
    guard let line = readFirstLineOfRegularFile(atPath: path) else {
      return nil
    }
    guard line.hasPrefix("gitdir:") else {
      return nil
    }
    let value = String(line.dropFirst("gitdir:".count))
      .trimmingCharacters(in: .whitespacesAndNewlines)
    guard !value.isEmpty, !value.contains("\0") else {
      return nil
    }
    return value
  }

  private static func readCommonDirPointer(atPath path: String) -> String? {
    guard let line = readFirstLineOfRegularFile(atPath: path) else {
      return nil
    }
    let value = line.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !value.isEmpty, !value.contains("\0") else {
      return nil
    }
    return value
  }

  private static func readFirstLineOfRegularFile(atPath path: String) -> String? {
    guard let attrs = try? FileManager.default.attributesOfItem(atPath: path),
      let fileType = attrs[.type] as? FileAttributeType,
      fileType == .typeRegular,
      let size = attrs[.size] as? NSNumber,
      size.intValue > 0,
      size.intValue <= maxGitPointerBytes
    else {
      return nil
    }
    guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
      let content = String(data: data, encoding: .utf8)
    else {
      return nil
    }
    let firstLine = content.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
      .first
      .map { String($0).trimmingCharacters(in: .newlines) }
    return firstLine
  }

  private static func isExistingDirectory(_ path: String) -> Bool {
    var isDir: ObjCBool = false
    return FileManager.default.fileExists(atPath: path, isDirectory: &isDir) && isDir.boolValue
  }

  private static func isValidGitCommonDirectory(_ path: String) -> Bool {
    guard isExistingDirectory(path) else { return false }
    let hasHead = FileManager.default.fileExists(atPath: "\(path)/HEAD")
    let hasObjects = isExistingDirectory("\(path)/objects")
    return hasHead && hasObjects
  }

  private static func isSameOrDescendant(_ path: String, of ancestor: String) -> Bool {
    if path == ancestor { return true }
    if ancestor == "/" { return path.hasPrefix("/") }
    return path.hasPrefix(ancestor + "/")
  }

  /// Resolve a relative path against an absolute base path, failing if `..`
  /// traverses above the filesystem root (which would silently truncate depth).
  private static func resolveRelativePath(base: String, relative: String) -> String? {
    var components = base.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
    for component in relative.split(separator: "/", omittingEmptySubsequences: true) {
      switch component {
      case ".":
        continue
      case "..":
        guard !components.isEmpty else { return nil }
        components.removeLast()
      default:
        components.append(String(component))
      }
    }
    return components.isEmpty ? "/" : "/" + components.joined(separator: "/")
  }
}
