import AppKit
import Testing

@testable import Digues

@MainActor @Suite
struct MessageMenuTests {
    @Test func quickReactionsKeepAnOwnedEmojiWithinReachAndRecognizeTextPresentation() {
        let ranked = ReactionUsage.defaults
        let heart = MessageMenuReactions(owned: ["❤"], ranked: ranked)
        #expect(heart.quick == ranked)
        #expect(heart.isOwn("❤️"))
        let other = MessageMenuReactions(owned: ["🐙"], ranked: ranked)
        #expect(other.quick == Array(ranked.prefix(6)) + ["🐙"])
    }

    @Test func arrowKeysOpenThePickerAndReturnTogglesTheMatchingSearchResult() throws {
        let rect = CGRect(x: 0, y: 0, width: 560, height: 500)
        let window = NSWindow(contentRect: rect, styleMask: [], backing: .buffered, defer: true)
        let host = try #require(window.contentView)
        var sent: [String?] = []
        let menu = ChatMessageMenuView(stamp: "", groups: [], reactions: MessageMenuReactions(owned: ["🐙"])) {
            sent.append($0)
        }
        menu.present(in: host, at: .zero)
        defer { menu.dismiss(animated: false) }
        func press(_ code: UInt16) throws {
            let event = try #require(
                NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                    windowNumber: window.windowNumber, context: nil, characters: "",
                    charactersIgnoringModifiers: "", isARepeat: false, keyCode: code))
            #expect(menu.handleKey(event))
        }
        try press(123)
        try press(36)
        let picker = try #require(menu.subviews.flatMap(\.subviews).compactMap { $0 as? MacReactionPicker }.first)
        let search = try #require(picker.subviews.compactMap { $0 as? NSSearchField }.first)
        search.stringValue = "octopus"
        picker.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: search))
        try press(125)
        try press(36)
        #expect(sent == [nil])
    }
}
