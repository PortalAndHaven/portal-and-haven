import HavenClient
import HavenLink
import SwiftUI
import UIKit

// The tab Settings: the settings of the terminal on this iPhone, the lock and the notifications.
struct SettingsScreen: View {
    private enum Screen: Hashable {
        case colorsAndFont(UUID)
        case textSize
        case orientation
        case keys
    }

    @Environment(PhoneModel.self) private var model
    @Environment(PhoneSettings.self) private var settings
    @Environment(PhoneNotifications.self) private var notifications
    @Environment(\.scenePhase) private var scenePhase
    @State private var path: [Screen] = []
    @State private var ownerCheck = OwnerCheck.ofThisIPhone
    // The position of the switch "Lock with Face ID" while iOS checks the owner. Nil at each
    // other time.
    @State private var lockSwitchDuringTheCheck: Bool?

    var body: some View {
        @Bindable var settings = settings

        NavigationStack(path: $path) {
            ScrollView {
                VStack(spacing: 14) {
                    colorsAndFont
                    GroupLabel(text: "THIS IPHONE")
                    ListCard {
                        row("Text size", value: "\(settings.textSize) pt", opens: .textSize)
                        RowSeparator()
                        row("Screen orientation", value: settings.screenOrientation.name, opens: .orientation)
                        RowSeparator()
                        SwitchRow(label: "Hide the title bar in landscape", isOn: $settings.hidesTitleBarInLandscape)
                        RowSeparator()
                        row("Keys above the keyboard", value: numberOfKeys, opens: .keys)
                        RowSeparator()
                        SwitchRow(label: "Lock with \(ownerCheck.name)", isOn: locksPortal)
                            .disabled(ownerCheck == .notPossible)
                    }
                    GroupHint(text: "In landscape, the title bar hides while the keyboard is open.")
                    if ownerCheck == .notPossible {
                        GroupHint(text: "To lock Portal, set a passcode on this iPhone first.")
                    }
                    notificationSettings
                    GroupLabel(text: "PRIVACY")
                    ListCard {
                        SwitchRow(label: "Send crash reports", isOn: $settings.sendsCrashReports)
                    }
                    GroupHint(text: "A crash report helps to fix a problem. It contains no text from your sessions.")
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 24)
            }
            .background(Palette.listBackground)
            .navigationTitle("Settings")
            .navigationDestination(for: Screen.self) { screen in
                switch screen {
                case .colorsAndFont(let haven): ColorsAndFontScreen(haven: haven)
                case .textSize: TextSizeSettingsScreen()
                case .orientation: ScreenOrientationSettingsScreen()
                case .keys: KeyRowSettingsScreen()
                }
            }
            // The user can set a passcode or Face ID in the settings of iOS and then come back.
            .onChange(of: scenePhase) {
                ownerCheck = .ofThisIPhone
            }
            #if DEBUG
            .task {
                switch DebugLaunch.screen {
                case "colors-and-font": path = model.havens.first.map { [.colorsAndFont($0.id)] } ?? []
                case "text-size": path = [.textSize]
                case "orientation": path = [.orientation]
                case "keys": path = [.keys]
                default: break
                }
            }
            #endif
        }
    }

    private var numberOfKeys: String {
        let count = settings.keys.inTheRow.count
        return "\(count) \(count == 1 ? "key" : "keys")"
    }

    // The group "Appearance" of the drawing "Settings · iPhone", or "Colors and font" with a row
    // for each Haven in "Settings · iPhone · Two Havens". Each Haven stores its own choice. Only
    // a Haven with a connection can change it, as in "Settings · iPhone · Haven offline" and
    // "· Two Havens · One offline".
    @ViewBuilder private var colorsAndFont: some View {
        let havens = model.havens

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
        NavigationLink(value: Screen.colorsAndFont(haven.id)) {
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
                    .background(Palette.listCard, in: RoundedRectangle(cornerRadius: 14))
            }
            .buttonStyle(.plain)
        } else if notifications.problem == .noAccount {
            GroupHint(
                text: "This iPhone isn't signed in to iCloud, so it won't get notifications. To fix this, sign in to iCloud in Settings.",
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

    private func row(_ label: String, value: String, opens screen: Screen) -> some View {
        NavigationLink(value: screen) {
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

// The screen of the row "Text size". The design has this group on the screen "Colors and font".
// The other groups of that screen come in a later phase.
struct TextSizeSettingsScreen: View {
    @Environment(PhoneSettings.self) private var settings

    var body: some View {
        @Bindable var settings = settings

        ScrollView {
            VStack(spacing: 14) {
                GroupLabel(text: "TEXT SIZE")
                ListCard {
                    ValueRow(label: "Text size", height: 50, gap: 12) {
                        Text("\(settings.textSize) pt")
                            .font(.system(size: 16))
                            .foregroundStyle(.secondary)
                        NumberStepper(name: "Text size", value: $settings.textSize, range: PhoneSettings.textSizes)
                    }
                }
                GroupHint(text: "This setting applies to this iPhone only.")
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
        .background(Palette.listBackground)
        .navigationTitle("Text size")
    }
}

struct ScreenOrientationSettingsScreen: View {
    @Environment(PhoneSettings.self) private var settings

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                ListCard {
                    ForEach(ScreenOrientation.allCases) { option in
                        if option != ScreenOrientation.allCases.first {
                            RowSeparator()
                        }
                        Button {
                            settings.screenOrientation = option
                        } label: {
                            ValueRow(label: option.name) {
                                if option == settings.screenOrientation {
                                    Icon(.check, size: 18)
                                        .foregroundStyle(Palette.accent)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(option == settings.screenOrientation ? .isSelected : [])
                    }
                }
                GroupHint(text: "This setting applies to this iPhone only.")
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
        .background(Palette.listBackground)
        .navigationTitle("Screen orientation")
    }
}

struct KeyRowSettingsScreen: View {
    @Environment(PhoneSettings.self) private var settings
    @Environment(\.sideSafeArea) private var sideSafeArea
    // The row above the keyboard is as wide as the screen. Nil until the screen knows its width.
    @State private var widthOfTheScreen: CGFloat?
    @State private var ownKey: OwnKeyRequest?

    private var rowScrolls: Bool {
        guard let widthOfTheScreen else {
            return false
        }
        return !KeyRow.fits(settings.keys.inTheRow.count, in: widthOfTheScreen, sidePadding: SideLayout.keyRowPadding(for: sideSafeArea))
    }

    // The screen is a list of iOS, because only a list has the drag control of iOS for the order
    // of the keys. Each row draws its own part of a card of the design.
    var body: some View {
        let keys = settings.keys.inTheRow
        let more = settings.keys.more

        List {
            Group {
                // The title is too long for the large title of iOS. The design has it here.
                Text("Keys above the keyboard")
                    .font(.system(size: 27, weight: .bold))
                    .foregroundStyle(Palette.label)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.top, 2)
                KeyRow(keys: keys, scrolls: rowScrolls)
                    .allowsHitTesting(false)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .padding(.top, Self.gap)
                if rowScrolls {
                    GroupHint(text: "Not all keys fit, so the row scrolls.")
                        .padding(.top, Self.gap)
                }
                GroupLabel(text: "KEYS IN THE ROW")
                    .padding(.vertical, Self.gap)
            }
            .rowOutsideACard()

            ForEach(keys) { key in
                HStack(spacing: KeyList.gap) {
                    KeyLine(key: key) {
                        Button {
                            withAnimation {
                                settings.keys.remove(key)
                            }
                        } label: {
                            KeyLineControl(icon: .circleMinus, color: Palette.red)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Remove \(key.spokenName)")
                    }
                    pencil(for: key)
                }
                .rowOfACard(isFirst: key == keys.first, isLast: key == keys.last)
            }
            .onMove { settings.keys.inTheRow.move(fromOffsets: $0, toOffset: $1) }

            GroupHint(
                text: rowScrolls
                    ? "Drag a key to change the order."
                    : "Drag a key to change the order. The keys share the width of the row."
            )
            .padding(.top, keys.isEmpty ? 0 : Self.gap)
            .rowOutsideACard()

            if !more.isEmpty {
                GroupLabel(text: "MORE KEYS")
                    .padding(.vertical, Self.gap)
                    .rowOutsideACard()

                ForEach(more) { key in
                    HStack(spacing: KeyList.gap) {
                        Button {
                            withAnimation {
                                settings.keys.add(key)
                            }
                        } label: {
                            KeyLine(key: key) {
                                KeyLineControl(icon: .circlePlus, color: Palette.green)
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Add \(key.spokenName)")
                        pencil(for: key)
                    }
                    .rowOfACard(isFirst: key == more.first, isLast: key == more.last)
                }
            }

            GroupHint(text: "The key that hides the keyboard is always the last key. This setting applies to this iPhone only.")
                .padding(.top, Self.gap)
                .padding(.bottom, 24)
                .rowOutsideACard()
        }
        .listStyle(.plain)
        .listRowSpacing(0)
        // The rows are as wide as the cards. So the drag control of iOS is inside the card.
        .contentMargins(.horizontal, KeyList.sidePadding, for: .scrollContent)
        .onGeometryChange(for: CGFloat.self) { list in
            list.size.width + list.safeAreaInsets.leading + list.safeAreaInsets.trailing
        } action: { width in
            widthOfTheScreen = width
        }
        .environment(\.defaultMinListRowHeight, 0)
        .environment(\.editMode, .constant(.active))
        .scrollContentBackground(.hidden)
        .background(Palette.listBackground)
        .navigationTitle("Keys above the keyboard")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(removing: .title)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    ownKey = .new
                } label: {
                    Label("New key", icon: .plus, size: 22)
                }
                .buttonStyle(.glassProminent)
                .tint(Palette.primaryButton)
            }
        }
        .sheet(item: $ownKey) { request in
            OwnKeySheet(request: request)
        }
    }

    // Only a key that the user made has one.
    @ViewBuilder private func pencil(for key: RowKey) -> some View {
        if let own = key.ownKey {
            Button {
                ownKey = .edit(own)
            } label: {
                KeyLineControl(icon: .pencil, size: 18, color: Palette.accent)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Edit \(key.spokenName)")
        }
    }

    private static let gap: CGFloat = 14
}

// The parts of the screen "Keys above the keyboard" in its list of iOS.
private enum KeyList {
    static let sidePadding: CGFloat = 16
    static let gap: CGFloat = 12
    static let rowHeight: CGFloat = 46
    static let cardRadius: CGFloat = 16
}

extension View {
    // A title, a label or a hint between the cards.
    fileprivate func rowOutsideACard() -> some View {
        listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
    }

    // One key in a card. The first and the last row have the round corners of the card. Each
    // row but the last has the line of the design below it.
    fileprivate func rowOfACard(isFirst: Bool, isLast: Bool) -> some View {
        frame(height: KeyList.rowHeight)
            .padding(.bottom, isLast ? 0 : 1)
            .listRowInsets(EdgeInsets(top: 0, leading: KeyList.sidePadding, bottom: 0, trailing: KeyList.sidePadding))
            .listRowSeparator(.hidden)
            .listRowBackground(
                UnevenRoundedRectangle(
                    topLeadingRadius: isFirst ? KeyList.cardRadius : 0,
                    bottomLeadingRadius: isLast ? KeyList.cardRadius : 0,
                    bottomTrailingRadius: isLast ? KeyList.cardRadius : 0,
                    topTrailingRadius: isFirst ? KeyList.cardRadius : 0
                )
                .fill(Palette.listCard)
                .overlay(alignment: .bottom) {
                    if !isLast {
                        RowSeparator(inset: KeyList.sidePadding)
                    }
                }
            )
    }
}

// An icon that the user can tap in the row of a key: the minus, the plus or the pencil.
private struct KeyLineControl: View {
    let icon: ImageResource
    var size: CGFloat = 20
    let color: Color

    var body: some View {
        Icon(icon, size: size)
            .foregroundStyle(color)
            // A finger needs more room than the points of the icon.
            .frame(width: size, height: KeyList.rowHeight)
            .padding(.horizontal, KeyList.gap)
            .contentShape(Rectangle())
            .padding(.horizontal, -KeyList.gap)
    }
}

private struct KeyLine<Control: View>: View {
    let key: RowKey
    @ViewBuilder let control: Control

    var body: some View {
        HStack(spacing: KeyList.gap) {
            control
            KeyPicture(height: 30) {
                KeyLabel(key: key)
            }
            Text(key.name)
                .font(.system(size: 16))
                // The name of a long combination, such as "Control, Alt, Shift and Page down".
                .lineLimit(2)
                .minimumScaleFactor(0.8)
            Spacer(minLength: 0)
        }
        // The row is in a list of iOS. So it names its text color itself.
        .foregroundStyle(Palette.label)
        .contentShape(Rectangle())
    }
}
