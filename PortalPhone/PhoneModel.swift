import Foundation
import HavenClient
import HavenCore
import HavenLink
import HavenNoise
import HavenWire
import Network
import Observation
import UIKit

// One Haven that this iPhone is paired with. The settings of the app keep this part. The keys
// are in the Keychain.
struct PairedHaven: Codable, Equatable, Identifiable {
    var id: UUID
    var name: String
    var addresses: [HavenAddress]
    var port: UInt16
    // About the time of the last message of the Haven. Nil before the first connection.
    var lastSeen: Date?
    // The id of this iPhone in the list of devices of the Haven. Nil until Haven told it.
    var device: UUID?
    // The ids of this iPhone from earlier pairings with the same Haven. Those entries cannot
    // connect anymore, because their key is gone. Portal removes them from the list of Haven.
    var replacedDevices: [UUID]?
    // Nil until Haven told it.
    var macKind: MacKind?

    func route(with keys: HavenKeys) -> DeviceRoute {
        DeviceRoute(addresses: addresses, port: port, haven: keys.haven, key: keys.device)
    }
}

enum PairingStep: Equatable {
    // A link from outside Portal asks for a pairing. The user must say yes first.
    case asksTheUser(PairingInvitation)
    case connects(haven: String)
    // Haven took the code. The user must confirm this iPhone at the Mac.
    case waitsForTheMac(haven: String)
    case done(PairedHaven)
    case failed(PairingFailure)
}

enum PairingFailure: Equatable {
    // The QR code is not a code of Haven, or it is a code for the other pair of apps.
    case notACodeOfHaven
    // The code does not work anymore: it is too old, or a different device used it.
    case codeTooOld(haven: String)
    case notReachable(haven: String)
    case notConfirmed(haven: String, reason: String)
    // The connection closed before the answer of the Mac. Haven can have this iPhone in its
    // list of devices then.
    case connectionClosed(haven: String)
    // This iPhone is paired with a Haven of the same id that has a different key.
    case pairedWithADifferentMac(haven: String)
    case other(String)
}

// The state of Portal on the iPhone: the paired Havens with their connections, and the pairing
// that runs.
@Observable
final class PhoneModel {
    private static let havensKey = "pairedHavens"
    private static let collapsedHavensKey = "collapsedHavens"
    // Portal tries a connection to a Haven that is offline again after this time.
    static let retryDelay: TimeInterval = 30
    // The same time for the texts, as in "Trying again every 30 seconds."
    static let retrySeconds = Int(retryDelay)
    private static let longestRetryWait = Duration.seconds(10)
    private static let lastSeenStep: TimeInterval = 60
    // iOS asks the user one time if Portal can use the local network. Until the answer, each
    // connection fails at once. So a pairing tries again for this time.
    private nonisolated static let pairingSearchTime: TimeInterval = 30
    private nonisolated static let pairingSearchPause: TimeInterval = 2

    private(set) var havens: [PairedHaven]
    // Portal for each Haven that has its keys.
    private(set) var portals: [UUID: PortalModel] = [:]
    // The Havens that show no projects in the list of sessions. The list has a header for each
    // Haven only with more than one Haven. So one Haven alone always shows its projects.
    var collapsedHavens: Set<UUID> {
        didSet {
            UserDefaults.standard.set(collapsedHavens.map(\.uuidString), forKey: Self.collapsedHavensKey)
        }
    }
    // Nil when no pairing runs and no result of a pairing shows.
    private(set) var pairing: PairingStep? {
        didSet {
            // A pairing waits for the user at the Mac. A locked iPhone breaks its connection.
            // So the screen stays on for that time.
            UIApplication.shared.isIdleTimerDisabled = pairingRuns
        }
    }

    private var removalsAsked: Set<UUID> = []
    private var runningPairing: DevicePairing?
    // One more for each new pairing. The result of an older pairing is dropped.
    private var pairingNumber = 0
    // False while Portal is in the background or locked, and at its start until the app is in
    // front. Portal then has no connection to a Haven.
    private var isInUse = false
    // The network connections of the iPhone, for the reason of a Haven that does not answer.
    private var networks = DeviceNetworks.current()
    // iOS reports a change of the Wi-Fi, the mobile network and most VPNs here.
    @ObservationIgnored private let networkMonitor = NWPathMonitor()

    init() {
        let stored = UserDefaults.standard.data(forKey: Self.havensKey)
        havens = stored.flatMap { try? JSONDecoder().decode([PairedHaven].self, from: $0) } ?? []
        collapsedHavens = Set((UserDefaults.standard.stringArray(forKey: Self.collapsedHavensKey) ?? []).compactMap(UUID.init))
        // The lock of Portal asks at the start if a Haven is paired. A Haven without keys does
        // not count.
        for haven in havens {
            if case .missing = HavenKeys.stored(for: haven.id) {
                forget(haven.id)
            }
        }
        followTheNetworks()
        #if DEBUG
        addTheSampleHaven()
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
        havens.insert(sample, at: place == "first" ? 0 : havens.count)
        connect(sample, with: HavenKeys(device: NoisePrivateKey(), haven: NoisePrivateKey().publicKey))
    }
    #endif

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

    // MARK: - The paired Havens

    // A Haven without keys cannot connect. The user must pair again. The keys are in no backup.
    // So a new iPhone with a backup of the old one has none.
    private func connectEachHaven() {
        for haven in havens where portals[haven.id] == nil {
            switch HavenKeys.stored(for: haven.id) {
            case .found(let keys):
                connect(haven, with: keys)
            case .missing:
                forget(haven.id)
            case .notAvailable:
                break
            }
        }
    }

    private func connect(_ haven: PairedHaven, with keys: HavenKeys) {
        let route = haven.route(with: keys)
        let connection = HavenConnection(route: route, name: deviceName, device: .iPhone, retryDelay: Self.retryDelay)
        let portal = PortalModel(connection: connection, route: .device(route), scope: Self.scope(of: haven.id))
        let id = haven.id
        portal.onSnapshot = { [weak self] snapshot in
            self?.havenChanged(id, to: snapshot, keys: keys)
        }
        portal.onConnectionEnd = { [weak self] in
            self?.keepTimeOfTheLastConnection(to: id)
        }
        portals[id] = portal
    }

    // The part of the name of each setting and each file that Portal keeps for one Haven.
    private static func scope(of haven: UUID) -> String {
        "-\(haven.uuidString)"
    }

    // A connection can be open for hours without a message of the Haven. So the end of the
    // connection sets the time too.
    private func keepTimeOfTheLastConnection(to id: UUID) {
        guard let index = havens.firstIndex(where: { $0.id == id }) else {
            return
        }
        havens[index].lastSeen = .now
        save()
    }

    // Haven tells its name and its addresses at each connection. Portal keeps them for the next
    // connection and for the next start.
    private func havenChanged(_ id: UUID, to snapshot: HavenSnapshot, keys: HavenKeys) {
        guard let index = havens.firstIndex(where: { $0.id == id }) else {
            return
        }
        var haven = havens[index]
        haven.name = snapshot.haven?.name ?? haven.name
        haven.macKind = snapshot.macKind ?? haven.macKind
        if !snapshot.addresses.isEmpty, let port = snapshot.port {
            haven.addresses = snapshot.addresses
            haven.port = port
        }
        // A Haven sends many messages. The settings of the app get the time one time each minute.
        if haven.lastSeen.map({ Date.now.timeIntervalSince($0) > Self.lastSeenStep }) ?? true {
            haven.lastSeen = .now
        }
        haven.device = snapshot.ownDevice ?? haven.device
        if snapshot.isLoaded, let replaced = haven.replacedDevices {
            let stillListed = replaced.filter { old in snapshot.devices.contains { $0.id == old } }
            haven.replacedDevices = stillListed.isEmpty ? nil : stillListed
            removeFromTheListOfHaven(stillListed, haven: id)
        }
        guard haven != havens[index] else {
            return
        }
        let routeChanged = haven.addresses != havens[index].addresses || haven.port != havens[index].port
        havens[index] = haven
        save()
        if routeChanged {
            portals[id]?.use(haven.route(with: keys))
        }
    }

    // One request for each entry. The entry leaves `replacedDevices` when Haven does not list it
    // anymore.
    private func removeFromTheListOfHaven(_ devices: [UUID], haven: UUID) {
        for device in devices where !removalsAsked.contains(device) {
            removalsAsked.insert(device)
            let connection = portals[haven]?.connection
            Task {
                try? await connection?.removeDevice(device)
            }
        }
    }

    // "Remove this Haven from Portal". With a connection at this moment, Haven also removes this
    // iPhone from its list of devices. Without a connection, the entry stays in that list until
    // the user removes it at the Mac.
    func remove(_ haven: UUID) {
        let device = havens.first { $0.id == haven }?.device
        HavenKeys.remove(for: haven)
        forget(haven, removingFromHaven: device)
    }

    private func forget(_ haven: UUID, removingFromHaven device: UUID? = nil) {
        portals.removeValue(forKey: haven)?.close(removingFromHaven: device)
        PortalModel.removeStoredState(scope: Self.scope(of: haven))
        havens.removeAll { $0.id == haven }
        collapsedHavens.remove(haven)
        save()
    }

    private func save() {
        UserDefaults.standard.set(try? JSONEncoder().encode(havens), forKey: Self.havensKey)
    }

    // MARK: - The app in front, in the background and locked

    // iOS stops an app in the background. Its connections then break. So Portal closes them
    // itself and opens them again when the user comes back. A locked Portal has no connection
    // either. `AppLock` decides when Portal is in use.
    func setInUse(_ inUse: Bool) {
        if inUse {
            // iOS gives the keys only while the iPhone is unlocked. A Haven that got no keys
            // before gets its connection now.
            connectEachHaven()
            // A VPN that routes only the home network can change without a report of iOS. The
            // user turns it on in a different app or in the Control Center and comes back.
            readNetworks()
            // The user can change the notifications of Portal in the settings of iOS and then
            // come back, and Portal is in front again after the question of iOS. An install
            // that has a Haven already gets that question here.
            PhoneNotifications.shared.refresh(havens: havens.count)
        }
        guard inUse != isInUse else {
            return
        }
        isInUse = inUse
        #if DEBUG
        if inUse {
            DebugLog.writeNetworks()
        }
        #endif
        guard inUse else {
            portals.values.forEach { $0.stopConnection() }
            return
        }
        portals.values.forEach { $0.startConnection() }
    }

    // MARK: - Pairing

    func pair(withScanned text: String) {
        guard let link = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            pairing = .failed(.notACodeOfHaven)
            return
        }
        pair(with: link)
    }

    // The link of a QR code. The camera app of iOS opens Portal with it. A web page can open
    // Portal with such a link too. So the user must say yes before the pairing starts.
    func askToPair(with link: URL) {
        guard let invitation = PairingInvitation(link: link) else {
            pairing = .failed(.notACodeOfHaven)
            return
        }
        runningPairing?.cancel()
        runningPairing = nil
        pairingNumber += 1
        pairing = .asksTheUser(invitation)
    }

    // The link of a QR code that the camera of Portal saw. The pairing starts without a
    // question, because the user scanned the code. A debug build also starts a pairing in this
    // way for the launch argument `--pair-link`.
    func pair(with link: URL) {
        guard let invitation = PairingInvitation(link: link) else {
            pairing = .failed(.notACodeOfHaven)
            return
        }
        pair(with: invitation)
    }

    // The pull down on a list. It returns when each Haven has its answer. So the spinner of the
    // list shows for that time.
    func retryNow() async {
        let tried = portals.values.filter { !$0.isConnected }
        tried.forEach { $0.connection.retryNow() }
        // The status `connecting` arrives a moment after the request.
        try? await Task.sleep(for: .milliseconds(300))
        let deadline = ContinuousClock.now + Self.longestRetryWait
        while tried.contains(where: \.isConnecting), ContinuousClock.now < deadline, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(100))
        }
    }

    private var pairingRuns: Bool {
        switch pairing {
        case .connects, .waitsForTheMac: true
        case .asksTheUser, .done, .failed, nil: false
        }
    }

    // True when this iPhone is paired with a Haven of this id that has a different key. A link
    // can come from outside Portal, for example from a web page. Such a link must not replace
    // the keys of a paired Haven. The user removes that Haven first.
    private func isPaired(with id: UUID, butNotWith key: NoisePublicKey) -> Bool {
        guard havens.contains(where: { $0.id == id }), case .found(let keys) = HavenKeys.stored(for: id) else {
            return false
        }
        return keys.haven != key
    }

    private func pairedName(of id: UUID, or name: String) -> String {
        havens.first { $0.id == id }?.name ?? name
    }

    func pair(with invitation: PairingInvitation) {
        runningPairing?.cancel()
        runningPairing = nil
        pairingNumber += 1
        guard !isPaired(with: invitation.haven.id, butNotWith: invitation.key) else {
            pairing = .failed(.pairedWithADifferentMac(haven: pairedName(of: invitation.haven.id, or: invitation.haven.name)))
            return
        }
        let number = pairingNumber
        let attempt = DevicePairing()
        runningPairing = attempt
        let haven = invitation.haven.name
        pairing = .connects(haven: haven)

        let name = deviceName
        let key = NoisePrivateKey()
        // The pairing waits until the user confirms at the Mac. So it has a thread of its own.
        Thread.detachNewThread { [weak self] in
            let outcome = Self.run(attempt, with: invitation, key: key, name: name) {
                Task { @MainActor in self?.havenTookTheCode(of: number, haven: haven) }
            }
            Task { @MainActor in self?.pairingEnded(number, invitation: invitation, key: key, outcome: outcome) }
        }
    }

    #if DEBUG
    // A debug build can show one step of "Add a Haven" without a pairing.
    func show(_ step: PairingStep) {
        pairing = step
    }
    #endif

    // "Cancel" during a pairing, and the button that closes its result.
    func closePairing() {
        runningPairing?.cancel()
        runningPairing = nil
        pairingNumber += 1
        pairing = nil
    }

    private func havenTookTheCode(of number: Int, haven: String) {
        guard number == pairingNumber, case .connects = pairing else {
            return
        }
        pairing = .waitsForTheMac(haven: haven)
    }

    private nonisolated static func run(
        _ attempt: DevicePairing,
        with invitation: PairingInvitation,
        key: NoisePrivateKey,
        name: String,
        havenTookTheCode: @Sendable () -> Void
    ) -> Result<LinkWelcome, any Error> {
        let deadline = Date.now.addingTimeInterval(pairingSearchTime)
        while true {
            do {
                let connection = try attempt.run(with: invitation, key: key, name: name, device: .iPhone, havenTookTheCode: havenTookTheCode)
                return .success(connection.welcome)
            } catch DeviceRouteError.notReachable where Date.now < deadline {
                Thread.sleep(forTimeInterval: pairingSearchPause)
            } catch {
                return .failure(error)
            }
        }
    }

    private func pairingEnded(_ number: Int, invitation: PairingInvitation, key: NoisePrivateKey, outcome: Result<LinkWelcome, any Error>) {
        // After "Cancel", Haven can still have this iPhone in its list: the user confirmed it at
        // the Mac in the same moment. Then the pairing counts. So the keys must stay.
        let isCurrent = number == pairingNumber
        if isCurrent {
            runningPairing = nil
        }

        switch outcome {
        case .success(let welcome):
            // The Mac that answered names its Haven itself. It cannot take the place of a
            // different Haven in this way.
            guard welcome.haven.id == invitation.haven.id else {
                if isCurrent {
                    pairing = .failed(.other("The Mac that answered isn't the one from the QR code."))
                }
                return
            }
            guard !isPaired(with: welcome.haven.id, butNotWith: invitation.key) else {
                if isCurrent {
                    pairing = .failed(.pairedWithADifferentMac(haven: pairedName(of: welcome.haven.id, or: welcome.haven.name)))
                }
                return
            }
            var haven = PairedHaven(
                id: welcome.haven.id,
                name: welcome.haven.name,
                addresses: welcome.addresses.isEmpty ? invitation.addresses : welcome.addresses,
                port: welcome.port ?? invitation.port
            )
            haven.device = welcome.device
            haven.macKind = welcome.macKind
            // A new pairing with a Haven that this iPhone knows leaves the old entry in the list
            // of devices of that Haven.
            if let earlier = havens.first(where: { $0.id == haven.id }) {
                let old = (earlier.replacedDevices ?? []) + [earlier.device].compactMap { $0 }
                haven.replacedDevices = old.isEmpty ? nil : old
            }
            let keys = HavenKeys(device: key, haven: invitation.key)
            guard keys.save(for: haven.id) else {
                if isCurrent {
                    pairing = .failed(.other("This iPhone couldn't save the pairing key in its Keychain."))
                }
                return
            }
            portals.removeValue(forKey: haven.id)?.close()
            havens.removeAll { $0.id == haven.id }
            havens.append(haven)
            save()
            if isInUse {
                connect(haven, with: keys)
            }
            if isCurrent {
                pairing = .done(haven)
            }
            // iOS asks for the notifications directly after the first Haven is paired. The user
            // then knows what the notifications are for.
            PhoneNotifications.shared.refresh(havens: havens.count)
        case .failure(let error):
            guard isCurrent, !(error is CancellationError) else {
                return
            }
            pairing = .failed(Self.failure(for: error, haven: invitation.haven.name))
        }
    }

    private static func failure(for error: any Error, haven: String) -> PairingFailure {
        switch error {
        case DeviceRouteError.notReachable:
            .notReachable(haven: haven)
        case DeviceRouteError.notAccepted, DeviceRouteError.differentHaven:
            .codeTooOld(haven: haven)
        case DeviceRouteError.invitationNotValid:
            .notACodeOfHaven
        case ConnectionError.refused(let reason):
            .notConfirmed(haven: haven, reason: reason)
        case ConnectionError.noAnswer:
            .notConfirmed(haven: haven, reason: "No one confirmed this iPhone on the Mac in time.")
        case ConnectionError.closed:
            .connectionClosed(haven: haven)
        default:
            .other((error as? any LocalizedError)?.errorDescription ?? "Something went wrong while pairing. Try again.")
        }
    }
}
