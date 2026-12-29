import AppKit
import HavenCore
import HavenLink
import SwiftUI

struct AppIconImage: View {
    let size: CGFloat

    private static let shape = NSApplication.shared.applicationIconImage.croppedToItsShape()

    var body: some View {
        Image(nsImage: Self.shape)
            .resizable()
            .interpolation(.high)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

extension NSImage {
    // macOS draws an app icon with empty room and a shadow around its shape. The designs show the
    // shape at the full size of the icon. So this gives the picture of the shape only.
    func croppedToItsShape() -> NSImage {
        let side = 512
        let opaque: UInt8 = 200
        guard let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ) else {
            return self
        }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        draw(in: NSRect(x: 0, y: 0, width: side, height: side))
        NSGraphicsContext.restoreGraphicsState()

        guard let data = bitmap.bitmapData else {
            return self
        }
        var columns = side..<side
        var rows = side..<side
        for row in 0..<side {
            for column in 0..<side where data[row * bitmap.bytesPerRow + column * 4 + 3] > opaque {
                columns = columns.isEmpty ? column..<(column + 1) : min(columns.lowerBound, column)..<max(columns.upperBound, column + 1)
                rows = rows.isEmpty ? row..<(row + 1) : rows.lowerBound..<(row + 1)
            }
        }
        let shape = CGRect(x: columns.lowerBound, y: rows.lowerBound, width: columns.count, height: rows.count)
        guard !columns.isEmpty, let cropped = bitmap.cgImage?.cropping(to: shape) else {
            return self
        }
        return NSImage(cgImage: cropped, size: NSSize(width: cropped.width, height: cropped.height))
    }
}

struct HavenTextField: View {
    let name: String
    @Binding var text: String
    let width: CGFloat

    var body: some View {
        TextField(name, text: $text)
            .textFieldStyle(.plain)
            .font(.system(size: 13))
            .padding(.horizontal, 8)
            .frame(width: width, height: 26)
            .background(Palette.controlBackground, in: .rect(cornerRadius: 6))
            .overlay {
                RoundedRectangle(cornerRadius: 6).strokeBorder(Palette.controlBorder)
            }
    }
}

struct HavenButtonStyle: ButtonStyle {
    enum Kind {
        case plain
        case main
        // A white button with red text, for "Remove" in a list.
        case removal
        // The red button that confirms a removal.
        case destructive
    }

    enum Size {
        // The buttons of the first run.
        case small
        // The buttons of the panel and of the settings.
        case medium
        // The buttons at the bottom of a small window and of a sheet.
        case large

        var height: CGFloat {
            switch self {
            case .small: 22
            case .medium: 24
            case .large: 26
            }
        }

        var sidePadding: CGFloat {
            switch self {
            case .small: 11
            case .medium: 12
            case .large: 14
            }
        }
    }

    var kind = Kind.plain
    var size = Size.medium
    var fillsTheWidth = false
    // The design gives "Add a device" with the plus sign a smaller padding than its size has.
    var sidePadding: CGFloat?
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let radius: CGFloat = size == .large ? 7 : 6

        configuration.label
            .font(.system(size: 13, weight: weight))
            .foregroundStyle(textColor)
            .lineLimit(1)
            .padding(.horizontal, sidePadding ?? size.sidePadding)
            .frame(maxWidth: fillsTheWidth ? .infinity : nil)
            .frame(height: size.height)
            .background(fill, in: .rect(cornerRadius: radius))
            .overlay {
                if kind == .plain || kind == .removal {
                    RoundedRectangle(cornerRadius: radius).strokeBorder(Palette.controlBorder)
                }
            }
            .opacity(isEnabled ? (configuration.isPressed ? 0.7 : 1) : 0.45)
            .contentShape(.rect(cornerRadius: radius))
    }

    private var weight: Font.Weight {
        switch kind {
        case .plain, .removal: .regular
        case .main: size == .large ? .semibold : .medium
        case .destructive: .semibold
        }
    }

    private var textColor: Color {
        switch kind {
        case .plain: Palette.label
        case .removal: Palette.red
        case .main, .destructive: .white
        }
    }

    private var fill: Color {
        switch kind {
        case .plain, .removal: Palette.controlBackground
        case .main: Palette.primaryButton
        case .destructive: Palette.red
        }
    }
}

// A small text in the accent color, for a button in the row of a setting.
struct TextButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(Palette.accent)
            .opacity(isEnabled ? (configuration.isPressed ? 0.7 : 1) : 0.45)
            .contentShape(.rect)
    }
}

extension ButtonStyle where Self == HavenButtonStyle {
    static var havenSmall: HavenButtonStyle { HavenButtonStyle(size: .small) }
    static var havenSmallMain: HavenButtonStyle { HavenButtonStyle(kind: .main, size: .small) }
    static var havenMain: HavenButtonStyle { HavenButtonStyle(kind: .main) }
    static var havenWide: HavenButtonStyle { HavenButtonStyle(fillsTheWidth: true) }
    static var havenRemoval: HavenButtonStyle { HavenButtonStyle(kind: .removal) }
    static var havenLarge: HavenButtonStyle { HavenButtonStyle(size: .large) }
    static var havenLargeMain: HavenButtonStyle { HavenButtonStyle(kind: .main, size: .large) }
    static var havenLargeDestructive: HavenButtonStyle { HavenButtonStyle(kind: .destructive, size: .large) }
}

struct AddDeviceButton: View {
    @Environment(\.openWindow) private var openWindow
    var title = "Add a device"
    var showsPlus = true
    var size = HavenButtonStyle.Size.medium
    var afterOpen: () -> Void = {}

    var body: some View {
        Button {
            NSApplication.shared.activate()
            openWindow(id: AddDeviceWindow.id)
            afterOpen()
        } label: {
            HStack(spacing: 5) {
                if showsPlus {
                    Icon(.plus, size: 12)
                }
                Text(title)
            }
        }
        .buttonStyle(HavenButtonStyle(size: size, sidePadding: showsPlus ? 10 : nil))
    }
}

// The name of the Mac with the note "This Mac", for the row of Portal on this Mac.
struct ThisMacName: View {
    let name: String
    var weight = Font.Weight.regular

    var body: some View {
        HStack(spacing: 6) {
            Text(name)
                .font(.system(size: 13, weight: weight))
                .lineLimit(1)
            Text("This Mac")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .layoutPriority(1)
        }
    }
}

struct DeviceStateLabel: View {
    let isConnected: Bool
    let text: String
    let fontSize: CGFloat

    // The settings also show when the device had its last connection.
    init(device: Device, fontSize: CGFloat = 11, showsLastSeen: Bool = false) {
        isConnected = device.isConnected
        text = ConnectionText.text(isConnected: device.isConnected, lastSeen: showsLastSeen ? device.lastSeen : nil)
        self.fontSize = fontSize
    }

    init(portal: LocalPortal, fontSize: CGFloat = 11) {
        isConnected = portal.isConnected
        text = Self.text(for: portal)
        self.fontSize = fontSize
    }

    // The text tells what the person can look at, so the caller makes it.
    init(person: Person, state: String) {
        isConnected = person.isConnected
        text = state
        fontSize = 11
    }

    var body: some View {
        HStack(spacing: 6) {
            if isConnected {
                Circle()
                    .fill(Palette.green)
                    .frame(width: 6, height: 6)
            }
            Text(text)
                .font(.system(size: fontSize))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }

    private static func text(for portal: LocalPortal) -> String {
        if portal.isBlocked {
            return "Blocked"
        }
        return ConnectionText.text(isConnected: portal.isConnected, lastSeen: nil)
    }
}

struct NoticeBox<Trailing: View>: View {
    enum Kind {
        case good
        case warning
        // A fact that is no problem, such as a list with nothing in it.
        case neutral

        var icon: ImageResource {
            switch self {
            case .good: .circleCheck
            case .warning: .triangleAlert
            case .neutral: .info
            }
        }

        var iconColor: Color {
            switch self {
            case .good: Palette.greenText
            case .warning: Palette.warningText
            case .neutral: Palette.secondaryLabel
            }
        }

        var fill: Color {
            switch self {
            case .good: Palette.greenFill
            case .warning: Palette.warningFill
            case .neutral: Palette.groupBackground
            }
        }
    }

    let kind: Kind
    let text: String
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 10) {
            Icon(kind.icon, size: 16)
                .foregroundStyle(kind.iconColor)
            Text(text)
                .font(.system(size: 12))
                .designLineHeight()
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            trailing
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(kind.fill, in: .rect(cornerRadius: 10))
    }
}

extension NoticeBox where Trailing == EmptyView {
    init(kind: Kind, text: String) {
        self.init(kind: kind, text: text) { EmptyView() }
    }
}

struct RowGroup<Content: View>: View {
    var rowHeight: CGFloat = 36
    @ViewBuilder let content: Content

    var body: some View {
        Group(subviews: content) { rows in
            VStack(spacing: 0) {
                ForEach(rows.indices, id: \.self) { index in
                    rows[index]
                        .padding(.horizontal, 12)
                        .frame(maxWidth: .infinity, minHeight: rowHeight)
                        .overlay(alignment: .bottom) {
                            if index < rows.count - 1 {
                                Rectangle()
                                    .fill(Palette.boxBorder)
                                    .frame(height: 1)
                            }
                        }
                }
            }
        }
        .background(Palette.groupBackground, in: .rect(cornerRadius: 10))
    }
}

struct SmallSwitch: View {
    let label: String
    @Binding var isOn: Bool

    var body: some View {
        Toggle(label, isOn: $isOn)
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.mini)
    }
}

// The red box of the panel when the app has no answer of havend.
struct ProblemBox: View {
    let title: String
    let text: String
    // Without a title, the box has no button.
    var buttonTitle: String?
    var action: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Icon(.powerOff, size: 14)
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
            }
            .foregroundStyle(Palette.redText)

            Text(text)
                .font(.system(size: 12))
                .fixedSize(horizontal: false, vertical: true)

            if let buttonTitle {
                HStack {
                    Spacer()
                    Button(buttonTitle, action: action)
                        .buttonStyle(.havenMain)
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.redFill, in: .rect(cornerRadius: 8))
    }
}

// The orange box of the panel for something that the user can want to change.
struct WarningBox: View {
    let icon: ImageResource
    let title: String
    let text: String
    var buttonTitle: String?
    var action: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Icon(icon, size: 14)
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
            }
            .foregroundStyle(Palette.warningText)

            Text(text)
                .font(.system(size: 12))
                .fixedSize(horizontal: false, vertical: true)

            if let buttonTitle {
                HStack {
                    Spacer()
                    Button(buttonTitle, action: action)
                        .buttonStyle(.havenMain)
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.warningFill, in: .rect(cornerRadius: 8))
    }
}

// The purple box of the panel about an update that waits for the user, as in the drawing "Menu
// bar panel · Update available".
struct WaitingUpdateBox: View {
    let update: AppUpdates.WaitingUpdate
    let action: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Icon(.refreshCw, size: 14)
                Text(update.title)
                    .font(.system(size: 13, weight: .semibold))
            }
            .foregroundStyle(Palette.accent)

            Text(update.message)
                .font(.system(size: 12))
                .fixedSize(horizontal: false, vertical: true)

            HStack {
                Spacer()
                Button(update.button, action: action)
                    .buttonStyle(.havenMain)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.accentFill, in: .rect(cornerRadius: 8))
    }
}
