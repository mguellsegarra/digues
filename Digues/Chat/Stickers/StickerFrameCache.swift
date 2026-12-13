import Compression
import CoreGraphics
import Foundation
import Synchronization

/// Cancellation token shared between the main thread and a background sticker decode job.
final class StickerCancelToken: Sendable {
    private let cancelled = Mutex(false)

    var isCancelled: Bool { cancelled.withLock { $0 } }

    func cancel() {
        cancelled.withLock { $0 = true }
    }
}

/// Bounded worker pool for LZ4 frame decode plus one dedicated serial queue for ThorVG software rasterization.
final class StickerRenderPool: Sendable {
    static let shared = StickerRenderPool()

    final class Worker: @unchecked Sendable {
        let queue: DispatchQueue
        private var decodeScratch: UnsafeMutablePointer<UInt8>?
        private var encodeScratch: UnsafeMutablePointer<UInt8>?
        private var encodeBuffer: UnsafeMutablePointer<UInt8>?
        private var encodeBufferCapacity = 0

        init(label: String, qos: DispatchQoS) {
            queue = DispatchQueue(label: label, qos: qos)
        }

        deinit {
            decodeScratch?.deallocate()
            encodeScratch?.deallocate()
            encodeBuffer?.deallocate()
        }

        func lz4DecodeScratch() -> UnsafeMutablePointer<UInt8> {
            if let decodeScratch { return decodeScratch }
            let size = max(1, compression_decode_scratch_buffer_size(COMPRESSION_LZ4))
            let ptr = UnsafeMutablePointer<UInt8>.allocate(capacity: size)
            decodeScratch = ptr
            return ptr
        }

        func lz4EncodeScratch() -> UnsafeMutablePointer<UInt8> {
            if let encodeScratch { return encodeScratch }
            let size = max(1, compression_encode_scratch_buffer_size(COMPRESSION_LZ4))
            let ptr = UnsafeMutablePointer<UInt8>.allocate(capacity: size)
            encodeScratch = ptr
            return ptr
        }

        /// Compresses into a reusable scratch buffer and returns a tightly-sized `Data` copy (`written` bytes only).
        func compressLZ4(_ source: UnsafePointer<UInt8>, count: Int) -> Data? {
            let needed = count + 64
            if encodeBufferCapacity < needed {
                encodeBuffer?.deallocate()
                encodeBuffer = UnsafeMutablePointer<UInt8>.allocate(capacity: needed)
                encodeBufferCapacity = needed
            }
            guard let dstBase = encodeBuffer else { return nil }
            let written = compression_encode_buffer(dstBase, needed, source, count, lz4EncodeScratch(), COMPRESSION_LZ4)
            guard written > 0 else { return nil }
            return Data(bytes: dstBase, count: written)
        }

        func decompressLZ4Image(from compressed: Data, side: Int, rowBytes: Int) -> CGImage? {
            let expected = rowBytes * side
            guard let raw = malloc(expected) else { return nil }
            let dst = raw.assumingMemoryBound(to: UInt8.self)
            let written: Int = compressed.withUnsafeBytes { src in
                guard let srcBase = src.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return 0 }
                return compression_decode_buffer(dst, expected, srcBase, compressed.count, lz4DecodeScratch(), COMPRESSION_LZ4)
            }
            guard written == expected else {
                free(raw)
                return nil
            }
            return Self.makeImage(owning: raw, byteCount: expected, side: side, rowBytes: rowBytes)
        }

        func makeCopiedImage(from source: UnsafeRawPointer, side: Int, rowBytes: Int) -> CGImage? {
            let byteCount = rowBytes * side
            guard let raw = malloc(byteCount) else { return nil }
            memcpy(raw, source, byteCount)
            return Self.makeImage(owning: raw, byteCount: byteCount, side: side, rowBytes: rowBytes)
        }

        private static let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

        private static func makeImage(owning raw: UnsafeMutableRawPointer, byteCount: Int, side: Int, rowBytes: Int) -> CGImage? {
            guard
                let provider = CGDataProvider(
                    dataInfo: nil, data: raw, size: byteCount,
                    releaseData: { _, data, _ in free(UnsafeMutableRawPointer(mutating: data)) })
            else {
                free(raw)
                return nil
            }
            return CGImage(
                width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: rowBytes,
                space: colorSpace,
                bitmapInfo: CGBitmapInfo(
                    rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
                provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        }
    }

    /// Single serial queue for all ThorVG C++ calls (init, create, render, destroy) in 0-thread mode.
    let rasterizerWorker = Worker(label: "dev.ondori.digues.sticker.rasterizer", qos: .userInitiated)
    private let chatDecodeWorker = Worker(label: "dev.ondori.digues.sticker.decode.chat", qos: .userInitiated)
    private let gridDecodeWorkers = [
        Worker(label: "dev.ondori.digues.sticker.decode.grid.0", qos: .utility),
        Worker(label: "dev.ondori.digues.sticker.decode.grid.1", qos: .utility),
    ]

    func decodeWorker(for key: String, highPriority: Bool) -> Worker {
        if highPriority { return chatDecodeWorker }
        let hash = key.utf8.reduce(0) { ($0 &* 31) &+ Int($1) }
        return gridDecodeWorkers[Int(UInt(bitPattern: hash) % UInt(gridDecodeWorkers.count))]
    }
}

/// Memory-mapped disk cache of LZ4-compressed sticker frames, keyed by content hash, pixel size and fps.
final class StickerDiskCache: Sendable {
    static let shared = StickerDiskCache()

    private static let magic: UInt32 = 0x4447_5331  // "DGS1"
    private static let headerBytes = 20
    private static let maxDiskBytes = 120 << 20

    let directory: URL
    private let ioQueue = DispatchQueue(label: "dev.ondori.digues.sticker.disk", qos: .utility)

    init(directory: URL? = nil) {
        if let directory {
            self.directory = directory
        } else {
            let caches =
                FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            self.directory = caches.appending(path: "StickerFrames", directoryHint: .isDirectory)
        }
    }

    func fileURL(contentHash: String, side: Int, fps: Int) -> URL {
        directory.appending(path: "\(contentHash)_\(side)_\(fps).lz4frames")
    }

    struct MappedFrames: Sendable {
        let url: URL
        let data: Data
        let count: Int
        let side: Int
        let rowBytes: Int
        let fps: Int

        func compressedFrame(at index: Int) -> Data? {
            guard index >= 0, index < count else { return nil }
            let tableOffset = StickerDiskCache.headerBytes + index * 8
            guard tableOffset + 8 <= data.count else { return nil }
            let (offset, length): (Int, Int) = data.withUnsafeBytes { buf in
                let off = Int(buf.loadUnaligned(fromByteOffset: tableOffset, as: UInt32.self))
                let len = Int(buf.loadUnaligned(fromByteOffset: tableOffset + 4, as: UInt32.self))
                return (off, len)
            }
            guard length > 0, offset >= StickerDiskCache.headerBytes + count * 8, offset + length <= data.count else {
                return nil
            }
            return data[offset..<(offset + length)]
        }
    }

    func load(contentHash: String, side: Int, fps: Int, expectedCount: Int, expectedRowBytes: Int) -> MappedFrames? {
        let url = fileURL(contentHash: contentHash, side: side, fps: fps)
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe),
            data.count >= Self.headerBytes
        else { return nil }
        let (magic, count, fileSide, rowBytes, fileFPS): (UInt32, Int, Int, Int, Int) = data.withUnsafeBytes { buf in
            (
                buf.loadUnaligned(fromByteOffset: 0, as: UInt32.self),
                Int(buf.loadUnaligned(fromByteOffset: 4, as: UInt32.self)),
                Int(buf.loadUnaligned(fromByteOffset: 8, as: UInt32.self)),
                Int(buf.loadUnaligned(fromByteOffset: 12, as: UInt32.self)),
                Int(buf.loadUnaligned(fromByteOffset: 16, as: UInt32.self))
            )
        }
        guard magic == Self.magic, count == expectedCount, fileSide == side, rowBytes == expectedRowBytes, fileFPS == fps,
            data.count >= Self.headerBytes + count * 8
        else {
            try? FileManager.default.removeItem(at: url)
            return nil
        }
        touchAsync(url)
        return MappedFrames(url: url, data: data, count: count, side: side, rowBytes: rowBytes, fps: fps)
    }

    func removeCorrupt(_ url: URL) {
        ioQueue.async {
            try? FileManager.default.removeItem(at: url)
        }
    }

    private func touchAsync(_ url: URL) {
        ioQueue.async {
            try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path)
        }
    }

    func storeAsync(contentHash: String, side: Int, rowBytes: Int, fps: Int, frames: [Data]) {
        ioQueue.async { [self] in
            storeSync(contentHash: contentHash, side: side, rowBytes: rowBytes, fps: fps, frames: frames)
            pruneIfNeeded()
        }
    }

    func storeSync(contentHash: String, side: Int, rowBytes: Int, fps: Int, frames: [Data]) {
        guard !frames.isEmpty else { return }
        let url = fileURL(contentHash: contentHash, side: side, fps: fps)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let count = frames.count
        let payloadStart = Self.headerBytes + count * 8
        let totalPayload = frames.reduce(0) { $0 + $1.count }
        var output = Data(capacity: payloadStart + totalPayload)

        func appendUInt32(_ value: UInt32) {
            var v = value
            withUnsafeBytes(of: &v) { output.append(contentsOf: $0) }
        }

        appendUInt32(Self.magic)
        appendUInt32(UInt32(count))
        appendUInt32(UInt32(side))
        appendUInt32(UInt32(rowBytes))
        appendUInt32(UInt32(fps))

        var cursor = UInt32(payloadStart)
        for frame in frames {
            appendUInt32(cursor)
            appendUInt32(UInt32(frame.count))
            cursor &+= UInt32(frame.count)
        }
        for frame in frames {
            output.append(frame)
        }
        try? output.write(to: url, options: .atomic)
    }

    private func pruneIfNeeded() {
        let fm = FileManager.default
        guard
            let urls = try? fm.contentsOfDirectory(
                at: directory, includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey],
                options: [.skipsHiddenFiles])
        else { return }
        var total = 0
        var items: [(url: URL, size: Int, date: Date)] = []
        for url in urls {
            guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]),
                let size = values.fileSize
            else { continue }
            total += size
            items.append((url, size, values.contentModificationDate ?? .distantPast))
        }
        guard total > Self.maxDiskBytes else { return }
        items.sort { $0.date < $1.date }
        let target = Self.maxDiskBytes * 3 / 4
        for item in items where total > target {
            try? fm.removeItem(at: item.url)
            total -= item.size
        }
    }
}
