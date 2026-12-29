import HavenLink
import HavenScreen
import Testing
@testable import HavenKeeper

struct SessionTitleTests {
    private func title(after titles: [String?]) -> String? {
        var title = SessionTitle()
        for text in titles {
            title.take(text, whileTheProgramAsks: false)
        }
        return title.text
    }

    @Test(arguments: ["⠋ Fix the tests | shop", "⠙ Fix the tests | shop", "⠿⠿  Fix the tests | shop", "Fix the tests | shop"])
    func theTurningMarkIsNoPartOfTheTitle(sent: String) {
        #expect(title(after: [sent]) == "Fix the tests | shop")
    }

    // Grok Build 2.0.31 sends titles of this form while it works.
    @Test(arguments: [
        ("⠙ - Waiting for response… - Fix the tests - grok", "Fix the tests"),
        ("⠹ - Running swift test - grok", "grok"),
        ("⠹ - Running", "- Running"),
        ("⠹ - Running - ", "- Running - "),
        ("⠹ Fix the tests - grok", "Fix the tests"),
        ("- Running - Fix the tests", "- Running - Fix the tests"),
    ])
    func whatAProgramDoesNowIsNoPartOfTheTitle(sent: String, shown: String) {
        #expect(title(after: [sent]) == shown)
    }

    @Test(arguments: [
        ("OC | Fix the tests", "Fix the tests"),
        ("Fix the tests - grok", "Fix the tests"),
        ("OC | ", "OC | "),
        (" - grok", " - grok"),
        ("grok", "grok"),
        ("OpenCode", "OpenCode"),
        ("Fix OC | the tests", "Fix OC | the tests"),
        ("Fix - grok - the tests", "Fix - grok - the tests"),
    ])
    func theNameOfTheProgramIsNoPartOfTheTitle(sent: String, shown: String) {
        #expect(title(after: [sent]) == shown)
    }

    @Test(arguments: ["⠋", "⠋ ", "", "✳ Fix the tests"])
    func aDifferentTitleStaysAsItIs(sent: String) {
        #expect(title(after: [sent]) == sent)
    }

    @Test func aProgramThatRemovesItsTitleHasNone() {
        #expect(title(after: ["Fix the tests", nil]) == nil)
    }

    @Test func theTitleStaysWhileTheProgramAsksTheUser() {
        var title = SessionTitle()
        title.take("⠋ Fix the tests", whileTheProgramAsks: false)

        title.take("[ ! ] Action Required | Fix the tests", whileTheProgramAsks: true)
        let duringTheQuestion = title.text
        title.take("⠙ Fix the build", whileTheProgramAsks: false)

        #expect(duringTheQuestion == "Fix the tests")
        #expect(title.text == "Fix the build")
    }

    private func title(window: String?, after signals: [TerminalSignal]) -> String? {
        var title = SessionTitle()
        title.take(window, whileTheProgramAsks: false)
        for signal in signals {
            title.take(signal)
        }
        return title.text
    }

    private func status(_ state: ProgramStatus.State, id: String = "", title: String = "") -> TerminalSignal {
        .programStatus(ProgramStatus(id: id, state: state, title: title))
    }

    @Test(arguments: [nil, ""])
    func aProgramWithNoWindowTitleGivesItsTitleWithItsStatus(window: String?) {
        #expect(title(window: window, after: [status(.idle), status(.working, title: "Fix the tests")]) == "Fix the tests")
    }

    @Test func theWindowTitleComesBeforeTheTitleOfTheStatus() {
        #expect(title(window: "shop", after: [status(.working, title: "Fix the tests")]) == "shop")
    }

    @Test func aTitleOfAStatusNextToAWindowTitleDoesNotShowLater() {
        var before = SessionTitle()
        before.take(status(.working, title: "Fix the tests"))
        before.take("shop", whileTheProgramAsks: false)
        before.take("", whileTheProgramAsks: false)

        var after = SessionTitle()
        after.take("shop", whileTheProgramAsks: false)
        after.take(status(.working, title: "Fix the tests"))
        after.take(nil, whileTheProgramAsks: false)

        #expect(before.text == "")
        #expect(after.text == nil)
    }

    @Test func theShellAfterAProgramDoesNotKeepTheTitleOfItsStatus() {
        var title = SessionTitle()
        title.take(status(.idle, title: "Fix the tests"))

        title.forgetTheTitleOfTheStatus()

        #expect(title.text == nil)
    }

    @Test func theTitleOfAPartIsNotTheTitleOfTheSession() {
        #expect(title(window: nil, after: [status(.working, title: "Fix the tests"), status(.working, id: "part", title: "Read the files")]) == "Fix the tests")
    }

    @Test func aTitleOfAStatusIsShortAndHasNoHiddenCharacters() {
        let long = title(window: nil, after: [status(.working, title: String(repeating: "a", count: 100_000))])
        let hidden = title(window: nil, after: [status(.working, title: "Fix\u{202E} the\ntests")])

        #expect((long?.count ?? 0) <= SessionSummary.longestName)
        #expect(hidden == "Fix the tests")
    }

    @Test func theRecordsKeepNoTitle() {
        var records = ProgramRecords()
        var withoutATitle = ProgramRecords()

        records.take(ProgramStatus(state: .working, title: "Fix the tests"))
        withoutATitle.take(ProgramStatus(state: .working))

        #expect(records == withoutATitle)
    }

    @Test func theTitleGoesAwayWithItsProgram() {
        let working = status(.working, title: "Fix the tests")

        #expect(title(window: nil, after: [working, status(.clear)]) == nil)
        #expect(title(window: nil, after: [working, .prompt]) == nil)
        #expect(title(window: nil, after: [working, status(.idle)]) == nil)
    }
}
