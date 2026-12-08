import SwiftUI

// The tab Settings. Phase 2 has the settings of the terminal on this iPhone. The lock comes in
// the next step. The notifications come in phase 3.
struct SettingsScreen: View {
    private enum Screen: Hashable {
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
                        ValueRow(label: "Text size", height: 50) {
                            Text("\(settings.textSize) pt")
                                .font(.system(size: 16))
                                .foregroundStyle(.secondary)
                            Stepper("Text size", value: $settings.textSize, in: PhoneSettings.textSizes)
                                .labelsHidden()
                        }
                        RowSeparator()
                        NavigationLink(value: Screen.keys) {
                            ValueRow(label: "Keys above the keyboard") {
                                Text("\(settings.keys.count) \(settings.keys.count == 1 ? "key" : "keys")")
                                    .font(.system(size: 16))
                                    .foregroundStyle(.secondary)
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(.tertiary)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    GroupHint(text: "A pinch in a session changes the text size for a moment. These settings apply to this iPhone only.")
                        .padding(.horizontal, 4)
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 24)
            }
            .background(Palette.listBackground)
            .navigationTitle("Settings")
            .navigationDestination(for: Screen.self) { _ in
                KeyRowSettingsScreen()
            }
            #if DEBUG
            .task {
                if DebugLaunch.screen == "keys" {
                    path = [.keys]
                }
            }
            #endif
        }
    }
}

// The setting "Keys above the keyboard": which keys the row has, and their order.
struct KeyRowSettingsScreen: View {
    @Environment(PhoneSettings.self) private var settings

    var body: some View {
        @Bindable var settings = settings
        let more = settings.keysNotInTheRow

        List {
            Section {
                KeyRow(keys: settings.keys)
                    .allowsHitTesting(false)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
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
                GroupHint(text: "Drag a key to change the order. The keys share the width of the row. When they do not all fit, the row scrolls.")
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
                                Image(systemName: "plus.circle.fill")
                                    .font(.system(size: 20))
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

// One key in the list of the setting: its cap and its name.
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
        .contentShape(Rectangle())
    }
}
