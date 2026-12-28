import GhosttyTerminal
import HavenClient
import HavenCore
import HavenWire
import Observation
import SwiftUI
import Synchronization
import UIKit
import UniformTypeIdentifiers

// What the session screen can ask of its terminal, and what the terminal tells the screen.
@Observable
final class TerminalControls {
    fileprivate(set) var keyboardIsOpen = false
    // True while the session is wider than this terminal.
    fileprivate(set) var showsSmallerText = false
    // The points at the bottom of the terminal that the keyboard and the row of keys cover. A
    // message on the terminal stays above them.
    fileprivate(set) var coveredByTheKeyboard: CGFloat = 0
    // False after the user closed the keyboard. A new terminal view of the session then does not
    // open it again.
    #if DEBUG
    @ObservationIgnored fileprivate var newViewOpensKeyboard = !DebugLaunch.opensNoKeyboard
    #else
    @ObservationIgnored fileprivate var newViewOpensKeyboard = true
    #endif
    var linkToConfirm: URL?
    // False while Portal has no connection to the Haven. The row of keys is then dim.
    var hasConnection = true
    // True after a swipe down showed the title bar that hides in landscape. The next key hides
    // the bar again.
    fileprivate(set) var showsTitleBarOnRequest = false
    // The safe area of iOS at the left and the right of the terminal. The row of keys is in
    // the window of the keyboard and cannot read it from the screen of the session.
    fileprivate(set) var sideSafeArea: CGFloat = 0
    @ObservationIgnored fileprivate weak var terminal: PhoneTerminalController?
    // True after the terminal lost its session. It does not show what the program wrote after that.
    private(set) var isBehind = false
    @ObservationIgnored private var programHasEnded = false
    // A new connection or a new config came while the window was in the background.
    @ObservationIgnored private var mustOpenAgain = false
    @ObservationIgnored fileprivate(set) var isInTheBackground = false
    // One more each time that the window of the terminal is back in the front and the session needs a new
    // terminal view. The screen of the session makes it.
    private(set) var returns = 0
    // The files on their way still need the terminal.
    @ObservationIgnored var isSendingFiles: () -> Bool = { false }
    // The picker that the user chose in the menu "Add image". The screen of the session shows it.
    private(set) var imageSource: ImageSource?
    // Sends files to the Haven of the session. The closure pastes their paths when they are there.
    @ObservationIgnored var sendFiles: (_ files: [OutgoingFile], _ paste: @escaping (String) -> Void) -> Void = { _, _ in }
    // The user turned the camera off for Portal. iOS then shows a black picture.
    @ObservationIgnored var onRefusedCamera: () -> Void = {}
    // Opens a file of the Mac with Haven. The screen of the session shows it.
    @ObservationIgnored var openFile: (FileLink) -> Void = { _ in }
    @ObservationIgnored private var opensTheKeyboardAgain = false
    @ObservationIgnored private var waitingPaths: [String] = []

    // On an iPhone on its side, the title bar hides while the keyboard is open. The terminal
    // then shows about 9 lines in place of 6.
    func hidesTitleBar(onItsSide: Bool, settings: PhoneSettings) -> Bool {
        onItsSide && settings.hidesTitleBarInLandscape && keyboardIsOpen && !showsTitleBarOnRequest
    }

    func openKeyboard() {
        terminal?.openKeyboard()
    }

    func closeKeyboard() {
        terminal?.closeKeyboard()
    }

    // MARK: - The session of the terminal

    // A new terminal view drops the files that are still on their way. So it waits for them.
    fileprivate var needsANewView: Bool {
        isBehind || (mustOpenAgain && !isSendingFiles())
    }

    fileprivate func returned() {
        returns += 1
    }

    // The new terminal view connects by itself.
    func opensAgain() {
        if isBehind {
            isBehind = false
        }
        mustOpenAgain = false
        programHasEnded = false
    }

    func mustOpenAgainAfterTheReturn() {
        mustOpenAgain = true
    }

    func theProgramEnded() {
        programHasEnded = true
    }

    // After the end of its program, the terminal has everything.
    func lostTheSession() {
        if !programHasEnded {
            isBehind = true
        }
    }

    // The paste of the paths takes a moment to reach the session.
    func filesEnded() {
        guard isInTheBackground || mustOpenAgain else {
            return
        }
        Task {
            try? await Task.sleep(for: .seconds(1))
            guard !isSendingFiles() else {
                return
            }
            if isInTheBackground {
                terminal?.leaveTheSession()
            } else if mustOpenAgain {
                returned()
            }
        }
    }

    // MARK: - An image or a file for the session

    // A picker takes the keyboard away. The user often types a question after an image, so the
    // keyboard comes back.
    func chooseImage(from source: ImageSource) {
        guard source != .camera || CameraAccess.current != .refused else {
            onRefusedCamera()
            return
        }
        opensTheKeyboardAgain = keyboardIsOpen
        imageSource = source
    }

    func pickerClosed() {
        imageSource = nil
        openTheKeyboardAgain()
    }

    // SwiftUI calls this while it closes the picker or the viewer. The keyboard changes the layout of
    // the same window, and SwiftUI stops the app when that occurs before it is ready. So the keyboard
    // opens a moment later.
    private func openTheKeyboardAgain() {
        guard opensTheKeyboardAgain else {
            return
        }
        opensTheKeyboardAgain = false
        Task {
            guard imageSource == nil else {
                return
            }
            openKeyboard()
        }
    }

    // MARK: - The viewer of a file

    // The viewer covers the terminal, and the keyboard must not stay above it.
    func viewerOpens() {
        opensTheKeyboardAgain = keyboardIsOpen
        closeKeyboard()
    }

    func viewerClosed() {
        openTheKeyboardAgain()
    }

    // MARK: - An image or a file for the terminal

    // A window that gets narrow or wide has a new terminal of the session. The paths go to that one.
    func add(_ files: [OutgoingFile]) {
        guard !files.isEmpty, terminal != nil else {
            return
        }
        sendFiles(files) { [weak self] paths in
            self?.waitingPaths.append(paths)
            self?.pasteTheWaitingPaths()
        }
    }

    // The files can arrive in the middle of that change, or after the terminal lost its session. Their
    // paths wait for the new terminal.
    fileprivate func pasteTheWaitingPaths() {
        guard let terminal, terminal.takesText, !waitingPaths.isEmpty else {
            return
        }
        let paths = waitingPaths.joined(separator: " ")
        waitingPaths = []
        terminal.paste(paths)
    }

    func useTextSizeOfTheSetting() {
        terminal?.useTextSizeOfTheSetting()
    }

    // One step of the text size, as a small pinch gives.
    func changeTextSize(_ step: TextSizeStep) {
        terminal?.changeTextSize(step)
    }
}

// The terminal of one session on the iPhone. The engine of Ghostty draws it. The bytes go through
// the encrypted connection to Haven. Haven passes them on to the keeper of the session.
struct PhoneTerminal: UIViewControllerRepresentable {
    let session: SessionID
    let route: HavenRoute
    // True for the session of a different person: see `PhoneTerminalView.onlyLooks`.
    let onlyLooks: Bool
    let configFile: String?
    let settings: PhoneSettings
    let controls: TerminalControls
    // The room between the edges of the terminal and its text next to the sidebar of the iPad. Nil
    // for a terminal that goes to the edges of the screen.
    var insets: UIEdgeInsets?
    let onSize: (TerminalSize) -> Void
    let onEnd: @MainActor (SessionStream.End) -> Void

    func makeUIViewController(context: Context) -> PhoneTerminalController {
        PhoneTerminalController(session: session, route: route, onlyLooks: onlyLooks, configFile: configFile, settings: settings, controls: controls, insets: insets, onSize: onSize, onEnd: onEnd)
    }

    func updateUIViewController(_ controller: PhoneTerminalController, context: Context) {}

    static func dismantleUIViewController(_ controller: PhoneTerminalController, coordinator: ()) {
        controller.leave()
    }
}

// The view of the engine with the row of keys of Portal in the place of the row of the engine.
final class PhoneTerminalView: TerminalView {
    // True for the session of a different person. The user can scroll and change the text size. There is no
    // keyboard, no selection, no copy, no link, no menu, no paste and no drop.
    var onlyLooks = false {
        didSet {
            usesInlineTextSelection = !onlyLooks
        }
    }
    var keyRow: UIView?
    var onKeyboardChange: (Bool) -> Void = { _ in }
    var onTyping: () -> Void = {}
    // A finger came down on the terminal: a tap, a scroll or a selection.
    var onTouch: () -> Void = {}
    // The user pressed Cmd+K on a hardware keyboard, the clear key of the engine. The engine
    // clears only its own terminal: Haven keeps the output of the session, and each window that
    // opens later shows it again. So Portal asks Haven for the clear. False when Haven cannot
    // do it. The key then goes to the engine, which clears this terminal as before.
    var onClearKey: () -> Bool = { false }
    // Takes the images and the files of the clipboard. The engine would give the program a path on
    // this iPhone, and the program runs on the Mac with Haven.
    var onFiles: ([OutgoingFile]) -> Void = { _ in }
    // The user tapped a web link, or chose "Open Link" for a link of each kind.
    var onLink: (String) -> Void = { _ in }
    // The user chose "Open File" for a path or for a link to a file.
    var onFile: (FileLink) -> Void = { _ in }
    private(set) lazy var links = TerminalLinks(in: self)
    // The presses of the keys that Portal took. The engine did not get their start, so it must not
    // get their end.
    private var takenPresses: Set<UIPress> = []

    // Without the focus, no key and no keyboard of iOS reaches this view.
    override var canBecomeFirstResponder: Bool {
        !onlyLooks && super.canBecomeFirstResponder
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard !onlyLooks || !Self.areOfAPointer(touches) else {
            return
        }
        onTouch()
        super.touchesBegan(touches, with: event)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard !onlyLooks || !Self.areOfAPointer(touches) else {
            return
        }
        super.touchesMoved(touches, with: event)
    }

    // A touch that ends is a click for the engine, and two clicks select a word. A touch that is cancelled
    // only stops a scroll.
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard onlyLooks else {
            super.touchesEnded(touches, with: event)
            return
        }
        touchesCancelled(touches, with: event)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard !onlyLooks || !Self.areOfAPointer(touches) else {
            return
        }
        super.touchesCancelled(touches, with: event)
    }

    // The button of a mouse or a trackpad. It starts a selection. A scroll is no touch.
    private static func areOfAPointer(_ touches: Set<UITouch>) -> Bool {
        touches.contains { $0.type == .indirectPointer }
    }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        let isOfAPointer = gestureRecognizer.allowedTouchTypes == [NSNumber(value: UITouch.TouchType.indirectPointer.rawValue)]
        guard !onlyLooks || !isOfAPointer else {
            return false
        }
        return super.gestureRecognizerShouldBegin(gestureRecognizer)
    }

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        !onlyLooks && super.canPerformAction(action, withSender: sender)
    }

    // Each copy of the engine goes through this function.
    @discardableResult
    override func copySelectedTextToPasteboard() -> Bool {
        !onlyLooks && super.copySelectedTextToPasteboard()
    }

    override func contextMenuInteraction(_ interaction: UIContextMenuInteraction, configurationForMenuAtLocation location: CGPoint) -> UIContextMenuConfiguration? {
        onlyLooks ? nil : super.contextMenuInteraction(interaction, configurationForMenuAtLocation: location)
    }

    override var inputAccessoryView: UIView? {
        keyRow
    }

    override func insertText(_ text: String) {
        super.insertText(text)
        onTyping()
    }

    override func deleteBackward() {
        super.deleteBackward()
        onTyping()
    }

    // A key of a hardware keyboard and a paste do not go through `insertText`.
    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        let clearKeys = presses.filter(Self.isClearKey)
        if !clearKeys.isEmpty, onClearKey() {
            takenPresses.formUnion(clearKeys)
            onTyping()
            return
        }
        let pasteKeys = presses.filter(Self.isPasteKey)
        if !pasteKeys.isEmpty, pasteFiles() {
            takenPresses.formUnion(pasteKeys)
            onTyping()
            return
        }
        super.pressesBegan(presses, with: event)
        onTyping()
    }

    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        let forTheEngine = withoutTheTakenPresses(presses)
        if !forTheEngine.isEmpty {
            super.pressesEnded(forTheEngine, with: event)
        }
    }

    override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        let forTheEngine = withoutTheTakenPresses(presses)
        if !forTheEngine.isEmpty {
            super.pressesCancelled(forTheEngine, with: event)
        }
    }

    private func withoutTheTakenPresses(_ presses: Set<UIPress>) -> Set<UIPress> {
        let forTheEngine = presses.subtracting(takenPresses)
        takenPresses.subtract(presses)
        return forTheEngine
    }

    private static func isClearKey(_ press: UIPress) -> Bool {
        isKey("k", withOnlyCommand: press)
    }

    private static func isPasteKey(_ press: UIPress) -> Bool {
        isKey("v", withOnlyCommand: press)
    }

    private static func isKey(_ letter: String, withOnlyCommand press: UIPress) -> Bool {
        guard let key = press.key else {
            return false
        }
        let modifiers = key.modifierFlags.intersection([.command, .control, .alternate, .shift])
        return modifiers == .command && key.charactersIgnoringModifiers.lowercased() == letter
    }

    override func paste(_ sender: Any?) {
        guard !onlyLooks else {
            return
        }
        if !pasteFiles() {
            super.paste(sender)
        }
        onTyping()
    }

    // MARK: - The menu after a long press

    override func touchMenuItems(for context: TerminalTouchMenuContext) -> [UIMenuElement] {
        guard !onlyLooks else {
            return []
        }
        return linkItems(at: context.sourcePoint, selectedText: nil) + withThePasteOfPortal(super.touchMenuItems(for: context))
    }

    override func touchSelectionMenuItems(for context: TerminalTouchSelectionMenuContext) -> [UIMenuElement] {
        guard !onlyLooks else {
            return []
        }
        return linkItems(at: context.sourcePoint, selectedText: context.selectedText) + withThePasteOfPortal(super.touchSelectionMenuItems(for: context))
    }

    // The file is on the Mac with Haven, so "Open Link" cannot do something with it. A tap never opens
    // a file: Claude Code shows many paths.
    private func linkItems(at point: CGPoint, selectedText: String?) -> [UIMenuElement] {
        let target = links.target(near: point, selectedText: selectedText)
        #if DEBUG
        DebugLog.write("menu at \(Int(point.x)),\(Int(point.y)) selected \(selectedText ?? "nothing") target \(target.map { "\($0)" } ?? "none")")
        #endif
        switch target {
        case .link(let link):
            return items(for: link)
        case .file(let file):
            let open = UIAction(title: "Open File") { [weak self] _ in
                self?.onFile(file)
            }
            let copy = UIAction(title: "Copy Path") { _ in
                UIPasteboard.general.string = file.path
            }
            return [open, copy]
        case nil:
            return []
        }
    }

    private func items(for link: String) -> [UIMenuElement] {
        let copy = UIAction(title: "Copy Link") { _ in
            UIPasteboard.general.string = link
        }
        let open = UIAction(title: "Open Link") { [weak self] _ in
            self?.onLink(link)
        }
        return [open, copy]
    }

    // The item "Paste" of the engine does not go through `paste`. Its item for a link is not there
    // while a program takes the mouse.
    private func withThePasteOfPortal(_ items: [UIMenuElement]) -> [UIMenuElement] {
        items.compactMap { item in
            guard let action = item as? UIAction else {
                return item
            }
            switch action.identifier.rawValue {
            case "terminal.openLink":
                return nil
            case "terminal.paste":
                return UIAction(title: action.title, image: action.image, identifier: action.identifier) { [weak self] _ in
                    self?.paste(nil)
                }
            default:
                return item
            }
        }
    }

    // MARK: - A tap on a link

    func takeTheTapsOnLinks() {
        LinkTap(target: self, action: #selector(tappedALink)) { [weak self] point in
            // A tap ends a selection first.
            guard let self, !onlyLooks, !canPerformAction(#selector(copy(_:)), withSender: nil) else {
                return nil
            }
            return links.webLink(near: point)
        }
        .goBeforeTheTaps(of: self)
    }

    @objc private func tappedALink(_ tap: LinkTap) {
        if let link = tap.link {
            onLink(link)
        }
    }

    // MARK: - The clipboard

    // False for a clipboard that the engine pastes itself: a text or a link.
    private func pasteFiles() -> Bool {
        let clipboard = UIPasteboard.general
        if clipboard.hasStrings, let text = clipboard.string, !WebLink.isOnly(text) {
            return false
        }
        let files = clipboard.itemProviders.compactMap(OutgoingFile.init(from:))
        guard !files.isEmpty else {
            return false
        }
        onFiles(files)
        return true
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
    var active: Set<ReadyKey> = []
}

// The row of keys as the view above the keyboard. With this type, a key makes the click sound
// of the keyboard.
private final class KeyRowInputView: UIInputView, UIInputViewAudioFeedback {
    var enableInputClicksWhenVisible: Bool { true }
}

// Haven sends the screen of the session before all other output. The screen of a session with a long history
// comes in pieces, and only the last piece is smaller than the largest one. The output comes on the queue of
// the stream.
private nonisolated final class FirstScreen: Sendable {
    private let isComplete = Atomic<Bool>(false)

    func ends(with output: Data) -> Bool {
        output.count < SessionStream.largestOutput && !isComplete.exchange(true, ordering: .relaxed)
    }
}

final class PhoneTerminalController: UIViewController {
    // The connection of this terminal to its session. A closed one does not open again: the session then
    // gets a new terminal.
    private enum Connection {
        case opens
        case open
        case closed
    }

    private let terminalView = PhoneTerminalView(frame: .zero)
    private let stream: SessionStream
    private let terminalSession: InMemoryTerminalSession
    private let engine: TerminalController
    private let settings: PhoneSettings
    private let controls: TerminalControls
    private let insets: UIEdgeInsets?
    private let stickyKeys = StickyKeys()
    private let onSize: (TerminalSize) -> Void
    private var keyRowHost: UIViewController?
    private var isGoingAway = false
    private var connection = Connection.opens
    private var windowObservers: [any NSObjectProtocol] = []
    private var activeObserver: (any NSObjectProtocol)?
    private var aboveTheKeyboard: NSLayoutConstraint?
    private var belowTheTop: NSLayoutConstraint?
    private var afterTheLeftEdge: NSLayoutConstraint?
    private var beforeTheRightEdge: NSLayoutConstraint?
    private lazy var titleBarSwipe = UIPanGestureRecognizer(target: self, action: #selector(swipedForTheTitleBar))
    private var keyboardObservers: [any NSObjectProtocol] = []
    // The frame of the keyboard at the end of its last change, in the coordinates of the screen,
    // with the size of the view at that time. Nil when the keyboard hides.
    private var announcedKeyboard: (frame: CGRect, viewWidth: CGFloat)?
    private var lastLaidOutSize = CGSize.zero
    // Shows a session that is wider than this iPhone in smaller text, until the user uses the
    // session here.
    private let fitter = TerminalFitter()
    // The points that the terminal is wider than its place, for a session that is wider. Below
    // zero for a terminal that is narrower.
    private var extraWidthForTheSession: CGFloat = 0
    // A step of the text size that the user asked for while the terminal showed smaller text.
    private var textSizeStepAfterTheSmallerText: TextSizeStep?

    init(
        session: SessionID,
        route: HavenRoute,
        onlyLooks: Bool,
        configFile: String?,
        settings: PhoneSettings,
        controls: TerminalControls,
        insets: UIEdgeInsets?,
        onSize: @escaping (TerminalSize) -> Void,
        onEnd: @escaping @MainActor (SessionStream.End) -> Void
    ) {
        let stream = SessionStream(session: session, route: route, onlyLooks: onlyLooks)
        self.stream = stream
        terminalView.onlyLooks = onlyLooks
        self.settings = settings
        self.controls = controls
        self.insets = insets
        self.onSize = onSize
        terminalSession = InMemoryTerminalSession(
            write: { data in stream.typed(data) },
            // The first size that the engine reports here is not the size of the view. It also has
            // no cell size. The size of the layout comes from terminalDidResize.
            resize: { viewport in
                #if DEBUG
                DebugLog.write("engine \(viewport.columns) x \(viewport.rows)")
                #endif
                stream.engineChanged(columns: viewport.columns, rows: viewport.rows)
            }
        )
        // Without a theme of its own, the engine uses the colors of the config file.
        let noTheme = TerminalTheme(light: TerminalConfiguration(), dark: TerminalConfiguration())
        engine = TerminalController(configFilePath: configFile ?? EngineConfig.fileWithNoLook, theme: noTheme)
        super.init(nibName: nil, bundle: nil)

        let terminalSession = terminalSession
        let firstScreen = FirstScreen()
        stream.onOutput = { [weak self] data in
            #if DEBUG
            DebugLog.write("output \(data.count) bytes")
            #endif
            terminalSession.receive(data)
            if firstScreen.ends(with: data) {
                Task { @MainActor in await self?.theScreenArrived() }
            }
        }
        stream.onEnd = { [weak self] end in
            #if DEBUG
            DebugLog.write("end \(end)")
            #endif
            Task { @MainActor in
                self?.connection = .closed
                onEnd(end)
            }
        }
        #if DEBUG
        DebugLog.write("--- new terminal view for \(session.rawValue)")
        #endif
        takeTheControls()
        followTheSizeOfTheSession()
    }

    // SwiftUI can make two terminals for one change of the window and throw one of them away, also the
    // last one. So the terminal that appears takes the controls again.
    private func takeTheControls() {
        guard controls.terminal !== self else {
            return
        }
        controls.terminal = self
        controls.showsSmallerText = fitter.showsSmallerText
        controls.opensAgain()
        controls.pasteTheWaitingPaths()
        viewIfLoaded?.setNeedsLayout()
    }

    // MARK: - A session that is wider than this iPhone

    private func followTheSizeOfTheSession() {
        let fitter = fitter
        let stream = stream
        fitter.view = TerminalFitter.View(
            textSize: { [weak self] in self?.terminalView.fontSize },
            setTextSize: { [weak self] size in self?.setTheTextSizeOfTheEngine(size) },
            setExtraWidth: { [weak self] pixels in self?.setTheExtraWidth(pixels) }
        )
        fitter.onOwnSize = { [weak self] size in
            stream.layoutChanged(to: size)
            self?.onSize(size)
        }
        fitter.onTextSizeOfTheUser = { [weak self] size in
            self?.settings.terminalReported(size)
        }
        fitter.onSettled = { columns, rows, report in
            stream.viewShows(columns: columns, rows: rows, forSizeReport: report)
        }
        fitter.onChange = { [weak self] showsSmallerText in
            #if DEBUG
            DebugLog.write("smaller text \(showsSmallerText ? "on" : "off")")
            #endif
            self?.controls.showsSmallerText = showsSmallerText
            if !showsSmallerText {
                self?.doTheTextSizeStepThatWaited()
            }
        }
        fitter.onWait = { [weak fitter] number in
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.waitForTheEngine) {
                fitter?.continueAfterTheWait(number)
            }
        }
        // The next turn of the main queue comes after the engine has returned.
        fitter.onReport = { [weak fitter] in
            DispatchQueue.main.async {
                fitter?.continueAfterTheReport()
            }
        }
        stream.onSessionSize = { [weak fitter] note, report in
            Task { @MainActor in
                fitter?.sessionSizeReported(note, report: report)
            }
        }
    }

    // The engine reports a new grid inside the call that changed it. A change that leaves the
    // grid as it is gives no report. After this time the fitter goes on without one.
    private static let waitForTheEngine: TimeInterval = 0.08

    // The size is no setting of the user: the fitter keeps the report of it away from the settings.
    private func setTheTextSizeOfTheEngine(_ size: Float) {
        terminalView.performBindingAction("set_font_size:\(size)")
        terminalView.fitToSize()
    }

    private func setTheExtraWidth(_ pixels: Int) {
        let scale = max(view.window?.screen.scale ?? traitCollection.displayScale, 1)
        // The engine counts whole pixels. Half a pixel more keeps a rounding from the last column.
        extraWidthForTheSession = pixels == 0 ? 0 : (CGFloat(pixels) + 0.5) / scale
        placeTheTerminalBetweenTheEdges()
        view.layoutIfNeeded()
        terminalView.fitToSize()
    }

    // The smaller text of a wider session is no text size of the user. A step of the text size
    // shows that the user is at this iPhone. So the session comes here first, and the step
    // changes the normal text size after that.
    private func waitsForTheNormalTextSize(with step: TextSizeStep) -> Bool {
        guard fitter.showsSmallerText else {
            return false
        }
        // A person who only looks cannot take the session to this iPhone. The menu items are off then.
        guard !terminalView.onlyLooks else {
            return true
        }
        textSizeStepAfterTheSmallerText = step
        stream.userIsHere()
        return true
    }

    private func doTheTextSizeStepThatWaited() {
        guard let step = textSizeStepAfterTheSmallerText else {
            return
        }
        textSizeStepAfterTheSmallerText = nil
        changeTextSize(step)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        // Next to the sidebar of the iPad, the color of the terminal also fills the room around it.
        view.backgroundColor = insets == nil ? .black : .clear
        // The terminal of a session that is too wide for the lowest text size is wider than
        // the screen. The view cuts it at the right.
        view.clipsToBounds = true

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
            if isOpen {
                controls.newViewOpensKeyboard = true
            } else {
                rememberThatTheUserClosedTheKeyboard()
            }
            PadKeyboard.shared.terminal(terminalView, hasTheKeyboardWith: isOpen ? terminalView.keyRow : nil)
            if !isOpen {
                controls.showsTitleBarOnRequest = false
            }
        }
        terminalView.onTyping = { [weak self] in
            self?.hideTheTitleBarOfASwipe()
        }
        terminalView.onTouch = { [weak self] in
            self?.stream.userIsHere()
        }
        terminalView.onClearKey = { [weak self] in
            self?.stream.clearScreen() ?? false
        }
        terminalView.onFiles = { [weak self] files in
            self?.controls.add(files)
        }
        takeTheDrops()
        terminalView.onLink = { [weak self] link in
            self?.open(link)
        }
        terminalView.onFile = { [weak self] file in
            #if DEBUG
            DebugLog.write("file \(file.path) line \(file.line.map(String.init) ?? "none")")
            #endif
            self?.controls.openFile(file)
        }
        terminalView.takeTheTapsOnLinks()
        terminalView.setStickyModifierChangeHandler { [weak self] in
            self?.showStickyKeys()
        }
        terminalView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(terminalView)
        // The engine wraps its text for each size that it gets. During a turn of the screen, the
        // room above the keyboard can be almost nothing for a moment. So the terminal keeps a
        // smallest height.
        let aboveTheKeyboard = terminalView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        aboveTheKeyboard.priority = UILayoutPriority(999)
        self.aboveTheKeyboard = aboveTheKeyboard
        let belowTheTop = terminalView.topAnchor.constraint(equalTo: view.topAnchor)
        let afterTheLeftEdge = terminalView.leftAnchor.constraint(equalTo: view.leftAnchor)
        let beforeTheRightEdge = view.rightAnchor.constraint(equalTo: terminalView.rightAnchor)
        self.belowTheTop = belowTheTop
        self.afterTheLeftEdge = afterTheLeftEdge
        self.beforeTheRightEdge = beforeTheRightEdge
        NSLayoutConstraint.activate([
            belowTheTop,
            afterTheLeftEdge,
            beforeTheRightEdge,
            aboveTheKeyboard,
            terminalView.heightAnchor.constraint(greaterThanOrEqualToConstant: Self.smallestHeight),
        ])
        titleBarSwipe.delegate = self
        view.addGestureRecognizer(titleBarSwipe)
        followTheKeyboard()
    }

    private static let smallestHeight: CGFloat = 60

    // The paddings must be there before the layout. After it, the engine would get one size
    // with the old paddings first and would wrap its text two times.
    override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        placeTheTerminalBetweenTheEdges()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        placeTheTerminalAboveTheKeyboard()
        if view.bounds.size != lastLaidOutSize {
            lastLaidOutSize = view.bounds.size
            placeTheTerminalAgainAfterTheAnimation()
        }
        #if DEBUG
        logTheLayout()
        #endif
        terminalView.fitToSize()
    }

    // MARK: - The iPhone on its side

    private var isOnItsSide: Bool {
        traitCollection.verticalSizeClass == .compact
    }

    private var titleBarIsHidden: Bool {
        controls.hidesTitleBar(onItsSide: isOnItsSide, settings: settings)
    }

    // The upright terminal fills the safe area of iOS. On its side it has the paddings of the
    // design, which count from the edge of the screen. A screen without a safe area at its
    // sides has no round corners, so the terminal keeps its full width there.
    private func placeTheTerminalBetweenTheEdges() {
        let safeArea = view.safeAreaInsets
        let sideSafeArea = max(safeArea.left, safeArea.right)
        let hasDesignPaddings = isOnItsSide && sideSafeArea > 0
        let top = insets?.top ?? (titleBarIsHidden ? max(safeArea.top, SideLayout.terminalTop) : safeArea.top)
        let left = insets?.left ?? (hasDesignPaddings ? SideLayout.terminalPadding : safeArea.left)
        let right = (insets?.right ?? (hasDesignPaddings ? SideLayout.terminalPadding : safeArea.right)) - extraWidthForTheSession
        for (constraint, constant) in [(belowTheTop, top), (afterTheLeftEdge, left), (beforeTheRightEdge, right)] where constraint?.constant != constant {
            constraint?.constant = constant
        }
        if controls.terminal === self, controls.sideSafeArea != sideSafeArea {
            controls.sideSafeArea = sideSafeArea
        }
    }

    // A swipe down scrolls back in the terminal. So only a swipe that starts in the top part of
    // the terminal shows the title bar.
    private static let heightOfTheSwipeArea: CGFloat = 44

    @objc private func swipedForTheTitleBar(_ swipe: UIPanGestureRecognizer) {
        if swipe.state == .began {
            showTheTitleBar()
        }
    }

    private func showTheTitleBar() {
        guard controls.terminal === self, titleBarIsHidden else {
            return
        }
        controls.showsTitleBarOnRequest = true
    }

    private func hideTheTitleBarOfASwipe() {
        guard controls.terminal === self, controls.showsTitleBarOnRequest else {
            return
        }
        controls.showsTitleBarOnRequest = false
    }

    // MARK: - The keyboard

    // On an iPhone, the keyboard layout guide of UIKit loses the keyboard after a turn of the
    // screen: it then says that there is no keyboard, and the keyboard covers the last lines of
    // the terminal. So this controller follows the keyboard itself. It has two sources. The
    // notifications of the keyboard give its frame before an animation starts. The row of keys
    // is a view of the keyboard, so its place shows where the keyboard is now.
    private func followTheKeyboard() {
        let names = [
            UIResponder.keyboardWillChangeFrameNotification,
            UIResponder.keyboardDidChangeFrameNotification,
            UIResponder.keyboardWillHideNotification,
            UIResponder.keyboardDidHideNotification,
        ]
        keyboardObservers = names.map { name in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                let hides = name == UIResponder.keyboardWillHideNotification || name == UIResponder.keyboardDidHideNotification
                let frame = (note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue
                MainActor.assumeIsolated {
                    self?.keyboardChanged(to: hides ? nil : frame)
                }
            }
        }
        #if DEBUG
        // Nothing can tap in the simulator. The launch argument `--turn` hides and shows the
        // keyboard with this notification. It also does the swipe for the title bar and types a key.
        keyboardObservers.append(NotificationCenter.default.addObserver(forName: DebugLaunch.terminalRequest, object: nil, queue: .main) { [weak self] note in
            let request = note.object as? String
            MainActor.assumeIsolated {
                guard let self, self.controls.terminal === self else {
                    return
                }
                switch request {
                case "show": self.openKeyboard()
                case "hide": self.closeKeyboard()
                case "bar": self.showTheTitleBar()
                case "key": self.terminalView.insertText("x")
                default: break
                }
            }
        })
        #endif
    }

    private func keyboardChanged(to frame: CGRect?) {
        announcedKeyboard = frame.map { (frame: $0, viewWidth: view.bounds.width) }
        placeTheTerminalAboveTheKeyboard()
        placeTheTerminalAgainAfterTheAnimation()
    }

    // The row of keys has its final place only after the animation of the keyboard or of a turn
    // of the screen. A turn sends no notification on each iPhone. So two later checks follow.
    private func placeTheTerminalAgainAfterTheAnimation() {
        for wait in Self.checksAfterAnAnimation {
            DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
                self?.placeTheTerminalAboveTheKeyboard()
            }
        }
    }

    private static let checksAfterAnAnimation: [TimeInterval] = [0.6, 1.5]

    // The points at the bottom of the view that the keyboard covers. Without a keyboard, this is
    // the room for the home indicator.
    private var coveredByTheKeyboard: CGFloat {
        // Next to the sidebar of the iPad, the terminal itself ends above the keyboard.
        if let insets {
            return insets.bottom
        }
        var covered = view.safeAreaInsets.bottom
        // A frame from before a turn of the screen is in the coordinates of the old orientation.
        // A turn changes the width of the view. The title bar that hides in landscape changes
        // only its height, and the frame of the keyboard is then still correct.
        if let announcedKeyboard, announcedKeyboard.viewWidth == view.bounds.width, let screen = view.window?.screen.coordinateSpace {
            covered = max(covered, view.bounds.maxY - view.convert(announcedKeyboard.frame, from: screen).minY)
        }
        if let row = terminalView.keyRow, row.window != nil {
            let top = row.convert(row.bounds, to: view).minY
            // During an animation, the row can be at a place far outside the screen.
            if top > 0, top < view.bounds.maxY {
                covered = max(covered, view.bounds.maxY - top)
            }
        }
        return covered
    }

    private func placeTheTerminalAboveTheKeyboard() {
        let covered = coveredByTheKeyboard
        if controls.terminal === self, controls.coveredByTheKeyboard != covered {
            controls.coveredByTheKeyboard = covered
        }
        guard let aboveTheKeyboard, aboveTheKeyboard.constant != -covered else {
            return
        }
        aboveTheKeyboard.constant = -covered
        view.setNeedsLayout()
    }

    #if DEBUG
    private func logTheLayout() {
        func text(_ rect: CGRect) -> String {
            "\(Int(rect.minX)),\(Int(rect.minY)) \(Int(rect.width))x\(Int(rect.height))"
        }
        guard let screen = view.window?.screen.coordinateSpace else {
            DebugLog.write("layout without a window, terminal \(text(terminalView.frame))")
            return
        }
        let terminal = terminalView.convert(terminalView.bounds, to: screen)
        let guide = view.convert(view.keyboardLayoutGuide.layoutFrame, to: screen)
        let row = terminalView.keyRow.flatMap { $0.window == nil ? nil : text($0.convert($0.bounds, to: screen)) } ?? "none"
        DebugLog.write("layout terminal \(text(terminal)) keyboard guide \(text(guide)) key row \(row) screen \(text(screen.bounds))")
        // The key row is in the window of the keyboard. Its place is final only after the animation.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            guard let self, let row = terminalView.keyRow, row.window != nil, let window = view.window else {
                return
            }
            let rowInView = row.convert(row.bounds, to: view)
            let host = row.superview.map { text($0.convert($0.bounds, to: view)) } ?? "none"
            DebugLog.write("settled: key row in the view \(text(rowInView)), its parent \(host), terminal \(text(terminalView.frame)), guide \(text(view.keyboardLayoutGuide.layoutFrame)), window \(text(window.bounds))")
        }
    }
    #endif

    // A terminal that goes away loses its keyboard too, for example because the window gets narrow. The
    // user did not close it then, and the next terminal opens it again. iOS tells about the keyboard
    // before it tells that the view goes away. So the answer comes a moment later.
    private func rememberThatTheUserClosedTheKeyboard() {
        DispatchQueue.main.async { [weak self] in
            guard let self, controls.terminal === self, !isGoingAway, view.window != nil, !terminalView.isFirstResponder else {
                return
            }
            controls.newViewOpensKeyboard = false
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        isGoingAway = false
        takeTheControls()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        isGoingAway = true
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        takeTheControls()
        if controls.newViewOpensKeyboard {
            openKeyboard()
        }
        #if DEBUG
        typeTheTextOfTheLaunchArguments()
        #endif
        followTheWindow()
        // The session takes the size of the device that the user uses. The user is at this
        // iPhone when the session opens here, and when Portal is in use again after a moment
        // away that was no move to the background.
        stream.userIsHere()
        activeObserver = NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.stream.userIsHere()
            }
        }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if let activeObserver {
            NotificationCenter.default.removeObserver(activeObserver)
        }
        activeObserver = nil
    }

    // A connection that stays open in the background keeps a window of the session in Haven that
    // nobody looks at. A new terminal view opens the session again when the user comes back. The
    // iPad can have one window of Portal in the background while a different one is in use. This also
    // counts while the viewer of a file covers the terminal, and the terminal is in no window then.
    private func followTheWindow() {
        guard windowObservers.isEmpty else {
            return
        }
        let scene = view.window?.windowScene
        windowObservers = [
            NotificationCenter.default.addObserver(forName: UIScene.didEnterBackgroundNotification, object: scene, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.wentToTheBackground()
                }
            },
            NotificationCenter.default.addObserver(forName: UIScene.willEnterForegroundNotification, object: scene, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.cameBackToTheFront()
                }
            },
            // iOS stops Portal soon after this, also with files on their way.
            NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.leaveTheSession()
                }
            },
        ]
        // A session that continues an ended one gets its terminal also in a window in the background. A
        // window can also get narrow or wide on its way back to the front. The new terminal is then the
        // one that must see the return.
        if scene?.activationState == .background {
            wentToTheBackground()
        } else {
            cameBackToTheFront()
        }
    }

    private func wentToTheBackground() {
        guard controls.terminal === self else {
            closeTheConnection()
            return
        }
        controls.isInTheBackground = true
        if !controls.isSendingFiles() {
            leaveTheSession()
        }
    }

    fileprivate func leaveTheSession() {
        closeTheConnection()
        if controls.terminal === self {
            controls.lostTheSession()
        }
    }

    private func cameBackToTheFront() {
        guard controls.terminal === self, controls.isInTheBackground else {
            return
        }
        controls.isInTheBackground = false
        guard controls.needsANewView else {
            // A different window or device can have changed the size of the session.
            stream.userIsHere()
            return
        }
        controls.returned()
    }

    private func closeTheConnection() {
        connection = .closed
        stream.leave()
    }

    func leave() {
        closeTheConnection()
        windowObservers.forEach(NotificationCenter.default.removeObserver)
        windowObservers = []
        keyboardObservers.forEach(NotificationCenter.default.removeObserver)
        keyboardObservers = []
        if controls.terminal === self {
            controls.keyboardIsOpen = false
        }
    }

    // MARK: - Files

    func paste(_ paths: String) {
        terminalView.pasteWithProtection(text: paths)
    }

    fileprivate var takesText: Bool {
        connection == .open
    }

    // The screen of the session has the modes of its program. One mode asks for marks around a paste, and
    // without them the program takes a paste as typed keys. The engine reads the screen on its own thread.
    private func theScreenArrived() async {
        await Task.detached { [terminalSession] in
            _ = terminalSession.waitForPendingOutput()
        }.value
        guard connection == .opens else {
            return
        }
        connection = .open
        controls.pasteTheWaitingPaths()
    }

    // The engine takes a drop with an interaction of its own, which cannot be changed. This
    // controller takes its place and gives the engine each drop of a text and of a link.
    private func takeTheDrops() {
        for interaction in terminalView.interactions where interaction is UIDropInteraction {
            terminalView.removeInteraction(interaction)
        }
        guard !terminalView.onlyLooks else {
            return
        }
        terminalView.addInteraction(UIDropInteraction(delegate: self))
    }

    func openKeyboard() {
        terminalView.becomeFirstResponder()
    }

    func closeKeyboard() {
        terminalView.resignFirstResponder()
    }

    func useTextSizeOfTheSetting() {
        guard !waitsForTheNormalTextSize(with: .reset) else {
            return
        }
        terminalView.performBindingAction("set_font_size:\(settings.settingEngineSize)")
    }

    // The size of the iPhone without a pinch is the size of the setting, not of a config file.
    func changeTextSize(_ step: TextSizeStep) {
        guard settings.canChangeTextSize(step), !waitsForTheNormalTextSize(with: step) else {
            return
        }
        if step == .reset {
            useTextSizeOfTheSetting()
        } else {
            terminalView.performBindingAction(step.engineAction)
        }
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
        let row = KeyRowInputView(frame: CGRect(x: 0, y: 0, width: 0, height: KeyRow.height), inputViewStyle: .keyboard)
        row.allowsSelfSizing = false
        row.backgroundColor = UIColor(Palette.keyboardBackground)

        let content = PhoneKeyRow(settings: settings, controls: controls, stickyKeys: stickyKeys, press: { [weak self] in self?.press($0) }, hide: { [weak self] in self?.closeKeyboard() })
        // iOS shows the row in the window of the keyboard. So its controller is no child of this one.
        let host = UIHostingController(rootView: content)
        // The view of the row gets the safe area of the bottom of the screen: 34 points in
        // portrait and 20 in landscape. SwiftUI then moves the keys up by half of it, above the
        // view and over the last line of the terminal. The row has no use for a safe area.
        host.safeAreaRegions = []
        host.view.backgroundColor = .clear
        host.view.frame = row.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        row.addSubview(host.view)
        keyRowHost = host
        return row
    }

    private func press(_ key: RowKey) {
        hideTheTitleBarOfASwipe()
        switch key {
        case .ready(let key): press(key)
        case .own(let key): press(key.combination)
        }
    }

    private func press(_ key: ReadyKey) {
        switch key {
        case .escape: terminalView.sendKey(.escape)
        case .tab: terminalView.sendKey(.tab)
        case .shiftTab: terminalView.sendKey(.tab, modifiers: .shift)
        case .shiftEnter: terminalView.sendKey(.enter, modifiers: .shift)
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
        // The row shows a menu for this key.
        case .addImage: break
        }
    }

    // When ctrl or alt of the row is on, the engine adds it to the key or to the text.
    private func press(_ combination: KeyCombination) {
        switch combination.action {
        case .text(let text):
            terminalView.insertText(text)
        case .key(let key, let held):
            terminalView.sendKey(TerminalKey(key), modifiers: TerminalInputModifiers(held))
        case .character(let character, let held):
            if let press = TerminalKeyPress(typing: character, modifiers: TerminalInputModifiers(held)) {
                terminalView.sendKey(press)
            }
        }
    }

    private func showStickyKeys() {
        var active: Set<ReadyKey> = []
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
        KeyRow(
            keys: settings.keys.inTheRow,
            active: stickyKeys.active,
            isDim: !controls.hasConnection,
            sidePadding: SideLayout.keyRowPadding(for: controls.sideSafeArea),
            press: press,
            addImage: controls.chooseImage,
            hide: hide
        )
    }
}

extension TerminalInputModifiers {
    fileprivate init(_ held: Set<HeldKey>) {
        self = []
        for key in held {
            switch key {
            case .control: insert(.ctrl)
            case .alt: insert(.alt)
            case .shift: insert(.shift)
            }
        }
    }
}

extension TerminalKey {
    fileprivate init(_ key: NamedKey) {
        self = switch key {
        case .enter: .enter
        case .tab: .tab
        case .escape: .escape
        case .space: .space
        case .backspace: .backspace
        case .delete: .delete
        case .left: .arrowLeft
        case .up: .arrowUp
        case .down: .arrowDown
        case .right: .arrowRight
        case .home: .home
        case .end: .end
        case .pageUp: .pageUp
        case .pageDown: .pageDown
        case .f1: .f1
        case .f2: .f2
        case .f3: .f3
        case .f4: .f4
        case .f5: .f5
        case .f6: .f6
        case .f7: .f7
        case .f8: .f8
        case .f9: .f9
        case .f10: .f10
        case .f11: .f11
        case .f12: .f12
        }
    }
}

extension PhoneTerminalController: UIDropInteractionDelegate {
    func dropInteraction(_ interaction: UIDropInteraction, canHandle session: any UIDropSession) -> Bool {
        // A row of the sidebar of the iPad is no file for a session.
        guard !session.hasItemsConforming(toTypeIdentifiers: [UTType.portalSession.identifier]) else {
            return false
        }
        return terminalView.dropInteraction(interaction, canHandle: session)
    }

    func dropInteraction(_ interaction: UIDropInteraction, sessionDidUpdate session: any UIDropSession) -> UIDropProposal {
        terminalView.dropInteraction(interaction, sessionDidUpdate: session)
    }

    func dropInteraction(_ interaction: UIDropInteraction, performDrop session: any UIDropSession) {
        let files = session.items.map(\.itemProvider).compactMap(OutgoingFile.init(from:))
        guard !files.isEmpty else {
            terminalView.dropInteraction(interaction, performDrop: session)
            return
        }
        controls.add(files)
    }
}

extension PhoneTerminalController: UIGestureRecognizerDelegate {
    // A touch below the top part belongs to the terminal at once. So a long press there does
    // not wait for this swipe. A touch on a handle of a text selection stays a drag of that
    // handle.
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        titleBarIsHidden && touch.location(in: view).y < Self.heightOfTheSwipeArea && !isOnASelectionHandle(touch)
    }

    // The engine gives each handle of a selection a view with a drag of its own. The terminal
    // view and its scroll view have a drag too, for the scroll of the text.
    private func isOnASelectionHandle(_ touch: UITouch) -> Bool {
        guard let touched = touch.view, touched !== terminalView, !(touched is UIScrollView) else {
            return false
        }
        return touched.gestureRecognizers?.contains { $0 is UIPanGestureRecognizer } == true
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        let velocity = titleBarSwipe.velocity(in: view)
        return velocity.y > abs(velocity.x)
    }

    // The scroll of the terminal waits until this swipe fails. If it did not wait, the swipe
    // for the title bar would also scroll the text.
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        otherGestureRecognizer is UIPanGestureRecognizer
    }
}

extension PhoneTerminalController: TerminalSurfaceGridResizeDelegate, TerminalSurfaceOpenURLHandlingDelegate, TerminalSurfaceHoverLinkDelegate, TerminalSurfaceFontSizeDelegate, TerminalSurfaceFocusDelegate {
    // The terminal has the focus while the keyboard is open.
    func terminalDidChangeFocus(_ focused: Bool) {
        stream.focusChanged(to: focused)
    }

    func terminalDidResize(_ size: TerminalGridMetrics) {
        let terminalSize = TerminalSize(
            columns: size.columns,
            rows: size.rows,
            cellWidth: UInt16(clamping: size.cellWidthPixels),
            cellHeight: UInt16(clamping: size.cellHeightPixels)
        )
        #if DEBUG
        DebugLog.write("grid \(size.columns) x \(size.rows), cell \(size.cellWidthPixels) x \(size.cellHeightPixels)")
        #endif
        // The fitter passes on the size of this iPhone at its normal text size. The grid of a
        // smaller text is no size of this iPhone.
        fitter.engineReported(terminalSize, widthInPixels: size.widthPixels)
    }

    // True when Portal took the link. The engine opens a file that it wrote itself, such as the
    // text of the screen. It opens no other link. TerminalLink has the rule for each kind of link.
    //
    // The engine holds its lock during this call. A different app or a question takes the
    // keyboard from the terminal, and the terminal view then calls the engine again. That call
    // would wait for the lock for ever. So the link opens after the engine has returned.
    func terminalShouldHandleOpenURL(_ url: String, kind: TerminalOpenURLKind) -> Bool {
        // The program of a different person must not open something on this device.
        guard !terminalView.onlyLooks else {
            return true
        }
        switch kind {
        case .text, .html:
            return false
        case .osc8, .unknown:
            DispatchQueue.main.async { [weak self] in
                self?.open(url)
            }
            return true
        }
    }

    // The engine holds its lock during this call too. So the view only keeps the link.
    func terminalDidUpdateHoverLink(_ url: String?) {
        terminalView.links.pointerIsOver(url)
    }

    private func open(_ url: String) {
        #if DEBUG
        DebugLog.write("link \(url)")
        #endif
        switch TerminalLink(url, permittedSchemes: []) {
        case .open(let link):
            UIApplication.shared.open(link)
        case .ask(let link, _):
            controls.linkToConfirm = link
        case nil:
            break
        }
    }

    func terminalDidChangeFontSize(_ fontSize: Float) {
        #if DEBUG
        DebugLog.write("text size \(fontSize)")
        #endif
        fitter.textSizeReported(fontSize)
    }
}
