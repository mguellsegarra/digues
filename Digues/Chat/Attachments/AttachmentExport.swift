import AVFoundation
import Photos
import Synchronization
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

    private static var outgoing: URL {
        FileManager.default.temporaryDirectory.appending(path: "outgoing", directoryHint: .isDirectory)
    }

    /// A fresh path in its own folder, so equal names never collide. Only the last component of `filename` is used.
    static func privateURL(filename: String) throws -> URL {
        let name = (filename as NSString).lastPathComponent
        let dir = outgoing.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appending(path: [".", "..", "", "/"].contains(name) ? "file" : name)
    }

    /// Core keeps its own copy of a sent file, so the private one goes (it may be an original with its location).
    @concurrent static func discard(_ items: [OutgoingAttachment]) async {
        for item in items {
            let folder = item.url.deletingLastPathComponent()
            guard folder.deletingLastPathComponent().standardizedFileURL == outgoing.standardizedFileURL else { continue }
            try? FileManager.default.removeItem(at: folder)
        }
    }

    /// Copies left by a send that never finished, from an earlier launch.
    @concurrent static func sweep() async {
        try? FileManager.default.removeItem(at: outgoing)
    }

    /// A camera photo, encoded off the main actor.
    @concurrent static func write(_ image: UIImage) async throws -> OutgoingAttachment {
        guard let data = image.jpegData(compressionQuality: 0.9) else { throw ExportError.noData }
        return try await write(data, type: .jpeg, asFile: false)
    }

    /// A document-picker file, always sent as a file (the File tab).
    @concurrent static func copyDocument(
        _ url: URL, validate: (@Sendable (URL) throws -> Void)? = nil
    ) async throws -> OutgoingAttachment {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        try validate?(url)
        let target = try privateURL(filename: url.lastPathComponent)
        do {
            try FileManager.default.copyItem(at: url, to: target)
        } catch {
            try? FileManager.default.removeItem(at: target.deletingLastPathComponent())
            throw error
        }
        return OutgoingAttachment(url: target, viewtype: "File", filename: url.lastPathComponent)
    }

    /// A generated vCard payload written to a private `.vcf` copy for core to send.
    /// Always uses a neutral filename so local contact nicknames are never leaked.
    @concurrent static func writeVCard(_ text: String) async throws -> OutgoingAttachment {
        let filename = "contact.vcf"
        let target = try privateURL(filename: filename)
        try Data(text.utf8).write(to: target)
        return OutgoingAttachment(url: target, viewtype: "Vcard", filename: filename)
    }

    /// Raw bytes picked through PhotosUI (the fallback picker and "Select from Gallery").
    @concurrent static func write(_ data: Data, type: UTType?, asFile: Bool) async throws -> OutgoingAttachment {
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

    @concurrent static func export(_ asset: PHAsset, asFile: Bool) async throws -> OutgoingAttachment {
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
    @concurrent static func compressVideo(_ asset: AVAsset, filename: String) async throws -> URL {
        let url = try privateURL(filename: filename)
        try await VideoCompressor.compress(asset, to: url)
        return url
    }

    private static func exportOriginal(_ asset: PHAsset) async throws -> OutgoingAttachment {
        let resources = PHAssetResource.assetResources(for: asset)
        guard
            let resource = resources.first(where: { [.photo, .video, .fullSizePhoto, .fullSizeVideo].contains($0.type) })
                ?? resources.first
        else { throw ExportError.noData }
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
        let manager = PHImageManager.default()
        return try await photoRequest(manager) { finish in
            manager.requestImageDataAndOrientation(for: asset, options: options) { data, uti, _, _ in
                finish(data.map { .success(($0, uti)) } ?? .failure(ExportError.noData))
            }
        }
    }

    static func avAsset(for asset: PHAsset) async throws -> AVAsset {
        let options = PHVideoRequestOptions()
        options.isNetworkAccessAllowed = true
        options.version = .current
        options.deliveryMode = .highQualityFormat
        // The asset is handed over once and only read afterwards.
        struct Handoff: @unchecked Sendable { let asset: AVAsset }
        let manager = PHImageManager.default()
        let handoff: Handoff = try await photoRequest(manager) { finish in
            manager.requestAVAsset(forVideo: asset, options: options) { avAsset, _, _ in
                finish(avAsset.map { .success(Handoff(asset: $0)) } ?? .failure(ExportError.noData))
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

/// One PhotoKit request as an async call. Only the first `finish` resumes the caller (PhotoKit can call a
/// handler more than once), and cancelling the task cancels the request.
nonisolated func photoRequest<Value: Sendable>(
    _ manager: PHImageManager,
    _ start: (_ finish: @escaping @Sendable (Result<Value, any Error>) -> Void) -> PHImageRequestID
) async throws -> Value {
    let pending = PendingPhotoRequest<Value>()
    return try await withTaskCancellationHandler {
        try await withCheckedThrowingContinuation { continuation in
            guard pending.begin(continuation) else { return }
            let id = start { pending.finish($0) }
            if pending.started(id) { manager.cancelImageRequest(id) }
        }
    } onCancel: {
        if let id = pending.cancel() { manager.cancelImageRequest(id) }
    }
}

private nonisolated final class PendingPhotoRequest<Value: Sendable>: Sendable {
    private struct State {
        var continuation: CheckedContinuation<Value, any Error>?
        var id: PHImageRequestID?
        var isCancelled = false
    }
    private let state = Mutex(State())

    /// False when the task was cancelled before the request could start.
    func begin(_ continuation: CheckedContinuation<Value, any Error>) -> Bool {
        let cancelled = state.withLock { state in
            if !state.isCancelled { state.continuation = continuation }
            return state.isCancelled
        }
        if cancelled { continuation.resume(throwing: CancellationError()) }
        return !cancelled
    }

    /// True when the task was cancelled while the request was starting.
    func started(_ id: PHImageRequestID) -> Bool {
        state.withLock { state in
            state.id = id
            return state.isCancelled
        }
    }

    func finish(_ result: Result<Value, any Error>) {
        let continuation = state.withLock { $0.continuation.take() }
        continuation?.resume(with: result)
    }

    /// Resumes the caller now (PhotoKit may stay silent after a cancel) and returns the request to cancel.
    func cancel() -> PHImageRequestID? {
        let id = state.withLock { state in
            state.isCancelled = true
            return state.id
        }
        finish(.failure(CancellationError()))
        return id
    }
}
