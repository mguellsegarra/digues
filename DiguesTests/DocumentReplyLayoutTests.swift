import Chatmail
import SwiftUI
import Testing

@testable import Digues

@MainActor
struct DocumentReplyLayoutTests {
    @Test(arguments: [true, false])
    func shortDocumentKeepsItsIntrinsicSizeThroughDownload(hasByteCount: Bool) throws {
        func size(in state: String) throws -> CGSize {
            let json = """
                {"id":1,"chatId":2,"fromId":3,"text":"","state":16,"timestamp":1,"sortTimestamp":1,
                 "receivedTimestamp":1,"sender":{"id":3,"displayName":"A","address":"a@example.invalid","color":"#445566"},
                 "viewType":"File","fileName":"Map.pdf","fileBytes":\(hasByteCount ? "48000" : "null"),"downloadState":"\(state)",
                 "dimensionsWidth":0,"dimensionsHeight":0,"isInfo":false,"systemMessageType":"Unknown"}
                """
            let message = try JSONDecoder().decode(ChatMessage.self, from: Data(json.utf8))
            return idealSize(FileBubbleRow(message: message) { Text("12:34").font(.system(size: 11)) })
        }
        let available = try size(in: "Available")
        #expect(try size(in: "InProgress") == available)
        #expect(try size(in: "Done") == available)
    }

    @Test func loadingAQuotedThumbnailKeepsTheReplyPanelSize() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: file) }
        let data = try JSONEncoder().encode([
            "kind": "WithMessage", "text": "Sample", "authorDisplayName": "A", "image": file.path,
        ])
        let quote = try JSONDecoder().decode(MessageQuote.self, from: data)
        let pending = idealSize(ReplyQuoteView(quote: quote, isOutgoing: false))

        let swatch = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 20)).pngData { context in
            UIColor.orange.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 40, height: 20))
        }
        try swatch.write(to: file)
        #expect(idealSize(ReplyQuoteView(quote: quote, isOutgoing: false)) == pending)
    }

    private func idealSize(_ view: some View) -> CGSize {
        UIHostingController(rootView: view.fixedSize()).sizeThatFits(in: CGSize(width: 400, height: 200))
    }
}
