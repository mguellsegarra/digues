import AppKit
import Chatmail
import Quartz

final class ChatPreviewItem: NSObject, QLPreviewItem {
    let message: ChatMessage
    let url: URL
    var messageId: Int { message.id }
    var previewItemURL: URL? { url }
    let previewItemTitle: String?
    var isVideo: Bool { message.viewType == "Video" }
    var isAnimated: Bool { message.viewType == "Gif" }
    var size: CGSize { CGSize(width: message.dimensionsWidth, height: message.dimensionsHeight) }

    init?(_ message: ChatMessage) {
        guard let file = message.file else { return nil }
        self.message = message
        url = URL(fileURLWithPath: file)
        let caption = message.text.isEmpty ? nil : MessageMarkup.preview(message.text)
        previewItemTitle = ["Image", "Gif"].contains(message.viewType) ? caption : message.fileName ?? caption
    }
}

@MainActor
final class ChatQuickLookView: NSView {
    private final class Surface: NSView { override var isFlipped: Bool { true } }
    private let surface = Surface()
    private var files: [ChatPreviewItem]
    private var index: Int
    var current: ChatPreviewItem? { files.indices.contains(index) ? files[index] : nil }
    private let media = ChatPreviewMediaView()
    private let filmstrip = ChatPreviewFilmstrip()
    private var document: QLPreviewView?
    private let title = NSTextField(labelWithString: "")
    private lazy var older = viewerButton("chevron.left", String(localized: "Previous item"), #selector(previous))
    private lazy var newer = viewerButton("chevron.right", String(localized: "Next item"), #selector(next))
    private lazy var close = viewerButton("xmark", String(localized: "Close preview"), #selector(dismiss))
    lazy var more = viewerButton("ellipsis", String(localized: "More"), #selector(openMenu))
    private var flight: NSView?
    private var closing = false
    private var inputMonitor: Any?
    private var galleryLoad: Task<Void, Never>?
    private var originalFullScreen: Bool?
    var sourceFrame: ((Int) -> CGRect)?
    var onClose: (() -> Void)?
    var onShowInChat: ((Int) -> Void)?
    var onDelete: ((ChatMessage) -> Void)?

    init(files: [ChatPreviewItem], index: Int) {
        self.files = files
        self.index = index
        super.init(frame: .zero)
        wantsLayer = true
        appearance = NSAppearance(named: .darkAqua)
        surface.wantsLayer = true
        surface.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.95).cgColor
        addSubview(surface)
        title.font = MacTypography.header
        title.textColor = .white
        title.lineBreakMode = .byTruncatingMiddle
        title.alignment = .center
        filmstrip.choose = { [weak self] in self?.select($0) }
        for item in [media, title, filmstrip, older, newer, more, close] { surface.addSubview(item) }
        filmstrip.show(files, selected: index)
        showItem()
    }

    private func viewerButton(_ symbol: String, _ label: String, _ action: Selector) -> NSButton {
        let button = chatButton(symbol, label, target: self, action: action)
        button.symbolConfiguration = .init(pointSize: 20, weight: .medium)
        button.contentTintColor = .white
        return button
    }

    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    override func layout() {
        super.layout()
        surface.frame = bounds
        let control: CGFloat = 44
        close.frame = CGRect(x: bounds.width - 12 - control, y: 8, width: control, height: control)
        more.frame = close.frame.offsetBy(dx: -control, dy: 0)
        title.frame = CGRect(x: 104, y: 20, width: max(0, bounds.width - 208), height: 24)
        let bottom: CGFloat = filmstrip.isHidden ? 24 : 80
        media.frame = CGRect(x: 64, y: 60, width: max(0, bounds.width - 128), height: max(0, bounds.height - 60 - bottom))
        document?.frame = media.frame
        older.frame = CGRect(x: 8, y: media.frame.midY - control / 2, width: control, height: control)
        newer.frame = CGRect(x: bounds.width - 8 - control, y: older.frame.minY, width: control, height: control)
        let width = min(filmstrip.stripWidth, max(0, bounds.width - 32))
        filmstrip.frame = CGRect(x: (bounds.width - width) / 2, y: bounds.height - 64, width: width, height: 48)
    }

    static func edgeOffset(at point: CGPoint, in area: CGRect) -> Int? {
        guard MediaPreferences.pagesByClick, area.insetBy(dx: 0, dy: min(45, area.height / 4)).contains(point) else { return nil }
        let edge = min(68, area.width / 5)
        if point.x < area.minX + edge { return -1 }
        if point.x > area.maxX - edge { return 1 }
        return nil
    }

    private func pageOffset(at point: CGPoint) -> Int? {
        guard media.zoom.scale == 1, let step = Self.edgeOffset(at: point, in: media.frame), files.indices.contains(index + step)
        else { return nil }
        return step
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        if closing || pageOffset(at: local) != nil { return self }
        if let hit = super.hitTest(point), hit !== surface { return hit }
        return bounds.contains(local) ? self : nil
    }

    override var mouseDownCanMoveWindow: Bool { false }
    override func mouseDown(with event: NSEvent) { window?.makeFirstResponder(self) }
    override func cancelOperation(_ sender: Any?) { dismiss() }

    override func mouseUp(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if let offset = pageOffset(at: point) {
            select(index + offset)
        } else if !(document?.frame ?? media.convert(media.pictureFrame, to: self)).contains(point) {
            dismiss()
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let inputMonitor { NSEvent.removeMonitor(inputMonitor); self.inputMonitor = nil }
        guard window != nil else { return }
        // Native video controls and filmstrip cells can own first responder while the viewer is open.
        inputMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .rightMouseDown, .leftMouseDown]) {
            [weak self] event in
            guard let self, let window = self.window, event.window === window, window.attachedSheet == nil else { return event }
            if event.type == .keyDown { return self.handleKey(event) ? nil : event }
            if event.type == .rightMouseDown || event.modifierFlags.contains(.control) {
                if let index = self.filmstrip.index(atWindowPoint: event.locationInWindow) { self.select(index) }
                if let menu = self.actionMenu() { NSMenu.popUpContextMenu(menu, with: event, for: self); return nil }
            }
            return event
        }
    }

    override func keyDown(with event: NSEvent) {
        if !handleKey(event) { super.keyDown(with: event) }
    }

    private func handleKey(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if flags.contains(.command), flags.subtracting([.command, .shift]).isEmpty, current?.message.isViewerMedia == true {
            switch event.charactersIgnoringModifiers {
            case "+", "=": media.setZoom(media.zoom.scale * 1.5)
            case "-": media.setZoom(media.zoom.scale / 1.5)
            case "0": media.setZoom(1)
            case "c": copyMedia()
            default: return false
            }
            return true
        }
        guard flags.isEmpty else { return false }
        switch event.keyCode {
        case 123: previous()
        case 124: next()
        case 49:
            if current?.isVideo == true { media.togglePlayback() } else { dismiss() }
        case 53: dismiss()
        default:
            guard event.charactersIgnoringModifiers?.lowercased() == "f", let window else { return false }
            if !event.isARepeat {
                if originalFullScreen == nil { originalFullScreen = window.styleMask.contains(.fullScreen) }
                window.toggleFullScreen(nil)
            }
        }
        return true
    }

    private func showItem() {
        older.isHidden = index <= 0
        newer.isHidden = index + 1 >= files.count
        filmstrip.isHidden = current?.message.isViewerMedia != true
        more.isHidden = filmstrip.isHidden
        guard let item = current else { return }
        title.stringValue = item.previewItemTitle ?? ""
        if item.message.isViewerMedia {
            media.show(item)
        } else {
            media.isHidden = true
            let preview = QLPreviewView(frame: .zero, style: .normal)
            preview?.autostarts = false
            preview?.previewItem = item
            if let preview { surface.addSubview(preview, positioned: .above, relativeTo: media) }
            document = preview
        }
        needsLayout = true
    }

    @discardableResult func loadGallery(client: any CoreClient, accountId: Int, chatId: Int) -> Task<Void, Never> {
        let loaded = Dictionary(files.map { ($0.messageId, $0) }, uniquingKeysWith: { first, _ in first })
        galleryLoad?.cancel()
        let load = Task { [weak self] in
            let params: [any Encodable & Sendable] = [accountId, chatId] + PeerInfoPane.media.viewtypes
            guard let ids = try? await client.request("get_chat_media", params, as: [Int].self) else { return }
            var found = loaded
            let missing = ids.filter { loaded[$0] == nil }
            for start in stride(from: 0, to: missing.count, by: 100) {
                guard !Task.isCancelled else { return }
                let batch = Array(missing[start..<min(start + 100, missing.count)])
                guard let messages = try? await client.getMessages(accountId: accountId, messageIds: batch) else { return }
                for (id, result) in messages {
                    if case .message(let message) = result, message.isViewerMedia { found[id] = ChatPreviewItem(message) }
                }
            }
            guard !Task.isCancelled, let self, let current = self.current else { return }
            let files = ids.compactMap { found[$0] }
            guard let index = files.firstIndex(where: { $0.messageId == current.messageId }) else { return }
            self.files = files
            self.index = index
            self.filmstrip.show(files, selected: index)
            self.older.isHidden = index == 0
            self.newer.isHidden = index + 1 == files.count
            self.needsLayout = true
        }
        galleryLoad = load
        return load
    }

    private func select(_ page: Int) {
        guard !closing, files.indices.contains(page), page != index else { return }
        endFlight()
        index = page
        filmstrip.select(page)
        showItem()
        window?.makeFirstResponder(self)
    }

    @objc private func previous() { select(index - 1) }
    @objc private func next() { select(index + 1) }
    @objc private func dismiss() { dismissViewer() }

    func openPreview() { animateFlight(closing: false) {} }

    func dismissViewer(then action: (() -> Void)? = nil) {
        guard !closing else { return }
        closing = true
        animateFlight(closing: true) { [weak self] in
            guard let self else { return }
            self.onClose?()
            action?()
            self.closing = false
        }
    }

    private func animateFlight(closing: Bool, completion: @escaping @MainActor () -> Void) {
        layoutSubtreeIfNeeded()
        let interrupted = flight?.layer?.presentation()?.frame
        let interruptedImage = flight?.subviews.first?.layer?.presentation()?.frame
        let interruptedAlpha = flight == nil ? nil : surface.layer?.presentation()?.opacity
        endFlight()
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
            let item = current, item.message.isViewerMedia, let window, let screen = sourceFrame?(item.messageId),
            !screen.isEmpty, let image = media.poster, image.size.width > 0, image.size.height > 0
        else { completion(); return }
        let thumbnail = convert(window.convertFromScreen(screen), from: nil)
        guard bounds.intersects(thumbnail) else { completion(); return }

        // Clip the zoomed picture to the visible viewport and the thumbnail to the bubble's aspect fill.
        let full = media.pictureFrame
        let visible = full.intersection(media.bounds)
        guard !visible.isEmpty else { completion(); return }
        let expanded = media.convert(visible, to: self)
        let expandedImage = full.offsetBy(dx: -visible.minX, dy: -visible.minY)
        let fill = max(thumbnail.width / image.size.width, thumbnail.height / image.size.height)
        let w = image.size.width * fill, h = image.size.height * fill
        let thumbnailImage = CGRect(x: (thumbnail.width - w) / 2, y: (thumbnail.height - h) / 2, width: w, height: h)
        let clip = Surface(frame: interrupted ?? (closing ? expanded : thumbnail))
        clip.wantsLayer = true
        clip.clipsToBounds = true
        let picture = NSImageView()
        picture.image = image
        picture.imageScaling = .scaleAxesIndependently
        picture.wantsLayer = true
        picture.frame = interruptedImage ?? (closing ? expandedImage : thumbnailImage)
        clip.addSubview(picture)
        addSubview(clip)
        flight = clip
        media.isHidden = true
        surface.alphaValue = interruptedAlpha.map(CGFloat.init) ?? (closing ? 1 : 0)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.2
            context.timingFunction = CAMediaTimingFunction(name: .linear)
            clip.animator().frame = closing ? thumbnail : expanded
            picture.animator().frame = closing ? thumbnailImage : expandedImage
            surface.animator().alphaValue = closing ? 0 : 1
        } completionHandler: { [weak self, weak clip] in
            Task { @MainActor in
                guard let self, let clip, self.flight === clip else { return }
                self.endFlight()
                completion()
            }
        }
    }

    private func endFlight() {
        flight?.removeFromSuperview()
        flight = nil
        surface.layer?.removeAllAnimations()
        surface.alphaValue = 1
        media.isHidden = document != nil
    }

    func closePreview() {
        galleryLoad?.cancel()
        media.stop()
        endFlight()
        document?.close()
        if let originalFullScreen, let window, window.styleMask.contains(.fullScreen) != originalFullScreen {
            window.toggleFullScreen(nil)
        }
        removeFromSuperview()
    }

    isolated deinit {
        galleryLoad?.cancel()
        if let inputMonitor { NSEvent.removeMonitor(inputMonitor) }
    }
}
