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

// A menu and a bar of the system draw an image at the size of the image. They ignore a frame. So
// these functions give the icon as an image that has the size itself.
#if canImport(AppKit)
extension Image {
    // On the Mac the image has its color itself too. A menu in a window with a tint gives that
    // tint only to a symbol of the system. It draws each other template image black, also in
    // the dark look.
    static func icon(_ image: ImageResource, size: CGFloat, color: Color) -> Image {
        let color = NSColor(color)
        let sized = NSImage(size: NSSize(width: size, height: size), flipped: false) { box in
            NSImage(resource: image).draw(in: box)
            (colorOfTheMenuRow ?? color).set()
            box.fill(using: .sourceAtop)
            return true
        }
        return Image(nsImage: sized)
    }

    // A menu draws the icon of a row in an image view. On the highlighted row and on a row that
    // is off, it gives that view the color of the text of the row. macOS gives this color to a
    // template image only. So an image that has its color itself takes it here.
    private static var colorOfTheMenuRow: NSColor? {
        (NSView.focusView as? NSImageView)?.contentTintColor
    }
}
#else
extension Image {
    static func icon(_ image: ImageResource, size: CGFloat) -> Image {
        let box = CGRect(x: 0, y: 0, width: size, height: size)
        let sized = UIGraphicsImageRenderer(bounds: box).image { _ in
            UIImage(resource: image).draw(in: box)
        }
        return Image(uiImage: sized.withRenderingMode(.alwaysTemplate))
    }

    // An icon that has its color itself, for the light and for the dark look. A menu of iOS
    // draws a template image in the color of its text.
    static func icon(_ image: ImageResource, size: CGFloat, color: Color) -> Image {
        let box = CGRect(x: 0, y: 0, width: size, height: size)
        let format = UIGraphicsImageRendererFormat.preferred()
        let renderer = UIGraphicsImageRenderer(bounds: box, format: format)
        let looks = UIImageAsset()
        // Each look names the scale of its image. Without it, iOS draws the image at a
        // different size.
        let traits = [UIUserInterfaceStyle.light, .dark].map { style in
            UITraitCollection { traits in
                traits.userInterfaceStyle = style
                traits.displayScale = format.scale
            }
        }
        for look in traits {
            let tinted = UIImage(resource: image).withTintColor(UIColor(color).resolvedColor(with: look), renderingMode: .alwaysOriginal)
            let sized = renderer.image { _ in
                tinted.draw(in: box)
            }
            looks.register(sized.withRenderingMode(.alwaysOriginal), with: look)
        }
        return Image(uiImage: looks.image(with: traits[0]))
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
#endif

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
