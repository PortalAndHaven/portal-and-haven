import Foundation
import HavenTestSupport
import Testing
@testable import HavenCore
@testable import HavenMCP

// The haven tool in a conversation of Claude Code that moved to the background. The variables name a
// different session there.
struct BackgroundCommandTests {
    private static let job = "1ebb2a39"

    // A session in the group Reviews whose conversation moved, and the session that the variables name.
    private func makeSessions(_ haven: ToolHaven) throws -> (moved: String, wrong: String) {
        let wrong = try haven.startTerminal("wrong")
        try haven.run("group", "add", "Reviews", "-p", "Shop")
        let moved = try #require(haven.json(haven.run("start", "--detached", "--json", "-g", "Reviews", "--", "sleep 60"))["id"]?.text)
        try haven.run("report", "started", "--tool", "claude-code", "--conversation", "before", inside: moved)
        try haven.run("report", "started", "--tool", "claude-code", "--conversation", "other", inside: wrong)
        try haven.run("report", "started", "--tool", "claude-code", "--moved-from", "before", inside: wrong, job: Self.job)
        return (moved, wrong)
    }

    private func state(of session: String, _ haven: ToolHaven) throws -> String? {
        try haven.json(haven.run("status", session, "--json"))["state"]?.text
    }

    @Test func aReportGoesToTheSessionOfTheConversation() throws {
        let haven = try ToolHaven()
        defer { haven.cleanUp() }
        let (moved, wrong) = try makeSessions(haven)
        let before = try state(of: wrong, haven)

        let result = try haven.run("report", "working", "--tool", "claude-code", inside: wrong, job: Self.job)

        #expect(result.output + result.errors == "")
        #expect(try state(of: moved, haven) == "working")
        #expect(try state(of: wrong, haven) == before)
    }

    @Test func aConversationThatNeverHadASessionReportsForNone() throws {
        let haven = try ToolHaven()
        defer { haven.cleanUp() }
        let (moved, wrong) = try makeSessions(haven)
        let before = try [state(of: moved, haven), state(of: wrong, haven)]

        let result = try haven.run("report", "working", "--tool", "claude-code", inside: wrong, job: "00000000")

        #expect(result.code == 0)
        #expect(try [state(of: moved, haven), state(of: wrong, haven)] == before)
    }

    @Test func aNewSessionGoesToThePlaceOfTheConversation() throws {
        let haven = try ToolHaven()
        defer { haven.cleanUp() }
        let (_, wrong) = try makeSessions(haven)
        try haven.run("template", "add", "Plain", "--program", "terminal")

        let nextTo = try haven.json(haven.run("start", "--detached", "--json", "-t", "Plain", inside: wrong, job: Self.job))
        let ofNoSession = try haven.json(haven.run("start", "--detached", "--json", "-t", "Plain", inside: wrong, job: "00000000", folder: "/usr"))

        #expect(nextTo["group"] == "Reviews")
        #expect(ofNoSession["project"] == "Home folder")
    }

    @Test func theInstructionsNameTheSessionOfTheConversation() throws {
        let haven = try ToolHaven()
        defer { haven.cleanUp() }
        let (moved, wrong) = try makeSessions(haven)
        let server = try ToolServer(haven, inside: wrong, job: Self.job)
        defer { _ = server.close() }
        let ofNoSession = try ToolServer(haven, inside: wrong, job: "00000000")
        defer { _ = ofNoSession.close() }

        #expect(try server.ask("initialize")["instructions"]?.text?.contains("You run in the session \(moved).") == true)
        #expect(try ofNoSession.ask("initialize")["instructions"]?.text?.contains("You run in the session") == false)
    }
}
