import AppKit
import Testing

@testable import Digues

@MainActor
struct ShellShortcutListTests {
    @Test func listsMenuShortcutsAndFoldsNumberedFamilies() {
        let menu = MainMenu.make()
        let entries = ShortcutList.entries(in: menu)
        #expect(entries.contains(ShortcutList.Entry(title: "Saved Messages", keys: "⌘0")))
        #expect(entries.contains(ShortcutList.Entry(title: "Switch Profile", keys: "⌃1–9")))
        #expect(entries.contains(ShortcutList.Entry(title: "Jump to Chat", keys: "⌘1–9")))
        #expect(entries.contains(ShortcutList.Entry(title: "Keyboard Shortcuts", keys: "⌘/")))
    }

    @Test func headerIsSixtyTwoHigh() {
        #expect(ChatHeaderView.height == 62)
    }
}
