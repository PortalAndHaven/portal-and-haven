import Foundation
import ImageIO
import UniformTypeIdentifiers

// The image formats that a program in a session can read. Claude Code reads PNG, JPEG, GIF and
// WebP. A photo of an iPhone is often HEIC, which it cannot read.
public enum ImageFormat {
    public static let readable: [UTType] = [.png, .jpeg, .gif, .webP]
    private static let quality = 0.9

    // Such as "IMG_1234.jpeg" for the photo "IMG_1234.HEIC". Without a name, it is "image".
    public static func fileName(suggested: String?, type: UTType) -> String {
        let given = (suggested ?? "") as NSString
        let base = UTType(filenameExtension: given.pathExtension)?.conforms(to: .image) == true ? given.deletingPathExtension : given as String
        let sent = readable.contains(type) ? type : .jpeg
        return "\(base.isEmpty ? "image" : base).\(sent.preferredFilenameExtension ?? "jpeg")"
    }

    // The bytes that go to the program: a readable image as it is, and each other image as a JPEG.
    // Nil when the data is no image.
    public static func readableBytes(of data: Data, type: UTType) -> Data? {
        readable.contains(type) ? data : jpeg(of: data)
    }

    // The source goes to the JPEG with its properties. One of them says how to turn the photo.
    private static func jpeg(of data: Data) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) > 0 else {
            return nil
        }
        let result = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(result, UTType.jpeg.identifier as CFString, 1, nil) else {
            return nil
        }
        let properties = [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary
        CGImageDestinationAddImageFromSource(destination, source, CGImageSourceGetPrimaryImageIndex(source), properties)
        guard CGImageDestinationFinalize(destination) else {
            return nil
        }
        return result as Data
    }
}
