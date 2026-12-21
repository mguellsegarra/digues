import SwiftUI
import UIKit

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
            TabNavigationLink {
                AutoNightModeView()
            } label: {
                SettingsValueRow(title: "Auto-Night Mode", value: mode.title)
            }
            // While Auto-Night Mode picks the theme, a manual switch would only show a state it can't change.
            if mode == .disabled {
                Toggle(
                    isOn: Binding {
                        settings.fixedTheme.isDark
                    } set: { on in
                        appearance.updateNight { $0.setNightMode(on) }
                    }
                ) {
                    Text("Night Mode").font(DiguesTypography.listRowTitle).foregroundStyle(theme.list.primaryText)
                }
                .tint(theme.list.switchOn)
            }
        } header: {
            Text("Night Mode").diguesSectionHeaderStyle()
        }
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
                        .font(DiguesTypography.listRowTitle)
                    DatePicker("To", selection: time(\.end), displayedComponents: .hourAndMinute)
                        .font(DiguesTypography.listRowTitle)
                } header: {
                    Text("Schedule").diguesSectionHeaderStyle()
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
                    Text("Brightness").diguesSectionHeaderStyle()
                } footer: {
                    Text(
                        "The night theme shows while screen brightness is below \(threshold, format: .percent.precision(.fractionLength(0)))"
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
                    Text("Night Theme").diguesSectionHeaderStyle()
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
            HStack {
                Text(mode.title).font(DiguesTypography.listRowTitle).foregroundStyle(theme.list.primaryText)
                Spacer()
                // Always laid out, so choosing another row moves nothing.
                Image(systemName: "checkmark")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(theme.accent)
                    .opacity(isSelected ? 1 : 0)
                    .accessibilityHidden(true)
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
