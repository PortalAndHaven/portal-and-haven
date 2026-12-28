import HavenClient
import HavenCore
import HavenLink
import SwiftUI

// The sidebar of the drawings "Home · iPad": the projects of each Haven with their groups and
// sessions, and the bar with Overview, Havens and Settings below them. With one Haven the list has
// the label "Projects". With more Havens each Haven has a row, and its projects are below it. The sessions
// that a different person shares come last, below one row "Shared by ...". The search shows only the
// sessions that it finds, with their projects and groups.
struct PadSidebar: View {
    private static let sidePadding: CGFloat = 12

    @Environment(PhoneModel.self) private var model
    @Environment(PadDrag.self) private var drag
    @Environment(\.widthOfTheWindowButtons) private var widthOfTheWindowButtons
    let navigation: PhoneNavigation
    let questions: ListQuestions
    @Binding var searchText: String
    // Nil while the sidebar must stay.
    let hide: (() -> Void)?

    private var search: SessionSearch {
        SessionSearch(searchText)
    }

    var body: some View {
        VStack(spacing: 8) {
            titleRow
            PadSearchField(text: $searchText)
            list
            PadBottomBar(navigation: navigation)
        }
        .padding(.top, 16)
        .padding(.horizontal, Self.sidePadding)
        .padding(.bottom, 10)
        .background(Palette.sidebarBackground)
        .clipShape(.rect(cornerRadius: PadSize.sidebarRadius))
        // The line is on the edge of the panel as in the design: half of it is outside.
        .overlay {
            RoundedRectangle(cornerRadius: PadSize.sidebarRadius).stroke(Palette.separator)
        }
        // The list scrolls up and down, so a swipe to the left is free.
        .simultaneousGesture(
            DragGesture(minimumDistance: 40).onEnded { drag in
                if drag.translation.width < -80, abs(drag.translation.height) < 40 {
                    hide?()
                }
            }
        )
    }

    private var titleRow: some View {
        HStack(spacing: 8) {
            Text("Sessions")
                .font(.system(size: 26, weight: .bold))
                .accessibilityAddTraits(.isHeader)
            Spacer()
            ListMenu(questions: questions, hideSidebar: hide) {
                Icon(.ellipsis, size: 16.5)
                    .foregroundStyle(Palette.label)
                    .frame(width: 30, height: 30)
                    .background(Palette.neutralFill, in: Circle())
                    .contentShape(Circle().inset(by: -7))
            }
            .tint(.primary)
            .accessibilityLabel("More")
            Button {
                questions.newSession = model.havenForANewSession.map { NewSessionRequest(haven: $0) }
            } label: {
                Icon(.plus, size: 16.5)
                    .foregroundStyle(.white)
                    .frame(width: 30, height: 30)
                    .background(Palette.primaryButton, in: Circle())
                    .contentShape(Circle().inset(by: -7))
            }
            .buttonStyle(.plain)
            .disabled(model.havenForANewSession == nil)
            .opacity(model.havenForANewSession == nil ? 0.4 : 1)
            .accessibilityLabel("New session")
        }
        .padding(.leading, max(4, widthOfTheWindowButtons - PadSize.edge - Self.sidePadding))
        .padding(.trailing, 4)
        .frame(height: 31)
    }

    private var list: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 1) {
                if !search.isEmpty, shownHavens.isEmpty {
                    PadListHeader(text: "No sessions match \"\(search.text)\"")
                } else if model.listed.hasMoreHavens {
                    ForEach(shownHavens) { haven in
                        if let portal = model.portals[haven.id], portal.onlyLooks {
                            projects(of: haven, portal: portal, indent: 0, gapAbove: haven.id == shownHavens.first?.id ? 0 : 7)
                        } else if let portal = model.portals[haven.id] {
                            PadHavenRow(haven: haven, portal: portal, navigation: navigation, questions: questions)
                                // During a search, the user does not see each Haven, so an order of
                                // them makes no sense.
                                .padDrag(of: .haven, in: haven.id, isOn: search.isEmpty) {
                                    PadDragImage(name: haven.name, weight: .bold) {
                                        Icon(haven.icon, size: 18)
                                            .foregroundStyle(Palette.secondaryLabel)
                                    }
                                }
                                .opacity(drag.isDragged(in: haven.id) ? 0.5 : 1)
                                .padDrop(on: PadDrag.Place(haven: haven.id), gap: haven.id == shownHavens.first?.id ? 0 : 7)
                            if !search.isEmpty || !model.collapsedHavens.contains(haven.id) {
                                projects(of: haven, portal: portal, indent: 16)
                            }
                        }
                    }
                } else if let haven = model.listed.all.first, let portal = model.portals[haven.id] {
                    PadListHeader(text: "Projects")
                    projects(of: haven, portal: portal, indent: 0)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollIndicators(.hidden)
        // With a keyboard on the screen, iOS also draws the rows below the edge of the list.
        .clipped()
        .refreshable {
            await model.retryNow()
        }
    }

    // With a search, only the Havens that have a session that it finds.
    private var shownHavens: [PairedHaven] {
        guard !search.isEmpty else {
            return model.listed.all
        }
        return model.listed.all.filter { !(model.portals[$0.id]?.snapshot.sessions(matching: search).isEmpty ?? true) }
    }

    private func projects(of haven: PairedHaven, portal: PortalModel, indent: CGFloat, gapAbove: CGFloat = 0) -> some View {
        PadProjectList(haven: haven.id, portal: portal, indent: indent, gapAbove: gapAbove, search: search, navigation: navigation, questions: questions)
            .opacity(portal.isConnected ? 1 : PadOverview.opacityWithoutConnection)
    }
}

enum PadRowSize {
    static let height: CGFloat = 36
    static let radius: CGFloat = 10
}

// The projects of one Haven with their groups and sessions.
private struct PadProjectList: View {
    @Environment(PadDrag.self) private var drag
    let haven: UUID
    let portal: PortalModel
    // The rows below the row of a Haven move to the right, as in the designs.
    let indent: CGFloat
    // Above the first row, for a list without the row of its Haven.
    let gapAbove: CGFloat
    let search: SessionSearch
    let navigation: PhoneNavigation
    let questions: ListQuestions

    // A search shows only the projects with a session that it finds, and it shows each of these
    // sessions, also in a collapsed project.
    private var projects: [Project] {
        #if DEBUG
        if DebugLaunch.showsNoProjects {
            return []
        }
        #endif
        guard !search.isEmpty else {
            return portal.snapshot.projects
        }
        return portal.snapshot.projects.filter { !portal.snapshot.listedSessions(of: $0.id, matching: search).isEmpty }
    }

    // The drawing "Home · iPad" moves the sessions of a group 22 points to the right, and the
    // drawing with two Havens 16 points.
    private var groupIndent: CGFloat {
        indent == 0 ? 22 : 16
    }

    // The dot of a drop line starts 1 point before the icon of the row below it, as in the drawings
    // "Session · iPad · Drag to position" and "Group · iPad · Drag to position".
    private var lines: PadLineStart {
        PadLineStart(ofAProject: 7 + indent, topLevel: 31 + indent, inAGroup: 31 + indent + groupIndent)
    }

    private func isCollapsed(_ id: UUID) -> Bool {
        search.isEmpty && portal.collapsedProjects.contains(id)
    }

    private func toggle(_ id: UUID) {
        portal.collapsedProjects.formSymmetricDifference([id])
    }

    var body: some View {
        if projects.isEmpty {
            if portal.snapshot.isLoaded {
                Text("No projects")
                    .font(.system(size: 15))
                    .foregroundStyle(.tertiary)
                    .padding(.leading, 8 + indent)
                    .frame(height: PadRowSize.height)
            } else if portal.isConnecting {
                HStack(spacing: 8) {
                    Spinner(size: 16)
                    Text("Connecting…")
                        .font(.system(size: 15))
                        .foregroundStyle(.secondary)
                }
                .padding(.leading, 8 + indent)
                .frame(height: PadRowSize.height)
            }
        }
        ForEach(projects) { project in
            // The groups and the sessions with no group share one order, with the sessions of a
            // group below their group.
            let rows = portal.snapshot.rows(of: project.id, collapsed: portal.collapsedProjects, matching: search)

            PadFolderRow(
                icon: project.icon,
                iconColor: Palette.accent,
                name: project.name,
                nameColor: Palette.label,
                leading: 8 + indent,
                isCollapsed: isCollapsed(project.id),
                toggle: { toggle(project.id) }
            )
            .contextMenu {
                if portal.takesChanges {
                    ProjectMenuItems(
                        project: project,
                        knowsGroups: portal.knowsGroups,
                        newSession: { questions.newSession = NewSessionRequest(haven: haven, project: project.id) },
                        newGroup: { questions.newGroup = NewGroupRequest(haven: haven, project: project.id) },
                        rename: { questions.projectToRename = ProjectRoute(haven: haven, project: project) },
                        remove: { questions.projectToRemove = ProjectRoute(haven: haven, project: project) }
                    )
                } else if portal.onlyLooks {
                    ShowDetailsItem { navigation.showDetails(of: haven) }
                }
            }
            .padDrag(of: .project(project.id), in: haven, isOn: portal.canOrderProjects && search.isEmpty) {
                PadDragImage(name: project.name, weight: .semibold) {
                    Icon(project.icon, size: 18)
                        .foregroundStyle(Palette.accent)
                }
            }
            .opacity(drag.isDragged(project: project.id, in: haven) ? 0.5 : 1)
            .padDrop(on: PadDrag.Place(haven: haven, row: .project(project.id), project: project.id, rows: rows), lines: lines)
            .padding(.top, project.id == projects.first?.id ? gapAbove : 0)

            ForEach(rows) { row in
                switch row {
                case .group(let group):
                    PadFolderRow(
                        icon: .layers,
                        iconColor: Palette.secondaryLabel,
                        name: group.name,
                        nameColor: Palette.secondaryLabel,
                        leading: 32 + indent,
                        isCollapsed: isCollapsed(group.id),
                        toggle: { toggle(group.id) }
                    )
                    .contextMenu {
                        if portal.takesChanges {
                            GroupMenuItems(
                                newSession: { questions.newSession = NewSessionRequest(haven: haven, project: project.id, group: group.id) },
                                rename: { questions.groupToRename = GroupQuestionRoute(portal: portal, project: project, group: group) },
                                remove: { questions.askToRemove(group, of: project, in: portal) }
                            )
                        }
                    }
                    // A Haven of before the one order cannot move a group.
                    .padDrag(of: .group(group.id), in: haven, isOn: portal.takesChanges && portal.keepsOneOrder) {
                        PadDragImage(name: group.name, weight: .semibold, color: Palette.secondaryLabel) {
                            Icon(.layers, size: 18)
                                .foregroundStyle(Palette.secondaryLabel)
                        }
                    }
                    .opacity(drag.isDragged(row, of: project.id, in: haven) ? 0.5 : 1)
                    .padDrop(on: PadDrag.Place(haven: haven, row: .group(group.id), project: project.id, rows: rows), lines: lines)
                case .session(let session, let group):
                    let route = SessionRoute(haven: haven, session: session.id)

                    PadSessionRowInTheList(
                        session: session,
                        leading: 32 + indent + (group == nil ? 0 : groupIndent),
                        isShown: navigation.shownSession == route,
                        isShared: portal.isShared(session.id)
                    ) {
                        navigation.show(route)
                    }
                    .padDrag(of: .session(session.id), in: haven, isOn: portal.takesChanges && portal.knowsGroups) {
                        PadDragImage(name: session.displayName) {
                            StateIcon(session: session, isStill: true)
                        }
                    }
                    .opacity(drag.isDragged(row, of: project.id, in: haven) ? 0.5 : 1)
                    .padDrop(on: PadDrag.Place(haven: haven, row: .session(session.id), project: project.id, rows: rows), lines: lines)
                }
            }
        }
    }
}

// "Projects" above the list, or the text of a search that found nothing.
private struct PadListHeader: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(Palette.secondaryLabel)
            .lineLimit(2)
            .padding(.top, 12)
            .padding(.horizontal, 8)
            .padding(.bottom, 4)
    }
}

// The row of one Haven in a sidebar with more Havens.
private struct PadHavenRow: View {
    @Environment(PhoneModel.self) private var model
    let haven: PairedHaven
    let portal: PortalModel
    let navigation: PhoneNavigation
    let questions: ListQuestions

    var body: some View {
        let isCollapsed = model.collapsedHavens.contains(haven.id)

        Button {
            model.collapsedHavens.formSymmetricDifference([haven.id])
        } label: {
            HStack(spacing: 8) {
                Icon(haven.icon, size: 18)
                    .foregroundStyle(Palette.secondaryLabel)
                Text(portal.isOffline ? "\(haven.name) · offline" : haven.name)
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(portal.isOffline ? Palette.warningText : Palette.label)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if portal.isOffline {
                    Icon(.wifiOff, size: 16)
                        .foregroundStyle(Palette.warning)
                } else if portal.isConnected {
                    Circle()
                        .fill(Palette.green)
                        .frame(width: 7, height: 7)
                } else {
                    Spinner(size: 14)
                }
                Icon(isCollapsed ? .chevronRight : .chevronDown, size: 13)
                    .foregroundStyle(Palette.tertiaryLabel)
            }
            .padding(.horizontal, 8)
            .frame(height: PadRowSize.height)
            .contentShape(RoundedRectangle(cornerRadius: PadRowSize.radius))
        }
        .buttonStyle(.plain)
        .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: PadRowSize.radius))
        .contextMenu {
            HavenMenuItems(
                portal: portal,
                newSession: { questions.newSession = NewSessionRequest(haven: haven.id) },
                addProject: { questions.addProject = AddProjectRequest(haven: haven.id) },
                showDetails: { navigation.showDetails(of: haven.id) }
            )
        }
        .accessibilityHint(isCollapsed ? "Shows the projects" : "Hides the projects")
    }
}

// The row of a project or of a group. A tap collapses or expands it, as on the iPhone.
private struct PadFolderRow: View {
    let icon: ImageResource
    let iconColor: Color
    let name: String
    let nameColor: Color
    let leading: CGFloat
    let isCollapsed: Bool
    let toggle: () -> Void

    var body: some View {
        Button(action: toggle) {
            HStack(spacing: 8) {
                Icon(icon, size: 18)
                    .foregroundStyle(iconColor)
                Text(name)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(nameColor)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Icon(isCollapsed ? .chevronRight : .chevronDown, size: 13)
                    .foregroundStyle(Palette.tertiaryLabel)
            }
            .padding(.leading, leading)
            .padding(.trailing, 8)
            .frame(height: PadRowSize.height)
            .contentShape(RoundedRectangle(cornerRadius: PadRowSize.radius))
        }
        .buttonStyle(.plain)
        .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: PadRowSize.radius))
        .accessibilityHint(isCollapsed ? "Shows the sessions" : "Hides the sessions")
    }
}

private struct PadSessionRowInTheList: View {
    let session: SessionSummary
    let leading: CGFloat
    let isShown: Bool
    // A different person can look at the session.
    let isShared: Bool
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: 8) {
                StateIcon(session: session)
                Text(session.displayName)
                    .font(.system(size: 15, weight: isShown ? .semibold : .regular))
                    .foregroundStyle(isShown ? Palette.accent : session.isEnded ? Palette.secondaryLabel : Palette.label)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if isShared {
                    Icon(.users, size: 15, label: "Shared")
                        .foregroundStyle(Palette.secondaryLabel)
                }
            }
            .padding(.leading, leading)
            .padding(.trailing, 8)
            .frame(height: PadRowSize.height)
            .background(isShown ? Palette.selectedRow : .clear, in: RoundedRectangle(cornerRadius: PadRowSize.radius))
            .contentShape(RoundedRectangle(cornerRadius: PadRowSize.radius))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isShown ? .isSelected : [])
    }
}

private struct PadSearchField: View {
    @Binding var text: String

    var body: some View {
        HStack(spacing: 6) {
            Icon(.search, size: 14)
                .foregroundStyle(Palette.secondaryLabel)
            TextField("Search sessions", text: $text, prompt: Text("Search sessions").foregroundStyle(Palette.secondaryLabel))
                .font(.system(size: 15))
                .submitLabel(.search)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Icon(.x, size: 14)
                        .foregroundStyle(Palette.secondaryLabel)
                        .padding(11)
                        .contentShape(Rectangle())
                        .padding(-11)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear the search")
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 36)
        .background(Palette.neutralFill, in: Capsule())
    }
}

// Overview, Havens and Settings below the list. The number of Overview is the number of sessions
// that need the user (decision of 2026-12-03).
private struct PadBottomBar: View {
    @Environment(PhoneModel.self) private var model
    let navigation: PhoneNavigation

    private var sessionsThatNeedTheUser: Int {
        model.portals.values.reduce(0) { $0 + $1.snapshot.sessionsThatNeedTheUser.count }
    }

    var body: some View {
        HStack(spacing: 4) {
            item("Overview", icon: .layoutGrid, isChosen: navigation.tab == .sessions && navigation.shownSession == nil, count: sessionsThatNeedTheUser) {
                navigation.showTheList()
            }
            item("Havens", icon: .monitor, isChosen: navigation.tab == .havens) {
                navigation.tab = .havens
            }
            item("Settings", icon: .settings, isChosen: navigation.tab == .settings) {
                navigation.tab = .settings
            }
        }
        .padding(.top, 8)
        .overlay(alignment: .top) {
            RowSeparator(inset: 0)
        }
    }

    private func item(_ title: String, icon: ImageResource, isChosen: Bool, count: Int = 0, open: @escaping () -> Void) -> some View {
        Button(action: open) {
            VStack(spacing: 3) {
                Icon(icon, size: 18)
                    .overlay(alignment: .topTrailing) {
                        if count > 0 {
                            Text("\(count)")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 4)
                                .frame(minWidth: 14, minHeight: 14)
                                .background(Palette.warning, in: Capsule())
                                .fixedSize()
                                .offset(x: 10, y: -6)
                        }
                    }
                Text(title)
                    .font(.system(size: 11, weight: isChosen ? .semibold : .medium))
                    .lineLimit(1)
            }
            .foregroundStyle(isChosen ? Palette.accent : Palette.secondaryLabel)
            .frame(maxWidth: .infinity)
            .frame(height: 44)
            .background(isChosen ? Palette.selectedRow : .clear, in: RoundedRectangle(cornerRadius: 10))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(count > 0 ? "\(title), \(count == 1 ? "1 session needs you" : "\(count) sessions need you")" : title)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}
