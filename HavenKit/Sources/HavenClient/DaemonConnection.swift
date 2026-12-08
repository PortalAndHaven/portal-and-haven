import Darwin
import Foundation
import HavenCore
import HavenLink
import HavenNoise
import HavenWire

// The control connection of a client to the daemon, after the greeting. Portal, the Haven app and
// the haven tool use it. So it is public.
public final class DaemonConnection {
    public let descriptor: Int32
    // The first message of the daemon. For a device, it has the addresses of the Haven.
    public let welcome: LinkWelcome

    private var decoder: LinkDecoder

    private init(descriptor: Int32, welcome: LinkWelcome, decoder: LinkDecoder) {
        self.descriptor = descriptor
        self.welcome = welcome
        self.decoder = decoder
    }

    public var haven: HavenInfo { welcome.haven }

    deinit {
        Descriptor.close(descriptor)
    }

    // The socket of the daemon of this build: Haven, or Haven Dev for a debug build.
    public static var standardSocket: URL {
        HavenPaths.standard().daemonSocket
    }

    public static func open(socket: URL = standardSocket, hello: LinkHello, timeout: Int32 = 2000) throws -> DaemonConnection {
        try open(route: .local(socket), hello: hello, timeout: timeout)
    }

    public static func open(route: HavenRoute, hello: LinkHello, timeout: Int32 = 2000) throws -> DaemonConnection {
        try greet(try route.open(), hello: hello, timeout: timeout)
    }

    // The first connection of a new device, with what the QR code of Haven holds. Haven answers
    // only after the user confirmed the device at the Mac. So this waits for that time. When the
    // user does not confirm, it throws the reason of Haven. Each later connection uses
    // `DeviceRoute(invitation:key:)` with the same key.
    public static func pair(with invitation: PairingInvitation, key: NoisePrivateKey, name: String, device: DeviceKind, timeout: Int32 = 6 * 60 * 1000) throws -> DaemonConnection {
        guard let code = invitation.codeBytes else {
            throw DeviceRouteError.invitationNotValid
        }
        let descriptor = try SecurePipe.open(DeviceRoute(invitation: invitation, key: key), code: code)
        return try greet(descriptor, hello: LinkHello(client: .portal, name: name, device: device), timeout: timeout)
    }

    private static func greet(_ descriptor: Int32, hello: LinkHello, timeout: Int32) throws -> DaemonConnection {
        do {
            try Descriptor.writeAll(descriptor, LinkFrame.encode(.hello(hello)))

            var decoder = LinkDecoder()
            switch try SocketReading.nextMessage(from: descriptor, &decoder, timeout: timeout) {
            case .welcome(let welcome):
                return DaemonConnection(descriptor: descriptor, welcome: welcome, decoder: decoder)
            case .refused(let refusal):
                throw ConnectionError.refused(refusal.reason)
            default:
                throw ConnectionError.closed
            }
        } catch {
            Descriptor.close(descriptor)
            throw error
        }
    }

    public func send(_ message: LinkMessage) throws {
        try Descriptor.writeAll(descriptor, LinkFrame.encode(message))
    }

    // The messages that arrived together with an earlier message and wait in memory. A caller that
    // waits for the socket with poll must take these first, because poll does not know about them.
    public func takeBufferedMessages() throws -> [LinkMessage] {
        try SocketReading.bufferedMessages(in: &decoder)
    }

    // Reads what the socket has now. Call it when poll says that the socket is readable.
    // Throws when the daemon closed the connection.
    public func receiveAvailable() throws -> [LinkMessage] {
        try SocketReading.availableMessages(from: descriptor, &decoder)
    }

    public func nextMessage(timeout: Int32) throws -> LinkMessage {
        try SocketReading.nextMessage(from: descriptor, &decoder, timeout: timeout)
    }

    // Waits for the first message that `match` accepts. Each other message is dropped. So only a
    // client that does not follow the changes can use this.
    public func waitFor<Value>(timeout: Int32, _ match: (LinkMessage) -> Value?) throws -> Value {
        let clock = ContinuousClock()
        let deadline = clock.now + .milliseconds(timeout)
        while true {
            let left = deadline - clock.now
            guard left > .zero else {
                throw ConnectionError.noAnswer
            }
            let milliseconds = Int32(clamping: left.components.seconds * 1000 + left.components.attoseconds / 1_000_000_000_000_000)
            if let value = match(try nextMessage(timeout: max(1, milliseconds))) {
                return value
            }
        }
    }
}
