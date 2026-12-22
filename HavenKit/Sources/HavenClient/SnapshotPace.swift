import HavenLink

// When an app shows a new snapshot. Each new snapshot makes the views look for their changes, and
// the keys of the user wait for that. A program can change the title of its terminal many times in
// a second, and many sessions can do that at the same time. So a snapshot with only new titles
// waits until `gap` after the last snapshot. Each other change shows at once, with the titles that
// waited.
//
// A snapshot has all the data of a Haven. So a newer one replaces the one that waits, and the last
// title always shows.
public struct SnapshotPace: Sendable {
    public static let gap = Duration.milliseconds(500)

    private var last: HavenSnapshot?
    private var lastTime: ContinuousClock.Instant?
    private var waiting: HavenSnapshot?

    public init() {}

    // The snapshot to show now. Nil when it waits for `nextDeadline`.
    public mutating func take(_ snapshot: HavenSnapshot, now: ContinuousClock.Instant) -> HavenSnapshot? {
        if let last, let lastTime, now < lastTime + Self.gap, snapshot.hasOnlyNewTitles(since: last) {
            waiting = snapshot
            return nil
        }
        return show(snapshot, now: now)
    }

    // The snapshot that waited and that can show now.
    public mutating func due(now: ContinuousClock.Instant) -> HavenSnapshot? {
        guard let waiting, let nextDeadline, now >= nextDeadline else {
            return nil
        }
        return show(waiting, now: now)
    }

    public var nextDeadline: ContinuousClock.Instant? {
        waiting == nil ? nil : lastTime.map { $0 + Self.gap }
    }

    private mutating func show(_ snapshot: HavenSnapshot, now: ContinuousClock.Instant) -> HavenSnapshot {
        waiting = nil
        last = snapshot
        lastTime = now
        return snapshot
    }
}

private extension HavenSnapshot {
    // A name that the user gave is no title: it also changes `nameOfTheUser`.
    func hasOnlyNewTitles(since earlier: HavenSnapshot) -> Bool {
        withoutTitles == earlier.withoutTitles
    }
}

// Gives the snapshots of one Haven to a model of an app at the pace of `SnapshotPace`.
@MainActor
public final class PacedSnapshots {
    private var pace = SnapshotPace()
    private var wait: Task<Void, Never>?
    // Called with each snapshot to show, in the order of Haven.
    public var show: (HavenSnapshot) -> Void = { _ in }

    public init() {}

    deinit {
        wait?.cancel()
    }

    public func take(_ snapshot: HavenSnapshot) {
        if let snapshot = pace.take(snapshot, now: .now) {
            wait?.cancel()
            wait = nil
            show(snapshot)
        } else {
            waitForTheDeadline()
        }
    }

    private func waitForTheDeadline() {
        guard wait == nil, let deadline = pace.nextDeadline else {
            return
        }
        wait = Task { [weak self] in
            try? await Task.sleep(until: deadline, clock: .continuous)
            guard !Task.isCancelled, let self else {
                return
            }
            wait = nil
            if let snapshot = pace.due(now: .now) {
                show(snapshot)
            }
        }
    }
}
