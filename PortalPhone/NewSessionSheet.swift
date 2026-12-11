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
    @Environment(\.isOnItsSide) private var isOnItsSide
    @Environment(\.sideSafeArea) private var sideSafeArea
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

    private var hasAProjectToStartIn: Bool {
        chosenProject != nil && portal?.isConnected == true
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                if isOnItsSide {
                    // The design for an iPhone on its side: the template at the left and the
                    // project at the right. Its side padding counts from the edge of the screen.
                    HStack(alignment: .top, spacing: 24) {
                        VStack(spacing: 14) {
                            if model.havens.count > 1 {
                                havenField
                            }
                            templateStep
                        }
                        .frame(maxWidth: .infinity)
                        VStack(spacing: 14) {
                            projectStep
                            failureHint
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .padding(.horizontal, SideLayout.contentPadding(for: sideSafeArea))
                    .padding(.top, 4)
                    .padding(.bottom, 16)
                } else {
                    VStack(spacing: 14) {
                        if model.havens.count > 1 {
                            havenField
                        }
                        templateStep
                        projectStep
                        failureHint
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 16)
                }
            }
            .background(Palette.listBackground)
            .safeAreaInset(edge: .bottom) {
                if !isOnItsSide {
                    MainButton(title: "Start session", icon: .play, action: start)
                        .disabled(!hasAProjectToStartIn || isStarting)
                        .opacity(hasAProjectToStartIn ? 1 : 0.4)
                        .padding(.horizontal, 16)
                        .padding(.top, 8)
                        .padding(.bottom, 24)
                        .background(Palette.listBackground)
                }
            }
            // The design measures the room below the button from the bottom of the screen. It
            // measures the side padding of an iPhone on its side from the left and the right edge.
            .ignoresSafeArea(.container, edges: [.bottom, .horizontal])
            #if DEBUG
            .task {
                if let chosen = portal?.snapshot.projects.first(where: { $0.name == DebugLaunch.projectName }) {
                    project = chosen.id
                }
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
                // On an iPhone on its side, the design has the start button in the bar. The
                // screen is too low for a button below the two columns.
                if isOnItsSide {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(action: start) {
                            HStack(spacing: 6) {
                                Icon(.play, size: 14)
                                Text("Start")
                                    .font(.system(size: 16, weight: .semibold))
                            }
                            // The text colors of the design also reach the label of this button.
                            .foregroundStyle(.white)
                        }
                        .buttonStyle(.glassProminent)
                        .tint(Palette.primaryButton)
                        .disabled(!hasAProjectToStartIn || isStarting)
                        .accessibilityLabel("Start session")
                    }
                }
            }
        }
        .tint(Palette.accent)
        .designTextColors()
        .presentationDragIndicator(.visible)
    }

    private var templateStep: some View {
        step(1, "Template") {
            TemplateOption(icon: .terminal, title: "Terminal", detail: "A plain shell · always available", isChosen: program == .terminal) {
                program = .terminal
            }
            RowSeparator(inset: 62)
            TemplateOption(icon: .squareTerminal, title: "Claude Code", detail: "Starts empty · always available", isChosen: program == .claudeCode) {
                program = .claudeCode
            }
        }
    }

    private var projectStep: some View {
        step(2, "Project") {
            let projects = portal?.snapshot.projects ?? []
            ForEach(projects) { option in
                if option.id != projects.first?.id {
                    RowSeparator(inset: 62)
                }
                TemplateOption(
                    icon: option.isHomeFolder ? .house : .folder,
                    title: option.name,
                    detail: portal?.shortPath(of: option.folder) ?? option.folder,
                    isChosen: option.id == chosenProject
                ) {
                    project = option.id
                }
            }
        }
    }

    @ViewBuilder private var failureHint: some View {
        if let failure {
            GroupHint(text: failure, color: Palette.redText)
                .padding(.horizontal, 4)
        }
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
                Icon(.monitor, size: 17)
                    .foregroundStyle(Palette.secondaryLabel)
                Text("Haven")
                    .font(.system(size: 16))
                    .foregroundStyle(Palette.label)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(chosenHavenName)
                    .font(.system(size: 16))
                    .foregroundStyle(Palette.secondaryLabel)
                    .lineLimit(1)
                Icon(.chevronsUpDown, size: 14)
                    .foregroundStyle(Palette.tertiaryLabel)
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
    let icon: ImageResource
    let title: String
    let detail: String
    let isChosen: Bool
    let choose: () -> Void

    var body: some View {
        Button(action: choose) {
            HStack(spacing: 12) {
                Icon(icon, size: 18)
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
                    Icon(.check, size: 18)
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
