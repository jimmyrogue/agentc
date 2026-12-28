import AgentIsolation
import Foundation
import Subprocess
import Synchronization

#if canImport(FoundationNetworking)
  import FoundationNetworking
#endif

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

struct RouteGeoSnapshot: Codable, Sendable, Equatable {
  let exitIP: String?
  let country: String?
  let countryCode: String?
  let city: String?
  let timezone: String
  let updatedAt: String
  var landingBlocksDNS53: Bool?

  init(
    exitIP: String?,
    country: String?,
    countryCode: String?,
    city: String?,
    timezone: String,
    updatedAt: String,
    landingBlocksDNS53: Bool? = nil
  ) {
    self.exitIP = exitIP
    self.country = country
    self.countryCode = countryCode
    self.city = city
    self.timezone = timezone
    self.updatedAt = updatedAt
    self.landingBlocksDNS53 = landingBlocksDNS53
  }
}

struct VMProxyConfig: Codable, Sendable, Equatable {
  var enabled: Bool
  var sourceInput: String
  var selectedNode: String?
  var landingProxy: String?
  var nodes: [VMProxyNode]
  var updatedAt: String?
  var autoSyncTimezone: Bool
  var routeGeoCache: [String: RouteGeoSnapshot]

  var activeRouteKey: String {
    "\(selectedNode ?? "")->\(landingProxy ?? "")"
  }

  func resolved(for identity: ProfileIdentity?) -> VMProxyConfig {
    var copy = self
    guard let identity else { return copy }
    if let prefNode = identity.preferredProxyNode?.trimmingCharacters(in: .whitespacesAndNewlines),
      !prefNode.isEmpty,
      copy.nodes.contains(where: { $0.name == prefNode })
    {
      copy.selectedNode = prefNode
    }
    if let prefLanding = identity.preferredLandingProxy?.trimmingCharacters(in: .whitespacesAndNewlines),
      !prefLanding.isEmpty
    {
      copy.landingProxy = prefLanding == "__none__" ? nil : prefLanding
    }
    return copy
  }

  func cachedGeo(for identity: ProfileIdentity?) -> RouteGeoSnapshot? {
    routeGeoCache[resolved(for: identity).activeRouteKey]
  }

  init(
    enabled: Bool = false,
    sourceInput: String = "",
    selectedNode: String? = nil,
    landingProxy: String? = nil,
    nodes: [VMProxyNode] = [],
    updatedAt: String? = nil,
    autoSyncTimezone: Bool = true,
    routeGeoCache: [String: RouteGeoSnapshot] = [:]
  ) {
    self.enabled = enabled
    self.sourceInput = sourceInput
    self.selectedNode = selectedNode
    self.landingProxy = landingProxy
    self.nodes = nodes
    self.updatedAt = updatedAt
    self.autoSyncTimezone = autoSyncTimezone
    self.routeGeoCache = routeGeoCache
  }

  private enum CodingKeys: String, CodingKey {
    case enabled, sourceInput, selectedNode, landingProxy, nodes, updatedAt
    case autoSyncTimezone, routeGeoCache
  }

  init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
    sourceInput = try c.decodeIfPresent(String.self, forKey: .sourceInput) ?? ""
    selectedNode = try c.decodeIfPresent(String.self, forKey: .selectedNode)
    landingProxy = try c.decodeIfPresent(String.self, forKey: .landingProxy)
    nodes = try c.decodeIfPresent([VMProxyNode].self, forKey: .nodes) ?? []
    updatedAt = try c.decodeIfPresent(String.self, forKey: .updatedAt)
    autoSyncTimezone = try c.decodeIfPresent(Bool.self, forKey: .autoSyncTimezone) ?? true
    routeGeoCache = try c.decodeIfPresent([String: RouteGeoSnapshot].self, forKey: .routeGeoCache) ?? [:]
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

struct DetectedProxySource: Codable, Sendable, Equatable, Identifiable {
  var id: String { configPath }
  let appName: String
  let configPath: String
  let nodeCount: Int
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

    if let resolvedExe = ExecutableLocation.url {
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

  /// Scans common macOS Clash / Mihomo client profile directories for ready-to-import YAML configs.
  static func detectLocalProxyConfigs() -> [DetectedProxySource] {
    #if os(macOS)
      let fm = FileManager.default
      let home = MigrationCheck.homeDir
      let appSupport = home.appendingPathComponent("Library/Application Support", isDirectory: true)

      let searchTargets: [(appName: String, dir: URL)] = [
        ("Clash Party", appSupport.appendingPathComponent("clash-party/profiles", isDirectory: true)),
        ("Mihomo Party", appSupport.appendingPathComponent("mihomo-party/profiles", isDirectory: true)),
        (
          "Clash Verge",
          appSupport.appendingPathComponent(
            "io.github.clash-verge-rev.clash-verge-rev/profiles", isDirectory: true)
        ),
        ("FlClash", appSupport.appendingPathComponent("com.follow.clash/profiles", isDirectory: true)),
        ("ClashX", home.appendingPathComponent(".config/clash", isDirectory: true)),
      ]

      var results: [DetectedProxySource] = []
      var seenPaths: Set<String> = []

      for target in searchTargets {
        guard let entries = try? fm.contentsOfDirectory(
          at: target.dir,
          includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey, .fileSizeKey],
          options: [.skipsHiddenFiles]
        ) else {
          continue
        }

        let yamlFiles = entries.filter { url in
          let ext = url.pathExtension.lowercased()
          guard ext == "yaml" || ext == "yml" else { return false }
          let vals = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
          guard vals?.isRegularFile == true else { return false }
          let size = vals?.fileSize ?? 0
          return size > 64 && size < 8 * 1024 * 1024
        }.sorted { lhs, rhs in
          let lDate = (try? lhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
          let rDate = (try? rhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
          return lDate > rDate
        }

        for file in yamlFiles.prefix(4) {
          let stdPath = file.standardizedFileURL.path
          guard seenPaths.insert(stdPath).inserted else { continue }
          guard let raw = try? String(contentsOf: file, encoding: .utf8) else { continue }
          let nodes = VMProxyParser.parsePayload(raw)
          if !nodes.isEmpty {
            results.append(
              DetectedProxySource(
                appName: target.appName,
                configPath: stdPath,
                nodeCount: nodes.count
              )
            )
            break
          }
        }
      }
      return results
    #else
      return []
    #endif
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
    var itemIndent = 0
    var blockFieldIndent = 0
    var nestedKey: String? = nil
    var nestedDict: [String: Any] = [:]
    var nestedList: [Any] = []

    func flushNested() {
      if let key = nestedKey {
        if !nestedList.isEmpty {
          currentBlock?[key] = nestedList
        } else if !nestedDict.isEmpty {
          currentBlock?[key] = nestedDict
        }
      }
      nestedKey = nil
      nestedDict = [:]
      nestedList = []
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

      if trimmed.hasPrefix("- {") && trimmed.hasSuffix("}") && (currentBlock == nil || indent <= itemIndent) {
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

      if trimmed.hasPrefix("- ") && (currentBlock == nil || indent <= itemIndent) {
        flushBlock()
        itemIndent = indent
        blockFieldIndent = indent + 2
        let rest = String(trimmed.dropFirst(2)).trimmingCharacters(in: .whitespaces)
        if let (k, v) = parseKeyValue(rest) {
          currentBlock = [k: v]
        } else if rest.hasSuffix(":") {
          currentBlock = [:]
        }
      } else if currentBlock != nil {
        if nestedKey != nil && trimmed.hasPrefix("- ") && indent >= blockFieldIndent {
          let itemVal = String(trimmed.dropFirst(2))
            .trimmingCharacters(in: .whitespaces)
            .trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
          if !itemVal.isEmpty {
            nestedList.append(itemVal)
          }
        } else if indent > blockFieldIndent, nestedKey != nil, let (k, v) = parseKeyValue(trimmed) {
          nestedDict[k] = v
        } else {
          flushNested()
          if trimmed.hasSuffix(":"), let colon = trimmed.firstIndex(of: ":") {
            let key = String(trimmed[..<colon]).trimmingCharacters(in: .whitespaces)
              .trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
            if !key.isEmpty {
              nestedKey = key
              nestedDict = [:]
              nestedList = []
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

struct ProxyConnectivityResult: Codable, Sendable, Equatable {
  let ok: Bool
  let route: String
  let dnsOk: Bool
  let dnsLatencyMs: Int?
  let httpOk: Bool
  let httpLatencyMs: Int?
  let exitIP: String?
  let apiOk: Bool?
  let apiLatencyMs: Int?
  let countryCode: String?
  let country: String?
  let city: String?
  let isp: String?
  let asn: String?
  let isHosting: Bool?
  let isProxy: Bool?
  let isMobile: Bool?
  let cloudflareExitIP: String?
  let dualExitConsistent: Bool?
  let unsupportedRegion: Bool?
  let verdict: String?
  let error: String?
}

final class ProxySidecar: Sendable {
  let socks5Proxy: SOCKS5Proxy
  let selectedNodeName: String
  let routeLabel: String
  var httpProxyPort: UInt16 { socks5Proxy.port }
  var httpProxyURL: String { "http://127.0.0.1:\(socks5Proxy.port)" }
  private let process: Process
  private let workDir: URL
  private let logFile: URL?
  private let logTask: Task<Void, Never>?
  private let warmupTask: Task<Void, Never>?
  private let stopped = Mutex(false)

  private init(
    socks5Proxy: SOCKS5Proxy,
    selectedNodeName: String,
    routeLabel: String,
    process: Process,
    workDir: URL,
    logFile: URL? = nil,
    logTask: Task<Void, Never>? = nil,
    warmupTask: Task<Void, Never>? = nil
  ) {
    self.socks5Proxy = socks5Proxy
    self.selectedNodeName = selectedNodeName
    self.routeLabel = routeLabel
    self.process = process
    self.workDir = workDir
    self.logFile = logFile
    self.logTask = logTask
    self.warmupTask = warmupTask
  }

  deinit {
    stop()
  }

  var isRunning: Bool {
    !stopped.withLock { $0 } && process.isRunning
  }

  func readCapturedLogs() -> String {
    guard let logFile, let text = try? String(contentsOf: logFile, encoding: .utf8) else {
      return ""
    }
    return text
  }

  func stop() {
    let shouldStop = stopped.withLock { state -> Bool in
      if state { return false }
      state = true
      return true
    }
    guard shouldStop else { return }
    warmupTask?.cancel()
    logTask?.cancel()
    if process.isRunning {
      process.terminate()
      let deadline = Date().addingTimeInterval(0.5)
      while process.isRunning && Date() < deadline {
        usleep(20_000)
      }
      if process.isRunning {
        _ = kill(process.processIdentifier, SIGKILL)
        process.waitUntilExit()
      }
    }
    try? FileManager.default.removeItem(at: workDir)
  }

  /// Checks via `proc_pidpath` or `/proc` (with `proc_name` / `PROC_PIDTBSDINFO` fallback when a running
  /// binary's previous `.app` bundle was unlinked during an atomic update) that `pid` still
  /// belongs to the expected executable and is not a zombie before signaling or listing.
  static func isProcessNamed(_ pid: Int32, matching expectedSubstr: String) -> Bool {
    guard pid > 1 else { return false }
    let needle = expectedSubstr.lowercased()

    #if canImport(Darwin)
      var bsd = proc_bsdinfo()
      let bsdSize = Int32(MemoryLayout<proc_bsdinfo>.stride)
      let bsdLen = proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &bsd, bsdSize)
      if bsdLen == bsdSize && bsd.pbi_status == 5 {
        // SZOMB == 5: exited zombie process
        return false
      }

      var pathBuf = [UInt8](repeating: 0, count: 4096)
      let len = proc_pidpath(pid, &pathBuf, UInt32(pathBuf.count))
      if len > 0 {
        let fullPath = String(decoding: pathBuf.prefix(Int(len)), as: UTF8.self)
        let base = URL(fileURLWithPath: fullPath).lastPathComponent.lowercased()
        return base.contains(needle)
      }

      var nameBuf = [UInt8](repeating: 0, count: 256)
      let nameLen = proc_name(pid, &nameBuf, UInt32(nameBuf.count))
      if nameLen > 0 {
        let procName = String(decoding: nameBuf.prefix { $0 != 0 }, as: UTF8.self).lowercased()
        if procName.contains(needle) {
          return true
        }
      }

      if bsdLen == bsdSize {
        let pbiName = withUnsafePointer(to: bsd.pbi_name) { ptr in
          ptr.withMemoryRebound(to: CChar.self, capacity: Int(MAXCOMLEN * 2)) {
            String(cString: $0).lowercased()
          }
        }
        if !pbiName.isEmpty && pbiName.contains(needle) {
          return true
        }
        let pbiComm = withUnsafePointer(to: bsd.pbi_comm) { ptr in
          ptr.withMemoryRebound(to: CChar.self, capacity: Int(MAXCOMLEN)) {
            String(cString: $0).lowercased()
          }
        }
        if !pbiComm.isEmpty && pbiComm.contains(needle) {
          return true
        }
      }

      return false
    #else
      // "pid (name) state …": the name may itself contain spaces and parentheses.
      guard let data = FileManager.default.contents(atPath: "/proc/\(pid)/stat") else {
        return false
      }
      let stat = String(decoding: data, as: UTF8.self)
      guard let open = stat.firstIndex(of: "("), let close = stat.lastIndex(of: ")"),
        open < close, !stat[close...].hasPrefix(") Z")
      else { return false }

      let link = "/proc/\(pid)/exe"
      if let path = try? FileManager.default.destinationOfSymbolicLink(atPath: link) {
        return URL(fileURLWithPath: path).lastPathComponent.lowercased().contains(needle)
      }
      return stat[stat.index(after: open)..<close].lowercased().contains(needle)
    #endif
  }

  /// Sends SIGTERM and escalates to SIGKILL if the target mihomo process does not exit promptly.
  private static func terminateMihomoProcess(_ pid: Int32, graceSeconds: TimeInterval = 0.35) {
    guard isProcessNamed(pid, matching: "mihomo") else { return }
    _ = kill(pid, SIGTERM)
    let deadline = Date().addingTimeInterval(graceSeconds)
    while Date() < deadline {
      if kill(pid, 0) != 0 && errno == ESRCH { return }
      usleep(20_000)
    }
    if isProcessNamed(pid, matching: "mihomo") {
      _ = kill(pid, SIGKILL)
    }
  }

  #if os(macOS)
    /// Extracts argv tokens for a running macOS process via `KERN_PROCARGS2`.
    static func processArguments(for pid: Int32) -> [String]? {
      guard pid > 1 else { return nil }
      var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
      var size: Int = 0
      guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else {
        return nil
      }
      var buffer = [UInt8](repeating: 0, count: size)
      guard sysctl(&mib, 3, &buffer, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else {
        return nil
      }
      let argc: Int32 = buffer.withUnsafeBytes { raw in
        raw.load(as: Int32.self)
      }
      guard argc > 0, argc < 4096 else { return nil }

      var index = MemoryLayout<Int32>.size
      let end = min(size, buffer.count)
      while index < end && buffer[index] != 0 { index += 1 }
      while index < end && buffer[index] == 0 { index += 1 }

      var args: [String] = []
      args.reserveCapacity(Int(argc))
      while index < end && args.count < Int(argc) {
        let start = index
        while index < end && buffer[index] != 0 { index += 1 }
        if index > start {
          args.append(String(decoding: buffer[start..<index], as: UTF8.self))
        }
        index += 1
      }
      return args
    }

    static func isOrphanedAgentcMihomoArguments(_ args: [String]) -> Bool {
      args.contains { $0.contains("agentc-proxy-") }
    }

    /// Scans the macOS process table for orphaned (`ppid == 1`) agentc `mihomo` sidecars whose
    /// temporary `agentc-proxy-*` directory was already deleted. Never touches live child proxies
    /// (`ppid != 1`) or third-party mihomo instances whose argv lacks `agentc-proxy-`.
    private static func reapOrphanedMihomoProcessesFromProcessTable() {
      let estimatedCount = proc_listallpids(nil, 0)
      guard estimatedCount > 0 else { return }
      let capacity = Int(estimatedCount) + 64
      var pids = [Int32](repeating: 0, count: capacity)
      let writtenCount = proc_listallpids(&pids, Int32(capacity * MemoryLayout<Int32>.stride))
      guard writtenCount > 0 else { return }

      let selfPid = getpid()
      let selfUid = getuid()
      let bsdSize = Int32(MemoryLayout<proc_bsdinfo>.stride)
      let fm = FileManager.default

      for idx in 0..<min(Int(writtenCount), pids.count) {
        let pid = pids[idx]
        guard pid > 1, pid != selfPid else { continue }
        var bsd = proc_bsdinfo()
        let bsdLen = proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &bsd, bsdSize)
        guard bsdLen == bsdSize,
          bsd.pbi_status != 5,
          bsd.pbi_uid == selfUid,
          bsd.pbi_ppid == 1
        else { continue }
        guard isProcessNamed(pid, matching: "mihomo") else { continue }
        guard let args = processArguments(for: pid), isOrphanedAgentcMihomoArguments(args) else {
          continue
        }
        terminateMihomoProcess(pid)
        if let dIndex = args.firstIndex(of: "-d"), dIndex + 1 < args.count {
          let dirPath = args[dIndex + 1]
          if URL(fileURLWithPath: dirPath).lastPathComponent.hasPrefix("agentc-proxy-") {
            try? fm.removeItem(atPath: dirPath)
          }
        }
      }
    }
  #endif

  /// Reaps any orphaned mihomo sidecar processes and deletes temp config dirs
  /// left behind by a previously crashed or SIGKILL'd agentc process.
  static func cleanupOrphanedSidecars() {
    let fm = FileManager.default
    let tmp = fm.temporaryDirectory
    if let entries = try? fm.contentsOfDirectory(
      at: tmp, includingPropertiesForKeys: [.contentModificationDateKey])
    {
      let now = Date()
      for dir in entries where dir.lastPathComponent.hasPrefix("agentc-proxy-") {
        let ownerFile = dir.appendingPathComponent("owner.pid")
        let mihomoFile = dir.appendingPathComponent("mihomo.pid")

        var ownerDead = false
        if let rawOwner = try? String(contentsOf: ownerFile, encoding: .utf8).trimmingCharacters(
          in: .whitespacesAndNewlines),
          let ownerPid = Int32(rawOwner), ownerPid > 1
        {
          if kill(ownerPid, 0) != 0 && errno == ESRCH {
            ownerDead = true
          }
        } else if let mtime = (try? dir.resourceValues(forKeys: [.contentModificationDateKey]))?
          .contentModificationDate,
          now.timeIntervalSince(mtime) > 120
        {
          ownerDead = true
        }

        guard ownerDead else { continue }

        if let rawMihomo = try? String(contentsOf: mihomoFile, encoding: .utf8).trimmingCharacters(
          in: .whitespacesAndNewlines),
          let mihomoPid = Int32(rawMihomo)
        {
          terminateMihomoProcess(mihomoPid)
        }
        try? fm.removeItem(at: dir)
      }
    }
    #if os(macOS)
      reapOrphanedMihomoProcessesFromProcessTable()
    #endif
  }

  static func buildMihomoConfig(
    socksPort: UInt16,
    dnsPort: UInt16?,
    proxies: [[String: Any]],
    primaryName: String,
    finalExitName: String,
    logLevel: String,
    useDoH: Bool,
    usePrimaryDNSFallback: Bool,
    blockQUIC: Bool = false
  ) -> [String: Any] {
    var config: [String: Any] = [
      // mixed-port serves both HTTP CONNECT (required by Bun/Claude Code) and SOCKS5
      // on the same loopback port with zero extra proxy processes.
      "mixed-port": Int(socksPort),
      "bind-address": "127.0.0.1",
      "allow-lan": false,
      "mode": "rule",
      "log-level": logLevel,
      "ipv6": false,
      "proxies": proxies,
    ]
    // Many static-residential SOCKS5 landing providers drop TLS handshakes to payment
    // gateways (*.stripe.com) on their SOCKS5 server as an anti-carding policy. In chained
    // mode (primaryName != finalExitName), route Stripe iframe/tokenization domains via the
    // dedicated transit hop while keeping all Anthropic/Claude traffic on finalExitName.
    let paymentGatewayRules: [String] =
      (primaryName != finalExitName)
      ? [
        "DOMAIN-SUFFIX,stripe.com,\(primaryName)",
        "DOMAIN-SUFFIX,stripe.network,\(primaryName)",
        "DOMAIN-SUFFIX,stripecdn.com,\(primaryName)",
      ]
      : []

    let quicBlockRules: [String] = blockQUIC ? ["AND,((NETWORK,UDP),(DST-PORT,443)),REJECT"] : []

    if useDoH, let dnsPort {
      var dnsConfig: [String: Any] = [
        "enable": true,
        "listen": "127.0.0.1:\(dnsPort)",
        "ipv6": false,
        "enhanced-mode": "normal",
        "cache-algorithm": "arc",
        "proxy-server-nameserver": ["system"],
        "direct-nameserver": ["system"],
        "nameserver": [
          "https://1.1.1.1/dns-query#\(finalExitName)",
          "https://8.8.8.8/dns-query#\(finalExitName)",
        ],
      ]
      if primaryName != finalExitName {
        dnsConfig["nameserver-policy"] = [
          "+.stripe.com": "https://1.1.1.1/dns-query#\(primaryName)",
          "+.stripe.network": "https://1.1.1.1/dns-query#\(primaryName)",
          "+.stripecdn.com": "https://1.1.1.1/dns-query#\(primaryName)",
        ]
      }
      config["dns"] = dnsConfig
      config["rules"] =
        ["AND,((IP-CIDR,127.0.0.1/32,no-resolve),(DST-PORT,\(dnsPort))),DIRECT"]
        + quicBlockRules
        + paymentGatewayRules
        + ["MATCH,\(finalExitName)"]
    } else {
      let prefixRules: [String] = usePrimaryDNSFallback ? ["DST-PORT,53,\(primaryName)"] : []
      config["rules"] = prefixRules + quicBlockRules + paymentGatewayRules + ["MATCH,\(finalExitName)"]
    }
    return config
  }

  static func serializeMihomoConfig(_ config: [String: Any]) throws -> Data {
    try JSONSerialization.data(
      withJSONObject: config,
      options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    )
  }

  static func start(
    config: VMProxyConfig,
    dns: SOCKS5DNS = .default,
    useDoH: Bool = true,
    logLevel: String = "silent",
    sessionId: String? = nil,
    workspacePath: String? = nil,
    streamErrorsToTelemetry: Bool = false,
    forcePrimaryDNS: Bool = false,
    blockQUIC: Bool = false
  ) async throws -> ProxySidecar {
    cleanupOrphanedSidecars()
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
    let effectiveUseDoH = useDoH && dns == .default
    var dnsPort: UInt16? = nil
    if effectiveUseDoH {
      var candidate = try allocateEphemeralLoopbackPort()
      if candidate == port {
        candidate = try allocateEphemeralLoopbackPort()
      }
      dnsPort = candidate
    }
    let workDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("agentc-proxy-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)
    try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: workDir.path)
    try? "\(getpid())\n".write(
      to: workDir.appendingPathComponent("owner.pid"), atomically: true, encoding: .utf8)

    // YAML 1.2 is a strict superset of JSON; writing JSON avoids YAML escaping issues
    // and enforces 100% proxy routing with zero DIRECT rules.
    // In DoH mode, Mihomo's local DNS listener forwards HTTPS/443 queries through finalExitName
    // so residential proxies that block port 53 still resolve GeoDNS at the exit IP.
    let cachedBlocksDNS53 = config.routeGeoCache[config.activeRouteKey]?.landingBlocksDNS53 == true
    let usePrimaryDNSFallback =
      !effectiveUseDoH && finalExitName != primaryName && (forcePrimaryDNS || cachedBlocksDNS53)
    let mihomoConfig = buildMihomoConfig(
      socksPort: port,
      dnsPort: dnsPort,
      proxies: proxies,
      primaryName: primaryName,
      finalExitName: finalExitName,
      logLevel: logLevel,
      useDoH: effectiveUseDoH,
      usePrimaryDNSFallback: usePrimaryDNSFallback,
      blockQUIC: blockQUIC
    )

    let configFile = workDir.appendingPathComponent("config.yaml")
    let configData = try serializeMihomoConfig(mihomoConfig)
    try configData.write(to: configFile, options: .atomic)
    try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: configFile.path)

    let proc = Process()
    proc.executableURL = mihomoBin
    proc.arguments = ["-d", workDir.path, "-f", configFile.path]
    let logFileURL: URL?
    var logPipe: Pipe?
    if streamErrorsToTelemetry {
      let pipe = Pipe()
      proc.standardOutput = pipe
      proc.standardError = pipe
      logPipe = pipe
      logFileURL = nil
    } else if logLevel != "silent" {
      let lf = workDir.appendingPathComponent("mihomo.log")
      FileManager.default.createFile(atPath: lf.path, contents: nil)
      let handle = try FileHandle(forWritingTo: lf)
      proc.standardOutput = handle
      proc.standardError = handle
      logFileURL = lf
    } else {
      proc.standardOutput = FileHandle.nullDevice
      proc.standardError = FileHandle.nullDevice
      logFileURL = nil
    }

    do {
      try proc.run()
    } catch {
      try? FileManager.default.removeItem(at: workDir)
      throw ProxySidecarError.startupFailed(error.localizedDescription)
    }
    try? "\(proc.processIdentifier)\n".write(
      to: workDir.appendingPathComponent("mihomo.pid"), atomically: true, encoding: .utf8)

    let ready = await waitForLoopbackPort(
      port: port,
      dnsPort: dnsPort,
      process: proc,
      timeoutSeconds: 4.0
    )
    guard ready else {
      if proc.isRunning {
        // Not SIGTERM: on Linux the child can inherit a signal mask that blocks it.
        _ = kill(proc.processIdentifier, SIGKILL)
        proc.waitUntilExit()
      }
      var errText =
        logFileURL.flatMap { try? String(contentsOf: $0, encoding: .utf8) }?
        .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
      if errText.isEmpty, let pipe = logPipe {
        try? pipe.fileHandleForWriting.close()
        let raw = pipe.fileHandleForReading.readDataToEndOfFile()
        errText = String(decoding: raw, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
      }
      try? FileManager.default.removeItem(at: workDir)
      throw ProxySidecarError.startupFailed(
        errText.isEmpty ? "Timed out waiting for local SOCKS5 port \(port)." : errText
      )
    }

    let telemetryTask: Task<Void, Never>?
    if let pipe = logPipe {
      let capturedRoute = routeLabel
      let capturedSession = sessionId
      let capturedWorkspace = workspacePath
      telemetryTask = Task.detached(priority: .utility) {
        let reader = pipe.fileHandleForReading
        var buffer = Data()
        var lastErrorMsg = ""
        var lastErrorAt = Date.distantPast
        while !Task.isCancelled {
          let chunk = reader.availableData
          if chunk.isEmpty { break }
          buffer.append(chunk)
          while let nl = buffer.firstIndex(of: 0x0A) {
            let lineData = buffer.subdata(in: buffer.startIndex..<nl)
            buffer.removeSubrange(buffer.startIndex...nl)
            guard let line = String(data: lineData, encoding: .utf8) else { continue }
            let lower = line.lowercased()
            guard lower.contains("level=warning") || lower.contains("level=error") else { continue }
            if lower.contains("shutting down") || lower.contains("graceful shutdown") {
              continue
            }
            let hint = Self.extractMihomoErrorHint(from: line) ?? line.trimmingCharacters(in: .whitespacesAndNewlines)
            let now = Date()
            if hint == lastErrorMsg && now.timeIntervalSince(lastErrorAt) < 5.0 {
              continue
            }
            lastErrorMsg = hint
            lastErrorAt = now
            TelemetryStore.shared.recordEvent(
              TelemetryEvent(
                sessionId: capturedSession,
                workspacePath: capturedWorkspace,
                kind: .error,
                title: "Proxy · \(capturedRoute)",
                detail: String(line.prefix(500)),
                ok: false,
                errorMessage: String(hint.prefix(260))
              )
            )
          }
        }
      }
    } else {
      telemetryTask = nil
    }

    let effectiveDNS: SOCKS5DNS
    let warmupTask: Task<Void, Never>?
    if let dnsPort {
      effectiveDNS = try SOCKS5DNS(url: "tcp://127.0.0.1:\(dnsPort)")
      // Pre-warm Mihomo's upstream DoH HTTP/2 connection in the background while
      // the VM boots so the first guest DNS query avoids the ~2s cold handshake.
      warmupTask = Task.detached(priority: .utility) {
        Self.warmDoHListener(dnsPort: dnsPort)
      }
    } else {
      effectiveDNS = dns
      warmupTask = nil
    }
    let socks = try SOCKS5Proxy(
      url: "socks5://127.0.0.1:\(port)",
      dns: effectiveDNS,
      routeLabel: routeLabel
    )
    let sidecar = ProxySidecar(
      socks5Proxy: socks,
      selectedNodeName: node.name,
      routeLabel: routeLabel,
      process: proc,
      workDir: workDir,
      logFile: logFileURL,
      logTask: telemetryTask,
      warmupTask: warmupTask
    )

    // For non-DoH chained proxies whose port-53 support hasn't been probed yet, verify DNS
    // over the landing node once; if the residential proxy blocks port 53, transparently
    // restart with port-53 routed via primaryName and remember that in routeGeoCache.
    if !effectiveUseDoH && finalExitName != primaryName && !forcePrimaryDNS
      && config.routeGeoCache[config.activeRouteKey]?.landingBlocksDNS53 == nil
    {
      let probeHost = effectiveDNS.host
      let probePort = effectiveDNS.port
      let dnsOK = await Task.detached {
        probeDNSOverSOCKS5(port: port, dnsHost: probeHost, dnsPort: probePort).0
      }.value
      var latest = VMProxyStore.load()
      if var snap = latest.routeGeoCache[config.activeRouteKey] {
        snap.landingBlocksDNS53 = !dnsOK
        latest.routeGeoCache[config.activeRouteKey] = snap
      } else {
        latest.routeGeoCache[config.activeRouteKey] = RouteGeoSnapshot(
          exitIP: nil,
          country: nil,
          countryCode: nil,
          city: nil,
          timezone: "",
          updatedAt: "",
          landingBlocksDNS53: !dnsOK
        )
      }
      try? VMProxyStore.save(latest)
      if !dnsOK {
        sidecar.stop()
        return try await start(
          config: config,
          dns: dns,
          useDoH: useDoH,
          logLevel: logLevel,
          sessionId: sessionId,
          workspacePath: workspacePath,
          streamErrorsToTelemetry: streamErrorsToTelemetry,
          forcePrimaryDNS: true
        )
      }
    }

    return sidecar
  }

  static let unsupportedRegionCodes: Set<String> = [
    "CN", "HK", "MO", "RU", "BY", "KP", "IR", "CU", "SY",
  ]

  static func testConnectivity(config: VMProxyConfig) async -> ProxyConnectivityResult {
    let sidecar: ProxySidecar
    do {
      sidecar = try await start(config: config, logLevel: "warning")
    } catch {
      return ProxyConnectivityResult(
        ok: false,
        route: config.selectedNode ?? "",
        dnsOk: false,
        dnsLatencyMs: nil,
        httpOk: false,
        httpLatencyMs: nil,
        exitIP: nil,
        apiOk: false,
        apiLatencyMs: nil,
        countryCode: nil,
        country: nil,
        city: nil,
        isp: nil,
        asn: nil,
        isHosting: nil,
        isProxy: nil,
        isMobile: nil,
        cloudflareExitIP: nil,
        dualExitConsistent: nil,
        unsupportedRegion: nil,
        verdict: "blocked",
        error: error.localizedDescription
      )
    }
    defer { sidecar.stop() }

    let port = sidecar.socks5Proxy.port
    let dnsHost = sidecar.socks5Proxy.dns.host
    let dnsPort = sidecar.socks5Proxy.dns.port
    let route = sidecar.routeLabel

    async let dnsTask: (Bool, Int?, String?) = Task.detached {
      probeDNSOverSOCKS5(port: port, dnsHost: dnsHost, dnsPort: dnsPort)
    }.value

    async let intelTask: IPIntelProbeResult = Task.detached {
      probeIPIntelligenceOverSOCKS5(port: port)
    }.value

    async let cfTask: (String?, String?) = Task.detached {
      probeCloudflareTraceOverSOCKS5(port: port)
    }.value

    async let apiTask: (Bool, Int?, String?) = Task.detached {
      probeTargetDomainOverSOCKS5(port: port, url: "https://api.anthropic.com")
    }.value

    let (dnsOk, dnsMs, dnsErr) = await dnsTask
    let intel = await intelTask
    let (cfIP, cfLoc) = await cfTask
    let (apiOk, apiMs, apiErr) = await apiTask

    let httpOk = intel.ok
    let httpMs = intel.latencyMs
    let exitIP = intel.ip ?? cfIP
    let routeCC = (intel.countryCode ?? cfLoc ?? config.routeGeoCache[config.activeRouteKey]?.countryCode)?.uppercased()
    let isUnsupported = routeCC.map { Self.unsupportedRegionCodes.contains($0) }
    let dualConsistent: Bool?
    if let eIP = intel.ip, let cIP = cfIP, !eIP.isEmpty, !cIP.isEmpty {
      dualConsistent = (eIP == cIP)
    } else {
      dualConsistent = nil
    }

    var errorMessage: String? = nil
    if !dnsOk || !httpOk || !apiOk {
      let mihomoHint = extractMihomoErrorHint(from: sidecar.readCapturedLogs())
      if let mihomoHint {
        errorMessage = mihomoHint
      } else if !dnsOk, let dnsErr {
        errorMessage = "DNS: \(dnsErr)"
      } else if !httpOk, let httpErr = intel.error {
        errorMessage = httpErr
      } else if !apiOk, let apiErr {
        errorMessage = "api.anthropic.com: \(apiErr)"
      }
    }

    let overallOk = dnsOk && httpOk && apiOk
    let verdict: String
    if !overallOk || isUnsupported == true {
      verdict = "blocked"
    } else if intel.isHosting == true || intel.isProxy == true || dualConsistent == false {
      verdict = "datacenter"
    } else {
      verdict = "clean"
    }

    return ProxyConnectivityResult(
      ok: overallOk,
      route: route,
      dnsOk: dnsOk,
      dnsLatencyMs: dnsMs,
      httpOk: httpOk,
      httpLatencyMs: httpMs,
      exitIP: exitIP,
      apiOk: apiOk,
      apiLatencyMs: apiMs,
      countryCode: routeCC,
      country: intel.country,
      city: intel.city,
      isp: intel.isp,
      asn: intel.asn,
      isHosting: intel.isHosting,
      isProxy: intel.isProxy,
      isMobile: intel.isMobile,
      cloudflareExitIP: cfIP,
      dualExitConsistent: dualConsistent,
      unsupportedRegion: isUnsupported,
      verdict: verdict,
      error: errorMessage
    )
  }

  private static func extractMihomoErrorHint(from logs: String) -> String? {
    for line in logs.split(whereSeparator: \.isNewline) {
      let s = String(line)
      if let range = s.range(of: "error: ") {
        var msg = String(s[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
        if msg.hasSuffix("\"") { msg.removeLast() }
        if !msg.isEmpty { return msg }
      }
    }
    return nil
  }

  /// Sends a single lightweight DNS-over-TCP query directly to the local Mihomo
  /// DNS listener so the upstream DoH HTTPS/2 connection through the exit proxy
  /// is established during VM boot rather than stalling the guest's first lookup.
  static func warmDoHListener(dnsPort: UInt16) {
    let fd = socket(AF_INET, SocketConstants.stream, 0)
    guard fd >= 0 else { return }
    defer { close(fd) }

    #if canImport(Darwin)
      var noSigPipe: Int32 = 1
      _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))
    #endif
    var tv = timeval(tv_sec: 5, tv_usec: 0)
    _ = setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
    _ = setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

    var addr = sockaddr_in()
    #if canImport(Darwin)
      addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    #endif
    addr.sin_family = sa_family_t(AF_INET)
    addr.sin_port = dnsPort.bigEndian
    addr.sin_addr.s_addr = inet_addr("127.0.0.1")

    let connected = withUnsafePointer(to: &addr) {
      $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
        connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
      }
    }
    guard connected == 0 else { return }

    // DNS A query for one.one.one.one (TCP 2-byte length prefix).
    let query: [UInt8] = [
      0x13, 0x37, 0x01, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
      3, 0x6f, 0x6e, 0x65,
      3, 0x6f, 0x6e, 0x65,
      3, 0x6f, 0x6e, 0x65,
      3, 0x6f, 0x6e, 0x65,
      0x00, 0x00, 0x01, 0x00, 0x01,
    ]
    let framed: [UInt8] = [UInt8((query.count >> 8) & 0xFF), UInt8(query.count & 0xFF)] + query
    let sent = framed.withUnsafeBytes { buf -> Int in
      guard let base = buf.baseAddress else { return -1 }
      return send(fd, base, buf.count, SocketConstants.sendFlags)
    }
    guard sent == framed.count else { return }

    var header = [UInt8](repeating: 0, count: 2)
    guard recv(fd, &header, 2, SocketConstants.waitAll) == 2 else { return }
    let respLen = (Int(header[0]) << 8) | Int(header[1])
    guard respLen >= 12, respLen <= 4096 else { return }
    var discard = [UInt8](repeating: 0, count: respLen)
    _ = recv(fd, &discard, respLen, SocketConstants.waitAll)
  }

  private static func probeDNSOverSOCKS5(
    port: UInt16,
    dnsHost: String = "1.1.1.1",
    dnsPort: UInt16 = 53
  ) -> (Bool, Int?, String?) {
    let octets = dnsHost.split(separator: ".").compactMap { UInt8($0) }
    guard octets.count == 4 else {
      return (false, nil, "Invalid DNS IPv4 host \(dnsHost)")
    }
    let start = DispatchTime.now()
    let fd = socket(AF_INET, SocketConstants.stream, 0)
    guard fd >= 0 else { return (false, nil, "socket failed") }
    defer { close(fd) }

    #if canImport(Darwin)
      var noSigPipe: Int32 = 1
      _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))
    #endif
    var tv = timeval(tv_sec: 6, tv_usec: 0)
    _ = setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
    _ = setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

    var addr = sockaddr_in()
    #if os(macOS)
      addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    #endif
    addr.sin_family = sa_family_t(AF_INET)
    addr.sin_port = port.bigEndian
    addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))

    let conn = withUnsafePointer(to: &addr) { ptr in
      ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
        connect(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
      }
    }
    guard conn == 0 else { return (false, nil, "local SOCKS5 connect failed") }

    func sendAll(_ bytes: [UInt8]) -> Bool {
      bytes.withUnsafeBytes { buf in
        var sent = 0
        while sent < buf.count {
          let n = send(
            fd, buf.baseAddress!.advanced(by: sent), buf.count - sent, SocketConstants.sendFlags)
          if n <= 0 { return false }
          sent += n
        }
        return true
      }
    }

    func recvExact(_ count: Int) -> [UInt8]? {
      var out = [UInt8](repeating: 0, count: count)
      var got = 0
      while got < count {
        let n = out.withUnsafeMutableBytes { buf in
          recv(fd, buf.baseAddress!.advanced(by: got), count - got, 0)
        }
        if n <= 0 { return nil }
        got += n
      }
      return out
    }

    // SOCKS5 no-auth greeting + CONNECT <dnsHost>:<dnsPort>
    let dnsPortHi = UInt8((dnsPort >> 8) & 0xFF)
    let dnsPortLo = UInt8(dnsPort & 0xFF)
    guard sendAll([0x05, 0x01, 0x00]),
      let greet = recvExact(2), greet == [0x05, 0x00],
      sendAll([
        0x05, 0x01, 0x00, 0x01,
        octets[0], octets[1], octets[2], octets[3],
        dnsPortHi, dnsPortLo,
      ]),
      let rep = recvExact(10), rep[0] == 0x05, rep[1] == 0x00
    else {
      return (false, nil, "SOCKS5 handshake to \(dnsHost):\(dnsPort) failed")
    }

    // DNS A query for antigravity.google over TCP (2-byte length prefix)
    let dnsQuery: [UInt8] = [
      0x12, 0x34, 0x01, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
      11, 0x61, 0x6e, 0x74, 0x69, 0x67, 0x72, 0x61, 0x76, 0x69, 0x74, 0x79,
      6, 0x67, 0x6f, 0x6f, 0x67, 0x6c, 0x65, 0x00,
      0x00, 0x01, 0x00, 0x01,
    ]
    let lenHi = UInt8((dnsQuery.count >> 8) & 0xFF)
    let lenLo = UInt8(dnsQuery.count & 0xFF)
    guard sendAll([lenHi, lenLo] + dnsQuery),
      let hdr = recvExact(2)
    else {
      return (false, nil, "DNS \(dnsHost):\(dnsPort) closed or timed out")
    }
    let respLen = Int(hdr[0]) << 8 | Int(hdr[1])
    guard respLen >= 12, recvExact(respLen) != nil else {
      return (false, nil, "Invalid DNS response")
    }
    let elapsedMs = Int((DispatchTime.now().uptimeNanoseconds - start.uptimeNanoseconds) / 1_000_000)
    return (true, elapsedMs, nil)
  }

  static func buildCurlProxyConfig(username: String, password: String) -> Data {
    func escape(_ raw: String) -> String {
      raw
        .replacingOccurrences(of: "\\", with: "\\\\")
        .replacingOccurrences(of: "\"", with: "\\\"")
        .replacingOccurrences(of: "\r", with: "")
        .replacingOccurrences(of: "\n", with: "")
    }
    let line = "proxy-user = \"\(escape(username)):\(escape(password))\"\n"
    return Data(line.utf8)
  }

  /// Runs `/usr/bin/curl` while draining stdout and stderr concurrently so
  /// responses larger than the 64 KiB pipe buffer can never deadlock `waitUntilExit()`.
  static func runCurlProcess(
    args: [String],
    stdinData: Data? = nil
  ) -> (status: Int32, stdout: Data, stderr: Data, launchError: String?) {
    let proc = Process()
    proc.executableURL = URL(fileURLWithPath: "/usr/bin/curl")
    proc.arguments = args
    let outPipe = Pipe()
    let errPipe = Pipe()
    let inPipe: Pipe?
    if stdinData != nil {
      let pipe = Pipe()
      proc.standardInput = pipe
      inPipe = pipe
    } else {
      proc.standardInput = FileHandle.nullDevice
      inPipe = nil
    }
    proc.standardOutput = outPipe
    proc.standardError = errPipe
    do {
      try proc.run()
    } catch {
      return (-1, Data(), Data(), error.localizedDescription)
    }
    let outBox = Mutex<Data>(Data())
    let errBox = Mutex<Data>(Data())
    let group = DispatchGroup()
    if let inPipe, let stdinData {
      group.enter()
      DispatchQueue.global(qos: .utility).async {
        let writer = inPipe.fileHandleForWriting
        if !stdinData.isEmpty {
          try? writer.write(contentsOf: stdinData)
        }
        try? writer.close()
        group.leave()
      }
    }
    group.enter()
    DispatchQueue.global(qos: .utility).async {
      let d = outPipe.fileHandleForReading.readDataToEndOfFile()
      outBox.withLock { $0 = d }
      group.leave()
    }
    group.enter()
    DispatchQueue.global(qos: .utility).async {
      let d = errPipe.fileHandleForReading.readDataToEndOfFile()
      errBox.withLock { $0 = d }
      group.leave()
    }
    proc.waitUntilExit()
    group.wait()
    return (proc.terminationStatus, outBox.withLock { $0 }, errBox.withLock { $0 }, nil)
  }

  private static func probeHTTPExitOverSOCKS5(port: UInt16) -> (Bool, Int?, String?, String?) {
    let start = DispatchTime.now()
    let res = runCurlProcess(args: [
      "-sS", "--max-time", "8", "--max-filesize", "65536",
      "--socks5-hostname", "127.0.0.1:\(port)",
      "https://api.ipify.org",
    ])
    if let err = res.launchError {
      return (false, nil, nil, err)
    }
    let elapsedMs = Int((DispatchTime.now().uptimeNanoseconds - start.uptimeNanoseconds) / 1_000_000)
    let outText = String(decoding: res.stdout, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    let errText = String(decoding: res.stderr, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    if res.status == 0 && !outText.isEmpty && outText.count <= 64 {
      return (true, elapsedMs, outText, nil)
    }
    return (false, elapsedMs, nil, errText.isEmpty ? "HTTPS probe failed" : errText)
  }

  private struct IPIntelProbeResult: Sendable {
    let ok: Bool
    let latencyMs: Int?
    let ip: String?
    let countryCode: String?
    let country: String?
    let city: String?
    let isp: String?
    let asn: String?
    let isHosting: Bool?
    let isProxy: Bool?
    let isMobile: Bool?
    let error: String?
  }

  private static func probeIPIntelligenceOverSOCKS5(port: UInt16) -> IPIntelProbeResult {
    let start = DispatchTime.now()
    // Prefer encrypted HTTPS GeoIP so transit/exit MITM cannot spoof region or IP metadata.
    let res = runCurlProcess(args: [
      "-sS", "--max-time", "8", "--max-filesize", "65536",
      "--socks5-hostname", "127.0.0.1:\(port)",
      "https://ipwho.is/",
    ])
    if res.launchError == nil, res.status == 0 {
      let elapsedMs = Int((DispatchTime.now().uptimeNanoseconds - start.uptimeNanoseconds) / 1_000_000)
      if let obj = try? JSONSerialization.jsonObject(with: res.stdout) as? [String: Any],
        (obj["success"] as? Bool) != false,
        let ip = obj["ip"] as? String, !ip.isEmpty
      {
        let conn = obj["connection"] as? [String: Any]
        let asnStr: String? = (conn?["asn"] as? Int).map { "AS\($0)" }
          ?? (conn?["asn"] as? String)
        return IPIntelProbeResult(
          ok: true,
          latencyMs: elapsedMs,
          ip: ip,
          countryCode: obj["country_code"] as? String,
          country: obj["country"] as? String,
          city: obj["city"] as? String,
          isp: (conn?["isp"] as? String) ?? (conn?["org"] as? String),
          asn: asnStr,
          isHosting: nil,
          isProxy: nil,
          isMobile: nil,
          error: nil
        )
      }
    }
    let fallback = probeHTTPExitOverSOCKS5(port: port)
    return IPIntelProbeResult(
      ok: fallback.0,
      latencyMs: fallback.1,
      ip: fallback.2,
      countryCode: nil,
      country: nil,
      city: nil,
      isp: nil,
      asn: nil,
      isHosting: nil,
      isProxy: nil,
      isMobile: nil,
      error: fallback.3
    )
  }

  private static func probeCloudflareTraceOverSOCKS5(port: UInt16) -> (String?, String?) {
    let res = runCurlProcess(args: [
      "-sS", "--max-time", "6", "--max-filesize", "65536",
      "--socks5-hostname", "127.0.0.1:\(port)",
      "https://www.cloudflare.com/cdn-cgi/trace",
    ])
    guard res.launchError == nil, res.status == 0 else { return (nil, nil) }
    let text = String(decoding: res.stdout, as: UTF8.self)
    var ip: String?
    var loc: String?
    for line in text.split(whereSeparator: \.isNewline) {
      if line.hasPrefix("ip=") { ip = String(line.dropFirst(3)) }
      if line.hasPrefix("loc=") { loc = String(line.dropFirst(4)) }
    }
    return (ip, loc)
  }

  private static func probeTargetDomainOverSOCKS5(port: UInt16, url: String) -> (Bool, Int?, String?) {
    let start = DispatchTime.now()
    let res = runCurlProcess(args: [
      "-sS", "-I", "--max-time", "8",
      "--socks5-hostname", "127.0.0.1:\(port)",
      "-o", "/dev/null",
      "-w", "%{http_code}",
      url,
    ])
    if let err = res.launchError {
      return (false, nil, err)
    }
    let elapsedMs = Int((DispatchTime.now().uptimeNanoseconds - start.uptimeNanoseconds) / 1_000_000)
    let codeStr = String(decoding: res.stdout, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    let errText = String(decoding: res.stderr, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    if res.status == 0, let code = Int(codeStr) {
      if code == 403 || code == 451 {
        return (false, elapsedMs, "HTTP \(code) (WAF/region blocked)")
      }
      if code == 429 || code == 529 {
        return (false, elapsedMs, "HTTP \(code) (rate-limited/overloaded)")
      }
      if (200...399).contains(code) || code == 401 || code == 404 || code == 405 {
        return (true, elapsedMs, nil)
      }
      return (false, elapsedMs, "HTTP \(code)")
    }
    return (false, elapsedMs, errText.isEmpty ? "Target HTTPS probe failed" : errText)
  }

  private static func allocateEphemeralLoopbackPort() throws -> UInt16 {
    let fd = socket(AF_INET, SocketConstants.stream, 0)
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
    dnsPort: UInt16? = nil,
    process: Process,
    timeoutSeconds: Double
  ) async -> Bool {
    let deadline = Date().addingTimeInterval(timeoutSeconds)
    while Date() < deadline {
      if !process.isRunning { return false }
      let socksReady = canConnectLoopback(port: port)
      let dnsReady = dnsPort.map { canConnectLoopback(port: $0) } ?? true
      if socksReady && dnsReady { return true }
      try? await Task.sleep(for: .milliseconds(60))
    }
    return false
  }

  private static func canConnectLoopback(port: UInt16) -> Bool {
    let fd = socket(AF_INET, SocketConstants.stream, 0)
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

struct PersonaDetectionResult: Codable, Sendable {
  let ok: Bool
  let route: String
  let exitIP: String?
  let country: String?
  let countryCode: String?
  let city: String?
  let timezone: String?
  let locale: String?
  let hostname: String
  let error: String?
}

extension ProxySidecar {
  static func randomHostname() -> String {
    ProfileIdentity.randomHostname()
  }

  /// Maps exit country code to a container-safe UTF-8 locale.
  /// Base Debian/Ubuntu agent images pre-generate `en_US.UTF-8`; using it avoids
  /// `setlocale: cannot change locale` warnings and POSIX fallback on non-US routes
  /// while the regional IANA `TZ` matches the exact exit city/country.
  static func localeForCountryCode(_ code: String?) -> String {
    switch (code ?? "").uppercased() {
    case "US", "GB", "CA", "AU", "NZ", "SG", "IE":
      return "en_US.UTF-8"
    default:
      return "en_US.UTF-8"
    }
  }

  static func detectPersona(
    config: VMProxyConfig,
    customSocks5: String? = nil,
    configURL: URL = VMProxyStore.defaultConfigURL
  ) async -> PersonaDetectionResult {
    let generatedHost = randomHostname()
    var sidecar: ProxySidecar?
    var socksArg: String?
    var socksCreds: (String, String)? = nil
    var routeLabel = "Direct"

    if config.enabled {
      do {
        let started = try await start(config: config, logLevel: "warning")
        sidecar = started
        socksArg = "127.0.0.1:\(started.socks5Proxy.port)"
        routeLabel = started.routeLabel
      } catch {
        return PersonaDetectionResult(
          ok: false,
          route: config.selectedNode ?? "Global Proxy",
          exitIP: nil,
          country: nil,
          countryCode: nil,
          city: nil,
          timezone: nil,
          locale: nil,
          hostname: generatedHost,
          error: error.localizedDescription
        )
      }
    } else if let raw = customSocks5?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
      routeLabel = raw
      if let comps = URLComponents(string: raw.contains("://") ? raw : "socks5://\(raw)"),
        let host = comps.host, !host.isEmpty,
        let port = comps.port
      {
        socksArg = "\(host):\(port)"
        if let user = comps.user, !user.isEmpty, let pass = comps.password {
          socksCreds = (user, pass)
        }
      } else {
        var stripped = raw
        for scheme in ["socks5h://", "socks5://"] where stripped.lowercased().hasPrefix(scheme) {
          stripped = String(stripped.dropFirst(scheme.count))
        }
        socksArg = stripped
      }
    }

    defer { sidecar?.stop() }

    let capturedSocks = socksArg
    let capturedCreds = socksCreds
    let geo = await Task.detached {
      probeGeoOverProxy(socks5HostPort: capturedSocks, credentials: capturedCreds)
    }.value

    if let geo = geo.info {
      if config.enabled, let tz = geo.timezone, !tz.isEmpty {
        var latest = VMProxyStore.load(from: configURL)
        let existingBlocks53 = latest.routeGeoCache[config.activeRouteKey]?.landingBlocksDNS53
        latest.routeGeoCache[config.activeRouteKey] = RouteGeoSnapshot(
          exitIP: geo.ip,
          country: geo.country,
          countryCode: geo.countryCode,
          city: geo.city,
          timezone: tz,
          updatedAt: ISO8601DateFormatter().string(from: Date()),
          landingBlocksDNS53: existingBlocks53
        )
        try? VMProxyStore.save(latest, to: configURL)
      }
      return PersonaDetectionResult(
        ok: true,
        route: routeLabel,
        exitIP: geo.ip,
        country: geo.country,
        countryCode: geo.countryCode,
        city: geo.city,
        timezone: geo.timezone,
        locale: localeForCountryCode(geo.countryCode),
        hostname: generatedHost,
        error: nil
      )
    }

    let mihomoHint = sidecar.flatMap { extractMihomoErrorHint(from: $0.readCapturedLogs()) }
    return PersonaDetectionResult(
      ok: false,
      route: routeLabel,
      exitIP: nil,
      country: nil,
      countryCode: nil,
      city: nil,
      timezone: nil,
      locale: nil,
      hostname: generatedHost,
      error: mihomoHint ?? geo.error ?? "Geo lookup failed"
    )
  }

  /// Resolves the geo snapshot for an already-running proxy sidecar, using
  /// the cached route geo snapshot when fresh (<= 7 days) or probing once over
  /// the live sidecar SOCKS5 port and persisting the result.
  static func resolveCachedOrLiveGeo(
    sidecar: ProxySidecar,
    config: VMProxyConfig,
    configURL: URL = VMProxyStore.defaultConfigURL,
    maxCacheAgeSeconds: TimeInterval = 7 * 86400
  ) async -> RouteGeoSnapshot? {
    let key = config.activeRouteKey
    if let cached = config.routeGeoCache[key],
      !cached.timezone.isEmpty,
      let date = ISO8601DateFormatter().date(from: cached.updatedAt),
      Date().timeIntervalSince(date) < maxCacheAgeSeconds
    {
      return cached
    }
    let port = sidecar.socks5Proxy.port
    let geo = await Task.detached {
      probeGeoOverProxy(socks5HostPort: "127.0.0.1:\(port)")
    }.value
    guard let info = geo.info, let tz = info.timezone, !tz.isEmpty else {
      if maxCacheAgeSeconds >= 7 * 86400, let cached = config.routeGeoCache[key], !cached.timezone.isEmpty {
        return cached
      }
      return nil
    }
    let existingBlocks53 = config.routeGeoCache[key]?.landingBlocksDNS53
    let snapshot = RouteGeoSnapshot(
      exitIP: info.ip,
      country: info.country,
      countryCode: info.countryCode,
      city: info.city,
      timezone: tz,
      updatedAt: ISO8601DateFormatter().string(from: Date()),
      landingBlocksDNS53: existingBlocks53
    )
    var latest = VMProxyStore.load(from: configURL)
    latest.routeGeoCache[key] = snapshot
    try? VMProxyStore.save(latest, to: configURL)
    return snapshot
  }

  /// Probes exit IP geolocation over an external SOCKS5 proxy (e.g. `--socks5-proxy`
  /// or project-level `socks5Proxy`) so timezone sync and `strictRegionGuard` apply equally.
  static func probeGeoOverExternalSOCKS5(socks5Proxy: SOCKS5Proxy) async -> RouteGeoSnapshot? {
    let hostPort = "\(socks5Proxy.host):\(socks5Proxy.port)"
    let credentials: (String, String)? =
      if let u = socks5Proxy.username, let p = socks5Proxy.password {
        (u, p)
      } else {
        nil
      }
    let geo = await Task.detached {
      probeGeoOverProxy(socks5HostPort: hostPort, credentials: credentials)
    }.value
    guard let info = geo.info, let tz = info.timezone, !tz.isEmpty else {
      return nil
    }
    return RouteGeoSnapshot(
      exitIP: info.ip,
      country: info.country,
      countryCode: info.countryCode,
      city: info.city,
      timezone: tz,
      updatedAt: ISO8601DateFormatter().string(from: Date())
    )
  }

  private struct GeoInfo: Sendable {
    let ip: String?
    let country: String?
    let countryCode: String?
    let city: String?
    let timezone: String?
  }

  private static func probeGeoOverProxy(
    socks5HostPort: String?,
    credentials: (String, String)? = nil
  ) -> (info: GeoInfo?, error: String?) {
    if let res = fetchGeoJSON(
      url: "https://ipwho.is/",
      socks5HostPort: socks5HostPort,
      credentials: credentials
    ) {
      if (res["success"] as? Bool) != false,
        let tzObj = res["timezone"] as? [String: Any],
        let tz = tzObj["id"] as? String, !tz.isEmpty
      {
        return (
          GeoInfo(
            ip: res["ip"] as? String,
            country: res["country"] as? String,
            countryCode: res["country_code"] as? String,
            city: res["city"] as? String,
            timezone: tz
          ),
          nil
        )
      }
    }

    // Encrypted HTTPS fallback so region-guard verification never trusts plaintext HTTP.
    if let res = fetchGeoJSON(
      url: "https://ipapi.co/json/",
      socks5HostPort: socks5HostPort,
      credentials: credentials
    ) {
      if (res["error"] as? Bool) != true,
        let tz = res["timezone"] as? String, !tz.isEmpty
      {
        return (
          GeoInfo(
            ip: res["ip"] as? String,
            country: res["country_name"] as? String,
            countryCode: res["country_code"] as? String,
            city: res["city"] as? String,
            timezone: tz
          ),
          nil
        )
      }
      if let reason = res["reason"] as? String, !reason.isEmpty {
        return (nil, reason)
      }
    }

    return (nil, "Could not resolve exit IP geolocation over current route")
  }

  private static func fetchGeoJSON(
    url: String,
    socks5HostPort: String?,
    credentials: (String, String)? = nil
  ) -> [String: Any]? {
    var args = ["-sS", "--max-time", "10", "--max-filesize", "65536"]
    var stdinData: Data? = nil
    if let socks5HostPort, !socks5HostPort.isEmpty {
      args += ["--socks5-hostname", socks5HostPort]
      if let (user, pass) = credentials {
        args += ["--config", "-"]
        stdinData = buildCurlProxyConfig(username: user, password: pass)
      }
    }
    args.append(url)
    let res = runCurlProcess(args: args, stdinData: stdinData)
    guard res.launchError == nil, res.status == 0 else { return nil }
    return (try? JSONSerialization.jsonObject(with: res.stdout)) as? [String: Any]
  }
}
