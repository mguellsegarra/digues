import AVFAudio
import Observation
import Testing

@testable import Digues

actor FixtureVoiceInput: ChatRecordingInput {
    let file: OutgoingAttachment
    let seconds: Double
    let recording: Bool

    init(file: OutgoingAttachment, seconds: Double, recording: Bool = true) {
        self.file = file
        self.seconds = seconds
        self.recording = recording
    }

    func meter() -> (elapsed: Double, level: Double, recording: Bool) { (seconds, 0.6, recording) }
    func stop() -> Double { seconds }
}

@MainActor @Suite(.timeLimit(.minutes(1)))
struct ChatVoiceRecorderTests {
    private let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    private func fixture(seconds: Double = 3, recording: Bool = true) throws -> FixtureVoiceInput {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        let url = directory.appending(path: "Voice.m4a")
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1))
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(seconds * 48_000)))
        buffer.frameLength = buffer.frameCapacity
        let samples = try #require(buffer.floatChannelData?[0])
        for frame in 0..<Int(buffer.frameLength) { samples[frame] = Float(sin(Double(frame) / 8) * 0.5) }
        let audio = try AVAudioFile(
            forWriting: url, settings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 1])
        try audio.write(from: buffer)
        audio.close()
        return FixtureVoiceInput(
            file: OutgoingAttachment(url: url, viewtype: "Voice", filename: "Voice.m4a"), seconds: seconds, recording: recording)
    }

    @Test func systemStoppedInputOpensTheOriginalInPreviewUntilExplicitlySent() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let input = try fixture(recording: false)
        let voice = ChatVoiceRecorder(authorize: { true }, openInput: { input })
        var sent: OutgoingAttachment?
        voice.onSend = {
            sent = $0; return true
        }
        voice.start(locked: true)
        for await phase in Observations({ voice.phase }) where phase == .preview { break }
        #expect(sent == nil)
        #expect(voice.trim?.playbackFile == input.file.url)
        voice.submit()
        for await phase in Observations({ voice.phase }) where phase == .idle { break }
        #expect(sent?.id == input.file.id)
        #expect(FileManager.default.fileExists(atPath: input.file.url.path))
    }

    @Test func upwardDragWhileArmingSurvivesReleaseAndOnlySendsTrimmedFrames() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let input = try fixture()
        let voice = ChatVoiceRecorder(authorize: { true }, openInput: { input })
        var sent: URL?
        voice.onSend = {
            sent = $0.url; return true
        }
        voice.start()
        voice.drag(CGSize(width: -10, height: -115))
        voice.drag(.zero, releaseVelocity: .zero)
        for await phase in Observations({ voice.phase }) where phase == .locked { break }
        voice.finish(send: false)
        for await phase in Observations({ voice.phase }) where phase == .preview { break }
        voice.move(.start, to: 2)
        voice.move(.end, to: 0)
        #expect(voice.trim?.selection == 2...2.5)
        let trim = try #require(voice.trim)
        let preview = try await trim.audioFile()
        #expect(sent == nil && preview != input.file.url)
        voice.submit()
        for await phase in Observations({ voice.phase }) where phase == .idle { break }
        #expect(sent == preview)
        let audio = try AVAudioFile(forReading: preview)
        #expect(abs(Double(audio.length) / audio.processingFormat.sampleRate - 0.5) < 0.04)
    }

    @Test(arguments: [true, false])
    func slidingLeftDiscardsAndAnOrdinaryReleaseSendsOnce(cancel: Bool) async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let input = try fixture()
        let voice = ChatVoiceRecorder(authorize: { true }, openInput: { input })
        var submissions = 0
        voice.onSend = { _ in
            submissions += 1; return true
        }
        voice.start()
        for await phase in Observations({ voice.phase }) where phase == .holding { break }
        if cancel { voice.drag(CGSize(width: -160, height: 0)) }
        voice.drag(.zero, releaseVelocity: .zero)
        voice.drag(.zero, releaseVelocity: .zero)
        for await phase in Observations({ voice.phase }) where phase == .idle { break }
        #expect(submissions == (cancel ? 0 : 1))
    }
}
