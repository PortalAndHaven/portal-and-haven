import Testing
@testable import HavenClient

struct EngineKeysTests {
    // The default key bindings of the engine on an Apple system, with the action of each one.
    // They come from `Keybinds.init` in `src/config/Config.zig` of the Ghostty source that the
    // engine package builds (its file `Ghostty.ref`). Read that function again when the engine
    // gets a new version.
    private static let defaults: [(key: String, action: String)] = [
        ("super+shift+,", "reload_config"), ("super+,", "open_config"),
        ("copy", "copy_to_clipboard"), ("paste", "paste_from_clipboard"),
        ("super+c", "copy_to_clipboard"), ("super+v", "paste_from_clipboard"),
        ("super+=", "increase_font_size"), ("super++", "increase_font_size"),
        ("super+-", "decrease_font_size"), ("super+0", "reset_font_size"),
        ("shift+ctrl+super+j", "write_screen_file"), ("super+shift+j", "write_screen_file"),
        ("super+shift+alt+j", "write_screen_file"),
        ("shift+arrow_left", "adjust_selection"), ("shift+arrow_right", "adjust_selection"),
        ("shift+arrow_up", "adjust_selection"), ("shift+arrow_down", "adjust_selection"),
        ("shift+page_up", "adjust_selection"), ("shift+page_down", "adjust_selection"),
        ("shift+home", "adjust_selection"), ("shift+end", "adjust_selection"),
        ("ctrl+shift+tab", "previous_tab"), ("ctrl+tab", "next_tab"),
        ("super+digit_1", "goto_tab"), ("super+1", "goto_tab"), ("super+digit_2", "goto_tab"), ("super+2", "goto_tab"),
        ("super+digit_3", "goto_tab"), ("super+3", "goto_tab"), ("super+digit_4", "goto_tab"), ("super+4", "goto_tab"),
        ("super+digit_5", "goto_tab"), ("super+5", "goto_tab"), ("super+digit_6", "goto_tab"), ("super+6", "goto_tab"),
        ("super+digit_7", "goto_tab"), ("super+7", "goto_tab"), ("super+digit_8", "goto_tab"), ("super+8", "goto_tab"),
        ("super+9", "last_tab"),
        ("super+enter", "toggle_fullscreen"), ("super+shift+enter", "toggle_split_zoom"),
        ("super+shift+p", "toggle_command_palette"),
        ("super+q", "quit"), ("super+k", "clear_screen"), ("super+a", "select_all"),
        ("super+shift+t", "undo"), ("super+z", "undo"), ("super+shift+z", "redo"),
        ("super+home", "scroll_to_top"), ("super+end", "scroll_to_bottom"),
        ("super+page_up", "scroll_page_up"), ("super+page_down", "scroll_page_down"),
        ("super+j", "scroll_to_selection"),
        ("super+shift+arrow_up", "jump_to_prompt"), ("super+shift+arrow_down", "jump_to_prompt"),
        ("super+n", "new_window"), ("super+w", "close_surface"), ("super+alt+w", "close_tab"),
        ("super+shift+w", "close_window"), ("super+shift+alt+w", "close_all_windows"),
        ("super+t", "new_tab"), ("super+shift+[", "previous_tab"), ("super+shift+]", "next_tab"),
        ("super+d", "new_split"), ("super+shift+d", "new_split"),
        ("super+[", "goto_split"), ("super+]", "goto_split"),
        ("super+alt+arrow_up", "goto_split"), ("super+alt+arrow_down", "goto_split"),
        ("super+alt+arrow_left", "goto_split"), ("super+alt+arrow_right", "goto_split"),
        ("super+ctrl+arrow_up", "resize_split"), ("super+ctrl+arrow_down", "resize_split"),
        ("super+ctrl+arrow_left", "resize_split"), ("super+ctrl+arrow_right", "resize_split"),
        ("super+ctrl+=", "equalize_splits"),
        ("super+arrow_up", "jump_to_prompt"), ("super+arrow_down", "jump_to_prompt"),
        ("super+f", "start_search"), ("super+e", "search_selection"), ("super+shift+f", "end_search"),
        ("escape", "end_search"), ("super+g", "navigate_search"), ("super+shift+g", "navigate_search"),
        ("super+alt+i", "inspector"), ("super+ctrl+f", "toggle_fullscreen"),
        ("super+shift+v", "paste_from_selection"),
        ("super+arrow_right", "text"), ("super+arrow_left", "text"), ("super+backspace", "text"),
        ("alt+arrow_left", "esc"), ("alt+arrow_right", "esc"),
    ]

    // The actions that only the Ghostty app can do: its config file, its windows, tabs and
    // splits, its search and its other windows.
    private static let actionsOfTheGhosttyApp: Set<String> = [
        "reload_config", "open_config", "write_screen_file", "previous_tab", "next_tab", "goto_tab", "last_tab",
        "toggle_fullscreen", "toggle_split_zoom", "toggle_command_palette", "quit", "new_window", "close_surface",
        "close_tab", "close_window", "close_all_windows", "new_tab", "new_split", "goto_split", "resize_split",
        "equalize_splits", "start_search", "search_selection", "end_search", "navigate_search", "inspector",
    ]

    // The same key with its modifier keys in one order.
    private static func inOneOrder(_ binding: String) -> String {
        let key = binding.hasSuffix("++") ? "+" : String(binding.split(separator: "+").last ?? "")
        let modifiers = binding.dropLast(key.count).split(separator: "+").map(String.init)
        return (modifiers.sorted() + [key]).joined(separator: "+")
    }

    private static let removed = Set(EngineKeys.removed.map(inOneOrder))
    private static let defaultKeys = Set(defaults.map { inOneOrder($0.key) })

    // A line with a key that the engine does not bind removes nothing. `super+comma` was such a
    // line: the engine binds `super+,`.
    @Test func eachRemovedKeyIsADefaultBindingOfTheEngine() {
        for key in EngineKeys.removed {
            #expect(Self.defaultKeys.contains(Self.inOneOrder(key)), "\(key) is no default binding of the engine")
        }
    }

    @Test func noKeyIsInTheListTwoTimes() {
        #expect(Self.removed.count == EngineKeys.removed.count)
    }

    // Esc stays. Its binding ends a search. No key of Portal can start one.
    @Test func eachKeyOfAnActionOfTheGhosttyAppIsRemoved() {
        for (key, action) in Self.defaults where Self.actionsOfTheGhosttyApp.contains(action) && key != "escape" {
            #expect(Self.removed.contains(Self.inOneOrder(key)), "\(key) still does \(action)")
        }
    }

    // Cmd+Z and Shift+Cmd+Z stay keys of the engine. The Edit menu has these keys for the undo
    // of the window. That undo is not for a terminal.
    @Test func theKeysOfTheTerminalStay() {
        let stay = [
            "copy", "paste", "super+c", "super+v", "super+a", "super+k", "super+=", "super++", "super+-", "super+0",
            "super+home", "super+end", "super+page_up", "super+page_down", "super+j", "super+shift+arrow_up",
            "super+shift+arrow_down", "shift+arrow_up", "shift+page_down", "super+shift+v", "super+arrow_left",
            "super+backspace", "alt+arrow_right", "super+z", "super+shift+z", "escape",
        ]
        for key in stay {
            #expect(Self.defaultKeys.contains(Self.inOneOrder(key)), "\(key) is no default binding of the engine")
            #expect(!Self.removed.contains(Self.inOneOrder(key)), "\(key) must stay a key of the engine")
        }
    }

    @Test func eachOtherRemovedKeyIsAKeyOfPortal() {
        let ofActionsOfTheApp = Set(Self.defaults.filter { Self.actionsOfTheGhosttyApp.contains($0.action) }.map { Self.inOneOrder($0.key) })
        let others = Self.removed.subtracting(ofActionsOfTheApp)

        #expect(others == Set((EngineKeys.ofPortal + ["super+shift+t"]).map(Self.inOneOrder)))
    }

    // The engine must not take a key that Portal uses itself.
    @Test func theExtraKeysOfPortalAreRemoved() {
        for key in ["super+shift+[", "super+shift+]", "ctrl+tab", "ctrl+shift+tab", "super+ctrl+f", "super+arrow_up", "super+arrow_down"] {
            #expect(Self.removed.contains(Self.inOneOrder(key)), "\(key)")
        }
    }

    @Test func aConfigLineRemovesOneKey() {
        #expect(EngineKeys.configLines.count == EngineKeys.removed.count)
        #expect(EngineKeys.configLines.contains("keybind = super+,=unbind"))
        #expect(EngineKeys.configLines.contains("keybind = super+ctrl+==unbind"))
        #expect(EngineKeys.configLines.contains("keybind = super+digit_1=unbind"))
    }
}
