import Foundation
import Testing
@testable import HavenClient
@testable import HavenCore
@testable import HavenLink
@testable import HavenWire

struct SnapshotPaceTests {
    private let start = ContinuousClock.now
    private let home = Project(id: UUID(), name: "Home folder", folder: "/Users/someone", isHomeFolder: true)

    private func snapshot(_ titles: [String], change: (inout SessionSummary) -> Void = { _ in }) -> HavenSnapshot {
        var sessions = titles.enumerated().map { index, title in
            SessionSummary(
                id: SessionID("aaaaaaa\(index + 2)")!,
                project: home.id,
                program: .claudeCode,
                command: [],
                folder: home.folder,
                name: title,
                earlierNames: ["before \(title)"],
                programCanChangeTheName: true,
                startedAt: Date(timeIntervalSince1970: 1_800_000_000),
                endedAt: nil,
                exitCode: nil,
                windows: 0,
                activity: .working
            )
        }
        change(&sessions[0])
        var snapshot = HavenSnapshot()
        snapshot.apply(.state(LinkState(projects: [home], sessions: sessions)))
        return snapshot
    }

    @Test func theFirstSnapshotShowsAtOnce() {
        var pace = SnapshotPace()

        let shown = pace.take(snapshot(["one"]), now: start)

        #expect(shown == snapshot(["one"]))
        #expect(pace.nextDeadline == nil)
    }

    @Test func aTitleSoonAfterTheLastSnapshotWaitsAndShowsLater() {
        var pace = SnapshotPace()
        _ = pace.take(snapshot(["one"]), now: start)

        let atOnce = pace.take(snapshot(["two"]), now: start + .milliseconds(100))
        let tooEarly = pace.due(now: start + .milliseconds(400))
        let inTime = pace.due(now: start + .milliseconds(500))
        let again = pace.due(now: start + .milliseconds(1000))

        #expect(atOnce == nil)
        #expect(tooEarly == nil)
        #expect(inTime == snapshot(["two"]))
        #expect(again == nil)
        #expect(pace.nextDeadline == nil)
    }

    @Test func aTitleAfterAQuietTimeShowsAtOnce() {
        var pace = SnapshotPace()
        _ = pace.take(snapshot(["one"]), now: start)

        let shown = pace.take(snapshot(["two"]), now: start + .milliseconds(500))

        #expect(shown == snapshot(["two"]))
    }

    @Test func titlesOfManySessionsTogetherShowAFewTimesInASecond() {
        var pace = SnapshotPace()
        var titles = Array(repeating: "start", count: 8)
        var shown: [HavenSnapshot] = []

        for step in 0..<200 {
            let now = start + .milliseconds(step * 10)
            titles[step % 8] = "step \(step)"
            shown += [pace.take(snapshot(titles), now: now), pace.due(now: now)].compactMap(\.self)
        }
        let last = pace.due(now: start + .seconds(3))

        #expect(shown.count == 4)
        #expect(last == snapshot(titles))
    }

    @Test(arguments: [SessionActivity.needsInput, .done])
    func aNewStateShowsAtOnceWithTheTitleThatWaited(activity: SessionActivity) {
        var pace = SnapshotPace()
        _ = pace.take(snapshot(["one", "two"]), now: start)
        _ = pace.take(snapshot(["one", "three"]), now: start + .milliseconds(10))

        let new = snapshot(["one", "three"]) { $0.activity = activity }
        let shown = pace.take(new, now: start + .milliseconds(20))

        #expect(shown == new)
        #expect(pace.nextDeadline == nil)
    }

    @Test func aNameOfTheUserShowsAtOnce() {
        var pace = SnapshotPace()
        _ = pace.take(snapshot(["one"]), now: start)

        let renamed = snapshot(["mine"]) {
            $0.nameOfTheUser = "mine"
            $0.programCanChangeTheName = false
        }
        let shown = pace.take(renamed, now: start + .milliseconds(10))

        #expect(shown == renamed)
    }

    @Test func aNewConnectionShowsAtOnce() {
        var pace = SnapshotPace()
        var again = snapshot(["one"])
        _ = pace.take(again, now: start)
        again.apply(.state(LinkState(projects: again.projects, sessions: again.sessions)))

        let shown = pace.take(again, now: start + .milliseconds(10))

        #expect(shown == again)
    }

    @MainActor
    @Test func theLastTitleShowsWithNoNewSnapshotAfterIt() async throws {
        let paced = PacedSnapshots()
        let (shown, reporter) = AsyncStream.makeStream(of: HavenSnapshot.self)
        paced.show = { reporter.yield($0) }

        paced.take(snapshot(["one"]))
        paced.take(snapshot(["two"]))
        paced.take(snapshot(["three"]))

        var all: [HavenSnapshot] = []
        for await snapshot in shown.prefix(2) {
            all.append(snapshot)
        }
        #expect(all == [snapshot(["one"]), snapshot(["three"])])
    }
}
