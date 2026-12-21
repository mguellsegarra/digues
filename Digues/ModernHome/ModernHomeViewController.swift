import Chatmail
import Observation
import SwiftUI
import UIKit

/// 100% UIKit Modern Home screen backed directly by the shared `ChatFolderPagerController` and
/// `ChatListCollectionController` engines so peek menus, 120fps folder paging, pinned reordering,
/// swipe actions, archive reveal + toast, contact requests, silent sound, and inline media thumbnails
/// all stay in one shared code path with zero duplication.
final class ModernHomeViewController: UIViewController {
    private let session: CoreSession
    private let store: ChatListStore
    private let contacts: ContactsStore
    private let folderStore: ChatFolderStore
    private let model: AppModel
    private let appearance: AppearanceStore
    private let router: TabRouter
    private let profileBinding: Binding<SettingsProfile>
    private let interactionBridge: ChatListInteractionBridge?
    private let search: ChatListSearch
    private let pagerState = ChatFolderPagerState()

    private let listHost = UIView()
    private var pagerController: ChatFolderPagerController?
    private var singleController: ChatListCollectionController?
    private var emptyStateHost: UIHostingController<AnyView>?
    private var toastHost: UIHostingController<ArchiveToastView>?
    private var syncBarHost: UIHostingController<AnyView>?

    private let topEdgeEffect = HeaderEdgeEffectView()
    private var topEdgeBottomToFilter: NSLayoutConstraint!
    private var topEdgeBottomToInlineSearch: NSLayoutConstraint!
    private var topEdgeBottomToTopBar: NSLayoutConstraint!
    private var filterBarTopToTopBar: NSLayoutConstraint!
    private var filterBarTopToInlineSearch: NSLayoutConstraint!
    private let topBar = UIView()
    private let profileGlass = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
    private let profileAvatarView = UIImageView()
    private let profileInitialsLabel = UILabel()
    private let profileUnreadDot = UIView()
    private let profileButton = UIButton(type: .system)
    private let leadingEditGlass = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
    private let leadingEditButton = UIButton(type: .system)
    private let statusLabel = UILabel()
    private let composeGlass = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
    private let composeButton = UIButton(type: .system)
    private let trailingEditGlass = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
    private let trailingEditButton = UIButton(type: .system)
    private let doneGlass = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
    private let doneButton = UIButton(type: .system)
    private let inlineSearchGlass = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
    private let inlineSearchButton = UIButton(type: .system)
    private let filterBar = ModernFilterBar()

    private let bottomFade = CAGradientLayer()
    private let bottomFadeHost = UIView()
    private let searchPillGlass = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
    private let searchPillButton = UIButton(type: .system)
    private var searchPillTrailingFull: NSLayoutConstraint!
    private var searchPillTrailingWithCompose: NSLayoutConstraint!
    private let bottomComposeGlass = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
    private let bottomComposeButton = UIButton(type: .system)
    private let tabBarComposeGlass = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
    private let tabBarComposeButton = UIButton(type: .system)
    private var tabBarComposeTrailing: NSLayoutConstraint!
    private var tabBarComposeBottom: NSLayoutConstraint!
    private let editBarGlass = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
    private let editReadButton = UIButton(type: .system)
    private let editArchiveButton = UIButton(type: .system)
    private let editDeleteButton = UIButton(type: .system)
    private var syncBarBottomToSearchPill: NSLayoutConstraint?
    private var syncBarBottomToSafeArea: NSLayoutConstraint?

    private let searchOverlay = ModernSearchOverlayView()
    private var isSearchActive = false
    private var isSelecting = false
    private var archiveRevealed = false
    private var selectedRowIds: Set<String> = []
    private var observationTask: Task<Void, Never>?
    private var toastDismissTask: Task<Void, Never>?
    private var openingSearchTask: Task<Void, Never>?
    private var openingArchive = false

    private static let archiveRevealPull: CGFloat = 58

    init(
        session: CoreSession,
        store: ChatListStore,
        contacts: ContactsStore,
        folderStore: ChatFolderStore,
        model: AppModel,
        appearance: AppearanceStore,
        router: TabRouter,
        profile: Binding<SettingsProfile>,
        interactionBridge: ChatListInteractionBridge? = nil
    ) {
        self.session = session
        self.store = store
        self.contacts = contacts
        self.folderStore = folderStore
        self.model = model
        self.appearance = appearance
        self.router = router
        self.profileBinding = profile
        self.interactionBridge = interactionBridge
        self.search = ChatListSearch(client: store.client, accountId: store.accountId)
        super.init(nibName: nil, bundle: nil)
        ModernPalette.bind(appearance)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    isolated deinit {
        observationTask?.cancel()
        toastDismissTask?.cancel()
        openingSearchTask?.cancel()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        ModernPalette.bind(appearance)
        ModernFont.registerIfNeeded()
        view.backgroundColor = ModernPalette.background
        setupListHost()
        setupTopBar()
        setupBottomBar()
        setupSearchOverlay()
        pagerState.onProgress = { [weak self] progress, isInteractive in
            self?.filterBar.setProgress(progress, isInteractive: isInteractive)
        }
        registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitPreferredContentSizeCategory.self]) {
            (self: Self, _) in
            self.applyThemeAndLayout()
            self.refreshUI()
        }
        refreshUI()
        startObserving()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        ModernPalette.bind(appearance)
        navigationController?.setNavigationBarHidden(true, animated: animated)
        router.setRootBarHidden(appearance.settings.resolvedLayout.bottom != .tabs, animated: false)
        applyThemeAndLayout()
        refreshUI()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        resetSwipeActions()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        resetSwipeActions()
    }

    func resetSwipeActions() {
        pagerController?.resetSwipeActions()
        singleController?.resetSwipeActions()
    }

    func presentSearch() {
        openSearch()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        bottomFade.frame = bottomFadeHost.bounds
    }

    // MARK: - Setup

    private func setupListHost() {
        listHost.translatesAutoresizingMaskIntoConstraints = false
        listHost.backgroundColor = .clear
        view.addSubview(listHost)
        NSLayoutConstraint.activate([
            listHost.topAnchor.constraint(equalTo: view.topAnchor),
            listHost.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            listHost.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            listHost.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
    }

    private func setupTopBar() {
        topEdgeEffect.translatesAutoresizingMaskIntoConstraints = false
        topEdgeEffect.backgroundColor = ModernPalette.background
        view.addSubview(topEdgeEffect)

        topBar.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(topBar)

        configureGlass(profileGlass, cornerRadius: 22)
        profileAvatarView.translatesAutoresizingMaskIntoConstraints = false
        profileAvatarView.contentMode = .scaleAspectFill
        profileAvatarView.layer.cornerRadius = 18
        profileAvatarView.clipsToBounds = true

        profileInitialsLabel.translatesAutoresizingMaskIntoConstraints = false
        profileInitialsLabel.textAlignment = .center
        profileInitialsLabel.textColor = ModernPalette.primaryText
        profileInitialsLabel.font = ModernFont.font(size: 13.5, weight: .semibold)

        profileButton.translatesAutoresizingMaskIntoConstraints = false
        profileButton.accessibilityLabel = String(localized: "Settings")
        profileButton.addAction(UIAction { [weak self] _ in self?.openSettings() }, for: .touchUpInside)
        profileButton.addInteraction(UIContextMenuInteraction(delegate: ProfileMenuBridge(owner: self)))

        profileGlass.contentView.addSubview(profileInitialsLabel)
        profileGlass.contentView.addSubview(profileAvatarView)
        profileGlass.contentView.addSubview(profileButton)

        profileUnreadDot.translatesAutoresizingMaskIntoConstraints = false
        profileUnreadDot.layer.cornerRadius = 5
        profileUnreadDot.isHidden = true
        profileUnreadDot.isUserInteractionEnabled = false

        configureGlass(leadingEditGlass, cornerRadius: 22)
        leadingEditGlass.isHidden = true
        leadingEditButton.translatesAutoresizingMaskIntoConstraints = false
        leadingEditButton.setImage(
            UIImage(
                systemName: "checkmark.circle",
                withConfiguration: UIImage.SymbolConfiguration(pointSize: 18, weight: .regular)),
            for: .normal)
        leadingEditButton.tintColor = ModernPalette.primaryText
        leadingEditButton.accessibilityLabel = String(localized: "Edit")
        leadingEditButton.addAction(UIAction { [weak self] _ in self?.handleLeadingAction() }, for: .touchUpInside)
        leadingEditGlass.contentView.addSubview(leadingEditButton)

        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        statusLabel.font = ModernFont.font(size: 17, weight: .semibold)
        statusLabel.textColor = ModernPalette.primaryText
        statusLabel.textAlignment = .center
        statusLabel.text = String(localized: "Chats")

        configureGlass(composeGlass, cornerRadius: 22)
        composeButton.translatesAutoresizingMaskIntoConstraints = false
        composeButton.setImage(
            UIImage(
                systemName: "square.and.pencil",
                withConfiguration: UIImage.SymbolConfiguration(pointSize: 18, weight: .regular)),
            for: .normal)
        composeButton.tintColor = ModernPalette.primaryText
        composeButton.accessibilityLabel = String(localized: "New Message")
        composeButton.addAction(UIAction { [weak self] _ in self?.handleTrailingAction() }, for: .touchUpInside)
        composeGlass.contentView.addSubview(composeButton)

        configureGlass(trailingEditGlass, cornerRadius: 22)
        trailingEditGlass.isHidden = true
        trailingEditButton.translatesAutoresizingMaskIntoConstraints = false
        trailingEditButton.setImage(
            UIImage(
                systemName: "checkmark.circle",
                withConfiguration: UIImage.SymbolConfiguration(pointSize: 18, weight: .regular)),
            for: .normal)
        trailingEditButton.tintColor = ModernPalette.primaryText
        trailingEditButton.accessibilityLabel = String(localized: "Edit")
        trailingEditButton.addAction(UIAction { [weak self] _ in self?.setSelecting(true) }, for: .touchUpInside)
        trailingEditGlass.contentView.addSubview(trailingEditButton)

        configureGlass(doneGlass, cornerRadius: 21)
        doneGlass.isHidden = true
        doneButton.translatesAutoresizingMaskIntoConstraints = false
        var doneConfig = UIButton.Configuration.plain()
        doneConfig.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 14, bottom: 0, trailing: 14)
        doneConfig.baseForegroundColor = ModernPalette.primaryText
        doneConfig.attributedTitle = AttributedString(
            String(localized: "Done"),
            attributes: AttributeContainer([.font: ModernFont.font(size: 15, weight: .semibold)]))
        doneButton.configuration = doneConfig
        doneButton.addAction(UIAction { [weak self] _ in self?.setSelecting(false) }, for: .touchUpInside)
        doneGlass.contentView.addSubview(doneButton)

        configureGlass(inlineSearchGlass, cornerRadius: 20)
        inlineSearchGlass.isHidden = true
        inlineSearchButton.translatesAutoresizingMaskIntoConstraints = false
        inlineSearchButton.contentHorizontalAlignment = .leading
        inlineSearchButton.addAction(UIAction { [weak self] _ in self?.openSearch() }, for: .touchUpInside)
        configureSearchButton(inlineSearchButton)
        inlineSearchGlass.contentView.addSubview(inlineSearchButton)

        filterBar.translatesAutoresizingMaskIntoConstraints = false
        filterBar.tracksPagerProgress = true
        filterBar.onSelect = { [weak self] id in
            guard let self else { return }
            let tabs = folderStore.orderedTabs
            let target: ChatFolderTabId =
                if id == "all" {
                    .allChats
                } else if let uuid = UUID(uuidString: id) {
                    .folder(uuid)
                } else {
                    .allChats
                }
            guard pagerState.selectedTab != target else { return }
            DiguesHaptics.tap()
            pagerState.select(target, tabs: tabs)
            refreshUI()
        }
        filterBar.menuProvider = { [weak self] id in
            self?.folderMenu(for: id)
        }

        topBar.addSubview(profileGlass)
        topBar.addSubview(profileUnreadDot)
        topBar.addSubview(leadingEditGlass)
        topBar.addSubview(doneGlass)
        topBar.addSubview(statusLabel)
        topBar.addSubview(composeGlass)
        topBar.addSubview(trailingEditGlass)
        view.addSubview(inlineSearchGlass)
        view.addSubview(filterBar)

        topEdgeBottomToFilter = topEdgeEffect.bottomAnchor.constraint(
            equalTo: filterBar.bottomAnchor, constant: HeaderEdgeEffectView.overhang)
        topEdgeBottomToInlineSearch = topEdgeEffect.bottomAnchor.constraint(
            equalTo: inlineSearchGlass.bottomAnchor, constant: HeaderEdgeEffectView.overhang)
        topEdgeBottomToTopBar = topEdgeEffect.bottomAnchor.constraint(
            equalTo: topBar.bottomAnchor, constant: HeaderEdgeEffectView.overhang)
        filterBarTopToTopBar = filterBar.topAnchor.constraint(equalTo: topBar.bottomAnchor, constant: 12)
        filterBarTopToInlineSearch = filterBar.topAnchor.constraint(equalTo: inlineSearchGlass.bottomAnchor, constant: 10)

        NSLayoutConstraint.activate([
            topEdgeEffect.topAnchor.constraint(equalTo: view.topAnchor),
            topEdgeEffect.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            topEdgeEffect.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            topEdgeBottomToFilter,

            topBar.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 4),
            topBar.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            topBar.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            topBar.heightAnchor.constraint(equalToConstant: 44),

            profileGlass.leadingAnchor.constraint(equalTo: topBar.leadingAnchor),
            profileGlass.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            profileGlass.widthAnchor.constraint(equalToConstant: 44),
            profileGlass.heightAnchor.constraint(equalToConstant: 44),

            profileUnreadDot.topAnchor.constraint(equalTo: profileGlass.topAnchor, constant: 1),
            profileUnreadDot.trailingAnchor.constraint(equalTo: profileGlass.trailingAnchor, constant: -1),
            profileUnreadDot.widthAnchor.constraint(equalToConstant: 10),
            profileUnreadDot.heightAnchor.constraint(equalToConstant: 10),

            profileAvatarView.centerXAnchor.constraint(equalTo: profileGlass.contentView.centerXAnchor),
            profileAvatarView.centerYAnchor.constraint(equalTo: profileGlass.contentView.centerYAnchor),
            profileAvatarView.widthAnchor.constraint(equalToConstant: 36),
            profileAvatarView.heightAnchor.constraint(equalToConstant: 36),

            profileInitialsLabel.centerXAnchor.constraint(equalTo: profileGlass.contentView.centerXAnchor),
            profileInitialsLabel.centerYAnchor.constraint(equalTo: profileGlass.contentView.centerYAnchor),

            profileButton.topAnchor.constraint(equalTo: profileGlass.contentView.topAnchor),
            profileButton.bottomAnchor.constraint(equalTo: profileGlass.contentView.bottomAnchor),
            profileButton.leadingAnchor.constraint(equalTo: profileGlass.contentView.leadingAnchor),
            profileButton.trailingAnchor.constraint(equalTo: profileGlass.contentView.trailingAnchor),

            leadingEditGlass.leadingAnchor.constraint(equalTo: topBar.leadingAnchor),
            leadingEditGlass.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            leadingEditGlass.widthAnchor.constraint(equalToConstant: 44),
            leadingEditGlass.heightAnchor.constraint(equalToConstant: 44),

            leadingEditButton.topAnchor.constraint(equalTo: leadingEditGlass.contentView.topAnchor),
            leadingEditButton.bottomAnchor.constraint(equalTo: leadingEditGlass.contentView.bottomAnchor),
            leadingEditButton.leadingAnchor.constraint(equalTo: leadingEditGlass.contentView.leadingAnchor),
            leadingEditButton.trailingAnchor.constraint(equalTo: leadingEditGlass.contentView.trailingAnchor),

            doneGlass.leadingAnchor.constraint(equalTo: topBar.leadingAnchor),
            doneGlass.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            doneGlass.heightAnchor.constraint(equalToConstant: 42),

            doneButton.topAnchor.constraint(equalTo: doneGlass.contentView.topAnchor),
            doneButton.bottomAnchor.constraint(equalTo: doneGlass.contentView.bottomAnchor),
            doneButton.leadingAnchor.constraint(equalTo: doneGlass.contentView.leadingAnchor),
            doneButton.trailingAnchor.constraint(equalTo: doneGlass.contentView.trailingAnchor),

            statusLabel.centerXAnchor.constraint(equalTo: topBar.centerXAnchor),
            statusLabel.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),

            composeGlass.trailingAnchor.constraint(equalTo: topBar.trailingAnchor),
            composeGlass.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            composeGlass.widthAnchor.constraint(equalToConstant: 44),
            composeGlass.heightAnchor.constraint(equalToConstant: 44),

            composeButton.topAnchor.constraint(equalTo: composeGlass.contentView.topAnchor),
            composeButton.bottomAnchor.constraint(equalTo: composeGlass.contentView.bottomAnchor),
            composeButton.leadingAnchor.constraint(equalTo: composeGlass.contentView.leadingAnchor),
            composeButton.trailingAnchor.constraint(equalTo: composeGlass.contentView.trailingAnchor),

            trailingEditGlass.trailingAnchor.constraint(equalTo: topBar.trailingAnchor),
            trailingEditGlass.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            trailingEditGlass.widthAnchor.constraint(equalToConstant: 44),
            trailingEditGlass.heightAnchor.constraint(equalToConstant: 44),

            trailingEditButton.topAnchor.constraint(equalTo: trailingEditGlass.contentView.topAnchor),
            trailingEditButton.bottomAnchor.constraint(equalTo: trailingEditGlass.contentView.bottomAnchor),
            trailingEditButton.leadingAnchor.constraint(equalTo: trailingEditGlass.contentView.leadingAnchor),
            trailingEditButton.trailingAnchor.constraint(equalTo: trailingEditGlass.contentView.trailingAnchor),

            inlineSearchGlass.topAnchor.constraint(equalTo: topBar.bottomAnchor, constant: 10),
            inlineSearchGlass.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            inlineSearchGlass.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            inlineSearchGlass.heightAnchor.constraint(equalToConstant: 40),

            inlineSearchButton.topAnchor.constraint(equalTo: inlineSearchGlass.contentView.topAnchor),
            inlineSearchButton.bottomAnchor.constraint(equalTo: inlineSearchGlass.contentView.bottomAnchor),
            inlineSearchButton.leadingAnchor.constraint(equalTo: inlineSearchGlass.contentView.leadingAnchor),
            inlineSearchButton.trailingAnchor.constraint(equalTo: inlineSearchGlass.contentView.trailingAnchor),

            filterBarTopToTopBar,
            filterBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            filterBar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            filterBar.heightAnchor.constraint(equalToConstant: 38),
        ])
    }

    private func setupBottomBar() {
        bottomFadeHost.translatesAutoresizingMaskIntoConstraints = false
        bottomFadeHost.isUserInteractionEnabled = false
        bottomFadeHost.layer.addSublayer(bottomFade)
        updateFadeColors()
        view.addSubview(bottomFadeHost)

        configureGlass(searchPillGlass, cornerRadius: 24)
        configureSearchButton(searchPillButton)
        searchPillButton.contentHorizontalAlignment = .leading
        searchPillButton.translatesAutoresizingMaskIntoConstraints = false
        searchPillButton.addAction(UIAction { [weak self] _ in self?.openSearch() }, for: .touchUpInside)
        searchPillGlass.contentView.addSubview(searchPillButton)

        configureGlass(bottomComposeGlass, cornerRadius: 24)
        bottomComposeGlass.isHidden = true
        bottomComposeButton.translatesAutoresizingMaskIntoConstraints = false
        bottomComposeButton.setImage(
            UIImage(
                systemName: "square.and.pencil",
                withConfiguration: UIImage.SymbolConfiguration(pointSize: 19, weight: .regular)),
            for: .normal)
        bottomComposeButton.tintColor = ModernPalette.primaryText
        bottomComposeButton.accessibilityLabel = String(localized: "New Message")
        bottomComposeButton.addAction(UIAction { [weak self] _ in self?.presentNewMessage() }, for: .touchUpInside)
        bottomComposeGlass.contentView.addSubview(bottomComposeButton)

        configureGlass(tabBarComposeGlass, cornerRadius: 28)
        tabBarComposeGlass.isHidden = true
        tabBarComposeButton.translatesAutoresizingMaskIntoConstraints = false
        let composeImage =
            UIImage(named: "ChatListCompose")?.withRenderingMode(.alwaysTemplate)
            ?? UIImage(
                systemName: "square.and.pencil",
                withConfiguration: UIImage.SymbolConfiguration(pointSize: 20, weight: .semibold))
        tabBarComposeButton.setImage(composeImage, for: .normal)
        tabBarComposeButton.tintColor = .white
        tabBarComposeButton.accessibilityLabel = String(localized: "New Message")
        tabBarComposeButton.addAction(UIAction { [weak self] _ in self?.presentNewMessage() }, for: .touchUpInside)
        tabBarComposeGlass.contentView.addSubview(tabBarComposeButton)

        configureGlass(editBarGlass, cornerRadius: 24)
        editBarGlass.isHidden = true

        configureEditButton(editReadButton, title: String(localized: "Read"), color: ModernPalette.primaryText) { [weak self] in
            self?.markSelectedRead()
        }
        configureEditButton(editArchiveButton, title: String(localized: "Archive"), color: ModernPalette.primaryText) {
            [weak self] in
            self?.archiveSelected()
        }
        configureEditButton(editDeleteButton, title: String(localized: "Delete"), color: .systemRed) { [weak self] in
            self?.confirmDelete(self?.selectedChatIds() ?? [])
        }

        let editStack = UIStackView(arrangedSubviews: [editReadButton, editArchiveButton, editDeleteButton])
        editStack.translatesAutoresizingMaskIntoConstraints = false
        editStack.axis = .horizontal
        editStack.distribution = .fillEqually
        editBarGlass.contentView.addSubview(editStack)

        view.addSubview(searchPillGlass)
        view.addSubview(bottomComposeGlass)
        view.addSubview(tabBarComposeGlass)
        view.addSubview(editBarGlass)

        searchPillTrailingFull = searchPillGlass.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16)
        searchPillTrailingWithCompose = searchPillGlass.trailingAnchor.constraint(
            equalTo: bottomComposeGlass.leadingAnchor, constant: -10)
        tabBarComposeTrailing = tabBarComposeGlass.trailingAnchor.constraint(
            equalTo: view.trailingAnchor,
            constant: -(DiguesMetrics.TabBar.sideMargin + (DiguesMetrics.TabBar.height - 56) / 2))
        tabBarComposeBottom = tabBarComposeGlass.bottomAnchor.constraint(
            equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -16)

        NSLayoutConstraint.activate([
            bottomFadeHost.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            bottomFadeHost.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            bottomFadeHost.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            bottomFadeHost.heightAnchor.constraint(equalToConstant: 112),

            searchPillGlass.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            searchPillTrailingFull,
            searchPillGlass.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -8),
            searchPillGlass.heightAnchor.constraint(equalToConstant: 48),

            searchPillButton.topAnchor.constraint(equalTo: searchPillGlass.contentView.topAnchor),
            searchPillButton.bottomAnchor.constraint(equalTo: searchPillGlass.contentView.bottomAnchor),
            searchPillButton.leadingAnchor.constraint(equalTo: searchPillGlass.contentView.leadingAnchor),
            searchPillButton.trailingAnchor.constraint(equalTo: searchPillGlass.contentView.trailingAnchor),

            bottomComposeGlass.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            bottomComposeGlass.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -8),
            bottomComposeGlass.widthAnchor.constraint(equalToConstant: 48),
            bottomComposeGlass.heightAnchor.constraint(equalToConstant: 48),

            bottomComposeButton.topAnchor.constraint(equalTo: bottomComposeGlass.contentView.topAnchor),
            bottomComposeButton.bottomAnchor.constraint(equalTo: bottomComposeGlass.contentView.bottomAnchor),
            bottomComposeButton.leadingAnchor.constraint(equalTo: bottomComposeGlass.contentView.leadingAnchor),
            bottomComposeButton.trailingAnchor.constraint(equalTo: bottomComposeGlass.contentView.trailingAnchor),

            tabBarComposeTrailing,
            tabBarComposeBottom,
            tabBarComposeGlass.widthAnchor.constraint(equalToConstant: 56),
            tabBarComposeGlass.heightAnchor.constraint(equalToConstant: 56),

            tabBarComposeButton.topAnchor.constraint(equalTo: tabBarComposeGlass.contentView.topAnchor),
            tabBarComposeButton.bottomAnchor.constraint(equalTo: tabBarComposeGlass.contentView.bottomAnchor),
            tabBarComposeButton.leadingAnchor.constraint(equalTo: tabBarComposeGlass.contentView.leadingAnchor),
            tabBarComposeButton.trailingAnchor.constraint(equalTo: tabBarComposeGlass.contentView.trailingAnchor),

            editBarGlass.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            editBarGlass.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            editBarGlass.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -8),
            editBarGlass.heightAnchor.constraint(equalToConstant: 48),

            editStack.topAnchor.constraint(equalTo: editBarGlass.contentView.topAnchor),
            editStack.bottomAnchor.constraint(equalTo: editBarGlass.contentView.bottomAnchor),
            editStack.leadingAnchor.constraint(equalTo: editBarGlass.contentView.leadingAnchor, constant: 8),
            editStack.trailingAnchor.constraint(equalTo: editBarGlass.contentView.trailingAnchor, constant: -8),
        ])
    }

    private func setupSearchOverlay() {
        searchOverlay.translatesAutoresizingMaskIntoConstraints = false
        searchOverlay.isHidden = true
        searchOverlay.alpha = 0
        searchOverlay.onDismiss = { [weak self] in
            self?.closeSearch()
        }
        searchOverlay.onOpenRoute = { [weak self] route in
            guard let self else { return }
            closeSearch()
            openRoute(route)
        }
        view.addSubview(searchOverlay)

        NSLayoutConstraint.activate([
            searchOverlay.topAnchor.constraint(equalTo: view.topAnchor),
            searchOverlay.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            searchOverlay.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            searchOverlay.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
    }

    private func configureGlass(_ glass: UIVisualEffectView, cornerRadius: CGFloat) {
        let effect = UIGlassEffect(style: .regular)
        effect.tintColor = ModernPalette.glassTint
        effect.isInteractive = true
        glass.effect = effect
        glass.translatesAutoresizingMaskIntoConstraints = false
        glass.layer.cornerRadius = cornerRadius
        glass.clipsToBounds = true
        applyGlassBorder(glass)
    }

    private func applyGlassBorder(_ glass: UIVisualEffectView) {
        let bordered = ModernPalette.isMonospacedBordered
        glass.layer.borderWidth = bordered ? 1 : 0
        glass.layer.borderColor = bordered ? ModernPalette.hairline.resolvedColor(with: traitCollection).cgColor : nil
    }

    private func configureSearchButton(_ button: UIButton) {
        var config = UIButton.Configuration.plain()
        config.image = UIImage(
            systemName: "magnifyingglass",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .medium))
        config.imagePadding = 9
        config.baseForegroundColor = ModernPalette.secondaryText
        config.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16)
        config.attributedTitle = AttributedString(
            String(localized: "Search"),
            attributes: AttributeContainer([.font: ModernFont.font(size: 16, weight: .regular, traits: traitCollection)]))
        button.configuration = config
    }

    private func configureEditButton(_ button: UIButton, title: String, color: UIColor, action: @escaping () -> Void) {
        updateEditButtonTitle(button, title: title, color: color)
        button.addAction(UIAction { _ in action() }, for: .touchUpInside)
    }

    private func updateEditButtonTitle(_ button: UIButton, title: String, color: UIColor) {
        var config = button.configuration ?? UIButton.Configuration.plain()
        config.baseForegroundColor = color
        config.attributedTitle = AttributedString(
            title, attributes: AttributeContainer([.font: ModernFont.font(size: 14.5, weight: .medium, traits: traitCollection)]))
        button.configuration = config
    }

    private func updateFadeColors() {
        topEdgeEffect.backgroundColor = ModernPalette.background
        let resolved = ModernPalette.background.resolvedColor(with: traitCollection)
        bottomFade.colors = [resolved.withAlphaComponent(0).cgColor, resolved.cgColor]
        bottomFade.locations = [0, 0.72]
    }

    private var currentLayout: ModernLayout {
        appearance.settings.resolvedLayout
    }

    private var showsInlineSearch: Bool {
        guard !isSelecting else { return false }
        let layout = currentLayout
        return layout.bottom == .none
            || (layout.bottom == .tabs && !layout.showsTabBarSearch && layout.leading != .search && layout.trailing != .search)
    }

    private var showsFolders: Bool {
        folderStore.hasFolders && currentLayout.folders != .hidden
    }

    private var showsFloatingBottomBar: Bool {
        let bottom = currentLayout.bottom
        return bottom == .searchPill || bottom == .searchAndCompose
    }

    private var computedTopInset: CGFloat {
        switch (showsInlineSearch, showsFolders) {
        case (false, false): 60
        case (false, true): 108
        case (true, false): 108
        case (true, true): 156
        }
    }

    private var computedBottomInset: CGFloat {
        let paused = SyncPause.shared.isOn && !isSelecting
        switch currentLayout.bottom {
        case .searchPill, .searchAndCompose:
            return paused ? 148 : 100
        case .tabs:
            return currentLayout.showsTabBarCompose ? (paused ? 136 : 88) : (paused ? 68 : 20)
        case .none:
            return paused ? 68 : 24
        }
    }

    private func applyThemeAndLayout() {
        ModernPalette.bind(appearance)
        view.backgroundColor = ModernPalette.background
        updateFadeColors()

        let glassViews = [
            profileGlass, leadingEditGlass, composeGlass, trailingEditGlass,
            doneGlass, inlineSearchGlass, searchPillGlass, bottomComposeGlass, editBarGlass,
        ]
        for glass in glassViews {
            let effect = UIGlassEffect(style: .regular)
            effect.tintColor = ModernPalette.glassTint
            effect.isInteractive = true
            glass.effect = effect
            applyGlassBorder(glass)
        }
        let accentEffect = UIGlassEffect(style: .regular)
        accentEffect.tintColor = currentAccentColor
        accentEffect.isInteractive = true
        tabBarComposeGlass.effect = accentEffect
        tabBarComposeButton.tintColor = .white
        applyGlassBorder(tabBarComposeGlass)

        profileInitialsLabel.textColor = ModernPalette.primaryText
        profileInitialsLabel.font = ModernFont.font(size: 13.5, weight: .semibold)
        statusLabel.font = ModernFont.font(size: 17, weight: .semibold)
        statusLabel.textColor = ModernPalette.primaryText
        leadingEditButton.tintColor = ModernPalette.primaryText
        composeButton.tintColor = ModernPalette.primaryText
        trailingEditButton.tintColor = ModernPalette.primaryText
        bottomComposeButton.tintColor = ModernPalette.primaryText

        var doneConfig = doneButton.configuration ?? UIButton.Configuration.plain()
        doneConfig.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 14, bottom: 0, trailing: 14)
        doneConfig.baseForegroundColor = ModernPalette.primaryText
        doneConfig.attributedTitle = AttributedString(
            String(localized: "Done"),
            attributes: AttributeContainer([.font: ModernFont.font(size: 15, weight: .semibold, traits: traitCollection)]))
        doneButton.configuration = doneConfig

        configureSearchButton(inlineSearchButton)
        configureSearchButton(searchPillButton)

        updateEditButtonTitle(editReadButton, title: String(localized: "Read"), color: ModernPalette.primaryText)
        updateEditButtonTitle(editArchiveButton, title: String(localized: "Archive"), color: ModernPalette.primaryText)
        updateEditButtonTitle(editDeleteButton, title: String(localized: "Delete"), color: .systemRed)

        filterBar.applyTheme()
        searchOverlay.applyTheme()

        if view.window != nil {
            router.setRootBarHidden(currentLayout.bottom != .tabs, animated: false)
        }

        refreshVisibleCollectionViews()
    }

    private func refreshVisibleCollectionViews() {
        let topInset = computedTopInset
        let bottomInset = computedBottomInset
        let indicatorBottom = max(0, bottomInset - 8)
        var queue: [UIView] = [listHost]
        while !queue.isEmpty {
            let current = queue.removeFirst()
            if let collectionView = current as? UICollectionView {
                let wasAtTop = collectionView.contentOffset.y <= -collectionView.adjustedContentInset.top + 1
                let previousTop = collectionView.contentInset.top
                if collectionView.contentInset.top != topInset {
                    collectionView.contentInset.top = topInset
                    if wasAtTop {
                        collectionView.contentOffset.y -= (topInset - previousTop)
                    }
                }
                if collectionView.contentInset.bottom != bottomInset {
                    collectionView.contentInset.bottom = bottomInset
                }
                if collectionView.verticalScrollIndicatorInsets.top != topInset
                    || collectionView.verticalScrollIndicatorInsets.bottom != indicatorBottom
                {
                    collectionView.verticalScrollIndicatorInsets = UIEdgeInsets(
                        top: topInset, left: 0, bottom: indicatorBottom, right: 0)
                }
                for cell in collectionView.visibleCells {
                    (cell as? ModernChatRowCell)?.applyThemeAndLayout()
                }
                collectionView.collectionViewLayout.invalidateLayout()
            } else {
                queue.append(contentsOf: current.subviews)
            }
        }
    }

    private var currentTheme: DiguesTheme {
        appearance.theme(isDark: traitCollection.userInterfaceStyle == .dark)
    }

    private var currentAccentColor: UIColor { UIColor(currentTheme.accent) }

    private var swiftUIEnvironment: EnvironmentValues {
        var env = EnvironmentValues()
        env.diguesTheme = currentTheme
        return env
    }

    // MARK: - Observation & Refresh

    private func startObserving() {
        observationTask?.cancel()
        observationTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let changed = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
                    withObservationTracking {
                        _ = self.store.rows
                        _ = self.store.archivedChats
                        _ = self.store.archivedTop
                        _ = self.store.mediaPreviews
                        _ = self.store.connection
                        _ = self.store.isLoaded
                        _ = self.store.error
                        _ = self.store.archiveHidden
                        _ = self.folderStore.folders
                        _ = self.folderStore.tabOrder
                        _ = self.folderStore.showFolderTags
                        _ = self.pagerState.selectedTab
                        _ = self.model.profiles.profiles
                        _ = self.appearance.settings
                        _ = SyncPause.shared.isOn
                    } onChange: {
                        continuation.resume(returning: true)
                    }
                }
                if changed, !Task.isCancelled {
                    self.refreshUI()
                }
            }
        }
    }

    private func refreshUI() {
        updateProfileBadge()
        updateStatusHeader()
        updateFilterBar()
        updateListControllers()
        updateEmptyState()
        updateSyncPausedBar()
        updateEditControls()
        applyThemeAndLayout()
    }

    private func updateProfileBadge() {
        let active = model.profiles.profiles.first { $0.id == store.accountId }
        if let path = active?.avatarPath, let image = UIImage.downsampled(contentsOfFile: path, maxPixelSize: 120) {
            profileAvatarView.image = image
            profileAvatarView.isHidden = false
            profileInitialsLabel.isHidden = true
        } else {
            profileAvatarView.image = nil
            profileAvatarView.isHidden = true
            profileInitialsLabel.isHidden = false
            let name = active?.name ?? profileBinding.wrappedValue.name
            let initials = DiguesAvatarPalette.initials(for: name)
            profileInitialsLabel.text = initials.isEmpty ? "ME" : initials
        }
        let otherUnread = model.profiles.unread(outside: store.accountId)
        profileUnreadDot.backgroundColor = currentAccentColor
        profileUnreadDot.isHidden = otherUnread == 0 || isSelecting || currentLayout.leading != .profile
    }

    private func updateStatusHeader() {
        statusLabel.isHidden = false
        if isSelecting {
            statusLabel.text =
                selectedRowIds.isEmpty
                ? String(localized: "Select Chats")
                : String(localized: "\(selectedRowIds.count) Selected")
        } else if SyncPause.shared.isOn {
            statusLabel.text = String(localized: "Offline")
        } else if let connection = store.connection {
            statusLabel.text =
                switch connection {
                case .waitingForNetwork: String(localized: "Waiting for network…")
                case .connecting: String(localized: "Connecting…")
                case .updating: String(localized: "Updating…")
                }
        } else {
            statusLabel.text = String(localized: "Chats")
        }
    }

    private func updateFilterBar() {
        let inlineSearch = showsInlineSearch
        let hasFilterBar = showsFolders

        inlineSearchGlass.isHidden = !inlineSearch
        filterBar.isHidden = !hasFilterBar

        filterBarTopToTopBar.isActive = !inlineSearch
        filterBarTopToInlineSearch.isActive = inlineSearch

        topEdgeBottomToFilter.isActive = hasFilterBar
        topEdgeBottomToInlineSearch.isActive = !hasFilterBar && inlineSearch
        topEdgeBottomToTopBar.isActive = !hasFilterBar && !inlineSearch

        guard hasFilterBar else {
            pagerState.syncSelection(tabs: [.allChats])
            return
        }
        let tabs = folderStore.orderedTabs
        pagerState.syncSelection(tabs: tabs)
        let isDark = traitCollection.userInterfaceStyle == .dark
        let pills: [ModernFilterBar.Pill] = tabs.compactMap { tab in
            let unread = folderStore.unreadBadge(in: store.rows, archivedChats: store.archivedChats, for: tab).count
            switch tab {
            case .allChats:
                return ModernFilterBar.Pill(id: "all", title: String(localized: "All"), unreadCount: unread, hasMenu: false)
            case .folder(let id):
                guard let folder = folderStore.folder(id: id) else { return nil }
                let dotColor = folder.color.map { UIColor($0.color(isDark: isDark)) }
                return ModernFilterBar.Pill(
                    id: id.uuidString, title: folder.title, unreadCount: unread, dotColor: dotColor, hasMenu: true)
            }
        }
        let selectedId: String =
            switch pagerState.selectedTab {
            case .allChats: "all"
            case .folder(let id): id.uuidString
            }
        filterBar.update(pills: pills, selectedId: selectedId)
    }

    private var archiveCollapsed: Bool { store.archiveHidden && !archiveRevealed }

    private func updateListControllers() {
        let hasFolders = showsFolders
        let topInset = computedTopInset
        let bottomInset = computedBottomInset
        let baseRows = archiveCollapsed ? store.rows.filter { $0.chat != nil } : store.rows
        let env = swiftUIEnvironment
        let tagsProvider: (ChatListItem) -> [ChatFolder] = { [folderStore] item in folderStore.tags(for: item) }
        let mediaProvider: (ChatListItem) -> ChatListMediaPreview? = { [store] item in store.mediaPreviews[item.id] }

        if hasFolders {
            if let single = singleController {
                single.willMove(toParent: nil)
                single.view.removeFromSuperview()
                single.removeFromParent()
                singleController = nil
            }
            let pager: ChatFolderPagerController
            if let existing = pagerController {
                pager = existing
            } else {
                pager = ChatFolderPagerController()
                pager.displayMode = .modern
                addChild(pager)
                pager.view.frame = listHost.bounds
                pager.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
                listHost.addSubview(pager.view)
                pager.didMove(toParent: self)
                pagerController = pager
            }
            interactionBridge?.pager = pager
            interactionBridge?.collection = nil
            pager.topContentInset = topInset
            pager.bottomContentInset = bottomInset
            pager.update(
                tabs: folderStore.orderedTabs,
                rowsForTab: { [folderStore, store] tab in
                    folderStore.filteredRows(from: baseRows, archivedChats: store.archivedChats, for: tab)
                },
                showsSearchBand: false,
                extraTopBandHeight: 0,
                archiveHidden: store.archiveHidden,
                isEditing: isSelecting,
                tagsProvider: tagsProvider,
                mediaPreviewProvider: mediaProvider,
                selection: selectedRowIds,
                onSelectionChange: { [weak self] newSelection in
                    self?.selectedRowIds = newSelection
                    self?.updateEditControls()
                },
                pager: pagerState,
                environment: env,
                actionsForTab: { [weak self] tab in
                    self?.rowActions(for: tab) ?? ChatListRowActions()
                },
                onActiveScrollOffset: { [weak self] offset, dragging in
                    self?.updateArchiveReveal(offset: offset, dragging: dragging)
                }
            )
        } else {
            if let pager = pagerController {
                pager.willMove(toParent: nil)
                pager.view.removeFromSuperview()
                pager.removeFromParent()
                pagerController = nil
            }
            let single: ChatListCollectionController
            if let existing = singleController {
                single = existing
            } else {
                single = ChatListCollectionController()
                single.displayMode = .modern
                single.fillsHeaderAbovePinned = false
                addChild(single)
                single.view.frame = listHost.bounds
                single.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
                listHost.addSubview(single.view)
                single.didMove(toParent: self)
                singleController = single
            }
            interactionBridge?.collection = single
            interactionBridge?.pager = nil
            single.topContentInset = topInset
            single.bottomContentInset = bottomInset
            single.actions = rowActions(for: .allChats)
            single.environment = env
            single.onSelectionChange = { [weak self] newSelection in
                self?.selectedRowIds = newSelection
                self?.updateEditControls()
            }
            single.update(
                rows: baseRows,
                showsSearchBand: false,
                extraTopBandHeight: 0,
                archiveHidden: store.archiveHidden,
                showsEmptyFolderState: false,
                theme: currentTheme,
                tagsProvider: tagsProvider,
                mediaPreviewProvider: mediaProvider
            )
            single.setEditing(isSelecting, selection: selectedRowIds)
        }
    }

    private func updateEmptyState() {
        let baseRows = archiveCollapsed ? store.rows.filter { $0.chat != nil } : store.rows
        let showError = !store.isLoaded && store.error != nil
        let showEmpty = store.isLoaded && baseRows.isEmpty && (!showsFolders || pagerState.selectedTab == .allChats)
        guard showError || showEmpty else {
            emptyStateHost?.view.isHidden = true
            return
        }
        let viewContent: AnyView
        if showError {
            viewContent = AnyView(
                ContentUnavailableView {
                    Label("Couldn't load chats", systemImage: "exclamationmark.triangle")
                } actions: {
                    Button("Retry") { [store] in store.reload() }
                }
                .appEnvironment(model, appearance: appearance))
        } else {
            viewContent = AnyView(
                InviteEmptyState(title: "No chats yet", systemImage: "bubble.left.and.bubble.right") { [weak self] in
                    guard let self else { return }
                    router.push(AddContactView(client: session.client, accountId: store.accountId))
                }
                .appEnvironment(model, appearance: appearance))
        }
        if let host = emptyStateHost {
            host.rootView = viewContent
            host.view.isHidden = false
        } else {
            let host = UIHostingController(rootView: viewContent)
            host.view.backgroundColor = .clear
            host.view.translatesAutoresizingMaskIntoConstraints = false
            addChild(host)
            view.insertSubview(host.view, belowSubview: topEdgeEffect)
            host.didMove(toParent: self)
            NSLayoutConstraint.activate([
                host.view.topAnchor.constraint(equalTo: view.topAnchor),
                host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
                host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            ])
            emptyStateHost = host
        }
    }

    private func updateSyncPausedBar() {
        let show = SyncPause.shared.isOn && !isSelecting && !isSearchActive
        let pinAboveSearch = showsFloatingBottomBar
        guard show else {
            syncBarHost?.view.isHidden = true
            return
        }
        if let host = syncBarHost {
            host.view.isHidden = false
            syncBarBottomToSearchPill?.isActive = pinAboveSearch
            syncBarBottomToSafeArea?.isActive = !pinAboveSearch
            return
        }
        let host = UIHostingController(rootView: AnyView(SyncPausedBar().appEnvironment(model, appearance: appearance)))
        host.view.backgroundColor = .clear
        host.view.translatesAutoresizingMaskIntoConstraints = false
        addChild(host)
        view.insertSubview(host.view, belowSubview: searchOverlay)
        host.didMove(toParent: self)
        let toSearch = host.view.bottomAnchor.constraint(equalTo: searchPillGlass.topAnchor, constant: -8)
        let toSafeArea = host.view.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -10)
        syncBarBottomToSearchPill = toSearch
        syncBarBottomToSafeArea = toSafeArea
        NSLayoutConstraint.activate([
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            pinAboveSearch ? toSearch : toSafeArea,
        ])
        syncBarHost = host
    }

    private func updateEditControls() {
        let layout = currentLayout
        let showFloatingBottom = showsFloatingBottomBar
        let hasRows = !store.rows.isEmpty
        interactionBridge?.isEditing = isSelecting
        interactionBridge?.isSearching = isSearchActive

        if isSelecting {
            profileGlass.isHidden = true
            profileUnreadDot.isHidden = true
            leadingEditGlass.isHidden = true
            doneGlass.isHidden = false
            composeGlass.isHidden = true
            trailingEditGlass.isHidden = true
        } else {
            doneGlass.isHidden = true
            profileGlass.isHidden = layout.leading != .profile
            profileUnreadDot.isHidden =
                layout.leading != .profile || model.profiles.unread(outside: store.accountId) == 0
            configureLeadingActionButton(layout.leading, hasRows: hasRows)
            configureTrailingActionButton(layout.trailing, hasRows: hasRows)
            trailingEditGlass.isHidden = true
        }

        let showsTabBarCompose = layout.showsTabBarCompose && !isSelecting && !isSearchActive
        tabBarComposeGlass.isHidden = !showsTabBarCompose
        tabBarComposeTrailing.constant =
            layout.showsTabBarSearch
            ? -(DiguesMetrics.TabBar.sideMargin + (DiguesMetrics.TabBar.height - 56) / 2)
            : -DiguesMetrics.TabBar.sideMargin
        tabBarComposeBottom.constant = layout.showsTabBarSearch ? -16 : -12

        inlineSearchGlass.isHidden = !showsInlineSearch
        bottomFadeHost.isHidden = !showFloatingBottom && !isSelecting
        searchPillGlass.isHidden = !showFloatingBottom || isSelecting
        bottomComposeGlass.isHidden = layout.bottom != .searchAndCompose || isSelecting
        searchPillTrailingFull.isActive = layout.bottom != .searchAndCompose
        searchPillTrailingWithCompose.isActive = layout.bottom == .searchAndCompose
        editBarGlass.isHidden = !isSelecting

        filterBar.alpha = isSelecting ? 0.45 : 1
        filterBar.isUserInteractionEnabled = !isSelecting

        let hasSelection = !selectedRowIds.isEmpty
        editReadButton.isEnabled = hasSelection
        editArchiveButton.isEnabled = hasSelection
        editDeleteButton.isEnabled = hasSelection
        updateStatusHeader()
    }

    private func configureLeadingActionButton(_ action: ModernLayout.TopLeadingButton, hasRows: Bool) {
        switch action {
        case .profile, .none:
            leadingEditGlass.isHidden = true
        case .edit:
            leadingEditGlass.isHidden = false
            leadingEditButton.setImage(
                UIImage(
                    systemName: "checkmark.circle",
                    withConfiguration: UIImage.SymbolConfiguration(pointSize: 18, weight: .regular)),
                for: .normal)
            leadingEditButton.tintColor = ModernPalette.primaryText
            leadingEditButton.accessibilityLabel = String(localized: "Edit")
            leadingEditButton.isEnabled = hasRows
        case .search:
            leadingEditGlass.isHidden = false
            leadingEditButton.setImage(
                UIImage(
                    systemName: "magnifyingglass",
                    withConfiguration: UIImage.SymbolConfiguration(pointSize: 17, weight: .medium)),
                for: .normal)
            leadingEditButton.tintColor = ModernPalette.primaryText
            leadingEditButton.accessibilityLabel = String(localized: "Search")
            leadingEditButton.isEnabled = true
        case .compose:
            leadingEditGlass.isHidden = false
            leadingEditButton.setImage(
                UIImage(
                    systemName: "square.and.pencil",
                    withConfiguration: UIImage.SymbolConfiguration(pointSize: 18, weight: .regular)),
                for: .normal)
            leadingEditButton.tintColor = ModernPalette.primaryText
            leadingEditButton.accessibilityLabel = String(localized: "New Message")
            leadingEditButton.isEnabled = true
        }
    }

    private func configureTrailingActionButton(_ action: ModernLayout.TopTrailingButton, hasRows: Bool) {
        let symbolConfig = UIImage.SymbolConfiguration(pointSize: 18, weight: .regular)
        switch action {
        case .none:
            composeGlass.isHidden = true
        case .compose:
            composeGlass.isHidden = false
            composeButton.setImage(UIImage(systemName: "square.and.pencil", withConfiguration: symbolConfig), for: .normal)
            composeButton.tintColor = ModernPalette.primaryText
            composeButton.accessibilityLabel = String(localized: "New Message")
            composeButton.isEnabled = true
        case .edit:
            composeGlass.isHidden = false
            composeButton.setImage(UIImage(systemName: "checkmark.circle", withConfiguration: symbolConfig), for: .normal)
            composeButton.tintColor = ModernPalette.primaryText
            composeButton.accessibilityLabel = String(localized: "Edit")
            composeButton.isEnabled = hasRows
        case .search:
            composeGlass.isHidden = false
            composeButton.setImage(
                UIImage(
                    systemName: "magnifyingglass",
                    withConfiguration: UIImage.SymbolConfiguration(pointSize: 17, weight: .medium)),
                for: .normal)
            composeButton.tintColor = ModernPalette.primaryText
            composeButton.accessibilityLabel = String(localized: "Search")
            composeButton.isEnabled = true
        case .settings:
            composeGlass.isHidden = false
            composeButton.setImage(UIImage(systemName: "gearshape", withConfiguration: symbolConfig), for: .normal)
            composeButton.tintColor = ModernPalette.primaryText
            composeButton.accessibilityLabel = String(localized: "Settings")
            composeButton.isEnabled = true
        case .contacts:
            composeGlass.isHidden = false
            composeButton.setImage(UIImage(systemName: "person.2", withConfiguration: symbolConfig), for: .normal)
            composeButton.tintColor = ModernPalette.primaryText
            composeButton.accessibilityLabel = String(localized: "Contacts")
            composeButton.isEnabled = true
        case .archive:
            composeGlass.isHidden = false
            composeButton.setImage(UIImage(systemName: "archivebox", withConfiguration: symbolConfig), for: .normal)
            composeButton.tintColor = ModernPalette.primaryText
            composeButton.accessibilityLabel = String(localized: "Archived Chats")
            composeButton.isEnabled = true
        case .offlineMode:
            composeGlass.isHidden = false
            composeButton.setImage(UIImage(systemName: "airplane", withConfiguration: symbolConfig), for: .normal)
            composeButton.tintColor = SyncPause.shared.isOn ? currentAccentColor : ModernPalette.primaryText
            composeButton.accessibilityLabel =
                SyncPause.shared.isOn ? String(localized: "Go Online") : String(localized: "Go Offline")
            composeButton.isEnabled = true
        }
    }

    private func handleLeadingAction() {
        switch currentLayout.leading {
        case .edit: setSelecting(true)
        case .search: openSearch()
        case .compose: presentNewMessage()
        case .profile, .none: break
        }
    }

    private func handleTrailingAction() {
        switch currentLayout.trailing {
        case .compose: presentNewMessage()
        case .edit: setSelecting(true)
        case .search: openSearch()
        case .settings: openSettings()
        case .contacts: openContacts()
        case .archive: openRoute(.archive)
        case .offlineMode:
            SyncPause.shared.isOn.toggle()
            updateEditControls()
        case .none: break
        }
    }

    // MARK: - Row Actions (100% parity with ChatListContent)

    private func rowActions(for tab: ChatFolderTabId) -> ChatListRowActions {
        let theme = currentTheme
        return ChatListRowActions(
            accountId: store.accountId,
            selfName: model.profiles.name(of: store.accountId),
            open: { [weak self] row, clearSelection in
                guard let self else { return }
                switch row {
                case .chat(let item): openRoute(.chat(item.id), clearSelection: clearSelection)
                case .archive: openRoute(.archive, clearSelection: clearSelection)
                }
            },
            leading: { [weak self] row in
                guard let self, let item = row.chat else { return [] }
                let unread = item.freshMessageCounter > 0
                return [
                    RowSwipeAction(
                        title: unread ? String(localized: "Read") : String(localized: "Unread"),
                        systemImage: unread ? "checkmark.message.fill" : "message.badge.fill",
                        tint: theme.chatList.swipeUnread
                    ) { [store] in store.toggleRead(item) },
                    RowSwipeAction(
                        title: item.isPinned ? String(localized: "Unpin") : String(localized: "Pin"),
                        systemImage: item.isPinned ? "pin.slash.fill" : "pin.fill",
                        tint: theme.chatList.swipePin
                    ) { [store] in store.setPinned(item, !item.isPinned) },
                ]
            },
            trailing: { [weak self] row in
                guard let self else { return [] }
                switch row {
                case .chat(let item):
                    return [
                        RowSwipeAction(
                            title: String(localized: "Archive"),
                            systemImage: "archivebox.fill",
                            tint: theme.chatList.swipeArchive
                        ) { [store] in store.setArchived(item.id, true) },
                        RowSwipeAction(
                            title: String(localized: "Delete"),
                            systemImage: "trash.fill",
                            tint: theme.chatList.swipeDelete
                        ) { [weak self] in self?.confirmDelete([item.id]) },
                        RowSwipeAction(
                            title: item.isMuted ? String(localized: "Unmute") : String(localized: "Mute"),
                            systemImage: item.isMuted ? "bell.fill" : "bell.slash.fill",
                            tint: theme.chatList.swipeMute
                        ) { [store] in store.setMuted(item, !item.isMuted) },
                    ]
                case .archive:
                    let hidden = store.archiveHidden
                    return [
                        RowSwipeAction(
                            title: hidden ? String(localized: "Pin") : String(localized: "Hide"),
                            systemImage: hidden ? "arrow.down.to.line" : "arrow.up.to.line",
                            tint: hidden ? theme.chatList.swipePin : theme.chatList.swipeArchive
                        ) { [weak self] in self?.setArchiveHidden(!hidden) }
                    ]
                }
            },
            menu: { [weak self] row in
                guard let self else { return nil }
                switch row {
                case .chat(let item): return rowContextMenu(for: item, rowId: row.id, activeTab: tab)
                case .archive(let unread, _): return archiveContextMenu(unread: unread)
                }
            },
            scrolled: { [weak self] offset, dragging in
                self?.updateArchiveReveal(offset: offset, dragging: dragging)
            },
            archiveScrolledAway: { [weak self] in
                guard let self, archiveRevealed else { return }
                archiveRevealed = false
                updateListControllers()
            },
            reorderPinned: { [store] ids in
                store.reorderPinned(ids)
            }
        )
    }

    private func rowContextMenu(for item: ChatListItem, rowId: String, activeTab: ChatFolderTabId) -> RowContextMenu {
        let unread = item.freshMessageCounter > 0
        let folderElements: [UIMenuElement]
        if folderStore.hasFolders {
            switch activeTab {
            case .allChats:
                let folderActions = folderStore.orderedTabs.compactMap { tab -> UIAction? in
                    guard case .folder(let id) = tab, let folder = folderStore.folder(id: id) else { return nil }
                    let included = folder.matches(item)
                    return UIAction(
                        title: folder.title,
                        image: UIImage(systemName: "folder"),
                        state: included ? .on : .off
                    ) { [folderStore] _ in
                        folderStore.toggleChat(item, in: id)
                    }
                }
                folderElements =
                    folderActions.isEmpty
                    ? []
                    : [
                        UIMenu(
                            title: String(localized: "Add to Folder"),
                            image: UIImage(systemName: "folder.badge.plus"),
                            children: folderActions)
                    ]
            case .folder(let folderId):
                folderElements = [
                    UIAction(
                        title: String(localized: "Remove from Folder"),
                        image: UIImage(systemName: "folder.badge.minus")
                    ) { [folderStore] _ in
                        folderStore.removeChat(item, from: folderId)
                    }
                ]
            }
        } else {
            folderElements = []
        }

        let requestElements: [UIMenuElement] =
            item.isContactRequest
            ? [
                UIAction(title: String(localized: "Accept"), image: UIImage(systemName: "checkmark.bubble")) { [store] _ in
                    store.acceptContactRequest(item.id)
                },
                UIAction(
                    title: String(localized: "Block"),
                    image: UIImage(systemName: "hand.raised"),
                    attributes: .destructive
                ) { [weak self] _ in
                    self?.confirmBlock(item)
                },
            ] : []

        return RowContextMenu(
            menu: { [weak self, store] in
                let selectAction = UIAction(
                    title: String(localized: "Select"),
                    image: UIImage(systemName: "checkmark.circle")
                ) { [weak self] _ in
                    self?.setSelecting(true, initialRowId: rowId)
                }
                let silentAction: [UIMenuElement] =
                    !item.isMuted && !item.isSelfTalk && !item.isDeviceTalk
                    ? [
                        {
                            let silent = NotificationPreferences.isSilent(accountId: store.accountId, chatId: item.id)
                            return UIAction(
                                title: silent ? String(localized: "Turn Sound On") : String(localized: "Turn Sound Off"),
                                image: UIImage(systemName: silent ? "speaker.wave.2" : "speaker.slash")
                            ) { _ in
                                NotificationPreferences.setSilent(!silent, accountId: store.accountId, chatId: item.id)
                            }
                        }()
                    ] : []
                return UIMenu(
                    children: [selectAction] + folderElements + requestElements + [
                        UIAction(
                            title: unread ? String(localized: "Mark as Read") : String(localized: "Mark as Unread"),
                            image: UIImage(systemName: unread ? "checkmark.message" : "message.badge")
                        ) { _ in store.toggleRead(item) },
                        UIAction(
                            title: item.isPinned ? String(localized: "Unpin") : String(localized: "Pin"),
                            image: UIImage(systemName: item.isPinned ? "pin.slash" : "pin")
                        ) { _ in store.setPinned(item, !item.isPinned) },
                        UIAction(
                            title: item.isMuted ? String(localized: "Unmute") : String(localized: "Mute"),
                            image: UIImage(systemName: item.isMuted ? "bell" : "bell.slash")
                        ) { _ in store.setMuted(item, !item.isMuted) },
                    ] + silentAction + [
                        UIAction(title: String(localized: "Archive"), image: UIImage(systemName: "archivebox")) { _ in
                            store.setArchived(item.id, true)
                        },
                        UIAction(
                            title: String(localized: "Delete"),
                            image: UIImage(systemName: "trash"),
                            attributes: .destructive
                        ) { [weak self] _ in
                            self?.confirmDelete([item.id])
                        },
                    ])
            },
            preview: { [session, store, model, appearance] _, onReady in
                let card = ChatPreviewCard(
                    session: session, accountId: store.accountId, chatId: item.id, title: item.displayName, onReady: onReady)
                let controller = UIHostingController(rootView: card.appEnvironment(model, appearance: appearance))
                controller.view.backgroundColor = .clear
                return controller
            },
            waitsForReady: true,
            preferredPreviewHeight: nil,
            commit: { [weak self] in self?.openRoute(.chat(item.id)) }
        )
    }

    private func archiveContextMenu(unread: Int) -> RowContextMenu {
        let hidden = store.archiveHidden
        return RowContextMenu(
            menu: { [weak self, store] in
                UIMenu(children: [
                    UIAction(
                        title: String(localized: "Mark All as Read"),
                        image: UIImage(systemName: "checkmark.message"),
                        attributes: unread == 0 ? .disabled : []
                    ) { _ in store.markArchiveRead() },
                    UIAction(
                        title: hidden ? String(localized: "Pin in Chat List") : String(localized: "Hide from Chat List"),
                        image: UIImage(systemName: hidden ? "pin" : "pin.slash")
                    ) { [weak self] _ in self?.setArchiveHidden(!hidden) },
                ])
            },
            preview: { [store, model, appearance] _, onReady in
                let card = ArchivePreviewCard(items: store.archivedTop, mediaPreviews: store.mediaPreviews)
                let controller = UIHostingController(rootView: card.appEnvironment(model, appearance: appearance))
                controller.view.backgroundColor = .clear
                onReady()
                return controller
            },
            waitsForReady: false,
            preferredPreviewHeight: ArchivePreviewCard.height(forCount: store.archivedTop.count),
            commit: { [weak self] in self?.openRoute(.archive) }
        )
    }

    // MARK: - Menus & Navigation

    private func folderMenu(for id: String) -> UIMenu? {
        guard let uuid = UUID(uuidString: id), let folder = folderStore.folder(id: uuid) else { return nil }
        return UIMenu(children: [
            UIAction(title: String(localized: "Edit Folder"), image: UIImage(systemName: "pencil")) { [weak self] _ in
                self?.presentFolderEditor(folder)
            },
            UIAction(title: String(localized: "Reorder Folders"), image: UIImage(systemName: "arrow.up.arrow.down")) {
                [weak self] _ in
                guard let self else { return }
                router.push(ChatFoldersSettingsView(folderStore: folderStore, chatListStore: store, startEditing: true))
            },
            UIAction(
                title: String(localized: "Delete Folder"),
                image: UIImage(systemName: "trash"),
                attributes: .destructive
            ) { [folderStore] _ in
                folderStore.delete(folder.id)
            },
        ])
    }

    private func profileMenu() -> UIMenu {
        var elements: [UIMenuElement] = []
        let profiles = model.profiles.profiles
        if profiles.count > 1 {
            let profileActions = profiles.map { profile in
                let isActive = profile.id == store.accountId
                let subtitle = !isActive && profile.unread > 0 ? String(localized: "\(profile.unread) unread messages") : nil
                return UIAction(
                    title: profile.name,
                    subtitle: subtitle,
                    state: isActive ? .on : .off
                ) { [model] _ in
                    if !isActive { model.selectProfile(profile.id) }
                }
            }
            elements.append(UIMenu(options: .displayInline, children: profileActions))
        }
        elements.append(
            UIMenu(
                options: .displayInline,
                children: [
                    UIAction(title: String(localized: "Settings"), image: UIImage(systemName: "gear")) { [weak self] _ in
                        self?.openSettings()
                    },
                    UIAction(title: String(localized: "Contacts"), image: UIImage(systemName: "person.2")) { [weak self] _ in
                        self?.openContacts()
                    },
                    UIAction(
                        title: String(localized: "Select Chats"),
                        image: UIImage(systemName: "checkmark.circle"),
                        attributes: store.rows.isEmpty ? .disabled : []
                    ) { [weak self] _ in
                        self?.setSelecting(true)
                    },
                    UIAction(
                        title: SyncPause.shared.isOn ? String(localized: "Go Online") : String(localized: "Go Offline"),
                        image: UIImage(systemName: "airplane")
                    ) { _ in
                        SyncPause.shared.isOn.toggle()
                    },
                ]))
        return UIMenu(children: elements)
    }

    private func openRoute(_ route: ChatListRoute, clearSelection: (@MainActor () -> Void)? = nil) {
        resetSwipeActions()
        switch route {
        case .chat(let id):
            Task {
                let pushed = await router.openChat(id, session: session, accountId: store.accountId, seed: store.item(id))
                if !pushed { clearSelection?() }
            }
        case .search(let item, let messageId):
            guard openingSearchTask == nil else {
                clearSelection?()
                return
            }
            search.remember(item)
            openingSearchTask = Task {
                defer { openingSearchTask = nil }
                let pushed = await router.openChat(
                    item.id, session: session, accountId: store.accountId, seed: item, messageId: messageId)
                if !pushed { clearSelection?() }
            }
        case .contact(let contact):
            openPeerChat { [contacts] in try await contacts.chatId(for: contact) }
        case .address(let address):
            openPeerChat { [contacts] in try await contacts.chatId(forAddress: address) }
        case .archive:
            guard !openingArchive else {
                clearSelection?()
                return
            }
            openingArchive = true
            Task {
                let archive = ChatListStore(client: session.client, accountId: store.accountId, archived: true)
                await archive.load()
                openingArchive = false
                let pushed = router.push(ArchivedChatsView(session: session, store: archive))
                if !pushed { clearSelection?() }
            }
        }
    }

    private func openPeerChat(_ resolve: @escaping () async throws -> Int?) {
        guard openingSearchTask == nil else { return }
        openingSearchTask = Task {
            defer { openingSearchTask = nil }
            do {
                guard let id = try await resolve() else { return }
                guard !Task.isCancelled, case .ready(let active) = model.phase, active == store.accountId else { return }
                search.remember(id)
                await router.openChat(id, session: session, accountId: store.accountId, seed: store.item(id))
            } catch {
                guard !Task.isCancelled else { return }
                let alert = UIAlertController(
                    title: String(localized: "Search"), message: error.localizedDescription, preferredStyle: .alert)
                alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default))
                present(alert, animated: true)
            }
        }
    }

    private func setSelecting(_ active: Bool, initialRowId: String? = nil) {
        if active { resetSwipeActions() }
        isSelecting = active
        if active {
            if let initialRowId { selectedRowIds = [initialRowId] }
        } else {
            selectedRowIds.removeAll()
        }
        refreshUI()
    }

    private func updateArchiveReveal(offset: CGFloat, dragging: Bool) {
        guard store.archiveHidden, !isSearchActive, !isSelecting, case .archive? = store.rows.first else { return }
        if !archiveRevealed, dragging, offset < -Self.archiveRevealPull {
            DiguesHaptics.impact(.medium)
            archiveRevealed = true
            updateListControllers()
        }
    }

    private func setArchiveHidden(_ hidden: Bool) {
        store.archiveHidden = hidden
        archiveRevealed = false
        refreshUI()
        showArchiveToast(hidden ? .hidden : .pinned)
    }

    private func showArchiveToast(_ kind: ArchiveToast) {
        toastDismissTask?.cancel()
        toastHost?.willMove(toParent: nil)
        toastHost?.view.removeFromSuperview()
        toastHost?.removeFromParent()

        let host = UIHostingController(rootView: ArchiveToastView(toast: kind))
        host.view.backgroundColor = .clear
        host.view.translatesAutoresizingMaskIntoConstraints = false
        host.view.alpha = 0
        addChild(host)
        view.insertSubview(host.view, belowSubview: searchOverlay)
        host.didMove(toParent: self)
        let bottomAnchor =
            showsFloatingBottomBar
            ? host.view.bottomAnchor.constraint(equalTo: searchPillGlass.topAnchor, constant: -8)
            : host.view.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -10)
        NSLayoutConstraint.activate([
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            bottomAnchor,
        ])
        toastHost = host
        UIView.animate(withDuration: 0.22) { host.view.alpha = 1 }

        toastDismissTask = Task { [weak self, weak host] in
            do { try await Task.sleep(for: .seconds(4)) } catch { return }
            guard let host else { return }
            UIView.animate(withDuration: 0.2) {
                host.view.alpha = 0
            } completion: { _ in
                host.willMove(toParent: nil)
                host.view.removeFromSuperview()
                host.removeFromParent()
                if self?.toastHost === host { self?.toastHost = nil }
            }
        }
    }

    private func openSearch() {
        guard !isSearchActive else { return }
        resetSwipeActions()
        isSearchActive = true
        interactionBridge?.isSearching = true
        searchOverlay.isHidden = false
        searchOverlay.activate(search: search, store: store, accentColor: currentAccentColor)
        updateSyncPausedBar()
        updateEditControls()
        UIView.animate(withDuration: 0.22) {
            self.searchOverlay.alpha = 1
        }
    }

    private func closeSearch() {
        guard isSearchActive else { return }
        isSearchActive = false
        interactionBridge?.isSearching = false
        updateSyncPausedBar()
        updateEditControls()
        UIView.animate(withDuration: 0.18) {
            self.searchOverlay.alpha = 0
        } completion: { _ in
            if !self.isSearchActive { self.searchOverlay.isHidden = true }
        }
    }

    private func openSettings() {
        resetSwipeActions()
        let settingsView = SettingsView(
            client: session.client,
            accountId: store.accountId,
            events: session.events,
            chatListStore: store,
            folderStore: folderStore,
            profile: profileBinding,
            isPushed: true)
        router.push(settingsView)
    }

    private func openContacts() {
        resetSwipeActions()
        router.push(ContactsView(session: session, store: contacts, isPushed: true))
    }

    private func presentNewMessage() {
        resetSwipeActions()
        let newMessage = NewMessageView(
            session: session,
            accountId: store.accountId,
            addContact: { [weak self] in
                guard let self else { return }
                dismiss(animated: true) {
                    self.router.push(AddContactView(client: self.session.client, accountId: self.store.accountId))
                }
            },
            open: { [weak self] chatId in
                guard let self else { return }
                dismiss(animated: true) {
                    Task {
                        await self.router.openChat(
                            chatId, session: self.session, accountId: self.store.accountId, seed: self.store.item(chatId))
                    }
                }
            })
        let host = UIHostingController(
            rootView: newMessage.appEnvironment(model, appearance: appearance).environment(\.tabRouter, router))
        present(host, animated: true)
    }

    private func presentFolderEditor(_ folder: ChatFolder) {
        resetSwipeActions()
        let sheet = ChatFolderEditorSheet(folderStore: folderStore, chatListStore: store, editing: folder)
        let host = UIHostingController(
            rootView: sheet.appEnvironment(model, appearance: appearance).environment(\.tabRouter, router))
        present(host, animated: true)
    }

    private func selectedChatIds() -> [Int] {
        let byId = Dictionary(store.rows.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        return selectedRowIds.compactMap { byId[$0]?.chat?.id }
    }

    private func markSelectedRead() {
        let ids = selectedChatIds()
        guard !ids.isEmpty else { return }
        store.markRead(ids)
        setSelecting(false)
    }

    private func archiveSelected() {
        let ids = selectedChatIds()
        guard !ids.isEmpty else { return }
        store.setArchived(ids, true)
        setSelecting(false)
    }

    private func confirmDelete(_ ids: [Int]) {
        guard !ids.isEmpty else { return }
        let title = ids.count > 1 ? String(localized: "Delete \(ids.count) Chats?") : String(localized: "Delete Chat?")
        let alert = UIAlertController(title: title, message: nil, preferredStyle: .actionSheet)
        alert.addAction(
            UIAlertAction(title: String(localized: "Delete"), style: .destructive) { [weak self] _ in
                self?.store.delete(ids)
                self?.setSelecting(false)
            })
        alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        present(alert, animated: true)
    }

    private func confirmBlock(_ item: ChatListItem) {
        let alert = UIAlertController(
            title: String(localized: "Block \(item.name)?"),
            message: String(localized: "You will no longer receive messages from this contact, and the chat will be deleted."),
            preferredStyle: .alert)
        alert.addAction(
            UIAlertAction(title: String(localized: "Block & Delete"), style: .destructive) { [store] _ in
                store.blockChat(item.id)
            })
        alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        present(alert, animated: true)
    }

    private final class ProfileMenuBridge: NSObject, UIContextMenuInteractionDelegate {
        weak var owner: ModernHomeViewController?
        init(owner: ModernHomeViewController) { self.owner = owner }

        func contextMenuInteraction(
            _ interaction: UIContextMenuInteraction,
            configurationForMenuAtLocation location: CGPoint
        ) -> UIContextMenuConfiguration? {
            guard let owner else { return nil }
            return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { _ in owner.profileMenu() }
        }
    }
}
