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

    @Test func aDropDefaultsToMediaAndOptionKeepsTheOriginalFile() async throws {
        let overlay = ChatDropOverlay(frame: CGRect(x: 0, y: 0, width: 400, height: 500))
        overlay.content = .media
        overlay.show(optionPressed: false, accent: .controlAccentColor)
        let photoMode = overlay.selectedMode
        #expect(photoMode == .media && overlay.title == String(localized: "Send as Photo or Video"))

        overlay.show(optionPressed: true, accent: .controlAccentColor)
        let fileMode = overlay.selectedMode
        #expect(fileMode == .file && overlay.title == String(localized: "Send as File"))

        overlay.content = .mixed
        overlay.show(optionPressed: false, accent: .controlAccentColor)
        #expect(overlay.selectedMode == .media && overlay.title == String(localized: "Send"))
        overlay.show(optionPressed: true, accent: .controlAccentColor)
        #expect(overlay.selectedMode == .file && overlay.title == String(localized: "Send as File"))

        overlay.content = .files
        overlay.show(optionPressed: false, accent: .controlAccentColor)
        #expect(overlay.selectedMode == .file && overlay.title == String(localized: "Send as File"))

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
