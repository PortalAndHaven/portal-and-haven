import HavenClient
import HavenLink
import HavenWire
import SwiftUI

// The frame of each sheet in the designs: a title, a line below it, the content and the buttons.
private struct SheetFrame<Content: View, Buttons: View>: View {
    let title: String
    var subtitle: String?
    @ViewBuilder let content: Content
    @ViewBuilder let buttons: Buttons

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 15, weight: .semibold))
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            content
            HStack(spacing: 8) {
                Spacer()
                buttons
            }
        }
        .padding(20)
        .frame(width: 480)
    }
}

private struct CancelButton: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Button("Cancel") { dismiss() }
            .keyboardShortcut(.cancelAction)
            .controlSize(.large)
            .tint(.primary)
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
            .buttonStyle(.borderedProminent)
            .tint(isDestructive ? Palette.error : Palette.primaryButton)
            .controlSize(.large)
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
        .background(Palette.box, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Palette.boxBorder))
    }
}

// A label on the left and its control on the right.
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
        SheetFrame(title: "New session", subtitle: "Pick a template and a project. Then start.") {
            VStack(alignment: .leading, spacing: 6) {
                Text("Template")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                Box {
                    TemplateRow(program: .terminal, title: "Terminal", detail: "A plain shell · always available", symbol: "apple.terminal", selection: $program)
                    TemplateRow(program: .claudeCode, title: "Claude Code", detail: "Starts empty · always available", symbol: "sparkle", selection: $program)
                }
            }

            LabeledRow(label: "Project") {
                Picker("Project", selection: $project) {
                    ForEach(model.snapshot.projects) { project in
                        Label(project.name, systemImage: project.isHomeFolder ? "house" : "folder")
                            .tag(UUID?.some(project.id))
                    }
                }
                .labelsHidden()
                .tint(.primary)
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
    let symbol: String
    @Binding var selection: SessionProgram

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 11))
                .foregroundStyle(Palette.accent)
                .frame(width: 22, height: 22)
                .background(Palette.accent.opacity(0.15), in: RoundedRectangle(cornerRadius: 5))
            Text(title)
                .font(.system(size: 13, weight: .semibold))
            Text(detail)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            Spacer()
            if selection == program {
                Image(systemName: "checkmark")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Palette.accent)
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 34)
        .background(selection == program ? Palette.selectedRow : .clear, in: RoundedRectangle(cornerRadius: 6))
        .contentShape(Rectangle())
        .onTapGesture { selection = program }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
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
        SheetFrame(title: "Add project", subtitle: "Choose a folder on \(model.havenName). Then give the project a name.") {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Button {
                        if let listing {
                            open(parent(of: listing.path))
                        }
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 10, weight: .semibold))
                            .frame(width: 22, height: 22)
                            .background(Palette.neutralFill, in: RoundedRectangle(cornerRadius: 5))
                    }
                    .buttonStyle(.plain)
                    .disabled(listing?.path == "/")
                    .help("Up")

                    if let listing {
                        Breadcrumb(listing: listing) { open($0) }
                    }
                    Spacer()
                }
                .padding(8)

                Divider()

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
                            Text(failure).foregroundStyle(Palette.errorText).padding()
                        } else {
                            ProgressView().padding()
                        }
                    }
                    .padding(4)
                }
                .frame(height: 200)
            }
            .background(Palette.box, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Palette.boxBorder))

            VStack(alignment: .leading, spacing: 4) {
                LabeledRow(label: "Name") {
                    TextField("Name", text: $name)
                        .labelsHidden()
                        .onChange(of: name) { _, newName in
                            nameIsFromTheFolder = newName.isEmpty || newName == suggestedName
                        }
                }
                Hint(text: "Portal shows this name on each device.", indented: true)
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

    // The name of the chosen folder. The home folder has its own project already.
    private var suggestedName: String {
        guard let folder, folder != listing?.home else {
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
            Image(systemName: "folder")
                .font(.system(size: 12))
                .foregroundStyle(Palette.accent)
            Text(name)
                .font(.system(size: 13, weight: isChosen ? .semibold : .regular))
                .lineLimit(1)
            Spacer()
            if let projectName {
                Text(projectName)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Palette.neutralFill, in: RoundedRectangle(cornerRadius: 4))
            }
            Image(systemName: "chevron.right")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 8)
        .frame(height: 30)
        .background(isChosen ? Palette.neutralFill : .clear, in: RoundedRectangle(cornerRadius: 6))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}

// The path of the open folder. Each part opens that folder.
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
            Image(systemName: "house")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            ForEach(Array(parts.enumerated()), id: \.offset) { index, part in
                if index > 0 {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 8, weight: .semibold))
                        .foregroundStyle(.tertiary)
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
        SheetFrame(title: "Rename project") {
            Label(model.shortPath(of: project.folder), systemImage: "folder")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .padding(.top, -10)
            VStack(alignment: .leading, spacing: 6) {
                TextField("Name", text: $name)
                    .labelsHidden()
                Hint(text: "Portal shows this name on each device. The folder keeps its name.")
            }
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
        SheetFrame(title: "Rename session") {
            TextField("Name", text: $name)
                .labelsHidden()
                .onChange(of: name) {
                    programCanChangeTheName = false
                }
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Toggle("Allow the session to change its name", isOn: $programCanChangeTheName)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .tint(Palette.primaryButton)
                    Text("Allow the session to change its name")
                }
                Hint(text: "The session can set its own name. Turn this off to keep your own name.")
                    .padding(.leading, 42)
            }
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
        case 0: return "The project is then gone on each device. \(keep)"
        case 1: return "Haven ends the session of this project. The project and its session are then gone on each device. \(keep)"
        default: return "Haven ends the \(count) sessions of this project. The project and its sessions are then gone on each device. \(keep)"
        }
    }

    var body: some View {
        SheetFrame(title: "Remove \(project.name)?", subtitle: message) {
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

    var body: some View {
        SheetFrame(
            title: sessions.count == 1 ? "1 session is still active" : "\(sessions.count) sessions are still active",
            subtitle: "Haven ends these sessions now. A task that is not finished stops. The changes that the sessions made to the files stay in the folder."
        ) {
            Box {
                ForEach(sessions) { session in
                    HStack(spacing: 8) {
                        StateIcon(session: session)
                        Text(session.displayName)
                            .font(.system(size: 13))
                        Spacer()
                    }
                    .padding(.horizontal, 8)
                    .frame(height: 28)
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
            subtitle: "Haven ends this session now. A task that is not finished stops. The changes that the session made to the files stay in the folder."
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
