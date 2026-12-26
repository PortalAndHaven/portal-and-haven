import Foundation
import Testing
@testable import HavenHelper

private final class SampleMac: LidMac {
    var sleepIsOff = false
    var lidIsClosed = false
    var isOnCharger = false
    var takesTheSetting = true
    private(set) var changes: [Bool] = []
    private(set) var sleeps = 0

    func setSleepOff(_ off: Bool) {
        changes.append(off)
        if takesTheSetting {
            sleepIsOff = off
        }
    }

    func sleepNow() {
        sleeps += 1
    }
}

final class LidKeeperTests {
    private static let haven = "nl.roodfruit.haven.helper"
    private static let havenDev = "nl.roodfruit.haven.dev.helper"

    private let start = SuspendingClock.now
    private let mac = SampleMac()
    private let folder = URL.temporaryDirectory.appending(path: "keeps-awake-\(UUID().uuidString)", directoryHint: .isDirectory)

    deinit {
        try? FileManager.default.removeItem(at: folder)
    }

    private var names: [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false))) ?? []
    }

    private func keeper(_ name: String = haven, after seconds: Double = 0) -> LidKeeper {
        LidKeeper(mac: mac, folder: folder, name: name, now: start + .seconds(seconds))
    }

    @Test func theMacStaysAwakeWhileHavendAsks() {
        let keeper = keeper()

        let first = keeper.keepAwake(for: 501, hasExternalDisplay: false, now: start)
        let second = keeper.keepAwake(for: 501, hasExternalDisplay: false, now: start + .seconds(10))
        keeper.check(now: start + .seconds(24))

        #expect(first)
        #expect(second)
        #expect(mac.sleepIsOff)
        #expect(mac.changes == [true])
        #expect(keeper.isHolding)
        #expect(names == [Self.haven])
    }

    @Test func aClosedMacGoesToSleepWhenHavendIsGone() {
        let keeper = keeper()
        _ = keeper.keepAwake(for: 501, hasExternalDisplay: false, now: start)
        mac.lidIsClosed = true

        keeper.check(now: start + .seconds(14))
        let before = mac.sleepIsOff
        keeper.check(now: start + .seconds(15))

        #expect(before)
        #expect(!mac.sleepIsOff)
        #expect(mac.sleeps == 1)
        #expect(!keeper.isHolding)
        #expect(names.isEmpty)
    }

    @Test(arguments: [
        (closed: true, charger: false, display: false, sleeps: 1),
        (closed: true, charger: true, display: false, sleeps: 1),
        (closed: true, charger: false, display: true, sleeps: 1),
        (closed: true, charger: true, display: true, sleeps: 0),
        (closed: false, charger: false, display: false, sleeps: 0),
    ])
    func onlyAClosedMacThatNobodyUsesGoesToSleepAtTheEnd(closed: Bool, charger: Bool, display: Bool, sleeps: Int) {
        let keeper = keeper()
        _ = keeper.keepAwake(for: 501, hasExternalDisplay: display, now: start)
        mac.lidIsClosed = closed
        mac.isOnCharger = charger

        let isDone = keeper.letGo(for: 501, hasExternalDisplay: display, now: start + .seconds(1))

        #expect(isDone)
        #expect(!mac.sleepIsOff)
        #expect(mac.sleeps == sleeps)
    }

    @Test func aSettingThatADifferentProgramTurnedOnStays() {
        mac.sleepIsOff = true
        mac.lidIsClosed = true
        let keeper = keeper()

        let isAwake = keeper.keepAwake(for: 501, hasExternalDisplay: false, now: start)
        let isDone = keeper.letGo(for: 501, hasExternalDisplay: false, now: start + .seconds(1))

        #expect(isAwake)
        #expect(isDone)
        #expect(mac.sleepIsOff)
        #expect(mac.changes.isEmpty)
        #expect(mac.sleeps == 0)
        #expect(!keeper.isHolding)
        #expect(names.isEmpty)
    }

    @Test func theLastUserLetsTheMacGo() {
        mac.lidIsClosed = true
        let keeper = keeper()
        _ = keeper.keepAwake(for: 501, hasExternalDisplay: false, now: start)
        _ = keeper.keepAwake(for: 502, hasExternalDisplay: false, now: start + .seconds(5))

        _ = keeper.letGo(for: 501, hasExternalDisplay: false, now: start + .seconds(6))
        let afterTheFirst = mac.sleepIsOff
        keeper.check(now: start + .seconds(20))

        #expect(afterTheFirst)
        #expect(!mac.sleepIsOff)
        #expect(mac.sleeps == 1)
    }

    @Test func havenAndHavenDevDoNotEndTheHoldOfEachOther() {
        mac.lidIsClosed = true
        let haven = keeper(Self.haven)
        let dev = keeper(Self.havenDev)
        _ = dev.keepAwake(for: 501, hasExternalDisplay: false, now: start)
        _ = haven.keepAwake(for: 501, hasExternalDisplay: false, now: start + .seconds(1))

        _ = dev.letGo(for: 501, hasExternalDisplay: false, now: start + .seconds(2))
        let afterTheFirst = (mac.sleepIsOff, mac.sleeps)
        _ = haven.letGo(for: 501, hasExternalDisplay: false, now: start + .seconds(3))

        #expect(afterTheFirst == (true, 0))
        #expect(!mac.sleepIsOff)
        #expect(mac.sleeps == 1)
        #expect(mac.changes == [true, false])
        #expect(names.isEmpty)
    }

    @Test func aNewStartOfTheHelperEndsWhatTheRunBeforeLeft() {
        _ = keeper().keepAwake(for: 501, hasExternalDisplay: false, now: start)
        mac.lidIsClosed = true

        let next = keeper(after: 100)
        next.check(now: start + .seconds(114))
        let before = mac.sleepIsOff
        next.check(now: start + .seconds(115))

        #expect(before)
        #expect(!mac.sleepIsOff)
        #expect(mac.sleeps == 0)
        #expect(names.isEmpty)
    }

    @Test func aNewStartOfTheHelperGoesOnWhenHavendAsksAgain() {
        _ = keeper().keepAwake(for: 501, hasExternalDisplay: false, now: start)

        let next = keeper(after: 5)
        let isAwake = next.keepAwake(for: 501, hasExternalDisplay: false, now: start + .seconds(8))
        next.check(now: start + .seconds(22))

        #expect(isAwake)
        #expect(mac.sleepIsOff)
        #expect(mac.changes == [true])
    }

    @Test func theEndOfTheHelperTurnsTheSettingOffAndDoesNotPutTheMacToSleep() {
        let keeper = keeper()
        _ = keeper.keepAwake(for: 501, hasExternalDisplay: false, now: start)
        mac.lidIsClosed = true

        let isDone = keeper.stop(now: start + .seconds(1))

        #expect(isDone)
        #expect(!mac.sleepIsOff)
        #expect(mac.sleeps == 0)
        #expect(names.isEmpty)
    }

    @Test func aSettingThatMacOSDoesNotTakeBackGetsANewTry() {
        let keeper = keeper()
        _ = keeper.keepAwake(for: 501, hasExternalDisplay: false, now: start)
        mac.takesTheSetting = false

        let isDone = keeper.letGo(for: 501, hasExternalDisplay: false, now: start + .seconds(1))
        let namesAfterTheFailure = names
        mac.takesTheSetting = true
        keeper.check(now: start + .seconds(2))

        #expect(!isDone)
        #expect(namesAfterTheFailure == [Self.haven])
        #expect(!mac.sleepIsOff)
        #expect(names.isEmpty)
    }

    @Test func aMacThatDoesNotTakeTheSettingIsNotAwake() {
        mac.takesTheSetting = false

        #expect(!keeper().keepAwake(for: 501, hasExternalDisplay: false, now: start))
    }
}
