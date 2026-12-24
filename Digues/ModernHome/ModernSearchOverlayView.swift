import Chatmail
import SwiftUI
import UIKit

/// Pure UIKit Search overlay for New Design Home: filter pills at the top, live results list in the middle
/// (with failure + Retry handling and live core event refresh), and a Liquid Glass search bar above the keyboard.
final class ModernSearchOverlayView: UIView, UICollectionViewDelegate, UITextFieldDelegate {
    enum Filter: String, CaseIterable {
        case all, messages, chats, groups

        var title: String {
            switch self {
            case .all: String(localized: "All")
            case .messages: String(localized: "Messages")
            case .chats: String(localized: "Chats")
            case .groups: String(localized: "Groups")
            }
        }
    }

    private enum ResultItem: Hashable {
        case chat(Int)
        case contact(Int)
        case message(Int)
    }

    var onDismiss: (() -> Void)?
    var onOpenRoute: ((ChatListRoute) -> Void)?

    private let filterBar = ModernFilterBar()
    private let recentsBar = UIStackView()
    private let recentsTitleLabel = UILabel()
    private let clearRecentsButton = UIButton(type: .system)
    private var collectionTopToFilter: NSLayoutConstraint!
    private var collectionTopToRecents: NSLayoutConstraint!
    private var collectionView: UICollectionView!
    private var dataSource: UICollectionViewDiffableDataSource<Int, ResultItem>!
    private let bottomBar = UIView()
    private let searchGlass = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
    private let searchIcon = UIImageView()
    private let textField = UITextField()
    private let closeGlass = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
    private let closeButton = UIButton(type: .system)
    private let emptyLabel = UILabel()
    private let errorStack = UIStackView()
    private let errorLabel = UILabel()
    private let retryButton = UIButton(type: .system)
    private let pageRetryBar = UIStackView()
    private let pageRetryLabel = UILabel()
    private let pageRetryButton = UIButton(type: .system)

    private var activeFilter: Filter = .all
    private var chatsById: [Int: ChatListItem] = [:]
    private var contactsById: [Int: PeerContact] = [:]
    private var hitsById: [Int: ChatListSearch.Hit] = [:]
    private var search: ChatListSearch?
    private var store: ChatListStore?
    private var currentTheme = DiguesTheme.classic
    private var searchTask: Task<Void, Never>?
    private var pageTask: Task<Void, Never>?

    override init(frame: CGRect) {
        super.init(frame: frame)
        setupViews()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func setupViews() {
        filterBar.translatesAutoresizingMaskIntoConstraints = false
        filterBar.onSelect = { [weak self] id in
            guard let self, let filter = Filter(rawValue: id) else { return }
            activeFilter = filter
            updateFilterPills()
            reloadResults()
        }

        var listConfig = UICollectionLayoutListConfiguration(appearance: .plain)
        listConfig.backgroundColor = .clear
        listConfig.showsSeparators = false
        collectionView = UICollectionView(
            frame: .zero,
            collectionViewLayout: UICollectionViewCompositionalLayout.list(using: listConfig))
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        collectionView.backgroundColor = .clear
        collectionView.clipsToBounds = true
        collectionView.alwaysBounceVertical = true
        collectionView.contentInset = UIEdgeInsets(top: 0, left: 0, bottom: 72, right: 0)
        collectionView.verticalScrollIndicatorInsets = UIEdgeInsets(top: 0, left: 0, bottom: 68, right: 0)
        collectionView.keyboardDismissMode = .interactive
        collectionView.delegate = self

        let cellReg = UICollectionView.CellRegistration<ModernChatRowCell, ResultItem> { [weak self] cell, _, item in
            guard let self else { return }
            switch item {
            case .chat(let id):
                guard let chat = chatsById[id] else { return }
                let isLocked = store.map { ChatLockPreferences.isLocked(accountId: $0.accountId, chatId: chat.id) } ?? false
                let subtitle = search?.term.isEmpty == true ? search?.recentSubtitle(chat) : nil
                if !isLocked, let subtitle, !subtitle.isEmpty {
                    cell.configure(
                        ModernChatRowCell.Model(
                            id: "recent-\(chat.id)",
                            chatId: chat.id,
                            title: chat.displayName,
                            preview: subtitle,
                            isActionPreview: false,
                            timestamp: "",
                            deliveryStatus: nil,
                            unreadCount: chat.freshMessageCounter,
                            isMuted: chat.isMuted,
                            isSilent: false,
                            isPinned: false,
                            isDraft: false,
                            isArchivedRow: false,
                            isSelfTalk: chat.isSelfTalk,
                            isDeviceTalk: chat.isDeviceTalk,
                            isContactRequest: chat.isContactRequest,
                            isLocked: false,
                            avatarPath: chat.avatarPath,
                            avatarColor: chat.avatarContactColor,
                            avatarSeedId: chat.id,
                            mediaPreview: nil,
                            folderTagColors: []
                        ),
                        theme: currentTheme)
                } else {
                    cell.configure(
                        ModernChatRowCell.makeModel(
                            for: .chat(chat),
                            accountId: store?.accountId,
                            selfName: nil,
                            mediaPreview: store?.mediaPreviews[chat.id]),
                        theme: currentTheme)
                }
            case .contact(let id):
                guard let contact = contactsById[id] else { return }
                cell.configure(
                    ModernChatRowCell.Model(
                        id: "contact-\(contact.id)",
                        chatId: nil,
                        title: contact.displayName,
                        preview: contact.isBot ? String(localized: "bot") : contact.address,
                        isActionPreview: false,
                        timestamp: "",
                        deliveryStatus: nil,
                        unreadCount: 0,
                        isMuted: false,
                        isSilent: false,
                        isPinned: false,
                        isDraft: false,
                        isArchivedRow: false,
                        isSelfTalk: false,
                        isDeviceTalk: false,
                        isContactRequest: false,
                        isLocked: false,
                        avatarPath: contact.profileImage,
                        avatarColor: contact.color,
                        avatarSeedId: contact.id,
                        mediaPreview: nil,
                        folderTagColors: []
                    ),
                    theme: currentTheme)
            case .message(let id):
                guard let hit = hitsById[id] else { return }
                let message = hit.message
                let shown =
                    PastedLinkCleaner.cleanedReceived(
                        message,
                        enabled: UserDefaults.standard.bool(forKey: PastedLinkCleaner.receivedKey))
                    ?? message.text
                let trimmed = shown.trimmingCharacters(in: .whitespacesAndNewlines)
                let fallback =
                    BubbleContentKind(message) == .media
                    ? (message.kindName ?? message.fileName ?? String(localized: "Message"))
                    : (message.stickerSummary() ?? message.fileName ?? message.kindName ?? String(localized: "Message"))
                let baseText = trimmed.isEmpty ? fallback : trimmed
                let snippet = String(MessageSearch.snippet(baseText, query: search?.term ?? "").characters)
                let preview: String
                if hit.chat.isGroup {
                    let sender =
                        message.isOutgoing
                        ? String(localized: "You")
                        : (message.overrideSenderName ?? message.sender.displayName)
                    preview = "\(sender): \(snippet)"
                } else {
                    preview = snippet
                }
                let time = ChatListDate.format(Date(timeIntervalSince1970: Double(message.timestamp)))
                let deliveryStatus = message.isOutgoing ? MessageDeliveryStatus(coreState: message.state) : nil
                cell.configure(
                    ModernChatRowCell.Model(
                        id: "hit-\(hit.id)",
                        chatId: hit.chat.id,
                        title: hit.chat.displayName,
                        preview: preview,
                        isActionPreview: false,
                        timestamp: time,
                        deliveryStatus: deliveryStatus,
                        unreadCount: 0,
                        isMuted: false,
                        isSilent: false,
                        isPinned: false,
                        isDraft: false,
                        isArchivedRow: false,
                        isSelfTalk: hit.chat.isSelfTalk,
                        isDeviceTalk: hit.chat.isDeviceTalk,
                        isContactRequest: false,
                        isLocked: false,
                        avatarPath: hit.chat.avatarPath,
                        avatarColor: hit.chat.avatarContactColor,
                        avatarSeedId: hit.chat.id,
                        mediaPreview: nil,
                        folderTagColors: []
                    ),
                    theme: currentTheme)
            }
        }

        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { list, indexPath, item in
            list.dequeueConfiguredReusableCell(using: cellReg, for: indexPath, item: item)
        }

        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        emptyLabel.text = String(localized: "No results")
        emptyLabel.isHidden = true

        errorLabel.numberOfLines = 0
        errorLabel.textAlignment = .center
        retryButton.setTitle(String(localized: "Retry"), for: .normal)
        retryButton.addAction(
            UIAction { [weak self] _ in self?.retryPrimaryOrPage() },
            for: .touchUpInside)

        errorStack.translatesAutoresizingMaskIntoConstraints = false
        errorStack.axis = .vertical
        errorStack.alignment = .center
        errorStack.spacing = 10
        errorStack.addArrangedSubview(errorLabel)
        errorStack.addArrangedSubview(retryButton)
        errorStack.isHidden = true

        pageRetryLabel.numberOfLines = 2
        pageRetryLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        pageRetryButton.setTitle(String(localized: "Retry"), for: .normal)
        pageRetryButton.setContentHuggingPriority(.required, for: .horizontal)
        pageRetryButton.addAction(
            UIAction { [weak self] _ in self?.retryNextPage() },
            for: .touchUpInside)

        pageRetryBar.translatesAutoresizingMaskIntoConstraints = false
        pageRetryBar.axis = .horizontal
        pageRetryBar.alignment = .center
        pageRetryBar.spacing = 12
        pageRetryBar.isLayoutMarginsRelativeArrangement = true
        pageRetryBar.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 8, leading: 18, bottom: 8, trailing: 18)
        pageRetryBar.addArrangedSubview(pageRetryLabel)
        pageRetryBar.addArrangedSubview(pageRetryButton)
        pageRetryBar.isHidden = true

        bottomBar.translatesAutoresizingMaskIntoConstraints = false

        searchGlass.translatesAutoresizingMaskIntoConstraints = false
        searchGlass.cornerConfiguration = .capsule()

        searchIcon.translatesAutoresizingMaskIntoConstraints = false
        searchIcon.image = UIImage(
            systemName: "magnifyingglass",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 17, weight: .medium))
        searchIcon.setContentHuggingPriority(.required, for: .horizontal)

        textField.translatesAutoresizingMaskIntoConstraints = false
        textField.delegate = self
        textField.returnKeyType = .search
        textField.autocorrectionType = .no
        textField.clearButtonMode = .whileEditing
        textField.addTarget(self, action: #selector(queryChanged), for: .editingChanged)

        searchGlass.contentView.addSubview(searchIcon)
        searchGlass.contentView.addSubview(textField)

        closeGlass.translatesAutoresizingMaskIntoConstraints = false
        closeGlass.cornerConfiguration = .capsule()

        closeButton.translatesAutoresizingMaskIntoConstraints = false
        closeButton.setImage(
            UIImage(systemName: "xmark", withConfiguration: UIImage.SymbolConfiguration(pointSize: 18, weight: .regular)),
            for: .normal)
        closeButton.accessibilityLabel = String(localized: "Close Search")
        closeButton.addAction(
            UIAction { [weak self] _ in self?.dismiss() },
            for: .touchUpInside)
        closeGlass.contentView.addSubview(closeButton)

        bottomBar.addSubview(searchGlass)
        bottomBar.addSubview(closeGlass)

        recentsTitleLabel.text = String(localized: "Recent")
        clearRecentsButton.setTitle(String(localized: "Clear"), for: .normal)
        clearRecentsButton.addAction(
            UIAction { [weak self] _ in
                guard let self else { return }
                self.search?.clearRecent()
                self.reloadResults()
            },
            for: .touchUpInside)

        recentsBar.translatesAutoresizingMaskIntoConstraints = false
        recentsBar.axis = .horizontal
        recentsBar.alignment = .center
        recentsBar.distribution = .equalSpacing
        recentsBar.isLayoutMarginsRelativeArrangement = true
        recentsBar.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 6, leading: 18, bottom: 2, trailing: 18)
        recentsBar.addArrangedSubview(recentsTitleLabel)
        recentsBar.addArrangedSubview(clearRecentsButton)
        recentsBar.isHidden = true

        addSubview(filterBar)
        addSubview(recentsBar)
        addSubview(collectionView)
        addSubview(emptyLabel)
        addSubview(errorStack)
        addSubview(pageRetryBar)
        addSubview(bottomBar)

        collectionTopToFilter = collectionView.topAnchor.constraint(equalTo: filterBar.bottomAnchor, constant: 4)
        collectionTopToRecents = collectionView.topAnchor.constraint(equalTo: recentsBar.bottomAnchor)

        NSLayoutConstraint.activate([
            filterBar.topAnchor.constraint(equalTo: safeAreaLayoutGuide.topAnchor, constant: 6),
            filterBar.leadingAnchor.constraint(equalTo: safeAreaLayoutGuide.leadingAnchor),
            filterBar.trailingAnchor.constraint(equalTo: safeAreaLayoutGuide.trailingAnchor),
            filterBar.heightAnchor.constraint(greaterThanOrEqualToConstant: 42),

            recentsBar.topAnchor.constraint(equalTo: filterBar.bottomAnchor, constant: 4),
            recentsBar.leadingAnchor.constraint(equalTo: safeAreaLayoutGuide.leadingAnchor),
            recentsBar.trailingAnchor.constraint(equalTo: safeAreaLayoutGuide.trailingAnchor),

            collectionTopToFilter,
            collectionView.leadingAnchor.constraint(equalTo: safeAreaLayoutGuide.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: safeAreaLayoutGuide.trailingAnchor),
            collectionView.bottomAnchor.constraint(equalTo: keyboardLayoutGuide.topAnchor),

            emptyLabel.centerXAnchor.constraint(equalTo: collectionView.centerXAnchor),
            emptyLabel.topAnchor.constraint(equalTo: collectionView.topAnchor, constant: 48),

            errorStack.leadingAnchor.constraint(equalTo: safeAreaLayoutGuide.leadingAnchor, constant: 32),
            errorStack.trailingAnchor.constraint(equalTo: safeAreaLayoutGuide.trailingAnchor, constant: -32),
            errorStack.topAnchor.constraint(equalTo: collectionView.topAnchor, constant: 48),

            pageRetryBar.leadingAnchor.constraint(equalTo: safeAreaLayoutGuide.leadingAnchor),
            pageRetryBar.trailingAnchor.constraint(equalTo: safeAreaLayoutGuide.trailingAnchor),
            pageRetryBar.bottomAnchor.constraint(equalTo: bottomBar.topAnchor, constant: -4),

            bottomBar.leadingAnchor.constraint(equalTo: safeAreaLayoutGuide.leadingAnchor, constant: 8),
            bottomBar.trailingAnchor.constraint(equalTo: safeAreaLayoutGuide.trailingAnchor, constant: -8),
            bottomBar.bottomAnchor.constraint(equalTo: keyboardLayoutGuide.topAnchor, constant: -8),
            bottomBar.heightAnchor.constraint(equalToConstant: 52),

            searchGlass.leadingAnchor.constraint(equalTo: bottomBar.leadingAnchor),
            searchGlass.topAnchor.constraint(equalTo: bottomBar.topAnchor),
            searchGlass.bottomAnchor.constraint(equalTo: bottomBar.bottomAnchor),

            closeGlass.leadingAnchor.constraint(equalTo: searchGlass.trailingAnchor, constant: 10),
            closeGlass.trailingAnchor.constraint(equalTo: bottomBar.trailingAnchor),
            closeGlass.topAnchor.constraint(equalTo: bottomBar.topAnchor),
            closeGlass.bottomAnchor.constraint(equalTo: bottomBar.bottomAnchor),
            closeGlass.widthAnchor.constraint(equalToConstant: 52),

            searchIcon.leadingAnchor.constraint(equalTo: searchGlass.contentView.leadingAnchor, constant: 15),
            searchIcon.centerYAnchor.constraint(equalTo: searchGlass.contentView.centerYAnchor),

            textField.leadingAnchor.constraint(equalTo: searchIcon.trailingAnchor, constant: 8),
            textField.trailingAnchor.constraint(equalTo: searchGlass.contentView.trailingAnchor, constant: -10),
            textField.topAnchor.constraint(equalTo: searchGlass.contentView.topAnchor),
            textField.bottomAnchor.constraint(equalTo: searchGlass.contentView.bottomAnchor),

            closeButton.topAnchor.constraint(equalTo: closeGlass.contentView.topAnchor),
            closeButton.bottomAnchor.constraint(equalTo: closeGlass.contentView.bottomAnchor),
            closeButton.leadingAnchor.constraint(equalTo: closeGlass.contentView.leadingAnchor),
            closeButton.trailingAnchor.constraint(equalTo: closeGlass.contentView.trailingAnchor),
        ])

        updateFilterPills()
        applyTheme(currentTheme)
        registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitPreferredContentSizeCategory.self]) {
            (self: Self, _) in
            self.applyTheme(self.currentTheme)
        }
    }

    func applyTheme(_ theme: DiguesTheme) {
        currentTheme = theme
        backgroundColor = UIColor(theme.chatList.background)
        let primary = UIColor(theme.chatList.titleText)
        let secondary = UIColor(theme.chatList.previewText)
        let tertiary = UIColor(theme.chatList.timestampText)
        let accent = UIColor(theme.accent)

        emptyLabel.textColor = tertiary
        emptyLabel.font = DiguesSystemFont.uiFont(
            size: DiguesTypography.scaled(15, compatibleWith: traitCollection), weight: .regular)
        recentsTitleLabel.textColor = secondary
        recentsTitleLabel.font = DiguesSystemFont.uiFont(
            size: DiguesTypography.scaled(13, compatibleWith: traitCollection), weight: .semibold)
        clearRecentsButton.tintColor = accent
        clearRecentsButton.titleLabel?.font = DiguesSystemFont.uiFont(
            size: DiguesTypography.scaled(13, compatibleWith: traitCollection), weight: .medium)
        errorLabel.textColor = secondary
        errorLabel.font = DiguesSystemFont.uiFont(
            size: DiguesTypography.scaled(15, compatibleWith: traitCollection), weight: .regular)
        retryButton.tintColor = accent
        retryButton.titleLabel?.font = DiguesSystemFont.uiFont(
            size: DiguesTypography.scaled(16, compatibleWith: traitCollection), weight: .semibold)
        pageRetryLabel.textColor = secondary
        pageRetryLabel.font = DiguesSystemFont.uiFont(
            size: DiguesTypography.scaled(13.5, compatibleWith: traitCollection), weight: .regular)
        pageRetryButton.tintColor = accent
        pageRetryButton.titleLabel?.font = DiguesSystemFont.uiFont(
            size: DiguesTypography.scaled(14, compatibleWith: traitCollection), weight: .semibold)
        pageRetryBar.backgroundColor = UIColor(theme.chatList.background).withAlphaComponent(0.95)

        let pillEffect = UIGlassEffect(style: .regular)
        pillEffect.isInteractive = true
        searchGlass.effect = pillEffect

        let closeEffect = UIGlassEffect(style: .regular)
        closeEffect.isInteractive = true
        closeGlass.effect = closeEffect

        searchIcon.tintColor = primary
        textField.font = DiguesSystemFont.uiFont(
            size: DiguesTypography.scaled(17, compatibleWith: traitCollection), weight: .regular)
        textField.textColor = primary
        textField.tintColor = accent
        textField.attributedPlaceholder = NSAttributedString(
            string: String(localized: "Search"),
            attributes: [.foregroundColor: secondary])
        closeButton.tintColor = primary

        filterBar.applyTheme(theme)

        for cell in collectionView.visibleCells {
            (cell as? ModernChatRowCell)?.applyTheme(theme)
        }
        collectionView.collectionViewLayout.invalidateLayout()
    }

    func activate(search: ChatListSearch, store: ChatListStore, theme: DiguesTheme) {
        self.search = search
        self.store = store
        activeFilter = .all
        textField.text = search.query
        applyTheme(theme)
        updateFilterPills()
        reloadResults()
        if search.term.isEmpty {
            loadRecentItems()
        } else {
            search.restart()
            runSearch(delay: nil)
        }
        textField.becomeFirstResponder()
    }

    func deactivate() {
        searchTask?.cancel()
        searchTask = nil
        pageTask?.cancel()
        pageTask = nil
        textField.resignFirstResponder()
        search?.query = ""
        textField.text = ""
    }

    func dismiss() {
        deactivate()
        onDismiss?()
    }

    /// Forwards live core events so open search results refresh when messages or contacts change.
    func handle(_ event: CoreEvent) {
        guard !isHidden, let search else { return }
        let before = search.revision
        search.handle(event)
        guard search.revision != before else { return }
        if search.term.isEmpty {
            loadRecentItems()
        } else {
            runSearch(delay: .milliseconds(160))
        }
    }

    private func loadRecentItems() {
        guard let search else { return }
        searchTask?.cancel()
        searchTask = Task { [weak self] in
            await search.loadRecentItems()
            guard !Task.isCancelled else { return }
            self?.reloadResults()
        }
    }

    private func runSearch(delay: Duration?) {
        guard let search else { return }
        searchTask?.cancel()
        pageTask?.cancel()
        pageTask = nil
        if search.term.isEmpty {
            reloadResults()
            return
        }
        let revision = search.revision
        searchTask = Task { [weak self] in
            if let delay {
                do { try await Task.sleep(for: delay) } catch { return }
            }
            await search.load()
            guard !Task.isCancelled, search.revision == revision else { return }
            self?.reloadResults()
        }
    }

    private func retryPrimaryOrPage() {
        guard let search else { return }
        if search.failure != nil {
            search.restart()
            runSearch(delay: nil)
        } else if search.pageFailure != nil {
            retryNextPage()
        }
    }

    private func retryNextPage() {
        guard let search else { return }
        search.retryPage()
        reloadResults()
        loadNextPage()
    }

    private func loadNextPage() {
        guard let search, !search.remaining.isEmpty else { return }
        pageTask?.cancel()
        let revision = search.revision
        pageTask = Task { [weak self] in
            await search.loadNextPage()
            guard !Task.isCancelled, search.revision == revision else { return }
            self?.reloadResults()
        }
    }

    @objc private func queryChanged() {
        guard let search else { return }
        search.query = textField.text ?? ""
        runSearch(delay: .milliseconds(160))
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        textField.resignFirstResponder()
        return true
    }

    private func updateFilterPills() {
        filterBar.update(
            pills: Filter.allCases.map { ModernFilterBar.Pill(id: $0.rawValue, title: $0.title) },
            selectedId: activeFilter.rawValue)
    }

    func reloadResults() {
        guard let search, let store else { return }
        var snapshot = NSDiffableDataSourceSnapshot<Int, ResultItem>()
        snapshot.appendSections([0])
        chatsById = [:]
        contactsById = [:]
        hitsById = [:]

        var showRecentsBar = false
        var items: [ResultItem] = []
        if search.term.isEmpty {
            let recents = search.recents(in: store)
            let base = recents.isEmpty ? store.searchSuggestions : recents
            let filtered = base.filter { chat in
                switch activeFilter {
                case .all, .chats, .messages: true
                case .groups: chat.isGroup
                }
            }
            showRecentsBar = !recents.isEmpty && !filtered.isEmpty
            for chat in filtered {
                chatsById[chat.id] = chat
                items.append(.chat(chat.id))
            }
        } else {
            if activeFilter != .messages {
                let matchedChats = (search.chats ?? []).filter {
                    activeFilter == .groups ? $0.isGroup : true
                }
                for chat in matchedChats {
                    chatsById[chat.id] = chat
                    items.append(.chat(chat.id))
                }
                if activeFilter != .groups {
                    for contact in search.contacts {
                        contactsById[contact.id] = contact
                        items.append(.contact(contact.id))
                    }
                }
            }
            if activeFilter == .all || activeFilter == .messages {
                for hit in search.hits {
                    hitsById[hit.id] = hit
                    items.append(.message(hit.id))
                }
            }
        }

        recentsBar.isHidden = !showRecentsBar
        if showRecentsBar {
            collectionTopToFilter.isActive = false
            collectionTopToRecents.isActive = true
        } else {
            collectionTopToRecents.isActive = false
            collectionTopToFilter.isActive = true
        }

        let existing = Set(dataSource.snapshot().itemIdentifiers)
        let toReconfigure = items.filter { existing.contains($0) }
        snapshot.appendItems(items, toSection: 0)
        if !toReconfigure.isEmpty {
            snapshot.reconfigureItems(toReconfigure)
        }
        dataSource.apply(snapshot, animatingDifferences: false)

        let activeFailure = search.failure ?? (items.isEmpty ? search.pageFailure : nil)
        if let activeFailure {
            errorLabel.text = activeFailure
            errorStack.isHidden = false
            emptyLabel.isHidden = true
            pageRetryBar.isHidden = true
        } else {
            errorStack.isHidden = true
            if let pageFailure = search.pageFailure, !items.isEmpty {
                pageRetryLabel.text = pageFailure
                pageRetryBar.isHidden = false
            } else {
                pageRetryBar.isHidden = true
            }
            emptyLabel.isHidden = !items.isEmpty || search.term.isEmpty || !search.finished
        }
        let bottomInset: CGFloat = pageRetryBar.isHidden ? 72 : 124
        if collectionView.contentInset.bottom != bottomInset {
            collectionView.contentInset.bottom = bottomInset
            collectionView.verticalScrollIndicatorInsets.bottom = bottomInset - 4
        }
    }

    func collectionView(_ collectionView: UICollectionView, didHighlightItemAt indexPath: IndexPath) {
        guard dataSource.itemIdentifier(for: indexPath) != nil else { return }
        DiguesHaptics.prepareImpact(.light)
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        guard let item = dataSource.itemIdentifier(for: indexPath) else { return }
        DiguesHaptics.impact(.light)
        textField.resignFirstResponder()
        switch item {
        case .chat(let id):
            guard let chat = chatsById[id] else { return }
            search?.remember(chat)
            onOpenRoute?(.search(chat, messageId: nil))
        case .contact(let id):
            guard let contact = contactsById[id] else { return }
            onOpenRoute?(.contact(contact))
        case .message(let id):
            guard let hit = hitsById[id] else { return }
            search?.remember(hit.chat)
            onOpenRoute?(.search(hit.chat, messageId: hit.id))
        }
    }

    func collectionView(
        _ collectionView: UICollectionView,
        willDisplay cell: UICollectionViewCell,
        forItemAt indexPath: IndexPath
    ) {
        guard let search, !search.remaining.isEmpty, search.pageFailure == nil,
            let item = dataSource.itemIdentifier(for: indexPath),
            case .message(let id) = item,
            id == search.hits.last?.id
        else { return }
        loadNextPage()
    }
}
