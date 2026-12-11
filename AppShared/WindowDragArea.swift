#if canImport(AppKit)
import AppKit
import SwiftUI

// A part of the window that moves the window when the user drags it, as a title bar of macOS does.
// A window that draws the title bar of its design itself uses it: the main window of Portal, and
// the windows of Haven with `WindowTitleBar`.
struct WindowDragArea: NSViewRepresentable {
    func makeNSView(context: Context) -> WindowDragAreaView {
        WindowDragAreaView()
    }

    func updateNSView(_ view: WindowDragAreaView, context: Context) {}
}

final class WindowDragAreaView: NSView {
    // A title bar moves its window also when the window is not in front.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func mouseDown(with event: NSEvent) {
        guard let window else {
            return
        }
        guard event.clickCount == 2 else {
            window.performDrag(with: event)
            return
        }

        // A double click on a title bar does what the user chose in the settings of macOS.
        switch UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick") {
        case "Minimize":
            window.performMiniaturize(nil)
        case "None":
            break
        default:
            window.performZoom(nil)
        }
    }
}
#endif
