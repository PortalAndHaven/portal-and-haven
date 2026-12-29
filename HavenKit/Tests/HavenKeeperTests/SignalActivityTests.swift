import Testing
@testable import HavenKeeper
@testable import HavenLink
@testable import HavenScreen

struct SignalActivityTests {
    private static let start = ContinuousClock.now
    private static let tool: Int32 = 800
    private static let key = Array("y".utf8)

    private func second(_ seconds: Double) -> ContinuousClock.Instant {
        Self.start + .milliseconds(Int(seconds * 1000))
    }

    private func activity(after signals: [TerminalSignal], from sender: SignalActivity.Sender = .job(Self.tool)) -> SignalActivity {
        var activity = SignalActivity()
        for signal in signals {
            activity.take(signal, from: sender, now: second(0))
        }
        return activity
    }

    private func theToolIsGone(_ group: Int32) -> Bool {
        group == Self.tool
    }

    private func nothingIsGone(_ group: Int32) -> Bool {
        false
    }

    @Test func aProgramWithoutSignalsHasNoActivity() {
        let signals = SignalActivity()

        #expect(signals.activity == nil)
        #expect(signals.text == nil)
        #expect(signals.workerGroup == nil)
    }

    @Test(arguments: [SignalActivity.Sender.job(800), SignalActivity.Sender.sessionProgram])
    func aProgressMarkMeansThatTheProgramWorks(sender: SignalActivity.Sender) {
        let signals = activity(after: [.progress(isShown: true)], from: sender)

        #expect(signals.activity == .working)
    }

    @Test func onlyAWorkerThatTheShellStartedHasAProcessGroupToWatch() {
        let ofTheShell = activity(after: [.progress(isShown: true)], from: .job(Self.tool))
        let ofTheSession = activity(after: [.progress(isShown: true)], from: .sessionProgram)

        #expect(ofTheShell.workerGroup == Self.tool)
        #expect(ofTheSession.workerGroup == nil)
    }

    @Test func theEndOfTheProgressMarkMeansThatTheProgramIsDone() {
        let signals = activity(after: [.progress(isShown: true), .progress(isShown: false)])

        #expect(signals.activity == .done)
    }

    @Test func aProgressMarkOfTheShellItselfIsNoActivity() {
        let signals = activity(after: [.progress(isShown: true)], from: .shell)

        #expect(signals.activity == nil)
    }

    @Test func theEndOfAProgressMarkThatNobodyShowedIsNoActivity() {
        let ofTheShell = activity(after: [.progress(isShown: false)], from: .shell)
        let ofAProgram = activity(after: [.progress(isShown: false)], from: .sessionProgram)

        #expect(ofTheShell.activity == nil)
        #expect(ofAProgram.activity == nil)
    }

    @Test func theShellCanEndTheProgressMarkOfAProgram() {
        var signals = activity(after: [.progress(isShown: true)])

        signals.take(.progress(isShown: false), from: .shell, now: second(1))

        #expect(signals.activity == .done)
    }

    @Test func aNotificationOfAProgramThatDoesNotWorkCallsForTheUser() {
        let signals = activity(after: [.progress(isShown: true), .progress(isShown: false), .notification("Claude needs\nyour permission")])

        #expect(signals.activity == .needsInput)
        #expect(signals.text == "Claude needs your permission")
    }

    @Test func aNotificationOfAProgramThatWorksCallsForTheUserAndAnAnswerGivesTheWorkBack() {
        var signals = activity(after: [.progress(isShown: true), .notification("Approve the command?")])
        let afterTheNotification = signals

        signals.userTyped(Self.key, now: second(5))

        #expect(afterTheNotification.activity == .needsInput)
        #expect(afterTheNotification.text == "Approve the command?")
        #expect(signals.activity == .working)
    }

    @Test func aNotificationAtTheEndOfTheWorkStaysACallAfterTheProgressMarkGoes() {
        var signals = activity(after: [.progress(isShown: true), .notification("Turn complete"), .progress(isShown: false)])
        let afterTheEndOfTheMark = signals

        signals.userTyped(Self.key, now: second(5))

        #expect(afterTheEndOfTheMark.activity == .needsInput)
        #expect(afterTheEndOfTheMark.text == "Turn complete")
        #expect(signals.activity == .done)
    }

    @Test func aBellOfAProgramThatWorksChangesNothing() {
        let signals = activity(after: [.progress(isShown: true), .bell])

        #expect(signals.activity == .working)
        #expect(signals.text == nil)
    }

    @Test func newProgressAnswersACall() {
        let signals = activity(after: [.notification("Run the tests?"), .progress(isShown: true)])

        #expect(signals.activity == .working)
        #expect(signals.text == nil)
    }

    @Test func aBellCallsForTheUserWithoutAText() {
        let signals = activity(after: [.bell], from: .shell)

        #expect(signals.activity == .needsInput)
        #expect(signals.text == nil)
    }

    @Test func aBellAfterANotificationKeepsTheTextOfTheNotification() {
        let signals = activity(after: [.notification("Run the tests?"), .bell])

        #expect(signals.activity == .needsInput)
        #expect(signals.text == "Run the tests?")
    }

    @Test func aKeyOfTheUserTakesTheCallBackToDone() {
        var signals = activity(after: [.progress(isShown: true), .progress(isShown: false), .notification("Run the tests?")])

        signals.userTyped(Self.key, now: second(5))

        #expect(signals.activity == .done)
        #expect(signals.text == nil)
    }

    @Test func aKeyOfTheUserTakesTheCallOfAProgramWithoutProgressAway() {
        var signals = activity(after: [.bell], from: .shell)

        signals.userTyped(Self.key, now: second(5))

        #expect(signals.activity == nil)
    }

    @Test func theEndOfAProgressMarkDoesNotAnswerACall() {
        var signals = activity(after: [.progress(isShown: true), .progress(isShown: false), .notification("Run the tests?"), .progress(isShown: false)])
        let afterTheEndOfTheMark = signals

        signals.userTyped(Self.key, now: second(5))

        #expect(afterTheEndOfTheMark.activity == .needsInput)
        #expect(afterTheEndOfTheMark.text == "Run the tests?")
        #expect(signals.activity == .done)
    }

    @Test func aKeyOfTheUserChangesNothingWhileTheProgramWorks() {
        var signals = activity(after: [.progress(isShown: true)])

        signals.userTyped(Self.key, now: second(5))

        #expect(signals.activity == .working)
    }

    @Test func aBellDirectlyAfterAKeyIsNoCallForTheUser() {
        var signals = SignalActivity()
        signals.userTyped(Self.key, now: second(10))

        signals.take(.bell, from: .shell, now: second(10.9))
        let directlyAfterTheKey = signals.activity
        signals.take(.bell, from: .shell, now: second(11.1))

        #expect(directlyAfterTheKey == nil)
        #expect(signals.activity == .needsInput)
    }

    @Test func aNotificationDirectlyAfterAKeyStillCallsForTheUser() {
        var signals = SignalActivity()
        signals.userTyped(Self.key, now: second(10))

        signals.take(.notification("Run the tests?"), from: .shell, now: second(10.1))

        #expect(signals.activity == .needsInput)
    }

    @Test(arguments: [
        Array("\u{1B}[<35;40;12M".utf8),
        Array("\u{1B}[<32;40;12M\u{1B}[<35;41;12M".utf8),
        [0x1B, 0x5B, 0x4D, 0x43, 0x30, 0x40],
    ])
    func aMoveOfTheMouseDoesNotAnswerACall(report: [UInt8]) {
        var signals = activity(after: [.notification("Run the tests?")])

        signals.userTyped(report, now: second(5))
        signals.take(.bell, from: .shell, now: second(5.1))

        #expect(signals.activity == .needsInput)
        #expect(signals.text == "Run the tests?")
    }

    @Test(arguments: [
        Array("y".utf8),
        Array("\r".utf8),
        Array("\u{1B}[A".utf8),
        Array("\u{1B}[<0;40;12M".utf8),
        Array("\u{1B}[<35;40;12M\u{1B}[<0;40;12m".utf8),
        Array("\u{1B}[<35;40;12My".utf8),
        Array("\u{1B}[<35;4x;12M".utf8),
        [0x1B, 0x5B, 0x4D, 0x20, 0x30, 0x40],
        Array("\u{1B}".utf8),
        Array("\u{1B}[200~pasted text\u{1B}[201~".utf8),
    ])
    func aKeyAClickOrAPasteAnswersACall(input: [UInt8]) {
        var signals = activity(after: [.notification("Run the tests?")])

        signals.userTyped(input, now: second(5))

        #expect(signals.activity == nil)
    }

    @Test(arguments: [[TerminalSignal.progress(isShown: true)], [TerminalSignal.progress(isShown: true), TerminalSignal.progress(isShown: false)]])
    func theActivityGoesWhenTheProgramThatWorkedIsGone(signals: [TerminalSignal]) {
        var activity = activity(after: signals, from: .job(Self.tool))

        activity.forgetAWorkerThatIsGone(nothingIsGone)
        let whileTheToolRuns = activity.activity
        activity.forgetAWorkerThatIsGone(theToolIsGone)

        #expect(whileTheToolRuns != nil)
        #expect(activity.activity == nil)
        #expect(activity.workerGroup == nil)
    }

    @Test func theActivityOfTheProgramOfTheSessionNeverGoes() {
        var signals = activity(after: [.progress(isShown: true)], from: .sessionProgram)

        signals.forgetAWorkerThatIsGone { _ in true }

        #expect(signals.activity == .working)
    }

    @Test func aCallOfTheShellCountsAfterTheProgramThatWorkedIsGone() {
        var signals = activity(after: [.progress(isShown: true)], from: .job(Self.tool))

        signals.forgetAWorkerThatIsGone(theToolIsGone)
        signals.take(.bell, from: .shell, now: second(1))

        #expect(signals.activity == .needsInput)
    }

    @Test func aCallForTheUserStaysWhenTheProgramThatWorkedIsGone() {
        var signals = activity(after: [.progress(isShown: true), .notification("The build is ready")], from: .job(Self.tool))

        signals.forgetAWorkerThatIsGone(theToolIsGone)
        let afterTheProgramLeft = signals
        signals.userTyped(Self.key, now: second(5))

        #expect(afterTheProgramLeft.activity == .needsInput)
        #expect(afterTheProgramLeft.text == "The build is ready")
        #expect(signals.activity == nil)
    }

    @Test func aBellDirectlyAfterAKeyIsStillNoCallAfterTheActivityWent() {
        var signals = activity(after: [.progress(isShown: true), .progress(isShown: false)], from: .job(Self.tool))
        signals.userTyped(Self.key, now: second(10))
        signals.forgetAWorkerThatIsGone(theToolIsGone)

        signals.take(.bell, from: .shell, now: second(10.5))

        #expect(signals.activity == nil)
    }

    // MARK: - The status that a program tells

    private func status(_ state: ProgramStatus.State, id: String = "", message: String = "") -> TerminalSignal {
        .programStatus(ProgramStatus(id: id, state: state, message: message))
    }

    @Test(arguments: [
        (ProgramStatus.State.working, SessionActivity.working, nil),
        (.done, .done, nil),
        (.blocked(.permission), .needsInput, "Needs your permission."),
        (.blocked(.question), .needsInput, "Asks a question."),
        (.blocked(.login), .needsInput, "Asks you to log in."),
        (.blocked(nil), .needsInput, nil),
        (.error, .needsInput, "Stopped because of an error."),
    ] as [(ProgramStatus.State, SessionActivity, String?)])
    func theStatusOfAProgramGivesTheActivityAndItsText(state: ProgramStatus.State, expected: SessionActivity, text: String?) {
        let signals = activity(after: [status(state)])

        #expect(signals.activity == expected)
        #expect(signals.text == text)
        #expect(signals.workerGroup == Self.tool)
    }

    @Test(arguments: [ProgramStatus.State.blocked(.permission), .error])
    func theTextOfTheProgramReplacesTheTextOfHaven(state: ProgramStatus.State) {
        let signals = activity(after: [status(state, message: "Apply\n\u{202E}these changes?\u{1B}")])

        #expect(signals.text == "Apply these changes?")
    }

    @Test func aProgramThatOnlyStartedHasNoActivity() {
        let signals = activity(after: [status(.blocked(.permission), id: "startup/hooks"), status(.clear, id: "startup/hooks"), status(.idle)])

        #expect(signals.activity == nil)
        #expect(signals.text == nil)
    }

    @Test func aProgramThatRestsAfterItsWorkIsDone() {
        let signals = activity(after: [status(.idle), status(.working), status(.idle)])

        #expect(signals.activity == .done)
    }

    @Test func theOldestQuestionCounts() {
        var signals = activity(after: [
            status(.working),
            status(.blocked(.question), id: "one", message: "First?"),
            status(.blocked(.question), id: "two", message: "Second?"),
            status(.blocked(.question), id: "one", message: "First again?"),
        ])
        let withTwoQuestions = signals

        signals.take(status(.working, id: "one"), from: .job(Self.tool), now: second(1))

        #expect(withTwoQuestions.text == "First again?")
        #expect(signals.text == "Second?")
    }

    @Test func theMainRecordCountsAfterTheQuestionOfAPart() {
        let signals = activity(after: [status(.done), status(.blocked(.question), id: "part"), status(.working, id: "part")])

        #expect(signals.activity == .done)
        #expect(signals.text == nil)
    }

    @Test(arguments: [
        ([ProgramStatus.State.done, .working, .error], SessionActivity.working),
        ([.done, .error, .idle], .needsInput),
        ([.idle, .done], .done),
    ])
    func thePartsTellTheActivityOfAProgramWithoutAMainRecord(states: [ProgramStatus.State], expected: SessionActivity) {
        let signals = activity(after: states.enumerated().map { status($1, id: "part \($0)") })

        #expect(signals.activity == expected)
    }

    @Test func aClearTakesTheRecordAndItsPartsAway() {
        let signals = activity(after: [
            status(.blocked(.question), id: "build"),
            status(.blocked(.question), id: "build/test"),
            status(.working, id: "builder"),
            status(.clear, id: "build"),
        ])

        #expect(signals.activity == .working)
    }

    @Test func aProgramThatClearsAllItsRecordsHasNoActivity() {
        let signals = activity(after: [status(.working), status(.blocked(.question), id: "part"), status(.clear), status(.idle)])

        #expect(signals.activity == nil)
        #expect(signals.text == nil)
    }

    @Test func aClearOfAProgramWithoutRecordsKeepsTheOtherSignals() {
        let signals = activity(after: [.notification("Run the tests?"), status(.clear)])

        #expect(signals.activity == .needsInput)
        #expect(signals.text == "Run the tests?")
    }

    @Test(arguments: [TerminalSignal.bell, .notification("Approval requested"), .progress(isShown: true), .progress(isShown: false)])
    func theOtherSignalsOfAProgramWithAStatusChangeNothing(signal: TerminalSignal) {
        let done = activity(after: [status(.done), signal])
        let asking = activity(after: [status(.blocked(.permission)), signal])

        #expect(done.activity == .done)
        #expect(asking.activity == .needsInput)
        #expect(asking.text == "Needs your permission.")
    }

    @Test func aKeyOfTheUserDoesNotAnswerTheQuestionOfAStatus() {
        var signals = activity(after: [status(.working), status(.blocked(.permission))])

        signals.userTyped(Self.key, now: second(5))
        let afterAKey = signals.activity
        signals.take(status(.working), from: .job(Self.tool), now: second(6))

        #expect(afterAKey == .needsInput)
        #expect(signals.activity == .working)
    }

    @Test(arguments: SignalActivity.keysThatCancel)
    func escapeAndCtrlCTakeTheQuestionsOfAStatusAway(key: String) {
        var signals = activity(after: [status(.working), status(.blocked(.login), id: "one", message: "Type your password"), status(.blocked(.question), id: "two")])

        signals.userTyped(Array(key.utf8), now: second(5))
        let afterOneKey = signals
        signals.userTyped(Array(key.utf8), now: second(6))
        let afterTwoKeys = signals
        signals.take(status(.blocked(.permission)), from: .job(Self.tool), now: second(7))

        #expect(afterOneKey.text == "Type your password")
        #expect(afterTwoKeys.activity == .working)
        #expect(afterTwoKeys.text == nil)
        #expect(!afterTwoKeys.programAsks)
        #expect(signals.text == "Needs your permission.")
    }

    // Codex shows the next question after Escape and tells no new status for it.
    @Test func anotherKeyOrANewStatusBetweenTwoCancelsKeepsTheQuestion() {
        var withAKey = activity(after: [status(.blocked(.permission))])
        var withAStatus = withAKey

        withAKey.userTyped([0x1B], now: second(5))
        withAKey.userTyped(Self.key, now: second(6))
        withAKey.userTyped([0x1B], now: second(7))
        withAStatus.userTyped([0x1B], now: second(5))
        withAStatus.take(status(.blocked(.question)), from: .job(Self.tool), now: second(6))
        withAStatus.userTyped([0x1B], now: second(7))

        #expect(withAKey.activity == .needsInput)
        #expect(withAStatus.activity == .needsInput)
    }

    @Test(arguments: ["\u{1B}[27;1:3u", "\u{1B}[99;5:3u", "\u{1B}[99;1:3u", "\u{1B}[1;1:3A", "\u{1B}[13;1:3u"])
    func theReleaseOfAKeyIsNoKey(release: String) {
        var question = activity(after: [status(.blocked(.question))])
        var error = activity(after: [status(.error)])

        question.userTyped([0x1B], now: second(5))
        question.userTyped(Array(release.utf8), now: second(5.1))
        question.userTyped([0x1B], now: second(6))
        error.userTyped(Array(release.utf8), now: second(5))

        #expect(question.activity == nil)
        #expect(error.activity == .needsInput)
    }

    @Test func aPressCountsWhenItsReleaseArrivesTogetherWithIt() {
        var signals = activity(after: [status(.blocked(.question))])

        signals.userTyped(Array("\u{1B}[27u\u{1B}[27;1:3u".utf8), now: second(5))
        let afterOne = signals.activity
        signals.userTyped(Array("\u{1B}[27u\u{1B}[27;1:3u".utf8), now: second(6))

        #expect(afterOne == .needsInput)
        #expect(signals.activity == nil)
    }

    @Test(arguments: [
        ("\u{1B}[27;1:3u", ""), ("\u{1B}[27;1:3u\u{1B}[1;:3A", ""), ("a\u{1B}[97;1:3ub", "ab"), ("\u{1B}[27u\u{1B}[27;1:3u", "\u{1B}[27u"),
        ("\u{1B}[27;1:3;97u", ""), ("\u{1B}[27;1:3", "\u{1B}[27;1:3"),
    ])
    func onlyTheReleasesGoOutOfTheInput(input: String, rest: String) {
        #expect(SignalActivity.withoutTheReleasesOfKeys(Array(input.utf8)) == Array(rest.utf8))
    }

    @Test(arguments: [
        "\u{1B}[27;1:1u", "\u{1B}[27;1:2u", "\u{1B}[27u", "\u{1B}[A", "\u{1B}[1;3A", "3", "\u{1B}", "\u{1B}\u{1B}[A", "\u{1B}[97;1;58:3u",
        "\u{1B}[200~a{color:red;margin:3;}", "\u{1B}[<35;1:3;4M", "",
    ])
    func eachOtherInputStaysAsItIs(input: String) {
        #expect(SignalActivity.withoutTheReleasesOfKeys(Array(input.utf8)) == Array(input.utf8))
    }

    @Test func aQuestionThatTheUserCancelledLeavesNoStateWithoutWork() {
        var before = activity(after: [status(.blocked(.login), message: "Type your password")])
        var after = activity(after: [status(.working), status(.blocked(.permission))])

        for time in [5.0, 6.0] {
            before.userTyped([0x1B], now: second(time))
            after.userTyped([0x03], now: second(time))
        }

        #expect(before.activity == nil)
        #expect(after.activity == .done)
    }

    @Test(arguments: ["\u{1B}[A", "\u{1B}[27;1:3u", "\u{1B}\u{1B}", "c", "\r"])
    func aDifferentKeyKeepsTheQuestionOfAStatus(key: String) {
        var signals = activity(after: [status(.blocked(.question))])

        signals.userTyped(Array(key.utf8), now: second(5))
        signals.userTyped(Array(key.utf8), now: second(6))

        #expect(signals.activity == .needsInput)
    }

    @Test func aLongQuestionCostsNoTimeForEachOtherStatus() {
        var signals = activity(after: [status(.blocked(.question), id: "question", message: String(repeating: "a", count: 2000))])

        let time = ContinuousClock().measure {
            for number in 0..<20_000 {
                signals.take(status(number.isMultiple(of: 2) ? .working : .idle, id: "part"), from: .job(Self.tool), now: second(1))
            }
        }

        #expect(signals.text?.count == 200)
        #expect(time < .seconds(1))
    }

    @Test func aKeyOfTheUserEndsTheCallOfAnError() {
        var signals = activity(after: [status(.working), status(.error)])

        signals.userTyped(Self.key, now: second(5))

        #expect(signals.activity == .done)
        #expect(signals.text == nil)
    }

    @Test(arguments: [ProgramStatus.State.working, .blocked(.permission), .done])
    func theActivityGoesWhenAProgramWithAStatusIsGone(state: ProgramStatus.State) {
        var signals = activity(after: [status(state)])

        signals.forgetAWorkerThatIsGone(theToolIsGone)

        #expect(signals.activity == nil)
        #expect(signals.text == nil)
    }

    @Test func anErrorStaysAfterTheEndOfTheProgramUntilAKey() {
        var signals = activity(after: [status(.working), status(.error, message: "The deploy failed")])

        signals.forgetAWorkerThatIsGone(theToolIsGone)
        let afterTheEnd = signals
        signals.userTyped(Self.key, now: second(5))

        #expect(afterTheEnd.activity == .needsInput)
        #expect(afterTheEnd.text == "The deploy failed")
        #expect(signals.activity == nil)
    }

    @Test func onlyAnErrorCountsFromAProgramThatEndedBeforeTheKeeperReadIt() {
        let working = activity(after: [status(.working)], from: .shell)
        let asking = activity(after: [status(.blocked(.question))], from: .shell)
        let failed = activity(after: [status(.error)], from: .shell)

        #expect(working.activity == nil)
        #expect(asking.activity == nil)
        #expect(failed.activity == .needsInput)
        #expect(failed.text == "Stopped because of an error.")
    }

    @Test(arguments: [ProgramStatus.State.working, .blocked(.permission)])
    func aPromptOfAShellInsideTheWorkerEndsItsWork(state: ProgramStatus.State) {
        let signals = activity(after: [status(state), .prompt])

        #expect(signals.activity == nil)
    }

    @Test func aPromptChangesNothingForTheResultAndForAProgressMark() {
        let done = activity(after: [status(.done), .prompt])
        let progress = activity(after: [.progress(isShown: true), .prompt])

        #expect(done.activity == .done)
        #expect(progress.activity == .working)
    }

    @Test func aStatusOfADifferentProgramReplacesTheRecordsOfTheFirstOne() {
        var signals = activity(after: [status(.blocked(.question))])

        signals.take(status(.working), from: .job(801), now: second(1))

        #expect(signals.activity == .working)
        #expect(signals.workerGroup == 801)
    }

    @Test func aProgramCannotKeepMoreThanTheMostRecordsAndItsQuestionStays() {
        var records = ProgramRecords()
        records.take(ProgramStatus(id: "question", state: .blocked(.question)))

        for number in 1...1000 {
            records.take(ProgramStatus(id: "part \(number)", state: .working))
        }

        #expect(records.count == ProgramRecords.mostRecords)
        #expect(records.activity == .needsInput)
    }
}
