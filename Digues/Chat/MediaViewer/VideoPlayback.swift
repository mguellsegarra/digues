import AVFoundation
import SwiftUI

/// One video's player and its progress, shared by the page (picture) and the chrome (controls).
@MainActor @Observable
final class VideoPlayback {
    let player: AVPlayer
    private(set) var isPlaying = false
    private(set) var time: Double = 0
    private(set) var duration: Double
    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored private var endObserver: NSObjectProtocol?
    @ObservationIgnored private var resumeAfterScrub = false

    init(url: URL, durationMs: Int?) {
        player = AVPlayer(url: url)
        duration = Double(durationMs ?? 0) / 1000
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 30), queue: .main) { [weak self] time in
            MainActor.assumeIsolated { self?.tick(time) }
        }
        endObserver = NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification,
                                                             object: player.currentItem, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.finished() }
        }
    }

    isolated deinit {
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
    }

    var progress: Double { duration > 0 ? min(1, time / duration) : 0 }

    func play() {
        try? AVAudioSession.sharedInstance().setCategory(.playback)
        if duration > 0 && time >= duration - 0.05 { player.seek(to: .zero) }
        player.play()
        isPlaying = true
    }

    func pause() {
        player.pause()
        isPlaying = false
    }

    func toggle() { isPlaying ? pause() : play() }

    func beginScrub() {
        resumeAfterScrub = isPlaying
        player.pause()
    }

    func scrub(to fraction: Double) {
        time = max(0, min(1, fraction)) * duration
        player.seek(to: CMTime(seconds: time, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    func endScrub() {
        if resumeAfterScrub { player.play() }
    }

    private func tick(_ cmTime: CMTime) {
        if let itemDuration = player.currentItem?.duration, itemDuration.isNumeric, itemDuration.seconds > 0 {
            duration = itemDuration.seconds
        }
        time = cmTime.seconds.isFinite ? cmTime.seconds : 0
    }

    private func finished() {
        isPlaying = false
        time = duration
    }
}

/// Video scrubber: a 44pt panel-glass capsule; elapsed time 16pt from the left, remaining time
/// (counting down, no minus sign) 16pt from the right, both 13pt regular; the 8pt round line
/// runs between 58pt insets, wider when a time needs more than 4 characters.
struct VideoScrubber: View {
    let playback: VideoPlayback
    @State private var isScrubbing = false

    var body: some View {
        let left = Self.format(playback.time)
        let right = Self.format(Self.remaining(time: playback.time, duration: playback.duration))
        GeometryReader { geometry in
            let width = geometry.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.42))
                Capsule().fill(.white).frame(width: max(8, width * playback.progress))
            }
            .frame(height: isScrubbing ? 10 : 8)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { value in
                    if !isScrubbing {
                        isScrubbing = true
                        playback.beginScrub()
                    }
                    playback.scrub(to: value.location.x / max(1, width))
                }
                .onEnded { _ in
                    isScrubbing = false
                    playback.endScrub()
                })
        }
        .padding(.leading, Self.trackInset(left))
        .padding(.trailing, Self.trackInset(right))
        .overlay {
            HStack {
                Text(left)
                Spacer(minLength: 0)
                Text(right)
            }
            .font(.system(size: 13))
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .allowsHitTesting(false)
        }
        .frame(height: 44)
        .diguesGlassPill(.panel)
        .animation(.easeOut(duration: 0.15), value: isScrubbing)
        .accessibilityElement()
        .accessibilityLabel("Playback position")
        .accessibilityValue("\(left) of \(Self.format(playback.duration))")
        .accessibilityAdjustableAction { direction in
            let step = 5 / max(1, playback.duration)
            playback.scrub(to: playback.progress + (direction == .increment ? step : -step))
        }
    }

    /// 58pt, or min(100, 16 + text width + 8) for strings longer than 4 characters ("10:00", "1:00:00").
    static func trackInset(_ text: String) -> CGFloat {
        guard text.count > 4 else { return 58 }
        let width = (text as NSString).size(withAttributes: [.font: UIFont.systemFont(ofSize: 13)]).width
        return min(100, 16 + width + 8)
    }

    /// Remaining time: abs(floor(time - duration)).
    static func remaining(time: Double, duration: Double) -> Double {
        guard time.isFinite, duration.isFinite else { return 0 }
        return abs((time - duration).rounded(.down))
    }

    static func format(_ seconds: Double) -> String {
        let total = Int(seconds.isFinite ? max(0, seconds.rounded(.down)) : 0)
        return total >= 3600
            ? String(format: "%d:%02d:%02d", total / 3600, total / 60 % 60, total % 60)
            : String(format: "%d:%02d", total / 60, total % 60)
    }
}
