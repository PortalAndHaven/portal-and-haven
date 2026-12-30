import Foundation

// Decides if somebody can see the window of Portal on a Mac. The window can stay open after the user
// left. Haven then sends the notifications of its session to the devices of the user.
public struct WatchedMac: Equatable, Sendable {
    // Somebody can read the screen for a while without a touch of the Mac.
    public static let longestReading: TimeInterval = 120
    // macOS does not tell when the user is back at a Mac that is not locked. So Portal looks each few
    // seconds, only while the user is away.
    public static let timeBetweenLooks: TimeInterval = 5

    public var isLocked = false
    public var screensAreOff = false
    // The Mac shows the desktop of a different user of the Mac.
    public var showsAnotherUser = false

    public init() {}

    private var hidesTheWindow: Bool {
        isLocked || screensAreOff || showsAnotherUser
    }

    public func isUnwatched(unusedFor: TimeInterval) -> Bool {
        hidesTheWindow || unusedFor >= Self.longestReading
    }

    // The seconds until the next look. Nil when macOS tells the next change.
    public func nextLook(unusedFor: TimeInterval) -> TimeInterval? {
        guard !hidesTheWindow else {
            return nil
        }
        guard unusedFor < Self.longestReading else {
            return Self.timeBetweenLooks
        }
        return max(Self.longestReading - unusedFor, 1)
    }
}
