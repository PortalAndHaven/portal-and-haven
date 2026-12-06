import Foundation
import HavenCore
import HavenLink
import HavenWire

// What a client knows of one Haven: the projects, the sessions and the setting "Show ended sessions
// for". It follows the messages of the daemon. Portal shows it, so it is public.
public struct HavenSnapshot: Equatable, Sendable {
    public private(set) var projects: [Project] = []
    public private(set) var sessions: [SessionSummary] = []
    public private(set) var showEndedSessionsFor = EndedSessionTime.oneDay
    // False until the first `state` arrives.
    public private(set) var isLoaded = false

    public init() {}

    // True when the message changed the snapshot.
    @discardableResult
    public mutating func apply(_ message: LinkMessage) -> Bool {
        switch message {
        case .state(let state):
            projects = state.projects
            sessions = state.sessions
            showEndedSessionsFor = state.showEndedSessionsFor
            isLoaded = true
        case .projectChanged(let project):
            if let index = projects.firstIndex(where: { $0.id == project.id }) {
                projects[index] = project
            } else {
                projects.append(project)
            }
        case .sessionChanged(let session):
            if let index = sessions.firstIndex(where: { $0.id == session.id }) {
                sessions[index] = session
            } else {
                sessions.append(session)
            }
        case .removed(let removal):
            projects.removeAll { removal.projects.contains($0.id) }
            sessions.removeAll { removal.sessions.contains($0.id) || removal.projects.contains($0.project) }
        default:
            return false
        }
        return true
    }

    public func session(_ id: SessionID) -> SessionSummary? {
        sessions.first { $0.id == id }
    }

    public func project(_ id: UUID) -> Project? {
        projects.first { $0.id == id }
    }

    // The sessions that the list shows for a project, in the order of their start. An ended session
    // stays in the list for the time of the setting.
    public func listedSessions(of project: UUID, now: Date = .now) -> [SessionSummary] {
        sessions
            .filter { $0.project == project && isListed($0, now: now) }
            .sorted { $0.startedAt < $1.startedAt }
    }

    public func isListed(_ session: SessionSummary, now: Date = .now) -> Bool {
        guard let endedAt = session.endedAt, let time = showEndedSessionsFor.seconds else {
            return true
        }
        return now.timeIntervalSince(endedAt) < time
    }
}
