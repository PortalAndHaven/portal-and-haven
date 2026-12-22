import UniformTypeIdentifiers

// What Portal for the iPhone sends of an item that iOS gives it: from the photo library, from the
// clipboard or from a drop. iOS offers one item in more than one type.
public enum ProvidedFile {
    // Nil for an item that is a text, a link or a folder. The terminal gets those as text.
    //
    // An image wins from the text and the address that a browser adds to it. A format that a
    // program in the session can read wins from the other formats of the same image.
    public static func type(among identifiers: [String]) -> UTType? {
        let types = identifiers.compactMap { UTType($0) }
        let images = types.filter(isPicture)
        if let image = images.first(where: ImageFormat.readable.contains) ?? images.first {
            return image
        }
        guard !types.contains(where: { $0.conforms(to: .text) && !$0.conforms(to: .svg) }) else {
            return nil
        }
        return types.first { !$0.isDynamic && $0.conforms(to: .data) && !$0.conforms(to: .url) }
    }

    // False for an SVG: it is a text file, and iOS cannot make a JPEG of it.
    public static func isPicture(_ type: UTType) -> Bool {
        type.conforms(to: .image) && !type.conforms(to: .svg)
    }

    public static func name(suggested: String?, type: UTType) -> String {
        guard !isPicture(type) else {
            return ImageFormat.fileName(suggested: suggested, type: type)
        }
        let given = suggested ?? ""
        let name = given.isEmpty ? "file" : given
        guard let known = type.preferredFilenameExtension, UTType(filenameExtension: (name as NSString).pathExtension)?.isDynamic != false else {
            return name
        }
        return "\(name).\(known)"
    }
}
