import Foundation
import HavenAdapters
import Observation

// The AI tools on this Mac that Haven has an adapter for, with the switch of each one. A tool
// with its switch on has the plugin that reports what a session does.
@Observable
final class AITools {
    struct Tool: Identifiable, Equatable {
        let id: String
        let name: String
        // What the switch shows. In the first run, the user can change it before Haven does the work.
        var isOn: Bool
        // The tool has the plugin now.
        var hasPlugin: Bool
        // Haven tried to add the plugin, and the tool does not have it.
        var couldNotAdd = false
        var isBusy = false
    }

    // True after the user left the step AI tools of the first run with "Continue", or changed a
    // switch in the settings. Before that, the switch of each tool starts on in the first run.
    // After it, a switch shows what the tool has. So a first run that the user did not complete
    // does not add a plugin that the user refused.
    private static let choiceIsMadeKey = "aiToolsChoiceIsMade"

    private(set) var tools: [Tool] = []
    // False until the first look at this Mac is done. Before that, the list says nothing.
    private(set) var isLoaded = false
    private(set) var isLooking = false
    // The ids of the tools that gave no answer and that the list does not have. So the list can miss a
    // tool that is on this Mac.
    private(set) var toolsWithNoAnswer: [String] = []

    private let adapters = Adapters.standard()

    // A line of the settings. A tool that gave no answer has its place between the others.
    enum Line: Identifiable {
        case tool(Tool)
        case noAnswer(id: String, name: String)

        var id: String {
            switch self {
            case .tool(let tool): tool.id
            case .noAnswer(let id, _): id
            }
        }
    }

    var lines: [Line] {
        adapters.all.compactMap { adapter in
            if let tool = tools.first(where: { $0.id == adapter.id }) {
                return .tool(tool)
            }
            return toolsWithNoAnswer.contains(adapter.id) ? .noAnswer(id: adapter.id, name: adapter.name) : nil
        }
    }

    var isBusy: Bool {
        tools.contains(where: \.isBusy)
    }

    // False while a look or a change of a plugin runs. The user then changes no switch.
    var takesAChange: Bool {
        isLoaded && !isLooking && !isBusy
    }

    var toolThatCouldNotGetThePlugin: Tool? {
        tools.first(where: \.couldNotAdd)
    }

    // The names of the tools that Haven has an adapter for, as in "Claude Code, Codex and Antigravity CLI".
    // The list format of Foundation puts a comma before "and", and the other texts have none there.
    var knownToolNames: String {
        Self.list(adapters.all.map(\.name))
    }

    var namesWithNoAnswer: String {
        Self.list(adapters.all.filter { toolsWithNoAnswer.contains($0.id) }.map(\.name))
    }

    private static func list(_ names: [String]) -> String {
        guard let last = names.last, names.count > 1 else {
            return names.first ?? ""
        }
        return "\(names.dropLast().joined(separator: ", ")) and \(last)"
    }

    // Looks which tools this Mac has and which of them have the plugin. In the first run of a
    // new user, the switch of each tool starts on until the user made a choice. The look
    // replaces the list. So a view lets the user change no switch while `isLooking` is true.
    func look() async {
        #if DEBUG
        if let sample = DebugLaunch.sampleAITools {
            tools = sample
            toolsWithNoAnswer = DebugLaunch.sampleAIToolsWithNoAnswer
            isLoaded = DebugLaunch.sampleAIToolsName != "looking"
            return
        }
        #endif
        guard !isLooking, !isBusy else {
            return
        }
        isLooking = true
        defer { isLooking = false }

        let turnsEachToolOn = !HavenModel.firstRunIsDone && !UserDefaults.standard.bool(forKey: Self.choiceIsMadeKey)
        var found: [Tool] = []
        var withNoAnswer: [String] = []
        let states = await adapters.states()
        for adapter in adapters.all {
            let earlier = tools.first { $0.id == adapter.id }
            let hasPlugin: Bool
            switch states[adapter.id] ?? .unknown {
            case .toolNotFound:
                continue
            case .unknown:
                // The tool stays as the list has it.
                if let earlier {
                    found.append(earlier)
                } else {
                    withNoAnswer.append(adapter.id)
                }
                continue
            case .on:
                hasPlugin = true
            case .off:
                hasPlugin = false
            }
            // A tool that did not take its plugin keeps its switch on, with the message about it.
            let couldNotAdd = !hasPlugin && earlier?.couldNotAdd == true
            // A choice of the first run that Haven did not carry out yet stays.
            let choice = earlier.flatMap { $0.hasPlugin == hasPlugin ? $0.isOn : nil }
            found.append(Tool(
                id: adapter.id,
                name: adapter.name,
                isOn: choice ?? (hasPlugin || turnsEachToolOn || couldNotAdd),
                hasPlugin: hasPlugin,
                couldNotAdd: couldNotAdd
            ))
        }
        tools = found
        toolsWithNoAnswer = withNoAnswer
        isLoaded = true
    }

    // The switch of the first run. Haven does the work when the user continues.
    func choose(_ id: String, isOn: Bool) {
        change(id) { tool in
            tool.isOn = isOn
            tool.couldNotAdd = false
        }
    }

    // The switch of the settings. Haven does the work at once.
    func turn(_ id: String, on isOn: Bool) async -> Tool? {
        choose(id, isOn: isOn)
        return await apply(only: id)
    }

    // Gives each tool, or only this one, what its switch says. A tool that did not take the plugin
    // shows that with `couldNotAdd`. The result is a tool that still has the plugin after a removal.
    // Its switch is on again.
    @discardableResult
    func apply(only id: String? = nil) async -> Tool? {
        #if DEBUG
        guard DebugLaunch.sampleAITools == nil else {
            return nil
        }
        #endif
        UserDefaults.standard.set(true, forKey: Self.choiceIsMadeKey)

        var keptThePlugin: Tool?
        for tool in tools where tool.isOn != tool.hasPlugin && !tool.isBusy {
            guard id == nil || tool.id == id, let adapter = adapters.all.first(where: { $0.id == tool.id }) else {
                continue
            }
            change(tool.id) { $0.isBusy = true }
            let state = tool.isOn ? await adapters.turnOn(adapter) : await adapters.turnOff(adapter)
            change(tool.id) { changed in
                changed.isBusy = false
                // Without an answer of the check, a removal counts as failed.
                changed.hasPlugin = state == .on || (state == .unknown && !changed.isOn)
                changed.couldNotAdd = changed.isOn && !changed.hasPlugin
                if !changed.isOn, changed.hasPlugin {
                    changed.isOn = true
                    keptThePlugin = changed
                }
            }
        }
        return keptThePlugin
    }

    static func forgetTheChoice() {
        UserDefaults.standard.removeObject(forKey: choiceIsMadeKey)
    }

    // A new version of Haven can have a new version of a plugin.
    func bringPluginsUpToDate() {
        let adapters = adapters
        Task.detached(priority: .utility) {
            await adapters.bringCopiesUpToDate()
        }
    }

    static func removalProblem(with tool: Tool) -> String {
        "The plugin couldn't be removed from \(tool.name). You can also remove it in \(tool.name) itself."
    }

    private func change(_ id: String, _ change: (inout Tool) -> Void) {
        guard let index = tools.firstIndex(where: { $0.id == id }) else {
            return
        }
        change(&tools[index])
    }
}
