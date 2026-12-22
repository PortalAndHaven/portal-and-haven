import AppKit
import HavenClient
import HavenCore
import Observation
import SwiftUI

// The search in the session that the window shows. The menu bar opens it, the box shows it, and
// the terminal of the session does the work.
@Observable
final class SessionFind {
    // The session of the open search. Nil while no search is open.
    private(set) var session: SessionID?
    private(set) var state = FindInSession()
    // One more for each time that the user asks for the search. The field then takes the keyboard.
    private(set) var openCount = 0

    // The terminal in the window. A session gets a new terminal after a lost connection, and the
    // search then continues there.
    @ObservationIgnored weak var terminal: TerminalHost? {
        didSet {
            guard let terminal, terminal !== oldValue, isOpen else {
                return
            }
            if terminal.session == session {
                search(state.text)
            } else {
                forget()
            }
        }
    }

    var isOpen: Bool {
        session != nil
    }

    // False when no terminal shows.
    @discardableResult
    func open() -> Bool {
        guard let terminal else {
            return false
        }
        session = terminal.session
        openCount += 1
        return true
    }

    // The terminal gets the keyboard back.
    func close() {
        guard isOpen else {
            return
        }
        forget()
        terminal?.perform(findAction: FindInSession.endOfTheSearch)
        terminal?.takeTheKeyboard()
    }

    // The session left the window, and its terminal is gone.
    func sessionLeft(_ left: SessionID) {
        if session == left {
            forget()
        }
    }

    private func forget() {
        session = nil
        state = FindInSession()
    }

    func search(_ text: String) {
        let action = state.typed(text)
        terminal?.perform(findAction: action)
    }

    func go(_ direction: FindInSession.Direction) {
        if isOpen, state.hasMatches {
            terminal?.perform(findAction: direction.engineAction)
        }
    }

    // MARK: - The reports of the engine

    func reported(total: Int?) {
        guard isOpen, let action = state.reported(total: total) else {
            return
        }
        terminal?.perform(findAction: action)
    }

    func reported(chosen: Int?) {
        if isOpen {
            state.reported(chosen: chosen)
        }
    }
}

// The box of the drawings "Session · Mac · Find", "· Nothing typed" and "· No results", at the top
// right of the terminal.
struct FindBox: View {
    private static let height: CGFloat = 36
    // The room between the box and the edges of the black area.
    static let margin: CGFloat = 12
    // The terminal starts at the same distance from the edge as the box, so the box covers its own
    // height of the first lines.
    static let coveredHeight = height

    let find: SessionFind

    var body: some View {
        HStack(spacing: 8) {
            Icon(.search, size: 13)
                .foregroundStyle(Palette.secondaryLabel)

            FindField(find: find, openCount: find.openCount)
                .frame(height: 22)

            if let count = find.state.count {
                Text(count)
                    .font(.system(size: 12))
                    .monospacedDigit()
                    .foregroundStyle(Palette.secondaryLabel)
                    .lineLimit(1)
                    .fixedSize()
            }

            HStack(spacing: 2) {
                FindButton(icon: .chevronUp, label: "Older match") { find.go(.older) }
                    .disabled(!find.state.hasMatches)
                FindButton(icon: .chevronDown, label: "Newer match") { find.go(.newer) }
                    .disabled(!find.state.hasMatches)
                FindButton(icon: .x, label: "Close") { find.close() }
            }
        }
        .padding(.leading, 11)
        .padding(.trailing, 7)
        .frame(width: 320, height: Self.height)
        // The shadow is of the shape only. On the whole view, the text also has a shadow on the fill.
        .background {
            RoundedRectangle(cornerRadius: 10)
                .fill(Palette.controlBackground)
                .shadow(color: .black.opacity(0.35), radius: 9, y: 6)
        }
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Palette.controlBorder))
        // A click between two buttons must not go to the terminal below the box.
        .contentShape(.rect(cornerRadius: 10))
        .onTapGesture {}
    }
}

private struct FindButton: View {
    let icon: ImageResource
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Icon(icon, size: 14)
                .foregroundStyle(Palette.label)
                .frame(width: 22, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(LabelOnlyButtonStyle(offOpacity: 0.35))
        .help(label)
        .accessibilityLabel(label)
    }
}

// The field of the box. Return goes to the older match and Shift+Return to the newer one. Esc
// closes the box.
private struct FindField: NSViewRepresentable {
    let find: SessionFind
    // A change gives the keyboard to the field and selects its text.
    let openCount: Int

    func makeCoordinator() -> Coordinator {
        Coordinator(find: find)
    }

    func makeNSView(context: Context) -> FindTextField {
        let field = FindTextField(string: find.state.text)
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: 13)
        field.textColor = NSColor(Palette.label)
        field.placeholderAttributedString = NSAttributedString(
            string: "Find in session",
            attributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor(Palette.secondaryLabel)]
        )
        field.usesSingleLineMode = true
        field.lineBreakMode = .byClipping
        field.cell?.isScrollable = true
        field.cell?.wraps = false
        field.delegate = context.coordinator
        field.setAccessibilityLabel("Find in session")
        context.coordinator.openCount = openCount
        return field
    }

    func updateNSView(_ field: FindTextField, context: Context) {
        if context.coordinator.openCount != openCount {
            context.coordinator.openCount = openCount
            field.window?.makeFirstResponder(field)
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView field: FindTextField, context: Context) -> CGSize? {
        let own = field.intrinsicContentSize
        return CGSize(width: proposal.width ?? own.width, height: own.height)
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        let find: SessionFind
        var openCount = 0

        init(find: SessionFind) {
            self.find = find
        }

        func controlTextDidChange(_ notification: Notification) {
            if let field = notification.object as? NSTextField {
                find.search(field.stringValue)
            }
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            switch selector {
            case #selector(NSResponder.insertNewline(_:)):
                let shift = NSApp.currentEvent?.modifierFlags.contains(.shift) ?? false
                find.go(shift ? .newer : .older)
            case #selector(NSResponder.cancelOperation(_:)):
                find.close()
            default:
                return false
            }
            return true
        }
    }
}

private final class FindTextField: NSTextField {
    override class var cellClass: AnyClass? {
        get { AccentFieldCell.self }
        set {}
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        window?.makeFirstResponder(self)
    }
}
