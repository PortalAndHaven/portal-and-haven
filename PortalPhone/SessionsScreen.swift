import HavenClient
import HavenCore
import HavenLink
import SwiftUI

// One session of one Haven, as a place in the navigation.
struct SessionRoute: Hashable {
    let haven: UUID
    let session: SessionID
}

// A request for the sheet "New session".
struct NewSessionRequest: Identifiable {
    let haven: UUID
    var project: UUID?

    var id: UUID { haven }
}

// The tab Sessions: each project with its sessions.
struct SessionsScreen: View {
    @Environment(PhoneModel.self) private var model
    @State private var path: [SessionRoute] = []
    @State private var newSession: NewSessionRequest?

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    ForEach(model.havens) { haven in
                        if let portal = model.portals[haven.id] {
                            HavenSection(
                                haven: haven,
                                portal: portal,
                                showsHeader: model.havens.count > 1,
                                open: { path.append(SessionRoute(haven: haven.id, session: $0)) },
                                newSession: { newSession = NewSessionRequest(haven: haven.id, project: $0) }
                            )
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 24)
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
                        Label("More", systemImage: "ellipsis")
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
                if let session = portal.snapshot.sidebarSessions().first {
                    path = [SessionRoute(haven: haven.id, session: session)]
                    return
                }
            }
            try? await Task.sleep(for: .milliseconds(100))
        }
    }
    #endif

    // The first Haven that has a connection and a project.
    private var havenForANewSession: UUID? {
        model.havens.first { haven in
            guard let portal = model.portals[haven.id] else {
                return false
            }
            return portal.isConnected && !portal.snapshot.projects.isEmpty
        }?.id
    }

    private func collapse(_ collapsed: Bool) {
        for portal in model.portals.values {
            portal.collapsedProjects = collapsed ? Set(portal.snapshot.projects.map(\.id)) : []
        }
    }
}

// The projects of one Haven. With more than one Haven, each Haven has a header.
private struct HavenSection: View {
    let haven: PairedHaven
    let portal: PortalModel
    let showsHeader: Bool
    let open: (SessionID) -> Void
    let newSession: (UUID?) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            if showsHeader {
                header
            } else if portal.isOffline {
                WarningBanner(text: portal.offlineText(for: haven.name), retry: portal.retry)
            }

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
                NoProjects(haven: haven.name)
            } else {
                VStack(alignment: .leading, spacing: 24) {
                    ForEach(portal.snapshot.projects) { project in
                        ProjectSection(portal: portal, project: project, open: open, newSession: { newSession(project.id) })
                    }
                }
                .opacity(portal.isConnected ? 1 : 0.45)
                .disabled(!portal.isConnected)
            }
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: "desktopcomputer")
                .font(.system(size: 18))
                .foregroundStyle(.secondary)
            Text(haven.name)
                .font(.system(size: 22, weight: .bold))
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
        }
        .padding(.leading, 2)
    }
}

// One project: its header, and the card with its sessions.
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
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .lineSpacing(3)
        }
        .frame(maxWidth: 300)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 60)
    }
}
