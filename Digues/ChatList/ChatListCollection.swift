import Chatmail
import SwiftUI
import UIKit

/// One swipe button of a chat list row.
struct RowSwipeAction {
    let title: String
    let systemImage: String
    let tint: Color
    let run: () -> Void
}

/// What the chat list rows do, supplied by `ChatListContent` on every update.
struct ChatListRowActions {
    var accountId: Int?
    var selfName: String?
    var open: (ChatListStore.Row, @escaping @MainActor () -> Void) -> Void = { _, _ in }
    var leading: (ChatListStore.Row) -> [RowSwipeAction] = { _ in [] }
    var trailing: (ChatListStore.Row) -> [RowSwipeAction] = { _ in [] }
    var menu: (ChatListStore.Row) -> RowContextMenu? = { _ in nil }
    /// Distance scrolled from the top of the content (0 at rest, negative while pulled down) and whether a finger holds it.
    var scrolled: (_ offset: CGFloat, _ dragging: Bool) -> Void = { _, _ in }
    /// A revealed hidden archive scrolled wholly out of sight.
    var archiveScrolledAway: () -> Void = {}
    /// Pinned chat ids, top first, after one was moved in edit mode.
    var reorderPinned: ([Int]) -> Void = { _ in }
}

/// The chat rows in a UIKit list: UIKit animates rows coming and going even while the finger holds the list,
/// which the hidden archive needs when a pull reveals it.
struct ChatListCollection: UIViewControllerRepresentable {
    let rows: [ChatListStore.Row]
    /// A clear first row the search pill rides on.
    let showsSearchBand: Bool
    var extraTopBandHeight: CGFloat = 0
    let archiveHidden: Bool
    let isEditing: Bool
    var tagsProvider: (ChatListItem) -> [ChatFolder] = { _ in [] }
    var mediaPreviewProvider: (ChatListItem) -> ChatListMediaPreview? = { _ in nil }
    var swipeResetToken = 0
    @Binding var selection: Set<String>
    let actions: ChatListRowActions

    func makeUIViewController(context: Context) -> ChatListCollectionController { ChatListCollectionController() }

    func updateUIViewController(_ controller: ChatListCollectionController, context: Context) {
        controller.actions = actions
        controller.environment = context.environment
        controller.onSelectionChange = { selection = $0 }
        controller.update(
            rows: rows, showsSearchBand: showsSearchBand, extraTopBandHeight: extraTopBandHeight,
            archiveHidden: archiveHidden, theme: context.environment.diguesTheme, tagsProvider: tagsProvider,
            mediaPreviewProvider: mediaPreviewProvider, swipeResetToken: swipeResetToken)
        controller.setEditing(isEditing, selection: selection)
    }
}

final class ChatListCollectionController: UIViewController, UICollectionViewDelegate {
    private enum Item: Hashable {
        case band
        case row(String)
    }

    var actions = ChatListRowActions()
    var environment = EnvironmentValues()
    var onSelectionChange: (Set<String>) -> Void = { _ in }
    /// Standalone lists fill the header above pinned rows; paged lists leave that to `ChatFolderPagerController`.
    var fillsHeaderAbovePinned = true
    var displayMode: DesignMode = .classic
    var topContentInset: CGFloat = 0
    var bottomContentInset: CGFloat = 0
    var onLayout: (() -> Void)?
    private var collectionView: UICollectionView!
    private var dataSource: UICollectionViewDiffableDataSource<Int, Item>!
    private var rows: [ChatListStore.Row] = []
    private var rowsById: [String: ChatListStore.Row] = [:]
    private var showsSearchBand = false
    private var extraTopBandHeight: CGFloat = 0
    private var archiveHidden = false
    private var silentRevision = 0
    private var theme = DiguesTheme.classic
    private var tagsProvider: (ChatListItem) -> [ChatFolder] = { _ in [] }
    private var tagsByRowId: [String: [ChatFolder]] = [:]
    private var mediaPreviewProvider: (ChatListItem) -> ChatListMediaPreview? = { _ in nil }
    private var mediaPreviewsByRowId: [String: ChatListMediaPreview] = [:]
    private var hasApplied = false
    private var swipedRowIds: Set<String> = []
    private var lastSwipeResetToken = 0
    private var confirmedHighlightRowId: String?
    private var pendingHighlightTask: Task<Void, Never>?
    private let contextGesture = ContextGesture()
    private weak var pressedCell: UICollectionViewCell?
    private var pressedRowId: String?
    private weak var activePeekMenu: ChatPeekMenu?
    /// The pinned fill behind the pinned rows, so a swiped pinned row uncovers it instead of the list's own background.
    private let pinnedBand = UIView()
    /// Standalone lists only; paged lists get one shared effect from `ChatFolderPagerController`.
    private let edgeEffectView = HeaderEdgeEffectView()
    private var emptyFolderHost: UIHostingController<AnyView>?
    private var showsEmptyFolderState = false

    var hasSwipedRow: Bool { !swipedRowIds.isEmpty }

    /// Reloads only currently swiped rows without animation so cells return cleanly closed with no edit-accessory flash.
    func resetSwipeActions() {
        guard !swipedRowIds.isEmpty, hasApplied else { return }
        let swiped = swipedRowIds
        swipedRowIds.removeAll()
        var snapshot = dataSource.snapshot()
        let items = swiped.map(Item.row).filter { snapshot.itemIdentifiers.contains($0) }
        guard !items.isEmpty else { return }
        snapshot.reloadItems(items)
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    override func loadView() {
        var config = UICollectionLayoutListConfiguration(appearance: .plain)
        config.backgroundColor = .clear
        config.itemSeparatorHandler = { [weak self] indexPath, separator in
            self?.separator(at: indexPath, separator) ?? separator
        }
        config.leadingSwipeActionsConfigurationProvider = { [weak self] in self?.swipeActions(at: $0, leading: true) }
        config.trailingSwipeActionsConfigurationProvider = { [weak self] in self?.swipeActions(at: $0, leading: false) }
        collectionView = UICollectionView(
            frame: .zero, collectionViewLayout: UICollectionViewCompositionalLayout.list(using: config))
        collectionView.backgroundColor = .clear
        collectionView.alwaysBounceVertical = true
        collectionView.topEdgeEffect.isHidden = true
        collectionView.keyboardDismissMode = .onDrag
        collectionView.allowsMultipleSelectionDuringEditing = true
        collectionView.delegate = self
        collectionView.backgroundView = UIView()
        collectionView.backgroundView?.addSubview(pinnedBand)
        edgeEffectView.layer.zPosition = 1000
        collectionView.addSubview(edgeEffectView)
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in self.updateEdgeEffect() }
        configureContextGesture()
        view = collectionView

        let band = UICollectionView.CellRegistration<UICollectionViewListCell, Item> { [weak self] cell, _, _ in
            let height = SearchPill.bandHeight + (self?.extraTopBandHeight ?? 0)
            cell.contentConfiguration = UIHostingConfiguration { Color.clear.frame(height: height) }
                .margins(.all, 0).minSize(width: 0, height: 0)
            cell.backgroundConfiguration = .clear()
            cell.isAccessibilityElement = false
            cell.accessibilityElementsHidden = true
        }
        let row = UICollectionView.CellRegistration<UICollectionViewListCell, String> { [weak self] cell, _, id in
            guard let self, let row = rowsById[id] else { return }
            configure(cell, row: row)
        }
        let modernRow = UICollectionView.CellRegistration<ModernChatRowCell, String> { [weak self] cell, _, id in
            guard let self, let row = rowsById[id] else { return }
            configureModern(cell, row: row)
        }
        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { [weak self] list, indexPath, item in
            switch item {
            case .band: list.dequeueConfiguredReusableCell(using: band, for: indexPath, item: item)
            case .row(let id):
                if self?.displayMode == .modern {
                    list.dequeueConfiguredReusableCell(using: modernRow, for: indexPath, item: id)
                } else {
                    list.dequeueConfiguredReusableCell(using: row, for: indexPath, item: id)
                }
            }
        }
        dataSource.reorderingHandlers.canReorderItem = { [weak self] item in
            guard case .row(let id) = item else { return false }
            return self?.rowsById[id]?.chat?.isPinned == true
        }
        dataSource.reorderingHandlers.didReorder = { [weak self] transaction in
            guard let self else { return }
            let order = transaction.finalSnapshot.itemIdentifiers.compactMap { item -> String? in
                if case .row(let id) = item { id } else { nil }
            }
            rows = order.compactMap { rowsById[$0] }
            // The last pinned row, and so its full-width separator, may have moved.
            for cell in collectionView.visibleCells { cell.setNeedsUpdateConfiguration() }
            actions.reorderPinned(rows.compactMap { $0.chat?.isPinned == true ? $0.chat?.id : nil })
        }
    }

    private func configure(_ cell: UICollectionViewListCell, row: ChatListStore.Row) {
        let theme = theme, archiveHidden = archiveHidden, accountId = actions.accountId, selfName = actions.selfName
        let folderTags = row.chat.map { tagsProvider($0) } ?? []
        let mediaPreview = row.chat.flatMap { mediaPreviewProvider($0) }
        cell.contentConfiguration = UIHostingConfiguration {
            Group {
                switch row {
                case .chat(let item):
                    ChatListRow(
                        item: item, accountId: accountId, selfName: selfName, folderTags: folderTags,
                        mediaPreview: mediaPreview)
                case .archive(let unread, let names): ArchivedChatsRow(unread: unread, names: names, isHidden: archiveHidden)
                }
            }
            .environment(\.diguesTheme, theme)
        }
        .margins(.all, 0)
        .minSize(width: 0, height: 0)
        let pinned = looksPinned(row)
        let fill = UIColor(pinned ? theme.chatList.pinnedBackground : theme.chatList.background)
        // A swiped row lifts off the band in the highlight shade.
        let swiped = UIColor(pinned ? theme.chatList.pinnedHighlightedBackground : theme.chatList.highlightedBackground)
        let separatorColor = UIColor(theme.list.separator)
        cell.configurationUpdateHandler = { [weak self] cell, state in
            if let self {
                if state.isSwiped {
                    self.swipedRowIds.insert(row.id)
                } else {
                    self.swipedRowIds.remove(row.id)
                }
            }
            let line = Hairline.installed(in: cell)
            let fullWidth =
                self.flatMap { list in
                    list.rows.firstIndex { $0.id == row.id }.map {
                        ChatListContent.fullWidthSeparator(rows: list.rows, index: $0, archiveHidden: list.archiveHidden)
                    }
                } ?? false
            line.update(
                color: separatorColor, scale: cell.window?.traitCollection.displayScale ?? UITraitCollection.current.displayScale,
                leading: fullWidth ? 0 : DiguesMetrics.ChatList.separatorLeadingInset,
                trailing: fullWidth ? 0 : DiguesMetrics.ChatList.separatorTrailingInset)
            // A pressed, selected or swiped row covers its separator.
            let showHighlight =
                (state.isHighlighted && self?.confirmedHighlightRowId == row.id)
                || (state.isSelected && !state.isEditing)
            line.isHidden = showHighlight || state.isSwiped
            var background = UIBackgroundConfiguration.listCell().updated(for: state)
            if state.isSwiped || showHighlight {
                background.backgroundColor = swiped
            } else {
                background.backgroundColor = fill
            }
            cell.backgroundConfiguration = background
        }
        cell.accessories =
            row.chat == nil
            ? []
            : [.multiselect(displayed: .whenEditing)] + (row.chat?.isPinned == true ? [.reorder(displayed: .whenEditing)] : [])
        cell.accessibilityTraits = .button
    }

    private func configureModern(_ cell: ModernChatRowCell, row: ChatListStore.Row) {
        let isDark = theme.isDark
        let folderColors =
            row.chat.map { item in tagsProvider(item).compactMap { $0.color.map { UIColor($0.color(isDark: isDark)) } } } ?? []
        let mediaPreview = row.chat.flatMap { mediaPreviewProvider($0) }
        cell.configure(
            ModernChatRowCell.makeModel(
                for: row,
                accountId: actions.accountId,
                selfName: actions.selfName,
                folderTagColors: folderColors,
                mediaPreview: mediaPreview),
            theme: theme)
        let fill = UIColor(theme.chatList.background)
        let swiped = UIColor(theme.chatList.highlightedBackground)
        cell.configurationUpdateHandler = { [weak self] cell, state in
            if let self {
                if state.isSwiped {
                    self.swipedRowIds.insert(row.id)
                } else {
                    self.swipedRowIds.remove(row.id)
                }
            }
            let showHighlight =
                (state.isHighlighted && self?.confirmedHighlightRowId == row.id)
                || (state.isSelected && !state.isEditing)
            var background = UIBackgroundConfiguration.listCell().updated(for: state)
            background.backgroundColor = (state.isSwiped || showHighlight) ? swiped : fill
            cell.backgroundConfiguration = background
        }
        cell.accessories =
            row.chat == nil
            ? []
            : [.multiselect(displayed: .whenEditing)] + (row.chat?.isPinned == true ? [.reorder(displayed: .whenEditing)] : [])
    }

    func update(
        rows newRows: [ChatListStore.Row], showsSearchBand: Bool, extraTopBandHeight: CGFloat = 0,
        archiveHidden: Bool, showsEmptyFolderState: Bool = false, theme: DiguesTheme,
        tagsProvider: @escaping (ChatListItem) -> [ChatFolder] = { _ in [] },
        mediaPreviewProvider: @escaping (ChatListItem) -> ChatListMediaPreview? = { _ in nil },
        swipeResetToken: Int = 0,
        silentRevision: Int = 0
    ) {
        if swipeResetToken != lastSwipeResetToken {
            lastSwipeResetToken = swipeResetToken
            resetSwipeActions()
        }
        let newTagsByRowId = Dictionary(
            newRows.compactMap { row -> (String, [ChatFolder])? in
                guard let chat = row.chat else { return nil }
                return (row.id, tagsProvider(chat))
            },
            uniquingKeysWith: { _, last in last }
        )
        let newMediaByRowId = Dictionary(
            newRows.compactMap { row -> (String, ChatListMediaPreview)? in
                guard let chat = row.chat, let preview = mediaPreviewProvider(chat) else { return nil }
                return (row.id, preview)
            },
            uniquingKeysWith: { _, last in last }
        )
        let bandChanged = extraTopBandHeight != self.extraTopBandHeight
        let silentChanged = silentRevision != self.silentRevision
        let restyle =
            theme != self.theme || archiveHidden != self.archiveHidden || silentChanged
            || Self.hasPinned(newRows) != Self.hasPinned(rows)
        let tagsChanged = newTagsByRowId != tagsByRowId
        let mediaChanged = newMediaByRowId != mediaPreviewsByRowId
        let emptyChanged = showsEmptyFolderState != self.showsEmptyFolderState
        let insetsChanged =
            displayMode == .modern
            && (abs(collectionView.contentInset.top - topContentInset) >= 0.5
                || collectionView.contentInset.bottom < bottomContentInset - 0.5)
        guard
            restyle || tagsChanged || mediaChanged || bandChanged || emptyChanged || insetsChanged || newRows != rows
                || showsSearchBand != self.showsSearchBand || !hasApplied
        else { return }
        let changed = Set(
            newRows.filter { row in
                (rowsById[row.id].map { $0 != row } ?? false) || newTagsByRowId[row.id] != tagsByRowId[row.id]
                    || newMediaByRowId[row.id] != mediaPreviewsByRowId[row.id]
            }.map(\.id))
        let removedAbove = removedHeightAboveViewport(keeping: Set(newRows.map(\.id)))
        self.theme = theme
        self.archiveHidden = archiveHidden
        self.silentRevision = silentRevision
        self.showsSearchBand = showsSearchBand
        self.extraTopBandHeight = extraTopBandHeight
        self.showsEmptyFolderState = showsEmptyFolderState
        self.tagsProvider = tagsProvider
        self.tagsByRowId = newTagsByRowId
        self.mediaPreviewProvider = mediaPreviewProvider
        self.mediaPreviewsByRowId = newMediaByRowId
        if displayMode == .modern {
            let wasAtTop = collectionView.contentOffset.y <= -collectionView.adjustedContentInset.top + 1
            let previousTop = collectionView.contentInset.top
            if abs(collectionView.contentInset.top - topContentInset) >= 0.5 {
                collectionView.contentInset.top = topContentInset
                if wasAtTop, hasApplied {
                    collectionView.contentOffset.y -= (topContentInset - previousTop)
                }
            }
            if collectionView.contentInset.bottom < bottomContentInset {
                collectionView.contentInset.bottom = bottomContentInset
            }
            let targetIndicatorBottom = max(0, bottomContentInset - 8)
            if collectionView.verticalScrollIndicatorInsets.top != topContentInset
                || collectionView.verticalScrollIndicatorInsets.bottom != targetIndicatorBottom
            {
                collectionView.verticalScrollIndicatorInsets = UIEdgeInsets(
                    top: topContentInset, left: 0, bottom: targetIndicatorBottom, right: 0)
            }
        } else {
            collectionView.verticalScrollIndicatorInsets.top = showsSearchBand ? SearchPill.bandHeight + extraTopBandHeight : 0
        }
        updateEmptyFolderView(visible: showsEmptyFolderState && newRows.isEmpty)
        rows = newRows
        rowsById = Dictionary(newRows.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        swipedRowIds.formIntersection(rowsById.keys)

        var snapshot = NSDiffableDataSourceSnapshot<Int, Item>()
        snapshot.appendSections([0])
        if showsSearchBand { snapshot.appendItems([.band]) }
        snapshot.appendItems(newRows.map { .row($0.id) })
        let existingItems = Set(dataSource.snapshot().itemIdentifiers)
        var toReconfigure: [Item] = []
        if bandChanged, showsSearchBand, existingItems.contains(.band) { toReconfigure.append(.band) }
        let kept = newRows.map(\.id).filter { existingItems.contains(.row($0)) }
        toReconfigure.append(contentsOf: (restyle ? kept : kept.filter(changed.contains)).map { .row($0) })
        snapshot.reconfigureItems(toReconfigure)
        // A row leaving above the visible rows would pull them up by its height; keep them still instead.
        let animate = hasApplied && removedAbove == 0 && view.window != nil
        let offset = collectionView.contentOffset.y
        dataSource.apply(snapshot, animatingDifferences: animate)
        // Which separator runs full width depends on the neighbours, so rows that didn't change may need it too.
        for cell in collectionView.visibleCells { cell.setNeedsUpdateConfiguration() }
        if removedAbove > 0 || collectionView.isTracking {
            // Under the finger, sizing an inserted row from its estimate nudges the offset; the pull must not move.
            collectionView.layoutIfNeeded()
            collectionView.contentOffset.y = offset - removedAbove
        }
        hasApplied = true
    }

    private func updateEmptyFolderView(visible: Bool) {
        if visible {
            let content = AnyView(
                ContentUnavailableView(
                    "No chats in this folder",
                    systemImage: "folder",
                    description: Text("Add chats to this folder or change its filters in Chat Folders.")
                )
                .environment(\.diguesTheme, theme)
            )
            if let host = emptyFolderHost {
                host.rootView = content
                host.view.isHidden = false
            } else {
                let host = UIHostingController(rootView: content)
                host.view.backgroundColor = .clear
                host.view.isUserInteractionEnabled = false
                addChild(host)
                collectionView.backgroundView?.addSubview(host.view)
                host.didMove(toParent: self)
                host.view.frame = collectionView.bounds
                emptyFolderHost = host
            }
        } else {
            emptyFolderHost?.view.isHidden = true
        }
    }

    private func looksPinned(_ row: ChatListStore.Row) -> Bool {
        switch row {
        case .chat(let item): item.isPinned
        // A hidden archive looks pinned only above pinned chats, so it doesn't stand out from plain ones.
        case .archive: !archiveHidden || Self.hasPinned(rows)
        }
    }

    // Runs inside the list's update animation too, so the band moves with the rows.
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        emptyFolderHost?.view.frame = collectionView.bounds
        padShortList()
        updateEdgeEffect()
        if displayMode == .modern {
            pinnedBand.isHidden = true
            edgeEffectView.isHidden = true
            onLayout?()
            return
        }
        pinnedBand.isHidden = false
        let frames = rows.lazy.filter(looksPinned).compactMap { [self] row in
            dataSource.indexPath(for: .row(row.id)).flatMap { collectionView.layoutAttributesForItem(at: $0)?.frame }
        }
        guard let top = frames.map(\.minY).min(), let bottom = frames.map(\.maxY).max() else {
            pinnedBand.frame.size.height = 0
            onLayout?()
            return
        }
        pinnedBand.backgroundColor = UIColor(theme.chatList.pinnedBackground)
        // Standalone lists fill the header and pull-down above top pinned chats; paged lists blend the header centrally.
        let minY =
            fillsHeaderAbovePinned && rows.first.map(looksPinned) == true
            ? min(-collectionView.bounds.height, top - collectionView.contentOffset.y)
            : top - collectionView.contentOffset.y
        pinnedBand.frame = CGRect(
            x: 0, y: minY, width: collectionView.bounds.width, height: bottom - collectionView.contentOffset.y - minY)
        onLayout?()
    }

    /// Pinned to the viewport top, so rows scrolling under the bar fade into the header colour.
    private func updateEdgeEffect() {
        edgeEffectView.isHidden = !fillsHeaderAbovePinned
        guard fillsHeaderAbovePinned else { return }
        let inset = collectionView.adjustedContentInset.top
        let searchBottom = showsSearchBand ? topBandBottom - 3 : 0
        let height = HeaderEdgeEffectView.height(
            controlsBottom: max(inset, searchBottom),
            searchShown: HeaderEdgeEffectView.searchShown(scrollOffset: currentScrollOffset, showsSearchBand: showsSearchBand))
        edgeEffectView.frame = CGRect(x: 0, y: collectionView.contentOffset.y, width: collectionView.bounds.width, height: height)
        edgeEffectView.backgroundColor = ChatFolderPagerController.blendColor(
            UIColor(theme.chatList.background),
            with: UIColor(theme.chatList.pinnedBackground),
            fraction: pinnedHeaderFraction,
            traitCollection: traitCollection
        )
    }

    /// Share of the header area covered by top pinned rows (0 without top pins or once scrolled past, 1 at rest).
    var pinnedHeaderFraction: CGFloat {
        guard isViewLoaded, rows.first.map(looksPinned) == true else { return 0 }
        let bottom = rows.lazy.filter(looksPinned).compactMap { [self] row in
            dataSource.indexPath(for: .row(row.id)).flatMap { collectionView.layoutAttributesForItem(at: $0)?.frame.maxY }
        }.max()
        guard let bottom, collectionView.bounds.height > 0 else { return 1 }
        let headerHeight = collectionView.adjustedContentInset.top + extraTopBandHeight
        return Self.pinnedFraction(pinnedBottomInView: bottom - collectionView.contentOffset.y, headerHeight: headerHeight)
    }

    /// Bottom edge in viewport coordinates of the empty header band above the first row.
    var topBandBottom: CGFloat {
        guard isViewLoaded else { return 0 }
        let bandHeight = showsSearchBand ? SearchPill.bandHeight + extraTopBandHeight : 0
        return max(0, bandHeight - collectionView.contentOffset.y)
    }

    static func pinnedFraction(pinnedBottomInView: CGFloat, headerHeight: CGFloat) -> CGFloat {
        guard headerHeight > 0 else { return pinnedBottomInView > 0 ? 1 : 0 }
        return min(max(pinnedBottomInView / headerHeight, 0), 1)
    }

    /// Current vertical scroll offset from the top of content (0 at rest, negative while pulled down).
    var currentScrollOffset: CGFloat {
        guard isViewLoaded else { return 0 }
        return collectionView.contentOffset.y + collectionView.adjustedContentInset.top
    }

    /// Aligns this page's search-bar collapse state with the active page before a horizontal folder swipe or tap,
    /// so the search bar and folder bar never jump or collide with rows during transitions.
    func syncHeaderCollapse(searchHidden: Bool) {
        guard isViewLoaded, showsSearchBand else { return }
        collectionView.layoutIfNeeded()
        padShortList()
        let inset = collectionView.adjustedContentInset.top
        let offset = collectionView.contentOffset.y + inset
        if searchHidden {
            if offset < SearchPill.bandHeight {
                collectionView.contentOffset.y = SearchPill.bandHeight - inset
            }
        } else {
            if offset > 0, offset <= SearchPill.bandHeight + 2 {
                collectionView.contentOffset.y = -inset
            }
        }
    }

    /// Like a long list, a short one can scroll the search band and a revealed hidden archive out of sight,
    /// without scrolling the first chat row underneath the pinned folder bar.
    private func padShortList() {
        var padding: CGFloat = 0
        let bottomSafe = collectionView.adjustedContentInset.bottom - collectionView.contentInset.bottom
        let visible = collectionView.bounds.height - collectionView.adjustedContentInset.top - bottomSafe
        if let first = rows.first(where: { $0.chat != nil || !archiveHidden }),
            let indexPath = dataSource.indexPath(for: .row(first.id)),
            let top = collectionView.layoutAttributesForItem(at: indexPath)?.frame.minY
        {
            let scrollableTop = max(0, top - extraTopBandHeight)
            padding = max(0, scrollableTop + visible - collectionView.contentSize.height)
        } else if showsSearchBand {
            // Even an empty folder can hold the search-hidden offset without bouncing back.
            padding = max(0, SearchPill.bandHeight + visible - collectionView.contentSize.height)
        }
        let minBottom = displayMode == .modern ? bottomContentInset : 0
        let finalBottom = max(minBottom, padding)
        if collectionView.contentInset.bottom != finalBottom { collectionView.contentInset.bottom = finalBottom }
        // Only show the vertical scrollbar when the rows themselves overflow the viewport, not when padded for Search.
        let shouldShowIndicator = padding <= minBottom
        if collectionView.showsVerticalScrollIndicator != shouldShowIndicator {
            collectionView.showsVerticalScrollIndicator = shouldShowIndicator
        }
    }

    private static func hasPinned(_ rows: [ChatListStore.Row]) -> Bool { rows.contains { $0.chat?.isPinned == true } }

    /// Total height of the rows that are about to go and sit wholly above the visible area.
    private func removedHeightAboveViewport(keeping ids: Set<String>) -> CGFloat {
        guard hasApplied else { return 0 }
        let top = collectionView.contentOffset.y + collectionView.adjustedContentInset.top
        return rows.filter { !ids.contains($0.id) }.reduce(0) { total, row in
            guard let indexPath = dataSource.indexPath(for: .row(row.id)),
                let frame = collectionView.layoutAttributesForItem(at: indexPath)?.frame, frame.maxY <= top
            else { return total }
            return total + frame.height
        }
    }

    func setEditing(_ editing: Bool, selection: Set<String>) {
        if collectionView.isEditing != editing {
            if editing { resetSwipeActions() }
            collectionView.isEditing = editing
        }
        let selected = collectionView.indexPathsForSelectedItems ?? []
        for indexPath in selected where !editing || !(rowId(indexPath).map(selection.contains) ?? false) {
            collectionView.deselectItem(at: indexPath, animated: false)
        }
        guard editing else { return }
        for id in selection {
            guard let indexPath = dataSource.indexPath(for: .row(id)), !selected.contains(indexPath) else { continue }
            collectionView.selectItem(at: indexPath, animated: false, scrollPosition: [])
        }
    }

    private func rowId(_ indexPath: IndexPath) -> String? {
        guard case .row(let id)? = dataSource.itemIdentifier(for: indexPath) else { return nil }
        return id
    }

    private func row(at indexPath: IndexPath) -> ChatListStore.Row? { rowId(indexPath).flatMap { rowsById[$0] } }

    // MARK: Separators and swipes

    /// The rows draw their own one-pixel `Hairline`: the system separator is a full point.
    private func separator(at indexPath: IndexPath, _ separator: UIListSeparatorConfiguration) -> UIListSeparatorConfiguration {
        var separator = separator
        separator.topSeparatorVisibility = .hidden
        separator.bottomSeparatorVisibility = .hidden
        return separator
    }

    private func swipeActions(at indexPath: IndexPath, leading: Bool) -> UISwipeActionsConfiguration? {
        guard !collectionView.isEditing, let row = row(at: indexPath) else { return nil }
        let actions = (leading ? self.actions.leading : self.actions.trailing)(row).map { action in
            let contextual = UIContextualAction(style: .normal, title: action.title) { _, _, done in
                action.run()
                done(true)
            }
            contextual.image = UIImage(systemName: action.systemImage)
            contextual.backgroundColor = UIColor(action.tint)
            return contextual
        }
        return actions.isEmpty ? nil : UISwipeActionsConfiguration(actions: actions)
    }

    // MARK: Selection and menus

    func collectionView(
        _ collectionView: UICollectionView, willDisplay cell: UICollectionViewCell, forItemAt indexPath: IndexPath
    ) {
        // A prepared cell may have missed the post-apply refresh of its full-width separator.
        cell.setNeedsUpdateConfiguration()
    }

    func collectionView(_ collectionView: UICollectionView, shouldSelectItemAt indexPath: IndexPath) -> Bool {
        guard let row = row(at: indexPath) else { return false }
        return !collectionView.isEditing || row.chat != nil
    }

    func collectionView(_ collectionView: UICollectionView, didHighlightItemAt indexPath: IndexPath) {
        guard !collectionView.isEditing, let id = rowId(indexPath) else { return }
        pendingHighlightTask?.cancel()
        confirmedHighlightRowId = nil
        // Delay the press highlight briefly (80 ms, matching upstream ListView) so swiping or scrolling never flashes a row.
        pendingHighlightTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(80)) } catch { return }
            guard let self, !Task.isCancelled else { return }
            self.confirmedHighlightRowId = id
            if let cell = self.collectionView.cellForItem(at: indexPath) {
                cell.setNeedsUpdateConfiguration()
            }
        }
    }

    func collectionView(_ collectionView: UICollectionView, didUnhighlightItemAt indexPath: IndexPath) {
        pendingHighlightTask?.cancel()
        pendingHighlightTask = nil
        if confirmedHighlightRowId != nil {
            confirmedHighlightRowId = nil
            collectionView.cellForItem(at: indexPath)?.setNeedsUpdateConfiguration()
        }
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        guard let row = row(at: indexPath) else { return }
        if collectionView.isEditing {
            reportSelection()
        } else {
            pendingHighlightTask?.cancel()
            pendingHighlightTask = nil
            confirmedHighlightRowId = nil
            // Keep the row highlighted immediately on tap until the list reappears (or open fails / stays in split view).
            UIView.performWithoutAnimation {
                collectionView.cellForItem(at: indexPath)?.setNeedsUpdateConfiguration()
            }
            let rowId = row.id
            actions.open(row) { [weak self] in
                guard let self, !self.collectionView.isEditing,
                    let current = self.dataSource.indexPath(for: .row(rowId))
                else { return }
                self.collectionView.deselectItem(at: current, animated: true)
            }
        }
    }

    func collectionView(_ collectionView: UICollectionView, didDeselectItemAt indexPath: IndexPath) {
        if collectionView.isEditing { reportSelection() }
    }

    private func reportSelection() {
        onSelectionChange(Set((collectionView.indexPathsForSelectedItems ?? []).compactMap(rowId)))
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        resetSwipeActions()
        guard !collectionView.isEditing,
            let selected = collectionView.indexPathsForSelectedItems, !selected.isEmpty
        else { return }
        if let coordinator = transitionCoordinator {
            coordinator.animate(
                alongsideTransition: { [weak self] _ in
                    for indexPath in selected { self?.collectionView.deselectItem(at: indexPath, animated: animated) }
                },
                completion: { [weak self] context in
                    guard context.isCancelled else { return }
                    for indexPath in selected {
                        self?.collectionView.selectItem(at: indexPath, animated: false, scrollPosition: [])
                    }
                })
        } else {
            for indexPath in selected { collectionView.deselectItem(at: indexPath, animated: animated) }
        }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        activePeekMenu?.close()
        resetSwipeActions()
    }

    private func configureContextGesture() {
        contextGesture.shouldBegin = { [weak self] point in
            guard let self, !collectionView.isEditing, !hasSwipedRow, activePeekMenu?.isShown != true,
                let indexPath = collectionView.indexPathForItem(at: point),
                let id = rowId(indexPath),
                let row = rowsById[id],
                actions.menu(row) != nil,
                let cell = collectionView.cellForItem(at: indexPath)
            else { return false }
            pressedRowId = id
            pressedCell = cell
            return true
        }
        contextGesture.activationProgress = { [weak self] progress, transition in
            guard let self, let cell = pressedCell else { return }
            ContextPressTransform.apply(progress: progress, transition: transition, to: cell.contentView.layer)
            if case .ended = transition {
                pressedCell = nil
                pressedRowId = nil
            }
        }
        contextGesture.activated = { [weak self] gesture, location in
            guard let self, let id = pressedRowId, let row = rowsById[id], let menuConfig = actions.menu(row),
                let cell = pressedCell, let window = view.window
            else {
                gesture.cancel()
                return
            }
            pressedCell = nil
            pressedRowId = nil

            let cellFrameInWindow = cell.convert(cell.bounds, to: window)
            let pressOrigin = collectionView.convert(location, to: window)
            DiguesHaptics.impact(.medium)

            weak var peekMenu: ChatPeekMenu?
            let previewController = menuConfig.preview(environment) {
                peekMenu?.markPreviewReady()
            }
            let menu = ChatPeekMenu(
                preview: previewController,
                menu: menuConfig.menu(),
                preferredPreviewHeight: menuConfig.preferredPreviewHeight,
                sourceFrame: { [weak self] in
                    guard let self,
                        let indexPath = dataSource.indexPath(for: .row(id)),
                        let currentCell = collectionView.cellForItem(at: indexPath),
                        let currentWindow = view.window
                    else { return cellFrameInWindow }
                    return currentCell.convert(currentCell.bounds, to: currentWindow)
                },
                onWillAnimateIn: { [weak self, weak cell] in
                    if let cell {
                        ContextPressTransform.resetImmediately(cell.contentView.layer)
                    }
                    guard let self else { return }
                    pendingHighlightTask?.cancel()
                    pendingHighlightTask = nil
                    if confirmedHighlightRowId != nil {
                        confirmedHighlightRowId = nil
                        if let indexPath = dataSource.indexPath(for: .row(id)) {
                            collectionView.cellForItem(at: indexPath)?.setNeedsUpdateConfiguration()
                        }
                    }
                },
                onCommit: { menuConfig.commit() },
                onDismiss: { [weak self] in
                    guard let self else { return }
                    activePeekMenu = nil
                    var snapshot = dataSource.snapshot()
                    guard snapshot.itemIdentifiers.contains(.row(id)) else { return }
                    snapshot.reconfigureItems([.row(id)])
                    dataSource.apply(snapshot, animatingDifferences: false)
                }
            )
            peekMenu = menu
            activePeekMenu = menu

            gesture.externalUpdated = { [weak menu, weak self] _, point in
                guard let menu, let self, let window = view.window else { return }
                menu.track(collectionView.convert(point, to: window), state: .changed)
            }
            gesture.externalEnded = { [weak menu, weak self] pair in
                guard let menu, let self, let window = view.window else { return }
                if let (_, point) = pair {
                    menu.track(collectionView.convert(point, to: window), state: .ended)
                } else {
                    menu.track(.zero, state: .cancelled)
                }
            }
            menu.show(over: self, pressOrigin: pressOrigin, waitForReady: menuConfig.waitsForReady)
        }
        collectionView.addGestureRecognizer(contextGesture)
    }

    // MARK: Reordering pinned chats

    /// A pinned chat moves only among the pinned chats.
    func collectionView(
        _ collectionView: UICollectionView, targetIndexPathForMoveOfItemFromOriginalIndexPath originalIndexPath: IndexPath,
        atCurrentIndexPath currentIndexPath: IndexPath, toProposedIndexPath proposedIndexPath: IndexPath
    ) -> IndexPath {
        let pinned = rows.filter { $0.chat?.isPinned == true }.compactMap { dataSource.indexPath(for: .row($0.id)) }
        guard let first = pinned.min(), let last = pinned.max() else { return currentIndexPath }
        return min(max(proposedIndexPath, first), last)
    }

    // MARK: Scrolling

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        actions.scrolled(scrollView.contentOffset.y + scrollView.adjustedContentInset.top, scrollView.isTracking)
        if archiveHidden, let first = rows.first, first.chat == nil, let indexPath = dataSource.indexPath(for: .row(first.id)),
            let frame = collectionView.layoutAttributesForItem(at: indexPath)?.frame,
            frame.maxY <= scrollView.contentOffset.y + scrollView.adjustedContentInset.top
        {
            actions.archiveScrolledAway()
        }
    }

    /// A drag that would stop with the search band half shown settles fully open or fully closed.
    func scrollViewWillEndDragging(
        _ scrollView: UIScrollView, withVelocity velocity: CGPoint, targetContentOffset: UnsafeMutablePointer<CGPoint>
    ) {
        let inset = scrollView.adjustedContentInset.top
        guard showsSearchBand, let reveal = SearchPillScroll.snapTarget(offset: targetContentOffset.pointee.y + inset)
        else { return }
        targetContentOffset.pointee.y = (reveal ? 0 : SearchPill.bandHeight) - inset
    }
}

/// A one-pixel separator at the bottom of a row. A full-width one runs from the cell's edge; an inset one starts at the
/// text column of the content view, so it follows the edit-mode indent, and ends 16pt before the cell's edge.
private final class Hairline: UIView {
    private var fromCell: NSLayoutConstraint?
    private var fromContent: NSLayoutConstraint?
    private var trailing: NSLayoutConstraint?
    private var height: NSLayoutConstraint?

    static func installed(in cell: UICollectionViewCell) -> Hairline {
        if let line = cell.subviews.lazy.compactMap({ $0 as? Hairline }).first { return line }
        let line = Hairline()
        line.translatesAutoresizingMaskIntoConstraints = false
        line.isUserInteractionEnabled = false
        cell.addSubview(line)
        line.fromCell = line.leadingAnchor.constraint(equalTo: cell.leadingAnchor)
        line.fromContent = line.leadingAnchor.constraint(equalTo: cell.contentView.leadingAnchor)
        line.trailing = cell.trailingAnchor.constraint(equalTo: line.trailingAnchor)
        line.height = line.heightAnchor.constraint(equalToConstant: 1)
        NSLayoutConstraint.activate(
            [
                line.fromCell, line.trailing, line.height, line.bottomAnchor.constraint(equalTo: cell.bottomAnchor),
            ].compactMap { $0 })
        return line
    }

    func update(color: UIColor, scale: CGFloat, leading: CGFloat, trailing: CGFloat) {
        backgroundColor = color
        fromCell?.isActive = leading == 0
        fromContent?.constant = leading
        fromContent?.isActive = leading != 0
        self.trailing?.constant = trailing
        height?.constant = 1 / max(scale, 1)
    }
}
