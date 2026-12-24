import Dispatch

/// Runs tasks that block their thread, such as waiting for the user or for a command to finish,
/// on threads of their own. Swift's shared pool has only one thread per core, so blocking those
/// would hold up unrelated work in the app.
final class BlockingExecutor: TaskExecutor {
  static let shared = BlockingExecutor()

  private let queue = DispatchQueue(label: "agentc.blocking", attributes: .concurrent)

  func enqueue(_ job: consuming ExecutorJob) {
    let job = UnownedJob(job)
    queue.async { job.runSynchronously(on: self.asUnownedTaskExecutor()) }
  }
}
