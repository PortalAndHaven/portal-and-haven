import Foundation
import Testing
@testable import HavenCore
@testable import HavenDaemon
@testable import HavenLink

struct StoredSessionTests {
    private func session() -> StoredSession {
        StoredSession(id: .random(), project: UUID(), program: .claudeCode, command: ["claude"], folder: "/Users/someone", startedAt: .now)
    }

    @Test func theNameIsTheTitleOfTheProgram() {
        var session = session()

        session.setTitle("FCT-12 fix the login")

        #expect(session.name == "FCT-12 fix the login")
        #expect(session.earlierNames.isEmpty)
    }

    @Test func aNameFromTheUserWinsOverTheTitle() {
        var session = session()
        session.setTitle("claude")

        session.rename(to: "Review of the shop")
        session.setTitle("FCT-12")

        #expect(session.name == "Review of the shop")
        #expect(session.earlierNames == ["claude"])
    }

    @Test func theSwitchGivesTheTitleOfTheProgramBack() {
        var session = session()
        session.setTitle("claude")
        session.rename(to: "Review of the shop")
        session.setTitle("FCT-12")

        session.letTheProgramChangeTheName(true)

        #expect(session.name == "FCT-12")
        #expect(session.earlierNames == ["claude", "Review of the shop"])
    }

    @Test func aSearchFindsASessionByEachNameThatItHad() {
        var session = session()
        session.setTitle("FCT-12 fix the login")
        session.setTitle("PR 88 review")

        #expect(session.hasName(with: "fct-12"))
        #expect(session.hasName(with: "pr 88"))
        #expect(!session.hasName(with: "FCT-13"))
    }

    @Test func aNameThatComesBackIsNotAnEarlierName() {
        var session = session()
        session.setTitle("one")
        session.setTitle("two")

        session.setTitle("one")

        #expect(session.name == "one")
        #expect(session.earlierNames == ["two"])
    }

    @Test func anEmptyTitleIsNoTitle() {
        var session = session()
        session.setTitle("one")

        session.setTitle("")

        #expect(session.name == nil)
        #expect(session.earlierNames == ["one"])
    }

    @Test func onlyTheNewestEarlierNamesStay() {
        var session = session()

        for number in 1...30 {
            session.setTitle("name \(number)")
        }

        #expect(session.earlierNames.count == StoredSession.mostEarlierNames)
        #expect(session.earlierNames.first == "name 10")
        #expect(session.earlierNames.last == "name 29")
    }

    @Test func aSessionOfAFileOfBeforeTheReportsHasNoToolAndNoConversation() throws {
        let line = "{\"command\":[\"claude\"],\"earlierNames\":[],\"folder\":\"/Users/someone\",\"id\":\"abcdefgh\",\"program\":\"claude_code\",\"programCanChangeTheName\":true,\"project\":\"\(UUID().uuidString)\",\"startedAt\":\"2026-12-01T10:00:00Z\"}"
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        let session = try decoder.decode(StoredSession.self, from: Data(line.utf8))

        #expect(session.tool == nil)
        #expect(session.conversation == nil)
    }
}
