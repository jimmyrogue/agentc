import Foundation
import HostBridge
import Synchronization

#if canImport(Darwin)
  import Darwin
#elseif canImport(Glibc)
  import Glibc
#elseif canImport(Musl)
  import Musl
#endif

// MARK: - Typed JSON Value

enum JSONValue: Sendable, Equatable, Codable {
  case null
  case bool(Bool)
  case int(Int)
  case double(Double)
  case string(String)
  case array([JSONValue])
  case object([String: JSONValue])

  init(from decoder: Decoder) throws {
    let container = try decoder.singleValueContainer()
    if container.decodeNil() {
      self = .null
    } else if let boolVal = try? container.decode(Bool.self) {
      self = .bool(boolVal)
    } else if let intVal = try? container.decode(Int.self) {
      self = .int(intVal)
    } else if let doubleVal = try? container.decode(Double.self) {
      self = .double(doubleVal)
    } else if let stringVal = try? container.decode(String.self) {
      self = .string(stringVal)
    } else if let arrayVal = try? container.decode([JSONValue].self) {
      self = .array(arrayVal)
    } else if let objectVal = try? container.decode([String: JSONValue].self) {
      self = .object(objectVal)
    } else {
      throw DecodingError.dataCorruptedError(
        in: container, debugDescription: "Unsupported JSON value")
    }
  }

  func encode(to encoder: Encoder) throws {
    var container = encoder.singleValueContainer()
    switch self {
    case .null:
      try container.encodeNil()
    case .bool(let value):
      try container.encode(value)
    case .int(let value):
      try container.encode(value)
    case .double(let value):
      try container.encode(value)
    case .string(let value):
      try container.encode(value)
    case .array(let value):
      try container.encode(value)
    case .object(let value):
      try container.encode(value)
    }
  }

  var stringValue: String? {
    if case .string(let value) = self { return value }
    return nil
  }

  var boolValue: Bool? {
    if case .bool(let value) = self { return value }
    return nil
  }

  var intValue: Int? {
    switch self {
    case .int(let value):
      return value
    case .double(let value) where value.isFinite && value.rounded() == value:
      return Int(exactly: value)
    default:
      return nil
    }
  }

  var doubleValue: Double? {
    switch self {
    case .double(let value): return value
    case .int(let value): return Double(value)
    default: return nil
    }
  }

  var arrayValue: [JSONValue]? {
    if case .array(let value) = self { return value }
    return nil
  }

  var objectValue: [String: JSONValue]? {
    if case .object(let value) = self { return value }
    return nil
  }

  var stringArrayValue: [String]? {
    guard case .array(let items) = self else { return nil }
    var strings: [String] = []
    strings.reserveCapacity(items.count)
    for item in items {
      guard case .string(let value) = item else { return nil }
      strings.append(value)
    }
    return strings
  }

  var prettyJSONString: String {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    guard let data = try? encoder.encode(self) else { return "null" }
    return String(decoding: data, as: UTF8.self)
  }

  var compactJSONString: String {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    guard let data = try? encoder.encode(self) else { return "null" }
    return String(decoding: data, as: UTF8.self)
  }

  /// Indents JSON text for reading. Returns other text unchanged.
  static func prettyPrinted(_ text: String) -> String {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    guard let value = try? JSONDecoder().decode(JSONValue.self, from: Data(text.utf8)),
      let data = try? encoder.encode(value)
    else { return text }
    return String(decoding: data, as: UTF8.self)
  }
}

extension JSONValue: ExpressibleByNilLiteral {
  init(nilLiteral: ()) { self = .null }
}

extension JSONValue: ExpressibleByBooleanLiteral {
  init(booleanLiteral value: Bool) { self = .bool(value) }
}

extension JSONValue: ExpressibleByIntegerLiteral {
  init(integerLiteral value: Int) { self = .int(value) }
}

extension JSONValue: ExpressibleByFloatLiteral {
  init(floatLiteral value: Double) { self = .double(value) }
}

extension JSONValue: ExpressibleByStringLiteral {
  init(stringLiteral value: String) { self = .string(value) }
}

extension JSONValue: ExpressibleByArrayLiteral {
  init(arrayLiteral elements: JSONValue...) { self = .array(elements) }
}

extension JSONValue: ExpressibleByDictionaryLiteral {
  init(dictionaryLiteral elements: (String, JSONValue)...) {
    var dict: [String: JSONValue] = [:]
    dict.reserveCapacity(elements.count)
    for (key, value) in elements {
      dict[key] = value
    }
    self = .object(dict)
  }
}

// MARK: - JSON-RPC 2.0 Types

enum JSONRPCID: Codable, Sendable, Equatable, Hashable {
  case string(String)
  case int(Int)
  case null

  init(from decoder: Decoder) throws {
    let container = try decoder.singleValueContainer()
    if container.decodeNil() {
      self = .null
    } else if let intVal = try? container.decode(Int.self) {
      self = .int(intVal)
    } else if let strVal = try? container.decode(String.self) {
      self = .string(strVal)
    } else {
      throw DecodingError.dataCorruptedError(
        in: container, debugDescription: "Invalid JSON-RPC id")
    }
  }

  func encode(to encoder: Encoder) throws {
    var container = encoder.singleValueContainer()
    switch self {
    case .string(let value): try container.encode(value)
    case .int(let value): try container.encode(value)
    case .null: try container.encodeNil()
    }
  }
}

struct JSONRPCRequest: Codable, Sendable {
  let jsonrpc: String
  let id: JSONRPCID?
  let method: String
  let params: JSONValue?
}

struct JSONRPCError: Codable, Sendable, Equatable {
  static let parseError = -32700
  static let invalidRequest = -32600
  static let methodNotFound = -32601
  static let invalidParams = -32602
  static let internalError = -32603

  let code: Int
  let message: String
  let data: JSONValue?

  init(code: Int, message: String, data: JSONValue? = nil) {
    self.code = code
    self.message = message
    self.data = data
  }
}

struct JSONRPCResponse: Codable, Sendable {
  let jsonrpc: String
  let id: JSONRPCID
  let result: JSONValue?
  let error: JSONRPCError?

  static func success(id: JSONRPCID, result: JSONValue) -> JSONRPCResponse {
    JSONRPCResponse(jsonrpc: "2.0", id: id, result: result, error: nil)
  }

  static func failure(id: JSONRPCID, code: Int, message: String, data: JSONValue? = nil)
    -> JSONRPCResponse
  {
    JSONRPCResponse(
      jsonrpc: "2.0", id: id, result: nil,
      error: JSONRPCError(code: code, message: message, data: data))
  }
}

// MARK: - Dual Framing Parser (Newline-Delimited JSON-RPC + Content-Length)

enum MCPFramingStyle: Sendable, Equatable {
  case newlineDelimited
  case contentLength
}

struct MCPFramedMessage: Sendable {
  let payload: Data
  let style: MCPFramingStyle
}

struct MCPMessageFraming {
  static let maxMessageBytes = 4 * 1024 * 1024

  private var buffer = Data()

  var bufferedByteCount: Int { buffer.count }

  mutating func append(_ data: Data) throws {
    guard buffer.count + data.count <= Self.maxMessageBytes else {
      throw BridgeError("MCP input buffer exceeded limit")
    }
    buffer.append(data)
  }

  /// Extracts all complete messages currently buffered.
  mutating func drainMessages() throws -> [MCPFramedMessage] {
    var messages: [MCPFramedMessage] = []
    while let message = try nextMessage(isEOF: false) {
      messages.append(message)
    }
    return messages
  }

  /// Flushes any trailing newline-free JSON object when stdin hits EOF.
  mutating func drainOnEOF() throws -> [MCPFramedMessage] {
    var messages = try drainMessages()
    while let message = try nextMessage(isEOF: true) {
      messages.append(message)
    }
    return messages
  }

  static func encode(_ response: some Encodable, style: MCPFramingStyle) throws -> Data {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    let json = try encoder.encode(response)
    switch style {
    case .newlineDelimited:
      var out = json
      out.append(0x0A)
      return out
    case .contentLength:
      var out = Data("Content-Length: \(json.count)\r\n\r\n".utf8)
      out.append(json)
      return out
    }
  }

  private mutating func nextMessage(isEOF: Bool) throws -> MCPFramedMessage? {
    trimLeadingWhitespaceAndNewlines()
    guard !buffer.isEmpty else { return nil }

    let first = buffer[buffer.startIndex]
    if first == UInt8(ascii: "{") || first == UInt8(ascii: "[") {
      if let nl = buffer.firstIndex(of: 0x0A) {
        let slice = Data(buffer[buffer.startIndex..<nl])
        buffer.removeSubrange(buffer.startIndex...nl)
        let trimmed = trimTrailingCR(slice)
        return trimmed.isEmpty ? nil : MCPFramedMessage(payload: trimmed, style: .newlineDelimited)
      }
      if isEOF {
        let remaining = trimTrailingCR(buffer)
        buffer.removeAll(keepingCapacity: false)
        return remaining.isEmpty
          ? nil : MCPFramedMessage(payload: remaining, style: .newlineDelimited)
      }
      return nil
    }

    // Check for LSP/MCP Content-Length header framing.
    if let headerEnd = findHeaderTerminator() {
      let headerData = buffer[buffer.startIndex..<headerEnd.range.lowerBound]
      let headerText = String(decoding: headerData, as: UTF8.self)
      guard let contentLength = parseContentLength(from: headerText),
        contentLength >= 0,
        contentLength <= Self.maxMessageBytes
      else {
        // Consume malformed header so the caller gets a JSON-RPC parse error instead of stalling.
        let malformed = Data(buffer[buffer.startIndex..<headerEnd.range.upperBound])
        buffer.removeSubrange(buffer.startIndex..<headerEnd.range.upperBound)
        return MCPFramedMessage(payload: malformed, style: .newlineDelimited)
      }
      let bodyStart = headerEnd.range.upperBound
      guard buffer.distance(from: bodyStart, to: buffer.endIndex) >= contentLength else {
        if isEOF {
          buffer.removeAll(keepingCapacity: false)
        }
        return nil
      }
      let bodyEnd = buffer.index(bodyStart, offsetBy: contentLength)
      let payload = Data(buffer[bodyStart..<bodyEnd])
      buffer.removeSubrange(buffer.startIndex..<bodyEnd)
      return MCPFramedMessage(payload: payload, style: .contentLength)
    }

    // If the bytes don't look like a partial Content-Length/Content-Type header and we have a newline,
    // emit the bad line so the transport responds with a -32700 Parse Error and recovers.
    if !looksLikePartialHeaderPrefix(buffer) {
      if let nl = buffer.firstIndex(of: 0x0A) {
        let bad = Data(buffer[buffer.startIndex..<nl])
        buffer.removeSubrange(buffer.startIndex...nl)
        return MCPFramedMessage(payload: trimTrailingCR(bad), style: .newlineDelimited)
      }
      if isEOF {
        let bad = buffer
        buffer.removeAll(keepingCapacity: false)
        return MCPFramedMessage(payload: trimTrailingCR(bad), style: .newlineDelimited)
      }
    }

    return nil
  }

  private mutating func trimLeadingWhitespaceAndNewlines() {
    var idx = buffer.startIndex
    while idx < buffer.endIndex {
      let b = buffer[idx]
      if b == 0x20 || b == 0x09 || b == 0x0A || b == 0x0D {
        idx = buffer.index(after: idx)
      } else {
        break
      }
    }
    if idx > buffer.startIndex {
      buffer.removeSubrange(buffer.startIndex..<idx)
    }
  }

  private func trimTrailingCR(_ data: Data) -> Data {
    var end = data.endIndex
    while end > data.startIndex {
      let prev = data.index(before: end)
      if data[prev] == 0x0D || data[prev] == 0x20 || data[prev] == 0x09 {
        end = prev
      } else {
        break
      }
    }
    return Data(data[data.startIndex..<end])
  }

  private func findHeaderTerminator() -> (range: Range<Data.Index>, isCRLF: Bool)? {
    let crlf = Data([0x0D, 0x0A, 0x0D, 0x0A])
    let lflf = Data([0x0A, 0x0A])
    let crlfRange = buffer.range(of: crlf)
    let lflfRange = buffer.range(of: lflf)
    switch (crlfRange, lflfRange) {
    case (let r1?, let r2?):
      return r1.lowerBound <= r2.lowerBound ? (r1, true) : (r2, false)
    case (let r1?, nil):
      return (r1, true)
    case (nil, let r2?):
      return (r2, false)
    case (nil, nil):
      return nil
    }
  }

  private func parseContentLength(from headerText: String) -> Int? {
    for rawLine in headerText.split(whereSeparator: { $0 == "\r" || $0 == "\n" }) {
      guard let colon = rawLine.firstIndex(of: ":") else { continue }
      let name = rawLine[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
      if name == "content-length" {
        let value = rawLine[rawLine.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        return Int(value)
      }
    }
    return nil
  }

  private func looksLikePartialHeaderPrefix(_ data: Data) -> Bool {
    let prefix = String(decoding: data.prefix(16), as: UTF8.self).lowercased()
    return "content-length:".hasPrefix(prefix)
      || prefix.hasPrefix("content-length:")
      || "content-type:".hasPrefix(prefix)
      || prefix.hasPrefix("content-type:")
  }
}

// MARK: - HostBridge Unix Socket Transport for MCP

enum HostMCPBridgeTransport {
  private final class AsyncResultBox<Value: Sendable>: Sendable {
    private let state = Mutex<(done: Bool, value: Value?)>((false, nil))

    func complete(_ value: Value) {
      state.withLock { $0 = (true, value) }
    }

    func snapshot() -> (done: Bool, value: Value?) {
      state.withLock { $0 }
    }
  }

  /// Each running tool call blocks a thread, so there is a limit. Further calls wait.
  static let maxRunningToolCalls = 16

  /// A message with the parts that decide what to do with it.
  private struct Incoming {
    let message: MCPFramedMessage
    let id: JSONValue?
    let method: String?
    /// The request that a "notifications/cancelled" message is about.
    let cancelledID: JSONValue?

    init(_ message: MCPFramedMessage) {
      self.message = message
      let object = (try? JSONDecoder().decode(JSONValue.self, from: message.payload))?.objectValue
      id = object?["id"]
      method = object?["method"]?.stringValue
      cancelledID = object?["params"]?.objectValue?["requestId"]
    }
  }

  private struct Call {
    let id: JSONValue?
    let method: String?
    let style: MCPFramingStyle
    let box: AsyncResultBox<JSONRPCResponse?>
    let task: Task<Void, Never>
    var isCancelled = false
  }

  /// Runs a full MCP JSON-RPC session over a single `BridgeConnection` on the
  /// broker's dedicated blocking IO worker thread. Requests run side by side, so a long
  /// command doesn't hold up the next one, and replies may arrive in another order.
  static func serve(
    connection: BridgeConnection,
    gateway: HostMCPGateway,
    isStopped: @escaping @Sendable () -> Bool
  ) throws {
    var framing = MCPMessageFraming()
    let client = MCPClient()
    var waiting: [Incoming] = []
    var running: [Call] = []
    // How the agent's program frames its messages. Questions to it use the same way.
    var style: MCPFramingStyle?
    var stdinCredit = false
    var stdinEnded = false
    var terminatedBySignal = false
    var signalName: String? = nil

    func grantStdinCreditIfNeeded() throws {
      guard !stdinCredit, !stdinEnded, framing.bufferedByteCount < MCPMessageFraming.maxMessageBytes
      else { return }
      try connection.enqueue(.init(.stdinReady))
      stdinCredit = true
    }

    func flushOutput(waitUntilEmpty: Bool) throws {
      while !connection.output.isEmpty && !isStopped() {
        var fds = [pollfd(fd: connection.fd, events: Int16(POLLOUT), revents: 0)]
        try BridgePOSIX.poll(&fds, milliseconds: 50)
        if fds[0].revents & Int16(POLLOUT) != 0 {
          try connection.flush()
        } else if fds[0].revents & Int16(POLLERR | POLLHUP | POLLNVAL) != 0 {
          throw BridgeError("Host bridge disconnected while writing MCP output")
        }
        if !waitUntilEmpty && connection.output.count < 64 * 1024 {
          break
        }
      }
    }

    func sendStdout(_ data: Data) throws {
      guard !data.isEmpty else { return }
      var offset = data.startIndex
      while offset < data.endIndex {
        let end =
          data.index(offset, offsetBy: BridgeFrame.chunkSize, limitedBy: data.endIndex)
          ?? data.endIndex
        try connection.enqueue(.init(.stdout, Data(data[offset..<end])))
        offset = end
        if connection.output.count >= 64 * 1024 {
          try flushOutput(waitUntilEmpty: false)
        }
      }
      try flushOutput(waitUntilEmpty: true)
    }

    func ingestFrames(_ frames: [BridgeFrame]) throws {
      for frame in frames {
        switch frame.kind {
        case .stdin:
          guard stdinCredit, !stdinEnded else {
            throw BridgeError("Host bridge stdin credit exceeded")
          }
          stdinCredit = false
          try framing.append(frame.data)
          try grantStdinCreditIfNeeded()
        case .stdinEOF:
          guard stdinCredit, !stdinEnded, frame.data.isEmpty else {
            throw BridgeError("Unexpected host bridge stdin EOF")
          }
          stdinCredit = false
          stdinEnded = true
        case .signal:
          let name = String(decoding: frame.data, as: UTF8.self)
          if name == "INT" || name == "TERM" || name == "HUP" || name == "QUIT" {
            terminatedBySignal = true
            signalName = name
          }
        default:
          throw BridgeError("Unexpected host bridge frame in MCP transport")
        }
      }
    }

    /// Handles answers and cancellations right away and queues everything else.
    func accept(_ messages: [MCPFramedMessage]) throws {
      for message in messages {
        style = message.style
        if client.receive(message.payload) { continue }
        let incoming = Incoming(message)
        guard incoming.method == "notifications/cancelled" else {
          waiting.append(incoming)
          continue
        }
        guard let id = incoming.cancelledID else { continue }
        waiting.removeAll { $0.id == id && $0.method != "initialize" }
        for index in running.indices
        where running[index].id == id && running[index].method != "initialize" {
          running[index].isCancelled = true
          running[index].task.cancel()
        }
      }
      guard
        waiting.reduce(0, { $0 + $1.message.payload.count }) <= MCPMessageFraming.maxMessageBytes
      else { throw BridgeError("Too many MCP messages are waiting") }
    }

    /// Starts everything that can run now. Only tool calls count towards the limit, so the
    /// connection keeps answering pings while many tools run.
    func startWaiting() {
      var later: [Incoming] = []
      for incoming in waiting {
        let isToolCall = incoming.method == "tools/call"
        // What the program supports has to be known before anything else is handled.
        if running.contains(where: { $0.method == "initialize" })
          || (isToolCall
            && running.count(where: { $0.method == "tools/call" }) >= maxRunningToolCalls)
        {
          later.append(incoming)
          continue
        }
        let box = AsyncResultBox<JSONRPCResponse?>()
        let payload = incoming.message.payload
        let task = Task(executorPreference: BlockingExecutor.shared) {
          let response = await gateway.handlePayload(
            payload, client: client, isCancelled: { isStopped() || Task.isCancelled })
          box.complete(response)
        }
        running.append(
          Call(
            id: incoming.id, method: incoming.method, style: incoming.message.style, box: box,
            task: task))
      }
      waiting = later
    }

    /// Replies to finished calls. A cancelled call gets no reply, as MCP asks for.
    func sendFinished() throws {
      let finished = running.filter { $0.box.snapshot().done }
      guard !finished.isEmpty else { return }
      running.removeAll { call in finished.contains { $0.box === call.box } }
      for call in finished where !call.isCancelled {
        guard let outer = call.box.snapshot().value, let response = outer else { continue }
        try sendStdout(try MCPMessageFraming.encode(response, style: call.style))
      }
    }

    // However the session ends, commands must not be left running on the Mac.
    defer {
      for call in running { call.task.cancel() }
      let deadline = Date().addingTimeInterval(3)
      while running.contains(where: { !$0.box.snapshot().done }), Date() < deadline {
        usleep(20_000)
      }
    }

    // Begin by granting initial stdin credit so the guest starts forwarding JSON-RPC frames.
    try grantStdinCreditIfNeeded()
    try flushOutput(waitUntilEmpty: false)

    while !isStopped() && !terminatedBySignal {
      try accept(try framing.drainMessages())
      if stdinEnded {
        try accept(try framing.drainOnEOF())
        // Nobody is left to answer. Without a question, the tools still finish.
        client.disconnected()
      }
      startWaiting()
      for request in client.takeOutgoing() {
        if let style { try sendStdout(try MCPMessageFraming.encode(request, style: style)) }
      }
      try sendFinished()
      if stdinEnded, running.isEmpty, waiting.isEmpty { break }

      try grantStdinCreditIfNeeded()
      var fds = [
        pollfd(
          fd: connection.fd,
          events: Int16(POLLIN) | (connection.output.isEmpty ? 0 : Int16(POLLOUT)),
          revents: 0)
      ]
      try BridgePOSIX.poll(&fds, milliseconds: running.isEmpty && waiting.isEmpty ? 100 : 20)
      if fds[0].revents & Int16(POLLOUT) != 0 {
        try connection.flush()
      }
      if fds[0].revents & Int16(POLLIN | POLLHUP | POLLERR) != 0 {
        do {
          try ingestFrames(try connection.receive())
        } catch {
          // Peer closed socket cleanly (common when MCP client exits).
          if running.isEmpty, let bridgeErr = error as? BridgeError,
            bridgeErr.description == "Host bridge disconnected"
          {
            return
          }
          throw error
        }
      }
    }

    if !isStopped() {
      let exitCode: Int32 = terminatedBySignal ? 130 : 0
      let term = BridgeTermination(code: exitCode, signal: signalName)
      try connection.enqueue(.init(.exit, JSONEncoder().encode(term)))
      try flushOutput(waitUntilEmpty: true)
    }
  }
}
