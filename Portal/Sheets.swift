import HavenClient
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

    static let extraGapAboveTheButtons: CGFloat = 6

    var width: CGFloat {
        self == .form ? 500 : 440
    }

    var gapBetweenParts: CGFloat {
        switch self {
        case .form: 14
        case .rename: 12
        case .question: 10
        }
    }

    var gapBelowTitle: CGFloat {
        switch self {
        case .form: 2
        case .rename: 3
        case .question: 10
        }
    }

    var subtitleSize: CGFloat {
        self == .question ? 13 : 12
    }

    // Only the text of a question has the line height 1.35 in the designs.
    var subtitleLineHeight: AttributedString.LineHeight? {
        self == .question ? .multiple(factor: 1.35) : nil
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

private struct LabeledRow<Control: View>: View {
    let label: String
    @ViewBuilder let control: Control

    var body: some View {
        HStack(spacing: 12) {
            Text(label)
                .frame(width: 100, alignment: .leading)
            control
        }
    }
}

private struct Hint: View {
    let text: String
    var indented = false

    var body: some View {
        Text(text)
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .padding(.leading, indented ? 112 : 0)
            .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - New session

// Phase 1 has the two fixed templates. The templates of the user come in phase 3.
struct NewSessionSheet: View {
    @Environment(PortalModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var program = SessionProgram.claudeCode
    @State private var project: UUID?

    init(project: UUID?) {
        _project = State(initialValue: project)
    }

    var body: some View {
        SheetFrame(title: "New session", layout: .form, subtitle: "Pick a template and a project, then start.") {
            Text("Template")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
            Box {
                TemplateRow(program: .terminal, title: "Terminal", detail: "A plain shell · always available", icon: .terminal, selection: $program)
                TemplateRow(program: .claudeCode, title: "Claude Code", detail: "Starts empty · always available", icon: .squareTerminal, selection: $program)
            }

            LabeledRow(label: "Project") {
                ProjectField(projects: model.snapshot.projects, selection: $project)
            }
        } buttons: {
            CancelButton()
            MainButton(title: "Start session", isDisabled: project == nil || !model.isConnected) {
                if let project {
                    model.startSession(in: project, program: program)
                }
                dismiss()
            }
        }
        .onAppear {
            project = project ?? model.selectedSession?.project ?? model.snapshot.projects.first?.id
        }
    }
}

private struct TemplateRow: View {
    let program: SessionProgram
    let title: String
    let detail: String
    let icon: ImageResource
    @Binding var selection: SessionProgram

    var body: some View {
        HStack(spacing: 10) {
            Icon(icon, size: 13)
                .foregroundStyle(Palette.accent)
                .frame(width: 22, height: 22)
                .background(Palette.selectedRow, in: RoundedRectangle(cornerRadius: 6))
            Text(title)
                .font(.system(size: 13, weight: .medium))
            Text(detail)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            Spacer()
            if selection == program {
                Icon(.check, size: 14)
                    .foregroundStyle(Palette.accent)
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 34)
        .background(selection == program ? Palette.selectedRow : .clear, in: RoundedRectangle(cornerRadius: 6))
        .contentShape(Rectangle())
        .onTapGesture { selection = program }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selection == program ? [.isButton, .isSelected] : .isButton)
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
                        Image.icon(Self.icon(of: project), size: 13)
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
        project.isHomeFolder ? .house : .folder
    }
}

// MARK: - Add project

// A project is a folder on the Mac with Haven. Haven gives the folders, because Portal can run on a
// different device. A click chooses a folder. A double click opens it.
struct AddProjectSheet: View {
    @Environment(PortalModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var listing: LinkFolders?
    @State private var chosen: String?
    @State private var name = ""
    @State private var nameIsFromTheFolder = true
    @State private var failure: String?

    private var folder: String? {
        guard let listing else {
            return nil
        }
        return chosen.map { join(listing.path, $0) } ?? listing.path
    }

    var body: some View {
        SheetFrame(title: "Add project", layout: .form, subtitle: "Choose a folder on \(model.havenName), then give the project a name.") {
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Button {
                        if let listing {
                            open(parent(of: listing.path))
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
                                    projectName: model.snapshot.projects.first { $0.folder == join(listing.path, child) }?.name,
                                    isChosen: chosen == child
                                )
                                .onTapGesture(count: 2) { open(join(listing.path, child)) }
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

    // The name of the chosen folder. The home folder has its own project already. The top folder
    // of the Mac has no name.
    private var suggestedName: String {
        guard let folder, folder != listing?.home, folder != "/" else {
            return ""
        }
        return URL(filePath: folder).lastPathComponent
    }

    private func choose(_ child: String) {
        chosen = child
        if nameIsFromTheFolder {
            name = suggestedName
        }
    }

    private func open(_ path: String?) {
        Task {
            do {
                let opened = try await model.connection.folders(in: path)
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

    private func parent(of path: String) -> String {
        let parent = URL(filePath: path).deletingLastPathComponent().path(percentEncoded: false)
        return parent.count > 1 && parent.hasSuffix("/") ? String(parent.dropLast()) : parent
    }

    private func join(_ folder: String, _ child: String) -> String {
        folder == "/" ? "/\(child)" : "\(folder)/\(child)"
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

    private var parts: [(name: String, path: String)] {
        let isInHome = listing.path == listing.home || listing.path.hasPrefix(listing.home + "/")
        let start = isInHome ? listing.home : "/"
        var result = [(name: isInHome ? "Home folder" : "Mac", path: start)]
        var path = start
        for component in listing.path.dropFirst(start.count).split(separator: "/") {
            path = path == "/" ? "/\(component)" : "\(path)/\(component)"
            result.append((String(component), path))
        }
        return result
    }

    var body: some View {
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
            HStack(spacing: 8) {
                Toggle("Allow the session to change its name", isOn: $programCanChangeTheName)
                    .toggleStyle(PortalSwitchStyle())
                Text("Allow the session to change its name")
            }
            Hint(text: "When this is on, the session can set its own name. Turn it off to keep the name you chose.")
                .padding(.leading, 34)
        } buttons: {
            CancelButton()
            MainButton(title: "Rename", isDisabled: !programCanChangeTheName && name.trimmingCharacters(in: .whitespaces).isEmpty) {
                model.rename(session, to: name, programCanChangeTheName: programCanChangeTheName)
                dismiss()
            }
        }
    }
}

// MARK: - Questions

struct RemoveProjectSheet: View {
    @Environment(PortalModel.self) private var model
    let project: Project

    private var message: String {
        let keep = "The folder and its files stay on \(model.havenName)."
        let count = model.runningSessions(of: project).count
        switch count {
        case 0: return "The project is removed from every device. \(keep)"
        case 1: return "This ends the project's session. The project and its session are removed from every device. \(keep)"
        default: return "This ends the project's \(count) sessions. The project and its sessions are removed from every device. \(keep)"
        }
    }

    var body: some View {
        SheetFrame(title: "Remove \(project.name)?", layout: .question, subtitle: message) {
            EmptyView()
        } buttons: {
            CancelButton()
            MainButton(title: "Remove", isDestructive: true) {
                model.confirmRemoval(of: project)
            }
        }
    }
}

struct EndActiveSessionsSheet: View {
    @Environment(PortalModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let project: Project
    let sessions: [SessionSummary]

    private var message: String {
        sessions.count == 1
            ? "This session ends right away, and any unfinished task stops. Changes it already made to files stay in the folder."
            : "These sessions end right away, and any unfinished task stops. Changes the sessions already made to files stay in the folder."
    }

    var body: some View {
        SheetFrame(
            title: sessions.count == 1 ? "1 session is still active" : "\(sessions.count) sessions are still active",
            layout: .question,
            subtitle: message
        ) {
            Box {
                ForEach(sessions) { session in
                    HStack(spacing: 10) {
                        StateIcon(session: session)
                        Text(session.displayName)
                            .font(.system(size: 13, weight: .medium))
                        Spacer()
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 30)
                }
            }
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
