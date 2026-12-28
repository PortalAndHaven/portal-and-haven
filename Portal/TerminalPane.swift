import AppKit
import GhosttyTerminal
import HavenClient
import HavenCore
import HavenWire
import SwiftUI

// The terminal of one session. The engine of Ghostty draws it. The bytes go through Haven to the
// keeper of the session.
struct TerminalPane: NSViewRepresentable {
    // Sends files to the Haven of the session. The closure pastes their paths when they are there.
    typealias SendFiles = (_ files: [OutgoingFile], _ paste: @escaping (String) -> Void) -> Void

    let session: SessionID
    // The local socket for the Haven on this Mac, the network for a paired Haven.
    let route: HavenRoute
    // True for the session of a different person: see `PortalTerminalView.onlyLooks`.
    let onlyLooks: Bool
    let configFile: String?
    // The text size at the start. A later change does not make a new terminal.
    let textSize: TerminalTextSize
    // The last change of the text size that the menu of the session or the settings asked for.
    let textSizeRequest: TextSizeRequest?
    let find: SessionFind
    let onSize: (TerminalSize) -> Void
    let onTextSize: (TerminalTextSize) -> Void
    // The session is wider than this window, so its text is smaller here.
    let onSmallerText: (Bool) -> Void
    let onEnd: @MainActor (SessionStream.End) -> Void
    // Nil for a Haven on this Mac that takes no files.
    let sendFiles: SendFiles?
    let openFile: (FileLink) -> Void

    func makeNSView(context: Context) -> TerminalHost {
        let host = TerminalHost(session: session, route: route, onlyLooks: onlyLooks, configFile: configFile, textSize: textSize, onSize: onSize, onTextSize: onTextSize, onEnd: onEnd)
        // A request of before this terminal is not for this terminal.
        host.lastTextSizeRequest = textSizeRequest?.number
        host.find = find
        host.sendFiles(with: sendFiles)
        host.openFile = openFile
        host.onSmallerText = onSmallerText
        return host
    }

    func updateNSView(_ host: TerminalHost, context: Context) {
        host.changeTextSize(for: textSizeRequest)
        host.sendFiles(with: sendFiles)
    }

    static func dismantleNSView(_ host: TerminalHost, coordinator: ()) {
        host.leave()
    }
}

final class TerminalHost: NSView {
    private let terminalView = PortalTerminalView(frame: .zero)
    let session: SessionID
    private let stream: SessionStream
    private let terminalSession: InMemoryTerminalSession
    private let controller: TerminalController
    private let onSize: (TerminalSize) -> Void
    private let onTextSize: (TerminalTextSize) -> Void
    private let startsWithAChosenTextSize: Bool
    // The size that Cmd+0 gives in this terminal. The engine reads the config file at its start.
    // So this is the size of the file at that time, and not of a later file.
    private var configTextSize: Float?
    // The engine reports the text size of a new terminal first. That size is no change by the user.
    private var startSizeIsReported = false
    private var frontObserver: (any NSObjectProtocol)?
    weak var find: SessionFind?
    private var scrollPosition: ScrollBelowTheFindBox.Position?
    private var scrollBelowTheFindBox = ScrollBelowTheFindBox()
    private var cellHeight: CGFloat = 0
    private var columns = 0
    // Shows a session that is wider than this window in smaller text, until the user uses the
    // session here.
    private let fitter = TerminalFitter()
    private var rightEdgeOfTheTerminal: NSLayoutConstraint?
    // A step of the text size that the user asked for while the terminal showed smaller text.
    private var textSizeRequestAfterTheSmallerText: TextSizeRequest?

    init(
        session: SessionID,
        route: HavenRoute,
        onlyLooks: Bool,
        configFile: String?,
        textSize: TerminalTextSize,
        onSize: @escaping (TerminalSize) -> Void,
        onTextSize: @escaping (TerminalTextSize) -> Void,
        onEnd: @escaping @MainActor (SessionStream.End) -> Void
    ) {
        let stream = SessionStream(session: session, route: route, onlyLooks: onlyLooks)
        self.session = session
        self.stream = stream
        self.onSize = onSize
        self.onTextSize = onTextSize
        startsWithAChosenTextSize = textSize.chosen != nil
        configTextSize = EngineConfig.textSize(inFileAt: configFile) ?? textSize.ofTheConfig
        terminalSession = InMemoryTerminalSession(
            write: { data in stream.typed(data) },
            // The first size that the engine reports here is not the size of the view, and it has
            // no cell size. The size of the layout comes from terminalDidResize.
            resize: { viewport in stream.engineChanged(columns: viewport.columns, rows: viewport.rows) }
        )
        // Without a theme of its own, the engine uses the colors of the config file.
        let noTheme = TerminalTheme(light: TerminalConfiguration(), dark: TerminalConfiguration())
        controller = TerminalController(configFilePath: configFile ?? EngineConfig.fileWithNoLook, theme: noTheme)
        super.init(frame: .zero)

        let terminalSession = terminalSession
        stream.onOutput = { data in terminalSession.receive(data) }
        stream.onEnd = { end in
            Task { @MainActor in onEnd(end) }
        }

        terminalView.delegate = self
        terminalView.onlyLooks = onlyLooks
        terminalView.sessionIsOnThisMac = !route.leadsToADifferentMac
        terminalView.onUserAction = { [weak self] in
            self?.theUserWorksInTheTerminal()
        }
        terminalView.onClearKey = { stream.clearScreen() }
        terminalView.onClickWithoutALink = { [weak self] in
            if let self, let file = pathAtTheClick() {
                openFile(file)
            }
        }
        terminalView.configuration = TerminalSurfaceOptions(backend: .inMemory(terminalSession), fontSize: textSize.chosen)
        terminalView.controller = controller
        terminalView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(terminalView)
        let rightEdge = terminalView.trailingAnchor.constraint(equalTo: trailingAnchor)
        rightEdgeOfTheTerminal = rightEdge
        NSLayoutConstraint.activate([
            terminalView.topAnchor.constraint(equalTo: topAnchor),
            terminalView.leadingAnchor.constraint(equalTo: leadingAnchor),
            rightEdge,
            terminalView.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        // The terminal of a session that is too wide for the lowest text size is wider than
        // this view. The view cuts it at the right.
        clipsToBounds = true
        followTheSizeOfTheSession()
        #if DEBUG
        pressTheClearKeyForACheck()
        #endif
    }

    #if DEBUG
    // The two steps of Cmd+K: Portal asks Haven, and the engine clears when Haven cannot.
    private func pressTheClearKeyForACheck() {
        guard let seconds = DebugLaunch.clearKeyAfter else {
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            guard let self, !terminalView.onClearKey() else {
                return
            }
            terminalView.performBindingAction("clear_screen")
        }
    }
    #endif

    // MARK: - A session that is wider than this window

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
            self?.theUserHasTheTextSize(size)
        }
        fitter.onSettled = { columns, rows, report in
            stream.viewShows(columns: columns, rows: rows, forSizeReport: report)
        }
        fitter.onChange = { [weak self] showsSmallerText in
            self?.onSmallerText(showsSmallerText)
            if !showsSmallerText {
                self?.doTheTextSizeRequestThatWaited()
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

    // Back at the size of the config, the terminal must follow the config file again. Only the
    // reset of the engine gives that.
    private func setTheTextSizeOfTheEngine(_ size: Float) {
        let isTheSizeOfTheConfig = configTextSize.map { abs($0 - size) < 0.01 } ?? false
        if isTheSizeOfTheConfig {
            terminalView.performBindingAction("reset_font_size")
        }
        // A config file that changed since the start of this terminal gives a different size
        // at the reset.
        if !isTheSizeOfTheConfig || terminalView.fontSize.map({ abs($0 - size) >= 0.01 }) ?? false {
            terminalView.performBindingAction("set_font_size:\(size)")
        }
        terminalView.fitToSize()
    }

    private func setTheExtraWidth(_ pixels: Int) {
        let scale = max(window?.backingScaleFactor ?? 2, 1)
        // The engine counts whole pixels. Half a pixel more keeps a rounding from the last column.
        rightEdgeOfTheTerminal?.constant = pixels == 0 ? 0 : (CGFloat(pixels) + 0.5) / scale
        layoutSubtreeIfNeeded()
        terminalView.fitToSize()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        terminalView.fitToSize()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let frontObserver {
            NotificationCenter.default.removeObserver(frontObserver)
        }
        frontObserver = nil
        guard let window else {
            return
        }
        // The field of an open search keeps the keyboard when the terminal connects again.
        if find?.isOpen != true {
            window.makeFirstResponder(terminalView)
        }
        find?.terminal = self
        frontObserver = NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification, object: window, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.theWindowIsInFront()
            }
        }
        theWindowIsInFront()
    }

    // The session takes the size of the window that the user uses. So Haven must know when the
    // user opens this window, brings it to the front or works in its terminal.
    //
    // The engine reports the focus of its terminal for a window that comes to the front, but
    // after this call. Without the first case, the stream would first report a terminal with no
    // keyboard.
    private func theWindowIsInFront() {
        guard let window, window.isKeyWindow else {
            return
        }
        if window.firstResponder === terminalView {
            stream.focusChanged(to: true)
        } else {
            stream.userIsHere()
        }
    }

    // A scroll over a window in the background does not count: the user works in the window in
    // front.
    private func theUserWorksInTheTerminal() {
        guard window?.isKeyWindow == true else {
            return
        }
        stream.userIsHere()
    }

    func leave() {
        if let frontObserver {
            NotificationCenter.default.removeObserver(frontObserver)
        }
        frontObserver = nil
        if find?.terminal === self {
            find?.terminal = nil
        }
        if fitter.showsSmallerText {
            onSmallerText(false)
        }
        stream.leave()
    }

    // MARK: - Files

    // The paste goes to this terminal. When it is gone, the paths go nowhere.
    func sendFiles(with send: TerminalPane.SendFiles?) {
        terminalView.onFiles = send.map { send in
            { [weak self] files in
                send(files) { paths in
                    self?.terminalView.pasteWithProtection(text: paths)
                }
            }
        }
    }

    // The user clicked with Cmd on a path or on a link to a file.
    var openFile: (FileLink) -> Void = { _ in }
    var onSmallerText: (Bool) -> Void = { _ in }

    private func open(_ link: String) {
        if let file = file(of: link) {
            openFile(file)
        } else {
            LinkOpener.open(link, in: window)
        }
    }

    // The engine also gives a path as a link. It stops at the end of a row that a program broke, and
    // after a path with a space it can take too much. So the text at the click comes first.
    private func file(of link: String) -> FileLink? {
        if !link.contains("://"), let file = pathAtTheClick() {
            return file
        }
        // The link of an editor names a file of the Mac with the session.
        return FileLink(link: link, takesLinksOfEditors: !terminalView.sessionIsOnThisMac)
    }

    // On the Mac, the engine does not tell on which rows the terminal broke a line itself.
    private func pathAtTheClick() -> FileLink? {
        guard let cell = terminalView.clickedPoint.flatMap(terminalView.viewportCell), let text = terminalSession.readViewportText() else {
            return nil
        }
        let rows = text.components(separatedBy: "\n").map { TerminalRow(text: $0) }
        return PathInTerminal.find(in: rows, row: cell.row, column: cell.column, columns: columns)
    }

    // MARK: - The search

    func perform(findAction action: String) {
        scrollBelowTheFindBox.asked(at: scrollPosition, time: ProcessInfo.processInfo.systemUptime)
        terminalView.performBindingAction(action)
    }

    func takeTheKeyboard() {
        window?.makeFirstResponder(terminalView)
    }

    var lastTextSizeRequest: Int?

    func changeTextSize(for request: TextSizeRequest?) {
        guard let request, request.number != lastTextSizeRequest else {
            return
        }
        lastTextSizeRequest = request.number
        // The smaller text of a wider session is no text size of the user. The request shows
        // that the user is at this window. So the session comes here first, and the request
        // changes the normal text size after that.
        //
        // A person who only looks cannot take the session to this window. Its menu items are off then.
        if fitter.showsSmallerText {
            guard !terminalView.onlyLooks else {
                return
            }
            textSizeRequestAfterTheSmallerText = request
            stream.userIsHere()
            return
        }
        perform(request)
    }

    private func doTheTextSizeRequestThatWaited() {
        guard let request = textSizeRequestAfterTheSmallerText else {
            return
        }
        textSizeRequestAfterTheSmallerText = nil
        perform(request)
    }

    private func perform(_ request: TextSizeRequest) {
        switch request.change {
        case .step(let step): terminalView.performBindingAction(step.engineAction)
        case .size(let size): setTheTextSizeOfTheEngine(size)
        }
    }

    // A terminal without a choice of the user starts with the size of the config. That first
    // report is the exact size, also for a config file without a text size. After that, the size
    // of the config is no choice. So after Cmd+0, a new size in the config file applies again.
    private func theUserHasTheTextSize(_ fontSize: Float) {
        guard startSizeIsReported else {
            startSizeIsReported = true
            if !startsWithAChosenTextSize {
                configTextSize = fontSize
                onTextSize(TerminalTextSize(chosen: nil, ofTheConfig: fontSize))
            }
            return
        }
        onTextSize(TerminalTextSize(chosen: fontSize == configTextSize ? nil : fontSize, ofTheConfig: configTextSize))
    }
}

// The engine can report inside a call of Portal, and it then holds its lock. So each report waits
// one turn of the main queue. The reports keep their order.
extension TerminalHost: TerminalSurfaceSearchDelegate, TerminalSurfaceScrollbarDelegate {
    func terminalDidUpdateScrollbar(_ scrollbar: TerminalScrollbar) {
        let position = ScrollBelowTheFindBox.Position(offset: Int(scrollbar.offset), visible: Int(scrollbar.len), total: Int(scrollbar.total))
        DispatchQueue.main.async { [weak self] in
            self?.scrolled(to: position)
        }
    }

    private func scrolled(to position: ScrollBelowTheFindBox.Position) {
        scrollPosition = position
        let lines = cellHeight > 0 ? Int((FindBox.coveredHeight / cellHeight).rounded(.up)) + 1 : 0
        if let action = scrollBelowTheFindBox.reported(position, time: ProcessInfo.processInfo.systemUptime, linesBelowTheTop: lines) {
            terminalView.performBindingAction(action)
        }
    }

    // Portal opens its search itself.
    func terminalDidStartSearch(needle: String?) {}

    // Esc in the terminal ends the search of the engine.
    func terminalDidEndSearch() {
        report { $0.close() }
    }

    func terminalDidUpdateSearchTotal(_ total: Int?) {
        report { $0.reported(total: total) }
    }

    func terminalDidUpdateSearchSelected(_ selected: Int?) {
        report { $0.reported(chosen: selected) }
    }

    private func report(_ change: @escaping @MainActor (SessionFind) -> Void) {
        DispatchQueue.main.async { [weak self] in
            // A terminal that left the window has no search anymore.
            if let self, let find, find.terminal === self {
                change(find)
            }
        }
    }
}

extension TerminalHost: TerminalSurfaceGridResizeDelegate, TerminalSurfaceOpenURLHandlingDelegate, TerminalSurfaceFontSizeDelegate, TerminalSurfaceFocusDelegate {
    // The engine also reports the focus for the terminal of a window in the background, because
    // that terminal is the first responder of its window. The user is not at such a window.
    func terminalDidChangeFocus(_ focused: Bool) {
        stream.focusChanged(to: focused && window?.isKeyWindow == true)
    }

    func terminalDidResize(_ size: TerminalGridMetrics) {
        cellHeight = CGFloat(size.cellHeightPixels) / max(window?.backingScaleFactor ?? 2, 1)
        columns = Int(size.columns)
        let terminalSize = TerminalSize(
            columns: size.columns,
            rows: size.rows,
            cellWidth: UInt16(clamping: size.cellWidthPixels),
            cellHeight: UInt16(clamping: size.cellHeightPixels)
        )
        // The fitter passes on the size of this window at its normal text size. The grid of a
        // smaller text is no size of this window.
        fitter.engineReported(terminalSize, widthInPixels: size.widthPixels)
    }

    // True when Portal took the link. The engine opens a file that it wrote itself, such as the
    // text of the screen. It opens no other link.
    //
    // The engine holds its lock during this call. The question about a link takes the keyboard
    // from the window, and the terminal view then calls the engine again. That call would wait
    // for the lock for ever. So the link opens after the engine has returned.
    func terminalShouldHandleOpenURL(_ url: String, kind: TerminalOpenURLKind) -> Bool {
        // The program of a different person must not open something on this Mac.
        guard !terminalView.onlyLooks else {
            return true
        }
        switch kind {
        case .text, .html:
            return false
        case .osc8, .unknown:
            terminalView.theClickHasALink = true
            DispatchQueue.main.async { [weak self] in
                self?.open(url)
            }
            return true
        }
    }

    // The fitter passes on each text size that the user chose. The smaller text of a session
    // that is wider is no choice of the user.
    func terminalDidChangeFontSize(_ fontSize: Float) {
        fitter.textSizeReported(fontSize)
    }
}
