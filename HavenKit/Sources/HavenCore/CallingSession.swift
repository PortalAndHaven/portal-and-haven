import Foundation

// The session in which a program runs. The program knows it from its own variables.
package enum CallingSession: Equatable, Sendable {
    case session(SessionID)
    // A conversation of Claude Code in the background, by the id of its job. One shared program of
    // Claude Code starts each of these conversations. It has the variables of the session that first
    // needed it. So `HAVEN_SESSION` can be the id of a different session there. Haven knows which
    // session the conversation came from.
    case background(String)

    package init?(_ environment: [String: String]) {
        if let folder = environment[HavenVariable.jobOfClaudeCode], !folder.isEmpty {
            self = .background(URL(filePath: folder, directoryHint: .notDirectory).lastPathComponent)
            return
        }
        guard let id = environment[HavenVariable.session].flatMap({ SessionID($0) }) else {
            return nil
        }
        self = .session(id)
    }

    // Nil for a conversation in the background: without Haven, nothing tells its session.
    package var id: SessionID? {
        guard case .session(let id) = self else {
            return nil
        }
        return id
    }

    package var background: String? {
        guard case .background(let job) = self else {
            return nil
        }
        return job
    }
}
