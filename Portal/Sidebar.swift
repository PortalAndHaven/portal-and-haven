import HavenClient
import HavenCore
import HavenLink
import SwiftUI

// The projects of each Haven with their groups and sessions, as in the approved designs. With one
// Haven the list has the label "Projects". With more Havens each Haven has a row, and its projects
// are below it. The sessions that a different person shares come last, below one row "Shared by ...".
// The search shows only the sessions that it finds, with their projects and groups.
struct Sidebar: View {
    @Environment(MacModel.self) private var mac

    var body: some View {
        @Bindable var mac = mac

        VStack(spacing: 8) {
            VStack(spacing: 8) {
                // The room of the window buttons as in the design: 14 points for the buttons and 2
                // points below them. `WindowButtonPlacer` puts the buttons here.
                Color.clear
                    .frame(height: 16)

                HStack(spacing: 8) {
                    SearchField(text: $mac.searchText)
                    Button {
                        mac.newSession(asks: NSEvent.modifierFlags.contains(.option))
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
                    .disabled(!mac.anyHavenTakesChanges)
                }
                .frame(height: 28)
            }
            .padding(.top, 14)
            .padding(.horizontal, 10)
            .background(WindowDragArea())

            ScrollView {
                VStack(alignment: .leading, spacing: 1) {
                    OverviewRow(isSelected: mac.screen == .overview, count: mac.sessionsThatNeedTheUser) {
                        mac.screen = .overview
                    }
                    HavensRow(isSelected: mac.screen == .havens) {
                        mac.screen = .havens
                    }

                    if !foundASession {
                        ListHeader(text: "No sessions match \"\(mac.search.text)\"")
                    } else if mac.hasMoreHavens {
                        ForEach(shownHavens, id: \.self) { slot in
                            if let portal = mac.portal(slot), portal.onlyLooks {
                                projects(of: portal, in: slot, indent: 0, gapAbove: 9)
                            } else if let portal = mac.portal(slot) {
                                HavenRow(slot: slot)
                                    .environment(portal)
                                    // During a search, the user does not see each Haven, so an order
                                    // of them makes no sense.
                                    .sidebarDrag(of: .haven, in: slot, isOn: mac.search.isEmpty) {
                                        HavenDragImage(icon: mac.icon(of: slot), name: mac.name(of: slot))
                                    }
                                    .dimmedWhileDragged(in: slot)
                                    .havenDrop(on: slot, gap: 9)
                                if !mac.search.isEmpty || !mac.collapsedHavens.contains(slot) {
                                    projects(of: portal, in: slot, indent: 14)
                                }
                            }
                        }
                    } else if let slot = mac.listed.all.first, let portal = mac.portal(slot) {
                        ListHeader(text: "Projects")

                        projects(of: portal, in: slot, indent: 0)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 10)
            }

            HStack {
                Menu {
                    Button("Add project…") { mac.portal(mac.slotForANewSession)?.sheet = .addProject }
                        .disabled(!mac.anyHavenTakesChanges)
                    if mac.portal(mac.slotForANewSession)?.knowsGroups == true {
                        Button("New group…") { mac.portal(mac.slotForANewSession)?.sheet = .newGroup(project: nil) }
                            .disabled(!mac.anyHavenTakesChanges)
                    }
                } label: {
                    BottomBarMenuLabel(icon: .plus, label: "Add project")
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
                .opacity(mac.anyHavenTakesChanges ? 1 : 0.45)
                .help("Add project")

                Spacer()

                Menu {
                    Button("Sort by name") { portalsToSort.forEach { $0.sortTheProjectsByName() } }
                        .disabled(portalsToSort.isEmpty)
                    Divider()
                    Button("Collapse all") { collapseAll(true) }
                    Button("Expand all") { collapseAll(false) }
                } label: {
                    BottomBarMenuLabel(icon: .arrowUpDown, label: "Sort, collapse or expand")
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Sort, collapse or expand")
            }
            .padding(.horizontal, 10)
        }
        .padding(.bottom, 8)
        .background(SelectionKeyboard(mac: mac, clicks: mac.selectionClicks, hasSelection: !mac.selectedRows.isEmpty))
        // The user hides the sidebar, closes the window or locks Portal. A selection that the user
        // does not see must not wait for a later click.
        .onDisappear {
            mac.clearTheSelection()
        }
        #if DEBUG
        .overlay(alignment: .topLeading) {
            DragImageOfACheck()
        }
        #endif
    }

    private func projects(of portal: PortalModel, in slot: HavenSlot, indent: CGFloat, gapAbove: CGFloat = 0) -> some View {
        ProjectList(slot: slot, indent: indent, gapAbove: gapAbove)
            .environment(portal)
            .opacity(portal.isConnected ? 1 : 0.45)
    }

    // With a search, only the Havens that have a session that it finds.
    private var shownHavens: [HavenSlot] {
        guard !mac.search.isEmpty else {
            return mac.listed.all
        }
        return mac.listed.all.filter { !(mac.portal($0)?.snapshot.sessions(matching: mac.search).isEmpty ?? true) }
    }

    private var foundASession: Bool {
        mac.search.isEmpty || !shownHavens.isEmpty
    }

    private var portalsToSort: [PortalModel] {
        mac.slots.compactMap(mac.portal).filter(\.canOrderProjects)
    }

    // The projects of each Haven. With more Havens, the rows of the Havens too.
    private func collapseAll(_ collapsed: Bool) {
        for slot in mac.listed.all {
            guard let portal = mac.portal(slot) else {
                continue
            }
            let groups = portal.snapshot.projects.flatMap { $0.groups ?? [] }.map(\.id)
            portal.collapsedProjects = collapsed ? Set(portal.snapshot.projects.map(\.id) + groups) : []
        }
        if mac.hasMoreHavens {
            mac.collapsedHavens = collapsed ? Set(mac.ownSlots) : []
        }
    }
}

// The projects of one Haven with their sessions.
private struct ProjectList: View {
    @Environment(MacModel.self) private var mac
    @Environment(PortalModel.self) private var model
    let slot: HavenSlot
    // The rows below the row of a Haven move to the right, as in the designs.
    let indent: CGFloat
    // Above the first row, for a list without the row of its Haven.
    let gapAbove: CGFloat

    // A search shows only the projects with a session that it finds, and it shows each of these
    // sessions, also in a collapsed project.
    private var projects: [Project] {
        guard !mac.search.isEmpty else {
            return model.snapshot.projects
        }
        return model.snapshot.projects.filter { !model.snapshot.listedSessions(of: $0.id, matching: mac.search).isEmpty }
    }

    private func isCollapsed(_ id: UUID) -> Bool {
        mac.search.isEmpty && model.collapsedProjects.contains(id)
    }

    // The drawing "Home · Mac" moves the sessions of a group 18 points to the right, and the
    // drawings with more Havens 14 points.
    private var groupIndent: CGFloat {
        indent == 0 ? 18 : 14
    }

    // The dot of a drop line starts 1 point before the icon of the row below it, as in the
    // drawings "Drag to position" of a session, a group and a project.
    private var lines: DropLineStart {
        DropLineStart(ofAProject: 5 + indent, topLevel: 25 + indent, inAGroup: 25 + indent + groupIndent)
    }

    var body: some View {
        let selected = mac.selectedRows
        let selectedHere = selected.filter { $0.haven == slot }.compactMap { model.snapshot.session($0.session) }

        ForEach(projects) { project in
            // The groups and the sessions with no group share one order, with the sessions of a
            // group below their group.
            let rows = model.snapshot.rows(of: project.id, collapsed: model.collapsedProjects, matching: mac.search)

            ProjectRow(project: project, isCollapsed: isCollapsed(project.id), indent: indent, isRenamed: mac.isRenamedInTheRow(.project(project.id), in: slot)) {
                model.collapsedProjects.formSymmetricDifference([project.id])
            } rename: {
                mac.renameInTheRow(.project(project.id), in: slot)
            }
            // A Haven of a different person takes no change. The row above its sessions is also the row of
            // that Haven.
            .menuTargetRing()
            .contextMenu {
                if model.onlyLooks {
                    ShowDetailsItem(slot: slot)
                } else {
                    ProjectMenuItems(slot: slot, project: project)
                }
            }
            .sidebarDrag(of: .project(project.id), in: slot, isOn: model.canOrderProjects && mac.search.isEmpty) {
                ProjectDragImage(project: project)
            }
            .dimmedWhileDragged(project: project.id, in: slot)
            .sidebarDrop(on: .project(project.id), of: project.id, rows: rows, in: slot, lines: lines)
            .padding(.top, project.id == projects.first?.id ? gapAbove : 0)

            ForEach(rows) { row in
                switch row {
                case .group(let group):
                    GroupRow(group: group, isCollapsed: isCollapsed(group.id), indent: indent, isRenamed: mac.isRenamedInTheRow(.group(group.id), in: slot)) {
                        model.collapsedProjects.formSymmetricDifference([group.id])
                    } rename: {
                        mac.renameInTheRow(.group(group.id), in: slot)
                    }
                    .menuTargetRing(isOn: !model.onlyLooks)
                    .contextMenu {
                        if !model.onlyLooks {
                            NewSessionItem(slot: slot, project: project.id, group: group.id)
                            // The actions use the project with its groups.
                            Steady(for: project) { project in
                                Divider()
                                Button("Rename…") { model.sheet = .renameGroup(project, project.group(group.id) ?? group) }
                                Divider()
                                Button("Remove…", role: .destructive) { model.askToRemove(group, of: project) }
                            }
                        }
                    }
                    // A Haven of before the one order cannot move a group.
                    .sidebarDrag(of: .group(group.id), in: slot, isOn: model.keepsOneOrder && !model.onlyLooks) {
                        GroupDragImage(group: group)
                    }
                    .dimmedWhileDragged(row, of: project.id, in: slot)
                    .sidebarDrop(on: .group(group.id), of: project.id, rows: rows, in: slot, lines: lines)
                case .session(let session, let group):
                    let isShown = mac.isShown(session.id, in: slot)
                    let isInTheSelection = selectedHere.contains { $0.id == session.id }
                    // The other selected sessions go with this one in a drag, and its menu is for
                    // each of them.
                    let together = isInTheSelection ? selectedHere : [session]

                    SessionRow(
                        session: session,
                        isShown: isShown,
                        isSelected: selected.isEmpty ? isShown : isInTheSelection,
                        indent: group == nil ? indent : indent + groupIndent,
                        isShared: model.isShared(session.id),
                        isRenamed: mac.isRenamedInTheRow(.session(session.id), in: slot)
                    )
                    .onTapGesture { mac.clicked(session.id, in: slot) }
                    // The first click of a double click chooses the session at once. A tap gesture
                    // with a count of 2 in place of this one would make each single click wait.
                    .simultaneousGesture(TapGesture(count: 2).onEnded { mac.doubleClicked(session.id, in: slot) })
                    // VoiceOver chooses a row with this action. A tap gesture gives it none.
                    .accessibilityAction { mac.select(session.id, in: slot) }
                    .accessibilityAction(named: isInTheSelection ? "Remove from selection" : "Add to selection") { mac.addOrRemove(session.id, in: slot) }
                    // The fill already shows the rows that a menu of more sessions is for.
                    .menuTargetRing(isOn: together.count == 1 && (!model.onlyLooks || isShown))
                    .contextMenu {
                        if together.count > 1 {
                            if !model.onlyLooks {
                                SelectedSessionsMenuItems(session: session, sessions: together)
                            }
                        } else {
                            SessionMenuItems(session: session)
                        }
                    }
                    .sidebarDrag(of: .session(session.id), in: slot, isOn: !model.onlyLooks) {
                        SessionDragImage(session: session, count: together.count)
                    }
                    .dimmedWhileDragged(row, of: project.id, in: slot)
                    .sidebarDrop(on: .session(session.id), of: project.id, rows: rows, in: slot, lines: lines)
                }
            }
        }
    }
}

// The row of a group in the drawing "Home · Mac". Its field is in the drawing "Group · Mac ·
// Rename in the sidebar".
private struct GroupRow: View {
    let group: ProjectGroup
    let isCollapsed: Bool
    let indent: CGFloat
    let isRenamed: Bool
    let toggle: () -> Void
    let rename: () -> Void

    var body: some View {
        RowWithAnArrow(
            icon: .layers,
            iconColor: Palette.secondaryLabel,
            name: group.name,
            nameStyle: AnyShapeStyle(Palette.secondaryLabel),
            leading: 26 + indent,
            isCollapsed: isCollapsed,
            isRenamed: isRenamed,
            toggle: toggle,
            rename: rename
        )
    }
}

// The row of a project or of a group. A double click makes its name a field in the row. Only the
// arrow collapses or expands the row.
private struct RowWithAnArrow: View {
    let icon: ImageResource
    let iconColor: Color
    let name: String
    let nameStyle: AnyShapeStyle
    let leading: CGFloat
    let isCollapsed: Bool
    let isRenamed: Bool
    let toggle: () -> Void
    let rename: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            HStack(spacing: isRenamed ? RowNameBox.gap : 8) {
                Icon(icon, size: 15)
                    .foregroundStyle(iconColor)
                if isRenamed {
                    BoxedRowNameField(name: name, weight: .semibold)
                } else {
                    Text(name)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(nameStyle)
                        .lineLimit(1)
                    Spacer()
                }
            }
            .padding(.leading, leading)
            .frame(height: 28)
            .contentShape(Rectangle())
            .onTapGesture(count: 2, perform: rename)
            // VoiceOver must reach the field, so this part is one element only without it.
            .accessibilityElement(children: isRenamed ? .contain : .combine)

            RowArrow(isCollapsed: isCollapsed, rowName: name, isNextToTheField: isRenamed, toggle: toggle)
        }
    }
}

// The arrow at the right of a group row, a project row and the row of a Haven. Only a click on it
// collapses or expands the row. So a double click on a group row or a project row is free for the
// name. Its click area has the height of the row and is wider than the arrow.
private struct RowArrow: View {
    let isCollapsed: Bool
    let rowName: String
    let isNextToTheField: Bool
    let toggle: () -> Void

    var body: some View {
        Icon(isCollapsed ? .chevronRight : .chevronDown, size: 12)
            .foregroundStyle(.tertiary)
            .padding(.leading, isNextToTheField ? RowNameBox.gap : 8)
            .padding(.trailing, 8)
            .frame(height: 28)
            .contentShape(Rectangle())
            .onTapGesture(perform: toggle)
            .accessibilityElement()
            .accessibilityLabel(isCollapsed ? "Expand \(rowName)" : "Collapse \(rowName)")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { toggle() }
    }
}

// The field for the name of a row in its box, as in the three drawings "Rename in the sidebar".
// The border is outside the box.
private struct BoxedRowNameField: View {
    @Environment(MacModel.self) private var mac
    let name: String
    var weight: NSFont.Weight = .regular

    var body: some View {
        RowNameField(name: name, weight: weight) { typed in
            mac.saveTheNameOfTheRow(typed)
        } cancel: {
            mac.stopTheRenameInTheRow()
        }
        .padding(.horizontal, RowNameBox.textInset)
        .frame(maxWidth: .infinity)
        .frame(height: RowNameBox.height)
        .background(Palette.controlBackground, in: .rect(cornerRadius: 5))
        .overlay {
            RoundedRectangle(cornerRadius: 7)
                .strokeBorder(Palette.accent, lineWidth: 2)
                .padding(-2)
                .allowsHitTesting(false)
        }
    }
}

// The field of the drawing "Home · Mac · Search". It has no border, as in the designs.
private struct SearchField: View {
    @Binding var text: String

    var body: some View {
        HStack(spacing: 6) {
            Icon(.search, size: 13)
                .foregroundStyle(Palette.secondaryLabel)
            TextField("Search sessions", text: $text, prompt: Text("Search sessions").foregroundStyle(Palette.secondaryLabel))
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .accessibilityLabel("Search sessions")
                // Escape empties the field, as in the search fields of macOS.
                .onExitCommand { text = "" }
        }
        .padding(.horizontal, 10)
        .frame(height: 28)
        .frame(maxWidth: .infinity)
        .background(Palette.neutralFill, in: Capsule())
    }
}

// "Projects" above the list, or the text of a search that found nothing.
private struct ListHeader: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .padding(.leading, 8)
            .padding(.top, 12)
            .padding(.bottom, 4)
    }
}

// The row that opens the screen Overview. Its count is the number of sessions that need the user.
private struct OverviewRow: View {
    let isSelected: Bool
    let count: Int
    let open: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Icon(.layoutGrid, size: 15)
                .foregroundStyle(Palette.accent)
            Text("Overview")
                .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                .foregroundStyle(isSelected ? AnyShapeStyle(Palette.accent) : AnyShapeStyle(.primary))
                .lineLimit(1)
            Spacer()
            if count > 0 {
                Text("\(count)")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Palette.warningText)
            }
        }
        .padding(.leading, 6)
        .padding(.trailing, 8)
        .frame(height: 28)
        .background(isSelected ? Palette.selectedRow : .clear, in: RoundedRectangle(cornerRadius: 6))
        .contentShape(Rectangle())
        .onTapGesture(perform: open)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { open() }
    }
}

// The row that opens the screen "Havens".
private struct HavensRow: View {
    let isSelected: Bool
    let open: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Icon(.monitor, size: 15)
                .foregroundStyle(Palette.accent)
            Text("Havens")
                .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                .foregroundStyle(isSelected ? AnyShapeStyle(Palette.accent) : AnyShapeStyle(.primary))
                .lineLimit(1)
            Spacer()
        }
        .padding(.leading, 6)
        .padding(.trailing, 8)
        .frame(height: 28)
        .background(isSelected ? Palette.selectedRow : .clear, in: RoundedRectangle(cornerRadius: 6))
        .contentShape(Rectangle())
        .onTapGesture(perform: open)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { open() }
    }
}

// The row of one Haven in a sidebar with more Havens. Only the arrow collapses or expands its
// projects, as in a project row. The name comes from Haven, so the row has no field.
private struct HavenRow: View {
    @Environment(MacModel.self) private var mac
    @Environment(PortalModel.self) private var model
    let slot: HavenSlot

    var body: some View {
        let isCollapsed = mac.collapsedHavens.contains(slot)
        let name = mac.name(of: slot)
        let isOffline = model.isOffline
        let needsAnUpdate = mac.appThatNeedsAnUpdate(toReach: slot) != nil

        HStack(spacing: 0) {
            HStack(spacing: 8) {
                Icon(mac.icon(of: slot), size: 15)
                    .foregroundStyle(Palette.secondaryLabel)
                Text(isOffline ? "\(name) · \(needsAnUpdate ? "update" : "offline")" : name)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(isOffline ? AnyShapeStyle(Palette.warningText) : AnyShapeStyle(.primary))
                    .lineLimit(1)
                Spacer()
                if isOffline {
                    Icon(needsAnUpdate ? .refreshCw : .wifiOff, size: 14)
                        .foregroundStyle(Palette.warning)
                } else if model.isConnected {
                    Circle()
                        .fill(Palette.green)
                        .frame(width: 7, height: 7)
                        .padding(.trailing, 1)
                }
            }
            .padding(.leading, 6)
            .frame(height: 28)
            // Without this, the right-click menu does not open on the empty part of the row.
            .contentShape(Rectangle())
            .accessibilityElement(children: .combine)

            RowArrow(isCollapsed: isCollapsed, rowName: name, isNextToTheField: false) {
                mac.collapsedHavens.formSymmetricDifference([slot])
            }
        }
        .menuTargetRing()
        .contextMenu {
            // As in the drawing "Haven · Mac · Sidebar menu · Offline". The user can hide the alert
            // with the same button.
            Steady(for: isOffline && model.refusal == nil) { canRetry in
                if canRetry {
                    Button("Retry now") { model.connection.retryNow() }
                    Divider()
                }
            }
            NewSessionItem(slot: slot)
                .disabled(!model.isConnected)
            Steady(for: model.isConnected) { isConnected in
                Button("Add project…") { model.sheet = .addProject }
                    .disabled(!isConnected)
                Divider()
                ShowDetailsItem(slot: slot)
            }
        }
    }
}

private struct ShowDetailsItem: View {
    @Environment(MacModel.self) private var mac
    let slot: HavenSlot

    var body: some View {
        Button("Show details") {
            mac.chosenOnTheHavensScreen = slot
            mac.screen = .havens
        }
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

// The row of a project. Its field is in the drawing "Project · Mac · Rename in the sidebar".
private struct ProjectRow: View {
    let project: Project
    let isCollapsed: Bool
    let indent: CGFloat
    let isRenamed: Bool
    let toggle: () -> Void
    let rename: () -> Void

    var body: some View {
        RowWithAnArrow(
            icon: project.icon,
            iconColor: Palette.accent,
            name: project.name,
            nameStyle: AnyShapeStyle(.primary),
            leading: 6 + indent,
            isCollapsed: isCollapsed,
            isRenamed: isRenamed,
            toggle: toggle,
            rename: rename
        )
        .help(project.folder)
    }
}

private struct SessionRow: View {
    let session: SessionSummary
    // The window shows this session.
    let isShown: Bool
    // The row has the fill: the session of the window, or each session that the user selected.
    let isSelected: Bool
    let indent: CGFloat
    // A different person can look at the session, as in the drawing "Session · Mac · Shared".
    let isShared: Bool
    // The name is a field, as in the drawing "Session · Mac · Rename in the sidebar".
    let isRenamed: Bool

    var body: some View {
        HStack(spacing: isRenamed ? RowNameBox.gap : 8) {
            StateIcon(session: session)
            if isRenamed {
                BoxedRowNameField(name: session.displayName)
            } else {
                Text(session.displayName)
                    .font(.system(size: 13, weight: isShown ? .semibold : .regular))
                    .foregroundStyle(isShown ? AnyShapeStyle(Palette.accent) : session.isEnded ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
                    .lineLimit(1)
                Spacer()
                if isShared {
                    Icon(.users, size: 13, label: "Shared")
                        .foregroundStyle(Palette.secondaryLabel)
                }
            }
        }
        .padding(.leading, 26 + indent)
        .padding(.trailing, 8)
        .frame(height: 28)
        .background(isSelected ? Palette.selectedRow : .clear, in: RoundedRectangle(cornerRadius: 6))
        .contentShape(Rectangle())
        // VoiceOver must reach the field, so the row is one element only without it.
        .accessibilityElement(children: isRenamed ? .contain : .combine)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}

private struct ProjectMenuItems: View {
    @Environment(PortalModel.self) private var model
    let slot: HavenSlot
    let project: Project

    private struct Value: Equatable {
        let project: Project
        let knowsGroups: Bool
    }

    var body: some View {
        NewSessionItem(slot: slot, project: project.id)
        Steady(for: Value(project: project, knowsGroups: model.knowsGroups)) { value in
            if value.knowsGroups {
                Button("New group…") { model.sheet = .newGroup(project: value.project.id) }
            }
            Divider()
            Button("Rename…") { model.sheet = .renameProject(value.project) }
            if !value.project.isHomeFolder {
                Divider()
                Button("Remove…", role: .destructive) { model.sheet = .removeProject(value.project) }
            }
        }
    }
}

// The items of the menu of a session, in the sidebar and in the toolbar. A Haven with no connection
// takes no new name, no move and no end, so these items are off then.
struct SessionMenuItems: View {
    @Environment(MacModel.self) private var mac
    @Environment(PortalModel.self) private var model
    let session: SessionSummary

    private struct Value: Equatable {
        let session: SessionID
        let isEnded: Bool
        let isConnected: Bool
        let isShown: Bool
        // The text of a shared session follows the window of the user who shares it.
        let canChangeTextSize: Bool
        let hasAChosenTextSize: Bool
        // Nil for a session on a different Mac: its files are not on this Mac.
        let folder: String?
        // The session of a different person has only the text size.
        let onlyLooks: Bool
        let canShare: Bool
        let shared: SharedWithValue
    }

    private var value: Value {
        Value(
            session: session.id,
            isEnded: session.isEnded,
            isConnected: model.isConnected,
            isShown: isShown,
            canChangeTextSize: !model.onlyLooks || !model.showsSmallerText,
            hasAChosenTextSize: model.textSize.chosen != nil,
            folder: model.route.leadsToADifferentMac ? nil : session.filesFolder,
            onlyLooks: model.onlyLooks,
            canShare: model.canShare(session),
            shared: SharedWithValue(session.id, in: model)
        )
    }

    var body: some View {
        if !model.onlyLooks {
            Steady(for: value) { value in
                Button("Rename…") { model.sheet = .renameSession(current) }
                    .disabled(value.isEnded || !value.isConnected)
            }
            MoveMenu(title: "Move to", sessions: [session], projectOfANewGroup: session.project)
        }
        Steady(for: value) { value in
            // The text size is the size of the terminal in the window. So only the session that the
            // window shows has these items.
            if value.isShown, !value.isEnded {
                Menu("Text size") {
                    Button("Larger") { model.changeTextSize(.larger) }
                        .disabled(!value.canChangeTextSize)
                    Button("Smaller") { model.changeTextSize(.smaller) }
                        .disabled(!value.canChangeTextSize)
                    Button("Reset text size") { model.changeTextSize(.reset) }
                        .disabled(!value.canChangeTextSize || !value.hasAChosenTextSize)
                }
            }
            if value.canShare {
                Button("Share…") { model.sheet = .shareSession(current) }
            }
            if let folder = value.folder {
                Button("Show files in Finder") { show(folder) }
            }
            if !value.shared.rows.isEmpty {
                Divider()
                StopSharingItems(model: model, value: value.shared)
            }
            if value.onlyLooks {
                EmptyView()
            } else if value.isEnded {
                Button("Close") { model.close(current) }
                    .disabled(!value.isConnected)
            } else {
                Divider()
                Button("End session…", role: .destructive) { model.sheet = .endSession(current) }
                    .disabled(!value.isConnected)
            }
        }
    }

    // The session at the moment of the click. The menu can be of before its last change.
    private var current: SessionSummary {
        model.snapshot.session(session.id) ?? session
    }

    private var isShown: Bool {
        mac.slot(of: model).map { mac.isShown(session.id, in: $0) } ?? false
    }

    // The user can remove the folder in Finder, and Haven tells its clients only at the next
    // change of the session.
    private func show(_ folder: String) {
        if !NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: folder) {
            model.problem = "The files of this session are no longer on this Mac."
        }
    }
}

// The projects and the groups of the same Haven, as in the drawings "Session · Mac · Move menu" and
// "Session · Mac · More sessions selected · Menu". The check mark shows where the session is now.
// More sessions have a check mark only when all of them are in one place.
struct MoveMenu: View {
    @Environment(MacModel.self) private var mac
    @Environment(PortalModel.self) private var model
    let title: String
    let sessions: [SessionSummary]
    let projectOfANewGroup: UUID

    private struct Value: Equatable {
        let title: String
        let sessions: [SessionID]
        let projectOfANewGroup: UUID
        let isConnected: Bool
        let rows: [MoveRow]
        let place: MovePlace?
    }

    private var value: Value {
        let places = Set(sessions.map { MovePlace($0, in: model) })
        return Value(
            title: title,
            sessions: sessions.map(\.id),
            projectOfANewGroup: projectOfANewGroup,
            isConnected: model.isConnected,
            rows: model.moveRows,
            place: places.count == 1 ? places.first : nil
        )
    }

    var body: some View {
        if model.knowsGroups {
            Steady(for: value) { value in
                if value.isConnected {
                    menu(of: value)
                } else {
                    // A `Menu` that is off still opens, with each of its items off.
                    Button(value.title) {}
                        .disabled(true)
                }
            }
        }
    }

    private func menu(of value: Value) -> some View {
        Menu(value.title) {
            Picker(value.title, selection: Binding(get: { value.place }, set: { move(value.sessions, to: $0) })) {
                ForEach(value.rows) { row in
                    row.label(size: 13)
                        .tag(MovePlace?.some(row.id))
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
            Divider()
            // The sheet "New group" for the project of the session. The sessions go into the
            // new group.
            Button {
                model.sheet = .newGroup(project: value.projectOfANewGroup, taking: value.sessions.compactMap(model.snapshot.session))
            } label: {
                Label {
                    Text("New group…")
                } icon: {
                    Image.icon(.plus, size: 13, color: Palette.secondaryLabel)
                }
                // A button in a menu of macOS shows only its title without this.
                .labelStyle(.titleAndIcon)
            }
        }
    }

    private func move(_ sessions: [SessionID], to place: MovePlace?) {
        guard let place else {
            return
        }
        model.move(sessions.compactMap(model.snapshot.session), to: place.project, group: place.group)
        mac.selectionWasUsed(for: sessions)
    }
}
