import Chatmail
import Observation
import SwiftUI
import UIKit

/// Pure UIKit New Design Home screen sharing `ChatFolderPagerController` and `ChatListCollectionController`
/// with Classic so peek menus, folder paging, pinned reordering, swipes, archive reveal, and media thumbnails
/// stay in one engine while chrome uses `DiguesTheme` and `DiguesInterFont`.
final class ModernHomeViewController: UIViewController {
    private struct ThemeRenderKey: Equatable {
        let theme: DiguesTheme
        let userInterfaceStyle: UIUserInterfaceStyle
        let contentSizeCategory: UIContentSizeCategory
    }

    private let session: CoreSession
    private let store: ChatListStore
    private let contacts: ContactsStore
    private let folderStore: ChatFolderStore
    private let model: AppModel
    private let appearance: AppearanceStore
    private let router: TabRouter
    private let profileBinding: Binding<SettingsProfile>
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
    private var topEdgeBottomToTopBar: NSLayoutConstraint!
    private let topBar = UIView()
    private let profileGlass = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
    private let profileAvatarView = UIImageView()
    private let profileInitialsLabel = UILabel()
    private let profileFallbackIcon = UIImageView()
    private let profileUnreadDot = UIView()
    private let profileButton = UIButton(type: .system)
    private let doneGlass = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
    private let doneButton = UIButton(type: .system)
    private let statusLabel = UILabel()
    private let composeGlass = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
    private let composeButton = UIButton(type: .system)
    private let filterBar = ModernFilterBar()

    private let bottomFade = CAGradientLayer()
    private let bottomFadeHost = UIView()
    private let searchPillGlass = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
    private let searchPillButton = UIButton(type: .system)
    private let editBarGlass = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
    private let editReadButton = UIButton(type: .system)
    private let editArchiveButton = UIButton(type: .system)
    private let editDeleteButton = UIButton(type: .system)
    private var syncBarBottomToSearchPill: NSLayoutConstraint?

    private let searchOverlay = ModernSearchOverlayView()
    /// Retained strongly because `UIContextMenuInteraction.delegate` is weak.
    private var profileMenuBridge: ProfileMenuBridge?
    private var isSearchActive = false
    private var isSelecting = false
    private var archiveRevealed = false
    private var selectedRowIds: Set<String> = []
    private var lastAppliedThemeKey: ThemeRenderKey?
    private var lastTopInset: CGFloat = 0
    private var lastBottomInset: CGFloat = 0
    private var silentRevision = 0
    private var lastSilentChats = ""
    private var observationTask: Task<Void, Never>?
    private var eventToken: UUID?
    private var defaultsObserver: NSObjectProtocol?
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
        profile: Binding<SettingsProfile>
    ) {
        self.session = session
        self.store = store
        self.contacts = contacts
        self.folderStore = folderStore
        self.model = model
        self.appearance = appearance
        self.router = router
        self.profileBinding = profile
        self.search = ChatListSearch(client: store.client, accountId: store.accountId)
        self.lastSilentChats = NotificationPreferences.store.string(forKey: NotificationPreferences.silentChatsKey) ?? ""
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    isolated deinit {
        stopObserving()
        toastDismissTask?.cancel()
        openingSearchTask?.cancel()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        DiguesInterFont.registerIfNeeded()
        setupListHost()
        setupTopBar()
        setupBottomBar()
        setupSearchOverlay()
        pagerState.onProgress = { [weak self] progress, _ in
            self?.filterBar.setProgress(progress)
        }
        router.onReselect = { [weak self] in
            self?.handleReselect() ?? false
        }
        registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitPreferredContentSizeCategory.self]) {
            (self: Self, _) in
            self.applyThemeIfNeeded()
            self.refreshData()
        }
        applyThemeIfNeeded()
        refreshData()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        navigationController?.setNavigationBarHidden(true, animated: animated)
        applyThemeIfNeeded()
        refreshData()
        startObserving()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        resetSwipeActions()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        stopObserving()
        resetSwipeActions()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        bottomFade.frame = bottomFadeHost.bounds
        syncListInsetsFromLayout()
    }

    func resetSwipeActions() {
        pagerController?.resetSwipeActions()
        singleController?.resetSwipeActions()
    }

    // MARK: - Setup

    private func setupListHost() {
        listHost.translatesAutoresizingMaskIntoConstraints = false
        listHost.backgroundColor = .clear
        view.addSubview(listHost)
        NSLayoutConstraint.activate([
            listHost.topAnchor.constraint(equalTo: view.topAnchor),
            listHost.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            listHost.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            listHost.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
        ])
    }

    private func setupTopBar() {
        topEdgeEffect.translatesAutoresizingMaskIntoConstraints = false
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

        profileFallbackIcon.translatesAutoresizingMaskIntoConstraints = false
        profileFallbackIcon.contentMode = .scaleAspectFit
        profileFallbackIcon.image = UIImage(
            systemName: "person.fill",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .medium))
        profileFallbackIcon.isHidden = true

        profileButton.translatesAutoresizingMaskIntoConstraints = false
        profileButton.accessibilityLabel = String(localized: "Settings")
        profileButton.addAction(UIAction { [weak self] _ in self?.openSettings() }, for: .touchUpInside)
        let bridge = ProfileMenuBridge(owner: self)
        profileMenuBridge = bridge
        profileButton.addInteraction(UIContextMenuInteraction(delegate: bridge))

        profileGlass.contentView.addSubview(profileInitialsLabel)
        profileGlass.contentView.addSubview(profileFallbackIcon)
        profileGlass.contentView.addSubview(profileAvatarView)
        profileGlass.contentView.addSubview(profileButton)

        profileUnreadDot.translatesAutoresizingMaskIntoConstraints = false
        profileUnreadDot.layer.cornerRadius = 5
        profileUnreadDot.isHidden = true
        profileUnreadDot.isUserInteractionEnabled = false

        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        statusLabel.textAlignment = .center
        statusLabel.text = String(localized: "Chats")

        configureGlass(composeGlass, cornerRadius: 22)
        composeButton.translatesAutoresizingMaskIntoConstraints = false
        composeButton.setImage(
            UIImage(
                systemName: "square.and.pencil",
                withConfiguration: UIImage.SymbolConfiguration(pointSize: 18, weight: .regular)),
            for: .normal)
        composeButton.accessibilityLabel = String(localized: "New Message")
        composeButton.addAction(UIAction { [weak self] _ in self?.presentNewMessage() }, for: .touchUpInside)
        composeGlass.contentView.addSubview(composeButton)

        configureGlass(doneGlass, cornerRadius: 21)
        doneGlass.isHidden = true
        doneButton.translatesAutoresizingMaskIntoConstraints = false
        doneButton.addAction(UIAction { [weak self] _ in self?.setSelecting(false) }, for: .touchUpInside)
        doneGlass.contentView.addSubview(doneButton)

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
            refreshData()
        }
        filterBar.menuProvider = { [weak self] id in
            self?.folderMenu(for: id)
        }

        topBar.addSubview(profileGlass)
        topBar.addSubview(profileUnreadDot)
        topBar.addSubview(doneGlass)
        topBar.addSubview(statusLabel)
        topBar.addSubview(composeGlass)
        view.addSubview(filterBar)

        topEdgeBottomToFilter = topEdgeEffect.bottomAnchor.constraint(
            equalTo: filterBar.bottomAnchor, constant: HeaderEdgeEffectView.overhang)
        topEdgeBottomToTopBar = topEdgeEffect.bottomAnchor.constraint(
            equalTo: topBar.bottomAnchor, constant: HeaderEdgeEffectView.overhang)

        NSLayoutConstraint.activate([
            topEdgeEffect.topAnchor.constraint(equalTo: view.topAnchor),
            topEdgeEffect.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            topEdgeEffect.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            topEdgeBottomToTopBar,

            topBar.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 4),
            topBar.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 16),
            topBar.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -16),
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

            profileFallbackIcon.centerXAnchor.constraint(equalTo: profileGlass.contentView.centerXAnchor),
            profileFallbackIcon.centerYAnchor.constraint(equalTo: profileGlass.contentView.centerYAnchor),

            profileButton.topAnchor.constraint(equalTo: profileGlass.contentView.topAnchor),
            profileButton.bottomAnchor.constraint(equalTo: profileGlass.contentView.bottomAnchor),
            profileButton.leadingAnchor.constraint(equalTo: profileGlass.contentView.leadingAnchor),
            profileButton.trailingAnchor.constraint(equalTo: profileGlass.contentView.trailingAnchor),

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

            filterBar.topAnchor.constraint(equalTo: topBar.bottomAnchor, constant: 12),
            filterBar.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            filterBar.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            filterBar.heightAnchor.constraint(greaterThanOrEqualToConstant: 38),
        ])
    }

    private func setupBottomBar() {
        bottomFadeHost.translatesAutoresizingMaskIntoConstraints = false
        bottomFadeHost.isUserInteractionEnabled = false
        bottomFadeHost.layer.addSublayer(bottomFade)
        view.addSubview(bottomFadeHost)

        configureGlass(searchPillGlass, cornerRadius: 24)
        searchPillButton.contentHorizontalAlignment = .leading
        searchPillButton.translatesAutoresizingMaskIntoConstraints = false
        searchPillButton.accessibilityLabel = String(localized: "Search")
        searchPillButton.addAction(UIAction { [weak self] _ in self?.openSearch() }, for: .touchUpInside)
        searchPillGlass.contentView.addSubview(searchPillButton)

        configureGlass(editBarGlass, cornerRadius: 24)
        editBarGlass.isHidden = true

        editReadButton.addAction(UIAction { [weak self] _ in self?.markReadAction() }, for: .touchUpInside)
        editArchiveButton.addAction(UIAction { [weak self] _ in self?.archiveSelected() }, for: .touchUpInside)
        editDeleteButton.addAction(
            UIAction { [weak self] _ in self?.confirmDelete(self?.selectedChatIds() ?? []) }, for: .touchUpInside)

        let editStack = UIStackView(arrangedSubviews: [editReadButton, editArchiveButton, editDeleteButton])
        editStack.translatesAutoresizingMaskIntoConstraints = false
        editStack.axis = .horizontal
        editStack.distribution = .fillEqually
        editBarGlass.contentView.addSubview(editStack)

        view.addSubview(searchPillGlass)
        view.addSubview(editBarGlass)

        NSLayoutConstraint.activate([
            bottomFadeHost.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            bottomFadeHost.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            bottomFadeHost.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            bottomFadeHost.heightAnchor.constraint(equalToConstant: 112),

            searchPillGlass.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 16),
            searchPillGlass.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -16),
            searchPillGlass.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -8),
            searchPillGlass.heightAnchor.constraint(greaterThanOrEqualToConstant: 48),

            searchPillButton.topAnchor.constraint(equalTo: searchPillGlass.contentView.topAnchor),
            searchPillButton.bottomAnchor.constraint(equalTo: searchPillGlass.contentView.bottomAnchor),
            searchPillButton.leadingAnchor.constraint(equalTo: searchPillGlass.contentView.leadingAnchor),
            searchPillButton.trailingAnchor.constraint(equalTo: searchPillGlass.contentView.trailingAnchor),

            editBarGlass.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 16),
            editBarGlass.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -16),
            editBarGlass.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -8),
            editBarGlass.heightAnchor.constraint(greaterThanOrEqualToConstant: 48),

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
        effect.isInteractive = true
        glass.effect = effect
        glass.translatesAutoresizingMaskIntoConstraints = false
        glass.layer.cornerRadius = cornerRadius
        glass.clipsToBounds = true
    }

    // MARK: - Theme vs Data

    private var currentTheme: DiguesTheme {
        appearance.appTheme(isDark: traitCollection.userInterfaceStyle == .dark)
    }

    private var swiftUIEnvironment: EnvironmentValues {
        var env = EnvironmentValues()
        env.diguesTheme = currentTheme
        return env
    }

    private func applyThemeIfNeeded() {
        let theme = currentTheme
        let key = ThemeRenderKey(
            theme: theme,
            userInterfaceStyle: traitCollection.userInterfaceStyle,
            contentSizeCategory: traitCollection.preferredContentSizeCategory)
        guard key != lastAppliedThemeKey else { return }
        lastAppliedThemeKey = key

        let background = UIColor(theme.chatList.background)
        let primary = UIColor(theme.chatList.titleText)
        let secondary = UIColor(theme.chatList.previewText)
        let glassTint = UIColor(theme.list.blockCardBackground).withAlphaComponent(theme.isDark ? 0.55 : 0.65)

        view.backgroundColor = background
        topEdgeEffect.backgroundColor = background
        let resolvedBg = background.resolvedColor(with: traitCollection)
        bottomFade.colors = [resolvedBg.withAlphaComponent(0).cgColor, resolvedBg.cgColor]
        bottomFade.locations = [0, 0.72]

        for glass in [profileGlass, doneGlass, composeGlass, searchPillGlass, editBarGlass] {
            let effect = UIGlassEffect(style: .regular)
            effect.tintColor = glassTint
            effect.isInteractive = true
            glass.effect = effect
        }

        profileInitialsLabel.textColor = primary
        profileInitialsLabel.font = DiguesInterFont.uiFont(size: 13.5, weight: .semibold)
        profileFallbackIcon.tintColor = primary
        profileUnreadDot.backgroundColor = UIColor(theme.accentFill)
        statusLabel.font = DiguesInterFont.uiFont(size: 17, weight: .semibold)
        statusLabel.textColor = primary
        composeButton.tintColor = primary

        var doneConfig = UIButton.Configuration.plain()
        doneConfig.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 14, bottom: 0, trailing: 14)
        doneConfig.baseForegroundColor = primary
        doneConfig.attributedTitle = AttributedString(
            String(localized: "Done"),
            attributes: AttributeContainer([.font: DiguesInterFont.uiFont(size: 15, weight: .semibold)]))
        doneButton.configuration = doneConfig

        var searchConfig = UIButton.Configuration.plain()
        searchConfig.image = UIImage(
            systemName: "magnifyingglass",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .medium))
        searchConfig.imagePadding = 9
        searchConfig.baseForegroundColor = secondary
        searchConfig.contentInsets = NSDirectionalEdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16)
        searchConfig.attributedTitle = AttributedString(
            String(localized: "Search"),
            attributes: AttributeContainer([
                .font: DiguesInterFont.uiFont(
                    size: DiguesTypography.scaled(16, compatibleWith: traitCollection), weight: .regular)
            ]))
        searchPillButton.configuration = searchConfig

        updateEditButtonTitles(theme: theme)
        filterBar.applyTheme(theme)
        searchOverlay.applyTheme(theme)
        updateListControllers()
    }

    private func updateEditButtonTitles(theme: DiguesTheme) {
        let primary = UIColor(theme.chatList.titleText)
        let font = DiguesInterFont.uiFont(
            size: DiguesTypography.scaled(14.5, compatibleWith: traitCollection), weight: .medium)
        let readTitle = selectedRowIds.isEmpty ? String(localized: "Read All") : String(localized: "Read")
        for (button, title, color) in [
            (editReadButton, readTitle, primary),
            (editArchiveButton, String(localized: "Archive"), primary),
            (editDeleteButton, String(localized: "Delete"), UIColor.systemRed),
        ] {
            var config = button.configuration ?? UIButton.Configuration.plain()
            config.baseForegroundColor = color
            config.attributedTitle = AttributedString(title, attributes: AttributeContainer([.font: font]))
            button.configuration = config
        }
    }

    // MARK: - Leak-Free Observation

    private func startObserving() {
        if eventToken == nil {
            eventToken = session.events.register { [weak self] event in
                self?.searchOverlay.handle(event)
            }
        }
        if defaultsObserver == nil {
            defaultsObserver = NotificationCenter.default.addObserver(
                forName: UserDefaults.didChangeNotification,
                object: NotificationPreferences.store,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    let current =
                        NotificationPreferences.store.string(forKey: NotificationPreferences.silentChatsKey) ?? ""
                    guard current != self.lastSilentChats else { return }
                    self.lastSilentChats = current
                    self.silentRevision += 1
                    self.refreshData()
                }
            }
        }
        guard observationTask == nil else { return }
        observationTask = Task { [weak self] in
            while !Task.isCancelled {
                guard await Self.nextObservedChange(owner: self), !Task.isCancelled else { break }
                guard let self else { break }
                self.handleObservedChange()
            }
        }
    }

    private func stopObserving() {
        observationTask?.cancel()
        observationTask = nil
        if let token = eventToken {
            session.events.unregister(token)
            eventToken = nil
        }
        if let observer = defaultsObserver {
            NotificationCenter.default.removeObserver(observer)
            defaultsObserver = nil
        }
    }

    private static func nextObservedChange(owner: ModernHomeViewController?) async -> Bool {
        guard let owner else { return false }
        let box = ObservationContinuationBox()
        let store = owner.store
        let folderStore = owner.folderStore
        let pagerState = owner.pagerState
        let model = owner.model
        let appearance = owner.appearance
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                box.set(continuation)
                withObservationTracking {
                    _ = store.rows
                    _ = store.archivedChats
                    _ = store.archivedTop
                    _ = store.mediaPreviews
                    _ = store.connection
                    _ = store.isLoaded
                    _ = store.error
                    _ = store.archiveHidden
                    _ = folderStore.folders
                    _ = folderStore.tabOrder
                    _ = folderStore.showFolderTags
                    _ = pagerState.selectedTab
                    _ = model.profiles.profiles
                    _ = model.chatToOpen
                    _ = appearance.settings
                    _ = SyncPause.shared.isOn
                } onChange: {
                    Task { @MainActor in box.resume(true) }
                }
            }
        } onCancel: {
            Task { @MainActor in box.resume(false) }
        }
    }

    private func handleObservedChange() {
        if model.chatToOpen != nil, isSelecting {
            setSelecting(false)
            return
        }
        applyThemeIfNeeded()
        refreshData()
    }

    private func refreshData() {
        updateProfileBadge()
        updateStatusHeader()
        updateFilterBar()
        updateListControllers()
        updateEmptyState()
        updateSyncPausedBar()
        updateEditControls()
        syncListInsetsFromLayout()
    }

    // MARK: - UI Updates

    private func updateProfileBadge() {
        let active = model.profiles.profiles.first { $0.id == store.accountId }
        if let path = active?.avatarPath, let image = UIImage.downsampled(contentsOfFile: path, maxPixelSize: 120) {
            profileAvatarView.image = image
            profileAvatarView.isHidden = false
            profileInitialsLabel.isHidden = true
            profileFallbackIcon.isHidden = true
        } else {
            profileAvatarView.image = nil
            profileAvatarView.isHidden = true
            let name = active?.name ?? profileBinding.wrappedValue.name
            let initials = DiguesAvatarPalette.initials(for: name)
            if initials.isEmpty {
                profileInitialsLabel.isHidden = true
                profileFallbackIcon.isHidden = false
            } else {
                profileInitialsLabel.text = initials
                profileInitialsLabel.isHidden = false
                profileFallbackIcon.isHidden = true
            }
        }
        let otherUnread = model.profiles.unread(outside: store.accountId)
        profileUnreadDot.backgroundColor = UIColor(currentTheme.accentFill)
        profileUnreadDot.isHidden = otherUnread == 0 || isSelecting
    }

    private func updateStatusHeader() {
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
        let hasFilterBar = folderStore.hasFolders
        filterBar.isHidden = !hasFilterBar
        topEdgeBottomToFilter.isActive = hasFilterBar
        topEdgeBottomToTopBar.isActive = !hasFilterBar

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

    private func computedInsets() -> (top: CGFloat, bottom: CGFloat) {
        let safeTop = view.safeAreaInsets.top
        let safeBottom = view.safeAreaInsets.bottom
        let topAnchorFrame = folderStore.hasFolders ? filterBar.frame : topBar.frame
        let topInset: CGFloat =
            topAnchorFrame.height > 0
            ? max(56, topAnchorFrame.maxY - safeTop + 8)
            : (folderStore.hasFolders ? 106 : 56)
        let barFrame = isSelecting ? editBarGlass.frame : searchPillGlass.frame
        let baseBottom: CGFloat =
            barFrame.height > 0
            ? max(64, view.bounds.height - barFrame.minY - safeBottom + 8)
            : 72
        let syncExtra: CGFloat =
            (SyncPause.shared.isOn && !isSelecting && !isSearchActive)
            ? max(60, (syncBarHost?.view.frame.height ?? 60) + 8)
            : 0
        return (topInset, baseBottom + syncExtra)
    }

    private func syncListInsetsFromLayout() {
        let insets = computedInsets()
        guard abs(insets.top - lastTopInset) >= 0.5 || abs(insets.bottom - lastBottomInset) >= 0.5 else { return }
        lastTopInset = insets.top
        lastBottomInset = insets.bottom
        updateListControllers()
    }

    private func updateListControllers() {
        let hasFolders = folderStore.hasFolders
        let insets = computedInsets()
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
                addChild(pager)
                pager.view.frame = listHost.bounds
                pager.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
                listHost.addSubview(pager.view)
                pager.didMove(toParent: self)
                pagerController = pager
            }
            pager.topContentInset = insets.top
            pager.bottomContentInset = insets.bottom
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
                silentRevision: silentRevision,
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
                single.fillsHeaderAbovePinned = false
                addChild(single)
                single.view.frame = listHost.bounds
                single.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
                listHost.addSubview(single.view)
                single.didMove(toParent: self)
                singleController = single
            }
            single.topContentInset = insets.top
            single.bottomContentInset = insets.bottom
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
                mediaPreviewProvider: mediaProvider,
                silentRevision: silentRevision
            )
            single.setEditing(isSelecting, selection: selectedRowIds)
        }
    }

    private func updateEmptyState() {
        let baseRows = archiveCollapsed ? store.rows.filter { $0.chat != nil } : store.rows
        let showError = !store.isLoaded && store.error != nil
        let showEmpty = store.isLoaded && baseRows.isEmpty && (!folderStore.hasFolders || pagerState.selectedTab == .allChats)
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
                host.view.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
                host.view.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            ])
            emptyStateHost = host
        }
    }

    private func updateSyncPausedBar() {
        let show = SyncPause.shared.isOn && !isSelecting && !isSearchActive
        guard show else {
            syncBarHost?.view.isHidden = true
            return
        }
        if let host = syncBarHost {
            host.view.isHidden = false
            return
        }
        let host = UIHostingController(rootView: AnyView(SyncPausedBar().appEnvironment(model, appearance: appearance)))
        host.view.backgroundColor = .clear
        host.view.translatesAutoresizingMaskIntoConstraints = false
        addChild(host)
        view.insertSubview(host.view, belowSubview: searchOverlay)
        host.didMove(toParent: self)
        let toSearch = host.view.bottomAnchor.constraint(equalTo: searchPillGlass.topAnchor, constant: -8)
        syncBarBottomToSearchPill = toSearch
        NSLayoutConstraint.activate([
            host.view.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            toSearch,
        ])
        syncBarHost = host
    }

    private func updateEditControls() {
        if isSelecting {
            profileGlass.isHidden = true
            profileUnreadDot.isHidden = true
            doneGlass.isHidden = false
            composeGlass.isHidden = true
        } else {
            doneGlass.isHidden = true
            profileGlass.isHidden = false
            profileUnreadDot.isHidden = model.profiles.unread(outside: store.accountId) == 0
            composeGlass.isHidden = false
        }
        updateSyncPausedBar()

        searchPillGlass.isHidden = isSelecting
        editBarGlass.isHidden = !isSelecting

        filterBar.alpha = isSelecting ? 0.45 : 1
        filterBar.isUserInteractionEnabled = !isSelecting

        let hasSelection = !selectedRowIds.isEmpty
        editReadButton.isEnabled = hasSelection || store.unread > 0
        editArchiveButton.isEnabled = hasSelection
        editDeleteButton.isEnabled = hasSelection
        updateEditButtonTitles(theme: currentTheme)
        updateStatusHeader()
    }

    // MARK: - Reselect

    private func handleReselect() -> Bool {
        if isSearchActive {
            closeSearch()
            return true
        }
        if isSelecting {
            setSelecting(false)
            return true
        }
        let offset = pagerController?.activeScrollOffset ?? singleController?.currentScrollOffset ?? 0
        let tabs = folderStore.hasFolders ? folderStore.orderedTabs : [.allChats]
        switch ChatListReselect.action(
            isSettling: false,
            scrollOffset: offset,
            searchBandHeight: 0,
            selectedTab: pagerState.selectedTab,
            tabs: tabs
        ) {
        case .ignore:
            return true
        case .selectFirstFolder(let first):
            pagerState.select(first, tabs: tabs)
            refreshData()
            return true
        case .scrollToTop:
            scrollActiveListToTop()
            return true
        }
    }

    private func scrollActiveListToTop() {
        var queue: [UIView] = [listHost]
        while !queue.isEmpty {
            let current = queue.removeFirst()
            if let collectionView = current as? UICollectionView,
                collectionView.window != nil,
                view.bounds.contains(collectionView.convert(CGPoint(x: collectionView.bounds.midX, y: 20), to: view))
            {
                let top = -collectionView.adjustedContentInset.top
                if collectionView.contentOffset.y > top {
                    collectionView.setContentOffset(CGPoint(x: collectionView.contentOffset.x, y: top), animated: true)
                }
                return
            }
            queue.append(contentsOf: current.subviews)
        }
    }

    // MARK: - Row Actions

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
                            tint: theme.chatList.swipeDelete,
                            isDestructive: true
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
                    DiguesHaptics.success()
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
                let notificationMenu: [UIMenuElement]
                if !item.isSelfTalk && !item.isDeviceTalk {
                    let silent = NotificationPreferences.isSilent(accountId: store.accountId, chatId: item.id)
                    var sections: [UIMenuElement] = []
                    if item.isMuted {
                        sections.append(
                            UIAction(title: String(localized: "Unmute"), image: UIImage(systemName: "bell")) { _ in
                                store.setMuted(item, seconds: 0)
                            })
                    } else {
                        let soundAction =
                            silent
                            ? UIAction(
                                title: String(localized: "Turn Sound On"), image: UIImage(systemName: "speaker.wave.2")
                            ) { _ in
                                NotificationPreferences.setSilent(false, accountId: store.accountId, chatId: item.id)
                            }
                            : UIAction(
                                title: String(localized: "Turn Sound Off"), image: UIImage(systemName: "speaker.slash")
                            ) { _ in
                                NotificationPreferences.setSilent(true, accountId: store.accountId, chatId: item.id)
                            }
                        sections.append(UIMenu(options: .displayInline, children: [soundAction]))
                    }
                    let durations = UIMenu(
                        options: .displayInline,
                        children: [
                            UIAction(title: String(localized: "Mute for 1 Hour"), image: UIImage(systemName: "clock")) { _ in
                                store.setMuted(item, seconds: 3600)
                            },
                            UIAction(title: String(localized: "Mute for 8 Hours"), image: UIImage(systemName: "moon")) { _ in
                                store.setMuted(item, seconds: 8 * 3600)
                            },
                            UIAction(title: String(localized: "Mute for 2 Days"), image: UIImage(systemName: "calendar")) { _ in
                                store.setMuted(item, seconds: 2 * 86400)
                            },
                            UIAction(title: String(localized: "Mute Forever"), image: UIImage(systemName: "bell.slash")) { _ in
                                store.setMuted(item, seconds: nil)
                            },
                        ])
                    sections.append(durations)
                    let menuIcon = item.isMuted ? "bell.slash" : (silent ? "speaker.slash" : "bell")
                    notificationMenu = [
                        UIMenu(
                            title: String(localized: "Notifications"),
                            image: UIImage(systemName: menuIcon),
                            children: sections)
                    ]
                } else {
                    notificationMenu = []
                }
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
                    ] + notificationMenu + [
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
        refreshData()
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
        refreshData()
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
        NSLayoutConstraint.activate([
            host.view.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            host.view.bottomAnchor.constraint(equalTo: searchPillGlass.topAnchor, constant: -8),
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
        DiguesHaptics.tap()
        resetSwipeActions()
        isSearchActive = true
        searchOverlay.isHidden = false
        searchOverlay.activate(search: search, store: store, theme: currentTheme)
        updateSyncPausedBar()
        updateEditControls()
        UIView.animate(withDuration: 0.22) {
            self.searchOverlay.alpha = 1
        }
    }

    private func closeSearch() {
        guard isSearchActive else { return }
        isSearchActive = false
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
        DiguesHaptics.impact(.light)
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

    private func markReadAction() {
        if selectedRowIds.isEmpty {
            store.markAllRead()
        } else {
            let ids = selectedChatIds()
            guard !ids.isEmpty else { return }
            store.markRead(ids)
        }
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
        let title: String
        if ids.count == 1, let chat = store.rows.lazy.compactMap(\.chat).first(where: { $0.id == ids[0] }) {
            title = String(localized: "Delete the chat with \(chat.name)?")
        } else {
            title = String(localized: "Delete \(ids.count) chats?")
        }
        let message =
            ids.count > 1
            ? String(
                localized:
                    "These chats and their messages will be deleted from this device, your other devices and the server. This can't be undone."
            )
            : String(
                localized:
                    "The chat and its messages will be deleted from this device, your other devices and the server. This can't be undone."
            )
        let actionTitle =
            ids.count > 1 ? String(localized: "Delete \(ids.count) Chats") : String(localized: "Delete Chat")
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(
            UIAlertAction(title: actionTitle, style: .destructive) { [weak self] _ in
                DiguesHaptics.warning()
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
            UIAlertAction(title: String(localized: "Block and Delete"), style: .destructive) { [store] _ in
                store.blockChat(item.id)
            })
        alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        present(alert, animated: true)
    }

    @MainActor
    private final class ObservationContinuationBox {
        private var continuation: CheckedContinuation<Bool, Never>?

        func set(_ continuation: CheckedContinuation<Bool, Never>) {
            self.continuation = continuation
        }

        func resume(_ value: Bool) {
            guard let continuation else { return }
            self.continuation = nil
            continuation.resume(returning: value)
        }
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
