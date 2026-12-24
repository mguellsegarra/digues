import SwiftUI
import Testing
import UIKit

@testable import Digues

@MainActor
struct MessageAppearanceTests {
    @Test func choicesPersistAndTheSystemSizeRemovesTheOverride() throws {
        let domain = "MessageAppearanceTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let store = MessageAppearanceStore(defaults: defaults)
        #expect(store.appearance == MessageAppearance())

        store.appearance = MessageAppearance(textSize: .xxLarge)
        #expect(MessageAppearanceStore(defaults: defaults).appearance == store.appearance)
        #expect(try #require(Int(store.textSizeLabel)) > 17)

        store.appearance.textSize = nil
        #expect(defaults.object(forKey: MessageAppearanceStore.textSizeKey) == nil)
        #expect(MessageAppearanceStore(defaults: defaults).appearance.textSize == nil)
    }

    @Test(arguments: [-1, 99])
    func storedValuesOutsideTheSliderAreCleared(index: Int) throws {
        let domain = "MessageAppearanceTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        defaults.set(index, forKey: MessageAppearanceStore.textSizeKey)
        #expect(MessageAppearanceStore(defaults: defaults).appearance == MessageAppearance())
    }

    @Test func aNewTextSizeMeasuresTheHistoryRowsAgain() throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let controller = ChatHistoryViewController()
        window.rootViewController = controller
        window.isHidden = false
        defer { window.isHidden = true }
        window.layoutIfNeeded()
        let items = MessageAppearanceEditor.sampleItems()
        // A date row and the four sample messages: a row that stops decoding would go missing.
        try #require(items.count == 5)
        controller.apply(items, jumpTarget: .constant(nil))
        let list = try #require(controller.view.subviews.compactMap { $0 as? UICollectionView }.first)
        // The list is inverted: item 0 is the newest message, a text bubble.
        func newestHeight() -> CGFloat {
            controller.collectionView(
                list, layout: list.collectionViewLayout, sizeForItemAt: IndexPath(item: 0, section: 0)
            ).height
        }
        controller.messageAppearance = MessageAppearance(textSize: .large)
        controller.apply(items, jumpTarget: .constant(nil))
        let regular = newestHeight()

        controller.messageAppearance = MessageAppearance(textSize: .xxxLarge)
        controller.apply(items, jumpTarget: .constant(nil))
        #expect(newestHeight() > regular)

        controller.messageAppearance = MessageAppearance(textSize: .large)
        controller.apply(items, jumpTarget: .constant(nil))
        #expect(newestHeight() == regular)
    }
}
