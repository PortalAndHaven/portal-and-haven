#if canImport(AppKit)
import AppKit
import SwiftUI

// Puts the three window buttons where a design has them. macOS puts them closer to the corner of
// the window. The first run of Haven and the main window of Portal use it.
//
// macOS centers the buttons in its title bar area. So this makes that area higher and moves the
// buttons to the right. macOS can put them back when the window changes. So each change of the
// window places them again.
struct WindowButtonPlacer: NSViewRepresentable {
    // The center of the close button, measured from the top left corner of the window.
    let center: CGPoint

    func makeNSView(context: Context) -> WindowButtonPlacerView {
        WindowButtonPlacerView(center: center)
    }

    func updateNSView(_ view: WindowButtonPlacerView, context: Context) {
        view.center = center
    }
}

final class WindowButtonPlacerView: NSView {
    private static let changes = [
        NSWindow.didResizeNotification,
        NSWindow.didBecomeKeyNotification,
        NSWindow.didResignKeyNotification,
        NSWindow.didBecomeMainNotification,
        NSWindow.didResignMainNotification,
        NSWindow.didChangeScreenNotification,
        NSWindow.didExitFullScreenNotification,
    ]

    var center: CGPoint {
        didSet {
            if center != oldValue {
                place()
            }
        }
    }

    init(center: CGPoint) {
        self.center = center
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("This view is made in code only.")
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        NotificationCenter.default.removeObserver(self)

        guard let window else {
            return
        }
        for change in Self.changes {
            NotificationCenter.default.addObserver(self, selector: #selector(place), name: change, object: window)
        }
        place()
    }

    override func layout() {
        super.layout()
        place()
    }

    @objc private func place() {
        // A window that fills the screen shows its buttons in the bar of macOS at the top of the
        // screen. Those buttons must stay where macOS puts them.
        guard let window, !window.styleMask.contains(.fullScreen) else {
            return
        }

        let buttons = [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].compactMap { window.standardWindowButton($0) }
        guard buttons.count == 3, let titleBar = buttons[0].superview, let area = titleBar.superview, let frame = area.superview else {
            return
        }

        let height = center.y * 2
        let wanted = NSRect(x: 0, y: frame.bounds.height - height, width: frame.bounds.width, height: height)
        if area.frame != wanted {
            area.frame = wanted
        }

        let step = buttons[1].frame.minX - buttons[0].frame.minX
        for (index, button) in buttons.enumerated() {
            let origin = NSPoint(
                x: center.x - button.frame.width / 2 + CGFloat(index) * step,
                y: (titleBar.bounds.height - button.frame.height) / 2
            )
            if button.frame.origin != origin {
                button.setFrameOrigin(origin)
            }
        }
    }
}
#endif
