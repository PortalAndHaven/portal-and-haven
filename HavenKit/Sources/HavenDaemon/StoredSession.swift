import Foundation
import HavenCore
import HavenWire

extension Date {
    // The files hold a time to the second. So a time is the same after a write and a read.
    var toTheSecond: Date {
        Date(timeIntervalSince1970: timeIntervalSince1970.rounded(.down))
    }
}

enum SessionProgram: String, Codable, Sendable {
    case terminal
    case claudeCode = "claude_code"
    // A program that the user gave to the haven tool.
    case other
}

// What the daemon keeps of one session. The size, the number of windows and the memory use are
// not here, because the keeper and macOS give them while the session runs.
struct StoredSession: Codable, Equatable, Sendable {
    static let mostEarlierNames = 20

    var id: SessionID
    var project: UUID
    var program: SessionProgram
    var command: [String]
    var folder: String
    var startedAt: Date
    var endedAt: Date?
    var exit: ProgramExit?

    // The title that the program set for its terminal.
    private(set) var title: String?
    // The name that the user typed.
    private(set) var nameOfTheUser: String?
    // The switch "Allow the session to change its name".
    private(set) var programCanChangeTheName = true
    // A search finds the session by each name that it had.
    private(set) var earlierNames: [String] = []

    init(id: SessionID, project: UUID, program: SessionProgram, command: [String], folder: String, startedAt: Date) {
        self.id = id
        self.project = project
        self.program = program
        self.command = command
        self.folder = folder
        self.startedAt = startedAt.toTheSecond
    }

    var name: String? {
        programCanChangeTheName
            ? title ?? nameOfTheUser
            : nameOfTheUser ?? title
    }

    var isEnded: Bool {
        endedAt != nil
    }

    mutating func setTitle(_ newTitle: String?) {
        let oldName = name
        title = newTitle.flatMap { $0.isEmpty ? nil : $0 }
        keep(oldName)
    }

    // A name from the user wins over the title of the program, until the user turns the switch on again.
    mutating func rename(to newName: String) {
        let oldName = name
        nameOfTheUser = newName
        programCanChangeTheName = false
        keep(oldName)
    }

    mutating func letTheProgramChangeTheName(_ allowed: Bool) {
        let oldName = name
        programCanChangeTheName = allowed
        keep(oldName)
    }

    func hasName(with text: String) -> Bool {
        ([name].compactMap { $0 } + earlierNames).contains { $0.localizedCaseInsensitiveContains(text) }
    }

    private mutating func keep(_ oldName: String?) {
        let newName = name
        earlierNames.removeAll { $0 == newName }

        guard let oldName, oldName != newName else {
            return
        }
        earlierNames.removeAll { $0 == oldName }
        earlierNames.append(oldName)
        earlierNames = Array(earlierNames.suffix(Self.mostEarlierNames))
    }
}
