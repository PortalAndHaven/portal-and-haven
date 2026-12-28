// Which Havens the lists of Portal show, on each device. `Haven` is what the app names a Haven with.
//
// The Havens of this user come first, in their own order. A Haven of a different person comes after them,
// and only while it shares a session. Its sessions are not there without a connection, so it is not in the
// lists then.
public struct ListedHavens<Haven: Equatable & Sendable>: Equatable, Sendable {
    public struct Entry: Equatable, Sendable {
        let haven: Haven
        let isOfAnotherPerson: Bool
        let isOffline: Bool
        // False until the sessions of the Haven arrived one time.
        let isLoaded: Bool
        // Only counts for the Haven of a different person.
        let hasSessions: Bool

        public init(_ haven: Haven, isOfAnotherPerson: Bool, isOffline: Bool, isLoaded: Bool, hasSessions: Bool) {
            self.haven = haven
            self.isOfAnotherPerson = isOfAnotherPerson
            self.isOffline = isOffline
            self.isLoaded = isLoaded
            self.hasSessions = hasSessions
        }

        var sharesASession: Bool {
            isOfAnotherPerson && hasSessions && !isOffline
        }

        // While a Haven connects for the first time, it can still share a session.
        var isKnownToShareNothing: Bool {
            isOfAnotherPerson && !sharesASession && (isLoaded || isOffline)
        }
    }

    public let own: [Haven]
    // The Havens of different persons that share a session now.
    public let shared: [Haven]
    // The Havens for the screen "Nothing is shared with you". Empty for a user with a Haven of their own, and
    // while a Haven can still share a session.
    public let sharingNothing: [Haven]

    public init(_ entries: [Entry]) {
        own = entries.filter { !$0.isOfAnotherPerson }.map(\.haven)
        shared = entries.filter(\.sharesASession).map(\.haven)
        sharingNothing = entries.allSatisfy(\.isKnownToShareNothing) ? entries.map(\.haven) : []
    }

    public var all: [Haven] {
        own + shared
    }

    // With more Havens, each Haven of this user has a row or a header of its own.
    public var hasMoreHavens: Bool {
        all.count > 1
    }
}
