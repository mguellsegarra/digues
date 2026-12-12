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

    static func cached(_ path: String) -> LottieAnimation? {
        DefaultAnimationCache.sharedCache.animation(forKey: path)
    }

    /// The parsed animation, from the cache when it was read before; nil when the file isn't a Lottie sticker.
    @concurrent static func animation(_ path: String) async -> LottieAnimation? {
        let cache = DefaultAnimationCache.sharedCache
        if let cached = cache.animation(forKey: path) { return cached }
        if isRefused(path) { return nil }
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path), options: .mappedIfSafe),
            data.count <= maxFileBytes, let json = gunzip(data, limit: maxJSONBytes), isPlain(json),
            let animation = try? LottieAnimation.from(data: json), fits(animation)
        else {
            refused.withLock { _ = $0.insert(path) }
            return nil
        }
        cache.setAnimation(animation, forKey: path)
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

    /// The first frame as a picture, for places that take a still image.
    @MainActor static func firstFrame(_ path: String, side: CGFloat) async -> UIImage? {
        guard let animation = await animation(path) else { return nil }
        let view = LottieAnimationView(animation: animation, configuration: LottieConfiguration(renderingEngine: .mainThread))
        view.frame = CGRect(x: 0, y: 0, width: side, height: side)
        view.contentMode = .scaleAspectFit
        view.currentProgress = 0
        view.layoutIfNeeded()
        view.forceDisplayUpdate()
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: view.bounds.size, format: format).image { view.layer.render(in: $0.cgContext) }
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
    /// Paired with its file, so a reused view never shows another sticker.
    @State private var loaded: (path: String, animation: LottieAnimation)?

    var body: some View {
        let animates = PowerSaving.shared.allows(.stickerAnimations)
        let mode: LottiePlaybackMode =
            switch motion {
            case .chat: .playing(.fromProgress(0, toProgress: 1, loopMode: animates ? .loop : .playOnce))
            case .grid where animates: .playing(.fromProgress(0, toProgress: 1, loopMode: .loop))
            case .grid, .still: .paused(at: .progress(0))
            }
        // A view reused for another sticker reads the warm cache too, so it never shows an empty frame.
        let animation = loaded?.path == path ? loaded?.animation : LottieSticker.cached(path)
        Group {
            if let animation {
                LottieView(animation: animation).playbackMode(mode).resizable().id(path)
            } else {
                Color.clear
            }
        }
        .task(id: path) {
            guard loaded?.path != path else { return }
            let animation = await LottieSticker.animation(path)
            if !Task.isCancelled, let animation { loaded = (path, animation) }
        }
    }
}
