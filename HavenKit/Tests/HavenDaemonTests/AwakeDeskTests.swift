import Foundation
import Testing
@testable import HavenDaemon
@testable import HavenLink

struct AwakeDeskTests {
    private let start = ContinuousClock.now
    private let always = AwakeDesk.Wish(isAwake: true, withLidClosed: true)

    private func decide(
        _ desk: inout AwakeDesk,
        _ wish: AwakeDesk.Wish,
        _ power: MacPower,
        lidIsHeld: Bool = true,
        warningIsOut: Bool = false,
        after seconds: Double = 0
    ) -> AwakeDesk.Decision {
        desk.decide(wish, power: power, lidIsHeld: lidIsHeld, warningIsOut: warningIsOut, now: start + .seconds(seconds))
    }

    private func macBook(closed: Bool = false, charger: Bool = false, battery: Int = 80, heat: MacPower.Heat = .normal, display: Bool = false) -> MacPower {
        MacPower(hasLid: true, lidIsClosed: closed, isOnCharger: charger, battery: battery, heat: heat, hasExternalDisplay: display)
    }

    @Test func aClosedMacBookStaysAwakeOnBatteryWithNoDisplay() {
        var desk = AwakeDesk()

        let open = decide(&desk, always, macBook())
        let closed = decide(&desk, always, macBook(closed: true), after: 1)

        #expect(open.holdsLid)
        #expect(closed.holdsLid)
        #expect(closed.staysAwake)
        #expect(closed.limit == nil)
        #expect(closed.newWarning == nil)
    }

    @Test func theLidIsNotHeldWithoutTheSwitchOrWithoutALid() {
        var desk = AwakeDesk()

        let withoutTheSwitch = decide(&desk, .init(isAwake: true, withLidClosed: false), macBook())
        let withoutALid = decide(&desk, always, MacPower())
        let whileNothingIsBusy = decide(&desk, .init(isAwake: false, withLidClosed: true), macBook())

        #expect(withoutTheSwitch.staysAwake)
        #expect(!withoutTheSwitch.holdsLid)
        #expect(withoutALid.staysAwake)
        #expect(!withoutALid.holdsLid)
        #expect(!whileNothingIsBusy.staysAwake)
        #expect(!whileNothingIsBusy.holdsLid)
    }

    @Test(arguments: [(20, nil), (19, AwakeLimit.batteryLow)])
    func theBatteryHasALimit(percentage: Int, limit: AwakeLimit?) {
        var desk = AwakeDesk()

        let onBattery = decide(&desk, always, macBook(battery: percentage))
        let onACharger = decide(&desk, always, macBook(charger: true, battery: percentage))

        #expect(onBattery.limit == limit)
        #expect(onBattery.holdsLid == (limit == nil))
        #expect(onACharger.limit == nil)
        #expect(onACharger.holdsLid)
    }

    @Test(arguments: [(MacPower.Heat.fair, false, false), (.serious, true, false), (.critical, true, true)])
    func aMacOnAChargerMayGetHotter(heat: MacPower.Heat, sleepsOnBattery: Bool, sleepsOnACharger: Bool) {
        var onBattery = AwakeDesk()
        var onACharger = AwakeDesk()

        #expect((decide(&onBattery, always, macBook(heat: heat)).limit == .tooHot) == sleepsOnBattery)
        #expect((decide(&onACharger, always, macBook(charger: true, heat: heat)).limit == .tooHot) == sleepsOnACharger)
    }

    @Test func aHotMacStaysLimitedUntilItCooledDown() {
        var desk = AwakeDesk()
        _ = decide(&desk, always, macBook(charger: true, heat: .critical))

        let alittleCooler = decide(&desk, always, macBook(charger: true, heat: .serious), after: 1)
        let cool = decide(&desk, always, macBook(charger: true, heat: .fair), after: 2)

        #expect(alittleCooler.limit == .tooHot)
        #expect(cool.limit == nil)
        #expect(cool.holdsLid)
    }

    @Test func aClosedMacWarnsOneTimeAndWaitsForTheWarningBeforeItSleeps() {
        var desk = AwakeDesk()
        let low = macBook(closed: true, battery: 19)
        _ = decide(&desk, always, macBook(closed: true))

        let first = decide(&desk, always, low, after: 1)
        let waiting = decide(&desk, always, low, after: 10)
        let out = decide(&desk, always, low, warningIsOut: true, after: 11)
        let later = decide(&desk, always, low, warningIsOut: true, after: 30)

        #expect(first.newWarning == .batteryLow)
        #expect(first.holdsLid)
        #expect(first.goesToSleep)
        #expect(waiting.newWarning == nil)
        #expect(waiting.holdsLid)
        #expect(waiting.staysAwake)
        #expect(!out.holdsLid)
        #expect(!out.staysAwake)
        #expect(later.newWarning == nil)
        #expect(later.goesToSleep)
    }

    @Test func aWarningThatNeverArrivesHoldsTheMacForTwentySeconds() {
        var desk = AwakeDesk()
        let hot = macBook(closed: true, heat: .serious)
        _ = decide(&desk, always, macBook(closed: true))
        _ = decide(&desk, always, hot, after: 1)

        #expect(decide(&desk, always, hot, after: 20.9).holdsLid)
        #expect(!decide(&desk, always, hot, after: 21).holdsLid)
    }

    @Test func aWarningThatIsOutAtOnceStillLeavesAMomentForPortalOnADifferentMac() {
        var desk = AwakeDesk()
        let low = macBook(closed: true, battery: 5)
        _ = decide(&desk, always, macBook(closed: true))

        #expect(decide(&desk, always, low, warningIsOut: true, after: 1).holdsLid)
        #expect(decide(&desk, always, low, warningIsOut: true, after: 2.5).holdsLid)
        #expect(!decide(&desk, always, low, warningIsOut: true, after: 3).holdsLid)
    }

    @Test func anOpenMacGivesNoWarning() {
        var desk = AwakeDesk()
        _ = decide(&desk, always, macBook())

        let low = decide(&desk, always, macBook(battery: 10), after: 1)

        #expect(low.limit == .batteryLow)
        #expect(low.newWarning == nil)
        #expect(!low.goesToSleep)
        #expect(!low.holdsLid)
        #expect(low.staysAwake)
    }

    @Test func theChargerOrAnOpenLidEndsTheWarning() {
        var charged = AwakeDesk()
        var opened = AwakeDesk()
        let low = macBook(closed: true, battery: 10)
        for desk in 0..<2 {
            if desk == 0 {
                _ = decide(&charged, always, macBook(closed: true))
                _ = decide(&charged, always, low, after: 1)
            } else {
                _ = decide(&opened, always, macBook(closed: true))
                _ = decide(&opened, always, low, after: 1)
            }
        }

        let onACharger = decide(&charged, always, macBook(closed: true, charger: true, battery: 10), after: 2)
        let withTheLidOpen = decide(&opened, always, macBook(battery: 10), after: 2)

        #expect(onACharger.warningIsOver)
        #expect(onACharger.holdsLid)
        #expect(!onACharger.goesToSleep)
        #expect(withTheLidOpen.warningIsOver)
        #expect(!withTheLidOpen.holdsLid)
        #expect(!withTheLidOpen.goesToSleep)
    }

    @Test func aMacThatIsUsedWithAnExternalDisplayGivesNoWarning() {
        var desk = AwakeDesk()
        _ = decide(&desk, always, macBook(closed: true, charger: true, display: true))

        let tooHot = decide(&desk, always, macBook(closed: true, charger: true, heat: .critical, display: true), after: 1)

        #expect(tooHot.limit == .tooHot)
        #expect(!tooHot.holdsLid)
        #expect(!tooHot.goesToSleep)
        #expect(tooHot.newWarning == nil)
    }

    @Test func aMacWithALowBatteryWarnsWhenItLeavesItsDesk() {
        var desk = AwakeDesk()
        _ = decide(&desk, always, macBook(closed: true, charger: true, battery: 10, display: true))

        let onTheWay = decide(&desk, always, macBook(closed: true, battery: 10), after: 1)

        #expect(onTheWay.newWarning == .batteryLow)
        #expect(onTheWay.holdsLid)
        #expect(onTheWay.goesToSleep)
    }

    @Test func aMacWithoutTheApprovalOfTheUserGivesNoWarning() {
        var desk = AwakeDesk()
        _ = decide(&desk, always, macBook(closed: true), lidIsHeld: false)

        let low = decide(&desk, always, macBook(closed: true, battery: 10), lidIsHeld: false, after: 1)

        #expect(low.limit == .batteryLow)
        #expect(low.newWarning == nil)
        #expect(!low.goesToSleep)
        #expect(!low.holdsLid)
    }

    @Test func anExternalDisplayAloneDoesNotStartAHold() {
        var desk = AwakeDesk()

        let docked = decide(&desk, .init(isAwake: true, withLidClosed: false), macBook(closed: true, charger: true, display: true))

        #expect(docked.staysAwake)
        #expect(!docked.holdsLid)
    }

    @Test func aClosedMacSleepsWithNoWarningWhenNoSessionIsBusyAnymore() {
        var desk = AwakeDesk()
        _ = decide(&desk, always, macBook(closed: true))

        let idle = decide(&desk, .init(isAwake: false, withLidClosed: true), macBook(closed: true), after: 1)

        #expect(!idle.holdsLid)
        #expect(!idle.goesToSleep)
        #expect(idle.newWarning == nil)
    }

    @Test func theLevelsOfMacOSHaveAHeat() {
        #expect((0...4).map { MacPower.Heat(pressure: $0) } == [.normal, .fair, .serious, .critical, .critical])
    }
}

struct PauseAfterWorkTests {
    private let start = ContinuousClock.now

    @Test func theMacStaysAwakeForSomeMinutesAfterTheLastCommand() {
        var pause = PauseAfterWork()

        let atTheStart = pause.keepsAwake(false, .whileBusy, now: start)
        let duringACommand = pause.keepsAwake(true, .whileBusy, now: start + .seconds(1))
        let soonAfterIt = pause.keepsAwake(false, .whileBusy, now: start + .seconds(300))
        let later = pause.keepsAwake(false, .whileBusy, now: start + .seconds(301))

        #expect(!atTheStart)
        #expect(duringACommand)
        #expect(soonAfterIt)
        #expect(!later)
    }

    @Test func aNewChoiceOfTheUserCountsAtOnce() {
        var pause = PauseAfterWork()
        _ = pause.keepsAwake(true, .whileBusy, now: start)

        let never = pause.keepsAwake(false, .never, now: start + .seconds(1))
        let always = pause.keepsAwake(true, .always, now: start + .seconds(2))
        let busyAgain = pause.keepsAwake(false, .whileBusy, now: start + .seconds(3))

        #expect(!never)
        #expect(always)
        #expect(!busyAgain)
    }
}
