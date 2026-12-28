import Foundation
import HavenCore
import HavenLink
import HavenNoise

// A paired device as the daemon stores it. Haven stores only the public part of the key of a
// device. The private part never leaves the device.
struct StoredDevice: Codable, Equatable, Sendable {
    var id: UUID
    var name: String
    var kind: DeviceKind
    var publicKey: NoisePublicKey
    var pairedAt: Date
    var lastSeen: Date?

    // A device gives its own name. An empty name becomes the name of the kind of device.
    static func cleanName(_ name: String, kind: DeviceKind) -> String {
        let name = PlainText.name(name, longest: Device.longestName)
        return name.isEmpty ? kind.standardName : name
    }
}

extension DeviceKind {
    var standardName: String {
        switch self {
        case .iPhone: "iPhone"
        case .iPad: "iPad"
        case .mac: "Mac"
        }
    }
}

extension Person {
    init(_ stored: StoredDevice, isConnected: Bool) {
        self.init(id: stored.id, name: stored.name, kind: stored.kind, isConnected: isConnected, lastSeen: stored.lastSeen)
    }
}

extension Device {
    init(_ stored: StoredDevice, isConnected: Bool) {
        self.init(id: stored.id, name: stored.name, kind: stored.kind, isConnected: isConnected, lastSeen: stored.lastSeen)
    }
}
