import SwiftUI

// The state of the sidebar of the main window. A setting keeps it for the next start.
enum SidebarState {
    static let isHiddenKey = "sidebarIsHidden"
    static let widthKey = "sidebarWidth"
    static let minimumWidth = 220.0
    static let idealWidth = 260.0
    static let maximumWidth = 360.0
}

// Where the designs have the center of the close button, from the top left corner of the window.
// The buttons are in the sidebar. With a hidden sidebar they are in the toolbar.
enum WindowButtons {
    static let centerInTheSidebar = CGPoint(x: 29, y: 29)
    static let centerInTheToolbar = CGPoint(x: 25, y: 34)
    static let centerOnTheLockScreen = CGPoint(x: 25, y: 26)
    // The drawing "Home · Mac · First start" has no sidebar either.
    static let centerOnTheFirstStart = centerOnTheLockScreen
    // The width of the three buttons of macOS 27. The toolbar keeps this room for them.
    static let width = 60.0
}

extension EnvironmentValues {
    // The window fills the screen. macOS then shows no window buttons in the window.
    @Entry var windowIsFullScreen = false
}

// The bar above a session and above the empty state, as in the designs. With a hidden sidebar it
// also has the room of the window buttons and the button that shows the sidebar again.
struct DetailToolbar<Items: View>: View {
    let title: String
    var subtitle: String?
    @ViewBuilder var items: Items

    @AppStorage(SidebarState.isHiddenKey) private var sidebarIsHidden = false
    @Environment(\.windowIsFullScreen) private var windowIsFullScreen

    var body: some View {
        HStack(spacing: sidebarIsHidden ? 12 : 10) {
            if sidebarIsHidden {
                if !windowIsFullScreen {
                    Color.clear
                        .frame(width: WindowButtons.width)
                }

                Button {
                    sidebarIsHidden = false
                } label: {
                    Icon(.panelLeft, size: 16)
                        .foregroundStyle(Palette.secondaryLabel)
                        .frame(width: 28, height: 26)
                        .contentShape(RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .help("Show sidebar")
                .accessibilityLabel("Show sidebar")
            }

            // The two lines get the heights of the design. The font of macOS asks 1 point more for
            // each line, and the title is then too high.
            VStack(alignment: .leading, spacing: 0) {
                Text(title)
                    .font(.system(size: 15, weight: .semibold))
                    .lineLimit(1)
                    .frame(height: 18)
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .frame(height: 13)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            items
        }
        .padding(.leading, sidebarIsHidden ? 10 : 14)
        .padding(.trailing, 6)
        .frame(height: 52)
        .background(WindowDragArea())
    }
}
