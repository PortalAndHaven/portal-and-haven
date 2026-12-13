#if DEBUG
import Foundation
import HavenClient
import HavenCore
import HavenLink
import HavenWire

// The projects and the sessions of the designs, for a check of the look without a Haven. The
// launch argument --sample-sessions shows them. Portal then takes nothing from its Haven. The
// designs have a group "PR Reviews". Its two sessions are in the project of the group here.
//
// --sample-sessions designs   the sessions as the designs show them: two of them need the user.
// --sample-sessions calm      the same sessions, and no session needs the user.
enum SampleSessions {
    private static let kind: String? = {
        let arguments = CommandLine.arguments
        guard let index = arguments.firstIndex(of: "--sample-sessions"), index + 1 < arguments.count else {
            return nil
        }
        return arguments[index + 1]
    }()

    static let isOn = kind != nil
    static let haven = HavenInfo(id: UUID(), name: "MacBook Pro")

    private struct Sample {
        let id: String
        let name: String
        var activity: SessionActivity?
        var text: String?
        var program = SessionProgram.claudeCode
        var exitCode: Int32?
    }

    private static let projects: [(name: String, sessions: [Sample])] = [
        ("Acme Booking API", [
            Sample(id: "aaaaaaa2", name: "PR 228 refund flow", activity: .working),
            Sample(id: "aaaaaaa3", name: "PR 231 retry logic", activity: .done),
            Sample(id: "aaaaaaa4", name: "TT-412 payment retry", activity: .needsInput, text: "Asks permission to run the database migration."),
            Sample(id: "aaaaaaa5", name: "TT-398 refund emails", activity: .working),
        ]),
        ("Acme Admin Portal", [
            Sample(id: "bbbbbbb2", name: "TT-405 export filters", activity: .working),
        ]),
        ("Northwind Webshop", [
            Sample(id: "ccccccc2", name: "NW-88 checkout tax", activity: .needsInput, text: "Asks which tax rate applies to Belgium."),
            Sample(id: "ccccccc3", name: "NW-91 product search", activity: .done),
            Sample(id: "ccccccc4", name: "Shell", program: .terminal),
        ]),
        ("Bluefin Gateway", [
            Sample(id: "ddddddd2", name: "BL-17 rate limits", exitCode: 1),
        ]),
    ]

    static func snapshot() -> HavenSnapshot {
        let start = Date.now.addingTimeInterval(-3600)
        var listedProjects: [Project] = []
        var sessions: [SessionSummary] = []
        for (name, samples) in projects {
            let project = Project(id: UUID(), name: name, folder: "/Users/someone/\(name)")
            listedProjects.append(project)
            for sample in samples {
                guard let id = SessionID(sample.id) else {
                    continue
                }
                sessions.append(SessionSummary(
                    id: id,
                    project: project.id,
                    program: sample.program,
                    command: [],
                    folder: project.folder,
                    name: sample.name,
                    earlierNames: [],
                    programCanChangeTheName: false,
                    startedAt: start.addingTimeInterval(Double(sessions.count)),
                    endedAt: sample.exitCode == nil ? nil : .now,
                    exitCode: sample.exitCode,
                    endedOnRequest: false,
                    windows: sample.exitCode == nil ? 0 : nil,
                    tool: sample.program == .claudeCode ? "claude-code" : nil,
                    activity: kind == "calm" && sample.activity == .needsInput ? .working : sample.activity,
                    activityText: kind == "calm" ? nil : sample.text
                ))
            }
        }
        var snapshot = HavenSnapshot()
        snapshot.apply(.welcome(LinkWelcome(haven: haven)))
        snapshot.apply(.state(LinkState(projects: listedProjects, sessions: sessions)))
        return snapshot
    }
}
#endif
