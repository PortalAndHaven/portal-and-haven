import Foundation
import HavenCore
import HavenLink
import HavenWire

extension Date {
    // The files hold a time to the second. So a time is the same after a write and a read.
    var toTheSecond: Date {
        Date(timeIntervalSince1970: timeIntervalSince1970.rounded(.down))
    }
}

// The conversation of an AI tool in a session. Haven keeps its id and the place of its file, and
// never its text.
struct StoredConversation: Codable, Equatable, Sendable {
    // The id of the tool of the conversation. Nil when the tool did not give its id.
    var tool: String?
    var id: String
    var file: String?
}

// The place where the conversation of a session runs after its tool moved it to the background.
struct StoredBackground: Codable, Equatable, Sendable {
    // The id that the tool gives to this place. It stays the same when the conversation gets a new
    // id or a new process.
    var id: String
    // Nil while no process runs for the conversation.
    var process: Int32?
}

// What the daemon keeps of one session. The size, the number of windows and the memory use are
// not here, because the keeper and macOS give them while the session runs. What the AI tool of
// the session does now is not here either: the text of its question must be in no file.
struct StoredSession: Codable, Equatable, Sendable {
    static let mostEarlierNames = 20

    var id: SessionID
    var project: UUID
    // The group of the session in its project. Nil for a session directly in its project.
    var group: UUID?
    var program: SessionProgram
    var command: [String]
    var folder: String
    var startedAt: Date
    var endedAt: Date?
    var exit: ProgramExit?
    // When the user closed a session that crashed or that Haven lost.
    var closedAt: Date?
    // The id of the AI tool that reports in the session, such as claude-code. Nil while no tool
    // runs in the session. For an ended session it is the tool that ran at the end.
    var tool: String?
    // The process of that tool, when the tool gave it and it is a process of the session.
    var toolProcess: Int32?
    // The last conversation of an AI tool in the session. It stays when the tool leaves, because
    // a session of Claude Code can end directly after Claude Code left it.
    var conversation: StoredConversation?
    // Nil while the tool in the session runs the conversation itself.
    var background: StoredBackground?
    // The id of the AI tool that Haven started as the program of the session, with the continue
    // command of its adapter. While the session has it, that tool is the tool of the session,
    // also at its end and also when it reported nothing. It goes when the shell of the user
    // takes the place of the tool, see `HavenEngine.becomeATerminal`.
    var toolOfTheProgram: String?
    // The ended session whose conversation this session opened again. That session is gone. A
    // client that showed it shows this session in its place.
    var continues: SessionID?
    // The session with which the conversation of this session started, after one or more times
    // "Continue session". Nil for a session that continues no other session.
    private(set) var firstSession: SessionID?
    // The session next to which the haven tool started this session. Sessions that started next
    // to the same session keep the order of their start, see `HavenState.place`.
    var nextTo: SessionID?

    // The title that the program set for its terminal.
    private(set) var title: String?
    private(set) var nameOfTheUser: String?
    // The switch "Allow the session to change its name".
    private(set) var programCanChangeTheName = true
    // A search finds the session by each name that it had.
    private(set) var earlierNames: [String] = []
    // True while the title is the title of the ended session that this session continues. The
    // program of this session has no title at its start. So an empty title does not count until
    // the program set a title.
    private(set) var hasTheTitleOfTheEndedSession: Bool?

    init(id: SessionID, project: UUID, program: SessionProgram, command: [String], folder: String, startedAt: Date) {
        self.id = id
        self.project = project
        self.program = program
        self.command = command
        self.folder = folder
        self.startedAt = startedAt.toTheSecond
    }

    // In bytes, for all parts together.
    static let longestCommand = 4096

    // Haven only shows the command. A program can start a session with a command of a megabyte. Some of those
    // would make the state too large for each client, also for the one that could close the sessions.
    static func shortened(_ command: [String]) -> [String] {
        var left = longestCommand
        var kept: [String] = []
        for part in command {
            guard left > 0 else {
                break
            }
            let fits = part.utf8.count < left
            kept.append(fits ? part : "\(String(decoding: part.utf8.prefix(left), as: UTF8.self))…")
            left -= part.utf8.count + 1
        }
        return kept
    }

    var name: String? {
        programCanChangeTheName
            ? title ?? nameOfTheUser
            : nameOfTheUser ?? title
    }

    var isEnded: Bool {
        endedAt != nil
    }

    // The session whose folder has the files of this session. A conversation has the paths of its
    // files in its text. So a session that continues it uses the folder of the first session.
    var sessionOfTheFiles: SessionID {
        firstSession ?? id
    }

    // Each name that the session has or had, and its folder. A crash report must not hold them.
    var privateNames: [String] {
        [title, nameOfTheUser].compactMap { $0 } + earlierNames + [folder]
    }

    // The session that opens the conversation of this ended session again. It keeps the project,
    // the folder, the conversation and each name. So for the user it is the same session.
    func continued(as id: SessionID, tool: String, program: SessionProgram, command: [String], at time: Date) -> StoredSession {
        var session = self
        session.id = id
        session.program = program
        session.command = command
        session.startedAt = time.toTheSecond
        session.endedAt = nil
        session.exit = nil
        session.closedAt = nil
        session.tool = nil
        session.toolProcess = nil
        session.background?.process = nil
        session.toolOfTheProgram = tool
        session.continues = self.id
        session.firstSession = sessionOfTheFiles
        session.hasTheTitleOfTheEndedSession = title == nil ? nil : true
        return session
    }

    mutating func setTitle(_ newTitle: String?) {
        let line = newTitle.map { PlainText.name($0, longest: SessionSummary.longestName) }
        let newTitle = line?.isEmpty == true ? nil : line
        if hasTheTitleOfTheEndedSession == true {
            guard newTitle != nil else {
                return
            }
            hasTheTitleOfTheEndedSession = nil
        }

        let oldName = name
        title = newTitle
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
