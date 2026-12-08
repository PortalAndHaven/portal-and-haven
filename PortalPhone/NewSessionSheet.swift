import HavenClient
import HavenCore
import HavenLink
import HavenWire
import SwiftUI

// The sheet "New session": a template, a project, and then the start. Phase 2 has the two
// templates that are always available. The templates of the user come in phase 3.
struct NewSessionSheet: View {
    // The size of a new session until its terminal reports the size of the screen.
    private static let firstSize = TerminalSize(columns: 60, rows: 30)

    @Environment(PhoneModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let started: (SessionRoute) -> Void

    @State private var haven: UUID
    @State private var program = SessionProgram.claudeCode
    @State private var project: UUID?
    @State private var isStarting = false
    @State private var failure: String?

    init(request: NewSessionRequest, started: @escaping (SessionRoute) -> Void) {
        self.started = started
        _haven = State(initialValue: request.haven)
        _project = State(initialValue: request.project)
    }

    private var portal: PortalModel? {
        model.portals[haven]
    }

    private var chosenHavenName: String {
        model.havens.first { $0.id == haven }?.name ?? ""
    }

    private var chosenProject: UUID? {
        let projects = portal?.snapshot.projects ?? []
        return projects.contains { $0.id == project } ? project : projects.first?.id
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    if model.havens.count > 1 {
                        havenField
                    }
                    step(1, "Template") {
                        TemplateOption(symbol: "apple.terminal", title: "Terminal", detail: "A plain shell · always available", isChosen: program == .terminal) {
                            program = .terminal
                        }
                        RowSeparator(inset: 62)
                        TemplateOption(symbol: "sparkle", title: "Claude Code", detail: "Starts empty · always available", isChosen: program == .claudeCode) {
                            program = .claudeCode
                        }
                    }
                    step(2, "Project") {
                        let projects = portal?.snapshot.projects ?? []
                        ForEach(projects) { option in
                            if option.id != projects.first?.id {
                                RowSeparator(inset: 62)
                            }
                            TemplateOption(
                                symbol: option.isHomeFolder ? "house" : "folder",
                                title: option.name,
                                detail: portal?.shortPath(of: option.folder) ?? option.folder,
                                isChosen: option.id == chosenProject
                            ) {
                                project = option.id
                            }
                        }
                    }
                    if let failure {
                        GroupHint(text: failure, color: Palette.redText)
                            .padding(.horizontal, 4)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 16)
            }
            .background(Palette.listBackground)
            .safeAreaInset(edge: .bottom) {
                MainButton(title: "Start session", symbol: "play.fill", action: start)
                    .disabled(chosenProject == nil || portal?.isConnected != true || isStarting)
                    .opacity(chosenProject == nil || portal?.isConnected != true ? 0.4 : 1)
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 24)
                    .background(Palette.listBackground)
            }
            // The design measures the room below the button from the bottom of the screen.
            .ignoresSafeArea(.container, edges: .bottom)
            #if DEBUG
            .task {
                if let template = DebugLaunch.templateToStart {
                    program = template == "claude" ? .claudeCode : .terminal
                    start()
                }
            }
            #endif
            .navigationTitle("New session")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .tint(Palette.accent)
        .designTextColors()
        .presentationDragIndicator(.visible)
    }

    // The field "Haven" of the design. Its menu is the menu of iOS. A Haven without a connection
    // is in the menu, but the user cannot choose it.
    private var havenField: some View {
        Menu {
            ForEach(model.havens) { option in
                let isReachable = model.portals[option.id]?.isConnected == true
                Toggle(isOn: isChosen(option.id)) {
                    Text(option.name)
                    if !isReachable {
                        Text("Not reachable")
                    }
                }
                .disabled(!isReachable)
            }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "desktopcomputer")
                    .font(.system(size: 14))
                    .foregroundStyle(Palette.secondaryLabel)
                    .frame(width: 17, height: 17)
                Text("Haven")
                    .font(.system(size: 16))
                    .foregroundStyle(Palette.label)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(chosenHavenName)
                    .font(.system(size: 16))
                    .foregroundStyle(Palette.secondaryLabel)
                    .lineLimit(1)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Palette.tertiaryLabel)
                    .frame(width: 14, height: 14)
            }
            .padding(.horizontal, 14)
            .frame(height: 46)
            .background(Palette.listCard, in: RoundedRectangle(cornerRadius: 12))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Haven")
        .accessibilityValue(chosenHavenName)
    }

    private func isChosen(_ option: UUID) -> Binding<Bool> {
        Binding(
            get: { haven == option },
            set: { isOn in
                if isOn {
                    haven = option
                }
            }
        )
    }

    private func step(_ number: Int, _ title: String, @ViewBuilder options: () -> some View) -> some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Text("\(number)")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(Palette.accent)
                    .frame(width: 22, height: 22)
                    .background(Palette.selectedRow, in: Circle())
                Text(title)
                    .font(.system(size: 15, weight: .semibold))
                Spacer()
            }
            .padding(.horizontal, 4)
            ListCard(radius: 14, content: options)
        }
    }

    private func start() {
        guard let portal, let project = chosenProject else {
            return
        }
        let haven = haven
        let program = program
        let size = portal.lastTerminalSize ?? Self.firstSize
        isStarting = true
        failure = nil
        Task {
            do {
                let session = try await portal.connection.startSession(in: project, program: program, size: size)
                isStarting = false
                dismiss()
                if let session {
                    portal.collapsedProjects.remove(project)
                    started(SessionRoute(haven: haven, session: session))
                }
            } catch {
                isStarting = false
                failure = error.localizedDescription
            }
        }
    }
}

// One row of a step: a template or a project.
private struct TemplateOption: View {
    let symbol: String
    let title: String
    let detail: String
    let isChosen: Bool
    let choose: () -> Void

    var body: some View {
        Button(action: choose) {
            HStack(spacing: 12) {
                Image(systemName: symbol)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Palette.accent)
                    .frame(width: 36, height: 36)
                    .background(Palette.selectedRow, in: RoundedRectangle(cornerRadius: 10))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.primary)
                    Text(detail)
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if isChosen {
                    Image(systemName: "checkmark")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Palette.accent)
                }
            }
            .padding(.vertical, 9)
            .padding(.horizontal, 14)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}
