import Foundation
import HavenLink

// The setting "New session" of Portal for the Mac: the template that a new session starts with,
// with no window. The setting has no value when Portal asks every time. The drawing is "Settings ·
// Mac · New session starts at once".
public enum NewSessionChoice: Codable, Hashable, Sendable {
    case terminal
    case claudeCode
    // An AI tool that the user turned on in the Haven app.
    case tool(AITool)
    // Each Haven has its own templates. The name finds the template on a different Haven.
    case ofTheUser(UUID, name: String)

    public var name: String {
        switch self {
        case .terminal: "Terminal"
        case .claudeCode: "Claude Code"
        case .tool(let tool): tool.name
        case .ofTheUser(_, let name): name
        }
    }

    // The chosen template of the user in the templates of one Haven: the same template, or a
    // template with the same name. Nil for a fixed template.
    public func template(in templates: TemplateList?) -> Template? {
        guard case .ofTheUser(let id, let name) = self else {
            return nil
        }
        let all = templates?.sorted ?? []
        return all.first { $0.id == id } ?? all.first { $0.name == name }
    }

    // What the setting offers: the fixed templates and each template of the user that can start at
    // once. A template with a variable asks for its value in the window, so it is not here. An AI
    // tool of two Havens is one choice, and templates with the same name are one too. `havens` are
    // the templates of each Haven, with nil for a Haven that gave none.
    public static func offered(by havens: [TemplateList?]) -> [NewSessionChoice] {
        var ids: Set<String> = []
        let tools = havens.flatMap { $0?.tools ?? [] }
            .filter { ids.insert($0.id).inserted }
            .map(NewSessionChoice.tool)
        var names: Set<String> = []
        let ofTheUser = havens.flatMap { $0?.sorted ?? [] }
            .filter { $0.variables.isEmpty && names.insert($0.name).inserted }
            .map { NewSessionChoice.ofTheUser($0.id, name: $0.name) }
        return [.terminal, .claudeCode] + tools + ofTheUser
    }

    // The choice as the setting shows it. Nil means "Ask every time": also for a template that is
    // gone, and for a template that got a variable, because Portal then opens the window. A Haven
    // that gave no templates yet can still have the template, so the choice then stays. The same
    // goes for an AI tool that the user turned off.
    public func shown(for havens: [TemplateList?]) -> NewSessionChoice? {
        if case .tool(let tool) = self {
            let offered = havens.lazy.compactMap { $0?.tools?.first { $0.id == tool.id } }.first
            return offered.map(NewSessionChoice.tool) ?? (havens.contains { $0 == nil } ? self : nil)
        }
        guard case .ofTheUser = self else {
            return self
        }
        guard let template = havens.lazy.compactMap({ self.template(in: $0) }).first else {
            return havens.contains { $0 == nil } ? self : nil
        }
        return Self.offered(by: havens).first { $0.isOfTheUser && $0.name == template.name }
    }

    private var isOfTheUser: Bool {
        if case .ofTheUser = self {
            return true
        }
        return false
    }
}

extension NewTerminalPlace {
    // The place of a session that starts with a template. A template can have a fixed project and a
    // group of it. A project that this Haven does not have changes nothing.
    public func place(of template: Template?, in snapshot: HavenSnapshot) -> NewTerminalPlace {
        guard let project = template?.project.flatMap(snapshot.project) else {
            return self
        }
        return NewTerminalPlace(haven: haven, project: project.id, group: project.group(template?.group)?.id)
    }
}
