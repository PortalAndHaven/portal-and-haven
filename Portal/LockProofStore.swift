import Foundation
import HavenClient
import HavenCore
import Security

// The proofs of the lock are in the keychain, because macOS then gives them only to Portal. In the
// settings file, a program could copy a proof and put it back after the user turned the lock on again.
//
// A program can delete the item and make its own. That one has no correct proof, so the lock is on then.
nonisolated enum LockProofStore {
    private static var item: [CFString: Any] {
        [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: "\(HavenIdentifiers.portal).lock-proofs",
            kSecAttrAccount: "proofs",
        ]
    }

    static func load() -> LockProofs {
        var query = item
        query[kSecReturnData] = true
        query[kSecMatchLimit] = kSecMatchLimitOne

        var found: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &found) == errSecSuccess, let data = found as? Data else {
            return LockProofs()
        }
        return (try? JSONDecoder().decode(LockProofs.self, from: data)) ?? LockProofs()
    }

    // An earlier proof must not stay when the new ones cannot be saved. So the old item goes first.
    static func save(_ proofs: LockProofs) {
        SecItemDelete(item as CFDictionary)
        guard !proofs.isEmpty, let data = try? JSONEncoder().encode(proofs) else {
            return
        }
        var new = item
        new[kSecValueData] = data
        new[kSecAttrLabel] = "\(HavenVariant.current.portalName) lock"
        SecItemAdd(new as CFDictionary, nil)
    }
}
