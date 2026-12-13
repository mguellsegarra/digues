import Chatmail
import Foundation

struct WebxdcSharePayload: Decodable, Sendable {
    let text: String?
    let name: String?
    let base64: String?

    init?(json: String) {
        guard let value = try? JSONDecoder().decode(Self.self, from: Data(json.utf8)),
            value.name != nil || value.text?.isEmpty == false
        else { return nil }
        self = value
    }

    /// About 64 MB once decoded.
    static let base64Limit = 88 * 1024 * 1024

    @concurrent func prepareFile() async throws -> URL? {
        guard let name else { return nil }
        let filename = (name as NSString).lastPathComponent
        guard let base64, base64.utf8.count <= Self.base64Limit else { throw CocoaError(.fileReadTooLarge) }
        guard !["", "/", ".", ".."].contains(filename), let data = Data(base64Encoded: base64)
        else { throw CocoaError(.fileReadCorruptFile) }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        let file = folder.appendingPathComponent(filename)
        do { try data.write(to: file) } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
        return file
    }

    func send(client: any CoreClient, accountId: Int, chatId: Int) async throws {
        let file = try await prepareFile()
        defer { if let file { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) } }
        // An animated sticker an app hands over (a pack's gallery) arrives as a sticker, not as a file.
        // shortcut: any app's .webp goes as a sticker too; receivers still check it, so the worst is a file bubble there.
        let viewtype = ["tgs", "webp"].contains(file?.pathExtension.lowercased()) ? "Sticker" : "File"
        var clean: URL?
        if let file { clean = try await ImageMetadata.cleanCopy(of: file, viewtype: viewtype) }
        defer { if let clean { ImageMetadata.discard(clean) } }
        try Task.checkCancellation()
        _ = try await client.sendMsg(
            accountId: accountId, chatId: chatId,
            data: MessageData(
                text: text, viewtype: file == nil ? nil : viewtype, file: (clean ?? file)?.path,
                filename: file?.lastPathComponent))
    }
}
