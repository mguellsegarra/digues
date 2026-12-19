import Compression
import CoreGraphics
import CryptoKit
import Foundation
import Synchronization
import ThorVGSwift

#if os(iOS)
    import UIKit
#endif

/// Animated stickers stored as gzipped Lottie JSON (`.tgs`), drawn on a 512pt square canvas.
enum LottieSticker {
    /// Validated sticker metadata and unpacked JSON ready for software rasterization.
    struct Animation: Sendable {
        let json: String
        let contentHash: String
        let size: CGSize
        let framerate: Double
        let startFrame: Double
        let endFrame: Double
        var duration: TimeInterval { framerate > 0 ? (endFrame - startFrame) / framerate : 0 }
    }

    /// Real stickers are under 64 KB packed, a few hundred KB unpacked and a few seconds long; anything bigger is refused.
    /// A received file over `maxFileBytes` shows as a file without being opened.
    nonisolated static let maxFileBytes = StickerSummary.lottieMaxFileBytes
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

    private final class AnimationBox: @unchecked Sendable {
        let value: Animation
        init(_ value: Animation) { self.value = value }
    }

    private final class AnimationCache: @unchecked Sendable {
        private let storage: NSCache<NSString, AnimationBox> = {
            let cache = NSCache<NSString, AnimationBox>()
            cache.countLimit = 128
            return cache
        }()

        func get(_ key: String) -> Animation? {
            storage.object(forKey: key as NSString)?.value
        }

        func set(_ animation: Animation, for key: String) {
            storage.setObject(AnimationBox(animation), forKey: key as NSString)
        }
    }

    private nonisolated static let animationCache = AnimationCache()

    /// The cache key: the path, plus a count once its pack was rewritten.
    private nonisolated static func cacheKey(_ path: String) -> String {
        let count = rewrites.withLock { $0.first { path.hasPrefix($0.key) }?.value ?? 0 }
        return count == 0 ? path : "\(path)#\(count)"
    }

    @MainActor static func prepareForChat(_ path: String) async {
        guard let animation = await animation(path), !Task.isCancelled else { return }
        await preparePoster(for: path, animation: animation, side: 160)
    }

    @MainActor static func preparePoster(for key: String, animation: Animation, side: Int = 160) async {
        guard !Task.isCancelled, LottieFrames.poster(key) == nil else { return }
        // Keep only a small still while the full-size renderer starts.
        if let frame = await LottieFrames(animation, key: key, side: side, maxFPS: 30, highPriority: true).imageAsync(0),
            !Task.isCancelled
        {
            LottieFrames.remember(frame, for: key)
        }
    }

    /// Frame 0 of a sticker some view or preparation already drew, at whatever size it was drawn.
    @MainActor static func posterFrame(_ path: String) -> CGImage? { LottieFrames.poster(path) }

    nonisolated static func cached(_ path: String) -> Animation? {
        animationCache.get(cacheKey(path))
    }

    /// Seeds `destinationPath` from `sourcePath`'s parsed animation so a newly copied blob renders on frame 0.
    nonisolated static func alias(from sourcePath: String, to destinationPath: String) {
        guard sourcePath != destinationPath, let animation = animationCache.get(cacheKey(sourcePath)) else { return }
        animationCache.set(animation, for: cacheKey(destinationPath))
    }

    /// Seeds `destinationPath`'s poster frame from `sourcePath` so a newly sent sticker shows no skeleton flash.
    @MainActor static func aliasPoster(from sourcePath: String, to destinationPath: String) {
        guard sourcePath != destinationPath, LottieFrames.poster(destinationPath) == nil,
            let poster = LottieFrames.poster(sourcePath)
        else { return }
        LottieFrames.remember(poster, for: destinationPath)
    }

    /// The parsed animation, from the cache when it was read before; nil when the file isn't a Lottie sticker.
    /// `packed` gives the bytes of a sticker that has no file yet (a pack being previewed); `path` then only names it.
    @concurrent static func animation(_ path: String, packed: Data? = nil) async -> Animation? {
        let key = cacheKey(path)
        if let cached = animationCache.get(key) { return cached }
        if isRefused(path) { return nil }
        guard let data = packed ?? (try? Data(contentsOf: URL(fileURLWithPath: path), options: .mappedIfSafe)),
            let animation = parse(data)
        else {
            refused.withLock { _ = $0.insert(path) }
            return nil
        }
        animationCache.set(animation, for: key)
        return animation
    }

    /// Reads `meta.stickerPack` from a `.tgs` file without building the Lottie animation; nil when absent or invalid.
    @concurrent nonisolated static func packRef(in path: String) async -> StickerPackRef? {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path), options: .mappedIfSafe),
            data.count <= maxFileBytes,
            let json = gunzip(data, limit: maxJSONBytes)
        else { return nil }
        return StickerPackRef.parse(json: json)
    }

    /// The animation when the data unpacks to a plain Lottie sticker that fits.
    nonisolated static func parse(_ data: Data) -> Animation? {
        guard data.count <= maxFileBytes, let json = gunzip(data, limit: maxJSONBytes),
            let animation = parseJSON(json)
        else { return nil }
        return animation
    }

    nonisolated static func parseJSON(_ json: Data) -> Animation? {
        guard let root = try? JSONSerialization.jsonObject(with: json) as? [String: Any],
            isPlain(root: root),
            let cleanJSON = try? JSONSerialization.data(withJSONObject: root, options: [.sortedKeys]),
            // `gunzip` already enforced `maxJSONBytes`; Foundation expands float literals slightly on re-serialization.
            cleanJSON.count <= maxJSONBytes * 2,
            let text = String(data: cleanJSON, encoding: .utf8),
            let width = (root["w"] as? NSNumber)?.doubleValue,
            let height = (root["h"] as? NSNumber)?.doubleValue,
            let framerate = (root["fr"] as? NSNumber)?.doubleValue,
            let startFrame = (root["ip"] as? NSNumber)?.doubleValue,
            let endFrame = (root["op"] as? NSNumber)?.doubleValue
        else { return nil }
        let digest = SHA256.hash(data: cleanJSON)
        let hash = digest.map { String(format: "%02x", $0) }.joined()
        let animation = Animation(
            json: text, contentHash: hash, size: CGSize(width: width, height: height),
            framerate: framerate, startFrame: startFrame, endFrame: endFrame)
        return fits(animation) ? animation : nil
    }

    nonisolated static func fits(_ animation: Animation) -> Bool {
        let size = animation.size
        let frames = animation.endFrame - animation.startFrame
        return size.width > 0 && size.width <= maxSide && size.height > 0 && size.height <= maxSide
            && (1...maxFrameRate).contains(animation.framerate) && frames > 0 && frames <= maxFrames
            && animation.duration <= maxDuration
    }

    /// Refuses before rasterizing: image assets, which a sticker never has and which decode at any size,
    /// precomps nested too deep (a cycle) or expanding to too many layers, and repeaters or too many shapes.
    nonisolated static func isPlain(_ json: Data) -> Bool {
        guard let root = try? JSONSerialization.jsonObject(with: json) as? [String: Any] else { return false }
        return isPlain(root: root)
    }

    private nonisolated static func isPlain(root: [String: Any]) -> Bool {
        guard hasNoExpressions(root), let layers = root["layers"] as? [[String: Any]] else { return false }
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

    /// Rejects Lottie expression strings (`"x": "..."`) anywhere in the tree as defense in depth.
    private nonisolated static func hasNoExpressions(_ value: Any, depth: Int = 0) -> Bool {
        guard depth <= 32 else { return false }
        if let dict = value as? [String: Any] {
            if dict["x"] is String { return false }
            return dict.values.allSatisfy { hasNoExpressions($0, depth: depth + 1) }
        }
        if let array = value as? [Any] {
            return array.allSatisfy { hasNoExpressions($0, depth: depth + 1) }
        }
        return true
    }

    /// Drops the drawn frames of stickers whose key starts with `prefix`, such as a closed sheet's pack.
    @MainActor static func dropFrames(keysStartingWith prefix: String) { LottieFrames.drop(keysStartingWith: prefix) }

    /// Forgets what was read from files whose bytes were replaced; other animations, such as pack covers, stay cached.
    @MainActor static func forget(pathsStartingWith prefix: String) {
        rewrites.withLock { $0[prefix, default: 0] += 1 }
        refused.withLock { $0 = $0.filter { !$0.hasPrefix(prefix) } }
        dropFrames(keysStartingWith: prefix)
    }

    /// The first frame as pixels, for places that take a still image.
    @MainActor static func firstFrameImage(_ path: String, side: CGFloat) async -> CGImage? {
        guard let animation = await animation(path) else { return nil }
        let frames = LottieFrames(animation, key: path, side: max(1, Int(side)), maxFPS: 60, highPriority: true)
        return await frames.imageAsync(0)
    }

    /// Frame 0 drawn at `side` pixels, waiting for the renderer; only for callers already off the main thread, such as a
    /// thumbnail decode. Nil when the file isn't a sticker that fits.
    nonisolated static func still(_ path: String, side: Int) -> CGImage? {
        if isRefused(path) { return nil }
        let animation =
            cached(path)
            ?? (try? Data(contentsOf: URL(fileURLWithPath: path), options: .mappedIfSafe)).flatMap(parse)
        guard let animation else {
            refused.withLock { _ = $0.insert(path) }
            return nil
        }
        animationCache.set(animation, for: cacheKey(path))
        let frames = LottieFrames(animation, key: path, side: max(16, side), maxFPS: 30, highPriority: false, color: .sRGB)
        return frames.stillNow()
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

/// Frames of one sticker at one pixel size and frame rate, rasterized off the main thread by ThorVG and cached as LZ4
/// in RAM and on disk. All ThorVG calls are serialized on `StickerRenderPool.shared.rasterizerWorker`.
final class LottieFrames: @unchecked Sendable {
    /// Initializes ThorVG once in synchronous mode (0 worker threads), before any `Lottie` or `LottieRenderer` is made.
    private nonisolated(unsafe) static let engine = Engine(numberOfThreads: 0)

    let side: Int
    let maxFPS: Double
    let fps: Double
    let count: Int
    let rowPixels: Int
    let rowBytes: Int
    let key: String
    let cacheName: String
    let decodeWorker: StickerRenderPool.Worker
    /// The color space these frames are stored and shown in, fixed when they are made.
    let color: StickerColorTarget
    private let animation: LottieSticker.Animation
    private let packBudget: Int

    /// Thread-safe snapshot of LZ4-compressed frames and mmap'd disk cache so decode workers never touch ThorVG.
    private let storeLock = Mutex<FrameStore>(FrameStore())

    private struct FrameStore: Sendable {
        var packed: [Int: Data] = [:]
        var packedBytes = 0
        var diskMapped: StickerDiskCache.MappedFrames?
        var triedDisk = false
        var wroteDisk = false
    }

    /// Confined exclusively to `StickerRenderPool.shared.rasterizerWorker.queue`.
    private var renderer: SoftwareRenderer?

    /// Frame 0, for a view that needs a picture before its own size is drawn.
    let firstFrame = Mutex<CGImage?>(nil)

    private final class SoftwareRenderer: @unchecked Sendable {
        let lottie: Lottie
        private var renderer: LottieRenderer?
        private let buffer: UnsafeMutablePointer<UInt32>

        init?(animation: LottieSticker.Animation, side: Int, rowPixels: Int) {
            // Ensure ThorVG engine is initialized before creating any Lottie/Picture.
            let engine = LottieFrames.engine
            guard let lottie = try? Lottie(string: animation.json) else { return nil }
            let buffer = UnsafeMutablePointer<UInt32>.allocate(capacity: rowPixels * side)
            buffer.initialize(repeating: 0, count: rowPixels * side)
            self.lottie = lottie
            self.buffer = buffer
            self.renderer = LottieRenderer(
                lottie, engine: engine, size: CGSize(width: side, height: side),
                buffer: buffer, stride: rowPixels, pixelFormat: .argb)
        }

        func render(frameIndex: Float) -> UnsafeMutablePointer<UInt32>? {
            guard let renderer else { return nil }
            let contentRect = CGRect(origin: .zero, size: lottie.frameSize)
            do {
                try renderer.render(frameIndex: frameIndex, contentRect: contentRect)
                return buffer
            } catch {
                return nil
            }
        }

        deinit {
            // Destroy canvas/renderer before freeing its target pixel buffer.
            renderer = nil
            buffer.deallocate()
        }
    }

    @MainActor private static let cache: NSCache<NSString, LottieFrames> = {
        let cache = NSCache<NSString, LottieFrames>()
        cache.totalCostLimit = 32 << 20
        #if os(iOS)
            NotificationCenter.default.addObserver(
                forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main
            ) { _ in
                MainActor.assumeIsolated {
                    LottieFrames.cache.removeAllObjects()
                    LottieFrames.posters.removeAllObjects()
                    LottieFrames.names.removeAll()
                    LottieFrames.posterKeys.removeAll()
                }
            }
        #endif
        return cache
    }()

    @MainActor private static var names: Set<String> = []
    @MainActor private static var posterKeys: Set<String> = []

    @MainActor static func shared(
        _ animation: LottieSticker.Animation, key: String, side: Int, maxFPS: Double, highPriority: Bool
    ) -> LottieFrames {
        let color = StickerColorTarget.current
        let name = "\(key)#\(side)#\(Int(maxFPS))#\(color.tag)"
        if let frames = cache.object(forKey: name as NSString) { return frames }
        let frames = LottieFrames(
            animation, key: key, cacheName: name, side: side, maxFPS: maxFPS, highPriority: highPriority, color: color)
        cache.setObject(frames, forKey: name as NSString, cost: 64 << 10)
        names.insert(name)
        return frames
    }

    @MainActor private static func updateCost(for frames: LottieFrames, bytes: Int) {
        guard cache.object(forKey: frames.cacheName as NSString) === frames else { return }
        cache.setObject(frames, forKey: frames.cacheName as NSString, cost: max(64 << 10, bytes))
    }

    @MainActor private static let posters: NSCache<NSString, CGImage> = {
        let cache = NSCache<NSString, CGImage>()
        cache.countLimit = 128
        return cache
    }()

    @MainActor static func remember(_ frame: CGImage, for key: String) {
        posters.setObject(frame, forKey: key as NSString)
        posterKeys.insert(key)
    }

    @MainActor static func poster(_ key: String) -> CGImage? {
        posters.object(forKey: key as NSString)
    }

    @MainActor static func drop(keysStartingWith prefix: String) {
        for key in posterKeys where key.hasPrefix(prefix) {
            posters.removeObject(forKey: key as NSString)
        }
        posterKeys = posterKeys.filter { !$0.hasPrefix(prefix) }
        for name in names where name.hasPrefix(prefix) {
            cache.removeObject(forKey: name as NSString)
        }
        names = names.filter { !$0.hasPrefix(prefix) }
    }

    init(
        _ animation: LottieSticker.Animation, key: String, cacheName: String? = nil,
        side: Int, maxFPS: Double, highPriority: Bool, color: StickerColorTarget = .current
    ) {
        self.animation = animation
        self.key = key
        self.color = color
        self.cacheName = cacheName ?? "\(key)#\(side)#\(Int(maxFPS))#\(color.tag)"
        self.side = side
        self.maxFPS = maxFPS
        self.fps = min(maxFPS, max(1, animation.framerate))
        self.count = max(1, Int((animation.duration * fps).rounded()))
        self.rowPixels = (side + 15) & ~15
        self.rowBytes = rowPixels * 4
        self.packBudget = side > 240 ? (10 << 20) : (2 << 20)
        self.decodeWorker = StickerRenderPool.shared.decodeWorker(for: animation.contentHash, highPriority: highPriority)
    }

    deinit {
        if let renderer {
            self.renderer = nil
            StickerRenderPool.shared.rasterizerWorker.queue.async {
                _ = renderer
            }
        }
    }

    func releaseRendererIfIdle() {
        StickerRenderPool.shared.rasterizerWorker.queue.async { [weak self] in
            self?.renderer = nil
        }
    }

    func decodeAsync(_ index: Int, cancelToken: StickerCancelToken, completion: @escaping @MainActor (CGImage?) -> Void) {
        let clamped = min(max(0, index), count - 1)
        decodeWorker.queue.async { [self] in
            guard !cancelToken.isCancelled else { return }
            if let image = decodeCached(clamped, on: decodeWorker) {
                DispatchQueue.main.async { completion(image) }
                return
            }
            StickerRenderPool.shared.rasterizerWorker.queue.async { [self] in
                guard !cancelToken.isCancelled else { return }
                let image = rasterizeOnThorVG(clamped)
                DispatchQueue.main.async { completion(image) }
            }
        }
    }

    /// Frame 0, rendered on the rasterizer queue while the caller waits; the renderer is released after.
    func stillNow() -> CGImage? {
        StickerRenderPool.shared.rasterizerWorker.queue.sync {
            let image = rasterizeOnThorVG(0)
            renderer = nil
            return image
        }
    }

    func imageAsync(_ index: Int) async -> CGImage? {
        let clamped = min(max(0, index), count - 1)
        return await withCheckedContinuation { continuation in
            decodeWorker.queue.async { [self] in
                if let image = decodeCached(clamped, on: decodeWorker) {
                    continuation.resume(returning: image)
                    return
                }
                StickerRenderPool.shared.rasterizerWorker.queue.async { [self] in
                    let image = rasterizeOnThorVG(clamped)
                    // One-shot still/poster requests release the renderer immediately so it doesn't linger in memory.
                    if count == 1 || clamped == 0 {
                        let packedCount = storeLock.withLock { $0.packed.count }
                        if packedCount <= 1 { self.renderer = nil }
                    }
                    continuation.resume(returning: image)
                }
            }
        }
    }

    /// `worker` is the one whose queue runs this call: each worker's scratch buffers belong to its own queue.
    private func decodeCached(_ index: Int, on worker: StickerRenderPool.Worker) -> CGImage? {
        let ramCompressed = storeLock.withLock { $0.packed[index] }
        if let ramCompressed,
            let image = worker.decompressLZ4Image(
                from: ramCompressed, side: side, rowBytes: rowBytes, colorSpace: color.colorSpace)
        {
            rememberFirstIfNeeded(index, image)
            return image
        }
        let disk = loadDiskIfNeeded()
        if let disk, let compressed = disk.compressedFrame(at: index) {
            if let image = worker.decompressLZ4Image(
                from: compressed, side: side, rowBytes: rowBytes, colorSpace: color.colorSpace)
            {
                rememberFirstIfNeeded(index, image)
                return image
            }
            // Corrupt disk entry: drop it and fall back to software rasterization.
            StickerDiskCache.shared.removeCorrupt(disk.url)
            storeLock.withLock { $0.diskMapped = nil }
        }
        return nil
    }

    private func loadDiskIfNeeded() -> StickerDiskCache.MappedFrames? {
        let alreadyTried: (Bool, StickerDiskCache.MappedFrames?) = storeLock.withLock {
            ($0.triedDisk, $0.diskMapped)
        }
        if alreadyTried.0 { return alreadyTried.1 }
        let loaded = StickerDiskCache.shared.load(
            contentHash: animation.contentHash, side: side, fps: Int(fps.rounded()), tag: color.tag,
            expectedCount: count, expectedRowBytes: rowBytes)
        return storeLock.withLock { store in
            if !store.triedDisk {
                store.triedDisk = true
                store.diskMapped = loaded
            }
            return store.diskMapped
        }
    }

    private func rasterizeOnThorVG(_ index: Int) -> CGImage? {
        let rasterWorker = StickerRenderPool.shared.rasterizerWorker
        // Another request may have populated the cache while we waited on the rasterizer queue.
        if let cached = decodeCached(index, on: rasterWorker) { return cached }
        if renderer == nil {
            renderer = SoftwareRenderer(animation: animation, side: side, rowPixels: rowPixels)
        }
        guard let renderer else { return nil }
        let rawFrame = Float(Double(index) * animation.framerate / fps)
        let maxFrame = max(0, renderer.lottie.numberOfFrames - 0.001)
        let frameIndex = min(max(0, rawFrame), maxFrame)
        // Converted once here, so playback only unpacks frames already in the window's color space.
        guard let rendered = renderer.render(frameIndex: frameIndex),
            let buffer = rasterWorker.converted(UnsafeRawPointer(rendered), side: side, rowBytes: rowBytes, to: color)
        else { return nil }
        let byteCount = rowBytes * side
        let rawBytes = buffer.assumingMemoryBound(to: UInt8.self)
        let compressed = rasterWorker.compressLZ4(rawBytes, count: byteCount)

        var completedFrames: [Data]?
        var finalBytes: Int?
        if let compressed {
            storeLock.withLock { store in
                if store.packed[index] == nil, store.packedBytes + compressed.count <= packBudget {
                    store.packed[index] = compressed
                    store.packedBytes += compressed.count
                    if store.packed.count == count {
                        finalBytes = store.packedBytes
                        if !store.wroteDisk {
                            store.wroteDisk = true
                            let ordered = (0..<count).compactMap { store.packed[$0] }
                            if ordered.count == count { completedFrames = ordered }
                        }
                    }
                }
            }
        }
        if let finalBytes {
            self.renderer = nil
            Task { @MainActor [weak self] in
                guard let self else { return }
                Self.updateCost(for: self, bytes: finalBytes)
            }
        }
        if let completedFrames {
            StickerDiskCache.shared.storeAsync(
                contentHash: animation.contentHash, side: side, rowBytes: rowBytes,
                fps: Int(fps.rounded()), tag: color.tag, frames: completedFrames)
        }
        guard
            let image = rasterWorker.makeCopiedImage(
                from: buffer, side: side, rowBytes: rowBytes, colorSpace: color.colorSpace)
        else { return nil }
        rememberFirstIfNeeded(index, image)
        return image
    }

    private func rememberFirstIfNeeded(_ index: Int, _ image: CGImage) {
        guard index == 0 else { return }
        let stored = firstFrame.withLock { current -> Bool in
            guard current == nil else { return false }
            current = image
            return true
        }
        if stored {
            let key = key
            Task { @MainActor in
                Self.remember(image, for: key)
            }
        }
    }
}
