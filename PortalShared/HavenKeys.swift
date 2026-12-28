import Foundation
import HavenClient
import HavenCore
import HavenLink
import HavenNoise
import Security
import SwiftUI

// The keys of this device for one Haven: the private key of the device, and the public key of
// that Haven.
//
// On the iPhone they are in the Keychain of this device only, in no backup. On the Mac they are
// in the keychain of the user. macOS gives the item only to a program with the same identifier
// and the same signature. Portal for the Mac has no signing profile for the other kind of
// keychain, so this is the standard keychain of macOS. A backup of the Mac can hold it.
nonisolated struct HavenKeys: Sendable {
    enum Stored {
        case found(HavenKeys)
        // The keychain has no keys for this Haven, for example on a new iPhone with a backup of
        // the old one.
        case missing
        // The system does not give the keys now, for example because the iPhone is locked.
        case notAvailable
    }

    let device: NoisePrivateKey
    let haven: NoisePublicKey

    // The name of the items since the first build of Portal for the iPhone. A new build must find
    // the keys of an older build.
    private static let firstService = "\(HavenIdentifiers.portal).haven-keys"
    // On the Mac, the items have a new name since 0.7.1. An older Portal then does not find them.
    #if os(macOS)
    private static let service = "\(firstService)-2"
    #else
    private static let service = firstService
    #endif

    static func stored(for haven: UUID) -> Stored {
        #if os(macOS)
        let stored = stored(for: haven, in: service)
        switch stored {
        case .found:
            removeTheItemOfBefore(for: haven)
            return stored
        case .notAvailable:
            // The old item can be the only one.
            return stored
        case .missing:
            let before = self.stored(for: haven, in: firstService)
            // Without the new item, the old one stays and the next read tries again.
            if case .found(let keys) = before, keys.save(for: haven) {
                removeTheItemOfBefore(for: haven)
            }
            return before
        }
        #else
        return stored(for: haven, in: service)
        #endif
    }

    private static func removeTheItemOfBefore(for haven: UUID) {
        SecItemDelete(item(for: haven, in: firstService) as CFDictionary)
    }

    private static func stored(for haven: UUID, in service: String) -> Stored {
        var query = item(for: haven, in: service)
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

    // False when the keychain did not take the keys.
    func save(for haven: UUID) -> Bool {
        SecItemDelete(Self.item(for: haven, in: Self.service) as CFDictionary)
        var item = Self.item(for: haven, in: Self.service)
        item[kSecValueData] = Data(device.bytes + self.haven.bytes)
        #if os(iOS)
        item[kSecAttrAccessible] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        #else
        item[kSecAttrLabel] = "\(HavenVariant.current.portalName) key for a Haven"
        #endif
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }

    static func remove(for haven: UUID) {
        SecItemDelete(item(for: haven, in: service) as CFDictionary)
        removeTheItemOfBefore(for: haven)
    }

    private static func item(for haven: UUID, in service: String) -> [CFString: Any] {
        [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: haven.uuidString,
        ]
    }
}

extension PairedHaven {
    func route(with keys: HavenKeys) -> DeviceRoute {
        route(device: keys.device, haven: keys.haven)
    }

    // A Haven of a different person chooses its own name. The icon tells it from a Haven of the user.
    var icon: ImageResource {
        isOfAnotherPerson ? .users : macKind.icon
    }
}

extension Optional<MacKind> {
    // The designs show a MacBook with the icon `laptop` and a Mac mini with the icon `server`.
    var icon: ImageResource {
        switch self {
        case .laptop: .laptop
        case .desktop: .server
        case nil: .monitor
        }
    }
}
