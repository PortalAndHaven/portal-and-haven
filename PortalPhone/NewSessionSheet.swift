import HavenClient
import HavenCore
import HavenLink
import HavenWire
import SwiftUI

// The screens that "New session" can show after its first screen.
enum TemplateRoute: Hashable {
    case templates
    case template(UUID)
    case newTemplate
}

// The requests about a template of one sheet. A request that fails shows its reason in the
// sheet, because the screen that asked can be gone by then.
@Observable
final class TemplateRequests {
    var problem: String?

    func run(_ work: @escaping () async throws -> Void) {
        Task {
            do {
                try await work()
            } catch {
                problem = error.localizedDescription
            }
        }
    }
}

// The sheet "New session": a template, a project, the values of the template, and then the
// start. A template with variables asks for each value and shows the text that Haven types.
struct NewSessionSheet: View {
    // The size of a new session until its terminal reports the size of the screen.
    private static let firstSize = TerminalSize(columns: 60, rows: 30)

    @Environment(PhoneModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.isOnItsSide) private var isOnItsSide
    @Environment(\.sideSafeArea) private var sideSafeArea
    let started: (SessionRoute) -> Void

    @State private var haven: UUID
    @State private var chosen = StartTemplate.claudeCode.id
    @State private var project: UUID?
    @State private var group: UUID?
    @State private var values: [Int: String] = [:]
    @State private var isStarting = false
    @State private var failure: String?
    @State private var path: [TemplateRoute] = []
    @State private var requests = TemplateRequests()
    @State private var keyboardIsOpen = false
    @FocusState private var fieldWithFocus: Int?

    init(request: NewSessionRequest, started: @escaping (SessionRoute) -> Void) {
        self.started = started
        _haven = State(initialValue: request.haven)
        _project = State(initialValue: request.project)
        _group = State(initialValue: request.group)
    }

    // The groups of the chosen project, in the order of the lists. A group of a different project
    // does not count.
    private var groups: [ProjectGroup] {
        chosenProject.flatMap { portal?.snapshot.groups(of: $0) } ?? []
    }

    private var chosenGroup: UUID? {
        groups.contains { $0.id == group } ? group : nil
    }

    private var portal: PortalModel? {
        model.portals[haven]
    }

    private var templates: [StartTemplate] {
        StartTemplate.all(with: portal?.templates)
    }

    // A template can go away while the sheet is open, on this iPhone or on a different device.
    private var template: StartTemplate {
        templates.first { $0.id == chosen } ?? .claudeCode
    }

    private var chosenProject: UUID? {
        let projects = portal?.snapshot.projects ?? []
        return projects.contains { $0.id == project } ? project : projects.first?.id
    }

    private var canStart: Bool {
        chosenProject != nil && portal?.isConnected == true && template.accepts(values) && !isStarting
    }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollViewReader { scroll in
                ScrollView {
                    steps
                }
                .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidShowNotification)) { _ in
                    keyboardIsOpen = true
                    showTheTextToSend(in: scroll)
                }
                .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidHideNotification)) { _ in
                    keyboardIsOpen = false
                }
                .onChange(of: fieldWithFocus) {
                    showTheTextToSend(in: scroll)
                }
                .onChange(of: values) {
                    showTheTextToSend(in: scroll)
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Palette.listBackground)
            .safeAreaInset(edge: .bottom) {
                if !isOnItsSide {
                    MainButton(title: "Start session", icon: .play, action: start)
                        .disabled(!canStart)
                        .opacity(canStart || isStarting ? 1 : 0.4)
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
                if let start = templates.first(where: { $0.title == DebugLaunch.templateName }) {
                    choose(start)
                    values.merge(DebugLaunch.templateValues) { $1 }
                }
                if let route = DebugLaunch.templateRoute(in: portal?.templates) {
                    path = route
                }
                if let template = DebugLaunch.templateToStart {
                    chosen = template == "claude" ? StartTemplate.claudeCode.id : StartTemplate.terminal.id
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
                        .disabled(!canStart)
                        .accessibilityLabel("Start session")
                    }
                }
                if let number = numberWithFocus {
                    ToolbarItemGroup(placement: .keyboard) {
                        Spacer()
                        let next = field(after: number.number)
                        Button(next == nil ? "Done" : "Next") {
                            fieldWithFocus = next
                        }
                        .fontWeight(.semibold)
                    }
                }
            }
            .navigationDestination(for: TemplateRoute.self) { route in
                switch route {
                case .templates:
                    TemplatesScreen(haven: haven)
                case .template(let id):
                    TemplateScreen(haven: haven, template: portal?.snapshot.template(id), isNew: false)
                case .newTemplate:
                    TemplateScreen(haven: haven, template: nil, isNew: true)
                }
            }
        }
        .environment(requests)
        .tint(Palette.accent)
        .designTextColors()
        .sheetSize(onTheIPad: CGSize(width: 560, height: 800))
        .textColorInTheAlerts()
        .alert("That didn't work", isPresented: hasProblem) {
            Button("OK") {}
        } message: {
            Text(requests.problem ?? "")
        }
        // The template can change on a different device while the sheet is open. A value of a
        // variable that is gone, or that its variable takes no more, does not stay.
        .onChange(of: template.variables) {
            values = template.valuesThatStillFit(values)
        }
        // Each Haven has its own templates.
        .onChange(of: haven) {
            choose(.claudeCode)
        }
    }

    private var hasProblem: Binding<Bool> {
        Binding(get: { requests.problem != nil }, set: { if !$0 { requests.problem = nil } })
    }

    private var templateStep: some View {
        VStack(spacing: 8) {
            StepHeader(number: 1, title: "Template", link: portal?.templates == nil ? nil : "Edit") {
                path = [.templates]
            }
            ListCard(radius: 14) {
                ForEach(templates) { option in
                    if option.id != templates.first?.id {
                        RowSeparator(inset: 62)
                    }
                    TemplateOption(icon: option.icon, title: option.title, detail: option.detail, isChosen: option.id == template.id) {
                        choose(option)
                    }
                }
            }
        }
    }

    private var projectStep: some View {
        VStack(spacing: 8) {
            StepHeader(number: 2, title: "Project")
            ListCard(radius: 14) {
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
            if portal?.knowsGroups == true {
                groupField
            }
        }
    }

    // The row "Group" of the drawing "New Session · iPhone": "No group" or a group of the project.
    private var groupField: some View {
        Steady(for: MenuChoice(options: groups.map(MenuOption.init), chosen: chosenGroup)) { choice in
            Menu {
                Picker("Group", selection: Binding(get: { choice.chosen }, set: { group = $0 })) {
                    Text("No group").tag(UUID?.none)
                    ForEach(choice.options) { option in
                        Text(option.name).tag(UUID?.some(option.id))
                    }
                }
            } label: {
                HStack(spacing: 10) {
                    Icon(.layers, size: 18)
                        .foregroundStyle(Palette.secondaryLabel)
                    Text("Group")
                        .font(.system(size: 17))
                        .foregroundStyle(Palette.label)
                    Text(choice.chosenOption?.name ?? "No group")
                        .font(.system(size: 17))
                        .foregroundStyle(Palette.secondaryLabel)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                    Icon(.chevronsUpDown, size: 14)
                        .foregroundStyle(Palette.tertiaryLabel)
                }
                .padding(.horizontal, 16)
                .frame(height: 50)
                .background(Palette.listCard, in: RoundedRectangle(cornerRadius: 14))
            }
        }
        .accessibilityLabel("Group")
    }

    // The fields for the values of the template, and the text that Haven types. A template
    // with one variable has the question of that variable as the title of the step. A template
    // without a variable has no such step: its text is always the same.
    @ViewBuilder private var valuesStep: some View {
        if let title = template.valuesTitle {
            VStack(spacing: 8) {
                StepHeader(number: 3, title: title)
                ForEach(template.variables) { variable in
                    if template.variables.count > 1 {
                        GroupLabel(text: variable.question)
                    }
                    ValueField(variable: variable, value: value(of: variable), hasFocus: $fieldWithFocus, next: field(after: variable.number))
                }
                if let text = template.text(with: values) {
                    SendPreview(text: text)
                        .id(Self.textToSendID)
                }
            }
        }
    }

    @ViewBuilder private var steps: some View {
        if isOnItsSide {
            // The design for an iPhone on its side: the template at the left and the
            // project at the right. Its side padding counts from the edge of the screen.
            HStack(alignment: .top, spacing: 24) {
                VStack(spacing: 14) {
                    if model.ownHavens.count > 1 {
                        HavenField(haven: $haven)
                    }
                    templateStep
                }
                .frame(maxWidth: .infinity)
                VStack(spacing: 14) {
                    projectStep
                    valuesStep
                    failureHint
                }
                .frame(maxWidth: .infinity)
            }
            .padding(.horizontal, SideLayout.contentPadding(for: sideSafeArea))
            .padding(.top, 4)
            .padding(.bottom, 16)
        } else {
            VStack(spacing: 14) {
                if model.ownHavens.count > 1 {
                    HavenField(haven: $haven)
                }
                templateStep
                projectStep
                valuesStep
                failureHint
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 16)
        }
    }

    private static let textToSendID = "text-to-send"

    // iOS moves the field with the keyboard into view, and not the text below it. The user
    // must see the text that Haven sends while they type a value. With more than one field
    // below the field with the keyboard, that text is too far away: the field then stays where
    // iOS put it.
    private func showTheTextToSend(in scroll: ScrollViewProxy) {
        guard keyboardIsOpen, let place = template.variables.firstIndex(where: { $0.number == fieldWithFocus }) else {
            return
        }
        guard template.variables.count - place <= 2 else {
            return
        }
        withAnimation(.snappy(duration: 0.2)) {
            scroll.scrollTo(Self.textToSendID, anchor: .bottom)
        }
    }

    @ViewBuilder private var failureHint: some View {
        if let failure {
            GroupHint(text: failure, color: Palette.redText)
                .padding(.horizontal, 4)
        }
    }

    // The fixed project and group of a template are chosen at once. The user can still choose a
    // different one.
    private func choose(_ option: StartTemplate) {
        chosen = option.id
        values = option.firstValues
        if let fixed = option.template?.project, let fixedProject = portal?.snapshot.project(fixed) {
            project = fixed
            group = fixedProject.group(option.template?.group)?.id
        }
    }

    private func value(of variable: TemplateVariable) -> Binding<String> {
        Binding(get: { values[variable.number] ?? "" }, set: { values[variable.number] = $0 })
    }

    // The next variable with a field for the keyboard. A choice has no such field.
    private func field(after number: Int) -> Int? {
        template.variables.first { $0.number > number && !$0.asksForAChoice }?.number
    }

    // The keyboard for a number has no key that goes to the next field or that closes it.
    private var numberWithFocus: TemplateVariable? {
        template.variables.first { $0.number == fieldWithFocus && $0.kind == .number && !$0.asksForAChoice }
    }

    private func start() {
        guard let portal, let project = chosenProject, template.accepts(values) else {
            return
        }
        let haven = haven
        let program = template.program
        let tool = template.tool
        let text = template.text(with: values)
        let size = portal.lastTerminalSize ?? Self.firstSize
        // A Haven of before the groups ignores the group and starts the session in the project.
        let group = portal.knowsGroups ? chosenGroup : nil
        isStarting = true
        failure = nil
        fieldWithFocus = nil
        Task {
            do {
                let session = try await portal.connection.startSession(in: project, group: group, program: program, tool: tool, size: size, text: text)
                isStarting = false
                dismiss()
                if let session {
                    portal.expand(project, group: group)
                    model.collapsedHavens.remove(haven)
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
struct TemplateOption: View {
    let icon: ImageResource
    let title: String
    let detail: String
    let isChosen: Bool
    let choose: () -> Void

    var body: some View {
        Button(action: choose) {
            HStack(spacing: 12) {
                TemplateIconBox(icon: icon)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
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

// The icon of a template or of a project in its purple box.
struct TemplateIconBox: View {
    let icon: ImageResource

    var body: some View {
        Icon(icon, size: 18)
            .foregroundStyle(Palette.accent)
            .frame(width: 36, height: 36)
            .background(Palette.selectedRow, in: RoundedRectangle(cornerRadius: 10))
    }
}

// The field for one value of a template. A number has the keyboard with digits. A choice with
// a few choices is a row of segments, as in the designs. More choices are in a menu.
private struct ValueField: View {
    private static let mostSegments = 3

    private struct Choice: Equatable {
        let variable: TemplateVariable
        let value: String
    }

    let variable: TemplateVariable
    @Binding var value: String
    var hasFocus: FocusState<Int?>.Binding
    // The variable whose field gets the keyboard after this one. Nil for the last field.
    let next: Int?

    var body: some View {
        if !variable.asksForAChoice {
            TextField(variable.question, text: $value)
                .font(.system(size: 17))
                .keyboardType(variable.kind == .number ? .numberPad : .default)
                .focused(hasFocus, equals: variable.number)
                .submitLabel(next == nil ? .done : .next)
                .onSubmit {
                    hasFocus.wrappedValue = next
                }
                .padding(.horizontal, 14)
                .frame(height: 46)
                .background(Palette.listCard, in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(hasFocus.wrappedValue == variable.number ? Palette.accent : .clear, lineWidth: 2))
                .onChange(of: value) { _, typed in
                    if variable.kind == .number {
                        value = typed.filter { $0.isASCII && $0.isNumber }
                    }
                }
        } else if variable.choices.count <= Self.mostSegments {
            PhoneSegments(name: variable.question, options: variable.choices, selection: $value)
        } else {
            Steady(for: Choice(variable: variable, value: value)) { choice in
                Menu {
                    Picker(choice.variable.question, selection: $value) {
                        ForEach(choice.variable.choices, id: \.self) { option in
                            Text(option).tag(option)
                        }
                    }
                } label: {
                    HStack(spacing: 10) {
                        Text(choice.value)
                            .font(.system(size: 17))
                            .foregroundStyle(Palette.label)
                            .lineLimit(1)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Icon(.chevronsUpDown, size: 14)
                            .foregroundStyle(Palette.tertiaryLabel)
                    }
                    .padding(.horizontal, 14)
                    .frame(height: 46)
                    .background(Palette.listCard, in: RoundedRectangle(cornerRadius: 12))
                    .contentShape(Rectangle())
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(variable.question)
            .accessibilityValue(value)
        }
    }
}

// The text that Haven types at the start of the session, below the fields.
private struct SendPreview: View {
    let text: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("Sends")
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
            Text(text)
                .font(.system(size: 13, weight: .medium, design: .monospaced))
                .lineSpacing(2)
                .lineLimit(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 4)
        .padding(.top, 4)
        .accessibilityElement(children: .combine)
    }
}
