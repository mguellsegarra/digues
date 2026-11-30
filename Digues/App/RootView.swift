import Chatmail
import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(AppearanceStore.self) private var appearance

    var body: some View {
        content
            // Every screen reads `\.diguesTheme`; a fixed theme also forces the matching system appearance.
            .diguesTheme(light: appearance.theme(isDark: false), dark: appearance.theme(isDark: true))
            .preferredColorScheme(appearance.settings.colorScheme)
            // Links tapped anywhere (messages, profiles) reach the model before the system.
            .environment(\.openURL, OpenURLAction { url in
                model.open(url, inApp: true) ? .handled : MessageLinks.isAllowedExternal(url) ? .systemAction : .discarded
            })
            .onOpenURL { model.open($0) }
            .alert(model.linkPrompt?.title ?? "",
                   isPresented: Binding { model.linkPrompt != nil } set: { if !$0 { model.linkPrompt = nil } },
                   presenting: model.linkPrompt) { prompt in
                ForEach(prompt.actions) { action in
                    Button(action.title, role: action.role) { model.run(action) }
                }
                Button(prompt.actions.isEmpty ? "OK" : "Cancel", role: .cancel) {}
            } message: { prompt in
                if let message = prompt.message { Text(message) }
            }
    }

    @ViewBuilder private var content: some View {
        switch model.phase {
        case .starting:
            StartingView()
        case .onboarding:
            OnboardingView()
        case .ready(let accountId):
            if let session = model.session {
                MainTabView(session: session, accountId: accountId)
                    .id(accountId) // a link may switch profiles; start the stores over
            }
        case .failed(let message):
            ContentUnavailableView("Digues couldn’t start", systemImage: "exclamationmark.triangle",
                                   description: Text(message))
        }
    }
}

/// While the core opens: the chat list's plain background, the same colour as the launch screen, so the
/// list arrives complete over it with nothing to swap out.
private struct StartingView: View {
    @Environment(\.diguesTheme) private var theme

    var body: some View {
        theme.chatList.background.ignoresSafeArea()
    }
}

/// Contacts | Chats | Settings. The system tab bar is hidden: each tab's root draws the bar itself
/// (`rootTabBar()`) so it moves with navigation transitions instead of popping in after them.
struct MainTabView: View {
    let session: CoreSession
    let accountId: Int
    @Environment(AppModel.self) private var model
    @State private var selection = RootTab.chats
    @State private var chatList: ChatListStore
    @State private var eventToken: UUID?

    init(session: CoreSession, accountId: Int) {
        self.session = session
        self.accountId = accountId
        _chatList = State(initialValue: ChatListStore(client: session.client, accountId: accountId))
    }

    var body: some View {
        // TabView only contains the tabs (state, lifecycle, accessibility); its own bar stays hidden.
        TabView(selection: $selection) {
            tab(.contacts) { ContactsView(session: session, accountId: accountId) }
            tab(.chats) { ChatListView(session: session, store: chatList) }
            tab(.settings) { SettingsView(client: session.client, accountId: accountId) }
        }
        .toolbarVisibility(.hidden, for: .tabBar) // hidden from the first frame, before each tab applies its own
        .environment(\.rootTabBar,RootTabBarState(selection: $selection, chatsBadge: chatList.unread))
        .onChange(of: model.chatToOpen) { _, chat in if chat != nil { selection = .chats } }
        // Registered for the whole tab view so the Chats badge stays current on every tab.
        .onAppear {
            if eventToken == nil { eventToken = session.events.register { [chatList] in chatList.handle($0) } }
            chatList.reload()
        }
        .onDisappear {
            if let eventToken { session.events.unregister(eventToken) }
            eventToken = nil
        }
    }

    private func tab(_ tab: RootTab, @ViewBuilder content: () -> some View) -> some TabContent<RootTab> {
        Tab(tab.title, systemImage: tab.systemImage, value: tab) {
            content().toolbarVisibility(.hidden, for: .tabBar)
        }
    }
}
