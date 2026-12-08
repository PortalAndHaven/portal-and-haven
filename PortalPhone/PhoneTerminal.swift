import GhosttyTerminal
import HavenClient
import HavenCore
import HavenWire
import Observation
import SwiftUI
import UIKit

// What the session screen can ask of its terminal, and what the terminal tells the screen.
@Observable
final class TerminalControls {
    fileprivate(set) var keyboardIsOpen = false
    // False after the user closed the keyboard. A new terminal view of the session then does not
    // open it again.
    #if DEBUG
    @ObservationIgnored fileprivate var newViewOpensKeyboard = !DebugLaunch.opensNoKeyboard
    #else
    @ObservationIgnored fileprivate var newViewOpensKeyboard = true
    #endif
    // A link of a kind that Portal does not open without a question.
    var linkToConfirm: URL?
    // False while Portal has no connection to the Haven. The row of keys is then dim.
    var hasConnection = true
    @ObservationIgnored fileprivate weak var terminal: PhoneTerminalController?

    func openKeyboard() {
        terminal?.openKeyboard()
    }

    func closeKeyboard() {
        terminal?.closeKeyboard()
    }

    func useTextSizeOfTheSetting() {
        terminal?.useTextSizeOfTheSetting()
    }
}

// The terminal of one session on the iPhone. The engine of Ghostty draws it. The bytes go through
// the encrypted connection to Haven. Haven passes them on to the keeper of the session.
struct PhoneTerminal: UIViewControllerRepresentable {
    let session: SessionID
    let route: HavenRoute
    let configFile: String?
    let settings: PhoneSettings
    let controls: TerminalControls
    let onSize: (TerminalSize) -> Void
    let onEnd: @MainActor (SessionStream.End) -> Void

    func makeUIViewController(context: Context) -> PhoneTerminalController {
        PhoneTerminalController(session: session, route: route, configFile: configFile, settings: settings, controls: controls, onSize: onSize, onEnd: onEnd)
    }

    func updateUIViewController(_ controller: PhoneTerminalController, context: Context) {}

    static func dismantleUIViewController(_ controller: PhoneTerminalController, coordinator: ()) {
        controller.leave()
    }
}

// The view of the engine with the row of keys of Portal in the place of the row of the engine.
final class PhoneTerminalView: TerminalView {
    var keyRow: UIView?
    var onKeyboardChange: (Bool) -> Void = { _ in }

    override var inputAccessoryView: UIView? {
        keyRow
    }

    @discardableResult
    override func becomeFirstResponder() -> Bool {
        let became = super.becomeFirstResponder()
        if became {
            onKeyboardChange(true)
        }
        return became
    }

    @discardableResult
    override func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        if resigned {
            onKeyboardChange(false)
        }
        return resigned
    }
}

// The keys that stay on for the next key. The row shows them in the accent color.
@Observable
private final class StickyKeys {
    var active: Set<RowKey> = []
}

// The row of keys as the view above the keyboard. With this type, a key makes the click sound
// of the keyboard.
private final class KeyRowInputView: UIInputView, UIInputViewAudioFeedback {
    var enableInputClicksWhenVisible: Bool { true }
}

final class PhoneTerminalController: UIViewController {
    private let terminalView = PhoneTerminalView(frame: .zero)
    private let stream: SessionStream
    private let terminalSession: InMemoryTerminalSession
    private let engine: TerminalController
    private let settings: PhoneSettings
    private let controls: TerminalControls
    private let stickyKeys = StickyKeys()
    private let onSize: (TerminalSize) -> Void
    private var keyRowHost: UIViewController?
    private var backgroundObserver: (any NSObjectProtocol)?

    init(
        session: SessionID,
        route: HavenRoute,
        configFile: String?,
        settings: PhoneSettings,
        controls: TerminalControls,
        onSize: @escaping (TerminalSize) -> Void,
        onEnd: @escaping @MainActor (SessionStream.End) -> Void
    ) {
        let stream = SessionStream(session: session, route: route)
        self.stream = stream
        self.settings = settings
        self.controls = controls
        self.onSize = onSize
        terminalSession = InMemoryTerminalSession(
            write: { data in stream.typed(data) },
            // The first size that the engine reports here is not the size of the view. It also has
            // no cell size. The size of the layout comes from terminalDidResize.
            resize: { viewport in stream.engineChanged(columns: viewport.columns, rows: viewport.rows) }
        )
        // Without a theme of its own, the engine uses the colors of the config file.
        let noTheme = TerminalTheme(light: TerminalConfiguration(), dark: TerminalConfiguration())
        engine = TerminalController(configFilePath: configFile, theme: noTheme)
        super.init(nibName: nil, bundle: nil)

        let terminalSession = terminalSession
        stream.onOutput = { data in terminalSession.receive(data) }
        stream.onEnd = { end in
            Task { @MainActor in onEnd(end) }
        }
        controls.terminal = self
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black

        terminalView.delegate = self
        terminalView.configuration = TerminalSurfaceOptions(backend: .inMemory(terminalSession), fontSize: settings.engineTextSize)
        terminalView.controller = engine
        terminalView.keyRow = makeKeyRow()
        // A new terminal view takes the place of this one after a lost connection. The old view
        // then gives up the keyboard. That must not count for the new view.
        terminalView.onKeyboardChange = { [weak self] isOpen in
            guard let self, controls.terminal === self else {
                return
            }
            controls.keyboardIsOpen = isOpen
            controls.newViewOpensKeyboard = isOpen
        }
        terminalView.setStickyModifierChangeHandler { [weak self] in
            self?.showStickyKeys()
        }
        terminalView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(terminalView)
        NSLayoutConstraint.activate([
            terminalView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            terminalView.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            terminalView.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            terminalView.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor),
        ])
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        terminalView.fitToSize()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if controls.newViewOpensKeyboard {
            openKeyboard()
        }
        #if DEBUG
        typeTheTextOfTheLaunchArguments()
        #endif
        // iOS stops Portal in the background. A connection that stays open then keeps a window
        // of the session in Haven that nobody looks at. A new terminal view opens the session
        // again when the user comes back.
        backgroundObserver = NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.stream.leave()
            }
        }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if let backgroundObserver {
            NotificationCenter.default.removeObserver(backgroundObserver)
        }
        backgroundObserver = nil
    }

    func leave() {
        stream.leave()
        if controls.terminal === self {
            controls.keyboardIsOpen = false
        }
    }

    func openKeyboard() {
        terminalView.becomeFirstResponder()
    }

    func closeKeyboard() {
        terminalView.resignFirstResponder()
    }

    func useTextSizeOfTheSetting() {
        terminalView.performBindingAction("set_font_size:\(settings.settingEngineSize)")
    }

    #if DEBUG
    private static var hasTypedTheText = false

    // One time for each start of the app, when the session had time to open.
    private func typeTheTextOfTheLaunchArguments() {
        guard !Self.hasTypedTheText, DebugLaunch.textToType != nil || !DebugLaunch.keysToPress.isEmpty || DebugLaunch.textAfterTheKeys != nil else {
            return
        }
        Self.hasTypedTheText = true
        Task {
            try? await Task.sleep(for: .seconds(3))
            for character in DebugLaunch.textToType ?? "" {
                terminalView.insertText(String(character))
            }
            for key in DebugLaunch.keysToPress {
                try? await Task.sleep(for: .milliseconds(300))
                press(key)
            }
            try? await Task.sleep(for: .milliseconds(300))
            for character in DebugLaunch.textAfterTheKeys ?? "" {
                terminalView.insertText(String(character))
            }
        }
    }
    #endif

    // MARK: - The row of keys

    private func makeKeyRow() -> UIView {
        // iOS 26 adds room below the row, above the round corners of the keyboard. The color of
        // the row fills that room too.
        let row = KeyRowInputView(frame: CGRect(x: 0, y: 0, width: 0, height: KeyRow.height), inputViewStyle: .keyboard)
        row.allowsSelfSizing = false
        row.backgroundColor = UIColor(Palette.keyboardBackground)

        let content = PhoneKeyRow(settings: settings, controls: controls, stickyKeys: stickyKeys, press: { [weak self] in self?.press($0) }, hide: { [weak self] in self?.closeKeyboard() })
        // iOS shows the row in the window of the keyboard. So its controller is no child of this one.
        let host = UIHostingController(rootView: content)
        host.view.backgroundColor = .clear
        host.view.frame = row.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        row.addSubview(host.view)
        keyRowHost = host
        return row
    }

    private func press(_ key: RowKey) {
        switch key {
        case .escape: terminalView.sendKey(.escape)
        case .tab: terminalView.sendKey(.tab)
        case .shiftTab: terminalView.sendKey(.tab, modifiers: .shift)
        case .left: terminalView.sendKey(.arrowLeft)
        case .up: terminalView.sendKey(.arrowUp)
        case .down: terminalView.sendKey(.arrowDown)
        case .right: terminalView.sendKey(.arrowRight)
        case .control: terminalView.toggleStickyModifier(.ctrl)
        case .alt: terminalView.toggleStickyModifier(.alt)
        case .pipe: terminalView.insertText("|")
        case .tilde: terminalView.insertText("~")
        case .slash: terminalView.insertText("/")
        case .hyphen: terminalView.insertText("-")
        case .textSize: useTextSizeOfTheSetting()
        }
    }

    private func showStickyKeys() {
        var active: Set<RowKey> = []
        if terminalView.stickyActivation(for: .ctrl) != .inactive {
            active.insert(.control)
        }
        if terminalView.stickyActivation(for: .alt) != .inactive {
            active.insert(.alt)
        }
        stickyKeys.active = active
    }
}

// The row of keys with the keys of the settings. A change of the settings shows at once.
private struct PhoneKeyRow: View {
    let settings: PhoneSettings
    let controls: TerminalControls
    let stickyKeys: StickyKeys
    let press: (RowKey) -> Void
    let hide: () -> Void

    var body: some View {
        // Without a connection, only the key that hides the keyboard has a use.
        KeyRow(keys: settings.keys, active: stickyKeys.active, isDim: !controls.hasConnection, press: press, hide: hide)
    }
}

extension PhoneTerminalController: TerminalSurfaceGridResizeDelegate, TerminalSurfaceOpenURLHandlingDelegate, TerminalSurfaceFontSizeDelegate {
    func terminalDidResize(_ size: TerminalGridMetrics) {
        let terminalSize = TerminalSize(
            columns: size.columns,
            rows: size.rows,
            cellWidth: UInt16(clamping: size.cellWidthPixels),
            cellHeight: UInt16(clamping: size.cellHeightPixels)
        )
        stream.layoutChanged(to: terminalSize)
        onSize(terminalSize)
    }

    // True when Portal took the link. The engine opens a file that it wrote itself, such as the
    // text of the screen. It opens no other link. TerminalLink has the rule for each kind of link.
    func terminalShouldHandleOpenURL(_ url: String, kind: TerminalOpenURLKind) -> Bool {
        switch kind {
        case .text, .html:
            return false
        case .osc8, .unknown:
            switch TerminalLink(url, permittedSchemes: []) {
            case .open(let link):
                UIApplication.shared.open(link)
            case .ask(let link, _):
                controls.linkToConfirm = link
            case nil:
                break
            }
            return true
        }
    }

    func terminalDidChangeFontSize(_ fontSize: Float) {
        settings.terminalReported(fontSize)
    }
}
