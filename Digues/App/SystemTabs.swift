import Chatmail
import SwiftUI
import UserNotifications

struct SystemTabs: UIViewControllerRepresentable {
    let session: CoreSession
    let chats: ChatListStore
    let contacts: ContactsStore
    let folders: ChatFolderStore
    @Binding var profile: SettingsProfile
    let chatRouter: TabRouter
    let unread: Int
    /// Unread messages in the other profiles, on the Settings tab where they are listed.
    let otherProfilesUnread: Int
    @Environment(AppModel.self) private var model
    @Environment(AppearanceStore.self) private var appearance
    @AppStorage(NotificationPreferences.showBadgeKey, store: NotificationPreferences.store) private var showsBadge = true
    @AppStorage(NotificationPreferences.enabledKey, store: NotificationPreferences.store) private var notificationsOn = true

    func makeUIViewController(context: Context) -> TabNavigationController {
        ModernPalette.bind(appearance)
        let people = tab(
            String(localized: "Contacts"), image: "TabContacts",
            router: TabRouter(model: model, appearance: appearance),
            root: ContactsView(session: session, store: contacts))
        let messages: UINavigationController
        var modernHome: ModernHomeViewController?
        if appearance.settings.resolvedHomeMode == .modern {
            let modern = ModernHomeViewController(
                session: session,
                store: chats,
                contacts: contacts,
                folderStore: folders,
                model: model,
                appearance: appearance,
                router: chatRouter,
                profile: $profile)
            modernHome = modern
            messages = UINavigationController(rootViewController: chatRouter.attach(modern))
            messages.setNavigationBarHidden(true, animated: false)
            messages.tabBarItem = UITabBarItem(
                title: String(localized: "Chats"), image: UIImage(named: "TabChats"), selectedImage: nil)
        } else {
            messages = tab(
                String(localized: "Chats"), image: "TabChats", router: chatRouter,
                root: ChatListView(session: session, store: chats, contacts: contacts, folderStore: folders))
        }
        let settings = tab(
            String(localized: "Settings"), image: "TabSettings", router: TabRouter(model: model, appearance: appearance),
            root: SettingsView(
                client: session.client, accountId: chats.accountId, events: session.events,
                chatListStore: chats, folderStore: folders, profile: $profile))
        let tabs = TabNavigationController(
            contacts: people, chats: messages, settings: settings,
            emptyDetail: TabRouter(model: model, appearance: appearance).host(EmptyDetailPane()))
        tabs.onReselect = { [weak chatRouter] tab in
            tab === messages ? (chatRouter?.onReselect?() ?? false) : false
        }
        if let modernHome {
            tabs.onSearchTab = { [weak modernHome] in
                modernHome?.presentSearch()
            }
            tabs.applyModernLayout(appearance.settings.resolvedLayout)
        }
        model.screens.tabs = tabs
        return tabs
    }

    func updateUIViewController(_ tabs: TabNavigationController, context: Context) {
        ModernPalette.bind(appearance)
        let theme = context.environment.diguesTheme
        let modernFont: ModernFontFamily? =
            appearance.settings.resolvedHomeMode == .modern
            ? appearance.settings.resolvedModern.resolvedFont : nil
        tabs.view.tintColor = UIColor(theme.accent)
        tabs.applyChromeTheme(theme, fontFamily: modernFont)
        if appearance.settings.resolvedHomeMode == .modern {
            tabs.applyModernLayout(appearance.settings.resolvedLayout)
        } else {
            tabs.applyModernLayout(nil)
        }
        tabs.showUnreadCount(
            unread, otherProfiles: otherProfilesUnread, background: UIColor(theme.chrome.tabBadgeBackground),
            text: UIColor(theme.chrome.tabBadgeText))
        // Off with notifications too: the extension, which keeps it current in the background, then fetches nothing.
        let badge = notificationsOn && showsBadge ? unread + otherProfilesUnread : 0
        if tabs.appBadge != badge {
            tabs.appBadge = badge
            UNUserNotificationCenter.current().setBadgeCount(badge, withCompletionHandler: nil)
        }
    }

    private func tab(_ title: String, image: String, router: TabRouter, root: some View) -> UINavigationController {
        let navigation = UINavigationController(rootViewController: router.host(root))
        navigation.tabBarItem = UITabBarItem(title: title, image: UIImage(named: image), selectedImage: nil)
        return navigation
    }
}

/// The right pane before a chat is chosen in the split layout: the chat wallpaper, without a bar.
private struct EmptyDetailPane: View {
    @Environment(\.diguesTheme) private var theme

    var body: some View {
        ChatWallpaperView(wallpaper: theme.wallpaper)
            .ignoresSafeArea()
            .accessibilityHidden(true)
    }
}

/// The tab controller is the first screen in the stack. Its bar is clipped and moves with the list,
/// including while an interactive pop is held or cancelled. Each tab supplies its own navigation items.
/// With regular width and height (an unfolded iPhone Duo in landscape, iPad) the tabs keep a left column and
/// what they open goes to a pane beside them; every other iPhone keeps the single stack.
final class TabNavigationController: UINavigationController, UINavigationControllerDelegate, UITabBarControllerDelegate {
    /// The number last put on the app icon, so it is set only when it changes.
    var appBadge: Int?
    /// Handles a tap on the already-selected tab before falling back to scrolling its list to the top.
    var onReselect: ((UIViewController) -> Bool)?
    /// Handles a tap on the Modern Home native search tab.
    var onSearchTab: (() -> Void)?
    let tabs = UITabBarController()
    private let root: SplitRoot
    private let emptyDetail: UIViewController
    private var detail: UINavigationController { root.detail }
    var isSplit: Bool { root.isSplit }
    private let contacts: UINavigationController
    private let chats: UINavigationController
    private let settings: UINavigationController
    private let searchTabPlaceholder: UIViewController = {
        let controller = UIViewController()
        controller.tabBarItem = UITabBarItem(tabBarSystemItem: .search, tag: 0)
        return controller
    }()
    private var suspended: [UIViewController: [UIViewController]] = [:]
    private var hiddenForRootMode = false
    private var hidesTabBarInModernMode = false
    private var appliedModernLayout: ModernLayout?
    private struct ChromeThemeKey: Equatable {
        let navPrimary: Color
        let navSecondary: Color
        let accent: Color
        let tabUnselected: Color
        let tabSelected: Color
        let font: ModernFontFamily?
    }
    private var appliedChromeTheme: ChromeThemeKey?
    /// Counts bar swaps, so a late one does not show the tab's bar during the next.
    private var barSwaps = 0
    /// A pop to the tabs is running; it puts the screen's bar back itself if the back swipe is cancelled.
    private var poppingToRoot = false
    /// Screen whose keyboard was dismissed at the start of an interactive pop, so a cancelled swipe keeps it hidden.
    private weak var dismissedOnPop: UIViewController?
    private var barPinning: CADisplayLink?
    private weak var pinnedTabBar: UINavigationBar?
    private let profileRoutes = NSMapTable<UIViewController, ProfileArrival>(
        keyOptions: .weakMemory, valueOptions: .strongMemory)
    private lazy var profileSwipe = ProfileBackSwipe(navigation: self)
    nonisolated private static let customTransitionSelectors: Set<Selector> = [
        #selector(UINavigationControllerDelegate.navigationController(_:animationControllerFor:from:to:)),
        #selector(UINavigationControllerDelegate.navigationController(_:interactionControllerFor:)),
    ]

    /// A delegate that answers the custom-transition methods turns off the system back swipe on every screen, even when
    /// it returns nil. They are offered only around a profile; UIKit reads them again when the delegate is reassigned.
    private var offersProfileTransitions = false {
        didSet {
            guard offersProfileTransitions != oldValue else { return }
            delegate = nil
            delegate = self
        }
    }

    override func responds(to selector: Selector!) -> Bool {
        if Self.customTransitionSelectors.contains(selector) { return MainActor.assumeIsolated { offersProfileTransitions } }
        return super.responds(to: selector)
    }

    func pushProfile(_ controller: UIViewController, arrival: ProfileArrival) {
        profileRoutes.setObject(arrival, forKey: controller)
        offersProfileTransitions = !UIAccessibility.isReduceMotionEnabled
        pushViewController(controller, animated: true)
        if offersProfileTransitions { profileSwipe.arrive() }
    }

    init(
        contacts: UINavigationController, chats: UINavigationController, settings: UINavigationController,
        emptyDetail: UIViewController
    ) {
        self.contacts = contacts
        self.chats = chats
        self.settings = settings
        self.emptyDetail = emptyDetail
        root = SplitRoot(tabs: tabs, detail: UINavigationController(rootViewController: emptyDetail))
        super.init(nibName: nil, bundle: nil)
        tabs.viewControllers = [contacts, chats, settings]
        tabs.selectedViewController = chats
        tabs.delegate = self
        root.title = chats.tabBarItem.title
        setNavigationBarHidden(true, animated: false)
        detail.setNavigationBarHidden(true, animated: false)
        viewControllers = [root]
        delegate = self
        registerForTraitChanges([UITraitHorizontalSizeClass.self, UITraitVerticalSizeClass.self]) {
            (self: Self, _: UITraitCollection) in self.updateSplit()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Use init(contacts:chats:settings:emptyDetail:)") }

    override func viewIsAppearing(_ animated: Bool) {
        super.viewIsAppearing(animated)
        updateSplit()
    }

    /// Styles navigation and tab bar typography and colors for Modern mode (e.g. Geist Mono + phosphor ink
    /// in Terminal), and restores default system appearance only when leaving Modern mode.
    func applyChromeTheme(_ theme: DiguesTheme, fontFamily: ModernFontFamily?) {
        let key = ChromeThemeKey(
            navPrimary: theme.chrome.navBarPrimaryText,
            navSecondary: theme.chrome.navBarSecondaryText,
            accent: theme.accent,
            tabUnselected: theme.chrome.tabBarLabelUnselected,
            tabSelected: theme.chrome.tabBarLabelSelected,
            font: fontFamily
        )
        guard key != appliedChromeTheme else { return }
        let wasModern = appliedChromeTheme?.font != nil
        appliedChromeTheme = key

        let navBars = [navigationBar, detail.navigationBar, contacts.navigationBar, chats.navigationBar, settings.navigationBar]
        if let fontFamily {
            let titleFont = ModernFont.uiFont(size: 17, weight: .semibold, family: fontFamily)
            let largeTitleFont = ModernFont.uiFont(size: 34, weight: .bold, family: fontFamily)
            let buttonFont = ModernFont.uiFont(size: 17, weight: .regular, family: fontFamily)
            let titleColor = UIColor(theme.chrome.navBarPrimaryText)
            let backImage = UIImage(
                systemName: "chevron.backward",
                withConfiguration: UIImage.SymbolConfiguration(pointSize: 18, weight: .semibold)
            )?.withTintColor(titleColor, renderingMode: .alwaysOriginal)

            let appearance = UINavigationBarAppearance()
            appearance.configureWithDefaultBackground()
            appearance.titleTextAttributes = [.font: titleFont, .foregroundColor: titleColor]
            appearance.largeTitleTextAttributes = [.font: largeTitleFont, .foregroundColor: titleColor]
            appearance.buttonAppearance.normal.titleTextAttributes = [.font: buttonFont, .foregroundColor: titleColor]
            appearance.backButtonAppearance.normal.titleTextAttributes = [.font: buttonFont, .foregroundColor: titleColor]
            if let backImage {
                appearance.setBackIndicatorImage(backImage, transitionMaskImage: backImage)
            }

            let scrollEdge = UINavigationBarAppearance()
            scrollEdge.configureWithTransparentBackground()
            scrollEdge.titleTextAttributes = appearance.titleTextAttributes
            scrollEdge.largeTitleTextAttributes = appearance.largeTitleTextAttributes
            scrollEdge.buttonAppearance = appearance.buttonAppearance
            scrollEdge.backButtonAppearance = appearance.backButtonAppearance
            if let backImage {
                scrollEdge.setBackIndicatorImage(backImage, transitionMaskImage: backImage)
            }

            for bar in navBars {
                bar.standardAppearance = appearance
                bar.compactAppearance = appearance
                bar.scrollEdgeAppearance = scrollEdge
                bar.tintColor = titleColor
            }

            let tabFont = ModernFont.uiFont(size: 10, weight: .medium, family: fontFamily)
            let tabSelectedFont = ModernFont.uiFont(size: 10, weight: .semibold, family: fontFamily)
            let tabAppearance = UITabBarAppearance()
            tabAppearance.configureWithDefaultBackground()
            let itemAppearances = [
                tabAppearance.stackedLayoutAppearance,
                tabAppearance.inlineLayoutAppearance,
                tabAppearance.compactInlineLayoutAppearance,
            ]
            for item in itemAppearances {
                item.normal.titleTextAttributes = [
                    .font: tabFont,
                    .foregroundColor: UIColor(theme.chrome.tabBarLabelUnselected),
                ]
                item.normal.iconColor = UIColor(theme.chrome.tabBarIconUnselected)
                item.selected.titleTextAttributes = [
                    .font: tabSelectedFont,
                    .foregroundColor: UIColor(theme.chrome.tabBarLabelSelected),
                ]
                item.selected.iconColor = UIColor(theme.chrome.tabBarIconSelected)
            }
            tabs.tabBar.standardAppearance = tabAppearance
            tabs.tabBar.scrollEdgeAppearance = tabAppearance
        } else if wasModern {
            let defaultNav = UINavigationBarAppearance()
            defaultNav.configureWithDefaultBackground()
            let defaultScroll = UINavigationBarAppearance()
            defaultScroll.configureWithTransparentBackground()
            for bar in navBars {
                bar.standardAppearance = defaultNav
                bar.compactAppearance = defaultNav
                bar.scrollEdgeAppearance = defaultScroll
                bar.tintColor = UIColor(theme.accent)
            }
            let defaultTab = UITabBarAppearance()
            defaultTab.configureWithDefaultBackground()
            tabs.tabBar.standardAppearance = defaultTab
            tabs.tabBar.scrollEdgeAppearance = nil
        }
    }

    /// Folding, unfolding and rotating keep what is open: the screens move between the stack and the pane.
    private func updateSplit() {
        let split = traitCollection.horizontalSizeClass == .regular && traitCollection.verticalSizeClass == .regular
        guard split != root.isSplit else { return }
        // A fold during a push or a back swipe waits for it, or the screens would move mid-transition.
        if let transition = transitionCoordinator ?? detail.transitionCoordinator {
            transition.animate(alongsideTransition: nil) { [weak self] _ in self?.updateSplit() }
            return
        }
        let opened = split ? Array(viewControllers.dropFirst()) : detail.viewControllers.filter { $0 !== emptyDetail }
        let activeScreen = opened.last
        // A custom input view is the sticker panel, which closes with the move; focus would bring the keyboard instead.
        let focused = activeScreen?.viewIfLoaded?.activeFirstResponder.flatMap { $0.inputView == nil ? $0 : nil }
        if split {
            setViewControllers([root], animated: false)
            setNavigationBarHidden(true, animated: false)
            setDetail(opened.isEmpty ? [emptyDetail] : opened)
        } else {
            setDetail([emptyDetail])
            setViewControllers([root] + opened, animated: false)
            setNavigationBarHidden(opened.isEmpty, animated: false)
        }
        root.isSplit = split
        movedFocus = focused
    }

    /// The field that had the keyboard when its screen moved between the stack and the pane. UIKit resigns it, and the
    /// screen only returns to the window when the stack shows its new top.
    private weak var movedFocus: UIView?

    /// Gives the keyboard back once, unless something covers the screen. The call screen is a separate key window.
    private func restoreMovedFocus() {
        guard let field = movedFocus else { return }
        movedFocus = nil
        // The pane adds its screen on its next layout.
        view.layoutIfNeeded()
        detail.view.layoutIfNeeded()
        guard presentedViewController == nil, detail.presentedViewController == nil,
            let window = field.window, window === view.window, window.isKeyWindow,
            window.windowScene?.activationState == .foregroundActive, window.activeFirstResponder == nil
        else { return }
        field.becomeFirstResponder()
    }

    /// A tab root opens a screen in place of the pane's; a screen in the pane pushes onto it.
    func show(_ controller: UIViewController, from source: UIViewController) {
        guard isSplit else {
            pushViewController(controller, animated: true)
            return
        }
        if source.tabBarController === tabs {
            setDetail([controller])
        } else {
            detail.pushViewController(controller, animated: true)
        }
    }

    /// The empty pane has no bar; whatever replaces it brings its own.
    private func setDetail(_ controllers: [UIViewController]) {
        detail.setViewControllers(controllers, animated: false)
        detail.setNavigationBarHidden(controllers == [emptyDetail], animated: false)
    }

    /// The stack that holds `source`, for returning to it.
    func stack(containing source: UIViewController) -> UINavigationController? {
        if viewControllers.contains(source) { return self }
        return detail.viewControllers.contains(source) ? detail : nil
    }

    /// Closing the pane's first screen leaves the empty pane.
    func pop(_ source: UIViewController) {
        guard isSplit else {
            popViewController(animated: true)
            return
        }
        guard detail.viewControllers.contains(source) else { return }
        if detail.viewControllers.count > 1 {
            detail.popViewController(animated: true)
        } else {
            setDetail([emptyDetail])
        }
    }

    func navigationController(
        _ navigationController: UINavigationController, willShow controller: UIViewController,
        animated: Bool
    ) {
        if let coordinator = transitionCoordinator,
            let from = coordinator.viewController(forKey: .from), from !== controller
        {
            // Hold the keyboard room for a smooth spring glide, then hide the system keyboard immediately
            // so it never slides sideways across the screen or hangs over the tab bar.
            NotificationCenter.default.post(name: KeyboardHold.willDismissForNavigationNotification, object: from)
            UIView.performWithoutAnimation {
                from.viewIfLoaded?.endEditing(true)
                navigationBar.endEditing(true)
            }
            if coordinator.isInteractive {
                dismissedOnPop = from
                // UIKit snapshots the first responder before willShow and restores it when an interactive pop
                // cancels; resign it again on cancellation so the keyboard stays hidden.
                coordinator.animate(alongsideTransition: nil) { [weak self, weak from] context in
                    guard let self else { return }
                    guard context.isCancelled else {
                        if dismissedOnPop === from { dismissedOnPop = nil }
                        return
                    }
                    let dismiss = { [weak self, weak from] in
                        UIView.performWithoutAnimation {
                            from?.viewIfLoaded?.endEditing(true)
                            self?.navigationBar.endEditing(true)
                        }
                    }
                    dismiss()
                    DispatchQueue.main.async {
                        dismiss()
                        if self.dismissedOnPop === from { self.dismissedOnPop = nil }
                    }
                }
            }
        }
        if controller === root, animated, !isNavigationBarHidden, let coordinator = transitionCoordinator,
            let from = coordinator.viewController(forKey: .from), from !== root
        {
            swapBarsLeaving(from, coordinator: coordinator)
        } else if controller !== root, poppingToRoot {
            // A cancelled back swipe calls willShow for the screen it stays on.
            return
        } else if controller !== root, animated, isNavigationBarHidden, let coordinator = transitionCoordinator {
            swapBarsArriving(coordinator: coordinator)
        } else {
            setNavigationBarHidden(controller === root, animated: animated)
        }
    }

    /// The bar of the tab shown under the stack's first screen.
    private var tabBarOfRoot: UINavigationBar? { (tabs.selectedViewController as? UINavigationController)?.navigationBar }

    /// Between a tab and the screen it opens, both bars stay where they are while the screens slide below them: the
    /// tab's bar dematerializes in place and the screen's materializes, on their own clock.
    private func swapBarsArriving(coordinator: UIViewControllerTransitionCoordinator) {
        stopPinningTabBar()
        barSwaps += 1
        let swap = barSwaps
        let tabBar = tabBarOfRoot
        if let tabBar, let copy = BarMaterialize.copy(of: tabBar, in: view, below: navigationBar) {
            tabBar.mask = UIView()
            BarMaterialize.animate(copy.layer, appearing: false) { copy.removeFromSuperview() }
        }
        setNavigationBarHidden(false, animated: false)
        BarMaterialize.animate(navigationBar.layer, appearing: true)
        coordinator.animate(alongsideTransition: nil) { [weak self] context in
            guard let self, barSwaps == swap else { return }
            tabBar?.mask = nil
            if context.isCancelled, topViewController === root { setNavigationBarHidden(true, animated: false) }
        }
    }

    /// Back to a tab: a still copy of the screen's bar dematerializes in place, and the leaving screen keeps its layout by
    /// holding the bar's height as extra safe area. A back swipe keeps the screen's bar until it is let go.
    private func swapBarsLeaving(_ from: UIViewController, coordinator: UIViewControllerTransitionCoordinator) {
        guard let leaving = BarMaterialize.copy(of: navigationBar, in: view, below: navigationBar) else {
            setNavigationBarHidden(true, animated: true)
            return
        }
        let inset = from.additionalSafeAreaInsets
        from.additionalSafeAreaInsets.top += navigationBar.frame.height
        setNavigationBarHidden(true, animated: false)
        barSwaps += 1
        let swap = barSwaps
        poppingToRoot = true
        stopPinningTabBar()
        let tabBar = tabBarOfRoot
        tabBar?.mask = UIView()
        let dematerialize = { BarMaterialize.animate(leaving.layer, appearing: false) { leaving.removeFromSuperview() } }
        let revealTabBar = { [weak self] in
            guard let self, let tabBar, barSwaps == swap else { return }
            tabBar.mask = nil
            pinTabBar(tabBar)
            BarMaterialize.animate(tabBar.layer, appearing: true)
        }
        if coordinator.isInteractive {
            coordinator.notifyWhenInteractionChanges { context in
                guard !context.isCancelled else { return }
                dematerialize()
                revealTabBar()
            }
        } else {
            dematerialize()
            coordinator.animate(alongsideTransition: { _ in revealTabBar() }, completion: nil)
        }
        coordinator.animate(alongsideTransition: nil) { [weak self] context in
            from.additionalSafeAreaInsets = inset
            if self?.barSwaps == swap {
                self?.poppingToRoot = false
                self?.stopPinningTabBar()
                tabBar?.mask = nil
            }
            guard context.isCancelled else { return }
            // The real bar draws its items a frame after it shows; its copy stays until then.
            DispatchQueue.main.async { leaving.removeFromSuperview() }
            guard let self, barSwaps == swap else { return }
            setNavigationBarHidden(false, animated: false)
        }
    }

    /// Keeps the live tab bar pinned at `x = 0` while `root.view` slides in, so Liquid Glass renders live without
    /// drifting or snapping on interactive and tap pops.
    private func pinTabBar(_ tabBar: UINavigationBar) {
        stopPinningTabBar()
        pinnedTabBar = tabBar
        updatePinnedTabBar()
        let link = CADisplayLink(
            target: DisplayLinkProxy { [weak self] in
                guard let self else { return false }
                updatePinnedTabBar()
                return true
            }, selector: #selector(DisplayLinkProxy.tick(_:)))
        link.add(to: .main, forMode: .common)
        barPinning = link
    }

    private func updatePinnedTabBar() {
        guard let tabBar = pinnedTabBar else { return stopPinningTabBar() }
        let layer = root.view.layer.presentation() ?? root.view.layer
        let host = view.layer.presentation() ?? view.layer
        let offset = layer.convert(layer.bounds, to: host).minX
        tabBar.transform = abs(offset) > 0.25 ? CGAffineTransform(translationX: -offset, y: 0) : .identity
    }

    private func stopPinningTabBar() {
        barPinning?.invalidate()
        barPinning = nil
        pinnedTabBar?.transform = .identity
        pinnedTabBar = nil
    }

    /// Tapping the tab already shown lets the tab handle it first (closing search or jumping to the first folder),
    /// then scrolls its list to the top like a tap on the status bar.
    func tabBarController(_ tabBarController: UITabBarController, shouldSelect tab: UIViewController) -> Bool {
        if tab === searchTabPlaceholder {
            if tabBarController.selectedViewController !== chats {
                tabBarController.selectedViewController = chats
                root.title = chats.tabBarItem.title
            }
            onSearchTab?()
            return false
        }
        guard tab === tabBarController.selectedViewController, let window = view.window else { return true }
        if onReselect?(tab) == true { return false }
        var queue: [UIView] = [tab.view]
        while !queue.isEmpty {
            let view = queue.removeFirst()
            // The visible vertical list only: folder pages off screen and horizontal strips are skipped.
            if let scroll = view as? UIScrollView, scroll.scrollsToTop, !scroll.isHidden, scroll.window != nil,
                scroll.contentSize.height > 0,
                window.bounds.contains(scroll.convert(CGPoint(x: scroll.bounds.midX, y: scroll.bounds.midY), to: window)),
                scroll.contentSize.width <= scroll.bounds.width + 1
            {
                let top = -scroll.adjustedContentInset.top
                if scroll.contentOffset.y > top {
                    scroll.setContentOffset(CGPoint(x: scroll.contentOffset.x, y: top), animated: true)
                }
                return false
            }
            queue += view.subviews
        }
        return false
    }

    func tabBarController(_ tabBarController: UITabBarController, didSelect tab: UIViewController) {
        root.title = tab.tabBarItem.title
        guard let detail = suspended.removeValue(forKey: tab) else { return }
        if isSplit {
            setDetail(detail)
        } else {
            setViewControllers([root] + detail, animated: false)
        }
    }

    func navigationController(
        _ navigationController: UINavigationController, animationControllerFor operation: UINavigationController.Operation,
        from fromController: UIViewController, to toController: UIViewController
    ) -> (any UIViewControllerAnimatedTransitioning)? {
        guard !UIAccessibility.isReduceMotionEnabled else { return nil }
        let opening = operation == .push
        guard let route = profileRoutes.object(forKey: opening ? toController : fromController),
            route.source === (opening ? fromController : toController)
        else { return nil }
        return ProfileArrivalAnimator(arrival: route, opening: opening)
    }

    func navigationController(
        _ navigationController: UINavigationController,
        interactionControllerFor animator: any UIViewControllerAnimatedTransitioning
    ) -> (any UIViewControllerInteractiveTransitioning)? {
        (animator as? ProfileArrivalAnimator).flatMap(profileSwipe.interaction(for:))
    }

    func navigationController(
        _ navigationController: UINavigationController, didShow controller: UIViewController, animated: Bool
    ) {
        if controller === dismissedOnPop {
            UIView.performWithoutAnimation {
                controller.viewIfLoaded?.endEditing(true)
                navigationBar.endEditing(true)
            }
        }
        restoreMovedFocus()
        let canSwipe = profileRoutes.object(forKey: controller) != nil && !UIAccessibility.isReduceMotionEnabled
        profileSwipe.update(enabled: canSwipe)
        offersProfileTransitions = canSwipe
    }

    func showUnreadCount(_ count: Int, otherProfiles: Int = 0, background: UIColor, text: UIColor) {
        for (item, count) in [(chats.tabBarItem, count), (settings.tabBarItem, otherProfiles)] {
            item?.badgeColor = background
            item?.setBadgeTextAttributes([.foregroundColor: text], for: .normal)
            item?.badgeValue = count > 0 ? String(count) : nil
        }
        settings.tabBarItem.accessibilityValue =
            otherProfiles > 0 ? String(localized: "\(otherProfiles) unread in other profiles") : nil
    }

    /// Every screen above the tab roots leaves now, without animation, so each runs what it does on leaving.
    func closeDetails() {
        view.window?.rootViewController?.dismiss(animated: false)
        suspended = [:]
        popToRootViewController(animated: false)
        setDetail([emptyDetail])
    }

    func applyModernLayout(_ layout: ModernLayout?) {
        guard layout != appliedModernLayout else { return }
        appliedModernLayout = layout

        guard let layout else {
            hidesTabBarInModernMode = false
            let standard: [UIViewController] = [contacts, chats, settings]
            if tabs.viewControllers != standard {
                let current = tabs.selectedViewController
                tabs.setViewControllers(standard, animated: false)
                if let current, standard.contains(where: { $0 === current }) {
                    tabs.selectedViewController = current
                } else {
                    tabs.selectedViewController = chats
                }
            }
            return
        }

        let showTabBar = layout.bottom == .tabs
        hidesTabBarInModernMode = !showTabBar

        if showTabBar {
            var desired: [UIViewController] = layout.tabs.map { tab in
                switch tab {
                case .chats: chats
                case .contacts: contacts
                case .settings: settings
                }
            }
            desired.append(searchTabPlaceholder)
            if tabs.viewControllers != desired {
                let current = tabs.selectedViewController
                tabs.setViewControllers(desired, animated: false)
                if let current, desired.contains(where: { $0 === current }), current !== searchTabPlaceholder {
                    tabs.selectedViewController = current
                    root.title = current.tabBarItem.title
                } else {
                    tabs.selectedViewController = chats
                    root.title = chats.tabBarItem.title
                }
            }
            setRootModeHidden(false, animated: false)
        } else {
            if tabs.selectedViewController !== chats {
                tabs.selectedViewController = chats
                root.title = chats.tabBarItem.title
            }
            setRootModeHidden(true, animated: false)
        }
    }

    func setRootModeHidden(_ hidden: Bool, animated: Bool) {
        guard hidden != hiddenForRootMode else { return }
        hiddenForRootMode = hidden
        tabs.setTabBarHidden(hidden, animated: animated)
    }

    func isShowing(_ source: UIViewController) -> Bool {
        if source.tabBarController === tabs {
            return topViewController === root && source.navigationController === tabs.selectedViewController
                && transitionCoordinator?.viewController(forKey: .from) !== root
        }
        if isSplit {
            return detail.topViewController === source
                && detail.transitionCoordinator?.viewController(forKey: .from) !== source
        }
        return topViewController === source && transitionCoordinator?.viewController(forKey: .from) !== source
    }

    /// Only a link can change tabs while a detail is on screen. Keep that detail for the next visit.
    func openLinkedChat(_ detail: UIViewController) {
        let wasAtRoot = topViewController === root
        let opened = isSplit ? self.detail.viewControllers.filter { $0 !== emptyDetail } : Array(viewControllers.dropFirst())
        if let tab = tabs.selectedViewController, tab !== chats, !opened.isEmpty {
            suspended[tab] = opened
        }
        dismiss(animated: false)
        setRootModeHidden(hidesTabBarInModernMode, animated: false)
        tabs.selectedViewController = chats
        suspended[chats] = nil
        root.title = chats.tabBarItem.title
        if isSplit {
            setDetail([detail])
        } else {
            setViewControllers([root, detail], animated: wasAtRoot)
        }
    }
}

/// The first screen of the stack: the tabs fill it, or with `isSplit` keep a left column beside the pane.
final class SplitRoot: UIViewController {
    let tabs: UITabBarController
    let detail: UINavigationController
    private let divider = UIView()

    var isSplit = false {
        didSet {
            guard isSplit != oldValue else { return }
            detail.view.isHidden = !isSplit
            divider.isHidden = !isSplit
            // The column lays out as a phone's list, not as the wide window it sits in.
            if isSplit {
                tabs.traitOverrides.horizontalSizeClass = .compact
            } else {
                tabs.traitOverrides.remove(UITraitHorizontalSizeClass.self)
            }
            viewIfLoaded?.setNeedsLayout()
        }
    }

    init(tabs: UITabBarController, detail: UINavigationController) {
        self.tabs = tabs
        self.detail = detail
        super.init(nibName: nil, bundle: nil)
        // Before the view loads, so the router finds the stack from a tab's screen right away.
        addChild(tabs)
        addChild(detail)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Use init(tabs:detail:)") }

    override func viewDidLoad() {
        super.viewDidLoad()
        for child in [tabs, detail] as [UIViewController] {
            view.addSubview(child.view)
            child.didMove(toParent: self)
        }
        detail.view.isHidden = !isSplit
        divider.backgroundColor = .separator
        divider.isHidden = !isSplit
        view.addSubview(divider)
        if #available(iOS 27.1, *) {
            // Half-opening moves the fold without resizing the window.
            view.addInteraction(UIHingeInteraction { [weak self] _, _ in self?.view.setNeedsLayout() })
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let bounds = view.bounds
        guard isSplit else {
            tabs.view.frame = bounds
            return
        }
        let column = Self.columnWidth(container: bounds.size, fold: fold)
        tabs.view.frame = CGRect(x: 0, y: 0, width: column, height: bounds.height)
        detail.view.frame = CGRect(x: column, y: 0, width: bounds.width - column, height: bounds.height)
        divider.frame = CGRect(x: column, y: 0, width: 1 / max(1, traitCollection.displayScale), height: bounds.height)
    }

    private var fold: CGRect? {
        guard #available(iOS 27.1, *) else { return nil }
        return view.reservedRegions(kind: .division).first { $0.isActive }?.frame
    }

    /// On a fold running top to bottom (half open) each side gets one pane; otherwise a third of the width,
    /// at least 320pt and at most half.
    nonisolated static func columnWidth(container: CGSize, fold: CGRect?) -> CGFloat {
        if let fold, fold.width < container.width, fold.minY <= 0.5, fold.maxY >= container.height - 0.5 {
            return fold.midX.rounded(.down)
        }
        return min(max(320, (container.width / 3).rounded(.down)), (container.width / 2).rounded(.down))
    }
}

/// A screen can push only while it is current. An async preload can finish after a back swipe or another tap.
@MainActor final class TabRouter {
    private let model: AppModel
    private let appearance: AppearanceStore
    private weak var source: UIViewController?
    private var preparingChat = false
    let profileSources = ProfileSources()
    var onReselect: (() -> Bool)?

    init(model: AppModel, appearance: AppearanceStore) {
        self.model = model
        self.appearance = appearance
    }

    /// The stack, the tabs or the split pane all sit inside it.
    private var navigation: TabNavigationController? {
        source.flatMap { sequence(first: $0, next: \.parent).lazy.compactMap { $0 as? TabNavigationController }.first }
    }

    private var isCurrent: Bool { source.map { navigation?.isShowing($0) == true } ?? false }

    func host(_ view: some View) -> UIViewController {
        let controller = UIHostingController(
            rootView: view.appEnvironment(model, appearance: appearance).environment(\.tabRouter, self))
        source = controller
        return controller
    }

    func attach(_ controller: UIViewController) -> UIViewController {
        source = controller
        return controller
    }

    private func detail(_ view: some View) -> UIViewController {
        TabRouter(model: model, appearance: appearance).host(view)
    }

    /// Returns true when pushed onto a navigation stack (not replaced in-place in a split pane).
    @discardableResult
    func push<V: View>(_ view: @autoclosure () -> V) -> Bool {
        guard isCurrent, let source, let navigation else { return false }
        UIApplication.shared.dismissKeyboard()
        navigation.show(detail(view()), from: source)
        return !navigation.isSplit
    }

    func push<V: View>(_ view: @autoclosure () -> V, zoomFrom kind: ProfileSourceKind, needsInitials: Bool) {
        guard isCurrent, let source, let navigation else { return }
        // shortcut: the split pane opens a profile without the avatar zoom, add it if the pane needs one.
        if navigation.isSplit {
            push(view())
            return
        }
        let arrival = ProfileArrival(source: source, sources: profileSources, kind: kind, needsInitials: needsInitials)
        let controller = detail(view().environment(\.profileArrival, arrival))
        UIApplication.shared.dismissKeyboard()
        navigation.pushProfile(controller, arrival: arrival)
    }

    /// Returns true when the chat was pushed onto a navigation stack.
    @discardableResult
    func openChat(_ id: Int, session: CoreSession, accountId: Int, seed: ChatListItem? = nil, messageId: Int? = nil) async -> Bool
    {
        guard isCurrent, !preparingChat else { return false }
        preparingChat = true
        defer { preparingChat = false }
        let store = await ChatPreload.load(session.client, accountId: accountId, chatId: id, including: messageId)
        guard !Task.isCancelled, case .ready(let activeAccount) = model.phase, activeAccount == accountId else { return false }
        return push(ChatScreen(session: session, store: store, seed: seed, initialMessageId: messageId))
    }

    /// A link selects Chats and replaces its detail, preserving the other tabs' stacks.
    func openFromTabRoot(_ view: some View) {
        UIApplication.shared.dismissKeyboard()
        navigation?.openLinkedChat(detail(view))
    }

    func returnHere(completion: (() -> Void)? = nil) {
        guard let source, let navigation = navigation?.stack(containing: source) else { return }
        if navigation.topViewController === source {
            completion?()
            return
        }
        navigation.popToViewController(source, animated: true)
        guard let completion else { return }
        if let transition = navigation.transitionCoordinator {
            transition.animate(alongsideTransition: nil) { context in
                if !context.isCancelled, navigation.topViewController === source { completion() }
            }
        } else if navigation.topViewController === source {
            completion()
        }
    }

    /// Leaves this screen, for its own Cancel or Done buttons.
    func pop() {
        guard isCurrent, let source else { return }
        navigation?.pop(source)
    }

    func setRootBarHidden(_ hidden: Bool, animated: Bool) {
        guard let source, let navigation, source.navigationController === navigation.tabs.selectedViewController else { return }
        navigation.setRootModeHidden(hidden, animated: animated)
    }
}

extension EnvironmentValues {
    @Entry var tabRouter: TabRouter?
}

extension View {
    func rootTabBarHidden(_ hidden: Bool) -> some View { modifier(RootBarVisibility(hidden: hidden)) }
}

private struct RootBarVisibility: ViewModifier {
    let hidden: Bool
    @Environment(\.tabRouter) private var router
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .onAppear { router?.setRootBarHidden(hidden, animated: false) }
            .onChange(of: hidden) { router?.setRootBarHidden(hidden, animated: !reduceMotion) }
    }
}

struct TabNavigationLink<Destination: View, Label: View>: View {
    @ViewBuilder let destination: () -> Destination
    @ViewBuilder let label: () -> Label
    @Environment(\.tabRouter) private var router
    @Environment(\.editMode) private var editMode

    var body: some View {
        // Like a system list, a row being edited neither shows its chevron nor opens.
        let isEditing = editMode?.wrappedValue.isEditing == true
        Button {
            guard !isEditing else { return }
            router?.push(destination())
        } label: {
            HStack {
                HStack { label() }.frame(maxWidth: .infinity, alignment: .leading)
                if !isEditing {
                    Image(systemName: "chevron.forward")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

extension UIView {
    fileprivate var activeFirstResponder: UIView? {
        if isFirstResponder { return self }
        for subview in subviews {
            if let found = subview.activeFirstResponder { return found }
        }
        return nil
    }
}

extension UIApplication {
    /// Call before covering a screen: UIKit gives the keyboard back to a field that still had it when that screen
    /// is popped back to or a cover over it closes.
    func dismissKeyboard() {
        sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    /// The single scene's key window (Digues doesn't support multiple windows).
    var activeWindow: UIWindow? {
        connectedScenes.lazy.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
    }

    /// The view controller currently on top, to present UIKit sheets from SwiftUI.
    var topViewController: UIViewController? {
        var top = activeWindow?.rootViewController
        while let presented = top?.presentedViewController { top = presented }
        return top
    }
}

@MainActor private final class DisplayLinkProxy {
    private let action: () -> Bool

    init(_ action: @escaping () -> Bool) { self.action = action }

    @objc func tick(_ link: CADisplayLink) {
        if !action() { link.invalidate() }
    }
}

/// How a bar appears or leaves in place during a push or pop: opacity on a 0.32s spring without bounce
/// (the system's toolbar glass blur needs private filters, so it is left out).
@MainActor private enum BarMaterialize {
    /// A still copy of `bar`, fixed in `container` above the sliding screens.
    /// The bar's own mask, which hides it while its copy stands in, is left out: its subviews are copied one by one.
    static func copy(of bar: UIView, in container: UIView, below sibling: UIView) -> UIView? {
        let copy = UIView()
        for subview in bar.subviews where !subview.isHidden {
            guard let part = subview.snapshotView(afterScreenUpdates: false) else { continue }
            part.frame = subview.frame
            copy.addSubview(part)
        }
        guard !copy.subviews.isEmpty else { return nil }
        copy.frame = container.convert(bar.bounds, from: bar)
        copy.isUserInteractionEnabled = false
        container.insertSubview(copy, belowSubview: sibling)
        return copy
    }

    static func animate(_ layer: CALayer, appearing: Bool, completion: (() -> Void)? = nil) {
        guard !UIAccessibility.isReduceMotionEnabled else {
            return fade(layer, appearing: appearing, completion: completion)
        }
        CATransaction.begin()
        CATransaction.setCompletionBlock { completion?() }
        let opacity = CASpringAnimation(perceptualDuration: 0.32, bounce: 0)
        opacity.keyPath = "opacity"
        opacity.fromValue = appearing ? 0 : 1
        opacity.toValue = appearing ? 1 : 0
        layer.opacity = appearing ? 1 : 0
        layer.add(opacity, forKey: "barMaterialize.opacity")
        CATransaction.commit()
    }

    private static func fade(_ layer: CALayer, appearing: Bool, completion: (() -> Void)?) {
        CATransaction.begin()
        CATransaction.setCompletionBlock { completion?() }
        let opacity = CABasicAnimation(keyPath: "opacity")
        opacity.fromValue = appearing ? 0 : 1
        opacity.toValue = appearing ? 1 : 0
        opacity.duration = 0.25
        layer.opacity = appearing ? 1 : 0
        layer.add(opacity, forKey: "barMaterialize.opacity")
        CATransaction.commit()
    }
}
