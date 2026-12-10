import AVFAudio
import Chatmail
import CoreGraphics
import Foundation
import Testing

@testable import Digues

@MainActor @Suite(.serialized, .timeLimit(.minutes(1)))
struct ChatCompositionTests {
    private let suite = "ChatCompositionTests-\(UUID().uuidString)"
    private let defaults: UserDefaults
    /// Buffers are kept per account and chat for the whole process; an account of its own keeps each case apart.
    private let account = Int.random(in: 10_000...1_000_000)
    private let drafts = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)

    init() throws {
        defaults = try #require(UserDefaults(suiteName: suite))
    }

    private func store(_ core: FakeChatCore, account: Int? = nil) -> ChatStore {
        ChatStore(
            client: core, accountId: account ?? self.account, chatId: 10, linkPreviewDefaults: defaults, draftDirectory: drafts)
    }

    @Test(arguments: [true, false])
    func quitPreservesBothDraftsUntilTheUserChooses(keepEdits: Bool) async throws {
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: drafts)
        }
        let core = FakeChatCore(failingDraftRead: true)
        core.setDraft("saved in core")
        let chat = store(core)
        await chat.loadNow()
        try #require(!chat.hasReadDraft)
        let buffer = ChatComposition.open(chat)
        buffer.setInput("local edits")
        var prompts = 0
        #expect(
            await !AppDelegate.canQuit {
                prompts += 1; return false
            })
        #expect(
            await AppDelegate.canQuit {
                prompts += 1; return true
            })
        #expect(prompts == 2 && core.calls("misc_set_draft") == 0)

        await chat.loadNow()
        buffer.seedDraftIfReady()
        #expect(buffer.needsDraftReview && buffer.text == "local edits" && chat.draft == "saved in core")
        #expect(await !ChatComposition.flushAll())
        #expect(core.calls("misc_set_draft") == 0)
        buffer.resolveDraft(keepingEdits: keepEdits)
        #expect(
            await AppDelegate.canQuit {
                Issue.record("A resolved draft should allow quitting"); return false
            })
        #expect(core.calls("misc_set_draft") == (keepEdits ? 1 : 0))
        #expect(chat.draft == (keepEdits ? "local edits" : "saved in core"))
        buffer.leave()
        await buffer.save()?.value
    }

    @Test func reopeningTheComposerBindsTheSavedDraftAgain() async throws {
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: drafts)
        }
        let core = FakeChatCore()
        let chat = store(core)
        await chat.loadNow()
        let view = ChatComposerView(store: chat)
        view.bind()
        let original = try #require(view.buffer)
        original.setInput("first edit")
        view.leave()
        await original.save()?.value
        view.bind()
        let reopened = try #require(view.buffer)
        #expect(reopened !== original && reopened.text == "first edit")
        reopened.setInput("second edit")
        view.leave()
        await reopened.save()?.value
        #expect(core.calls("misc_set_draft") == 2 && chat.draft == "second edit")
    }

    @Test func removingAProfileDrainsItsWritesAndDiscardsOnlyItsBuffers() async throws {
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: drafts)
        }
        let core = FakeChatCore()
        let first = store(core), second = store(core, account: account + 1)
        await first.loadNow()
        await second.loadNow()
        let deleted = ChatComposition.open(first), other = ChatComposition.open(second)
        let upload = try stagedFile()
        let otherUpload = try stagedFile()
        defer {
            for file in [upload, otherUpload] { try? FileManager.default.removeItem(at: file.url.deletingLastPathComponent()) }
        }
        deleted.stage([upload])
        other.stage([otherUpload])
        deleted.setInput("queued")
        core.hold("misc_set_draft#1")
        deleted.save()
        try await core.waitUntilHeld("misc_set_draft#1")
        let release = Task { core.release("misc_set_draft#1") }
        try await ChatComposition.withAccountRemoval(account) {
            try #require(first.draft == "queued")
        }
        await release.value
        #expect(!FileManager.default.fileExists(atPath: upload.url.path))
        #expect(FileManager.default.fileExists(atPath: otherUpload.url.path) && ChatComposition.hasUnsentItems)
        deleted.setInput("late editor event")
        await deleted.save()?.value
        #expect(await ChatComposition.flushAll())
        #expect(core.calls("misc_set_draft") == 1)
        try await ChatComposition.withAccountRemoval(account + 1) {}
        #expect(!ChatComposition.hasUnsentItems)
    }

    @Test func aSystemStoppedRecordingIsOfferedWithItsOriginalFile() async throws {
        let file = try stagedFile(filename: "Voice.m4a")
        defer { try? FileManager.default.removeItem(at: file.url.deletingLastPathComponent()) }
        let voice = ChatVoiceRecorder {
            let input = try AVAudioRecorder(
                url: file.url,
                settings: [
                    AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 1,
                ])
            return (input, file)
        }
        let finished = AsyncStream<OutgoingAttachment>.makeStream()
        voice.start {
            finished.continuation.yield($0); finished.continuation.finish()
        }
        var result = finished.stream.makeAsyncIterator()
        let recording = try #require(await result.next())
        #expect(voice.phase == .idle && recording.id == file.id)
        #expect(FileManager.default.fileExists(atPath: recording.url.path))
        #expect(voice.finish() == nil)
    }

    @Test func aPreparedAspectRatioSurvivesTheAbsenceOfDecodedPixels() throws {
        let path = "/\(UUID().uuidString)/photo"
        let context = try #require(
            CGContext(
                data: nil, width: 75, height: 150, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let image = try #require(context.makeImage())
        _ = BubbleImageCache.wrap(image, for: path)
        #expect(BubbleImageCache.cached(path) == nil)
        #expect(BubbleImageCache.pixelSize(path) == CGSize(width: 75, height: 150))
    }

    private func stagedFile(filename: String = "upload.txt") throws -> OutgoingAttachment {
        let directory = FileManager.default.temporaryDirectory.appending(path: "DiguesUpload-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        let url = directory.appending(path: filename)
        try Data("fixture".utf8).write(to: url)
        return OutgoingAttachment(url: url, viewtype: filename.hasSuffix(".m4a") ? "Voice" : "File", filename: filename)
    }
}
