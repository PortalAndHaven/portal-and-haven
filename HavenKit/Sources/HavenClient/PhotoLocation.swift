import Foundation
import ImageIO
import UniformTypeIdentifiers

// A photo holds the place where it was made. The AI tool in the session has no need for that place, so
// Portal takes it out before the photo goes.
public enum PhotoLocation {
    // The formats of a camera and of a picture of the screen. ImageIO cannot take the place out of a
    // different one, such as WebP or a raw photo, so such a file stays as it is.
    private static let formats: [UTType] = [.jpeg, .heic, .heif, .tiff, .png]
    private static let quality = 0.95

    // The same bytes for a file with no place and for a file that is no image. Nil when the place stays in
    // each try.
    public static func removed(from data: Data) -> Data? {
        guard
            let source = CGImageSourceCreateWithData(data as CFData, nil),
            let type = (CGImageSourceGetType(source) as String?).flatMap({ UTType($0) }),
            formats.contains(type),
            isIn(source)
        else {
            return data
        }
        return [copy, drawing].lazy.compactMap { $0(source, type) }.first { !isIn($0) }
    }

    static func isIn(_ data: Data) -> Bool {
        CGImageSourceCreateWithData(data as CFData, nil).map(isIn) ?? false
    }

    private static func isIn(_ source: CGImageSource) -> Bool {
        (0..<CGImageSourceGetCount(source)).contains { index in
            let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
            return properties?[kCGImagePropertyGPSDictionary] != nil
        }
    }

    // The pixels stay exactly as they are. ImageIO tells that this worked for a PNG too, and the place is
    // then still there. So the caller looks at the result.
    private static func copy(of source: CGImageSource, as type: UTType) -> Data? {
        written(as: type) { destination in
            var options: [CFString: Any] = [kCGImageMetadataShouldExcludeGPS: true]
            options[kCGImageDestinationMetadata] = CGImageSourceCopyMetadataAtIndex(source, CGImageSourceGetPrimaryImageIndex(source), nil)
            return CGImageDestinationCopyImageSource(destination, source, options as CFDictionary, nil)
        }
    }

    // A new file with only the pixels and the way to turn them. A PNG loses nothing by this.
    private static func drawing(of source: CGImageSource, as type: UTType) -> Data? {
        let index = CGImageSourceGetPrimaryImageIndex(source)
        guard let image = CGImageSourceCreateImageAtIndex(source, index, nil) else {
            return nil
        }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
        var kept: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: quality]
        kept[kCGImagePropertyOrientation] = properties?[kCGImagePropertyOrientation]
        return written(as: type) { destination in
            CGImageDestinationAddImage(destination, image, kept as CFDictionary)
            return CGImageDestinationFinalize(destination)
        }
    }

    private static func written(as type: UTType, _ write: (CGImageDestination) -> Bool) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil), write(destination) else {
            return nil
        }
        return data as Data
    }
}
