import Foundation
import HavenLink

// How Portal and the Haven app show a session in a list.
extension SessionSummary {
    var displayName: String {
        name ?? programName
    }

    var programName: String {
        switch program {
        case .terminal: "Terminal"
        case .claudeCode: "Claude Code"
        case .other: command.first.map { URL(filePath: $0).lastPathComponent } ?? "Terminal"
        }
    }

    // A session has only the id of its tool. Haven has one adapter, so one id has a name here.
    var kindName: String {
        tool == "claude-code" ? "Claude Code" : programName
    }

    // A session that runs with no report has no state of its own. So it shows what runs in it.
    var stateLabel: String {
        switch state {
        case .working: "Working"
        case .needsInput: "Input required"
        case .done: "Done"
        case .terminal: kindName
        case .ended: "Ended"
        case .endedWithError: "Ended with an error"
        case .lost: "Lost"
        }
    }

    // A crash, or a session that Haven lost. Both show the red cross.
    var stoppedUnexpectedly: Bool {
        endedWithError || wasLost
    }
}

enum SessionCount {
    static func text(_ sessions: Int) -> String {
        switch sessions {
        case 0: "No sessions"
        case 1: "1 session"
        default: "\(sessions) sessions"
        }
    }

    static func line(sessions: Int, needingTheUser: Int) -> String {
        switch needingTheUser {
        case 0: text(sessions)
        case 1: "\(text(sessions)) · 1 needs you"
        default: "\(text(sessions)) · \(needingTheUser) need you"
        }
    }
}
