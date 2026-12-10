import AppKit
import HavenCore
import HavenLink
import SwiftUI

// How the devices of the user reach the Mac away from home. The answer sets the networks on which
// Haven listens.
enum ConnectionChoice: String, CaseIterable {
    case routerVPN = "router_vpn"
    case vpnApp = "vpn_app"
    case homeOnly = "home_only"

    var title: String {
        switch self {
        case .routerVPN: "Through my router's VPN"
        case .vpnApp: "Through a VPN app on this Mac"
        case .homeOnly: "I only use Portal at home"
        }
    }

    var detail: String {
        switch self {
        case .routerVPN: "Your devices connect to your home network first. This Mac doesn't need a VPN app."
        case .vpnApp: "For example Tailscale or WireGuard. Your devices need the same VPN."
        case .homeOnly: "Your devices can only reach this Mac on your home network."
        }
    }
}

// The first run shows at each start until the user clicks "Done". It has the steps Permissions,
// Connection, Devices and Ready.
struct FirstRunWindow: View {
    static let id = "first-run"
    static let connectionChoiceKey = "connectionChoice"
    private static let titleBarHeight = NSWindow.frameRect(forContentRect: .zero, styleMask: [.titled]).height

    enum Step: Int, CaseIterable {
        case permissions = 1
        case connection
        case devices
        case ready

        var title: String {
            switch self {
            case .permissions: "Permissions"
            case .connection: "Connection"
            case .devices: "Devices"
            case .ready: "Ready"
            }
        }
    }

    @Environment(\.dismissWindow) private var dismissWindow
    @Environment(HavenModel.self) private var model
    @AppStorage(FirstRunWindow.connectionChoiceKey) private var connectionChoice = ConnectionChoice.routerVPN
    @State private var step = Step.permissions
    @State private var startAtLogin = true
    @State private var keepsMacAwake = true

    private var permissionsReady: Bool {
        model.daemon.isEnabled && model.canOpenAllFiles
    }

    // Haven can listen for the choice of the user. The Mac has a home network. It also has a VPN
    // when the user chose a VPN app.
    private var connectionReady: Bool {
        model.knowsTheNetworks
            && !model.networks(of: .homeNetwork).isEmpty
            && (connectionChoice != .vpnApp || !model.networks(of: .vpn).isEmpty)
    }

    private var canContinue: Bool {
        switch step {
        case .permissions: permissionsReady
        case .connection: connectionReady
        case .devices, .ready: true
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            StepList(step: step)
                .frame(width: 200)
                .padding(8)

            VStack(alignment: .leading, spacing: 14) {
                switch step {
                case .permissions:
                    PermissionsStep()
                case .connection:
                    ConnectionStep(choice: $connectionChoice)
                case .devices:
                    DevicesStep()
                case .ready:
                    ReadyStep(startAtLogin: $startAtLogin, keepsMacAwake: $keepsMacAwake)
                }

                Spacer(minLength: 0)

                footer
            }
            .padding(EdgeInsets(top: 36, leading: 24, bottom: 28, trailing: 40))
        }
        .frame(width: 940, height: 640)
        // macOS keeps room for a title bar, also when the window shows none. The content starts
        // at the top edge of the window, as in the design. So the window is 640 points high.
        .padding(.top, -Self.titleBarHeight)
        .background(Palette.windowBackground)
        .background(WindowButtonPlacer(center: CGPoint(x: 28, y: 28)))
        .designTextColors()
        .tint(Palette.primaryButton)
        .onAppear {
            NSApplication.shared.activate()

            if HavenModel.firstRunIsDone {
                startAtLogin = model.login.isOn
            }

            #if DEBUG
            if let start = Step.allCases.first(where: { $0.title.lowercased() == DebugLaunch.firstRunStep }) {
                step = start
            }
            #endif
        }
        .onChange(of: model.settings?.keepsMacAwake, initial: true) {
            if let settings = model.settings {
                keepsMacAwake = settings.keepsMacAwake
            }
        }
        // The user can turn a VPN on or off in the settings after an earlier first run. So the
        // choice starts from what Haven does now. "Continue" must not change that without a
        // choice of the user.
        .onChange(of: model.settings?.listensOnVPN, initial: true) {
            #if DEBUG
            if DebugLaunch.sampleListensOnVPN {
                connectionChoice = .vpnApp
                return
            }
            #endif
            guard let listensOnVPN = model.settings?.listensOnVPN else {
                return
            }
            if listensOnVPN {
                connectionChoice = .vpnApp
            } else if connectionChoice == .vpnApp {
                connectionChoice = .routerVPN
            }
        }
        .onDisappear {
            // A user who closes the window early still gets a Haven that works.
            if !HavenModel.firstRunIsDone {
                model.daemon.registerIfNeeded()
            }
        }
        .alert("That didn't work", isPresented: hasProblem) {
            Button("OK") {}
        } message: {
            Text(model.problem ?? "")
        }
    }

    private var hasProblem: Binding<Bool> {
        Binding(get: { model.problem != nil }, set: { if !$0 { model.problem = nil } })
    }

    private var footer: some View {
        HStack(spacing: 8) {
            if let earlier = Step(rawValue: step.rawValue - 1) {
                Button("Back") {
                    step = earlier
                }
                .buttonStyle(.havenSmall)
            }

            Spacer()

            if step == .permissions, !permissionsReady {
                Spinner(size: 14)
                Text("To continue, allow both.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }

            Button(step == .ready ? "Done" : "Continue") {
                next()
            }
            .buttonStyle(.havenSmallMain)
            .keyboardShortcut(.defaultAction)
            .disabled(!canContinue)
        }
    }

    private func next() {
        // Haven starts to listen when the user leaves the step Connection with "Continue".
        if step == .connection {
            model.setListens(onHomeNetwork: true, onVPN: connectionChoice == .vpnApp)
        }
        if let later = Step(rawValue: step.rawValue + 1) {
            step = later
            return
        }

        if startAtLogin != model.login.isOn {
            model.login.setOn(startAtLogin)
        }
        if keepsMacAwake != model.settings?.keepsMacAwake {
            model.setKeepsMacAwake(keepsMacAwake)
        }
        model.finishFirstRun()
        dismissWindow(id: Self.id)
    }
}

private struct StepList: View {
    let step: FirstRunWindow.Step

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                AppIconImage(size: 32)
                Text(verbatim: HavenVariant.current.havenName)
                    .font(.system(size: 17, weight: .bold))
            }
            .padding(.horizontal, 6)
            .padding(.bottom, 18)

            ForEach(FirstRunWindow.Step.allCases, id: \.self) { item in
                HStack(spacing: 8) {
                    marker(for: item)
                    Text(item.title)
                        .font(.system(size: 13, weight: item == step ? .semibold : .regular))
                        .foregroundStyle(item == step ? .primary : .secondary)
                    Spacer()
                }
                .padding(.horizontal, 8)
                .frame(height: 30)
                .background(item == step ? Palette.selectedRow : .clear, in: .rect(cornerRadius: 8))
            }

            Spacer()
        }
        .padding(.horizontal, 10)
        .padding(.top, 50)
        .padding(.bottom, 14)
        .frame(maxHeight: .infinity)
        .background(Palette.sidebarBackground, in: .rect(cornerRadius: 14))
        .overlay {
            RoundedRectangle(cornerRadius: 14).strokeBorder(Palette.boxBorder)
        }
    }

    @ViewBuilder
    private func marker(for item: FirstRunWindow.Step) -> some View {
        if item.rawValue < step.rawValue {
            Icon(.check, size: 11, label: "Done")
                .foregroundStyle(.white)
                .frame(width: 18, height: 18)
                .background(Palette.green, in: .circle)
        } else {
            Text("\(item.rawValue)")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(item == step ? Color.white : Palette.secondaryLabel)
                .frame(width: 18, height: 18)
                .background(item == step ? Palette.primaryButton : Palette.neutralFill, in: .circle)
        }
    }
}

private struct StepHeader: View {
    let title: String
    let subtitle: String

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(.system(size: 22, weight: .bold))
            Text(subtitle)
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .designLineHeight()
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// The row checks its state each second, because the user gives each permission in System Settings.
private struct PermissionsStep: View {
    @Environment(HavenModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            StepHeader(title: "Allow Haven", subtitle: "macOS will ask you to approve these. Haven needs both to work.")

            RowGroup(rowHeight: 44) {
                HStack(spacing: 12) {
                    StepIcon(icon: .network)
                    Text("Run in the background")
                    Spacer()
                    backgroundState
                }

                HStack(spacing: 12) {
                    StepIcon(icon: .folderOpen)
                    Text("Open all files on this Mac")
                    Spacer()
                    filesState
                }
            }
            .font(.system(size: 13))

            VStack(alignment: .leading, spacing: 6) {
                Text("Background: your sessions keep running when you close Haven's windows. macOS lists this under Login Items.")
                Text("Files: lets a session work in any folder on this Mac. macOS calls this Full Disk Access.")

                if !model.canOpenAllFiles {
                    Text("macOS will then ask you to quit Haven. Choose Quit & Reopen, and setup continues from this step.")
                }

                if let error = model.daemon.lastError, !model.daemon.isOn {
                    Text(error)
                        .foregroundStyle(Palette.warningText)
                }

                // Without an answer of the background program, the step cannot check the files.
                if model.daemon.isEnabled, model.isOffline {
                    Text("The background program isn't responding. Trying again every 2 seconds.")
                        .foregroundStyle(Palette.warningText)
                }
            }
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .designLineHeight()
            .fixedSize(horizontal: false, vertical: true)
        }
        .task {
            while !Task.isCancelled {
                model.daemon.refresh()
                await model.checkFileAccess()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    @ViewBuilder
    private var backgroundState: some View {
        if model.daemon.isEnabled {
            AllowedLabel()
        } else if model.daemon.needsApproval {
            Button("Open Login Items") {
                model.daemon.openLoginItemsSettings()
            }
            .buttonStyle(.havenSmall)
        } else {
            Button("Allow…") {
                model.daemon.registerIfNeeded()
            }
            .buttonStyle(.havenSmall)
        }
    }

    @ViewBuilder
    private var filesState: some View {
        if model.canOpenAllFiles {
            AllowedLabel()
        } else {
            Button("Allow…") {
                model.openFileAccessSettings()
            }
            .buttonStyle(.havenSmall)
            .disabled(!model.daemon.isEnabled)
        }
    }
}

private struct AllowedLabel: View {
    var body: some View {
        HStack(spacing: 6) {
            Icon(.circleCheck, size: 15)
                .foregroundStyle(Palette.green)
            Text("Allowed")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
    }
}

private struct StepIcon: View {
    let icon: ImageResource

    var body: some View {
        Icon(icon, size: 15)
            .foregroundStyle(Palette.accent)
            .frame(width: 26, height: 26)
            .background(Palette.selectedRow, in: .rect(cornerRadius: 7))
    }
}

// The step asks one question. The line below the choices says what Haven does with the answer,
// with the addresses that the Mac has now.
private struct ConnectionStep: View {
    @Environment(HavenModel.self) private var model
    @Binding var choice: ConnectionChoice

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            StepHeader(
                title: "Reach this Mac from your devices",
                subtitle: "Haven never accepts connections from the internet. Your devices reach this Mac over your home network or through a VPN."
            )

            Text("How do your devices reach this Mac when you're away from home?")
                .font(.system(size: 13, weight: .semibold))

            RowGroup(rowHeight: 53) {
                ForEach(ConnectionChoice.allCases, id: \.self) { item in
                    Button {
                        choice = item
                    } label: {
                        HStack(spacing: 10) {
                            RadioMark(isOn: item == choice)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.title)
                                    .font(.system(size: 13, weight: .medium))
                                Text(item.detail)
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                                    .designLineHeight()
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 0)
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(item == choice ? .isSelected : [])
                }
            }

            notice

            VStack(alignment: .leading, spacing: 6) {
                Text("You can change this later in Haven's settings.")
                // The firewall of macOS holds each connection of a device until the user answers.
                Text("macOS may ask whether \"havend\" can accept incoming network connections. That's Haven's background program. To let your devices connect, choose Allow.")
            }
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .designLineHeight()
            .fixedSize(horizontal: false, vertical: true)
        }
        .onAppear {
            model.checkNetworksAtTheStartOfAStep()
        }
    }

    @ViewBuilder
    private var notice: some View {
        let home = model.networks(of: .homeNetwork)
        let vpn = model.networks(of: .vpn)

        if model.isOffline {
            NoticeBox(kind: .warning, text: "The background program isn't responding. Trying again every 2 seconds.")
        } else if !model.knowsTheNetworks {
            EmptyView()
        } else if home.isEmpty {
            NoticeBox(kind: .warning, text: "No home network found on this Mac. Connect to Wi-Fi or plug in a network cable, then click Check again.") {
                checkAgain
            }
        } else if choice != .vpnApp {
            NoticeBox(kind: .good, text: "Haven will use your home network: \(NetworkNames.list(home)).")
        } else if vpn.isEmpty {
            NoticeBox(kind: .warning, text: "No VPN found on this Mac. Turn on your VPN app, then click Check again.") {
                checkAgain
            }
        } else {
            let count = home.count + vpn.count
            NoticeBox(kind: .good, text: "Haven will use \(count == 2 ? "two" : "these") addresses: \(NetworkNames.list(home + vpn)).")
        }
    }

    private var checkAgain: some View {
        Button("Check again") {
            model.checkNetworks()
        }
        .buttonStyle(.havenSmall)
    }
}

private struct RadioMark: View {
    let isOn: Bool

    var body: some View {
        Circle()
            .fill(isOn ? Palette.primaryButton : Palette.controlBackground)
            .frame(width: 16, height: 16)
            .overlay {
                if isOn {
                    Circle()
                        .fill(.white)
                        .frame(width: 6, height: 6)
                } else {
                    Circle().strokeBorder(Palette.controlBorder, lineWidth: 1.5)
                }
            }
            .accessibilityHidden(true)
    }
}

// The step pairs the first device. With a paired device, it shows that device.
private struct DevicesStep: View {
    @Environment(HavenModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if model.devices.isEmpty {
                StepHeader(
                    title: "Add your first device",
                    subtitle: "Portal is the app that opens your sessions. You can also add a device later from the menu bar."
                )
                tasks
                hints
            } else {
                StepHeader(title: "Add your first device", subtitle: "Portal is the app that opens your sessions.")
                pairedDevices
                Text("You can add more devices later: click the Haven icon in the menu bar, then choose Add a device.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .designLineHeight()
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .task {
            while !Task.isCancelled {
                model.refreshPortal()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private var tasks: some View {
        RowGroup(rowHeight: 44) {
            HStack(spacing: 12) {
                StepIcon(icon: .smartphone)
                Text("An iPhone or an iPad")
                Spacer()
                AddDeviceButton(title: "Add a device…", showsPlus: false, size: .small)
            }

            HStack(spacing: 12) {
                StepIcon(icon: .laptop)
                Text("Portal on this Mac")
                Spacer()
                Button(model.portalIsInstalled ? "Open Portal" : "Get Portal") {
                    model.portalIsInstalled ? model.openPortal() : model.openPortalPage()
                }
                .buttonStyle(.havenSmall)
            }
        }
        .font(.system(size: 13))
    }

    private var hints: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Another device: click Add a device, then follow the steps in the window.")
            Text(
                model.portalIsInstalled
                    ? "This Mac: open Portal. It finds Haven on this Mac automatically."
                    : "This Mac: download Portal from the Portal and Haven page on GitHub, then open it."
            )
        }
        .font(.system(size: 11))
        .foregroundStyle(.secondary)
        .designLineHeight()
        .fixedSize(horizontal: false, vertical: true)
    }

    private var pairedDevices: some View {
        RowGroup(rowHeight: 44) {
            ForEach(model.devices) { device in
                HStack(spacing: 12) {
                    StepIcon(icon: device.kind.icon)
                    Text(device.name)
                        .lineLimit(1)
                    Spacer()
                    HStack(spacing: 6) {
                        Icon(.circleCheck, size: 15)
                            .foregroundStyle(Palette.green)
                        Text("Paired")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .font(.system(size: 13))
    }
}

private struct ReadyStep: View {
    @Binding var startAtLogin: Bool
    @Binding var keepsMacAwake: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            StepHeader(
                title: "Haven is ready",
                subtitle: "Haven runs in the menu bar. Click the lighthouse icon to see your sessions and your devices."
            )

            RowGroup {
                HStack {
                    Text("Start Haven at login")
                    Spacer()
                    SmallSwitch(label: "Start Haven at login", isOn: $startAtLogin)
                }

                HStack {
                    Text("Keep this Mac awake while a session is busy")
                    Spacer()
                    SmallSwitch(label: "Keep this Mac awake while a session is busy", isOn: $keepsMacAwake)
                }
            }
            .font(.system(size: 13))

            Text("You can change these later in Haven's settings.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .designLineHeight()

            HStack(spacing: 10) {
                Icon(.circleCheck, size: 16)
                    .foregroundStyle(Palette.greenText)
                Text("Haven created a project called \"Home folder\", so you can start a session right away. You can add more projects in Portal.")
                    .font(.system(size: 12))
                    .designLineHeight()
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(Palette.greenFill, in: .rect(cornerRadius: 10))
        }
    }
}
