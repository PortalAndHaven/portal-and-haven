import Foundation
import HavenLink

// What the user heard about the devices that Haven blocked. The Haven app keeps it in its settings. So a
// new start of the app or of its background program repeats no message and hides no new one.
public struct BlockedDeviceNotice: Codable, Equatable, Sendable {
    // The devices of the box in the tab "Devices", until the user closes it.
    public private(set) var open: [BlockedDevice] = []
    private var told: [UUID] = []

    private static let longestList = 200

    public init() {}

    // Gives the devices that the user did not hear about yet.
    public mutating func add(_ blocked: [BlockedDevice]) -> [BlockedDevice] {
        let new = blocked.filter { !told.contains($0.id) }
        guard !new.isEmpty else {
            return []
        }
        open += new
        told = Array((told + new.map(\.id)).suffix(Self.longestList))
        return new
    }

    public mutating func close() {
        open = []
    }
}
