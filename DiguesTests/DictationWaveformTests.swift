import CoreGraphics
import Foundation
import Testing

@testable import Digues

struct DictationWaveformTests {
    @Test func fillsTheWidthBeforeAnySampleArrives() {
        let slots = DictationWaveform.slots([], width: 166)
        #expect(slots.count == 37)
        #expect(slots.allSatisfy { $0 == nil })
        #expect(DictationWaveform.slots([], width: 88).count == 20)
    }

    @Test func keepsTheNewestSamplesOnTheRight() {
        let slots = DictationWaveform.slots([0.1, 0.2, 0.3], width: 11)
        #expect(slots == [0.1, 0.2, 0.3].map { CGFloat($0) })
        #expect(DictationWaveform.slots([0.5], width: 11) == [nil, nil, 0.5])
    }
}

@MainActor
struct VoiceDictationTests {
    private enum TestError: LocalizedError {
        case failed
        var errorDescription: String? { "Server unavailable" }
    }

    @Test func cancelledTranscriptionDeletesAudioAndIgnoresLateResult() async throws {
        let tempFile = FileManager.default.temporaryDirectory.appendingPathComponent("DictationTest-\(UUID()).wav")
        try Data([0x52, 0x49, 0x46, 0x46]).write(to: tempFile)
        defer { try? FileManager.default.removeItem(at: tempFile) }

        let (startedStream, started) = AsyncStream<Void>.makeStream()
        let (resultStream, result) = AsyncStream<String>.makeStream()
        let (finishedStream, finished) = AsyncStream<Void>.makeStream()
        let dictation = VoiceDictation { _, _ in
            started.yield()
            started.finish()
            defer {
                finished.yield()
                finished.finish()
            }
            for await text in resultStream { return text }
            return ""
        }

        var delivered: [String] = []
        dictation.transcribe(tempFile, levels: [0.2, 0.6]) { delivered.append($0) }
        for await _ in startedStream {}
        #expect(dictation.phase == .transcribing)

        dictation.cancel()
        #expect(dictation.phase == .idle)
        #expect(!FileManager.default.fileExists(atPath: tempFile.path))

        result.yield("late text")
        result.finish()
        for await _ in finishedStream {}
        #expect(delivered.isEmpty)
        #expect(dictation.error == nil)
    }

    @Test func failedTranscriptionKeepsAudioAndLevelsForRetryAndDeletesOnSuccess() async throws {
        let tempFile = FileManager.default.temporaryDirectory.appendingPathComponent("DictationRetry-\(UUID()).wav")
        try Data([0x52, 0x49, 0x46, 0x46]).write(to: tempFile)
        defer { try? FileManager.default.removeItem(at: tempFile) }

        let (attemptStream, attempts) = AsyncStream<Void>.makeStream()
        let (doneStream, done) = AsyncStream<Void>.makeStream()
        let shouldFail = LockedFlag(true)
        let dictation = VoiceDictation { _, _ in
            attempts.yield()
            if shouldFail.value { throw TestError.failed }
            return "hello"
        }

        var delivered: [String] = []
        dictation.transcribe(tempFile, levels: [0.3, 0.7]) {
            delivered.append($0)
            done.yield()
            done.finish()
        }
        var iterator = attemptStream.makeAsyncIterator()
        _ = await iterator.next()
        while dictation.phase == .transcribing { await Task.yield() }

        #expect(dictation.canRetry)
        #expect(dictation.error == "Server unavailable")
        #expect(dictation.levels == [0.3, 0.7])
        #expect(FileManager.default.fileExists(atPath: tempFile.path))

        shouldFail.value = false
        dictation.retry {
            delivered.append($0)
            done.yield()
            done.finish()
        }
        for await _ in doneStream {}
        #expect(delivered == ["hello"])
        #expect(!dictation.canRetry)
        #expect(dictation.phase == .idle)
        #expect(!FileManager.default.fileExists(atPath: tempFile.path))
    }

    @Test func discardFailedRemovesStoredAudioAndLevels() async throws {
        let tempFile = FileManager.default.temporaryDirectory.appendingPathComponent("DictationDiscard-\(UUID()).wav")
        try Data([0x52, 0x49, 0x46, 0x46]).write(to: tempFile)
        defer { try? FileManager.default.removeItem(at: tempFile) }

        let dictation = VoiceDictation { _, _ in throw TestError.failed }
        dictation.transcribe(tempFile, levels: [0.4]) { _ in }
        while dictation.phase == .transcribing { await Task.yield() }

        #expect(dictation.canRetry)
        dictation.discardFailed()
        #expect(!dictation.canRetry)
        #expect(dictation.levels.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: tempFile.path))
    }
}

private final class LockedFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: Bool
    init(_ initial: Bool) { storage = initial }
    var value: Bool {
        get { lock.withLock { storage } }
        set { lock.withLock { storage = newValue } }
    }
}
