import SwiftUI
import UIKit

/// A sent photo or video leaves the picker from its thumbnail: a copy of the new row moves from the thumbnail's
/// center to its slot while it grows from the thumbnail's size, and the thumbnail's picture fades out inside it.
/// The row shows again when the copy lands. Each picture of an album flies to its own tile the same way.
@MainActor enum MediaFlight {
    private struct Source {
        let frame: CGRect
        let image: UIImage
    }

    private struct Flight {
        let token: Int
        let copy: UIView
        let content: UIView
        let picture: UIView
        let image: UIImage
        let id: String
        let messageId: Int
        /// The whole row stands in the copy; otherwise only the album tile of `messageId`.
        let wholeRow: Bool
        var row: HistoryMessageCell
        let ends: CFTimeInterval
    }

    /// The sent items' pictures, one turn per item: nil when it isn't a photo or video or its thumbnail was off screen.
    private static var sources = Turns<Source>()
    /// The picker the pictures were taken from: hidden when they start to fly, shown again if the send fails.
    private static weak var sheet: UIView?
    private static var flights: [Flight] = []
    private static var flightToken = 0
    private static let hiddenKey = "media.hidden"

    /// Takes the picture of each sent asset's thumbnail on screen, in send order; call it right before the send, while
    /// the picker still shows.
    static func prepare(_ sent: [(asset: String, item: OutgoingAttachment)]) {
        sources.clear()
        guard !UIAccessibility.isReduceMotionEnabled, PowerSaving.shared.allows(.interfaceEffects),
            let window = UIApplication.shared.activeWindow, let top = UIApplication.shared.topViewController?.view
        else { return }
        var markers: [String: MediaSourceMarker.Marker] = [:]
        collect(in: top, into: &markers)
        // Every item takes a turn, even one that won't fly, so a picture core sends as a file keeps the others in step.
        sources.load(
            sent.map { asset, item in
                guard media.contains(item.viewtype), let marker = markers[asset], let image = marker.image,
                    let frame = visibleFrame(of: marker, in: window)
                else { return nil }
                return Source(frame: frame, image: image)
            }, now: CACurrentMediaTime())
        sheet = UIApplication.shared.topViewController?.presentationController?.containerView
    }

    /// True while album pictures sent to row `id` may still join it and fly.
    static func owns(_ id: String) -> Bool { sources.owns(id, now: CACurrentMediaTime()) }

    /// The send went through: the hidden picker can close at once, without its slide.
    static var sheetHidden: Bool { sheet?.alpha == 0 }

    /// False unless `cell` is an outgoing photo or video row whose file was just sent from an on-screen thumbnail.
    static func fly(cell: HistoryMessageCell) -> Bool {
        guard let id = cell.item?.id, case let .message(message, _, _, _, _, _, album, _, _)? = cell.item,
            message.isOutgoing,
            sources.waiting(now: CACurrentMediaTime()), let window = cell.window
        else { return false }
        if !album.isEmpty { return flyTiles(of: cell, id: id, messageIds: album.map(\.id), entering: true, in: window) }
        // The core renames sent files, so rows take the pictures in the order they were sent.
        guard let source = sources.take(1, for: id, now: CACurrentMediaTime()).first ?? nil, media.contains(message.viewType),
            let bubble = cell.bubbleFrame, !bubble.isEmpty
        else { return false }
        // Hidden before its picture is taken, which commits the row in its slot and could show it for a frame.
        hide(cell)
        guard let content = cell.contentView.resizableSnapshotView(from: bubble, afterScreenUpdates: true, withCapInsets: .zero)
        else {
            cell.layer.removeAnimation(forKey: hiddenKey)
            return false
        }
        launch(
            content: content, from: source.frame, image: source.image, to: cell.contentView.convert(bubble, to: window),
            id: id, messageId: message.id, wholeRow: true, row: cell, in: window)
        return true
    }

    /// Album pictures joined the row `cell` shows after it arrived: each flies to its tile, and pictures still flying
    /// to the row move on to their tile in the new mosaic.
    static func join(cell: HistoryMessageCell, messageIds: Set<Int>, landed: [Int: Landed]) {
        guard let id = cell.item?.id, owns(id), let window = cell.window else { return }
        _ = flyTiles(of: cell, id: id, messageIds: messageIds.sorted(), landed: landed, entering: false, in: window)
    }

    /// A picture that already landed, as it shows in the window.
    typealias Landed = (frame: CGRect, image: UIImage)

    /// The row's landed pictures as they show now, before the row turns into an album or its album grows, so they can
    /// glide to their new tiles instead of jumping.
    static func landed(in cell: HistoryMessageCell) -> [Int: Landed] {
        guard let id = cell.item?.id, owns(id), let window = cell.window else { return [:] }
        let pruned = dropFinished()
        var tiles = cell.albumTileFrames()
        if tiles.isEmpty, let bubble = cell.bubbleFrame, let messageId = cell.item?.messageIds.first { tiles[messageId] = bubble }
        let flying = Set(flights.filter { $0.id == id }.map(\.messageId))
        let view = cell.contentView
        let scale = window.screen.scale
        // One drawing of the row, cut into its pictures.
        guard
            let row = UIGraphicsImageRenderer(bounds: view.bounds).image(actions: { _ in
                view.drawHierarchy(in: view.bounds, afterScreenUpdates: pruned)
            }).cgImage
        else { return [:] }
        return tiles.reduce(into: [:]) { result, tile in
            guard !flying.contains(tile.key), !tile.value.isEmpty else { return }
            let pixels = tile.value.offsetBy(dx: -view.bounds.minX, dy: -view.bounds.minY)
                .applying(CGAffineTransform(scaleX: scale, y: scale)).integral
            guard let cut = row.cropping(to: pixels) else { return }
            result[tile.key] = (view.convert(tile.value, to: window), UIImage(cgImage: cut, scale: scale, orientation: .up))
        }
    }

    /// The row's slot moved by `shift` (positive: up) while the copies fly: they follow for the rest of the flight.
    static func glide(by shift: CGFloat, remaining: CFTimeInterval) {
        for flight in flights {
            flight.copy.center.y -= shift
            flight.copy.layer.add(
                DiguesHistoryMotion.curve(
                    keyPath: "position.y", from: shift, duration: remaining, timing: DiguesHistoryMotion.sendVertical),
                forKey: "glide.\(CACurrentMediaTime())")
        }
    }

    /// Keeps the flying row or tiles hidden in whichever cell shows them, and shows a reused cell that now holds another row.
    static func configure(_ cell: HistoryMessageCell, id: String) {
        for index in flights.indices where flights[index].id == id { flights[index].row = cell }
        let row = flights.filter { $0.id == id }
        if row.contains(where: \.wholeRow) { hide(cell) } else { cell.layer.removeAnimation(forKey: hiddenKey) }
        cell.setHiddenAlbumTiles(Set(row.filter { !$0.wholeRow }.map(\.messageId)))
    }

    /// The chat leaves: nothing may fly from the picker's pictures any more.
    static func reset() {
        sources.clear()
        sheet?.alpha = 1
        sheet = nil
        land()
    }

    /// Shows the rows and drops the copies; safe to call when nothing flies.
    static func land() {
        for flight in flights {
            flight.row.layer.removeAnimation(forKey: hiddenKey)
            flight.row.setHiddenAlbumTiles([])
            flight.copy.removeFromSuperview()
        }
        flights = []
    }

    private static func finish(token: Int) {
        guard let index = flights.firstIndex(where: { $0.token == token }) else { return }
        let flight = flights.remove(at: index)
        flight.copy.removeFromSuperview()
        let rest = flights.filter { $0.row === flight.row }
        if !rest.contains(where: \.wholeRow) { flight.row.layer.removeAnimation(forKey: hiddenKey) }
        flight.row.setHiddenAlbumTiles(Set(rest.filter { !$0.wholeRow }.map(\.messageId)))
    }

    /// Drops the copies whose flight ended before the landing fired and shows what they stood in for. True when it
    /// showed anything, so a drawing of the row must wait for the next screen update.
    @discardableResult
    private static func dropFinished() -> Bool {
        let now = CACurrentMediaTime()
        let done = flights.filter { $0.ends <= now }
        guard !done.isEmpty else { return false }
        flights.removeAll { $0.ends <= now }
        for flight in done {
            flight.copy.removeFromSuperview()
            let rest = flights.filter { $0.row === flight.row }
            if !rest.contains(where: \.wholeRow) { flight.row.layer.removeAnimation(forKey: hiddenKey) }
            flight.row.setHiddenAlbumTiles(Set(rest.filter { !$0.wholeRow }.map(\.messageId)))
        }
        return true
    }

    // MARK: Album

    /// Flies `messageIds` (oldest first) to their tiles with the next pictures, and moves the row's flights still in
    /// the air to their tiles. `entering`: the row is new, so nothing of it has shown yet.
    private static func flyTiles(
        of cell: HistoryMessageCell, id: String, messageIds: [Int], landed: [Int: Landed] = [:], entering: Bool,
        in window: UIWindow
    ) -> Bool {
        dropFinished()
        let now = CACurrentMediaTime()
        let moving = flights.filter { $0.id == id && $0.ends > now }
        var launches: [(messageId: Int, from: CGRect, image: UIImage, content: Float, picture: Float, duration: Double)] =
            moving.map { flight in
                let layer = flight.copy.layer.presentation() ?? flight.copy.layer
                let scale = (flight.content.layer.presentation() ?? flight.content.layer).transform
                let size = CGSize(width: flight.copy.bounds.width * scale.m11, height: flight.copy.bounds.height * scale.m22)
                let from = CGRect(
                    x: layer.position.x - size.width / 2, y: layer.position.y - size.height / 2, width: size.width,
                    height: size.height)
                return (
                    flight.messageId, from, flight.image, (flight.content.layer.presentation() ?? flight.content.layer).opacity,
                    (flight.picture.layer.presentation() ?? flight.picture.layer).opacity, flight.ends - now
                )
            }
        // Pictures already in place glide from where they show to their new tiles.
        for (messageId, picture) in landed where !moving.contains(where: { $0.messageId == messageId }) {
            launches.append((messageId, picture.frame, picture.image, 0, 1, DiguesHistoryMotion.sendDuration))
        }
        for (messageId, source) in zip(messageIds, sources.take(messageIds.count, for: id, now: now)) {
            guard let source else { continue }
            launches.append((messageId, source.frame, source.image, 0, 1, DiguesHistoryMotion.sendDuration))
        }
        guard !launches.isEmpty else { return false }
        for flight in moving { flight.copy.removeFromSuperview() }
        flights.removeAll { flight in moving.contains { $0.copy === flight.copy } }
        // Held hidden while the tiles are drawn for their copies: they would show in their slot for that frame. Pictures
        // that had landed stand where they were meanwhile, so they don't blink.
        let holds = entering || !moving.isEmpty || !landed.isEmpty
        let standIns = landed.values.map { picture in
            let view = UIImageView(image: picture.image)
            view.frame = picture.frame
            window.addSubview(view)
            return view
        }
        defer { for view in standIns { view.removeFromSuperview() } }
        if holds { hide(cell) }
        cell.setHiddenAlbumTiles([])
        let tiles = cell.albumTileFrames()
        // Every tile flies: the row stays hidden, so its bubble doesn't show empty around them.
        let whole = Set(tiles.keys).isSubset(of: launches.map(\.messageId))
        var flew = false
        for launch in launches {
            guard let tile = tiles[launch.messageId], !tile.isEmpty,
                let content = cell.contentView.resizableSnapshotView(
                    from: tile, afterScreenUpdates: !flew, withCapInsets: .zero)
            else { continue }
            flew = true
            self.launch(
                content: content, from: launch.from, image: launch.image, to: cell.contentView.convert(tile, to: window),
                id: id, messageId: launch.messageId, wholeRow: whole, row: cell, in: window, contentOpacity: launch.content,
                pictureOpacity: launch.picture, duration: launch.duration)
        }
        cell.setHiddenAlbumTiles(Set(flights.filter { $0.id == id && !$0.wholeRow }.map(\.messageId)))
        if whole && flew { hide(cell) } else if holds { cell.layer.removeAnimation(forKey: hiddenKey) }
        return flew
    }

    // MARK: Copy

    /// The copy flies from `source` to `target` (window coordinates) over `duration`, carrying the target's `content`
    /// and the thumbnail's `image` that fades out inside it.
    private static func launch(
        content: UIView, from source: CGRect, image: UIImage, to target: CGRect, id: String, messageId: Int, wholeRow: Bool,
        row: HistoryMessageCell, in window: UIWindow, contentOpacity: Float = 0, pictureOpacity: Float = 1,
        duration: CFTimeInterval = DiguesHistoryMotion.sendDuration
    ) {
        // The reference closes the picker as the pictures leave it.
        sheet?.alpha = 0
        flightToken += 1
        let token = flightToken
        let copy = UIView(frame: target)
        copy.isUserInteractionEnabled = false
        window.addSubview(copy)
        content.frame = copy.bounds
        copy.addSubview(content)
        let scale = CGSize(width: source.width / target.width, height: source.height / target.height)
        let picture = UIImageView(image: image)
        picture.contentMode = .scaleAspectFill
        picture.clipsToBounds = true
        picture.bounds.size = source.size
        picture.center = CGPoint(x: copy.bounds.midX, y: copy.bounds.midY)
        copy.addSubview(picture)
        let grown = CGSize(width: 1 / scale.width, height: 1 / scale.height)
        picture.layer.transform = CATransform3DMakeScale(grown.width, grown.height, 1)

        CATransaction.begin()
        CATransaction.setCompletionBlock {
            MainActor.assumeIsolated { finish(token: token) }
        }
        // The reference client moves y on the horizontal curve and x on the vertical one.
        curve(copy.layer, "position.y", from: source.midY - target.midY, duration, DiguesHistoryMotion.sendHorizontal)
        curve(copy.layer, "position.x", from: source.midX - target.midX, duration, DiguesHistoryMotion.sendVertical)
        scaleAnimation(content.layer, from: scale, to: CGSize(width: 1, height: 1), duration)
        fade(content.layer, from: contentOpacity, to: 1, duration: 0.1)
        scaleAnimation(picture.layer, from: CGSize(width: 1, height: 1), to: grown, duration)
        fade(picture.layer, from: pictureOpacity, to: 0, duration: 0.12)
        let ends = CACurrentMediaTime() + duration
        flights.append(
            Flight(
                token: token, copy: copy, content: content, picture: picture, image: image, id: id, messageId: messageId,
                wholeRow: wholeRow, row: row, ends: ends))
        CATransaction.commit()
    }

    // MARK: Pieces

    private static let media: Set<String> = ["Image", "Gif", "Video"]

    private static func collect(in view: UIView, into markers: inout [String: MediaSourceMarker.Marker]) {
        if let marker = view as? MediaSourceMarker.Marker { markers[marker.id] = marker }
        for child in view.subviews where !child.isHidden && child.alpha > 0 { collect(in: child, into: &markers) }
    }

    /// The picture's frame in the window, or nil when the scroll views and the screen clip all of it away.
    private static func visibleFrame(of marker: MediaSourceMarker.Marker, in window: UIWindow) -> CGRect? {
        let frame = marker.convert(marker.bounds, to: window)
        var visible = frame.intersection(window.bounds)
        var ancestor = marker.superview
        while let view = ancestor, !visible.isNull {
            if view.clipsToBounds { visible = visible.intersection(view.convert(view.bounds, to: window)) }
            ancestor = view.superview
        }
        return visible.isNull || visible.isEmpty || frame.isEmpty ? nil : frame
    }

    /// A held animation, not alpha: layout passes and reconfigures set the cell's alpha back.
    private static func hide(_ cell: UIView) {
        let hidden = CABasicAnimation(keyPath: "opacity")
        hidden.fromValue = 0
        hidden.toValue = 0
        hidden.duration = DiguesHistoryMotion.sendDuration + 1
        cell.layer.add(hidden, forKey: hiddenKey)
    }

    // MARK: Motion

    private static func curve(
        _ layer: CALayer, _ keyPath: String, from: CGFloat, _ duration: CFTimeInterval, _ timing: CAMediaTimingFunction
    ) {
        layer.add(
            DiguesHistoryMotion.curve(keyPath: keyPath, from: from, duration: duration, timing: timing),
            forKey: "media.\(keyPath)")
    }

    private static func scaleAnimation(_ layer: CALayer, from: CGSize, to: CGSize, _ duration: CFTimeInterval) {
        let animation = CABasicAnimation(keyPath: "transform")
        animation.fromValue = CATransform3DMakeScale(from.width, from.height, 1)
        animation.toValue = CATransform3DMakeScale(to.width, to.height, 1)
        animation.duration = duration
        animation.timingFunction = DiguesHistoryMotion.sendHorizontal
        layer.add(animation, forKey: "media.transform")
    }

    private static func fade(_ layer: CALayer, from: Float, to: Float, duration: CFTimeInterval) {
        let animation = CABasicAnimation(keyPath: "opacity")
        animation.fromValue = from
        animation.toValue = to
        animation.duration = duration
        animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        animation.fillMode = .forwards
        animation.isRemovedOnCompletion = false
        layer.add(animation, forKey: "media.opacity")
    }
}

/// The sent items' turns, in send order. Rows take them as they arrive: a row one, an album one per picture. The
/// album pictures that join a row later take the next ones, for two seconds after the last turn was taken.
struct Turns<Item> {
    private var items: [Item?] = []
    private var owner: String?
    private var taken: CFTimeInterval = 0

    mutating func load(_ items: [Item?], now: CFTimeInterval) {
        self.items = items
        owner = nil
        taken = now
    }

    mutating func clear() { load([], now: 0) }

    func waiting(now: CFTimeInterval) -> Bool { !items.isEmpty && now - taken <= 2 }

    func owns(_ id: String, now: CFTimeInterval) -> Bool { id == owner && now - taken <= 2 }

    mutating func take(_ count: Int, for id: String, now: CFTimeInterval) -> [Item?] {
        guard waiting(now: now) else { return [] }
        let turns = Array(items.prefix(count))
        items.removeFirst(turns.count)
        owner = id
        taken = now
        return turns
    }
}

/// Marks a picker thumbnail with its asset and picture, so a sent photo can fly from it.
struct MediaSourceMarker: UIViewRepresentable {
    let id: String
    let image: UIImage?

    final class Marker: UIView {
        var id = ""
        var image: UIImage?
    }

    func makeUIView(context: Context) -> Marker {
        let marker = Marker()
        marker.isUserInteractionEnabled = false
        marker.isAccessibilityElement = false
        return marker
    }

    func updateUIView(_ marker: Marker, context: Context) {
        marker.id = id
        marker.image = image
    }
}
