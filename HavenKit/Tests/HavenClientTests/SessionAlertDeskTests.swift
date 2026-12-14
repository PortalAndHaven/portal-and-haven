import Foundation
import Testing
@testable import HavenClient
@testable import HavenCore
@testable import HavenLink

struct SessionAlertDeskTests {
    private typealias Action = SessionAlertDesk.Action

    private let start = ContinuousClock.now
    private let first = SessionID("abcdefgh")!
    private let second = SessionID("bcdefghj")!
    private let both: Set<SessionNote.Kind> = [.needsInput, .done]

    private func follow(
        _ desk: inout SessionAlertDesk,
        _ kinds: [SessionID: SessionNote.Kind],
        load: Int = 1,
        lookedAt: SessionID? = nil,
        wanted: Set<SessionNote.Kind>? = nil,
        after seconds: Int
    ) -> [Action] {
        desk.follow(kinds: kinds, load: load, lookedAt: lookedAt, wanted: wanted ?? both, now: start + .seconds(seconds))
    }

    private func deskThatKnowsTheSessions(_ kinds: [SessionID: SessionNote.Kind] = [:]) -> SessionAlertDesk {
        var desk = SessionAlertDesk()
        _ = follow(&desk, kinds, after: 0)
        return desk
    }

    private func deskWithAShownNotification() -> SessionAlertDesk {
        var desk = deskThatKnowsTheSessions()
        _ = follow(&desk, [first: .needsInput], after: 0)
        _ = follow(&desk, [first: .needsInput], after: 5)
        return desk
    }

    // MARK: - A new notification

    @Test func aSessionThatStartsToWaitForTheUserGetsANotificationAfterFiveSeconds() {
        var desk = deskThatKnowsTheSessions()

        let atTheChange = follow(&desk, [first: .needsInput], after: 0)
        let tooEarly = follow(&desk, [first: .needsInput], after: 4)
        let inTime = follow(&desk, [first: .needsInput], after: 5)
        let later = follow(&desk, [first: .needsInput], after: 6)

        #expect(atTheChange.isEmpty)
        #expect(tooEarly.isEmpty)
        #expect(inTime == [.show(first, .needsInput)])
        #expect(later.isEmpty)
    }

    @Test func aSessionThatIsDoneGetsANotificationOfThatKind() {
        var desk = deskThatKnowsTheSessions()

        _ = follow(&desk, [first: .done], after: 0)
        let actions = follow(&desk, [first: .done], after: 5)

        #expect(actions == [.show(first, .done)])
    }

    @Test func theNextDeadlineIsTheEndOfTheEarliestWait() {
        var desk = deskThatKnowsTheSessions()
        #expect(desk.nextDeadline == nil)

        _ = follow(&desk, [first: .needsInput], after: 1)
        _ = follow(&desk, [first: .needsInput, second: .done], after: 3)
        #expect(desk.nextDeadline == start + .seconds(6))

        _ = follow(&desk, [first: .needsInput, second: .done], after: 6)
        #expect(desk.nextDeadline == start + .seconds(8))

        _ = follow(&desk, [first: .needsInput, second: .done], after: 8)
        #expect(desk.nextDeadline == nil)
    }

    @Test func twoSessionsThatChangeTogetherGetTheirNotificationsInAFixedOrder() {
        var desk = deskThatKnowsTheSessions()

        _ = follow(&desk, [second: .done, first: .needsInput], after: 0)
        let actions = follow(&desk, [second: .done, first: .needsInput], after: 5)

        #expect(actions == [.show(first, .needsInput), .show(second, .done)])
    }

    // MARK: - No notification

    @Test func aStateThatASessionAlreadyHasAtTheFirstSessionsGivesNoNotification() {
        var desk = SessionAlertDesk()

        let atTheStart = follow(&desk, [first: .needsInput], after: 0)
        let later = follow(&desk, [first: .needsInput], after: 10)

        #expect(atTheStart.isEmpty)
        #expect(later.isEmpty)
        #expect(desk.nextDeadline == nil)
    }

    @Test func theSessionThatTheUserLooksAtGetsNoNotification() {
        var desk = deskThatKnowsTheSessions()

        _ = follow(&desk, [first: .needsInput], lookedAt: first, after: 0)
        let whileTheUserLooks = follow(&desk, [first: .needsInput], lookedAt: first, after: 5)
        let afterTheUserLeft = follow(&desk, [first: .needsInput], after: 20)

        #expect(whileTheUserLooks.isEmpty)
        #expect(afterTheUserLeft.isEmpty)
    }

    @Test func aLookAtTheSessionDuringTheWaitStopsTheNotification() {
        var desk = deskThatKnowsTheSessions()

        _ = follow(&desk, [first: .needsInput], after: 0)
        _ = follow(&desk, [first: .needsInput], lookedAt: first, after: 2)
        let atTheEndOfTheWait = follow(&desk, [first: .needsInput], after: 5)

        #expect(atTheEndOfTheWait.isEmpty)
        #expect(desk.nextDeadline == nil)
    }

    @Test func aLookAtADifferentSessionDoesNotStopTheNotification() {
        var desk = deskThatKnowsTheSessions()

        _ = follow(&desk, [first: .needsInput], lookedAt: second, after: 0)
        let actions = follow(&desk, [first: .needsInput], lookedAt: second, after: 5)

        #expect(actions == [.show(first, .needsInput)])
    }

    @Test func aSessionThatLeavesItsStateDuringTheWaitGetsNoNotification() {
        var desk = deskThatKnowsTheSessions()

        _ = follow(&desk, [first: .needsInput], after: 0)
        _ = follow(&desk, [:], after: 3)
        let actions = follow(&desk, [:], after: 5)

        #expect(actions.isEmpty)
        #expect(desk.nextDeadline == nil)
    }

    @Test func aStateThatTheUserDoesNotWantGivesNoNotification() {
        var desk = deskThatKnowsTheSessions()

        _ = follow(&desk, [first: .done, second: .needsInput], wanted: [.needsInput], after: 0)
        let actions = follow(&desk, [first: .done, second: .needsInput], wanted: [.needsInput], after: 5)

        #expect(actions == [.show(second, .needsInput)])
    }

    @Test func aStateThatTheUserWantsLaterGivesNoNotificationForTheWaitThatStartedBefore() {
        var desk = deskThatKnowsTheSessions()

        _ = follow(&desk, [first: .done], wanted: [.needsInput], after: 0)
        let actions = follow(&desk, [first: .done], wanted: [.needsInput, .done], after: 10)

        #expect(actions.isEmpty)
    }

    // MARK: - A notification goes away

    @Test func aNotificationGoesAwayWhenItsSessionLeavesTheState() {
        var desk = deskWithAShownNotification()

        let actions = follow(&desk, [:], after: 9)
        let later = follow(&desk, [:], after: 10)

        #expect(actions == [.takeBack(first)])
        #expect(later.isEmpty)
    }

    @Test func aNotificationGoesAwayWhenTheUserLooksAtItsSession() {
        var desk = deskWithAShownNotification()

        let actions = follow(&desk, [first: .needsInput], lookedAt: first, after: 9)
        let afterTheUserLeft = follow(&desk, [first: .needsInput], after: 20)

        #expect(actions == [.takeBack(first)])
        #expect(afterTheUserLeft.isEmpty)
    }

    @Test func aSessionThatGoesFromOneStateToTheOtherLosesItsNotificationAndGetsANewOne() {
        var desk = deskWithAShownNotification()

        let atTheChange = follow(&desk, [first: .done], after: 9)
        let afterTheWait = follow(&desk, [first: .done], after: 14)

        #expect(atTheChange == [.takeBack(first)])
        #expect(afterTheWait == [.show(first, .done)])
    }

    @Test func aSessionThatWaitsAgainGetsASecondNotification() {
        var desk = deskWithAShownNotification()

        _ = follow(&desk, [:], after: 9)
        _ = follow(&desk, [first: .needsInput], after: 30)
        let actions = follow(&desk, [first: .needsInput], after: 35)

        #expect(actions == [.show(first, .needsInput)])
    }

    @Test func aNotificationGoesAwayWhenTheUserWantsItsKindNoMore() {
        var desk = deskWithAShownNotification()

        let actions = follow(&desk, [first: .needsInput], wanted: [.done], after: 9)

        #expect(actions == [.takeBack(first)])
    }

    @Test func aWaitStopsWhenTheUserWantsItsKindNoMore() {
        var desk = deskThatKnowsTheSessions()

        _ = follow(&desk, [first: .needsInput], after: 0)
        _ = follow(&desk, [first: .needsInput], wanted: [.done], after: 2)
        let actions = follow(&desk, [first: .needsInput], after: 5)

        #expect(actions.isEmpty)
    }

    // MARK: - A new connection

    @Test func aChangeThatCameWithANewConnectionGivesNoNotification() {
        var desk = deskThatKnowsTheSessions()

        let atTheLoad = follow(&desk, [first: .needsInput], load: 2, after: 0)
        let later = follow(&desk, [first: .needsInput], load: 2, after: 10)

        #expect(atTheLoad.isEmpty)
        #expect(later.isEmpty)
    }

    @Test func aNewConnectionStopsAWait() {
        var desk = deskThatKnowsTheSessions()

        _ = follow(&desk, [first: .needsInput], after: 0)
        _ = follow(&desk, [first: .needsInput], load: 2, after: 2)
        let actions = follow(&desk, [first: .needsInput], load: 2, after: 5)

        #expect(actions.isEmpty)
        #expect(desk.nextDeadline == nil)
    }

    @Test func aNotificationStaysThroughANewConnectionWhileItsSessionKeepsTheState() {
        var desk = deskWithAShownNotification()

        let atTheLoad = follow(&desk, [first: .needsInput], load: 2, after: 9)
        let afterTheState = follow(&desk, [:], load: 2, after: 12)

        #expect(atTheLoad.isEmpty)
        #expect(afterTheState == [.takeBack(first)])
    }

    @Test func aNotificationGoesAwayWhenItsSessionHasADifferentStateAfterANewConnection() {
        var desk = deskWithAShownNotification()

        let actions = follow(&desk, [first: .done], load: 2, after: 9)
        let later = follow(&desk, [first: .done], load: 2, after: 20)

        #expect(actions == [.takeBack(first)])
        #expect(later.isEmpty)
    }

    @Test func aChangeAfterTheSessionsOfANewConnectionGivesANotificationAgain() {
        var desk = deskThatKnowsTheSessions()

        _ = follow(&desk, [:], load: 2, after: 0)
        _ = follow(&desk, [first: .needsInput], load: 2, after: 1)
        let actions = follow(&desk, [first: .needsInput], load: 2, after: 6)

        #expect(actions == [.show(first, .needsInput)])
    }

    // MARK: - Notifications of an earlier run

    @Test func aNotificationOfAnEarlierRunStaysWhileItsSessionHasTheSameState() {
        var desk = SessionAlertDesk()
        desk.adopt([first: .needsInput])

        let atTheStart = follow(&desk, [first: .needsInput], after: 0)
        let whenTheUserLooks = follow(&desk, [first: .needsInput], lookedAt: first, after: 3)

        #expect(atTheStart.isEmpty)
        #expect(whenTheUserLooks == [.takeBack(first)])
    }

    @Test func aNotificationOfAnEarlierRunGoesAwayWhenItsSessionHasADifferentStateNow() {
        var desk = SessionAlertDesk()
        desk.adopt([first: .needsInput, second: .done])

        let actions = follow(&desk, [second: .needsInput], after: 0)

        #expect(actions == [.takeBack(first), .takeBack(second)])
    }

    @Test func theDeskAdoptsNothingAfterItsFirstSessions() {
        var desk = deskThatKnowsTheSessions()
        desk.adopt([first: .needsInput])

        let actions = follow(&desk, [:], after: 1)

        #expect(actions.isEmpty)
    }
}
