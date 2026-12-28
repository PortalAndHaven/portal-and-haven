import HavenClient
import HavenCore
import HavenLink
import Observation
import SwiftUI

struct SessionRoute: Hashable, Codable {
    let haven: UUID
    let session: SessionID
}

// A window of the iPad that "Open in new window" opens. The id makes each one a new window:
// iPadOS shows an open window with the same value again, and that window can show a different
// session now.
struct SessionWindow: Hashable, Codable {
    let id: UUID
    let route: SessionRoute

    init(_ route: SessionRoute) {
        id = UUID()
        self.route = route
    }
}

// A group of a project, on its own screen (decision of 2026-12-03).
struct GroupRoute: Hashable {
    let haven: UUID
    let project: UUID
    let group: UUID
}

// A screen above the list: a session or a group.
enum ListRoute: Hashable {
    case session(SessionRoute)
    case group(GroupRoute)

    var haven: UUID {
        switch self {
        case .session(let route): route.haven
        case .group(let route): route.haven
        }
    }
}

enum AppTab: String {
    case sessions
    case havens
    case settings
}

// The place where the user is in one window of Portal. The tabs of the iPhone and the sidebar of the
// iPad share it. So a window of the iPad that gets narrow or wide shows the same session after the
// change.
@Observable
final class PhoneNavigation {
    var tab = AppTab.sessions
    var path: [ListRoute] = []
    // The Haven that the tab Havens shows. The menu of a Haven in the list of sessions sets it.
    var shownHavens: [UUID] = []
    // The session that opened before Haven listed its sessions.
    private var sessionToCheck: (route: SessionRoute, expandsItsPlace: Bool)?
    @ObservationIgnored private var partsOnTheScreen: SessionParts?

    // The session on the screen. Nil for the list, for the screen of a group and for a different tab.
    var shownSession: SessionRoute? {
        guard tab == .sessions, case .session(let route) = path.last else {
            return nil
        }
        return route
    }

    var pathShowsASession: Bool {
        guard case .session = path.last else {
            return false
        }
        return true
    }

    func show(_ session: SessionRoute) {
        tab = .sessions
        if path != [.session(session)] {
            path = [.session(session)]
        }
    }

    func showTheList() {
        tab = .sessions
        path = []
    }

    func showDetails(of haven: UUID) {
        shownHavens = [haven]
        tab = .havens
    }

    // The new session takes the place of the ended one on the screen, with no move between two
    // screens. It does nothing when the user left the screen of the ended session.
    func showContinued(_ continued: SessionRoute, inPlaceOf ended: SessionRoute) {
        guard path.last == .session(ended) else {
            return
        }
        var change = Transaction()
        change.disablesAnimations = true
        withTransaction(change) {
            path = path.dropLast() + [.session(continued)]
        }
    }

    // MARK: - The parts of the session on the screen

    // For a new screen of the session that shows already, these are the parts of its old screen.
    func parts(of route: SessionRoute) -> SessionParts {
        if let partsOnTheScreen, partsOnTheScreen.route == route {
            return partsOnTheScreen
        }
        return SessionParts(of: route)
    }

    func appeared(_ parts: SessionParts) {
        parts.screens += 1
        partsOnTheScreen = parts
    }

    func disappeared(_ parts: SessionParts) {
        parts.screens -= 1
        guard shownSession == parts.route else {
            stopWithoutAScreen(parts)
            return
        }
        // After a change between narrow and wide, the new screen can appear after the old one is gone.
        // For a window that closed, no new screen comes.
        Task {
            try? await Task.sleep(for: Self.waitForTheNewScreen)
            stopWithoutAScreen(parts)
        }
    }

    private static let waitForTheNewScreen = Duration.seconds(1)

    private func stopWithoutAScreen(_ parts: SessionParts) {
        guard parts.screens == 0 else {
            return
        }
        parts.stop()
        if partsOnTheScreen === parts {
            partsOnTheScreen = nil
        }
    }

    // MARK: - The session of a notification or of a new window

    // A notification can stay in the list of iOS after Haven removed its session. iPadOS can also
    // open a window again after that. The screen of a session shows a session that Portal does not
    // know as a session that runs. So a session that Haven does not list gets no screen.
    //
    // With `expandsItsPlace`, the sidebar of the iPad shows the row of the session, as on the Mac.
    func open(_ route: SessionRoute, in model: PhoneModel, expandsItsPlace: Bool = false) {
        tab = .sessions
        // A session of a Haven that this device is not paired with has nothing to open. A locked
        // Portal has no connection yet, so the list of Havens decides.
        guard model.havens.contains(where: { $0.id == route.haven }) else {
            return
        }
        if let portal = model.portals[route.haven], portal.knowsTheSessions {
            if portal.snapshot.listsSession(route.session) {
                show(route)
                if expandsItsPlace {
                    model.expandThePlace(of: route)
                }
            }
            return
        }
        // Portal still connects. The screen opens now. It closes again when the sessions arrive
        // without this one.
        show(route)
        sessionToCheck = (route, expandsItsPlace)
    }

    // Nil until Haven listed the sessions of this connection.
    func theOpenedSessionIsListed(in model: PhoneModel) -> Bool? {
        guard let route = sessionToCheck?.route, let portal = model.portals[route.haven], portal.knowsTheSessions else {
            return nil
        }
        return portal.snapshot.listsSession(route.session)
    }

    func checkedTheOpenedSession(isListed: Bool, in model: PhoneModel) {
        guard let (route, expandsItsPlace) = sessionToCheck else {
            return
        }
        sessionToCheck = nil
        if isListed, expandsItsPlace {
            model.expandThePlace(of: route)
        }
        if !isListed, path == [.session(route)] {
            path = []
        }
    }

    // MARK: - A Haven that is gone

    // A screen of a Haven that Portal does not know anymore would be empty.
    func leaveTheHavens(except havens: [UUID]) {
        path.removeAll { !havens.contains($0.haven) }
        shownHavens.removeAll { !havens.contains($0) }
    }
}

extension PhoneModel {
    // The iPhone shows no list next to a session, so its lists stay as the user left them.
    func expandThePlace(of route: SessionRoute) {
        guard ThisDevice.isAnIPad else {
            return
        }
        collapsedHavens.remove(route.haven)
        portals[route.haven]?.expandThePlace(of: route.session)
    }
}

// What the menus of the list and of the sidebar can do now.
extension PhoneModel {
    var havenForANewProject: UUID? {
        havens.first { portals[$0.id]?.takesChanges == true }?.id
    }

    var havenForANewGroup: UUID? {
        havens.first { portals[$0.id]?.takesChanges == true && portals[$0.id]?.knowsGroups == true }?.id
    }

    // What the list of sessions, the sidebar and Overview show. The screen "Havens" shows each Haven.
    var listed: ListedHavens<PairedHaven> {
        ListedHavens(havens.map { haven in
            // A Haven without its keys has no connection.
            portals[haven.id]?.listed(as: haven)
                ?? .init(haven, isOfAnotherPerson: haven.isOfAnotherPerson, isOffline: false, isLoaded: false, hasSessions: false)
        })
    }

    // Without the Havens of a different person, who only shares sessions with this user.
    var ownHavens: [PairedHaven] {
        listed.own
    }

    // Nil when more than one Haven shares nothing. The text then says "somebody".
    var nameOfTheHavenThatSharesNothing: String? {
        let sharingNothing = listed.sharingNothing
        return sharingNothing.count == 1 ? sharingNothing[0].name : nil
    }

    // "Acme Booking API", or "Mac mini › Acme Booking API" with more Havens, as in the designs. A session in
    // a group ends with its group. The place of a shared session names its Haven already.
    func place(of session: SessionSummary, in portal: PortalModel, haven: String) -> String {
        let project = portal.path(of: session)
        guard listed.hasMoreHavens, !portal.onlyLooks else {
            return project
        }
        return project.isEmpty ? haven : "\(haven) › \(project)"
    }

    var havenForANewSession: UUID? {
        havens.first { haven in
            guard let portal = portals[haven.id] else {
                return false
            }
            return portal.takesChanges && !portal.snapshot.projects.isEmpty
        }?.id
    }

    var portalsToSort: [PortalModel] {
        havens.compactMap { portals[$0.id] }.filter(\.canOrderProjects)
    }

    // The banner of a Haven that is offline is above the list, also with more than one Haven.
    // The reason of a Haven that refuses this device does not name the Haven. So that banner
    // shows only when the list has one Haven. A Haven of a different person that is offline leaves the list,
    // with no banner.
    var havensWithABanner: [PairedHaven] {
        let listed = listed

        return listed.own.filter { haven in
            guard let portal = portals[haven.id], portal.isOffline else {
                return false
            }
            return !listed.hasMoreHavens || (portal.refusal == nil && !portal.hidesOfflineAlert)
        }
    }
}

#if DEBUG
extension PhoneNavigation {
    // Waits for the first Haven, because its sessions arrive after the start.
    func openTheScreenOfTheLaunchArguments(in model: PhoneModel, questions: ListQuestions) async {
        let screen = DebugLaunch.screen ?? ""
        guard ["session", "new-session", "add-project"].contains(screen) || DebugLaunch.projectQuestion != nil || DebugLaunch.groupQuestion != nil else {
            return
        }
        for _ in 0..<100 {
            if let haven = model.havens.first, let portal = model.portals[haven.id], portal.snapshot.isLoaded {
                if screen == "session" {
                    let sessions = portal.snapshot.sidebarSessions()
                    let named = sessions.first { portal.snapshot.session($0)?.name == DebugLaunch.sessionName || $0.rawValue == DebugLaunch.sessionName }
                    if let session = DebugLaunch.sessionName == nil ? sessions.first : named {
                        show(SessionRoute(haven: haven.id, session: session))
                    }
                }
                if let question = DebugLaunch.groupQuestion {
                    show(theGroupQuestion: question, of: haven.id, in: portal, questions: questions)
                }
                if let question = DebugLaunch.projectQuestion {
                    show(theProjectQuestion: question, of: haven.id, in: portal, questions: questions)
                }
                if screen == "add-project" {
                    questions.addProject = AddProjectRequest(haven: haven.id)
                }
                if screen == "new-session" {
                    questions.newSession = NewSessionRequest(haven: haven.id)
                }
                return
            }
            try? await Task.sleep(for: .milliseconds(100))
        }
    }

    private func show(theGroupQuestion question: String, of haven: UUID, in portal: PortalModel, questions: ListQuestions) {
        let withAGroup = portal.snapshot.projects.filter { !($0.groups ?? []).isEmpty }
        guard let project = withAGroup.first(where: { $0.name == DebugLaunch.projectName }) ?? withAGroup.first, let group = project.groups?.first else {
            return
        }
        let route = GroupQuestionRoute(portal: portal, project: project, group: group)
        switch question {
        case "open": path = [.group(GroupRoute(haven: haven, project: project.id, group: group.id))]
        case "new-group": questions.newGroup = NewGroupRequest(haven: haven, project: project.id)
        case "rename": questions.groupToRename = route
        case "remove": questions.groupToRemove = route
        case "remove-active": questions.askAboutActiveSessions(of: route)
        default: break
        }
    }

    private func show(theProjectQuestion question: String, of haven: UUID, in portal: PortalModel, questions: ListQuestions) {
        let named = portal.snapshot.projects.first { $0.name == DebugLaunch.projectName }
        guard let project = DebugLaunch.projectName == nil ? portal.snapshot.projects.first : named else {
            return
        }
        let route = ProjectRoute(haven: haven, project: project)
        switch question {
        case "rename": questions.projectToRename = route
        case "remove": questions.projectToRemove = route
        case "remove-active": questions.removalWithActiveSessions = ListQuestions.ActiveRemoval(route: route, sessions: 4)
        default: break
        }
    }
}
#endif
