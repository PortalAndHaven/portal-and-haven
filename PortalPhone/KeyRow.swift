import HavenClient
import SwiftUI
import UIKit

// The row of keys above the keyboard, as in the approved design. The keys share the width of the
// row. When they do not all fit, the row scrolls and the key that hides the keyboard stays at
// the right. On the iPad the row is in the center with keys of at most 76 points (decision of
// 2026-12-05). The keyboard of the iPad has its own key that hides it, so the row has none.
struct KeyRow: View {
    static let height: CGFloat = ThisDevice.isAnIPad ? 52 : 50
    static let gap: CGFloat = ThisDevice.isAnIPad ? 8 : 6
    private static let narrowestKey: CGFloat = ThisDevice.isAnIPad ? 44 : 35
    private static let widestKey: CGFloat = ThisDevice.isAnIPad ? 76 : .infinity
    private static let hasAKeyThatHides = !ThisDevice.isAnIPad

    let keys: [RowKey]
    // The keys that stay on for the next key, such as ctrl.
    var active: Set<ReadyKey> = []
    // The row is dim while the session has no connection. Its keys then do nothing. Only the
    // key that hides the keyboard still works.
    var isDim = false
    // The room at the left and the right of the keys. On an iPhone on its side, the keys start
    // where the keys of the keyboard start.
    var sidePadding = Self.gap
    // The preview in the settings is narrower than the row above the keyboard. It scrolls
    // when that row scrolls, not when its own keys are too narrow. Nil for the row itself.
    var scrolls: Bool?
    var press: (RowKey) -> Void = { _ in }
    // The key "Add image" opens a menu. The other keys work at once.
    var addImage: (ImageSource) -> Void = { _ in }
    var hide: () -> Void = {}

    // The width of each key when the keys and the key that hides the keyboard share the row.
    private static func sharedWidth(of keys: Int, in width: CGFloat, sidePadding: CGFloat) -> CGFloat {
        let all = max(keys + (hasAKeyThatHides ? 1 : 0), 1)
        let room = width - 2 * sidePadding - gap * CGFloat(all - 1)
        return min(room / CGFloat(all), widestKey)
    }

    // False when the row must scroll, because a key would be too narrow.
    static func fits(_ keys: Int, in width: CGFloat, sidePadding: CGFloat = gap) -> Bool {
        sharedWidth(of: keys, in: width, sidePadding: sidePadding) >= narrowestKey
    }

    var body: some View {
        GeometryReader { area in
            let sharedWidth = Self.sharedWidth(of: keys.count, in: area.size.width, sidePadding: sidePadding)
            let fits = scrolls.map { !$0 } ?? Self.fits(keys.count, in: area.size.width, sidePadding: sidePadding)

            HStack(spacing: Self.gap) {
                if fits {
                    caps(width: sharedWidth)
                } else {
                    ScrollView(.horizontal) {
                        HStack(spacing: Self.gap) {
                            caps(width: Self.narrowestKey)
                        }
                    }
                    .scrollIndicators(.hidden)
                }
                if Self.hasAKeyThatHides {
                    KeyCap(isActive: false, repeats: false, action: hide) {
                        VStack(spacing: -1) {
                            Icon(.keyboard, size: 17)
                            Icon(.chevronDown, size: 11)
                        }
                    }
                    .frame(width: fits ? sharedWidth : Self.narrowestKey)
                    .accessibilityLabel("Hide the keyboard")
                }
            }
            .padding(.horizontal, sidePadding)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(height: Self.height)
        .background(Palette.keyboardBackground)
        .opacity(isDim ? 0.4 : 1)
    }

    private func caps(width: CGFloat) -> some View {
        ForEach(keys) { key in
            Group {
                if key == .ready(.addImage) {
                    Menu {
                        AddImageItems(choose: addImage)
                    } label: {
                        KeyLabel(key: key)
                            .keyLook()
                    }
                    .buttonStyle(.plain)
                } else {
                    KeyCap(isActive: isActive(key), repeats: key.repeats, action: { press(key) }) {
                        KeyLabel(key: key)
                            // The narrowest key keeps the full size of "⇧tab".
                            .padding(.horizontal, 1)
                    }
                }
            }
            .frame(width: width)
            .accessibilityLabel(key.spokenName)
        }
        .allowsHitTesting(!isDim)
    }

    private func isActive(_ key: RowKey) -> Bool {
        guard case .ready(let ready) = key else {
            return false
        }
        return active.contains(ready)
    }
}

// The text or the icon of a key. The settings show the same label in their list.
struct KeyLabel: View {
    private let text: String?
    private let icon: ImageResource?

    init(key: RowKey) {
        switch key {
        case .ready(let ready): self.init(text: ready.label, icon: ready.icon)
        case .own(let own): self.init(face: own.face)
        }
    }

    init(face: KeyFace) {
        switch face {
        case .text(let text): self.init(text: text, icon: nil)
        case .icon(let icon): self.init(text: nil, icon: icon.image)
        }
    }

    private init(text: String?, icon: ImageResource?) {
        self.text = text
        self.icon = icon
    }

    var body: some View {
        if let text {
            Text(text)
                .font(.system(size: 13, weight: .medium, design: .monospaced))
                .lineLimit(1)
                // A long combination or a word of the user can be wider than its key.
                .minimumScaleFactor(0.4)
        } else if let icon {
            Icon(icon, size: 17)
        }
    }
}

extension ReadyKey {
    fileprivate var icon: ImageResource? {
        switch self {
        case .textSize: .aLargeSmall
        case .addImage: .imagePlus
        default: nil
        }
    }
}

extension KeyIcon {
    var image: ImageResource {
        switch self {
        case .arrowLeftToLine: .arrowLeftToLine
        case .arrowRightToLine: .arrowRightToLine
        case .cornerDownLeft: .cornerDownLeft
        case .delete: .delete
        case .square: .square
        case .octagonX: .octagonX
        case .play: .play
        case .pause: .pause
        case .undo: .undo2
        case .redo: .redo2
        case .copy: .copy
        case .clipboard: .clipboard
        case .eraser: .eraser
        case .trash: .trash2
        case .check: .check
        case .x: .x
        case .chevronsUp: .chevronsUp
        case .chevronsDown: .chevronsDown
        case .search: .search
        case .history: .history
        case .zap: .zap
        case .star: .star
        case .list: .list
        case .sparkles: .sparkles
        }
    }
}

// A key in the settings, which shows only its look.
struct KeyPicture<Label: View>: View {
    var height: CGFloat = 38
    var isActive = false
    @ViewBuilder let label: Label

    var body: some View {
        // The stack gives a key without a label a look too.
        ZStack {
            label
        }
        .padding(.horizontal, 4)
        .keyLook(isActive: isActive, height: height)
        .frame(width: 54)
    }
}

extension View {
    fileprivate func keyLook(isActive: Bool = false, height: CGFloat = 38) -> some View {
        foregroundStyle(isActive ? Color.white : Palette.label)
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .background(isActive ? Palette.primaryButton : Palette.keyBackground, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Palette.controlBorder))
            .contentShape(Rectangle())
    }
}

// One key. It works at the moment that the finger comes down, as a key of the keyboard does.
private struct KeyCap<Label: View>: View {
    private static var firstRepeat: Duration { .milliseconds(400) }
    private static var nextRepeat: Duration { .milliseconds(70) }

    let isActive: Bool
    let repeats: Bool
    let action: () -> Void
    @ViewBuilder let label: Label

    @State private var isPressed = false
    @State private var repeating: Task<Void, Never>?

    var body: some View {
        label
            .keyLook(isActive: isActive)
            .opacity(isPressed ? 0.5 : 1)
            .onLongPressGesture(minimumDuration: .infinity, maximumDistance: 30, perform: {}, onPressingChanged: pressing)
            .onDisappear {
                repeating?.cancel()
            }
            .accessibilityElement()
            .accessibilityAddTraits(.isButton)
            .accessibilityAction(.default, action)
    }

    private func pressing(_ isDown: Bool) {
        isPressed = isDown
        repeating?.cancel()
        repeating = nil
        guard isDown else {
            return
        }
        press()
        guard repeats else {
            return
        }
        repeating = Task {
            try? await Task.sleep(for: Self.firstRepeat)
            while !Task.isCancelled {
                press()
                try? await Task.sleep(for: Self.nextRepeat)
            }
        }
    }

    private func press() {
        UIDevice.current.playInputClick()
        action()
    }
}
