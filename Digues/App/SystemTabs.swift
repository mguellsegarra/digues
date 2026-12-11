import Chatmail
import SwiftUI
import UserNotifications

struct SystemTabs: UIViewControllerRepresentable {
    let session: CoreSession
    let chats: ChatListStore
    let contacts: ContactsStore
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
        let people = tab(
            String(localized: "Contacts"), image: "TabContacts",
            router: TabRouter(model: model, appearance: appearance),
            root: ContactsView(session: session, store: contacts))
        let messages = tab(
            String(localized: "Chats"), image: "TabChats", router: chatRouter,
            root: ChatListView(session: session, store: chats, contacts: contacts))
        let settings = tab(
            String(localized: "Settings"), image: "TabSettings", router: TabRouter(model: model, appearance: appearance),
            root: SettingsView(client: session.client, accountId: chats.accountId, events: session.events, profile: $profile))
        let tabs = TabNavigationController(contacts: people, chats: messages, settings: settings)
        model.screens.tabs = tabs
        return tabs
    }

    func updateUIViewController(_ tabs: TabNavigationController, context: Context) {
        let theme = context.environment.diguesTheme
        tabs.view.tintColor = UIColor(theme.accent)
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

/// The tab controller is the first screen in the stack. Its bar is clipped and moves with the list,
/// including while an interactive pop is held or cancelled. Each tab supplies its own navigation items.
final class TabNavigationController: UINavigationController, UINavigationControllerDelegate, UITabBarControllerDelegate {
    /// The number last put on the app icon, so it is set only when it changes.
    var appBadge: Int?
    let tabs = UITabBarController()
    private let root = UIViewController()
    private let contacts: UINavigationController
    private let chats: UINavigationController
    private let settings: UINavigationController
    private var suspended: [UIViewController: [UIViewController]] = [:]
    private var hiddenForRootMode = false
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

    init(contacts: UINavigationController, chats: UINavigationController, settings: UINavigationController) {
        self.contacts = contacts
        self.chats = chats
        self.settings = settings
        super.init(nibName: nil, bundle: nil)
        tabs.viewControllers = [contacts, chats, settings]
        tabs.selectedViewController = chats
        tabs.delegate = self
        root.addChild(tabs)
        root.view.addSubview(tabs.view)
        tabs.view.frame = root.view.bounds
        tabs.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        tabs.didMove(toParent: root)
        root.title = chats.tabBarItem.title
        setNavigationBarHidden(true, animated: false)
        viewControllers = [root]
        delegate = self
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Use init(contacts:chats:settings:)") }

    func navigationController(
        _ navigationController: UINavigationController, willShow controller: UIViewController,
        animated: Bool
    ) {
        if controller === root, animated, !isNavigationBarHidden, let coordinator = transitionCoordinator,
            let from = coordinator.viewController(forKey: .from), from !== root
        {
            hideBarMovingWith(from, coordinator: coordinator)
        } else if controller !== root, animated, isNavigationBarHidden, let coordinator = transitionCoordinator {
            showBarMovingIn(coordinator: coordinator)
        } else {
            setNavigationBarHidden(controller === root, animated: animated)
        }
    }

    /// An animated hide lets iOS slide the back button and the title apart. A still copy of the bar rides on the
    /// leaving screen instead, which keeps its layout by holding the bar's height as extra safe area.
    private func hideBarMovingWith(_ from: UIViewController, coordinator: UIViewControllerTransitionCoordinator) {
        guard let copy = navigationBar.snapshotView(afterScreenUpdates: false) else {
            setNavigationBarHidden(true, animated: true)
            return
        }
        copy.frame = from.view.convert(navigationBar.bounds, from: navigationBar)
        from.view.addSubview(copy)
        let inset = from.additionalSafeAreaInsets
        from.additionalSafeAreaInsets.top += navigationBar.frame.height
        setNavigationBarHidden(true, animated: false)
        coordinator.animate(alongsideTransition: nil) { [weak self] context in
            copy.removeFromSuperview()
            from.additionalSafeAreaInsets = inset
            if context.isCancelled { self?.setNavigationBarHidden(false, animated: false) }
        }
    }

    /// The bar enters on the push's own curve, so the back button stays on the arriving screen.
    private func showBarMovingIn(coordinator: UIViewControllerTransitionCoordinator) {
        setNavigationBarHidden(false, animated: false)
        navigationBar.transform = CGAffineTransform(translationX: navigationBar.bounds.width, y: 0)
        coordinator.animate { [weak self] _ in
            self?.navigationBar.transform = .identity
        } completion: { [weak self] context in
            guard let self else { return }
            navigationBar.transform = .identity
            // A cancelled back swipe also calls willShow for the screen it stays on; that one keeps its bar.
            if context.isCancelled, topViewController === root { setNavigationBarHidden(true, animated: false) }
        }
    }

    func tabBarController(_ tabBarController: UITabBarController, didSelect tab: UIViewController) {
        root.title = tab.tabBarItem.title
        if let detail = suspended.removeValue(forKey: tab) { setViewControllers([root] + detail, animated: false) }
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
        return topViewController === source && transitionCoordinator?.viewController(forKey: .from) !== source
    }

    /// Only a link can change tabs while a detail is on screen. Keep that detail for the next visit.
    func openLinkedChat(_ detail: UIViewController) {
        let wasAtRoot = topViewController === root
        if let tab = tabs.selectedViewController, tab !== chats, !wasAtRoot {
            suspended[tab] = Array(viewControllers.dropFirst())
        }
        dismiss(animated: false)
        setRootModeHidden(false, animated: false)
        tabs.selectedViewController = chats
        suspended[chats] = nil
        root.title = chats.tabBarItem.title
        setViewControllers([root, detail], animated: wasAtRoot)
    }
}

/// A screen can push only while it is current. An async preload can finish after a back swipe or another tap.
@MainActor final class TabRouter {
    private let model: AppModel
    private let appearance: AppearanceStore
    private weak var source: UIViewController?
    private var preparingChat = false
    let profileSources = ProfileSources()

    init(model: AppModel, appearance: AppearanceStore) {
        self.model = model
        self.appearance = appearance
    }

    private var navigation: TabNavigationController? {
        source?.navigationController as? TabNavigationController
            ?? source?.tabBarController?.navigationController as? TabNavigationController
    }

    private var isCurrent: Bool { source.map { navigation?.isShowing($0) == true } ?? false }

    func host(_ view: some View) -> UIViewController {
        let controller = UIHostingController(
            rootView: view.appEnvironment(model, appearance: appearance).environment(\.tabRouter, self))
        source = controller
        return controller
    }

    private func detail(_ view: some View) -> UIViewController {
        TabRouter(model: model, appearance: appearance).host(view)
    }

    func push<V: View>(_ view: @autoclosure () -> V) {
        guard isCurrent else { return }
        UIApplication.shared.dismissKeyboard()
        navigation?.pushViewController(detail(view()), animated: true)
    }

    func push<V: View>(_ view: @autoclosure () -> V, zoomFrom kind: ProfileSourceKind, needsInitials: Bool) {
        guard isCurrent, let source, let navigation else { return }
        let arrival = ProfileArrival(source: source, sources: profileSources, kind: kind, needsInitials: needsInitials)
        let controller = detail(view().environment(\.profileArrival, arrival))
        UIApplication.shared.dismissKeyboard()
        navigation.pushProfile(controller, arrival: arrival)
    }

    func openChat(_ id: Int, session: CoreSession, accountId: Int, seed: ChatListItem? = nil, messageId: Int? = nil) async {
        guard isCurrent, !preparingChat else { return }
        preparingChat = true
        defer { preparingChat = false }
        let store = await ChatPreload.load(session.client, accountId: accountId, chatId: id, including: messageId)
        guard !Task.isCancelled, case .ready(let activeAccount) = model.phase, activeAccount == accountId else { return }
        push(ChatScreen(session: session, store: store, seed: seed, initialMessageId: messageId))
    }

    /// A link selects Chats and replaces its detail, preserving the other tabs' stacks.
    func openFromTabRoot(_ view: some View) {
        UIApplication.shared.dismissKeyboard()
        navigation?.openLinkedChat(detail(view))
    }

    func returnHere(completion: (() -> Void)? = nil) {
        guard let source, let navigation, navigation.viewControllers.contains(source) else { return }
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
        guard isCurrent else { return }
        navigation?.popViewController(animated: true)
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

    var body: some View {
        Button {
            router?.push(destination())
        } label: {
            HStack {
                HStack { label() }.frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.forward")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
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
