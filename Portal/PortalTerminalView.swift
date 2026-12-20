import AppKit
import GhosttyTerminal
import HavenClient
import UniformTypeIdentifiers

// The terminal view of Portal. It adds two things to the view of the engine.
//
// Cmd+V with an image on the clipboard: the engine pastes only text. Portal writes the image to a
// file and pastes the path of the file, as the engine does for an image that the user drops on the
// terminal. A program such as Claude Code then reads the file.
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

    override func mouseDown(with event: NSEvent) {
        onUserAction()
        super.mouseDown(with: event)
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
        if Self.isPasteKey(event), window?.firstResponder === self, pasteImage(from: .general) {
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
        if !pasteImage(from: .general) {
            super.paste(sender)
        }
    }

    // False for a clipboard that the engine pastes itself: text or a file.
    func pasteImage(from pasteboard: NSPasteboard) -> Bool {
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
            if !pasteWithProtection(text: PastedImage.shellWord(for: file)) {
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
    // These formats go to the file as they are, as in the engine for a dropped image. Each other
    // format becomes a PNG.
    private static let keptTypes: [UTType] = [.png, .jpeg, .gif, .webP]
    private static let charactersWithoutEscape = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "/._-+:@%,="))

    private let data: Data
    // Nil for data that must become a PNG first.
    private let keptType: UTType?

    // Nil for a clipboard without an image. Also nil when the clipboard has a file or a text,
    // because the engine pastes those. A file from Finder has an image too, its icon. A text that
    // is only a web link is no reason: a browser can add the address of an image that it copies.
    init?(on pasteboard: NSPasteboard) {
        let text = (pasteboard.string(forType: .string) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard pasteboard.string(forType: .fileURL) == nil, text.isEmpty || Self.isWebLink(text) else {
            return nil
        }

        for type in Self.keptTypes {
            if let data = pasteboard.data(forType: NSPasteboard.PasteboardType(type.identifier)) {
                self.data = data
                keptType = type
                return
            }
        }
        guard let tiff = pasteboard.data(forType: .tiff) ?? NSImage(pasteboard: pasteboard)?.tiffRepresentation else {
            return nil
        }
        data = tiff
        keptType = nil
    }

    // The new file, or nil when the image cannot be written. The file is in the folder of the
    // engine for dropped files, with the same permissions. The engine removes a file there after
    // 24 hours.
    func store(in folder: URL) -> URL? {
        guard let bytes = keptType == nil ? NSBitmapImageRep(data: data)?.representation(using: .png, properties: [:]) : data else {
            return nil
        }
        let name = "pasted-image-\(UUID().uuidString.prefix(8).lowercased())"
        let file = folder
            .appending(path: name, directoryHint: .notDirectory)
            .appendingPathExtension((keptType ?? .png).preferredFilenameExtension ?? "png")
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o755])
            try bytes.write(to: file, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path(percentEncoded: false))
        } catch {
            return nil
        }
        return file
    }

    static func shellWord(for file: URL) -> String {
        var result = String.UnicodeScalarView()
        for scalar in file.path(percentEncoded: false).unicodeScalars {
            if !charactersWithoutEscape.contains(scalar) {
                result.append("\\")
            }
            result.append(scalar)
        }
        return String(result)
    }

    private static func isWebLink(_ text: String) -> Bool {
        guard !text.contains(where: \.isWhitespace), let scheme = URL(string: text)?.scheme?.lowercased() else {
            return false
        }
        return scheme == "http" || scheme == "https"
    }
}
