import HavenClient
import HavenLink
import SwiftUI

// The list of the templates of one Haven, from the link "Edit" of "New session". The two fixed
// templates are first. A tap on a template of the user opens it.
struct TemplatesScreen: View {
    // A row and the line below it.
    private static let rowStep: CGFloat = 57

    @Environment(PhoneModel.self) private var model
    @Environment(TemplateRequests.self) private var requests
    let haven: UUID

    // The order of the rows while the user moves one, and until Haven has the new order.
    @State private var movedOrder: [UUID]?
    @State private var moved: (id: UUID, from: Int, distance: CGFloat)?

    private var portal: PortalModel? {
        model.portals[haven]
    }

    private var order: TemplateOrder {
        portal?.templates?.order ?? .byName
    }

    private var templates: [Template] {
        let sorted = portal?.templates?.sorted ?? []
        guard let movedOrder else {
            return sorted
        }
        return movedOrder.compactMap { id in sorted.first { $0.id == id } } + sorted.filter { !movedOrder.contains($0.id) }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                ListCard(radius: 14) {
                    FixedTemplateRow(icon: .terminal, title: "Terminal", detail: "Always available")
                    RowSeparator(inset: 62)
                    FixedTemplateRow(icon: .squareTerminal, title: "Claude Code", detail: "Starts empty · always available")
                    ForEach(Array(templates.enumerated()), id: \.element.id) { index, template in
                        VStack(spacing: 0) {
                            RowSeparator(inset: 62)
                            row(template, at: index)
                        }
                        .background(Palette.listCard)
                        .offset(y: offset(of: template.id, at: index))
                        .zIndex(moved?.id == template.id ? 1 : 0)
                    }
                }
                GroupHint(text: "Claude Code and Terminal are always available. You can't change or delete them.")
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
        .background(Palette.listBackground)
        .navigationTitle("Templates")
        .navigationSubtitle(model.havens.count > 1 ? model.havens.first { $0.id == haven }?.name ?? "" : "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Menu {
                    Picker("Sort", selection: Binding(get: { order }, set: setOrder)) {
                        Text("By name").tag(TemplateOrder.byName)
                        Text("In my own order").tag(TemplateOrder.byHand)
                    }
                } label: {
                    Label("Sort templates", icon: .arrowUpDown, size: 19)
                }
                NavigationLink(value: TemplateRoute.newTemplate) {
                    Label("Add template", icon: .plus, size: 21)
                }
                .buttonStyle(.glassProminent)
                .tint(Palette.primaryButton)
            }
        }
        #if DEBUG
        .task {
            if DebugLaunch.templateOrder == "by-hand", order != .byHand {
                setOrder(.byHand)
            }
        }
        #endif
    }

    private func row(_ template: Template, at index: Int) -> some View {
        HStack(spacing: 0) {
            NavigationLink(value: TemplateRoute.template(template.id)) {
                HStack(spacing: 12) {
                    TemplateIconBox(icon: TemplateIcon(of: template).image)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(template.name)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Palette.label)
                            .lineLimit(1)
                        Text(template.textPreview)
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(Palette.secondaryLabel)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if order == .byName {
                        Icon(.chevronRight, size: 16)
                            .foregroundStyle(Palette.tertiaryLabel)
                    }
                }
                .padding(.leading, 14)
                .padding(.trailing, order == .byName ? 14 : 0)
                .frame(height: 56)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            // In the order by hand, a drag on this handle moves the row.
            if order == .byHand {
                Icon(.gripHorizontal, size: 18, label: "Move \(template.name)")
                    .foregroundStyle(Palette.tertiaryLabel)
                    .frame(width: 46, height: 56)
                    .contentShape(Rectangle())
                    .gesture(moveGesture(for: template.id, at: index))
                    .accessibilityHint("Drag up or down to change the order")
                    .accessibilityAction(named: "Move up") { step(template.id, by: -1) }
                    .accessibilityAction(named: "Move down") { step(template.id, by: 1) }
            }
        }
    }

    // MARK: - The order by hand

    // The row under the finger stays under the finger while the rows around it change places.
    private func offset(of id: UUID, at index: Int) -> CGFloat {
        guard let moved, moved.id == id else {
            return 0
        }
        return moved.distance - CGFloat(index - moved.from) * Self.rowStep
    }

    private func moveGesture(for id: UUID, at index: Int) -> some Gesture {
        DragGesture(minimumDistance: 2, coordinateSpace: .global)
            .onChanged { drag in
                let from = moved?.from ?? index
                moved = (id, from, drag.translation.height)
                var ids = templates.map(\.id)
                let wanted = min(max(from + Int((drag.translation.height / Self.rowStep).rounded()), 0), ids.count - 1)
                guard let current = ids.firstIndex(of: id), current != wanted else {
                    return
                }
                ids.move(fromOffsets: [current], toOffset: wanted > current ? wanted + 1 : wanted)
                withAnimation(.snappy(duration: 0.2)) {
                    movedOrder = ids
                }
            }
            .onEnded { _ in
                withAnimation(.snappy(duration: 0.2)) {
                    moved = nil
                }
                keepTheOrder()
            }
    }

    private func step(_ id: UUID, by distance: Int) {
        var ids = templates.map(\.id)
        guard let current = ids.firstIndex(of: id), ids.indices.contains(current + distance) else {
            return
        }
        ids.swapAt(current, current + distance)
        movedOrder = ids
        keepTheOrder()
    }

    // The rows keep their new places until Haven answered. Without this, they would show the
    // old order for a moment.
    private func keepTheOrder() {
        guard let ids = movedOrder, let portal else {
            return
        }
        requests.run {
            // The user can move a row again before Haven answered. The rows then keep the
            // places of that later move.
            defer {
                if movedOrder == ids, moved == nil {
                    movedOrder = nil
                }
            }
            try await portal.orderTemplates(.byHand, first: ids)
        }
    }

    // A change of the sort sends no order of the templates. So Haven keeps the order that the
    // user set by hand before, also after a time with the sort by name.
    private func setOrder(_ order: TemplateOrder) {
        guard let portal else {
            return
        }
        requests.run {
            try await portal.orderTemplates(order)
        }
    }
}

// Terminal or Claude Code in the list of templates. The user cannot change or delete it.
private struct FixedTemplateRow: View {
    let icon: ImageResource
    let title: String
    let detail: String

    var body: some View {
        HStack(spacing: 12) {
            TemplateIconBox(icon: icon)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 15, weight: .semibold))
                Text(detail)
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Icon(.lock, size: 16)
                .foregroundStyle(Palette.tertiaryLabel)
        }
        .padding(.horizontal, 14)
        .frame(height: 56)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - One template

// The template that the user changes. The screen of a variable and the screen of the project
// change it too.
@Observable
final class TemplateDraft {
    var template: Template
    // The template as Haven has it. Nil for a new template.
    let stored: Template?
    // True after "Delete template". The screen then closes without a save.
    var isDeleted = false

    // What the screen showed before the user changed it, and later the template of the last
    // save. A second save with no new change then sends nothing.
    private var lastSaved: Template

    init(_ stored: Template?) {
        let atTheStart = stored ?? .new()
        self.stored = stored
        lastSaved = atTheStart
        template = atTheStart
    }

    // True when Haven has the template, or when a save of it is on its way. The user can
    // delete the template then.
    var isOnHaven: Bool {
        stored != nil || wasSent
    }

    private var wasSent = false

    // The template for Haven, or nil when the user changed nothing since the last save. A
    // template needs a name. So a template with an empty name keeps the name that it had, and
    // a new template with no name is not saved. `before` is what Haven has when the save fails.
    func takeTheChanges() -> (template: Template, before: Template)? {
        guard !isDeleted, let changed = template.withAName(or: lastSaved.name), changed != lastSaved else {
            return nil
        }
        let before = lastSaved
        lastSaved = changed
        wasSent = true
        return (changed, before)
    }

    // Haven does not have this change. So the next save sends it again.
    func theSaveFailed(of template: Template, before: Template) {
        if lastSaved == template {
            lastSaved = before
        }
    }

    // A different device changed the template while this screen is open. The screen shows that
    // change while the user has no change of their own. A save then does not put the older
    // text of this screen over it. Haven stores a template in its clean form, so a draft that
    // is equal after the same cleaning stays as the user typed it.
    func follow(_ onHaven: Template) {
        guard !isDeleted, template == lastSaved, (try? template.cleaned()) != onHaven else {
            return
        }
        template = onHaven
        lastSaved = onHaven
    }

    // The name for a question about the template. The field of the name can be empty.
    var nameForAQuestion: String {
        template.hasAName ? template.name : lastSaved.name
    }

    private var variableMemory = VariableMemory()

    // The variables follow the text at once. Haven does the same when it stores the template.
    var text: String {
        get { template.text }
        set {
            template.text = String(newValue.prefix(Template.longestText))
            template.variables = variableMemory.variables(for: template.text, from: template.variables)
        }
    }
}

// The screen of one template: its name, its icon, its program, its text, its variables and its
// project. The screen has no button to cancel. Portal saves the changes when the user leaves
// the screen, with "Done" or with the back button. A template needs a name: "Done" is off
// while the field of the name is empty, and the back button then adds no new template.
struct TemplateScreen: View {
    private enum Part: Hashable {
        case icon
        case variable(Int)
        case project
    }

    @Environment(PhoneModel.self) private var model
    @Environment(TemplateRequests.self) private var requests
    @Environment(\.dismiss) private var dismiss
    let haven: UUID

    @State private var draft: TemplateDraft
    @State private var part: Part?
    @State private var asksToDelete = false
    @FocusState private var nameHasFocus: Bool
    @FocusState private var textHasFocus: Bool

    // Without a template, `isNew` tells the two cases apart: a new template, or a template
    // that a different device deleted at the moment of the tap. The screen of a deleted
    // template closes at once and saves nothing.
    init(haven: UUID, template: Template?, isNew: Bool) {
        self.haven = haven
        let draft = TemplateDraft(template)
        draft.isDeleted = template == nil && !isNew
        _draft = State(initialValue: draft)
    }

    private var portal: PortalModel? {
        model.portals[haven]
    }

    private var projectName: String {
        draft.template.project.flatMap { portal?.snapshot.project($0)?.name } ?? "Ask at start"
    }

    // The groups of the fixed project, in the order of the lists. A template that asks for the
    // project has no group.
    private var groups: [ProjectGroup] {
        draft.template.project.flatMap { portal?.snapshot.groups(of: $0) } ?? []
    }

    private var groupRow: some View {
        Menu {
            Picker("Group", selection: Binding(get: { draft.template.group }, set: { draft.template.group = $0 })) {
                Text("None").tag(UUID?.none)
                ForEach(groups) { group in
                    Text(group.name).tag(UUID?.some(group.id))
                }
            }
        } label: {
            ValueRow(label: "Group", gap: 12) {
                Text(groups.first { $0.id == draft.template.group }?.name ?? "None")
                    .font(.system(size: 16))
                    .foregroundStyle(Palette.secondaryLabel)
                    .lineLimit(1)
                Icon(.chevronsUpDown, size: 14)
                    .foregroundStyle(Palette.tertiaryLabel)
            }
            .contentShape(Rectangle())
        }
        .accessibilityLabel("Group")
    }

    var body: some View {
        @Bindable var draft = draft

        ScrollView {
            VStack(spacing: 14) {
                ListCard(radius: 14) {
                    ValueRow(label: "Name", gap: 12) {
                        TextField("Name", text: $draft.template.name, prompt: Text("Required").foregroundStyle(Palette.tertiaryLabel))
                            .font(.system(size: 16))
                            .foregroundStyle(nameHasFocus ? Palette.label : Palette.secondaryLabel)
                            .multilineTextAlignment(.trailing)
                            .focused($nameHasFocus)
                            .submitLabel(.done)
                            // Without this, VoiceOver names the field by its placeholder.
                            .accessibilityLabel("Name")
                            .onChange(of: draft.template.name) { _, name in
                                if name.count > Template.longestName {
                                    draft.template.name = String(name.prefix(Template.longestName))
                                }
                            }
                    }
                    RowSeparator()
                    Button {
                        part = .icon
                    } label: {
                        ValueRow(label: "Icon", gap: 12) {
                            Icon(TemplateIcon(of: draft.template).image, size: 16)
                                .foregroundStyle(Palette.accent)
                                .frame(width: 30, height: 30)
                                .background(Palette.selectedRow, in: RoundedRectangle(cornerRadius: 8))
                            Icon(.chevronRight, size: 15)
                                .foregroundStyle(Palette.tertiaryLabel)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityValue(TemplateIcon(of: draft.template).name)
                    RowSeparator()
                    ValueRow(label: "Program", gap: 12) {
                        PhoneSegments(
                            name: "Program",
                            options: [SessionProgram.claudeCode, .terminal].map(\.templateName),
                            selection: programName,
                            isLarge: false,
                            fillsTheWidth: false
                        )
                    }
                }

                GroupLabel(text: "TEXT TO SEND")
                // The lines are 26 points apart, as in the designs. With the room around the
                // editor, the field is 64 points high for one line and 84 for two.
                TemplateTextEditor(text: $draft.text, fontSize: 16, lineSpacing: 6.5, minHeight: 47.5)
                    .focused($textHasFocus)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .padding(.horizontal, 11)
                    .padding(.top, 7)
                    .padding(.bottom, 9.5)
                    .background(Palette.listCard, in: RoundedRectangle(cornerRadius: 14))
                    .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(textHasFocus ? Palette.accent : .clear, lineWidth: 2))
                    .accessibilityLabel("Text to send")
                GroupHint(text: "Use {1}, {2} and so on for each value that changes. You'll be asked for each value when you start a session.")

                if !draft.template.variables.isEmpty {
                    GroupLabel(text: "VARIABLES")
                    ListCard(radius: 14) {
                        ForEach(draft.template.variables) { variable in
                            if variable.number != draft.template.variables.first?.number {
                                RowSeparator()
                            }
                            Button {
                                part = .variable(variable.number)
                            } label: {
                                HStack(spacing: 10) {
                                    TemplateToken(number: variable.number, fontSize: 14, height: 20, padding: 5, radius: 5)
                                    Text(variable.question)
                                        .font(.system(size: 16))
                                        .foregroundStyle(Palette.label)
                                        .lineLimit(1)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                    Text(variable.kind.name)
                                        .font(.system(size: 15))
                                        .foregroundStyle(Palette.secondaryLabel)
                                    Icon(.chevronRight, size: 15)
                                        .foregroundStyle(Palette.tertiaryLabel)
                                }
                                .padding(.horizontal, 16)
                                .frame(height: 50)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                ListCard(radius: 14) {
                    Button {
                        part = .project
                    } label: {
                        ValueRow(label: "Project", gap: 12) {
                            Text(projectName)
                                .font(.system(size: 16))
                                .foregroundStyle(Palette.secondaryLabel)
                                .lineLimit(1)
                            Icon(.chevronRight, size: 15)
                                .foregroundStyle(Palette.tertiaryLabel)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    // The row "Group" of the drawing "Template · iPhone". A Haven of before the
                    // groups does not keep the group of a template, so the row is not there.
                    if portal?.knowsGroups == true {
                        RowSeparator(inset: 16)
                        groupRow
                    }
                }

                if draft.isOnHaven {
                    Button {
                        asksToDelete = true
                    } label: {
                        Text("Delete template")
                            .font(.system(size: 16))
                            .foregroundStyle(Palette.red)
                            .frame(maxWidth: .infinity)
                            .frame(height: 46)
                            .background(Palette.listCard, in: RoundedRectangle(cornerRadius: 14))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Palette.listBackground)
        .navigationTitle("Template")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") { dismiss() }
                    .fontWeight(.semibold)
                    .disabled(!draft.template.hasAName)
                    // The text colors of the design take the faded look from a button that is off.
                    .opacity(draft.template.hasAName ? 1 : 0.35)
            }
        }
        .navigationDestination(item: $part) { part in
            // The user can close "New session" from one of these screens. The screen of the
            // template disappeared before that, so the save is here too.
            Group {
                switch part {
                case .icon:
                    TemplateIconScreen(draft: draft)
                case .variable(let number):
                    VariableScreen(draft: draft, number: number)
                case .project:
                    TemplateProjectScreen(draft: draft, portal: portal)
                }
            }
            .onDisappear(perform: save)
        }
        .onAppear {
            if draft.isDeleted {
                dismiss()
            }
        }
        .onChange(of: portal?.snapshot.template(draft.template.id)) { before, onHaven in
            if let onHaven {
                draft.follow(onHaven)
            } else if before != nil, !draft.isDeleted {
                // A different device deleted the template. A save would add it again.
                draft.isDeleted = true
                dismiss()
            }
        }
        .accentBelowTheAlerts()
        .alert(TemplateQuestion.deleteTitle(for: draft.nameForAQuestion), isPresented: $asksToDelete) {
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive, action: delete)
        } message: {
            Text(TemplateQuestion.deleteMessage)
        }
        .textColorInTheAlerts()
        // The screen also disappears below the screen of a variable or of the project. The
        // user did not leave the template then.
        .onDisappear {
            if part == nil {
                save()
            }
        }
        #if DEBUG
        .task {
            switch DebugLaunch.templatePart {
            case "icon": part = .icon
            case "project": part = .project
            case "delete": asksToDelete = true
            case let number?: part = Int(number).map(Part.variable)
            case nil: break
            }
        }
        #endif
    }

    private var programName: Binding<String> {
        Binding(
            get: { draft.template.program.templateName },
            set: { draft.template.program = $0 == SessionProgram.terminal.templateName ? .terminal : .claudeCode }
        )
    }

    private func save() {
        guard let portal, let (template, before) = draft.takeTheChanges() else {
            return
        }
        requests.run { [draft] in
            do {
                try await portal.save(template)
            } catch {
                draft.theSaveFailed(of: template, before: before)
                throw error
            }
        }
    }

    private func delete() {
        let id = draft.template.id
        if draft.isOnHaven, let portal {
            requests.run {
                try await portal.removeTemplate(id)
            }
        }
        draft.isDeleted = true
        dismiss()
    }
}

// The icons that a template can have. The chosen icon has the purple box. A tap chooses an
// icon and goes back to the template.
struct TemplateIconScreen: View {
    private static let columns = Array(repeating: GridItem(.flexible(), spacing: 0), count: 4)

    @Environment(\.dismiss) private var dismiss
    @Bindable var draft: TemplateDraft

    var body: some View {
        ScrollView {
            LazyVGrid(columns: Self.columns, spacing: 8) {
                ForEach(TemplateIcon.allCases) { option in
                    let isChosen = option == TemplateIcon(of: draft.template)
                    Button {
                        draft.template.icon = option.rawValue
                        dismiss()
                    } label: {
                        Icon(option.image, size: 24)
                            .foregroundStyle(isChosen ? Palette.accent : Palette.secondaryLabel)
                            .frame(width: 56, height: 56)
                            .background(isChosen ? Palette.selectedRow : .clear, in: RoundedRectangle(cornerRadius: 14))
                            .frame(maxWidth: .infinity)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(option.name)
                    .accessibilityAddTraits(isChosen ? .isSelected : [])
                }
            }
            .padding(12)
            .background(Palette.listCard, in: RoundedRectangle(cornerRadius: 14))
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
        .background(Palette.listBackground)
        .navigationTitle("Icon")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - One variable

// The question, the kind and the choices of one variable of a template.
struct VariableScreen: View {
    // A row and the line below it.
    private static let rowStep: CGFloat = 47

    @Environment(\.dismiss) private var dismiss
    @Bindable var draft: TemplateDraft
    let number: Int

    @State private var moved: (index: Int, from: Int, distance: CGFloat)?
    @FocusState private var questionHasFocus: Bool
    @FocusState private var choiceWithFocus: Int?

    private var index: Int? {
        draft.template.variables.firstIndex { $0.number == number }
    }

    var body: some View {
        ScrollView {
            if let index {
                VStack(spacing: 14) {
                    GroupLabel(text: "QUESTION")
                    TextField("Question", text: $draft.template.variables[index].question)
                        .font(.system(size: 17))
                        .focused($questionHasFocus)
                        .submitLabel(.done)
                        .padding(.horizontal, 16)
                        .frame(height: 46)
                        .background(Palette.listCard, in: RoundedRectangle(cornerRadius: 14))
                        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(questionHasFocus ? Palette.accent : .clear, lineWidth: 2))
                        .onChange(of: draft.template.variables[index].question) { _, question in
                            if question.count > TemplateVariable.longestQuestion {
                                draft.template.variables[index].question = String(question.prefix(TemplateVariable.longestQuestion))
                            }
                        }

                    GroupLabel(text: "TYPE")
                    PhoneSegments(name: "Type", options: TemplateVariable.Kind.allCases.map(\.name), selection: kindName(at: index))

                    if draft.template.variables[index].kind == .choice {
                        GroupLabel(text: "CHOICES")
                        choices(at: index)
                        GroupHint(text: "The first choice is the default when you start a session.")
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 24)
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Palette.listBackground)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                HStack(spacing: 6) {
                    Text("Variable")
                        .font(.system(size: 17, weight: .semibold))
                    TemplateToken(number: number, fontSize: 14, height: 20, padding: 5, radius: 5)
                }
                .accessibilityElement(children: .combine)
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") { dismiss() }
                    .fontWeight(.semibold)
            }
        }
        .onDisappear(perform: removeEmptyChoices)
    }

    private func choices(at index: Int) -> some View {
        ListCard(radius: 14) {
            ForEach(draft.template.variables[index].choices.indices, id: \.self) { choice in
                VStack(spacing: 0) {
                    HStack(spacing: 14) {
                        Button {
                            draft.template.variables[index].choices.remove(at: choice)
                        } label: {
                            Icon(.circleMinus, size: 20)
                                .foregroundStyle(Palette.red)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Remove \(draft.template.variables[index].choices[choice])")

                        TextField("Choice", text: text(ofChoice: choice, at: index))
                            .font(.system(size: 17))
                            .focused($choiceWithFocus, equals: choice)
                            .submitLabel(.done)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)

                        Icon(.gripHorizontal, size: 18, label: "Move \(draft.template.variables[index].choices[choice])")
                            .foregroundStyle(Palette.tertiaryLabel)
                            .frame(width: 30, height: 46)
                            .contentShape(Rectangle())
                            .gesture(moveGesture(for: choice, of: index))
                            .accessibilityHint("Drag up or down to change the order")
                    }
                    .padding(.leading, 16)
                    .padding(.trailing, 10)
                    .frame(height: 46)
                    RowSeparator(inset: 52)
                }
                .background(Palette.listCard)
                .offset(y: offset(of: choice))
                .zIndex(moved?.index == choice ? 1 : 0)
            }

            Button {
                draft.template.variables[index].choices.append("")
                choiceWithFocus = draft.template.variables[index].choices.count - 1
            } label: {
                HStack(spacing: 14) {
                    Icon(.circlePlus, size: 20)
                        .foregroundStyle(Palette.green)
                    Text("Add choice")
                        .font(.system(size: 17))
                        .foregroundStyle(Palette.accent)
                    Spacer()
                }
                .padding(.horizontal, 16)
                .frame(height: 46)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(draft.template.variables[index].choices.count >= TemplateVariable.mostChoices)
        }
    }

    // The field of a removed choice can read its text one more time, or write it when it loses
    // the keyboard. The choice is not in the list then.
    private func text(ofChoice choice: Int, at index: Int) -> Binding<String> {
        Binding(
            get: {
                guard draft.template.variables.indices.contains(index) else {
                    return ""
                }
                let choices = draft.template.variables[index].choices
                return choices.indices.contains(choice) ? choices[choice] : ""
            },
            set: { text in
                guard draft.template.variables.indices.contains(index), draft.template.variables[index].choices.indices.contains(choice) else {
                    return
                }
                draft.template.variables[index].choices[choice] = text
            }
        )
    }

    private func kindName(at index: Int) -> Binding<String> {
        Binding(
            get: { draft.template.variables[index].kind.name },
            set: { name in
                if let kind = TemplateVariable.Kind.allCases.first(where: { $0.name == name }) {
                    draft.template.variables[index].kind = kind
                }
            }
        )
    }

    // The row under the finger stays under the finger while the rows around it change places.
    private func offset(of choice: Int) -> CGFloat {
        guard let moved, moved.index == choice else {
            return 0
        }
        return moved.distance - CGFloat(choice - moved.from) * Self.rowStep
    }

    private func moveGesture(for choice: Int, of index: Int) -> some Gesture {
        DragGesture(minimumDistance: 2, coordinateSpace: .global)
            .onChanged { drag in
                let from = moved?.from ?? choice
                let current = moved?.index ?? choice
                let count = draft.template.variables[index].choices.count
                let wanted = min(max(from + Int((drag.translation.height / Self.rowStep).rounded()), 0), count - 1)
                if wanted != current {
                    withAnimation(.snappy(duration: 0.2)) {
                        draft.template.variables[index].choices.move(fromOffsets: [current], toOffset: wanted > current ? wanted + 1 : wanted)
                    }
                }
                moved = (wanted, from, drag.translation.height)
            }
            .onEnded { _ in
                withAnimation(.snappy(duration: 0.2)) {
                    moved = nil
                }
            }
    }

    // A choice without a text is no choice. Haven would remove it too.
    private func removeEmptyChoices() {
        guard let index else {
            return
        }
        draft.template.variables[index].choices.removeAll { $0.trimmingCharacters(in: .whitespaces).isEmpty }
    }
}

// MARK: - The project

// The choice of the project of a template: "Ask at start", or one fixed project.
struct TemplateProjectScreen: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var draft: TemplateDraft
    let portal: PortalModel?

    var body: some View {
        let projects = portal?.snapshot.projects ?? []
        ScrollView {
            VStack(spacing: 14) {
                ListCard(radius: 14) {
                    askAtStart
                }
                ListCard(radius: 14) {
                    ForEach(projects) { project in
                        if project.id != projects.first?.id {
                            RowSeparator(inset: 62)
                        }
                        TemplateOption(
                            icon: project.isHomeFolder ? .house : .folder,
                            title: project.name,
                            detail: portal?.shortPath(of: project.folder) ?? project.folder,
                            isChosen: draft.template.project == project.id
                        ) {
                            choose(project.id)
                        }
                    }
                }
                GroupHint(text: "When you pick a project, \"New session\" starts with it selected. You can still choose a different one there.")
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
        .background(Palette.listBackground)
        .navigationTitle("Project")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var askAtStart: some View {
        let isChosen = draft.template.project == nil
        return Button {
            choose(nil)
        } label: {
            HStack(spacing: 12) {
                Text("Ask at start")
                    .font(.system(size: 16))
                    .foregroundStyle(Palette.label)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if isChosen {
                    Icon(.check, size: 18)
                        .foregroundStyle(Palette.accent)
                }
            }
            .padding(.horizontal, 16)
            .frame(height: 46)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }

    // A group belongs to one project. So a new project takes the group away.
    private func choose(_ project: UUID?) {
        if draft.template.project != project {
            draft.template.group = nil
        }
        draft.template.project = project
        dismiss()
    }
}
