import Foundation

/// Runs tasks that block their thread, such as waiting for the user or for a command to finish,
/// on threads of their own. Swift's shared pool has only one thread per core, so blocking those
/// would hold up unrelated work in the app. A dispatch queue is not enough: on Linux it draws
/// from the same few threads.
final class BlockingExecutor: TaskExecutor {
  static let shared = BlockingExecutor()

  func enqueue(_ job: consuming ExecutorJob) {
    let job = UnownedJob(job)
    Thread.detachNewThread { job.runSynchronously(on: self.asUnownedTaskExecutor()) }
  }
}
