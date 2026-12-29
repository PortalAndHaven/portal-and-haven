import Foundation
import Synchronization
import Testing
@testable import HavenClient
@testable import HavenCore
@testable import HavenLink
@testable import HavenWire

// The demo answers the same connections as a real Haven. So these tests use the connection of the
// sessions list and the stream of a terminal, as Portal does.
struct DemoHavenTests {
    private final class Portal: Sendable {
        let connection: HavenConnection
        private let last = Mutex(HavenSnapshot())

        init(_ demo: DemoHaven) {
            connection = HavenConnection(demo: demo, name: "iPhone", device: .iPhone)
            connection.onChange = { [self] snapshot in last.withLock { $0 = snapshot } }
            connection.start()
        }

        var snapshot: HavenSnapshot { last.withLock { $0 } }

        func session(_ name: String) -> SessionSummary? {
            snapshot.sessions.first { $0.name == name }
        }

        func wait(until condition: (HavenSnapshot) -> Bool) async -> Bool {
            let deadline = ContinuousClock.now + .seconds(5)
            while ContinuousClock.now < deadline {
                if condition(snapshot) {
                    return true
                }
                try? await Task.sleep(for: .milliseconds(5))
            }
            return false
        }
    }

    private final class Terminal: Sendable {
        let stream: SessionStream
        private let output = Mutex("")
        private let end = Mutex<SessionStream.End?>(nil)

        init(_ session: SessionID, of demo: DemoHaven) {
            stream = SessionStream(session: session, route: .demo(demo))
            stream.onOutput = { [self] data in output.withLock { $0 += String(decoding: data, as: UTF8.self) } }
            stream.onEnd = { [self] end in self.end.withLock { $0 = end } }
            stream.layoutChanged(to: TerminalSize(columns: 60, rows: 24))
            stream.engineChanged(columns: 60, rows: 24)
        }

        // The text of the last screen, without the sequences of the terminal.
        var screen: String {
            let last = output.withLock { $0 }.components(separatedBy: "\u{1B}[3J").last ?? ""
            return last.replacing(#/\u{1B}\[[?0-9;]*[a-zA-Z]/#, with: "")
        }

        var ended: SessionStream.End? { end.withLock { $0 } }

        func type(_ text: String) {
            stream.typed(Data(text.utf8))
        }

        func wait(for text: String) async -> Bool {
            await wait { $0.screen.contains(text) }
        }

        func wait(until condition: (Terminal) -> Bool) async -> Bool {
            let deadline = ContinuousClock.now + .seconds(5)
            while ContinuousClock.now < deadline {
                if condition(self) {
                    return true
                }
                try? await Task.sleep(for: .milliseconds(5))
            }
            return false
        }
    }

    private func start() async throws -> (demo: DemoHaven, portal: Portal) {
        let demo = DemoHaven(workTime: .milliseconds(20))
        let portal = Portal(demo)
        try #require(await portal.wait { $0.isLoaded })
        return (demo, portal)
    }

    // MARK: - The sessions list

    @Test func theDemoShowsTheProjectsAndTheSessionsOfTheDrawings() async throws {
        let (demo, portal) = try await start()
        defer { demo.close() }
        let snapshot = portal.snapshot

        #expect(snapshot.haven?.name == "Demo Mac")
        #expect(snapshot.projects.map(\.name) == ["Acme Booking API", "Acme Admin Portal", "Northwind Webshop", "Bluefin Gateway"])
        #expect(snapshot.sidebarSessions().count == 9)
        #expect(snapshot.sessionsThatNeedTheUser.map(\.name) == ["TT-412 payment retry", "NW-88 checkout tax"])
        #expect(snapshot.projects[0].groups?.map(\.name) == ["PR Reviews"])
        #expect(snapshot.addresses.isEmpty)
        #expect(snapshot.devices.isEmpty)
    }

    @Test func theUserCanChangeTheProjectsAndTheGroups() async throws {
        let (demo, portal) = try await start()
        defer { demo.close() }
        let project = try #require(portal.snapshot.projects.first)

        let added = try #require(await portal.connection.addProject(name: "New shop", folder: "/Users/demo/New shop"))
        try await portal.connection.renameProject(project.id, to: "Booking")
        let group = try #require(await portal.connection.addGroup(to: added, name: "Reviews"))
        try await portal.connection.renameGroup(group, to: "Checks")
        try await portal.connection.orderProjects([added, project.id])

        #expect(await portal.wait { $0.projects.first?.id == added })
        #expect(portal.snapshot.projects[1].name == "Booking")
        #expect(portal.snapshot.projects[0].groups?.map(\.name) == ["Checks"])

        try await portal.connection.removeProject(project.id)

        #expect(await portal.wait { $0.project(project.id) == nil && !$0.sessions.contains { $0.project == project.id } })
    }

    @Test func aSessionMovesToADifferentPlace() async throws {
        let (demo, portal) = try await start()
        defer { demo.close() }
        let session = try #require(portal.session("NW-91 product search"))
        let booking = portal.snapshot.projects[0]
        let group = try #require(booking.groups?.first)

        try await portal.connection.moveSession(session.id, to: booking.id, group: group.id)
        #expect(await portal.wait { $0.listedSessions(of: booking.id, group: group.id).map(\.name) == ["PR 228 refund flow", "PR 231 retry logic", "NW-91 product search"] })

        let first = try #require(portal.session("TT-412 payment retry"))
        try await portal.connection.moveSession(session.id, to: booking.id, group: nil, before: first.id)
        #expect(await portal.wait { $0.listedSessions(of: booking.id, group: nil).map(\.name) == ["NW-91 product search", "TT-412 payment retry", "TT-398 refund emails"] })
        #expect(portal.snapshot.listedSessions(of: portal.snapshot.projects[2].id).map(\.name) == ["NW-88 checkout tax", "Shell"])
    }

    @Test(arguments: [false, true])
    func aRemovedGroupKeepsOrEndsItsSessions(endsSessions: Bool) async throws {
        let (demo, portal) = try await start()
        defer { demo.close() }
        let project = portal.snapshot.projects[0]
        let group = try #require(project.groups?.first)

        try await portal.connection.removeGroup(group.id, endsSessions: endsSessions)

        let left = ["TT-412 payment retry", "TT-398 refund emails"]
        let expected = endsSessions ? left : ["PR 228 refund flow", "PR 231 retry logic"] + left
        #expect(await portal.wait { $0.listedSessions(of: project.id).map(\.name) == expected && $0.project(project.id)?.groups == [] })
    }

    @Test func theUserCanRenameEndCloseAndContinueASession() async throws {
        let (demo, portal) = try await start()
        defer { demo.close() }
        let search = try #require(portal.session("NW-91 product search"))
        let limits = try #require(portal.session("BL-17 rate limits"))

        try await portal.connection.renameSession(search.id, to: "Search")
        #expect(await portal.wait { $0.session(search.id)?.name == "Search" })
        try await portal.connection.endSession(search.id)
        #expect(await portal.wait { $0.session(search.id) == nil })

        let continued = try #require(await portal.connection.continueSession(limits.id, size: .fallback))
        #expect(await portal.wait { $0.session(limits.id) == nil && $0.sessionThatContinues(limits.id)?.id == continued })
        #expect(portal.snapshot.session(continued)?.state == .done)
    }

    @Test func aNewSessionStartsWithTheTextOfItsTemplate() async throws {
        let (demo, portal) = try await start()
        defer { demo.close() }
        let project = portal.snapshot.projects[1].id

        let terminal = try #require(await portal.connection.startSession(in: project, program: .terminal, size: .fallback))
        let review = try #require(await portal.connection.startSession(in: project, program: .claudeCode, size: .fallback, text: "/review-pr 12"))

        #expect(await portal.wait { $0.session(terminal)?.state == .terminal && $0.session(review)?.state == .done })
        let screen = Terminal(review, of: demo)
        #expect(await screen.wait(for: "> /review-pr 12"))
        #expect(await screen.wait(for: DemoSession.note))
    }

    @Test func theTemplatesAndTheColorsChange() async throws {
        let (demo, portal) = try await start()
        defer { demo.close() }
        let first = try #require(portal.snapshot.templates?.templates.first)

        try await portal.connection.saveTemplate(Template(name: "Fix the tests", program: .claudeCode, text: "Fix the tests."))
        try await portal.connection.removeTemplate(first.id)
        try await portal.connection.orderTemplates(.byHand)
        try await portal.connection.changeColorsAndFont(to: .portalLight)

        #expect(await portal.wait { $0.templates?.templates.map(\.name) == ["Pick up Jira ticket", "Review PR", "Fix the tests"] && $0.templates?.order == .byHand })
        #expect(await portal.wait { $0.colorsAndFont == .portalLight })
        #expect(try await portal.connection.appearance().contains("background = #000000"))
    }

    @Test func aRequestForARealMacGetsAReason() async throws {
        let (demo, portal) = try await start()
        defer { demo.close() }

        await #expect(throws: HavenRequestError.failed("This isn't part of the demo. It works with Haven on your own Mac.")) {
            try await portal.connection.renameHaven(to: "New name")
        }
        await #expect(throws: HavenRequestError.failed("A project needs a name.")) {
            _ = try await portal.connection.addProject(name: " ", folder: "/Users/demo")
        }
    }

    @Test func theFoldersOfANewProjectAreSamples() async throws {
        let (demo, portal) = try await start()
        defer { demo.close() }

        let home = try await portal.connection.folders()
        let inside = try await portal.connection.folders(in: "/Users/demo/Documents")

        #expect(home.path == home.home)
        #expect(home.folders.contains("Acme Booking API"))
        #expect(inside.folders.isEmpty)
    }

    // MARK: - The files

    @Test func aFileOfASampleTextOpensAndADifferentFileGetsAReason() async throws {
        let (demo, portal) = try await start()
        defer { demo.close() }
        let session = try #require(portal.session("TT-412 payment retry")).id
        let folder = FileManager.default.temporaryDirectory.appending(path: "demo-files-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: folder) }
        let files = OpenedFiles(folder: folder)

        let file = try await portal.connection.open("app/Services/PaymentService.php", of: session, into: files)

        #expect(file.name == "PaymentService.php")
        #expect(try String(contentsOf: file.url, encoding: .utf8) == DemoFile.paymentService.text)
        await #expect(throws: HavenRequestError.self) {
            _ = try await portal.connection.open("/etc/hosts", of: session, into: files)
        }
    }

    // MARK: - The terminals

    @Test(arguments: ["\r", "1", "2"])
    func theAnswerToTheQuestionGivesTheResult(key: String) async throws {
        let (demo, portal) = try await start()
        defer { demo.close() }
        let session = try #require(portal.session("TT-412 payment retry")).id
        let terminal = Terminal(session, of: demo)
        #expect(await terminal.wait(for: "Do you want to proceed?"))
        #expect(terminal.screen.contains("❯ 1. Yes"))

        terminal.type(key)

        #expect(await terminal.wait(for: "The migration ran and the 12 tests pass."))
        #expect(terminal.screen.contains(DemoSession.note))
        #expect(await portal.wait { $0.session(session)?.state == .done && $0.sessionsThatNeedTheUser.count == 1 })
    }

    @Test(arguments: ["3", "\u{1B}", "\u{1B}[B\u{1B}[B\r", "\u{1B}OA\r"])
    func aNoToTheQuestionRunsNoMigration(keys: String) async throws {
        let (demo, portal) = try await start()
        defer { demo.close() }
        let session = try #require(portal.session("TT-412 payment retry")).id
        let terminal = Terminal(session, of: demo)
        #expect(await terminal.wait(for: "Do you want to proceed?"))

        terminal.type(keys)

        #expect(await terminal.wait(for: "The migration didn't run."))
        #expect(await portal.wait { $0.session(session)?.state == .done })
    }

    @Test func aTextOfTheUserShowsAndRunsNothing() async throws {
        let (demo, portal) = try await start()
        defer { demo.close() }
        let shell = Terminal(try #require(portal.session("Shell")).id, of: demo)
        let search = Terminal(try #require(portal.session("NW-91 product search")).id, of: demo)
        #expect(await shell.wait(for: "nothing to commit"))
        #expect(await search.wait(for: "? for shortcuts"))

        shell.type("rm -rf ~")
        #expect(await shell.wait(for: "% rm -rf ~"))
        #expect(!shell.screen.contains(DemoSession.note))
        shell.type("\r")
        #expect(await shell.wait(for: DemoSession.note))

        search.type("Add a filterr\u{7F}\r")
        #expect(await search.wait(for: "> Add a filter"))
        #expect(await search.wait(for: DemoSession.note))
    }

    // A program could make the terminal do something with such a text.
    @Test func aPastedControlCharacterDoesNotReachTheScreen() async throws {
        let (demo, portal) = try await start()
        defer { demo.close() }
        let shell = Terminal(try #require(portal.session("Shell")).id, of: demo)
        #expect(await shell.wait(for: "nothing to commit"))

        shell.type("one\u{7}two\nthree")

        #expect(await shell.wait(for: "% onetwo three"))
    }

    @Test func twoWindowsOfOneSessionShowTheSameText() async throws {
        let (demo, portal) = try await start()
        defer { demo.close() }
        let id = try #require(portal.session("Shell")).id
        let first = Terminal(id, of: demo)
        let second = Terminal(id, of: demo)
        #expect(await first.wait(for: "nothing to commit"))
        #expect(await second.wait(for: "nothing to commit"))

        first.type("hello")

        #expect(await second.wait(for: "% hello"))
    }

    @Test func theTerminalClosesAtTheEndOfItsSession() async throws {
        let (demo, portal) = try await start()
        defer { demo.close() }
        let id = try #require(portal.session("Shell")).id
        let terminal = Terminal(id, of: demo)
        #expect(await terminal.wait(for: "nothing to commit"))

        try await portal.connection.endSession(id)

        #expect(await terminal.wait { $0.ended == .programEnded(code: 0) })
    }

    @Test func theScreenComesBackAfterThePortalWasInTheBackground() async throws {
        let (demo, portal) = try await start()
        defer { demo.close() }
        let session = try #require(portal.session("NW-91 product search")).id
        try await portal.connection.renameSession(session, to: "Search")

        portal.connection.stop()
        let again = Portal(demo)

        #expect(await again.wait { $0.session(session)?.name == "Search" })
    }

    @Test func aClosedDemoAnswersNothing() async throws {
        let (demo, portal) = try await start()

        demo.close()

        await #expect(throws: HavenRequestError.self) {
            try await portal.connection.renameSession(try #require(portal.session("Shell")).id, to: "Different")
        }
    }

    // MARK: - The rows of a text

    @Test(arguments: [20, 44, 53, 80])
    func noRowIsWiderThanTheWindow(columns: Int) {
        let state = DemoState(haven: HavenInfo(id: UUID(), name: "Demo Mac"))

        for summary in state.sessions where !summary.isEnded {
            var session = DemoSession(of: summary)
            _ = session.type(Array("A long text of the user with an emoji 🙂 and 漢字".utf8))
            let screen = String(decoding: session.screen(columns: columns, rows: 24), as: UTF8.self)
            let rows = screen.replacing(#/\u{1B}\[[?0-9;]*[a-zA-Z]/#, with: "").components(separatedBy: "\r\n")
            #expect(rows.allSatisfy { $0.reduce(0) { $0 + $1.cells } <= columns })
            #expect(rows.count >= 24)
        }
    }

    @Test func aLongLineWrapsAtAWordBelowItsText() {
        let rows = DemoLine.said("The migration is ready. I run it next.").rows(columns: 20)

        #expect(rows.map { $0.map(\.text).joined() } == ["● The migration is ", "  ready. I run it ", "  next."])
    }
}
