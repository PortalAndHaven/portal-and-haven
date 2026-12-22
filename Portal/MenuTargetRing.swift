import AppKit
import SwiftUI

extension View {
    // A row shows a ring while its right-click menu is open, as in the drawings "Group · Mac ·
    // Menu", "Project · Mac · Menu" and "Haven · Mac · Sidebar menu". So the user sees which row
    // the menu is for.
    func menuTargetRing(cornerRadius: CGFloat = 6, isOn: Bool = true) -> some View {
        modifier(MenuTargetRing(cornerRadius: cornerRadius, isOn: isOn))
    }
}

private struct MenuTargetRing: ViewModifier {
    let cornerRadius: CGFloat
    let isOn: Bool
    @State private var menuIsOpen = false

    func body(content: Content) -> some View {
        content
            .background(MenuOpenWatcher(menuIsOpen: $menuIsOpen))
            .overlay {
                if menuIsOpen, isOn {
                    RoundedRectangle(cornerRadius: cornerRadius)
                        .strokeBorder(Palette.accent, lineWidth: 2)
                        .allowsHitTesting(false)
                }
            }
    }
}

// SwiftUI does not tell a view that its `contextMenu` is open. So this view watches the mouse: a
// right click or a Control-click in its area opens the menu of the row.
private struct MenuOpenWatcher: NSViewRepresentable {
    @Binding var menuIsOpen: Bool

    func makeNSView(context: Context) -> MenuOpenWatcherView {
        MenuOpenWatcherView()
    }

    func updateNSView(_ view: MenuOpenWatcherView, context: Context) {
        view.changed = { isOpen in
            if menuIsOpen != isOpen {
                menuIsOpen = isOpen
            }
        }
    }
}

final class MenuOpenWatcherView: NSView {
    var changed: (Bool) -> Void = { _ in }
    private var monitor: Any?
    private var menuIsOpen = false

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        stopWatching()

        guard window != nil else {
            return
        }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] event in
            self?.mouseWentDown(event)
            return event
        }
        NotificationCenter.default.addObserver(self, selector: #selector(menuClosed), name: NSMenu.didEndTrackingNotification, object: nil)
    }

    private func stopWatching() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
        }
        monitor = nil
        NotificationCenter.default.removeObserver(self)
    }

    // The watcher only looks. Each click goes to the row.
    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    private func mouseWentDown(_ event: NSEvent) {
        let opensAMenu = event.type == .rightMouseDown || (event.type == .leftMouseDown && event.modifierFlags.contains(.control))
        // The visible area alone can be larger than the row, and a row can be partly below the edge
        // of the list.
        guard opensAMenu, event.window === window, bounds.intersection(visibleRect).contains(convert(event.locationInWindow, from: nil)) else {
            set(false)
            return
        }
        set(true)
        // macOS shows a menu in a run loop mode of its own. The main run loop comes back to its
        // default mode only after the menu closed.
        RunLoop.main.perform(inModes: [.default]) { [weak self] in
            MainActor.assumeIsolated {
                self?.set(false)
            }
        }
    }

    @objc private func menuClosed() {
        set(false)
    }

    private func set(_ isOpen: Bool) {
        guard menuIsOpen != isOpen else {
            return
        }
        menuIsOpen = isOpen
        changed(isOpen)
    }
}
