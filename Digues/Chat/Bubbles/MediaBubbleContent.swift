import Chatmail
import SwiftUI

/// A photo, GIF or video inside its bubble: optional header above, caption/footer below.
struct MediaBubbleContent<Header: View, Footer: View>: View {
    let message: ChatMessage
    let maxWidth: CGFloat
    let clip: MediaClipShape
    let showsHeader: Bool
    let showsFooter: Bool
    let status: MessageDeliveryStatus?
    /// An album tile's frame from the mosaic, instead of the picture's own size.
    var tileSize: CGSize?
    /// Album tiles leave the date pill to the last one.
    var showsTimestamp = true
    @ViewBuilder let header: Header
    @ViewBuilder let footer: Footer

    @State private var entry: BubbleImageCache.Entry?
    /// Every frame of a GIF, keyed by file so a reused cell never paints an earlier GIF over another picture.
    @State private var animated: (file: String, image: UIImage)?
    /// File whose still arrived asynchronously after the first frame, to crossfade it in over 0.15 s.
    @State private var asyncLoadedFile: String?
    @Environment(\.diguesTheme) private var theme
    @Environment(\.hairline) private var hairline
    @Environment(\.chatActions) private var actions
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(
        message: ChatMessage, maxWidth: CGFloat, clip: MediaClipShape, showsHeader: Bool, showsFooter: Bool,
        status: MessageDeliveryStatus?, tileSize: CGSize? = nil, showsTimestamp: Bool = true,
        @ViewBuilder header: () -> Header, @ViewBuilder footer: () -> Footer
    ) {
        self.message = message
        self.tileSize = tileSize
        self.showsTimestamp = showsTimestamp
        self.maxWidth = maxWidth
        self.clip = clip
        self.showsHeader = showsHeader
        self.showsFooter = showsFooter
        self.status = status
        self.header = header()
        self.footer = footer()
        _entry = State(initialValue: message.file.flatMap(BubbleImageCache.cached))
    }

    private var playsGifs: Bool { PowerSaving.shared.allows(.autoplayGifs) }
    private var isVideo: Bool { message.viewType == "Video" }
    private var concealment: MediaConcealment { message.mediaConcealment }
    private var isSpoilerRevealed: Bool {
        concealment == .spoiler && actions.mediaSpoilers.isRevealed(accountId: actions.accountId, messageId: message.id)
    }
    private var isViewOnceViewed: Bool {
        concealment == .viewOnce && actions.mediaSpoilers.isViewed(accountId: actions.accountId, messageId: message.id)
    }
    private var isCovered: Bool {
        switch concealment {
        case .none: false
        case .spoiler: !isSpoilerRevealed
        case .viewOnce: true
        }
    }
    private var picture: BubbleImageCache.Entry? { BubbleImageCache.entry(entry, for: message.file) }
    private var needsDownload: Bool { message.file == nil || ["Available", "Failure"].contains(message.downloadState ?? "Done") }

    /// Returns the decoded GIF only when it belongs to the currently displayed GIF message.
    static func animatedImage(
        for state: (file: String, image: UIImage)?, file: String?, viewType: String
    ) -> UIImage? {
        guard viewType == "Gif", let file, let state, state.file == file else { return nil }
        return state.image
    }

    private var size: CGSize {
        if let tileSize { return tileSize }
        var dims = CGSize(width: message.dimensionsWidth, height: message.dimensionsHeight)
        if dims.width <= 0 || dims.height <= 0, let image = picture?.image { dims = image.size }
        if dims.width <= 0 || dims.height <= 0, let file = message.file {
            if isVideo, let videoSize = BubbleImageCache.cachedVideoSize(file) {
                dims = videoSize
            } else if !isVideo, let pixels = BubbleImageCache.pixelSize(file) {
                dims = pixels
            }
        }
        return MediaSizing.size(for: dims, isVideo: isVideo, maxWidth: maxWidth)
    }

    var body: some View {
        let size = size
        VStack(alignment: .leading, spacing: 0) {
            if showsHeader {
                header
                    .padding(.horizontal, DiguesMetrics.Bubble.textHorizontalInset - DiguesMetrics.Bubble.mediaInset)
            }
            media(size)
            if showsFooter {
                footer
                    .padding(.horizontal, DiguesMetrics.Bubble.textHorizontalInset - DiguesMetrics.Bubble.mediaInset)
                    // Media keeps its 2pt bottom inset, then the caption its own 6pt + hairline (8.33pt in all).
                    .padding(.top, DiguesMetrics.Bubble.textTopInset + hairline)
                    .padding(.bottom, DiguesMetrics.Bubble.textBottomInset - hairline - DiguesMetrics.Bubble.mediaInset)
            }
        }
        .frame(width: size.width)
        .task(id: [message.file, String(playsGifs), String(isSpoilerRevealed)]) {
            guard let file = message.file else {
                animated = nil
                return
            }
            if animated?.file != file { animated = nil }
            if entry?.file != file {
                if let warm = BubbleImageCache.cached(file) {
                    asyncLoadedFile = nil
                    entry = warm
                } else {
                    let loaded = await BubbleImageCache.load(file, isVideo: isVideo)
                    guard !Task.isCancelled else { return }  // a cancelled load belongs to an earlier file
                    if loaded != nil, !reduceMotion, PowerSaving.shared.allows(.interfaceEffects) {
                        asyncLoadedFile = file
                    } else {
                        asyncLoadedFile = nil
                    }
                    entry = loaded
                }
            }
            guard message.viewType == "Gif", playsGifs, !isCovered else { return }
            let frames = await Task.detached(priority: .userInitiated) {
                UIImage.gallery(contentsOfFile: file, maxFrameSide: 640)
            }.value
            if !Task.isCancelled, let frames, frames.images != nil { animated = (file, frames) }
        }
    }

    private func media(_ size: CGSize) -> some View {
        // On the tail side the picture runs on under the clip's flare, into the bubble tail.
        let drawnWidth = size.width + (clip.tail == nil ? 0 : MediaClipShape.flareWidth)
        let covered = isCovered
        let viewed = isViewOnceViewed
        return ZStack {
            theme.bubbles.mediaOverlayPillBackground.opacity(0.4)
            if !covered, let image = picture?.image {
                FadingStillImage(image: image, fadeIn: asyncLoadedFile == message.file)
                    .frame(width: drawnWidth, height: size.height)
                    .clipped()
                    .id(message.file)
            }
            if !covered, playsGifs,
                let gif = Self.animatedImage(for: animated, file: message.file, viewType: message.viewType)
            {
                AnimatedImageView(image: gif).frame(width: drawnWidth, height: size.height)
            }
            if concealment.isHidden {
                MediaSpoilerCover(
                    file: message.file, isVideo: isVideo, concealment: concealment,
                    isRevealed: isSpoilerRevealed, isViewed: viewed, needsDownload: needsDownload
                )
                .frame(width: drawnWidth, height: size.height)
                .clipped()
                .id(message.id)
            }
        }
        .frame(width: drawnWidth, height: size.height)
        .frame(width: size.width, alignment: clip.tail == .leading ? .trailing : .leading)
        .clipShape(clip)
        .overlay {
            if needsDownload {
                overlayButton(message.downloadState == "InProgress" ? nil : "arrow.down")
            } else if !covered, isVideo || (message.viewType == "Gif" && !playsGifs) {
                overlayButton("play.fill")
            }
        }
        .overlay(alignment: .topLeading) {
            if isVideo, let badge = videoBadge {
                Text(badge)
                    .font(DiguesTypography.bubbleTimestamp())
                    .monospacedDigit()
                    .foregroundStyle(theme.bubbles.mediaOverlayPillText)
                    .padding(.horizontal, DiguesMetrics.Bubble.mediaOverlayPillHorizontalInset)
                    .frame(height: DiguesMetrics.Bubble.mediaOverlayPillHeight)
                    .background(Capsule().fill(theme.bubbles.mediaOverlayPillBackground))
                    .padding(DiguesMetrics.Bubble.mediaOverlayPillInset)
                    // Fixed-height pill over the media, like MediaTimestampPill.
                    .dynamicTypeSize(.large)
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if !showsFooter && showsTimestamp {
                MediaTimestampPill(
                    date: message.date, isEdited: message.isEdited ?? false, status: status,
                    isSaved: actions.saveLink(message)?.savedMessageId != nil
                )
                .padding(DiguesMetrics.Bubble.mediaOverlayPillInset)
            }
        }
        .contentShape(clip)
        .onTapGesture {
            actions.lastBubbleActionAt = CACurrentMediaTime()
            if needsDownload {
                actions.download(message)
            } else if concealment == .spoiler && !isSpoilerRevealed {
                DiguesHaptics.impact(.soft)
                actions.mediaSpoilers.reveal(accountId: actions.accountId, messageId: message.id)
            } else if concealment == .viewOnce {
                guard !viewed else { return }
                actions.revealSpoiler(message)
            } else {
                actions.openMedia(message)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(isVideo ? "Video" : message.viewType == "Gif" ? "GIF" : "Photo")
        .accessibilityValue(
            concealment == .viewOnce
                ? (viewed ? String(localized: "Viewed") : String(localized: "View Once"))
                : (concealment == .spoiler && !isSpoilerRevealed ? String(localized: "Spoiler") : "")
        )
        .accessibilityAddTraits(viewed ? [] : .isButton)
        .accessibilityAction(named: covered && !viewed ? String(localized: "Reveal Spoiler") : "") {
            guard covered && !viewed else { return }
            if concealment == .spoiler {
                DiguesHaptics.impact(.soft)
                actions.mediaSpoilers.reveal(accountId: actions.accountId, messageId: message.id)
            } else {
                actions.revealSpoiler(message)
            }
        }
    }

    /// 50pt translucent media control (download arrow, play glyph, or a spinner while fetching).
    private func overlayButton(_ symbol: String?) -> some View {
        Circle()
            .fill(Color.black.opacity(0.5))
            .frame(width: 50, height: 50)
            .overlay {
                if let symbol {
                    Image(systemName: symbol)
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(.white)
                        .offset(x: symbol == "play.fill" ? 2 : 0)
                } else {
                    LoadingRing()
                }
            }
    }

    /// Duration, and the size while the video still has to be downloaded (the media download badge).
    private var videoBadge: String? {
        let seconds = message.duration.flatMap { $0 > 0 ? $0 / 1000 : nil } ?? picture?.durationSeconds
        let parts = [
            seconds.map(BubbleFormat.duration(seconds:)), needsDownload ? BubbleFormat.fileSize(message.fileBytes) : nil,
        ]
        let text = parts.compactMap { $0 }.joined(separator: " · ")
        return text.isEmpty ? nil : text
    }
}

/// Draws a still image immediately when warm, or fades only its opacity in over 0.15 s when decoded asynchronously.
private struct FadingStillImage: View {
    let image: UIImage
    let fadeIn: Bool
    @State private var visible: Bool

    init(image: UIImage, fadeIn: Bool) {
        self.image = image
        self.fadeIn = fadeIn
        _visible = State(initialValue: !fadeIn)
    }

    var body: some View {
        Image(uiImage: image)
            .resizable()
            .scaledToFill()
            .opacity(visible ? 1 : 0)
            .onAppear {
                guard fadeIn, !visible else { return }
                withAnimation(.easeInOut(duration: 0.15)) { visible = true }
            }
    }
}

/// SwiftUI's Image shows only the first frame of an animated UIImage; UIImageView plays it.
struct AnimatedImageView: UIViewRepresentable {
    let image: UIImage
    var contentMode: UIView.ContentMode = .scaleAspectFill

    func makeUIView(context: Context) -> UIImageView {
        let view = UIImageView()
        view.contentMode = contentMode
        view.clipsToBounds = true
        view.accessibilityIgnoresInvertColors = true
        view.setContentHuggingPriority(.defaultLow, for: .horizontal)
        view.setContentHuggingPriority(.defaultLow, for: .vertical)
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        return view
    }

    func updateUIView(_ view: UIImageView, context: Context) {
        if view.contentMode != contentMode { view.contentMode = contentMode }
        if view.image !== image { view.image = image }
    }
}

/// Bubbleless sticker with a floating timestamp pill; animated GIF, WebP and Lottie stickers play.
struct StickerContent: View {
    let message: ChatMessage
    let status: MessageDeliveryStatus?
    var showsTimestamp = true
    @Environment(\.chatActions) private var actions
    @Environment(RowEntrance.self) private var entrance: RowEntrance?
    @State private var entry: BubbleImageCache.Entry?
    @State private var animated: (file: String, image: UIImage)?
    private var animates: Bool { PowerSaving.shared.allows(.stickerAnimations) }

    init(message: ChatMessage, status: MessageDeliveryStatus?, showsTimestamp: Bool = true) {
        self.message = message
        self.status = status
        self.showsTimestamp = showsTimestamp
        _entry = State(initialValue: message.file.flatMap(BubbleImageCache.cached))
    }

    var body: some View {
        let picture = BubbleImageCache.entry(entry, for: message.file)
        let dims: CGSize = {
            if message.dimensionsWidth > 0, message.dimensionsHeight > 0 {
                return CGSize(width: message.dimensionsWidth, height: message.dimensionsHeight)
            }
            if !message.isLottieSticker, let file = message.file, let pixels = BubbleImageCache.pixelSize(file) {
                return pixels
            }
            return picture?.image.size ?? .zero
        }()
        let size = MediaSizing.stickerSize(for: dims)
        Group {
            if message.isLottieSticker, let file = message.file {
                LottieStickerView(path: file)
            } else if animates, entrance?.metaHidden != true, let animated, animated.file == message.file {
                AnimatedImageView(image: animated.image, contentMode: .scaleAspectFit)
            } else if let image = picture?.image {
                Image(uiImage: image).resizable().scaledToFit()
            } else {
                Color.clear
            }
        }
        .frame(width: size.width, height: size.height)
        .overlay(alignment: .bottomTrailing) {
            if showsTimestamp {
                MediaTimestampPill(
                    date: message.date, isEdited: message.isEdited ?? false, status: status,
                    isSaved: actions.saveLink(message)?.savedMessageId != nil, isBlurred: true
                )
                .opacity(entrance?.metaHidden == true ? 0 : 1)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            actions.lastBubbleActionAt = CACurrentMediaTime()
            actions.addSticker(message)
        }
        .task(id: [message.file, String(animates)]) {
            guard let file = message.file, !message.isLottieSticker else { return }
            if entry?.file != file {
                let loaded = await BubbleImageCache.load(file, isVideo: false)
                guard !Task.isCancelled else { return }
                entry = loaded
            }
            guard animates else { return }
            // Two points per side keep the frames small; the sticker is at most 184pt.
            let frames = await Task.detached(priority: .userInitiated) { () -> UIImage? in
                guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: file) as CFURL, nil),
                    CGImageSourceGetCount(source) > 1
                else { return nil }
                return UIImage.gallery(contentsOfFile: file, maxFrameSide: Int(MediaSizing.stickerMaxSide) * 2)
            }.value
            if !Task.isCancelled, let frames, frames.images != nil { animated = (file, frames) }
        }
        .accessibilityLabel("Sticker")
        .accessibilityAddTraits(.isButton)
    }
}

/// Media corners plus the tail corner: on the tail side the
/// bottom corner is square and flares out under the bubble tail, following it 1pt inside the bubble's own curve.
struct MediaClipShape: Shape {
    var radii: RectangleCornerRadii
    /// Side whose bottom corner meets the bubble tail; nil when the bubble draws no tail there.
    var tail: HorizontalEdge?

    /// How far past the media edge the picture is drawn for the flare.
    static let flareWidth: CGFloat = 4

    func path(in rect: CGRect) -> Path {
        var r = radii
        let tailRadius = tail == .trailing ? r.bottomTrailing : tail == .leading ? r.bottomLeading : 0
        if tail == .trailing { r.bottomTrailing = 0 }
        if tail == .leading { r.bottomLeading = 0 }
        let body = UnevenRoundedRectangle(cornerRadii: r, style: .circular).path(in: rect)
        guard let tail else { return body }
        let mirror = tail == .leading ? rect.midX : nil
        let flared = body.union(Self.flare(edgeX: rect.maxX, bottom: rect.maxY, mirrorAround: mirror))
        return flared.subtracting(Self.notch(edgeX: rect.maxX, bottom: rect.maxY, radius: tailRadius, mirrorAround: mirror))
    }

    /// Trailing flare: straight media edge down to 7.5pt above the bottom, then the arc of the tail's inset top
    /// ellipse (centre 12.5pt out, radii 12.5 x 11.5) out to where it meets the bottom edge, about 3pt past the media.
    static func flare(edgeX m: CGFloat, bottom b: CGFloat, mirrorAround midX: CGFloat? = nil) -> Path {
        let rx: CGFloat = 12.5, ry: CGFloat = 11.5, rise: CGFloat = 7.5
        let tipAngle = Angle.radians(.pi - asin(rise / ry))
        var path = Path()
        path.move(to: CGPoint(x: m - 1, y: b - rise))
        path.addLine(to: CGPoint(x: m, y: b - rise))
        path.addArc(
            center: .zero, radius: 1, startAngle: .degrees(180), endAngle: tipAngle, clockwise: true,
            transform: CGAffineTransform(translationX: m + rx, y: b - rise).scaledBy(x: rx, y: ry))
        path.addLine(to: CGPoint(x: m - 1, y: b))
        path.closeSubpath()
        guard let midX else { return path }
        return path.applying(CGAffineTransform(translationX: 2 * midX, y: 0).scaledBy(x: -1, y: 1))
    }

    /// Cut-out under the tail where the bubble's lower curve meets the bottom corner arc, 1pt inside the bubble path.
    static func notch(edgeX m: CGFloat, bottom b: CGFloat, radius r: CGFloat, mirrorAround midX: CGFloat? = nil) -> Path {
        guard r > 0 else { return Path() }
        let p0 = CGPoint(x: m - 7, y: b - 7.5), p1 = CGPoint(x: m - 7, y: b), p2 = CGPoint(x: m + 5.5, y: b)
        let center = CGPoint(x: m - r, y: b - r)
        let t = BubbleShape.cornerCrossing(p0: p0, p1: p1, p2: p2, center: center, radius: r)
        guard t > 0 else { return Path() }
        let join = BubbleShape.quad(p0, p1, p2, t)
        var path = Path()
        path.move(to: p2)
        path.addQuadCurve(to: join, control: CGPoint(x: p1.x + (p2.x - p1.x) * t, y: p1.y + (p2.y - p1.y) * t))
        path.addArc(
            center: center, radius: r, startAngle: .radians(atan2(join.y - center.y, join.x - center.x)),
            endAngle: .degrees(90), clockwise: false)
        path.closeSubpath()
        guard let midX else { return path }
        return path.applying(CGAffineTransform(translationX: 2 * midX, y: 0).scaledBy(x: -1, y: 1))
    }
}

/// A white arc turning inside the media control while the file downloads (core reports no progress to fill it).
private struct LoadingRing: View {
    @State private var turning = false

    var body: some View {
        Circle()
            .trim(from: 0, to: 0.25)
            .stroke(.white, style: StrokeStyle(lineWidth: 2, lineCap: .round))
            .padding(4)
            .rotationEffect(.degrees(turning ? 360 : 0))
            .animation(.linear(duration: 1).repeatForever(autoreverses: false), value: turning)
            .onAppear { turning = true }
    }
}
