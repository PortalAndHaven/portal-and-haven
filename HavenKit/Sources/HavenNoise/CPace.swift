import CryptoKit
import Foundation

// CPace, a key exchange for two sides that share a short secret such as a code of 6 numbers. The
// names here are the names of its specification, `draft-irtf-cfrg-cpace-21`, with the suite
// CPACE-X25519-SHA512 and the mode with an initiator and a responder.
//
// One run gives a person without the secret one guess. A record of a run gives no way to check a
// guess later. So the secret can be short.
package enum CPace {
    package static let shareLength = 32
    package static let proofLength = 64

    private static let groupName = Array("CPace255".utf8)
    // SHA-512 takes its input in blocks of this many bytes.
    private static let hashBlockLength = 128
    private static let fieldLength = 32

    // The length of the bytes before them, in the form LEB128 of the specification.
    static func prependLength(_ bytes: [UInt8]) -> [UInt8] {
        var length = bytes.count
        var encoded: [UInt8] = []
        repeat {
            encoded.append(UInt8(length & 0x7F) | (length >= 128 ? 0x80 : 0))
            length >>= 7
        } while length > 0
        return encoded + bytes
    }

    static func lengthValues(_ parts: [UInt8]...) -> [UInt8] {
        parts.flatMap(prependLength)
    }

    // The zeros fill the first block of the hash together with the group name and the secret. So
    // the work of the hash does not depend on the length of a short secret.
    static func generatorString(secret: [UInt8], channel: [UInt8], sessionID: [UInt8]) -> [UInt8] {
        let padding = max(0, hashBlockLength - 1 - prependLength(secret).count - prependLength(groupName).count)
        return lengthValues(groupName, secret, [UInt8](repeating: 0, count: padding), channel, sessionID)
    }

    // The point that the two sides start from. Only a side with the secret can make it.
    static func generator(secret: [UInt8], channel: [UInt8], sessionID: [UInt8]) -> [UInt8] {
        let hash = SHA512.hash(data: generatorString(secret: secret, channel: channel, sessionID: sessionID))
        return Elligator2.map(Array(hash.prefix(fieldLength)))
    }

    static func sessionKey(sessionID: [UInt8], point: [UInt8], transcript: [UInt8]) -> [UInt8] {
        Array(SHA512.hash(data: lengthValues(groupName + Array("_ISK".utf8), sessionID, point) + transcript))
    }
}

// One side of one run of CPace. A side works for one run only: its secret number is never used
// two times.
package struct CPaceSide: Sendable {
    package enum Role: Sendable {
        case initiator
        case responder
    }

    private let role: Role
    private let sessionID: [UInt8]
    private let associatedData: [UInt8]
    private let scalar: NoisePrivateKey
    // What this side sends to the other side.
    package let share: [UInt8]

    // `channel` and `sessionID` must be the same on the two sides. `associatedData` is public data
    // of this side that the other side must have seen unchanged.
    package init(role: Role, secret: [UInt8], channel: [UInt8], sessionID: [UInt8], associatedData: [UInt8], scalar: NoisePrivateKey = NoisePrivateKey()) throws {
        guard let generator = NoisePublicKey(CPace.generator(secret: secret, channel: channel, sessionID: sessionID)) else {
            throw NoiseError.invalidKey
        }
        self.role = role
        self.sessionID = sessionID
        self.associatedData = associatedData
        self.scalar = scalar
        share = try scalar.sharedSecret(with: generator)
    }

    // The keys of this run, from what the other side sent. A share that gives the same result
    // for each secret number gives an error: such a share proves nothing.
    package func keys(otherShare: [UInt8], otherAssociatedData: [UInt8]) throws -> CPaceKeys {
        guard let other = NoisePublicKey(otherShare) else {
            throw NoiseError.invalidKey
        }
        let point = try scalar.sharedSecret(with: other)

        let own = CPace.lengthValues(share, associatedData)
        let others = CPace.lengthValues(otherShare, otherAssociatedData)
        let transcript = role == .initiator ? own + others : others + own
        let sessionKey = CPace.sessionKey(sessionID: sessionID, point: point, transcript: transcript)
        return CPaceKeys(sessionKey: sessionKey, sessionID: sessionID, own: own, others: others)
    }
}

// What a run of CPace gives one side. The two sides have the same keys only when they had the
// same secret and saw the same messages.
package struct CPaceKeys: Sendable {
    // Only this target can read the key of the run. A different target gets `key(named:)`.
    let sessionKey: SymmetricKey
    private let proofKey: SymmetricKey
    private let sessionID: [UInt8]
    private let othersMessage: [UInt8]
    // The proof for the other side that this side has the keys. It is the check of section 10.4
    // of the specification, over the message that this side sent.
    package let proof: [UInt8]

    init(sessionKey: [UInt8], sessionID: [UInt8], own: [UInt8], others: [UInt8]) {
        self.sessionKey = SymmetricKey(data: sessionKey)
        self.sessionID = sessionID
        proofKey = SymmetricKey(data: Array(SHA512.hash(data: Array("CPaceMac".utf8) + sessionID + sessionKey)))
        othersMessage = others
        proof = Array(HMAC<SHA512>.authenticationCode(for: own, using: proofKey))
    }

    // True when the other side has the same keys. The compare takes the same time for each proof.
    package func accepts(proof: [UInt8]) -> Bool {
        HMAC<SHA512>.isValidAuthenticationCode(proof, authenticating: othersMessage, using: proofKey)
    }

    // A key of 32 bytes for one use. Each name gives a different key. The key of the run itself
    // never leaves this type, as the specification asks.
    package func key(named name: String) -> [UInt8] {
        let key = HKDF<SHA256>.deriveKey(inputKeyMaterial: sessionKey, salt: sessionID, info: Array(name.utf8), outputByteCount: 32)
        return key.withUnsafeBytes { Array($0) }
    }
}
