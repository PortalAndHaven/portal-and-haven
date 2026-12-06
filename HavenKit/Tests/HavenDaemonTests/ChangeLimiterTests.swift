import Testing
@testable import HavenCore
@testable import HavenDaemon

struct ChangeLimiterTests {
    private let start = ContinuousClock.now
    private let first = SessionID("abcdefgh")!
    private let second = SessionID("bcdefghj")!

    @Test func theFirstChangeOfASessionGoesAtOnce() {
        var limiter = ChangeLimiter()

        let mayReport = limiter.mayReport(first, now: start)

        #expect(mayReport)
        #expect(limiter.nextDeadline == nil)
    }

    @Test func aChangeSoonAfterTheLastOneWaitsAndGoesLater() {
        var limiter = ChangeLimiter()
        _ = limiter.mayReport(first, now: start)

        let mayReport = limiter.mayReport(first, now: start + .milliseconds(100))
        let tooEarly = limiter.due(now: start + .milliseconds(200))
        let inTime = limiter.due(now: start + .milliseconds(250))

        #expect(!mayReport)
        #expect(tooEarly.isEmpty)
        #expect(inTime == [first])
        #expect(limiter.nextDeadline == nil)
    }

    @Test func manyChangesInASecondGiveFourReports() {
        var limiter = ChangeLimiter()
        var reports = 0

        for step in 0..<100 {
            let now = start + .milliseconds(step * 10)
            if limiter.mayReport(first, now: now) {
                reports += 1
            }
            reports += limiter.due(now: now).count
        }

        #expect(reports == 4)
        #expect(limiter.nextDeadline == start + .milliseconds(1000))
    }

    @Test func aChangeThatGoesAtOnceReplacesTheChangeThatWaits() {
        var limiter = ChangeLimiter()
        _ = limiter.mayReport(first, now: start)
        _ = limiter.mayReport(first, now: start + .milliseconds(10))

        limiter.reportNow(first, now: start + .milliseconds(20))
        let mayReport = limiter.mayReport(first, now: start + .milliseconds(30))

        #expect(!mayReport)
        #expect(limiter.nextDeadline == start + .milliseconds(270))
    }

    @Test func eachSessionHasItsOwnPace() {
        var limiter = ChangeLimiter()
        _ = limiter.mayReport(first, now: start)

        let mayReport = limiter.mayReport(second, now: start + .milliseconds(10))

        #expect(mayReport)
    }

    @Test func aSessionThatEndedHasNoChangeThatWaits() {
        var limiter = ChangeLimiter()
        _ = limiter.mayReport(first, now: start)
        _ = limiter.mayReport(first, now: start + .milliseconds(10))

        limiter.forget(first)

        #expect(limiter.nextDeadline == nil)
        #expect(limiter.due(now: start + .seconds(1)).isEmpty)
    }
}
