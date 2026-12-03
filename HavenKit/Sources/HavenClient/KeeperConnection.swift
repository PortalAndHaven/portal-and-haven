import Darwin
import Foundation
import HavenCore
import HavenWire

package enum ConnectionError: Error, Equatable, CustomStringConvertible {
    case refused(String)
    case noAnswer
    case closed

    package var description: String {
        switch self {
        case .refused(let reason): reason
        case .noAnswer: "The session did not answer in time."
        case .closed: "The session closed the connection."
        }
    }
}

// An open connection to the keeper of one session, after the greeting.
package final class KeeperConnection {
    package let descriptor: Int32
    package let session: SessionInfo

    private var decoder: WireDecoder

    private init(descriptor: Int32, session: SessionInfo, decoder: WireDecoder) {
        self.descriptor = descriptor
        self.session = session
        self.decoder = decoder
    }

    deinit {
        Descriptor.close(descriptor)
    }

    package static func open(socket: URL, hello: Hello, timeout: Int32 = 2000) throws -> KeeperConnection {
        let descriptor = try UnixSocket.connect(to: socket)
        do {
            try Descriptor.writeAll(descriptor, WireFrame.encode(.hello(hello)))

            var decoder = WireDecoder()
            switch try nextMessage(from: descriptor, &decoder, timeout: timeout) {
            case .welcome(let welcome):
                return KeeperConnection(descriptor: descriptor, session: welcome.session, decoder: decoder)
            case .refused(let reason):
                throw ConnectionError.refused(reason)
            default:
                throw ConnectionError.closed
            }
        } catch {
            Descriptor.close(descriptor)
            throw error
        }
    }

    package func send(_ message: WireMessage) throws {
        try Descriptor.writeAll(descriptor, WireFrame.encode(message))
    }

    // The messages that arrived together with an earlier message and wait in memory. A caller that
    // waits for the socket with poll must take these first, because poll does not know about them.
    package func takeBufferedMessages() throws -> [WireMessage] {
        var messages: [WireMessage] = []
        while let message = try decoder.next() {
            messages.append(message)
        }
        return messages
    }

    // Reads what the socket has now. Call it when poll says that the socket is readable.
    // Throws when the keeper closed the connection.
    package func receiveAvailable() throws -> [WireMessage] {
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        switch Descriptor.read(descriptor, into: &buffer) {
        case .bytes(let count):
            buffer.withUnsafeBytes { decoder.append(UnsafeRawBufferPointer(rebasing: $0[..<count])) }
        case .wouldBlock:
            return []
        case .closed, .failed:
            throw ConnectionError.closed
        }
        return try takeBufferedMessages()
    }

    package func nextMessage(timeout: Int32) throws -> WireMessage {
        try Self.nextMessage(from: descriptor, &decoder, timeout: timeout)
    }

    private static func nextMessage(from descriptor: Int32, _ decoder: inout WireDecoder, timeout: Int32) throws -> WireMessage {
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
