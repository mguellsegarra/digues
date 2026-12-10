import AppKit
import Chatmail
import MapKit

@MainActor
final class ChatLocationCard: NSView {
    struct Style {
        let rect: CGRect
        let ink: NSColor
        let secondary: NSColor
        let dark: Bool
    }

    static let height: CGFloat = 172
    private static let mapHeight: CGFloat = 126
    private static let cache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 96
        return cache
    }()

    private let picture = NSImageView()
    private let marker = NSImageView()
    private let title = NSTextField(labelWithString: "")
    private let detail = NSTextField(labelWithString: "")
    private var loop: ObservationLoop?
    private var read: Task<Void, Never>?
    private var renderer: MKMapSnapshotter?
    private var imageKey: String?
    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        picture.wantsLayer = true
        picture.layer?.cornerRadius = 8
        picture.layer?.masksToBounds = true
        picture.imageScaling = .scaleAxesIndependently
        title.font = MacTypography.header
        detail.font = MacTypography.chatListDate
        for label in [title, detail] { label.lineBreakMode = .byTruncatingTail }
        for child in [picture, marker, title, detail] { addSubview(child) }
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { nil }

    // The row owns selection, contextual menus and the accessible map action.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func show(_ message: ChatMessage, locations: ChatLocations, style: Style) {
        title.stringValue = message.isLiveLocationStart ? String(localized: "Live Location") : String(localized: "Location")
        title.textColor = style.ink
        detail.textColor = style.secondary
        picture.layer?.backgroundColor = NSColor(white: style.dark ? 0.19 : 0.91, alpha: 1).cgColor
        loop?.cancel()
        loop = ObservationLoop { [weak self] in
            guard let self else { return }
            let point = locations.point(for: message)
            detail.stringValue = point?.formattedCoordinates ?? String(localized: "Waiting for location…")
            toolTip = detail.stringValue
            showMap(point, width: style.rect.width, dark: style.dark)
        }
        read?.cancel()
        if !message.isLiveLocationStart, locations.places[message.id] == nil {
            read = Task { [weak self] in
                await locations.loadPlace(of: message)
                if !Task.isCancelled, locations.places[message.id] == nil {
                    self?.detail.stringValue = String(localized: "Location unavailable")
                    self?.toolTip = self?.detail.stringValue
                }
            }
        }
    }

    private func showMap(_ point: Location?, width: CGFloat, dark: Bool) {
        let key = point.map {
            let lat = ($0.latitude * 10_000).rounded()
            let lon = ($0.longitude * 10_000).rounded()
            return "\(lat),\(lon),\(width),\(dark)"
        }
        let symbol = point == nil ? "map" : "mappin.circle.fill"
        let config = NSImage.SymbolConfiguration(pointSize: 28, weight: .semibold)
            .applying(.init(paletteColors: point == nil ? [.secondaryLabelColor] : [.white, .systemRed]))
        marker.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(config)
        guard imageKey != key else { return }
        renderer?.cancel()
        renderer = nil
        imageKey = key
        picture.image = key.flatMap { Self.cache.object(forKey: $0 as NSString) }
        guard let point, let key, picture.image == nil else { return }
        let options = MKMapSnapshotter.Options()
        options.size = CGSize(width: width, height: Self.mapHeight)
        options.region = MKCoordinateRegion(center: point.coordinate, latitudinalMeters: 600, longitudinalMeters: 600)
        options.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let map = MKStandardMapConfiguration()
        map.pointOfInterestFilter = .excludingAll
        options.preferredConfiguration = map
        let renderer = MKMapSnapshotter(options: options)
        self.renderer = renderer
        renderer.start { [weak self, weak renderer] snapshot, _ in
            guard let self, self.renderer === renderer, imageKey == key else { return }
            self.renderer = nil
            guard let image = snapshot?.image else { imageKey = nil; return }
            Self.cache.setObject(image, forKey: key as NSString)
            picture.image = image
        }
    }

    override func layout() {
        super.layout()
        picture.frame = CGRect(x: 0, y: 0, width: bounds.width, height: Self.mapHeight)
        marker.frame = CGRect(x: bounds.midX - 18, y: picture.frame.midY - 18, width: 36, height: 36)
        title.frame = CGRect(x: 0, y: Self.mapHeight + 6, width: bounds.width, height: 19)
        detail.frame = CGRect(x: 0, y: title.frame.maxY + 2, width: bounds.width, height: 16)
    }

    isolated deinit { loop?.cancel(); read?.cancel(); renderer?.cancel() }
}
