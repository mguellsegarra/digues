import SwiftUI

extension LottieSticker {
    @MainActor static func poster(_ path: String) -> UIImage? {
        posterFrame(path).map { UIImage(cgImage: $0) }
    }

    /// The first frame as a picture, for places that take a still image.
    @MainActor static func firstFrame(_ path: String, side: CGFloat) async -> UIImage? {
        await firstFrameImage(path, side: side).map { UIImage(cgImage: $0) }
    }
}

/// Soft rounded skeleton with a synchronized horizontal shimmer sweep while a sticker loads its first frame.
struct StickerSkeletonView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            let shape = RoundedRectangle(cornerRadius: max(6, side * 0.22), style: .continuous)
            if reduceMotion {
                shape.fill(Color.secondary.opacity(0.12))
            } else {
                TimelineView(.animation(minimumInterval: 1 / 30)) { context in
                    let period = 1.2
                    let progress = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: period) / period
                    let offset = (progress * 2.4 - 1.2) * max(proxy.size.width, 1)
                    shape
                        .fill(Color.secondary.opacity(0.10))
                        .overlay {
                            LinearGradient(
                                colors: [.clear, Color.primary.opacity(0.08), .clear],
                                startPoint: .leading, endPoint: .trailing
                            )
                            .frame(width: max(proxy.size.width * 0.8, 24))
                            .offset(x: offset)
                        }
                        .clipShape(shape)
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// A Lottie sticker.
struct LottieStickerView: View {
    /// `chat` loops at up to 60 fps (or plays once when sticker animations are off); `grid` loops at 30 fps
    /// (or holds frame 0); `still` always holds frame 0.
    enum Motion { case chat, grid, still }

    let path: String
    var motion = Motion.chat
    /// The packed bytes of a sticker with no file yet (a pack being previewed); `path` then only names it.
    var packed: Data?
    var showsSkeleton = true
    /// Paired with its file, so a reused view never shows another sticker.
    @State private var loaded: (path: String, animation: LottieSticker.Animation)?
    @State private var readyPath: String?
    @State private var failedPath: String?

    init(path: String, motion: Motion = .chat, packed: Data? = nil, showsSkeleton: Bool = true) {
        self.path = path
        self.motion = motion
        self.packed = packed
        self.showsSkeleton = showsSkeleton
        if LottieSticker.poster(path) != nil {
            _readyPath = State(initialValue: path)
        }
    }

    var body: some View {
        let animates = PowerSaving.shared.allows(.stickerAnimations)
        let playback: LottieFramesPlayer.Playback =
            switch motion {
            case .chat: animates ? .loop : .once
            case .grid where animates: .loop
            case .grid, .still: .still
            }
        let tier: LottieFramesPlayer.Tier =
            switch motion {
            case .chat: .chat
            case .grid: .grid
            case .still: .still
            }
        // A view reused for another sticker reads the warm cache too, so it never shows an empty frame.
        let animation = loaded?.path == path ? loaded?.animation : LottieSticker.cached(path)
        let isReady = readyPath == path || LottieSticker.poster(path) != nil
        let failed = failedPath == path || LottieSticker.isRefused(path)
        ZStack {
            if let animation {
                LottieFramesView(animation: animation, key: path, playback: playback, tier: tier) {
                    guard readyPath != path else { return }
                    withAnimation(.easeOut(duration: 0.2)) { readyPath = path }
                }
            } else {
                Color.clear
            }
            if showsSkeleton, !isReady, !failed {
                StickerSkeletonView()
                    .transition(.opacity)
            }
        }
        .task(id: path) {
            guard loaded?.path != path else { return }
            let animation = await LottieSticker.animation(path, packed: packed)
            guard !Task.isCancelled else { return }
            if let animation {
                loaded = (path, animation)
            } else {
                failedPath = path
            }
        }
    }
}

/// A sticker drawn from software-rasterized bitmaps on a shared display clock with 1-frame lookahead.
private struct LottieFramesView: UIViewRepresentable {
    let animation: LottieSticker.Animation
    let key: String
    let playback: LottieFramesPlayer.Playback
    let tier: LottieFramesPlayer.Tier
    let onFirstFrame: () -> Void

    func makeUIView(context: Context) -> LottieFramesPlayer { LottieFramesPlayer() }

    func updateUIView(_ view: LottieFramesPlayer, context: Context) {
        view.onFirstFrame = onFirstFrame
        view.show(animation, key: key, playback: playback, tier: tier)
    }

    static func dismantleUIView(_ view: LottieFramesPlayer, coordinator: ()) {
        view.onFirstFrame = nil
        view.stop()
    }
}

@MainActor final class LottieFramesPlayer: UIView {
    enum Playback: Equatable { case loop, once, still }

    enum Tier: Equatable {
        case chat, grid, strip, still

        var maxSide: Int {
            switch self {
            case .chat: 384
            case .grid: 160
            case .strip: 96
            case .still: 160
            }
        }

        var maxFPS: Double {
            switch self {
            case .chat:
                let info = ProcessInfo.processInfo
                return (info.isLowPowerModeEnabled || info.thermalState == .serious || info.thermalState == .critical) ? 30 : 60
            case .grid, .strip:
                return 30
            case .still:
                return 1
            }
        }

        var highPriority: Bool { self == .chat }
    }

    var onFirstFrame: (() -> Void)?
    private var notifiedKey = ""
    private var playback = Playback.loop
    private var tier = Tier.chat
    private var animation: LottieSticker.Animation?
    private var key = ""
    private var frames: LottieFrames?
    private var started: CFTimeInterval = 0
    private var shown = -1
    private var pendingElapsed: CFTimeInterval?
    private var nextFrame: (index: Int, image: CGImage)?
    private var inFlightToken: StickerCancelToken?
    /// Bumped whenever the sticker, its playback or its size changes, so a frame drawn for the old one is dropped.
    private var generation = 0
    private var registered = false

    /// Carries the flying stand-in's phase and frame over to a chat cell built after landing (consumed once per key).
    private static var handoffs: [String: (started: CFTimeInterval, shown: Int, contents: Any?, at: CFTimeInterval)] = [:]

    static func recordHandoff(from standIn: LottieFramesPlayer, for key: String) {
        let now = CACurrentMediaTime()
        handoffs = handoffs.filter { now - $0.value.at < 2 }
        handoffs[key] = (standIn.started, standIn.shown, standIn.layer.contents, now)
    }

    private func takeHandoff() -> Bool {
        guard let entry = Self.handoffs.removeValue(forKey: key), CACurrentMediaTime() - entry.at < 2 else { return false }
        started = entry.started
        shown = entry.shown
        if let contents = entry.contents { layer.contents = contents }
        return true
    }

    var targetFPS: Double { frames?.fps ?? tier.maxFPS }

    /// Elapsed playback time in seconds (fps-independent), so a grid player (30 fps) hands off cleanly to chat (60 fps).
    var currentElapsed: CFTimeInterval? {
        guard registered, started > 0 else { return nil }
        return max(0, CACurrentMediaTime() - started)
    }

    /// Takes over a flying stand-in on landing: its timeline and the frame it shows, so the revealed chat cell never
    /// shows a frame of its own earlier phase while the next one decodes.
    func adopt(_ standIn: LottieFramesPlayer) {
        pauseInFlightWork()
        started = standIn.started
        shown = standIn.shown
        if let contents = standIn.layer.contents { layer.contents = contents }
        if registered {
            present(at: CACurrentMediaTime())
        }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        layer.contentsGravity = .resizeAspect
        isUserInteractionEnabled = false
    }

    required init?(coder: NSCoder) { nil }

    nonisolated static func frameIndex(elapsed: CFTimeInterval, fps: Double, count: Int, playback: Playback) -> Int {
        guard count > 1 else { return 0 }
        let step = max(0, Int(elapsed * fps))
        return switch playback {
        case .loop: step % count
        case .once: min(step, count - 1)
        case .still: 0
        }
    }

    /// Whether a pre-decoded frame should be presented on this tick (either on time or catching up after a late decode).
    nonisolated static func shouldPresent(readyIndex: Int, targetIndex: Int, shownIndex: Int) -> Bool {
        readyIndex == targetIndex || (readyIndex != shownIndex && shownIndex != targetIndex)
    }

    func show(
        _ animation: LottieSticker.Animation, key: String, playback: Playback, tier: Tier,
        startingElapsed: CFTimeInterval? = nil
    ) {
        let contentChanged = key != self.key || animation.contentHash != self.animation?.contentHash
        guard contentChanged || playback != self.playback || tier != self.tier else { return }
        if contentChanged {
            self.animation = animation
            self.key = key
            notifiedKey = ""
            frames = nil
            // Frame 0 drawn at another size, if any, so a reused view or a flight never starts empty.
            layer.contents = LottieFrames.poster(key)
        }
        self.playback = playback
        self.tier = tier
        pendingElapsed = startingElapsed
        stop()
        started = CACurrentMediaTime()
        shown = -1
        start()
    }

    func refreshPowerTier() {
        guard window != nil, animation != nil, bounds.width > 0 else { return }
        start()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        start()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { stop() } else { start() }
    }

    func stop() {
        if registered {
            registered = false
            StickerDisplayClock.shared.unregister(self)
        }
        pauseInFlightWork()
        frames?.releaseRendererIfIdle()
    }

    func pauseInFlightWork() {
        generation += 1
        inFlightToken?.cancel()
        inFlightToken = nil
        nextFrame = nil
    }

    private func start() {
        guard let window, let animation, bounds.width > 0 else { return }
        let rawSide = Int((bounds.width * window.screen.scale).rounded(.up))
        let capped = min(rawSide, tier.maxSide)
        // Align to 16 pixels so software row stride stays 64-byte aligned with zero padding waste.
        let side = max(16, (capped + 15) & ~15)
        let maxFPS = tier.maxFPS
        if frames?.side != side || frames?.maxFPS != maxFPS {
            pauseInFlightWork()
            frames = LottieFrames.shared(animation, key: key, side: side, maxFPS: maxFPS, highPriority: tier.highPriority)
            let now = CACurrentMediaTime()
            started = now
            shown = -1
            if let elapsed = pendingElapsed {
                pendingElapsed = nil
                started = now - max(0, elapsed)
            } else if tier == .chat, takeHandoff() {
                // The stand-in's frame stays until this view decodes the next one.
            } else if let first = frames?.firstFrame.withLock({ $0 }) {
                nextFrame = (0, first)
            }
        }
        guard !registered, frames != nil else { return }
        registered = true
        StickerDisplayClock.shared.register(self)
        present(at: CACurrentMediaTime())
    }

    /// Called synchronously on the shared display link inside one batched `CATransaction`.
    func present(at timestamp: CFTimeInterval) {
        guard let frames else { return }
        let index = Self.frameIndex(elapsed: timestamp - started, fps: frames.fps, count: frames.count, playback: playback)
        if index == shown {
            if playback == .still || (playback == .once && index == frames.count - 1) {
                stop()
                return
            }
            prefetchNext(after: index, frames: frames)
            return
        }
        if let ready = nextFrame, Self.shouldPresent(readyIndex: ready.index, targetIndex: index, shownIndex: shown) {
            nextFrame = nil
            layer.contents = ready.image
            shown = ready.index
            if notifiedKey != key {
                notifiedKey = key
                onFirstFrame?()
            }
            if playback == .still || (playback == .once && ready.index == frames.count - 1) {
                stop()
                return
            }
            prefetchNext(after: index, frames: frames)
            return
        }
        requestFrame(index, from: frames)
    }

    private func prefetchNext(after index: Int, frames: LottieFrames) {
        guard frames.count > 1, inFlightToken == nil else { return }
        let upcoming: Int
        switch playback {
        case .loop: upcoming = (index + 1) % frames.count
        case .once:
            guard index + 1 < frames.count else { return }
            upcoming = index + 1
        case .still: return
        }
        if nextFrame?.index == upcoming { return }
        requestFrame(upcoming, from: frames)
    }

    private func requestFrame(_ index: Int, from frames: LottieFrames) {
        // At most one decode in flight per player so slow frames never snowball the worker queue.
        guard inFlightToken == nil else { return }
        let token = StickerCancelToken()
        inFlightToken = token
        let generation = generation
        let key = key
        frames.decodeAsync(index, cancelToken: token) { [weak self] image in
            guard let self, generation == self.generation else { return }
            self.inFlightToken = nil
            guard let image else { return }
            if self.shown == -1, index == 0 {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                self.layer.contents = image
                CATransaction.commit()
                self.shown = 0
                if self.notifiedKey != key {
                    self.notifiedKey = key
                    self.onFirstFrame?()
                }
                if self.playback == .still {
                    self.stop()
                } else {
                    self.prefetchNext(after: 0, frames: frames)
                }
            } else {
                self.nextFrame = (index, image)
            }
        }
    }
}
