import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers

@testable import Digues

struct ChatAttachmentSourceTests {
    @Test(arguments: [
        ("accounts.toml", "x/dc.db-blobs", true),
        ("x/dc.db-blobs/../dc.db", "x/dc.db-blobs", true),
        ("x/dc.db-blobs/photo.jpg", "x/dc.db-blobs", false),
        ("x/dc.db-blobs/sub/photo.jpg", "x/dc.db-blobs", true),
        ("y/dc.db-blobs/photo.jpg", "x/dc.db-blobs", true),
        ("x/dc.db-blobs/photo.jpg", nil, true),
    ])
    func onlyTheActiveProfilesMessageFilesLeaveTheContainer(relative: String, blobs: String?, own: Bool) {
        let accounts = URL(filePath: NSHomeDirectory()).appending(path: "Library/Application Support/accounts")
        let url = accounts.appending(path: relative)
        #expect(ChatAttachmentSource.isOwn(url, blobDirectory: blobs.map { accounts.appending(path: $0) }) == own)
    }

    @Test func aFileInTheTemporaryFolderIsAllowed() {
        let url = FileManager.default.temporaryDirectory.appending(path: "photo.jpg")
        #expect(!ChatAttachmentSource.isOwn(url, blobDirectory: nil))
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
