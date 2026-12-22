import SwiftUI

// The note of the drawings "Session · Mac · Sending an image" and "Session · iPhone · Sending an
// image", at the bottom of the terminal while Portal sends a file to the Haven of the session. The
// drawing "Session · iPhone · Opening a file" has the same note for the way back. A click on it goes
// to the terminal.
struct SendingNote: View {
    let text: String

    // The ends of the drawing are half circles. The standard capsule has flatter ends.
    private let shape = Capsule(style: .circular)

    var body: some View {
        HStack(spacing: 8) {
            Spinner(size: 14)
            Text(text)
                .font(.system(size: 13))
                .foregroundStyle(Palette.label)
                .lineLimit(1)
        }
        .padding(.leading, 11)
        .padding(.trailing, 14)
        .frame(height: 32)
        // The shadow is of the shape only. On the whole view, the text also has a shadow on the fill.
        .background {
            shape
                .fill(Palette.controlBackground)
                .shadow(color: .black.opacity(0.35), radius: 9, y: 6)
        }
        .overlay(shape.strokeBorder(Palette.controlBorder))
        .allowsHitTesting(false)
    }
}
