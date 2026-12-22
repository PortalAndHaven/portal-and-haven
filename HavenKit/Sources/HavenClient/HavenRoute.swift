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
    public var port: UInt16
    public var haven: NoisePublicKey
    // The key of this device for this Haven. Portal keeps it in the Keychain.
    public var key: NoisePrivateKey

    public init(addresses: [NetworkAddress], port: UInt16, haven: NoisePublicKey, key: NoisePrivateKey) {
        self.addresses = addresses
        self.port = port
        self.haven = haven
        self.key = key
    }

    public init(invitation: PairingInvitation, key: NoisePrivateKey) {
        self.init(addresses: invitation.addresses, port: invitation.port, haven: invitation.key, key: key)
    }

    // The route to a Haven with the addresses that it sent. The address of the home network
    // comes first. So a connection at home does not go through a VPN.
    public init(addresses: [HavenAddress], port: UInt16, haven: NoisePublicKey, key: NoisePrivateKey) {
        let home = addresses.filter { $0.kind == .homeNetwork }
        let vpn = addresses.filter { $0.kind == .vpn }
        self.init(addresses: (home + vpn).map(\.address), port: port, haven: haven, key: key)
    }
}

// How a client reaches a Haven: through the local socket on the Mac with Haven, or over the
// network as a paired device.
public enum HavenRoute: Sendable {
    case local(URL)
    case device(DeviceRoute)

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
        case .device: true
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
            return (try UnixSocket.connect(to: socket), nil)
        case .device(let route):
            let reached = try SecurePipe.reach(route)
            return (reached.descriptor, reached.address)
        }
    }
}

// The encrypted connection of a device. The rest of the client reads and writes a normal socket.
// A thread passes each byte on between that socket and the network. It also does the encryption.
enum SecurePipe {
    private static let connectTime: Int32 = 3000
    private static let answerTime: Int32 = 5000
    // Each side stops to read while the other side has this much to take. So the memory does not grow.
    private static let mostWaitingBytes = 1024 * 1024
    private static let closeTime = Duration.seconds(2)

    // Tries each address of the route until one gives a connection to the Haven. A different Mac
    // can have the home address of the Haven on a different network. So an address that gives no
    // answer does not stop the tries. With a code, this is the first connection of a new device.
    static func open(_ route: DeviceRoute, code: [UInt8]? = nil) throws -> Int32 {
        try reach(route, code: code).descriptor
    }

    static func reach(_ route: DeviceRoute, code: [UInt8]? = nil) throws -> (descriptor: Int32, address: NetworkAddress) {
        try firstThatWorks(route.addresses) { (try open($0, route, code: code), $0) }
    }

    // When no address works, the error says if a Mac answered. "Not accepted" tells the user more
    // than "not reachable".
    static func firstThatWorks<Result>(_ addresses: [NetworkAddress], _ attempt: (NetworkAddress) throws -> Result) throws -> Result {
        var failure = DeviceRouteError.notReachable
        for address in addresses {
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

    private static func open(_ address: NetworkAddress, _ route: DeviceRoute, code: [UInt8]?) throws -> Int32 {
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
            return outer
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

    // Runs until one side closes. Then the other side gets what still waits for it. After that,
    // the two sockets close.
    private static func pump(network: Int32, inner: Int32, transport: NoiseTransport) {
        var transport = transport
        var frames = NoiseFrameReader()
        var toNetwork = Outbox()
        var toClient = Outbox()
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        var networkEnded = false
        var clientEnded = false
        var closeDeadline: ContinuousClock.Instant?
        let clock = ContinuousClock()

        defer {
            Descriptor.close(network)
            Descriptor.close(inner)
        }

        while true {
            let ended = networkEnded || clientEnded
            if ended {
                // What waits for a side that is gone has no use.
                if networkEnded { toNetwork = Outbox() }
                if clientEnded { toClient = Outbox() }
                let deadline = closeDeadline ?? (clock.now + closeTime)
                closeDeadline = deadline
                if (toNetwork.isEmpty && toClient.isEmpty) || clock.now >= deadline {
                    return
                }
            }

            var entries = [
                entry(network, read: !ended && toClient.byteCount < mostWaitingBytes, write: !toNetwork.isEmpty),
                entry(inner, read: !ended && toNetwork.byteCount < mostWaitingBytes, write: !toClient.isEmpty),
            ]
            let ready = poll(&entries, 2, ended ? 100 : -1)
            if ready < 0, errno != EINTR {
                return
            }
            guard ready > 0 else {
                continue
            }

            if entries[0].revents & Int16(POLLIN | POLLHUP | POLLERR) != 0, !ended {
                switch Descriptor.read(network, into: &buffer) {
                case .bytes(let count):
                    buffer.withUnsafeBytes { frames.append(UnsafeRawBufferPointer(rebasing: $0[..<count])) }
                    while let message = frames.next() {
                        guard let content = try? transport.open(message) else {
                            networkEnded = true
                            break
                        }
                        toClient.append(content)
                    }
                case .wouldBlock:
                    break
                case .closed, .failed:
                    networkEnded = true
                }
            }
            if entries[1].revents & Int16(POLLIN | POLLHUP | POLLERR) != 0, !ended {
                switch Descriptor.read(inner, into: &buffer) {
                case .bytes(let count):
                    if let sealed = try? transport.seal(Array(buffer[..<count])) {
                        toNetwork.append(sealed)
                    } else {
                        clientEnded = true
                    }
                case .wouldBlock:
                    break
                case .closed, .failed:
                    clientEnded = true
                }
            }

            if !toNetwork.isEmpty, toNetwork.write(to: network) == .failed {
                networkEnded = true
            }
            if !toClient.isEmpty, toClient.write(to: inner) == .failed {
                clientEnded = true
            }
        }
    }

    // A socket with nothing to read or to write now is left out of poll. A closed side could
    // otherwise wake poll again and again.
    private static func entry(_ descriptor: Int32, read: Bool, write: Bool) -> pollfd {
        let events = Int16(read ? POLLIN : 0) | Int16(write ? POLLOUT : 0)
        return pollfd(fd: events == 0 ? -1 : descriptor, events: events, revents: 0)
    }
}
