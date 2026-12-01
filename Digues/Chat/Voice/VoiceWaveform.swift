import AVFAudio
import SwiftUI
import Synchronization

struct VoiceEnvelope: Sendable {
    let peaks: [Float]
    let duration: Double
}

/// Core's blob paths are immutable. Serialize cache misses so reused cells share one decode.
actor VoiceWaveforms {
    static let shared = VoiceWaveforms()
    /// Readable without awaiting, so a bubble whose file was decoded before shows its duration and waveform
    /// in its first frame instead of 0:00 and a dotted line.
    private static let cache = Mutex<[URL: VoiceEnvelope]>([:])
    private var insertionOrder: [URL] = []

    nonisolated static func cached(_ url: URL) -> VoiceEnvelope? { cache.withLock { $0[url] } }

    /// A made-up waveform for a message with no audio behind it (the appearance preview).
    nonisolated static func seed(_ envelope: VoiceEnvelope, for url: URL) { cache.withLock { $0[url] = envelope } }

    func envelope(_ url: URL) throws -> VoiceEnvelope {
        if let existing = Self.cached(url) { return existing }
        let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
        let format = file.processingFormat
        let frames = file.length
        guard frames > 0, format.sampleRate > 0,
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 8192)
        else {
            throw CocoaError(.fileReadCorruptFile)
        }
        var peaks = Array(repeating: Float.zero, count: 128)
        var offset: Int64 = 0
        while offset < frames {
            try Task.checkCancellation()
            try file.read(into: buffer)
            guard buffer.frameLength > 0, let channels = buffer.floatChannelData else { break }
            for i in 0..<Int(buffer.frameLength) {
                let bin = min(127, Int((offset + Int64(i)) * 128 / frames))
                for channel in 0..<Int(format.channelCount) {
                    peaks[bin] = max(peaks[bin], abs(channels[channel][i]))
                }
            }
            offset += Int64(buffer.frameLength)
        }
        let scale = max(0.001, peaks.sorted()[121])
        let result = VoiceEnvelope(peaks: peaks.map { min(1, $0 / scale) }, duration: Double(frames) / format.sampleRate)
        let evicted = insertionOrder.count == 256 ? insertionOrder.removeFirst() : nil
        Self.cache.withLock { cache in
            if let evicted { cache.removeValue(forKey: evicted) }
            cache[url] = result
        }
        insertionOrder.append(url)
        return result
    }
}

struct VoiceWaveform: View {
    let peaks: [Float]
    let fraction: Double
    let color: Color
    let inactive: Color

    var body: some View {
        Canvas { context, size in
            let count = max(1, Int(size.width / 4))
            for bar in 0..<count {
                let start = bar * peaks.count / count
                let end = min(peaks.count, max(start + 1, (bar + 1) * peaks.count / count))
                let peak = peaks[start..<end].max() ?? 0
                let height = max(2, CGFloat(peak) * 18)
                let rect = CGRect(x: CGFloat(bar * 4), y: (size.height - height), width: 2, height: height)
                context.fill(
                    Path(roundedRect: rect, cornerRadius: 1),
                    with: .color(
                        rect.midX <= size.width * fraction ? color : inactive))
            }
        }
    }
}
