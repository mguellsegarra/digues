// Adapted from Telegram for iOS (GPL-2.0-or-later), see NOTICE

import SwiftUI
import UIKit

/// Pure UIKit Settings Search screen: Liquid Glass search pill with close button, recent searches with `RECENT` / `Clear`
/// header and swipe-to-delete, and grouped category-icon search results with breadcrumb trails.
final class SettingsSearchController: UIViewController, UITableViewDataSource, UITableViewDelegate {
    private var theme: DiguesTheme
    private var accountId: Int
    private var allItems: [SettingsSearchItem]
    private var itemsById: [String: SettingsSearchItem]
    private let recentStore: SettingsSearchRecentStore
    private let onSelectItem: (SettingsSearchItem) -> Void
    private let onDismiss: () -> Void

    private var query = ""
    private var recentItems: [SettingsSearchItem] = []
    private var results: [SettingsSearchItem] = []
    private var resultShowIcon: [Bool] = []
    private var keyboardHeight: CGFloat = 0
    private var isDismissing = false

    private let backdropView = UIView()
    private let recentTableView = UITableView(frame: .zero, style: .plain)
    private let resultsTableView = UITableView(frame: .zero, style: .plain)
    private let headerFadeView = HeaderEdgeEffectView()
    private let searchBarView = SettingsSearchBarView()
    private let emptyLabel: UILabel = {
        let label = UILabel()
        label.textAlignment = .center
        label.numberOfLines = 0
        label.isHidden = true
        return label
    }()

    init(
        theme: DiguesTheme,
        accountId: Int,
        allItems: [SettingsSearchItem],
        recentStore: SettingsSearchRecentStore = SettingsSearchRecentStore(),
        onSelectItem: @escaping (SettingsSearchItem) -> Void,
        onDismiss: @escaping () -> Void
    ) {
        self.theme = theme
        self.accountId = accountId
        self.allItems = allItems
        self.itemsById = Dictionary(allItems.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        self.recentStore = recentStore
        self.onSelectItem = onSelectItem
        self.onDismiss = onDismiss
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Use init(theme:accountId:allItems:recentStore:onSelectItem:onDismiss:)") }

    override var keyCommands: [UIKeyCommand]? {
        [UIKeyCommand(input: UIKeyCommand.inputEscape, modifierFlags: [], action: #selector(handleEscape))]
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        view.accessibilityViewIsModal = true

        view.addSubview(backdropView)
        configureTable(recentTableView)
        configureTable(resultsTableView)
        resultsTableView.isHidden = true

        recentTableView.register(SettingsSearchRecentCell.self, forCellReuseIdentifier: SettingsSearchRecentCell.reuseId)
        recentTableView.register(
            SettingsSearchRecentHeaderView.self,
            forHeaderFooterViewReuseIdentifier: SettingsSearchRecentHeaderView.reuseId
        )
        resultsTableView.register(SettingsSearchResultCell.self, forCellReuseIdentifier: SettingsSearchResultCell.reuseId)

        view.addSubview(recentTableView)
        view.addSubview(resultsTableView)
        view.addSubview(emptyLabel)
        view.addSubview(headerFadeView)
        view.addSubview(searchBarView)

        searchBarView.onTextChanged = { [weak self] text in
            self?.updateQuery(text)
        }
        searchBarView.onCancel = { [weak self] in
            self?.onDismiss()
        }

        registerForTraitChanges([UITraitPreferredContentSizeCategory.self, UITraitUserInterfaceStyle.self]) {
            (self: Self, _: UITraitCollection) in
            self.applyTheme()
            self.recentTableView.reloadData()
            self.resultsTableView.reloadData()
        }

        NotificationCenter.default.addObserver(
            self, selector: #selector(keyboardWillChangeFrame(_:)),
            name: UIResponder.keyboardWillChangeFrameNotification, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(keyboardWillHide(_:)),
            name: UIResponder.keyboardWillHideNotification, object: nil)

        applyTheme()
        reloadRecents()
    }

    private func configureTable(_ table: UITableView) {
        table.dataSource = self
        table.delegate = self
        table.separatorStyle = .none
        table.keyboardDismissMode = .onDrag
        table.contentInsetAdjustmentBehavior = .never
        table.insetsContentViewsToSafeArea = false
        table.sectionHeaderTopPadding = 0
        table.tableFooterView = UIView()
        table.estimatedRowHeight = 0
        table.estimatedSectionHeaderHeight = 0
        table.estimatedSectionFooterHeight = 0
    }

    func update(theme: DiguesTheme, accountId: Int, allItems: [SettingsSearchItem]) {
        let themeChanged = self.theme != theme
        let accountChanged = self.accountId != accountId
        let itemsChanged = self.allItems != allItems
        self.theme = theme
        self.accountId = accountId
        self.allItems = allItems
        if itemsChanged {
            self.itemsById = Dictionary(allItems.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        }
        guard isViewLoaded else { return }
        if themeChanged { applyTheme() }
        if accountChanged || itemsChanged {
            reloadRecents()
            if !query.isEmpty { updateQuery(query) }
        } else if themeChanged {
            recentTableView.reloadData()
            resultsTableView.reloadData()
        }
    }

    private func applyTheme() {
        let plainBackground = UIColor(theme.list.plainBackground)
        backdropView.backgroundColor = plainBackground
        recentTableView.backgroundColor = plainBackground
        resultsTableView.backgroundColor = plainBackground
        headerFadeView.backgroundColor = plainBackground
        searchBarView.apply(theme: theme)

        emptyLabel.font = DiguesInterFont.uiFont(
            size: DiguesTypography.scaled(16, compatibleWith: traitCollection), weight: .regular)
        emptyLabel.textColor = UIColor(theme.list.secondaryText)
        emptyLabel.text = String(localized: "No Results")
    }

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        view.setNeedsLayout()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let bounds = view.bounds
        let safe = view.safeAreaInsets
        let topSafe = max(safe.top, view.window?.safeAreaInsets.top ?? 0)
        let topBarHeight = topSafe + SettingsSearchBarView.fieldHeight + SettingsSearchBarView.barVerticalPadding * 2

        backdropView.frame = bounds
        searchBarView.frame = CGRect(x: 0, y: 0, width: bounds.width, height: topBarHeight)
        headerFadeView.frame = CGRect(x: 0, y: 0, width: bounds.width, height: topBarHeight + 10)

        recentTableView.frame = bounds
        resultsTableView.frame = bounds

        let bottomInset = max(safe.bottom, keyboardHeight)
        let insets = UIEdgeInsets(top: topBarHeight, left: 0, bottom: bottomInset, right: 0)
        if recentTableView.contentInset != insets {
            let wasAtTop = recentTableView.contentOffset.y <= -recentTableView.contentInset.top + 1
            recentTableView.contentInset = insets
            recentTableView.verticalScrollIndicatorInsets = insets
            if wasAtTop { recentTableView.contentOffset = CGPoint(x: 0, y: -topBarHeight) }
        }
        if resultsTableView.contentInset != insets {
            let wasAtTop = resultsTableView.contentOffset.y <= -resultsTableView.contentInset.top + 1
            resultsTableView.contentInset = insets
            resultsTableView.verticalScrollIndicatorInsets = insets
            if wasAtTop { resultsTableView.contentOffset = CGPoint(x: 0, y: -topBarHeight) }
        }

        let visibleHeight = max(0, bounds.height - topBarHeight - bottomInset)
        let labelSize = emptyLabel.sizeThatFits(CGSize(width: max(0, bounds.width - 48), height: visibleHeight))
        emptyLabel.frame = CGRect(
            x: floor((bounds.width - labelSize.width) / 2),
            y: topBarHeight + floor((visibleHeight - labelSize.height) / 2),
            width: labelSize.width,
            height: labelSize.height
        )
    }

    // MARK: Presentation

    func animatePresentation(alongside barAnimation: (() -> Void)? = nil) {
        view.layoutIfNeeded()
        if UIAccessibility.isReduceMotionEnabled {
            barAnimation?()
            backdropView.alpha = 1
            recentTableView.alpha = 1
            headerFadeView.alpha = HeaderEdgeEffectView.tintAlpha
            searchBarView.animateEntrance()
            searchBarView.focusField()
            UIAccessibility.post(notification: .screenChanged, argument: searchBarView.textField)
            return
        }
        backdropView.alpha = 0
        recentTableView.alpha = 0
        headerFadeView.alpha = 0
        searchBarView.prepareForEntrance()
        searchBarView.focusField()

        UIView.animate(withDuration: 0.22, delay: 0, options: [.curveEaseOut, .allowUserInteraction]) {
            barAnimation?()
            self.backdropView.alpha = 1
            self.recentTableView.alpha = 1
            self.headerFadeView.alpha = HeaderEdgeEffectView.tintAlpha
        } completion: { _ in
            UIAccessibility.post(notification: .screenChanged, argument: self.searchBarView.textField)
        }
        UIView.animate(
            withDuration: 0.36, delay: 0, usingSpringWithDamping: 0.88, initialSpringVelocity: 0,
            options: [.allowUserInteraction]
        ) {
            self.searchBarView.animateEntrance()
        }
    }

    func animateDismissal(alongside barAnimation: (() -> Void)? = nil, completion: @escaping () -> Void) {
        guard !isDismissing else { return }
        isDismissing = true
        searchBarView.dismissKeyboard()
        if UIAccessibility.isReduceMotionEnabled {
            barAnimation?()
            completion()
            UIAccessibility.post(notification: .screenChanged, argument: nil)
            return
        }
        UIView.animate(withDuration: 0.22, delay: 0, options: [.curveEaseInOut]) {
            barAnimation?()
            self.backdropView.alpha = 0
            self.recentTableView.alpha = 0
            self.resultsTableView.alpha = 0
            self.emptyLabel.alpha = 0
            self.headerFadeView.alpha = 0
            self.searchBarView.animateExit()
        } completion: { _ in
            completion()
            UIAccessibility.post(notification: .screenChanged, argument: nil)
        }
    }

    // MARK: Search & Recents

    private func reloadRecents() {
        let ids = recentStore.recentIds(accountId: accountId)
        recentItems = ids.compactMap { itemsById[$0] }
        recentTableView.reloadData()
    }

    private func updateQuery(_ text: String) {
        query = text
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            results = []
            resultShowIcon = []
            resultsTableView.isHidden = true
            emptyLabel.isHidden = true
            recentTableView.isHidden = false
            resultsTableView.reloadData()
            return
        }

        let found = SettingsSearchEngine.search(items: allItems, query: trimmed)
        results = found
        var icons: [Bool] = []
        icons.reserveCapacity(found.count)
        var previousIcon: SettingsSearchIcon?
        for item in found {
            icons.append(previousIcon != item.icon)
            previousIcon = item.icon
        }
        resultShowIcon = icons

        recentTableView.isHidden = true
        resultsTableView.isHidden = found.isEmpty
        emptyLabel.isHidden = !found.isEmpty
        resultsTableView.reloadData()
        if !found.isEmpty {
            resultsTableView.setContentOffset(CGPoint(x: 0, y: -resultsTableView.contentInset.top), animated: false)
        }
    }

    @objc private func handleEscape() {
        onDismiss()
    }

    // MARK: Keyboard

    @objc private func keyboardWillChangeFrame(_ notification: Notification) {
        guard view.window != nil,
            let frameValue = notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect
        else { return }
        let localFrame = view.convert(frameValue, from: nil)
        let overlap = max(0, view.bounds.maxY - localFrame.minY)
        updateKeyboardHeight(overlap, notification: notification)
    }

    @objc private func keyboardWillHide(_ notification: Notification) {
        updateKeyboardHeight(0, notification: notification)
    }

    private func updateKeyboardHeight(_ height: CGFloat, notification: Notification) {
        guard abs(keyboardHeight - height) > 0.5 else { return }
        keyboardHeight = height
        let duration = (notification.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double) ?? 0.25
        let curveRaw = (notification.userInfo?[UIResponder.keyboardAnimationCurveUserInfoKey] as? UInt) ?? 7
        let options = UIView.AnimationOptions(rawValue: curveRaw << 16)
        UIView.animate(withDuration: duration, delay: 0, options: options) {
            self.view.setNeedsLayout()
            self.view.layoutIfNeeded()
        }
    }

    // MARK: UITableViewDataSource

    func numberOfSections(in tableView: UITableView) -> Int {
        if tableView === recentTableView {
            return recentItems.isEmpty ? 0 : 1
        }
        return 1
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        tableView === recentTableView ? recentItems.count : results.count
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        if tableView === recentTableView {
            let cell =
                tableView.dequeueReusableCell(
                    withIdentifier: SettingsSearchRecentCell.reuseId, for: indexPath) as! SettingsSearchRecentCell
            let item = recentItems[indexPath.row]
            cell.configure(item: item, isLast: indexPath.row == recentItems.count - 1, theme: theme)
            return cell
        }
        let cell =
            tableView.dequeueReusableCell(
                withIdentifier: SettingsSearchResultCell.reuseId, for: indexPath) as! SettingsSearchResultCell
        let item = results[indexPath.row]
        cell.configure(
            item: item,
            showIcon: resultShowIcon[indexPath.row],
            isFirst: indexPath.row == 0,
            isLast: indexPath.row == results.count - 1,
            theme: theme
        )
        return cell
    }

    // MARK: UITableViewDelegate

    func tableView(_ tableView: UITableView, heightForRowAt indexPath: IndexPath) -> CGFloat {
        let item = tableView === recentTableView ? recentItems[indexPath.row] : results[indexPath.row]
        let isRTL = view.effectiveUserInterfaceLayoutDirection == .rightToLeft
        let subtitle = item.formattedBreadcrumbs(isRTL: isRTL)
        let safe = view.safeAreaInsets
        let horizontal =
            tableView === recentTableView
            ? SettingsSearchRecentCell.horizontalInset * 2 + safe.left + safe.right
            : SettingsSearchResultCell.contentInset + 16 + safe.left + safe.right
        let textWidth = max(40, tableView.bounds.width - horizontal)

        let titleFont = DiguesInterFont.uiFont(
            size: DiguesTypography.scaled(17, compatibleWith: traitCollection), weight: .regular)
        let maxTitleHeight = ceil(titleFont.lineHeight * 2)
        let titleRect = (item.title as NSString).boundingRect(
            with: CGSize(width: textWidth, height: maxTitleHeight),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: titleFont],
            context: nil
        )
        let titleHeight = min(ceil(titleRect.height), maxTitleHeight)

        if subtitle.isEmpty {
            return ceil(30 + titleHeight)
        }
        let subtitleFont = DiguesInterFont.uiFont(
            size: DiguesTypography.scaled(13, compatibleWith: traitCollection), weight: .regular)
        let extra = max(9, ceil(subtitleFont.lineHeight) - 6)
        return ceil(30 + titleHeight + extra)
    }

    func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
        guard tableView === recentTableView, !recentItems.isEmpty else { return nil }
        let header =
            tableView.dequeueReusableHeaderFooterView(
                withIdentifier: SettingsSearchRecentHeaderView.reuseId) as! SettingsSearchRecentHeaderView
        header.configure(theme: theme) { [weak self] in
            guard let self else { return }
            self.recentStore.clear(accountId: self.accountId)
            self.reloadRecents()
        }
        return header
    }

    func tableView(_ tableView: UITableView, heightForHeaderInSection section: Int) -> CGFloat {
        guard tableView === recentTableView, !recentItems.isEmpty else { return 0 }
        return SettingsSearchRecentHeaderView.height(compatibleWith: traitCollection)
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        let item = tableView === recentTableView ? recentItems[indexPath.row] : results[indexPath.row]
        recentStore.add(item.id, accountId: accountId)
        searchBarView.dismissKeyboard()
        onSelectItem(item)
        DispatchQueue.main.async { [weak self] in
            self?.reloadRecents()
        }
    }

    func tableView(
        _ tableView: UITableView, trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath
    ) -> UISwipeActionsConfiguration? {
        guard tableView === recentTableView else { return nil }
        let item = recentItems[indexPath.row]
        let delete = UIContextualAction(style: .destructive, title: String(localized: "Delete")) { [weak self] _, _, done in
            guard let self else {
                done(false)
                return
            }
            self.recentStore.remove(item.id, accountId: self.accountId)
            self.reloadRecents()
            done(true)
        }
        return UISwipeActionsConfiguration(actions: [delete])
    }
}

/// Bridges `SettingsSearchController` onto the Settings tab's `UINavigationController` so the pure UIKit search UI
/// covers the Settings list and navigation bar without shifting safe area insets, while keeping `TabRouter.push` working.
struct SettingsSearchHost: UIViewControllerRepresentable {
    let isPresented: Bool
    let theme: DiguesTheme
    let accountId: Int
    let allItems: [SettingsSearchItem]
    let onSelectItem: (SettingsSearchItem) -> Void
    let onDismiss: () -> Void

    @MainActor final class Coordinator {
        weak var navigation: UINavigationController?
        var overlay: SettingsSearchController?
        var dismissingOverlay: SettingsSearchController?
        var desiredPresented = false
        var latestTheme: DiguesTheme
        var latestAccountId: Int
        var latestItems: [SettingsSearchItem]
        var onSelectItem: (SettingsSearchItem) -> Void
        var onDismiss: () -> Void

        init(
            theme: DiguesTheme,
            accountId: Int,
            allItems: [SettingsSearchItem],
            onSelectItem: @escaping (SettingsSearchItem) -> Void,
            onDismiss: @escaping () -> Void
        ) {
            self.latestTheme = theme
            self.latestAccountId = accountId
            self.latestItems = allItems
            self.onSelectItem = onSelectItem
            self.onDismiss = onDismiss
        }

        func present(in navigation: UINavigationController) {
            if let old = dismissingOverlay {
                detach(old)
                dismissingOverlay = nil
            }
            guard overlay == nil else { return }
            self.navigation = navigation
            navigation.navigationBar.isUserInteractionEnabled = false

            let controller = SettingsSearchController(
                theme: latestTheme,
                accountId: latestAccountId,
                allItems: latestItems,
                onSelectItem: { [weak self] item in self?.onSelectItem(item) },
                onDismiss: { [weak self] in self?.onDismiss() }
            )
            navigation.addChild(controller)
            controller.view.frame = navigation.view.bounds
            controller.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            navigation.view.addSubview(controller.view)
            controller.didMove(toParent: navigation)
            navigation.view.layoutIfNeeded()
            overlay = controller
            controller.animatePresentation {
                navigation.navigationBar.alpha = 0
            }
        }

        func dismiss(animated: Bool) {
            if !animated, let old = dismissingOverlay {
                detach(old)
                dismissingOverlay = nil
            }
            guard let controller = overlay else {
                if !animated { restoreNavigationBar() }
                return
            }
            overlay = nil
            if animated {
                dismissingOverlay = controller
                controller.animateDismissal(
                    alongside: { [weak self] in
                        guard let self, self.overlay == nil else { return }
                        self.navigation?.navigationBar.alpha = 1
                    },
                    completion: { [weak self] in
                        guard let self else { return }
                        if self.dismissingOverlay === controller {
                            self.dismissingOverlay = nil
                        }
                        self.detach(controller)
                        if self.overlay == nil {
                            self.restoreNavigationBar()
                        }
                    }
                )
            } else {
                detach(controller)
                restoreNavigationBar()
            }
        }

        private func detach(_ controller: SettingsSearchController) {
            controller.willMove(toParent: nil)
            controller.view.removeFromSuperview()
            controller.removeFromParent()
        }

        private func restoreNavigationBar() {
            navigation?.navigationBar.alpha = 1
            navigation?.navigationBar.isUserInteractionEnabled = true
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(
            theme: theme,
            accountId: accountId,
            allItems: allItems,
            onSelectItem: onSelectItem,
            onDismiss: onDismiss
        )
    }

    func makeUIViewController(context: Context) -> UIViewController {
        let controller = UIViewController()
        controller.view.isHidden = true
        controller.view.isUserInteractionEnabled = false
        return controller
    }

    func updateUIViewController(_ controller: UIViewController, context: Context) {
        let coordinator = context.coordinator
        coordinator.onSelectItem = onSelectItem
        coordinator.onDismiss = onDismiss
        coordinator.latestTheme = theme
        coordinator.latestAccountId = accountId
        coordinator.latestItems = allItems
        coordinator.desiredPresented = isPresented

        if let existing = coordinator.overlay {
            existing.update(theme: theme, accountId: accountId, allItems: allItems)
        }

        let needsPresent = isPresented && coordinator.overlay == nil
        let needsDismiss = !isPresented && coordinator.overlay != nil
        guard needsPresent || needsDismiss else { return }

        DispatchQueue.main.async {
            if coordinator.desiredPresented {
                guard coordinator.overlay == nil, let navigation = controller.navigationController else { return }
                coordinator.present(in: navigation)
            } else if coordinator.overlay != nil {
                coordinator.dismiss(animated: true)
            }
        }
    }

    static func dismantleUIViewController(_ controller: UIViewController, coordinator: Coordinator) {
        coordinator.desiredPresented = false
        coordinator.dismiss(animated: false)
    }
}
