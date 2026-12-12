import Darwin

// Why Portal on a device cannot reach a Haven, as far as the network connections of the device
// show it.
public enum ReachProblem: Equatable, Sendable {
    // The device has no Wi-Fi, no cable and no mobile network.
    case noNetwork
    // The device has a network with a different address range than the Haven. No VPN is on.
    case vpnOff
    // A VPN of the device is on. The device cannot tell if it is the VPN to the Haven.
    case vpnOn
    // The device is on a network with the address range of the Haven. That is the network of
    // the Haven, or a different network that uses the same range.
    case sameRange
}

// The network connections of a device with Portal at this moment.
//
// The system gives each connection a name. An iPhone and a Mac use the same names: `pdp_ip` for
// the mobile network, and `utun`, `ipsec` or `ppp` for a VPN. Each other name is a local
// network: `en` for Wi-Fi and a cable, `bridge` for the hotspot of the iPhone.
// A test on an iPhone with a WireGuard VPN showed this on 2026-12-11. The same test showed two
// connections that look like a VPN and are none. The mobile network is a connection from one
// point to one other point with a private address. A connection `ipsec` of the provider has
// the address 192.0.0.6, which is not private. So the name and the address decide together.
public struct DeviceNetworks: Equatable, Sendable {
    // One address of the device.
    public struct Entry: Equatable, Sendable {
        public var name: String
        // Nil for an IPv6 address. Portal reaches a Haven over IPv4 only.
        public var address: NetworkAddress?
        // The bits of the address that each device on the same network shares.
        public var mask: UInt32

        public init(name: String, address: NetworkAddress? = nil, mask: UInt32 = 0) {
            self.name = name
            self.address = address
            self.mask = mask
        }
    }

    public var entries: [Entry]

    public init(entries: [Entry]) {
        self.entries = entries
    }

    // Each address of a connection that is up. The device itself and the addresses that work
    // only on one link are not in the list.
    public static func current() -> DeviceNetworks {
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0, let first else {
            return DeviceNetworks(entries: [])
        }
        defer { freeifaddrs(first) }

        var entries: [Entry] = []
        for entry in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let flags = Int32(entry.pointee.ifa_flags)
            guard flags & IFF_UP != 0, flags & IFF_RUNNING != 0, flags & IFF_LOOPBACK == 0, let socketAddress = entry.pointee.ifa_addr else {
                continue
            }
            let name = String(cString: entry.pointee.ifa_name)
            switch Int32(socketAddress.pointee.sa_family) {
            case AF_INET:
                let address = NetworkAddress(value: value(of: socketAddress))
                let mask = entry.pointee.ifa_netmask.map(value(of:)) ?? 0
                entries.append(Entry(name: name, address: address, mask: mask))
            case AF_INET6:
                let isForOneLinkOnly = socketAddress.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) {
                    $0.pointee.sin6_addr.__u6_addr.__u6_addr8.0 == 0xFE && $0.pointee.sin6_addr.__u6_addr.__u6_addr8.1 & 0xC0 == 0x80
                }
                if !isForOneLinkOnly {
                    entries.append(Entry(name: name))
                }
            default:
                break
            }
        }
        return DeviceNetworks(entries: entries)
    }

    private static func value(of socketAddress: UnsafeMutablePointer<sockaddr>) -> UInt32 {
        socketAddress.withMemoryRebound(to: sockaddr_in.self, capacity: 1) {
            UInt32(bigEndian: $0.pointee.sin_addr.s_addr)
        }
    }

    // The most probable reason that a Haven with these addresses on its home network does not
    // answer. Portal cannot see if the Mac is on. So each reason is about the device only.
    public func problem(reaching homeAddresses: [NetworkAddress]) -> ReachProblem {
        let local = entries.filter(\.isLocal)
        // A VPN can keep its connection and its address while the device has no network.
        guard !local.isEmpty || entries.contains(where: \.isMobile) else {
            return .noNetwork
        }
        let hasTheRangeOfTheHaven = local.contains { entry in
            guard let address = entry.address, entry.mask != 0 else {
                return false
            }
            return homeAddresses.contains { $0.value & entry.mask == address.value & entry.mask }
        }
        if hasTheRangeOfTheHaven {
            return .sameRange
        }
        return entries.contains(where: \.isVPN) ? .vpnOn : .vpnOff
    }
}

private extension DeviceNetworks.Entry {
    private var isTunnel: Bool {
        ["utun", "ipsec", "ppp"].contains { name.hasPrefix($0) }
    }

    var isMobile: Bool {
        name.hasPrefix("pdp_ip")
    }

    var isLocal: Bool {
        !isTunnel && !isMobile
    }

    var isVPN: Bool {
        isTunnel && address?.isPrivate == true
    }
}
