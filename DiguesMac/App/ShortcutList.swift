import AppKit

/// The keyboard shortcuts of the menu bar, for the ⌘/ sheet.
@MainActor
enum ShortcutList {
    struct Entry: Equatable {
        let title: String
        let keys: String
    }

    static func entries(in menu: NSMenu) -> [Entry] {
        var result: [Entry] = []
        for item in menu.items where !item.isSeparatorItem && !item.isHidden {
            if let submenu = item.submenu {
                let inner = submenu.items.filter { !$0.keyEquivalent.isEmpty }
                // A numbered family (⌘1…9) is one line.
                if inner.count > 1, Set(inner.compactMap(\.action)).count == 1, let first = inner.first, let last = inner.last {
                    result.append(Entry(title: submenu.title, keys: keys(of: first) + "–" + keys(of: last).suffix(1)))
                } else {
                    result += entries(in: submenu)
                }
            } else if !item.keyEquivalent.isEmpty {
                result.append(Entry(title: item.title, keys: keys(of: item)))
            }
        }
        return result
    }

    static func keys(of item: NSMenuItem) -> String {
        let mask = item.keyEquivalentModifierMask
        var text = ""
        if mask.contains(.control) { text += "⌃" }
        if mask.contains(.option) { text += "⌥" }
        if mask.contains(.shift) { text += "⇧" }
        if mask.contains(.command) { text += "⌘" }
        return text + (item.keyEquivalent == "\t" ? "⇥" : item.keyEquivalent.uppercased())
    }
}

/// A sheet listing the shortcuts, opened with ⌘/.
@MainActor
final class ShortcutListController: NSViewController {
    private let entries: [ShortcutList.Entry]

    init(menu: NSMenu?) {
        let focus = ShortcutList.Entry(title: String(localized: "Focus Message Field"), keys: "⇥")
        entries = (menu.map { ShortcutList.entries(in: $0) } ?? []) + [focus]
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { nil }

    override func loadView() {
        let rows = entries.map { entry -> NSView in
            let title = NSTextField(labelWithString: entry.title)
            let keys = NSTextField(labelWithString: entry.keys)
            keys.textColor = .secondaryLabelColor
            keys.alignment = .right
            keys.setContentHuggingPriority(.required, for: .horizontal)
            let row = NSStackView(views: [title, keys])
            row.distribution = .fill
            return row
        }
        let list = NSStackView(views: rows)
        list.orientation = .vertical
        list.alignment = .width
        list.spacing = 6
        list.edgeInsets = NSEdgeInsets(top: 12, left: 16, bottom: 12, right: 16)
        let scroll = NSScrollView()
        scroll.documentView = list
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        list.translatesAutoresizingMaskIntoConstraints = false
        let done = NSButton(title: String(localized: "Done"), target: self, action: #selector(close))
        done.keyEquivalent = "\u{1b}"
        let heading = NSTextField(labelWithString: String(localized: "Keyboard Shortcuts"))
        heading.font = .boldSystemFont(ofSize: 15)
        let stack = NSStackView(views: [heading, scroll, done])
        stack.orientation = .vertical
        stack.alignment = .trailing
        stack.spacing = 12
        stack.edgeInsets = NSEdgeInsets(top: 16, left: 0, bottom: 16, right: 16)
        heading.translatesAutoresizingMaskIntoConstraints = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 420, height: 480))
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            stack.topAnchor.constraint(equalTo: view.topAnchor),
            stack.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            heading.leadingAnchor.constraint(equalTo: stack.leadingAnchor, constant: 16),
            scroll.leadingAnchor.constraint(equalTo: stack.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: stack.trailingAnchor),
            list.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
            view.widthAnchor.constraint(equalToConstant: 420),
            view.heightAnchor.constraint(equalToConstant: 480),
        ])
        self.view = view
    }

    @objc private func close() { dismiss(nil) }
}
