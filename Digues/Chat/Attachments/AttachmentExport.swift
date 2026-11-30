import AVFoundation
import Photos
import UIKit
import UniformTypeIdentifiers

/// Turns picked media and files into private copies core can take over (it moves or deduplicates them).
enum AttachmentExport {
    enum ExportError: Error { case noData, exportFailed }

    /// Core viewtype for a file type. "Send as file" and unknown types are plain files.
    static func viewtype(for type: UTType?, asFile: Bool) -> String {
        guard !asFile, let type else { return "File" }
        if type.conforms(to: .gif) { return "Gif" }
        if type.conforms(to: .image) { return "Image" }
        if type.conforms(to: .movie) { return "Video" }
        return "File"
    }

    /// Filename with its extension swapped, keeping the original name.
    static func renamed(_ filename: String, to ext: String) -> String {
        let base = (filename as NSString).deletingPathExtension
        return (base.isEmpty ? "file" : base) + "." + ext
    }

    /// A fresh path in its own folder, so equal names never collide.
    static func privateURL(filename: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appending(path: "outgoing/\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appending(path: filename)
    }

    /// A document-picker file, always sent as a file (the File tab).
    static func copyDocument(_ url: URL) throws -> OutgoingAttachment {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let target = try privateURL(filename: url.lastPathComponent)
        try FileManager.default.copyItem(at: url, to: target)
        return OutgoingAttachment(url: target, viewtype: "File", filename: url.lastPathComponent)
    }

    /// Raw bytes picked through PhotosUI (the fallback picker and "Select from Gallery").
    static func write(_ data: Data, type: UTType?, asFile: Bool) async throws -> OutgoingAttachment {
        let viewtype = viewtype(for: type, asFile: asFile)
        let ext = type?.preferredFilenameExtension ?? "bin"
        let name = "\(viewtype == "Video" ? "VID" : "IMG")_\(stamp())"
        switch viewtype {
        case "Image":
            guard let jpeg = jpegData(data, type: type) else { throw ExportError.noData }
            let url = try privateURL(filename: name + ".jpg")
            try jpeg.write(to: url)
            return OutgoingAttachment(url: url, viewtype: viewtype, filename: url.lastPathComponent)
        case "Video":
            let raw = try privateURL(filename: name + "." + ext)
            try data.write(to: raw)
            defer { try? FileManager.default.removeItem(at: raw.deletingLastPathComponent()) }
            let url = try await compressVideo(AVURLAsset(url: raw), filename: name + ".mp4")
            return OutgoingAttachment(url: url, viewtype: viewtype, filename: url.lastPathComponent)
        default:
            let url = try privateURL(filename: name + "." + ext)
            try data.write(to: url)
            return OutgoingAttachment(url: url, viewtype: viewtype, filename: url.lastPathComponent)
        }
    }

    // MARK: - PhotoKit

    static func export(_ asset: PHAsset, asFile: Bool) async throws -> OutgoingAttachment {
        if asFile { return try await exportOriginal(asset) }
        if asset.mediaType == .video {
            let source = try await avAsset(for: asset)
            let name = renamed(originalFilename(asset), to: "mp4")
            return OutgoingAttachment(url: try await compressVideo(source, filename: name), viewtype: "Video", filename: name)
        }
        let (data, uti) = try await imageData(for: asset)
        let type = uti.flatMap(UTType.init)
        if type?.conforms(to: .gif) == true {
            let name = renamed(originalFilename(asset), to: "gif")
            let url = try privateURL(filename: name)
            try data.write(to: url)
            return OutgoingAttachment(url: url, viewtype: "Gif", filename: name)
        }
        guard let jpeg = jpegData(data, type: type) else { throw ExportError.noData }
        let name = renamed(originalFilename(asset), to: "jpg")
        let url = try privateURL(filename: name)
        try jpeg.write(to: url)
        return OutgoingAttachment(url: url, viewtype: "Image", filename: name)
    }

    /// HEIC/PNG become JPEG; JPEG passes through untouched (core recodes to its own size limit).
    static func jpegData(_ data: Data, type: UTType?) -> Data? {
        if type?.conforms(to: .jpeg) == true { return data }
        return UIImage(data: data)?.jpegData(compressionQuality: 0.9)
    }

    /// Re-encodes to the default video quality (see VideoCompressor).
    static func compressVideo(_ asset: AVAsset, filename: String) async throws -> URL {
        let url = try privateURL(filename: filename)
        try await VideoCompressor.compress(asset, to: url)
        return url
    }

    private static func exportOriginal(_ asset: PHAsset) async throws -> OutgoingAttachment {
        let resources = PHAssetResource.assetResources(for: asset)
        guard let resource = resources.first(where: { [.photo, .video, .fullSizePhoto, .fullSizeVideo].contains($0.type) })
                ?? resources.first else { throw ExportError.noData }
        let url = try privateURL(filename: resource.originalFilename)
        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = true
        try await PHAssetResourceManager.default().writeData(for: resource, toFile: url, options: options)
        return OutgoingAttachment(url: url, viewtype: "File", filename: resource.originalFilename)
    }

    private static func originalFilename(_ asset: PHAsset) -> String {
        PHAssetResource.assetResources(for: asset).first?.originalFilename ?? "IMG_\(stamp())"
    }

    private static func imageData(for asset: PHAsset) async throws -> (Data, String?) {
        let options = PHImageRequestOptions()
        options.isNetworkAccessAllowed = true
        options.version = .current
        options.deliveryMode = .highQualityFormat
        return try await withCheckedThrowingContinuation { continuation in
            PHImageManager.default().requestImageDataAndOrientation(for: asset, options: options) { data, uti, _, _ in
                if let data { continuation.resume(returning: (data, uti)) } else { continuation.resume(throwing: ExportError.noData) }
            }
        }
    }

    private static func avAsset(for asset: PHAsset) async throws -> AVAsset {
        let options = PHVideoRequestOptions()
        options.isNetworkAccessAllowed = true
        options.version = .current
        options.deliveryMode = .highQualityFormat
        // The asset is handed over once and only read afterwards.
        struct Handoff: @unchecked Sendable { let asset: AVAsset }
        let handoff: Handoff = try await withCheckedThrowingContinuation { continuation in
            PHImageManager.default().requestAVAsset(forVideo: asset, options: options) { avAsset, _, _ in
                if let avAsset { continuation.resume(returning: Handoff(asset: avAsset)) } else { continuation.resume(throwing: ExportError.noData) }
            }
        }
        return handoff.asset
    }

    private static func stamp() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd_HHmmss"
        return formatter.string(from: .now)
    }
}
