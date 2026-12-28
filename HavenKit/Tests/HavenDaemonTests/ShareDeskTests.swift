import Foundation
import Testing
@testable import HavenCore
@testable import HavenDaemon
@testable import HavenLink

struct ShareDeskTests {
    private let start = ContinuousClock.now
    private let date = Date(timeIntervalSince1970: 1_800_000_000)
    private let first = SessionID.random()
    private let second = SessionID.random()
    private let anna = UUID()
    private let ben = UUID()

    @Test func aPersonLooksOnlyAtTheSessionThatTheUserShares() {
        var desk = ShareDesk()

        desk.share(first, with: anna, for: .oneHour, now: start, date: date)

        #expect(desk.lets(anna, lookAt: first, now: start))
        #expect(!desk.lets(anna, lookAt: second, now: start))
        #expect(!desk.lets(ben, lookAt: first, now: start))
        #expect(desk.sessions(for: anna, now: start) == [first])
        #expect(desk.shares.first?.until == date.addingTimeInterval(3600))
    }

    @Test func aShareEndsAtItsTime() {
        var desk = ShareDesk()
        desk.share(first, with: anna, for: .oneHour, now: start, date: date)
        desk.share(second, with: anna, for: .untilStopped, now: start, date: date)
        let end = start + .seconds(3600)

        #expect(desk.nextEnd == end)
        #expect(desk.lets(anna, lookAt: first, now: end - .milliseconds(1)))
        #expect(!desk.lets(anna, lookAt: first, now: end))
        #expect(desk.sessions(for: anna, now: end) == [second])
        #expect(desk.stopWhatIsOver(now: end).map(\.session) == [first])
        #expect(desk.nextEnd == nil)
        #expect(desk.lets(anna, lookAt: second, now: end + .seconds(1_000_000)))
    }

    @Test func aSecondShareReplacesTheTimeOfTheFirst() {
        var desk = ShareDesk()
        desk.share(first, with: anna, for: .untilStopped, now: start, date: date)

        desk.share(first, with: anna, for: .oneHour, now: start, date: date)

        #expect(desk.shares.count == 1)
        #expect(!desk.lets(anna, lookAt: first, now: start + .seconds(3600)))
    }

    @Test func onlyTheShareSaysIfAPersonGetsTheEarlierOutput() {
        var desk = ShareDesk()
        desk.share(first, with: anna, for: .oneHour, includesEarlierOutput: true, now: start, date: date)
        desk.share(first, with: ben, for: .oneHour, now: start, date: date)

        #expect(desk.givesEarlierOutput(of: first, to: anna, now: start))
        #expect(!desk.givesEarlierOutput(of: first, to: ben, now: start))
        #expect(!desk.givesEarlierOutput(of: second, to: anna, now: start))
        #expect(!desk.givesEarlierOutput(of: first, to: anna, now: start + .seconds(3600)))
    }

    @Test func aSecondShareReplacesTheChoiceAboutTheEarlierOutput() {
        var desk = ShareDesk()
        desk.share(first, with: anna, for: .oneHour, includesEarlierOutput: true, now: start, date: date)

        desk.share(first, with: anna, for: .oneHour, includesEarlierOutput: false, now: start, date: date)

        #expect(!desk.givesEarlierOutput(of: first, to: anna, now: start))
    }

    @Test func theUserStopsOneShareOrEachShareOfASessionOrAPersonOrAll() {
        var full = ShareDesk()
        for session in [first, second] {
            for person in [anna, ben] {
                full.share(session, with: person, for: .untilStopped, now: start, date: date)
            }
        }
        var one = full
        var session = full
        var person = full
        var all = full

        #expect(one.stop(session: first, person: anna).count == 1)
        #expect(session.stop(session: first).count == 2)
        #expect(person.stop(person: anna).count == 2)
        #expect(all.stop().count == 4)
        #expect(!one.lets(anna, lookAt: first, now: start))
        #expect(one.shares.count == 3)
        #expect(session.shares.allSatisfy { $0.session == second })
        #expect(person.shares.allSatisfy { $0.person == ben })
        #expect(all.shares.isEmpty)
    }
}
