import Foundation
import HavenLink

// The words of the right-click menu for more selected sessions, as in the drawing "Session · Mac ·
// More sessions selected · Menu". Each count is the number of sessions that the item works on.
//
// A session that runs has "End" and an ended session has "Close", as in the menu of one session.
// So a selection with the two kinds has the two items, and the word "ended" tells which sessions
// close. A search also finds a session that the user closed before. It has nothing to close.
public struct SelectedSessionsMenu: Equatable, Sendable {
    public let count: Int
    public let running: [SessionSummary]
    public let ended: [SessionSummary]

    public init(_ sessions: [SessionSummary]) {
        count = sessions.count
        running = sessions.filter { !$0.isEnded }
        ended = sessions.filter(\.needsClose)
    }

    public var moveTitle: String {
        "Move \(Self.sessions(count)) to"
    }

    public var endTitle: String? {
        running.isEmpty ? nil : "End \(Self.sessions(running.count))…"
    }

    public var closeTitle: String? {
        guard !ended.isEmpty else {
            return nil
        }
        return ended.count == count ? "Close \(Self.sessions(count))" : "Close \(Self.sessions(ended.count, kind: "ended "))"
    }

    // "1 session", "4 sessions" or "2 ended sessions".
    public static func sessions(_ count: Int, kind: String = "") -> String {
        count == 1 ? "1 \(kind)session" : "\(count) \(kind)sessions"
    }
}
