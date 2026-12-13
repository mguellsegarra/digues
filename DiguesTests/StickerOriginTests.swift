import Chatmail
import Foundation
import Testing

@testable import Digues

@MainActor
struct StickerOriginTests {
    /// A sticker the library holds opens its pack; otherwise the name it was sent under picks one, and nothing else is guessed.
    @Test(arguments: [
        ("Mine__🐶__1.tgs", true, "owned Pack"),
        ("Corgi__😀__7.tgs", false, "named Corgi"),
        ("sticker.tgs", false, "unknown"),
    ])
    func resolvesTheStickersPack(_ fileName: String, inLibrary: Bool, expected: String) async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "StickerOriginTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let stickers = root.appending(path: "Stickers")
        try FileManager.default.createDirectory(at: stickers, withIntermediateDirectories: true)
        let bytes = Data("not a lottie".utf8)
        try bytes.write(to: stickers.appending(path: "Pack__🐶__1.tgs"))
        let received = root.appending(path: "received.tgs")
        try (inLibrary ? bytes : Data("other bytes".utf8)).write(to: received)
        let suite = "StickerOriginTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let library = StickerLibrary(directory: stickers, defaults: defaults)
        let json = """
            {"id":1,"chatId":10,"fromId":5,"text":"","state":10,"timestamp":1,"sortTimestamp":1,"receivedTimestamp":1,
             "sender":{"id":5,"displayName":"A","address":"a@example.org","color":"#876492"},
             "file":"\(received.path)","fileName":"\(fileName)","fileBytes":\(bytes.count),
             "viewType":"Sticker","dimensionsWidth":0,"dimensionsHeight":0,"isInfo":false,"systemMessageType":"Unknown"}
            """
        let message = try JSONDecoder().decode(ChatMessage.self, from: Data(json.utf8))

        let origin = await StickerOrigin.resolve(message, accountId: 1, client: FakeChatCore(), library: library)

        let described =
            switch origin {
            case .owned(let pack): "owned \(pack.name)"
            case .named(let pack): "named \(pack)"
            case .unknown: "unknown"
            case .packMessage, .bot: "other"
            }
        #expect(described == expected)
    }
}
