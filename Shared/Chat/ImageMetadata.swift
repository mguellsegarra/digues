import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Removes what a picture says about where and how it was taken before core sends it. Core only rewrites images
/// that carry EXIF or exceed its size, so XMP-only stills, GIFs and animated WebPs would otherwise leave untouched.
enum ImageMetadata {
    /// A clean copy in its own temporary folder, or nil when the attachment is not a picture to clean.
    /// Photos, GIFs and stickers keep only their orientation; a picture sent as a file loses only its location.
    @concurrent static func cleanCopy(of url: URL, viewtype: String) async throws -> URL? {
        let everything: Bool
        switch viewtype {
        case "Image", "Gif", "Sticker": everything = true
        case "File": everything = false
        default: return nil
        }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), let type = CGImageSourceGetType(source),
            let format = UTType(type as String)
        else { return nil }
        let folder = FileManager.default.temporaryDirectory.appending(
            path: "clean/\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let target = folder.appending(path: url.lastPathComponent.isEmpty ? "image" : url.lastPathComponent)
        do {
            if format.conforms(to: .png) {
                // ImageIO keeps a PNG's XMP even when told not to, so its text and EXIF chunks go whole, file or not.
                try strippingPNG(Data(contentsOf: url)).write(to: target)
            } else if format.conforms(to: .gif) || format.conforms(to: .webP) {
                // shortcut: a GIF or WebP sent as a file keeps its metadata, strip only its location if one ever needs it.
                guard everything else { throw CancellationError() }
                let data = try Data(contentsOf: url)
                try (format.conforms(to: .gif) ? strippingGIF(data) : strippingWebP(data)).write(to: target)
            } else if [UTType.jpeg, .heic, .heif, .tiff].contains(where: format.conforms(to:)) {
                try copyStill(source, type: type, to: target, everything: everything)
            } else {
                throw CancellationError()
            }
            return target
        } catch {
            try? FileManager.default.removeItem(at: folder)
            if error is CancellationError { return nil }
            throw error
        }
    }

    /// Deletes a copy made by `cleanCopy` once core has taken its own.
    static func discard(_ copy: URL) {
        try? FileManager.default.removeItem(at: copy.deletingLastPathComponent())
    }

    /// Rewrites the metadata without recompressing the pixels.
    private static func copyStill(_ source: CGImageSource, type: CFString, to target: URL, everything: Bool) throws {
        guard let destination = CGImageDestinationCreateWithURL(target as CFURL, type, CGImageSourceGetCount(source), nil)
        else { throw CocoaError(.fileWriteUnknown) }
        let metadata: CGImageMetadata
        if everything {
            let fresh = CGImageMetadataCreateMutable()
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
            if let orientation = properties?[kCGImagePropertyOrientation] {
                CGImageMetadataSetValueMatchingImageProperty(
                    fresh, kCGImagePropertyTIFFDictionary, kCGImagePropertyTIFFOrientation, orientation as CFTypeRef)
            }
            metadata = fresh
        } else {
            guard let original = CGImageSourceCopyMetadataAtIndex(source, 0, nil) else { throw CocoaError(.fileReadCorruptFile) }
            metadata = original
        }
        // Without explicit metadata ImageIO keeps or drops tags depending on the format.
        let options: [CFString: Any] = [
            kCGImageDestinationMetadata: metadata, kCGImageDestinationMergeMetadata: false,
            kCGImageMetadataShouldExcludeGPS: true,
        ]
        guard CGImageDestinationCopyImageSource(destination, source, options as CFDictionary, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
    }

    /// The GIF without comments or application blocks, except the loop count that animations need.
    nonisolated static func strippingGIF(_ data: Data) throws -> Data {
        let bytes = [UInt8](data)
        var output: [UInt8] = []
        var index = 13
        func need(_ count: Int) throws {
            guard index + count <= bytes.count else { throw CocoaError(.fileReadCorruptFile) }
        }
        func colorTable(packed: UInt8) -> Int { packed & 0x80 == 0 ? 0 : 3 << (Int(packed & 0x07) + 1) }
        /// Index just past the data sub-blocks starting at `index`.
        func subBlocksEnd() throws -> Int {
            var end = index
            while true {
                guard end < bytes.count else { throw CocoaError(.fileReadCorruptFile) }
                let size = Int(bytes[end])
                end += 1 + size
                if size == 0 { return end }
            }
        }
        guard bytes.starts(with: Array("GIF".utf8)), bytes.count >= 13 else { throw CocoaError(.fileReadCorruptFile) }
        index += colorTable(packed: bytes[10])
        try need(0)
        output += bytes[0..<index]
        while true {
            try need(1)
            let start = index
            switch bytes[index] {
            case 0x3B:
                output.append(0x3B)
                return Data(output)
            case 0x2C:
                try need(10)
                index += 10 + colorTable(packed: bytes[index + 9]) + 1
                try need(0)
                index = try subBlocksEnd()
                output += bytes[start..<index]
            case 0x21:
                try need(2)
                let label = bytes[index + 1]
                index += 2
                let isLoop =
                    label == 0xFF && index + 12 <= bytes.count && bytes[index] == 11
                    && ["NETSCAPE2.0", "ANIMEXTS1.0"].contains(String(decoding: bytes[(index + 1)..<(index + 12)], as: UTF8.self))
                index = try subBlocksEnd()
                if label != 0xFE && (label != 0xFF || isLoop) { output += bytes[start..<index] }
            default:
                throw CocoaError(.fileReadCorruptFile)
            }
        }
    }

    /// The PNG without text, EXIF or time chunks; pixels, colour profile and animation untouched.
    nonisolated static func strippingPNG(_ data: Data) throws -> Data {
        let bytes = [UInt8](data)
        guard bytes.starts(with: [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) else { throw CocoaError(.fileReadCorruptFile) }
        var output = Array(bytes[0..<8])
        var index = 8
        while index + 12 <= bytes.count {
            let length = bytes[index..<(index + 4)].reduce(0) { $0 << 8 | Int($1) }
            let type = String(decoding: bytes[(index + 4)..<(index + 8)], as: UTF8.self)
            let end = index + 12 + length
            guard end <= bytes.count else { throw CocoaError(.fileReadCorruptFile) }
            if !["tEXt", "zTXt", "iTXt", "eXIf", "tIME"].contains(type) { output += bytes[index..<end] }
            index = end
            if type == "IEND" { return Data(output) }
        }
        throw CocoaError(.fileReadCorruptFile)
    }

    /// The WebP without its EXIF and XMP chunks, frames untouched.
    nonisolated static func strippingWebP(_ data: Data) throws -> Data {
        let bytes = [UInt8](data)
        guard bytes.count >= 12, bytes.starts(with: Array("RIFF".utf8)), Array(bytes[8..<12]) == Array("WEBP".utf8)
        else { throw CocoaError(.fileReadCorruptFile) }
        var output = Array(bytes[0..<12])
        var index = 12
        while index + 8 <= bytes.count {
            let fourCC = String(decoding: bytes[index..<(index + 4)], as: UTF8.self)
            let size = bytes[(index + 4)..<(index + 8)].reversed().reduce(0) { $0 << 8 | Int($1) }
            let end = index + 8 + size + size % 2
            guard end <= bytes.count || (end == bytes.count + 1 && size % 2 == 1) else { throw CocoaError(.fileReadCorruptFile) }
            var chunk = Array(bytes[index..<min(end, bytes.count)])
            if fourCC == "VP8X", chunk.count > 8 { chunk[8] &= ~0x0C }  // Clears the EXIF and XMP flags.
            if fourCC != "EXIF" && fourCC != "XMP " { output += chunk }
            index = end
        }
        let riffSize = UInt32(output.count - 8)
        output.replaceSubrange(4..<8, with: (0..<4).map { UInt8(truncatingIfNeeded: riffSize >> ($0 * 8)) })
        return Data(output)
    }
}
