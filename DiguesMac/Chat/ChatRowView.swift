import AppKit
import Chatmail

@MainActor
final class ChatRowView: NSView, NSDraggingSource, NSMenuItemValidation {
    static let reuse = NSUserInterfaceItemIdentifier("chatHistoryRow")
    private(set) var row: ChatRowLayout?
    private var avatar: AvatarView?
    private var reactorViews: [AvatarView] = []
    weak var locations: ChatLocations?
    private var locationCard: ChatLocationCard?
    weak var player: ChatVoicePlayer?
    var onAction: ((ChatMessage, ChatRowAction) -> Void)?
    var onReply: ((ChatMessage) -> Void)?
    var contextMenu: ((ChatMessage, URL?, CGPoint) -> Void)?
    var onDisplay: ((ChatRowView) -> Void)?
    /// Page data for this row's link arrived: the history lays the row out again with the whole card.
    var onLinkPreview: (() -> Void)?
    /// A picture core gave no dimensions for was decoded: its bubble can take its real shape.
    var onPictureSize: (() -> Void)?
    private var dragStart: CGPoint?
    /// The table a sideways gesture scrolls; undecided until the gesture's first movement.
    private var scrolledTable: (decided: Bool, index: Int?) = (true, nil)
    private enum Granularity { case character, word, paragraph }
    /// Selected characters of the message text. The anchor is the unit the last plain click chose: drags and
    /// shift-clicks grow the selection from it by the click's unit (character, word or paragraph).
    private var selection = NSRange(location: 0, length: 0)
    private var selectionAnchor: NSRange?
    private var granularity = Granularity.character
    private var isSelecting = false
    private var quotePicture: CGImage?
    private var webxdcKey: WebxdcStore.Key?
    private var quoteTask: Task<Void, Never>?
    private weak var flashLayer: CALayer?
    private weak var reactionLayer: CALayer?
    private var resourceTask: Task<Void, Never>?
    private struct PictureFile: Equatable {
        let path: String
        let isVideo: Bool
    }
    private var pictureFiles: [PictureFile] = []
    private var pictures: [String: CGImage] = [:]
    private var pictureTask: Task<Void, Never>?
    private var inlineFile: String?
    private var inlineTask: Task<Void, Never>?
    private var animatedFrame: CGImage?
    private var movies: [Int: ChatInlineMovie] = [:]
    /// The animated sticker's player, kept hidden while the reused row shows something else.
    private var sticker: LottieFramesPlayer?
    /// The time pill redrawn above the sticker's layer, which would otherwise cover it.
    private var stickerPill: ChatRowOverlay?
    private var previewImage: CGImage?
    private var envelope: VoiceEnvelope?
    private weak var voiceControl: ChatRowElement?

    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        identifier = Self.reuse
        wantsLayer = true
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        let doubleClick = NSClickGestureRecognizer(target: self, action: #selector(replyOnDoubleClick(_:)))
        doubleClick.numberOfClicksRequired = 2
        doubleClick.delaysPrimaryMouseButtonEvents = false
        addGestureRecognizer(doubleClick)
    }

    required init?(coder: NSCoder) { nil }

    override func viewWillDraw() {
        super.viewWillDraw()
        // Core Animation drops animations committed before the window is presented.
        onDisplay?(self)
    }

    func show(_ row: ChatRowLayout) {
        if webxdcKey != row.webxdcKey {
            webxdcKey = row.webxdcKey
            if let key = webxdcKey {
                let pack = row.stickerPackFile
                Task {
                    await WebxdcStore.shared.load(accountId: key.accountId, messageId: key.messageId)
                    if let pack {
                        await StickerPackInstall.shared.load(
                            accountId: key.accountId, chatId: pack.chatId, messageId: key.messageId, file: pack.file,
                            library: .shared)
                    }
                }
            }
        }
        let previous = self.row
        self.row = row
        if previous?.entry.id != row.entry.id || previous?.bodyText != row.bodyText {
            selection = NSRange(location: 0, length: 0)
            selectionAnchor = nil
            isSelecting = false
        } else if let part = row.bodyPart, let scroll = previous?.body?.layout.scroll,
            scroll.count == row.parts[part].layout.tables.count
        {
            self.row?.parts[part].layout.scroll = zip(scroll, row.parts[part].layout.tables).map { min($0, $1.maxScroll) }
        }
        if previous?.entry.id != row.entry.id {
            layer?.removeAnimation(forKey: "arrival")
            layer?.removeAnimation(forKey: "arrivalFade")
            layer?.removeAnimation(forKey: "displacement")
            flashLayer?.removeFromSuperlayer()
            reactionLayer?.removeFromSuperlayer()
        } else if let previous, window != nil, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
            let added = row.targets.first(where: { target in
                target.ownReaction != nil
                    && !previous.targets.contains {
                        $0.ownReaction == target.ownReaction && $0.owner?.id == target.owner?.id
                    }
            })
        {
            popReaction(added.rect, in: row)
        }
        let media = row.quoteImage?.media
        if media != previous?.quoteImage?.media {
            quoteTask?.cancel()
            quotePicture = media?.file.flatMap(BubbleImageCache.cached)?.image
            if let media, let file = media.file, quotePicture == nil {
                quoteTask = Task { [weak self] in
                    let decoded = await BubbleImageCache.load(file, isVideo: media.isVideo)?.image
                    guard !Task.isCancelled, let self, self.row?.quoteImage?.media == media else { return }
                    self.quotePicture = decoded
                    self.needsDisplay = true
                }
            }
        }
        if let style = row.locationCard, let message = row.entry.message, let locations {
            let card = locationCard ?? ChatLocationCard()
            if locationCard == nil { locationCard = card; addSubview(card) }
            card.show(message, locations: locations, style: style)
        } else {
            locationCard?.removeFromSuperview()
            locationCard = nil
        }
        window?.invalidateCursorRects(for: self)
        loadPictures(row.mediaTiles.filter { $0.message.id != row.lottieTile?.message.id })
        updateSticker(row)
        let file = row.entry.message?.file
        let page = row.linkCard?.preview
        if file != previous?.entry.message?.file || row.previewURL != previous?.previewURL || row.entry.id != previous?.entry.id
            || page != previous?.linkCard?.preview
        {
            resourceTask?.cancel()
            envelope = file.flatMap { VoiceWaveforms.cached(URL(fileURLWithPath: $0)) }
            let url = row.previewURL
            let imagePath = page?.imageFile.map { LinkPreviewStore.directory.appending(path: $0).path }
            previewImage = imagePath.flatMap { BubbleImageCache.cached($0)?.image }
            if row.voiceRect != nil && envelope == nil || url != nil && page == nil || previewImage == nil && imagePath != nil {
                resourceTask = Task { [weak self] in
                    var wave: VoiceEnvelope?, metadata: LinkPreview?, thumbnail: CGImage?
                    if let file, row.voiceRect != nil {
                        wave = try? await VoiceWaveforms.shared.envelope(URL(fileURLWithPath: file))
                    }
                    if let url, page == nil, LinkPreviewStore.isEnabled, !Task.isCancelled {
                        metadata = await LinkPreviewStore.load(url)
                    }
                    if let imagePath, !Task.isCancelled {
                        thumbnail = await BubbleImageCache.load(imagePath, isVideo: false)?.image
                    }
                    guard !Task.isCancelled, let self, self.row?.entry.id == row.entry.id,
                        self.row?.entry.message?.file == file, self.row?.previewURL == url,
                        self.row?.linkCard?.preview == page
                    else { return }
                    if let wave { self.envelope = wave }
                    if let thumbnail { self.previewImage = thumbnail }
                    self.needsDisplay = true
                    if metadata != nil { self.onLinkPreview?() }
                }
            }
        }
        if let sender = row.avatar {
            let image = avatar ?? AvatarView()
            if avatar == nil { avatar = image; addSubview(image) }
            image.show(sender)
        }
        avatar?.isHidden = row.avatar == nil
        while reactorViews.count < row.reactorAvatars.count {
            let view = AvatarView()
            view.layer?.mask = CAShapeLayer()
            reactorViews.append(view)
            addSubview(view)
        }
        for (index, view) in reactorViews.enumerated() {
            view.isHidden = index >= row.reactorAvatars.count
            if !view.isHidden { view.show(row.reactorAvatars[index].contact) }
        }
        setAccessibilityHelp(row.editColor == nil ? nil : String(localized: "Editing message"))
        updateAccessibility(row)
        needsLayout = true
        needsDisplay = true
    }

    private func updateSticker(_ row: ChatRowLayout) {
        guard let file = row.lottieTile?.message.file ?? row.packCover?.key else {
            sticker?.clear()
            sticker?.isHidden = true
            stickerPill?.isHidden = true
            return
        }
        let player =
            sticker
            ?? {
                let player = LottieFramesPlayer()
                // A file that turns out not to be a playable sticker is laid out again, as a file.
                player.onFailure = { [weak self] in self?.onPictureSize?() }
                addSubview(player, positioned: .below, relativeTo: stickerPill)
                sticker = player
                return player
            }()
        player.isHidden = false
        // A cover is drawn from the cache at once; its icon showed the same frame before.
        player.showsSkeleton = row.packCover == nil
        if player.path != file { player.show(path: file, playback: stickerPlayback, tier: row.packCover == nil ? .chat : .grid) }
        if row.timePill != nil, row.lottieTile != nil {
            let pill =
                stickerPill
                ?? {
                    let overlay = ChatRowOverlay()
                    overlay.drawContent = { [weak self] context in self?.drawTimePill(in: context) }
                    addSubview(overlay)
                    stickerPill = overlay
                    return overlay
                }()
            pill.isHidden = false
            pill.needsDisplay = true
        } else {
            stickerPill?.isHidden = true
        }
    }

    /// Loops while sticker animations are on, plays once otherwise, as on the iPhone; a pack's cover then holds still.
    private var stickerPlayback: LottieFramesPlayer.Playback {
        PowerSaving.shared.allows(.stickerAnimations) ? .loop : row?.packCover == nil ? .once : .still
    }

    private var drawsPillAboveSticker: Bool { stickerPill?.isHidden == false && row?.lottieTile != nil }

    private func loadPictures(_ tiles: [ChatRowLayout.MediaTile]) {
        let files = tiles.compactMap { tile in
            tile.message.file.map { PictureFile(path: $0, isVideo: tile.message.viewType == "Video") }
        }
        guard files != pictureFiles else { return }
        pictureFiles = files
        pictureTask?.cancel()
        var warm: [String: CGImage] = [:]
        for file in files { warm[file.path] = pictures[file.path] ?? BubbleImageCache.cached(file.path)?.image }
        pictures = warm
        let missing = files.filter { warm[$0.path] == nil }
        guard !missing.isEmpty else { return }
        let unsized = Set(
            tiles.filter { $0.message.dimensionsWidth <= 0 || $0.message.dimensionsHeight <= 0 }
                .compactMap(\.message.file).filter { BubbleImageCache.pixelSize($0) == nil })
        pictureTask = Task { [weak self] in
            var resized = false
            for file in missing {
                guard !Task.isCancelled else { return }
                let picture = await BubbleImageCache.load(file.path, isVideo: file.isVideo)?.image
                guard !Task.isCancelled else { return }
                self?.pictures[file.path] = picture
                self?.needsDisplay = true
                if picture != nil, unsized.contains(file.path) { resized = true }
            }
            if resized { self?.onPictureSize?() }
        }
    }

    func setInlinePlayback(_ visible: Bool) {
        let videos =
            visible && PowerSaving.shared.allows(.autoplayVideos)
            ? (row?.mediaTiles ?? []).filter { $0.message.viewType == "Video" && $0.ready } : []
        for (id, movie) in movies where !videos.contains(where: { $0.message.id == id && $0.message.file == movie.file }) {
            movie.stop()
            movies[id] = nil
        }
        for tile in videos where movies[tile.message.id] == nil {
            if let file = tile.message.file {
                let movie = ChatInlineMovie(file: file)
                movies[tile.message.id] = movie
                addSubview(movie)
                needsLayout = true
            }
        }

        if let sticker, !sticker.isHidden {
            if visible { sticker.play(stickerPlayback) } else { sticker.stop() }
        }
        let message = row?.entry.message
        let feature: PowerFeature? =
            switch message?.viewType {
            case "Gif": .autoplayGifs
            case "Sticker": .stickerAnimations
            default: nil
            }
        let file =
            visible && feature.map(PowerSaving.shared.allows) == true && row?.lottieTile == nil ? message?.file : nil
        guard file != inlineFile else { return }
        inlineFile = file
        inlineTask?.cancel()
        animatedFrame = nil
        needsDisplay = true
        guard let file else { return }
        inlineTask = Task { [weak self] in
            await ChatAnimatedImage.play(file) { [weak self] frame in
                guard !Task.isCancelled, self?.inlineFile == file else { return }
                self?.animatedFrame = frame
                self?.needsDisplay = true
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
        func mediaLabel(for message: ChatMessage) -> String {
            switch message.viewType {
            case "Image": String(localized: "Photo")
            case "Gif": String(localized: "GIF")
            case "Video": String(localized: "Video")
            case "Sticker": String(localized: "Sticker")
            case "Voice": String(localized: "Voice message")
            case _ where BubbleContentKind(message) == .sticker: String(localized: "Sticker")
            default: message.fileName ?? String(localized: "File")
            }
        }
        for target in row.targets {
            let action = target.action
            let owner = target.owner ?? message
            let mediaLabel = mediaLabel(for: owner)
            let role: NSAccessibility.Role
            let label: String
            switch action {
            case .media:
                role = row.mediaTiles.isEmpty ? .button : .image
                label = mediaLabel
            case .webxdc: role = .button; label = row.webxdcButton ?? String(localized: "Start")
            case .location:
                role = .button
                label = message.isLiveLocationStart ? String(localized: "Live Location") : String(localized: "Location")
            case .voice: role = .button; label = String(localized: "Play voice message")
            case .voiceSpeed: role = .button; label = String(localized: "Playback Speed")
            case .transcribe:
                role = .button; label = row.voice?.options.transcribeLabel ?? String(localized: "Transcribe voice message")
            case .download: role = .button; label = String(localized: "Download \(mediaLabel)")
            case .quote: role = .button; label = String(localized: "Show quoted message")
            case .url(let url):
                role = .link
                label = row.previewURL == url ? row.linkCard?.preview?.title ?? url.absoluteString : url.absoluteString
            case .react(let emoji):
                role = .button
                label = emoji.map { String(localized: "React \($0)") } ?? String(localized: "Remove reaction")
            case .senderProfile:
                role = .button
                label = String(localized: "Info")
            case .reveal: role = .button; label = String(localized: "Show spoiler")
            case .call: role = .button; label = row.parts.first?.layout.text.string ?? ""
            }
            let control = ChatRowElement(view: self, box: target.rect, role: role, label: label, action: action, message: owner)
            if case .voice = action { voiceControl = control }
            if case .voiceSpeed = action { control.setAccessibilityValue(row.voice?.options.speedLabel) }
            if let reactors = target.reactors { control.setAccessibilityValue(reactors) }
            if case .call = action { control.setAccessibilityHelp(String(localized: "Calls back")) }
            controls.append(control)
        }
        for part in row.parts {
            for (box, action, label) in part.layout.interactiveRuns(at: part.origin) {
                let isLink = if case .url = action { true } else { false }
                controls.append(
                    ChatRowElement(
                        view: self, box: box, role: isLink ? .link : .button, label: label, action: action, message: message))
            }
        }
        setAccessibilityRole(controls.isEmpty ? .staticText : .group)
        var content = !row.mediaTiles.isEmpty || row.voiceRect != nil ? mediaLabel(for: message) + ", " + summary : summary
        if row.failedMarker != nil { content += ", " + MessageDeliveryStatus.failed.label }
        setAccessibilityLabel(content)
        setAccessibilityChildren(controls)
    }

    func playbackChanged() {
        let playing = player?.status(for: row?.entry.message?.file, messageID: row?.entry.message?.id).playing == true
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
        if let row, let rect = row.locationCard?.rect {
            let origin = row.origin(in: bounds.width)
            locationCard?.frame = rect.offsetBy(dx: origin.x, dy: origin.y)
        }
        if let row, let rect = row.lottieTile?.rect ?? row.packCover?.rect, let sticker {
            let origin = row.origin(in: bounds.width)
            sticker.frame = rect.offsetBy(dx: origin.x, dy: origin.y)
            if let pill = row.timePill?.rect {
                stickerPill?.frame = pill.offsetBy(dx: origin.x, dy: origin.y)
            }
        }
        if let row, !movies.isEmpty {
            let origin = row.origin(in: bounds.width)
            for tile in row.mediaTiles {
                guard let movie = movies[tile.message.id] else { continue }
                movie.frame = tile.rect.offsetBy(dx: origin.x, dy: origin.y)
                movie.applyMask(row.mediaClip(in: movie.bounds, edges: tile.edges))
            }
        }
        let side = ChatRowLayout.avatarSize
        if let row {
            let x = row.isCloud && row.isOutgoing ? bounds.width - ChatRowLayout.margin - side : ChatRowLayout.margin
            avatar?.frame = CGRect(x: x, y: row.height - row.gap - side, width: side, height: side)
            layoutReactors(row)
        }
    }

    /// Places the reactor avatars; each one cuts a gap into the one before it, so the chip shows through.
    private func layoutReactors(_ row: ChatRowLayout) {
        let origin = row.origin(in: bounds.width)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        for (index, item) in row.reactorAvatars.enumerated() where index < reactorViews.count {
            let view = reactorViews[index]
            view.frame = item.rect.offsetBy(dx: origin.x, dy: origin.y)
            let path = CGMutablePath()
            path.addRect(view.bounds)
            if index + 1 < row.reactorAvatars.count,
                row.reactorAvatars[index + 1].rect.minX - item.rect.minX == ChatRowLayout.reactorAvatarStep
            {
                let next = row.reactorAvatars[index + 1].rect.offsetBy(dx: -item.rect.minX, dy: -item.rect.minY)
                path.addEllipse(in: next.insetBy(dx: -1.5, dy: -1.5))
            }
            let mask = view.layer?.mask as? CAShapeLayer
            mask?.frame = view.bounds
            mask?.fillRule = .evenOdd
            mask?.path = path
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let row, let context = NSGraphicsContext.current?.cgContext else { return }
        let origin = row.origin(in: bounds.width)
        context.saveGState()
        defer { context.restoreGState() }
        if !selectedIds.isEmpty {
            NSColor.controlAccentColor.withAlphaComponent(0.20).setFill()
            bounds.fill()
        }
        if let color = row.editColor {
            color.withAlphaComponent(0.14).setFill()
            bounds.fill()
        }
        context.translateBy(x: origin.x, y: origin.y)
        let rect = CGRect(origin: .zero, size: row.backgroundSize(in: bounds.width))
        if row.isCloud, let fill = row.fill {
            drawCloud(row, in: rect, fill: fill, context: context)
        } else if let fill = row.fill {
            fill.setFill()
            if row.isPill || row.isBar {
                let radius = row.isBar ? row.corner : min(rect.height / 2, 11)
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
        if let quote = row.quote {
            context.saveGState()
            NSBezierPath(roundedRect: quote.rect, xRadius: 5, yRadius: 5).addClip()
            quote.tint.withAlphaComponent(0.1).setFill()
            quote.rect.fill()
            quote.tint.setFill()
            CGRect(x: quote.rect.minX, y: quote.rect.minY, width: 3, height: quote.rect.height).fill()
            context.restoreGState()
        }
        if let box = row.quoteImage?.rect {
            let clip = CGPath(roundedRect: box, cornerWidth: 4, cornerHeight: 4, transform: nil)
            if let quotePicture {
                draw(quotePicture, in: box, clip: clip)
            } else {
                NSColor.secondaryLabelColor.withAlphaComponent(0.18).setFill()
                context.addPath(clip)
                context.fillPath()
            }
        }
        if let (box, pixels) = row.webxdcIcon, let image = pixels {
            draw(image, in: box, clip: CGPath(roundedRect: box, cornerWidth: 10, cornerHeight: 10, transform: nil))
        }
        for tile in row.mediaTiles where tile.message.id != row.lottieTile?.message.id {
            let box = tile.rect
            let clip = row.mediaClip(in: box, edges: tile.edges)
            let file = tile.message.file
            if let image = (file == inlineFile ? animatedFrame : nil) ?? file.flatMap({ pictures[$0] }) {
                draw(image, in: box, clip: clip)
            } else {
                NSColor.secondaryLabelColor.withAlphaComponent(0.18).setFill()
                context.addPath(clip)
                context.fillPath()
            }
            if row.mediaTiles.count > 1, selectedIds.contains(tile.message.id) {
                let badge = CGRect(x: box.maxX - 24, y: box.minY + 4, width: 20, height: 20)
                NSColor.controlAccentColor.setFill()
                NSBezierPath(ovalIn: badge).fill()
                drawSymbol("checkmark", in: badge.insetBy(dx: 4, dy: 4), color: .white)
            }
            if let symbol = tile.symbol {
                let rect = CGRect(x: box.midX - 9, y: box.midY - 9, width: 18, height: 18)
                NSColor.black.withAlphaComponent(0.5).setFill()
                NSBezierPath(ovalIn: rect.insetBy(dx: -10, dy: -10)).fill()
                drawSymbol(symbol, in: rect, color: .white)
            }
        }
        let pillAbove = drawsPillAboveSticker
        if let pill = row.timePill, !pillAbove {
            pill.color.setFill()
            NSBezierPath(roundedRect: pill.rect, xRadius: pill.rect.height / 2, yRadius: pill.rect.height / 2).fill()
        }
        row.voice?.draw(envelope: envelope, player: player)
        for symbol in [row.symbol, row.callArrow].compactMap(\.self) {
            drawSymbol(symbol.name, in: symbol.rect, color: symbol.color)
        }
        if let card = row.linkCard {
            context.saveGState()
            NSBezierPath(roundedRect: card.rect, xRadius: 4, yRadius: 4).addClip()
            card.accent.withAlphaComponent(0.1).setFill()
            card.rect.fill()
            card.accent.setFill()
            CGRect(x: card.rect.minX, y: card.rect.minY, width: 3, height: card.rect.height).fill()
            context.restoreGState()
            if let box = card.image {
                let clip = CGPath(roundedRect: box, cornerWidth: 4, cornerHeight: 4, transform: nil)
                if let previewImage {
                    draw(previewImage, in: box, clip: clip)
                } else {
                    NSColor.secondaryLabelColor.withAlphaComponent(0.18).setFill()
                    context.addPath(clip)
                    context.fillPath()
                }
            }
        }
        if let marker = row.failedMarker {
            marker.color.setFill()
            NSBezierPath(ovalIn: marker.rect).fill()
            let mark = NSAttributedString(string: "!", attributes: [.font: Self.failedMarkFont, .foregroundColor: NSColor.white])
            let size = mark.size()
            mark.draw(at: CGPoint(x: marker.rect.midX - size.width / 2, y: marker.rect.midY - size.height / 2))
        }
        if row.isBar { context.translateBy(x: floor((rect.width - row.size.width) / 2), y: 0) }
        for (index, part) in row.parts.enumerated() where !(pillAbove && index == row.timePillPart) {
            part.layout.draw(
                at: part.origin, in: context, selected: index == row.bodyPart ? selection : nil,
                selectionColor: row.selectionColor)
        }
        if let receipt = row.receipt, !pillAbove {
            ReceiptGlyph.draw(
                receipt.status, context: .bubble, size: MacTypography.bubbleTime.pointSize, in: receipt.rect,
                color: receipt.check, clockColor: receipt.clock, failedColor: receipt.failed, in: context)
        }
        if let color = row.editColor, !row.isPill {
            let shape =
                row.isCloud
                ? CumulusCloudShape().path(in: rect).cgPath
                : BubbleShape(
                    direction: row.isOutgoing ? .outgoing : .incoming, position: row.position, mainRadius: row.corner
                ).path(in: rect).cgPath
            context.addPath(shape)
            context.setStrokeColor(color.cgColor)
            context.setLineWidth(2)
            context.strokePath()
        }
    }

    /// The time pill, its time and receipt, in the pill's own coordinates.
    private func drawTimePill(in context: CGContext) {
        guard let row, let pill = row.timePill else { return }
        context.translateBy(x: -pill.rect.minX, y: -pill.rect.minY)
        pill.color.setFill()
        NSBezierPath(roundedRect: pill.rect, xRadius: pill.rect.height / 2, yRadius: pill.rect.height / 2).fill()
        if let index = row.timePillPart, row.parts.indices.contains(index) {
            row.parts[index].layout.draw(at: row.parts[index].origin, in: context, selected: nil, selectionColor: nil)
        }
        if let receipt = row.receipt {
            ReceiptGlyph.draw(
                receipt.status, context: .bubble, size: MacTypography.bubbleTime.pointSize, in: receipt.rect,
                color: receipt.check, clockColor: receipt.clock, failedColor: receipt.failed, in: context)
        }
    }

    private static let failedMarkFont: NSFont = {
        let bold = NSFont.systemFont(ofSize: 15, weight: .bold)
        return bold.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: 15) } ?? bold
    }()

    /// The `/me` cloud and its two thought dots: fill (or the outgoing gradient), a hairline stroke and a soft shadow.
    private func drawCloud(_ row: ChatRowLayout, in rect: CGRect, fill: NSColor, context: CGContext) {
        let shapes = [CumulusCloudShape().path(in: rect).cgPath] + row.thoughtDots.map { CGPath(ellipseIn: $0, transform: nil) }
        let lineWidth = 1 / (window?.backingScaleFactor ?? 2) + DiguesMetrics.Bubble.strokeExtraWidth
        for path in shapes {
            context.saveGState()
            context.setShadow(
                offset: CGSize(width: 0, height: -1), blur: 3,
                color: NSColor.black.withAlphaComponent(row.isDark ? 0.20 : 0.06).cgColor)
            context.addPath(path)
            fill.setFill()
            context.fillPath()
            context.restoreGState()
            if row.gradient.count > 1, path === shapes.first, let gradient = NSGradient(colors: row.gradient) {
                context.saveGState()
                context.addPath(path)
                context.clip()
                gradient.draw(in: rect, angle: 90)
                context.restoreGState()
            }
            if let border = row.border {
                context.addPath(path)
                context.setStrokeColor(border.cgColor)
                context.setLineWidth(lineWidth)
                context.setLineJoin(.round)
                context.strokePath()
            }
        }
    }

    private func drawSymbol(_ name: String, in rect: CGRect, color: NSColor) {
        let icon = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(paletteColors: [color]))
        icon?.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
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
        if let avatar, !avatar.isHidden, avatar.frame.contains(location) { return .senderProfile }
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
        return row.targets.first(where: { $0.rect.contains(point) })?.action
    }

    private func message(at location: CGPoint) -> ChatMessage? {
        guard let row else { return nil }
        if let avatar, !avatar.isHidden, avatar.frame.contains(location) { return row.entry.message }
        let origin = row.origin(in: bounds.width)
        let point = CGPoint(x: location.x - origin.x, y: location.y - origin.y)
        return row.targets.first { $0.rect.contains(point) }?.owner ?? row.mediaTiles.first { $0.rect.contains(point) }?.message
            ?? row.entry.message
    }

    /// A sideways gesture over a table wider than the bubble scrolls the table; anything else scrolls the history.
    override func scrollWheel(with event: NSEvent) {
        if event.phase.contains(.began) || event.phase.contains(.mayBegin) || event.phase.isEmpty && event.momentumPhase.isEmpty {
            scrolledTable = (false, nil)
        }
        if !scrolledTable.decided, event.scrollingDeltaX != 0 || event.scrollingDeltaY != 0 {
            let sideways = abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY)
            scrolledTable = (true, sideways ? scrollableTable(at: convert(event.locationInWindow, from: nil)) : nil)
        }
        guard let table = scrolledTable.index, let part = row?.bodyPart, let layout = row?.body?.layout,
            table < layout.tables.count
        else { return super.scrollWheel(with: event) }
        let offset = min(max(0, layout.scroll[table] - event.scrollingDeltaX), layout.tables[table].maxScroll)
        if offset != layout.scroll[table] {
            row?.parts[part].layout.scroll[table] = offset
            needsDisplay = true
            window?.invalidateCursorRects(for: self)
        }
        // The history saw the gesture begin, so it also sees it end.
        if event.phase.contains(.ended) || event.phase.contains(.cancelled) { super.scrollWheel(with: event) }
    }

    private func scrollableTable(at location: CGPoint) -> Int? {
        guard let row, let body = row.body else { return nil }
        let origin = row.origin(in: bounds.width)
        let point = CGPoint(x: location.x - origin.x - body.origin.x, y: location.y - origin.y - body.origin.y)
        return body.layout.tables.indices.first {
            body.layout.tables[$0].maxScroll > 0 && body.layout.tables[$0].viewport.contains(point)
        }
    }

    override var acceptsFirstResponder: Bool { true }

    var preservesMenuSelection = false
    var selectMessage: ((ChatMessage, NSEvent.ModifierFlags) -> Void)?
    private var selectionMode = false
    private var selectedIds: Set<Int> = []
    private var handledSelectionClick = false

    func showSelection(_ ids: Set<Int>) {
        selectionMode = !ids.isEmpty
        selectedIds = ids.intersection(row?.entry.messageIds ?? [])
        setAccessibilitySelected(!selectedIds.isEmpty)
        needsDisplay = true
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        if selectionMode || !NSEvent.modifierFlags.intersection([.command, .shift]).isEmpty { return self }
        return hit
    }

    override func resignFirstResponder() -> Bool {
        if preservesMenuSelection { return true }
        setSelection(NSRange(location: 0, length: 0))
        selectionAnchor = nil
        return true
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        guard let row, row.entry.message != nil else { return }
        let origin = row.origin(in: bounds.width)
        if let body = row.body {
            let text = body.layout.text
            text.enumerateAttributes(in: NSRange(location: 0, length: text.length)) { attributes, range, _ in
                let hand = attributes[.link] != nil || attributes[ChatMessageText.spoiler] != nil
                for rect in body.layout.rects(for: range) {
                    addCursorRect(
                        rect.offsetBy(dx: origin.x + body.origin.x, dy: origin.y + body.origin.y),
                        cursor: hand ? .pointingHand : .iBeam)
                }
            }
        }
        for target in row.targets { addCursorRect(target.rect.offsetBy(dx: origin.x, dy: origin.y), cursor: .pointingHand) }
    }

    /// Where `location` falls in the message text: its character boundary, or nil outside the text's box.
    private func bodyBoundary(at location: CGPoint, clamped: Bool) -> Int? {
        guard let row, let body = row.body else { return nil }
        let origin = row.origin(in: bounds.width)
        let point = CGPoint(x: location.x - origin.x - body.origin.x, y: location.y - origin.y - body.origin.y)
        guard clamped || CGRect(origin: .zero, size: body.layout.size).contains(point) else { return nil }
        if granularity != .character, let index = body.layout.character(at: point) { return index }
        return body.layout.boundary(at: point)
    }

    private func setSelection(_ range: NSRange) {
        guard range != selection else { return }
        selection = range
        needsDisplay = true
    }

    /// The character, word or paragraph at `index`; a paragraph leaves out its line break.
    private func unit(at index: Int, in text: NSAttributedString) -> NSRange {
        let string = text.string as NSString
        switch granularity {
        case .character: return NSRange(location: index, length: 0)
        case .word: return string.length == 0 ? NSRange() : text.doubleClick(at: min(index, string.length - 1))
        case .paragraph:
            var start = 0, end = 0
            string.getParagraphStart(&start, end: nil, contentsEnd: &end, for: NSRange(location: index, length: 0))
            return NSRange(location: start, length: end - start)
        }
    }

    private func extendSelection(to index: Int) {
        guard let anchor = selectionAnchor, let text = row?.body?.layout.text else { return }
        setSelection(NSUnionRange(anchor, unit(at: index, in: text)))
    }

    @objc private func replyOnDoubleClick(_ gesture: NSClickGestureRecognizer) {
        let point = gesture.location(in: self)
        guard !selectionMode, !handledSelectionClick, let row, let message = row.entry.message, message.id > 0,
            bodyBoundary(at: point, clamped: false) == nil,
            CGRect(origin: row.origin(in: bounds.width), size: row.size).contains(point), action(at: point) == nil
        else { return }
        onReply?(message)
    }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) { rightMouseDown(with: event); return }
        let start = convert(event.locationInWindow, from: nil)
        dragStart = nil
        isSelecting = false
        let extends = event.modifierFlags.contains(.shift) && event.clickCount == 1 && selectionAnchor != nil
        handledSelectionClick = false
        if let selectMessage, let message = message(at: start), message.id > 0,
            selectionMode || event.modifierFlags.contains(.command)
                || (event.modifierFlags.contains(.shift) && (!extends || selectedText == nil))
        {
            handledSelectionClick = true
            window?.makeFirstResponder(self)
            selectMessage(message, event.modifierFlags)
            return
        }
        granularity = event.clickCount == 1 ? .character : event.clickCount == 2 ? .word : .paragraph
        if let action = action(at: start), !extends && event.clickCount == 1 || bodyBoundary(at: start, clamped: false) == nil {
            if case .media = action { dragStart = start }
            return
        }
        guard let index = bodyBoundary(at: start, clamped: false), let text = row?.body?.layout.text else {
            setSelection(NSRange(location: 0, length: 0))
            selectionAnchor = nil
            super.mouseDown(with: event)
            return
        }
        window?.makeFirstResponder(self)
        if !extends {
            selectionAnchor = unit(at: index, in: text)
        }
        isSelecting = true
        extendSelection(to: index)
    }

    override func mouseDragged(with event: NSEvent) {
        if handledSelectionClick { return }
        if isSelecting {
            if let index = bodyBoundary(at: convert(event.locationInWindow, from: nil), clamped: true) {
                extendSelection(to: index)
            }
            return
        }
        guard let start = dragStart, let file = message(at: start)?.file else { super.mouseDragged(with: event); return }
        let point = convert(event.locationInWindow, from: nil)
        guard hypot(point.x - start.x, point.y - start.y) >= 4 else { return }
        dragStart = nil
        let url = URL(fileURLWithPath: file)
        let item = NSDraggingItem(pasteboardWriter: url as NSURL)
        let preview = pictures[file].map { NSImage(cgImage: $0, size: .zero) } ?? NSWorkspace.shared.icon(forFile: file)
        item.setDraggingFrame(CGRect(x: start.x - 26, y: start.y - 26, width: 52, height: 52), contents: preview)
        beginDraggingSession(with: [item], event: event, source: self)
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        .copy
    }

    override func mouseUp(with event: NSEvent) {
        if event.modifierFlags.contains(.control) || handledSelectionClick { return }
        dragStart = nil
        if isSelecting {
            isSelecting = false
            return
        }
        let point = convert(event.locationInWindow, from: nil)
        if let message = message(at: point), let target = action(at: point) {
            onAction?(message, target)
        } else {
            super.mouseUp(with: event)
        }
    }

    override func accessibilityPerformShowMenu() -> Bool {
        guard let row, let message = row.entry.message, message.id > 0, let contextMenu else { return false }
        contextMenu(message, nil, convert(row.origin(in: bounds.width), to: nil))
        return true
    }

    var selectedText: String? {
        guard selection.length > 0, let text = row?.body?.layout.text else { return nil }
        return (text.string as NSString).substring(with: selection)
    }

    @objc func copy(_ sender: Any?) {
        if let selectedText { SystemActions.copy(selectedText) }
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        menuItem.action != #selector(copy(_:)) || selection.length > 0
    }

    override func rightMouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard let message = message(at: point), message.id > 0 else { super.rightMouseDown(with: event); return }
        let target = action(at: point)
        let link: URL? = if case .url(let value) = target { value } else { nil }
        contextMenu?(message, link, event.locationInWindow)
    }

    private func spring(_ keyPath: String) -> CASpringAnimation {
        let animation = CASpringAnimation(perceptualDuration: 0.35, bounce: 0)
        animation.keyPath = keyPath
        animation.duration = 0.35
        return animation
    }

    /// Presentation-only offsets leave the table's row frames and scrolling anchor at their final positions.
    var arrivalOffset: CGFloat {
        guard let layer, layer.animation(forKey: "displacement") != nil, let shown = layer.presentation() else { return 0 }
        return (shown.position.y - layer.position.y) * layerDown
    }

    private var layerDown: CGFloat {
        guard let layer, let parent = layer.superlayer else { return 1 }
        let top = layer.convert(convertToLayer(CGPoint.zero), to: parent)
        let below = layer.convert(convertToLayer(CGPoint(x: 0, y: 1)), to: parent)
        return below.y >= top.y ? 1 : -1
    }

    /// Glides the row back from `offset` (down is positive): the send curve while our bubble flies, else the list spring.
    func animateDisplacement(from offset: CGFloat, sent: Bool) {
        guard abs(offset) > 0.5, let layer else { return }
        let from = offset * layerDown
        let motion =
            sent
            ? DiguesHistoryMotion.curve(
                keyPath: "position.y", from: from, duration: DiguesHistoryMotion.sendDuration,
                timing: DiguesHistoryMotion.sendVertical)
            : DiguesHistoryMotion.listSpring(keyPath: "position.y", from: from, duration: DiguesHistoryMotion.insertionDuration)
        layer.add(motion, forKey: "displacement")
    }

    /// A bubble we sent leaves the composer `field` (window coordinates); any other new row rises from below its slot.
    func animateArrival(shift: CGFloat, sent: Bool, field: CGRect?) {
        guard let row, let layer, !PowerSaving.reducesMotion else { return }
        guard let field else {
            animateDisplacement(
                from: sent ? shift : max(shift, bounds.height * DiguesHistoryMotion.insertionOffsetFactor), sent: sent)
            return
        }
        let bubble = convert(CGRect(origin: row.origin(in: bounds.width), size: row.size), to: nil)
        animateDisplacement(from: bubble.minY - field.minY, sent: true)
        layer.add(
            DiguesHistoryMotion.curve(
                keyPath: "position.x", from: field.minX - bubble.minX, duration: DiguesHistoryMotion.sendDuration,
                timing: DiguesHistoryMotion.sendHorizontal),
            forKey: "arrival")
    }

    private func popReaction(_ chip: CGRect, in row: ChatRowLayout) {
        let origin = row.origin(in: bounds.width)
        let rect = chip.offsetBy(dx: origin.x, dy: origin.y)
        guard let layer, let fill = row.panels.first(where: { $0.rect == chip })?.color else { return }
        let parts = row.parts.filter { chip.contains($0.origin) }
        let image = NSImage(size: chip.size, flipped: true) { bounds in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            fill.setFill()
            NSBezierPath(roundedRect: bounds, xRadius: bounds.midY, yRadius: bounds.midY).fill()
            context.translateBy(x: -chip.minX, y: -chip.minY)
            for part in parts { part.layout.draw(at: part.origin, in: context) }
            return true
        }
        reactionLayer?.removeFromSuperlayer()
        let overlay = CALayer()
        overlay.frame = rect
        overlay.contentsScale = window?.backingScaleFactor ?? 1
        overlay.contents = image.layerContents(forContentsScale: overlay.contentsScale)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock { [weak overlay] in overlay?.removeFromSuperlayer() }
        layer.addSublayer(overlay)
        reactionLayer = overlay
        let pop = CAKeyframeAnimation(keyPath: "transform.scale")
        pop.values = [1, 1.24, 1.0]
        pop.keyTimes = [0, 0.34, 1]
        pop.timingFunctions = [.init(name: .easeOut), .init(name: .easeInEaseOut)]
        pop.duration = 0.32
        overlay.add(pop, forKey: "reactionPop")
        CATransaction.commit()
    }

    /// A tint over the whole row that springs to half opacity and back, marking where a jump landed.
    func flash(_ color: NSColor) {
        guard let layer else { return }
        flashLayer?.removeFromSuperlayer()
        let overlay = CALayer()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock { [weak overlay] in overlay?.removeFromSuperlayer() }
        overlay.opacity = 0
        overlay.frame = layer.bounds
        overlay.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        overlay.backgroundColor = color.cgColor
        layer.addSublayer(overlay)
        flashLayer = overlay
        let reduced = PowerSaving.reducesMotion
        let pulse = reduced ? CABasicAnimation(keyPath: "opacity") : spring("opacity")
        pulse.duration = 0.5
        pulse.fromValue = reduced ? 0.5 : 0
        pulse.toValue = 0.5
        pulse.autoreverses = !reduced
        overlay.add(pulse, forKey: "flash")
        CATransaction.commit()
    }

    isolated deinit {
        resourceTask?.cancel()
        quoteTask?.cancel()
        pictureTask?.cancel()
        inlineTask?.cancel()
        for movie in movies.values { movie.stop() }
    }

}

@MainActor
private final class ChatRowElement: NSAccessibilityElement {
    private nonisolated let frameOnScreen: @MainActor @Sendable () -> CGRect
    private nonisolated let perform: @MainActor @Sendable () -> Bool

    init(view: ChatRowView, box: CGRect, role: NSAccessibility.Role, label: String, action: ChatRowAction, message: ChatMessage) {
        frameOnScreen = { [weak view] in view?.screenFrame(for: box) ?? .zero }
        perform = { [weak view] in
            guard let view, view.row?.entry.messageIds.contains(message.id) == true, let invoke = view.onAction else {
                return false
            }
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

/// A flipped, click-through view that draws part of its row above a subview, such as the time over a sticker.
@MainActor
final class ChatRowOverlay: NSView {
    var drawContent: ((CGContext) -> Void)?
    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { nil }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        drawContent?(context)
    }
}
