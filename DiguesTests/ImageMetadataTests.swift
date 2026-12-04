import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers

@testable import Digues

struct ImageMetadataTests {
    /// A 2×2 JPEG carrying a location, a camera make and an orientation.
    private func photo(in folder: URL) throws -> URL {
        let url = folder.appending(path: "photo.jpg")
        let context = try #require(
            CGContext(
                data: nil, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let image = try #require(context.makeImage())
        let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil))
        let properties: [CFString: Any] = [
            kCGImagePropertyOrientation: 6,
            kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 41.39, kCGImagePropertyGPSLatitudeRef: "N"],
            kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFMake: "Apple"],
        ]
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        #expect(CGImageDestinationFinalize(destination))
        return url
    }

    @Test(arguments: [("Image", false), ("File", true)])
    func aPhotoLosesItsLocationAndKeepsTheRestOnlyAsAFile(viewtype: String, keepsMake: Bool) async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        let clean = try #require(try await ImageMetadata.cleanCopy(of: try photo(in: folder), viewtype: viewtype))
        defer { ImageMetadata.discard(clean) }
        let source = try #require(CGImageSourceCreateWithURL(clean as CFURL, nil))
        let properties = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        let tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any]
        #expect(properties[kCGImagePropertyGPSDictionary] == nil)
        #expect((tiff?[kCGImagePropertyTIFFMake] != nil) == keepsMake)
        #expect(properties[kCGImagePropertyOrientation] as? Int == 6)
    }

    @Test func voiceAndVideoAreLeftAlone() async throws {
        #expect(try await ImageMetadata.cleanCopy(of: URL(filePath: "/nonexistent.jpg"), viewtype: "Video") == nil)
    }

    @Test func aGIFKeepsItsLoopAndLosesCommentsAndXMP() throws {
        let header = Array("GIF89a".utf8) + [1, 0, 1, 0, 0, 0, 0]
        let loop = [0x21, 0xFF, 11] + Array("NETSCAPE2.0".utf8) + [3, 1, 0, 0, 0]
        let xmp = [0x21, 0xFF, 11] + Array("XMP DataXMP".utf8) + [3, 0x47, 0x50, 0x53, 0]
        let comment = [0x21, 0xFE, 3] + Array("GPS".utf8) + [0]
        let frame: [UInt8] = [0x2C, 0, 0, 0, 0, 1, 0, 1, 0, 0, 2, 2, 0x4C, 0x01, 0]
        let gif = Data(header + loop + xmp + comment + frame + [0x3B])

        #expect(try ImageMetadata.strippingGIF(gif) == Data(header + loop + frame + [0x3B]))
    }

    @Test func aWebPLosesItsEXIFChunkAndFlag() throws {
        func chunk(_ type: String, _ payload: [UInt8]) -> [UInt8] {
            Array(type.utf8) + [UInt8(payload.count), 0, 0, 0] + payload + (payload.count % 2 == 1 ? [0] : [])
        }
        func riff(_ chunks: [UInt8]) -> Data {
            let size = chunks.count + 4
            return Data(Array("RIFF".utf8) + [UInt8(size), 0, 0, 0] + Array("WEBP".utf8) + chunks)
        }
        let frame = chunk("ANMF", [1, 2, 3])
        let webp = riff(chunk("VP8X", [0x0A, 0, 0, 0, 0, 0, 0, 0, 0, 0]) + chunk("EXIF", Array("GPS".utf8)) + frame)

        #expect(try ImageMetadata.strippingWebP(webp) == riff(chunk("VP8X", [0x02, 0, 0, 0, 0, 0, 0, 0, 0, 0]) + frame))
    }

    @Test func aPNGLosesItsTextChunks() throws {
        func chunk(_ type: String, _ payload: [UInt8]) -> [UInt8] {
            [0, 0, 0, UInt8(payload.count)] + Array(type.utf8) + payload + [0, 0, 0, 0]
        }
        let signature: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
        let header = chunk("IHDR", Array(repeating: 1, count: 13))
        let png = Data(signature + header + chunk("iTXt", Array("XML:com.adobe.xmp".utf8)) + chunk("IEND", []))

        #expect(try ImageMetadata.strippingPNG(png) == Data(signature + header + chunk("IEND", [])))
    }
}
