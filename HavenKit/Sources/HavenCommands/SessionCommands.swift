import ArgumentParser
import Darwin
import Foundation
import HavenClient
import HavenCore
import HavenLink
import HavenWire

struct SessionArgument: ParsableArguments {
    @Argument(help: "The id or the name of the session.")
    var session: String
}

struct JSONOption: ParsableArguments {
    @Flag(name: .long, help: "Print the result as JSON, for a script.")
    var json = false
}

struct AttachCommand: ParsableCommand {
    static var configuration: CommandConfiguration {
        CommandConfiguration(
            commandName: "attach",
            abstract: "Open a session in this terminal. Press Ctrl+\\ to leave it. The session continues."
        )
    }

    @OptionGroup var target: SessionArgument
    @OptionGroup var haven: HavenOption

    func run() throws {
        try Report.errors {
            let environment = ProcessInfo.processInfo.environment
            let paths = HavenPaths.standard(environment: environment)
            guard haven.haven != nil else {
                try Attaching.attach(to: LocalSession.find(target.session, paths: paths).id, paths: paths, environment: environment)
                return
            }
            let reference = target.session
            let (id, route) = try haven.work { (try $0.session(reference).id, $0.link.route) }
            try Attaching.attach(to: id, through: route, paths: paths, environment: environment)
        }
    }
}

// A session on this Mac, also without the daemon. The keepers know only the name from the start of
// a session. So the names of the daemon come first.
enum LocalSession {
    static func find(_ reference: String, paths: HavenPaths) throws -> SessionInfo {
        let directory = SessionDirectory(paths: paths)
        let sessions = directory.sessions()
        if let byID = sessions.first(where: { $0.id.rawValue == reference }) {
            return byID
        }
        if let haven = HavenReport.ask(paths.daemonSocket) {
            let named = sessions.filter { haven.snapshot.session($0.id)?.shownName == reference }
            guard named.count < 2 else {
                throw SessionLookupError.manyWithName(reference, named.map(\.id))
            }
            if let session = named.first {
                return session
            }
        }
        return try directory.find(reference)
    }
}

struct ListCommand: ParsableCommand {
    static var configuration: CommandConfiguration {
        CommandConfiguration(commandName: "list", abstract: "Show the sessions that run and what they do.")
    }

    @OptionGroup var output: JSONOption
    @OptionGroup var haven: HavenOption

    func run() throws {
        try Report.errors {
            guard haven.haven == nil else {
                let sessions = try haven.work { work in work.listedSessions.map { SessionView($0, in: work.link.snapshot) } }
                show(sessions, isEmpty: sessions.isEmpty) { SessionTable.text(for: sessions) }
                return
            }

            let paths = HavenPaths.standard()
            let sessions = SessionDirectory(paths: paths).sessions()
            let report = HavenReport.ask(paths.daemonSocket)
            // A session is only reachable through Haven then. So an empty list says nothing.
            guard report != nil || !sessions.isEmpty || LocalServiceClient.forHaven(at: paths) == nil else {
                throw CommandFailure("Haven isn't running. Open Haven and try again.")
            }
            show(sessions.map { ListedSession(info: $0, haven: report) }, isEmpty: sessions.isEmpty) {
                SessionTable.text(for: sessions, haven: report)
            }
        }
    }

    private func show(_ sessions: some Encodable, isEmpty: Bool, table: () -> String) {
        if output.json {
            print((try? Output.json(sessions)) ?? "[]")
        } else {
            print(isEmpty ? "No sessions run. Start one with `haven start`." : table())
        }
    }
}

// What the daemon knows of the sessions: the project, the name, the state and the memory. The
// keepers do not know these. In a build without a team, the list also works without the daemon.
struct HavenReport {
    var snapshot: HavenSnapshot
    var memory: [SessionID: UInt64]

    // Nil when the daemon does not run or does not answer.
    static func ask(_ socket: URL) -> HavenReport? {
        do {
            let connection = try DaemonConnection.open(socket: socket, hello: LinkHello(client: .tool, name: "haven list"))
            try connection.send(.watch)
            try connection.send(.memoryRequest(MemoryRequest(request: 1)))

            var snapshot = HavenSnapshot()
            let memory = try connection.waitFor(timeout: 2000) { message -> LinkMemory? in
                snapshot.apply(message)
                guard case .memory(let memory) = message, memory.request == 1 else {
                    return nil
                }
                return memory
            }
            return HavenReport(snapshot: snapshot, memory: Dictionary(memory.sessions.map { ($0.session, $0.bytes) }) { first, _ in first })
        } catch let error as SystemError where error.code == ENOENT || error.code == ECONNREFUSED {
            return nil
        } catch ConnectionError.noAnswer {
            warn("Haven did not answer in time.")
            return nil
        } catch ConnectionError.closed {
            warn("Haven closed the connection.")
            return nil
        } catch {
            warn("\(error)")
            return nil
        }
    }

    private static func warn(_ reason: String) {
        Report.tell("Haven did not give the projects and the memory. \(reason)")
    }

    func view(of id: SessionID) -> SessionView? {
        snapshot.session(id).map { SessionView($0, in: snapshot) }
    }
}

// A session for `haven list --json`: the data of the keeper, with what the daemon knows when it runs.
struct ListedSession: Encodable {
    let info: SessionInfo
    let view: SessionView?
    let memory: UInt64?

    init(info: SessionInfo, haven: HavenReport?) {
        self.info = info
        view = haven?.view(of: info.id)
        memory = haven?.memory[info.id]
    }

    private enum Key: String, CodingKey {
        case memory
    }

    func encode(to encoder: Encoder) throws {
        try info.encode(to: encoder)
        try view?.encode(to: encoder)
        var container = encoder.container(keyedBy: Key.self)
        try container.encodeIfPresent(memory, forKey: .memory)
    }
}

struct DetachCommand: ParsableCommand {
    static var configuration: CommandConfiguration {
        CommandConfiguration(commandName: "detach", abstract: "Close each window that shows a session. The session continues.")
    }

    @OptionGroup var target: SessionArgument

    func run() throws {
        try Report.errors {
            let paths = HavenPaths.standard()
            let info = try LocalSession.find(target.session, paths: paths)
            let connection = try KeeperConnection.open(socket: paths.socket(for: info.id), hello: Hello(kind: .control))
            try connection.send(.detachClients)
            // The answer shows that the keeper read the request before this connection closes.
            try connection.send(.infoRequest)
            _ = try connection.nextMessage(timeout: 2000)
            print("Detached the session \(info.label).")
        }
    }
}

struct EndCommand: ParsableCommand {
    static var configuration: CommandConfiguration {
        CommandConfiguration(commandName: "end", abstract: "Stop the program of a session and end the session.")
    }

    @OptionGroup var target: SessionArgument
    @OptionGroup var haven: HavenOption

    func run() throws {
        try Report.errors {
            guard haven.haven == nil else {
                let reference = target.session
                let ended = try haven.work { work in
                    let session = try work.session(reference)
                    try await work.end(session)
                    return SessionView(session, in: work.link.snapshot)
                }
                print("Ended the session \(ended.label).")
                return
            }

            let paths = HavenPaths.standard()
            let info = try LocalSession.find(target.session, paths: paths)
            let connection = try KeeperConnection.open(socket: paths.socket(for: info.id), hello: Hello(kind: .control))
            try connection.send(.endProgram)

            // The keeper stops the program with SIGHUP and with SIGKILL after three seconds.
            do {
                while true {
                    if case .programExit = try connection.nextMessage(timeout: 8000) {
                        break
                    }
                }
            } catch ConnectionError.closed {
                // The keeper is gone, so the session ended.
            }
            print("Ended the session \(info.label).")
        }
    }
}

enum SessionTable {
    // With the daemon, the table also has the state, the project and the memory. The name is then
    // the name that Haven gives the session: the name of the user or the title of the program.
    static func text(for sessions: [SessionInfo], haven: HavenReport? = nil, now: Date = .now) -> String {
        guard let haven else {
            let header = ["ID", "NAME", "PROGRAM", "WINDOWS", "STARTED", "FOLDER"]
            let rows = sessions.map { session in
                [
                    session.id.rawValue,
                    session.name ?? "-",
                    session.programName,
                    String(session.terminalClients),
                    age(of: session.startedAt, now: now),
                    session.workingDirectory,
                ]
            }
            return Output.table(header: header, rows: rows)
        }

        let header = ["ID", "NAME", "STATE", "PROJECT", "PROGRAM", "WINDOWS", "MEMORY", "STARTED", "FOLDER"]
        let rows = sessions.map { session in
            let view = haven.view(of: session.id)
            return [
                session.id.rawValue,
                haven.snapshot.session(session.id)?.name ?? session.name ?? "-",
                view?.stateText ?? "-",
                view?.place ?? "-",
                session.programName,
                String(session.terminalClients),
                haven.memory[session.id].map(memoryText) ?? "-",
                age(of: session.startedAt, now: now),
                session.workingDirectory,
            ]
        }
        return Output.table(header: header, rows: rows)
    }

    static func text(for sessions: [SessionView], now: Date = .now) -> String {
        let header = ["ID", "NAME", "STATE", "PROJECT", "PROGRAM", "WINDOWS", "STARTED", "FOLDER"]
        let rows = sessions.map { session in
            [
                session.id,
                session.name,
                session.stateText,
                session.place ?? "-",
                session.program,
                session.windows.map(String.init) ?? "-",
                age(of: session.startedAt, now: now),
                session.folder,
            ]
        }
        return Output.table(header: header, rows: rows)
    }

    static func memoryText(_ bytes: UInt64) -> String {
        Int64(clamping: bytes).formatted(.byteCount(style: .memory))
    }

    static func age(of start: Date, now: Date) -> String {
        let seconds = max(0, Int(now.timeIntervalSince(start)))
        switch seconds {
        case ..<60: return "\(seconds) s ago"
        case ..<3600: return "\(seconds / 60) min ago"
        case ..<86400: return "\(seconds / 3600) h ago"
        default: return "\(seconds / 86400) d ago"
        }
    }
}

extension SessionView {
    var stateText: String {
        state == .idle ? "-" : state.words
    }

    // "Shop › PR reviews", as in Portal.
    var place: String? {
        guard let project else {
            return nil
        }
        return group.map { "\(project) › \($0)" } ?? project
    }
}
