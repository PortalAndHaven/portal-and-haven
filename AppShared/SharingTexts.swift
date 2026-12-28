import Foundation
import HavenLink

// The texts that a person sees in Portal when somebody shares a session with them.
enum SharingTexts {
    static let compareTitle = "Compare this number"
    static let compareTheNumber = "The Mac that shares the session shows this number too. If it's the same, ask them to click Confirm."
    static let waitsForThem = "Waiting for them to confirm…"
    static let pairedTitle = "You can now see the session"
    static let connectionClosed = "The connection closed before the other Mac answered. Ask for a new code and try again."
    static let viewOnly = "View only"
    static let nothingSharedTitle = "Nothing is shared with you"

    static let nobodyConfirmed = "The other person didn't confirm you in time. Ask for a new code and try again."

    static func codeIsForSomebodyElse(haven: String, device: String) -> String {
        "This \(device) can already open every session on \(haven). The code is for the person you want to share with."
    }

    static func paired(with haven: String) -> String {
        "It's shared from \(haven). You can look at it, but you can't type in it."
    }

    // The same words as the row above the shared sessions in the lists.
    static func shared(by haven: String) -> String {
        Project.sharedSessions(by: haven).name
    }

    // Nil for more than one Haven.
    static func nothingShared(by haven: String?) -> String {
        [haven, "Nothing shared"].compactMap { $0 }.joined(separator: " · ")
    }

    static let toOpenYourOwnSessions = "To open your own sessions, add a Haven."

    // Nil for more than one Haven.
    static func whereASharedSessionShows(from haven: String?) -> String {
        "When \(haven ?? "somebody") shares a session with you again, it shows here."
    }
}

extension ShareTime {
    // The choice in the sheet of Portal.
    var title: String {
        switch self {
        case .oneHour: "1 hour"
        case .fourHours: "4 hours"
        case .untilStopped: "Until I stop it"
        }
    }

    // Next to the name of the session, in the window with the code.
    var line: String {
        switch self {
        case .oneHour: "For 1 hour"
        case .fourHours: "For 4 hours"
        case .untilStopped: "Until you stop it"
        }
    }

    // The end of a sentence that starts with "is shared".
    var afterIsShared: String {
        switch self {
        case .oneHour: "for 1 hour"
        case .fourHours: "for 4 hours"
        case .untilStopped: "until you stop it"
        }
    }
}

extension SessionShare {
    // For example "until 10:41".
    var end: String {
        guard let until else {
            return "until you stop it"
        }
        return "until \(until.formatted(date: .omitted, time: .shortened))"
    }
}
