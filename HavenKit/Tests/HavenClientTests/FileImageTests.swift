import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import HavenClient

struct FileImageTests {
    @Test(arguments: [
        (393.0, 852.0, 852), (1.0, 1.0, 1), (8000.0, 6000.0, 8000), (12_000.0, 16_000.0, 8000), (1200.0, 30_000.0, 16_384),
    ])
    func aVeryLargeImageGetsASmallerSize(width: Double, height: Double, side: Int) {
        #expect(FileImage.side(width: width, height: height) == side)
    }

    @Test func aPhotoOfATurnedCameraIsUpright() throws {
        let context = try #require(CGContext(data: nil, width: 40, height: 20, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).jpeg")
        defer { try? FileManager.default.removeItem(at: url) }
        let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try #require(context.makeImage()), [kCGImagePropertyOrientation: 6] as CFDictionary)
        #expect(CGImageDestinationFinalize(destination))

        let image = try #require(FileImage.load(url))

        #expect(image.width == 20)
        #expect(image.height == 40)
    }

    @Test func aFileThatIsNoImageGivesNothing() {
        #expect(FileImage.load(URL(filePath: "/etc/hosts")) == nil)
        #expect(FileImage.load(URL(filePath: "/nothing/here.png")) == nil)
    }
}
