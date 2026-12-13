import Compression
import Lottie
import SwiftUI
import Synchronization

/// Animated stickers stored as gzipped Lottie JSON (`.tgs`), drawn on a 512pt square canvas.
enum LottieSticker {
    /// Real stickers are under 64 KB packed, a few hundred KB unpacked and a few seconds long; anything bigger is refused.
    /// A received file over `maxFileBytes` shows as a file without being opened.
    nonisolated static let maxFileBytes = 128 << 10
    nonisolated static let maxJSONBytes = 1 << 20
    nonisolated static let maxSide: Double = 1536
    nonisolated static let maxDuration: TimeInterval = 9
    nonisolated static let maxFrameRate: Double = 360
    nonisolated static let maxFrames: Double = 600
    /// Layers counted with every precomp expanded, and how deep precomps nest; real stickers stay under 600 and 3.
    nonisolated static let maxLayers = 2000
    nonisolated static let maxNesting = 8
    /// Shape items counted the same way; real stickers stay under 2000.
    nonisolated static let maxShapes = 10_000
    /// Files already refused, so a bad one is not unpacked and parsed again on every appearance.
    private nonisolated static let refused = Mutex<Set<String>>([])

    nonisolated static func isRefused(_ path: String) -> Bool {
        refused.withLock { $0.contains(path) }
    }

    /// Files rewritten in place (a pack update) and how many times, so their next read misses the cache.
    private nonisolated static let rewrites = Mutex<[String: Int]>([:])

    /// The cache key: the path, plus a count once its pack was rewritten, as Lottie's cache can't drop one entry.
    private nonisolated static func cacheKey(_ path: String) -> String {
        let count = rewrites.withLock { $0.first { path.hasPrefix($0.key) }?.value ?? 0 }
        return count == 0 ? path : "\(path)#\(count)"
    }

    @MainActor static func prepareForChat(_ path: String) async {
        guard let animation = await animation(path), !Task.isCancelled, LottieFrames.poster(path) == nil else { return }
        // Keep only a small still while the full-size renderer starts.
        if let frame = await LottieFrames(animation, side: 160).image(0), !Task.isCancelled {
            LottieFrames.remember(frame, for: path)
        }
    }

    @MainActor static func poster(_ path: String) -> UIImage? {
        LottieFrames.poster(path).map { UIImage(cgImage: $0) }
    }

    static func cached(_ path: String) -> LottieAnimation? {
        DefaultAnimationCache.sharedCache.animation(forKey: cacheKey(path))
    }

    /// The parsed animation, from the cache when it was read before; nil when the file isn't a Lottie sticker.
    /// `packed` gives the bytes of a sticker that has no file yet (a pack being previewed); `path` then only names it.
    @concurrent static func animation(_ path: String, packed: Data? = nil) async -> LottieAnimation? {
        let cache = DefaultAnimationCache.sharedCache
        let key = cacheKey(path)
        if let cached = cache.animation(forKey: key) { return cached }
        if isRefused(path) { return nil }
        guard let data = packed ?? (try? Data(contentsOf: URL(fileURLWithPath: path), options: .mappedIfSafe)),
            let animation = parse(data)
        else {
            refused.withLock { _ = $0.insert(path) }
            return nil
        }
        cache.setAnimation(animation, forKey: key)
        return animation
    }

    /// Reads `meta.digues` from a `.tgs` file without building the Lottie animation; nil when absent or invalid.
    @concurrent nonisolated static func packRef(in path: String) async -> StickerPackRef? {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path), options: .mappedIfSafe),
            data.count <= maxFileBytes,
            let json = gunzip(data, limit: maxJSONBytes)
        else { return nil }
        return StickerPackRef.parse(json: json)
    }

    /// The animation when the data unpacks to a plain Lottie sticker that fits.
    nonisolated static func parse(_ data: Data) -> LottieAnimation? {
        guard data.count <= maxFileBytes, let json = gunzip(data, limit: maxJSONBytes), isPlain(json),
            let animation = try? LottieAnimation.from(data: json), fits(animation)
        else { return nil }
        return animation
    }

    nonisolated static func fits(_ animation: LottieAnimation) -> Bool {
        let size = animation.size
        let frames = animation.endFrame - animation.startFrame
        return size.width > 0 && size.width <= maxSide && size.height > 0 && size.height <= maxSide
            && (1...maxFrameRate).contains(animation.framerate) && frames > 0 && frames <= maxFrames
            && animation.duration <= maxDuration
    }

    /// Refuses before Lottie builds anything: image assets, which a sticker never has and which decode at any size,
    /// precomps nested too deep (a cycle) or expanding to too many layers, and repeaters or too many shapes.
    nonisolated static func isPlain(_ json: Data) -> Bool {
        guard let root = try? JSONSerialization.jsonObject(with: json) as? [String: Any],
            let layers = root["layers"] as? [[String: Any]]
        else { return false }
        var precomps: [String: [[String: Any]]] = [:]
        for asset in root["assets"] as? [[String: Any]] ?? [] {
            guard let id = asset["id"] as? String, let assetLayers = asset["layers"] as? [[String: Any]] else { return false }
            precomps[id] = assetLayers
        }
        var budget = maxLayers
        var shapeBudget = maxShapes
        // The sticker format has no repeaters, and one can multiply its shapes without limit.
        func plain(_ shapes: [[String: Any]]) -> Bool {
            shapeBudget -= shapes.count
            return shapeBudget >= 0
                && shapes.allSatisfy { $0["ty"] as? String != "rp" && plain($0["it"] as? [[String: Any]] ?? []) }
        }
        func expands(_ layers: [[String: Any]], depth: Int) -> Bool {
            budget -= layers.count
            guard budget >= 0, depth <= maxNesting else { return false }
            return layers.allSatisfy { layer in
                guard plain(layer["shapes"] as? [[String: Any]] ?? []) else { return false }
                guard let ref = layer["refId"] as? String, let inner = precomps[ref] else { return true }
                return expands(inner, depth: depth + 1)
            }
        }
        return expands(layers, depth: 0)
    }

    /// Drops the drawn frames of stickers whose key starts with `prefix`, such as a closed sheet's pack.
    @MainActor static func dropFrames(keysStartingWith prefix: String) { LottieFrames.drop(keysStartingWith: prefix) }

    /// Forgets what was read from files whose bytes were replaced; other animations, such as pack covers, stay cached.
    @MainActor static func forget(pathsStartingWith prefix: String) {
        rewrites.withLock { $0[prefix, default: 0] += 1 }
        refused.withLock { $0 = $0.filter { !$0.hasPrefix(prefix) } }
        dropFrames(keysStartingWith: prefix)
    }

    /// The first frame as a picture, for places that take a still image.
    @MainActor static func firstFrame(_ path: String, side: CGFloat) async -> UIImage? {
        guard let animation = await animation(path) else { return nil }
        return await LottieFrames(animation, side: Int(side)).image(0).map { UIImage(cgImage: $0) }
    }

    /// Unpacks a gzip member (RFC 1952); nil when it isn't one or unpacks past `limit`.
    nonisolated static func gunzip(_ data: Data, limit: Int) -> Data? {
        let bytes = [UInt8](data)
        guard bytes.count > 18, bytes[0] == 0x1f, bytes[1] == 0x8b, bytes[2] == 8 else { return nil }
        let flags = bytes[3]
        var offset = 10
        if flags & 0x04 != 0 {
            offset += 2 + (Int(bytes[offset]) | Int(bytes[offset + 1]) << 8)
        }
        for flag: UInt8 in [0x08, 0x10] where flags & flag != 0 {
            // A zero-terminated file name or comment.
            while offset < bytes.count, bytes[offset] != 0 { offset += 1 }
            offset += 1
        }
        if flags & 0x02 != 0 { offset += 2 }
        // The last four bytes give the unpacked size modulo 2^32.
        let end = bytes.count - 8
        let size = bytes[end + 4..<bytes.count].reversed().reduce(0) { $0 << 8 | Int($1) }
        guard offset < end, size > 0, size <= limit else { return nil }
        // One spare byte: a stream longer than it claims fills it and is refused rather than cut.
        var output = [UInt8](repeating: 0, count: size + 1)
        let written = bytes[offset..<end].withUnsafeBufferPointer { source in
            guard let base = source.baseAddress else { return 0 }
            return compression_decode_buffer(&output, size + 1, base, source.count, nil, COMPRESSION_ZLIB)
        }
        return written == size ? Data(output[..<size]) : nil
    }
}

/// A Lottie sticker.
struct LottieStickerView: View {
    /// `chat` loops, or plays once while sticker animations are off; `grid` loops, or holds its first frame then;
    /// `still` always holds it.
    enum Motion { case chat, grid, still }

    let path: String
    var motion = Motion.chat
    /// The packed bytes of a sticker with no file yet (a pack being previewed); `path` then only names it.
    var packed: Data?
    /// Paired with its file, so a reused view never shows another sticker.
    @State private var loaded: (path: String, animation: LottieAnimation)?

    var body: some View {
        let animates = PowerSaving.shared.allows(.stickerAnimations)
        let playback: LottieFramesPlayer.Playback =
            switch motion {
            case .chat: animates ? .loop : .once
            case .grid where animates: .loop
            case .grid, .still: .still
            }
        // A view reused for another sticker reads the warm cache too, so it never shows an empty frame.
        let animation = loaded?.path == path ? loaded?.animation : LottieSticker.cached(path)
        Group {
            if let animation {
                LottieFramesView(animation: animation, key: path, playback: playback)
            } else {
                Color.clear
            }
        }
        .task(id: path) {
            guard loaded?.path != path else { return }
            let animation = await LottieSticker.animation(path, packed: packed)
            if !Task.isCancelled, let animation { loaded = (path, animation) }
        }
    }
}

/// A sticker drawn from bitmaps, as the reference client draws them: vector animations overload the render server and
/// main-thread drawing drops frames, so each frame is drawn off the main thread at the view's pixel size.
private struct LottieFramesView: UIViewRepresentable {
    let animation: LottieAnimation
    let key: String
    let playback: LottieFramesPlayer.Playback

    func makeUIView(context: Context) -> LottieFramesPlayer { LottieFramesPlayer() }

    func updateUIView(_ view: LottieFramesPlayer, context: Context) { view.show(animation, key: key, playback: playback) }

    static func dismantleUIView(_ view: LottieFramesPlayer, coordinator: ()) { view.stop() }
}

final class LottieFramesPlayer: UIView {
    enum Playback { case loop, once, still }

    private var playback = Playback.loop
    private var animation: LottieAnimation?
    private var key = ""
    private var frames: LottieFrames?
    private var started: CFTimeInterval = 0
    private var shown = -1
    private var drawing: Task<Void, Never>?
    /// Bumped whenever the sticker, its playback or its size changes, so a frame drawn for the old one is dropped.
    private var generation = 0
    private var link: CADisplayLink?

    override init(frame: CGRect) {
        super.init(frame: frame)
        layer.contentsGravity = .resizeAspect
        isUserInteractionEnabled = false
    }

    required init?(coder: NSCoder) { nil }

    func show(_ animation: LottieAnimation, key: String, playback: Playback) {
        guard key != self.key || playback != self.playback else { return }
        if key != self.key {
            self.animation = animation
            self.key = key
            frames = nil
            // Frame 0 drawn at another size, if any, so a reused view or a flight never starts empty.
            layer.contents = LottieFrames.poster(key)
        }
        self.playback = playback
        stop()
        started = CACurrentMediaTime()
        shown = -1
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
        link?.invalidate()
        link = nil
        drawing?.cancel()
        drawing = nil
        generation += 1
    }

    private func start() {
        guard let window, let animation, bounds.width > 0 else { return }
        let side = Int((bounds.width * window.screen.scale).rounded(.up))
        if frames?.side != side {
            drawing?.cancel()
            drawing = nil
            generation += 1
            frames = LottieFrames.shared(animation, key: key, side: side)
            started = CACurrentMediaTime()
            shown = -1
        }
        guard link == nil, let frames else { return }
        let link = CADisplayLink(target: self, selector: #selector(tick))
        let rate = Float(frames.fps)
        link.preferredFrameRateRange = CAFrameRateRange(minimum: min(30, rate), maximum: rate, preferred: rate)
        link.add(to: .main, forMode: .common)
        self.link = link
        tick()
    }

    /// One frame in flight at a time: a slow frame holds the last one on screen rather than queueing behind it.
    @objc private func tick() {
        guard let frames, drawing == nil else { return }
        let elapsed = Int((CACurrentMediaTime() - started) * frames.fps)
        let index =
            switch playback {
            case .loop: elapsed % frames.count
            case .once: min(elapsed, frames.count - 1)
            case .still: 0
            }
        guard index != shown else {
            if playback == .still || (playback == .once && index == frames.count - 1) { stop() }
            return
        }
        let generation = generation
        drawing = Task {
            let image = await frames.image(index)
            guard !Task.isCancelled, generation == self.generation else { return }
            drawing = nil
            layer.contents = image
            shown = index
        }
    }
}

/// The frames of one sticker at one pixel size, drawn on first use. Grid sizes keep them LZ4-packed (about 3 MB for a
/// 3-second loop at 210 px, against 31 MB unpacked); larger ones draw every frame, as few of them show at once.
private actor LottieFrames {
    nonisolated let side: Int
    nonisolated let fps: Double
    nonisolated let count: Int
    /// Rows padded to 64 bytes in sRGB, so Core Animation shows a frame without copying it on the main thread.
    private let rowBytes: Int
    private let animation: LottieAnimation
    /// Made on first use; let go once every frame is packed.
    private var renderer: Renderer?
    private var making: Task<Renderer?, Never>?
    private var packed: [Int: Data] = [:]
    /// Packing stops past this, and the rest of the loop is drawn each time, so a heavy sticker can't take the memory.
    private static let packBudget = 3 << 20
    private var packedBytes = 0
    /// Frame 0, for a view that needs a picture before its own size is drawn.
    nonisolated let firstFrame = Mutex<CGImage?>(nil)

    @MainActor private static let cache: NSCache<NSString, LottieFrames> = {
        let cache = NSCache<NSString, LottieFrames>()
        cache.countLimit = 48
        return cache
    }()

    /// The cache's keys, so a closed sheet can drop its pack's frames; NSCache can't list them.
    @MainActor private static var names: Set<String> = []

    @MainActor static func shared(_ animation: LottieAnimation, key: String, side: Int) -> LottieFrames {
        let name = "\(key)#\(side)"
        if let frames = cache.object(forKey: name as NSString) { return frames }
        let frames = LottieFrames(animation, side: side)
        cache.setObject(frames, forKey: name as NSString)
        names.insert(name)
        return frames
    }

    @MainActor private static let posters: NSCache<NSString, CGImage> = {
        let cache = NSCache<NSString, CGImage>()
        cache.countLimit = 64
        return cache
    }()

    @MainActor static func remember(_ frame: CGImage, for key: String) {
        posters.setObject(frame, forKey: key as NSString)
        names.insert(key + "#poster")
    }

    @MainActor static func poster(_ key: String) -> CGImage? {
        for name in names where name.hasPrefix(key + "#") {
            if let image = cache.object(forKey: name as NSString)?.firstFrame.withLock({ $0 }) { return image }
        }
        return posters.object(forKey: key as NSString)
    }

    @MainActor static func drop(keysStartingWith prefix: String) {
        for name in names where name.hasPrefix(prefix) && name.hasSuffix("#poster") {
            posters.removeObject(forKey: String(name.dropLast("#poster".count)) as NSString)
        }
        for name in names where name.hasPrefix(prefix) { cache.removeObject(forKey: name as NSString) }
        names = names.filter { !$0.hasPrefix(prefix) }
    }

    init(_ animation: LottieAnimation, side: Int) {
        self.animation = animation
        self.side = side
        fps = min(60, max(1, animation.framerate))
        count = max(1, Int((animation.duration * fps).rounded()))
        rowBytes = (side * 4 + 63) & ~63
    }

    /// Only this actor draws with it once it's handed over.
    private final class Renderer: @unchecked Sendable {
        let layer: LottieAnimationLayer
        let context: CGContext
        init(layer: LottieAnimationLayer, context: CGContext) {
            self.layer = layer
            self.context = context
        }
    }

    private func makeRenderer() async -> Renderer? {
        if let renderer { return renderer }
        if making == nil {
            let animation = animation, side = side, rowBytes = rowBytes
            making = Task { await Self.build(animation, side: side, rowBytes: rowBytes) }
        }
        let made = await making?.value
        // Another draw may have packed the last frame and let the renderer go while this one waited.
        if renderer == nil, packed.count < count { renderer = made }
        return renderer
    }

    /// Built on the main thread, where Lottie queues redraws while it sets the layer up; they run before this actor draws.
    @MainActor private static func build(_ animation: LottieAnimation, side: Int, rowBytes: Int) async -> Renderer? {
        await BuildTurn.shared.wait()
        let start = CACurrentMediaTime()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let layer = LottieAnimationLayer(animation: animation, configuration: LottieConfiguration(renderingEngine: .mainThread))
        layer.frame = CGRect(origin: .zero, size: animation.size)
        // Lottie leaves the layer alone when the app goes to the background, instead of pausing it from the main thread.
        layer.backgroundBehavior = .continuePlaying
        layer.layoutIfNeeded()
        CATransaction.commit()
        // Commits now even inside the run loop's own transaction, so Lottie's completion block is queued before the hop.
        CATransaction.flush()
        BuildTurn.shared.spend(CACurrentMediaTime() - start)
        await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
        guard
            let context = CGContext(
                data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: rowBytes,
                space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        // Flipped to UIKit's orientation, scaled to the cell; the animation's root layer sits centred on the origin.
        context.translateBy(x: 0, y: CGFloat(side))
        context.scaleBy(x: CGFloat(side) / animation.size.width, y: -CGFloat(side) / animation.size.height)
        context.translateBy(x: animation.size.width / 2, y: animation.size.height / 2)
        return Renderer(layer: layer, context: context)
    }

    func image(_ index: Int) async -> CGImage? {
        let image = await draw(index)
        if index == 0, let image { firstFrame.withLock { $0 = $0 ?? image } }
        return image
    }

    private func draw(_ index: Int) async -> CGImage? {
        if let data = packed[index], let raw = try? (data as NSData).decompressed(using: .lz4) {
            return image(raw as Data)
        }
        guard !Task.isCancelled, let renderer = await makeRenderer(), let bytes = renderer.context.data else { return nil }
        if let data = packed[index], let raw = try? (data as NSData).decompressed(using: .lz4) { return image(raw as Data) }
        let layer = renderer.layer, context = renderer.context
        context.clear(
            CGRect(origin: .zero, size: animation.size).offsetBy(dx: -animation.size.width / 2, dy: -animation.size.height / 2))
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        // Set on the root layer: the wrapper's `currentFrame` also redraws from a main-thread completion block, racing this one.
        layer.sublayers?.first?.setValue(animation.startFrame + Double(index) * animation.framerate / fps, forKey: "currentFrame")
        layer.forceDisplayUpdate()
        CATransaction.commit()
        layer.render(in: context)
        let raw = Data(bytes: bytes, count: rowBytes * side)
        if side <= 320, packed[index] == nil, packedBytes < Self.packBudget,
            let data = try? (raw as NSData).compressed(using: .lz4) as Data
        {
            packed[index] = data
            packedBytes += data.count
            if packed.count == count {
                self.renderer = nil
                making = nil
            }
        }
        return image(raw)
    }

    /// Spreads layer setup over frames: a pack opening builds dozens at once, which stalled the main thread for several frames.
    @MainActor private final class BuildTurn: NSObject {
        static let shared = BuildTurn()
        private static let budget: CFTimeInterval = 0.004
        private var spent: CFTimeInterval = 0
        private var waiters: [CheckedContinuation<Void, Never>] = []
        private var link: CADisplayLink?

        func wait() async {
            while spent >= Self.budget {
                await withCheckedContinuation { waiter in
                    waiters.append(waiter)
                    listen()
                }
            }
        }

        func spend(_ time: CFTimeInterval) {
            spent += time
            listen()
        }

        private func listen() {
            guard link == nil else { return }
            link = CADisplayLink(target: self, selector: #selector(frame))
            link?.add(to: .main, forMode: .common)
        }

        @objc private func frame() {
            spent = 0
            let ready = waiters
            waiters = []
            if ready.isEmpty {
                link?.invalidate()
                link = nil
            }
            for waiter in ready { waiter.resume() }
        }
    }

    private static let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

    private func image(_ raw: Data) -> CGImage? {
        guard let provider = CGDataProvider(data: raw as CFData) else { return nil }
        return CGImage(
            width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: rowBytes,
            space: Self.space,
            bitmapInfo: CGBitmapInfo(
                rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
            provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}
