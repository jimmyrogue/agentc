#if canImport(FoundationEssentials)
  import FoundationEssentials
#else
  import Foundation
#endif

/// Persistent, realistic hardware & network identity scoped to a single agentc Profile.
/// Keeps `/etc/machine-id`, default hostname, LAN subnet/MAC, and bound exit region
/// stable across restarts of the same Profile (like a real physical workstation),
/// while isolating different Profiles from one another.
public struct ProfileIdentity: Codable, Sendable, Equatable {
  public var machineId: String
  public var defaultHostname: String
  public var guestIP: UInt32
  public var gatewayIP: UInt32
  public var guestMAC: [UInt8]
  public var gatewayMAC: [UInt8]
  public var boundCountryCode: String?
  public var boundTimezone: String?
  public var lastExitIP: String?
  public var preferredProxyNode: String?
  public var preferredLandingProxy: String?
  public var updatedAt: String?

  public init(
    machineId: String,
    defaultHostname: String,
    guestIP: UInt32,
    gatewayIP: UInt32,
    guestMAC: [UInt8],
    gatewayMAC: [UInt8],
    boundCountryCode: String? = nil,
    boundTimezone: String? = nil,
    lastExitIP: String? = nil,
    preferredProxyNode: String? = nil,
    preferredLandingProxy: String? = nil,
    updatedAt: String? = nil
  ) {
    self.machineId = machineId
    self.defaultHostname = defaultHostname
    self.guestIP = guestIP
    self.gatewayIP = gatewayIP
    self.guestMAC = guestMAC
    self.gatewayMAC = gatewayMAC
    self.boundCountryCode = boundCountryCode
    self.boundTimezone = boundTimezone
    self.lastExitIP = lastExitIP
    self.preferredProxyNode = preferredProxyNode
    self.preferredLandingProxy = preferredLandingProxy
    self.updatedAt = updatedAt
  }

  public var guestMACString: String {
    guestMAC.map { String(format: "%02x", $0) }.joined(separator: ":")
  }

  public var isValidNetwork: Bool {
    guard guestMAC.count == 6, gatewayMAC.count == 6, guestMAC != gatewayMAC,
      (guestMAC[0] & 0x01) == 0, (gatewayMAC[0] & 0x01) == 0,
      guestIP != gatewayIP,
      (guestIP & 0xffff_ff00) == (gatewayIP & 0xffff_ff00)
    else { return false }
    return true
  }

  private static let linuxHostnamePrefixes = [
    "devbox", "workstation", "ubuntu", "thinkpad", "desktop", "laptop", "srv", "node", "builder",
    "box",
  ]

  public static func randomHostname() -> String {
    let prefix = linuxHostnamePrefixes.randomElement() ?? "workstation"
    let suffix = String(format: "%04x", UInt16.random(in: 0x1000...0xffff))
    return "\(prefix)-\(suffix)"
  }

  public static func generate() -> ProfileIdentity {
    let hexChars: [UInt8] = Array("0123456789abcdef".utf8)
    let machineId = (0..<16).map { _ in
      let b = UInt8.random(in: 0...255)
      return String(decoding: [hexChars[Int(b >> 4)], hexChars[Int(b & 0x0F)]], as: UTF8.self)
    }.joined()

    let defaultHostname = randomHostname()

    let subnet: UInt32
    switch Int.random(in: 0..<3) {
    case 0:
      subnet = 0xc0a8_0000 | (UInt32.random(in: 2...250) << 8)
    case 1:
      subnet = 0xac00_0000 | (UInt32.random(in: 16...31) << 16) | (UInt32.random(in: 2...250) << 8)
    default:
      var second = UInt32.random(in: 1...254)
      if second == 87 { second = 88 }
      subnet = 0x0a00_0000 | (second << 16) | (UInt32.random(in: 2...250) << 8)
    }
    let gatewayIP = subnet | 1
    let guestIP = subnet | UInt32.random(in: 10...200)
    let guestMAC = randomUnicastMAC()
    var gatewayMAC = randomUnicastMAC()
    while gatewayMAC == guestMAC {
      gatewayMAC = randomUnicastMAC()
    }

    return ProfileIdentity(
      machineId: machineId,
      defaultHostname: defaultHostname,
      guestIP: guestIP,
      gatewayIP: gatewayIP,
      guestMAC: guestMAC,
      gatewayMAC: gatewayMAC,
      updatedAt: ISO8601DateFormatter().string(from: Date())
    )
  }

  private static func randomUnicastMAC() -> [UInt8] {
    var bytes = (0..<6).map { _ in UInt8.random(in: 0...255) }
    bytes[0] = (bytes[0] & 0xfc) | 0x02
    if bytes[1] == 0 && bytes[2] == 0 { bytes[1] = UInt8.random(in: 1...254) }
    return bytes
  }
}

public enum ProfileIdentityStore {
  public static func identityURL(in profileDir: URL) -> URL {
    profileDir.appendingPathComponent("identity.json")
  }

  public static func load(in profileDir: URL) -> ProfileIdentity? {
    let url = identityURL(in: profileDir)
    guard let data = try? Data(contentsOf: url),
      let decoded = try? JSONDecoder().decode(ProfileIdentity.self, from: data),
      decoded.machineId.count == 32,
      decoded.isValidNetwork
    else { return nil }
    return decoded
  }

  public static func loadOrCreate(in profileDir: URL) -> ProfileIdentity {
    if let existing = load(in: profileDir) {
      return existing
    }
    let fresh = ProfileIdentity.generate()
    save(fresh, in: profileDir)
    return fresh
  }

  public static func reset(in profileDir: URL) -> ProfileIdentity {
    let fresh = ProfileIdentity.generate()
    save(fresh, in: profileDir)
    return fresh
  }

  @discardableResult
  public static func recordRoute(
    in profileDir: URL,
    countryCode: String?,
    timezone: String?,
    exitIP: String?
  ) -> (previousCountry: String?, identity: ProfileIdentity) {
    var id = loadOrCreate(in: profileDir)
    let prev = id.boundCountryCode
    if let cc = countryCode?.trimmingCharacters(in: .whitespacesAndNewlines), !cc.isEmpty {
      id.boundCountryCode = cc.uppercased()
    }
    if let tz = timezone?.trimmingCharacters(in: .whitespacesAndNewlines), !tz.isEmpty {
      id.boundTimezone = tz
    }
    if let ip = exitIP?.trimmingCharacters(in: .whitespacesAndNewlines), !ip.isEmpty {
      id.lastExitIP = ip
    }
    id.updatedAt = ISO8601DateFormatter().string(from: Date())
    save(id, in: profileDir)
    return (prev, id)
  }

  @discardableResult
  public static func updatePreferredRoute(
    in profileDir: URL,
    proxyNode: String?,
    landingProxy: String?
  ) -> ProfileIdentity {
    var id = loadOrCreate(in: profileDir)
    let cleanNode = proxyNode?.trimmingCharacters(in: .whitespacesAndNewlines)
    let cleanLanding = landingProxy?.trimmingCharacters(in: .whitespacesAndNewlines)
    id.preferredProxyNode = (cleanNode?.isEmpty == false) ? cleanNode : nil
    id.preferredLandingProxy = (cleanLanding?.isEmpty == false) ? cleanLanding : nil
    id.updatedAt = ISO8601DateFormatter().string(from: Date())
    save(id, in: profileDir)
    return id
  }

  public static func save(_ identity: ProfileIdentity, in profileDir: URL) {
    let fm = FileManager.default
    try? fm.createDirectory(at: profileDir, withIntermediateDirectories: true)
    let url = identityURL(in: profileDir)
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    guard var data = try? encoder.encode(identity) else { return }
    data.append(0x0A)
    try? data.write(to: url, options: .atomic)
    try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
  }
}
