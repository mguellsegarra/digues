import AppKit
import Chatmail
import MapKit

@MainActor
final class ChatLocationMapController: NSViewController, MKMapViewDelegate {
    private let locations: ChatLocations
    private let focus: ChatMessage
    private let store: ChatStore
    private let map = MKMapView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let detail = NSTextField(labelWithString: "")
    private let people = NSPopUpButton()
    private lazy var stop = chatButton(
        "location.slash", String(localized: "Stop Sharing Live Location"), target: self, action: #selector(stopSharing))
    private var stopping: Task<Void, Never>?
    private lazy var open = NSButton(title: String(localized: "Open in Maps"), target: self, action: #selector(openMaps))
    private lazy var retry = NSButton(title: String(localized: "Retry"), target: self, action: #selector(loadPoints))
    private var loop: ObservationLoop?
    private var read: Task<Void, Never>?
    private var clock: Task<Void, Never>?
    private var didFrame = false
    private var finishedReadingPlace = false
    private var markers: [Int: MKPointAnnotation] = [:]
    private var tracks: [Int: (points: [Location], line: MKPolyline)] = [:]

    init(locations: ChatLocations, focus: ChatMessage, store: ChatStore) {
        self.locations = locations
        self.focus = focus
        self.store = store
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { nil }

    override func loadView() {
        let root = SheetBackgroundView(frame: NSRect(x: 0, y: 0, width: 580, height: 420))
        map.delegate = self
        map.showsZoomControls = true
        map.showsCompass = true
        titleLabel.font = MacTypography.header
        titleLabel.stringValue = focus.isLiveLocationStart ? String(localized: "Live Location") : String(localized: "Location")
        detail.font = MacTypography.chatListDate
        detail.textColor = .secondaryLabelColor
        detail.lineBreakMode = .byTruncatingTail
        let labels = NSStackView(views: [titleLabel, detail])
        labels.orientation = .vertical
        labels.alignment = .leading
        labels.spacing = 2
        let close = NSButton(title: String(localized: "Close"), target: self, action: #selector(closeSheet))
        close.keyEquivalent = "\u{1b}"
        people.target = self
        people.action = #selector(selectPerson)
        people.setAccessibilityLabel(String(localized: "Live Location"))
        let footer = NSStackView(views: [labels, people, retry, open, stop, close])
        footer.spacing = 8
        footer.setHuggingPriority(.defaultLow, for: .horizontal)
        labels.setContentHuggingPriority(.defaultLow, for: .horizontal)
        for child in [map, footer] {
            child.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(child)
        }
        NSLayoutConstraint.activate([
            map.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            map.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            map.topAnchor.constraint(equalTo: root.topAnchor),
            map.bottomAnchor.constraint(equalTo: footer.topAnchor, constant: -12),
            footer.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 16),
            footer.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -16),
            footer.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -12),
        ])
        view = root
        root.layoutSubtreeIfNeeded()
        loop = ObservationLoop { [weak self] in self?.refresh() }
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        loadPoints()
        if focus.isLiveLocationStart {
            clock = Task { [weak self] in
                while !Task.isCancelled {
                    do { try await Task.sleep(for: .seconds(30)) } catch { return }
                    self?.refresh()
                }
            }
        }
    }

    override func viewWillDisappear() {
        super.viewWillDisappear()
        read?.cancel()
        clock?.cancel()
    }

    @objc private func loadPoints() {
        locations.reload()
        guard !focus.isLiveLocationStart else { return }
        read?.cancel()
        finishedReadingPlace = false
        refresh()
        read = Task { [weak self] in
            guard let self else { return }
            await locations.loadPlace(of: focus)
            guard !Task.isCancelled else { return }
            finishedReadingPlace = true
            refresh()
        }
    }

    private func refresh() {
        let place = focus.isLiveLocationStart ? nil : locations.places[focus.id]
        let sharing = LocationSharing.shared.until(accountId: locations.accountId, chatId: locations.chatId) != nil
        let points = locations.people(focusing: focus, sharing: sharing)
        let contacts = Set(points.map(\.contactId))
        let visible = place == nil ? contacts : contacts.union([0])
        for (id, marker) in markers where !visible.contains(id) {
            map.removeAnnotation(marker)
            markers[id] = nil
        }
        for (id, track) in tracks where !contacts.contains(id) {
            map.removeOverlay(track.line)
            tracks[id] = nil
        }
        if let place { pin(place, id: 0, title: String(localized: "Location")) }
        let selection = people.selectedItem?.tag
        people.removeAllItems()
        for point in points {
            let id = point.contactId
            let name = id == 1 ? String(localized: "You") : store.messages.last { $0.fromId == id }?.sender.displayName
            let label = name ?? String(localized: "Unknown")
            pin(point, id: id, title: label)
            let item = NSMenuItem(title: label, action: nil, keyEquivalent: "")
            item.tag = id
            people.menu?.addItem(item)
            let since = ChatLocations.sessionStart(of: id, focusing: focus, messages: store.messages)
            let path = locations.track(contactId: id, since: since)
            if tracks[id]?.points != path {
                if let old = tracks.removeValue(forKey: id) { map.removeOverlay(old.line) }
                if path.count > 1 {
                    let line = MKPolyline(coordinates: path.map(\.coordinate), count: path.count)
                    tracks[id] = (path, line)
                    map.addOverlay(line)
                }
            }
        }
        people.selectItem(withTag: selection ?? focus.fromId)
        people.isHidden = !focus.isLiveLocationStart || points.isEmpty
        stop.isHidden = !focus.isLiveLocationStart || !sharing
        open.isHidden = place == nil
        retry.isHidden = !finishedReadingPlace || place != nil
        if let place {
            detail.stringValue = place.formattedCoordinates
        } else if focus.isLiveLocationStart {
            detail.stringValue = points.isEmpty ? String(localized: "Nobody is sharing a live location right now.") : ""
        } else {
            detail.stringValue =
                finishedReadingPlace ? String(localized: "Location unavailable") : String(localized: "Waiting for location…")
        }
        detail.isHidden = detail.stringValue.isEmpty
        guard !didFrame else { return }
        if let place {
            center(on: place.coordinate)
        } else if focus.isLiveLocationStart, !points.isEmpty {
            var rect = tracks.values.reduce(MKMapRect.null) { $0.union($1.line.boundingMapRect) }
            for point in points {
                let p = MKMapPoint(point.coordinate)
                let span = MKMapPointsPerMeterAtLatitude(point.latitude) * 400
                rect = rect.union(MKMapRect(x: p.x - span, y: p.y - span, width: 2 * span, height: 2 * span))
            }
            map.setVisibleMapRect(rect, edgePadding: NSEdgeInsets(top: 32, left: 32, bottom: 32, right: 32), animated: false)
        } else {
            return
        }
        didFrame = true
    }

    private func pin(_ point: Location, id: Int, title: String) {
        let pin = markers[id] ?? MKPointAnnotation()
        pin.coordinate = point.coordinate
        pin.title = title
        pin.subtitle = point.formattedCoordinates
        if markers[id] == nil { markers[id] = pin; map.addAnnotation(pin) }
    }

    func mapView(_ mapView: MKMapView, rendererFor overlay: any MKOverlay) -> MKOverlayRenderer {
        guard let line = overlay as? MKPolyline else { return MKOverlayRenderer(overlay: overlay) }
        let renderer = MKPolylineRenderer(polyline: line)
        renderer.strokeColor = .controlAccentColor
        renderer.lineWidth = 4
        return renderer
    }

    private func center(on point: CLLocationCoordinate2D) {
        map.setRegion(MKCoordinateRegion(center: point, latitudinalMeters: 800, longitudinalMeters: 800), animated: false)
    }

    @objc private func selectPerson() {
        if let id = people.selectedItem?.tag, let marker = markers[id] { center(on: marker.coordinate) }
    }

    @objc private func openMaps() {
        guard let place = locations.places[focus.id] else { return }
        MKMapItem(location: CLLocation(latitude: place.latitude, longitude: place.longitude), address: nil).openInMaps()
    }

    @objc private func stopSharing() {
        guard stopping == nil else { return }
        stop.isEnabled = false
        stopping = Task { [weak self] in
            guard let self else { return }
            defer { stop.isEnabled = true; stopping = nil }
            do {
                try await LocationSharing.shared.stop(accountId: locations.accountId, chatId: locations.chatId)
            } catch {
                if let window = view.window { _ = await NSAlert(error: error).beginSheetModal(for: window) }
            }
        }
    }

    @objc private func closeSheet() { presentingViewController?.dismiss(self) }

    isolated deinit { loop?.cancel(); read?.cancel(); clock?.cancel() }
}
