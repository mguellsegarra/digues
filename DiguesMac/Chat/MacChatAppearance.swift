import AppKit
import IOKit.graphics

@MainActor
final class MacChatAppearance: NSObject {
    static let shared = MacChatAppearance()
    static let fontKey = "macMessageFontSize"
    static let cornerKey = "messageCornerRadius"
    static var fontSize: CGFloat { min(28, max(10, (UserDefaults.standard.object(forKey: fontKey) as? CGFloat) ?? 13)) }
    static var cornerRadius: CGFloat { min(16, max(8, (UserDefaults.standard.object(forKey: cornerKey) as? CGFloat) ?? 16)) }
    private var loop: ObservationLoop?
    private var clock: Task<Void, Never>?

    func start() {
        guard loop == nil else { return }
        loop = ObservationLoop { [weak self] in self?.update() }
        for name in [NSApplication.didBecomeActiveNotification, .NSSystemClockDidChange, .NSSystemTimeZoneDidChange] {
            NotificationCenter.default.addObserver(self, selector: #selector(systemChanged), name: name, object: nil)
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(update), name: NSWorkspace.didWakeNotification, object: nil)
    }

    /// Clock and time zone changes can arrive on any thread.
    @objc nonisolated private func systemChanged() { Task { @MainActor [weak self] in self?.update() } }

    @objc private func update() {
        clock?.cancel()
        let store = AppearanceStore.shared
        var next = store.settings
        let now = Date.now
        let level = next.autoNightMode == .automatic ? Self.brightness() : nil
        next.applyNightRule(minute: NightRule.minute(of: now), brightness: level)
        if store.settings != next { store.settings = next }
        let name: NSAppearance.Name? = next.followsSystem ? nil : next.fixedTheme.isDark ? .darkAqua : .aqua
        if NSApp.appearance?.name != name { NSApp.appearance = name.flatMap(NSAppearance.init(named:)) }
        let dark = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let background: NSColor =
            store.macPalette(isDark: dark) == nil
            ? NSColor(store.theme(isDark: dark).list.blocksBackground) : .windowBackgroundColor
        for window in NSApp.windows where window is DiguesWindow && window.backgroundColor != background {
            window.backgroundColor = background
        }
        let seconds: TimeInterval?
        switch next.nightRule?.trigger {
        case .schedule:
            let rule = next.nightRule ?? NightRule()
            seconds = [rule.start, rule.end].compactMap { minute in
                Calendar.current.nextDate(
                    after: now, matching: DateComponents(hour: minute / 60, minute: minute % 60),
                    matchingPolicy: .nextTime)?.timeIntervalSince(now)
            }.min()
        case .brightness: seconds = 30
        case nil: seconds = nil
        }
        if let seconds {
            clock = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(max(1, seconds))) } catch { return }
                self?.update()
            }
        }
    }

    static func brightness() -> Double? {
        var devices: io_iterator_t = 0
        guard
            IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IODisplayConnect"), &devices) == kIOReturnSuccess
        else { return nil }
        defer { IOObjectRelease(devices) }
        while case let display = IOIteratorNext(devices), display != 0 {
            var value: Float = 0
            let status = IODisplayGetFloatParameter(display, 0, kIODisplayBrightnessKey as CFString, &value)
            IOObjectRelease(display)
            if status == kIOReturnSuccess, (0...1).contains(value) { return Double(value) }
        }
        return nil
    }
}
