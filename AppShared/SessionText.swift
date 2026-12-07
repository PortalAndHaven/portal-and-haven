import Foundation
import HavenLink

// How Portal and the Haven app show a session in a list.
extension SessionSummary {
    // The name in the list. A session without a name shows its program.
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

    // A crash, or a session that Haven lost. Both show the red cross.
    var stoppedUnexpectedly: Bool {
        endedWithError || wasLost
    }
}
