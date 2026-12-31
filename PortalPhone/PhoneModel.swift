import Foundation
import HavenClient
import HavenCore
import HavenLink
import HavenNoise
import HavenWire
import Network
import Observation
import UIKit

// The state of Portal on the iPhone: the paired Havens with their connections, and the pairing
// that runs. `PairedHavens` has the part that Portal for the Mac shares. This part adds what only
// the iPhone has: the networks of the iPhone, the screen that stays on during a pairing, and the
// question of iOS for the notifications.
@Observable
final class PhoneModel {
    private static let collapsedHavensKey = "collapsedHavens"
    // Portal tries a connection to a Haven that is offline again after this time. The iPhone
    // has a battery, so it tries less often than a Mac.
    static let retryDelay: TimeInterval = 30
    // The same time for the texts, as in "Trying again every 30 seconds."
    static let retrySeconds = Int(retryDelay)
    // In the first minute, the user probably waits for a Mac that changed its network.
    private static let quickTries = QuickTries(delay: 2, time: .seconds(60))

    private let paired: PairedHavens
    private let settingsOfTheUser = PhoneSettings()

    // The settings in use. The demo has its own, so its changes end with it.
    var settings: PhoneSettings {
        demo?.settings ?? settingsOfTheUser
    }

    // True when Portal must lock its paired Havens, also while the demo shows.
    var locksThePairedHavens: Bool {
        settingsOfTheUser.locksPortal && !paired.havens.isEmpty
    }

    // The Havens of the user show again.
    @ObservationIgnored var onDemoEnd: (() -> Void)?

    // The demo while it shows. Portal then shows only its sample Haven and has no connection to a
    // paired Haven.
    private(set) var demo: PhoneDemo?
    // A link or a QR code asks for the demo. The user must say yes first.
    private(set) var asksAboutTheDemo = false

    // The Havens that show no projects in the list of sessions. The list has a header for each
    // Haven only with more than one Haven. So one Haven alone always shows its projects.
    var collapsedHavens: Set<UUID> {
        get {
            demo == nil ? collapsedPairedHavens : []
        }
        set {
            if demo == nil {
                collapsedPairedHavens = newValue
            }
        }
    }

    private var collapsedPairedHavens: Set<UUID> {
        didSet {
            UserDefaults.standard.set(collapsedPairedHavens.map(\.uuidString), forKey: Self.collapsedHavensKey)
        }
    }

    // False while Portal is in the background or locked, and at its start until the app is in
    // front.
    private(set) var isInUse = false
    // The network connections of the iPhone, for the reason of a Haven that does not answer.
    private var networks = DeviceNetworks.current()
    // iOS reports a change of the Wi-Fi, the mobile network and most VPNs here.
    @ObservationIgnored private let networkMonitor = NWPathMonitor()

    init() {
        paired = PairedHavens(
            device: ThisDevice.kind,
            retryDelay: Self.retryDelay,
            quickTries: Self.quickTries,
            deviceName: { UIDevice.current.name },
            texts: PairedHavens.DeviceTexts(
                keychainFailed: "This \(ThisDevice.name) couldn't save the pairing key in its Keychain.",
                noOneConfirmed: "No one confirmed this \(ThisDevice.name) on the Mac in time."
            )
        )
        let stored = Set((UserDefaults.standard.stringArray(forKey: Self.collapsedHavensKey) ?? []).compactMap(UUID.init))
        // A Haven without keys left the list at the start of `PairedHavens`.
        collapsedPairedHavens = stored.intersection(paired.havens.map(\.id))
        paired.onForget = { [weak self] haven in
            self?.collapsedPairedHavens.remove(haven)
        }
        paired.onPairingRunsChange = { runs in
            ScreenAwake.set(.pairing, runs)
        }
        // iOS asks for the notifications directly after the first Haven is paired. The user then
        // knows what the notifications are for. A Haven of a different person gives none.
        paired.onPaired = { [weak self] in
            // A real Haven never shows next to the sample Haven.
            self?.closeDemo()
            PhoneNotifications.shared.refresh(havens: self?.ownHavens.count ?? 0)
        }
        followTheNetworks()
        PhoneDemo.removeTheFileOfTheTerminal()
        #if DEBUG
        addTheSampleHaven()
        SampleSessions.addTheSharedHaven(to: paired)
        #endif
    }

    #if DEBUG
    // A Haven for a check of the look. No Mac answers at its address. With an unused address of
    // the own network, Portal stays at "Connecting…" for some seconds. A later start drops
    // the Haven, because it has no keys.
    private func addTheSampleHaven() {
        guard let place = DebugLaunch.sampleHaven, let address = NetworkAddress(DebugLaunch.sampleAddress ?? "192.0.2.10") else {
            return
        }
        var sample = PairedHaven(id: UUID(), name: "Mac mini", addresses: [HavenAddress(kind: .homeNetwork, address: address)], port: 42837)
        sample.macKind = .desktop
        paired.addForALookCheck(sample, first: place == "first")
        guard place == "both" else {
            return
        }
        let offline = PairedHaven(id: UUID(), name: "MacBook Pro", addresses: sample.addresses, port: sample.port)
        paired.addForALookCheck(offline, first: false)
        paired.portals[offline.id]?.showTheSamples(asHaven: offline.name, offline: true)
    }
    #endif

    var havens: [PairedHaven] {
        demo.map { [$0.haven] } ?? paired.havens
    }

    // Portal for each Haven that has its keys.
    var portals: [UUID: PortalModel] {
        demo.map { [$0.haven.id: $0.portal] } ?? paired.portals
    }

    // Nil when no pairing runs and no result of a pairing shows.
    var pairing: PairingStep? {
        paired.pairing
    }

    var deviceName: String {
        UIDevice.current.name
    }

    // The most probable reason that this iPhone cannot reach a Haven that does not answer.
    func reachProblem(of haven: PairedHaven) -> ReachProblem {
        #if DEBUG
        if let sample = DebugLaunch.reachProblem {
            return sample
        }
        #endif
        let homeAddresses = haven.addresses.filter { $0.kind == .homeNetwork }.map(\.address)
        return networks.problem(reaching: homeAddresses)
    }

    // The user can change the Wi-Fi and the VPN at each moment. A screen that shows a reason
    // must then show the new reason. So the list is a value that the screens follow.
    private func readNetworks() {
        let current = DeviceNetworks.current()
        if current != networks {
            networks = current
        }
    }

    private func followTheNetworks() {
        networkMonitor.pathUpdateHandler = { [weak self] _ in
            Task { @MainActor in
                self?.readNetworks()
            }
        }
        networkMonitor.start(queue: .global(qos: .utility))
    }

    // "Remove this Haven from Portal".
    func remove(_ haven: UUID) {
        guard demo == nil else {
            closeDemo()
            return
        }
        paired.remove(haven)
    }

    func moveHaven(_ haven: UUID, before next: UUID?) {
        if demo == nil {
            paired.move(haven, before: next)
        }
    }

    // MARK: - The app in front, in the background and locked

    // `AppLock` decides when Portal is in use. A locked Portal has no connection.
    func setInUse(_ inUse: Bool) {
        if inUse {
            // A VPN that routes only the home network can change without a report of iOS. The
            // user turns it on in a different app or in the Control Center and comes back.
            readNetworks()
            // The user can change the notifications of Portal in the settings of iOS and then
            // come back, and Portal is in front again after the question of iOS. An install
            // that has a Haven already gets that question here. The sample Haven of the demo is no
            // reason to ask.
            if demo == nil {
                PhoneNotifications.shared.refresh(havens: ownHavens.count)
            }
        }
        #if DEBUG
        if inUse, !isInUse {
            DebugLog.writeNetworks()
        }
        #endif
        isInUse = inUse
        guard let demo else {
            paired.setInUse(inUse)
            return
        }
        demo.setInUse(inUse)
    }

    // MARK: - The demo

    // The question stays until its sheet is gone. The sheet would show the scanner in its place, and
    // that asks for the camera.
    func openDemo() {
        guard demo == nil else {
            return
        }
        paired.setInUse(false)
        PhoneNotifications.shared.startTheDemo()
        demo = PhoneDemo(deviceName: deviceName)
        #if DEBUG
        if let seconds = DebugLaunch.secondsUntilARefusal {
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(seconds))
                self?.demo?.portal.showARefusal()
            }
        }
        #endif
    }

    // The Havens and the settings of the user come back as they were. The Havens get a new
    // connection, or the lock of Portal first.
    func closeDemo() {
        guard let closed = demo else {
            return
        }
        demo = nil
        closed.close()
        PhoneNotifications.shared.endTheDemo()
        settingsOfTheUser.applyTheCrashReports()
        onDemoEnd?()
        paired.setInUse(isInUse)
    }

    // MARK: - Pairing

    func pair(withScanned text: String) {
        if !askAboutTheDemo(with: URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines))) {
            paired.pair(withScanned: text)
        }
    }

    func askToPair(with link: URL) {
        if !askAboutTheDemo(with: link) {
            asksAboutTheDemo = false
            paired.askToPair(with: link)
        }
    }

    // False for a link that is not the one of the demo.
    private func askAboutTheDemo(with link: URL?) -> Bool {
        guard let link, PortalLink(link) == .demo else {
            return false
        }
        paired.closePairing()
        asksAboutTheDemo = true
        return true
    }

    func pair(with link: URL) {
        paired.pair(with: link)
    }

    func pair(with invitation: PairingInvitation) {
        paired.pair(with: invitation)
    }

    func retryNow() async {
        await paired.retryNow()
    }

    #if DEBUG
    func show(_ step: PairingStep) {
        paired.show(step)
    }
    #endif

    func closePairing() {
        asksAboutTheDemo = false
        paired.closePairing()
    }
}
