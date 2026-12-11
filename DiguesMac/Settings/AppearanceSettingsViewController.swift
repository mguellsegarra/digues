import AppKit
import UniformTypeIdentifiers

@MainActor
final class AppearanceSettingsViewController: NSViewController {
    private let store = AppearanceStore.shared
    private let power = PowerSaving.shared
    private let grid = NSGridView()
    private let themes = NSSegmentedControl()
    private let icons = NSPopUpButton()
    private let accent = NSPopUpButton()
    private let night = NSPopUpButton()
    private var modes: [AutoNightMode] = []
    private let start = NSDatePicker()
    private let end = NSDatePicker()
    private var scheduleRow: NSGridRow?
    private var thresholdRow: NSGridRow?
    private let threshold = NSSlider()
    private let wallpaper = NSPopUpButton()
    private let solid = NSColorWell()
    private let blur = NSButton(checkboxWithTitle: String(localized: "Blur"), target: nil, action: nil)
    private let dim = NSButton(checkboxWithTitle: String(localized: "Dim"), target: nil, action: nil)
    private let size = NSSlider()
    private let radius = NSSlider()
    private let sizeValue = NSTextField(labelWithString: "")
    private let radiusValue = NSTextField(labelWithString: "")
    private let emoji = NSButton(checkboxWithTitle: String(localized: "Large Emoji"), target: nil, action: nil)
    private let edges = NSButton(
        checkboxWithTitle: String(localized: "Click edges to browse photos and videos"), target: nil, action: nil)
    private var features: [(PowerFeature, NSButton)] = []
    private var loop: ObservationLoop?
    private var importing: Task<Void, Never>?

    override func loadView() {
        preferredContentSize = NSSize(width: 580, height: 400)
        let root = AppearanceSettingsView(frame: CGRect(origin: .zero, size: preferredContentSize))
        root.changed = { [weak self] in if self?.isViewLoaded == true { self?.sync() } }
        grid.columnSpacing = 16
        grid.rowSpacing = 8
        grid.yPlacement = .center
        grid.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(grid)
        themes.segmentCount = DiguesThemePreset.allCases.count
        themes.trackingMode = .selectOne
        for (index, preset) in DiguesThemePreset.allCases.enumerated() {
            themes.setLabel(preset.displayName, forSegment: index)
        }
        themes.target = self
        themes.action = #selector(pickTheme)
        addRow(String(localized: "Theme"), themes)
        for icon in AppIconChoice.allCases {
            icons.addItem(withTitle: String(localized: icon.title))
            let image = MacAppIcon.image(for: icon) ?? NSImage(named: NSImage.applicationIconName)?.copy() as? NSImage
            image?.size = NSSize(width: 24, height: 24)
            icons.lastItem?.image = image
        }
        addPopup(icons, #selector(pickIcon))
        addRow(String(localized: "App Icon"), icons)
        accent.addItem(withTitle: String(localized: "Default"))
        accent.target = self
        accent.action = #selector(pickAccent)
        addRow(String(localized: "Accent Color"), accent)
        addPopup(wallpaper, #selector(pickWallpaper))
        solid.colorWellStyle = .minimal
        solid.target = self
        solid.action = #selector(pickColor)
        for check in [blur, dim] { check.target = self; check.action = #selector(photoOptions) }
        addRow(String(localized: "Chat Background"), horizontal([wallpaper, solid, blur, dim]))
        addPopup(night, #selector(pickNight))
        addRow(String(localized: "Auto-Night Mode"), night)
        for (picker, label) in [(start, String(localized: "From")), (end, String(localized: "To"))] {
            picker.datePickerElements = .hourMinute
            picker.datePickerStyle = .textFieldAndStepper
            picker.setAccessibilityLabel(label)
            picker.target = self
            picker.action = #selector(setTimes)
        }
        scheduleRow = addRow(
            String(localized: "From"), horizontal([start, NSTextField(labelWithString: String(localized: "to")), end]))
        setUp(threshold, min: 5, max: 95, action: #selector(setThreshold))
        thresholdRow = addRow(String(localized: "Brightness Threshold"), threshold)
        setUp(size, min: 10, max: 28, action: #selector(setTextSize))
        setUp(radius, min: 8, max: 16, action: #selector(setRadius))
        addRow(String(localized: "Message Text Size"), horizontal([size, sizeValue])).topPadding = 8
        addRow(String(localized: "Bubble Corner Radius"), horizontal([radius, radiusValue]))
        for field in [sizeValue, radiusValue] {
            field.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
            field.textColor = .secondaryLabelColor
        }
        emoji.target = self
        emoji.action = #selector(setEmoji)
        edges.target = self
        edges.action = #selector(setEdges)
        let media = NSStackView()
        media.orientation = .vertical
        media.alignment = .leading
        media.spacing = 4
        media.addArrangedSubview(emoji)
        let switches: [(PowerFeature, String)] = [
            (.autoplayGifs, String(localized: "Autoplay GIFs")),
            (.autoplayVideos, String(localized: "Autoplay Videos")),
            (.stickerAnimations, String(localized: "Sticker Animations")),
            (.preloadMedia, String(localized: "Preload link previews")),
        ]
        for (feature, title) in switches {
            let check = NSButton(checkboxWithTitle: title, target: self, action: #selector(setPower(_:)))
            features.append((feature, check))
            media.addArrangedSubview(check)
        }
        media.addArrangedSubview(edges)
        let mediaRow = addRow(String(localized: "Media"), media)
        mediaRow.topPadding = 8
        mediaRow.yPlacement = .top
        addRow(
            String(localized: "Tab Bar"),
            SettingsToggle(String(localized: "Contacts Tab"), on: SidebarTabBar.showsContacts) {
                UserDefaults.standard.set($0, forKey: SidebarTabBar.showsContactsKey)
            })
        grid.column(at: 0).xPlacement = .trailing
        grid.column(at: 1).xPlacement = .leading
        NSLayoutConstraint.activate([
            grid.topAnchor.constraint(equalTo: root.topAnchor, constant: 24),
            grid.centerXAnchor.constraint(equalTo: root.centerXAnchor),
            grid.leadingAnchor.constraint(greaterThanOrEqualTo: root.leadingAnchor, constant: 16),
            grid.trailingAnchor.constraint(lessThanOrEqualTo: root.trailingAnchor, constant: -16),
        ])
        view = root
        loop = ObservationLoop { [weak self] in self?.sync() }
    }

    private func addPopup(_ popup: NSPopUpButton, _ action: Selector) { popup.target = self; popup.action = action }

    @discardableResult private func addRow(_ title: String, _ control: NSView) -> NSGridRow {
        let label = NSTextField(labelWithString: title)
        label.alignment = .right
        if let field = control as? NSControl { field.setAccessibilityLabel(title) }
        return grid.addRow(with: [label, control])
    }

    private func horizontal(_ controls: [NSView]) -> NSStackView {
        let group = NSStackView(views: controls)
        group.orientation = .horizontal
        group.alignment = .centerY
        group.spacing = 8
        return group
    }

    private func setUp(_ slider: NSSlider, min: Double, max: Double, action: Selector) {
        slider.minValue = min
        slider.maxValue = max
        slider.isContinuous = true
        slider.target = self
        slider.action = action
        slider.widthAnchor.constraint(equalToConstant: 170).isActive = true
    }

    private var isDark: Bool { view.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua }
    private var preset: DiguesThemePreset { store.settings.preset(isDark: isDark) }

    override func viewDidAppear() { super.viewDidAppear(); sync() }

    private func sync() {
        icons.selectItem(at: AppIconChoice.allCases.firstIndex(of: MacAppIcon.selected()) ?? 0)
        let selected = preset
        let key = store.settings.themeKey(selected)
        let tint = store.macPalette(isDark: isDark)?.accent ?? NSColor(store.theme(selected).accent)
        themes.selectedSegmentBezelColor = tint
        for slider in [size, radius, threshold] { slider.trackFillColor = tint }
        for check in [emoji, edges, blur, dim] + features.map(\.1) { check.contentTintColor = tint }
        themes.selectedSegment = DiguesThemePreset.allCases.firstIndex(of: selected) ?? 0
        while accent.numberOfItems > 1 { accent.removeItem(at: accent.numberOfItems - 1) }
        for choice in AccentChoice.all {
            let hex = choice.hex(isDark: selected.isDark)
            accent.addItem(withTitle: String(localized: choice.name))
            let color = Self.color(hex)
            accent.lastItem?.image = NSImage(size: CGSize(width: 13, height: 13), flipped: false) { bounds in
                color.setFill()
                NSBezierPath(ovalIn: bounds.insetBy(dx: 1, dy: 1)).fill()
                return true
            }
        }
        let choice = AccentChoice.all.firstIndex { $0.hex(isDark: selected.isDark) == store.settings.accents[key] }
        accent.selectItem(at: choice.map { $0 + 1 } ?? 0)
        let rule = store.settings.nightRule ?? NightRule()
        let mode = store.settings.autoNightMode
        modes = [.system, .disabled, .scheduled]
        if mode == .automatic || MacChatAppearance.brightness() != nil { modes.append(.automatic) }
        night.removeAllItems()
        night.addItems(withTitles: modes.map(\.title))
        night.selectItem(at: modes.firstIndex(of: mode) ?? 0)
        scheduleRow?.isHidden = mode != .scheduled
        thresholdRow?.isHidden = mode != .automatic
        start.dateValue = NightRule.date(minute: rule.start)
        end.dateValue = NightRule.date(minute: rule.end)
        threshold.doubleValue = rule.threshold * 100
        syncWallpaper(selected, key: key)
        size.doubleValue = MacChatAppearance.fontSize
        radius.doubleValue = MacChatAppearance.cornerRadius
        sizeValue.stringValue = String(localized: "\(size.integerValue) pt")
        radiusValue.stringValue = String(localized: "\(radius.integerValue) pt")
        size.setAccessibilityLabel(String(localized: "Message Text Size"))
        radius.setAccessibilityLabel(String(localized: "Bubble Corner Radius"))
        emoji.state = MediaPreferences.showsLargeEmoji ? .on : .off
        edges.state = MediaPreferences.pagesByClick ? .on : .off
        for (feature, check) in features { check.state = power[isOn: feature] ? .on : .off }
    }

    @objc private func pickTheme() {
        let all = DiguesThemePreset.allCases
        if all.indices.contains(themes.selectedSegment) {
            store.selectMacPreset(all[themes.selectedSegment], currentlyDark: isDark)
        }
    }
    @objc private func pickIcon() {
        let choices = AppIconChoice.allCases
        if choices.indices.contains(icons.indexOfSelectedItem) { MacAppIcon.select(choices[icons.indexOfSelectedItem]) }
    }

    @objc private func pickAccent() {
        let index = accent.indexOfSelectedItem - 1
        let selected = preset
        let key = store.settings.themeKey(selected)
        let choices = AccentChoice.all
        store.settings.accents[key] = choices.indices.contains(index) ? choices[index].hex(isDark: selected.isDark) : nil
    }
    @objc private func pickNight() {
        if modes.indices.contains(night.indexOfSelectedItem) {
            store.settings.setAutoNightMode(modes[night.indexOfSelectedItem], currentlyDark: isDark)
        }
    }
    @objc private func setTimes() {
        var rule = store.settings.nightRule ?? NightRule()
        rule.start = NightRule.minute(of: start.dateValue)
        rule.end = NightRule.minute(of: end.dateValue)
        store.settings.nightRule = rule
    }
    @objc private func setThreshold() { store.settings.nightRule?.threshold = threshold.doubleValue / 100 }
    @objc private func setTextSize() {
        UserDefaults.standard.set(size.doubleValue.rounded(), forKey: MacChatAppearance.fontKey)
        sizeValue.stringValue = String(localized: "\(Int(size.doubleValue.rounded())) pt")
    }
    @objc private func setRadius() {
        UserDefaults.standard.set(radius.doubleValue.rounded(), forKey: MacChatAppearance.cornerKey)
        radiusValue.stringValue = String(localized: "\(Int(radius.doubleValue.rounded())) pt")
    }
    @objc private func setEmoji() { UserDefaults.standard.set(emoji.state == .on, forKey: MediaPreferences.largeEmoji) }
    @objc private func setEdges() { UserDefaults.standard.set(edges.state == .on, forKey: MediaPreferences.tapToShowNextMedia) }
    @objc private func setPower(_ sender: NSButton) {
        if let feature = features.first(where: { $0.1 === sender })?.0 { power[isOn: feature] = sender.state == .on }
    }

    private static func color(_ hex: UInt32) -> NSColor {
        NSColor(
            srgbRed: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255,
            blue: CGFloat(hex & 255) / 255, alpha: 1)
    }

    private func syncWallpaper(_ preset: DiguesThemePreset, key: String) {
        let value = store.settings.backgrounds[key]
        wallpaper.removeAllItems()
        func option(_ title: String, _ id: String) {
            wallpaper.addItem(withTitle: title)
            wallpaper.lastItem?.representedObject = id
        }
        option(String(localized: "Theme Default"), "default")
        option(String(localized: "Solid Color"), "solid")
        wallpaper.menu?.addItem(.separator())
        for id in WallpaperPattern.available { option(WallpaperPattern.label(for: id), id) }
        wallpaper.menu?.addItem(.separator())
        for scene in ChatBackground.Scenery.allCases { option(String(localized: scene.name), scene.rawValue) }
        let id: String
        var photoOptions: (Bool, Bool)?
        switch value {
        case .scenery(let scene, let blurred, let dimmed): id = scene.rawValue; photoOptions = (blurred, dimmed)
        case .photo(_, let blurred, let dimmed):
            id = "photo"; photoOptions = (blurred, dimmed)
            option(String(localized: "Custom Photo"), id)
        case .solid(let hex): id = "solid"; solid.color = Self.color(hex)
        case .pattern(let pattern, _, _): id = pattern
        case .gradient:
            id = "gradient"; option(String(localized: "Gradient"), id)
        case nil: id = "default"
        }
        wallpaper.menu?.addItem(.separator())
        option(String(localized: "Choose Photo…"), "choose")
        wallpaper.selectItem(at: wallpaper.indexOfItem(withRepresentedObject: id))
        wallpaper.setAccessibilityLabel(String(localized: "Chat Background"))
        solid.isHidden = id != "solid"
        solid.setAccessibilityLabel(String(localized: "Background Color"))
        blur.isHidden = photoOptions == nil
        dim.isHidden = photoOptions == nil
        blur.state = photoOptions?.0 == true ? .on : .off
        dim.state = photoOptions?.1 == true ? .on : .off
    }

    @objc private func pickWallpaper() {
        guard let id = wallpaper.selectedItem?.representedObject as? String else { return }
        importing?.cancel()
        let selected = preset
        let current = store.theme(selected).wallpaper
        let background: ChatBackground?
        switch id {
        case "default": background = nil
        case "solid": background = .solid(current.baseBackground.rgbHex)
        case "choose": choosePhoto(); return
        default:
            if let scene = ChatBackground.Scenery(rawValue: id) {
                background = .scenery(scene, blurred: false, dimmed: false)
            } else if WallpaperPattern.ids.contains(id) {
                var colors = current.meshColors.map(\.rgbHex)
                if colors.count < 2 {
                    colors = selected.isDark ? [0x363347, 0x315053, 0x554039] : [0xD4EDE5, 0xA8D0D5, 0xEDE6C9]
                }
                let intensity = current.patternIntensity == 0 ? (selected.isDark ? -0.5 : 0.13) : current.patternIntensity
                background = .pattern(id: id, colors: colors, intensity: intensity)
            } else {
                return
            }
        }
        store.settings.setBackground(background, selected, chat: nil)
    }

    @objc private func pickColor() {
        guard let rgb = solid.color.usingColorSpace(.sRGB) else { return }
        let hex =
            UInt32((rgb.redComponent * 255).rounded()) << 16 | UInt32((rgb.greenComponent * 255).rounded()) << 8
            | UInt32((rgb.blueComponent * 255).rounded())
        store.settings.setBackground(.solid(hex), preset, chat: nil)
    }

    @objc private func photoOptions() {
        let selected = preset
        let background: ChatBackground
        switch store.settings.background(selected, chat: nil) {
        case .photo(let file, _, _): background = .photo(file: file, blurred: blur.state == .on, dimmed: dim.state == .on)
        case .scenery(let scene, _, _): background = .scenery(scene, blurred: blur.state == .on, dimmed: dim.state == .on)
        default: return
        }
        store.settings.setBackground(background, selected, chat: nil)
    }

    private func choosePhoto() {
        guard let window = view.window else { return }
        let selected = preset
        let key = store.settings.themeKey(selected)
        syncWallpaper(selected, key: key)
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url, let self else { return }
            self.importing?.cancel()
            self.importing = Task { [weak self] in
                guard let self else { return }
                var file: String?
                do {
                    let data = try await Self.readPhoto(url)
                    try Task.checkCancellation()
                    let name = try await store.importPhoto(data)
                    file = name
                    let background = ChatBackground.photo(file: name, blurred: false, dimmed: false)
                    try await store.persistPhoto(in: background)
                    try Task.checkCancellation()
                    guard store.settings.themeKey(selected) == key else { store.discardPhotos([name]); return }
                    store.settings.setBackground(background, selected, chat: nil)
                } catch {
                    if let file { store.discardPhotos([file]) }
                    if !Task.isCancelled, let window = view.window {
                        _ = await NSAlert(error: error).beginSheetModal(for: window)
                    }
                }
            }
        }
    }

    @concurrent private static func readPhoto(_ url: URL) async throws -> Data {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        return try Data(contentsOf: url, options: .mappedIfSafe)
    }

    isolated deinit { loop?.cancel(); importing?.cancel() }
}

@MainActor
private final class AppearanceSettingsView: NSView {
    var changed: (() -> Void)?
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        changed?()
    }
}
