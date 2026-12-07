import AppKit
import HavenCore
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
    }

    var kind = Kind.plain
    var fillsTheWidth = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: kind == .main ? .medium : .regular))
            .foregroundStyle(kind == .main ? Color.white : Color.primary)
            .lineLimit(1)
            .padding(.horizontal, 11)
            .frame(maxWidth: fillsTheWidth ? .infinity : nil)
            .frame(height: 24)
            .background(kind == .main ? Palette.primaryButton : Palette.controlBackground, in: .rect(cornerRadius: 6))
            .overlay {
                if kind == .plain {
                    RoundedRectangle(cornerRadius: 6).strokeBorder(Palette.controlBorder)
                }
            }
            .opacity(isEnabled ? (configuration.isPressed ? 0.7 : 1) : 0.45)
            .contentShape(.rect(cornerRadius: 6))
    }
}

extension ButtonStyle where Self == HavenButtonStyle {
    static var haven: HavenButtonStyle { HavenButtonStyle() }
    static var havenMain: HavenButtonStyle { HavenButtonStyle(kind: .main) }
    static var havenWide: HavenButtonStyle { HavenButtonStyle(fillsTheWidth: true) }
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
