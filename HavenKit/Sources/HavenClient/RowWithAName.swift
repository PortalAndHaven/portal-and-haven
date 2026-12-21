import Foundation
import HavenCore
import HavenLink

// A row of the sidebar of Portal for the Mac that can show its name as a field.
public enum RowWithAName: Hashable, Sendable {
    case session(SessionID)
    case project(UUID)
    case group(UUID)
}

extension HavenSnapshot {
    // The group with this id, in each project.
    public func group(_ id: UUID) -> ProjectGroup? {
        projects.lazy.compactMap { $0.group(id) }.first
    }

    // True when the row can get a new name. An ended session keeps its name, as "Rename…" of its
    // menu is off. A project or a group that is gone has no row.
    public func canRename(_ row: RowWithAName) -> Bool {
        switch row {
        case .session(let id):
            session(id).map { !$0.isEnded } ?? false
        case .project(let id):
            project(id) != nil
        case .group(let id):
            group(id) != nil
        }
    }
}
