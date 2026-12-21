import Testing
@testable import HavenClient

// The name that the user typed in the field of a row of the sidebar.
struct TypedRowNameTests {
    @Test func aNewNameIsSaved() {
        #expect(TypedRowName.nameToSave(typed: "TT-412 payment retry", shown: "Claude Code") == "TT-412 payment retry")
    }

    @Test func theSpacesAroundTheNameAreNoPartOfIt() {
        #expect(TypedRowName.nameToSave(typed: "  TT-412 \n", shown: "Claude Code") == "TT-412")
    }

    @Test(arguments: ["", "   ", "\n"])
    func anEmptyNameChangesNothing(typed: String) {
        #expect(TypedRowName.nameToSave(typed: typed, shown: "Claude Code") == nil)
    }

    // A double click by accident must not stop the session from changing its own name.
    @Test(arguments: ["TT-412", " TT-412 "])
    func theNameThatTheRowShowedChangesNothing(typed: String) {
        #expect(TypedRowName.nameToSave(typed: typed, shown: "TT-412") == nil)
    }

    // A group and a project have names with spaces. The spaces inside the name stay.
    @Test func aNameOfAGroupOrAProjectKeepsTheSpacesInsideIt() {
        #expect(TypedRowName.nameToSave(typed: " PR Reviews of May ", shown: "PR Reviews") == "PR Reviews of May")
        #expect(TypedRowName.nameToSave(typed: "Acme Booking API", shown: "Acme Booking API") == nil)
    }
}
