import Foundation
import HavenCore
import HavenLink

// Which person can look at which session now. The shares are only in memory. So a new start of Haven
// ends them all, and no other program can add one.
struct ShareDesk {
    struct Share: Equatable {
        let session: SessionID
        let person: UUID
        // Nil for a share that goes on until the user stops it. This clock also runs while the Mac sleeps.
        let end: ContinuousClock.Instant?
        // The same moment for the clients.
        let until: Date?
        // True when the person also gets the lines above the screen.
        let includesEarlierOutput: Bool
    }

    private(set) var shares: [Share] = []

    // A second share of the same session with the same person replaces the first one.
    mutating func share(_ session: SessionID, with person: UUID, for time: ShareTime, includesEarlierOutput: Bool = false, now: ContinuousClock.Instant, date: Date) {
        shares.removeAll { $0.session == session && $0.person == person }
        shares.append(Share(
            session: session,
            person: person,
            end: time.duration.map { now + $0 },
            until: time.duration.map { date.addingTimeInterval(TimeInterval($0.components.seconds)) },
            includesEarlierOutput: includesEarlierOutput
        ))
    }

    // Nil counts as each session or each person. Gives the shares that ended.
    mutating func stop(session: SessionID? = nil, person: UUID? = nil) -> [Share] {
        remove { (session == nil || $0.session == session) && (person == nil || $0.person == person) }
    }

    mutating func stopWhatIsOver(now: ContinuousClock.Instant) -> [Share] {
        remove { Self.isOver($0, now: now) }
    }

    // The time counts here too. So a share that is over gives nothing, also before the next call of
    // `stopWhatIsOver`.
    func lets(_ person: UUID, lookAt session: SessionID, now: ContinuousClock.Instant) -> Bool {
        share(of: session, with: person, now: now) != nil
    }

    func givesEarlierOutput(of session: SessionID, to person: UUID, now: ContinuousClock.Instant) -> Bool {
        share(of: session, with: person, now: now)?.includesEarlierOutput == true
    }

    private func share(of session: SessionID, with person: UUID, now: ContinuousClock.Instant) -> Share? {
        shares.first { $0.person == person && $0.session == session && !Self.isOver($0, now: now) }
    }

    func sessions(for person: UUID, now: ContinuousClock.Instant) -> Set<SessionID> {
        Set(shares.filter { $0.person == person && !Self.isOver($0, now: now) }.map(\.session))
    }

    var nextEnd: ContinuousClock.Instant? {
        shares.compactMap(\.end).min()
    }

    private mutating func remove(where isGone: (Share) -> Bool) -> [Share] {
        let gone = shares.filter(isGone)
        shares.removeAll(where: isGone)
        return gone
    }

    private static func isOver(_ share: Share, now: ContinuousClock.Instant) -> Bool {
        share.end.map { now >= $0 } ?? false
    }
}
