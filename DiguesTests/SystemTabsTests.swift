import Chatmail
import SwiftUI
import Testing

@testable import Digues

@MainActor
struct SystemTabsTests {
    @Test(.timeLimit(.minutes(1))) func pushedDetailObservesChangesToItsChatAppearance() async throws {
        let suite = "DiguesUITests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let photos = FileManager.default.temporaryDirectory.appending(path: suite)
        defer { try? FileManager.default.removeItem(at: photos) }
        let appearance = AppearanceStore(defaults: defaults, photoDirectory: photos)
        appearance.settings.mode = .light
        let router = TabRouter(model: AppModel(), appearance: appearance)
        let chats = UINavigationController(rootViewController: router.host(Text("Chats")))
        let stack = TabNavigationController(
            contacts: UINavigationController(), chats: chats, settings: UINavigationController(),
            emptyDetail: UIViewController())
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = stack
        window.isHidden = false
        defer { window.isHidden = true }
        window.layoutIfNeeded()

        let chat = AppearanceSettings.chatKey(accountId: 1, chatId: 12)
        let (updates, continuation) = AsyncStream.makeStream(of: DiguesTheme.self)
        defer { continuation.finish() }
        var iterator = updates.makeAsyncIterator()
        let probe = AppearanceProbe { store, theme in
            #expect(store === appearance)
            continuation.yield(theme)
        }
        await KeyWindowTestLock.withLock {
            router.push(probe.appearanceTheme(chat: chat))
        }
        window.layoutIfNeeded()
        let appBefore = appearance.appTheme(isDark: false)
        let first = await iterator.next()
        #expect(first == appearance.theme(isDark: false, chat: chat))

        appearance.updateChat(chat) { $0.wallpaper = .preset("ocean-mist") }
        let changed = await iterator.next()
        #expect(changed == appearance.theme(isDark: false, chat: chat))
        #expect(changed != first)
        #expect(appearance.appTheme(isDark: false) == appBefore)
    }

    @Test func pushRequiresTheOriginToStillBeVisible() async {
        await KeyWindowTestLock.withLock {
            let model = AppModel()
            let appearance = AppearanceStore()
            let rootRouter = TabRouter(model: model, appearance: appearance)
            let chats = UINavigationController(rootViewController: rootRouter.host(Text("Chats")))
            let contacts = UINavigationController(rootViewController: UIViewController())
            let stack = TabNavigationController(
                contacts: contacts, chats: chats, settings: UINavigationController(), emptyDetail: UIViewController())
            let shell = stack.topViewController

            #expect(stack.tabs.selectedViewController === chats)
            rootRouter.push(Text("Chat"))
            #expect(stack.viewControllers.count == 2)
            #expect(stack.topViewController !== shell)
            rootRouter.push(Text("Duplicate"))
            #expect(stack.viewControllers.count == 2)

            // An info preload may finish after its chat was popped.
            let chatRouter = TabRouter(model: model, appearance: appearance)
            stack.pushViewController(chatRouter.host(Text("Another chat")), animated: false)
            stack.popToRootViewController(animated: false)
            chatRouter.push(Text("Late profile"))
            #expect(stack.topViewController === shell)

            stack.tabs.selectedViewController = contacts
            rootRouter.push(Text("Inactive tab"))
            #expect(stack.topViewController === shell)
        }
    }

    @Test func badgeAndIncomingLinkKeepTheOtherTabStack() async throws {
        try await KeyWindowTestLock.withLock {
            let model = AppModel()
            let appearance = AppearanceStore()
            let chatRouter = TabRouter(model: model, appearance: appearance)
            let settingsRouter = TabRouter(model: model, appearance: appearance)
            let chats = UINavigationController(rootViewController: chatRouter.host(Text("Chats")))
            let settings = UINavigationController(rootViewController: settingsRouter.host(Text("Settings")))
            let stack = TabNavigationController(
                contacts: UINavigationController(), chats: chats, settings: settings, emptyDetail: UIViewController())
            stack.tabs.selectedViewController = settings
            settingsRouter.push(Text("Advanced"))
            let advanced = try #require(stack.topViewController)

            stack.showUnreadCount(12, background: .systemPink, text: .black)
            #expect(chats.tabBarItem.badgeValue == "12")
            #expect(chats.tabBarItem.badgeColor == .systemPink)
            #expect(settings.tabBarItem.badgeValue == nil)
            stack.showUnreadCount(0, otherProfiles: 3, background: .systemPink, text: .black)
            #expect(chats.tabBarItem.badgeValue == nil)
            #expect(settings.tabBarItem.badgeValue == "3")
            #expect(settings.tabBarItem.badgeColor == .systemPink)
            stack.showUnreadCount(0, background: .systemPink, text: .black)
            #expect(settings.tabBarItem.badgeValue == nil)

            chatRouter.openFromTabRoot(Text("Linked chat"))
            #expect(stack.tabs.selectedViewController === chats)
            #expect(stack.viewControllers.count == 2)
            #expect(stack.topViewController !== advanced)
            stack.popToRootViewController(animated: false)
            stack.tabs.selectedViewController = settings
            stack.tabBarController(stack.tabs, didSelect: settings)
            #expect(stack.topViewController === advanced)
        }
    }

    @Test func splitKeepsOpenScreensAcrossWidthChanges() async throws {
        try await KeyWindowTestLock.withLock {
            let model = AppModel()
            let appearance = AppearanceStore()
            let chatRouter = TabRouter(model: model, appearance: appearance)
            let settingsRouter = TabRouter(model: model, appearance: appearance)
            let chats = UINavigationController(rootViewController: chatRouter.host(Text("Chats")))
            let settings = UINavigationController(rootViewController: settingsRouter.host(Text("Settings")))
            let stack = TabNavigationController(
                contacts: UINavigationController(), chats: chats, settings: settings, emptyDetail: UIViewController())
            let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
            let window = UIWindow(windowScene: scene)
            window.rootViewController = stack
            window.isHidden = false
            defer { window.isHidden = true }
            @MainActor func setRegular(_ regular: Bool) {
                window.traitOverrides.horizontalSizeClass = regular ? .regular : .compact
                window.traitOverrides.verticalSizeClass = regular ? .regular : .compact
                window.layoutIfNeeded()
            }
            setRegular(false)

            // A link leaves Settings with a page open, then the window widens.
            stack.tabs.selectedViewController = settings
            let advanced = UIViewController()
            stack.pushViewController(advanced, animated: false)
            chatRouter.openFromTabRoot(Text("Linked chat"))
            let chat = try #require(stack.topViewController)
            setRegular(true)
            #expect(stack.isSplit)
            #expect(stack.viewControllers.count == 1)
            let pane = try #require(chat.navigationController)
            #expect(pane !== stack)

            // Back on Settings, its page comes back in the pane, not over both columns.
            stack.tabs.selectedViewController = settings
            stack.tabBarController(stack.tabs, didSelect: settings)
            #expect(stack.viewControllers.count == 1)
            #expect(advanced.navigationController === pane)

            setRegular(false)
            #expect(!stack.isSplit)
            #expect(stack.topViewController === advanced)
        }
    }

    @Test func splittingAnUnfocusedScreenKeepsTheKeyboardDown() throws {
        let model = AppModel()
        let appearance = AppearanceStore()
        let chatRouter = TabRouter(model: model, appearance: appearance)
        let chats = UINavigationController(rootViewController: chatRouter.host(Text("Chats")))
        let stack = TabNavigationController(
            contacts: UINavigationController(), chats: chats, settings: UINavigationController(), emptyDetail: UIViewController())
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = stack
        window.isHidden = false
        defer { window.isHidden = true }
        func setRegular(_ regular: Bool) {
            window.traitOverrides.horizontalSizeClass = regular ? .regular : .compact
            window.traitOverrides.verticalSizeClass = regular ? .regular : .compact
            window.layoutIfNeeded()
        }
        setRegular(false)

        let chat = UIViewController()
        let field = UITextView(frame: CGRect(x: 0, y: 0, width: 200, height: 40))
        chat.view.addSubview(field)
        stack.pushViewController(chat, animated: false)
        window.layoutIfNeeded()

        // A chat whose field has no focus moves to the pane and back without bringing up the keyboard.
        // Keeping it when the field had it needs a real fold: this window never shows the pane's screen.
        setRegular(true)
        #expect(stack.isSplit)
        #expect(chat.navigationController !== stack)
        #expect(!field.isFirstResponder)
        setRegular(false)
        #expect(stack.topViewController === chat)
        #expect(!field.isFirstResponder)
    }

    @Test func poppingAScreenDismissesItsFirstResponder() async throws {
        let model = AppModel()
        let appearance = AppearanceStore()
        let chatRouter = TabRouter(model: model, appearance: appearance)
        let chats = UINavigationController(rootViewController: chatRouter.host(Text("Chats")))
        let stack = TabNavigationController(
            contacts: UINavigationController(), chats: chats, settings: UINavigationController(),
            emptyDetail: UIViewController())
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = stack
        defer { window.isHidden = true }

        let coordinator: (any UIViewControllerTransitionCoordinator)? = await KeyWindowTestLock.withLock {
            let previous = scene.keyWindow
            window.makeKeyAndVisible()
            defer { previous?.makeKey() }
            window.layoutIfNeeded()

            let chat = UIViewController()
            let field = UITextView(frame: CGRect(x: 0, y: 0, width: 200, height: 40))
            chat.view.addSubview(field)
            stack.pushViewController(chat, animated: false)
            window.layoutIfNeeded()
            await Task.yield()

            #expect(field.becomeFirstResponder())
            #expect(field.isFirstResponder)

            _ = stack.popViewController(animated: true)
            window.layoutIfNeeded()
            #expect(!field.isFirstResponder)
            return stack.transitionCoordinator
        }
        if let coordinator {
            await withCheckedContinuation { continuation in
                coordinator.animate(alongsideTransition: nil) { _ in continuation.resume() }
            }
        }
    }

    @Test func resetSwipeActionsClearsSwipedRowAndKeepsItem() throws {
        let controller = ChatListCollectionController()
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = controller
        window.isHidden = false
        defer { window.isHidden = true }
        window.layoutIfNeeded()

        controller.resetSwipeActions()
        #expect(!controller.hasSwipedRow)

        controller.update(
            rows: [.archive(unread: 0, names: ["Alex"])],
            showsSearchBand: false,
            archiveHidden: false,
            theme: .classic
        )
        window.layoutIfNeeded()

        let collectionView = try #require(controller.view as? UICollectionView)
        let cell = try #require(collectionView.visibleCells.first as? UICollectionViewListCell)
        var state = UICellConfigurationState(traitCollection: window.traitCollection)
        state.isSwiped = true
        cell.configurationUpdateHandler?(cell, state)
        try #require(controller.hasSwipedRow)

        controller.resetSwipeActions()
        #expect(!controller.hasSwipedRow)
        #expect(collectionView.numberOfItems(inSection: 0) == 1)
    }

    @Test func enteringEditModeResetsSwipedRowBeforeEditing() throws {
        let controller = ChatListCollectionController()
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = controller
        window.isHidden = false
        defer { window.isHidden = true }
        window.layoutIfNeeded()

        controller.update(
            rows: [.archive(unread: 0, names: ["Alex"])],
            showsSearchBand: false,
            archiveHidden: false,
            theme: .classic
        )
        window.layoutIfNeeded()

        let collectionView = try #require(controller.view as? UICollectionView)
        let cell = try #require(collectionView.visibleCells.first as? UICollectionViewListCell)
        var state = UICellConfigurationState(traitCollection: window.traitCollection)
        state.isSwiped = true
        cell.configurationUpdateHandler?(cell, state)
        try #require(controller.hasSwipedRow)

        controller.setEditing(true, selection: [])
        #expect(!controller.hasSwipedRow)
        #expect(collectionView.isEditing)
    }

    @Test func hidesTabBarStaysHiddenAcrossOpenLinkedChat() async throws {
        await KeyWindowTestLock.withLock {
            let model = AppModel()
            let appearance = AppearanceStore()
            let chatRouter = TabRouter(model: model, appearance: appearance)
            let chats = UINavigationController(rootViewController: chatRouter.host(Text("Chats")))
            let stack = TabNavigationController(
                contacts: UINavigationController(), chats: chats, settings: UINavigationController(),
                emptyDetail: UIViewController(), hidesTabBar: true)
            #expect(stack.tabs.isTabBarHidden)
            stack.setRootModeHidden(false, animated: false)
            #expect(stack.tabs.isTabBarHidden)
            chatRouter.openFromTabRoot(Text("Linked chat"))
            #expect(stack.tabs.isTabBarHidden)
        }
    }

    @Test func modernFilterBarRetainsMenuDelegates() {
        let bar = ModernFilterBar()
        var invokedPill: String?
        bar.menuProvider = { id in
            invokedPill = id
            return UIMenu(children: [])
        }
        bar.update(
            pills: [
                ModernFilterBar.Pill(id: "all", title: "All", hasMenu: false),
                ModernFilterBar.Pill(id: "work", title: "Work", hasMenu: true),
            ],
            selectedId: "all")
        #expect(bar.menuBridges.count == 1)
        let config = bar.menuBridges[0].contextMenuInteraction(
            UIContextMenuInteraction(delegate: bar.menuBridges[0]),
            configurationForMenuAtLocation: .zero)
        #expect(config != nil)
        #expect(invokedPill == "work")
    }

    @Test func modernFilterBarKeepsStableFramesFadesBackingsAndTracksMidSwipeUpdates() {
        let bar = ModernFilterBar(frame: CGRect(x: 0, y: 0, width: 390, height: 38))
        bar.tracksPagerProgress = true
        let initialPills = [
            ModernFilterBar.Pill(id: "all", title: "All", hasMenu: false),
            ModernFilterBar.Pill(id: "family", title: "Família", dotColor: .systemRed, hasMenu: true),
            ModernFilterBar.Pill(id: "other", title: "Altres", hasMenu: true),
        ]
        bar.update(pills: initialPills, selectedId: "all")
        bar.layoutIfNeeded()

        let baselineFrames = bar.pillFramesForTesting
        #expect(baselineFrames.count == 3)
        #expect(baselineFrames[0].width < baselineFrames[1].width)
        #expect(bar.inactiveBackingAlphasForTesting == [0, 1, 1])

        for progress in [CGFloat(0), 0.49, 0.51, 1.0] {
            bar.setProgress(progress)
            bar.layoutIfNeeded()
            #expect(bar.pillFramesForTesting == baselineFrames)
        }

        bar.setProgress(0.5)
        bar.layoutIfNeeded()
        #expect(abs(bar.inactiveBackingAlphasForTesting[0] - 0.5) < 0.001)
        #expect(abs(bar.inactiveBackingAlphasForTesting[1] - 0.5) < 0.001)
        #expect(bar.inactiveBackingAlphasForTesting[2] == 1)

        var updatedPills = initialPills
        updatedPills[1].unreadCount = 3
        bar.update(pills: updatedPills, selectedId: "all")
        bar.layoutIfNeeded()

        let updatedFrames = bar.pillFramesForTesting
        let expectedMidX = (updatedFrames[0].minX + updatedFrames[1].minX) * 0.5
        let expectedWidth = (updatedFrames[0].width + updatedFrames[1].width) * 0.5
        #expect(abs(bar.activeLensFrameForTesting.minX - expectedMidX) < 0.5)
        #expect(abs(bar.activeLensFrameForTesting.width - expectedWidth) < 0.5)
    }

    @Test func modernFilterBarRendersUnreadBadgesWithActiveAndMutedColors() {
        let bar = ModernFilterBar(frame: CGRect(x: 0, y: 0, width: 390, height: 38))
        let theme = DiguesTheme.classic
        bar.applyTheme(theme)
        bar.update(
            pills: [
                ModernFilterBar.Pill(id: "all", title: "All", unreadCount: 0, hasMenu: false),
                ModernFilterBar.Pill(
                    id: "active", title: "Família", unreadCount: 3, hasUnmutedUnread: true, dotColor: .systemRed,
                    hasMenu: true),
                ModernFilterBar.Pill(
                    id: "muted", title: "Altres", unreadCount: 1200, hasUnmutedUnread: false, hasMenu: true),
            ],
            selectedId: "all")

        let badges = bar.pillBadgesForTesting
        #expect(badges.count == 3)
        #expect(badges[0].isHidden)
        #expect(badges[0].text == nil)

        #expect(!badges[1].isHidden)
        #expect(badges[1].text == "3")
        #expect(
            badges[1].backgroundColor
                == UIColor(theme.chatList.unreadBadgeActiveBackground)
                .resolvedColor(with: bar.traitCollection))

        #expect(!badges[2].isHidden)
        #expect(badges[2].text == "999+")
        #expect(
            badges[2].backgroundColor
                == UIColor(theme.chatList.unreadBadgeMutedBackground)
                .resolvedColor(with: bar.traitCollection))
    }

    @Test func chatFolderPagerStateSyncSelectionDoesNotSnapValidTab() {
        let state = ChatFolderPagerState()
        let folderId = UUID()
        let tabs: [ChatFolderTabId] = [.allChats, .folder(folderId)]
        var published: [CGFloat] = []
        state.onProgress = { value, _ in published.append(value) }

        state.syncSelection(tabs: tabs)
        #expect(published.isEmpty)

        state.selectedTab = .folder(folderId)
        state.syncSelection(tabs: [.allChats])
        #expect(state.selectedTab == .allChats)
        #expect(published == [0])
    }

    @Test func modernChatRowCellAccessibilityAndGroupAvatarColor() throws {
        let data = Data(
            """
            {"id":42,"name":"Team","color":"#ff0000","chatType":"Group","summaryText1":"Ada","summaryText2":"Hello",
             "summaryStatus":0,"freshMessageCounter":3,"lastUpdated":0,"isGroup":true,"isDeviceTalk":false,
             "isSelfTalk":false,"isArchived":false,"isPinned":true,"isMuted":false,"isContactRequest":false}
            """.utf8)
        let item = try JSONDecoder().decode(ChatListItem.self, from: data)
        let model = ModernChatRowCell.makeModel(
            for: .chat(item), accountId: nil, selfName: nil, mediaPreview: nil)
        #expect(model.avatarColor == nil)
        let cell = ModernChatRowCell(frame: CGRect(x: 0, y: 0, width: 390, height: 82))
        cell.configure(model, theme: .classic)
        let label = try #require(cell.accessibilityLabel)
        #expect(cell.isAccessibilityElement)
        #expect(label.contains("Team"))
        #expect(label.contains("Pinned"))
        #expect(label.contains("3 unread messages"))
    }
}

private struct AppearanceProbe: View {
    @Environment(AppearanceStore.self) private var store
    @Environment(\.diguesTheme) private var theme
    let report: (AppearanceStore, DiguesTheme) -> Void

    var body: some View {
        Color.clear.onChange(of: theme, initial: true) { _, theme in report(store, theme) }
    }
}
