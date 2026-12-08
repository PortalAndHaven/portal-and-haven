import Foundation
import HavenCore
import HavenWire

// One session as a client of the daemon sees it: what the store keeps and what the keeper reports.
struct EngineSession: Equatable, Sendable {
    var stored: StoredSession
    // Nil when the daemon has no connection to the keeper of the session.
    var live: SessionInfo?
}

// What the engine reports after each change. The part of the daemon that serves the clients
// reads the new data from the engine and sends it on.
enum HavenChange: Equatable, Sendable {
    // The Haven has a new name.
    case havenChanged
    // A new project, or a project with a new name.
    case projectChanged(UUID)
    case projectRemoved(UUID)
    // A new session, or a session with new stored data or new live data.
    case sessionChanged(SessionID)
    // The session left the state and went to the history, or its line in the history changed. This
    // is its line in the history.
    case sessionEnded(StoredSession)
    // These sessions are gone from the state and from the history.
    case sessionsRemoved([SessionID])
    // A new device, or a device with a new time of its last connection.
    case deviceChanged(UUID)
    case deviceRemoved(UUID)
}
