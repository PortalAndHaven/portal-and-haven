import CommonCrypto
import CryptoKit
import Foundation

// The number of 8 digits that Haven and Portal both show while the user confirms a new device. Each
// side makes it from its own end of the encrypted connection. So the two numbers are the same only
// when the device at the other end is the one that the user holds.
public struct CheckNumber: RawRepresentable, Codable, Hashable, Sendable {
    public static let digitCount = 8
    private static let context = Array("Portal and Haven check number of two values".utf8)
    // For a Portal or a Haven of before 0.9.5. The number then comes only from the connection. Somebody
    // between the two sides could try many keys until two numbers are the same. Each try takes about a
    // tenth of a second with this count.
    private static let rounds: UInt32 = 600_000
    private static let salt = Array("Portal and Haven check number".utf8)

    public let rawValue: String

    public init?(rawValue: String) {
        guard rawValue.count == Self.digitCount, rawValue.allSatisfy({ $0.isASCII && $0.isNumber }) else {
            return nil
        }
        self.rawValue = rawValue
    }

    // Each part has a fixed length, so two different sets of parts never give the same input.
    package init(handshakeHash: [UInt8], ofPortal: CheckNumberValue, ofHaven: CheckNumberValue) {
        self.init(bytes: SHA256.hash(data: Self.context + handshakeHash + ofPortal.bytes + ofHaven.bytes).prefix(8))
    }

    package init(handshakeHash: [UInt8]) {
        var bytes = [UInt8](repeating: 0, count: 8)
        let status = handshakeHash.withUnsafeBytes { hash in
            CCKeyDerivationPBKDF(
                CCPBKDFAlgorithm(kCCPBKDF2),
                hash.bindMemory(to: CChar.self).baseAddress, hash.count,
                Self.salt, Self.salt.count,
                CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), Self.rounds,
                &bytes, bytes.count
            )
        }
        precondition(status == kCCSuccess, "macOS and iOS always have this function.")
        self.init(bytes: bytes)
    }

    private init(bytes: some Sequence<UInt8>) {
        let value = bytes.reduce(UInt64(0)) { $0 << 8 | UInt64($1) } % 100_000_000
        let digits = String(value)
        rawValue = String(repeating: "0", count: Self.digitCount - digits.count) + digits
    }

    // "4821 9375": two groups of four digits, as the drawings show them.
    public var parts: (String, String) {
        (String(rawValue.prefix(Self.digitCount / 2)), String(rawValue.suffix(Self.digitCount / 2)))
    }
}

// The random value of one side for the check number. Portal first sends only the commitment to its value.
// Then Haven sends its value, and after that Portal sends its own. So each side chose its value before it
// knew the value of the other side. Somebody between the two sides cannot search for a value that makes the
// two numbers the same: they get one guess for each pairing.
public struct CheckNumberValue: Codable, Equatable, Sendable {
    package static let length = 32
    private static let commitmentContext = Array("Portal and Haven check number commitment".utf8)

    package let bytes: [UInt8]

    package init() {
        var generator = SystemRandomNumberGenerator()
        bytes = (0..<Self.length).map { _ in UInt8.random(in: .min ... .max, using: &generator) }
    }

    package init?(bytes: [UInt8]) {
        guard bytes.count == Self.length else {
            return nil
        }
        self.bytes = bytes
    }

    // The hash of the handshake is a part of it. So nobody can use the commitment of one connection on a
    // different one.
    package func commitment(handshakeHash: [UInt8]) -> Data {
        Data(SHA256.hash(data: Self.commitmentContext + handshakeHash + bytes))
    }

    private enum CodingKeys: String, CodingKey {
        case value
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        guard let value = Self(bytes: Array(try container.decode(Data.self, forKey: .value))) else {
            throw DecodingError.dataCorruptedError(forKey: .value, in: container, debugDescription: "A value has \(Self.length) bytes.")
        }
        self = value
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(Data(bytes), forKey: .value)
    }
}
