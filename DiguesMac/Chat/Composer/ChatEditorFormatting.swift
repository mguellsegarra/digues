import AppKit

extension ChatEditor {
    enum Format: Int, CaseIterable {
        case bold, italic, strike, monospace, code, spoiler, link

        var title: String {
            switch self {
            case .bold: String(localized: "Bold")
            case .italic: String(localized: "Italic")
            case .strike: String(localized: "Strikethrough")
            case .monospace: String(localized: "Monospace")
            case .code: String(localized: "Code")
            case .spoiler: String(localized: "Spoiler")
            case .link: String(localized: "Link")
            }
        }

        var marker: String? {
            switch self {
            case .bold: "**"
            case .italic: "_"
            case .strike: "~~"
            case .monospace: "`"
            case .spoiler: "||"
            case .code, .link: nil
            }
        }

        var shortcut: (String, NSEvent.ModifierFlags) {
            switch self {
            case .bold: ("b", .command)
            case .italic: ("i", .command)
            case .strike: ("x", [.command, .shift])
            case .code: ("k", [.command, .shift])
            case .spoiler: ("p", [.command, .shift])
            case .monospace, .link: ("", [])
            }
        }
    }

    var canFormat: Bool { isEditable && !hasMarkedText() && selectedRanges.count == 1 && selectedRange().length > 0 }

    func formatMenu() -> NSMenu {
        let menu = NSMenu(title: String(localized: "Format"))
        for format in Format.allCases {
            let item = menu.addItem(
                withTitle: format.title, action: #selector(formatSelection(_:)), keyEquivalent: format.shortcut.0)
            item.target = self
            item.tag = format.rawValue
            item.keyEquivalentModifierMask = format.shortcut.1
        }
        return menu
    }

    func handleFormatKey(_ event: NSEvent) -> Bool {
        guard canFormat, let key = event.charactersIgnoringModifiers?.lowercased(), !key.isEmpty else { return false }
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        guard let format = Format.allCases.first(where: { $0.shortcut.0 == key && $0.shortcut.1 == flags }) else { return false }
        apply(format)
        return true
    }

    @objc func formatSelection(_ sender: NSMenuItem) {
        if let format = Format(rawValue: sender.tag) { apply(format) }
    }

    private func apply(_ format: Format) {
        guard canFormat else { return }
        let source = string as NSString, range = selectedRange()
        if format == .link {
            askForLink(in: ComposerMarkup.trimmed(range, in: source))
            return
        }
        let change: ComposerMarkup?
        if let marker = format.marker {
            change = ComposerMarkup.toggle(marker, in: source, selection: range)
        } else {
            change = ComposerMarkup.code(in: source, selection: range)
        }
        guard let change else { return }
        insertText(change.replacement, replacementRange: change.range)
        setSelectedRange(change.selection)
    }

    private func askForLink(in range: NSRange) {
        guard range.length > 0, let window, window.attachedSheet == nil else { return }
        let original = string
        let label = (original as NSString).substring(with: range)
        let alert = NSAlert()
        alert.messageText = String(localized: "Add Link")
        alert.informativeText = label
        let address = NSTextField(frame: CGRect(x: 0, y: 0, width: 280, height: 24))
        address.placeholderString = "https://"
        alert.accessoryView = address
        alert.window.initialFirstResponder = address
        alert.addButton(withTitle: String(localized: "Add"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        alert.beginSheetModal(for: window) { [weak self, weak window] response in
            guard response == .alertFirstButtonReturn, let self, self.window === window, self.isEditable, self.string == original
            else { return }
            var value = address.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !value.isEmpty else { return }
            if !value.contains(":") { value = "https://" + value }
            guard let url = URL(string: value), MessageLinks.isAllowedExternal(url) else { return }
            self.insertText("[\(label)](\(url.absoluteString))", replacementRange: range)
        }
    }
}
