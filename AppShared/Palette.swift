#if canImport(AppKit)
import AppKit
#else
import UIKit
#endif
import HavenLink
import SwiftUI

// The colors of the approved designs, for the light and the dark appearance. Portal and the Haven
// app share them.
enum Palette {
    static let accent = color(light: 0x7A3CF0, dark: 0xB48CFF)
    static let primaryButton = color(light: 0x7A3CF0, dark: 0x7C4DEB)
    static let selectedRow = color(light: 0x7A3CF0, lightAlpha: 0.08, dark: 0xB48CFF, darkAlpha: 0.12)
    // The three text colors of the designs: `$label`, `$secondary-label` and `$tertiary-label`.
    static let label = color(light: 0x000000, lightAlpha: 0.85, dark: 0xFFFFFF, darkAlpha: 0.9)
    static let secondaryLabel = color(light: 0x000000, lightAlpha: 0.55, dark: 0xFFFFFF, darkAlpha: 0.6)
    static let tertiaryLabel = color(light: 0x000000, lightAlpha: 0.26, dark: 0xFFFFFF, darkAlpha: 0.3)
    static let idle = color(light: 0x9A98A0, dark: 0x8E8C94)
    static let warning = color(light: 0xF59A0A, dark: 0xFFA51F)
    static let warningText = color(light: 0xA35F00, dark: 0xFFB54D)
    static let warningFill = color(light: 0xF59A0A, lightAlpha: 0.12, dark: 0xFFA51F, darkAlpha: 0.15)
    static let neutralFill = color(light: 0x8E8E93, lightAlpha: 0.12, dark: 0x98989D, darkAlpha: 0.18)
    static let box = color(light: 0x000000, lightAlpha: 0.03, dark: 0xFFFFFF, darkAlpha: 0.04)
    static let boxBorder = color(light: 0x000000, lightAlpha: 0.1, dark: 0xFFFFFF, darkAlpha: 0.1)
    static let windowBackground = color(light: 0xFFFFFF, dark: 0x1C1B20)
    static let groupBackground = color(light: 0xF6F5F8, dark: 0x2A2830)
    static let sidebarBackground = color(light: 0xF1EFF5, dark: 0x26242C)
    static let controlBackground = color(light: 0xFFFFFF, dark: 0x45424D)
    static let controlBorder = color(light: 0x000000, lightAlpha: 0.14, dark: 0xFFFFFF, darkAlpha: 0.12)
    static let green = color(light: 0x30C25A, dark: 0x32D35E)
    static let greenText = color(light: 0x1E8A3C, dark: 0x4ADE80)
    static let greenFill = color(light: 0x30C25A, lightAlpha: 0.12, dark: 0x32D35E, darkAlpha: 0.15)
    static let red = color(light: 0xF0443A, dark: 0xFF5A50)
    static let redText = color(light: 0xC0291F, dark: 0xFF8A80)
    static let redFill = color(light: 0xF0443A, lightAlpha: 0.1, dark: 0xFF5A50, darkAlpha: 0.15)
    // The lists and the keys of Portal for the iPhone.
    static let listBackground = color(light: 0xF2F1F6, dark: 0x0E0D11)
    static let listCard = color(light: 0xFFFFFF, dark: 0x1F1D24)
    static let separator = boxBorder
    static let keyBackground = color(light: 0xFFFFFF, dark: 0x5B5864)
    static let keyboardBackground = color(light: 0xD5D3DB, dark: 0x2E2C34)
    static let dim = color(light: 0x000000, lightAlpha: 0.35, dark: 0x000000, darkAlpha: 0.55)

    // SwiftUI asks a color for its value on a thread of its own, for example for the tint of a
    // glass button during an animation. A closure of the main actor then stops the app. So this
    // function and the two closures in it belong to no actor.
    private nonisolated static func color(light: UInt32, lightAlpha: Double = 1, dark: UInt32, darkAlpha: Double = 1) -> Color {
        #if canImport(AppKit)
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            return NSColor(hex: isDark ? dark : light, alpha: isDark ? darkAlpha : lightAlpha)
        })
        #else
        Color(uiColor: UIColor { traits in
            let isDark = traits.userInterfaceStyle == .dark
            return UIColor(hex: isDark ? dark : light, alpha: isDark ? darkAlpha : lightAlpha)
        })
        #endif
    }
}

extension View {
    // The text of this view and of each view inside it gets the three text colors of the
    // designs. `.primary`, `.secondary` and `.tertiary` then give these colors.
    func designTextColors() -> some View {
        foregroundStyle(Palette.label, Palette.secondaryLabel, Palette.tertiaryLabel)
    }

    // The line height of the designs for a text with more than one line: 1.35 times the text
    // size. A line of 13 points is then 18 points high.
    func designLineHeight(_ factor: Double = 1.35) -> some View {
        lineHeight(.multiple(factor: factor))
    }
}

#if canImport(AppKit)
private typealias PlatformColor = NSColor
#else
private typealias PlatformColor = UIColor
#endif

private nonisolated extension PlatformColor {
    convenience init(hex: UInt32, alpha: Double) {
        let red = CGFloat((hex >> 16) & 0xFF) / 255
        let green = CGFloat((hex >> 8) & 0xFF) / 255
        let blue = CGFloat(hex & 0xFF) / 255
        #if canImport(AppKit)
        self.init(srgbRed: red, green: green, blue: blue, alpha: alpha)
        #else
        self.init(red: red, green: green, blue: blue, alpha: alpha)
        #endif
    }
}

// Phase 1 has two states: the session runs, or it ended. A running session has the gray dot with
// a prompt. A crash, and a session that Haven lost, have the red dot with a cross. A normal end has
// the ring.
struct StateIcon: View {
    let session: SessionSummary

    var body: some View {
        ZStack {
            if !session.isEnded {
                Circle().fill(Palette.idle).frame(width: 14, height: 14)
                Mark(lines: Mark.prompt).stroke(.white, style: StrokeStyle(lineWidth: 1.44, lineCap: .round, lineJoin: .round))
                    .frame(width: 14, height: 14)
            } else if session.stoppedUnexpectedly {
                Circle().fill(Palette.red).frame(width: 14, height: 14)
                Mark(lines: Mark.cross).stroke(.white, style: StrokeStyle(lineWidth: 1.62, lineCap: .round))
                    .frame(width: 14, height: 14)
            } else {
                Circle().strokeBorder(Palette.idle, lineWidth: 1.5).frame(width: 12, height: 12)
            }
        }
        .frame(width: 20, height: 20)
        .accessibilityLabel(StateBadge.label(for: session) ?? "Running")
    }
}

// The white mark inside a state dot. The points are in the square of 16 by 16 of the design.
private nonisolated struct Mark: Shape {
    static let prompt: [[CGPoint]] = [
        [CGPoint(x: 4.6, y: 5.4), CGPoint(x: 7.2, y: 8), CGPoint(x: 4.6, y: 10.6)],
        [CGPoint(x: 8.6, y: 10.6), CGPoint(x: 11.4, y: 10.6)],
    ]
    static let cross: [[CGPoint]] = [
        [CGPoint(x: 5.4, y: 5.4), CGPoint(x: 10.6, y: 10.6)],
        [CGPoint(x: 10.6, y: 5.4), CGPoint(x: 5.4, y: 10.6)],
    ]

    let lines: [[CGPoint]]

    func path(in rect: CGRect) -> Path {
        let scale = rect.width / 16
        var path = Path()
        for line in lines {
            path.addLines(line.map { CGPoint(x: rect.minX + $0.x * scale, y: rect.minY + $0.y * scale) })
        }
        return path
    }
}

struct StateBadge: View {
    let session: SessionSummary

    static func label(for session: SessionSummary) -> String? {
        guard session.isEnded else {
            return nil
        }
        if session.wasLost {
            return "Lost"
        }
        return session.endedWithError ? "Ended with an error" : "Ended"
    }

    var body: some View {
        if let label = Self.label(for: session) {
            HStack(spacing: 6) {
                StateIcon(session: session)
                Text(label)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(session.stoppedUnexpectedly ? Palette.redText : Palette.secondaryLabel)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(session.stoppedUnexpectedly ? Palette.redFill : Palette.neutralFill, in: Capsule())
        }
    }
}
