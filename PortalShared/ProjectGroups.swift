import Foundation
import HavenClient
import HavenCore
import HavenLink

// A Haven of before the groups closes the connection at a request about a group. So Portal hides
// each item about a group for such a Haven, and this is the reason of a request that comes anyway.
//
// A Haven of before the one order does the same at a request to move a group.
enum GroupProblem: LocalizedError {
    case havenIsTooOld
    case havenCannotMoveGroups

    var errorDescription: String? {
        switch self {
        case .havenIsTooOld: "This Haven can't keep groups yet. To use groups, update Haven on your Mac."
        case .havenCannotMoveGroups: "This Haven can't move groups yet. To move a group, update Haven on your Mac."
        }
    }
}

// The groups of the projects of one Haven: "New group", "Rename", "Remove", "Move to" and a drag.
extension PortalModel {
    var knowsGroups: Bool {
        snapshot.knowsGroups
    }

    // True when the Haven keeps one order for the groups and the sessions of a project. Only such
    // a Haven can move a group, and can put a session or a new group before a group.
    var keepsOneOrder: Bool {
        snapshot.keepsOneOrder
    }

    // With `before`, the new group goes before that group or that session with no group. A Haven
    // of before the one order puts it after the groups.
    func addGroup(to project: UUID, name: String, before: ProjectItem? = nil) {
        groupRequest { [self] in
            if let group = try await connection.addGroup(to: project, name: name, before: before) {
                collapsedProjects.remove(project)
                collapsedProjects.remove(group)
            }
        }
    }

    // Puts the group before a group or a session with no group of its project, or at the end of
    // the project. Its sessions go with it.
    func move(_ group: ProjectGroup, before: ProjectItem?) {
        guard before != .group(group.id) else {
            return
        }
        run { [self] in
            guard keepsOneOrder else {
                throw isConnected ? GroupProblem.havenCannotMoveGroups : HavenRequestError.offline
            }
            try await connection.moveGroup(group.id, before: before)
        }
    }

    func rename(_ group: ProjectGroup, to name: String) {
        groupRequest { [self] in
            try await connection.renameGroup(group.id, to: name)
        }
    }

    // The sessions that the lists show in the group.
    func sessions(of group: ProjectGroup, in project: Project) -> [SessionSummary] {
        snapshot.listedSessions(of: project.id, group: group.id)
    }

    // The first question asks to keep the sessions or to end them. A group with no session goes at
    // once: it only sorts sessions, so nothing is lost. When the user ends the sessions and some
    // are active, the second question takes the place of the first.
    func askToRemove(_ group: ProjectGroup, of project: Project) {
        guard !sessions(of: group, in: project).isEmpty else {
            sheet = nil
            remove(group, endsSessions: false)
            return
        }
        sheet = .removeGroup(project, group)
    }

    func confirmRemoval(of group: ProjectGroup, in project: Project, endsSessions: Bool) {
        let active = sessions(of: group, in: project).filter(\.isActive)
        guard endsSessions, !active.isEmpty else {
            sheet = nil
            remove(group, endsSessions: endsSessions)
            return
        }
        sheet = .endActiveGroupSessions(group, active)
    }

    func remove(_ group: ProjectGroup, endsSessions: Bool) {
        groupRequest { [self] in
            try await connection.removeGroup(group.id, endsSessions: endsSessions)
        }
    }

    // Puts the session into a project of this Haven, directly or into a group of that project,
    // before the session `before` of that place or at its end. Directly in the project it can
    // also go before the group `beforeGroup`. A Haven of before the one order ignores that group.
    func move(_ session: SessionSummary, to project: UUID, group: UUID?, before: SessionID? = nil, beforeGroup: UUID? = nil) {
        guard session.id != before else {
            return
        }
        groupRequest { [self] in
            try await connection.moveSession(session.id, to: project, group: group, before: before, beforeGroup: beforeGroup)
            collapsedProjects.remove(project)
            if let group {
                collapsedProjects.remove(group)
            }
        }
    }

    // A session in a group is in the group, also when the lists show its project.
    func isIn(_ session: SessionSummary, project: UUID, group: UUID?) -> Bool {
        session.project == project && snapshot.group(of: session)?.id == group
    }

    // "Haven › project › group" for a list or a title. The Haven is only in the path when Portal
    // has more than one Haven.
    func path(of session: SessionSummary) -> String {
        [projectName(of: session), snapshot.group(of: session)?.name].compactMap { $0 }.joined(separator: " › ")
    }

    private func groupRequest(_ work: @escaping () async throws -> Void) {
        run { [self] in
            guard knowsGroups else {
                throw isConnected ? GroupProblem.havenIsTooOld : HavenRequestError.offline
            }
            try await work()
        }
    }
}

// A place of "Move to": a project, or a group of that project.
struct MovePlace: Hashable {
    let project: UUID
    let group: UUID?

    init(project: UUID, group: UUID?) {
        self.project = project
        self.group = group
    }

    // Where the session is now.
    init(_ session: SessionSummary, in portal: PortalModel) {
        self.init(project: session.project, group: portal.snapshot.group(of: session)?.id)
    }
}

// The texts of the questions about a group.
enum GroupQuestion {
    static func removeTitle(for group: ProjectGroup) -> String {
        "Remove \(group.name)?"
    }

    static func count(_ count: Int) -> String {
        count == 1 ? "This group has 1 session." : "This group has \(count) sessions."
    }

    static func keepChoice(in project: Project) -> String {
        "Keep the sessions in the project \(project.name)"
    }

    static let endChoice = "End the sessions"

    // The row of a group on the iPhone: "2 sessions · 1 working".
    static func summary(of sessions: [SessionSummary]) -> String {
        let count = sessions.count == 1 ? "1 session" : "\(sessions.count) sessions"
        let working = sessions.filter { $0.state == .working }.count
        guard !sessions.isEmpty else {
            return "No sessions"
        }
        return working > 0 ? "\(count) · \(working) working" : count
    }
}
