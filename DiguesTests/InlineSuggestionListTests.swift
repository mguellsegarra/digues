import SwiftUI
import Testing
import UIKit

@testable import Digues

@MainActor
struct InlineSuggestionListTests {
    private static func members(_ range: Range<Int>) -> [ComposerSuggestion] {
        range.map {
            .member(.init(id: 100 + $0, name: "Person \($0)", address: "p\($0)@example.org", color: "#5A8DEE", avatarPath: nil))
        }
    }

    @Test func aBigGroupBuildsOnlyTheRowsOnScreen() throws {
        func layers(members: Int) throws -> Int {
            let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
            let window = UIWindow(windowScene: scene)
            window.frame = CGRect(x: 0, y: 0, width: 390, height: 147)
            window.rootViewController = UIHostingController(
                rootView: InlineSuggestionList(items: Self.members(0..<members), onPick: { _ in }, onFill: { _ in }))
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

    @Test(arguments: [(15, 5), (50, 8), (500, 60)])
    func filteringAScrolledListKeepsItsRowsOnScreen(all: Int, matching: Int) async throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 147)
        func list(_ count: Int) -> InlineSuggestionList {
            InlineSuggestionList(items: Self.members(0..<count), onPick: { _ in }, onFill: { _ in })
        }
        let host = UIHostingController(rootView: list(all))
        host.safeAreaRegions = []
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true }

        func settle() async throws {
            window.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(100))
        }
        func scrollView(in view: UIView) -> UIScrollView? {
            view as? UIScrollView ?? view.subviews.lazy.compactMap(scrollView).first
        }
        /// Which of the three full rows draw their avatar, read from the pixels.
        func drawnRows() throws -> [Bool] {
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            format.preferredRange = .standard
            let image = UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in
                window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            }
            let cgImage = try #require(image.cgImage)
            let data = try #require(cgImage.dataProvider?.data) as Data
            func pixel(_ x: Int, _ y: Int) -> Data {
                let start = y * cgImage.bytesPerRow + x * cgImage.bitsPerPixel / 8
                return data[start..<start + cgImage.bitsPerPixel / 8]
            }
            return (0..<3).map { row in
                let top = row * Int(InlineSuggestionList.rowHeight)
                return pixel(27, top + 11) != pixel(380, top + 11)
            }
        }

        try await settle()
        #expect(try drawnRows() == [true, true, true])

        let scroll = try #require(scrollView(in: window))
        scroll.setContentOffset(CGPoint(x: 0, y: scroll.contentSize.height - scroll.bounds.height), animated: false)
        try await settle()
        #expect(scroll.contentOffset.y > 0)

        // Typing on: a shorter list, a shorter one still, then a letter deleted.
        for count in [matching, 2, matching] {
            host.rootView = list(count)
            try await settle()
            #expect(try drawnRows() == (0..<3).map { $0 < count }, "\(count) of \(all) members match")
        }
    }
}
