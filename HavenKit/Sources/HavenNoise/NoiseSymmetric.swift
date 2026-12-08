import CryptoKit
import Foundation

// The names of the types and the functions in this file are the names of the Noise specification,
// revision 34 (https://noiseprotocol.org/noise.html), sections 5.1 and 5.2.

// One key with a counter. Each message uses the next number. So no number is used two times.
struct CipherState: Sendable {
    static let tagLength = 16

    private var key: SymmetricKey?
    private var counter: UInt64 = 0

    init(key: [UInt8]? = nil) {
        self.key = key.map { SymmetricKey(data: $0) }
    }

    var hasKey: Bool { key != nil }

    mutating func encrypt(_ plaintext: [UInt8], associatedData: [UInt8] = []) throws -> [UInt8] {
        guard let key else {
            return plaintext
        }
        guard let box = try? ChaChaPoly.seal(plaintext, using: key, nonce: try nonce(), authenticating: associatedData) else {
            throw NoiseError.decryptionFailed
        }
        counter += 1
        return Array(box.ciphertext) + Array(box.tag)
    }

    // A message that is not valid does not use a number. So the next valid message still opens.
    mutating func decrypt(_ ciphertext: [UInt8], associatedData: [UInt8] = []) throws -> [UInt8] {
        guard let key else {
            return ciphertext
        }
        guard ciphertext.count >= Self.tagLength else {
            throw NoiseError.messageTooShort
        }
        let split = ciphertext.count - Self.tagLength
        guard
            let box = try? ChaChaPoly.SealedBox(nonce: try nonce(), ciphertext: ciphertext[..<split], tag: ciphertext[split...]),
            let plaintext = try? ChaChaPoly.open(box, using: key, authenticating: associatedData)
        else {
            throw NoiseError.decryptionFailed
        }
        counter += 1
        return Array(plaintext)
    }

    // 4 bytes of zero and then the counter, with the lowest byte first. The specification keeps
    // the highest counter value for a different use.
    private func nonce() throws -> ChaChaPoly.Nonce {
        guard counter < UInt64.max else {
            throw NoiseError.tooManyMessages
        }
        var bytes = [UInt8](repeating: 0, count: 4)
        withUnsafeBytes(of: counter.littleEndian) { bytes.append(contentsOf: $0) }
        return try ChaChaPoly.Nonce(data: bytes)
    }
}

// The state that the two sides build together in the handshake. Each key and each message of the
// handshake changes it. The two sides get the same keys only when they saw the same handshake.
struct SymmetricState {
    private static let hashLength = 32

    private var chainingKey: [UInt8]
    private(set) var hash: [UInt8]
    private var cipher = CipherState()

    init(protocolName: String) {
        let name = Array(protocolName.utf8)
        hash = name.count <= Self.hashLength
            ? name + [UInt8](repeating: 0, count: Self.hashLength - name.count)
            : Array(SHA256.hash(data: name))
        chainingKey = hash
    }

    var hasKey: Bool { cipher.hasKey }

    mutating func mixKey(_ material: [UInt8]) {
        let output = derive(material, count: 2)
        chainingKey = output[0]
        cipher = CipherState(key: output[1])
    }

    mutating func mixHash(_ data: [UInt8]) {
        hash = Array(SHA256.hash(data: hash + data))
    }

    mutating func mixKeyAndHash(_ material: [UInt8]) {
        let output = derive(material, count: 3)
        chainingKey = output[0]
        mixHash(output[1])
        cipher = CipherState(key: output[2])
    }

    mutating func encryptAndHash(_ plaintext: [UInt8]) throws -> [UInt8] {
        let ciphertext = try cipher.encrypt(plaintext, associatedData: hash)
        mixHash(ciphertext)
        return ciphertext
    }

    mutating func decryptAndHash(_ ciphertext: [UInt8]) throws -> [UInt8] {
        let plaintext = try cipher.decrypt(ciphertext, associatedData: hash)
        mixHash(ciphertext)
        return plaintext
    }

    // The two keys of the connection after the handshake. The side that started the handshake
    // sends with the first key.
    func split() -> (first: CipherState, second: CipherState) {
        let output = derive([], count: 2)
        return (CipherState(key: output[0]), CipherState(key: output[1]))
    }

    // The HKDF of the specification with an empty info value. It is the same as HKDF of RFC 5869.
    private func derive(_ material: [UInt8], count: Int) -> [[UInt8]] {
        let key = HKDF<SHA256>.deriveKey(
            inputKeyMaterial: SymmetricKey(data: material),
            salt: chainingKey,
            outputByteCount: count * Self.hashLength
        )
        let bytes = key.withUnsafeBytes { Array($0) }
        return (0..<count).map { Array(bytes[$0 * Self.hashLength..<($0 + 1) * Self.hashLength]) }
    }
}
