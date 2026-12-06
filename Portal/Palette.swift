import AppKit
import HavenLink
import SwiftUI

// The colors of the approved designs, for the light and the dark appearance.
enum Palette {
    static let accent = color(light: 0x7A3CF0, dark: 0xB48CFF)
    static let primaryButton = color(light: 0x7A3CF0, dark: 0x7C4DEB)
    static let selectedRow = color(light: 0x7A3CF0, lightAlpha: 0.08, dark: 0xB48CFF, darkAlpha: 0.12)
    static let idle = color(light: 0x9A98A0, dark: 0x9A98A0)
    static let error = color(light: 0xF0443A, dark: 0xF0443A)
    static let errorText = color(light: 0xC0291F, dark: 0xFF6B61)
    static let warning = color(light: 0xF59A0A, dark: 0xFFA51F)
    static let warningText = color(light: 0xA35F00, dark: 0xFFB54D)
    static let neutralFill = color(light: 0x8E8E93, lightAlpha: 0.12, dark: 0x98989D, darkAlpha: 0.18)
    static let box = color(light: 0x000000, lightAlpha: 0.03, dark: 0xFFFFFF, darkAlpha: 0.04)
    static let boxBorder = color(light: 0x000000, lightAlpha: 0.1, dark: 0xFFFFFF, darkAlpha: 0.1)

    private static func color(light: UInt32, lightAlpha: Double = 1, dark: UInt32, darkAlpha: Double = 1) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            return nsColor(isDark ? dark : light, alpha: isDark ? darkAlpha : lightAlpha)
        })
    }

    private static func nsColor(_ hex: UInt32, alpha: Double) -> NSColor {
        NSColor(
            srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: alpha
        )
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
                Mark(lines: Mark.prompt).stroke(.white, style: StrokeStyle(lineWidth: 1.3, lineCap: .round, lineJoin: .round))
                    .frame(width: 14, height: 14)
            } else if session.stoppedUnexpectedly {
                Circle().fill(Palette.error).frame(width: 14, height: 14)
                Mark(lines: Mark.cross).stroke(.white, style: StrokeStyle(lineWidth: 1.4, lineCap: .round))
                    .frame(width: 14, height: 14)
            } else {
                Circle().strokeBorder(Palette.idle, lineWidth: 1.5).frame(width: 12, height: 12)
            }
        }
        .frame(width: 20, height: 20)
        .accessibilityLabel(StateBadge.label(for: session) ?? "Runs")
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

// The label next to the title of an ended session.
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
            HStack(spacing: 4) {
                StateIcon(session: session)
                Text(label)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(session.stoppedUnexpectedly ? Palette.errorText : .secondary)
            }
            .padding(.leading, 4)
            .padding(.trailing, 10)
            .padding(.vertical, 3)
            .background(session.stoppedUnexpectedly ? Palette.error.opacity(0.15) : Palette.neutralFill, in: Capsule())
        }
    }
}
