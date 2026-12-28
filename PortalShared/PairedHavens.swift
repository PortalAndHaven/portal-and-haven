import Foundation
import HavenClient
import HavenCore
import HavenLink
import HavenNoise
import HavenWire
import Observation

enum PairingStep: Equatable {
    // A link from outside Portal asks for a pairing. The user must say yes first.
    case asksTheUser(PairingInvitation)
    case connects(haven: String)
    // Haven took the code. The user must confirm this device at the Mac. The number is nil for a
    // Haven that does not show one. A shared session is on the Mac of a different person, who confirms.
    case waitsForTheMac(haven: String, checkNumber: CheckNumber?, isShared: Bool = false)
    case done(PairedHaven)
    case failed(PairingFailure)
}

enum PairingFailure: Equatable {
    // The QR code is not a code of Haven, or it is a code for the other pair of apps.
    case notACodeOfHaven
    // The code does not work anymore: it is too old, or a different device used it.
    case codeTooOld(haven: String)
    case notReachable(haven: String)
    case notConfirmed(haven: String, reason: String, isShared: Bool = false)
    // The connection closed before the answer of the Mac. Haven can have this device in its
    // list of devices then.
    case connectionClosed(haven: String, isShared: Bool = false)
    // This device is paired with a Haven of the same id that has a different key.
    case pairedWithADifferentMac(haven: String)
    // The code only shares a session, and this device can already open each session of that Haven.
    case isTheHavenOfTheUser(haven: String)
    case other(String)
}

// The Havens that this device is paired with over the network, with a connection for each one,
// and the pairing that runs. Portal for the iPhone and Portal for the Mac share it. Portal for
// the Mac also has the Haven on the same Mac, which needs no pairing.
@Observable
final class PairedHavens {
    // The texts of a failure that name the kind of device.
    struct DeviceTexts {
        let keychainFailed: String
        let noOneConfirmed: String
    }

    private static let longestRetryWait = Duration.seconds(10)
    private static let lastSeenStep: TimeInterval = 60
    // iOS and macOS ask the user one time if Portal can use the local network. Until the answer,
    // each connection fails at once. So a pairing tries again for this time.
    private nonisolated static let pairingSearchTime: TimeInterval = 30
    private nonisolated static let pairingSearchPause: TimeInterval = 2

    private(set) var havens: [PairedHaven]
    // Portal for each Haven that has its keys.
    private(set) var portals: [UUID: PortalModel] = [:]
    // Nil when no pairing runs and no result of a pairing shows.
    private(set) var pairing: PairingStep? {
        didSet {
            onPairingRunsChange?(pairingRuns)
        }
    }

    @ObservationIgnored private let device: DeviceKind
    // Portal tries a connection to a Haven that is offline again after this time.
    @ObservationIgnored private let retryDelay: TimeInterval
    @ObservationIgnored private let quickTries: QuickTries?
    @ObservationIgnored private let deviceName: () -> String
    @ObservationIgnored private let texts: DeviceTexts
    @ObservationIgnored private let store = PairedHavenStore()
    // The iPhone keeps its screen on while a pairing waits for the Mac.
    @ObservationIgnored var onPairingRunsChange: ((Bool) -> Void)?
    // After each new pairing.
    @ObservationIgnored var onPaired: (() -> Void)?

    private var removalsAsked: Set<UUID> = []
    private var runningPairing: DevicePairing?
    // One more for each new pairing. The result of an older pairing is dropped.
    private var pairingNumber = 0
    // False while Portal for the iPhone is in the background or locked. Portal then has no
    // connection to a Haven.
    private var isInUse = false

    init(device: DeviceKind, retryDelay: TimeInterval, quickTries: QuickTries? = nil, deviceName: @escaping () -> String, texts: DeviceTexts) {
        self.device = device
        self.retryDelay = retryDelay
        self.quickTries = quickTries
        self.deviceName = deviceName
        self.texts = texts
        havens = store.load()
        // The lock of Portal asks at the start if a Haven is paired. A Haven without keys does
        // not count.
        for haven in havens {
            if case .missing = HavenKeys.stored(for: haven.id) {
                forget(haven.id)
            }
        }
    }

    #if DEBUG
    // A Haven for a check of the look. No Mac answers at its address.
    func addForALookCheck(_ haven: PairedHaven, first: Bool) {
        havens.insert(haven, at: first ? 0 : havens.count)
        connect(haven, with: HavenKeys(device: NoisePrivateKey(), haven: NoisePrivateKey().publicKey))
    }
    #endif

    // MARK: - The paired Havens

    // A Haven without keys cannot connect. The user must pair again. On the iPhone the keys are
    // in no backup. So a new iPhone with a backup of the old one has none.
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
        let connection = HavenConnection(route: route, name: deviceName(), device: device, isOfAnotherPerson: haven.isOfAnotherPerson, retryDelay: retryDelay, quickTries: quickTries)
        let portal = PortalModel(connection: connection, route: .device(route), scope: Self.scope(of: haven.id), onlyLooks: haven.isOfAnotherPerson)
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
    static func scope(of haven: UUID) -> String {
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
            haven.localName = snapshot.localName
            haven.port = port
        }
        // A Haven sends many messages. The settings of the app get the time one time each minute.
        if haven.lastSeen.map({ Date.now.timeIntervalSince($0) > Self.lastSeenStep }) ?? true {
            haven.lastSeen = .now
        }
        haven.device = snapshot.ownDevice ?? haven.device
        if snapshot.isForAPerson {
            haven.becomesTheHavenOfAnotherPerson()
        }
        if snapshot.isLoaded, let replaced = haven.replacedDevices {
            let stillListed = replaced.filter { old in snapshot.devices.contains { $0.id == old } }
            haven.replacedDevices = stillListed.isEmpty ? nil : stillListed
            removeFromTheListOfHaven(stillListed, haven: id)
        }
        guard haven != havens[index] else {
            return
        }
        let before = havens[index]
        let routeChanged = haven.addresses != before.addresses || haven.localName != before.localName || haven.port != before.port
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
    // device from its list of devices. Without a connection, the entry stays in that list until
    // the user removes it at the Mac. The same goes for a person in the list of a different user.
    func remove(_ haven: UUID) {
        let removed = havens.first { $0.id == haven }
        HavenKeys.remove(for: haven)
        forget(haven, removingFromHaven: removed?.device)
    }

    // The owner of this model learns of each Haven that leaves, also of a Haven without keys.
    @ObservationIgnored var onForget: ((UUID) -> Void)?

    private func forget(_ haven: UUID, removingFromHaven device: UUID? = nil) {
        portals.removeValue(forKey: haven)?.close(removingFromHaven: device)
        PortalModel.removeStoredState(scope: Self.scope(of: haven))
        havens.removeAll { $0.id == haven }
        save()
        onForget?(haven)
    }

    // Portal for the iPad changes the order with a drag. One Haven does not know the others, so each
    // device keeps its own order.
    func move(_ haven: UUID, before next: UUID?) {
        havens = havens.inOrder(of: havens.map(\.id).moving(haven, before: next), by: \.id)
        save()
    }

    private func save() {
        store.save(havens)
    }

    // MARK: - In use

    // iOS stops an app in the background. Its connections then break. So Portal for the iPhone
    // closes them itself and opens them again when the user comes back. Portal for the Mac is in
    // use while it runs.
    func setInUse(_ inUse: Bool) {
        if inUse {
            // iOS gives the keys only while the iPhone is unlocked. A Haven that got no keys
            // before gets its connection now.
            connectEachHaven()
        }
        guard inUse != isInUse else {
            return
        }
        isInUse = inUse
        guard inUse else {
            portals.values.forEach { $0.stopConnection() }
            return
        }
        portals.values.forEach { $0.startConnection() }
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

    private var pairingRuns: Bool {
        switch pairing {
        case .connects, .waitsForTheMac: true
        case .asksTheUser, .done, .failed, nil: false
        }
    }

    // A code that shares a session would take away what this device can do now.
    private func isTheHavenOfTheUser(_ id: UUID) -> Bool {
        havens.contains { $0.id == id && !$0.isOfAnotherPerson }
    }

    // True when this device is paired with a Haven of this id that has a different key. A link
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

    // The invitation of a QR code, or of the code of 6 numbers on a Mac.
    func pair(with invitation: PairingInvitation) {
        runningPairing?.cancel()
        runningPairing = nil
        pairingNumber += 1
        guard !isPaired(with: invitation.haven.id, butNotWith: invitation.key) else {
            pairing = .failed(.pairedWithADifferentMac(haven: pairedName(of: invitation.haven.id, or: invitation.haven.name)))
            return
        }
        guard invitation.isForAPerson != true || !isTheHavenOfTheUser(invitation.haven.id) else {
            pairing = .failed(.isTheHavenOfTheUser(haven: pairedName(of: invitation.haven.id, or: invitation.haven.name)))
            return
        }
        let number = pairingNumber
        let attempt = DevicePairing()
        runningPairing = attempt
        let haven = invitation.haven.name
        let isShared = invitation.isForAPerson == true
        pairing = .connects(haven: haven)

        let name = deviceName()
        let device = device
        let key = NoisePrivateKey()
        // The pairing waits until the user confirms at the Mac. So it has a thread of its own.
        Thread.detachNewThread { [weak self] in
            let outcome = Self.run(attempt, with: invitation, key: key, name: name, device: device) { checkNumber in
                Task { @MainActor in self?.havenTookTheCode(of: number, haven: haven, checkNumber: checkNumber, isShared: isShared) }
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

    private func havenTookTheCode(of number: Int, haven: String, checkNumber: CheckNumber?, isShared: Bool) {
        guard number == pairingNumber, case .connects = pairing else {
            return
        }
        pairing = .waitsForTheMac(haven: haven, checkNumber: checkNumber, isShared: isShared)
    }

    private nonisolated static func run(
        _ attempt: DevicePairing,
        with invitation: PairingInvitation,
        key: NoisePrivateKey,
        name: String,
        device: DeviceKind,
        havenTookTheCode: @Sendable (CheckNumber?) -> Void
    ) -> Result<LinkWelcome, any Error> {
        let deadline = Date.now.addingTimeInterval(pairingSearchTime)
        while true {
            do {
                let connection = try attempt.run(with: invitation, key: key, name: name, device: device, havenTookTheCode: havenTookTheCode)
                return .success(connection.welcome)
            } catch DeviceRouteError.notReachable where Date.now < deadline {
                Thread.sleep(forTimeInterval: pairingSearchPause)
            } catch {
                return .failure(error)
            }
        }
    }

    private func pairingEnded(_ number: Int, invitation: PairingInvitation, key: NoisePrivateKey, outcome: Result<LinkWelcome, any Error>) {
        // After "Cancel", Haven can still have this device in its list: the user confirmed it at
        // the Mac in the same moment. The key of that entry is gone then, so it gives nothing.
        let isCurrent = number == pairingNumber
        if isCurrent {
            runningPairing = nil
        }

        switch outcome {
        case .success(let welcome):
            guard isCurrent else {
                return
            }
            // The Mac that answered names its Haven itself. It cannot take the place of a
            // different Haven in this way.
            guard welcome.haven.id == invitation.haven.id else {
                pairing = .failed(.other("The Mac that answered isn't the one from the QR code."))
                return
            }
            let name = PlainText.name(welcome.haven.name, longest: HavenInfo.longestName)
            guard !isPaired(with: welcome.haven.id, butNotWith: invitation.key) else {
                pairing = .failed(.pairedWithADifferentMac(haven: pairedName(of: welcome.haven.id, or: name)))
                return
            }
            var haven = PairedHaven(
                id: welcome.haven.id,
                name: name,
                addresses: welcome.addresses.isEmpty ? invitation.addresses : welcome.addresses,
                port: welcome.port ?? invitation.port
            )
            haven.device = welcome.device
            haven.macKind = welcome.macKind
            haven.localName = welcome.localName
            let keys = HavenKeys(device: key, haven: invitation.key)
            // The code decides: a code that shares a session gives only that session, and each other code gives
            // full access.
            let onlyShares = invitation.isForAPerson == true || welcome.isForAPerson == true
            guard !onlyShares || !isTheHavenOfTheUser(haven.id) else {
                pairing = .failed(.isTheHavenOfTheUser(haven: pairedName(of: haven.id, or: name)))
                return
            }
            if onlyShares {
                haven.becomesTheHavenOfAnotherPerson()
            }
            pairing = keep(haven, with: keys) ? .done(haven) : .failed(.other(texts.keychainFailed))
        case .failure(let error):
            guard isCurrent, !(error is CancellationError) else {
                return
            }
            pairing = .failed(failure(for: error, haven: invitation.haven.name, isShared: invitation.isForAPerson == true))
        }
    }

    // False when the keychain does not take the keys.
    private func keep(_ new: PairedHaven, with keys: HavenKeys) -> Bool {
        var haven = new
        // A new pairing with a Haven that this device knows leaves the old entry in the list
        // of devices of that Haven.
        let earlier = havens.first { $0.id == haven.id }
        if let earlier {
            let old = (earlier.replacedDevices ?? []) + [earlier.device].compactMap { $0 }
            haven.replacedDevices = old.isEmpty || haven.isOfAnotherPerson ? nil : old
        }
        guard keys.save(for: haven.id) else {
            return false
        }
        // A person can take only themselves off the list. So the connection with the old key does it.
        portals.removeValue(forKey: haven.id)?.close(removingFromHaven: earlier?.isOfAnotherPerson == true ? earlier?.device : nil)
        havens.removeAll { $0.id == haven.id }
        havens.append(haven)
        save()
        if isInUse {
            connect(haven, with: keys)
        }
        onPaired?()
        return true
    }

    private func failure(for error: any Error, haven: String, isShared: Bool) -> PairingFailure {
        switch error {
        case DeviceRouteError.notReachable:
            .notReachable(haven: haven)
        case DeviceRouteError.notAccepted, DeviceRouteError.differentHaven:
            .codeTooOld(haven: haven)
        case DeviceRouteError.invitationNotValid:
            .notACodeOfHaven
        case ConnectionError.refused(let reason):
            .notConfirmed(haven: haven, reason: isShared ? ReasonForAPerson.shown(reason) : PlainText.name(reason, longest: 300), isShared: isShared)
        case ConnectionError.noAnswer:
            .notConfirmed(haven: haven, reason: isShared ? SharingTexts.nobodyConfirmed : texts.noOneConfirmed, isShared: isShared)
        case ConnectionError.closed:
            .connectionClosed(haven: haven, isShared: isShared)
        default:
            .other((error as? any LocalizedError)?.errorDescription ?? "Something went wrong while pairing. Try again.")
        }
    }
}
