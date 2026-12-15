import Foundation
import HavenLink

// The search of Portal. It looks at the name of a session, the names that it had before and the
// names of its project and its group. A ticket number is a part of a name. A session with no name
// has the name of its program, as a list shows it.
public struct SessionSearch: Equatable, Sendable {
    public let text: String

    public init(_ text: String) {
        self.text = text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // An empty search finds each session.
    public var isEmpty: Bool {
        text.isEmpty
    }

    public func matches(_ session: SessionSummary, projectName: String, groupName: String? = nil) -> Bool {
        guard !isEmpty else {
            return true
        }
        let names = [session.name ?? session.programName, projectName] + [groupName].compactMap { $0 } + session.earlierNames
        return names.contains { $0.localizedStandardContains(text) }
    }
}

// The three blocks of the screen Overview. Each session of the sidebar is in one of them, in the
// order of the sidebar.
public struct OverviewBlocks: Equatable, Sendable {
    public var needsYou: [SessionSummary]
    public var working: [SessionSummary]
    public var others: [SessionSummary]

    public var count: Int {
        needsYou.count + working.count + others.count
    }
}

extension HavenSnapshot {
    // The sessions of a project that the search finds, in the order of the lists. With no search
    // text, the sessions that the sidebar shows. A search also finds an ended session that left
    // the sidebar and that Haven still keeps (decisions of 2026-12-05 and 2026-12-06).
    public func listedSessions(of project: UUID, matching search: SessionSearch) -> [SessionSummary] {
        guard !search.isEmpty else {
            return listedSessions(of: project)
        }
        let value = self.project(project)
        let found = sessions.filter { session in
            session.project == project && search.matches(session, projectName: value?.name ?? "", groupName: value?.group(session.group)?.name)
        }
        return inListOrder(found, of: project)
    }

    // Each session that the search finds, in the order of the sidebar.
    public func sessions(matching search: SessionSearch) -> [SessionSummary] {
        projects.flatMap { listedSessions(of: $0.id, matching: search) }
    }

    public var overviewBlocks: OverviewBlocks {
        let sessions = projects.flatMap { listedSessions(of: $0.id) }
        return OverviewBlocks(
            needsYou: sessions.filter(\.needsTheUser),
            working: sessions.filter { $0.state == .working },
            others: sessions.filter { !$0.needsTheUser && $0.state != .working }
        )
    }
}
