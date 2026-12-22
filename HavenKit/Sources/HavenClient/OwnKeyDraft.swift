import Foundation

// The state of the sheets "New key" and "Edit key" while the user fills them in.
public struct OwnKeyDraft: Equatable, Sendable {
    public enum Show: CaseIterable, Sendable {
        case combination
        case word
        case icon

        public var name: String {
            switch self {
            case .combination: "Combination"
            case .word: "Word"
            case .icon: "Icon"
            }
        }
    }

    private let id: UUID
    public var held: Set<HeldKey>
    // Nil until the user chose a key.
    public var pressed: PressedKey?
    public var show: Show
    // The word and the icon stay when the user looks at a different choice of "Show".
    public var word: String
    public var icon: KeyIcon

    // Nil for a new key. The first icon of the grid is the icon until the user chooses one.
    public init(_ key: OwnKey? = nil) {
        id = key?.id ?? UUID()
        held = key?.combination.held ?? []
        pressed = key?.combination.pressed
        show = .combination
        word = ""
        icon = .arrowLeftToLine
        switch key?.shows {
        case .word(let word):
            show = .word
            self.word = word
        case .icon(let icon):
            show = .icon
            self.icon = icon
        case .combination, nil:
            break
        }
    }

    private var combination: KeyCombination? {
        pressed.map { KeyCombination(held: held, pressed: $0) }
    }

    // The value of the row "Press". Nil until the user chose a key.
    public var pressedName: String? {
        combination?.pressedName
    }

    // The character that has no key that works with ctrl, alt or shift. Nil for a combination
    // that is possible.
    public var characterThatCannotBeHeld: String? {
        guard let combination, !combination.isPossible else {
            return nil
        }
        return combination.pressedName
    }

    // What the key shows. Nil while the user did not choose enough.
    public var face: KeyFace? {
        switch show {
        case .combination: combination.map { .text($0.label) }
        case .word: KeyWord.word(from: word).map(KeyFace.text)
        case .icon: .icon(icon)
        }
    }

    // The key that the user made. Nil while something is missing or not possible.
    public var key: OwnKey? {
        guard let combination, combination.isPossible else {
            return nil
        }
        switch show {
        case .combination:
            return OwnKey(id: id, combination: combination)
        case .word:
            return KeyWord.word(from: word).map { OwnKey(id: id, combination: combination, shows: .word($0)) }
        case .icon:
            return OwnKey(id: id, combination: combination, shows: .icon(icon))
        }
    }
}
