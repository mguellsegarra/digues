import Chatmail
import SwiftUI
import UniformTypeIdentifiers
import WebKit

/// Runs one webxdc app in a web view that can only reach the app's own files: a `webxdc://` scheme served from the
/// message's archive, network blocked unless the manifest asks for it, and the `window.webxdc` bridge.
@MainActor final class WebxdcViewController: UIViewController {
    private static let scheme = "webxdc"

    private let client: any CoreClient
    private let events: EventDispatcher
    let accountId: Int
    let messageId: Int
    fileprivate var archiveHost: String { WebxdcInfo.host(accountId: accountId, messageId: messageId) }
    private let href: String?
    private let theme: DiguesTheme
    let model: WebxdcRunnerModel
    weak var dock: WebxdcDock?
    /// Built on first use: a configuration is copied when the view is created, so the scheme handler goes in now.
    private lazy var webView: WKWebView = {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = WKWebsiteDataStore(
            forIdentifier: WebxdcStore.dataStore(accountId: accountId, messageId: messageId))
        config.setURLSchemeHandler(WebxdcSchemeHandler(self), forURLScheme: Self.scheme)
        config.mediaTypesRequiringUserActionForPlayback = []
        config.allowsInlineMediaPlayback = true
        for handler in WebxdcBridge.Handler.allCases {
            config.userContentController.add(WeakScriptHandler(self), name: handler.rawValue)
        }
        config.userContentController.addUserScript(
            WKUserScript(source: WebxdcBridge.hardening, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        return WKWebView(frame: .zero, configuration: config)
    }()
    private let splash: UIHostingController<AnyView>
    private var eventToken: UUID?
    private var startTask: Task<Void, Never>?
    private var schemeTasks: [ObjectIdentifier: Task<Void, Never>] = [:]
    /// Files already read from the archive, for the page's lifetime: scripts and images are asked for again and again.
    private var files: [String: Data] = [:]
    /// A minimized app stays in memory, so its file cache has a budget.
    private var filesSize = 0
    private static let filesBudget = 32 * 1024 * 1024
    /// Status updates go to core one at a time, in the order the app sent them.
    private var pendingUpdates: [String] = []
    private var updateTask: Task<Void, Never>?

    init(
        client: any CoreClient, events: EventDispatcher, accountId: Int, messageId: Int, href: String?, chatName: String,
        fallbackTitle: String, theme: DiguesTheme
    ) {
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
            sheet.delegate = self
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    isolated deinit {
        if let eventToken { events.unregister(eventToken) }
        startTask?.cancel()
        updateTask?.cancel()
        for task in schemeTasks.values { task.cancel() }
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
        webView.navigationDelegate = self
        webView.uiDelegate = self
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

    private func minimize() {
        guard !isBeingDismissed else { return }
        dismiss(animated: true) { self.dock?.minimize(self) }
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
            let name = await selfName()
            guard !Task.isCancelled else { return }
            let isReady = await configure(info: info, selfName: name)
            guard !Task.isCancelled, isReady else { return }
            let base = "\(Self.scheme)://\(archiveHost)/"
            webView.load(URLRequest(url: URL(string: base + (href ?? "index.html")) ?? URL(string: base + "index.html")!))
        }
    }

    /// Not translated: a localized fallback would tell the app the user's language.
    private func selfName() async -> String {
        let name = try? await client.request("get_config", [accountId, "displayname"], as: String?.self)
        return name.flatMap { $0 }.flatMap { $0.isEmpty ? nil : $0 } ?? "Unnamed"
    }

    /// False when the network block can't be installed: the app then doesn't run, rather than run unblocked.
    private func configure(info: WebxdcInfo, selfName: String) async -> Bool {
        let content = webView.configuration.userContentController
        content.removeAllContentRuleLists()
        bridgeScript = WebxdcBridge.script(info: info, selfName: selfName)
        guard !info.internetAccess else { return true }
        guard
            let rules = try? await WKContentRuleListStore.default().compileContentRuleList(
                forIdentifier: "WebxdcBlockAll", encodedContentRuleList: Self.blockRules)
        else { return false }
        content.add(rules)
        return true
    }

    /// Everything but the app's own scheme is blocked.
    private static let blockRules = """
        [{"trigger": {"url-filter": ".*"}, "action": {"type": "block"}},
         {"trigger": {"url-filter": "^\(scheme)://"}, "action": {"type": "ignore-previous-rules"}}]
        """

    private var bridgeScript = ""
    private var loadGeneration = 0

    private func reload() {
        loadGeneration += 1
        files.removeAll()
        filesSize = 0
        webView.alpha = 0
        model.isLoaded = false
        splash.view.isHidden = false
        splash.view.alpha = 1
        start()
    }

    // MARK: Core events

    private func handle(_ event: CoreEvent) {
        guard event.contextId == accountId else { return }
        switch event.kind {
        case .unknown("WebxdcStatusUpdate"):
            // shortcut: the event isn't decoded, so any app's update asks this page for new ones; upgrade with chatmail-swift.
            webView.evaluateJavaScript("window.__webxdcUpdate && window.__webxdcUpdate()")
        case .msgsChanged where event.msgId == messageId:
            Task { [self] in
                await WebxdcStore.shared.load(accountId: accountId, messageId: messageId)
                if let info = WebxdcStore.shared.info(accountId: accountId, messageId: messageId) { model.info = info }
            }
        default:
            break
        }
    }

    // MARK: Files

    fileprivate func serve(_ task: any WKURLSchemeTask) {
        guard let url = task.request.url, url.host == archiveHost else {
            task.didFailWithError(URLError(.noPermissionsToReadFile))
            return
        }
        let key = ObjectIdentifier(task as AnyObject)
        schemeTasks[key] = Task { [self] in
            defer { schemeTasks[key] = nil }
            let path = url.path.isEmpty || url.path == "/" ? "index.html" : url.path
            let (data, type) = await resource(path: path, query: url.query)
            // A stopped task must not be answered.
            guard !Task.isCancelled else { return }
            var headers = ["Content-Type": type, "Content-Length": "\(data?.count ?? 0)"]
            if model.info?.internetAccess != true {
                headers["Content-Security-Policy"] = """
                    default-src 'self'; style-src 'self' 'unsafe-inline' blob:; font-src 'self' data: blob:; \
                    script-src 'self' 'unsafe-inline' 'unsafe-eval' blob:; connect-src 'self' data: blob:; \
                    img-src 'self' data: blob:; media-src 'self' data: blob:; object-src 'none'
                    """
            }
            guard
                let response = HTTPURLResponse(
                    url: url, statusCode: data == nil ? 404 : 200, httpVersion: "HTTP/1.1", headerFields: headers)
            else { return }
            task.didReceive(response)
            task.didReceive(data ?? Data())
            task.didFinish()
        }
    }

    private func resource(path: String, query: String?) async -> (Data?, String) {
        if path.hasSuffix("webxdc-update.json") {
            let serial = Int(query ?? "") ?? 0
            let json = try? await client.request(
                "get_webxdc_status_updates", [accountId, messageId, serial], as: String.self)
            return (Data((json ?? "[]").utf8), "application/json; charset=utf-8")
        }
        if path.hasSuffix("/webxdc.js") || path == "webxdc.js" {
            return (Data(bridgeScript.utf8), "text/javascript; charset=utf-8")
        }
        let type = Self.mimeType(for: path)
        if let cached = files[path] { return (cached, type) }
        guard let data = try? await client.webxdcBlob(accountId: accountId, messageId: messageId, path: path) else {
            return (nil, type)
        }
        if filesSize + data.count <= Self.filesBudget {
            files[path] = data
            filesSize += data.count
        }
        return (data, type)
    }

    private static let mimeOverrides = [
        "js": "text/javascript", "mjs": "text/javascript", "wasm": "application/wasm", "json": "application/json",
        "svg": "image/svg+xml", "html": "text/html; charset=utf-8", "css": "text/css",
    ]

    private static func mimeType(for path: String) -> String {
        let ext = (path as NSString).pathExtension.lowercased()
        return mimeOverrides[ext] ?? UTType(filenameExtension: ext)?.preferredMIMEType ?? "application/octet-stream"
    }

    // MARK: Page messages

    fileprivate func receive(_ handler: WebxdcBridge.Handler, body: String) {
        switch handler {
        case .sendStatusUpdate:
            // shortcut: an app that floods updates loses those past 500 or 16 MB queued; core limits the rate anyway.
            let queued = pendingUpdates.reduce(body.utf8.count) { $0 + $1.utf8.count }
            guard pendingUpdates.count < 500, queued <= 16 * 1024 * 1024 else { return }
            pendingUpdates.append(body)
            guard updateTask == nil else { return }
            updateTask = Task { [self] in
                while !pendingUpdates.isEmpty, !Task.isCancelled {
                    let update = pendingUpdates.removeFirst()
                    // core drops an update that is too large or too frequent for the app's declared limits; the next goes on.
                    _ = try? await client.request(
                        "send_webxdc_status_update", [accountId, messageId, update, nil as String?], as: Int?.self)
                }
                updateTask = nil
            }
        case .sendToChat:
            share(body)
        }
    }

    private struct SharePayload: Decodable, Sendable {
        let text: String?
        let name: String?
        let base64: String?

        /// About 64 MB once decoded.
        static let base64Limit = 88 * 1024 * 1024

        @concurrent func prepareFile() async throws -> URL? {
            guard let name else { return nil }
            let filename = (name as NSString).lastPathComponent
            guard let base64, base64.utf8.count <= Self.base64Limit else { throw CocoaError(.fileReadTooLarge) }
            guard !["", "/", ".", ".."].contains(filename), let data = Data(base64Encoded: base64)
            else { throw CocoaError(.fileReadCorruptFile) }
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            let file = folder.appendingPathComponent(filename)
            do { try data.write(to: file) } catch {
                try? FileManager.default.removeItem(at: folder)
                throw error
            }
            return file
        }
    }

    private func share(_ json: String) {
        guard presentedViewController == nil,
            let payload = try? JSONDecoder().decode(SharePayload.self, from: Data(json.utf8)),
            payload.name != nil || payload.text?.isEmpty == false
        else { return }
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

    private func pickChat(_ payload: SharePayload) {
        let picker = ChatPicker(client: client, accountId: accountId) { chatId in
            self.deliver(payload, chatId: chatId)
        }
        present(UIHostingController(rootView: picker.environment(\.diguesTheme, theme)), animated: true)
    }

    private func deliver(_ payload: SharePayload, chatId: Int?) {
        Task {
            do {
                let file = try await payload.prepareFile()
                if let chatId {
                    defer { if let file { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) } }
                    var clean: URL?
                    if let file { clean = try await ImageMetadata.cleanCopy(of: file, viewtype: "File") }
                    defer { if let clean { ImageMetadata.discard(clean) } }
                    _ = try await client.sendMsg(
                        accountId: accountId, chatId: chatId,
                        data: MessageData(
                            text: payload.text, viewtype: file == nil ? nil : "File", file: (clean ?? file)?.path,
                            filename: file?.lastPathComponent))
                } else if let item: Any = file ?? payload.text {
                    let sheet = UIActivityViewController(activityItems: [item], applicationActivities: nil)
                    sheet.completionWithItemsHandler = { _, _, _, _ in
                        if let file { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
                    }
                    sheet.popoverPresentationController?.sourceView = view
                    present(sheet, animated: true)
                }
            } catch {
                let alert = UIAlertController(title: nil, message: error.localizedDescription, preferredStyle: .alert)
                alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default))
                if let transition = presentedViewController?.transitionCoordinator {
                    transition.animate(alongsideTransition: nil) { _ in self.present(alert, animated: true) }
                } else {
                    present(alert, animated: true)
                }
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

extension WebxdcViewController: WKNavigationDelegate, WKUIDelegate {
    func webView(
        _ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void
    ) {
        guard let url = navigationAction.request.url else { return decisionHandler(.cancel) }
        switch url.scheme?.lowercased() {
        case Self.scheme:
            decisionHandler(url.host == archiveHost ? .allow : .cancel)
        case "about", "blob", "data":
            // A data: page in the main frame would run without the app's Content-Security-Policy.
            let mainFrame = navigationAction.targetFrame?.isMainFrame == true
            decisionHandler(mainFrame && url.scheme?.lowercased() == "data" ? .cancel : .allow)
        case "http", "https":
            decisionHandler(.cancel)
            confirmOpen(url)
        default:
            decisionHandler(.cancel)
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { finishLoading() }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) { finishLoading() }

    /// `target="_blank"` and `window.open` are links, not new windows.
    func webView(
        _ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        if let url = navigationAction.request.url, ["http", "https"].contains(url.scheme?.lowercased()) { confirmOpen(url) }
        return nil
    }
}

extension WebxdcViewController: UISheetPresentationControllerDelegate {
    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        dock?.minimize(self)
    }

    fileprivate func stop(_ task: any WKURLSchemeTask) {
        schemeTasks.removeValue(forKey: ObjectIdentifier(task as AnyObject))?.cancel()
    }
}

private final class WebxdcSchemeHandler: NSObject, WKURLSchemeHandler {
    weak var runner: WebxdcViewController?
    init(_ runner: WebxdcViewController) { self.runner = runner }

    func webView(_ webView: WKWebView, start task: any WKURLSchemeTask) { runner?.serve(task) }
    func webView(_ webView: WKWebView, stop task: any WKURLSchemeTask) { runner?.stop(task) }
}

@MainActor @Observable final class WebxdcDock {
    private(set) var minimized: [WebxdcViewController] = []
    var showsCards = false

    func minimize(_ runner: WebxdcViewController) {
        guard !minimized.contains(runner) else { return }
        minimized.append(runner)
    }

    func close(_ runner: WebxdcViewController) {
        minimized.removeAll { $0 === runner }
        if minimized.isEmpty { showsCards = false }
    }

    func reset() {
        minimized.removeAll()
        showsCards = false
    }

    func expand() {
        if minimized.count == 1, let runner = minimized.first { present(runner) } else { showsCards = !minimized.isEmpty }
    }

    func present(_ runner: WebxdcViewController) {
        guard let presenter = UIApplication.shared.topViewController, !presenter.isBeingDismissed,
            runner.presentingViewController == nil
        else { return }
        showsCards = false
        close(runner)
        runner.dock = self
        runner.configureSheet()
        presenter.present(runner, animated: true)
    }
}

/// The user content controller retains its handlers; this keeps the page from keeping the controller alive.
private final class WeakScriptHandler: NSObject, WKScriptMessageHandler {
    weak var target: WebxdcViewController?

    init(_ target: WebxdcViewController) { self.target = target }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let handler = WebxdcBridge.Handler(rawValue: message.name), let body = message.body as? String else { return }
        guard let target, message.frameInfo.isMainFrame,
            message.frameInfo.request.url?.scheme == "webxdc", message.frameInfo.request.url?.host == target.archiveHost
        else { return }
        target.receive(handler, body: body)
    }
}
