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
                            url = try writePhoto(CGImageSourceCreateWithData(data as CFData, nil), to: target)
                            kind = "Image"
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
        guard try original.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            throw CocoaError(.fileReadUnsupportedScheme)
        }
        let type = UTType(filenameExtension: picked.pathExtension)
        let target = directory.appending(path: picked.lastPathComponent)
        if mode == .media, type?.conforms(to: .movie) == true {
            url = target.deletingPathExtension().appendingPathExtension("mp4")
            try await VideoCompressor.compress(AVURLAsset(url: original), to: url)
            kind = "Video"
        } else if mode == .media, type?.conforms(to: .image) == true, type != .gif, type != .jpeg {
            let image = CGImageSourceCreateWithURL(original as CFURL, nil)
            url = try writePhoto(image, to: target)
            kind = "Image"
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

    /// A file inside Digues' own container (profiles, keys) is refused, so a pasted path can't make the user send their
    /// own data. The temporary folder and files directly in the active profile's blob folder stay allowed: the history
    /// lets the user drag those out anyway. Unencrypted backup archives in the temporary folder stay refused.
    nonisolated static func isOwn(_ url: URL, blobDirectory: URL?) -> Bool {
        let resolved = url.resolvingSymlinksInPath().standardizedFileURL
        func inside(_ folder: URL) -> Bool {
            let folder = folder.resolvingSymlinksInPath().standardizedFileURL.path
            return resolved.path == folder || resolved.path.hasPrefix(folder + "/")
        }
        if inside(BackupSettingsViewController.exportRoot) { return true }
        guard inside(URL(filePath: NSHomeDirectory())), !inside(FileManager.default.temporaryDirectory) else { return false }
        guard let blobDirectory else { return true }
        return resolved.deletingLastPathComponent().path != blobDirectory.resolvingSymlinksInPath().standardizedFileURL.path
    }

    nonisolated private static func writePhoto(_ source: CGImageSource?, to target: URL) throws -> URL {
        let url = target.deletingPathExtension().appendingPathExtension("jpg")
        guard let source,
            let image = CGImageSourceCreateThumbnailAtIndex(
                source, 0,
                [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: 2048,
                ] as CFDictionary),
            let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil)
        else { throw CocoaError(.fileReadCorruptFile) }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
        return url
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
