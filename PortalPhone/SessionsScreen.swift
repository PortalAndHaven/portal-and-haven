import HavenClient
import HavenCore
import HavenLink
import SwiftUI

struct SessionRoute: Hashable {
    let haven: UUID
    let session: SessionID
}

struct NewSessionRequest: Identifiable {
    let haven: UUID
    var project: UUID?

    var id: UUID { haven }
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
    // Opens the screen of a Haven in the tab Havens.
    let showDetails: (UUID) -> Void
    @State private var path: [SessionRoute] = []
    @State private var newSession: NewSessionRequest?

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: Self.gapBetweenBlocks(onItsSide: isOnItsSide)) {
                    ForEach(havensWithABanner) { haven in
                        if let portal = model.portals[haven.id] {
                            WarningBanner(text: portal.offlineText(for: haven.name), retry: portal.retry)
                        }
                    }
                    ForEach(model.havens) { haven in
                        if let portal = model.portals[haven.id] {
                            HavenSection(
                                haven: haven,
                                portal: portal,
                                showsHeader: model.havens.count > 1,
                                open: { path.append(SessionRoute(haven: haven.id, session: $0)) },
                                newSession: { newSession = NewSessionRequest(haven: haven.id, project: $0) },
                                showDetails: { showDetails(haven.id) }
                            )
                        }
                    }
                }
                .padding(.horizontal, SideLayout.contentPadding(for: sideSafeArea))
                .padding(.top, Self.paddingAtTheTop)
                .padding(.bottom, Self.paddingAtTheBottom)
            }
            // The side padding of the design counts from the edge of the screen.
            .ignoresSafeArea(.container, edges: .horizontal)
            .background(Palette.listBackground)
            .refreshable {
                await model.retryNow()
            }
            .navigationTitle("Sessions")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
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
            .navigationDestination(for: SessionRoute.self) { route in
                if let portal = model.portals[route.haven] {
                    SessionScreen(portal: portal, id: route.session)
                }
            }
            .sheet(item: $newSession) { request in
                NewSessionSheet(request: request) { route in
                    path = [route]
                }
            }
            #if DEBUG
            .task {
                await openTheScreenOfTheLaunchArguments()
            }
            #endif
        }
        // A session uses the whole screen. The tabs come back with the list.
        .toolbarVisibility(path.isEmpty ? .automatic : .hidden, for: .tabBar)
    }

    #if DEBUG
    // Waits for the first Haven, because its sessions arrive after the start.
    private func openTheScreenOfTheLaunchArguments() async {
        guard let screen = DebugLaunch.screen, ["session", "new-session"].contains(screen) else {
            return
        }
        for _ in 0..<100 {
            if let haven = model.havens.first, let portal = model.portals[haven.id], portal.snapshot.isLoaded {
                if screen == "new-session" {
                    newSession = NewSessionRequest(haven: haven.id)
                    return
                }
                let sessions = portal.snapshot.sidebarSessions()
                let named = sessions.first { portal.snapshot.session($0)?.name == DebugLaunch.sessionName || $0.rawValue == DebugLaunch.sessionName }
                if let session = DebugLaunch.sessionName == nil ? sessions.first : named {
                    path = [SessionRoute(haven: haven.id, session: session)]
                    return
                }
            }
            try? await Task.sleep(for: .milliseconds(100))
        }
    }
    #endif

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
            return model.havens.count == 1 || portal.refusal == nil
        }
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
    let showDetails: () -> Void

    private var isCollapsed: Bool {
        showsHeader && model.collapsedHavens.contains(haven.id)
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
        } else if portal.snapshot.projects.isEmpty {
            if showsHeader {
                Text("No projects")
                    .font(.system(size: 16))
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, 4)
            } else {
                NoProjects(haven: haven.name)
            }
        } else {
            VStack(alignment: .leading, spacing: showsHeader ? 18 : SessionsScreen.gapBetweenBlocks(onItsSide: isOnItsSide)) {
                ForEach(portal.snapshot.projects) { project in
                    ProjectSection(portal: portal, project: project, open: open, newSession: { newSession(project.id) })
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
            Button {
                newSession(nil)
            } label: {
                Label("New session", icon: .plus, size: 19)
            }
            .disabled(!portal.isConnected || portal.snapshot.projects.isEmpty)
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
    let project: Project
    let open: (SessionID) -> Void
    let newSession: () -> Void

    private var isCollapsed: Bool {
        portal.collapsedProjects.contains(project.id)
    }

    var body: some View {
        let sessions = portal.snapshot.listedSessions(of: project.id)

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
            }
            .accessibilityHint(isCollapsed ? "Shows the sessions" : "Hides the sessions")

            if !isCollapsed {
                ListCard {
                    if sessions.isEmpty {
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
                    ForEach(sessions) { session in
                        if session.id != sessions.first?.id {
                            RowSeparator(inset: 46)
                        }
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

    private func toggle() {
        if isCollapsed {
            portal.collapsedProjects.remove(project.id)
        } else {
            portal.collapsedProjects.insert(project.id)
        }
    }
}

// One session in the list. Phase 2 knows what phase 1 knows: the session runs, or it ended.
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
                Text(StateBadge.label(for: session) ?? session.programName)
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
                Text("A session needs a project folder. In Portal on \(haven), add a folder as a project.")
                    .font(.system(size: 16))
                    .designLineHeight(1.3)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: 300)
            .frame(maxWidth: .infinity)
            .padding(.bottom, 150)
        }
    }
}
