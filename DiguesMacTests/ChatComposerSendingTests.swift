import AppKit
import Testing

@testable import Digues

@MainActor
struct ChatComposerSendingTests {
    @Test(arguments: [
        ("b", false, "**hi👋**"), ("i", false, "_hi👋_"), ("x", true, "~~hi👋~~"),
        ("p", true, "||hi👋||"), ("k", true, "```\nhi👋\n```"),
    ])
    func shortcutsToggleTheSameSelectionTwice(key: String, shift: Bool, expected: String) throws {
        let editor = ChatEditor()
        editor.string = "hi👋"
        editor.setSelectedRange(NSRange(location: 0, length: editor.string.utf16.count))
        func event(_ flags: NSEvent.ModifierFlags) throws -> NSEvent {
            try #require(
                NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                    windowNumber: 0, context: nil, characters: key, charactersIgnoringModifiers: key,
                    isARepeat: false, keyCode: 0))
        }
        let shortcut = try event(shift ? [.command, .shift] : .command)
        #expect(editor.handleFormatKey(shortcut))
        #expect(editor.string == expected)
        #expect(editor.handleFormatKey(shortcut))
        #expect(editor.string == "hi👋")
        if key == "k" { #expect(try !editor.handleFormatKey(event(.command))) }
    }

    @Test func aDropUsesTheSelectedZoneAndKeepsTheOriginalFileWhenRequested() async throws {
        let overlay = ChatDropOverlay(frame: CGRect(x: 0, y: 0, width: 400, height: 500))
        let top = CGPoint(x: 200, y: 100), bottom = CGPoint(x: 200, y: 400)
        let photoMode = overlay.mode(at: top), fileMode = overlay.mode(at: bottom)
        #expect(photoMode == .media && fileMode == .file)
        overlay.allowsMedia = false
        #expect(overlay.mode(at: top) == .file)
        let original = try #require(NSImage(systemSymbolName: "photo", accessibilityDescription: nil)?.tiffRepresentation)
        let source = ChatAttachmentSource.image(original, extension: "tiff")
        let photo = try await ChatAttachmentSource.stage([source], mode: photoMode)
        let file = try await ChatAttachmentSource.stage([source], mode: fileMode)
        defer { Task { await ChatAttachmentSource.discard(photo + file) } }
        let upload = try #require(file.first)
        #expect(photo.first?.viewtype == "Image" && photo.first?.filename == "Image.jpg")
        #expect(upload.viewtype == "File" && upload.filename == "Image.tiff")
        #expect(try Data(contentsOf: upload.url) == original)
    }
}
