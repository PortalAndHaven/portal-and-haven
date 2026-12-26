import Foundation
import HavenLink
import HavenWire

// The place that holds the notes. In the Haven app this is the private iCloud database of the
// user. A test uses a list.
public protocol NoteStore: Sendable {
    // Saves the note. A note with the same id that is there already is no failure.
    func save(_ note: SessionNote) async throws
    func save(_ warning: SleepWarning) async throws
    // Deletes the notes with these ids. An id that has no note is no failure.
    func delete(_ ids: [UUID]) async throws
}

public enum NoteStoreError: Error, Equatable {
    // The Mac is not signed in to iCloud.
    case noAccount
}

// Keeps the ids of the notes that the app sent to the store and did not delete yet. The list
// must still be there after a new start of the app.
public protocol NoteLedger: Sendable {
    func load() -> Set<UUID>
    func save(_ ids: Set<UUID>)
}

// Does what Haven asks about the notes and gives the answer for Haven. The Haven app has one
// writer. It gives the writer one request at a time, in the order of Haven.
//
// The writer keeps a list of the notes that it sent to the store. With that list it can remove
// a note that Haven forgot, for example after a stop of Haven. So it needs no search in iCloud.
// A search needs an index that iCloud does not have for a new record type.
public actor NoteWriter {
    // What the writer did with one request of Haven.
    public struct Outcome: Equatable, Sendable {
        public let answer: NoteAnswer
        // False when the writer had its answer with no request to the store, for example for a
        // `keepOnly` with nothing to delete. Such an answer says nothing about the store.
        public let askedTheStore: Bool
    }

    private let store: any NoteStore
    private let ledger: any NoteLedger
    private var sent: Set<UUID>

    public init(store: any NoteStore, ledger: any NoteLedger) {
        self.store = store
        self.ledger = ledger
        sent = ledger.load()
    }

    public func handle(_ request: NoteRequest) async -> Outcome {
        let number = request.request
        switch request.action {
        case .write:
            if let warning = request.warning {
                return await askTheStore(for: number, .written) { try await write(warning.id) { try await store.save(warning) } }
            }
            guard let note = request.note else {
                return Outcome(answer: NoteAnswer(request: number, result: .failed, reason: "The request has no note."), askedTheStore: false)
            }
            return await askTheStore(for: number, .written) { try await write(note.id) { try await store.save(note) } }
        case .delete:
            guard let id = request.id else {
                return Outcome(answer: NoteAnswer(request: number, result: .failed, reason: "The request has no id."), askedTheStore: false)
            }
            return await askTheStore(for: number, .deleted) { try await delete([id]) }
        case .keepOnly:
            let forgotten = sent.subtracting(request.kept ?? [])
            guard !forgotten.isEmpty else {
                return Outcome(answer: NoteAnswer(request: number, result: .deleted), askedTheStore: false)
            }
            return await askTheStore(for: number, .deleted) { try await delete(forgotten) }
        }
    }

    private func askTheStore(for request: Int, _ result: NoteAnswer.Result, _ work: () async throws -> Void) async -> Outcome {
        do {
            try await work()
            return Outcome(answer: NoteAnswer(request: request, result: result), askedTheStore: true)
        } catch NoteStoreError.noAccount {
            return Outcome(answer: NoteAnswer(request: request, result: .noAccount), askedTheStore: true)
        } catch {
            return Outcome(answer: NoteAnswer(request: request, result: .failed, reason: error.localizedDescription), askedTheStore: true)
        }
    }

    // The id goes into the list before the store gets the note. The app can stop between the
    // two steps. The list then has an id with no note, and a delete of that id does no harm. The
    // other order can leave a note in the store that nobody knows.
    private func write(_ id: UUID, _ save: () async throws -> Void) async throws {
        remember(sent.union([id]))
        do {
            try await save()
        } catch NoteStoreError.noAccount {
            // Without an account the store has no note for sure.
            remember(sent.subtracting([id]))
            throw NoteStoreError.noAccount
        }
    }

    private func delete(_ ids: some Collection<UUID>) async throws {
        try await store.delete(ids.sorted { $0.uuidString < $1.uuidString })
        remember(sent.subtracting(ids))
    }

    private func remember(_ ids: Set<UUID>) {
        guard ids != sent else {
            return
        }
        sent = ids
        ledger.save(ids)
    }
}
