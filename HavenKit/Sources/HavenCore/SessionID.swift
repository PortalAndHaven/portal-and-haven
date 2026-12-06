import Foundation

// Portal and the Haven app use the id too. So it is public.
public struct SessionID: Hashable, Sendable, Codable, CustomStringConvertible {
    package static let length = 8

    // No 0, 1, i, l or o, so a person can read an id aloud and type it without mistakes.
    private static let alphabet = Array("abcdefghjkmnpqrstuvwxyz23456789")

    public let rawValue: String

    public init?(_ rawValue: String) {
        guard rawValue.count == Self.length else {
            return nil
        }
        guard rawValue.allSatisfy({ Self.alphabet.contains($0) }) else {
            return nil
        }
        self.rawValue = rawValue
    }

    package static func random() -> SessionID {
        var generator = SystemRandomNumberGenerator()
        let characters = (0..<length).map { _ in alphabet.randomElement(using: &generator)! }
        return SessionID(String(characters))!
    }

    public var description: String { rawValue }

    public init(from decoder: Decoder) throws {
        let text = try decoder.singleValueContainer().decode(String.self)
        guard let id = SessionID(text) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "\(text) is not a session id."))
        }
        self = id
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}

package enum SessionName {
    package static let maximumLength = 64

    package static func isValid(_ name: String) -> Bool {
        guard !name.isEmpty, name.count <= maximumLength else {
            return false
        }
        return name.unicodeScalars.allSatisfy { scalar in
            scalar.isASCII && (CharacterSet.alphanumerics.contains(scalar) || "-_.".unicodeScalars.contains(scalar))
        }
    }
}
