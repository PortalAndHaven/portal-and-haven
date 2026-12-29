import AppKit
import CloudKit
import Foundation
import HavenClient
import HavenCore
import HavenCrashReports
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
    private static let earlierAwakeChoiceKey = "awakeChoiceBeforeAlwaysAwake"
    private static let blockedDeviceNoticeKey = "blockedDeviceNotice"

    private static let log = Logger(subsystem: HavenIdentifiers.haven, category: "app")

    // The havend that macOS starts for this app. The launchd job names the same file.
    private static let buildsOfTheDaemonInThisApp = ProgramBuild.builds(inProgramAt: Bundle.main.bundleURL.appending(path: "Contents/Helpers/havend"))

    // What the tab General tells about iCloud, which carries the notifications to the devices.
    enum ICloudState {
        case works
        // The Mac is not signed in to iCloud.
        case noAccount
        // The Mac has an account, and iCloud did not do the last request about a note.
        case failed
    }

    // Why the Mac goes to sleep with its lid closed, while the user wants it awake.
    enum LidProblem {
        // The user did not turn on the helper of Haven in Login Items yet.
        case needsApproval
        case notPossible
    }

    private static let vpnNoticeDelay = Duration.seconds(60)

    let daemon = BackgroundService.daemon()
    let login = BackgroundService.login()
    let lidHelper = BackgroundService.lidHelper()
    let aiTools = AITools()
    let terminalCommand = TerminalCommandSetting()
    let notifications = HavenNotifications()

    private(set) var iCloud = ICloudState.works
    private(set) var status = HavenConnection.Status.connecting
    private(set) var snapshot = HavenSnapshot()
    @ObservationIgnored private let paced = PacedSnapshots()
    // Haven sends one `state` at the start of each connection. So a higher count in the snapshot
    // means that the state of this connection arrived.
    private var loadCountBeforeThisConnection = 0
    private(set) var memory: [SessionID: UInt64] = [:]
    // Nil until the daemon gave the settings.
    private(set) var settings: HavenSettings? {
        didSet {
            followTheVPN()
            followTheLidHelper()
        }
    }
    private var foundLidProblem: LidProblem?
    private var lidWatch: Task<Void, Never>?
    private(set) var canOpenAllFiles = false
    private(set) var portalIsInstalled = false
    // What the window "Add a device" shows. Nil while that window is closed.
    private(set) var pairing: PairingStage? {
        didSet {
            // The notification is only news while the device waits.
            if oldValue?.waitsForTheUser == true, pairing?.waitsForTheUser != true {
                notifications.takeBackThePairingNotice()
            }
            announceTheCodeForAMac()
        }
    }
    // The session that the code of that window is for. The one who uses the code is then a different
    // person who can only look. Nil while the window adds a device of the user.
    private(set) var shareOfThePairing: NewShare?
    // What macOS says about the Bonjour service of "Add a device". A Mac on the same network
    // finds this Haven through that service.
    private(set) var localNetwork = PairingAnnouncer.State.off
    // Made at the first code for a Mac. So an app that never shows such a code never asks macOS
    // for the local network.
    @ObservationIgnored private var pairingAnnouncer: PairingAnnouncer?
    // True between a click on "Confirm" and the answer of the daemon.
    private(set) var isConfirmingPairing = false
    // One more for each pairing that the haven tool started. The window "Add a device" then opens.
    private(set) var pairingsOfTheTool = 0
    // One more for each click that asks for the tab "Devices". The settings window then opens.
    private(set) var requestsForTheDevicesTab = 0
    // True until the settings window shows that tab.
    var wantsTheDevicesTab = false
    private var blockedDeviceNotice = HavenModel.storedBlockedDeviceNotice() {
        didSet {
            if blockedDeviceNotice != oldValue {
                saveTheBlockedDeviceNotice()
            }
        }
    }
    var problem: String?

    private static let codesWithoutAClick = 3

    // Only a build with the iCloud entitlement can write a note. A build with no signature has none.
    private let connection = HavenConnection(client: .havenApp, name: "Haven app", writesNotes: CloudNoteStore.appCanUseICloud)
    private let noteWriter = NoteWriter(store: CloudNoteStore(), ledger: DefaultsNoteLedger())
    // The wait before the notification about a VPN that is off. A VPN that comes back in that
    // time gives no notification.
    private var vpnNoticeWait: Task<Void, Never>?
    private var toldThatTheVPNIsOff = false
    // One more for each connection that closed.
    private var connectionCount = 0
    private var lastChangeOfTheSettings: Task<Void, Never>?
    private var restartedTheDaemonThatDoesNotFit = false
    private var launchJobWatch: Task<Void, Never>?
    private static let timeBetweenLaunchJobLooks = Duration.seconds(10)
    private var codesShown = 0
    // Goes up at each new code and at each stop. An answer of the daemon for an earlier round is
    // too late and changes nothing.
    private var pairingRound = 0

    // The first run shows at each start until the user clicks "Done". The launch argument shows it
    // again. It changes nothing by itself: each setting starts at its current value.
    static var needsFirstRun: Bool {
        !firstRunIsDone || CommandLine.arguments.contains(firstRunArgument)
    }

    static var firstRunIsDone: Bool {
        UserDefaults.standard.bool(forKey: firstRunDoneKey)
    }

    private enum ConnectionReport: Sendable {
        case status(HavenConnection.Status)
        case snapshot(HavenSnapshot)
        case settings(HavenSettings)
        case pairingOfTheTool(LinkPairing)
        case pairing(PairingChange)
        case note(NoteRequest)
    }

    init() {
        // One stream keeps the reports in the order of the connection. `waitsForTheStateOfHaven`
        // compares a status with the snapshots that came after it. A task for each report gives
        // no fixed order.
        let (reports, reporter) = AsyncStream.makeStream(of: ConnectionReport.self)
        // One loop does the requests for the notes in the order of Haven. A delete of a note must
        // not pass the write of that note. Each request keeps the number of its connection.
        let (noteRequests, noteAsker) = AsyncStream.makeStream(of: (request: NoteRequest, connection: Int).self)
        paced.show = { [weak self] in self?.changed($0) }
        connection.onStatus = { reporter.yield(.status($0)) }
        connection.onChange = { reporter.yield(.snapshot($0)) }
        connection.onSettingsChange = { reporter.yield(.settings($0)) }
        connection.onPairingStart = { reporter.yield(.pairingOfTheTool($0)) }
        connection.onPairingChange = { reporter.yield(.pairing($0)) }
        connection.onNoteRequest = { reporter.yield(.note($0)) }
        Task { @MainActor [weak self] in
            for await report in reports {
                guard let self else {
                    return
                }
                switch report {
                case .status(let status): changed(status)
                case .snapshot(let snapshot): paced.take(snapshot)
                case .settings(let changed): settings = changed
                case .pairingOfTheTool(let started): show(started)
                case .pairing(let change): changed(change)
                case .note(let request): noteAsker.yield((request, connectionCount))
                }
            }
        }
        Task { @MainActor [weak self, connection, noteWriter] in
            for await asked in noteRequests {
                let outcome = await noteWriter.handle(asked.request)
                guard let self else {
                    return
                }
                // After a new start, Haven counts its requests from 1 again. An answer for the
                // connection before it can then have the number of a new request. Haven asks
                // again on the new connection for each request that got no answer.
                if asked.connection == connectionCount {
                    connection.answer(outcome.answer)
                }
                took(outcome)
            }
        }
        notifications.openVPNSettings = { [weak self] in
            self?.openVPNSettings()
        }
        notifications.showDevices = { [weak self] in
            self?.wantsTheDevicesTab = true
            self?.requestsForTheDevicesTab += 1
        }

        #if DEBUG
        if DebugLaunch.showsAProblem {
            problem = "Haven isn't running right now. Try again once it's running."
        }
        if let sample = DebugLaunch.sampleICloud {
            iCloud = sample
        }
        #endif
    }

    // A new user first reads in the first run why Haven runs in the background. The user clicks
    // "Allow" there. After the first run, and on a Mac where havend is registered already, each
    // start makes sure that the registration is correct.
    func start() {
        if Self.firstRunIsDone || daemon.isOn {
            daemon.registerIfNeeded()
        }
        followTheLaunchJob()
        refreshPortal()
        AppPairOnThisMac.shared.refreshAtEachStartOfPortal()
        aiTools.bringPluginsUpToDate()
        terminalCommand.bringUpToDate()
        notifications.start()
        #if DEBUG
        DebugLaunch.showASampleNotification(with: notifications)
        #endif
        followTheICloudAccount()
        connection.start()
    }

    // With the settings of an older launchd job, a new havend cannot run. So this does not wait for a
    // connection. It looks again later, because macOS can refuse a registration for a moment, and the
    // user can turn Haven on in Login Items after an update.
    private func followTheLaunchJob() {
        launchJobWatch?.cancel()
        launchJobWatch = Task { [weak self] in
            while !Task.isCancelled, let self {
                daemon.refresh()
                if daemon.needsANewRegistration {
                    Self.log.notice("The launchd job of havend has a new file. The app registers it again.")
                    await daemon.renewTheRegistration()
                } else if Self.firstRunIsDone, !daemon.isOn {
                    daemon.registerIfNeeded()
                }
                try? await Task.sleep(for: Self.timeBetweenLaunchJobLooks)
            }
        }
    }

    func finishFirstRun() {
        UserDefaults.standard.set(true, forKey: Self.firstRunDoneKey)
    }

    static func forgetTheFirstRun() {
        UserDefaults.standard.removeObject(forKey: firstRunDoneKey)
        AITools.forgetTheChoice()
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

    // Before Haven gave its state, the lists of the snapshot are empty or they are those of the
    // connection before. So a screen must not say "No devices" or "No sessions" then.
    var waitsForTheStateOfHaven: Bool {
        switch status {
        case .connecting: true
        case .connected: snapshot.loadCount == loadCountBeforeThisConnection
        case .offline, .refused: false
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
        #if DEBUG
        guard !DebugLaunch.hidesPortal else {
            return
        }
        #endif
        portalIsInstalled = NSWorkspace.shared.urlForApplication(toOpen: PortalLink.probe()) != nil
    }

    func open(_ session: SessionSummary) {
        NSWorkspace.shared.open(PortalLink.session(session.id).url())
    }

    func openPortal() {
        guard let portal = NSWorkspace.shared.urlForApplication(toOpen: PortalLink.probe()) else {
            return
        }
        NSWorkspace.shared.openApplication(at: portal, configuration: NSWorkspace.OpenConfiguration())
    }

    func updatePortal() {
        guard AppPairOnThisMac.shared.portalKnowsTheUpdateLink else {
            WebLinkOpener.open(AppUpdates.newestRelease)
            return
        }
        NSWorkspace.shared.open(PortalLink.checkForUpdates.url())
    }

    // Portal for the Mac is a download from GitHub.
    func openPortalPage() {
        guard let page = URL(string: "https://github.com/PortalAndHaven/portal-and-haven") else {
            return
        }
        WebLinkOpener.open(page)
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
    func setAwakeTime(_ time: AwakeTime) {
        changeSettings { $0.awakeTime = time }
    }

    func setAwakeWithLidClosed(_ on: Bool) {
        setSwitch(\.awakeWithLidClosed, to: on)
    }

    var awake: AwakeState? {
        #if DEBUG
        if let sample = DebugLaunch.sampleAwake {
            return sample.state
        }
        #endif
        return snapshot.awake
    }

    var awakeChoice: AwakeChoice {
        #if DEBUG
        if let sample = DebugLaunch.sampleAwake {
            return sample.choice
        }
        #endif
        return settings?.awakeChoice ?? .standard
    }

    private var hasLid: Bool {
        awake?.hasLid ?? false
    }

    // The switch "Always awake" of the menu bar panel. It also counts for a closed lid. Off gives
    // back what the user had before.
    var isAlwaysAwake: Bool {
        awakeChoice.isAlwaysAwake(hasLid: hasLid)
    }

    func setAlwaysAwake(_ on: Bool) {
        let store = UserDefaults.standard
        let next: AwakeChoice
        if on {
            store.set(try? JSONEncoder().encode(awakeChoice), forKey: Self.earlierAwakeChoiceKey)
            next = awakeChoice.alwaysAwake(hasLid: hasLid)
        } else {
            let earlier = store.data(forKey: Self.earlierAwakeChoiceKey).flatMap { try? JSONDecoder().decode(AwakeChoice.self, from: $0) }
            next = .afterAlwaysAwake(earlier, hasLid: hasLid)
        }
        changeSettings { $0.awakeChoice = next }
    }

    var lidProblem: LidProblem? {
        #if DEBUG
        if DebugLaunch.sampleAwake != nil {
            return DebugLaunch.sampleLidProblem
        }
        #endif
        return foundLidProblem
    }

    // The helper of Haven keeps the Mac awake with its lid closed. The app asks macOS for it when the
    // user first wants that, also when the wish comes from the haven tool. macOS tells nothing when
    // the user approves the helper, so the app looks again and again.
    private func followTheLidHelper() {
        #if DEBUG
        guard DebugLaunch.sampleAwake == nil else {
            return
        }
        #endif
        guard hasLid, awakeChoice.withLidClosed, awakeChoice.time != .never else {
            lidWatch?.cancel()
            lidWatch = nil
            foundLidProblem = nil
            return
        }
        guard lidWatch == nil else {
            return
        }
        lidHelper.registerIfNeeded()
        lidWatch = Task { [weak self] in
            var looksWithNoHold = 0
            while !Task.isCancelled, let self {
                lidHelper.refresh()
                // havend needs a moment to reach a helper that the user just approved.
                looksWithNoHold = lidHelper.isEnabled && awake?.worksWithTheLidClosed == false ? looksWithNoHold + 1 : 0
                let problem = lidProblem(looksWithNoHold: looksWithNoHold)
                if foundLidProblem != problem {
                    foundLidProblem = problem
                }
                try? await Task.sleep(for: problem == nil && looksWithNoHold == 0 ? Self.timeBetweenLidLooks : Self.timeBetweenLidLooksWithAProblem)
            }
        }
    }

    private static let timeBetweenLidLooks = Duration.seconds(10)
    private static let timeBetweenLidLooksWithAProblem = Duration.seconds(2)
    private static let lidLooksBeforeAFailure = 5

    private func lidProblem(looksWithNoHold: Int) -> LidProblem? {
        if lidHelper.needsApproval {
            return .needsApproval
        }
        return !lidHelper.isEnabled || looksWithNoHold >= Self.lidLooksBeforeAFailure ? .notPossible : nil
    }

    func setSendsNotifications(_ on: Bool) {
        setSwitch(\.sendsNotifications, to: on)
    }

    func setRemovesFiles(_ removal: FileRemoval) {
        changeSettings { $0.removesFiles = removal }
    }

    var mcpAccess: MCPAccess {
        #if DEBUG
        if let sample = DebugLaunch.sampleMCPAccess {
            return sample
        }
        #endif
        return settings?.mcpAccess ?? .lookAndChange
    }

    func setMCPAccess(_ access: MCPAccess) {
        changeSettings { $0.mcpAccess = access }
    }

    private func setSwitch(_ setting: WritableKeyPath<HavenSettings, Bool> & Sendable, to on: Bool) {
        changeSettings { $0[keyPath: setting] = on }
    }

    // One change at a time. Each change reads the settings of the daemon and sends them all
    // back. A second change that reads before the first one is there would send the old value
    // of the first switch.
    private func changeSettings(_ change: @escaping (inout HavenSettings) -> Void) {
        let earlier = settings
        if var shown = settings {
            change(&shown)
            settings = shown
        }
        let changeBefore = lastChangeOfTheSettings
        lastChangeOfTheSettings = run { [self] in
            await changeBefore?.value
            do {
                var changed = try await connection.settings()
                change(&changed)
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

    // MARK: - Crash reports

    // The switch "Send crash reports". The app keeps it, so it works while havend does not run.
    // havend gets the value at each connection and at each change.
    var sendsCrashReports = CrashReports.isOn(for: .haven) {
        didSet {
            guard sendsCrashReports != oldValue else {
                return
            }
            UserDefaults.standard.set(sendsCrashReports, forKey: CrashReports.setting)
            CrashReports.apply(app: .haven, process: "app", isOn: sendsCrashReports)
            Task {
                await giveTheCrashReportSwitchToTheDaemon()
            }
        }
    }

    // A failure shows no message: havend gets the value again at its next connection. A havend
    // of before the crash reports ignores the value.
    private func giveTheCrashReportSwitchToTheDaemon() async {
        guard isConnected else {
            return
        }
        try? await connection.changeSettings(to: SentSettings(sendsCrashReports: sendsCrashReports))
    }

    // MARK: - The notifications for the devices

    // The answer of iCloud to the last request about a note. An answer that the app had with
    // no request to iCloud says nothing about iCloud.
    private func took(_ outcome: NoteWriter.Outcome) {
        #if DEBUG
        guard DebugLaunch.sampleICloud == nil else {
            return
        }
        #endif
        guard outcome.askedTheStore else {
            return
        }
        iCloud = switch outcome.answer.result {
        case .written, .deleted: .works
        case .noAccount: .noAccount
        case .failed: .failed
        }
    }

    // The settings ask this when they open. The user can sign in to iCloud or sign out while
    // Haven runs. A failure of the last request stays until iCloud does a request again.
    func checkICloudAccount() async {
        #if DEBUG
        guard DebugLaunch.sampleICloud == nil else {
            return
        }
        #endif
        switch await CloudNoteStore.macHasAnAccount() {
        case false: iCloud = .noAccount
        case true where iCloud == .noAccount: iCloud = .works
        default: break
        }
    }

    private func followTheICloudAccount() {
        Task { [weak self] in
            await self?.checkICloudAccount()
            for await _ in NotificationCenter.default.notifications(named: .CKAccountChanged).map({ _ in () }) {
                await self?.checkICloudAccount()
            }
        }
    }

    // MARK: - Networks

    // The network connections of the Mac that the devices can use, as the daemon sees them now.
    var networks: [HavenNetwork] {
        #if DEBUG
        if let sample = DebugLaunch.sampleNetworks {
            return sample
        }
        #endif
        return snapshot.networks
    }

    func networks(of kind: AddressKind) -> [HavenNetwork] {
        networks.filter { $0.kind == kind }
    }

    func listens(on kind: AddressKind) -> Bool {
        #if DEBUG
        if kind == .vpn, DebugLaunch.sampleListensOnVPN {
            return true
        }
        #endif
        return switch kind {
        case .homeNetwork: settings?.listensOnHomeNetwork ?? false
        case .vpn: settings?.listensOnVPN ?? false
        }
    }

    // The user chose a VPN app. The Mac has no VPN connection now. So a device away from home
    // cannot reach Haven.
    var vpnIsOff: Bool {
        knowsTheNetworks && listens(on: .vpn) && networks(of: .vpn).isEmpty
    }

    // True when a device at home can reach Haven now.
    var listensOnAHomeNetwork: Bool {
        networks(of: .homeNetwork).contains(where: \.isListening)
    }

    // The daemon gave the networks of the Mac. Before that, the app cannot say which ones exist.
    var knowsTheNetworks: Bool {
        #if DEBUG
        if DebugLaunch.sampleNetworks != nil {
            return !isOffline
        }
        #endif
        return isConnected && !waitsForTheStateOfHaven
    }

    func setListens(on kind: AddressKind, _ on: Bool) {
        setListens(onHomeNetwork: kind == .homeNetwork ? on : nil, onVPN: kind == .vpn ? on : nil)
    }

    // Nil leaves a switch as it is.
    func setListens(onHomeNetwork home: Bool?, onVPN vpn: Bool?) {
        changeSettings { settings in
            if let home { settings.listensOnHomeNetwork = home }
            if let vpn { settings.listensOnVPN = vpn }
        }
    }

    // The user turned on a VPN and does not want to wait for the next look of the daemon.
    func checkNetworks() {
        run { [self] in
            try await connection.checkNetworks()
        }
    }

    // The step Connection asks for a look when it opens. A failure shows no message then: the
    // notice of the step already tells the user that Haven does not run.
    func checkNetworksAtTheStartOfAStep() {
        Task {
            try? await connection.checkNetworks()
        }
    }

    func openVPNSettings() {
        guard let link = URL(string: "x-apple.systempreferences:com.apple.NetworkExtensionSettingsUI.NESettingsUIExtension") else {
            return
        }
        NSWorkspace.shared.open(link)
    }

    // Haven tells the user one time that the VPN is off. A VPN can drop for a moment when the
    // network changes. So the notification waits, and a VPN that is back gives none.
    private func followTheVPN() {
        #if DEBUG
        guard DebugLaunch.sampleNetworks == nil else {
            return
        }
        #endif
        // Without an answer of the background program, the app does not know the VPN. A
        // notification that the user got stays as it is.
        guard knowsTheNetworks else {
            vpnNoticeWait?.cancel()
            vpnNoticeWait = nil
            return
        }
        guard vpnIsOff else {
            vpnNoticeWait?.cancel()
            vpnNoticeWait = nil
            if toldThatTheVPNIsOff {
                toldThatTheVPNIsOff = false
                notifications.takeBackTheVPNNotice()
            }
            return
        }
        guard vpnNoticeWait == nil, !toldThatTheVPNIsOff else {
            return
        }
        vpnNoticeWait = Task { [weak self] in
            // This clock stops while the Mac sleeps. So the VPN app still has the rest of the
            // wait for its new connection when the Mac wakes.
            try? await Task.sleep(for: Self.vpnNoticeDelay, clock: .suspending)
            guard let self, !Task.isCancelled else {
                return
            }
            vpnNoticeWait = nil
            if vpnIsOff {
                toldThatTheVPNIsOff = true
                notifications.tellThatTheVPNIsOff(devicesReachTheHomeNetwork: listensOnAHomeNetwork)
            }
        }
    }

    // MARK: - Devices

    // Without a connection to the daemon, the app does not know which device is connected. So
    // it shows no device as connected then.
    var devices: [Device] {
        var known = snapshot.devices
        #if DEBUG
        if let sample = DebugLaunch.sampleDevices {
            known = sample
        }
        #endif
        guard knowsTheDevices else {
            return known.map { device in
                var device = device
                device.isConnected = false
                return device
            }
        }
        return known
    }

    // The row "This Mac" of the lists of devices: Portal on this Mac. Nil when this Mac has no
    // Portal. Also nil for a havend that tells nothing about Portal. A blocked Portal always has
    // the row, because only the row has the button "Allow".
    var localPortal: LocalPortal? {
        #if DEBUG
        if let sample = DebugLaunch.sampleLocalPortal {
            return knowsTheDevices ? sample : LocalPortal(isConnected: false, isBlocked: sample.isBlocked)
        }
        #endif
        guard let portal = snapshot.localPortal, portalIsInstalled || portal.isConnected || portal.isBlocked else {
            return nil
        }
        guard knowsTheDevices else {
            return LocalPortal(isConnected: false, isBlocked: portal.isBlocked)
        }
        return portal
    }

    // A click on a session in the panel opens it in Portal on this Mac. That works only when this
    // Mac has Portal and Haven accepts it.
    var portalCanOpenSessions: Bool {
        portalIsInstalled && localPortal?.isBlocked != true
    }

    // The designs show a MacBook with the icon `laptop` and a Mac mini with the icon `server`.
    var thisMacIcon: ImageResource {
        snapshot.macKind == .desktop ? .server : .laptop
    }

    var hasDevices: Bool {
        !devices.isEmpty || localPortal != nil
    }

    // The daemon gave the list of the devices. Before that, an empty list tells nothing.
    var knowsTheDevices: Bool {
        isConnected && !waitsForTheStateOfHaven
    }

    var connectedDeviceCount: Int {
        devices.count(where: \.isConnected) + (localPortal?.isConnected == true ? 1 : 0)
    }

    func remove(_ device: Device) {
        run { [self] in
            try await connection.removeDevice(device.id)
        }
    }

    // Portal on this Mac has no pairing. So "Remove" makes Haven refuse it. "Allow" ends that.
    func blockPortalOnThisMac(_ isBlocked: Bool) {
        run { [self] in
            try await connection.changeLocalPortal(isBlocked: isBlocked)
        }
    }

    // The devices that a different program added to the list of Haven, and that Haven removed. The box
    // of the tab "Devices" stays until the user closes it.
    var blockedDevices: [String] {
        blockedDeviceNotice.open.map(\.name)
    }

    func closeTheBlockedDevices() {
        blockedDeviceNotice.close()
    }

    private func followTheBlockedDevices() {
        if let newest = blockedDeviceNotice.add(snapshot.blockedDevices).last {
            notifications.tellThatADeviceWasBlocked(name: newest.name)
        }
    }

    // A sample of a debug build is not for the settings.
    private static func storedBlockedDeviceNotice() -> BlockedDeviceNotice {
        #if DEBUG
        if let sample = DebugLaunch.sampleBlockedDevice {
            var notice = BlockedDeviceNotice()
            _ = notice.add([BlockedDevice(name: sample)])
            return notice
        }
        #endif
        return UserDefaults.standard.data(forKey: blockedDeviceNoticeKey)
            .flatMap { try? JSONDecoder().decode(BlockedDeviceNotice.self, from: $0) } ?? BlockedDeviceNotice()
    }

    private func saveTheBlockedDeviceNotice() {
        #if DEBUG
        guard DebugLaunch.sampleBlockedDevice == nil else {
            return
        }
        #endif
        UserDefaults.standard.set(try? JSONEncoder().encode(blockedDeviceNotice), forKey: Self.blockedDeviceNoticeKey)
    }

    // MARK: - Sharing

    var sharing: Sharing {
        #if DEBUG
        if let sample = DebugLaunch.sampleSharing {
            return sample
        }
        #endif
        return snapshot.sharing
    }

    // As for `devices`: without a connection to the daemon, nobody shows as connected.
    var people: [Person] {
        guard !knowsTheDevices else {
            return sharing.people
        }
        return sharing.people.map { person in
            var person = person
            person.isConnected = false
            return person
        }
    }

    func sessionName(_ id: SessionID) -> String {
        #if DEBUG
        if id == DebugLaunch.sampleSharedSession {
            return DebugLaunch.sampleSharedSessionName
        }
        #endif
        return snapshot.sessions.first { $0.id == id }?.displayName ?? "This session"
    }

    func stop(_ share: SessionShare) {
        run { [self] in
            try await connection.stopSharing(share.session, with: share.person)
        }
    }

    func remove(_ person: Person) {
        run { [self] in
            try await connection.removePerson(person.id)
        }
    }

    // MARK: - Add a device

    // The window "Add a device" calls this when it opens. The button "Show a new code" of the
    // state Stopped calls it too. A code that shares a session stays one until the window closes.
    func startPairing() {
        codesShown = 0
        showNextCode()
    }

    func timeIsOver(for code: PairingCode) {
        #if DEBUG
        guard !showsASample else {
            return
        }
        #endif
        if pairing == .code(code) {
            showNextCode()
        }
    }

    // The answer of the daemon counts only when the window still shows the same device. The
    // device can go away before the answer. `name` is the name that the user gave a person.
    func confirmPairing(name: String? = nil) {
        guard case .confirm(let device, _) = pairing, !isConfirmingPairing else {
            return
        }
        isConfirmingPairing = true
        let asked = pairing
        Task {
            defer { isConfirmingPairing = false }
            do {
                try await connection.confirmPairing(true, candidate: device.candidate, name: name)
                if pairing == asked {
                    pairingRound += 1
                    pairing = .done(name: name ?? device.name, kind: device.kind)
                }
            } catch {
                if pairing == asked {
                    stopPairing(showing: .failed(Self.text(of: error)))
                }
            }
        }
    }

    // The window closes, or the user clicks "Cancel". A device that waits gets no access.
    func cancelPairing() {
        stopPairing(showing: nil)
        shareOfThePairing = nil
    }

    // Haven shows a new code by itself two times. After three codes without a device, the user
    // must ask for the next one. So a code does not stay on a screen that nobody watches.
    private func showNextCode() {
        guard codesShown < Self.codesWithoutAClick else {
            stopPairing(showing: .stopped)
            return
        }
        codesShown += 1
        if pairing?.code == nil {
            pairing = .starting
        }

        pairingRound += 1
        let round = pairingRound
        let share = shareOfThePairing
        Task {
            do {
                let answer = if let share {
                    try await connection.startPairing(for: share)
                } else {
                    try await connection.startPairing()
                }
                guard round == pairingRound else {
                    return
                }
                pairing = .code(Self.code(of: answer))
            } catch {
                if round == pairingRound {
                    pairing = .failed(Self.text(of: error))
                }
            }
        }
    }

    // The haven tool started a pairing, or the user shares a session in Portal with somebody new. The
    // window shows its code, as if the user opened the window here. The code of before does not work
    // anymore: the daemon has one pairing at a time.
    //
    // The user can still read the code of an open window "Share a session" to a different person. So that
    // window never shows a code that adds a device. The daemon refuses such a pairing too.
    private func show(_ started: LinkPairing) {
        guard started.share != nil || !sharesASessionNow else {
            Task { try? await connection.cancelPairing(windowStaysOpen: true) }
            return
        }
        codesShown = 1
        pairingRound += 1
        shareOfThePairing = started.share
        pairing = .code(Self.code(of: started))
        pairingsOfTheTool += 1
    }

    private static func code(of pairing: LinkPairing) -> PairingCode {
        let link = pairing.invitation.link()
        #if DEBUG
        if let file = DebugLaunch.pairingLinkFile {
            try? Data(link.absoluteString.utf8).write(to: file, options: .atomic)
        }
        #endif
        return PairingCode(link: link, expiresAt: pairing.expiresAt, macCode: pairing.macCode, port: pairing.invitation.port)
    }

    #if DEBUG
    // One state of the window for a check of the look. The daemon has no pairing then, and the
    // app registers no Bonjour service.
    private var showsASample = false

    func show(_ stage: PairingStage, sharing share: NewShare? = nil, localNetwork sample: PairingAnnouncer.State = .on) {
        showsASample = true
        shareOfThePairing = share
        pairingRound += 1
        pairing = stage
        localNetwork = sample
    }
    #endif

    // The Bonjour service exists while the window shows a code that a Mac can type.
    private func announceTheCodeForAMac() {
        #if DEBUG
        guard !showsASample else {
            return
        }
        #endif
        let code = pairing?.code
        let port = code?.macCode == nil ? nil : code?.port
        guard port != nil || pairingAnnouncer != nil else {
            return
        }
        announcer().announce(port: port)
    }

    // macOS tells nothing when the user allows the local network later. So the window asks for a
    // new try when it comes to the front, and each few seconds while macOS refuses.
    func tryTheLocalNetworkAgain() {
        pairingAnnouncer?.tryAgain()
    }

    func openLocalNetworkSettings() {
        guard let link = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocalNetwork") else {
            return
        }
        NSWorkspace.shared.open(link)
    }

    private func announcer() -> PairingAnnouncer {
        if let pairingAnnouncer {
            return pairingAnnouncer
        }
        // The answer of macOS comes on a queue of Bonjour. The state of the announcer is read on
        // the main thread, so a late hop gives the newest state and never an old one.
        let made = PairingAnnouncer { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.readTheLocalNetwork()
            }
        }
        pairingAnnouncer = made
        return made
    }

    private func readTheLocalNetwork() {
        localNetwork = pairingAnnouncer?.state ?? .off
    }

    // True while the window "Share a session" is open and nobody is confirmed yet.
    private var sharesASessionNow: Bool {
        guard shareOfThePairing != nil, let pairing else {
            return false
        }
        if case .done = pairing {
            return false
        }
        return true
    }

    // The daemon must hear when the window "Share a session" closes, also after its code stopped.
    private func stopPairing(showing stage: PairingStage?) {
        let wasActive = pairing?.isActive ?? false
        let sharedASession = shareOfThePairing != nil
        pairingRound += 1
        pairing = stage
        if wasActive || sharedASession {
            Task { try? await connection.cancelPairing(windowStaysOpen: sharedASession && stage != nil) }
        }
    }

    private func changed(_ change: PairingChange) {
        guard let current = pairing, current.isActive else {
            return
        }

        switch change.state {
        case .waitsForConfirmation:
            let device = WaitingDevice(
                name: change.deviceName ?? "",
                kind: change.deviceKind ?? .iPhone,
                checkNumber: change.checkNumber,
                candidate: change.candidate
            )
            pairing = .confirm(device, code: current.code)
            if let name = change.deviceName, !name.isEmpty {
                shareOfThePairing == nil
                    ? notifications.tellThatADeviceWantsToPair(name: name, kind: change.deviceKind ?? .iPhone)
                    : notifications.tellThatAPersonWantsToLook(name: name)
            }
        case .waitsForDevice:
            // The device that waited went away. Its code still works until its time is over.
            if let code = current.code, code.expiresAt > .now {
                pairing = .code(code)
            } else {
                showNextCode()
            }
        case .stopped:
            // The code got too many wrong tries. Somebody tries codes. So the next code needs a
            // click of the user.
            stopPairing(showing: .tooManyWrongCodes)
        }
    }

    private static func text(of error: Error) -> String {
        if case HavenRequestError.offline = error {
            return "Haven isn't running right now. Try again once it's running."
        }
        return error.localizedDescription
    }

    // MARK: - Access to all files

    // A session gets the access of the daemon. So the daemon gives the answer.
    func checkFileAccess() async {
        #if DEBUG
        if let sample = DebugLaunch.sampleFileAccess {
            canOpenAllFiles = sample
            return
        }
        #endif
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
        #if DEBUG
        guard !DebugLaunch.staysConnecting else {
            return
        }
        #endif
        switch newStatus {
        case .connected:
            break
        case .connecting, .offline, .refused:
            loadCountBeforeThisConnection = snapshot.loadCount
            connectionCount += 1
        }
        status = newStatus

        // The daemon stops a pairing when the connection of the app closes.
        if isOffline, pairing?.isActive == true {
            pairingRound += 1
            pairing = .failed("Haven isn't running right now. Try again once it's running.")
        }

        switch newStatus {
        case .connected:
            Task {
                await loadSettings()
                if let settings, settings.sendsCrashReports != sendsCrashReports {
                    await giveTheCrashReportSwitchToTheDaemon()
                }
                await loadMemory()
            }
        case .refused(let reason):
            memory = [:]
            startTheDaemonOfThisAppAgain(after: reason)
        case .connecting, .offline:
            memory = [:]
        }
        followTheVPN()
    }

    // The havend that runs does not fit this app. That happens after an update: the old havend
    // still runs. It refuses the app when it has a different version of the messages. With the
    // same version, its build differs from the build of the havend in this app. The app holds
    // the havend that fits. So the app starts havend again, one time. Each session continues.
    private func startTheDaemonOfThisAppAgain(after reason: String) {
        guard !restartedTheDaemonThatDoesNotFit else {
            return
        }
        restartedTheDaemonThatDoesNotFit = true
        Self.log.notice("havend does not fit the app: \(reason, privacy: .public) The app starts havend again.")
        Task {
            await daemon.restart()
        }
    }

    private func changed(_ newSnapshot: HavenSnapshot) {
        snapshot = newSnapshot
        if newSnapshot.isLoaded, newSnapshot.localPortal == nil {
            startTheDaemonOfThisAppAgain(after: "It tells nothing about Portal on this Mac.")
        }
        // A havend of before the notes never asks this app to write one. So no device gets a
        // notification until the havend of this app runs.
        if newSnapshot.isLoaded, CloudNoteStore.appCanUseICloud, !newSnapshot.havenMakesNotes {
            startTheDaemonOfThisAppAgain(after: "It makes no notes for the devices.")
        }
        if newSnapshot.isLoaded, let reason = ProgramBuild.reasonForANewStart(buildsInTheApp: Self.buildsOfTheDaemonInThisApp, buildThatRuns: newSnapshot.havenBuild) {
            startTheDaemonOfThisAppAgain(after: reason)
        }
        let listed = Set(newSnapshot.sessions.filter { !$0.isEnded }.map(\.id))
        memory = memory.filter { listed.contains($0.key) }
        followTheVPN()
        followTheLidHelper()
        followTheBlockedDevices()
        CrashReports.remember(names: newSnapshot.privateNames.union(blockedDevices))
    }

    // Runs a request. A failure shows its reason to the user.
    @discardableResult
    private func run(_ work: @escaping () async throws -> Void) -> Task<Void, Never> {
        Task {
            do {
                try await work()
            } catch HavenRequestError.offline {
                problem = "Haven isn't running right now. Try again once it's running."
            } catch {
                problem = error.localizedDescription
            }
        }
    }
}
