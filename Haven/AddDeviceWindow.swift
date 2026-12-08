import AppKit
import HavenCore
import HavenLink
import SwiftUI

// The window "Add a device". It shows a QR code that a new device scans. Then the user confirms
// the device here. A pairing is only possible at the Mac with Haven. So this window is the only
// place that starts one.
//
// The approved design also has a code of 6 numbers for Portal on a different Mac. That part comes
// with the phase that builds Portal for a different Mac.
struct AddDeviceWindow: View {
    static let id = "add-device"

    @Environment(\.dismissWindow) private var dismissWindow
    @Environment(HavenModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            switch model.pairing {
            case nil where model.isOffline:
                failed("Haven does not run at the moment. Try again when it runs.")
            case nil, .starting:
                CodeStage(code: nil)
            case .code(let code):
                CodeStage(code: code)
            case .confirm(let name, let kind, _):
                confirm(name: name, kind: kind)
            case .done(let name, _):
                done(name: name)
            case .stopped:
                stopped(
                    title: "No device used the code",
                    text: "Haven showed a code for 15 minutes. For your safety, it shows no more codes now. Click Show a new code to continue."
                )
            case .tooManyWrongCodes:
                stopped(
                    title: "Haven stopped the code",
                    text: "A device tried a wrong code five times. For your safety, Haven shows no more codes now. Click Show a new code to continue."
                )
            case .failed(let reason):
                failed(reason)
            }
        }
        // The title bar of the design is 44 points high. The compact toolbar of macOS is 40. So
        // the content starts 8 points below it and not 4 as in the design.
        .padding(EdgeInsets(top: 8, leading: 24, bottom: 20, trailing: 24))
        .frame(width: 440)
        .containerBackground(Palette.windowBackground, for: .window)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Text("Add a device")
                    .font(.system(size: 13, weight: .semibold))
            }
            .sharedBackgroundVisibility(.hidden)
        }
        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        .designTextColors()
        .tint(Palette.primaryButton)
        .onAppear {
            NSApplication.shared.activate()
            #if DEBUG
            guard !DebugLaunch.showsAPairingStage(in: model) else {
                return
            }
            #endif
            startWhenConnected()
        }
        .onChange(of: model.isConnected) {
            startWhenConnected()
        }
        .onDisappear {
            model.cancelPairing()
        }
    }

    // The window can open before the app has its connection to the daemon, for example directly
    // after the start of the app.
    private func startWhenConnected() {
        if model.isConnected, model.pairing == nil {
            model.startPairing()
        }
    }

    private func close() {
        dismissWindow(id: Self.id)
    }

    private func confirm(name: String, kind: DeviceKind) -> some View {
        StageBody(
            title: "\(name) wants to pair with this Mac",
            text: "Click Confirm only if this \(kind.title) is yours. A paired device can type in a terminal on this Mac."
        ) {
            HStack(spacing: 14) {
                PortalIcon(kind: kind)
                HStack(spacing: 5) {
                    ForEach(0..<3, id: \.self) { _ in
                        Circle()
                            .fill(.tertiary)
                            .frame(width: 5, height: 5)
                    }
                }
                AppIconImage(size: 48)
            }
            .accessibilityHidden(true)
        } buttons: {
            Button("Cancel", action: close)
                .buttonStyle(.havenLarge)
                .keyboardShortcut(.cancelAction)
            Button("Confirm") {
                model.confirmPairing()
            }
            .buttonStyle(.havenLargeMain)
            .disabled(model.isConfirmingPairing)
        }
    }

    private func done(name: String) -> some View {
        StageBody(
            title: "\(name) is paired with this Mac",
            text: "\(name) can now open the sessions on this Mac."
        ) {
            StageIcon(systemImage: "checkmark", color: Palette.greenText, fill: Palette.greenFill)
        } buttons: {
            Button("Done", action: close)
                .buttonStyle(.havenLargeMain)
                .keyboardShortcut(.defaultAction)
        }
    }

    private func stopped(title: String, text: String) -> some View {
        StageBody(title: title, text: text) {
            StageIcon(systemImage: "timer", color: Palette.secondaryLabel, fill: Palette.neutralFill)
        } buttons: {
            Button("Cancel", action: close)
                .buttonStyle(.havenLarge)
                .keyboardShortcut(.cancelAction)
            Button("Show a new code") {
                model.startPairing()
            }
            .buttonStyle(.havenLargeMain)
            .keyboardShortcut(.defaultAction)
        }
    }

    private func failed(_ reason: String) -> some View {
        StageBody(title: "Haven cannot add a device now", text: reason) {
            StageIcon(systemImage: "exclamationmark.triangle", color: Palette.warningText, fill: Palette.warningFill)
        } buttons: {
            Button("Cancel", action: close)
                .buttonStyle(.havenLarge)
                .keyboardShortcut(.cancelAction)
            Button("Try again") {
                model.startPairing()
            }
            .buttonStyle(.havenLargeMain)
            .keyboardShortcut(.defaultAction)
        }
    }
}

// The steps for the user and the QR code. Without a code yet, the place of the QR code is empty.
private struct CodeStage: View {
    @Environment(\.dismissWindow) private var dismissWindow
    @Environment(HavenModel.self) private var model
    let code: PairingCode?

    private static let steps = [
        "Open Portal on the device that you want to add.",
        "In Portal, choose Add a Haven.",
        "Scan this QR code with your iPhone or iPad.",
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Self.steps.indices, id: \.self) { index in
                HStack(spacing: 10) {
                    Text("\(index + 1)")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(Palette.accent)
                        .frame(width: 22, height: 22)
                        .background(Palette.selectedRow, in: .circle)
                    Text(Self.steps[index])
                        .font(.system(size: 13))
                        .designLineHeight()
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }

        VStack(spacing: 14) {
            qrCode
            timerLine
        }
        .padding(.top, 20)
        .padding(.bottom, 16)
        .frame(maxWidth: .infinity)
        .background(Palette.groupBackground, in: .rect(cornerRadius: 12))
        .task(id: code) {
            guard let code else {
                return
            }
            try? await Task.sleep(for: .seconds(max(0, code.expiresAt.timeIntervalSinceNow)))
            if !Task.isCancelled {
                model.timeIsOver(for: code)
            }
        }

        HStack {
            Spacer()
            Button("Cancel") {
                dismissWindow(id: AddDeviceWindow.id)
            }
            .buttonStyle(.havenLarge)
            .keyboardShortcut(.cancelAction)
        }
        .padding(.top, 6)
    }

    // A QR code is always dark on white, also in the dark appearance. A camera reads it best then.
    private var qrCode: some View {
        Group {
            if let code, let image = QRCode.image(of: code.link.absoluteString) {
                Image(nsImage: image)
                    .interpolation(.none)
                    .resizable()
                    .accessibilityLabel("QR code for Portal")
            } else {
                ProgressView()
                    .controlSize(.small)
            }
        }
        .frame(width: 168, height: 168)
        .padding(16)
        .background(.white, in: .rect(cornerRadius: 14))
        .overlay {
            RoundedRectangle(cornerRadius: 14).strokeBorder(Palette.boxBorder)
        }
    }

    @ViewBuilder
    private var timerLine: some View {
        if let code {
            TimelineView(.periodic(from: .now, by: 1)) { moment in
                HStack(spacing: 6) {
                    Image(systemName: "timer")
                        .font(.system(size: 12))
                    Text("This code changes in \(Self.time(until: code.expiresAt, from: moment.date)).")
                        .font(.system(size: 12))
                        .monospacedDigit()
                }
                .foregroundStyle(.secondary)
            }
        } else {
            Text("Haven makes a code.")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
    }

    // For example "4:38".
    static func time(until end: Date, from now: Date) -> String {
        let seconds = max(0, Int(end.timeIntervalSince(now).rounded(.up)))
        return "\(seconds / 60):\(seconds % 60 < 10 ? "0" : "")\(seconds % 60)"
    }
}

// The layout of each state after the code: an icon, a title and a text in the middle. The
// buttons are at the right below them.
private struct StageBody<Icon: View, Buttons: View>: View {
    let title: String
    let text: String
    @ViewBuilder let icon: Icon
    @ViewBuilder let buttons: Buttons

    var body: some View {
        VStack(spacing: 10) {
            icon
            Text(title)
                .font(.system(size: 15, weight: .semibold))
                .multilineTextAlignment(.center)
            Text(text)
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .designLineHeight()
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity)
        }
        .padding(.top, 10)
        .padding(.bottom, 4)

        HStack(spacing: 8) {
            Spacer()
            buttons
        }
        .padding(.top, 6)
    }
}

private struct StageIcon: View {
    let systemImage: String
    let color: Color
    let fill: Color

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: 22, weight: .medium))
            .foregroundStyle(color)
            .frame(width: 52, height: 52)
            .background(fill, in: .circle)
            .accessibilityHidden(true)
    }
}

// The icon of Portal at the left of the two icons of "Confirm". Without Portal on this Mac, it is
// the icon of the kind of device.
private struct PortalIcon: View {
    let kind: DeviceKind

    private static var shapes: [String: NSImage] = [:]

    // The view draws itself more than one time. The shape of an icon is found one time.
    private static func shape(ofTheIconAt path: String) -> NSImage {
        if let known = shapes[path] {
            return known
        }
        let shape = NSWorkspace.shared.icon(forFile: path).croppedToItsShape()
        shapes[path] = shape
        return shape
    }

    var body: some View {
        if let portal = NSWorkspace.shared.urlForApplication(toOpen: PortalLink.probe()) {
            Image(nsImage: Self.shape(ofTheIconAt: portal.path(percentEncoded: false)))
                .resizable()
                .interpolation(.high)
                .frame(width: 48, height: 48)
        } else {
            Image(systemName: kind.systemImage)
                .font(.system(size: 22))
                .foregroundStyle(Palette.accent)
                .frame(width: 48, height: 48)
                .background(Palette.selectedRow, in: .rect(cornerRadius: 11))
        }
    }
}
