import AppKit
import SwiftUI

// The name of a session, a group or a project as a field in its row of the sidebar, as in the
// three drawings "Rename in the sidebar". The field has the keyboard from its start, with the name
// selected. Return saves the name. A click outside the field saves it too, as in Finder. Esc stops
// with no change.
//
// A text field of SwiftUI cannot do this: it has the selection color of the system and it does
// not tell which key ended the typing.
struct RowNameField: NSViewRepresentable {
    let name: String
    // The weight of the name in its row, so the text does not change when the field opens.
    var weight: NSFont.Weight = .regular
    let save: (String) -> Void
    let cancel: () -> Void

    // The selection of the drawing, the same in the light and the dark look.
    fileprivate static let selection = NSColor(srgbRed: 0x8A / 255, green: 0x55 / 255, blue: 0xF5 / 255, alpha: 0x4D / 255)

    func makeCoordinator() -> Coordinator {
        Coordinator(save: save, cancel: cancel)
    }

    func makeNSView(context: Context) -> RowNameTextField {
        let field = RowNameTextField(string: name)
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: 13, weight: weight)
        field.textColor = NSColor(Palette.label)
        field.usesSingleLineMode = true
        field.lineBreakMode = .byClipping
        field.cell?.isScrollable = true
        field.cell?.wraps = false
        field.delegate = context.coordinator
        field.setAccessibilityLabel("Name")
        return field
    }

    func updateNSView(_ field: RowNameTextField, context: Context) {
        context.coordinator.save = save
        context.coordinator.cancel = cancel
    }

    // The field takes the width of its place in the row, also for a long name.
    func sizeThatFits(_ proposal: ProposedViewSize, nsView field: RowNameTextField, context: Context) -> CGSize? {
        let own = field.intrinsicContentSize
        return CGSize(width: proposal.width ?? own.width, height: own.height)
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var save: (String) -> Void
        var cancel: () -> Void
        // The end of the typing removes the field, and the field then reports that it lost the
        // keyboard. That report must save nothing more.
        private var isDone = false

        init(save: @escaping (String) -> Void, cancel: @escaping () -> Void) {
            self.save = save
            self.cancel = cancel
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            switch selector {
            case #selector(NSResponder.insertNewline(_:)):
                end(control) { save(textView.string) }
            case #selector(NSResponder.cancelOperation(_:)):
                end(control) { cancel() }
            default:
                return false
            }
            return true
        }

        // The field lost the keyboard: a click outside it, or the Tab key. That click can give
        // the keyboard to a different view, such as the search field. When no view took it, the
        // terminal gets it back.
        func controlTextDidEndEditing(_ notification: Notification) {
            guard !isDone, let field = notification.object as? NSTextField else {
                return
            }
            isDone = true
            let window = field.window
            save(field.stringValue)
            DispatchQueue.main.async {
                if let window, window.firstResponder === window {
                    Self.giveTheKeyboardToTheTerminal(of: window)
                }
            }
        }

        private func end(_ control: NSControl, _ result: () -> Void) {
            guard !isDone else {
                return
            }
            isDone = true
            let window = control.window
            result()
            Self.giveTheKeyboardToTheTerminal(of: window)
        }

        // After the rename the user types in the session again.
        private static func giveTheKeyboardToTheTerminal(of window: NSWindow?) {
            window?.makeFirstResponder(window?.contentView?.firstDescendant(of: PortalTerminalView.self))
        }
    }
}

final class RowNameTextField: NSTextField {
    private var monitor: Any?

    override class var cellClass: AnyClass? {
        get { AccentFieldCell.self }
        set {}
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        stopWatching()
        guard let window else {
            return
        }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] event in
            self?.mouseWentDown(event)
            return event
        }
        // A text field that gets the keyboard selects its text.
        window.makeFirstResponder(self)
    }

    private func stopWatching() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
        }
        monitor = nil
    }

    // Most of the sidebar takes no keyboard, so a click there would leave the field open. The
    // field gives the keyboard away at each click outside its box, and that saves the name. The
    // click itself goes on to its view.
    private func mouseWentDown(_ event: NSEvent) {
        guard let window, event.window === window, currentEditor() != nil else {
            return
        }
        let box = bounds.insetBy(dx: -RowNameBox.textInset, dy: -RowNameBox.textInset)
        if !box.contains(convert(event.locationInWindow, from: nil)) {
            window.makeFirstResponder(nil)
        }
    }
}

// The sizes of the box around the field in the drawing.
enum RowNameBox {
    static let height: CGFloat = 22
    // The room between the edge of the box and the text. The editor of the field draws the text
    // at the edge of the field, so this is also the room around the field.
    static let textInset: CGFloat = 5
    // The room between the box and the icon before it. A row has 8 points before its name, and
    // the box starts 5 points before the name. So the name stays where it was. The arrow of a
    // group row and a project row is this far after the box.
    static let gap: CGFloat = 8 - textInset
}

// The cell of a field with the selection color and the cursor color of the drawings. It has its own
// editor for that. The window has one editor for each other field, and a change of that one would
// show in those fields too.
final class AccentFieldCell: NSTextFieldCell {
    private lazy var editor: NSTextView = {
        let editor = NSTextView()
        editor.isFieldEditor = true
        editor.isRichText = false
        editor.selectedTextAttributes = [.backgroundColor: RowNameField.selection]
        editor.insertionPointColor = NSColor(Palette.accent)
        return editor
    }()

    override func fieldEditor(for controlView: NSView) -> NSTextView? {
        editor
    }
}

private extension NSView {
    func firstDescendant<Found: NSView>(of type: Found.Type) -> Found? {
        for view in subviews {
            if let found = view as? Found ?? view.firstDescendant(of: type) {
                return found
            }
        }
        return nil
    }
}
