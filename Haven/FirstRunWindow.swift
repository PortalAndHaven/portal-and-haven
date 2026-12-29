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
// AI tools, Connection, Devices and Ready. Each alert of a step is directly below its title.
struct FirstRunWindow: View {
    static let id = "first-run"
    static let connectionChoiceKey = "connectionChoice"

    enum Step: Int, CaseIterable {
        case permissions = 1
        case aiTools
        case connection
        case devices
        case ready

        var title: String {
            switch self {
            case .permissions: "Permissions"
            case .aiTools: "AI tools"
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
    // Off for a new user, because it changes files of the user.
    @State private var addsTheCommand = false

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
        case .aiTools: model.aiTools.takesAChange
        case .connection: connectionReady
        case .devices, .ready: true
        }
    }

    // What the footer shows while the step AI tools has work to do.
    private var aiToolsProgress: String? {
        guard step == .aiTools else {
            return nil
        }
        if let busy = model.aiTools.tools.first(where: \.isBusy) {
            return busy.isOn ? "Adding the plugin…" : "Removing the plugin…"
        }
        return model.aiTools.isLoaded && !model.aiTools.isLooking ? nil : "Looking for AI tools…"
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
                case .aiTools:
                    AIToolsStep()
                case .connection:
                    ConnectionStep(choice: $connectionChoice)
                case .devices:
                    DevicesStep()
                case .ready:
                    ReadyStep(startAtLogin: $startAtLogin, addsTheCommand: $addsTheCommand)
                }

                Spacer(minLength: 0)

                footer
            }
            .padding(EdgeInsets(top: 36, leading: 24, bottom: 28, trailing: 40))
        }
        .frame(width: 940, height: 640)
        // Without this the window is higher than the 640 points of the design.
        .startsAtTheTopOfTheWindow()
        .background(Palette.windowBackground)
        .background(WindowButtonPlacer(center: CGPoint(x: 29, y: 29)))
        .designTextColors()
        .tint(Palette.primaryButton)
        .onAppear {
            NSApplication.shared.activate()

            if HavenModel.firstRunIsDone {
                startAtLogin = model.login.isOn
            }
            model.terminalCommand.refresh()
            addsTheCommand = model.terminalCommand.isAdded

            #if DEBUG
            if let start = Step.allCases.first(where: { $0.title.lowercased().replacing(" ", with: "-") == DebugLaunch.firstRunStep }) {
                step = start
            }
            #endif
        }
        // The message about a file is for the choice of before.
        .onChange(of: addsTheCommand) {
            model.terminalCommand.forgetTheProblem()
        }
        // The look takes a moment. So it starts with the window, before the user is at the step.
        .task {
            await model.aiTools.look()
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
                .disabled(model.aiTools.isBusy)
            }

            Spacer()

            if step == .permissions, !permissionsReady {
                Spinner(size: 14)
                Text("To continue, allow both.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }

            if let aiToolsProgress {
                Spinner(size: 14)
                Text(aiToolsProgress)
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
        // Haven adds and removes the plugins when the user leaves the step AI tools with
        // "Continue". When a tool did not take its plugin, the step stays and tells that. The
        // next "Continue" then goes on without the plugin.
        if step == .aiTools, model.aiTools.toolThatCouldNotGetThePlugin == nil {
            Task {
                // A tool that keeps its plugin after a removal has its switch on again. So the
                // next "Continue" goes on.
                if let tool = await model.aiTools.apply() {
                    model.problem = AITools.removalProblem(with: tool)
                } else if model.aiTools.toolThatCouldNotGetThePlugin == nil, step == .aiTools {
                    step = .connection
                }
            }
            return
        }
        // Haven starts to listen when the user leaves the step Connection with "Continue".
        if step == .connection {
            model.setListens(onHomeNetwork: true, onVPN: connectionChoice == .vpnApp)
        }
        if let later = Step(rawValue: step.rawValue + 1) {
            step = later
            return
        }

        // When a file does not take the line, the step stays and tells that. The next "Done" then
        // goes on without the command.
        let command = model.terminalCommand
        if addsTheCommand != command.isAdded, command.problemText == nil, !command.turn(on: addsTheCommand) {
            return
        }
        command.forgetTheProblem()

        if startAtLogin != model.login.isOn {
            model.login.setOn(startAtLogin)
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
            StepHeader(title: "Allow Haven", subtitle: "macOS will ask you to approve these. Haven needs the first two to work.")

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

                HStack(spacing: 12) {
                    StepIcon(icon: .bell)
                    Text("Show notifications")
                    Spacer()
                    notificationsState
                }
            }
            .font(.system(size: 13))

            VStack(alignment: .leading, spacing: 6) {
                Text("Background: your sessions keep running when you close Haven's windows. macOS lists this under Login Items.")
                Text("Files: lets a session work in any folder on this Mac. Other programs on this Mac can use this access too, through a session. macOS calls this Full Disk Access.")

                if !model.canOpenAllFiles {
                    Text("macOS will then ask you to quit Haven. Choose Quit & Reopen, and setup continues from this step.")
                }

                Text("Notifications: lets you know when a device wants to pair and when the VPN on this Mac is off.")

                // macOS asks one time. After a "no", only the user can allow them.
                if model.notifications.permission == .refused {
                    Text("To get these notifications, allow them for Haven in System Settings > Notifications.")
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
                await model.notifications.refresh()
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

    @ViewBuilder
    private var notificationsState: some View {
        switch model.notifications.permission {
        case .allowed:
            AllowedLabel()
        case .refused:
            Button("Open Notification Settings") {
                model.notifications.openSettings()
            }
            .buttonStyle(.havenSmall)
        case .notAsked:
            Button("Allow…") {
                Task { await model.notifications.ask() }
            }
            .buttonStyle(.havenSmall)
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

// The step shows each AI tool on this Mac that Haven has a plugin for. A tool with its switch on
// gets the plugin when the user continues.
private struct AIToolsStep: View {
    @Environment(HavenModel.self) private var model

    private static let whatPortalShows = "Portal can tell you when a session is working, needs you or is done."

    var body: some View {
        let tools = model.aiTools

        VStack(alignment: .leading, spacing: 12) {
            if tools.isLoaded, tools.tools.isEmpty {
                StepHeader(title: "Know when a session needs you", subtitle: "\(Self.whatPortalShows) That takes a small plugin in each AI tool you use.")
                if !tools.toolsWithNoAnswer.isEmpty {
                    noAnswer("Couldn't check this Mac for AI tools. You can try again, or continue without them.")
                    hints(["Your sessions still work. You'll just see less about them in Portal."])
                } else {
                    NoticeBox(kind: .neutral, text: "No AI tools found on this Mac.")
                    hints([
                        "Your sessions still work. You'll just see less about them in Portal.",
                        "Haven works with \(tools.knownToolNames). If you install one of them later, you can turn it on in Haven's settings.",
                    ])
                }
            } else {
                StepHeader(title: "Know when a session needs you", subtitle: "\(Self.whatPortalShows) Turn on the AI tools you use, and a small plugin is added to each one.")
                if let tool = tools.toolThatCouldNotGetThePlugin {
                    NoticeBox(kind: .warning, text: "The plugin couldn't be added to \(tool.name). You can try again, or continue without it.") {
                        Button("Try again") {
                            Task { await tools.apply() }
                        }
                        .buttonStyle(.havenSmall)
                        .disabled(!tools.takesAChange)
                    }
                }
                if !tools.toolsWithNoAnswer.isEmpty {
                    noAnswer("Couldn't check \(tools.namesWithNoAnswer). You can try again, or continue without \(tools.toolsWithNoAnswer.count > 1 ? "them" : "it").")
                }
                if !tools.tools.isEmpty {
                    list(of: tools.tools)
                }
                if tools.toolThatCouldNotGetThePlugin != nil {
                    hints(["Your sessions still work without it. You can also try again later in Haven's settings."])
                } else if tools.isLoaded {
                    hints([
                        "The AI tools you turn on can also use Haven for you, through Haven's MCP server. For example, they can start a session and run a command in it. The plugin never sees your login.",
                        "It's added through the tool itself, so you can also remove it there.",
                        "Leave a tool off and its sessions still work. You'll just see less about them in Portal.",
                        "You can change this later in Haven's settings.",
                    ])
                }
            }
        }
    }

    private func noAnswer(_ text: String) -> some View {
        NoticeBox(kind: .warning, text: text) {
            Button("Try again") {
                Task { await model.aiTools.look() }
            }
            .buttonStyle(.havenSmall)
            .disabled(!model.aiTools.takesAChange)
        }
    }

    private func list(of tools: [AITools.Tool]) -> some View {
        RowGroup(rowHeight: 44) {
            ForEach(tools) { tool in
                HStack(spacing: 12) {
                    StepIcon(icon: .squareTerminal)
                    Text(tool.name)
                    Spacer()
                    Text(tool.couldNotAdd ? "Plugin not added" : "Installed on this Mac")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    SmallSwitch(
                        label: tool.name,
                        isOn: Binding(get: { tool.isOn }, set: { model.aiTools.choose(tool.id, isOn: $0) })
                    )
                    .disabled(!model.aiTools.takesAChange)
                }
            }
        }
        .font(.system(size: 13))
    }

    private func hints(_ texts: [String]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(texts, id: \.self) { text in
                Text(text)
            }
        }
        .font(.system(size: 11))
        .foregroundStyle(.secondary)
        .designLineHeight()
        .fixedSize(horizontal: false, vertical: true)
    }
}

// The step asks one question. The alert above it says what Haven does with the answer, with the
// addresses that the Mac has now.
private struct ConnectionStep: View {
    @Environment(HavenModel.self) private var model
    @Binding var choice: ConnectionChoice

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            StepHeader(
                title: "Reach this Mac from your devices",
                subtitle: "Haven never accepts connections from the internet. Your devices reach this Mac over your home network or through a VPN."
            )

            notice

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
    @Environment(HavenModel.self) private var model
    @Binding var startAtLogin: Bool
    @Binding var addsTheCommand: Bool

    private var command: TerminalCommandSetting { model.terminalCommand }

    private var awakeHint: String {
        let lid = model.awake?.hasLid == true ? ", even with the lid closed" : ""
        return "This Mac stays awake while Haven is running\(lid), so Portal can always reach it. When this is off, it only stays awake while a session is busy."
    }

    var body: some View {
        @Bindable var model = model

        VStack(alignment: .leading, spacing: 12) {
            StepHeader(
                title: "Haven is ready",
                subtitle: "Haven runs in the menu bar. Click the lighthouse icon to see your sessions and your devices."
            )

            if let problem = command.problemText {
                NoticeBox(kind: .warning, text: "\(problem) You can try again, or continue without it.") {
                    Button("Try again") {
                        command.tryAgain()
                    }
                    .buttonStyle(.havenSmall)
                }
            }
            lidNotice
            NoticeBox(kind: .good, text: "Haven created a project called \"Home folder\", so you can start a session right away. You can add more projects in Portal.")

            RowGroup {
                ReadyRow(label: "Start Haven at login", isOn: $startAtLogin)

                // The same switch as in the menu bar panel. It works at once, because macOS possibly
                // needs an approval of the user for it.
                ReadyRow(label: "Always awake", hint: awakeHint, isOn: Binding(get: { model.isAlwaysAwake }, set: { model.setAlwaysAwake($0) }))
                    .disabled(model.settings == nil)

                ReadyRow(
                    label: "Use the \(command.name) command in your terminal",
                    hint: "The \(command.name) command starts and follows sessions from the command line or a script. This adds a line to \(TerminalCommandSetting.files).",
                    isOn: $addsTheCommand
                )

                // It works at once. The reports are on from the first start.
                ReadyRow(
                    label: "Send crash reports",
                    hint: "A crash report helps to fix a problem. It contains no text from your sessions.",
                    isOn: $model.sendsCrashReports
                )
            }

            Text("You can change all of this later in Haven's settings.")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var lidNotice: some View {
        switch model.lidProblem {
        case nil:
            EmptyView()
        case .needsApproval:
            NoticeBox(kind: .warning, text: "To keep this Mac awake with the lid closed, macOS needs your approval, just once. Click Open Login Items, then turn on the switch next to Haven.") {
                Button("Open Login Items") {
                    model.lidHelper.openLoginItemsSettings()
                }
                .buttonStyle(.havenSmall)
            }
        case .notPossible:
            NoticeBox(kind: .warning, text: "macOS didn't allow this Mac to stay awake with the lid closed. It stays awake while it's connected to power and an external display.")
        }
    }
}

private struct ReadyRow: View {
    let label: String
    var hint: String?
    @Binding var isOn: Bool

    var body: some View {
        HStack(spacing: 24) {
            VStack(alignment: .leading, spacing: 3) {
                Text(label)
                    .font(.system(size: 13))
                if let hint {
                    Text(hint)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .designLineHeight()
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            SmallSwitch(label: label, isOn: $isOn)
                .accessibilityHint(hint ?? "")
        }
        .padding(.vertical, 10)
    }
}
