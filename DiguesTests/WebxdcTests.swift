import Chatmail
import Foundation
import Testing
import WebKit

@testable import Digues

struct WebxdcTests {
    @Test(arguments: ["https://example.org/app.xdc", "file:///app.zip", "file:///app.xdc.txt"])
    func ignoresNonDocumentURLs(_ value: String) throws {
        let url = try #require(URL(string: value))
        #expect(WebxdcDocument(url) == nil)
    }

    @Test(arguments: ["directory", "symlink", "private"])
    func rejectsNonDocumentsAndPrivateFiles(_ kind: String) async throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        let inbox = folder.appending(path: "Inbox", directoryHint: .isDirectory)
        let files = FileManager.default
        try files.createDirectory(at: inbox, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: folder) }
        let source = folder.appending(path: "private.xdc")
        try Data().write(to: source)
        let url = kind == "private" ? source : inbox.appending(path: "app.xdc")
        if kind == "directory" { try files.createDirectory(at: url, withIntermediateDirectories: false) }
        if kind == "symlink" { try files.createSymbolicLink(at: url, withDestinationURL: source) }
        let file = try #require(WebxdcDocument(url, inbox: inbox))
        let core = FakeChatCore()
        await #expect(throws: CocoaError.self) { try await file.send(client: core, accountId: 7, chatId: 10) }
        #expect(core.sent.isEmpty)
    }

    @Test func importedAppOpensTheSentInstanceInTheChosenChat() async throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = folder.appending(path: "Salut.XDC")
        try Data("fixture".utf8).write(to: source)
        let file = try #require(WebxdcDocument(source, inbox: folder))
        let core = FakeChatCore()
        let target = try await file.send(client: core, accountId: 7, chatId: 10)
        #expect(target == PendingChat(accountId: 7, chatId: 10, webxdc: PendingWebxdc(messageId: 2, href: nil)))
        let message = try #require(core.sent.first)
        #expect(core.sent.count == 1)
        #expect(message.viewtype == "Webxdc")
        #expect(message.filename == "Salut.XDC")
        let path = try #require(message.file)
        #expect(!FileManager.default.fileExists(atPath: path))
        #expect(try Data(contentsOf: source) == Data("fixture".utf8))
    }

    /// Core encodes blobs as base64 without padding.
    @Test(arguments: ["a", "ab", "abc", "abcd", "digues"])
    func blobDecodesUnpaddedBase64(text: String) {
        let unpadded = Data(text.utf8).base64EncodedString().replacingOccurrences(of: "=", with: "")
        #expect(WebxdcBlob.decode(unpadded) == Data(text.utf8))
    }

    @Test func infoDecodesCoreCamelCase() throws {
        let json = """
            {"name":"Chess","icon":"icon.png","document":"Game 1","summary":null,"sourceCodeUrl":null,"internetAccess":false,
            "selfAddr":"a@b","isAppSender":true,"isBroadcast":false,"sendUpdateInterval":1000,"sendUpdateMaxSize":131072}
            """
        let info = try JSONDecoder().decode(WebxdcInfo.self, from: Data(json.utf8))
        #expect(info.title == "Game 1")
        #expect(info.summary == nil)
    }

    @Test func bridgeEscapesNamesIntoJSON() throws {
        let json = """
            {"name":"x","icon":"icon.png","document":null,"summary":null,"sourceCodeUrl":null,"internetAccess":false,
            "selfAddr":"a@b","isAppSender":false,"isBroadcast":false,"sendUpdateInterval":0,"sendUpdateMaxSize":0}
            """
        let info = try JSONDecoder().decode(WebxdcInfo.self, from: Data(json.utf8))
        let script = WebxdcBridge.script(info: info, selfName: "Eve\"; alert(1); //")
        #expect(script.contains(#"Eve\"; alert(1);"#))
    }
}

@MainActor private final class WebxdcProbe: NSObject, WKURLSchemeHandler, WKScriptMessageHandler {
    let reports: AsyncStream<String>
    let continuation: AsyncStream<String>.Continuation
    private let page: String?

    init(page: String? = nil) {
        self.page = page
        (reports, continuation) = AsyncStream.makeStream(of: String.self)
        super.init()
    }

    private static let storagePage = """
        <script>
        try {
          const previous = localStorage.getItem('counter') || 'empty';
          localStorage.setItem('counter', 'saved');
          webkit.messageHandlers.result.postMessage(previous + ':' + typeof RTCPeerConnection);
        } catch (e) { webkit.messageHandlers.result.postMessage(String(e)); }
        </script>
        """

    func webView(_ webView: WKWebView, start task: any WKURLSchemeTask) {
        guard let url = task.request.url else { return }
        let html = page ?? Self.storagePage
        let data = Data(html.utf8)
        task.didReceive(
            URLResponse(url: url, mimeType: "text/html", expectedContentLength: data.count, textEncodingName: "utf-8"))
        task.didReceive(data)
        task.didFinish()
    }

    func webView(_ webView: WKWebView, stop task: any WKURLSchemeTask) {}

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        continuation.yield(message.body as? String ?? "")
    }
}

extension WebxdcTests {
    @MainActor @Test(.timeLimit(.minutes(1))) func storageFollowsTheInstanceAndWebRTCIsUnavailableAtPageStart() async throws {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let probe = WebxdcProbe()
        config.setURLSchemeHandler(probe, forURLScheme: "webxdc")
        config.userContentController.add(probe, name: "result")
        config.userContentController.addUserScript(
            WKUserScript(
                source: WebxdcBridge.hardening, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        let page = WKWebView(frame: .zero, configuration: config)
        var reports = probe.reports.makeAsyncIterator()
        for (host, expected) in [
            ("acc1-msg1", "empty"), ("acc2-msg1", "empty"), ("acc1-msg2", "empty"), ("acc1-msg1", "saved"),
        ] {
            let url = try #require(URL(string: "webxdc://\(host).localhost/index.html"))
            page.load(URLRequest(url: url))
            let report = await reports.next()
            #expect(report == "\(expected):undefined")
        }
    }
}

extension WebxdcTests {
    /// Each way a page can reach a frame's first empty document, where WebKit injects no user script.
    private static let framesPage = """
        <body><iframe></iframe><script>
        const results = [];
        const check = (w) => { try { return typeof w.RTCPeerConnection; } catch (e) { return "blocked"; } };
        results.push(check(window[0]));
        const appended = document.createElement("iframe");
        document.body.appendChild(appended);
        results.push(check(window[1]));
        document.body.insertAdjacentHTML("beforeend", "<iframe></iframe>");
        results.push(check(window[2]));
        const inner = window[1].document.createElement("iframe");
        window[1].document.documentElement.appendChild(inner);
        results.push(check(window[1][0]));
        results.push(check(appended.contentWindow));
        // A frame's load handler runs inside the insertion call, before anything after it.
        const loaded = document.createElement("iframe");
        let fromLoad = "never";
        loaded.onload = () => { fromLoad = check(window[window.length - 1]); };
        document.body.appendChild(loaded);
        setTimeout(() => {
          results.push(fromLoad);
          webkit.messageHandlers.result.postMessage(results.join(","));
        }, 100);
        </script></body>
        """

    @MainActor @Test(.timeLimit(.minutes(1)), arguments: [true, false])
    func childFramesNeverHandOutWebRTC(hardened: Bool) async throws {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let probe = WebxdcProbe(page: Self.framesPage)
        config.setURLSchemeHandler(probe, forURLScheme: "webxdc")
        config.userContentController.add(probe, name: "result")
        if hardened {
            config.userContentController.addUserScript(
                WKUserScript(source: WebxdcBridge.hardening, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        }
        let page = WKWebView(frame: .zero, configuration: config)
        var reports = probe.reports.makeAsyncIterator()
        page.load(URLRequest(url: try #require(URL(string: "webxdc://acc1-msg1.localhost/index.html"))))
        let report = try #require(await reports.next()).split(separator: ",")
        #expect(report.count == 6)
        // Without the lock the same page reaches the constructor, so the hardened run proves something.
        #expect(report.allSatisfy { $0 == (hardened ? "undefined" : "function") })
    }

    @MainActor @Test(.timeLimit(.minutes(1)), arguments: [true, false])
    func appsSeeNoLocationOrCaptureDevices(hardened: Bool) async throws {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let probe = WebxdcProbe(
            page: """
                <body><iframe></iframe><script>
                const kinds = (w) => typeof w.navigator.geolocation + ":" + typeof w.navigator.mediaDevices;
                webkit.messageHandlers.result.postMessage(kinds(window) + "," + kinds(window[0]));
                </script></body>
                """)
        config.setURLSchemeHandler(probe, forURLScheme: "webxdc")
        config.userContentController.add(probe, name: "result")
        if hardened {
            config.userContentController.addUserScript(
                WKUserScript(source: WebxdcBridge.hardening, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        }
        let page = WKWebView(frame: .zero, configuration: config)
        var reports = probe.reports.makeAsyncIterator()
        page.load(URLRequest(url: try #require(URL(string: "webxdc://acc1-msg1.localhost/index.html"))))
        let report = try #require(await reports.next())
        // Without the lock the same page reaches both, so the hardened run proves something.
        #expect(report == (hardened ? "undefined:undefined,undefined:undefined" : "object:object,object:object"))
    }

    /// Opens message `messageId`'s app in its own store; the page reports whether it found its saved value.
    @MainActor private static func visit(_ messageId: Int, accountId: Int) async throws -> String {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = WKWebsiteDataStore(
            forIdentifier: WebxdcStore.dataStore(accountId: accountId, messageId: messageId))
        let probe = WebxdcProbe()
        config.setURLSchemeHandler(probe, forURLScheme: "webxdc")
        config.userContentController.add(probe, name: "result")
        let page = WKWebView(frame: .zero, configuration: config)
        var reports = probe.reports.makeAsyncIterator()
        let host = WebxdcInfo.host(accountId: accountId, messageId: messageId)
        page.load(URLRequest(url: try #require(URL(string: "webxdc://\(host)/index.html"))))
        let report = try #require(await reports.next())
        config.userContentController.removeAllScriptMessageHandlers()
        return report
    }

    @MainActor @Test(.timeLimit(.minutes(1))) func deletingAMessageClearsOnlyThatAppsStorage() async throws {
        // A profile id no real profile uses: the test runs inside the app.
        let accountId = 0xFFFF
        func visit(_ messageId: Int) async throws -> String { try await Self.visit(messageId, accountId: accountId) }
        _ = try await visit(1)
        _ = try await visit(2)
        await WebxdcStore.removeStore(WebxdcStore.dataStore(accountId: accountId, messageId: 1))
        #expect(try await visit(1).hasPrefix("empty:"))
        #expect(try await visit(2).hasPrefix("saved:"))
        WebxdcStore.shared.forget(accountId: accountId)
    }

    @MainActor @Test(.timeLimit(.minutes(1))) func sweepClearsTheStorageOfAppsCoreNoLongerHas() async throws {
        let accountId = 0xFFFE
        _ = try await Self.visit(1, accountId: accountId)
        _ = try await Self.visit(2, accountId: accountId)
        let core = FakeChatCore()
        core.setIds([2])
        await WebxdcStore.shared.sweepDeleted(accountId: accountId, client: core).value
        #expect(try await Self.visit(1, accountId: accountId).hasPrefix("empty:"))
        #expect(try await Self.visit(2, accountId: accountId).hasPrefix("saved:"))
        WebxdcStore.shared.forget(accountId: accountId)
    }

    @Test func storeIdentifiersGiveBackTheirMessage() {
        let id = WebxdcStore.dataStore(accountId: 3, messageId: 0x1234_5678)
        #expect(WebxdcStore.messageId(inStore: id, accountId: 3) == 0x1234_5678)
        #expect(WebxdcStore.messageId(inStore: id, accountId: 4) == nil)
    }

    @MainActor @Test func minimizingAnotherAppKeepsBothInstancesUntilClosed() {
        let client = FakeChatCore()
        let events = EventDispatcher(client: client)
        let dock = WebxdcDock()
        let apps = [1, 2].map {
            WebxdcViewController(
                client: client, events: events, accountId: 1, messageId: $0, href: nil,
                chatName: "", fallbackTitle: "", theme: .day)
        }
        for app in apps { dock.minimize(app) }
        dock.minimize(apps[1])
        dock.expand()
        #expect(dock.showsCards)
        #expect(dock.minimized == apps)
        dock.close(apps[0])
        #expect(dock.minimized == [apps[1]])
        dock.reset()
        #expect(dock.minimized.isEmpty)
        #expect(!dock.showsCards)
    }

    @Test(arguments: [
        (nil as String?, "webxdc://acc1-msg2.localhost/index.html"),
        ("", "webxdc://acc1-msg2.localhost/index.html"),
        ("   ", "webxdc://acc1-msg2.localhost/index.html"),
        ("/", "webxdc://acc1-msg2.localhost/index.html"),
        ("#item-42", "webxdc://acc1-msg2.localhost/index.html#item-42"),
        ("#item 42", "webxdc://acc1-msg2.localhost/index.html#item%2042"),
        ("#tasca café", "webxdc://acc1-msg2.localhost/index.html#tasca%20caf%C3%A9"),
        ("?tab=open#item-42", "webxdc://acc1-msg2.localhost/index.html?tab=open#item-42"),
        ("sub/page.html#x", "webxdc://acc1-msg2.localhost/sub/page.html#x"),
        ("/sub/page.html?a=1", "webxdc://acc1-msg2.localhost/sub/page.html?a=1"),
        ("https://evil.example/x", "webxdc://acc1-msg2.localhost/index.html"),
        ("javascript:alert(1)", "webxdc://acc1-msg2.localhost/index.html"),
        ("data:text/html,hi", "webxdc://acc1-msg2.localhost/index.html"),
        ("//evil.example/x", "webxdc://acc1-msg2.localhost/index.html"),
        ("../secret.html", "webxdc://acc1-msg2.localhost/index.html"),
        ("sub/%2e%2e/secret.html", "webxdc://acc1-msg2.localhost/index.html"),
        ("index.html\n#bad", "webxdc://acc1-msg2.localhost/index.html"),
        ("sub\\page.html", "webxdc://acc1-msg2.localhost/index.html"),
    ])
    func resolveURLKeepsSafeRelativeHrefsAndRejectsUnsafeOnes(href: String?, expected: String) {
        let url = WebxdcPage.resolveURL(href: href, host: "acc1-msg2.localhost")
        #expect(url.absoluteString == expected)
    }

    @Test func notificationTapExtractsPendingWebxdcOnlyFromWebxdcBanners() {
        let plain: [AnyHashable: Any] = ["accountId": 1, "chatId": 10, "msgId": 5]
        #expect(NotificationTaps.pendingWebxdc(from: plain) == nil)

        let withHref: [AnyHashable: Any] = [
            "accountId": 1, "chatId": 10, "msgId": 99, "webxdcMsgId": 42, "href": "#task-7", "isWebxdcNotify": true,
        ]
        #expect(NotificationTaps.pendingWebxdc(from: withHref) == PendingWebxdc(messageId: 42, href: "#task-7"))

        let blankHref: [AnyHashable: Any] = [
            "accountId": 1, "chatId": 10, "msgId": 99, "webxdcMsgId": 42, "href": "  ", "isWebxdcNotify": true,
        ]
        #expect(NotificationTaps.pendingWebxdc(from: blankHref) == PendingWebxdc(messageId: 42, href: nil))
    }
}
