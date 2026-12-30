import Foundation
import HavenCore

// A template starts a session with a text that Haven types into the program of the session. The
// user makes the templates in Portal. Haven stores them. The templates Terminal and Claude Code
// are fixed, so Haven does not store them.
public struct Template: Codable, Equatable, Sendable, Identifiable {
    public static let longestName = 64
    // A long prompt has some thousands of characters.
    public static let longestText = 10_000
    public static let longestIconName = 32
    // The marks `{1}` to `{20}` are places for a value. A higher number is plain text.
    public static let highestNumber = 20

    public var id: UUID
    public var name: String
    // The name of the icon in a list. Portal knows the icons. It shows its first icon for a name
    // that it does not know.
    public var icon: String
    // Terminal, or an AI tool that Haven can start.
    public var program: SessionProgram
    // The id of an AI tool of `TemplateList.tools`, only with the program `other`. An app of before
    // this field does not start such a template: Haven refuses that program without a tool.
    public var tool: String?
    // What Haven types at the start of the session, with a mark such as `{1}` for each value.
    public var text: String
    // One variable for each number that the text has, in the order of the numbers.
    public var variables: [TemplateVariable]
    // The project of a new session. Nil means that Portal asks at the start.
    public var project: UUID?
    // A group of that project for the new session. Nil for a session directly in the project, and
    // for a template with no project. A Haven of before the groups does not keep it.
    public var group: UUID?

    public init(id: UUID = UUID(), name: String, icon: String = "", program: SessionProgram, text: String = "", variables: [TemplateVariable] = [], project: UUID? = nil, group: UUID? = nil, tool: String? = nil) {
        self.id = id
        self.name = name
        self.icon = icon
        self.program = program
        self.tool = tool
        self.text = text
        self.variables = variables
        self.project = project
        self.group = project == nil ? nil : group
    }

    // False for an empty name and for a name of only spaces. Haven takes no such template.
    public var hasAName: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    // What Portal saves for the template as the user left it. A template needs a name. So a
    // template with no name keeps the name that Haven has for it. A new template has no such
    // name. Portal then saves nothing, and this gives nil.
    public func withAName(or earlierName: String?) -> Template? {
        guard !hasAName else {
            return self
        }
        var named = self
        named.name = earlierName ?? ""
        return named.hasAName ? named : nil
    }

    // The template as Haven stores it. The variables follow the text. A number that left the
    // text loses its variable. A new number gets a variable that asks for a text.
    public func cleaned() throws -> Template {
        let name = PlainText.name(name, longest: Self.longestName)
        guard !name.isEmpty else {
            throw TemplateError.emptyName
        }
        guard program != .other || tool.map(AITool.isID) == true else {
            throw TemplateError.unknownProgram
        }
        let text = TemplateText.cleaned(text)
        guard text.count <= Self.longestText else {
            throw TemplateError.textTooLong
        }

        var cleaned = self
        cleaned.name = name
        cleaned.icon = Self.isIconName(icon) ? icon : ""
        cleaned.tool = program == .other ? tool : nil
        cleaned.text = text
        cleaned.variables = Self.variables(for: text, from: variables).map { $0.cleaned() }
        if cleaned.project == nil {
            cleaned.group = nil
        }
        return cleaned
    }

    // The variables for a text: one for each number of the text. A number that the given
    // variables have keeps its variable. An editor shows them while the user types the text.
    public static func variables(for text: String, from variables: [TemplateVariable]) -> [TemplateVariable] {
        TemplateText.numbers(in: text).map { number in
            variables.first { $0.number == number } ?? TemplateVariable(number: number, question: TemplateVariable.standardQuestion(for: number))
        }
    }

    // The name goes into the state file of Haven. So it has only the characters of an icon name.
    private static func isIconName(_ name: String) -> Bool {
        !name.isEmpty && name.count <= longestIconName && name.allSatisfy { $0.isASCII && ($0.isLowercase || $0.isNumber || $0 == "-") }
    }

    // The name of what the template starts. A tool whose switch is off is not in the list of the
    // Haven, so it has only its id.
    public func programName(with tools: [AITool]?) -> String {
        switch program {
        case .terminal: "Terminal"
        case .claudeCode: "Claude Code"
        case .other: tools?.first { $0.id == tool }?.name ?? tool ?? "Terminal"
        }
    }

    // The text that Haven types, with the value of each variable in the place of its mark. A
    // mark without a value stays as it is.
    public func text(with values: [Int: String]) -> String {
        TemplateText.filled(text, with: values)
    }

    // True when each variable has a value that fits it.
    public func accepts(_ values: [Int: String]) -> Bool {
        variables.allSatisfy { $0.accepts(values[$0.number] ?? "") }
    }
}

public enum TemplateError: Error, Equatable, CustomStringConvertible {
    case emptyName
    case unknownProgram
    case textTooLong
    case tooManyTemplates

    public var description: String {
        switch self {
        case .emptyName: "A template needs a name."
        case .unknownProgram: "A template can only start a terminal or an AI tool."
        case .textTooLong: "This text is too long for a template. A template can have up to \(Template.longestText) characters."
        case .tooManyTemplates: "You can have up to \(TemplateList.mostTemplates) templates. Delete a template first."
        }
    }
}

// One value that Portal asks for at the start of a session.
public struct TemplateVariable: Codable, Equatable, Sendable, Identifiable {
    public enum Kind: String, Codable, Sendable, CaseIterable {
        // Digits only, such as the number of a ticket.
        case number
        case text
        // One of the choices of the variable.
        case choice
    }

    public static let longestQuestion = 64
    public static let longestChoice = 64
    public static let mostChoices = 20
    public static let longestValue = 1_000

    // The number of the mark in the text: 1 for `{1}`.
    public var number: Int
    // What Portal shows above the field for the value.
    public var question: String
    public var kind: Kind
    // Only for the kind `choice`. The first one is the choice at the start. The choices stay
    // when the kind changes, so a change back loses nothing.
    public var choices: [String]

    public var id: Int { number }

    public init(number: Int, question: String = "", kind: Kind = .text, choices: [String] = []) {
        self.number = number
        self.question = question
        self.kind = kind
        self.choices = choices
    }

    public static func standardQuestion(for number: Int) -> String {
        "Value \(number)"
    }

    func cleaned() -> TemplateVariable {
        var cleaned = self
        let question = question.trimmingCharacters(in: .whitespacesAndNewlines)
        cleaned.question = question.isEmpty ? Self.standardQuestion(for: number) : String(question.prefix(Self.longestQuestion))

        var kept: [String] = []
        for choice in choices.map({ String(TemplateText.onOneLine($0).prefix(Self.longestChoice)) }) where !choice.isEmpty && !kept.contains(choice) {
            kept.append(choice)
        }
        cleaned.choices = Array(kept.prefix(Self.mostChoices))
        return cleaned
    }

    // A variable of the kind `choice` without a choice asks for a text. The user is then in the
    // middle of the change of the kind.
    public var asksForAChoice: Bool {
        kind == .choice && !choices.isEmpty
    }

    // The value of the field before the user changes it.
    public var firstValue: String {
        asksForAChoice ? choices[0] : ""
    }

    public func accepts(_ value: String) -> Bool {
        guard !value.isEmpty, value.count <= Self.longestValue else {
            return false
        }
        if asksForAChoice {
            return choices.contains(value)
        }
        switch kind {
        case .number: return value.allSatisfy { $0.isASCII && $0.isNumber }
        case .text, .choice: return !value.trimmingCharacters(in: .whitespaces).isEmpty
        }
    }
}

// How Portal sorts the templates of the user. The fixed templates are always first.
public enum TemplateOrder: String, Codable, Sendable {
    case byName = "by_name"
    case byHand = "by_hand"
}

// An AI tool of an adapter that a Haven can start, such as Codex. Claude Code is not one of these: each
// Haven can start it.
public struct AITool: Codable, Equatable, Hashable, Sendable, Identifiable {
    private static let longestID = 64

    public var id: String
    public var name: String
    // True for a tool that also runs a command in the middle of a prompt. Nil for a different tool, and from
    // a Haven of before this field.
    public var runsCommandsAnywhere: Bool?

    public init(id: String, name: String, runsCommandsAnywhere: Bool? = nil) {
        self.id = id
        self.name = name
        self.runsCommandsAnywhere = runsCommandsAnywhere
    }

    static func isID(_ text: String) -> Bool {
        !text.isEmpty && text.count <= longestID && text.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
    }
}

// The templates of one Haven. Their order here is the order that the user set by hand.
public struct TemplateList: Codable, Equatable, Sendable {
    public static let mostTemplates = 100

    public var templates: [Template]
    public var order: TemplateOrder
    // The AI tools whose switch is on in the Haven app, next to Claude Code. A new session or a template
    // can start them. Haven fills this in when it sends the list, and it is not in the state file. Nil
    // from a Haven of before this field.
    public var tools: [AITool]?

    public init(templates: [Template] = [], order: TemplateOrder = .byName, tools: [AITool]? = nil) {
        self.templates = templates
        self.order = order
        self.tools = tools
    }

    // The templates as a list shows them.
    public var sorted: [Template] {
        switch order {
        case .byHand:
            templates
        case .byName:
            templates.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }
    }

    public mutating func save(_ template: Template) throws {
        let template = try template.cleaned()
        if let index = templates.firstIndex(where: { $0.id == template.id }) {
            templates[index] = template
            return
        }
        guard templates.count < Self.mostTemplates else {
            throw TemplateError.tooManyTemplates
        }
        templates.append(template)
    }

    public mutating func remove(_ id: UUID) {
        templates.removeAll { $0.id == id }
    }

    // Puts the given templates first, in the given order. A template that is not in the list of
    // the user keeps its place after them. A different device can add one at the same moment.
    public mutating func put(first ids: [UUID]) {
        var first: [Template] = []
        for id in ids {
            if let template = templates.first(where: { $0.id == id }), !first.contains(where: { $0.id == id }) {
                first.append(template)
            }
        }
        templates = first + templates.filter { template in !first.contains { $0.id == template.id } }
    }

    // A removed project is no fixed project anymore. Its templates then ask at the start.
    public mutating func forgetProject(_ id: UUID) {
        for index in templates.indices where templates[index].project == id {
            templates[index].project = nil
            templates[index].group = nil
        }
    }

    public mutating func forgetGroup(_ id: UUID) {
        for index in templates.indices where templates[index].group == id {
            templates[index].group = nil
        }
    }
}

// The text of a template and the marks in it.
public enum TemplateText {
    // One part of a text: plain text, or the mark of a variable.
    public enum Part: Equatable, Sendable {
        case text(String)
        case mark(Int)
    }

    // The text in parts, in the order of the text. So an editor can show each mark as a token.
    public static func parts(of text: String) -> [Part] {
        var parts: [Part] = []
        var plain = ""
        var rest = Substring(text)

        while let open = rest.firstIndex(of: "{") {
            plain += rest[..<open]
            let afterOpen = rest.index(after: open)
            guard let close = rest[afterOpen...].firstIndex(of: "}"), let number = number(of: rest[afterOpen..<close]) else {
                plain.append("{")
                rest = rest[afterOpen...]
                continue
            }
            if !plain.isEmpty {
                parts.append(.text(plain))
                plain = ""
            }
            parts.append(.mark(number))
            rest = rest[rest.index(after: close)...]
        }

        plain += rest
        if !plain.isEmpty {
            parts.append(.text(plain))
        }
        return parts
    }

    // The numbers of the marks in the text, each one time, from low to high.
    public static func numbers(in text: String) -> [Int] {
        let numbers = parts(of: text).compactMap { part in
            if case .mark(let number) = part {
                return number
            }
            return nil
        }
        return Set(numbers).sorted()
    }

    // Each mark gets its value in one pass. So a value with a mark in it stays as the user
    // typed it.
    public static func filled(_ text: String, with values: [Int: String]) -> String {
        parts(of: text).map { part in
            switch part {
            case .text(let text): text
            case .mark(let number): values[number] ?? mark(number)
            }
        }
        .joined()
    }

    public static func mark(_ number: Int) -> String {
        "{\(number)}"
    }

    // The text that the user typed, after the editor of a text field wrote its characters. Nil
    // when the write is no change of the user: the editor of the system writes each change two
    // times, and it writes when only the cursor moved.
    //
    // The characters that the editor had tell if the user changed them. The text of the template
    // does not tell it. A different device can give the template a new text in the same moment,
    // and a text that the editor only showed would then count as typed and go back to Haven.
    public static func typed(written: String, inAnEditorWith had: String) -> String? {
        written == had ? nil : written
    }

    // A text as Haven stores it and types it: with one kind of line end and without a control
    // character. A control character in a typed text is a key, such as Escape or Ctrl+C.
    public static func cleaned(_ text: String) -> String {
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        var scalars = String.UnicodeScalarView()
        for scalar in lines.unicodeScalars where scalar == "\n" || scalar == "\t" || scalar.properties.generalCategory != .control {
            scalars.append(scalar)
        }
        return String(scalars)
    }

    static func onOneLine(_ text: String) -> String {
        cleaned(text).split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces)
    }

    // A mark has the digits of a number from 1 to the highest number, with no zero before it.
    private static func number(of digits: Substring) -> Int? {
        guard !digits.isEmpty, digits.count <= 2, digits.first != "0", digits.allSatisfy({ $0.isASCII && $0.isNumber }) else {
            return nil
        }
        guard let number = Int(digits), number <= Template.highestNumber else {
            return nil
        }
        return number
    }
}
