import Chatmail
import Foundation
import Testing
import UIKit

@testable import Digues

struct BotCommandsTests {
    @Test func parsesCommandLinesFromTheStatus() {
        let status = "Stickers for Digues\n/start - Comença\n/pack: Tria un paquet\n/help\nnot a /command line"
        #expect(
            BotCommands.parse(status: status) == [
                BotCommand(name: "start", description: "Comença"),
                BotCommand(name: "pack", description: "Tria un paquet"),
                BotCommand(name: "help", description: ""),
            ])
    }

    @Test(arguments: [
        ("/", ["start", "stop", "help"]),
        ("/st", ["start", "stop"]),
        ("/STA", ["start"]),
        ("/start now", []),
        ("hello", []),
    ])
    func suggestsCommandsByPrefix(text: String, expected: [String]) {
        let commands = ["start", "stop", "help"].map { BotCommand(name: $0, description: "") }
        #expect(BotCommands.suggestions(for: text, in: commands).map(\.name) == expected)
    }

    @Test func mergeKeepsStatusDescriptionsAndDropsRepeats() {
        let merged = BotCommands.merge(
            status: [BotCommand(name: "start", description: "Comença")], seen: ["Start", "pack"], bot: nil)
        #expect(merged.map(\.name) == ["start", "pack"])
        #expect(merged.first?.description == "Comença")
    }

    private func message(id: Int, from: Int, text: String) throws -> ChatMessage {
        let state = from == 1 ? 26 : 10
        let json = """
            {"id":\(id),"chatId":10,"fromId":\(from),"text":\(String(reflecting: text)),"state":\(state),
             "timestamp":1795990000,"sortTimestamp":1795990000,"receivedTimestamp":0,
             "sender":{"id":\(from),"displayName":"Bot","address":"bot@example.org","color":"#876492"},
             "viewType":"Text","dimensionsWidth":0,"dimensionsHeight":0,"isInfo":false,"systemMessageType":"Unknown"}
            """
        return try JSONDecoder().decode(ChatMessage.self, from: Data(json.utf8))
    }

    @Test func findsCommandsInBotRepliesAndInSentCommands() throws {
        let messages = [
            try message(id: 1, from: 1, text: "/pack cats /ignored"),
            try message(id: 2, from: 5, text: "Try /start or /help. See https://x.org/path and a/b"),
            try message(id: 3, from: 7, text: "/notabot"),
            try message(id: 4, from: 1, text: "hello /nope"),
        ]
        #expect(BotCommands.seen(in: messages, botIds: [5]) == ["start", "help", "pack"])
    }
}

extension BotCommandsTests {
    @Test func spansCoverTheSlashAndRoundTripThroughTheLink() throws {
        let text = "Tap /stickers or /help."
        let spans = BotCommands.spans(in: text)
        #expect(spans.map(\.command) == ["/stickers", "/help"])
        #expect(spans.map { (text as NSString).substring(with: $0.range) } == ["/stickers", "/help"])
        let url = try #require(MessageTextAction.url(command: "/stickers"))
        guard case .command(let command) = MessageTextAction(url) else { Issue.record("not a command"); return }
        #expect(command == "/stickers")
    }

    @Test @MainActor func plainCommandMeasuresSemiboldWithoutAddingLinkWhenEnabled() {
        let inline = MessageMarkup.inline("Try /stickers or **/help**")
        let linked = MessageTextStyle.measure(inline, base: 17, linksCommands: true)
        let plainFont = linked.attribute(.font, at: 0, effectiveRange: nil) as? UIFont
        let commandFont = linked.attribute(.font, at: 4, effectiveRange: nil) as? UIFont
        let boldFont = linked.attribute(.font, at: 17, effectiveRange: nil) as? UIFont
        #expect(plainFont == MessageTextStyle.uiFont([], base: 17))
        #expect(commandFont == MessageTextStyle.mentionUIFont(base: 17))
        #expect(boldFont == MessageTextStyle.uiFont(.bold, base: 17))
        #expect(linked.attribute(.link, at: 4, effectiveRange: nil) == nil)

        let unlinked = MessageTextStyle.measure(inline, base: 17, linksCommands: false)
        #expect(unlinked.attribute(.font, at: 4, effectiveRange: nil) as? UIFont == MessageTextStyle.uiFont([], base: 17))
    }

    @Test @MainActor func linksCommandsOnBotAndOutgoingMessagesInBotChats() throws {
        func row(_ msg: ChatMessage) -> HistoryItem {
            .message(
                msg, position: .standalone, showsName: false, showsAvatar: false, groupColumn: false, key: msg.id)
        }
        let botMsg = row(try message(id: 1, from: 5, text: "/stickers"))
        let outgoing = row(try message(id: 2, from: 1, text: "/stickers"))
        let peer = row(try message(id: 3, from: 7, text: "/stickers"))

        #expect(ChatHistoryViewController.linksCommands(for: botMsg, botSenderIds: [5]))
        #expect(ChatHistoryViewController.linksCommands(for: outgoing, botSenderIds: [5]))
        #expect(!ChatHistoryViewController.linksCommands(for: peer, botSenderIds: [5]))
        #expect(!ChatHistoryViewController.linksCommands(for: outgoing, botSenderIds: []))
    }
}
