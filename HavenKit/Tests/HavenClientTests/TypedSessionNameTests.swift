import Testing
@testable import HavenClient

// The name that the user typed for a session in its row of the sidebar.
struct TypedSessionNameTests {
    @Test func aNewNameIsSaved() {
        #expect(TypedSessionName.nameToSave(typed: "TT-412 payment retry", shown: "Claude Code") == "TT-412 payment retry")
    }

    @Test func theSpacesAroundTheNameAreNoPartOfIt() {
        #expect(TypedSessionName.nameToSave(typed: "  TT-412 \n", shown: "Claude Code") == "TT-412")
    }

    @Test(arguments: ["", "   ", "\n"])
    func anEmptyNameChangesNothing(typed: String) {
        #expect(TypedSessionName.nameToSave(typed: typed, shown: "Claude Code") == nil)
    }

    // A double click by accident must not stop the session from changing its own name.
    @Test(arguments: ["TT-412", " TT-412 "])
    func theNameThatTheRowShowedChangesNothing(typed: String) {
        #expect(TypedSessionName.nameToSave(typed: typed, shown: "TT-412") == nil)
    }
}
