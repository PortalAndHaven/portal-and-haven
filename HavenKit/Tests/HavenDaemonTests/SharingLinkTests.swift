import Foundation
import HavenTestSupport
import Testing
@testable import HavenClient
@testable import HavenCore
@testable import HavenDaemon
@testable import HavenLink
@testable import HavenNoise
@testable import HavenWire

// A Haven with one session that the user shares and one private session, over a real connection.
private final class SharingTest {
    struct PersonConnection {
        let client: TestClient
        let route: DeviceRoute
        let id: UUID
    }

    let test: DeviceTestHaven
    let app: TestClient
    let shared: SessionID
    let secret: SessionID

    init() throws {
        test = try DeviceTestHaven()
        do {
            app = try TestClient(
                socket: test.haven.paths.daemonSocket,
                hello: LinkHello(client: .havenApp, name: "Haven app", showsPairings: true, knowsSharing: true)
            )
            try app.send(.watch)
            _ = try app.state()
            shared = try test.haven.launchKeeper(name: "Refund flow", in: test.haven.userHome)
            secret = try test.haven.launchKeeper(name: "Private work", in: test.haven.userHome)
            for id in [shared, secret] {
                _ = try #require(try app.session(id) { $0.windows != nil })
            }
        } catch {
            test.cleanUp()
            throw error
        }
    }

    func cleanUp() {
        test.cleanUp()
    }

    func typeALineAboveTheScreen(in session: SessionID) throws {
        try test.haven.type("echo line-ab''ove; seq 1 100; echo present-$((1+1))\r", in: session)
        let window = try KeeperConnection.open(socket: test.haven.paths.socket(for: session), hello: Hello(kind: .terminal, size: test.haven.size))
        _ = try #require(try window.waitForOutput(containing: "present-2"))
    }

    func startPairing(for time: ShareTime = .oneHour, of session: SessionID? = nil, includesEarlierOutput: Bool? = nil) throws -> LinkPairing {
        let request = app.nextRequest()
        let share = NewShare(session: session ?? shared, time: time, includesEarlierOutput: includesEarlierOutput)
        try app.send(.startPairing(StartPairing(request: request, share: share)))
        return try #require(try app.wait { message -> LinkPairing? in
            guard case .pairing(let pairing) = message, pairing.request == request else {
                return nil
            }
            return pairing
        })
    }

    func waitForACandidate(from start: Int) throws -> PairingChange {
        try #require(try app.wait(from: start) { message -> PairingChange? in
            guard case .pairingChanged(let change) = message, change.state == .waitsForConfirmation else {
                return nil
            }
            return change
        })
    }

    func confirm() throws -> LinkDone {
        let request = app.nextRequest()
        try app.send(.confirmPairing(ConfirmPairing(request: request, accepted: true)))
        return try #require(try app.done(request))
    }

    func addAPerson(key: NoisePrivateKey = NoisePrivateKey(), includesEarlierOutput: Bool? = nil) throws -> PersonConnection {
        let invitation = try startPairing(includesEarlierOutput: includesEarlierOutput).invitation
        let start = app.received.count
        let waiting = test.pairing(with: invitation, key: key, name: "Anna's MacBook Air", kind: .mac)
        _ = try waitForACandidate(from: start)
        let id = try #require(try confirm().person)
        return PersonConnection(client: try #require(try waiting.value()), route: DeviceRoute(invitation: invitation, key: key), id: id)
    }

    func window(of session: SessionID, _ route: DeviceRoute) throws -> KeeperConnection {
        try KeeperConnection.open(session: session, through: .device(route), hello: Hello(kind: .terminal, size: test.haven.size))
    }

    func perform(_ client: TestClient, _ message: (Int) -> LinkMessage) throws -> Result<LinkDone, SharingTestFailure> {
        let request = client.nextRequest()
        try client.send(message(request))
        return try #require(try client.wait { message -> Result<LinkDone, SharingTestFailure>? in
            switch message {
            case .done(let done) where done.request == request: .success(done)
            case .failed(let failure) where failure.request == request: .failure(SharingTestFailure(reason: failure.reason))
            default: nil
            }
        })
    }

    func sharing(from start: Int = 0, where match: (Sharing) -> Bool) throws -> Sharing? {
        try app.wait(from: start) { message -> Sharing? in
            guard case .sharingChanged(let sharing) = message, match(sharing) else {
                return nil
            }
            return sharing
        }
    }
}

struct SharingTestFailure: Error, Equatable {
    let reason: String
}

struct SharingLinkTests {
    @Test func aPersonGetsOnlyTheSharedSession() throws {
        let test = try SharingTest()
        defer { test.cleanUp() }

        let person = try test.addAPerson()
        try person.client.send(.watch)
        let state = try #require(try person.client.state())
        let welcome = person.client.connection.welcome

        #expect(welcome.isForAPerson == true)
        #expect(welcome.sharesSessions == nil)
        #expect(welcome.takesFiles == nil)
        #expect(welcome.givesFiles == nil)
        #expect(welcome.makesNotes == nil)
        #expect(welcome.colorsAndFont == nil)
        #expect(welcome.build == nil)
        #expect(state.projects == [.sharedSessions(by: welcome.haven.name)])
        #expect(state.sessions.map(\.id) == [test.shared])
        #expect(state.sessions.map(\.name) == ["Refund flow"])
        #expect(state.sessions.allSatisfy { $0.folder.isEmpty && $0.command.isEmpty && $0.windows == nil && $0.filesFolder == nil })
        #expect(state.devices.isEmpty)
        #expect(state.networks.isEmpty)
        #expect(state.templates == nil)
        #expect(state.awake == nil)
        #expect(state.sharing == nil)
        #expect(test.test.haven.storedState()?.devices == [])
        #expect(test.test.haven.storedState()?.people.map(\.id) == [person.id])
    }

    @Test func aPersonSeesTheSessionAndCannotTypeInIt() throws {
        let test = try SharingTest()
        defer { test.cleanUp() }
        let person = try test.addAPerson()

        let window = try test.window(of: test.shared, person.route)
        try window.send([.input(Array("touch typed-by-a-person\r".utf8)), .typing(Typing(text: "touch typed-by-a-person\r")), .endProgram])
        try test.test.haven.type("echo live-$((40+2))\r", in: test.shared)

        #expect(window.session.name == nil)
        #expect(window.session.workingDirectory.isEmpty)
        #expect(try window.waitForOutput(containing: "live-42") != nil)
        #expect(!FileManager.default.fileExists(atPath: "\(test.test.haven.userHome)/typed-by-a-person"))
        #expect(test.test.haven.hasSocket(test.shared))
    }

    @Test func aPersonWhoSendsTooMuchToASessionLosesTheConnection() throws {
        let test = try SharingTest()
        defer { test.cleanUp() }
        let person = try test.addAPerson()
        let window = try test.window(of: test.shared, person.route)

        #expect(throws: (any Error).self) {
            for _ in 0..<20 {
                try window.send(.input([UInt8](repeating: 0x20, count: 16 * 1024)))
            }
            while true {
                _ = try window.nextMessage(timeout: 5000)
            }
        }
    }

    @Test func aPersonCannotOpenAnotherSession() throws {
        let test = try SharingTest()
        defer { test.cleanUp() }
        let person = try test.addAPerson()

        #expect(throws: ConnectionError.refused("This session isn't shared with you anymore.")) {
            _ = try test.window(of: test.secret, person.route)
        }
    }

    @Test func havenRefusesEachRequestOfAPerson() throws {
        let test = try SharingTest()
        defer { test.cleanUp() }
        let person = try test.addAPerson()
        let other = try test.addAPerson()
        let project = try #require(test.test.haven.storedState()?.projects.first?.id)
        let size = test.test.haven.size
        let requests: [(Int) -> LinkMessage] = [
            { .addProject(AddProject(request: $0, name: "New", folder: "/tmp")) },
            { .removeProject(RemoveProject(request: $0, project: project)) },
            { .startSession(StartSession(request: $0, project: project, program: .terminal, size: size)) },
            { .endSession(EndSession(request: $0, session: test.shared)) },
            { .renameSession(RenameSession(request: $0, session: test.shared, name: "New")) },
            { .memoryRequest(MemoryRequest(request: $0)) },
            { .appearanceRequest(AppearanceRequest(request: $0)) },
            { .folderRequest(FolderRequest(request: $0)) },
            { .settingsRequest(SettingsRequest(request: $0)) },
            { .changeSettings(ChangeSettings(request: $0, settings: HavenSettings())) },
            { .accessRequest(AccessRequest(request: $0)) },
            { .startPairing(StartPairing(request: $0)) },
            { .removeDevice(RemoveDevice(request: $0, device: other.id)) },
            { .changeLocalPortal(ChangeLocalPortal(request: $0, isBlocked: true)) },
            { .readFile(ReadFile(request: $0, session: test.shared, path: "/etc/hosts")) },
            { .storeFile(StoreFile(request: $0, file: UUID(), name: "a", bytes: Data([1]), isLast: true, session: test.shared)) },
            { .shareSession(ShareSession(request: $0, session: test.secret, person: person.id, time: .untilStopped)) },
            { .shareWithSomebodyNew(ShareWithSomebodyNew(request: $0, share: NewShare(session: test.secret, time: .oneHour))) },
            { .stopSharing(StopSharing(request: $0)) },
        ]

        for request in requests {
            #expect(try test.perform(person.client, request) == .failure(SharingTestFailure(reason: "You can only look at a shared session.")))
        }
        #expect(test.test.haven.storedState()?.people.count == 2)
    }

    @Test func aPersonWhoRemovesTheHavenLeavesTheListOfTheUser() throws {
        let test = try SharingTest()
        defer { test.cleanUp() }
        let person = try test.addAPerson()
        let other = try test.addAPerson()

        try person.client.send(.removeDevice(RemoveDevice(request: person.client.nextRequest(), device: person.id)))

        #expect(try test.sharing { $0.people.map(\.id) == [other.id] && $0.shares.map(\.person) == [other.id] } != nil)
        #expect(test.test.haven.storedState()?.people.map(\.id) == [other.id])
        #expect(throws: DeviceRouteError.notAccepted) {
            _ = try TestClient(route: person.route, name: "Anna's MacBook Air", kind: .mac)
        }
    }

    @Test func aMessageOfAPersonThatIsNoRequestEndsTheConnection() throws {
        let test = try SharingTest()
        defer { test.cleanUp() }
        let person = try test.addAPerson()

        try person.client.send(.sessionOpened)

        #expect(throws: (any Error).self) {
            while true {
                _ = try person.client.connection.nextMessage(timeout: 5000)
            }
        }
        #expect(test.test.daemon.isRunning)
    }

    @Test func theEndOfAShareTakesTheSessionAwayAtOnce() throws {
        let test = try SharingTest()
        defer { test.cleanUp() }
        let person = try test.addAPerson()
        try person.client.send(.watch)
        _ = try #require(try person.client.state())
        let window = try test.window(of: test.shared, person.route)
        _ = try #require(try test.sharing { $0.shares.first?.isLooking == true })

        let done = try test.perform(test.app) { .stopSharing(StopSharing(request: $0, session: test.shared)) }
        let removal = try person.client.removal(of: test.shared)

        #expect((try? done.get()) != nil)
        #expect(removal != nil)
        #expect(throws: (any Error).self) {
            while true {
                _ = try window.nextMessage(timeout: 5000)
            }
        }
        #expect(throws: ConnectionError.refused("This session isn't shared with you anymore.")) {
            _ = try test.window(of: test.shared, person.route)
        }
        #expect(try test.sharing { $0.shares.isEmpty && $0.people.count == 1 } != nil)
    }

    @Test func theUserSharesAgainWithAKnownPersonWithoutACode() throws {
        let test = try SharingTest()
        defer { test.cleanUp() }
        let person = try test.addAPerson()
        try person.client.send(.watch)
        _ = try #require(try person.client.state())

        let done = try test.perform(test.app) { .shareSession(ShareSession(request: $0, session: test.secret, person: person.id, time: .untilStopped)) }
        let told = try person.client.session(test.secret)

        #expect((try? done.get()) != nil)
        #expect(told?.name == "Private work")
        #expect(told?.folder == "")
        #expect(try test.window(of: test.secret, person.route).session.id == test.secret)
        #expect(try test.sharing { $0.shares.count == 2 }?.shares.last?.until == nil)
    }

    // Portal of the person asks for the earlier output here. Only the choice of the user counts.
    @Test(arguments: [true, false, nil])
    func aPersonGetsTheEarlierOutputOnlyWhenTheUserIncludesIt(choice: Bool?) throws {
        let test = try SharingTest()
        defer { test.cleanUp() }
        let person = try test.addAPerson()
        try test.typeALineAboveTheScreen(in: test.secret)

        _ = try test.perform(test.app) {
            .shareSession(ShareSession(request: $0, session: test.secret, person: person.id, time: .oneHour, includesEarlierOutput: choice))
        }
        let window = try KeeperConnection.open(session: test.secret, through: .device(person.route), hello: Hello(kind: .viewer, includesEarlierOutput: true))
        let output = try window.waitForOutput(containing: "present-2")

        #expect(output != nil)
        #expect(output?.contains("line-above") == (choice == true))
    }

    @Test func aSecondShareTakesTheEarlierOutputAway() throws {
        let test = try SharingTest()
        defer { test.cleanUp() }
        let person = try test.addAPerson()
        try test.typeALineAboveTheScreen(in: test.secret)

        for choice in [true, false] {
            _ = try test.perform(test.app) {
                .shareSession(ShareSession(request: $0, session: test.secret, person: person.id, time: .oneHour, includesEarlierOutput: choice))
            }
            let output = try test.window(of: test.secret, person.route).waitForOutput(containing: "present-2")

            #expect(output?.contains("line-above") == choice)
        }
    }

    @Test func somebodyNewGetsTheEarlierOutputWhenTheUserIncludesIt() throws {
        let test = try SharingTest()
        defer { test.cleanUp() }
        try test.typeALineAboveTheScreen(in: test.shared)

        let person = try test.addAPerson(includesEarlierOutput: true)
        let output = try test.window(of: test.shared, person.route).waitForOutput(containing: "present-2")

        #expect(output?.contains("line-above") == true)
    }

    @Test func aPersonHearsNothingOfAChangeThatTheyCannotSee() throws {
        let test = try SharingTest()
        defer { test.cleanUp() }
        let person = try test.addAPerson()
        try person.client.send(.watch)
        _ = try #require(try person.client.state())

        let project = try test.app.addProject("Private project", folder: test.test.haven.folder("private"))
        for (session, name) in [(test.secret, "More private work"), (test.shared, "New name")] {
            _ = try test.perform(test.app) { .renameSession(RenameSession(request: $0, session: session, name: name)) }
        }
        _ = try #require(try person.client.session(test.shared) { $0.name == "New name" })

        #expect(project != nil)
        #expect(person.client.received.count { if case .state = $0 { false } else { true } } == 1)
    }

    @Test func aRemovedPersonIsGoneAtOnceAndCannotConnectAgain() throws {
        let test = try SharingTest()
        defer { test.cleanUp() }
        let person = try test.addAPerson()
        let window = try test.window(of: test.shared, person.route)

        let done = try test.perform(test.app) { .removeDevice(RemoveDevice(request: $0, device: person.id)) }

        #expect((try? done.get()) != nil)
        #expect(throws: (any Error).self) {
            while true {
                _ = try window.nextMessage(timeout: 5000)
            }
        }
        #expect(throws: DeviceRouteError.notAccepted) {
            _ = try TestClient(route: person.route, name: "Anna's MacBook Air", kind: .mac)
        }
        #expect(try test.sharing { $0 == Sharing() } != nil)
        #expect(test.test.haven.storedState()?.people == [])
    }

    @Test func onlyTheUserAtTheMacShares() throws {
        let test = try SharingTest()
        defer { test.cleanUp() }
        let person = try test.addAPerson()
        let device = try test.test.pair().client
        let tool = try test.test.haven.client("haven", app: .tool)
        let portal = try test.test.haven.client("Portal")
        let share = NewShare(session: test.secret, time: .untilStopped)

        for client in [device, tool] {
            #expect(try test.perform(client) { .shareSession(ShareSession(request: $0, session: test.secret, person: person.id, time: .oneHour)) }
                == .failure(SharingTestFailure(reason: SharingError.onlyAtTheMac.description)))
            #expect(try test.perform(client) { .shareWithSomebodyNew(ShareWithSomebodyNew(request: $0, share: share)) }
                == .failure(SharingTestFailure(reason: SharingError.onlyAtTheMac.description)))
        }
        for client in [tool, portal] {
            #expect(try test.perform(client) { .startPairing(StartPairing(request: $0, share: share)) }
                == .failure(SharingTestFailure(reason: SharingError.onlyTheAppShowsACode.description)))
        }
        let byThePortal = try test.perform(portal) { .shareSession(ShareSession(request: $0, session: test.secret, person: person.id, time: .oneHour)) }
        #expect((try? byThePortal.get()) != nil)
    }

    @Test func aDeviceOfTheUserStopsAShare() throws {
        let test = try SharingTest()
        defer { test.cleanUp() }
        _ = try test.addAPerson()
        let device = try test.test.pair().client

        let done = try test.perform(device) { .stopSharing(StopSharing(request: $0)) }

        #expect((try? done.get()) != nil)
        #expect(try test.sharing { $0.shares.isEmpty && !$0.people.isEmpty } != nil)
    }

    // The user gives the code to somebody. The haven tool must not turn it into a code for a device.
    @Test func nothingChangesTheCodeOfAShareIntoACodeForADevice() throws {
        let test = try SharingTest()
        defer { test.cleanUp() }
        let tool = try test.test.haven.client("haven", app: .tool)
        let pairing = try test.startPairing()

        let refused = try test.perform(tool) { .startPairing(StartPairing(request: $0)) }
        let start = test.app.received.count
        let waiting = test.test.pairing(with: pairing.invitation, name: "Anna's iPhone")
        _ = try test.waitForACandidate(from: start)
        let done = try test.confirm()
        let person = try #require(try waiting.value())

        #expect(refused == .failure(SharingTestFailure(reason: SharingError.aCodeForAPersonShows.description)))
        #expect(pairing.invitation.isForAPerson == true)
        #expect(pairing.share == NewShare(session: test.shared, time: .oneHour))
        #expect(done.device == nil)
        #expect(person.connection.welcome.isForAPerson == true)
        #expect(test.test.haven.storedState()?.devices == [])
    }

    @Test func aCodeForADeviceAfterACodeForAPersonGivesADevice() throws {
        let test = try SharingTest()
        defer { test.cleanUp() }
        _ = try test.startPairing()
        let request = test.app.nextRequest()
        try test.app.send(.cancelPairing(CancelPairing(request: request)))
        _ = try #require(try test.app.done(request))

        let device = try test.test.pair()

        #expect(device.client.connection.welcome.isForAPerson == nil)
        #expect(test.test.haven.storedState()?.people == [])
        #expect(test.test.haven.storedState()?.devices.map(\.id) == [device.id])
    }

    @Test func portalAsksTheHavenAppForACodeForSomebodyNew() throws {
        let test = try SharingTest()
        defer { test.cleanUp() }
        let portal = try test.test.haven.client("Portal")
        let share = NewShare(session: test.shared, time: .fourHours)

        let done = try test.perform(portal) { .shareWithSomebodyNew(ShareWithSomebodyNew(request: $0, share: share)) }
        let shown = try test.app.wait { message -> LinkPairing? in
            guard case .pairingStarted(let pairing) = message else {
                return nil
            }
            return pairing
        }

        #expect((try? done.get()) != nil)
        #expect(shown?.share == share)
        #expect(shown?.invitation.isForAPerson == true)
    }

    @Test func anOlderPortalOfAPersonGetsTheReason() throws {
        let test = try SharingTest()
        defer { test.cleanUp() }
        let person = try test.addAPerson()

        #expect(throws: ConnectionError.refused("To look at a shared session, update Portal to version 0.7.0 or later.")) {
            _ = try TestClient(route: person.route, name: "Anna's MacBook Air", kind: .mac, knowsSharing: false)
        }
    }

    @Test func aNewStartOfHavenEndsEachShareAndKeepsThePerson() throws {
        let test = try SharingTest()
        defer { test.cleanUp() }
        let person = try test.addAPerson()
        test.test.haven.stop(test.test.daemon)

        let daemon = try test.test.haven.startDaemon(forDevices: true)
        defer { test.test.haven.stop(daemon) }
        let app = try TestClient(socket: test.test.haven.paths.daemonSocket, hello: LinkHello(client: .havenApp, name: "Haven app", knowsSharing: true))
        try app.send(.watch)
        let state = try #require(try app.state())

        #expect(state.sharing?.people.map(\.id) == [person.id])
        #expect(state.sharing?.shares == [])
        #expect(state.sessions.map(\.id).contains(test.shared))
    }

    // The state file has the name of a key, and the keys of Haven have what the key can do.
    @Test func aPersonDoesNotBecomeADeviceInTheStateFile() throws {
        let test = try SharingTest()
        defer { test.cleanUp() }
        _ = try test.addAPerson()
        test.test.haven.stop(test.test.daemon)
        var state = try #require(test.test.haven.storedState())
        state.devices = state.people
        state.people = []
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(state).write(to: test.test.haven.paths.support.appending(path: "state.json"))

        let daemon = try test.test.haven.startDaemon(forDevices: true)
        defer { test.test.haven.stop(daemon) }
        let app = try test.test.haven.client("Haven app", app: .havenApp)
        try app.send(.watch)

        #expect(try app.state()?.devices == [])
        #expect(test.test.haven.storedState()?.devices == [])
    }

    @Test func theLastChoiceOfTheUserCountsForAKey() throws {
        let test = try SharingTest()
        defer { test.cleanUp() }
        let key = NoisePrivateKey()
        let person = try test.addAPerson(key: key)

        // A person becomes a device only after the user removes the person.
        let refused = test.test.pairing(with: try test.test.startPairing().invitation, key: key, name: "My own Mac", kind: .mac)
        #expect(throws: ConnectionError.refused("This Portal can only look at shared sessions. To add it as a device, first remove it in Haven's settings, under Devices.")) {
            _ = try refused.value()
        }
        _ = try test.perform(test.app) { .removeDevice(RemoveDevice(request: $0, device: person.id)) }
        let invitation = try test.test.startPairing().invitation
        let start = test.test.app.received.count
        let waiting = test.test.pairing(with: invitation, key: key, name: "My own Mac", kind: .mac)
        _ = try #require(try test.test.pairingChange(.waitsForConfirmation, from: start))
        _ = try #require(try test.test.confirm(true))
        let device = try #require(try waiting.value())
        let asADevice = test.test.haven.storedState()
        _ = try test.addAPerson(key: key)

        #expect(device.connection.welcome.isForAPerson == nil)
        #expect(asADevice?.people == [])
        #expect(asADevice?.devices.count == 1)
        #expect(test.test.haven.storedState()?.devices == [])
        #expect(test.test.haven.storedState()?.people.map(\.publicKey) == [key.publicKey])
        #expect(test.test.haven.storedState()?.people.map(\.id) != [person.id])
        #expect(throws: (any Error).self) {
            while true {
                _ = try device.connection.nextMessage(timeout: 5000)
            }
        }
    }

    @Test func theEndOfTheSessionEndsTheShareAndThePersonHearsIt() throws {
        let test = try SharingTest()
        defer { test.cleanUp() }
        let person = try test.addAPerson()
        let window = try test.window(of: test.shared, person.route)

        _ = try test.perform(test.app) { .endSession(EndSession(request: $0, session: test.shared)) }
        var exit: ProgramExit?
        while exit == nil {
            if case .programExit(let value) = try window.nextMessage(timeout: 10_000) {
                exit = value
            }
        }

        #expect(exit == ProgramExit(code: 0, signal: nil))
        #expect(try test.sharing { $0.shares.isEmpty && $0.people.count == 1 } != nil)
    }

    @Test func aPersonHasRoomForSomeConnectionsOnly() throws {
        let test = try SharingTest()
        defer { test.cleanUp() }
        let person = try test.addAPerson()
        let windows = try (0..<4).map { _ in try test.window(of: test.shared, person.route) }

        #expect(throws: ConnectionError.refused("This session is already open in 4 of your windows. Close one first.")) {
            _ = try test.window(of: test.shared, person.route)
        }
        #expect(windows.count == 4)
        #expect(try test.test.pair().client.haven == test.test.app.haven)
    }

    @Test func aPersonWhoSendsTooManyMessagesLosesTheConnection() throws {
        let test = try SharingTest()
        defer { test.cleanUp() }
        let person = try test.addAPerson()

        #expect(throws: (any Error).self) {
            for _ in 0..<200 {
                try person.client.send(.watch)
            }
            while true {
                _ = try person.client.connection.nextMessage(timeout: 5000)
            }
        }
        #expect(try TestClient(route: person.route, name: "Anna's MacBook Air", kind: .mac).haven == test.app.haven)
    }

    @Test func aLargeMessageOfAPersonEndsTheConnectionAndOneOfTheUserDoesNot() throws {
        let test = try SharingTest()
        defer { test.cleanUp() }
        let person = try test.addAPerson()
        let many = (0..<4000).map { _ in UUID() }

        let request = test.app.nextRequest()
        try test.app.send(.orderProjects(OrderProjects(request: request, projects: many)))
        let answerForTheUser = try test.app.done(request)

        #expect(answerForTheUser != nil)
        #expect(throws: (any Error).self) {
            try person.client.send(.orderProjects(OrderProjects(request: 7, projects: many)))
            while true {
                let message = try person.client.connection.nextMessage(timeout: 5000)
                if case .failed = message {
                    Issue.record("Haven read the message and answered it")
                    return
                }
            }
        }
    }

    // A connection that waits before its `hello` must not end in a pairing that gives more.
    @Test func aConnectionOfAShareIsNothingForTheNextCode() throws {
        let test = try SharingTest()
        defer { test.cleanUp() }
        let invitation = try test.startPairing().invitation
        let waiting = try SecurePipe.open(DeviceRoute(invitation: invitation, key: NoisePrivateKey()), code: try #require(invitation.codeBytes))
        defer { Descriptor.close(waiting) }
        usleep(200_000)
        let request = test.app.nextRequest()
        try test.app.send(.cancelPairing(CancelPairing(request: request)))
        _ = try #require(try test.app.done(request))

        _ = try test.test.startPairing()
        let start = test.test.app.received.count
        try? Descriptor.writeAll(waiting, LinkFrame.encode(.hello(LinkHello(client: .portal, name: "iPhone", device: .iPhone, showsCheckNumber: true, knowsSharing: true))))
        let candidate = try test.test.app.wait(seconds: 1, from: start) { message -> PairingChange? in
            guard case .pairingChanged(let change) = message else {
                return nil
            }
            return change
        }
        let device = try test.test.pair()

        #expect(candidate == nil)
        #expect(test.test.haven.storedState()?.devices.map(\.id) == [device.id])
        #expect(test.test.haven.storedState()?.people == [])
    }

    @Test func aPersonWithoutTheNumberIsRefused() throws {
        let test = try SharingTest()
        defer { test.cleanUp() }
        let invitation = try test.startPairing().invitation
        let start = test.app.received.count
        let descriptor = try SecurePipe.open(DeviceRoute(invitation: invitation, key: NoisePrivateKey()), code: try #require(invitation.codeBytes))
        defer { Descriptor.close(descriptor) }
        var decoder = LinkDecoder()

        try Descriptor.writeAll(descriptor, LinkFrame.encode(.hello(LinkHello(client: .portal, name: "Anna's MacBook Air", device: .mac, knowsSharing: true))))
        let answer = try SocketReading.nextMessage(from: descriptor, &decoder, timeout: 5000)
        let candidate = try test.app.wait(seconds: 0.5, from: start) { message -> PairingChange? in
            guard case .pairingChanged(let change) = message else {
                return nil
            }
            return change
        }

        #expect(answer == .refused(LinkRefusal(reason: "To look at a shared session, update Portal to version 0.7.0 or later.")))
        #expect(candidate == nil)
    }

    // The user can still read a code to a different person while the window shows. So the haven tool must
    // wait until it closes, also after the code stopped.
    @Test func theToolGetsNoCodeWhileTheWindowOfAShareIsOpen() throws {
        let test = try SharingTest()
        defer { test.cleanUp() }
        let tool = try test.test.haven.client("haven", app: .tool)
        let pairing = try test.startPairing()
        let start = test.app.received.count
        let address = try #require(pairing.invitation.addresses.first?.address)
        for _ in 0..<Pairing.mostWrongTries {
            #expect(throws: CodePairingRouteError.wrongCode) {
                _ = try CodePairingRoute.invitation(address: address, port: pairing.invitation.port, code: pairing.macCode == "000000" ? "000001" : "000000")
            }
        }
        let stopped = try test.app.wait(from: start) { message -> PairingChange? in
            guard case .pairingChanged(let change) = message, change.state == .stopped else {
                return nil
            }
            return change
        }

        let afterTheStop = try test.perform(tool) { .startPairing(StartPairing(request: $0)) }
        _ = try test.perform(test.app) { .cancelPairing(CancelPairing(request: $0, windowStaysOpen: true)) }
        let whileItIsOpen = try test.perform(tool) { .startPairing(StartPairing(request: $0)) }
        _ = try test.perform(test.app) { .cancelPairing(CancelPairing(request: $0)) }
        let request = tool.nextRequest()
        try tool.send(.startPairing(StartPairing(request: request)))
        let afterItClosed = try tool.wait { message -> LinkPairing? in
            guard case .pairing(let pairing) = message, pairing.request == request else {
                return nil
            }
            return pairing
        }

        #expect(stopped != nil)
        #expect(afterTheStop == .failure(SharingTestFailure(reason: SharingError.aCodeForAPersonShows.description)))
        #expect(whileItIsOpen == .failure(SharingTestFailure(reason: SharingError.aCodeForAPersonShows.description)))
        #expect(afterItClosed?.share == nil)
        #expect(afterItClosed?.invitation.isForAPerson != true)
    }

    // The tool prints the code in a session, and somebody can look at that session.
    @Test func theToolGetsNoCodeWhileASessionIsShared() throws {
        let test = try SharingTest()
        defer { test.cleanUp() }
        let tool = try test.test.haven.client("haven", app: .tool)
        _ = try test.addAPerson()

        #expect(try test.perform(tool) { .startPairing(StartPairing(request: $0)) } == .failure(SharingTestFailure(reason: SharingError.aSessionIsShared.description)))
        #expect(try test.test.pair().client.haven == test.test.app.haven)
    }

    @Test func theUserGivesThePersonAName() throws {
        let test = try SharingTest()
        defer { test.cleanUp() }
        let invitation = try test.startPairing().invitation
        let start = test.app.received.count
        let waiting = test.test.pairing(with: invitation, name: "iPhone")
        let candidate = try test.waitForACandidate(from: start)

        _ = try test.perform(test.app) { .confirmPairing(ConfirmPairing(request: $0, accepted: true, candidate: candidate.candidate, name: "Anna\u{202E}\n")) }
        _ = try #require(try waiting.value())

        #expect(test.test.haven.storedState()?.people.map(\.name) == ["Anna"])
        #expect(try test.sharing { $0.people.map(\.name) == ["Anna"] } != nil)
    }

    @Test func twoPeopleNeverHaveTheSameName() throws {
        let test = try SharingTest()
        defer { test.cleanUp() }

        let first = try test.addAPerson()
        let second = try test.addAPerson()

        #expect(first.id != second.id)
        #expect(test.test.haven.storedState()?.people.map(\.name) == ["Anna's MacBook Air", "Anna's MacBook Air 2"])
    }

    @Test func aPersonLosesTheSessionOfARemovedProjectAtOnce() throws {
        let test = try SharingTest()
        defer { test.cleanUp() }
        let project = try #require(try test.app.addProject("Shop", folder: try test.test.haven.folder("user/shop")))
        let session = try #require(try test.app.startSession(in: project, size: test.test.haven.size, text: "trap '' HUP; while :; do echo still here; sleep 0.1; done"))
        let person = try test.addAPerson()
        _ = try test.perform(test.app) { .shareSession(ShareSession(request: $0, session: session, person: person.id, time: .untilStopped)) }
        let window = try test.window(of: session, person.route)
        _ = try window.nextMessage(timeout: 5000)

        _ = try test.perform(test.app) { .removeProject(RemoveProject(request: $0, project: project)) }
        let removed = ContinuousClock.now
        #expect(throws: (any Error).self) {
            while true {
                _ = try window.nextMessage(timeout: 5000)
            }
        }

        #expect(ContinuousClock.now - removed < .seconds(1))
    }

    @Test func aPersonGetsNoTitleOfTheProgramAsTheName() {
        let session = SessionSummary(
            id: SessionID.random(), project: UUID(), program: .claudeCode, command: [], folder: "", name: "API_KEY=private claude", earlierNames: [],
            programCanChangeTheName: true, startedAt: .now, endedAt: nil, exitCode: nil, windows: 1
        )
        var named = session
        named.nameOfTheUser = "Refund flow"

        #expect(session.forAPerson.name == nil)
        #expect(named.forAPerson.name == "Refund flow")
        #expect(named.forAPerson.forAPerson == named.forAPerson)
    }
}
