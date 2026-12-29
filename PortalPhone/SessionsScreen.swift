import HavenClient
import HavenCore
import HavenLink
import SwiftUI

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
    @Environment(\.isOnItsSide) private var isOnItsSide
    @Environment(\.sideSafeArea) private var sideSafeArea
    @Bindable var navigation: PhoneNavigation
    let questions: ListQuestions
    let addHaven: () -> Void
    @State private var searchText = ""

    // At the start of Portal, a Haven of a different person that connects is in no list yet. When it is the
    // only one, the screen says that Portal connects to it.
    private var shownHavens: [PairedHaven] {
        let listed = model.listed
        return listed.all.isEmpty && listed.sharingNothing.isEmpty ? Array(model.havens.prefix(1)) : listed.all
    }

    var body: some View {
        NavigationStack(path: $navigation.path) {
            ScrollView {
                if !SessionSearch(searchText).isEmpty {
                    SearchResults(search: SessionSearch(searchText)) { route in
                        navigation.path.append(.session(route))
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, SideLayout.contentPadding(for: sideSafeArea))
                    .padding(.top, Self.paddingAtTheTop)
                    .padding(.bottom, Self.paddingAtTheBottom)
                } else {
                    VStack(alignment: .leading, spacing: Self.gapBetweenBlocks(onItsSide: isOnItsSide)) {
                        if model.demo != nil {
                            DemoBanner(close: model.closeDemo)
                        }
                        ForEach(model.havensWithABanner) { haven in
                            if let portal = model.portals[haven.id] {
                                offlineBanner(of: haven, portal)
                            }
                        }
                        NeedsYouSection { route in
                            navigation.path.append(.session(route))
                        }
                        if !model.listed.sharingNothing.isEmpty {
                            InTheCenterOfTheList {
                                NothingShared(haven: model.nameOfTheHavenThatSharesNothing, addHaven: addHaven)
                            }
                        }
                        ForEach(shownHavens) { haven in
                            if let portal = model.portals[haven.id] {
                                HavenSection(
                                    haven: haven,
                                    portal: portal,
                                    showsHeader: model.listed.hasMoreHavens && !portal.onlyLooks,
                                    open: { navigation.path.append(.session(SessionRoute(haven: haven.id, session: $0))) },
                                    newSession: { questions.newSession = NewSessionRequest(haven: haven.id, project: $0) },
                                    addProject: { questions.addProject = AddProjectRequest(haven: haven.id) },
                                    rename: { questions.projectToRename = ProjectRoute(haven: haven.id, project: $0) },
                                    remove: { questions.projectToRemove = ProjectRoute(haven: haven.id, project: $0) },
                                    showDetails: { navigation.showDetails(of: haven.id) },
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
                    ListMenu(questions: questions) {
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
                        if let haven = model.havenForANewSession {
                            questions.newSession = NewSessionRequest(haven: haven)
                        }
                    } label: {
                        Label("New session", icon: .plus, size: 22)
                    }
                    .buttonStyle(.glassProminent)
                    .tint(Palette.primaryButton)
                    .disabled(model.havenForANewSession == nil)
                }
            }
            .navigationDestination(for: ListRoute.self) { listRoute in
                switch listRoute {
                case .session(let route):
                    if let portal = model.portals[route.haven] {
                        SessionScreen(portal: portal, route: route, navigation: navigation)
                        // The screen keeps state of its session. So a new session at the same place
                        // of the path must get a new screen.
                        .id(route)
                    }
                case .group(let route):
                    if let portal = model.portals[route.haven] {
                        GroupScreen(
                            portal: portal,
                            route: route,
                            open: { navigation.path.append(.session(SessionRoute(haven: route.haven, session: $0))) },
                            actions: groupActions(of: route.haven)
                        )
                    }
                }
            }
            // The screen of a session shows the problems of its own requests. So the message of the
            // list is only for a request from the list, such as "Rename" and "Remove" of a project.
            .listQuestions(questions, problemsOf: navigation.pathShowsASession ? [] : model.havens.map(\.id), open: navigation.show)
        }
        // A session uses the whole screen. The tabs come back with the list and with the screen
        // of a group, as in the drawing "Group · iPhone".
        .toolbarVisibility(navigation.pathShowsASession ? .hidden : .automatic, for: .tabBar)
    }

    // What the rows of a group can ask for.
    private func groupActions(of haven: UUID) -> GroupActions {
        GroupActions(
            open: { navigation.path.append(.group($0)) },
            newSession: { questions.newSession = NewSessionRequest(haven: haven, project: $0, group: $1) },
            newGroup: { questions.newGroup = NewGroupRequest(haven: haven, project: $0) },
            rename: { project, group in
                if let portal = model.portals[haven] {
                    questions.groupToRename = GroupQuestionRoute(portal: portal, project: project, group: group)
                }
            },
            remove: { project, group in
                if let portal = model.portals[haven] {
                    questions.askToRemove(group, of: project, in: portal)
                }
            }
        )
    }

    // With one Haven, the list has no header that says "Offline". So the user cannot hide its banner.
    private func offlineBanner(of haven: PairedHaven, _ portal: PortalModel) -> some View {
        var hide: (() -> Void)?
        if model.listed.hasMoreHavens {
            hide = { portal.hideOfflineAlert() }
        }
        return WarningBanner(text: portal.offlineText(for: haven.name), retry: portal.retry, hide: hide)
    }
}

// The menu "More" of the list of the iPhone and of the sidebar of the iPad.
struct ListMenu<Title: View>: View {
    @Environment(PhoneModel.self) private var model
    let questions: ListQuestions
    // Nil while the sidebar must stay, and on the iPhone.
    var hideSidebar: (() -> Void)?
    @ViewBuilder let title: () -> Title

    private struct Value: Equatable {
        let havenForANewProject: UUID?
        let havenForANewGroup: UUID?
        let canSort: Bool
        let canHideTheSidebar: Bool
    }

    private var value: Value {
        Value(
            havenForANewProject: model.havenForANewProject,
            havenForANewGroup: model.havenForANewGroup,
            canSort: !model.portalsToSort.isEmpty,
            canHideTheSidebar: hideSidebar != nil
        )
    }

    var body: some View {
        Steady(for: value) { value in
            Menu {
                items(of: value)
                if value.canHideTheSidebar {
                    Divider()
                    Button {
                        hideSidebar?()
                    } label: {
                        Label("Hide sidebar", icon: .panelLeft, size: 19)
                    }
                }
            } label: {
                title()
            }
        }
    }

    @ViewBuilder private func items(of value: Value) -> some View {
        Button {
            questions.addProject = value.havenForANewProject.map { AddProjectRequest(haven: $0) }
        } label: {
            Label("Add project", icon: .folderPlus, size: 19)
        }
        .disabled(value.havenForANewProject == nil)
        if let haven = value.havenForANewGroup {
            Button {
                questions.newGroup = NewGroupRequest(haven: haven)
            } label: {
                Label("New group", icon: .layers, size: 19)
            }
        }
        Divider()
        Button {
            model.portalsToSort.forEach { $0.sortTheProjectsByName() }
        } label: {
            Label("Sort by name", icon: .arrowDownAZ, size: 19)
        }
        .disabled(!value.canSort)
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
    }

    // The sidebar of the iPad also collapses a group. On the iPhone, a group has its own screen, so
    // its id in the list changes nothing there. "Expand all" opens each Haven too. Without that, the
    // projects of a collapsed Haven stay out of view.
    private func collapse(_ collapsed: Bool) {
        for portal in model.portals.values {
            let groups = portal.snapshot.projects.flatMap { $0.groups ?? [] }.map(\.id)
            portal.collapsedProjects = collapsed ? Set(portal.snapshot.projects.map(\.id) + groups) : []
        }
        if !collapsed {
            model.collapsedHavens = []
        }
    }
}
