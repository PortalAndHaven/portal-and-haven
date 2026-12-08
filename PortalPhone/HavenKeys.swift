import Foundation
import HavenCore
import HavenNoise
import Security

// The keys of this device for one Haven: the private key of the device, and the public key of
// that Haven. They are in the Keychain of this device only. They are in no backup.
nonisolated struct HavenKeys: Sendable {
    enum Stored {
        case found(HavenKeys)
        // The Keychain has no keys for this Haven, for example on a new iPhone with a backup of
        // the old one.
        case missing
        // iOS does not give the keys now, for example because the iPhone is locked.
        case notAvailable
    }

    let device: NoisePrivateKey
    let haven: NoisePublicKey

    private static let service = "\(HavenIdentifiers.portal).haven-keys"

    static func stored(for haven: UUID) -> Stored {
        var query = item(for: haven)
        query[kSecReturnData] = true
        query[kSecMatchLimit] = kSecMatchLimitOne

        var found: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &found)
        guard status != errSecItemNotFound else {
            return .missing
        }
        guard status == errSecSuccess, let data = found as? Data else {
            return .notAvailable
        }

        let bytes = Array(data)
        guard
            bytes.count == 2 * NoisePublicKey.length,
            let device = NoisePrivateKey(bytes: Array(bytes[..<NoisePublicKey.length])),
            let key = NoisePublicKey(Array(bytes[NoisePublicKey.length...]))
        else {
            return .missing
        }
        return .found(HavenKeys(device: device, haven: key))
    }

    // False when the Keychain did not take the keys.
    func save(for haven: UUID) -> Bool {
        Self.remove(for: haven)
        var item = Self.item(for: haven)
        item[kSecValueData] = Data(device.bytes + self.haven.bytes)
        item[kSecAttrAccessible] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }

    static func remove(for haven: UUID) {
        SecItemDelete(item(for: haven) as CFDictionary)
    }

    private static func item(for haven: UUID) -> [CFString: Any] {
        [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: haven.uuidString,
        ]
    }
}
