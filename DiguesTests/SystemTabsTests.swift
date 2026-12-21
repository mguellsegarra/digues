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
        appearance.settings.followsSystem = false
        appearance.settings.fixedTheme = .classic
        let router = TabRouter(model: AppModel(), appearance: appearance)
        let chats = UINavigationController(rootViewController: router.host(Text("Chats")))
        let stack = TabNavigationController(
            contacts: UINavigationController(), chats: chats, settings: UINavigationController(), emptyDetail: UIViewController())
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
        router.push(probe.appearanceTheme(chat: chat))
        let first = await iterator.next()
        #expect(first == appearance.theme(.classic))

        appearance.settings.setBackground(.solid(0x456789), .classic, chat: chat)
        let changed = await iterator.next()
        #expect(changed == appearance.theme(.classic, chat: chat))
        #expect(changed != first)
        #expect(appearance.theme(.classic) == first)
    }

    @Test func pushRequiresTheOriginToStillBeVisible() {
        let model = AppModel()
        let appearance = AppearanceStore()
        let rootRouter = TabRouter(model: model, appearance: appearance)
        let chats = UINavigationController(rootViewController: rootRouter.host(Text("Chats")))
        let contacts = UINavigationController(rootViewController: UIViewController())
        let stack = TabNavigationController(
            contacts: contacts, chats: chats, settings: UINavigationController(), emptyDetail: UIViewController())
        let shell = stack.topViewController

        #expect(stack.tabs.selectedTab === stack.chatsTab)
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

        stack.tabs.selectedTab = stack.contactsTab
        rootRouter.push(Text("Inactive tab"))
        #expect(stack.topViewController === shell)
    }

    @Test func badgeAndIncomingLinkKeepTheOtherTabStack() throws {
        let model = AppModel()
        let appearance = AppearanceStore()
        let chatRouter = TabRouter(model: model, appearance: appearance)
        let settingsRouter = TabRouter(model: model, appearance: appearance)
        let chats = UINavigationController(rootViewController: chatRouter.host(Text("Chats")))
        let settings = UINavigationController(rootViewController: settingsRouter.host(Text("Settings")))
        let stack = TabNavigationController(
            contacts: UINavigationController(), chats: chats, settings: settings, emptyDetail: UIViewController())
        stack.tabs.selectedTab = stack.settingsTab
        settingsRouter.push(Text("Advanced"))
        let advanced = try #require(stack.topViewController)

        stack.showUnreadCount(12, background: .systemPink, text: .black)
        #expect(stack.chatsTab.badgeValue == "12")
        #expect(stack.tabs.tabBar.standardAppearance.stackedLayoutAppearance.normal.badgeBackgroundColor == .systemPink)
        #expect(stack.settingsTab.badgeValue == nil)
        #expect(stack.settingsTab.accessibilityValue == nil)
        stack.showUnreadCount(0, otherProfiles: 3, background: .systemPink, text: .black)
        #expect(stack.chatsTab.badgeValue == nil)
        #expect(stack.settingsTab.badgeValue == "3")
        #expect(stack.settingsTab.accessibilityValue != nil)
        stack.showUnreadCount(0, background: .systemPink, text: .black)
        #expect(stack.settingsTab.badgeValue == nil)
        #expect(stack.settingsTab.accessibilityValue == nil)

        chatRouter.openFromTabRoot(Text("Linked chat"))
        #expect(stack.tabs.selectedTab === stack.chatsTab)
        #expect(stack.viewControllers.count == 2)
        #expect(stack.topViewController !== advanced)
        stack.popToRootViewController(animated: false)
        stack.tabs.selectedTab = stack.settingsTab
        stack.tabBarController(stack.tabs, didSelectTab: stack.settingsTab, previousTab: stack.chatsTab)
        #expect(stack.topViewController === advanced)
    }

    @Test func splitKeepsOpenScreensAcrossWidthChanges() throws {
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
        func setRegular(_ regular: Bool) {
            window.traitOverrides.horizontalSizeClass = regular ? .regular : .compact
            window.traitOverrides.verticalSizeClass = regular ? .regular : .compact
            window.layoutIfNeeded()
        }
        setRegular(false)

        // A link leaves Settings with a page open, then the window widens.
        stack.tabs.selectedTab = stack.settingsTab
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
        stack.tabs.selectedTab = stack.settingsTab
        stack.tabBarController(stack.tabs, didSelectTab: stack.settingsTab, previousTab: stack.chatsTab)
        #expect(stack.viewControllers.count == 1)
        #expect(advanced.navigationController === pane)

        setRegular(false)
        #expect(!stack.isSplit)
        #expect(stack.topViewController === advanced)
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
        window.makeKeyAndVisible()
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
            contacts: UINavigationController(), chats: chats, settings: UINavigationController(), emptyDetail: UIViewController())
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = stack
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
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
        if let coordinator = stack.transitionCoordinator {
            await withCheckedContinuation { continuation in
                coordinator.animate(alongsideTransition: nil) { _ in continuation.resume() }
            }
        }
    }

    @Test func hidingSelectedSettingsTabDefersUntilReturningToRoot() throws {
        let model = AppModel()
        let appearance = AppearanceStore()
        let settingsRouter = TabRouter(model: model, appearance: appearance)
        let settings = UINavigationController(rootViewController: settingsRouter.host(Text("Settings")))
        let stack = TabNavigationController(
            contacts: UINavigationController(),
            chats: UINavigationController(),
            settings: settings,
            emptyDetail: UIViewController()
        )
        let root = try #require(stack.topViewController)
        stack.tabs.selectedTab = stack.settingsTab
        settingsRouter.push(Text("Home & Navigation"))
        #expect(stack.viewControllers.count == 2)

        stack.applyModernLayout(ModernLayout.preset(.photos))
        #expect(stack.tabs.tabs.contains(where: { $0 === stack.settingsTab }))
        #expect(stack.tabs.selectedTab === stack.settingsTab)

        stack.popToRootViewController(animated: false)
        stack.navigationController(stack, willShow: root, animated: false)
        #expect(!stack.tabs.tabs.contains(where: { $0 === stack.settingsTab }))
        #expect(stack.tabs.selectedTab === stack.chatsTab)
    }

    @Test func switchingAwayFromTabBarDefersWhileSettingsIsPushed() throws {
        let model = AppModel()
        let appearance = AppearanceStore()
        let settingsRouter = TabRouter(model: model, appearance: appearance)
        let settings = UINavigationController(rootViewController: settingsRouter.host(Text("Settings")))
        let stack = TabNavigationController(
            contacts: UINavigationController(),
            chats: UINavigationController(),
            settings: settings,
            emptyDetail: UIViewController()
        )
        let root = try #require(stack.topViewController)
        stack.tabs.selectedTab = stack.settingsTab
        settingsRouter.push(Text("Home & Navigation"))

        stack.applyModernLayout(ModernLayout.preset(.minimal))
        #expect(stack.tabs.selectedTab === stack.settingsTab)

        stack.popToRootViewController(animated: false)
        stack.navigationController(stack, willShow: root, animated: false)
        #expect(stack.tabs.selectedTab === stack.chatsTab)
    }

    @Test func reorderingAndHidingTabsPreservesSuspendedStack() throws {
        let model = AppModel()
        let appearance = AppearanceStore()
        let chatRouter = TabRouter(model: model, appearance: appearance)
        let contactsRouter = TabRouter(model: model, appearance: appearance)
        let chats = UINavigationController(rootViewController: chatRouter.host(Text("Chats")))
        let contacts = UINavigationController(rootViewController: contactsRouter.host(Text("Contacts")))
        let stack = TabNavigationController(
            contacts: contacts,
            chats: chats,
            settings: UINavigationController(),
            emptyDetail: UIViewController()
        )
        stack.tabs.selectedTab = stack.contactsTab
        contactsRouter.push(Text("Contact Detail"))
        let detail = try #require(stack.topViewController)

        chatRouter.openFromTabRoot(Text("Linked Chat"))
        stack.popToRootViewController(animated: false)

        stack.applyModernLayout(ModernLayout(bottom: .tabs, tabs: [.chats, .settings]))
        #expect(stack.tabs.tabs.map(\.identifier) == ["chats", "settings"])

        stack.applyModernLayout(ModernLayout(bottom: .tabs, tabs: [.contacts, .chats, .settings]))
        #expect(stack.tabs.tabs.map(\.identifier) == ["contacts", "chats", "settings"])
        stack.tabs.selectedTab = stack.contactsTab
        stack.tabBarController(stack.tabs, didSelectTab: stack.contactsTab, previousTab: stack.chatsTab)
        #expect(stack.topViewController === detail)
    }

    @Test func searchTabRouterCanPushResultOverSearchTab() throws {
        let model = AppModel()
        let appearance = AppearanceStore()
        let chats = UINavigationController(rootViewController: UIViewController())
        let searchRouter = TabRouter(model: model, appearance: appearance)
        let search = UINavigationController(rootViewController: searchRouter.host(Text("Search")))
        let stack = TabNavigationController(
            contacts: UINavigationController(),
            chats: chats,
            settings: UINavigationController(),
            emptyDetail: UIViewController(),
            search: search
        )
        stack.applyModernLayout(ModernLayout.preset(.photos))
        let searchTab = try #require(stack.searchTab)
        #expect(stack.tabs.tabs.last === searchTab)
        stack.tabs.selectedTab = searchTab
        let shell = stack.topViewController
        #expect(searchRouter.push(Text("Found Chat")))
        #expect(stack.viewControllers.count == 2)
        #expect(stack.topViewController !== shell)
    }

    @Test func showUnreadCountReusesAppearanceForEqualResolvedColors() {
        let stack = TabNavigationController(
            contacts: UINavigationController(),
            chats: UINavigationController(),
            settings: UINavigationController(),
            emptyDetail: UIViewController()
        )
        stack.showUnreadCount(1, background: UIColor(Color(hex: 0xFF383C)), text: UIColor(Color(hex: 0xFFFFFF)))
        let firstAppearance = stack.tabs.tabBar.standardAppearance
        stack.showUnreadCount(2, background: UIColor(Color(hex: 0xFF383C)), text: UIColor(Color(hex: 0xFFFFFF)))
        #expect(stack.tabs.tabBar.standardAppearance === firstAppearance)
    }

    @Test func resetSwipeActionsIsSafeOnLoadedAndEmptyCollection() {
        let controller = ChatListCollectionController()
        controller.loadViewIfNeeded()
        controller.resetSwipeActions()
        #expect(!controller.hasSwipedRow)
        controller.update(
            rows: [.archive(unread: 0, names: ["Alex"])],
            showsSearchBand: false,
            archiveHidden: false,
            theme: .classic
        )
        controller.resetSwipeActions()
        #expect(!controller.hasSwipedRow)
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
