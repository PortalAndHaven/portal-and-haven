import SwiftUI
import UIKit

// The row of keys above the keyboard, as in the approved design. The keys share the width of the
// row. When they do not all fit, the row scrolls and the key that hides the keyboard stays at
// the right.
struct KeyRow: View {
    static let height: CGFloat = 50
    private static let gap: CGFloat = 6
    private static let narrowestKey: CGFloat = 35
    private static let hideKeyInAScrollingRow: CGFloat = 37

    let keys: [RowKey]
    // The keys that stay on for the next key, such as ctrl.
    var active: Set<RowKey> = []
    // The keys are dim and do nothing while the session has no connection.
    var isDim = false
    var press: (RowKey) -> Void = { _ in }
    var hide: () -> Void = {}

    var body: some View {
        GeometryReader { area in
            let room = area.size.width - 2 * Self.gap
            let sharedWidth = (room - Self.gap * CGFloat(keys.count)) / CGFloat(keys.count + 1)
            let fits = sharedWidth >= Self.narrowestKey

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
                KeyCap(isActive: false, repeats: false, action: hide) {
                    VStack(spacing: -1) {
                        Image(systemName: "keyboard")
                            .font(.system(size: 13, weight: .medium))
                        Image(systemName: "chevron.down")
                            .font(.system(size: 8, weight: .bold))
                    }
                }
                .frame(width: fits ? sharedWidth : Self.hideKeyInAScrollingRow)
                .accessibilityLabel("Hide the keyboard")
            }
            .padding(Self.gap)
        }
        .frame(height: Self.height)
        .background(Palette.keyboardBackground)
    }

    private func caps(width: CGFloat) -> some View {
        ForEach(keys) { key in
            KeyCap(isActive: active.contains(key), repeats: key.repeats, action: { press(key) }) {
                KeyLabel(key: key)
            }
            .frame(width: width)
            .accessibilityLabel(key.name)
        }
        .opacity(isDim ? 0.4 : 1)
        .allowsHitTesting(!isDim)
    }
}

// The text or the symbol of a key. The settings show the same label in their list.
struct KeyLabel: View {
    let key: RowKey

    var body: some View {
        if let label = key.label {
            Text(label)
                .font(.system(size: 13, weight: .medium, design: .monospaced))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        } else if let symbol = key.symbol {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .medium))
        }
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
            .foregroundStyle(isActive ? Color.white : Color.primary)
            .frame(maxWidth: .infinity)
            .frame(height: 38)
            .background(isActive ? Palette.primaryButton : Palette.keyBackground, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Palette.controlBorder))
            .opacity(isPressed ? 0.5 : 1)
            .contentShape(Rectangle())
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
