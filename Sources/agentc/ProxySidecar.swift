import AgentIsolation
import Foundation
import Subprocess
import Synchronization

#if canImport(Darwin)
  import Darwin
#elseif canImport(Glibc)
  import Glibc
#elseif canImport(Musl)
  import Musl
#endif

struct VMProxyNode: Codable, Sendable, Equatable {
  let name: String
  let type: String
  let server: String
  let port: Int
  let rawConfigJSON: String
}

struct VMProxyConfig: Codable, Sendable, Equatable {
  var enabled: Bool
  var sourceInput: String
  var selectedNode: String?
  var landingProxy: String?
  var nodes: [VMProxyNode]
  var updatedAt: String?

  init(
    enabled: Bool = false,
    sourceInput: String = "",
    selectedNode: String? = nil,
    landingProxy: String? = nil,
    nodes: [VMProxyNode] = [],
    updatedAt: String? = nil
  ) {
    self.enabled = enabled
    self.sourceInput = sourceInput
    self.selectedNode = selectedNode
    self.landingProxy = landingProxy
    self.nodes = nodes
    self.updatedAt = updatedAt
  }
}

enum ProxySidecarError: Error, LocalizedError, CustomStringConvertible {
  case mihomoNotFound
  case noNodesFound(String)
  case invalidLandingProxy(String)
  case startupFailed(String)

  var description: String {
    switch self {
    case .mihomoNotFound:
      return "Built-in mihomo proxy engine not found. Bundle it in agentc.app or install ~/.agentc/bin/mihomo."
    case .noNodesFound(let detail):
      return "No valid proxy nodes found: \(detail)"
    case .invalidLandingProxy(let detail):
      return "Invalid landing SOCKS5 proxy: \(detail)"
    case .startupFailed(let detail):
      return "Failed to start built-in global proxy sidecar: \(detail)"
    }
  }

  var errorDescription: String? { description }
}

enum VMProxyStore {
  static var defaultConfigURL: URL {
    MigrationCheck.homeDir.appendingPathComponent(".agentc/proxy-profile.json")
  }

  static func load(from url: URL = defaultConfigURL) -> VMProxyConfig {
    guard let data = try? Data(contentsOf: url),
      let decoded = try? JSONDecoder().decode(VMProxyConfig.self, from: data)
    else {
      return VMProxyConfig()
    }
    return decoded
  }

  static func save(_ config: VMProxyConfig, to url: URL = defaultConfigURL) throws {
    let dir = url.deletingLastPathComponent()
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    var data = try encoder.encode(config)
    data.append(0x0A)
    try data.write(to: url, options: .atomic)
    try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
  }

  static func resolveMihomoBinary() -> URL? {
    let fm = FileManager.default
    var candidates: [URL] = []

    #if os(macOS)
      if let resURL = Bundle.main.resourceURL {
        candidates.append(resURL.appendingPathComponent("mihomo"))
      }
    #endif

    if let arg0 = CommandLine.arguments.first, !arg0.isEmpty {
      let resolvedExe = URL(fileURLWithPath: arg0).resolvingSymlinksInPath()
      candidates.append(
        resolvedExe
          .deletingLastPathComponent()
          .deletingLastPathComponent()
          .appendingPathComponent("Resources/mihomo")
      )
    }

    candidates.append(MigrationCheck.homeDir.appendingPathComponent(".agentc/bin/mihomo"))
    candidates.append(
      URL(fileURLWithPath: "/Applications/Clash Party.app/Contents/Resources/sidecar/mihomo"))
    candidates.append(URL(fileURLWithPath: "/opt/homebrew/bin/mihomo"))
    candidates.append(URL(fileURLWithPath: "/usr/local/bin/mihomo"))

    return candidates.first { fm.isExecutableFile(atPath: $0.path) }
  }
}

enum VMProxyParser {
  struct LandingSocks5: Sendable, Equatable {
    let host: String
    let port: Int
    let username: String?
    let password: String?
  }

  static func parseLandingSocks5(_ raw: String) throws -> LandingSocks5 {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let comps = URLComponents(string: trimmed),
      let scheme = comps.scheme?.lowercased(),
      (scheme == "socks5" || scheme == "socks"),
      let host = comps.host, !host.isEmpty,
      let port = comps.port, (1...65535).contains(port)
    else {
      throw ProxySidecarError.invalidLandingProxy("Expected socks5://[user:pass@]host:port.")
    }
    return LandingSocks5(
      host: host,
      port: port,
      username: comps.user?.isEmpty == false ? comps.user : nil,
      password: comps.password?.isEmpty == false ? comps.password : nil
    )
  }

  static func importNodes(from rawInput: String) async throws -> [VMProxyNode] {
    let trimmed = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else {
      throw ProxySidecarError.noNodesFound("Input is empty.")
    }

    if (trimmed.hasPrefix("http://") || trimmed.hasPrefix("https://")),
      !trimmed.contains("\n"),
      let url = URL(string: trimmed)
    {
      let text = try await fetchSubscription(url: url)
      let nodes = parsePayload(text)
      guard !nodes.isEmpty else {
        throw ProxySidecarError.noNodesFound("Subscription did not contain recognizable proxy nodes.")
      }
      return nodes
    }

    if !trimmed.contains("\n") {
      let expandedPath: String
      if trimmed.hasPrefix("~/") {
        expandedPath = MigrationCheck.homeDir.appendingPathComponent(String(trimmed.dropFirst(2))).path
      } else {
        expandedPath = trimmed
      }
      var isDir: ObjCBool = false
      if FileManager.default.fileExists(atPath: expandedPath, isDirectory: &isDir), !isDir.boolValue,
        let fileText = try? String(contentsOfFile: expandedPath, encoding: .utf8)
      {
        let nodes = parsePayload(fileText)
        guard !nodes.isEmpty else {
          throw ProxySidecarError.noNodesFound("YAML file did not contain recognizable proxy nodes.")
        }
        return nodes
      }
    }

    let nodes = parsePayload(trimmed)
    guard !nodes.isEmpty else {
      throw ProxySidecarError.noNodesFound(
        "Supported formats: vless://, vmess://, trojan://, ss://, hysteria2://, socks5://, or Clash YAML proxies."
      )
    }
    return nodes
  }

  static func parsePayload(_ raw: String) -> [VMProxyNode] {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.isEmpty { return [] }

    // 1. Try direct share links
    let directLinks = parseShareLinks(trimmed)
    if !directLinks.isEmpty {
      return deduplicateNames(directLinks)
    }

    // 2. Try base64-decoded subscription text (standard airport format)
    if !trimmed.contains("\n") || trimmed.allSatisfy({ $0.isASCII && !$0.isWhitespace || $0.isNewline }) {
      let compact = trimmed.replacingOccurrences(of: "\r", with: "")
        .replacingOccurrences(of: "\n", with: "")
      if let decoded = decodeBase64Flexible(compact),
        let decodedText = String(data: decoded, encoding: .utf8)
      {
        let decodedLinks = parseShareLinks(decodedText)
        if !decodedLinks.isEmpty {
          return deduplicateNames(decodedLinks)
        }
      }
    }

    // 3. Try Clash / Mihomo YAML proxies section
    let yamlNodes = parseClashYAMLProxies(trimmed)
    if !yamlNodes.isEmpty {
      return deduplicateNames(yamlNodes)
    }

    return []
  }

  private static func fetchSubscription(url: URL) async throws -> String {
    var req = URLRequest(url: url)
    req.timeoutInterval = 20
    req.setValue("clash-verge/v2.0 mihomo", forHTTPHeaderField: "User-Agent")
    let (data, response) = try await URLSession.shared.data(for: req)
    guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
      let code = (response as? HTTPURLResponse)?.statusCode ?? 0
      throw ProxySidecarError.noNodesFound("Subscription HTTP status \(code).")
    }
    guard let text = String(data: data, encoding: .utf8), !text.isEmpty else {
      throw ProxySidecarError.noNodesFound("Empty subscription body.")
    }
    return text
  }

  private static func parseShareLinks(_ text: String) -> [VMProxyNode] {
    var nodes: [VMProxyNode] = []
    for rawLine in text.split(whereSeparator: \.isNewline) {
      let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !line.isEmpty else { continue }
      if let node = parseSingleShareLink(line) {
        nodes.append(node)
      }
    }
    return nodes
  }

  private static func parseSingleShareLink(_ link: String) -> VMProxyNode? {
    let lower = link.lowercased()
    if lower.hasPrefix("vless://") { return parseVLESS(link) }
    if lower.hasPrefix("trojan://") { return parseTrojan(link) }
    if lower.hasPrefix("ss://") { return parseShadowsocks(link) }
    if lower.hasPrefix("vmess://") { return parseVMess(link) }
    if lower.hasPrefix("hysteria2://") || lower.hasPrefix("hy2://") { return parseHysteria2(link) }
    if lower.hasPrefix("socks5://") || lower.hasPrefix("socks://") { return parseSocks5Link(link) }
    return nil
  }

  private static func parseVLESS(_ link: String) -> VMProxyNode? {
    guard let comps = URLComponents(string: link),
      let host = comps.host, !host.isEmpty,
      let uuid = comps.user, !uuid.isEmpty
    else { return nil }
    let port = comps.port ?? 443
    let q = queryMap(comps)
    let name = decodedFragment(comps) ?? "\(host):\(port)"

    var dict: [String: Any] = [
      "name": name,
      "type": "vless",
      "server": host,
      "port": port,
      "uuid": uuid,
      "udp": true,
    ]

    let security = (q["security"] ?? "").lowercased()
    if security == "tls" || security == "reality" {
      dict["tls"] = true
    }
    if let sni = q["sni"] ?? q["servername"], !sni.isEmpty {
      dict["servername"] = sni
    }
    if let fp = q["fp"], !fp.isEmpty {
      dict["client-fingerprint"] = fp
    }
    if let flow = q["flow"], !flow.isEmpty {
      dict["flow"] = flow
    }
    if security == "reality" {
      var realityOpts: [String: Any] = [:]
      if let pbk = q["pbk"], !pbk.isEmpty { realityOpts["public-key"] = pbk }
      if let sid = q["sid"], !sid.isEmpty { realityOpts["short-id"] = sid }
      if !realityOpts.isEmpty { dict["reality-opts"] = realityOpts }
    }
    if q["allowInsecure"] == "1" || q["insecure"] == "1" {
      dict["skip-cert-verify"] = true
    }

    let netType = (q["type"] ?? "tcp").lowercased()
    if netType != "tcp" && !netType.isEmpty {
      dict["network"] = netType
      if netType == "ws" {
        var wsOpts: [String: Any] = [:]
        if let path = q["path"], !path.isEmpty { wsOpts["path"] = path }
        if let wsHost = q["host"], !wsHost.isEmpty { wsOpts["headers"] = ["Host": wsHost] }
        if !wsOpts.isEmpty { dict["ws-opts"] = wsOpts }
      } else if netType == "grpc" {
        if let svc = q["serviceName"], !svc.isEmpty {
          dict["grpc-opts"] = ["grpc-service-name": svc]
        }
      }
    }

    return makeNode(name: name, type: "vless", server: host, port: port, dict: dict)
  }

  private static func parseTrojan(_ link: String) -> VMProxyNode? {
    guard let comps = URLComponents(string: link),
      let host = comps.host, !host.isEmpty,
      let password = comps.user, !password.isEmpty
    else { return nil }
    let port = comps.port ?? 443
    let q = queryMap(comps)
    let name = decodedFragment(comps) ?? "\(host):\(port)"

    var dict: [String: Any] = [
      "name": name,
      "type": "trojan",
      "server": host,
      "port": port,
      "password": password,
      "udp": true,
    ]
    if let sni = q["sni"] ?? q["peer"], !sni.isEmpty { dict["sni"] = sni }
    if q["allowInsecure"] == "1" || q["insecure"] == "1" { dict["skip-cert-verify"] = true }
    if let fp = q["fp"], !fp.isEmpty { dict["client-fingerprint"] = fp }
    let netType = (q["type"] ?? "").lowercased()
    if netType == "ws" {
      dict["network"] = "ws"
      var wsOpts: [String: Any] = [:]
      if let path = q["path"], !path.isEmpty { wsOpts["path"] = path }
      if let wsHost = q["host"], !wsHost.isEmpty { wsOpts["headers"] = ["Host": wsHost] }
      if !wsOpts.isEmpty { dict["ws-opts"] = wsOpts }
    } else if netType == "grpc", let svc = q["serviceName"], !svc.isEmpty {
      dict["network"] = "grpc"
      dict["grpc-opts"] = ["grpc-service-name": svc]
    }
    return makeNode(name: name, type: "trojan", server: host, port: port, dict: dict)
  }

  private static func parseShadowsocks(_ link: String) -> VMProxyNode? {
    let withoutScheme = String(link.dropFirst(5))
    let fragmentSplit = withoutScheme.split(separator: "#", maxSplits: 1)
    let mainPart = String(fragmentSplit[0])
    let fragName = fragmentSplit.count > 1 ? String(fragmentSplit[1]).removingPercentEncoding : nil

    let corePart = String(mainPart.split(separator: "?", maxSplits: 1)[0])
    var method = ""
    var password = ""
    var server = ""
    var port = 0

    if let atIdx = corePart.lastIndex(of: "@") {
      let userInfoRaw = String(corePart[..<atIdx])
      let hostPort = String(corePart[corePart.index(after: atIdx)...])
      let decodedUser =
        decodeBase64Flexible(userInfoRaw).flatMap { String(data: $0, encoding: .utf8) }
        ?? userInfoRaw.removingPercentEncoding ?? userInfoRaw
      guard let colon = decodedUser.firstIndex(of: ":") else { return nil }
      method = String(decodedUser[..<colon])
      password = String(decodedUser[decodedUser.index(after: colon)...])
      guard let (h, p) = splitHostPort(hostPort) else { return nil }
      server = h
      port = p
    } else if let decoded = decodeBase64Flexible(corePart).flatMap({
      String(data: $0, encoding: .utf8)
    }),
      let atIdx = decoded.lastIndex(of: ":")
    {
      let _ = atIdx
      guard let atPos = decoded.lastIndex(of: "@") else { return nil }
      let creds = String(decoded[..<atPos])
      let hostPort = String(decoded[decoded.index(after: atPos)...])
      guard let colon = creds.firstIndex(of: ":"),
        let (h, p) = splitHostPort(hostPort)
      else { return nil }
      method = String(creds[..<colon])
      password = String(creds[creds.index(after: colon)...])
      server = h
      port = p
    } else {
      return nil
    }

    guard !method.isEmpty, !server.isEmpty, port > 0 else { return nil }
    let name = (fragName?.isEmpty == false ? fragName! : "\(server):\(port)")
    let dict: [String: Any] = [
      "name": name,
      "type": "ss",
      "server": server,
      "port": port,
      "cipher": method,
      "password": password,
      "udp": true,
    ]
    return makeNode(name: name, type: "ss", server: server, port: port, dict: dict)
  }

  private static func parseVMess(_ link: String) -> VMProxyNode? {
    let encoded = String(link.dropFirst(8)).trimmingCharacters(in: .whitespacesAndNewlines)
    guard let data = decodeBase64Flexible(encoded),
      let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
      let server = obj["add"] as? String, !server.isEmpty,
      let uuid = obj["id"] as? String, !uuid.isEmpty
    else { return nil }
    let port: Int
    if let p = obj["port"] as? Int {
      port = p
    } else if let pStr = obj["port"] as? String, let p = Int(pStr) {
      port = p
    } else {
      return nil
    }
    let name = (obj["ps"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "\(server):\(port)"
    let aid = (obj["aid"] as? Int) ?? Int((obj["aid"] as? String) ?? "0") ?? 0
    var dict: [String: Any] = [
      "name": name,
      "type": "vmess",
      "server": server,
      "port": port,
      "uuid": uuid,
      "alterId": aid,
      "cipher": (obj["scy"] as? String) ?? "auto",
      "udp": true,
    ]
    if (obj["tls"] as? String)?.lowercased() == "tls" {
      dict["tls"] = true
      if let sni = obj["sni"] as? String, !sni.isEmpty { dict["servername"] = sni }
    }
    if let net = obj["net"] as? String, net == "ws" {
      dict["network"] = "ws"
      var wsOpts: [String: Any] = [:]
      if let path = obj["path"] as? String, !path.isEmpty { wsOpts["path"] = path }
      if let host = obj["host"] as? String, !host.isEmpty { wsOpts["headers"] = ["Host": host] }
      if !wsOpts.isEmpty { dict["ws-opts"] = wsOpts }
    }
    return makeNode(name: name, type: "vmess", server: server, port: port, dict: dict)
  }

  private static func parseHysteria2(_ link: String) -> VMProxyNode? {
    let normalized = link.lowercased().hasPrefix("hy2://")
      ? "hysteria2://" + link.dropFirst(6)
      : link
    guard let comps = URLComponents(string: normalized),
      let host = comps.host, !host.isEmpty,
      let password = comps.user, !password.isEmpty
    else { return nil }
    let port = comps.port ?? 443
    let q = queryMap(comps)
    let name = decodedFragment(comps) ?? "\(host):\(port)"

    var dict: [String: Any] = [
      "name": name,
      "type": "hysteria2",
      "server": host,
      "port": port,
      "password": password,
    ]
    if let sni = q["sni"], !sni.isEmpty { dict["sni"] = sni }
    if q["insecure"] == "1" || q["allowInsecure"] == "1" { dict["skip-cert-verify"] = true }
    if let obfs = q["obfs"], !obfs.isEmpty {
      dict["obfs"] = obfs
      if let obfsPass = q["obfs-password"], !obfsPass.isEmpty {
        dict["obfs-password"] = obfsPass
      }
    }
    return makeNode(name: name, type: "hysteria2", server: host, port: port, dict: dict)
  }

  private static func parseSocks5Link(_ link: String) -> VMProxyNode? {
    let normalized = link.lowercased().hasPrefix("socks://")
      ? "socks5://" + link.dropFirst(8)
      : link
    guard let comps = URLComponents(string: normalized),
      let host = comps.host, !host.isEmpty,
      let port = comps.port, port > 0
    else { return nil }
    let name = decodedFragment(comps) ?? "\(host):\(port)"
    var dict: [String: Any] = [
      "name": name,
      "type": "socks5",
      "server": host,
      "port": port,
      "udp": true,
    ]
    if let user = comps.user, !user.isEmpty { dict["username"] = user }
    if let pass = comps.password, !pass.isEmpty { dict["password"] = pass }
    return makeNode(name: name, type: "socks5", server: host, port: port, dict: dict)
  }

  /// Parses Clash / Mihomo YAML `proxies:` entries (both inline `{...}` flow maps and multi-line block maps).
  private static func parseClashYAMLProxies(_ yaml: String) -> [VMProxyNode] {
    var nodes: [VMProxyNode] = []
    let lines = yaml.components(separatedBy: .newlines)
    var inProxiesSection = !yaml.contains("proxies:")
    var currentBlock: [String: Any]? = nil
    var blockFieldIndent = 0
    var nestedKey: String? = nil
    var nestedDict: [String: Any] = [:]

    func flushNested() {
      if let key = nestedKey, !nestedDict.isEmpty {
        currentBlock?[key] = nestedDict
      }
      nestedKey = nil
      nestedDict = [:]
    }

    func flushBlock() {
      flushNested()
      guard let dict = currentBlock else { return }
      currentBlock = nil
      if let name = dict["name"] as? String,
        let type = dict["type"] as? String,
        let server = dict["server"] as? String,
        let port = intFromAny(dict["port"]),
        let node = makeNode(name: name, type: type, server: server, port: port, dict: dict)
      {
        nodes.append(node)
      }
    }

    for rawLine in lines {
      let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
      if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
      let indent = rawLine.prefix { $0 == " " || $0 == "\t" }.count

      if indent == 0 && !trimmed.hasPrefix("-") {
        flushBlock()
        inProxiesSection = trimmed.hasPrefix("proxies:")
        continue
      }
      guard inProxiesSection else { continue }

      if trimmed.hasPrefix("- {") && trimmed.hasSuffix("}") {
        flushBlock()
        let inner = String(trimmed.dropFirst(2))
        if let dict = parseFlowYAMLMap(inner),
          let name = dict["name"] as? String,
          let type = dict["type"] as? String,
          let server = dict["server"] as? String,
          let port = intFromAny(dict["port"]),
          let node = makeNode(name: name, type: type, server: server, port: port, dict: dict)
        {
          nodes.append(node)
        }
        continue
      }

      if trimmed.hasPrefix("- ") {
        flushBlock()
        blockFieldIndent = indent + 2
        let rest = String(trimmed.dropFirst(2)).trimmingCharacters(in: .whitespaces)
        if let (k, v) = parseKeyValue(rest) {
          currentBlock = [k: v]
        } else if rest.hasSuffix(":") {
          currentBlock = [:]
        }
      } else if currentBlock != nil {
        if indent > blockFieldIndent, let _ = nestedKey, let (k, v) = parseKeyValue(trimmed) {
          nestedDict[k] = v
        } else {
          flushNested()
          if trimmed.hasSuffix(":"), let colon = trimmed.firstIndex(of: ":") {
            let key = String(trimmed[..<colon]).trimmingCharacters(in: .whitespaces)
              .trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
            if !key.isEmpty {
              nestedKey = key
              nestedDict = [:]
            }
          } else if let (k, v) = parseKeyValue(trimmed) {
            currentBlock?[k] = v
          }
        }
      }
    }
    flushBlock()
    return nodes
  }

  private static func parseFlowYAMLMap(_ raw: String) -> [String: Any]? {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard trimmed.hasPrefix("{"), trimmed.hasSuffix("}") else { return nil }
    let inner = String(trimmed.dropFirst().dropLast())
    var result: [String: Any] = [:]
    var current = ""
    var inSingle = false
    var inDouble = false
    var depth = 0

    func commitToken(_ token: String) {
      let t = token.trimmingCharacters(in: .whitespaces)
      guard !t.isEmpty, let (k, v) = parseKeyValue(t) else { return }
      result[k] = v
    }

    for ch in inner {
      if ch == "'" && !inDouble { inSingle.toggle() }
      else if ch == "\"" && !inSingle { inDouble.toggle() }
      else if !inSingle && !inDouble {
        if ch == "{" || ch == "[" { depth += 1 }
        else if ch == "}" || ch == "]" { depth = max(0, depth - 1) }
        else if ch == "," && depth == 0 {
          commitToken(current)
          current = ""
          continue
        }
      }
      current.append(ch)
    }
    commitToken(current)
    return result.isEmpty ? nil : result
  }

  private static func parseKeyValue(_ line: String) -> (String, Any)? {
    guard let colon = line.firstIndex(of: ":") else { return nil }
    let key = String(line[..<colon]).trimmingCharacters(in: .whitespaces)
      .trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
    let valStr = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
    guard !key.isEmpty, !valStr.isEmpty else { return nil }
    if valStr.hasPrefix("{") && valStr.hasSuffix("}"), let nested = parseFlowYAMLMap(valStr) {
      return (key, nested)
    }
    if valStr == "true" { return (key, true) }
    if valStr == "false" { return (key, false) }
    if let i = Int(valStr) { return (key, i) }
    let unquoted = valStr.trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
    return (key, unquoted)
  }

  private static func intFromAny(_ raw: Any?) -> Int? {
    if let i = raw as? Int { return i }
    if let s = raw as? String { return Int(s) }
    return nil
  }

  private static func makeNode(
    name: String,
    type: String,
    server: String,
    port: Int,
    dict: [String: Any]
  ) -> VMProxyNode? {
    guard let data = try? JSONSerialization.data(withJSONObject: dict, options: [.sortedKeys]),
      let json = String(data: data, encoding: .utf8)
    else { return nil }
    return VMProxyNode(name: name, type: type, server: server, port: port, rawConfigJSON: json)
  }

  private static func deduplicateNames(_ nodes: [VMProxyNode]) -> [VMProxyNode] {
    var counts: [String: Int] = [:]
    return nodes.map { node in
      let seen = counts[node.name, default: 0]
      counts[node.name] = seen + 1
      guard seen > 0 else { return node }
      let uniqueName = "\(node.name) (\(seen + 1))"
      if let data = node.rawConfigJSON.data(using: .utf8),
        var obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
      {
        obj["name"] = uniqueName
        if let updated = makeNode(
          name: uniqueName, type: node.type, server: node.server, port: node.port, dict: obj)
        {
          return updated
        }
      }
      return VMProxyNode(
        name: uniqueName, type: node.type, server: node.server, port: node.port,
        rawConfigJSON: node.rawConfigJSON)
    }
  }

  private static func queryMap(_ comps: URLComponents) -> [String: String] {
    var map: [String: String] = [:]
    for item in comps.queryItems ?? [] {
      if let val = item.value {
        map[item.name] = val
      }
    }
    return map
  }

  private static func decodedFragment(_ comps: URLComponents) -> String? {
    guard let frag = comps.fragment, !frag.isEmpty else { return nil }
    return frag.removingPercentEncoding ?? frag
  }

  private static func splitHostPort(_ raw: String) -> (String, Int)? {
    if raw.hasPrefix("["), let close = raw.firstIndex(of: "]") {
      let host = String(raw[raw.index(after: raw.startIndex)..<close])
      let after = raw[raw.index(after: close)...]
      guard after.hasPrefix(":"), let port = Int(after.dropFirst()) else { return nil }
      return (host, port)
    }
    guard let colon = raw.lastIndex(of: ":") else { return nil }
    let host = String(raw[..<colon])
    guard let port = Int(raw[raw.index(after: colon)...]), !host.isEmpty else { return nil }
    return (host, port)
  }

  private static func decodeBase64Flexible(_ raw: String) -> Data? {
    var s = raw
      .replacingOccurrences(of: "-", with: "+")
      .replacingOccurrences(of: "_", with: "/")
    let rem = s.count % 4
    if rem != 0 {
      s += String(repeating: "=", count: 4 - rem)
    }
    return Data(base64Encoded: s)
  }
}

final class ProxySidecar: Sendable {
  let socks5Proxy: SOCKS5Proxy
  let selectedNodeName: String
  private let process: Process
  private let workDir: URL
  private let stopped = Mutex(false)

  private init(
    socks5Proxy: SOCKS5Proxy,
    selectedNodeName: String,
    process: Process,
    workDir: URL
  ) {
    self.socks5Proxy = socks5Proxy
    self.selectedNodeName = selectedNodeName
    self.process = process
    self.workDir = workDir
  }

  deinit {
    stop()
  }

  func stop() {
    let shouldStop = stopped.withLock { state -> Bool in
      if state { return false }
      state = true
      return true
    }
    guard shouldStop else { return }
    if process.isRunning {
      process.terminate()
    }
    try? FileManager.default.removeItem(at: workDir)
  }

  static func start(config: VMProxyConfig, dns: SOCKS5DNS = .default) async throws -> ProxySidecar {
    guard let mihomoBin = VMProxyStore.resolveMihomoBinary() else {
      throw ProxySidecarError.mihomoNotFound
    }
    guard
      let node = config.nodes.first(where: { $0.name == config.selectedNode })
        ?? config.nodes.first,
      let nodeData = node.rawConfigJSON.data(using: .utf8),
      var primaryProxy = try? JSONSerialization.jsonObject(with: nodeData) as? [String: Any]
    else {
      throw ProxySidecarError.noNodesFound("No selected proxy node in built-in proxy profile.")
    }

    let primaryName = "__agentc_exit__"
    primaryProxy["name"] = primaryName
    var proxies: [[String: Any]] = [primaryProxy]
    var finalExitName = primaryName

    var routeLabel = node.name

    if let rawLanding = config.landingProxy?.trimmingCharacters(in: .whitespacesAndNewlines),
      !rawLanding.isEmpty,
      rawLanding != node.name
    {
      let landingName = "__agentc_landing__"
      if let landingNode = config.nodes.first(where: { $0.name == rawLanding }),
        let landingData = landingNode.rawConfigJSON.data(using: .utf8),
        var landingDict = try? JSONSerialization.jsonObject(with: landingData) as? [String: Any]
      {
        landingDict["name"] = landingName
        landingDict["dialer-proxy"] = primaryName
        proxies.append(landingDict)
        finalExitName = landingName
        routeLabel = "\(node.name) → \(landingNode.name)"
      } else {
        let parsedLanding = try VMProxyParser.parseLandingSocks5(rawLanding)
        var landingDict: [String: Any] = [
          "name": landingName,
          "type": "socks5",
          "server": parsedLanding.host,
          "port": parsedLanding.port,
          "udp": true,
          "dialer-proxy": primaryName,
        ]
        if let user = parsedLanding.username { landingDict["username"] = user }
        if let pass = parsedLanding.password { landingDict["password"] = pass }
        proxies.append(landingDict)
        finalExitName = landingName
        routeLabel = "\(node.name) → \(parsedLanding.host):\(parsedLanding.port)"
      }
    }

    let port = try allocateEphemeralLoopbackPort()
    let workDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("agentc-proxy-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)

    // YAML 1.2 is a strict superset of JSON; writing JSON avoids YAML escaping issues
    // and enforces 100% global proxy routing with zero DIRECT rules.
    let mihomoConfig: [String: Any] = [
      "socks-port": Int(port),
      "bind-address": "127.0.0.1",
      "allow-lan": false,
      "mode": "global",
      "log-level": "silent",
      "ipv6": false,
      "proxies": proxies,
      "proxy-groups": [
        [
          "name": "GLOBAL",
          "type": "select",
          "proxies": [finalExitName],
        ]
      ],
      "rules": ["MATCH,\(finalExitName)"],
    ]

    let configFile = workDir.appendingPathComponent("config.yaml")
    let configData = try JSONSerialization.data(withJSONObject: mihomoConfig, options: [.prettyPrinted])
    try configData.write(to: configFile, options: .atomic)
    try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: configFile.path)

    let proc = Process()
    proc.executableURL = mihomoBin
    proc.arguments = ["-d", workDir.path, "-f", configFile.path]
    proc.standardOutput = FileHandle.nullDevice
    let errPipe = Pipe()
    proc.standardError = errPipe

    do {
      try proc.run()
    } catch {
      try? FileManager.default.removeItem(at: workDir)
      throw ProxySidecarError.startupFailed(error.localizedDescription)
    }

    let ready = await waitForLoopbackPort(port: port, process: proc, timeoutSeconds: 4.0)
    guard ready else {
      if proc.isRunning { proc.terminate() }
      let errData = errPipe.fileHandleForReading.availableData
      let errText = String(data: errData, encoding: .utf8)?
        .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
      try? FileManager.default.removeItem(at: workDir)
      throw ProxySidecarError.startupFailed(
        errText.isEmpty ? "Timed out waiting for local SOCKS5 port \(port)." : errText
      )
    }

    let socks = try SOCKS5Proxy(
      url: "socks5://127.0.0.1:\(port)",
      dns: dns,
      routeLabel: routeLabel
    )
    return ProxySidecar(
      socks5Proxy: socks,
      selectedNodeName: node.name,
      process: proc,
      workDir: workDir
    )
  }

  private static func allocateEphemeralLoopbackPort() throws -> UInt16 {
    let fd = socket(AF_INET, SOCK_STREAM, 0)
    guard fd >= 0 else {
      throw ProxySidecarError.startupFailed("Could not allocate local socket.")
    }
    defer { close(fd) }

    var addr = sockaddr_in()
    #if os(macOS)
      addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    #endif
    addr.sin_family = sa_family_t(AF_INET)
    addr.sin_port = 0
    addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))

    let bindResult = withUnsafePointer(to: &addr) { ptr in
      ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
        bind(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
      }
    }
    guard bindResult == 0 else {
      throw ProxySidecarError.startupFailed("Could not bind ephemeral loopback port.")
    }

    var boundAddr = sockaddr_in()
    var len = socklen_t(MemoryLayout<sockaddr_in>.size)
    let nameResult = withUnsafeMutablePointer(to: &boundAddr) { ptr in
      ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
        getsockname(fd, sockPtr, &len)
      }
    }
    guard nameResult == 0 else {
      throw ProxySidecarError.startupFailed("Could not read bound port.")
    }
    return UInt16(bigEndian: boundAddr.sin_port)
  }

  private static func waitForLoopbackPort(
    port: UInt16,
    process: Process,
    timeoutSeconds: Double
  ) async -> Bool {
    let deadline = Date().addingTimeInterval(timeoutSeconds)
    while Date() < deadline {
      if !process.isRunning { return false }
      if canConnectLoopback(port: port) { return true }
      try? await Task.sleep(for: .milliseconds(60))
    }
    return false
  }

  private static func canConnectLoopback(port: UInt16) -> Bool {
    let fd = socket(AF_INET, SOCK_STREAM, 0)
    guard fd >= 0 else { return false }
    defer { close(fd) }

    var addr = sockaddr_in()
    #if os(macOS)
      addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    #endif
    addr.sin_family = sa_family_t(AF_INET)
    addr.sin_port = port.bigEndian
    addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))

    let res = withUnsafePointer(to: &addr) { ptr in
      ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
        connect(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
      }
    }
    return res == 0
  }
}
