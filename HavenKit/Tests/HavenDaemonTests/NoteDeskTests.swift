import Foundation
import Testing
@testable import HavenCore
@testable import HavenDaemon
@testable import HavenLink
@testable import HavenWire

struct NoteDeskTests {
    private let start = ContinuousClock.now
    private let date = Date(timeIntervalSince1970: 1_800_000_000)
    private let haven = HavenInfo(id: UUID(), name: "MacBook Pro")
    private let first = SessionID("abcdefgh")!
    private let second = SessionID("bcdefghj")!

    private func session(_ id: SessionID, _ kind: SessionNote.Kind?, isShown: Bool = false, name: String? = "TT-412 payment retry") -> NotedSession {
        NotedSession(id: id, kind: kind, isShown: isShown, name: name, project: "Acme Booking API")
    }

    private func requests(_ desk: inout NoteDesk, after seconds: Int) -> [NoteRequest] {
        [desk.request(now: start + .seconds(seconds), date: date, haven: haven)].compactMap { $0 }
    }

    private func answer(_ desk: inout NoteDesk, _ request: NoteRequest?, _ result: NoteAnswer.Result, after seconds: Int) {
        guard let request else {
            return
        }
        desk.take(NoteAnswer(request: request.request, result: result), now: start + .seconds(seconds))
    }

    private func deskWithAnApp(sessions: [NotedSession] = []) -> NoteDesk {
        var desk = NoteDesk(isOn: true, sessions: sessions)
        desk.writerConnected()
        let clean = requests(&desk, after: 0)
        answer(&desk, clean.first, .deleted, after: 0)
        return desk
    }

    private func deskWithAWrittenNote() -> (desk: NoteDesk, note: SessionNote?) {
        var desk = deskWithAnApp(sessions: [session(first, nil)])
        desk.follow(session(first, .needsInput), now: start)
        let write = requests(&desk, after: 5).first
        answer(&desk, write, .written, after: 6)
        return (desk, write?.note)
    }

    // MARK: - A new note

    @Test func aSessionThatStartsToWaitForTheUserGetsANoteAfterFiveSeconds() {
        var desk = deskWithAnApp(sessions: [session(first, nil)])

        desk.follow(session(first, .needsInput), now: start)
        let tooEarly = requests(&desk, after: 4)
        let inTime = requests(&desk, after: 5)
        let later = requests(&desk, after: 6)

        #expect(tooEarly.isEmpty)
        #expect(inTime.map(\.action) == [.write])
        #expect(inTime.first?.note?.session == first)
        #expect(inTime.first?.note?.kind == .needsInput)
        #expect(later.isEmpty)
    }

    @Test func aNoteHasTheNamesOfTheHavenTheSessionAndTheProject() {
        var desk = deskWithAnApp()

        desk.follow(session(first, .done), now: start)
        let note = requests(&desk, after: 5).first?.note

        #expect(note?.haven == haven)
        #expect(note?.session == first)
        #expect(note?.sessionName == "TT-412 payment retry")
        #expect(note?.project == "Acme Booking API")
        #expect(note?.kind == .done)
        #expect(note?.time == date)
    }

    @Test func aNoteHasTheProgramOfTheSession() {
        var desk = deskWithAnApp()
        var session = session(first, .needsInput, name: nil)
        session.program = "Claude Code"

        desk.follow(session, now: start)
        let note = requests(&desk, after: 5).first?.note

        #expect(note?.sessionName == nil)
        #expect(note?.program == "Claude Code")
        #expect(note?.shownName == "Claude Code")
    }

    @Test func aNoteHasTheNameThatTheSessionHasAtTheEndOfTheWait() {
        var desk = deskWithAnApp()

        desk.follow(session(first, .needsInput, name: nil), now: start)
        desk.follow(session(first, .needsInput, name: "TT-398 refund emails"), now: start + .seconds(2))
        let note = requests(&desk, after: 5).first?.note

        #expect(note?.sessionName == "TT-398 refund emails")
    }

    @Test func aSessionThatAWindowShowsGetsNoNote() {
        var desk = deskWithAnApp()

        desk.follow(session(first, .needsInput, isShown: true), now: start)
        desk.follow(session(first, .needsInput, isShown: false), now: start + .seconds(1))
        let afterTheWait = requests(&desk, after: 10)

        #expect(afterTheWait.isEmpty)
        #expect(desk.nextDeadline == nil)
    }

    @Test func aWindowThatOpensDuringTheWaitStopsTheNote() {
        var desk = deskWithAnApp()

        desk.follow(session(first, .needsInput), now: start)
        desk.follow(session(first, .needsInput, isShown: true), now: start + .seconds(3))
        desk.follow(session(first, .needsInput, isShown: false), now: start + .seconds(4))
        let afterTheWait = requests(&desk, after: 10)

        #expect(afterTheWait.isEmpty)
    }

    // MARK: - The user left the Mac while a window shows the session

    // As the daemon does it: the window does not count anymore, and then the user left.
    private func leave(_ desk: inout NoteDesk, _ kind: SessionNote.Kind, lastUse: Int, after seconds: Int) {
        desk.follow(session(first, kind), now: start + .seconds(seconds))
        desk.userLeft(first, lastUse: start + .seconds(lastUse), now: start + .seconds(seconds))
    }

    private func comeBack(_ desk: inout NoteDesk, _ kind: SessionNote.Kind, windowIsOpen: Bool = true, after seconds: Int) {
        desk.follow(session(first, kind, isShown: windowIsOpen), now: start + .seconds(seconds))
        desk.userIsBack(first)
    }

    @Test(arguments: [SessionNote.Kind.needsInput, .done])
    func aSessionGetsItsNoteWhenNobodyUsedTheMacSinceItStopped(_ kind: SessionNote.Kind) {
        var desk = deskWithAnApp()

        desk.follow(session(first, kind, isShown: true), now: start)
        leave(&desk, kind, lastUse: -10, after: 110)
        let tooEarly = requests(&desk, after: 114)
        let inTime = requests(&desk, after: 115)

        #expect(tooEarly.isEmpty)
        #expect(inTime.map(\.note?.kind) == [kind])
    }

    @Test func aQuestionThatTheUserLeftGetsANoteAndADoneSessionGetsNone() {
        var question = deskWithAnApp()
        var done = deskWithAnApp()

        question.follow(session(first, .needsInput, isShown: true), now: start)
        leave(&question, .needsInput, lastUse: 60, after: 60)
        done.follow(session(first, .done, isShown: true), now: start)
        leave(&done, .done, lastUse: 60, after: 60)
        let ofTheQuestion = requests(&question, after: 70)
        let ofTheDoneSession = requests(&done, after: 70)

        #expect(ofTheQuestion.map(\.note?.kind) == [.needsInput])
        #expect(ofTheDoneSession.isEmpty)
    }

    @Test func aPortalThatLocksItselfAndClosesItsWindowFirstStillGivesTheNote() {
        var desk = deskWithAnApp()

        desk.follow(session(first, .needsInput, isShown: true), now: start)
        desk.follow(session(first, .needsInput), now: start + .seconds(60))
        leave(&desk, .needsInput, lastUse: 60, after: 61)
        let inTime = requests(&desk, after: 66)

        #expect(inTime.map(\.action) == [.write])
    }

    @Test func aWindowOfADifferentDeviceStillShowsTheSession() {
        var desk = deskWithAnApp()

        desk.follow(session(first, .needsInput, isShown: true), now: start)
        desk.userLeft(first, lastUse: start, now: start + .seconds(60))
        let afterTheWait = requests(&desk, after: 70)

        #expect(afterTheWait.isEmpty)
    }

    @Test(arguments: [true, false])
    func aUserWhoComesBackDuringTheWaitGetsNoNote(_ windowIsOpen: Bool) {
        var desk = deskWithAnApp()

        desk.follow(session(first, .needsInput, isShown: true), now: start)
        leave(&desk, .needsInput, lastUse: 60, after: 60)
        comeBack(&desk, .needsInput, windowIsOpen: windowIsOpen, after: 63)
        let afterTheWait = requests(&desk, after: 70)

        #expect(afterTheWait.isEmpty)
    }

    @Test func aUserWhoComesBackDoesNotStopTheNoteOfASessionWithNoWindow() {
        var desk = deskWithAnApp()

        desk.follow(session(first, .needsInput), now: start)
        comeBack(&desk, .needsInput, windowIsOpen: false, after: 2)
        let inTime = requests(&desk, after: 5)

        #expect(inTime.map(\.action) == [.write])
    }

    @Test func aUserWhoLeavesAgainGetsNoSecondNoteForTheSameQuestion() {
        var desk = deskWithAnApp()

        desk.follow(session(first, .needsInput, isShown: true), now: start)
        leave(&desk, .needsInput, lastUse: 60, after: 60)
        let write = requests(&desk, after: 65)
        answer(&desk, write.first, .written, after: 66)
        comeBack(&desk, .needsInput, after: 100)
        leave(&desk, .needsInput, lastUse: 200, after: 200)
        let later = requests(&desk, after: 210)

        #expect(write.map(\.action) == [.write])
        #expect(later.isEmpty)
    }

    @Test func aNewQuestionAfterTheFirstOneGetsItsOwnNote() {
        var desk = deskWithAnApp()

        desk.follow(session(first, .needsInput, isShown: true), now: start)
        leave(&desk, .needsInput, lastUse: 0, after: 1)
        answer(&desk, requests(&desk, after: 6).first, .written, after: 7)
        desk.follow(session(first, nil), now: start + .seconds(20))
        answer(&desk, requests(&desk, after: 21).first, .deleted, after: 22)
        desk.follow(session(first, .needsInput), now: start + .seconds(30))
        let second = requests(&desk, after: 35)

        #expect(second.map(\.action) == [.write])
    }

    @Test func aSessionThatAlreadyWaitedAtTheStartOfHavenGetsNoNoteWhenTheUserLeaves() {
        var desk = deskWithAnApp(sessions: [session(first, .needsInput, isShown: true)])

        leave(&desk, .needsInput, lastUse: 60, after: 60)
        let afterTheWait = requests(&desk, after: 70)

        #expect(afterTheWait.isEmpty)
    }

    @Test func withTheSwitchOffAUserWhoLeavesGetsNoNote() {
        var desk = deskWithAnApp()

        desk.follow(session(first, .needsInput, isShown: true), now: start)
        desk.setSwitch(false)
        leave(&desk, .needsInput, lastUse: 60, after: 60)
        let afterTheWait = requests(&desk, after: 70)

        #expect(afterTheWait.isEmpty)
    }

    @Test func aSessionThatWorksAgainDuringTheWaitGetsNoNote() {
        var desk = deskWithAnApp()

        desk.follow(session(first, .needsInput), now: start)
        desk.follow(session(first, nil), now: start + .seconds(3))
        let afterTheWait = requests(&desk, after: 10)

        #expect(afterTheWait.isEmpty)
    }

    @Test func aSessionThatEndsDuringTheWaitGetsNoNote() {
        var desk = deskWithAnApp()

        desk.follow(session(first, .done), now: start)
        desk.forget(first)
        let afterTheWait = requests(&desk, after: 10)

        #expect(afterTheWait.isEmpty)
    }

    @Test func aSessionThatAlreadyWaitsAtTheStartOfHavenGetsNoNote() {
        var desk = deskWithAnApp(sessions: [session(first, .needsInput)])

        desk.follow(session(first, .needsInput, name: "A new title"), now: start)
        let afterTheWait = requests(&desk, after: 10)

        #expect(afterTheWait.isEmpty)
    }

    @Test func eachSessionHasItsOwnWait() {
        var desk = deskWithAnApp()

        desk.follow(session(first, .needsInput), now: start)
        desk.follow(session(second, .done), now: start + .seconds(3))
        let afterFive = requests(&desk, after: 5)
        answer(&desk, afterFive.first, .written, after: 6)
        let afterSeven = requests(&desk, after: 7)
        let afterEight = requests(&desk, after: 8)

        #expect(afterFive.compactMap(\.note?.session) == [first])
        #expect(afterSeven.isEmpty)
        #expect(afterEight.compactMap(\.note?.session) == [second])
    }

    @Test func theNextDeadlineIsTheEndOfTheWait() {
        var desk = deskWithAnApp()

        desk.follow(session(first, .needsInput), now: start + .seconds(2))

        #expect(desk.nextDeadline == start + .seconds(7))
    }

    // MARK: - The switch

    @Test func withTheSwitchOffASessionGetsNoNote() {
        var desk = NoteDesk(isOn: false)
        desk.writerConnected()
        answer(&desk, requests(&desk, after: 0).first, .deleted, after: 0)

        desk.follow(session(first, .needsInput), now: start)
        let afterTheWait = requests(&desk, after: 10)

        #expect(afterTheWait.isEmpty)
    }

    @Test func theSwitchThatGoesOffDuringTheWaitStopsTheNote() {
        var desk = deskWithAnApp()

        desk.follow(session(first, .needsInput), now: start)
        desk.setSwitch(false)
        desk.setSwitch(true)
        let afterTheWait = requests(&desk, after: 10)

        #expect(afterTheWait.isEmpty)
    }

    @Test func theSwitchThatGoesOffDeletesTheNotesThatExist() {
        let written = deskWithAWrittenNote()
        var desk = written.desk
        let note = written.note

        desk.setSwitch(false)
        let afterTheSwitch = requests(&desk, after: 7)

        #expect(afterTheSwitch == [.delete(request: afterTheSwitch.first?.request ?? 0, note?.id ?? UUID())])
    }

    // MARK: - The end of a note

    @Test func aSessionThatLeavesItsStateLosesItsNote() {
        let written = deskWithAWrittenNote()
        var desk = written.desk
        let note = written.note

        desk.follow(session(first, nil), now: start + .seconds(20))
        let afterTheChange = requests(&desk, after: 20)
        answer(&desk, afterTheChange.first, .deleted, after: 21)
        let later = requests(&desk, after: 60)

        #expect(afterTheChange.map(\.action) == [.delete])
        #expect(afterTheChange.first?.id == note?.id)
        #expect(later.isEmpty)
        #expect(desk.nextDeadline == nil)
    }

    @Test func anEndedSessionLosesItsNote() {
        let written = deskWithAWrittenNote()
        var desk = written.desk
        let note = written.note

        desk.forget(first)
        let afterTheEnd = requests(&desk, after: 20)

        #expect(afterTheEnd.map(\.action) == [.delete])
        #expect(afterTheEnd.first?.id == note?.id)
    }

    @Test func aWindowThatOpensLaterDoesNotDeleteTheNote() {
        var desk = deskWithAWrittenNote().desk

        desk.follow(session(first, .needsInput, isShown: true), now: start + .seconds(20))
        let afterTheWindow = requests(&desk, after: 20)

        #expect(afterTheWindow.isEmpty)
    }

    @Test func aNoteGoesAwayAfterADay() {
        let written = deskWithAWrittenNote()
        var desk = written.desk
        let note = written.note
        let day = 24 * 3600

        let beforeADay = requests(&desk, after: 5 + day - 1)
        let afterADay = requests(&desk, after: 5 + day)

        #expect(beforeADay.isEmpty)
        #expect(afterADay.map(\.action) == [.delete])
        #expect(afterADay.first?.id == note?.id)
    }

    @Test func aSessionThatStaysInItsStateForMoreThanADayGetsNoSecondNote() {
        var desk = deskWithAWrittenNote().desk
        let day = 24 * 3600
        answer(&desk, requests(&desk, after: 5 + day).first, .deleted, after: 5 + day)

        desk.follow(session(first, .needsInput, name: "A new title"), now: start + .seconds(day + 100))
        let later = requests(&desk, after: day + 200)

        #expect(later.isEmpty)
    }

    @Test func aSessionThatWaitsForTheUserAgainGetsANewNote() {
        let written = deskWithAWrittenNote()
        var desk = written.desk
        let note = written.note
        desk.follow(session(first, nil), now: start + .seconds(20))
        answer(&desk, requests(&desk, after: 20).first, .deleted, after: 21)

        desk.follow(session(first, .needsInput), now: start + .seconds(30))
        let second = requests(&desk, after: 35)

        #expect(second.map(\.action) == [.write])
        #expect(second.first?.note?.id != note?.id)
    }

    @Test func aSessionThatGoesFromInputRequiredToDoneGetsANoteForDone() {
        let written = deskWithAWrittenNote()
        var desk = written.desk
        let note = written.note

        desk.follow(session(first, .done), now: start + .seconds(20))
        let atTheChange = requests(&desk, after: 20)
        answer(&desk, atTheChange.first, .deleted, after: 21)
        let afterTheWait = requests(&desk, after: 25)

        #expect(atTheChange == [.delete(request: atTheChange.first?.request ?? 0, note?.id ?? UUID())])
        #expect(afterTheWait.map(\.action) == [.write])
        #expect(afterTheWait.first?.note?.kind == .done)
    }

    @Test func aNoteThatNeverWentToTheAppNeedsNoDelete() {
        var desk = NoteDesk(isOn: true)
        desk.follow(session(first, .needsInput), now: start)
        _ = requests(&desk, after: 5)

        desk.follow(session(first, nil), now: start + .seconds(8))
        desk.writerConnected()
        let withTheApp = requests(&desk, after: 9)

        #expect(withTheApp == [.keepOnly(request: withTheApp.first?.request ?? 0, [])])
    }

    @Test func aNoteThatLeftDuringItsWriteIsDeletedAfterTheAnswer() {
        var desk = deskWithAnApp()
        desk.follow(session(first, .needsInput), now: start)
        let write = requests(&desk, after: 5).first

        desk.follow(session(first, nil), now: start + .seconds(6))
        let duringTheWrite = requests(&desk, after: 6)
        answer(&desk, write, .written, after: 7)
        let afterTheAnswer = requests(&desk, after: 7)

        #expect(duringTheWrite.isEmpty)
        #expect(afterTheAnswer.map(\.action) == [.delete])
        #expect(afterTheAnswer.first?.id == write?.note?.id)
    }

    // MARK: - A note that iCloud does not get

    @Test func aNoteThatWaitedFifteenMinutesForTheAppIsDropped() {
        var desk = NoteDesk(isOn: true)
        desk.follow(session(first, .needsInput), now: start)
        _ = requests(&desk, after: 5)

        desk.writerConnected()
        let withTheApp = requests(&desk, after: 5 + 15 * 60)

        #expect(withTheApp == [.keepOnly(request: withTheApp.first?.request ?? 0, [])])
    }

    @Test func aNoteThatWaitedLessThanFifteenMinutesForTheAppGoesOut() {
        var desk = NoteDesk(isOn: true)
        desk.follow(session(first, .needsInput), now: start)
        _ = requests(&desk, after: 5)

        desk.writerConnected()
        let clean = requests(&desk, after: 5 + 15 * 60 - 1)
        answer(&desk, clean.first, .deleted, after: 5 + 15 * 60 - 1)
        let afterTheClean = requests(&desk, after: 5 + 15 * 60 - 1)

        #expect(clean.map(\.action) == [.keepOnly])
        #expect(afterTheClean.map(\.action) == [.write])
    }

    @Test func aNoteThatICloudDidNotTakeInFifteenMinutesIsNotWrittenAgain() {
        var desk = deskWithAnApp()
        desk.follow(session(first, .needsInput), now: start)
        let firstTry = requests(&desk, after: 5).first
        answer(&desk, firstTry, .noAccount, after: 6)
        answer(&desk, requests(&desk, after: 306).first, .noAccount, after: 307)
        answer(&desk, requests(&desk, after: 607).first, .noAccount, after: 608)

        let afterTheLimit = requests(&desk, after: 908)

        #expect(afterTheLimit.map(\.action) == [.delete])
        #expect(afterTheLimit.first?.id == firstTry?.note?.id)
    }

    @Test func aWrittenNoteStaysAfterFifteenMinutes() {
        var desk = deskWithAWrittenNote().desk

        let afterTheLimit = requests(&desk, after: 5 + 15 * 60)
        desk.follow(session(first, nil), now: start + .seconds(1000))
        let afterTheSessionWorksAgain = requests(&desk, after: 1000)

        #expect(afterTheLimit.isEmpty)
        #expect(afterTheSessionWorksAgain.map(\.action) == [.delete])
    }

    @Test func aWriteThatIsOpenAtTheLimitGetsItsAnswerFirst() {
        var desk = NoteDesk(isOn: true)
        desk.follow(session(first, .needsInput), now: start)
        _ = requests(&desk, after: 5)
        desk.writerConnected()
        answer(&desk, requests(&desk, after: 890).first, .deleted, after: 890)
        let write = requests(&desk, after: 890).first

        let atTheLimit = requests(&desk, after: 910)
        answer(&desk, write, .written, after: 911)
        let afterTheAnswer = requests(&desk, after: 912)
        desk.follow(session(first, nil), now: start + .seconds(920))
        let afterTheSessionWorksAgain = requests(&desk, after: 920)

        #expect(write?.action == .write)
        #expect(atTheLimit.isEmpty)
        #expect(afterTheAnswer.isEmpty)
        #expect(afterTheSessionWorksAgain.map(\.action) == [.delete])
    }

    @Test func aWriteWithNoAnswerAtTheLimitIsDroppedAndDeleted() {
        var desk = NoteDesk(isOn: true)
        desk.follow(session(first, .needsInput), now: start)
        _ = requests(&desk, after: 5)
        desk.writerConnected()
        answer(&desk, requests(&desk, after: 890).first, .deleted, after: 890)
        let write = requests(&desk, after: 890)

        let atTheTimeLimitOfTheAnswer = requests(&desk, after: 950)
        let afterTheRetryWait = requests(&desk, after: 980)

        #expect(write.map(\.action) == [.write])
        #expect(atTheTimeLimitOfTheAnswer.isEmpty)
        #expect(afterTheRetryWait.map(\.action) == [.delete])
        #expect(afterTheRetryWait.first?.id == write.first?.note?.id)
    }

    @Test func aSessionGetsNoSecondNoteForTheStateOfADroppedNote() {
        var desk = NoteDesk(isOn: true)
        desk.follow(session(first, .needsInput), now: start)
        _ = requests(&desk, after: 5)
        _ = requests(&desk, after: 905)
        desk.writerConnected()
        answer(&desk, requests(&desk, after: 906).first, .deleted, after: 906)

        desk.follow(session(first, .needsInput, name: "A new title"), now: start + .seconds(910))
        let sameState = requests(&desk, after: 920)
        desk.follow(session(first, nil), now: start + .seconds(930))
        desk.follow(session(first, .needsInput), now: start + .seconds(940))
        let newState = requests(&desk, after: 945)

        #expect(sameState.isEmpty)
        #expect(newState.map(\.action) == [.write])
    }

    @Test func theNextDeadlineOfANoteThatWaitsForTheAppIsTheLimit() {
        var desk = NoteDesk(isOn: true)
        desk.follow(session(first, .needsInput), now: start)

        _ = requests(&desk, after: 5)
        let whileTheNoteWaits = desk.nextDeadline
        _ = requests(&desk, after: 905)

        #expect(whileTheNoteWaits == start + .seconds(905))
        #expect(desk.nextDeadline == nil)
    }

    // MARK: - The Haven app

    @Test func withoutAnAppANoteWaitsForTheApp() {
        var desk = NoteDesk(isOn: true)
        desk.follow(session(first, .needsInput), now: start)
        let withoutAnApp = requests(&desk, after: 5)

        desk.writerConnected()
        let clean = requests(&desk, after: 60)
        answer(&desk, clean.first, .deleted, after: 60)
        let write = requests(&desk, after: 60)

        #expect(withoutAnApp.isEmpty)
        #expect(clean.map(\.action) == [.keepOnly])
        #expect(write.map(\.action) == [.write])
        #expect(clean.first?.kept == write.first.flatMap { $0.note.map { [$0.id] } })
    }

    @Test func aNewConnectionOfTheAppKeepsOnlyTheNotesThatHavenKnows() {
        let written = deskWithAWrittenNote()
        var desk = written.desk
        let note = written.note

        desk.writerLeft()
        desk.writerConnected()
        let afterTheConnection = requests(&desk, after: 30)

        #expect(afterTheConnection == [.keepOnly(request: afterTheConnection.first?.request ?? 0, [note?.id].compactMap { $0 })])
    }

    @Test func aCleanThatFailsIsAskedAgain() {
        var desk = NoteDesk(isOn: true)
        desk.writerConnected()
        let firstTry = requests(&desk, after: 0)

        answer(&desk, firstTry.first, .failed, after: 1)
        let tooEarly = requests(&desk, after: 30)
        let secondTry = requests(&desk, after: 31)

        #expect(tooEarly.isEmpty)
        #expect(secondTry.map(\.action) == [.keepOnly])
    }

    @Test func anAppThatLeavesDuringAWriteGivesTheSameNoteToTheNextApp() {
        var desk = deskWithAnApp()
        desk.follow(session(first, .needsInput), now: start)
        let firstWrite = requests(&desk, after: 5).first

        desk.writerLeft()
        desk.writerConnected()
        let clean = requests(&desk, after: 8)
        answer(&desk, clean.first, .deleted, after: 8)
        let withTheNextApp = requests(&desk, after: 8)

        #expect(clean.map(\.action) == [.keepOnly])
        #expect(clean.first?.kept == [firstWrite?.note?.id].compactMap { $0 })
        #expect(withTheNextApp.map(\.action) == [.write])
        #expect(withTheNextApp.first?.note == firstWrite?.note)
    }

    @Test func aWriteThatFailsIsTriedAgainAfterHalfAMinute() {
        var desk = deskWithAnApp()
        desk.follow(session(first, .needsInput), now: start)
        let firstTry = requests(&desk, after: 5).first

        answer(&desk, firstTry, .failed, after: 6)
        let tooEarly = requests(&desk, after: 35)
        let secondTry = requests(&desk, after: 36)

        #expect(tooEarly.isEmpty)
        #expect(secondTry.map(\.action) == [.write])
        #expect(secondTry.first?.note == firstTry?.note)
        #expect(secondTry.first?.request != firstTry?.request)
    }

    @Test func aMacWithoutAnICloudAccountIsAskedAgainAfterFiveMinutes() {
        var desk = deskWithAnApp()
        desk.follow(session(first, .needsInput), now: start)
        let firstTry = requests(&desk, after: 5).first

        answer(&desk, firstTry, .noAccount, after: 6)
        let tooEarly = requests(&desk, after: 305)
        let secondTry = requests(&desk, after: 306)

        #expect(tooEarly.isEmpty)
        #expect(secondTry.map(\.action) == [.write])
    }

    @Test func anAppThatGivesNoAnswerIsAskedAgain() {
        var desk = deskWithAnApp()
        desk.follow(session(first, .needsInput), now: start)
        let firstTry = requests(&desk, after: 5).first

        let duringTheWait = requests(&desk, after: 64)
        let atTheTimeLimit = requests(&desk, after: 65)
        let secondTry = requests(&desk, after: 95)

        #expect(duringTheWait.isEmpty)
        #expect(atTheTimeLimit.isEmpty)
        #expect(secondTry.map(\.action) == [.write])
        #expect(secondTry.first?.note == firstTry?.note)
    }

    @Test func anAnswerThatComesAfterItsTimeStillCounts() {
        var desk = deskWithAnApp()
        desk.follow(session(first, .needsInput), now: start)
        let firstTry = requests(&desk, after: 5).first
        _ = requests(&desk, after: 65)

        answer(&desk, firstTry, .written, after: 70)
        let afterTheRetryWait = requests(&desk, after: 95)
        desk.follow(session(first, nil), now: start + .seconds(100))
        let afterTheSessionWorksAgain = requests(&desk, after: 100)

        #expect(afterTheRetryWait.isEmpty)
        #expect(afterTheSessionWorksAgain.map(\.action) == [.delete])
    }

    @Test func anAnswerToARequestThatHavenAskedAgainChangesNothing() {
        var desk = deskWithAnApp()
        desk.follow(session(first, .needsInput), now: start)
        let firstTry = requests(&desk, after: 5).first
        _ = requests(&desk, after: 65)
        let secondTry = requests(&desk, after: 95)

        answer(&desk, firstTry, .failed, after: 96)
        let whileTheSecondTryIsOpen = requests(&desk, after: 130)
        answer(&desk, secondTry.first, .written, after: 131)
        let afterTheSecondAnswer = requests(&desk, after: 200)

        #expect(secondTry.map(\.action) == [.write])
        #expect(whileTheSecondTryIsOpen.isEmpty)
        #expect(afterTheSecondAnswer.isEmpty)
    }

    @Test func aCleanAnswerThatComesAfterItsTimeStillCounts() {
        var desk = NoteDesk(isOn: true)
        desk.writerConnected()
        let clean = requests(&desk, after: 0)
        _ = requests(&desk, after: 60)

        answer(&desk, clean.first, .deleted, after: 70)
        let afterTheRetryWait = requests(&desk, after: 90)

        #expect(afterTheRetryWait.isEmpty)
        #expect(desk.nextDeadline == nil)
    }

    @Test func havenAsksOneThingAtATimeAndEachRequestHasItsOwnAnswerTime() {
        var desk = deskWithAnApp()
        desk.follow(session(first, .needsInput), now: start)
        desk.follow(session(second, .needsInput), now: start + .seconds(1))

        let firstWrite = requests(&desk, after: 5)
        let duringTheFirstWrite = requests(&desk, after: 10)
        answer(&desk, firstWrite.first, .written, after: 45)
        let secondWrite = requests(&desk, after: 45)
        answer(&desk, secondWrite.first, .written, after: 85)
        let afterTheAnswers = requests(&desk, after: 200)

        #expect(firstWrite.compactMap(\.note?.session) == [first])
        #expect(duringTheFirstWrite.isEmpty)
        #expect(secondWrite.compactMap(\.note?.session) == [second])
        #expect(afterTheAnswers.isEmpty)
        #expect(desk.nextDeadline == start + .seconds(5 + 24 * 3600))
    }

    @Test func afterTheTimeForAnAnswerHavenGoesOnWithTheNextRequest() {
        var desk = deskWithAnApp()
        desk.follow(session(first, .needsInput), now: start)
        desk.follow(session(second, .needsInput), now: start + .seconds(1))
        let firstWrite = requests(&desk, after: 5)

        let atTheTimeLimit = requests(&desk, after: 65)
        answer(&desk, atTheTimeLimit.first, .written, after: 70)
        let afterTheRetryWait = requests(&desk, after: 95)

        #expect(atTheTimeLimit.compactMap(\.note?.session) == [second])
        #expect(afterTheRetryWait.map(\.action) == [.write])
        #expect(afterTheRetryWait.first?.note == firstWrite.first?.note)
    }

    @Test func aRequestThatWaitsForItsTurnGivesNoDeadlineInThePast() {
        var desk = deskWithAnApp()
        desk.follow(session(first, .needsInput), now: start)
        desk.follow(session(second, .needsInput), now: start + .seconds(1))
        let firstWrite = requests(&desk, after: 5)
        answer(&desk, firstWrite.first, .failed, after: 6)
        let secondWrite = requests(&desk, after: 6)

        let whenTheFirstWriteIsDueAgain = requests(&desk, after: 40)

        #expect(secondWrite.compactMap(\.note?.session) == [second])
        #expect(whenTheFirstWriteIsDueAgain.isEmpty)
        #expect(desk.nextDeadline == start + .seconds(66))
    }

    @Test func aDeleteThatFailsIsTriedAgain() {
        let written = deskWithAWrittenNote()
        var desk = written.desk
        let note = written.note
        desk.forget(first)
        let firstTry = requests(&desk, after: 20).first

        answer(&desk, firstTry, .failed, after: 21)
        let secondTry = requests(&desk, after: 51)

        #expect(secondTry.map(\.action) == [.delete])
        #expect(secondTry.first?.id == note?.id)
    }

    @Test func theNextDeadlineOfAnOpenRequestIsTheTimeLimitOfTheAnswer() {
        var desk = deskWithAnApp()
        desk.follow(session(first, .needsInput), now: start)

        _ = requests(&desk, after: 5)

        #expect(desk.nextDeadline == start + .seconds(65))
    }

    // MARK: - The warning that the Mac goes to sleep

    @Test func aWarningGoesOutAtOnceAndBeforeTheNotesOfTheSessions() {
        var desk = deskWithAnApp()
        desk.follow(session(first, .needsInput), now: start)
        desk.follow(session(second, .done), now: start)
        let note = requests(&desk, after: 5).first

        desk.warn(of: .tooHot, now: start + .seconds(6), date: date, haven: haven)
        let whileItWaits = desk.sleepWarningIsOut
        answer(&desk, note, .written, after: 7)
        let next = requests(&desk, after: 7).first
        answer(&desk, next, .written, after: 8)

        #expect(!whileItWaits)
        #expect(next?.action == .write)
        #expect(next?.note == nil)
        #expect(next?.warning?.limit == .tooHot)
        #expect(next?.warning?.haven == haven)
        #expect(desk.sleepWarningIsOut)
    }

    @Test func theMacDoesNotWaitForAWarningThatCannotGoOut() {
        var withoutAnApp = NoteDesk(isOn: true)
        var turnedOff = deskWithAnApp()
        turnedOff.setSwitch(false)
        var withoutAnAccount = deskWithAnApp()

        withoutAnApp.warn(of: .batteryLow, now: start, date: date, haven: haven)
        turnedOff.warn(of: .batteryLow, now: start, date: date, haven: haven)
        withoutAnAccount.warn(of: .batteryLow, now: start, date: date, haven: haven)
        let write = requests(&withoutAnAccount, after: 1).first
        answer(&withoutAnAccount, write, .noAccount, after: 2)

        #expect(withoutAnApp.sleepWarningIsOut)
        #expect(turnedOff.sleepWarningIsOut)
        #expect(requests(&turnedOff, after: 1).isEmpty)
        #expect(withoutAnAccount.sleepWarningIsOut)
    }

    @Test func theWarningGoesAwayWhenTheMacIsAwakeAgain() {
        var written = deskWithAnApp()
        var neverSent = NoteDesk(isOn: true)
        written.warn(of: .batteryLow, now: start, date: date, haven: haven)
        let write = requests(&written, after: 1).first
        answer(&written, write, .written, after: 2)
        neverSent.warn(of: .batteryLow, now: start, date: date, haven: haven)

        written.sleepIsOver()
        neverSent.sleepIsOver()
        neverSent.writerConnected()
        let clean = requests(&neverSent, after: 3).first
        answer(&neverSent, clean, .deleted, after: 3)

        #expect(requests(&written, after: 3).first == .delete(request: 3, write?.warning?.id ?? UUID()))
        #expect(clean?.kept == [])
        #expect(requests(&neverSent, after: 4).isEmpty)
    }

    @Test func aFailureGoesToTheLogOfHaven() {
        var desk = deskWithAnApp()
        desk.follow(session(first, .needsInput), now: start)
        let write = requests(&desk, after: 5).first
        var lines: [String] = []

        desk.take(NoteAnswer(request: write?.request ?? 0, result: .failed, reason: "The network is off."), now: start + .seconds(6)) { lines.append($0) }

        #expect(lines == ["iCloud did not do a request for a notification: The network is off."])
    }
}
