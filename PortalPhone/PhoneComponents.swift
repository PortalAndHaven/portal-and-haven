import HavenClient
import HavenCore
import HavenLink
import SwiftUI
import UIKit

// The parts that the screens of Portal for the iPhone share. The sizes come from the approved
// designs.

extension EnvironmentValues {
    // Each iPhone on its side has a compact height. No iPhone has one when it is upright.
    var isOnItsSide: Bool {
        verticalSizeClass == .compact
    }

    // The safe area of iOS at the left and the right of the screen. It is 0 on an upright
    // iPhone. It is also 0 on an iPhone without round screen corners that is on its side.
    @Entry var sideSafeArea: CGFloat = 0
}

// The sizes of the designs for an iPhone on its side. Each one counts from the edge of the
// screen, not from the safe area of iOS. The designs show an iPhone with round screen corners.
// A screen without a safe area at its sides keeps the paddings of the upright screen.
enum SideLayout {
    static let terminalPadding: CGFloat = 50
    // The room above the terminal while the title bar hides.
    static let terminalTop: CGFloat = 6

    static func contentPadding(for sideSafeArea: CGFloat) -> CGFloat {
        sideSafeArea > 0 ? 62 : 16
    }

    static func keyRowPadding(for sideSafeArea: CGFloat) -> CGFloat {
        guard !ThisDevice.isAnIPad else {
            return 24
        }
        return sideSafeArea > 0 ? 66 : KeyRow.gap
    }
}

struct ListCard<Content: View>: View {
    @Environment(\.cardFill) private var cardFill
    @Environment(\.isNextToTheSidebar) private var isNextToTheSidebar
    var radius: CGFloat = 16
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) {
            content
        }
        .background(cardFill, in: RoundedRectangle(cornerRadius: isNextToTheSidebar ? 14 : radius))
    }
}

struct RowSeparator: View {
    var inset: CGFloat = 16

    var body: some View {
        Rectangle()
            .fill(Palette.separator)
            .frame(height: 1)
            .padding(.leading, inset)
    }
}

// The label above a group, in capitals.
struct GroupLabel: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(Palette.secondaryLabel)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct GroupHint: View {
    let text: String
    var color: Color = Palette.secondaryLabel

    var body: some View {
        Text(text)
            .font(.system(size: 13))
            .foregroundStyle(color)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
    }
}

extension View {
    // iOS draws the buttons of an alert in gray and takes the tint for their labels. The accent
    // color is hard to read there, most of all over the black terminal. So the alerts of a screen
    // go between these two: the screen keeps the accent color and the alerts get the text color.
    func accentBelowTheAlerts() -> some View {
        tint(Palette.accent)
    }

    func textColorInTheAlerts() -> some View {
        tint(Palette.label)
    }
}

extension Label where Title == Text, Icon == Image {
    // The label of an item in the menu after a long press on a row. iOS gives a template image there
    // the tint of the row, and the drawings have the icon in the color of the text.
    static func inTheMenuOfARow(_ title: LocalizedStringKey, icon: ImageResource, color: Color = Palette.label) -> Self {
        Label(title, icon: icon, size: 19, color: color)
    }
}

struct MainButton: View {
    let title: String
    var icon: ImageResource?
    var iconSize: CGFloat = 18
    // The size of the drawings for a screen of the iPad without the sidebar.
    var isLarge = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if let icon {
                    Icon(icon, size: iconSize)
                }
                Text(title)
                    .font(.system(size: isLarge ? 18 : 17, weight: .semibold))
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .frame(height: isLarge ? 54 : 52)
            .background(Palette.primaryButton, in: Capsule())
        }
        .buttonStyle(.plain)
    }
}

// The button below the text of a screen that has nothing to show, such as "No projects".
struct CapsuleButton: View {
    let title: String
    let icon: ImageResource
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Icon(icon, size: 18)
                Text(title)
                    .font(.system(size: 17, weight: .semibold))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 26)
            .frame(height: 50)
            .background(Palette.primaryButton, in: Capsule())
        }
        .buttonStyle(.plain)
        .opacity(isEnabled ? 1 : 0.4)
    }
}

struct NumberedSteps: View {
    let steps: [String]
    // The size of the drawings for a screen of the iPad without the sidebar.
    var isLarge = false

    var body: some View {
        VStack(alignment: .leading, spacing: isLarge ? 16 : 14) {
            ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                HStack(spacing: 12) {
                    Text("\(index + 1)")
                        .font(.system(size: isLarge ? 15 : 14, weight: .bold))
                        .foregroundStyle(Palette.accent)
                        .frame(width: isLarge ? 28 : 26, height: isLarge ? 28 : 26)
                        .background(Palette.selectedRow, in: Circle())
                    Text(step)
                        .font(.system(size: isLarge ? 17 : 16))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(isLarge ? 22 : 18)
        .background(Palette.listCard, in: RoundedRectangle(cornerRadius: isLarge ? 18 : 16))
    }
}

// Above the sessions of the demo, as in the drawings "Home · iPhone · Demo" and "Home · iPad · Demo".
struct DemoBanner: View {
    let close: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Icon(.info, size: 17)
                .foregroundStyle(Palette.accent)
            Text("This is a demo. Real sessions run on your Mac.")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Palette.label)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            Button("Close demo", action: close)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Palette.accent)
                .buttonStyle(.plain)
                // The touch area is larger than the text, and the text keeps its place.
                .padding(12)
                .contentShape(Rectangle())
                .padding(-12)
        }
        .padding(.vertical, 11)
        .padding(.horizontal, 14)
        .background(Palette.accentFill, in: RoundedRectangle(cornerRadius: 14))
    }
}

struct WarningBanner: View {
    let text: String
    var textSize: CGFloat = 14
    var iconSize: CGFloat = 17
    var radius: CGFloat = 14
    var verticalPadding: CGFloat = 11
    var horizontalPadding: CGFloat = 14
    // True for a banner above a terminal. Its color then goes to the left and the right edge
    // of the screen, as the terminal does on an iPhone on its side.
    var reachesTheSides = false
    // Nil for a banner without "Retry now".
    let retry: (() -> Void)?
    // Nil for a banner that the user cannot hide.
    var hide: (() -> Void)?

    var body: some View {
        Group {
            if let hide {
                // As in the drawing "Home · iPhone · Two Havens · One offline": the two buttons have
                // a line of their own, so a finger does not touch the wrong one.
                HStack(alignment: .top, spacing: 10) {
                    icon
                    VStack(alignment: .leading, spacing: 12) {
                        message
                        HStack(spacing: 32) {
                            if let retry {
                                button("Retry now", action: retry)
                            }
                            button("Hide", action: hide)
                        }
                    }
                }
                .padding(.vertical, 1)
            } else {
                HStack(spacing: 10) {
                    icon
                    message
                    if let retry {
                        button("Retry now", action: retry)
                    }
                }
            }
        }
        .padding(.vertical, verticalPadding)
        .padding(.horizontal, horizontalPadding)
        .background {
            RoundedRectangle(cornerRadius: radius)
                .fill(Palette.warningFill)
                .ignoresSafeArea(edges: reachesTheSides ? .horizontal : [])
        }
    }

    private var icon: some View {
        Icon(.wifiOff, size: iconSize)
            .foregroundStyle(Palette.warningText)
    }

    private var message: some View {
        Text(text)
            .font(.system(size: textSize, weight: .medium))
            .foregroundStyle(Palette.warningText)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func button(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .font(.system(size: textSize, weight: .semibold))
            .foregroundStyle(Palette.accent)
            .buttonStyle(.plain)
            // The touch area is larger than the text, and the text keeps its place.
            .padding(12)
            .contentShape(Rectangle())
            .padding(-12)
    }
}

// Content in the center of the screen. It scrolls when it does not fit, for example in landscape.
struct CenteredScroll<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        GeometryReader { area in
            ScrollView {
                content
                    .frame(maxWidth: 520)
                    .frame(maxWidth: .infinity, minHeight: area.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }
}

struct ValueRow<Trailing: View>: View {
    let label: String
    var height: CGFloat = 46
    var gap: CGFloat = 8
    @ViewBuilder let trailing: Trailing

    var body: some View {
        HStack(spacing: gap) {
            Text(label)
                .font(.system(size: 16))
                .frame(maxWidth: .infinity, alignment: .leading)
            trailing
        }
        .padding(.horizontal, 16)
        // A label of two lines must not touch the lines between the rows.
        .padding(.vertical, 8)
        .frame(minHeight: height)
    }
}

// The field "Haven" of the designs, for a sheet of a user with more than one Haven. Its menu is
// the menu of iOS. A Haven without a connection is in the menu. The user cannot choose it.
struct HavenField: View {
    @Environment(PhoneModel.self) private var model
    @Binding var haven: UUID

    private struct Option: Equatable, Identifiable {
        let id: UUID
        let name: String
        let isReachable: Bool
    }

    private var choice: MenuChoice<Option> {
        MenuChoice(
            options: model.ownHavens.map { Option(id: $0.id, name: $0.name, isReachable: model.portals[$0.id]?.isConnected == true) },
            chosen: haven
        )
    }

    var body: some View {
        Steady(for: choice) { choice in
            Menu {
                ForEach(choice.options) { option in
                    Toggle(isOn: isChosen(option.id)) {
                        Text(option.name)
                        if !option.isReachable {
                            Text("Not reachable")
                        }
                    }
                    .disabled(!option.isReachable)
                }
            } label: {
                HStack(spacing: 10) {
                    Icon(.monitor, size: 17)
                        .foregroundStyle(Palette.secondaryLabel)
                    Text("Haven")
                        .font(.system(size: 16))
                        .foregroundStyle(Palette.label)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text(choice.chosenOption?.name ?? "")
                        .font(.system(size: 16))
                        .foregroundStyle(Palette.secondaryLabel)
                        .lineLimit(1)
                    Icon(.chevronsUpDown, size: 14)
                        .foregroundStyle(Palette.tertiaryLabel)
                }
                .padding(.horizontal, 14)
                .frame(height: 46)
                .background(Palette.listCard, in: RoundedRectangle(cornerRadius: 12))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Haven")
            .accessibilityValue(choice.chosenOption?.name ?? "")
        }
    }

    private func isChosen(_ option: UUID) -> Binding<Bool> {
        Binding(
            get: { haven == option },
            set: { isOn in
                if isOn {
                    haven = option
                }
            }
        )
    }
}

// The header of a numbered step in a sheet, such as "1 Template".
struct StepHeader: View {
    let number: Int
    let title: String
    // The link at the right of the header, such as "Edit".
    var link: String?
    var open: () -> Void = {}

    var body: some View {
        HStack(spacing: 8) {
            Text("\(number)")
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(Palette.accent)
                .frame(width: 22, height: 22)
                .background(Palette.selectedRow, in: Circle())
            Text(title)
                .font(.system(size: 15, weight: .semibold))
                // The question of a template can be long. It then takes more lines.
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
            if let link {
                Button(link, action: open)
                    .font(.system(size: 15))
                    .foregroundStyle(Palette.accent)
                    .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 4)
    }
}

// The row of segments of the designs: the chosen segment is white on a gray bar.
struct PhoneSegments: View {
    // What the segments choose, for VoiceOver.
    let name: String
    let options: [String]
    @Binding var selection: String
    // The segments of a screen with only this choice are larger than those in a row of a list.
    var isLarge = true
    // False for segments that are as wide as their text.
    var fillsTheWidth = true

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.self) { option in
                let isChosen = option == selection
                Button {
                    selection = option
                } label: {
                    Text(option)
                        .font(.system(size: isLarge ? 15 : 13, weight: isChosen ? .semibold : .medium))
                        .foregroundStyle(Palette.label)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .padding(.horizontal, fillsTheWidth ? 4 : 12)
                        .frame(maxWidth: fillsTheWidth ? .infinity : nil)
                        .frame(height: isLarge ? 34 : 26)
                        .background(isChosen ? Palette.listCard : .clear, in: RoundedRectangle(cornerRadius: isLarge ? 8 : 7))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isChosen ? .isSelected : [])
            }
        }
        .padding(2)
        .background(Palette.neutralFill, in: RoundedRectangle(cornerRadius: isLarge ? 10 : 9))
        .fixedSize(horizontal: !fillsTheWidth, vertical: false)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(name)
    }
}

// "Text size" in the menu of a session and in the menu of a file.
struct TextSizeMenu: View {
    let canChange: (TextSizeStep) -> Bool
    let change: (TextSizeStep) -> Void

    var body: some View {
        Menu {
            item("Larger", icon: .aArrowUp, step: .larger)
            item("Smaller", icon: .aArrowDown, step: .smaller)
            item("Reset text size", icon: .rotateCcw, step: .reset)
        } label: {
            Label("Text size", icon: .aLargeSmall, size: 19)
        }
    }

    private func item(_ title: LocalizedStringKey, icon: ImageResource, step: TextSizeStep) -> some View {
        Button {
            change(step)
        } label: {
            Label(title, icon: icon, size: 19)
        }
        .disabled(!canChange(step))
    }
}

// The grid of icons for a template and for a key of the user. The chosen icon has the purple box.
// A tap chooses an icon and goes back.
struct IconScreen<Option: Hashable>: View {
    private static var columns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 0), count: 4)
    }

    @Environment(\.dismiss) private var dismiss
    let options: [Option]
    let chosen: Option
    let image: (Option) -> ImageResource
    let name: (Option) -> String
    let choose: (Option) -> Void

    var body: some View {
        ScrollView {
            LazyVGrid(columns: Self.columns, spacing: 8) {
                ForEach(options, id: \.self) { option in
                    let isChosen = option == chosen
                    Button {
                        choose(option)
                        dismiss()
                    } label: {
                        Icon(image(option), size: 24)
                            .foregroundStyle(isChosen ? Palette.accent : Palette.secondaryLabel)
                            .frame(width: 56, height: 56)
                            .background(isChosen ? Palette.selectedRow : .clear, in: RoundedRectangle(cornerRadius: 14))
                            .frame(maxWidth: .infinity)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(name(option))
                    .accessibilityAddTraits(isChosen ? .isSelected : [])
                }
            }
            .padding(12)
            .background(Palette.listCard, in: RoundedRectangle(cornerRadius: 14))
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
        .background(Palette.listBackground)
        .navigationTitle("Icon")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// The row "Icon" of a template and of a key of the user. It opens the grid of icons.
struct IconRow: View {
    let image: ImageResource
    let name: String
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            ValueRow(label: "Icon", gap: 12) {
                Icon(image, size: 16)
                    .foregroundStyle(Palette.accent)
                    .frame(width: 30, height: 30)
                    .background(Palette.selectedRow, in: RoundedRectangle(cornerRadius: 8))
                Icon(.chevronRight, size: 15)
                    .foregroundStyle(Palette.tertiaryLabel)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(name)
    }
}

// The red button at the end of a screen that deletes what the screen shows.
struct DeleteButton: View {
    let title: String
    let delete: () -> Void

    var body: some View {
        Button(action: delete) {
            Text(title)
                .font(.system(size: 16))
                .foregroundStyle(Palette.red)
                .frame(maxWidth: .infinity)
                .frame(height: 46)
                .background(Palette.listCard, in: RoundedRectangle(cornerRadius: 14))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// A row with a switch, as in the designs of the settings.
struct SwitchRow: View {
    let label: String
    // iOS dims a switch that the user cannot change, and not its label. The design of a row
    // that does nothing dims the two.
    var dimsTheLabel = false
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            Text(label)
                .font(.system(size: 16))
                .opacity(dimsTheLabel ? 0.4 : 1)
        }
        .tint(Palette.green)
        .padding(.horizontal, 16)
        .padding(.vertical, 7)
        .frame(minHeight: 46)
    }
}

// The stepper of the designs: a minus and a plus with a line between them.
struct NumberStepper: View {
    let name: String
    @Binding var value: Int
    let range: ClosedRange<Int>

    var body: some View {
        HStack(spacing: 0) {
            step(by: -1, icon: .minus)
            Rectangle()
                .fill(Palette.separator)
                .frame(width: 1, height: 18)
            step(by: 1, icon: .plus)
        }
        .background(Palette.neutralFill, in: RoundedRectangle(cornerRadius: 8))
        .accessibilityElement()
        .accessibilityLabel(name)
        .accessibilityValue("\(value)")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: change(by: 1)
            case .decrement: change(by: -1)
            @unknown default: break
            }
        }
    }

    private func step(by amount: Int, icon: ImageResource) -> some View {
        Button {
            change(by: amount)
        } label: {
            Icon(icon, size: 16)
                .frame(width: 44, height: 32)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!range.contains(value + amount))
    }

    private func change(by amount: Int) {
        guard range.contains(value + amount) else {
            return
        }
        value += amount
    }
}

// The colors of the designs that only Portal for the iPhone uses.
enum PhonePalette {
    // `$glass`: the fill of a round button that lies over other content.
    static let glass = color(light: 0xFFFFFF, dark: 0x3A3742, alpha: 0.8)

    // SwiftUI can ask a color for its value on a thread of its own. So this function and its
    // closure belong to no actor, as in `Palette`.
    private nonisolated static func color(light: UInt32, dark: UInt32, alpha: Double) -> Color {
        Color(uiColor: UIColor { traits in
            let hex = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(
                red: CGFloat((hex >> 16) & 0xFF) / 255,
                green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255,
                alpha: alpha
            )
        })
    }
}

// The icon of Portal or of Haven with round corners, as on the home screen of the iPhone.
struct AppIconImage: View {
    let name: String
    let size: CGFloat

    var body: some View {
        Image(name)
            .resizable()
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: size * 0.225, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: size * 0.225, style: .continuous).strokeBorder(Palette.separator))
            .accessibilityHidden(true)
    }
}

// The texts for the most probable reason that the iPhone cannot reach a Haven. The first text of
// each kind is the text of the designs.
//
// The iPhone cannot be sure about two reasons. A VPN that is on can be a VPN to a different
// place. A network with the address range of the Haven can be a different network with the
// same range. So those two texts also name the other cause.
extension ReachProblem {
    // The status of the Haven in the list of Havens. Each text fits on one line of the row.
    var status: String {
        switch self {
        case .vpnOff: "Not reachable · your VPN is off"
        case .vpnOn: "Not reachable · no answer over VPN"
        case .sameRange: "Not reachable · Mac doesn't answer"
        case .noNetwork: "Not reachable · no network"
        }
    }

    func text(for haven: String) -> String {
        switch self {
        case .vpnOff: "Your VPN is off. Turn on your VPN to reach \(haven) from outside your home."
        case .vpnOn: "Your VPN is on, but \(haven) doesn't answer. Check that the Mac is on and that this VPN connects to your home network."
        case .sameRange: "\(haven) doesn't answer on this network. Check that the Mac is on. Away from home? Turn on your VPN."
        case .noNetwork: "This \(ThisDevice.name) has no network connection. Turn on Wi-Fi or mobile data."
        }
    }
}

// The texts for a Haven that has no connection now.
extension PortalModel {
    // True when the Mac at the address of the Haven closed the connection without an answer.
    // Haven does this for an iPhone that the user removed at the Mac. A different Mac at the
    // same address does it too. So this is no proof that somebody removed the iPhone.
    var isNotAccepted: Bool {
        refusal == DeviceRouteError.notAccepted.description
    }

    // Why Portal has no connection, for a banner. A Haven that refuses this iPhone gives its
    // reason, for example after the user removed the iPhone at the Mac.
    func offlineText(for haven: String) -> String {
        refusal ?? "\(haven) is offline. \(retryText)"
    }

    // The same banner on the screen of a session, where the user saw the connection go away.
    var lostConnectionText: String {
        refusal ?? "Lost the connection to \(havenName). \(retryText)"
    }

    private var retryText: String {
        triesSoon ? "Trying again…" : "Trying again every \(PhoneModel.retrySeconds) seconds."
    }

    // The action of "Retry now". Nil for a Haven that refuses this iPhone. A new try changes
    // nothing there. Haven also blocks an address after too many tries that it does not accept.
    var retry: (() -> Void)? {
        guard refusal == nil else {
            return nil
        }
        return { [connection] in connection.retryNow() }
    }
}
