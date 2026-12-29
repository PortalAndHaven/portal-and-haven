import AppKit
import HavenLink
import SwiftUI

// The settings window as in the designs: a title bar of 44 points with the title in the center,
// and a row of large tabs. The window shows no title bar and no tabs of macOS.
struct SettingsWindow: View {
    static let id = "settings"

    @Environment(HavenModel.self) private var model
    @State private var tab = SettingsTab.general

    var body: some View {
        VStack(spacing: 0) {
            WindowTitleBar(title: "Settings")

            HStack(spacing: 4) {
                ForEach(SettingsTab.allCases, id: \.self) { item in
                    SettingsTabButton(title: item.title, icon: item.icon, isSelected: item == tab) {
                        tab = item
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.bottom, 10)
            .background(WindowDragArea())
            // The line is on the edge between the tabs and the content, as in the design.
            .overlay(alignment: .bottom) {
                Rectangle()
                    .fill(Palette.separator)
                    .frame(height: 1)
                    .offset(y: 0.5)
            }

            switch tab {
            case .general: GeneralSettings()
            case .aiTools: AIToolSettings()
            case .devices: DeviceSettings()
            case .network: NetworkSettings()
            case .updates: UpdateSettings()
            case .advanced: AdvancedSettings()
            }
        }
        // A tab with one setting is as high as the other tabs.
        .frame(width: 620)
        .frame(minHeight: 370, alignment: .top)
        // The window follows its content only when the height of the content is fixed. Without
        // this, the window cuts off a tab that gets higher than 370 points while it is open.
        .fixedSize(horizontal: false, vertical: true)
        .startsAtTheTopOfTheWindow()
        .background(Palette.windowBackground)
        .designTextColors()
        .tint(Palette.primaryButton)
        .alert("That didn't work", isPresented: hasProblem) {
            Button("OK") {}
        } message: {
            Text(model.problem ?? "")
        }
        .onChange(of: model.wantsTheDevicesTab, initial: true) {
            if model.wantsTheDevicesTab {
                tab = .devices
                model.wantsTheDevicesTab = false
            }
        }
        #if DEBUG
        .onAppear {
            if let start = SettingsTab.allCases.first(where: { $0.title.lowercased().replacing(" ", with: "-") == DebugLaunch.settingsTab }) {
                tab = start
            }
        }
        #endif
    }

    private var hasProblem: Binding<Bool> {
        Binding(get: { model.problem != nil }, set: { if !$0 { model.problem = nil } })
    }
}

// The item "Settings…" of the app menu, with Cmd+comma.
struct OpenSettingsButton: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("Settings…") {
            openWindow(id: SettingsWindow.id)
        }
        .keyboardShortcut(",")
    }
}

private enum SettingsTab: CaseIterable {
    case general
    case aiTools
    case devices
    case network
    case updates
    case advanced

    var title: String {
        switch self {
        case .general: "General"
        case .aiTools: "AI tools"
        case .devices: "Devices"
        case .network: "Network"
        case .updates: "Updates"
        case .advanced: "Advanced"
        }
    }

    var icon: SettingsTabIcon {
        switch self {
        case .general: .lucide(.settings)
        case .aiTools: .lucide(.sparkles)
        case .devices: .lucide(.monitorSmartphone)
        case .network: .appleSymbol("network")
        case .updates: .lucide(.refreshCw)
        case .advanced: .appleSymbol("wrench.and.screwdriver")
        }
    }
}

// The tab "Advanced" of the drawings "Settings · Advanced". The app does the work of the two
// switches itself, so they work while Haven does not run.
private struct AdvancedSettings: View {
    @Environment(HavenModel.self) private var model

    var body: some View {
        @Bindable var model = model
        let command = model.terminalCommand

        VStack(alignment: .leading, spacing: 16) {
            SettingsField(label: "Command line") {
                SettingsSwitch(
                    label: "Use the \(command.name) command in your terminal",
                    isOn: Binding(get: { command.isOn }, set: { command.turn(on: $0) })
                )

                if let problem = command.problemText {
                    SettingsWarning(problem)
                    Button("Try again") {
                        command.tryAgain()
                    }
                    .buttonStyle(HavenButtonStyle())
                } else if command.isOn {
                    FieldHint("Open a new terminal window and type \(command.name) --help to see what it can do. Turning this off removes the line from \(TerminalCommandSetting.files).")
                } else {
                    FieldHint("Start and follow sessions from the command line or a script. Turning this on adds a line to \(TerminalCommandSetting.files).")
                }
            }

            SettingsField(label: "Crash reports") {
                SettingsSwitch(label: "Send crash reports", isOn: $model.sendsCrashReports)
                FieldHint("A crash report helps to fix a problem. It contains no text from your sessions.")
            }
        }
        .padding(EdgeInsets(top: 20, leading: 28, bottom: 24, trailing: 28))
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear {
            command.refresh()
        }
    }
}

private struct GeneralSettings: View {
    @Environment(HavenModel.self) private var model
    @State private var name = ""
    @FocusState private var nameHasFocus: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if model.isOffline {
                NoticeBox(kind: .warning, text: "Haven isn't running right now, so some of these settings can't be changed.")
            }

            SettingsField(label: "Name", labelOffset: 5) {
                HavenTextField(name: "Name", text: $name, width: 220)
                    .focused($nameHasFocus)
                    .onSubmit(saveName)
                    .disabled(!model.isConnected)
                FieldHint("Portal shows this name on your devices.")
            }

            SettingsField(label: "Start") {
                SettingsSwitch(
                    label: "Start Haven at login",
                    isOn: Binding(get: { model.login.isOn }, set: { model.login.setOn($0) })
                )

                if model.login.needsApproval {
                    FieldHint("To start Haven at login, turn on Haven in System Settings > General > Login Items & Extensions.", color: Palette.warningText)
                }
                if let error = model.login.lastError {
                    FieldHint(error, color: Palette.warningText)
                }
            }

            SettingsField(label: "Keep this Mac awake", labelOffset: 5) {
                MenuField(
                    name: "Keep this Mac awake",
                    options: AwakeTime.allCases,
                    title: \.title,
                    selection: Binding(get: { model.awakeChoice.time }, set: { model.setAwakeTime($0) })
                )
                .frame(width: 220)
                .disabled(model.settings == nil || !model.isConnected)
                FieldHint(model.awakeChoice.time.hint(hasLid: model.awake?.hasLid ?? false))

                if model.awake?.hasLid == true {
                    SettingsSwitch(
                        label: "Also when the lid is closed",
                        isOn: Binding(get: { model.awakeChoice.withLidClosed && model.awakeChoice.time != .never }, set: { model.setAwakeWithLidClosed($0) })
                    )
                    .padding(.top, 6)
                    .disabled(model.awakeChoice.time == .never || model.settings == nil || !model.isConnected)

                    if model.awakeChoice.withLidClosed, model.awakeChoice.time != .never {
                        lidWarning
                    }
                }
            }

            SettingsField(label: "Notifications") {
                SettingsSwitch(
                    label: "Send notifications to your devices",
                    isOn: Binding(get: { sendsNotifications }, set: { model.setSendsNotifications($0) })
                )
                .disabled(model.settings == nil || !model.isConnected)

                // A problem of iCloud only matters while the switch is on.
                switch sendsNotifications ? model.iCloud : .works {
                case .works:
                    FieldHint("They're sent through your iCloud account. They contain names, such as those of the session, its project and this Mac, but no other text from your sessions.")
                case .noAccount:
                    SettingsWarning("This Mac isn't signed in to iCloud, so your devices won't get notifications. To fix this, sign in to iCloud in System Settings.")
                case .failed:
                    SettingsWarning("Couldn't reach iCloud, so your devices may have missed a notification.")
                }
            }

            SettingsField(label: "Remove files", labelOffset: 5) {
                MenuField(
                    name: "Remove files",
                    options: FileRemoval.allCases,
                    title: \.title,
                    selection: Binding(get: { model.settings?.removesFiles ?? .afterSevenDays }, set: { model.setRemovesFiles($0) })
                )
                .frame(width: 220)
                .disabled(model.settings == nil || !model.isConnected)
                FieldHint("Images and files you send from Portal stay while their session runs. Choose when Haven removes them after it ends.")
            }
        }
        .padding(EdgeInsets(top: 20, leading: 28, bottom: 24, trailing: 28))
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear {
            name = model.havenName
            model.login.refresh()
            Task {
                await model.loadSettings()
                await model.checkICloudAccount()
            }
        }
        .onChange(of: model.havenName) {
            if !nameHasFocus {
                name = model.havenName
            }
        }
        .onChange(of: name) {
            if name.count > HavenInfo.longestName {
                name = String(name.prefix(HavenInfo.longestName))
            }
        }
        .onChange(of: nameHasFocus) {
            if !nameHasFocus {
                saveName()
            }
        }
        .onDisappear {
            // A window that closes cannot show why a change failed. So it saves only when Haven runs.
            if model.isConnected {
                saveName()
            }
        }
    }

    @ViewBuilder
    private var lidWarning: some View {
        switch model.lidProblem {
        case nil:
            SettingsWarning("With the lid closed, this Mac still goes to sleep if its battery drops below \(AwakeLimit.lowestBattery)% or it gets too hot.")
        case .needsApproval:
            SettingsWarning("macOS needs your approval for this, just once. Click Open Login Items, then turn on the switch next to Haven. Until then, this Mac goes to sleep when you close the lid.")
            Button("Open Login Items") {
                model.lidHelper.openLoginItemsSettings()
            }
            .buttonStyle(HavenButtonStyle())
        case .notPossible:
            SettingsWarning("macOS didn't allow this, so this Mac still goes to sleep when you close the lid. It stays awake while it's connected to power and an external display.")
        }
    }

    // Before Haven gave its settings, the switch shows the value of a new Haven.
    private var sendsNotifications: Bool {
        model.settings?.sendsNotifications ?? true
    }

    // An empty name gives the old name back.
    private func saveName() {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != model.havenName else {
            name = model.havenName
            return
        }
        model.rename(to: trimmed)
    }
}

// The tab "AI tools": one switch for each AI tool on this Mac that Haven has a plugin for, and what
// AI tools can do through the MCP server of Haven. A change of a switch adds or removes the
// plugin at once.
private struct AIToolSettings: View {
    @Environment(HavenModel.self) private var model

    var body: some View {
        let tools = model.aiTools

        VStack(alignment: .leading, spacing: 16) {
            // The app adds a plugin by itself. Only the background program keeps the MCP access.
            if model.isOffline {
                NoticeBox(kind: .warning, text: "Haven isn't running right now, so some of these settings can't be changed.")
            }

            SettingsField(label: "Use Haven with") {
                if !tools.isLoaded {
                    HStack(spacing: 8) {
                        Spinner(size: 14)
                        Text("Looking for AI tools…")
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                    }
                } else if tools.tools.isEmpty, !tools.toolsWithNoAnswer.isEmpty {
                    SettingsWarning("Couldn't check this Mac for AI tools.")
                    Button("Try again", action: lookAgain)
                        .buttonStyle(HavenButtonStyle())
                        .disabled(!tools.takesAChange)
                } else if tools.tools.isEmpty {
                    Text("No AI tools found on this Mac.")
                        .font(.system(size: 13))
                    FieldHint("Haven works with \(tools.knownToolNames). If you install one of them later, you can turn it on here.")
                } else {
                    ForEach(tools.lines) { line in
                        switch line {
                        case .tool(let tool): row(for: tool)
                        case .noAnswer(_, let name): rowWithNoAnswer(for: name)
                        }
                    }

                    FieldHint("Portal can tell you when a session is working, needs you or is done. This adds a small plugin to each tool you turn on.")
                    FieldHint("The plugin never sees your login.")
                }
            }

            if tools.isLoaded {
                accessField(aToolIsOn: tools.tools.contains(where: \.isOn))
            }
        }
        .padding(EdgeInsets(top: 20, leading: 28, bottom: 24, trailing: 28))
        .frame(maxWidth: .infinity, alignment: .leading)
        .task {
            await model.loadSettings()
        }
        .task {
            await tools.look()
        }
    }

    private func lookAgain() {
        Task { await model.aiTools.look() }
    }

    // The user can add the MCP server to an AI tool that Haven has no switch for. So the choice counts
    // also without a tool that is on.
    private func accessField(aToolIsOn: Bool) -> some View {
        let access = model.mcpAccess

        return SettingsField(label: "MCP access", labelOffset: 5) {
            MenuField(
                name: "MCP access",
                options: MCPAccess.allCases,
                title: \.title,
                selection: Binding(get: { access }, set: { model.setMCPAccess($0) })
            )
            .frame(width: 220)
            .disabled(model.settings == nil || !model.isConnected)
            FieldHint(aToolIsOn || access == .off ? access.hint : "No AI tool is turned on above. This setting still counts for an AI tool that you connected to Haven's MCP server yourself.")
            if access != .off {
                FieldHint("On another Mac, the stricter setting of the two Macs counts.")
            }
        }
    }

    private func row(for tool: AITools.Tool) -> some View {
        HStack(spacing: 8) {
            SettingsSwitch(
                label: tool.name,
                isOn: Binding(get: { tool.isOn }, set: { turn(tool, on: $0) })
            )
            .disabled(!model.aiTools.takesAChange)

            if tool.isBusy {
                Spinner(size: 12)
            } else if tool.couldNotAdd {
                warning("The plugin couldn't be added.") {
                    turn(tool, on: true)
                }
            }
        }
    }

    // Haven does not know if this Mac has the tool. So its switch is off, and the user cannot change it.
    private func rowWithNoAnswer(for name: String) -> some View {
        HStack(spacing: 8) {
            SettingsSwitch(label: name, isOn: .constant(false))
                .disabled(true)
            warning("Couldn't check this tool.", tryAgain: lookAgain)
        }
    }

    // A problem of one tool, in the row of that tool.
    @ViewBuilder
    private func warning(_ text: String, tryAgain: @escaping () -> Void) -> some View {
        HStack(spacing: 5) {
            Icon(.triangleAlert, size: 13)
            Text(text)
                .font(.system(size: 11))
        }
        .foregroundStyle(Palette.warningText)
        .padding(.leading, 4)

        Button("Try again", action: tryAgain)
            .buttonStyle(TextButtonStyle())
            .disabled(!model.aiTools.takesAChange)
    }

    private func turn(_ tool: AITools.Tool, on isOn: Bool) {
        Task {
            if let kept = await model.aiTools.turn(tool.id, on: isOn) {
                model.problem = AITools.removalProblem(with: kept)
            }
        }
    }
}

private struct NetworkSettings: View {
    @Environment(HavenModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if model.isOffline {
                NoticeBox(kind: .warning, text: "Haven isn't running right now, so the addresses can't be changed.")
            }

            SettingsField(label: "Addresses") {
                AddressSwitch(kind: .homeNetwork)
                AddressSwitch(kind: .vpn)
                FieldHint("Your devices connect to these addresses. On your home network, Portal uses that network's address. Haven lets you know when an address that's turned on isn't available.")
            }
        }
        .padding(EdgeInsets(top: 20, leading: 28, bottom: 24, trailing: 28))
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear {
            Task { await model.loadSettings() }
        }
    }
}

// The tab "Updates" of the drawing "Settings · Updates". An app with no update check shows the
// switch and the button off: a debug build, and a build with no public key of the updates.
private struct UpdateSettings: View {
    var body: some View {
        @Bindable var updater = AppUpdater.shared

        VStack(alignment: .leading, spacing: 16) {
            SettingsField(label: "Updates") {
                SettingsSwitch(label: "Check for updates automatically", isOn: $updater.checksAutomatically)
                    .disabled(!updater.takesAChange)

                SettingsSwitch(label: "Install updates automatically", isOn: $updater.installsAutomatically)
                    .disabled(!updater.canInstallAutomatically)

                FieldHint("When this is on, an update downloads in the background. You choose when to restart and install it.")

                HStack(spacing: 10) {
                    Button("Check now") {
                        updater.check()
                    }
                    .buttonStyle(HavenButtonStyle())
                    .disabled(!updater.canCheck)

                    Text(updater.versionText)
                        .font(.system(size: 11))
                        .foregroundStyle(Palette.secondaryLabel)
                }
            }
        }
        .padding(EdgeInsets(top: 20, leading: 28, bottom: 24, trailing: 28))
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// One switch of "Addresses": the home network or the VPN, with the address that the Mac has for
// it now. An address that is on and that the Mac does not have shows in orange.
private struct AddressSwitch: View {
    @Environment(HavenModel.self) private var model
    let kind: AddressKind

    var body: some View {
        let networks = model.networks(of: kind)
        let isOn = model.listens(on: kind)
        let hasProblem = isOn && model.knowsTheNetworks && !networks.contains(where: \.isListening)

        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                SmallSwitch(label: kind.title, isOn: Binding(get: { isOn }, set: { model.setListens(on: kind, $0) }))
                Text(text(for: networks))
                    .font(.system(size: 13))
                    .foregroundStyle(hasProblem ? AnyShapeStyle(Palette.warningText) : AnyShapeStyle(.primary))
                    .fixedSize(horizontal: false, vertical: true)
            }

            if hasProblem, !networks.isEmpty {
                Text("Haven can't use this address. Another app may be using the same port.")
                    .font(.system(size: 11))
                    .foregroundStyle(Palette.warningText)
                    .designLineHeight()
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .disabled(model.settings == nil || !model.isConnected)
    }

    // Without an answer of Haven, the app does not know the networks of this Mac. So it names
    // only the kind.
    private func text(for networks: [HavenNetwork]) -> String {
        guard model.knowsTheNetworks else {
            return kind.title
        }
        return networks.isEmpty ? missingText : NetworkNames.list(networks)
    }

    private var missingText: String {
        switch kind {
        case .homeNetwork: "Home network · this Mac isn't on a network"
        case .vpn: "VPN · no VPN is turned on"
        }
    }
}

private struct DeviceSettings: View {
    @Environment(HavenModel.self) private var model
    @State private var deviceToRemove: Device?
    @State private var personToRemove: Person?
    @State private var asksToRemoveThisMac = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if model.isOffline {
                NoticeBox(kind: .warning, text: "Haven isn't running right now, so devices can't be added or removed.")
            }

            if !model.blockedDevices.isEmpty {
                NoticeBox(kind: .warning, text: blockedText(model.blockedDevices)) {
                    Button("OK") {
                        model.closeTheBlockedDevices()
                    }
                    .buttonStyle(.havenSmall)
                }
            }

            HStack(spacing: 12) {
                Text("These devices can open the sessions on this Mac.")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .designLineHeight()
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                AddDeviceButton()
                    .disabled(!model.isConnected)
            }

            if !model.hasDevices {
                // Without an answer of Haven, the app does not know if a device is paired.
                if model.knowsTheDevices {
                    emptyList
                }
            } else {
                RowGroup(rowHeight: 52) {
                    ForEach(model.devices) { device in
                        row(for: device)
                    }
                    if let portal = model.localPortal {
                        row(forThisMac: portal)
                    }
                }
            }

            if model.hasDevices {
                FieldHint("Remove a device you've lost or no longer use.")
            }

            if !model.people.isEmpty {
                Text("These people can only look at the sessions you share with them.")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .designLineHeight()
                    .fixedSize(horizontal: false, vertical: true)
                RowGroup(rowHeight: 52) {
                    ForEach(model.people) { person in
                        row(for: person)
                    }
                }
            }
        }
        .padding(EdgeInsets(top: 20, leading: 28, bottom: 24, trailing: 28))
        .frame(maxWidth: .infinity, alignment: .leading)
        .sheet(item: $deviceToRemove) { device in
            RemoveDeviceSheet(device: device) {
                model.remove(device)
            }
        }
        .sheet(item: $personToRemove) { person in
            RemoveDeviceSheet(
                title: "Remove \(person.name)?",
                text: "Everything you share with them stops at once, and their Portal can't connect to this Mac anymore. You can share with them again with a new code."
            ) {
                model.remove(person)
            }
        }
        .sheet(isPresented: $asksToRemoveThisMac) {
            RemoveDeviceSheet(
                title: "Remove Portal on this Mac?",
                text: "After you remove Portal on this Mac, it can't open the sessions on this Mac anymore. To allow it again, click Allow in this list."
            ) {
                model.blockPortalOnThisMac(true)
            }
        }
        .onAppear {
            model.refreshPortal()
        }
    }

    private func blockedText(_ names: [String]) -> String {
        let advice = "If you don't know where this came from, check this Mac for programs you don't trust."
        guard names.count > 1 else {
            return "Another program on this Mac tried to add \"\(names.first ?? "")\" to your devices. It was removed and can't open your sessions. \(advice)"
        }
        let list = names.map { "\"\($0)\"" }.formatted(.list(type: .and).locale(Locale(identifier: "en_US")))
        return "Another program on this Mac tried to add \(list) to your devices. They were removed and can't open your sessions. \(advice)"
    }

    private func row(forThisMac portal: LocalPortal) -> some View {
        HStack(spacing: 12) {
            Icon(model.thisMacIcon, size: 18, label: DeviceKind.mac.title)
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 2) {
                ThisMacName(name: model.havenName, weight: .medium)
                DeviceStateLabel(portal: portal)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if portal.isBlocked {
                Button("Allow") {
                    model.blockPortalOnThisMac(false)
                }
                .buttonStyle(HavenButtonStyle())
                .disabled(!model.isConnected)
            } else {
                Button("Remove") {
                    asksToRemoveThisMac = true
                }
                .buttonStyle(.havenRemoval)
                .disabled(!model.isConnected)
            }
        }
        .padding(.horizontal, 2)
    }

    private func row(for device: Device) -> some View {
        HStack(spacing: 12) {
            Icon(device.kind.icon, size: 18, label: device.kind.title)
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 2) {
                Text(device.name)
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(1)
                DeviceStateLabel(device: device, showsLastSeen: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Button("Remove") {
                deviceToRemove = device
            }
            .buttonStyle(.havenRemoval)
            .disabled(!model.isConnected)
        }
        .padding(.horizontal, 2)
    }

    private func row(for person: Person) -> some View {
        HStack(spacing: 12) {
            Icon(person.kind.icon, size: 18, label: person.kind.title)
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 2) {
                Text(person.name)
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(1)
                DeviceStateLabel(person: person, state: state(of: person))
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Button("Remove") {
                personToRemove = person
            }
            .buttonStyle(.havenRemoval)
            .disabled(!model.isConnected)
        }
        .padding(.horizontal, 2)
    }

    private func state(of person: Person) -> String {
        let shares = model.sharing.shares(with: person.id)
        if let share = shares.first(where: \.isLooking) {
            return "Looking at \(model.sessionName(share.session)) · \(share.end)"
        }
        if let share = shares.first, shares.count == 1 {
            return "Can look at \(model.sessionName(share.session)) · \(share.end)"
        }
        guard shares.isEmpty else {
            return "Can look at \(shares.count) sessions"
        }
        if person.isConnected {
            return "Nothing shared · Connected"
        }
        return person.lastSeen.map { "Nothing shared · Last seen \(ConnectionText.text(for: $0))" } ?? "Nothing shared"
    }

    private var emptyList: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("No devices are paired with this Mac")
                .font(.system(size: 13, weight: .medium))
            Text("To pair an iPhone or iPad, click Add a device.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .designLineHeight()
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.groupBackground, in: .rect(cornerRadius: 10))
    }
}

private struct RemoveDeviceSheet: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    let text: String
    let remove: () -> Void

    init(title: String, text: String, remove: @escaping () -> Void) {
        self.title = title
        self.text = text
        self.remove = remove
    }

    init(device: Device, remove: @escaping () -> Void) {
        self.init(
            title: "Remove \(device.name)?",
            text: "After you remove \(device.name), it can't open the sessions on this Mac anymore. To add \(device.name) again, click Add a device.",
            remove: remove
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.system(size: 15, weight: .semibold))
            Text(text)
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .designLineHeight()
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                Spacer()
                Button("Cancel") {
                    dismiss()
                }
                .buttonStyle(.havenLarge)
                .keyboardShortcut(.cancelAction)

                Button("Remove") {
                    remove()
                    dismiss()
                }
                .buttonStyle(.havenLargeDestructive)
            }
            .padding(.top, 8)
        }
        .padding(20)
        .frame(width: 440)
        .background(Palette.windowBackground)
        .designTextColors()
    }
}

private extension FileRemoval {
    var title: String {
        switch self {
        case .rightAway: "Right away"
        case .afterOneHour: "After 1 hour"
        case .afterFourHours: "After 4 hours"
        case .afterEightHours: "After 8 hours"
        case .afterTwelveHours: "After 12 hours"
        case .afterOneDay: "After 1 day"
        case .afterThreeDays: "After 3 days"
        case .afterSevenDays: "After 7 days"
        case .afterFourteenDays: "After 14 days"
        case .afterThirtyDays: "After 30 days"
        case .never: "Never"
        }
    }
}

private extension AwakeTime {
    func hint(hasLid: Bool) -> String {
        switch self {
        case .always where hasLid: "This Mac stays awake, so Portal can reach it. Its display can still turn off."
        case .always: "This Mac stays awake, so Portal can always reach it."
        case .whileBusy: "When no session is busy, this Mac can sleep and Portal can't reach it."
        case .never: "This Mac can sleep at any time, and Portal can't reach it then."
        }
    }
}

private extension MCPAccess {
    var hint: String {
        switch self {
        case .off: "AI tools can't use Haven's MCP server. AI tools on your other Macs can't reach this Mac either, once Haven is up to date there. Portal can still tell you when a session is working, needs you or is done."
        case .onlyLook: "Through Haven's MCP server, the AI tools you turn on can see your sessions, templates, devices and settings, and read what's in a session. They can't change anything."
        case .lookAndChange: "Through Haven's MCP server, the AI tools you turn on can read your sessions, start new ones, type in them, and change templates and settings. Haven doesn't let them end a session or remove anything. But a command they run in a terminal can still do that, just like a command you type yourself."
        case .lookChangeAndRemove: "Through Haven's MCP server, the AI tools you turn on can do what you can do in Haven, including ending a session or removing a device. Only you can allow a new device."
        }
    }
}

private struct SettingsSwitch: View {
    let label: String
    @Binding var isOn: Bool

    var body: some View {
        HStack(spacing: 8) {
            SmallSwitch(label: label, isOn: $isOn)
            Text(label)
                .font(.system(size: 13))
        }
    }
}

// A problem of one setting, in the place of its hint: an orange text with the warning icon.
private struct SettingsWarning: View {
    let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        HStack(alignment: .top, spacing: 6) {
            Icon(.triangleAlert, size: 13)
            Text(text)
                .font(.system(size: 11))
                .designLineHeight()
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(Palette.warningText)
    }
}
