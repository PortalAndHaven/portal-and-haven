import Testing
@testable import HavenCore

struct CallingSessionTests {
    @Test func aProgramInASessionHasTheIdOfThatSession() {
        let caller = CallingSession([HavenVariable.session: "abcd2345", HavenVariable.jobOfClaudeCode: ""])

        #expect(caller == SessionID("abcd2345").map(CallingSession.session))
        #expect(caller?.id == SessionID("abcd2345"))
        #expect(caller?.background == nil)
    }

    @Test func aConversationInTheBackgroundDoesNotUseTheSessionOfItsVariables() {
        let caller = CallingSession([HavenVariable.session: "abcd2345", HavenVariable.jobOfClaudeCode: "/Users/someone/.claude/jobs/1ebb2a39"])

        #expect(caller == .background("1ebb2a39"))
        #expect(caller?.id == nil)
        #expect(caller?.background == "1ebb2a39")
    }

    @Test(arguments: [[:], [HavenVariable.session: ""], [HavenVariable.session: "no id"]])
    func outsideASessionThereIsNoCallingSession(environment: [String: String]) {
        #expect(CallingSession(environment) == nil)
    }
}
