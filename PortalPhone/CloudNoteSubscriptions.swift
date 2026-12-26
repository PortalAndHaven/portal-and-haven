import CloudKit
import Foundation
import HavenClient
import HavenLink

// The subscriptions for the notes in the private iCloud database of the user. Haven writes a
// small record for each notification. A subscription tells Apple to send a notification for each
// new record of one kind.
nonisolated struct CloudNoteSubscriptions: NoteSubscriptionStore {
    // iCloud stops an app that uses it with no iCloud entitlement. A build with no signature has
    // no entitlement, and a free developer team has no iCloud. The build writes this value.
    static let appCanUseICloud = Bundle.main.object(forInfoDictionaryKey: "PortalUsesICloud") as? String == "YES"

    private var database: CKDatabase {
        CKContainer(identifier: NoteCloud.container).privateCloudDatabase
    }

    func subscribedKinds() async throws -> Set<SessionNote.Kind> {
        let names = try await Self.withoutAccountError {
            Set(try await database.allSubscriptions().map(\.subscriptionID))
        }
        return Set(SessionNote.Kind.allCases.filter { names.contains($0.subscriptionID) })
    }

    func subscribe(to kind: SessionNote.Kind) async throws {
        try await save(Self.subscription(for: kind))
    }

    func subscribeToSleepWarnings() async throws {
        try await save(Self.sleepWarnings())
    }

    private func save(_ subscription: sending CKQuerySubscription) async throws {
        let id = subscription.subscriptionID
        try await Self.withoutAccountError {
            if (try? await database.subscription(for: id)) != nil {
                return
            }
            _ = try await database.save(subscription)
        }
    }

    func unsubscribe(from kind: SessionNote.Kind) async throws {
        do {
            try await Self.withoutAccountError {
                _ = try await database.deleteSubscription(withID: kind.subscriptionID)
            }
        } catch let error as CKError where error.code == .unknownItem {
            // The subscription is gone already.
        }
    }

    // iCloud makes a simple text from two fields of the record and from the texts of
    // `Localizable.strings`. The notification extension of Portal then makes the real text from
    // the field `payload`. So the user still gets a text when the extension did not run.
    static func subscription(for kind: SessionNote.Kind) -> CKQuerySubscription {
        let subscription = CKQuerySubscription(
            recordType: NoteCloud.recordType,
            predicate: NSPredicate(format: "kind == %@", kind.rawValue),
            subscriptionID: kind.subscriptionID,
            options: [.firesOnRecordCreation]
        )
        let info = CKSubscription.NotificationInfo()
        info.titleLocalizationKey = kind == .needsInput ? "NOTE_NEEDS_YOU_TITLE" : "NOTE_DONE_TITLE"
        info.titleLocalizationArgs = ["shownName"]
        info.alertLocalizationKey = kind == .needsInput ? "NOTE_NEEDS_YOU_BODY" : "NOTE_DONE_BODY"
        info.alertLocalizationArgs = ["project"]
        info.soundName = "default"
        info.shouldSendMutableContent = true
        info.desiredKeys = [NoteCloud.payloadField]
        subscription.notificationInfo = info
        return subscription
    }

    // The text is in the subscription itself, and not in `Localizable.strings`. The subscription
    // counts for each device of the account, also for one with a Portal of before the warnings.
    static func sleepWarnings() -> CKQuerySubscription {
        let subscription = CKQuerySubscription(
            recordType: NoteCloud.recordType,
            predicate: NSPredicate(format: "kind == %@", SleepWarning.kind),
            subscriptionID: SleepWarning.subscriptionID,
            options: [.firesOnRecordCreation]
        )
        let info = CKSubscription.NotificationInfo()
        info.title = SleepWarning.title
        info.alertBody = "Your sessions continue once you open the lid."
        info.soundName = "default"
        info.shouldSendMutableContent = true
        info.desiredKeys = [NoteCloud.payloadField]
        subscription.notificationInfo = info
        return subscription
    }

    private static func withoutAccountError<Value>(_ work: () async throws -> Value) async throws -> Value {
        do {
            return try await work()
        } catch let error as CKError where error.code == .notAuthenticated {
            throw NoteStoreError.noAccount
        }
    }
}

// For a build that cannot use iCloud. Portal then has no subscription and cannot make one.
nonisolated struct NoNoteSubscriptions: NoteSubscriptionStore {
    nonisolated struct NoICloud: Error {}

    func subscribedKinds() async throws -> Set<SessionNote.Kind> {
        throw NoICloud()
    }

    func subscribe(to kind: SessionNote.Kind) async throws {
        throw NoICloud()
    }

    func unsubscribe(from kind: SessionNote.Kind) async throws {
        throw NoICloud()
    }

    func subscribeToSleepWarnings() async throws {
        throw NoICloud()
    }
}

// What this iPhone remembers about the subscriptions, in the settings of the app.
nonisolated struct DefaultsNoteWishMemory: NoteWishMemory {
    private static let key = "noteWishes"

    func load() -> NoteWishRecord {
        UserDefaults.standard.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(NoteWishRecord.self, from: $0) } ?? NoteWishRecord()
    }

    func save(_ record: NoteWishRecord) {
        UserDefaults.standard.set(try? JSONEncoder().encode(record), forKey: Self.key)
    }
}
