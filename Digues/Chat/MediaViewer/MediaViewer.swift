import Chatmail
import AVFoundation
import SwiftUI

/// Media gallery: black, horizontal paging with a 20pt gutter, zoom, swipe up or down to dismiss,
/// tap to hide the chrome. Top: back button and a glass author/date capsule; bottom: caption, video controls, share.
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

    private struct Hero {
        let image: UIImage
        let source: CGRect
        var expanded: Bool
        var offset: CGFloat = 0
    }

    /// GalleryUI's transition spring (0.45 s, damping 180: no overshoot).
    private static let heroSpring = Animation.spring(duration: 0.45, bounce: 0)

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
            if geometry.size.width > 0 { pager(geometry.size).opacity(hero == nil ? 1 : 0) }
        }
        .ignoresSafeArea()
        .overlay { heroLayer }
        .background(Color.black.opacity(backgroundAlpha).ignoresSafeArea())
        .animation(.linear(duration: 0.2), value: isDismissing)
        .overlay { chrome.opacity(chromeAlpha) }
        .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.bottom } action: { bottomSafeArea = $0 }
        .environment(\.colorScheme, .dark) // the gallery always uses the dark theme
        .statusBarHidden(!showsChrome || isDismissing)
        .presentationBackground(.clear)
        .onAppear {
            playCurrent()
            open()
        }
        .onChange(of: currentId) { playCurrent() }
        .onDisappear { playbacks.pauseAll() }
    }

    private func pager(_ size: CGSize) -> some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                LazyHStack(spacing: 0) {
                    ForEach(messages) { message in
                        page(message)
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

    @ViewBuilder private func page(_ message: ChatMessage) -> some View {
        MediaPage(message: message, playback: playbacks.playback(for: message),
                  onTap: {
                      withAnimation(showsChrome ? .easeInOut(duration: 0.1) : .easeInOut(duration: 0.15)) { showsChrome.toggle() }
                  },
                  onZoomChange: { isZoomed = $0 },
                  onDrag: { distance, animated in
                      if animated { withAnimation(.spring(duration: 0.3)) { dragDistance = distance } } else { dragDistance = distance }
                  },
                  onDismiss: close)
    }

    private func playCurrent() {
        playbacks.pauseAll()
        if let current, let playback = playbacks.playback(for: current) { playback.play() } // videos autoplay
    }

    private func heroImage(_ message: ChatMessage) -> UIImage? {
        message.file.flatMap { BubbleImageCache.cached($0)?.image }
    }

    /// Grows the bubble's picture to the fitted rect, fading the black in under it.
    private func open() {
        guard !isOpen else { return }
        guard let message = messages.first(where: { $0.id == initialId }), let source,
              let rect = source.frame(message), let image = heroImage(message) else {
            withAnimation(.linear(duration: 0.2)) { isOpen = true }
            return
        }
        source.setHidden(message, true)
        hero = Hero(image: image, source: rect, expanded: false)
        // Insert first, animate on the next pass; a timer, not a completion, ends it (completions can be dropped).
        Task {
            try? await Task.sleep(for: .milliseconds(16)) // one frame at the start state
            withAnimation(Self.heroSpring) {
                hero?.expanded = true
                isOpen = true
            }
            try? await Task.sleep(for: Self.heroDuration)
            hero = nil
            source.setHidden(message, false)
        }
    }

    private func finish() {
        if let onClose { onClose() } else { dismiss() }
    }

    private static let heroDuration = Duration.milliseconds(450)

    /// Shrinks the current picture back into its bubble when it is on screen; otherwise the old fade.
    private func close() {
        if let current, let source, let rect = source.frame(current), let image = heroImage(current) {
            isDismissing = true
            playbacks.pauseAll()
            source.setHidden(current, true)
            hero = Hero(image: image, source: rect, expanded: true, offset: dragDistance)
            Task {
                try? await Task.sleep(for: .milliseconds(16)) // one frame at the start state
                withAnimation(Self.heroSpring) {
                    hero?.expanded = false
                    hero?.offset = 0
                    dragDistance = 0
                }
                try? await Task.sleep(for: Self.heroDuration)
                source.setHidden(current, false)
                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) { finish() }
            }
            return
        }
        isDismissing = true
        playbacks.pauseAll()
        Task {
            try? await Task.sleep(for: .milliseconds(250))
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
                    .position(x: rect.midX, y: rect.midY)
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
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
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.white)
            Text(MediaViewerFormat.date(Date(timeIntervalSince1970: TimeInterval(message.timestamp))))
                .font(.system(size: 12))
                .foregroundStyle(.white.opacity(0.5))
        }
        .lineLimit(1)
        .frame(minWidth: 150)
        .padding(.horizontal, 14)
        .frame(height: 44)
        .diguesGlassPill(.panel)
        .padding(.horizontal, 60) // keeps clear of the back button
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    /// Footer button insets: 8pt sides on home-indicator iPhones, 26pt otherwise.
    private var footerSideInset: CGFloat { bottomSafeArea > 32 ? 8 : 26 }

    @ViewBuilder private var bottomBar: some View {
        if let current {
            let playback = playbacks.playback(for: current)
            let side = footerSideInset
            VStack(spacing: 12) {
                if !current.text.isEmpty {
                    ScrollView {
                        Text(current.text)
                            .font(.system(size: 17))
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
        Button { playback.toggle() } label: {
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
    let onTap: () -> Void
    let onZoomChange: (Bool) -> Void
    let onDrag: (CGFloat, Bool) -> Void
    let onDismiss: () -> Void
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let playback {
                zoomable(.player(playback.player),
                         size: CGSize(width: message.dimensionsWidth, height: message.dimensionsHeight))
            } else if let image {
                zoomable(.image(image), size: image.size)
            } else {
                ProgressView().tint(.white).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task(id: message.id) {
            guard playback == nil, let file = message.file else { return }
            image = await Task.detached(priority: .userInitiated) { UIImage.gallery(contentsOfFile: file) }.value
        }
    }

    private func zoomable(_ content: ZoomableMediaView.Content, size: CGSize) -> some View {
        ZoomableMediaView(content: content, naturalSize: size, onTap: onTap, onZoomChange: onZoomChange,
                          onDrag: onDrag, onDismiss: onDismiss)
            .accessibilityLabel(message.viewType == "Video" ? "Video" : "Photo")
    }
}

/// Players for the viewer's videos, created when a page first needs one.
@MainActor
private final class PlaybackCache {
    private var players: [Int: VideoPlayback] = [:]

    func playback(for message: ChatMessage) -> VideoPlayback? {
        guard message.viewType == "Video", let file = message.file else { return nil }
        if let existing = players[message.id] { return existing }
        let playback = VideoPlayback(url: URL(fileURLWithPath: file), durationMs: message.duration)
        players[message.id] = playback
        return playback
    }

    func pauseAll() { players.values.forEach { $0.pause() } }
}

enum MediaViewerFormat {
    /// Gallery date: "today at 14:05", "yesterday at 9:30", otherwise the short date.
    static func date(_ date: Date, now: Date = .now, calendar: Calendar = .current, locale: Locale = .current) -> String {
        let time = date.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: locale, calendar: calendar,
                                                   timeZone: calendar.timeZone))
        if calendar.isDate(date, inSameDayAs: now) { return "today at \(time)" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) {
            return "yesterday at \(time)"
        }
        return date.formatted(Date.FormatStyle(date: .numeric, time: .omitted, locale: locale, calendar: calendar,
                                               timeZone: calendar.timeZone))
    }
}
