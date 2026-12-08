import AppKit
import Foundation
import HavenClient
import HavenCore
import HavenLink
import HavenWire
import Observation
import os

// The state of the Haven app: what the daemon reports, the memory of each session and the
// settings. The app is a client of the daemon, as Portal is. It holds no state of its own.
@Observable
final class HavenModel {
    static let firstRunDoneKey = "firstRunDone"
    static let firstRunArgument = "--first-run"

    private static let log = Logger(subsystem: HavenIdentifiers.haven, category: "app")

    let daemon = BackgroundService.daemon()
    let login = BackgroundService.login()

    private(set) var status = HavenConnection.Status.connecting
    private(set) var snapshot = HavenSnapshot()
    private(set) var memory: [SessionID: UInt64] = [:]
    // Nil until the daemon gave the settings.
    private(set) var settings: HavenSettings?
    private(set) var canOpenAllFiles = false
    private(set) var portalIsInstalled = false
    var problem: String?

    private let connection = HavenConnection(client: .havenApp, name: "Haven app")
    private var restartedTheDaemonAfterARefusal = false

    // The first run shows at each start until the user clicks "Done". The launch argument shows it
    // again. It changes nothing by itself: each setting starts at its current value.
    static var needsFirstRun: Bool {
        !firstRunIsDone || CommandLine.arguments.contains(firstRunArgument)
    }

    static var firstRunIsDone: Bool {
        UserDefaults.standard.bool(forKey: firstRunDoneKey)
    }

    init() {
        connection.onStatus = { [weak self] status in
            Task { @MainActor in self?.changed(status) }
        }
        connection.onChange = { [weak self] snapshot in
            Task { @MainActor in self?.changed(snapshot) }
        }
    }

    // A new user first reads in the first run why Haven runs in the background. The user clicks
    // "Allow" there. After the first run, and on a Mac where havend is registered already, each
    // start makes sure that the registration is correct.
    func start() {
        if Self.firstRunIsDone || daemon.isOn {
            daemon.registerIfNeeded()
        }
        refreshPortal()
        connection.start()
    }

    func finishFirstRun() {
        UserDefaults.standard.set(true, forKey: Self.firstRunDoneKey)
    }

    // MARK: - What the panel shows

    var isConnected: Bool {
        if case .connected = status {
            return true
        }
        return false
    }

    // True when the app has no connection to the daemon after its first try.
    var isOffline: Bool {
        switch status {
        case .offline, .refused: true
        case .connecting, .connected: false
        }
    }

    var havenName: String {
        snapshot.haven?.name ?? ""
    }

    // The sessions in the order of the sidebar of Portal: by project, then by start time.
    var listedSessions: [SessionSummary] {
        snapshot.projects.flatMap { snapshot.listedSessions(of: $0.id) }
    }

    var runningSessionCount: Int {
        snapshot.sessions.count { !$0.isEnded }
    }

    var totalMemory: UInt64 {
        memory.values.reduce(0, +)
    }

    func projectName(of session: SessionSummary) -> String {
        snapshot.project(session.project)?.name ?? ""
    }

    // Portal can be installed or removed while Haven runs. So the panel asks at each open.
    func refreshPortal() {
        portalIsInstalled = NSWorkspace.shared.urlForApplication(toOpen: PortalLink.probe()) != nil
    }

    func open(_ session: SessionSummary) {
        NSWorkspace.shared.open(PortalLink.session(session.id).url())
    }

    func loadMemory() async {
        guard let sessions = try? await connection.memory() else {
            return
        }
        memory = Dictionary(sessions.map { ($0.session, $0.bytes) }) { first, _ in first }
    }

    // MARK: - Settings

    func rename(to name: String) {
        run { [self] in
            try await connection.renameHaven(to: name)
        }
    }

    // The switch shows the new value at once. When the daemon does not take it, the old value
    // comes back.
    //
    // The app changes one setting. So it sends each other setting as the daemon has it now.
    func setKeepsMacAwake(_ on: Bool) {
        let earlier = settings
        settings?.keepsMacAwake = on
        run { [self] in
            do {
                var changed = try await connection.settings()
                changed.keepsMacAwake = on
                settings = changed
                try await connection.changeSettings(to: changed)
            } catch {
                settings = earlier
                await loadSettings()
                throw error
            }
        }
    }

    func loadSettings() async {
        if let loaded = try? await connection.settings() {
            settings = loaded
        }
    }

    // MARK: - Access to all files

    // A session gets the access of the daemon. So the daemon gives the answer.
    func checkFileAccess() async {
        guard isConnected, let daemonAnswer = try? await connection.canOpenAllFiles() else {
            canOpenAllFiles = false
            return
        }
        canOpenAllFiles = daemonAnswer
    }

    func openFileAccessSettings() {
        guard let link = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") else {
            return
        }
        NSWorkspace.shared.open(link)
    }

    // MARK: - The connection

    private func changed(_ newStatus: HavenConnection.Status) {
        status = newStatus

        switch newStatus {
        case .connected:
            Task {
                await loadSettings()
                await loadMemory()
            }
        case .refused(let reason):
            memory = [:]
            startTheDaemonOfThisAppAgain(after: reason)
        case .connecting, .offline:
            memory = [:]
        }
    }

    // The havend that runs does not accept this app. That happens after an update: the old havend
    // still runs and has a different version of the messages. The app holds the havend that fits.
    // So the app starts havend again, one time. Each session continues.
    private func startTheDaemonOfThisAppAgain(after reason: String) {
        guard !restartedTheDaemonAfterARefusal else {
            return
        }
        restartedTheDaemonAfterARefusal = true
        Self.log.notice("havend refused the app: \(reason, privacy: .public) The app starts havend again.")
        Task {
            await daemon.restart()
        }
    }

    private func changed(_ newSnapshot: HavenSnapshot) {
        snapshot = newSnapshot
        let listed = Set(newSnapshot.sessions.filter { !$0.isEnded }.map(\.id))
        memory = memory.filter { listed.contains($0.key) }
    }

    // Runs a request. A failure shows its reason to the user.
    private func run(_ work: @escaping () async throws -> Void) {
        Task {
            do {
                try await work()
            } catch HavenRequestError.offline {
                problem = "Haven does not run at the moment. Try again when it runs."
            } catch {
                problem = error.localizedDescription
            }
        }
    }
}
