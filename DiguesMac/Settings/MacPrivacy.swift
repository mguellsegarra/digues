import AppKit
import WebKit

@MainActor
enum MacPrivacyCover {
    static let key = "hidesInAppSwitcher"
    private static var covers: [NSView] = []

    static func show() {
        guard UserDefaults.standard.bool(forKey: key), covers.isEmpty else { return }
        for window in NSApp.windows where window.isVisible { cover(window) }
    }

    /// Covers a window that opens while the app is in the background, before it is ordered in.
    static func coverIfInactive(_ window: NSWindow) {
        guard UserDefaults.standard.bool(forKey: key), !NSApp.isActive else { return }
        cover(window)
    }

    private static func cover(_ window: NSWindow) {
        guard let content = window.contentView, !covers.contains(where: { $0.superview === content }) else { return }
        let cover = NSVisualEffectView(frame: content.bounds)
        cover.material = .hudWindow
        cover.state = .active
        cover.blendingMode = .withinWindow
        cover.autoresizingMask = [.width, .height]
        content.addSubview(cover)
        covers.append(cover)
    }

    static func hide() {
        for cover in covers { cover.removeFromSuperview() }
        covers.removeAll()
    }
}

/// A normal web view in its own window, isolated from the app's chat and webxdc content.
@MainActor
final class MacBrowser: NSWindowController, NSWindowDelegate, WKNavigationDelegate {
    private static var windows: [MacBrowser] = []
    /// Nothing a site stores outlives its window, so sites can't link profiles or visits.
    private let web: WKWebView = {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        return WKWebView(frame: .zero, configuration: configuration)
    }()
    private var location: NSKeyValueObservation?

    static func open(_ url: URL) {
        let browser = MacBrowser(
            window: NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 820, height: 600),
                styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false))
        guard let window = browser.window else { return }
        windows.append(browser)
        window.contentView = browser.web
        window.delegate = browser
        browser.web.navigationDelegate = browser
        browser.web.allowsBackForwardNavigationGestures = true
        window.title = url.absoluteString
        browser.location = browser.web.observe(\.url, options: [.new]) { [weak browser] _, _ in
            Task { @MainActor in
                if let url = browser?.web.url { browser?.window?.title = url.absoluteString }
            }
        }
        window.center()
        browser.showWindow(nil)
        browser.web.load(URLRequest(url: url))
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let url = action.request.url, ["http", "https"].contains(url.scheme?.lowercased()) else { return .cancel }
        if action.targetFrame == nil { webView.load(action.request); return .cancel }
        return .allow
    }

    func windowWillClose(_ notification: Notification) {
        web.stopLoading()
        Self.windows.removeAll { $0 === self }
    }
}
