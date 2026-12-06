import Foundation
import Testing
@testable import HavenClient
@testable import HavenCore
@testable import HavenLink
@testable import HavenWire

struct HavenSnapshotTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let home = Project(id: UUID(), name: "Home folder", folder: "/Users/someone", isHomeFolder: true)
    private let shop = Project(id: UUID(), name: "Shop", folder: "/Users/someone/shop")

    private func session(_ id: String, in project: Project, startedAt: TimeInterval, endedAt: TimeInterval? = nil) -> SessionSummary {
        SessionSummary(
            id: SessionID(id)!,
            project: project.id,
            program: .terminal,
            command: [],
            folder: project.folder,
            name: id,
            earlierNames: [],
            programCanChangeTheName: true,
            startedAt: now.addingTimeInterval(startedAt),
            endedAt: endedAt.map { now.addingTimeInterval($0) },
            exitCode: endedAt == nil ? nil : 0,
            windows: endedAt == nil ? 0 : nil
        )
    }

    @Test func theStateReplacesEverythingAndEachChangeReplacesOneItem() {
        var snapshot = HavenSnapshot()
        let first = session("aaaaaaaa", in: home, startedAt: -60)
        var renamed = shop
        renamed.name = "Webshop"

        snapshot.apply(.state(LinkState(projects: [home], sessions: [first], showEndedSessionsFor: .oneHour)))
        snapshot.apply(.projectChanged(shop))
        snapshot.apply(.projectChanged(renamed))
        snapshot.apply(.sessionChanged(session("bbbbbbbb", in: shop, startedAt: -30)))

        #expect(snapshot.isLoaded)
        #expect(snapshot.projects.map(\.name) == ["Home folder", "Webshop"])
        #expect(snapshot.sessions.map(\.id.rawValue) == ["aaaaaaaa", "bbbbbbbb"])
        #expect(snapshot.showEndedSessionsFor == .oneHour)
    }

    @Test func aRemovedProjectTakesItsSessionsWithIt() {
        var snapshot = HavenSnapshot()
        snapshot.apply(.state(LinkState(
            projects: [home, shop],
            sessions: [session("aaaaaaaa", in: home, startedAt: -60), session("bbbbbbbb", in: shop, startedAt: -30)],
            showEndedSessionsFor: .oneDay
        )))

        snapshot.apply(.removed(LinkRemoval(projects: [shop.id])))

        #expect(snapshot.projects == [home])
        #expect(snapshot.sessions.map(\.id.rawValue) == ["aaaaaaaa"])
    }

    @Test func anEndedSessionLeavesTheListAfterTheTimeOfTheSetting() {
        var snapshot = HavenSnapshot()
        snapshot.apply(.state(LinkState(
            projects: [home],
            sessions: [
                session("cccccccc", in: home, startedAt: -100),
                session("aaaaaaaa", in: home, startedAt: -7200, endedAt: -3700),
                session("bbbbbbbb", in: home, startedAt: -7000, endedAt: -600),
            ],
            showEndedSessionsFor: .oneHour
        )))

        let listed = snapshot.listedSessions(of: home.id, now: now)

        #expect(listed.map(\.id.rawValue) == ["bbbbbbbb", "cccccccc"])
    }

    @Test func asLongAsPossibleKeepsEachEndedSessionInTheList() {
        var snapshot = HavenSnapshot()
        snapshot.apply(.state(LinkState(
            projects: [home],
            sessions: [session("aaaaaaaa", in: home, startedAt: -900_000, endedAt: -800_000)],
            showEndedSessionsFor: .asLongAsPossible
        )))

        #expect(snapshot.listedSessions(of: home.id, now: now).count == 1)
    }

    @Test(arguments: [
        (code: Int32?.some(0), signal: Int32?.none, isError: false),
        (code: 1, signal: nil, isError: true),
        (code: 129, signal: nil, isError: false),
        (code: 143, signal: nil, isError: false),
        (code: 139, signal: nil, isError: true),
        (code: nil, signal: SIGHUP, isError: false),
        (code: nil, signal: SIGKILL, isError: false),
        (code: nil, signal: SIGSEGV, isError: true),
        (code: nil, signal: nil, isError: false),
    ])
    func anEndThroughHavenIsNoErrorAndACrashIs(code: Int32?, signal: Int32?, isError: Bool) {
        var ended = session("aaaaaaaa", in: home, startedAt: -60, endedAt: -10)
        ended.exitCode = code
        ended.exitSignal = signal

        #expect(ended.endedWithError == isError)
        #expect(!session("bbbbbbbb", in: home, startedAt: -60).endedWithError)
    }

    @Test func anEndOnRequestIsNoErrorWhateverTheCode() {
        var ended = session("aaaaaaaa", in: home, startedAt: -60, endedAt: -10)
        ended.exitCode = 1
        ended.endedOnRequest = true

        #expect(!ended.endedWithError)
    }

    @Test func aSignalWithoutARequestIsAnError() {
        var ended = session("aaaaaaaa", in: home, startedAt: -60, endedAt: -10)
        ended.exitCode = nil
        ended.exitSignal = SIGKILL
        ended.endedOnRequest = false

        #expect(ended.endedWithError)
    }

    @Test func aSummaryOfAnOlderHavenWithoutTheNewFieldsCanBeRead() throws {
        let json = """
            {"command":[],"earlierNames":[],"folder":"/Users/someone","id":"aaaaaaaa","name":"Shell",\
            "program":"terminal","programCanChangeTheName":true,"project":"\(home.id.uuidString)",\
            "startedAt":1800000000000,"endedAt":1800000060000,"exitCode":0}
            """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970

        let summary = try decoder.decode(SessionSummary.self, from: Data(json.utf8))

        #expect(summary.endedOnRequest == nil)
        #expect(summary.exitSignal == nil)
        #expect(!summary.endedWithError)
    }

    @Test func anAnswerDoesNotChangeTheSnapshot() {
        var snapshot = HavenSnapshot()

        let changed = snapshot.apply(.done(LinkDone(request: 1)))

        #expect(!changed)
        #expect(snapshot == HavenSnapshot())
    }
}
