import AppKit
import Chatmail
import WebKit

@MainActor final class WebxdcWindow: NSWindowController, NSWindowDelegate {
    private static var instances: [WebxdcStore.Key: WebxdcWindow] = [:]
    private let key: WebxdcStore.Key
    private let session: CoreSession
    private let page: WebxdcPage
    private var startTask: Task<Void, Never>?
    private var shareTask: Task<Void, Never>?

    @discardableResult
    static func open(session: CoreSession, accountId: Int, message: ChatMessage, dataStore: WKWebsiteDataStore? = nil)
        -> WebxdcWindow
    {
        let key = WebxdcStore.Key(accountId: accountId, messageId: message.id)
        if let existing = instances[key] {
            existing.present()
            return existing
        }
        let controller = WebxdcWindow(
            key: key, session: session, fallback: WebxdcBubble.fallbackTitle(message), dataStore: dataStore)
        instances[key] = controller
        controller.present()
        return controller
    }

    static func close(_ key: WebxdcStore.Key) { instances[key]?.close() }

    static func closeAll() {
        for controller in instances.values { controller.close() }
    }

    private init(key: WebxdcStore.Key, session: CoreSession, fallback: String, dataStore: WKWebsiteDataStore?) {
        self.key = key
        self.session = session
        page = WebxdcPage(
            client: session.client, events: session.macEvents, accountId: key.accountId, messageId: key.messageId,
            dataStore: dataStore)
        let window = DiguesWindow(
            contentRect: CGRect(x: 0, y: 0, width: 580, height: 480),
            styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.contentMinSize = CGSize(width: 260, height: 200)
        window.isReleasedWhenClosed = false
        let store = WebxdcStore.shared
        window.title = store.info(accountId: key.accountId, messageId: key.messageId)?.name ?? fallback
        window.center()
        super.init(window: window)
        window.delegate = self
        let view = page.webView
        window.contentView = view
        let spinner = NSProgressIndicator()
        spinner.style = .spinning
        spinner.controlSize = .regular
        spinner.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(spinner)
        NSLayoutConstraint.activate([
            spinner.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: view.centerYAnchor),
        ])
        spinner.startAnimation(nil)
        page.onFinish = { [weak spinner] in spinner?.removeFromSuperview() }
        page.onExternalLink = { [weak self] in self?.confirmOpen($0) }
        page.onShare = { [weak self] in self?.share($0) }
        page.onFailure = { [weak self, weak spinner] error in
            spinner?.removeFromSuperview()
            self?.showError(error)
        }
        startTask = Task { [weak self, page] in
            do {
                let info: WebxdcInfo
                if let cached = store.info(accountId: key.accountId, messageId: key.messageId) {
                    info = cached
                } else {
                    info = try await session.client.request(
                        "get_webxdc_info", [key.accountId, key.messageId], as: WebxdcInfo.self)
                }
                try Task.checkCancellation()
                self?.window?.title = info.name
                try await page.load(info: info, allowsInternet: false)
            } catch {
                if !Task.isCancelled { page.onFailure?(error) }
            }
        }
    }

    required init?(coder: NSCoder) { nil }

    private func present() {
        guard let window else { return }
        if Snapshot.isEnabled {
            window.setFrameOrigin(CGPoint(x: (NSScreen.screens.map(\.frame.maxX).max() ?? 0) + 2000, y: 0))
            window.orderBack(nil)
        } else {
            window.makeKeyAndOrderFront(nil)
        }
    }

    func windowWillClose(_ notification: Notification) {
        Self.instances[key] = nil
        startTask?.cancel()
        shareTask?.cancel()
        page.stop()
        window?.contentView = nil
    }

    private func confirmOpen(_ url: URL) {
        guard let window, window.attachedSheet == nil else { return }
        let alert = NSAlert()
        alert.messageText = String(localized: "Open this link?")
        alert.informativeText = url.absoluteString
        alert.addButton(withTitle: String(localized: "Open"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        alert.beginSheetModal(for: window) { [weak self] response in
            if response == .alertFirstButtonReturn, self?.window?.isVisible == true { SystemActions.open(url) }
        }
    }

    private func share(_ payload: WebxdcSharePayload) {
        guard shareTask == nil, window?.attachedSheet == nil else { return }
        shareTask = Task { [self] in
            defer { shareTask = nil }
            do {
                let chats = try await ChatRecipientPicker.choices(client: session.client, accountId: key.accountId)
                guard !Task.isCancelled, let window, window.attachedSheet == nil else { return }
                let preview = [payload.name.map { ($0 as NSString).lastPathComponent }, payload.text].compactMap { $0 }.joined(
                    separator: "\n")
                let choices = ChatRecipientChoices(client: session.client, accountId: key.accountId, chats: chats)
                ChatRecipientPicker.present(choices, in: window, preview: preview) { [weak self] _, chatId in
                    guard let self, self.window?.isVisible == true else { return }
                    shareTask = Task {
                        defer { shareTask = nil }
                        do { try await payload.send(client: session.client, accountId: key.accountId, chatId: chatId) } catch {
                            if !Task.isCancelled { showError(error) }
                        }
                    }
                }
            } catch { if !Task.isCancelled { showError(error) } }
        }
    }

    private func showError(_ error: any Error) {
        guard let window, window.attachedSheet == nil else { return }
        NSAlert(error: error).beginSheetModal(for: window)
    }
}

extension WebxdcPage {
    func webView(
        _ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters, initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping @MainActor ([URL]?) -> Void
    ) {
        guard let window = webView.window, window.attachedSheet == nil else { return completionHandler(nil) }
        let picker = NSOpenPanel()
        picker.allowsMultipleSelection = parameters.allowsMultipleSelection
        picker.beginSheetModal(for: window) { answer in completionHandler(answer == .OK ? picker.urls : nil) }
    }
}
