import AppKit
import HavenClient
import HavenCore
import HavenLink
import HavenWire
import SwiftUI

// The window "Add a device". It shows a QR code that an iPhone or an iPad scans, and a code of 6
// numbers that Portal on a different Mac takes. Then the user confirms the device here. A pairing
// is only possible at the Mac with Haven. The haven tool can start one too. This window then opens
// with the code of the tool, and it is the only place that confirms a device.
//
// "Share a session" is the same window with other words. Its code is for a different person, who can
// then only look at that session.
struct AddDeviceWindow: View {
    static let id = "add-device"

    @Environment(\.dismissWindow) private var dismissWindow
    @Environment(HavenModel.self) private var model
    @State private var window: NSWindow?

    var body: some View {
        VStack(spacing: 0) {
            WindowTitleBar(title: title)
            stage
        }
        .frame(width: 440)
        .navigationTitle(title)
        .startsAtTheTopOfTheWindow()
        .containerBackground(Palette.windowBackground, for: .window)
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
        .background(WindowReader(window: $window))
        .onChange(of: model.pairing?.waitsForTheUser == true) { _, waits in
            stayInFront(waits)
        }
        // The user can allow the local network in System Settings and come back.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.tryTheLocalNetworkAgain()
        }
        // The question of macOS can still be on the screen when macOS refuses the service. The
        // app gets no news when the user answers it.
        .task(id: model.localNetwork) {
            while model.localNetwork == .notAllowed || model.localNetwork == .failed {
                try? await Task.sleep(for: .seconds(5))
                guard !Task.isCancelled else {
                    return
                }
                model.tryTheLocalNetworkAgain()
            }
        }
    }

    private var share: NewShare? {
        model.shareOfThePairing
    }

    private var title: String {
        share == nil ? "Add a device" : "Share a session"
    }

    private var stage: some View {
        VStack(alignment: .leading, spacing: 14) {
            switch model.pairing {
            case nil where model.isOffline:
                failed("Haven isn't running right now. Try again once it's running.")
            case nil, .starting:
                CodeStage(code: nil)
            case .code(let code):
                CodeStage(code: code)
            case .confirm(let device, _):
                ConfirmStage(device: device, cancel: close)
            case .done(let name, _):
                done(name: name)
            case .stopped:
                stopped(
                    title: share == nil ? "No device used the code" : "Nobody used the code",
                    text: "Haven showed a code for 15 minutes and \(share == nil ? "no device" : "nobody") used it. For your safety, it stopped showing codes. To continue, click Show a new code."
                )
            case .tooManyWrongCodes:
                stopped(
                    title: "The code was stopped",
                    text: "A device tried a wrong code five times. For your safety, Haven stopped showing codes. To continue, click Show a new code."
                )
            case .failed(let reason):
                failed(reason)
            }
        }
        .padding(EdgeInsets(top: 4, leading: 24, bottom: 20, trailing: 24))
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

    // A device that waits needs a click here, and Portal on the same Mac can cover this window. So the
    // window stays above all windows until that click. It does not take the keyboard: a key that the
    // user types somewhere else must not confirm a device.
    private func stayInFront(_ waits: Bool) {
        guard let window else {
            return
        }
        window.level = waits ? .floating : .normal
        guard waits else {
            return
        }
        window.collectionBehavior.formUnion([.moveToActiveSpace, .fullScreenAuxiliary])
        window.deminiaturize(nil)
        window.orderFrontRegardless()
    }

    private func textOfDone(_ share: NewShare) -> String {
        let session = "\"\(model.sessionName(share.session))\" is shared \(share.time.afterIsShared)."
        let stop = share.time == .untilStopped ? "You can do that at any time" : "You can stop it at any time"
        return "\(session) \(stop) in Portal, or in Haven's menu bar panel."
    }

    private func done(name: String) -> some View {
        StageBody(
            title: share == nil ? "\(name) is paired with this Mac" : "\(name) can now look",
            text: share.map(textOfDone) ?? "\(name) can now open the sessions on this Mac."
        ) {
            StageIcon(icon: .check, color: Palette.greenText, fill: Palette.greenFill)
        } buttons: {
            Button("Done", action: close)
                .buttonStyle(.havenLargeMain)
                .keyboardShortcut(.defaultAction)
        }
    }

    private func stopped(title: String, text: String) -> some View {
        StageBody(title: title, text: text) {
            StageIcon(icon: .timerOff, color: Palette.secondaryLabel, fill: Palette.neutralFill)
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
        StageBody(title: share == nil ? "Can't add a device right now" : "Can't share this session right now", text: reason) {
            StageIcon(icon: .triangleAlert, color: Palette.warningText, fill: Palette.warningFill)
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

// The question if a device is the one that the user holds. The device shows the same number. A device
// with a Portal of before the number has nothing to compare, so the text then tells what is safe and
// "Confirm anyway" does not stand out.
private struct ConfirmStage: View {
    // A second device can take the place of the first one while the user moves to the button. So the
    // button waits for this time after each new device.
    private static let timeToLook = Duration.seconds(1)

    @Environment(HavenModel.self) private var model
    let device: WaitingDevice
    let cancel: () -> Void
    @State private var seen: WaitingDevice?
    // Portal on an iPhone only knows "iPhone" as its name. So the user can give the person a name.
    @State private var nameOfThePerson = ""

    private var sharesASession: Bool {
        model.shareOfThePairing != nil
    }

    private var title: String {
        sharesASession ? "\(device.name) wants to look" : "\(device.name) wants to pair with this Mac"
    }

    private var givenName: String? {
        let name = PlainText.name(nameOfThePerson, longest: Person.longestName)
        return sharesASession && !name.isEmpty ? name : nil
    }

    // Haven refuses a different person with a Portal of before the number. So a share always has one.
    private var text: String {
        if let share = model.shareOfThePairing {
            return "The other person should see the same number. If they don't, somebody else is trying to connect, so click Cancel. They can only look at \"\(model.sessionName(share.session))\"."
        }
        return device.checkNumber == nil
            ? "There's no number to compare, because this \(device.kind.title) has an older version of Portal. To be sure that it's yours, click Cancel, update Portal on it and pair again. A paired device can type in a terminal on this Mac."
            : "Your \(device.kind.title) should show the same number. If it doesn't, another device is trying to pair, so click Cancel. A paired device can type in a terminal on this Mac."
    }

    var body: some View {
        StageBody(title: title, checkNumber: device.checkNumber, text: text) {
            HStack(spacing: 14) {
                PortalIcon(kind: device.kind)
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
        } fields: {
            if sharesASession {
                HStack(spacing: 10) {
                    Text("Name")
                        .font(.system(size: 13))
                        .frame(maxWidth: .infinity, alignment: .leading)
                    HavenTextField(name: "Name", text: $nameOfThePerson, width: 220)
                }
                .padding(.top, 6)
            }
        } buttons: {
            Button("Cancel", action: cancel)
                .buttonStyle(.havenLarge)
                .keyboardShortcut(.cancelAction)
            confirmButton
                .disabled(model.isConfirmingPairing || seen != device)
        }
        .onChange(of: device, initial: true) {
            nameOfThePerson = device.name
        }
        .task(id: device.candidate) {
            try? await Task.sleep(for: Self.timeToLook)
            if !Task.isCancelled {
                seen = device
            }
        }
    }

    @ViewBuilder private var confirmButton: some View {
        if device.checkNumber != nil {
            Button("Confirm") {
                model.confirmPairing(name: givenName)
            }
            .buttonStyle(.havenLargeMain)
        } else if !sharesASession {
            Button("Confirm anyway") {
                model.confirmPairing()
            }
            .buttonStyle(.havenLarge)
        }
    }
}

// The steps for the user, the QR code and the code of 6 numbers for a Mac. Without a code yet, the
// place of the QR code is empty.
private struct CodeStage: View {
    @Environment(\.dismissWindow) private var dismissWindow
    @Environment(HavenModel.self) private var model
    let code: PairingCode?

    private static let stepsForAnyDevice = [
        "Open Portal on the device you want to add.",
        "In Portal, choose Add a Haven.",
    ]
    private static let stepsForAPerson = [
        "Ask the other person to open Portal on their Mac, iPhone or iPad. You both need to be on the same network or VPN.",
        "In Portal, they choose Add a Haven.",
    ]

    // A background program of before the code of 6 numbers gives none. Without the local
    // network, a Mac cannot find this Haven. In both cases the window shows only the QR code.
    private var macCanPair: Bool {
        guard model.localNetwork != .notAllowed else {
            return false
        }
        guard let code else {
            return true
        }
        return code.macCodeParts != nil
    }

    private var steps: [String] {
        guard model.shareOfThePairing == nil else {
            return Self.stepsForAPerson + [
                macCanPair
                    ? "They scan this QR code or type the 6-digit code."
                    : "They scan this QR code with their iPhone or iPad.",
            ]
        }
        return Self.stepsForAnyDevice + [
            macCanPair
                ? "Scan this QR code with your iPhone or iPad. On a Mac, type the 6-digit code."
                : "Scan this QR code with your iPhone or iPad.",
        ]
    }

    var body: some View {
        if let share = model.shareOfThePairing {
            HStack(spacing: 8) {
                Icon(.users, size: 14)
                    .foregroundStyle(Palette.accent)
                Text(model.sessionName(share.session))
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(share.time.line)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize()
            }
            .padding(.vertical, 7)
            .padding(.horizontal, 10)
            .background(Palette.accentFill, in: .rect(cornerRadius: 8))
        }

        VStack(alignment: .leading, spacing: 10) {
            ForEach(steps.indices, id: \.self) { index in
                HStack(spacing: 10) {
                    Text("\(index + 1)")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(Palette.accent)
                        .frame(width: 22, height: 22)
                        .background(Palette.selectedRow, in: .circle)
                    Text(steps[index])
                        .font(.system(size: 13))
                        .designLineHeight()
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }

        VStack(spacing: 14) {
            qrCode
            if macCanPair, let parts = code?.macCodeParts {
                SplitNumber(parts: parts, size: 26, height: 34)
            }
            if model.localNetwork == .notAllowed, code != nil {
                VStack(spacing: 12) {
                    timerLine
                    localNetworkWarning
                }
                .padding(.horizontal, 20)
            } else {
                timerLine
            }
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
                Spinner(size: 16)
            }
        }
        .frame(width: 168, height: 168)
        .padding(16)
        .background(.white, in: .rect(cornerRadius: 14))
        .overlay {
            RoundedRectangle(cornerRadius: 14).strokeBorder(Palette.boxBorder)
        }
    }

    private var localNetworkWarning: some View {
        VStack(spacing: 12) {
            HStack(alignment: .top, spacing: 6) {
                Icon(.triangleAlert, size: 13)
                Text("A Mac can't find this Haven, because Local Network access is off for Haven. To pair a Mac, turn on Haven in System Settings > Privacy & Security > Local Network.")
                    .font(.system(size: 12))
                    .designLineHeight()
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .foregroundStyle(Palette.warningText)
            Button("Open Local Network Settings") {
                model.openLocalNetworkSettings()
            }
            .buttonStyle(.havenSmall)
        }
    }

    @ViewBuilder
    private var timerLine: some View {
        if let code {
            TimelineView(.periodic(from: .now, by: 1)) { moment in
                HStack(spacing: 6) {
                    Icon(.timer, size: 13)
                    Text("This code changes in \(Self.time(until: code.expiresAt, from: moment.date)).")
                        .font(.system(size: 12))
                        .monospacedDigit()
                }
                .foregroundStyle(.secondary)
            }
        } else {
            Text("Generating a code…")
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
private struct StageBody<Icon: View, Fields: View, Buttons: View>: View {
    let title: String
    let checkNumber: CheckNumber?
    let text: String
    let icon: Icon
    let fields: Fields
    let buttons: Buttons

    init(
        title: String,
        checkNumber: CheckNumber? = nil,
        text: String,
        @ViewBuilder icon: () -> Icon,
        @ViewBuilder fields: () -> Fields = { EmptyView() },
        @ViewBuilder buttons: () -> Buttons
    ) {
        self.title = title
        self.checkNumber = checkNumber
        self.text = text
        self.icon = icon()
        self.fields = fields()
        self.buttons = buttons()
    }

    var body: some View {
        VStack(spacing: 10) {
            icon
            Text(title)
                .font(.system(size: 15, weight: .semibold))
                .multilineTextAlignment(.center)
            if let checkNumber {
                CheckNumberBox(number: checkNumber)
            }
            Text(text)
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .designLineHeight()
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity)
            fields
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
    let icon: ImageResource
    let color: Color
    let fill: Color

    var body: some View {
        Icon(icon, size: 25)
            .foregroundStyle(color)
            .frame(width: 52, height: 52)
            .background(fill, in: .circle)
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

    private static var portal: URL? {
        #if DEBUG
        if DebugLaunch.hidesPortal {
            return nil
        }
        #endif
        return NSWorkspace.shared.urlForApplication(toOpen: PortalLink.probe())
    }

    var body: some View {
        if let portal = Self.portal {
            Image(nsImage: Self.shape(ofTheIconAt: portal.path(percentEncoded: false)))
                .resizable()
                .interpolation(.high)
                .frame(width: 48, height: 48)
        } else {
            Icon(kind.icon, size: 24)
                .foregroundStyle(Palette.accent)
                .frame(width: 48, height: 48)
                .background(Palette.selectedRow, in: .rect(cornerRadius: 11))
        }
    }
}
