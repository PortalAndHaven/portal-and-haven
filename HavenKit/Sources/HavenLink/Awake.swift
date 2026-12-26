import Foundation

// The setting "Keep this Mac awake" of the Haven app, in the order of its menu.
public enum AwakeTime: String, Codable, Sendable, CaseIterable {
    case always
    // While a session works. A terminal that shows only its prompt lets the Mac sleep.
    case whileBusy = "while_busy"
    case never

    // A choice of a newer version is unknown here. The standard is then the best guess.
    public init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer().decode(String.self)
        self = AwakeTime(rawValue: value) ?? .whileBusy
    }

    public var title: String {
        switch self {
        case .always: "Always"
        case .whileBusy: "While a session is busy"
        case .never: "Never"
        }
    }
}

// What the user chose for "Keep this Mac awake": the menu and the switch for the lid below it. The
// switch "Always awake" of the menu bar panel changes both with one click.
public struct AwakeChoice: Codable, Equatable, Sendable {
    public static let standard = AwakeChoice(time: .whileBusy, withLidClosed: false)

    public var time: AwakeTime
    public var withLidClosed: Bool

    public init(time: AwakeTime, withLidClosed: Bool) {
        self.time = time
        self.withLidClosed = withLidClosed
    }

    public func isAlwaysAwake(hasLid: Bool) -> Bool {
        time == .always && (withLidClosed || !hasLid)
    }

    public func alwaysAwake(hasLid: Bool) -> AwakeChoice {
        AwakeChoice(time: .always, withLidClosed: hasLid || withLidClosed)
    }

    // The choice after "Always awake" goes off. A user who chose "Always" in the settings has no
    // earlier choice that lets the Mac sleep.
    public static func afterAlwaysAwake(_ earlier: AwakeChoice?, hasLid: Bool) -> AwakeChoice {
        guard let earlier, !earlier.isAlwaysAwake(hasLid: hasLid) else {
            return .standard
        }
        return earlier
    }
}

extension HavenSettings {
    public var awakeChoice: AwakeChoice {
        get { AwakeChoice(time: awakeTime, withLidClosed: awakeWithLidClosed) }
        set {
            awakeTime = newValue.time
            awakeWithLidClosed = newValue.withLidClosed
        }
    }
}

// Why a Mac with its lid closed goes to sleep, also when the user wants it awake.
public enum AwakeLimit: String, Codable, Sendable {
    case batteryLow = "battery_low"
    case tooHot = "too_hot"

    // Below this percentage a Mac on battery goes to sleep with its lid closed.
    public static let lowestBattery = 20
}

// How the Mac with Haven stays awake now. The Haven app shows it. Portal for the Mac shows a
// warning when a different Mac goes to sleep.
public struct AwakeState: Codable, Equatable, Sendable {
    public var hasLid: Bool
    // False when macOS did not take the request to stay awake with the lid closed.
    public var worksWithTheLidClosed: Bool
    // Nil while nothing stops the Mac from staying awake with its lid closed, and while the user
    // does not want that.
    public var limit: AwakeLimit?
    // True from the moment that Haven lets the Mac go to sleep because of the limit.
    public var goesToSleep: Bool

    public init(hasLid: Bool, worksWithTheLidClosed: Bool = true, limit: AwakeLimit? = nil, goesToSleep: Bool = false) {
        self.hasLid = hasLid
        self.worksWithTheLidClosed = worksWithTheLidClosed
        self.limit = limit
        self.goesToSleep = goesToSleep
    }

    // A limit of a newer version is unknown here. Without this, the complete message about the
    // sessions of that Haven would be lost.
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        hasLid = try values.decode(Bool.self, forKey: .hasLid)
        worksWithTheLidClosed = try values.decode(Bool.self, forKey: .worksWithTheLidClosed)
        limit = try values.decodeIfPresent(String.self, forKey: .limit).flatMap(AwakeLimit.init)
        goesToSleep = try values.decode(Bool.self, forKey: .goesToSleep)
    }
}

// The warning for the devices of the user: the Mac goes to sleep with its lid closed. It travels
// as a `SessionNote` does: as a small record in the private iCloud database of the user.
public struct SleepWarning: Codable, Equatable, Sendable, Identifiable {
    // The kind of the record in iCloud, next to the kinds of `SessionNote`.
    public static let kind = "mac_sleeps"
    public static let subscriptionID = "session-notes-mac_sleeps"
    public static let title = "⚠️ Your Mac is going to sleep"

    public var id: UUID
    public var haven: HavenInfo
    public var limit: AwakeLimit
    public var time: Date

    public init(id: UUID = UUID(), haven: HavenInfo, limit: AwakeLimit, time: Date) {
        self.id = id
        self.haven = haven
        self.limit = limit
        self.time = time
    }

    public var text: String {
        switch limit {
        case .tooHot: "\(haven.name) got too hot with its lid closed. Your sessions continue once you open the lid."
        case .batteryLow: "The battery of \(haven.name) dropped below \(AwakeLimit.lowestBattery)%. Your sessions continue once you open the lid."
        }
    }

    public var payload: String? {
        NotePayload.text(of: self)
    }

    public init?(recordFields: [String: Any]?) {
        guard let warning = NotePayload.value(Self.self, recordFields: recordFields) else {
            return nil
        }
        self = warning
    }

    public init?(notification userInfo: [AnyHashable: Any]) {
        self.init(recordFields: NotePayload.recordFields(notification: userInfo))
    }
}
