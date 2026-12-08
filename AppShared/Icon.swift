#if canImport(AppKit)
import AppKit
#else
import UIKit
#endif
import SwiftUI

// One icon of the Lucide icon set, from `Icons.xcassets`. The designs use this set. The icon fills
// the box that its design frame gives to it. Its lines then get the width that the frame shows. It
// takes the foreground color of the view.
struct Icon: View {
    let image: ImageResource
    let size: CGFloat
    let label: String?

    // Give a label only when no text next to the icon says the same.
    init(_ image: ImageResource, size: CGFloat, label: String? = nil) {
        self.image = image
        self.size = size
        self.label = label
    }

    var body: some View {
        let icon = Image(image)
            .resizable()
            .frame(width: size, height: size)

        if let label {
            icon.accessibilityLabel(label)
        } else {
            icon.accessibilityHidden(true)
        }
    }
}

extension Image {
    // A menu and a bar of the system draw an image at the size of the image. They ignore a frame.
    // So this gives the icon as an image that has the size itself.
    static func icon(_ image: ImageResource, size: CGFloat) -> Image {
        #if canImport(AppKit)
        let sized = NSImage(size: NSSize(width: size, height: size), flipped: false) { box in
            NSImage(resource: image).draw(in: box)
            return true
        }
        sized.isTemplate = true
        return Image(nsImage: sized)
        #else
        let box = CGRect(x: 0, y: 0, width: size, height: size)
        let sized = UIGraphicsImageRenderer(bounds: box).image { _ in
            UIImage(resource: image).draw(in: box)
        }
        return Image(uiImage: sized.withRenderingMode(.alwaysTemplate))
        #endif
    }
}

extension Label where Title == Text, Icon == Image {
    // The label of an item in a menu or in a bar of the system.
    init(_ title: LocalizedStringKey, icon: ImageResource, size: CGFloat) {
        self.init {
            Text(title)
        } icon: {
            Image.icon(icon, size: size)
        }
    }
}

// The wait sign of the designs: the icon `loader-circle`. It turns one time each second.
struct Spinner: View {
    let size: CGFloat

    var body: some View {
        TimelineView(.animation) { moment in
            Icon(.loaderCircle, size: size)
                .rotationEffect(.degrees(moment.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1) * 360))
        }
        .foregroundStyle(Palette.secondaryLabel)
        .accessibilityElement()
        .accessibilityLabel("In progress")
    }
}
