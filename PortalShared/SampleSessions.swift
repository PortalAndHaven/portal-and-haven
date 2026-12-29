#if DEBUG
import Foundation
import HavenClient
import HavenCore
import HavenLink
import HavenWire

// The projects, the groups and the sessions of the designs, for a check of the look without a
// Haven. The launch argument --sample-sessions shows them. Portal then takes nothing from its Haven.
//
// --sample-sessions designs   the sessions as the designs show them: two of them need the user,
//                             and the ended session can continue. "Continue session" then shows
//                             a new session in its place, with no Haven.
// --sample-sessions calm      the same sessions, and no session needs the user. The ended
//                             session cannot continue.
// --sample-sessions one-order the sessions of the designs, with one session above the group.
// --sample-sessions before-one-order
//                             the sessions of the designs from a Haven of before the one order:
//                             no project has a `listOrder`.
//
// --sample-sessions sharing   the sessions of the designs. A person looks at "TT-412 payment retry", and
//                             the user knows a second person.
// --sample-sessions shares-nothing
//                             the sessions of the designs from a Haven that can share, and that knows
//                             nobody yet.
// --sample-sessions shared-with-you
//                             the Haven of a different person, who shares "TT-412 payment retry".
// --sample-sessions nothing-shared
//                             the same Haven, and that person shares nothing now.
// --sample-sessions more-ai-tools
//                             the sessions of the designs from a Haven with Codex and Antigravity CLI turned on.
//                             Codex needs the user, and it starts the template "Hotfix release".
// --sample-sessions all-ai-tools
//                             the same, with each AI tool turned on that Haven has an adapter for.
//
// --sample-shared-haven <name> with --sample-sessions: also adds the Haven of a different person with this
//                             name, who shares "Refund report". Portal does not keep it.
// --sample-shared-haven-state <state>
//                             that Haven shares nothing (nothing), or it is offline (offline).
//
// A choice of "Colors and font" stays in the model. The config file of the engine is a copy of
// the last file of a real Haven with the colors of the choice.
enum SampleSessions {
    private static let kind = value(after: "--sample-sessions")
    static let sharedHaven = value(after: "--sample-shared-haven")
    private static let stateOfTheSharedHaven = value(after: "--sample-shared-haven-state")

    private static func value(after argument: String) -> String? {
        let arguments = CommandLine.arguments
        guard let index = arguments.firstIndex(of: argument), index + 1 < arguments.count else {
            return nil
        }
        return arguments[index + 1]
    }

    static let isOn = kind != nil
    private static let hasEachAITool = kind == "all-ai-tools"
    private static let hasMoreAITools = kind == "more-ai-tools" || hasEachAITool
    static let haven = HavenInfo(id: UUID(), name: "MacBook Pro")

    // --colors-and-font <portal_dark or portal_light> starts with that theme of Portal.
    private static let colorsAndFont = value(after: "--colors-and-font").flatMap(ColorsAndFont.init(rawValue:)) ?? .fromHaven

    static let groupOfTheDesigns = ProjectGroup(id: UUID(), name: SampleProjects.groupName)

    private static let textsOfCodex = [
        SampleProjects.paymentRetry: "Needs your permission.",
        SampleProjects.checkoutTax: "Stopped because of an error.",
    ]

    // The one order of a project of a Haven, with the group first as in the designs. With
    // "one-order" the first session with no group is above the group.
    private static func listOrder(of samples: [SampleProjects.Session]) -> [ProjectItem] {
        let sessions = samples.map(\.id).map(ProjectItem.session)
        guard samples.contains(where: \.isInTheGroup) else {
            return sessions
        }
        let group = ProjectItem.group(groupOfTheDesigns.id)
        guard kind == "one-order", let above = samples.first(where: { !$0.isInTheGroup })?.id else {
            return [group] + sessions
        }
        return [.session(above), group] + sessions.filter { $0 != .session(above) }
    }

    static func snapshot(of haven: HavenInfo = haven) -> HavenSnapshot {
        let start = Date.now.addingTimeInterval(-3600)
        var listedProjects: [Project] = []
        var sessions: [SessionSummary] = []
        for (name, samples) in SampleProjects.all.map({ ($0.name, $0.sessions) }) {
            let hasTheGroup = samples.contains(where: \.isInTheGroup)
            let order = listOrder(of: samples)
            let project = Project(
                id: UUID(),
                name: name,
                folder: "/Users/someone/\(name)",
                groups: hasTheGroup ? [groupOfTheDesigns] : [],
                sessionOrder: order.compactMap(\.session),
                listOrder: kind == "before-one-order" ? nil : order
            )
            listedProjects.append(project)
            for sample in samples {
                sessions.append(SessionSummary(
                    id: sample.id,
                    project: project.id,
                    program: sample.program,
                    command: [],
                    folder: project.folder,
                    name: sample.name,
                    nameOfTheUser: sample.name,
                    earlierNames: [],
                    programCanChangeTheName: false,
                    startedAt: start.addingTimeInterval(Double(sessions.count)),
                    endedAt: sample.exitCode == nil ? nil : .now,
                    exitCode: sample.exitCode,
                    endedOnRequest: false,
                    windows: sample.exitCode == nil ? 0 : nil,
                    tool: sample.program == .claudeCode ? "claude-code" : nil,
                    activity: kind == "calm" && sample.activity == .needsInput ? .working : sample.activity,
                    activityText: kind == "calm" ? nil : hasMoreAITools ? textsOfCodex[sample.name] : sample.text,
                    canContinue: sample.exitCode == nil || kind == "calm" ? nil : true,
                    group: sample.isInTheGroup ? groupOfTheDesigns.id : nil
                ))
            }
        }
        var snapshot = HavenSnapshot()
        let shared = sessions.filter { $0.name == SampleProjects.paymentRetry }
        if kind == "shared-with-you" || kind == "nothing-shared" {
            return snapshotOfADifferentPerson(with: haven, sessions: kind == "nothing-shared" ? [] : shared)
        }
        let sharing = kind == "sharing" ? Self.sharing(of: shared) : kind == "shares-nothing" ? Sharing() : nil
        snapshot.apply(.welcome(LinkWelcome(haven: haven, colorsAndFont: colorsAndFont, ordersProjects: kind != "before-one-order", sharesSessions: sharing.map { _ in true })))
        snapshot.apply(.state(LinkState(projects: listedProjects, sessions: sessions, templates: templateList, sharing: sharing)))
        return snapshot
    }

    private static func snapshotOfADifferentPerson(with haven: HavenInfo, sessions: [SessionSummary]) -> HavenSnapshot {
        var snapshot = HavenSnapshot(isForAPerson: true)
        snapshot.apply(.welcome(LinkWelcome(haven: haven, macKind: .laptop, isForAPerson: true)))
        snapshot.apply(.state(LinkState(projects: [], sessions: sessions)))
        return snapshot
    }

    static func addTheSharedHaven(to paired: PairedHavens) {
        guard isOn, let sharedHaven, let id = SessionID("eeeeeee2"), let address = NetworkAddress("192.0.2.11") else {
            return
        }
        var haven = PairedHaven(id: UUID(), name: sharedHaven, addresses: [HavenAddress(kind: .homeNetwork, address: address)], port: 42837)
        haven.macKind = .laptop
        haven.onlyShares = true
        let session = SessionSummary(
            id: id,
            project: UUID(),
            program: .terminal,
            command: [],
            folder: "",
            name: "Refund report",
            nameOfTheUser: "Refund report",
            earlierNames: [],
            programCanChangeTheName: false,
            startedAt: .now,
            endedAt: nil,
            exitCode: nil,
            windows: nil
        )
        let info = HavenInfo(id: haven.id, name: sharedHaven)

        paired.addForALookCheck(haven, first: false)
        paired.portals[haven.id]?.showTheSamples(
            snapshotOfADifferentPerson(with: info, sessions: stateOfTheSharedHaven == "nothing" ? [] : [session]),
            of: info,
            offline: stateOfTheSharedHaven == "offline"
        )
    }

    private static func sharing(of sessions: [SessionSummary]) -> Sharing {
        let anna = Person(id: UUID(), name: "Anna's MacBook Air", kind: .mac, isConnected: true)
        let ben = Person(id: UUID(), name: "Ben's iPhone", kind: .iPhone, isConnected: false)
        let until = Calendar.current.date(bySettingHour: 10, minute: 41, second: 0, of: .now)
        return Sharing(people: [anna, ben], shares: sessions.map { SessionShare(session: $0.id, person: anna.id, until: until, isLooking: true) })
    }

    private static var templateList: TemplateList {
        guard hasMoreAITools else {
            return TemplateList(templates: SampleProjects.templates)
        }
        var templates = SampleProjects.templates
        templates[0].program = .other
        templates[0].tool = "codex"
        let tools = [AITool(id: "codex", name: "Codex"), AITool(id: "antigravity-cli", name: "Antigravity CLI")]
        let otherTools = [AITool(id: "opencode", name: "OpenCode"), AITool(id: "grok-build", name: "Grok Build")]
        return TemplateList(templates: templates, tools: hasEachAITool ? tools + otherTools : tools)
    }

    // What Haven sends after "Continue session", as two steps: the new session arrives, and then
    // the ended session leaves. So a click on the button shows what Portal does then.
    static func continued(_ ended: SessionSummary, in snapshot: HavenSnapshot) -> [HavenSnapshot] {
        let lastCharacter = ended.id.rawValue.hasSuffix("9") ? "8" : "9"
        guard let id = SessionID(String(ended.id.rawValue.dropLast()) + lastCharacter) else {
            return []
        }
        var new = ended
        new.id = id
        new.startedAt = .now
        new.endedAt = nil
        new.exitCode = nil
        new.exitSignal = nil
        new.endedOnRequest = nil
        new.windows = 0
        new.canContinue = nil
        new.continues = ended.id

        var withTheNewSession = snapshot
        withTheNewSession.apply(.sessionChanged(new))
        var withoutTheEndedSession = withTheNewSession
        withoutTheEndedSession.apply(.removed(LinkRemoval(sessions: [ended.id])))
        return [withTheNewSession, withoutTheEndedSession]
    }
}
#endif
