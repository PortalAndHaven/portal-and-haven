import Foundation
import Testing
@testable import HavenClient
@testable import HavenCore
@testable import HavenLink
@testable import HavenWire

// The clicks with Command and with Shift in the sidebar of Portal for the Mac.
struct SessionSelectionTests {
    private typealias Rows = SidebarRows<String>
    private typealias Row = SidebarRows<String>.Row

    // The sidebar shows five sessions of the Haven "mini" and two of the Haven "book".
    private let list = Rows([
        (haven: "mini", sessions: ["aaaaaaaa", "bbbbbbbb", "cccccccc", "dddddddd", "eeeeeeee"].map { SessionID($0)! }),
        (haven: "book", sessions: ["ffffffff", "gggggggg"].map { SessionID($0)! }),
    ])

    private func row(_ letter: Character) -> Row {
        Row(haven: "fg".contains(letter) ? "book" : "mini", session: SessionID(String(repeating: letter, count: 8))!)
    }

    // The first letter of each selected session.
    private func letters(_ selection: SessionSelection<String>, in other: Rows? = nil) -> String {
        String(selection.rows(in: other ?? list).compactMap(\.session.rawValue.first))
    }

    private func list(without hidden: String) -> Rows {
        Rows(["mini", "book"].map { haven in
            (haven: haven, sessions: list.rows.filter { $0.haven == haven && !hidden.contains($0.session.rawValue.first!) }.map(\.session))
        })
    }

    // MARK: - Command

    @Test func theFirstClickWithCommandStartsFromTheSessionOfTheWindow() {
        var selection = SessionSelection<String>()

        selection.clickedWithCommand(row("d"), shown: row("b"), in: list)

        #expect(letters(selection) == "bd")
    }

    @Test func withADifferentScreenInTheWindowTheFirstClickWithCommandSelectsOnlyItsRow() {
        var selection = SessionSelection<String>()

        selection.clickedWithCommand(row("d"), shown: nil, in: list)

        #expect(letters(selection) == "d")
    }

    @Test func aSessionOfTheWindowWithNoRowInTheSidebarIsNoStart() {
        var selection = SessionSelection<String>()

        selection.clickedWithCommand(row("d"), shown: row("b"), in: list(without: "b"))

        #expect(letters(selection) == "d")
    }

    @Test func aClickWithCommandAddsARowAndASecondOneRemovesIt() {
        var selection = SessionSelection<String>()

        selection.clickedWithCommand(row("d"), shown: row("b"), in: list)
        selection.clickedWithCommand(row("a"), shown: row("b"), in: list)
        #expect(letters(selection) == "abd")

        selection.clickedWithCommand(row("d"), shown: row("b"), in: list)
        #expect(letters(selection) == "ab")
    }

    @Test func theSessionOfTheWindowCanLeaveTheSelection() {
        var selection = SessionSelection<String>()

        selection.clickedWithCommand(row("d"), shown: row("b"), in: list)
        selection.clickedWithCommand(row("b"), shown: row("b"), in: list)

        #expect(letters(selection) == "d")
    }

    @Test func theSessionOfTheWindowAloneIsNoSelection() {
        var selection = SessionSelection<String>()

        selection.clickedWithCommand(row("b"), shown: row("b"), in: list)
        #expect(selection == SessionSelection())

        selection.clickedWithCommand(row("d"), shown: row("b"), in: list)
        selection.clickedWithCommand(row("d"), shown: row("b"), in: list)
        #expect(selection == SessionSelection())
    }

    @Test func aClickOnTheLastSelectedRowEndsTheSelection() {
        var selection = SessionSelection<String>()

        selection.clickedWithCommand(row("d"), shown: nil, in: list)
        selection.clickedWithCommand(row("d"), shown: nil, in: list)

        #expect(selection == SessionSelection())
    }

    // MARK: - Shift

    @Test func aClickWithShiftSelectsEachRowFromTheSessionOfTheWindow() {
        var selection = SessionSelection<String>()

        selection.clickedWithShift(row("d"), shown: row("b"), in: list)
        #expect(letters(selection) == "bcd")
    }

    @Test func aRangeCanGoUp() {
        var selection = SessionSelection<String>()

        selection.clickedWithShift(row("a"), shown: row("c"), in: list)

        #expect(letters(selection) == "abc")
    }

    @Test func aSecondClickWithShiftKeepsTheStartAndChangesTheEnd() {
        var selection = SessionSelection<String>()

        selection.clickedWithShift(row("e"), shown: row("c"), in: list)
        #expect(letters(selection) == "cde")

        selection.clickedWithShift(row("d"), shown: row("c"), in: list)
        #expect(letters(selection) == "cd")

        selection.clickedWithShift(row("a"), shown: row("c"), in: list)
        #expect(letters(selection) == "abc")
    }

    @Test func aRangeStartsAtTheRowOfTheLastClickWithCommandAndKeepsTheOtherRows() {
        var selection = SessionSelection<String>()

        selection.clickedWithCommand(row("c"), shown: row("a"), in: list)
        selection.clickedWithShift(row("e"), shown: row("a"), in: list)
        #expect(letters(selection) == "acde")

        selection.clickedWithShift(row("d"), shown: row("a"), in: list)
        #expect(letters(selection) == "acd")
    }

    @Test func aClickWithCommandAfterARangeAddsARowAndIsTheNextStart() {
        var selection = SessionSelection<String>()

        selection.clickedWithShift(row("b"), shown: row("a"), in: list)
        selection.clickedWithCommand(row("d"), shown: row("a"), in: list)
        #expect(letters(selection) == "abd")

        selection.clickedWithShift(row("e"), shown: row("a"), in: list)
        #expect(letters(selection) == "abde")
    }

    @Test func withADifferentScreenInTheWindowTheFirstClickWithShiftIsTheStart() {
        var selection = SessionSelection<String>()

        selection.clickedWithShift(row("b"), shown: nil, in: list)
        #expect(letters(selection) == "b")

        selection.clickedWithShift(row("d"), shown: nil, in: list)
        #expect(letters(selection) == "bcd")
    }

    // MARK: - More Havens

    @Test func aClickInADifferentHavenStartsANewSelection() {
        var selection = SessionSelection<String>()

        selection.clickedWithCommand(row("d"), shown: row("b"), in: list)
        selection.clickedWithCommand(row("f"), shown: row("b"), in: list)
        #expect(letters(selection) == "f")

        selection.clickedWithShift(row("d"), shown: row("b"), in: list)
        #expect(letters(selection) == "bcd")

        selection.clickedWithShift(row("g"), shown: row("b"), in: list)
        #expect(letters(selection) == "g")
    }

    @Test func aNewSelectionStartsFromTheSessionOfTheWindowInItsOwnHaven() {
        var selection = SessionSelection<String>()

        selection.clickedWithCommand(row("d"), shown: row("f"), in: list)
        #expect(letters(selection) == "d")

        selection.clickedWithCommand(row("g"), shown: row("f"), in: list)
        #expect(letters(selection) == "fg")
    }

    // MARK: - A list that changes

    @Test func aSessionThatLeavesTheListLeavesTheSelection() {
        var selection = SessionSelection<String>()

        selection.clickedWithShift(row("d"), shown: row("b"), in: list)

        #expect(letters(selection, in: list(without: "c")) == "bd")
        #expect(letters(selection, in: list(without: "bcd")) == "")
    }

    @Test func aRowThatComesBackCountsAgainWithNoClickInTheMeantime() {
        var selection = SessionSelection<String>()

        selection.clickedWithShift(row("d"), shown: row("b"), in: list)
        #expect(letters(selection, in: list(without: "cd")) == "b")
        #expect(letters(selection) == "bcd")

        selection.clickedWithCommand(row("a"), shown: row("b"), in: list(without: "cd"))
        #expect(letters(selection) == "ab")
    }

    @Test func aRangeForgetsTheRowsThatTheSidebarHides() {
        var selection = SessionSelection<String>()

        selection.clickedWithCommand(row("a"), shown: nil, in: list)
        selection.clickedWithCommand(row("c"), shown: nil, in: list)
        selection.clickedWithShift(row("d"), shown: nil, in: list(without: "a"))
        selection.clickedWithShift(row("e"), shown: nil, in: list)

        #expect(letters(selection) == "cde")
    }

    @Test func aStartThatLeftTheListGivesItsWorkToTheClickedRow() {
        var selection = SessionSelection<String>()
        selection.clickedWithCommand(row("b"), shown: nil, in: list)
        selection.clickedWithCommand(row("a"), shown: nil, in: list)

        selection.clickedWithShift(row("d"), shown: nil, in: list(without: "a"))
        #expect(letters(selection) == "bd")

        selection.clickedWithShift(row("e"), shown: nil, in: list(without: "a"))
        #expect(letters(selection) == "bde")
    }

    @Test func aNewSessionInTheMiddleOfARangeIsNotSelected() {
        var selection = SessionSelection<String>()

        selection.clickedWithShift(row("d"), shown: row("b"), in: list(without: "c"))

        #expect(letters(selection) == "bd")
    }

    @Test func clearLeavesNoSelectionAndNoStart() {
        var selection = SessionSelection<String>()
        selection.clickedWithCommand(row("d"), shown: row("b"), in: list)

        selection.clear()

        #expect(selection == SessionSelection())
        #expect(letters(selection) == "")
    }
}
