import Darwin
import Foundation
import HavenClient
import HavenCore
import HavenLink
import HavenNoise
import HavenWire

enum PairingError: Error, Equatable, CustomStringConvertible {
    case noDeviceWaits
    case aDifferentDeviceWaits
    case noAppToConfirm
    case aDeviceWaits
    case aPairingIsOpen

    var description: String {
        switch self {
        case .noDeviceWaits: "No device is waiting to be confirmed."
        case .aDifferentDeviceWaits: "A different device is waiting now. Check its number before you confirm it."
        case .noAppToConfirm: "To add a device, open the Haven app on this Mac first. You confirm the device there."
        case .aDeviceWaits: "A device is already waiting to be confirmed in the Haven app on this Mac."
        case .aPairingIsOpen: "The window \"Add a device\" is already open in Haven on this Mac. The user can add the device there."
        }
    }
}

enum SharingError: Error, Equatable, CustomStringConvertible {
    case onlyAtTheMac
    case onlyTheAppShowsACode
    case noAppToConfirm
    case startedWithAnOlderHaven
    case aCodeForAPersonShows
    case aSessionIsShared

    var description: String {
        switch self {
        case .aSessionIsShared: "You share a session right now, so the code could show there. To add a device, click Add a device in the Haven app on this Mac."
        case .onlyAtTheMac: "A session can only be shared at the Mac with Haven."
        case .onlyTheAppShowsACode: "Only the Haven app can show a code to share a session."
        case .noAppToConfirm: "To share with somebody new, open the Haven app on this Mac first. You confirm the person there."
        case .startedWithAnOlderHaven: "This session started with an older version of Haven, so it can't be shared. Start a new session to share it."
        case .aCodeForAPersonShows: "The window \"Share a session\" is open in Haven on this Mac. A device can be added after it closes."
        }
    }
}

enum SettingsError: Error, Equatable, CustomStringConvertible {
    case onlyTheAppGivesMoreAccess
    case onlyTheAppTurnsOnANetwork

    var description: String {
        switch self {
        case .onlyTheAppGivesMoreAccess: "You can give AI tools more access only in Haven's settings, under AI tools > MCP access."
        case .onlyTheAppTurnsOnANetwork: "You can turn this on only in Haven's settings, under Network."
        }
    }
}

// The part of the daemon that serves the clients on its socket: Portal, the Haven app and the
// haven tool. It works on the thread of the loop of the daemon, as the engine does.
final class LinkServer {
    private enum Limits {
        static let clients = 64
        static let readBufferSize = 64 * 1024
        static let readsPerTurn = 16
        // A client that does not read its changes gets no more. When it connects again, it gets the
        // whole state.
        static let outboxBytes = 8 * 1024 * 1024
        // On a session connection, the daemon stops to read from one side while the other side has
        // this much to take. So the slow side slows down the fast side. The memory of the daemon
        // then does not grow.
        static let relayBytes = 1024 * 1024
        // The connections over the network have their own limits. So a program on the network
        // cannot take the place of a client on the Mac.
        static let deviceClients = 32
        // The connections over the network that did not send a first message that fits.
        static let strangers = 16
        // The time that a connection over the network has for the handshake and its first message.
        static let greetingTime = Duration.seconds(10)
        // So many connections of one address can take that time. Each other one of that address gets the
        // short time, so one computer on the network cannot keep all the places. A paired Mac can open
        // more at the same moment, for example after a restart of Haven. It needs much less time.
        static let slowStrangersOfOneAddress = 4
        static let shortGreetingTime = Duration.seconds(2)
        // The connections of the people with whom the user shares have their own limits. So they cannot
        // take the place of a device of the user.
        static let connectionsOfAPerson = 8
        static let connectionsOfPeople = 24
        // Each new connection makes a new screen in the program of the session.
        static let newConnectionsOfAPersonInAMinute = 90
        // One person must leave room for the others at a session.
        static let windowsOfAPersonAtASession = ReasonForAPerson.mostWindowsAtASession
        // Portal of a person sends some messages on its control connection. Each one costs work, so a
        // program that sends more than this loses its connection.
        static let messagesOfAPerson = 100
        // A person and a device that the user did not confirm yet only send a few small messages. One
        // thread reads the messages of all clients, so a large one would hold up each session.
        static let messageBytesOfAStranger = 64 * 1024
        // Each new device that uses the code costs work and a question on the screen. So a code stops
        // after this many devices that came and went without a click of the user.
        static let candidatesOfOneCode = 10
        // In seconds. A Mac that nobody used for a day is no different from one of a week.
        static let longestUnusedTime: Double = 24 * 3600
        // The clients of the user hear a change of the sharing at most this often.
        static let timeBetweenSharingReports = Duration.milliseconds(200)
        // Portal of a person sends one short message to a session, and Haven passes none on. A program
        // that sends more than this loses its connection.
        static let ignoredBytesOfAPerson = 64 * 1024
    }

    private enum Polled {
        case listener
        case deviceListener(Int32)
        case client(LinkClient)
        case keeper(LinkClient, Endpoint)
        case fileReader
    }

    // A new device that used the code of the pairing and waits for the user at the Mac.
    private struct Candidate {
        let client: LinkClient
        let name: String
        let kind: DeviceKind
        let key: NoisePublicKey
        let id: Int
    }

    private let engine: HavenEngine
    private let paths: HavenPaths
    private let check: ClientCheck
    private let service: LocalServiceServer?
    private let appearance: GhosttyAppearance
    private let access: DeviceAccess
    private let files: ReceivedFiles
    private let fileReader: FileReader
    private let log: (String) -> Void
    // The client on the Mac that started the pairing, or the Haven app for a pairing that the haven
    // tool started. It gets each change of the pairing. When it closes, the pairing ends.
    private var pairingOwner: LinkClient?
    private var candidate: Candidate?
    private var candidateCount = 0
    // The session of a code of "Share a session". The new pairing then is a different person. This comes
    // from the client that started the pairing, and never from the other side.
    private var pairingShare: NewShare?
    // The Haven app with an open window "Share a session". The window can stay open after its code
    // stopped. The user can still read a code to a different person then, so nothing else may put a code
    // for a device of the user in that window.
    private var shareWindow: LinkClient?
    // A connection belongs to the code that let it in. With the next code, it is nothing anymore.
    private var pairingNumber = 0
    private var candidatesOfThisCode = 0
    private var newConnectionsOfPeople: [UUID: [ContinuousClock.Instant]] = [:]
    private var shares = ShareDesk()
    // What the clients of the user got last about the sharing.
    private var reportedSharing = Sharing()
    private var nextSharingReport: ContinuousClock.Instant?
    // Those since the start of the daemon.
    private var blockedDevices: [BlockedDevice] = []
    private static let mostBlockedDevices = 20
    // The loop of the daemon sets this. It runs after a client changed the settings.
    var onSettingsChange: () -> Void = {}
    // Stays -1 with a service.
    private var listener: Int32 = -1
    private var isStopped = false
    // The file of the socket of this daemon. A different daemon can put its own socket at the same path.
    private var socketFile: ino_t?
    private var clients: [LinkClient] = []
    // What the Haven app got last about Portal on the Mac.
    private var reportedLocalPortal = LocalPortal()
    // Nil until the first look at the Mac.
    private var awake: AwakeState?
    // Each process that sent `hello` as Portal on the Mac. A session connection has no `hello`.
    // Its process tells that it is of Portal, also while Portal has no control connection.
    private var localPortalProcesses: Set<PeerProcess> = []
    private var limiter = ChangeLimiter()
    // The notes for the devices of the user. Only an app can write to iCloud. So the daemon
    // asks the Haven app to write and to delete each note.
    private var notes: NoteDesk
    // The Haven app that gets the requests for the notes now.
    private var noteWriter: LinkClient?
    // True while the engine does the work of a request. A change from a request does not wait. A
    // client must get it before the answer.
    private var isAnswering = false
    private var polled: [Polled] = []
    private var buffer = [UInt8](repeating: 0, count: Limits.readBufferSize)

    // With a service, macOS checks each client on the Mac, and this server opens no socket for them.
    init(engine: HavenEngine, paths: HavenPaths, check: ClientCheck, service: LocalServiceServer? = nil, appearance: GhosttyAppearance, access: DeviceAccess, log: @escaping (String) -> Void) throws {
        self.engine = engine
        self.paths = paths
        self.check = check
        self.service = service
        self.appearance = appearance
        self.access = access
        self.log = log
        files = ReceivedFiles(folder: paths.files, log: log)
        fileReader = try FileReader()
        // A session that needs the user at the start of Haven gives no note. Only a change does.
        notes = NoteDesk(
            isOn: engine.state.sendsNotes,
            sessions: engine.sessions().map { Self.noted($0, in: engine.state) }
        )
        if service == nil {
            // After a restart of the daemon, Portal connects each window again at the same moment.
            // macOS refuses a connection when more connections wait than the backlog permits.
            listener = try UnixSocket.listen(at: paths.daemonSocket, backlog: Int32(Limits.clients))
            socketFile = Self.fileNumber(of: paths.daemonSocket)
        }
        files.removePartsOfTheRunBefore()
        reportedLocalPortal.isBlocked = engine.state.blocksLocalPortal

        engine.onChange = { [unowned self] change in
            followForTheNotes(change, now: .now)
            report(change, now: .now)
        }
        listenForDevices()
    }

    // Makes the sockets for the devices follow the settings and the addresses that the Mac has
    // now. The loop of the daemon calls this each few seconds.
    func listenForDevices() {
        // Without this list, the keychain is closed now. The next look tries again.
        guard service?.readTheOlderSessions() != false else {
            return
        }
        let earlier = access.networks
        let closed = access.update(settings: engine.state.settings, pairedDevices: pairedKeys)
        removeTheDevicesOfAnotherProgram()
        for client in clients where client.network.map({ closed.contains($0.address) }) ?? false {
            client.endpoint.close()
            client.keeper?.close()
        }

        // The Haven app shows the networks. A device does not get them.
        if access.networks != earlier {
            for client in clients where client.isLocal && client.isWatching && client.endpoint.isOpen {
                client.send(.networksChanged(access.networks))
            }
        }
    }

    // Follows the setting "Remove files". The loop of the daemon calls this each few seconds.
    func removeOldFiles(now: Date = .now) {
        let running = Set(engine.state.sessions.map(\.sessionOfTheFiles))
        let removed = files.removeOld(after: engine.state.settings.removesFiles, running: running, now: now)
        guard !removed.isEmpty else {
            return
        }
        // The menu of an ended session that a client still shows must lose "Show files in Finder".
        for session in engine.endedSessions() where removed.contains(session.sessionOfTheFiles) {
            broadcast(.sessionChanged(summary(session)))
        }
    }

    // At the stop of the daemon. A client then finds no socket. So it knows that the daemon does not run.
    func stop() {
        guard !isStopped else {
            return
        }
        isStopped = true
        if listener >= 0 {
            Descriptor.close(listener)
            listener = -1
        }
        access.close()
        if let socketFile, Self.fileNumber(of: paths.daemonSocket) == socketFile {
            unlink(paths.daemonSocket.path(percentEncoded: false))
        }

        for client in clients {
            client.endpoint.close()
            client.keeper?.close()
        }
        clients.removeAll()
        files.dropEachPart()
    }

    private static func fileNumber(of url: URL) -> ino_t? {
        var info = stat()
        guard lstat(url.path(percentEncoded: false), &info) == 0 else {
            return nil
        }
        return info.st_ino
    }

    // MARK: - The loop

    // The entries for poll. The loop gives the same entries back to `handle` after poll.
    func pollEntries() -> [pollfd] {
        polled = [.listener, .fileReader]
        var entries = [service?.clients.descriptor ?? listener, fileReader.descriptor].map { pollfd(fd: $0, events: Int16(POLLIN), revents: 0) }

        for descriptor in access.descriptors {
            polled.append(.deviceListener(descriptor))
            entries.append(pollfd(fd: descriptor, events: Int16(POLLIN), revents: 0))
        }

        for client in clients {
            if !client.endpoint.isClosed {
                polled.append(.client(client))
                entries.append(entry(for: client.endpoint, mayRead: mayRead(from: client)))
            }
            if let keeper = client.keeper, !keeper.isClosed {
                polled.append(.keeper(client, keeper))
                entries.append(entry(for: keeper, mayRead: client.endpoint.outbox.byteCount < Limits.relayBytes))
            }
        }
        return entries
    }

    func handle(_ entries: ArraySlice<pollfd>, now: ContinuousClock.Instant) {
        for (item, entry) in zip(polled, entries) where entry.revents != 0 {
            let readable = entry.revents & Int16(POLLIN | POLLHUP | POLLERR) != 0
            let writable = entry.revents & Int16(POLLOUT) != 0

            // An end can close after poll, in this turn. A new connection can then have the same
            // descriptor number. So an end that is closed is never used again.
            switch item {
            case .listener:
                acceptClients(now: now)
            case .deviceListener(let descriptor):
                acceptDevices(on: descriptor, now: now)
            case .client(let client) where client.endpoint.isClosed:
                continue
            case .keeper(_, let keeper) where keeper.isClosed:
                continue
            // The answers go below, because an answer can also come from a time that is over.
            case .fileReader:
                continue
            case .client(let client):
                if writable {
                    client.endpoint.flush()
                }
                if readable {
                    read(from: client, now: now)
                }
            case .keeper(let client, let keeper):
                if writable {
                    keeper.flush()
                }
                if readable {
                    read(from: keeper, for: client, now: now)
                }
            }
        }

        for answer in fileReader.answers(now: now) {
            clients.first { ObjectIdentifier($0) == answer.client }?.send(answer.frame)
        }
        for id in limiter.due(now: now) {
            reportSession(id)
        }
        for client in clients where client.network?.greetingDeadline.map({ now >= $0 }) ?? false {
            client.endpoint.close()
        }
        end(shares.stopWhatIsOver(now: now), now: now)
        // A window of a person never outlives its share while the session runs.
        closeTheWindowsOfPeople(now: now) { person, session in
            !shares.lets(person, lookAt: session, now: now) && engine.session(session) != nil
        }
        askForNotes(now: now)
        finishTurn(now: now)
        reportSharing(now: now)
    }

    // The next moment when the loop must call `handle`, also when no socket is ready.
    var nextDeadline: ContinuousClock.Instant? {
        let closing = clients.flatMap { [$0.endpoint.closingDeadline, $0.keeper?.closingDeadline, $0.network?.greetingDeadline] }
        return ([limiter.nextDeadline, notes.nextDeadline, fileReader.nextDeadline, shares.nextEnd, nextSharingReport] + closing).compactMap { $0 }.min()
    }

    // A socket with nothing to read or to write now is left out of poll. A side that may not read
    // now could otherwise wake poll again and again when its other end closed.
    private func entry(for endpoint: Endpoint, mayRead: Bool) -> pollfd {
        var events: Int16 = 0
        if mayRead || endpoint.isClosing {
            events |= Int16(POLLIN)
        }
        if !endpoint.outbox.isEmpty {
            events |= Int16(POLLOUT)
        }
        return pollfd(fd: events == 0 ? -1 : endpoint.descriptor, events: events, revents: 0)
    }

    private func mayRead(from client: LinkClient) -> Bool {
        guard let keeper = client.keeper else {
            // A client that sends requests and does not read the answers must wait.
            return client.endpoint.outbox.byteCount < Limits.outboxBytes
        }
        return keeper.outbox.byteCount < Limits.relayBytes
    }

    private func finishTurn(now: ContinuousClock.Instant) {
        for client in clients {
            for endpoint in [client.endpoint, client.keeper].compactMap({ $0 }) {
                endpoint.flush()
                endpoint.continueClosing(now: now)
            }
        }

        let gone = clients.filter(\.isGone)
        clients.removeAll(where: \.isGone)
        for client in gone {
            forget(client, now: now)
        }
    }

    // What the end of a connection changes for its files, for the pairing and for the list of
    // devices.
    private func forget(_ client: LinkClient, now: ContinuousClock.Instant) {
        files.forget(ObjectIdentifier(client))
        fileReader.forget(ObjectIdentifier(client))
        // A refusal of a paired device is no failed try. An example is a refusal for its version.
        if let network = client.network, !network.hasProvedItsKey {
            access.countFailure(of: network.peer, now: now)
        }
        if client === pairingOwner {
            endPairing(refusing: windowWasClosed, now: now)
        }
        if client === shareWindow {
            shareWindow = nil
        }
        if client === candidate?.client {
            candidate = nil
            if access.pairingHasTooManyWrongTries {
                stopTheCodeAfterTooManyWrongTries(now: now)
            } else {
                pairingOwner?.send(.pairingChanged(PairingChange(state: .waitsForDevice)))
            }
        }
        if let device = client.device, client.hasGreeted, !isConnected(device) {
            attempt { try engine.deviceLeft(device) }
        }
        if let person = client.person, client.hasGreeted, !isPersonConnected(person) {
            attempt { try engine.personLeft(person) }
        }
        reportLocalPortal()
    }

    private func attempt(_ work: () throws -> Void) {
        do {
            try work()
        } catch {
            log("\(error)")
        }
    }

    // MARK: - Clients

    private func acceptClients(now: ContinuousClock.Instant) {
        if let service {
            for new in service.clients.take() {
                guard (try? Descriptor.setNonBlocking(new.descriptor)) != nil else {
                    Descriptor.close(new.descriptor)
                    continue
                }
                _ = take(LinkClient(descriptor: new.descriptor, program: new.program), now: now)
            }
            return
        }

        while true {
            let descriptor: Int32?
            do {
                descriptor = try UnixSocket.accept(listener)
            } catch {
                log("accept failed: \(error)")
                return
            }
            guard let descriptor else {
                return
            }

            let client = LinkClient(descriptor: descriptor)
            guard take(client, now: now) else {
                continue
            }
            if let reason = check.refusal(for: descriptor) {
                log("refused a client: \(reason)")
                refuse(client, reason, now: now)
            }
        }
    }

    private func take(_ client: LinkClient, now: ContinuousClock.Instant) -> Bool {
        clients.append(client)
        guard clients.count(where: { $0.network == nil }) <= Limits.clients else {
            refuse(client, "Haven has too many connections right now.", now: now)
            return false
        }
        return true
    }

    // A device gets no refusal: Haven closes the connection without an answer.
    private func acceptDevices(on listener: Int32, now: ContinuousClock.Instant) {
        while true {
            let connection: (descriptor: Int32, peer: NetworkAddress, address: NetworkAddress)?
            do {
                connection = try access.accept(listener, now: now)
            } catch {
                log("accept failed: \(error)")
                return
            }
            guard let connection else {
                return
            }

            let deviceClients = clients.filter { $0.network != nil && $0.person == nil }
            let strangers = deviceClients.filter { !$0.hasGreeted }
            guard deviceClients.count < Limits.deviceClients, strangers.count < Limits.strangers else {
                Descriptor.close(connection.descriptor)
                continue
            }
            let ofThisAddress = strangers.count { $0.network?.peer == connection.peer }
            let time = ofThisAddress < Limits.slowStrangersOfOneAddress ? Limits.greetingTime : Limits.shortGreetingTime
            clients.append(LinkClient(
                descriptor: connection.descriptor,
                peer: connection.peer,
                address: connection.address,
                greetingDeadline: now + time
            ))
        }
    }

    // The content of the bytes that arrived on a network connection, without the encryption. Nil
    // when the connection closed, because the bytes are not from a device that Haven knows.
    private func content(of count: Int, from client: LinkClient, now: ContinuousClock.Instant) -> [UInt8]? {
        buffer.withUnsafeBytes { client.network?.frames.append(UnsafeRawBufferPointer(rebasing: $0[..<count])) }

        var content: [UInt8] = []
        while true {
            guard client.network?.transport != nil else {
                if let exchange = client.network?.exchange {
                    // The second message of a Mac with the code has one fixed length.
                    if let length = client.network?.frames.nextLength, length != CodePairing.answerLength {
                        client.endpoint.close()
                        return nil
                    }
                    guard let answer = client.network?.frames.next() else {
                        return content
                    }
                    finish(exchange, of: client, answer: answer, now: now)
                    return nil
                }
                // The first message of a device has one of two fixed lengths.
                if let length = client.network?.frames.nextLength, length != SecureLink.openingLength, length != CodePairing.openingLength {
                    client.endpoint.close()
                    return nil
                }
                guard let opening = client.network?.frames.next() else {
                    return content
                }
                if CodePairingServer.isAskedFor(by: opening) {
                    guard startExchange(with: client, opening: opening, now: now) else {
                        client.endpoint.close()
                        return nil
                    }
                    continue
                }
                guard admit(client, opening: opening, now: now) else {
                    client.endpoint.close()
                    return nil
                }
                continue
            }

            guard let message = client.network?.frames.next() else {
                return content
            }
            guard let opened = try? client.network?.transport?.open(message) else {
                log("\(client.name) sent a message that is not valid. Its connection ends.")
                client.endpoint.close()
                return nil
            }
            client.network?.hasProvedItsKey = true
            content += opened
        }
    }

    // A Mac that has the code of 6 numbers of "Add a device" asks for the exchange. Haven does one
    // exchange at a time. So a program on the network cannot run many guesses at the same time.
    private func startExchange(with client: LinkClient, opening: [UInt8], now: ContinuousClock.Instant) -> Bool {
        guard !clients.contains(where: { $0.network?.exchange != nil }), let exchange = access.startExchange(opening, now: now) else {
            return false
        }
        client.network?.exchange = exchange
        client.endpoint.send(exchange.offer)
        return true
    }

    // The connection of an exchange ends here. With the code, the Mac gets the data of the Haven
    // and connects again as a new device.
    private func finish(_ exchange: DeviceAccess.Exchange, of client: LinkClient, answer: [UInt8], now: ContinuousClock.Instant) {
        client.network?.exchange = nil
        let result = access.finishExchange(exchange, answer: answer, haven: engine.state.haven, now: now)
        stopTheCodeAfterTooManyWrongTries(now: now)
        guard let result else {
            client.endpoint.close()
            return
        }
        // The Mac proved that it has the code. So the end of this connection is no failed try.
        client.network?.hasProvedItsKey = true
        client.name = "a Mac with the code of \"Add a device\""
        client.endpoint.send(result)
        client.endpoint.finish(now: now)
    }

    // A device that waits for the click of the user had the code already. The wrong tries of a different
    // device must not refuse it. The code itself accepts no device anymore.
    private func stopTheCodeAfterTooManyWrongTries(now: ContinuousClock.Instant) {
        guard access.pairingHasTooManyWrongTries, candidate == nil else {
            return
        }
        log("The code of \"Add a device\" got too many wrong tries. It stops.")
        stopTheCode(now: now)
    }

    private func stopTheCode(now: ContinuousClock.Instant) {
        let owner = pairingOwner
        endPairing(refusing: ReasonForAPerson.codeNoLongerWorks, now: now)
        owner?.send(.pairingChanged(PairingChange(state: .stopped)))
    }

    // What a key can do comes only from the keys of Haven. The state file gives its name.
    private func admit(_ client: LinkClient, opening: [UInt8], now: ContinuousClock.Instant) -> Bool {
        let knownPeople = access.knownPeople ?? []
        let known = (access.knownDevices ?? []).subtracting(knownPeople)
        let people = engine.state.people.filter { knownPeople.contains($0.publicKey) }
        let devices = engine.state.devices.filter { known.contains($0.publicKey) }
        let admission = access.admit(opening, isPaired: { key in (devices + people).contains { $0.publicKey == key } }, now: now)
        stopTheCodeAfterTooManyWrongTries(now: now)
        guard let admission else {
            return false
        }

        if admission.isNew {
            // One code is for one device.
            guard candidate == nil else {
                return false
            }
            // An older Portal knows its number after the handshake. So a device that leaves before its `hello`
            // counts too.
            candidatesOfThisCode += 1
            guard candidatesOfThisCode <= Limits.candidatesOfOneCode else {
                log("The code was used by too many devices. It stops.")
                stopTheCode(now: now)
                return false
            }
            client.origin = .newDevice(admission.device, pairing: pairingNumber)
        } else if let person = people.first(where: { $0.publicKey == admission.device }) {
            guard clients.count(where: { $0.person == person.id }) < Limits.connectionsOfAPerson, clients.count(where: { $0.person != nil }) < Limits.connectionsOfPeople else {
                return false
            }
            guard takesANewConnection(of: person.id, now: now) else {
                return false
            }
            client.origin = .person(person.id)
            client.name = "the person \"\(person.name)\""
        } else {
            guard let device = devices.first(where: { $0.publicKey == admission.device }) else {
                return false
            }
            client.origin = .device(device.id)
            client.name = "the device \"\(device.name)\""
        }
        client.endpoint.send(admission.answer)
        client.network?.transport = admission.transport
        return true
    }

    private func takesANewConnection(of person: UUID, now: ContinuousClock.Instant) -> Bool {
        let recent = (newConnectionsOfPeople[person] ?? []).filter { now - $0 < .seconds(60) }
        guard recent.count < Limits.newConnectionsOfAPersonInAMinute else {
            newConnectionsOfPeople[person] = recent
            return false
        }
        newConnectionsOfPeople[person] = recent + [now]
        return true
    }

    private func read(from client: LinkClient, now: ContinuousClock.Instant) {
        let endpoint = client.endpoint
        guard !endpoint.isClosed else {
            return
        }
        guard !endpoint.isClosing else {
            endpoint.drain(using: &buffer)
            return
        }

        for _ in 0..<Limits.readsPerTurn {
            switch Descriptor.read(endpoint.descriptor, into: &buffer) {
            case .bytes(let count):
                let received: [UInt8]
                if client.network != nil {
                    guard let content = content(of: count, from: client, now: now) else {
                        client.keeper?.finish(now: now)
                        return
                    }
                    received = content
                } else {
                    received = Array(buffer[..<count])
                }

                if client.person != nil, client.keeper != nil {
                    // An encrypted message without content costs work too.
                    guard ignore(count, from: client, now: now) else {
                        return
                    }
                    continue
                }
                if let keeper = client.keeper {
                    keeper.send(received)
                    guard keeper.outbox.byteCount < Limits.relayBytes else {
                        return
                    }
                    continue
                }
                client.decoder.maximumPayload = client.isOfTheUser ? WireFrame.maximumPayload : Limits.messageBytesOfAStranger
                client.decoder.append(received)
                readMessages(of: client, now: now)
                guard endpoint.isOpen else {
                    return
                }
            case .wouldBlock:
                return
            case .closed, .failed:
                endpoint.close()
                client.keeper?.finish(now: now)
                return
            }
        }
    }

    private func read(from keeper: Endpoint, for client: LinkClient, now: ContinuousClock.Instant) {
        guard !keeper.isClosed else {
            return
        }
        guard !keeper.isClosing else {
            keeper.drain(using: &buffer)
            return
        }

        for _ in 0..<Limits.readsPerTurn {
            switch Descriptor.read(keeper.descriptor, into: &buffer) {
            case .bytes(let count):
                client.send(Array(buffer[..<count]))
                guard client.endpoint.outbox.byteCount < Limits.relayBytes else {
                    return
                }
            case .wouldBlock:
                return
            case .closed, .failed:
                keeper.close()
                client.endpoint.finish(now: now)
                return
            }
        }
    }

    private func readMessages(of client: LinkClient, now: ContinuousClock.Instant) {
        do {
            // After `open session`, the rest of the bytes belongs to the keeper.
            while client.endpoint.isOpen, client.keeper == nil, let message = try client.decoder.next() {
                handle(message, from: client, now: now)
            }
        } catch {
            log("\(client.name) sent a message that is not valid: \(error)")
            client.endpoint.close()
        }
    }

    private func refuse(_ client: LinkClient, _ reason: String, now: ContinuousClock.Instant) {
        client.send(.refused(LinkRefusal(reason: reason)))
        client.endpoint.finish(now: now)
    }

    // MARK: - Messages

    private func handle(_ message: LinkMessage, from client: LinkClient, now: ContinuousClock.Instant) {
        guard client.person == nil else {
            handle(message, fromAPerson: client, now: now)
            return
        }
        switch (client.stage, message) {
        case (.greeting, .hello(let hello)):
            greet(client, hello, now: now)
        case (.greeting, .openSession(let request)):
            open(request, for: client, now: now)
        case (.control, .watch):
            client.isWatching = true
            sendTheState(to: client)
        case (.control, .addProject(let request)):
            answer(client, request.request) {
                LinkDone(request: request.request, project: try engine.addProject(name: request.name, folder: request.folder).id)
            }
        case (.control, .renameProject(let request)):
            answer(client, request.request) {
                try engine.renameProject(request.project, to: request.name)
                return LinkDone(request: request.request)
            }
        case (.control, .orderProjects(let request)):
            answer(client, request.request) {
                try engine.orderProjects(request.projects)
                return LinkDone(request: request.request)
            }
        case (.control, .removeProject(let request)):
            answer(client, request.request) {
                let sessions = Set(engine.state.sessions.lazy.filter { $0.project == request.project }.map(\.id))
                try engine.removeProject(request.project)
                // The program of a session can run for some seconds more. Nobody can see it then.
                closeTheWindowsOfPeople(now: now) { _, session in sessions.contains(session) }
                return LinkDone(request: request.request)
            }
        case (.control, .startSession(let request)):
            answer(client, request.request) {
                LinkDone(request: request.request, session: try engine.startSession(project: request.project, group: request.group, program: request.program, tool: request.tool, size: request.size, text: request.text))
            }
        case (.control, .addGroup(let request)):
            answer(client, request.request) {
                LinkDone(request: request.request, group: try engine.addGroup(to: request.project, name: request.name, before: request.before).id)
            }
        case (.control, .moveGroup(let request)):
            answer(client, request.request) {
                try engine.moveGroup(request.group, before: request.before)
                return LinkDone(request: request.request)
            }
        case (.control, .renameGroup(let request)):
            answer(client, request.request) {
                try engine.renameGroup(request.group, to: request.name)
                return LinkDone(request: request.request)
            }
        case (.control, .removeGroup(let request)):
            answer(client, request.request) {
                try engine.removeGroup(request.group, endsSessions: request.endsSessions)
                return LinkDone(request: request.request)
            }
        case (.control, .moveSession(let request)):
            answer(client, request.request) {
                try engine.moveSession(request.session, to: request.project, group: request.group, before: request.before, beforeGroup: request.beforeGroup)
                return LinkDone(request: request.request)
            }
        case (.control, .changeColorsAndFont(let request)):
            answer(client, request.request) {
                try engine.changeColorsAndFont(to: request.colorsAndFont)
                return LinkDone(request: request.request)
            }
        case (.control, .saveTemplate(let request)):
            answer(client, request.request) {
                try engine.saveTemplate(request.template)
                return LinkDone(request: request.request)
            }
        case (.control, .removeTemplate(let request)):
            answer(client, request.request) {
                try engine.removeTemplate(request.template)
                return LinkDone(request: request.request)
            }
        case (.control, .orderTemplates(let request)):
            answer(client, request.request) {
                try engine.orderTemplates(request.order, first: request.templates)
                return LinkDone(request: request.request)
            }
        case (.control, .storeFile(let request)):
            answer(client, request.request) {
                let path = try files.take(request, for: try sessionOfTheFiles(request.session), from: ObjectIdentifier(client))
                if path != nil, let session = request.session {
                    report(.sessionChanged(session), now: now)
                }
                return LinkDone(request: request.request, path: path)
            }
        case (.control, .readFile(let request)):
            do {
                try fileReader.read(request, of: givenFile(request), for: ObjectIdentifier(client), now: now)
            } catch {
                client.send(.failed(LinkFailure(request: request.request, reason: "\(error)")))
            }
        case (.control, .endSession(let request)):
            answer(client, request.request) {
                try engine.endSession(request.session)
                return LinkDone(request: request.request)
            }
        case (.control, .renameSession(let request)):
            answer(client, request.request) {
                try engine.renameSession(request.session, to: request.name)
                return LinkDone(request: request.request)
            }
        case (.control, .allowNameChange(let request)):
            answer(client, request.request) {
                try engine.letTheProgramChangeTheName(of: request.session, request.allowed)
                return LinkDone(request: request.request)
            }
        case (.control, .memoryRequest(let request)):
            client.send(.memory(LinkMemory(request: request.request, sessions: memory())))
        case (.control, .appearanceRequest(let request)):
            client.send(.appearance(LinkAppearance(request: request.request, lines: appearance.lines())))
        case (.control, .folderRequest(let request)):
            let home = engine.state.homeFolderProject.folder
            do {
                try fileReader.start(for: ObjectIdentifier(client), request: request.request, late: "This folder takes too long to open. Try again in a moment.", now: now) {
                    LinkFrame.encode(Self.folders(request, home: home))
                }
            } catch {
                client.send(.failed(LinkFailure(request: request.request, reason: "\(error)")))
            }
        case (.control, .closeSession(let request)):
            answer(client, request.request) {
                try engine.closeSession(request.session)
                return LinkDone(request: request.request)
            }
        case (.control, .continueSession(let request)):
            answer(client, request.request) {
                LinkDone(request: request.request, session: try engine.continueSession(request.session, size: request.size))
            }
        case (.control, .programCheck(let request)):
            do {
                client.send(.programChecked(LinkProgramCheck(request: request.request, programRuns: try engine.programRuns(in: request.session))))
            } catch {
                client.send(.failed(LinkFailure(request: request.request, reason: "\(error)")))
            }
        case (.control, .renameHaven(let request)):
            answer(client, request.request) {
                try engine.renameHaven(to: request.name)
                return LinkDone(request: request.request)
            }
        case (.control, .settingsRequest(let request)):
            client.send(.settings(LinkSettings(request: request.request, settings: engine.state.settings)))
        case (.control, .changeSettings(let request)):
            answer(client, request.request) {
                let earlier = engine.state.settings
                try engine.changeSettings(to: try settings(request.settings, from: client))
                // The client that asked knows its own change.
                if engine.state.settings != earlier {
                    broadcast(.settingsChanged(engine.state.settings)) { $0.followsSettings && $0 !== client }
                }
                onSettingsChange()
                listenForDevices()
                notes.setSwitch(engine.state.sendsNotes)
                removeOldFiles()
                return LinkDone(request: request.request)
            }
        case (.control, .accessRequest(let request)):
            client.send(.access(LinkAccess(request: request.request, canOpenAllFiles: FileAccess.canOpenAllFiles())))
        case (.control, .startPairing(let request)):
            answerAtTheMac(client, request.request) {
                client.send(.pairing(try startPairing(request, for: client, now: now)))
            }
        case (.control, .confirmPairing(let request)):
            answerAtTheMac(client, request.request) {
                client.send(.done(try confirmPairing(request, for: client, now: now)))
            }
        case (.control, .cancelPairing(let request)):
            answerAtTheMac(client, request.request) {
                if client === pairingOwner {
                    endPairing(refusing: windowWasClosed, now: now)
                }
                if client === shareWindow, request.windowStaysOpen != true {
                    shareWindow = nil
                }
                client.send(.done(LinkDone(request: request.request)))
            }
        case (.control, .removeDevice(let request)):
            answer(client, request.request) {
                if engine.state.people.contains(where: { $0.id == request.device }) {
                    try removePerson(request.device, now: now)
                } else {
                    try engine.removeDevice(request.device)
                }
                forgetTheKeysThatAreGone()
                return LinkDone(request: request.request)
            }
        case (.control, .shareSession(let request)):
            answer(client, request.request) {
                try share(request, for: client, now: now)
                return LinkDone(request: request.request, session: request.session)
            }
        case (.control, .shareWithSomebodyNew(let request)):
            answer(client, request.request) {
                try shareWithSomebodyNew(request, for: client, now: now)
                return LinkDone(request: request.request, session: request.share.session)
            }
        case (.control, .stopSharing(let request)):
            answer(client, request.request) {
                end(shares.stop(session: request.session, person: request.person), now: now)
                return LinkDone(request: request.request)
            }
        case (.control, .checkNetworks(let request)):
            listenForDevices()
            client.send(.done(LinkDone(request: request.request)))
        case (.control, .changeLocalPortal(let request)):
            guard client.isLocal else {
                client.send(.failed(LinkFailure(request: request.request, reason: "Portal on the Mac can only be changed at the Mac with Haven.")))
                return
            }
            answer(client, request.request) {
                try blockLocalPortal(request.isBlocked, now: now)
                return LinkDone(request: request.request)
            }
        case (.control, .report(let report)):
            // An AI tool runs inside a session, on the Mac with Haven. A device has no such tool.
            guard client.isLocal else {
                client.send(.failed(LinkFailure(request: report.request, reason: "Only a program on the Mac with Haven can report for a session.")))
                return
            }
            answer(client, report.request) {
                try engine.report(report)
                return LinkDone(request: report.request)
            }
        case (.control, .noteAnswer(let answer)) where client.writesNotes:
            notes.take(answer, now: now, log: log)
        case (.control, .unwatchedWindows(let windows)) where client.isOfTheUser:
            take(windows, of: client, now: now)
        case (.provingItsCheckNumber(let device, let commitment, let valueOfHaven), .checkNumberValueOfPortal(let value)):
            take(value, of: device, client: client, commitment: commitment, valueOfHaven: valueOfHaven, now: now)
        default:
            // The client does not follow the order of the messages. Nothing that it sends next can
            // be trusted. So the connection ends.
            log("\(client.name) sent a message that does not fit. Its connection ends.")
            client.endpoint.close()
        }
    }

    private func greet(_ client: LinkClient, _ hello: LinkHello, now: ContinuousClock.Instant) {
        guard hello.version == LinkProtocol.version else {
            refuse(client, Self.otherVersion(hello.version), now: now)
            return
        }
        client.network?.greetingDeadline = nil
        client.followsTemplates = hello.followsTemplates == true
        client.followsColorsAndFont = hello.followsColorsAndFont == true
        client.followsAwake = hello.followsAwake == true
        client.followsProjectOrder = hello.followsProjectOrder == true
        client.followsSharing = hello.knowsSharing == true

        switch client.origin {
        case .local:
            guard client.canSayThatItIs(hello.client) else {
                log("A program says that it is \"\(hello.client.rawValue)\", and its signature is of a different program. Its connection ends.")
                client.endpoint.close()
                return
            }
            if hello.client == .portal, let process = client.process {
                localPortalProcesses.insert(process)
            }
            guard hello.client != .portal || !engine.state.blocksLocalPortal else {
                refuse(client, Self.localPortalIsBlocked, now: now)
                // After a restart of Haven, Portal can open a session before its first `hello`.
                closeTheConnectionsOfLocalPortal(except: client, now: now)
                return
            }
            client.app = hello.client
            // Only the Haven app has iCloud. So only the Haven app can take the notes.
            client.writesNotes = hello.client == .havenApp && hello.writesNotes == true
            client.showsPairings = hello.client == .havenApp && hello.showsPairings == true
            client.followsSettings = hello.followsSettings == true
            client.name = "\(hello.client.rawValue) \"\(hello.name)\""
            client.stage = .control
            client.send(.welcome(LinkWelcome(haven: engine.state.haven, macKind: .ofThisMac, makesNotes: true, colorsAndFont: engine.state.colorsAndFont, build: ProgramBuild.ofThisProgram, takesFiles: true, givesFiles: true, ordersProjects: true, sharesSessions: true, knowsUnwatchedWindows: true)))
            reportLocalPortal()
        case .device(let id):
            welcome(client, asDevice: id)
        case .person(let id):
            guard client.followsSharing else {
                refuse(client, ReasonForAPerson.portalIsTooOld, now: now)
                return
            }
            welcome(client, asPerson: id)
        case .newDevice(let key, let pairing):
            // The code can stop between the handshake and this message. A different code can show then.
            // It can give more than the code that let this connection in.
            guard let kind = hello.device, pairing == pairingNumber, candidate == nil, pairingOwner != nil, access.acceptsNewDevice(now: now) else {
                client.endpoint.close()
                return
            }
            // The number is the only proof of who looks. So a person always has one.
            guard pairingShare == nil || (client.followsSharing && hello.showsCheckNumber == true) else {
                refuse(client, ReasonForAPerson.portalIsTooOld, now: now)
                return
            }
            guard pairingShare != nil || access.knownPeople?.contains(key) != true else {
                refuse(client, Self.personIsNoDevice, now: now)
                return
            }
            let device = LinkClient.NewDevice(name: StoredDevice.cleanName(hello.name, kind: kind), kind: kind, key: key, pairing: pairing)
            client.name = "the new device \"\(device.name)\""
            if let commitment = hello.checkNumberCommitment {
                let value = CheckNumberValue()
                client.stage = .provingItsCheckNumber(device, commitment: commitment, value: value)
                client.network?.greetingDeadline = now + Limits.greetingTime
                client.send(.checkNumberValueOfHaven(value))
                return
            }
            let checkNumber = hello.showsCheckNumber == true
                ? client.network?.transport.map { CheckNumber(handshakeHash: $0.handshakeHash) }
                : nil
            askTheUser(about: device, of: client, checkNumber: checkNumber)
        case .stranger:
            client.endpoint.close()
        }
    }

    private func take(_ value: CheckNumberValue, of device: LinkClient.NewDevice, client: LinkClient, commitment: Data, valueOfHaven: CheckNumberValue, now: ContinuousClock.Instant) {
        client.network?.greetingDeadline = nil
        // The code can stop between the two messages, or a different device can wait now.
        guard
            let hash = client.network?.transport?.handshakeHash, value.commitment(handshakeHash: hash) == commitment,
            device.pairing == pairingNumber, candidate == nil, pairingOwner != nil, access.acceptsNewDevice(now: now)
        else {
            log("\(client.name) sent a value that does not fit, or its code stopped. Its connection ends.")
            client.endpoint.close()
            return
        }
        askTheUser(about: device, of: client, checkNumber: CheckNumber(handshakeHash: hash, ofPortal: value, ofHaven: valueOfHaven))
    }

    private func askTheUser(about device: LinkClient.NewDevice, of client: LinkClient, checkNumber: CheckNumber?) {
        client.stage = .waitingForConfirmation
        candidateCount += 1
        candidate = Candidate(client: client, name: device.name, kind: device.kind, key: device.key, id: candidateCount)
        pairingOwner?.send(.pairingChanged(PairingChange(state: .waitsForConfirmation, deviceName: device.name, deviceKind: device.kind, checkNumber: checkNumber, candidate: candidateCount)))
    }

    private func welcome(_ client: LinkClient, asDevice id: UUID) {
        let wasConnected = isConnected(id)
        client.origin = .device(id)
        client.stage = .control
        client.send(.welcome(LinkWelcome(haven: engine.state.haven, addresses: access.addresses, localName: access.localName, port: access.port, device: id, macKind: .ofThisMac, makesNotes: true, colorsAndFont: engine.state.colorsAndFont, takesFiles: true, givesFiles: true, ordersProjects: true, sharesSessions: true, knowsUnwatchedWindows: true)))
        if !wasConnected {
            reportDevice(id)
        }
    }

    private func open(_ request: OpenSession, for client: LinkClient, now: ContinuousClock.Instant) {
        guard request.version == LinkProtocol.version else {
            refuse(client, Self.otherVersion(request.version), now: now)
            return
        }
        // A client on the Mac and a paired device can open each session. A person can open a shared one.
        guard client.isOfTheUser || client.person != nil else {
            client.endpoint.close()
            return
        }
        if let person = client.person, !shares.lets(person, lookAt: request.session, now: now) {
            refuse(client, ReasonForAPerson.sessionIsNotShared, now: now)
            return
        }
        if let person = client.person, clients.count(where: { $0.person == person && $0.watchedSession == request.session && !$0.endpoint.isClosed }) >= Limits.windowsOfAPersonAtASession {
            refuse(client, ReasonForAPerson.tooManyWindows, now: now)
            return
        }
        guard !engine.state.blocksLocalPortal || !client.isSessionConnection(ofOneOf: localPortalProcesses) else {
            refuse(client, Self.localPortalIsBlocked, now: now)
            return
        }
        client.network?.greetingDeadline = nil
        guard engine.state.sessions.contains(where: { $0.id == request.session }) else {
            refuse(client, StateError.sessionNotFound.description, now: now)
            return
        }
        guard let descriptor = try? engine.openKeeper(request.session) else {
            refuse(client, EngineError.noConnection.description, now: now)
            return
        }
        let keeper = Endpoint(descriptor: descriptor)
        guard (try? Descriptor.setNonBlocking(descriptor)) != nil else {
            refuse(client, EngineError.noConnection.description, now: now)
            return
        }

        let device = client.device
        let wasConnected = device.map(isConnected) ?? true
        client.name = "a window of the session \(request.session)"
        client.stage = .relay(keeper)
        client.openedSession = request.session
        client.send(.sessionOpened)
        if let person = client.person {
            // Haven itself says that this connection only looks, and if it gets the earlier output. The bytes
            // of the person do not pass.
            client.watchedSession = request.session
            let includesEarlierOutput = shares.givesEarlierOutput(of: request.session, to: person, now: now)
            keeper.send(WireFrame.encode(.hello(Hello(kind: .viewer, includesEarlierOutput: includesEarlierOutput))))
            _ = ignore(client.decoder.takeRest().count, from: client, now: now)
            return
        }
        keeper.send(client.decoder.takeRest())
        if let device, !wasConnected {
            reportDevice(device)
        }
    }

    // MARK: - Devices

    private var pairedKeys: Set<NoisePublicKey> {
        Set(engine.state.devices.map(\.publicKey))
    }

    // A program of the user can write a device into the state file. It did not get the click on
    // "Confirm", and its key is not with the keys of Haven. So it leaves the list and the user hears it.
    // With a new key of Haven, no device of before can connect. That is not the work of a program, so
    // the devices then only leave the list.
    private func removeTheDevicesOfAnotherProgram() {
        guard let known = access.knownDevices else {
            return
        }
        let strange = engine.state.devices.filter { !known.contains($0.publicKey) }
        for device in strange {
            attempt { try engine.removeDevice(device.id) }
        }
        // A device that Haven could not remove from its file has no access. The next check tries again.
        let removed = strange.filter { device in !engine.state.devices.contains { $0.id == device.id } }
        for device in removed {
            log("The key of the device \"\(device.name)\" is not with the keys of Haven. The device is removed.")
        }
        if !access.hasANewKey {
            let new = removed.map { BlockedDevice(name: PlainText.name($0.name, longest: Device.longestName)) }
            blockedDevices = Array((blockedDevices + new).suffix(Self.mostBlockedDevices))
        }
        // A person has no share after a start of Haven. So a strange line in the list of people gives
        // nothing, and it only leaves the list.
        if let knownPeople = access.knownPeople {
            for person in engine.state.people where !knownPeople.contains(person.publicKey) {
                attempt { try engine.removePerson(person.id) }
            }
        }
        forgetTheKeysThatAreGone()
        if !removed.isEmpty {
            for client in clients where client.app == .havenApp && client.isWatching && client.endpoint.isOpen {
                sendTheState(to: client)
            }
        }
    }

    private func forgetTheKeysThatAreGone() {
        access.forgetEachKey(exceptDevices: pairedKeys, andPeople: Set(engine.state.people.map(\.publicKey)))
    }

    // A device has a connection when it sent its first message on a connection that is still open.
    private func isConnected(_ device: UUID) -> Bool {
        clients.contains { $0.device == device && $0.hasGreeted && !$0.endpoint.isClosed }
    }

    private func devices() -> [Device] {
        engine.state.devices.map { Device($0, isConnected: isConnected($0.id)) }
    }

    private func reportDevice(_ id: UUID) {
        guard let device = engine.state.devices.first(where: { $0.id == id }) else {
            return
        }
        broadcast(.deviceChanged(Device(device, isConnected: isConnected(id))))
    }

    // MARK: - Portal on the Mac with Haven

    private static let localPortalIsBlocked = "Portal on this Mac was removed from Haven's devices. To allow it again, open Haven's settings, click Devices, then click Allow."

    private func localPortal() -> LocalPortal {
        LocalPortal(
            isConnected: clients.contains { $0.isLocalPortal && !$0.endpoint.isClosed },
            isBlocked: engine.state.blocksLocalPortal
        )
    }

    // Only the Haven app shows Portal on the Mac. So only the Haven app gets a change.
    private func reportLocalPortal() {
        let portal = localPortal()
        guard portal != reportedLocalPortal else {
            return
        }
        reportedLocalPortal = portal
        for client in clients where client.app == .havenApp && client.isWatching && client.endpoint.isOpen {
            client.send(.localPortalChanged(portal))
        }
    }

    // Portal on the Mac loses each connection at once, also a session that it shows.
    private func blockLocalPortal(_ isBlocked: Bool, now: ContinuousClock.Instant) throws {
        try engine.blockLocalPortal(isBlocked)
        if isBlocked {
            closeTheConnectionsOfLocalPortal(now: now)
        }
        reportLocalPortal()
    }

    private func closeTheConnectionsOfLocalPortal(except refused: LinkClient? = nil, now: ContinuousClock.Instant) {
        for client in clients where client !== refused {
            guard client.isLocalPortal || client.isSessionConnection(ofOneOf: localPortalProcesses) else {
                continue
            }
            client.endpoint.close()
            client.keeper?.finish(now: now)
        }
    }

    // The user chooses at the Mac on which networks Haven listens, if Haven sends notifications
    // and crash reports, when it removes files and what the AI tools on the Mac may do. A device
    // cannot change that. Haven keeps its own value for each setting that a request has no value for.
    //
    // An AI tool with a terminal can run the haven tool. So only the Haven app can give the AI tools
    // more access. Less access is no risk, so each client on the Mac can choose that. The same goes for the
    // networks: a tool must not open a network that the user turned off.
    private func settings(_ sent: SentSettings, from client: LinkClient) throws -> HavenSettings {
        if client.isLocal, client.app != .havenApp {
            let current = engine.state.settings
            if let access = sent.mcpAccess, access > current.mcpAccess {
                throw SettingsError.onlyTheAppGivesMoreAccess
            }
            let opensANetwork = sent.listensOnHomeNetwork == true && !current.listensOnHomeNetwork || sent.listensOnVPN == true && !current.listensOnVPN
            guard !opensANetwork else {
                throw SettingsError.onlyTheAppTurnsOnANetwork
            }
        }
        var allowed = sent
        if !client.isLocal {
            allowed.listensOnHomeNetwork = nil
            allowed.listensOnVPN = nil
            allowed.sendsNotifications = nil
            allowed.sendsCrashReports = nil
            allowed.removesFiles = nil
            allowed.mcpAccess = nil
        }
        return engine.state.settings.changed(by: allowed)
    }

    // A new device can only be added at the Mac with Haven. So a stolen device cannot add a device.
    private func answerAtTheMac(_ client: LinkClient, _ request: Int, _ work: () throws -> Void) {
        guard client.isLocal else {
            client.send(.failed(LinkFailure(request: request, reason: "A device can only be added at the Mac with Haven.")))
            return
        }
        do {
            try work()
        } catch {
            client.send(.failed(LinkFailure(request: request, reason: "\(error)")))
        }
    }

    // The user confirms each new device in the Haven app. So a pairing of the haven tool belongs to
    // that app, which shows the same code.
    //
    // The user gives the code of "Share a session" to a different person. So nothing else can turn that
    // code into one that adds a device of the user.
    private func startPairing(_ request: StartPairing, for client: LinkClient, now: ContinuousClock.Instant) throws -> LinkPairing {
        var owner = client
        if let share = request.share {
            guard client.app == .havenApp else {
                throw SharingError.onlyTheAppShowsACode
            }
            try checkThatItCanBeShared(share.session)
        }
        if client.app != .havenApp {
            guard shareWindow == nil else {
                throw SharingError.aCodeForAPersonShows
            }
            // The haven tool shows the code in the session where it runs.
            guard shares.shares.isEmpty else {
                throw SharingError.aSessionIsShared
            }
        }
        if client.app == .tool {
            guard let app = appThatShowsPairings else {
                throw PairingError.noAppToConfirm
            }
            guard candidate == nil else {
                throw PairingError.aDeviceWaits
            }
            guard request.keepsAnOpenPairing != true || pairingOwner == nil else {
                throw PairingError.aPairingIsOpen
            }
            owner = app
        }
        let pairing = try showANewCode(request.request, share: request.share, ownedBy: owner, now: now)
        if owner !== client {
            owner.send(.pairingStarted(pairing))
        }
        return pairing
    }

    private var appThatShowsPairings: LinkClient? {
        clients.first { $0.showsPairings && $0.endpoint.isOpen }
    }

    private func showANewCode(_ request: Int, share: NewShare?, ownedBy owner: LinkClient, now: ContinuousClock.Instant) throws -> LinkPairing {
        endPairing(refusing: ReasonForAPerson.codeNoLongerWorks, now: now)
        listenForDevices()

        let invitation = try access.startPairing(haven: engine.state.haven, isForAPerson: share != nil, now: now)
        pairingNumber += 1
        candidatesOfThisCode = 0
        pairingOwner = owner
        pairingShare = share
        shareWindow = share == nil ? nil : owner
        return LinkPairing(
            request: request,
            invitation: invitation,
            expiresAt: Date.now.addingTimeInterval(Double(Pairing.lifetime.components.seconds)),
            macCode: access.macCode,
            share: share
        )
    }

    private func confirmPairing(_ request: ConfirmPairing, for client: LinkClient, now: ContinuousClock.Instant) throws -> LinkDone {
        guard client === pairingOwner, let candidate else {
            throw PairingError.noDeviceWaits
        }
        guard request.accepted else {
            endPairing(refusing: pairingShare == nil ? "This device wasn't confirmed on the Mac." : ReasonForAPerson.wasNotConfirmed, now: now)
            return LinkDone(request: request.request)
        }
        guard request.candidate == nil || request.candidate == candidate.id else {
            throw PairingError.aDifferentDeviceWaits
        }

        if let share = pairingShare {
            try checkThatItCanBeShared(share.session)
            try access.remember(candidate.key, asAPerson: true)
            let person = try engine.addPerson(name: request.name ?? candidate.name, kind: candidate.kind, publicKey: candidate.key)
            closeTheConnectionsOfPeopleWhoAreGone(now: now)
            shares.share(share.session, with: person.id, for: share.time, includesEarlierOutput: share.includesEarlierOutput == true, now: now, date: .now)
            pairingIsDone(refusing: ReasonForAPerson.codeNoLongerWorks, now: now)
            shareWindow = nil
            welcome(candidate.client, asPerson: person.id)
            return LinkDone(request: request.request, session: share.session, person: person.id)
        }

        try access.remember(candidate.key)
        let device = try engine.addDevice(name: candidate.name, kind: candidate.kind, publicKey: candidate.key)
        closeTheConnectionsOfPeopleWhoAreGone(now: now)
        pairingIsDone(refusing: ReasonForAPerson.codeNoLongerWorks, now: now)
        welcome(candidate.client, asDevice: device.id)
        return LinkDone(request: request.request, device: device.id)
    }

    // A connection that has the old code has nothing to wait for. A device that said who it is gets the
    // reason. Each other one only loses its connection.
    private func pairingIsDone(refusing reason: String, now: ContinuousClock.Instant) {
        candidate = nil
        pairingOwner = nil
        pairingShare = nil
        access.endPairing()
        for client in clients {
            guard case .newDevice = client.origin else {
                continue
            }
            switch client.stage {
            case .greeting: client.endpoint.close()
            case .provingItsCheckNumber: refuse(client, reason, now: now)
            case .waitingForConfirmation, .control, .relay: break
            }
        }
    }

    private var windowWasClosed: String {
        pairingShare == nil ? "\"Add a device\" was closed on the Mac." : ReasonForAPerson.sharingStopped
    }

    // Stops the code. A device that waits for the confirmation gets the reason.
    private func endPairing(refusing reason: String, now: ContinuousClock.Instant) {
        if let candidate {
            refuse(candidate.client, reason, now: now)
        }
        pairingIsDone(refusing: reason, now: now)
    }

    // MARK: - The people with whom the user shares

    private static let personIsNoDevice = "This Portal can only look at shared sessions. To add it as a device, first remove it in Haven's settings, under Devices."

    // The complete list of what a person can ask for. Haven refuses each other request, and a message
    // that is no request ends the connection.
    private func handle(_ message: LinkMessage, fromAPerson client: LinkClient, now: ContinuousClock.Instant) {
        client.messagesOfAPerson += 1
        guard client.messagesOfAPerson <= Limits.messagesOfAPerson else {
            log("\(client.name) sent too many messages. The connection ends.")
            client.endpoint.close()
            return
        }
        switch (client.stage, message) {
        case (.greeting, .hello(let hello)):
            greet(client, hello, now: now)
        case (.greeting, .openSession(let request)):
            open(request, for: client, now: now)
        case (.control, .watch):
            client.isWatching = true
            client.send(.state(stateForAPerson(client, now: now)))
        // The person removed this Haven from Portal. A person can take only themselves off the list. The end
        // of the connection is the answer.
        case (.control, .removeDevice(let request)) where request.device == client.person:
            attempt { try removePerson(request.device, now: now) }
            forgetTheKeysThatAreGone()
        default:
            guard case .control = client.stage, let request = message.requestNumber else {
                log("\(client.name) sent a message that does not fit. Its connection ends.")
                client.endpoint.close()
                return
            }
            client.send(.failed(LinkFailure(request: request, reason: ReasonForAPerson.canOnlyLook)))
        }
    }

    private func welcome(_ client: LinkClient, asPerson id: UUID) {
        client.origin = .person(id)
        client.stage = .control
        client.send(.welcome(LinkWelcome(haven: engine.state.haven, addresses: access.addresses, localName: access.localName, port: access.port, device: id, macKind: .ofThisMac, isForAPerson: true)))
    }

    private func stateForAPerson(_ client: LinkClient, now: ContinuousClock.Instant) -> LinkState {
        let shared = client.person.map { shares.sessions(for: $0, now: now) } ?? []
        let sessions = engine.sessions().filter { shared.contains($0.stored.id) }.map { SessionSummary($0).forAPerson }
        client.toldAboutSessions = Dictionary(sessions.map { ($0.id, $0) }) { first, _ in first }
        return LinkState(projects: [.sharedSessions(by: engine.state.haven.name)], sessions: sessions)
    }

    private func tellThePeople(about id: SessionID, now: ContinuousClock.Instant) {
        guard let session = engine.session(id) else {
            return
        }
        for client in clients where client.isWatching && client.endpoint.isOpen {
            guard let person = client.person, shares.lets(person, lookAt: id, now: now) else {
                continue
            }
            let summary = SessionSummary(session).forAPerson
            guard client.toldAboutSessions[id] != summary else {
                continue
            }
            client.toldAboutSessions[id] = summary
            client.send(.sessionChanged(summary))
            closeWhenItDoesNotRead(client)
        }
    }

    private func closeWhenItDoesNotRead(_ client: LinkClient) {
        guard client.endpoint.outbox.byteCount > Limits.outboxBytes else {
            return
        }
        log("\(client.name) does not read its changes. Its connection ends.")
        client.endpoint.close()
    }

    // False when the person sent too much. Their connection is then closed.
    private func ignore(_ count: Int, from client: LinkClient, now: ContinuousClock.Instant) -> Bool {
        client.ignoredBytes += count
        guard client.ignoredBytes <= Limits.ignoredBytesOfAPerson else {
            log("\(client.name) sent too much to a session that they can only look at. The connection ends.")
            client.endpoint.close()
            client.keeper?.finish(now: now)
            return false
        }
        return true
    }

    private func checkThatItCanBeShared(_ session: SessionID) throws {
        guard engine.session(session) != nil else {
            throw StateError.sessionNotFound
        }
        guard engine.takesViewers(session) else {
            throw SharingError.startedWithAnOlderHaven
        }
    }

    // Only the user at the Mac shares a session: in the Haven app or in Portal on that Mac. The haven tool
    // and a device cannot. An AI tool can run the haven tool, and a device can be stolen.
    private func checkThatTheUserShares(_ client: LinkClient) throws {
        guard client.isLocal, client.app == .havenApp || client.app == .portal else {
            throw SharingError.onlyAtTheMac
        }
    }

    private func share(_ request: ShareSession, for client: LinkClient, now: ContinuousClock.Instant) throws {
        try checkThatTheUserShares(client)
        guard engine.state.people.contains(where: { $0.id == request.person }) else {
            throw StateError.personNotFound
        }
        try checkThatItCanBeShared(request.session)
        shares.share(request.session, with: request.person, for: request.time, includesEarlierOutput: request.includesEarlierOutput == true, now: now, date: .now)
        tellThePeople(about: request.session, now: now)
    }

    // Portal shows no code. So the Haven app shows it, and the user confirms the person there.
    private func shareWithSomebodyNew(_ request: ShareWithSomebodyNew, for client: LinkClient, now: ContinuousClock.Instant) throws {
        try checkThatTheUserShares(client)
        try checkThatItCanBeShared(request.share.session)
        guard let app = appThatShowsPairings else {
            throw SharingError.noAppToConfirm
        }
        guard candidate == nil else {
            throw PairingError.aDeviceWaits
        }
        app.send(.pairingStarted(try showANewCode(request.request, share: request.share, ownedBy: app, now: now)))
    }

    // The person loses the session at once. A session that ended closes its own connections: the person
    // then still gets the news of its end.
    private func end(_ ended: [ShareDesk.Share], now: ContinuousClock.Instant) {
        for share in ended {
            for client in clients where client.person == share.person {
                if client.watchedSession == share.session, engine.session(share.session) != nil {
                    client.endpoint.close()
                    client.keeper?.finish(now: now)
                }
                if client.isWatching {
                    client.toldAboutSessions[share.session] = nil
                    client.send(.removed(LinkRemoval(sessions: [share.session])))
                    closeWhenItDoesNotRead(client)
                }
            }
        }
    }

    private func closeTheWindowsOfPeople(now: ContinuousClock.Instant, where isOver: (_ person: UUID, _ session: SessionID) -> Bool) {
        for client in clients {
            guard let person = client.person, let session = client.watchedSession, !client.endpoint.isClosed, isOver(person, session) else {
                continue
            }
            client.endpoint.close()
            client.keeper?.finish(now: now)
        }
    }

    private func removePerson(_ id: UUID, now: ContinuousClock.Instant) throws {
        try engine.removePerson(id)
        closeTheConnectionsOfPeopleWhoAreGone(now: now)
    }

    private func closeTheConnectionsOfPeopleWhoAreGone(now: ContinuousClock.Instant) {
        let known = Set(engine.state.people.map(\.id))
        for person in Set(shares.shares.map(\.person)).subtracting(known) {
            _ = shares.stop(person: person)
        }
        for client in clients {
            guard let person = client.person, !known.contains(person) else {
                continue
            }
            client.endpoint.close()
            client.keeper?.finish(now: now)
        }
    }

    private func isPersonConnected(_ id: UUID) -> Bool {
        clients.contains { $0.person == id && $0.hasGreeted && !$0.endpoint.isClosed }
    }

    private func sharing() -> Sharing {
        Sharing(
            people: engine.state.people.map { Person($0, isConnected: isPersonConnected($0.id)) },
            shares: shares.shares.map { share in
                SessionShare(
                    session: share.session,
                    person: share.person,
                    until: share.until,
                    isLooking: clients.contains { $0.person == share.person && $0.watchedSession == share.session && !$0.endpoint.isClosed }
                )
            }
        )
    }

    // Each client of the user shows what is shared, and with whom. So a look at the end of each turn of
    // the loop finds each change. A person can open and close a session quickly, so a change waits a short
    // time after the one before it.
    private func reportSharing(now: ContinuousClock.Instant) {
        if let nextSharingReport, now < nextSharingReport {
            return
        }
        nextSharingReport = nil
        let sharing = sharing()
        guard sharing != reportedSharing else {
            return
        }
        reportedSharing = sharing
        nextSharingReport = now + Limits.timeBetweenSharingReports
        broadcast(.sharingChanged(sharing)) { $0.followsSharing }
    }

    private func answer(_ client: LinkClient, _ request: Int, _ work: () throws -> LinkDone) {
        isAnswering = true
        defer { isAnswering = false }

        do {
            client.send(.done(try work()))
        } catch {
            client.send(.failed(LinkFailure(request: request, reason: "\(error)")))
        }
    }

    private static func otherVersion(_ version: UInt16) -> String {
        "Haven on the Mac and this app use different versions (\(LinkProtocol.version) and \(version)). Update both to the latest version."
    }

    // MARK: - The notes for the devices

    // The notes see each change of a session at once. A change for the clients can wait. The
    // wait of a note must start when the session changes.
    private func followForTheNotes(_ change: HavenChange, now: ContinuousClock.Instant) {
        switch change {
        case .sessionChanged(let id):
            guard let session = engine.session(id) else {
                notes.forget(id)
                return
            }
            notes.follow(noted(session), now: now)
        case .sessionEnded(let session):
            notes.forget(session.id)
        case .sessionsRemoved(let ids):
            for id in ids {
                notes.forget(id)
            }
        case .deviceChanged, .deviceRemoved:
            notes.setSwitch(engine.state.sendsNotes)
        default:
            break
        }
    }

    // The user left the Mac of this client, or is back.
    private func take(_ windows: UnwatchedWindows, of client: LinkClient, now: ContinuousClock.Instant) {
        let before = client.unwatchedSessions
        let sessions = Set(windows.sessions.prefix(UnwatchedWindows.mostSessions))
        // A device chooses this number. A very large one is no time.
        let unusedFor = windows.unusedFor.isFinite ? min(max(windows.unusedFor, 0), Limits.longestUnusedTime) : 0
        client.unwatchedSessions = sessions
        for session in before.union(sessions).compactMap(engine.session) {
            notes.follow(noted(session), now: now)
        }
        for id in before.subtracting(sessions) {
            notes.userIsBack(id)
        }
        for id in sessions.subtracting(before) {
            notes.userLeft(id, lastUse: now - .seconds(unusedFor), now: now)
        }
    }

    // A window that nobody can see is no window for the notes. Haven counts these windows itself,
    // because a locked Portal closes its window.
    private func noted(_ session: EngineSession) -> NotedSession {
        var noted = Self.noted(session, in: engine.state)
        let portals = clients.filter { $0.endpoint.isOpen && $0.unwatchedSessions.contains(noted.id) }
        guard !portals.isEmpty else {
            return noted
        }
        let unwatched = clients.count { window in
            window.openedSession == noted.id && portals.contains(where: window.isWindow)
        }
        noted.isShown = (SessionSummary(session).windows ?? 0) > unwatched
        return noted
    }

    // A note uses what a client sees of the session: the state that a list shows and the
    // number of windows.
    static func noted(_ session: EngineSession, in state: HavenState) -> NotedSession {
        let summary = SessionSummary(session)
        return NotedSession(
            id: summary.id,
            kind: SessionNote.Kind(summary.activity),
            isShown: (summary.windows ?? 0) > 0,
            name: summary.nameInANotification,
            program: summary.programName,
            project: state.projects.first { $0.id == summary.project }?.name ?? ""
        )
    }

    // Sends what the notes need to the Haven app. Without such an app, each request waits.
    private func askForNotes(now: ContinuousClock.Instant) {
        let writer = clients.first { $0.writesNotes && $0.endpoint.isOpen }
        if writer !== noteWriter {
            if noteWriter != nil {
                notes.writerLeft()
            }
            noteWriter = writer
            if writer != nil {
                notes.writerConnected()
            }
        }

        if let request = notes.request(now: now, date: .now, haven: engine.state.haven) {
            writer?.send(.noteRequest(request))
        }
    }

    // MARK: - How the Mac stays awake

    func show(_ awake: AwakeState) {
        guard awake != self.awake else {
            return
        }
        self.awake = awake
        broadcast(.awakeChanged(awake)) { $0.followsAwake }
    }

    func warnOfTheSleep(_ limit: AwakeLimit, now: ContinuousClock.Instant) {
        notes.warn(of: limit, now: now, date: .now, haven: engine.state.haven)
    }

    func sleepIsOver() {
        notes.sleepIsOver()
    }

    var sleepWarningIsOut: Bool {
        notes.sleepWarningIsOut
    }

    // MARK: - What the clients get

    private func sendTheState(to client: LinkClient) {
        let frame = StateFrame(state(for: client))
        if frame.sessionsLeftOut > 0 {
            log("The state is too large for a client. \(frame.sessionsLeftOut) ended sessions are not in it.")
        }
        client.send(frame.bytes)
    }

    private func state(for client: LinkClient) -> LinkState {
        let running = engine.sessions().map { summary($0) }
        let ended = engine.endedSessions().map { summary($0) }
        return LinkState(
            projects: engine.state.projects,
            sessions: running + ended,
            devices: devices(),
            networks: client.isLocal ? access.networks : [],
            localPortal: client.app == .havenApp ? localPortal() : nil,
            templates: engine.templates,
            awake: awake,
            blockedDevices: client.app == .havenApp && !blockedDevices.isEmpty ? blockedDevices : nil,
            sharing: client.followsSharing ? sharing() : nil
        )
    }

    // It can wait for a slow disk, so only `FileReader` calls it.
    private static func folders(_ request: FolderRequest, home: String) -> LinkMessage {
        let path = GivenFolder.clean(request.path ?? home)
        guard GivenFolder.isFolder(path) else {
            return .failed(LinkFailure(request: request.request, reason: StateError.folderNotFound(path).description))
        }
        guard let names = GivenFolder.names(in: path) else {
            return .failed(LinkFailure(request: request.request, reason: StateError.folderNotReadable(path).description))
        }
        return .folders(LinkFolders(request: request.request, path: path, home: home, folders: names))
    }

    // An ended session has no program anymore. The user can still read its last screen.
    private func givenFile(_ request: ReadFile) throws -> GivenFile {
        let running = engine.session(request.session)
        guard let session = running?.stored ?? engine.endedSessions().first(where: { $0.id == request.session }) else {
            throw StateError.sessionNotFound
        }
        return GivenFile(
            path: request.path,
            program: running?.live?.programProcess,
            folderOfTheSession: session.folder,
            home: engine.state.homeFolderProject.folder
        )
    }

    private func memory() -> [SessionMemory] {
        let table = ProcessTable.current()
        return engine.sessions().compactMap { session in
            engine.memory(of: session.stored.id, in: table).map { SessionMemory(session: session.stored.id, bytes: $0) }
        }
    }

    // The engine calls this after each change. A change of a session can wait. So a title that
    // changes many times in a second does not reach the clients each time.
    private func report(_ change: HavenChange, now: ContinuousClock.Instant) {
        switch change {
        case .havenChanged:
            broadcast(.havenChanged(engine.state.haven))
        case .colorsAndFontChanged:
            // A client of before the themes closes its connection when it gets this message.
            broadcast(.colorsAndFontChanged(ColorsAndFontChange(colorsAndFont: engine.state.colorsAndFont))) { $0.followsColorsAndFont }
        case .projectChanged(let id):
            guard let project = engine.state.projects.first(where: { $0.id == id }) else {
                return
            }
            broadcast(.projectChanged(project))
        case .projectRemoved(let id):
            broadcast(.removed(LinkRemoval(projects: [id])))
        case .projectOrderChanged:
            // A client of before this message closes its connection when it gets it. It shows the new
            // order at its next connection.
            broadcast(.projectOrderChanged(ProjectOrderChange(projects: engine.state.projects.map(\.id)))) { $0.followsProjectOrder }
        case .sessionChanged(let id) where isAnswering:
            limiter.reportNow(id, now: now)
            reportSession(id)
        case .sessionChanged(let id):
            if limiter.mayReport(id, now: now) {
                reportSession(id)
            }
        case .sessionEnded(let session):
            limiter.forget(session.id)
            end(shares.stop(session: session.id), now: now)
            broadcast(.sessionChanged(summary(session)))
        case .sessionsRemoved(let ids):
            for id in ids {
                limiter.forget(id)
                end(shares.stop(session: id), now: now)
            }
            broadcast(.removed(LinkRemoval(sessions: ids)))
        case .deviceChanged(let id):
            reportDevice(id)
        case .deviceRemoved(let id):
            // A removed device loses each connection at once, also a session that it shows.
            for client in clients where client.device == id {
                client.endpoint.close()
                client.keeper?.finish(now: now)
            }
            broadcast(.removed(LinkRemoval(devices: [id])))
        case .templatesChanged:
            // A client of before the templates closes its connection when it gets this message.
            broadcast(.templatesChanged(engine.templates)) { $0.followsTemplates }
        }
    }

    private func summary(_ session: EngineSession) -> SessionSummary {
        var summary = SessionSummary(session)
        summary.filesFolder = files.folderWithFiles(of: session.stored.sessionOfTheFiles)
        return summary
    }

    // A session of the history.
    private func summary(_ ended: StoredSession) -> SessionSummary {
        var summary = SessionSummary(ended, live: nil, canContinue: engine.canContinue(ended), toolName: engine.toolName(of: ended))
        summary.filesFolder = files.folderWithFiles(of: ended.sessionOfTheFiles)
        return summary
    }

    // Nil for a file of a Portal that does not tell the session.
    private func sessionOfTheFiles(_ id: SessionID?) throws -> SessionID? {
        guard let id else {
            return nil
        }
        guard let session = engine.session(id) else {
            throw StateError.sessionNotFound
        }
        return session.stored.sessionOfTheFiles
    }

    private func reportSession(_ id: SessionID) {
        guard let session = engine.session(id) else {
            return
        }
        broadcast(.sessionChanged(summary(session)))
        tellThePeople(about: id, now: .now)
    }

    // Only for the clients of the user. A person gets no other news than that of `tellThePeople` and `end`.
    private func broadcast(_ message: LinkMessage, to takes: (LinkClient) -> Bool = { _ in true }) {
        let frame = LinkFrame.encode(message)
        for client in clients where client.isOfTheUser && client.isWatching && client.endpoint.isOpen && takes(client) {
            client.send(frame)
            closeWhenItDoesNotRead(client)
        }
    }
}

extension SessionSummary {
    init(_ session: EngineSession) {
        self.init(session.stored, live: session.live, activity: session.activity, toolName: session.toolName)
    }

    // What an AI tool reports wins over the terminal signals of the program. A report has more
    // detail: it comes at once and it has the question of the tool. So while a tool reports, the
    // signals of the session do not count.
    init(_ stored: StoredSession, live: SessionInfo?, activity: ToolActivity? = nil, canContinue: Bool = false, toolName: String? = nil) {
        let toolReports = stored.tool != nil || activity != nil
        // An app of before the names of the tools shows the first word of the command. For a tool that
        // Haven started, that word is the login shell of the user.
        let tool = stored.program == .other ? LoginShellCommand.tool(of: stored.command) : nil
        self.init(
            id: stored.id,
            project: stored.project,
            program: stored.program,
            command: tool.map { [$0] } ?? StoredSession.shortened(stored.command),
            folder: stored.folder,
            name: stored.name,
            nameOfTheUser: stored.nameOfTheUser,
            earlierNames: stored.earlierNames,
            programCanChangeTheName: stored.programCanChangeTheName,
            startedAt: stored.startedAt,
            endedAt: stored.endedAt,
            exitCode: stored.exit?.code,
            exitSignal: stored.exit?.signal,
            endedOnRequest: stored.exit?.requested,
            closedAt: stored.closedAt,
            windows: live?.terminalClients,
            // A tool that Haven started as the program of the session is the tool of the session
            // from the start, also before its first report.
            tool: stored.tool ?? stored.toolOfTheProgram,
            activity: toolReports ? activity?.activity : live?.activity,
            activityText: toolReports ? activity?.text : live?.activityText,
            canContinue: canContinue ? true : nil,
            continues: stored.continues,
            group: stored.group,
            toolName: toolName,
            background: stored.background?.id
        )
    }
}
