import Foundation

// The models that a client and the daemon share. Portal and the Haven app use them too.

public struct HavenInfo: Codable, Equatable, Sendable {
    public var id: UUID
    public var name: String

    public init(id: UUID, name: String) {
        self.id = id
        self.name = name
    }
}

// A project is a folder with a name. A new session of the project starts in that folder.
public struct Project: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var name: String
    public var folder: String
    // The project that Haven makes by itself. A session that fits no other project goes here.
    public var isHomeFolder: Bool

    public init(id: UUID, name: String, folder: String, isHomeFolder: Bool = false) {
        self.id = id
        self.name = name
        self.folder = folder
        self.isHomeFolder = isHomeFolder
    }
}

// How long an ended session stays in the list. After that time, a search still finds it, until
// Haven removes the session. The last option keeps the session in the list for all that time.
public enum EndedSessionTime: String, Codable, CaseIterable, Sendable {
    case oneHour = "one_hour"
    case sixHours = "six_hours"
    case twelveHours = "twelve_hours"
    case oneDay = "one_day"
    case threeDays = "three_days"
    case sevenDays = "seven_days"
    case asLongAsPossible = "as_long_as_possible"

    public var seconds: TimeInterval? {
        switch self {
        case .oneHour: 3600
        case .sixHours: 6 * 3600
        case .twelveHours: 12 * 3600
        case .oneDay: 24 * 3600
        case .threeDays: 3 * 24 * 3600
        case .sevenDays: 7 * 24 * 3600
        case .asLongAsPossible: nil
        }
    }
}
