import Foundation

// The keys that Portal for the iPhone has ready for the row above the keyboard. The raw value is in
// the settings of the iPhone, so it must not change. The order is the order of "More keys".
public enum ReadyKey: String, CaseIterable, Sendable {
    case escape
    case tab
    case control
    case left
    case up
    case down
    case right
    case shiftTab = "shift_tab"
    case alt
    case shiftEnter = "shift_enter"
    case pipe
    case tilde
    case slash
    case hyphen
    case textSize = "text_size"
    case addImage = "add_image"

    // The keys of a new install, in the order of the approved design.
    public static let standard: [ReadyKey] = [.escape, .tab, .control, .left, .up, .down, .right, .shiftTab]
    // The keyboard of the iPad has a tab key of its own, and its row has room for more keys.
    public static let standardOnTheIPad: [ReadyKey] = [.escape, .control, .alt, .shiftTab, .left, .up, .down, .right, .pipe, .tilde, .slash]

    // The text on the key. Nil for a key that shows an icon.
    public var label: String? {
        switch self {
        case .escape: "esc"
        case .tab: "tab"
        case .control: "ctrl"
        case .alt: "alt"
        case .left: "←"
        case .up: "↑"
        case .down: "↓"
        case .right: "→"
        case .shiftTab: "⇧tab"
        case .shiftEnter: "⇧⏎"
        case .pipe: "|"
        case .tilde: "~"
        case .slash: "/"
        case .hyphen: "-"
        case .textSize, .addImage: nil
        }
    }

    // The name in the settings.
    public var name: String {
        switch self {
        case .escape: "Escape"
        case .tab: "Tab"
        case .control: "Control"
        case .alt: "Alt"
        case .left: "Left arrow"
        case .up: "Up arrow"
        case .down: "Down arrow"
        case .right: "Right arrow"
        case .shiftTab: "Shift and Tab"
        case .shiftEnter: "Shift and Enter"
        case .pipe: "Pipe"
        case .tilde: "Tilde"
        case .slash: "Slash"
        case .hyphen: "Hyphen"
        case .textSize: "Reset text size"
        case .addImage: "Add image"
        }
    }

    // A key that the user holds sends itself again and again, as on a keyboard.
    public var repeats: Bool {
        switch self {
        case .left, .up, .down, .right: true
        default: false
        }
    }
}
