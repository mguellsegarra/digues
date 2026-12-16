import AppKit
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

    @Test func aBackupArchiveInTheTemporaryFolderIsRefused() {
        let url = BackupSettingsViewController.exportRoot.appending(path: "\(UUID())/backup.tar")
        #expect(ChatAttachmentSource.isOwn(url, blobDirectory: nil))
    }

    @Test func aPathThatDiffersOnlyByCaseIsStillTheContainer() {
        let url = URL(filePath: NSHomeDirectory().uppercased()).appending(path: "Library/Application Support/accounts.toml")
        #expect(ChatAttachmentSource.isOwn(url, blobDirectory: nil))
        #expect(ChatAttachmentSource.holdsOwn(URL(filePath: NSHomeDirectory().uppercased())))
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

    @Test func mixedAndUndecodableImagesStageEachItemAppropriately() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        let png = folder.appending(path: "photo.png")
        let context = try #require(
            CGContext(
                data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let image = try #require(context.makeImage())
        let destination = try #require(
            CGImageDestinationCreateWithURL(png as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        try #require(CGImageDestinationFinalize(destination))

        let svg = folder.appending(path: "diagram.svg")
        let svgData = Data("<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"10\" height=\"10\"/>".utf8)
        try svgData.write(to: svg)

        let note = folder.appending(path: "notes.txt")
        let noteData = Data("hello".utf8)
        try noteData.write(to: note)

        let badMovie = folder.appending(path: "broken.mov")
        let badMovieData = Data("not a movie".utf8)
        try badMovieData.write(to: badMovie)

        let badRaw = Data("not a png".utf8)

        let items = try await ChatAttachmentSource.stage([
            .file(png), .file(svg), .file(note), .file(badMovie), .image(badRaw, extension: "png"),
        ])
        defer { Task { await ChatAttachmentSource.discard(items) } }

        #expect(items.count == 5)
        #expect(items[0].viewtype == "Image" && items[0].filename == "photo.jpg")
        #expect(items[1].viewtype == "File" && items[1].filename == "diagram.svg")
        #expect(try Data(contentsOf: items[1].url) == svgData)
        #expect(items[2].viewtype == "File" && items[2].filename == "notes.txt")
        #expect(try Data(contentsOf: items[2].url) == noteData)
        #expect(items[3].viewtype == "File" && items[3].filename == "broken.mov")
        #expect(try Data(contentsOf: items[3].url) == badMovieData)
        #expect(items[4].viewtype == "File" && items[4].filename == "Image.png")
        #expect(try Data(contentsOf: items[4].url) == badRaw)
    }
}

@MainActor struct ChatEditorPasteTests {
    @Test func pasteIsEnabledForACopiedImage() throws {
        let pasteboard = NSPasteboard(name: .init(UUID().uuidString))
        defer { pasteboard.releaseGlobally() }
        pasteboard.clearContents()
        pasteboard.setData(Data([0x89, 0x50, 0x4E, 0x47]), forType: .png)
        let editor = ChatEditor()
        editor.isRichText = false
        editor.importsGraphics = false
        editor.pasteboard = pasteboard
        var imported: [ChatAttachmentSource] = []
        editor.importFiles = { imported = $0 }
        let item = NSMenuItem(title: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")

        #expect(editor.validateUserInterfaceItem(item))
        editor.paste(nil)
        #expect(imported.count == 1)
    }

    @Test func aFolderHoldingTheAppsContainerIsRefused() {
        let home = URL(filePath: NSHomeDirectory())
        #expect(ChatAttachmentSource.holdsOwn(home.deletingLastPathComponent()))
        #expect(ChatAttachmentSource.holdsOwn(home))
        #expect(!ChatAttachmentSource.holdsOwn(FileManager.default.temporaryDirectory.appending(path: "Notes")))
    }

    @Test func aDroppedFolderGoesAsAZipAndDiscardRemovesIt() async throws {
        let parent = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let folder = parent.appending(path: "Notes")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: parent) }
        try Data("hello".utf8).write(to: folder.appending(path: "a.txt"))
        let outside = parent.appending(path: "private.txt")
        try Data("secret".utf8).write(to: outside)
        try FileManager.default.createSymbolicLink(at: folder.appending(path: "linked-secret.txt"), withDestinationURL: outside)

        let items = try await ChatAttachmentSource.stage([.file(folder)], mode: .file)
        let item = try #require(items.first)
        #expect(item.viewtype == "File")
        #expect(item.filename == "Notes.zip")
        let archive = try Data(contentsOf: item.url)
        #expect(archive.prefix(2) == Data("PK".utf8))
        // Entry names are stored uncompressed: the file is there and the symbolic link isn't.
        #expect(archive.range(of: Data("a.txt".utf8)) != nil)
        #expect(archive.range(of: Data("linked-secret".utf8)) == nil)

        await ChatAttachmentSource.discard(items)
        #expect(!FileManager.default.fileExists(atPath: item.url.deletingLastPathComponent().path))
        #expect(FileManager.default.fileExists(atPath: folder.path))
    }

    /// A 4×2 picture, left half red and right half blue.
    private static func halves() throws -> CGImage {
        let context = try #require(
            CGContext(
                data: nil, width: 4, height: 2, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 2, height: 2))
        context.setFillColor(red: 0, green: 0, blue: 1, alpha: 1)
        context.fill(CGRect(x: 2, y: 0, width: 2, height: 2))
        return try #require(context.makeImage())
    }

    /// Whether every pixel is mostly red (`true`) or mostly blue (`false`); nil for a mix.
    private static func isRed(_ image: CGImage) throws -> Bool? {
        var pixels = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let context = try #require(
            CGContext(
                data: &pixels, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let reds = stride(from: 0, to: pixels.count, by: 4).map { pixels[$0] > pixels[$0 + 2] }
        return reds.allSatisfy { $0 } ? true : reds.allSatisfy { !$0 } ? false : nil
    }

    @Test(arguments: [
        (0, CGRect(x: 0, y: 0, width: 0.5, height: 1), 2, 2, true),
        (0, CGRect(x: 0.5, y: 0, width: 0.5, height: 1), 2, 2, false),
        // Turned left, the right (blue) half is on top.
        (1, CGRect(x: 0, y: 0, width: 1, height: 0.5), 2, 2, false),
        (1, CGRect(x: 0, y: 0.5, width: 1, height: 0.5), 2, 2, true),
        (2, CGRect(x: 0, y: 0, width: 0.5, height: 1), 2, 2, false),
        (3, CGRect(x: 0, y: 0, width: 1, height: 0.5), 2, 2, true),
    ])
    func editingTurnsLeftThenCropsFromTheTopLeft(turns: Int, crop: CGRect, width: Int, height: Int, red: Bool) throws {
        let edited = try #require(ChatAttachmentSource.edited(try Self.halves(), quarterTurns: turns, crop: crop))
        #expect(edited.width == width && edited.height == height)
        #expect(try Self.isRed(edited) == red)
    }

    @Test func anEditedPhotoIsStagedApartFromTheOriginal() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let png = folder.appending(path: "halves.png")
        let destination = try #require(CGImageDestinationCreateWithURL(png as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try Self.halves(), nil)
        try #require(CGImageDestinationFinalize(destination))
        let original = try #require(try await ChatAttachmentSource.stage([.file(png)]).first)
        defer { Task { await ChatAttachmentSource.discard([original]) } }

        let edited = try await ChatAttachmentSource.edit(original, quarterTurns: 1, crop: CGRect(x: 0, y: 0, width: 1, height: 1))
        defer { Task { await ChatAttachmentSource.discard([edited]) } }
        #expect(edited.viewtype == "Image" && edited.filename == "halves.jpg")
        #expect(edited.url.deletingLastPathComponent() != original.url.deletingLastPathComponent())
        let image = try #require(await ChatAttachmentSource.editableImage(edited))
        #expect(image.width == 2 && image.height == 4)
    }
}
