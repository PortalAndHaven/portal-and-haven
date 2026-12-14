import AppKit
import GhosttyTerminal
import HavenClient
import HavenCore
import HavenWire
import SwiftUI

// The terminal of one session. The engine of Ghostty draws it. The bytes go through Haven to the
// keeper of the session.
struct TerminalPane: NSViewRepresentable {
    let session: SessionID
    let configFile: String?
    // The text size at the start. A later change does not make a new terminal.
    let textSize: TerminalTextSize
    // The last step of the text size that the menu of the session asked for.
    let textSizeRequest: TextSizeRequest?
    let onSize: (TerminalSize) -> Void
    let onTextSize: (TerminalTextSize) -> Void
    let onEnd: @MainActor (SessionStream.End) -> Void

    func makeNSView(context: Context) -> TerminalHost {
        let host = TerminalHost(session: session, configFile: configFile, textSize: textSize, onSize: onSize, onTextSize: onTextSize, onEnd: onEnd)
        // A request of before this terminal is not for this terminal.
        host.lastTextSizeRequest = textSizeRequest?.number
        return host
    }

    func updateNSView(_ host: TerminalHost, context: Context) {
        host.changeTextSize(for: textSizeRequest)
    }

    static func dismantleNSView(_ host: TerminalHost, coordinator: ()) {
        host.leave()
    }
}

final class TerminalHost: NSView {
    private let terminalView = PortalTerminalView(frame: .zero)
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

    init(
        session: SessionID,
        configFile: String?,
        textSize: TerminalTextSize,
        onSize: @escaping (TerminalSize) -> Void,
        onTextSize: @escaping (TerminalTextSize) -> Void,
        onEnd: @escaping @MainActor (SessionStream.End) -> Void
    ) {
        let stream = SessionStream(session: session)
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
        controller = TerminalController(configFilePath: configFile, theme: noTheme)
        super.init(frame: .zero)

        let terminalSession = terminalSession
        stream.onOutput = { data in terminalSession.receive(data) }
        stream.onEnd = { end in
            Task { @MainActor in onEnd(end) }
        }

        terminalView.delegate = self
        terminalView.onUserAction = { [weak self] in
            self?.theUserWorksInTheTerminal()
        }
        terminalView.configuration = TerminalSurfaceOptions(backend: .inMemory(terminalSession), fontSize: textSize.chosen)
        terminalView.controller = controller
        terminalView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(terminalView)
        NSLayoutConstraint.activate([
            terminalView.topAnchor.constraint(equalTo: topAnchor),
            terminalView.leadingAnchor.constraint(equalTo: leadingAnchor),
            terminalView.trailingAnchor.constraint(equalTo: trailingAnchor),
            terminalView.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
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
        window.makeFirstResponder(terminalView)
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
        stream.leave()
    }

    var lastTextSizeRequest: Int?

    func changeTextSize(for request: TextSizeRequest?) {
        guard let request, request.number != lastTextSizeRequest else {
            return
        }
        lastTextSizeRequest = request.number
        terminalView.performBindingAction(request.step.engineAction)
    }
}

extension TerminalHost: TerminalSurfaceGridResizeDelegate, TerminalSurfaceOpenURLHandlingDelegate, TerminalSurfaceFontSizeDelegate, TerminalSurfaceFocusDelegate {
    // The engine also reports the focus for the terminal of a window in the background, because
    // that terminal is the first responder of its window. The user is not at such a window.
    func terminalDidChangeFocus(_ focused: Bool) {
        stream.focusChanged(to: focused && window?.isKeyWindow == true)
    }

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
    // text of the screen. It opens no other link.
    func terminalShouldHandleOpenURL(_ url: String, kind: TerminalOpenURLKind) -> Bool {
        switch kind {
        case .text, .html:
            return false
        case .osc8, .unknown:
            LinkOpener.open(url, in: window)
            return true
        }
    }

    // A terminal without a choice of the user starts with the size of the config. That first
    // report is the exact size, also for a config file without a text size. After that, the size
    // of the config is no choice. So after Cmd+0, a new size in the config file applies again.
    func terminalDidChangeFontSize(_ fontSize: Float) {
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
