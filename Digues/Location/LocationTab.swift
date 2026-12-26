import CoreLocation
import MapKit
import SwiftUI

/// Location tab of the attachment sheet: a map with a centre pin, then "send this place" and "share live" rows.
struct LocationTab: View {
    let accountId: Int
    let chatId: Int
    /// Returns false on failure; the sheet stays open.
    let onSendPlace: (CLLocationCoordinate2D) async -> Bool
    /// Space the sheet's floating header covers at the top of the map.
    let topInset: CGFloat

    @Environment(\.dismiss) private var dismiss
    @Environment(\.diguesTheme) private var theme
    @Environment(\.openURL) private var openURL
    #if DIGUES_LOCATION_SHARING
        @State private var camera = MapCameraPosition.userLocation(fallback: .automatic)
    #else
        @State private var camera = MapCameraPosition.automatic
    #endif
    @State private var center: CLLocationCoordinate2D?
    @State private var isPanning = false
    @State private var current: CLLocation?
    @State private var isDenied = false
    @State private var asksDuration = false
    @State private var isBusy = false
    @State private var failed = false
    @State private var failureDescription = ""
    private let sharing = LocationSharing.shared

    /// The pin left the user's dot: the first row sends the chosen place instead.
    private var picksPlace: Bool {
        guard let center else { return false }
        guard let current else { return true }
        return current.distance(from: CLLocation(latitude: center.latitude, longitude: center.longitude)) > 30
    }

    private var liveUntil: Date? { sharing.until(accountId: accountId, chatId: chatId) }

    var body: some View {
        VStack(spacing: 0) {
            map.frame(height: 280 + topInset)
            rows
        }
        .task { await followUser() }
        .diguesAlert(
            "Share your live location for",
            message: "Chat members see where you are until the time runs out or you stop.",
            isPresented: $asksDuration,
            layout: .vertical
        ) {
            [
                DiguesAlertAction("15 minutes") { startLive(minutes: 15) },
                DiguesAlertAction("1 hour") { startLive(minutes: 60) },
                DiguesAlertAction("8 hours") { startLive(minutes: 480) },
                .cancel(),
            ]
        }
        .alert("Couldn't share location", isPresented: $failed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(verbatim: failureDescription)
        }
    }

    // MARK: - Map

    private var map: some View {
        Map(position: $camera) {
            #if DIGUES_LOCATION_SHARING
                UserAnnotation()
            #endif
        }
        .mapControls {}
        .onMapCameraChange(frequency: .continuous) { context in
            center = context.camera.centerCoordinate
            isPanning = true
        }
        .onMapCameraChange(frequency: .onEnd) { context in
            center = context.camera.centerCoordinate
            isPanning = false
        }
        .overlay { pin.padding(.top, topInset) }
        .overlay(alignment: .top) {
            // Keeps the sheet's title readable over the map.
            LinearGradient(
                colors: [theme.list.blocksBackground, theme.list.blocksBackground.opacity(0)], startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: topInset + 16)
            .allowsHitTesting(false)
        }
        .overlay(alignment: .bottomTrailing) {
            Button {
                #if DIGUES_LOCATION_SHARING
                    withAnimation { camera = .userLocation(fallback: camera) }
                #endif
            } label: {
                Image(systemName: picksPlace ? "location" : "location.fill")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(theme.accent)
                    .frame(width: 44, height: 44)
                    .diguesGlassCircle(interactive: true)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Show My Location")
            .padding(12)
        }
    }

    /// The pin lifts while the map moves and drops when it settles; hidden over the user's own dot.
    private var pin: some View {
        VStack(spacing: 0) {
            Image(systemName: "mappin.circle.fill")
                .font(.system(size: 34))
                .symbolRenderingMode(.palette)
                .foregroundStyle(.white, theme.accentFill)
                .shadow(color: .black.opacity(0.25), radius: 3, y: 2)
            Capsule().fill(theme.accent).frame(width: 3, height: 12)
        }
        .offset(y: isPanning ? -30 : -21)  // The stem's foot marks the centre.
        .opacity(picksPlace || isPanning ? 1 : 0)
        .animation(.spring(duration: 0.25), value: isPanning)
        .animation(.easeOut(duration: 0.15), value: picksPlace)
        .allowsHitTesting(false)
    }

    // MARK: - Rows

    private var rows: some View {
        List {
            Section {
                Button {
                    sendPlace()
                } label: {
                    row(
                        icon: "location.fill", tint: theme.accent,
                        title: picksPlace
                            ? String(localized: "Send Selected Location") : String(localized: "Send My Current Location"),
                        detail: placeDetail)
                }
                .disabled(isBusy || (picksPlace ? center == nil : current == nil))
                if let liveUntil {
                    Button {
                        Task {
                            do {
                                try await sharing.stop(accountId: accountId, chatId: chatId)
                                dismiss()
                            } catch { failureDescription = error.localizedDescription; failed = true }
                        }
                    } label: {
                        row(
                            icon: "location.slash.fill", tint: theme.list.destructive,
                            title: String(localized: "Stop Sharing Live Location"),
                            detail: String(localized: "Until \(liveUntil.formatted(date: .omitted, time: .shortened))"),
                            titleColor: theme.list.destructive)
                    }
                } else {
                    Button {
                        asksDuration = true
                    } label: {
                        row(
                            icon: "location.circle.fill", tint: .green,
                            title: String(localized: "Share My Live Location"),
                            detail: String(localized: "Updated in real time as you move"))
                    }
                    .disabled(isBusy || isDenied)
                }
            }
            .listRowBackground(theme.list.blockCardBackground)
            if isDenied {
                Section {
                    Button("Allow Location Access in Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    }
                } footer: {
                    Text("Digues can still send a place you pick on the map.")
                }
                .listRowBackground(theme.list.blockCardBackground)
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .contentMargins(.bottom, 90, for: .scrollContent)  // Clear of the floating tab bar.
    }

    private var placeDetail: String {
        if picksPlace, let center {
            return center.latitude.formatted(.number.precision(.fractionLength(5))) + ", "
                + center.longitude.formatted(.number.precision(.fractionLength(5)))
        }
        guard let current else {
            return isDenied ? String(localized: "Location access is off") : String(localized: "Locating…")
        }
        let meters = Measurement(value: current.horizontalAccuracy.rounded(), unit: UnitLength.meters)
        return String(localized: "Accurate to \(meters.formatted(.measurement(width: .abbreviated, usage: .road)))")
    }

    private func row(icon: String, tint: Color, title: String, detail: String, titleColor: Color? = nil) -> some View {
        HStack(spacing: 14) {
            Image(systemName: icon)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 40, height: 40)
                .background(tint, in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(DiguesTypography.listRowTitle).foregroundStyle(titleColor ?? theme.accent)
                Text(detail).font(DiguesTypography.contactSubtitle).foregroundStyle(theme.list.secondaryText)
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
    }

    // MARK: - Actions

    /// Follows the GPS while the tab is open; the first request asks for permission.
    private func followUser() async {
        #if DIGUES_LOCATION_SHARING
            do {
                for try await update in CLLocationUpdate.liveUpdates() {
                    isDenied = update.authorizationDenied || update.authorizationDeniedGlobally
                    if let location = update.location { current = location }
                }
            } catch {
                // Updates stopped: the rows keep the last fix, or offer only a picked place.
            }
        #endif
    }

    private func sendPlace() {
        guard let coordinate = picksPlace ? center : current?.coordinate else { return }
        isBusy = true
        Task {
            let sent = await onSendPlace(coordinate)
            isBusy = false
            if sent { dismiss() }
        }
    }

    private func startLive(minutes: Int) {
        isBusy = true
        Task {
            do {
                try await sharing.start(accountId: accountId, chatId: chatId, for: TimeInterval(minutes * 60))
                dismiss()
            } catch {
                failureDescription = error.localizedDescription
                failed = true
            }
            isBusy = false
        }
    }
}
