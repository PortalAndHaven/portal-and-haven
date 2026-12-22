import AppKit
import GhosttyTerminal
import HavenClient
import UniformTypeIdentifiers

// The terminal view of Portal. It adds three things to the view of the engine.
//
// Cmd+V with an image on the clipboard: the engine pastes only text. Portal writes the image to a
// file and pastes the path of the file, as the engine does for an image that the user drops on the
// terminal. A program such as Claude Code then reads the file.
//
// A session of a Haven on a different Mac: a program there cannot open a file of this Mac. So each
// file and each image that the user pastes or drops goes to that Haven first, and Portal pastes
// the path there.
//
// Cmd+K, the clear key: the engine clears only its own terminal. Haven keeps the output of the
// session, and each window that opens later shows it again. So Portal asks Haven for the clear.
final class PortalTerminalView: TerminalView {
    // True while an image goes to its file. A key that repeats then makes no second file.
    private var storesAnImage = false
    // The user clicked or scrolled in the terminal. A key needs no call: Haven sees each key.
    var onUserAction: () -> Void = {}
    // The user pressed the clear key. False when Haven cannot do the clear. The key then goes to
    // the engine, which clears this terminal as before.
    var onClearKey: () -> Bool = { false }
    // Takes the files that the user pasted or dropped, for a session on a different Mac. Nil for
    // a session on this Mac.
    var onFiles: (([OutgoingFile]) -> Void)?
    // The place of the last click. The engine tells the link of a click, and not its place.
    private(set) var clickedPoint: NSPoint?
    // The user clicked with Cmd, and the engine has no link there. It knows no path such as
    // "README.md" or "docs/My notes.md".
    var onClickWithoutALink: () -> Void = {}
    // The engine tells its link during the click.
    var theClickHasALink = false

    override func mouseDown(with event: NSEvent) {
        onUserAction()
        clickedPoint = convert(event.locationInWindow, from: nil)
        super.mouseDown(with: event)
    }

    override func mouseUp(with event: NSEvent) {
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
        onUserAction()
        super.rightMouseDown(with: event)
    }

    override func otherMouseDown(with event: NSEvent) {
        onUserAction()
        super.otherMouseDown(with: event)
    }

    override func scrollWheel(with event: NSEvent) {
        onUserAction()
        super.scrollWheel(with: event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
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

    // The item Paste of the Edit menu.
    @IBAction override func paste(_ sender: Any?) {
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
        var files = Self.files(on: pasteboard)
        if files.isEmpty, let image = PastedImage(on: pasteboard) {
            files = [image.outgoingFile]
        }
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
        guard let onFiles else {
            return super.performDragOperation(sender)
        }
        var files = Self.files(on: sender.draggingPasteboard)
        if files.isEmpty, let image = PastedImage(droppedOn: sender.draggingPasteboard) {
            files = [image.outgoingFile]
        }
        guard !files.isEmpty else {
            return super.performDragOperation(sender)
        }
        onFiles(files)
        return true
    }

    private static func files(on pasteboard: NSPasteboard) -> [OutgoingFile] {
        let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
        return (urls ?? []).map(OutgoingFile.init(at:))
    }

    // False for a clipboard that the engine pastes itself: text or a file.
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

    // For a Haven on a different Mac. A PNG of a large image takes time, so it is made when the
    // file goes.
    var outgoingFile: OutgoingFile {
        OutgoingFile(name: "image.\(fileExtension)", isImage: true) { bytes }
    }

    private var fileExtension: String {
        (keptType ?? .png).preferredFilenameExtension ?? "png"
    }

    // Nil when the data is no image.
    private var bytes: Data? {
        keptType == nil ? NSBitmapImageRep(data: data)?.representation(using: .png, properties: [:]) : data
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
