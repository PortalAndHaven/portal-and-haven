import Darwin
import Foundation
import HavenCore
import HavenWire

public enum ConnectionError: Error, Equatable, CustomStringConvertible {
    case refused(String)
    case noAnswer
    case closed

    public var description: String {
        switch self {
        case .refused(let reason): reason
        case .noAnswer: "There was no answer in time."
        case .closed: "The connection was closed."
        }
    }
}

// An open connection to the keeper of one session, after the greeting.
package final class KeeperConnection {
    package let descriptor: Int32
    package let session: SessionInfo
    // False for a keeper of before the message `clear screen`. Such a keeper closes the
    // connection when it gets that message.
    package let clearsTheScreen: Bool
    // The same for the messages `text request` and `typing`.
    package let givesTextAndTypes: Bool
    // False for a keeper of before the kind `viewer`.
    package let takesViewers: Bool

    private var decoder: WireDecoder

    private init(descriptor: Int32, welcome: Welcome, decoder: WireDecoder) {
        self.descriptor = descriptor
        session = welcome.session
        clearsTheScreen = welcome.clearsTheScreen == true
        givesTextAndTypes = welcome.givesTextAndTypes == true
        takesViewers = welcome.takesViewers == true
        self.decoder = decoder
    }

    deinit {
        Descriptor.close(descriptor)
    }

    package static func open(socket: URL, hello: Hello, timeout: Int32 = 2000) throws -> KeeperConnection {
        try open(on: try HavenRoute.local(socket).open(), hello: hello, timeout: timeout)
    }

    // This takes the descriptor over, also after an error.
    package static func open(on descriptor: Int32, hello: Hello, timeout: Int32 = 2000) throws -> KeeperConnection {
        do {
            return try greet(descriptor, hello: hello, timeout: timeout)
        } catch {
            Descriptor.close(descriptor)
            throw error
        }
    }

    // A connection to the keeper through the socket of the daemon. After `session opened`, the
    // daemon passes each byte on. So from then on, this is the same as a direct connection.
    package static func open(session id: SessionID, throughDaemon socket: URL, hello: Hello, timeout: Int32 = 2000) throws -> KeeperConnection {
        try open(session: id, through: .local(socket), hello: hello, timeout: timeout)
    }

    // The messages of `then` go in the same write as the `hello`. So the keeper reads them before
    // it does anything for the new client.
    package static func open(session id: SessionID, through route: HavenRoute, hello: Hello, then messages: [WireMessage] = [], timeout: Int32 = 2000) throws -> KeeperConnection {
        let descriptor = try route.open()
        do {
            try Descriptor.writeAll(descriptor, LinkFrame.encode(.openSession(OpenSession(session: id))))

            // The keeper must get the hello only after the answer of the daemon. A refused client
            // that closes with bytes that the daemon did not read can lose the reason.
            var linkDecoder = LinkDecoder()
            switch try SocketReading.nextMessage(from: descriptor, &linkDecoder, timeout: timeout) {
            case .sessionOpened:
                break
            case .refused(let refusal):
                throw ConnectionError.refused(refusal.reason)
            default:
                throw ConnectionError.closed
            }
            // For a session that a different person shares, Haven itself says hello to the keeper. The
            // first bytes of the keeper can then come together with the answer of the daemon.
            return try greet(descriptor, hello: hello, then: messages, received: linkDecoder.takeRest(), timeout: timeout)
        } catch {
            Descriptor.close(descriptor)
            throw error
        }
    }

    private static func greet(_ descriptor: Int32, hello: Hello, then messages: [WireMessage] = [], received: [UInt8] = [], timeout: Int32) throws -> KeeperConnection {
        try Descriptor.writeAll(descriptor, ([.hello(hello)] + messages).flatMap(WireFrame.encode))

        var decoder = WireDecoder()
        received.withUnsafeBytes { decoder.append($0) }
        switch try SocketReading.nextMessage(from: descriptor, &decoder, timeout: timeout) {
        case .welcome(let welcome):
            return KeeperConnection(descriptor: descriptor, welcome: welcome, decoder: decoder)
        case .refused(let reason):
            throw ConnectionError.refused(reason)
        default:
            throw ConnectionError.closed
        }
    }

    package func send(_ message: WireMessage) throws {
        try Descriptor.writeAll(descriptor, WireFrame.encode(message))
    }

    // One write for all the messages. So the keeper reads them in one turn of its loop.
    package func send(_ messages: [WireMessage]) throws {
        guard !messages.isEmpty else {
            return
        }
        try Descriptor.writeAll(descriptor, messages.flatMap(WireFrame.encode))
    }

    // The messages that arrived together with an earlier message and wait in memory. A caller that
    // waits for the socket with poll must take these first, because poll does not know about them.
    package func takeBufferedMessages() throws -> [WireMessage] {
        try SocketReading.bufferedMessages(in: &decoder)
    }

    // Reads what the socket has now. Call it when poll says that the socket is readable.
    // Throws when the keeper closed the connection.
    package func receiveAvailable() throws -> [WireMessage] {
        try SocketReading.availableMessages(from: descriptor, &decoder)
    }

    package func nextMessage(timeout: Int32) throws -> WireMessage {
        try SocketReading.nextMessage(from: descriptor, &decoder, timeout: timeout)
    }
}

// How a client reads messages from a socket. The keeper connection and the daemon connection
// read in the same way. Only the kind of message differs.
enum SocketReading {
    static func bufferedMessages<Decoder: MessageDecoder>(in decoder: inout Decoder) throws -> [Decoder.Message] {
        var messages: [Decoder.Message] = []
        while let message = try decoder.next() {
            messages.append(message)
        }
        return messages
    }

    static func availableMessages<Decoder: MessageDecoder>(from descriptor: Int32, _ decoder: inout Decoder) throws -> [Decoder.Message] {
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        switch Descriptor.read(descriptor, into: &buffer) {
        case .bytes(let count):
            buffer.withUnsafeBytes { decoder.append(UnsafeRawBufferPointer(rebasing: $0[..<count])) }
        case .wouldBlock:
            return []
        case .closed, .failed:
            throw ConnectionError.closed
        }
        return try bufferedMessages(in: &decoder)
    }

    static func nextMessage<Decoder: MessageDecoder>(from descriptor: Int32, _ decoder: inout Decoder, timeout: Int32) throws -> Decoder.Message {
        var buffer = [UInt8](repeating: 0, count: 16 * 1024)
        while true {
            if let message = try decoder.next() {
                return message
            }
            guard Descriptor.waitUntilReadable(descriptor, milliseconds: timeout) else {
                throw ConnectionError.noAnswer
            }
            switch Descriptor.read(descriptor, into: &buffer) {
            case .bytes(let count):
                buffer.withUnsafeBytes { decoder.append(UnsafeRawBufferPointer(rebasing: $0[..<count])) }
            case .wouldBlock:
                continue
            case .closed, .failed:
                throw ConnectionError.closed
            }
        }
    }
}
