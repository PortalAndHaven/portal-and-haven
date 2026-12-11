import AppKit
import SwiftUI

// Tells a view if its window fills the screen. macOS then shows no window buttons in the window.
// It reads the window itself, so the value is also correct for a window that macOS opens in full
// screen at the start of the app.
struct FullScreenReader: NSViewRepresentable {
    @Binding var isFullScreen: Bool

    func makeNSView(context: Context) -> FullScreenReaderView {
        let view = FullScreenReaderView()
        view.onChange = { isFullScreen = $0 }
        return view
    }

    func updateNSView(_ view: FullScreenReaderView, context: Context) {}
}

final class FullScreenReaderView: NSView {
    var onChange: (Bool) -> Void = { _ in }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        NotificationCenter.default.removeObserver(self)

        guard let window else {
            return
        }
        // The window reports the full screen only after it is there. So a move to the full screen
        // that fails changes nothing.
        for change in [NSWindow.didEnterFullScreenNotification, NSWindow.didExitFullScreenNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(report), name: change, object: window)
        }
        // SwiftUI does not permit a change of its state during this call.
        DispatchQueue.main.async { [weak self] in
            self?.report()
        }
    }

    @objc private func report() {
        guard let window else {
            return
        }
        onChange(window.styleMask.contains(.fullScreen))
    }
}
