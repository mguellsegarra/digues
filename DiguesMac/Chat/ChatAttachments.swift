import AVFoundation
import AppKit
import ImageIO
import UniformTypeIdentifiers

enum ChatAttachmentSource: Sendable {
    case file(URL)
    case capturedMovie(CapturedMovie)
    case image(Data, extension: String)

    enum Mode: Sendable { case media, file }

    nonisolated var isMedia: Bool {
        switch self {
        case .file(let url):
            guard let type = UTType(filenameExtension: url.pathExtension) else { return false }
            return type.conforms(to: .image) || type.conforms(to: .movie)
        case .image, .capturedMovie: return true
        }
    }

    @MainActor static func fileURLs(_ pasteboard: NSPasteboard) -> [URL] {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        return pasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL] ?? []
    }

    @MainActor static func read(_ pasteboard: NSPasteboard) -> [Self] {
        let urls = fileURLs(pasteboard)
        if !urls.isEmpty { return urls.map(Self.file) }
        return (pasteboard.pasteboardItems ?? []).compactMap { item in
            if let data = item.data(forType: .png) { return .image(data, extension: "png") }
            if let data = item.data(forType: .tiff) { return .image(data, extension: "tiff") }
            return nil
        }
    }

    /// `blobDirectory` is the active profile's message files folder, the only part of the container a file may come from.
    @concurrent static func stage(_ sources: [Self], mode: Mode = .media, blobDirectory: URL? = nil) async throws
        -> [OutgoingAttachment]
    {
        var items: [OutgoingAttachment] = []
        do {
            for source in sources {
                try Task.checkCancellation()
                let directory = FileManager.default.temporaryDirectory.appending(path: "DiguesUpload-\(UUID().uuidString)")
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
                do {
                    let url: URL, kind: String
                    switch source {
                    case .file(let picked):
                        (url, kind) = try await stageFile(picked, mode: mode, directory: directory, blobDirectory: blobDirectory)
                    case .capturedMovie(let recording):
                        defer { withExtendedLifetime(recording) {} }
                        (url, kind) = try await stageFile(recording.url, mode: mode, directory: directory, blobDirectory: nil)
                    case .image(let data, let ext):
                        let target = directory.appending(path: "Image." + ext)
                        if mode == .media {
                            do {
                                url = try writePhoto(CGImageSourceCreateWithData(data as CFData, nil), to: target)
                                kind = "Image"
                            } catch {
                                try? FileManager.default.removeItem(
                                    at: target.deletingPathExtension().appendingPathExtension("jpg"))
                                try data.write(to: target)
                                url = target
                                kind = "File"
                            }
                        } else {
                            try data.write(to: target)
                            url = target
                            kind = "File"
                        }
                    }
                    items.append(OutgoingAttachment(url: url, viewtype: kind, filename: url.lastPathComponent))
                } catch {
                    try? FileManager.default.removeItem(at: directory)
                    throw error
                }
            }
            try Task.checkCancellation()
            return items
        } catch {
            await discard(items)
            throw error
        }
    }

    @concurrent private static func stageFile(_ picked: URL, mode: Mode, directory: URL, blobDirectory: URL?) async throws -> (
        URL, String
    ) {
        let url: URL, kind: String
        let scoped = picked.startAccessingSecurityScopedResource()
        defer { if scoped { picked.stopAccessingSecurityScopedResource() } }
        let original = picked.resolvingSymlinksInPath()
        guard !isOwn(original, blobDirectory: blobDirectory) else { throw CocoaError(.fileReadNoPermission) }
        let values = try original.resourceValues(forKeys: [.isRegularFileKey, .isDirectoryKey])
        if values.isDirectory == true {
            guard !holdsOwn(original) else { throw CocoaError(.fileReadNoPermission) }
            return (try zip(original, into: directory), "File")
        }
        guard values.isRegularFile == true else { throw CocoaError(.fileReadUnsupportedScheme) }
        let type = UTType(filenameExtension: picked.pathExtension)
        let target = directory.appending(path: picked.lastPathComponent)
        if mode == .media, type?.conforms(to: .movie) == true {
            let compressed = target.deletingPathExtension().appendingPathExtension("mp4")
            do {
                try await VideoCompressor.compress(AVURLAsset(url: original), to: compressed)
                url = compressed
                kind = "Video"
            } catch {
                // Fall back to the original file when compression fails so the rest of the batch still stages.
                try? FileManager.default.removeItem(at: compressed)
                try Task.checkCancellation()
                try FileManager.default.copyItem(at: original, to: target)
                url = target
                kind = "File"
            }
        } else if mode == .media, type?.conforms(to: .image) == true, type != .gif, type != .jpeg {
            let image = CGImageSourceCreateWithURL(original as CFURL, nil)
            do {
                url = try writePhoto(image, to: target)
                kind = "Image"
            } catch {
                // Formats ImageIO cannot decode (such as SVG) still stage as a plain file.
                try? FileManager.default.removeItem(at: target.deletingPathExtension().appendingPathExtension("jpg"))
                try FileManager.default.copyItem(at: original, to: target)
                url = target
                kind = "File"
            }
        } else {
            try FileManager.default.copyItem(at: original, to: target)
            url = target
            if mode == .file {
                kind = "File"
            } else if type == .gif {
                kind = "Gif"
            } else if type == .jpeg {
                kind = "Image"
            } else if type?.conforms(to: .audio) == true {
                kind = "Audio"
            } else {
                kind = "File"
            }
        }
        return (url, kind)
    }

    /// A folder goes as `<name>.zip`; coordinated reading for upload makes the archive.
    /// It zips a copy of the plain files and folders only, so a symbolic link can't pull in anything outside the folder.
    nonisolated private static func zip(_ folder: URL, into directory: URL) throws -> URL {
        let target = directory.appending(path: folder.lastPathComponent + ".zip")
        let copy = directory.appending(path: "contents", directoryHint: .isDirectory).appending(path: folder.lastPathComponent)
        defer { try? FileManager.default.removeItem(at: copy.deletingLastPathComponent()) }
        try copyPlainItems(of: folder, to: copy)
        var coordination: NSError?
        var failure: (any Error)?
        NSFileCoordinator().coordinate(readingItemAt: copy, options: .forUploading, error: &coordination) { archive in
            do { try FileManager.default.moveItem(at: archive, to: target) } catch { failure = error }
        }
        if let error = coordination ?? failure { throw error }
        return target
    }

    nonisolated private static func copyPlainItems(of folder: URL, to copy: URL) throws {
        let files = FileManager.default
        try files.createDirectory(at: copy, withIntermediateDirectories: true)
        let keys: [URLResourceKey] = [.isSymbolicLinkKey, .isDirectoryKey, .isRegularFileKey]
        for item in try files.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys) {
            let values = try item.resourceValues(forKeys: Set(keys))
            if values.isSymbolicLink == true { continue }
            let destination = copy.appending(path: item.lastPathComponent)
            if values.isDirectory == true {
                try copyPlainItems(of: item, to: destination)
            } else if values.isRegularFile == true {
                try files.copyItem(at: item, to: destination)
            }
        }
    }

    /// A folder that holds Digues' own container or backup exports (home, Library) is refused like a file in them.
    nonisolated static func holdsOwn(_ folder: URL) -> Bool {
        let path = comparablePath(folder)
        return [URL(filePath: NSHomeDirectory()), BackupSettingsViewController.exportRoot].contains { own in
            let ownPath = comparablePath(own)
            return ownPath == path || ownPath.hasPrefix(path == "/" ? "/" : path + "/")
        }
    }

    /// A file inside Digues' own container (profiles, keys) is refused, so a pasted path can't make the user send their
    /// own data. The temporary folder and files directly in the active profile's blob folder stay allowed: the history
    /// lets the user drag those out anyway. Unencrypted backup archives in the temporary folder stay refused.
    nonisolated static func isOwn(_ url: URL, blobDirectory: URL?) -> Bool {
        let path = comparablePath(url)
        func inside(_ folder: URL) -> Bool {
            let folder = comparablePath(folder)
            return path == folder || path.hasPrefix(folder + "/")
        }
        if inside(BackupSettingsViewController.exportRoot) { return true }
        guard inside(URL(filePath: NSHomeDirectory())), !inside(FileManager.default.temporaryDirectory) else { return false }
        guard let blobDirectory else { return true }
        return comparablePath(url.deletingLastPathComponent()) != comparablePath(blobDirectory)
    }

    /// Lowercased, because the default volume ignores case: `/users/x/library/...` names the same container.
    /// On a case-sensitive volume this refuses a file whose path differs from an own one only by case.
    nonisolated private static func comparablePath(_ url: URL) -> String {
        url.resolvingSymlinksInPath().standardizedFileURL.path.lowercased()
    }

    nonisolated private static func writePhoto(_ source: CGImageSource?, to target: URL) throws -> URL {
        guard let image = source.flatMap(orientedImage) else { throw CocoaError(.fileReadCorruptFile) }
        return try writeJPEG(image, to: target)
    }

    /// The first picture, upright and at most 2048 pixels on its long side, as it is sent.
    nonisolated private static func orientedImage(_ source: CGImageSource) -> CGImage? {
        CGImageSourceCreateThumbnailAtIndex(
            source, 0,
            [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 2048,
            ] as CFDictionary)
    }

    nonisolated private static func writeJPEG(_ image: CGImage, to target: URL) throws -> URL {
        let url = target.deletingPathExtension().appendingPathExtension("jpg")
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil)
        else { throw CocoaError(.fileWriteUnknown) }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
        return url
    }

    /// The picture `source` holds, as it would be sent; nil for a movie or a file that can't be read.
    @concurrent static func orientedImage(_ source: ChatAttachmentSource) async -> CGImage? {
        let image: CGImageSource? =
            switch source {
            case .file(let url): CGImageSourceCreateWithURL(url as CFURL, nil)
            case .image(let data, _): CGImageSourceCreateWithData(data as CFData, nil)
            case .capturedMovie: nil
            }
        return image.flatMap(orientedImage)
    }

    /// The staged picture the editor shows; nil when it can't be read.
    @concurrent static func editableImage(_ item: OutgoingAttachment) async -> CGImage? {
        CGImageSourceCreateWithURL(item.url as CFURL, nil).flatMap(orientedImage)
    }

    /// `item` turned left `quarterTurns` times, then cut to `crop` (a unit rect from the top left of the turned picture),
    /// staged as a new JPEG in its own folder. The caller discards the old item.
    @concurrent static func edit(_ item: OutgoingAttachment, quarterTurns: Int, crop: CGRect) async throws -> OutgoingAttachment {
        guard let image = await editableImage(item), let edited = edited(image, quarterTurns: quarterTurns, crop: crop) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let directory = FileManager.default.temporaryDirectory.appending(path: "DiguesUpload-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        do {
            let url = try writeJPEG(edited, to: directory.appending(path: item.filename))
            return OutgoingAttachment(url: url, viewtype: "Image", filename: url.lastPathComponent)
        } catch {
            try? FileManager.default.removeItem(at: directory)
            throw error
        }
    }

    nonisolated static func edited(_ image: CGImage, quarterTurns: Int, crop: CGRect) -> CGImage? {
        let turns = (quarterTurns % 4 + 4) % 4
        let (width, height) = (CGFloat(image.width), CGFloat(image.height))
        let size = turns.isMultiple(of: 2) ? CGSize(width: width, height: height) : CGSize(width: height, height: width)
        guard
            let context = CGContext(
                data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.translateBy(x: size.width / 2, y: size.height / 2)
        context.rotate(by: CGFloat(turns) * .pi / 2)
        context.draw(image, in: CGRect(x: -width / 2, y: -height / 2, width: width, height: height))
        let unit = crop.intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
        let pixels = CGRect(
            x: unit.minX * size.width, y: unit.minY * size.height, width: unit.width * size.width,
            height: unit.height * size.height
        ).integral
        guard !unit.isNull, pixels.width >= 1, pixels.height >= 1 else { return nil }
        return context.makeImage()?.cropping(to: pixels)
    }

    @concurrent static func discard(_ items: [OutgoingAttachment]) async {
        for item in items {
            let folder = item.url.deletingLastPathComponent()
            if folder.lastPathComponent.hasPrefix("DiguesUpload-"),
                folder.deletingLastPathComponent().standardizedFileURL.path
                    == FileManager.default.temporaryDirectory.standardizedFileURL.path
            {
                try? FileManager.default.removeItem(at: folder)
            }
        }
    }
}
