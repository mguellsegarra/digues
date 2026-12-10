import AVFoundation

/// Default video preset (medium compression): H.264, longest side 848pt, 1600 kbps, AAC 64 kbps.
/// AVAssetExportSession presets can't cap the bitrate, so this re-encodes with a reader and a writer.
enum VideoCompressor {
    static let audioBitrate = 64_000

    enum Failure: Error { case noVideoTrack, failed }

    /// Fits inside `maxSide` keeping the aspect ratio, never upscaling; even sides for H.264.
    static func outputSize(for natural: CGSize, quality: MediaPreferences.VideoQuality = .standard) -> CGSize {
        let longest = max(natural.width, natural.height)
        let scale = longest > 0 ? min(1, quality.maxSide / longest) : 1
        func even(_ value: CGFloat) -> CGFloat { max(2, (value * scale / 2).rounded() * 2) }
        return CGSize(width: even(natural.width), height: even(natural.height))
    }

    static func compress(_ asset: AVAsset, to url: URL, quality: MediaPreferences.VideoQuality = MediaPreferences.videoQuality)
        async throws
    {
        guard let videoTrack = try await asset.loadTracks(withMediaType: .video).first else { throw Failure.noVideoTrack }
        let (natural, transform, sourceRate) = try await videoTrack.load(.naturalSize, .preferredTransform, .estimatedDataRate)
        let audioTrack = try await asset.loadTracks(withMediaType: .audio).first

        let reader = try AVAssetReader(asset: asset)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        writer.shouldOptimizeForNetworkUse = true

        let size = outputSize(for: natural, quality: quality)
        let videoOutput = AVAssetReaderTrackOutput(
            track: videoTrack,
            outputSettings: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
            ])
        videoOutput.alwaysCopiesSampleData = false
        reader.add(videoOutput)
        // A source already below the target keeps its own rate, so small clips don't grow.
        let bitrate = sourceRate > 0 ? min(quality.bitrate, Int(sourceRate)) : quality.bitrate
        let videoInput = AVAssetWriterInput(
            mediaType: .video,
            outputSettings: [
                AVVideoCodecKey: AVVideoCodecType.h264,
                AVVideoWidthKey: size.width,
                AVVideoHeightKey: size.height,
                AVVideoScalingModeKey: AVVideoScalingModeResizeAspectFill,
                AVVideoCompressionPropertiesKey: [
                    AVVideoAverageBitRateKey: bitrate,
                    AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
                ],
            ])
        videoInput.transform = transform
        videoInput.expectsMediaDataInRealTime = false
        writer.add(videoInput)
        var pumps = [Pump(output: videoOutput, input: videoInput)]

        if let audioTrack {
            let audioOutput = AVAssetReaderTrackOutput(track: audioTrack, outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM])
            reader.add(audioOutput)
            let audioInput = AVAssetWriterInput(
                mediaType: .audio,
                outputSettings: [
                    AVFormatIDKey: kAudioFormatMPEG4AAC,
                    AVNumberOfChannelsKey: 2,
                    AVSampleRateKey: 44_100,
                    AVEncoderBitRateKey: audioBitrate,
                ])
            audioInput.expectsMediaDataInRealTime = false
            writer.add(audioInput)
            pumps.append(Pump(output: audioOutput, input: audioInput))
        }

        guard reader.startReading(), writer.startWriting() else {
            writer.cancelWriting()
            throw reader.error ?? writer.error ?? Failure.failed
        }
        writer.startSession(atSourceTime: .zero)
        await withTaskGroup(of: Void.self) { group in
            for pump in pumps { group.addTask { await pump.run() } }
        }
        if Task.isCancelled || reader.status == .failed {
            reader.cancelReading()
            writer.cancelWriting()
            try Task.checkCancellation()
            throw reader.error ?? Failure.failed
        }
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? Failure.failed }
    }

    /// Copies one track's samples from the reader to the writer on its own queue.
    private final class Pump: @unchecked Sendable {  // after init, everything is touched only on `queue`
        private let output: AVAssetReaderOutput
        private let input: AVAssetWriterInput
        private let queue: DispatchQueue
        private var continuation: CheckedContinuation<Void, Never>?
        private var finished = false

        init(output: AVAssetReaderOutput, input: AVAssetWriterInput) {
            self.output = output
            self.input = input
            queue = DispatchQueue(label: "VideoCompressor.\(input.mediaType.rawValue)")
        }

        /// Returns when the track is copied, or early when the task is cancelled.
        func run() async {
            await withTaskCancellationHandler {
                await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                    queue.async { self.start(continuation) }
                }
            } onCancel: {
                queue.async { self.finish() }
            }
        }

        private func start(_ continuation: CheckedContinuation<Void, Never>) {
            // Cancellation can get to the queue first.
            guard !finished else { return continuation.resume() }
            self.continuation = continuation
            input.requestMediaDataWhenReady(on: queue) {
                while !self.finished, self.input.isReadyForMoreMediaData {
                    guard let buffer = self.output.copyNextSampleBuffer(), self.input.append(buffer) else { return self.finish() }
                }
            }
        }

        /// The writer may call back again after the last sample; only the first finish counts.
        private func finish() {
            guard !finished else { return }
            finished = true
            input.markAsFinished()
            continuation?.resume()
            continuation = nil
        }
    }
}
