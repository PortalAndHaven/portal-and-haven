import Darwin
import Foundation
import HavenAdapters
import HavenClient
import HavenCore
import HavenLink
import HavenNoise
import HavenWire

// How the engine reaches the keepers.
struct KeeperDoors {
    // The errors are those of a socket.
    var open: (SessionID) throws -> Int32
    // The sessions whose keeper told havend that it runs.
    var offered: () -> Set<SessionID>
}

enum EngineError: Error, Equatable, CustomStringConvertible {
    case cannotStartProgram
    case emptySessionName
    case noConnection
    case sessionRuns
    case reportTooLong
    case cannotContinue
    case startTextTooLong
    case toolIsOff(String)

    var description: String {
        switch self {
        case .cannotStartProgram: "Haven can only start a terminal or an AI tool that it knows."
        case .toolIsOff(let name): "\(name) isn't turned on in Haven's settings. You can turn it on there, under AI tools."
        case .emptySessionName: "A session needs a name."
        case .noConnection: "Haven isn't connected to this session right now."
        case .sessionRuns: "This session is still running. End it first."
        case .reportTooLong: "The tool id, the conversation id or the conversation file in this report is too long."
        case .cannotContinue: "This session can't be continued, because its conversation no longer exists."
        case .startTextTooLong: "This text is too long to send at the start of a session."
        }
    }
}

// The logic of the daemon: it follows each keeper as a watcher and keeps the store correct. It
// works on one thread, as the keeper does. The loop of the daemon calls each function, so no state
// is shared between threads.
//
// The engine never ends a keeper at its start or at its stop. So a restart of the daemon does not
// end a session.
final class HavenEngine {
    static let endedSessionAge: TimeInterval = 30 * 24 * 3600

    // The daemon does nothing else while it waits for the first answer of a keeper. So the wait is
    // short, and a keeper that gave no answer gets its next try only after some time.
    private static let keeperWait: Int32 = 1000
    private static let waitAfterNoAnswer: TimeInterval = 30
    private static let deadSocketAge: TimeInterval = 10
    // A keeper of an older version does not tell how long before the end of the program the end
    // was requested. It stops a program that does not stop by itself after 3 seconds.
    private static let longestEndOnRequest: TimeInterval = 4
    // A tool reports `ended` and stops a moment later. A session that ends in this time ends
    // together with its tool.
    private static let toolLeavesWithTheSession: TimeInterval = 3

    // In bytes, because the values go into the state file.
    private enum ReportLimits {
        static let tool = 64
        static let conversation = 256
        // The longest path of macOS.
        static let conversationFile = 1024
    }

    private struct Watcher {
        let connection: KeeperConnection
        var info: SessionInfo
    }

    // What the reports of the AI tool of one session gave. It is only in memory.
    private struct Reported {
        // The time of the event of the last report that counted.
        var lastEvent: Date
        var activity: ToolActivity?
        // The tool that left the session and the time when it left. It stays until a tool
        // reports in the session again.
        var toolThatLeft: (id: String, at: Date)?
        // The question that got its answer because the terminal started to show work, and the
        // time of that start.
        var answered: (text: String?, at: Date)?
    }

    private enum Keeper {
        case connected(KeeperConnection)
        case gone
        // It runs, and it did not offer its session to this havend yet. The next look costs nothing.
        case notReady
        case silent
    }

    // The engine calls this after each change. The start of the engine comes before a client can
    // listen, so the changes of the start are not reported.
    var onChange: ((HavenChange) -> Void)?

    private let store: HavenStore
    private let paths: HavenPaths
    private let environment: [String: String]
    private let terminfoFolder: String?
    // The adapters of the AI tools. An adapter tells how its tool starts and how it opens an old
    // conversation.
    private let adapters: [AdapterDefinition]
    private let keepers: KeeperDoors
    // The AI tools of an adapter that a session can start with: those whose switch is on in the
    // Haven app.
    private(set) var tools: [AITool] = []

    private var watchers: [SessionID: Watcher] = [:]
    private var reported: [SessionID: Reported] = [:]
    // The connections to the keepers of the sessions of a removed project. A keeper can drop a
    // message when the connection closes directly after it. So each connection stays open until
    // the keeper closes it.
    private var removedSessions: [SessionID: KeeperConnection] = [:]
    // Keepers that end now. Their sockets are there for a moment more, and the engine must not
    // take such a keeper as a new session.
    private var ending: Set<SessionID> = []
    private var silentUntil: [SessionID: Date] = [:]
    // The text of a template for a new session whose keeper did not answer yet. The keeper gets
    // it with the first connection.
    private var startTexts: [SessionID: String] = [:]
    // The sessions of an AI tool whose keeper has a start text. The keeper types the text sooner
    // when it knows that the tool reported its start.
    private var waitForTheirTool: Set<SessionID> = []
    // The sessions whose tool reported its start while the keeper does not know that yet: the
    // keeper has no start text yet, or it has no connection for a moment.
    private var toolStarted: Set<SessionID> = []

    init(
        store: HavenStore,
        paths: HavenPaths,
        environment: [String: String],
        terminfoFolder: String?,
        adapters: [AdapterDefinition] = [],
        keepers: KeeperDoors? = nil,
        now: Date = .now
    ) throws {
        self.store = store
        self.paths = paths
        self.environment = environment
        self.terminfoFolder = terminfoFolder
        self.adapters = adapters
        self.keepers = keepers ?? KeeperDoors(open: { try UnixSocket.connect(to: paths.socket(for: $0)) }, offered: { [] })

        lookAtTheTools()
        try refresh(now: now)
    }

    // MARK: - The current state

    var state: HavenState { store.state }

    // The templates as a client gets them.
    var templates: TemplateList {
        var templates = state.templates
        templates.tools = tools.isEmpty ? nil : tools
        return templates
    }

    // The Haven app keeps the extension of a tool in a folder while the switch of that tool is on. The
    // loop of the daemon calls this each second.
    func lookAtTheTools() {
        let found = adapters.filter { adapter in
            let folder = paths.extensions.appending(path: adapter.id, directoryHint: .isDirectory)
            return adapter.startWithAPrompt != nil && FileManager.default.fileExists(atPath: folder.path(percentEncoded: false))
        }.map { AITool(id: $0.id, name: $0.name, runsCommandsAnywhere: $0.runsSlashCommandsAnywhere ? true : nil) }
        guard found != tools else {
            return
        }
        tools = found
        changed(.templatesChanged)
    }

    // The name of the AI tool of a session. Nil without a tool, and for a tool with no adapter.
    func toolName(of session: StoredSession) -> String? {
        adapter(of: session)?.name
    }

    private func adapter(of session: StoredSession) -> AdapterDefinition? {
        guard let tool = session.tool ?? session.toolOfTheProgram else {
            return nil
        }
        return adapters.first { $0.id == tool }
    }

    // False for a session that started with an older Haven. The program that keeps it alive does not know
    // a client that only looks.
    func takesViewers(_ id: SessionID) -> Bool {
        watchers[id]?.connection.takesViewers == true
    }

    func sessions() -> [EngineSession] {
        store.state.sessions.map { EngineSession(stored: $0, live: watchers[$0.id]?.info, activity: reported[$0.id]?.activity, toolName: toolName(of: $0)) }
    }

    func session(_ id: SessionID) -> EngineSession? {
        sessions().first { $0.stored.id == id }
    }

    func endedSessions() -> [StoredSession] {
        store.endedSessions()
    }

    // MARK: - The keepers

    // Takes each keeper that is new in the run folder. A session from the haven tool arrives this
    // way. It also ends each session of the state that has no keeper anymore.
    func refresh(now: Date = .now) throws {
        let sockets = keeperSockets()
        ending.formIntersection(sockets)
        silentUntil = silentUntil.filter { sockets.contains($0.key) && $0.value > now }

        var found: [KeeperConnection] = []
        var gone: Set<SessionID> = []
        for id in sockets where watchers[id] == nil && !ending.contains(id) && silentUntil[id] == nil {
            switch keeper(of: id) {
            case .connected(let connection):
                found.append(connection)
            case .gone:
                gone.insert(id)
                removeOldSocket(of: id, now: now)
            case .notReady:
                continue
            case .silent:
                silentUntil[id] = now.addingTimeInterval(Self.waitAfterNoAnswer)
            }
        }

        for connection in found.sorted(by: { $0.session.startedAt < $1.session.startedAt }) {
            try take(connection, now: now)
        }

        let withoutKeeper = store.state.sessions.map(\.id).filter { watchers[$0] == nil && (gone.contains($0) || !sockets.contains($0)) }
        for id in withoutKeeper {
            try end(id, exit: nil, now: now)
        }
    }

    var descriptors: [Int32] {
        watchers.values.map(\.connection.descriptor) + removedSessions.values.map(\.descriptor)
    }

    // Writes the changes that waited, such as a new title. The loop of the daemon calls this each
    // second and at its stop.
    func save() throws {
        try store.saveIfNeeded()
    }

    // The loop of the daemon calls this when poll says that a descriptor of `descriptors` is readable.
    func readable(_ descriptor: Int32, now: Date = .now) throws {
        if let (id, connection) = removedSessions.first(where: { $0.value.descriptor == descriptor }) {
            // The engine ignores each message of this keeper, also `program exit`. Only the close
            // of the connection matters.
            if (try? connection.receiveAvailable()) == nil {
                removedSessions[id] = nil
            }
            return
        }
        guard let (id, watcher) = watchers.first(where: { $0.value.connection.descriptor == descriptor }) else {
            return
        }

        let messages: [WireMessage]
        do {
            messages = try watcher.connection.receiveAvailable()
        } catch {
            try end(id, exit: nil, now: now)
            return
        }
        try handle(messages, from: id, now: now)
    }

    // A keeper that offers its session counts too, also when a program removed its file.
    private func keeperSockets() -> Set<SessionID> {
        let files = (try? FileManager.default.contentsOfDirectory(at: paths.run, includingPropertiesForKeys: nil)) ?? []
        return Set(files.compactMap { paths.sessionID(ofSocket: $0) }).union(keepers.offered())
    }

    // A new connection to the keeper of a session, before the greeting.
    func openKeeper(_ id: SessionID) throws -> Int32 {
        try keepers.open(id)
    }

    private func keeper(of id: SessionID) -> Keeper {
        do {
            return .connected(try KeeperConnection.open(on: try openKeeper(id), hello: Hello(kind: .watcher), timeout: Self.keeperWait))
        } catch let error as SystemError where error.code == ECONNREFUSED || error.code == ENOENT {
            return .gone
        } catch let error as SystemError where error.code == EAGAIN {
            return .notReady
        } catch {
            return .silent
        }
    }

    // A socket file stays behind when a keeper is killed. A new keeper also refuses a connection
    // for a moment at its start, so only a file that is not new goes.
    private func removeOldSocket(of id: SessionID, now: Date) {
        let path = paths.socket(for: id).path(percentEncoded: false)
        guard let made = (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date else {
            return
        }
        if now.timeIntervalSince(made) > Self.deadSocketAge {
            unlink(path)
        }
    }

    private func take(_ connection: KeeperConnection, now: Date) throws {
        let info = connection.session
        // The loop must never wait in a read. So a read gives nothing back when there is nothing to read.
        try Descriptor.setNonBlocking(connection.descriptor)

        // The history is a file. Only a session that goes next to a different session needs it.
        let endedInTheLists = info.nextTo == nil ? [] : endedSessionsInTheLists()
        var projectWithANewOrder: UUID?
        try store.update { state in
            if !state.sessions.contains(where: { $0.id == info.id }) {
                let place = state.place(ofAToolSessionIn: info.workingDirectory, nextTo: info.nextTo, ended: endedInTheLists)
                var session = StoredSession(
                    id: info.id,
                    project: place.project,
                    program: SessionProgram(ofCommand: info.command),
                    command: StoredSession.shortened(info.command),
                    folder: info.workingDirectory,
                    startedAt: info.startedAt
                )
                // The user gave this name to the haven tool, so it is a name of the user.
                let name = PlainText.name(info.name ?? "", longest: SessionSummary.longestName)
                if !name.isEmpty {
                    session.rename(to: name)
                }
                projectWithANewOrder = try state.addToolSession(session, at: place, ended: endedInTheLists)
            }
            try state.changeSession(info.id) { $0.setTitle(info.title) }
        }
        watchers[info.id] = Watcher(connection: connection, info: info)
        silentUntil[info.id] = nil
        // The tool of the session can have left while the daemon did not run.
        try becomeATerminal(info.id, whenTheShellRunsIn: info)
        giveTheStartText(to: connection)
        // The order comes first. A client then shows the new session at its place at once, and
        // not at the end of its project for a moment.
        if let projectWithANewOrder {
            changed(.projectChanged(projectWithANewOrder))
        }
        changed(.sessionChanged(info.id))

        try handle(connection.takeBufferedMessages(), from: info.id, now: now)
    }

    private func handle(_ messages: [WireMessage], from id: SessionID, now: Date) throws {
        for message in messages {
            switch message {
            case .info(let info):
                let startsToShowWork = info.activity == .working && watchers[id]?.info.activity != .working
                watchers[id]?.info = info
                if startsToShowWork {
                    theTerminalShowsWork(in: id, now: now)
                }
                try becomeATerminal(id, whenTheShellRunsIn: info)
                // A title can change many times in a second. So the file gets it at the next save.
                try store.update(savingLater: true) { try $0.changeSession(id) { $0.setTitle(info.title) } }
                changed(.sessionChanged(id))
            case .programExit(let exit):
                ending.insert(id)
                try end(id, exit: exit, now: now)
                return
            default:
                break
            }
        }
    }

    // A session of an AI tool keeps a terminal after its tool. When the tool ends with no error,
    // the keeper starts the login shell of the user in its place and reports an empty command.
    // From that moment the session is a terminal session, as a terminal session in which the
    // user started the tool and left it: each client shows it as a terminal, and it ends as a
    // terminal. The keeper sees the end of the program that it started, so this needs no report
    // of the tool. The conversation stays known. A tool that starts in the terminal again
    // reports its start, as in each terminal session.
    private func becomeATerminal(_ id: SessionID, whenTheShellRunsIn info: SessionInfo) throws {
        guard info.command.isEmpty, let stored = store.state.sessions.first(where: { $0.id == id }), !stored.command.isEmpty else {
            return
        }
        try store.update { state in
            try state.changeSession(id) { session in
                session.program = .terminal
                session.command = []
                session.tool = nil
                session.toolProcess = nil
                session.toolOfTheProgram = nil
            }
        }
        // A text that the keeper did not get yet was for the tool.
        forgetTheStartText(of: id)
        reported[id]?.activity = nil
    }

    private func end(_ id: SessionID, exit: ProgramExit?, now: Date) throws {
        watchers[id] = nil
        forgetTheStartText(of: id)
        let toolAtTheEnd = Self.toolAtTheEnd(reported[id]?.toolThatLeft, exit: exit, now: now)
        let ended = try store.endSession(id, at: now, exit: exit, toolAtTheEnd: toolAtTheEnd)
        // After an error of the store the session is still there. It then keeps what its tool
        // reported for the next try.
        reported[id] = nil
        guard let ended else {
            changed(.sessionsRemoved([id]))
            return
        }
        changed(.sessionEnded(ended))
    }

    // A session can end because its tool left: the tool is the program of the session. A tool
    // can also leave because Haven ends the session. In the two cases the tool leaves a moment
    // before the end starts, or after it. Such a tool is the tool of the session at its end. A
    // tool that left earlier is not.
    private static func toolAtTheEnd(_ left: (id: String, at: Date)?, exit: ProgramExit?, now: Date) -> String? {
        guard let left else {
            return nil
        }
        // An end on request starts with the request. Each other end starts when the program stops.
        let sinceTheStartOfTheEnd = exit?.requested == true ? exit?.secondsSinceRequest ?? longestEndOnRequest : 0
        let earliest = now.addingTimeInterval(-sinceTheStartOfTheEnd - toolLeavesWithTheSession)
        return left.at >= earliest ? left.id : nil
    }

    // MARK: - Sessions

    // The text is the text of a template of Portal, or what the haven tool or an AI tool gave. For a
    // terminal, the keeper types it when the shell is ready, and then the Enter key. An AI tool
    // starts with it as its prompt, see `commandWithAPrompt`.
    // A group that a different device removed a moment before does not stop the start: the session
    // then starts directly in the project.
    @discardableResult
    func startSession(project: UUID, group: UUID? = nil, program: SessionProgram, tool: String? = nil, size: TerminalSize, text: String? = nil, now: Date = .now) throws -> SessionID {
        guard let project = store.state.projects.first(where: { $0.id == project }) else {
            throw StateError.projectNotFound
        }
        let group = project.group(group)?.id
        guard HavenState.isFolder(project.folder) else {
            throw StateError.noFolder(at: project.folder)
        }
        let startText = try Self.startText(text)

        let sessionEnvironment = SessionEnvironment.make(from: environment, terminfoFolder: terminfoFolder)
        let shell = sessionEnvironment["SHELL"] ?? SessionEnvironment.fallbackShell
        let adapter = try program == .other ? adapter(toStart: tool) : nil
        let lineWithAPrompt = adapter?.startWithAPrompt
        let withAPrompt = startText == nil
            ? nil
            : lineWithAPrompt.map { LoginShellCommand.makeWithThePromptInEachShell($0, shell: shell) } ?? program.commandWithAPrompt(shell: shell)
        guard let command = withAPrompt ?? adapter.map({ LoginShellCommand.make($0.program, shell: shell) }) ?? program.command(shell: shell) else {
            throw EngineError.cannotStartProgram
        }

        let id = SessionID.random()
        // A session of an AI tool keeps a terminal after its tool, see `becomeATerminal`.
        let request = LaunchRequest(
            id: id,
            name: nil,
            command: command,
            prompt: withAPrompt == nil ? nil : startText.map { SessionProgram.argument(forPrompt: adapter?.promptWithoutSlashCommands($0) ?? $0) },
            workingDirectory: project.folder,
            size: size,
            environment: sessionEnvironment,
            shellAfterTheCommand: program != .terminal
        )
        try KeeperLauncher.launch(request, paths: paths)

        do {
            try store.update { state in
                var session = StoredSession(id: id, project: project.id, program: program, command: command, folder: project.folder, startedAt: now)
                session.group = group
                session.toolOfTheProgram = adapter?.id
                state.addSession(session)
            }
        } catch {
            stopKeeperWithoutASession(id)
            throw error
        }
        if let startText, withAPrompt == nil {
            startTexts[id] = program == .terminal ? startText : SessionProgram.argument(forPrompt: startText)
            if program != .terminal {
                waitForTheirTool.insert(id)
            }
        }
        guard case .connected(let connection) = keeper(of: id) else {
            changed(.sessionChanged(id))
            return id
        }
        try take(connection, now: now)
        return id
    }

    // Haven starts a tool of an adapter only while its switch is on. So a template or an AI tool cannot
    // start a tool that the user did not turn on.
    private func adapter(toStart tool: String?) throws -> AdapterDefinition {
        guard let adapter = adapters.first(where: { $0.id == tool && $0.startWithAPrompt != nil }) else {
            throw EngineError.cannotStartProgram
        }
        guard tools.contains(where: { $0.id == adapter.id }) else {
            throw EngineError.toolIsOff(adapter.name)
        }
        return adapter
    }

    // The text as the keeper types it: with no control character and no empty line at its end,
    // because the Enter key follows. Nil when nothing is left to type.
    private static func startText(_ text: String?) throws -> String? {
        guard let text else {
            return nil
        }
        var cleaned = TemplateText.cleaned(text)
        while let last = cleaned.last, last.isWhitespace {
            cleaned.removeLast()
        }
        guard cleaned.utf8.count <= longestStartText else {
            throw EngineError.startTextTooLong
        }
        return cleaned.isEmpty ? nil : cleaned
    }

    // In bytes, as the keeper counts. A text of a template with a long value for each of its 20
    // variables fits: 30,000 characters of 4 bytes. A text that has one mark many times can be
    // longer. Portal then shows the reason of this refusal. The keeper takes twice this length,
    // so it never drops a text that the engine accepted.
    static let longestStartText = 128 * 1024

    // The keeper types the text, because it sees the output of the program and has the clock
    // for the wait. A text that the keeper did not get stays for its next connection.
    private func giveTheStartText(to connection: KeeperConnection) {
        let id = connection.session.id
        if let text = startTexts[id], (try? connection.send(.startText(Array(text.utf8)))) != nil {
            startTexts[id] = nil
        }
        tellTheKeeperThatTheToolStarted(id)
    }

    // The keeper gets the report after the text. A report that the keeper did not get stays
    // for its next connection.
    private func tellTheKeeperThatTheToolStarted(_ id: SessionID) {
        guard toolStarted.contains(id), startTexts[id] == nil, let connection = watchers[id]?.connection else {
            return
        }
        guard (try? connection.send(.programIsReady)) != nil else {
            return
        }
        toolStarted.remove(id)
        waitForTheirTool.remove(id)
    }

    private func forgetTheStartText(of id: SessionID) {
        startTexts[id] = nil
        waitForTheirTool.remove(id)
        toolStarted.remove(id)
    }

    // The session ends in the store when the keeper reports the end of the program.
    func endSession(_ id: SessionID) throws {
        guard store.state.sessions.contains(where: { $0.id == id }) else {
            throw StateError.sessionNotFound
        }
        guard let watcher = watchers[id] else {
            throw EngineError.noConnection
        }

        do {
            try watcher.connection.send(.endProgram)
        } catch {
            throw EngineError.noConnection
        }
    }

    func renameSession(_ id: SessionID, to name: String) throws {
        let name = PlainText.name(name, longest: SessionSummary.longestName)
        guard !name.isEmpty else {
            throw EngineError.emptySessionName
        }

        try store.update { try $0.changeSession(id) { $0.rename(to: name) } }
        changed(.sessionChanged(id))
    }

    func letTheProgramChangeTheName(of id: SessionID, _ allowed: Bool) throws {
        try store.update { try $0.changeSession(id) { $0.letTheProgramChangeTheName(allowed) } }
        changed(.sessionChanged(id))
    }

    // MARK: - Reports of an AI tool

    // What the command `haven report` sends for an extension of an AI tool. Two reports can
    // arrive in the wrong order. So a report that is older than the last one changes nothing.
    func report(_ report: SessionReport, table: () -> ProcessTable = { .current() }, now: Date = .now) throws {
        if let background = try Self.value(report.background, limit: ReportLimits.conversation) {
            try take(report, from: background, table: table, now: now)
            return
        }
        guard let id = report.session else {
            throw StateError.sessionNotFound
        }
        // A session from the haven tool arrives with the next look at the run folder. A tool that
        // is the program of such a session can report before that look. A session that the user
        // removed keeps its socket for a moment, and it is no new session.
        let isKnown = store.state.sessions.contains { $0.id == id }
        if !isKnown, !ending.contains(id), removedSessions[id] == nil, keeperSockets().contains(id) {
            // The loop of the daemon looks again each second. So a look that fails here is no
            // reason to refuse the report with a different message.
            try? refresh(now: now)
        }
        guard let stored = store.state.sessions.first(where: { $0.id == id }) else {
            throw StateError.sessionNotFound
        }
        // A tool that reports its start reads the keyboard. This holds for a late report too.
        if report.state == .started, waitForTheirTool.contains(id) {
            toolStarted.insert(id)
            tellTheKeeperThatTheToolStarted(id)
        }
        // A clock that is ahead must not make each later report an old report.
        let event = min(report.at, now)
        let isOld = (reported[id]?.lastEvent).map { event < $0 } ?? false
        // A tool that starts with a prompt reports its start and its work at almost the same
        // moment. The report of the start has more to read, so it can arrive last. It then still
        // gives the conversation, when the session has none.
        let isLateStart = isOld && report.state == .started && stored.conversation == nil
        if isOld, !isLateStart {
            return
        }
        guard !asksWhatTheUserAnswered(report, in: id, at: event) else {
            return
        }

        let tool = try Self.value(report.tool, limit: ReportLimits.tool)
        let conversation = try Self.value(report.conversation, limit: ReportLimits.conversation)
        let conversationFile = try Self.value(report.conversationFile, limit: ReportLimits.conversationFile)

        var session = stored
        if let process = report.process, process != stored.toolProcess {
            let table = table()
            let processes = programProcesses(of: id, in: table)
            // A session shows one tool. A second tool can run in it, for example a tool that the
            // first tool started. Its `ended` must not take away the first tool, which still runs.
            // Without the processes of the session, nothing tells that the first tool is gone.
            if let first = stored.toolProcess, processes.isEmpty || processes.contains(first) {
                return
            }
            // A report can arrive after its tool crashed. Such a report must not give the session
            // a tool that nothing takes away again.
            if report.state != .ended, !processes.isEmpty, !table.contains(process) {
                return
            }
            // A process that runs outside the session says nothing about the tool. A tool in a
            // terminal multiplexer has such a process.
            session.toolProcess = processes.contains(process) ? process : nil
        }
        var activity = reported[id]?.activity
        var toolThatLeft = reported[id]?.toolThatLeft

        session.tool = tool ?? session.tool
        if let conversation {
            // A later report of the same conversation can leave out the file.
            let knownFile = conversation == stored.conversation?.id ? stored.conversation?.file : nil
            session.conversation = StoredConversation(tool: session.tool, id: conversation, file: conversationFile ?? knownFile)
        }

        switch report.state {
        case .started:
            // A tool reports `started` again for the same conversation, for example after it made
            // the conversation shorter. It then still does what it did. A new conversation waits
            // for its first prompt. A tool that already works on that prompt keeps its work: its
            // report of the work arrived before this report of its start.
            let isNewConversation = conversation == nil || conversation != stored.conversation?.id
            let worksOnTheFirstPrompt = activity?.activity == .working && report.process != nil && report.process == stored.toolProcess
            if isNewConversation, !isLateStart, !worksOnTheFirstPrompt {
                activity = nil
            }
            if conversation == nil, !isLateStart {
                session.conversation = nil
            }
            // After a move, the tool in the session only shows the conversation. So a tool that
            // starts there has a conversation of its own again.
            if !isLateStart {
                session.background = nil
            }
        case .working:
            activity = ToolActivity(activity: .working)
        case .needsInput:
            activity = ToolActivity(activity: .needsInput, text: SessionReport.cardText(report.text))
        case .done:
            activity = ToolActivity(activity: .done)
        case .ended:
            // The session can have lost its tool already, for example because the process of the
            // tool is gone. The tool that left then stays known.
            toolThatLeft = session.tool.map { ($0, event) } ?? toolThatLeft
            session.tool = nil
            session.toolProcess = nil
            activity = nil
        }
        if session.tool != nil {
            toolThatLeft = nil
        }
        try keep(session, insteadOf: stored, activity: activity, toolThatLeft: toolThatLeft, event: event)
    }

    // The report of a question can arrive after the terminal showed the answer to it.
    private func asksWhatTheUserAnswered(_ report: SessionReport, in id: SessionID, at event: Date) -> Bool {
        guard report.state == .needsInput, let answered = reported[id]?.answered else {
            return false
        }
        return event < answered.at && SessionReport.cardText(report.text) == answered.text
    }

    private func keep(_ session: StoredSession, insteadOf stored: StoredSession, activity: ToolActivity?, toolThatLeft: (id: String, at: Date)?, event: Date) throws {
        let id = stored.id
        if session != stored {
            try store.update { try $0.changeSession(id) { $0 = session } }
        }
        let clientsSeeAChange = session.tool != stored.tool || session.background?.id != stored.background?.id || activity != reported[id]?.activity
        reported[id] = Reported(
            lastEvent: max(event, reported[id]?.lastEvent ?? event),
            activity: activity,
            toolThatLeft: toolThatLeft,
            answered: reported[id]?.answered
        )
        if clientsSeeAChange {
            changed(.sessionChanged(id))
        }
    }

    // MARK: - A conversation in the background

    // Claude Code can move its conversation to a process outside the session. The tool in the
    // session then only shows the conversation and reports nothing about it. So these reports give
    // the state of the session, as long as that tool runs.
    private func take(_ report: SessionReport, from background: String, table: () -> ProcessTable, now: Date) throws {
        let tool = try Self.value(report.tool, limit: ReportLimits.tool)
        let movedFrom = try Self.value(report.movedFrom, limit: ReportLimits.conversation)
        let conversation = try Self.value(report.conversation, limit: ReportLimits.conversation)
        let conversationFile = try Self.value(report.conversationFile, limit: ReportLimits.conversationFile)
        guard let stored = session(of: background, movedFrom: movedFrom) else {
            throw StateError.sessionNotFound
        }

        let id = stored.id
        let isKnown = stored.background?.id == background
        let known = isKnown ? stored.background?.process : nil
        if let process = report.process, process != known {
            let table = table()
            // The conversation can start the same tool for a task, for example `claude -p`. That tool
            // has the same job, and its reports say nothing about the conversation.
            if let known, table.parents.isEmpty || table.contains(known) {
                return
            }
            // A report can arrive after its process crashed.
            guard report.state != .ended, table.parents.isEmpty || table.contains(process) else {
                return
            }
        }

        var session = stored
        session.background = StoredBackground(id: background, process: report.state == .ended ? nil : report.process ?? known)
        var activity = reported[id]?.activity
        let event = min(report.at, now)
        // An old report still tells where the conversation runs.
        let isOld = (reported[id]?.lastEvent).map { event < $0 } ?? false
        guard !isOld, !asksWhatTheUserAnswered(report, in: id, at: event) else {
            try keep(session, insteadOf: stored, activity: activity, toolThatLeft: reported[id]?.toolThatLeft, event: event)
            return
        }

        let isNewConversation = conversation != nil && conversation != stored.conversation?.id
        if let conversation {
            let knownFile = isNewConversation ? nil : stored.conversation?.file
            session.conversation = StoredConversation(tool: tool ?? stored.conversation?.tool, id: conversation, file: conversationFile ?? knownFile)
        }

        switch report.state {
        case .started:
            // The start directly after the move changes nothing: a conversation that worked still
            // works. A new conversation in the background waits for its first prompt.
            if isKnown, isNewConversation {
                activity = nil
            }
        case .working:
            activity = ToolActivity(activity: .working)
        case .needsInput:
            activity = ToolActivity(activity: .needsInput, text: SessionReport.cardText(report.text))
        case .done:
            activity = ToolActivity(activity: .done)
        case .ended:
            activity = Self.activityAfterTheEndInTheBackground(activity)
        }
        try keep(session, insteadOf: stored, activity: activity, toolThatLeft: reported[id]?.toolThatLeft, event: event)
    }

    // Claude Code stops the process of a conversation that is done for some time, and starts it again
    // for the next prompt. So such a conversation stays done.
    private static func activityAfterTheEndInTheBackground(_ activity: ToolActivity?) -> ToolActivity? {
        activity?.activity == .done ? activity : nil
    }

    // Only a session whose tool still runs shows the conversation. Claude Code tells only for a short
    // time where the conversation came from. So Haven keeps the id of the background.
    private func session(of background: String, movedFrom conversation: String?) -> StoredSession? {
        let sessions = store.state.sessions.filter { ($0.tool ?? $0.toolOfTheProgram) != nil }
        if let known = sessions.first(where: { $0.background?.id == background }) {
            return known
        }
        guard let conversation else {
            return nil
        }
        return sessions.first { $0.conversation?.id == conversation }
    }

    // A process in the background that crashes cannot report `ended`.
    private func removeBackgroundProcessesThatAreGone(_ table: ProcessTable) throws {
        guard !table.parents.isEmpty else {
            return
        }
        for session in store.state.sessions {
            guard let process = session.background?.process, !table.contains(process) else {
                continue
            }
            try store.update { try $0.changeSession(session.id) { $0.background?.process = nil } }
            let activity = reported[session.id]?.activity
            let left = Self.activityAfterTheEndInTheBackground(activity)
            guard left != activity else {
                continue
            }
            reported[session.id]?.activity = left
            changed(.sessionChanged(session.id))
        }
    }

    // MARK: - The tool of a session

    // A tool reports its question at once. It can be late with the answer of the user: Claude Code
    // reports again when the action that the user allowed is done, and that can take minutes. The
    // progress mark of the terminal comes at once. So a tool that waited for the user works again
    // when its terminal starts to show work. This is the only terminal signal that counts while a
    // tool reports.
    private func theTerminalShowsWork(in id: SessionID, now: Date) {
        guard let question = reported[id]?.activity, question.activity == .needsInput else {
            return
        }
        reported[id]?.activity = ToolActivity(activity: .working)
        reported[id]?.answered = (question.text, now)
    }

    // An AI tool that crashes cannot report `ended`. A report can also get lost. So a session
    // loses its tool when the process of that tool is gone. The loop of the daemon calls this
    // each second.
    func removeToolsThatAreGone(table: () -> ProcessTable = { .current() }, now: Date = .now) throws {
        let sessions = store.state.sessions.filter { ($0.toolProcess ?? $0.background?.process) != nil && watchers[$0.id] != nil }
        guard !sessions.isEmpty else {
            return
        }

        let table = table()
        try removeBackgroundProcessesThatAreGone(table)
        for session in sessions {
            guard let process = session.toolProcess, let program = watchers[session.id]?.info.programProcess else {
                continue
            }
            // Without the program of the session, the list of macOS says nothing about its tool.
            guard table.contains(program), !table.family(of: program).contains(process) else {
                continue
            }

            try store.update { state in
                try state.changeSession(session.id) { stored in
                    stored.tool = nil
                    stored.toolProcess = nil
                }
            }
            reported[session.id] = Reported(
                lastEvent: reported[session.id]?.lastEvent ?? .distantPast,
                activity: nil,
                toolThatLeft: session.tool.map { ($0, now) }
            )
            changed(.sessionChanged(session.id))
        }
    }

    // The program of a session and each process that descends from it. Empty when the daemon has
    // no connection to the keeper of the session.
    private func programProcesses(of id: SessionID, in table: ProcessTable) -> [pid_t] {
        guard let program = watchers[id]?.info.programProcess else {
            return []
        }
        return table.family(of: program)
    }

    // Nil for no value. A part of an id is a wrong id. So a value that is too long is refused
    // and not cut.
    private static func value(_ text: String?, limit: Int) throws -> String? {
        guard let text, !text.isEmpty else {
            return nil
        }
        guard text.utf8.count <= limit else {
            throw EngineError.reportTooLong
        }
        return text
    }

    // An ended session stays for 30 days. After that it stays while the file of its conversation
    // exists, because its tool can then still open the conversation (decision of 2026-12-05).
    func removeOldEndedSessions(now: Date = .now) throws {
        let removed = try store.removeEndedSessions { session in
            guard let endedAt = session.endedAt, now.timeIntervalSince(endedAt) > Self.endedSessionAge else {
                return false
            }
            return !(session.conversation?.file.map(Self.canBeAFile) ?? false)
        }
        if !removed.isEmpty {
            changed(.sessionsRemoved(removed.map(\.id)))
        }
    }

    // MARK: - Continue session

    // True when Haven can start the tool of an ended session again with its conversation. The
    // session must be a session of an AI tool at its end: a terminal in which a tool ran earlier
    // has nothing to continue. A conversation file that is gone means that the tool deleted the
    // conversation. Haven looks only if the file exists and never reads it.
    func canContinue(_ session: StoredSession) -> Bool {
        continuation(of: session) != nil
    }

    private func continuation(of session: StoredSession) -> (adapter: AdapterDefinition, command: String)? {
        guard session.isEnded, SessionSummary(session, live: nil).isOfAnAITool, let conversation = session.conversation else {
            return nil
        }
        guard let adapter = adapters.first(where: { $0.id == conversation.tool }), let command = adapter.continueCommand(forConversation: conversation.id) else {
            return nil
        }
        if let file = conversation.file, !Self.canBeAFile(file) {
            return nil
        }
        return (adapter, command)
    }

    // A program in a session gives this path. A folder is no file of a conversation: a path such
    // as `/` would keep an ended session for ever. True also when the disk does not answer, so no
    // session leaves the history because of a slow disk.
    private static func canBeAFile(_ path: String) -> Bool {
        DiskLook.answer(for: path) { GivenFolder.isFile(path) } ?? true
    }

    // Starts the tool of an ended session again with its conversation, in the folder of that
    // session. The new session takes the place of the ended one: it has the same project and the
    // same names, and the ended session leaves the history. The tool starts through the login
    // shell of the user, as a new session of Claude Code does.
    @discardableResult
    func continueSession(_ id: SessionID, size: TerminalSize, now: Date = .now) throws -> SessionID {
        guard !store.state.sessions.contains(where: { $0.id == id }) else {
            throw EngineError.sessionRuns
        }
        guard let ended = store.endedSessions().first(where: { $0.id == id }) else {
            throw StateError.sessionNotFound
        }
        guard let (adapter, text) = continuation(of: ended) else {
            throw EngineError.cannotContinue
        }
        guard HavenState.isFolder(ended.folder) else {
            throw StateError.noFolder(at: ended.folder)
        }

        let sessionEnvironment = SessionEnvironment.make(from: environment, terminfoFolder: terminfoFolder)
        let shell = sessionEnvironment["SHELL"] ?? SessionEnvironment.fallbackShell
        let command = LoginShellCommand.make(text, shell: shell)
        let new = SessionID.random()
        let request = LaunchRequest(
            id: new,
            name: nil,
            command: command,
            workingDirectory: ended.folder,
            size: size,
            environment: sessionEnvironment,
            shellAfterTheCommand: true
        )
        try KeeperLauncher.launch(request, paths: paths)

        // The state gets the new session and the history loses the ended one, or neither. With
        // the two, a second request would start a second tool for the same conversation.
        let project: UUID
        do {
            project = try store.update { state in
                var session = ended.continued(as: new, tool: adapter.id, program: SessionProgram(ofCommand: [adapter.program]), command: command, at: now)
                if !state.projects.contains(where: { $0.id == session.project }) {
                    session.project = state.project(forFolder: session.folder).id
                }
                if state.group(session.group, in: session.project) == nil {
                    session.group = nil
                }
                state.addSession(session)
                return session.project
            }
            do {
                try store.removeEndedSessions { $0.id == id }
            } catch {
                try? store.update { $0.sessions.removeAll { $0.id == new } }
                throw error
            }
        } catch {
            stopKeeperWithoutASession(new)
            throw error
        }

        // A client gets the new session before the ended one leaves. So its view of the ended
        // session can go to the new session without an empty moment between the two. The two
        // stores are correct now. So after an error here, the next look at the run folder takes
        // the keeper.
        var clientsKnowTheNewSession = false
        if case .connected(let connection) = keeper(of: new) {
            clientsKnowTheNewSession = (try? take(connection, now: now)) != nil
        }
        if !clientsKnowTheNewSession {
            changed(.sessionChanged(new))
        }
        // The new session has the place of the ended one in the order of its project.
        changed(.projectChanged(project))
        changed(.sessionsRemoved([id]))
        return new
    }

    // A keeper runs and the state file did not take its session. Without this, the next look at
    // the run folder takes the keeper as a session that the user started with the haven tool.
    // A keeper that does not get the request is taken that way, so the user can still end it.
    private func stopKeeperWithoutASession(_ id: SessionID) {
        // The keeper has nothing to send to a new control client. So it reads this request, also
        // when the connection closes directly after it.
        guard let control = try? KeeperConnection.open(on: try openKeeper(id), hello: Hello(kind: .control), timeout: Self.keeperWait) else {
            return
        }
        guard (try? control.send(.endProgram)) != nil else {
            return
        }
        ending.insert(id)
    }

    // Only an ended session can be closed. A session that runs must end first.
    func closeSession(_ id: SessionID, now: Date = .now) throws {
        guard !store.state.sessions.contains(where: { $0.id == id }) else {
            throw EngineError.sessionRuns
        }
        guard let closed = try store.closeEndedSession(id, at: now) else {
            changed(.sessionsRemoved([id]))
            return
        }
        changed(.sessionEnded(closed))
    }

    // True when the shell of a session holds a program that its end would stop, for example
    // `npm run dev`, a program in the background or an editor after Ctrl+Z.
    func programRuns(in id: SessionID, table: ProcessTable = .current()) throws -> Bool {
        guard let info = watchers[id]?.info else {
            throw EngineError.noConnection
        }
        return table.holdsAProgram(info.programProcess)
    }

    // MARK: - The Haven

    func renameHaven(to name: String) throws {
        try store.update { try $0.renameHaven(to: name) }
        changed(.havenChanged)
    }

    func changeSettings(to settings: HavenSettings) throws {
        try store.update { $0.settings = settings }
    }

    func changeColorsAndFont(to colorsAndFont: ColorsAndFont) throws {
        guard colorsAndFont != store.state.colorsAndFont else {
            return
        }
        try store.update { $0.colorsAndFont = colorsAndFont }
        changed(.colorsAndFontChanged)
    }

    // MARK: - Devices

    func addDevice(name: String, kind: DeviceKind, publicKey: NoisePublicKey, now: Date = .now) throws -> StoredDevice {
        let replaced = store.state.device(withKey: publicKey)
        let device = try store.update { $0.addDevice(name: name, kind: kind, publicKey: publicKey, at: now) }
        if let replaced {
            changed(.deviceRemoved(replaced.id))
        }
        changed(.deviceChanged(device.id))
        return device
    }

    func removeDevice(_ id: UUID) throws {
        try store.update { try $0.removeDevice(id) }
        changed(.deviceRemoved(id))
    }

    // The server tells the clients about the people and about what they can see: see `Sharing`.
    func addPerson(name: String, kind: DeviceKind, publicKey: NoisePublicKey, now: Date = .now) throws -> StoredDevice {
        let replaced = store.state.device(withKey: publicKey)
        let person = try store.update { $0.addPerson(name: name, kind: kind, publicKey: publicKey, at: now) }
        if let replaced {
            changed(.deviceRemoved(replaced.id))
        }
        return person
    }

    func removePerson(_ id: UUID) throws {
        try store.update { try $0.removePerson(id) }
    }

    func personLeft(_ id: UUID, now: Date = .now) throws {
        try store.update(savingLater: true) { $0.personWasSeen(id, at: now) }
    }

    func blockLocalPortal(_ isBlocked: Bool) throws {
        try store.update { $0.blocksLocalPortal = isBlocked }
    }

    // The last connection of the device closed. The time can wait for the next save.
    func deviceLeft(_ id: UUID, now: Date = .now) throws {
        try store.update(savingLater: true) { $0.deviceWasSeen(id, at: now) }
        changed(.deviceChanged(id))
    }

    func keepsTheMacAwake(table: () -> ProcessTable = { .current() }) -> Bool {
        switch store.state.settings.awakeTime {
        case .always: true
        case .whileBusy: aSessionWorks(table: table)
        case .never: false
        }
    }

    // A session of Claude Code and a program from the haven tool always work. A terminal works while
    // its shell holds a program, for example a long build. A terminal that shows only its prompt
    // does not work.
    private func aSessionWorks(table: () -> ProcessTable) -> Bool {
        let sessions = store.state.sessions
        guard sessions.allSatisfy({ $0.program == .terminal }) else {
            return true
        }

        let shells = sessions.compactMap { watchers[$0.id]?.info.programProcess }
        guard !shells.isEmpty else {
            return false
        }
        let table = table()
        return shells.contains { table.family(of: $0).count > 1 }
    }

    // MARK: - Projects

    @discardableResult
    func addProject(name: String, folder: String) throws -> Project {
        let project = try store.update { try $0.addProject(name: name, folder: folder) }
        changed(.projectChanged(project.id))
        return project
    }

    func renameProject(_ id: UUID, to name: String) throws {
        try store.update { try $0.renameProject(id, to: name) }
        changed(.projectChanged(id))
    }

    func orderProjects(_ order: [UUID]) throws {
        let before = store.state.projects.map(\.id)
        try store.update { $0.orderProjects(order) }
        if store.state.projects.map(\.id) != before {
            changed(.projectOrderChanged)
        }
    }

    // The sessions of the project leave the state at once and do not go to the history. Each
    // keeper gets `end program`. The `program exit` that arrives later is ignored.
    func removeProject(_ id: UUID) throws {
        let templates = store.state.templates
        let running = try store.update { state in
            let sessions = try state.removeProject(id)
            state.sessions.removeAll { $0.project == id }
            return sessions.map(\.id)
        }
        for session in running {
            ending.insert(session)
            reported[session] = nil
            forgetTheStartText(of: session)
            askToEnd(session)
        }
        let ended = try store.removeEndedSessions { $0.project == id }.map(\.id)

        if !running.isEmpty || !ended.isEmpty {
            changed(.sessionsRemoved(running + ended))
        }
        changed(.projectRemoved(id))
        // A template with this project as its fixed project asks for the project from now on.
        if store.state.templates != templates {
            changed(.templatesChanged)
        }
    }

    // MARK: - Groups

    @discardableResult
    func addGroup(to project: UUID, name: String, before: ProjectItem? = nil) throws -> ProjectGroup {
        let listed = endedSessionsInTheLists()
        let group = try store.update { try $0.addGroup(to: project, name: name, before: before, ended: listed) }
        changed(.projectChanged(project))
        return group
    }

    // A group moves with its sessions, because a list shows them below their group.
    func moveGroup(_ id: UUID, before: ProjectItem?) throws {
        let listed = endedSessionsInTheLists()
        let project = try store.update { try $0.moveGroup(id, before: before, ended: listed) }
        changed(.projectChanged(project))
    }

    func renameGroup(_ id: UUID, to name: String) throws {
        let project = try store.update { try $0.renameGroup(id, to: name) }
        changed(.projectChanged(project))
    }

    // With `endsSessions`, each session of the group that runs ends as with "End session". A
    // session whose keeper Haven cannot reach does not stop the removal.
    func removeGroup(_ id: UUID, endsSessions: Bool) throws {
        let templates = store.state.templates
        let listed = endedSessionsInTheLists()
        let (project, sessions) = try store.update { try $0.removeGroup(id, ended: listed) }
        changed(.projectChanged(project))
        for session in sessions {
            changed(.sessionChanged(session))
        }
        if store.state.templates != templates {
            changed(.templatesChanged)
        }
        guard endsSessions else {
            return
        }
        for session in sessions {
            try? endSession(session)
        }
    }

    // A session that runs and an ended session can move. An ended session that the lists still
    // show also gets a place in the order of its new project. An ended session that only the
    // search finds has no place in an order.
    func moveSession(_ id: SessionID, to project: UUID, group: UUID?, before: SessionID?, beforeGroup: UUID? = nil) throws {
        let history = store.endedSessions()
        let listed = Self.inTheLists(history)
        let runs = store.state.sessions.contains { $0.id == id }

        let hasAPlaceInAnOrder = runs || listed.contains { $0.id == id }

        if !hasAPlaceInAnOrder {
            guard history.contains(where: { $0.id == id }) else {
                throw StateError.sessionNotFound
            }
            try store.state.index(ofPlace: project, group: group)
            changed(.sessionEnded(try store.moveEndedSession(id, to: project, group: group)))
            return
        }

        let projects = try store.update { try $0.moveSession(id, to: project, group: group, before: before, beforeGroup: beforeGroup, ended: listed) }
        let moved = runs ? nil : try store.moveEndedSession(id, to: project, group: group)
        for project in projects {
            changed(.projectChanged(project))
        }
        guard let moved else {
            changed(.sessionChanged(id))
            return
        }
        changed(.sessionEnded(moved))
    }

    // The ended sessions that the lists still show. Such a session has a place in an order.
    private static func inTheLists(_ ended: [StoredSession]) -> [StoredSession] {
        ended.filter { SessionSummary($0, live: nil).needsClose }
    }

    private func endedSessionsInTheLists() -> [StoredSession] {
        Self.inTheLists(store.endedSessions())
    }

    // MARK: - Templates

    func saveTemplate(_ template: Template) throws {
        try changeTemplates { try $0.saveTemplate(template) }
    }

    func removeTemplate(_ id: UUID) throws {
        try changeTemplates { $0.templates.remove(id) }
    }

    // With `first`, those templates come first in the order that the user set by hand.
    func orderTemplates(_ order: TemplateOrder, first: [UUID]? = nil) throws {
        try changeTemplates { state in
            state.templates.order = order
            if let first {
                state.templates.put(first: first)
            }
        }
    }

    private func changeTemplates(_ change: (inout HavenState) throws -> Void) throws {
        let earlier = store.state.templates
        try store.update(change)
        if store.state.templates != earlier {
            changed(.templatesChanged)
        }
    }

    private func askToEnd(_ id: SessionID) {
        guard let connection = watchers.removeValue(forKey: id)?.connection else {
            // The keeper has nothing to send to a new control client. So it reads this request,
            // also when the connection closes directly after it.
            let control = try? KeeperConnection.open(on: try openKeeper(id), hello: Hello(kind: .control), timeout: Self.keeperWait)
            try? control?.send(.endProgram)
            return
        }

        removedSessions[id] = connection
        try? connection.send(.endProgram)
    }

    // MARK: - Memory

    // The processes that count for the memory of a session: the keeper, the program and each
    // process that descends from the program.
    func processes(of id: SessionID, in table: ProcessTable = .current()) -> [pid_t] {
        guard let info = watchers[id]?.info else {
            return []
        }
        return [info.keeperProcess].filter(table.contains) + table.family(of: info.programProcess)
    }

    // The memory of a session in bytes. Nil when the daemon has no connection to its keeper.
    func memory(of id: SessionID, in table: ProcessTable = .current()) -> UInt64? {
        guard watchers[id] != nil else {
            return nil
        }
        return processes(of: id, in: table).reduce(0) { $0 + ProcessTable.footprint(of: $1) }
    }

    private func changed(_ change: HavenChange) {
        onChange?(change)
    }
}
