import HavenClient
import HavenCore
import HavenLink
import HavenWire
import SwiftUI

// The three layouts of a sheet in the designs.
private enum SheetLayout {
    // "New session" and "Add project".
    case form
    case rename
    // A question, such as "Remove ...?".
    case question
    // A question with a choice, such as "Remove <group>?" with "Keep the sessions".
    case choice
    case share

    static let extraGapAboveTheButtons: CGFloat = 6

    var width: CGFloat {
        self == .form ? 500 : 440
    }

    var gapBetweenParts: CGFloat {
        switch self {
        case .form: 14
        case .rename, .choice, .share: 12
        case .question: 10
        }
    }

    var gapBelowTitle: CGFloat {
        switch self {
        case .form: 2
        case .rename: 3
        case .question: 10
        case .choice, .share: 12
        }
    }

    var subtitleSize: CGFloat {
        self == .question || self == .choice ? 13 : 12
    }

    // Only the text of a question has the line height 1.35 in the designs.
    var subtitleLineHeight: AttributedString.LineHeight? {
        self == .question || self == .choice || self == .share ? .multiple(factor: 1.35) : nil
    }
}

// The frame of each sheet in the designs: a title, a line below it, the content and the buttons.
private struct SheetFrame<Content: View, Buttons: View>: View {
    let title: String
    let layout: SheetLayout
    var subtitle: String?
    var subtitleIcon: ImageResource?
    @ViewBuilder let content: Content
    @ViewBuilder let buttons: Buttons

    var body: some View {
        VStack(alignment: .leading, spacing: layout.gapBetweenParts) {
            VStack(alignment: .leading, spacing: layout.gapBelowTitle) {
                Text(title)
                    .font(.system(size: 15, weight: .semibold))
                if let subtitle {
                    HStack(spacing: 5) {
                        if let subtitleIcon {
                            Icon(subtitleIcon, size: 12)
                        }
                        Text(subtitle)
                            .font(.system(size: layout.subtitleSize))
                            .lineHeight(layout.subtitleLineHeight)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .foregroundStyle(.secondary)
                }
            }
            content
            HStack(spacing: 8) {
                Spacer()
                buttons
            }
            .padding(.top, SheetLayout.extraGapAboveTheButtons)
        }
        .padding(20)
        .frame(width: layout.width)
        .designTextColors()
    }
}

private struct CancelButton: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Button("Cancel") { dismiss() }
            .keyboardShortcut(.cancelAction)
            .buttonStyle(PortalButtonStyle())
    }
}

private struct MainButton: View {
    let title: String
    var isDestructive = false
    var isDisabled = false
    let action: () -> Void

    var body: some View {
        Button(title, action: action)
            .keyboardShortcut(.defaultAction)
            .buttonStyle(PortalButtonStyle(kind: isDestructive ? .destructive : .main))
            .disabled(isDisabled)
    }
}

// A box with rows, as in the lists of the designs.
private struct Box<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            content
        }
        .padding(4)
        .background(Palette.groupBackground, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Palette.boxBorder))
    }
}

// The sessions of a question. A box with more sessions scrolls, so the sheet fits a small window.
private struct SessionsBox: View {
    private static let rowHeight: CGFloat = 30
    private static let mostRowsInView = 8

    let sessions: [SessionSummary]

    var body: some View {
        Box {
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(sessions) { session in
                        HStack(spacing: 10) {
                            StateIcon(session: session)
                            Text(session.displayName)
                                .font(.system(size: 13, weight: .medium))
                                .lineLimit(1)
                            Spacer()
                        }
                        .padding(.horizontal, 10)
                        .frame(height: Self.rowHeight)
                    }
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(height: Self.rowHeight * CGFloat(min(sessions.count, Self.mostRowsInView)))
        }
    }
}

private struct LabeledRow<Control: View>: View {
    let label: String
    // 100 in a form, 70 in a smaller sheet such as "New group".
    var labelWidth: CGFloat = 100
    @ViewBuilder let control: Control

    var body: some View {
        HStack(spacing: 12) {
            // The question of a template can be long. It then takes more lines.
            Text(label)
                .frame(width: labelWidth, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            control
        }
    }
}

private struct Hint: View {
    let text: String
    var indent: CGFloat = 0

    init(text: String, indented: Bool = false) {
        self.text = text
        indent = indented ? 112 : 0
    }

    init(text: String, indent: CGFloat) {
        self.text = text
        self.indent = indent
    }

    var body: some View {
        Text(text)
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .padding(.leading, indent)
            .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - New session

// The two fixed templates and the templates of the user. A template with variables asks for
// each value and shows the text that Haven types at the start.
struct NewSessionSheet: View {
    // A box with more templates scrolls. So the sheet fits a small window.
    private static let rowHeight: CGFloat = 34
    private static let mostRowsInView = 7

    // The Haven of the place where the user opened the sheet. With more Havens the user can
    // choose a different one.
    @Environment(PortalModel.self) private var opener
    @Environment(MacModel.self) private var mac
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openWindow) private var openWindow
    @State private var haven: HavenSlot?
    @State private var chosen: String
    @State private var project: UUID?
    @State private var group: UUID?
    @State private var values: [Int: String] = [:]

    init(project: UUID?, group: UUID? = nil, template: String? = nil) {
        _project = State(initialValue: project)
        _group = State(initialValue: group)
        _chosen = State(initialValue: template ?? StartTemplate.claudeCode.id)
    }

    private var groups: [ProjectGroup] {
        project.map(model.snapshot.groups(of:)) ?? []
    }

    private var model: PortalModel {
        haven.flatMap(mac.portal) ?? opener
    }

    private var templates: [StartTemplate] {
        StartTemplate.all(with: model.templates)
    }

    // A template can go away while the sheet is open, on this Mac or on a different device.
    private var template: StartTemplate {
        templates.first { $0.id == chosen } ?? .claudeCode
    }

    private var canStart: Bool {
        project != nil && model.isConnected && template.accepts(values)
    }

    var body: some View {
        SheetFrame(title: "New session", layout: .form, subtitle: mac.hasMoreOwnHavens ? "Pick a Haven, a template and a project, then start." : "Pick a template and a project, then start.") {
            if mac.hasMoreOwnHavens {
                LabeledRow(label: "Haven") {
                    HavenField(selection: Binding(get: { haven ?? mac.slot(of: opener) ?? .thisMac }, set: { chooseHaven($0) }))
                }
            }
            HStack {
                Text("Template")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if model.templates != nil {
                    Button("Edit templates…") {
                        mac.templatesHaven = mac.slot(of: model) ?? .thisMac
                        openWindow(id: TemplatesWindow.id)
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.accent)
                }
            }
            Box {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(templates) { option in
                            TemplateRow(template: option, isChosen: option.id == template.id) {
                                choose(option)
                            }
                        }
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(height: Self.rowHeight * CGFloat(min(templates.count, Self.mostRowsInView)))
            }

            LabeledRow(label: "Project") {
                ProjectField(projects: model.snapshot.projects, selection: $project)
            }
            if model.knowsGroups {
                LabeledRow(label: "Group") {
                    GroupField(groups: groups, selection: $group)
                }
            }
            ForEach(template.variables) { variable in
                LabeledRow(label: variable.question) {
                    ValueField(variable: variable, value: value(of: variable))
                }
            }
            // The text of a template without a variable is always the same. So only a template
            // with values shows it.
            if !template.variables.isEmpty, let text = template.text(with: values) {
                SendPreview(text: text)
            }
        } buttons: {
            CancelButton()
            MainButton(title: "Start session", isDisabled: !canStart) {
                if let project {
                    // The window shows the new session when Haven started it.
                    if let slot = mac.slot(of: model) {
                        mac.showTheSessionsOf(slot)
                    }
                    model.startSession(in: project, group: groups.contains { $0.id == group } ? group : nil, program: template.program, tool: template.tool, text: template.text(with: values))
                }
                dismiss()
            }
        }
        .onAppear {
            values = template.firstValues
            // The project that the user clicked counts, and not the fixed project of the template.
            if project == nil {
                takeTheFixedPlace(of: template)
            }
            project = project ?? model.selectedSession?.project ?? model.snapshot.projects.first?.id
            #if DEBUG
            if let start = templates.first(where: { $0.title == DebugLaunch.templateName }) {
                choose(start)
                values.merge(DebugLaunch.templateValues) { $1 }
            }
            #endif
        }
        // The template can change on a different device while the sheet is open. A value of a
        // variable that is gone or that has a different kind then counts no more.
        .onChange(of: template.variables) {
            values = template.valuesThatStillFit(values)
        }
        // A group belongs to one project.
        .onChange(of: project) {
            if !groups.contains(where: { $0.id == group }) {
                group = nil
            }
        }
    }

    // Each Haven has its own projects and templates. A template of the same name stays chosen.
    private func chooseHaven(_ slot: HavenSlot) {
        let title = template.title
        haven = slot
        project = model.snapshot.projects.first?.id
        group = nil
        let sameTemplate = templates.first { $0.title == title } ?? .claudeCode
        choose(sameTemplate)
    }

    // The fixed project and group of a template are chosen at once. The user can still choose a
    // different one.
    private func choose(_ option: StartTemplate) {
        chosen = option.id
        values = option.firstValues
        takeTheFixedPlace(of: option)
    }

    private func takeTheFixedPlace(of option: StartTemplate) {
        if let fixed = option.template?.project, let fixedProject = model.snapshot.project(fixed) {
            project = fixed
            group = fixedProject.group(option.template?.group)?.id
        }
    }

    private func value(of variable: TemplateVariable) -> Binding<String> {
        Binding(get: { values[variable.number] ?? "" }, set: { values[variable.number] = $0 })
    }
}

private struct TemplateRow: View {
    let template: StartTemplate
    let isChosen: Bool
    let choose: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Icon(template.icon, size: 13)
                .foregroundStyle(Palette.accent)
                .frame(width: 22, height: 22)
                .background(Palette.selectedRow, in: RoundedRectangle(cornerRadius: 6))
            Text(template.title)
                .font(.system(size: 13, weight: .medium))
                .lineLimit(1)
                .layoutPriority(1)
            Text(template.detail)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer(minLength: 0)
            if isChosen {
                Icon(.check, size: 14)
                    .foregroundStyle(Palette.accent)
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 34)
        .background(isChosen ? Palette.selectedRow : .clear, in: RoundedRectangle(cornerRadius: 6))
        .contentShape(Rectangle())
        .onTapGesture(perform: choose)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isChosen ? [.isButton, .isSelected] : .isButton)
    }
}

// The field for one value of a template. A number takes only digits. A choice with a few
// choices is a row of segments, as in the designs. More choices are in a menu.
private struct ValueField: View {
    private static let mostSegments = 4

    let variable: TemplateVariable
    @Binding var value: String

    var body: some View {
        if !variable.asksForAChoice {
            PortalTextField(variable.question, text: $value)
                .onChange(of: value) { _, typed in
                    if variable.kind == .number {
                        value = typed.filter { $0.isASCII && $0.isNumber }
                    }
                }
        } else if variable.choices.count <= Self.mostSegments {
            HStack {
                Segments(options: variable.choices, selection: $value)
                Spacer(minLength: 0)
            }
        } else {
            MenuField(name: variable.question, options: variable.choices, selection: $value)
        }
    }
}

// The row of segments of the designs: the chosen segment is white on a gray bar. Two options can
// have the same title, as two Havens with the same name.
struct Segments<Option: Hashable>: View {
    let options: [Option]
    let title: (Option) -> String
    @Binding var selection: Option

    init(options: [Option], title: @escaping (Option) -> String, selection: Binding<Option>) {
        self.options = options
        self.title = title
        _selection = selection
    }

    init(options: [String], selection: Binding<String>) where Option == String {
        self.init(options: options, title: { $0 }, selection: selection)
    }

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.self) { option in
                let isChosen = option == selection
                Text(title(option))
                    .font(.system(size: 12, weight: isChosen ? .semibold : .medium))
                    .lineLimit(1)
                    .padding(.horizontal, 12)
                    .frame(height: 21)
                    .background(isChosen ? Palette.controlBackground : .clear, in: RoundedRectangle(cornerRadius: 5))
                    .contentShape(Rectangle())
                    .onTapGesture { selection = option }
                    .accessibilityAddTraits(isChosen ? [.isButton, .isSelected] : .isButton)
            }
        }
        .padding(2)
        .background(Palette.neutralFill, in: RoundedRectangle(cornerRadius: 7))
    }
}

// A field with the chosen option. A click opens the menu of macOS with each option.
// The menu "Haven" of the drawings "New Session · Mac · Two Havens" and "Project · Mac · Add ·
// Two Havens". A Haven with no connection shows "Not reachable" and cannot be chosen.
private struct HavenField: View {
    @Environment(MacModel.self) private var mac
    @Binding var selection: HavenSlot

    var body: some View {
        Menu {
            ForEach(mac.ownSlots, id: \.self) { slot in
                let isConnected = mac.portal(slot)?.isConnected == true
                Toggle(isOn: Binding(get: { selection == slot }, set: { if $0 { selection = slot } })) {
                    Text(mac.name(of: slot))
                    if !isConnected {
                        Text("Not reachable")
                    }
                }
                .disabled(!isConnected)
            }
        } label: {
            HStack(spacing: 6) {
                Icon(mac.icon(of: selection), size: 13)
                    .foregroundStyle(Palette.secondaryLabel)
                Text(mac.name(of: selection))
                    .font(.system(size: 13))
                    .foregroundStyle(Palette.label)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Icon(.chevronsUpDown, size: 12)
                    .foregroundStyle(Palette.secondaryLabel)
            }
            .padding(.horizontal, 8)
            .frame(height: 26)
            .background(Palette.controlBackground, in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Palette.controlBorder))
            .contentShape(RoundedRectangle(cornerRadius: 6))
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .accessibilityLabel("Haven")
    }
}

// The text that Haven types at the start of the session, below the fields.
private struct SendPreview: View {
    let text: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("Sends")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            Text(text)
                .font(.system(size: 12, weight: .medium, design: .monospaced))
                .lineSpacing(2)
                .lineLimit(6)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
        .padding(.leading, 112)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

// The field with the chosen project. A click opens the menu of macOS with each project.
private struct ProjectField: View {
    let projects: [Project]
    @Binding var selection: UUID?

    private var chosen: Project? {
        projects.first { $0.id == selection }
    }

    var body: some View {
        Menu {
            Picker("Project", selection: $selection) {
                ForEach(projects) { project in
                    Label {
                        Text(project.name)
                    } icon: {
                        Image.icon(Self.icon(of: project), size: 13, color: Palette.accent)
                    }
                        .tag(UUID?.some(project.id))
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            HStack(spacing: 6) {
                if let chosen {
                    Icon(Self.icon(of: chosen), size: 13)
                        .foregroundStyle(Palette.accent)
                    Text(chosen.name)
                        .font(.system(size: 13))
                        .foregroundStyle(Palette.label)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                Icon(.chevronsUpDown, size: 12)
                    .foregroundStyle(Palette.secondaryLabel)
            }
            .padding(.horizontal, 8)
            .frame(height: 26)
            .background(Palette.controlBackground, in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Palette.controlBorder))
            .contentShape(RoundedRectangle(cornerRadius: 6))
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .accessibilityLabel("Project")
    }

    private static func icon(of project: Project) -> ImageResource {
        project.icon
    }
}

// MARK: - Add project

// A project is a folder on the Mac with Haven. Haven gives the folders, because Portal can run on a
// different device. A click chooses a folder. A double click opens it.
struct AddProjectSheet: View {
    // The Haven of the place where the user opened the sheet. With more Havens the user can
    // choose a different one.
    @Environment(PortalModel.self) private var opener
    @Environment(MacModel.self) private var mac
    @Environment(\.dismiss) private var dismiss
    @State private var haven: HavenSlot?
    @State private var listing: LinkFolders?
    @State private var chosen: String?
    @State private var name = ""
    @State private var nameIsFromTheFolder = true
    @State private var failure: String?

    private var model: PortalModel {
        haven.flatMap(mac.portal) ?? opener
    }

    private var folder: String? {
        guard let listing else {
            return nil
        }
        return chosen.map(listing.path(of:)) ?? listing.path
    }

    var body: some View {
        SheetFrame(title: "Add project", layout: .form, subtitle: mac.hasMoreOwnHavens ? "Choose a Haven and a folder, then give the project a name." : "Choose a folder on \(model.havenName), then give the project a name.") {
            if mac.hasMoreOwnHavens {
                LabeledRow(label: "Haven") {
                    HavenField(selection: Binding(get: { haven ?? mac.slot(of: opener) ?? .thisMac }, set: { chooseHaven($0) }))
                }
            }
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Button {
                        if let listing {
                            open(listing.parentPath)
                        }
                    } label: {
                        Icon(.chevronLeft, size: 13)
                            .foregroundStyle(Palette.secondaryLabel)
                            .frame(width: 22, height: 22)
                            .background(Palette.controlBackground, in: RoundedRectangle(cornerRadius: 5))
                            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Palette.controlBorder))
                    }
                    .buttonStyle(.plain)
                    .disabled(listing?.path == "/")
                    .help("Up one folder")
                    .accessibilityLabel("Up one folder")

                    if let listing {
                        Breadcrumb(listing: listing) { open($0) }
                    }
                    Spacer()
                }
                .padding(.horizontal, 8)
                .frame(height: 34)
                .overlay(alignment: .bottom) {
                    Rectangle()
                        .fill(Palette.boxBorder)
                        .frame(height: 1)
                }

                ScrollView {
                    VStack(spacing: 1) {
                        if let listing {
                            ForEach(listing.folders, id: \.self) { child in
                                FolderRow(
                                    name: child,
                                    projectName: model.snapshot.projects.first { $0.folder == listing.path(of: child) }?.name,
                                    isChosen: chosen == child
                                )
                                .onTapGesture(count: 2) { open(listing.path(of: child)) }
                                .onTapGesture { choose(child) }
                            }
                        } else if let failure {
                            Text(failure)
                                .foregroundStyle(Palette.redText)
                                .padding()
                        } else {
                            Spinner(size: 16).padding()
                        }
                    }
                    .padding(4)
                }
                // A different folder is a new list. So its first folder is in view.
                .id(listing?.path)
                .frame(height: 162)
            }
            .background(Palette.groupBackground, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Palette.boxBorder))

            VStack(alignment: .leading, spacing: 6) {
                LabeledRow(label: "Name") {
                    PortalTextField("Name", text: $name)
                        .onChange(of: name) { _, newName in
                            nameIsFromTheFolder = newName.isEmpty || newName == suggestedName
                        }
                }
                Hint(text: "Portal shows this name on every device.", indented: true)
            }
        } buttons: {
            CancelButton()
            MainButton(title: "Add project", isDisabled: folder == nil || name.trimmingCharacters(in: .whitespaces).isEmpty) {
                if let folder {
                    model.addProject(name: name, folder: folder)
                }
                dismiss()
            }
        }
        .task { open(nil) }
    }

    private var suggestedName: String {
        guard let listing, let folder else {
            return ""
        }
        return listing.proposedProjectName(for: folder)
    }

    private func choose(_ child: String) {
        chosen = child
        if nameIsFromTheFolder {
            name = suggestedName
        }
    }

    // A different Haven has different folders. The list starts again in its home folder.
    private func chooseHaven(_ slot: HavenSlot) {
        guard slot != (haven ?? mac.slot(of: opener)) else {
            return
        }
        haven = slot
        listing = nil
        chosen = nil
        failure = nil
        open(nil)
    }

    private func open(_ path: String?) {
        let connection = model.connection
        Task {
            do {
                let opened = try await connection.folders(in: path)
                // The user can choose a different Haven while the answer is on its way.
                guard connection === model.connection else {
                    return
                }
                listing = opened
                chosen = nil
                failure = nil
                if nameIsFromTheFolder {
                    name = suggestedName
                }
            } catch {
                failure = error.localizedDescription
            }
        }
    }
}

private struct FolderRow: View {
    let name: String
    let projectName: String?
    let isChosen: Bool

    var body: some View {
        HStack(spacing: 8) {
            Icon(.folder, size: 14)
                .foregroundStyle(Palette.accent)
            Text(name)
                .font(.system(size: 13, weight: isChosen ? .semibold : .regular))
                .lineLimit(1)
            Spacer()
            if let projectName {
                Text(projectName)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Palette.neutralFill, in: RoundedRectangle(cornerRadius: 4))
            }
            Icon(.chevronRight, size: 12)
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 10)
        .frame(height: 30)
        .background(isChosen ? Palette.selectedRow : .clear, in: RoundedRectangle(cornerRadius: 6))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}

private struct Breadcrumb: View {
    let listing: LinkFolders
    let open: (String) -> Void

    var body: some View {
        let parts = listing.crumbs

        HStack(spacing: 5) {
            Icon(.house, size: 13)
                .foregroundStyle(.secondary)
            ForEach(Array(parts.enumerated()), id: \.offset) { index, part in
                if index > 0 {
                    Text("›")
                        .font(.system(size: 12))
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }
                let isLast = index == parts.count - 1
                Button(part.name) { open(part.path) }
                    .buttonStyle(.plain)
                    .font(.system(size: 12, weight: isLast ? .semibold : .regular))
                    .foregroundStyle(isLast ? .primary : .secondary)
            }
        }
    }
}

// MARK: - Rename

struct RenameProjectSheet: View {
    @Environment(PortalModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let project: Project
    @State private var name: String

    init(project: Project) {
        self.project = project
        _name = State(initialValue: project.name)
    }

    var body: some View {
        SheetFrame(title: "Rename project", layout: .rename, subtitle: model.shortPath(of: project.folder), subtitleIcon: .folder) {
            PortalTextField("Name", text: $name)
            Hint(text: "Portal shows this name on every device. The folder itself keeps its name.")
        } buttons: {
            CancelButton()
            MainButton(title: "Rename", isDisabled: name.trimmingCharacters(in: .whitespaces).isEmpty) {
                model.rename(project, to: name)
                dismiss()
            }
        }
    }
}

// A switch with its text, and a hint below that text.
private struct SwitchRow: View {
    let title: String
    let hint: String
    @Binding var isOn: Bool

    var body: some View {
        HStack(spacing: 8) {
            // The style draws no label, so VoiceOver gets the label here.
            Toggle(title, isOn: $isOn)
                .toggleStyle(PortalSwitchStyle())
                .accessibilityLabel(title)
            Text(title)
                .accessibilityHidden(true)
        }
        Hint(text: hint)
            .padding(.leading, 34)
    }
}

struct RenameSessionSheet: View {
    @Environment(PortalModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let session: SessionSummary
    @State private var name: String
    @State private var programCanChangeTheName: Bool

    init(session: SessionSummary) {
        self.session = session
        _name = State(initialValue: session.displayName)
        _programCanChangeTheName = State(initialValue: session.programCanChangeTheName)
    }

    var body: some View {
        SheetFrame(title: "Rename session", layout: .rename) {
            PortalTextField("Name", text: $name)
                .onChange(of: name) {
                    programCanChangeTheName = false
                }
            SwitchRow(
                title: "Allow the session to change its name",
                hint: "When this is on, the session can set its own name. Turn it off to keep the name you chose.",
                isOn: $programCanChangeTheName
            )
        } buttons: {
            CancelButton()
            MainButton(title: "Rename", isDisabled: !programCanChangeTheName && name.trimmingCharacters(in: .whitespaces).isEmpty) {
                model.rename(session, to: name, programCanChangeTheName: programCanChangeTheName)
                dismiss()
            }
        }
    }
}

// MARK: - Share

// The drawings "Session · Mac · Share" and "Session · Mac · Share · Nobody yet". For somebody new, the
// Haven app opens its window with a code after this sheet.
struct ShareSessionSheet: View {
    private enum Choice: Hashable {
        case person(UUID)
        case somebodyNew
    }

    @Environment(PortalModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let session: SessionSummary
    // The sheet makes the first choice when it opens. A person who comes or goes later never changes it:
    // the user could click "Share" at that moment.
    @State private var chosen: Choice?
    // The rows also keep their places while the sheet is open. A new person goes to the end.
    @State private var order: [UUID] = []
    @State private var time = ShareTime.oneHour
    @State private var includesEarlierOutput = true

    private var people: [Person] {
        model.snapshot.sharing.people.inOrder(of: order, by: \.id)
    }

    // A person can be in the list with an old Portal that never comes back. So that one goes last.
    private var firstOrder: [UUID] {
        model.snapshot.sharing.people.sorted { first, second in
            guard first.isConnected == second.isConnected else {
                return first.isConnected
            }
            return first.lastSeen ?? .distantPast > second.lastSeen ?? .distantPast
        }.map(\.id)
    }

    // Nil when the user removed the person in Haven while this sheet is open.
    private var choice: Choice? {
        if case .person(let id) = chosen, !people.contains(where: { $0.id == id }) {
            return nil
        }
        return chosen
    }

    private var firstChoice: Choice {
        let looking = Set(model.shares(of: session.id).map(\.person.id))
        return firstOrder.first { !looking.contains($0) }.map { .person($0) } ?? .somebodyNew
    }

    private var text: String {
        let rules = "The other person can only view this session. They can't type, copy or change anything, and they don't see anything else on this Mac."
        return people.isEmpty ? "\(rules) Next, you get a code that they enter in Portal." : rules
    }

    var body: some View {
        SheetFrame(title: "Share \"\(session.displayName)\"", layout: .share, subtitle: text) {
            if !people.isEmpty {
                VStack(spacing: 0) {
                    ForEach(people) { person in
                        row(
                            .person(person.id),
                            icon: person.kind.icon,
                            name: person.name,
                            hint: ConnectionText.text(isConnected: person.isConnected, lastSeen: person.lastSeen),
                            hasDot: person.isConnected
                        )
                        Rectangle()
                            .fill(Palette.separator)
                            .frame(height: 1)
                    }
                    row(.somebodyNew, icon: .userPlus, name: "Somebody new", hint: "You get a code that they enter in Portal.")
                }
                .background(Palette.groupBackground, in: RoundedRectangle(cornerRadius: 10))
            }
            HStack(spacing: 10) {
                Text("Share for")
                    .font(.system(size: 13))
                    .frame(maxWidth: .infinity, alignment: .leading)
                MenuField(name: "Share for", options: ShareTime.allCases, title: \.title, selection: $time)
                    .frame(width: 180)
            }
            Hint(text: "Sharing also stops when the session ends or Haven restarts.")
            SwitchRow(
                title: "Include earlier output",
                hint: "When this is on, they can scroll back through what happened before. Turn it off if there's something private in it.",
                isOn: $includesEarlierOutput
            )
        } buttons: {
            CancelButton()
            MainButton(title: choice == .somebodyNew ? "Show code" : "Share", isDisabled: choice == nil || !model.canShare(session)) {
                share()
                dismiss()
            }
        }
        .onAppear {
            guard chosen == nil else {
                return
            }
            order = firstOrder
            chosen = firstChoice
        }
    }

    private func share() {
        switch choice {
        case nil: break
        case .person(let id): model.share(session.id, with: id, for: time, includesEarlierOutput: includesEarlierOutput)
        case .somebodyNew: model.shareWithSomebodyNew(NewShare(session: session.id, time: time, includesEarlierOutput: includesEarlierOutput))
        }
    }

    private func row(_ option: Choice, icon: ImageResource, name: String, hint: String, hasDot: Bool = false) -> some View {
        Button {
            chosen = option
        } label: {
            HStack(spacing: 10) {
                RadioMark(isOn: option == choice, size: 16, dot: 6)
                Icon(icon, size: 16)
                    .foregroundStyle(Palette.secondaryLabel)
                VStack(alignment: .leading, spacing: 1) {
                    Text(name)
                        .font(.system(size: 13))
                        .foregroundStyle(Palette.label)
                        .lineLimit(1)
                    HStack(spacing: 5) {
                        if hasDot {
                            Circle()
                                .fill(Palette.green)
                                .frame(width: 6, height: 6)
                        }
                        Text(hint)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 12)
            .frame(height: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(option == choice ? [.isSelected] : [])
    }
}

// MARK: - Questions

struct RemoveProjectSheet: View {
    @Environment(PortalModel.self) private var model
    let project: Project

    var body: some View {
        SheetFrame(title: "Remove \(project.name)?", layout: .question, subtitle: model.removalMessage(for: project)) {
            EmptyView()
        } buttons: {
            CancelButton()
            MainButton(title: "Remove", isDestructive: true) {
                model.confirmRemoval(of: project)
            }
        }
    }
}

// The question of the drawing "Haven · Mac · Remove Haven".
struct RemoveHavenSheet: View {
    @Environment(MacModel.self) private var mac
    let haven: UUID

    var body: some View {
        let name = mac.name(of: .paired(haven))
        SheetFrame(
            title: "Remove \(name) from Portal?",
            layout: .question,
            subtitle: "After this, Portal on this Mac can't open the sessions on \(name). The sessions keep running. To connect again, pair Portal with \(name)."
        ) {
            EmptyView()
        } buttons: {
            CancelButton()
            MainButton(title: "Remove", isDestructive: true) {
                mac.remove(haven)
            }
        }
    }
}

// The question of the drawing "Haven · Mac · Remove device". macOS then checks that it is the
// owner of this Mac.
struct RemoveDeviceSheet: View {
    @Environment(MacModel.self) private var mac
    @Environment(PortalModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let removed: RemovedDevice

    var body: some View {
        let haven = mac.name(of: removed.slot)
        let device = removed.device
        SheetFrame(
            title: "Remove \(device.name) from \(haven)?",
            layout: .question,
            subtitle: "After you remove \(device.name), it can't open the sessions on \(haven) anymore. To add \(device.name) again, pair it with \(haven)."
        ) {
            EmptyView()
        } buttons: {
            CancelButton()
            MainButton(title: "Remove", isDestructive: true) {
                dismiss()
                model.run { [model] in
                    guard await MacOwnerCheck.ask("remove \(device.name) from \(haven)") else {
                        return
                    }
                    try await model.connection.removeDevice(device.id)
                }
            }
        }
    }
}

struct DeleteTemplateSheet: View {
    @Environment(\.dismiss) private var dismiss
    let template: Template
    let delete: () -> Void

    var body: some View {
        SheetFrame(title: TemplateQuestion.deleteTitle(for: template.name), layout: .question, subtitle: TemplateQuestion.deleteMessage) {
            EmptyView()
        } buttons: {
            CancelButton()
            MainButton(title: "Delete", isDestructive: true) {
                delete()
                dismiss()
            }
        }
    }
}

struct EndActiveSessionsSheet: View {
    @Environment(PortalModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let project: Project
    let sessions: [SessionSummary]

    var body: some View {
        SheetFrame(
            title: ActiveSessionsQuestion.title(for: sessions.count),
            layout: .question,
            subtitle: ActiveSessionsQuestion.message(for: sessions.count)
        ) {
            SessionsBox(sessions: sessions)
        } buttons: {
            CancelButton()
            MainButton(title: "End and remove", isDestructive: true) {
                model.remove(project)
                dismiss()
            }
        }
    }
}

struct EndSessionSheet: View {
    @Environment(PortalModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let session: SessionSummary

    var body: some View {
        SheetFrame(
            title: "End \(session.displayName)?",
            layout: .question,
            subtitle: "This session ends right away, and any unfinished task stops. Changes it already made to files stay in the folder."
        ) {
            EmptyView()
        } buttons: {
            CancelButton()
            MainButton(title: "End session", isDestructive: true) {
                model.end(session)
                dismiss()
            }
        }
    }
}

// The question of the drawing "Session · Mac · More sessions selected · End". A session that ends
// by itself while the question is open leaves the list and the count.
struct EndSessionsSheet: View {
    @Environment(MacModel.self) private var mac
    @Environment(PortalModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let ids: [SessionID]
    // The sessions leave the model at once. The sheet still shows them while it closes.
    @State private var endedByTheUser: [SessionSummary]?

    var body: some View {
        let sessions = endedByTheUser ?? model.runningSessions(ids)

        SheetFrame(
            title: EndSessionsQuestion.title(for: sessions.count),
            layout: .question,
            subtitle: EndSessionsQuestion.message(for: sessions.count)
        ) {
            SessionsBox(sessions: sessions)
        } buttons: {
            CancelButton()
            MainButton(title: EndSessionsQuestion.button(for: sessions.count), isDestructive: true) {
                endedByTheUser = sessions
                // The selection knows only the sessions that the sidebar still has.
                mac.selectionWasUsed(for: ids)
                model.end(ids)
                dismiss()
            }
        }
    }
}

// MARK: - Groups

// The sheet of the drawing "Project · Mac · New group". "New group…" of the menu "Move to" opens it
// for sessions: those sessions go into the new group.
struct NewGroupSheet: View {
    @Environment(MacModel.self) private var mac
    @Environment(PortalModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let sessions: [SessionSummary]
    @State private var project: UUID?
    @State private var name = ""

    init(project: UUID?, sessions: [SessionSummary] = []) {
        self.sessions = sessions
        _project = State(initialValue: project)
    }

    var body: some View {
        SheetFrame(title: "New group", layout: .rename) {
            LabeledRow(label: "Project", labelWidth: 70) {
                ProjectField(projects: model.snapshot.projects, selection: $project)
            }
            LabeledRow(label: "Name", labelWidth: 70) {
                PortalTextField("Name", text: $name, takesTheKeyboard: true, showsItsTitleWhileEmpty: false)
            }
            Hint(text: GroupQuestion.newGroupHint(taking: sessions), indent: 82)
        } buttons: {
            CancelButton()
            MainButton(title: "Add", isDisabled: project == nil || name.trimmingCharacters(in: .whitespaces).isEmpty) {
                if let project {
                    model.addGroup(to: project, name: name, taking: sessions)
                    mac.selectionWasUsed(for: sessions.map(\.id))
                }
                dismiss()
            }
        }
        .onAppear {
            project = project ?? model.selectedSession?.project ?? model.snapshot.projects.first?.id
        }
    }
}

// The sheet of the drawing "Group · Mac · Rename".
struct RenameGroupSheet: View {
    @Environment(PortalModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let project: Project
    let group: ProjectGroup
    @State private var name: String

    init(project: Project, group: ProjectGroup) {
        self.project = project
        self.group = group
        _name = State(initialValue: group.name)
    }

    var body: some View {
        SheetFrame(title: "Rename group", layout: .rename, subtitle: project.name, subtitleIcon: .folder) {
            PortalTextField("Name", text: $name)
            Hint(text: "Portal shows this name on every device.")
        } buttons: {
            CancelButton()
            MainButton(title: "Rename", isDisabled: name.trimmingCharacters(in: .whitespaces).isEmpty) {
                model.rename(group, to: name)
                dismiss()
            }
        }
    }
}

// The question of the drawings "Group · Mac · Remove" and "· End sessions". The sessions stay in
// the project unless the user chooses to end them.
struct RemoveGroupSheet: View {
    @Environment(PortalModel.self) private var model
    let project: Project
    let group: ProjectGroup
    @State private var endsSessions = false

    var body: some View {
        SheetFrame(title: GroupQuestion.removeTitle(for: group), layout: .choice, subtitle: GroupQuestion.count(model.sessions(of: group, in: project).count)) {
            VStack(alignment: .leading, spacing: 9) {
                RadioRow(label: GroupQuestion.keepChoice(in: project), isOn: !endsSessions) { endsSessions = false }
                RadioRow(label: GroupQuestion.endChoice, isOn: endsSessions) { endsSessions = true }
            }
        } buttons: {
            CancelButton()
            MainButton(title: "Remove", isDestructive: true) {
                model.confirmRemoval(of: group, in: project, endsSessions: endsSessions)
            }
        }
    }
}

// The radio buttons of the designs: a filled circle with a white dot, or an empty circle.
private struct RadioMark: View {
    let isOn: Bool
    let size: CGFloat
    let dot: CGFloat

    var body: some View {
        ZStack {
            if isOn {
                Circle()
                    .fill(Palette.primaryButton)
                Circle()
                    .fill(.white)
                    .frame(width: dot, height: dot)
            } else {
                Circle()
                    .fill(Palette.controlBackground)
                    .overlay(Circle().strokeBorder(Palette.controlBorder))
            }
        }
        .frame(width: size, height: size)
    }
}

private struct RadioRow: View {
    let label: String
    let isOn: Bool
    let choose: () -> Void

    var body: some View {
        Button(action: choose) {
            HStack(spacing: 8) {
                RadioMark(isOn: isOn, size: 14, dot: 5)
                Text(label)
                    .font(.system(size: 13))
                    .foregroundStyle(Palette.label)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? [.isSelected] : [])
    }
}

// The second question of the drawing "Group · Mac · Remove · Sessions active".
struct EndActiveGroupSessionsSheet: View {
    @Environment(PortalModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let group: ProjectGroup
    let sessions: [SessionSummary]

    var body: some View {
        SheetFrame(
            title: ActiveSessionsQuestion.title(for: sessions.count),
            layout: .question,
            subtitle: ActiveSessionsQuestion.message(for: sessions.count)
        ) {
            SessionsBox(sessions: sessions)
        } buttons: {
            CancelButton()
            MainButton(title: "End and remove", isDestructive: true) {
                model.remove(group, endsSessions: true)
                dismiss()
            }
        }
    }
}

// The field "Group" of the drawing "New Session · Mac": "No group" or a group of the project.
private struct GroupField: View {
    let groups: [ProjectGroup]
    @Binding var selection: UUID?

    private var chosen: ProjectGroup? {
        groups.first { $0.id == selection }
    }

    var body: some View {
        Menu {
            Picker("Group", selection: $selection) {
                Text("No group")
                    .tag(UUID?.none)
                ForEach(groups) { group in
                    Label {
                        Text(group.name)
                    } icon: {
                        Image.icon(.layers, size: 13, color: Palette.secondaryLabel)
                    }
                    .tag(UUID?.some(group.id))
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            HStack(spacing: 6) {
                Icon(.layers, size: 13)
                    .foregroundStyle(Palette.secondaryLabel)
                Text(chosen?.name ?? "No group")
                    .font(.system(size: 13))
                    .foregroundStyle(chosen == nil ? Palette.secondaryLabel : Palette.label)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Icon(.chevronsUpDown, size: 12)
                    .foregroundStyle(Palette.secondaryLabel)
            }
            .padding(.horizontal, 8)
            .frame(height: 26)
            .background(Palette.controlBackground, in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Palette.controlBorder))
            .contentShape(RoundedRectangle(cornerRadius: 6))
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .accessibilityLabel("Group")
    }
}
