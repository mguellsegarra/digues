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
    var selfName: String?
    var open: (ChatListStore.Row) -> Void = { _ in }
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
    let archiveHidden: Bool
    let isEditing: Bool
    @Binding var selection: Set<String>
    let actions: ChatListRowActions

    func makeUIViewController(context: Context) -> ChatListCollectionController { ChatListCollectionController() }

    func updateUIViewController(_ controller: ChatListCollectionController, context: Context) {
        controller.actions = actions
        controller.environment = context.environment
        controller.onSelectionChange = { selection = $0 }
        controller.update(
            rows: rows, showsSearchBand: showsSearchBand, archiveHidden: archiveHidden,
            theme: context.environment.diguesTheme)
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
    private var collectionView: UICollectionView!
    private var dataSource: UICollectionViewDiffableDataSource<Int, Item>!
    private var rows: [ChatListStore.Row] = []
    private var rowsById: [String: ChatListStore.Row] = [:]
    private var showsSearchBand = false
    private var archiveHidden = false
    private var theme = DiguesTheme.classic
    private var hasApplied = false
    /// The pinned fill behind the pinned rows, so a swiped pinned row uncovers it instead of the list's own background.
    private let pinnedBand = UIView()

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
        collectionView.keyboardDismissMode = .onDrag
        collectionView.allowsMultipleSelectionDuringEditing = true
        collectionView.delegate = self
        collectionView.backgroundView = UIView()
        collectionView.backgroundView?.addSubview(pinnedBand)
        view = collectionView

        let band = UICollectionView.CellRegistration<UICollectionViewListCell, Item> { cell, _, _ in
            cell.contentConfiguration = UIHostingConfiguration { Color.clear.frame(height: SearchPill.bandHeight) }
                .margins(.all, 0).minSize(width: 0, height: 0)
            cell.backgroundConfiguration = .clear()
            cell.isAccessibilityElement = false
            cell.accessibilityElementsHidden = true
        }
        let row = UICollectionView.CellRegistration<UICollectionViewListCell, String> { [weak self] cell, _, id in
            guard let self, let row = rowsById[id] else { return }
            configure(cell, row: row)
        }
        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { list, indexPath, item in
            switch item {
            case .band: list.dequeueConfiguredReusableCell(using: band, for: indexPath, item: item)
            case .row(let id): list.dequeueConfiguredReusableCell(using: row, for: indexPath, item: id)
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
            actions.reorderPinned(rows.compactMap { $0.chat?.isPinned == true ? $0.chat?.id : nil })
        }
    }

    private func configure(_ cell: UICollectionViewListCell, row: ChatListStore.Row) {
        let theme = theme, archiveHidden = archiveHidden, selfName = actions.selfName
        cell.contentConfiguration = UIHostingConfiguration {
            Group {
                switch row {
                case .chat(let item): ChatListRow(item: item, selfName: selfName)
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
        cell.configurationUpdateHandler = { cell, state in
            var background = UIBackgroundConfiguration.listCell().updated(for: state)
            if state.isSwiped {
                background.backgroundColor = swiped
            } else if !state.isHighlighted, !(state.isSelected && !state.isEditing) {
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

    func update(
        rows newRows: [ChatListStore.Row], showsSearchBand: Bool, archiveHidden: Bool, theme: DiguesTheme
    ) {
        let restyle =
            theme != self.theme || archiveHidden != self.archiveHidden || Self.hasPinned(newRows) != Self.hasPinned(rows)
        guard restyle || newRows != rows || showsSearchBand != self.showsSearchBand || !hasApplied else { return }
        let changed = Set(newRows.filter { row in rowsById[row.id].map { $0 != row } ?? false }.map(\.id))
        let removedAbove = removedHeightAboveViewport(keeping: Set(newRows.map(\.id)))
        self.theme = theme
        self.archiveHidden = archiveHidden
        self.showsSearchBand = showsSearchBand
        rows = newRows
        rowsById = Dictionary(newRows.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })

        var snapshot = NSDiffableDataSourceSnapshot<Int, Item>()
        snapshot.appendSections([0])
        if showsSearchBand { snapshot.appendItems([.band]) }
        snapshot.appendItems(newRows.map { .row($0.id) })
        let kept = newRows.map(\.id).filter { dataSource.snapshot().itemIdentifiers.contains(.row($0)) }
        snapshot.reconfigureItems((restyle ? kept : kept.filter(changed.contains)).map { .row($0) })
        // A row leaving above the visible rows would pull them up by its height; keep them still instead.
        let animate = hasApplied && removedAbove == 0 && view.window != nil
        let offset = collectionView.contentOffset.y
        dataSource.apply(snapshot, animatingDifferences: animate)
        if removedAbove > 0 || collectionView.isTracking {
            // Under the finger, sizing an inserted row from its estimate nudges the offset; the pull must not move.
            collectionView.layoutIfNeeded()
            collectionView.contentOffset.y = offset - removedAbove
        }
        hasApplied = true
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
        padShortList()
        let frames = rows.lazy.filter(looksPinned).compactMap { [self] row in
            dataSource.indexPath(for: .row(row.id)).flatMap { collectionView.layoutAttributesForItem(at: $0)?.frame }
        }
        guard let top = frames.map(\.minY).min(), let bottom = frames.map(\.maxY).max() else {
            pinnedBand.frame.size.height = 0
            return
        }
        pinnedBand.backgroundColor = UIColor(theme.chatList.pinnedBackground)
        pinnedBand.frame = CGRect(
            x: 0, y: top - collectionView.contentOffset.y, width: collectionView.bounds.width, height: bottom - top)
    }

    /// Like a long list, a short one can scroll the search band and a revealed hidden archive out of sight.
    private func padShortList() {
        var padding: CGFloat = 0
        if let first = rows.first(where: { $0.chat != nil || !archiveHidden }),
            let indexPath = dataSource.indexPath(for: .row(first.id)),
            let top = collectionView.layoutAttributesForItem(at: indexPath)?.frame.minY
        {
            let bottomSafe = collectionView.adjustedContentInset.bottom - collectionView.contentInset.bottom
            let visible = collectionView.bounds.height - collectionView.adjustedContentInset.top - bottomSafe
            padding = max(0, top + visible - collectionView.contentSize.height)
        }
        if collectionView.contentInset.bottom != padding { collectionView.contentInset.bottom = padding }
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
        if collectionView.isEditing != editing { collectionView.isEditing = editing }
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

    private func separator(at indexPath: IndexPath, _ separator: UIListSeparatorConfiguration) -> UIListSeparatorConfiguration {
        var separator = separator
        separator.color = UIColor(theme.list.separator)
        separator.topSeparatorVisibility = .hidden
        guard let id = rowId(indexPath), let index = rows.firstIndex(where: { $0.id == id }) else {
            separator.bottomSeparatorVisibility = .hidden
            return separator
        }
        let fullWidth = ChatListContent.fullWidthSeparator(rows: rows, index: index)
        separator.bottomSeparatorInsets = NSDirectionalEdgeInsets(
            top: 0, leading: fullWidth ? 0 : DiguesMetrics.ChatList.separatorLeadingInset, bottom: 0,
            trailing: fullWidth ? 0 : DiguesMetrics.ChatList.separatorTrailingInset)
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

    func collectionView(_ collectionView: UICollectionView, shouldSelectItemAt indexPath: IndexPath) -> Bool {
        guard let row = row(at: indexPath) else { return false }
        return !collectionView.isEditing || row.chat != nil
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        guard let row = row(at: indexPath) else { return }
        if collectionView.isEditing {
            reportSelection()
        } else {
            collectionView.deselectItem(at: indexPath, animated: true)
            actions.open(row)
        }
    }

    func collectionView(_ collectionView: UICollectionView, didDeselectItemAt indexPath: IndexPath) {
        if collectionView.isEditing { reportSelection() }
    }

    private func reportSelection() {
        onSelectionChange(Set((collectionView.indexPathsForSelectedItems ?? []).compactMap(rowId)))
    }

    func collectionView(
        _ collectionView: UICollectionView, contextMenuConfigurationForItemsAt indexPaths: [IndexPath], point: CGPoint
    ) -> UIContextMenuConfiguration? {
        guard !collectionView.isEditing, indexPaths.count == 1, let id = rowId(indexPaths[0]),
            let row = rowsById[id], let menu = actions.menu(row)
        else { return nil }
        let environment = environment
        return UIContextMenuConfiguration(
            identifier: id as NSString, previewProvider: { menu.preview(environment) }, actionProvider: { _ in menu.menu() })
    }

    func collectionView(
        _ collectionView: UICollectionView, willPerformPreviewActionForMenuWith configuration: UIContextMenuConfiguration,
        animator: any UIContextMenuInteractionCommitAnimating
    ) {
        guard let id = configuration.identifier as? String, let row = rowsById[id], let menu = actions.menu(row) else { return }
        animator.preferredCommitStyle = .dismiss
        animator.addAnimations { menu.commit() }
    }

    func collectionView(
        _ collectionView: UICollectionView, willEndContextMenuInteraction configuration: UIContextMenuConfiguration,
        animator: (any UIContextMenuInteractionAnimating)?
    ) {
        guard let id = configuration.identifier as? String else { return }
        // A menu action can change the row while the menu hides it; draw it again once it is back in the list.
        animator?.addCompletion { [weak self] in
            guard let self else { return }
            var snapshot = dataSource.snapshot()
            guard snapshot.itemIdentifiers.contains(.row(id)) else { return }
            snapshot.reconfigureItems([.row(id)])
            dataSource.apply(snapshot, animatingDifferences: false)
        }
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
