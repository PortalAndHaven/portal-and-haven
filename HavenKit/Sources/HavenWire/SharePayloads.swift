import Foundation
import HavenCore
import HavenLink

// The content of the messages about a session that the user shares with a different person.
//
// Only the Haven app and Portal on the Mac with Haven can share a session. Each client of the user can
// stop it. A person gets none of these messages and can send none of them.

// Shares a session with a person whom Haven knows. A second request for the same session and person
// replaces the choices of the first one.
public struct ShareSession: Codable, Equatable, Sendable {
    public var request: Int
    public var session: SessionID
    public var person: UUID
    public var time: ShareTime
    // True when the person also gets the lines above the screen. Nil counts as no.
    public var includesEarlierOutput: Bool?

    public init(request: Int, session: SessionID, person: UUID, time: ShareTime, includesEarlierOutput: Bool? = nil) {
        self.request = request
        self.session = session
        self.person = person
        self.time = time
        self.includesEarlierOutput = includesEarlierOutput
    }
}

// Ends each share that fits: of this session, with this person. With neither of the two, it ends
// every share.
public struct StopSharing: Codable, Equatable, Sendable {
    public var request: Int
    public var session: SessionID?
    public var person: UUID?

    public init(request: Int, session: SessionID? = nil, person: UUID? = nil) {
        self.request = request
        self.session = session
        self.person = person
    }
}

// What the user wants to share with a person whom Haven does not know yet. The pairing of that person
// carries it.
public struct NewShare: Codable, Equatable, Sendable {
    public var session: SessionID
    public var time: ShareTime
    // As in `ShareSession`.
    public var includesEarlierOutput: Bool?

    public init(session: SessionID, time: ShareTime, includesEarlierOutput: Bool? = nil) {
        self.session = session
        self.time = time
        self.includesEarlierOutput = includesEarlierOutput
    }
}

// From Portal on the Mac with Haven: share a session with somebody new. Only the Haven app shows a code.
// So the pairing belongs to the Haven app, which gets `pairing started` and opens its window.
public struct ShareWithSomebodyNew: Codable, Equatable, Sendable {
    public var request: Int
    public var share: NewShare

    public init(request: Int, share: NewShare) {
        self.request = request
        self.share = share
    }
}
