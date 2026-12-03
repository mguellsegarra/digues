import Chatmail
import MapKit
import SwiftUI

/// What the map opens on: one message (a place, or a live session), or nil for everyone live in the chat.
struct LocationMapFocus: Identifiable {
    let message: ChatMessage?
    var id: Int { message?.id ?? 0 }
}

/// Full map: a place with "Open in Maps", or the chat's live locations with their tracks and who is sharing.
struct LocationMapScreen: View {
    let locations: ChatLocations
    let focus: LocationMapFocus
    /// For names and avatars of the people on the map.
    let messages: [ChatMessage]

    @Environment(\.dismiss) private var dismiss
    @Environment(\.diguesTheme) private var theme
    @State private var camera = MapCameraPosition.automatic
    @State private var stopFailed = false
    @State private var failureDescription = ""
    private let sharing = LocationSharing.shared

    private var place: Location? {
        guard let message = focus.message, !message.isLiveLocationStart else { return nil }
        return locations.places[message.id]
    }

    private var isSharingHere: Bool { sharing.until(accountId: locations.accountId, chatId: locations.chatId) != nil }

    /// Everyone live, plus the focused session's sender even once it ended (its last point).
    private var people: [Location] {
        var points = locations.live(sharing: isSharingHere)
        if let message = focus.message, message.isLiveLocationStart,
            !points.contains(where: { $0.contactId == message.fromId }),
            let last = locations.latest(contactId: message.fromId, since: message.timestamp - 60)
        {
            points.append(last)
        }
        return points
    }

    var body: some View {
        NavigationStack {
            map
                .ignoresSafeArea(edges: .bottom)
                .safeAreaInset(edge: .bottom, spacing: 0) { panel }
                .navigationTitle(place == nil ? "Live Location" : "Location")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Close", systemImage: "xmark") { dismiss() }
                    }
                }
        }
        .onAppear(perform: frame)
        .alert("Couldn't share location", isPresented: $stopFailed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(verbatim: failureDescription)
        }
    }

    private var map: some View {
        Map(position: $camera) {
            UserAnnotation()
            if let place {
                Marker("", coordinate: place.coordinate).tint(.red)
            }
            ForEach(people) { point in
                let track = locations.track(contactId: point.contactId, since: sessionStart(of: point.contactId))
                if track.count > 1 {
                    MapPolyline(coordinates: track.map(\.coordinate))
                        .stroke(theme.accent.opacity(0.7), style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
                }
                Annotation(name(of: point.contactId), coordinate: point.coordinate) {
                    avatar(point.contactId, size: 40)
                        .padding(3)
                        .background(Circle().fill(.white))
                        .shadow(color: .black.opacity(0.25), radius: 3, y: 1)
                }
            }
        }
        .mapControls {
            MapUserLocationButton()
            MapCompass()
        }
    }

    @ViewBuilder private var panel: some View {
        VStack(spacing: 0) {
            if let place {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Location").font(DiguesTypography.listRowTitle)
                        Text(Self.coordinates(place.coordinate))
                            .font(DiguesTypography.contactSubtitle)
                            .foregroundStyle(theme.list.secondaryText)
                    }
                    Spacer()
                    Button("Open in Maps", systemImage: "arrow.triangle.turn.up.right.diamond.fill") { openInMaps(place) }
                        .buttonStyle(.borderedProminent)
                        .tint(theme.accent)
                }
                .padding(16)
            } else {
                ForEach(people) { point in
                    Button {
                        withAnimation {
                            camera = .region(
                                MKCoordinateRegion(center: point.coordinate, latitudinalMeters: 800, longitudinalMeters: 800))
                        }
                    } label: {
                        personRow(point)
                    }
                    .buttonStyle(.plain)
                }
                if people.isEmpty {
                    Text("Nobody is sharing a live location right now.")
                        .font(DiguesTypography.contactSubtitle)
                        .foregroundStyle(theme.list.secondaryText)
                        .padding(16)
                }
                if isSharingHere {
                    Button(role: .destructive) {
                        Task {
                            do { try await sharing.stop(accountId: locations.accountId, chatId: locations.chatId) } catch {
                                failureDescription = error.localizedDescription; stopFailed = true
                            }
                        }
                    } label: {
                        Text("Stop Sharing Location").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                    .padding(16)
                }
            }
        }
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity)
        .background(theme.list.blocksBackground)
    }

    private func personRow(_ point: Location) -> some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            HStack(spacing: 12) {
                avatar(point.contactId, size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(name(of: point.contactId)).font(DiguesTypography.listRowTitle)
                    Text(Self.updated(point, now: context.date))
                        .font(DiguesTypography.contactSubtitle)
                        .foregroundStyle(theme.list.secondaryText)
                }
                .lineLimit(1)
                Spacer(minLength: 0)
                if point.contactId == 1, let until = sharing.until(accountId: locations.accountId, chatId: locations.chatId) {
                    Text("Until \(until.formatted(date: .omitted, time: .shortened))")
                        .font(DiguesTypography.contactSubtitle)
                        .foregroundStyle(theme.list.secondaryText)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
    }

    // MARK: - People

    private func sender(_ contactId: Int) -> ContactInfo? {
        messages.last { $0.fromId == contactId }?.sender
    }

    private func name(of contactId: Int) -> String {
        contactId == 1 ? String(localized: "You") : sender(contactId)?.displayName ?? String(localized: "Unknown")
    }

    private func avatar(_ contactId: Int, size: CGFloat) -> some View {
        let contact = sender(contactId)
        return AvatarView(
            id: contactId, name: contact?.displayName ?? name(of: contactId), coreColor: contact?.color,
            image: contact?.profileImage.flatMap { UIImage.downsampled(contentsOfFile: $0, maxPixelSize: 120) },
            size: size)
    }

    /// The focused session's start for its sender, else the last day the store holds.
    private func sessionStart(of contactId: Int) -> Int64 {
        if let message = focus.message, message.isLiveLocationStart, message.fromId == contactId { return message.timestamp - 60 }
        return messages.last { $0.isLiveLocationStart && $0.fromId == contactId }.map { $0.timestamp - 60 } ?? 0
    }

    // MARK: - Actions

    /// Fits the place, or every live point and track, with at least a few streets around them.
    private func frame() {
        var points = place.map { [$0] } ?? []
        if points.isEmpty {
            points = people.flatMap { locations.track(contactId: $0.contactId, since: sessionStart(of: $0.contactId)) + [$0] }
        }
        guard let first = points.first else { return }
        var (minLat, maxLat, minLon, maxLon) = (first.latitude, first.latitude, first.longitude, first.longitude)
        for point in points {
            minLat = min(minLat, point.latitude)
            maxLat = max(maxLat, point.latitude)
            minLon = min(minLon, point.longitude)
            maxLon = max(maxLon, point.longitude)
        }
        let center = CLLocationCoordinate2D(latitude: (minLat + maxLat) / 2, longitude: (minLon + maxLon) / 2)
        let span = MKCoordinateSpan(
            latitudeDelta: max(0.008, (maxLat - minLat) * 1.6), longitudeDelta: max(0.008, (maxLon - minLon) * 1.6))
        camera = .region(MKCoordinateRegion(center: center, span: span))
    }

    private func openInMaps(_ place: Location) {
        let item = MKMapItem(location: CLLocation(latitude: place.latitude, longitude: place.longitude), address: nil)
        item.openInMaps()
    }

    static func coordinates(_ coordinate: CLLocationCoordinate2D) -> String {
        coordinate.latitude.formatted(.number.precision(.fractionLength(5))) + ", "
            + coordinate.longitude.formatted(.number.precision(.fractionLength(5)))
    }

    static func updated(_ point: Location, now: Date) -> String {
        let seen = Date(timeIntervalSince1970: Double(point.timestamp))
        return now.timeIntervalSince(seen) < 60
            ? String(localized: "Updated just now")
            : String(localized: "Updated \(seen.formatted(.relative(presentation: .named, unitsStyle: .wide)))")
    }
}

/// Docked under the chat header while someone streams here; tap opens the map, the cross stops this device's share.
struct LiveLocationBar: View {
    let locations: ChatLocations
    let onTap: () -> Void
    @Environment(\.diguesTheme) private var theme
    @State private var stopFailed = false
    @State private var failureDescription = ""
    private let sharing = LocationSharing.shared

    var body: some View {
        let until = sharing.until(accountId: locations.accountId, chatId: locations.chatId)
        let others = locations.live(sharing: false).count
        HStack(spacing: 10) {
            Button(action: onTap) {
                HStack(spacing: 10) {
                    Image(systemName: "location.circle.fill")
                        .font(.system(size: 22))
                        .foregroundStyle(theme.accent)
                        .symbolEffect(.pulse, options: .repeating)
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Live Location").font(.system(size: 15, weight: .semibold)).foregroundStyle(theme.accent)
                        TimelineView(.periodic(from: .now, by: 30)) { context in
                            Text(Self.summary(until: until, others: others, now: context.date))
                                .font(.system(size: 13))
                                .foregroundStyle(.primary)
                        }
                    }
                    .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if until != nil {
                Button {
                    Task {
                        do { try await sharing.stop(accountId: locations.accountId, chatId: locations.chatId) } catch {
                            failureDescription = error.localizedDescription; stopFailed = true
                        }
                    }
                } label: {
                    Image(systemName: "xmark").font(.system(size: 15, weight: .medium)).frame(width: 36, height: 40)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .accessibilityLabel("Stop Sharing Location")
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, until == nil ? 16 : 6)
        .frame(height: 44)
        .diguesGlassPill(.panel, interactive: true)
        .alert("Couldn't share location", isPresented: $stopFailed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(verbatim: failureDescription)
        }
    }

    static func summary(until: Date?, others: Int, now: Date) -> String {
        guard let until else {
            return others == 1 ? String(localized: "1 person sharing") : String(localized: "\(others) people sharing")
        }
        let minutes = max(1, Int((until.timeIntervalSince(now) / 60).rounded(.up)))
        let left =
            minutes >= 60
            ? String(localized: "\(Int((Double(minutes) / 60).rounded(.up))) h left")
            : String(localized: "\(minutes) min left")
        return String(localized: "You are sharing · \(left)")
    }
}

extension Location {
    var coordinate: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: latitude, longitude: longitude) }
}
