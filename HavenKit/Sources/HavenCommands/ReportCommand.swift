import ArgumentParser
import Darwin
import Foundation
import HavenClient
import HavenCore
import HavenWire

struct ReportCommand: ParsableCommand {
    // The AI tool that runs this command must never wait for Haven.
    private static let longestWait: TimeInterval = 1

    static var configuration: CommandConfiguration {
        CommandConfiguration(
            commandName: "report",
            abstract: "Tell Haven what an AI tool is doing in this session.",
            discussion: """
            An extension of an AI tool runs this command, for example from a hook. Outside a \
            Haven session it does nothing. That makes the extension safe in any terminal. It \
            never takes longer than a second. It doesn't fail when Haven doesn't answer.

            Example:
              "$HAVEN_TOOL" report needs-input --tool claude-code --process $PPID --text "Run the tests?"
            """
        )
    }

    @Argument(help: "What the tool is doing.")
    var state: ReportedState

    // A text can start with a hyphen. So each option takes the next word as its value.
    @Option(parsing: .unconditional, help: "The id of the tool, such as claude-code.")
    var tool: String?

    @Option(parsing: .unconditional, help: "The process id of the tool. With it, Haven notices when the tool is gone.")
    var process: Int32?

    @Option(parsing: .unconditional, help: "With needs-input: what the tool is waiting for. Haven shows the first \(SessionReport.longestText) characters.")
    var text: String?

    @Option(parsing: .unconditional, help: "The id of the tool's conversation.")
    var conversation: String?

    @Option(parsing: .unconditional, help: "The file that holds the conversation.")
    var conversationFile: String?

    @Option(parsing: .unconditional, help: "For a conversation that Claude Code moved to the background: the id that it had before.")
    var movedFrom: String?

    @Option(parsing: .unconditional, help: "When this happened, in seconds since 1970. Without it, the time is now.")
    var at: Double?

    @Option(parsing: .unconditional, help: "The Haven that added the extension: \(HavenVariant.release.extensionName) or \(HavenVariant.dev.extensionName). A different Haven ignores the report.")
    var haven: String?

    func run() {
        let environment = ProcessInfo.processInfo.environment
        guard let caller = CallingSession(environment) else {
            return
        }
        // A Mac can have Haven and Haven Dev, each with its own copy of an extension. The tool
        // runs the two copies for each event. Only the copy of this Haven counts. So the session
        // gets each report one time, and a Haven without the extension gets none.
        if let haven, haven != HavenVariant.current.extensionName {
            return
        }

        // A time that is no number, or a very large number, cannot go into a message. Haven uses
        // no time after its own clock. So each such time becomes the time of now.
        let now = Date.now
        let event = at.flatMap { $0 >= 0 && $0 <= now.timeIntervalSince1970 ? Date(timeIntervalSince1970: $0) : nil }
        let report = SessionReport(
            request: 1,
            session: caller.id,
            background: caller.background,
            movedFrom: movedFrom,
            state: state,
            tool: tool,
            process: process,
            text: SessionReport.cardText(text),
            conversation: conversation,
            conversationFile: conversationFile,
            at: event ?? now
        )
        send(report, to: HavenPaths.standard(environment: environment).daemonSocket)
    }

    private enum Answer {
        case accepted
        case refused(String)
    }

    // The tool runs this command for each event. So a Haven that does not run, that does not
    // answer or that closes the connection gives no line: a Haven of an older version does not
    // know a report. Only the reason why Haven refused this report goes to the error output, for
    // the person who makes an extension.
    private func send(_ report: SessionReport, to socket: URL) {
        endTheProgram(after: Self.longestWait)

        let answer = try? answer(to: report, from: socket)
        if case .refused(let reason) = answer {
            FileHandle.standardError.write(Data("haven: Haven didn't accept this report. \(reason)\n".utf8))
        }
    }

    private func answer(to report: SessionReport, from socket: URL) throws -> Answer {
        let connection = try DaemonConnection.open(socket: socket, hello: LinkHello(client: .tool, name: "haven report"), timeout: Self.noOwnLimit)
        try connection.send(.report(report))
        return try connection.waitFor(timeout: Self.noOwnLimit) { message -> Answer? in
            switch message {
            case .done(let done) where done.request == report.request: .accepted
            case .failed(let failure) where failure.request == report.request: .refused(failure.reason)
            default: nil
            }
        }
    }

    // Each step has this limit, which is longer than the limit of the program. So only the limit
    // of the program ends a wait.
    private static let noOwnLimit: Int32 = 10_000

    // One limit for the connection, the greeting and the answer together. A Haven that hangs can
    // also hold the connect or a write, which have no limit of their own.
    private func endTheProgram(after seconds: TimeInterval) {
        Thread.detachNewThread {
            Thread.sleep(forTimeInterval: seconds)
            _exit(0)
        }
    }

}

extension ReportedState: ExpressibleByArgument {
    // The command line has `needs-input`, as the other words of the haven tool.
    var argument: String {
        rawValue.replacingOccurrences(of: "_", with: "-")
    }

    public init?(argument: String) {
        guard let state = Self.allCases.first(where: { $0.argument == argument }) else {
            return nil
        }
        self = state
    }

    public static var allValueStrings: [String] {
        allCases.map(\.argument)
    }
}
