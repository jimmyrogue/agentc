import Foundation
import Synchronization

/// The agent program at the other end of one MCP connection. Lets a tool that is running ask
/// the user a yes/no question there (MCP "elicitation"). The answer comes from the program's own
/// dialog and never passes through the model.
final class MCPClient: Sendable {
  enum Answer: Equatable {
    case yes, no
    /// This program can't show questions, so ask somewhere else.
    case unavailable
  }

  private struct State {
    var canAsk = false
    var count = 0
    var outgoing: [JSONValue] = []
    var waitingFor: String?
    var answer: Answer?
  }
  private let state = Mutex(State())

  /// Reads what the program supports from its "initialize" request.
  func initialized(_ params: JSONValue?) {
    let elicitation = params?.objectValue?["capabilities"]?.objectValue?["elicitation"]?.objectValue
    // An empty object is the older way to say that forms are supported.
    let canAsk = elicitation.map { $0.isEmpty || $0["form"] != nil } ?? false
    state.withLock { $0.canAsk = canAsk }
  }

  /// Blocks until the user answers. Giving up counts as "no". Only one question is open at a
  /// time, so this first waits for the others.
  func ask(
    _ message: String, timeoutSeconds: TimeInterval = 600, isCancelled: () -> Bool = { false }
  ) -> Answer {
    var opened: String?
    var hasWaited = false
    while opened == nil {
      let isBusy = state.withLock { state -> Bool in
        guard state.canAsk else { return false }
        guard state.waitingFor == nil else { return true }
        state.count += 1
        let id = "question-\(state.count)"
        opened = id
        state.waitingFor = id
        state.answer = nil
        state.outgoing.append([
          "jsonrpc": "2.0", "id": .string(id), "method": "elicitation/create",
          "params": [
            "message": .string(message),
            "requestedSchema": ["type": "object", "properties": [:]],
          ],
        ])
        return false
      }
      if opened != nil { break }
      // If the program went away meanwhile, nobody is left to answer.
      guard isBusy else { return hasWaited ? .no : .unavailable }
      if isCancelled() || Task.isCancelled { return .no }
      hasWaited = true
      usleep(50_000)
    }
    guard let id = opened else { return .unavailable }
    let deadline = Date().addingTimeInterval(timeoutSeconds)
    while true {
      let answer = state.withLock { state -> Answer? in
        guard let answer = state.answer else { return nil }
        state.waitingFor = nil
        return answer
      }
      if let answer { return answer }
      if isCancelled() || Task.isCancelled || Date() > deadline {
        state.withLock {
          $0.waitingFor = nil
          $0.outgoing.append([
            "jsonrpc": "2.0", "method": "notifications/cancelled",
            "params": ["requestId": .string(id)],
          ])
        }
        return .no
      }
      usleep(50_000)
    }
  }

  /// No answer can arrive any more.
  func disconnected() {
    state.withLock {
      $0.canAsk = false
      if $0.waitingFor != nil, $0.answer == nil { $0.answer = .no }
    }
  }

  func takeOutgoing() -> [JSONValue] {
    state.withLock {
      defer { $0.outgoing = [] }
      return $0.outgoing
    }
  }

  /// Takes a message that answers a question. Returns false for anything else.
  func receive(_ payload: Data) -> Bool {
    guard let message = (try? JSONDecoder().decode(JSONValue.self, from: payload))?.objectValue,
      message["method"] == nil, message["result"] != nil || message["error"] != nil
    else { return false }
    state.withLock {
      guard let id = $0.waitingFor, message["id"]?.stringValue == id, $0.answer == nil else {
        return
      }
      if message["error"] != nil {
        $0.answer = .unavailable
      } else {
        $0.answer = message["result"]?.objectValue?["action"]?.stringValue == "accept" ? .yes : .no
      }
    }
    return true
  }
}
