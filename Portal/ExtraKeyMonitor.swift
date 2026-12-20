import AppKit
import HavenClient

// Does the keys of `ExtraKeys`. They work in each window of Portal, as the key of a menu item
// does. The terminal does not get them.
@MainActor
final class ExtraKeyMonitor {
    static let shared = ExtraKeyMonitor()

    private var monitor: Any?

    func follow(_ mac: MacModel) {
        guard monitor == nil else {
            return
        }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            Self.take(event, mac: mac) ? nil : event
        }
    }

    // True when Portal did the work of the key. With false the key goes on to its window.
    static func take(_ event: NSEvent, mac: MacModel) -> Bool {
        guard let pressed = KeyWithModifiers(withNoModifierKey: event), let action = ExtraKeys.action(for: pressed) else {
            return false
        }
        switch action {
        case .showSession(let step):
            // In a window that keeps the session keys, the key keeps its own work in a text
            // field. A locked Portal shows no session.
            guard mac.windowThatKeepsTheSessionKeys == nil, !mac.lock.isLocked else {
                return false
            }
            mac.showSession(step)
        case .fullScreen:
            // Only the main window can fill the screen, and not while a sheet covers it.
            guard let window = event.window, window.collectionBehavior.contains(.fullScreenPrimary), window.attachedSheet == nil else {
                return false
            }
            window.toggleFullScreen(nil)
        }
        return true
    }
}

extension MacModel {
    // While a sheet or a question covers a window, the keys for the next and the previous
    // session keep their work in a text field. The same applies in the window "Templates",
    // which has text fields and no list of sessions. It also applies while a row of the
    // sidebar shows its name as a field.
    var windowThatKeepsTheSessionKeys: NSWindow? {
        if let templates = TemplatesWindow.window, templates === NSApp.keyWindow {
            return templates
        }
        return NSApp.windows.lazy.compactMap(\.attachedSheet).first ?? (renamedRow == nil ? nil : NSApp.keyWindow)
    }
}

private extension KeyWithModifiers {
    // Shift+[ gives `{` as its character. The key with no modifier key is `[`.
    init?(withNoModifierKey event: NSEvent) {
        guard event.type == .keyDown, let key = event.characters(byApplyingModifiers: []), !key.isEmpty else {
            return nil
        }
        let modifiers = event.modifierFlags
        self.init(
            key,
            command: modifiers.contains(.command),
            shift: modifiers.contains(.shift),
            option: modifiers.contains(.option),
            control: modifiers.contains(.control)
        )
    }
}
