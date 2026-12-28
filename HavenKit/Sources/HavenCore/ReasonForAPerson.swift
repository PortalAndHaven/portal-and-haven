// The reasons that Haven gives a different person, who looks at a session that the user shares.
//
// Portal shows a reason as a message of its own. So Portal of the person shows only a text from this list:
// a changed Haven must not choose what Portal says.
public enum ReasonForAPerson {
    // How many windows a person can have at one session. The text below names the number.
    package static let mostWindowsAtASession = 4

    package static let sessionIsNotShared = "This session isn't shared with you anymore."
    package static let tooManyWindows = "This session is already open in \(mostWindowsAtASession) of your windows. Close one first."
    package static let tooManyPeople = "Too many people are looking at this session right now."
    package static let canOnlyLook = "You can only look at a shared session."
    package static let portalIsTooOld = "To look at a shared session, update Portal to version 0.7.0 or later."
    package static let codeNoLongerWorks = "This code no longer works."
    package static let wasNotConfirmed = "The other person didn't confirm you."
    package static let sharingStopped = "The other person stopped sharing before they confirmed you."
    package static let isNotKnown = "The Mac that shares with you didn't accept this connection. Make sure that you both have the latest version of Portal and Haven."

    private static let known: Set<String> = [
        sessionIsNotShared, tooManyWindows, tooManyPeople, canOnlyLook, portalIsTooOld, codeNoLongerWorks, wasNotConfirmed, sharingStopped,
    ]

    public static func shown(_ reason: String) -> String {
        known.contains(reason) ? reason : isNotKnown
    }
}
