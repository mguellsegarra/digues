import Chatmail
import Foundation
import Testing

@testable import Digues

struct PendingAttachmentTests {
    private func message(text: String, state: String, width: Int = 0, duration: Int? = nil) throws -> ChatMessage {
        let encodedText = String(decoding: try JSONEncoder().encode(text), as: UTF8.self)
        let json = """
            {"id":1,"chatId":10,"fromId":12,"text":\(encodedText),"state":10,
             "timestamp":1,"sortTimestamp":1,"receivedTimestamp":1,
             "sender":{"id":12,"displayName":"Test","address":"peer@example.org","color":"#876492"},
             "viewType":"Text","dimensionsWidth":\(width),"dimensionsHeight":\(width),"isInfo":false,
             "systemMessageType":"Unknown","fileBytes":1153433,"downloadState":"\(state)"\(duration.map { ",\"duration\":\($0)" } ?? "")}
            """
        return try JSONDecoder().decode(ChatMessage.self, from: Data(json.utf8))
    }

    @Test func placeholderBecomesThePhotoItAnnounces() throws {
        let shown = try message(text: " [Image – 1.10 MiB]", state: "Available", width: 800).showingPendingAttachment()
        #expect(shown.viewType == "Image")
        #expect(shown.text.isEmpty)
        #expect(BubbleContentKind(shown) == .media)
    }

    @Test func captionStaysAndVideoAndFileAreToldApart() throws {
        let video = try message(text: "look [Video – 3 MiB]", state: "InProgress", width: 640, duration: 5000)
            .showingPendingAttachment()
        #expect(video.viewType == "Video")
        #expect(video.text == "look")
        let file = try message(text: " [report.pdf – 2 MiB]", state: "Failure").showingPendingAttachment()
        #expect(file.viewType == "File")
    }

    @Test func downloadedMessagesStayAsTheyAre() throws {
        let done = try message(text: "plain [not – a placeholder]", state: "Done")
        #expect(done.showingPendingAttachment() == done)
    }
}
