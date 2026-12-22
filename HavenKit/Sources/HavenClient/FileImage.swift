import CoreGraphics
import Foundation
import ImageIO

// An image for the screen. A file of some MB can have so many pixels that they do not fit in the
// memory of an iPhone. Such an image is read at a smaller size.
public enum FileImage {
    // About 200 MB in memory.
    private static let mostPixels = 48_000_000.0
    // The graphics chip draws no image with a longer side.
    private static let longestSide = 16_384.0

    // Nil for a file that is no image. The image is upright, also when the camera was not.
    public static func load(_ url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            return nil
        }
        let index = CGImageSourceGetPrimaryImageIndex(source)
        let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
        guard let width = properties?[kCGImagePropertyPixelWidth] as? Double, let height = properties?[kCGImagePropertyPixelHeight] as? Double else {
            return nil
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: side(width: width, height: height),
            kCGImageSourceShouldCacheImmediately: true,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, index, options as CFDictionary)
    }

    // The pixels of the longest side.
    static func side(width: Double, height: Double) -> Int {
        let side = max(width, height)
        let tooMany = max(1, (width * height / mostPixels).squareRoot())
        return max(1, Int(min(side / tooMany, longestSide)))
    }
}
