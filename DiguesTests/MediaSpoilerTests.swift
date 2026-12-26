import Chatmail
import CoreGraphics
import Foundation
import ImageIO
import Testing
import UIKit

@testable import Digues

@MainActor @Suite(.timeLimit(.minutes(1)))
struct MediaSpoilerTests {
    @Test func detectionMatchesOnlySupportedMediaWithExactPrefix() {
        #expect(MediaSpoiler.concealment(viewType: "Image", fileName: "SPOILER_image.jpg") == .spoiler)
        #expect(MediaSpoiler.concealment(viewType: "Gif", fileName: "SPOILER_animation.gif") == .spoiler)
        #expect(MediaSpoiler.concealment(viewType: "Video", fileName: "SPOILER_video.mp4") == .spoiler)
        #expect(MediaSpoiler.concealment(viewType: "Image", fileName: "VIEWONCE_image.jpg") == .viewOnce)
        #expect(MediaSpoiler.concealment(viewType: "Video", fileName: "VIEWONCE_video.mp4") == .viewOnce)

        #expect(MediaSpoiler.concealment(viewType: "Image", fileName: "spoiler_image.jpg") == .none)
        #expect(MediaSpoiler.concealment(viewType: "Image", fileName: "viewonce_image.jpg") == .none)
        #expect(!MediaSpoiler.isSpoiler(viewType: "Image", fileName: "IMG_0001.jpg"))
        #expect(!MediaSpoiler.isSpoiler(viewType: "Image", fileName: nil))
        #expect(!MediaSpoiler.isSpoiler(viewType: "File", fileName: "SPOILER_doc.pdf"))
        #expect(!MediaSpoiler.isSpoiler(viewType: "File", fileName: "VIEWONCE_doc.pdf"))
        #expect(!MediaSpoiler.isSpoiler(viewType: "Sticker", fileName: "SPOILER_sticker.webp"))
        #expect(!MediaSpoiler.isSpoiler(viewType: "Audio", fileName: "SPOILER_track.mp3"))
        #expect(!MediaSpoiler.isSpoiler(viewType: "Text", fileName: "SPOILER_note.txt"))
    }

    @Test func wireMappingTranslatesHiddenMediaAndPreservesAttachmentId() {
        let url = URL(fileURLWithPath: "/tmp/IMG_1234.JPG")
        let plain = OutgoingAttachment(url: url, viewtype: "Image", filename: "IMG_1234.JPG")
        let spoiler = plain.withConcealment(.spoiler)
        let viewOnce = plain.withConcealment(.viewOnce)

        #expect(plain.id == spoiler.id)
        #expect(plain.id == viewOnce.id)
        #expect(MediaSpoiler.wireViewtype(for: plain) == "Image")
        #expect(MediaSpoiler.wireViewtype(for: spoiler) == "File")
        #expect(MediaSpoiler.wireViewtype(for: viewOnce) == "File")
        #expect(
            MediaSpoiler.wireFilename(for: "Image", sourceFilename: "IMG_1234.JPG", concealment: .spoiler) == "SPOILER_image.jpg")
        #expect(
            MediaSpoiler.wireFilename(for: "Image", sourceFilename: "IMG_1234.JPG", concealment: .viewOnce)
                == "VIEWONCE_image.jpg")
        #expect(MediaSpoiler.wireFilename(for: "Image", sourceFilename: "shot.png", concealment: .spoiler) == "SPOILER_image.png")
        #expect(
            MediaSpoiler.wireFilename(for: "Image", sourceFilename: "shot.png", concealment: .spoiler, recodedToJPEG: true)
                == "SPOILER_image.jpg")
        #expect(
            MediaSpoiler.wireFilename(for: "Gif", sourceFilename: "funny.gif", concealment: .spoiler) == "SPOILER_animation.gif")
        #expect(
            MediaSpoiler.wireFilename(for: "Video", sourceFilename: "clip.mp4", concealment: .viewOnce) == "VIEWONCE_video.mp4")
    }

    @Test func prepareForSendDownscalesOversizedSpoilerImages() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        // Noisy 1200x1200 image exceeds the 130 KB "worse" quality limit so downscaling runs.
        let noisy = try makeNoisyJPEG(width: 1200, height: 1200, in: dir)
        let originalSize = try #require(noisy.resourceValues(forKeys: [.fileSizeKey]).fileSize)
        #expect(originalSize > 130_000)

        let resized = try #require(await MediaSpoiler.prepareForSend(of: noisy, viewtype: "Image", mediaQuality: 1))
        defer { ImageMetadata.discard(resized) }

        let source = try #require(CGImageSourceCreateWithURL(resized as CFURL, nil))
        let props = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        let width = try #require(props[kCGImagePropertyPixelWidth] as? Double)
        let height = try #require(props[kCGImagePropertyPixelHeight] as? Double)
        #expect((width * height).squareRoot() <= 641)
    }

    @Test func spoilerCoverBlurProducesCompactOpaqueImage() throws {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 300, height: 200))
        let image = renderer.image { context in
            UIColor.systemBlue.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 300, height: 200))
        }
        let cg = try #require(image.cgImage)
        let blurred = try #require(SpoilerCoverCache.blur(cg))
        #expect(max(blurred.width, blurred.height) <= 64)
        #expect(blurred.width > 0 && blurred.height > 0)
    }

    @Test func viewerFilterAllowsRevealedSpoilersAndAlwaysExcludesViewOnce() throws {
        let suite = "MediaSpoilerTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let state = MediaSpoilerState(defaults: defaults)
        let plain = try makeMessage(id: 1, viewType: "Image", fileName: "IMG_1.jpg")
        let hiddenSpoiler = try makeMessage(id: 2, viewType: "Image", fileName: "SPOILER_image.jpg")
        let revealedSpoiler = try makeMessage(id: 3, viewType: "Image", fileName: "SPOILER_image.jpg")
        let viewOnce = try makeMessage(id: 4, viewType: "Image", fileName: "VIEWONCE_image.jpg")

        state.reveal(accountId: 10, messageId: 3)
        state.markViewed(accountId: 10, messageId: 4)

        let account10 = state.visibleViewerMessages(from: [plain, hiddenSpoiler, revealedSpoiler, viewOnce], accountId: 10)
        #expect(account10.map(\.id) == [1, 3])
    }

    @Test func viewOnceRequiresAuthenticationAndPersistsConsumedState() async throws {
        let suite = "MediaSpoilerTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let spoiler = try makeMessage(id: 42, viewType: "Image", fileName: "SPOILER_image.jpg")
        let state = MediaSpoilerState(defaults: defaults)

        struct AuthCancelled: Error {}
        let failed = await state.requestReveal(spoiler, accountId: 7) { _ in throw AuthCancelled() }
        #expect(!failed)
        #expect(!state.isViewed(accountId: 7, messageId: 42))

        let allowed = await state.requestReveal(spoiler, accountId: 7) { _ in }
        #expect(allowed)

        state.markViewed(accountId: 7, messageId: 42)
        #expect(state.isViewed(accountId: 7, messageId: 42))
        #expect(!state.isViewed(accountId: 8, messageId: 42))

        // Persists across instances and never prompts again once viewed.
        let reloaded = MediaSpoilerState(defaults: defaults)
        #expect(reloaded.isViewed(accountId: 7, messageId: 42))
        var authCalled = false
        let secondTry = await reloaded.requestReveal(spoiler, accountId: 7) { _ in
            await MainActor.run { authCalled = true }
        }
        #expect(!secondTry)
        #expect(!authCalled)
    }

    @Test func sendWarningPersistsPerAccountAndChat() async throws {
        let suite = "MediaSpoilerTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let state = MediaSpoilerState(defaults: defaults)
        #expect(!state.hasWarnedSend(accountId: 1, chatId: 10))

        state.markSendWarned(accountId: 1, chatId: 10)
        #expect(state.hasWarnedSend(accountId: 1, chatId: 10))
        #expect(!state.hasWarnedSend(accountId: 1, chatId: 11))
        #expect(!state.hasWarnedSend(accountId: 2, chatId: 10))

        let reloaded = MediaSpoilerState(defaults: defaults)
        #expect(reloaded.hasWarnedSend(accountId: 1, chatId: 10))

        let prompt = SpoilerPromptState()
        let task = Task { await prompt.confirmSendWarning() }
        await Task.yield()
        #expect(prompt.showsSendWarning)
        prompt.showsSendWarning = false
        prompt.resolveSendWarning(true)
        #expect(await task.value)
        #expect(!prompt.showsSendWarning)
    }

    @Test func chatListPreviewSkipsSpoilerMedia() throws {
        let spoiler = try makeMessage(id: 1, viewType: "Image", fileName: "SPOILER_image.jpg", file: "/tmp/blob.jpg")
        #expect(ChatListMediaSummary.preview(for: spoiler, coreSummary: "📷 Image") == nil)
    }

    @Test func realCoreSendPreservesSpoilerFilenameAndInfersImageType() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let client = try CoreSession(directory: directory).client
        let account = try await client.addAccount()
        _ = try await client.request("add_pseudo_transport", [account, "demo@example.invalid"], as: CoreNull.self)
        let selfChat = try await client.request("create_chat_by_contact_id", [account, 1], as: Int.self)

        let imageURL = try makeNoisyJPEG(width: 200, height: 150, in: directory)
        let attachment = OutgoingAttachment(url: imageURL, viewtype: "Image", filename: "IMG_9999.jpg", concealment: .viewOnce)

        let store = ChatStore(
            client: client, accountId: account, chatId: selfChat, draftDirectory: directory.appending(path: "drafts"))
        let unsent = await store.send([attachment], caption: "Surprise")
        #expect(unsent.isEmpty)

        await store.loadNow()
        let sent = try #require(store.messages.last)
        #expect(sent.viewType == "Image")
        #expect(sent.fileName == "VIEWONCE_image.jpg")
        #expect(sent.isViewOnce)
        #expect(sent.text == "Surprise")
    }

    // MARK: - Helpers

    private func makeNoisyJPEG(width: Int, height: Int, in directory: URL) throws -> URL {
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        var state: UInt64 = 0x1234_5678_9ABC_DEF0
        for i in stride(from: 0, to: bytes.count, by: 4) {
            state = state &* 6_364_136_223_846_793_005 &+ 1
            bytes[i] = UInt8(truncatingIfNeeded: state >> 32)
            bytes[i + 1] = UInt8(truncatingIfNeeded: state >> 40)
            bytes[i + 2] = UInt8(truncatingIfNeeded: state >> 48)
            bytes[i + 3] = 255
        }
        let provider = try #require(CGDataProvider(data: Data(bytes) as CFData))
        let cg = try #require(
            CGImage(
                width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent))
        let data = try #require(UIImage(cgImage: cg).jpegData(compressionQuality: 0.95))
        let url = directory.appending(path: "test_\(UUID().uuidString).jpg")
        try data.write(to: url)
        return url
    }

    private func makeMessage(id: Int, viewType: String, fileName: String?, file: String? = nil) throws -> ChatMessage {
        var dict: [String: Any] = [
            "id": id,
            "chatId": 10,
            "fromId": 1,
            "text": "",
            "timestamp": 1_700_000_000,
            "sortTimestamp": 1_700_000_000,
            "receivedTimestamp": 1_700_000_000,
            "state": 26,
            "isInfo": false,
            "systemMessageType": "Unknown",
            "viewType": viewType,
            "dimensionsWidth": 200,
            "dimensionsHeight": 200,
            "sender": [
                "id": 1,
                "address": "me@example.invalid",
                "displayName": "Me",
                "color": "#0088cc",
            ],
        ]
        if let fileName { dict["fileName"] = fileName }
        if let file { dict["file"] = file }
        let data = try JSONSerialization.data(withJSONObject: dict)
        return try JSONDecoder().decode(ChatMessage.self, from: data)
    }
}
