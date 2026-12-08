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
                        .contentShape(Circle())
                }
                .buttonStyle(LabelOnlyButtonStyle(offOpacity: 0.35))
                .help("New session")
                .accessibilityLabel("New session")
                .disabled(!model.isConnected)
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 11)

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
                    BottomBarMenuLabel(symbol: "plus")
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
                .opacity(model.isConnected ? 1 : 0.45)
                .help("Add project")
                .accessibilityLabel("Add")

                Spacer()

                Menu {
                    Button("Collapse all") { model.collapsedProjects = Set(model.snapshot.projects.map(\.id)) }
                    Button("Expand all") { model.collapsedProjects = [] }
                } label: {
                    BottomBarMenuLabel(symbol: "arrow.up.arrow.down")
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Sort")
                .accessibilityLabel("Sort")
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
        }
        .toolbar(removing: .sidebarToggle)
    }
}

private struct BottomBarMenuLabel: View {
    let symbol: String

    var body: some View {
        HStack(spacing: 2) {
            IconBox(symbol, size: 15)
            IconBox("chevron.down", size: 10)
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
            Image(systemName: project.isHomeFolder ? "house" : "folder")
                .font(.system(size: 13))
                .foregroundStyle(Palette.accent)
                .frame(width: 15)
            Text(project.name)
                .font(.system(size: 13, weight: .semibold))
                .lineLimit(1)
            Spacer()
            IconBox(isCollapsed ? "chevron.right" : "chevron.down", size: 12, weight: .semibold)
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
        if session.isEnded {
            Button("Close") { model.close(session) }
        } else {
            Divider()
            Button("End session…", role: .destructive) { model.sheet = .endSession(session) }
        }
    }
}
