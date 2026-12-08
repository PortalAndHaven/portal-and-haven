import Foundation

// The handshake of the Noise protocol with Curve25519, ChaCha20-Poly1305 and SHA-256. It follows
// revision 34 of the specification: https://noiseprotocol.org/noise.html
//
// The side that starts must know the public key of the other side. The other side learns the
// public key of the starter from the first message. It must decide if it knows that key before it
// answers. After two messages, each side proved its key. Then `transport()` gives the keys of
// the connection.
package struct NoiseHandshake {
    package enum Pattern: Sendable {
        // A connection of a device that the other side knows.
        case ik
        // The same handshake. The two sides must also know a secret of 32 bytes. Without the
        // secret, the first message does not open.
        case ikPsk1

        var name: String {
            switch self {
            case .ik: "Noise_IK_25519_ChaChaPoly_SHA256"
            case .ikPsk1: "Noise_IKpsk1_25519_ChaChaPoly_SHA256"
            }
        }

        var messages: [[Token]] {
            switch self {
            case .ik: [[.e, .es, .s, .ss], [.e, .ee, .se]]
            case .ikPsk1: [[.e, .es, .s, .ss, .psk], [.e, .ee, .se]]
            }
        }

        var usesPresharedKey: Bool {
            self == .ikPsk1
        }
    }

    // The steps of a message, with the names of the specification. `e` and `s` are the key of one
    // handshake and the fixed key of a side. A step with two letters mixes the secret that those
    // two keys share. The first letter is the key of the side that started.
    enum Token {
        case e
        case s
        case ee
        case es
        case se
        case ss
        case psk
    }

    package static let presharedKeyLength = 32

    private let pattern: Pattern
    private let isInitiator: Bool
    private let localStatic: NoisePrivateKey
    private let localEphemeral: NoisePrivateKey
    private let presharedKey: [UInt8]
    private var symmetric: SymmetricState
    private var remoteEphemeral: NoisePublicKey?
    private var messagesDone = 0

    // The public key of the other side. The side that answers knows it after the first message.
    package private(set) var remoteStatic: NoisePublicKey?

    package static func initiator(
        _ pattern: Pattern,
        prologue: [UInt8],
        localStatic: NoisePrivateKey,
        remoteStatic: NoisePublicKey,
        presharedKey: [UInt8] = [],
        ephemeral: NoisePrivateKey = NoisePrivateKey()
    ) throws -> NoiseHandshake {
        try NoiseHandshake(pattern, isInitiator: true, prologue: prologue, localStatic: localStatic, remoteStatic: remoteStatic, presharedKey: presharedKey, ephemeral: ephemeral)
    }

    package static func responder(
        _ pattern: Pattern,
        prologue: [UInt8],
        localStatic: NoisePrivateKey,
        presharedKey: [UInt8] = [],
        ephemeral: NoisePrivateKey = NoisePrivateKey()
    ) throws -> NoiseHandshake {
        try NoiseHandshake(pattern, isInitiator: false, prologue: prologue, localStatic: localStatic, remoteStatic: nil, presharedKey: presharedKey, ephemeral: ephemeral)
    }

    private init(
        _ pattern: Pattern,
        isInitiator: Bool,
        prologue: [UInt8],
        localStatic: NoisePrivateKey,
        remoteStatic: NoisePublicKey?,
        presharedKey: [UInt8],
        ephemeral: NoisePrivateKey
    ) throws {
        guard presharedKey.count == (pattern.usesPresharedKey ? Self.presharedKeyLength : 0) else {
            throw NoiseError.invalidPresharedKey
        }

        self.pattern = pattern
        self.isInitiator = isInitiator
        self.localStatic = localStatic
        self.remoteStatic = remoteStatic
        self.presharedKey = presharedKey
        localEphemeral = ephemeral

        symmetric = SymmetricState(protocolName: pattern.name)
        symmetric.mixHash(prologue)
        // The starter knows the fixed key of the other side before the handshake.
        symmetric.mixHash(remoteStatic?.bytes ?? localStatic.publicKey.bytes)
    }

    package var isDone: Bool {
        messagesDone == pattern.messages.count
    }

    private var isMyTurn: Bool {
        !isDone && (messagesDone % 2 == 0) == isInitiator
    }

    // The next message of this side. The other side can read the payload. The payload of the
    // first message has less protection than a message after the handshake.
    package mutating func writeMessage(payload: [UInt8] = []) throws -> [UInt8] {
        guard isMyTurn else {
            throw NoiseError.wrongTurn
        }

        var message: [UInt8] = []
        for token in pattern.messages[messagesDone] {
            switch token {
            case .e:
                message += localEphemeral.publicKey.bytes
                mixEphemeral(localEphemeral.publicKey)
            case .s:
                message += try symmetric.encryptAndHash(localStatic.publicKey.bytes)
            case .ee, .es, .se, .ss:
                symmetric.mixKey(try sharedSecret(for: token))
            case .psk:
                symmetric.mixKeyAndHash(presharedKey)
            }
        }
        message += try symmetric.encryptAndHash(payload)

        guard message.count <= NoiseFrame.maximumLength else {
            throw NoiseError.messageTooLarge(message.count)
        }
        messagesDone += 1
        return message
    }

    // Reads the next message of the other side and gives its payload. After an error, this
    // handshake cannot continue.
    package mutating func readMessage(_ message: [UInt8]) throws -> [UInt8] {
        guard !isDone, !isMyTurn else {
            throw NoiseError.wrongTurn
        }
        guard message.count <= NoiseFrame.maximumLength else {
            throw NoiseError.messageTooLarge(message.count)
        }

        var rest = message[...]
        for token in pattern.messages[messagesDone] {
            switch token {
            case .e:
                let key = try Self.take(NoisePublicKey.length, from: &rest)
                remoteEphemeral = NoisePublicKey(key)
                mixEphemeral(NoisePublicKey(key)!)
            case .s:
                let length = NoisePublicKey.length + (symmetric.hasKey ? CipherState.tagLength : 0)
                let key = try symmetric.decryptAndHash(try Self.take(length, from: &rest))
                remoteStatic = NoisePublicKey(key)
            case .ee, .es, .se, .ss:
                symmetric.mixKey(try sharedSecret(for: token))
            case .psk:
                symmetric.mixKeyAndHash(presharedKey)
            }
        }
        let payload = try symmetric.decryptAndHash(Array(rest))

        messagesDone += 1
        return payload
    }

    // The keys of the connection. The hash is the same on the two sides and different for each
    // handshake.
    package func transport() throws -> NoiseTransport {
        guard isDone else {
            throw NoiseError.handshakeNotDone
        }
        let keys = symmetric.split()
        return NoiseTransport(
            sending: isInitiator ? keys.first : keys.second,
            receiving: isInitiator ? keys.second : keys.first,
            handshakeHash: symmetric.hash
        )
    }

    // With a pre-shared key, the key of one handshake is also part of the keys.
    private mutating func mixEphemeral(_ key: NoisePublicKey) {
        symmetric.mixHash(key.bytes)
        if pattern.usesPresharedKey {
            symmetric.mixKey(key.bytes)
        }
    }

    private func sharedSecret(for token: Token) throws -> [UInt8] {
        let usesLocalStatic: Bool
        let usesRemoteStatic: Bool
        switch token {
        case .ee: (usesLocalStatic, usesRemoteStatic) = (false, false)
        case .ss: (usesLocalStatic, usesRemoteStatic) = (true, true)
        case .es: (usesLocalStatic, usesRemoteStatic) = (!isInitiator, isInitiator)
        case .se: (usesLocalStatic, usesRemoteStatic) = (isInitiator, !isInitiator)
        case .e, .s, .psk: throw NoiseError.invalidKey
        }

        guard let remote = usesRemoteStatic ? remoteStatic : remoteEphemeral else {
            throw NoiseError.invalidKey
        }
        return try (usesLocalStatic ? localStatic : localEphemeral).sharedSecret(with: remote)
    }

    private static func take(_ count: Int, from rest: inout ArraySlice<UInt8>) throws -> [UInt8] {
        guard rest.count >= count else {
            throw NoiseError.messageTooShort
        }
        defer { rest = rest.dropFirst(count) }
        return Array(rest.prefix(count))
    }
}
