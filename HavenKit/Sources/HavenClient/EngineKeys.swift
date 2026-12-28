import Foundation

// The key bindings that Portal removes from the terminal engine, in the words of the Ghostty
// config. The engine takes each key that it binds. The program in the terminal then does not get
// that key.
//
// A key of one character is that character, as Ghostty binds it. A name such as `comma` or
// `digit_1` means the key at that place of the keyboard. That is a different binding for the
// engine. So a line with the wrong one of the two removes nothing.
public enum EngineKeys {
    // Ghostty binds these keys to actions of its own app. Portal has none of these actions, or it
    // has a menu item of its own for the key, such as Cmd+F.
    public static let ofTheGhosttyApp: [String] = app + tabs + splits + search + other

    // The keys of Portal for the next and the previous session. Ghostty binds them to a jump to
    // the next and the previous prompt.
    public static let ofPortal = ["super+arrow_down", "super+arrow_up"]

    public static let removed = ofTheGhosttyApp + ofPortal

    // The lines for the config file of the engine.
    public static let configLines = removed.map { "keybind = \($0)=unbind" }

    // For the session of a different person, who shares it. The engine keeps only the keys for the text size
    // and for a scroll. So no key selects or copies a text.
    static let linesOfASharedSession = [
        "clear",
        "super+==increase_font_size:1", "super++=increase_font_size:1",
        "super+-=decrease_font_size:1", "super+0=reset_font_size",
        "super+home=scroll_to_top", "super+end=scroll_to_bottom",
        "super+page_up=scroll_page_up", "super+page_down=scroll_page_down",
    ].map { "keybind = \($0)" }

    // Quit, the config file, the windows and the full screen.
    private static let app = [
        "super+q", "super+,", "super+shift+,", "super+n", "super+w", "super+shift+w", "super+alt+w",
        "super+shift+alt+w", "super+enter", "super+ctrl+f",
    ]

    // Ghostty binds a number two times: to the character and to the key of the number row.
    private static let tabs = [
        "super+t", "super+shift+t", "ctrl+tab", "ctrl+shift+tab", "super+shift+[", "super+shift+]", "super+9",
    ] + (1...8).flatMap { ["super+\($0)", "super+digit_\($0)"] }

    private static let splits = [
        "super+d", "super+shift+d", "super+shift+enter", "super+[", "super+]", "super+ctrl+=",
    ] + ["up", "down", "left", "right"].flatMap { ["super+alt+arrow_\($0)", "super+ctrl+arrow_\($0)"] }

    private static let search = ["super+f", "super+shift+f", "super+e", "super+g", "super+shift+g"]

    // The command palette, the inspector and a file with the text of the screen.
    private static let other = [
        "super+shift+p", "super+alt+i", "super+shift+j", "super+shift+alt+j", "super+shift+ctrl+j",
    ]
}
