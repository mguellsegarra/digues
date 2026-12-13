import AppKit
import QuartzCore

/// One display link for every animated sticker on screen. Each tick swaps all frames in one `CATransaction`; a player
/// scrolled out of its clip view, hidden, or in an occluded window gets no ticks until it shows again.
@MainActor final class StickerDisplayClock: NSObject {
    static let shared = StickerDisplayClock()

    private final class Entry {
        weak var player: LottieFramesPlayer?
        var visible = true

        init(_ player: LottieFramesPlayer) { self.player = player }
    }

    private var entries: [ObjectIdentifier: Entry] = [:]
    private var link: CADisplayLink?
    private weak var linkScreen: NSScreen?
    private var activeRange: CAFrameRateRange?
    private var isTicking = false
    /// A change made during a tick, applied once the tick ends.
    private var needsLinkUpdate = false
    private var visibilityTick = 0

    /// Up to 60 for a chat sticker, 30 for grids; 5 while nothing registered is on screen, which only polls visibility.
    nonisolated static func frameRateRange(maxRequestedFPS: Double, anyVisible: Bool = true) -> CAFrameRateRange {
        guard anyVisible else { return CAFrameRateRange(minimum: 5, maximum: 10, preferred: 5) }
        if maxRequestedFPS > 30 { return CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60) }
        return CAFrameRateRange(minimum: 30, maximum: 30, preferred: 30)
    }

    override private init() {
        super.init()
        let center = NotificationCenter.default
        // A window moved to another display follows its refresh rate and colour space.
        for name in [
            NSApplication.didHideNotification, NSApplication.didUnhideNotification, NSWindow.didChangeScreenNotification,
        ] {
            center.addObserver(self, selector: #selector(environmentChanged), name: name, object: nil)
        }
        center.addObserver(
            self, selector: #selector(screensChanged), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        // Power and thermal changes are posted on a background queue.
        for name in [Notification.Name.NSProcessInfoPowerStateDidChange, ProcessInfo.thermalStateDidChangeNotification] {
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.environmentChanged() }
            }
        }
    }

    func register(_ player: LottieFramesPlayer) {
        let id = ObjectIdentifier(player)
        let entry = entries[id] ?? Entry(player)
        entry.player = player
        entry.visible = Self.isVisible(player)
        entries[id] = entry
        if isTicking { needsLinkUpdate = true } else { updateLink() }
    }

    func unregister(_ player: LottieFramesPlayer) {
        entries.removeValue(forKey: ObjectIdentifier(player))
        if isTicking { needsLinkUpdate = true } else { updateLink() }
    }

    @objc private func environmentChanged() {
        for entry in entries.values { entry.player?.refreshPowerTier() }
        if isTicking { needsLinkUpdate = true } else { updateLink() }
    }

    @objc private func screensChanged() {
        stopLink()
        updateLink()
    }

    private func updateLink() {
        entries = entries.filter { $0.value.player != nil }
        guard !NSApp.isHidden, !entries.isEmpty else {
            stopLink()
            return
        }
        var maxFPS: Double = 30
        var anyVisible = false
        var screen: NSScreen?
        for entry in entries.values {
            guard entry.visible, let player = entry.player else { continue }
            anyVisible = true
            maxFPS = max(maxFPS, player.targetFPS)
            screen = screen ?? player.window?.screen
        }
        let range = Self.frameRateRange(maxRequestedFPS: maxFPS, anyVisible: anyVisible)
        // The link follows the display the stickers are on, so a 120 Hz panel and a 60 Hz one each get their own pace.
        if let link, screen == nil || screen === linkScreen {
            if activeRange != range {
                link.preferredFrameRateRange = range
                activeRange = range
            }
            return
        }
        stopLink()
        guard let screen = screen ?? NSScreen.main else { return }
        let link = screen.displayLink(target: self, selector: #selector(tick(_:)))
        link.preferredFrameRateRange = range
        // Common modes: stickers keep playing while the history is scrolled or a menu tracks.
        link.add(to: .main, forMode: .common)
        self.link = link
        linkScreen = screen
        activeRange = range
    }

    private func stopLink() {
        link?.invalidate()
        link = nil
        linkScreen = nil
        activeRange = nil
    }

    @objc private func tick(_ link: CADisplayLink) {
        visibilityTick += 1
        // Idle ticks only poll visibility, so an uncovered window resumes on the next one.
        let checkVisibility = visibilityTick >= 6 || activeRange?.preferred == 5
        if checkVisibility { visibilityTick = 0 }
        isTicking = true
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let timestamp = link.targetTimestamp
        for entry in Array(entries.values) {
            guard let player = entry.player else {
                needsLinkUpdate = true
                continue
            }
            if checkVisibility {
                let visible = Self.isVisible(player)
                if visible != entry.visible {
                    entry.visible = visible
                    needsLinkUpdate = true
                    if !visible { player.pauseInFlightWork() }
                }
            }
            guard entry.visible else { continue }
            player.present(at: timestamp)
        }
        CATransaction.commit()
        isTicking = false
        if needsLinkUpdate {
            needsLinkUpdate = false
            updateLink()
        }
    }

    /// `visibleRect` is already clipped by every enclosing clip view, as in the reference player.
    static func isVisible(_ view: NSView) -> Bool {
        // The snapshot window sits off screen on purpose, so it counts as shown.
        guard let window = view.window, window.isVisible,
            window.occlusionState.contains(.visible) || Snapshot.isEnabled,
            !view.isHiddenOrHasHiddenAncestor, view.alphaValue > 0.01
        else { return false }
        return !view.visibleRect.isEmpty
    }
}

/// Plays a `.tgs` sticker from software-rasterized frames on the shared display clock, one frame decoded ahead.
@MainActor final class LottieFramesPlayer: NSView {
    enum Playback: Equatable { case loop, once, still }

    enum Tier: Equatable {
        case chat, grid, strip, still

        var maxSide: Int {
            switch self {
            case .chat: 384
            case .grid, .still: 160
            case .strip: 96
            }
        }

        var maxFPS: Double {
            switch self {
            case .chat:
                let info = ProcessInfo.processInfo
                return info.isLowPowerModeEnabled || info.thermalState == .serious || info.thermalState == .critical ? 30 : 60
            case .grid, .strip: return 30
            case .still: return 1
            }
        }

        var highPriority: Bool { self == .chat }
    }

    /// Called once per sticker when its first frame shows.
    var onFirstFrame: (() -> Void)?
    /// The file isn't a sticker that can be played.
    var onFailure: (() -> Void)?
    /// A soft placeholder until the first frame, for places with nothing behind the sticker.
    var showsSkeleton = true {
        didSet { updateSkeleton() }
    }
    private(set) var path: String?
    private let picture = CALayer()
    private var skeleton: CALayer?
    private var loadTask: Task<Void, Never>?
    private var notifiedKey = ""
    private var playback = Playback.loop
    private var tier = Tier.chat
    private var sticker: LottieSticker.Animation?
    private var key = ""
    private var frames: LottieFrames?
    private var started: CFTimeInterval = 0
    private var shown = -1
    private var nextFrame: (index: Int, image: CGImage)?
    private var inFlightToken: StickerCancelToken?
    /// Bumped whenever the sticker, its playback or its size changes, so a frame drawn for the old one is dropped.
    private var generation = 0
    private var registered = false
    /// The renderer refused a frame of this sticker: it stays as it is instead of retrying on every tick.
    private var renderFailed = false

    var targetFPS: Double { frames?.fps ?? tier.maxFPS }
    var hasFrame: Bool { picture.contents != nil }
    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        picture.contentsGravity = .resizeAspect
        picture.actions = ["contents": NSNull(), "bounds": NSNull(), "position": NSNull(), "opacity": NSNull()]
        layer?.addSublayer(picture)
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { nil }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    nonisolated static func frameIndex(elapsed: CFTimeInterval, fps: Double, count: Int, playback: Playback) -> Int {
        guard count > 1 else { return 0 }
        let step = max(0, Int(elapsed * fps))
        return switch playback {
        case .loop: step % count
        case .once: min(step, count - 1)
        case .still: 0
        }
    }

    /// Whether a decoded frame shows on this tick: on time, or catching up after a late decode.
    nonisolated static func shouldPresent(readyIndex: Int, targetIndex: Int, shownIndex: Int) -> Bool {
        readyIndex == targetIndex || (readyIndex != shownIndex && shownIndex != targetIndex)
    }

    /// Plays the sticker at `path`. `packed` gives the bytes of a sticker with no file yet (a pack being previewed);
    /// `path` then only names it.
    func show(path: String, packed: Data? = nil, playback: Playback, tier: Tier) {
        if path == self.path, let sticker {
            show(sticker, key: path, playback: playback, tier: tier)
            return
        }
        self.path = path
        self.playback = playback
        self.tier = tier
        loadTask?.cancel()
        loadTask = nil
        // A reused view shows the warm frame of its new sticker at once, never the previous one.
        picture.contents = LottieFrames.poster(path)
        sticker = nil
        key = path
        frames = nil
        stop()
        updateSkeleton()
        if let cached = LottieSticker.cached(path) {
            show(cached, key: path, playback: playback, tier: tier)
            return
        }
        loadTask = Task { [weak self] in
            let animation = await LottieSticker.animation(path, packed: packed)
            guard !Task.isCancelled, let self, self.path == path else { return }
            self.loadTask = nil
            if let animation {
                // Playback may have changed while the file was read.
                self.show(animation, key: path, playback: self.playback, tier: self.tier)
            } else {
                self.updateSkeleton()
                self.onFailure?()
            }
        }
    }

    /// Switches between looping and playing once, or resumes a stopped player where its clock is.
    func play(_ playback: Playback) {
        guard let sticker else {
            self.playback = playback
            return
        }
        if playback != self.playback {
            show(sticker, key: key, playback: playback, tier: tier)
        } else {
            start()
        }
    }

    /// Empties the player for reuse.
    func clear() {
        loadTask?.cancel()
        loadTask = nil
        stop()
        path = nil
        sticker = nil
        key = ""
        renderFailed = false
        frames = nil
        picture.contents = nil
        updateSkeleton()
    }

    private func show(_ animation: LottieSticker.Animation, key: String, playback: Playback, tier: Tier) {
        let contentChanged = key != self.key || animation.contentHash != self.sticker?.contentHash || frames == nil
        guard contentChanged || playback != self.playback || tier != self.tier else { return }
        if contentChanged {
            self.sticker = animation
            self.key = key
            notifiedKey = ""
            renderFailed = false
            frames = nil
            if let poster = LottieFrames.poster(key) { picture.contents = poster }
        }
        self.playback = playback
        self.tier = tier
        stop()
        started = CACurrentMediaTime()
        shown = -1
        start()
    }

    func refreshPowerTier() {
        guard window != nil, sticker != nil, bounds.width > 0 else { return }
        start()
    }

    override func layout() {
        super.layout()
        picture.frame = bounds
        skeleton?.frame = bounds
        skeleton?.cornerRadius = max(6, bounds.width * 0.22)
        start()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { stop() } else { start() }
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        start()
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
        guard let window, let animation = sticker, bounds.width > 0, !renderFailed else { return }
        let rawSide = Int((bounds.width * window.backingScaleFactor).rounded(.up))
        // Aligned to 16 pixels so the row stride stays 64-byte aligned with no padding.
        let side = max(16, (min(rawSide, tier.maxSide) + 15) & ~15)
        let maxFPS = tier.maxFPS
        StickerColorTarget.adopt(window.colorSpace?.cgColorSpace)
        var rebuilt = false
        if frames?.side != side || frames?.maxFPS != maxFPS || frames?.color !== StickerColorTarget.current {
            rebuilt = true
            pauseInFlightWork()
            frames = LottieFrames.shared(animation, key: key, side: side, maxFPS: maxFPS, highPriority: tier.highPriority)
            started = CACurrentMediaTime()
            shown = -1
            if let first = frames?.firstFrame.withLock({ $0 }) { nextFrame = (0, first) }
        }
        guard !registered, let frames else { return }
        // A sticker that played to its end stays on its last frame; layout passes don't wake the clock for it.
        if !rebuilt, shown >= 0, isFinished(shown, frames: frames) { return }
        registered = true
        StickerDisplayClock.shared.register(self)
        present(at: CACurrentMediaTime())
    }

    /// Called on the shared display link inside one batched `CATransaction`.
    func present(at timestamp: CFTimeInterval) {
        guard let frames else { return }
        let index = Self.frameIndex(elapsed: timestamp - started, fps: frames.fps, count: frames.count, playback: playback)
        if index == shown {
            if isFinished(index, frames: frames) {
                stop()
                return
            }
            prefetchNext(after: index, frames: frames)
            return
        }
        if let ready = nextFrame, Self.shouldPresent(readyIndex: ready.index, targetIndex: index, shownIndex: shown) {
            nextFrame = nil
            display(ready.image, index: ready.index)
            if isFinished(ready.index, frames: frames) {
                stop()
                return
            }
            prefetchNext(after: index, frames: frames)
            return
        }
        requestFrame(index, from: frames)
    }

    private func isFinished(_ index: Int, frames: LottieFrames) -> Bool {
        playback == .still || (playback == .once && index == frames.count - 1)
    }

    private func display(_ image: CGImage, index: Int) {
        picture.contents = image
        shown = index
        guard notifiedKey != key else { return }
        notifiedKey = key
        updateSkeleton()
        onFirstFrame?()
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
        // One decode in flight per player, so slow frames never pile up on the worker queue.
        guard inFlightToken == nil else { return }
        let token = StickerCancelToken()
        inFlightToken = token
        let generation = generation
        frames.decodeAsync(index, cancelToken: token) { [weak self] image in
            guard let self, generation == self.generation else { return }
            self.inFlightToken = nil
            guard let image else {
                self.renderFailed = true
                self.stop()
                if self.shown == -1 { self.onFailure?() }
                return
            }
            guard self.shown == -1, index == 0 else {
                self.nextFrame = (index, image)
                return
            }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            self.display(image, index: 0)
            CATransaction.commit()
            if self.playback == .still { self.stop() } else { self.prefetchNext(after: 0, frames: frames) }
        }
    }

    private func updateSkeleton() {
        let failed = path.map(LottieSticker.isRefused) ?? true
        let wanted = showsSkeleton && picture.contents == nil && !failed
        guard wanted != (skeleton != nil) else { return }
        if wanted {
            let shape = CALayer()
            shape.backgroundColor = NSColor.secondaryLabelColor.withAlphaComponent(0.12).cgColor
            shape.cornerCurve = .continuous
            shape.frame = bounds
            shape.cornerRadius = max(6, bounds.width * 0.22)
            layer?.insertSublayer(shape, below: picture)
            skeleton = shape
        } else {
            let shape = skeleton
            skeleton = nil
            CATransaction.begin()
            CATransaction.setDisableActions(false)
            CATransaction.setAnimationDuration(0.2)
            CATransaction.setCompletionBlock { shape?.removeFromSuperlayer() }
            shape?.opacity = 0
            CATransaction.commit()
        }
    }

    isolated deinit {
        loadTask?.cancel()
        if registered { StickerDisplayClock.shared.unregister(self) }
        inFlightToken?.cancel()
    }
}
