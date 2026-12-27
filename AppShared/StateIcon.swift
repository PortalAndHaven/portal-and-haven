import HavenLink
import SwiftUI

// The component "State Icon" of the designs. It has no mark for a session that Haven lost, so
// such a session has the cross of an error.
struct StateIcon: View {
    let state: SessionState
    let label: String
    let isStill: Bool

    // `isStill` is for a picture of a row, such as the image of a drag. macOS draws that picture
    // one time.
    init(session: SessionSummary, isStill: Bool = false) {
        state = session.state
        label = session.stateLabel
        self.isStill = isStill
    }

    var body: some View {
        ZStack {
            switch state {
            case .working:
                WorkingMark(isStill: isStill)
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
    let isStill: Bool

    var body: some View {
        if isStill || reduceMotion {
            stillRays
        } else {
            TurningMark(picture: .rays, size: 20)
        }
    }

    private var stillRays: some View {
        Canvas { context, size in
            let style = StrokeStyle(lineWidth: WorkingRays.lineWidth(size: size.width), lineCap: .round)
            for ray in 0..<WorkingRays.count {
                context.opacity = WorkingRays.opacity(of: ray)
                context.stroke(Path(WorkingRays.path(of: ray, turnedBy: 0, size: size.width)), with: .foreground, style: style)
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

// The component "State Badge" of the designs. A session with no state of its own has no badge: the name
// of its program tells the user nothing new.
struct StateBadge: View {
    let session: SessionSummary
    // The iPad has the badge in the size of the component. On the Mac it is smaller.
    var isLarge = false

    var body: some View {
        if session.hasAStateOfItsOwn {
            HStack(spacing: 6) {
                StateIcon(session: session)
                Text(session.stateLabel)
                    .font(.system(size: isLarge ? 12 : 11, weight: .semibold))
                    .foregroundStyle(textColor)
            }
            .padding(.leading, isLarge ? 6 : 8)
            .padding(.trailing, isLarge ? 10 : 8)
            .padding(.vertical, 3)
            .background(fill, in: Capsule())
        }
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
