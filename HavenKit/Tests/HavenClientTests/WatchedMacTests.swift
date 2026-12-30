import Foundation
import Testing
@testable import HavenClient

struct WatchedMacTests {
    @Test func aMacInUseIsWatchedUntilNobodyUsedItForTwoMinutes() {
        let mac = WatchedMac()

        #expect(!mac.isUnwatched(unusedFor: 0))
        #expect(!mac.isUnwatched(unusedFor: 119))
        #expect(mac.isUnwatched(unusedFor: 120))
    }

    @Test(arguments: [\WatchedMac.isLocked, \.screensAreOff, \.showsAnotherUser])
    func aWindowThatMacOSHidesIsUnwatchedAtOnce(_ reason: WritableKeyPath<WatchedMac, Bool> & Sendable) {
        var mac = WatchedMac()

        mac[keyPath: reason] = true

        #expect(mac.isUnwatched(unusedFor: 0))
        #expect(mac.nextLook(unusedFor: 0) == nil)
    }

    @Test func theNextLookIsAtTheEndOfTheTwoMinutesAndThenEachFewSeconds() {
        let mac = WatchedMac()

        #expect(mac.nextLook(unusedFor: 0) == 120)
        #expect(mac.nextLook(unusedFor: 100) == 20)
        #expect(mac.nextLook(unusedFor: 119.9) == 1)
        #expect(mac.nextLook(unusedFor: 500) == WatchedMac.timeBetweenLooks)
    }
}
