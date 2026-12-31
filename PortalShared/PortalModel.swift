import Foundation
import HavenClient
import HavenCore
import HavenCrashReports
import HavenLink
import HavenWire
import Observation

// The sheets of the window. A question is a sheet too, as in the designs.
enum PortalSheet: Identifiable {
    // `template` is the id of the `StartTemplate` that is chosen first.
    case newSession(project: UUID?, group: UUID? = nil, template: String? = nil)
    case addProject
    case renameProject(Project)
    case renameSession(SessionSummary)
    // Only on the Mac with Haven.
    case shareSession(SessionSummary)
    case removeProject(Project)
    // The second question, when sessions of the project are active.
    case endActiveSessions(Project, [SessionSummary])
    case endSession(SessionSummary)
    // More selected sessions of the sidebar of Portal for the Mac.
    case endSessions([SessionID])
    // With sessions, from "New group…" of the menu "Move to": those sessions go into the group.
    case newGroup(project: UUID?, taking: [SessionSummary] = [])
    case renameGroup(Project, ProjectGroup)
    case removeGroup(Project, ProjectGroup)
    // The second question, when the user ends the sessions of the group and some are active.
    case endActiveGroupSessions(ProjectGroup, [SessionSummary])

    var id: String {
        switch self {
        case .newSession: "new-session"
        case .addProject: "add-project"
        case .renameProject(let project): "rename-project-\(project.id)"
        case .renameSession(let session): "rename-session-\(session.id)"
        case .shareSession(let session): "share-session-\(session.id)"
        case .removeProject(let project): "remove-\(project.id)"
        case .endActiveSessions(let project, _): "end-active-\(project.id)"
        case .endSession(let session): "end-\(session.id)"
        case .endSessions: "end-sessions"
        case .newGroup: "new-group"
        case .renameGroup(_, let group): "rename-group-\(group.id)"
        case .removeGroup(_, let group): "remove-group-\(group.id)"
        case .endActiveGroupSessions(let group, _): "end-active-group-\(group.id)"
        }
    }
}

// The state of Portal for one Haven: the connection to Haven, the projects and sessions, the
// session that the user looks at, and the open sheet or question. Portal for the Mac and Portal
// for the iPhone share it.
@Observable
final class PortalModel {
    private static let textSizeKey = "textSize"
    private static let configTextSizeKey = "configTextSize"
    static let fallbackSize = TerminalSize(columns: 120, rows: 40)

    // What Portal keeps for one Haven: the chosen session and the collapsed projects in the
    // settings of the app, and the config file of the engine. Portal for the iPhone has these
    // for each Haven. So the scope is a part of each name.
    private struct Stored {
        let selectionKey: String
        let collapsedKey: String
        let hiddenAlertKey: String
        let engineConfigName: String
        // False for the demo, which leaves nothing in the settings of the app.
        let isKept: Bool

        init(scope: String, isKept: Bool = true) {
            self.isKept = isKept
            selectionKey = "selectedSession\(scope)"
            collapsedKey = "collapsedProjects\(scope)"
            hiddenAlertKey = "hidesOfflineAlert\(scope)"
            engineConfigName = "ghostty\(scope).conf"
        }

        func remove() {
            UserDefaults.standard.removeObject(forKey: selectionKey)
            UserDefaults.standard.removeObject(forKey: collapsedKey)
            UserDefaults.standard.removeObject(forKey: hiddenAlertKey)
            EngineConfig.removeFile(named: engineConfigName)
        }
    }

    private let stored: Stored
    // False after `close` and for the demo.
    private var keepsChanges: Bool {
        stored.isKept && !isClosed
    }
    // True after `close`. The model then writes nothing anymore.
    private var isClosed = false
    // True between `stopConnection` and `startConnection`. A status that was on its way at the
    // stop arrives after it. The model drops that status.
    private var connectionIsStopped = false
    private let reports: ReportQueue<ConnectionReport>
    // The number of loads of the snapshot at the end of the last connection.
    private var loadsBeforeThisConnection = 0

    private(set) var status = HavenConnection.Status.connecting
    // True from the moment that Haven refuses this device until it accepts it again, also during the tries
    // in between. The user can have removed the device because it is lost. So the text that came before must
    // not stay on its screen.
    private(set) var hidesTheTextOfHaven = false
    // True while Portal tries again each few seconds, in the first time without a connection.
    private(set) var triesSoon = false
    // Without the sessions that the user ended and whose programs still stop. A view that reads
    // the snapshot draws again for each new title of a session. So a view that needs only one of
    // the values below reads that value.
    private(set) var snapshot = HavenSnapshot()
    private(set) var haven: HavenInfo?
    private(set) var countOfSessionsThatNeedTheUser = 0
    // One more for each new connection to Haven, when its sessions arrived. A terminal view
    // opens its session again after a lost connection. It must know first if the session still
    // runs.
    private(set) var connectionCount = 0
    private var knownSessions: Set<SessionID> = []
    @ObservationIgnored private var lastFromHaven = HavenSnapshot()
    @ObservationIgnored private let paced = PacedSnapshots()
    @ObservationIgnored private var sessionsThatStop: Set<SessionID> = []
    private(set) var havenName = "Haven"
    // True for the Haven of a different person, who shares sessions with this user. Portal then only
    // shows them. It sends no request, no key and no file to that Haven, and that Haven gives Portal no
    // notification. It never goes back to false: only a new pairing makes the Haven one of the user.
    private(set) var onlyLooks: Bool
    // The config file for the engine. Haven sends the lines. The last file stays for a start
    // without Haven.
    private(set) var engineConfig: String?
    // One more for each new content of the config file. The path of the file stays the same. So
    // a terminal view opens its session again when this number changes.
    private(set) var engineConfigCount = 0
    // The lines that Haven sent last, and the colors of the file. A new choice of "Colors and
    // font" writes the file again with the same lines.
    private var appearanceLines: [String]?
    private var writtenColors: ColorsAndFont?
    #if DEBUG
    // The config file of a look check with the sample sessions.
    private var sampleConfigName: String?
    #endif

    var sheet: PortalSheet?
    // False while Portal for the Mac runs without its window. A sheet or a question then has no
    // window to show in.
    var hasWindow = true
    var problem: String?
    // The size of the last terminal view. A new session starts with it.
    var lastTerminalSize: TerminalSize?
    // True while the session that the window of the Mac shows is wider than that window.
    var showsSmallerText = false
    // The sessions that Cmd+W or "End 4 sessions" ends or closes now. A second Cmd+W for such a
    // session does nothing, and the window does not go to such a session.
    private var sessionsThatClose: Set<SessionID> = []
    // The ended sessions that Haven starts again now. A second "Continue session" for such a
    // session does nothing.
    private var sessionsThatContinue: Set<SessionID> = []
    // The last move of sessions or change of a group. The next one waits for it.
    @ObservationIgnored var lastGroupRequest: Task<Void, Never>?
    // The session of a link that arrived before the sessions.
    private var sessionOfTheLink: SessionID?

    var selection: SessionID? {
        didSet {
            guard keepsChanges else {
                return
            }
            UserDefaults.standard.set(selection?.rawValue, forKey: stored.selectionKey)
        }
    }

    var collapsedProjects: Set<UUID> {
        didSet {
            guard keepsChanges else {
                return
            }
            UserDefaults.standard.set(collapsedProjects.map(\.uuidString), forKey: stored.collapsedKey)
        }
    }

    // The user hid the alert "... is offline." of this Haven. It stays hidden, also after a new start
    // of Portal, until the Haven has a connection again. The next time that the Haven goes offline,
    // the alert shows again.
    private(set) var hidesOfflineAlert: Bool {
        didSet {
            guard keepsChanges else {
                return
            }
            UserDefaults.standard.set(hidesOfflineAlert, forKey: stored.hiddenAlertKey)
        }
    }

    func hideOfflineAlert() {
        hidesOfflineAlert = true
    }

    // The text size of each terminal on this device. Cmd+Plus and Cmd+Minus change it.
    private(set) var textSize: TerminalTextSize {
        didSet {
            UserDefaults.standard.set(textSize.chosen, forKey: Self.textSizeKey)
            UserDefaults.standard.set(textSize.ofTheConfig, forKey: Self.configTextSizeKey)
        }
    }
    private(set) var textSizeRequest: TextSizeRequest?

    let connection: HavenConnection
    // How a terminal reaches a session of this Haven.
    private(set) var route: HavenRoute
    // Portal for the iPhone keeps the name and the addresses of the Haven for the next start.
    var onSnapshot: ((HavenSnapshot) -> Void)?
    // The connection to Haven ended. Portal for the iPhone keeps the time.
    var onConnectionEnd: (() -> Void)?
    // Each new status of the connection. Portal for the Mac follows the Haven on its Mac with it.
    var onStatus: ((HavenConnection.Status) -> Void)?
    // The address of the Haven that the connection of a device uses now.
    private(set) var addressInUse: NetworkAddress?

    // `scope` is empty for Portal on the Mac with Haven. Portal for the iPhone gives the id of
    // the Haven.
    init(connection: HavenConnection, route: HavenRoute, scope: String = "", onlyLooks: Bool = false, isKept: Bool = true) {
        let stored = Stored(scope: scope, isKept: isKept)
        self.stored = stored
        self.onlyLooks = onlyLooks
        engineConfig = onlyLooks ? EngineConfig.fileOfASharedSession : EngineConfig.existingFile(named: stored.engineConfigName)
        textSize = TerminalTextSize(
            chosen: UserDefaults.standard.object(forKey: Self.textSizeKey) as? Float,
            ofTheConfig: UserDefaults.standard.object(forKey: Self.configTextSizeKey) as? Float
        )
        selection = UserDefaults.standard.string(forKey: stored.selectionKey).flatMap(SessionID.init)
        collapsedProjects = Set((UserDefaults.standard.stringArray(forKey: stored.collapsedKey) ?? []).compactMap(UUID.init))
        hidesOfflineAlert = UserDefaults.standard.bool(forKey: stored.hiddenAlertKey)
        self.connection = connection
        self.route = route
        // One queue keeps the reports in the order of the connection. A task for each report
        // gives no fixed order. A session then can show an older state after a newer one.
        let reports = ReportQueue<ConnectionReport>()
        self.reports = reports

        #if DEBUG
        if SampleSessions.isOn {
            status = .connected(SampleSessions.haven)
            use(SampleSessions.snapshot())
            lastFromHaven = snapshot
            havenName = SampleSessions.haven.name
            // The lines of the last file of a real Haven, in a file of the look check. The file of
            // Portal Dev stays as it is.
            sampleConfigName = "\(stored.engineConfigName).sample"
            appearanceLines = EngineConfig.linesOfHaven(inFileAt: engineConfig)
            writeTheEngineConfig()
            return
        }
        #endif
        paced.show = { [weak self] in self?.changed($0) }
        connection.onStatus = { reports.give(.status($0)) }
        connection.onQuickTries = { reports.give(.quickTries($0)) }
        connection.onChange = { reports.give(.snapshot($0)) }
        connection.onAddress = { reports.give(.address($0)) }
        Task { @MainActor [weak self] in
            for await report in reports.reports {
                guard let self else {
                    return
                }
                switch report {
                case .status(let status): changed(status)
                case .quickTries(let soon): triesSoon = soon
                case .snapshot(let snapshot): paced.take(snapshot)
                case .address(let address): changed(addressInUse: address)
                }
            }
        }
        connection.start()
    }

    // The task that reads the stream waits for the next report. Without an end of the stream
    // it waits for ever, also after the model is gone.
    deinit {
        reports.finish()
    }

    private enum ConnectionReport: Sendable {
        case status(HavenConnection.Status)
        case quickTries(Bool)
        case snapshot(HavenSnapshot)
        case address(NetworkAddress?)
    }

    var isConnected: Bool {
        if case .connected = status {
            return true
        }
        return false
    }

    // True when the Haven does what this user asks.
    var takesChanges: Bool {
        isConnected && !onlyLooks
    }

    // The config file of a shared session has the rules for a program that this user does not know. So
    // Portal shows no such session when it cannot write that file.
    var hasTheRulesForATerminal: Bool {
        !onlyLooks || engineConfig != nil
    }

    var isOffline: Bool {
        switch status {
        case .offline, .refused: true
        case .connecting, .connected: false
        }
    }

    // True while the first connection after the start of Portal is not there yet.
    var isConnecting: Bool {
        status == .connecting
    }

    // The reason of a Haven that answered and did not accept this device.
    var refusal: String? {
        if case .refused(let reason) = status {
            return reason
        }
        return nil
    }

    // False without a connection, and until the sessions of this connection arrived. The
    // snapshot then has the sessions of the connection before, or none. A count of them is not
    // true.
    var knowsTheSessions: Bool {
        isConnected && connectionCount > loadsBeforeThisConnection
    }

    // Portal for the iPhone stops the connection while the app is in the background.
    func stopConnection() {
        guard takesTheReportsOfHaven else {
            return
        }
        connection.stop()
        changed(.connecting)
        connectionIsStopped = true
    }

    func startConnection() {
        guard takesTheReportsOfHaven else {
            return
        }
        connectionIsStopped = false
        connection.start()
    }

    // The sample sessions of a debug build must stay. So the model takes nothing from Haven then.
    private var takesTheReportsOfHaven: Bool {
        #if DEBUG
        !SampleSessions.isOn
        #else
        true
        #endif
    }

    // Stops the model. It does not start again. Portal for the iPhone does this for a Haven that
    // the user removed or paired again. A task of the model that still runs then writes nothing.
    //
    // With a device and a connection, Haven first gets the request to remove that device from its
    // list. The connection stops after the answer. Haven closes it when the device is this one.
    func close(removingFromHaven device: UUID? = nil) {
        let hasConnection = isConnected
        isClosed = true
        reports.finish()
        guard let device, hasConnection else {
            connection.stop()
            return
        }
        Task { [connection] in
            try? await connection.removeDevice(device)
            connection.stop()
        }
    }

    static func removeStoredState(scope: String) {
        Stored(scope: scope).remove()
    }

    // The route of a device with the addresses that Haven has now. A new terminal and the next
    // connection use it.
    func use(_ route: DeviceRoute) {
        self.route = .device(route)
        connection.use(route)
    }

    var selectedSession: SessionSummary? {
        selection.flatMap(snapshot.session)
    }

    var hasASelectedSession: Bool {
        selection.map(knownSessions.contains) ?? false
    }

    private func use(_ newSnapshot: HavenSnapshot) {
        snapshot = newSnapshot
        haven = newSnapshot.haven
        countOfSessionsThatNeedTheUser = newSnapshot.sessionsThatNeedTheUser.count
        if newSnapshot.isForAPerson, !onlyLooks {
            onlyLooks = true
            engineConfig = EngineConfig.fileOfASharedSession
        }
        connectionCount = newSnapshot.loadCount
        knownSessions = Set(newSnapshot.sessions.map(\.id))
    }

    #if DEBUG
    // Two launch arguments of a debug build, for a check of the look. With --stay-connecting the
    // model keeps the status of its start: "Connecting…". With --stay-empty it takes no
    // sessions of Haven. With --sample-sessions <name> it shows the sessions of the designs:
    // see SampleSessions.
    private static let keepsTheFirstStatus = CommandLine.arguments.contains("--stay-connecting")
    private static let keepsNoSessions = CommandLine.arguments.contains("--stay-empty")

    // The paired Haven of --sample-haven with the sample sessions under its own name. Offline, it
    // keeps them as a Haven that lost its connection does.
    func showTheSamples(asHaven name: String, offline: Bool) {
        guard SampleSessions.isOn else {
            return
        }
        let haven = HavenInfo(id: UUID(), name: name)
        showTheSamples(SampleSessions.snapshot(of: haven), of: haven, offline: offline)
    }

    func showTheSamples(_ samples: HavenSnapshot, of haven: HavenInfo, offline: Bool) {
        use(samples)
        lastFromHaven = snapshot
        havenName = haven.name
        status = offline ? .offline("No Mac answers at the sample address.") : .connected(haven)
    }

    // What Portal shows after the user removed this device in Haven.
    func showARefusal() {
        changed(.refused(DeviceRouteError.notAccepted.description))
    }
    #endif

    func projectName(of session: SessionSummary) -> String {
        snapshot.project(session.project)?.name ?? ""
    }

    // A folder on the Mac with Haven, with ~ for the home folder of the user.
    func shortPath(of folder: String) -> String {
        guard let home = snapshot.projects.first(where: \.isHomeFolder)?.folder else {
            return folder
        }
        if folder == home {
            return "~"
        }
        return folder.hasPrefix(home + "/") ? "~" + folder.dropFirst(home.count) : folder
    }

    // A session that left the sidebar also leaves the right side. The next session of the sidebar
    // takes its place, as the next tab does in a terminal app.
    private func changed(_ snapshotOfHaven: HavenSnapshot) {
        guard !isClosed else {
            return
        }
        #if DEBUG
        guard !Self.keepsNoSessions else {
            return
        }
        #endif
        lastFromHaven = snapshotOfHaven
        sessionsThatStop = sessionsThatStop.filter { snapshotOfHaven.session($0)?.isEnded == false }
        let newSnapshot = snapshotOfHaven.without(sessionsThatStop: sessionsThatStop)
        let earlier = snapshot
        use(newSnapshot)
        havenName = newSnapshot.haven?.name ?? havenName
        // The owner of the model stores what a Haven tells about itself. The sample sessions are
        // of no Haven.
        if takesTheReportsOfHaven {
            onSnapshot?(newSnapshot)
            // A crash report must not hold these names. Each Haven gives its own list.
            if stored.isKept {
                CrashReports.remember(names: snapshotOfHaven.privateNames, from: stored.selectionKey)
            }
        }
        if newSnapshot.colorsAndFont != writtenColors {
            writeTheEngineConfig()
        }
        sessionsThatClose = sessionsThatClose.filter(newSnapshot.listsSession)
        closeQuestionOfASessionThatEnded()
        revealSessionOfTheLink()
        guard let selection, newSnapshot.isLoaded, !newSnapshot.listsSession(selection) else {
            return
        }
        // The session that continues an ended session takes its place, not a neighbor. This
        // applies to each Portal that shows the ended session, not only to the one that asked.
        if let continued = newSnapshot.sessionThatContinues(selection) {
            expandThePlace(of: continued.id)
            self.selection = continued.id
            return
        }
        self.selection = newSnapshot.neighbor(of: selection, in: earlier, collapsed: collapsedProjects, closing: sessionsThatClose)
    }

    // The question "End session?" and the rename sheet have no use after the end of their session.
    private func closeQuestionOfASessionThatEnded() {
        switch sheet {
        case .endSession(let session), .renameSession(let session), .shareSession(let session):
            if snapshot.session(session.id)?.isEnded != false {
                sheet = nil
            }
        case .endSessions(let sessions):
            if runningSessions(sessions).isEmpty {
                sheet = nil
            }
        default:
            break
        }
    }

    // The sessions of the question "End 4 sessions?" that still run.
    func runningSessions(_ ids: [SessionID]) -> [SessionSummary] {
        ids.compactMap(snapshot.session).filter { !$0.isEnded }
    }

    private func changed(addressInUse address: NetworkAddress?) {
        guard !connectionIsStopped else {
            return
        }
        addressInUse = address
    }

    private func changed(_ newStatus: HavenConnection.Status) {
        guard !isClosed, !connectionIsStopped else {
            return
        }
        #if DEBUG
        guard !Self.keepsTheFirstStatus else {
            return
        }
        #endif
        let hadConnection = isConnected
        status = newStatus
        onStatus?(newStatus)
        guard case .connected = newStatus else {
            if refusal != nil {
                hidesTheTextOfHaven = true
            }
            addressInUse = nil
            loadsBeforeThisConnection = snapshot.loadCount
            if hadConnection {
                onConnectionEnd?()
            }
            return
        }
        hidesTheTextOfHaven = false
        if hidesOfflineAlert {
            hidesOfflineAlert = false
        }
        Task {
            await loadAppearance()
        }
    }

    private func loadAppearance() async {
        guard !onlyLooks, let lines = try? await connection.appearance(), !isClosed else {
            return
        }
        appearanceLines = lines
        writeTheEngineConfig()
    }

    // The lines of Haven with the colors of the setting "Colors and font". A Haven of before the
    // themes gives no setting: its Ghostty config applies.
    private func writeTheEngineConfig() {
        guard !onlyLooks, let lines = appearanceLines else {
            return
        }
        let colors = snapshot.colorsAndFont
        var name = stored.engineConfigName
        #if DEBUG
        name = sampleConfigName ?? name
        #endif
        guard let written = EngineConfig.write(lines: lines, colors: colors, toFileNamed: name) else {
            return
        }
        writtenColors = colors
        engineConfig = written.path
        if written.isChanged {
            engineConfigCount += 1
        }
    }

    // MARK: - Colors and font

    // Nil for a Haven of before the themes of Portal. Its Ghostty config is then the only choice.
    var colorsAndFont: ColorsAndFont? {
        snapshot.colorsAndFont
    }

    // Haven stores the choice and tells each other device. The file of the engine follows the
    // snapshot, so a choice on a different device changes this one too. The screens show the
    // themes only for a Haven that gave the setting.
    func changeColorsAndFont(to choice: ColorsAndFont) {
        guard let current = snapshot.colorsAndFont, choice != current else {
            return
        }
        #if DEBUG
        // The sample sessions of a look check are of no Haven. The choice stays in this model.
        if SampleSessions.isOn {
            var withTheChoice = snapshot
            withTheChoice.apply(.colorsAndFontChanged(ColorsAndFontChange(colorsAndFont: choice)))
            changed(withTheChoice)
            return
        }
        #endif
        run { [self] in
            try await connection.changeColorsAndFont(to: choice)
        }
    }

    // MARK: - The keys and the text size

    func showSession(_ step: SidebarStep) {
        guard let next = snapshot.sidebarSession(step, from: selection, collapsed: collapsedProjects) else {
            return
        }
        selection = next
    }

    func terminalReported(_ size: TerminalTextSize) {
        if size != textSize {
            textSize = size
        }
    }

    // The text size is one setting of this device for each Haven. Portal for the Mac has a model
    // for each Haven in one window. A model whose Haven the window shows again takes the size
    // that a different model stored in the meantime.
    func takeTheStoredTextSize() {
        let stored = TerminalTextSize(
            chosen: UserDefaults.standard.object(forKey: Self.textSizeKey) as? Float,
            ofTheConfig: UserDefaults.standard.object(forKey: Self.configTextSizeKey) as? Float
        )
        if stored != textSize {
            textSize = stored
        }
    }

    // The menu of a session on the Mac asks for a step of the text size. The terminal view of the
    // window does the step. The number tells it that the request is new.
    func changeTextSize(_ step: TextSizeStep) {
        textSizeRequest = TextSizeRequest(change: .step(step), number: (textSizeRequest?.number ?? 0) + 1)
    }

    // The settings window of the Mac sets a size. A new terminal starts with it, and an open
    // terminal takes it at once. The size of the config is no choice of the user.
    func setTextSize(_ size: Float) {
        let isTheSizeOfTheConfig = textSize.ofTheConfig.map { abs($0 - size) < 0.01 } ?? false
        textSize = TerminalTextSize(chosen: isTheSizeOfTheConfig ? nil : size, ofTheConfig: textSize.ofTheConfig)
        textSizeRequest = TextSizeRequest(change: .size(size), number: (textSizeRequest?.number ?? 0) + 1)
    }

    // MARK: - A link from the Haven app

    // A click on a session in the menu bar panel of Haven opens this link. Portal can start
    // because of the link. Then the sessions are not there yet. The session shows when they
    // arrive.
    func open(_ link: URL) {
        guard case .session(let id) = PortalLink(link) else {
            return
        }
        guard !snapshot.isLoaded || snapshot.listsSession(id) else {
            return
        }
        show(id)
    }

    // A link and the menu bar item choose a session from outside the window. An open sheet is
    // about the session before, so it closes.
    func show(_ id: SessionID) {
        sheet = nil
        selection = id
        sessionOfTheLink = id
        revealSessionOfTheLink()
    }

    // The session can be in a collapsed project. The sidebar must show the row of the chosen session.
    private func revealSessionOfTheLink() {
        guard let id = sessionOfTheLink, snapshot.isLoaded else {
            return
        }
        sessionOfTheLink = nil
        expandThePlace(of: id)
    }

    func expandThePlace(of id: SessionID) {
        if let session = snapshot.session(id) {
            expand(session.project, group: snapshot.group(of: session)?.id)
        }
    }

    // The sidebar shows the rows of this project, and of this group of it.
    func expand(_ project: UUID, group: UUID?) {
        collapsedProjects.subtract([project, group].compactMap { $0 })
    }

    // MARK: - Actions

    // Runs a request. A failure shows its reason to the user.
    //
    // The screens show no action for the session of a different person. An action that gets here anyway,
    // for example with a key, does nothing.
    @discardableResult
    func run(_ work: @escaping () async throws -> Void) -> Task<Void, Never> {
        Task {
            guard !onlyLooks else {
                return
            }
            do {
                try await work()
            } catch {
                problem = error.localizedDescription
            }
        }
    }

    // With a text, Haven types that text into the program at the start of the session. A group is
    // only for a Haven that knows the groups.
    func startSession(in project: UUID, group: UUID? = nil, program: SessionProgram, tool: String? = nil, text: String? = nil) {
        let size = lastTerminalSize ?? Self.fallbackSize
        let group = snapshot.knowsGroups ? group : nil
        run { [self] in
            if let id = try await connection.startSession(in: project, group: group, program: program, tool: tool, size: size, text: text) {
                expand(project, group: group)
                selection = id
            }
        }
    }

    // MARK: - Files

    // False without a first connection, and for a Haven of before the files.
    var takesFiles: Bool {
        snapshot.takesFiles
    }

    // Sends the files to the Mac with Haven and gives their paths there. A Haven of before the
    // files gets nothing, and the user gets the reason before Portal reads a file.
    func send(_ files: [OutgoingFile], for session: SessionID) async throws -> [String] {
        guard takesChanges else {
            throw HavenRequestError.offline
        }
        guard takesFiles else {
            throw FileSendError.havenTakesNoFiles
        }
        return try await connection.send(files, for: session)
    }

    // False without a first connection, and for a Haven of before the message for a file.
    var givesFiles: Bool {
        snapshot.givesFiles
    }

    // Gets a copy of a file of the Mac with Haven. A Haven of before the message gets no request, and
    // the user gets the reason.
    func open(_ path: String, of session: SessionID, into files: OpenedFiles) async throws -> OpenedFile {
        guard takesChanges else {
            throw HavenRequestError.offline
        }
        return try await connection.open(path, of: session, into: files)
    }

    // The files next to an HTML file that came from `open`.
    func folder(of file: OpenedFile, in session: SessionID) -> PageFolder? {
        PageFolder(of: file, in: session, on: connection)
    }

    // MARK: - Templates

    // The templates of the user. Nil from a Haven of before the templates. Portal then shows
    // only the two fixed templates, and it sends no request about a template.
    var templates: TemplateList? {
        snapshot.templates
    }

    // Adds the template, or changes the template with the same id.
    func save(_ template: Template) async throws {
        try await changeTemplates { try $0.save(template) } onHaven: { [connection] in
            try await connection.saveTemplate(template)
        }
    }

    func removeTemplate(_ id: UUID) async throws {
        try await changeTemplates { $0.remove(id) } onHaven: { [connection] in
            try await connection.removeTemplate(id)
        }
    }

    // With `first`, those templates come first in the order that the user set by hand.
    func orderTemplates(_ order: TemplateOrder, first: [UUID]? = nil) async throws {
        try await changeTemplates { templates in
            templates.order = order
            if let first {
                templates.put(first: first)
            }
        } onHaven: { [connection] in
            try await connection.orderTemplates(order, first: first)
        }
    }

    // The sample templates of a look check are of no Haven. A change of them stays in this model.
    private func changeTemplates(_ change: (inout TemplateList) throws -> Void, onHaven request: () async throws -> Void) async throws {
        #if DEBUG
        if SampleSessions.isOn {
            var templates = snapshot.templates ?? TemplateList()
            try change(&templates)
            var withTheChange = snapshot
            withTheChange.apply(.templatesChanged(templates))
            changed(withTheChange)
            return
        }
        #endif
        // A Haven of before the templates closes the connection on a request about a template.
        guard snapshot.templates != nil else {
            throw isConnected ? TemplateProblem.havenIsTooOld : HavenRequestError.offline
        }
        try await request()
        // Haven tells the new templates before it answers. The answer comes back on a different
        // path than that report, so it can be here first. The caller then would read the
        // templates of before its own request, and the window "Templates" would show the old
        // text of a template again.
        await reports.theReaderHasEachReport()
    }

    func addProject(name: String, folder: String) {
        run { [self] in
            _ = try await connection.addProject(name: name, folder: folder)
        }
    }

    func runningSessions(of project: Project) -> [SessionSummary] {
        snapshot.sessions.filter { $0.project == project.id && !$0.isEnded }
    }

    // The first question names the sessions that end. When sessions are active, the second
    // question takes its place.
    func confirmRemoval(of project: Project) {
        let active = activeSessions(of: project)
        guard !active.isEmpty else {
            sheet = nil
            remove(project)
            return
        }
        sheet = .endActiveSessions(project, active)
    }

    func remove(_ project: Project) {
        run { [self] in
            try await connection.removeProject(project.id)
        }
    }

    func end(_ session: SessionSummary) {
        end([session.id])
    }

    // Haven asks each program to stop and stops it by force after 3 seconds. The sessions leave this
    // Portal at once, and their programs stop in the background. A session comes back when Haven did
    // not get its request, and when it still runs after a time in which each program is gone. A
    // session that ended by itself in the meantime needs no request.
    func end(_ sessions: [SessionID]) {
        guard !onlyLooks else {
            return
        }
        let ids = runningSessions(sessions).map(\.id)
        sessionsThatStop.formUnion(ids)
        changed(lastFromHaven)
        run { [self] in
            defer { showAgainLater(ids.filter(sessionsThatStop.contains)) }
            try await requestEach(ids, onFailure: showAgain) { [connection] in try await connection.endSession($0) }
        }
    }

    private static let longestStop = Duration.seconds(10)

    private func showAgainLater(_ sessions: [SessionID]) {
        Task {
            try? await Task.sleep(for: Self.longestStop)
            sessions.forEach(showAgain)
        }
    }

    private func showAgain(_ session: SessionID) {
        if sessionsThatStop.remove(session) != nil {
            changed(lastFromHaven)
        }
    }

    // For a session that crashed or that Haven lost.
    func close(_ session: SessionSummary) {
        run { [self] in
            try await connection.closeSession(session.id)
        }
    }

    // The ended sessions of the selection.
    func close(_ sessions: [SessionSummary]) {
        guard !onlyLooks else {
            return
        }
        let ids = sessions.map(\.id)
        sessionsThatClose.formUnion(ids)
        run { [self] in
            try await requestEach(ids.filter(snapshot.listsSession), onFailure: { sessionsThatClose.remove($0) }) { [connection] in
                try await connection.closeSession($0)
            }
        }
    }

    // One session that Haven cannot end or close keeps no other one open. The user gets the first
    // reason one time, after the last request.
    private func requestEach(_ sessions: [SessionID], onFailure: (SessionID) -> Void, _ request: (SessionID) async throws -> Void) async throws {
        var firstError: (any Error)?
        for session in sessions {
            do {
                try await request(session)
            } catch {
                onFailure(session)
                firstError = firstError ?? error
            }
        }
        if let firstError {
            throw firstError
        }
    }

    // Haven starts the AI tool of an ended session again with its conversation. The new session
    // arrives with the sessions of Haven and takes the place of the ended one there.
    func continueSession(_ session: SessionSummary) {
        guard !onlyLooks, !sessionsThatContinue.contains(session.id) else {
            return
        }
        #if DEBUG
        if SampleSessions.isOn {
            for step in SampleSessions.continued(session, in: snapshot) {
                changed(step)
            }
            return
        }
        #endif
        sessionsThatContinue.insert(session.id)
        let size = lastTerminalSize ?? Self.fallbackSize
        run { [self] in
            defer { sessionsThatContinue.remove(session.id) }
            _ = try await connection.continueSession(session.id, size: size)
        }
    }

    // Cmd+W, as in a terminal app on the Mac. A terminal with only its shell ends at once. Claude
    // Code, and a terminal in which a program runs, ask first. A crashed session closes. False
    // when no session is chosen, so the window can close. The same for the session of a different
    // person, which this user cannot end.
    @discardableResult
    func closeSelectedSession() -> Bool {
        guard !onlyLooks, let session = selectedSession else {
            return false
        }
        guard !sessionsThatClose.contains(session.id) else {
            return true
        }
        guard !session.isEnded else {
            closeOnce(session) { [self] in try await connection.closeSession(session.id) }
            return true
        }
        guard session.program == .terminal else {
            sheet = .endSession(session)
            return true
        }

        sessionsThatClose.insert(session.id)
        Task {
            let programRuns = (try? await connection.programRuns(in: session.id)) ?? true
            sessionsThatClose.remove(session.id)
            // The session can end during the question to Haven. The user can open a sheet or
            // close the window in that time.
            guard snapshot.session(session.id)?.isEnded == false, sheet == nil, hasWindow else {
                return
            }
            if programRuns {
                sheet = .endSession(session)
            } else {
                end(session)
            }
        }
        return true
    }

    // The session leaves the set when it leaves the sidebar, or here when the request fails.
    private func closeOnce(_ session: SessionSummary, _ request: @escaping () async throws -> Void) {
        sessionsThatClose.insert(session.id)
        run { [self] in
            do {
                try await request()
            } catch {
                sessionsThatClose.remove(session.id)
                throw error
            }
        }
    }

    // A name from the user turns the switch off. A switch that the user turns on gives the
    // session the title of its program again.
    func rename(_ session: SessionSummary, to name: String, programCanChangeTheName: Bool) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        run { [self] in
            if programCanChangeTheName {
                try await connection.allowNameChange(of: session.id, true)
                return
            }
            if !name.isEmpty, name != session.name {
                try await connection.renameSession(session.id, to: name)
                return
            }
            if session.programCanChangeTheName {
                try await connection.allowNameChange(of: session.id, false)
            }
        }
    }

    func rename(_ project: Project, to name: String) {
        run { [self] in
            try await connection.renameProject(project.id, to: name)
        }
    }
}
