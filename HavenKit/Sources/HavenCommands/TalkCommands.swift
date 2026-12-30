import ArgumentParser
import Foundation
import HavenClient
import HavenCore
import HavenLink
import HavenWire

struct StatusCommand: ParsableCommand {
    static var configuration: CommandConfiguration {
        CommandConfiguration(commandName: "status", abstract: "Show what one session does and what it asks.")
    }

    @OptionGroup var target: SessionArgument
    @OptionGroup var output: JSONOption
    @OptionGroup var haven: HavenOption

    func run() throws {
        try Report.errors {
            let reference = target.session
            let session = try haven.work { SessionView(try $0.session(reference), in: $0.link.snapshot) }
            guard !output.json else {
                print(try Output.json(session))
                return
            }
            print(session.label)
            print(Output.lines([
                ("State", session.state.words),
                ("Question", session.question),
                ("Project", session.place),
                ("Program", session.program),
                ("Folder", session.folder),
                ("Started", SessionTable.age(of: session.startedAt, now: .now)),
                ("Ended", session.endedAt.map { SessionTable.age(of: $0, now: .now) }),
            ]))
        }
    }
}

struct ReadCommand: ParsableCommand {
    static var configuration: CommandConfiguration {
        CommandConfiguration(
            commandName: "read",
            abstract: "Print the last lines of a session as plain text.",
            discussion: "A program that draws the whole window itself, such as an editor, has no earlier lines. You then get the text of the window."
        )
    }

    @OptionGroup var target: SessionArgument

    @Option(name: [.customShort("n"), .long], help: "The number of lines, with a maximum of \(TextRequest.mostLines).")
    var lines = 100

    @OptionGroup var output: JSONOption
    @OptionGroup var haven: HavenOption

    func validate() throws {
        guard (1...TextRequest.mostLines).contains(lines) else {
            throw ValidationError("Give a number of lines from 1 to \(TextRequest.mostLines).")
        }
    }

    func run() throws {
        try Report.errors {
            let (reference, lines) = (target.session, lines)
            let text = try haven.work { work in
                let session = try work.session(reference)
                return TextView(try await work.read(session, lines: lines), of: session)
            }
            print(output.json ? try Output.json(text) : text.text)
        }
    }
}

struct SendCommand: ParsableCommand {
    static var configuration: CommandConfiguration {
        CommandConfiguration(
            commandName: "send",
            abstract: "Type a prompt or a command in a session, and then Enter.",
            discussion: """
            Examples:
              haven send ticket-12 "Run the tests"
              haven send ticket-12 --key 1               Answer a question with 1.
              haven send ticket-12 --key down --key enter
              haven send ticket-12 "git commit" --no-enter

            An AI tool runs a text that starts with / or ! as a command, and it can attach a file with @.
            So check a text that you didn't write yourself, such as a ticket.

            The keys: \(KeyPress.examples).
            """
        )
    }

    @OptionGroup var target: SessionArgument

    @Argument(help: "The text to type.")
    var text: String?

    @Option(name: .long, help: ArgumentHelp("A key to press after the text. Repeat it for more keys. With a key, Enter is not added.", valueName: "key"))
    var key: [KeyPress] = []

    @Flag(name: .long, help: "Do not press Enter after the text.")
    var noEnter = false

    @OptionGroup var haven: HavenOption

    func validate() throws {
        guard text != nil || !key.isEmpty else {
            throw ValidationError("Give a text or a key.")
        }
    }

    func run() throws {
        try Report.errors {
            let (reference, text) = (target.session, text)
            let keys = key.isEmpty && !noEnter ? [KeyPress(.enter)] : key
            let session = try haven.work { work in
                let session = try work.session(reference)
                try await work.type(text, keys: keys, in: session)
                return SessionView(session, in: work.link.snapshot)
            }
            print("Typed in the session \(session.label).")
        }
    }
}

extension KeyPress: ExpressibleByArgument {
    package init?(argument: String) {
        self.init(argument)
    }
}

struct WaitCommand: ParsableCommand {
    static var configuration: CommandConfiguration {
        CommandConfiguration(
            commandName: "wait",
            abstract: "Wait until a session is done, needs you or ended.",
            discussion: "In a terminal, it waits until the command is over. The exit code is 0 then, and 1 when the time was over first."
        )
    }

    @OptionGroup var target: SessionArgument

    @Option(name: .long, help: "The longest wait in seconds. Without it, there is no limit.")
    var timeout: Double?

    @OptionGroup var output: JSONOption
    @OptionGroup var haven: HavenOption

    func validate() throws {
        if let timeout, !(timeout > 0 && timeout <= Self.noLimit) {
            throw ValidationError("Give a number of seconds above 0.")
        }
    }

    private static let noLimit: Double = 100 * 24 * 3600

    func run() throws {
        try Report.errors {
            let (reference, time) = (target.session, Duration.seconds(timeout ?? Self.noLimit))
            let result = try haven.work { work in
                WaitView(try await work.wait(for: work.session(reference), time: time), in: work.link.snapshot)
            }
            if output.json {
                print(try Output.json(result))
            } else {
                print(result.sentence)
            }
            guard result.isFinished else {
                throw ExitCode.failure
            }
        }
    }
}

extension WaitView {
    init(_ result: WaitResult, in snapshot: HavenSnapshot) {
        switch result {
        case .finished(let session):
            self.init(isFinished: true, session: SessionView(session, in: snapshot))
        case .timeIsOver(let session):
            self.init(isFinished: false, session: SessionView(session, in: snapshot))
        case .gone(let session):
            var view = SessionView(session, in: snapshot)
            view.state = .ended
            view.question = nil
            view.windows = nil
            self.init(isFinished: true, session: view)
        }
    }

    var sentence: String {
        guard isFinished else {
            return "The session \(session.label) isn't finished yet."
        }
        return switch session.state {
        case .needsYou: "The session \(session.label) needs you.\(session.question.map { " \($0)" } ?? "")"
        case .ended: "The session \(session.label) ended."
        case .endedWithError: "The session \(session.label) ended with an error."
        case .lost: "The session \(session.label) is gone. Haven didn't see its end."
        case .done, .idle, .working: "The session \(session.label) is done."
        }
    }
}
