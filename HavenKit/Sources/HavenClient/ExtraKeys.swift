import Foundation

// What a key of `ExtraKeys` does.
public enum ExtraKeyAction: Equatable, Sendable {
    case showSession(SidebarStep)
    case fullScreen
}

// The keys of Portal for the Mac that have no item of their own in the menu bar. A terminal app
// has the session keys for its tabs. Each Mac app has the key for the full screen. The key of a
// press is the character of the key with no modifier key. So Shift does not change it.
public enum ExtraKeys {
    public static func action(for pressed: KeyWithModifiers) -> ExtraKeyAction? {
        actions[pressed]
    }

    private static let actions: [KeyWithModifiers: ExtraKeyAction] = [
        KeyWithModifiers("]", shift: true): .showSession(.next),
        KeyWithModifiers("[", shift: true): .showSession(.previous),
        KeyWithModifiers("\t", command: false, control: true): .showSession(.next),
        KeyWithModifiers("\t", command: false, shift: true, control: true): .showSession(.previous),
        KeyWithModifiers("f", control: true): .fullScreen,
    ]
}
