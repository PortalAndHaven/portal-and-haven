import HavenClient
import SwiftUI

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
                GroupHint(text: "This setting applies to this \(ThisDevice.name) only.")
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
                GroupHint(text: "This setting applies to this \(ThisDevice.name) only.")
                if ThisDevice.isAnIPad, settings.screenOrientation != .automatic {
                    GroupHint(text: "Hold your iPad in \(settings.screenOrientation.rawValue) once, and Portal stays that way. This works while Portal fills the screen.")
                }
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
    @Environment(\.settingsPageIsASheet) private var isASheet

    private var rowScrolls: Bool {
        // The sheet of the iPad is less wide than the row above the keyboard.
        let screen = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.screen.bounds.width }.first
        guard let widthOfTheScreen = isASheet ? screen : widthOfTheScreen else {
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
                if !isASheet {
                    Text("Keys above the keyboard")
                        .font(.system(size: 27, weight: .bold))
                        .foregroundStyle(Palette.label)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                        .padding(.top, 2)
                }
                KeyRow(keys: keys, scrolls: rowScrolls)
                    .allowsHitTesting(false)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .padding(.top, isASheet ? 0 : Self.gap)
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

            GroupHint(
                text: ThisDevice.isAnIPad
                    ? "This setting applies to this iPad only."
                    : "The key that hides the keyboard is always the last key. This setting applies to this iPhone only."
            )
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
        .toolbar(removing: isASheet ? nil : .title)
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
