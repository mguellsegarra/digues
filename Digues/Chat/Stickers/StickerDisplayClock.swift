import QuartzCore
import UIKit

/// Single shared display-link clock for all animated stickers on screen.
/// Batches every `layer.contents` swap into one `CATransaction` per vsync and pauses offscreen or backgrounded players.
@MainActor final class StickerDisplayClock: NSObject {
    static let shared = StickerDisplayClock()

    private final class Entry {
        weak var player: LottieFramesPlayer?
        var visible = true

        init(_ player: LottieFramesPlayer) {
            self.player = player
        }
    }

    private var entries: [ObjectIdentifier: Entry] = [:]
    private var link: CADisplayLink?
    private var activeRange: CAFrameRateRange?
    private var appActive = true
    private var isTicking = false
    private var visibilityTick = 0

    /// Pure target frame rate range for the active players' requested rates.
    nonisolated static func frameRateRange(maxRequestedFPS: Double, anyVisible: Bool = true) -> CAFrameRateRange {
        guard anyVisible else {
            return CAFrameRateRange(minimum: 5, maximum: 10, preferred: 5)
        }
        if maxRequestedFPS > 30 {
            return CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        }
        return CAFrameRateRange(minimum: 30, maximum: 30, preferred: 30)
    }

    override private init() {
        super.init()
        let center = NotificationCenter.default
        center.addObserver(
            self, selector: #selector(handleResignActive), name: UIApplication.willResignActiveNotification, object: nil)
        center.addObserver(
            self, selector: #selector(handleBecomeActive), name: UIApplication.didBecomeActiveNotification, object: nil)
        // Power and thermal changes are posted on a background queue.
        for name in [Notification.Name.NSProcessInfoPowerStateDidChange, ProcessInfo.thermalStateDidChangeNotification] {
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.handleEnvironmentChange() }
            }
        }
    }

    func register(_ player: LottieFramesPlayer) {
        let id = ObjectIdentifier(player)
        if let entry = entries[id] {
            entry.player = player
            entry.visible = Self.isVisibleOnScreen(player)
        } else {
            let entry = Entry(player)
            entry.visible = Self.isVisibleOnScreen(player)
            entries[id] = entry
        }
        if !isTicking { updateLink() }
    }

    func unregister(_ player: LottieFramesPlayer) {
        entries.removeValue(forKey: ObjectIdentifier(player))
        if !isTicking { updateLink() }
    }

    @objc private func handleResignActive() {
        appActive = false
        stopLink()
    }

    @objc private func handleBecomeActive() {
        appActive = true
        updateLink()
    }

    private func handleEnvironmentChange() {
        for entry in entries.values {
            entry.player?.refreshPowerTier()
        }
        if !isTicking { updateLink() }
    }

    private func updateLink() {
        pruneDead()
        guard appActive, !entries.isEmpty else {
            stopLink()
            return
        }
        var maxFPS: Double = 30
        var anyVisible = false
        for entry in entries.values {
            guard entry.visible, let player = entry.player else { continue }
            anyVisible = true
            maxFPS = max(maxFPS, player.targetFPS)
        }
        let range = Self.frameRateRange(maxRequestedFPS: maxFPS, anyVisible: anyVisible)
        if let link {
            if activeRange != range {
                link.preferredFrameRateRange = range
                activeRange = range
            }
            return
        }
        let link = CADisplayLink(target: self, selector: #selector(tick(_:)))
        link.preferredFrameRateRange = range
        link.add(to: .main, forMode: .common)
        self.link = link
        activeRange = range
    }

    private func stopLink() {
        link?.invalidate()
        link = nil
        activeRange = nil
    }

    private func pruneDead() {
        entries = entries.filter { $0.value.player != nil }
    }

    @objc private func tick(_ link: CADisplayLink) {
        visibilityTick += 1
        let checkVisibility = visibilityTick >= 6
        if checkVisibility { visibilityTick = 0 }

        var needsLinkUpdate = false
        isTicking = true

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let timestamp = link.targetTimestamp
        for entry in Array(entries.values) {
            guard let player = entry.player else {
                needsLinkUpdate = true
                continue
            }
            if checkVisibility {
                let nowVisible = Self.isVisibleOnScreen(player)
                if nowVisible != entry.visible {
                    entry.visible = nowVisible
                    needsLinkUpdate = true
                    if !nowVisible { player.pauseInFlightWork() }
                }
            }
            guard entry.visible else { continue }
            player.present(at: timestamp)
        }
        CATransaction.commit()

        isTicking = false
        if needsLinkUpdate {
            updateLink()
        }
    }

    private static func isVisibleOnScreen(_ view: UIView) -> Bool {
        guard let window = view.window, !view.isHidden, view.alpha > 0.01, !view.bounds.isEmpty else { return false }
        var visibleRect = view.convert(view.bounds, to: window).intersection(window.bounds)
        guard !visibleRect.isNull, !visibleRect.isEmpty else { return false }
        var current = view.superview
        while let ancestor = current, ancestor !== window {
            if ancestor.isHidden || ancestor.alpha <= 0.01 { return false }
            if ancestor.clipsToBounds {
                let clipRect = ancestor.convert(ancestor.bounds, to: window)
                visibleRect = visibleRect.intersection(clipRect)
                if visibleRect.isNull || visibleRect.isEmpty { return false }
            }
            current = ancestor.superview
        }
        return true
    }
}
