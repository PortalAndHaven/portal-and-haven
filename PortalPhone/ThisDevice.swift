import HavenClient
import HavenLink
import SwiftUI
import UIKit

// The device that Portal runs on. The iPhone and the iPad have the same app.
enum ThisDevice {
    static let isAnIPad = UIDevice.current.userInterfaceIdiom == .pad

    // The name in a text, as in "This iPad has no network connection."
    static let name = isAnIPad ? "iPad" : "iPhone"

    static let kind: DeviceKind = isAnIPad ? .iPad : .iPhone
}

extension EnvironmentValues {
    // A narrow window of the iPad shows the screens of the iPhone (decision of 2026-12-03).
    var isAWideWindowOfTheIPad: Bool {
        ThisDevice.isAnIPad && horizontalSizeClass == .regular
    }

    // True for the screens next to the sidebar of the iPad.
    @Entry var isNextToTheSidebar = false
    // The width at the top left that the buttons of iPadOS cover in a window that is not full screen.
    // Zero for a screen that has the sidebar at its left.
    @Entry var widthOfTheWindowButtons: CGFloat = 0
    // The color of a card. The iPad has its cards on a white screen, and the iPhone on a gray one.
    @Entry var cardFill = Palette.listCard
}

extension View {
    // A sheet of the iPhone comes from the bottom of the screen: as high as the screen, or with a
    // height of its own. On the iPad a sheet is in the center and has the size of its drawing. The
    // sheet has the colors of the iPhone, also above a screen next to the sidebar.
    func sheetSize(onTheIPad size: CGSize, heightOnTheIPhone height: CGFloat? = nil) -> some View {
        modifier(SheetSize(size: size, height: height))
    }
}

private struct SheetSize: ViewModifier {
    let size: CGSize
    let height: CGFloat?

    func body(content: Content) -> some View {
        let detents: Set<PresentationDetent> = height.map { [.height($0)] } ?? [.large]

        if ThisDevice.isAnIPad {
            content
                .environment(\.isNextToTheSidebar, false)
                .environment(\.cardFill, Palette.listCard)
                .frame(idealWidth: size.width, maxWidth: .infinity, idealHeight: size.height, maxHeight: .infinity)
                .presentationSizing(.fitted)
                .presentationDetents(detents)
        } else {
            content
                .presentationDetents(detents)
                .presentationDragIndicator(.visible)
        }
    }
}
