import HavenClient
import HavenLink
import SwiftUI
import UIKit

// A screen that a row of the settings opens.
enum SettingsPage: Hashable, Identifiable {
    case colorsAndFont(UUID)
    case textSize
    case orientation
    case keys

    var id: Self { self }

    @ViewBuilder var screen: some View {
        switch self {
        case .colorsAndFont(let haven): ColorsAndFontScreen(haven: haven)
        case .textSize: TextSizeSettingsScreen()
        case .orientation: ScreenOrientationSettingsScreen()
        case .keys: KeyRowSettingsScreen()
        }
    }

    #if DEBUG
    static func ofTheLaunchArguments(in model: PhoneModel) -> SettingsPage? {
        switch DebugLaunch.screen {
        case "colors-and-font": model.havens.first.map { .colorsAndFont($0.id) }
        case "text-size": .textSize
        case "orientation": .orientation
        case "keys": .keys
        default: nil
        }
    }
    #endif
}

// The tab Settings: the settings of the terminal on this iPhone, the lock and the notifications.
struct SettingsScreen: View {
    #if DEBUG
    @Environment(PhoneModel.self) private var model
    #endif
    @State private var path: [SettingsPage] = []

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(spacing: 14) {
                    TerminalSettings { path.append($0) }
                    OtherSettings()
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 24)
            }
            .background(Palette.listBackground)
            .navigationTitle("Settings")
            .navigationDestination(for: SettingsPage.self) { $0.screen }
            #if DEBUG
            .task {
                path = SettingsPage.ofTheLaunchArguments(in: model).map { [$0] } ?? []
            }
            #endif
        }
    }
}

// The groups "Appearance" and "This iPhone".
struct TerminalSettings: View {
    @Environment(PhoneModel.self) private var model
    @Environment(PhoneSettings.self) private var settings
    @Environment(\.scenePhase) private var scenePhase
    let open: (SettingsPage) -> Void
    @State private var ownerCheck = OwnerCheck.ofThisIPhone
    // The position of the switch "Lock with Face ID" while iOS checks the owner. Nil at each
    // other time.
    @State private var lockSwitchDuringTheCheck: Bool?

    var body: some View {
        @Bindable var settings = settings

        VStack(spacing: 14) {
            colorsAndFont
            GroupLabel(text: "THIS \(ThisDevice.name.uppercased())")
            ListCard {
                row("Text size", value: "\(settings.textSize) pt", opens: .textSize)
                RowSeparator()
                row("Screen orientation", value: settings.screenOrientation.name, opens: .orientation)
                RowSeparator()
                SwitchRow(label: "Keep the screen on", isOn: $settings.keepsScreenOn)
                RowSeparator()
                // The iPad has room for the title bar at each time.
                if !ThisDevice.isAnIPad {
                    SwitchRow(label: "Hide the title bar in landscape", isOn: $settings.hidesTitleBarInLandscape)
                    RowSeparator()
                }
                row("Keys above the keyboard", value: numberOfKeys, opens: .keys)
                RowSeparator()
                SwitchRow(label: "Lock with \(ownerCheck.name)", isOn: locksPortal)
                    .disabled(ownerCheck == .notPossible)
            }
            GroupHint(text: screenHint)
            if ownerCheck == .notPossible {
                GroupHint(text: "To lock Portal, set a passcode on this \(ThisDevice.name) first.")
            }
        }
        // The user can set a passcode or Face ID in the settings of iOS and then come back.
        .onChange(of: scenePhase) {
            ownerCheck = .ofThisIPhone
        }
    }

    private var screenHint: String {
        let staysOn = "The screen stays on while you look at a running session."
        return ThisDevice.isAnIPad ? staysOn : "\(staysOn) In landscape, the title bar hides while the keyboard is open."
    }

    private var numberOfKeys: String {
        let count = settings.keys.inTheRow.count
        return "\(count) \(count == 1 ? "key" : "keys")"
    }

    // The group "Appearance" of the drawing "Settings · iPhone", or "Colors and font" with a row
    // for each Haven in "Settings · iPhone · Two Havens". Each Haven stores its own choice. Only
    // a Haven with a connection can change it, as in "Settings · iPhone · Haven offline" and
    // "· Two Havens · One offline". A Haven of a different person has no such setting for this user.
    @ViewBuilder private var colorsAndFont: some View {
        let havens = model.ownHavens

        if havens.count == 1, let haven = havens.first {
            let isOffline = isOffline(haven)

            GroupLabel(text: "APPEARANCE")
            ListCard {
                row("Colors and font", value: choice(of: haven).name, opens: .colorsAndFont(haven.id))
                    .opacity(isOffline ? 0.45 : 1)
                    .disabled(isOffline)
            }
            if isOffline {
                GroupHint(text: "\(haven.name) is offline, so this setting can't be changed right now.", color: Palette.warningText)
            } else {
                GroupHint(text: "\(haven.name) stores this setting. It is the same on each device.")
            }
        } else if havens.count > 1 {
            let offline = havens.filter(isOffline)

            GroupLabel(text: "COLORS AND FONT")
            ListCard {
                ForEach(havens) { haven in
                    if haven.id != havens.first?.id {
                        RowSeparator()
                    }
                    havenRow(haven, isOffline: isOffline(haven))
                }
            }
            GroupHint(text: "Each Haven stores this setting. It is the same on each device that uses the Haven.")
            ForEach(offline) { haven in
                GroupHint(text: "\(haven.name) is offline, so its setting can't be changed right now.", color: Palette.warningText)
            }
        }
    }

    private func havenRow(_ haven: PairedHaven, isOffline: Bool) -> some View {
        Button {
            open(.colorsAndFont(haven.id))
        } label: {
            HStack(spacing: 10) {
                Icon(haven.icon, size: 18)
                    .foregroundStyle(isOffline ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.secondary))
                ValueRow(label: haven.name) {
                    Text(isOffline ? "Offline" : choice(of: haven).name)
                        .font(.system(size: 16))
                        .foregroundStyle(isOffline ? AnyShapeStyle(Palette.warningText) : AnyShapeStyle(.secondary))
                    Icon(.chevronRight, size: 16)
                        .foregroundStyle(.tertiary)
                }
                .foregroundStyle(isOffline ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.primary))
                .padding(.leading, -16)
            }
            .padding(.leading, 16)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isOffline)
    }

    private func choice(of haven: PairedHaven) -> ColorsAndFont {
        model.portals[haven.id]?.colorsAndFont ?? .fromHaven
    }

    private func isOffline(_ haven: PairedHaven) -> Bool {
        model.portals[haven.id]?.isOffline == true
    }

    // The setting changes only after iOS checked the owner. Without this, a person who holds the
    // open iPhone of the owner could turn the lock off. The switch shows the new position
    // during the check. It goes back after a no.
    private var locksPortal: Binding<Bool> {
        Binding(
            get: { lockSwitchDuringTheCheck ?? (settings.locksPortal && ownerCheck != .notPossible) },
            set: { locks in
                guard lockSwitchDuringTheCheck == nil else {
                    return
                }
                lockSwitchDuringTheCheck = locks
                Task {
                    let reason = locks ? "Turn on the lock for Portal." : "Turn off the lock for Portal."
                    if await OwnerCheck.ask(reason) == .confirmed {
                        settings.locksPortal = locks
                    }
                    lockSwitchDuringTheCheck = nil
                }
            }
        )
    }

    private func row(_ label: String, value: String, opens page: SettingsPage) -> some View {
        Button {
            open(page)
        } label: {
            ValueRow(label: label) {
                Text(value)
                    .font(.system(size: 16))
                    .foregroundStyle(.secondary)
                Icon(.chevronRight, size: 16)
                    .foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// The groups "Notifications" and "Privacy".
struct OtherSettings: View {
    private static let privacyPage = URL(string: "https://github.com/PortalAndHaven/portal-and-haven/blob/main/docs/privacy.md")

    @Environment(\.openURL) private var openURL
    @Environment(PhoneSettings.self) private var settings
    @Environment(PhoneNotifications.self) private var notifications
    @Environment(\.cardFill) private var cardFill

    var body: some View {
        @Bindable var settings = settings

        VStack(spacing: 14) {
            notificationSettings
            GroupLabel(text: "PRIVACY")
            ListCard {
                SwitchRow(label: "Send crash reports", isOn: $settings.sendsCrashReports)
                RowSeparator()
                privacyPolicy
            }
            GroupHint(text: "A crash report helps to fix a problem. It contains no text from your sessions.")
        }
    }

    private var privacyPolicy: some View {
        Button {
            if let page = Self.privacyPage {
                openURL(page)
            }
        } label: {
            ValueRow(label: "Privacy policy") {
                Icon(.externalLink, size: 16)
                    .foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityRemoveTraits(.isButton)
        .accessibilityAddTraits(.isLink)
    }

    // The first two switches show the subscriptions of the iCloud account. The third one is a
    // choice for this iPhone: a notification then starts its second line with the name of the
    // Haven. Without the permission of iOS no notification can show, so the switches then do
    // nothing.
    @ViewBuilder private var notificationSettings: some View {
        let isRefused = notifications.permission == .refused

        GroupLabel(text: "NOTIFICATIONS")
        ListCard {
            SwitchRow(label: "A session needs input", dimsTheLabel: isRefused, isOn: wish(for: .needsInput))
            RowSeparator()
            SwitchRow(label: "A session is done", dimsTheLabel: isRefused, isOn: wish(for: .done))
            RowSeparator()
            SwitchRow(label: "Show the Haven's name", dimsTheLabel: isRefused, isOn: namesTheHaven)
        }
        .disabled(isRefused || notifications.changing != nil)
        if isRefused {
            GroupHint(text: "To get these notifications, allow them for Portal in Settings > Notifications.")
            Button {
                if let link = URL(string: UIApplication.openNotificationSettingsURLString) {
                    UIApplication.shared.open(link)
                }
            } label: {
                Text("Open Notification Settings")
                    .font(.system(size: 16))
                    .foregroundStyle(Palette.accent)
                    .frame(maxWidth: .infinity)
                    .frame(height: 46)
                    .background(cardFill, in: RoundedRectangle(cornerRadius: 14))
            }
            .buttonStyle(.plain)
        } else if notifications.problem == .noAccount {
            GroupHint(
                text: "This \(ThisDevice.name) isn't signed in to iCloud, so it won't get notifications. To fix this, sign in to iCloud in Settings.",
                color: Palette.warningText
            )
        } else if notifications.problem == .notReached {
            GroupHint(text: "Couldn't reach iCloud, so this setting didn't change. You can try again in a moment.", color: Palette.warningText)
        }
    }

    private func wish(for kind: SessionNote.Kind) -> Binding<Bool> {
        Binding(get: { notifications.wishes[kind] }, set: { notifications.set(kind, to: $0) })
    }

    private var namesTheHaven: Binding<Bool> {
        Binding(get: { notifications.namesTheHaven }, set: { notifications.namesTheHaven = $0 })
    }
}
