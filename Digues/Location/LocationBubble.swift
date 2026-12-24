import Chatmail
import MapKit
import SwiftUI

/// A place or a live location inside a bubble: a map picture of fixed size, so the row never changes height
/// when the picture or a new point arrives.
struct LocationBubbleContent<Header: View, Footer: View>: View {
    let message: ChatMessage
    let width: CGFloat
    let clip: MediaClipShape
    let showsHeader: Bool
    let showsFooter: Bool
    let status: MessageDeliveryStatus?
    var showsTimestamp = true
    @ViewBuilder let header: Header
    @ViewBuilder let footer: Footer

    @Environment(\.diguesTheme) private var theme
    @Environment(\.hairline) private var hairline
    @Environment(\.chatActions) private var actions

    static var mapHeight: CGFloat { 150 }

    private var locations: ChatLocations? { actions.locations }
    private var isLive: Bool { message.isLiveLocationStart }
    /// Live points count from a minute before the opening message, for clocks a little apart.
    private var latest: Location? { locations?.latest(contactId: message.fromId, since: message.timestamp - 60) }
    private var coordinate: CLLocationCoordinate2D? {
        locations?.point(for: message)?.coordinate
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if showsHeader {
                header.padding(.horizontal, DiguesMetrics.Bubble.textHorizontalInset - DiguesMetrics.Bubble.mediaInset)
            }
            map
            if isLive {
                LiveLocationStatus(message: message, latest: latest)
                    .padding(.horizontal, DiguesMetrics.Bubble.textHorizontalInset - DiguesMetrics.Bubble.mediaInset)
                    .padding(.top, 8)
            }
            if showsFooter {
                footer
                    .padding(.horizontal, DiguesMetrics.Bubble.textHorizontalInset - DiguesMetrics.Bubble.mediaInset)
                    .padding(.top, isLive ? 0 : DiguesMetrics.Bubble.textTopInset + hairline)
                    .padding(.bottom, DiguesMetrics.Bubble.textBottomInset - hairline - DiguesMetrics.Bubble.mediaInset)
            }
        }
        .frame(width: width)
        .task(id: message.id) {
            if !isLive { await locations?.loadPlace(of: message) }
        }
    }

    private var map: some View {
        let drawnWidth = width + (clip.tail == nil ? 0 : MediaClipShape.flareWidth)
        let size = CGSize(width: drawnWidth, height: Self.mapHeight)
        return MapSnapshotView(coordinate: coordinate, size: size, isDark: theme.isDark)
            .overlay { if coordinate != nil { marker } }
            .frame(width: size.width, height: size.height)
            .frame(width: width, alignment: clip.tail == .leading ? .trailing : .leading)
            .clipShape(clip)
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
            .onTapGesture { actions.openLocation(message) }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(isLive ? "Live Location" : "Location")
            .accessibilityAddTraits(.isButton)
    }

    /// The sender's avatar for a live location, a pin for a place; both mark the picture's centre.
    @ViewBuilder private var marker: some View {
        if isLive {
            AvatarView(
                id: message.sender.id, name: message.overrideSenderName ?? message.sender.displayName,
                coreColor: message.sender.color,
                image: message.sender.profileImage.flatMap { UIImage.downsampled(contentsOfFile: $0, maxPixelSize: 120) },
                size: 36
            )
            .padding(3)
            .background(Circle().fill(.white))
            .shadow(color: .black.opacity(0.25), radius: 3, y: 1)
        } else {
            Image(systemName: "mappin.circle.fill")
                .font(.system(size: 30))
                .symbolRenderingMode(.palette)
                .foregroundStyle(.white, .red)
                .shadow(color: .black.opacity(0.25), radius: 3, y: 1)
        }
    }
}

/// "Live Location" with how fresh the last point is, and the time left on the sender's own session.
private struct LiveLocationStatus: View {
    let message: ChatMessage
    let latest: Location?
    @Environment(\.diguesTheme) private var theme
    @Environment(\.chatActions) private var actions

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            let now = context.date
            let state = LiveLocationState(message: message, latest: latest, actions: actions, now: now)
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Live Location").font(DiguesTypography.callBubbleTitle)
                    Text(state.detail)
                        .font(DiguesTypography.callBubbleSubtitle)
                        .foregroundStyle(
                            message.isOutgoing ? theme.bubbles.outgoingSecondaryText : theme.bubbles.incomingSecondaryText)
                }
                .lineLimit(1)
                Spacer(minLength: 0)
                if let remaining = state.remaining {
                    RemainingRing(fraction: remaining.fraction, label: remaining.label, isOutgoing: message.isOutgoing)
                }
            }
            .foregroundStyle(message.isOutgoing ? theme.bubbles.outgoingText : theme.bubbles.incomingText)
        }
    }
}

/// Small ring that empties as a session runs out, with the minutes or hours left inside.
private struct RemainingRing: View {
    let fraction: Double
    let label: String
    let isOutgoing: Bool
    @Environment(\.diguesTheme) private var theme

    var body: some View {
        let tint = isOutgoing ? theme.bubbles.outgoingAccentText : theme.bubbles.incomingAccentText
        ZStack {
            Circle().stroke(tint.opacity(0.2), lineWidth: 2)
            Circle().trim(from: 0, to: fraction).stroke(tint, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Text(label).font(DiguesSystemFont.font(size: 11, weight: .semibold, monospacedDigit: true)).foregroundStyle(tint)
        }
        .frame(width: 30, height: 30)
    }
}

/// What a live location bubble says at `now`.
struct LiveLocationState {
    /// nil once the session is over.
    var remaining: (fraction: Double, label: String)?
    var detail: String
    var isLive: Bool

    @MainActor
    init(message: ChatMessage, latest: Location?, actions: ChatActions, now: Date) {
        let newest = actions.isLatestLiveStart(message)
        let start = Date(timeIntervalSince1970: Double(message.timestamp))
        if message.isOutgoing {
            let until =
                newest ? LocationSharing.shared.until(accountId: actions.accountId, chatId: message.chatId, now: now) : nil
            isLive = until != nil
            remaining = until.map { until in
                let total = max(1, until.timeIntervalSince(start))
                let left = until.timeIntervalSince(now)
                let label = left >= 3600 ? "\(Int((left / 3600).rounded(.up)))h" : "\(Int((left / 60).rounded(.up)))"
                return (min(1, max(0, left / total)), label)
            }
        } else {
            let last = latest.map { Date(timeIntervalSince1970: Double($0.timestamp)) } ?? start
            isLive = newest && now.timeIntervalSince(last) < ChatLocations.staleAfter
            remaining = nil
        }
        if !isLive {
            detail = String(localized: "Ended")
        } else if let latest {
            let seen = Date(timeIntervalSince1970: Double(latest.timestamp))
            detail =
                now.timeIntervalSince(seen) < 60
                ? String(localized: "Updated just now")
                : String(localized: "Updated \(seen.formatted(.relative(presentation: .named, unitsStyle: .wide)))")
        } else {
            detail = String(localized: "Waiting for location…")
        }
    }
}

/// A still map picture centred on `coordinate`; a neutral fill while it renders or without a place.
struct MapSnapshotView: View {
    let coordinate: CLLocationCoordinate2D?
    let size: CGSize
    let isDark: Bool
    @State private var image: UIImage?
    @Environment(\.displayScale) private var scale

    private var key: String? {
        coordinate.map { MapSnapshots.key($0, size: size, isDark: isDark) }
    }

    var body: some View {
        // The cached picture is read synchronously so a warm row shows it in its first frame.
        let shown = image ?? key.flatMap(MapSnapshots.cached)
        ZStack {
            Color(white: isDark ? 0.2 : 0.88)
            if let shown {
                Image(uiImage: shown).resizable().scaledToFill()
            }
        }
        .frame(width: size.width, height: size.height)
        .clipped()
        .task(id: key) {
            guard let coordinate, let key else { return }
            if let cached = MapSnapshots.cached(key) { image = cached; return }
            let loaded = await MapSnapshots.render(coordinate, size: size, scale: scale, isDark: isDark, key: key)
            if !Task.isCancelled { image = loaded }
        }
    }
}

@MainActor
enum MapSnapshots {
    private static let cache = NSCache<NSString, UIImage>()

    /// About 10 m of rounding, so a live point that barely moved reuses its picture.
    static func key(_ coordinate: CLLocationCoordinate2D, size: CGSize, isDark: Bool) -> String {
        let lat = (coordinate.latitude * 10_000).rounded() / 10_000
        let lon = (coordinate.longitude * 10_000).rounded() / 10_000
        return "\(lat),\(lon),\(Int(size.width))x\(Int(size.height)),\(isDark)"
    }

    static func cached(_ key: String) -> UIImage? { cache.object(forKey: key as NSString) }

    static func render(
        _ coordinate: CLLocationCoordinate2D, size: CGSize, scale: CGFloat, isDark: Bool, key: String
    ) async -> UIImage? {
        let options = MKMapSnapshotter.Options()
        options.region = MKCoordinateRegion(center: coordinate, latitudinalMeters: 600, longitudinalMeters: 600)
        options.size = size
        options.scale = scale
        options.traitCollection = UITraitCollection(userInterfaceStyle: isDark ? .dark : .light)
        options.pointOfInterestFilter = .excludingAll
        // A failed render leaves the neutral fill; the next appearance tries again.
        guard let snapshot = try? await MKMapSnapshotter(options: options).start() else { return nil }
        cache.setObject(snapshot.image, forKey: key as NSString)
        return snapshot.image
    }
}
