import Foundation
import HavenClient
import HavenCore
import HavenLink
import SwiftUI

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

    // With sessions, this is "New group…" of the menu "Move to": the sessions go into the new
    // group. The group then takes the place of a session that is directly in that project, see
    // `placeOfANewGroup`. A Haven of before the one order puts the group after the groups.
    func addGroup(to project: UUID, name: String, taking sessions: [SessionSummary] = []) {
        groupRequest { [self] in
            let before = snapshot.placeOfANewGroup(for: sessions.map(\.id), in: project)
            guard let group = try await connection.addGroup(to: project, name: name, before: before) else {
                return
            }
            expand(project, group: group)
            try await moveEach(sessions, to: project, group: group)
        }
    }

    // True when the Haven keeps the order of its projects, and there is an order to change.
    var canOrderProjects: Bool {
        takesChanges && snapshot.ordersProjects && snapshot.projects.count > 1
    }

    // "Sort by name". It sorts the projects one time. A later drag still changes the order.
    func sortTheProjectsByName() {
        orderProjects(snapshot.projects.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }.map(\.id))
    }

    private func orderProjects(_ order: [UUID]) {
        guard canOrderProjects, order != snapshot.projects.map(\.id) else {
            return
        }
        run { [self] in
            try await connection.orderProjects(order)
        }
    }

    // The requests of a drop in the sidebar of Portal for the Mac.
    func perform(_ move: SidebarDrop.Move) {
        switch move {
        case .sessions(let ids, let project, let group, let before, let beforeGroup):
            self.move(ids.compactMap(snapshot.session), to: project, group: group, before: before, beforeGroup: beforeGroup)
        case .group(let id, let before):
            if let group = snapshot.group(id) {
                self.move(group, before: before)
            }
        case .project(let id, let before):
            orderProjects(snapshot.projects.map(\.id).moving(id, before: before))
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

    func move(_ session: SessionSummary, to project: UUID, group: UUID?) {
        move([session], to: project, group: group)
    }

    // Puts the sessions into a project of this Haven, directly or into a group of that project,
    // before the session `before` of that place or at its end. Directly in the project they can
    // also go before the group `beforeGroup`. A Haven of before the one order ignores that group.
    func move(_ sessions: [SessionSummary], to project: UUID, group: UUID?, before: SessionID? = nil, beforeGroup: UUID? = nil) {
        guard !sessions.isEmpty else {
            return
        }
        groupRequest { [self] in
            try await moveEach(sessions, to: project, group: group, before: before, beforeGroup: beforeGroup)
        }
    }

    // One request after the other: each session goes before the same row or to the end, so the
    // sessions keep their order. After a request that failed, the rest stays where it is and the
    // user gets one message. A session that ended and left in the meantime has no place anymore.
    private func moveEach(_ sessions: [SessionSummary], to project: UUID, group: UUID?, before: SessionID? = nil, beforeGroup: UUID? = nil) async throws {
        for session in sessions where snapshot.session(session.id) != nil {
            try await connection.moveSession(session.id, to: project, group: group, before: before, beforeGroup: beforeGroup)
            expand(project, group: group)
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

    // The requests go in the order of the user. A second move of the same sessions must not pass the
    // first one, which can still run on a slow connection.
    private func groupRequest(_ work: @escaping () async throws -> Void) {
        let earlier = lastGroupRequest
        lastGroupRequest = run { [self] in
            await earlier?.value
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

    // The hint of the sheet "New group". From "New group…" of the menu "Move to", the group is
    // not empty: it gets those sessions.
    static func newGroupHint(taking sessions: [SessionSummary]) -> String {
        guard let session = sessions.first else {
            return "A new group is empty. Start a session in it or move a session to it."
        }
        return sessions.count == 1 ? "\(session.displayName) moves to the new group." : "\(sessions.count) sessions move to the new group."
    }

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

// One row of the menu "Move to".
struct MoveRow: Equatable, Identifiable {
    enum Kind {
        case homeFolder
        case project
        case group
    }

    let id: MovePlace
    let name: String
    let kind: Kind

    func label(size: CGFloat) -> some View {
        Label {
            Text(name)
        } icon: {
            switch kind {
            case .homeFolder: Image.icon(.house, size: size, color: Palette.accent)
            case .project: Image.icon(.folder, size: size, color: Palette.accent)
            case .group: Image.icon(.layers, size: size, color: Palette.secondaryLabel)
            }
        }
    }
}

extension PortalModel {
    // Each project with its groups below it, in the order of the lists.
    var moveRows: [MoveRow] {
        snapshot.projects.flatMap { project in
            [MoveRow(id: MovePlace(project: project.id, group: nil), name: project.name, kind: project.isHomeFolder ? .homeFolder : .project)]
                + snapshot.groups(of: project.id).map { group in
                    MoveRow(id: MovePlace(project: project.id, group: group.id), name: group.name, kind: .group)
                }
        }
    }
}
