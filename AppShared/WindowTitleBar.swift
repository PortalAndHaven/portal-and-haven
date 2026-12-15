#if canImport(AppKit)
import AppKit
import SwiftUI

// The title bar of the designs for a small window of Haven or of Portal: 44 points high, with
// the title in the center and the window buttons at its left. The scene of the window has the
// window style `.hiddenTitleBar`, so macOS draws no title bar of its own.
struct WindowTitleBar: View {
    let title: String
    // A second part in the color of a hint, as "Templates  MacBook Pro".
    var detail: String?

    var body: some View {
        HStack(spacing: 6) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
            if let detail {
                Text(detail)
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            }
        }
            .frame(maxWidth: .infinity)
            .frame(height: 44)
            .background(WindowDragArea())
            .background(WindowButtonPlacer(center: CGPoint(x: 21, y: 22)))
    }
}

extension View {
    // macOS keeps room for a title bar, also when the window shows none. This puts the content at
    // the top edge of the window, as in the designs.
    func startsAtTheTopOfTheWindow() -> some View {
        padding(.top, -NSWindow.frameRect(forContentRect: .zero, styleMask: [.titled]).height)
    }
}
#endif
