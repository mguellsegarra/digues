import AppKit
import Chatmail
import Testing

@testable import Digues

private struct InviteQRCore: CoreClient {
    let code: String

    func request<R: Decodable & Sendable>(_ method: String, _ params: [any Encodable & Sendable], as: R.Type) async throws -> R {
        switch method {
        case "get_chat_securejoin_qr_code":
            return try #require(code as? R)
        default:
            throw URLError(.unsupportedURL)
        }
    }
}

@MainActor @Suite
struct QRCodeSheetTests {
    private static let sampleInvite =
        "https://i.delta.chat/#0123456789ABCDEF0123456789ABCDEF01234567&a=alice%40nine.testrun.org&n=Alice&i=abcdefghijklmnop&s=qrstuvwxyz123456"

    @Test func switchingFormatUpdatesBadgeAndFooterWithoutResizing() async throws {
        let controller = QRCodeSheetController(
            client: InviteQRCore(code: Self.sampleInvite), accountId: 1, mode: .profileInvite(onScan: {}))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 380, height: 500),
            styleMask: [.titled],
            backing: .buffered,
            defer: false)
        window.appearance = NSAppearance(named: .aqua)
        window.contentViewController = controller
        controller.viewDidAppear()

        // Wait for the async load task to finish and enable the segmented control.
        let control = try #require(findSubview(ofType: NSSegmentedControl.self, in: controller.view))
        for _ in 0..<50 where !control.isEnabled {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(control.isEnabled)
        #expect(control.segmentCount == 2)
        #expect(control.label(forSegment: 0) == "Digues")
        #expect(control.label(forSegment: 1) == "Delta Chat")

        controller.view.layoutSubtreeIfNeeded()
        let initialHeight = controller.view.fittingSize.height
        let badgeView = try #require(
            findSubview(ofType: NSImageView.self, in: controller.view) { !$0.isHidden && $0.image != nil })
        #expect(badgeView.image?.name() == "QRBadgeDigues")

        control.selectedSegment = 1
        control.sendAction(control.action, to: control.target)
        controller.view.layoutSubtreeIfNeeded()

        #expect(badgeView.image?.name() == "QRBadgeDeltaChat")
        #expect(controller.view.fittingSize.height == initialHeight)
    }

    private func findSubview<T: NSView>(ofType type: T.Type, in view: NSView, matching: (T) -> Bool = { _ in true }) -> T? {
        if let match = view as? T, matching(match) { return match }
        for child in view.subviews {
            if let found = findSubview(ofType: type, in: child, matching: matching) { return found }
        }
        return nil
    }
}
