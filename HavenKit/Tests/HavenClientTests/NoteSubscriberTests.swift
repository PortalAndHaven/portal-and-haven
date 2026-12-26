import Foundation
import Testing
@testable import HavenClient
@testable import HavenCore
@testable import HavenLink

private final class ListOfSubscriptions: NoteSubscriptionStore, @unchecked Sendable {
    private let lock = NSLock()
    private var kinds: Set<SessionNote.Kind>
    private var failure: (any Error)?
    private var changeCalls = 0
    private var warningCalls = 0
    private var warningsFail = false
    private var holdsTheNextRead = false
    private var heldRead: CheckedContinuation<Void, Never>?

    init(_ kinds: Set<SessionNote.Kind> = []) {
        self.kinds = kinds
    }

    var subscribed: Set<SessionNote.Kind> {
        lock.withLock { kinds }
    }

    var changes: Int {
        lock.withLock { changeCalls }
    }

    var aReadWaits: Bool {
        lock.withLock { heldRead != nil }
    }

    func fail(with error: (any Error)?) {
        lock.withLock { failure = error }
    }

    // How many times the subscriber asked for the sleep warnings.
    var sleepWarnings: Int {
        lock.withLock { warningCalls }
    }

    func failTheSleepWarnings(_ fails: Bool) {
        lock.withLock { warningsFail = fails }
    }

    func subscribeToSleepWarnings() async throws {
        try lock.withLock {
            warningCalls += 1
            if warningsFail {
                throw NoteStoreError.noAccount
            }
        }
    }

    func holdTheNextRead() {
        lock.withLock { holdsTheNextRead = true }
    }

    func letTheReadAnswer() {
        lock.withLock {
            heldRead?.resume()
            heldRead = nil
        }
    }

    func subscribedKinds() async throws -> Set<SessionNote.Kind> {
        let (read, isHeld) = try lock.withLock {
            if let failure {
                throw failure
            }
            defer { holdsTheNextRead = false }
            return (kinds, holdsTheNextRead)
        }
        if isHeld {
            await withCheckedContinuation { waiting in
                lock.withLock { heldRead = waiting }
            }
        }
        return read
    }

    func subscribe(to kind: SessionNote.Kind) async throws {
        try lock.withLock {
            if let failure {
                throw failure
            }
            changeCalls += 1
            kinds.insert(kind)
        }
    }

    func unsubscribe(from kind: SessionNote.Kind) async throws {
        try lock.withLock {
            if let failure {
                throw failure
            }
            changeCalls += 1
            kinds.remove(kind)
        }
    }
}

private final class ListMemory: NoteWishMemory, @unchecked Sendable {
    private let lock = NSLock()
    private var record: NoteWishRecord

    init(_ record: NoteWishRecord = NoteWishRecord()) {
        self.record = record
    }

    func load() -> NoteWishRecord {
        lock.withLock { record }
    }

    func save(_ record: NoteWishRecord) {
        lock.withLock { self.record = record }
    }
}

struct NoteSubscriberTests {
    private let start = ContinuousClock.now

    private func wait(seconds: Double = 5, until isTrue: () -> Bool) async {
        let end = ContinuousClock.now + .seconds(seconds)
        while !isTrue(), ContinuousClock.now < end {
            try? await Task.sleep(for: .milliseconds(5))
        }
    }

    @Test func theFirstLookOfANewUserMakesTheStandardSubscription() async throws {
        let store = ListOfSubscriptions()
        let memory = ListMemory()
        let subscriber = NoteSubscriber(store: store, memory: memory)

        let wishes = try await subscriber.look()

        #expect(wishes == NoteWishes(needsInput: true, done: false))
        #expect(store.subscribed == [.needsInput])
        #expect(memory.load() == NoteWishRecord(wishes: wishes, isSetUp: true))
    }

    @Test func eachDeviceGetsTheSleepWarningsAlsoWithBothSwitchesOff() async throws {
        let store = ListOfSubscriptions()
        let subscriber = NoteSubscriber(store: store, memory: ListMemory(NoteWishRecord(wishes: NoteWishes(needsInput: false, done: false), isSetUp: true)))
        store.failTheSleepWarnings(true)

        let wishes = try await subscriber.look()
        store.failTheSleepWarnings(false)
        try await subscriber.look()
        try await subscriber.look()

        #expect(wishes == NoteWishes(needsInput: false, done: false))
        #expect(store.sleepWarnings == 2)
        #expect(store.subscribed.isEmpty)
    }

    @Test func theFirstLookOfASecondDeviceTakesOverTheSubscriptionsOfTheAccount() async throws {
        let store = ListOfSubscriptions([.done])
        let subscriber = NoteSubscriber(store: store, memory: ListMemory())

        let wishes = try await subscriber.look()

        #expect(wishes == NoteWishes(needsInput: false, done: true))
        #expect(store.subscribed == [.done])
        #expect(store.changes == 0)
    }

    @Test func aLaterLookMakesNoSubscriptionForAUserWhoTurnedBothOff() async throws {
        let store = ListOfSubscriptions()
        let memory = ListMemory(NoteWishRecord(wishes: .standard, isSetUp: true))
        let subscriber = NoteSubscriber(store: store, memory: memory)

        let wishes = try await subscriber.look()

        #expect(wishes == NoteWishes(needsInput: false, done: false))
        #expect(store.subscribed.isEmpty)
        #expect(store.changes == 0)
    }

    @Test func aLookShowsTheChangeOfADifferentDevice() async throws {
        let store = ListOfSubscriptions([.needsInput])
        let subscriber = NoteSubscriber(store: store, memory: ListMemory())
        try await subscriber.look()
        try await store.subscribe(to: .done)

        let wishes = try await subscriber.look()

        #expect(wishes == NoteWishes(needsInput: true, done: true))
    }

    @Test func aSwitchThatGoesOnMakesItsSubscription() async throws {
        let store = ListOfSubscriptions([.needsInput])
        let memory = ListMemory()
        let subscriber = NoteSubscriber(store: store, memory: memory)
        try await subscriber.look()

        let wishes = try await subscriber.set(.done, to: true)

        #expect(wishes == NoteWishes(needsInput: true, done: true))
        #expect(store.subscribed == [.needsInput, .done])
        #expect(memory.load().wishes == wishes)
    }

    @Test func aSwitchThatGoesOffRemovesItsSubscription() async throws {
        let store = ListOfSubscriptions([.needsInput])
        let subscriber = NoteSubscriber(store: store, memory: ListMemory())
        try await subscriber.look()

        let wishes = try await subscriber.set(.needsInput, to: false)

        #expect(wishes == NoteWishes(needsInput: false, done: false))
        #expect(store.subscribed.isEmpty)
    }

    @Test func aLookThatFailsKeepsTheWishesOfTheLastLook() async throws {
        let store = ListOfSubscriptions([.needsInput, .done])
        let memory = ListMemory()
        let subscriber = NoteSubscriber(store: store, memory: memory)
        let before = try await subscriber.look()
        store.fail(with: NoteStoreError.noAccount)

        await #expect(throws: NoteStoreError.noAccount) {
            try await subscriber.look()
        }

        #expect(await subscriber.knownWishes == before)
        #expect(memory.load().wishes == before)
    }

    @Test func aSwitchThatICloudDidNotChangeStaysAsItWas() async throws {
        let store = ListOfSubscriptions([.needsInput])
        let subscriber = NoteSubscriber(store: store, memory: ListMemory())
        let before = try await subscriber.look()
        store.fail(with: NoteStoreError.noAccount)

        await #expect(throws: NoteStoreError.noAccount) {
            try await subscriber.set(.done, to: true)
        }

        #expect(await subscriber.knownWishes == before)
    }

    @Test func aFirstLookThatFailsIsStillTheFirstLookTheNextTime() async throws {
        let store = ListOfSubscriptions()
        let memory = ListMemory()
        let subscriber = NoteSubscriber(store: store, memory: memory)
        store.fail(with: NoteStoreError.noAccount)
        _ = try? await subscriber.look()
        store.fail(with: nil)

        let wishes = try await subscriber.look()

        #expect(wishes == .standard)
        #expect(store.subscribed == [.needsInput])
    }

    @Test func aChangeBeforeTheFirstLookOfANewUserKeepsTheStandardSubscription() async throws {
        let store = ListOfSubscriptions()
        let memory = ListMemory()
        let subscriber = NoteSubscriber(store: store, memory: memory)

        let wishes = try await subscriber.set(.done, to: true)

        #expect(wishes == NoteWishes(needsInput: true, done: true))
        #expect(store.subscribed == [.needsInput, .done])
        #expect(memory.load() == NoteWishRecord(wishes: wishes, isSetUp: true))
    }

    @Test func aChangeBeforeTheFirstLookKeepsTheOtherSubscriptionOfTheAccount() async throws {
        let store = ListOfSubscriptions([.done])
        let subscriber = NoteSubscriber(store: store, memory: ListMemory())

        let wishes = try await subscriber.set(.needsInput, to: true)

        #expect(wishes == NoteWishes(needsInput: true, done: true))
        #expect(store.subscribed == [.needsInput, .done])
    }

    @Test func aChangeBeforeAFirstLookThatFailsLeavesTheDeviceAsNew() async throws {
        let store = ListOfSubscriptions()
        let memory = ListMemory()
        let subscriber = NoteSubscriber(store: store, memory: memory)
        store.fail(with: NoteStoreError.noAccount)

        await #expect(throws: NoteStoreError.noAccount) {
            try await subscriber.set(.done, to: true)
        }
        let afterTheFailure = memory.load()
        store.fail(with: nil)
        let wishes = try await subscriber.look()

        #expect(afterTheFailure == NoteWishRecord())
        #expect(wishes == .standard)
        #expect(store.subscribed == [.needsInput])
    }

    @Test func aLookThatStartedBeforeAChangeDoesNotTakeTheChangeBack() async throws {
        let store = ListOfSubscriptions([.needsInput])
        let memory = ListMemory()
        let subscriber = NoteSubscriber(store: store, memory: memory)
        try await subscriber.look()
        store.holdTheNextRead()

        let look = Task { try await subscriber.look() }
        await wait { store.aReadWaits }
        let change = Task { try await subscriber.set(.done, to: true) }
        await wait(seconds: 0.3) { store.changes == 1 }
        store.letTheReadAnswer()
        _ = try await look.value
        _ = try await change.value

        let both = NoteWishes(needsInput: true, done: true)
        #expect(await subscriber.knownWishes == both)
        #expect(memory.load().wishes == both)
        #expect(store.subscribed == [.needsInput, .done])
    }

    @Test func aLookDirectlyAfterALookThatWorkedDoesNotAskICloud() async throws {
        let store = ListOfSubscriptions([.needsInput])
        let subscriber = NoteSubscriber(store: store, memory: ListMemory())
        let first = try await subscriber.lookIfDue(now: start)
        try await store.subscribe(to: .done)

        let tooEarly = try await subscriber.lookIfDue(now: start + .seconds(29))
        let later = try await subscriber.lookIfDue(now: start + .seconds(30))

        #expect(first == NoteWishes(needsInput: true, done: false))
        #expect(tooEarly == nil)
        #expect(later == NoteWishes(needsInput: true, done: true))
    }

    @Test func aLookThatFailedDoesNotStopTheNextLook() async throws {
        let store = ListOfSubscriptions()
        let subscriber = NoteSubscriber(store: store, memory: ListMemory())
        store.fail(with: NoteStoreError.noAccount)
        _ = try? await subscriber.lookIfDue(now: start)
        store.fail(with: nil)

        let wishes = try await subscriber.lookIfDue(now: start + .seconds(1))

        #expect(wishes == .standard)
        #expect(store.subscribed == [.needsInput])
    }

    @Test func theWishesOfANewStartAreTheOnesOfTheLastLook() async throws {
        let memory = ListMemory()
        let first = NoteSubscriber(store: ListOfSubscriptions([.done]), memory: memory)
        try await first.look()

        let second = NoteSubscriber(store: ListOfSubscriptions(), memory: memory)

        #expect(await second.knownWishes == NoteWishes(needsInput: false, done: true))
    }

    @Test func theWishesNameTheirKinds() {
        #expect(NoteWishes(needsInput: true, done: false).kinds == [.needsInput])
        #expect(NoteWishes(kinds: [.needsInput, .done]) == NoteWishes(needsInput: true, done: true))
        #expect(NoteWishes.standard == NoteWishes(needsInput: true, done: false))
    }

    @Test func eachKindHasItsOwnSubscriptionName() {
        #expect(SessionNote.Kind.needsInput.subscriptionID == "session-notes-needs_input")
        #expect(SessionNote.Kind.done.subscriptionID == "session-notes-done")
    }
}

struct NoteTextTests {
    private func note(_ kind: SessionNote.Kind, name: String? = "TT-412 payment retry", program: String? = "Claude Code", project: String = "Acme Booking API") -> SessionNote {
        SessionNote(
            haven: HavenInfo(id: UUID(), name: "Mac Mini"),
            session: SessionID("abcdefgh")!,
            sessionName: name,
            program: program,
            project: project,
            kind: kind,
            time: Date(timeIntervalSince1970: 1_800_000_000)
        )
    }

    @Test func aSessionThatNeedsInputHasTheTextOfTheDesign() {
        let note = note(.needsInput)

        #expect(note.title == "TT-412 payment retry needs you")
        #expect(note.detail(namesTheHaven: false) == "Acme Booking API · Input required")
    }

    @Test func aSessionThatIsDoneSaysSo() {
        let note = note(.done)

        #expect(note.title == "TT-412 payment retry is done")
        #expect(note.detail(namesTheHaven: false) == "Acme Booking API · Done")
    }

    @Test func theSecondLineStartsWithTheNameOfTheHavenWhenTheUserWantsIt() {
        #expect(note(.needsInput).detail(namesTheHaven: true) == "Mac Mini · Acme Booking API · Input required")
        #expect(note(.done).detail(namesTheHaven: true) == "Mac Mini · Acme Booking API · Done")
        #expect(note(.needsInput).title == "TT-412 payment retry needs you")
    }

    @Test func aUserWhoNeverChoseGetsNoNameOfTheHaven() throws {
        let suite = "note-device-settings-\(UUID().uuidString)"
        let settings = try #require(UserDefaults(suiteName: suite))
        defer { settings.removePersistentDomain(forName: suite) }

        #expect(!NoteDeviceSettings.namesTheHaven(in: settings))
    }

    @Test func theChoiceForTheNameOfTheHavenStaysInTheSettingsOfTheDevice() throws {
        let suite = "note-device-settings-\(UUID().uuidString)"
        let settings = try #require(UserDefaults(suiteName: suite))
        defer { settings.removePersistentDomain(forName: suite) }

        NoteDeviceSettings.setNamesTheHaven(true, in: settings)
        let afterOn = NoteDeviceSettings.namesTheHaven(in: settings)
        NoteDeviceSettings.setNamesTheHaven(false, in: settings)
        let afterOff = NoteDeviceSettings.namesTheHaven(in: settings)

        #expect(afterOn)
        #expect(!afterOff)
    }

    @Test func aBuildWithNoSharedSettingsShowsNoNameOfTheHaven() {
        NoteDeviceSettings.setNamesTheHaven(true, in: nil)

        #expect(!NoteDeviceSettings.namesTheHaven(in: nil))
    }

    @Test func aSessionWithNoNameShowsItsProgram() {
        let note = note(.needsInput, name: nil)

        #expect(note.shownName == "Claude Code")
        #expect(note.title == "Claude Code needs you")
    }

    @Test func aNoteOfAnOlderHavenWithNoNameAndNoProgramStillHasATitle() {
        let note = note(.done, name: nil, program: nil)

        #expect(note.title == "A session is done")
    }

    @Test func aNoteWithNoProjectShowsOnlyTheState() {
        #expect(note(.needsInput, project: "").detail(namesTheHaven: false) == "Input required")
        #expect(note(.needsInput, project: "").detail(namesTheHaven: true) == "Mac Mini · Input required")
    }

    @Test func aNoteKeepsItsProgramInItsPayload() {
        let note = note(.needsInput, name: nil)

        let read = note.payload.flatMap { SessionNote(payload: $0) }

        #expect(read?.program == "Claude Code")
        #expect(read == note)
    }

    @Test func aPayloadOfBeforeTheProgramStillGivesANote() {
        let payload = """
        {"haven":{"id":"0E984725-C51C-4BF4-9960-E1C80E27ABA0","name":"MacBook Pro"},"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","kind":"done","project":"Acme Booking API","session":"abcdefgh","sessionName":"TT-412 payment retry","time":1800000005000}
        """

        let note = SessionNote(payload: payload)

        #expect(note?.program == nil)
        #expect(note?.sessionName == "TT-412 payment retry")
        #expect(note?.kind == .done)
    }

    @Test func aNotificationOfICloudGivesItsNote() {
        let note = note(.needsInput)
        let userInfo: [AnyHashable: Any] = [
            "aps": ["alert": ["title-loc-key": "NOTE_NEEDS_YOU_TITLE"], "mutable-content": 1],
            "ck": ["cid": NoteCloud.container, "qry": ["rid": "note-1", "af": [NoteCloud.payloadField: note.payload ?? ""]]],
        ]

        #expect(SessionNote(notification: userInfo) == note)
    }

    @Test func aNotificationWithNoNoteGivesNothing() {
        #expect(SessionNote(notification: ["aps": ["alert": "Hello"]]) == nil)
        #expect(SessionNote(notification: ["ck": ["qry": ["af": ["other": "x"]]]]) == nil)
        #expect(SessionNote(recordFields: nil) == nil)
    }
}
