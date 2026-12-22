import CoreGraphics
import Foundation
import HavenClient
import ImageIO
import Testing
import UniformTypeIdentifiers

struct ImageFormatTests {
    private func image(_ type: UTType, orientation: Int = 1) throws -> Data {
        let context = try #require(CGContext(data: nil, width: 40, height: 20, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 40, height: 20))
        let image = try #require(context.makeImage())
        let data = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, [kCGImagePropertyOrientation: orientation] as CFDictionary)
        #expect(CGImageDestinationFinalize(destination))
        return data as Data
    }

    @Test func aHEICPhotoBecomesAJPEGThatIsTurnedTheSameWay() throws {
        let photo = try image(.heic, orientation: 6)

        let bytes = try #require(ImageFormat.readableBytes(of: photo, type: .heic))

        let source = try #require(CGImageSourceCreateWithData(bytes as CFData, nil))
        let properties = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        #expect(CGImageSourceGetType(source) as String? == UTType.jpeg.identifier)
        #expect(properties[kCGImagePropertyOrientation] as? Int == 6)
        #expect(properties[kCGImagePropertyPixelWidth] as? Int == 40)
    }

    @Test(arguments: [UTType.png, .jpeg, .gif])
    func aReadableImageKeepsItsBytes(type: UTType) throws {
        let data = try image(type)

        #expect(ImageFormat.readableBytes(of: data, type: type) == data)
    }

    @Test func dataThatIsNoImageGivesNothing() {
        #expect(ImageFormat.readableBytes(of: Data("text".utf8), type: .heic) == nil)
    }

    @Test(arguments: [
        ("IMG_1234", UTType.heic, "IMG_1234.jpeg"),
        ("IMG_1234.HEIC", .heic, "IMG_1234.jpeg"),
        ("Screenshot 3.12", .png, "Screenshot 3.12.png"),
        ("", .png, "image.png"),
        (nil, .webP, "image.webp"),
    ] as [(String?, UTType, String)])
    func theNameHasTheExtensionOfTheBytes(suggested: String?, type: UTType, name: String) {
        #expect(ImageFormat.fileName(suggested: suggested, type: type) == name)
    }

    @Test(arguments: [
        ("https://example.com/photo.png", true),
        (" http://example.com \n", true),
        ("see https://example.com", false),
        ("Worker:04", false),
        ("", false),
    ])
    func onlyAWebAddressIsAWebLink(text: String, isLink: Bool) {
        #expect(WebLink.isOnly(text) == isLink)
    }
}
