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
    let onSize: (TerminalSize) -> Void
    let onEnd: @MainActor (SessionStream.End) -> Void

    func makeNSView(context: Context) -> TerminalHost {
        TerminalHost(session: session, configFile: configFile, onSize: onSize, onEnd: onEnd)
    }

    func updateNSView(_ host: TerminalHost, context: Context) {}

    static func dismantleNSView(_ host: TerminalHost, coordinator: ()) {
        host.leave()
    }
}

final class TerminalHost: NSView {
    private let terminalView = TerminalView(frame: .zero)
    private let stream: SessionStream
    private let terminalSession: InMemoryTerminalSession
    private let controller: TerminalController
    private let onSize: (TerminalSize) -> Void

    init(session: SessionID, configFile: String?, onSize: @escaping (TerminalSize) -> Void, onEnd: @escaping @MainActor (SessionStream.End) -> Void) {
        let stream = SessionStream(session: session)
        self.stream = stream
        self.onSize = onSize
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
        terminalView.configuration = TerminalSurfaceOptions(backend: .inMemory(terminalSession))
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
        window?.makeFirstResponder(terminalView)
    }

    func leave() {
        stream.leave()
    }
}

extension TerminalHost: TerminalSurfaceGridResizeDelegate, TerminalSurfaceOpenURLDelegate {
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

    func terminalDidRequestOpenURL(_ url: String, kind: TerminalOpenURLKind) {
        guard let link = URL(string: url), ["http", "https"].contains(link.scheme) else {
            return
        }
        NSWorkspace.shared.open(link)
    }
}
