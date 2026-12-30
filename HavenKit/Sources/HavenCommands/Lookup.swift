import Foundation
import HavenClient
import HavenCore
import HavenLink

// Finds a session, a project or a different item by what the user or an agent calls it: its id or
// its name.
enum Lookup {
    // An id wins over a name, and a name with the same capitals wins over one with different
    // capitals. `list` is the command that shows the items.
    //
    // A program can choose the name of its session. So for a session, two names that differ only in their
    // capitals are the same name, and the caller must give an id.
    static func one<Item>(_ reference: String, of items: [Item], kind: String, list: String, capitalsCount: Bool = true, id: (Item) -> String, name: (Item) -> String?) throws -> Item {
        let wanted = reference.trimmingCharacters(in: .whitespacesAndNewlines)
        if let byID = items.first(where: { id($0).lowercased() == wanted.lowercased() }) {
            return byID
        }
        let sameName = capitalsCount ? items.filter { name($0) == wanted } : []
        let found = sameName.isEmpty ? items.filter { name($0)?.lowercased() == wanted.lowercased() } : sameName
        guard let first = found.first else {
            throw CommandFailure("There is no \(kind) with the id or the name \(wanted). Run `\(list)` to see them.")
        }
        guard found.count == 1 else {
            throw CommandFailure("More than one \(kind) has the name \(wanted). Use an id: \(found.map(id).joined(separator: ", ")).")
        }
        return first
    }

    // A session that runs, or an ended session that the lists still show.
    static func session(_ reference: String, in snapshot: HavenSnapshot) throws -> SessionSummary {
        let listed = snapshot.sessions.filter(\.isInSidebar)
        func find(_ sessions: [SessionSummary], name: (SessionSummary) -> String?) throws -> SessionSummary {
            try one(reference, of: sessions, kind: "session", list: "haven list", capitalsCount: false, id: \.id.rawValue, name: name)
        }
        // First the id in all sessions: a program can give its session the id of an ended one as its name.
        if let session = try? find(listed, name: { _ in nil }) {
            return session
        }
        // A name can also be the name of an ended session. The user means the one that runs.
        if let session = try? find(listed.filter { !$0.isEnded }, name: \.shownName) {
            return session
        }
        return try find(listed, name: \.shownName)
    }

    static func project(_ reference: String, in snapshot: HavenSnapshot) throws -> Project {
        try one(reference, of: snapshot.projects, kind: "project", list: "haven projects", id: \.id.uuidString, name: \.name)
    }

    static func group(_ reference: String, in project: Project) throws -> ProjectGroup {
        try one(reference, of: project.groups ?? [], kind: "group of \(project.name)", list: "haven projects", id: \.id.uuidString, name: \.name)
    }

    // Without a project, the group of any project. Two projects can have a group with one name.
    static func group(_ reference: String, project: String?, in snapshot: HavenSnapshot) throws -> (project: Project, group: ProjectGroup) {
        if let project {
            let project = try self.project(project, in: snapshot)
            return (project, try group(reference, in: project))
        }
        let all = snapshot.projects.flatMap { project in (project.groups ?? []).map { (project: project, group: $0) } }
        return try one(reference, of: all, kind: "group", list: "haven projects", id: \.group.id.uuidString, name: \.group.name)
    }

    static func template(_ reference: String, in snapshot: HavenSnapshot) throws -> Template {
        try one(reference, of: snapshot.templates?.sorted ?? [], kind: "template", list: "haven templates", id: \.id.uuidString, name: \.name)
    }

    static let terminal = "terminal"
    static let claudeCode = "claude"

    // What a session or a template starts: a terminal, Claude Code, or a tool that the user turned on
    // in the Haven app. `antigravity` also finds the id antigravity-cli.
    static func program(_ reference: String, in snapshot: HavenSnapshot) throws -> (SessionProgram, tool: String?) {
        let wanted = reference.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch wanted {
        case terminal: return (.terminal, nil)
        case claudeCode, "claude-code", "claude code": return (.claudeCode, nil)
        default: break
        }
        let tools = snapshot.templates?.tools ?? []
        let found = tools.first { $0.id.lowercased() == wanted || $0.name.lowercased() == wanted } ?? tools.first { $0.id.lowercased().hasPrefix("\(wanted)-") }
        guard let found, !wanted.isEmpty else {
            let known = ([terminal, claudeCode] + tools.map(\.id)).joined(separator: ", ")
            throw CommandFailure("This Haven can't start \(reference). It can start: \(known). The user can turn on a different AI tool in Haven's settings, under AI tools.")
        }
        return (.other, found.id)
    }

    static func device(_ reference: String, in snapshot: HavenSnapshot) throws -> Device {
        try one(reference, of: snapshot.devices, kind: "device", list: "haven device", id: \.id.uuidString, name: \.name)
    }
}

extension SessionSummary {
    // The name that a list of Portal shows.
    var shownName: String {
        name ?? programName
    }
}
