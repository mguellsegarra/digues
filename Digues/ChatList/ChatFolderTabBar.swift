import Chatmail
import SwiftUI
import UIKit

/// Bridge between the horizontal folder pager and the UIKit folder tab bar.
/// `selectedTab` triggers SwiftUI updates only when the active folder changes; 120fps swipe progress is pushed
/// directly through `onProgress` to the UIKit tab bar with zero SwiftUI diffing per frame.
@MainActor @Observable
final class ChatFolderPagerState {
    var selectedTab: ChatFolderTabId = .allChats
    var programmaticSelection = 0
    @ObservationIgnored var currentProgress: CGFloat = 0
    @ObservationIgnored var isSettling = false
    @ObservationIgnored var onProgress: ((_ progress: CGFloat, _ isInteractive: Bool) -> Void)?

    func select(_ tab: ChatFolderTabId, tabs: [ChatFolderTabId]) {
        selectedTab = tab
        programmaticSelection += 1
    }

    func publishProgress(_ progress: CGFloat, isInteractive: Bool) {
        currentProgress = progress
        onProgress?(progress, isInteractive)
    }

    func syncSelection(tabs: [ChatFolderTabId]) {
        if let index = tabs.firstIndex(of: selectedTab) {
            publishProgress(CGFloat(index), isInteractive: false)
        } else {
            selectedTab = tabs.first ?? .allChats
            publishProgress(0, isInteractive: false)
        }
    }
}

/// Horizontal Liquid Glass folder tab bar (40pt outer capsule, 3pt lens inset, 34pt inner sliding lens).
struct ChatFolderTabBar: View {
    let tabs: [ChatFolderTabId]
    let folderStore: ChatFolderStore
    let rows: [ChatListStore.Row]
    var archivedChats: [ChatListItem] = []
    let pager: ChatFolderPagerState
    let onEditFolder: (ChatFolder) -> Void
    let onReorderFolders: () -> Void
    let onDeleteFolder: (ChatFolder) -> Void

    @Environment(\.diguesTheme) private var theme

    nonisolated static let capsuleHeight: CGFloat = 40
    nonisolated static let lensInset: CGFloat = 3
    nonisolated static let pinnedTopInset: CGFloat = 2
    /// Room reserved below the search band: 7pt extra gap (10pt total below the search pill) + 40pt capsule + 7pt below.
    nonisolated static let bandHeight: CGFloat = capsuleHeight + 14

    /// The capsule's top below the navigation bar: under the search band at rest, pinned 2pt under the bar once scrolled.
    nonisolated static func top(scrollOffset: CGFloat) -> CGFloat {
        max(pinnedTopInset, SearchPill.bandHeight - scrollOffset + 7)
    }

    private var items: [FolderTabItem] {
        tabs.map { tab in
            let title: String
            switch tab {
            case .allChats: title = String(localized: "All")
            case .folder(let id): title = folderStore.folder(id: id)?.title ?? ""
            }
            let badge = folderStore.unreadBadge(in: rows, archivedChats: archivedChats, for: tab)
            return FolderTabItem(id: tab, title: title, unreadCount: badge.count, hasUnmutedUnread: badge.hasUnmuted)
        }
    }

    var body: some View {
        FolderTabsBarRepresentable(
            items: items,
            selectedTab: pager.selectedTab,
            theme: theme,
            pager: pager,
            onSelect: { tab in
                guard pager.selectedTab != tab else { return }
                DiguesHaptics.tap()
                pager.select(tab, tabs: tabs)
            },
            menuForTab: { tab in contextMenu(for: tab) }
        )
        .frame(height: Self.capsuleHeight)
        .diguesGlassPill(.panel, interactive: true)
        .padding(.horizontal, 16)
    }

    private func contextMenu(for tab: ChatFolderTabId) -> UIMenu? {
        switch tab {
        case .allChats:
            return UIMenu(children: [
                UIAction(
                    title: String(localized: "Reorder Folders"),
                    image: UIImage(systemName: "arrow.up.arrow.down")
                ) { _ in onReorderFolders() }
            ])
        case .folder(let id):
            guard let folder = folderStore.folder(id: id) else { return nil }
            return UIMenu(children: [
                UIAction(
                    title: String(localized: "Edit Folder"),
                    image: UIImage(systemName: "pencil")
                ) { _ in onEditFolder(folder) },
                UIAction(
                    title: String(localized: "Reorder Folders"),
                    image: UIImage(systemName: "arrow.up.arrow.down")
                ) { _ in onReorderFolders() },
                UIAction(
                    title: String(localized: "Delete Folder"),
                    image: UIImage(systemName: "trash"),
                    attributes: .destructive
                ) { _ in onDeleteFolder(folder) },
            ])
        }
    }
}

struct FolderTabItem: Equatable {
    let id: ChatFolderTabId
    let title: String
    let unreadCount: Int
    let hasUnmutedUnread: Bool
}

private struct FolderTabsBarRepresentable: UIViewRepresentable {
    let items: [FolderTabItem]
    let selectedTab: ChatFolderTabId
    let theme: DiguesTheme
    let pager: ChatFolderPagerState
    let onSelect: (ChatFolderTabId) -> Void
    let menuForTab: (ChatFolderTabId) -> UIMenu?

    func makeUIView(context: Context) -> FolderTabsBarUIView {
        FolderTabsBarUIView()
    }

    func updateUIView(_ view: FolderTabsBarUIView, context: Context) {
        view.onSelect = onSelect
        view.menuForTab = menuForTab
        view.bind(pager: pager)
        view.update(items: items, selectedTab: selectedTab, theme: theme)
    }
}

/// Deterministic UIKit horizontal tabs strip with exact fill/scroll slot calculation and 120fps sliding lens.
final class FolderTabsBarUIView: UIView {
    var onSelect: (ChatFolderTabId) -> Void = { _ in }
    var menuForTab: (ChatFolderTabId) -> UIMenu? = { _ in nil }

    private let scrollView = UIScrollView()
    private let lensView = UIView()
    private var itemViews: [ChatFolderTabId: FolderTabCellView] = [:]
    private var items: [FolderTabItem] = []
    private var slotFrames: [CGRect] = []
    private var selectedTab: ChatFolderTabId = .allChats
    private var theme = DiguesTheme.classic
    private var progress: CGFloat = 0
    private var isLifted = false
    private weak var boundPager: ChatFolderPagerState?

    private static let lensInset: CGFloat = ChatFolderTabBar.lensInset
    private static let scrollLookahead: CGFloat = 100

    override init(frame: CGRect) {
        super.init(frame: frame)
        clipsToBounds = false

        scrollView.showsHorizontalScrollIndicator = false
        scrollView.showsVerticalScrollIndicator = false
        scrollView.alwaysBounceHorizontal = false
        scrollView.alwaysBounceVertical = false
        scrollView.scrollsToTop = false
        scrollView.delaysContentTouches = false
        scrollView.canCancelContentTouches = true
        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.clipsToBounds = true
        addSubview(scrollView)

        lensView.isUserInteractionEnabled = false
        lensView.layer.cornerCurve = .continuous
        scrollView.addSubview(lensView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    func bind(pager: ChatFolderPagerState) {
        guard boundPager !== pager else { return }
        boundPager = pager
        progress = pager.currentProgress
        pager.onProgress = { [weak self] value, interactive in
            self?.applyProgress(value, isInteractive: interactive)
        }
    }

    func update(items newItems: [FolderTabItem], selectedTab: ChatFolderTabId, theme: DiguesTheme) {
        let needsLayout = newItems != items || theme != self.theme
        let selectionChanged = selectedTab != self.selectedTab
        items = newItems
        self.selectedTab = selectedTab
        self.theme = theme

        lensView.backgroundColor =
            theme.isDark
            ? UIColor.black.withAlphaComponent(0.48)
            : UIColor.black.withAlphaComponent(0.08)

        let validIds = Set(newItems.map(\.id))
        for (id, view) in itemViews where !validIds.contains(id) {
            view.removeFromSuperview()
            itemViews.removeValue(forKey: id)
        }

        for item in newItems {
            let cell: FolderTabCellView
            if let existing = itemViews[item.id] {
                cell = existing
            } else {
                cell = FolderTabCellView()
                cell.onTap = { [weak self] in self?.onSelect(item.id) }
                cell.menuProvider = { [weak self] in self?.menuForTab(item.id) }
                scrollView.addSubview(cell)
                itemViews[item.id] = cell
            }
            cell.configure(item: item, theme: theme)
        }

        if needsLayout {
            setNeedsLayout()
            layoutIfNeeded()
        }
        if selectionChanged, let index = items.firstIndex(where: { $0.id == selectedTab }) {
            ensureVisible(index: index, animated: true)
        }
        updateLensAndColors()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let innerHeight = max(0, bounds.height - Self.lensInset * 2)
        let innerWidth = max(0, bounds.width - Self.lensInset * 2)
        scrollView.frame = CGRect(x: Self.lensInset, y: Self.lensInset, width: innerWidth, height: innerHeight)
        scrollView.layer.cornerRadius = innerHeight * 0.5
        lensView.layer.cornerRadius = innerHeight * 0.5

        guard !items.isEmpty, innerWidth > 0, innerHeight > 0 else {
            slotFrames = []
            scrollView.contentSize = .zero
            lensView.frame = .zero
            return
        }

        let intrinsicWidths = items.map { item -> CGFloat in
            itemViews[item.id]?.intrinsicWidth(forHeight: innerHeight) ?? 48
        }

        let filled = Self.fillSlotWidths(
            itemWidths: intrinsicWidths, availableWidth: innerWidth, paddingAllowance: Self.lensInset * 2)

        var frames: [CGRect] = []
        var cursorX: CGFloat = 0
        if let filled {
            for (index, slotWidth) in filled.enumerated() {
                let frame = CGRect(x: cursorX, y: 0, width: slotWidth, height: innerHeight)
                frames.append(frame)
                itemViews[items[index].id]?.frame = frame
                cursorX += slotWidth
            }
            scrollView.contentSize = CGSize(width: innerWidth, height: innerHeight)
            scrollView.isScrollEnabled = false
        } else {
            for (index, width) in intrinsicWidths.enumerated() {
                let frame = CGRect(x: cursorX, y: 0, width: width, height: innerHeight)
                frames.append(frame)
                itemViews[items[index].id]?.frame = frame
                cursorX += width
            }
            scrollView.contentSize = CGSize(width: cursorX, height: innerHeight)
            scrollView.isScrollEnabled = cursorX > innerWidth + 0.5
        }

        slotFrames = frames
        updateLensAndColors()
    }

    private func applyProgress(_ value: CGFloat, isInteractive: Bool) {
        progress = value
        updateLensAndColors()

        let shouldLift = isInteractive && abs(value - value.rounded()) > 0.02
        if shouldLift != isLifted {
            isLifted = shouldLift
            UIView.animate(withDuration: 0.22, delay: 0, options: [.beginFromCurrentState, .curveEaseOut]) {
                self.lensView.transform = shouldLift ? CGAffineTransform(scaleX: 1.03, y: 1.04) : .identity
            }
        }

        if !slotFrames.isEmpty, scrollView.isScrollEnabled {
            let clamped = min(max(value, 0), CGFloat(slotFrames.count - 1))
            ensureVisible(index: Int(clamped.rounded()), animated: false)
        }
    }

    private func updateLensAndColors() {
        guard !slotFrames.isEmpty, slotFrames.count == items.count else {
            lensView.isHidden = true
            return
        }
        lensView.isHidden = false
        let clamped = min(max(progress, 0), CGFloat(slotFrames.count - 1))
        let lowerIndex = Int(floor(clamped))
        let upperIndex = min(slotFrames.count - 1, lowerIndex + 1)
        let fraction = clamped - CGFloat(lowerIndex)
        let lower = slotFrames[lowerIndex]
        let upper = slotFrames[upperIndex]
        let x = lower.minX + (upper.minX - lower.minX) * fraction
        let width = lower.width + (upper.width - lower.width) * fraction
        lensView.bounds = CGRect(origin: .zero, size: CGSize(width: width, height: lower.height))
        lensView.center = CGPoint(x: x + width * 0.5, y: lower.midY)

        for (index, item) in items.enumerated() {
            let closeness = max(0, 1 - abs(clamped - CGFloat(index)))
            itemViews[item.id]?.updateSelection(closeness: closeness)
        }
    }

    private func ensureVisible(index: Int, animated: Bool) {
        guard scrollView.isScrollEnabled, slotFrames.indices.contains(index) else { return }
        let frame = slotFrames[index]
        let visibleWidth = scrollView.bounds.width
        let maxOffset = max(0, scrollView.contentSize.width - visibleWidth)
        var targetX = scrollView.contentOffset.x
        if targetX + visibleWidth - Self.scrollLookahead < frame.maxX {
            targetX = frame.maxX - visibleWidth + Self.scrollLookahead
        }
        if targetX > frame.minX - Self.scrollLookahead {
            targetX = frame.minX - Self.scrollLookahead
        }
        targetX = min(max(targetX, 0), maxOffset)
        if abs(targetX - scrollView.contentOffset.x) > 0.5 {
            scrollView.setContentOffset(CGPoint(x: targetX, y: 0), animated: animated)
        }
    }

    /// Distributes available width fairly when all tabs fit: wide tabs keep their width and narrow tabs share
    /// a common width, rounded smoothly to whole points. Returns nil when the strip must scroll instead.
    static func fillSlotWidths(itemWidths: [CGFloat], availableWidth: CGFloat, paddingAllowance: CGFloat) -> [CGFloat]? {
        if itemWidths.isEmpty { return [] }
        let totalWidth = itemWidths.reduce(0, +)
        if totalWidth > availableWidth + paddingAllowance { return nil }

        let exactWidths: [CGFloat]
        if totalWidth > availableWidth {
            let reduction = (totalWidth - availableWidth) / CGFloat(itemWidths.count)
            exactWidths = itemWidths.map { $0 - reduction }
        } else {
            var remainingWidth = availableWidth
            var remainingCount = itemWidths.count
            var commonWidth = availableWidth
            for width in itemWidths.sorted(by: >) {
                commonWidth = remainingWidth / CGFloat(remainingCount)
                if width <= commonWidth { break }
                remainingWidth -= width
                remainingCount -= 1
            }
            exactWidths = itemWidths.map { max($0, commonWidth) }
        }

        var slotWidths: [CGFloat] = []
        var exactEdge: CGFloat = 0
        var edge: CGFloat = 0
        for (index, width) in exactWidths.enumerated() {
            exactEdge += width
            let nextEdge = index == exactWidths.count - 1 ? availableWidth : exactEdge.rounded()
            slotWidths.append(nextEdge - edge)
            edge = nextEdge
        }
        return slotWidths
    }
}

private final class FolderTabCellView: UIControl {
    var onTap: () -> Void = {}
    var menuProvider: () -> UIMenu? = { nil }

    private let titleLabel = UILabel()
    private let badgeBackground = UIView()
    private let badgeLabel = UILabel()
    private var baseTextColor = UIColor.label
    private var unreadCount = 0

    private static let sideInset: CGFloat = 16
    private static let badgeSpacing: CGFloat = 5
    private static let badgeHeight: CGFloat = 18

    override init(frame: CGRect) {
        super.init(frame: frame)
        addTarget(self, action: #selector(handleTap), for: .touchUpInside)
        addInteraction(UIContextMenuInteraction(delegate: self))

        titleLabel.font = DiguesInterFont.uiFont(size: 15, weight: .medium)
        titleLabel.textAlignment = .center
        titleLabel.isUserInteractionEnabled = false
        addSubview(titleLabel)

        badgeBackground.isUserInteractionEnabled = false
        badgeBackground.layer.cornerRadius = Self.badgeHeight * 0.5
        badgeBackground.layer.cornerCurve = .continuous
        badgeBackground.isHidden = true
        addSubview(badgeBackground)

        badgeLabel.font = DiguesInterFont.uiFont(size: 12, weight: .semibold, monospacedDigit: true)
        badgeLabel.textAlignment = .center
        badgeLabel.isUserInteractionEnabled = false
        badgeBackground.addSubview(badgeLabel)

        isAccessibilityElement = true
        accessibilityTraits = .button
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    @objc private func handleTap() {
        onTap()
    }

    func configure(item: FolderTabItem, theme: DiguesTheme) {
        titleLabel.text = item.title
        baseTextColor = UIColor(theme.chrome.navBarPrimaryText)
        unreadCount = item.unreadCount

        accessibilityLabel = item.title
        accessibilityValue = item.unreadCount > 0 ? String(localized: "\(item.unreadCount) unread") : nil

        if item.unreadCount > 0 {
            badgeLabel.text = item.unreadCount.formatted()
            badgeLabel.textColor = UIColor(
                !item.hasUnmutedUnread && theme.isDark
                    ? theme.chatList.background
                    : theme.chatList.unreadBadgeText)
            badgeBackground.backgroundColor = UIColor(
                item.hasUnmutedUnread
                    ? theme.chatList.unreadBadgeActiveBackground
                    : theme.chatList.unreadBadgeMutedBackground)
            badgeBackground.isHidden = false
        } else {
            badgeBackground.isHidden = true
        }
        setNeedsLayout()
    }

    func updateSelection(closeness: CGFloat) {
        titleLabel.textColor = baseTextColor
        let selected = closeness > 0.5
        if selected != accessibilityTraits.contains(.selected) {
            if selected {
                accessibilityTraits.insert(.selected)
            } else {
                accessibilityTraits.remove(.selected)
            }
        }
    }

    func intrinsicWidth(forHeight height: CGFloat) -> CGFloat {
        let titleWidth = ceil(titleLabel.sizeThatFits(CGSize(width: 220, height: height)).width)
        guard unreadCount > 0 else {
            return Self.sideInset + titleWidth + Self.sideInset
        }
        let badgeWidth = measuredBadgeWidth()
        return Self.sideInset + titleWidth + Self.badgeSpacing + badgeWidth - 2 + Self.sideInset
    }

    private func measuredBadgeWidth() -> CGFloat {
        let textWidth = ceil(badgeLabel.sizeThatFits(CGSize(width: 100, height: Self.badgeHeight)).width)
        let pad: CGFloat = unreadCount < 10 ? 0 : 10
        return max(Self.badgeHeight, textWidth + pad)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let titleSize = titleLabel.sizeThatFits(CGSize(width: bounds.width, height: bounds.height))
        let titleWidth = ceil(titleSize.width)
        let titleHeight = ceil(titleSize.height)

        if unreadCount > 0 {
            let badgeWidth = measuredBadgeWidth()
            let contentWidth = titleWidth + Self.badgeSpacing + badgeWidth
            let startX = floor((bounds.width - contentWidth) * 0.5)
            titleLabel.frame = CGRect(
                x: startX, y: floor((bounds.height - titleHeight) * 0.5), width: titleWidth, height: titleHeight)
            badgeBackground.frame = CGRect(
                x: startX + titleWidth + Self.badgeSpacing,
                y: floor((bounds.height - Self.badgeHeight) * 0.5),
                width: badgeWidth,
                height: Self.badgeHeight
            )
            badgeLabel.frame = badgeBackground.bounds
        } else {
            titleLabel.frame = CGRect(
                x: floor((bounds.width - titleWidth) * 0.5),
                y: floor((bounds.height - titleHeight) * 0.5),
                width: titleWidth,
                height: titleHeight
            )
        }
    }

    override func contextMenuInteraction(
        _ interaction: UIContextMenuInteraction, configurationForMenuAtLocation location: CGPoint
    ) -> UIContextMenuConfiguration? {
        guard let menu = menuProvider() else { return nil }
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { _ in menu }
    }
}
