import AppKit
import Chatmail
import Testing

@testable import Digues

@MainActor
struct ChatQuickLookViewTests {
    private func click(_ window: NSWindow, at point: CGPoint) throws {
        let host = try #require(window.contentView)
        let target = try #require(host.hitTest(host.convert(point, from: nil)))
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = try #require(
                NSEvent.mouseEvent(
                    with: type, location: point, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                    context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
            if type == .leftMouseDown { target.mouseDown(with: event) } else { target.mouseUp(with: event) }
        }
    }

    @Test func aClickOnTheBackdropClosesAndEscKeepsWorking() throws {
        let window = NSWindow(
            contentRect: CGRect(x: 0, y: 0, width: 800, height: 600), styleMask: [.titled], backing: .buffered, defer: false)
        let host = try #require(window.contentView)
        let viewer = ChatQuickLookView(files: [], index: 0)
        viewer.frame = host.bounds
        host.addSubview(viewer)
        var closes = 0
        viewer.onClose = { closes += 1 }

        // Window coordinates are bottom-up: y 40 is inside the caption band, outside the media area.
        try click(window, at: CGPoint(x: 400, y: 40))
        #expect(closes == 1)

        let escape = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil,
            characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53)
        window.firstResponder?.keyDown(with: try #require(escape))
        #expect(window.firstResponder === viewer)
        #expect(closes == 2)
    }

    @Test func loadingTheFilmstripKeepsTheSelectedMessageWhenEarlierPhotosArrive() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appending(path: "photo.tiff")
        try #require(NSImage(systemSymbolName: "photo", accessibilityDescription: nil)?.tiffRepresentation).write(to: url)
        let messages = try [12, 14, 15].map { id in
            try ChatHistoryFixture.message(id, fields: ["viewType": "Image", "file": url.path])
        }
        let viewer = ChatQuickLookView(files: messages.suffix(2).compactMap(ChatPreviewItem.init), index: 0)
        defer { viewer.closePreview() }
        await viewer.loadGallery(client: GalleryCore(messages: messages), accountId: 1, chatId: 10).value
        #expect(viewer.current?.messageId == 14)
        let previous = try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: 123))
        viewer.keyDown(with: previous)
        var revealed: Int?
        viewer.onShowInChat = { revealed = $0 }
        let menu = try #require(viewer.actionMenu())
        let action = menu.indexOfItem(withTitle: String(localized: "Show in Chat"))
        try #require(action >= 0)
        menu.performActionForItem(at: action)
        #expect(revealed == 12)
    }

    @Test func zoomKeepsThePointerAnchoredAndClampsPanningAndResetToFit() {
        let area = CGRect(x: 0, y: 0, width: 400, height: 300)
        let fit = CGSize(width: 400, height: 200)
        let anchor = CGPoint(x: 300, y: 150)
        var zoom = ChatPreviewZoom()
        zoom.set(2, at: anchor, fitting: fit, in: area)
        #expect(zoom.frame(fitting: fit, in: area) == CGRect(x: -300, y: -50, width: 800, height: 400))

        zoom.set(100, at: anchor, fitting: fit, in: area)
        zoom.pan(by: CGPoint(x: 5000, y: -5000), fitting: fit, in: area)
        let clamped = zoom.frame(fitting: fit, in: area)
        #expect(zoom.scale == 3)
        #expect(clamped.minX == area.minX && clamped.maxY == area.maxY)

        zoom.set(0, at: anchor, fitting: fit, in: area)
        #expect(zoom.scale == 1)
        #expect(zoom.frame(fitting: fit, in: area) == CGRect(x: 0, y: 50, width: 400, height: 200))
    }
}

private struct GalleryCore: CoreClient {
    let messages: [ChatMessage]

    func request<R: Decodable & Sendable>(_ method: String, _ params: [any Encodable & Sendable], as: R.Type) async throws -> R {
        if method == "get_chat_media" { return try #require(messages.map(\.id) as? R) }
        let ids = try #require(params[1] as? [Int])
        #expect(method == "get_messages" && ids == [12])
        let page = messages.filter { ids.contains($0.id) }
        return try #require(Dictionary(uniqueKeysWithValues: page.map { ($0.id, MessageResult.message($0)) }) as? R)
    }
}
