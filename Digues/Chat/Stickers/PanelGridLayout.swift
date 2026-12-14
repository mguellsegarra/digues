// Adapted from Telegram for iOS (GPL-2.0-or-later), see NOTICE
import CoreGraphics
import Foundation

/// Deterministic vertical grid layout for the sticker and emoji picker pages.
/// Every section and item frame is known up front, so jumping to any pack lands at the exact offset without
/// traversing or laying out intermediate sections.
struct PanelGridLayout: Equatable, Sendable {
    struct SectionSpec: Equatable, Sendable {
        let id: String
        let itemCount: Int
        let hasHeader: Bool
    }

    struct Section: Equatable, Sendable {
        let id: String
        let itemCount: Int
        let hasHeader: Bool
        let headerFrame: CGRect
        let gridFrame: CGRect
        let frame: CGRect
        let columns: Int
        let itemSize: CGSize
        let horizontalInset: CGFloat
    }

    let width: CGFloat
    let topHeaderHeight: CGFloat
    let bottomInset: CGFloat
    let sections: [Section]
    let contentHeight: CGFloat

    nonisolated static let headerHeight: CGFloat = 30
    nonisolated static let searchRowHeight: CGFloat = 52

    nonisolated init(
        width: CGFloat,
        topHeaderHeight: CGFloat,
        bottomInset: CGFloat,
        columns: Int,
        horizontalInset: CGFloat,
        fixedRowHeight: CGFloat?,
        sections specs: [SectionSpec]
    ) {
        self.width = width
        self.topHeaderHeight = topHeaderHeight
        self.bottomInset = bottomInset
        let cols = max(1, columns)
        let usableWidth = max(0, width - horizontalInset * 2)
        let itemWidth = usableWidth / CGFloat(cols)
        let itemHeight = fixedRowHeight ?? itemWidth
        let itemSize = CGSize(width: itemWidth, height: itemHeight)

        var y = topHeaderHeight
        var built: [Section] = []
        built.reserveCapacity(specs.count)

        for spec in specs {
            let sectionMinY = y
            let headerFrame: CGRect
            if spec.hasHeader {
                headerFrame = CGRect(x: 0, y: y, width: width, height: Self.headerHeight)
                y += Self.headerHeight
            } else {
                headerFrame = CGRect(x: 0, y: y, width: width, height: 0)
            }
            let rows = spec.itemCount > 0 ? (spec.itemCount + cols - 1) / cols : 0
            let gridHeight = CGFloat(rows) * itemHeight
            let gridFrame = CGRect(x: horizontalInset, y: y, width: usableWidth, height: gridHeight)
            y += gridHeight
            let frame = CGRect(x: 0, y: sectionMinY, width: width, height: y - sectionMinY)
            built.append(
                Section(
                    id: spec.id, itemCount: spec.itemCount, hasHeader: spec.hasHeader,
                    headerFrame: headerFrame, gridFrame: gridFrame, frame: frame,
                    columns: cols, itemSize: itemSize, horizontalInset: horizontalInset))
        }

        self.sections = built
        self.contentHeight = y + bottomInset
    }

    nonisolated func itemFrame(sectionIndex: Int, itemIndex: Int) -> CGRect {
        let section = sections[sectionIndex]
        let row = itemIndex / section.columns
        let col = itemIndex % section.columns
        return CGRect(
            x: section.horizontalInset + CGFloat(col) * section.itemSize.width,
            y: section.gridFrame.minY + CGFloat(row) * section.itemSize.height,
            width: section.itemSize.width,
            height: section.itemSize.height)
    }

    /// Indices of sections intersecting `rect`.
    nonisolated func visibleSectionIndices(in rect: CGRect) -> Range<Int> {
        guard !sections.isEmpty, rect.height > 0 else { return 0..<0 }
        // Binary search for the first section whose maxY > rect.minY.
        var low = 0
        var high = sections.count
        while low < high {
            let mid = (low + high) / 2
            if sections[mid].frame.maxY <= rect.minY {
                low = mid + 1
            } else {
                high = mid
            }
        }
        let start = low
        var end = start
        while end < sections.count, sections[end].frame.minY < rect.maxY {
            end += 1
        }
        return start..<end
    }

    /// Indices of items within `sectionIndex` intersecting `rect`.
    nonisolated func visibleItemIndices(in rect: CGRect, sectionIndex: Int) -> Range<Int> {
        let section = sections[sectionIndex]
        guard section.itemCount > 0, section.itemSize.height > 0 else { return 0..<0 }
        let localMinY = rect.minY - section.gridFrame.minY
        let localMaxY = rect.maxY - section.gridFrame.minY
        guard localMaxY > 0 else { return 0..<0 }
        let firstRow = max(0, Int(floor(localMinY / section.itemSize.height)))
        let lastRow = max(0, Int(floor(max(0, localMaxY - 0.001) / section.itemSize.height)))
        let start = min(section.itemCount, firstRow * section.columns)
        let end = min(section.itemCount, (lastRow + 1) * section.columns)
        return start..<end
    }

    /// Clamped vertical offset to bring `sectionID` to the top of the viewport.
    /// Returns `clampedToBottom == true` when the section sits near the end and cannot reach the top edge.
    nonisolated func targetOffsetY(for sectionID: String, viewportHeight: CGFloat) -> (y: CGFloat, clampedToBottom: Bool)? {
        guard let section = sections.first(where: { $0.id == sectionID }) else { return nil }
        let maxOffset = max(0, contentHeight - viewportHeight)
        let desired = section.frame.minY
        if desired > maxOffset {
            return (maxOffset, true)
        }
        return (max(0, desired), false)
    }

    /// The section currently highlighted in the top strip for `offsetY`.
    /// Keeps `pinnedSectionID` selected while resting at the bottom clamp so short trailing packs never snap back.
    nonisolated func activeSectionID(forOffsetY offsetY: CGFloat, viewportHeight: CGFloat, pinnedSectionID: String?) -> String? {
        guard !sections.isEmpty else { return nil }
        let maxOffset = max(0, contentHeight - viewportHeight)
        if let pinned = pinnedSectionID,
            sections.contains(where: { $0.id == pinned }),
            offsetY >= maxOffset - 2
        {
            return pinned
        }
        let probeY = max(0, offsetY) + 1
        for section in sections where section.frame.maxY > probeY {
            return section.id
        }
        return sections.last?.id
    }

    /// Item hit-test at `point` in scroll view content coordinates.
    nonisolated func item(at point: CGPoint) -> (sectionIndex: Int, itemIndex: Int)? {
        let probe = CGRect(x: point.x, y: point.y, width: 1, height: 1)
        for sectionIndex in visibleSectionIndices(in: probe) {
            let section = sections[sectionIndex]
            guard section.gridFrame.contains(point), section.itemSize.width > 0, section.itemSize.height > 0 else { continue }
            let col = Int((point.x - section.horizontalInset) / section.itemSize.width)
            let row = Int((point.y - section.gridFrame.minY) / section.itemSize.height)
            guard col >= 0, col < section.columns, row >= 0 else { continue }
            let index = row * section.columns + col
            if index >= 0, index < section.itemCount {
                return (sectionIndex, index)
            }
        }
        return nil
    }
}

/// Deterministic horizontal layout for the top section strip.
struct PanelStripLayout: Equatable, Sendable {
    nonisolated static let itemSide: CGFloat = 28
    nonisolated static let iconSide: CGFloat = 26
    nonisolated static let spacing: CGFloat = 8
    nonisolated static let sideInset: CGFloat = 12
    nonisolated static let topInset: CGFloat = 11
    nonisolated static let height: CGFloat = 48

    let count: Int
    let contentWidth: CGFloat

    nonisolated init(count: Int) {
        self.count = count
        if count > 0 {
            contentWidth =
                Self.sideInset * 2 + CGFloat(count) * Self.itemSide + CGFloat(max(0, count - 1)) * Self.spacing
        } else {
            contentWidth = 0
        }
    }

    nonisolated func itemFrame(at index: Int) -> CGRect {
        let x = Self.sideInset + CGFloat(index) * (Self.itemSide + Self.spacing)
        return CGRect(x: x, y: Self.topInset, width: Self.itemSide, height: Self.itemSide)
    }

    /// Full-height hit test across the 48pt strip, splitting spacing evenly between neighbors.
    nonisolated func itemIndex(atX x: CGFloat) -> Int? {
        guard count > 0 else { return nil }
        let stride = Self.itemSide + Self.spacing
        let firstMin = Self.sideInset - Self.spacing / 2
        let lastMax = Self.sideInset + CGFloat(count) * Self.itemSide + CGFloat(count - 1) * Self.spacing + Self.spacing / 2
        guard x >= firstMin, x <= lastMax else { return nil }
        let raw = Int(floor((x - firstMin) / stride))
        return min(max(raw, 0), count - 1)
    }

    /// Visibility rect padded by two neighbors on each side so the strip only scrolls when needed and never recenters
    /// an already-visible icon under the finger.
    nonisolated func scrollToVisibleRect(for index: Int) -> CGRect {
        let frame = itemFrame(at: index)
        let pad = Self.sideInset + 2 * (Self.itemSide + Self.spacing)
        let minX = max(0, frame.minX - pad)
        let maxX = min(contentWidth, frame.maxX + pad)
        return CGRect(x: minX, y: 0, width: max(0, maxX - minX), height: Self.height)
    }

    nonisolated func visibleIndices(in rect: CGRect) -> Range<Int> {
        guard count > 0, rect.width > 0 else { return 0..<0 }
        let stride = Self.itemSide + Self.spacing
        let first = max(0, Int(floor((rect.minX - Self.sideInset) / stride)))
        let last = min(count - 1, Int(floor((rect.maxX - Self.sideInset) / stride)))
        guard first <= last else { return 0..<0 }
        return first..<(last + 1)
    }
}
