import AVFAudio
import Testing

@testable import Digues

@MainActor
struct VoiceRecordingTrimTests {
    @Test func previewAndSendShareOnlyTheSelectedAudioAndEditingKeepsTheOriginal() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = directory.appendingPathComponent("source.m4a")
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1))
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 144000))
        buffer.frameLength = buffer.frameCapacity
        let channel = try #require(buffer.floatChannelData?[0])
        for frame in 0..<Int(buffer.frameLength) {
            channel[frame] = (36000..<108000).contains(frame) ? 0 : Float(sin(Double(frame) / 8) * 0.5)
        }
        let writer = try AVAudioFile(
            forWriting: source,
            settings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48000, AVNumberOfChannelsKey: 1])
        try writer.write(from: buffer)
        writer.close()

        let trim = VoiceRecordingTrim(source: source, duration: 3)
        #expect(try await trim.audioFile() == source)
        trim.move(.start, to: 1)
        trim.move(.end, to: 2)
        let clip = try await trim.audioFile()
        #expect(clip != source)
        #expect(try await trim.audioFile() == clip)
        let reader = try AVAudioFile(forReading: clip)
        let decoded = try #require(AVAudioPCMBuffer(pcmFormat: reader.processingFormat, frameCapacity: 144000))
        try reader.read(into: decoded)
        #expect(abs(Double(decoded.frameLength) / reader.processingFormat.sampleRate - 1) < 0.03)
        let data = try #require(decoded.floatChannelData?[0])
        #expect(UnsafeBufferPointer(start: data, count: Int(decoded.frameLength)).allSatisfy { abs($0) < 0.01 })
        reader.close()

        trim.move(.start, to: 3)
        #expect(trim.selection == 1.5...2)
        #expect(!FileManager.default.fileExists(atPath: clip.path))
        trim.move(.start, to: -1)
        trim.move(.end, to: 4)
        #expect(try await trim.audioFile() == source)
    }
}
