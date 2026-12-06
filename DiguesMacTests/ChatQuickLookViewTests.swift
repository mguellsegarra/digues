import AppKit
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
}
