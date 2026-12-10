import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers

@testable import Digues

struct ChatAttachmentSourceTests {
    @Test(arguments: [
        ("Library/Application Support/accounts/accounts.toml", true),
        ("Library/Application Support/accounts/x/dc.db-blobs/../dc.db", true),
        ("Library/Application Support/accounts/x/dc.db-blobs/photo.jpg", false),
    ])
    func aFileInsideTheOwnContainerIsRefused(relative: String, own: Bool) {
        #expect(ChatAttachmentSource.isOwn(URL(filePath: NSHomeDirectory()).appending(path: relative)) == own)
    }

    @Test func aFileInTheTemporaryFolderIsAllowed() {
        #expect(!ChatAttachmentSource.isOwn(FileManager.default.temporaryDirectory.appending(path: "photo.jpg")))
    }

    @Test func aDroppedHEICPhotoGoesAsJPEG() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let heic = folder.appending(path: "IMG_3263.heic")
        let context = try #require(
            CGContext(
                data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let image = try #require(context.makeImage())
        let destination = try #require(
            CGImageDestinationCreateWithURL(heic as CFURL, UTType.heic.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        try #require(CGImageDestinationFinalize(destination))

        let items = try await ChatAttachmentSource.stage([.file(heic)])
        defer { Task { await ChatAttachmentSource.discard(items) } }

        let item = try #require(items.first)
        #expect(item.viewtype == "Image")
        #expect(item.filename == "IMG_3263.jpg")
        let source = try #require(CGImageSourceCreateWithURL(item.url as CFURL, nil))
        #expect(CGImageSourceGetType(source) as String? == UTType.jpeg.identifier)
    }
}
