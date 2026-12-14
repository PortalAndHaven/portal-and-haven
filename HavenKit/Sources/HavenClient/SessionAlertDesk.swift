import Foundation
import HavenCore
import HavenLink

// Decides when Portal shows a notification by itself, with no iCloud. Portal for the Mac does
// this for the sessions of the Haven on the same Mac. It has no clock: each call gets the time.
//
// The rule is the rule of Haven for a note to the devices (`NoteDesk` in the daemon), with one
// difference. Haven asks if a window shows the session. Portal asks if the user looks at the
// session in Portal now, because a window of Portal can be behind a different app.
//
// 1. A session goes to "input required" or to "done", and the user wants a notification for
//    that state.
// 2. The user does not look at that session at that moment.
// 3. Portal waits 5 seconds. The first two points are still true.
//
// A notification goes away when its session leaves that state, and when the user looks at the
// session.
public struct SessionAlertDesk: Sendable {
    public static let wait = Duration.seconds(5)

    public enum Action: Equatable, Sendable {
        case show(SessionID, SessionNote.Kind)
        case takeBack(SessionID)
    }

    // The state of each session at the last call. A session with a different state is not here.
    private var kinds: [SessionID: SessionNote.Kind] = [:]
    // The load of the sessions that `kinds` is of. Nil before the first sessions.
    private var load: Int?
    // The end of the wait of a session.
    private var waits: [SessionID: ContinuousClock.Instant] = [:]
    // The sessions that have a notification on the screen or in the list of the system.
    private var shown: Set<SessionID> = []

    public init() {}

    // The notifications that an earlier run of Portal left in the list of the system. The first
    // sessions then take back each one whose session has a different state now.
    public mutating func adopt(_ earlier: [SessionID: SessionNote.Kind]) {
        guard load == nil else {
            return
        }
        kinds = earlier
        shown = Set(earlier.keys)
    }

    // For each change of the sessions, of the session that the user looks at and of what the
    // user wants, and at the end of a wait.
    //
    // `kinds` has each session with a state that can give a notification. `load` is the number
    // of the load of the sessions: Haven sends the sessions again at each new connection.
    public mutating func follow(
        kinds new: [SessionID: SessionNote.Kind],
        load: Int,
        lookedAt: SessionID?,
        wanted: Set<SessionNote.Kind>,
        now: ContinuousClock.Instant
    ) -> [Action] {
        var actions: [Action] = []
        let before = kinds
        kinds = new

        // Portal does not know when a session of a new connection got its state. So a state
        // that a session already has gives no notification: only a change that Portal sees
        // does. A notification of before the connection stays while its session keeps the state.
        guard load == self.load else {
            self.load = load
            waits = [:]
            for id in Self.inOrder(shown) where new[id] != before[id] {
                takeBack(id, into: &actions)
            }
            return actions
        }

        for id in Self.inOrder(Set(before.keys).union(new.keys)) {
            let kind = new[id]
            guard kind == before[id] else {
                takeBack(id, into: &actions)
                if let kind, wanted.contains(kind), id != lookedAt {
                    waits[id] = now + Self.wait
                }
                continue
            }
            // The user sees the session, or wants no notification for this state anymore.
            if id == lookedAt || kind.map({ !wanted.contains($0) }) ?? false {
                takeBack(id, into: &actions)
            }
        }

        for id in Self.inOrder(Set(waits.filter { now >= $0.value }.keys)) {
            waits[id] = nil
            if let kind = new[id] {
                shown.insert(id)
                actions.append(.show(id, kind))
            }
        }
        return actions
    }

    // The next moment for a call of `follow`, also when nothing else changes.
    public var nextDeadline: ContinuousClock.Instant? {
        waits.values.min()
    }

    private mutating func takeBack(_ id: SessionID, into actions: inout [Action]) {
        waits[id] = nil
        if shown.remove(id) != nil {
            actions.append(.takeBack(id))
        }
    }

    // A fixed order, so the same changes give the same list of actions.
    private static func inOrder(_ ids: Set<SessionID>) -> [SessionID] {
        ids.sorted { $0.rawValue < $1.rawValue }
    }
}
