import Foundation

// The icons that a key of the user can show, in the order of the grid. The raw value is the name of
// the Lucide icon. It is in the settings of the iPhone, so it must not change.
public enum KeyIcon: String, CaseIterable, Sendable {
    case arrowLeftToLine = "arrow-left-to-line"
    case arrowRightToLine = "arrow-right-to-line"
    case cornerDownLeft = "corner-down-left"
    case delete
    case square
    case octagonX = "octagon-x"
    case play
    case pause
    case undo = "undo-2"
    case redo = "redo-2"
    case copy
    case clipboard
    case eraser
    case trash = "trash-2"
    case check
    case x
    case chevronsUp = "chevrons-up"
    case chevronsDown = "chevrons-down"
    case search
    case history
    case zap
    case star
    case list
    case sparkles

    // The name of the icon for VoiceOver.
    public var name: String {
        switch self {
        case .arrowLeftToLine: "Arrow to the start"
        case .arrowRightToLine: "Arrow to the end"
        case .cornerDownLeft: "Return"
        case .delete: "Backspace"
        case .square: "Square"
        case .octagonX: "Stop sign"
        case .play: "Play"
        case .pause: "Pause"
        case .undo: "Undo"
        case .redo: "Redo"
        case .copy: "Copy"
        case .clipboard: "Clipboard"
        case .eraser: "Eraser"
        case .trash: "Trash"
        case .check: "Check mark"
        case .x: "Cross"
        case .chevronsUp: "Double arrow up"
        case .chevronsDown: "Double arrow down"
        case .search: "Magnifying glass"
        case .history: "History"
        case .zap: "Lightning"
        case .star: "Star"
        case .list: "List"
        case .sparkles: "Sparkles"
        }
    }
}

// The word that a key of the user can show.
public enum KeyWord {
    public static let longest = 6

    // The text of the field while the user types.
    public static func shortened(_ typed: String) -> String {
        String(typed.filter { !$0.isNewline }.prefix(longest))
    }

    // The word for the key. Nil for a text without a visible character.
    public static func word(from typed: String) -> String? {
        let word = shortened(typed.trimmingCharacters(in: .whitespacesAndNewlines))
        return word.contains(where: PressedKey.isVisible) ? word : nil
    }
}

// What a key shows.
public enum KeyFace: Hashable, Sendable {
    case text(String)
    case icon(KeyIcon)
}

// A key that the user made for the row above the keyboard.
public struct OwnKey: Identifiable, Hashable, Sendable {
    // What the user chose for "Show".
    public enum Shows: Hashable, Sendable {
        case combination
        case word(String)
        case icon(KeyIcon)
    }

    public let id: UUID
    public var combination: KeyCombination
    public var shows: Shows

    public init(id: UUID = UUID(), combination: KeyCombination, shows: Shows = .combination) {
        self.id = id
        self.combination = combination
        self.shows = shows
    }

    public var face: KeyFace {
        switch shows {
        case .combination: .text(combination.label)
        case .word(let word): .text(word)
        case .icon(let icon): .icon(icon)
        }
    }
}

// The form of an own key in the settings of the iPhone: a JSON text for each key. So one damaged
// text takes no other key with it.
extension OwnKey {
    private struct Stored: Codable {
        var id: UUID
        var held: [String]
        // The pressed key has one of these two.
        var character: String?
        var key: String?
        // A key without these two shows its combination.
        var word: String?
        var icon: String?
    }

    // Nil for a text that gives no key that works, for example a key of a newer Portal. A key that
    // presses something different from what the user chose would be worse than no key.
    init?(stored text: String) {
        guard let stored = try? JSONDecoder().decode(Stored.self, from: Data(text.utf8)) else {
            return nil
        }
        let held = stored.held.compactMap(HeldKey.init)
        guard held.count == stored.held.count, let pressed = Self.pressedKey(of: stored) else {
            return nil
        }
        let combination = KeyCombination(held: Set(held), pressed: pressed)
        guard combination.isPossible else {
            return nil
        }
        self.init(id: stored.id, combination: combination, shows: Self.shows(of: stored))
    }

    private static func pressedKey(of stored: Stored) -> PressedKey? {
        if let key = stored.key {
            return NamedKey(rawValue: key).map(PressedKey.named)
        }
        guard let text = stored.character, text.count == 1, let character = text.first, PressedKey.isVisible(character) else {
            return nil
        }
        return .character(character)
    }

    // A word or an icon that this Portal cannot show gives a key with its combination. The key
    // still works then.
    private static func shows(of stored: Stored) -> Shows {
        if let word = stored.word.flatMap(KeyWord.word) {
            return .word(word)
        }
        if let icon = stored.icon.flatMap(KeyIcon.init) {
            return .icon(icon)
        }
        return .combination
    }

    var stored: String {
        var stored = Stored(id: id, held: HeldKey.allCases.filter(combination.held.contains).map(\.rawValue))
        switch combination.pressed {
        case .character(let character): stored.character = String(character)
        case .named(let key): stored.key = key.rawValue
        }
        switch shows {
        case .combination: break
        case .word(let word): stored.word = word
        case .icon(let icon): stored.icon = icon.rawValue
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return (try? encoder.encode(stored)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }
}
