import Foundation
import HavenLink
import SwiftUI

// The icons that the user can give to a template. A Haven stores the name of the icon.
enum TemplateIcon: String, CaseIterable, Identifiable {
    case zap
    case ticket
    case wrench
    case gitPullRequest = "git-pull-request"
    case bug
    case rocket
    case flaskConical = "flask-conical"
    case search
    case bookOpen = "book-open"
    case messageSquare = "message-square"
    case database
    case sparkles

    // A template with no icon, or with an icon of a newer Portal, shows the first icon.
    init(of template: Template) {
        self = TemplateIcon(rawValue: template.icon) ?? .zap
    }

    var id: String { rawValue }

    var image: ImageResource {
        switch self {
        case .zap: .zap
        case .ticket: .ticket
        case .wrench: .wrench
        case .gitPullRequest: .gitPullRequest
        case .bug: .bug
        case .rocket: .rocket
        case .flaskConical: .flaskConical
        case .search: .search
        case .bookOpen: .bookOpen
        case .messageSquare: .messageSquare
        case .database: .database
        case .sparkles: .sparkles
        }
    }

    // The name of the icon for VoiceOver.
    var name: String {
        switch self {
        case .zap: "Lightning"
        case .ticket: "Ticket"
        case .wrench: "Wrench"
        case .gitPullRequest: "Pull request"
        case .bug: "Bug"
        case .rocket: "Rocket"
        case .flaskConical: "Flask"
        case .search: "Magnifying glass"
        case .bookOpen: "Book"
        case .messageSquare: "Message"
        case .database: "Database"
        case .sparkles: "Sparkles"
        }
    }
}

// One choice of the field "Program" of a template.
struct TemplateProgram: Hashable, Identifiable {
    let program: SessionProgram
    // The id of an AI tool that the user turned on in the Haven app.
    let tool: String?
    let name: String

    var id: String { tool ?? program.rawValue }

    // Terminal comes last. A template can have a tool that the user turned off in the Haven app. That
    // tool stays in the list, so the field shows what the template starts.
    static func all(for template: Template, with tools: [AITool]?) -> [TemplateProgram] {
        let own = TemplateProgram(of: template, with: tools)
        var programs = [TemplateProgram(program: .claudeCode, tool: nil, name: "Claude Code")]
        programs += (tools ?? []).map { TemplateProgram(program: .other, tool: $0.id, name: $0.name) }
        if own.program == .other, !programs.contains(own) {
            programs.append(own)
        }
        return programs + [TemplateProgram(program: .terminal, tool: nil, name: "Terminal")]
    }
}

extension TemplateProgram {
    init(of template: Template, with tools: [AITool]?) {
        self.init(program: template.program, tool: template.tool, name: template.programName(with: tools))
    }
}

extension TemplateVariable.Kind {
    var name: String {
        switch self {
        case .number: "Number"
        case .text: "Text"
        case .choice: "Choice"
        }
    }
}

extension Template {
    // A new template as its screen shows it first. The field of the name is empty, and Portal
    // saves the template only when the user gave it a name.
    static func new() -> Template {
        Template(name: "", icon: TemplateIcon.zap.rawValue, program: .claudeCode)
    }

    mutating func start(_ choice: TemplateProgram) {
        program = choice.program
        tool = choice.tool
    }

    // The first line of the text, for a list of templates. The dots show that the text has
    // more lines.
    var textPreview: String {
        let lines = text.split(whereSeparator: \.isNewline)
        guard let first = lines.first else {
            return ""
        }
        return lines.count > 1 ? "\(first)..." : String(first)
    }
}

// The texts of the question "Delete ...?". Portal for the Mac and for the iPhone ask it.
enum TemplateQuestion {
    static func deleteTitle(for name: String) -> String {
        "Delete \(name)?"
    }

    static let deleteMessage = "The template is deleted from every device. Sessions that it started keep running."
}

// The variables of a template while the user types its text. A variable whose mark left the
// text comes back with its question, its type and its choices when the mark comes back, for
// example after a cut and a paste.
struct VariableMemory {
    private var known: [Int: TemplateVariable] = [:]

    mutating func variables(for text: String, from current: [TemplateVariable]) -> [TemplateVariable] {
        for variable in current {
            known[variable.number] = variable
        }
        return Template.variables(for: text, from: Array(known.values))
    }
}

// Why Portal sent no request about a template.
enum TemplateProblem: LocalizedError {
    // Haven gave no templates with its state, so it is a Haven of before the templates.
    case havenIsTooOld

    var errorDescription: String? {
        "This Haven can't save templates yet. To use templates, update Haven on your Mac."
    }
}

// One row of the step "Template" of "New session": a fixed template, or a template of the user. The
// AI tools that the user turned on in the Haven app are fixed templates too.
enum StartTemplate: Identifiable, Equatable {
    case terminal
    case claudeCode
    case tool(AITool)
    case ofTheUser(Template, programName: String)

    static let detailOfATool = "Starts empty · turned on in Haven"

    // The fixed templates come first, in each list.
    static func all(with templates: TemplateList?) -> [StartTemplate] {
        [.terminal, .claudeCode] + (templates?.tools ?? []).map(StartTemplate.tool) + (templates?.sorted ?? []).map { ofTheUser($0, in: templates) }
    }

    static func ofTheUser(_ template: Template, in templates: TemplateList?) -> StartTemplate {
        .ofTheUser(template, programName: template.programName(with: templates?.tools))
    }

    var id: String {
        switch self {
        case .terminal: "terminal"
        case .claudeCode: "claude-code"
        case .tool(let tool): tool.id
        case .ofTheUser(let template, _): template.id.uuidString
        }
    }

    var title: String {
        switch self {
        case .terminal: "Terminal"
        case .claudeCode: "Claude Code"
        case .tool(let tool): tool.name
        case .ofTheUser(let template, _): template.name
        }
    }

    var detail: String {
        switch self {
        case .terminal: "A plain shell · always available"
        case .claudeCode: "Starts empty · always available"
        case .tool: Self.detailOfATool
        case .ofTheUser(let template, let programName): "\(programName) · \(Self.whatItDoes(template))"
        }
    }

    var icon: ImageResource {
        switch self {
        case .terminal: .terminal
        case .claudeCode, .tool: .squareTerminal
        case .ofTheUser(let template, _): TemplateIcon(of: template).image
        }
    }

    var program: SessionProgram {
        switch self {
        case .terminal: .terminal
        case .claudeCode: .claudeCode
        case .tool: .other
        case .ofTheUser(let template, _): template.program
        }
    }

    // The id of the AI tool, only with the program `other`.
    var tool: String? {
        switch self {
        case .terminal, .claudeCode: nil
        case .tool(let tool): tool.id
        case .ofTheUser(let template, _): template.tool
        }
    }

    var template: Template? {
        if case .ofTheUser(let template, _) = self {
            return template
        }
        return nil
    }

    var variables: [TemplateVariable] {
        template?.variables ?? []
    }

    // The values of the fields before the user changes them.
    var firstValues: [Int: String] {
        Dictionary(uniqueKeysWithValues: variables.map { ($0.number, $0.firstValue) })
    }

    // The values for the fields after a change of the template on a different device. A value
    // of a variable that is gone, or that its variable takes no more, does not stay.
    func valuesThatStillFit(_ values: [Int: String]) -> [Int: String] {
        Dictionary(uniqueKeysWithValues: variables.map { variable in
            let typed = values[variable.number] ?? ""
            return (variable.number, variable.accepts(typed) ? typed : variable.firstValue)
        })
    }

    // The text that Haven types at the start. Nil for a template without a text. A variable
    // that has no value yet shows as its mark, so the user sees where the value goes.
    func text(with values: [Int: String]) -> String? {
        guard let template, !template.text.isEmpty else {
            return nil
        }
        return template.text(with: values.filter { !$0.value.isEmpty })
    }

    func accepts(_ values: [Int: String]) -> Bool {
        template?.accepts(values) ?? true
    }

    // The title of the step with the values: the question of the only variable, or "Values".
    var valuesTitle: String? {
        switch variables.count {
        case 0: nil
        case 1: variables[0].question
        default: "Values"
        }
    }

    private static func whatItDoes(_ template: Template) -> String {
        switch template.variables.count {
        case 0: template.text.isEmpty ? "starts empty" : "sends its text"
        case 1: "asks for \(thing(of: template.variables[0]))"
        default: "asks for \(template.variables.count) values"
        }
    }

    // What a template with one variable asks for, such as "a number" or "a PR number". A short
    // question that is a name gives the words. Each other question gives the kind of the value.
    private static func thing(of variable: TemplateVariable) -> String {
        let words = variable.question.split(separator: " ")
        let isAName = !variable.question.contains("?") && words.count <= 3 && variable.question != TemplateVariable.standardQuestion(for: variable.number)
        guard isAName, let first = words.first, let letter = first.first else {
            switch variable.kind {
            case .number: return "a number"
            case .text: return "text"
            case .choice: return "a choice"
            }
        }

        // A word in capitals is a short form, such as PR. It stays as it is.
        let isShortForm = first.count > 1 && first.allSatisfy(\.isUppercase)
        let name = ([isShortForm ? String(first) : first.lowercased()] + words.dropFirst().map(String.init)).joined(separator: " ")
        return "\("aeiou".contains(letter.lowercased()) ? "an" : "a") \(name)"
    }
}
