import HavenClient
import HavenCore
import HavenLink
import SwiftUI

struct SessionRoute: Hashable {
    let haven: UUID
    let session: SessionID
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
}

struct NewSessionRequest: Identifiable {
    let haven: UUID
    var project: UUID?
    var group: UUID?

    var id: UUID { haven }
}

struct NewGroupRequest: Identifiable {
    let haven: UUID
    var project: UUID?

    var id: UUID { haven }
}

// A group of one Haven, for its sheet or its question.
struct GroupQuestionRoute: Identifiable {
    let portal: PortalModel
    let project: Project
    let group: ProjectGroup
    // For the second question: the number of active sessions of the group.
    var activeCount = 0

    var id: UUID { group.id }
}

// What the rows and the screen of a group can ask the list for.
struct GroupActions {
    let open: (GroupRoute) -> Void
    let newSession: (UUID, UUID) -> Void
    let newGroup: (UUID?) -> Void
    let rename: (Project, ProjectGroup) -> Void
    let remove: (Project, ProjectGroup) -> Void
}

struct SessionsScreen: View {
    static let paddingAtTheTop: CGFloat = 8
    static let paddingAtTheBottom: CGFloat = 24

    // The design for an iPhone on its side has less room between two blocks.
    static func gapBetweenBlocks(onItsSide: Bool) -> CGFloat {
        onItsSide ? 18 : 24
    }

    @Environment(PhoneModel.self) private var model
    @Environment(PhoneNotifications.self) private var notifications
    @Environment(\.isOnItsSide) private var isOnItsSide
    @Environment(\.sideSafeArea) private var sideSafeArea
    // Opens the screen of a Haven in the tab Havens.
    let showDetails: (UUID) -> Void
    @State private var path: [ListRoute] = []
    @State private var newGroup: NewGroupRequest?
    @State private var groupToRename: GroupQuestionRoute?
    // The question "Remove <group>?".
    @State private var groupToRemove: GroupQuestionRoute?
    // The second question, when the user ends the sessions of the group and some are active.
    @State private var groupWithActiveSessions: GroupQuestionRoute?
    // The session of a notification that opened before Haven listed its sessions.
    @State private var sessionOfANotification: SessionRoute?
    @State private var newSession: NewSessionRequest?
    @State private var addProject: AddProjectRequest?
    @State private var projectToRename: ProjectRoute?
    // The question "Remove ...?".
    @State private var projectToRemove: ProjectRoute?
    // The second question, when sessions of the project are active.
    @State private var removalWithActiveSessions: ActiveRemoval?
    @State private var searchText = ""

    private struct ActiveRemoval {
        let route: ProjectRoute
        let sessions: Int
    }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                if !SessionSearch(searchText).isEmpty {
                    SearchResults(search: SessionSearch(searchText)) { route in
                        path.append(.session(route))
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, SideLayout.contentPadding(for: sideSafeArea))
                    .padding(.top, Self.paddingAtTheTop)
                    .padding(.bottom, Self.paddingAtTheBottom)
                } else {
                    VStack(alignment: .leading, spacing: Self.gapBetweenBlocks(onItsSide: isOnItsSide)) {
                        ForEach(havensWithABanner) { haven in
                            if let portal = model.portals[haven.id] {
                                offlineBanner(of: haven, portal)
                            }
                        }
                        NeedsYouSection { route in
                            path.append(.session(route))
                        }
                        ForEach(model.havens) { haven in
                            if let portal = model.portals[haven.id] {
                                HavenSection(
                                    haven: haven,
                                    portal: portal,
                                    showsHeader: model.havens.count > 1,
                                    open: { path.append(.session(SessionRoute(haven: haven.id, session: $0))) },
                                    newSession: { newSession = NewSessionRequest(haven: haven.id, project: $0) },
                                    addProject: { addProject = AddProjectRequest(haven: haven.id) },
                                    rename: { projectToRename = ProjectRoute(haven: haven.id, project: $0) },
                                    remove: { projectToRemove = ProjectRoute(haven: haven.id, project: $0) },
                                    showDetails: { showDetails(haven.id) },
                                    groupActions: groupActions(of: haven.id)
                                )
                            }
                        }
                    }
                    // For a moment after a new connection, the list has no content. Without a
                    // width of its own, the list is then as narrow as its padding.
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, SideLayout.contentPadding(for: sideSafeArea))
                    .padding(.top, Self.paddingAtTheTop)
                    .padding(.bottom, Self.paddingAtTheBottom)
                }
            }
            // The side padding of the design counts from the edge of the screen.
            .ignoresSafeArea(.container, edges: .horizontal)
            .background(Palette.listBackground)
            .refreshable {
                await model.retryNow()
            }
            .navigationTitle("Sessions")
            // The field is below the title, as in the drawing "Home · iPhone".
            .searchable(text: $searchText, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search sessions")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button {
                            if let haven = havenForANewProject {
                                addProject = AddProjectRequest(haven: haven)
                            }
                        } label: {
                            Label("Add project", icon: .folderPlus, size: 19)
                        }
                        .disabled(havenForANewProject == nil)
                        if let haven = havenForANewGroup {
                            Button {
                                newGroup = NewGroupRequest(haven: haven)
                            } label: {
                                Label("New group", icon: .layers, size: 19)
                            }
                        }
                        Divider()
                        Button {
                            portalsToSort.forEach { $0.sortTheProjectsByName() }
                        } label: {
                            Label("Sort by name", icon: .arrowDownAZ, size: 19)
                        }
                        .disabled(portalsToSort.isEmpty)
                        Button {
                            collapse(true)
                        } label: {
                            Label("Collapse all", icon: .chevronsDownUp, size: 19)
                        }
                        Button {
                            collapse(false)
                        } label: {
                            Label("Expand all", icon: .chevronsUpDown, size: 19)
                        }
                    } label: {
                        // A menu in the bar does not show its label with the text colors of the
                        // design: the dots are white on the white button. So the label and its
                        // tint keep the colors of iOS.
                        Label("More", icon: .ellipsis, size: 22)
                            .foregroundStyle(Color.primary)
                    }
                    .tint(.primary)
                }
                ToolbarSpacer(.fixed, placement: .topBarTrailing)
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        if let haven = havenForANewSession {
                            newSession = NewSessionRequest(haven: haven)
                        }
                    } label: {
                        Label("New session", icon: .plus, size: 22)
                    }
                    .buttonStyle(.glassProminent)
                    .tint(Palette.primaryButton)
                    .disabled(havenForANewSession == nil)
                }
            }
            .navigationDestination(for: ListRoute.self) { listRoute in
                switch listRoute {
                case .session(let route):
                    if let portal = model.portals[route.haven] {
                        SessionScreen(portal: portal, id: route.session) { continued in
                            showContinued(SessionRoute(haven: route.haven, session: continued), inPlaceOf: route)
                        }
                        // The screen keeps state of its session. So a new session at the same place
                        // of the path must get a new screen.
                        .id(route)
                        // The notifications of a session that the user opens leave the list of iOS.
                        .onAppear { notifications.sessionOpened(route) }
                        .onDisappear { notifications.sessionClosed(route) }
                    }
                case .group(let route):
                    if let portal = model.portals[route.haven] {
                        GroupScreen(
                            portal: portal,
                            route: route,
                            open: { path.append(.session(SessionRoute(haven: route.haven, session: $0))) },
                            actions: groupActions(of: route.haven)
                        )
                    }
                }
            }
            .sheet(item: $newSession) { request in
                NewSessionSheet(request: request) { route in
                    path = [.session(route)]
                }
            }
            .sheet(item: $newGroup) { request in
                if let portal = model.portals[request.haven] {
                    NewGroupSheet(portal: portal, project: request.project)
                }
            }
            .sheet(item: $groupToRename) { route in
                RenameGroupSheet(portal: route.portal, project: route.project, group: route.group)
            }
            .alert(groupToRemove.map { GroupQuestion.removeTitle(for: $0.group) } ?? "", isPresented: asksToRemoveAGroup, presenting: groupToRemove) { route in
                Button("Keep the sessions") {
                    route.portal.confirmRemoval(of: route.group, in: route.project, endsSessions: false)
                }
                Button("End the sessions", role: .destructive) {
                    askAboutActiveSessions(of: route)
                }
                Button("Cancel", role: .cancel) {}
            } message: { route in
                Text("\(GroupQuestion.count(route.portal.sessions(of: route.group, in: route.project).count)) You can keep them in the project \(route.project.name).")
            }
            .alert(
                ActiveSessionsQuestion.title(for: groupWithActiveSessions?.activeCount ?? 0),
                isPresented: asksAboutActiveGroupSessions,
                presenting: groupWithActiveSessions
            ) { route in
                Button("End and remove", role: .destructive) {
                    route.portal.remove(route.group, endsSessions: true)
                }
                Button("Cancel", role: .cancel) {}
            } message: { route in
                Text(ActiveSessionsQuestion.message(for: route.activeCount))
            }
            .sheet(item: $addProject) { request in
                AddProjectSheet(request: request)
            }
            .sheet(item: $projectToRename) { route in
                if let portal = model.portals[route.haven] {
                    RenameProjectSheet(portal: portal, project: route.project)
                }
            }
            .accentBelowTheAlerts()
            .alert("Remove \(projectToRemove?.project.name ?? "this project")?", isPresented: asksToRemove, presenting: projectToRemove) { route in
                Button("Cancel", role: .cancel) {}
                Button("Remove", role: .destructive) {
                    confirmRemoval(of: route)
                }
            } message: { route in
                Text(model.portals[route.haven]?.removalMessage(for: route.project) ?? "")
            }
            .alert(
                ActiveSessionsQuestion.title(for: removalWithActiveSessions?.sessions ?? 0),
                isPresented: asksAboutActiveSessions,
                presenting: removalWithActiveSessions
            ) { removal in
                Button("End and remove", role: .destructive) {
                    model.portals[removal.route.haven]?.remove(removal.route.project)
                }
                Button("Cancel", role: .cancel) {}
            } message: { removal in
                Text(ActiveSessionsQuestion.message(for: removal.sessions))
            }
            .alert("That didn't work", isPresented: hasProblem) {
                Button("OK") {}
            } message: {
                Text(portalWithAProblem?.problem ?? "")
            }
            .textColorInTheAlerts()
            // The user tapped a notification. Its session opens, also while Portal still
            // connects: the screen of a session can show before Haven listed the session.
            .onChange(of: notifications.openRequest, initial: true) { _, request in
                guard let request else {
                    return
                }
                openTheSession(ofTheNotification: request)
                // The request goes away one turn later. The tab bar reads it in this turn.
                Task {
                    notifications.openRequest = nil
                }
            }
            .onChange(of: theSessionOfTheNotificationIsListed) { _, isListed in
                guard let isListed, let route = sessionOfANotification else {
                    return
                }
                sessionOfANotification = nil
                if !isListed, path == [.session(route)] {
                    path = []
                }
            }
            #if DEBUG
            .task {
                await openTheScreenOfTheLaunchArguments()
            }
            #endif
        }
        // A session uses the whole screen. The tabs come back with the list and with the screen
        // of a group, as in the drawing "Group · iPhone".
        .toolbarVisibility(showsASession ? .hidden : .automatic, for: .tabBar)
    }

    #if DEBUG
    // Waits for the first Haven, because its sessions arrive after the start.
    private func openTheScreenOfTheLaunchArguments() async {
        let screen = DebugLaunch.screen ?? ""
        guard ["session", "new-session", "add-project"].contains(screen) || DebugLaunch.projectQuestion != nil || DebugLaunch.groupQuestion != nil else {
            return
        }
        for _ in 0..<100 {
            if let haven = model.havens.first, let portal = model.portals[haven.id], portal.snapshot.isLoaded {
                if let question = DebugLaunch.groupQuestion {
                    let withAGroup = portal.snapshot.projects.filter { !($0.groups ?? []).isEmpty }
                    guard let project = withAGroup.first(where: { $0.name == DebugLaunch.projectName }) ?? withAGroup.first, let group = project.groups?.first else {
                        return
                    }
                    let route = GroupQuestionRoute(portal: portal, project: project, group: group)
                    switch question {
                    case "open": path = [.group(GroupRoute(haven: haven.id, project: project.id, group: group.id))]
                    case "new-group": newGroup = NewGroupRequest(haven: haven.id, project: project.id)
                    case "rename": groupToRename = route
                    case "remove": groupToRemove = route
                    case "remove-active": askAboutActiveSessions(of: route)
                    default: break
                    }
                    return
                }
                if let question = DebugLaunch.projectQuestion {
                    let named = portal.snapshot.projects.first { $0.name == DebugLaunch.projectName }
                    guard let project = DebugLaunch.projectName == nil ? portal.snapshot.projects.first : named else {
                        return
                    }
                    let route = ProjectRoute(haven: haven.id, project: project)
                    switch question {
                    case "rename": projectToRename = route
                    case "remove": projectToRemove = route
                    case "remove-active": removalWithActiveSessions = ActiveRemoval(route: route, sessions: 4)
                    default: break
                    }
                    return
                }
                if screen == "add-project" {
                    addProject = AddProjectRequest(haven: haven.id)
                    return
                }
                if screen == "new-session" {
                    newSession = NewSessionRequest(haven: haven.id)
                    return
                }
                let sessions = portal.snapshot.sidebarSessions()
                let named = sessions.first { portal.snapshot.session($0)?.name == DebugLaunch.sessionName || $0.rawValue == DebugLaunch.sessionName }
                if let session = DebugLaunch.sessionName == nil ? sessions.first : named {
                    path = [.session(SessionRoute(haven: haven.id, session: session))]
                    return
                }
            }
            try? await Task.sleep(for: .milliseconds(100))
        }
    }
    #endif

    // A notification can stay in the list of iOS after Haven removed its session. The screen of
    // a session shows a session that Portal does not know as a session that runs. So a session
    // that Haven does not list gets no screen.
    private func openTheSession(ofTheNotification route: SessionRoute) {
        // A note of a Haven that this iPhone is not paired with has nothing to open. A locked
        // Portal has no connection yet, so the list of Havens decides.
        guard model.havens.contains(where: { $0.id == route.haven }) else {
            return
        }
        if let portal = model.portals[route.haven], portal.knowsTheSessions {
            if portal.snapshot.listsSession(route.session), path != [.session(route)] {
                path = [.session(route)]
            }
            return
        }
        // Portal still connects. The screen opens now. It closes again when the sessions arrive
        // without this one.
        if path != [.session(route)] {
            path = [.session(route)]
        }
        sessionOfANotification = route
    }

    // Nil until Haven listed the sessions of this connection.
    private var theSessionOfTheNotificationIsListed: Bool? {
        guard let route = sessionOfANotification, let portal = model.portals[route.haven], portal.knowsTheSessions else {
            return nil
        }
        return portal.snapshot.listsSession(route.session)
    }

    private var asksToRemove: Binding<Bool> {
        Binding(get: { projectToRemove != nil }, set: { if !$0 { projectToRemove = nil } })
    }

    private var asksAboutActiveSessions: Binding<Bool> {
        Binding(get: { removalWithActiveSessions != nil }, set: { if !$0 { removalWithActiveSessions = nil } })
    }

    private var showsASession: Bool {
        guard case .session = path.last else {
            return false
        }
        return true
    }

    private var asksToRemoveAGroup: Binding<Bool> {
        Binding(get: { groupToRemove != nil }, set: { if !$0 { groupToRemove = nil } })
    }

    private var asksAboutActiveGroupSessions: Binding<Bool> {
        Binding(get: { groupWithActiveSessions != nil }, set: { if !$0 { groupWithActiveSessions = nil } })
    }

    // "End the sessions" asks a second time when sessions of the group are active, as on the Mac.
    private func askAboutActiveSessions(of route: GroupQuestionRoute) {
        let active = route.portal.sessions(of: route.group, in: route.project).filter(\.isActive)
        guard !active.isEmpty else {
            route.portal.remove(route.group, endsSessions: true)
            return
        }
        var withCount = route
        withCount.activeCount = active.count
        groupWithActiveSessions = withCount
    }

    // What the rows of a group can ask for. A group with no session goes at once, because it only
    // sorts sessions.
    private func groupActions(of haven: UUID) -> GroupActions {
        GroupActions(
            open: { path.append(.group($0)) },
            newSession: { newSession = NewSessionRequest(haven: haven, project: $0, group: $1) },
            newGroup: { newGroup = NewGroupRequest(haven: haven, project: $0) },
            rename: { project, group in
                if let portal = model.portals[haven] {
                    groupToRename = GroupQuestionRoute(portal: portal, project: project, group: group)
                }
            },
            remove: { project, group in
                guard let portal = model.portals[haven] else {
                    return
                }
                guard !portal.sessions(of: group, in: project).isEmpty else {
                    portal.askToRemove(group, of: project)
                    return
                }
                groupToRemove = GroupQuestionRoute(portal: portal, project: project, group: group)
            }
        )
    }

    private var havenForANewGroup: UUID? {
        model.havens.first { model.portals[$0.id]?.isConnected == true && model.portals[$0.id]?.knowsGroups == true }?.id
    }

    // The first question names the sessions that end. With active sessions the second question
    // follows, as in Portal on the Mac.
    private func confirmRemoval(of route: ProjectRoute) {
        guard let portal = model.portals[route.haven] else {
            return
        }
        let active = portal.activeSessions(of: route.project)
        guard !active.isEmpty else {
            portal.remove(route.project)
            return
        }
        removalWithActiveSessions = ActiveRemoval(route: route, sessions: active.count)
    }

    // The new session takes the place of the ended one on the screen, with no move between two
    // screens. It does nothing when the user left the screen of the ended session.
    private func showContinued(_ continued: SessionRoute, inPlaceOf ended: SessionRoute) {
        guard path.last == .session(ended) else {
            return
        }
        var change = Transaction()
        change.disablesAnimations = true
        withTransaction(change) {
            path = path.dropLast() + [.session(continued)]
        }
    }

    private var portalWithAProblem: PortalModel? {
        model.portals.values.first { $0.problem != nil }
    }

    // The screen of a session shows the problems of its own requests. So this message is only
    // for a request from the list, such as "Rename" and "Remove" of a project.
    private var hasProblem: Binding<Bool> {
        Binding(
            get: { !showsASession && portalWithAProblem != nil },
            set: { isShown in
                if !isShown {
                    portalWithAProblem?.problem = nil
                }
            }
        )
    }

    private var havenForANewProject: UUID? {
        model.havens.first { model.portals[$0.id]?.isConnected == true }?.id
    }

    private var havenForANewSession: UUID? {
        model.havens.first { haven in
            guard let portal = model.portals[haven.id] else {
                return false
            }
            return portal.isConnected && !portal.snapshot.projects.isEmpty
        }?.id
    }

    // The banner of a Haven that is offline is above the list, also with more than one Haven.
    // The reason of a Haven that refuses this iPhone does not name the Haven. So that banner
    // shows only when Portal has one Haven.
    private var havensWithABanner: [PairedHaven] {
        model.havens.filter { haven in
            guard let portal = model.portals[haven.id], portal.isOffline else {
                return false
            }
            return model.havens.count == 1 || (portal.refusal == nil && !portal.hidesOfflineAlert)
        }
    }

    // With one Haven, the list has no header that says "Offline". So the user cannot hide its banner.
    private func offlineBanner(of haven: PairedHaven, _ portal: PortalModel) -> some View {
        var hide: (() -> Void)?
        if model.havens.count > 1 {
            hide = { portal.hideOfflineAlert() }
        }
        return WarningBanner(text: portal.offlineText(for: haven.name), retry: portal.retry, hide: hide)
    }

    private var portalsToSort: [PortalModel] {
        model.havens.compactMap { model.portals[$0.id] }.filter(\.canOrderProjects)
    }

    // "Expand all" opens each Haven too. Without that, the projects of a collapsed Haven stay
    // out of view.
    private func collapse(_ collapsed: Bool) {
        for portal in model.portals.values {
            portal.collapsedProjects = collapsed ? Set(portal.snapshot.projects.map(\.id)) : []
        }
        if !collapsed {
            model.collapsedHavens = []
        }
    }
}

// The projects of one Haven. With more than one Haven, each Haven has a header.
private struct HavenSection: View {
    @Environment(PhoneModel.self) private var model
    @Environment(\.isOnItsSide) private var isOnItsSide
    let haven: PairedHaven
    let portal: PortalModel
    let showsHeader: Bool
    let open: (SessionID) -> Void
    let newSession: (UUID?) -> Void
    let addProject: () -> Void
    let rename: (Project) -> Void
    let remove: (Project) -> Void
    let showDetails: () -> Void
    let groupActions: GroupActions

    private var isCollapsed: Bool {
        showsHeader && model.collapsedHavens.contains(haven.id)
    }

    private var hasNoProjects: Bool {
        #if DEBUG
        if DebugLaunch.showsNoProjects {
            return true
        }
        #endif
        return portal.snapshot.projects.isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            if showsHeader {
                header
            }
            if !isCollapsed {
                content
            }
        }
    }

    @ViewBuilder private var content: some View {
        if !portal.snapshot.isLoaded {
            if portal.isConnecting {
                HStack(spacing: 10) {
                    Spinner(size: 18)
                    Text("Connecting to \(haven.name)…")
                        .font(.system(size: 15))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 24)
            }
        } else if hasNoProjects {
            if showsHeader {
                Text("No projects")
                    .font(.system(size: 16))
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, 4)
            } else {
                NoProjects(haven: haven.name, canAdd: portal.isConnected, addProject: addProject)
            }
        } else {
            VStack(alignment: .leading, spacing: showsHeader ? 18 : SessionsScreen.gapBetweenBlocks(onItsSide: isOnItsSide)) {
                ForEach(portal.snapshot.projects) { project in
                    ProjectSection(
                        portal: portal,
                        haven: haven.id,
                        project: project,
                        open: open,
                        newSession: { newSession(project.id) },
                        rename: { rename(project) },
                        remove: { remove(project) },
                        groupActions: groupActions
                    )
                }
            }
            .opacity(portal.isConnected ? 1 : 0.45)
            .disabled(!portal.isConnected)
        }
    }

    private var header: some View {
        Button(action: toggle) {
            HStack(spacing: 8) {
                Icon(haven.icon, size: 22)
                    .foregroundStyle(.secondary)
                Text(haven.name)
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(.primary)
                if portal.isConnected {
                    Circle()
                        .fill(Palette.green)
                        .frame(width: 8, height: 8)
                } else if portal.isOffline {
                    Icon(.wifiOff, size: 18)
                        .foregroundStyle(Palette.warning)
                    Text("Offline")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Palette.warningText)
                } else {
                    Spinner(size: 16)
                }
                Spacer()
                Icon(isCollapsed ? .chevronRight : .chevronDown, size: 18)
                    .foregroundStyle(.tertiary)
            }
            .padding(.leading, 2)
            .padding(.trailing, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            // As in the drawing "Haven · iPhone · Home menu · Offline". The user can hide the banner
            // with the same button.
            if portal.isOffline, let retry = portal.retry {
                Button(action: retry) {
                    Label("Retry now", icon: .refreshCw, size: 19)
                }
                Divider()
            }
            Button {
                newSession(nil)
            } label: {
                Label("New session", icon: .plus, size: 19)
            }
            .disabled(!portal.isConnected || portal.snapshot.projects.isEmpty)
            Button(action: addProject) {
                Label("Add project", icon: .folderPlus, size: 19)
            }
            .disabled(!portal.isConnected)
            Divider()
            Button(action: showDetails) {
                Label("Show details", icon: .info, size: 19)
            }
        }
        .accessibilityHint(isCollapsed ? "Shows the projects" : "Hides the projects")
    }

    private func toggle() {
        if model.collapsedHavens.contains(haven.id) {
            model.collapsedHavens.remove(haven.id)
        } else {
            model.collapsedHavens.insert(haven.id)
        }
    }
}

private struct ProjectSection: View {
    let portal: PortalModel
    let haven: UUID
    let project: Project
    let open: (SessionID) -> Void
    let newSession: () -> Void
    let rename: () -> Void
    let remove: () -> Void
    let groupActions: GroupActions

    private var isCollapsed: Bool {
        portal.collapsedProjects.contains(project.id)
    }

    var body: some View {
        // A group is a row between the sessions of its project, with its sessions on its own
        // screen (decision of 2026-12-03). The rows have the one order of the project. A Haven of
        // before the one order gives the groups first, as in the drawing "Home · iPhone".
        let items = portal.snapshot.topLevel(of: project.id)

        VStack(alignment: .leading, spacing: 8) {
            Button(action: toggle) {
                HStack(spacing: 8) {
                    Icon(project.isHomeFolder ? .house : .folder, size: 18)
                        .foregroundStyle(Palette.accent)
                    Text(project.name)
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(.primary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Icon(isCollapsed ? .chevronRight : .chevronDown, size: 16)
                        .foregroundStyle(.tertiary)
                }
                .padding(.leading, 2)
                .padding(.trailing, 4)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .contextMenu {
                Button(action: newSession) {
                    Label("New session", icon: .plus, size: 19)
                }
                if portal.knowsGroups {
                    Button {
                        groupActions.newGroup(project.id)
                    } label: {
                        Label("New group", icon: .layers, size: 19)
                    }
                }
                Divider()
                Button(action: rename) {
                    Label("Rename", icon: .pencil, size: 19)
                }
                // The project of the home folder has no "Remove", as in Portal on the Mac.
                if !project.isHomeFolder {
                    Divider()
                    Button(role: .destructive, action: remove) {
                        Label("Remove", icon: .circleMinus, size: 19)
                    }
                }
            }
            .accessibilityHint(isCollapsed ? "Shows the sessions" : "Hides the sessions")

            if !isCollapsed {
                ListCard {
                    if items.isEmpty {
                        Button(action: newSession) {
                            HStack(spacing: 12) {
                                Icon(.plus, size: 18)
                                    .frame(width: 20, height: 20)
                                Text("New session")
                                    .font(.system(size: 15, weight: .semibold))
                                Spacer()
                            }
                            .foregroundStyle(Palette.accent)
                            .padding(.vertical, 14)
                            .padding(.horizontal, 14)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    ForEach(items) { item in
                        if item.id != items.first?.id {
                            RowSeparator(inset: 46)
                        }
                        switch item {
                        case .group(let group):
                            Button {
                                groupActions.open(GroupRoute(haven: haven, project: project.id, group: group.id))
                            } label: {
                                GroupRow(group: group, sessions: portal.sessions(of: group, in: project))
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                GroupMenuItems(
                                    newSession: { groupActions.newSession(project.id, group.id) },
                                    rename: { groupActions.rename(project, group) },
                                    remove: { groupActions.remove(project, group) }
                                )
                            }
                        case .session(let session):
                            Button {
                                open(session.id)
                            } label: {
                                SessionRow(session: session)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    private func toggle() {
        if isCollapsed {
            portal.collapsedProjects.remove(project.id)
        } else {
            portal.collapsedProjects.insert(project.id)
        }
    }
}

private struct SessionRow: View {
    let session: SessionSummary

    var body: some View {
        HStack(spacing: 12) {
            StateIcon(session: session)
            VStack(alignment: .leading, spacing: 2) {
                Text(session.displayName)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(session.stoppedUnexpectedly ? .secondary : .primary)
                    .lineLimit(1)
                Text(session.stateLabel)
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Icon(.chevronRight, size: 16)
                .foregroundStyle(.tertiary)
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 14)
        .contentShape(Rectangle())
    }
}

// Haven makes one project by itself. So this shows only after the user removed each project.
private struct NoProjects: View {
    let haven: String
    // False while Portal has no connection to the Haven.
    let canAdd: Bool
    let addProject: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            // As high as the free area of the list. So the block is in the center of that area.
            // The list scrolls when the block does not fit.
            Color.clear
                .frame(width: 0)
                .containerRelativeFrame(.vertical) { height, _ in
                    max(height - SessionsScreen.paddingAtTheTop - SessionsScreen.paddingAtTheBottom, 0)
                }
            VStack(spacing: 12) {
                Icon(.folder, size: 32)
                    .foregroundStyle(Palette.accent)
                    .frame(width: 72, height: 72)
                    .background(Palette.selectedRow, in: Circle())
                Text("No projects")
                    .font(.system(size: 22, weight: .bold))
                Text("A session needs a project folder. Add a folder on \(haven) as a project.")
                    .font(.system(size: 16))
                    .designLineHeight(1.3)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Button(action: addProject) {
                    HStack(spacing: 8) {
                        Icon(.folderPlus, size: 18)
                        Text("Add project")
                            .font(.system(size: 17, weight: .semibold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 26)
                    .frame(height: 50)
                    .background(Palette.primaryButton, in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(!canAdd)
                .opacity(canAdd ? 1 : 0.4)
                .padding(.top, 8)
            }
            .frame(maxWidth: 300)
            .frame(maxWidth: .infinity)
            .padding(.bottom, 150)
        }
    }
}
