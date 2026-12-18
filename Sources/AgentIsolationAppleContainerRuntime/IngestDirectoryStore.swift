import Foundation

/// Cleans up abandoned OCI pull staging directories under `<imagestore>/content/ingest`.
///
/// Containerization's `LocalContentStore.ingest` creates a UUID directory per pull and only
/// removes it when the pull completes or cancels cleanly. A killed or crashed pull leaves
/// hundreds of megabytes of partial `.tmp-*` blobs behind permanently.
struct IngestDirectoryStore: Sendable {
  /// Leave any ingest directory alone if it or any file inside it was modified more recently
  /// than this window, so an active pull in another `agentc` process is never disturbed.
  static let defaultStaleAge: TimeInterval = 3600

  let root: URL
  let staleAge: TimeInterval

  init(root: URL, staleAge: TimeInterval = IngestDirectoryStore.defaultStaleAge) {
    self.root = root
    self.staleAge = staleAge
  }

  /// Remove every ingest directory whose newest activity is at least `staleAge` old.
  @discardableResult
  func sweep(now: Date = Date()) -> Int {
    let entries =
      (try? FileManager.default.contentsOfDirectory(
        at: root, includingPropertiesForKeys: [.isDirectoryKey, .contentModificationDateKey])) ?? []
    var removed = 0
    for entry in entries {
      guard (try? entry.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true else {
        continue
      }
      guard let latestModified = latestModificationDate(in: entry) else { continue }
      guard now.timeIntervalSince(latestModified) >= staleAge else { continue }
      guard (try? FileManager.default.removeItem(at: entry)) != nil else { continue }
      removed += 1
    }
    return removed
  }

  private func latestModificationDate(in directory: URL) -> Date? {
    var latest =
      (try? directory.resourceValues(forKeys: [.contentModificationDateKey]))?
      .contentModificationDate
    let children =
      (try? FileManager.default.contentsOfDirectory(
        at: directory, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
    for child in children {
      if let modified =
        (try? child.resourceValues(forKeys: [.contentModificationDateKey]))?
        .contentModificationDate
      {
        if let current = latest {
          if modified > current { latest = modified }
        } else {
          latest = modified
        }
      }
    }
    return latest
  }
}
