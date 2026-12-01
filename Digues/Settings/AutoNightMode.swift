import SwiftUI
import UIKit

enum AutoNightMode: CaseIterable, Identifiable {
    case system, disabled, scheduled, automatic

    var id: Self { self }

    var title: String {
        switch self {
        case .system: String(localized: "Appearance.System", defaultValue: "System")
        case .disabled: String(localized: "Disabled")
        case .scheduled: String(localized: "Scheduled")
        case .automatic: String(localized: "Automatic")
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

extension AppearanceStore {
    /// Makes a change and settles the night rule in one write, so no frame shows a half-applied choice.
    func updateNight(_ change: (inout AppearanceSettings) -> Void = { _ in }) {
        var next = settings
        change(&next)
        let screen = UIApplication.shared.connectedScenes.lazy.compactMap { ($0 as? UIWindowScene)?.screen }.first
        next.applyNightRule(minute: NightRule.minute(of: .now), brightness: screen.map { Double($0.brightness) })
        if next != settings { settings = next }
    }
}

/// Keeps the Auto-Night theme current while the app is open.
struct AutoNightUpdates: ViewModifier {
    @Environment(AppearanceStore.self) private var appearance
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        content
            // onChange rather than task: the first frame after a launch or a return already has the right theme.
            .onChange(of: scenePhase, initial: true) { appearance.updateNight() }
            .onChange(of: appearance.settings) { appearance.updateNight() }
            .onReceive(NotificationCenter.default.publisher(for: UIScreen.brightnessDidChangeNotification)) { _ in
                appearance.updateNight()
            }
            .task(id: scenePhase) {
                while scenePhase == .active, !Task.isCancelled {
                    // Schedules change on whole minutes.
                    let wait = 60 - Date.now.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 60)
                    try? await Task.sleep(for: .seconds(wait))
                    if !Task.isCancelled { appearance.updateNight() }
                }
            }
    }
}

/// Appearance's night rows: the manual switch and the way into Auto-Night Mode. A `Section` of its own.
struct NightModeSection: View {
    @Environment(AppearanceStore.self) private var appearance
    @Environment(\.diguesTheme) private var theme

    var body: some View {
        let settings = appearance.settings
        let mode = settings.autoNightMode
        Section {
            Toggle(
                "Night Mode",
                isOn: Binding {
                    mode == .disabled && settings.fixedTheme.isDark
                } set: { on in
                    appearance.updateNight { $0.setNightMode(on) }
                }
            )
            .tint(theme.list.switchOn)
            .disabled(mode != .disabled)
            .foregroundStyle(mode == .disabled ? theme.list.primaryText : theme.list.secondaryText.opacity(0.65))
            TabNavigationLink {
                AutoNightModeView()
            } label: {
                Text("Auto-Night Mode")
                Spacer(minLength: 8)
                Text(mode.title).foregroundStyle(.secondary)
            }
        }
        .listRowInsets(.horizontal, 16)
    }
}

/// Appearance → Auto-Night Mode.
struct AutoNightModeView: View {
    @Environment(AppearanceStore.self) private var appearance
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.diguesTheme) private var theme

    var body: some View {
        let settings = appearance.settings
        let mode = settings.autoNightMode
        let threshold = (settings.nightRule ?? NightRule()).threshold
        List {
            Section {
                ForEach(AutoNightMode.allCases) { row($0, isSelected: $0 == mode) }
            }
            if mode == .scheduled {
                Section {
                    DatePicker("From", selection: time(\.start), displayedComponents: .hourAndMinute)
                    DatePicker("To", selection: time(\.end), displayedComponents: .hourAndMinute)
                }
            }
            if mode == .automatic {
                Section {
                    Slider(
                        value: Binding {
                            threshold
                        } set: { value in
                            appearance.updateNight { $0.nightRule?.threshold = value }
                        }, in: 0...1
                    ) {
                        Text("Brightness Threshold")
                    } minimumValueLabel: {
                        Image(systemName: "sun.min")
                    } maximumValueLabel: {
                        Image(systemName: "sun.max")
                    }
                } header: {
                    Text("Brightness Threshold")
                } footer: {
                    Text(
                        "The night theme shows while screen brightness is below \(threshold, format: .percent.precision(.fractionLength(0)))."
                    )
                    .font(DiguesTypography.listSectionFooter)
                }
            }
            if mode != .disabled {
                Section {
                    BaseThemePicker(presets: DiguesThemePreset.allCases.filter(\.isDark), selected: settings.darkTheme) {
                        preset in
                        appearance.updateNight { $0.darkTheme = preset }
                    }
                    .padding(16)
                    .listRowInsets(EdgeInsets())
                } header: {
                    AppearanceHeading(title: "Preferred Night Theme")
                }
            }
        }
        .appearanceList()
        .navigationTitle("Auto-Night Mode")
    }

    private func row(_ mode: AutoNightMode, isSelected: Bool) -> some View {
        Button {
            appearance.updateNight { $0.setAutoNightMode(mode, currentlyDark: colorScheme == .dark) }
        } label: {
            HStack(spacing: 16) {
                // Always laid out, so choosing another row moves nothing.
                Image(systemName: "checkmark")
                    .fontWeight(.semibold)
                    .foregroundStyle(theme.accent)
                    .opacity(isSelected ? 1 : 0)
                    .accessibilityHidden(true)
                Text(mode.title).foregroundStyle(theme.list.primaryText)
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func time(_ field: WritableKeyPath<NightRule, Int>) -> Binding<Date> {
        Binding {
            NightRule.date(minute: (appearance.settings.nightRule ?? NightRule())[keyPath: field])
        } set: { date in
            appearance.updateNight { $0.nightRule?[keyPath: field] = NightRule.minute(of: date) }
        }
    }
}
