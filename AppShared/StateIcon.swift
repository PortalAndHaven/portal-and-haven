import HavenLink
import SwiftUI

// The component "State Icon" of the designs. It has no mark for a session that Haven lost, so
// such a session has the cross of an error.
struct StateIcon: View {
    let state: SessionState
    let label: String

    init(session: SessionSummary) {
        state = session.state
        label = session.stateLabel
    }

    var body: some View {
        ZStack {
            switch state {
            case .working:
                WorkingMark()
            case .needsInput:
                dot(Palette.warning, Mark.question)
            case .done:
                dot(Palette.green, Mark.check)
            case .terminal:
                dot(Palette.idle, Mark.prompt)
            case .endedWithError, .lost:
                dot(Palette.red, Mark.cross)
            case .ended:
                Circle().strokeBorder(Palette.idle, lineWidth: 1.5).frame(width: 14, height: 14)
            }
        }
        .frame(width: 20, height: 20)
        .accessibilityElement()
        .accessibilityLabel(label)
    }

    // A screen can have one pixel for each point. So the marks have lines of 2 points: a thinner
    // line is not clear there.
    private func dot(_ color: Color, _ mark: Mark) -> some View {
        Circle()
            .fill(color)
            .overlay {
                mark.stroke(.white, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            }
            .frame(width: 16, height: 16)
    }
}

// The design draws the rays of a session that works as a still picture. The mark turns in eight
// steps each second, so the user sees that the session works. It stands still for a user who
// asked macOS or iOS for less motion.
private struct WorkingMark: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if reduceMotion {
            rays(turnedBy: 0)
        } else {
            TimelineView(.animation(minimumInterval: 1.0 / 8)) { moment in
                rays(turnedBy: Int(moment.date.timeIntervalSinceReferenceDate * 8) % 8)
            }
        }
    }

    // The sizes are those of the design, in its square of 20 by 20.
    private func rays(turnedBy steps: Int) -> some View {
        Canvas { context, size in
            let scale = size.width / 20
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            for ray in 0..<8 {
                let angle = Double(ray + steps) * .pi / 4
                var line = Path()
                line.move(to: CGPoint(x: center.x + cos(angle) * 2.8 * scale, y: center.y + sin(angle) * 2.8 * scale))
                line.addLine(to: CGPoint(x: center.x + cos(angle) * 6.1 * scale, y: center.y + sin(angle) * 6.1 * scale))
                context.opacity = 1 - Double(ray) * 0.1
                context.stroke(line, with: .foreground, style: StrokeStyle(lineWidth: 1.5 * scale, lineCap: .round))
            }
        }
        .foregroundStyle(Palette.secondaryLabel)
        .frame(width: 20, height: 20)
    }
}

// The white mark inside a state dot. The points are in the square of 16 by 16 of the design.
private nonisolated struct Mark: Shape {
    static let question = Mark { path in
        path.move(to: CGPoint(x: 5.9, y: 6.1))
        path.addCurve(to: CGPoint(x: 10.1, y: 6.1), control1: CGPoint(x: 5.9, y: 3.5), control2: CGPoint(x: 10.1, y: 3.5))
        path.addCurve(to: CGPoint(x: 8, y: 9.2), control1: CGPoint(x: 10.1, y: 7.7), control2: CGPoint(x: 8, y: 7.6))
        path.move(to: CGPoint(x: 8, y: 11.75))
        path.addLine(to: CGPoint(x: 8, y: 11.8))
    }
    static let prompt = Mark { path in
        path.addLines([CGPoint(x: 4.9, y: 5.8), CGPoint(x: 7.1, y: 8), CGPoint(x: 4.9, y: 10.2)])
        path.addLines([CGPoint(x: 8.4, y: 10.4), CGPoint(x: 11.2, y: 10.4)])
    }
    static let cross = Mark { path in
        path.addLines([CGPoint(x: 5.6, y: 5.6), CGPoint(x: 10.4, y: 10.4)])
        path.addLines([CGPoint(x: 10.4, y: 5.6), CGPoint(x: 5.6, y: 10.4)])
    }
    static let check = Mark { path in
        path.addLines([CGPoint(x: 4.8, y: 8.3), CGPoint(x: 7.1, y: 10.6), CGPoint(x: 11.3, y: 5.8)])
    }

    private let drawn: Path

    init(_ draw: (inout Path) -> Void) {
        var path = Path()
        draw(&path)
        drawn = path
    }

    func path(in rect: CGRect) -> Path {
        let scale = rect.width / 16
        return drawn.applying(CGAffineTransform(translationX: rect.minX, y: rect.minY).scaledBy(x: scale, y: scale))
    }
}

// The component "State Badge" of the designs.
struct StateBadge: View {
    let session: SessionSummary

    var body: some View {
        HStack(spacing: 6) {
            StateIcon(session: session)
            Text(session.stateLabel)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(textColor)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(fill, in: Capsule())
    }

    private var textColor: Color {
        switch session.state {
        case .needsInput: Palette.warningText
        case .done: Palette.greenText
        case .endedWithError, .lost: Palette.redText
        case .working, .terminal, .ended: Palette.secondaryLabel
        }
    }

    private var fill: Color {
        switch session.state {
        case .needsInput: Palette.warningFill
        case .done: Palette.greenFill
        case .endedWithError, .lost: Palette.redFill
        case .working, .terminal, .ended: Palette.neutralFill
        }
    }
}
