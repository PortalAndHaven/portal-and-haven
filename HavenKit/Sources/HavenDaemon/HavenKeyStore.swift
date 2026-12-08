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

// Where the daemon keeps the private key of this Haven. Each paired device knows the public part.
// So the daemon never replaces a key that it cannot read: each device would lose its pairing.
enum HavenKeyStore: Equatable {
    // The keychain of the user. macOS gives the key only to a program with the same identifier
    // and the same signature. So a new build reads it without a question. A different program
    // cannot read it.
    case keychain(service: String)
    // A file that only the user can read. A build without a signature uses it, because macOS
    // takes each such build as a different program.
    case file(URL)

    private static let account = "connection-key"

    static func standard(paths: HavenPaths, environment: [String: String], team: String?) -> HavenKeyStore {
        let hasOwnHome = !(environment[HavenVariable.home] ?? "").isEmpty
        guard team != nil, !hasOwnHome else {
            return .file(paths.support.appending(path: "connection-key", directoryHint: .notDirectory))
        }
        return .keychain(service: HavenIdentifiers.daemon)
    }

    func loadOrCreate() throws -> NoisePrivateKey {
        if let stored = try load() {
            guard let key = NoisePrivateKey(bytes: stored) else {
                throw HavenKeyError.keyNotValid
            }
            return key
        }

        let key = NoisePrivateKey()
        try save(key.bytes)
        return key
    }

    private func load() throws -> [UInt8]? {
        switch self {
        case .file(let file):
            guard FileManager.default.fileExists(atPath: file.path(percentEncoded: false)) else {
                return nil
            }
            return Array(Data(base64Encoded: try String(contentsOf: file, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)) ?? Data())
        case .keychain(let service):
            // The daemon has no window. So macOS must give an error and not a question.
            _ = haven_keychain_never_asks()

            var query = Self.item(service)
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
            return Array(data)
        }
    }

    private func save(_ key: [UInt8]) throws {
        switch self {
        case .file(let file):
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let created = FileManager.default.createFile(
                atPath: file.path(percentEncoded: false),
                contents: Data(Data(key).base64EncodedString().utf8),
                attributes: [.posixPermissions: 0o600]
            )
            guard created else {
                throw SystemError("write", code: EIO)
            }
        case .keychain(let service):
            var item = Self.item(service)
            item[kSecValueData] = Data(key)
            item[kSecAttrLabel] = "\(HavenVariant.current.havenName) connection key"
            let status = SecItemAdd(item as CFDictionary, nil)
            guard status == errSecSuccess else {
                throw HavenKeyError.keychain(status)
            }
        }
    }

    private static func item(_ service: String) -> [CFString: Any] {
        [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account,
        ]
    }
}
