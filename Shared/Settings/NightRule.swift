import SwiftUI

enum AutoNightMode: CaseIterable, Identifiable {
    case system, scheduled, automatic, disabled

    var id: Self { self }

    var title: String {
        switch self {
        case .system: String(localized: "Appearance.System", defaultValue: "System")
        case .disabled: String(localized: "Off")
        case .scheduled: String(localized: "Scheduled")
        case .automatic: String(localized: "By Brightness", comment: "Auto-Night Mode: follows the screen brightness")
        }
    }
}

/// Auto-Night Mode's own state. While a trigger is set, `followsSystem` is off and the rule writes `fixedTheme`,
/// so everything that draws a theme keeps reading the same fields.
struct NightRule: Codable, Hashable, Sendable {
    enum Trigger: String, Codable { case schedule, brightness }

    /// Brightness has to rise this far past the threshold to leave the night theme, so it doesn't flap around it.
    static let brightnessMargin = 0.03

    /// nil while the mode is System or Disabled; the times and threshold stay for next time.
    var trigger: Trigger?
    /// Minutes after midnight. An end before the start runs overnight.
    var start = 22 * 60
    var end = 7 * 60
    /// Night while the screen brightness (0...1) is below this.
    var threshold = 0.25
    /// The theme the rule last put on screen; a different `fixedTheme` means the user picked one by hand.
    var applied: DiguesThemePreset?

    /// nil when there is no answer: no trigger, or a brightness nobody could read.
    func isNight(minute: Int, brightness: Double?, wasNight: Bool) -> Bool? {
        switch trigger {
        case .schedule?: start <= end ? (start..<end).contains(minute) : minute >= start || minute < end
        case .brightness?: brightness.map { $0 < min(1, threshold + (wasNight ? Self.brightnessMargin : 0)) }
        case nil: nil
        }
    }

    static func minute(of date: Date) -> Int {
        let time = Calendar.current.dateComponents([.hour, .minute], from: date)
        return (time.hour ?? 0) * 60 + (time.minute ?? 0)
    }

    /// On a fixed day away from clock changes, so every time of day exists on it.
    static func date(minute: Int) -> Date {
        let day = Date(timeIntervalSinceReferenceDate: 0)
        return Calendar.current.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: day) ?? day
    }
}

extension AppearanceSettings {
    var autoNightMode: AutoNightMode {
        if followsSystem { return .system }
        return switch nightRule?.trigger {
        case .schedule?: .scheduled
        case .brightness?: .automatic
        case nil: .disabled
        }
    }

    mutating func setAutoNightMode(_ mode: AutoNightMode, currentlyDark: Bool) {
        setFollowsSystem(mode == .system, currentlyDark: currentlyDark)
        let trigger: NightRule.Trigger? =
            switch mode {
            case .scheduled: .schedule
            case .automatic: .brightness
            case .system, .disabled: nil
            }
        if trigger != nil { keepFixedThemeAsPreference() }
        var rule = nightRule ?? NightRule()
        rule.trigger = trigger
        rule.applied = trigger == nil ? nil : fixedTheme
        nightRule = rule
    }

    /// The manual Night Mode switch, for when Auto-Night Mode is disabled.
    mutating func setNightMode(_ on: Bool) {
        guard on != fixedTheme.isDark else { return }
        keepFixedThemeAsPreference()
        fixedTheme = on ? darkTheme : lightTheme
    }

    /// Puts the day or night theme on screen for the current trigger.
    mutating func applyNightRule(minute: Int, brightness: Double?) {
        guard !followsSystem, var rule = nightRule, rule.trigger != nil else { return }
        let shown = rule.applied ?? fixedTheme
        if fixedTheme != shown {
            // Picked by hand. The same kind becomes that preference; the other kind turns Auto-Night Mode off.
            guard fixedTheme.isDark == shown.isDark else {
                nightRule?.trigger = nil
                nightRule?.applied = nil
                return
            }
            keepFixedThemeAsPreference()
        }
        if let night = rule.isNight(minute: minute, brightness: brightness, wasNight: shown.isDark) {
            fixedTheme = night ? darkTheme : lightTheme
        }
        rule.applied = fixedTheme
        nightRule = rule
    }

    private mutating func keepFixedThemeAsPreference() {
        if fixedTheme.isDark { darkTheme = fixedTheme } else { lightTheme = fixedTheme }
    }
}
