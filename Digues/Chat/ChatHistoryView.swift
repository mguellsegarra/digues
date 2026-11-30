import Chatmail
import SafariServices
import SwiftUI
import UIKit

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

    func makeUIViewController(context: Context) -> ChatHistoryViewController { ChatHistoryViewController() }

    func updateUIViewController(_ controller: ChatHistoryViewController, context: Context) {
        controller.actions = actions
        controller.theme = context.environment.diguesTheme
        controller.appOpenURL = context.environment.openURL
        controller.setInsets(top: topInset, bottom: bottomInset)
        controller.apply(items, jumpTarget: $jumpTarget)
    }
}

final class ChatHistoryViewController: UIViewController, UICollectionViewDelegateFlowLayout, UIGestureRecognizerDelegate {
    private var collectionView: HistoryCollectionView!
    private var orderedIds: [String] = []
    private var rowHeights: [String: CGFloat] = [:]
    private var measuredWidth: CGFloat = 0
    private var sizingView: (UIView & UIContentView)?
    private var readingAnchor: (id: String, displacement: CGFloat)?
    private var scrollingToNewest = false
    private var dataSource: UICollectionViewDiffableDataSource<Int, String>!
    private var itemsById: [String: HistoryItem] = [:]
    var actions = ChatActions()
    /// RootView's handler: Delta Chat invites, fingerprints and mailto go to the app, not Safari or Mail.
    var appOpenURL: OpenURLAction?
    var theme = DiguesTheme.classic {
        didSet { if theme != oldValue { refreshPresentation = true } }
    }
    private var refreshPresentation = false
    private var displayedWidth: CGFloat = 0
    private let newest = UIButton(type: .system)
    private var newestBottom: NSLayoutConstraint!
    private var newestTrailing: NSLayoutConstraint!
    private var showsNewest = false
    private var generation = 0
    private let press = UILongPressGestureRecognizer()
    private let swipe = UIPanGestureRecognizer()
    private weak var swipeCell: HistoryMessageCell?
    private var swipeMessage: ChatMessage?
    private var replyBadge: HistoryReplyBadge?
    private var crossedThreshold = false
    private weak var menu: HistoryMessageMenu?
    private var pressOrigin = CGPoint.zero
    private var scrubbing = false
    private var didInitialApply = false
    private static let flip = CGAffineTransform(scaleX: 1, y: -1)
    private static let gap: CGFloat = 8
    /// 16pt between the newest bubble and the input field (bottom inset + 11); the composer
    /// bar here adds no top padding of its own above the field, so the list adds the difference.
    private static let bottomGap: CGFloat = 14

    override func viewDidLoad() {
        super.viewDidLoad()
        let layout = UICollectionViewFlowLayout()
        layout.minimumLineSpacing = 0
        layout.minimumInteritemSpacing = 0
        layout.sectionInsetReference = .fromContentInset
        collectionView = HistoryCollectionView(frame: view.bounds, collectionViewLayout: layout)
        collectionView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        collectionView.backgroundColor = .clear
        collectionView.keyboardDismissMode = .interactive
        collectionView.contentInsetAdjustmentBehavior = .never
        collectionView.transform = Self.flip
        // System scroll-edge blur doesn't understand the flipped list and fogs the whole history.
        collectionView.topEdgeEffect.isHidden = true
        collectionView.bottomEdgeEffect.isHidden = true
        view.addSubview(collectionView)

        collectionView.didLayout = { [weak self] in self?.restoreAnchor() }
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
        configureNewestButton()

        let cell = UICollectionView.CellRegistration<HistoryMessageCell, String> { [weak self] cell, _, id in
            guard let self, let item = itemsById[id] else { return }
            cell.item = item
            let width = collectionView.bounds.width
            cell.contentConfiguration = UIHostingConfiguration {
                HistoryRow(item: item, width: width)
                    .fixedSize(horizontal: false, vertical: true)
                    .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { [weak self] height in
                        self?.updateHeight(height, for: id, width: width)
                    }
                    // The collection already insets for the bars. Its flipped coordinates can
                    // give the newest cell a navigation-bar safe area and displace its content.
                    .ignoresSafeArea()
                    .environment(\.chatActions, actions)
                    .environment(\.diguesTheme, theme)
                    .environment(\.openURL, OpenURLAction { [weak self] url in
                        self?.open(url)
                        return .handled
                    })
            }.margins(.all, 0).minSize(width: 0, height: 0)
            cell.backgroundConfiguration = .clear()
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
        let previous = displayedWidth
        displayedWidth = collectionView.bounds.width
        guard previous > 0, displayedWidth != previous else { return }
        var snapshot = dataSource.snapshot()
        snapshot.reconfigureItems(snapshot.itemIdentifiers)
        collectionView.collectionViewLayout.invalidateLayout()
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    // Measure new or edited rows at their actual width. Estimates in an inverted list can move the
    // viewport a second time after UIKit commits an insertion or centres a distant quote.
    func collectionView(_ collectionView: UICollectionView, layout collectionViewLayout: UICollectionViewLayout,
                        sizeForItemAt indexPath: IndexPath) -> CGSize {
        let width = collectionView.bounds.width
        if measuredWidth != width {
            rowHeights.removeAll()
            measuredWidth = width
        }
        guard orderedIds.indices.contains(indexPath.item), let item = itemsById[orderedIds[indexPath.item]] else {
            return CGSize(width: width, height: 1)
        }
        if let height = rowHeights[item.id] { return CGSize(width: width, height: height) }
        // Date rows have a fixed outer frame, regardless of the label or content size category.
        if case .day = item { return CGSize(width: width, height: DiguesMetrics.Pills.dateRowHeight) }
        let config = UIHostingConfiguration {
            HistoryRow(item: item, width: width)
                .environment(\.diguesTheme, theme)
                .fixedSize(horizontal: false, vertical: true)
        }.margins(.all, 0).minSize(width: 0, height: 0)
        if let sizingView {
            sizingView.configuration = config
        } else {
            sizingView = config.makeContentView()
        }
        let proposal = CGSize(width: width, height: UIView.layoutFittingCompressedSize.height)
        let fit = sizingView?.systemLayoutSizeFitting(proposal, withHorizontalFittingPriority: .required,
                                                      verticalFittingPriority: .fittingSizeLevel)
        let height = max(1, ceil(fit?.height ?? 1))
        rowHeights[item.id] = height
        return CGSize(width: width, height: height)
    }

    /// Media with unknown dimensions can acquire a new intrinsic height after its thumbnail loads.
    private func updateHeight(_ measured: CGFloat, for id: String, width: CGFloat) {
        let height = ceil(measured)
        guard width == measuredWidth, height > 0, let previous = rowHeights[id], previous != height else { return }
        rowHeights[id] = height
        // A row that grows below the viewport (newer, so earlier in the flipped list) would push what the reader
        // sees; shift the offset with it. Visible rows grow upwards with the list's own animation.
        let pinned = isAtNewest
        var shift: CGFloat = 0
        if !pinned, let index = dataSource.indexPath(for: id),
           let frame = collectionView.layoutAttributesForItem(at: index)?.frame,
           frame.maxY <= collectionView.contentOffset.y + collectionView.contentInset.top {
            shift = height - previous
        }
        let visible = collectionView.indexPathsForVisibleItems.contains { dataSource.itemIdentifier(for: $0) == id }
        let update = {
            self.collectionView.collectionViewLayout.invalidateLayout()
            self.collectionView.layoutIfNeeded()
            if shift != 0 { self.collectionView.contentOffset.y += shift }
            if pinned { self.scrollToNewest() }
        }
        if visible && shift == 0 && view.window != nil {
            UIView.animate(withDuration: DiguesHistoryMotion.heightChange, delay: 0, usingSpringWithDamping: 1,
                           initialSpringVelocity: 0, options: [.beginFromCurrentState, .allowUserInteraction], animations: update)
        } else {
            UIView.performWithoutAnimation(update)
        }
    }

    /// Web links open in an in-app browser; other schemes (mailto, tel) go to the system.
    private func open(_ url: URL) {
        if DeepLink(url) != nil, let appOpenURL {
            appOpenURL(url)
        } else if ["http", "https"].contains(url.scheme?.lowercased()) {
            let safari = SFSafariViewController(url: url)
            safari.preferredControlTintColor = UIColor(theme.accent)
            present(safari, animated: true)
        } else if MessageLinks.isAllowedExternal(url) {
            UIApplication.shared.open(url)
        }
    }

    /// The link sheet shown on a long press on a link: the URL, Open, Copy.
    private func showLinkSheet(_ url: URL, from cell: HistoryMessageCell, at point: CGPoint) {
        DiguesHaptics.impact(.light)
        let display = url.scheme == "mailto" || url.scheme == "tel"
            ? String(url.absoluteString.drop { $0 != ":" }.dropFirst()) : url.absoluteString
        let sheet = UIAlertController(title: display, message: nil, preferredStyle: .actionSheet)
        sheet.addAction(UIAlertAction(title: "Open", style: .default) { [weak self] _ in self?.open(url) })
        sheet.addAction(UIAlertAction(title: "Copy", style: .default) { _ in
            if url.scheme == "mailto" || url.scheme == "tel" { UIPasteboard.general.string = display } else { UIPasteboard.general.url = url }
        })
        sheet.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        sheet.popoverPresentationController?.sourceView = cell.contentView
        sheet.popoverPresentationController?.sourceRect = CGRect(origin: point, size: .zero)
        present(sheet, animated: true)
    }

    /// The list is flipped, so its content top is the visual bottom.
    func setInsets(top: CGFloat, bottom: CGFloat) {
        loadViewIfNeeded()
        let insets = UIEdgeInsets(top: bottom + Self.bottomGap, left: 0, bottom: top + Self.gap, right: 0)
        guard collectionView.contentInset != insets else { return }
        let pinned = isAtNewest
        let shift = insets.top - collectionView.contentInset.top
        newestBottom.constant = -bottom - 20
        collectionView.contentInset = insets
        collectionView.verticalScrollIndicatorInsets = UIEdgeInsets(top: bottom, left: 0, bottom: top, right: 0)
        // Keep what the reader sees glued to the composer as the keyboard or composer height changes.
        // A drag (interactive keyboard dismissal) already moves the content.
        if pinned { scrollToNewest() } else if shift != 0, !collectionView.isTracking {
            collectionView.contentOffset.y = clampedOffset(collectionView.contentOffset.y - shift)
        }
    }

    func apply(_ items: [HistoryItem], jumpTarget: Binding<Int?>) {
        generation += 1
        let currentGeneration = generation
        let ids = items.reversed().map(\.id)
        let existing = dataSource.snapshot().itemIdentifiers
        let changed = items.compactMap { item -> String? in
            guard let previous = itemsById[item.id], (refreshPresentation || !item.matches(previous)) else { return nil }
            return item.id
        }
        refreshPresentation = false
        let target = jumpTarget.wrappedValue
        if existing != ids || !changed.isEmpty {
            let pinned = isAtNewest
            itemsById = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { _, new in new })
            if !pinned && !scrollingToNewest {
                if readingAnchor.flatMap({ itemsById[$0.id] }) == nil {
                    readingAnchor = visibleAnchor()
                }
            } else {
                readingAnchor = nil
            }

            orderedIds = ids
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
            let animate = didInitialApply && pinned && view.window != nil && !existing.isEmpty
                && !inserted.isEmpty && inserted.count <= 3
            didInitialApply = didInitialApply || !ids.isEmpty
            let before = animate ? visibleBubbleBottoms() : [:]
            dataSource.apply(snapshot, animatingDifferences: false)
            // On entry the newest offset depends only on the inset. UIKit will lay out the
            // cells with the rest of the destination before it presents the first frame.
            if !existing.isEmpty || !pinned { collectionView.layoutIfNeeded() }
            if pinned { scrollToNewest() } else { restoreAnchor() }
            if animate {
                collectionView.layoutIfNeeded()
                animateInsertion(of: Set(inserted), previous: before)
            }
            if collectionView.isDragging || collectionView.isDecelerating { readingAnchor = nil }
        }
        if let target {
            DispatchQueue.main.async { [weak self] in
                guard let self, generation == currentGeneration, jumpTarget.wrappedValue == target else { return }
                // An older target isn't loaded yet; the store loads it (ChatStore.include) and the next apply jumps.
                if jump(to: target) { jumpTarget.wrappedValue = nil }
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
            return inserted.compactMap { id in dataSource.indexPath(for: id).flatMap { collectionView.layoutAttributesForItem(at: $0)?.size.height } }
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
                layer.add(DiguesHistoryMotion.curve(keyPath: "position.y", from: -(fieldBottom - bubble.maxY),
                                                    duration: DiguesHistoryMotion.sendDuration, timing: DiguesHistoryMotion.sendVertical),
                          forKey: "insertion.y")
                layer.add(DiguesHistoryMotion.curve(keyPath: "position.x", from: fieldLeading - bubble.minX,
                                                    duration: DiguesHistoryMotion.sendDuration, timing: DiguesHistoryMotion.sendHorizontal),
                          forKey: "insertion.x")
            } else if sent {
                layer.add(DiguesHistoryMotion.curve(keyPath: "position.y", from: -shift, duration: DiguesHistoryMotion.sendDuration,
                                                    timing: DiguesHistoryMotion.sendVertical), forKey: "insertion.y")
            } else {
                let offset = inserted.contains(id) ? max(shift, cell.bounds.height * DiguesHistoryMotion.insertionOffsetFactor) : shift
                layer.add(DiguesHistoryMotion.listSpring(keyPath: "position.y", from: -offset, duration: DiguesHistoryMotion.insertionDuration),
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
              let frame = collectionView.layoutAttributesForItem(at: index)?.frame else { return }
        let offset = clampedOffset(frame.minY - anchor.displacement)
        if abs(offset - collectionView.contentOffset.y) > 0.25 { collectionView.contentOffset.y = offset }
    }

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        readingAnchor = nil
        scrollingToNewest = false
    }

    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) { scrollingToNewest = false }

    private var isAtNewest: Bool { collectionView.contentOffset.y <= -collectionView.contentInset.top + 2 }

    private func clampedOffset(_ offset: CGFloat) -> CGFloat {
        max(-collectionView.contentInset.top, min(collectionView.contentSize.height - collectionView.bounds.height
                                                   + collectionView.contentInset.bottom, offset))
    }

    private func scrollToNewest(animated: Bool = false) {
        readingAnchor = nil
        scrollingToNewest = animated
        collectionView.setContentOffset(CGPoint(x: 0, y: -collectionView.contentInset.top), animated: animated)
    }

    private func configureNewestButton() {
        var config = UIButton.Configuration.glass()
        config.image = UIImage(systemName: "chevron.down", withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .semibold))
        config.baseForegroundColor = .label
        config.contentInsets = .zero
        newest.configuration = config
        newest.accessibilityLabel = "Scroll to newest message"
        newest.addAction(UIAction { [weak self] _ in self?.scrollToNewest(animated: true) }, for: .touchUpInside)
        newest.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(newest)
        newestBottom = newest.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -20)
        newestTrailing = newest.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -8)
        NSLayoutConstraint.activate([
            newest.widthAnchor.constraint(equalToConstant: 40), newest.heightAnchor.constraint(equalToConstant: 40),
            newestTrailing, newestBottom
        ])
        newest.isHidden = true
        newest.alpha = 0
        newest.transform = CGAffineTransform(scaleX: 0.2, y: 0.2)
    }

    private func positionNewestButton() {
        let bottomInset = max(view.window?.safeAreaInsets.bottom ?? 0, view.keyboardLayoutGuide.layoutFrame.height)
        let compactBottom = bottomInset <= 32
        newestTrailing.constant = traitCollection.userInterfaceIdiom == .phone && compactBottom ? -26 : -8
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        let show = scrollView.contentOffset.y + scrollView.contentInset.top >= 40
        guard show != showsNewest else { return }
        showsNewest = show
        if show { positionNewestButton() }
        newest.isHidden = false
        newest.isUserInteractionEnabled = show
        UIView.animate(withDuration: 0.3, delay: 0, usingSpringWithDamping: 1, initialSpringVelocity: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.newest.alpha = show ? 1 : 0
            self.newest.transform = show ? .identity : CGAffineTransform(scaleX: 0.2, y: 0.2)
        } completion: { _ in self.newest.isHidden = !self.showsNewest }
    }

    @discardableResult private func jump(to id: Int) -> Bool {
        // A sent message keeps its pending row's key, so look the row up by message id.
        let key = itemsById.first { if case .message(let message, _, _, _, _, _) = $0.value { message.id == id } else { false } }?.key
        guard let index = dataSource.indexPath(for: key ?? "msg-\(id)") else { return false }
        readingAnchor = nil
        scrollingToNewest = false
        collectionView.scrollToItem(at: index, at: .centeredVertically, animated: false)
        collectionView.layoutIfNeeded()
        if let frame = collectionView.layoutAttributesForItem(at: index)?.frame {
            let viewportCenter = (collectionView.bounds.height + collectionView.contentInset.top - collectionView.contentInset.bottom) / 2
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
              frame.contains(cell.contentView.convert(point, from: collectionView)) else { return nil }
        return cell
    }

    func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
        var point = gesture.location(in: collectionView)
        if gesture === swipe {
            let velocity = swipe.velocity(in: view)
            guard velocity.x < -abs(velocity.y) * 1.3 else { return false }
            let translation = swipe.translation(in: collectionView)
            point.x -= translation.x
            point.y -= translation.y
        }
        return presentedViewController == nil && bubble(at: point) != nil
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
              var rect = cell.bubbleFrame, let window = view.window else { return }
        let inCell = cell.contentView.convert(press.location(in: collectionView), from: collectionView)
        if let url = cell.link(at: inCell) {
            showLinkSheet(url, from: cell, at: inCell)
            return
        }
        // Extract the bubble body without its tail gutter. Limit bitmap allocation for very tall text.
        let kind = BubbleContentKind(message)
        let sticker = kind == .sticker || kind == .emoji // no bubble
        let gutter = kind == .sticker ? 0 : DiguesMetrics.Bubble.tailProtrusion
        if !message.isOutgoing { rect.origin.x += gutter }
        rect.size.width -= gutter
        rect = rect.intersection(cell.contentView.convert(window.bounds, from: window))
        guard rect.width > 0, rect.height > 0 else { return }
        let snapshot = UIGraphicsImageRenderer(size: rect.size).image { context in
            context.cgContext.translateBy(x: -rect.minX, y: -rect.minY)
            cell.contentView.layer.render(in: context.cgContext)
        }
        let source = cell.contentView.convert(rect, to: window)
        let menu = HistoryMessageMenu(message: message, actions: actions, snapshot: snapshot,
                                      fill: sticker ? .clear : UIColor(message.isOutgoing ? theme.bubbles.outgoingFill : theme.bubbles.incomingFill),
                                      originalFrame: { [weak cell] in
            guard let cell, cell.message?.id == message.id else { return source }
            return cell.contentView.convert(rect, to: window)
        }, restore: { [weak cell] in
            if cell?.message?.id == message.id { cell?.setExtracted(nil) }
        })
        cell.setExtracted(cell.bubbleFrame)
        DiguesHaptics.impact(.light)
        scrubbing = false
        pressOrigin = press.location(in: window)
        self.menu = menu
        present(menu, animated: false)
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
              let badge = replyBadge else {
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
            UIView.animate(withDuration: 0.3, delay: 0, usingSpringWithDamping: 1, initialSpringVelocity: 0,
                           options: [.beginFromCurrentState, .allowUserInteraction]) {
                cell.contentView.transform = Self.flip
                badge.alpha = 0
                badge.transform = CGAffineTransform(scaleX: 0.2, y: 0.2)
            } completion: { _ in badge.removeFromSuperview() }
            if swipe.state == .ended && -translation.x > threshold && cell.message?.id == message.id { actions.reply(message) }
        default: break
        }
    }

}

struct HistoryRow: View {
    let item: HistoryItem
    let width: CGFloat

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
            MessageRow(message: message, position: position, showsName: showsName, showsAvatar: showsAvatar,
                       reservesAvatarColumn: groupColumn, containerWidth: width)
        }
    }
}

private final class HistoryCollectionView: UICollectionView {
    var didLayout: (() -> Void)?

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
