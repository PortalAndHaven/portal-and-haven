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
}
