import AppKit

@MainActor
final class GeneralSettingsViewController: NSViewController {
    enum Page { case media, storage, advanced, power, language }
    private let page: Page
    private let model: AppModel
    private let form = SettingsForm()
    private let popup = NSPopUpButton()
    private let status = NSTextField(wrappingLabelWithString: "")
    private var observation: ObservationLoop?
    private var load: Task<Void, Never>?
    private var loadedLimit: (accountId: Int, limit: Int)?
    private var limits = [0, 1_000_000, 5_000_000, 25_000_000]
    private var thresholds = [0, 15, 100]
    private let power = PowerSaving.shared

    init(_ page: Page, model: AppModel) {
        self.page = page
        self.model = model
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { nil }

    override func loadView() {
        popup.target = self
        popup.action = #selector(pick)
        switch page {
        case .media:
            popup.addItems(withTitles: MediaPreferences.VideoQuality.allCases.map(\.title))
            popup.selectItem(at: MediaPreferences.VideoQuality.allCases.firstIndex(of: MediaPreferences.videoQuality) ?? 0)
            form.addRow(String(localized: "Video Quality"), popup)
            let edges = SettingsToggle(
                String(localized: "Click edges to browse photos and videos"), on: MediaPreferences.pagesByClick
            ) {
                UserDefaults.standard.set($0, forKey: MediaPreferences.tapToShowNextMedia)
            }
            form.addArrangedSubview(edges)
        case .language:
            popup.addItem(withTitle: String(localized: "System"))
            popup.addItems(withTitles: AppLanguage.all.map(\.name))
            let index = AppLanguage.all.firstIndex { $0.code == AppLanguage.selected() }
            popup.selectItem(at: index.map { $0 + 1 } ?? 0)
            form.addRow(String(localized: "App Language"), popup)
            form.note(String(localized: "Changes apply after you close and reopen Digues"))
        case .advanced:
            let offline = SettingsToggle(String(localized: "Go Offline"), on: SyncPause.shared.isOn) {
                SyncPause.shared.isOn = $0
            }
            form.addArrangedSubview(offline)
            form.note(String(localized: "Messages wait until you're back online"))
            observation = ObservationLoop { offline.state = SyncPause.shared.isOn ? .on : .off }
        case .power:
            let hasBattery = PowerSaving.batteryLevel != nil
            if hasBattery { thresholds = Array(stride(from: 0, through: 100, by: 5)) }
            popup.addItems(
                withTitles: thresholds.map { value in
                    switch value {
                    case 0: String(localized: "Never")
                    case 100: String(localized: "Always")
                    default: hasBattery ? String(localized: "When Below \(value)%") : String(localized: "System")
                    }
                })
            form.addRow(String(localized: "Power Saving Mode"), popup)
            form.heading(String(localized: "Battery-Heavy Features"))
            let options: [(PowerFeature, LocalizedStringResource)] = [
                (.autoplayVideos, "Autoplay Videos"), (.autoplayGifs, "Autoplay GIFs"),
                (.stickerAnimations, "Sticker Animations"),
                (.interfaceEffects, "Interface Effects"), (.preloadMedia, "Preload Media"),
                (.backgroundUpdates, "Background Updates"),
            ]
            let controls = options.map { feature, title in
                let check = SettingsToggle(String(localized: title), on: power.allows(feature)) { [power] in
                    power[isOn: feature] = $0
                }
                form.addArrangedSubview(check)
                return (feature, check)
            }
            observation = ObservationLoop { [weak self] in
                guard let self else { return }
                popup.selectItem(at: thresholds.firstIndex(of: power.threshold) ?? 1)
                for (feature, check) in controls {
                    check.state = power.allows(feature) ? .on : .off
                    check.isEnabled = !power.isActive || feature == .backgroundUpdates
                }
            }
        case .storage:
            form.addRow(String(localized: "Auto-Download Limit"), popup)
            form.addArrangedSubview(status)
            popup.isEnabled = false
            if let client = model.client, case .ready(let id) = model.phase {
                load = Task { [weak self] in
                    do {
                        let value = try await client.getConfig(accountId: id, key: "download_limit")
                        guard let self, !Task.isCancelled, model.phase == .ready(accountId: id) else { return }
                        guard let limit = Int(value ?? "0"), limit >= 0 else { throw CocoaError(.coderReadCorrupt) }
                        if !limits.contains(limit) { limits.append(limit); limits.sort() }
                        popup.addItems(
                            withTitles: limits.map {
                                $0 == 0
                                    ? String(localized: "Unlimited")
                                    : ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .file)
                            })
                        popup.selectItem(at: limits.firstIndex(of: limit) ?? 0)
                        loadedLimit = (id, limit)
                        popup.isEnabled = true
                    } catch { if !Task.isCancelled { self?.status.stringValue = error.localizedDescription } }
                }
            }
        }
        view = form.page()
    }

    @objc private func pick() {
        let index = popup.indexOfSelectedItem
        switch page {
        case .media:
            MediaPreferences.videoQuality = MediaPreferences.VideoQuality.allCases[index]
        case .language:
            AppLanguage.select(index == 0 ? nil : AppLanguage.all[index - 1].code)
        case .power: power.threshold = thresholds[index]
        case .storage:
            // The pane may outlive a profile switch: only write the value back to the profile it was read from.
            guard let loaded = loadedLimit, let client = model.client, model.phase == .ready(accountId: loaded.accountId)
            else { return }
            let id = loaded.accountId, previous = loaded.limit
            let limit = limits[index]
            popup.isEnabled = false
            load = Task { [weak self] in
                do {
                    try await client.setConfig(accountId: id, key: "download_limit", value: String(limit))
                    guard let self, !Task.isCancelled, model.phase == .ready(accountId: id) else { return }
                    loadedLimit = (id, limit)
                    status.stringValue = ""
                    popup.isEnabled = true
                } catch {
                    guard let self, !Task.isCancelled, model.phase == .ready(accountId: id) else { return }
                    popup.selectItem(at: limits.firstIndex(of: previous) ?? 0)
                    status.stringValue = error.localizedDescription
                    popup.isEnabled = true
                }
            }
        case .advanced: break
        }
    }

    isolated deinit { observation?.cancel(); load?.cancel() }
}

@MainActor
final class SettingsToggle: NSButton {
    private let changed: (Bool) -> Void
    init(_ text: String, on: Bool, changed: @escaping (Bool) -> Void) {
        self.changed = changed
        super.init(frame: .zero)
        setButtonType(.switch)
        title = text
        cell?.wraps = false
        setContentCompressionResistancePriority(.required, for: .horizontal)
        setContentHuggingPriority(.required, for: .vertical)
        sizeToFit()
        state = on ? .on : .off
        target = self
        action = #selector(toggle)
    }
    required init?(coder: NSCoder) { nil }
    @objc private func toggle() { changed(state == .on) }
}
