import HavenCore

// Some programs change their title many times in a second. A client gets a maximum of four changes
// of one session in a second. A change that must wait goes later. So the last change always
// arrives. Each change has all the data of the session. So a change that waits replaces the
// changes before it.
struct ChangeLimiter {
    static let gap = Duration.milliseconds(250)

    private var lastSent: [SessionID: ContinuousClock.Instant] = [:]
    private var waiting: Set<SessionID> = []

    // True when the change can go now. Otherwise it waits for `due`.
    mutating func mayReport(_ id: SessionID, now: ContinuousClock.Instant) -> Bool {
        if let last = lastSent[id], now < last + Self.gap {
            waiting.insert(id)
            return false
        }
        // This report has the newest data. So a change that waited is not necessary anymore.
        waiting.remove(id)
        lastSent[id] = now
        return true
    }

    // For a change that goes at once without a check, such as a change that a client asked for.
    mutating func reportNow(_ id: SessionID, now: ContinuousClock.Instant) {
        waiting.remove(id)
        lastSent[id] = now
    }

    // The sessions with a change that waited and that can go now.
    mutating func due(now: ContinuousClock.Instant) -> [SessionID] {
        let ready = waiting.filter { id in lastSent[id].map { now >= $0 + Self.gap } ?? true }
        waiting.subtract(ready)
        for id in ready {
            lastSent[id] = now
        }
        lastSent = lastSent.filter { waiting.contains($0.key) || now < $0.value + Self.gap }
        return ready.sorted { $0.rawValue < $1.rawValue }
    }

    var nextDeadline: ContinuousClock.Instant? {
        waiting.compactMap { lastSent[$0].map { $0 + Self.gap } }.min()
    }

    // For a session that ended or that is gone. Its last change goes at once.
    mutating func forget(_ id: SessionID) {
        waiting.remove(id)
        lastSent[id] = nil
    }
}
