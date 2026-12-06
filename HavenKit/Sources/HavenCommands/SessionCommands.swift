import ArgumentParser
import Darwin
import Foundation
import HavenClient
import HavenCore
import HavenLink
import HavenWire

struct AttachCommand: ParsableCommand {
    static var configuration: CommandConfiguration {
        CommandConfiguration(
            commandName: "attach",
            abstract: "Open a session in this terminal. Press Ctrl+\\ to leave it. The session continues."
        )
    }

    @Argument(help: "The id or the name of the session.")
    var session: String

    func run() throws {
        try Report.errors {
            let environment = ProcessInfo.processInfo.environment
            let paths = HavenPaths.standard(environment: environment)
            let info = try SessionDirectory(paths: paths).find(session)
            try Attaching.attach(to: info.id, paths: paths, environment: environment)
        }
    }
}

struct ListCommand: ParsableCommand {
    static var configuration: CommandConfiguration {
        CommandConfiguration(commandName: "list", abstract: "Show the sessions that run.")
    }

    @Flag(name: .long, help: "Print the sessions as JSON.")
    var json = false

    func run() throws {
        try Report.errors {
            let paths = HavenPaths.standard()
            let sessions = SessionDirectory(paths: paths).sessions()
            let haven = HavenReport.ask(paths.daemonSocket)

            if json {
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                encoder.dateEncodingStrategy = .iso8601
                let listed = sessions.map { ListedSession(info: $0, haven: haven) }
                print(String(decoding: try encoder.encode(listed), as: UTF8.self))
                return
            }
            guard !sessions.isEmpty else {
                print("No sessions run. Start one with `haven start`.")
                return
            }
            print(SessionTable.text(for: sessions, haven: haven))
        }
    }
}

// What the daemon knows of the sessions: the project, the name and the memory. The keepers do not
// know these. The list also works without the daemon, as in phase 0.
struct HavenReport {
    var projects: [UUID: String]
    var sessions: [SessionID: SessionSummary]
    var memory: [SessionID: UInt64]

    // Nil when the daemon does not run or does not answer.
    static func ask(_ socket: URL) -> HavenReport? {
        do {
            let connection = try DaemonConnection.open(socket: socket, hello: LinkHello(client: .tool, name: "haven list"))
            try connection.send(.watch)
            try connection.send(.memoryRequest(MemoryRequest(request: 1)))

            let state = try connection.waitFor(timeout: 2000) { message -> LinkState? in
                guard case .state(let state) = message else {
                    return nil
                }
                return state
            }
            let memory = try connection.waitFor(timeout: 2000) { message -> LinkMemory? in
                guard case .memory(let memory) = message, memory.request == 1 else {
                    return nil
                }
                return memory
            }
            return HavenReport(
                projects: Dictionary(state.projects.map { ($0.id, $0.name) }) { first, _ in first },
                sessions: Dictionary(state.sessions.map { ($0.id, $0) }) { first, _ in first },
                memory: Dictionary(memory.sessions.map { ($0.session, $0.bytes) }) { first, _ in first }
            )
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
        FileHandle.standardError.write(Data("haven: Haven did not give the projects and the memory. \(reason)\n".utf8))
    }

    func project(of id: SessionID) -> String? {
        sessions[id].flatMap { projects[$0.project] }
    }
}

// A session for `haven list --json`: the data of the keeper, with the project and the memory when
// the daemon runs.
struct ListedSession: Encodable {
    let info: SessionInfo
    let project: String?
    let memory: UInt64?

    init(info: SessionInfo, haven: HavenReport?) {
        self.info = info
        project = haven?.project(of: info.id)
        memory = haven?.memory[info.id]
    }

    private enum Key: String, CodingKey {
        case project
        case memory
    }

    func encode(to encoder: Encoder) throws {
        try info.encode(to: encoder)
        var container = encoder.container(keyedBy: Key.self)
        try container.encodeIfPresent(project, forKey: .project)
        try container.encodeIfPresent(memory, forKey: .memory)
    }
}

struct DetachCommand: ParsableCommand {
    static var configuration: CommandConfiguration {
        CommandConfiguration(commandName: "detach", abstract: "Close each window that shows a session. The session continues.")
    }

    @Argument(help: "The id or the name of the session.")
    var session: String

    func run() throws {
        try Report.errors {
            let paths = HavenPaths.standard()
            let info = try SessionDirectory(paths: paths).find(session)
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

    @Argument(help: "The id or the name of the session.")
    var session: String

    func run() throws {
        try Report.errors {
            let paths = HavenPaths.standard()
            let info = try SessionDirectory(paths: paths).find(session)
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
    // With the daemon, the table also has the project and the memory. The name is then the name
    // that Haven gives the session: the name of the user or the title of the program.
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
            return table(header: header, rows: rows)
        }

        let header = ["ID", "NAME", "PROJECT", "PROGRAM", "WINDOWS", "MEMORY", "STARTED", "FOLDER"]
        let rows = sessions.map { session in
            [
                session.id.rawValue,
                haven.sessions[session.id]?.name ?? session.name ?? "-",
                haven.project(of: session.id) ?? "-",
                session.programName,
                String(session.terminalClients),
                haven.memory[session.id].map(memoryText) ?? "-",
                age(of: session.startedAt, now: now),
                session.workingDirectory,
            ]
        }
        return table(header: header, rows: rows)
    }

    static func memoryText(_ bytes: UInt64) -> String {
        Int64(clamping: bytes).formatted(.byteCount(style: .memory))
    }

    private static func table(header: [String], rows: [[String]]) -> String {
        let widths = header.indices.map { column in
            ([header] + rows).map { $0[column].count }.max() ?? 0
        }
        return ([header] + rows)
            .map { row in
                row.enumerated()
                    .map { $0.element.padding(toLength: widths[$0.offset], withPad: " ", startingAt: 0) }
                    .joined(separator: "  ")
                    .trimmingCharacters(in: .whitespaces)
            }
            .joined(separator: "\n")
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
