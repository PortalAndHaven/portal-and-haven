import AppKit
import HavenCore

// Opens a link that the user clicked in a terminal. TerminalLink has the rule for each kind of
// link. The kinds that the user permitted stay on this device.
@MainActor
enum LinkOpener {
    private static let permittedKey = "linkSchemesThatOpen"
    private static let linkBoxSize = NSSize(width: 228, height: 76)
    private static var openQuestion: NSAlert?

    private static var permittedSchemes: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: permittedKey) ?? []) }
        set { UserDefaults.standard.set(newValue.sorted(), forKey: permittedKey) }
    }

    static func open(_ text: String, in window: NSWindow?) {
        switch TerminalLink(text, permittedSchemes: permittedSchemes) {
        case .open(let link):
            NSWorkspace.shared.open(link)
        case .ask(let link, let scheme):
            ask(about: link, scheme: scheme, in: window)
        case nil:
            break
        }
    }

    // A locked Portal shows no link of a session.
    static func closeTheQuestion() {
        guard let question = openQuestion?.window else {
            return
        }
        question.sheetParent?.endSheet(question, returnCode: .cancel)
    }

    private static func ask(about link: URL, scheme: String, in window: NSWindow?) {
        guard let app = NSWorkspace.shared.urlForApplication(toOpen: link) else {
            NSSound.beep()
            return
        }
        guard let window, window.attachedSheet == nil else {
            return
        }

        let appName = app.deletingPathExtension().lastPathComponent
        let alert = NSAlert()
        alert.messageText = "Open this link?"
        alert.informativeText = "This link opens the app “\(appName)”. The program in this session created it. Only open it if you know what it does."
        alert.accessoryView = linkBox(with: link.absoluteString)
        alert.addButton(withTitle: "Open")
        alert.addButton(withTitle: "Cancel")
        alert.showsSuppressionButton = true
        alert.suppressionButton?.title = "Always open \(scheme) links"

        openQuestion = alert
        alert.beginSheetModal(for: window) { response in
            openQuestion = nil
            guard response == .alertFirstButtonReturn else {
                return
            }
            if alert.suppressionButton?.state == .on {
                permittedSchemes.insert(scheme)
            }
            NSWorkspace.shared.open(link)
        }
    }

    // The user must be able to read the full link, also a long one. A program can put the part
    // that does something at the end. So the link is in a box that scrolls.
    private static func linkBox(with link: String) -> NSView {
        let box = NSTextView.scrollableTextView()
        box.frame = NSRect(origin: .zero, size: linkBoxSize)
        box.hasVerticalScroller = true
        box.borderType = .bezelBorder

        if let text = box.documentView as? NSTextView {
            text.string = link
            text.isEditable = false
            // A text view that the user can select gets the keyboard when the question opens.
            // AppKit then scrolls a long link to its middle. The user must see the start first.
            text.isSelectable = false
            text.font = .monospacedSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
            text.textContainerInset = NSSize(width: 2, height: 4)
            text.setAccessibilityLabel("Link")
        }
        return box
    }
}
