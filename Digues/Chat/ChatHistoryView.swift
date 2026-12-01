import Chatmail
import SafariServices
import SwiftUI
import UIKit
import os

/// Chat history as an inverted list: offset 0 is the newest message, so entering a chat, short
/// histories and incoming messages all stay pinned to the composer without scroll fix-ups.
/// UIKit because SwiftUI can't keep the anchor when older pages are added.
struct ChatHistoryView: UIViewControllerRepresentable {
    let items: [HistoryItem]
    /// Bars the history scrolls under: nav bar on top, composer (and keyboard) at the bottom.
    let topInset: CGFloat
    let bottomInset: CGFloat
    let actions: ChatActions
    /// Set to a message id to scroll to it; the view resets it to nil when done.
    @Binding var jumpTarget: Int?
    /// The items stop short of the newest message (a jump into older history).
    var hasNewer = false
    /// A user scroll ended at the items' newest end.
    var onReachEnd: () -> Void = {}
    /// The scroll-to-newest button was tapped.
    var onShowNewest: () -> Void = {}

    func makeUIViewController(context: Context) -> ChatHistoryViewController { ChatHistoryViewController() }

    static func dismantleUIViewController(_ controller: ChatHistoryViewController, coordinator: Void) {
        controller.removeMessageMenu()
    }

    func updateUIViewController(_ controller: ChatHistoryViewController, context: Context) {
        controller.actions = actions
        controller.theme = context.environment.diguesTheme
        controller.appOpenURL = context.environment.openURL
        controller.onReachEnd = onReachEnd
        controller.onShowNewest = onShowNewest
        controller.setInsets(top: topInset, bottom: bottomInset)
        controller.apply(items, hasNewer: hasNewer, jumpTarget: $jumpTarget)
    }
}

final class ChatHistoryViewController: UIViewController, UICollectionViewDelegateFlowLayout, UIGestureRecognizerDelegate {
    private struct RowGeometry: Equatable {
        let width: CGFloat
        let scale: CGFloat
        let regularWidth: Bool
        /// Rows are measured off-screen, so the text size goes into the measurement and its cache key.
        let dynamicTypeSize: DynamicTypeSize

        @MainActor init(_ list: UICollectionView) {
            width = list.bounds.width
            scale = max(1, list.traitCollection.displayScale)
            regularWidth = list.traitCollection.horizontalSizeClass == .regular
            dynamicTypeSize = DynamicTypeSize(list.traitCollection.preferredContentSizeCategory) ?? .large
        }
    }

    private var collectionView: HistoryCollectionView!
    private var orderedIds: [String] = []
    private var rowHeights: [String: CGFloat] = [:]
    private var measuredGeometry: RowGeometry?
    private var sizingView: (UIView & UIContentView)?
    private var readingAnchor: (id: String, displacement: CGFloat)?
    private var scrollingToNewest = false
    private var hasNewer = false
    /// The button was tapped on a page that stops short: pin to the newest once it arrives.
    private var returningToNewest = false
    var onReachEnd: () -> Void = {}
    var onShowNewest: () -> Void = {}
    private var dataSource: UICollectionViewDiffableDataSource<Int, String>!
    private var itemsById: [String: HistoryItem] = [:]
    var actions = ChatActions()
    /// RootView's handler: Delta Chat invites, fingerprints and mailto go to the app, not Safari or Mail.
    var appOpenURL: OpenURLAction?
    var theme = DiguesTheme.classic {
        didSet { if theme != oldValue { refreshPresentation = true } }
    }
    private var refreshPresentation = false
    private var displayedGeometry: RowGeometry?
    private let newest = UIButton(type: .system)
    private var newestBottom: NSLayoutConstraint!
    private var newestTrailing: NSLayoutConstraint!
    private var showsNewest = false
    private var generation = 0
    private let press = UILongPressGestureRecognizer()
    private let swipe = UIPanGestureRecognizer()
    /// A tap anywhere in the history closes the keyboard; it never takes the touch from buttons, links or bubbles.
    private let dismissTap = UITapGestureRecognizer()
    private weak var swipeCell: HistoryMessageCell?
    private var swipeMessage: ChatMessage?
    private var replyBadge: HistoryReplyBadge?
    private var crossedThreshold = false
    private weak var menu: HistoryMessageMenu?
    private var pressOrigin = CGPoint.zero
    private var scrubbing = false
    private var didInitialApply = false
    /// The day pill pinned under the navigation bar while that day's in-list pill is scrolled above it.
    private var stickyDate: (UIView & UIContentView)?
    private var stickyDay: (id: String, theme: DiguesTheme)?
    private var navigationInset: CGFloat = 0
    private var deceleratingAfterDrag = false
    private var stickyFlashTimer: Timer?
    private static let flip = CGAffineTransform(scaleX: 1, y: -1)
    private static let gap: CGFloat = 8
    /// The last row supplies the rest of the gap above the composer through its cluster and paint insets.
    private static let bottomGap: CGFloat = 11

    override func viewDidLoad() {
        super.viewDidLoad()
        // A new text size changes RowGeometry; the next layout pass re-measures every row.
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (controller: Self, _) in
            controller.view.setNeedsLayout()
        }
        let layout = UICollectionViewFlowLayout()
        layout.minimumLineSpacing = 0
        layout.minimumInteritemSpacing = 0
        layout.sectionInsetReference = .fromContentInset
        collectionView = HistoryCollectionView(frame: view.bounds, collectionViewLayout: layout)
        collectionView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        collectionView.backgroundColor = .clear
        collectionView.keyboardDismissMode = .interactive
        collectionView.contentInsetAdjustmentBehavior = .never
        // setInsets already counts the bars; the system would add the safe area on top and float the indicator.
        collectionView.automaticallyAdjustsScrollIndicatorInsets = false
        collectionView.transform = Self.flip
        // System scroll-edge blur doesn't understand the flipped list and fogs the whole history.
        collectionView.topEdgeEffect.isHidden = true
        collectionView.bottomEdgeEffect.isHidden = true
        view.addSubview(collectionView)

        collectionView.didLayout = { [weak self] in
            self?.restoreAnchor()
            self?.updateStickyDate()
        }
        collectionView.delegate = self
        swipe.addTarget(self, action: #selector(dragReply))
        swipe.delegate = self
        swipe.maximumNumberOfTouches = 1
        collectionView.addGestureRecognizer(swipe)
        collectionView.panGestureRecognizer.require(toFail: swipe)
        press.minimumPressDuration = 0.32
        press.addTarget(self, action: #selector(holdBubble))
        press.delegate = self
        collectionView.addGestureRecognizer(press)
        dismissTap.addTarget(self, action: #selector(tapHistory))
        dismissTap.cancelsTouchesInView = false
        dismissTap.delegate = self
        collectionView.addGestureRecognizer(dismissTap)
        configureNewestButton()

        let cell = UICollectionView.CellRegistration<HistoryMessageCell, String> { [weak self] cell, _, id in
            guard let self, let item = itemsById[id] else { return }
            cell.item = item
            let geometry = RowGeometry(collectionView)
            cell.contentConfiguration = UIHostingConfiguration {
                HistoryRow(item: item, width: geometry.width, regularWidth: geometry.regularWidth)
                    .fixedSize(horizontal: false, vertical: true)
                    .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { [weak self] height in
                        self?.updateHeight(height, for: id, geometry: geometry)
                    }
                    .environment(\.chatActions, actions)
                    .environment(\.diguesTheme, theme)
                    .environment(
                        \.openURL,
                        OpenURLAction { [weak self] url in
                            self?.open(url)
                            return .handled
                        })
            }.margins(.all, 0).minSize(width: 0, height: 0)
            cell.backgroundConfiguration = .clear()
            cell.contentView.alpha = 1
            if cell !== swipeCell { cell.contentView.transform = Self.flip }
        }
        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { view, indexPath, id in
            view.dequeueConfiguredReusableCell(using: cell, for: indexPath, item: id)
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        if showsNewest { positionNewestButton() }
        guard dataSource != nil, collectionView.bounds.width > 0 else { return }
        let geometry = RowGeometry(collectionView)
        let previous = displayedGeometry
        displayedGeometry = geometry
        guard let previous, previous != geometry else { return }
        var snapshot = dataSource.snapshot()
        snapshot.reconfigureItems(snapshot.itemIdentifiers)
        collectionView.collectionViewLayout.invalidateLayout()
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    // Measure new or edited rows at their actual width. Estimates in an inverted list can move the
    // viewport a second time after UIKit commits an insertion or centres a distant quote.
    func collectionView(
        _ collectionView: UICollectionView, layout collectionViewLayout: UICollectionViewLayout,
        sizeForItemAt indexPath: IndexPath
    ) -> CGSize {
        let geometry = RowGeometry(collectionView)
        let width = geometry.width
        if measuredGeometry != geometry {
            rowHeights.removeAll()
            measuredGeometry = geometry
        }
        guard orderedIds.indices.contains(indexPath.item), let item = itemsById[orderedIds[indexPath.item]] else {
            return CGSize(width: width, height: 1)
        }
        if let height = rowHeights[item.id] { return CGSize(width: width, height: height) }
        // Date rows have a fixed outer frame, regardless of the label or content size category.
        if case .day = item { return CGSize(width: width, height: DiguesMetrics.Pills.dateRowHeight) }
        let measurement = HistoryRowMeasurement(width: width)
        let config = UIHostingConfiguration {
            measurement {
                HistoryRow(item: item, width: width, regularWidth: geometry.regularWidth)
                    .environment(\.displayScale, geometry.scale)
                    .environment(\.dynamicTypeSize, geometry.dynamicTypeSize)
                    .environment(\.diguesTheme, theme)
                    .environment(\.chatActions, actions)
            }
        }.margins(.all, 0).minSize(width: 0, height: 0)
        if let sizingView {
            sizingView.configuration = config
        } else {
            sizingView = config.makeContentView()
        }
        let proposal = CGSize(width: width, height: UIView.layoutFittingCompressedSize.height)
        let fit = sizingView?.systemLayoutSizeFitting(
            proposal, withHorizontalFittingPriority: .required,
            verticalFittingPriority: .fittingSizeLevel)
        let height = max(1, Self.pixelHeight(measurement.contentHeight ?? fit?.height ?? 1, scale: geometry.scale))
        rowHeights[item.id] = height
        return CGSize(width: width, height: height)
    }

    /// Media with unknown dimensions can acquire a new intrinsic height after its thumbnail loads.
    private func updateHeight(_ measured: CGFloat, for id: String, geometry: RowGeometry) {
        let height = Self.pixelHeight(measured, scale: geometry.scale)
        guard geometry == measuredGeometry, height > 0, let previous = rowHeights[id], previous != height else { return }
        rowHeights[id] = height
        // A row that grows below the viewport (newer, so earlier in the flipped list) would push what the reader
        // sees; shift the offset with it. Visible rows grow upwards with the list's own animation.
        let pinned = isAtNewest
        var shift: CGFloat = 0
        if !pinned, let index = dataSource.indexPath(for: id),
            let frame = collectionView.layoutAttributesForItem(at: index)?.frame,
            frame.maxY <= collectionView.contentOffset.y + collectionView.contentInset.top
        {
            shift = height - previous
        }
        let visible = collectionView.indexPathsForVisibleItems.contains { dataSource.itemIdentifier(for: $0) == id }
        let animate = visible && shift == 0 && view.window != nil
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
    private func animateHeightChanges(_ changes: [String: (from: CGFloat, to: CGFloat)], previous bottoms: [String: CGFloat]) {
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        let duration = DiguesHistoryMotion.heightChange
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
                layer.add(
                    DiguesHistoryMotion.listSpring(keyPath: "position.y", from: -shift, duration: duration), forKey: "height.y")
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
            let grow = DiguesHistoryMotion.listSpring(keyPath: "bounds.size.height", from: previous - height, duration: duration)
            CATransaction.begin()
            CATransaction.setCompletionBlock { [weak cell] in if cell?.layer.mask === mask { cell?.layer.mask = nil } }
            mask.add(grow, forKey: "grow")
            CATransaction.commit()
        }
    }

    /// Web links open in an in-app browser; other schemes (mailto, tel) go to the system.
    private func open(_ url: URL) {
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
            present(alert, animated: true)
        case nil:
            openTarget(url)
        }
    }

    private func openTarget(_ url: URL) {
        if DeepLink(url) != nil, let appOpenURL {
            appOpenURL(url)
        } else if ["http", "https"].contains(url.scheme?.lowercased()) {
            UIApplication.shared.dismissKeyboard()
            present(SFSafariViewController(url: url), animated: true)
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
    func setInsets(top: CGFloat, bottom: CGFloat) {
        loadViewIfNeeded()
        navigationInset = top
        let insets = UIEdgeInsets(top: bottom + Self.bottomGap, left: 0, bottom: top + Self.gap, right: 0)
        guard collectionView.contentInset != insets else { return }
        let pinned = isAtNewest
        let shift = insets.top - collectionView.contentInset.top
        newestBottom.constant = -bottom - 20
        collectionView.contentInset = insets
        collectionView.verticalScrollIndicatorInsets = UIEdgeInsets(top: bottom, left: 0, bottom: top, right: 0)
        // Keep what the reader sees glued to the composer as the keyboard or composer height changes.
        // A drag (interactive keyboard dismissal) already moves the content.
        if pinned {
            scrollToNewest()
        } else if shift != 0, !collectionView.isTracking {
            collectionView.contentOffset.y = clampedOffset(collectionView.contentOffset.y - shift)
        }
    }

    func apply(_ items: [HistoryItem], hasNewer: Bool = false, jumpTarget: Binding<Int?>) {
        generation += 1
        let currentGeneration = generation
        let ids = items.reversed().map(\.id)
        let existing = dataSource.snapshot().itemIdentifiers
        let changed = items.compactMap { item -> String? in
            guard let previous = itemsById[item.id], refreshPresentation || !item.matches(previous) else { return nil }
            return item.id
        }
        refreshPresentation = false
        let target = jumpTarget.wrappedValue
        let leftPage = self.hasNewer || hasNewer
        if existing != ids || !changed.isEmpty {
            let returned = returningToNewest && !hasNewer
            if returned { returningToNewest = false }
            // At the end of a page that stops short, newer rows go below what the reader sees.
            let pinned = returned || (isAtNewest && !self.hasNewer)
            itemsById = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { _, new in new })
            if !pinned && !scrollingToNewest {
                if readingAnchor.flatMap({ itemsById[$0.id] }) == nil {
                    readingAnchor = visibleAnchor()
                }
            } else {
                readingAnchor = nil
            }

            orderedIds = ids
            // A reaction or an edit on a row on screen changes its height in place: animate it like a link preview.
            let resizing = existing == ids && view.window != nil && !collectionView.isDragging && !collectionView.isDecelerating
            let oldHeights = resizing ? changed.reduce(into: [String: CGFloat]()) { $0[$1] = rowHeights[$1] } : [:]
            let bottomsBefore = oldHeights.isEmpty ? [:] : visibleBubbleBottoms()
            for id in changed { rowHeights.removeValue(forKey: id) }
            rowHeights = rowHeights.filter { itemsById[$0.key] != nil }
            collectionView.collectionViewLayout.invalidateLayout()
            var snapshot = NSDiffableDataSourceSnapshot<Int, String>()
            snapshot.appendSections([0])
            snapshot.appendItems(ids)
            snapshot.reconfigureItems(changed)
            // New rows at the newest end while pinned: insertion motion instead of a cross-fade.
            let known = Set(existing)
            let inserted = Array(ids.prefix { !known.contains($0) })
            let animate =
                didInitialApply && pinned && view.window != nil && !existing.isEmpty
                && !inserted.isEmpty && inserted.count <= 3
            didInitialApply = didInitialApply || !ids.isEmpty
            let before = animate ? visibleBubbleBottoms() : [:]
            dataSource.apply(snapshot, animatingDifferences: false)
            // On entry the newest offset depends only on the inset. UIKit will lay out the
            // cells with the rest of the destination before it presents the first frame.
            if !existing.isEmpty || !pinned { collectionView.layoutIfNeeded() }
            // A jump's page replaced every row on screen: start from its newest end.
            if pinned || (leftPage && !existing.isEmpty && !scrollingToNewest && readingAnchor == nil) {
                scrollToNewest()
            } else {
                restoreAnchor()
            }
            if animate {
                collectionView.layoutIfNeeded()
                animateInsertion(of: Set(inserted), previous: before)
            } else if !oldHeights.isEmpty {
                collectionView.layoutIfNeeded()
                let changes = oldHeights.reduce(into: [String: (from: CGFloat, to: CGFloat)]()) { result, entry in
                    if let height = rowHeights[entry.key], height != entry.value { result[entry.key] = (entry.value, height) }
                }
                if !changes.isEmpty { animateHeightChanges(changes, previous: bottomsBefore) }
            }
            if collectionView.isDragging || collectionView.isDecelerating { readingAnchor = nil }
        }
        self.hasNewer = hasNewer
        updateNewestButton()
        if let target {
            // New rows with the target: scroll before this frame, so their newest end never shows.
            let jumped = existing != ids && jump(to: target)
            DispatchQueue.main.async { [weak self] in
                guard let self, generation == currentGeneration, jumpTarget.wrappedValue == target else { return }
                // An older target isn't loaded yet; the store loads it (ChatStore.include) and the next apply jumps.
                if jumped || jump(to: target) { jumpTarget.wrappedValue = nil }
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
    private func animateInsertion(of inserted: Set<String>, previous: [String: CGFloat]) {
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
            if case let .message(message, _, _, _, _, _) = item { return message.isOutgoing }
            return false
        }
        let keyboard = view.keyboardLayoutGuide.layoutFrame.height
        let fieldBottom = view.bounds.height - max(keyboard, view.window?.safeAreaInsets.bottom ?? 0) - 8
        let fieldLeading = DiguesMetrics.Composer.horizontalEdgeInset + 40 + DiguesMetrics.Composer.elementGap
        for case let cell as HistoryMessageCell in collectionView.visibleCells {
            guard let id = cell.item?.id else { continue }
            let layer = cell.layer
            layer.removeAnimation(forKey: "insertion.y")
            layer.removeAnimation(forKey: "insertion.x")
            if inserted.contains(id), sent, let frame = cell.bubbleFrame {
                let bubble = cell.contentView.convert(frame, to: view)
                layer.add(
                    DiguesHistoryMotion.curve(
                        keyPath: "position.y", from: -(fieldBottom - bubble.maxY),
                        duration: DiguesHistoryMotion.sendDuration, timing: DiguesHistoryMotion.sendVertical),
                    forKey: "insertion.y")
                layer.add(
                    DiguesHistoryMotion.curve(
                        keyPath: "position.x", from: fieldLeading - bubble.minX,
                        duration: DiguesHistoryMotion.sendDuration, timing: DiguesHistoryMotion.sendHorizontal),
                    forKey: "insertion.x")
            } else if sent {
                layer.add(
                    DiguesHistoryMotion.curve(
                        keyPath: "position.y", from: -shift, duration: DiguesHistoryMotion.sendDuration,
                        timing: DiguesHistoryMotion.sendVertical), forKey: "insertion.y")
            } else {
                let offset =
                    inserted.contains(id) ? max(shift, cell.bounds.height * DiguesHistoryMotion.insertionOffsetFactor) : shift
                layer.add(
                    DiguesHistoryMotion.listSpring(
                        keyPath: "position.y", from: -offset, duration: DiguesHistoryMotion.insertionDuration),
                    forKey: "insertion.y")
            }
        }
    }

    private func visibleAnchor() -> (id: String, displacement: CGFloat)? {
        let center = collectionView.bounds.midY
        let nearest = collectionView.visibleCells.compactMap { $0 as? HistoryMessageCell }
            .filter { cell in cell.item.map { itemsById[$0.id] != nil } == true }
            .min { abs($0.frame.midY - center) < abs($1.frame.midY - center) }
        guard let cell = nearest, let id = cell.item?.id else { return nil }
        return (id, cell.frame.minY - collectionView.contentOffset.y)
    }

    /// Self-sizing attributes can settle on a later layout pass after a new row arrives.
    private func restoreAnchor() {
        guard let anchor = readingAnchor, let index = dataSource.indexPath(for: anchor.id),
            let frame = collectionView.layoutAttributesForItem(at: index)?.frame
        else { return }
        let offset = clampedOffset(frame.minY - anchor.displacement)
        if abs(offset - collectionView.contentOffset.y) > 0.25 { collectionView.contentOffset.y = offset }
    }

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        readingAnchor = nil
        scrollingToNewest = false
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
        let days: [(id: String, date: Date, top: CGFloat)] = orderedIds.indices.reversed().compactMap { index in
            guard case .day(let date, _)? = itemsById[orderedIds[index]],
                let frame = collectionView.layoutAttributesForItem(at: IndexPath(item: index, section: 0))?.frame
            else { return nil }
            return (orderedIds[index], date, collectionView.convert(frame, to: view).minY)
        }
        let placement = StickyDatePlacement.place(
            dayTops: days.map(\.top), rowHeight: DiguesMetrics.Pills.dateRowHeight,
            top: navigationInset)
        for case let cell as HistoryMessageCell in collectionView.visibleCells {
            cell.contentView.alpha = placement.map { cell.item?.id == days[$0.index].id } == true ? 0 : 1
        }
        guard let placement else {
            stickyDate?.isHidden = true
            return
        }
        let day = days[placement.index]
        let configuration = UIHostingConfiguration {
            HistoryRow(item: .day(day.date, firstMessageId: 0), width: view.bounds.width).environment(\.diguesTheme, theme)
        }.margins(.all, 0)
        let pill: UIView & UIContentView
        if let stickyDate {
            pill = stickyDate
        } else {
            pill = configuration.makeContentView()
            pill.isUserInteractionEnabled = false
            view.insertSubview(pill, belowSubview: newest)
            stickyDate = pill
            stickyDay = (day.id, theme)
        }
        if stickyDay?.id != day.id || stickyDay?.theme != theme {
            stickyDay = (day.id, theme)
            pill.configuration = configuration
        }
        pill.isHidden = false
        pill.frame = CGRect(x: 0, y: placement.y, width: view.bounds.width, height: DiguesMetrics.Pills.dateRowHeight)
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

    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) { scrollingToNewest = false }

    private var isAtNewest: Bool { collectionView.contentOffset.y <= -collectionView.contentInset.top + 2 }

    private func clampedOffset(_ offset: CGFloat) -> CGFloat {
        max(
            -collectionView.contentInset.top,
            min(
                collectionView.contentSize.height - collectionView.bounds.height
                    + collectionView.contentInset.bottom, offset))
    }

    private func scrollToNewest(animated: Bool = false) {
        readingAnchor = nil
        scrollingToNewest = animated
        collectionView.setContentOffset(CGPoint(x: 0, y: -collectionView.contentInset.top), animated: animated)
    }

    private func configureNewestButton() {
        var config = UIButton.Configuration.glass()
        config.image = UIImage(
            systemName: "chevron.down", withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .semibold))
        config.baseForegroundColor = .label
        config.contentInsets = .zero
        newest.configuration = config
        newest.accessibilityLabel = String(localized: "Scroll to newest message")
        newest.addAction(UIAction { [weak self] _ in self?.showNewestRows() }, for: .touchUpInside)
        newest.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(newest)
        newestBottom = newest.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -20)
        newestTrailing = newest.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -8)
        NSLayoutConstraint.activate([
            newest.widthAnchor.constraint(equalToConstant: 40), newest.heightAnchor.constraint(equalToConstant: 40),
            newestTrailing, newestBottom,
        ])
        newest.isHidden = true
        newest.alpha = 0
        newest.transform = CGAffineTransform(scaleX: 0.2, y: 0.2)
    }

    private func showNewestRows() {
        if hasNewer { returningToNewest = true } else { scrollToNewest(animated: true) }
        onShowNewest()
    }

    private func positionNewestButton() {
        let bottomInset = max(view.window?.safeAreaInsets.bottom ?? 0, view.keyboardLayoutGuide.layoutFrame.height)
        let compactBottom = bottomInset <= 32
        newestTrailing.constant = traitCollection.userInterfaceIdiom == .phone && compactBottom ? -26 : -8
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        updateStickyDate(animated: true)
        updateNewestButton()
    }

    private func updateNewestButton() {
        let show = hasNewer || collectionView.contentOffset.y + collectionView.contentInset.top >= 40
        guard show != showsNewest else { return }
        showsNewest = show
        if show { positionNewestButton() }
        newest.isHidden = false
        newest.isUserInteractionEnabled = show
        UIView.animate(
            withDuration: 0.3, delay: 0, usingSpringWithDamping: 1, initialSpringVelocity: 0,
            options: [.beginFromCurrentState, .allowUserInteraction]
        ) {
            self.newest.alpha = show ? 1 : 0
            self.newest.transform = show ? .identity : CGAffineTransform(scaleX: 0.2, y: 0.2)
        } completion: { _ in
            self.newest.isHidden = !self.showsNewest
        }
    }

    @discardableResult private func jump(to id: Int) -> Bool {
        // A sent message keeps its pending row's key, so look the row up by message id.
        let key = itemsById.first { if case .message(let message, _, _, _, _, _) = $0.value { message.id == id } else { false } }?
            .key
        guard let index = dataSource.indexPath(for: key ?? "msg-\(id)") else { return false }
        readingAnchor = nil
        scrollingToNewest = false
        collectionView.scrollToItem(at: index, at: .centeredVertically, animated: false)
        collectionView.layoutIfNeeded()
        if let frame = collectionView.layoutAttributesForItem(at: index)?.frame {
            let viewportCenter =
                (collectionView.bounds.height + collectionView.contentInset.top - collectionView.contentInset.bottom) / 2
            collectionView.contentOffset.y = clampedOffset(frame.midY - viewportCenter)
            collectionView.layoutIfNeeded()
        }
        (collectionView.cellForItem(at: index) as? HistoryMessageCell)?.flash(theme: theme)
        return true
    }

    private func bubble(at point: CGPoint) -> HistoryMessageCell? {
        guard let index = collectionView.indexPathForItem(at: point),
            let cell = collectionView.cellForItem(at: index) as? HistoryMessageCell,
            // A pending row (negative id) has no core message yet: no menu or swipe-to-reply on it.
            (cell.message?.id ?? 0) > 0, let frame = cell.bubbleFrame,
            frame.contains(cell.contentView.convert(point, from: collectionView))
        else { return nil }
        return cell
    }

    func gestureRecognizer(
        _ gesture: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
    ) -> Bool {
        gesture === dismissTap || other === dismissTap
    }

    @objc private func tapHistory() { UIApplication.shared.dismissKeyboard() }

    func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
        if gesture === dismissTap { return menu?.parent == nil && presentedViewController == nil }
        var point = gesture.location(in: collectionView)
        if gesture === swipe {
            let velocity = swipe.velocity(in: view)
            guard velocity.x < -abs(velocity.y) * 1.3 else { return false }
            let translation = swipe.translation(in: collectionView)
            point.x -= translation.x
            point.y -= translation.y
        }
        return menu?.parent == nil && presentedViewController == nil && bubble(at: point) != nil
    }

    func removeMessageMenu() {
        menu?.removeFromConversation()
        menu = nil
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        // A sheet opened from the menu may temporarily cover the conversation.
        if menu?.parent?.presentedViewController == nil { removeMessageMenu() }
    }

    @objc private func holdBubble() {
        if press.state != .began {
            if let menu {
                let point = press.location(in: menu.view)
                if hypot(point.x - pressOrigin.x, point.y - pressOrigin.y) > 8 { scrubbing = true }
                if scrubbing { menu.track(point, state: press.state) }
            }
            return
        }
        guard let cell = bubble(at: press.location(in: collectionView)), let message = cell.message,
            var rect = cell.bubbleFrame, let window = view.window
        else { return }
        let inCell = cell.contentView.convert(press.location(in: collectionView), from: collectionView)
        if let url = cell.link(at: inCell) {
            showLinkSheet(url, from: cell, at: inCell)
            return
        }
        // Keep the visible silhouette, including its tail. Bound the snapshot by the viewport for long messages.
        rect = rect.intersection(cell.contentView.convert(window.bounds, from: window))
        guard rect.width > 0, rect.height > 0 else { return }
        let snapshot = UIGraphicsImageRenderer(size: rect.size).image { context in
            context.cgContext.translateBy(x: -rect.minX, y: -rect.minY)
            cell.contentView.layer.render(in: context.cgContext)
        }
        let source = cell.contentView.convert(rect, to: window)
        let menu = HistoryMessageMenu(
            message: message, actions: actions, snapshot: snapshot,
            originalFrame: { [weak cell] in
                guard let cell, cell.message?.id == message.id else { return source }
                return cell.contentView.convert(rect, to: window)
            },
            setExtracted: { [weak cell] extracted in
                guard let cell, cell.message?.id == message.id else { return }
                cell.setExtracted(extracted ? cell.bubbleFrame : nil)
            })
        DiguesHaptics.impact(.light)
        scrubbing = false
        pressOrigin = press.location(in: window)
        self.menu = menu
        menu.show(over: self)
    }

    @objc private func dragReply() {
        let translation = swipe.translation(in: collectionView)
        if swipe.state == .began {
            var start = swipe.location(in: collectionView)
            start.x -= translation.x
            start.y -= translation.y
            swipeCell = bubble(at: start)
            swipeMessage = swipeCell?.message
            crossedThreshold = false
            let badge = HistoryReplyBadge()
            badge.alpha = 0
            view.insertSubview(badge, belowSubview: newest)
            replyBadge = badge
        }
        guard let cell = swipeCell, let message = swipeMessage, cell.message?.id == message.id,
            let badge = replyBadge
        else {
            swipeCell?.contentView.transform = Self.flip
            replyBadge?.removeFromSuperview()
            swipeCell = nil
            swipeMessage = nil
            replyBadge = nil
            return
        }
        let threshold: CGFloat = message.isOutgoing ? 60 : 45
        switch swipe.state {
        case .began, .changed:
            let distance = min(180, DiguesMotion.rubberBandingOffset(max(0, -translation.x), bandingStart: threshold))
            cell.contentView.transform = Self.flip.translatedBy(x: -distance, y: 0)
            let frame = cell.convert(cell.bounds, to: view)
            badge.center = CGPoint(x: frame.maxX + (message.isOutgoing ? 10 : -24) + 16.5 - distance, y: frame.midY)
            badge.update(progress: distance / threshold)
            if distance >= threshold && !crossedThreshold {
                crossedThreshold = true
                DiguesHaptics.impact(.heavy)
                badge.pop()
            }
        case .ended, .cancelled, .failed:
            swipeCell = nil
            swipeMessage = nil
            replyBadge = nil
            UIView.animate(
                withDuration: 0.3, delay: 0, usingSpringWithDamping: 1, initialSpringVelocity: 0,
                options: [.beginFromCurrentState, .allowUserInteraction]
            ) {
                cell.contentView.transform = Self.flip
                badge.alpha = 0
                badge.transform = CGAffineTransform(scaleX: 0.2, y: 0.2)
            } completion: { _ in
                badge.removeFromSuperview()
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
    let item: HistoryItem
    let width: CGFloat
    var regularWidth = false

    var body: some View {
        switch item {
        case .day(let date, _):
            DatePillView(date: date)
                .frame(maxWidth: .infinity)
                .frame(height: DiguesMetrics.Pills.dateRowHeight)
        case .service(_, let text):
            ServicePillView(text)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 4)
                .padding(.horizontal, 16)
        case .message(let message, let position, let showsName, let showsAvatar, let groupColumn, _):
            MessageRow(
                message: message, position: position, showsName: showsName, showsAvatar: showsAvatar,
                reservesAvatarColumn: groupColumn, containerWidth: width, regularWidth: regularWidth)
        }
    }
}

private final class HistoryCollectionView: UICollectionView {
    var didLayout: (() -> Void)?

    /// Rows would otherwise take the status bar's safe area as they cross it and shift their content.
    override var safeAreaInsets: UIEdgeInsets { .zero }

    override func layoutSubviews() {
        super.layoutSubviews()
        didLayout?()
    }
}

private extension HistoryItem {
    func matches(_ other: HistoryItem) -> Bool {
        switch (self, other) {
        case let (.message(l, lp, ln, la, lg, _), .message(r, rp, rn, ra, rg, _)):
            l == r && lp == rp && ln == rn && la == ra && lg == rg
        case let (.day(lhs, _), .day(rhs, _)): lhs == rhs
        case let (.service(_, lhs), .service(_, rhs)): lhs == rhs
        default: false
        }
    }
}
