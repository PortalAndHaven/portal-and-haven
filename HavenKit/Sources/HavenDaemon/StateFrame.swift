import Foundation
import HavenLink
import HavenWire

// The state as one message for a client. A client refuses a message that is too large and loses its
// connection, and it needs the state before it can do anything else. So when the state is too large, the
// ended sessions that are the longest over stay out of it. They stay in the history.
struct StateFrame {
    let bytes: [UInt8]
    let sessionsLeftOut: Int

    init(_ state: LinkState, largest: Int = WireFrame.maximumPayload) {
        var state = state
        var bytes = LinkFrame.encode(.state(state))
        var leftOut = 0
        while bytes.count > largest {
            let ended = state.sessions.filter(\.isEnded).sorted { ($0.endedAt ?? .distantPast) > ($1.endedAt ?? .distantPast) }
            guard !ended.isEmpty else {
                break
            }
            let removed = Set(ended.dropFirst(ended.count / 2).map(\.id))
            state.sessions.removeAll { removed.contains($0.id) }
            leftOut += removed.count
            bytes = LinkFrame.encode(.state(state))
        }
        self.bytes = bytes
        sessionsLeftOut = leftOut
    }
}
