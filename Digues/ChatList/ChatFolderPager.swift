import Chatmail
import SwiftUI
import UIKit

/// Horizontal paging host for per-folder chat lists.
/// Pushes continuous scroll progress directly to `ChatFolderPagerState.publishProgress` so the folder tab bar's
/// sliding lens tracks the finger at 120fps without SwiftUI re-renders or animation fighting.
struct ChatFolderPager: UIViewControllerRepresentable {
    let tabs: [ChatFolderTabId]
    let rowsForTab: (ChatFolderTabId) -> [ChatListStore.Row]
    let showsSearchBand: Bool
    let extraTopBandHeight: CGFloat
    let archiveHidden: Bool
    let isEditing: Bool
    let tagsProvider: (ChatListItem) -> [ChatFolder]
    @Binding var selection: Set<String>
    let pager: ChatFolderPagerState
    let actionsForTab: (ChatFolderTabId) -> ChatListRowActions
    let onActiveScrollOffset: (CGFloat, Bool) -> Void

    func makeUIViewController(context: Context) -> ChatFolderPagerController {
        ChatFolderPagerController()
    }

    func updateUIViewController(_ controller: ChatFolderPagerController, context: Context) {
        controller.update(
            tabs: tabs,
            rowsForTab: rowsForTab,
            showsSearchBand: showsSearchBand,
            extraTopBandHeight: extraTopBandHeight,
            archiveHidden: archiveHidden,
            isEditing: isEditing,
            tagsProvider: tagsProvider,
            selection: selection,
            onSelectionChange: { selection = $0 },
            pager: pager,
            environment: context.environment,
            actionsForTab: actionsForTab,
            onActiveScrollOffset: onActiveScrollOffset
        )
    }
}

final class ChatFolderPagerController: UIViewController, UIScrollViewDelegate {
    private let headerBackgroundView = UIView()
    private let scrollView = FolderPagingScrollView()
    private var tabs: [ChatFolderTabId] = []
    private var pages: [ChatFolderTabId: ChatListCollectionController] = [:]
    private var scrollOffsets: [ChatFolderTabId: CGFloat] = [:]
    private var theme = DiguesTheme.classic
    private weak var pager: ChatFolderPagerState?
    private var lastProgrammaticSelection = -1
    private var currentTab: ChatFolderTabId = .allChats
    private var isProgrammaticScroll = false
    private var onActiveScrollOffset: (CGFloat, Bool) -> Void = { _, _ in }
    private var isAdjustingLayout = false

    override func loadView() {
        let container = UIView()
        container.backgroundColor = .clear

        headerBackgroundView.isUserInteractionEnabled = false
        container.addSubview(headerBackgroundView)

        scrollView.isPagingEnabled = true
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.showsVerticalScrollIndicator = false
        scrollView.alwaysBounceHorizontal = true
        scrollView.alwaysBounceVertical = false
        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.backgroundColor = .clear
        scrollView.delegate = self
        scrollView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        scrollView.shouldBeginHorizontalPaging = { [weak self] startX, translation, velocity, width in
            guard let self, let currentIndex = self.tabs.firstIndex(of: self.currentTab) else { return false }
            let activePage = self.pages[self.currentTab]
            return Self.shouldBeginPaging(
                startX: startX,
                translation: translation,
                velocity: velocity,
                containerWidth: width,
                currentPage: currentIndex,
                pageCount: self.tabs.count,
                hasSwipedRow: activePage?.hasSwipedRow ?? false,
                isPulledDown: (activePage?.currentScrollOffset ?? 0) < -1
            )
        }
        container.addSubview(scrollView)

        view = container
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
            self.updateHeaderBackground()
        }
    }

    func update(
        tabs newTabs: [ChatFolderTabId],
        rowsForTab: (ChatFolderTabId) -> [ChatListStore.Row],
        showsSearchBand: Bool,
        extraTopBandHeight: CGFloat,
        archiveHidden: Bool,
        isEditing: Bool,
        tagsProvider: @escaping (ChatListItem) -> [ChatFolder],
        selection: Set<String>,
        onSelectionChange: @escaping (Set<String>) -> Void,
        pager: ChatFolderPagerState,
        environment: EnvironmentValues,
        actionsForTab: (ChatFolderTabId) -> ChatListRowActions,
        onActiveScrollOffset: @escaping (CGFloat, Bool) -> Void
    ) {
        self.pager = pager
        self.theme = environment.diguesTheme
        self.onActiveScrollOffset = onActiveScrollOffset
        scrollView.isScrollEnabled = !isEditing && newTabs.count > 1

        let tabsChanged = newTabs != tabs
        tabs = newTabs

        let validSet = Set(newTabs)
        for (id, child) in pages where !validSet.contains(id) {
            child.willMove(toParent: nil)
            child.view.removeFromSuperview()
            child.removeFromParent()
            pages.removeValue(forKey: id)
            scrollOffsets.removeValue(forKey: id)
        }

        for tab in newTabs {
            let child: ChatListCollectionController
            if let existing = pages[tab] {
                child = existing
            } else {
                child = ChatListCollectionController()
                child.fillsHeaderAbovePinned = false
                child.onLayout = { [weak self] in self?.updateHeaderBackground() }
                addChild(child)
                scrollView.addSubview(child.view)
                child.didMove(toParent: self)
                pages[tab] = child
            }
            var tabActions = actionsForTab(tab)
            let originalScrolled = tabActions.scrolled
            tabActions.scrolled = { [weak self] offset, dragging in
                guard let self else { return }
                self.scrollOffsets[tab] = offset
                if self.pager?.selectedTab == tab {
                    originalScrolled(offset, dragging)
                    self.onActiveScrollOffset(offset, dragging)
                }
                self.updateHeaderBackground()
            }
            child.actions = tabActions
            child.environment = environment
            child.onSelectionChange = onSelectionChange
            child.update(
                rows: rowsForTab(tab),
                showsSearchBand: showsSearchBand,
                extraTopBandHeight: extraTopBandHeight,
                archiveHidden: archiveHidden,
                showsEmptyFolderState: tab != .allChats,
                theme: environment.diguesTheme,
                tagsProvider: tagsProvider
            )
            child.setEditing(isEditing, selection: selection)
        }

        if tabsChanged {
            layoutPages()
            scrollToSelected(animated: false)
        } else if pager.programmaticSelection != lastProgrammaticSelection {
            lastProgrammaticSelection = pager.programmaticSelection
            scrollToSelected(animated: !UIAccessibility.isReduceMotionEnabled)
        }
        updateHeaderBackground()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        layoutPages()
    }

    private func layoutPages() {
        let size = view.bounds.size
        guard size.width > 0, size.height > 0 else { return }
        isAdjustingLayout = true
        defer { isAdjustingLayout = false }

        if scrollView.frame != view.bounds {
            scrollView.frame = view.bounds
        }
        scrollView.contentSize = CGSize(width: size.width * CGFloat(max(1, tabs.count)), height: size.height)
        for (index, tab) in tabs.enumerated() {
            guard let child = pages[tab] else { continue }
            let frame = CGRect(x: CGFloat(index) * size.width, y: 0, width: size.width, height: size.height)
            if child.view.frame != frame {
                child.view.frame = frame
            }
        }
        if !scrollView.isTracking, !scrollView.isDecelerating, !isProgrammaticScroll {
            scrollToSelected(animated: false)
        }
        updateHeaderBackground()
    }

    private func syncSiblingHeaders() {
        guard let active = pages[currentTab] else { return }
        let searchHidden = active.currentScrollOffset >= SearchPill.bandHeight * 0.5
        for (tab, child) in pages where tab != currentTab {
            child.syncHeaderCollapse(searchHidden: searchHidden)
            scrollOffsets[tab] = child.currentScrollOffset
        }
    }

    private func scrollToSelected(animated: Bool) {
        guard let pager, let index = tabs.firstIndex(of: pager.selectedTab), scrollView.bounds.width > 0 else { return }
        if pager.selectedTab != currentTab {
            syncSiblingHeaders()
            currentTab = pager.selectedTab
        }
        let targetX = CGFloat(index) * scrollView.bounds.width
        if abs(scrollView.contentOffset.x - targetX) > 0.5 {
            isProgrammaticScroll = animated
            scrollView.setContentOffset(CGPoint(x: targetX, y: 0), animated: animated)
            if !animated {
                pager.publishProgress(CGFloat(index), isInteractive: false)
                onActiveScrollOffset(pages[pager.selectedTab]?.currentScrollOffset ?? 0, false)
            }
        } else {
            pager.publishProgress(CGFloat(index), isInteractive: false)
            onActiveScrollOffset(pages[pager.selectedTab]?.currentScrollOffset ?? 0, false)
        }
        updateHeaderBackground()
    }

    private func updateHeaderBackground() {
        guard isViewLoaded, !tabs.isEmpty else {
            headerBackgroundView.frame = .zero
            return
        }
        let progress: CGFloat =
            if scrollView.bounds.width > 0 {
                min(max(scrollView.contentOffset.x / scrollView.bounds.width, 0), CGFloat(tabs.count - 1))
            } else {
                CGFloat(tabs.firstIndex(of: pager?.selectedTab ?? currentTab) ?? 0)
            }
        let fractions = tabs.map { pages[$0]?.pinnedHeaderFraction ?? 0 }
        let bottoms = tabs.map { pages[$0]?.topBandBottom ?? 0 }
        let header = Self.interpolatedHeader(progress: progress, fractions: fractions, bottoms: bottoms)
        headerBackgroundView.frame = CGRect(x: 0, y: 0, width: view.bounds.width, height: header.height)
        headerBackgroundView.backgroundColor = Self.blendColor(
            UIColor(theme.chatList.background),
            with: UIColor(theme.chatList.pinnedBackground),
            fraction: header.pinnedFraction,
            traitCollection: traitCollection
        )
    }

    static func interpolatedHeader(
        progress: CGFloat, fractions: [CGFloat], bottoms: [CGFloat]
    ) -> (pinnedFraction: CGFloat, height: CGFloat) {
        guard !fractions.isEmpty, fractions.count == bottoms.count else { return (0, 0) }
        let clamped = min(max(progress, 0), CGFloat(fractions.count - 1))
        let lowerIndex = Int(floor(clamped))
        let upperIndex = min(fractions.count - 1, lowerIndex + 1)
        let fraction = clamped - CGFloat(lowerIndex)
        let pinned = fractions[lowerIndex] + (fractions[upperIndex] - fractions[lowerIndex]) * fraction
        let height = fraction == 0 ? bottoms[lowerIndex] : max(bottoms[lowerIndex], bottoms[upperIndex])
        return (pinned, max(0, height))
    }

    static func blendColor(
        _ base: UIColor, with overlay: UIColor, fraction: CGFloat, traitCollection: UITraitCollection
    ) -> UIColor {
        let t = min(max(fraction, 0), 1)
        let from = base.resolvedColor(with: traitCollection)
        let to = overlay.resolvedColor(with: traitCollection)
        if t <= 0 { return from }
        if t >= 1 { return to }
        var r1: CGFloat = 0, g1: CGFloat = 0, b1: CGFloat = 0, a1: CGFloat = 0
        var r2: CGFloat = 0, g2: CGFloat = 0, b2: CGFloat = 0, a2: CGFloat = 0
        guard from.getRed(&r1, green: &g1, blue: &b1, alpha: &a1),
            to.getRed(&r2, green: &g2, blue: &b2, alpha: &a2)
        else { return to }
        return UIColor(
            red: r1 + (r2 - r1) * t,
            green: g1 + (g2 - g1) * t,
            blue: b1 + (b2 - b1) * t,
            alpha: a1 + (a2 - a1) * t
        )
    }

    static func edgeWidth(for containerWidth: CGFloat) -> CGFloat {
        min(max(containerWidth / 6, 22), 80)
    }

    /// Center horizontal drags switch folders; edge drags and swipes over an open row belong to row actions.
    static func shouldBeginPaging(
        startX: CGFloat,
        translation: CGPoint,
        velocity: CGPoint,
        containerWidth: CGFloat,
        currentPage: Int,
        pageCount: Int,
        hasSwipedRow: Bool,
        isPulledDown: Bool
    ) -> Bool {
        guard pageCount > 1, containerWidth > 0, !hasSwipedRow, !isPulledDown else { return false }
        let edge = edgeWidth(for: containerWidth)
        guard startX >= edge, startX <= containerWidth - edge else { return false }
        let dx = abs(translation.x) > 0.5 ? translation.x : velocity.x
        let dy = abs(translation.y) > 0.5 ? translation.y : velocity.y
        guard abs(dx) > abs(dy), abs(dx) > 0 else { return false }
        if dx > 0, currentPage <= 0 { return false }
        if dx < 0, currentPage >= pageCount - 1 { return false }
        return true
    }

    // MARK: UIScrollViewDelegate

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        isProgrammaticScroll = false
        syncSiblingHeaders()
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard !isAdjustingLayout, scrollView.bounds.width > 0, !tabs.isEmpty, let pager else { return }
        let raw = scrollView.contentOffset.x / scrollView.bounds.width
        let clamped = min(max(raw, 0), CGFloat(tabs.count - 1))
        let interactive = scrollView.isTracking || scrollView.isDecelerating || isProgrammaticScroll
        pager.publishProgress(clamped, isInteractive: interactive)
        updateHeaderBackground()
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        isProgrammaticScroll = false
        settleSelection()
    }

    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
        isProgrammaticScroll = false
        settleSelection()
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate {
            settleSelection()
        }
    }

    private func settleSelection() {
        guard scrollView.bounds.width > 0, !tabs.isEmpty, let pager else { return }
        let index = min(max(Int((scrollView.contentOffset.x / scrollView.bounds.width).rounded()), 0), tabs.count - 1)
        let tab = tabs[index]
        currentTab = tab
        if pager.selectedTab != tab {
            pager.selectedTab = tab
        }
        pager.publishProgress(CGFloat(index), isInteractive: false)
        let settledOffset = pages[tab]?.currentScrollOffset ?? scrollOffsets[tab] ?? 0
        scrollOffsets[tab] = settledOffset
        onActiveScrollOffset(settledOffset, false)
        updateHeaderBackground()
    }
}

/// Paging scroll view that claims center horizontal swipes ahead of descendant row swipe actions and vertical
/// scrolls, while immediately failing on edge swipes so row actions open cleanly.
private final class FolderPagingScrollView: UIScrollView {
    var shouldBeginHorizontalPaging: ((_ startX: CGFloat, _ translation: CGPoint, _ velocity: CGPoint, _ width: CGFloat) -> Bool)?

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === panGestureRecognizer, let check = shouldBeginHorizontalPaging {
            let reference = superview ?? self
            let translation = panGestureRecognizer.translation(in: reference)
            let velocity = panGestureRecognizer.velocity(in: reference)
            let startX = panGestureRecognizer.location(in: reference).x - translation.x
            return check(startX, translation, velocity, reference.bounds.width)
        }
        return super.gestureRecognizerShouldBegin(gestureRecognizer)
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        gestureRecognizer === panGestureRecognizer
            && otherGestureRecognizer is UIPanGestureRecognizer
            && otherGestureRecognizer.view?.isDescendant(of: self) == true
    }
}
