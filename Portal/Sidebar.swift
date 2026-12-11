import HavenClient
import HavenCore
import HavenLink
import SwiftUI

// The projects of Haven with their sessions, as in the approved designs. Phase 1 has no Overview,
// no search and no groups. The sort menu has no "Sort by name" yet. Haven gives the order of the
// projects, so that item needs a request to Haven first.
struct Sidebar: View {
    @Environment(PortalModel.self) private var model

    var body: some View {
        VStack(spacing: 8) {
            VStack(spacing: 8) {
                // The room of the window buttons as in the design: 14 points for the buttons and 2
                // points below them. `WindowButtonPlacer` puts the buttons here.
                Color.clear
                    .frame(height: 16)

                HStack {
                    Spacer()
                    Button {
                        model.sheet = .newSession(project: nil)
                    } label: {
                        Icon(.plus, size: 12)
                            .foregroundStyle(.white)
                            .frame(width: 22, height: 22)
                            .background(Palette.primaryButton, in: Circle())
                            .contentShape(Circle())
                    }
                    .buttonStyle(LabelOnlyButtonStyle(offOpacity: 0.35))
                    .help("New session")
                    .accessibilityLabel("New session")
                    .disabled(!model.isConnected)
                }
                .frame(height: 28)
            }
            .padding(.top, 14)
            .padding(.horizontal, 10)
            .background(WindowDragArea())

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
                            Divider()
                            Button("Rename…") { model.sheet = .renameProject(project) }
                            if !project.isHomeFolder {
                                Divider()
                                Button("Remove…", role: .destructive) { model.sheet = .removeProject(project) }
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
            .opacity(model.isConnected ? 1 : 0.45)

            HStack {
                Menu {
                    Button("Add project…") { model.sheet = .addProject }
                        .disabled(!model.isConnected)
                } label: {
                    BottomBarMenuLabel(icon: .plus, label: "Add project")
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
                .opacity(model.isConnected ? 1 : 0.45)
                .help("Add project")

                Spacer()

                Menu {
                    Button("Collapse all") { model.collapsedProjects = Set(model.snapshot.projects.map(\.id)) }
                    Button("Expand all") { model.collapsedProjects = [] }
                } label: {
                    BottomBarMenuLabel(icon: .arrowUpDown, label: "Collapse or expand all")
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Collapse or expand all")
            }
            .padding(.horizontal, 10)
        }
        .padding(.bottom, 8)
    }
}

// The icon has the name of the menu. macOS leaves a menu out of VoiceOver when nothing in its
// label has a name. A name on the menu itself does not change that.
private struct BottomBarMenuLabel: View {
    let icon: ImageResource
    let label: String

    var body: some View {
        HStack(spacing: 2) {
            Icon(icon, size: 15, label: label)
            Icon(.chevronDown, size: 10)
        }
        .foregroundStyle(Palette.secondaryLabel)
        .padding(.horizontal, 6)
        .frame(height: 28)
        .contentShape(RoundedRectangle(cornerRadius: 6))
    }
}

private struct ProjectRow: View {
    let project: Project
    let isCollapsed: Bool
    let toggle: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Icon(project.isHomeFolder ? .house : .folder, size: 15)
                .foregroundStyle(Palette.accent)
            Text(project.name)
                .font(.system(size: 13, weight: .semibold))
                .lineLimit(1)
            Spacer()
            Icon(isCollapsed ? .chevronRight : .chevronDown, size: 12)
                .foregroundStyle(.tertiary)
        }
        .padding(.leading, 6)
        .padding(.trailing, 8)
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
        .padding(.trailing, 8)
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
        // The text size is the size of the terminal in the window. So only the session that the
        // window shows has these items.
        if session.id == model.selection, !session.isEnded {
            Menu("Text size") {
                Button("Larger") { model.changeTextSize(.larger) }
                Button("Smaller") { model.changeTextSize(.smaller) }
                Button("Reset text size") { model.changeTextSize(.reset) }
                    .disabled(model.textSize.chosen == nil)
            }
        }
        if session.isEnded {
            Button("Close") { model.close(session) }
        } else {
            Divider()
            Button("End session…", role: .destructive) { model.sheet = .endSession(session) }
        }
    }
}
