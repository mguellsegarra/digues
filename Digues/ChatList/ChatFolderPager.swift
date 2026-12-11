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
    private let scrollView = UIScrollView()
    private var tabs: [ChatFolderTabId] = []
    private var pages: [ChatFolderTabId: ChatListCollectionController] = [:]
    private var scrollOffsets: [ChatFolderTabId: CGFloat] = [:]
    private weak var pager: ChatFolderPagerState?
    private var lastProgrammaticSelection = -1
    private var currentTab: ChatFolderTabId = .allChats
    private var isProgrammaticScroll = false
    private var onActiveScrollOffset: (CGFloat, Bool) -> Void = { _, _ in }
    private var isAdjustingLayout = false

    override func loadView() {
        scrollView.isPagingEnabled = true
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.showsVerticalScrollIndicator = false
        scrollView.alwaysBounceHorizontal = true
        scrollView.alwaysBounceVertical = false
        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.backgroundColor = .clear
        scrollView.delegate = self
        view = scrollView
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
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        layoutPages()
    }

    private func layoutPages() {
        let size = scrollView.bounds.size
        guard size.width > 0, size.height > 0 else { return }
        isAdjustingLayout = true
        defer { isAdjustingLayout = false }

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
    }
}
