import Chatmail
import SwiftUI
import WebKit

/// Runs one webxdc app in a web view that can only reach the app's own files: a `webxdc://` scheme served from the
/// message's archive, network blocked unless the manifest asks for it, and the `window.webxdc` bridge.
@MainActor final class WebxdcViewController: UIViewController {
    private let client: any CoreClient
    private let events: EventDispatcher
    let accountId: Int
    let messageId: Int
    private var href: String?
    private let theme: DiguesTheme
    let model: WebxdcRunnerModel
    weak var dock: WebxdcDock?
    private let page: WebxdcPage
    private var webView: WKWebView { page.webView }
    private let splash: UIHostingController<AnyView>
    private var eventToken: UUID?
    private var startTask: Task<Void, Never>?
    /// Set while the sheet goes away to the dock, so that dismissal keeps the page running.
    private var minimizing = false

    init(
        client: any CoreClient, events: EventDispatcher, accountId: Int, messageId: Int, href: String?, chatName: String,
        fallbackTitle: String, theme: DiguesTheme
    ) {
        page = WebxdcPage(client: client, events: events, accountId: accountId, messageId: messageId)
        self.client = client
        self.events = events
        self.accountId = accountId
        self.messageId = messageId
        self.href = href
        self.theme = theme
        let store = WebxdcStore.shared
        model = WebxdcRunnerModel(
            info: store.info(accountId: accountId, messageId: messageId),
            icon: store.icon(accountId: accountId, messageId: messageId), fallbackTitle: fallbackTitle, chatName: chatName)
        splash = UIHostingController(rootView: AnyView(EmptyView()))
        super.init(nibName: nil, bundle: nil)
    }

    fileprivate func configureSheet() {
        modalPresentationStyle = .pageSheet
        if let sheet = sheetPresentationController {
            let initial = UISheetPresentationController.Detent.Identifier("webxdc")
            sheet.detents = [.custom(identifier: initial) { $0.maximumDetentValue * 0.8 }, .large()]
            sheet.selectedDetentIdentifier = initial
            sheet.prefersGrabberVisible = true
            sheet.prefersScrollingExpandsWhenScrolledToEdge = false
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    isolated deinit {
        if let eventToken { events.unregister(eventToken) }
        startTask?.cancel()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(theme.list.plainBackground)

        let header = UIHostingController(
            rootView: WebxdcHeader(
                model: model, minimize: { [weak self] in self?.minimize() },
                close: { [weak self] in self?.dismiss(animated: true) },
                reload: { [weak self] in self?.reload() },
                openSource: { [weak self] in self?.confirmOpen($0) }
            )
            .environment(\.diguesTheme, theme))
        header.view.backgroundColor = .clear
        splash.rootView = AnyView(WebxdcSplash(model: model).environment(\.diguesTheme, theme))
        splash.view.backgroundColor = .clear

        for child in [header, splash] {
            addChild(child)
            child.view.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(child.view)
            child.didMove(toParent: self)
        }
        webView.translatesAutoresizingMaskIntoConstraints = false
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.scrollView.backgroundColor = .clear
        webView.scrollView.keyboardDismissMode = .interactive
        page.onShare = { [weak self] in self?.share($0) }
        page.onExternalLink = { [weak self] in self?.confirmOpen($0) }
        page.onFinish = { [weak self] in self?.finishLoading() }
        page.onFailure = { [weak self] _ in self?.finishLoading() }
        // Under the splash, ahead of it in z-order, so the page can paint while the splash is still up.
        view.insertSubview(webView, belowSubview: splash.view)

        NSLayoutConstraint.activate([
            header.view.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 12),
            header.view.heightAnchor.constraint(equalToConstant: 60),
            header.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            header.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            webView.topAnchor.constraint(equalTo: header.view.bottomAnchor),
            webView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            webView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            splash.view.topAnchor.constraint(equalTo: webView.topAnchor),
            splash.view.leadingAnchor.constraint(equalTo: webView.leadingAnchor),
            splash.view.trailingAnchor.constraint(equalTo: webView.trailingAnchor),
            splash.view.bottomAnchor.constraint(equalTo: webView.bottomAnchor),
        ])
        webView.alpha = 0

        eventToken = events.register { [weak self] in self?.handle($0) }
        start()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        capturePreview()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isBeingDismissed {
            dock?.didDismiss(self)
            if !minimizing { discard() }
        }
        minimizing = false
    }

    /// A closed runner is never shown again: its page stops, so its scripts can't keep it alive.
    fileprivate func discard() {
        startTask?.cancel()
        page.stop()
    }

    private func capturePreview() {
        guard model.isLoaded, webView.window != nil else { return }
        let generation = loadGeneration
        let configuration = WKSnapshotConfiguration()
        configuration.rect = CGRect(
            origin: .zero, size: CGSize(width: webView.bounds.width, height: min(250, webView.bounds.height)))
        configuration.snapshotWidth = 360
        webView.takeSnapshot(with: configuration) { [weak self] image, _ in
            guard let self, generation == loadGeneration, let image else { return }
            model.preview = image
        }
    }

    fileprivate func minimize(animated: Bool = true, completion: (() -> Void)? = nil) {
        guard !isBeingDismissed else {
            if let coordinator = transitionCoordinator {
                coordinator.animate(alongsideTransition: nil) { _ in completion?() }
            } else {
                completion?()
            }
            return
        }
        let token = dock?.generation
        minimizing = true
        dismiss(animated: animated) {
            if let token, self.dock?.generation == token { self.dock?.minimize(self) }
            completion?()
        }
    }

    /// Navigates an already-created runner to a new `href`; a nil or blank `href` leaves the current screen as is.
    func navigate(to newHref: String?) {
        guard let trimmed = newHref?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return }
        href = trimmed
        guard isViewLoaded else { return }
        if model.isLoaded {
            page.navigate(to: trimmed)
        } else {
            start()
        }
    }

    // MARK: Loading

    private func start() {
        startTask?.cancel()
        startTask = Task { [self] in
            let store = WebxdcStore.shared
            if model.info == nil { await store.load(accountId: accountId, messageId: messageId) }
            guard !Task.isCancelled, let info = store.info(accountId: accountId, messageId: messageId) else { return }
            model.info = info
            model.icon = store.icon(accountId: accountId, messageId: messageId)
            try? await page.load(info: info, href: href)
        }
    }

    private var loadGeneration = 0

    private func reload() {
        href = page.currentHref ?? href
        loadGeneration += 1
        webView.alpha = 0
        model.isLoaded = false
        splash.view.isHidden = false
        splash.view.alpha = 1
        start()
    }

    // MARK: Core events

    private func handle(_ event: CoreEvent) {
        guard event.contextId == accountId, event.kind == .msgsChanged, event.msgId == messageId else { return }
        Task { [self] in
            await WebxdcStore.shared.load(accountId: accountId, messageId: messageId)
            if let info = WebxdcStore.shared.info(accountId: accountId, messageId: messageId) { model.info = info }
        }
    }

    private func share(_ payload: WebxdcSharePayload) {
        guard presentedViewController == nil else { return }
        if payload.name != nil {
            confirmSend(payload)
            return
        }
        // The app wrote the text, so the user reads it before it goes out in their name.
        let sheet = UIAlertController(title: payload.name, message: payload.text, preferredStyle: .actionSheet)
        sheet.addAction(UIAlertAction(title: String(localized: "Forward to…"), style: .default) { _ in self.pickChat(payload) })
        sheet.addAction(
            UIAlertAction(title: String(localized: "Share"), style: .default) { _ in
                self.deliver(payload, chatId: nil)
            })
        sheet.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        sheet.popoverPresentationController?.sourceView = view
        present(sheet, animated: true)
    }

    /// A file the app hands over goes to this app's chat after one tap on Send; the file shows first, as the user sends
    /// it in their name.
    private func confirmSend(_ payload: WebxdcSharePayload) {
        Task {
            let file: URL?
            do { file = try await payload.prepareFile() } catch {
                show(error)
                return
            }
            guard presentedViewController == nil, viewIfLoaded?.window != nil, !isBeingDismissed else {
                if let file { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
                return
            }
            let sheet = UIHostingController(
                rootView: WebxdcSendSheet(
                    chatName: model.chatName, file: file, name: payload.name, text: payload.text,
                    send: { self.sendHere(payload) },
                    forward: { self.dismiss(animated: true) { self.pickChat(payload) } },
                    share: { self.dismiss(animated: true) { self.deliver(payload, chatId: nil) } }
                )
                .environment(\.diguesTheme, theme))
            if let presentation = sheet.sheetPresentationController {
                presentation.detents = [.medium(), .large()]
                presentation.prefersGrabberVisible = true
            }
            present(sheet, animated: true)
        }
    }

    private func sendHere(_ payload: WebxdcSharePayload) {
        dismiss(animated: true)
        Task {
            do {
                let chatId = try await client.getMessage(accountId: accountId, messageId: messageId).chatId
                try await payload.send(client: client, accountId: accountId, chatId: chatId)
            } catch {
                show(error)
            }
        }
    }

    private func show(_ error: any Error) {
        let alert = UIAlertController(title: nil, message: error.localizedDescription, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default))
        if let transition = presentedViewController?.transitionCoordinator {
            transition.animate(alongsideTransition: nil) { _ in self.present(alert, animated: true) }
        } else {
            present(alert, animated: true)
        }
    }

    private func pickChat(_ payload: WebxdcSharePayload) {
        let picker = ChatPicker(client: client, accountId: accountId) { _, chat in
            self.deliver(payload, chatId: chat.id)
        }
        present(
            UIHostingController(
                rootView:
                    picker
                    .environment(\.diguesTheme, theme)
                    .environment(\.modernFontFamily, ModernPalette.activeFontFamily)),
            animated: true)
    }

    private func deliver(_ payload: WebxdcSharePayload, chatId: Int?) {
        Task {
            do {
                if let chatId {
                    try await payload.send(client: client, accountId: accountId, chatId: chatId)
                } else {
                    let file = try await payload.prepareFile()
                    guard let item: Any = file ?? payload.text else { return }
                    let sheet = UIActivityViewController(activityItems: [item], applicationActivities: nil)
                    sheet.completionWithItemsHandler = { _, _, _, _ in
                        if let file { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
                    }
                    sheet.popoverPresentationController?.sourceView = view
                    present(sheet, animated: true)
                }
            } catch {
                show(error)
            }
        }
    }

    // MARK: Links

    private func confirmOpen(_ url: URL) {
        let alert = UIAlertController(
            title: String(localized: "Open this link?"), message: url.absoluteString, preferredStyle: .actionSheet)
        alert.addAction(UIAlertAction(title: String(localized: "Open"), style: .default) { _ in UIApplication.shared.open(url) })
        alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        alert.popoverPresentationController?.sourceView = view
        alert.popoverPresentationController?.sourceRect = CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 1, height: 1)
        present(alert, animated: true)
    }

    private func finishLoading() {
        guard !model.isLoaded else { return }
        let generation = loadGeneration
        if let color = webView.themeColor {
            revealPage(color: color)
            return
        }
        let script = """
            (() => {
              const ctx = document.createElement('canvas').getContext('2d');
              ctx.fillStyle = '#fff';
              ctx.fillRect(0, 0, 1, 1);
              for (const element of [document.documentElement, document.body].filter(Boolean)) {
                ctx.fillStyle = getComputedStyle(element).backgroundColor;
                ctx.fillRect(0, 0, 1, 1);
              }
              return Array.from(ctx.getImageData(0, 0, 1, 1).data);
            })()
            """
        webView.evaluateJavaScript(script, in: nil, in: .defaultClient) { [weak self] result in
            guard let self, generation == loadGeneration, !model.isLoaded else { return }
            if case .success(let value) = result, let rgb = value as? [CGFloat], rgb.count == 4 {
                revealPage(color: UIColor(red: rgb[0] / 255, green: rgb[1] / 255, blue: rgb[2] / 255, alpha: 1))
            } else {
                revealPage(color: webView.underPageBackgroundColor)
            }
        }
    }

    private func revealPage(color: UIColor) {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        if color.getRed(&r, green: &g, blue: &b, alpha: &a), a > 0.95 {
            model.headerBackground = Color(uiColor: color)
            model.headerForeground = 0.299 * r + 0.587 * g + 0.114 * b > 0.55 ? .black : .white
            view.backgroundColor = color
        }
        model.isLoaded = true
        webView.alpha = 1
        capturePreview()
        UIView.animate(withDuration: 0.2) {
            self.splash.view.alpha = 0
        } completion: { _ in
            self.splash.view.isHidden = true
        }
    }
}

@MainActor @Observable final class WebxdcDock {
    private(set) var minimized: [WebxdcViewController] = []
    private(set) weak var presented: WebxdcViewController?
    fileprivate private(set) var generation = 0
    var showsCards = false

    func minimize(_ runner: WebxdcViewController) {
        if presented === runner { presented = nil }
        guard !minimized.contains(runner) else { return }
        minimized.append(runner)
    }

    func didDismiss(_ runner: WebxdcViewController) {
        if presented === runner { presented = nil }
    }

    func close(_ runner: WebxdcViewController) {
        if presented === runner { presented = nil }
        minimized.removeAll { $0 === runner }
        runner.discard()
        if minimized.isEmpty { showsCards = false }
    }

    func reset() {
        generation += 1
        presented = nil
        for runner in minimized { runner.discard() }
        minimized.removeAll()
        showsCards = false
    }

    func expand() {
        if minimized.count == 1, let runner = minimized.first { present(runner) } else { showsCards = !minimized.isEmpty }
    }

    /// Opens or reuses one webxdc instance, navigating to `href` when given and minimizing any other open app first.
    func open(
        client: any CoreClient, events: EventDispatcher, accountId: Int, messageId: Int, href: String?, chatName: String,
        fallbackTitle: String, theme: DiguesTheme
    ) {
        if let active = presented, active.presentingViewController != nil {
            if active.accountId == accountId, active.messageId == messageId {
                active.navigate(to: href)
                return
            }
            let expected = generation
            active.minimize { [weak self] in
                guard let self, self.generation == expected else { return }
                self.openReady(
                    client: client, events: events, accountId: accountId, messageId: messageId, href: href,
                    chatName: chatName, fallbackTitle: fallbackTitle, theme: theme)
            }
            return
        }
        openReady(
            client: client, events: events, accountId: accountId, messageId: messageId, href: href, chatName: chatName,
            fallbackTitle: fallbackTitle, theme: theme)
    }

    /// Minimizes any presented app without animation before a navigation stack reset would otherwise discard it.
    func preservePresentedBeforeNavigation() {
        guard let active = presented, active.presentingViewController != nil else { return }
        active.minimize(animated: false)
    }

    private func openReady(
        client: any CoreClient, events: EventDispatcher, accountId: Int, messageId: Int, href: String?, chatName: String,
        fallbackTitle: String, theme: DiguesTheme
    ) {
        if let existing = minimized.first(where: { $0.accountId == accountId && $0.messageId == messageId }) {
            existing.navigate(to: href)
            present(existing)
            return
        }
        let runner = WebxdcViewController(
            client: client, events: events, accountId: accountId, messageId: messageId, href: href, chatName: chatName,
            fallbackTitle: fallbackTitle, theme: theme)
        present(runner)
    }

    func present(_ runner: WebxdcViewController) {
        guard let presenter = UIApplication.shared.topViewController, !presenter.isBeingDismissed,
            runner.presentingViewController == nil
        else { return }
        showsCards = false
        minimized.removeAll { $0 === runner }
        runner.dock = self
        runner.configureSheet()
        presented = runner
        presenter.present(runner, animated: true)
    }
}

/// What an app asks to send, shown before it goes to the chat.
private struct WebxdcSendSheet: View {
    let chatName: String
    /// The prepared copy; removed when the sheet goes away.
    let file: URL?
    /// Shown as given: the user sends both in their name.
    let name: String?
    let text: String?
    let send: () -> Void
    let forward: () -> Void
    let share: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            Text("Send to \(chatName)").font(DiguesTypography.navTitle).lineLimit(2).multilineTextAlignment(.center)
            preview.frame(width: 160, height: 160)
            if let name {
                Text(verbatim: (name as NSString).lastPathComponent)
                    .font(DiguesFont(size: 13))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            if let text, !text.isEmpty {
                Text(verbatim: text).font(DiguesFont(size: 15)).lineLimit(4).multilineTextAlignment(.center)
            }
            Button("Send", action: send).buttonStyle(.primary)
            HStack(spacing: 24) {
                Button("Send to Another Chat…", action: forward)
                Button("Share", action: share)
            }
            .font(DiguesFont(size: 15))
        }
        .padding(EdgeInsets(top: 28, leading: 30, bottom: 16, trailing: 30))
        .onDisappear {
            guard let file else { return }
            LottieSticker.dropFrames(keysStartingWith: file.path)
            try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
        }
    }

    @ViewBuilder private var preview: some View {
        if let file, file.pathExtension.lowercased() == StickerLibrary.lottieExtension {
            LottieStickerView(path: file.path)
        } else if let file, let image = UIImage.downsampled(contentsOfFile: file.path, maxPixelSize: 480) {
            Image(uiImage: image).resizable().scaledToFit()
        } else {
            Image(systemName: "doc").font(.system(size: 56)).foregroundStyle(.secondary)
        }
    }
}
