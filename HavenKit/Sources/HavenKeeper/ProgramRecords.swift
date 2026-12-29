import HavenLink
import HavenScreen
import HavenWire

// The records of a program that tells its terminal what it does (OSC 7501). The rules for the
// records are in https://www.superlogical.com/rex/docs/build/program-status.
struct ProgramRecords: Equatable {
    static let mostRecords = 256

    // In the order of their last change. A record that stays blocked keeps its place, so the first
    // blocked one waits the longest.
    private var records: [ProgramStatus] = []
    // A program that only starts has done nothing yet, so "idle" is not the end of work then.
    private var hasWorked = false

    var count: Int {
        records.count
    }

    var isEmpty: Bool {
        records.isEmpty
    }

    // What the program does: the oldest question first, then the main record, then the parts.
    var activity: SessionActivity? {
        if question != nil {
            return .needsInput
        }
        switch leading?.state {
        case .working: return .working
        case .error: return .needsInput
        case .done: return .done
        case .idle: return hasWorked ? .done : nil
        case .blocked, .clear, nil: return nil
        }
    }

    var text: String? {
        if let question {
            return question.message.isEmpty ? Self.text(for: question.state) : question.message
        }
        guard let leading, leading.state == .error else {
            return nil
        }
        return Self.textOfAnError(leading)
    }

    var waitsForAnAnswer: Bool {
        question != nil
    }

    static func textOfAnError(_ status: ProgramStatus) -> String {
        SessionReport.cardText(status.message) ?? "Stopped because of an error."
    }

    mutating func take(_ status: ProgramStatus) {
        if status.state == .clear {
            records.removeAll { status.id.isEmpty || $0.id == status.id || $0.id.hasPrefix("\(status.id)/") }
            if records.isEmpty, status.id.isEmpty {
                hasWorked = false
            }
            return
        }

        if [.working, .done, .error].contains(status.state) {
            hasWorked = true
        }
        // A program can send many statuses at one moment, and each one makes the text of the oldest
        // question again. So a message becomes a text for a card one time, when it arrives.
        var status = status
        status.message = SessionReport.cardText(status.message) ?? ""
        // `SessionTitle` keeps the one title that counts. A title has no limit in length here.
        status.title = ""
        if let index = records.firstIndex(where: { $0.id == status.id }) {
            if Self.isBlocked(records[index]), Self.isBlocked(status) {
                records[index] = status
                return
            }
            records.remove(at: index)
        }
        if records.count >= Self.mostRecords {
            records.remove(at: records.firstIndex { !Self.isBlocked($0) } ?? 0)
        }
        records.append(status)
    }

    // A new prompt of a shell means that the program does not run anymore. The user can still look
    // at its result.
    mutating func theProgramIsGone() {
        records.removeAll { $0.state != .done && $0.state != .error }
    }

    mutating func theUserCancelledTheQuestions() {
        for index in records.indices where Self.isBlocked(records[index]) {
            records[index].state = .idle
        }
    }

    mutating func theUserSawTheErrors() {
        for index in records.indices where records[index].state == .error {
            records[index].state = .done
        }
    }

    private var question: ProgramStatus? {
        records.first(where: Self.isBlocked)
    }

    // The main record tells what the whole program does. Without one, a part that works tells it,
    // and then a part with an error.
    private var leading: ProgramStatus? {
        records.first { $0.id.isEmpty }
            ?? records.first { $0.state == .working }
            ?? records.first { $0.state == .error }
            ?? records.first { $0.state == .done }
            ?? records.first
    }

    private static func isBlocked(_ status: ProgramStatus) -> Bool {
        guard case .blocked = status.state else {
            return false
        }
        return true
    }

    private static func text(for state: ProgramStatus.State) -> String? {
        switch state {
        case .blocked(.permission): "Needs your permission."
        case .blocked(.question): "Asks a question."
        case .blocked(.login): "Asks you to log in."
        default: nil
        }
    }
}
