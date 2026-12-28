import HavenClient
import HavenCore
import HavenLink
import SwiftUI

// The row of a group in the list of a project, as in the drawing "Home · iPhone": the row of a
// session with the icon of a group and the count of its sessions.
struct GroupRow: View {
    let group: ProjectGroup
    let sessions: [SessionSummary]

    var body: some View {
        HStack(spacing: 12) {
            Icon(.layers, size: 20)
                .foregroundStyle(Palette.secondaryLabel)
            VStack(alignment: .leading, spacing: 2) {
                Text(group.name)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Text(GroupQuestion.summary(of: sessions))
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

// The menu of a long press on a group, as in the drawing "Group · iPhone · Menu".
struct GroupMenuItems: View {
    let newSession: () -> Void
    let rename: () -> Void
    let remove: () -> Void

    var body: some View {
        Button(action: newSession) {
            Label.inTheMenuOfARow("New session", icon: .plus)
        }
        Divider()
        Button(action: rename) {
            Label.inTheMenuOfARow("Rename", icon: .pencil)
        }
        Divider()
        Button(role: .destructive, action: remove) {
            Label.inTheMenuOfARow("Remove", icon: .circleMinus, color: Palette.red)
        }
    }
}

// The sessions of one group, as in the drawing "Group · iPhone". The screen goes back to the list
// when the group is gone, for example after a removal on a different device.
struct GroupScreen: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.sideSafeArea) private var sideSafeArea
    let portal: PortalModel
    let route: GroupRoute
    let open: (SessionID) -> Void
    let actions: GroupActions

    private var project: Project? {
        portal.snapshot.project(route.project)
    }

    private var group: ProjectGroup? {
        project?.group(route.group)
    }

    var body: some View {
        ScrollView {
            if let project, let group {
                let sessions = portal.sessions(of: group, in: project)

                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Icon(project.isHomeFolder ? .house : .folder, size: 14)
                                .foregroundStyle(Palette.accent)
                            Text(project.name)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 2)
                        Text(group.name)
                            .font(.system(size: 34, weight: .bold))
                            .accessibilityAddTraits(.isHeader)
                    }
                    .contextMenu {
                        if !portal.onlyLooks {
                            GroupMenuItems(
                                newSession: { actions.newSession(project.id, group.id) },
                                rename: { actions.rename(project, group) },
                                remove: { actions.remove(project, group) }
                            )
                        }
                    }

                    if !sessions.isEmpty {
                        ListCard {
                            ForEach(sessions) { session in
                                if session.id != sessions.first?.id {
                                    RowSeparator(inset: 46)
                                }
                                Button {
                                    open(session.id)
                                } label: {
                                    GroupSessionRow(session: session, isShared: portal.isShared(session.id))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    GroupHint(text: "When you start a session here, it goes into this group.")
                }
                .padding(.horizontal, SideLayout.contentPadding(for: sideSafeArea))
                .padding(.top, 4)
                .padding(.bottom, SessionsScreen.paddingAtTheBottom)
            }
        }
        .ignoresSafeArea(.container, edges: .horizontal)
        .background(Palette.listBackground)
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    actions.newSession(route.project, route.group)
                } label: {
                    Label("New session", icon: .plus, size: 22)
                }
                .buttonStyle(.glassProminent)
                .tint(Palette.primaryButton)
                .disabled(!portal.takesChanges || group == nil)
            }
        }
        .onChange(of: group == nil) { _, isGone in
            if isGone, portal.snapshot.isLoaded {
                dismiss()
            }
        }
    }
}

// The row of a session on the screen of its group: the same row as in the list of a project.
private struct GroupSessionRow: View {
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

// The sheet of the drawing "Project · iPhone · New group". With a session, it is the sheet of
// "New group…" of the menu "Move to": that session goes into the new group.
struct NewGroupSheet: View {
    @Environment(\.dismiss) private var dismiss
    let portal: PortalModel
    let sessions: [SessionSummary]
    @State private var project: UUID?
    @State private var name = ""
    @FocusState private var nameHasFocus: Bool

    init(portal: PortalModel, project: UUID?, taking session: SessionSummary? = nil) {
        self.portal = portal
        sessions = session.map { [$0] } ?? []
        _project = State(initialValue: project ?? portal.snapshot.projects.first?.id)
    }

    private var canAdd: Bool {
        project != nil && !name.trimmingCharacters(in: .whitespaces).isEmpty
    }

    private func add() {
        guard canAdd, let project else {
            return
        }
        portal.addGroup(to: project, name: name, taking: sessions)
        dismiss()
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    Steady(for: MenuChoice(options: portal.snapshot.projects.map(MenuOption.init), chosen: project)) { choice in
                        Menu {
                            Picker("Project", selection: $project) {
                                ForEach(choice.options) { project in
                                    Text(project.name).tag(UUID?.some(project.id))
                                }
                            }
                        } label: {
                            HStack(spacing: 10) {
                                Icon(.folder, size: 18)
                                    .foregroundStyle(Palette.secondaryLabel)
                                Text("Project")
                                    .font(.system(size: 17))
                                    .foregroundStyle(Palette.label)
                                Text(choice.chosenOption?.name ?? "")
                                    .font(.system(size: 17))
                                    .foregroundStyle(Palette.secondaryLabel)
                                    .lineLimit(1)
                                    .frame(maxWidth: .infinity, alignment: .trailing)
                                Icon(.chevronsUpDown, size: 14)
                                    .foregroundStyle(Palette.tertiaryLabel)
                            }
                            .padding(.horizontal, 16)
                            .frame(height: 50)
                            .background(Palette.listCard, in: RoundedRectangle(cornerRadius: 14))
                        }
                    }
                    .accessibilityLabel("Project")
                    ListCard(radius: 14) {
                        TextField("Name", text: $name)
                            .font(.system(size: 17))
                            .focused($nameHasFocus)
                            .submitLabel(.done)
                            .onSubmit(add)
                            .padding(.horizontal, 16)
                            .frame(height: 50)
                    }
                    GroupHint(text: GroupQuestion.newGroupHint(taking: sessions))
                }
                .padding(16)
            }
            .background(Palette.listBackground)
            .navigationTitle("New group")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add", action: add)
                        .disabled(!canAdd)
                        // The text colors of the design take the faded look from a button that is off.
                        .foregroundStyle(canAdd ? Palette.label : Palette.tertiaryLabel)
                }
            }
            .onAppear {
                nameHasFocus = true
            }
        }
        .tint(Palette.accent)
        .designTextColors()
        .sheetSize(onTheIPad: CGSize(width: 540, height: 290), heightOnTheIPhone: 380)
    }
}

// The sheet of the drawing "Group · iPhone · Rename".
struct RenameGroupSheet: View {
    @Environment(\.dismiss) private var dismiss
    let portal: PortalModel
    let project: Project
    let group: ProjectGroup
    @State private var name: String
    @FocusState private var nameHasFocus: Bool

    init(portal: PortalModel, project: Project, group: ProjectGroup) {
        self.portal = portal
        self.project = project
        self.group = group
        _name = State(initialValue: group.name)
    }

    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespaces).isEmpty
    }

    private func save() {
        guard canSave else {
            return
        }
        portal.rename(group, to: name)
        dismiss()
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    ListCard(radius: 14) {
                        TextField("Name", text: $name)
                            .font(.system(size: 17))
                            .focused($nameHasFocus)
                            .submitLabel(.done)
                            .onSubmit(save)
                            .padding(.horizontal, 16)
                            .frame(height: 50)
                    }
                    HStack(spacing: 10) {
                        Icon(.folder, size: 18)
                            .foregroundStyle(Palette.secondaryLabel)
                        Text("Project")
                            .font(.system(size: 17))
                        Text(project.name)
                            .font(.system(size: 14))
                            .foregroundStyle(Palette.secondaryLabel)
                            .lineLimit(1)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                    }
                    .padding(.horizontal, 16)
                    .frame(height: 50)
                    .background(Palette.listCard, in: RoundedRectangle(cornerRadius: 14))
                    .accessibilityElement(children: .combine)
                    GroupHint(text: "Portal shows this name on every device.")
                }
                .padding(16)
            }
            .background(Palette.listBackground)
            .navigationTitle("Rename group")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save)
                        .disabled(!canSave)
                        // The text colors of the design take the faded look from a button that is off.
                        .foregroundStyle(canSave ? Palette.label : Palette.tertiaryLabel)
                }
            }
            .onAppear {
                nameHasFocus = true
            }
        }
        .tint(Palette.accent)
        .designTextColors()
        .sheetSize(onTheIPad: CGSize(width: 540, height: 290), heightOnTheIPhone: 380)
    }
}
