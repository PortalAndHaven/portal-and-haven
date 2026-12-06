import HavenClient
import HavenCore
import HavenLink
import SwiftUI

// The projects of Haven with their sessions, as in the approved designs. Phase 1 has no Overview,
// no search, no groups and no sorting.
struct Sidebar: View {
    @Environment(PortalModel.self) private var model

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                Button {
                    model.sheet = .newSession(project: nil)
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 22, height: 22)
                        .background(Palette.primaryButton, in: Circle())
                }
                .buttonStyle(.plain)
                .help("New session")
                .accessibilityLabel("New session")
                .disabled(!model.isConnected)
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 6)

            ScrollView {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Projects")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .padding(.leading, 8)
                        .padding(.top, 12)
                        .padding(.bottom, 4)

                    ForEach(model.snapshot.projects) { project in
                        ProjectRow(project: project, isCollapsed: model.collapsedProjects.contains(project.id)) {
                            model.collapsedProjects.formSymmetricDifference([project.id])
                        }
                        .contextMenu {
                            Button("New session…") { model.sheet = .newSession(project: project.id) }
                            Button("Rename…") { model.sheet = .renameProject(project) }
                            if !project.isHomeFolder {
                                Button("Remove…") { model.sheet = .removeProject(project) }
                            }
                        }

                        if !model.collapsedProjects.contains(project.id) {
                            ForEach(model.snapshot.listedSessions(of: project.id)) { session in
                                SessionRow(session: session, isSelected: model.selection == session.id)
                                    .onTapGesture { model.selection = session.id }
                                    .contextMenu { SessionMenuItems(session: session) }
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 10)
            }

            HStack {
                Menu {
                    Button("Add project…") { model.sheet = .addProject }
                        .disabled(!model.isConnected)
                } label: {
                    Image(systemName: "plus")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .tint(.secondary)
                .help("Add project")
                .accessibilityLabel("Add")
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
        .toolbar(removing: .sidebarToggle)
    }
}

private struct ProjectRow: View {
    let project: Project
    let isCollapsed: Bool
    let toggle: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: project.isHomeFolder ? "house" : "folder")
                .font(.system(size: 13))
                .foregroundStyle(Palette.accent)
                .frame(width: 15)
            Text(project.name)
                .font(.system(size: 13, weight: .semibold))
                .lineLimit(1)
            Spacer()
            Image(systemName: isCollapsed ? "chevron.right" : "chevron.down")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 6)
        .frame(height: 28)
        .contentShape(Rectangle())
        .onTapGesture(perform: toggle)
        .help(project.folder)
    }
}

private struct SessionRow: View {
    let session: SessionSummary
    let isSelected: Bool

    var body: some View {
        HStack(spacing: 8) {
            StateIcon(session: session)
            Text(session.displayName)
                .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                .foregroundStyle(isSelected ? AnyShapeStyle(Palette.accent) : session.isEnded ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
                .lineLimit(1)
            Spacer()
        }
        .padding(.leading, 26)
        .padding(.trailing, 6)
        .frame(height: 28)
        .background(isSelected ? Palette.selectedRow : .clear, in: RoundedRectangle(cornerRadius: 6))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}

// The items of the menu of a session, in the sidebar and in the toolbar.
struct SessionMenuItems: View {
    @Environment(PortalModel.self) private var model
    let session: SessionSummary

    var body: some View {
        Button("Rename…") { model.sheet = .renameSession(session) }
            .disabled(session.isEnded)
        if session.isEnded {
            Button("Close") { model.close(session) }
        } else {
            Button("End session…") { model.sheet = .endSession(session) }
        }
    }
}
