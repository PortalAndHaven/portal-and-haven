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

    @Environment(PhoneModel.self) private var model
    // Opens the screen of a Haven in the tab Havens.
    let showDetails: (UUID) -> Void
    @State private var path: [SessionRoute] = []
    @State private var newSession: NewSessionRequest?

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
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
                .padding(.horizontal, 16)
                .padding(.top, Self.paddingAtTheTop)
                .padding(.bottom, Self.paddingAtTheBottom)
            }
            .background(Palette.listBackground)
            .refreshable {
                await model.retryNow()
            }
            .navigationTitle("Sessions")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button("Collapse all", systemImage: "chevron.down.2") { collapse(true) }
                        Button("Expand all", systemImage: "chevron.up.chevron.down") { collapse(false) }
                    } label: {
                        // A menu in the bar does not show its label with the text colors of the
                        // design: the dots are white on the white button. So the label and its
                        // tint keep the colors of iOS.
                        Label("More", systemImage: "ellipsis")
                            .foregroundStyle(Color.primary)
                    }
                    .tint(.primary)
                }
                ToolbarSpacer(.fixed, placement: .topBarTrailing)
                ToolbarItem(placement: .topBarTrailing) {
                    Button("New session", systemImage: "plus") {
                        if let haven = havenForANewSession {
                            newSession = NewSessionRequest(haven: haven)
                        }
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
                let named = sessions.first { portal.snapshot.session($0)?.name == DebugLaunch.sessionName }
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
                    ProgressView()
                    Text("Portal connects to \(haven.name).")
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
            VStack(alignment: .leading, spacing: showsHeader ? 18 : 24) {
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
                Image(systemName: "desktopcomputer")
                    .font(.system(size: 18))
                    .foregroundStyle(.secondary)
                Text(haven.name)
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(.primary)
                if portal.isConnected {
                    Circle()
                        .fill(Palette.green)
                        .frame(width: 8, height: 8)
                } else if portal.isOffline {
                    Image(systemName: "wifi.slash")
                        .font(.system(size: 14))
                        .foregroundStyle(Palette.warning)
                    Text("Offline")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Palette.warningText)
                } else {
                    ProgressView()
                        .controlSize(.small)
                }
                Spacer()
                Image(systemName: isCollapsed ? "chevron.right" : "chevron.down")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.tertiary)
                    .frame(width: 18, height: 18)
            }
            .padding(.leading, 2)
            .padding(.trailing, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("New session", systemImage: "plus") {
                newSession(nil)
            }
            .disabled(!portal.isConnected || portal.snapshot.projects.isEmpty)
            Divider()
            Button("Show details", systemImage: "info.circle", action: showDetails)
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
                    Image(systemName: project.isHomeFolder ? "house" : "folder")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(Palette.accent)
                    Text(project.name)
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(.primary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: isCollapsed ? "chevron.right" : "chevron.down")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.tertiary)
                }
                .padding(.leading, 2)
                .padding(.trailing, 4)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .contextMenu {
                Button("New session", systemImage: "plus", action: newSession)
            }
            .accessibilityHint(isCollapsed ? "Shows the sessions" : "Hides the sessions")

            if !isCollapsed {
                ListCard {
                    if sessions.isEmpty {
                        Button(action: newSession) {
                            HStack(spacing: 12) {
                                Image(systemName: "plus")
                                    .font(.system(size: 14, weight: .semibold))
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
            Image(systemName: "chevron.right")
                .font(.system(size: 13, weight: .semibold))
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
                Image(systemName: "folder")
                    .font(.system(size: 28))
                    .foregroundStyle(Palette.accent)
                    .frame(width: 72, height: 72)
                    .background(Palette.selectedRow, in: Circle())
                Text("No projects")
                    .font(.system(size: 22, weight: .bold))
                Text("A session needs a project folder. Add a folder on \(haven) as a project, in Portal on that Mac.")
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
