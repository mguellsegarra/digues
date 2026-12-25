import Chatmail
import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(AppearanceStore.self) private var appearance

    @State private var document: WebxdcDocument?
    @State private var selection: (file: WebxdcDocument, chat: PendingChat)?
    @State private var sendTask: Task<Void, Never>?
    @State private var mainContentReady = false
    @State private var splashDismissed = false
    @State private var launchGeneration = 0

    private var isSplashReadyToExit: Bool {
        switch model.phase {
        case .starting: false
        case .ready: mainContentReady
        case .onboarding, .failed: true
        }
    }

    var body: some View {
        ZStack {
            content
                .accessibilityHidden(!splashDismissed)
            if !splashDismissed {
                let generation = launchGeneration
                LaunchSplashView(isReady: isSplashReadyToExit) {
                    guard generation == launchGeneration else { return }
                    splashDismissed = true
                }
                .id(generation)
                .zIndex(1)
            }
        }
        .onChange(of: model.phase) { _, phase in
            guard phase == .starting else { return }
            launchGeneration += 1
            mainContentReady = false
            splashDismissed = false
        }
        .sheet(
            item: Binding {
                model.addProfile
            } set: {
                if $0 == nil { model.cancelAddProfile() }
            }
        ) { request in
            AddProfileSheet(request: request)
        }
        .preferredColorScheme(appearance.settings.colorScheme)
        .appEnvironment(model, appearance: appearance)
        .onOpenURL { url in
            if let file = WebxdcDocument(url) {
                model.screens.webxdcDock.preservePresentedBeforeNavigation()
                document = file
            } else {
                model.open(url)
            }
        }
        .linkPromptAlert(model)
        .alert(
            "Call Failed",
            isPresented: Binding {
                model.calls.failure != nil
            } set: {
                if !$0 { model.calls.failure = nil }
            }
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.calls.failure ?? "")
        }
    }

    private func send(_ file: WebxdcDocument, to chat: PendingChat) {
        guard let client = model.client, model.phase == .ready(accountId: chat.accountId) else { return }
        sendTask?.cancel()
        sendTask = Task {
            do {
                let target = try await file.send(client: client, accountId: chat.accountId, chatId: chat.chatId)
                guard !Task.isCancelled, model.phase == .ready(accountId: chat.accountId) else { return }
                model.requestOpenChat(target)
            } catch {
                guard !Task.isCancelled, model.phase == .ready(accountId: chat.accountId) else { return }
                model.linkPrompt = LinkPrompt(title: String(localized: "Couldn’t Send"), message: error.localizedDescription)
            }
        }
    }

    @ViewBuilder private var content: some View {
        switch model.phase {
        case .starting:
            LaunchBackgroundPlaceholder()
        case .onboarding:
            WelcomeFlowView()
        case .ready(let accountId):
            if let session = model.session {
                MainTabView(
                    model: model, appearance: appearance, session: session, accountId: accountId,
                    onReady: { mainContentReady = true }
                )
                .sheet(
                    item: $document,
                    onDismiss: {
                        if let selection {
                            self.selection = nil
                            send(selection.file, to: selection.chat)
                        }
                    }
                ) { file in
                    ChatPicker(client: session.client, accountId: accountId, filename: file.url.lastPathComponent) {
                        account, chat in
                        selection = (file, PendingChat(accountId: account, chatId: chat.id))
                    }
                }
                .id(accountId)  // another profile gets its own tabs and stores
                .overlay {
                    if model.showsWelcome, let client = model.client {
                        WelcomeFinishView(client: client, accountId: accountId).transition(.move(edge: .bottom))
                    }
                }
            }
        case .failed(let message):
            ContentUnavailableView(
                "Digues couldn’t start", systemImage: "exclamationmark.triangle",
                description: Text(message))
        }
    }
}

extension View {
    /// The confirmation for an opened link or scanned invite (`AppModel.linkPrompt`).
    func linkPromptAlert(_ model: AppModel) -> some View {
        alert(
            model.linkPrompt?.title ?? "",
            isPresented: Binding {
                model.linkPrompt != nil
            } set: {
                if !$0 { model.linkPrompt = nil }
            },
            presenting: model.linkPrompt
        ) { prompt in
            ForEach(prompt.actions) { action in
                Button(action.title, role: action.role) { model.run(action) }
            }
            Button(prompt.actions.isEmpty ? "OK" : "Cancel", role: .cancel) {}
        } message: { prompt in
            if let message = prompt.message { Text(message) }
        }
    }

    /// Each UIKit host starts a new SwiftUI tree. Give it the same live settings and link handler as the window.
    func appEnvironment(_ model: AppModel, appearance: AppearanceStore) -> some View {
        appearanceTheme()
            .font(DiguesTypography.listRowTitle)
            .environment(appearance)
            .environment(model)
            .environment(
                \.openURL,
                OpenURLAction { url in
                    if model.open(url, inApp: true) { return .handled }
                    if ["http", "https"].contains(url.scheme?.lowercased()) {
                        SystemActions.openWeb(url)
                        return .handled
                    }
                    return MessageLinks.isAllowedExternal(url) ? .systemAction : .discarded
                })
    }

    func appearanceTheme(chat: String? = nil) -> some View {
        modifier(ActiveAppearance(chat: chat, forcesChatTheme: false))
    }

    func chatPreviewTheme(chat: String? = nil) -> some View {
        modifier(ActiveAppearance(chat: chat, forcesChatTheme: true))
    }
}

private struct ActiveAppearance: ViewModifier {
    let chat: String?
    let forcesChatTheme: Bool
    @Environment(AppearanceStore.self) private var appearance

    func body(content: Content) -> some View {
        let light =
            forcesChatTheme ? appearance.chatTheme(isDark: false, chat: chat) : appearance.theme(isDark: false, chat: chat)
        let dark = forcesChatTheme ? appearance.chatTheme(isDark: true, chat: chat) : appearance.theme(isDark: true, chat: chat)
        content
            .diguesTheme(light: light, dark: dark)
    }
}

private struct MainTabView: View {
    let model: AppModel
    let session: CoreSession
    let onReady: () -> Void
    @State private var chats: ChatListStore
    @State private var contacts: ContactsStore
    @State private var folders: ChatFolderStore
    @State private var profile: SettingsProfile?
    @State private var keyboard = KeyboardHold()
    @State private var chatRouter: TabRouter
    private struct PushRelayPromptKey: Equatable {
        let accountId: Int
        let authorized: Bool
        let scenePhase: ScenePhase?
    }

    private struct PushRelayPromptPresentation: Identifiable {
        let id = UUID()
        let state: ChatmailRelay.PushRelayState
        let transports: [String]
        let primaryAddress: String?
    }

    @State private var pushRelayPrompt: PushRelayPromptPresentation?
    @Environment(\.diguesTheme) private var theme

    init(
        model: AppModel, appearance: AppearanceStore, session: CoreSession, accountId: Int,
        onReady: @escaping () -> Void
    ) {
        self.model = model
        self.session = session
        self.onReady = onReady
        // A switch brings its stores loaded, so the tabs show in the first frame; a launch loads them here.
        let prepared = model.screens.prepared.flatMap { $0.accountId == accountId ? $0 : nil }
        _chats = State(initialValue: prepared?.chats ?? ChatListStore(client: session.client, accountId: accountId))
        _contacts = State(initialValue: prepared?.contacts ?? ContactsStore(client: session.client, accountId: accountId))
        _folders = State(
            initialValue: ChatFolderStore(accountId: accountId, profileAddress: prepared?.profile.address))
        _profile = State(initialValue: prepared?.profile)
        _chatRouter = State(initialValue: TabRouter(model: model, appearance: appearance))
    }

    private var isContentLoaded: Bool {
        profile != nil && contacts.isLoaded && (chats.isLoaded || chats.error != nil)
    }

    var body: some View {
        Group {
            if let profile = Binding($profile), contacts.isLoaded, chats.isLoaded || chats.error != nil {
                VStack(spacing: 0) {
                    SystemTabs(
                        session: session, chats: chats, contacts: contacts, folders: folders, profile: profile,
                        chatRouter: chatRouter, unread: chats.unread,
                        otherProfilesUnread: model.profiles.unread(outside: chats.accountId)
                    )
                    .ignoresSafeArea()
                    .task(id: model.chatToOpen) {
                        guard let chat = model.chatToOpen, chat.accountId == chats.accountId else { return }
                        let isLocked = ChatLockPreferences.isLocked(accountId: chat.accountId, chatId: chat.chatId)
                        if isLocked {
                            while model.scenePhase != .active {
                                do { try await Task.sleep(for: .milliseconds(50)) } catch { return }
                            }
                            guard model.chatToOpen == chat, model.phase == .ready(accountId: chat.accountId) else { return }
                            do {
                                try await DeviceOwner.confirm(String(localized: "Unlock this chat"))
                            } catch {
                                if model.chatToOpen == chat { model.chatToOpen = nil }
                                return
                            }
                            guard !Task.isCancelled, model.chatToOpen == chat, model.phase == .ready(accountId: chat.accountId)
                            else { return }
                        }
                        let store = await ChatPreload.load(
                            session.client, accountId: chat.accountId, chatId: chat.chatId, including: chat.messageId)
                        let webxdcTarget: (message: ChatMessage, href: String?)? =
                            if let pending = chat.webxdc {
                                await resolvePendingWebxdc(pending, accountId: chat.accountId, chatId: chat.chatId)
                            } else {
                                nil
                            }
                        guard !Task.isCancelled, model.chatToOpen == chat, model.phase == .ready(accountId: chat.accountId)
                        else { return }
                        if isLocked || ChatLockPreferences.isLocked(accountId: chat.accountId, chatId: chat.chatId) {
                            guard model.scenePhase != .background else {
                                model.chatToOpen = nil
                                return
                            }
                            PrivacyCover.markLockedChatOpen(accountId: chat.accountId, chatId: chat.chatId)
                        }
                        model.chatToOpen = nil
                        let dock = model.screens.webxdcDock
                        // Already showing the exact webxdc instance: navigate in place without tearing down the sheet.
                        if let webxdcTarget, let active = dock.presented, active.presentingViewController != nil,
                            active.accountId == chat.accountId, active.messageId == webxdcTarget.message.id
                        {
                            active.navigate(to: webxdcTarget.href)
                            return
                        }
                        // Preserve any other presented webxdc app in the dock before `openFromTabRoot` dismisses modals.
                        dock.preservePresentedBeforeNavigation()
                        chatRouter.openFromTabRoot(
                            ChatScreen(
                                session: session, store: store, seed: chats.item(chat.chatId),
                                initialMessageId: chat.messageId))
                        if let webxdcTarget {
                            WebxdcStore.shared.attach(client: session.client, events: session.events)
                            dock.open(
                                client: session.client, events: session.events, accountId: chat.accountId,
                                messageId: webxdcTarget.message.id, href: webxdcTarget.href,
                                chatName: store.chat?.name ?? chats.item(chat.chatId)?.name ?? "",
                                fallbackTitle: (webxdcTarget.message.fileName as NSString?)?.deletingPathExtension ?? "",
                                theme: theme)
                        }
                    }
                    if let runner = model.screens.webxdcDock.minimized.last, !keyboard.isPresented,
                        !KeyboardHold.anyPanel.shown
                    {
                        WebxdcMinimizedBar(runner: runner, dock: model.screens.webxdcDock)
                    }
                }
                .overlay {
                    if model.screens.webxdcDock.showsCards {
                        WebxdcCards(dock: model.screens.webxdcDock)
                    }
                }
            } else {
                LaunchBackgroundPlaceholder()
            }
        }
        .onChange(of: isContentLoaded, initial: true) { _, loaded in
            if loaded { onReady() }
        }
        .coreEvents(session.events) { [chats, contacts] event in
            chats.handle(event)
            contacts.handle(event)
        }
        .onAppear {
            chats.reload()
            contacts.reload()
            chats.refreshConnectivity()
        }
        .onChange(of: model.ioStarts) { chats.reload() }
        // The share extension writes to the same profiles from its own process, without events reaching this one.
        .onChange(of: model.scenePhase) { _, phase in
            if phase == .active {
                chats.reload()
                contacts.reload()
                folders.syncNow()
                Task {
                    await PushToken.registerCurrentTokenIfNeeded(
                        client: session.client, authorized: model.notificationsAuthorized)
                }
            }
        }
        .task {
            if profile == nil { profile = await SettingsProfile.load(session.client, accountId: chats.accountId) }
            folders.updateProfileAddress(profile?.address)
            folders.syncNow()
            await PushToken.registerCurrentTokenIfNeeded(
                client: session.client, authorized: model.notificationsAuthorized)
        }
        .task(
            id: PushRelayPromptKey(
                accountId: chats.accountId, authorized: model.notificationsAuthorized, scenePhase: model.scenePhase)
        ) {
            await checkPushRelayPrompt(accountId: chats.accountId)
        }
        .sheet(item: $pushRelayPrompt) { prompt in
            PushRelaySheet(
                client: session.client,
                accountId: chats.accountId,
                initialState: prompt.state,
                initialTransports: prompt.transports,
                initialPrimaryAddress: prompt.primaryAddress,
                isAutomatic: true)
        }
    }

    private func canPresentPushRelayPrompt(accountId: Int) -> Bool {
        model.notificationsAuthorized && NotificationPreferences.isEnabled()
            && !SyncPause.shared.isOn && model.scenePhase == .active
            && !model.showsWelcome && model.linkPrompt == nil && model.addProfile == nil
            && model.calls.call == nil && !model.screens.webxdcDock.showsCards
            && model.phase == .ready(accountId: accountId)
            && UIApplication.shared.activeWindow?.rootViewController?.presentedViewController == nil
    }

    private func checkPushRelayPrompt(accountId: Int) async {
        guard model.notificationsAuthorized, model.scenePhase == .active else { return }
        // Give the initial UI and sync a moment to settle so we don't interrupt launch or modals.
        do { try await Task.sleep(for: .seconds(1.5)) } catch { return }
        guard canPresentPushRelayPrompt(accountId: accountId) else { return }
        guard let transports = try? await session.client.listTransports(accountId: accountId) else { return }
        guard !Task.isCancelled, canPresentPushRelayPrompt(accountId: accountId) else { return }
        let addresses = transports.map(\.addr)
        let state = ChatmailRelay.pushRelayState(for: addresses)
        guard state != .notNeeded else { return }
        guard await PushRelayPrompt.shouldPrompt(client: session.client, accountId: accountId) else { return }
        guard !Task.isCancelled, canPresentPushRelayPrompt(accountId: accountId) else { return }
        let primary = try? await session.client.getConfig(accountId: accountId, key: "configured_addr")
        guard !Task.isCancelled, canPresentPushRelayPrompt(accountId: accountId) else { return }
        pushRelayPrompt = PushRelayPromptPresentation(state: state, transports: addresses, primaryAddress: primary)
    }

    private func resolvePendingWebxdc(
        _ pending: PendingWebxdc, accountId: Int, chatId: Int
    ) async -> (message: ChatMessage, href: String?)? {
        guard let raw = try? await session.client.getMessage(accountId: accountId, messageId: pending.messageId) else {
            return nil
        }
        var target = raw
        var href = pending.href
        if raw.systemMessageType == "WebxdcInfoMessage" {
            if href == nil {
                href = try? await session.client.request("get_webxdc_href", [accountId, raw.id], as: String?.self)
            }
            guard let parentId = raw.parentId,
                let parent = try? await session.client.getMessage(accountId: accountId, messageId: parentId)
            else { return nil }
            target = parent
        }
        guard target.chatId == chatId, target.viewType == "Webxdc",
            target.downloadState != "Available", target.downloadState != "Failure"
        else { return nil }
        return (target, href)
    }
}

/// Keeps the launch backdrop behind the animated splash (or during an unprepared profile load).
private struct LaunchBackgroundPlaceholder: View {
    var body: some View {
        Image("LaunchBackground")
            .resizable()
            .ignoresSafeArea()
            .accessibilityHidden(true)
    }
}
