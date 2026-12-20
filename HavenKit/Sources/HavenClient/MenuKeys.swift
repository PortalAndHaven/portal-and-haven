import Foundation

// A key with its modifier keys, of a menu item or of a key press.
public struct KeyWithModifiers: Hashable, Sendable {
    public let key: String
    public let command: Bool
    public let shift: Bool
    public let option: Bool
    public let control: Bool

    // A capital letter is the letter with Shift. A menu item writes it that way, and a key press
    // with Shift gives the capital letter.
    public init(_ key: String, command: Bool = true, shift: Bool = false, option: Bool = false, control: Bool = false) {
        let lower = key.lowercased()
        self.key = lower
        self.command = command
        self.shift = shift || (key != lower && key.allSatisfy(\.isLetter))
        self.option = option
        self.control = control
    }
}

// The key of one item of the menu bar, and the name of the action of that item. An item that is
// off has no action.
public struct MenuItemKey: Equatable, Sendable {
    public let key: KeyWithModifiers
    public let action: String?

    public init(key: KeyWithModifiers, action: String?) {
        self.key = key
        self.action = action
    }
}

// Who gets a key while a terminal has the keyboard.
public enum TerminalKeyOwner: Equatable, Sendable {
    case menu
    case terminal
}

// The terminal engine takes each key that has a binding in Ghostty, before the menu bar gets the
// key. Ghostty binds some keys to actions of its own app, such as its settings file. A menu item
// of Portal with such a key then never ran. So the terminal asks here first.
public enum MenuKeys {
    // The editing commands of the Edit menu. In a terminal these are keys of the engine: it
    // copies, pastes and selects by itself, and the undo of the window is not for the terminal.
    public static let editingActions: Set<String> = [
        "undo:", "redo:", "cut:", "copy:", "paste:", "pasteAsPlainText:", "delete:", "selectAll:",
    ]

    // The menu owns a key with Command that one of its items has, also when that item is off.
    // macOS takes the key of an item that is off and does nothing with it. Each other key is
    // for the terminal.
    public static func owner(of pressed: KeyWithModifiers, in items: [MenuItemKey]) -> TerminalKeyOwner {
        guard pressed.command else {
            return .terminal
        }
        let isOfTheMenu = items.contains { item in
            item.key == pressed && !editingActions.contains(item.action ?? "")
        }
        return isOfTheMenu ? .menu : .terminal
    }
}
