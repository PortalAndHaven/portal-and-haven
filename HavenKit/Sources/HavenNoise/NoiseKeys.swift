import CryptoKit
import Foundation

// The public part of the key of a Haven or of a device. It is 32 bytes of Curve25519.
public struct NoisePublicKey: Hashable, Sendable, Codable {
    public static let length = 32

    public let bytes: [UInt8]

    public init?(_ bytes: [UInt8]) {
        guard bytes.count == Self.length else {
            return nil
        }
        self.bytes = bytes
    }

    // The key as text, for a file and for a QR code.
    public init?(text: String) {
        guard let data = Data(base64Encoded: text) else {
            return nil
        }
        self.init(Array(data))
    }

    public var text: String {
        Data(bytes).base64EncodedString()
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        guard let key = NoisePublicKey(text: try container.decode(String.self)) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "A public key is 32 bytes as base64 text.")
        }
        self = key
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(text)
    }
}

// The private part of the key of a Haven or of a device. It never leaves the Mac or the device
// that made it.
public struct NoisePrivateKey: Sendable {
    let key: Curve25519.KeyAgreement.PrivateKey

    public init() {
        key = Curve25519.KeyAgreement.PrivateKey()
    }

    public init?(bytes: [UInt8]) {
        guard bytes.count == NoisePublicKey.length, let key = try? Curve25519.KeyAgreement.PrivateKey(rawRepresentation: bytes) else {
            return nil
        }
        self.key = key
    }

    // For the keychain only.
    public var bytes: [UInt8] {
        Array(key.rawRepresentation)
    }

    public var publicKey: NoisePublicKey {
        NoisePublicKey(Array(key.publicKey.rawRepresentation))!
    }

    func sharedSecret(with other: NoisePublicKey) throws -> [UInt8] {
        guard
            let otherKey = try? Curve25519.KeyAgreement.PublicKey(rawRepresentation: other.bytes),
            let secret = try? key.sharedSecretFromKeyAgreement(with: otherKey)
        else {
            throw NoiseError.invalidKey
        }

        // Some public keys give only zeros for each private key. Such a key proves nothing.
        let bytes = secret.withUnsafeBytes { Array($0) }
        guard bytes.reduce(0, |) != 0 else {
            throw NoiseError.invalidKey
        }
        return bytes
    }
}

package enum NoiseError: Error, Equatable, CustomStringConvertible {
    case invalidKey
    case invalidPresharedKey
    case wrongTurn
    case messageTooShort
    case messageTooLarge(Int)
    case decryptionFailed
    case tooManyMessages
    case handshakeNotDone

    package var description: String {
        switch self {
        case .invalidKey: "A key of the handshake is not valid."
        case .invalidPresharedKey: "A pairing code must be 32 bytes."
        case .wrongTurn: "It is not the turn of this side in the handshake."
        case .messageTooShort: "An encrypted message is too short."
        case .messageTooLarge(let size): "An encrypted message of \(size) bytes is larger than the limit of \(NoiseFrame.maximumLength) bytes."
        case .decryptionFailed: "An encrypted message is not from the other side of this connection."
        case .tooManyMessages: "This connection sent the maximum number of messages."
        case .handshakeNotDone: "The handshake is not done."
        }
    }
}
