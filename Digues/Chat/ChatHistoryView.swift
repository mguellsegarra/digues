import Chatmail
import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass
import os

/// Chat history as an inverted list: offset 0 is the newest message, so entering a chat, short
/// histories and incoming messages all stay pinned to the composer without scroll fix-ups.
/// UIKit because SwiftUI can't keep the anchor when older pages are added.
struct ChatHistoryView: UIViewControllerRepresentable {
    let items: [HistoryItem]
    /// Bars the history scrolls under: nav bar on top, composer (and keyboard) at the bottom.
    let topInset: CGFloat
    let bottomInset: CGFloat
    /// Horizontal safe area insets (e.g. a vertical status bar strip); wallpaper stays edge to edge.
    var leadingInset: CGFloat = 0
    var trailingInset: CGFloat = 0
    let actions: ChatActions
    /// Set to a message id to scroll to it; the view resets it to nil when done.
    @Binding var jumpTarget: Int?
    /// The items stop short of the newest message (a jump into older history).
    var hasNewer = false
    var hasOlder = false
    var unreadBoundary: Int?
    /// Incremented when the user sends a new message so the list scrolls back to the newest end.
    var scrollToNewestRevision = 0
    var searchQuery: String?
    var matchedIds: Set<Int> = []
    struct SearchJump {
        let id: Int
        let towardOlder: Bool
    }
    var searchJump: SearchJump?
    var showsSearchList = false
    var keepsSearchPosition = false
    /// A user scroll ended at the items' newest end.
    var onReachEnd: () -> Void = {}
    /// The scroll-to-newest button was tapped.
    var onShowNewest: () -> Void = {}
    /// A user scroll came within three screens of the loaded page's older (true) or newer (false) end, with the message
    /// ids on screen, which a trim must keep.
    var onReachPageEdge: (_ older: Bool, _ visible: Set<Int>) -> Void = { _, _ in }
    @AppStorage(MediaPreferences.largeEmoji) private var showsLargeEmoji = true
    @AppStorage(PastedLinkCleaner.receivedKey) private var cleansReceivedLinks = false
    var messageAppearance = MessageAppearanceStore.shared.appearance
    var mentions = MentionRoster()
    var botSenderIds: Set<Int> = []
    /// Room held under the composer beyond the home indicator: the sticker panel's, which the keyboard guide misses.
    var keyboardRoom: CGFloat = 0
    var saveLinks: [Int: MessageSaveLink] = [:]
    var selectedIds: Set<Int>?
    var onToggleSelection: ([Int]) -> Void = { _ in }
    var onSetSelection: ([Int], Bool) -> Void = { _, _ in }

    func makeUIViewController(context: Context) -> ChatHistoryViewController { ChatHistoryViewController() }

    static func dismantleUIViewController(_ controller: ChatHistoryViewController, coordinator: Void) {
        controller.cancelNewestScroll()
        controller.cancelPremeasure()
        controller.cancelPrefetch()
        controller.removeMessageMenu()
    }

    func updateUIViewController(_ controller: ChatHistoryViewController, context: Context) {
        controller.setHistoryHidden(showsSearchList)
        controller.actions = actions
        controller.theme = context.environment.diguesTheme
        controller.showsLargeEmoji = showsLargeEmoji
        controller.animatedEmojiRevision = StickerLibrary.shared.animatedEmojiRevision
        controller.cleansReceivedLinks = cleansReceivedLinks
        controller.filterRevision = TrackingFilterStore.shared.revision
        controller.messageAppearance = messageAppearance
        controller.mentions = mentions
        controller.botSenderIds = botSenderIds
        controller.keyboardRoom = keyboardRoom
        controller.appOpenURL = context.environment.openURL
        controller.onReachEnd = onReachEnd
        controller.onShowNewest = onShowNewest
        controller.onReachPageEdge = onReachPageEdge
        controller.hasOlder = hasOlder
        controller.onToggleSelection = onToggleSelection
        controller.onSetSelection = onSetSelection
        controller.setSelection(selectedIds, animated: !context.environment.accessibilityReduceMotion)
        let animatesInsets =
            context.transaction.keyboardRoom
            || (context.transaction.animation != nil && !context.transaction.disablesAnimations)
        if animatesInsets {
            if let curve = context.transaction.historyInsetCurve {
                // Keep composer and panel inset transitions on the same additive render-server Core Animation engine
                // as the system keyboard, so a keyboard transition arriving mid-flight composes cleanly.
                curve.animate {
                    controller.setInsets(
                        top: topInset, bottom: bottomInset, leading: leadingInset, trailing: trailingInset,
                        keepPosition: keepsSearchPosition)
                }
            } else {
                // Bridge other SwiftUI inset transitions directly to UIKit so they match the caller's exact curve.
                context.animate {
                    controller.setInsets(
                        top: topInset, bottom: bottomInset, leading: leadingInset, trailing: trailingInset,
                        keepPosition: keepsSearchPosition)
                }
            }
        } else {
            controller.setInsets(
                top: topInset, bottom: bottomInset, leading: leadingInset, trailing: trailingInset,
                keepPosition: keepsSearchPosition)
        }
        controller.apply(
            items, saveLinks: saveLinks, hasNewer: hasNewer, unreadBoundary: unreadBoundary,
            scrollToNewestRevision: scrollToNewestRevision,
            searchQuery: searchQuery, matchedIds: matchedIds,
            searchJump: context.environment.accessibilityReduceMotion ? nil : searchJump,
            jumpTarget: $jumpTarget)
    }
}

final class ChatHistoryViewController: UIViewController, UICollectionViewDelegateFlowLayout,
    UICollectionViewDataSourcePrefetching, UIGestureRecognizerDelegate
{
    private struct RowGeometry: Equatable {
        let width: CGFloat
        let scale: CGFloat
        let regularWidth: Bool
        /// Rows are measured off-screen, so the text size goes into the measurement and its cache key.
        let dynamicTypeSize: DynamicTypeSize

        /// `textSize`: the app's own message text size, which replaces the system's.
        @MainActor init(_ list: UICollectionView, horizontalInsets: UIEdgeInsets, textSize: DynamicTypeSize?) {
            width = max(1, list.bounds.width - horizontalInsets.left - horizontalInsets.right)
            scale = max(1, list.traitCollection.displayScale)
            regularWidth = list.traitCollection.horizontalSizeClass == .regular
            dynamicTypeSize = textSize ?? DynamicTypeSize(list.traitCollection.preferredContentSizeCategory) ?? .large
        }
    }

    private struct RowPresentationKey: Equatable {
        /// The theme's only effect on a row's height; its colours never change one.
        let hasWallpaper: Bool
        let appearance: MessageAppearance
        let showsLargeEmoji: Bool
        let animatedEmojiRevision: Int
        let cleansReceivedLinks: Bool
        let filterRevision: Int
        let linksCommands: Bool
        let mentions: MentionRoster?
    }

    private final class CachedRowHeight {
        let item: HistoryItem
        let geometry: RowGeometry
        let presentation: RowPresentationKey
        let height: CGFloat

        init(item: HistoryItem, geometry: RowGeometry, presentation: RowPresentationKey, height: CGFloat) {
            self.item = item
            self.geometry = geometry
            self.presentation = presentation
            self.height = height
        }
    }

    /// Cross-open row height cache keyed by profile and item id, validated by geometry and presentation state.
    private static let sharedHeightCache: NSCache<NSString, CachedRowHeight> = {
        let cache = NSCache<NSString, CachedRowHeight>()
        cache.countLimit = 800
        return cache
    }()

    static func clearHeightCache() { sharedHeightCache.removeAllObjects() }

    private var collectionView: HistoryCollectionView!
    private var orderedIds: [String] = []
    private var rowHeights: [String: CGFloat] = [:]
    /// Counts synchronous `systemLayoutSizeFitting` passes (used by tests to verify cross-open height cache hits).
    private(set) var sizingMeasurements = 0
    private var measuredGeometry: RowGeometry?
    private var sizingView: (UIView & UIContentView)?
    private var readingAnchor: (id: String, displacement: CGFloat)?
    /// The row kept under the bar from opening until the reader scrolls: the separator, or the first row when all is unread.
    private var unreadOpening: String?
    /// The boundary can arrive a load after the first frame (cold launch from a notification); it opens once.
    private var openedAtUnread = false
    private var readerScrolled = false
    private var newestScroll: (link: CADisplayLink, start: CFTimeInterval, distance: CGFloat)?
    private var scrollingToNewest: Bool { newestScroll != nil }
    private var hasNewer = false
    private var searchQuery: String?
    private var matchedIds: Set<Int> = []
    private var flashAfterScroll: String?
    private var centeredSearchRow: String?
    /// The button was tapped on a page that stops short: pin to the newest once it arrives.
    private var returningToNewest = false
    private var lastScrollToNewestRevision = 0
    var onReachEnd: () -> Void = {}
    var onShowNewest: () -> Void = {}
    var onReachPageEdge: (_ older: Bool, _ visible: Set<Int>) -> Void = { _, _ in }
    var hasOlder = false
    /// The page ends asked for in this drag, so a failed load isn't asked again on every scroll step.
    private var requestedEdges: (older: String?, newer: String?)
    /// A page that arrived while the reader is away from the newest end waits until its rows are measured a few per
    /// frame: measuring a whole page in one pass stalls the scroll for several frames.
    private var premeasure: (link: CADisplayLink, pending: [HistoryItem], apply: () -> Void)?
    private static let rowsMeasuredInline = 12
    /// Minimum row count before the first apply defers older off-screen rows to `measureLater`.
    private static let initialDeferredThreshold = 24
    /// Fallback newest slice when the first apply runs before the collection has its final width.
    private static let initialFallbackRows = 32
    /// Rows kept above an unread or jump anchor on the first apply before deferring older rows.
    private static let initialAnchorContext = 16
    /// What each row measured ahead of its page was measured with, to drop the height if the row changes meanwhile.
    private var premeasured: [String: HistoryItem] = [:]
    var onToggleSelection: ([Int]) -> Void = { _ in }
    var onSetSelection: ([Int], Bool) -> Void = { _, _ in }
    private var selectedIds: Set<Int>?
    private var dragSelectValue: Bool?
    private var dragVisitedRows: Set<String> = []
    private var dataSource: UICollectionViewDiffableDataSource<Int, String>!
    private var itemsById: [String: HistoryItem] = [:]
    var actions = ChatActions()
    /// RootView's handler: Delta Chat invites, fingerprints and mailto go to the app, not Safari or Mail.
    var appOpenURL: OpenURLAction?
    var theme = DiguesTheme.classic {
        didSet {
            guard theme != oldValue else { return }
            refreshPresentation = true
            // Media without a bubble (solid wallpaper) has other insets; every other theme difference is a colour.
            if theme.wallpaper.hasWallpaper != oldValue.wallpaper.hasWallpaper { refreshHeights = true }
        }
    }
    /// A new text size or corner radius redraws and re-measures every row on the next `apply`.
    var messageAppearance = MessageAppearance() {
        didSet {
            if messageAppearance != oldValue { refreshLayout() }
        }
    }
    var showsLargeEmoji = true {
        didSet { if showsLargeEmoji != oldValue { refreshLayout() } }
    }
    /// Single-emoji rows drawn as stickers change size.
    var animatedEmojiRevision = 0 {
        didSet { if animatedEmojiRevision != oldValue { refreshLayout() } }
    }
    /// Cleaned received text changes the rows' text and height.
    var cleansReceivedLinks = false {
        didSet { if cleansReceivedLinks != oldValue { refreshLayout() } }
    }
    var filterRevision = 0 {
        didSet { if filterRevision != oldValue { refreshLayout() } }
    }
    var mentions = MentionRoster() {
        didSet { if mentions != oldValue { mentionsChanged = true } }
    }
    var botSenderIds: Set<Int> = [] {
        didSet { if botSenderIds != oldValue { botSenderIdsChanged = true } }
    }
    var keyboardRoom: CGFloat = 0
    /// Every row redraws on the next `apply`; with `refreshHeights`, every row is measured again too.
    private var refreshPresentation = false
    private var refreshHeights = false
    private func refreshLayout() {
        refreshPresentation = true
        refreshHeights = true
    }
    private var mentionsChanged = false
    private var botSenderIdsChanged = false
    private var previousBotSenderIds: Set<Int> = []
    private var displayedGeometry: RowGeometry?
    private let newest = UIButton(type: .system)
    /// Takes the show/hide scale instead of the glass button: a transform on the button itself fights its press effect,
    /// which then swells over the screen and the tap ends outside it.
    private let newestHost = UIView()
    private var newestBottom: NSLayoutConstraint!
    private var newestTrailing: NSLayoutConstraint!
    private var showsNewest = false
    private var generation = 0
    private let press = ContextGesture()
    private weak var pressedBubbleCell: HistoryMessageCell?
    private let swipe = ReplySwipeRecognizer()
    /// A tap anywhere in the history closes the keyboard; it never takes the touch from buttons, links or bubbles.
    private let dismissTap = UITapGestureRecognizer()
    /// Double-tapping a message bubble toggles the quick like reaction.
    private let doubleTap = UITapGestureRecognizer()
    /// Supplies the configured quick reaction (nil when disabled); overridable in tests to stay isolated from UserDefaults.
    var quickReactionProvider: () -> String? = { ReactionUsage.quickReaction() }
    /// In selection mode, tapping anywhere on a message row toggles its selection.
    private let selectionTap = UITapGestureRecognizer()
    /// In selection mode, dragging vertically along the leading circle column selects or deselects rows in one sweep.
    private let selectionDrag = UIPanGestureRecognizer()
    private weak var swipeCell: HistoryMessageCell?
    private var swipeMessage: ChatMessage?
    private var replyBadge: HistoryReplyBadge?
    private var replyBadgeHost: UIView?
    private var crossedThreshold = false
    private weak var menu: HistoryMessageMenu?
    private var pressedBubbleSnapshot: (messageId: Int, rect: CGRect, image: UIImage)?
    private var didInitialApply = false
    /// Media time the last sent bubble lands; until then a composer resize moves the rows with the flight.
    private var sendLandsAt: CFTimeInterval = 0
    /// Each motion gets its own key, so a newer one adds to a running flight instead of cutting it short.
    private var motionCount = 0
    /// The day pill pinned under the navigation bar while that day's in-list pill is scrolled above it.
    private var stickyDate: (UIView & UIContentView)?
    private var stickyDay: (id: String, theme: DiguesTheme, width: CGFloat, appearance: MessageAppearance)?
    /// Cached indices of `.day` rows in `orderedIds` (oldest first), so `updateStickyDate` avoids scanning every row.
    private var dayItemIndices: [(index: Int, id: String, date: Date)] = []
    /// Bounded sequential prefetch queue for upcoming media rows.
    private var prefetchQueue: [String] = []
    private var prefetchWorker: Task<Void, Never>?
    private var navigationInset: CGFloat = 0
    private var horizontalInsets = UIEdgeInsets.zero
    private var deceleratingAfterDrag = false
    private var lastScrollAt: CFTimeInterval = 0
    /// Test hook to simulate active touch/drag/deceleration without synthetic UIEvent streams.
    var isUserInteractingOverride: (() -> Bool)?
    private var isUserInteracting: Bool {
        isUserInteractingOverride?() ?? (collectionView.isTracking || collectionView.isDragging || collectionView.isDecelerating)
    }
    private var stickyFlashTimer: Timer?
    /// Subtle two-band progressive blur over the status bar and nav buttons.
    private let topEdgeBackdrop = SubtleTopBlurView()
    private static let flip = CGAffineTransform(scaleX: 1, y: -1)
    private static let gap: CGFloat = 8
    /// The last row supplies the rest of the gap above the composer through its cluster and paint insets.
    private static let bottomGap: CGFloat = 11
    /// Overscan above the top edge so opening the keyboard or sticker panel never unmounts outgoing top rows at t = 0.
    private static let topOverscan: CGFloat = 420

    private func collectionFrame(for bounds: CGRect) -> CGRect {
        CGRect(x: bounds.minX, y: bounds.minY - Self.topOverscan, width: bounds.width, height: bounds.height + Self.topOverscan)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.clipsToBounds = true
        // A new text size changes RowGeometry; the next layout pass re-measures every row.
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (controller: Self, _) in
            controller.view.setNeedsLayout()
        }
        let layout = UICollectionViewFlowLayout()
        layout.minimumLineSpacing = 0
        layout.minimumInteritemSpacing = 0
        layout.sectionInsetReference = .fromContentInset
        collectionView = HistoryCollectionView(frame: collectionFrame(for: view.bounds), collectionViewLayout: layout)
        collectionView.backgroundColor = .clear
        collectionView.keyboardDismissMode = .interactive
        // A short chat must still take a drag down, or it can't close the keyboard or the sticker panel.
        collectionView.alwaysBounceVertical = true
        collectionView.contentInsetAdjustmentBehavior = .never
        // setInsets already counts the bars; the system would add the safe area on top and float the indicator.
        collectionView.automaticallyAdjustsScrollIndicatorInsets = false
        collectionView.transform = Self.flip
        // System scroll-edge blur doesn't understand the flipped list and fogs the whole history.
        collectionView.topEdgeEffect.isHidden = true
        collectionView.bottomEdgeEffect.isHidden = true
        view.addSubview(collectionView)

        topEdgeBackdrop.isHidden = true
        topEdgeBackdrop.accessibilityIdentifier = "history.topEdgeBackdrop"
        view.addSubview(topEdgeBackdrop)

        collectionView.willScrollForAccessibility = { [weak self] in self?.releaseUnreadOpening() }
        collectionView.didScrollForAccessibility = { [weak self] in self?.requestPageEdge(userScroll: true) }
        collectionView.didLayout = { [weak self] in
            self?.restoreAnchor()
            self?.updateStickyDate()
            self?.updateTopEdgeBackdrop()
        }
        collectionView.delegate = self
        collectionView.prefetchDataSource = self
        swipe.addTarget(self, action: #selector(dragReply))
        swipe.delegate = self
        swipe.maximumNumberOfTouches = 1
        collectionView.addGestureRecognizer(swipe)
        collectionView.panGestureRecognizer.require(toFail: swipe)
        configurePressGesture()
        collectionView.addGestureRecognizer(press)
        dismissTap.addTarget(self, action: #selector(tapHistory))
        dismissTap.cancelsTouchesInView = false
        dismissTap.delegate = self
        collectionView.addGestureRecognizer(dismissTap)
        doubleTap.addTarget(self, action: #selector(doubleTapBubble))
        doubleTap.numberOfTapsRequired = 2
        doubleTap.cancelsTouchesInView = false
        doubleTap.delegate = self
        collectionView.addGestureRecognizer(doubleTap)
        dismissTap.require(toFail: doubleTap)
        selectionTap.addTarget(self, action: #selector(tapSelectRow))
        selectionTap.cancelsTouchesInView = true
        selectionTap.delegate = self
        collectionView.addGestureRecognizer(selectionTap)
        selectionDrag.addTarget(self, action: #selector(dragSelectRows))
        selectionDrag.maximumNumberOfTouches = 1
        selectionDrag.delegate = self
        collectionView.addGestureRecognizer(selectionDrag)
        collectionView.panGestureRecognizer.require(toFail: selectionDrag)
        configureNewestButton()

        let cell = UICollectionView.CellRegistration<HistoryMessageCell, String> { [weak self] cell, _, id in
            guard let self, let item = itemsById[id] else { return }
            // Never inherit an active keyboard or SwiftUI animation when configuring a newly dequeued cell.
            UIView.performWithoutAnimation {
                // A reconfigure of the same row (it was just marked seen) keeps its entrance running.
                if cell.item?.id != id { cell.endEntrance() }
                cell.item = item
                SendFlight.configure(cell, id: id)
                MediaFlight.configure(cell, id: id)
                actions.stickerFlight.configure(cell, id: id)
                let geometry = RowGeometry(
                    collectionView, horizontalInsets: horizontalInsets, textSize: messageAppearance.textSize)
                cell.contentConfiguration = makeRowConfiguration(
                    for: item, geometry: geometry, entrance: cell.entrance, measurement: nil)
                cell.backgroundConfiguration = .clear()
                cell.contentView.alpha = 1
                if cell !== swipeCell { cell.contentView.transform = Self.flip }
                cell.setSelection(
                    active: selectedIds != nil, selected: isItemSelected(item), theme: theme, animated: false)
            }
        }
        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { view, indexPath, id in
            view.dequeueConfiguredReusableCell(using: cell, for: indexPath, item: id)
        }
    }

    static func linksCommands(for item: HistoryItem, botSenderIds: Set<Int>) -> Bool {
        guard !botSenderIds.isEmpty, case .message(let message, _, _, _, _, _, _, _, _) = item else { return false }
        return botSenderIds.contains(message.fromId) || message.isOutgoing
    }

    static func itemContainsMentionCandidate(_ item: HistoryItem) -> Bool {
        if case .message(let message, _, _, _, _, _, _, _, _) = item { return message.text.contains("@") }
        return false
    }

    static func itemContainsCommandCandidate(_ item: HistoryItem) -> Bool {
        if case .message(let message, _, _, _, _, _, _, _, _) = item { return message.text.contains("/") }
        return false
    }

    private func presentationKey(for item: HistoryItem) -> RowPresentationKey {
        RowPresentationKey(
            hasWallpaper: theme.wallpaper.hasWallpaper,
            appearance: messageAppearance,
            showsLargeEmoji: showsLargeEmoji,
            animatedEmojiRevision: animatedEmojiRevision,
            cleansReceivedLinks: cleansReceivedLinks,
            filterRevision: filterRevision,
            linksCommands: Self.linksCommands(for: item, botSenderIds: botSenderIds) && Self.itemContainsCommandCandidate(item),
            mentions: Self.itemContainsMentionCandidate(item) ? mentions : nil)
    }

    private func cacheKey(for itemId: String) -> NSString? {
        actions.accountId > 0 ? "\(actions.accountId):\(itemId)" as NSString : nil
    }

    /// Excludes rows whose height depends on external mutable stores (link previews, webxdc/polls/packs, vCards,
    /// calls, or media without dimensions) so cross-open caching never reintroduces a frame-1 layout shift.
    private static func canCacheHeight(for item: HistoryItem) -> Bool {
        guard case .message(let message, _, _, _, _, _, _, _, _) = item else { return true }
        switch message.viewType {
        case "Webxdc", "Vcard", "Call":
            return false
        case "Image", "Video", "Gif", "Sticker":
            return message.dimensionsWidth > 0 && message.dimensionsHeight > 0
        case "File":
            return message.file?.lowercased().hasSuffix(".vcf") != true
        case "Text":
            return MessageLinks.firstWebURL(in: message.text) == nil
        default:
            return true
        }
    }

    private func cachedSharedHeight(for item: HistoryItem, geometry: RowGeometry) -> CGFloat? {
        guard Self.canCacheHeight(for: item), let key = cacheKey(for: item.id),
            let cached = Self.sharedHeightCache.object(forKey: key),
            cached.geometry == geometry, cached.presentation == presentationKey(for: item), cached.item.matches(item)
        else { return nil }
        return cached.height
    }

    func setHistoryHidden(_ hidden: Bool) {
        loadViewIfNeeded()
        view.accessibilityElementsHidden = hidden
        view.isHidden = hidden
        view.isUserInteractionEnabled = !hidden
        // Keep the scroll anchor in the collection while the results list owns the screen.
        if hidden {
            cancelNewestScroll()
            cancelPremeasure()
            if collectionView.superview != nil { collectionView.removeFromSuperview() }
        } else if collectionView.superview == nil {
            applyCollectionGeometry(for: view.bounds)
            view.insertSubview(collectionView, at: 0)
        }
    }

    /// Flipped collection view: size and center keep `contentOffset` intact when `viewDidLayoutSubviews` runs.
    private func applyCollectionGeometry(for bounds: CGRect) {
        let target = collectionFrame(for: bounds)
        let targetCenter = CGPoint(x: target.midX, y: target.midY)
        guard collectionView.bounds.size != target.size || collectionView.center != targetCenter else { return }
        UIView.performWithoutAnimation {
            collectionView.bounds.size = target.size
            collectionView.center = targetCenter
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        var preResizeAnchor: (id: String, displacement: CGFloat)?
        if collectionView.superview != nil {
            if collectionView.bounds.width != view.bounds.width, dataSource != nil, !isAtNewest, unreadOpening == nil,
                centeredSearchRow == nil, !scrollingToNewest, readingAnchor == nil
            {
                preResizeAnchor = visibleAnchor()
            }
            applyCollectionGeometry(for: view.bounds)
        }
        if showsNewest { positionNewestButton() }
        updateTopEdgeBackdrop()
        relayoutForGeometryChangeIfNeeded(preResizeAnchor: preResizeAnchor)
    }

    /// Height of the subtle top progressive blur: covers the status bar and nav buttons without extending below them.
    nonisolated static func topEdgeHeight(navigationInset: CGFloat, safeAreaTop: CGFloat) -> CGFloat {
        guard navigationInset > 0 else { return 0 }
        let navBarBottom = (safeAreaTop > 0 ? safeAreaTop : 20) + 42
        return min(navigationInset, navBarBottom)
    }

    /// Distance in points that older history content extends above `topInset` (behind the navigation header).
    nonisolated static func topEdgeOverflow(
        contentHeight: CGFloat, contentOffsetY: CGFloat, viewHeight: CGFloat, topInset: CGFloat
    ) -> CGFloat {
        guard viewHeight > 0, topInset > 0 else { return 0 }
        return max(0, contentHeight - (contentOffsetY + viewHeight - topInset))
    }

    private func updateTopEdgeBackdrop() {
        let safeTop = view.window?.safeAreaInsets.top ?? view.safeAreaInsets.top
        let height = Self.topEdgeHeight(navigationInset: navigationInset, safeAreaTop: safeTop)
        guard height > 0, view.bounds.height > 0 else {
            topEdgeBackdrop.isHidden = true
            return
        }
        let targetFrame = CGRect(x: 0, y: 0, width: view.bounds.width, height: height)
        if topEdgeBackdrop.frame != targetFrame {
            topEdgeBackdrop.frame = targetFrame
        }
        topEdgeBackdrop.safeAreaTop = safeTop > 0 ? safeTop : 20
        let overflow = Self.topEdgeOverflow(
            contentHeight: collectionView.contentSize.height,
            contentOffsetY: collectionView.contentOffset.y,
            viewHeight: view.bounds.height,
            topInset: height
        )
        let intensity = min(1, overflow / 28)
        topEdgeBackdrop.isHidden = intensity <= 0.001
        topEdgeBackdrop.alpha = intensity
    }

    @discardableResult
    private func relayoutForGeometryChangeIfNeeded(preResizeAnchor: (id: String, displacement: CGFloat)? = nil) -> Bool {
        guard dataSource != nil, collectionView.bounds.width > horizontalInsets.left + horizontalInsets.right else {
            return false
        }
        let geometry = RowGeometry(
            collectionView, horizontalInsets: horizontalInsets, textSize: messageAppearance.textSize)
        let previous = displayedGeometry ?? measuredGeometry
        displayedGeometry = geometry
        guard let previous, previous != geometry else { return false }
        let pinned = unreadOpening == nil && centeredSearchRow == nil && isAtNewest
        let localAnchor =
            (!pinned && unreadOpening == nil && centeredSearchRow == nil && !scrollingToNewest && readingAnchor == nil)
            ? (preResizeAnchor ?? visibleAnchor()) : nil
        if let localAnchor { readingAnchor = localAnchor }
        var snapshot = dataSource.snapshot()
        snapshot.reconfigureItems(snapshot.itemIdentifiers)
        UIView.performWithoutAnimation {
            collectionView.collectionViewLayout.invalidateLayout()
            dataSource.apply(snapshot, animatingDifferences: false)
            collectionView.layoutIfNeeded()
            if let key = centeredSearchRow, !collectionView.isTracking,
                let index = dataSource.indexPath(for: key), let offset = centeredOffset(at: index)
            {
                collectionView.contentOffset.y = offset
            } else if pinned {
                scrollToNewest()
            } else {
                restoreAnchor()
            }
        }
        if localAnchor != nil { readingAnchor = nil }
        return true
    }

    // Measure new or edited rows at their actual width. Estimates in an inverted list can move the
    // viewport a second time after UIKit commits an insertion or centres a distant quote.
    func collectionView(
        _ collectionView: UICollectionView, layout collectionViewLayout: UICollectionViewLayout,
        sizeForItemAt indexPath: IndexPath
    ) -> CGSize {
        let geometry = RowGeometry(
            collectionView, horizontalInsets: horizontalInsets, textSize: messageAppearance.textSize)
        let width = geometry.width
        if measuredGeometry != geometry {
            rowHeights.removeAll()
            measuredGeometry = geometry
        }
        guard orderedIds.indices.contains(indexPath.item), let item = itemsById[orderedIds[indexPath.item]] else {
            return CGSize(width: width, height: 1)
        }
        return CGSize(width: width, height: height(of: item, geometry: geometry))
    }

    /// One builder for both live cells and off-screen height measurement so environments can't drift and trigger
    /// spurious `updateHeight` bounces.
    private func makeRowConfiguration(
        for item: HistoryItem, geometry: RowGeometry, entrance: RowEntrance?, measurement: HistoryRowMeasurement?
    ) -> UIContentConfiguration {
        let query = item.messageIds.contains(where: matchedIds.contains) ? searchQuery ?? "" : ""
        let rowLinksCommands = Self.linksCommands(for: item, botSenderIds: botSenderIds)
        let id = item.id
        return UIHostingConfiguration {
            Group {
                if let measurement {
                    measurement {
                        HistoryRow(item: item, width: geometry.width, regularWidth: geometry.regularWidth)
                            .environment(\.displayScale, geometry.scale)
                            .environment(\.dynamicTypeSize, geometry.dynamicTypeSize)
                    }
                } else {
                    HistoryRow(item: item, width: geometry.width, regularWidth: geometry.regularWidth)
                        .fixedSize(horizontal: false, vertical: true)
                        .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { [weak self] height in
                            self?.updateHeight(height, for: id, geometry: geometry)
                        }
                        .environment(entrance)
                        .environment(
                            \.openURL,
                            OpenURLAction { [weak self] url in
                                self?.open(url)
                                return .handled
                            })
                }
            }
            .environment(\.historyRowId, id)
            .environment(\.historySearchQuery, query)
            .environment(\.historyMentions, mentions)
            .environment(\.historyLinksCommands, rowLinksCommands)
            .environment(\.chatActions, actions)
            .environment(\.diguesTheme, theme)
            .messageAppearance(messageAppearance)
        }.margins(.all, 0).minSize(width: 0, height: 0)
    }

    private func height(of item: HistoryItem, geometry: RowGeometry) -> CGFloat {
        if let height = rowHeights[item.id] { return height }
        // Date rows have a fixed outer frame, regardless of the label or content size category.
        if case .day = item { return DiguesMetrics.Pills.dateRowHeight }
        if case .unread = item { return UnreadSeparator.rowHeight }
        if let cachedHeight = cachedSharedHeight(for: item, geometry: geometry) {
            rowHeights[item.id] = cachedHeight
            return cachedHeight
        }
        let width = geometry.width
        let measurement = HistoryRowMeasurement(width: width)
        let config = makeRowConfiguration(for: item, geometry: geometry, entrance: nil, measurement: measurement)
        if let sizingView {
            sizingView.configuration = config
        } else {
            sizingView = config.makeContentView()
        }
        sizingMeasurements += 1
        let proposal = CGSize(width: width, height: UIView.layoutFittingCompressedSize.height)
        let fit = sizingView?.systemLayoutSizeFitting(
            proposal, withHorizontalFittingPriority: .required,
            verticalFittingPriority: .fittingSizeLevel)
        let height = max(1, Self.pixelHeight(measurement.contentHeight ?? fit?.height ?? 1, scale: geometry.scale))
        rowHeights[item.id] = height
        if Self.canCacheHeight(for: item), let key = cacheKey(for: item.id) {
            Self.sharedHeightCache.setObject(
                CachedRowHeight(item: item, geometry: geometry, presentation: presentationKey(for: item), height: height),
                forKey: key)
        }
        return height
    }

    /// Measures `items` a few per frame, then runs `apply`; a newer page replaces the one still being measured.
    private func measureLater(_ items: [HistoryItem], then apply: @escaping () -> Void) {
        if let premeasure {
            self.premeasure = (premeasure.link, items, apply)
            return
        }
        let link = CADisplayLink(target: self, selector: #selector(stepPremeasure))
        premeasure = (link, items, apply)
        link.add(to: .main, forMode: .common)
    }

    @objc private func stepPremeasure() {
        guard let pending = premeasure?.pending,
            collectionView.bounds.width > horizontalInsets.left + horizontalInsets.right
        else { return }
        let geometry = RowGeometry(
            collectionView, horizontalInsets: horizontalInsets, textSize: messageAppearance.textSize)
        if measuredGeometry != geometry {
            rowHeights.removeAll()
            measuredGeometry = geometry
        }
        // About a third of a 60 Hz frame, so scrolling keeps its frame rate.
        let deadline = CACurrentMediaTime() + 0.005
        var measured = 0
        for item in pending.reversed() where CACurrentMediaTime() < deadline || measured == 0 {
            _ = height(of: item, geometry: geometry)
            premeasured[item.id] = item
            measured += 1
        }
        premeasure?.pending.removeLast(measured)
        guard premeasure?.pending.isEmpty == true, let apply = premeasure?.apply else { return }
        cancelPremeasure()
        apply()
    }

    func cancelPremeasure() {
        premeasure?.link.invalidate()
        premeasure = nil
    }

    /// Media with unknown dimensions can acquire a new intrinsic height after its thumbnail loads.
    private func updateHeight(_ measured: CGFloat, for id: String, geometry: RowGeometry) {
        let height = Self.pixelHeight(measured, scale: geometry.scale)
        guard geometry == measuredGeometry, height > 0, let previous = rowHeights[id],
            abs((height - previous) * geometry.scale) > 1.01
        else { return }
        rowHeights[id] = height
        if let item = itemsById[id], Self.canCacheHeight(for: item), let key = cacheKey(for: id) {
            Self.sharedHeightCache.setObject(
                CachedRowHeight(item: item, geometry: geometry, presentation: presentationKey(for: item), height: height),
                forKey: key)
        }
        // A row that grows below the viewport (newer, so earlier in the flipped list) would push what the reader
        // sees; shift the offset with it. Visible rows grow upwards with the list's own animation.
        let pinned = !isUserInteracting && isAtNewest
        var shift: CGFloat = 0
        if !pinned, !scrollingToNewest, let index = dataSource.indexPath(for: id),
            let frame = collectionView.layoutAttributesForItem(at: index)?.frame,
            frame.maxY <= collectionView.contentOffset.y + collectionView.contentInset.top
        {
            shift = height - previous
        }
        let visible = collectionView.indexPathsForVisibleItems.contains { dataSource.itemIdentifier(for: $0) == id }
        let animate =
            visible && shift == 0 && view.window != nil && !collectionView.isDragging && !collectionView.isDecelerating
        let before = animate ? visibleBubbleBottoms() : [:]
        UIView.performWithoutAnimation {
            collectionView.collectionViewLayout.invalidateLayout()
            collectionView.layoutIfNeeded()
            if shift != 0 { collectionView.contentOffset.y += shift }
            if pinned { scrollToNewest() }
            collectionView.layoutIfNeeded()
        }
        if animate { animateHeightChanges([id: (previous, height)], previous: before) }
    }

    /// Adding the fractional top and bottom insets can put an exact pixel a few ulps above an integer.
    private static func pixelHeight(_ height: CGFloat, scale: CGFloat) -> CGFloat {
        let pixels = height * scale
        return ceil(pixels - 4 * pixels.ulp) / scale
    }

    /// A visible row changed height: the rows it pushes slide from where they were, and a growing row is revealed
    /// from the top of its content. The existing text stays visible while a new reaction appears underneath it.
    /// `sending`: album pictures fly into a row, so it grows on their curve and in their time.
    private func animateHeightChanges(
        _ changes: [String: (from: CGFloat, to: CGFloat)], previous bottoms: [String: CGFloat], sending: Bool = false
    ) {
        guard !UIAccessibility.isReduceMotionEnabled, PowerSaving.shared.allows(.interfaceEffects) else { return }
        let duration = sending ? DiguesHistoryMotion.sendDuration : DiguesHistoryMotion.heightChange
        func motion(_ keyPath: String, from: CGFloat) -> CAAnimation {
            sending
                ? DiguesHistoryMotion.curve(
                    keyPath: keyPath, from: from, duration: duration, timing: DiguesHistoryMotion.sendHorizontal)
                : DiguesHistoryMotion.listSpring(keyPath: keyPath, from: from, duration: duration)
        }
        let cells = collectionView.visibleCells.compactMap { cell -> (cell: HistoryMessageCell, id: String, index: Int)? in
            guard let cell = cell as? HistoryMessageCell, let id = cell.item?.id,
                let index = dataSource.indexPath(for: id)?.item
            else { return nil }
            return (cell, id, index)
        }
        var shifts: [Int: CGFloat] = [:]
        for entry in cells {
            if let old = bottoms[entry.id] { shifts[entry.index] = old - entry.cell.convert(entry.cell.bounds, to: view).maxY }
        }
        for (cell, rowId, index) in cells {
            let layer = cell.layer
            layer.removeAnimation(forKey: "height.y")
            // A row scrolled in by the change moves with its nearest neighbour that was already on screen.
            let bottomShift = shifts[index] ?? shifts.min { abs($0.key - index) < abs($1.key - index) }?.value ?? 0
            let heightChange = changes[rowId].map { $0.to - $0.from } ?? 0
            let shift = bottomShift + heightChange
            // The list draws flipped, so a visual move down by d is -d along the cells' y.
            if abs(shift) > 0.5 {
                layer.add(motion("position.y", from: -shift), forKey: "height.y")
            }
            guard let change = changes[rowId] else { continue }
            // A second update may shrink the row while its previous reveal is still running.
            layer.mask = nil
            guard change.to > change.from else { continue }
            let (previous, height) = change
            // The list is flipped: maxY is the visual top. Move that edge with the older rows,
            // revealing the footer at the same rate so the bubble stays within its own row.
            let mask = CALayer()
            mask.backgroundColor = UIColor.black.cgColor
            mask.anchorPoint = CGPoint(x: 0, y: 1)
            mask.frame = CGRect(x: -cell.bounds.width, y: 0, width: cell.bounds.width * 3, height: height)
            layer.mask = mask
            let grow = motion("bounds.size.height", from: previous - height)
            CATransaction.begin()
            CATransaction.setCompletionBlock { [weak cell] in if cell?.layer.mask === mask { cell?.layer.mask = nil } }
            mask.add(grow, forKey: "grow")
            CATransaction.commit()
        }
    }

    private var lastLinkTapAt: CFTimeInterval = 0

    /// Web links open in an in-app browser; other schemes (mailto, tel) go to the system.
    func open(_ url: URL) {
        lastLinkTapAt = CACurrentMediaTime()
        switch MessageTextAction(url) {
        case .copy(let code):
            UIPasteboard.general.string = code
            DiguesHaptics.tap()
        case .confirm(let target):
            // The link's text isn't its address, so show where it goes first.
            let alert = UIAlertController(
                title: String(localized: "Open this link?"), message: target.absoluteString,
                preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
            alert.addAction(
                UIAlertAction(title: String(localized: "Open"), style: .default) { [weak self] _ in self?.openTarget(target) })
            presenter.present(alert, animated: true)
        case .mention(let contactId):
            actions.openSenderProfile(contactId)
        case .command(let command):
            actions.sendCommand(command)
        case nil:
            openTarget(url)
        }
    }

    /// A link in a table's full-screen viewer opens over the viewer, not under it.
    private var presenter: UIViewController { UIApplication.shared.topViewController ?? self }

    private func openTarget(_ url: URL) {
        if DeepLink(url) != nil, let appOpenURL {
            appOpenURL(url)
        } else if ["http", "https"].contains(url.scheme?.lowercased()) {
            SystemActions.openWeb(url)
        } else if MessageLinks.isAllowedExternal(url) {
            UIApplication.shared.open(url)
        }
    }

    /// The link sheet shown on a long press on a link: the URL, Open, Copy.
    private func showLinkSheet(_ url: URL, from cell: HistoryMessageCell, at point: CGPoint) {
        DiguesHaptics.impact(.light)
        let display =
            url.scheme == "mailto" || url.scheme == "tel"
            ? String(url.absoluteString.drop { $0 != ":" }.dropFirst()) : url.absoluteString
        let sheet = UIAlertController(title: display, message: nil, preferredStyle: .actionSheet)
        sheet.addAction(
            UIAlertAction(title: String(localized: "Open"), style: .default) { [weak self] _ in self?.openTarget(url) })
        sheet.addAction(
            UIAlertAction(title: String(localized: "Copy"), style: .default) { _ in
                if url.scheme == "mailto" || url.scheme == "tel" {
                    UIPasteboard.general.string = display
                } else {
                    UIPasteboard.general.url = url
                }
            })
        sheet.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        sheet.popoverPresentationController?.sourceView = cell.contentView
        sheet.popoverPresentationController?.sourceRect = CGRect(origin: point, size: .zero)
        present(sheet, animated: true)
    }

    /// The list is flipped, so its content top is the visual bottom.
    func setInsets(
        top: CGFloat, bottom: CGFloat, leading: CGFloat = 0, trailing: CGFloat = 0, keepPosition: Bool = false
    ) {
        loadViewIfNeeded()
        let isRTL = view.effectiveUserInterfaceLayoutDirection == .rightToLeft
        let nextHorizontal = UIEdgeInsets(
            top: 0, left: isRTL ? trailing : leading, bottom: 0, right: isRTL ? leading : trailing)
        let horizontalChanged = horizontalInsets != nextHorizontal
        if horizontalChanged {
            horizontalInsets = nextHorizontal
            if let layout = collectionView.collectionViewLayout as? UICollectionViewFlowLayout {
                layout.sectionInset = nextHorizontal
            }
            if showsNewest { positionNewestButton() }
        }
        navigationInset = top
        let insets = UIEdgeInsets(top: bottom + Self.bottomGap, left: 0, bottom: top + Self.gap + Self.topOverscan, right: 0)
        let verticalChanged = collectionView.contentInset != insets
        if verticalChanged || horizontalChanged {
            collectionView.verticalScrollIndicatorInsets = UIEdgeInsets(
                top: bottom, left: horizontalInsets.left, bottom: top + Self.topOverscan, right: horizontalInsets.right)
        }
        if verticalChanged {
            let pinned = unreadOpening == nil && isAtNewest
            let flying = CACurrentMediaTime() < sendLandsAt && view.window != nil && !collectionView.isTracking
            let before = pinned && flying ? visibleBubbleBottoms() : [:]
            let currentOffset = collectionView.contentOffset.y
            let shift = insets.top - collectionView.contentInset.top
            newestBottom.constant = -bottom - 20
            collectionView.contentInset = insets
            // Keep what the reader sees glued to the composer as the keyboard or composer height changes.
            // A drag (interactive keyboard dismissal) already moves the content.
            if keepPosition, !collectionView.isTracking {
                releaseUnreadOpening()
                collectionView.contentOffset.y = clampedOffset(currentOffset)
            } else if let key = centeredSearchRow, !collectionView.isTracking, let index = dataSource.indexPath(for: key),
                let offset = centeredOffset(at: index)
            {
                collectionView.contentOffset.y = offset
            } else if unreadOpening != nil {
                restoreAnchor()
            } else if pinned {
                scrollToNewest()
                if !before.isEmpty { glideWithFlight(from: before) }
            } else if shift != 0, !scrollingToNewest, !collectionView.isTracking {
                collectionView.contentOffset.y = clampedOffset(collectionView.contentOffset.y - shift)
            }
        }
        if horizontalChanged {
            if !relayoutForGeometryChangeIfNeeded() {
                UIView.performWithoutAnimation {
                    collectionView.collectionViewLayout.invalidateLayout()
                }
            }
            updateStickyDate()
        }
    }

    private var saveLinks: [Int: MessageSaveLink] = [:]

    /// Picks the oldest index to apply on frame 0 so only the visible viewport + overscan is measured synchronously.
    /// Older rows before the returned index are premeasured incrementally and appended without moving `contentOffset`.
    private func initialSplitIndex(
        for items: [HistoryItem], unreadBoundary: Int?, jumpTarget: Int?
    ) -> Int {
        guard items.count > Self.initialDeferredThreshold else { return 0 }
        let viewportSplit: Int
        if collectionView.bounds.width > horizontalInsets.left + horizontalInsets.right {
            let geometry = RowGeometry(
                collectionView, horizontalInsets: horizontalInsets, textSize: messageAppearance.textSize)
            if measuredGeometry != geometry {
                rowHeights.removeAll()
                measuredGeometry = geometry
            }
            let targetHeight = max(collectionView.bounds.height, 600) + Self.topOverscan + 200
            var accumulated: CGFloat = 0
            var count = 0
            var indexSplit = items.count
            for index in items.indices.reversed() {
                accumulated += height(of: items[index], geometry: geometry)
                count += 1
                indexSplit = index
                if accumulated >= targetHeight && count >= Self.rowsMeasuredInline { break }
            }
            viewportSplit = indexSplit
        } else {
            viewportSplit = max(0, items.count - Self.initialFallbackRows)
        }
        var splitIndex = viewportSplit
        if let jumpTarget, let anchor = items.firstIndex(where: { $0.messageIds.contains(jumpTarget) }) {
            splitIndex = min(viewportSplit, max(0, anchor - Self.initialAnchorContext))
        } else if let unreadBoundary,
            let anchor = items.firstIndex(of: .unread) ?? items.firstIndex(where: { $0.messageIds.contains(unreadBoundary) })
        {
            splitIndex = min(viewportSplit, max(0, anchor - Self.initialAnchorContext))
        }
        // Keep a leading day or unread pill attached to the topmost initial message.
        while splitIndex > 0 {
            switch items[splitIndex - 1] {
            case .day, .unread: splitIndex -= 1
            default: return splitIndex
            }
        }
        return splitIndex
    }

    func apply(
        _ items: [HistoryItem], saveLinks: [Int: MessageSaveLink] = [:], hasNewer: Bool = false,
        unreadBoundary: Int? = nil, scrollToNewestRevision: Int = 0, searchQuery: String? = nil,
        matchedIds: Set<Int> = [], searchJump: ChatHistoryView.SearchJump? = nil,
        jumpTarget: Binding<Int?>
    ) {
        if !didInitialApply, !items.isEmpty, searchJump == nil {
            let split = initialSplitIndex(for: items, unreadBoundary: unreadBoundary, jumpTarget: jumpTarget.wrappedValue)
            if split > 0 {
                let initialSlice = Array(items[split...])
                let olderTail = Array(items[..<split])
                apply(
                    initialSlice, saveLinks: saveLinks, hasNewer: hasNewer, unreadBoundary: unreadBoundary,
                    scrollToNewestRevision: scrollToNewestRevision, searchQuery: searchQuery, matchedIds: matchedIds,
                    searchJump: searchJump, jumpTarget: jumpTarget)
                let currentGeometry: RowGeometry? =
                    collectionView.bounds.width > horizontalInsets.left + horizontalInsets.right
                    ? RowGeometry(collectionView, horizontalInsets: horizontalInsets, textSize: messageAppearance.textSize)
                    : nil
                let toMeasure = olderTail.filter { item in
                    switch item {
                    case .day, .unread: return false
                    default:
                        if rowHeights[item.id] != nil { return false }
                        if let currentGeometry, let cached = cachedSharedHeight(for: item, geometry: currentGeometry) {
                            rowHeights[item.id] = cached
                            return false
                        }
                        return true
                    }
                }
                if toMeasure.count > Self.rowsMeasuredInline {
                    measureLater(toMeasure) { [weak self] in
                        self?.apply(
                            items, saveLinks: saveLinks, hasNewer: hasNewer, unreadBoundary: unreadBoundary,
                            scrollToNewestRevision: scrollToNewestRevision, searchQuery: searchQuery, matchedIds: matchedIds,
                            searchJump: searchJump, jumpTarget: jumpTarget)
                    }
                } else {
                    apply(
                        items, saveLinks: saveLinks, hasNewer: hasNewer, unreadBoundary: unreadBoundary,
                        scrollToNewestRevision: scrollToNewestRevision, searchQuery: searchQuery, matchedIds: matchedIds,
                        searchJump: searchJump, jumpTarget: jumpTarget)
                }
                return
            }
        }
        let mentionRefresh = mentionsChanged
        let botRefresh = botSenderIdsChanged
        let oldBots = previousBotSenderIds
        func isAffectedByMentionsOrBots(_ item: HistoryItem) -> Bool {
            if mentionRefresh, Self.itemContainsMentionCandidate(item) { return true }
            if botRefresh, Self.itemContainsCommandCandidate(item),
                Self.linksCommands(for: item, botSenderIds: oldBots) != Self.linksCommands(for: item, botSenderIds: botSenderIds)
            {
                return true
            }
            return false
        }
        for item in items {
            guard let measured = premeasured[item.id],
                refreshHeights || isAffectedByMentionsOrBots(item) || !item.matches(measured)
            else { continue }
            rowHeights.removeValue(forKey: item.id)
            premeasured.removeValue(forKey: item.id)
        }
        let unmeasured = items.filter { item in
            switch item {
            case .day, .unread: false
            default: itemsById[item.id] == nil && rowHeights[item.id] == nil
            }
        }
        let existing = dataSource.snapshot().itemIdentifiers
        let ids = items.reversed().map(\.id)
        let onlyAppendsOlder =
            !existing.isEmpty && ids.count > existing.count && Array(ids.prefix(existing.count)) == existing
        if unmeasured.count > Self.rowsMeasuredInline, didInitialApply,
            view.window != nil || onlyAppendsOlder, collectionView.superview != nil,
            !isAtNewest || onlyAppendsOlder, !returningToNewest, !refreshPresentation, !mentionRefresh, !botRefresh,
            jumpTarget.wrappedValue == nil, searchJump == nil, scrollToNewestRevision == lastScrollToNewestRevision
        {
            measureLater(unmeasured) { [weak self] in
                self?.apply(
                    items, saveLinks: saveLinks, hasNewer: hasNewer, unreadBoundary: unreadBoundary,
                    scrollToNewestRevision: scrollToNewestRevision, searchQuery: searchQuery, matchedIds: matchedIds,
                    searchJump: searchJump, jumpTarget: jumpTarget)
            }
            return
        }
        cancelPremeasure()
        premeasured.removeAll()
        let requestedNewest = didInitialApply && scrollToNewestRevision != lastScrollToNewestRevision
        lastScrollToNewestRevision = scrollToNewestRevision
        if requestedNewest {
            releaseUnreadOpening()
            flashAfterScroll = nil
            centeredSearchRow = nil
            if hasNewer { returningToNewest = true }
        }
        let changedSearch = (self.searchQuery ?? "") != (searchQuery ?? "") || self.matchedIds != matchedIds
        self.matchedIds = matchedIds
        self.searchQuery = searchQuery
        if searchQuery == nil {
            centeredSearchRow = nil
            flashAfterScroll = nil
        }
        press.isEnabled = searchQuery == nil
        swipe.isEnabled = searchQuery == nil
        generation += 1
        let currentGeneration = generation
        let changed = items.compactMap { item -> String? in
            guard let previous = itemsById[item.id] else { return nil }
            let saveChanged = item.messageIds.contains { saveLinks[$0] != self.saveLinks[$0] }
            guard refreshPresentation || isAffectedByMentionsOrBots(item) || saveChanged || !item.matches(previous) else {
                return nil
            }
            return item.id
        }
        self.saveLinks = saveLinks
        let restyled = refreshPresentation
        let remeasured = refreshHeights
        refreshPresentation = false
        refreshHeights = false
        mentionsChanged = false
        botSenderIdsChanged = false
        previousBotSenderIds = botSenderIds
        let target = jumpTarget.wrappedValue
        let motion = searchJump.flatMap { $0.id == target && collectionView.window != nil ? $0 : nil }
        let changesPage =
            motion.map { jump in
                !existing.isEmpty && !itemsById.values.contains { $0.messageIds.contains(jump.id) }
                    && items.contains { $0.messageIds.contains(jump.id) }
            } ?? false
        if changesPage, let motion { animatePageChange(towardOlder: motion.towardOlder) }
        let leftPage = self.hasNewer || hasNewer
        if existing != ids || !changed.isEmpty {
            let returned = returningToNewest && !hasNewer
            if returned { returningToNewest = false }
            if !openedAtUnread, !readerScrolled, let unreadBoundary {
                // No separator above the first loaded message: open at the top of the page instead.
                let loaded = items.contains { $0.messageIds.contains(unreadBoundary) }
                unreadOpening = items.contains(.unread) ? HistoryItem.unread.id : loaded ? items.first?.id : nil
                openedAtUnread = unreadOpening != nil
            }
            if let key = unreadOpening, !items.contains(where: { $0.id == key }) { unreadOpening = nil }
            // At the end of a page that stops short, newer rows go below what the reader sees.
            let userInteracting = isUserInteracting
            let pinned = unreadOpening == nil && (returned || (isAtNewest && !self.hasNewer))
            // The sender whose avatar already sits at the newest end; it stays put when their next message arrives.
            let avatarSender = existing.first.flatMap { itemsById[$0] }.flatMap { item -> Int? in
                guard case let .message(message, _, _, true, _, _, _, _, _) = item else { return nil }
                return message.sender.id
            }
            // Album pictures that joined a row already shown, to fly them from the picker.
            let joined = changed.reduce(into: [String: Set<Int>]()) { result, id in
                let old = Set(itemsById[id]?.messageIds ?? [])
                let new = items.first { $0.id == id }?.messageIds.filter { !old.contains($0) } ?? []
                if !old.isEmpty, !new.isEmpty { result[id] = Set(new) }
            }
            let landed = joined.keys.reduce(into: [String: [Int: MediaFlight.Landed]]()) { result, id in
                guard let index = dataSource.indexPath(for: id),
                    let cell = collectionView.cellForItem(at: index) as? HistoryMessageCell
                else { return }
                result[id] = MediaFlight.landed(in: cell)
            }
            let previousItemsById = itemsById
            itemsById = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { _, new in new })
            if !pinned && !scrollingToNewest {
                if readingAnchor.flatMap({ itemsById[$0.id] }) == nil {
                    readingAnchor = visibleAnchor()
                }
            } else {
                readingAnchor = nil
            }

            orderedIds = ids
            dayItemIndices = ids.indices.reversed().compactMap { index in
                guard case .day(let date, _)? = itemsById[ids[index]] else { return nil }
                return (index, ids[index], date)
            }
            // Only invalidate heights for items whose layout-affecting content actually changed (delivery ticks don't).
            let relayoutIds: [String] =
                if remeasured {
                    changed
                } else {
                    changed.filter { id in
                        guard let old = previousItemsById[id], let new = itemsById[id] else { return true }
                        return isAffectedByMentionsOrBots(new) || HistoryItem.needsRelayout(from: old, to: new)
                    }
                }
            let needsLayoutInvalidation = remeasured || existing != ids || !relayoutIds.isEmpty
            // A reaction or an edit on a row on screen changes its height in place: animate it like a link preview.
            // A new theme or text size redraws everything at once instead.
            let resizing =
                !restyled && existing == ids && !relayoutIds.isEmpty && view.window != nil && !collectionView.isDragging
                && !collectionView.isDecelerating
            let oldHeights = resizing ? relayoutIds.reduce(into: [String: CGFloat]()) { $0[$1] = rowHeights[$1] } : [:]
            let bottomsBefore = oldHeights.isEmpty ? [:] : visibleBubbleBottoms()
            for id in relayoutIds { rowHeights.removeValue(forKey: id) }
            rowHeights = rowHeights.filter { itemsById[$0.key] != nil }
            var snapshot = NSDiffableDataSourceSnapshot<Int, String>()
            snapshot.appendSections([0])
            snapshot.appendItems(ids)
            snapshot.reconfigureItems(changed)
            // New rows at the newest end while pinned: insertion motion instead of a cross-fade.
            let known = Set(existing)
            let inserted = Array(ids.prefix { !known.contains($0) })
            let animate =
                didInitialApply && pinned && !collectionView.isDragging && view.window != nil && !existing.isEmpty
                && !inserted.isEmpty && inserted.count <= 3
            didInitialApply = didInitialApply || !ids.isEmpty
            let before = animate ? visibleBubbleBottoms() : [:]
            // Isolate snapshot application and offset restore from any ambient SwiftUI or keyboard animation.
            UIView.performWithoutAnimation {
                if needsLayoutInvalidation { collectionView.collectionViewLayout.invalidateLayout() }
                dataSource.apply(snapshot, animatingDifferences: false)
                // On entry the newest offset depends only on the inset. UIKit will lay out the
                // cells with the rest of the destination before it presents the first frame.
                if !existing.isEmpty || !pinned { collectionView.layoutIfNeeded() }
                // A jump's page replaced every row on screen: start from its newest end.
                if (pinned && (returned || (needsLayoutInvalidation && !userInteracting)))
                    || (leftPage && !existing.isEmpty && !scrollingToNewest && readingAnchor == nil
                        && unreadOpening == nil)
                {
                    scrollToNewest()
                } else if !pinned {
                    restoreAnchor()
                }
            }
            if !pinned && !hasNewer && requestedNewest {
                scrollToNewest(animated: true)
            }
            if animate {
                UIView.performWithoutAnimation { collectionView.layoutIfNeeded() }
                animateInsertion(of: Set(inserted), previous: before, avatarSender: avatarSender)
            } else if !oldHeights.isEmpty {
                UIView.performWithoutAnimation { collectionView.layoutIfNeeded() }
                let changes = oldHeights.reduce(into: [String: (from: CGFloat, to: CGFloat)]()) { result, entry in
                    if let height = rowHeights[entry.key], height != entry.value { result[entry.key] = (entry.value, height) }
                }
                if !changes.isEmpty {
                    animateHeightChanges(changes, previous: bottomsBefore, sending: joined.keys.contains(where: MediaFlight.owns))
                }
            }
            for (id, messageIds) in joined {
                guard let index = dataSource.indexPath(for: id),
                    let cell = collectionView.cellForItem(at: index) as? HistoryMessageCell
                else { continue }
                MediaFlight.join(cell: cell, messageIds: messageIds, landed: landed[id] ?? [:])
            }
            if collectionView.isDragging || collectionView.isDecelerating { readingAnchor = nil }
        } else if (returningToNewest || requestedNewest) && !hasNewer {
            // The newest page came back with the same rows, or a send started before its row landed.
            returningToNewest = false
            if !isAtNewest { scrollToNewest(animated: true) }
        }
        if changedSearch {
            var snapshot = dataSource.snapshot()
            snapshot.reconfigureItems(collectionView.indexPathsForVisibleItems.compactMap(dataSource.itemIdentifier(for:)))
            dataSource.apply(snapshot, animatingDifferences: false)
        }
        self.hasNewer = hasNewer
        updateNewestButton()
        if let target {
            // New rows with the target: scroll before this frame, so their newest end never shows.
            let jumped = existing != ids && jump(to: target, motion: changesPage ? nil : motion)
            DispatchQueue.main.async { [weak self] in
                guard let self, generation == currentGeneration, jumpTarget.wrappedValue == target else { return }
                // An older target isn't loaded yet; the store loads it (ChatStore.include) and the next apply jumps.
                if jumped || jump(to: target, motion: motion) { jumpTarget.wrappedValue = nil }
            }
        }
    }

    /// Visual y (view coordinates) of each visible row's bottom, to animate rows from where they were.
    private func visibleBubbleBottoms() -> [String: CGFloat] {
        var result: [String: CGFloat] = [:]
        for case let cell as HistoryMessageCell in collectionView.visibleCells {
            guard let id = cell.item?.id else { continue }
            result[id] = cell.convert(cell.bounds, to: view).maxY
        }
        return result
    }

    /// Send transition for a sent text: the bubble leaves the input field and flies to its slot while
    /// the list moves up with the same curve. Received rows rise with the list's insertion spring.
    private func animateInsertion(of inserted: Set<String>, previous: [String: CGFloat], avatarSender: Int?) {
        guard !UIAccessibility.isReduceMotionEnabled, PowerSaving.shared.allows(.interfaceEffects) else { return }
        // The list draws flipped, so a visual move down by d is -d along the cells' y.
        let shift: CGFloat = {
            for case let cell as HistoryMessageCell in collectionView.visibleCells {
                guard let id = cell.item?.id, let old = previous[id] else { continue }
                return old - cell.convert(cell.bounds, to: view).maxY
            }
            return inserted.compactMap { id in
                dataSource.indexPath(for: id).flatMap { collectionView.layoutAttributesForItem(at: $0)?.size.height }
            }
            .reduce(0, +)
        }()
        let sent = inserted.compactMap { itemsById[$0] }.contains { item in
            if case let .message(message, _, _, _, _, _, _, _, _) = item { return message.isOutgoing }
            return false
        }
        if sent {
            actions.stickerFlight.glide(by: shift, remaining: DiguesHistoryMotion.sendDuration)
        }
        motionCount += 1
        let key = "insertion.\(motionCount)"
        // Oldest first, so photos sent together take their thumbnails in send order.
        let cells = collectionView.visibleCells.compactMap { $0 as? HistoryMessageCell }
            .sorted { ($0.item?.messageIds.first ?? 0) < ($1.item?.messageIds.first ?? 0) }
        // A sent row that did not fly (a link preview's picture) leaves the composer's picture to no later row.
        defer { if sent { SendFlight.forget() } }
        var flew = false
        var nonFlyingInserted: [HistoryMessageCell] = []
        let existing = cells.filter { cell in cell.item.map { !inserted.contains($0.id) } == true }
        func moveExisting(flying: Bool) {
            for cell in existing {
                let move =
                    flying
                    ? DiguesHistoryMotion.curve(
                        keyPath: "position.y", from: -shift, duration: DiguesHistoryMotion.sendDuration,
                        timing: DiguesHistoryMotion.sendVertical)
                    : DiguesHistoryMotion.listSpring(
                        keyPath: "position.y", from: -shift, duration: DiguesHistoryMotion.insertionDuration)
                cell.layer.add(move, forKey: key + ".y")
            }
        }
        // Before the flights: their pictures commit the list, which showed the older rows already moved for a frame.
        moveExisting(flying: sent)
        for cell in cells {
            guard let id = cell.item?.id, inserted.contains(id) else { continue }
            let isOutgoing = cell.message?.isOutgoing == true
            // Reused cells still hold the previous row's marker frames until the hosted SwiftUI content lays out.
            UIView.performWithoutAnimation { cell.contentView.layoutIfNeeded() }
            if actions.stickerFlight.fly(cell: cell, frame: cell.bubbleFrame) {
                // The stand-in over the window carries the sticker until it lands.
                flew = true
            } else if isOutgoing, MediaFlight.fly(cell: cell) {
                // The copy leaving the picker's thumbnail stands in for the row until it lands.
                flew = true
            } else if isOutgoing, case let .message(message, _, _, _, _, _, _, burstPosition, _)? = itemsById[id],
                message.viewType == "Text",
                SendFlight.fly(
                    cell: cell,
                    position: burstPosition,
                    theme: theme,
                    under: view)
            {
                // The copy over the composer stands in for the row until it lands.
                flew = true
            } else {
                nonFlyingInserted.append(cell)
            }
        }
        if flew { sendLandsAt = CACurrentMediaTime() + DiguesHistoryMotion.sendDuration }
        for cell in nonFlyingInserted {
            let layer = cell.layer
            let offset = max(shift, cell.bounds.height * DiguesHistoryMotion.insertionOffsetFactor)
            layer.add(
                DiguesHistoryMotion.listSpring(
                    keyPath: "position.y", from: -offset, duration: DiguesHistoryMotion.insertionDuration),
                forKey: key + ".y")
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0
            fade.toValue = 1
            fade.duration = DiguesHistoryMotion.insertionFadeDuration
            fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            layer.add(fade, forKey: key + ".alpha")
            cell.pinAvatar(in: view, newAvatar: cell.message?.sender.id != avatarSender)
        }
        if flew != sent { moveExisting(flying: flew) }
    }

    /// The composer resized while a sent bubble flies (the field emptied, the reply bar closed): the rows follow
    /// for the rest of the flight instead of jumping, so the bubble keeps its path and lands in its moved slot.
    private func glideWithFlight(from bottoms: [String: CGFloat]) {
        guard !UIAccessibility.isReduceMotionEnabled, PowerSaving.shared.allows(.interfaceEffects) else { return }
        let remaining = sendLandsAt - CACurrentMediaTime()
        UIView.performWithoutAnimation { collectionView.layoutIfNeeded() }
        let cells = collectionView.visibleCells.compactMap { $0 as? HistoryMessageCell }
        // An inset change moves every row by the same distance.
        guard remaining > 0,
            let shift = cells.lazy.compactMap({ cell in
                cell.item.flatMap { bottoms[$0.id] }.map { $0 - cell.convert(cell.bounds, to: self.view).maxY }
            }).first,
            abs(shift) > 0.5
        else { return }
        UIView.performWithoutAnimation {
            SendFlight.glide(by: shift, remaining: remaining)
            MediaFlight.glide(by: shift, remaining: remaining)
            actions.stickerFlight.glide(by: shift, remaining: remaining)
        }
        motionCount += 1
        for cell in cells {
            cell.layer.add(
                DiguesHistoryMotion.curve(
                    keyPath: "position.y", from: -shift, duration: remaining, timing: DiguesHistoryMotion.sendVertical),
                forKey: "insertion.\(motionCount).y")
        }
    }

    private func visibleAnchor() -> (id: String, displacement: CGFloat)? {
        let center = collectionView.bounds.minY + view.bounds.height / 2
        let nearest = collectionView.visibleCells.compactMap { $0 as? HistoryMessageCell }
            .filter { cell in cell.item.map { itemsById[$0.id] != nil } == true }
            .min { abs($0.frame.midY - center) < abs($1.frame.midY - center) }
        guard let cell = nearest, let id = cell.item?.id else { return nil }
        return (id, cell.frame.minY - collectionView.contentOffset.y)
    }

    /// Self-sizing attributes can settle on a later layout pass after a new row arrives.
    private func restoreAnchor() {
        if let key = unreadOpening, view.bounds.height > 0, let index = dataSource.indexPath(for: key),
            let frame = collectionView.layoutAttributesForItem(at: index)?.frame
        {
            // Flipped: the row's visual top is its maxY, and the visual top of the viewport sits under the bar inset.
            let offset = clampedOffset(frame.maxY - collectionView.bounds.height + collectionView.contentInset.bottom)
            if abs(offset - collectionView.contentOffset.y) > 0.25 { collectionView.contentOffset.y = offset }
            // Everything from the separator down fits: plain pinning (and its send and arrival motion) takes over.
            if offset <= -collectionView.contentInset.top + 0.5 { unreadOpening = nil }
            return
        }
        guard let anchor = readingAnchor, let index = dataSource.indexPath(for: anchor.id),
            let frame = collectionView.layoutAttributesForItem(at: index)?.frame
        else { return }
        let target = frame.minY - anchor.displacement
        // Clamping an unmoved anchor would cancel the rubber band.
        if isUserInteracting, abs(target - collectionView.contentOffset.y) <= 0.25 { return }
        let offset = clampedOffset(target)
        if abs(offset - collectionView.contentOffset.y) > 0.25 { collectionView.contentOffset.y = offset }
    }

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        press.cancel()
        releaseUnreadOpening()
        flashAfterScroll = nil
        centeredSearchRow = nil
        readingAnchor = nil
        requestedEdges = (nil, nil)
        cancelNewestScroll()
        returningToNewest = false
        holdStickyDate(for: nil)
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        deceleratingAfterDrag = decelerate
        holdStickyDate(for: decelerate ? nil : 0.3)
        if !decelerate, isAtNewest { onReachEnd() }
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        deceleratingAfterDrag = false
        holdStickyDate(for: 0.3)
        if isAtNewest { onReachEnd() }
    }

    /// A user scroll shows the pinned date; it stays `delay` seconds after the list stops, then fades.
    private func holdStickyDate(for delay: TimeInterval?) {
        stickyFlashTimer?.invalidate()
        stickyFlashTimer = delay.map { delay in
            let timer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.stickyFlashTimer = nil
                    self?.updateStickyDate(animated: true)
                }
            }
            RunLoop.main.add(timer, forMode: .common)
            return timer
        }
        updateStickyDate(animated: true)
    }

    /// Pins the day of the topmost visible message under the navigation bar; the next day's pill pushes it up.
    /// Away from its own place in the list it shows only while the user scrolls.
    private func updateStickyDate(animated: Bool = false) {
        guard dataSource != nil else { return }
        let days: [(id: String, date: Date, top: CGFloat)] = dayItemIndices.compactMap { entry in
            guard let frame = collectionView.layoutAttributesForItem(at: IndexPath(item: entry.index, section: 0))?.frame
            else { return nil }
            return (entry.id, entry.date, collectionView.convert(frame, to: view).minY)
        }
        // A short chat that fits completely in the viewport never detaches a sticky date pill during rubber-band bounces.
        let isScrollable = maxScrollableOffset > -collectionView.contentInset.top + 0.5
        let placement =
            isScrollable
            ? StickyDatePlacement.place(
                dayTops: days.map(\.top), rowHeight: DiguesMetrics.Pills.dateRowHeight,
                top: navigationInset)
            : nil
        for case let cell as HistoryMessageCell in collectionView.visibleCells {
            cell.contentView.alpha = placement.map { cell.item?.id == days[$0.index].id } == true ? 0 : 1
        }
        guard let placement else {
            stickyDate?.isHidden = true
            return
        }
        let day = days[placement.index]
        let rowWidth = max(1, view.bounds.width - horizontalInsets.left - horizontalInsets.right)
        let pill: UIView & UIContentView
        if let stickyDate {
            pill = stickyDate
            if stickyDay?.id != day.id || stickyDay?.theme != theme || stickyDay?.width != rowWidth
                || stickyDay?.appearance != messageAppearance
            {
                stickyDay = (day.id, theme, rowWidth, messageAppearance)
                pill.configuration = UIHostingConfiguration {
                    DatePillView(date: day.date, inRowContainer: true)
                        .environment(\.diguesTheme, theme)
                        .messageAppearance(messageAppearance)
                }.margins(.all, 0)
            }
        } else {
            let configuration = UIHostingConfiguration {
                DatePillView(date: day.date, inRowContainer: true)
                    .environment(\.diguesTheme, theme)
                    .messageAppearance(messageAppearance)
            }.margins(.all, 0)
            pill = configuration.makeContentView()
            pill.isUserInteractionEnabled = false
            view.insertSubview(pill, belowSubview: newestHost)
            stickyDate = pill
            stickyDay = (day.id, theme, rowWidth, messageAppearance)
        }
        pill.isHidden = false
        pill.frame = CGRect(
            x: horizontalInsets.left, y: placement.y, width: rowWidth, height: DiguesMetrics.Pills.dateRowHeight)
        let scrolling = collectionView.isDragging || deceleratingAfterDrag || stickyFlashTimer != nil
        let shows = scrolling || (placement.y - day.top) / DiguesMetrics.Pills.dateRowHeight < 0.5
        let alpha: CGFloat = shows ? 1 : 0
        guard pill.alpha != alpha else { return }
        if animated {
            UIView.animate(withDuration: shows ? 0.3 : 0.4, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
                pill.alpha = alpha
            }
        } else {
            pill.alpha = alpha
        }
    }

    // MARK: Prefetching

    func collectionView(_ collectionView: UICollectionView, prefetchItemsAt indexPaths: [IndexPath]) {
        guard PowerSaving.shared.allows(.preloadMedia) else { return }
        for indexPath in indexPaths where orderedIds.indices.contains(indexPath.item) {
            let id = orderedIds[indexPath.item]
            if !prefetchQueue.contains(id) { prefetchQueue.append(id) }
        }
        guard prefetchWorker == nil, !prefetchQueue.isEmpty else { return }
        prefetchWorker = Task(priority: .utility) { [weak self] in
            while let self, !Task.isCancelled, !self.prefetchQueue.isEmpty {
                let id = self.prefetchQueue.removeFirst()
                guard let item = self.itemsById[id], case let .message(message, _, _, _, _, _, album, _, _) = item else {
                    continue
                }
                let messages = album.isEmpty ? [message] : album
                for msg in messages {
                    guard !Task.isCancelled else { break }
                    guard let file = msg.file, msg.downloadState ?? "Done" == "Done", !msg.isLottieSticker else { continue }
                    let kind = BubbleContentKind(msg)
                    guard kind == .media || kind == .sticker else { continue }
                    let isVideo = msg.viewType == "Video"
                    if msg.isSpoiler, SpoilerCoverCache.cached(file) == nil {
                        _ = await SpoilerCoverCache.load(file, isVideo: isVideo)
                    }
                    if BubbleImageCache.cached(file) == nil {
                        _ = await BubbleImageCache.load(file, isVideo: isVideo)
                    }
                }
            }
            self?.prefetchWorker = nil
        }
    }

    func collectionView(_ collectionView: UICollectionView, cancelPrefetchingForItemsAt indexPaths: [IndexPath]) {
        let cancelled = Set(
            indexPaths.compactMap { orderedIds.indices.contains($0.item) ? orderedIds[$0.item] : nil })
        prefetchQueue.removeAll { cancelled.contains($0) }
    }

    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
        if let key = flashAfterScroll, let index = dataSource.indexPath(for: key) {
            (collectionView.cellForItem(at: index) as? HistoryMessageCell)?.flash(theme: theme)
        }
        flashAfterScroll = nil
    }

    private var isAtNewest: Bool { collectionView.contentOffset.y <= -collectionView.contentInset.top + 2 }

    private func clampedOffset(_ offset: CGFloat) -> CGFloat {
        max(-collectionView.contentInset.top, min(maxScrollableOffset, offset))
    }

    private var maxScrollableOffset: CGFloat {
        max(
            -collectionView.contentInset.top,
            collectionView.contentSize.height - collectionView.bounds.height + collectionView.contentInset.bottom)
    }

    private func scrollToNewest(animated: Bool = false) {
        readingAnchor = nil
        unreadOpening = nil
        cancelNewestScroll()
        if animated { collectionView.stopScrollingAndZooming() }
        let distance = collectionView.contentOffset.y + collectionView.contentInset.top
        guard animated, distance > 2, !UIAccessibility.isReduceMotionEnabled, collectionView.window != nil else {
            collectionView.contentOffset.y = -collectionView.contentInset.top
            return
        }
        // Confirming a pending row can interrupt UIKit's offset animation without changing the row key.
        let link = CADisplayLink(target: self, selector: #selector(stepNewestScroll(_:)))
        newestScroll = (link, CACurrentMediaTime(), distance)
        link.add(to: .main, forMode: .common)
    }

    fileprivate func cancelNewestScroll() {
        newestScroll?.link.invalidate()
        newestScroll = nil
    }

    @objc private func stepNewestScroll(_ link: CADisplayLink) {
        advanceNewestScroll(at: link.targetTimestamp)
    }

    func advanceNewestScroll(at timestamp: CFTimeInterval) {
        guard let scroll = newestScroll else { return }
        if collectionView.isTracking {
            cancelNewestScroll()
            return
        }
        let remaining = max(0, 1 - max(0, timestamp - scroll.start) / DiguesHistoryMotion.sendDuration)
        if remaining == 0 { cancelNewestScroll() }
        collectionView.contentOffset.y = clampedOffset(
            scroll.distance * remaining * remaining * remaining - collectionView.contentInset.top)
    }

    private func configureNewestButton() {
        var config = UIButton.Configuration.glass()
        config.image = ComposerExpandButton.chevronImage(down: true)
        config.baseForegroundColor = .label
        config.contentInsets = .zero
        newest.configuration = config
        newest.isAccessibilityElement = false
        newest.accessibilityElementsHidden = true
        newest.addAction(UIAction { [weak self] _ in self?.showNewestRows() }, for: .touchUpInside)
        newest.translatesAutoresizingMaskIntoConstraints = false
        newestHost.translatesAutoresizingMaskIntoConstraints = false
        newestHost.addSubview(newest)
        newestBottom = newestHost.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -20)
        newestTrailing = newestHost.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -8)
        NSLayoutConstraint.activate([
            newest.widthAnchor.constraint(equalToConstant: 40), newest.heightAnchor.constraint(equalToConstant: 40),
            newest.leadingAnchor.constraint(equalTo: newestHost.leadingAnchor),
            newest.trailingAnchor.constraint(equalTo: newestHost.trailingAnchor),
            newest.topAnchor.constraint(equalTo: newestHost.topAnchor),
            newest.bottomAnchor.constraint(equalTo: newestHost.bottomAnchor),
        ])
        newestHost.isHidden = true
        newestHost.alpha = 0
        newestHost.transform = CGAffineTransform(scaleX: 0.2, y: 0.2)
    }

    /// The reader moved on: the opening stops holding the list and a late boundary no longer moves it.
    private func releaseUnreadOpening() {
        unreadOpening = nil
        readerScrolled = true
    }

    func scrollViewShouldScrollToTop(_ scrollView: UIScrollView) -> Bool {
        readingAnchor = nil
        releaseUnreadOpening()
        return true
    }

    private func showNewestRows() {
        DiguesHaptics.tap()
        releaseUnreadOpening()
        if hasNewer { returningToNewest = true } else { scrollToNewest(animated: true) }
        onShowNewest()
    }

    private func keyboardHeight(safeBottom: CGFloat) -> CGFloat {
        max(view.keyboardLayoutGuide.layoutFrame.height, keyboardRoom > 0 ? keyboardRoom + safeBottom : 0)
    }

    private func positionNewestButton() {
        let safeBottom = view.window?.safeAreaInsets.bottom ?? 0
        let bottomInset = max(safeBottom, keyboardHeight(safeBottom: safeBottom))
        let compactBottom = bottomInset <= 32
        let trailingMargin: CGFloat = traitCollection.userInterfaceIdiom == .phone && compactBottom ? 26 : 8
        let trailingInset =
            view.effectiveUserInterfaceLayoutDirection == .rightToLeft ? horizontalInsets.left : horizontalInsets.right
        newestTrailing.constant = -(trailingInset + trailingMargin)
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        if scrollView.isDragging || scrollView.isDecelerating {
            lastScrollAt = CACurrentMediaTime()
        }
        updateStickyDate(animated: true)
        updateTopEdgeBackdrop()
        updateNewestButton()
        requestPageEdge()
    }

    /// `userScroll`: a VoiceOver page scroll, which neither drags nor decelerates.
    private func requestPageEdge(userScroll: Bool = false) {
        guard userScroll || collectionView.isDragging || collectionView.isDecelerating, !scrollingToNewest else { return }
        let near = Self.pageEdges(
            offset: collectionView.contentOffset.y, contentHeight: collectionView.contentSize.height,
            height: view.bounds.height, newestInset: collectionView.contentInset.top, hasOlder: hasOlder,
            hasNewer: hasNewer)
        let older: Bool
        if near.older, premeasure == nil, let edge = orderedIds.last, requestedEdges.older != edge {
            requestedEdges.older = edge
            older = true
        } else if near.newer, let edge = orderedIds.first, requestedEdges.newer != edge {
            requestedEdges.newer = edge
            older = false
        } else {
            return
        }
        let visible = collectionView.visibleCells.compactMap { ($0 as? HistoryMessageCell)?.item?.messageIds }.joined()
        onReachPageEdge(older, Set(visible))
    }

    /// Which ends of the loaded page a scroll has come within three screens of. Flipped: the older end is the bottom
    /// of the content, the newer end its top. Three screens, so the page is read, measured a few rows per frame and
    /// applied before a fling gets there.
    nonisolated static func pageEdges(
        offset: CGFloat, contentHeight: CGFloat, height: CGFloat, newestInset: CGFloat, hasOlder: Bool, hasNewer: Bool
    ) -> (older: Bool, newer: Bool) {
        let reach = 3 * height
        return (hasOlder && contentHeight - offset - height < reach, hasNewer && offset + newestInset < reach)
    }

    private func updateNewestButton() {
        let scrollableOffset = min(collectionView.contentOffset.y, maxScrollableOffset)
        let show =
            !view.isHidden && searchQuery == nil
            && (hasNewer || scrollableOffset + collectionView.contentInset.top >= 40)
        newest.isAccessibilityElement = show
        newest.accessibilityElementsHidden = !show
        newest.accessibilityLabel = show ? String(localized: "Scroll to newest message") : nil
        guard show != showsNewest else { return }
        showsNewest = show
        if show {
            if newestHost.superview == nil {
                view.addSubview(newestHost)
                NSLayoutConstraint.activate([newestTrailing, newestBottom])
            }
            positionNewestButton()
        }
        newestHost.isHidden = false
        newestHost.isUserInteractionEnabled = show
        UIView.animate(
            withDuration: 0.3, delay: 0, usingSpringWithDamping: 1, initialSpringVelocity: 0,
            options: [.beginFromCurrentState, .allowUserInteraction]
        ) {
            self.newestHost.alpha = show ? 1 : 0
            self.newestHost.transform = show ? .identity : CGAffineTransform(scaleX: 0.2, y: 0.2)
        } completion: { finished in
            // An interrupting animation finishes the job itself.
            guard finished else { return }
            self.newestHost.isHidden = !self.showsNewest
            if !self.showsNewest { self.newestHost.removeFromSuperview() }
        }
    }

    private func animatePageChange(towardOlder: Bool) {
        let slide = CATransition()
        slide.type = .push
        slide.subtype = towardOlder ? .fromBottom : .fromTop
        slide.duration = 0.3
        slide.timingFunction = CAMediaTimingFunction(controlPoints: 0.33, 0.52, 0.25, 0.99)
        view.layer.add(slide, forKey: "search.page")
    }

    private func centeredOffset(at index: IndexPath) -> CGFloat? {
        guard let frame = collectionView.layoutAttributesForItem(at: index)?.frame else { return nil }
        let center = (collectionView.bounds.height + collectionView.contentInset.top - collectionView.contentInset.bottom) / 2
        return clampedOffset(frame.midY - center)
    }

    @discardableResult private func jump(to id: Int, motion: ChatHistoryView.SearchJump?) -> Bool {
        // A sent message keeps its pending row's key, so look the row up by message id.
        guard let key = itemsById.first(where: { $0.value.messageIds.contains(id) })?.key,
            let index = dataSource.indexPath(for: key)
        else { return false }
        readingAnchor = nil
        releaseUnreadOpening()
        cancelNewestScroll()
        flashAfterScroll = nil
        centeredSearchRow = searchQuery == nil ? nil : key
        collectionView.layoutIfNeeded()
        if motion != nil, let offset = centeredOffset(at: index) {
            let delta = offset - collectionView.contentOffset.y
            let viewportHeight =
                collectionView.bounds.height - collectionView.contentInset.top - collectionView.contentInset.bottom
            if abs(delta) >= viewportHeight {
                animatePageChange(towardOlder: delta > 0)
            } else if abs(delta) > 1 {
                flashAfterScroll = key
                collectionView.setContentOffset(CGPoint(x: 0, y: offset), animated: true)
                return true
            }
        }
        collectionView.scrollToItem(at: index, at: .centeredVertically, animated: false)
        collectionView.layoutIfNeeded()
        if let offset = centeredOffset(at: index) {
            collectionView.contentOffset.y = offset
            collectionView.layoutIfNeeded()
        }
        (collectionView.cellForItem(at: index) as? HistoryMessageCell)?.flash(theme: theme)
        return true
    }

    private func bubble(at point: CGPoint) -> HistoryMessageCell? {
        guard let cell = messageRow(at: point), let frame = cell.bubbleFrame,
            frame.contains(cell.contentView.convert(point, from: collectionView))
        else { return nil }
        return cell
    }

    /// The whole row of a message bubble, margins included: a reply swipe may start anywhere on it.
    private func messageRow(at point: CGPoint) -> HistoryMessageCell? {
        guard let index = collectionView.indexPathForItem(at: point),
            let cell = collectionView.cellForItem(at: index) as? HistoryMessageCell,
            // A pending row (negative id) has no core message yet: no menu or swipe-to-reply on it.
            (cell.message?.id ?? 0) > 0, cell.bubbleFrame != nil
        else { return nil }
        return cell
    }

    func setSelection(_ next: Set<Int>?, animated: Bool) {
        guard selectedIds != next else { return }
        selectedIds = next
        guard isViewLoaded else { return }
        let active = next != nil
        for cell in collectionView.visibleCells.compactMap({ $0 as? HistoryMessageCell }) {
            cell.setSelection(active: active, selected: cell.item.map(isItemSelected) ?? false, theme: theme, animated: animated)
        }
    }

    private func isItemSelected(_ item: HistoryItem) -> Bool {
        guard let selectedIds else { return false }
        let ids = item.messageIds
        return !ids.isEmpty && ids.allSatisfy(selectedIds.contains)
    }

    @objc private func tapSelectRow() {
        guard selectedIds != nil, let cell = messageRow(at: selectionTap.location(in: collectionView)),
            let item = cell.item, !item.messageIds.isEmpty
        else { return }
        onToggleSelection(item.messageIds)
    }

    @objc private func dragSelectRows() {
        guard selectedIds != nil else {
            dragSelectValue = nil
            dragVisitedRows.removeAll()
            return
        }
        switch selectionDrag.state {
        case .began:
            guard let cell = messageRow(at: selectionDrag.location(in: collectionView)),
                let item = cell.item, !item.messageIds.isEmpty
            else { return }
            let target = !isItemSelected(item)
            dragSelectValue = target
            dragVisitedRows = [item.id]
            DiguesHaptics.tap()
            onSetSelection(item.messageIds, target)
        case .changed:
            guard let target = dragSelectValue,
                let cell = messageRow(at: selectionDrag.location(in: collectionView)),
                let item = cell.item, !item.messageIds.isEmpty,
                dragVisitedRows.insert(item.id).inserted
            else { return }
            DiguesHaptics.tap()
            onSetSelection(item.messageIds, target)
        default:
            dragSelectValue = nil
            dragVisitedRows.removeAll()
        }
    }

    func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        if gesture === selectionTap {
            return selectedIds != nil && messageRow(at: touch.location(in: collectionView)) != nil
        }
        if gesture === selectionDrag {
            let point = touch.location(in: collectionView)
            guard selectedIds != nil, let cell = messageRow(at: point) else { return false }
            return touch.location(in: cell).x < 48
        }
        if gesture === doubleTap {
            return shouldReceiveDoubleTap(at: touch.location(in: collectionView))
        }
        // Away from a message the swipe never sees the touch, so it can't hold up the scroll.
        return gesture !== swipe || messageRow(at: touch.location(in: collectionView)) != nil
    }

    func gestureRecognizer(
        _ gesture: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
    ) -> Bool {
        gesture === dismissTap || other === dismissTap
    }

    private static func blocksDoubleTapReaction(_ message: ChatMessage) -> Bool {
        switch BubbleContentKind(message) {
        case .call, .file, .voice, .location: true
        case .text, .media, .sticker, .emoji: false
        }
    }

    func shouldReceiveDoubleTap(at location: CGPoint) -> Bool {
        guard quickReactionProvider() != nil,
            selectedIds == nil, menu?.isShown != true, presentedViewController == nil,
            let cell = bubble(at: location),
            let rowMessage = cell.message,
            !Self.blocksDoubleTapReaction(rowMessage)
        else { return false }
        let inCell = cell.contentView.convert(location, from: collectionView)
        return cell.link(at: inCell) == nil
    }

    @objc private func doubleTapBubble() {
        handleDoubleTap(at: doubleTap.location(in: collectionView))
    }

    func handleDoubleTap(at location: CGPoint, quick: String? = nil) {
        let resolvedQuick = quick ?? quickReactionProvider()
        let now = CACurrentMediaTime()
        guard let resolvedQuick, !resolvedQuick.isEmpty,
            selectedIds == nil, menu?.isShown != true, presentedViewController == nil,
            now - lastLinkTapAt >= 0.4, now - actions.lastBubbleActionAt >= 0.4,
            let cell = bubble(at: location), let rowMessage = cell.message,
            !Self.blocksDoubleTapReaction(rowMessage)
        else { return }
        let inCell = cell.contentView.convert(location, from: collectionView)
        guard cell.link(at: inCell) == nil else { return }
        let message = cell.albumMessage(at: inCell) ?? rowMessage
        let next = ReactionUsage.quickReactionToggle(for: message, quick: resolvedQuick)
        guard actions.canReact(message, next) else { return }
        if next == nil {
            DiguesHaptics.impact(.soft)
        } else {
            DiguesHaptics.tap()
        }
        actions.react(message, next)
    }

    @objc private func tapHistory() {
        let tappedAt = CACurrentMediaTime()
        // Wait one turn so an inline link, /command or media tap runs first without the keyboard drop cancelling it.
        // Guard window covers the double-tap timeout when dismissTap waits for doubleTap to fail on a bubble.
        DispatchQueue.main.async { [weak self] in
            guard let self, lastLinkTapAt < tappedAt - 0.5, actions.lastBubbleActionAt < tappedAt - 0.5 else { return }
            UIApplication.shared.dismissKeyboard()
        }
    }

    func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
        if gesture === selectionTap || gesture === selectionDrag {
            return selectedIds != nil && menu?.isShown != true && presentedViewController == nil
        }
        if selectedIds != nil { return false }
        if gesture === dismissTap { return menu?.isShown != true && presentedViewController == nil }
        guard menu?.isShown != true, presentedViewController == nil else { return false }
        return gesture === swipe || bubble(at: gesture.location(in: collectionView)) != nil
    }

    /// Bumped on every long press; a menu still waiting for read receipts opens only for the latest one.
    private var menuRequest = 0

    func removeMessageMenu() {
        menuRequest += 1
        releasePressedBubble(animated: false)
        menu?.removeFromConversation()
        menu = nil
    }

    private func releasePressedBubble(cell: HistoryMessageCell? = nil, animated: Bool) {
        if let cell, pressedBubbleCell !== cell { return }
        pressedBubbleSnapshot = nil
        guard let target = pressedBubbleCell else { return }
        pressedBubbleCell = nil
        if animated, let frame = target.extractedFrame {
            ContextPressTransform.apply(progress: 0, transition: .ended(1), to: target.contentView.layer, targetRect: frame)
        } else {
            ContextPressTransform.resetImmediately(target.contentView.layer)
        }
    }

    private func captureBubbleSnapshot(of cell: HistoryMessageCell) {
        guard let messageId = cell.message?.id, var rect = cell.extractedFrame, let window = view.window else {
            pressedBubbleSnapshot = nil
            return
        }
        rect = rect.intersection(cell.contentView.convert(window.bounds, from: window))
        guard rect.width > 0, rect.height > 0 else {
            pressedBubbleSnapshot = nil
            return
        }
        // Captured at progress == 0 (un-squeezed) with afterScreenUpdates: false so SwiftUI corner masks and glass
        // render identically to screen without flushing a CoreAnimation commit.
        let image = UIGraphicsImageRenderer(bounds: rect).image { _ in
            cell.contentView.drawHierarchy(in: cell.contentView.bounds, afterScreenUpdates: false)
        }
        pressedBubbleSnapshot = (messageId, rect, image)
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        // A sent bubble still flying must not stay over the next screen.
        SendFlight.reset()
        MediaFlight.reset()
        actions.stickerFlight.reset()
    }

    fileprivate func cancelPrefetch() {
        prefetchWorker?.cancel()
        prefetchWorker = nil
        prefetchQueue.removeAll()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        cancelPrefetch()
        if scrollingToNewest { scrollToNewest() }
        // A sheet opened from the menu may temporarily cover the conversation.
        if menu?.host?.presentedViewController == nil { removeMessageMenu() }
    }

    private func configurePressGesture() {
        press.beginDelay = 0.18
        press.cancelMovementThreshold = 4
        press.shouldBegin = { [weak self] point in
            guard let self, selectedIds == nil, menu?.isShown != true, presentedViewController == nil,
                !collectionView.isDragging, !collectionView.isDecelerating,
                CACurrentMediaTime() - lastScrollAt >= 0.12,
                let cell = bubble(at: point), cell.bubbleFrame != nil
            else { return false }
            pressedBubbleCell = cell
            return true
        }
        press.activationProgress = { [weak self] progress, transition in
            guard let self, let cell = pressedBubbleCell else { return }
            if case .begin = transition {
                captureBubbleSnapshot(of: cell)
            }
            guard let frame = pressedBubbleSnapshot?.rect ?? cell.extractedFrame else { return }
            ContextPressTransform.apply(progress: progress, transition: transition, to: cell.contentView.layer, targetRect: frame)
            if case .ended = transition {
                pressedBubbleCell = nil
                pressedBubbleSnapshot = nil
            }
        }
        press.activated = { [weak self] gesture, location in
            guard let self else {
                gesture.cancel()
                return
            }
            holdBubble(at: location, gesture: gesture)
        }
    }

    private func holdBubble(at location: CGPoint, gesture: ContextGesture) {
        let cachedSnapshot = pressedBubbleSnapshot
        pressedBubbleSnapshot = nil
        guard let window = view.window else {
            releasePressedBubble(animated: true)
            return
        }
        // Hit-test bubble, album tiles and links without the squeeze transform so presses near a bubble edge still hit.
        // Restoring `sublayerTransform` in the same non-animating transaction avoids any visible flash.
        let heldCell = pressedBubbleCell
        let savedTransform = heldCell?.contentView.layer.sublayerTransform
        if let heldCell {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            heldCell.contentView.layer.sublayerTransform = CATransform3DIdentity
        }
        let hitCell = bubble(at: location)
        let unclippedRect = hitCell?.extractedFrame
        let inCell = hitCell.map { $0.contentView.convert(location, from: collectionView) }
        let albumHit = hitCell.flatMap { cell in inCell.flatMap { cell.albumMessage(at: $0) } }
        let linkHit = hitCell.flatMap { cell in inCell.flatMap { cell.link(at: $0) } }
        if let heldCell, let savedTransform {
            heldCell.contentView.layer.sublayerTransform = savedTransform
            CATransaction.commit()
        }
        guard let cell = hitCell, let rowMessage = cell.message, let unclippedRect, let inCell else {
            releasePressedBubble(animated: true)
            return
        }
        let pressScale = ContextPressTransform.minScale(forWidth: unclippedRect.width)
        let message = albumHit ?? rowMessage
        if let url = linkHit {
            releasePressedBubble(animated: true)
            showLinkSheet(url, from: cell, at: inCell)
            return
        }
        // Keep the visible silhouette, including its tail. Bound the snapshot by the viewport for long messages.
        let rect = unclippedRect.intersection(cell.contentView.convert(window.bounds, from: window))
        guard rect.width > 0, rect.height > 0 else {
            releasePressedBubble(animated: true)
            return
        }
        let snapshotMatches =
            cachedSnapshot.map {
                $0.messageId == rowMessage.id
                    && abs($0.rect.minX - rect.minX) < 0.5 && abs($0.rect.minY - rect.minY) < 0.5
                    && abs($0.rect.width - rect.width) < 0.5 && abs($0.rect.height - rect.height) < 0.5
            } ?? false
        let snapshot: UIImage
        if snapshotMatches, let cachedSnapshot {
            snapshot = cachedSnapshot.image
        } else {
            ContextPressTransform.resetImmediately(cell.contentView.layer)
            snapshot = UIGraphicsImageRenderer(bounds: rect).image { _ in
                cell.contentView.drawHierarchy(in: cell.contentView.bounds, afterScreenUpdates: true)
            }
        }
        let source = cell.contentView.convert(rect, to: window)
        let present = { [weak self, weak cell, weak gesture] (receipts: [MessageReadReceipt], readCount: Int?) in
            guard let self else { return }
            let activePressScale = self.pressedBubbleCell === cell ? pressScale : 1
            let menu = HistoryMessageMenu(
                message: message, actions: actions, receipts: receipts, readCount: readCount, snapshot: snapshot,
                pressScale: activePressScale,
                originalFrame: { [weak cell] in
                    guard let cell, cell.message?.id == rowMessage.id else { return source }
                    return cell.contentView.convert(rect, to: window)
                },
                setExtracted: { [weak self, weak cell] extracted in
                    guard let cell, cell.message?.id == rowMessage.id else { return }
                    if extracted {
                        if self?.pressedBubbleCell === cell { self?.pressedBubbleCell = nil }
                        ContextPressTransform.resetImmediately(cell.contentView.layer)
                    }
                    cell.setExtracted(extracted ? cell.extractedFrame : nil)
                })
            self.menu = menu
            gesture?.externalUpdated = { [weak self, weak menu] _, point in
                guard let self, let menu, let window = view.window else { return }
                menu.track(collectionView.convert(point, to: window), state: .changed)
            }
            gesture?.externalEnded = { [weak self, weak menu] pair in
                guard let self, let menu, let window = view.window else { return }
                if let (_, point) = pair {
                    menu.track(collectionView.convert(point, to: window), state: .ended)
                } else {
                    menu.track(.zero, state: .cancelled)
                }
            }
            menu.show(over: self)
            DiguesHaptics.prepareTap()
        }
        DiguesHaptics.impact(.medium)
        menuRequest += 1
        let isMultiUser = actions.isMultiUser()
        let needsReceipts = message.isOutgoing && (isMultiUser ? message.state >= 26 : message.state == 28)
        guard needsReceipts else { return present([], nil) }
        // The menu waits for the read status so its status row never changes while it is open.
        let request = menuRequest
        Task { [weak self, weak cell, actions] in
            let receipts: [MessageReadReceipt]
            let readCount: Int?
            if isMultiUser {
                receipts = []
                readCount = await actions.readReceiptCount(message)
            } else {
                receipts = await actions.readReceipts(message)
                readCount = nil
            }
            guard let self, request == menuRequest, menu == nil, view.window != nil, presentedViewController == nil else {
                if let cell { self?.releasePressedBubble(cell: cell, animated: true) }
                return
            }
            present(receipts, readCount)
        }
    }

    @objc private func dragReply() {
        let translation = swipe.translation(in: collectionView)
        if swipe.state == .began {
            cancelNewestScroll()
            var start = swipe.location(in: collectionView)
            start.x -= translation.x
            start.y -= translation.y
            swipeCell = messageRow(at: start)
            swipeMessage = swipeCell?.message
            crossedThreshold = false
            DiguesHaptics.prepareImpact(.heavy)
            // The swipe takes the touch from the long press, as a scroll does.
            press.cancel()
            let badge = HistoryReplyBadge(theme: theme)
            // Behind the rows, clipped to the horizontal safe area so the badge never peeks under a side bar.
            let host = UIView(frame: view.bounds.inset(by: horizontalInsets))
            host.clipsToBounds = true
            host.isUserInteractionEnabled = false
            host.addSubview(badge)
            view.insertSubview(host, belowSubview: collectionView)
            replyBadgeHost = host
            replyBadge = badge
        }
        guard let cell = swipeCell, let message = swipeMessage, cell.message?.id == message.id,
            let badge = replyBadge, let host = replyBadgeHost
        else {
            swipeCell?.contentView.layer.sublayerTransform = CATransform3DIdentity
            replyBadge?.removeFromSuperview()
            replyBadgeHost?.removeFromSuperview()
            swipeCell = nil
            swipeMessage = nil
            replyBadge = nil
            replyBadgeHost = nil
            return
        }
        let threshold: CGFloat = message.isOutgoing ? 60 : 45
        switch swipe.state {
        case .began, .changed:
            let distance = min(180, DiguesMotion.rubberBandingOffset(max(0, -translation.x), bandingStart: threshold))
            // Not the content view's transform: each layout pass resets its frame and undoes a translation.
            cell.contentView.layer.sublayerTransform = CATransform3DMakeTranslation(-distance, 0, 0)
            let frame = cell.convert(cell.bounds, to: host)
            let bubble = cell.contentView.convert(cell.bubbleFrame ?? cell.contentView.bounds, to: host)
            badge.center = CGPoint(x: frame.maxX + (message.isOutgoing ? 10 : -24) + 16.5 - distance, y: bubble.midY)
            badge.update(progress: distance / threshold)
            if distance >= threshold && !crossedThreshold {
                crossedThreshold = true
                DiguesHaptics.impact(.heavy)
            }
        case .ended, .cancelled, .failed:
            swipeCell = nil
            swipeMessage = nil
            replyBadge = nil
            replyBadgeHost = nil
            let row = cell.contentView.layer
            let back = CABasicAnimation(keyPath: "sublayerTransform")
            back.fromValue = row.presentation()?.sublayerTransform ?? row.sublayerTransform
            back.duration = 0.3
            back.timingFunction = CAMediaTimingFunction(controlPoints: 0.38, 0.7, 0.125, 1)
            row.sublayerTransform = CATransform3DIdentity
            row.add(back, forKey: "swipe")
            UIView.animate(
                withDuration: 0.3, delay: 0, usingSpringWithDamping: 1, initialSpringVelocity: 0,
                options: [.beginFromCurrentState, .allowUserInteraction]
            ) {
                badge.alpha = 0
                badge.transform = CGAffineTransform(scaleX: 0.2, y: 0.2)
            } completion: { _ in
                badge.removeFromSuperview()
                host.removeFromSuperview()
            }
            if swipe.state == .ended && -translation.x > threshold && cell.message?.id == message.id { actions.reply(message) }
        default: break
        }
    }

}

enum StickyDatePlacement {
    /// `dayTops`: the day rows' visual tops, top to bottom. The last one above `top` sticks there, pushed up by the
    /// next one; nil while every day row is at or below `top`.
    static func place(dayTops: [CGFloat], rowHeight: CGFloat, top: CGFloat) -> (index: Int, y: CGFloat)? {
        guard let index = dayTops.lastIndex(where: { $0 < top }) else { return nil }
        let next = dayTops.indices.contains(index + 1) ? dayTops[index + 1] : .infinity
        return (index, min(top, next - rowHeight))
    }
}

/// Read the row before UIHostingConfiguration rounds its intrinsic height. At 3x, its extra rounding
/// can grow a row by a pixel between the sizing pass and the visible cell's first layout.
private struct HistoryRowMeasurement: Layout {
    let width: CGFloat
    private let measurement = OSAllocatedUnfairLock<CGFloat?>(initialState: nil)
    var contentHeight: CGFloat? { measurement.withLock { $0 } }

    init(width: CGFloat) { self.width = width }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let size = subviews[0].sizeThatFits(ProposedViewSize(width: width, height: nil))
        measurement.withLock { $0 = size.height }
        return size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews[0].place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(width: width, height: nil))
    }
}

struct HistoryRow: View {
    @Environment(\.diguesTheme) private var theme
    @Environment(\.chatActions) private var actions
    let item: HistoryItem
    let width: CGFloat
    var regularWidth = false

    var body: some View {
        switch item {
        case .day(let date, _):
            DatePillView(date: date)
                .frame(maxWidth: .infinity)
                .frame(height: DiguesMetrics.Pills.dateRowHeight)
        case .service(let id, let text, let systemImage):
            if let parentId = actions.webxdcInfoParent(id) {
                WebxdcServicePillRow(id: id, parentId: parentId, text: text)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 4)
                    .padding(.horizontal, 16)
            } else {
                ServicePillView(text, systemImage: systemImage)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 4)
                    .padding(.horizontal, 16)
            }
        case .recovered(let message):
            VStack(alignment: .leading, spacing: 2) {
                if let author = message.author, !message.outgoing {
                    Text(author).font(DiguesTypography.messageBold()).foregroundStyle(theme.bubbles.incomingAccentText)
                }
                Text(message.text).font(DiguesTypography.messageBody())
                    .foregroundStyle(message.outgoing ? theme.bubbles.outgoingText : theme.bubbles.incomingText)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(message.outgoing ? theme.bubbles.outgoingFill : theme.bubbles.incomingFill)
            }
            .frame(maxWidth: width * 0.78, alignment: message.outgoing ? .trailing : .leading)
            .frame(maxWidth: .infinity, alignment: message.outgoing ? .trailing : .leading)
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
        case .message(
            let message, let position, let showsName, let showsAvatar, let groupColumn, _, let album,
            let burstPosition, let hidesBurstFooter):
            MessageRow(
                message: message, position: position, showsName: showsName, showsAvatar: showsAvatar,
                reservesAvatarColumn: groupColumn, containerWidth: width, regularWidth: regularWidth, album: album,
                burstPosition: burstPosition, hidesBurstFooter: hidesBurstFooter)
        case .unread:
            UnreadSeparator()
        }
    }
}

/// Full-width strip with hairlines over the wallpaper at both edges; fixed size like the date rows.
private struct UnreadSeparator: View {
    @Environment(\.diguesTheme) private var theme
    @Environment(\.displayScale) private var displayScale

    static let rowHeight =
        DiguesMetrics.Pills.unreadBannerTopMargin + DiguesMetrics.Pills.unreadBannerHeight
        + DiguesMetrics.Pills.unreadBannerBottomMargin

    var body: some View {
        let pixel = 1 / displayScale
        PixelCentered(scale: displayScale) {
            Text("Unread Messages")
                .font(DiguesTypography.unreadBanner)
                .foregroundStyle(theme.bubbles.unreadBannerText)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .frame(height: DiguesMetrics.Pills.unreadBannerHeight)
        .background {
            VStack(spacing: 0) {
                (theme.bubbles.unreadBannerStroke ?? theme.bubbles.unreadBannerBackground).frame(height: pixel)
                theme.bubbles.unreadBannerBackground
                (theme.bubbles.unreadBannerStroke ?? theme.bubbles.unreadBannerBackground).frame(height: pixel)
            }
        }
        .padding(.top, DiguesMetrics.Pills.unreadBannerTopMargin)
        .padding(.bottom, DiguesMetrics.Pills.unreadBannerBottomMargin)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

/// Places its one subview at floor((size - ceil(text size)) / 2) in pixels, as a text node is laid out.
private struct PixelCentered: Layout {
    let scale: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let text = subviews.first else { return }
        let fitted = text.sizeThatFits(ProposedViewSize(width: bounds.width, height: nil))
        let width = min(bounds.width, fitted.width.rounded(.up))
        let height = fitted.height.rounded(.up)
        func floored(_ value: CGFloat) -> CGFloat { (value * scale).rounded(.down) / scale }
        text.place(
            at: CGPoint(
                x: bounds.minX + floored((bounds.width - width) / 2), y: bounds.minY + floored((bounds.height - height) / 2)),
            anchor: .topLeading, proposal: ProposedViewSize(width: width, height: fitted.height))
    }
}

/// Tappable service pill for `WebxdcInfoMessage`: reserves its parent app's icon slot from frame one.
private struct WebxdcServicePillRow: View {
    @Environment(\.chatActions) private var actions
    let id: Int
    let parentId: Int
    let text: String

    var body: some View {
        Button {
            actions.openWebxdcInfo(id)
        } label: {
            ServicePillView(
                text,
                leadingIcon: WebxdcStore.shared.icon(accountId: actions.accountId, messageId: parentId),
                reservesLeadingIcon: true)
        }
        .buttonStyle(.pressDim)
        .task(id: parentId) {
            guard WebxdcStore.shared.icon(accountId: actions.accountId, messageId: parentId) == nil else { return }
            await WebxdcStore.shared.load(accountId: actions.accountId, messageId: parentId)
        }
    }
}

private final class HistoryCollectionView: UICollectionView {
    var didLayout: (() -> Void)?
    var willScrollForAccessibility: (() -> Void)?

    var didScrollForAccessibility: (() -> Void)?

    override func accessibilityScroll(_ direction: UIAccessibilityScrollDirection) -> Bool {
        willScrollForAccessibility?()
        let scrolled = super.accessibilityScroll(direction)
        didScrollForAccessibility?()
        return scrolled
    }

    /// Rows would otherwise take the status bar's safe area as they cross it and shift their content.
    override var safeAreaInsets: UIEdgeInsets { .zero }

    override func layoutSubviews() {
        super.layoutSubviews()
        didLayout?()
    }
}

extension EnvironmentValues {
    /// Identifies the hosted history row so status indicators don't animate across cell reuse.
    @Entry var historyRowId: String = ""
}

/// Render-server Core Animation curve for `ChatHistoryView` inset changes, paired with its SwiftUI curve.
enum HistoryInsetCurve: Equatable {
    case spring(duration: Double)
    case easeInOut(duration: Double)
    case panelExpansion

    var animation: Animation {
        switch self {
        case .spring(let duration): .spring(duration: duration, bounce: 0)
        case .easeInOut(let duration): .easeInOut(duration: duration)
        case .panelExpansion: DiguesMotion.panelExpansion
        }
    }

    @MainActor func animate(_ changes: @escaping () -> Void) {
        let animator: UIViewPropertyAnimator
        switch self {
        case .spring(let duration):
            let omega = 2 * .pi / max(0.01, duration)
            let timing = UISpringTimingParameters(
                mass: 1, stiffness: omega * omega, damping: 2 * omega, initialVelocity: .zero)
            animator = UIViewPropertyAnimator(duration: 0, timingParameters: timing)
        case .easeInOut(let duration):
            animator = UIViewPropertyAnimator(duration: duration, curve: .easeInOut)
        case .panelExpansion:
            let (c1, c2) = DiguesMotion.panelExpansionCurve
            animator = UIViewPropertyAnimator(
                duration: DiguesMotion.panelExpansionDuration, controlPoint1: c1, controlPoint2: c2)
        }
        animator.addAnimations(changes)
        animator.startAnimation()
    }
}

extension Transaction {
    /// Explicit render-server curve for `ChatHistoryView` inset transitions.
    @Entry var historyInsetCurve: HistoryInsetCurve?
}

private extension HistoryItem {
    func matches(_ other: HistoryItem) -> Bool {
        switch (self, other) {
        case let (.message(l, lp, ln, la, lg, _, lm, lsp, lhf), .message(r, rp, rn, ra, rg, _, rm, rsp, rhf)):
            l == r && lp == rp && ln == rn && la == ra && lg == rg && lm == rm && lsp == rsp && lhf == rhf
        case let (.day(lhs, _), .day(rhs, _)): lhs == rhs
        case let (.service(_, lhs, li), .service(_, rhs, ri)): lhs == rhs && li == ri
        case (.unread, .unread): true
        default: false
        }
    }
}

/// Locks onto a sideways drag after 2pt and fails just as fast on a vertical one or a drag to the right, so the scroll that
/// waits for it never feels held.
final class ReplySwipeRecognizer: UIPanGestureRecognizer {
    private var validated = false
    private var start = CGPoint.zero

    override init(target: Any? = nil, action: Selector? = nil) {
        super.init(target: target, action: action)
        maximumNumberOfTouches = 1
    }

    override func reset() {
        super.reset()
        validated = false
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesBegan(touches, with: event)
        if let touch = touches.first { start = touch.location(in: view) }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let location = touches.first?.location(in: view) else { return }
        let dx = location.x - start.x
        let dy = abs(location.y - start.y)
        if !validated {
            if dx > 0 || (dy > 2 && dy > abs(dx) * 2) {
                state = .failed
                return
            }
            validated = abs(dx) > 2 && dy * 2 < abs(dx)
        }
        if validated { super.touchesMoved(touches, with: event) }
    }
}

/// Two-band subtle progressive blur over the top edge of the chat history in Modern mode.
private final class SubtleTopBlurView: UIView {
    private final class BlurBand: UIView {
        private let effectView = UIVisualEffectView(effect: nil)
        private let maskLayer = CAGradientLayer()
        private var animator: UIViewPropertyAnimator?
        private let fraction: CGFloat

        init(fraction: CGFloat, locations: [NSNumber]) {
            self.fraction = fraction
            super.init(frame: .zero)
            isUserInteractionEnabled = false
            addSubview(effectView)
            maskLayer.colors = [
                UIColor.black.cgColor,
                UIColor.black.withAlphaComponent(0.75).cgColor,
                UIColor.black.withAlphaComponent(0.35).cgColor,
                UIColor.black.withAlphaComponent(0.08).cgColor,
                UIColor.clear.cgColor,
            ]
            maskLayer.locations = locations
            maskLayer.startPoint = CGPoint(x: 0.5, y: 0)
            maskLayer.endPoint = CGPoint(x: 0.5, y: 1)
            layer.mask = maskLayer
        }

        required init?(coder: NSCoder) { nil }

        override func layoutSubviews() {
            super.layoutSubviews()
            effectView.frame = bounds
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            maskLayer.frame = bounds
            CATransaction.commit()
        }

        isolated deinit {
            stopBlur()
        }

        func rebuildBlur() {
            stopBlur()
            effectView.effect = nil
            let next = UIViewPropertyAnimator(duration: 1, curve: .linear) { [weak effectView] in
                effectView?.effect = UIBlurEffect(style: .systemUltraThinMaterial)
            }
            next.fractionComplete = fraction
            animator = next
        }

        func stopBlur() {
            guard let animator else { return }
            if animator.state != .inactive {
                animator.stopAnimation(true)
            }
            self.animator = nil
        }
    }

    var safeAreaTop: CGFloat = 59 {
        didSet { if safeAreaTop != oldValue { setNeedsLayout() } }
    }

    private let lowerBand = BlurBand(fraction: 0.22, locations: [0, 0.35, 0.62, 0.84, 1])
    private let upperBand = BlurBand(fraction: 0.42, locations: [0, 0.30, 0.58, 0.82, 1])
    private var foregroundObserver: NSObjectProtocol?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        accessibilityElementsHidden = true
        backgroundColor = .clear
        addSubview(lowerBand)
        addSubview(upperBand)
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
            self.rebuildBlurs()
        }
    }

    required init?(coder: NSCoder) { nil }

    override func willMove(toWindow newWindow: UIWindow?) {
        super.willMove(toWindow: newWindow)
        if newWindow == nil {
            lowerBand.stopBlur()
            upperBand.stopBlur()
            if let foregroundObserver {
                NotificationCenter.default.removeObserver(foregroundObserver)
                self.foregroundObserver = nil
            }
        }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil else { return }
        rebuildBlurs()
        if foregroundObserver == nil {
            foregroundObserver = NotificationCenter.default.addObserver(
                forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.rebuildBlurs() }
            }
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        lowerBand.frame = bounds
        upperBand.frame = CGRect(
            x: 0, y: 0, width: bounds.width, height: min(bounds.height, safeAreaTop + 14))
    }

    private func rebuildBlurs() {
        lowerBand.rebuildBlur()
        upperBand.rebuildBlur()
    }
}
