import Foundation
import Testing
@testable import HavenClient

// The search with Cmd+F in the terminal of a session.
struct FindInSessionTests {
    private func search(_ text: String, total: Int?, chosen: Int? = nil) -> FindInSession {
        var find = FindInSession()
        _ = find.typed(text)
        _ = find.reported(total: total)
        find.reported(chosen: chosen)
        return find
    }

    @Test func eachTypedTextGoesToTheEngine() {
        var find = FindInSession()

        #expect(find.typed("tax") == "search:tax")
        #expect(find.typed("a: b") == "search:a: b")
        #expect(find.typed("") == "search:")
    }

    @Test func theFirstReportWithAMatchChoosesTheNewestMatch() {
        var find = FindInSession()
        _ = find.typed("tax")

        #expect(find.reported(total: nil) == nil)
        #expect(find.reported(total: 0) == nil)
        #expect(find.reported(total: 1) == "navigate_search:next")
        #expect(find.reported(total: 5) == nil)
    }

    @Test func aNewTextChoosesItsNewestMatchAgain() {
        var find = search("tax", total: 5, chosen: 3)

        _ = find.typed("taxes")

        #expect(find.count == nil)
        #expect(find.reported(total: 2) == "navigate_search:next")
    }

    @Test func aLateReportAfterTheTextIsGoneChoosesNothing() {
        var find = search("tax", total: 5, chosen: 0)

        _ = find.typed("")

        #expect(find.reported(total: 5) == nil)
        #expect(find.count == nil)
        #expect(!find.hasMatches)
    }

    @Test func theCountStartsAtOne() {
        #expect(search("tax", total: 5, chosen: 0).count == "1 of 5")
        #expect(search("tax", total: 5, chosen: 4).count == "5 of 5")
    }

    @Test func aTextWithNoMatchShowsNoResults() {
        let find = search("vat", total: 0)

        #expect(find.count == "No results")
        #expect(!find.hasMatches)
    }

    @Test func theCountWaitsForTheChosenMatch() {
        let find = search("tax", total: 5)

        #expect(find.count == nil)
        #expect(find.hasMatches)
    }

    @Test func theOlderMatchIsTheNextOneOfTheEngine() {
        #expect(FindInSession.Direction.older.engineAction == "navigate_search:next")
        #expect(FindInSession.Direction.newer.engineAction == "navigate_search:previous")
    }
}

// The scroll that shows a match below the box.
struct ScrollBelowTheFindBoxTests {
    private typealias Position = ScrollBelowTheFindBox.Position

    private let end = Position(offset: 250, visible: 50, total: 300)

    private func scroll(from start: ScrollBelowTheFindBox.Position?) -> ScrollBelowTheFindBox {
        var scroll = ScrollBelowTheFindBox()
        scroll.asked(at: start, time: 10)
        return scroll
    }

    @Test func aMatchOnTheTopLineMovesBelowTheBox() {
        var scroll = scroll(from: end)

        #expect(scroll.reported(Position(offset: 150, visible: 50, total: 300), time: 10.1, linesBelowTheTop: 4) == "scroll_page_lines:-4")
    }

    @Test func theOwnScrollOfPortalGivesNoSecondOne() {
        var scroll = scroll(from: end)
        _ = scroll.reported(Position(offset: 150, visible: 50, total: 300), time: 10.1, linesBelowTheTop: 4)

        #expect(scroll.reported(Position(offset: 146, visible: 50, total: 300), time: 10.2, linesBelowTheTop: 4) == nil)
    }

    @Test func aReportOfTheSamePlaceWaitsForTheScroll() {
        var scroll = scroll(from: end)

        #expect(scroll.reported(end, time: 10.05, linesBelowTheTop: 4) == nil)
        #expect(scroll.reported(Position(offset: 150, visible: 50, total: 300), time: 10.1, linesBelowTheTop: 4) == "scroll_page_lines:-4")
    }

    @Test func aMatchNearTheEndOfTheTextStaysInView() {
        var scroll = scroll(from: Position(offset: 100, visible: 50, total: 300))

        #expect(scroll.reported(end, time: 10.1, linesBelowTheTop: 4) == nil)
    }

    @Test func aLaterScrollOfTheUserStaysAsItIs() {
        var scroll = scroll(from: end)

        #expect(scroll.reported(Position(offset: 240, visible: 50, total: 300), time: 12, linesBelowTheTop: 4) == nil)
    }

    @Test func aScrollWithNoSearchStaysAsItIs() {
        var scroll = ScrollBelowTheFindBox()

        #expect(scroll.reported(Position(offset: 240, visible: 50, total: 300), time: 10, linesBelowTheTop: 4) == nil)
    }
}
