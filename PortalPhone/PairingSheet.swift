import HavenLink
import HavenWire
import SwiftUI
import UIKit

// The sheet "Add a Haven": the scan of the QR code, the wait for the user at the Mac, and the
// result.
struct PairingSheet: View {
    @Environment(PhoneModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    // "Show my sessions" after a pairing. The sheet closes itself.
    let showSessions: () -> Void
    @State private var camera = CameraAccess.current

    var body: some View {
        NavigationStack {
            content
                .background(Palette.listBackground)
                .navigationTitle("Add a Haven")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    if isDone {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { dismiss() }
                        }
                    } else {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Cancel") { dismiss() }
                        }
                    }
                }
        }
        .tint(Palette.accent)
    }

    private var isDone: Bool {
        if case .done = model.pairing {
            return true
        }
        return false
    }

    @ViewBuilder private var content: some View {
        switch model.pairing {
        case nil:
            scan
        case .asksTheUser(let invitation):
            Outcome(
                symbol: "desktopcomputer",
                symbolColor: Palette.accent,
                fill: Palette.selectedRow,
                title: "Pair this iPhone with \(invitation.haven.name)?",
                text: "A link opened Portal for this pairing. Continue only if you scanned the QR code that Haven shows on your own Mac.",
                button: "Pair"
            ) {
                model.pair(with: invitation)
            }
        case .connects(let haven):
            Waiting(haven: haven)
        case .waitsForTheMac:
            Confirm()
        case .done(let haven):
            Outcome(
                symbol: "checkmark",
                symbolColor: Palette.greenText,
                fill: Palette.greenFill,
                title: "This iPhone is paired with \(haven.name)",
                text: "You can now open the sessions on \(haven.name) from this iPhone.",
                button: "Show my sessions"
            ) {
                showSessions()
                dismiss()
            }
        case .failed(let failure):
            problem(failure)
        }
    }

    @ViewBuilder private var scan: some View {
        switch camera {
        case .allowed:
            Scan { text in
                model.pair(withScanned: text)
            }
        case .notAsked:
            Scan(onCode: nil)
                .task {
                    camera = await CameraAccess.ask()
                }
        case .refused:
            Outcome(
                symbol: "video.slash",
                symbolColor: .secondary,
                fill: Palette.neutralFill,
                title: "Allow Portal to use the camera",
                text: "Portal uses the camera only to scan the QR code. Turn on Camera for Portal in Settings.",
                button: "Open Settings"
            ) {
                if let settings = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(settings)
                }
            }
        }
    }

    private func problem(_ failure: PairingFailure) -> some View {
        let texts = Self.texts(for: failure)
        return Outcome(symbol: texts.symbol, symbolColor: Palette.warningText, fill: Palette.warningFill, title: texts.title, text: texts.text, button: texts.button) {
            model.closePairing()
        }
    }

    private static func texts(for failure: PairingFailure) -> (symbol: String, title: String, text: String, button: String) {
        switch failure {
        case .codeTooOld:
            ("qrcode", "This QR code does not work anymore", "A QR code works for 5 minutes, for your safety. Scan the new code that Haven shows.", "Scan the new code")
        case .notACodeOfHaven:
            ("qrcode", "This is not a QR code of Haven", "On your Mac, open Haven and choose Add a device. Scan the QR code that Haven shows.", "Scan again")
        case .notReachable(let haven):
            ("wifi.slash", "Portal cannot reach \(haven)", "Connect this iPhone to the same Wi-Fi as \(haven), or turn on your VPN. If iOS asks if Portal can find devices on your local network, choose Allow.", "Scan again")
        case .notConfirmed(let haven, let reason):
            ("xmark", "\(haven) did not add this iPhone", reason, "Scan again")
        case .connectionClosed(let haven):
            ("wifi.slash", "Portal lost the connection to \(haven)", "The connection closed before the answer of the Mac. Look at the devices in the settings of Haven on your Mac. If this iPhone is in the list, remove it there. Then scan the code again.", "Scan again")
        case .pairedWithADifferentMac(let haven):
            ("exclamationmark.triangle", "This iPhone is already paired with \(haven)", "The QR code is not from the Mac that this iPhone knows as \(haven). If you set up Haven again on that Mac, remove \(haven) in the tab Havens first. Then scan the code again.", "Scan again")
        case .other(let reason):
            ("exclamationmark.triangle", "The pairing did not work", reason, "Scan again")
        }
    }
}

// The camera with the steps below it.
private struct Scan: View {
    // Nil while iOS asks the user about the camera.
    let onCode: ((String) -> Void)?

    var body: some View {
        ScrollView {
            VStack(spacing: 24) {
                ZStack {
                    LinearGradient(colors: [Color(red: 0.14, green: 0.13, blue: 0.17), Color(red: 0.05, green: 0.05, blue: 0.07)], startPoint: .top, endPoint: .bottom)
                    if let onCode, QRScanner.hasCamera {
                        QRScanner(onCode: onCode)
                    } else if onCode != nil {
                        Text("This device has no camera.")
                            .font(.system(size: 15))
                            .foregroundStyle(.white.opacity(0.7))
                    }
                    ScanFrame()
                        .stroke(Color(red: 0.71, green: 0.55, blue: 1), style: StrokeStyle(lineWidth: 5, lineCap: .round))
                        .frame(width: 248, height: 248)
                }
                .frame(height: 280)
                .clipShape(RoundedRectangle(cornerRadius: 22))

                Text("Scan the QR code on your Mac")
                    .font(.system(size: 22, weight: .bold))
                    .multilineTextAlignment(.center)

                NumberedSteps(steps: [
                    "On your Mac, click the Haven icon in the menu bar.",
                    "Choose Add a device. Haven shows a QR code.",
                    "Hold this iPhone in front of the QR code.",
                ])
            }
            .padding(.horizontal, 16)
            .padding(.top, 6)
            .padding(.bottom, 30)
        }
    }
}

// The four corners around the place of the QR code.
private nonisolated struct ScanFrame: Shape {
    private static let radius: CGFloat = 18
    private static let arm: CGFloat = 26

    func path(in rect: CGRect) -> Path {
        let radius = Self.radius
        let arm = Self.arm
        var path = Path()

        path.move(to: CGPoint(x: rect.minX, y: rect.minY + radius + arm))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + radius))
        path.addArc(center: CGPoint(x: rect.minX + radius, y: rect.minY + radius), radius: radius, startAngle: .degrees(180), endAngle: .degrees(270), clockwise: false)
        path.addLine(to: CGPoint(x: rect.minX + radius + arm, y: rect.minY))

        path.move(to: CGPoint(x: rect.maxX - radius - arm, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX - radius, y: rect.minY))
        path.addArc(center: CGPoint(x: rect.maxX - radius, y: rect.minY + radius), radius: radius, startAngle: .degrees(270), endAngle: .degrees(0), clockwise: false)
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + radius + arm))

        path.move(to: CGPoint(x: rect.maxX, y: rect.maxY - radius - arm))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - radius))
        path.addArc(center: CGPoint(x: rect.maxX - radius, y: rect.maxY - radius), radius: radius, startAngle: .degrees(0), endAngle: .degrees(90), clockwise: false)
        path.addLine(to: CGPoint(x: rect.maxX - radius - arm, y: rect.maxY))

        path.move(to: CGPoint(x: rect.minX + radius + arm, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX + radius, y: rect.maxY))
        path.addArc(center: CGPoint(x: rect.minX + radius, y: rect.maxY - radius), radius: radius, startAngle: .degrees(90), endAngle: .degrees(180), clockwise: false)
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY - radius - arm))
        return path
    }
}

// Portal looks for the Haven of the QR code.
private struct Waiting: View {
    let haven: String

    var body: some View {
        CenteredScroll {
            VStack(spacing: 24) {
                ProgressView()
                    .controlSize(.large)
                VStack(spacing: 8) {
                    Text("Portal connects to \(haven)")
                        .font(.system(size: 22, weight: .bold))
                        .multilineTextAlignment(.center)
                    Text("If iOS asks if Portal can find devices on your local network, choose Allow.")
                        .font(.system(size: 16))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .lineSpacing(3)
                }
            }
            .padding(.horizontal, 28)
            .padding(.bottom, 50)
        }
    }
}

// Haven took the code. The user must confirm this iPhone at the Mac.
private struct Confirm: View {
    var body: some View {
        CenteredScroll {
            VStack(spacing: 24) {
                HStack(spacing: 14) {
                    AppIconImage(name: "PortalIcon", size: 72)
                    HStack(spacing: 5) {
                        ForEach(0..<3, id: \.self) { _ in
                            Circle()
                                .fill(.tertiary)
                                .frame(width: 5, height: 5)
                        }
                    }
                    AppIconImage(name: "HavenIcon", size: 72)
                }
                VStack(spacing: 8) {
                    Text("Confirm this iPhone on your Mac")
                        .font(.system(size: 22, weight: .bold))
                        .multilineTextAlignment(.center)
                    Text("Haven now shows the name of this iPhone. Click Confirm on your Mac to finish.")
                        .font(.system(size: 16))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .lineSpacing(3)
                }
                HStack(spacing: 8) {
                    ProgressView()
                    Text("Portal continues after you confirm.")
                        .font(.system(size: 15))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 28)
            .padding(.bottom, 50)
        }
    }
}

// The end of a pairing, or a problem: a round icon, a title, a text and one button.
private struct Outcome: View {
    let symbol: String
    let symbolColor: Color
    let fill: Color
    let title: String
    let text: String
    let button: String
    let action: () -> Void

    var body: some View {
        CenteredScroll {
            VStack(spacing: 24) {
                Image(systemName: symbol)
                    .font(.system(size: 34, weight: .medium))
                    .foregroundStyle(symbolColor)
                    .frame(width: 84, height: 84)
                    .background(fill, in: Circle())
                VStack(spacing: 8) {
                    Text(title)
                        .font(.system(size: 22, weight: .bold))
                        .multilineTextAlignment(.center)
                    Text(text)
                        .font(.system(size: 16))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .lineSpacing(3)
                }
                MainButton(title: button, action: action)
            }
            .padding(.horizontal, 28)
            .padding(.bottom, 50)
        }
    }
}
