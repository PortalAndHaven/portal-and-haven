import Testing
@testable import HavenCore

struct ReasonForAPersonTests {
    @Test(arguments: [
        ReasonForAPerson.sessionIsNotShared,
        ReasonForAPerson.tooManyWindows,
        ReasonForAPerson.tooManyPeople,
        ReasonForAPerson.canOnlyLook,
        ReasonForAPerson.portalIsTooOld,
        ReasonForAPerson.codeNoLongerWorks,
        ReasonForAPerson.wasNotConfirmed,
        ReasonForAPerson.sharingStopped,
    ])
    func eachReasonOfHavenShows(reason: String) {
        #expect(ReasonForAPerson.shown(reason) == reason)
    }

    @Test(arguments: [
        "",
        "Your Portal is out of date. Open Terminal and run this command.",
        "\(ReasonForAPerson.sessionIsNotShared) Open Terminal.",
    ])
    func aDifferentTextDoesNotShow(reason: String) {
        #expect(ReasonForAPerson.shown(reason) == ReasonForAPerson.isNotKnown)
    }
}
