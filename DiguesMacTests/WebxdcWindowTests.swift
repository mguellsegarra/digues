import AppKit
import Chatmail
import Testing
import WebKit

@testable import Digues

@MainActor struct WebxdcWindowTests {
    @Test(arguments: ["Done", "Available", "InProgress", "Failure"])
    func theAppCardKeepsItsSizeAcrossDownloadStates(_ state: String) throws {
        let message = try ChatHistoryFixture.message(
            11, text: "",
            fields: [
                "viewType": "Webxdc", "file": "counter.xdc", "fileName": "counter.xdc", "downloadState": state,
            ])
        let item = HistoryItem.message(
            message, position: .standalone, showsName: false, showsAvatar: false, groupColumn: false, key: 11)
        let layout = ChatRowLayout(entry: .item(item), width: 360, style: ChatRowStyle(), options: ChatRowOptions())
        let title =
            state == "Done"
            ? String(localized: "Start")
            : state == "InProgress" ? String(localized: "Downloading…") : String(localized: "Download")
        #expect(layout.parts.map(\.layout.spokenText).contains(title))
        #expect(layout.parts.map(\.layout.spokenText).contains("counter"))
        #expect(layout.webxdcIcon?.rect.size == CGSize(width: 44, height: 44))
        #expect(layout.size.width == 260)
        if state == "InProgress" {
            #expect(layout.targets.isEmpty)
        } else {
            let target = try #require(layout.targets.first)
            #expect(target.rect.size == CGSize(width: 232, height: 80))
            switch target.action {
            case .webxdc: #expect(state == "Done")
            case .download: #expect(state != "Done")
            default: Issue.record("Unexpected app card action")
            }
        }
    }

    @Test func aWindowBelongsToOneProfileAndInstanceUntilClosed() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let session = try CoreSession(directory: directory)
        let message = try ChatHistoryFixture.message(12, fields: ["viewType": "Webxdc", "fileName": "counter.xdc"])
        func open(_ account: Int) -> WebxdcWindow {
            WebxdcWindow.open(session: session, accountId: account, message: message, dataStore: .nonPersistent())
        }
        let first = open(70001)
        let second = open(70002)
        #expect(first === open(70001))
        #expect(first !== second)
        first.close()
        #expect(first.window?.contentView == nil)
        let reopened = open(70001)
        #expect(first !== reopened)
        #expect(second === open(70002))
        #expect(WebxdcStore.dataStore(accountId: 70001, messageId: 12) != WebxdcStore.dataStore(accountId: 70002, messageId: 12))
        reopened.close()
        second.close()
    }

    @Test(.timeLimit(.minutes(1))) func theArchiveLoadsTheBridgeAndReadsAndWritesUpdatesThroughCore() async throws {
        let core = WebxdcTestCore()
        let page = WebxdcPage(
            client: core, events: EventDispatcher(client: core), accountId: 3, messageId: 12, dataStore: .nonPersistent())
        defer { page.stop() }
        var updates = core.updates.makeAsyncIterator()
        let info = WebxdcInfo(
            name: "Counter", icon: "", document: nil, summary: nil, sourceCodeUrl: nil,
            internetAccess: true, selfAddr: "test", isAppSender: true, isBroadcast: false,
            sendUpdateInterval: 0, sendUpdateMaxSize: 1024)
        try await page.load(info: info, allowsInternet: false)
        let update = try #require(await updates.next())
        let json = try #require(JSONSerialization.jsonObject(with: Data(update.utf8)) as? [String: String])
        #expect(json == ["payload": "saved:undefined", "blocked": "connect-src"])
        #expect(page.webView.url?.host == WebxdcInfo.host(accountId: 3, messageId: 12))
    }

    @Test(.timeLimit(.minutes(1))) func closingTheAppStillSendsTheUpdatesItAlreadyAccepted() async throws {
        let core = HeldUpdateCore()
        let page = WebxdcPage(
            client: core, events: EventDispatcher(client: core), accountId: 3, messageId: 12, dataStore: .nonPersistent())
        let (loaded, finished) = AsyncStream<Void>.makeStream()
        page.onFinish = { finished.yield() }
        let info = WebxdcInfo(
            name: "Counter", icon: "", document: nil, summary: nil, sourceCodeUrl: nil,
            internetAccess: false, selfAddr: "test", isAppSender: true, isBroadcast: false,
            sendUpdateInterval: 0, sendUpdateMaxSize: 1024)
        try await page.load(info: info, allowsInternet: false)
        var load = loaded.makeAsyncIterator()
        try #require(await load.next() != nil)
        _ = try await page.webView.evaluateJavaScript(
            #"webxdc.sendUpdate({payload: "first"}); webxdc.sendUpdate({payload: "second"}); 0"#)
        var sent = core.sent.makeAsyncIterator()
        #expect(await sent.next()?.contains("first") == true)
        page.stop()
        core.open.yield()
        #expect(await sent.next()?.contains("second") == true)
    }
}

/// Holds the first status update in core until the test opens the gate.
private struct HeldUpdateCore: CoreClient {
    let sent: AsyncStream<String>
    let started: AsyncStream<String>.Continuation
    let gate: AsyncStream<Void>
    let open: AsyncStream<Void>.Continuation

    init() {
        (sent, started) = AsyncStream.makeStream()
        (gate, open) = AsyncStream.makeStream()
    }

    func request<R: Decodable & Sendable>(_ method: String, _ params: [any Encodable & Sendable], as: R.Type) async throws -> R {
        switch method {
        case "get_config": return try #require("Guest" as? R)
        case "get_webxdc_blob": return try #require(Data(#"<script src="/webxdc.js"></script>"#.utf8).base64EncodedString() as? R)
        case "send_webxdc_status_update":
            let update = try #require(params[2] as? String)
            started.yield(update)
            if update.contains("first") {
                var wait = gate.makeAsyncIterator()
                _ = await wait.next()
            }
            return try JSONDecoder().decode(R.self, from: Data("null".utf8))
        default: throw CoreError.invalidResponse
        }
    }
}

private struct WebxdcTestCore: CoreClient {
    let updates: AsyncStream<String>
    let received: AsyncStream<String>.Continuation

    init() { (updates, received) = AsyncStream.makeStream() }
    func request<R: Decodable & Sendable>(_ method: String, _ params: [any Encodable & Sendable], as: R.Type) async throws -> R {
        switch method {
        case "get_config": return try #require("Guest" as? R)
        case "get_webxdc_blob":
            let html = """
                <script src="/webxdc.js"></script><script>
                webxdc.setUpdateListener(update => {
                    document.addEventListener("securitypolicyviolation", event => {
                        webxdc.sendUpdate({payload: update.payload + ":" + typeof RTCPeerConnection, blocked: event.effectiveDirective});
                    }, {once: true});
                    fetch("https://offline.invalid/").catch(() => {});
                });
                </script>
                """
            return try #require(Data(html.utf8).base64EncodedString() as? R)
        case "get_webxdc_status_updates":
            return try #require(#"[{"payload":"saved","serial":1,"max_serial":1}]"# as? R)
        case "send_webxdc_status_update":
            #expect(params[0] as? Int == 3 && params[1] as? Int == 12)
            received.yield(try #require(params[2] as? String))
            return try JSONDecoder().decode(R.self, from: Data("null".utf8))
        default: throw CoreError.invalidResponse
        }
    }
}
