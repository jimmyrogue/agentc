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

  /// Runs a full MCP JSON-RPC session over a single `BridgeConnection` on the
  /// broker's dedicated blocking IO worker thread.
  static func serve(
    connection: BridgeConnection,
    gateway: HostMCPGateway,
    isStopped: @escaping @Sendable () -> Bool
  ) throws {
    var framing = MCPMessageFraming()
    let client = MCPClient()
    // Messages that arrive while a tool is waiting for the user. Handled afterwards, in order.
    var postponed: [MCPFramedMessage] = []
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

    func ingestFrames(_ frames: [BridgeFrame], activeTask: Task<Void, Never>? = nil) throws {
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
            activeTask?.cancel()
          }
        default:
          throw BridgeError("Unexpected host bridge frame in MCP transport")
        }
      }
    }

    /// Whether `payload` tells us to stop working on `request`.
    func cancels(_ payload: Data, _ request: Data) -> Bool {
      let decoder = JSONDecoder()
      guard let notice = try? decoder.decode(JSONRPCRequest.self, from: payload),
        notice.method == "notifications/cancelled",
        let id = notice.params?.objectValue?["requestId"],
        let current = (try? decoder.decode(JSONValue.self, from: request))?.objectValue?["id"]
      else { return false }
      return id == current
    }

    func dispatchMessage(_ message: MCPFramedMessage) throws {
      let box = AsyncResultBox<JSONRPCResponse?>()
      let task = Task(executorPreference: BlockingExecutor.shared) {
        let response = await gateway.handlePayload(
          message.payload, client: client, isCancelled: { isStopped() || Task.isCancelled })
        box.complete(response)
      }

      while !isStopped() && !terminatedBySignal {
        // Nobody is left to answer. Without a question, the tool still finishes.
        if stdinEnded { client.disconnected() }
        for request in client.takeOutgoing() {
          try sendStdout(try MCPMessageFraming.encode(request, style: message.style))
        }
        let state = box.snapshot()
        if state.done {
          if let outer = state.value, let response = outer {
            let encoded = try MCPMessageFraming.encode(response, style: message.style)
            try sendStdout(encoded)
          }
          return
        }
        var fds = [
          pollfd(
            fd: connection.fd,
            events: Int16(POLLIN) | (connection.output.isEmpty ? 0 : Int16(POLLOUT)),
            revents: 0)
        ]
        try BridgePOSIX.poll(&fds, milliseconds: 50)
        if fds[0].revents & Int16(POLLOUT) != 0 {
          try connection.flush()
        }
        if fds[0].revents & Int16(POLLIN | POLLHUP | POLLERR) != 0 {
          do {
            let frames = try connection.receive()
            try ingestFrames(frames, activeTask: task)
            for incoming in try framing.drainMessages() where !client.receive(incoming.payload) {
              if cancels(incoming.payload, message.payload) {
                task.cancel()
              } else {
                postponed.append(incoming)
              }
            }
            guard
              postponed.reduce(0, { $0 + $1.payload.count }) <= MCPMessageFraming.maxMessageBytes
            else { throw BridgeError("Too many MCP messages while a tool is running") }
            try grantStdinCreditIfNeeded()
          } catch {
            task.cancel()
            throw error
          }
        }
      }
      task.cancel()
    }

    // Begin by granting initial stdin credit so the guest starts forwarding JSON-RPC frames.
    try grantStdinCreditIfNeeded()
    try flushOutput(waitUntilEmpty: false)

    while !isStopped() && !terminatedBySignal {
      postponed += try framing.drainMessages()
      while !postponed.isEmpty {
        try dispatchMessage(postponed.removeFirst())
        if isStopped() || terminatedBySignal { break }
      }
      if isStopped() || terminatedBySignal { break }

      if stdinEnded {
        let trailing = try framing.drainOnEOF()
        for message in trailing {
          try dispatchMessage(message)
          if isStopped() || terminatedBySignal { break }
        }
        break
      }

      try grantStdinCreditIfNeeded()
      var fds = [
        pollfd(
          fd: connection.fd,
          events: Int16(POLLIN) | (connection.output.isEmpty ? 0 : Int16(POLLOUT)),
          revents: 0)
      ]
      try BridgePOSIX.poll(&fds, milliseconds: 100)
      if fds[0].revents & Int16(POLLOUT) != 0 {
        try connection.flush()
      }
      if fds[0].revents & Int16(POLLIN | POLLHUP | POLLERR) != 0 {
        do {
          let frames = try connection.receive()
          try ingestFrames(frames)
        } catch {
          if stdinEnded { break }
          // Peer closed socket cleanly (common when MCP client exits).
          if let bridgeErr = error as? BridgeError,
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
