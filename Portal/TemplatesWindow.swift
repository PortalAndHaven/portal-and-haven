import AppKit
import HavenClient
import HavenLink
import SwiftUI

// The window "Templates" as in the designs: the list of the templates at the left, and the
// chosen template at the right. The window has no button to save. A change goes to Haven a
// moment after the user made it, as in a settings window of macOS.
struct TemplatesWindow: View {
    static let id = "templates"
    // The window that shows the templates now. Cmd+W closes it and ends no session.
    @MainActor static weak var window: NSWindow?

    private static let saveWait = Duration.milliseconds(400)

    @Environment(PortalModel.self) private var model
    @Environment(MacModel.self) private var mac
    @State private var selection: UUID?
    // The chosen template with the changes of the user.
    @State private var draft: Template?
    // The chosen template as this window sent it to Haven last, or as Haven gave it.
    @State private var sent: Template?
    @State private var toDelete: Template?
    // The templates that this window added and that Haven did not give back yet.
    @State private var added: Set<UUID> = []
    // The saves that Haven did not answer yet.
    @State private var openSaves = 0
    @State private var toldThatASaveFailed = false
    @State private var waitingSave: Task<Void, Never>?
    @State private var shownIn: NSWindow?
    @State private var problem: String?

    private var templates: [Template] {
        model.templates?.sorted ?? []
    }

    private var order: TemplateOrder {
        model.templates?.order ?? .byName
    }

    // True for the new template of this window while Haven did not get it.
    private var chosenIsNotOnHaven: Bool {
        draft != nil && sent == nil
    }

    // The rows of the list: the templates of Haven and the new template of this window. Haven
    // gets a new template only when it has a name. Until then its row is where the list puts
    // a template with the title of that row.
    private var rows: [Template] {
        guard let draft, added.contains(draft.id), !templates.contains(where: { $0.id == draft.id }) else {
            return templates
        }
        var shown = draft
        shown.name = TemplateListRow.title(of: draft)
        return HavenLink.TemplateList(templates: templates + [shown], order: order).sorted.map { $0.id == draft.id ? draft : $0 }
    }

    private var titleLine: some View {
        Rectangle()
            .fill(Palette.separator)
            .frame(height: 1)
    }

    private var listAndForm: some View {
        VStack(spacing: 0) {
            // Each Haven has its own templates. With more Havens the title names the Haven.
            WindowTitleBar(title: "Templates", detail: mac.hasMoreOwnHavens ? mac.slot(of: model).map(mac.name) : nil)
                .overlay(alignment: .bottom) {
                    titleLine
                }

            HStack(spacing: 0) {
                TemplateList(
                    tools: model.templates?.tools ?? [],
                    templates: rows,
                    order: order,
                    canChange: model.templates != nil,
                    selection: selection,
                    choose: choose,
                    add: add,
                    remove: askToDelete,
                    setOrder: setOrder,
                    move: move
                )
                .frame(width: 230)
                .background(Palette.sidebarBackground)
                .overlay(alignment: .trailing) {
                    Rectangle()
                        .fill(Palette.separator)
                        .frame(width: 1)
                }

                if let draft {
                    TemplateForm(template: binding(to: draft), tools: model.templates?.tools, projects: model.snapshot.projects, groupsInOrder: model.snapshot.groups(of:), isNew: chosenIsNotOnHaven, delete: askToDelete)
                        .id(draft.id)
                } else {
                    NoTemplates()
                }
            }
        }
    }

    var body: some View {
        Group {
            if mac.lock.isLocked {
                LockedWindow(title: "Templates", height: 580)
                    .overlay(alignment: .top) {
                        titleLine.padding(.top, 43)
                    }
            } else {
                listAndForm
            }
        }
        .frame(width: 760)
        .frame(minHeight: 540, alignment: .top)
        // The window follows its content only when the height of the content is fixed.
        .fixedSize(horizontal: false, vertical: true)
        .startsAtTheTopOfTheWindow()
        .background(Palette.windowBackground)
        .designTextColors()
        .background(WindowReader(window: $shownIn))
        .onChange(of: shownIn) {
            Self.window = shownIn
            TemplatesWindowKeyboard.shared.hasIt = shownIn?.isKeyWindow == true
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { note in
            TemplatesWindowKeyboard.shared.hasIt = shownIn != nil && note.object as? NSWindow === shownIn
        }
        .onAppear {
            followTheTemplates()
            #if DEBUG
            if let start = templates.first(where: { $0.name == DebugLaunch.templateName }) {
                choose(start.id)
            }
            if DebugLaunch.addsATemplate {
                add()
            }
            if DebugLaunch.asksToDeleteATemplate {
                askToDelete()
            }
            #endif
        }
        .onChange(of: templates) {
            followTheTemplates()
        }
        .onDisappear {
            if leaveTheChosenTemplate() {
                show(templates.first)
            }
            TemplatesWindowKeyboard.shared.hasIt = false
        }
        // A locked Portal shows no question and no message. They can name a template.
        .sheet(item: questionWhileOpen) { template in
            DeleteTemplateSheet(template: template) {
                delete(template)
            }
        }
        .alert("That didn't work", isPresented: hasProblem) {
            Button("OK") {}
        } message: {
            Text(problem ?? "")
        }
    }

    private var hasProblem: Binding<Bool> {
        Binding(get: { problem != nil && !mac.lock.isLocked }, set: { if !$0 { problem = nil } })
    }

    private var questionWhileOpen: Binding<Template?> {
        Binding(get: { mac.lock.isLocked ? nil : toDelete }, set: { toDelete = $0 })
    }

    // A request that fails shows its reason in this window, not in the main window.
    private func run(_ work: @escaping () async throws -> Void) {
        Task {
            do {
                try await work()
            } catch {
                problem = error.localizedDescription
            }
        }
    }

    private func binding(to template: Template) -> Binding<Template> {
        Binding(get: { draft ?? template }, set: { changed in
            draft = changed
            saveSoon()
        })
    }

    // MARK: - The chosen template

    // The list changed, on this Mac or on a different device. The chosen template follows a
    // change from a different device only while the user has no change of their own that
    // waits. A template that is gone gives its place to the first one.
    private func followTheTemplates() {
        guard let selection, let stored = templates.first(where: { $0.id == selection }) else {
            // Haven does not have a new template of this window yet. A list without it, after
            // a different change, is no reason to leave the new template.
            if let selection, added.contains(selection) {
                return
            }
            waitingSave?.cancel()
            show(templates.first)
            return
        }
        added.remove(selection)
        // Haven stores a template in its clean form, for example with no space after the name.
        // The field must keep that space while the user types the next word.
        if let draft, (try? draft.cleaned()) == stored {
            return
        }
        // The list can be the answer to an earlier save while a later save is still open. The
        // fields then keep what the user typed.
        if draft == sent, openSaves == 0 {
            show(stored)
        }
    }

    private func show(_ template: Template?) {
        selection = template?.id
        draft = template
        sent = template
    }

    private func choose(_ id: UUID) {
        guard id != selection else {
            return
        }
        leaveTheChosenTemplate()
        show(templates.first { $0.id == id })
    }

    // The changes of the chosen template go to Haven now. A new template with no name gets no
    // save, so Haven does not have it and its row goes away. True in that case.
    @discardableResult
    private func leaveTheChosenTemplate() -> Bool {
        saveNow()
        guard let draft, chosenIsNotOnHaven else {
            return false
        }
        added.remove(draft.id)
        return true
    }

    // The template below the given one in the list, or else the one above it.
    private func templateAfter(_ id: UUID) -> Template? {
        let index = rows.firstIndex { $0.id == id } ?? 0
        let left = templates.filter { $0.id != id }
        return left.indices.contains(index) ? left[index] : left.last
    }

    private func saveSoon() {
        waitingSave?.cancel()
        waitingSave = Task {
            try? await Task.sleep(for: Self.saveWait)
            if !Task.isCancelled {
                saveNow()
            }
        }
    }

    // A template needs a name. While the field of the name is empty, the template keeps the
    // name that it had. Its other changes still go to Haven. A new template has no such name,
    // so Haven gets it only when the user typed one.
    private func saveNow() {
        waitingSave?.cancel()
        guard let changed = draft?.withAName(or: sent?.name), changed != sent else {
            return
        }
        // A different device can delete the template while this window shows it. A save
        // would add it again.
        guard added.contains(changed.id) || templates.contains(where: { $0.id == changed.id }) else {
            return
        }
        let before = sent
        sent = changed
        send(changed, after: before)
    }

    // Sends the template to Haven. `before` is what Haven has when the save fails.
    private func send(_ template: Template, after before: Template?) {
        openSaves += 1
        Task {
            do {
                try await model.save(template)
                toldThatASaveFailed = false
            } catch {
                // The window saves after each pause of the user. Without a connection, one
                // message is enough until a save works again.
                if !toldThatASaveFailed {
                    problem = error.localizedDescription
                    toldThatASaveFailed = true
                }
                // Haven does not have this change. So the next save sends it again. A new
                // template keeps its row, with what the user typed.
                if sent == template {
                    sent = before
                }
            }
            openSaves -= 1
            followTheTemplates()
        }
    }

    // The question shows the name of the template. The field of the name can be empty. Haven
    // does not have a new template yet. So its row goes away with no question.
    private func askToDelete() {
        guard let draft else {
            return
        }
        guard !chosenIsNotOnHaven else {
            waitingSave?.cancel()
            let next = templateAfter(draft.id)
            added.remove(draft.id)
            show(next)
            return
        }
        toDelete = draft.withAName(or: sent?.name) ?? draft
    }

    // MARK: - The list

    // The new template is a row of this window only. Haven gets it when it has a name.
    private func add() {
        leaveTheChosenTemplate()
        let template = Template.new()
        added.insert(template.id)
        selection = template.id
        draft = template
        sent = nil
    }

    // The template below the deleted one takes its place, or else the one above it.
    private func delete(_ template: Template) {
        waitingSave?.cancel()
        let next = templateAfter(template.id)
        added.remove(template.id)
        show(next)
        run { [model] in
            try await model.removeTemplate(template.id)
        }
    }

    // A change of the sort sends no order of the templates. So Haven keeps the order that the
    // user set by hand before, also after a time with the sort by name.
    private func setOrder(_ order: TemplateOrder) {
        run { [model] in
            try await model.orderTemplates(order)
        }
    }

    // The list can have the row of a new template that Haven does not have.
    private func move(_ offsets: IndexSet, to position: Int) {
        var moved = rows.map(\.id)
        moved.move(fromOffsets: offsets, toOffset: position)
        moved.removeAll { id in !templates.contains { $0.id == id } }
        run { [model] in
            try await model.orderTemplates(.byHand, first: moved)
        }
    }
}

// Tells the menu bar when the window "Templates" has the keyboard. The item for Cmd+W then
// has the name of what the key does there: it closes the window and ends no session.
@MainActor
@Observable
final class TemplatesWindowKeyboard {
    static let shared = TemplatesWindowKeyboard()

    var hasIt = false
}

// MARK: - The list

private struct TemplateList: View {
    // The AI tools that the user turned on in the Haven app.
    let tools: [AITool]
    let templates: [Template]
    let order: TemplateOrder
    // False while Portal has no templates of Haven: without a connection, or with a Haven of
    // before the templates. Such a Haven closes the connection on a request about a template.
    let canChange: Bool
    let selection: UUID?
    let choose: (UUID) -> Void
    let add: () -> Void
    let remove: () -> Void
    let setOrder: (TemplateOrder) -> Void
    let move: (IndexSet, Int) -> Void

    var body: some View {
        VStack(spacing: 0) {
            List {
                Group {
                    FixedRow(title: "Terminal", icon: .terminal)
                    FixedRow(title: "Claude Code", icon: .squareTerminal)
                    ForEach(tools) { tool in
                        FixedRow(title: tool.name, icon: .squareTerminal, hint: "Turned on in Haven. It can't be changed or deleted.")
                    }
                    ForEach(templates) { template in
                        TemplateListRow(template: template, isChosen: template.id == selection)
                            .contentShape(Rectangle())
                            .onTapGesture { choose(template.id) }
                            // VoiceOver presses a row through accessibility. Such a press does
                            // not reach a tap gesture.
                            .accessibilityAction { choose(template.id) }
                    }
                    // The user moves a row only in the order by hand.
                    .onMove(perform: order == .byHand ? move : nil)
                }
                .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 1, trailing: 0))
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .environment(\.defaultMinListRowHeight, 29)
            // The list of macOS keeps 8 points free at each side of its rows.
            .padding(.top, 8)

            HStack(spacing: 2) {
                BarButton(icon: .plus, name: "Add template", action: add)
                    .disabled(!canChange)
                BarButton(icon: .minus, name: "Delete template", action: remove)
                    .disabled(selection == nil)
                Spacer()
                Menu {
                    Picker("Sort", selection: Binding(get: { order }, set: { setOrder($0) })) {
                        Text("By name").tag(TemplateOrder.byName)
                        Text("In my own order").tag(TemplateOrder.byHand)
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                } label: {
                    // The icon has the name of the menu. Without it VoiceOver does not get the menu.
                    HStack(spacing: 2) {
                        Icon(.arrowUpDown, size: 14, label: "Sort templates")
                        Icon(.chevronDown, size: 10)
                    }
                    .foregroundStyle(Palette.secondaryLabel)
                    .padding(.horizontal, 6)
                    .frame(height: 20)
                    .contentShape(RoundedRectangle(cornerRadius: 5))
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
                .disabled(!canChange)
                .help("Sort templates")
            }
            .padding(.horizontal, 8)
            .frame(height: 34)
            .overlay(alignment: .top) {
                Rectangle()
                    .fill(Palette.separator)
                    .frame(height: 1)
            }
        }
    }
}

// Terminal, Claude Code and the AI tools of the Haven app. The user cannot choose, change or delete
// them here.
private struct FixedRow: View {
    let title: String
    let icon: ImageResource
    var hint = "Always available. It can't be changed or deleted."

    var body: some View {
        HStack(spacing: 8) {
            Icon(icon, size: 15)
                .foregroundStyle(Palette.accent)
            Text(title)
                .font(.system(size: 13))
                .frame(maxWidth: .infinity, alignment: .leading)
            Icon(.lock, size: 12)
                .foregroundStyle(Palette.tertiaryLabel)
        }
        .padding(.horizontal, 8)
        .frame(height: 28)
        .accessibilityElement(children: .combine)
        .accessibilityHint(hint)
    }
}

private struct TemplateListRow: View {
    // What the row shows for a new template that has no name yet. It is no name of a template.
    private static let titleWithoutAName = "New template"

    static func title(of template: Template) -> String {
        template.hasAName ? template.name : titleWithoutAName
    }

    let template: Template
    let isChosen: Bool

    private var titleColor: Color {
        guard template.hasAName else {
            return Palette.tertiaryLabel
        }
        return isChosen ? Palette.accent : Palette.label
    }

    var body: some View {
        HStack(spacing: 8) {
            Icon(TemplateIcon(of: template).image, size: 15)
                .foregroundStyle(Palette.accent)
            Text(Self.title(of: template))
                .font(.system(size: 13, weight: isChosen && template.hasAName ? .semibold : .regular))
                .foregroundStyle(titleColor)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 8)
        .frame(height: 28)
        .background(isChosen ? Palette.selectedRow : .clear, in: RoundedRectangle(cornerRadius: 6))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isChosen ? [.isButton, .isSelected] : .isButton)
    }
}

private struct BarButton: View {
    let icon: ImageResource
    let name: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Icon(icon, size: 14)
                .foregroundStyle(Palette.secondaryLabel)
                .frame(width: 24, height: 22)
                .contentShape(RoundedRectangle(cornerRadius: 5))
        }
        .buttonStyle(LabelOnlyButtonStyle(offOpacity: 0.35))
        .help(name)
        .accessibilityLabel(name)
    }
}

// The right side of the window while the user has no template of their own.
private struct NoTemplates: View {
    var body: some View {
        VStack(spacing: 6) {
            Text("No templates yet")
                .font(.system(size: 15, weight: .semibold))
            Text("A template starts a session and sends text for you, like a command you use often. You can add a template with the + button.")
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .designLineHeight()
                .multilineTextAlignment(.center)
                .frame(maxWidth: 340)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - The form

private struct TemplateForm: View {
    private static let labelWidth: CGFloat = 110
    private static let fieldStart: CGFloat = 122

    @Binding var template: Template
    let tools: [AITool]?
    let projects: [Project]
    // The groups of a project in the order of the lists.
    let groupsInOrder: (UUID) -> [ProjectGroup]
    // True for a new template that Haven does not have. Its first field is the name.
    let isNew: Bool
    let delete: () -> Void

    @State private var variableMemory = VariableMemory()
    @FocusState private var textHasFocus: Bool

    // The groups of the fixed project. A template with no fixed project has no group.
    private var groups: [ProjectGroup] {
        template.project.map(groupsInOrder) ?? []
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            row("Name") {
                PortalTextField("Name", text: $template.name, takesTheKeyboard: isNew, showsItsTitleWhileEmpty: false)
                    .onChange(of: template.name) { _, name in
                        if name.count > Template.longestName {
                            template.name = String(name.prefix(Template.longestName))
                        }
                    }
            }
            if !template.hasAName {
                Text(TemplateError.emptyName.description)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .padding(.leading, Self.fieldStart)
            }
            row("Icon") {
                IconChoice(icon: Binding(get: { TemplateIcon(of: template) }, set: { template.icon = $0.rawValue }))
            }
            row("Program") {
                let programs = TemplateProgram.all(for: template, with: tools)

                HStack {
                    // With more AI tools than the row has room for, the row has a menu.
                    ViewThatFits(in: .horizontal) {
                        Segments(options: programs, title: \.name, selection: program)
                        MenuField(name: "Program", options: programs, title: \.name, selection: program)
                            .frame(width: 240)
                    }
                    Spacer(minLength: 0)
                }
            }
            row("Text to send") {
                // The lines are 20 points apart, as in the designs. With the room around the
                // editor, the field is 56 points high for one line and 62 for two. A long
                // text scrolls inside a field of 200 points.
                TemplateTextEditor(text: text, fontSize: 13, lineSpacing: 4, minHeight: 34, maxHeight: 178)
                    .focused($textHasFocus)
                    .padding(.horizontal, 3)
                    .padding(.top, 7)
                    .padding(.bottom, 15)
                    .background(Palette.controlBackground, in: RoundedRectangle(cornerRadius: 6))
                    .overlay {
                        RoundedRectangle(cornerRadius: 6)
                            .strokeBorder(textHasFocus ? Palette.accent : Palette.controlBorder, lineWidth: textHasFocus ? 2 : 1)
                    }
                    .accessibilityLabel("Text to send")
            }
            Text("Use {1}, {2} and so on for each value that changes. You'll be asked for each value when you start a session.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.leading, Self.fieldStart)

            if !template.variables.isEmpty {
                HStack(alignment: .top, spacing: 12) {
                    Text("Variables")
                        .frame(width: Self.labelWidth, alignment: .trailing)
                    VariableTable(variables: $template.variables)
                }
                ForEach($template.variables) { $variable in
                    if variable.kind == .choice {
                        ChoiceRow(variable: $variable)
                    }
                }
            }

            Text("Where the session starts")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.top, 6)
            row("Project") {
                HStack {
                    FixedProjectField(projects: projects, selection: $template.project)
                        .frame(width: 240)
                    Spacer(minLength: 0)
                }
            }
            // A Haven of before the groups gives its projects no groups. It does not keep the
            // group of a template, so the field is not there.
            if projects.contains(where: { $0.groups != nil }) {
                row("Group") {
                    HStack {
                        FixedGroupField(groups: groups, selection: $template.group)
                            .frame(width: 240)
                        Spacer(minLength: 0)
                    }
                }
            }

            Spacer(minLength: 27)
            HStack {
                Spacer()
                Button("Delete template", action: delete)
                    .buttonStyle(DeleteButtonStyle())
            }
        }
        .font(.system(size: 13))
        .padding(.horizontal, 22)
        .padding(.vertical, 18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        // A group belongs to one project.
        .onChange(of: template.project) {
            if !groups.contains(where: { $0.id == template.group }) {
                template.group = nil
            }
        }
    }

    // The variables follow the text at once. Haven does the same when it stores the template.
    private var text: Binding<String> {
        Binding(get: { template.text }, set: { typed in
            var changed = template
            changed.text = String(typed.prefix(Template.longestText))
            var memory = variableMemory
            changed.variables = memory.variables(for: changed.text, from: template.variables)
            variableMemory = memory
            template = changed
        })
    }

    private var program: Binding<TemplateProgram> {
        Binding(get: { TemplateProgram(of: template, with: tools) }, set: { template.start($0) })
    }

    private func row(_ label: String, @ViewBuilder control: () -> some View) -> some View {
        HStack(spacing: 12) {
            Text(label)
                .frame(width: Self.labelWidth, alignment: .trailing)
            control()
        }
    }
}

// The icons that a template can have, in one row. The chosen icon has the purple box.
private struct IconChoice: View {
    @Binding var icon: TemplateIcon

    var body: some View {
        HStack(spacing: 4) {
            ForEach(TemplateIcon.allCases) { option in
                let isChosen = option == icon
                Button {
                    icon = option
                } label: {
                    Icon(option.image, size: 14)
                        .foregroundStyle(isChosen ? Palette.accent : Palette.secondaryLabel)
                        .frame(width: 26, height: 26)
                        .background(isChosen ? Palette.selectedRow : .clear, in: RoundedRectangle(cornerRadius: 6))
                        .contentShape(RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .help(option.name)
                .accessibilityLabel(option.name)
                .accessibilityAddTraits(isChosen ? .isSelected : [])
            }
            Spacer(minLength: 0)
        }
    }
}

// The table of the variables: the token, the question and the kind of each one.
private struct VariableTable: View {
    @Binding var variables: [TemplateVariable]

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text("Variable").frame(width: 56, alignment: .leading)
                Text("Question").frame(maxWidth: .infinity, alignment: .leading)
                Text("Type").frame(width: 110, alignment: .leading)
            }
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 8)
            .frame(height: 22)
            .background(Palette.groupBackground)

            ForEach($variables) { $variable in
                Rectangle()
                    .fill(Palette.separator)
                    .frame(height: 1)
                HStack(spacing: 8) {
                    TemplateToken(number: variable.number)
                        .frame(width: 56, alignment: .leading)
                    TextField("Question", text: $variable.question)
                        .labelsHidden()
                        .textFieldStyle(.plain)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .onChange(of: variable.question) { _, question in
                            if question.count > TemplateVariable.longestQuestion {
                                variable.question = String(question.prefix(TemplateVariable.longestQuestion))
                            }
                        }
                        .accessibilityLabel("Question of variable \(variable.number)")
                    KindMenu(kind: $variable.kind, number: variable.number)
                        .frame(width: 110, alignment: .leading)
                }
                .padding(.horizontal, 8)
                .frame(height: 27)
            }
        }
        .background(Palette.controlBackground)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Palette.controlBorder))
    }
}

private struct KindMenu: View {
    @Binding var kind: TemplateVariable.Kind
    let number: Int

    var body: some View {
        Menu {
            Picker("Type", selection: $kind) {
                ForEach(TemplateVariable.Kind.allCases, id: \.self) { option in
                    Text(option.name).tag(option)
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            HStack(spacing: 4) {
                Text(kind.name)
                    .foregroundStyle(Palette.label)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Icon(.chevronsUpDown, size: 11)
                    .foregroundStyle(Palette.secondaryLabel)
            }
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .accessibilityLabel("Type of variable \(number)")
    }
}

// The choices of one variable, as a row of chips. A click on a chip changes its text. A chip
// with no text goes away.
private struct ChoiceRow: View {
    @Binding var variable: TemplateVariable
    @State private var edited: Int?
    @State private var typed = ""

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            HStack(spacing: 4) {
                Text("Choices for")
                TemplateToken(number: variable.number)
            }
            .frame(width: 110, alignment: .trailing)
            .frame(height: 21)

            ChipFlow(spacing: 12, lineSpacing: 6) {
                ForEach(Array(variable.choices.enumerated()), id: \.offset) { index, choice in
                    if edited == index {
                        field(at: index)
                    } else {
                        Button {
                            edit(index)
                        } label: {
                            Text(choice)
                                .font(.system(size: 12))
                                .lineLimit(1)
                                .padding(.horizontal, 10)
                                .frame(height: 21)
                                .background(Palette.neutralFill, in: Capsule())
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .menuTargetRing(cornerRadius: 10.5)
                        .contextMenu {
                            Steady(for: index) { index in
                                Button("Remove") { remove(index) }
                            }
                        }
                        .accessibilityHint("Changes this choice")
                    }
                }
                if edited == variable.choices.count {
                    field(at: variable.choices.count)
                } else if variable.choices.count < TemplateVariable.mostChoices {
                    Button {
                        edit(variable.choices.count)
                    } label: {
                        HStack(spacing: 4) {
                            Icon(.plus, size: 11)
                            Text("Add")
                                .font(.system(size: 12))
                        }
                        .foregroundStyle(Palette.secondaryLabel)
                        .padding(.horizontal, 8)
                        .frame(height: 21)
                        .overlay(Capsule().strokeBorder(Palette.controlBorder))
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Add a choice for variable \(variable.number)")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // A field that closed can still report that it lost the keyboard. That report must not
    // close the field of a different choice.
    private func field(at index: Int) -> some View {
        ChoiceField(text: $typed) {
            if edited == index {
                commit()
            }
        } cancel: {
            edited = nil
        }
    }

    // The commit of the open field can remove a choice. So the place of the clicked choice
    // is read again after it.
    private func edit(_ index: Int) {
        let clicked = variable.choices.indices.contains(index) ? variable.choices[index] : nil
        commit()
        typed = clicked ?? ""
        edited = clicked.flatMap { variable.choices.firstIndex(of: $0) } ?? variable.choices.count
    }

    private func commit() {
        guard let index = edited else {
            return
        }
        edited = nil
        let choice = String(typed.trimmingCharacters(in: .whitespaces).prefix(TemplateVariable.longestChoice))
        var choices = variable.choices
        if choices.indices.contains(index) {
            choices[index] = choice
        } else {
            choices.append(choice)
        }
        // An empty choice goes away, and so does a second choice with the same text.
        var kept: [String] = []
        for choice in choices where !choice.isEmpty && !kept.contains(choice) {
            kept.append(choice)
        }
        if kept != variable.choices {
            variable.choices = kept
        }
    }

    private func remove(_ index: Int) {
        let clicked = variable.choices.indices.contains(index) ? variable.choices[index] : nil
        commit()
        if let clicked, let place = variable.choices.firstIndex(of: clicked) {
            variable.choices.remove(at: place)
        }
    }
}

// The field for the text of one choice. Each field has a keyboard state of its own, so a new
// field does not start with the state of the field before it.
private struct ChoiceField: View {
    @Binding var text: String
    let commit: () -> Void
    let cancel: () -> Void
    @FocusState private var hasFocus: Bool

    var body: some View {
        TextField("Choice", text: $text)
            .labelsHidden()
            .textFieldStyle(.plain)
            .font(.system(size: 12))
            .padding(.horizontal, 10)
            .frame(width: 110, height: 21)
            .background(Palette.controlBackground, in: Capsule())
            .overlay(Capsule().strokeBorder(Palette.accent, lineWidth: 2))
            .focused($hasFocus)
            .onSubmit(commit)
            .onChange(of: hasFocus) { _, hasFocus in
                if !hasFocus {
                    commit()
                }
            }
            .onExitCommand(perform: cancel)
            // The field is not in the window yet at the moment it appears, and macOS gives
            // the keyboard only to a field in the window. So the field asks for it in the
            // next turn of the main loop.
            .onAppear {
                DispatchQueue.main.async {
                    hasFocus = true
                }
            }
    }
}

// Puts the chips in rows, and starts a new row when a chip does not fit.
private struct ChipFlow: Layout {
    let spacing: CGFloat
    let lineSpacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = rows(for: subviews, width: proposal.width ?? .infinity)
        let height = rows.map(\.height).reduce(0, +) + lineSpacing * CGFloat(max(0, rows.count - 1))
        return CGSize(width: rows.map(\.width).max() ?? 0, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in rows(for: subviews, width: bounds.width) {
            var x = bounds.minX
            for index in row.items {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + lineSpacing
        }
    }

    private func rows(for subviews: Subviews, width: CGFloat) -> [(items: [Int], width: CGFloat, height: CGFloat)] {
        var rows: [(items: [Int], width: CGFloat, height: CGFloat)] = []
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            if let last = rows.last, last.width + spacing + size.width <= width {
                rows[rows.count - 1] = (last.items + [index], last.width + spacing + size.width, max(last.height, size.height))
            } else {
                rows.append(([index], size.width, size.height))
            }
        }
        return rows
    }
}

// The field for the project of a template: "Ask at start", or one fixed project.
private struct FixedProjectField: View {
    let projects: [Project]
    @Binding var selection: UUID?

    private var chosen: Project? {
        projects.first { $0.id == selection }
    }

    var body: some View {
        Menu {
            Picker("Project", selection: $selection) {
                Text("Ask at start").tag(UUID?.none)
                Divider()
                ForEach(projects) { project in
                    Text(project.name).tag(UUID?.some(project.id))
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            HStack(spacing: 6) {
                Icon(chosen?.isHomeFolder == true ? .house : .folder, size: 13)
                    .foregroundStyle(Palette.secondaryLabel)
                Text(chosen?.name ?? "Ask at start")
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
        .accessibilityLabel("Project")
    }
}

// The field for the group of a template: "None", or one group of the fixed project.
private struct FixedGroupField: View {
    let groups: [ProjectGroup]
    @Binding var selection: UUID?

    private var chosen: ProjectGroup? {
        groups.first { $0.id == selection }
    }

    var body: some View {
        Menu {
            Picker("Group", selection: $selection) {
                Text("None").tag(UUID?.none)
                if !groups.isEmpty {
                    Divider()
                }
                ForEach(groups) { group in
                    Text(group.name).tag(UUID?.some(group.id))
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            HStack(spacing: 6) {
                Icon(.layers, size: 13)
                    .foregroundStyle(Palette.secondaryLabel)
                Text(chosen?.name ?? "None")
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
        .accessibilityLabel("Group")
    }
}

// The white button with the red text of the designs.
private struct DeleteButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13))
            .foregroundStyle(Palette.red)
            .padding(.horizontal, 12)
            .frame(height: 24)
            .background(Palette.controlBackground, in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Palette.controlBorder))
            .opacity(configuration.isPressed ? 0.7 : 1)
            .contentShape(RoundedRectangle(cornerRadius: 6))
    }
}
