import Foundation
import HavenCore
import HavenLink

// Where the key for a new terminal of Portal for the Mac starts its session. The key works as
// the key for a new tab of a terminal app: it asks nothing. So the place comes from what the
// window shows.
public struct NewTerminalPlace<Haven: Hashable>: Equatable {
    public let haven: Haven
    public let project: UUID
    // Nil for a session directly in its project.
    public let group: UUID?

    public init(haven: Haven, project: UUID, group: UUID?) {
        self.haven = haven
        self.project = project
        self.group = group
    }

    // `shown` is the session that the window shows. `havens` are the Havens in the order of the
    // sidebar, so the Haven on this Mac is the first one.
    //
    // The new terminal starts next to the session that the user looks at: in its project and its
    // group, on its Haven. Without such a session it starts in the Home folder of the first
    // Haven with a connection. Nil when no Haven has a connection.
    public static func find(
        shown: (haven: Haven, session: SessionID)?,
        havens: [(haven: Haven, snapshot: HavenSnapshot, isConnected: Bool)]
    ) -> NewTerminalPlace? {
        let connected = havens.filter(\.isConnected)
        if let shown, let ofTheSession = connected.first(where: { $0.haven == shown.haven }) {
            let snapshot = ofTheSession.snapshot
            if let session = snapshot.session(shown.session), snapshot.project(session.project) != nil {
                return NewTerminalPlace(haven: shown.haven, project: session.project, group: snapshot.group(of: session)?.id)
            }
        }
        for haven in connected {
            if let home = haven.snapshot.projects.first(where: \.isHomeFolder) {
                return NewTerminalPlace(haven: haven.haven, project: home.id, group: nil)
            }
        }
        return nil
    }
}
