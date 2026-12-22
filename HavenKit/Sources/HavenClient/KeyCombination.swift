import Foundation

// A key that the user holds while a different key goes down. The order is the order in a label
// and in a name.
public enum HeldKey: String, CaseIterable, Sendable {
    case control
    case alt
    case shift

    // The text on its button in the settings.
    public var label: String {
        switch self {
        case .control: "ctrl"
        case .alt: "alt"
        case .shift: "shift"
        }
    }

    public var name: String {
        switch self {
        case .control: "Control"
        case .alt: "Alt"
        case .shift: "Shift"
        }
    }

    var symbol: String {
        switch self {
        case .control: "⌃"
        case .alt: "⌥"
        case .shift: "⇧"
        }
    }
}

// A key that types no character that the user can see. The raw value is in the settings of the
// iPhone, so it must not change. The order is the order of the list "Choose a key".
public enum NamedKey: String, CaseIterable, Sendable {
    case enter
    case tab
    case escape
    case space
    case backspace
    case delete
    case left
    case up
    case down
    case right
    case home
    case end
    case pageUp = "page_up"
    case pageDown = "page_down"
    case f1, f2, f3, f4, f5, f6, f7, f8, f9, f10, f11, f12

    public var name: String {
        switch self {
        case .enter: "Enter"
        case .tab: "Tab"
        case .escape: "Escape"
        case .space: "Space"
        case .backspace: "Backspace"
        case .delete: "Delete"
        case .left: "Left arrow"
        case .up: "Up arrow"
        case .down: "Down arrow"
        case .right: "Right arrow"
        case .home: "Home"
        case .end: "End"
        case .pageUp: "Page up"
        case .pageDown: "Page down"
        case .f1, .f2, .f3, .f4, .f5, .f6, .f7, .f8, .f9, .f10, .f11, .f12: rawValue.uppercased()
        }
    }

    // The same text as on the ready keys, where there is one.
    var label: String {
        switch self {
        case .enter: "⏎"
        case .tab: "tab"
        case .escape: "esc"
        case .space: "space"
        case .backspace: "⌫"
        case .delete: "⌦"
        case .left: "←"
        case .up: "↑"
        case .down: "↓"
        case .right: "→"
        case .home: "home"
        case .end: "end"
        case .pageUp: "pgup"
        case .pageDown: "pgdn"
        case .f1, .f2, .f3, .f4, .f5, .f6, .f7, .f8, .f9, .f10, .f11, .f12: rawValue.uppercased()
        }
    }

    var repeats: Bool {
        switch self {
        case .left, .up, .down, .right, .backspace, .delete: true
        default: false
        }
    }
}

public enum PressedKey: Hashable, Sendable {
    // One letter, number or symbol, as the user typed it.
    case character(Character)
    case named(NamedKey)

    // The last character of a text field, so a new character takes the place of the old one.
    // Nil for a text without a character that a key can have.
    public init?(typed text: String) {
        guard let last = text.last(where: { !$0.isNewline }) else {
            return nil
        }
        if last == " " {
            self = .named(.space)
            return
        }
        // The keyboard of iOS makes a curly quote of a straight one. A shell needs the straight one.
        let character = Self.straightQuotes[last] ?? last
        guard Self.isVisible(character) else {
            return nil
        }
        self = .character(character)
    }

    private static let straightQuotes: [Character: Character] = ["\u{2018}": "'", "\u{2019}": "'", "\u{201C}": "\"", "\u{201D}": "\""]

    static func isVisible(_ character: Character) -> Bool {
        !character.isWhitespace && !character.unicodeScalars.contains { $0.properties.generalCategory == .control }
    }
}

// What a key of the user does: the user holds no key, one key or more keys, and presses one key.
public struct KeyCombination: Hashable, Sendable {
    public var held: Set<HeldKey>
    public var pressed: PressedKey

    public init(held: Set<HeldKey> = [], pressed: PressedKey) {
        self.held = held
        self.pressed = pressed
    }

    // What goes to the session.
    public enum Action: Hashable, Sendable {
        // A character that the user could type on the keyboard of iOS.
        case text(String)
        // A character as a key of a keyboard, because the user holds a key with it.
        case character(Character, held: Set<HeldKey>)
        case key(NamedKey, held: Set<HeldKey>)
    }

    public var action: Action {
        switch pressed {
        case .named(let key):
            .key(key, held: held)
        case .character(let character) where held.isEmpty:
            .text(String(character))
        // "A" with ctrl is Control and A, as the label says. It is not Control, Shift and A.
        case .character(let character):
            .character(character.isASCII ? Character(character.lowercased()) : character, held: held)
        }
    }

    // The engine knows the keys of an American keyboard. A different character, such as "é", has
    // no key there. So it works only as a text.
    public var isPossible: Bool {
        guard case .character(let character) = pressed, !held.isEmpty else {
            return true
        }
        return character.isASCII && PressedKey.isVisible(character)
    }

    // The text on a key that shows its combination, such as "⌃A" and "⇧⏎".
    public var label: String {
        heldInOrder.map(\.symbol).joined() + (pressedNamedKey?.label ?? pressedName)
    }

    // The name in the settings, such as "Control and A" and "Control, Shift and Left arrow".
    public var name: String {
        let held = heldInOrder.map(\.name).joined(separator: ", ")
        return held.isEmpty ? pressedName : "\(held) and \(pressedName)"
    }

    // The name of the pressed key alone. A letter without a held key goes as the user typed it.
    // With a held key, it has the upper case of the keys of a keyboard.
    public var pressedName: String {
        switch pressed {
        case .named(let key): key.name
        case .character(let character) where held.isEmpty || !character.isASCII: String(character)
        case .character(let character): character.uppercased()
        }
    }

    var repeats: Bool {
        pressedNamedKey?.repeats ?? false
    }

    private var pressedNamedKey: NamedKey? {
        guard case .named(let key) = pressed else {
            return nil
        }
        return key
    }

    private var heldInOrder: [HeldKey] {
        HeldKey.allCases.filter(held.contains)
    }
}
