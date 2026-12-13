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
        #expect(session.toolOfTheProgram == nil)
        #expect(session.continues == nil)
    }

    private func continued(_ ended: StoredSession) -> StoredSession {
        ended.continued(as: .random(), tool: "claude-code", program: .claudeCode, command: ["/bin/zsh", "-l", "-i", "-c", "claude --resume 'a'"], at: .now)
    }

    @Test func aContinuedSessionKeepsTheTitleOfTheEndedOneUntilItsProgramSetsATitle() {
        var ended = session()
        ended.setTitle("Fix payment retry")
        var new = continued(ended)

        new.setTitle(nil)
        new.setTitle("")
        let nameWithoutATitleOfTheProgram = new.name
        new.setTitle("Retry with a queue")

        #expect(nameWithoutATitleOfTheProgram == "Fix payment retry")
        #expect(new.name == "Retry with a queue")
        #expect(new.earlierNames == ["Fix payment retry"])
    }

    @Test func aProgramThatSetATitleCanRemoveItAgain() {
        var ended = session()
        ended.setTitle("Fix payment retry")
        var new = continued(ended)

        new.setTitle("Retry with a queue")
        new.setTitle(nil)

        #expect(new.name == nil)
    }

    @Test func aContinuedSessionOfAnEndedOneWithoutATitleTakesEachTitle() {
        var new = continued(session())

        new.setTitle("Retry with a queue")
        new.setTitle(nil)

        #expect(new.name == nil)
        #expect(new.earlierNames == ["Retry with a queue"])
    }

    @Test func theFileKeepsThatAContinuedSessionHasTheTitleOfTheEndedOne() throws {
        var ended = session()
        ended.setTitle("Fix payment retry")
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        var fromTheFile = try decoder.decode(StoredSession.self, from: encoder.encode(continued(ended)))
        fromTheFile.setTitle(nil)

        #expect(fromTheFile.name == "Fix payment retry")
        #expect(fromTheFile.continues == ended.id)
        #expect(fromTheFile.toolOfTheProgram == "claude-code")
    }
}
