#if canImport(Containerization)
  import Containerization
  import ContainerizationExtras
  import Foundation
  import SOCKSNetwork
  import Virtualization

  /// The sole VM interface in enforced-proxy mode. There is no NAT attachment
  /// to fall back to if the helper fails: the packet socket simply stops moving.
  struct SOCKSNetworkInterface: Interface, VZInterface {
    let gatewayAddress: String
    let ipv4Address: CIDRv4
    let ipv4Gateway: IPv4Address?
    let macAddress: MACAddress?
    let mtu: UInt32 = 1500
    private let helper: SOCKSNetworkHelper

    init(helper: SOCKSNetworkHelper) throws {
      self.helper = helper
      let identity = helper.identity
      gatewayAddress = identity.gatewayAddress
      ipv4Address = try CIDRv4(identity.guestCIDR)
      ipv4Gateway = try IPv4Address(identity.gatewayAddress)
      macAddress = try MACAddress(identity.guestMACString)
    }

    func device() throws -> VZVirtioNetworkDeviceConfiguration {
      try helper.withPacketFileHandle { packet in
        let device = VZVirtioNetworkDeviceConfiguration()
        device.macAddress = VZMACAddress(string: macAddress!.description)!
        let attachment = VZFileHandleNetworkDeviceAttachment(fileHandle: packet)
        attachment.maximumTransmissionUnit = Int(mtu)
        device.attachment = attachment
        return device
      }
    }
  }
#endif
