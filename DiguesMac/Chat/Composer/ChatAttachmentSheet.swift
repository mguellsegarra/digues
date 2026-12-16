import AppKit
import UniformTypeIdentifiers

@MainActor
final class ChatAttachmentSheet: NSWindow, NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate {
    private let table = NSTableView()
    private var listHeight: NSLayoutConstraint?
    private let caption = NSTextField(wrappingLabelWithString: "")
    private var items: [OutgoingAttachment]
    private let theme: DiguesTheme
    private let accent: NSColor
    private var editing: Task<Void, Never>?
    var onRemove: ((UUID) -> Void)?
    var onCaption: ((String) -> Void)?
    var onReplace: ((UUID, OutgoingAttachment) -> Void)?

    init(items: [OutgoingAttachment], caption text: String, theme: DiguesTheme, accent: NSColor) {
        self.items = items
        self.theme = theme
        self.accent = accent
        let height = min(5, items.count) * 52
        super.init(
            contentRect: CGRect(x: 0, y: 0, width: 420, height: height + 140), styleMask: [.titled, .fullSizeContentView],
            backing: .buffered, defer: false)
        title = String(localized: "Send attachments?")
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        isReleasedWhenClosed = false
        backgroundColor = NSColor(theme.list.blocksBackground)
        let content = NSView()
        contentView = content
        let titleLabel = NSTextField(labelWithString: title)
        titleLabel.font = MacTypography.header
        titleLabel.textColor = NSColor(theme.list.primaryText)
        let card = NSBox()
        card.boxType = .custom
        card.borderWidth = 0
        card.titlePosition = .noTitle
        card.cornerRadius = 14
        card.fillColor = NSColor(theme.list.blockCardBackground)
        card.contentViewMargins = .zero
        let column = NSTableColumn(identifier: .init("attachment"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.headerView = nil
        table.style = .plain
        table.backgroundColor = .clear
        table.selectionHighlightStyle = .none
        table.rowHeight = 52
        table.intercellSpacing = .zero
        table.delegate = self
        table.dataSource = self
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.documentView = table
        caption.isEditable = true
        caption.isSelectable = true
        caption.isBezeled = true
        caption.bezelStyle = .roundedBezel
        caption.drawsBackground = true
        caption.backgroundColor = NSColor(theme.list.blocksBackground)
        caption.textColor = NSColor(theme.list.primaryText)
        caption.font = MacTypography.body
        caption.placeholderString = String(localized: "Caption")
        caption.setAccessibilityLabel(String(localized: "Caption"))
        caption.stringValue = text
        caption.maximumNumberOfLines = 3
        caption.delegate = self
        let cancel = NSButton(title: String(localized: "Cancel"), target: self, action: #selector(cancelSheet))
        let send = NSButton(title: String(localized: "Send"), target: self, action: #selector(submit))
        send.bezelColor = accent
        send.tintProminence = .primary
        for button in [cancel, send] {
            button.bezelStyle = .push
            button.borderShape = .capsule
            button.controlSize = .large
        }
        cancel.keyEquivalent = "\u{1b}"
        send.keyEquivalent = "\r"
        let buttons = NSStackView(views: [cancel, send])
        buttons.spacing = 8
        for child in [card, titleLabel, scroll, caption, buttons] as [NSView] {
            child.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(child)
        }
        NSLayoutConstraint.activate([
            card.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            card.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            card.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 12),
            card.bottomAnchor.constraint(equalTo: caption.bottomAnchor, constant: 10),
            titleLabel.topAnchor.constraint(equalTo: content.topAnchor, constant: 16),
            titleLabel.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            scroll.topAnchor.constraint(equalTo: card.topAnchor, constant: 8),
            scroll.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 10),
            scroll.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -10),
            caption.leadingAnchor.constraint(equalTo: scroll.leadingAnchor),
            caption.trailingAnchor.constraint(equalTo: scroll.trailingAnchor),
            caption.topAnchor.constraint(equalTo: scroll.bottomAnchor, constant: 12),
            caption.heightAnchor.constraint(greaterThanOrEqualToConstant: 26),
            caption.heightAnchor.constraint(lessThanOrEqualToConstant: 54),
            buttons.topAnchor.constraint(equalTo: card.bottomAnchor, constant: 12),
            buttons.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            buttons.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -16),
        ])
        let listHeight = scroll.heightAnchor.constraint(equalToConstant: CGFloat(height))
        listHeight.isActive = true
        self.listHeight = listHeight
        setContentSize(NSSize(width: 420, height: content.fittingSize.height))
        defaultButtonCell = send.cell as? NSButtonCell
        initialFirstResponder = caption
    }

    func controlTextDidChange(_ obj: Notification) { onCaption?(caption.stringValue) }
    func numberOfRows(in tableView: NSTableView) -> Int { items.count }
    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { false }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let item = items[row]
        let cell = tableView.makeView(withIdentifier: AttachmentRow.identifier, owner: self) as? AttachmentRow ?? AttachmentRow()
        cell.show(item)
        cell.onRemove = { [weak self] in self?.remove(item.id) }
        cell.onEdit = item.viewtype == "Image" ? { [weak self] in self?.edit(item.id) } : nil
        return cell
    }

    private func edit(_ id: UUID) {
        guard editing == nil, attachedSheet == nil, let item = items.first(where: { $0.id == id }) else { return }
        editing = Task { [weak self] in
            defer { self?.editing = nil }
            guard let image = await ChatAttachmentSource.editableImage(item), let self, !Task.isCancelled else { return }
            let editor = ChatImageEditor(image: image, theme: theme, accent: accent)
            guard await beginSheet(editor) == .OK, let result = editor.result,
                result.quarterTurns != 0 || result.crop != CGRect(x: 0, y: 0, width: 1, height: 1)
            else { return }
            do {
                let edited = try await ChatAttachmentSource.edit(item, quarterTurns: result.quarterTurns, crop: result.crop)
                guard !Task.isCancelled, let index = items.firstIndex(where: { $0.id == id }) else {
                    await ChatAttachmentSource.discard([edited])
                    return
                }
                items[index] = edited
                onReplace?(id, edited)
                table.reloadData(forRowIndexes: [index], columnIndexes: [0])
            } catch {
                // The original stays staged as it was.
                NSAlert(error: error).beginSheetModal(for: self, completionHandler: nil)
            }
        }
    }

    private func remove(_ id: UUID) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        items.remove(at: index)
        onRemove?(id)
        guard !items.isEmpty else { cancelSheet(); return }
        table.reloadData()
        listHeight?.constant = CGFloat(min(5, items.count) * 52)
        if let contentView { setContentSize(NSSize(width: contentView.bounds.width, height: contentView.fittingSize.height)) }
    }

    @objc private func submit() {
        editing?.cancel()
        onCaption?(caption.stringValue)
        sheetParent?.endSheet(self, returnCode: .OK)
    }
    @objc private func cancelSheet() {
        editing?.cancel()
        sheetParent?.endSheet(self, returnCode: .cancel)
    }

    isolated deinit { editing?.cancel() }

    private final class AttachmentRow: NSView {
        static let identifier = NSUserInterfaceItemIdentifier("attachmentRow")
        private let thumbnail = NSView()
        private let icon = NSImageView()
        private let name = NSTextField(labelWithString: "")
        private lazy var remove = chatButton(
            "xmark.circle", String(localized: "Remove"), target: self, action: #selector(removeItem))
        private lazy var editButton = chatButton(
            "crop.rotate", String(localized: "Edit"), target: self, action: #selector(editItem))
        private var loading: Task<Void, Never>?
        var onRemove: (() -> Void)?
        var onEdit: (() -> Void)? { didSet { editButton.isHidden = onEdit == nil; needsLayout = true } }

        override init(frame: NSRect) {
            super.init(frame: frame)
            identifier = Self.identifier
            thumbnail.wantsLayer = true
            thumbnail.layer?.cornerRadius = 10
            thumbnail.layer?.cornerCurve = .continuous
            thumbnail.layer?.masksToBounds = true
            thumbnail.layer?.contentsGravity = .resizeAspectFill
            name.lineBreakMode = .byTruncatingMiddle
            remove.contentTintColor = .secondaryLabelColor
            editButton.contentTintColor = .secondaryLabelColor
            editButton.isHidden = true
            for child in [thumbnail, icon, name, remove, editButton] { addSubview(child) }
        }
        required init?(coder: NSCoder) { nil }

        func show(_ item: OutgoingAttachment) {
            loading?.cancel()
            name.stringValue = item.filename
            let type = UTType(filenameExtension: item.url.pathExtension) ?? .data
            let path = item.url.path
            thumbnail.layer?.backgroundColor = NSColor.quaternaryLabelColor.cgColor
            icon.image = NSWorkspace.shared.icon(for: type)
            let media = item.viewtype != "File" && (type.conforms(to: .image) || type.conforms(to: .movie))
            thumbnail.layer?.contents = media ? ChatThumbnails.cached(path) : nil
            icon.isHidden = thumbnail.layer?.contents != nil
            guard media, !icon.isHidden else { return }
            loading = Task { [weak self] in
                let pixels = await ChatThumbnails.load(path, video: type.conforms(to: .movie))
                guard !Task.isCancelled, let self else { return }
                thumbnail.layer?.contents = pixels
                icon.isHidden = pixels != nil
            }
        }

        override func layout() {
            super.layout()
            thumbnail.frame = CGRect(x: 0, y: 4, width: 44, height: 44)
            icon.frame = thumbnail.frame.insetBy(dx: 4, dy: 4)
            let h = ceil(name.intrinsicContentSize.height)
            let trailing: CGFloat = editButton.isHidden ? 92 : 124
            name.frame = CGRect(x: 56, y: floor((bounds.height - h) / 2), width: max(1, bounds.width - trailing), height: h)
            remove.frame = CGRect(x: bounds.width - 32, y: (bounds.height - 32) / 2, width: 32, height: 32)
            editButton.frame = remove.frame.offsetBy(dx: -32, dy: 0)
        }

        @objc private func removeItem() { onRemove?() }
        @objc private func editItem() { onEdit?() }
        isolated deinit { loading?.cancel() }
    }
}
