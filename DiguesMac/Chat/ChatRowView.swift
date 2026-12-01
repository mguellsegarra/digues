import AppKit
import Chatmail

@MainActor
final class ChatRowView: NSView, NSDraggingSource {
    static let reuse = NSUserInterfaceItemIdentifier("chatHistoryRow")
    private(set) var row: ChatRowLayout?
    private var avatar: AvatarView?
    weak var player: ChatVoicePlayer?
    var onAction: ((ChatMessage, ChatRowAction) -> Void)?
    var contextMenu: ((ChatMessage, URL?) -> NSMenu?)?
    private var dragStart: CGPoint?
    private var resourceTask: Task<Void, Never>?
    private var image: CGImage?
    private var inlineFile: String?
    private var inlineTask: Task<Void, Never>?
    private var animatedFrame: CGImage?
    private var movie: ChatInlineMovie?
    private var preview: LinkPreview?
    private var previewImage: CGImage?
    private var envelope: VoiceEnvelope?
    private weak var voiceControl: ChatRowElement?

    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        identifier = Self.reuse
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
    }

    required init?(coder: NSCoder) { nil }

    func show(_ row: ChatRowLayout) {
        let previous = self.row
        self.row = row
        if previous?.entry.message?.file != row.entry.message?.file { setInlinePlayback(false) }
        let file = row.entry.message?.file
        if file != previous?.entry.message?.file || row.previewURL != previous?.previewURL || row.entry.id != previous?.entry.id {
            resourceTask?.cancel()
            image = file.flatMap(BubbleImageCache.cached)?.image
            envelope = file.flatMap { VoiceWaveforms.cached(URL(fileURLWithPath: $0)) }
            let url = row.previewURL
            preview = LinkPreviewStore.isEnabled ? url.flatMap(LinkPreviewStore.warm) : nil
            previewImage = preview?.imageFile.flatMap {
                BubbleImageCache.cached(LinkPreviewStore.directory.appending(path: $0).path)?.image
            }
            if row.imageRect != nil && image == nil || row.voiceRect != nil && envelope == nil || url != nil {
                resourceTask = Task { [weak self] in
                    var decoded: CGImage?, wave: VoiceEnvelope?, metadata: LinkPreview?, thumbnail: CGImage?
                    if let file, row.imageRect != nil {
                        decoded = await BubbleImageCache.load(file, isVideo: row.entry.message?.viewType == "Video")?.image
                    } else if let file, row.voiceRect != nil {
                        wave = try? await VoiceWaveforms.shared.envelope(URL(fileURLWithPath: file))
                    }
                    if let url, LinkPreviewStore.isEnabled, !Task.isCancelled {
                        metadata = await LinkPreviewStore.load(url)
                        if let file = metadata?.imageFile {
                            thumbnail = await BubbleImageCache.load(
                                LinkPreviewStore.directory.appending(path: file).path, isVideo: false)?.image
                        }
                    }
                    guard !Task.isCancelled, let self, self.row?.entry.id == row.entry.id,
                        self.row?.entry.message?.file == file, self.row?.previewURL == url
                    else { return }
                    if let decoded { self.image = decoded }
                    if let wave { self.envelope = wave }
                    if LinkPreviewStore.isEnabled { self.preview = metadata; self.previewImage = thumbnail }
                    if metadata != nil, let layout = self.row { self.updateAccessibility(layout) }
                    self.needsDisplay = true
                }
            }
        }
        if let sender = row.avatar {
            let image = avatar ?? AvatarView()
            if avatar == nil { avatar = image; addSubview(image) }
            image.show(sender)
        }
        avatar?.isHidden = row.avatar == nil
        setAccessibilityHelp(row.editColor == nil ? nil : String(localized: "Editing message"))
        updateAccessibility(row)
        needsLayout = true
        needsDisplay = true
    }

    func setInlinePlayback(_ visible: Bool) {
        let message = row?.entry.message
        let feature: PowerFeature? =
            switch message?.viewType {
            case "Gif": .autoplayGifs
            case "Video": .autoplayVideos
            case "Sticker": .stickerAnimations
            default: nil
            }
        let file = visible && feature.map(PowerSaving.shared.allows) == true ? message?.file : nil
        guard file != inlineFile else { return }
        inlineFile = file
        inlineTask?.cancel()
        inlineTask = nil
        animatedFrame = nil
        movie?.stop()
        movie = nil
        needsDisplay = true
        guard let file else { return }
        if feature == .autoplayVideos {
            let video = ChatInlineMovie(file: file)
            addSubview(video)
            movie = video
            needsLayout = true
        } else {
            inlineTask = Task { [weak self] in
                await ChatAnimatedImage.play(file) { [weak self] frame in
                    guard !Task.isCancelled, self?.inlineFile == file else { return }
                    self?.animatedFrame = frame
                    self?.needsDisplay = true
                }
            }
        }
    }

    private func updateAccessibility(_ row: ChatRowLayout) {
        let summary = row.parts.map(\.layout.spokenText).filter { !$0.isEmpty }.joined(separator: ", ")
        guard let message = row.entry.message else {
            setAccessibilityChildren([])
            setAccessibilityElement(row.entry != .spacer)
            setAccessibilityRole(.staticText)
            setAccessibilityLabel(summary)
            return
        }
        setAccessibilityElement(true)
        voiceControl = nil
        var controls: [ChatRowElement] = []
        let mediaLabel: String =
            switch message.viewType {
            case "Image": String(localized: "Photo")
            case "Gif": String(localized: "GIF")
            case "Video": String(localized: "Video")
            case "Sticker": String(localized: "Sticker")
            case "Voice": String(localized: "Voice message")
            default: message.fileName ?? String(localized: "File")
            }
        for (box, action) in row.targets {
            let role: NSAccessibility.Role
            let label: String
            switch action {
            case .media:
                role = row.imageRect == nil ? .button : .image
                label = mediaLabel
            case .voice: role = .button; label = String(localized: "Play voice message")
            case .download: role = .button; label = String(localized: "Download \(mediaLabel)")
            case .quote: role = .button; label = String(localized: "Show quoted message")
            case .url(let url):
                role = .link
                label = row.previewURL == url ? preview?.title ?? url.absoluteString : url.absoluteString
            case .react(let emoji):
                role = .button
                label = emoji.map { String(localized: "React \($0)") } ?? String(localized: "Remove reaction")
            case .reveal: role = .button; label = String(localized: "Show spoiler")
            }
            let control = ChatRowElement(view: self, box: box, role: role, label: label, action: action)
            if case .voice = action { voiceControl = control }
            controls.append(control)
        }
        for part in row.parts {
            for (box, action, label) in part.layout.interactiveRuns(at: part.origin) {
                let isLink = if case .url = action { true } else { false }
                controls.append(
                    ChatRowElement(view: self, box: box, role: isLink ? .link : .button, label: label, action: action))
            }
        }
        setAccessibilityRole(controls.isEmpty ? .staticText : .group)
        let content = row.imageRect != nil || row.voiceRect != nil ? mediaLabel + ", " + summary : summary
        setAccessibilityLabel(content)
        setAccessibilityChildren(controls)
    }

    func playbackChanged() {
        let playing = player?.status(for: row?.entry.message?.file).playing == true
        voiceControl?.setAccessibilityLabel(
            playing ? String(localized: "Pause voice message") : String(localized: "Play voice message"))
        needsDisplay = true
    }

    func screenFrame(for box: CGRect) -> CGRect {
        guard let row, let window else { return .zero }
        let origin = row.origin(in: bounds.width)
        return window.convertToScreen(convert(box.offsetBy(dx: origin.x, dy: origin.y), to: nil))
    }

    override func layout() {
        super.layout()
        if let movie, let row, let box = row.imageRect {
            let origin = row.origin(in: bounds.width)
            movie.frame = box.offsetBy(dx: origin.x, dy: origin.y)
            movie.applyMask(row.mediaClip(in: movie.bounds))
        }
        avatar?.frame = CGRect(x: 12, y: bounds.height - 30, width: 30, height: 30)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let row, let context = NSGraphicsContext.current?.cgContext else { return }
        let origin = row.origin(in: bounds.width)
        context.saveGState()
        defer { context.restoreGState() }
        if let color = row.editColor {
            color.withAlphaComponent(0.14).setFill()
            bounds.fill()
        }
        context.translateBy(x: origin.x, y: origin.y)
        let rect = CGRect(origin: .zero, size: row.size)
        if let fill = row.fill {
            fill.setFill()
            if row.isPill {
                let radius = min(rect.height / 2, 11)
                NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            } else {
                let bubble = BubbleShape(
                    direction: row.isOutgoing ? .outgoing : .incoming, position: row.position,
                    mainRadius: row.corner)
                context.addPath(bubble.path(in: rect).cgPath)
                if row.gradient.count > 1, let gradient = NSGradient(colors: row.gradient) {
                    context.saveGState()
                    context.clip()
                    gradient.draw(in: rect, angle: 90)
                    context.restoreGState()
                } else {
                    context.fillPath()
                }
                if let border = row.border {
                    context.addPath(bubble.path(in: rect.insetBy(dx: 0.5, dy: 0.5)).cgPath)
                    context.setStrokeColor(border.cgColor)
                    context.setLineWidth(1)
                    context.strokePath()
                }
            }
        }
        for panel in row.panels {
            panel.color.setFill()
            NSBezierPath(roundedRect: panel.rect, xRadius: panel.radius, yRadius: panel.radius).fill()
        }
        if let box = row.imageRect {
            if let image = animatedFrame ?? image {
                draw(image, in: box, clip: row.mediaClip(in: box))
            } else {
                NSColor.secondaryLabelColor.withAlphaComponent(0.18).setFill()
                context.addPath(row.mediaClip(in: box))
                context.fillPath()
            }
        }
        if let box = row.voiceRect {
            let peaks = envelope?.peaks ?? []
            let state = player?.status(for: row.entry.message?.file)
            let count = max(1, Int(box.width / 4))
            for bar in 0..<count {
                let value = peaks.isEmpty ? 0.1 : CGFloat(peaks[min(peaks.count - 1, bar * peaks.count / count)])
                let height = max(2, value * box.height)
                let active = CGFloat(bar) / CGFloat(count) < (state?.fraction ?? 0)
                let ink = row.symbol?.color ?? .secondaryLabelColor
                (active ? ink : ink.withAlphaComponent(0.45)).setFill()
                NSBezierPath(
                    roundedRect: CGRect(
                        x: box.minX + CGFloat(bar) * 4, y: box.midY - height / 2,
                        width: 2.5, height: height), xRadius: 1, yRadius: 1
                ).fill()
            }
        }
        if let symbol = row.symbol {
            if row.imageRect != nil {
                NSColor.black.withAlphaComponent(0.5).setFill()
                NSBezierPath(ovalIn: symbol.rect.insetBy(dx: -10, dy: -10)).fill()
            }
            let playing = row.voiceRect != nil && player?.status(for: row.entry.message?.file).playing == true
            let icon = NSImage(systemSymbolName: playing ? "pause.fill" : symbol.name, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(paletteColors: [symbol.color]))
            icon?.draw(in: symbol.rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
        if let box = row.previewRect, let url = row.previewURL, LinkPreviewStore.isEnabled {
            let data = preview
            let inset = box.insetBy(dx: 8, dy: 5)
            let width = inset.width - (previewImage == nil ? 0 : 48)
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineBreakMode = .byTruncatingTail
            let host = data?.site ?? url.host() ?? url.absoluteString
            let title = data?.title ?? data?.description ?? url.absoluteString
            let ink = row.parts.first?.layout.text
            let color =
                ink.flatMap { $0.length > 0 ? $0.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor : nil }
                ?? .labelColor
            for (i, string) in [host, title].enumerated() {
                let font = i == 0 ? NSFont.systemFont(ofSize: 11, weight: .semibold) : MacTypography.body
                (string as NSString).draw(
                    in: CGRect(
                        x: inset.minX, y: inset.minY + CGFloat(i * 16),
                        width: width, height: i == 0 ? 16 : 28),
                    withAttributes: [.font: font, .foregroundColor: color, .paragraphStyle: paragraph])
            }
            if let previewImage {
                let thumbnail = CGRect(x: inset.maxX - 40, y: inset.minY, width: 40, height: 40)
                draw(
                    previewImage, in: thumbnail,
                    clip: CGPath(roundedRect: thumbnail, cornerWidth: 7, cornerHeight: 7, transform: nil))
            }
        }
        for part in row.parts { part.layout.draw(at: part.origin, in: context) }
        if let receipt = row.receipt {
            ReceiptGlyph.draw(
                receipt.status, context: .bubble, size: MacTypography.bubbleTime.pointSize, in: receipt.rect,
                color: receipt.check, clockColor: receipt.clock, failedColor: receipt.failed, in: context)
        }
        if let color = row.editColor {
            let shape = BubbleShape(
                direction: row.isOutgoing ? .outgoing : .incoming, position: row.position, mainRadius: row.corner)
            context.addPath(shape.path(in: rect).cgPath)
            context.setStrokeColor(color.cgColor)
            context.setLineWidth(2)
            context.strokePath()
        }
    }
    private func draw(_ image: CGImage, in rect: CGRect, clip: CGPath) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        defer { context.restoreGState() }
        context.addPath(clip)
        context.clip()
        let scale = max(rect.width / CGFloat(image.width), rect.height / CGFloat(image.height))
        let size = CGSize(width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale)
        context.translateBy(x: rect.midX - size.width / 2, y: rect.midY + size.height / 2)
        context.scaleBy(x: 1, y: -1)
        context.draw(image, in: CGRect(origin: .zero, size: size))
    }

    private func action(at location: CGPoint) -> ChatRowAction? {
        guard let row else { return nil }
        let origin = row.origin(in: bounds.width)
        let point = CGPoint(x: location.x - origin.x, y: location.y - origin.y)
        for part in row.parts {
            let relative = CGPoint(x: point.x - part.origin.x, y: point.y - part.origin.y)
            if let target = part.layout.target(at: relative) {
                switch target {
                case .link(let url): return .url(url)
                case .reveal: return .reveal
                }
            }
        }
        return row.targets.first(where: { $0.0.contains(point) })?.1
    }

    override func mouseDown(with event: NSEvent) {
        let start = convert(event.locationInWindow, from: nil)
        dragStart = nil
        guard let action = action(at: start) else { super.mouseDown(with: event); return }
        if case .media = action { dragStart = start }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = dragStart, let file = row?.entry.message?.file else { super.mouseDragged(with: event); return }
        let point = convert(event.locationInWindow, from: nil)
        guard hypot(point.x - start.x, point.y - start.y) >= 4 else { return }
        dragStart = nil
        let url = URL(fileURLWithPath: file)
        let item = NSDraggingItem(pasteboardWriter: url as NSURL)
        let preview = image.map { NSImage(cgImage: $0, size: .zero) } ?? NSWorkspace.shared.icon(forFile: file)
        item.setDraggingFrame(CGRect(x: start.x - 26, y: start.y - 26, width: 52, height: 52), contents: preview)
        beginDraggingSession(with: [item], event: event, source: self)
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        .copy
    }

    override func mouseUp(with event: NSEvent) {
        dragStart = nil
        if let message = row?.entry.message, let target = action(at: convert(event.locationInWindow, from: nil)) {
            onAction?(message, target)
        } else {
            super.mouseUp(with: event)
        }
    }

    override func accessibilityPerformShowMenu() -> Bool {
        guard let row, let message = row.entry.message, message.id > 0, let menu = contextMenu?(message, nil) else {
            return false
        }
        let origin = row.origin(in: bounds.width)
        Task { @MainActor [weak self] in
            guard let self, window != nil else { return }
            menu.popUp(positioning: nil, at: origin, in: self)
        }
        return true
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard let message = row?.entry.message, message.id > 0 else { return nil }
        let target = action(at: convert(event.locationInWindow, from: nil))
        let link: URL? = if case .url(let value) = target { value } else { nil }
        return contextMenu?(message, link)
    }

    isolated deinit { resourceTask?.cancel(); inlineTask?.cancel(); movie?.stop() }

}

@MainActor
private final class ChatRowElement: NSAccessibilityElement {
    private nonisolated let frameOnScreen: @MainActor @Sendable () -> CGRect
    private nonisolated let perform: @MainActor @Sendable () -> Bool

    init(view: ChatRowView, box: CGRect, role: NSAccessibility.Role, label: String, action: ChatRowAction) {
        frameOnScreen = { [weak view] in view?.screenFrame(for: box) ?? .zero }
        perform = { [weak view] in
            guard let view, let message = view.row?.entry.message, let invoke = view.onAction else { return false }
            invoke(message, action)
            return true
        }
        super.init()
        setAccessibilityParent(view)
        setAccessibilityRole(role)
        setAccessibilityLabel(label)
        setAccessibilityElement(true)
        setAccessibilityEnabled(true)
    }

    override func accessibilityFrame() -> NSRect { MainActor.assumeIsolated(frameOnScreen) }
    override func accessibilityPerformPress() -> Bool { MainActor.assumeIsolated(perform) }
}
