import Foundation
import Testing
@testable import HavenClient
@testable import HavenCore
@testable import HavenLink
@testable import HavenWire

// The words of the menu for more selected sessions.
struct SelectedSessionsMenuTests {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func session(_ letter: Character, exitCode: Int32? = nil, closed: Bool = false) -> SessionSummary {
        let end = exitCode == nil ? nil : start.addingTimeInterval(60)
        return SessionSummary(
            id: SessionID(String(repeating: letter, count: 8))!,
            project: UUID(),
            program: .claudeCode,
            command: [],
            folder: "/",
            name: nil,
            earlierNames: [],
            programCanChangeTheName: true,
            startedAt: start,
            endedAt: end,
            exitCode: exitCode,
            closedAt: closed ? end : nil,
            windows: 0
        )
    }

    @Test func sessionsThatRunHaveNoClose() {
        let menu = SelectedSessionsMenu([session("a"), session("b"), session("c"), session("d")])

        #expect(menu.moveTitle == "Move 4 sessions to")
        #expect(menu.endTitle == "End 4 sessions…")
        #expect(menu.closeTitle == nil)
    }

    @Test func anEndedSessionInTheSelectionClosesAndTheOthersEnd() {
        let menu = SelectedSessionsMenu([session("a"), session("b", exitCode: 1), session("c")])

        #expect(menu.moveTitle == "Move 3 sessions to")
        #expect(menu.endTitle == "End 2 sessions…")
        #expect(menu.closeTitle == "Close 1 ended session")
        #expect(menu.running.map(\.id.rawValue) == ["aaaaaaaa", "cccccccc"])
        #expect(menu.ended.map(\.id.rawValue) == ["bbbbbbbb"])
    }

    @Test func oneSessionThatRunsHasNoPlural() {
        let menu = SelectedSessionsMenu([session("a"), session("b", exitCode: 1), session("c", exitCode: 1)])

        #expect(menu.endTitle == "End 1 session…")
        #expect(menu.closeTitle == "Close 2 ended sessions")
    }

    @Test func onlyEndedSessionsHaveNoEnd() {
        let menu = SelectedSessionsMenu([session("a", exitCode: 1), session("b", exitCode: 1)])

        #expect(menu.endTitle == nil)
        #expect(menu.closeTitle == "Close 2 sessions")
    }

    @Test func aSessionThatTheUserClosedBeforeHasNothingToClose() {
        let menu = SelectedSessionsMenu([session("a"), session("b", exitCode: 1, closed: true)])

        #expect(menu.moveTitle == "Move 2 sessions to")
        #expect(menu.endTitle == "End 1 session…")
        #expect(menu.closeTitle == nil)
    }
}
