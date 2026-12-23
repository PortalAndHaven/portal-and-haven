import Foundation

// The settings of Portal for the Mac that the haven tool shows and changes. Portal keeps them. The
// setting "Colors and font" is not here, because each Haven keeps its own.
public struct PortalSettings: Codable, Equatable, Sendable {
    // The name of the template of the setting "New session". Nil for "Ask every time".
    public var newSession: String?
    // The names that the setting "New session" offers.
    public var newSessionChoices: [String]
    public var notifiesWhenASessionNeedsInput: Bool
    public var notifiesWhenASessionIsDone: Bool
    public var namesTheHaven: Bool
    public var locksPortal: Bool
    public var sendsCrashReports: Bool
    // Nil until a terminal of Portal told the size of the config.
    public var textSize: Double?

    public init(
        newSession: String?,
        newSessionChoices: [String],
        notifiesWhenASessionNeedsInput: Bool,
        notifiesWhenASessionIsDone: Bool,
        namesTheHaven: Bool,
        locksPortal: Bool,
        sendsCrashReports: Bool,
        textSize: Double?
    ) {
        self.newSession = newSession
        self.newSessionChoices = newSessionChoices
        self.notifiesWhenASessionNeedsInput = notifiesWhenASessionNeedsInput
        self.notifiesWhenASessionIsDone = notifiesWhenASessionIsDone
        self.namesTheHaven = namesTheHaven
        self.locksPortal = locksPortal
        self.sendsCrashReports = sendsCrashReports
        self.textSize = textSize
    }
}

// A change of the settings of Portal for the Mac. Portal keeps its own value for each setting that
// has no value here.
public struct SentPortalSettings: Codable, Equatable, Sendable {
    // One of `newSessionChoices`, or `asksEveryTime`.
    public var newSession: String?
    public var notifiesWhenASessionNeedsInput: Bool?
    public var notifiesWhenASessionIsDone: Bool?
    public var namesTheHaven: Bool?
    public var locksPortal: Bool?
    public var sendsCrashReports: Bool?
    public var textSize: Double?

    public static let asksEveryTime = "Ask every time"
    public static let textSizes: ClosedRange<Double> = 6...48

    public init(
        newSession: String? = nil,
        notifiesWhenASessionNeedsInput: Bool? = nil,
        notifiesWhenASessionIsDone: Bool? = nil,
        namesTheHaven: Bool? = nil,
        locksPortal: Bool? = nil,
        sendsCrashReports: Bool? = nil,
        textSize: Double? = nil
    ) {
        self.newSession = newSession
        self.notifiesWhenASessionNeedsInput = notifiesWhenASessionNeedsInput
        self.notifiesWhenASessionIsDone = notifiesWhenASessionIsDone
        self.namesTheHaven = namesTheHaven
        self.locksPortal = locksPortal
        self.sendsCrashReports = sendsCrashReports
        self.textSize = textSize
    }
}

// One Haven on a different Mac that Portal on this Mac is paired with.
public struct LinkedHaven: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var name: String
    public var isConnected: Bool

    public init(id: UUID, name: String, isConnected: Bool) {
        self.id = id
        self.name = name
        self.isConnected = isConnected
    }
}
