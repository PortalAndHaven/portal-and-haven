import Foundation
import HavenLink

// The two kinds of notification that the user turns on and off in the settings of Portal.
public struct NoteWishes: Codable, Equatable, Sendable {
    public var needsInput: Bool
    public var done: Bool

    // A new user gets a notification when a session needs input, as the design of the settings
    // shows.
    public static let standard = NoteWishes(needsInput: true, done: false)

    public init(needsInput: Bool, done: Bool) {
        self.needsInput = needsInput
        self.done = done
    }

    public init(kinds: Set<SessionNote.Kind>) {
        self.init(needsInput: kinds.contains(.needsInput), done: kinds.contains(.done))
    }

    public var kinds: Set<SessionNote.Kind> {
        Set(SessionNote.Kind.allCases.filter { self[$0] })
    }

    public subscript(kind: SessionNote.Kind) -> Bool {
        get {
            switch kind {
            case .needsInput: needsInput
            case .done: done
            }
        }
        set {
            switch kind {
            case .needsInput: needsInput = newValue
            case .done: done = newValue
            }
        }
    }
}

// The subscriptions for the notes. In Portal this is the private iCloud database of the user. A
// test uses a list.
//
// iCloud keeps a subscription for the account of the user and not for one device. Apple sends
// the notification of a subscription to each device of the account that has Portal. So a
// subscription that one device makes or removes counts for each of those devices.
public protocol NoteSubscriptionStore: Sendable {
    // The kinds of note that have a subscription now.
    func subscribedKinds() async throws -> Set<SessionNote.Kind>
    // A subscription that is there already is no failure.
    func subscribe(to kind: SessionNote.Kind) async throws
    // A subscription that is not there is no failure.
    func unsubscribe(from kind: SessionNote.Kind) async throws
    // The warning that a Mac goes to sleep. It has no switch in the settings of Portal. A
    // subscription that is there already is no failure.
    func subscribeToSleepWarnings() async throws
}

// What this device knows about the subscriptions. It must still be there after a new start of
// the app.
public struct NoteWishRecord: Codable, Equatable, Sendable {
    // The wishes as iCloud had them at the last look. Nil before the first look.
    public var wishes: NoteWishes?
    // True after this device made the subscriptions of a new user, or found the ones of the
    // account.
    public var isSetUp: Bool

    public init(wishes: NoteWishes? = nil, isSetUp: Bool = false) {
        self.wishes = wishes
        self.isSetUp = isSetUp
    }
}

public protocol NoteWishMemory: Sendable {
    func load() -> NoteWishRecord
    func save(_ record: NoteWishRecord)
}

// Keeps the subscriptions of the account as the user wants them.
//
// The truth is in iCloud: the two switches of the settings show which subscriptions exist. Only
// a change of a switch makes or removes a subscription. A look never does, with one exception:
// the first look of a device at an account with no subscription makes the standard ones. So a
// second device of the same account takes over what the first device set.
public actor NoteSubscriber {
    // The shortest time between two looks of `lookIfDue`.
    public static let timeBetweenLooks = Duration.seconds(30)

    private let store: any NoteSubscriptionStore
    private let memory: any NoteWishMemory
    private var record: NoteWishRecord
    // The time of the last look of `lookIfDue` that worked.
    private var lastLook: ContinuousClock.Instant?
    // True after iCloud had the subscription for the sleep warnings in this run.
    private var getsSleepWarnings = false
    // One look or one change runs at a time, in the order of the calls. An actor alone does not
    // give this: a second call starts while the first one waits for iCloud. A look that read the
    // subscriptions before a change would then store them after that change.
    private var isBusy = false
    private var callsThatWait: [CheckedContinuation<Void, Never>] = []

    public init(store: any NoteSubscriptionStore, memory: any NoteWishMemory) {
        self.store = store
        self.memory = memory
        record = memory.load()
    }

    // The wishes of the last look. Nil before the first look that worked.
    public var knownWishes: NoteWishes? {
        record.wishes
    }

    // Reads the subscriptions of the account. Throws when iCloud gave no answer: the wishes of
    // the last look then stay.
    @discardableResult
    public func look() async throws -> NoteWishes {
        await waitForTheTurn()
        defer { endTheTurn() }
        return try await readTheAccount()
    }

    // The look for a moment that comes often, such as each move of Portal to the front. It
    // asks iCloud only when the last look that worked is some time ago. Nil when it did not
    // ask. A look that failed does not count. So the next call asks again.
    public func lookIfDue(now: ContinuousClock.Instant = .now) async throws -> NoteWishes? {
        await waitForTheTurn()
        defer { endTheTurn() }
        if let lastLook, lastLook.duration(to: now) < Self.timeBetweenLooks {
            return nil
        }
        let wishes = try await readTheAccount()
        lastLook = now
        return wishes
    }

    // A change of one switch. Throws when iCloud did not do it: the wishes then stay as they
    // were.
    @discardableResult
    public func set(_ kind: SessionNote.Kind, to isWanted: Bool) async throws -> NoteWishes {
        await waitForTheTurn()
        defer { endTheTurn() }
        // This device does not know the subscriptions of the account before the first look
        // that worked. The change of one switch must not decide the other one.
        var wishes: NoteWishes
        if let known = record.wishes {
            wishes = known
        } else {
            wishes = try await readTheAccount()
        }
        if isWanted {
            try await store.subscribe(to: kind)
        } else {
            try await store.unsubscribe(from: kind)
        }
        wishes[kind] = isWanted
        return keep(wishes)
    }

    private func readTheAccount() async throws -> NoteWishes {
        var kinds = try await store.subscribedKinds()
        if !record.isSetUp, kinds.isEmpty {
            for kind in SessionNote.Kind.allCases where NoteWishes.standard[kind] {
                try await store.subscribe(to: kind)
                kinds.insert(kind)
            }
        }
        // The two switches must not depend on this. The next look tries again.
        if !getsSleepWarnings {
            getsSleepWarnings = (try? await store.subscribeToSleepWarnings()) != nil
        }
        return keep(NoteWishes(kinds: kinds))
    }

    private func waitForTheTurn() async {
        guard isBusy else {
            isBusy = true
            return
        }
        await withCheckedContinuation { callsThatWait.append($0) }
    }

    private func endTheTurn() {
        guard !callsThatWait.isEmpty else {
            isBusy = false
            return
        }
        callsThatWait.removeFirst().resume()
    }

    private func keep(_ wishes: NoteWishes) -> NoteWishes {
        record = NoteWishRecord(wishes: wishes, isSetUp: true)
        memory.save(record)
        return wishes
    }
}
