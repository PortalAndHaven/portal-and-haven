import CommonCrypto
import Foundation

// The number of 8 digits that Haven and Portal both show while the user confirms a new device. Each
// side makes it from its own end of the encrypted connection. So the two numbers are the same only
// when the device at the other end is the one that the user holds.
public struct CheckNumber: RawRepresentable, Codable, Hashable, Sendable {
    public static let digitCount = 8
    // Somebody between the two sides could try many keys until two numbers are the same. Each try
    // takes about a tenth of a second with this count, and there are 100 million numbers.
    private static let rounds: UInt32 = 600_000
    private static let salt = Array("Portal and Haven check number".utf8)

    public let rawValue: String

    public init?(rawValue: String) {
        guard rawValue.count == Self.digitCount, rawValue.allSatisfy({ $0.isASCII && $0.isNumber }) else {
            return nil
        }
        self.rawValue = rawValue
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
        let value = bytes.reduce(UInt64(0)) { $0 << 8 | UInt64($1) } % 100_000_000
        let digits = String(value)
        rawValue = String(repeating: "0", count: Self.digitCount - digits.count) + digits
    }

    // "4821 9375": two groups of four digits, as the drawings show them.
    public var parts: (String, String) {
        (String(rawValue.prefix(Self.digitCount / 2)), String(rawValue.suffix(Self.digitCount / 2)))
    }
}
