import Foundation
import HavenAdapters
import Observation

// The switch "Use the haven command in your terminal" of the tab "Advanced" and of the first run.
// The shell files of the user hold the setting, so it is right also after the user changed them.
@Observable
final class TerminalCommandSetting {
    private enum Problem {
        case notAdded(file: String)
        case notRemoved(file: String)
    }

    static let files = "~/.zprofile and ~/.zshrc"

    private(set) var isAdded: Bool
    private var problem: Problem?

    private let command: TerminalCommand

    init() {
        #if DEBUG
        command = .standard(home: DebugLaunch.shellHome)
        #else
        command = .standard()
        #endif
        isAdded = command.isOn
    }

    var name: String { command.name }

    // The switch stays on when Haven could not add the command. The warning below it tells why.
    var isOn: Bool {
        if case .notAdded = problem {
            return true
        }
        return isAdded
    }

    var problemText: String? {
        switch problem {
        case .notAdded(let file): "Couldn't change \(file), so the \(name) command wasn't added."
        case .notRemoved(let file): "Couldn't change \(file), so the \(name) command wasn't removed."
        case nil: nil
        }
    }

    // False when a file did not take the change.
    @discardableResult
    func turn(on isOn: Bool) -> Bool {
        problem = nil
        do {
            try isOn ? command.turnOn() : command.turnOff()
        } catch {
            problem = isOn ? .notAdded(file: error.file) : .notRemoved(file: error.file)
        }
        isAdded = command.isOn
        return problem == nil
    }

    func tryAgain() {
        if case .notRemoved = problem {
            turn(on: false)
        } else {
            turn(on: true)
        }
    }

    func forgetTheProblem() {
        problem = nil
    }

    // The user can change the files while Haven runs.
    func refresh() {
        isAdded = command.isOn
    }

    func bringUpToDate() {
        command.bringUpToDate()
    }
}
