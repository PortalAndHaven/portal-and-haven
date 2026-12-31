import Foundation
import HavenClient
import HavenCrashReports
import Observation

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

    // The orientation of the settings in use, for the questions of iOS. iOS asks the first time
    // before the first screen exists, so it starts with the stored setting.
    static var inUse = PhoneSettings.storedScreenOrientation
}

// The settings of Portal that apply to this iPhone only.
@Observable
final class PhoneSettings {
    private static let textSizeKey = "phoneTextSize"
    private static let pinchedSizeKey = "phonePinchedTextSize"
    // An older Portal reads the first of these two lists too. See `RowKeys`.
    private static let keysKey = "phoneRowKeys"
    private static let ownKeysKey = "phoneOwnKeys"
    private static let orientationKey = "phoneScreenOrientation"
    private static let keepsScreenOnKey = "phoneKeepsScreenOn"
    private static let hidesTitleBarKey = "phoneHidesTitleBarInLandscape"
    private static let locksPortalKey = "phoneLocksPortal"
    private static let fileTextSizeKey = "phoneFileTextSize"
    private static let wrapsFileLinesKey = "phoneWrapsFileLines"
    private static let hidesSidebarKey = "padSidebarIsHidden"

    // False for the settings of the demo. They start as the settings of the user, and a change
    // stays in memory.
    private let isKept: Bool

    static let standardTextSize = ThisDevice.isAnIPad ? 14 : 12
    static let textSizes = 8...24
    // The engine draws a text size about one third larger than the same size in points. So a
    // setting of 12 points is 9 for the engine.
    private static let enginePointsForOnePoint: Float = 0.75

    // The text size of a terminal in points.
    var textSize: Int {
        didSet {
            store(textSize, Self.textSizeKey)
            // A new setting replaces the size of a pinch.
            pinchedEngineSize = nil
        }
    }

    // The size that a pinch gave, as the engine counts it. Nil for the size of the setting.
    var pinchedEngineSize: Float? {
        didSet {
            store(pinchedEngineSize, Self.pinchedSizeKey)
        }
    }

    // The keys of the row above the keyboard and the keys that the user made. The key that hides
    // the keyboard is always the last key and is not in this list.
    var keys: RowKeys {
        didSet {
            store(keys.storedRow, Self.keysKey)
            store(keys.storedOwnKeys, Self.ownKeysKey)
        }
    }

    var screenOrientation: ScreenOrientation {
        didSet {
            store(screenOrientation.rawValue, Self.orientationKey)
        }
    }

    // On: the screen stays on while the user looks at a session that runs. A pairing always keeps it on.
    var keepsScreenOn: Bool {
        didSet {
            store(keepsScreenOn, Self.keepsScreenOnKey)
        }
    }

    // On an iPhone on its side, the title bar of a session hides while the keyboard is open.
    var hidesTitleBarInLandscape: Bool {
        didSet {
            store(hidesTitleBarInLandscape, Self.hidesTitleBarKey)
        }
    }

    // The setting "Lock with Face ID". See `AppLock`.
    var locksPortal: Bool {
        didSet {
            store(locksPortal, Self.locksPortalKey)
        }
    }

    // The text size of the file viewer in points. The menu of a file changes it.
    var fileTextSize: Int {
        didSet {
            store(fileTextSize, Self.fileTextSizeKey)
        }
    }

    // On: a long line of a file goes on in the next row. Off: the user moves the file to the side.
    var wrapsFileLines: Bool {
        didSet {
            store(wrapsFileLines, Self.wrapsFileLinesKey)
        }
    }

    // On the iPad, a session then has the whole width of the window.
    var hidesSidebar: Bool {
        didSet {
            store(hidesSidebar, Self.hidesSidebarKey)
        }
    }

    // The setting "Send crash reports". The change applies at once.
    var sendsCrashReports: Bool {
        didSet {
            store(sendsCrashReports, CrashReports.setting)
            applyTheCrashReports()
        }
    }

    static var storedScreenOrientation: ScreenOrientation {
        UserDefaults.standard.string(forKey: orientationKey).flatMap(ScreenOrientation.init) ?? .automatic
    }

    func applyTheCrashReports() {
        CrashReports.apply(app: .portalForIPhone, process: "app", isOn: sendsCrashReports)
    }

    private func store(_ value: Any?, _ key: String) {
        if isKept {
            UserDefaults.standard.set(value, forKey: key)
        }
    }

    init(isKept: Bool = true) {
        self.isKept = isKept
        let defaults = UserDefaults.standard
        let storedSize = defaults.object(forKey: Self.textSizeKey) as? Int
        textSize = storedSize.map { min(max($0, Self.textSizes.lowerBound), Self.textSizes.upperBound) } ?? Self.standardTextSize
        pinchedEngineSize = defaults.object(forKey: Self.pinchedSizeKey) as? Float
        keys = RowKeys(
            storedRow: defaults.object(forKey: Self.keysKey),
            storedOwnKeys: defaults.object(forKey: Self.ownKeysKey),
            standard: ThisDevice.isAnIPad ? ReadyKey.standardOnTheIPad : ReadyKey.standard
        )
        screenOrientation = Self.storedScreenOrientation
        keepsScreenOn = defaults.object(forKey: Self.keepsScreenOnKey) as? Bool ?? true
        hidesTitleBarInLandscape = defaults.object(forKey: Self.hidesTitleBarKey) as? Bool ?? true
        locksPortal = defaults.object(forKey: Self.locksPortalKey) as? Bool ?? true
        let storedFileSize = defaults.object(forKey: Self.fileTextSizeKey) as? Int
        fileTextSize = storedFileSize.map { min(max($0, Self.textSizes.lowerBound), Self.textSizes.upperBound) } ?? Self.standardTextSize
        wrapsFileLines = defaults.object(forKey: Self.wrapsFileLinesKey) as? Bool ?? true
        hidesSidebar = defaults.bool(forKey: Self.hidesSidebarKey)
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

    func canChangeFileTextSize(_ step: TextSizeStep) -> Bool {
        switch step {
        case .larger: fileTextSize < Self.textSizes.upperBound
        case .smaller: fileTextSize > Self.textSizes.lowerBound
        case .reset: fileTextSize != Self.standardTextSize
        }
    }

    func changeFileTextSize(_ step: TextSizeStep) {
        guard canChangeFileTextSize(step) else {
            return
        }
        switch step {
        case .larger: fileTextSize += 1
        case .smaller: fileTextSize -= 1
        case .reset: fileTextSize = Self.standardTextSize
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
}
