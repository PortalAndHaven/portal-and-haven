import Darwin
import Foundation
import HavenCore
import HavenLink
import HavenWire

// The control connection of a client to the daemon, after the greeting. Portal, the Haven app and
// the haven tool use it. So it is public.
public final class DaemonConnection {
    public let descriptor: Int32
    public let haven: HavenInfo

    private var decoder: LinkDecoder

    private init(descriptor: Int32, haven: HavenInfo, decoder: LinkDecoder) {
        self.descriptor = descriptor
        self.haven = haven
        self.decoder = decoder
    }

    deinit {
        Descriptor.close(descriptor)
    }

    // The socket of the daemon of this build: Haven, or Haven Dev for a debug build.
    public static var standardSocket: URL {
        HavenPaths.standard().daemonSocket
    }

    public static func open(socket: URL = standardSocket, hello: LinkHello, timeout: Int32 = 2000) throws -> DaemonConnection {
        let descriptor = try UnixSocket.connect(to: socket)
        do {
            try Descriptor.writeAll(descriptor, LinkFrame.encode(.hello(hello)))

            var decoder = LinkDecoder()
            switch try SocketReading.nextMessage(from: descriptor, &decoder, timeout: timeout) {
            case .welcome(let welcome):
                return DaemonConnection(descriptor: descriptor, haven: welcome.haven, decoder: decoder)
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
