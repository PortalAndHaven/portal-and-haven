import Darwin
import Foundation
import HavenCore
import HavenLink
import HavenNoise
import HavenWire

public enum DeviceRouteError: Error, Equatable, LocalizedError, CustomStringConvertible {
    // No address of the Haven took a connection, or the connection broke.
    case notReachable
    // Haven closed the connection without an answer. It does not know this device, or the code
    // of the pairing does not work anymore.
    case notAccepted
    // The answer is not from the Haven that this device paired with.
    case differentHaven
    // The QR code does not hold a pairing code.
    case invitationNotValid

    public var description: String {
        switch self {
        case .notReachable: "Portal can't reach this Haven right now."
        case .notAccepted: "This Haven doesn't accept this device."
        case .differentHaven: "The Mac that answered isn't the Haven this device is paired with."
        case .invitationNotValid: "This isn't a Haven QR code."
        }
    }

    public var errorDescription: String? { description }
}

// What Portal on a paired device needs to reach one Haven over the network.
public struct DeviceRoute: Sendable {
    // Portal tries the addresses in this order.
    public var addresses: [NetworkAddress]
    // The name of the Mac on the local network. It finds the Mac after its address changed. Nil for
    // a Haven of before this name.
    public var localName: String?
    public var port: UInt16
    public var haven: NoisePublicKey
    // The key of this device for this Haven. Portal keeps it in the Keychain.
    public var key: NoisePrivateKey
    // Portal then connects to no address of this device itself, also when the local name leads to one.
    public var isOfAnotherPerson = false

    public init(addresses: [NetworkAddress], localName: String? = nil, port: UInt16, haven: NoisePublicKey, key: NoisePrivateKey) {
        self.addresses = addresses
        self.localName = localName
        self.port = port
        self.haven = haven
        self.key = key
    }

    public init(invitation: PairingInvitation, key: NoisePrivateKey) {
        self.init(addresses: invitation.addresses, port: invitation.port, haven: invitation.key, key: key)
        isOfAnotherPerson = invitation.isForAPerson == true
    }

    func canLead(to address: NetworkAddress) -> Bool {
        isOfAnotherPerson ? address.canBeOfAnotherPerson : address.canBeOfAHaven
    }

    // The route to a Haven with the addresses that it sent. The address of the home network
    // comes first. So a connection at home does not go through a VPN.
    public init(addresses: [HavenAddress], localName: String? = nil, port: UInt16, haven: NoisePublicKey, key: NoisePrivateKey) {
        let home = addresses.filter { $0.kind == .homeNetwork }
        let vpn = addresses.filter { $0.kind == .vpn }
        self.init(addresses: (home + vpn).map(\.address), localName: localName, port: port, haven: haven, key: key)
    }
}

// How a client reaches a Haven: through the local socket on the Mac with Haven, or over the
// network as a paired device.
public enum HavenRoute: Sendable {
    case local(URL)
    case device(DeviceRoute)
    // To a Haven on a different Mac through the socket of Portal on this Mac. The haven tool uses
    // it, because only Portal has the keys of that Haven.
    case throughPortal(URL, haven: UUID)
    // To the sample Haven inside this app. No byte leaves the process.
    case demo(DemoHaven)

    #if os(macOS)
    // The Haven of this build on this Mac: Haven, or Haven Dev for a debug build.
    public static var standard: HavenRoute {
        .local(DaemonConnection.standardSocket)
    }
    #endif

    // True when the sessions of the Haven run on a different Mac. A program in such a session
    // cannot open a file of this device by its path.
    public var leadsToADifferentMac: Bool {
        switch self {
        case .local: false
        case .device, .throughPortal, .demo: true
        }
    }

    // A socket that carries the messages of the daemon. For a device, the encryption is below it.
    package func open() throws -> Int32 {
        try reach().descriptor
    }

    // The socket, with the address of the Haven that gave the connection. The local socket has
    // no address.
    package func reach() throws -> (descriptor: Int32, address: NetworkAddress?) {
        switch self {
        case .local(let socket):
            #if os(macOS)
            return (try LocalConnection.open(to: socket), nil)
            #else
            return (try UnixSocket.connect(to: socket), nil)
            #endif
        case .device(let route):
            let reached = try SecurePipe.reach(route)
            return (reached.descriptor, reached.address)
        case .throughPortal(let socket, let haven):
            return (try PortalSocket.open(haven, at: socket), nil)
        case .demo(let haven):
            return (try haven.connect(), nil)
        }
    }
}

// The encrypted connection of a device. The rest of the client reads and writes a normal socket.
// A thread passes each byte on between that socket and the network. It also does the encryption.
enum SecurePipe {
    private static let connectTime: Int32 = 3000
    private static let answerTime: Int32 = 5000

    // Tries each address of the route until one gives a connection to the Haven. A different Mac
    // can have the home address of the Haven on a different network. So an address that gives no
    // answer does not stop the tries. With a code, this is the first connection of a new device.
    static func open(_ route: DeviceRoute, code: [UInt8]? = nil) throws -> Int32 {
        try reach(route, code: code).descriptor
    }

    // A connection that is open. `handshakeHash` is the same on the two sides and on no other
    // connection.
    struct Reached {
        let descriptor: Int32
        let address: NetworkAddress
        let handshakeHash: [UInt8]
    }

    static func reach(_ route: DeviceRoute, code: [UInt8]? = nil) throws -> Reached {
        let lookup = route.localName.map(LocalNameLookup.init)
        defer { lookup?.cancel() }
        return try firstThatWorks(route.addresses, addressNow: { lookup?.address(otherThan: $0, waits: $1) }) { address in
            do {
                return try open(address, route, code: code)
            } catch {
                lookup?.gaveNoConnection(address)
                throw error
            }
        }
    }

    // `addressNow` gives an address that the Mac has at this moment and that had no try yet. It is
    // newer than a stored address, so it goes before the stored addresses that are left. It only
    // waits for an answer when no stored address is left.
    //
    // When no address works, the error says if a Mac answered. "Not accepted" tells the user more
    // than "not reachable".
    static func firstThatWorks<Result>(
        _ addresses: [NetworkAddress],
        addressNow: (_ tried: Set<NetworkAddress>, _ waits: Bool) -> NetworkAddress? = { _, _ in nil },
        _ attempt: (NetworkAddress) throws -> Result
    ) throws -> Result {
        var failure = DeviceRouteError.notReachable
        var stored = addresses[...]
        var tried: Set<NetworkAddress> = []
        while let address = addressNow(tried, false) ?? stored.popFirst() ?? addressNow(tried, true) {
            guard tried.insert(address).inserted else {
                continue
            }
            do {
                return try attempt(address)
            } catch let error as DeviceRouteError where error != .notReachable {
                failure = error
            } catch {
                continue
            }
        }
        throw failure
    }

    private static func open(_ address: NetworkAddress, _ route: DeviceRoute, code: [UInt8]?) throws -> Reached {
        guard route.canLead(to: address) else {
            throw DeviceRouteError.notReachable
        }
        let network = try TCPSocket.connect(to: address, port: route.port, milliseconds: connectTime)
        do {
            var client = try SecureLinkClient(key: route.key, haven: route.haven, code: code)
            try Descriptor.writeAll(network, try client.opening())
            let answer = try read(NoiseFrame.lengthBytes + SecureLink.answerLength, from: network)
            guard let transport = try? client.finish(answer: Array(answer.dropFirst(NoiseFrame.lengthBytes))) else {
                throw DeviceRouteError.differentHaven
            }

            let (inner, outer) = try UnixSocket.pair()
            do {
                try Descriptor.setNonBlocking(network)
                try Descriptor.setNonBlocking(inner)
            } catch {
                Descriptor.close(inner)
                Descriptor.close(outer)
                throw error
            }
            Thread.detachNewThread {
                pump(network: network, inner: inner, transport: transport)
            }
            return Reached(descriptor: outer, address: address, handshakeHash: transport.handshakeHash)
        } catch {
            Descriptor.close(network)
            throw error
        }
    }

    // Haven gives no answer to a device that it does not accept: it closes the connection. An
    // error of the network is a different thing. It says nothing about the pairing.
    private static func read(_ count: Int, from descriptor: Int32) throws -> [UInt8] {
        var result: [UInt8] = []
        while result.count < count {
            guard Descriptor.waitUntilReadable(descriptor, milliseconds: answerTime) else {
                throw DeviceRouteError.notReachable
            }
            var rest = [UInt8](repeating: 0, count: count - result.count)
            switch Descriptor.read(descriptor, into: &rest) {
            case .bytes(let read):
                result += rest[..<read]
            case .wouldBlock:
                continue
            case .closed:
                throw DeviceRouteError.notAccepted
            case .failed:
                throw DeviceRouteError.notReachable
            }
        }
        return result
    }

    private static func pump(network: Int32, inner: Int32, transport: NoiseTransport) {
        var transport = transport
        var frames = NoiseFrameReader()
        BytePump.run(
            network: network,
            inner: inner,
            opened: { bytes in
                bytes.withUnsafeBytes { frames.append($0) }
                var content: [[UInt8]] = []
                while let message = frames.next() {
                    guard let opened = try? transport.open(message) else {
                        return (content, isBroken: true)
                    }
                    content.append(opened)
                }
                return (content, isBroken: false)
            },
            sealed: { try? transport.seal($0) }
        )
    }
}
