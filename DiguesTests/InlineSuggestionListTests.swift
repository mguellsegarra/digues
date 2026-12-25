import SwiftUI
import Testing
import UIKit

@testable import Digues

@MainActor
struct InlineSuggestionListTests {
    @Test func aBigGroupBuildsOnlyTheRowsOnScreen() throws {
        func layers(members: Int) throws -> Int {
            let items = (0..<members).map {
                ComposerSuggestion.member(
                    .init(id: 100 + $0, name: "Person \($0)", address: "p\($0)@example.org", color: "#5A8DEE", avatarPath: nil))
            }
            let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
            let window = UIWindow(windowScene: scene)
            window.frame = CGRect(x: 0, y: 0, width: 390, height: 147)
            window.rootViewController = UIHostingController(
                rootView: InlineSuggestionList(items: items, onPick: { _ in }, onFill: { _ in }))
            window.isHidden = false
            defer { window.isHidden = true }
            window.layoutIfNeeded()
            CATransaction.flush()
            func count(_ layer: CALayer) -> Int { 1 + (layer.sublayers ?? []).reduce(0) { $0 + count($1) } }
            return count(window.layer)
        }
        let (few, many) = (try layers(members: 10), try layers(members: 500))
        #expect(few > 10, "the rows on screen are drawn")
        #expect(many <= few * 2, "\(many) layers for 500 members, \(few) for 10")
    }
}
