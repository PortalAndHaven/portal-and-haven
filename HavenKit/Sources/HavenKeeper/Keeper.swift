import Darwin
import Foundation
import HavenCore
import HavenScreen
import HavenWire

// The process of one session. One loop on one thread watches the program, the socket and the clients.
package final class Keeper {
    private enum Limits {
        static let readBufferSize = 64 * 1024
        static let readsPerTurn = 16
        // After the end of the program, a background job can still write. The keeper does not wait for it.
        static let lastReads = 256
        static let clients = 32
        static let viewers = 16
        // A client that has this much unsent output gets a fresh screen in place of the missed bytes.
        static let outboxBytes = 8 * 1024 * 1024
        // The longest wait for the program to finish a sequence before a client gets the screen.
        static let screenWait = Duration.milliseconds(250)
        static let hangupGrace = Duration.seconds(3)
        static let lastMessages = Duration.seconds(2)
        static let workerCheck = Duration.seconds(1)
        // The longest time that the login shell of a session takes for its start files.
        static let longestStartOfTheCommand = Duration.seconds(10)
        static let logAge: TimeInterval = 7 * 24 * 60 * 60
    }

    private static let focusGained = Array("\u{1B}[I".utf8)
    private static let focusLost = Array("\u{1B}[O".utf8)

    private let options: KeeperOptions
    private let paths: HavenPaths
    // Made at the start of the keeper. The app of the keeper can be gone or updated later, while the
    // session still runs.
    private let check: ClientCheck
    // Nil for a build without a team, and for a home folder of its own. The clients then use the socket.
    private let service: LocalServiceClient?
    private var olderHavend = OlderHavend()
    private let log: EventLog
    private let clock = ContinuousClock()
    private let startedAt = Date.now

    // The command of the program that runs now. Empty means the login shell of the user. It
    // starts as the command of the options. In a session that keeps a terminal after its program,
    // it is empty from the moment that the shell took the place of that program.
    private var command: [String]
    // How a client reaches this keeper.
    private enum Door {
        case socket(Int32)
        // havend passes each connection on, and macOS checked the program at its other side.
        case service(LocalServiceClient, Inbox<Int32>)

        var descriptor: Int32 {
            switch self {
            case .socket(let listener): listener
            case .service(_, let connections): connections.descriptor
            }
        }
    }

    private var door: Door?
    private var signalPipe: Int32 = -1
    private var program: ProgramTerminal?
    private var screen: ScreenCopy?
    private var clients: [KeeperClient] = []
    private var lastClientNumber = 0
    private var activeClient: KeeperClient?
    private var sessionSize: TerminalSize
    private var programSeesFocus = true
    private var endRequestedAt: ContinuousClock.Instant?
    private var killSent = false
    private var programExit: ProgramExit?
    private var signals = SignalActivity()
    private var title = SessionTitle()
    private var startText: StartText
    private var typing = TypingQueue()
    // The time of a clear of the output that a window asked for and that is not done yet. The
    // bytes of the clear can go into the output only between two sequences of the program.
    private var clearRequestedAt: ContinuousClock.Instant?
    // The program file that the keeper started for a session with a command. A session of an AI
    // tool starts through the login shell of the user. The tool reads the keyboard only after
    // that shell read its start files.
    private var programFileAtTheStart: String?
    private var programStartedAt: ContinuousClock.Instant?
    // What tells the keeper that the program of the command runs, and not the login shell.
    private enum ProgramSign: Equatable {
        case none
        // A different process group than the shell has the keyboard. This sign holds only while
        // that group keeps the keyboard.
        case hasTheKeyboard(pid_t)
        // The shell became the program, or the shell is the program of the session.
        case isTheProgram
        // The time for the start files of the shell is over, and the keeper saw no sign. It
        // cannot tell the output of the start files from the output of the program then.
        case timeIsOver

        var isFinal: Bool {
            self == .isTheProgram || self == .timeIsOver
        }
    }

    private var signOfTheProgram = ProgramSign.none
    // The program file of the shell, in a session that runs the shell of the user. The path of
    // the command does not tell it: `/bin/sh` of macOS starts a different shell program, and a
    // new process is a copy of the keeper for a moment. The first output of the session does not
    // always tell it either: the terminal shows a key of the user before the shell reads it. See
    // `readTheShellOfTheUser`.
    private var shellOfTheUser: String?
    // True when a key came before the first output of the shell. The program file of the shell
    // can then still change in the time of the start.
    private var shellCanStillChange = false
    private var readBuffer = [UInt8](repeating: 0, count: Limits.readBufferSize)
    private var clientBuffer = [UInt8](repeating: 0, count: Limits.readBufferSize)

    package init(options: KeeperOptions, paths: HavenPaths, check: ClientCheck = .ofThisProgram()) {
        self.options = options
        self.paths = paths
        self.check = check
        service = .forHaven(at: paths)
        command = options.command
        // Haven asks for the shell after the command only for an AI tool.
        startText = StartText(isForAnAITool: options.shellAfterTheCommand)
        sessionSize = options.size.isUsable ? options.size : .fallback
        try? paths.prepare()
        log = EventLog(url: paths.log(for: options.id))
    }

    // Runs until the program ends. Returns the exit code for the keeper process.
    package func run() -> Int32 {
        do {
            try start()
        } catch {
            log.write("start failed: \(error)")
            reportStatus("\(error)")
            cleanUp()
            return 1
        }
        reportStatus("ready")

        while programExit == nil {
            turn()
        }

        finish()
        return 0
    }

    // MARK: - Start and end

    private func start() throws {
        try paths.prepare()
        paths.removeLogs(olderThan: Limits.logAge)

        signalPipe = try Signals.pipe()
        Signals.ignore(SIGHUP)
        Signals.ignore(SIGPIPE)
        try Signals.watch(SIGTERM)
        try Signals.watch(SIGINT)
        try Signals.watch(SIGCHLD)

        let environment = options.commandEnvironment
        let programCommand = try ProgramCommand.resolve(command, environment: environment, workingDirectory: options.workingDirectory)

        let screen = try ScreenCopy(columns: sessionSize.columns, rows: sessionSize.rows, scrollbackBytes: options.scrollbackBytes)
        screen.resize(columns: sessionSize.columns, rows: sessionSize.rows, cellWidth: sessionSize.cellWidth, cellHeight: sessionSize.cellHeight)
        screen.terminalVersion = options.terminalVersion
        self.screen = screen

        door = try openTheDoor()
        program = try ProgramTerminal.start(programCommand, environment: environment, workingDirectory: options.workingDirectory, size: sessionSize)
        programFileAtTheStart = URL(filePath: programCommand.executable).resolvingSymlinksInPath().path(percentEncoded: false)
        programStartedAt = clock.now

        log.write("started session \(options.id) with program \(programCommand.executable), process \(program?.processID ?? 0)")
    }

    // The session starts only when havend can reach it. The file tells havend after a new start which
    // sessions it must wait for. It comes after the offer, so a second keeper with the same id does not
    // touch the file of the first one.
    private func openTheDoor() throws -> Door {
        let file = paths.socket(for: options.id)
        guard let service else {
            return .socket(try UnixSocket.listen(at: file))
        }
        let connections = try Inbox<Int32>()
        guard service.offer(.session(options.id), take: { connections.put($0) }) else {
            service.withdraw(.session(options.id))
            throw KeeperError.havenDoesNotRun
        }
        let door = Door.service(service, connections)
        self.door = door
        try KeeperMark.write(to: file)
        return door
    }

    private func finish() {
        readProgramOutput(reads: Limits.lastReads)
        tellWatchers()
        // A client that gets `program exit` must not find the session in the list anymore. So the
        // socket goes before that message.
        removeSocket()

        // A client with typing that is not done learns it from `program exit`.
        startText.drop()
        for dropped in typing.drop() {
            switch dropped {
            case .typed(let client): answerTyping(of: client, .typed)
            case .startTextIsOver(let client): tellTheEndOfTheStartText(to: client)
            case .notTyped: break
            }
        }
        if let programExit {
            for client in clients where !client.isClosed && client.stage != .leaving && client.stage != .greeting {
                sendLeaveSequence(to: client)
                client.send(.programExit(client.isViewer ? ProgramExit(code: 0, signal: nil) : programExit))
            }
        }
        sendLastMessages()

        log.write("ended session \(options.id), exit code \(programExit?.code.map(String.init) ?? "none"), signal \(programExit?.signal.map(String.init) ?? "none")")
        cleanUp()
    }

    private func sendLastMessages() {
        let deadline = clock.now + Limits.lastMessages
        while clock.now < deadline {
            let waiting = clients.filter { !$0.isClosed && !$0.outbox.isEmpty }
            guard !waiting.isEmpty else {
                return
            }

            var entries = waiting.map { pollfd(fd: $0.descriptor, events: Int16(POLLOUT), revents: 0) }
            guard poll(&entries, nfds_t(entries.count), 100) >= 0 || errno == EINTR else {
                return
            }
            for client in waiting where client.outbox.write(to: client.descriptor) == .failed {
                client.close()
            }
        }
    }

    private func cleanUp() {
        for client in clients {
            client.close()
        }
        clients.removeAll()
        program?.closeMaster()
        removeSocket()
    }

    private func removeSocket() {
        guard let door else {
            return
        }
        self.door = nil
        let file = paths.socket(for: options.id)
        switch door {
        case .socket(let listener):
            Descriptor.close(listener)
            unlink(file.path(percentEncoded: false))
        case .service(let service, let connections):
            service.withdraw(.session(options.id))
            connections.take().forEach(Descriptor.close)
            KeeperMark.remove(at: file)
        }
    }

    private func reportStatus(_ line: String) {
        guard let descriptor = options.statusDescriptor else {
            return
        }
        try? Descriptor.writeAll(descriptor, Array("\(line)\n".utf8))
        Descriptor.close(descriptor)
    }

    // MARK: - The loop

    private func turn() {
        let polled = clients
        var entries = [
            pollfd(fd: door?.descriptor ?? -1, events: Int16(POLLIN), revents: 0),
            pollfd(fd: signalPipe, events: Int16(POLLIN), revents: 0),
            pollfd(fd: program?.descriptor ?? -1, events: Int16(POLLIN) | (program?.hasPendingInput == true ? Int16(POLLOUT) : 0), revents: 0),
        ]
        for client in polled {
            entries.append(pollfd(fd: client.descriptor, events: Int16(POLLIN) | (client.outbox.isEmpty ? 0 : Int16(POLLOUT)), revents: 0))
        }

        let ready = poll(&entries, nfds_t(entries.count), nextTimeout())
        if ready < 0, errno != EINTR {
            log.write("poll failed: \(String(cString: strerror(errno)))")
            requestEnd()
            return
        }

        if ready > 0 {
            if entries[1].revents != 0 {
                handleSignals()
            }
            if entries[2].revents & Int16(POLLOUT) != 0 {
                program?.writePendingInput()
            }
            if entries[2].revents & Int16(POLLIN | POLLHUP | POLLERR) != 0 {
                readProgramOutput(reads: Limits.readsPerTurn)
            }
            if entries[0].revents & Int16(POLLIN) != 0 {
                acceptClients()
            }
            for (client, entry) in zip(polled, entries.dropFirst(3)) where !client.isClosed {
                if entry.revents & Int16(POLLIN | POLLHUP | POLLERR) != 0 {
                    read(from: client)
                }
            }
        }

        for client in clients where !client.isClosed && !client.outbox.isEmpty {
            flush(client)
        }

        removeClosedClients()
        clearTheOutputBetweenTwoSequences()
        admitWaitingClients()
        updateFocus()
        escalateEnd()
        signals.forgetAWorkerThatIsGone(Self.groupIsGone)
        typeTheStartText()
        typeForTheClients()
        tellWatchers()
    }

    private func nextTimeout() -> Int32 {
        var deadlines: [ContinuousClock.Instant] = []
        for client in clients {
            switch client.stage {
            case .awaitingFirstScreen(let since):
                deadlines.append(since + Limits.screenWait)
            case .awaitingFreshScreen(let since) where client.outbox.isEmpty:
                deadlines.append(since + Limits.screenWait)
            default:
                break
            }
        }
        if let endRequestedAt, !killSent {
            deadlines.append(endRequestedAt + Limits.hangupGrace)
        }
        // A worker can leave while nothing else occurs in the session, for example when the shell
        // starts a silent command after it.
        if signals.workerGroup != nil {
            deadlines.append(clock.now + Limits.workerCheck)
        }
        for deadline in [startText.deadline(now: clock.now), typing.deadline(now: clock.now)] {
            if let deadline {
                deadlines.append(deadline)
            }
        }
        if let clearRequestedAt {
            deadlines.append(clearRequestedAt + Limits.screenWait)
        }

        guard let next = deadlines.min() else {
            return -1
        }
        let remaining = next - clock.now
        let milliseconds = remaining.components.seconds * 1000 + remaining.components.attoseconds / 1_000_000_000_000_000
        return Int32(clamping: max(0, milliseconds + 1))
    }

    // MARK: - Signals and the end of the program

    private func handleSignals() {
        for signal in Signals.received(on: signalPipe) {
            switch signal {
            case SIGCHLD: reapProgram()
            case SIGTERM, SIGINT: requestEnd()
            default: break
            }
        }
    }

    private func reapProgram() {
        guard let program, programExit == nil else {
            return
        }
        var status: Int32 = 0
        guard waitpid(program.processID, &status, WNOHANG) == program.processID else {
            return
        }

        let terminatingSignal = status & 0x7F
        let requested = endRequestedAt != nil
        let sinceRequest = endRequestedAt.map { (clock.now - $0) / .seconds(1) }
        let exit = terminatingSignal == 0
            ? ProgramExit(code: (status >> 8) & 0xFF, signal: nil, requested: requested, secondsSinceRequest: sinceRequest)
            : ProgramExit(code: nil, signal: terminatingSignal, requested: requested, secondsSinceRequest: sinceRequest)
        if theShellComes(after: exit), startTheShellAfterTheProgram() {
            return
        }
        programExit = exit
    }

    // MARK: - The shell after the program

    // A session of an AI tool keeps a terminal after its tool, as a terminal session in which the
    // user started the tool and left it. Only a tool that ends with no error gets the shell. A
    // crash keeps its exit code for the client, and a user who ended the session wants no shell.
    private func theShellComes(after exit: ProgramExit) -> Bool {
        options.shellAfterTheCommand && !command.isEmpty && exit.code == 0 && exit.signal == nil && exit.requested != true
    }

    // The login shell of the user starts on a new terminal of its own. The copy of the screen
    // stays, so each window keeps the output of the program above the prompt of the shell. From
    // here the session is a session with no command for each rule of the keeper. False when the
    // shell does not start. The session then ends with its program, as before.
    private func startTheShellAfterTheProgram() -> Bool {
        guard let ended = program else {
            return false
        }
        // The program can have output that the keeper did not read yet. It comes before the
        // first output of the shell.
        readTheLastOutput(of: ended)

        let environment = options.programEnvironment
        guard
            let shell = try? ProgramCommand.resolve([], environment: environment, workingDirectory: options.workingDirectory),
            let started = try? ProgramTerminal.start(shell, environment: environment, workingDirectory: options.workingDirectory, size: sessionSize)
        else {
            log.write("the shell did not start after the program, so the session ends")
            return false
        }

        ended.closeMaster()
        program = started
        command = []
        programFileAtTheStart = URL(filePath: shell.executable).resolvingSymlinksInPath().path(percentEncoded: false)
        programStartedAt = clock.now
        signOfTheProgram = .none
        shellOfTheUser = nil
        // What the program showed as its work is over, and a text that still waited was for the
        // program. The shell would run that text as a command.
        signals = SignalActivity()
        title.forgetTheTitleOfTheStatus()
        startText.drop()
        for dropped in typing.drop() {
            switch dropped {
            case .typed(let client): answerTyping(of: client, .typed)
            case .notTyped(let client): answerTyping(of: client, .refused("The program in this session ended before it got all of the text."))
            case .startTextIsOver(let client): tellTheEndOfTheStartText(to: client)
            }
        }
        log.write("the program ended with no error, so the session goes on with the shell \(shell.executable), process \(started.processID)")
        return true
    }

    private func readTheLastOutput(of ended: ProgramTerminal) {
        for _ in 0..<Limits.lastReads {
            guard case .bytes(let count) = ended.read(into: &readBuffer) else {
                return
            }
            readBuffer.withUnsafeBytes { handleOutput(UnsafeRawBufferPointer(rebasing: $0[..<count])) }
        }
    }

    private func requestEnd() {
        guard endRequestedAt == nil else {
            return
        }
        endRequestedAt = clock.now
        log.write("end requested")
        program?.signal(SIGHUP)
    }

    private func escalateEnd() {
        guard let endRequestedAt, !killSent, clock.now >= endRequestedAt + Limits.hangupGrace else {
            return
        }
        killSent = true
        log.write("the program did not stop after SIGHUP, send SIGKILL")
        program?.signal(SIGKILL)
    }

    // MARK: - Output of the program

    private func readProgramOutput(reads: Int) {
        guard let program else {
            return
        }
        for _ in 0..<reads {
            switch program.read(into: &readBuffer) {
            case .bytes(let count):
                readBuffer.withUnsafeBytes { handleOutput(UnsafeRawBufferPointer(rebasing: $0[..<count])) }
            case .wouldBlock:
                return
            case .closed, .failed:
                // The program closed the terminal. That is the end of the program in most cases,
                // and the signal for its end can come a moment later.
                program.closeMaster()
                reapProgram()
                return
            }
        }
    }

    private func handleOutput(_ bytes: UnsafeRawBufferPointer) {
        guard let screen else {
            return
        }
        screen.write(bytes)

        readTheShellOfTheUser(atOutput: true)
        startText.theSessionWrote(now: clock.now, programRuns: theProgramOfTheCommandRuns())
        let signalsOfTheProgram = screen.takeSignals()
        if !signalsOfTheProgram.isEmpty {
            // The shell can call for the user directly after its program ended. That call must
            // not count as noise of a program that works.
            signals.forgetAWorkerThatIsGone(Self.groupIsGone)
            let sender = signalSender()
            for signal in signalsOfTheProgram {
                signals.take(signal, from: sender, now: clock.now)
                title.take(signal)
            }
        }
        title.take(screen.title, whileTheProgramAsks: signals.programAsks)

        program?.queueReplies(screen.takeRepliesAboutTheStatus())

        // A connected terminal answers the other questions of the program itself. The copy answers
        // only when nobody else can, so the program never gets two answers. A viewer never answers.
        let replies = screen.takeReplies()
        let liveClients = clients.filter { $0.isLive && !$0.isClosed }
        if liveClients.allSatisfy(\.isViewer) {
            program?.queueReplies(replies)
        }
        guard !liveClients.isEmpty else {
            return
        }

        let frame = WireFrame.encodeOutput(bytes)
        for client in liveClients {
            client.sendLiveOutput(frame, bytes)
            giveAFreshScreenWhenTooFarBehind(client)
        }
    }

    private func giveAFreshScreenWhenTooFarBehind(_ client: KeeperClient) {
        if client.waitingOutputBytes > Limits.outboxBytes {
            client.dropWaitingOutput()
            client.stage = .awaitingFreshScreen(since: clock.now)
        }
    }

    // MARK: - The clear key of a window

    // The clear key of a terminal app clears only the terminal of that app. The copy of this
    // keeper would then still have the output, and each window that opens later would show it
    // again. So a window asks the keeper for the clear. The keeper writes the bytes of the clear
    // to its copy and to each window. They all read the same bytes, so they all show the same.
    private func clearTheOutputBetweenTwoSequences() {
        guard let clearRequestedAt, let screen else {
            return
        }
        guard screen.isAtGround else {
            // A program that stops in the middle of a sequence gets no clear. The bytes of the
            // clear would become a part of that sequence.
            if clock.now >= clearRequestedAt + Limits.screenWait {
                self.clearRequestedAt = nil
                log.write("no clear of the output: the program is in the middle of a sequence")
            }
            return
        }
        self.clearRequestedAt = nil

        guard let clear = screen.clearSequences() else {
            passTheClearKeyToTheProgram()
            return
        }
        screen.write(clear.output)
        let frame = WireFrame.encode(.output(clear.output))
        for client in clients where !client.isClosed {
            switch client.stage {
            case .live:
                client.sendClear(frame)
                giveAFreshScreenWhenTooFarBehind(client)
            case .awaitingFreshScreen:
                client.missesAClear()
            default:
                break
            }
        }
        if !clear.keys.isEmpty {
            signals.userTyped(clear.keys, now: clock.now)
            program?.queueInput(clear.keys)
        }
        log.write("cleared the output for a window")
    }

    // On the alternate screen the terminal engine does not clear. It gives the key to the
    // program, as each key that is no key of the app. A program gets a key with Command only
    // through the kitty keyboard protocol, so only a program that asked for that protocol gets
    // the key here.
    private func passTheClearKeyToTheProgram() {
        guard let screen, screen.kittyKeyboardFlags & Self.keysWithCommandAsEscapeCodes != 0 else {
            return
        }
        signals.userTyped(Self.commandK, now: clock.now)
        program?.queueInput(Self.commandK)
    }

    // The flags of the kitty keyboard protocol with which a program gets a key with Command:
    // "disambiguate escape codes" and "report all keys as escape codes".
    private static let keysWithCommandAsEscapeCodes: UInt8 = 1 | 8
    // The key K (107) with the modifier Command (1 + 8).
    private static let commandK = Array("\u{1B}[107;9u".utf8)

    // MARK: - Clients

    private func acceptClients() {
        switch door {
        case .socket(let listener): acceptClients(on: listener)
        case .service(_, let connections): takeClients(from: connections)
        case nil: return
        }
    }

    private func takeClients(from connections: Inbox<Int32>) {
        for descriptor in connections.take() {
            guard clients.count < Limits.clients, (try? Descriptor.setNonBlocking(descriptor)) != nil else {
                Descriptor.close(descriptor)
                continue
            }
            lastClientNumber += 1
            clients.append(KeeperClient(descriptor: descriptor, number: lastClientNumber, refusal: nil))
        }
    }

    private func acceptClients(on listener: Int32) {
        while true {
            let descriptor: Int32?
            do {
                descriptor = try UnixSocket.accept(listener)
            } catch {
                log.write("accept failed: \(error)")
                return
            }
            guard let descriptor else {
                return
            }
            guard UnixSocket.peerIsCurrentUser(descriptor), clients.count < Limits.clients else {
                Descriptor.close(descriptor)
                continue
            }
            let refusal = check.refusal(for: descriptor)
            if let refusal {
                log.write("refused a program: \(refusal)")
                if olderHavend.stop(at: descriptor) {
                    log.write("stopped the havend of before an update, so macOS starts the new one")
                }
            }
            lastClientNumber += 1
            clients.append(KeeperClient(descriptor: descriptor, number: lastClientNumber, refusal: refusal))
        }
    }

    private func read(from client: KeeperClient) {
        for _ in 0..<Limits.readsPerTurn {
            switch Descriptor.read(client.descriptor, into: &clientBuffer) {
            case .bytes(let count):
                clientBuffer.withUnsafeBytes { client.decoder.append(UnsafeRawBufferPointer(rebasing: $0[..<count])) }
                do {
                    while !client.isClosed, let message = try client.decoder.next() {
                        handle(message, from: client)
                    }
                } catch {
                    log.write("a client sent a message that is not valid: \(error)")
                    client.close()
                }
                if client.isClosed {
                    return
                }
            case .wouldBlock:
                return
            case .closed, .failed:
                client.close()
                return
            }
        }
    }

    private func flush(_ client: KeeperClient) {
        switch client.outbox.write(to: client.descriptor) {
        case .empty:
            if client.stage == .leaving {
                client.close()
            }
        case .blocked:
            break
        case .failed:
            client.close()
        }
    }

    private func removeClosedClients() {
        guard clients.contains(where: \.isClosed) else {
            return
        }
        for client in clients where client.isClosed && client.gotScreen {
            log.write("client \(client.descriptor) left")
        }
        clients.removeAll(where: \.isClosed)

        if let activeClient, activeClient.isClosed || !activeClient.isTerminal {
            self.activeClient = nil
            chooseTheNextActiveClient()
        }
        updateFocus()
    }

    private func handle(_ message: WireMessage, from client: KeeperClient) {
        // Haven passes nothing of a person on to the keeper. This is the second check of the same rule.
        guard !client.isViewer else {
            return
        }
        switch message {
        case .hello(let hello):
            greet(client, hello)
        case .input(let bytes):
            guard client.isTerminal else {
                return
            }
            if client !== activeClient {
                makeActive(client)
            }
            signals.userTyped(bytes, now: clock.now)
            program?.queueInput(bytes)
        case .reply(let bytes):
            guard client.isLive, client === activeClient else {
                return
            }
            // The program has the answer of the keeper already.
            guard !ScreenCopy.isAReplyAboutTheStatus(bytes) else {
                return
            }
            program?.queueInput(bytes)
        case .focus(let focused):
            guard client.isTerminal else {
                return
            }
            client.isFocused = focused
            // The user is at the window that reports the focus. So the session takes its size.
            // The program hears of the focus at the end of this turn. A window can report in
            // two messages that the user is there and that its terminal has no keyboard. The
            // program then hears nothing.
            if focused, client !== activeClient {
                makeActive(client)
            }
        case .resize(let size):
            guard client.isTerminal, size.isUsable else {
                return
            }
            client.size = size
            if client === activeClient, size != sessionSize {
                changeSessionSize(to: size, alreadyFits: client)
            }
        case .detach:
            dismiss(client)
        case .infoRequest:
            guard client.stage != .greeting else {
                return
            }
            guard client.isWatcher else {
                client.answer(with: sessionInfo(), limit: Limits.outboxBytes)
                return
            }
            client.sendSession(sessionInfo(forAWatcher: true), limit: Limits.outboxBytes)
        case .endProgram:
            guard client.stage != .greeting else {
                return
            }
            requestEnd()
        case .detachClients:
            guard client.stage != .greeting else {
                return
            }
            for other in clients where other.isTerminal {
                dismiss(other)
            }
        case .startText(let text):
            // A window of the session types its own keys. Only the daemon gives a start text.
            guard client.isWatcher || client.stage == .control else {
                return
            }
            if startText.take(text, now: clock.now) {
                log.write("got a start text of \(text.count) bytes")
            }
        case .programIsReady:
            guard client.isWatcher || client.stage == .control else {
                return
            }
            startText.theToolReportedItsStart()
        case .clearScreen:
            // Only a window has a clear key.
            guard client.isTerminal else {
                return
            }
            // The user pressed a key in this window, so the session comes to this window, as
            // for each other key.
            if client !== activeClient {
                makeActive(client)
            }
            if clearRequestedAt == nil {
                clearRequestedAt = clock.now
            }
        case .textRequest(let request):
            guard client.stage == .control, let screen else {
                return
            }
            let lines = screen.lastLines(min(request.lines, TextRequest.mostLines))
            client.send(.sessionText(SessionText(
                text: lines.text,
                hasEarlierLines: lines.hasEarlierLines,
                isOnlyTheWindow: screen.isAlternateScreen,
                commandRuns: command.isEmpty ? startText.isBusy || signalSender() != .shell : nil
            )))
        case .typing(let typed):
            guard client.stage == .control else {
                return
            }
            guard typing.take(typed, from: client.number) else {
                client.send(.refused("This is too much to type in one go."))
                return
            }
        case .welcome, .output, .programExit, .info, .detached, .refused, .sessionSize, .sessionText, .typed:
            client.close()
        }
    }

    private func greet(_ client: KeeperClient, _ hello: Hello) {
        guard client.stage == .greeting else {
            client.close()
            return
        }
        if let refusal = client.refusal {
            refuse(client, refusal)
            return
        }
        guard hello.version == WireProtocol.version else {
            refuse(client, "This session and this app use different versions (\(WireProtocol.version) and \(hello.version)), so the session can't be shown here.")
            return
        }

        switch hello.kind {
        case .control:
            client.stage = .control
            client.send(.welcome(Welcome(session: sessionInfo(), givesTextAndTypes: true)))
        case .watcher:
            let session = sessionInfo(forAWatcher: true)
            client.stage = .watcher
            client.knownSession = session
            client.send(.welcome(Welcome(session: session, takesViewers: true)))
        case .viewer:
            // The windows of the user must always have room.
            guard clients.count(where: { $0.isViewer && !$0.isClosed }) < Limits.viewers else {
                refuse(client, ReasonForAPerson.tooManyPeople)
                return
            }
            client.becomeAViewer(withEarlierOutput: hello.includesEarlierOutput == true)
            client.stage = .awaitingFirstScreen(since: clock.now)
            client.send(.welcome(Welcome(session: sessionInfoForAViewer())))
        case .terminal:
            guard let size = hello.size, size.isUsable else {
                refuse(client, "A terminal client must give its size.")
                return
            }
            client.size = size
            client.followsTheSize = hello.followsTheSize == true
            client.stage = .awaitingFirstScreen(since: clock.now)
            client.send(.welcome(Welcome(session: sessionInfo(), clearsTheScreen: true)))
        }
    }

    private func refuse(_ client: KeeperClient, _ reason: String) {
        client.send(.refused(reason))
        client.stage = .leaving
    }

    // Puts the terminal of a client back in its normal state. A client that waits for a fresh
    // screen can show another screen than the session does now, so it leaves the alternate screen
    // in each case.
    private func sendLeaveSequence(to client: KeeperClient) {
        guard client.gotScreen, let screen else {
            return
        }
        client.send(.output(client.isLive ? screen.leaveSequence() : Array(TerminalReset.fromAnyScreen.utf8)))
    }

    private func dismiss(_ client: KeeperClient) {
        guard client.stage != .leaving else {
            return
        }
        sendLeaveSequence(to: client)
        client.send(.detached)
        client.stage = .leaving

        if client === activeClient {
            activeClient = nil
            chooseTheNextActiveClient()
        }
        updateFocus()
    }

    // MARK: - The screen for a client

    private func admitWaitingClients() {
        for client in clients where !client.isClosed {
            switch client.stage {
            case .awaitingFirstScreen(let since):
                if let unfinished = unfinishedSequence(waitedSince: since) {
                    attach(client, unfinished)
                }
            case .awaitingFreshScreen(let since):
                // The fresh screen must come after the messages that are on their way to this client.
                if client.outbox.isEmpty, let unfinished = unfinishedSequence(waitedSince: since) {
                    sendFreshScreen(to: client, unfinished)
                }
            default:
                break
            }
        }
    }

    // A client can only join the stream between two sequences of the program. In the middle of a
    // sequence the client gets the start of that sequence after the screen, so its terminal reads
    // the rest correctly. Nil means: wait a little longer.
    private func unfinishedSequence(waitedSince since: ContinuousClock.Instant) -> [UInt8]? {
        guard let screen else {
            return []
        }
        if screen.isAtGround {
            return []
        }
        if let unfinished = screen.unfinishedSequence() {
            return unfinished
        }
        return clock.now >= since + Limits.screenWait ? [] : nil
    }

    private func attach(_ client: KeeperClient, _ unfinished: [UInt8]) {
        guard let screen else {
            return
        }
        client.stage = .live
        client.gotScreen = true

        // A person sees the present screen and what comes after it. The lines above the screen can hold
        // something private, so the user decides about them for each share. The title is never for a
        // person: see `ViewerOutput`.
        guard !client.isViewer else {
            tellTheSize(to: client)
            client.sendScreen(toAViewer: screen.redraw(includeScrollback: client.getsEarlierOutput, includeTitle: false), startOfTheSequence(unfinished, in: screen))
            log.write("a viewer (\(client.descriptor)) attached")
            return
        }

        // The copy takes the new size before the redraw, so the redraw has the layout for this client.
        // The program gets the size after it, so its own redraw for the new size comes after ours.
        let becomesActive = activeClient == nil
        let needsNewSize = becomesActive && client.size != sessionSize
        if becomesActive {
            activeClient = client
        }
        if needsNewSize {
            sessionSize = client.size
            screen.resize(columns: sessionSize.columns, rows: sessionSize.rows, cellWidth: sessionSize.cellWidth, cellHeight: sessionSize.cellHeight)
        }

        tellTheSize(to: client)
        client.sendScreen(screen.redraw() + unfinished)

        if needsNewSize {
            program?.resize(sessionSize)
        }
        log.write("client \(client.descriptor) attached with \(client.size.columns)x\(client.size.rows)\(becomesActive ? ", it is the active client" : "")")
        updateFocus()
    }

    private func sendFreshScreen(to client: KeeperClient, _ unfinished: [UInt8]) {
        guard let screen else {
            return
        }
        tellTheSize(to: client)
        client.stage = .live
        let fresh = screen.resynchronize(erasesTheHistory: client.takeMissedClear(), includeTitle: !client.isViewer)
        guard client.isViewer else {
            client.sendScreen(fresh + unfinished)
            return
        }
        client.sendScreen(toAViewer: fresh, startOfTheSequence(unfinished, in: screen))
    }

    // Nil when the program is in a sequence and the library could not give its start in time.
    private func startOfTheSequence(_ unfinished: [UInt8], in screen: ScreenCopy) -> [UInt8]? {
        unfinished.isEmpty && !screen.isAtGround ? nil : unfinished
    }

    // MARK: - Size and the active client

    private func makeActive(_ client: KeeperClient) {
        let earlier = activeClient
        activeClient = client
        log.write("client \(client.descriptor) is the active client")
        guard client.size == sessionSize else {
            changeSessionSize(to: client.size, alreadyFits: nil)
            return
        }
        // The session keeps its size, so no window gets a new screen. The two windows must
        // still know which of them has the session now.
        for window in [earlier, client] {
            if let window, window.gotScreen, window.isTerminal {
                tellTheSize(to: window)
            }
        }
    }

    // A window that follows the size draws each screen at the size of the session. So it gets
    // that size directly before each screen. The active client that changes its own size gets
    // no screen and no size: the session follows it.
    private func tellTheSize(to client: KeeperClient) {
        guard client.followsTheSize else {
            return
        }
        client.send(.sessionSize(SessionSizeNote(size: sessionSize, isOfThisWindow: client === activeClient)))
    }

    // The active client left. The user is most likely at a window that has the focus. A window
    // that never reports its focus counts as a window with the focus, so the oldest one wins.
    private func chooseTheNextActiveClient() {
        let remaining = clients.filter { $0.isTerminal && !$0.isClosed }
        guard let next = remaining.first(where: \.isFocused) ?? remaining.first else {
            return
        }
        makeActive(next)
    }

    // The terminal of `alreadyFits` got this size from its own window, so its content has the new
    // layout already. Each other client shows a layout for the old size and gets a fresh screen.
    private func changeSessionSize(to size: TerminalSize, alreadyFits resized: KeeperClient?) {
        sessionSize = size
        screen?.resize(columns: size.columns, rows: size.rows, cellWidth: size.cellWidth, cellHeight: size.cellHeight)
        program?.resize(size)
        log.write("the session has the size \(size.columns)x\(size.rows)")

        for client in clients where client.isLive && client !== resized {
            client.stage = .awaitingFreshScreen(since: clock.now)
        }
    }

    // MARK: - Focus

    // The program must know when nobody looks at the session. Claude Code uses this to decide
    // if it sends a notification.
    private func updateFocus() {
        let focused = clients.contains { $0.isTerminal && !$0.isClosed && $0.isFocused }
        guard focused != programSeesFocus else {
            return
        }
        programSeesFocus = focused
        let programListens = screen?.isModeSet(.focusEvents) == true
        if programListens {
            program?.queueInput(focused ? Self.focusGained : Self.focusLost)
        }
        log.write("the session \(focused ? "has" : "lost") focus\(programListens ? ", the program is told" : "")")
    }

    // MARK: - The start text

    private func typeTheStartText() {
        guard let program, let screen else {
            return
        }
        let waits = startText.isWaiting
        if waits {
            // The command that wrote last can be gone by now. The text then waits for the program.
            _ = theProgramOfTheCommandRuns()
        }
        let step = startText.next(
            now: clock.now,
            shellIsIdle: waits && theShellHasTheKeyboard(),
            textIsRead: !program.hasPendingInput,
            aCommandHasTheKeyboard: waits && aCommandOfATerminalHasTheKeyboard()
        )
        switch step {
        case .text(let text):
            program.queueInput(screen.bytes(forTyping: text))
            log.write("typed the start text")
        case .enter:
            program.queueInput(StartText.enter(allKeysAsEscapeCodes: screen.kittyKeyboardFlags & Self.reportAllKeysAsEscapeCodes != 0))
            typing.pause(from: clock.now)
        case nil:
            if waits, !startText.isWaiting {
                log.write("the program was not ready for the start text in time, so the text is gone")
            }
        }
    }

    // MARK: - What the haven tool types

    // It counts as typing of the user, as the input of a window does: a question of the program
    // has its answer then. The size of the session and the active window stay as they are.
    private func typeForTheClients() {
        guard !startText.isBusy, let program, let screen else {
            return
        }
        let bytes: [UInt8]
        switch typing.next(now: clock.now, inputIsRead: !program.hasPendingInput) {
        case .text(let text):
            bytes = screen.bytes(forTyping: text)
        case .key(let press):
            bytes = screen.bytes(for: press)
        case .done(let client):
            answerTyping(of: client, .typed)
            return
        case .startTextIsOver(let client):
            tellTheEndOfTheStartText(to: client)
            return
        case .notRead(let client):
            answerTyping(of: client, .refused("The program in this session isn't reading its keyboard right now."))
            return
        case nil:
            return
        }
        signals.userTyped(bytes, now: clock.now)
        program.queueInput(bytes)
        log.write("typed \(bytes.count) bytes for the haven tool")
    }

    // A session with no start text gives `typed` too.
    private func tellTheEndOfTheStartText(to client: Int) {
        let answer: WireMessage = switch startText.loss {
        case nil: .typed
        case .programWasNotReady: .refused("The program wasn't ready for the text within a minute.")
        case .programEnded: .refused("The program ended before it got all of the text.")
        case .textIsTooLong: .refused("The text is too long.")
        }
        answerTyping(of: client, answer)
    }

    // The client can be gone already.
    private func answerTyping(of number: Int, _ answer: WireMessage) {
        clients.first { $0.number == number && !$0.isClosed }?.send(answer)
    }

    // The flag of the kitty keyboard protocol with which a program gets each key as an escape
    // sequence, also the Enter key.
    private static let reportAllKeysAsEscapeCodes: UInt8 = 8

    // False while the program that the keeper started is still the program of the session and
    // has the keyboard. For a session of an AI tool that program is the login shell of the user,
    // which reads its start files first. The shell then becomes the tool, or it starts the tool
    // and gives it the keyboard. A session without a command runs only the shell of the user.
    private func theProgramOfTheCommandRuns() -> Bool {
        if signOfTheProgram.isFinal {
            return true
        }
        let before = signOfTheProgram
        signOfTheProgram = signOfTheProgramNow()
        // An interactive shell also gives the keyboard to each command of its start files. Such
        // a command leaves again. Its output was not the output of the program.
        if case .hasTheKeyboard = before, signOfTheProgram != before, !signOfTheProgram.isFinal {
            startText.theOutputWasNotOfTheProgram()
        }
        // A program that drew its screen in this time writes nothing more. So its screen counts.
        if signOfTheProgram == .timeIsOver {
            startText.theEarlierOutputCounts()
        }
        return signOfTheProgram != .none
    }

    private func signOfTheProgramNow() -> ProgramSign {
        guard !command.isEmpty, let program, let programStartedAt else {
            return .isTheProgram
        }
        // A shell can start the program in a way that shows none of the two changes below. A
        // command that is the program itself shows none of them either.
        guard clock.now < programStartedAt + Limits.longestStartOfTheCommand else {
            return .timeIsOver
        }
        // A new process is a copy of the keeper for a moment, until it becomes its program.
        if let now = Self.programFile(of: program.processID), now != programFileAtTheStart, now != Self.programFile(of: getpid()) {
            return .isTheProgram
        }
        if let foreground = program.foregroundGroup, foreground != program.processID {
            return .hasTheKeyboard(foreground)
        }
        return .none
    }

    private func theShellHasTheKeyboard() -> Bool {
        command.isEmpty && signalSender() == .shell
    }

    // In a terminal session, a command of the start files of the shell can read the keyboard
    // before the first prompt. The text of a template is for the prompt, so it waits for the
    // shell. After the time for the start files the text waits no longer: the command can be a
    // program that stays, such as a terminal multiplexer.
    private func aCommandOfATerminalHasTheKeyboard() -> Bool {
        guard case .job = signalSender(), let programStartedAt else {
            return false
        }
        return clock.now < programStartedAt + Limits.longestStartOfTheCommand
    }

    // MARK: - Information

    // A watcher must not ask for the data again and again. So the loop compares the data at the
    // end of each turn. A watcher gets the data only when it differs from the data that it got last.
    private func tellWatchers() {
        let watchers = clients.filter { $0.isWatcher && !$0.isClosed }
        guard !watchers.isEmpty else {
            return
        }

        let session = sessionInfo(forAWatcher: true)
        for watcher in watchers where watcher.knownSession != session {
            watcher.sendSession(session, limit: Limits.outboxBytes)
        }
    }

    // Who is in the foreground of the terminal now. A session without a command runs the shell
    // of the user. That shell gives each program that it starts its own process group. The user
    // can also replace the shell with a program (`exec`). That program is then the program of
    // the session.
    private func signalSender() -> SignalActivity.Sender {
        guard command.isEmpty, let program else {
            return .sessionProgram
        }
        readTheShellOfTheUser(atOutput: false)
        guard let foreground = program.foregroundGroup else {
            return .shell
        }
        guard foreground == program.processID else {
            return .job(foreground)
        }
        guard let shellOfTheUser, let programFile = Self.programFile(of: program.processID) else {
            return .shell
        }
        return programFile == shellOfTheUser ? .shell : .sessionProgram
    }

    // The keeper reads the program file of the shell at the first output of the session. The
    // shell runs by then, when no key came before that output. After a key, that output can be
    // the key that the terminal shows, and the process can still change its program file: from
    // the copy of the keeper to the shell, and from `/bin/sh` of macOS to the shell that it
    // starts. So after such a key the keeper follows the file for the time of the start. In each
    // other case a different file means that the user replaced the shell with a program (`exec`).
    private func readTheShellOfTheUser(atOutput: Bool) {
        guard command.isEmpty, let program else {
            return
        }
        if shellOfTheUser == nil {
            guard atOutput else {
                return
            }
            shellCanStillChange = program.gotInput
        } else {
            guard shellCanStillChange, let programStartedAt, clock.now < programStartedAt + Limits.longestStartOfTheCommand else {
                return
            }
        }
        guard let file = Self.programFile(of: program.processID), file != Self.programFile(of: getpid()) else {
            return
        }
        shellOfTheUser = file
    }

    private static func programFile(of process: pid_t) -> String? {
        var path = [UInt8](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let length = proc_pidpath(process, &path, UInt32(path.count))
        guard length > 0 else {
            return nil
        }
        return URL(filePath: String(decoding: path[..<Int(length)], as: UTF8.self)).resolvingSymlinksInPath().path(percentEncoded: false)
    }

    // A process group is gone when its last process ended.
    private static func groupIsGone(_ group: Int32) -> Bool {
        killpg(group, 0) != 0 && errno == ESRCH
    }

    // Only a watcher gets what the signals of the program say. The text can be a question of the
    // program. A control client such as `haven list` prints the data of a session.
    private func sessionInfo(forAWatcher: Bool = false) -> SessionInfo {
        SessionInfo(
            id: options.id,
            name: options.name,
            command: command,
            workingDirectory: options.workingDirectory,
            keeperProcess: getpid(),
            programProcess: program?.processID ?? 0,
            startedAt: startedAt,
            size: sessionSize,
            terminalClients: clients.count { $0.isTerminal && !$0.isClosed },
            title: title.text,
            activity: forAWatcher ? signals.activity : nil,
            activityText: forAWatcher ? signals.text : nil,
            nextTo: options.nextTo
        )
    }

    // The command, the folder and the title stay on the Mac with Haven.
    private func sessionInfoForAViewer() -> SessionInfo {
        SessionInfo(
            id: options.id,
            name: nil,
            command: [],
            workingDirectory: "",
            keeperProcess: 0,
            programProcess: 0,
            startedAt: startedAt,
            size: sessionSize,
            terminalClients: 0,
            title: nil
        )
    }
}
