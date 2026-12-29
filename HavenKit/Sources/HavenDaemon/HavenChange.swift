import Foundation
import HavenCore
import HavenLink
import HavenWire

// What the AI tool of a session reported last.
struct ToolActivity: Equatable, Sendable {
    var activity: SessionActivity
    // What the tool waits for. Only with `needsInput`.
    var text: String?
}

// One session as a client of the daemon sees it: what the store keeps, what the keeper reports
// and what the AI tool of the session reports.
struct EngineSession: Equatable, Sendable {
    var stored: StoredSession
    // Nil when the daemon has no connection to the keeper of the session.
    var live: SessionInfo?
    // Nil when no tool reported what it does.
    var activity: ToolActivity?
    // The name of the AI tool of the session. Nil without a tool that Haven knows.
    var toolName: String?
}

// What the engine reports after each change. The part of the daemon that serves the clients
// reads the new data from the engine and sends it on.
enum HavenChange: Equatable, Sendable {
    // The Haven has a new name.
    case havenChanged
    // The setting "Colors and font" of Portal for this Haven changed.
    case colorsAndFontChanged
    // A new project, or a project with a new name.
    case projectChanged(UUID)
    case projectRemoved(UUID)
    // The projects have a different order.
    case projectOrderChanged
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
    // A template is new, changed or gone, or the order of the templates changed.
    case templatesChanged
}
