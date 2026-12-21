import SwiftUI

/// Paging scroll view that never steals horizontal drags starting inside the top pack strip or search mood bar.
private final class StickerPagesScrollView: UIScrollView {
    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === panGestureRecognizer {
            let point = gestureRecognizer.location(in: self)
            var current = hitTest(point, with: nil)
            while let view = current, view !== self {
                if view is PanelStripScrollView || view is PanelSearchHostView {
                    return false
                }
                current = view.superview
            }
        }
        return super.gestureRecognizerShouldBegin(gestureRecognizer)
    }
}

/// The sticker panel's pages side by side in a paging scroll view, each in its own host, built the first time it shows.
/// Every layout pass gives them the panel's size, so a resize reaches them at once. Only the pages on screen are in the
/// view tree, so a closed panel reopens at its top while tab swipes keep each page's scroll position.
final class StickerPages: UIViewController, UIScrollViewDelegate {
    private let scroll = StickerPagesScrollView()
    private var hosts: [ComposerPanelTab: UIHostingController<AnyView>] = [:]
    private var panel: StickerPanel?
    /// The page the pager rests on, or the one a tap scrolls to.
    private var index = 0
    /// The width the offset was last placed for; a new width puts the current page back in place.
    private var pageWidth: CGFloat = 0
    /// A tab tap's scroll is passing over the pages between, which stay out.
    private var passing = false
    /// Incremented each time the panel opens so pages reset to the top on reopen, not on tab swipes.
    private var openGeneration = 0
    var shown = false {
        didSet {
            guard shown != oldValue else { return }
            if shown {
                openGeneration += 1
                reopen()
                if let panel {
                    for (tab, host) in hosts { host.rootView = page(tab, panel) }
                }
                view.setNeedsLayout()
            } else {
                // Now: a hidden view may get no layout pass, and the page must disappear to reopen at its top.
                placePages()
            }
        }
    }

    private var tabs: [ComposerPanelTab] { panel?.emojiOnly == true ? [.emoji] : ComposerPanelTab.allCases }

    override func loadView() {
        scroll.isPagingEnabled = true
        scroll.showsHorizontalScrollIndicator = false
        scroll.showsVerticalScrollIndicator = false
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.scrollsToTop = false
        // Expanded, the panel runs under the navigation bar, which would draw its edge effect over the panel's top.
        scroll.topEdgeEffect.isHidden = true
        scroll.backgroundColor = .clear
        scroll.delegate = self
        view = scroll
    }

    func update(_ panel: StickerPanel) {
        let changed = panel.emojiOnly != self.panel?.emojiOnly
        self.panel = panel
        for (tab, host) in hosts { host.rootView = page(tab, panel) }
        guard changed else { return }
        reopen()
        view.setNeedsLayout()
    }

    /// Scrolls to the page the tab bar picked.
    func select(_ tab: ComposerPanelTab) {
        guard let next = tabs.firstIndex(of: tab) else { return }
        let target = CGPoint(x: CGFloat(next) * scroll.bounds.width, y: 0)
        // Also the current tab, when a scroll left the pager between pages or heading elsewhere.
        guard next != index || scroll.contentOffset != target else { return }
        index = next
        passing = true
        scroll.setContentOffset(target, animated: true)
    }

    private func reopen() {
        index = tabs.firstIndex(of: .saved) ?? 0
        scroll.isScrollEnabled = tabs.count > 1
        pageWidth = 0
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let size = scroll.bounds.size
        scroll.contentSize = CGSize(width: size.width * CGFloat(tabs.count), height: size.height)
        if size.width != pageWidth {
            pageWidth = size.width
            scroll.contentOffset = CGPoint(x: CGFloat(index) * size.width, y: 0)
        }
        placePages()
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        // A resize clamps the offset before the layout puts it back: no page comes or goes on the way.
        guard scroll.bounds.width == pageWidth else { return }
        placePages()
        // Only a swipe moves the tab bar: a tap's scroll passes over the pages between.
        if scroll.isDragging || scroll.isDecelerating { follow() }
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) { follow() }

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) { passing = false }

    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
        passing = false
        follow()
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate { follow() }
    }

    /// The tab bar takes the page the pager is nearest to.
    private func follow() {
        guard scroll.bounds.width > 0 else { return }
        let nearest = min(max(Int((scroll.contentOffset.x / scroll.bounds.width).rounded()), 0), tabs.count - 1)
        guard nearest != index else { return }
        index = nearest
        withAnimation(.snappy(duration: 0.3)) {
            UserDefaults.standard.set(tabs[nearest].rawValue, forKey: ComposerPanelTab.storageKey)
        }
    }

    /// Puts the pages on screen in the scroll view at the panel's size, and takes the others out.
    private func placePages() {
        let bounds = scroll.bounds, tabs = tabs
        for (tab, host) in hosts where !shown || !tabs.contains(tab) { detach(host) }
        guard shown, bounds.width > 0, let panel else { return }
        for (i, tab) in tabs.enumerated() {
            let frame = CGRect(x: CGFloat(i) * bounds.width, y: 0, width: bounds.width, height: bounds.height)
            guard frame.maxX > bounds.minX, frame.minX < bounds.maxX else {
                hosts[tab].map(detach)
                continue
            }
            if passing, i != index, hosts[tab]?.parent == nil { continue }
            let host = hosts[tab] ?? makeHost(tab, panel)
            host.view.frame = frame
            if host.parent == nil {
                // A child only while on screen, so appearance calls reach no page out of view.
                addChild(host)
                scroll.addSubview(host.view)
                host.didMove(toParent: self)
            }
        }
    }

    private func detach(_ host: UIHostingController<AnyView>) {
        guard host.parent != nil else { return }
        host.willMove(toParent: nil)
        host.view.removeFromSuperview()
        host.removeFromParent()
    }

    private func makeHost(_ tab: ComposerPanelTab, _ panel: StickerPanel) -> UIHostingController<AnyView> {
        let host = UIHostingController(rootView: page(tab, panel))
        host.view.backgroundColor = .clear
        // The bar keeps the home indicator's room itself; the pages scroll under it.
        host.safeAreaRegions = []
        hosts[tab] = host
        return host
    }

    private func page(_ tab: ComposerPanelTab, _ panel: StickerPanel) -> AnyView {
        var page = panel
        page.part = .page(tab)
        page.resetToken = openGeneration
        return AnyView(page.environment(\.modernFontFamily, ModernPalette.activeFontFamily))
    }
}
