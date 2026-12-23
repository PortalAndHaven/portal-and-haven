import Foundation

// One key that a client presses in a session through Haven, such as `enter`, `ctrl+c` or `1`. The
// text of a key is its form on the command line, in the MCP server and in a message to the keeper.
package struct KeyPress: Hashable, Sendable {
    package enum Key: Hashable, Sendable {
        case named(Name)
        case character(Character)
    }

    package enum Name: String, CaseIterable, Sendable {
        case enter
        case escape
        case tab
        case space
        case backspace
        case up
        case down
        case left
        case right
        case home
        case end
        case pageUp = "page-up"
        case pageDown = "page-down"
    }

    package enum Modifier: String, CaseIterable, Sendable {
        case ctrl
        case shift
        case option
    }

    package var key: Key
    package var modifiers: Set<Modifier>

    package init(_ name: Name, modifiers: Set<Modifier> = []) {
        key = .named(name)
        self.modifiers = modifiers
    }

    // Nil for a text that is no key. A capital letter alone is the letter with Shift. People write
    // a key with Ctrl or Option in capital letters too, such as "Ctrl+C". That is no Shift.
    package init?(_ text: String) {
        var rest = Substring(text)
        var modifiers: Set<Modifier> = []
        while let plus = rest.dropFirst().firstIndex(of: "+") {
            guard let modifier = Self.modifier(rest[..<plus]), modifiers.insert(modifier).inserted else {
                return nil
            }
            rest = rest[rest.index(after: plus)...]
        }

        if let name = Self.name(rest) {
            key = .named(name)
        } else {
            guard rest.count == 1, let character = rest.first, !character.isWhitespace, !character.unicodeScalars.contains(where: { $0.properties.generalCategory == .control }) else {
                return nil
            }
            let isAShortcut = modifiers.contains(.ctrl) || modifiers.contains(.option)
            if character.isUppercase, !isAShortcut {
                modifiers.insert(.shift)
            }
            key = .character(modifiers.contains(.shift) ? character.uppercase : character.lowercase)
        }
        self.modifiers = modifiers
    }

    package var text: String {
        let start = Modifier.allCases.filter(modifiers.contains).map { "\($0.rawValue)+" }.joined()
        switch key {
        case .named(let name): return start + name.rawValue
        case .character(let character): return start + String(character)
        }
    }

    // True for a key that only moves in what the program shows, so it answers no question. Claude
    // Code takes shift+tab as an answer.
    package var movesOnly: Bool {
        switch key {
        case .named(.up), .named(.down), .named(.left), .named(.right), .named(.home), .named(.end), .named(.pageUp), .named(.pageDown): true
        case .named(.tab): !modifiers.contains(.shift)
        case .named, .character: false
        }
    }

    // For a help text and for the reason of a refusal.
    package static let examples = "enter, escape, tab, shift+tab, space, backspace, up, down, left, right, page-up, page-down, ctrl+c, or one character such as 1 or y"

    private static func name(_ text: Substring) -> Name? {
        let lowercased = text.lowercased()
        return Name(rawValue: lowercased) ?? otherNames[lowercased]
    }

    private static func modifier(_ text: Substring) -> Modifier? {
        let lowercased = text.lowercased()
        return Modifier(rawValue: lowercased) ?? otherModifiers[lowercased]
    }

    private static let otherNames: [String: Name] = [
        "return": .enter,
        "esc": .escape,
        "pageup": .pageUp,
        "pagedown": .pageDown,
    ]

    private static let otherModifiers: [String: Modifier] = [
        "control": .ctrl,
        "alt": .option,
        "opt": .option,
    ]
}

private extension Character {
    // Some letters have no single character in the other form, such as "ß".
    var uppercase: Character {
        uppercased().count == 1 ? Character(uppercased()) : self
    }

    var lowercase: Character {
        lowercased().count == 1 ? Character(lowercased()) : self
    }
}

extension KeyPress: Codable {
    package init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let text = try container.decode(String.self)
        guard let press = KeyPress(text) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "\(text) is no key.")
        }
        self = press
    }

    package func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(text)
    }
}
