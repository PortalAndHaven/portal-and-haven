import CryptoKit
import Foundation
import HavenNoise

// The proof that Portal itself stored a choice that makes its lock weaker.
//
// Each program of the user can change the settings file of an app. The haven command and the AI tools run
// as such a program, and the lock is there to stop them. So a choice in that file only counts with a proof
// in the keychain. Portal makes the proof with its private key for each paired Haven, and macOS gives those
// keys only to Portal. A program that replaces the keys cannot reach the other Macs anymore.
public struct LockProofs: Codable, Equatable, Sendable {
    public enum Choice: String, Sendable {
        case lockIsOff = "lock_is_off"
        case toolReachesOtherMacsWhileLocked = "tool_reaches_other_macs_while_locked"
    }

    // The keys of this device, by the id of the Haven.
    public typealias Keys = [UUID: NoisePrivateKey]

    private var proofs: [String: Data] = [:]

    public init() {}

    public var isEmpty: Bool {
        proofs.isEmpty
    }

    public init(of choices: Set<Choice>, with keys: Keys) {
        for choice in choices {
            for (haven, key) in keys {
                proofs[Self.name(choice, haven)] = Data(HMAC<SHA256>.authenticationCode(for: Self.message(choice, haven), using: Self.secret(key)))
            }
        }
    }

    // True when Portal stored this choice while it had each of these keys. Without a paired Haven there is
    // no other Mac to protect, so the choice then needs no proof.
    public func prove(_ choice: Choice, with keys: Keys) -> Bool {
        keys.allSatisfy { haven, key in
            guard let proof = proofs[Self.name(choice, haven)] else {
                return false
            }
            return HMAC<SHA256>.isValidAuthenticationCode(proof, authenticating: Self.message(choice, haven), using: Self.secret(key))
        }
    }

    private static func name(_ choice: Choice, _ haven: UUID) -> String {
        "\(choice.rawValue)/\(haven.uuidString)"
    }

    private static func message(_ choice: Choice, _ haven: UUID) -> Data {
        Data("portal-lock/1/\(name(choice, haven))".utf8)
    }

    private static func secret(_ key: NoisePrivateKey) -> SymmetricKey {
        SymmetricKey(data: key.bytes)
    }
}
