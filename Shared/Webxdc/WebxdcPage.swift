import Chatmail
import UniformTypeIdentifiers
import WebKit

/// One archive origin, website data store and ordered stream of status updates per running app.
@MainActor final class WebxdcPage: NSObject {
    private nonisolated static let scheme = "webxdc"
    private let client: any CoreClient
    private let dataStore: WKWebsiteDataStore?
    private let events: EventDispatcher
    private let accountId: Int
    private let messageId: Int
    fileprivate var archiveHost: String { WebxdcInfo.host(accountId: accountId, messageId: messageId) }
    var onShare: ((WebxdcSharePayload) -> Void)?
    var onExternalLink: ((URL) -> Void)?
    var onFinish: (() -> Void)?
    var onFailure: ((any Error) -> Void)?
    private var allowsInternet = false
    private var bridgeScript = ""
    private var stopped = false
    private var eventToken: UUID?
    /// Built on first use: a configuration is copied when the view is created, so the scheme handler goes in now.
    private(set) lazy var webView: WKWebView = {
        let config = WKWebViewConfiguration()
        config.websiteDataStore =
            dataStore
            ?? WKWebsiteDataStore(
                forIdentifier: WebxdcStore.dataStore(accountId: accountId, messageId: messageId))
        config.setURLSchemeHandler(WebxdcSchemeHandler(self), forURLScheme: Self.scheme)
        config.mediaTypesRequiringUserActionForPlayback = []
        #if os(iOS)
            config.allowsInlineMediaPlayback = true
        #endif
        for handler in WebxdcBridge.Handler.allCases {
            config.userContentController.add(WeakScriptHandler(self), name: handler.rawValue)
        }
        config.userContentController.addUserScript(
            WKUserScript(source: WebxdcBridge.hardening, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        let view = WKWebView(frame: .zero, configuration: config)
        view.navigationDelegate = self
        view.uiDelegate = self
        return view
    }()
    private var schemeTasks: [ObjectIdentifier: Task<Void, Never>] = [:]
    /// Files already read from the archive, for the page's lifetime: scripts and images are asked for again and again.
    private var files: [String: Data] = [:]
    /// A minimized app stays in memory, so its file cache has a budget.
    private var filesSize = 0
    private static let filesBudget = 32 * 1024 * 1024
    /// Status updates go to core one at a time, in the order the app sent them; stopping lets accepted ones finish.
    private var pendingUpdates: [String] = []
    private var updateTask: Task<Void, Never>?

    init(client: any CoreClient, events: EventDispatcher, accountId: Int, messageId: Int, dataStore: WKWebsiteDataStore? = nil) {
        self.dataStore = dataStore
        self.client = client
        self.events = events
        self.accountId = accountId
        self.messageId = messageId
        super.init()
        eventToken = events.register { [weak self] event in
            guard let self, event.contextId == accountId, event.kind == .unknown("WebxdcStatusUpdate") else { return }
            webView.evaluateJavaScript("window.__webxdcUpdate && window.__webxdcUpdate()")
        }
    }

    isolated deinit { cancelTasks() }

    private func cancelTasks() {
        if let eventToken { events.unregister(eventToken) }
        eventToken = nil
        for task in schemeTasks.values { task.cancel() }
    }

    func stop() {
        guard !stopped else { return }
        stopped = true
        cancelTasks()
        webView.stopLoading()
        webView.navigationDelegate = nil
        webView.uiDelegate = nil
        webView.configuration.userContentController.removeAllScriptMessageHandlers()
        webView.loadHTMLString("", baseURL: nil)
    }

    func load(info: WebxdcInfo, href: String? = nil, allowsInternet: Bool) async throws {
        self.allowsInternet = allowsInternet
        files.removeAll()
        filesSize = 0
        let name = await selfName()
        try Task.checkCancellation()
        guard !stopped else { throw CancellationError() }
        bridgeScript = WebxdcBridge.script(info: info, selfName: name)
        let content = webView.configuration.userContentController
        if !allowsInternet {
            let rules = try await WKContentRuleListStore.default().compileContentRuleList(
                forIdentifier: "WebxdcBlockAll", encodedContentRuleList: Self.blockRules)
            try Task.checkCancellation()
            guard !stopped, let rules else { throw CancellationError() }
            content.removeAllContentRuleLists()
            content.add(rules)
        } else {
            content.removeAllContentRuleLists()
        }
        let url = Self.resolveURL(href: href, host: archiveHost)
        webView.load(URLRequest(url: url))
    }

    func navigate(to href: String?) {
        guard !stopped else { return }
        webView.load(URLRequest(url: Self.resolveURL(href: href, host: archiveHost)))
    }

    /// Relative path, query and fragment currently open in the web view, when still on this app's origin.
    var currentHref: String? {
        guard let url = webView.url, url.scheme?.lowercased() == Self.scheme, url.host == archiveHost else { return nil }
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        var path = components?.percentEncodedPath ?? ""
        while path.hasPrefix("/") { path.removeFirst() }
        if path.isEmpty { path = "index.html" }
        var result = path
        if let query = components?.percentEncodedQuery { result += "?\(query)" }
        if let fragment = components?.percentEncodedFragment { result += "#\(fragment)" }
        return result
    }

    /// Resolves an app-relative `href` inside `webxdc://<host>/`, falling back to `index.html` on anything unsafe or malformed.
    nonisolated static func resolveURL(href: String?, host: String) -> URL {
        let base = URL(string: "\(scheme)://\(host)/")!
        let fallback = URL(string: "\(scheme)://\(host)/index.html")!
        guard let raw = href?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return fallback }
        guard raw.unicodeScalars.allSatisfy({ $0.value >= 0x20 && $0.value != 0x7F }) else { return fallback }
        guard !raw.hasPrefix("//"), !raw.contains("\\") else { return fallback }
        if URLComponents(string: raw)?.scheme != nil { return fallback }
        var cleaned = raw
        while cleaned.hasPrefix("/") { cleaned.removeFirst() }
        if cleaned.isEmpty { return fallback }
        // Keep `#hash` and `?query` on `index.html` so same-document navigation doesn't trigger a full reload.
        if cleaned.hasPrefix("#") || cleaned.hasPrefix("?") { cleaned = "index.html" + cleaned }
        let pathPart = cleaned.split(whereSeparator: { $0 == "?" || $0 == "#" }).first.map(String.init) ?? ""
        let decodedPath = pathPart.removingPercentEncoding ?? pathPart
        if decodedPath.split(separator: "/").contains("..") { return fallback }
        let candidate =
            URL(string: cleaned, relativeTo: base)
            ?? Self.percentEncodedRelative(cleaned).flatMap { URL(string: $0, relativeTo: base) }
        guard let url = candidate?.absoluteURL.standardized,
            url.scheme?.lowercased() == scheme, url.host == host
        else { return fallback }
        return url
    }

    /// Encodes path, query and fragment separately so `?` and `#` delimiters are never turned into `%3F` or `%23`.
    private nonisolated static func percentEncodedRelative(_ value: String) -> String? {
        let hashIndex = value.firstIndex(of: "#")
        let beforeHash = hashIndex.map { value[..<$0] } ?? value[...]
        let fragment = hashIndex.map { value[value.index(after: $0)...] }
        let queryIndex = beforeHash.firstIndex(of: "?")
        let path = queryIndex.map { beforeHash[..<$0] } ?? beforeHash
        let query = queryIndex.map { beforeHash[beforeHash.index(after: $0)...] }

        guard let encodedPath = String(path).addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else { return nil }
        var result = encodedPath
        if let query {
            guard let encodedQuery = String(query).addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) else {
                return nil
            }
            result += "?\(encodedQuery)"
        }
        if let fragment {
            guard let encodedFragment = String(fragment).addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed) else {
                return nil
            }
            result += "#\(encodedFragment)"
        }
        return result
    }

    /// Not translated: a localized fallback would tell the app the user's language.
    private func selfName() async -> String {
        let name = try? await client.request("get_config", [accountId, "displayname"], as: String?.self)
        return name.flatMap { $0 }.flatMap { $0.isEmpty ? nil : $0 } ?? "Unnamed"
    }

    /// Everything but the app's own scheme is blocked, except local `blob:` and `data:`: WebKit reads blobs through them.
    private static let blockRules = """
        [{"trigger": {"url-filter": ".*"}, "action": {"type": "block"}},
         {"trigger": {"url-filter": "^\(scheme)://"}, "action": {"type": "ignore-previous-rules"}},
         {"trigger": {"url-filter": "^blob:"}, "action": {"type": "ignore-previous-rules"}},
         {"trigger": {"url-filter": "^data:"}, "action": {"type": "ignore-previous-rules"}}]
        """

    // MARK: Files

    fileprivate func serve(_ task: any WKURLSchemeTask) {
        guard !stopped, let url = task.request.url, url.host == archiveHost else {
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
            if !allowsInternet {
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
        guard !stopped else { return }
        switch handler {
        case .sendStatusUpdate:
            // shortcut: an app that floods updates loses those past 500 or 16 MB queued; core limits the rate anyway.
            let queued = pendingUpdates.reduce(body.utf8.count) { $0 + $1.utf8.count }
            guard pendingUpdates.count < 500, queued <= 16 * 1024 * 1024 else { return }
            pendingUpdates.append(body)
            guard updateTask == nil else { return }
            updateTask = Task { [self] in
                while !pendingUpdates.isEmpty {
                    let update = pendingUpdates.removeFirst()
                    // core drops an update that is too large or too frequent for the app's declared limits; the next goes on.
                    _ = try? await client.request(
                        "send_webxdc_status_update", [accountId, messageId, update, nil as String?], as: CoreNull.self)
                }
                updateTask = nil
            }
        case .sendToChat:
            if let payload = WebxdcSharePayload(json: body) { onShare?(payload) }
        }
    }

    fileprivate func stop(_ task: any WKURLSchemeTask) {
        schemeTasks.removeValue(forKey: ObjectIdentifier(task as AnyObject))?.cancel()
    }
}

private final class WebxdcSchemeHandler: NSObject, WKURLSchemeHandler {
    weak var runner: WebxdcPage?
    init(_ runner: WebxdcPage) { self.runner = runner }

    func webView(_ webView: WKWebView, start task: any WKURLSchemeTask) { runner?.serve(task) }
    func webView(_ webView: WKWebView, stop task: any WKURLSchemeTask) { runner?.stop(task) }
}

/// The user content controller retains its handlers; this keeps the page from keeping the controller alive.
private final class WeakScriptHandler: NSObject, WKScriptMessageHandler {
    weak var target: WebxdcPage?

    init(_ target: WebxdcPage) { self.target = target }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let handler = WebxdcBridge.Handler(rawValue: message.name), let body = message.body as? String else { return }
        guard let target, message.frameInfo.isMainFrame,
            message.frameInfo.request.url?.scheme == "webxdc", message.frameInfo.request.url?.host == target.archiveHost
        else { return }
        target.receive(handler, body: body)
    }
}

extension WebxdcPage: WKNavigationDelegate, WKUIDelegate {
    func webView(
        _ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void
    ) {
        guard let url = navigationAction.request.url else { return decisionHandler(.cancel) }
        switch url.scheme?.lowercased() {
        case Self.scheme:
            decisionHandler(url.host == archiveHost ? .allow : .cancel)
        case "about", "blob", "data":
            // A data: or blob: page in the main frame would run without the app's Content-Security-Policy.
            let mainFrame = navigationAction.targetFrame?.isMainFrame == true
            decisionHandler(mainFrame && url.scheme?.lowercased() != "about" ? .cancel : .allow)
        case "http", "https":
            decisionHandler(.cancel)
            // Only a tapped link may ask; a script setting `location` would raise the sheet with no click.
            if navigationAction.navigationType == .linkActivated { onExternalLink?(url) }
        default:
            decisionHandler(.cancel)
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { onFinish?() }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) { onFailure?(error) }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
        onFailure?(error)
    }

    /// An app from a chat never gets the camera or microphone; WebKit's prompt wouldn't say who asks.
    func webView(
        _ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin, initiatedByFrame frame: WKFrameInfo,
        type: WKMediaCaptureType, decisionHandler: @escaping @MainActor (WKPermissionDecision) -> Void
    ) { decisionHandler(.deny) }

    #if os(iOS)
        func webView(
            _ webView: WKWebView, requestDeviceOrientationAndMotionPermissionFor origin: WKSecurityOrigin,
            initiatedByFrame frame: WKFrameInfo, decisionHandler: @escaping @MainActor (WKPermissionDecision) -> Void
        ) { decisionHandler(.deny) }
    #endif

    /// A tapped `target="_blank"` link opens like any link; `window.open` gets nothing, since WebKit can't say it was clicked.
    func webView(
        _ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        if navigationAction.navigationType == .linkActivated, let url = navigationAction.request.url,
            ["http", "https"].contains(url.scheme?.lowercased())
        {
            onExternalLink?(url)
        }
        return nil
    }
}
