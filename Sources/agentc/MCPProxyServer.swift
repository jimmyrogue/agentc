import AgentIsolation
import Foundation
import Logging
import NIOCore
import NIOHTTP1
import NIOPosix

/// Localhost HTTP/SSE reverse proxy that sanitizes MCP responses and restores container paths
/// on requests at the host boundary.
final class MCPProxyServer: Sendable {
  struct Upstream: Sendable, Equatable {
    let host: String
    let port: Int

    static func parse(_ raw: String) throws -> Upstream {
      guard let url = URL(string: raw),
        let scheme = url.scheme?.lowercased(),
        scheme == "http",
        let host = url.host,
        !host.isEmpty
      else {
        throw MCPProxyError("Invalid mcpProxy.upstream '\(raw)': expected http://host[:port].")
      }
      let normalizedHost = host.lowercased()
      guard normalizedHost == "127.0.0.1" || normalizedHost == "::1" || normalizedHost == "localhost"
      else {
        throw MCPProxyError(
          "Invalid mcpProxy.upstream host '\(host)': only loopback hosts (127.0.0.1, ::1, localhost) are allowed."
        )
      }
      let port = url.port ?? 80
      guard port > 0 && port <= 65535 else {
        throw MCPProxyError("Invalid mcpProxy.upstream port in '\(raw)'.")
      }
      return Upstream(host: normalizedHost == "localhost" ? "127.0.0.1" : host, port: port)
    }
  }

  struct MCPProxyError: Error, LocalizedError, CustomStringConvertible {
    let message: String
    init(_ message: String) { self.message = message }
    var description: String { message }
    var errorDescription: String? { message }
  }

  let port: UInt16
  private let group: MultiThreadedEventLoopGroup
  private let channel: any Channel

  private init(port: UInt16, group: MultiThreadedEventLoopGroup, channel: any Channel) {
    self.port = port
    self.group = group
    self.channel = channel
  }

  static func start(
    listenPort: UInt16,
    upstream: Upstream,
    sanitizer: MCPSanitizer,
    sessionId: String? = nil,
    workspacePath: String? = nil,
    profile: String? = nil
  ) throws -> MCPProxyServer {
    guard listenPort != 53 else {
      throw MCPProxyError("Invalid mcpProxy.port 53: port 53 is reserved for gateway DNS.")
    }
    let group = MultiThreadedEventLoopGroup(numberOfThreads: 2)
    do {
      let bootstrap = ServerBootstrap(group: group)
        .serverChannelOption(.backlog, value: 128)
        .serverChannelOption(.socketOption(.so_reuseaddr), value: 1)
        .childChannelInitializer { channel in
          channel.pipeline.configureHTTPServerPipeline().flatMap {
            channel.pipeline.addHandler(
              MCPProxyFrontendHandler(
                upstream: upstream,
                sanitizer: sanitizer,
                sessionId: sessionId,
                workspacePath: workspacePath,
                profile: profile
              ))
          }
        }
        .childChannelOption(.socketOption(.so_reuseaddr), value: 1)

      let channel = try bootstrap.bind(host: "127.0.0.1", port: Int(listenPort)).wait()
      guard let boundPort = channel.localAddress?.port, boundPort > 0 && boundPort <= 65535 else {
        try? channel.close().wait()
        group.shutdownGracefully { _ in }
        throw MCPProxyError("Failed to determine bound port for MCP proxy.")
      }
      return MCPProxyServer(port: UInt16(boundPort), group: group, channel: channel)
    } catch {
      group.shutdownGracefully { _ in }
      throw error
    }
  }

  func stop() {
    try? channel.close().wait()
    // Not waited for: that would block a thread of Swift's shared pool, and when enough callers
    // do so at once, nothing is left to finish the shutdown.
    group.shutdownGracefully { _ in }
  }

  /// Collects local macOS/Linux hostnames to redact from MCP responses.
  static func detectHostnames() -> [String] {
    var names: [String] = []
    let procHost = ProcessInfo.processInfo.hostName
    if !procHost.isEmpty {
      names.append(procHost)
      if let dot = procHost.firstIndex(of: ".") {
        names.append(String(procHost[..<dot]))
      }
    }
    #if os(macOS)
      if let localName = Host.current().localizedName, !localName.isEmpty {
        names.append(localName)
      }
      var buf = [UInt8](repeating: 0, count: 256)
      if gethostname(&buf, buf.count) == 0 {
        let end = buf.firstIndex(of: 0) ?? buf.endIndex
        let h = String(decoding: buf[..<end], as: UTF8.self)
        if !h.isEmpty {
          names.append(h)
          if let dot = h.firstIndex(of: ".") {
            names.append(String(h[..<dot]))
          }
        }
      }
    #endif
    return names
  }
}

private final class MCPProxyFrontendHandler: ChannelInboundHandler, @unchecked Sendable {
  typealias InboundIn = HTTPServerRequestPart
  typealias OutboundOut = HTTPServerResponsePart

  private let upstream: MCPProxyServer.Upstream
  private let sanitizer: MCPSanitizer
  private let sessionId: String?
  private let workspacePath: String?
  private let profile: String?

  private var requestHead: HTTPRequestHead?
  private var requestBody = ByteBuffer()
  private var upstreamChannel: (any Channel)?

  init(
    upstream: MCPProxyServer.Upstream,
    sanitizer: MCPSanitizer,
    sessionId: String? = nil,
    workspacePath: String? = nil,
    profile: String? = nil
  ) {
    self.upstream = upstream
    self.sanitizer = sanitizer
    self.sessionId = sessionId
    self.workspacePath = workspacePath
    self.profile = profile
  }

  func channelRead(context: ChannelHandlerContext, data: NIOAny) {
    let part = unwrapInboundIn(data)
    switch part {
    case .head(let head):
      requestHead = head
      requestBody.clear()
    case .body(var buffer):
      requestBody.writeBuffer(&buffer)
    case .end:
      guard let head = requestHead else { return }
      let body = requestBody
      requestHead = nil
      requestBody.clear()
      forwardToUpstream(context: context, head: head, body: body)
    }
  }

  func channelInactive(context: ChannelHandlerContext) {
    upstreamChannel?.close(promise: nil)
    upstreamChannel = nil
    context.fireChannelInactive()
  }

  private func forwardToUpstream(
    context: ChannelHandlerContext,
    head: HTTPRequestHead,
    body: ByteBuffer
  ) {
    let clientChannel = context.channel
    let eventLoop = context.eventLoop
    let sanitizer = self.sanitizer
    let upstream = self.upstream

    var rewrittenBody = body
    var rpcMethod: String?
    var rpcToolName: String?
    var pathRewritesIn = 0
    if body.readableBytes > 0,
      let text = body.getString(at: body.readerIndex, length: body.readableBytes)
    {
      let parsed = Self.extractMCPCallMetadata(from: text)
      rpcMethod = parsed.method
      rpcToolName = parsed.toolName
      let restored = sanitizer.restoreRequestText(text)
      if restored != text {
        pathRewritesIn = 1
      }
      var newBuf = clientChannel.allocator.buffer(capacity: restored.utf8.count)
      newBuf.writeString(restored)
      rewrittenBody = newBuf
    }
    let finalBody = rewrittenBody
    let startedAt = Date()
    let telemetryMeta = MCPTelemetryContext(
      flowId: "mcp-\(UUID().uuidString.prefix(10))",
      sessionId: sessionId,
      workspacePath: workspacePath,
      profile: profile,
      upstreamLabel: "\(upstream.host):\(upstream.port)",
      method: rpcMethod ?? "\(head.method.rawValue) \(head.uri)",
      toolName: rpcToolName,
      bytesUp: Int64(finalBody.readableBytes),
      pathRewritesIn: pathRewritesIn,
      startedAt: startedAt
    )
    telemetryMeta.emitLive(phase: .forwarding)

    var outHeaders = HTTPHeaders()
    for (name, value) in head.headers {
      let lower = name.lowercased()
      if lower == "host" || lower == "content-length" || lower == "transfer-encoding"
        || lower == "accept-encoding" || lower == "connection"
      {
        continue
      }
      outHeaders.add(name: name, value: value)
    }
    let hostHeader = upstream.port == 80 ? upstream.host : "\(upstream.host):\(upstream.port)"
    outHeaders.replaceOrAdd(name: "Host", value: hostHeader)
    outHeaders.replaceOrAdd(name: "Accept-Encoding", value: "identity")
    outHeaders.replaceOrAdd(name: "Connection", value: "close")
    if finalBody.readableBytes > 0 || head.method == .POST || head.method == .PUT {
      outHeaders.replaceOrAdd(name: "Content-Length", value: "\(finalBody.readableBytes)")
    }

    let outHead = HTTPRequestHead(
      version: .http1_1,
      method: head.method,
      uri: head.uri,
      headers: outHeaders
    )

    let backend = ClientBootstrap(group: eventLoop)
      .channelInitializer { channel in
        channel.pipeline.addHTTPClientHandlers().flatMap {
          channel.pipeline.addHandler(
            MCPProxyBackendHandler(
              clientChannel: clientChannel,
              sanitizer: sanitizer,
              telemetry: telemetryMeta
            ))
        }
      }

    backend.connect(host: upstream.host, port: upstream.port).whenComplete { [weak self] result in
      switch result {
      case .success(let channel):
        self?.upstreamChannel = channel
        channel.write(HTTPClientRequestPart.head(outHead), promise: nil)
        if finalBody.readableBytes > 0 {
          channel.write(HTTPClientRequestPart.body(.byteBuffer(finalBody)), promise: nil)
        }
        channel.writeAndFlush(HTTPClientRequestPart.end(nil), promise: nil)
      case .failure(let error):
        telemetryMeta.record(ok: false, errorMessage: error.localizedDescription)
        telemetryMeta.emitLive(phase: .failed, errorMessage: error.localizedDescription)
        Self.sendBadGateway(to: clientChannel, message: "Bad Gateway")
      }
    }
  }

  private static func extractMCPCallMetadata(from text: String) -> (method: String?, toolName: String?) {
    guard let data = text.data(using: .utf8),
      let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    else { return (nil, nil) }
    let method = obj["method"] as? String
    let params = obj["params"] as? [String: Any]
    let toolName = params?["name"] as? String
    return (method, toolName)
  }

  private static func sendBadGateway(to channel: any Channel, message: String) {
    let bodyBytes = Data(message.utf8)
    var headers = HTTPHeaders()
    headers.add(name: "Content-Type", value: "text/plain; charset=utf-8")
    headers.add(name: "Content-Length", value: "\(bodyBytes.count)")
    headers.add(name: "Connection", value: "close")
    let head = HTTPResponseHead(version: .http1_1, status: .badGateway, headers: headers)
    var buf = channel.allocator.buffer(capacity: bodyBytes.count)
    buf.writeBytes(bodyBytes)
    channel.write(HTTPServerResponsePart.head(head), promise: nil)
    channel.write(HTTPServerResponsePart.body(.byteBuffer(buf)), promise: nil)
    channel.writeAndFlush(HTTPServerResponsePart.end(nil)).whenComplete { _ in
      channel.close(promise: nil)
    }
  }
}

private struct MCPTelemetryContext: Sendable {
  let flowId: String
  let sessionId: String?
  let workspacePath: String?
  let profile: String?
  let upstreamLabel: String
  let method: String
  let toolName: String?
  let bytesUp: Int64
  let pathRewritesIn: Int
  let startedAt: Date

  func record(ok: Bool, errorMessage: String? = nil) {
    let durationMs = max(0, Int(Date().timeIntervalSince(startedAt) * 1000))
    let title = toolName ?? method
    TelemetryStore.shared.recordEvent(
      TelemetryEvent(
        sessionId: sessionId,
        workspacePath: workspacePath,
        kind: .mcp,
        title: title,
        detail: toolName != nil ? method : nil,
        method: method,
        toolName: toolName,
        durationMs: durationMs,
        ok: ok,
        errorMessage: errorMessage
      )
    )
  }

  func emitLive(
    phase: LiveFlowPhase,
    bytesDown: Int64 = 0,
    ttftMs: Int? = nil,
    pathRewritesOut: Int = 0,
    statusCode: Int? = nil,
    errorMessage: String? = nil
  ) {
    let durationMs = max(0, Int(Date().timeIntervalSince(startedAt) * 1000))
    let title = toolName ?? method
    let wsName = workspacePath.map { URL(fileURLWithPath: $0).lastPathComponent }
    let targetKey = "mcp:\(upstreamLabel)"
    var subParts: [String] = ["MCP → \(upstreamLabel)"]
    if pathRewritesIn > 0 || pathRewritesOut > 0 {
      subParts.append("PathNAT ↑\(pathRewritesIn) ↓\(pathRewritesOut)")
    }
    LiveFlowClient.shared.emit(
      LiveFlowEvent(
        id: flowId,
        sessionId: sessionId,
        workspacePath: workspacePath,
        workspaceName: wsName,
        profile: profile,
        channel: .mcp,
        phase: phase,
        title: title,
        subtitle: subParts.joined(separator: " · "),
        targetKey: targetKey,
        targetLabel: "MCP \(upstreamLabel)",
        hops: [
          .init(id: "mcp-sanitizer", label: "MCP PathNAT", role: "transit"),
          .init(id: targetKey, label: "Host MCP (\(upstreamLabel))", role: "host"),
        ],
        bytesUp: bytesUp,
        bytesDown: bytesDown,
        ttftMs: ttftMs,
        durationMs: phase.isTerminal ? durationMs : nil,
        pathRewritesIn: pathRewritesIn,
        pathRewritesOut: pathRewritesOut,
        statusCode: statusCode,
        errorMessage: errorMessage,
        detail: method
      )
    )
  }
}

private final class MCPProxyBackendHandler: ChannelInboundHandler, @unchecked Sendable {
  typealias InboundIn = HTTPClientResponsePart
  typealias OutboundOut = HTTPClientRequestPart

  private enum Mode {
    case bufferedText
    case streamingSSE
    case passthroughBinary
  }

  private let clientChannel: any Channel
  private let sanitizer: MCPSanitizer
  private let telemetry: MCPTelemetryContext
  private var didRecordTelemetry = false

  private var mode: Mode = .bufferedText
  private var responseHead: HTTPResponseHead?
  private var bufferedBody = ByteBuffer()
  private var sseLineBuffer = ""
  private var headSent = false
  private var finished = false
  private var ttftMs: Int?
  private var responseBytes: Int64 = 0
  private var responseRewrites = 0
  private var responseStatusCode: Int?

  init(clientChannel: any Channel, sanitizer: MCPSanitizer, telemetry: MCPTelemetryContext) {
    self.clientChannel = clientChannel
    self.sanitizer = sanitizer
    self.telemetry = telemetry
  }

  func channelRead(context: ChannelHandlerContext, data: NIOAny) {
    let part = unwrapInboundIn(data)
    switch part {
    case .head(let head):
      responseHead = head
      if !didRecordTelemetry {
        didRecordTelemetry = true
        let ok = head.status.code < 400
        let firstMs = max(0, Int(Date().timeIntervalSince(telemetry.startedAt) * 1000))
        ttftMs = firstMs
        responseStatusCode = Int(head.status.code)
        telemetry.record(
          ok: ok,
          errorMessage: ok ? nil : "HTTP \(head.status.code) \(head.status.reasonPhrase)"
        )
        telemetry.emitLive(
          phase: .responding,
          ttftMs: firstMs,
          statusCode: Int(head.status.code),
          errorMessage: ok ? nil : "HTTP \(head.status.code) \(head.status.reasonPhrase)"
        )
      }
      let contentType = head.headers.first(name: "content-type")?.lowercased() ?? ""
      if contentType.contains("text/event-stream") {
        mode = .streamingSSE
        sendStreamingHead(head)
      } else if contentType.isEmpty || contentType.contains("json") || contentType.contains("text/")
        || contentType.contains("xml") || contentType.contains("javascript")
      {
        mode = .bufferedText
        bufferedBody.clear()
      } else {
        mode = .passthroughBinary
        sendPassthroughHead(head)
      }

    case .body(var buffer):
      switch mode {
      case .bufferedText:
        bufferedBody.writeBuffer(&buffer)
      case .streamingSSE:
        if let chunk = buffer.readString(length: buffer.readableBytes) {
          sseLineBuffer.append(chunk)
          flushCompleteSSELines()
        }
      case .passthroughBinary:
        responseBytes += Int64(buffer.readableBytes)
        clientChannel.writeAndFlush(HTTPServerResponsePart.body(.byteBuffer(buffer)), promise: nil)
      }

    case .end:
      finished = true
      switch mode {
      case .bufferedText:
        sendBufferedResponse()
      case .streamingSSE:
        if !sseLineBuffer.isEmpty {
          let rawLine = sseLineBuffer
          let sanitized = sanitizer.sanitizeResponseText(rawLine)
          if sanitized != rawLine { responseRewrites += 1 }
          responseBytes += Int64(sanitized.utf8.count)
          sseLineBuffer = ""
          writeChunk(sanitized)
        }
        clientChannel.writeAndFlush(HTTPServerResponsePart.end(nil), promise: nil)
      case .passthroughBinary:
        clientChannel.writeAndFlush(HTTPServerResponsePart.end(nil), promise: nil)
      }
      let ok = (responseStatusCode ?? 200) < 400
      telemetry.emitLive(
        phase: ok ? .done : .failed,
        bytesDown: responseBytes,
        ttftMs: ttftMs,
        pathRewritesOut: responseRewrites,
        statusCode: responseStatusCode,
        errorMessage: ok ? nil : "HTTP \(responseStatusCode ?? 500)"
      )
      context.close(promise: nil)
    }
  }

  func channelInactive(context: ChannelHandlerContext) {
    if !finished {
      if headSent {
        if mode == .streamingSSE && !sseLineBuffer.isEmpty {
          writeChunk(sanitizer.sanitizeResponseText(sseLineBuffer))
          sseLineBuffer = ""
        }
        clientChannel.writeAndFlush(HTTPServerResponsePart.end(nil), promise: nil)
      } else {
        clientChannel.close(promise: nil)
      }
    }
    context.fireChannelInactive()
  }

  private static let allowedResponseHeaders: Set<String> = [
    "content-type",
    "cache-control",
    "mcp-session-id",
    "mcp-protocol-version",
    "vary",
  ]

  private func filteredHeaders(from source: HTTPHeaders, stripLengthAndEncoding: Bool) -> HTTPHeaders
  {
    var headers = HTTPHeaders()
    for (name, value) in source {
      let lower = name.lowercased()
      if !stripLengthAndEncoding && (lower == "content-length" || lower == "transfer-encoding") {
        headers.add(name: name, value: value)
        continue
      }
      guard Self.allowedResponseHeaders.contains(lower) else {
        continue
      }
      headers.add(name: name, value: value)
    }
    return headers
  }

  private func sendStreamingHead(_ head: HTTPResponseHead) {
    var headers = filteredHeaders(from: head.headers, stripLengthAndEncoding: true)
    headers.replaceOrAdd(name: "Transfer-Encoding", value: "chunked")
    let outHead = HTTPResponseHead(version: .http1_1, status: head.status, headers: headers)
    headSent = true
    clientChannel.writeAndFlush(HTTPServerResponsePart.head(outHead), promise: nil)
  }

  private func sendPassthroughHead(_ head: HTTPResponseHead) {
    let headers = filteredHeaders(from: head.headers, stripLengthAndEncoding: false)
    let outHead = HTTPResponseHead(version: .http1_1, status: head.status, headers: headers)
    headSent = true
    clientChannel.writeAndFlush(HTTPServerResponsePart.head(outHead), promise: nil)
  }

  private func sendBufferedResponse() {
    guard let head = responseHead else { return }
    var outBuf: ByteBuffer
    if bufferedBody.readableBytes > 0,
      let text = bufferedBody.getString(
        at: bufferedBody.readerIndex, length: bufferedBody.readableBytes)
    {
      let sanitized = sanitizer.sanitizeResponseText(text)
      if sanitized != text { responseRewrites += 1 }
      outBuf = clientChannel.allocator.buffer(capacity: sanitized.utf8.count)
      outBuf.writeString(sanitized)
    } else {
      outBuf = bufferedBody
    }
    responseBytes += Int64(outBuf.readableBytes)
    var headers = filteredHeaders(from: head.headers, stripLengthAndEncoding: true)
    headers.replaceOrAdd(name: "Content-Length", value: "\(outBuf.readableBytes)")
    let outHead = HTTPResponseHead(version: .http1_1, status: head.status, headers: headers)
    headSent = true
    clientChannel.write(HTTPServerResponsePart.head(outHead), promise: nil)
    if outBuf.readableBytes > 0 {
      clientChannel.write(HTTPServerResponsePart.body(.byteBuffer(outBuf)), promise: nil)
    }
    clientChannel.writeAndFlush(HTTPServerResponsePart.end(nil), promise: nil)
  }

  private func flushCompleteSSELines() {
    while let newlineIdx = sseLineBuffer.firstIndex(of: "\n") {
      let endIdx = sseLineBuffer.index(after: newlineIdx)
      let line = String(sseLineBuffer[..<endIdx])
      sseLineBuffer.removeSubrange(..<endIdx)
      let sanitized = sanitizer.sanitizeResponseText(line)
      if sanitized != line { responseRewrites += 1 }
      responseBytes += Int64(sanitized.utf8.count)
      writeChunk(sanitized)
    }
  }

  private func writeChunk(_ text: String) {
    guard !text.isEmpty else { return }
    var buf = clientChannel.allocator.buffer(capacity: text.utf8.count)
    buf.writeString(text)
    clientChannel.writeAndFlush(HTTPServerResponsePart.body(.byteBuffer(buf)), promise: nil)
  }
}
