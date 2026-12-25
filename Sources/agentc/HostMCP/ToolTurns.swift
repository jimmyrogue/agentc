import Foundation
import Synchronization

/// Tool calls run side by side. The few that would get in each other's way take turns by name,
/// for example two fetches in one project.
enum ToolTurns {
  private static let taken = Mutex<Set<String>>([])

  static let cancelled = HostMCPToolError.executionFailed("The call was cancelled.")

  /// Blocks until no other call holds `name`. Throws without running `body` if the call is
  /// cancelled first.
  static func take<T>(
    _ name: String, isCancelled: () -> Bool = { Task.isCancelled }, _ body: () throws -> T
  ) throws -> T {
    while true {
      if isCancelled() { throw cancelled }
      if taken.withLock({ $0.insert(name).inserted }) { break }
      usleep(50_000)
    }
    defer { taken.withLock { _ = $0.remove(name) } }
    return try body()
  }
}
