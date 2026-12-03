import Chatmail
import Foundation
import Testing
import WebKit

@testable import Digues

struct WebxdcTests {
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

    override init() {
        (reports, continuation) = AsyncStream.makeStream(of: String.self)
        super.init()
    }

    func webView(_ webView: WKWebView, start task: any WKURLSchemeTask) {
        guard let url = task.request.url else { return }
        let html = """
            <script>
            try {
              const previous = localStorage.getItem('counter') || 'empty';
              localStorage.setItem('counter', 'saved');
              webkit.messageHandlers.result.postMessage(previous + ':' + typeof RTCPeerConnection);
            } catch (e) { webkit.messageHandlers.result.postMessage(String(e)); }
            </script>
            """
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
}
