import AppKit
import HavenClient
import HavenLink
import SwiftUI

// The settings window of the drawings "Settings · Mac", "Settings · Mac · Appearance" and
// "Settings · Mac · Updates": a title bar of 44 points with the title in the center, and a row of
// large tabs. The window shows no title bar and no tabs of macOS, as the settings window of Haven.
struct SettingsWindow: View {
    static let id = "settings"

    @Environment(MacModel.self) private var mac
    @State private var tab = SettingsTab.general

    var body: some View {
        Group {
            if mac.lock.isLocked {
                LockedWindow(title: "Settings", height: 371)
            } else {
                tabs
            }
        }
        .frame(width: 620)
        // The window follows the height of its content. Each tab has its own height.
        .fixedSize(horizontal: false, vertical: true)
        .startsAtTheTopOfTheWindow()
        .background(Palette.windowBackground)
        .designTextColors()
        .tint(Palette.primaryButton)
        #if DEBUG
        .onAppear {
            if let start = SettingsTab.allCases.first(where: { $0.title.lowercased() == DebugLaunch.settingsTab }) {
                tab = start
            }
        }
        #endif
    }

    private var tabs: some View {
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
            case .appearance: AppearanceSettings()
            case .updates: UpdateSettings()
            }
        }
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
    case appearance
    case updates

    var title: String {
        switch self {
        case .general: "General"
        case .appearance: "Appearance"
        case .updates: "Updates"
        }
    }

    var icon: SettingsTabIcon {
        switch self {
        case .general: .lucide(.settings)
        case .appearance: .lucide(.palette)
        case .updates: .lucide(.refreshCw)
        }
    }
}

// The settings of a new session, of the notifications, of the lock and of the crash reports.
private struct GeneralSettings: View {
    @Environment(MacModel.self) private var mac
    @State private var ownerCheck = MacOwnerCheck.ofThisMac
    // The position of the switch of the lock while macOS checks the owner. Nil at each other time.
    @State private var lockSwitchDuringTheCheck: Bool?
    // The same for the switch below it.
    @State private var toolSwitchDuringTheCheck: Bool?

    var body: some View {
        @Bindable var settings = MacSettings.shared

        VStack(alignment: .leading, spacing: 16) {
            SettingsField(label: "New session") {
                NewSessionField()
            }

            SettingsField(label: "Notifications") {
                SettingsSwitch(label: "A session needs input", isOn: $settings.notifiesWhenASessionNeedsInput)
                SettingsSwitch(label: "A session is done", isOn: $settings.notifiesWhenASessionIsDone)
                SettingsSwitch(label: "Show the Haven's name", isOn: $settings.namesTheHaven)
            }

            SettingsField(label: "Lock") {
                SettingsSwitch(label: "Lock Portal with \(ownerCheck.name)", isOn: locksPortal)
                    .disabled(ownerCheck == .notPossible)
                if ownerCheck == .notPossible {
                    SettingsHint("To lock Portal, set a password on this Mac first.")
                } else if settings.locksPortal {
                    SettingsSwitch(label: "Let the haven command reach other Macs while locked", isOn: letsTheToolReachOtherMacs)
                    SettingsHint("When this is off, the haven command and AI tools can't use the sessions on your other Macs until you unlock Portal.")
                }
            }

            SettingsField(label: "Crash reports") {
                SettingsSwitch(label: "Send crash reports", isOn: $settings.sendsCrashReports)
                SettingsHint("A crash report helps to fix a problem. It contains no text from your sessions.")
            }
        }
        .padding(EdgeInsets(top: 20, leading: 28, bottom: 24, trailing: 28))
        .frame(maxWidth: .infinity, alignment: .leading)
        // The user can set a password or Touch ID in System Settings and then come back.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            ownerCheck = MacOwnerCheck.ofThisMac
        }
    }

    // The setting changes only after macOS checked the owner. The switch shows the new position
    // during the check. It goes back after a no.
    private var locksPortal: Binding<Bool> {
        Binding(
            get: { lockSwitchDuringTheCheck ?? (MacSettings.shared.locksPortal && ownerCheck != .notPossible) },
            set: { locks in
                guard lockSwitchDuringTheCheck == nil else {
                    return
                }
                lockSwitchDuringTheCheck = locks
                Task {
                    _ = await mac.lock.changeTheSetting(to: locks)
                    lockSwitchDuringTheCheck = nil
                }
            }
        )
    }

    private var letsTheToolReachOtherMacs: Binding<Bool> {
        Binding(
            get: { toolSwitchDuringTheCheck ?? MacSettings.shared.letsTheToolReachOtherMacsWhileLocked },
            set: { allowed in
                guard toolSwitchDuringTheCheck == nil else {
                    return
                }
                toolSwitchDuringTheCheck = allowed
                Task {
                    await mac.lock.letTheToolReachOtherMacsWhileLocked(allowed)
                    toolSwitchDuringTheCheck = nil
                }
            }
        )
    }
}

// The menu "New session" with its hint, as in the drawings "Settings · Mac" and "Settings · Mac ·
// New session starts at once".
private struct NewSessionField: View {
    @Environment(MacModel.self) private var mac

    var body: some View {
        let shown = mac.shownNewSessionChoice

        MenuField(
            name: "New session",
            options: [nil] + mac.newSessionChoices.map(Optional.some),
            title: { $0?.name ?? "Ask every time" },
            selection: Binding(get: { shown }, set: { MacSettings.shared.newSessionChoice = $0 })
        )
        .frame(width: 220)

        SettingsHint(
            shown == nil
                ? "To skip the New session window, pick the template you use most."
                : "A new session starts right away. To choose the project or a different template, hold Option."
        )
    }
}

struct SettingsHint: View {
    let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        FieldHint(text, hasTheDesignLineHeight: false)
    }
}

// The switch of the designs with its label at the right.
struct SettingsSwitch: View {
    let label: String
    @Binding var isOn: Bool
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        HStack(spacing: 8) {
            // The style draws no label, so VoiceOver gets the label here.
            Toggle(label, isOn: $isOn)
                .toggleStyle(PortalSwitchStyle())
                .accessibilityLabel(label)
            Text(label)
                .font(.system(size: 13))
                .accessibilityHidden(true)
        }
        .frame(height: 16)
        .opacity(isEnabled ? 1 : 0.45)
    }
}

// The tab "Updates" of the drawing "Settings · Mac · Updates", with the same rows as the tab of
// Haven. An app with no update check shows the switch and the button off: a debug build, and a
// build with no public key of the updates.
private struct UpdateSettings: View {
    var body: some View {
        @Bindable var updater = AppUpdater.shared

        VStack(alignment: .leading, spacing: 16) {
            SettingsField(label: "Updates") {
                SettingsSwitch(label: "Check for updates automatically", isOn: $updater.checksAutomatically)
                    .disabled(!updater.takesAChange)

                SettingsSwitch(label: "Install updates automatically", isOn: $updater.installsAutomatically)
                    .disabled(!updater.canInstallAutomatically)

                // This hint has the line height of the designs in the drawing, as in Haven.
                FieldHint("When this is on, an update downloads in the background. You choose when to restart and install it.")

                HStack(spacing: 10) {
                    Button("Check now") {
                        updater.check()
                    }
                    .buttonStyle(SettingsButtonStyle())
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

// The white button with a border of the drawing "Settings · Mac · Updates". It is 2 points lower
// than the buttons of a sheet.
private struct SettingsButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13))
            .foregroundStyle(Palette.label)
            .lineLimit(1)
            .padding(.horizontal, 12)
            .frame(height: 24)
            .background(Palette.controlBackground, in: .rect(cornerRadius: 6))
            .overlay {
                RoundedRectangle(cornerRadius: 6).strokeBorder(Palette.controlBorder)
            }
            .opacity(isEnabled ? (configuration.isPressed ? 0.7 : 1) : 0.45)
            .contentShape(.rect(cornerRadius: 6))
    }
}

// The colors and the font of each Haven, the text size of this Mac and a preview.
private struct AppearanceSettings: View {
    @Environment(MacModel.self) private var mac
    // The Haven of the preview. Only a Mac with more Havens can choose it.
    @State private var previewHaven = HavenSlot.thisMac
    @State private var previewHeight: CGFloat = 81

    var body: some View {
        // A Haven of a different person has no such setting for this user.
        let slots = mac.ownSlots

        VStack(alignment: .leading, spacing: 16) {
            SettingsField(label: "Colors and font") {
                if slots.count > 1 {
                    Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 8) {
                        ForEach(slots, id: \.self) { slot in
                            GridRow {
                                Icon(mac.icon(of: slot), size: 14)
                                    .foregroundStyle(Palette.secondaryLabel)
                                // A long name takes more lines.
                                Text(mac.name(of: slot))
                                    .font(.system(size: 13))
                                    .fixedSize(horizontal: false, vertical: true)
                                ColorsAndFontField(haven: mac.name(of: slot), portal: mac.portal(slot))
                            }
                        }
                    }
                    // With a theme of Portal on one Haven this hint is not true. No drawing has a
                    // hint for that, so the window then shows only the second hint.
                    if slots.allSatisfy({ (mac.portal($0)?.colorsAndFont ?? .fromHaven) == .fromHaven }) {
                        SettingsHint("Portal uses the Ghostty config on each Haven.")
                    }
                    SettingsHint("Each Haven stores this setting. It is the same on each device that uses the Haven.")
                } else {
                    let name = mac.name(of: .thisMac)
                    ColorsAndFontField(haven: name, portal: mac.local)
                    SettingsHint(Self.hint(for: mac.local.colorsAndFont ?? .fromHaven, on: name))
                    SettingsHint("\(name) stores this setting. It is the same on each device.")
                }
            }

            SettingsField(label: "Text size") {
                TextSizeControl()
                SettingsHint("This setting applies to this Mac only.")
            }

            SettingsField(label: "Preview") {
                if slots.count > 1 {
                    Segments(options: slots, title: { mac.name(of: $0) }, selection: previewHavenSlot)
                }
                TerminalPreview(configFile: mac.portal(shownHaven)?.engineConfig, textSize: mac.textSize.chosen) { height in
                    previewHeight = height
                }
                .id("\(shownHaven.key)-\(mac.portal(shownHaven)?.engineConfigCount ?? 0)")
                .frame(height: previewHeight)
                .clipShape(.rect(cornerRadius: 8))
                // The background of a theme of Portal can be the color of the window. The drawings
                // of the themes give the preview a line around it.
                .overlay {
                    if (mac.portal(shownHaven)?.colorsAndFont ?? .fromHaven) != .fromHaven {
                        RoundedRectangle(cornerRadius: 8).strokeBorder(Palette.separator)
                    }
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
        .padding(EdgeInsets(top: 20, leading: 28, bottom: 24, trailing: 28))
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // The hints of the drawings "Settings · Mac · Appearance", "· Portal Dark" and "· Portal Light".
    private static func hint(for choice: ColorsAndFont, on haven: String) -> String {
        switch choice {
        case .fromHaven: "Portal uses the Ghostty config on \(haven)."
        case .portalDark: "Portal uses its own dark colors and the font of the Ghostty config on \(haven)."
        case .portalLight: "Portal uses its own light colors and the font of the Ghostty config on \(haven)."
        }
    }

    // A Haven that left Portal leaves the preview too.
    private var shownHaven: HavenSlot {
        mac.ownSlots.contains(previewHaven) ? previewHaven : .thisMac
    }

    private var previewHavenSlot: Binding<HavenSlot> {
        Binding(get: { shownHaven }, set: { previewHaven = $0 })
    }
}

// The menu "Colors and font" of a Haven. A Haven of before the themes of Portal gives no
// setting, so its menu has only the Ghostty config.
private struct ColorsAndFontField: View {
    let haven: String
    let portal: PortalModel?

    var body: some View {
        let choices = portal?.colorsAndFont == nil ? [ColorsAndFont.fromHaven] : ColorsAndFont.allCases

        MenuField(name: "Colors and font for \(haven)", options: choices.map(\.name), selection: selection)
            .frame(width: 220)
    }

    private var selection: Binding<String> {
        Binding(
            get: { (portal?.colorsAndFont ?? .fromHaven).name },
            set: { name in
                if let choice = ColorsAndFont.allCases.first(where: { $0.name == name }) {
                    portal?.changeColorsAndFont(to: choice)
                }
            }
        )
    }
}

// The field with the text size and the arrows next to it, as in the drawing. A size that the user
// types counts when the field loses the keyboard or with Return.
private struct TextSizeControl: View {
    @Environment(MacModel.self) private var mac
    @State private var typed = ""
    @FocusState private var hasFocus: Bool

    private static let sizes = Float(SentPortalSettings.textSizes.lowerBound)...Float(SentPortalSettings.textSizes.upperBound)

    private var size: Float {
        mac.shownTextSize
    }

    var body: some View {
        HStack(spacing: 6) {
            TextField("Text size", text: $typed)
                .labelsHidden()
                .accessibilityLabel("Text size")
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .padding(.horizontal, 8)
                .frame(width: 64, height: 26)
                .background(Palette.controlBackground, in: .rect(cornerRadius: 6))
                .overlay {
                    RoundedRectangle(cornerRadius: 6)
                        .strokeBorder(hasFocus ? Palette.accent : Palette.controlBorder, lineWidth: hasFocus ? 2 : 1)
                }
                .focused($hasFocus)
                .onSubmit(takeTheTypedSize)
                .onChange(of: hasFocus) {
                    if !hasFocus {
                        takeTheTypedSize()
                    }
                }

            SizeStepper(
                larger: { set(size.rounded(.down) + 1) },
                smaller: { set(size.rounded(.up) - 1) }
            )
        }
        .onAppear {
            typed = Self.text(of: size)
        }
        .onChange(of: size) {
            if !hasFocus {
                typed = Self.text(of: size)
            }
        }
    }

    private func set(_ wanted: Float) {
        let clamped = min(max(wanted, Self.sizes.lowerBound), Self.sizes.upperBound)
        if abs(clamped - size) >= 0.01 {
            mac.setTextSize(clamped)
        }
        typed = Self.text(of: clamped)
    }

    // A text with no number gives the size of before.
    private func takeTheTypedSize() {
        let number = typed.prefix { $0.isNumber || $0 == "." || $0 == "," }.replacingOccurrences(of: ",", with: ".")
        guard let wanted = Float(number) else {
            typed = Self.text(of: size)
            return
        }
        set(wanted)
    }

    // "14 pt", or "13.5 pt" for a size of the config with a half point.
    private static func text(of size: Float) -> String {
        let rounded = (size * 10).rounded() / 10
        return rounded == rounded.rounded() ? "\(Int(rounded)) pt" : "\(rounded) pt"
    }
}

// The arrows next to the text size. The upper half makes the text larger, the lower half smaller.
private struct SizeStepper: View {
    let larger: () -> Void
    let smaller: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Button(action: larger) {
                Color.clear
                    .contentShape(Rectangle())
            }
            Button(action: smaller) {
                Color.clear
                    .contentShape(Rectangle())
            }
        }
        .buttonStyle(.plain)
        .frame(width: 18, height: 26)
        .background {
            Icon(.chevronsUpDown, size: 12)
                .foregroundStyle(Palette.secondaryLabel)
        }
        .background(Palette.controlBackground, in: .rect(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Palette.controlBorder))
        .accessibilityRepresentation {
            Stepper("Text size", onIncrement: larger, onDecrement: smaller)
        }
    }
}
