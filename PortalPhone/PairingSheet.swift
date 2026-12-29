import HavenClient
import HavenLink
import HavenWire
import SwiftUI
import UIKit

struct PairingSheet: View {
    @Environment(PhoneModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    // After a pairing. The sheet closes itself.
    let showSessions: () -> Void
    @State private var camera = CameraAccess.current

    var body: some View {
        NavigationStack {
            content
                .background(Palette.listBackground)
                .navigationTitle(model.asksAboutTheDemo ? "Demo" : "Add a Haven")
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
        .designTextColors()
        .sheetSize(onTheIPad: CGSize(width: 540, height: 660))
    }

    private var isDone: Bool {
        if case .done = model.pairing {
            return true
        }
        return false
    }

    @ViewBuilder private var content: some View {
        if model.asksAboutTheDemo {
            demoQuestion
        } else {
            pairing
        }
    }

    private var demoQuestion: some View {
        Outcome(
            icon: .monitor,
            iconColor: Palette.accent,
            fill: Palette.selectedRow,
            title: "Open the Portal demo?",
            text: "Portal is a remote for the sessions on your own Mac. This demo has sample sessions, so you can look around without a Mac.",
            button: "Open demo"
        ) {
            model.openDemo()
            showSessions()
            dismiss()
        }
    }

    @ViewBuilder private var pairing: some View {
        switch model.pairing {
        case nil:
            scan
        case .asksTheUser(let invitation) where invitation.isForAPerson == true:
            Outcome(
                icon: .users,
                iconColor: Palette.accent,
                fill: Palette.selectedRow,
                title: "Look at a session from \(invitation.haven.name)?",
                text: "A link opened Portal to start this. Only continue if you scanned the QR code of the person who shares the session with you.",
                button: "Continue"
            ) {
                model.pair(with: invitation)
            }
        case .asksTheUser(let invitation):
            Outcome(
                icon: .monitor,
                iconColor: Palette.accent,
                fill: Palette.selectedRow,
                title: "Pair this \(ThisDevice.name) with \(invitation.haven.name)?",
                text: "A link opened Portal to start this pairing. Only continue if you scanned the QR code that Haven shows on your own Mac.",
                button: "Pair"
            ) {
                model.pair(with: invitation)
            }
        case .connects(let haven):
            Waiting(haven: haven)
        case .waitsForTheMac(_, let checkNumber, let isShared):
            Confirm(checkNumber: checkNumber, isShared: isShared)
        case .done(let haven):
            Outcome(
                icon: .check,
                iconColor: Palette.greenText,
                fill: Palette.greenFill,
                title: haven.isOfAnotherPerson ? SharingTexts.pairedTitle : "This \(ThisDevice.name) is paired with \(haven.name)",
                text: haven.isOfAnotherPerson
                    ? SharingTexts.paired(with: haven.name)
                    : "You can now open the sessions on \(haven.name) from this \(ThisDevice.name).",
                button: haven.isOfAnotherPerson ? "Show the session" : "Show my sessions"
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
                icon: .cameraOff,
                iconColor: Palette.secondaryLabel,
                fill: Palette.neutralFill,
                title: "Camera access is off for Portal",
                text: "Portal uses the camera to scan the QR code and to take photos for a session. To allow it, turn on Camera for Portal in Settings.",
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
        return Outcome(icon: texts.icon, iconColor: Palette.warningText, fill: Palette.warningFill, title: texts.title, text: texts.text, button: texts.button) {
            model.closePairing()
        }
    }

    private static func texts(for failure: PairingFailure) -> (icon: ImageResource, title: String, text: String, button: String) {
        switch failure {
        case .codeTooOld:
            (.qrCode, "This QR code no longer works", "Scan the new code that Haven shows.", "Scan the new code")
        case .notACodeOfHaven:
            (.qrCode, "This isn't a Haven QR code", "On your Mac, open Haven and choose Add a device. Scan the QR code that Haven shows.", "Scan again")
        case .notReachable(let haven):
            (.wifiOff, "Can't reach \(haven)", "Connect this \(ThisDevice.name) to the same network as \(haven), or turn on your VPN. If iOS asks whether Portal can find devices on your local network, choose Allow.", "Scan again")
        case .isTheHavenOfTheUser(let haven):
            (.users, "This \(ThisDevice.name) is already paired with \(haven)", SharingTexts.codeIsForSomebodyElse(haven: haven, device: ThisDevice.name), "Scan again")
        case .notConfirmed(let haven, let reason, isShared: true):
            (.x, "\(haven) didn't share the session", reason, "Scan again")
        case .notConfirmed(let haven, let reason, _):
            (.x, "\(haven) didn't add this \(ThisDevice.name)", reason, "Scan again")
        case .connectionClosed(let haven, isShared: true):
            (.wifiOff, "Lost the connection to \(haven)", SharingTexts.connectionClosed, "Scan again")
        case .connectionClosed(let haven, _):
            (.wifiOff, "Lost the connection to \(haven)", "The connection closed before your Mac answered. In Haven's settings on your Mac, check the Devices list. If this \(ThisDevice.name) is listed, remove it there, then scan the code again.", "Scan again")
        case .pairedWithADifferentMac(let haven):
            (.triangleAlert, "This \(ThisDevice.name) is already paired with \(haven)", "This QR code isn't from the Mac that this \(ThisDevice.name) knows as \(haven). If you set up Haven again on that Mac, first remove \(haven) in the Havens tab, then scan the code again.", "Scan again")
        case .other(let reason):
            (.triangleAlert, "Pairing didn't work", reason, "Scan again")
        }
    }
}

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
                        Text("This device doesn't have a camera.")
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
                    "Hold this \(ThisDevice.name) in front of the QR code.",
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

private struct Waiting: View {
    let haven: String

    var body: some View {
        CenteredScroll {
            VStack(spacing: 24) {
                Spinner(size: 40)
                VStack(spacing: 8) {
                    Text("Connecting to \(haven)…")
                        .font(.system(size: 22, weight: .bold))
                        .multilineTextAlignment(.center)
                    Text("If iOS asks whether Portal can find devices on your local network, choose Allow.")
                        .font(.system(size: 16))
                        .designLineHeight()
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
            }
            .padding(.horizontal, 28)
            .padding(.bottom, 50)
        }
    }
}

private struct Confirm: View {
    let checkNumber: CheckNumber?
    let isShared: Bool

    // Each Haven that shares a session shows the number.
    private var text: String {
        guard !isShared else {
            return SharingTexts.compareTheNumber
        }
        return checkNumber == nil
            ? "Haven on your Mac now shows this \(ThisDevice.name)'s name. To finish, click Confirm there."
            : "Haven on your Mac now shows this \(ThisDevice.name)'s name and this number. If the number is the same, click Confirm there."
    }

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
                    Text(isShared ? SharingTexts.compareTitle : "Confirm this \(ThisDevice.name) on your Mac")
                        .font(.system(size: 22, weight: .bold))
                        .multilineTextAlignment(.center)
                    Text(text)
                        .font(.system(size: 16))
                        .designLineHeight()
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                if let checkNumber {
                    CheckNumberBox(number: checkNumber)
                }
                HStack(spacing: 8) {
                    Spinner(size: 18)
                    Text(isShared ? SharingTexts.waitsForThem : "Waiting for you to confirm on your Mac…")
                        .font(.system(size: 15))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 28)
            .padding(.bottom, 50)
        }
    }
}

private struct Outcome: View {
    let icon: ImageResource
    let iconColor: Color
    let fill: Color
    let title: String
    let text: String
    let button: String
    let action: () -> Void

    var body: some View {
        CenteredScroll {
            VStack(spacing: 24) {
                Icon(icon, size: 40)
                    .foregroundStyle(iconColor)
                    .frame(width: 84, height: 84)
                    .background(fill, in: Circle())
                VStack(spacing: 8) {
                    Text(title)
                        .font(.system(size: 22, weight: .bold))
                        .multilineTextAlignment(.center)
                    Text(text)
                        .font(.system(size: 16))
                        .designLineHeight()
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                MainButton(title: button, action: action)
            }
            .padding(.horizontal, 28)
            .padding(.bottom, 50)
        }
    }
}
