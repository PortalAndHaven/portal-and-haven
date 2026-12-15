import Foundation
import Testing
@testable import HavenClient
@testable import HavenCore
@testable import HavenLink
@testable import HavenWire

struct SessionSearchTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let booking = Project(id: UUID(), name: "Acme Booking API", folder: "/Users/someone/booking")
    private let webshop = Project(id: UUID(), name: "Northwind Webshop", folder: "/Users/someone/webshop")

    private func session(
        _ id: String,
        name: String?,
        in project: Project,
        earlierNames: [String] = [],
        program: SessionProgram = .claudeCode,
        activity: SessionActivity? = nil,
        startedAt: TimeInterval = 0
    ) -> SessionSummary {
        SessionSummary(
            id: SessionID(id)!,
            project: project.id,
            program: program,
            command: [],
            folder: project.folder,
            name: name,
            earlierNames: earlierNames,
            programCanChangeTheName: true,
            startedAt: now.addingTimeInterval(startedAt),
            endedAt: nil,
            exitCode: nil,
            windows: 0,
            activity: activity
        )
    }

    private func snapshot(_ sessions: [SessionSummary]) -> HavenSnapshot {
        var snapshot = HavenSnapshot()
        snapshot.apply(.state(LinkState(projects: [booking, webshop], sessions: sessions)))
        return snapshot
    }

    @Test func theSearchFindsAPartOfANameWithNoCaseOrAccent() {
        let refund = session("aaaaaaaa", name: "TT-398 Refund emails", in: booking)
        let accent = session("bbbbbbbb", name: "Café ordering", in: webshop)
        let snapshot = snapshot([refund, accent])

        #expect(snapshot.sessions(matching: SessionSearch("refund")).map(\.id) == [refund.id])
        #expect(snapshot.sessions(matching: SessionSearch("tt-398")).map(\.id) == [refund.id])
        #expect(snapshot.sessions(matching: SessionSearch("cafe")).map(\.id) == [accent.id])
    }

    @Test func theSearchFindsAnEarlierNameOfASession() {
        let renamed = session("aaaaaaaa", name: "Checkout", in: webshop, earlierNames: ["NW-88 checkout tax"])
        let other = session("bbbbbbbb", name: "Shell", in: webshop)

        let found = snapshot([renamed, other]).sessions(matching: SessionSearch("NW-88"))

        #expect(found.map(\.id) == [renamed.id])
    }

    @Test func theSearchFindsEachSessionOfAProjectByTheNameOfTheProject() {
        let first = session("aaaaaaaa", name: "TT-412 payment retry", in: booking, startedAt: 0)
        let second = session("bbbbbbbb", name: "TT-398 refund emails", in: booking, startedAt: 10)
        let other = session("cccccccc", name: "NW-88 checkout tax", in: webshop)

        let found = snapshot([first, second, other]).sessions(matching: SessionSearch("booking"))

        #expect(found.map(\.id) == [first.id, second.id])
    }

    @Test func aSessionWithNoNameIsFoundByTheNameOfItsProgram() {
        let unnamed = session("aaaaaaaa", name: nil, in: webshop)

        let found = snapshot([unnamed]).sessions(matching: SessionSearch("claude"))

        #expect(found.map(\.id) == [unnamed.id])
    }

    @Test func anEmptySearchFindsEachSessionAndSpacesDoNotCount() {
        let first = session("aaaaaaaa", name: "One", in: booking)
        let second = session("bbbbbbbb", name: "Two", in: webshop)
        let snapshot = snapshot([first, second])

        #expect(SessionSearch("   ").isEmpty)
        #expect(snapshot.sessions(matching: SessionSearch("   ")).count == 2)
        #expect(snapshot.sessions(matching: SessionSearch("  two ")).map(\.id) == [second.id])
        #expect(snapshot.sessions(matching: SessionSearch("billing")).isEmpty)
    }

    @Test func theSearchFindsAnEndedSessionThatLeftTheSidebar() {
        var ended = session("aaaaaaaa", name: "TT-401 invoice export", in: booking)
        ended.endedAt = now.addingTimeInterval(60)
        ended.exitCode = 0
        let running = session("bbbbbbbb", name: "TT-402 invoice totals", in: booking, startedAt: 10)
        let snapshot = snapshot([ended, running])

        let found = snapshot.sessions(matching: SessionSearch("invoice"))

        #expect(!ended.isInSidebar)
        #expect(found.map(\.id) == [ended.id, running.id])
        #expect(snapshot.sessions(matching: SessionSearch("")).map(\.id) == [running.id])
        #expect(snapshot.overviewBlocks.count == 1)
    }

    @Test func theOverviewPutsEachSessionInOneBlockInTheOrderOfTheSidebar() {
        let waiting = session("aaaaaaaa", name: "TT-412 payment retry", in: booking, activity: .needsInput, startedAt: 0)
        let working = session("bbbbbbbb", name: "TT-398 refund emails", in: booking, activity: .working, startedAt: 10)
        let done = session("cccccccc", name: "NW-91 product search", in: webshop, activity: .done)
        let shell = session("dddddddd", name: "Shell", in: webshop, program: .terminal, startedAt: 10)

        let blocks = snapshot([shell, done, working, waiting]).overviewBlocks

        #expect(blocks.needsYou.map(\.id) == [waiting.id])
        #expect(blocks.working.map(\.id) == [working.id])
        #expect(blocks.others.map(\.id) == [done.id, shell.id])
        #expect(blocks.count == 4)
    }
}
