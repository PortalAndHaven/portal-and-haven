import Testing
@testable import HavenClient

struct MenuKeysTests {
    private let menu = [
        MenuItemKey(key: KeyWithModifiers(","), action: "menuAction:"),
        MenuItemKey(key: KeyWithModifiers("n"), action: nil),
        MenuItemKey(key: KeyWithModifiers("w"), action: "menuAction:"),
        MenuItemKey(key: KeyWithModifiers("q"), action: "terminate:"),
        MenuItemKey(key: KeyWithModifiers("z"), action: "undo:"),
        MenuItemKey(key: KeyWithModifiers("z", shift: true), action: "redo:"),
        MenuItemKey(key: KeyWithModifiers("c"), action: "copy:"),
        MenuItemKey(key: KeyWithModifiers("v"), action: "paste:"),
        MenuItemKey(key: KeyWithModifiers("a"), action: "selectAll:"),
        MenuItemKey(key: KeyWithModifiers("\u{F701}"), action: "menuAction:"),
        MenuItemKey(key: KeyWithModifiers("d", command: false), action: "startDictation:"),
    ]

    // The terminal engine has a binding of the Ghostty app for Cmd+comma. The menu item
    // "Settings…" of Portal has the same key, and the user must get that item.
    @Test func aKeyOfAMenuItemGoesToTheMenu() {
        #expect(MenuKeys.owner(of: KeyWithModifiers(","), in: menu) == .menu)
        #expect(MenuKeys.owner(of: KeyWithModifiers("w"), in: menu) == .menu)
        #expect(MenuKeys.owner(of: KeyWithModifiers("q"), in: menu) == .menu)
        #expect(MenuKeys.owner(of: KeyWithModifiers("\u{F701}"), in: menu) == .menu)
    }

    @Test(arguments: ["c", "v", "a", "z"])
    func anEditingCommandStaysAKeyOfTheTerminal(key: String) {
        #expect(MenuKeys.owner(of: KeyWithModifiers(key), in: menu) == .terminal)
    }

    @Test func redoStaysAKeyOfTheTerminal() {
        #expect(MenuKeys.owner(of: KeyWithModifiers("z", shift: true), in: menu) == .terminal)
    }

    @Test(arguments: ["k", "=", "-", "0", "f"])
    func aKeyWithNoMenuItemGoesToTheTerminal(key: String) {
        #expect(MenuKeys.owner(of: KeyWithModifiers(key), in: menu) == .terminal)
    }

    // An item that is off has no action. Its key is still no key for the engine. A binding of
    // the Ghostty app for it would start something that Portal does not have.
    @Test func aMenuItemThatIsOffStillOwnsItsKey() {
        #expect(MenuKeys.owner(of: KeyWithModifiers("n"), in: menu) == .menu)
    }

    @Test func theModifierKeysOfTheItemAndOfTheKeyMustBeEqual() {
        #expect(MenuKeys.owner(of: KeyWithModifiers("w", shift: true), in: menu) == .terminal)
        #expect(MenuKeys.owner(of: KeyWithModifiers(",", option: true), in: menu) == .terminal)
        #expect(MenuKeys.owner(of: KeyWithModifiers("q", control: true), in: menu) == .terminal)
    }

    @Test func aKeyWithNoCommandIsNoKeyOfTheMenu() {
        #expect(MenuKeys.owner(of: KeyWithModifiers("d", command: false), in: menu) == .terminal)
        #expect(MenuKeys.owner(of: KeyWithModifiers(",", command: false), in: menu) == .terminal)
    }

    // A menu item writes a letter with Shift as a capital letter, and a key press gives the
    // capital letter too.
    @Test func aCapitalLetterIsTheLetterWithShift() {
        #expect(KeyWithModifiers("Z") == KeyWithModifiers("z", shift: true))
        #expect(KeyWithModifiers("Z", shift: true) == KeyWithModifiers("z", shift: true))
        #expect(KeyWithModifiers(",") != KeyWithModifiers(",", shift: true))
    }
}
