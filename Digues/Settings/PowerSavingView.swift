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
        if followLowPowerMode, lowPowerObserver == nil {
            lowPowerObserver = NotificationCenter.default.addObserver(
                forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.update() }
            }
        } else if !followLowPowerMode, let observer = lowPowerObserver {
            NotificationCenter.default.removeObserver(observer)
            lowPowerObserver = nil
        }
        let lowPower = followLowPowerMode && ProcessInfo.processInfo.isLowPowerModeEnabled
        let active = Self.isActive(
            threshold: threshold, batteryLevel: needsBattery ? device.batteryLevel : -1, lowPowerMode: lowPower)
        if isActive != active { isActive = active }
    }
}

/// Settings → Power Saving: the battery threshold and what it turns off.
struct PowerSavingView: View {
    @Bindable private var power = PowerSaving.shared
    @Environment(\.diguesTheme) private var theme

    var body: some View {
        List {
            Section {
                thresholdControl
                Toggle(isOn: $power.followLowPowerMode) {
                    Text("Turn On in Low Power Mode")
                        .font(DiguesTypography.listRowTitle)
                        .foregroundStyle(theme.list.primaryText)
                }
                .tint(theme.list.switchOn)
                .disabled(power.threshold >= 100)
            } header: {
                Text("Power Saving Mode").diguesSectionHeaderStyle()
            } footer: {
                // The longest sentence reserves the height at any text size, so dragging never moves the switches below.
                ZStack(alignment: .topLeading) {
                    belowWithLowPowerExplanation(95).hidden()
                    thresholdExplanation
                }
                .font(DiguesTypography.listSectionFooter)
            }
            Section {
                row(
                    .autoplayVideos, "Autoplay Videos", detail: "Play a video as soon as you open it", icon: "video.fill",
                    color: .red)
                row(
                    .autoplayGifs, "Autoplay GIFs", detail: "Play GIFs in chats and in GIF search", icon: "photo.stack.fill",
                    color: .orange)
                row(
                    .stickerAnimations, "Sticker Animations", detail: "Play animated stickers in chats",
                    icon: "face.smiling.inverse", color: .green)
                row(
                    .interfaceEffects, "Interface Effects", detail: "Spoilers, message menus and composer effects",
                    icon: "sparkles", color: .cyan)
                row(
                    .preloadMedia, "Preload Media", detail: "Link previews and nearby videos", icon: "photo.fill", color: .blue)
            } header: {
                Text("Battery-Heavy Features").diguesSectionHeaderStyle()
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
                Text("Always")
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
        case ...0: Text("Off")
        case 100...: Text("Always")
        default: Text("When Below \(power.threshold)%")
        }
    }

    private var thresholdExplanation: Text {
        switch power.threshold {
        case ...0: power.followLowPowerMode ? Text("Turns on only in Low Power Mode") : Text("Power saving is off")
        case 100...: Text("The features below are always off")
        default:
            power.followLowPowerMode ? belowWithLowPowerExplanation(power.threshold) : belowExplanation(power.threshold)
        }
    }

    private func belowExplanation(_ percent: Int) -> Text {
        Text("Turns off the features below when your battery is under \(percent)%")
    }

    private func belowWithLowPowerExplanation(_ percent: Int) -> Text {
        Text("Turns off the features below in Low Power Mode or when your battery is under \(percent)%")
    }

    private func row(
        _ feature: PowerFeature, _ title: LocalizedStringKey, detail: LocalizedStringKey, icon: String, color: SettingsIconColor
    ) -> some View {
        let paused = power.isActive
        return Toggle(isOn: paused ? .constant(false) : $power[isOn: feature]) {
            Label {
                SettingsRowText(title, detail: detail)
            } icon: {
                SettingsIconBadge(systemName: icon, color: color)
            }
            .labelStyle(.settingsRow)
        }
        .tint(theme.list.switchOn)
        .disabled(paused)
    }
}
