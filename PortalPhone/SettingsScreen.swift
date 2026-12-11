import SwiftUI

// The tab Settings. Phase 2 has the settings of the terminal on this iPhone. The lock comes in
// the next step. The notifications come in phase 3.
struct SettingsScreen: View {
    private enum Screen: Hashable {
        case textSize
        case orientation
        case keys
    }

    @Environment(PhoneSettings.self) private var settings
    @State private var path: [Screen] = []

    var body: some View {
        @Bindable var settings = settings

        NavigationStack(path: $path) {
            ScrollView {
                VStack(spacing: 14) {
                    GroupLabel(text: "THIS IPHONE")
                    ListCard {
                        row("Text size", value: "\(settings.textSize) pt", opens: .textSize)
                        RowSeparator()
                        row("Screen orientation", value: settings.screenOrientation.name, opens: .orientation)
                        RowSeparator()
                        SwitchRow(label: "Hide the title bar in landscape", isOn: $settings.hidesTitleBarInLandscape)
                        RowSeparator()
                        row("Keys above the keyboard", value: "\(settings.keys.count) \(settings.keys.count == 1 ? "key" : "keys")", opens: .keys)
                    }
                    GroupHint(text: "In landscape, the title bar hides while the keyboard is open.")
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 24)
            }
            .background(Palette.listBackground)
            .navigationTitle("Settings")
            .navigationDestination(for: Screen.self) { screen in
                switch screen {
                case .textSize: TextSizeSettingsScreen()
                case .orientation: ScreenOrientationSettingsScreen()
                case .keys: KeyRowSettingsScreen()
                }
            }
            #if DEBUG
            .task {
                switch DebugLaunch.screen {
                case "text-size": path = [.textSize]
                case "orientation": path = [.orientation]
                case "keys": path = [.keys]
                default: break
                }
            }
            #endif
        }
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
    // Nil until the screen knows the width of the preview.
    @State private var previewWidth: CGFloat?

    private var rowScrolls: Bool {
        guard let previewWidth else {
            return false
        }
        return !KeyRow.fits(settings.keys.count, in: previewWidth)
    }

    var body: some View {
        @Bindable var settings = settings
        let more = settings.keysNotInTheRow

        List {
            Section {
                KeyRow(keys: settings.keys)
                    .allowsHitTesting(false)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .onGeometryChange(for: CGFloat.self) { preview in
                        preview.size.width
                    } action: { width in
                        previewWidth = width
                    }
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            } footer: {
                if rowScrolls {
                    GroupHint(text: "Not all keys fit, so the row scrolls.")
                }
            }

            Section {
                ForEach(settings.keys) { key in
                    KeyLine(key: key)
                }
                .onDelete { settings.keys.remove(atOffsets: $0) }
                .onMove { settings.keys.move(fromOffsets: $0, toOffset: $1) }
            } header: {
                GroupLabel(text: "KEYS IN THE ROW")
            } footer: {
                GroupHint(
                    text: rowScrolls
                        ? "Drag a key to change the order."
                        : "Drag a key to change the order. The keys share the width of the row."
                )
            }

            if !more.isEmpty {
                Section {
                    ForEach(more) { key in
                        Button {
                            withAnimation {
                                settings.keys.append(key)
                            }
                        } label: {
                            HStack(spacing: 12) {
                                Icon(.circlePlus, size: 20)
                                    .foregroundStyle(Palette.green)
                                KeyLine(key: key)
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Add \(key.name)")
                    }
                } header: {
                    GroupLabel(text: "MORE KEYS")
                } footer: {
                    GroupHint(text: "The key that hides the keyboard is always the last key. This setting applies to this iPhone only.")
                }
            }
        }
        .environment(\.editMode, .constant(.active))
        .scrollContentBackground(.hidden)
        .background(Palette.listBackground)
        .navigationTitle("Keys above the keyboard")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct KeyLine: View {
    let key: RowKey

    var body: some View {
        HStack(spacing: 12) {
            KeyLabel(key: key)
                .frame(width: 54, height: 30)
                .background(Palette.keyBackground, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Palette.controlBorder))
            Text(key.name)
                .font(.system(size: 16))
            Spacer()
        }
        // The row is in a list of iOS. So it names its text color itself.
        .foregroundStyle(Palette.label)
        .contentShape(Rectangle())
    }
}
