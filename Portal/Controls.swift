import SwiftUI

// An SF Symbol in the box that the design gives to an icon. The symbol is as large as the box
// permits.
struct IconBox: View {
    let symbol: String
    let size: CGFloat
    let weight: Font.Weight

    init(_ symbol: String, size: CGFloat, weight: Font.Weight = .regular) {
        self.symbol = symbol
        self.size = size
        self.weight = weight
    }

    var body: some View {
        Image(systemName: symbol)
            .resizable()
            .scaledToFit()
            .fontWeight(weight)
            .frame(width: size, height: size)
    }
}

// The buttons of the sheets and of the panel of an ended session. `HavenButtonStyle` of the Haven
// app has the same values for its large buttons.
struct PortalButtonStyle: ButtonStyle {
    enum Kind {
        // The white button with a border, for "Cancel".
        case plain
        case main
        case destructive
        // The gray button without a border, for "Close".
        case neutral
    }

    var kind = Kind.plain
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: kind == .plain ? .regular : .semibold))
            .foregroundStyle(textColor)
            .lineLimit(1)
            .padding(.horizontal, kind == .neutral ? 12 : 14)
            .frame(height: 26)
            .background(fill, in: .rect(cornerRadius: 7))
            .overlay {
                if kind == .plain {
                    RoundedRectangle(cornerRadius: 7).strokeBorder(Palette.controlBorder)
                }
            }
            .opacity(isEnabled ? (configuration.isPressed ? 0.7 : 1) : 0.45)
            .contentShape(.rect(cornerRadius: 7))
    }

    private var textColor: Color {
        switch kind {
        case .plain, .neutral: Palette.label
        case .main, .destructive: .white
        }
    }

    private var fill: Color {
        switch kind {
        case .plain: Palette.controlBackground
        case .main: Palette.primaryButton
        case .destructive: Palette.red
        case .neutral: Palette.neutralFill
        }
    }
}

// A text field with the fill and the border of the designs. The border is purple while the field
// has the keyboard.
struct PortalTextField: View {
    let title: String
    @Binding var text: String
    @FocusState private var hasFocus: Bool

    init(_ title: String, text: Binding<String>) {
        self.title = title
        _text = text
    }

    var body: some View {
        TextField(title, text: $text)
            .labelsHidden()
            .textFieldStyle(.plain)
            .font(.system(size: 13))
            .padding(.horizontal, 8)
            .frame(height: 26)
            .background(Palette.controlBackground, in: .rect(cornerRadius: 6))
            .overlay {
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(hasFocus ? Palette.accent : Palette.controlBorder, lineWidth: hasFocus ? 2 : 1)
            }
            .focused($hasFocus)
    }
}

// The switch of the designs: 26 by 15 points. The smallest switch of macOS 27 is 36 by 16. No
// design shows a switch that is off, so that state has the gray of the state dot.
struct PortalSwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button {
            configuration.isOn.toggle()
        } label: {
            Circle()
                .fill(.white)
                .frame(width: 12, height: 12)
                .padding(1.5)
                .frame(width: 26, height: 15, alignment: configuration.isOn ? .trailing : .leading)
                .background(configuration.isOn ? Palette.primaryButton : Palette.idle, in: Capsule())
                .contentShape(Capsule())
                .animation(.default, value: configuration.isOn)
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation {
            Toggle(isOn: configuration.$isOn) {
                configuration.label
            }
            .toggleStyle(.switch)
        }
    }
}

// A button that shows only its label. When it is off, the label has the opacity of the design.
struct LabelOnlyButtonStyle: ButtonStyle {
    let offOpacity: Double
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(isEnabled ? (configuration.isPressed ? 0.7 : 1) : offOpacity)
    }
}
