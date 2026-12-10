import AppKit
import IOKit.ps

extension PowerSaving {
    static var reducesMotion: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion || !shared.allows(.interfaceEffects)
    }

    static var batteryLevel: Float? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
            let devices = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef]
        else { return nil }
        for device in devices {
            guard let source = IOPSGetPowerSourceDescription(info, device)?.takeUnretainedValue() as? [String: Any],
                source[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                let current = source[kIOPSCurrentCapacityKey] as? Int, let capacity = source[kIOPSMaxCapacityKey] as? Int,
                current >= 0, capacity > 0
            else { continue }
            return Float(current) / Float(capacity)
        }
        return nil
    }

    func update() {
        let level = Self.batteryLevel
        if batteryObserver == nil {
            if level != nil {
                batteryObserver = MacBatteryObserver { [weak self] in self?.update() }
            } else {
                batteryObserver = NotificationCenter.default.addObserver(
                    forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main
                ) { [weak self] _ in
                    MainActor.assumeIsolated { self?.update() }
                }
            }
        }
        let active =
            level.map { Self.isActive(threshold: threshold, batteryLevel: $0) }
            ?? (threshold >= 100 || (threshold > 0 && ProcessInfo.processInfo.isLowPowerModeEnabled))
        if isActive != active { isActive = active }
    }
}

@MainActor
private final class MacBatteryObserver: NSObject {
    private var source: CFRunLoopSource?
    private let changed: () -> Void

    init(changed: @escaping () -> Void) {
        self.changed = changed
        super.init()
        source = IOPSNotificationCreateRunLoopSource(
            { context in
                guard let context else { return }
                MainActor.assumeIsolated { Unmanaged<MacBatteryObserver>.fromOpaque(context).takeUnretainedValue().changed() }
            }, Unmanaged.passUnretained(self).toOpaque())?.takeRetainedValue()
        if let source { CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes) }
    }

    isolated deinit { if let source { CFRunLoopSourceInvalidate(source) } }
}
