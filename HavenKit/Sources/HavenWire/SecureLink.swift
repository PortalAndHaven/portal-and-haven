import HavenNoise

// The start of a connection between a device and Haven over a network. The local socket does not
// use it.
//
// Each message on the socket has its length before it (`NoiseFrame`). The device sends the first
// message: one byte for the version, one byte for the kind of connection and the first message of
// the handshake. Haven answers with the second message of the handshake, or it closes the
// connection without an answer. After that, each message is encrypted. The content is the same
// stream of messages as on the local socket.
package enum SecureLink {
    package static let version: UInt8 = 1

    package enum Kind: UInt8, Sendable {
        // A device that Haven knows.
        case device = 1
        // A new device with the code of a pairing that the user started at the Mac.
        case pairing = 2

        var pattern: NoiseHandshake.Pattern {
            switch self {
            case .device: .ik
            case .pairing: .ikPsk1
            }
        }
    }

    package static let codeLength = NoiseHandshake.presharedKeyLength

    // The two bytes, the two public keys and the two checks of the first message.
    package static let openingLength = 2 + 96
    package static let answerLength = 48

    // The code of one pairing. Nobody can guess it.
    package static func newCode() -> [UInt8] {
        var generator = SystemRandomNumberGenerator()
        return (0..<codeLength).map { _ in UInt8.random(in: .min ... .max, using: &generator) }
    }

    // The two sides mix this into the handshake. So a change of the version or of the kind on the
    // way makes the handshake fail.
    static func prologue(_ kind: Kind) -> [UInt8] {
        Array("Portal and Haven".utf8) + [version, kind.rawValue]
    }
}

// The side of the device in the start of a connection.
package struct SecureLinkClient {
    private let kind: SecureLink.Kind
    private var handshake: NoiseHandshake

    // With a code, this is the first connection of a new device.
    package init(key: NoisePrivateKey, haven: NoisePublicKey, code: [UInt8]? = nil) throws {
        kind = code == nil ? .device : .pairing
        handshake = try .initiator(kind.pattern, prologue: SecureLink.prologue(kind), localStatic: key, remoteStatic: haven, presharedKey: code ?? [])
    }

    // The bytes that the device sends first.
    package mutating func opening() throws -> [UInt8] {
        try NoiseFrame.frame([SecureLink.version, kind.rawValue] + (try handshake.writeMessage()))
    }

    // Takes the answer of Haven, without its length. An answer of a different Haven gives an error.
    package mutating func finish(answer: [UInt8]) throws -> NoiseTransport {
        _ = try handshake.readMessage(answer)
        return try handshake.transport()
    }
}

// The side of Haven in the start of a connection.
package struct SecureLinkServer {
    private var handshake: NoiseHandshake

    // The kind of connection that a device asks for with its first message, without its length.
    // Nil when the message is not of this version.
    package static func kind(ofOpening opening: [UInt8]) -> SecureLink.Kind? {
        guard opening.count == SecureLink.openingLength, opening[0] == SecureLink.version else {
            return nil
        }
        return SecureLink.Kind(rawValue: opening[1])
    }

    // Reads the first message of a device. `code` is the code of the pairing for a new device. A
    // message that does not fit this Haven or this code gives an error. Then Haven must not answer.
    package init(opening: [UInt8], kind: SecureLink.Kind, key: NoisePrivateKey, code: [UInt8]? = nil) throws {
        handshake = try .responder(kind.pattern, prologue: SecureLink.prologue(kind), localStatic: key, presharedKey: code ?? [])
        _ = try handshake.readMessage(Array(opening.dropFirst(2)))
    }

    // The key of the device. Haven must know this key before it answers, except for a new device.
    package var device: NoisePublicKey {
        handshake.remoteStatic!
    }

    // The bytes of the answer and the keys of the connection.
    package mutating func answer() throws -> (bytes: [UInt8], transport: NoiseTransport) {
        let bytes = try NoiseFrame.frame(try handshake.writeMessage())
        return (bytes, try handshake.transport())
    }
}
