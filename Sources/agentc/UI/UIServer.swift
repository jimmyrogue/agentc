import NIOCore
import NIOHTTP1
import NIOPosix
import Synchronization

#if canImport(FoundationEssentials)
  import FoundationEssentials
#else
  import Foundation
#endif

final class UIServer: Sendable {
  struct ServerError: Error, LocalizedError, CustomStringConvertible {
    let message: String
    init(_ message: String) { self.message = message }
    var description: String { message }
    var errorDescription: String? { message }
  }

  let port: UInt16
  let authToken: String

  var url: String {
    "http://127.0.0.1:\(port)/"
  }

  private let group: MultiThreadedEventLoopGroup
  private let channel: any Channel
  private let stopped = Mutex(false)

  private init(
    port: UInt16,
    authToken: String,
    group: MultiThreadedEventLoopGroup,
    channel: any Channel
  ) {
    self.port = port
    self.authToken = authToken
    self.group = group
    self.channel = channel
  }

  static func start(port: UInt16 = 0, service: UIService) throws -> UIServer {
    let authToken = generateAuthToken()
    let group = MultiThreadedEventLoopGroup(numberOfThreads: 2)
    do {
      let bootstrap = ServerBootstrap(group: group)
        .serverChannelOption(.backlog, value: 128)
        .serverChannelOption(.socketOption(.so_reuseaddr), value: 1)
        .childChannelInitializer { channel in
          channel.pipeline.configureHTTPServerPipeline().flatMap {
            channel.pipeline.addHandler(
              UIHTTPHandler(service: service, authToken: authToken))
          }
        }
        .childChannelOption(.socketOption(.so_reuseaddr), value: 1)

      let channel = try bootstrap.bind(host: "127.0.0.1", port: Int(port)).wait()
      guard let boundPort = channel.localAddress?.port, boundPort > 0 && boundPort <= 65535 else {
        try? channel.close().wait()
        group.shutdownGracefully { _ in }
        throw ServerError("Failed to determine bound port for UI server.")
      }
      return UIServer(
        port: UInt16(boundPort),
        authToken: authToken,
        group: group,
        channel: channel
      )
    } catch {
      group.shutdownGracefully { _ in }
      throw error
    }
  }

  func stop() {
    let alreadyStopped = stopped.withLock { state -> Bool in
      if state { return true }
      state = true
      return false
    }
    guard !alreadyStopped else { return }
    try? channel.close().wait()
    // Not waited for: that would block a thread of Swift's shared pool, and when enough callers
    // do so at once, nothing is left to finish the shutdown.
    group.shutdownGracefully { _ in }
  }

  private static func generateAuthToken() -> String {
    var rng = SystemRandomNumberGenerator()
    let hexDigits = Array("0123456789abcdef".utf8)
    var out = [UInt8]()
    out.reserveCapacity(32)
    for _ in 0..<16 {
      let byte = UInt8.random(in: 0...255, using: &rng)
      out.append(hexDigits[Int(byte >> 4)])
      out.append(hexDigits[Int(byte & 0x0F)])
    }
    return String(decoding: out, as: UTF8.self)
  }
}

private final class UIHTTPHandler: ChannelInboundHandler, @unchecked Sendable {
  typealias InboundIn = HTTPServerRequestPart
  typealias OutboundOut = HTTPServerResponsePart

  private static let maxBodyBytes = 1_048_576

  private let service: UIService
  private let authToken: String

  private var requestHead: HTTPRequestHead?
  private var requestBody = ByteBuffer()
  private var bodyTooLarge = false

  init(service: UIService, authToken: String) {
    self.service = service
    self.authToken = authToken
  }

  func channelRead(context: ChannelHandlerContext, data: NIOAny) {
    let part = unwrapInboundIn(data)
    switch part {
    case .head(let head):
      requestHead = head
      requestBody.clear()
      bodyTooLarge = false
    case .body(var buffer):
      guard !bodyTooLarge else { return }
      if requestBody.readableBytes + buffer.readableBytes > Self.maxBodyBytes {
        bodyTooLarge = true
        requestBody.clear()
      } else {
        requestBody.writeBuffer(&buffer)
      }
    case .end:
      guard let head = requestHead else { return }
      let body = requestBody
      let tooLarge = bodyTooLarge
      requestHead = nil
      requestBody.clear()
      bodyTooLarge = false

      handleRequest(context: context, head: head, body: body, bodyTooLarge: tooLarge)
    }
  }

  func errorCaught(context: ChannelHandlerContext, error: any Error) {
    context.close(promise: nil)
  }

  private func handleRequest(
    context: ChannelHandlerContext,
    head: HTTPRequestHead,
    body: ByteBuffer,
    bodyTooLarge: Bool
  ) {
    let channel = context.channel
    let eventLoop = context.eventLoop
    let keepAlive = head.isKeepAlive
    let boundPort = channel.localAddress?.port
    logger.debug("UI HTTP \(head.method) \(head.uri) Host=\(head.headers.first(name: "Host") ?? "<none>")")

    if !Self.isValidHostHeader(head.headers.first(name: "Host"), port: boundPort) {
      Self.writeJSONError(
        to: channel,
        status: .forbidden,
        message: "Forbidden Host header.",
        keepAlive: false
      )
      return
    }

    if bodyTooLarge {
      Self.writeJSONError(
        to: channel,
        status: .payloadTooLarge,
        message: "Request body exceeds 1 MiB limit.",
        keepAlive: false
      )
      return
    }

    let match = UIRoute.parse(method: head.method, uri: head.uri)
    switch match {
    case .notFound:
      Self.writeJSONError(
        to: channel,
        status: .notFound,
        message: "Route not found.",
        keepAlive: keepAlive
      )
      return
    case .methodNotAllowed:
      Self.writeJSONError(
        to: channel,
        status: .methodNotAllowed,
        message: "Method not allowed.",
        keepAlive: keepAlive
      )
      return
    case .matched(let route):
      if route.requiresAuth {
        let provided = head.headers.first(name: "X-Agentc-Token")
        guard let provided, Self.constantTimeEquals(provided, authToken) else {
          Self.writeJSONError(
            to: channel,
            status: .forbidden,
            message: "Invalid or missing X-Agentc-Token.",
            keepAlive: keepAlive
          )
          return
        }
      }

      if case .index = route {
        let payload = #"{"name":"agentc","mode":"api-only","nativeUI":true}"#
        Self.writeResponse(
          to: channel,
          status: .ok,
          contentType: "application/json; charset=utf-8",
          body: Data(payload.utf8),
          keepAlive: keepAlive
        )
        return
      }

      let bodyData = body.readableBytes > 0
        ? Data(body.getBytes(at: body.readerIndex, length: body.readableBytes) ?? [])
        : Data()
      let service = self.service

      Task {
        let result = await Self.executeRoute(route, body: bodyData, service: service)
        eventLoop.execute {
          Self.writeResponse(
            to: channel,
            status: result.status,
            contentType: "application/json; charset=utf-8",
            body: result.body,
            keepAlive: keepAlive
          )
        }
      }
    }
  }

  private struct RouteResponse: Sendable {
    let status: HTTPResponseStatus
    let body: Data
  }

  private static func executeRoute(
    _ route: UIRoute,
    body: Data,
    service: UIService
  ) async -> RouteResponse {
    do {
      switch route {
      case .index:
        return encodeJSON(.ok, APIErrorResponse(error: "Unexpected route"))
      case .overview:
        return encodeJSON(.ok, await service.overview())
      case .listWorkspaces:
        return encodeJSON(.ok, service.listWorkspaces())
      case .selectWorkspace:
        let payload = try decodeJSON(SelectWorkspaceRequest.self, from: body)
        return encodeJSON(.ok, try service.selectWorkspace(path: payload.path))
      case .removeWorkspace:
        let payload = try decodeJSON(SelectWorkspaceRequest.self, from: body)
        return encodeJSON(.ok, try service.removeWorkspace(path: payload.path))
      case .pickWorkspace:
        return encodeJSON(.ok, try await service.pickWorkspace())
      case .listTerminals:
        return encodeJSON(.ok, service.listTerminals())
      case .selectTerminal:
        let payload = try decodeJSON(SelectTerminalRequest.self, from: body)
        return encodeJSON(.ok, try service.selectTerminal(id: payload.id))
      case .listProfiles:
        return encodeJSON(.ok, try service.listProfiles())
      case .createProfile:
        let payload = try decodeJSON(CreateProfileRequest.self, from: body)
        return encodeJSON(.ok, try service.createProfile(name: payload.name))
      case .deleteProfile(let name):
        return encodeJSON(.ok, try service.deleteProfile(name: name))
      case .getConfigs:
        return encodeJSON(.ok, await service.getConfigs())
      case .updateConfigs:
        return encodeJSON(.ok, try await service.updateConfigs())
      case .listImages:
        return encodeJSON(.ok, await service.listImages())
      case .deleteImage:
        let payload = try decodeJSON(DeleteImageRequest.self, from: body)
        return encodeJSON(.ok, try await service.deleteImage(reference: payload.reference))
      case .getProject(let workspace):
        return encodeJSON(.ok, try service.getProject(workspacePath: workspace))
      case .saveProject:
        let payload = try decodeJSON(SaveProjectSettingsRequest.self, from: body)
        return encodeJSON(.ok, try service.saveProject(request: payload))
      case .launch:
        let payload = try decodeJSON(LaunchRequest.self, from: body)
        return encodeJSON(
          .ok,
          try await service.launch(
            mode: payload.mode,
            configurations: payload.configurations,
            terminal: payload.terminal,
            workspacePath: payload.workspacePath
          )
        )
      case .reveal:
        let payload = try decodeJSON(RevealRequest.self, from: body)
        return encodeJSON(.ok, try await service.reveal(path: payload.path))
      case .monitor(let window, let workspace):
        return encodeJSON(.ok, service.monitor(window: window, workspace: workspace))
      case .clearMonitor:
        return encodeJSON(.ok, service.clearMonitorLogs())
      case .setupStatus:
        return encodeJSON(.ok, await service.getSetupStatus())
      case .setupPrepare:
        return encodeJSON(.ok, await service.startSetupPrepare())
      case .getProxy:
        return encodeJSON(.ok, service.getProxyStatus())
      case .updateProxy:
        let payload = try decodeJSON(UpdateProxyRequest.self, from: body)
        return encodeJSON(.ok, try service.updateProxy(request: payload))
      case .importProxy:
        let payload = try decodeJSON(ImportProxyRequest.self, from: body)
        return encodeJSON(.ok, try await service.importProxy(request: payload))
      case .pickProxyFile:
        return encodeJSON(.ok, try await service.pickProxyYAMLFile())
      case .testProxy:
        return encodeJSON(.ok, await service.testProxyConnectivity())
      }
    } catch let error as UIServiceError {
      return encodeJSON(error.status, APIErrorResponse(error: error.message))
    } catch {
      return encodeJSON(.internalServerError, APIErrorResponse(error: error.localizedDescription))
    }
  }

  private static func decodeJSON<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
    guard !data.isEmpty else {
      throw UIServiceError(.badRequest, "Request body is required.")
    }
    do {
      return try JSONDecoder().decode(type, from: data)
    } catch {
      throw UIServiceError(.badRequest, "Invalid JSON payload: \(error.localizedDescription)")
    }
  }

  private static func encodeJSON<T: Encodable>(_ status: HTTPResponseStatus, _ value: T)
    -> RouteResponse
  {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    if let data = try? encoder.encode(value) {
      return RouteResponse(status: status, body: data)
    }
    return RouteResponse(
      status: .internalServerError,
      body: Data("{\"error\":\"Failed to encode JSON response\"}".utf8)
    )
  }

  private static func writeJSONError(
    to channel: any Channel,
    status: HTTPResponseStatus,
    message: String,
    keepAlive: Bool
  ) {
    let payload = encodeJSON(status, APIErrorResponse(error: message))
    writeResponse(
      to: channel,
      status: payload.status,
      contentType: "application/json; charset=utf-8",
      body: payload.body,
      keepAlive: keepAlive
    )
  }

  private static func writeResponse(
    to channel: any Channel,
    status: HTTPResponseStatus,
    contentType: String,
    body: Data,
    keepAlive: Bool
  ) {
    guard channel.isActive else { return }
    var headers = HTTPHeaders()
    headers.add(name: "Content-Type", value: contentType)
    headers.add(name: "Content-Length", value: "\(body.count)")
    headers.add(name: "Cache-Control", value: "no-store")
    headers.add(name: "X-Content-Type-Options", value: "nosniff")
    headers.add(name: "Connection", value: keepAlive ? "keep-alive" : "close")

    let head = HTTPResponseHead(version: .http1_1, status: status, headers: headers)
    var buf = channel.allocator.buffer(capacity: body.count)
    buf.writeBytes(body)

    channel.write(HTTPServerResponsePart.head(head), promise: nil)
    if !body.isEmpty {
      channel.write(HTTPServerResponsePart.body(.byteBuffer(buf)), promise: nil)
    }
    let writeFuture = channel.writeAndFlush(HTTPServerResponsePart.end(nil))
    if !keepAlive {
      writeFuture.whenComplete { _ in
        channel.close(promise: nil)
      }
    }
  }

  private static func isValidHostHeader(_ rawHost: String?, port: Int?) -> Bool {
    guard let rawHost else { return false }
    let host = rawHost.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    if host == "127.0.0.1" || host == "localhost" {
      return true
    }
    if let port {
      return host == "127.0.0.1:\(port)" || host == "localhost:\(port)"
    }
    return false
  }

  private static func constantTimeEquals(_ lhs: String, _ rhs: String) -> Bool {
    let a = Array(lhs.utf8)
    let b = Array(rhs.utf8)
    guard a.count == b.count else { return false }
    var diff: UInt8 = 0
    for i in 0..<a.count {
      diff |= a[i] ^ b[i]
    }
    return diff == 0
  }
}
