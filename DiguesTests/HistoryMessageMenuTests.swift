import Chatmail
import Testing
import UIKit

@testable import Digues

@MainActor
struct HistoryMessageMenuTests {
    @Test func liftingTheMessageKeepsTheEditorFocusedAndRestoresTheHistoryOnDismissal() async throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let host = UIViewController()
        window.rootViewController = host
        let previousKeyWindow = scene.keyWindow
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            previousKeyWindow?.makeKey()
        }

        let data = Data(
            #"""
            {"id":1,"chatId":10,"fromId":12,"text":"See you soon","state":10,"timestamp":1,"sortTimestamp":1,
             "receivedTimestamp":1,"sender":{"id":12,"displayName":"Peer","address":"peer@example.org","color":"#876492"},
             "viewType":"Text","dimensionsWidth":0,"dimensionsHeight":0,"isInfo":false,"systemMessageType":"Unknown"}
            """#.utf8)
        let message = try JSONDecoder().decode(ChatMessage.self, from: data)
        let source = UIView(frame: CGRect(x: 10, y: 230, width: 108, height: 35))
        source.backgroundColor = .red
        host.view.addSubview(source)
        let editor = UITextField(frame: CGRect(x: 10, y: 340, width: 160, height: 40))
        host.view.addSubview(editor)
        try #require(editor.becomeFirstResponder())
        let snapshot = UIGraphicsImageRenderer(size: source.bounds.size).image { source.layer.render(in: $0.cgContext) }
        let menu = HistoryMessageMenu(
            message: message, actions: ChatActions(), snapshot: snapshot,
            originalFrame: { source.convert(source.bounds, to: window) },
            setExtracted: { source.isHidden = $0 })

        // Preparing the overlay must neither obscure the conversation nor extract its source.
        menu.view.frame = window.bounds
        menu.view.layoutIfNeeded()
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        format.preferredRange = .standard
        let overlay = UIGraphicsImageRenderer(bounds: menu.view.bounds, format: format).image {
            menu.view.layer.render(in: $0.cgContext)
        }
        let pixels = try #require(overlay.cgImage?.dataProvider?.data) as Data
        #expect(!source.isHidden)
        #expect(pixels.allSatisfy { $0 == 0 }, "The menu must be transparent before the lift starts")

        menu.show(over: host)
        #expect(editor.isFirstResponder)
        #expect(source.isHidden == !UIAccessibility.isReduceMotionEnabled)
        await withCheckedContinuation { done in menu.close { done.resume() } }
        #expect(!source.isHidden)
        #expect(menu.view.window == nil)
        #expect(editor.isFirstResponder)
    }
}
