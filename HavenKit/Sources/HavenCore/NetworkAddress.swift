import Darwin

// An address of the Mac or of a device on a network, such as 192.168.1.20.
public struct NetworkAddress: Hashable, Sendable, Codable, CustomStringConvertible {
    // The four numbers as one value, with the first number in the highest byte.
    package let value: UInt32

    package init(value: UInt32) {
        self.value = value
    }

    public init?(_ text: String) {
        var address = in_addr()
        guard inet_pton(AF_INET, text, &address) == 1 else {
            return nil
        }
        value = UInt32(bigEndian: address.s_addr)
    }

    public var description: String {
        "\(value >> 24).\(value >> 16 & 0xFF).\(value >> 8 & 0xFF).\(value & 0xFF)"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        guard let address = NetworkAddress(try container.decode(String.self)) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "An address has four numbers with a dot between them.")
        }
        self = address
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(description)
    }

    // The Mac itself.
    package var isLoopback: Bool {
        isIn(0x7F00_0000, bits: 8)
    }

    // An address that the public internet cannot reach: a home or office network, or a VPN. The
    // last range is the range that a VPN such as Tailscale uses.
    package var isPrivate: Bool {
        isIn(0x0A00_0000, bits: 8) || isIn(0xAC10_0000, bits: 12) || isIn(0xC0A8_0000, bits: 16) || isIn(0x6440_0000, bits: 10)
    }

    // Haven listens only on a private address, and in a test on the Mac itself. So Portal connects to no
    // other address, also when a link or a Haven gives one.
    package var canBeOfAHaven: Bool {
        isPrivate || isLoopback
    }

    // The Haven of a different person is never on this Mac. Only a test puts the two on one Mac.
    package var canBeOfAnotherPerson: Bool {
        #if DEBUG
        canBeOfAHaven
        #else
        isPrivate
        #endif
    }

    private func isIn(_ network: UInt32, bits: UInt32) -> Bool {
        let mask = UInt32.max << (32 - bits)
        return value & mask == network
    }

    var socketAddress: in_addr {
        in_addr(s_addr: value.bigEndian)
    }
}

// One address of the Mac at this moment, with the network connection that has it.
package struct LocalAddress: Hashable, Sendable {
    package let address: NetworkAddress
    // The name that macOS gives the connection, such as en0 for Wi-Fi or utun4 for a VPN.
    package let interface: String
    // A VPN is a connection from one point to one other point. A home network is not.
    package let isTunnel: Bool

    package init(address: NetworkAddress, interface: String, isTunnel: Bool) {
        self.address = address
        self.interface = interface
        self.isTunnel = isTunnel
    }

    // Each private address that the Mac has now, on a connection that is up.
    package static func current() -> [LocalAddress] {
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0, let first else {
            return []
        }
        defer { freeifaddrs(first) }

        var result: [LocalAddress] = []
        for entry in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let flags = Int32(entry.pointee.ifa_flags)
            guard flags & IFF_UP != 0, flags & IFF_RUNNING != 0, let socketAddress = entry.pointee.ifa_addr, socketAddress.pointee.sa_family == sa_family_t(AF_INET) else {
                continue
            }
            let address = socketAddress.withMemoryRebound(to: sockaddr_in.self, capacity: 1) {
                NetworkAddress(value: UInt32(bigEndian: $0.pointee.sin_addr.s_addr))
            }
            guard address.isPrivate else {
                continue
            }
            result.append(LocalAddress(address: address, interface: String(cString: entry.pointee.ifa_name), isTunnel: flags & IFF_POINTOPOINT != 0))
        }
        return result
    }
}
