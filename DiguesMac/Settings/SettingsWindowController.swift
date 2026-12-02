import AppKit

/// Single reusable Settings window (⌘,) using macOS toolbar-style tabs.
/// Extendable via `additionalTabProviders` so Appearance or future tabs can plug in cleanly.
@MainActor
final class SettingsWindowController: NSWindowController {
    enum Tab: String {
        case profile
        case appearance
        case notifications
        case privacy
        case relays
        case profiles
        case about
    }

    /// Hook for other modules (such as Appearance) to register extra toolbar tabs before the window is created.
    static var additionalTabProviders: [(index: Int?, build: @MainActor (AppModel) -> NSTabViewItem)] = [
        (1, { _ in AppearanceSettingsViewController.tabItem() })
    ]

    private let model: AppModel
    private let tabs = ResizingTabViewController()
    private var tabItemsById: [Tab: NSTabViewItem] = [:]
    private var onBadgePreferenceChanged: (() -> Void)?

    init(model: AppModel, onBadgePreferenceChanged: (() -> Void)? = nil) {
        self.model = model
        self.onBadgePreferenceChanged = onBadgePreferenceChanged
        let window = DiguesWindow(
            contentRect: NSRect(x: 0, y: 0, width: 540, height: 420),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false)
        window.title = String(localized: "Settings")
        window.isReleasedWhenClosed = false
        window.toolbarStyle = .preference
        window.contentViewController = tabs
        window.center()
        if !Snapshot.isEnabled { window.setFrameAutosaveName("DiguesSettings") }
        super.init(window: window)
        configureTabs()
    }

    required init?(coder: NSCoder) { nil }

    func show(tab: Tab? = nil) {
        if let tab, let item = tabItemsById[tab], let index = tabs.tabViewItems.firstIndex(of: item) {
            tabs.selectedTabViewItemIndex = index
        }
        if Snapshot.isEnabled, let window {
            let right = NSScreen.screens.map(\.frame.maxX).max() ?? 0
            window.setFrameOrigin(NSPoint(x: right + 2000, y: 0))
            window.orderBack(nil)
            print("settings-window \(window.windowNumber)")
            fflush(stdout)
        } else {
            showWindow(nil)
            window?.makeKeyAndOrderFront(nil)
        }
    }

    private func configureTabs() {
        tabs.tabStyle = .toolbar
        tabs.transitionOptions = []

        let profileVC = ProfileSettingsViewController(model: model)
        let notificationsVC = NotificationsSettingsViewController(onBadgePreferenceChanged: onBadgePreferenceChanged)
        let privacyVC = PrivacySettingsViewController(model: model)
        let relaysVC = RelaysSettingsViewController(model: model)
        let profilesVC = ProfilesSettingsViewController(model: model)
        let aboutVC = AboutSettingsViewController()

        let coreTabs: [(Tab, NSViewController, String, String)] = [
            (.profile, profileVC, String(localized: "Profile"), "person.crop.circle"),
            (.notifications, notificationsVC, String(localized: "Notifications"), "bell.badge"),
            (.privacy, privacyVC, String(localized: "Privacy"), "hand.raised"),
            (.relays, relaysVC, String(localized: "Relays"), "server.rack"),
            (.profiles, profilesVC, String(localized: "Profiles"), "person.2.circle"),
            (.about, aboutVC, String(localized: "About"), "info.circle"),
        ]

        var items: [NSTabViewItem] = []
        for (id, controller, title, symbol) in coreTabs {
            let item = NSTabViewItem(viewController: controller)
            item.label = title
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
            tabItemsById[id] = item
            items.append(item)
        }

        // Insert any registered external tabs (e.g. Appearance after Profile).
        for provider in Self.additionalTabProviders {
            let extra = provider.build(model)
            if let raw = extra.identifier as? String, let id = Tab(rawValue: raw) { tabItemsById[id] = extra }
            if let index = provider.index, index >= 0, index <= items.count {
                items.insert(extra, at: index)
            } else {
                items.insert(extra, at: max(0, items.count - 1))
            }
        }

        for item in items {
            tabs.addTabViewItem(item)
        }
    }
}

/// Toolbar-style tab view controller that resizes the Settings window smoothly to each tab's preferred size.
@MainActor
private final class ResizingTabViewController: NSTabViewController {
    override func tabView(_ tabView: NSTabView, didSelect tabViewItem: NSTabViewItem?) {
        super.tabView(tabView, didSelect: tabViewItem)
        guard let item = tabViewItem, let controller = item.viewController else { return }
        if let window = view.window {
            window.title = item.label
            let size = controller.preferredContentSize
            guard size.width > 0, size.height > 0 else { return }
            let contentRect = NSRect(origin: .zero, size: size)
            let newFrameSize = window.frameRect(forContentRect: contentRect).size
            var frame = window.frame
            frame.origin.y += frame.size.height - newFrameSize.height
            frame.size = newFrameSize
            window.setFrame(frame, display: true, animate: true)
        }
    }
}
