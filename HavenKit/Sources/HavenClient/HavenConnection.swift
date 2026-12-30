import Darwin
import Foundation
import HavenCore
import HavenLink
import HavenWire
import Synchronization

public enum HavenRequestError: Error, Equatable, LocalizedError {
    // Haven did the request and it did not work.
    case failed(String)
    // Haven did not get the request, or the connection closed before the answer.
    case offline

    public var errorDescription: String? {
        switch self {
        case .failed(let reason): reason
        case .offline: "Portal isn't connected to Haven right now."
        }
    }
}

// More tries in the first time after a start and after a lost connection. A Mac that has a new
// address or a new network is there again after some seconds. A Mac that is off is not. So after
// this time, a device with a battery waits longer between two tries.
public struct QuickTries: Sendable {
    let delay: TimeInterval
    let time: Duration

    public init(delay: TimeInterval, time: Duration) {
        self.delay = delay
        self.time = time
    }
}

// The control connection of Portal or of the Haven app to Haven. It follows the projects and the
// sessions. It sends the requests of the user. When Haven stops, it connects again by itself.
//
// All work is on one queue. The callbacks come on that queue.
public final class HavenConnection: @unchecked Sendable {
    public enum Status: Equatable, Sendable {
        case connecting
        case connected(HavenInfo)
        // Haven does not run, or the connection closed.
        case offline(String)
        // Haven runs and does not accept this client, for example because the daemon that runs has
        // a different version of the messages.
        case refused(String)
    }

    // The reason of the status `offline` when no Haven listens on this Mac.
    public static let notRunning = "Haven isn't running."

    public var onStatus: @Sendable (Status) -> Void = { _ in }
    // True when the next tries come soon, as `QuickTries` says. False when they come after
    // `retrySeconds`. A change comes before the status of the lost connection.
    public var onQuickTries: @Sendable (Bool) -> Void = { _ in }
    public var onChange: @Sendable (HavenSnapshot) -> Void = { _ in }
    // What happens in the pairing that this client started with `startPairing`.
    public var onPairingChange: @Sendable (PairingChange) -> Void = { _ in }
    // The address of the Haven that a new connection of a device uses. It comes before the
    // status `connected`. Portal on the Mac with Haven gets nil.
    public var onAddress: @Sendable (NetworkAddress?) -> Void = { _ in }
    // What Haven asks the Haven app to do with a note in iCloud. Only a connection that was made
    // with `writesNotes` gets this. The app gives its answer with `answer`.
    public var onNoteRequest: @Sendable (NoteRequest) -> Void = { _ in }
    // A different client changed the settings of the Haven. Only the Haven app gets this.
    public var onSettingsChange: @Sendable (HavenSettings) -> Void = { _ in }
    // The haven tool started a pairing. It belongs to this Haven app, as after `startPairing`.
    public var onPairingStart: @Sendable (LinkPairing) -> Void = { _ in }

    private typealias Answer = @Sendable (Result<LinkMessage, HavenRequestError>) -> Void

    private var route: HavenRoute
    private let hello: LinkHello
    private let retryDelay: TimeInterval
    private let quickTries: QuickTries?
    // The end of the quick tries that run now.
    private var quickTriesEnd: ContinuousClock.Instant?
    private var triesSoon = false
    // For the texts, as in "Trying again every 2 seconds."
    public var retrySeconds: Int {
        Int(retryDelay)
    }
    // The wait after a try that Haven did not accept. Haven counts each such try of an address.
    // After too many of them in a minute, it accepts nothing from that address for a time. So a
    // device that the user removed must not try again each few seconds.
    private let notAcceptedDelay: TimeInterval
    private let queue = DispatchQueue(label: "haven.connection")
    private var connection: DaemonConnection?
    // One more for each new connection. The pieces of one file must all go through the same one.
    private var connectionNumber = 0
    private var readSource: DispatchSourceRead?
    private var snapshot = HavenSnapshot()
    private var lastRequest = 0
    private var waiting: [Int: Answer] = [:]
    private var isStarted = false
    private var status: Status?
    // One more for each planned try, each stop and each try on request. So only the last planned
    // try runs.
    private var plannedTry = 0
    // The last try that Haven did not accept, with its time. Nil when a later try started.
    private var refusedTry: (status: Status, time: ContinuousClock.Instant)?
    // True while a try on request waits for the queue or runs.
    private let retryIsAsked = Atomic<Bool>(false)
    // One more for each `stop`, at once on the thread of the caller.
    private let stopsAsked = Atomic<Int>(0)
    // One more for each `stop` that the queue did.
    private var stopsDone = 0
    // The sessions whose window nobody can see now, and the last use of this Mac.
    private var unwatched: (sessions: [SessionID], since: ContinuousClock.Instant)?

    #if os(macOS)
    // With `writesNotes`, the Haven app tells Haven that it can write a note to iCloud. Haven
    // then sends its requests for the notes to `onNoteRequest`.
    public convenience init(
        socket: URL = DaemonConnection.standardSocket,
        client: ClientApp,
        name: String,
        writesNotes: Bool = false,
        retryDelay: TimeInterval = 2
    ) {
        let isTheHavenApp = client == .havenApp ? true : nil
        let hello = LinkHello(
            client: client,
            name: name,
            followsTemplates: true,
            writesNotes: writesNotes ? true : nil,
            followsColorsAndFont: true,
            followsSettings: isTheHavenApp,
            showsPairings: isTheHavenApp,
            followsAwake: true,
            followsProjectOrder: true,
            knowsSharing: true
        )
        self.init(route: .local(socket), hello: hello, retryDelay: retryDelay)
    }
    #endif

    // With `isOfAnotherPerson`, the user only looks at what the Haven shares, whatever that Haven says.
    public convenience init(route: DeviceRoute, name: String, device: DeviceKind, isOfAnotherPerson: Bool = false, retryDelay: TimeInterval = 2, quickTries: QuickTries? = nil) {
        let hello = LinkHello(
            client: .portal,
            name: name,
            device: device,
            followsTemplates: true,
            followsColorsAndFont: true,
            followsAwake: true,
            followsProjectOrder: true,
            knowsSharing: true
        )
        self.init(route: .device(route), hello: hello, retryDelay: retryDelay, quickTries: quickTries)
        snapshot = HavenSnapshot(isForAPerson: isOfAnotherPerson)
    }

    // The connection of Portal to its own sample Haven.
    public convenience init(demo: DemoHaven, name: String, device: DeviceKind) {
        let hello = LinkHello(
            client: .portal,
            name: name,
            device: device,
            followsTemplates: true,
            followsColorsAndFont: true,
            followsProjectOrder: true
        )
        self.init(route: .demo(demo), hello: hello, retryDelay: 2)
    }

    package init(route: HavenRoute, hello: LinkHello, retryDelay: TimeInterval, quickTries: QuickTries? = nil, notAcceptedDelay: TimeInterval = 30) {
        self.route = route
        self.hello = hello
        self.retryDelay = retryDelay
        self.quickTries = quickTries
        self.notAcceptedDelay = max(retryDelay, notAcceptedDelay)
    }

    public func start() {
        queue.async { [self] in
            guard !isStarted else {
                return
            }
            isStarted = true
            startTheQuickTries()
            // Haven counts each try that it does not accept. So a stop and a start give no new
            // try before the wait is over.
            guard let refusedTry, let wait = waitAfterTheRefusedTry else {
                connect()
                return
            }
            lose(refusedTry.status, retryAfter: wait)
        }
    }

    // Does not wait for the queue. The queue can be inside a connect that takes some seconds. The
    // caller can be the main thread. A callback can still come a moment after this.
    public func stop() {
        stopsAsked.add(1, ordering: .sequentiallyConsistent)
        queue.async { [self] in
            stopsDone += 1
            isStarted = false
            status = nil
            plannedTry += 1
            disconnect()
        }
    }

    // Haven tells a device its addresses at each connection. Portal gives them here. The next
    // connection uses them. The open connection stays.
    public func use(_ route: DeviceRoute) {
        queue.async { [self] in
            self.route = .device(route)
        }
    }

    // Tries now and does not wait for the next planned try. Portal on a device has a button for
    // this. It does nothing while the connection is open. It also does nothing after a try that
    // Haven did not accept, because Haven counts each such try. More requests during one try on
    // request do nothing. So five requests do not give five tries in a row.
    public func retryNow() {
        guard !retryIsAsked.exchange(true, ordering: .sequentiallyConsistent) else {
            return
        }
        queue.async { [self] in
            defer { retryIsAsked.store(false, ordering: .sequentiallyConsistent) }
            guard isStarted, connection == nil, waitAfterTheRefusedTry == nil else {
                return
            }
            plannedTry += 1
            status = nil
            connect()
        }
    }

    // The same try as `retryNow`, for a caller that shows its result to the user: the status
    // after the try. The status is `connecting` when the connection is not started.
    public func tryNow() async -> Status {
        await withCheckedContinuation { continuation in
            queue.async { [self] in
                if isStarted, connection == nil, waitAfterTheRefusedTry == nil {
                    plannedTry += 1
                    status = nil
                    connect()
                }
                continuation.resume(returning: status ?? .connecting)
            }
        }
    }

    // Sends a request with a new number. The answer is the message of the daemon with that number.
    // A `failed` answer throws its reason.
    public func perform(_ request: @escaping @Sendable (Int) -> LinkMessage) async throws -> LinkMessage {
        try await perform(on: nil, request)
    }

    // With a number, the request goes only through that connection.
    private func perform(on wantedConnection: Int?, _ request: @escaping @Sendable (Int) -> LinkMessage) async throws -> LinkMessage {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { [self] in
                guard let connection, wantedConnection == nil || wantedConnection == connectionNumber else {
                    continuation.resume(throwing: HavenRequestError.offline)
                    return
                }
                lastRequest += 1
                let number = lastRequest
                waiting[number] = { continuation.resume(with: $0) }
                do {
                    try connection.send(request(number))
                } catch {
                    waiting[number] = nil
                    continuation.resume(throwing: HavenRequestError.offline)
                }
            }
        }
    }

    // The answer of the Haven app to a request of `onNoteRequest`. Without a connection the answer
    // is lost. Haven then asks again on the next connection.
    public func answer(_ answer: NoteAnswer) {
        queue.async { [self] in
            try? connection?.send(.noteAnswer(answer))
        }
    }

    // The sessions that this Portal shows while nobody can see its window. An empty list means that the
    // user is back. A new connection tells Haven again.
    public func setUnwatchedWindows(_ sessions: [SessionID], unusedFor: TimeInterval) {
        queue.async { [self] in
            guard sessions != unwatched?.sessions ?? [] else {
                return
            }
            unwatched = sessions.isEmpty ? nil : (sessions, .now - .seconds(unusedFor))
            tellTheUnwatchedWindows()
        }
    }

    // A Haven of before this message closes the connection at it. The Haven of a different person must
    // not know when this user is at the Mac.
    private func tellTheUnwatchedWindows() {
        guard let connection, connection.welcome.knowsUnwatchedWindows == true, !snapshot.isForAPerson else {
            return
        }
        let unusedFor = unwatched.map { (ContinuousClock.now - $0.since) / .seconds(1) } ?? 0
        try? connection.send(.unwatchedWindows(UnwatchedWindows(sessions: unwatched?.sessions ?? [], unusedFor: unusedFor)))
    }

    // MARK: - The connection

    // True while a `stop` waits for the queue.
    private var stopWaits: Bool {
        stopsDone != stopsAsked.load(ordering: .sequentiallyConsistent)
    }

    // The seconds that are left of the wait after a try that Haven did not accept. Nil when a
    // new try can start.
    private var waitAfterTheRefusedTry: TimeInterval? {
        guard let refusedTry else {
            return nil
        }
        let left = notAcceptedDelay - (ContinuousClock.now - refusedTry.time) / .seconds(1)
        return left > 0 ? left : nil
    }

    private func connect() {
        guard isStarted, connection == nil, !stopWaits else {
            return
        }
        // A new try after a lost connection keeps the status offline until it works.
        if status == nil {
            report(.connecting)
        }
        refusedTry = nil

        let answer = Result { try DaemonConnection.open(route: route, hello: hello) }
        // A stop came during the open. The new connection closes here. The stop does the rest.
        guard !stopWaits else {
            return
        }

        do {
            let opened = try answer.get()
            try opened.send(.watch)
            connection = opened
            connectionNumber += 1

            let source = DispatchSource.makeReadSource(fileDescriptor: opened.descriptor, queue: queue)
            source.setEventHandler { [self] in
                do {
                    handle(try opened.receiveAvailable())
                } catch {
                    startTheQuickTries()
                    lose(.offline("Haven closed the connection."))
                }
            }
            source.resume()
            readSource = source

            onAddress(opened.address)
            report(.connected(HavenSnapshot.withACleanName(opened.haven)))
            handle([.welcome(opened.welcome)] + (try opened.takeBufferedMessages()))
            if unwatched != nil {
                tellTheUnwatchedWindows()
            }
        } catch let error as SystemError where error.code == ENOENT || error.code == ECONNREFUSED {
            lose(.offline(Self.notRunning))
        } catch ConnectionError.refused(let reason) {
            let shown = snapshot.isForAPerson ? ReasonForAPerson.shown(reason) : PlainText.name(reason, longest: Self.longestReason)
            lose(.refused(shown), retryAfter: retryDelay)
        } catch DeviceRouteError.notReachable {
            lose(.offline(DeviceRouteError.notReachable.description))
        } catch let error as DeviceRouteError {
            let refusal = Status.refused(error.description)
            refusedTry = (refusal, .now)
            lose(refusal, retryAfter: notAcceptedDelay)
        } catch {
            lose(.offline("\(error)"))
        }
    }

    private static let longestReason = 300

    private func startTheQuickTries() {
        quickTriesEnd = quickTries.map { .now + $0.time }
    }

    // The wait before a quick try. Nil when their time is over.
    private var quickDelay: TimeInterval? {
        guard let quickTries, let quickTriesEnd, .now < quickTriesEnd else {
            return nil
        }
        return quickTries.delay
    }

    // Without `delay`, Haven gave no answer. Then the next try can come soon.
    private func lose(_ newStatus: Status, retryAfter delay: TimeInterval? = nil) {
        disconnect()
        guard isStarted else {
            return
        }
        let soon = delay == nil ? quickDelay : nil
        if triesSoon != (soon != nil) {
            triesSoon = soon != nil
            onQuickTries(triesSoon)
        }
        report(newStatus)
        plannedTry += 1
        let number = plannedTry
        queue.asyncAfter(deadline: .now() + (delay ?? soon ?? retryDelay)) { [self] in
            // A stop or a try on request came first. That try plans the next one itself.
            guard number == plannedTry else {
                return
            }
            connect()
        }
    }

    private func report(_ newStatus: Status) {
        guard newStatus != status else {
            return
        }
        status = newStatus
        onStatus(newStatus)
    }

    private func disconnect() {
        readSource?.cancel()
        readSource = nil
        connection = nil

        let answers = waiting.values
        waiting.removeAll()
        for answer in answers {
            answer(.failure(.offline))
        }
    }

    // Haven tells a change before it answers the request that made the change. The owner gets
    // them in that order. With the answer first, the owner would still have the state of before
    // its own request when the request returns.
    private func handle(_ messages: [LinkMessage]) {
        var changed = false
        for message in messages {
            let answered: Int
            let result: Result<LinkMessage, HavenRequestError>
            switch message {
            case .done(let done):
                (answered, result) = (done.request, .success(message))
            case .memory(let memory):
                (answered, result) = (memory.request, .success(message))
            case .appearance(let appearance):
                (answered, result) = (appearance.request, .success(message))
            case .folders(let folders):
                (answered, result) = (folders.request, .success(message))
            case .programChecked(let check):
                (answered, result) = (check.request, .success(message))
            case .settings(let settings):
                (answered, result) = (settings.request, .success(message))
            case .access(let access):
                (answered, result) = (access.request, .success(message))
            case .pairing(let pairing):
                (answered, result) = (pairing.request, .success(message))
            case .filePiece(let piece):
                (answered, result) = (piece.request, .success(message))
            case .failed(let failure):
                (answered, result) = (failure.request, .failure(.failed(failure.reason)))
            case .pairingChanged(let change):
                onPairingChange(change)
                continue
            case .noteRequest(let request):
                onNoteRequest(request)
                continue
            case .settingsChanged(let settings):
                onSettingsChange(settings)
                continue
            case .pairingStarted(let pairing):
                onPairingStart(pairing)
                continue
            default:
                changed = snapshot.apply(message) || changed
                continue
            }
            if changed {
                changed = false
                onChange(snapshot)
            }
            waiting.removeValue(forKey: answered)?(result)
        }
        if changed {
            onChange(snapshot)
        }
    }
}

// The requests of Portal, with the answer that each one gives.
extension HavenConnection {
    public func addProject(name: String, folder: String) async throws -> UUID? {
        try await done { .addProject(AddProject(request: $0, name: name, folder: folder)) }.project
    }

    public func renameProject(_ project: UUID, to name: String) async throws {
        _ = try await done { .renameProject(RenameProject(request: $0, project: project, name: name)) }
    }

    // Only for a Haven with `ordersProjects`. A Haven of before this request closes the connection.
    public func orderProjects(_ projects: [UUID]) async throws {
        _ = try await done { .orderProjects(OrderProjects(request: $0, projects: projects)) }
    }

    public func removeProject(_ project: UUID) async throws {
        _ = try await done { .removeProject(RemoveProject(request: $0, project: project)) }
    }

    // With a text, Haven types that text into the program at the start. Give a text only to a
    // Haven that gave its templates: a Haven of before them starts the session without the text.
    // A Haven of before the groups starts the session directly in the project.
    // `tool` is one of the tools that the Haven gave with its templates, with the program `other`.
    public func startSession(in project: UUID, group: UUID? = nil, program: SessionProgram, tool: String? = nil, size: TerminalSize, text: String? = nil) async throws -> SessionID? {
        try await done { .startSession(StartSession(request: $0, project: project, program: program, size: size, text: text, group: group, tool: tool)) }.session
    }

    // The four requests about groups are only for a Haven with `knowsGroups`. A Haven of before
    // the groups closes the connection.
    // A Haven of before the one order ignores `before`. The group then goes after the groups.
    public func addGroup(to project: UUID, name: String, before: ProjectItem? = nil) async throws -> UUID? {
        try await done { .addGroup(AddGroup(request: $0, project: project, name: name, before: before)) }.group
    }

    // Only for a Haven with `keepsOneOrder`. A Haven of before the one order closes the
    // connection.
    public func moveGroup(_ group: UUID, before: ProjectItem?) async throws {
        _ = try await done { .moveGroup(MoveGroup(request: $0, group: group, before: before)) }
    }

    public func renameGroup(_ group: UUID, to name: String) async throws {
        _ = try await done { .renameGroup(RenameGroup(request: $0, group: group, name: name)) }
    }

    public func removeGroup(_ group: UUID, endsSessions: Bool) async throws {
        _ = try await done { .removeGroup(RemoveGroup(request: $0, group: group, endsSessions: endsSessions)) }
    }

    // A Haven of before the one order ignores `beforeGroup`. The session then goes to the end.
    public func moveSession(_ session: SessionID, to project: UUID, group: UUID?, before: SessionID? = nil, beforeGroup: UUID? = nil) async throws {
        _ = try await done {
            .moveSession(MoveSession(request: $0, session: session, project: project, group: group, before: before, beforeGroup: beforeGroup))
        }
    }

    // The three requests about a template are only for a Haven that gave its templates. A Haven
    // of before them closes the connection.
    public func saveTemplate(_ template: Template) async throws {
        _ = try await done { .saveTemplate(SaveTemplate(request: $0, template: template)) }
    }

    public func removeTemplate(_ template: UUID) async throws {
        _ = try await done { .removeTemplate(RemoveTemplate(request: $0, template: template)) }
    }

    // With `first`, those templates come first in the order that the user set by hand.
    public func orderTemplates(_ order: TemplateOrder, first: [UUID]? = nil) async throws {
        _ = try await done { .orderTemplates(OrderTemplates(request: $0, order: order, templates: first)) }
    }

    public func endSession(_ session: SessionID) async throws {
        _ = try await done { .endSession(EndSession(request: $0, session: session)) }
    }

    public func renameSession(_ session: SessionID, to name: String) async throws {
        _ = try await done { .renameSession(RenameSession(request: $0, session: session, name: name)) }
    }

    public func allowNameChange(of session: SessionID, _ allowed: Bool) async throws {
        _ = try await done { .allowNameChange(AllowNameChange(request: $0, session: session, allowed: allowed)) }
    }

    public func closeSession(_ session: SessionID) async throws {
        _ = try await done { .closeSession(CloseSession(request: $0, session: session)) }
    }

    // Gives the id of the new session. Send this only for a session with `canContinue`: a Haven
    // of before this request closes the connection.
    public func continueSession(_ session: SessionID, size: TerminalSize) async throws -> SessionID? {
        try await done { .continueSession(ContinueSession(request: $0, session: session, size: size)) }.session
    }

    // Also true for a program in the background and for a program after Ctrl+Z, because the end of
    // the shell stops them.
    public func programRuns(in session: SessionID) async throws -> Bool {
        guard case .programChecked(let check) = try await perform({ .programCheck(ProgramCheck(request: $0, session: session)) }) else {
            throw HavenRequestError.failed("Haven gave an unexpected answer.")
        }
        return check.programRuns
    }

    public func appearance() async throws -> [String] {
        guard case .appearance(let appearance) = try await perform({ .appearanceRequest(AppearanceRequest(request: $0)) }) else {
            throw HavenRequestError.failed("Haven gave an unexpected answer.")
        }
        return appearance.lines
    }

    // The folders inside a folder on the Mac with Haven. Without a path, the home folder of the user.
    public func folders(in path: String? = nil) async throws -> LinkFolders {
        guard case .folders(let folders) = try await perform({ .folderRequest(FolderRequest(request: $0, path: path)) }) else {
            throw HavenRequestError.failed("Haven gave an unexpected answer.")
        }
        return folders
    }

    public func memory() async throws -> [SessionMemory] {
        guard case .memory(let memory) = try await perform({ .memoryRequest(MemoryRequest(request: $0)) }) else {
            throw HavenRequestError.failed("Haven gave an unexpected answer.")
        }
        return memory.sessions
    }

    public func renameHaven(to name: String) async throws {
        _ = try await done { .renameHaven(RenameHaven(request: $0, name: name)) }
    }

    public func settings() async throws -> HavenSettings {
        guard case .settings(let answer) = try await perform({ .settingsRequest(SettingsRequest(request: $0)) }) else {
            throw HavenRequestError.failed("Haven gave an unexpected answer.")
        }
        return answer.settings
    }

    public func changeSettings(to settings: HavenSettings) async throws {
        _ = try await done { .changeSettings(ChangeSettings(request: $0, settings: settings)) }
    }

    // Changes only the settings that have a value. Haven keeps its own value for each other one.
    public func changeSettings(to settings: SentSettings) async throws {
        _ = try await done { .changeSettings(ChangeSettings(request: $0, settings: settings)) }
    }

    // Only for a Haven that gave the setting in its `welcome`. A Haven of before the themes of
    // Portal closes the connection.
    public func changeColorsAndFont(to colorsAndFont: ColorsAndFont) async throws {
        _ = try await done { .changeColorsAndFont(ChangeColorsAndFont(request: $0, colorsAndFont: colorsAndFont)) }
    }

    // True when a session of this Haven can open each file on the Mac.
    public func canOpenAllFiles() async throws -> Bool {
        guard case .access(let access) = try await perform({ .accessRequest(AccessRequest(request: $0)) }) else {
            throw HavenRequestError.failed("Haven gave an unexpected answer.")
        }
        return access.canOpenAllFiles
    }

    // MARK: Devices

    // Asks Haven for a new code for "Add a device". The code before it stops. Only a client on the
    // Mac with Haven can ask.
    public func startPairing(keepsAnOpenPairing: Bool = false) async throws -> LinkPairing {
        guard case .pairing(let pairing) = try await perform({ .startPairing(StartPairing(request: $0, keepsAnOpenPairing: keepsAnOpenPairing ? true : nil)) }) else {
            throw HavenRequestError.failed("Haven gave an unexpected answer.")
        }
        return pairing
    }

    // The same for a code that shares a session with a different person. Only the Haven app can ask.
    public func startPairing(for share: NewShare) async throws -> LinkPairing {
        guard case .pairing(let pairing) = try await perform({ .startPairing(StartPairing(request: $0, share: share)) }) else {
            throw HavenRequestError.failed("Haven gave an unexpected answer.")
        }
        return pairing
    }

    // The answer of the user for the device or the person that waits. With `accepted`, it gives the id
    // of the new device or the new person. `candidate` is the one that the user saw, from the pairing
    // change. `name` is the name that the user gives a person.
    @discardableResult
    public func confirmPairing(_ accepted: Bool, candidate: Int? = nil, name: String? = nil) async throws -> UUID? {
        let done = try await done { .confirmPairing(ConfirmPairing(request: $0, accepted: accepted, candidate: candidate, name: name)) }
        return done.device ?? done.person
    }

    // With `windowStaysOpen`, only the code stops. Haven then keeps the code of a device out of the window
    // "Share a session" until that window closes.
    public func cancelPairing(windowStaysOpen: Bool = false) async throws {
        _ = try await done { .cancelPairing(CancelPairing(request: $0, windowStaysOpen: windowStaysOpen ? true : nil)) }
    }

    public func removeDevice(_ device: UUID) async throws {
        _ = try await done { .removeDevice(RemoveDevice(request: $0, device: device)) }
    }

    // MARK: Sharing

    // The four requests about sharing are only for a Haven with `sharesSessions`. A Haven of before them
    // closes the connection. Only the Haven app and Portal on the Mac with Haven can share.
    public func share(_ session: SessionID, with person: UUID, for time: ShareTime, includesEarlierOutput: Bool) async throws {
        _ = try await done { .shareSession(ShareSession(request: $0, session: session, person: person, time: time, includesEarlierOutput: includesEarlierOutput)) }
    }

    // The Haven app then opens its window with the code.
    public func shareWithSomebodyNew(_ share: NewShare) async throws {
        _ = try await done { .shareWithSomebodyNew(ShareWithSomebodyNew(request: $0, share: share)) }
    }

    // Nil counts as each session or each person.
    public func stopSharing(_ session: SessionID? = nil, with person: UUID? = nil) async throws {
        _ = try await done { .stopSharing(StopSharing(request: $0, session: session, person: person)) }
    }

    // The person loses each session at once, and their Portal cannot connect again.
    public func removePerson(_ person: UUID) async throws {
        try await removeDevice(person)
    }

    // With `isBlocked`, Haven refuses Portal on the Mac with Haven until the next call without
    // it. Only a client on that Mac can ask.
    public func changeLocalPortal(isBlocked: Bool) async throws {
        _ = try await done { .changeLocalPortal(ChangeLocalPortal(request: $0, isBlocked: isBlocked)) }
    }

    // Lets Haven look at the network connections of the Mac now, for example after the user
    // turned on a VPN.
    public func checkNetworks() async throws {
        _ = try await done { .checkNetworks(CheckNetworks(request: $0)) }
    }

    // MARK: Files

    // Sends the files for a session to the Mac with Haven and gives the path of each one there. It
    // sends nothing when one of them is a folder or is too large. A task that is canceled stops
    // after the piece that is on its way.
    public func send(_ files: [OutgoingFile], for session: SessionID) async throws -> [String] {
        for file in files {
            try file.check()
        }
        var paths: [String] = []
        for file in files {
            paths.append(try await send(file, for: session))
        }
        return paths
    }

    public func send(_ file: OutgoingFile, for session: SessionID) async throws -> String {
        try file.check()
        // A photo can come from iCloud first. The connection can change during that time.
        var pieces = try await FilePieces(file)
        let connection = try await connection(with: \.takesFiles, orElse: FileSendError.havenTakesNoFiles)
        let id = UUID()
        do {
            while true {
                let piece = try pieces.next()
                try Task.checkCancellation()
                let done = try await done(on: connection) {
                    .storeFile(StoreFile(request: $0, file: id, name: file.name, bytes: piece.bytes, isLast: piece.isLast, session: session))
                }
                guard piece.isLast else {
                    continue
                }
                guard let path = done.path else {
                    throw HavenRequestError.failed("Haven gave an unexpected answer.")
                }
                return path
            }
        } catch let error as HavenRequestError {
            // Haven has nothing of the file anymore.
            throw error
        } catch {
            _ = try? await done(on: connection) {
                .storeFile(StoreFile(request: $0, file: id, name: file.name, bytes: Data(), isLast: true, isStopped: true))
            }
            throw error
        }
    }

    // Gets a file of the Mac with Haven into a new folder of `files`. The path is as the user sees
    // it in the terminal of the session. A task that is canceled stops at once, also while Haven
    // waits for a slow disk, and leaves no file.
    public func open(_ path: String, of session: SessionID, into files: OpenedFiles) async throws -> OpenedFile {
        var part: OpenedFiles.Part?
        do {
            try await read(path, of: session) { piece in
                let open = try part ?? files.start(piece)
                part = open
                try open.add(piece)
            }
            guard let part else {
                throw HavenRequestError.failed("Haven gave an unexpected answer.")
            }
            return try part.finish()
        } catch {
            part?.remove()
            throw error
        }
    }

    // Gives each piece of a file of the Mac with Haven, in its order. All of them come from one
    // connection, and a task that is canceled stops at once.
    func read(_ path: String, of session: SessionID, take: (LinkFilePiece) async throws -> Void) async throws {
        let connection = try await connection(with: \.givesFiles, orElse: FileOpenError.havenGivesNoFiles)
        var arrived = ArrivedPieces()
        while true {
            let (offset, version) = (arrived.byteCount, arrived.version)
            let piece = try await piece(on: connection) {
                .readFile(ReadFile(request: $0, session: session, path: path, offset: offset, version: version))
            }
            try arrived.add(piece)
            try await take(piece)
            if piece.isLast {
                return
            }
        }
    }

    // The complete path of a file or a folder, for Portal on the Mac with Haven. Only Haven knows the
    // folder that the program in the session uses.
    public func fullPath(of path: String, in session: SessionID) async throws -> String {
        let connection = try await connection(with: \.givesFiles, orElse: FileOpenError.havenGivesNoFiles)
        let piece = try await piece(on: connection) {
            .readFile(ReadFile(request: $0, session: session, path: path, onlyPath: true))
        }
        guard let path = piece.path else {
            throw HavenRequestError.failed("Haven gave an unexpected answer.")
        }
        return path
    }

    private func piece(on connection: Int, _ request: @escaping @Sendable (Int) -> LinkMessage) async throws -> LinkFilePiece {
        guard case .filePiece(let piece) = try await performUntilCanceled(on: connection, request) else {
            throw HavenRequestError.failed("Haven gave an unexpected answer.")
        }
        return piece
    }

    // Only the queue uses this.
    private final class CancelableRequest: @unchecked Sendable {
        var number: Int?
        var isCanceled = false
    }

    // The error of a canceled task comes at once and not with the answer of Haven. Haven can wait
    // a minute for a slow disk.
    private func performUntilCanceled(on connection: Int, _ request: @escaping @Sendable (Int) -> LinkMessage) async throws -> LinkMessage {
        let canceled = CancelableRequest()
        let cancel: @Sendable () -> Void = { [self] in
            queue.async { [self] in
                canceled.isCanceled = true
                if let number = canceled.number {
                    waiting.removeValue(forKey: number)?(.failure(.offline))
                }
            }
        }
        do {
            return try await withTaskCancellationHandler {
                try await perform(on: connection) { number in
                    canceled.number = number
                    // The task was canceled before the request had its number.
                    if canceled.isCanceled {
                        cancel()
                    }
                    return request(number)
                }
            } onCancel: {
                cancel()
            }
        } catch {
            try Task.checkCancellation()
            throw error
        }
    }

    // A Haven of before these messages closes the connection when it gets one of them. After a lost
    // connection, a new one starts with no part of a file that Portal sends. The next piece would
    // then start a file that misses its first bytes. So the caller gives the number of this
    // connection with each piece.
    private func connection(with ability: @escaping @Sendable (LinkWelcome) -> Bool?, orElse error: any Error) async throws -> Int {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { [self] in
                guard let connection else {
                    continuation.resume(throwing: HavenRequestError.offline)
                    return
                }
                guard ability(connection.welcome) == true else {
                    continuation.resume(throwing: error)
                    return
                }
                continuation.resume(returning: connectionNumber)
            }
        }
    }

    private func done(on connection: Int? = nil, _ request: @escaping @Sendable (Int) -> LinkMessage) async throws -> LinkDone {
        guard case .done(let done) = try await perform(on: connection, request) else {
            throw HavenRequestError.failed("Haven gave an unexpected answer.")
        }
        return done
    }
}
