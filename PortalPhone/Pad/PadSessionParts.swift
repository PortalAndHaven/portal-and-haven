import HavenClient
import HavenLink
import SwiftUI

// A round button of the title bar of a session on the iPad.
struct PadBarIcon: View {
    @Environment(\.isEnabled) private var isEnabled
    let icon: ImageResource

    var body: some View {
        Icon(icon, size: 18)
            .foregroundStyle(Palette.label)
            .frame(width: 36, height: 36)
            .background(Palette.neutralFill, in: Circle())
            .opacity(isEnabled ? 1 : 0.4)
            .contentShape(Circle().inset(by: -4))
    }
}

// The badge of a session of a Haven without a connection, as in the drawing "Session · iPad ·
// Connection lost".
struct PadOfflineBadge: View {
    var body: some View {
        HStack(spacing: 6) {
            Icon(.wifiOff, size: 14)
            Text("Offline")
                .font(.system(size: 12, weight: .semibold))
        }
        .foregroundStyle(Palette.secondaryLabel)
        .padding(.leading, 6)
        .padding(.trailing, 10)
        .padding(.vertical, 3)
        .background(Palette.neutralFill, in: Capsule())
    }
}

// The panel of an ended session is above the terminal on the iPad, as on the Mac (decision of
// 2026-12-13). See the drawings "Session · iPad · Ended" and "Session · iPad · Lost".
struct PadEndedPanel: View {
    let session: SessionSummary
    let hasScreen: Bool
    let close: () -> Void
    let continueSession: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            HStack(spacing: 12) {
                StateIcon(session: session)
                VStack(alignment: .leading, spacing: 2) {
                    Text(session.endedTitle)
                        .font(.system(size: 16, weight: .semibold))
                    Text(session.endedDetail(hasScreen: hasScreen))
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack(spacing: 10) {
                button("Close", color: Palette.label, fill: Palette.neutralFill, action: close)
                if session.canContinue == true {
                    button("Continue session", color: .white, fill: Palette.primaryButton, action: continueSession)
                }
            }
        }
        .padding(.vertical, 14)
        .padding(.horizontal, 18)
        .background(session.stoppedUnexpectedly ? Palette.redFill : Palette.neutralFill, in: RoundedRectangle(cornerRadius: 14))
    }

    private func button(_ title: String, color: Color, fill: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(color)
                .fixedSize()
                .padding(.horizontal, 18)
                .frame(height: 40)
                .background(fill, in: Capsule())
        }
        .buttonStyle(.plain)
    }
}
