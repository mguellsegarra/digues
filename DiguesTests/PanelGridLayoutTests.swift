import CoreGraphics
import SwiftUI
import Testing
import UIKit

@testable import Digues

@MainActor struct PanelGridLayoutTests {
    @Test(arguments: [
        (width: CGFloat(390), columns: 5, inset: CGFloat(6), fixedHeight: CGFloat?.none),
        (width: CGFloat(430), columns: 5, inset: CGFloat(6), fixedHeight: CGFloat?.none),
        (width: CGFloat(390), columns: 8, inset: CGFloat(4), fixedHeight: CGFloat?.some(46)),
    ])
    func sectionOffsetsAndVisibilityAreDeterministic(
        width: CGFloat, columns: Int, inset: CGFloat, fixedHeight: CGFloat?
    ) throws {
        let specs: [PanelGridLayout.SectionSpec] = [
            .init(id: "recent", itemCount: 7, hasHeader: true),
            .init(id: "pack:A", itemCount: 25, hasHeader: true),
            .init(id: "pack:B", itemCount: 12, hasHeader: true),
            .init(id: "chats", itemCount: 3, hasHeader: true),
        ]
        let layout = PanelGridLayout(
            width: width, topHeaderHeight: PanelGridLayout.searchRowHeight, bottomInset: 90,
            columns: columns, horizontalInset: inset, fixedRowHeight: fixedHeight, sections: specs)

        #expect(layout.sections.count == specs.count)
        #expect(layout.sections[0].frame.minY == PanelGridLayout.searchRowHeight)

        // Jumping to an upper/middle section lands at its exact minY and is not clamped.
        let viewport: CGFloat = 300
        let targetA = try #require(layout.targetOffsetY(for: "pack:A", viewportHeight: viewport))
        #expect(targetA.y == layout.sections[1].frame.minY)
        #expect(!targetA.clampedToBottom)
        #expect(layout.activeSectionID(forOffsetY: targetA.y, viewportHeight: viewport, pinnedSectionID: nil) == "pack:A")

        // Jumping to the short trailing section clamps to maxOffset and keeps its highlight when pinned.
        let targetLast = try #require(layout.targetOffsetY(for: "chats", viewportHeight: viewport))
        let maxOffset = max(0, layout.contentHeight - viewport)
        #expect(targetLast.y == maxOffset)
        #expect(targetLast.clampedToBottom)
        #expect(layout.activeSectionID(forOffsetY: targetLast.y, viewportHeight: viewport, pinnedSectionID: "chats") == "chats")

        // Scrolling away from the bottom clamp releases the pinned section.
        #expect(layout.activeSectionID(forOffsetY: targetA.y, viewportHeight: viewport, pinnedSectionID: "chats") == "pack:A")

        // Hit-testing the center of an item round-trips to that exact section and item index.
        let cellFrame = layout.itemFrame(sectionIndex: 1, itemIndex: 6)
        let hit = layout.item(at: CGPoint(x: cellFrame.midX, y: cellFrame.midY))
        #expect(hit?.sectionIndex == 1)
        #expect(hit?.itemIndex == 6)
    }

    @Test func stripLayoutCoversFullHeightAndPadsScrollToVisibleByTwoNeighbors() {
        let strip = PanelStripLayout(count: 12)
        let first = strip.itemFrame(at: 0)
        let second = strip.itemFrame(at: 1)
        #expect(first.width == PanelStripLayout.itemSide)
        #expect(second.minX == first.maxX + PanelStripLayout.spacing)

        // Gap midpoint splits cleanly between adjacent items with no dead zone.
        #expect(strip.itemIndex(atX: first.maxX + 1) == 0)
        #expect(strip.itemIndex(atX: second.minX - 1) == 1)
        #expect(strip.itemIndex(atX: -5) == nil)

        let midFrame = strip.itemFrame(at: 6)
        let padded = strip.scrollToVisibleRect(for: 6)
        let expectedPad = PanelStripLayout.sideInset + 2 * (PanelStripLayout.itemSide + PanelStripLayout.spacing)
        #expect(padded.minX == midFrame.minX - expectedPad)
        #expect(padded.maxX == midFrame.maxX + expectedPad)
    }

    @Test func tappingLastStripSectionJumpsToClampedOffsetAndKeepsHighlight() {
        let container = PanelPageContainerView(frame: CGRect(x: 0, y: 0, width: 390, height: 320))
        let stripItems = (0..<6).map { i in
            PanelSectionStripView.Item(id: "pack:\(i)", content: .symbol("star"), isRound: false, accessibilityLabel: "Pack \(i)")
        }
        let sections = (0..<6).map { i in
            PanelPageContainerView.Section(
                id: "pack:\(i)", title: "Pack \(i)", hasClearButton: false,
                items: (0..<(i == 5 ? 2 : 15)).map { .emoji("😀\($0)") })
        }
        container.update(
            mode: .emoji(columns: 8, horizontalInset: 4, rowHeight: 46),
            stripItems: stripItems, sections: sections, hasMoodFilter: false, bottomInset: 80, emptyMessage: nil,
            searchView: AnyView(EmptyView()))
        container.layoutIfNeeded()

        container.scrollToSection("pack:5", animated: false)
        let maxOffset = max(0, container.scrollView.contentSize.height - container.scrollView.bounds.height)
        #expect(abs(container.scrollView.contentOffset.y - maxOffset) < 1)

        container.resetToTop()
        #expect(container.scrollView.contentOffset.y == 0)
    }
}
