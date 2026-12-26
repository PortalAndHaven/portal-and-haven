import HavenClient
import SwiftUI

// What the sheet of a key is for.
enum OwnKeyRequest: Identifiable {
    case new
    case edit(OwnKey)

    var id: String {
        switch self {
        case .new: "new"
        case .edit(let key): key.id.uuidString
        }
    }

    var key: OwnKey? {
        switch self {
        case .new: nil
        case .edit(let key): key
        }
    }
}

// The sheets "New key" and "Edit key": the combination that the key presses, and what the key
// shows. The row of keys changes only after "Add", "Done" or "Delete key".
struct OwnKeySheet: View {
    private enum Part: Hashable {
        case pressedKey
        case icon
    }

    @Environment(PhoneSettings.self) private var settings
    @Environment(\.dismiss) private var dismiss

    // Nil for a new key.
    private let storedKey: OwnKey?
    @State private var draft: OwnKeyDraft
    @State private var part: Part?
    @FocusState private var wordHasFocus: Bool

    init(request: OwnKeyRequest) {
        storedKey = request.key
        _draft = State(initialValue: OwnKeyDraft(request.key))
    }

    var body: some View {
        let canSave = draft.key != nil

        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    preview
                    combination
                    face
                    if let storedKey {
                        DeleteButton(title: "Delete key") {
                            withAnimation {
                                settings.keys.delete(storedKey)
                            }
                            dismiss()
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 24)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Palette.listBackground)
            .navigationTitle(storedKey == nil ? "New key" : "Edit key")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(storedKey == nil ? "Add" : "Done", action: save)
                        .disabled(!canSave)
                        // The text colors of the design take the faded look from a button that is off.
                        .foregroundStyle(canSave ? Palette.label : Palette.tertiaryLabel)
                }
            }
            .navigationDestination(item: $part) { part in
                switch part {
                case .pressedKey:
                    PressedKeyScreen(pressed: $draft.pressed, name: draft.pressedName)
                case .icon:
                    IconScreen(options: KeyIcon.allCases, chosen: draft.icon, image: \.image, name: \.name) { icon in
                        draft.icon = icon
                    }
                }
            }
        }
        .tint(Palette.accent)
        .designTextColors()
        .sheetSize(onTheIPad: CGSize(width: 540, height: 800))
    }

    // The key at the size of the row above the keyboard. The rows below it say the same in words.
    private var preview: some View {
        KeyPicture {
            if let face = draft.face {
                KeyLabel(face: face)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 62)
        .background(Palette.keyboardBackground, in: RoundedRectangle(cornerRadius: 12))
        .accessibilityHidden(true)
    }

    @ViewBuilder private var combination: some View {
        GroupLabel(text: "KEY COMBINATION")
        ListCard(radius: 14) {
            ValueRow(label: "Hold", height: 50, gap: 6) {
                ForEach(HeldKey.allCases, id: \.self, content: button)
            }
            RowSeparator()
            Button {
                part = .pressedKey
            } label: {
                ValueRow(label: "Press", gap: 12) {
                    Text(draft.pressedName ?? "Choose a key")
                        .font(.system(size: 16))
                        .foregroundStyle(draft.pressedName == nil ? Palette.tertiaryLabel : Palette.secondaryLabel)
                        .lineLimit(1)
                    Icon(.chevronRight, size: 15)
                        .foregroundStyle(Palette.tertiaryLabel)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        if let character = draft.characterThatCannotBeHeld {
            GroupHint(text: "You can't use \(character) with ctrl, alt or shift. Choose a different key or turn them off.", color: Palette.warningText)
        } else {
            GroupHint(text: "For example, hold ctrl and press A to go to the start of the line.")
        }
    }

    private func button(for key: HeldKey) -> some View {
        let isOn = draft.held.contains(key)

        return Button {
            draft.held.formSymmetricDifference([key])
        } label: {
            KeyPicture(height: 32, isActive: isOn) {
                Text(key.label)
                    .font(.system(size: 13, weight: .medium, design: .monospaced))
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Hold \(key.name)")
        .accessibilityAddTraits(isOn ? [.isToggle, .isSelected] : .isToggle)
    }

    @ViewBuilder private var face: some View {
        GroupLabel(text: "ON THE KEY")
        ListCard(radius: 14) {
            ValueRow(label: "Show", gap: 12) {
                PhoneSegments(name: "Show", options: OwnKeyDraft.Show.allCases.map(\.name), selection: showName, isLarge: false, fillsTheWidth: false)
            }
            if draft.show == .word {
                RowSeparator()
                ValueRow(label: "Word", gap: 12) {
                    TextField("Word", text: $draft.word, prompt: Text("Required").foregroundStyle(Palette.tertiaryLabel))
                        .font(.system(size: 16))
                        .foregroundStyle(wordHasFocus ? Palette.label : Palette.secondaryLabel)
                        .multilineTextAlignment(.trailing)
                        .focused($wordHasFocus)
                        .submitLabel(.done)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        // Without this, VoiceOver names the field by its placeholder.
                        .accessibilityLabel("Word")
                        .onChange(of: draft.word) { _, word in
                            draft.word = KeyWord.shortened(word)
                        }
                }
            }
            if draft.show == .icon {
                RowSeparator()
                IconRow(image: draft.icon.image, name: draft.icon.name) {
                    part = .icon
                }
            }
        }
        if draft.show == .word {
            GroupHint(text: "Use up to \(KeyWord.longest) characters.")
        }
    }

    private var showName: Binding<String> {
        Binding(
            get: { draft.show.name },
            set: { name in
                guard let show = OwnKeyDraft.Show.allCases.first(where: { $0.name == name }) else {
                    return
                }
                draft.show = show
                if show == .word, draft.word.isEmpty {
                    wordHasFocus = true
                }
            }
        )
    }

    private func save() {
        guard let key = draft.key else {
            return
        }
        withAnimation {
            settings.keys.save(key)
        }
        dismiss()
    }
}

// The screen "Choose a key" of the sheets above. A typed character and a tap on a key of the list
// choose the key and go back.
private struct PressedKeyScreen: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var pressed: PressedKey?
    @State private var typed: String
    @FocusState private var fieldHasFocus: Bool

    init(pressed: Binding<PressedKey?>, name: String?) {
        _pressed = pressed
        guard case .character = pressed.wrappedValue, let name else {
            _typed = State(initialValue: "")
            return
        }
        _typed = State(initialValue: name)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                TextField("Letter, number or symbol", text: $typed, prompt: Text("Type a letter, number or symbol").foregroundStyle(Palette.tertiaryLabel))
                    .font(.system(size: 16))
                    .foregroundStyle(Palette.label)
                    .focused($fieldHasFocus)
                    .submitLabel(.done)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .padding(.horizontal, 16)
                    .frame(height: 46)
                    .background(Palette.listCard, in: RoundedRectangle(cornerRadius: 14))
                    // The field is then empty, so the next character is the one that the user types.
                    .onChange(of: fieldHasFocus) {
                        if fieldHasFocus {
                            typed = ""
                        }
                    }
                    .onChange(of: typed) {
                        if fieldHasFocus, let key = PressedKey(typed: typed) {
                            choose(key)
                        }
                    }
                GroupLabel(text: "OTHER KEYS")
                ListCard(radius: 14) {
                    ForEach(NamedKey.allCases, id: \.self) { key in
                        if key != NamedKey.allCases.first {
                            RowSeparator()
                        }
                        row(of: key)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
        .background(Palette.listBackground)
        .navigationTitle("Choose a key")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func row(of key: NamedKey) -> some View {
        let isChosen = pressed == .named(key)

        return Button {
            choose(.named(key))
        } label: {
            ValueRow(label: key.name, gap: 12) {
                if isChosen {
                    Icon(.check, size: 18)
                        .foregroundStyle(Palette.accent)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }

    private func choose(_ key: PressedKey) {
        pressed = key
        dismiss()
    }
}
