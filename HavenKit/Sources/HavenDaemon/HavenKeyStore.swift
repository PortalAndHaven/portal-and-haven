import CHavenSystem
import Foundation
import HavenCore
import HavenNoise
import Security

enum HavenKeyError: Error, Equatable, CustomStringConvertible {
    case keychain(OSStatus)
    case keyNotValid

    var description: String {
        switch self {
        case .keychain(let status): "Haven cannot use its key in the keychain: \(SecCopyErrorMessageString(status, nil) as String? ?? "error \(status)")."
        case .keyNotValid: "The stored key of Haven is not valid."
        }
    }
}

// The private key of this Haven, with the public key of each device that Haven paired itself.
//
// The names and the dates of the devices are in the state file. A program of the user can write in that
// file. So a device counts only when its key is here too. The two are in one item: without the item,
// Haven has a new key and no device can connect anymore.
struct HavenKeys: Codable {
    var key: NoisePrivateKey
    var devices: Set<NoisePublicKey>
    // The keys of the different people with whom the user shared a session. A key is never also in
    // `devices`. So what a key can do comes only from here, and not from the state file.
    var people: Set<NoisePublicKey>
    // True when this start made the key. The devices of the state file are then of a key that is gone.
    var isNew = false

    private enum CodingKeys: CodingKey {
        case key
        case devices
        case people
    }

    init(key: NoisePrivateKey = NoisePrivateKey(), devices: Set<NoisePublicKey> = [], people: Set<NoisePublicKey> = []) {
        self.key = key
        self.devices = devices.subtracting(people)
        self.people = people
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        guard let key = NoisePrivateKey(bytes: Array(try values.decode(Data.self, forKey: .key))) else {
            throw HavenKeyError.keyNotValid
        }
        self.key = key
        // An item of 0.6.2 has no people.
        people = try values.decodeIfPresent(Set<NoisePublicKey>.self, forKey: .people) ?? []
        devices = try values.decode(Set<NoisePublicKey>.self, forKey: .devices).subtracting(people)
    }

    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(Data(key.bytes), forKey: .key)
        try values.encode(devices.sorted { $0.text < $1.text }, forKey: .devices)
        try values.encode(people.sorted { $0.text < $1.text }, forKey: .people)
    }
}

// Where the daemon keeps the keys of this Haven. Each paired device knows the public part of the key of
// Haven. So the daemon never replaces a key that it cannot read: each device would lose its pairing.
enum HavenKeyStore: Equatable {
    // The keychain of the user. macOS gives the keys only to a program with the same identifier
    // and the same signature. So a new build reads them without a question. A different program
    // cannot read them.
    case keychain(service: String)
    // A folder that only the user can read. A build without a signature uses it, because macOS
    // takes each such build as a different program.
    case folder(URL)

    // Each version of the keys has a name of its own. An older Haven then does not find the keys of a
    // newer one, and what it writes does not count for the newer one.
    private enum Item: String {
        case keys = "connection-keys-2"
        // The same content, from a Haven of 0.6.2 up to 0.7.0.
        case keysOfBefore = "connection-keys"
        // Only the private key, from a Haven of before 0.6.2.
        case keyOfBefore = "connection-key"
        // The sessions that ran at the update to 0.7.1.
        case olderSessions = "sessions-of-before"
    }

    static func standard(paths: HavenPaths, environment: [String: String], team: String?) -> HavenKeyStore {
        #if DEBUG
        guard team != nil, HavenVariable.ofATest(HavenVariable.home, in: environment) == nil else {
            return .folder(paths.support)
        }
        #endif
        return .keychain(service: HavenIdentifiers.daemon)
    }

    // `devicesOfBefore` are the devices of the state file. They count one time: when the keys of a Haven of
    // before 0.6.2 become the keys of this one.
    func loadOrCreate(devicesOfBefore: Set<NoisePublicKey> = []) throws -> HavenKeys {
        if let keys = try keys(in: .keys) {
            removeTheItemsOfBefore()
            return keys
        }

        if let keys = try keys(in: .keysOfBefore) {
            move(keys)
            return keys
        }
        guard let stored = try load(.keyOfBefore) else {
            var keys = HavenKeys()
            try save(keys)
            keys.isNew = true
            return keys
        }
        guard let key = NoisePrivateKey(bytes: try Self.bytes(ofTheKeyOfBefore: stored, in: self)) else {
            throw HavenKeyError.keyNotValid
        }
        let keys = HavenKeys(key: key, devices: devicesOfBefore)
        move(keys)
        return keys
    }

    private func keys(in item: Item) throws -> HavenKeys? {
        guard let stored = try load(item) else {
            return nil
        }
        guard let keys = try? JSONDecoder().decode(HavenKeys.self, from: stored) else {
            throw HavenKeyError.keyNotValid
        }
        return keys
    }

    // Without the new item, the old one stays and the next start tries again.
    private func move(_ keys: HavenKeys) {
        if (try? save(keys)) != nil, (try? load(.keys)) != nil {
            removeTheItemsOfBefore()
        }
    }

    private func removeTheItemsOfBefore() {
        try? remove(.keysOfBefore)
        try? remove(.keyOfBefore)
    }

    // The sessions of before the update to 0.7.1 that still run. `running` has the sessions of the state
    // file with a socket. It counts one time, at the first start of 0.7.1. Later, the list only gets shorter.
    // With the keys of 0.7.1 and without a list, the first start is over. So this comes before the keys.
    func olderSessions(running: Set<SessionID>) throws -> Set<SessionID> {
        let known: Set<SessionID>?
        if let stored = try load(.olderSessions) {
            known = (try? JSONDecoder().decode(Set<SessionID>.self, from: stored)) ?? []
        } else {
            known = try load(.keys) == nil ? nil : []
        }
        let left = known.map(running.intersection) ?? running
        if left != known {
            try save(try JSONEncoder().encode(left), as: .olderSessions)
        }
        return left
    }

    func save(_ keys: HavenKeys) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try save(try encoder.encode(keys), as: .keys)
    }

    private func save(_ data: Data, as item: Item) throws {
        switch self {
        case .folder(let folder):
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let file = Self.file(item, in: folder)
            try data.write(to: file, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path(percentEncoded: false))
        case .keychain(let service):
            _ = haven_keychain_never_asks()
            let query = Self.query(item, service)
            var status = SecItemUpdate(query as CFDictionary, [kSecValueData: data] as CFDictionary)
            if status == errSecItemNotFound {
                var new = query
                new[kSecValueData] = data
                new[kSecAttrLabel] = "\(HavenVariant.current.havenName) \(item == .olderSessions ? "sessions" : "connection keys")"
                status = SecItemAdd(new as CFDictionary, nil)
            }
            guard status == errSecSuccess else {
                throw HavenKeyError.keychain(status)
            }
        }
    }

    private func load(_ item: Item) throws -> Data? {
        switch self {
        case .folder(let folder):
            let file = Self.file(item, in: folder)
            guard FileManager.default.fileExists(atPath: file.path(percentEncoded: false)) else {
                return nil
            }
            return try Data(contentsOf: file)
        case .keychain(let service):
            // The daemon has no window. So macOS must give an error and not a question.
            _ = haven_keychain_never_asks()

            var query = Self.query(item, service)
            query[kSecReturnData] = true
            query[kSecMatchLimit] = kSecMatchLimitOne
            var result: CFTypeRef?
            let status = SecItemCopyMatching(query as CFDictionary, &result)
            guard status != errSecItemNotFound else {
                return nil
            }
            guard status == errSecSuccess, let data = result as? Data else {
                throw HavenKeyError.keychain(status)
            }
            return data
        }
    }

    private func remove(_ item: Item) throws {
        switch self {
        case .folder(let folder):
            let file = Self.file(item, in: folder)
            if FileManager.default.fileExists(atPath: file.path(percentEncoded: false)) {
                try FileManager.default.removeItem(at: file)
            }
        case .keychain(let service):
            _ = haven_keychain_never_asks()
            let status = SecItemDelete(Self.query(item, service) as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else {
                throw HavenKeyError.keychain(status)
            }
        }
    }

    // The file of before had the key as base64 text. The keychain has its bytes.
    private static func bytes(ofTheKeyOfBefore data: Data, in store: HavenKeyStore) throws -> [UInt8] {
        guard case .folder = store else {
            return Array(data)
        }
        let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return Array(Data(base64Encoded: text) ?? Data())
    }

    private static func file(_ item: Item, in folder: URL) -> URL {
        folder.appending(path: item.rawValue, directoryHint: .notDirectory)
    }

    private static func query(_ item: Item, _ service: String) -> [CFString: Any] {
        [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: item.rawValue,
        ]
    }
}
