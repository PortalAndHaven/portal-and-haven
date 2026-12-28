import HavenClient
import HavenCore
import HavenLink
import SwiftUI

// The projects of one Haven. With more than one Haven, each Haven of the user has a header. The sessions that a
// different person shares have one row above them, "Shared by ...", and no header.
struct HavenSection: View {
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
                        showDetails: showDetails,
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
            HavenMenuItems(portal: portal, newSession: { newSession(nil) }, addProject: addProject, showDetails: showDetails)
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

// The menu of the row of a Haven, on the iPhone and in the sidebar of the iPad.
struct HavenMenuItems: View {
    let portal: PortalModel
    let newSession: () -> Void
    let addProject: () -> Void
    let showDetails: () -> Void

    var body: some View {
        // As in the drawing "Haven · iPhone · Home menu · Offline". The user can hide the banner
        // with the same button.
        if portal.isOffline, let retry = portal.retry {
            Button(action: retry) {
                Label.inTheMenuOfARow("Retry now", icon: .refreshCw)
            }
            Divider()
        }
        Button(action: newSession) {
            Label.inTheMenuOfARow("New session", icon: .plus)
        }
        .disabled(!portal.isConnected || portal.snapshot.projects.isEmpty)
        Button(action: addProject) {
            Label.inTheMenuOfARow("Add project", icon: .folderPlus)
        }
        .disabled(!portal.isConnected)
        Divider()
        ShowDetailsItem(showDetails: showDetails)
    }
}

struct ShowDetailsItem: View {
    let showDetails: () -> Void

    var body: some View {
        Button(action: showDetails) {
            Label.inTheMenuOfARow("Show details", icon: .info)
        }
    }
}

// The menu of the row of a project, on the iPhone and in the sidebar of the iPad.
struct ProjectMenuItems: View {
    let project: Project
    let knowsGroups: Bool
    let newSession: () -> Void
    let newGroup: () -> Void
    let rename: () -> Void
    let remove: () -> Void

    var body: some View {
        Button(action: newSession) {
            Label.inTheMenuOfARow("New session", icon: .plus)
        }
        if knowsGroups {
            Button(action: newGroup) {
                Label.inTheMenuOfARow("New group", icon: .layers)
            }
        }
        Divider()
        Button(action: rename) {
            Label.inTheMenuOfARow("Rename", icon: .pencil)
        }
        // The project of the home folder has no "Remove", as in Portal on the Mac.
        if !project.isHomeFolder {
            Divider()
            Button(role: .destructive, action: remove) {
                Label.inTheMenuOfARow("Remove", icon: .circleMinus, color: Palette.red)
            }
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
    // The details of the Haven. The row above the shared sessions is also the row of their Haven.
    let showDetails: () -> Void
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
                    Icon(project.icon, size: 18)
                        .foregroundStyle(Palette.accent)
                    Text(project.name)
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(.primary)
                        .lineLimit(project.hasSharedSessions ? 1 : nil)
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
                if portal.onlyLooks {
                    ShowDetailsItem(showDetails: showDetails)
                } else {
                    ProjectMenuItems(
                        project: project,
                        knowsGroups: portal.knowsGroups,
                        newSession: newSession,
                        newGroup: { groupActions.newGroup(project.id) },
                        rename: rename,
                        remove: remove
                    )
                }
            }
            .accessibilityHint(isCollapsed ? "Shows the sessions" : "Hides the sessions")

            if !isCollapsed {
                ListCard {
                    if items.isEmpty, !portal.onlyLooks {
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
                                if !portal.onlyLooks {
                                    GroupMenuItems(
                                        newSession: { groupActions.newSession(project.id, group.id) },
                                        rename: { groupActions.rename(project, group) },
                                        remove: { groupActions.remove(project, group) }
                                    )
                                }
                            }
                        case .session(let session):
                            Button {
                                open(session.id)
                            } label: {
                                SessionRow(session: session, isShared: portal.isShared(session.id))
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
    // A different person can look at the session.
    let isShared: Bool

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
            if isShared {
                Icon(.users, size: 16, label: "Shared")
                    .foregroundStyle(.secondary)
            }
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
        InTheCenterOfTheList {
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
                CapsuleButton(title: "Add project", icon: .folderPlus, action: addProject)
                    .disabled(!canAdd)
                    .padding(.top, 8)
            }
            .frame(maxWidth: 300)
        }
    }
}

// A block in the place of the projects, for a list that has none to show.
struct InTheCenterOfTheList<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        HStack(spacing: 0) {
            // As high as the free area of the list. So the block is in the center of that area.
            // The list scrolls when the block does not fit.
            Color.clear
                .frame(width: 0)
                .containerRelativeFrame(.vertical) { height, _ in
                    max(height - SessionsScreen.paddingAtTheTop - SessionsScreen.paddingAtTheBottom, 0)
                }
            content
                .frame(maxWidth: .infinity)
                .padding(.bottom, 150)
        }
    }
}
