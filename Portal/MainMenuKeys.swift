import AppKit
import HavenClient

// The keys of the items of the menu bar of Portal, for the rule of `MenuKeys`. The terminal view
// asks here before the terminal engine gets a key.
@MainActor
enum MainMenuKeys {
    static func owner(of event: NSEvent) -> TerminalKeyOwner {
        guard event.type == .keyDown, let pressed = KeyWithModifiers(event), let menu = NSApp.mainMenu else {
            return .terminal
        }
        return MenuKeys.owner(of: pressed, in: items(of: menu))
    }

    private static func items(of menu: NSMenu) -> [MenuItemKey] {
        menu.items.flatMap { item -> [MenuItemKey] in
            let own = KeyWithModifiers(item).map { [MenuItemKey(key: $0, action: item.action.map(NSStringFromSelector))] } ?? []
            return own + (item.submenu.map(items) ?? [])
        }
    }
}

private extension KeyWithModifiers {
    init?(_ item: NSMenuItem) {
        guard !item.keyEquivalent.isEmpty else {
            return nil
        }
        let modifiers = item.keyEquivalentModifierMask
        self.init(
            item.keyEquivalent,
            command: modifiers.contains(.command),
            shift: modifiers.contains(.shift),
            option: modifiers.contains(.option),
            control: modifiers.contains(.control)
        )
    }

    // With Command, macOS gives the Latin letter also for a keyboard layout without Latin
    // letters. With Option or Control the characters of the event are a different character,
    // so the key is then the character of the key alone.
    init?(_ event: NSEvent) {
        let modifiers = event.modifierFlags
        let characters = modifiers.isDisjoint(with: [.option, .control]) ? event.characters : event.charactersIgnoringModifiers
        guard let characters, !characters.isEmpty else {
            return nil
        }
        self.init(
            characters,
            command: modifiers.contains(.command),
            shift: modifiers.contains(.shift),
            option: modifiers.contains(.option),
            control: modifiers.contains(.control)
        )
    }
}
