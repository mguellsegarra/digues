import Chatmail
import SwiftUI
import UIKit

/// Pure UIKit Search overlay for Modern Home: filter pills at the top, live results list in the middle
/// (recent chats, matched chats, contacts, new email address, and message hits with pagination),
/// and a Liquid Glass search field + close button anchored directly above the keyboard.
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
        case newAddress(String)
        case chat(Int)
        case contact(Int)
        case message(Int)
    }

    var onDismiss: (() -> Void)?
    var onOpenRoute: ((ChatListRoute) -> Void)?

    private let filterBar = ModernFilterBar()
    private var collectionView: UICollectionView!
    private var dataSource: UICollectionViewDiffableDataSource<Int, ResultItem>!
    private let bottomBar = UIView()
    private let searchGlass = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
    private let searchIcon = UIImageView()
    private let textField = UITextField()
    private let closeGlass = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
    private let closeButton = UIButton(type: .system)
    private let emptyLabel = UILabel()

    private var activeFilter: Filter = .all
    private var chatsById: [Int: ChatListItem] = [:]
    private var contactsById: [Int: PeerContact] = [:]
    private var hitsById: [Int: ChatListSearch.Hit] = [:]
    private var search: ChatListSearch?
    private var store: ChatListStore?
    private var accentColor: UIColor = .systemBlue
    private var searchTask: Task<Void, Never>?

    override init(frame: CGRect) {
        super.init(frame: frame)
        setupViews()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func setupViews() {
        backgroundColor = ModernPalette.background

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
        collectionView.contentInset = UIEdgeInsets(top: 0, left: 0, bottom: 12, right: 0)
        collectionView.keyboardDismissMode = .interactive
        collectionView.delegate = self

        let cellReg = UICollectionView.CellRegistration<ModernChatRowCell, ResultItem> { [weak self] cell, _, item in
            guard let self else { return }
            switch item {
            case .newAddress(let address):
                cell.configure(
                    ModernChatRowCell.Model(
                        id: "addr-\(address)",
                        chatId: nil,
                        title: address,
                        preview: String(localized: "New chat"),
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
                        avatarPath: nil,
                        avatarColor: nil,
                        avatarSeedId: address.hashValue,
                        mediaPreview: nil,
                        folderTagColors: [],
                        accentColor: accentColor
                    ))
            case .chat(let id):
                guard let chat = chatsById[id] else { return }
                let subtitle = search?.term.isEmpty == true ? search?.recentSubtitle(chat) : nil
                if let subtitle, !subtitle.isEmpty {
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
                            avatarPath: chat.avatarPath,
                            avatarColor: chat.color,
                            avatarSeedId: chat.id,
                            mediaPreview: nil,
                            folderTagColors: [],
                            accentColor: accentColor
                        ))
                } else {
                    cell.configure(
                        ModernChatRowCell.makeModel(
                            for: .chat(chat),
                            accountId: store?.accountId,
                            selfName: nil,
                            mediaPreview: store?.mediaPreviews[chat.id],
                            accentColor: accentColor))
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
                        avatarPath: contact.profileImage,
                        avatarColor: contact.color,
                        avatarSeedId: contact.id,
                        mediaPreview: nil,
                        folderTagColors: [],
                        accentColor: accentColor
                    ))
            case .message(let id):
                guard let hit = hitsById[id] else { return }
                let time = ChatListDate.format(Date(timeIntervalSince1970: Double(hit.message.timestamp)))
                cell.configure(
                    ModernChatRowCell.Model(
                        id: "hit-\(hit.id)",
                        chatId: hit.chat.id,
                        title: hit.chat.displayName,
                        preview: hit.message.text.trimmingCharacters(in: .whitespacesAndNewlines),
                        isActionPreview: false,
                        timestamp: time,
                        deliveryStatus: nil,
                        unreadCount: 0,
                        isMuted: false,
                        isSilent: false,
                        isPinned: false,
                        isDraft: false,
                        isArchivedRow: false,
                        isSelfTalk: hit.chat.isSelfTalk,
                        isDeviceTalk: hit.chat.isDeviceTalk,
                        isContactRequest: false,
                        avatarPath: hit.chat.avatarPath,
                        avatarColor: hit.chat.color,
                        avatarSeedId: hit.chat.id,
                        mediaPreview: nil,
                        folderTagColors: [],
                        accentColor: accentColor
                    ))
            }
        }

        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { list, indexPath, item in
            list.dequeueConfiguredReusableCell(using: cellReg, for: indexPath, item: item)
        }

        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        emptyLabel.text = String(localized: "No results")
        emptyLabel.textColor = ModernPalette.tertiaryText
        emptyLabel.font = ModernFont.font(size: 15, weight: .regular)
        emptyLabel.isHidden = true

        bottomBar.translatesAutoresizingMaskIntoConstraints = false

        let pillEffect = UIGlassEffect(style: .regular)
        pillEffect.tintColor = ModernPalette.glassTint
        pillEffect.isInteractive = true
        searchGlass.effect = pillEffect
        searchGlass.translatesAutoresizingMaskIntoConstraints = false
        searchGlass.layer.cornerRadius = 23
        searchGlass.clipsToBounds = true

        searchIcon.translatesAutoresizingMaskIntoConstraints = false
        searchIcon.image = UIImage(
            systemName: "magnifyingglass",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .medium))
        searchIcon.tintColor = ModernPalette.secondaryText
        searchIcon.setContentHuggingPriority(.required, for: .horizontal)

        textField.translatesAutoresizingMaskIntoConstraints = false
        textField.delegate = self
        textField.font = ModernFont.font(size: 16, weight: .regular)
        textField.textColor = ModernPalette.primaryText
        textField.tintColor = ModernPalette.primaryText
        textField.returnKeyType = .search
        textField.autocorrectionType = .no
        textField.clearButtonMode = .whileEditing
        textField.attributedPlaceholder = NSAttributedString(
            string: String(localized: "Search"),
            attributes: [.foregroundColor: ModernPalette.secondaryText])
        textField.addTarget(self, action: #selector(queryChanged), for: .editingChanged)

        searchGlass.contentView.addSubview(searchIcon)
        searchGlass.contentView.addSubview(textField)

        let closeEffect = UIGlassEffect(style: .regular)
        closeEffect.tintColor = ModernPalette.glassTint
        closeEffect.isInteractive = true
        closeGlass.effect = closeEffect
        closeGlass.translatesAutoresizingMaskIntoConstraints = false
        closeGlass.layer.cornerRadius = 23
        closeGlass.clipsToBounds = true

        closeButton.translatesAutoresizingMaskIntoConstraints = false
        closeButton.setImage(
            UIImage(systemName: "xmark", withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .semibold)),
            for: .normal)
        closeButton.tintColor = ModernPalette.primaryText
        closeButton.accessibilityLabel = String(localized: "Close Search")
        closeButton.addAction(
            UIAction { [weak self] _ in self?.dismiss() },
            for: .touchUpInside)
        closeGlass.contentView.addSubview(closeButton)

        bottomBar.addSubview(searchGlass)
        bottomBar.addSubview(closeGlass)

        addSubview(filterBar)
        addSubview(collectionView)
        addSubview(emptyLabel)
        addSubview(bottomBar)

        NSLayoutConstraint.activate([
            filterBar.topAnchor.constraint(equalTo: safeAreaLayoutGuide.topAnchor, constant: 6),
            filterBar.leadingAnchor.constraint(equalTo: leadingAnchor),
            filterBar.trailingAnchor.constraint(equalTo: trailingAnchor),
            filterBar.heightAnchor.constraint(equalToConstant: 42),

            collectionView.topAnchor.constraint(equalTo: filterBar.bottomAnchor, constant: 4),
            collectionView.leadingAnchor.constraint(equalTo: leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: trailingAnchor),
            collectionView.bottomAnchor.constraint(equalTo: bottomBar.topAnchor),

            emptyLabel.centerXAnchor.constraint(equalTo: collectionView.centerXAnchor),
            emptyLabel.topAnchor.constraint(equalTo: collectionView.topAnchor, constant: 48),

            bottomBar.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            bottomBar.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            bottomBar.bottomAnchor.constraint(equalTo: keyboardLayoutGuide.topAnchor, constant: -10),
            bottomBar.heightAnchor.constraint(equalToConstant: 46),

            searchGlass.leadingAnchor.constraint(equalTo: bottomBar.leadingAnchor),
            searchGlass.topAnchor.constraint(equalTo: bottomBar.topAnchor),
            searchGlass.bottomAnchor.constraint(equalTo: bottomBar.bottomAnchor),

            closeGlass.leadingAnchor.constraint(equalTo: searchGlass.trailingAnchor, constant: 10),
            closeGlass.trailingAnchor.constraint(equalTo: bottomBar.trailingAnchor),
            closeGlass.topAnchor.constraint(equalTo: bottomBar.topAnchor),
            closeGlass.bottomAnchor.constraint(equalTo: bottomBar.bottomAnchor),
            closeGlass.widthAnchor.constraint(equalToConstant: 46),

            searchIcon.leadingAnchor.constraint(equalTo: searchGlass.contentView.leadingAnchor, constant: 15),
            searchIcon.centerYAnchor.constraint(equalTo: searchGlass.contentView.centerYAnchor),

            textField.leadingAnchor.constraint(equalTo: searchIcon.trailingAnchor, constant: 9),
            textField.trailingAnchor.constraint(equalTo: searchGlass.contentView.trailingAnchor, constant: -10),
            textField.topAnchor.constraint(equalTo: searchGlass.contentView.topAnchor),
            textField.bottomAnchor.constraint(equalTo: searchGlass.contentView.bottomAnchor),

            closeButton.topAnchor.constraint(equalTo: closeGlass.contentView.topAnchor),
            closeButton.bottomAnchor.constraint(equalTo: closeGlass.contentView.bottomAnchor),
            closeButton.leadingAnchor.constraint(equalTo: closeGlass.contentView.leadingAnchor),
            closeButton.trailingAnchor.constraint(equalTo: closeGlass.contentView.trailingAnchor),
        ])

        updateFilterPills()
        applyTheme()
        registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitPreferredContentSizeCategory.self]) {
            (self: Self, _) in
            self.applyTheme()
        }
    }

    func applyTheme() {
        backgroundColor = ModernPalette.background
        emptyLabel.textColor = ModernPalette.tertiaryText
        emptyLabel.font = ModernFont.font(size: 15, weight: .regular, traits: traitCollection)

        let bordered = ModernPalette.isMonospacedBordered
        let hairline = ModernPalette.hairline.resolvedColor(with: traitCollection).cgColor

        let pillEffect = UIGlassEffect(style: .regular)
        pillEffect.tintColor = ModernPalette.glassTint
        pillEffect.isInteractive = true
        searchGlass.effect = pillEffect
        searchGlass.layer.borderWidth = bordered ? 1 : 0
        searchGlass.layer.borderColor = bordered ? hairline : nil

        let closeEffect = UIGlassEffect(style: .regular)
        closeEffect.tintColor = ModernPalette.glassTint
        closeEffect.isInteractive = true
        closeGlass.effect = closeEffect
        closeGlass.layer.borderWidth = bordered ? 1 : 0
        closeGlass.layer.borderColor = bordered ? hairline : nil

        searchIcon.tintColor = ModernPalette.secondaryText
        textField.font = ModernFont.font(size: 16, weight: .regular, traits: traitCollection)
        textField.textColor = ModernPalette.primaryText
        textField.tintColor = ModernPalette.accentColor
        textField.attributedPlaceholder = NSAttributedString(
            string: String(localized: "Search"),
            attributes: [.foregroundColor: ModernPalette.secondaryText])
        closeButton.tintColor = ModernPalette.primaryText

        filterBar.style = ModernPalette.currentLayout.folders == .capsule ? .capsule : .pills
        filterBar.applyTheme()

        for cell in collectionView.visibleCells {
            (cell as? ModernChatRowCell)?.applyThemeAndLayout()
        }
        collectionView.collectionViewLayout.invalidateLayout()
    }

    func activate(search: ChatListSearch, store: ChatListStore, accentColor: UIColor) {
        self.search = search
        self.store = store
        self.accentColor = accentColor
        activeFilter = .all
        textField.text = search.query
        applyTheme()
        updateFilterPills()
        reloadResults()
        searchTask?.cancel()
        searchTask = Task { [weak self] in
            await search.loadRecentItems()
            guard !Task.isCancelled else { return }
            self?.reloadResults()
        }
        textField.becomeFirstResponder()
    }

    func dismiss() {
        searchTask?.cancel()
        textField.resignFirstResponder()
        search?.query = ""
        textField.text = ""
        onDismiss?()
    }

    @objc private func queryChanged() {
        guard let search else { return }
        search.query = textField.text ?? ""
        searchTask?.cancel()
        if search.term.isEmpty {
            reloadResults()
            return
        }
        let revision = search.revision
        searchTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(160)) } catch { return }
            await search.load()
            guard !Task.isCancelled, search.revision == revision else { return }
            self?.reloadResults()
        }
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
            for chat in filtered {
                chatsById[chat.id] = chat
                items.append(.chat(chat.id))
            }
        } else {
            if activeFilter != .messages {
                if let address = search.newAddress, activeFilter != .groups {
                    items.append(.newAddress(address))
                }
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

        snapshot.appendItems(items, toSection: 0)
        dataSource.apply(snapshot, animatingDifferences: false)
        emptyLabel.isHidden = !items.isEmpty || search.term.isEmpty || !search.finished
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        guard let item = dataSource.itemIdentifier(for: indexPath) else { return }
        textField.resignFirstResponder()
        switch item {
        case .newAddress(let address):
            onOpenRoute?(.address(address))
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
        guard let search, !search.remaining.isEmpty,
            let item = dataSource.itemIdentifier(for: indexPath),
            case .message(let id) = item,
            id == search.hits.last?.id
        else { return }
        let revision = search.revision
        Task { [weak self] in
            await search.loadNextPage()
            guard !Task.isCancelled, search.revision == revision else { return }
            self?.reloadResults()
        }
    }
}
