import AppKit
import HavenClient
import HavenCore
import HavenLink
import SwiftUI

// The panel of the menu bar icon. It shows the state of Haven and each session with its memory.
// A click on a session opens it in Portal.
struct MenuBarPanel: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openWindow) private var openWindow
    @Environment(HavenModel.self) private var model
    @State private var listHeight: CGFloat = 0
    @State private var window: NSWindow?

    private static let memoryTime = Duration.seconds(3)
    // Above this height the list scrolls, as in the design "Menu bar panel · Many sessions".
    private static let tallestList: CGFloat = 380

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header

            if model.isOffline {
                problem
            } else if showsTheStateOfHaven {
                if model.vpnIsOff {
                    vpnProblem
                }
                if model.lidProblem == .needsApproval {
                    lidApproval
                } else if let limit = model.awake?.limit {
                    awakeProblem(limit)
                }
            }

            // An update that waits has its box in each state of the panel, below a problem.
            if let update = WaitingUpdateNotice.shared.update {
                WaitingUpdateBox(update: update) {
                    AppUpdater.shared.check()
                    close()
                }
            } else if let app = AppPairOnThisMac.shared.appThatNeedsAnUpdate {
                WaitingUpdateBox(update: AppPair.boxInHaven(for: app)) {
                    switch app {
                    case .haven: AppUpdater.shared.check()
                    case .portal: model.updatePortal()
                    }
                    close()
                }
            }

            if showsTheStateOfHaven {
                if !model.sharing.shares.isEmpty {
                    shares
                }
                sessions
                devices
            }

            footer
        }
        .padding(12)
        .frame(width: 340)
        .background(Palette.windowBackground)
        .background(WindowReader(window: $window))
        .designTextColors()
        .tint(Palette.primaryButton)
        .task {
            while !Task.isCancelled {
                await refreshWhileVisible()
                try? await Task.sleep(for: Self.memoryTime)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { change in
            if let window, change.object as? NSWindow === window {
                Task { await refreshWhileVisible() }
            }
        }
    }

    private var showsTheStateOfHaven: Bool {
        !model.isOffline && !model.waitsForTheStateOfHaven
    }

    // macOS keeps the panel after it closes. So the panel asks for the memory only while a person
    // sees it. The user can also turn Haven off in Login Items or remove Portal in that time.
    private func refreshWhileVisible() async {
        guard window?.isVisible == true else {
            return
        }
        model.daemon.refresh()
        model.refreshPortal()
        AppPairOnThisMac.shared.refresh()
        await model.loadMemory()
    }

    private var header: some View {
        HStack(spacing: 10) {
            AppIconImage(size: 30)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(verbatim: HavenVariant.current.havenName)
                        .font(.system(size: 13, weight: .bold))
                    Spacer(minLength: 0)
                    if showsTheStateOfHaven {
                        Text("Always awake")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                        SmallSwitch(label: "Always awake", isOn: Binding(get: { model.isAlwaysAwake }, set: { model.setAlwaysAwake($0) }))
                            .disabled(model.settings == nil)
                    }
                }
                .frame(height: 16)

                HStack(spacing: 6) {
                    Circle()
                        .fill(statusColor)
                        .frame(width: 6, height: 6)
                    Text(statusText)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var statusColor: Color {
        switch model.status {
        case .connected where model.waitsForTheStateOfHaven: Palette.idle
        case .connected: model.vpnIsOff || model.lidProblem == .needsApproval || model.awake?.limit != nil ? Palette.warning : Palette.green
        case .connecting: Palette.idle
        case .offline, .refused: Palette.red
        }
    }

    private var statusText: String {
        switch model.status {
        case .connecting:
            return "Starting Haven…"
        case .connected where model.waitsForTheStateOfHaven:
            return "Starting Haven…"
        case .offline, .refused:
            return "Not running"
        case .connected:
            let count = model.runningSessionCount
            let sessions = count == 0 ? "No sessions" : count == 1 ? "1 session" : "\(count) sessions"
            return "Running · \(sessions) · \(deviceText)"
        }
    }

    private var deviceText: String {
        guard model.hasDevices else {
            return "No devices"
        }
        let count = model.connectedDeviceCount
        return count == 0 ? "No devices connected" : count == 1 ? "1 device connected" : "\(count) devices connected"
    }

    // The user chose a VPN app in the settings. The Mac has no VPN connection now.
    private var vpnProblem: some View {
        WarningBox(
            icon: .wifiOff,
            title: "The VPN on this Mac is off",
            text: model.listensOnAHomeNetwork
                ? "Right now, your devices can only reach this Mac on your home network. Turn on the VPN to reach it when you're away from home."
                : "Your devices can't reach this Mac right now. Turn on the VPN to reach it.",
            buttonTitle: "Open VPN Settings"
        ) {
            model.openVPNSettings()
            close()
        }
    }

    private var lidApproval: some View {
        WarningBox(
            icon: .laptop,
            title: "Haven needs your approval",
            text: "To keep this Mac awake with the lid closed, macOS needs your approval, just once. Click Open Login Items, then turn on the switch next to Haven.",
            buttonTitle: "Open Login Items"
        ) {
            model.lidHelper.openLoginItemsSettings()
            close()
        }
    }

    // The user wants the Mac awake with its lid closed. Right now it goes to sleep then.
    @ViewBuilder
    private func awakeProblem(_ limit: AwakeLimit) -> some View {
        switch limit {
        case .batteryLow:
            WarningBox(
                icon: .batteryLow,
                title: "The battery is below \(AwakeLimit.lowestBattery)%",
                text: "This Mac now goes to sleep when you close the lid. Once it's connected to power, it stays awake again."
            )
        case .tooHot:
            WarningBox(
                icon: .thermometer,
                title: "This Mac is too hot",
                text: "This Mac now goes to sleep when you close the lid. Once it's cooled down, it stays awake again."
            )
        }
    }

    private var devices: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Devices")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                AddDeviceButton(afterOpen: close)
            }
            .padding(.leading, 2)
            .frame(height: 24)

            Group {
                if !model.hasDevices {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("No devices are paired with this Mac")
                            .font(.system(size: 13, weight: .medium))
                        Text("To pair an iPhone or iPad, click Add a device.")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    VStack(spacing: 0) {
                        ForEach(model.devices) { device in
                            HStack(spacing: 8) {
                                Icon(device.kind.icon, size: 15, label: device.kind.title)
                                    .foregroundStyle(.secondary)
                                    .frame(width: 20, height: 20)
                                Text(device.name)
                                    .font(.system(size: 13))
                                    .lineLimit(1)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                DeviceStateLabel(device: device, fontSize: 12)
                            }
                            .padding(.horizontal, 10)
                            .frame(height: 30)
                        }
                        if let portal = model.localPortal {
                            HStack(spacing: 8) {
                                Icon(model.thisMacIcon, size: 15, label: DeviceKind.mac.title)
                                    .foregroundStyle(.secondary)
                                    .frame(width: 20, height: 20)
                                ThisMacName(name: model.havenName)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                DeviceStateLabel(portal: portal, fontSize: 12)
                            }
                            .padding(.horizontal, 10)
                            .frame(height: 30)
                        }
                    }
                }
            }
            .background(Palette.groupBackground, in: .rect(cornerRadius: 8))
        }
    }

    @ViewBuilder
    private var problem: some View {
        if model.daemon.needsApproval {
            ProblemBox(
                title: "Haven is not running",
                text: "Haven needs to be turned on in Login Items. Click Open Login Items, then turn on the switch next to Haven. Your sessions are still running, and Portal can reach them again after that.",
                buttonTitle: "Open Login Items"
            ) {
                model.daemon.openLoginItemsSettings()
            }
        } else {
            ProblemBox(
                title: "Haven is not running",
                text: "The background program isn't responding. Trying again every 2 seconds."
            )
        }
    }

    private var shares: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Shared")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 2)

            VStack(spacing: 0) {
                ForEach(model.sharing.shares) { share in
                    PanelShareRow(share: share)
                }
            }
            .background(Palette.groupBackground, in: .rect(cornerRadius: 8))
        }
    }

    private var sessions: some View {
        let listed = model.listedSessions

        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Sessions")
                    .font(.system(size: 11, weight: .semibold))
                Spacer()
                if !listed.isEmpty, model.totalMemory > 0 {
                    Text("\(SessionMemory.text(forBytes: model.totalMemory)) of memory")
                        .font(.system(size: 11))
                }
            }
            .foregroundStyle(.secondary)
            .padding(.horizontal, 2)

            Group {
                if listed.isEmpty {
                    emptyList
                } else {
                    ScrollView {
                        VStack(spacing: 0) {
                            ForEach(listed) { session in
                                PanelSessionRow(session: session) {
                                    model.open(session)
                                    close()
                                }
                            }
                        }
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { listHeight = $0 }
                    }
                    .frame(height: min(listHeight, Self.tallestList))
                    .scrollBounceBehavior(.basedOnSize)
                }
            }
            .background(Palette.groupBackground, in: .rect(cornerRadius: 8))
            .clipShape(.rect(cornerRadius: 8))
        }
    }

    private var emptyList: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("No sessions on this Mac")
                .font(.system(size: 13, weight: .medium))
            Text("Start a session in Portal or with the haven command.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Button("Settings…") {
                NSApplication.shared.activate()
                openWindow(id: SettingsWindow.id)
                close()
            }
            .buttonStyle(.havenWide)

            Button("Quit Haven") {
                NSApplication.shared.terminate(nil)
            }
            .buttonStyle(.havenWide)
            .keyboardShortcut("q")
        }
    }

    // macOS closes the panel only after a click outside it. An action that opens a different
    // window has no such click. So the panel closes itself then, as a menu does.
    private func close() {
        dismiss()

        DispatchQueue.main.async {
            if let window, window.isVisible {
                window.close()
            }
        }
    }
}

// One session that a different person can look at. The dot shows that they look at it now.
private struct PanelShareRow: View {
    @Environment(HavenModel.self) private var model
    let share: SessionShare

    private var person: String {
        model.sharing.person(share.person)?.name ?? ""
    }

    var body: some View {
        HStack(spacing: 8) {
            Icon(.users, size: 16)
                .foregroundStyle(Palette.accent)

            VStack(alignment: .leading, spacing: 1) {
                Text(model.sessionName(share.session))
                    .font(.system(size: 12.5, weight: .medium))
                    .lineLimit(1)
                HStack(spacing: 6) {
                    if share.isLooking {
                        Circle()
                            .fill(Palette.green)
                            .frame(width: 6, height: 6)
                            .accessibilityElement()
                            .accessibilityLabel("Looking now")
                    }
                    Text("\(person) · \(share.end)")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Button("Stop") {
                model.stop(share)
            }
            .buttonStyle(HavenButtonStyle(kind: .removal, sidePadding: 10))
            .accessibilityLabel("Stop sharing \(model.sessionName(share.session)) with \(person)")
        }
        .padding(.horizontal, 10)
        .frame(height: 40)
    }
}

// One session of the panel. A click opens it in Portal on this Mac. When Portal cannot do that,
// the row is no button and has no arrow, as in the design "Menu bar panel · No Portal on this
// Mac". So VoiceOver and the keyboard cannot open the session then either.
private struct PanelSessionRow: View {
    @Environment(HavenModel.self) private var model
    let session: SessionSummary
    let open: () -> Void

    var body: some View {
        if model.portalCanOpenSessions {
            Button(action: open) {
                row
            }
            .buttonStyle(.plain)
        } else {
            row
        }
    }

    private var row: some View {
        HStack(spacing: 8) {
            StateIcon(session: session)

            VStack(alignment: .leading, spacing: 1) {
                Text(session.displayName)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(session.isEnded ? .secondary : .primary)
                    .lineLimit(1)
                Text(model.projectName(of: session))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            if let bytes = model.memory[session.id] {
                Text(SessionMemory.text(forBytes: bytes))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }

            if model.portalCanOpenSessions {
                Icon(.chevronRight, size: 13)
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 40)
        .contentShape(.rect)
    }
}
