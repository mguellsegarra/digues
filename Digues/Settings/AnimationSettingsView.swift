import SwiftUI
import UIKit

extension PowerSaving {
    /// Watches the battery only while the threshold depends on it.
    func update() {
        let device = UIDevice.current
        let needsBattery = threshold > 0 && threshold < 100
        if needsBattery, batteryObserver == nil {
            device.isBatteryMonitoringEnabled = true
            batteryObserver = NotificationCenter.default.addObserver(
                forName: UIDevice.batteryLevelDidChangeNotification, object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.update() }
            }
        } else if !needsBattery, let observer = batteryObserver {
            NotificationCenter.default.removeObserver(observer)
            batteryObserver = nil
            device.isBatteryMonitoringEnabled = false
        }
        let active = Self.isActive(threshold: threshold, batteryLevel: needsBattery ? device.batteryLevel : -1)
        if isActive != active { isActive = active }
    }
}

/// Appearance → Animations: the battery threshold and what it turns off.
struct AnimationSettingsView: View {
    @Bindable private var power = PowerSaving.shared
    @Environment(\.diguesTheme) private var theme

    var body: some View {
        List {
            Section {
                thresholdControl
            } header: {
                AppearanceHeading(title: power.isActive ? "Power Saving Mode (On)" : "Power Saving Mode (Off)")
            } footer: {
                // The longest sentence reserves the height at any text size, so dragging never moves the switches below.
                ZStack(alignment: .topLeading) {
                    belowExplanation(95).hidden()
                    thresholdExplanation
                }
                .font(DiguesTypography.listSectionFooter)
            }
            Section {
                row(
                    .autoplayVideos, "Autoplay Videos", detail: "Play a video as soon as you open it.", icon: "video.fill",
                    color: .red)
                row(
                    .autoplayGifs, "Autoplay GIFs", detail: "Play GIFs in chats and in GIF search.", icon: "photo.stack.fill",
                    color: .orange)
                row(
                    .stickerAnimations, "Sticker Animations", detail: "Play animated stickers in chats.",
                    icon: "face.smiling.inverse", color: .green)
                row(
                    .interfaceEffects, "Interface Effects", detail: "Animate spoilers, message menus and the composer.",
                    icon: "sparkles", color: .cyan)
                row(
                    .preloadMedia, "Preload Media", detail: "Load link previews and nearby videos ahead of time.",
                    icon: "photo.fill", color: .blue)
                row(
                    .backgroundUpdates, "Background Updates", detail: "Check for new messages less often when saving power.",
                    icon: "clock.fill", color: .purple)
            } header: {
                AppearanceHeading(title: "Resource-Intensive Processes")
            }
        }
        .appearanceList()
        .navigationTitle("Power Saving")
    }

    private var thresholdControl: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Text("Off")
                    .foregroundStyle(theme.list.secondaryText)
                    .frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 4) {
                    thresholdLabel.foregroundStyle(theme.list.primaryText)
                    if power.threshold > 0, power.threshold < 100 {
                        Image(systemName: "battery.25percent")
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(.red, theme.list.secondaryText)
                    }
                }
                .layoutPriority(1)
                Text("On")
                    .foregroundStyle(theme.list.secondaryText)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .font(DiguesTypography.contactSubtitle)
            .lineLimit(1)
            .accessibilityHidden(true)
            Slider(
                value: Binding(get: { Double(power.threshold) }, set: { power.threshold = Int($0.rounded()) }),
                in: 0...100, step: 5
            ) {
                Text("Power Saving Mode")
            }
            .tint(theme.list.switchOn)
            .accessibilityValue(thresholdLabel)
        }
        .padding(.vertical, 4)
    }

    private var thresholdLabel: Text {
        switch power.threshold {
        case ...0: Text("Never")
        case 100...: Text("Always")
        default: Text("When Below \(power.threshold)%")
        }
    }

    private var thresholdExplanation: Text {
        switch power.threshold {
        case ...0: Text("Resource-intensive processes are never disabled automatically.")
        case 100...: Text("All resource-intensive processes are always disabled.")
        default: belowExplanation(power.threshold)
        }
    }

    private func belowExplanation(_ percent: Int) -> Text {
        Text("Automatically disable all resource-intensive processes when your battery is below \(percent)%.")
    }

    private func row(
        _ feature: PowerFeature, _ title: LocalizedStringKey, detail: LocalizedStringKey, icon: String, color: SettingsIconColor
    ) -> some View {
        let paused = power.isActive && feature != .backgroundUpdates
        return Toggle(isOn: paused ? .constant(false) : $power[isOn: feature]) {
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(DiguesTypography.listRowTitle).foregroundStyle(theme.list.primaryText)
                    Text(detail).font(DiguesTypography.contactSubtitle).foregroundStyle(theme.list.secondaryText)
                }
            } icon: {
                SettingsIconBadge(systemName: icon, color: color)
            }
        }
        .tint(theme.list.switchOn)
        .disabled(paused)
    }
}
