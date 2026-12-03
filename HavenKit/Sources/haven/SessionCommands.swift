import ArgumentParser
import Foundation
import HavenClient
import HavenCore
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
            let sessions = SessionDirectory(paths: .standard()).sessions()

            if json {
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                encoder.dateEncodingStrategy = .iso8601
                print(String(decoding: try encoder.encode(sessions), as: UTF8.self))
                return
            }
            guard !sessions.isEmpty else {
                print("No sessions run. Start one with `haven start`.")
                return
            }
            print(SessionTable.text(for: sessions))
        }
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
    static func text(for sessions: [SessionInfo], now: Date = .now) -> String {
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
