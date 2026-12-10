import AVFAudio
import Observation

@MainActor @Observable
final class VoiceRecordingTrim {
    enum Edge { case start, end }

    let source: URL
    let duration: Double
    private(set) var selection: ClosedRange<Double>
    private var exported: URL?
    @ObservationIgnored private var preparation: Task<URL, Error>?

    private let stop: (URL) -> Void

    init(source: URL, duration: Double, stop: @escaping (URL) -> Void = { _ in }) {
        self.stop = stop
        self.source = source
        self.duration = duration
        selection = 0...duration
    }

    var playbackFile: URL? { selection == 0...duration ? source : exported }

    func move(_ edge: Edge, to seconds: Double) {
        let minimum = min(0.5, duration)
        let range =
            switch edge {
            case .start: max(0, min(seconds, selection.upperBound - minimum))...selection.upperBound
            case .end: selection.lowerBound...min(duration, max(selection.lowerBound + minimum, seconds))
            }
        guard range != selection else { return }
        discardExport()
        selection = range
    }

    func stopPlayback() {
        if let playbackFile { stop(playbackFile) }
    }

    func cancelPreparation() {
        preparation?.cancel()
        preparation = nil
    }

    func discardExport() {
        stopPlayback()
        cancelPreparation()
        if let exported { try? FileManager.default.removeItem(at: exported) }
        exported = nil
    }

    func audioFile() async throws -> URL {
        if let playbackFile { return playbackFile }
        let task = preparation ?? Task { [source, selection] in try await Self.export(source, range: selection) }
        preparation = task
        do {
            let url = try await task.value
            guard preparation == task else {
                if exported != url { try? FileManager.default.removeItem(at: url) }
                throw CancellationError()
            }
            exported = url
            return url
        } catch {
            if preparation == task { preparation = nil }
            throw error
        }
    }

    // Decode just the selected frames so removed speech never enters the outgoing file.
    @concurrent private static func export(_ source: URL, range: ClosedRange<Double>) async throws -> URL {
        try Task.checkCancellation()
        let input = try AVAudioFile(forReading: source, commonFormat: .pcmFormatFloat32, interleaved: false)
        let format = input.processingFormat
        let first = min(input.length, AVAudioFramePosition((range.lowerBound * format.sampleRate).rounded()))
        let last = min(input.length, AVAudioFramePosition((range.upperBound * format.sampleRate).rounded()))
        guard last > first, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 8192) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let url = source.deletingLastPathComponent().appendingPathComponent("Voice-\(UUID()).m4a")
        do {
            let output = try AVAudioFile(
                forWriting: url,
                settings: [
                    AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: format.sampleRate,
                    AVNumberOfChannelsKey: format.channelCount, AVEncoderBitRateKey: 48000,
                ])
            var attributes: [FileAttributeKey: Any] = [.posixPermissions: 0o600]
            #if os(iOS)
                attributes[.protectionKey] = FileProtectionType.complete
            #endif
            try FileManager.default.setAttributes(attributes, ofItemAtPath: url.path)
            input.framePosition = first
            var remaining = last - first
            while remaining > 0 {
                try Task.checkCancellation()
                let count = AVAudioFrameCount(min(remaining, AVAudioFramePosition(buffer.frameCapacity)))
                try input.read(into: buffer, frameCount: count)
                guard buffer.frameLength > 0 else { throw CocoaError(.fileReadCorruptFile) }
                try output.write(from: buffer)
                remaining -= AVAudioFramePosition(buffer.frameLength)
            }
            output.close()
            return url
        } catch {
            try? FileManager.default.removeItem(at: url)
            throw error
        }
    }
}
