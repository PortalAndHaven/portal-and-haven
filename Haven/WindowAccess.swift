import AppKit
import SwiftUI

// Gives a view the window that shows it. The menu bar panel uses it to know if a person sees
// the panel now.
struct WindowReader: NSViewRepresentable {
    @Binding var window: NSWindow?

    func makeNSView(context: Context) -> WindowReaderView {
        let view = WindowReaderView()
        view.onWindow = { window = $0 }
        return view
    }

    func updateNSView(_ view: WindowReaderView, context: Context) {}
}

final class WindowReaderView: NSView {
    var onWindow: (NSWindow?) -> Void = { _ in }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        // SwiftUI does not permit a change of its state during this call.
        DispatchQueue.main.async { [weak self] in
            self?.onWindow(self?.window)
        }
    }
}

// Puts the three window buttons where the design of the first run has them: inside the box of the
// steps. macOS puts them closer to the corner of the window, on the border of that box.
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

    func updateNSView(_ view: WindowButtonPlacerView, context: Context) {}
}

final class WindowButtonPlacerView: NSView {
    private static let changes = [
        NSWindow.didResizeNotification,
        NSWindow.didBecomeKeyNotification,
        NSWindow.didResignKeyNotification,
        NSWindow.didBecomeMainNotification,
        NSWindow.didResignMainNotification,
        NSWindow.didChangeScreenNotification,
    ]

    private let center: CGPoint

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
        guard let window else {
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
