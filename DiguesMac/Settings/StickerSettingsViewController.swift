import AppKit

@MainActor
final class StickerSettingsViewController: NSViewController {
    private let library = StickerLibrary.shared
    private let form = SettingsForm()
    private let packs = NSPopUpButton()
    private let stickers = NSPopUpButton()
    private let packActions = NSStackView()
    private let stickerActions = NSStackView()
    private let status = NSTextField(wrappingLabelWithString: "")
    private let klipy = NSSecureTextField()
    private let giphy = NSSecureTextField()
    private var savedKeys = (klipy: "", giphy: "")
    private var observation: ObservationLoop?

    override func loadView() {
        let large = SettingsToggle(String(localized: "Large Emoji"), on: MediaPreferences.showsLargeEmoji) {
            UserDefaults.standard.set($0, forKey: MediaPreferences.largeEmoji)
        }
        form.addArrangedSubview(large)
        form.heading(String(localized: "My Stickers"))
        packs.target = self
        packs.action = #selector(updateStickers)
        form.addRow(String(localized: "Sticker Pack"), packs)
        let actions: [(String, Selector)] = [
            (String(localized: "Rename"), #selector(rename)), (String(localized: "Delete"), #selector(deletePack)),
            (String(localized: "Share"), #selector(share(_:))), (String(localized: "Move Up"), #selector(up)),
            (String(localized: "Move Down"), #selector(down)),
        ]
        for (title, action) in actions { packActions.addArrangedSubview(NSButton(title: title, target: self, action: action)) }
        form.addArrangedSubview(packActions)
        stickerActions.addArrangedSubview(stickers)
        stickerActions.addArrangedSubview(NSButton(title: String(localized: "Emoji"), target: self, action: #selector(editEmoji)))
        stickerActions.addArrangedSubview(
            NSButton(title: String(localized: "Remove"), target: self, action: #selector(removeSticker)))
        form.addArrangedSubview(stickerActions)
        form.addArrangedSubview(
            NSButton(title: String(localized: "Import Stickers…"), target: self, action: #selector(importFiles)))
        form.heading(String(localized: "GIF Search"))
        savedKeys = (PrivacyPreferences.klipyKey(), PrivacyPreferences.giphyKey())
        klipy.stringValue = savedKeys.klipy
        giphy.stringValue = savedKeys.giphy
        form.addRow(String(localized: "KLIPY API Key"), klipy)
        form.addRow(String(localized: "GIPHY API Key"), giphy)
        form.addArrangedSubview(NSButton(title: String(localized: "Save Keys"), target: self, action: #selector(saveKeys)))
        form.note(
            String(
                localized:
                    "Type @gif or @pic and a search in a chat. GIF searches go from this device to KLIPY or GIPHY, using the key you add here instead of the built-in one; picture searches go to Openverse."
            ))
        form.addArrangedSubview(status)
        view = form.page()
        library.reload()
        observation = ObservationLoop { [weak self] in self?.reload() }
    }

    private var pack: StickerPack? { library.packs.first { $0.name == packs.titleOfSelectedItem } }
    private var sticker: Sticker? {
        guard let pack, pack.stickers.indices.contains(stickers.indexOfSelectedItem) else { return nil }
        return pack.stickers[stickers.indexOfSelectedItem]
    }

    private func reload() {
        let name = packs.titleOfSelectedItem
        packs.removeAllItems()
        packs.addItems(withTitles: library.packs.map(\.name))
        if let name { packs.selectItem(withTitle: name) }
        packs.isEnabled = !library.packs.isEmpty
        updateStickers()
    }

    @objc private func updateStickers() {
        stickers.removeAllItems()
        stickers.addItems(
            withTitles: pack?.stickers.map { [$0.emoji, $0.displayName].filter { !$0.isEmpty }.joined(separator: " ") } ?? [])
        for case let button as NSButton in packActions.arrangedSubviews {
            switch button.action {
            case #selector(up): button.isEnabled = packs.indexOfSelectedItem > 0
            case #selector(down): button.isEnabled = pack != nil && packs.indexOfSelectedItem < packs.numberOfItems - 1
            default: button.isEnabled = pack != nil
            }
        }
        stickerActions.isHidden = pack == nil
    }

    @objc private func importFiles() {
        guard let window = view.window else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image, .folder]
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.beginSheetModal(for: window) { [weak self] result in
            guard let self, result == .OK else { return }
            let name = pack?.name ?? String(localized: "My Stickers")
            Task {
                let added = await library.importFiles(panel.urls, into: name)
                status.stringValue = String(AttributedString(localized: "^[\(added) sticker](inflect: true) added.").characters)
            }
        }
    }

    @objc private func up() { move(-1) }
    @objc private func down() { move(1) }
    private func move(_ step: Int) {
        let index = packs.indexOfSelectedItem
        guard library.packs.indices.contains(index + step), index >= 0 else { return }
        library.movePacks(fromOffsets: [index], toOffset: index + (step < 0 ? -1 : 2))
    }

    @objc private func share(_ sender: NSButton) {
        guard let pack else { return }
        let items = pack.stickers.map { URL(fileURLWithPath: library.path($0)) }
        NSSharingServicePicker(items: items).show(relativeTo: sender.bounds, of: sender, preferredEdge: .maxY)
    }

    @objc private func rename() {
        guard let pack else { return }
        edit(title: String(localized: "Rename"), value: pack.name) { [library] text in
            guard let name = Sticker.sanitizedPack(text) else { return }
            await library.rename(pack, to: name)
        }
    }

    @objc private func editEmoji() {
        guard let sticker else { return }
        edit(title: String(localized: "Emoji"), value: sticker.emoji) { [library] text in
            await library.setEmoji(String(text.prefix(1)), for: sticker)
        }
    }

    private func edit(title: String, value: String, save: @escaping (String) async -> Void) {
        guard let window = view.window else { return }
        let alert = NSAlert()
        alert.messageText = title
        let field = NSTextField(string: value)
        field.frame.size = NSSize(width: 240, height: 24)
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        alert.addButton(withTitle: String(localized: "Save"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        alert.beginSheetModal(for: window) { response in
            if response == .alertFirstButtonReturn { Task { await save(field.stringValue) } }
        }
    }

    @objc private func deletePack() {
        guard let pack else { return }
        confirmRemoval(pack.name) { [library] in await library.remove(pack) }
    }

    @objc private func removeSticker() {
        guard let sticker else { return }
        confirmRemoval(sticker.displayName) { [library] in await library.remove(sticker) }
    }

    private func confirmRemoval(_ name: String, remove: @escaping () async -> Void) {
        guard let window = view.window else { return }
        let alert = NSAlert()
        alert.messageText = String(localized: "Remove \(name)?")
        alert.addButton(withTitle: String(localized: "Delete")).hasDestructiveAction = true
        alert.addButton(withTitle: String(localized: "Cancel"))
        alert.beginSheetModal(for: window) { response in
            if response == .alertFirstButtonReturn { Task { await remove() } }
        }
    }

    @objc private func saveKeys() {
        var success = true
        if klipy.stringValue != savedKeys.klipy {
            if PrivacyPreferences.setKlipyKey(klipy.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)) {
                savedKeys.klipy = klipy.stringValue
            } else {
                success = false
            }
        }
        if giphy.stringValue != savedKeys.giphy {
            if PrivacyPreferences.setGiphyKey(giphy.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)) {
                savedKeys.giphy = giphy.stringValue
            } else {
                success = false
            }
        }
        status.stringValue = success ? String(localized: "Saved") : String(localized: "Couldn't save the key to Keychain")
    }

    isolated deinit { observation?.cancel() }
}
