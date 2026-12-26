import Chatmail
import SwiftUI
import Testing
import UIKit

@testable import Digues

@MainActor
struct PeerInfoFilesTests {
    @Test func aLongFileListBuildsOnlyTheRowsNearTheScreen() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let session = try CoreSession(directory: directory)
        func layers(files: Int) async throws -> Int {
            let core = ManyFilesCore(count: files)
            let chat = ChatStore(client: core, accountId: 1, chatId: 10)
            await chat.loadNow()
            let info = PeerInfoStore(client: core, accountId: 1, chatId: 10)
            await info.loadNow(isGroup: false)
            try #require(info.media[.files]?.count == files)
            let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
            let window = UIWindow(windowScene: scene)
            window.rootViewController = UIHostingController(
                rootView: PeerInfoScreen(session: session, chatStore: chat, store: info, onSearch: nil, onJump: { _ in })
                    .appEnvironment(AppModel(), appearance: AppearanceStore()))
            window.isHidden = false
            defer { window.isHidden = true }
            window.layoutIfNeeded()
            CATransaction.flush()
            func count(_ layer: CALayer) -> Int { 1 + (layer.sublayers ?? []).reduce(0) { $0 + count($1) } }
            return count(window.layer)
        }
        let (few, many) = (try await layers(files: 20), try await layers(files: 1000))
        #expect(many <= few * 2, "\(many) layers for 1000 files, \(few) for 20")
    }
}

/// A chat whose only shared media is `count` files.
private struct ManyFilesCore: CoreClient {
    let count: Int
    let messages = FakeChatCore()

    func request<R: Decodable & Sendable>(_ method: String, _ params: [any Encodable & Sendable], as: R.Type) async throws -> R {
        guard method == "get_chat_media" else { return try await messages.request(method, params, as: R.self) }
        let ids = params[2] as? String == "File" ? Array(1...count) : []
        return try JSONDecoder().decode(R.self, from: JSONEncoder().encode(ids))
    }
}
