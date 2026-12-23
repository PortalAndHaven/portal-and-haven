import Foundation
import GhosttyVt
import HavenCore

// The bytes that a terminal sends to the program for a text or a key. They depend on what the
// program asked its terminal for, so the copy of the screen gives them.
extension ScreenCopy {
    package func bytes(forTyping text: [UInt8]) -> [UInt8] {
        TypedText.bytes(text, withPasteMarks: isModeSet(.bracketedPaste))
    }

    // Empty when the program gets nothing for the key.
    package func bytes(for press: KeyPress) -> [UInt8] {
        var createdEncoder: GhosttyKeyEncoder?
        var createdEvent: GhosttyKeyEvent?
        guard ghostty_key_encoder_new(nil, &createdEncoder) == GHOSTTY_SUCCESS, let encoder = createdEncoder else {
            return []
        }
        defer { ghostty_key_encoder_free(encoder) }
        guard ghostty_key_event_new(nil, &createdEvent) == GHOSTTY_SUCCESS, let event = createdEvent else {
            return []
        }
        defer { ghostty_key_event_free(event) }

        giveTheModes(to: encoder)
        // The Option key of a Mac types a special character. Here it is the Alt key of the program.
        var option = GHOSTTY_OPTION_AS_ALT_TRUE
        ghostty_key_encoder_set(encoder, GHOSTTY_KEY_ENCODER_OPT_MACOS_OPTION_AS_ALT, &option)

        ghostty_key_event_set_action(event, GHOSTTY_KEY_ACTION_PRESS)
        ghostty_key_event_set_key(event, press.ghosttyKey)
        ghostty_key_event_set_mods(event, press.ghosttyModifiers)

        var text = Array((press.typedText ?? "").utf8)
        return text.withUnsafeMutableBufferPointer { text in
            ghostty_key_event_set_utf8(event, GhosttyString(ptr: text.baseAddress, len: text.count))
            if press.typedText != nil {
                // Shift is a part of the character already, such as in "Y".
                ghostty_key_event_set_consumed_mods(event, press.ghosttyModifiers & GhosttyMods(GHOSTTY_MODS_SHIFT))
            }
            if let codepoint = press.unshiftedCodepoint {
                ghostty_key_event_set_unshifted_codepoint(event, codepoint)
            }
            return Self.encoded(event, by: encoder)
        }
    }

    private static func encoded(_ event: GhosttyKeyEvent, by encoder: GhosttyKeyEncoder) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: 64)
        var length = 0
        guard ghostty_key_encoder_encode(encoder, event, &bytes, bytes.count, &length) == GHOSTTY_SUCCESS else {
            return []
        }
        return Array(bytes[..<length])
    }
}

private extension KeyPress {
    var typedText: String? {
        switch key {
        case .character(let character): String(character)
        case .named(.space): " "
        case .named: nil
        }
    }

    var unshiftedCodepoint: UInt32? {
        typedText?.lowercased().unicodeScalars.first?.value
    }

    var ghosttyModifiers: GhosttyMods {
        var result: Int32 = 0
        for modifier in modifiers {
            switch modifier {
            case .ctrl: result |= GHOSTTY_MODS_CTRL
            case .shift: result |= GHOSTTY_MODS_SHIFT
            case .option: result |= GHOSTTY_MODS_ALT
            }
        }
        return GhosttyMods(result)
    }

    var ghosttyKey: GhosttyKey {
        switch key {
        case .named(let name): Self.ghosttyKey(name)
        case .character(let character): Self.ghosttyKey(character)
        }
    }

    static func ghosttyKey(_ name: Name) -> GhosttyKey {
        switch name {
        case .enter: GHOSTTY_KEY_ENTER
        case .escape: GHOSTTY_KEY_ESCAPE
        case .tab: GHOSTTY_KEY_TAB
        case .space: GHOSTTY_KEY_SPACE
        case .backspace: GHOSTTY_KEY_BACKSPACE
        case .up: GHOSTTY_KEY_ARROW_UP
        case .down: GHOSTTY_KEY_ARROW_DOWN
        case .left: GHOSTTY_KEY_ARROW_LEFT
        case .right: GHOSTTY_KEY_ARROW_RIGHT
        case .home: GHOSTTY_KEY_HOME
        case .end: GHOSTTY_KEY_END
        case .pageUp: GHOSTTY_KEY_PAGE_UP
        case .pageDown: GHOSTTY_KEY_PAGE_DOWN
        }
    }

    // The letters and the digits follow each other in the list of the library.
    static func ghosttyKey(_ character: Character) -> GhosttyKey {
        guard let value = character.lowercased().first?.asciiValue else {
            return GHOSTTY_KEY_UNIDENTIFIED
        }
        switch value {
        case UInt8(ascii: "a")...UInt8(ascii: "z"):
            return GhosttyKey(GHOSTTY_KEY_A.rawValue + UInt32(value - UInt8(ascii: "a")))
        case UInt8(ascii: "0")...UInt8(ascii: "9"):
            return GhosttyKey(GHOSTTY_KEY_DIGIT_0.rawValue + UInt32(value - UInt8(ascii: "0")))
        default:
            return GHOSTTY_KEY_UNIDENTIFIED
        }
    }
}
