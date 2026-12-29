import ArgumentParser
import Foundation
import HavenClient
import HavenCore
import HavenWire

struct StartCommand: ParsableCommand {
    static var configuration: CommandConfiguration {
        CommandConfiguration(
            commandName: "start",
            abstract: "Start a session and open it.",
            discussion: """
            Examples:
              haven start                      Start your shell.
              haven start claude               Start Claude Code.
              haven start --name ticket-12 -- claude --continue
              haven start --detached --next-to ticket-12 -- claude

            In a project of Haven:
              haven start --project Shop --prompt "Fix the failing tests"
              haven start --project Shop --tool codex --prompt "Fix the failing tests"
              haven start --project Shop --group Reviews -- npm test
              haven start --template "Pick up a ticket" --value 1=FIN-10652

            Inside a session, the new session goes next to that session, even without --next-to.
            """
        )
    }

    @Option(name: .shortAndLong, help: "A name for the session. You can use it in place of the id.")
    var name: String?

    @Option(name: .shortAndLong, help: "The folder in which the program starts. The default is the current folder.")
    var directory: String?

    @Flag(name: .long, help: "Start the session and do not open it.")
    var detached = false

    @Option(
        name: .long,
        help: ArgumentHelp(
            "The id or the name of a running session. The new session goes directly after it in Portal, in the same project and group.",
            valueName: "session"
        )
    )
    var nextTo: String?

    @Option(name: [.customShort("p"), .long], help: "The project in which the session starts, by its name or id.")
    var project: String?

    @Option(name: [.customShort("g"), .long], help: "The group in which the session starts, by its name or id.")
    var group: String?

    @Option(name: [.customShort("t"), .long], help: "The template to start, by its name or id.")
    var template: String?

    @Option(name: .long, help: ArgumentHelp("A value for the template. Repeat it for more values.", valueName: "number=value"))
    var value: [TemplateCommand.NumberedText] = []

    @Option(name: .long, help: "Start Claude Code with this prompt, or the AI tool of --tool.")
    var prompt: String?

    @Option(name: .long, help: "The AI tool to start, such as codex or antigravity-cli. It must be on in Haven's settings, under AI tools. The default is claude.")
    var tool: String?

    @OptionGroup var output: JSONOption
    @OptionGroup var haven: HavenOption

    @Argument(parsing: .captureForPassthrough, help: "The program to run. The default is your shell.")
    var command: [String] = []

    private var startsInAProject: Bool {
        project != nil || group != nil || template != nil || prompt != nil || tool != nil || !value.isEmpty || haven.haven != nil
    }

    private var program: [String] {
        command.first == "--" ? Array(command.dropFirst()) : command
    }

    func validate() throws {
        try checkTheFirstWordOfTheProgram()
        guard startsInAProject else {
            return
        }
        if directory != nil {
            throw ValidationError("--directory doesn't go with these options. A session of a project starts in the folder of its project.")
        }
        if nextTo != nil {
            throw ValidationError("--next-to doesn't go with these options. Use --project and --group.")
        }
        if [template != nil, prompt != nil || tool != nil, !program.isEmpty].count(where: { $0 }) > 1 {
            throw ValidationError("Give a template, a prompt or a program, not more than one of them.")
        }
        if template == nil, !value.isEmpty {
            throw ValidationError("--value needs a template.")
        }
    }

    // An option that this command does not know becomes the first word of the program. So `--help`
    // and an option with a typing error would start a session.
    private func checkTheFirstWordOfTheProgram() throws {
        guard let first = command.first, first.hasPrefix("-"), first != "--" else {
            return
        }
        guard first == "--help" || first == "-h" else {
            throw ValidationError("Unknown option \(first). To start a program with that name, put -- before it.")
        }
        throw CleanExit.helpRequest(self)
    }

    func run() throws {
        try Report.errors {
            let environment = ProcessInfo.processInfo.environment
            let paths = HavenPaths.standard(environment: environment)
            try paths.prepare()

            if !detached, let current = environment[HavenVariable.session] {
                throw CommandFailure("This terminal is inside the session \(current). Add --detached, or detach first with Ctrl+\\.")
            }
            let terminal = LocalTerminal()
            guard detached || terminal.isTerminal else {
                throw CommandFailure("A session needs a terminal. Run this command in a terminal window, or add --detached.")
            }

            if startsInAProject {
                try startInAProject(terminal, paths, environment)
            } else {
                try startHere(terminal, paths, environment)
            }
        }
    }

    // The tool itself starts the keeper of the session, in the folder and with the environment of
    // this terminal.
    private func startHere(_ terminal: LocalTerminal, _ paths: HavenPaths, _ environment: [String: String]) throws {
        try checkName(paths)
        let neighbor = try neighbor(paths, environment)
        let id = SessionID.random()
        let request = LaunchRequest(
            id: id,
            name: name,
            command: program,
            workingDirectory: try workingDirectory(),
            size: terminal.isTerminal ? terminal.size() : .fallback,
            environment: environment,
            nextTo: neighbor
        )
        try KeeperLauncher.launch(request, paths: paths)

        if detached {
            print(output.json ? try Output.json(["id": id.rawValue]) : "Started the session \(name.map { "\($0) (\(id.rawValue))" } ?? id.rawValue).")
            return
        }
        try Attaching.attach(to: id, paths: paths, environment: environment)
    }

    // Haven starts the session, as it does for Portal.
    private func startInAProject(_ terminal: LocalTerminal, _ paths: HavenPaths, _ environment: [String: String]) throws {
        var order = SessionOrder(program: orderedProgram, project: project, group: group, name: name)
        if terminal.isTerminal, !detached {
            order.size = terminal.size()
        }
        order.callingSession = environment[HavenVariable.session].flatMap { SessionID($0) }
        order.folder = FileManager.default.currentDirectoryPath

        let (detached, json) = (detached, output.json)
        let (id, route) = try haven.work { [order] work in
            let session = try await work.start(order)
            if detached {
                let view = SessionView(session, in: work.link.snapshot)
                print(json ? try Output.json(view) : "Started the session \(view.label).")
                if order.hasAText {
                    try await work.waitUntilTheProgramHasTheStartText(in: session)
                }
            }
            return (session.id, work.link.place.isThisMac ? nil : work.link.route)
        }
        if !detached {
            try Attaching.attach(to: id, through: route, paths: paths, environment: environment)
        }
    }

    private var orderedProgram: SessionOrder.Program {
        if let template {
            return .template(template, values: Dictionary(value.map { ($0.number, $0.text) }) { _, last in last })
        }
        if prompt != nil || tool != nil {
            return .tool(tool ?? Lookup.claudeCode, prompt: prompt)
        }
        return SessionOrder.Program(command: program)
    }

    private func checkName(_ paths: HavenPaths) throws {
        guard let name else {
            return
        }
        guard SessionName.isValid(name) else {
            throw CommandFailure("The name \(name) is not valid. Use letters, digits, '-', '_' and '.', with a maximum of \(SessionName.maximumLength) characters.")
        }
        if SessionDirectory(paths: paths).sessions().contains(where: { $0.name == name }) {
            throw CommandFailure("A session with the name \(name) exists already. Open it with `haven attach \(name)`.")
        }
    }

    // The session next to which Haven puts the new session. Without the option it is the session
    // of this terminal. The tool does not check that one: Haven uses the folder of the new session
    // when it does not know the session, for example a session of a different Haven.
    private func neighbor(_ paths: HavenPaths, _ environment: [String: String]) throws -> SessionID? {
        guard let nextTo else {
            return environment[HavenVariable.session].flatMap { SessionID($0) }
        }
        do {
            return try LocalSession.find(nextTo, paths: paths).id
        } catch SessionLookupError.notFound {
            throw CommandFailure("No session with the id or the name \(nextTo) is running, so nothing was started. Run `haven list` to see the sessions.")
        }
    }

    private func workingDirectory() throws -> String {
        let current = FileManager.default.currentDirectoryPath
        guard let directory else {
            return current
        }

        let path = URL(filePath: directory, relativeTo: URL(filePath: current, directoryHint: .isDirectory)).standardizedFileURL.path(percentEncoded: false)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw CommandFailure("The folder \(directory) does not exist.")
        }
        return path
    }
}

extension SessionOrder {
    var hasAText: Bool {
        switch program {
        case .terminal(let command): command != nil
        case .tool(_, let prompt): prompt != nil
        case .template: true
        }
    }
}

extension SessionOrder.Program {
    // `claude` alone starts Claude Code itself. Haven types each other program in a terminal, so
    // the terminal stays after it. One word can be a whole line of the shell, such as "ls | wc -l".
    init(command: [String]) {
        if command.isEmpty {
            self = .terminal(command: nil)
        } else if command == [Lookup.claudeCode] {
            self = .tool(Lookup.claudeCode, prompt: nil)
        } else {
            self = .terminal(command: command.count == 1 ? command[0] : command.map(ShellArgument.quoted).joined(separator: " "))
        }
    }
}

// An argument of a program as a shell must read it: the same text, also when it is empty or has
// more than one line. `ShellWord` is for a path and changes the two.
enum ShellArgument {
    private static let charactersWithoutQuotes = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789/._-+:@%,=")

    static func quoted(_ argument: String) -> String {
        // zsh reads a word that starts with "=" as the path of a program.
        let isPlain = !argument.isEmpty && !argument.hasPrefix("=") && argument.unicodeScalars.allSatisfy(charactersWithoutQuotes.contains)
        return isPlain ? argument : "'\(argument.replacingOccurrences(of: "'", with: "'\\''"))'"
    }
}
