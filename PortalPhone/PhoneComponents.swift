import HavenClient
import SwiftUI

// The parts that the screens of Portal for the iPhone share. The sizes come from the approved
// designs.

// The card of a list: the rows of one project, of one group of settings and so on.
struct ListCard<Content: View>: View {
    var radius: CGFloat = 16
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) {
            content
        }
        .background(Palette.listCard, in: RoundedRectangle(cornerRadius: radius))
    }
}

// The line between two rows of a card.
struct RowSeparator: View {
    var inset: CGFloat = 16

    var body: some View {
        Rectangle()
            .fill(Palette.separator)
            .frame(height: 1)
            .padding(.leading, inset)
    }
}

// The label above a group, in capitals.
struct GroupLabel: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// The small text below a group.
struct GroupHint: View {
    let text: String
    var color: Color = .secondary

    var body: some View {
        Text(text)
            .font(.system(size: 13))
            .foregroundStyle(color)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
    }
}

// The large button of a screen, in the accent color.
struct MainButton: View {
    let title: String
    var symbol: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if let symbol {
                    Image(systemName: symbol)
                        .font(.system(size: 16, weight: .semibold))
                }
                Text(title)
                    .font(.system(size: 17, weight: .semibold))
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .frame(height: 52)
            .background(Palette.primaryButton, in: Capsule())
        }
        .buttonStyle(.plain)
    }
}

// A card with numbered steps, as on the first start and in "Add a Haven".
struct NumberedSteps: View {
    let steps: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                HStack(spacing: 12) {
                    Text("\(index + 1)")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(Palette.accent)
                        .frame(width: 26, height: 26)
                        .background(Palette.selectedRow, in: Circle())
                    Text(step)
                        .font(.system(size: 16))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(18)
        .background(Palette.listCard, in: RoundedRectangle(cornerRadius: 16))
    }
}

// The orange banner for a Haven that Portal cannot reach, with "Retry now" at the right.
struct WarningBanner: View {
    let text: String
    var textSize: CGFloat = 14
    var radius: CGFloat = 14
    // Nil for a banner without "Retry now".
    let retry: (() -> Void)?

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "wifi.slash")
                .font(.system(size: textSize, weight: .medium))
                .foregroundStyle(Palette.warningText)
            Text(text)
                .font(.system(size: textSize, weight: .medium))
                .foregroundStyle(Palette.warningText)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            if let retry {
                Button("Retry now", action: retry)
                    .font(.system(size: textSize, weight: .semibold))
                    .foregroundStyle(Palette.accent)
                    .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 11)
        .padding(.horizontal, 14)
        .background(Palette.warningFill, in: RoundedRectangle(cornerRadius: radius))
    }
}

// Content in the center of the screen. It scrolls when it does not fit, for example in landscape.
struct CenteredScroll<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        GeometryReader { area in
            ScrollView {
                content
                    .frame(maxWidth: 520)
                    .frame(maxWidth: .infinity, minHeight: area.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }
}

// A row of a card with a label at the left and a value at the right.
struct ValueRow<Trailing: View>: View {
    let label: String
    var height: CGFloat = 46
    @ViewBuilder let trailing: Trailing

    var body: some View {
        HStack(spacing: 8) {
            Text(label)
                .font(.system(size: 16))
                .frame(maxWidth: .infinity, alignment: .leading)
            trailing
        }
        .padding(.horizontal, 16)
        .frame(minHeight: height)
    }
}

// The icon of Portal or of Haven with round corners, as on the home screen of the iPhone.
struct AppIconImage: View {
    let name: String
    let size: CGFloat

    var body: some View {
        Image(name)
            .resizable()
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: size * 0.225, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: size * 0.225, style: .continuous).strokeBorder(Palette.separator))
            .accessibilityHidden(true)
    }
}

// The texts for a Haven that has no connection now.
extension PortalModel {
    var isOffline: Bool {
        switch status {
        case .offline, .refused: true
        case .connecting, .connected: false
        }
    }

    // True while the first connection after the start of Portal is not there yet.
    var isConnecting: Bool {
        status == .connecting
    }

    // The reason of a Haven that answered and did not accept this iPhone.
    var refusal: String? {
        if case .refused(let reason) = status {
            return reason
        }
        return nil
    }

    // True when the Mac at the address of the Haven closed the connection without an answer.
    // Haven does this for an iPhone that the user removed at the Mac. A different Mac at the
    // same address does it too. So this is no proof that somebody removed the iPhone.
    var isNotAccepted: Bool {
        refusal == DeviceRouteError.notAccepted.description
    }

    // Why Portal has no connection, for a banner. A Haven that refuses this iPhone gives its
    // reason, for example after the user removed the iPhone at the Mac.
    func offlineText(for haven: String) -> String {
        refusal ?? "\(haven) is offline. Portal tries again every \(PhoneModel.retrySeconds) seconds."
    }

    // The action of "Retry now". Nil for a Haven that refuses this iPhone. A new try changes
    // nothing there. Haven also blocks an address after too many tries that it does not accept.
    var retry: (() -> Void)? {
        guard refusal == nil else {
            return nil
        }
        return { [connection] in connection.retryNow() }
    }
}
