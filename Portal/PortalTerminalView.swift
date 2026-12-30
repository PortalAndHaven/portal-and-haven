import AppKit
import GhosttyTerminal
import HavenClient
import UniformTypeIdentifiers

// The terminal view of Portal. It adds three things to the view of the engine.
//
// An image that the user pastes or drops: it has no path, and the engine pastes only text. So the
// image goes to the Haven of the session, which keeps it as a file, and Portal pastes the path of
// that file. A program such as Claude Code then reads the file.
//
// A file for a session of a Haven on a different Mac: a program there cannot open a file of this
// Mac. So the file goes to that Haven in the same way.
//
// Cmd+K, the clear key: the engine clears only its own terminal. Haven keeps the output of the
// session, and each window that opens later shows it again. So Portal asks Haven for the clear.
final class PortalTerminalView: TerminalView {
    // True for the session of a different person. The user can scroll and change the text size. There is no
    // selection, no copy, no link, no paste and no drop. `EngineLines.ofASharedSession` has the keys.
    var onlyLooks = false
    // True while an image goes to its file. A key that repeats then makes no second file.
    private var storesAnImage = false
    // The user clicked or scrolled in the terminal. A key needs no call: Haven sees each key.
    var onUserAction: () -> Void = {}
    // The user pressed the clear key. False when Haven cannot do the clear. The key then goes to
    // the engine, which clears this terminal as before.
    var onClearKey: () -> Bool = { false }
    // Takes the files that must go to the Haven of the session. Nil for a Haven on this Mac that
    // takes no files. Portal and the engine then write an image to a file themselves.
    var onFiles: (([OutgoingFile]) -> Void)?
    // A program in such a session opens a file of this Mac by its own path.
    var sessionIsOnThisMac = false
    // The place of the last click. The engine tells the link of a click, and not its place.
    private(set) var clickedPoint: NSPoint?
    // The user clicked with Cmd, and the engine has no link there. It knows no path such as
    // "README.md" or "docs/My notes.md".
    var onClickWithoutALink: () -> Void = {}
    // The engine tells its link during the click.
    var theClickHasALink = false

    // The engine starts a selection with a press of the mouse. So it gets no press for a session that only
    // shows. The terminal still takes the keyboard, for the keys of a scroll.
    private func takesThePress() -> Bool {
        guard onlyLooks else {
            return true
        }
        window?.makeFirstResponder(self)
        return false
    }

    override func mouseDown(with event: NSEvent) {
        guard takesThePress() else {
            return
        }
        onUserAction()
        clickedPoint = convert(event.locationInWindow, from: nil)
        super.mouseDown(with: event)
    }

    override func mouseUp(with event: NSEvent) {
        guard !onlyLooks else {
            return
        }
        theClickHasALink = false
        super.mouseUp(with: event)
        // A program that takes the mouse got this click.
        guard isAClickWithCommand(event), !theClickHasALink, !isMouseCaptured else {
            return
        }
        onClickWithoutALink()
    }

    // False at the end of a drag, which selects a text.
    private func isAClickWithCommand(_ event: NSEvent) -> Bool {
        let keys = event.modifierFlags.intersection([.command, .shift, .option, .control])
        let point = convert(event.locationInWindow, from: nil)
        guard keys == .command, let clickedPoint else {
            return false
        }
        return abs(point.x - clickedPoint.x) < 4 && abs(point.y - clickedPoint.y) < 4
    }

    override func rightMouseDown(with event: NSEvent) {
        guard takesThePress() else {
            return
        }
        onUserAction()
        super.rightMouseDown(with: event)
    }

    override func rightMouseUp(with event: NSEvent) {
        if !onlyLooks {
            super.rightMouseUp(with: event)
        }
    }

    override func otherMouseDown(with event: NSEvent) {
        guard takesThePress() else {
            return
        }
        onUserAction()
        super.otherMouseDown(with: event)
    }

    override func otherMouseUp(with event: NSEvent) {
        if !onlyLooks {
            super.otherMouseUp(with: event)
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        onlyLooks ? nil : super.menu(for: event)
    }

    override func scrollWheel(with event: NSEvent) {
        onUserAction()
        super.scrollWheel(with: event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if onlyLooks, Self.isPasteKey(event) || Self.isClearKey(event), window?.firstResponder === self {
            return true
        }
        if Self.isPasteKey(event), window?.firstResponder === self, pasteFiles(from: .general, isRepeat: event.isARepeat) {
            return true
        }
        if Self.isClearKey(event), window?.firstResponder === self, onClearKey() {
            return true
        }
        // The engine takes each key that Ghostty binds, also a key of an action of the Ghostty
        // app that Portal does not have. A menu item of Portal with that key would never run.
        // With `false` here, macOS gives the key to the menu bar next.
        if MainMenuKeys.owner(of: event) == .menu {
            return false
        }
        return super.performKeyEquivalent(with: event)
    }

    // Each copy of the engine goes through this function.
    @discardableResult
    override func copySelectedTextToPasteboard() -> Bool {
        !onlyLooks && super.copySelectedTextToPasteboard()
    }

    @IBAction override func selectAll(_ sender: Any?) {
        if !onlyLooks {
            super.selectAll(sender)
        }
    }

    // The item Paste of the Edit menu.
    @IBAction override func paste(_ sender: Any?) {
        guard !onlyLooks else {
            return
        }
        if !pasteFiles(from: .general) {
            super.paste(sender)
        }
    }

    // False for a clipboard that the engine pastes itself: a text, or a file for a session on this
    // Mac.
    func pasteFiles(from pasteboard: NSPasteboard, isRepeat: Bool = false) -> Bool {
        guard let onFiles else {
            return pasteImage(from: pasteboard)
        }
        let files = filesForHaven(on: pasteboard, image: PastedImage(on: pasteboard))
        guard !files.isEmpty else {
            return false
        }
        // A key that the user holds down sends the files one time.
        if !isRepeat {
            onFiles(files)
        }
        return true
    }

    // The engine takes a drop of a text and of a web link. It decides what the pointer shows
    // during the drag, and it takes the same images.
    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        guard !onlyLooks else {
            return false
        }
        guard let onFiles else {
            return super.performDragOperation(sender)
        }
        let files = filesForHaven(on: sender.draggingPasteboard, image: PastedImage(droppedOn: sender.draggingPasteboard))
        guard !files.isEmpty else {
            return super.performDragOperation(sender)
        }
        onFiles(files)
        return true
    }

    // Empty when the engine must take the clipboard or the drop itself.
    private func filesForHaven(on pasteboard: NSPasteboard, image: @autoclosure () -> PastedImage?) -> [OutgoingFile] {
        let files = Self.files(on: pasteboard)
        guard files.isEmpty else {
            return sessionIsOnThisMac ? [] : files
        }
        return image().map { [$0.outgoingFile] } ?? []
    }

    private static func files(on pasteboard: NSPasteboard) -> [OutgoingFile] {
        let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
        return (urls ?? []).map(OutgoingFile.init(at:))
    }

    // For a Haven on this Mac that takes no files. False for a clipboard that the engine pastes
    // itself: text or a file.
    private func pasteImage(from pasteboard: NSPasteboard) -> Bool {
        guard let image = PastedImage(on: pasteboard) else {
            return false
        }
        guard !storesAnImage else {
            return true
        }
        storesAnImage = true
        TerminalFileStaging.removeStaleFiles()
        let folder = TerminalFileStaging.directory

        // A large image takes time. The window must not wait for it.
        Task {
            let file = await Task.detached(priority: .userInitiated) { image.store(in: folder) }.value
            storesAnImage = false
            guard let file else {
                return
            }
            if !pasteWithProtection(text: ShellWord.word(for: file.path(percentEncoded: false))) {
                try? FileManager.default.removeItem(at: file)
            }
        }
        return true
    }

    // With Cmd, macOS gives the Latin letter also for a keyboard layout without Latin letters.
    private static func isPasteKey(_ event: NSEvent) -> Bool {
        isKey("v", withOnlyCommand: event)
    }

    // The key that the engine binds to its clear of the screen.
    private static func isClearKey(_ event: NSEvent) -> Bool {
        isKey("k", withOnlyCommand: event)
    }

    private static func isKey(_ letter: String, withOnlyCommand event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
        return event.type == .keyDown && modifiers == .command && event.characters?.lowercased() == letter
    }
}

extension PortalTerminalView: NSMenuItemValidation {
    private static let itemsOfTheEditMenu: Set<Selector> = [#selector(copy(_:)), #selector(paste(_:)), #selector(selectAll(_:))]

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        guard onlyLooks, let action = item.action else {
            return true
        }
        return !Self.itemsOfTheEditMenu.contains(action)
    }
}

// The image of a clipboard that Portal pastes as a file. It is not bound to the main thread,
// because the write of the file runs in the background.
nonisolated struct PastedImage: Sendable {
    private let data: Data
    // One of the readable formats, which go to the file as they are. Nil for data that must become
    // a PNG first.
    private let keptType: UTType?

    // Nil for a clipboard without an image. Also nil when the clipboard has a file or a text,
    // because the engine pastes those. A file from Finder has an image too, its icon. A text that
    // is only a web link is no reason: a browser can add the address of an image that it copies.
    init?(on pasteboard: NSPasteboard) {
        let text = (pasteboard.string(forType: .string) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard pasteboard.string(forType: .fileURL) == nil, text.isEmpty || WebLink.isOnly(text) else {
            return nil
        }

        if let image = PastedImage(droppedOn: pasteboard) {
            self = image
            return
        }
        guard let tiff = NSImage(pasteboard: pasteboard)?.tiffRepresentation else {
            return nil
        }
        data = tiff
        keptType = nil
    }

    // An image that the user drags, for example out of a browser. The image wins from the address
    // and the text that come with it, as in the engine.
    init?(droppedOn pasteboard: NSPasteboard) {
        for type in ImageFormat.readable {
            if let data = pasteboard.data(forType: NSPasteboard.PasteboardType(type.identifier)) {
                self.data = data
                keptType = type
                return
            }
        }
        guard let tiff = pasteboard.data(forType: .tiff) else {
            return nil
        }
        data = tiff
        keptType = nil
    }

    // A PNG of a large image takes time, so it is made when the file goes.
    var outgoingFile: OutgoingFile {
        OutgoingFile(name: "image.\(fileExtension)", isImage: true) { bytes }
    }

    private var fileExtension: String {
        (keptType ?? .png).preferredFilenameExtension ?? "png"
    }

    // Nil when the data is no image. The bytes have no place where a photo was made.
    private var bytes: Data? {
        (keptType == nil ? NSBitmapImageRep(data: data)?.representation(using: .png, properties: [:]) : data)
            .flatMap(PhotoLocation.removed)
    }

    // The new file, or nil when the image cannot be written. The file is in the folder of the
    // engine for dropped files, with the same permissions. The engine removes a file there after
    // 24 hours.
    func store(in folder: URL) -> URL? {
        guard let bytes else {
            return nil
        }
        let name = "pasted-image-\(UUID().uuidString.prefix(8).lowercased())"
        let file = folder
            .appending(path: name, directoryHint: .notDirectory)
            .appendingPathExtension(fileExtension)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o755])
            try bytes.write(to: file, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path(percentEncoded: false))
        } catch {
            return nil
        }
        return file
    }
}
