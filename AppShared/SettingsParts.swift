#if canImport(AppKit)
import SwiftUI

// The parts of the settings windows of Haven and of Portal for the Mac. The designs of the two
// windows have the same tabs, labels and hints.

// The tab "Network" of Haven has the Apple symbol of the same tab in the Nexus app. The designs
// show an icon of Lucide in its place, because the design tool has no Apple symbols.
enum SettingsTabIcon {
    case lucide(ImageResource)
    case appleSymbol(String)
}

// One tab of the designs: an icon of 20 points above a label. The chosen tab is purple on a light
// purple fill.
struct SettingsTabButton: View {
    let title: String
    let icon: SettingsTabIcon
    let isSelected: Bool
    let choose: () -> Void

    var body: some View {
        Button(action: choose) {
            VStack(spacing: 3) {
                iconView
                Text(title)
                    .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
                    .frame(height: 13)
            }
            .foregroundStyle(isSelected ? Palette.accent : Palette.secondaryLabel)
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .background(isSelected ? Palette.selectedRow : .clear, in: .rect(cornerRadius: 8))
            .contentShape(.rect(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder private var iconView: some View {
        switch icon {
        case .lucide(let image):
            Icon(image, size: 20)
        // A Lucide icon leaves a margin in its box of 20 points. An Apple symbol fills its box.
        case .appleSymbol(let name):
            Image(systemName: name)
                .resizable()
                .scaledToFit()
                .frame(width: 17, height: 17)
                .frame(width: 20, height: 20)
                .accessibilityHidden(true)
        }
    }
}

// A row of a settings window: the label at the left and the controls below each other at the
// right.
struct SettingsField<Controls: View>: View {
    let label: String
    var labelOffset: CGFloat = 0
    @ViewBuilder let controls: Controls

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Text(label)
                .font(.system(size: 13))
                .padding(.top, labelOffset)
                .frame(width: 170, alignment: .leading)

            VStack(alignment: .leading, spacing: 8) {
                controls
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct FieldHint: View {
    let text: String
    var color: Color?
    // The hints of the settings of Haven have the line height of the designs. The drawings of the
    // settings of Portal give their hints the line height of the font.
    var hasTheDesignLineHeight: Bool

    init(_ text: String, color: Color? = nil, hasTheDesignLineHeight: Bool = true) {
        self.text = text
        self.color = color
        self.hasTheDesignLineHeight = hasTheDesignLineHeight
    }

    var body: some View {
        let hint = Text(text)
            .font(.system(size: 11))
            .foregroundStyle(color.map { AnyShapeStyle($0) } ?? AnyShapeStyle(.secondary))

        if hasTheDesignLineHeight {
            hint
                .designLineHeight()
                .fixedSize(horizontal: false, vertical: true)
        } else {
            hint
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
#endif
