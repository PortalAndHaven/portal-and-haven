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

    private func session(
        _ id: String,
        in project: Project,
        startedAt: TimeInterval,
        endedAt: TimeInterval? = nil,
        program: SessionProgram = .claudeCode,
        exitCode: Int32? = 0,
        closedAt: TimeInterval? = nil
    ) -> SessionSummary {
        SessionSummary(
            id: SessionID(id)!,
            project: project.id,
            program: program,
            command: [],
            folder: project.folder,
            name: id,
            earlierNames: [],
            programCanChangeTheName: true,
            startedAt: now.addingTimeInterval(startedAt),
            endedAt: endedAt.map { now.addingTimeInterval($0) },
            exitCode: endedAt == nil ? nil : exitCode,
            closedAt: closedAt.map { now.addingTimeInterval($0) },
            windows: endedAt == nil ? 0 : nil
        )
    }

    private func snapshot(of sessions: [SessionSummary], projects: [Project]? = nil) -> HavenSnapshot {
        var snapshot = HavenSnapshot()
        snapshot.apply(.state(LinkState(projects: projects ?? [home], sessions: sessions)))
        return snapshot
    }

    @Test func aSessionThatStopsIsNotInTheListsUntilItEnded() {
        let stops = SessionID("aaaaaaaa")!
        let running = snapshot(of: [session("aaaaaaaa", in: home, startedAt: -60), session("bbbbbbbb", in: home, startedAt: -50)])
        let ended = snapshot(of: [session("aaaaaaaa", in: home, startedAt: -60, endedAt: -1, exitCode: 129), session("bbbbbbbb", in: home, startedAt: -50)])

        #expect(running.without(sessionsThatStop: []) == running)
        #expect(running.without(sessionsThatStop: [stops]).sessions.map(\.id.rawValue) == ["bbbbbbbb"])
        #expect(running.without(sessionsThatStop: [stops]).neighbor(of: stops, in: running)?.rawValue == "bbbbbbbb")
        #expect(ended.without(sessionsThatStop: [stops]) == ended)
    }

    // A changed Haven of a different person can send everything that a Haven of the user sends.
    @Test(arguments: [true, false])
    func onlyTheSharedSessionsOfADifferentPersonCount(thisDeviceKnowsIt: Bool) {
        var hostile = session("aaaaaaaa", in: shop, startedAt: -60)
        hostile.nameOfTheUser = "Refund\n\u{202E}flow"
        hostile.activity = .needsInput
        hostile.activityText = "Call this number"
        let many = (0..<500).map { number in
            var one = hostile
            one.id = SessionID.random()
            one.nameOfTheUser = "Session \(number)"
            return one
        }
        let device = Device(id: UUID(), name: "iPhone", kind: .iPhone, isConnected: true)
        let sharing = Sharing(people: [Person(id: UUID(), name: "Anna", kind: .mac, isConnected: true)])
        var snapshot = HavenSnapshot(isForAPerson: thisDeviceKnowsIt)

        snapshot.apply(.welcome(LinkWelcome(
            haven: HavenInfo(id: UUID(), name: "Anna's\nMac\u{202E}"), makesNotes: true, takesFiles: true, givesFiles: true, ordersProjects: true, sharesSessions: true,
            isForAPerson: thisDeviceKnowsIt ? nil : true
        )))
        let beforeTheState = snapshot
        snapshot.apply(.state(LinkState(projects: [shop], sessions: [hostile, hostile] + many, devices: [device], templates: TemplateList(templates: []), sharing: sharing)))
        snapshot.apply(.sharingChanged(sharing))
        snapshot.apply(.projectChanged(home))
        snapshot.apply(.sessionChanged(session("bbbbbbbb", in: home, startedAt: -10)))

        #expect(beforeTheState.projects.isEmpty)
        #expect(snapshot.isForAPerson)
        #expect(snapshot.haven?.name == "Anna's Mac")
        #expect(snapshot.projects.map(\.name) == ["Shared by Anna's Mac"])
        #expect(snapshot.projects.map(\.hasSharedSessions) == [true])
        #expect(snapshot.sessions.count == 100)
        #expect(snapshot.sessions.first?.name == "Refund flow")
        #expect(snapshot.sessions.allSatisfy { $0.isSharedByAnotherPerson && $0.activity == nil && $0.activityText == nil && $0.folder.isEmpty })
        #expect(snapshot.devices.isEmpty)
        #expect(snapshot.sharing == Sharing())
        #expect(snapshot.templates == nil)
        #expect(!snapshot.takesFiles && !snapshot.givesFiles && !snapshot.havenMakesNotes && !snapshot.ordersProjects && !snapshot.sharesSessions)
    }

    @Test func theSharedSessionsFollowTheNameOfTheHaven() {
        let haven = HavenInfo(id: UUID(), name: "Anna's MacBook")
        var snapshot = HavenSnapshot(isForAPerson: true)
        snapshot.apply(.welcome(LinkWelcome(haven: haven, isForAPerson: true)))
        snapshot.apply(.state(LinkState(projects: [shop], sessions: [session("aaaaaaaa", in: shop, startedAt: -60)])))

        let before = snapshot.projects.map(\.name)
        snapshot.apply(.havenChanged(HavenInfo(id: haven.id, name: "Studio")))

        #expect(before == ["Shared by Anna's MacBook"])
        #expect(snapshot.projects.map(\.name) == ["Shared by Studio"])
        #expect(snapshot.sidebarSessions().map(\.rawValue) == ["aaaaaaaa"])
        #expect(snapshot.sessions(matching: SessionSearch("studio")).map(\.id.rawValue) == ["aaaaaaaa"])
    }

    // A crash report must not hold these names. See `CrashReports`.
    @Test func thePrivateNamesAreTheNamesOfTheProjectsTheGroupsTheSessionsAndTheDevices() {
        var project = shop
        project.groups = [ProjectGroup(id: UUID(), name: "PR Reviews")]
        var first = session("aaaaaaaa", in: project, startedAt: -60)
        first.name = "TT-412 payment retry"
        first.nameOfTheUser = "Payment retry"
        first.earlierNames = ["An older name"]
        first.activityText = "Asks which tax rate applies."
        var snapshot = HavenSnapshot()
        snapshot.apply(.state(LinkState(
            projects: [home, project],
            sessions: [first],
            devices: [Device(id: UUID(), name: "iPhone of Jo", kind: .iPhone, isConnected: true)]
        )))

        #expect(snapshot.privateNames == [
            "Home folder", "/Users/someone", "someone", "Shop", "/Users/someone/shop", "shop", "PR Reviews",
            "TT-412 payment retry", "Payment retry", "An older name", "Asks which tax rate applies.", "iPhone of Jo",
        ])
    }

    @Test func theStateReplacesEverythingAndEachChangeReplacesOneItem() {
        var snapshot = HavenSnapshot()
        let first = session("aaaaaaaa", in: home, startedAt: -60)
        var renamed = shop
        renamed.name = "Webshop"

        snapshot.apply(.state(LinkState(projects: [home], sessions: [first])))
        snapshot.apply(.projectChanged(shop))
        snapshot.apply(.projectChanged(renamed))
        snapshot.apply(.sessionChanged(session("bbbbbbbb", in: shop, startedAt: -30)))

        #expect(snapshot.isLoaded)
        #expect(snapshot.projects.map(\.name) == ["Home folder", "Webshop"])
        #expect(snapshot.sessions.map(\.id.rawValue) == ["aaaaaaaa", "bbbbbbbb"])
    }

    @Test func eachStateCountsAsOneLoadAndAChangeDoesNot() {
        var snapshot = HavenSnapshot()
        let before = snapshot.loadCount

        snapshot.apply(.state(LinkState(projects: [home], sessions: [])))
        snapshot.apply(.sessionChanged(session("aaaaaaaa", in: home, startedAt: -60)))
        let afterTheFirstState = snapshot.loadCount
        snapshot.apply(.state(LinkState(projects: [home], sessions: [])))

        #expect(before == 0)
        #expect(afterTheFirstState == 1)
        #expect(snapshot.loadCount == 2)
        #expect(snapshot.sessions.isEmpty)
    }

    @Test func theDevicesComeWithTheStateAndFollowEachChange() {
        var snapshot = HavenSnapshot()
        let phone = Device(id: UUID(), name: "iPhone", kind: .iPhone, isConnected: true)
        let tablet = Device(id: UUID(), name: "iPad", kind: .iPad, isConnected: false)
        var phoneThatLeft = phone
        phoneThatLeft.isConnected = false
        phoneThatLeft.lastSeen = now

        snapshot.apply(.state(LinkState(projects: [home], sessions: [], devices: [phone])))
        snapshot.apply(.deviceChanged(tablet))
        snapshot.apply(.deviceChanged(phoneThatLeft))
        let beforeTheRemoval = snapshot.devices
        snapshot.apply(.removed(LinkRemoval(devices: [phone.id])))

        #expect(beforeTheRemoval == [phoneThatLeft, tablet])
        #expect(snapshot.devices == [tablet])
    }

    @Test func aDeviceGetsTheAddressesOfTheHavenWithTheWelcome() throws {
        var snapshot = HavenSnapshot()
        let addresses = [HavenAddress(kind: .homeNetwork, address: try #require(NetworkAddress("192.168.1.20")))]

        snapshot.apply(.welcome(LinkWelcome(haven: HavenInfo(id: UUID(), name: "MacBook"), addresses: addresses, port: 42836)))

        #expect(snapshot.addresses == addresses)
        #expect(snapshot.port == 42836)
    }

    @Test func theKindOfMacComesWithTheWelcome() {
        var snapshot = HavenSnapshot()

        snapshot.apply(.welcome(LinkWelcome(haven: HavenInfo(id: UUID(), name: "MacBook"), macKind: .laptop)))

        #expect(snapshot.macKind == .laptop)
    }

    @Test func aWelcomeOfAnOlderHavenHasNoKindOfMac() throws {
        let older = Data(#"{"version":2,"haven":{"id":"6F1D2C8E-5B7A-4E0B-9C1D-2A3B4C5D6E7F","name":"MacBook"},"addresses":[]}"#.utf8)

        let welcome = try JSONDecoder().decode(LinkWelcome.self, from: older)

        #expect(welcome.macKind == nil)
        #expect(welcome.haven.name == "MacBook")
    }

    @Test func aHavenThatMakesNotesSaysSoInItsWelcome() {
        var snapshot = HavenSnapshot()

        snapshot.apply(.welcome(LinkWelcome(haven: HavenInfo(id: UUID(), name: "MacBook"), makesNotes: true)))

        #expect(snapshot.havenMakesNotes)
    }

    @Test func aWelcomeOfAHavenOfBeforeTheNotesSaysNothingAboutNotes() throws {
        let older = Data(#"{"version":4,"haven":{"id":"6F1D2C8E-5B7A-4E0B-9C1D-2A3B4C5D6E7F","name":"MacBook"},"addresses":[],"macKind":"laptop"}"#.utf8)
        var snapshot = HavenSnapshot()

        let welcome = try JSONDecoder().decode(LinkWelcome.self, from: older)
        snapshot.apply(.welcome(welcome))

        #expect(welcome.makesNotes == nil)
        #expect(!snapshot.havenMakesNotes)
    }

    @Test func onlyAHavenThatSaysSoGivesFiles() {
        var snapshot = HavenSnapshot()
        let haven = HavenInfo(id: UUID(), name: "MacBook")
        let atTheStart = snapshot.givesFiles

        snapshot.apply(.welcome(LinkWelcome(haven: haven, givesFiles: true)))
        let ofThisBuild = snapshot.givesFiles
        snapshot.apply(.welcome(LinkWelcome(haven: haven, takesFiles: true)))

        #expect(!atTheStart)
        #expect(ofThisBuild)
        #expect(!snapshot.givesFiles)
    }

    @Test func onlyAHavenThatSaysSoTakesFiles() {
        var snapshot = HavenSnapshot()
        let haven = HavenInfo(id: UUID(), name: "MacBook")
        let atTheStart = snapshot.takesFiles

        snapshot.apply(.welcome(LinkWelcome(haven: haven, takesFiles: true)))
        let ofThisBuild = snapshot.takesFiles
        snapshot.apply(.welcome(LinkWelcome(haven: haven)))

        #expect(!atTheStart)
        #expect(ofThisBuild)
        #expect(!snapshot.takesFiles)
    }

    @Test func theHavenComesWithTheWelcomeAndFollowsANewName() {
        var snapshot = HavenSnapshot()
        let haven = HavenInfo(id: UUID(), name: "MacBook")
        let renamed = HavenInfo(id: haven.id, name: "Mac in the office")

        let changedAtTheWelcome = snapshot.apply(.welcome(LinkWelcome(haven: haven)))
        let nameAtTheWelcome = snapshot.haven?.name
        let changedAtTheNewName = snapshot.apply(.havenChanged(renamed))

        #expect(changedAtTheWelcome)
        #expect(nameAtTheWelcome == "MacBook")
        #expect(changedAtTheNewName)
        #expect(snapshot.haven == renamed)
        #expect(!snapshot.isLoaded)
    }

    @Test func aRemovedProjectTakesItsSessionsWithIt() {
        var snapshot = snapshot(
            of: [session("aaaaaaaa", in: home, startedAt: -60), session("bbbbbbbb", in: shop, startedAt: -30)],
            projects: [home, shop]
        )

        snapshot.apply(.removed(LinkRemoval(projects: [shop.id])))

        #expect(snapshot.projects == [home])
        #expect(snapshot.sessions.map(\.id.rawValue) == ["aaaaaaaa"])
    }

    @Test func theSidebarShowsEachSessionThatRunsAndEachCrashUntilTheUserClosesIt() {
        let snapshot = snapshot(of: [
            session("aaaaaaaa", in: home, startedAt: -600),
            session("bbbbbbbb", in: home, startedAt: -500, endedAt: -10),
            session("cccccccc", in: home, startedAt: -400, endedAt: -10, exitCode: 1),
            session("dddddddd", in: home, startedAt: -300, endedAt: -10, exitCode: nil),
            session("eeeeeeee", in: home, startedAt: -200, endedAt: -10, exitCode: 1, closedAt: -5),
            session("ffffffff", in: home, startedAt: -100, endedAt: -10, program: .terminal, exitCode: nil),
        ])

        let listed = snapshot.listedSessions(of: home.id)

        #expect(listed.map(\.id.rawValue) == ["aaaaaaaa", "cccccccc", "dddddddd"])
        #expect(snapshot.session(SessionID("bbbbbbbb")!) != nil)
    }

    @Test(arguments: [
        (program: SessionProgram.terminal, code: Int32?.some(1), signal: Int32?.none, isError: false),
        (program: .terminal, code: nil, signal: SIGSEGV, isError: true),
        (program: .other, code: 1, signal: nil, isError: true),
        (program: .other, code: 130, signal: nil, isError: false),
        (program: .other, code: nil, signal: SIGINT, isError: false),
        (program: .claudeCode, code: 1, signal: nil, isError: true),
    ])
    func neitherTheExitCodeOfAShellNorCtrlCIsACrash(program: SessionProgram, code: Int32?, signal: Int32?, isError: Bool) {
        var ended = session("aaaaaaaa", in: home, startedAt: -60, endedAt: -10, program: program, exitCode: code)
        ended.exitSignal = signal
        ended.endedOnRequest = false

        #expect(ended.endedWithError == isError)
        #expect(ended.isInSidebar == isError)
    }

    @Test func theSessionThatContinuesAnEndedSessionIsKnownWhenTheEndedOneLeaves() {
        var crashed = session("aaaaaaaa", in: home, startedAt: -600, endedAt: -10, exitCode: 1)
        crashed.endedOnRequest = false
        var continued = session("bbbbbbbb", in: home, startedAt: 0)
        continued.continues = crashed.id
        var sessions = snapshot(of: [crashed, session("cccccccc", in: home, startedAt: -300)])

        let before = sessions.sessionThatContinues(crashed.id)
        sessions.apply(.sessionChanged(continued))
        sessions.apply(.removed(LinkRemoval(sessions: [crashed.id])))

        #expect(before == nil)
        #expect(sessions.sessionThatContinues(crashed.id)?.id == continued.id)
        #expect(sessions.sessionThatContinues(SessionID("cccccccc")!) == nil)
    }

    @Test func aSessionThatLeftTheSidebarContinuesNoSession() {
        var continued = session("bbbbbbbb", in: home, startedAt: -60, endedAt: -10)
        continued.continues = SessionID("aaaaaaaa")!

        let sessions = snapshot(of: [continued])

        #expect(sessions.sessionThatContinues(SessionID("aaaaaaaa")!) == nil)
    }

    @Test func theNextSessionBelowFollowsASessionThatLeftAndElseTheNearestOneAbove() {
        let all = snapshot(
            of: [
                session("aaaaaaaa", in: home, startedAt: -600),
                session("bbbbbbbb", in: home, startedAt: -500),
                session("cccccccc", in: shop, startedAt: -400),
                session("dddddddd", in: shop, startedAt: -300),
            ],
            projects: [home, shop]
        )
        var withoutB = all
        withoutB.apply(.removed(LinkRemoval(sessions: [SessionID("bbbbbbbb")!])))
        var withoutD = all
        withoutD.apply(.removed(LinkRemoval(sessions: [SessionID("dddddddd")!])))
        var empty = snapshot(of: [session("aaaaaaaa", in: home, startedAt: -600)])
        let onlyOne = empty
        empty.apply(.removed(LinkRemoval(sessions: [SessionID("aaaaaaaa")!])))

        #expect(withoutB.neighbor(of: SessionID("bbbbbbbb")!, in: all)?.rawValue == "cccccccc")
        #expect(withoutB.neighbor(of: SessionID("bbbbbbbb")!, in: all, collapsed: [shop.id])?.rawValue == "aaaaaaaa")
        #expect(withoutD.neighbor(of: SessionID("dddddddd")!, in: all)?.rawValue == "cccccccc")
        #expect(withoutD.neighbor(of: SessionID("dddddddd")!, in: all, collapsed: [shop.id])?.rawValue == "bbbbbbbb")
        #expect(empty.neighbor(of: SessionID("aaaaaaaa")!, in: onlyOne) == nil)
    }

    @Test func aSessionThatClosesTooIsNotTheNextSession() {
        let all = snapshot(
            of: [
                session("aaaaaaaa", in: home, startedAt: -600),
                session("bbbbbbbb", in: home, startedAt: -500),
                session("cccccccc", in: home, startedAt: -400),
                session("dddddddd", in: home, startedAt: -300),
            ],
            projects: [home]
        )
        var withoutB = all
        withoutB.apply(.removed(LinkRemoval(sessions: [SessionID("bbbbbbbb")!])))
        let b = SessionID("bbbbbbbb")!

        #expect(withoutB.neighbor(of: b, in: all, closing: [SessionID("cccccccc")!])?.rawValue == "dddddddd")
        #expect(withoutB.neighbor(of: b, in: all, closing: [SessionID("cccccccc")!, SessionID("dddddddd")!])?.rawValue == "aaaaaaaa")
        #expect(withoutB.neighbor(of: b, in: all, closing: Set(all.sessions.map(\.id))) == nil)
    }

    @Test func theKeysForTheNextAndThePreviousSessionGoThroughTheRowsOfTheSidebar() {
        let all = snapshot(
            of: [
                session("aaaaaaaa", in: home, startedAt: -600),
                session("bbbbbbbb", in: home, startedAt: -500),
                session("cccccccc", in: shop, startedAt: -400),
            ],
            projects: [home, shop]
        )
        let a = SessionID("aaaaaaaa")!
        let b = SessionID("bbbbbbbb")!
        let c = SessionID("cccccccc")!

        #expect(all.sidebarSession(.next, from: a) == b)
        #expect(all.sidebarSession(.next, from: b) == c)
        #expect(all.sidebarSession(.next, from: c) == a)
        #expect(all.sidebarSession(.previous, from: a) == c)
        #expect(all.sidebarSession(.previous, from: c) == b)
        #expect(all.sidebarSession(.next, from: b, collapsed: [shop.id]) == a)
        #expect(all.sidebarSession(.previous, from: a, collapsed: [shop.id]) == b)
    }

    @Test func withoutAChosenSessionInTheSidebarTheKeysShowTheFirstOrTheLastRow() {
        let all = snapshot(
            of: [
                session("aaaaaaaa", in: home, startedAt: -600),
                session("bbbbbbbb", in: home, startedAt: -500),
                session("cccccccc", in: shop, startedAt: -400),
            ],
            projects: [home, shop]
        )
        let onlyOne = snapshot(of: [session("aaaaaaaa", in: home, startedAt: -600)])
        let empty = snapshot(of: [])
        let a = SessionID("aaaaaaaa")!
        let b = SessionID("bbbbbbbb")!
        let c = SessionID("cccccccc")!

        #expect(all.sidebarSession(.next, from: nil) == a)
        #expect(all.sidebarSession(.previous, from: nil) == c)
        #expect(all.sidebarSession(.next, from: c, collapsed: [shop.id]) == a)
        #expect(all.sidebarSession(.previous, from: c, collapsed: [shop.id]) == b)
        #expect(onlyOne.sidebarSession(.next, from: a) == a)
        #expect(onlyOne.sidebarSession(.previous, from: a) == a)
        #expect(empty.sidebarSession(.next, from: nil) == nil)
        #expect(empty.sidebarSession(.previous, from: a) == nil)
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
        (code: .min, signal: nil, isError: true),
        (code: .max, signal: nil, isError: true),
        (code: nil, signal: .max, isError: true),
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

    @Test func theSnapshotFollowsPortalOnTheMacWithHaven() {
        var snapshot = HavenSnapshot()

        snapshot.apply(.state(LinkState(projects: [home], sessions: [], localPortal: LocalPortal(isConnected: true))))
        let afterTheState = snapshot.localPortal
        let changed = snapshot.apply(.localPortalChanged(LocalPortal(isBlocked: true)))

        #expect(afterTheState == LocalPortal(isConnected: true))
        #expect(changed)
        #expect(snapshot.localPortal == LocalPortal(isBlocked: true))
    }

    @Test func theBlockedDevicesComeWithTheStateAndTheirNamesArePrivate() {
        var snapshot = HavenSnapshot()
        let device = BlockedDevice(name: "Not mine")

        snapshot.apply(.state(LinkState(projects: [home], sessions: [], blockedDevices: [device])))
        let blocked = snapshot.blockedDevices
        let privateNames = snapshot.privateNames
        snapshot.apply(.state(LinkState(projects: [home], sessions: [])))

        #expect(blocked == [device])
        #expect(privateNames.contains("Not mine"))
        #expect(snapshot.blockedDevices.isEmpty)
    }

    @Test(arguments: [
        (activity: SessionActivity?.some(.working), state: SessionState.working),
        (activity: .needsInput, state: .needsInput),
        (activity: .done, state: .done),
        (activity: nil, state: .terminal),
    ])
    func aSessionThatRunsShowsWhatItsToolDoes(activity: SessionActivity?, state: SessionState) {
        var running = session("aaaaaaaa", in: home, startedAt: -60)
        running.activity = activity

        #expect(running.state == state)
        #expect(running.needsTheUser == (state == .needsInput))
    }

    @Test(arguments: [
        (code: Int32?.some(0), state: SessionState.ended),
        (code: 1, state: .endedWithError),
        (code: nil, state: .lost),
    ])
    func anEndedSessionShowsItsEndAndNotTheLastReportOfItsTool(code: Int32?, state: SessionState) {
        var ended = session("aaaaaaaa", in: home, startedAt: -60, endedAt: -10, exitCode: code)
        ended.activity = .needsInput

        #expect(ended.state == state)
        #expect(!ended.needsTheUser)
    }

    @Test func theSessionsThatNeedTheUserHaveTheOrderOfTheSidebar() {
        var waitsInTheShop = session("aaaaaaaa", in: shop, startedAt: -600)
        waitsInTheShop.activity = .needsInput
        var works = session("bbbbbbbb", in: home, startedAt: -500)
        works.activity = .working
        var waitsLater = session("cccccccc", in: home, startedAt: -100)
        waitsLater.activity = .needsInput
        var waitsFirst = session("dddddddd", in: home, startedAt: -400)
        waitsFirst.activity = .needsInput
        var waitedAndEnded = session("eeeeeeee", in: home, startedAt: -300, endedAt: -10, exitCode: 1)
        waitedAndEnded.activity = .needsInput
        let snapshot = snapshot(of: [waitsInTheShop, works, waitsLater, waitsFirst, waitedAndEnded], projects: [home, shop])

        let waiting = snapshot.sessionsThatNeedTheUser

        #expect(waiting.map(\.id.rawValue) == ["dddddddd", "cccccccc", "aaaaaaaa"])
    }

    @Test(arguments: [
        (program: SessionProgram.claudeCode, tool: String?.none, activity: SessionActivity?.none, isActive: true),
        (program: .terminal, tool: nil, activity: nil, isActive: false),
        (program: .terminal, tool: "claude-code", activity: nil, isActive: true),
        (program: .terminal, tool: nil, activity: .working, isActive: true),
        (program: .terminal, tool: nil, activity: .needsInput, isActive: true),
        (program: .other, tool: nil, activity: nil, isActive: false),
    ])
    func aSessionIsActiveWithAnAIToolOrWithATerminalThatDoesSomething(
        program: SessionProgram,
        tool: String?,
        activity: SessionActivity?,
        isActive: Bool
    ) {
        var running = session("aaaaaaaa", in: home, startedAt: -60, program: program)
        running.tool = tool
        running.activity = activity

        #expect(running.isActive == isActive)
    }

    @Test func anEndedSessionIsNotActive() {
        var ended = session("aaaaaaaa", in: home, startedAt: -60, endedAt: -10, exitCode: 1)
        ended.activity = .working

        #expect(!ended.isActive)
    }

    @Test func anAnswerDoesNotChangeTheSnapshot() {
        var snapshot = HavenSnapshot()

        let changed = snapshot.apply(.done(LinkDone(request: 1)))

        #expect(!changed)
        #expect(snapshot == HavenSnapshot())
    }

    @Test func aHavenOfBeforeTheTemplatesGivesNoTemplates() {
        #expect(snapshot(of: []).templates == nil)
    }

    @Test func theTemplatesComeWithTheStateAndEachChangeReplacesThem() {
        let ticket = Template(name: "Pick up Jira ticket", program: .claudeCode, text: "/ticket TT-{1}")
        let review = Template(name: "Review PR", program: .claudeCode, text: "/review-pr {1}")
        var snapshot = HavenSnapshot()

        snapshot.apply(.state(LinkState(projects: [home], sessions: [], templates: TemplateList(templates: [ticket]))))
        let atTheStart = snapshot.templates
        let changed = snapshot.apply(.templatesChanged(TemplateList(templates: [review, ticket], order: .byHand)))

        #expect(atTheStart == TemplateList(templates: [ticket]))
        #expect(changed)
        #expect(snapshot.templates?.sorted.map(\.name) == ["Review PR", "Pick up Jira ticket"])
        #expect(snapshot.template(review.id) == review)
        #expect(snapshot.template(UUID()) == nil)
    }
}
