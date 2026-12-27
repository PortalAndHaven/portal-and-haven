import HavenWire
import SwiftUI

// A number in two groups with a dash between them, such as "482 - 936". VoiceOver reads each digit, as
// the user types or compares them. Two groups would be read as two numbers.
struct SplitNumber: View {
    let parts: (String, String)
    let size: CGFloat
    // The line of the mono font of the design is higher than the line of the system font.
    let height: CGFloat

    var body: some View {
        HStack(spacing: 10) {
            Text(parts.0)
            RoundedRectangle(cornerRadius: 1)
                .fill(Palette.tertiaryLabel)
                .frame(width: 10, height: 2)
            Text(parts.1)
        }
        .font(.system(size: size, weight: .semibold, design: .monospaced))
        .tracking(3)
        .frame(height: height)
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isStaticText)
        .accessibilityLabel((parts.0 + parts.1).map(String.init).joined(separator: " "))
    }
}

// The number that Haven and Portal both show while the user confirms a new device.
struct CheckNumberBox: View {
    #if os(macOS)
    private static let size: CGFloat = 24
    private static let height: CGFloat = 32
    private static let fill = Palette.groupBackground
    #else
    private static let size: CGFloat = 28
    private static let height: CGFloat = 37
    private static let fill = Palette.listCard
    #endif

    let number: CheckNumber

    var body: some View {
        SplitNumber(parts: number.parts, size: Self.size, height: Self.height)
            .padding(.vertical, 8)
            .padding(.horizontal, 18)
            .background(Self.fill, in: RoundedRectangle(cornerRadius: 10))
    }
}
