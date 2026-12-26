import Foundation
import Testing
@testable import HavenClient
@testable import HavenCore
@testable import HavenLink
@testable import HavenWire

private final class ListStore: NoteStore, @unchecked Sendable {
    private let lock = NSLock()
    private var kept: [UUID: SessionNote] = [:]
    private var keptWarnings: [UUID: SleepWarning] = [:]
    private var deleteCalls: [[UUID]] = []
    private var failure: (any Error)?

    var warnings: [UUID: SleepWarning] {
        lock.withLock { keptWarnings }
    }

    var notes: [UUID: SessionNote] {
        lock.withLock { kept }
    }

    var deletes: [[UUID]] {
        lock.withLock { deleteCalls }
    }

    func fail(with error: (any Error)?) {
        lock.withLock { failure = error }
    }

    func save(_ note: SessionNote) async throws {
        try lock.withLock {
            if let failure {
                throw failure
            }
            kept[note.id] = note
        }
    }

    func save(_ warning: SleepWarning) async throws {
        try lock.withLock {
            if let failure {
                throw failure
            }
            keptWarnings[warning.id] = warning
        }
    }

    func delete(_ ids: [UUID]) async throws {
        try lock.withLock {
            deleteCalls.append(ids)
            if let failure {
                throw failure
            }
            for id in ids {
                kept[id] = nil
            }
        }
    }
}

private final class ListLedger: NoteLedger, @unchecked Sendable {
    private let lock = NSLock()
    private var ids: Set<UUID> = []

    func load() -> Set<UUID> {
        lock.withLock { ids }
    }

    func save(_ ids: Set<UUID>) {
        lock.withLock { self.ids = ids }
    }
}

private struct NetworkIsOff: LocalizedError {
    var errorDescription: String? { "The network is off." }
}

private extension NoteWriter {
    func answer(to request: NoteRequest) async -> NoteAnswer {
        await handle(request).answer
    }
}

struct NoteWriterTests {
    private let store = ListStore()
    private let ledger = ListLedger()

    private func note(_ name: String = "TT-412 payment retry") -> SessionNote {
        SessionNote(
            haven: HavenInfo(id: UUID(), name: "MacBook Pro"),
            session: SessionID("abcdefgh")!,
            sessionName: name,
            project: "Acme Booking API",
            kind: .needsInput,
            time: Date(timeIntervalSince1970: 1_800_000_000)
        )
    }

    @Test func aWriteSavesTheNote() async {
        let writer = NoteWriter(store: store, ledger: ledger)
        let note = note()

        let answer = await writer.answer(to: .write(request: 1, note))

        #expect(answer == NoteAnswer(request: 1, result: .written))
        #expect(store.notes == [note.id: note])
        #expect(ledger.load() == [note.id])
    }

    @Test func aWriteSavesTheWarningThatTheMacSleeps() async {
        let writer = NoteWriter(store: store, ledger: ledger)
        let warning = SleepWarning(haven: HavenInfo(id: UUID(), name: "MacBook Pro"), limit: .tooHot, time: .now)

        let answer = await writer.answer(to: .write(request: 1, warning))

        #expect(answer == NoteAnswer(request: 1, result: .written))
        #expect(store.warnings == [warning.id: warning])
        #expect(ledger.load() == [warning.id])
    }

    @Test func aDeleteRemovesTheNote() async {
        let writer = NoteWriter(store: store, ledger: ledger)
        let note = note()
        _ = await writer.answer(to: .write(request: 1, note))

        let answer = await writer.answer(to: .delete(request: 2, note.id))

        #expect(answer == NoteAnswer(request: 2, result: .deleted))
        #expect(store.notes.isEmpty)
        #expect(ledger.load().isEmpty)
    }

    @Test func aDeleteOfANoteThatTheWriterDoesNotKnowStillGoesToTheStore() async {
        let writer = NoteWriter(store: store, ledger: ledger)
        let unknown = UUID()

        let answer = await writer.answer(to: .delete(request: 1, unknown))

        #expect(answer.result == .deleted)
        #expect(store.deletes == [[unknown]])
    }

    @Test func keepOnlyDeletesEachNoteThatHavenDoesNotKnow() async {
        let writer = NoteWriter(store: store, ledger: ledger)
        let kept = note("Kept")
        let forgotten = note("Forgotten")
        _ = await writer.answer(to: .write(request: 1, kept))
        _ = await writer.answer(to: .write(request: 2, forgotten))

        let answer = await writer.answer(to: .keepOnly(request: 3, [kept.id]))

        #expect(answer == NoteAnswer(request: 3, result: .deleted))
        #expect(store.notes == [kept.id: kept])
        #expect(ledger.load() == [kept.id])
    }

    @Test func keepOnlyWithNothingToDeleteDoesNotAskTheStore() async {
        let writer = NoteWriter(store: store, ledger: ledger)
        let kept = note()
        _ = await writer.answer(to: .write(request: 1, kept))

        let answer = await writer.answer(to: .keepOnly(request: 2, [kept.id, UUID()]))

        #expect(answer.result == .deleted)
        #expect(store.deletes.isEmpty)
    }

    @Test func anAnswerWithNoRequestToTheStoreSaysSo() async {
        let writer = NoteWriter(store: store, ledger: ledger)
        store.fail(with: NetworkIsOff())

        let clean = await writer.handle(.keepOnly(request: 1, []))
        let writeWithNoNote = await writer.handle(NoteRequest(request: 2, action: .write))
        let deleteWithNoId = await writer.handle(NoteRequest(request: 3, action: .delete))

        #expect(clean == NoteWriter.Outcome(answer: NoteAnswer(request: 1, result: .deleted), askedTheStore: false))
        #expect(!writeWithNoNote.askedTheStore)
        #expect(!deleteWithNoId.askedTheStore)
    }

    @Test func anAnswerAfterARequestToTheStoreSaysSo() async {
        let writer = NoteWriter(store: store, ledger: ledger)
        let note = note()

        let write = await writer.handle(.write(request: 1, note))
        let clean = await writer.handle(.keepOnly(request: 2, []))
        let delete = await writer.handle(.delete(request: 3, note.id))
        store.fail(with: NetworkIsOff())
        let failedWrite = await writer.handle(.write(request: 4, note))
        store.fail(with: NoteStoreError.noAccount)
        let writeWithNoAccount = await writer.handle(.write(request: 5, note))

        #expect(write.askedTheStore)
        #expect(clean.askedTheStore)
        #expect(delete.askedTheStore)
        #expect(failedWrite.askedTheStore)
        #expect(writeWithNoAccount.askedTheStore)
    }

    @Test func aNewWriterStillKnowsTheNotesOfTheWriterBeforeIt() async {
        let forgotten = note()
        _ = await NoteWriter(store: store, ledger: ledger).answer(to: .write(request: 1, forgotten))

        let answer = await NoteWriter(store: store, ledger: ledger).answer(to: .keepOnly(request: 1, []))

        #expect(answer.result == .deleted)
        #expect(store.notes.isEmpty)
        #expect(ledger.load().isEmpty)
    }

    @Test func aMacWithoutAnICloudAccountGivesNoAccount() async {
        let writer = NoteWriter(store: store, ledger: ledger)
        store.fail(with: NoteStoreError.noAccount)

        let write = await writer.answer(to: .write(request: 1, note()))
        let delete = await writer.answer(to: .delete(request: 2, UUID()))

        #expect(write == NoteAnswer(request: 1, result: .noAccount))
        #expect(delete == NoteAnswer(request: 2, result: .noAccount))
        #expect(ledger.load().isEmpty)
    }

    @Test func aStoreThatFailsGivesTheReason() async {
        let writer = NoteWriter(store: store, ledger: ledger)
        store.fail(with: NetworkIsOff())

        let answer = await writer.answer(to: .write(request: 1, note()))

        #expect(answer == NoteAnswer(request: 1, result: .failed, reason: "The network is off."))
    }

    @Test func aNoteOfAWriteThatFailedIsCleanedLater() async {
        let writer = NoteWriter(store: store, ledger: ledger)
        let note = note()
        store.fail(with: NetworkIsOff())
        _ = await writer.answer(to: .write(request: 1, note))
        store.fail(with: nil)

        let answer = await writer.answer(to: .keepOnly(request: 2, []))

        #expect(answer.result == .deleted)
        #expect(store.deletes == [[note.id]])
        #expect(ledger.load().isEmpty)
    }

    @Test func aDeleteThatFailsKeepsTheNoteInTheList() async {
        let writer = NoteWriter(store: store, ledger: ledger)
        let note = note()
        _ = await writer.answer(to: .write(request: 1, note))
        store.fail(with: NetworkIsOff())

        let answer = await writer.answer(to: .delete(request: 2, note.id))

        #expect(answer.result == .failed)
        #expect(ledger.load() == [note.id])
    }

    @Test func aRequestWithoutItsNoteOrItsIdFails() async {
        let writer = NoteWriter(store: store, ledger: ledger)

        let write = await writer.answer(to: NoteRequest(request: 1, action: .write))
        let delete = await writer.answer(to: NoteRequest(request: 2, action: .delete))

        #expect(write.result == .failed)
        #expect(delete.result == .failed)
        #expect(store.notes.isEmpty)
        #expect(store.deletes.isEmpty)
    }

    @Test func aNoteIsTheSameAfterItsPayload() {
        let note = note()

        let payload = note.payload
        let read = payload.flatMap { SessionNote(payload: $0) }

        #expect(read == note)
    }

    @Test func aPayloadWithNoSessionNameGivesANoteWithNoName() {
        var note = note()
        note.sessionName = nil

        let read = note.payload.flatMap { SessionNote(payload: $0) }

        #expect(read == note)
        #expect(read?.sessionName == nil)
    }

    @Test func aTextThatIsNoPayloadGivesNoNote() {
        #expect(SessionNote(payload: "{\"kind\":\"done\"}") == nil)
        #expect(SessionNote(payload: "") == nil)
    }
}
