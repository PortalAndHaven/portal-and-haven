#if DEBUG
import AppKit
import HavenClient
import HavenCore
import HavenLink

// Launch arguments of Portal Dev for a check of the look without a click of a person:
//
// --session-name <name>   chooses this session after the sessions arrived.
// --rename-in-row         with --session-name: shows the name of that session as a field in
//                         its row of the sidebar, as after a double click on the row.
// --rename-group-in-row <name>
//                         shows the name of this group as a field in its row of the sidebar.
// --rename-project-in-row <name>
//                         shows the name of this project as a field in its row of the sidebar.
// --select-sessions <a|b> selects these sessions in the sidebar, as after a click with Command on
//                         each of them. The session of --session-name is selected too.
// --drag-group <name>     shows the sidebar as during a drag of this group, with no mouse.
// --drag-session <name>   the same for this session. With --select-sessions, the other selected
//                         sessions go with a selected session.
// --drag-project <name>   the same for this project.
// --drag-haven <name>     the same for this Haven, with --sample-haven for a second one.
// --drop-on <name>        with a drag: the pointer is over the row with this name. The row is
//                         of a session, a group, a project or a Haven.
// --drop-at <height>      with --drop-on: the place of the pointer in that row, from 0 at its top
//                         edge to 1 at its bottom edge. Without it, 0.25.
// --drag-image-at <x,y>   with a drag: shows the drag image at this place, in points from the
//                         top left corner of the sidebar. A real drag shows it at the pointer.
// --project-name <name>   the project of a sheet.
// --sheet <name>          opens one sheet: end-session, rename-session, share-session, rename-project,
//                         remove-project, end-active-sessions, new-session, new-group, or for
//                         the first group of the project rename-group, remove-group or
//                         end-active-group. With --select-sessions: end-sessions, or
//                         new-group-for-selection.
// --template-name <name>  the template that "New session" and the window "Templates" choose.
// --template-values <a|b> with --sheet new-session: the values of that template, in the order
//                         of its variables.
// --templates-window      shows the window "Templates".
// --ask-delete-template   with --templates-window: shows the question "Delete ...?".
// --add-template          with --templates-window: adds a new template, as the + button does.
// --link <text>           asks about this link, as after a click on a link in a session.
// --problem               shows the message "That didn't work".
// --collapse              closes each project of the sidebar.
// --panel-window          shows the panel of the menu bar item in a normal window. A program
//                         cannot open the real panel without a mouse click.
// --sample-notification <name>
//                         shows one notification with the texts of the designs and with no
//                         sound: needs-input, done or no-name for a session, mac-too-hot or
//                         mac-battery-low for a Mac that goes to sleep. It shows only when the
//                         user allowed the notifications of Portal.
// --silent-notifications  gives no sound to a notification of a real session, for a test
//                         that must not disturb the user.
// --sample-haven <name>   adds a paired Haven with this name for a check of the look. No Mac
//                         answers at its address, so it is offline. With --sample-sessions it
//                         shows the sample sessions too under its own name, online. With
//                         --sample-haven-offline too, it keeps them and is offline. A later
//                         start drops it: it has no keys.
// --havens-screen         shows the screen "Havens".
// --search <text>         types this text in the search field of the sidebar.
// --pairing-step <name>   shows the sheet "Add a Haven" in one state with no Haven: code,
//                         wrong-code, no-haven, too-many, no-local-network, confirm, confirm-shared,
//                         done or done-shared.
// --pairing-address <ip:port>
//                         "Add a Haven" does the exchange at this address with no Bonjour
//                         search, for a test Haven on this Mac.
// --add-haven             opens the sheet "Add a Haven".
// --settings-window <tab> shows the settings window with this tab: general, appearance or
//                         updates.
// --sample-updates        shows the tab "Updates" as a release shows it. A debug build has no
//                         update check, so its switches and its button are off without this.
// --update-ready <version>
//                         shows the question "Update ready" with this version one second after
//                         the start. "Restart and install" then only closes the question.
// --owner-check <kind>    Portal acts as on a Mac with touch-id, password or none. macOS then
//                         asks nothing, and the answer comes after 2 seconds. With the lock on
//                         and a kind other than none, Portal starts locked. Without this
//                         argument a Mac with Touch ID or a password starts locked too: give
//                         none for a check of the other screens.
// --owner-answer <answer> the answer of that check: yes or no. Without it, the answer is no.
// --lock-after <seconds>  with the lock on: locks Portal this time after its start, as when the Mac
//                         goes to sleep.
// --first-start           shows the screen "Connect Portal to your Mac": Portal looks for the
//                         Haven on this Mac at a socket where no Haven listens, and it acts as
//                         a Portal that never had one. It stores nothing about this run.
// --stay-connecting, --stay-empty and --sample-sessions <name>: see PortalModel.
// --crash-after <seconds> stops Portal with a crash that names the session of --session-name and
//                         its project, for a check of the crash reports.
// --clear-key-after <seconds>
//                         does what Cmd+K does in the terminal of a session, this time after
//                         that terminal opened. A program cannot press a key of Portal.
@MainActor
enum DebugLaunch {
    // The notification of the frame "Notification · Mac" and the two other texts of a
    // notification.
    enum SampleNotification: String {
        case needsInput = "needs-input"
        case done
        case noName = "no-name"
        case macTooHot = "mac-too-hot"
        case macBatteryLow = "mac-battery-low"

        // Nil for a notification about a session.
        var limit: AwakeLimit? {
            switch self {
            case .macTooHot: .tooHot
            case .macBatteryLow: .batteryLow
            case .needsInput, .done, .noName: nil
            }
        }

        var kind: SessionNote.Kind {
            self == .done ? .done : .needsInput
        }

        var hasAName: Bool {
            self != .noName
        }

        // The session of the sample sessions that the notification is about. A click on the
        // notification then shows that session.
        var sessionOfTheDesign: String {
            "TT-412 payment retry"
        }
    }

    static let panelWindowID = "panel-check"
    static let notificationsAreSilent = CommandLine.arguments.contains("--silent-notifications")
    static let showsPanelWindow = CommandLine.arguments.contains("--panel-window")
    static let showsTemplatesWindow = CommandLine.arguments.contains("--templates-window")
    static let asksToDeleteATemplate = CommandLine.arguments.contains("--ask-delete-template")
    static let addsATemplate = CommandLine.arguments.contains("--add-template")
    static let templateName = value(after: "--template-name")
    // The values by the number of their variable, when the numbers of the template are 1, 2
    // and so on.
    static let templateValues: [Int: String] = {
        guard let argument = value(after: "--template-values") else {
            return [:]
        }
        let values = argument.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        return Dictionary(uniqueKeysWithValues: values.enumerated().map { ($0.offset + 1, $0.element) })
    }()

    static let sampleHaven = value(after: "--sample-haven")
    // "127.0.0.1:52000": the address of a test Haven for "Add a Haven", with no Bonjour.
    static let pairingAddress: FoundHaven? = value(after: "--pairing-address").flatMap { text in
        let parts = text.split(separator: ":")
        guard parts.count == 2, let address = NetworkAddress(String(parts[0])), let port = UInt16(parts[1]) else {
            return nil
        }
        return FoundHaven(address: address, port: port)
    }
    static let pairingStep = value(after: "--pairing-step").flatMap { AddHavenModel.Stage(debugName: $0) }
    static let settingsTab = value(after: "--settings-window")
    static let clearKeyAfter = value(after: "--clear-key-after").flatMap(TimeInterval.init)
    static let showsTheFirstStart = CommandLine.arguments.contains("--first-start")
    // No Haven listens here.
    static let socketWithNoHaven = URL(filePath: NSTemporaryDirectory()).appending(path: "portal-dev-no-haven.sock")
    static let ownerAnswer = value(after: "--owner-answer") == "yes"
    static let ownerCheck: MacOwnerCheck? = switch value(after: "--owner-check") {
    case "touch-id": .touchID
    case "password": .password
    case "none": .notPossible
    default: nil
    }

    static func apply(to mac: MacModel) async {
        if CommandLine.arguments.contains("--havens-screen") {
            mac.screen = .havens
        }
        if pairingStep != nil || CommandLine.arguments.contains("--add-haven") {
            mac.addsAHaven = true
        }
        if let search = value(after: "--search") {
            mac.searchText = search
        }
        if let seconds = value(after: "--lock-after").flatMap(Double.init) {
            Task {
                try? await Task.sleep(for: .seconds(seconds))
                NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.willSleepNotification, object: nil)
            }
        }
        await apply(to: mac.local)
        // Portal opens on the Overview. A chosen session must show.
        if value(after: "--session-name") != nil, let session = mac.local.selection {
            mac.select(session, in: .thisMac)
        }
        if let row = rowToRename(in: mac.local) {
            // The terminal of the chosen session takes the keyboard when it comes into the
            // window. The field must get the keyboard after it, as after a click of the user.
            try? await Task.sleep(for: .milliseconds(500))
            mac.renameInTheRow(row, in: .thisMac)
        }
        selectTheSessions(in: mac)
        showTheDrag(in: mac)
        // The message of this crash has the names of the chosen session and of its project. A
        // crash report must not show them.
        if let seconds = value(after: "--crash-after").flatMap(Double.init) {
            try? await Task.sleep(for: .seconds(seconds))
            let session = mac.local.selectedSession
            let project = session.flatMap { mac.local.snapshot.project($0.project) }
            fatalError("Test crash of \(session?.name ?? "no session") in \(project?.name ?? "no project") at \(project?.folder ?? "no folder")")
        }
    }

    // The row of the three arguments that show a name as a field.
    private static func rowToRename(in model: PortalModel) -> RowWithAName? {
        if let name = value(after: "--rename-group-in-row") {
            return model.snapshot.projects.lazy.flatMap { $0.groups ?? [] }.first { $0.name == name }.map { .group($0.id) }
        }
        if let name = value(after: "--rename-project-in-row") {
            return model.snapshot.projects.first { $0.name == name }.map { .project($0.id) }
        }
        guard CommandLine.arguments.contains("--rename-in-row") else {
            return nil
        }
        return model.selectedSession.map { .session($0.id) }
    }

    static let dragImagePlace: CGPoint? = value(after: "--drag-image-at").flatMap { text in
        let parts = text.split(separator: ",").compactMap { Double($0) }
        return parts.count == 2 ? CGPoint(x: parts[0], y: parts[1]) : nil
    }

    private static func selectTheSessions(in mac: MacModel) {
        let model = mac.local
        guard let names = value(after: "--select-sessions")?.split(separator: "|").map(String.init) else {
            return
        }
        for session in names.compactMap({ name in model.snapshot.sessions.first { $0.name == name } }) where mac.shownRow?.session != session.id {
            mac.addOrRemove(session.id, in: .thisMac)
        }
        let selected = mac.selectedRows.compactMap { model.snapshot.session($0.session) }
        switch value(after: "--sheet") {
        case "end-sessions": model.sheet = .endSessions(selected.filter { !$0.isEnded }.map(\.id))
        case "new-group-for-selection": model.sheet = .newGroup(project: selected.first?.project, taking: selected)
        default: break
        }
    }

    // The drag of the four --drag arguments, with the pointer over the row of --drop-on.
    private static func showTheDrag(in mac: MacModel) {
        let model = mac.local
        let group = value(after: "--drag-group").flatMap { name in
            model.snapshot.projects.lazy.flatMap { $0.groups ?? [] }.first { $0.name == name }
        }
        let session = value(after: "--drag-session").flatMap { name in
            model.snapshot.sessions.first { $0.name == name }
        }
        let project = value(after: "--drag-project").flatMap { name in
            model.snapshot.projects.first { $0.name == name }
        }
        let haven = value(after: "--drag-haven").flatMap { name in
            mac.slots.first { mac.name(of: $0) == name }
        }
        let dragged: SidebarDrag.Item? = group.map { .group($0.id) } ?? session.map { .session($0.id) } ?? project.map { .project($0.id) } ?? haven.map { _ in .haven }
        guard let dragged else {
            return
        }
        mac.dragStarted(dragged, in: haven ?? .thisMac, session: nil)
        guard let name = value(after: "--drop-on") else {
            return
        }
        let height = value(after: "--drop-at").flatMap(Double.init) ?? 0.25
        if let slot = mac.slots.first(where: { mac.name(of: $0) == name }) {
            mac.dragIsOver(nil, at: height, of: nil, rows: [], in: slot)
            return
        }
        for project in model.snapshot.projects {
            let rows = model.snapshot.rows(of: project.id, collapsed: model.collapsedProjects)
            let listed = rows.lazy.compactMap { row -> SidebarDrop.Row? in
                switch row {
                case .group(let group): group.name == name ? .group(group.id) : nil
                case .session(let session, _): session.name == name ? .session(session.id) : nil
                }
            }.first
            if let row = project.name == name ? .project(project.id) : listed {
                mac.dragIsOver(row, at: height, of: project.id, rows: rows, in: .thisMac)
                return
            }
        }
    }

    // A paired Haven for a check of the look, at an address of the documentation range where no
    // Mac answers.
    static func addTheSampleHaven(to paired: PairedHavens) {
        guard let name = sampleHaven, let address = NetworkAddress("192.0.2.10") else {
            return
        }
        var sample = PairedHaven(id: UUID(), name: name, addresses: [HavenAddress(kind: .homeNetwork, address: address)], port: 42837)
        sample.macKind = .desktop
        paired.addForALookCheck(sample, first: false)
        paired.portals[sample.id]?.showTheSamples(asHaven: name, offline: CommandLine.arguments.contains("--sample-haven-offline"))
    }

    static func apply(to model: PortalModel) async {
        for _ in 0..<100 where !model.snapshot.isLoaded {
            try? await Task.sleep(for: .milliseconds(100))
        }
        guard model.snapshot.isLoaded else {
            return
        }

        let session = value(after: "--session-name").flatMap { name in
            model.snapshot.sessions.first { $0.name == name }
        }
        let project = value(after: "--project-name").flatMap { name in
            model.snapshot.projects.first { $0.name == name }
        }
        if let session {
            model.selection = session.id
        }
        if CommandLine.arguments.contains("--collapse") {
            model.collapsedProjects = Set(model.snapshot.projects.map(\.id))
        }

        switch (value(after: "--sheet"), session, project) {
        case ("end-session", let session?, _):
            model.sheet = .endSession(session)
        case ("rename-session", let session?, _):
            model.sheet = .renameSession(session)
        case ("share-session", let session?, _):
            model.sheet = .shareSession(session)
        case ("rename-project", _, let project?):
            model.sheet = .renameProject(project)
        case ("remove-project", _, let project?):
            model.sheet = .removeProject(project)
        case ("end-active-sessions", _, let project?):
            model.sheet = .endActiveSessions(project, model.snapshot.listedSessions(of: project.id).filter { !$0.isEnded })
        case ("new-session", _, _):
            model.sheet = .newSession(project: project?.id)
        case ("new-group", _, _):
            model.sheet = .newGroup(project: project?.id)
        case ("rename-group", _, let project?):
            if let group = project.groups?.first {
                model.sheet = .renameGroup(project, group)
            }
        case ("remove-group", _, let project?):
            if let group = project.groups?.first {
                model.sheet = .removeGroup(project, group)
            }
        case ("end-active-group", _, let project?):
            if let group = project.groups?.first {
                model.sheet = .endActiveGroupSessions(group, model.sessions(of: group, in: project).filter(\.isActive))
            }
        default:
            break
        }

        if let link = value(after: "--link") {
            LinkOpener.open(link, in: NSApp.windows.first { $0.isVisible && $0.canBecomeMain })
        }
        if CommandLine.arguments.contains("--problem") {
            model.problem = HavenRequestError.offline.localizedDescription
        }
        if let sample = value(after: "--sample-notification").flatMap(SampleNotification.init) {
            SessionNotifications.shared.showSample(sample, in: model)
        }
    }

    private static func value(after argument: String) -> String? {
        let arguments = CommandLine.arguments
        guard let index = arguments.firstIndex(of: argument), index + 1 < arguments.count else {
            return nil
        }
        return arguments[index + 1]
    }
}
#endif
