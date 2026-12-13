#if canImport(AppKit)
import AppKit
import SwiftUI

// Gives a view the window that shows it. A menu bar panel uses it to know if a person sees the
// panel now, and to close the panel.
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
#endif
