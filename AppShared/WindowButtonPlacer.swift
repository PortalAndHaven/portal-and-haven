#if canImport(AppKit)
import AppKit
import SwiftUI

// Puts the three window buttons where a design has them. macOS puts them closer to the corner of
// the window. The first run of Haven and the main window of Portal use it.
//
// macOS centers the buttons in its title bar area. So this makes that area higher and moves the
// buttons to the right. macOS can put them back when the window changes, for example at a new
// title of the window. So each change of the window and each change of the frame of a button or
// of the title bar places them again.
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

    // The distance from one button to the next, as macOS puts them. It is measured before this
    // view moves a button, because a move of one button changes the distance.
    private var buttonStep: CGFloat?
    private var isPlacing = false
    private var placeIsScheduled = false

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
        buttonStep = nil

        guard let window else {
            return
        }
        for change in Self.changes {
            NotificationCenter.default.addObserver(self, selector: #selector(place), name: change, object: window)
        }
        // The title bar lays out its buttons again with no change of the window, and this view
        // gets no layout then.
        for part in titleBarParts(of: window) {
            part.postsFrameChangedNotifications = true
            NotificationCenter.default.addObserver(self, selector: #selector(placeAfterTitleBarLayout), name: NSView.frameDidChangeNotification, object: part)
        }
        place()
    }

    private func titleBarParts(of window: NSWindow) -> [NSView] {
        let buttons = [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].compactMap { window.standardWindowButton($0) }
        let titleBar = buttons.first?.superview
        return buttons + [titleBar, titleBar?.superview].compactMap { $0 }
    }

    override func layout() {
        super.layout()
        place()
    }

    // While macOS lays out its title bar, a button goes back to the place of macOS when this view
    // moves it. That move changes its frame again. So a change of a frame places the buttons after
    // the layout of macOS ends, and a change that this view makes itself places nothing.
    @objc private func placeAfterTitleBarLayout() {
        if isPlacing {
            return
        }

        if placeIsScheduled {
            return
        }

        placeIsScheduled = true
        DispatchQueue.main.async { [weak self] in
            self?.placeIsScheduled = false
            self?.place()
        }
    }

    @objc private func place() {
        if isPlacing {
            return
        }

        // A window that fills the screen shows its buttons in the bar of macOS at the top of the
        // screen. Those buttons must stay where macOS puts them.
        guard let window, !window.styleMask.contains(.fullScreen) else {
            return
        }

        let buttons = [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].compactMap { window.standardWindowButton($0) }
        guard buttons.count == 3, let titleBar = buttons[0].superview, let area = titleBar.superview, let frame = area.superview else {
            return
        }

        isPlacing = true
        defer { isPlacing = false }

        let height = center.y * 2
        let wanted = NSRect(x: 0, y: frame.bounds.height - height, width: frame.bounds.width, height: height)
        if area.frame != wanted {
            area.frame = wanted
        }

        let step = buttonStep ?? buttons[1].frame.minX - buttons[0].frame.minX
        buttonStep = step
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
