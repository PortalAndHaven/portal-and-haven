import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import HavenClient

struct PhotoLocationTests {
    // The left half is red and the right half is black.
    private func photo(_ type: UTType, hasAPlace: Bool = true) throws -> Data {
        let context = try #require(CGContext(data: nil, width: 40, height: 20, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 20, height: 20))
        let place: [CFString: Any] = [
            kCGImagePropertyGPSLatitude: 52.37, kCGImagePropertyGPSLatitudeRef: "N",
            kCGImagePropertyGPSLongitude: 4.89, kCGImagePropertyGPSLongitudeRef: "E",
        ]
        var properties: [CFString: Any] = [
            kCGImagePropertyOrientation: 6,
            kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: "2026:12:30 10:00:00"],
        ]
        properties[kCGImagePropertyGPSDictionary] = hasAPlace ? place : nil
        let data = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try #require(context.makeImage()), properties as CFDictionary)
        #expect(CGImageDestinationFinalize(destination))
        return data as Data
    }

    private func pixels(of data: Data) throws -> [UInt8] {
        let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        var pixels = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let context = try #require(CGContext(data: &pixels, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return pixels
    }

    @Test(arguments: [UTType.jpeg, .heic, .tiff, .png])
    func aPhotoLosesOnlyItsPlace(type: UTType) throws {
        let photo = try photo(type)

        let sent = try #require(PhotoLocation.removed(from: photo))

        let source = try #require(CGImageSourceCreateWithData(sent as CFData, nil))
        let properties = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        #expect(PhotoLocation.isIn(photo))
        #expect(!PhotoLocation.isIn(sent))
        #expect(sent.range(of: Data("GPS".utf8)) == nil)
        #expect(CGImageSourceGetType(source) as String? == type.identifier)
        #expect(properties[kCGImagePropertyOrientation] as? Int == 6)
        #expect(try pixels(of: sent) == pixels(of: photo))
    }

    @Test(arguments: [UTType.jpeg, .heic, .tiff, .png, .gif])
    func aPhotoWithNoPlaceKeepsItsBytes(type: UTType) throws {
        let photo = try photo(type, hasAPlace: false)

        #expect(PhotoLocation.removed(from: photo) == photo)
    }

    @Test func aFileThatIsNoImageKeepsItsBytes() {
        #expect(PhotoLocation.removed(from: Data("text".utf8)) == Data("text".utf8))
    }

    @Test func aPhotoGoesWithNoPlaceFromTheMemoryAndFromTheDisk() async throws {
        let photo = try photo(.jpeg)
        let file = FileManager.default.temporaryDirectory.appending(path: "photo-\(UUID().uuidString).jpeg")
        try photo.write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }

        for outgoing in [OutgoingFile(at: file), OutgoingFile(name: "photo.jpeg", isImage: true) { photo }] {
            var pieces = try await FilePieces(outgoing)
            let sent = try pieces.next().bytes

            #expect(!PhotoLocation.isIn(sent))
            #expect(try pixels(of: sent) == pixels(of: photo))
        }
        #expect(try Data(contentsOf: file) == photo)
    }
}
