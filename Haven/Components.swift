import AppKit
import HavenCore
import HavenLink
import SwiftUI

// The app icon in the panel and in the first run.
struct AppIconImage: View {
    let size: CGFloat

    var body: some View {
        Image(nsImage: NSApplication.shared.applicationIconImage)
            .resizable()
            .interpolation(.high)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

// The button of the designs: a white button with a thin border, or the purple button for the
// main action of a window.
struct HavenButtonStyle: ButtonStyle {
    enum Kind {
        case plain
        case main
        // A white button with red text, for "Remove" in a list.
        case removal
        // The red button that confirms a removal.
        case destructive
    }

    var kind = Kind.plain
    var fillsTheWidth = false
    // The buttons at the bottom of a small window and of a sheet are a little larger.
    var isLarge = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let radius: CGFloat = isLarge ? 7 : 6

        configuration.label
            .font(.system(size: 13, weight: weight))
            .foregroundStyle(textColor)
            .lineLimit(1)
            .padding(.horizontal, isLarge ? 14 : 11)
            .frame(maxWidth: fillsTheWidth ? .infinity : nil)
            .frame(height: isLarge ? 26 : 24)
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
        case .main: isLarge ? .semibold : .medium
        case .destructive: .semibold
        }
    }

    private var textColor: Color {
        switch kind {
        case .plain: .primary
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

extension ButtonStyle where Self == HavenButtonStyle {
    static var haven: HavenButtonStyle { HavenButtonStyle() }
    static var havenMain: HavenButtonStyle { HavenButtonStyle(kind: .main) }
    static var havenWide: HavenButtonStyle { HavenButtonStyle(fillsTheWidth: true) }
    static var havenRemoval: HavenButtonStyle { HavenButtonStyle(kind: .removal) }
    static var havenLarge: HavenButtonStyle { HavenButtonStyle(isLarge: true) }
    static var havenLargeMain: HavenButtonStyle { HavenButtonStyle(kind: .main, isLarge: true) }
    static var havenLargeDestructive: HavenButtonStyle { HavenButtonStyle(kind: .destructive, isLarge: true) }
}

// The button "Add a device" of the panel and of the settings. It opens the window of that name.
struct AddDeviceButton: View {
    @Environment(\.openWindow) private var openWindow
    var title = "Add a device"
    var showsPlus = true
    var afterOpen: () -> Void = {}

    var body: some View {
        Button {
            NSApplication.shared.activate()
            openWindow(id: AddDeviceWindow.id)
            afterOpen()
        } label: {
            HStack(spacing: 5) {
                if showsPlus {
                    Image(systemName: "plus")
                        .font(.system(size: 10, weight: .medium))
                }
                Text(title)
            }
        }
        .buttonStyle(.haven)
    }
}

// "Connected" with a green dot, or "Not connected".
struct DeviceStateLabel: View {
    let device: Device
    var fontSize: CGFloat = 11
    // The settings also show when the device had its last connection.
    var showsLastSeen = false

    var body: some View {
        HStack(spacing: 6) {
            if device.isConnected {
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

    private var text: String {
        guard !device.isConnected else {
            return "Connected"
        }
        guard showsLastSeen, let lastSeen = device.lastSeen else {
            return "Not connected"
        }
        return "Not connected · Last seen \(Self.text(for: lastSeen))"
    }

    // "today at 08:12", "yesterday at 17:40" or "3 Dec at 09:05".
    static func text(for moment: Date, calendar: Calendar = .current) -> String {
        let time = moment.formatted(date: .omitted, time: .shortened)
        if calendar.isDateInToday(moment) {
            return "today at \(time)"
        }
        if calendar.isDateInYesterday(moment) {
            return "yesterday at \(time)"
        }
        return "\(moment.formatted(.dateTime.day().month(.abbreviated))) at \(time)"
    }
}

// The green or orange line with an icon of the first run.
struct NoticeBox<Trailing: View>: View {
    enum Kind {
        case good
        case warning
    }

    let kind: Kind
    let text: String
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: kind == .good ? "checkmark.circle" : "exclamationmark.triangle")
                .font(.system(size: 14))
                .foregroundStyle(kind == .good ? Palette.greenText : Palette.warningText)
            Text(text)
                .font(.system(size: 12))
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            trailing
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(kind == .good ? Palette.greenFill : Palette.warningFill, in: .rect(cornerRadius: 10))
    }
}

extension NoticeBox where Trailing == EmptyView {
    init(kind: Kind, text: String) {
        self.init(kind: kind, text: text) { EmptyView() }
    }
}

// A group of rows on the gray box of the designs, with a line between two rows.
struct RowGroup<Content: View>: View {
    var rowHeight: CGFloat = 36
    @ViewBuilder let content: Content

    var body: some View {
        Group(subviews: content) { rows in
            VStack(spacing: 0) {
                ForEach(rows.indices, id: \.self) { index in
                    if index > 0 {
                        Rectangle()
                            .fill(Palette.boxBorder)
                            .frame(height: 1)
                    }

                    rows[index]
                        .padding(.horizontal, 12)
                        .frame(minHeight: rowHeight)
                }
            }
        }
        .background(Palette.groupBackground, in: .rect(cornerRadius: 10))
    }
}

// The small switch of the designs.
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
                Image(systemName: "power")
                    .font(.system(size: 12, weight: .semibold))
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
