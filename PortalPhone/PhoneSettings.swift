import Foundation
import HavenCrashReports
import Observation

enum RowKey: String, CaseIterable, Identifiable {
    case escape
    case tab
    case control
    case alt
    case left
    case up
    case down
    case right
    case shiftTab = "shift_tab"
    case pipe
    case tilde
    case slash
    case hyphen
    case textSize = "text_size"
    case addImage = "add_image"

    // The keys of a new install, in the order of the approved design.
    static let standard: [RowKey] = [.escape, .tab, .control, .left, .up, .down, .right, .shiftTab]

    var id: String { rawValue }

    // The text on the key. Nil for a key that shows an icon.
    var label: String? {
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
        case .pipe: "|"
        case .tilde: "~"
        case .slash: "/"
        case .hyphen: "-"
        case .textSize, .addImage: nil
        }
    }

    // The name in the settings.
    var name: String {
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
        case .pipe: "Pipe"
        case .tilde: "Tilde"
        case .slash: "Slash"
        case .hyphen: "Hyphen"
        case .textSize: "Reset text size"
        case .addImage: "Add image"
        }
    }

    // A key that the user holds sends itself again and again, as on a keyboard.
    var repeats: Bool {
        switch self {
        case .left, .up, .down, .right: true
        default: false
        }
    }
}

// The setting "Screen orientation": the iPhone turns the screen, or Portal keeps one orientation.
enum ScreenOrientation: String, CaseIterable, Identifiable {
    case automatic
    case portrait
    case landscape

    var id: String { rawValue }

    var name: String {
        switch self {
        case .automatic: "Automatic"
        case .portrait: "Portrait"
        case .landscape: "Landscape"
        }
    }
}

// The settings of Portal that apply to this iPhone only.
@Observable
final class PhoneSettings {
    private static let textSizeKey = "phoneTextSize"
    private static let pinchedSizeKey = "phonePinchedTextSize"
    private static let keysKey = "phoneRowKeys"
    private static let orientationKey = "phoneScreenOrientation"
    private static let hidesTitleBarKey = "phoneHidesTitleBarInLandscape"
    private static let locksPortalKey = "phoneLocksPortal"

    static let standardTextSize = 12
    static let textSizes = 8...24
    // The engine draws a text size about one third larger than the same size in points. So a
    // setting of 12 points is 9 for the engine.
    private static let enginePointsForOnePoint: Float = 0.75

    // The text size of a terminal in points.
    var textSize: Int {
        didSet {
            UserDefaults.standard.set(textSize, forKey: Self.textSizeKey)
            // A new setting replaces the size of a pinch.
            pinchedEngineSize = nil
        }
    }

    // The size that a pinch gave, as the engine counts it. Nil for the size of the setting.
    var pinchedEngineSize: Float? {
        didSet {
            UserDefaults.standard.set(pinchedEngineSize, forKey: Self.pinchedSizeKey)
        }
    }

    // The keys of the row above the keyboard. The key that hides the keyboard is always the last
    // key and is not in this list.
    var keys: [RowKey] {
        didSet {
            UserDefaults.standard.set(keys.map(\.rawValue), forKey: Self.keysKey)
        }
    }

    var screenOrientation: ScreenOrientation {
        didSet {
            UserDefaults.standard.set(screenOrientation.rawValue, forKey: Self.orientationKey)
        }
    }

    // On an iPhone on its side, the title bar of a session hides while the keyboard is open.
    var hidesTitleBarInLandscape: Bool {
        didSet {
            UserDefaults.standard.set(hidesTitleBarInLandscape, forKey: Self.hidesTitleBarKey)
        }
    }

    // The setting "Lock with Face ID". See `AppLock`.
    var locksPortal: Bool {
        didSet {
            UserDefaults.standard.set(locksPortal, forKey: Self.locksPortalKey)
        }
    }

    // The setting "Send crash reports". The change applies at once.
    var sendsCrashReports: Bool {
        didSet {
            UserDefaults.standard.set(sendsCrashReports, forKey: CrashReports.setting)
            CrashReports.apply(app: .portalForIPhone, process: "app", isOn: sendsCrashReports)
        }
    }

    // iOS asks the app for its orientations before the first screen exists. So the answer comes
    // from the stored setting.
    static var storedScreenOrientation: ScreenOrientation {
        UserDefaults.standard.string(forKey: orientationKey).flatMap(ScreenOrientation.init) ?? .automatic
    }

    init() {
        let defaults = UserDefaults.standard
        let storedSize = defaults.object(forKey: Self.textSizeKey) as? Int
        textSize = storedSize.map { min(max($0, Self.textSizes.lowerBound), Self.textSizes.upperBound) } ?? Self.standardTextSize
        pinchedEngineSize = defaults.object(forKey: Self.pinchedSizeKey) as? Float
        keys = defaults.stringArray(forKey: Self.keysKey)?.compactMap(RowKey.init) ?? RowKey.standard
        screenOrientation = Self.storedScreenOrientation
        hidesTitleBarInLandscape = defaults.object(forKey: Self.hidesTitleBarKey) as? Bool ?? true
        locksPortal = defaults.object(forKey: Self.locksPortalKey) as? Bool ?? true
        sendsCrashReports = CrashReports.isOn(for: .portalForIPhone, in: defaults)
    }

    var settingEngineSize: Float {
        Float(textSize) * Self.enginePointsForOnePoint
    }

    // The size of a new terminal, as the engine counts it.
    var engineTextSize: Float {
        pinchedEngineSize ?? settingEngineSize
    }

    // A pinch stays between these sizes of the engine. A step of the menu "Text size" stays
    // between them too. Without this, the engine goes on to 1 and to 255.
    private static let pinchEngineSizes: ClosedRange<Float> = 4...64

    func canChangeTextSize(_ step: TextSizeStep) -> Bool {
        switch step {
        case .larger: engineTextSize < Self.pinchEngineSizes.upperBound
        case .smaller: engineTextSize > Self.pinchEngineSizes.lowerBound
        case .reset: pinchedEngineSize != nil
        }
    }

    // The engine reports each size of a terminal. A size that differs from the setting is the
    // size of a pinch.
    func terminalReported(_ engineSize: Float) {
        let pinched = abs(engineSize - settingEngineSize) < 0.01 ? nil : engineSize
        if pinched != pinchedEngineSize {
            pinchedEngineSize = pinched
        }
    }

    var keysNotInTheRow: [RowKey] {
        RowKey.allCases.filter { !keys.contains($0) }
    }
}
