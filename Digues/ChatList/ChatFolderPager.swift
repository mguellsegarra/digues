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
    let mediaPreviewProvider: (ChatListItem) -> ChatListMediaPreview?
    var swipeResetToken = 0
    var interactionBridge: ChatListInteractionBridge?
    @Binding var selection: Set<String>
    let pager: ChatFolderPagerState
    let actionsForTab: (ChatFolderTabId) -> ChatListRowActions
    let onActiveScrollOffset: (CGFloat, Bool) -> Void

    func makeUIViewController(context: Context) -> ChatFolderPagerController {
        let controller = ChatFolderPagerController()
        interactionBridge?.pager = controller
        return controller
    }

    func updateUIViewController(_ controller: ChatFolderPagerController, context: Context) {
        interactionBridge?.pager = controller
        controller.update(
            tabs: tabs,
            rowsForTab: rowsForTab,
            showsSearchBand: showsSearchBand,
            extraTopBandHeight: extraTopBandHeight,
            archiveHidden: archiveHidden,
            isEditing: isEditing,
            tagsProvider: tagsProvider,
            mediaPreviewProvider: mediaPreviewProvider,
            swipeResetToken: swipeResetToken,
            selection: selection,
            onSelectionChange: { selection = $0 },
            pager: pager,
            environment: context.environment,
            actionsForTab: actionsForTab,
            onActiveScrollOffset: onActiveScrollOffset
        )
    }

    static func dismantleUIViewController(_ controller: ChatFolderPagerController, coordinator: ()) {
        controller.resetSwipeActions()
    }
}

final class ChatFolderPagerController: UIViewController, UIScrollViewDelegate, UIGestureRecognizerDelegate {
    private let headerBackgroundView = UIView()
    private let edgeEffectView = HeaderEdgeEffectView()
    private let scrollView = UIScrollView()
    private var pagerPan: FolderPagerPanGestureRecognizer!
    private var tabs: [ChatFolderTabId] = []
    private var pages: [ChatFolderTabId: ChatListCollectionController] = [:]
    private var scrollOffsets: [ChatFolderTabId: CGFloat] = [:]
    private var theme = DiguesTheme.classic
    private var showsSearchBand = false
    var displayMode: HomeDisplayMode = .classic
    var topContentInset: CGFloat = 0
    var bottomContentInset: CGFloat = 0
    private weak var pager: ChatFolderPagerState?
    private var lastProgrammaticSelection = -1
    private var currentTab: ChatFolderTabId = .allChats
    private var isInteractiveDragging = false
    private var panStartOffsetX: CGFloat = 0
    private var panStartIndex = 0
    private var settleLink: CADisplayLink?
    private var settleStartTime: CFTimeInterval = 0
    private var settleStartX: CGFloat = 0
    private var settleTargetX: CGFloat = 0
    private var settleInitialVelocity: CGFloat = 0
    private var onActiveScrollOffset: (CGFloat, Bool) -> Void = { _, _ in }
    private var isAdjustingLayout = false
    private var lastSwipeResetToken = 0

    private static let springOmega: CGFloat = 2 * .pi / 0.34

    var activeHasSwipedRow: Bool { pages[pager?.selectedTab ?? currentTab]?.hasSwipedRow ?? false }
    var activeHasPeekMenu: Bool { pages[pager?.selectedTab ?? currentTab]?.hasActivePeekMenu ?? false }
    var activeIsPulledDown: Bool { pages[pager?.selectedTab ?? currentTab]?.isPulledDown ?? false }

    func resetSwipeActions() {
        for page in pages.values {
            page.resetSwipeActions()
        }
    }

    deinit {
        MainActor.assumeIsolated {
            settleLink?.invalidate()
        }
    }

    override func loadView() {
        let container = UIView()
        container.backgroundColor = .clear

        headerBackgroundView.isUserInteractionEnabled = false
        container.addSubview(headerBackgroundView)

        scrollView.isPagingEnabled = false
        scrollView.isScrollEnabled = false
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.showsVerticalScrollIndicator = false
        scrollView.alwaysBounceHorizontal = false
        scrollView.alwaysBounceVertical = false
        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.topEdgeEffect.isHidden = true
        scrollView.backgroundColor = .clear
        scrollView.delegate = self
        scrollView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        container.addSubview(scrollView)
        container.addSubview(edgeEffectView)

        let pan = FolderPagerPanGestureRecognizer(target: self, action: #selector(handlePagerPan(_:)))
        pan.delegate = self
        pan.delaysTouchesBegan = false
        pan.cancelsTouchesInView = true
        pan.allowedDirections = { [weak self] startX, width in
            guard let self else { return [] }
            let activeTab = self.pager?.selectedTab ?? self.currentTab
            guard let currentIndex = self.tabs.firstIndex(of: activeTab) else { return [] }
            let activePage = self.pages[activeTab]
            return Self.allowedDirections(
                startX: startX,
                containerWidth: width,
                currentPage: currentIndex,
                pageCount: self.tabs.count,
                hasSwipedRow: activePage?.hasSwipedRow ?? false,
                isPulledDown: (activePage?.currentScrollOffset ?? 0) < -1
            )
        }
        container.addGestureRecognizer(pan)
        pagerPan = pan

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
        mediaPreviewProvider: @escaping (ChatListItem) -> ChatListMediaPreview? = { _ in nil },
        swipeResetToken: Int = 0,
        selection: Set<String>,
        onSelectionChange: @escaping (Set<String>) -> Void,
        pager: ChatFolderPagerState,
        environment: EnvironmentValues,
        actionsForTab: (ChatFolderTabId) -> ChatListRowActions,
        onActiveScrollOffset: @escaping (CGFloat, Bool) -> Void
    ) {
        self.pager = pager
        self.theme = environment.diguesTheme
        self.showsSearchBand = showsSearchBand
        self.onActiveScrollOffset = onActiveScrollOffset
        pagerPan.isEnabled = !isEditing && newTabs.count > 1
        if swipeResetToken != lastSwipeResetToken {
            lastSwipeResetToken = swipeResetToken
            resetSwipeActions()
        }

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
            child.fillsHeaderAbovePinned = false
            child.displayMode = displayMode
            child.topContentInset = topContentInset
            child.bottomContentInset = bottomContentInset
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
                tagsProvider: tagsProvider,
                mediaPreviewProvider: mediaPreviewProvider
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
        if !isInteractiveDragging, settleLink == nil {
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
            pages[currentTab]?.resetSwipeActions()
            syncSiblingHeaders()
            currentTab = pager.selectedTab
        }
        let targetX = CGFloat(index) * scrollView.bounds.width
        if abs(scrollView.contentOffset.x - targetX) > 0.5 {
            if animated {
                startSpringSettle(to: targetX, initialVelocity: 0)
            } else {
                stopSpringSettle()
                scrollView.contentOffset.x = targetX
                pager.publishProgress(CGFloat(index), isInteractive: false)
                onActiveScrollOffset(pages[pager.selectedTab]?.currentScrollOffset ?? 0, false)
            }
        } else {
            stopSpringSettle()
            pager.publishProgress(CGFloat(index), isInteractive: false)
            onActiveScrollOffset(pages[pager.selectedTab]?.currentScrollOffset ?? 0, false)
        }
        updateHeaderBackground()
    }

    private func updateHeaderBackground() {
        if displayMode == .modern {
            headerBackgroundView.isHidden = true
            edgeEffectView.isHidden = true
            return
        }
        headerBackgroundView.isHidden = false
        edgeEffectView.isHidden = false
        guard isViewLoaded, !tabs.isEmpty else {
            headerBackgroundView.frame = .zero
            edgeEffectView.frame = .zero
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
        let color = Self.blendColor(
            UIColor(theme.chatList.background),
            with: UIColor(theme.chatList.pinnedBackground),
            fraction: header.pinnedFraction,
            traitCollection: traitCollection
        )
        headerBackgroundView.frame = CGRect(x: 0, y: 0, width: view.bounds.width, height: header.height)
        headerBackgroundView.backgroundColor = color
        // Rows passing under the bar and the folder tabs fade into the header colour, down to just below the tabs.
        let activeOffset = pages[pager?.selectedTab ?? currentTab]?.currentScrollOffset ?? 0
        let tabsBottom =
            view.safeAreaInsets.top + ChatFolderTabBar.top(scrollOffset: activeOffset) + ChatFolderTabBar.capsuleHeight
        let searchShown = HeaderEdgeEffectView.searchShown(scrollOffset: activeOffset, showsSearchBand: showsSearchBand)
        edgeEffectView.frame = CGRect(
            x: 0, y: 0, width: view.bounds.width,
            height: HeaderEdgeEffectView.height(controlsBottom: tabsBottom, searchShown: searchShown))
        edgeEffectView.backgroundColor = color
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

    struct PagingDirections: OptionSet {
        let rawValue: Int
        static let left = PagingDirections(rawValue: 1 << 0)
        static let right = PagingDirections(rawValue: 1 << 1)
    }

    static func edgeWidth(for containerWidth: CGFloat) -> CGFloat {
        min(max(containerWidth / 10, 24), 44)
    }

    /// Center horizontal drags switch folders (with rubber-banding at the ends); edge drags and swipes over an
    /// open row belong to row actions.
    static func allowedDirections(
        startX: CGFloat,
        containerWidth: CGFloat,
        currentPage: Int,
        pageCount: Int,
        hasSwipedRow: Bool,
        isPulledDown: Bool
    ) -> PagingDirections {
        guard pageCount > 1, containerWidth > 0, !hasSwipedRow, !isPulledDown else { return [] }
        let edge = edgeWidth(for: containerWidth)
        guard startX >= edge, startX <= containerWidth - edge else { return [] }
        return [.left, .right]
    }

    static func rubberBand(_ overscroll: CGFloat) -> CGFloat {
        let range: CGFloat = 600
        let coefficient: CGFloat = 0.4
        return (1 - 1 / ((overscroll * coefficient / range) + 1)) * range
    }

    static func targetPage(
        startIndex: Int,
        translationX: CGFloat,
        velocityX: CGFloat,
        width: CGFloat,
        pageCount: Int,
        cancelled: Bool
    ) -> Int {
        guard pageCount > 1, !cancelled else { return min(max(startIndex, 0), max(0, pageCount - 1)) }
        var step = 0
        if abs(velocityX) > 10 {
            if translationX < 0, velocityX < 0 {
                step = 1
            } else if translationX > 0, velocityX > 0 {
                step = -1
            }
        } else if abs(translationX) > width * 0.5 {
            step = translationX < 0 ? 1 : -1
        }
        return min(max(startIndex + step, 0), pageCount - 1)
    }

    @objc private func handlePagerPan(_ recognizer: FolderPagerPanGestureRecognizer) {
        let width = view.bounds.width
        guard width > 0, !tabs.isEmpty else { return }
        switch recognizer.state {
        case .began:
            isInteractiveDragging = true
            stopSpringSettle()
            panStartOffsetX = scrollView.contentOffset.x
            panStartIndex = min(max(Int((panStartOffsetX / width).rounded()), 0), tabs.count - 1)
            syncSiblingHeaders()
        case .changed:
            let maxX = CGFloat(max(0, tabs.count - 1)) * width
            let rawX = panStartOffsetX - recognizer.translation(in: view).x
            let offsetX: CGFloat
            if rawX < 0 {
                offsetX = -Self.rubberBand(-rawX)
            } else if rawX > maxX {
                offsetX = maxX + Self.rubberBand(rawX - maxX)
            } else {
                offsetX = rawX
            }
            scrollView.contentOffset.x = offsetX
        case .ended, .cancelled, .failed:
            isInteractiveDragging = false
            let translationX = recognizer.translation(in: view).x
            let velocityX = recognizer.velocity(in: view).x
            let targetIndex = Self.targetPage(
                startIndex: panStartIndex,
                translationX: translationX,
                velocityX: velocityX,
                width: width,
                pageCount: tabs.count,
                cancelled: recognizer.state != .ended
            )
            let targetX = CGFloat(targetIndex) * width
            if abs(scrollView.contentOffset.x - targetX) > 0.5, !UIAccessibility.isReduceMotionEnabled {
                let clampedVelocity = min(max(-velocityX, -3000), 3000)
                startSpringSettle(to: targetX, initialVelocity: clampedVelocity)
            } else {
                scrollView.contentOffset.x = targetX
                settleSelection()
            }
        default:
            break
        }
    }

    private func startSpringSettle(to targetX: CGFloat, initialVelocity: CGFloat) {
        stopSpringSettle()
        settleStartTime = 0
        settleStartX = scrollView.contentOffset.x
        settleTargetX = targetX
        settleInitialVelocity = initialVelocity
        let link = CADisplayLink(target: self, selector: #selector(stepSpringSettle(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        settleLink = link
        pager?.isSettling = true
    }

    private func stopSpringSettle() {
        settleLink?.invalidate()
        settleLink = nil
        pager?.isSettling = false
    }

    @objc private func stepSpringSettle(_ link: CADisplayLink) {
        let now = link.targetTimestamp
        if settleStartTime == 0 {
            settleStartTime = link.timestamp
        }
        let elapsed = CGFloat(max(0, now - settleStartTime))
        let omega = Self.springOmega
        let x0 = settleStartX - settleTargetX
        let v0 = settleInitialVelocity
        let decay = exp(-omega * elapsed)
        let displacement = (x0 + (v0 + omega * x0) * elapsed) * decay
        let velocity = (v0 - omega * (v0 + omega * x0) * elapsed) * decay

        if abs(displacement) < 0.35 && abs(velocity) < 5 || elapsed > 1.2 {
            stopSpringSettle()
            scrollView.contentOffset.x = settleTargetX
            settleSelection()
            return
        }
        scrollView.contentOffset.x = settleTargetX + displacement
    }

    // MARK: UIGestureRecognizerDelegate

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        false
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        gestureRecognizer === pagerPan
            && otherGestureRecognizer is UIPanGestureRecognizer
            && otherGestureRecognizer.view?.isDescendant(of: view) == true
    }

    // MARK: UIScrollViewDelegate

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard !isAdjustingLayout, scrollView.bounds.width > 0, !tabs.isEmpty, let pager else { return }
        let raw = scrollView.contentOffset.x / scrollView.bounds.width
        let clamped = min(max(raw, 0), CGFloat(tabs.count - 1))
        let interactive = isInteractiveDragging || settleLink != nil
        pager.publishProgress(clamped, isInteractive: interactive)
        updateHeaderBackground()
    }

    private func settleSelection() {
        guard scrollView.bounds.width > 0, !tabs.isEmpty, let pager else { return }
        let index = min(max(Int((scrollView.contentOffset.x / scrollView.bounds.width).rounded()), 0), tabs.count - 1)
        let tab = tabs[index]
        if tab != currentTab {
            pages[currentTab]?.resetSwipeActions()
        }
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

/// Custom horizontal pan recognizer that validates at 2pt in the center (ahead of row swipe actions) and fails
/// immediately at `touchesBegan` on screen edges or open rows so row actions open with zero lag.
private final class FolderPagerPanGestureRecognizer: UIPanGestureRecognizer {
    var allowedDirections: ((_ startX: CGFloat, _ width: CGFloat) -> ChatFolderPagerController.PagingDirections)?
    private var firstLocation: CGPoint = .zero
    private var currentDirections: ChatFolderPagerController.PagingDirections = []
    private var validated = false

    override func reset() {
        super.reset()
        validated = false
        currentDirections = []
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesBegan(touches, with: event)
        guard let view, let touch = touches.first else {
            state = .failed
            return
        }
        firstLocation = touch.location(in: view)
        let directions = allowedDirections?(firstLocation.x, view.bounds.width) ?? []
        if directions.isEmpty {
            state = .failed
        } else {
            currentDirections = directions
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let view, let touch = touches.first else { return }
        let location = touch.location(in: view)
        let dx = location.x - firstLocation.x
        let dy = location.y - firstLocation.y
        let absX = abs(dx)
        let absY = abs(dy)

        var fireBegan = false
        if !validated {
            if absX > 2, dx < 0, !currentDirections.contains(.left) {
                state = .failed
                return
            }
            if absX > 2, dx > 0, !currentDirections.contains(.right) {
                state = .failed
                return
            }
            let total = hypot(absX, absY)
            if total > 10 {
                if absX >= absY {
                    validated = true
                    fireBegan = true
                } else {
                    state = .failed
                    return
                }
            } else if absY > 2, absY > absX * 2 {
                state = .failed
                return
            } else if absX > 2, absX > absY * 2 {
                validated = true
                fireBegan = true
            }
        }

        if validated {
            super.touchesMoved(touches, with: event)
            if fireBegan, state == .possible {
                state = .began
            }
        }
    }
}
