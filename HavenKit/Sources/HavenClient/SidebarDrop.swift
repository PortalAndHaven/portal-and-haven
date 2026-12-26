import Foundation
import HavenCore
import HavenLink

// Where a drop in the sidebar of Portal for the Mac puts the dragged row, and the mark that shows
// that place. A session goes into a project, into a group or to a position, as in the drawings
// "Session · Mac · Drag to project", "· Drag to group" and "· Drag to position". More selected
// sessions go to the same places together, as in the drawing "Session · Mac · More sessions
// selected · Drag". A group goes to a position of the top level of its own project, as in the
// drawing "Group · Mac · Drag to position". A project goes to a position between the projects of
// its Haven, as in the drawing "Project · Mac · Drag to position". The rule is here, and not in a
// view, so a test covers it.
public struct SidebarDrop: Equatable, Sendable {
    // A row of the sidebar that takes a drop.
    public enum Row: Hashable, Sendable {
        case project(UUID)
        case group(UUID)
        case session(SessionID)
    }

    // What the user drags: one session or more selected sessions in the order of the sidebar, a
    // group or a project.
    public enum Dragged: Equatable, Sendable {
        case sessions([SessionID])
        case group(UUID)
        case project(UUID)
    }

    public enum Edge: Sendable {
        case above
        case below
    }

    public enum Mark: Equatable, Sendable {
        // A frame around the row of a project or of a group: the session goes into it.
        case frame(Row)
        // A line at an edge of a row: the dragged row goes to that position. A line of the top
        // level starts more to the left than a line between the sessions of a group.
        case line(Row, Edge, isAtTheTopLevel: Bool)
        // A line between two projects. It starts more to the left than a line of the top level.
        case lineOfAProject(Row, Edge)
    }

    // The requests that the drop sends to Haven: one for each session, one for a group or one for a
    // project. Each session goes before the same row, so the sessions keep their order.
    public enum Move: Equatable, Sendable {
        case sessions([SessionID], project: UUID, group: UUID?, before: SessionID?, beforeGroup: UUID?)
        case group(UUID, before: ProjectItem?)
        case project(UUID, before: UUID?)
    }

    public let mark: Mark
    public let move: Move

    public init(mark: Mark, move: Move) {
        self.mark = mark
        self.move = move
    }
}

extension HavenSnapshot {
    // The drop of `dragged` on a row of `project`, with the pointer at `height` of that row: 0 is
    // its top edge and 1 is its bottom edge. `rows` are the rows that the sidebar shows below the
    // row of the project. Nil when the row takes no drop of this item.
    public func drop(of dragged: SidebarDrop.Dragged, on row: SidebarDrop.Row, at height: Double, of project: UUID, rows: [ListedRow]) -> SidebarDrop? {
        switch dragged {
        case .sessions(let sessions):
            dropOfSessions(sessions, on: row, at: height, of: project, rows: rows)
        case .group(let group):
            dropOfAGroup(group, on: row, at: height, of: project, rows: rows)
        case .project(let dragged):
            dropOfAProject(dragged, on: row, at: height, of: project, rows: rows)
        }
    }

    // The rows of the projects of this Haven as the sidebar shows them, from top to bottom. With
    // more Havens, they are the rows below the row of the Haven.
    public func sidebarRows(collapsed: Set<UUID> = []) -> [SidebarDrop.Row] {
        projects.flatMap { project in
            [.project(project.id)] + rows(of: project.id, collapsed: collapsed).map(Self.dropRow)
        }
    }

    // A project goes between two projects of its Haven, or to an end of the list. The row of a
    // project and the rows below it are one block. The top half of the block puts the dragged
    // project above it, and the bottom half below it.
    private func dropOfAProject(_ dragged: UUID, on row: SidebarDrop.Row, at height: Double, of project: UUID, rows: [ListedRow]) -> SidebarDrop? {
        guard ordersProjects, dragged != project, self.project(dragged) != nil else {
            return nil
        }
        let block = [.project(project)] + rows.map(Self.dropRow)
        guard let index = block.firstIndex(of: row) else {
            return nil
        }
        if (Double(index) + height) / Double(block.count) < 0.5 {
            return SidebarDrop(mark: .lineOfAProject(.project(project), .above), move: .project(dragged, before: project))
        }
        let next = projects.map(\.id).drop { $0 != project }.dropFirst().first { $0 != dragged }
        return SidebarDrop(mark: .lineOfAProject(block[block.count - 1], .below), move: .project(dragged, before: next))
    }

    // A session keeps the three rules of before the one order: the row of a project takes it into
    // the project, the row of a group takes it into the group, and the row of a session takes it
    // above that session. With the one order, the two edges of a group put it directly in the
    // project. The top third of the row of a group puts it above the group. The bottom half of
    // the last session row of a group puts it below the group. A group that shows no session row
    // has that edge in the bottom third of its own row.
    //
    // More sessions have the same rules. A dragged session leaves its place, so it is no row to
    // go before: the next row that stays takes its work. A session that left the list during the
    // drag does not count.
    private func dropOfSessions(_ sessions: [SessionID], on row: SidebarDrop.Row, at height: Double, of project: UUID, rows: [ListedRow]) -> SidebarDrop? {
        let dragged = sessions.filter { session($0) != nil }
        guard knowsGroups, !dragged.isEmpty else {
            return nil
        }
        func move(group: UUID? = nil, before: SessionID? = nil, beforeGroup: UUID? = nil) -> SidebarDrop.Move {
            .sessions(dragged, project: project, group: group, before: before, beforeGroup: beforeGroup)
        }
        func move(beforeTheItem item: ProjectItem?) -> SidebarDrop.Move {
            switch item {
            case .session(let next): move(before: next)
            case .group(let next): move(beforeGroup: next)
            case nil: move()
            }
        }
        func below(_ group: UUID) -> SidebarDrop.Move {
            move(beforeTheItem: itemOfTheTopLevel(after: .group(group), of: project, without: dragged.map(ProjectItem.session)))
        }
        func above(_ target: SessionID, in group: UUID?) -> SidebarDrop.Move {
            guard dragged.contains(target) else {
                return move(group: group, before: target)
            }
            guard let group else {
                return move(beforeTheItem: itemOfTheTopLevel(after: .session(target), of: project, without: dragged.map(ProjectItem.session)))
            }
            let next = listedSessions(of: project, group: group).map(\.id).drop { $0 != target }.first { !dragged.contains($0) }
            return move(group: group, before: next)
        }
        switch row {
        case .project(let id):
            guard id == project else {
                return nil
            }
            return SidebarDrop(mark: .frame(row), move: move())
        case .group(let group):
            guard let index = rows.firstIndex(where: { $0.id == .group(group) }) else {
                return nil
            }
            if keepsOneOrder, height < 1.0 / 3 {
                return SidebarDrop(mark: .line(row, .above, isAtTheTopLevel: true), move: move(beforeGroup: group))
            }
            if keepsOneOrder, height > 2.0 / 3, rowCount(ofTheItemAt: index, in: rows) == 1 {
                return SidebarDrop(mark: .line(row, .below, isAtTheTopLevel: true), move: below(group))
            }
            return SidebarDrop(mark: .frame(row), move: move(group: group))
        case .session(let target):
            guard let index = rows.firstIndex(where: { $0.id == .session(target) }), case .session(_, let group) = rows[index] else {
                return nil
            }
            if keepsOneOrder, let group, height > 0.5, isLastRowOfItsItem(index, in: rows) {
                return SidebarDrop(mark: .line(row, .below, isAtTheTopLevel: true), move: below(group))
            }
            return SidebarDrop(mark: .line(row, .above, isAtTheTopLevel: group == nil), move: above(target, in: group))
        }
    }

    // A group goes between two items of the top level of its own project, or to an end of that
    // project. An item is a session with no group, or a group with the rows of its sessions. The
    // top half of an item puts the group above it, and the bottom half below it.
    private func dropOfAGroup(_ dragged: UUID, on row: SidebarDrop.Row, at height: Double, of project: UUID, rows: [ListedRow]) -> SidebarDrop? {
        guard keepsOneOrder, self.project(project)?.group(dragged) != nil else {
            return nil
        }
        let id: ProjectItem
        switch row {
        case .project: return nil
        case .group(let group): id = .group(group)
        case .session(let session): id = .session(session)
        }
        guard let index = rows.firstIndex(where: { $0.id == id }) else {
            return nil
        }
        let item = rows[index].topLevelItem
        guard item != .group(dragged), let first = rows.firstIndex(where: { $0.topLevelItem == item }) else {
            return nil
        }
        let count = rowCount(ofTheItemAt: first, in: rows)
        if (Double(index - first) + height) / Double(count) < 0.5 {
            return SidebarDrop(mark: .line(Self.dropRow(of: rows[first]), .above, isAtTheTopLevel: true), move: .group(dragged, before: item))
        }
        let next = itemOfTheTopLevel(after: item, of: project, without: [.group(dragged)])
        return SidebarDrop(mark: .line(Self.dropRow(of: rows[first + count - 1]), .below, isAtTheTopLevel: true), move: .group(dragged, before: next))
    }

    // The item of the top level that comes after `item` in the one order. A dragged item does not
    // count, because it leaves its place. Nil at the end of the project.
    private func itemOfTheTopLevel(after item: ProjectItem, of project: UUID, without dragged: [ProjectItem]) -> ProjectItem? {
        topLevel(of: project).map(\.id).drop { $0 != item }.dropFirst().first { !dragged.contains($0) }
    }

    // The rows of one item of the top level, from its first row at `index`: 1 for a session with
    // no group, and for a group its row and the rows of its sessions.
    private func rowCount(ofTheItemAt index: Int, in rows: [ListedRow]) -> Int {
        rows[index...].prefix { $0.topLevelItem == rows[index].topLevelItem }.count
    }

    private func isLastRowOfItsItem(_ index: Int, in rows: [ListedRow]) -> Bool {
        index + 1 == rows.count || rows[index + 1].topLevelItem != rows[index].topLevelItem
    }

    private static func dropRow(of row: ListedRow) -> SidebarDrop.Row {
        switch row {
        case .group(let group): .group(group.id)
        case .session(let session, _): .session(session.id)
        }
    }

    // The place of the group that "New group…" of the menu "Move to" makes for sessions. The group
    // takes the place of the first of them that is directly in the project of the new group. Nil
    // gives the place of each other new group.
    public func placeOfANewGroup(for sessions: [SessionID], in project: UUID) -> ProjectItem? {
        topLevel(of: project).map(\.id).first { $0.session.map(sessions.contains) ?? false }
    }
}
