import AppKit
import GhosttyTerminal
import SwiftUI

// The field "Preview" of the settings: three lines of a session, drawn by the engine with the
// colors and the font of the Ghostty config of a Haven and with the text size of this Mac.
struct TerminalPreview: NSViewRepresentable {
    let configFile: String?
    // Nil for the size of the config.
    let textSize: Float?
    let onHeight: (CGFloat) -> Void

    func makeNSView(context: Context) -> TerminalPreviewHost {
        TerminalPreviewHost(configFile: configFile, textSize: textSize, onHeight: onHeight)
    }

    func updateNSView(_ host: TerminalPreviewHost, context: Context) {
        host.show(textSize: textSize)
    }
}

final class TerminalPreviewHost: NSView {
    // The space around the lines, as in the drawing "Settings · Mac · Appearance".
    static let padding: CGFloat = 14
    private static let lineCount: CGFloat = 3
    // The lines of the drawing. The cursor is hidden, because nobody types here. A line that is
    // longer than the preview is cut at the right and takes no second row.
    private static let text = "\u{1b}[?25l\u{1b}[?7l~/acme-booking-api % php artisan test\r\n\u{1b}[32mPASS  PaymentRetryTest\u{1b}[0m\r\n\u{1b}[90mTests: 12 passed (31 assertions)\u{1b}[0m"
    // Empties the screen and the lines above it, and puts the cursor at the top.
    private static let clear = "\u{1b}[3J\u{1b}[2J\u{1b}[H"

    private let terminalView = PreviewTerminalView(frame: .zero)
    private let session: InMemoryTerminalSession
    private let controller: TerminalController
    private let onHeight: (CGFloat) -> Void
    private var shownTextSize: Float?
    private var shownRows: UInt16?

    init(configFile: String?, textSize: Float?, onHeight: @escaping (CGFloat) -> Void) {
        self.onHeight = onHeight
        shownTextSize = textSize
        session = InMemoryTerminalSession(write: { _ in }, resize: { _ in })
        // Without a theme of its own, the engine uses the colors of the config file. The space
        // around the lines has the background color of the terminal.
        let noTheme = TerminalTheme(light: TerminalConfiguration(), dark: TerminalConfiguration())
        let padding = TerminalConfiguration {
            $0.withCustom("window-padding-x", "\(Int(Self.padding))")
            $0.withCustom("window-padding-y", "\(Int(Self.padding))")
        }
        controller = TerminalController(configSource: configFile.map { .file($0) } ?? .none, theme: noTheme, terminalConfiguration: padding)
        super.init(frame: .zero)

        terminalView.delegate = self
        terminalView.configuration = TerminalSurfaceOptions(backend: .inMemory(session), fontSize: textSize)
        terminalView.controller = controller
        terminalView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(terminalView)
        NSLayoutConstraint.activate([
            terminalView.topAnchor.constraint(equalTo: topAnchor),
            terminalView.leadingAnchor.constraint(equalTo: leadingAnchor),
            terminalView.trailingAnchor.constraint(equalTo: trailingAnchor),
            terminalView.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        session.receive(Data(Self.text.utf8))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        terminalView.fitToSize()
    }

    func show(textSize: Float?) {
        guard textSize != shownTextSize else {
            return
        }
        shownTextSize = textSize
        if let textSize {
            terminalView.performBindingAction("set_font_size:\(textSize)")
        } else {
            terminalView.performBindingAction("reset_font_size")
        }
        terminalView.fitToSize()
    }
}

// The preview takes no keyboard. A key in the settings window must not go to it.
private final class PreviewTerminalView: TerminalView {
    override var acceptsFirstResponder: Bool {
        false
    }
}

extension TerminalPreviewHost: TerminalSurfaceGridResizeDelegate {
    // The preview is as high as its three lines with the space around them. A larger text gives
    // fewer rows for a moment, and the first line then leaves the screen. So the lines come again
    // at each new grid. The engine reports a new grid inside the change of the text size, while
    // SwiftUI updates the view. So the new height comes after that update.
    func terminalDidResize(_ size: TerminalGridMetrics) {
        let scale = max(window?.backingScaleFactor ?? 2, 1)
        let lineHeight = CGFloat(size.cellHeightPixels) / scale
        guard lineHeight > 0 else {
            return
        }
        if size.rows != shownRows {
            shownRows = size.rows
            session.receive(Data((Self.clear + Self.text).utf8))
        }
        let height = (Self.padding * 2 + lineHeight * Self.lineCount).rounded(.up)
        let onHeight = onHeight
        DispatchQueue.main.async {
            onHeight(height)
        }
    }
}
