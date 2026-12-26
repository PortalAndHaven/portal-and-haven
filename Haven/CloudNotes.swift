import CloudKit
import Foundation
import HavenClient
import HavenCore
import HavenLink
import Security

// The notes in the private iCloud database of the user. Each note is one small record. Portal on
// a device has a subscription for new records, so Apple sends a notification to that device.
//
// The background program of Haven cannot do this: macOS gives iCloud only to an app that holds a
// provisioning profile. So the background program asks the Haven app, and the app calls this.
nonisolated struct CloudNoteStore: NoteStore {
    static let containerID = NoteCloud.container
    static let recordType = NoteCloud.recordType

    // Without the iCloud entitlement, CloudKit stops the app at the first use of the container. A
    // build with no signature has no entitlement. So the app asks macOS before it uses iCloud.
    static let appCanUseICloud: Bool = {
        guard let task = SecTaskCreateFromSelf(nil) else {
            return false
        }
        let services = SecTaskCopyValueForEntitlement(task, "com.apple.developer.icloud-services" as CFString, nil) as? [String]
        return services?.contains("CloudKit") ?? false
    }()

    // Nil when iCloud gave no clear answer, for example without a network.
    static func macHasAnAccount() async -> Bool? {
        guard appCanUseICloud else {
            return nil
        }
        switch try? await CKContainer(identifier: containerID).accountStatus() {
        case .available: return true
        case .noAccount: return false
        default: return nil
        }
    }

    // A fixed name for each record. So a delete finds the record by its name, and no search in
    // iCloud is necessary.
    static func recordID(of note: UUID) -> CKRecord.ID {
        CKRecord.ID(recordName: "note-\(note.uuidString.lowercased())")
    }

    // The fields of the record. Portal uses `kind` to choose the notes that the user wants. The
    // other names are there for the text of the notification. iCloud makes a simple text from
    // `shownName` and `project`. `payload` is the complete note, for the text that the
    // notification extension of Portal makes.
    static func record(of note: SessionNote) -> CKRecord {
        let record = CKRecord(recordType: recordType, recordID: recordID(of: note.id))
        record["kind"] = note.kind.rawValue
        record["haven"] = note.haven.id.uuidString.lowercased()
        record["havenName"] = note.haven.name
        record["session"] = note.session.rawValue
        record["sessionName"] = note.sessionName
        record["program"] = note.program
        record["shownName"] = note.shownName
        record["project"] = note.project
        record["time"] = note.time
        record[NoteCloud.payloadField] = note.payload
        return record
    }

    // The warning uses the record type of the notes and only fields that iCloud knows already. A new
    // field needs a change of the container in Production.
    static func record(of warning: SleepWarning) -> CKRecord {
        let record = CKRecord(recordType: recordType, recordID: recordID(of: warning.id))
        record["kind"] = SleepWarning.kind
        record["haven"] = warning.haven.id.uuidString.lowercased()
        record["havenName"] = warning.haven.name
        record["time"] = warning.time
        record[NoteCloud.payloadField] = warning.payload
        return record
    }

    func save(_ note: SessionNote) async throws {
        try await save { Self.record(of: note) }
    }

    func save(_ warning: SleepWarning) async throws {
        try await save { Self.record(of: warning) }
    }

    // A second save of the same note replaces the first one. Haven asks again when the first answer
    // did not arrive.
    private func save(_ record: @Sendable () -> CKRecord) async throws {
        let results = try await change { database in
            try await database.modifyRecords(saving: [record()], deleting: [], savePolicy: .allKeys, atomically: true)
        }
        for result in results.saveResults.values {
            _ = try Self.withoutAccountError { try result.get() }
        }
    }

    func delete(_ ids: [UUID]) async throws {
        let results = try await change { database in
            try await database.modifyRecords(saving: [], deleting: ids.map(Self.recordID), savePolicy: .allKeys, atomically: false)
        }
        for result in results.deleteResults.values {
            do {
                try Self.withoutAccountError { try result.get() }
            } catch let error as CKError where error.code == .unknownItem {
                // The record is gone already.
                continue
            }
        }
    }

    private typealias Results = (saveResults: [CKRecord.ID: Result<CKRecord, any Error>], deleteResults: [CKRecord.ID: Result<Void, any Error>])

    // A notification is news for a short time only. So the request does not wait for a quiet
    // moment of the system. It gives up after 40 seconds, because Haven waits 60 seconds for
    // the answer to one request.
    private func change(_ work: @Sendable (CKDatabase) async throws -> Results) async throws -> Results {
        let configuration = CKOperation.Configuration()
        configuration.qualityOfService = .userInitiated
        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = 40

        let database = CKContainer(identifier: Self.containerID).privateCloudDatabase
        return try await Self.withoutAccountError {
            try await database.configuredWith(configuration: configuration, body: work)
        }
    }

    private static func withoutAccountError<Value>(_ work: () async throws -> Value) async throws -> Value {
        do {
            return try await work()
        } catch let error as CKError where error.code == .notAuthenticated {
            throw NoteStoreError.noAccount
        }
    }

    private static func withoutAccountError<Value>(_ work: () throws -> Value) throws -> Value {
        do {
            return try work()
        } catch let error as CKError where error.code == .notAuthenticated {
            throw NoteStoreError.noAccount
        }
    }
}

// The list of the notes that this app sent to iCloud, in the settings file of the app.
nonisolated struct DefaultsNoteLedger: NoteLedger {
    private static let key = "notesInICloud"

    func load() -> Set<UUID> {
        Set((UserDefaults.standard.stringArray(forKey: Self.key) ?? []).compactMap(UUID.init(uuidString:)))
    }

    func save(_ ids: Set<UUID>) {
        UserDefaults.standard.set(ids.map(\.uuidString).sorted(), forKey: Self.key)
    }
}
