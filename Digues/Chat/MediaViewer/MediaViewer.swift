import AVFoundation
import Chatmail
import SwiftUI

/// Media gallery: black, horizontal paging with a 20pt gutter, zoom, swipe up or down to dismiss,
/// tap to hide the chrome or, near a side edge, to turn the page. Top: back button and a glass author/date
/// capsule; bottom: caption, video controls, share.
struct MediaViewer: View {
    let messages: [ChatMessage]
    let initialId: Int
    let source: MediaViewerSource?
    /// Set when UIKit presented the viewer; otherwise the SwiftUI presentation is dismissed.
    var onClose: (() -> Void)?

    @Environment(\.dismiss) private var dismiss
    @State private var currentId: Int?
    @State private var showsChrome = true
    @State private var isZoomed = false
    /// Signed distance of the dismiss drag from rest.
    @State private var dragDistance: CGFloat = 0
    @State private var isDismissing = false
    @State private var playbacks = PlaybackCache()
    @State private var bottomSafeArea: CGFloat = 0
    /// The picture flying between the bubble and the viewer; the pager is hidden while it flies.
    @State private var hero: Hero?
    @State private var isOpen: Bool
    /// The running open or close sequence.
    @State private var transition: Task<Void, any Error>?
    @AppStorage(MediaPreferences.tapToShowNextMedia) private var tapToShowNextMedia = true

    private struct Hero {
        /// A new flight gets a new view, so its onAppear starts it even when it replaces one mid-air.
        let id = UUID()
        /// Its bubble stays hidden while the picture flies.
        let message: ChatMessage
        let image: UIImage
        /// Removes the bubble's own drawing flying inside the chat (MediaViewerSource.flyBubble).
        let removeCopy: (() -> Void)?
        let source: CGRect
        var expanded: Bool
        /// The picture over the bubble drawing: faded out at the start of a close, in at the start of an open.
        var showsPicture: Bool
        var offset: CGFloat = 0
    }

    /// GalleryUI's flight between the bubble and the viewer: 0.25 s on its ease-out curve.
    private static let heroCurve = Animation.timingCurve(0.38, 0.7, 0.125, 1, duration: 0.25)

    private let gutter: CGFloat = 20

    init(messages: [ChatMessage], initialId: Int, source: MediaViewerSource? = nil, onClose: (() -> Void)? = nil) {
        self.messages = messages
        self.initialId = initialId
        self.source = source
        self.onClose = onClose
        _currentId = State(initialValue: initialId)
        _isOpen = State(initialValue: source == nil)
    }

    private var current: ChatMessage? { messages.first { $0.id == currentId } }
    // The background is gone after 80pt of drag, the chrome after 50pt.
    private var backgroundAlpha: Double { isDismissing || !isOpen ? 0 : 1 - min(1, abs(dragDistance) / 80) }
    private var chromeAlpha: Double { showsChrome && !isDismissing && isOpen ? 1 - min(1, abs(dragDistance) / 50) : 0 }

    var body: some View {
        GeometryReader { geometry in
            // The first pass can be zero-sized; a pager built then keeps an offset for 20pt pages.
            if geometry.size.width > 0 { pager(geometry.size).opacity(hero == nil && !isDismissing ? 1 : 0) }
        }
        .ignoresSafeArea()
        .overlay { heroLayer }
        .background(Color.black.opacity(backgroundAlpha).ignoresSafeArea())
        .overlay { chrome.opacity(chromeAlpha) }
        .onGeometryChange(for: CGFloat.self) {
            $0.safeAreaInsets.bottom
        } action: {
            bottomSafeArea = $0
        }
        .environment(\.colorScheme, .dark)  // the gallery always uses the dark theme
        // The chat shows the status bar, so a close brings it back at once instead of on its last frame.
        .statusBarHidden(!showsChrome && !isDismissing)
        .presentationBackground(.clear)
        .onAppear {
            playCurrent()
            open()
        }
        .onChange(of: currentId) { playCurrent() }
        // A neighbour can finish downloading while the viewer is open.
        .onChange(of: neighbourhood.map(\.file)) { playbacks.keep(neighbourhood) }
        .onDisappear {
            transition?.cancel()
            endHero()
            playbacks.pauseAll()
        }
    }

    private func pager(_ size: CGSize) -> some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                LazyHStack(spacing: 0) {
                    ForEach(messages) { message in
                        page(message, proxy: proxy)
                            .frame(width: size.width, height: size.height)
                            .padding(.horizontal, gutter / 2)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging)
            .scrollPosition(id: $currentId)
            .scrollIndicators(.hidden)
            .scrollDisabled(isZoomed || dragDistance != 0)
            .frame(width: size.width + gutter)
            .offset(x: -gutter / 2)
            // The binding alone does not move a lazy pager that has not laid out the item yet.
            .onAppear { DispatchQueue.main.async { proxy.scrollTo(initialId) } }
        }
    }

    private func page(_ message: ChatMessage, proxy: ScrollViewProxy) -> some View {
        MediaPage(
            message: message, playback: playbacks.players[message.id],
            turnsPages: tapToShowNextMedia && messages.count > 1,
            onTap: { step in
                // At either end of the gallery an edge tap is an ordinary one.
                if step != 0, let index = messages.firstIndex(where: { $0.id == message.id }),
                    messages.indices.contains(index + step)
                {
                    let next = messages[index + step].id
                    currentId = next
                    proxy.scrollTo(next, anchor: .center)
                } else {
                    withAnimation(showsChrome ? .easeInOut(duration: 0.1) : .easeInOut(duration: 0.15)) { showsChrome.toggle() }
                }
            },
            onZoomChange: { isZoomed = $0 },
            onDrag: { distance, animated in
                if animated { withAnimation(.spring(duration: 0.3)) { dragDistance = distance } } else { dragDistance = distance }
            },
            onDismiss: close)
    }

    /// The current page, plus one on each side when media preloads: the only videos that keep a player.
    private var neighbourhood: [ChatMessage] {
        guard let index = messages.firstIndex(where: { $0.id == currentId }) else { return [] }
        let reach = PowerSaving.shared.allows(.preloadMedia) ? 1 : 0
        return Array(messages[max(0, index - reach)..<min(messages.count, index + reach + 1)])
    }

    private func playCurrent() {
        playbacks.pauseAll()
        guard let current else { return }
        playbacks.keep(neighbourhood)
        if PowerSaving.shared.allows(.autoplayVideos) { playbacks.players[current.id]?.play() }
    }

    private func heroImage(_ message: ChatMessage) -> UIImage? {
        message.file.flatMap { BubbleImageCache.cached($0)?.image }
    }

    /// Grows the bubble's picture to the fitted rect, fading the black in under it.
    private func open() {
        guard !isOpen else { return }
        guard let message = messages.first(where: { $0.id == initialId }), let source,
            let rect = source.frame(message), let image = heroImage(message)
        else {
            withAnimation(.linear(duration: 0.2)) { isOpen = true }
            return
        }
        let removeCopy = source.flyBubble(message, expandedRect(image, offset: 0), false)
        source.setHidden(message, true)
        hero = Hero(
            message: message, image: image, removeCopy: removeCopy, source: rect, expanded: false, showsPicture: false)
        // The hero's onAppear starts the flight; a timer, not a completion, ends it (completions can be dropped).
        transition = Task {
            try await pause(Self.heroDuration)
            endHero()
        }
    }

    /// Sleeps, and throws when the sequence was cancelled meanwhile.
    private func pause(_ duration: Duration) async throws {
        try await Task.sleep(for: duration)
        try Task.checkCancellation()
    }

    private func endHero() {
        if let hero {
            source?.setHidden(hero.message, false)
            hero.removeCopy?()
        }
        hero = nil
    }

    /// The picture fitted to the screen, where the pager shows it; window coordinates.
    private func expandedRect(_ image: UIImage, offset: CGFloat) -> CGRect {
        AVMakeRect(aspectRatio: image.size, insideRect: UIApplication.shared.activeWindow?.bounds ?? .zero)
            .offsetBy(dx: 0, dy: offset)
    }

    private func finish() {
        if let onClose { onClose() } else { dismiss() }
    }

    /// The flight's 0.25 s plus margin: handing over at exactly 0.25 s cut its last frames short (a jump at the end).
    private static let heroDuration = Duration.milliseconds(320)

    /// Starts the flight in the same frame the hero first shows, like GalleryUI; waiting a pass for it first
    /// froze the picture for a few frames on a device.
    private func fly() {
        guard let hero else { return }
        if hero.expanded {
            withAnimation(Self.heroCurve) {
                self.hero?.expanded = false
                self.hero?.offset = 0
                dragDistance = 0
            }
            // Like GalleryUI, the picture gives way to the bubble's drawing within 0.08 s, so the flight lands on the
            // bubble itself, under the composer.
            withAnimation(.linear(duration: 0.08)) { self.hero?.showsPicture = false }
        } else {
            withAnimation(Self.heroCurve) { self.hero?.expanded = true }
            withAnimation(.linear(duration: 0.1)) { self.hero?.showsPicture = true }
            // The black and the chrome fade in faster than the picture grows.
            withAnimation(.linear(duration: 0.15)) { isOpen = true }
        }
    }

    /// Shrinks the current picture back into its bubble when it is on screen; otherwise the old fade.
    private func close() {
        guard !isDismissing else { return }
        transition?.cancel()  // closing mid-open
        endHero()
        playbacks.pauseAll()
        if let current, let source, let rect = source.frame(current), let image = heroImage(current) {
            // The picture swaps for the hero at once; only the black and the chrome fade (0.1 s).
            let removeCopy = source.flyBubble(current, expandedRect(image, offset: dragDistance), true)
            source.setHidden(current, true)
            hero = Hero(
                message: current, image: image, removeCopy: removeCopy, source: rect, expanded: true, showsPicture: true,
                offset: dragDistance)
            withAnimation(.linear(duration: 0.1)) { isDismissing = true }
            transition = Task {
                try await pause(Self.heroDuration)
                endHero()  // the bubble comes back as its copy goes, in one frame
                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) { finish() }
            }
            return
        }
        withAnimation(.linear(duration: 0.25)) { isDismissing = true }
        transition = Task {
            try await pause(.milliseconds(250))
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) { finish() }
        }
    }

    @ViewBuilder private var heroLayer: some View {
        if let hero {
            GeometryReader { geometry in
                let bounds = CGRect(origin: .zero, size: geometry.size)
                let global = geometry.frame(in: .global)
                let source = hero.source.offsetBy(dx: -global.minX, dy: -global.minY)
                let fitted = AVMakeRect(aspectRatio: hero.image.size, insideRect: bounds).offsetBy(dx: 0, dy: hero.offset)
                let rect = hero.expanded ? fitted : source
                Image(uiImage: hero.image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: rect.width, height: rect.height)
                    .clipShape(RoundedRectangle(cornerRadius: hero.expanded ? 0 : 15, style: .continuous))
                    .opacity(hero.showsPicture || hero.removeCopy == nil ? 1 : 0)
                    .position(x: rect.midX, y: rect.midY)
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .id(hero.id)
            .onAppear(perform: fly)
        }
    }

    // MARK: - Chrome

    private var chrome: some View {
        VStack(spacing: 0) {
            topBar
            Spacer(minLength: 0)
            bottomBar
        }
        .background {
            LinearGradient(colors: [.black.opacity(0.5), .clear], startPoint: .top, endPoint: .bottom)
                .frame(height: 140)
                .frame(maxHeight: .infinity, alignment: .top)
                .ignoresSafeArea()
                .allowsHitTesting(false)
        }
        .allowsHitTesting(showsChrome && !isDismissing)
    }

    private var topBar: some View {
        ZStack {
            if let current { titleCapsule(current) }
            HStack {
                Button(action: close) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .diguesGlassCircle(.panel, interactive: true)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Back")
                Spacer()
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
    }

    /// Gallery title: author 17pt semibold, date 12pt at 50% white, in a 44pt capsule at least 150pt wide.
    private func titleCapsule(_ message: ChatMessage) -> some View {
        VStack(spacing: 2) {
            Text(message.overrideSenderName ?? message.sender.displayName)
                .font(DiguesFont(size: 17, weight: .semibold, scalesWithDynamicType: false))
                .foregroundStyle(.white)
            Text(MediaViewerFormat.date(Date(timeIntervalSince1970: TimeInterval(message.timestamp))))
                .font(DiguesFont(size: 12, scalesWithDynamicType: false))
                .foregroundStyle(.white.opacity(0.5))
        }
        .lineLimit(1)
        .frame(minWidth: 150)
        .padding(.horizontal, 14)
        .frame(height: 44)
        .diguesGlassPill(.panel)
        .padding(.horizontal, 60)  // keeps clear of the back button
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    /// Footer button insets: 8pt sides on home-indicator iPhones, 26pt otherwise.
    private var footerSideInset: CGFloat { bottomSafeArea > 32 ? 8 : 26 }

    @ViewBuilder private var bottomBar: some View {
        if let current {
            let playback = playbacks.players[current.id]
            let side = footerSideInset
            VStack(spacing: 12) {
                if !current.text.isEmpty {
                    ScrollView {
                        Text(current.text)
                            .font(DiguesTypography.listRowTitle)
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .frame(maxHeight: 140)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 16)
                }
                if let playback { VideoScrubber(playback: playback).padding(.horizontal, side) }
                ZStack {
                    if let playback { playPauseButton(playback) }
                    HStack {
                        if let file = current.file {
                            ShareLink(item: URL(fileURLWithPath: file)) { circleIcon("square.and.arrow.up") }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Share")
                        }
                        Spacer()
                    }
                }
                .padding(.horizontal, side)
            }
            .padding(.bottom, 8)
            .background(alignment: .top) { footerEdge(hasCaption: !current.text.isEmpty) }
        }
    }

    /// Footer edge effect: black 0.65 from 70pt above the footer, a 120pt fade then solid to the
    /// bottom; the view sits at alpha 1 with a caption and 0.5 without.
    private func footerEdge(hasCaption: Bool) -> some View {
        VStack(spacing: 0) {
            DiguesEdgeGradient.gradient(.black, solidAt: .bottom).frame(height: 120)
            Color.black
        }
        .opacity(0.65 * (hasCaption ? 1 : 0.5))
        .padding(.top, -70)
        .ignoresSafeArea(edges: .bottom)
        .allowsHitTesting(false)
    }

    private func playPauseButton(_ playback: VideoPlayback) -> some View {
        // playbackControlButton: a bare 44pt icon button, no glass.
        Button {
            playback.toggle()
        } label: {
            Image(systemName: playback.isPlaying ? "pause.fill" : "play.fill")
                .font(.system(size: 24))
                .foregroundStyle(.white)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
                .contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(playback.isPlaying ? "Pause" : "Play")
    }

    private func circleIcon(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 19, weight: .medium))
            .foregroundStyle(.white)
            .frame(width: 44, height: 44)
            .diguesGlassCircle(.panel, interactive: true)
    }
}

private struct MediaPage: View {
    let message: ChatMessage
    let playback: VideoPlayback?
    let turnsPages: Bool
    let onTap: (Int) -> Void
    let onZoomChange: (Bool) -> Void
    let onDrag: (CGFloat, Bool) -> Void
    let onDismiss: () -> Void
    @State private var image: UIImage?
    @State private var isUndecodable = false

    private var isVideo: Bool { message.viewType == "Video" }

    /// The decoded picture, or until it is ready the bubble's cached one, so a page turned by a tap isn't blank.
    private var picture: UIImage? {
        image ?? (isVideo || isUndecodable ? nil : message.file.flatMap { BubbleImageCache.cached($0)?.image })
    }

    var body: some View {
        Group {
            if let playback {
                zoomable(
                    .player(playback.player),
                    size: CGSize(width: message.dimensionsWidth, height: message.dimensionsHeight))
            } else if let picture {
                zoomable(.image(picture), size: picture.size)
            } else if message.file == nil || isUndecodable {
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: 36))
                    .foregroundStyle(.white.opacity(0.5))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityLabel(isVideo ? "Video unavailable" : "Photo unavailable")
            } else if isVideo {
                Color.clear  // off to the side: its player comes when the page gets near
            } else {
                ProgressView().tint(.white).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task(id: message.file) {
            guard !isVideo, let file = message.file else {
                image = nil
                isUndecodable = false
                return
            }
            let decoded = await Task.detached(priority: .userInitiated) { UIImage.gallery(contentsOfFile: file) }.value
            guard !Task.isCancelled else { return }
            image = decoded
            isUndecodable = decoded == nil
        }
    }

    private func zoomable(_ content: ZoomableMediaView.Content, size: CGSize) -> some View {
        ZoomableMediaView(
            content: content, naturalSize: size, onTap: onTap, turnsPages: turnsPages, onZoomChange: onZoomChange,
            onDrag: onDrag, onDismiss: onDismiss
        )
        .accessibilityLabel(isVideo ? "Video" : "Photo")
    }
}

/// Players for the videos near the current page, by message id.
@MainActor @Observable
final class PlaybackCache {
    private(set) var players: [Int: VideoPlayback] = [:]

    /// Creates the missing players for `messages` and releases every other one.
    func keep(_ messages: [ChatMessage]) {
        var kept: [Int: VideoPlayback] = [:]
        for message in messages where message.viewType == "Video" {
            guard let file = message.file else { continue }
            kept[message.id] =
                players[message.id]
                ?? VideoPlayback(url: URL(fileURLWithPath: file), durationMs: message.duration)
        }
        guard Set(kept.keys) != Set(players.keys) else { return }
        for (id, playback) in players where kept[id] == nil { playback.pause() }
        players = kept
    }

    func pauseAll() { for player in players.values { player.pause() } }
}

enum MediaViewerFormat {
    /// Gallery date: "today at 14:05", "yesterday at 9:30", otherwise the short date.
    static func date(_ date: Date, now: Date = .now, calendar: Calendar = .current, locale: Locale = .current) -> String {
        let time = date.formatted(
            Date.FormatStyle(
                date: .omitted, time: .shortened, locale: locale, calendar: calendar,
                timeZone: calendar.timeZone))
        if calendar.isDate(date, inSameDayAs: now) { return String(localized: "today at \(time)") }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) {
            return String(localized: "yesterday at \(time)")
        }
        return date.formatted(
            Date.FormatStyle(
                date: .numeric, time: .omitted, locale: locale, calendar: calendar,
                timeZone: calendar.timeZone))
    }
}
